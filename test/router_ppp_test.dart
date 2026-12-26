import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_caps.dart';
import 'package:rad_mysvcs/api/device_changes_api.dart';
import 'package:rad_mysvcs/api/mikrotik_ppp.dart';
import 'package:rad_mysvcs/api/mikrotik_radio_edit.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/models/radio_edit.dart';
import 'package:rad_mysvcs/screens/network_devices/router_ppp/router_ppp_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'sim_el/sim_harness.dart';
import 'support/fake_routeros.dart';

/// «جلسات PPP» (٢٦ ديسمبر — السطر ٨ من جدول تعديل الأجهزة): المحرّك الحقيقيّ (الـAPI الثنائيّ على loopback) أمام خادم PPPoE وهميّ
/// **بحالٍ تتغيّر** — جلساتٌ تنتهي وتتجدّد بمعرّفاتٍ يأخذها غيرها — ثمّ الشاشة بسجلّها. ما يُثبَت: لا تُقطع جلسةٌ قبل أن يُقرأ من
/// الراوتر الآن أنّ معرّفها ما زال لذلك المشترك بعينه.
class RosPppServer {
  RosPppServer(this.ros) {
    ros.onCommand = _on;
  }

  final FakeRouterOs ros;
  var sessions = <Map<String, String>>[
    {'.id': '*80000A', 'name': 'ali7', 'service': 'pppoe', 'caller-id': 'AA:BB:CC:00:11:22', 'address': '10.20.0.7', 'uptime': '2d3h4m5s'},
    {'.id': '*80000B', 'name': 'sara.k', 'service': 'pppoe', 'caller-id': 'AA:BB:CC:00:11:23', 'address': '10.20.0.8', 'uptime': '15m2s'},
    {'.id': '*80000C', 'name': 'office-l2tp', 'service': 'l2tp', 'caller-id': '185.1.2.3', 'address': '10.20.9.1', 'uptime': '5w1d'},
  ];
  int nextId = 0x80000D;
  bool canWrite = true;
  bool ignoresQueries = false;
  bool countUnsupported = false;
  bool removeNoop = false;
  String? refuseRemove;

  /// جهاز المشترك يعيد الاتّصال فور القطع (جلسةٌ جديدة بمعرّفٍ جديد).
  bool redial = false;

  /// أمرٌ ينقطع الاتّصال عنده بلا ردّ (ولو نُفّذ — [dropApplies])؛ [dropAfter] يتخطّى أوّل مرّاتٍ منه.
  String? dropOn;
  int dropAfter = 0;
  bool dropApplies = false;
  final writes = <List<String>>[];

  Map<String, String>? byName(String n) => sessions.where((s) => s['name'] == n).firstOrNull;

  List<List<String>> _rows(Iterable<Map<String, String>> rows) => [
        for (final r in rows) ['!re', for (final e in r.entries) '=${e.key}=${e.value}'],
        ['!done'],
      ];

  List<List<String>> _trap(String msg) => [
        ['!trap', '=message=$msg'],
        ['!done'],
      ];

  FutureOr<List<List<String>>?> _on(String cmd, Map<String, String> p, List<String> sentence) {
    if (dropOn == cmd) {
      if (dropAfter > 0) {
        dropAfter--;
      } else {
        dropOn = null;
        if (dropApplies) _apply(cmd, p, sentence);
        ros.closeAfter = true;
        return const [];
      }
    }
    return _apply(cmd, p, sentence);
  }

  List<List<String>>? _apply(String cmd, Map<String, String> p, List<String> sentence) {
    switch (cmd) {
      case '/ppp/active/print':
        if (sentence.contains('=count-only=')) {
          if (countUnsupported) return _trap('unknown parameter count-only');
          return [
            ['!done', '=ret=${sessions.length}'],
          ];
        }
        final want = sentence.where((w) => w.startsWith('?name=')).map((w) => w.substring(6)).firstOrNull;
        return _rows(ignoresQueries || want == null ? sessions : sessions.where((s) => s['name'] == want));
      case '/ppp/active/remove':
        writes.add(sentence);
        if (!canWrite) return _trap('not enough permissions (9)');
        if (refuseRemove != null) return _trap(refuseRemove!);
        final i = sessions.indexWhere((s) => s['.id'] == p['.id']);
        if (i < 0) return _trap('no such item');
        if (!removeNoop) {
          final gone = sessions.removeAt(i);
          if (redial) sessions.add({...gone, '.id': '*${(nextId++).toRadixString(16).toUpperCase()}', 'uptime': '1s'});
        }
        return [
          ['!done'],
        ];
    }
    return null;
  }
}

/// طريق الشاشة الوهميّ: حالٌ تتغيّر وأعطالٌ تُحقن.
class _Ppp implements RouterPppLink {
  var sessions = <RosPppSession>[
    const RosPppSession(id: '*A', name: 'ali7', service: 'pppoe', callerId: 'AA:BB:CC:00:11:22', address: '10.20.0.7', uptime: '2d3h4m5s'),
    const RosPppSession(id: '*B', name: 'Sara.K', service: 'pppoe', callerId: 'AA:BB:CC:00:11:23', address: '10.20.0.8', uptime: '15m2s'),
    const RosPppSession(id: '*C', name: 'office-l2tp', service: 'l2tp', callerId: '185.1.2.3', address: '10.20.9.1', uptime: '5w1d'),
  ];

  /// راوترٌ كبير: العدد وحده يُقرأ.
  int? bigTotal;
  Object? listFails;
  Object? findFails;
  Object? cutFails;
  final log = <String>[];
  int closed = 0;

  @override
  Future<RosPppList> list() async {
    log.add('list');
    if (listFails != null) throw listFails!;
    if (bigTotal != null) return RosPppList(total: bigTotal!, sessions: const [], complete: false);
    return RosPppList(total: sessions.length, sessions: List.of(sessions), complete: true);
  }

  @override
  Future<List<RosPppSession>> find(String name) async {
    log.add('find $name');
    if (findFails != null) throw findFails!;
    return [for (final s in sessions) if (s.name == name) s];
  }

  @override
  Future<void> disconnect(RosPppSession s) async {
    log.add('cut ${s.name}');
    if (cutFails != null) throw cutFails!;
    sessions = [for (final x in sessions) if (x.id != s.id) x];
  }

  @override
  Future<void> close() async => closed++;
}

String _plain(String s) => s.replaceAll(RegExp('[\u2066-\u2069\u2060]'), '');

NetworkDevice _dev({String brand = 'mikrotik', String protocol = 'api', bool creds = true}) => NetworkDevice(
      id: 1514,
      adminId: '2',
      name: 'الراوتر الرئيسيّ',
      type: 'router',
      brand: brand,
      ip: '10.200.187.1',
      port: 8728,
      protocol: protocol,
      lastStatus: 'online',
      hasCredentials: creds,
      createdAt: DateTime.utc(2026, 9, 1),
    );

void main() {
  Matcher fails(String part, {String? code}) => throwsA(isA<RadioEditException>()
      .having((e) => e.message, 'message', contains(part))
      .having((e) => e.code, 'code', code ?? anything));

  group('المحرّك', () {
    late FakeRouterOs ros;
    late RosPppServer dev;
    late int sshTries;

    setUp(() async {
      ros = FakeRouterOs();
      await ros.start();
      dev = RosPppServer(ros);
      sshTries = 0;
      MikrotikRadioEdit.sshConnect = ({required ip, required port, required user, required pass, required timeout, required onFail}) async {
        sshTries++;
        onFail(false, false);
        return null;
      };
    });
    tearDown(() async {
      MikrotikRadioEdit.resetForTest();
      await ros.stop();
    });

    Future<MikrotikPpp> open({Duration timeout = const Duration(seconds: 8), String protocol = 'api'}) =>
        MikrotikPpp.open(ip: '127.0.0.1', protocol: protocol, apiPort: ros.port, creds: {'user': 'admin', 'pass': 'mt-pass'}, timeout: timeout);
    List<String> lines() => [for (final s in ros.sentences) s.join(' ')];
    RosPppSession sess(String id, String name) => RosPppSession(id: id, name: name);

    test('القراءة: العدد ثمّ القائمة كلّها بحقولها — ولا كتابة', () async {
      final s = await open();
      final l = await s.list();
      expect([l.total, l.complete, l.sessions.length], [3, true, 3]);
      final a = l.sessions.first;
      expect([a.id, a.name, a.service, a.callerId, a.address, a.uptime], ['*80000A', 'ali7', 'pppoe', 'AA:BB:CC:00:11:22', '10.20.0.7', '2d3h4m5s']);
      expect(lines().where((x) => x.startsWith('/ppp/')), ['/ppp/active/print =count-only=', '/ppp/active/print =.proplist=.id,name,service,caller-id,address,uptime']);
      expect(dev.writes, isEmpty);
      await s.close();
    });

    test('🚨 راوترٌ كبير: العدد وحده — القائمة (آلاف الصفوف) لا تُطلب أصلاً', () async {
      dev.sessions = [
        for (var i = 0; i < MikrotikPpp.listMax + 1; i++) {'.id': '*${(0x900000 + i).toRadixString(16).toUpperCase()}', 'name': 'u$i', 'service': 'pppoe'},
      ];
      final s = await open();
      final l = await s.list();
      expect([l.total, l.complete, l.sessions], [MikrotikPpp.listMax + 1, false, isEmpty]);
      expect(lines().where((x) => x.startsWith('/ppp/')), ['/ppp/active/print =count-only=']);
      // وعند الحدّ تماماً تُقرأ
      dev.sessions.removeLast();
      final l2 = await s.list();
      expect([l2.total, l2.complete, l2.sessions.length], [MikrotikPpp.listMax, true, MikrotikPpp.listMax]);
      await s.close();
    });

    test('راوترٌ لا يعدّ بهذه الصيغة: تُقرأ القائمة وتُعدّ هنا', () async {
      dev.countUnsupported = true;
      final s = await open();
      final l = await s.list();
      expect([l.total, l.complete, l.sessions.length], [3, true, 3]);
      await s.close();
    });

    test('البحث: بالاسم كاملاً؛ وطريقٌ يتجاهل الاستعلام يُصفّى هنا؛ واسمٌ بحروف تحكّمٍ يُرفض بلا سؤال', () async {
      final s = await open();
      expect([for (final x in await s.find(' sara.k ')) x.id], ['*80000B']);
      expect(lines().last, '/ppp/active/print ?name=sara.k =.proplist=.id,name,service,caller-id,address,uptime');
      expect(await s.find('sara'), isEmpty, reason: 'الراوتر لا يبحث بجزءٍ من الاسم');
      dev.ignoresQueries = true;
      expect([for (final x in await s.find('ali7')) x.name], ['ali7']);
      final before = ros.sentences.length;
      await expectLater(s.find('a\nb'), fails('لا تُرسل بأمان', code: 'refused'));
      await expectLater(s.find('   '), fails('لا تُرسل بأمان', code: 'refused'));
      expect(ros.sentences.length, before);
      expect([MikrotikPpp.okName('user@realm'), MikrotikPpp.okName('مشترك'), MikrotikPpp.okName('x' * 65), MikrotikPpp.okName('a\tb')], [true, true, false, false]);
      await s.close();
    });

    test('🚨 القطع: يُقرأ أنّ المعرّف ما زال لذلك الاسم ⇒ أمرٌ واحد بالمعرّف ⇒ تحقّق؛ والمشترك يعيد الاتّصال بمعرّفٍ جديد', () async {
      dev.redial = true;
      final s = await open();
      final l = await s.list();
      final before = ros.sentences.length;
      await s.disconnect(l.sessions.first);
      final after = lines().sublist(before);
      expect(after, [
        '/ppp/active/print ?name=ali7 =.proplist=.id,name,service,caller-id,address,uptime',
        '/ppp/active/remove =.id=*80000A',
        '/ppp/active/print ?name=ali7 =.proplist=.id,name,service,caller-id,address,uptime',
      ]);
      expect(dev.writes, [
        ['/ppp/active/remove', '=.id=*80000A'],
      ]);
      expect(dev.byName('ali7')!['.id'], '*80000D', reason: 'أعاد الاتّصال بمعرّفٍ جديد — وهذا المطلوب');
      expect(dev.sessions.length, 3);
      await s.close();
    });

    test('🚨 قائمةٌ قديمة: المعرّف صار لمشتركٍ آخر، أو تجدّدت الجلسة، أو انقطع المشترك ⇒ لا قطع ولا أيّ كتابة', () async {
      final s = await open();
      // ١) انتهت جلسة ali7 وأخذ معرّفها مشتركٌ آخر
      dev.sessions = [
        {'.id': '*80000A', 'name': 'someone-else', 'service': 'pppoe'},
        {'.id': '*80000B', 'name': 'sara.k', 'service': 'pppoe'},
      ];
      await expectLater(s.disconnect(sess('*80000A', 'ali7')), fails('لم تعد قائمة', code: 'gone'));
      expect(dev.byName('someone-else'), isNotNull, reason: 'المشترك الآخر لم يُمسّ');
      // ٢) المشترك نفسه أعاد الاتّصال بمعرّفٍ آخر
      dev.sessions.add({'.id': '*80000F', 'name': 'ali7', 'service': 'pppoe'});
      await expectLater(s.disconnect(sess('*80000A', 'ali7')), fails('تجدّدت', code: 'gone'));
      // ٣) طريقٌ يتجاهل الاستعلام: المعرّف موجود لكن لغير هذا الاسم
      dev.ignoresQueries = true;
      await expectLater(s.disconnect(sess('*80000B', 'ali7')), fails('تجدّدت', code: 'gone'));
      // ٤) معرّفٌ لا يُكتب
      await expectLater(s.disconnect(sess('', 'ali7')), fails('معرّف'));
      await expectLater(s.disconnect(sess('*80000A; /system reboot', 'ali7')), fails('معرّف'));
      expect(dev.writes, isEmpty);
      await s.close();
    });

    test('الجلسة انتهت بين القراءة والقطع («no such item») ⇒ «انتهت قبل قطعها» لا عطل', () async {
      final s = await open();
      dev.refuseRemove = 'no such item (4)';
      await expectLater(s.disconnect(sess('*80000A', 'ali7')), fails('انتهت قبل قطعها', code: 'gone'));
      await s.close();
    });

    test('حساب قراءةٍ فقط، ورفض الراوتر بنصّه', () async {
      final s = await open();
      dev.canWrite = false;
      await expectLater(s.disconnect(sess('*80000A', 'ali7')), fails('للقراءة فقط', code: 'perm'));
      dev
        ..canWrite = true
        ..refuseRemove = 'failure: busy';
      await expectLater(s.disconnect(sess('*80000A', 'ali7')), fails('busy', code: 'refused'));
      expect(dev.sessions.length, 3);
      await s.close();
    });

    test('🚨 انقطع الاتّصال قبل ردّ القطع ⇒ مآلٌ مجهول (net) — لا «قُطعت» ولا «رُفض»', () async {
      final s = await open(timeout: const Duration(seconds: 2));
      dev
        ..dropOn = '/ppp/active/remove'
        ..dropApplies = true;
      await expectLater(s.disconnect(sess('*80000A', 'ali7')), fails('أثناء قطع الجلسة', code: 'net'));
      expect(dev.byName('ali7'), isNull, reason: 'وصل الراوتر ونُفّذ — الردّ وحده ضاع');
      await s.close();
    });

    test('القطع ردّ عليه الراوتر بـ«تمّ» ثمّ تعذّر التحقّق (انقطاع) ⇒ قُطعت؛ وردّ «تمّ» والجلسة باقية ⇒ لا يُقال قُطعت', () async {
      final s = await open(timeout: const Duration(seconds: 2));
      dev
        ..dropOn = '/ppp/active/print'
        ..dropAfter = 1; // القراءة الأولى (قبل القطع) تمرّ، والثانية (التحقّق) تنقطع
      await s.disconnect(sess('*80000A', 'ali7'));
      expect(dev.byName('ali7'), isNull);
      await s.close();
      final s2 = await open();
      dev.removeNoop = true;
      await expectLater(s2.disconnect(sess('*80000B', 'sara.k')), fails('ما زالت قائمة', code: 'unsupported'));
      await s2.close();
    });

    test('انقطاعٌ في القراءة ⇒ سببه (net) لا «لا جلسات»', () async {
      final s = await open(timeout: const Duration(seconds: 2));
      dev.dropOn = '/ppp/active/print';
      await expectLater(s.list(), fails('انقطع الاتّصال', code: 'net'));
      await s.close();
    });

    test('⛔ الكتابة أمرٌ واحد وحده، ولا أمر يمسّ حسابات المشتركين أو إعداد الراوتر', () {
      expect(MikrotikPpp.writeCommands, ['/ppp/active/remove']);
      final src = File('lib/api/mikrotik_ppp.dart').readAsStringSync();
      for (final banned in ['/ppp/secret', '/ppp/profile', '/system/reboot', '/user', '/ip/', '/export', '/system/reset', '/interface/']) {
        expect(src.contains(banned), isFalse, reason: banned);
      }
    });

    test('الـAPI وحده: منفذه المقفل يُقال بسببه، ولا يُجرَّب SSH أصلاً', () async {
      final port = ros.port;
      await ros.stop();
      await expectLater(MikrotikPpp.open(ip: '127.0.0.1', protocol: 'ssh', apiPort: port, creds: {'user': 'a', 'pass': 'b'}), fails('الـAPI'));
      expect(sshTries, 0);
      await ros.start();
    });
  });

  group('الشاشة', () {
    late _Ppp dev;
    late List<String> journal;
    Object? startFails;

    setUpAll(simSetUpAll);

    setUp(() async {
      await simSetUp();
      PermissionsService.debugSet(isEmployee: false);
      DeviceCaps.resetForTest();
      DeviceCaps.fetch = () async => (enabled: true, caps: ['ppp:routeros']);
      await DeviceCaps.ensure();
      dev = _Ppp();
      journal = [];
      startFails = null;
      RouterPppScreen.opener = (d) async {
        dev.log.add('open');
        return dev;
      };
      DeviceChangesApi.startCall = (id, body) async {
        if (startFails != null) throw startFails!;
        final l = (body['lines'] as List).single as Map;
        journal.add('start $id ${body['kind']}:${body['engine']} ${body['iface']} ${l['what']} ${l['from']}→${l['to']} undo=${body['undo_seconds']}');
        dev.log.add('journal');
        return 700 + journal.where((j) => j.startsWith('start')).length;
      };
      DeviceChangesApi.finishCall = (id, body) async => journal.add('finish $id ${body['outcome']}');
    });

    tearDown(() {
      RouterPppScreen.resetForTest();
      DeviceChangesApi.resetForTest();
      DeviceCaps.resetForTest();
      PermissionsService.debugReset();
    });

    Future<void> open(WidgetTester t, {double width = 390, bool dark = true, double scale = 1}) async {
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpSim(t, SimVariant(width, dark: dark), settle: false, home: (_) => RouterPppScreen(device: _dev()));
      t.view.physicalSize = Size(width, 2600);
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
    }

    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 120));
      }
    }

    Future<void> leave(WidgetTester t) async {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(milliseconds: 50));
    }

    bool has(String key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty;
    String textOf(WidgetTester t, String key) => _plain(t.widget<Text>(find.byKey(ValueKey(key))).data!);
    String noteOf(WidgetTester t, String key) =>
        _plain(t.widget<Text>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Text)).first).data!);

    testWidgets('تفتح: العدد والجلسات بخدمتها ومدّتها وعنوانها — وزرّ القطع لكلٍّ', (t) async {
      await open(t);
      expect(dev.log, ['open', 'list']);
      expect(textOf(t, 'ppp-total'), 'على الراوتر الآن 3 جلسات.');
      for (final id in ['*A', '*B', '*C']) {
        expect([has('ppp-$id'), has('ppp-cut-$id')], [true, true], reason: id);
      }
      expect(find.text('PPPOE'), findsNWidgets(2));
      expect(find.text('L2TP'), findsOneWidget);
      expect(find.textContaining('متّصل منذ'), findsNWidgets(3));
      expect(find.text('10.20.0.7'), findsOneWidget);
      expect(find.text('AA:BB:CC:00:11:22'), findsOneWidget);
      expect(has('ppp-big'), isFalse);
      expect(journal, isEmpty);
      expect(t.takeException(), isNull);
      await leave(t);
    });

    testWidgets('لا جلسات: يُقال، ولا بحث يُعرض', (t) async {
      dev.sessions = [];
      await open(t);
      expect(textOf(t, 'ppp-total'), 'لا جلسة PPP قائمة على هذا الراوتر الآن.');
      expect(has('ppp-search'), isFalse);
      await leave(t);
    });

    testWidgets('قائمةٌ كاملة: البحث بأيّ جزءٍ من الاسم (أو العنوان أو الماك) يضيّقها فوراً بلا سؤال الراوتر', (t) async {
      await open(t);
      dev.log.clear();
      await t.enterText(find.byKey(const ValueKey('ppp-search')), 'sara');
      await settle(t);
      expect([has('ppp-*A'), has('ppp-*B'), has('ppp-*C')], [false, true, false], reason: 'الاسم «Sara.K» يُطابَق بلا اعتبارٍ لحالة الحرف');
      await t.enterText(find.byKey(const ValueKey('ppp-search')), 'bb:cc:00:11:22');
      await settle(t);
      expect([has('ppp-*A'), has('ppp-*B'), has('ppp-*C')], [true, false, false], reason: 'والماك كذلك');
      await t.enterText(find.byKey(const ValueKey('ppp-search')), '10.20.9');
      await settle(t);
      expect([has('ppp-*A'), has('ppp-*B'), has('ppp-*C')], [false, false, true]);
      await t.enterText(find.byKey(const ValueKey('ppp-search')), 'nobody');
      await settle(t);
      expect(textOf(t, 'ppp-none'), 'لا جلسة تطابق البحث.');
      expect(has('ppp-find'), isFalse);
      expect(dev.log, isEmpty);
      await leave(t);
    });

    testWidgets('قائمةٌ طويلة: يُعرض أوّلها ويُقال كم بقي', (t) async {
      dev.sessions = [for (var i = 0; i < 75; i++) RosPppSession(id: '*${i.toRadixString(16)}', name: 'user$i', service: 'pppoe')];
      await open(t);
      expect(find.byType(OutlinedButton), findsNWidgets(RouterPppScreen.shownMax));
      expect(textOf(t, 'ppp-more'), 'خارج العرض 15 جلسة — ضيّق البحث لتراها.');
      await t.enterText(find.byKey(const ValueKey('ppp-search')), 'user7');
      await settle(t);
      expect(has('ppp-more'), isFalse);
      expect(find.byType(OutlinedButton), findsNWidgets(6), reason: 'user7 وuser70–user74');
      await leave(t);
    });

    testWidgets('🚨 راوترٌ كبير: لا قائمة — بحثٌ بالاسم كاملاً يسأل الراوتر، ومن لا جلسة له يُقال', (t) async {
      dev.bigTotal = 2500;
      await open(t);
      expect(textOf(t, 'ppp-total'), 'على الراوتر الآن 2500 جلسة.');
      expect(has('ppp-big'), isTrue);
      expect(find.byType(OutlinedButton), findsNothing);
      expect(has('ppp-none'), isFalse, reason: 'لم يُبحث بعد');
      dev.log.clear();
      await t.enterText(find.byKey(const ValueKey('ppp-search')), ' ali7 ');
      await settle(t);
      expect(dev.log, isEmpty, reason: 'الكتابة لا تسأل الراوتر');
      await t.tap(find.byKey(const ValueKey('ppp-find')));
      await settle(t);
      expect(dev.log, ['find ali7']);
      expect([has('ppp-*A'), has('ppp-cut-*A'), has('ppp-*B')], [true, true, false]);
      await t.enterText(find.byKey(const ValueKey('ppp-search')), 'ali');
      await t.tap(find.byKey(const ValueKey('ppp-find')));
      await settle(t);
      expect(textOf(t, 'ppp-none'), 'لا جلسة قائمة باسم ali — اكتبه كاملاً كما هو على الراوتر.');
      await leave(t);
    });

    testWidgets('🚨 «اقطع الجلسة»: التأكيد يقول ما يحدث؛ ثمّ السجلّ قبل الراوتر؛ والمآل «done» والقائمة تُحدَّث', (t) async {
      await open(t);
      dev.log.clear();
      await t.tap(find.byKey(const ValueKey('ppp-cut-*A')));
      await settle(t);
      expect(find.byWidgetPredicate((w) => w is Text && _plain(w.data ?? '').contains('تُقطع جلسة ali7 الآن — جهاز المشترك يعيد الاتّصال وحده')), findsOneWidget);
      expect(dev.log, isEmpty, reason: 'قبل التأكيد لا شيء');
      await t.tap(find.text('اقطع'));
      await settle(t);
      expect(dev.log, ['journal', 'cut ali7', 'list']);
      expect(journal, ['start 1514 ppp:routeros ali7 ppp_disconnect ali7→ undo=0', 'finish 701 done']);
      expect(noteOf(t, 'ppp-result'), 'قُطعت جلسة ali7 — جهازه يعيد الاتّصال الآن.');
      expect(has('ppp-*A'), isFalse);
      expect(textOf(t, 'ppp-total'), 'على الراوتر الآن جلستان.');
      await leave(t);
    });

    testWidgets('«إلغاء» في التأكيد لا يسجّل ولا يلمس الراوتر', (t) async {
      await open(t);
      dev.log.clear();
      await t.tap(find.byKey(const ValueKey('ppp-cut-*B')));
      await settle(t);
      await t.tap(find.text('إلغاء'));
      await settle(t);
      expect(dev.log, isEmpty);
      expect(journal, isEmpty);
      await leave(t);
    });

    testWidgets('راوترٌ كبير: بعد القطع يُعاد البحث نفسه ليُعرض حال المشترك الآن', (t) async {
      dev.bigTotal = 2500;
      await open(t);
      await t.enterText(find.byKey(const ValueKey('ppp-search')), 'Sara.K');
      await t.tap(find.byKey(const ValueKey('ppp-find')));
      await settle(t);
      dev.log.clear();
      await t.tap(find.byKey(const ValueKey('ppp-cut-*B')));
      await settle(t);
      await t.tap(find.text('اقطع'));
      await settle(t);
      expect(dev.log, ['journal', 'cut Sara.K', 'list', 'find Sara.K']);
      expect(journal.last, 'finish 701 done');
      expect(textOf(t, 'ppp-none'), contains('لا جلسة قائمة باسم Sara.K'));
      await leave(t);
    });

    testWidgets('الخادم رفض التسجيل (القدرة لم تُفتح): لا يُلمس الراوتر والسبب يُعرض', (t) async {
      await open(t);
      dev.log.clear();
      startFails = DeviceChangeRefused('هذه العمليّة لم تُفتح لحسابك بعد — نفّذها من صفحة الجهاز', code: 'DEVICE_CONFIG_CLOSED');
      await t.tap(find.byKey(const ValueKey('ppp-cut-*A')));
      await settle(t);
      await t.tap(find.text('اقطع'));
      await settle(t);
      expect(dev.log, ['list'], reason: 'تحديثٌ بعد التعذّر — لا قطع');
      expect(noteOf(t, 'ppp-error'), contains('لم تُفتح'));
      expect(has('ppp-*A'), isTrue);
      await leave(t);
    });

    testWidgets('الجلسة انتهت قبل القطع: تُقال كما هي (ليست عطلاً) والسجلّ «failed» بسببها', (t) async {
      await open(t);
      dev.cutFails = RadioEditException('الجلسة لم تعد قائمة — المشترك غير متّصلٍ الآن', code: 'gone');
      await t.tap(find.byKey(const ValueKey('ppp-cut-*A')));
      await settle(t);
      await t.tap(find.text('اقطع'));
      await settle(t);
      expect(journal, ['start 1514 ppp:routeros ali7 ppp_disconnect ali7→ undo=0', 'finish 701 failed'], reason: 'لا «done» قبل أن يتمّ القطع');
      expect(noteOf(t, 'ppp-result'), contains('لم تعد قائمة'));
      expect(has('ppp-error'), isFalse);
      await leave(t);
    });

    testWidgets('🚨 انقطع الاتّصال قبل ردّ القطع: السجلّ «lost»، يُقال، وطريقٌ جديد يُفتح للقراءة', (t) async {
      await open(t);
      dev.cutFails = RadioEditException('انقطع الاتّصال بالراوتر أثناء قطع الجلسة — حدّث القائمة لترى ما تمّ', code: 'net');
      dev.log.clear();
      await t.tap(find.byKey(const ValueKey('ppp-cut-*A')));
      await settle(t);
      await t.tap(find.text('اقطع'));
      await settle(t);
      expect(journal, ['start 1514 ppp:routeros ali7 ppp_disconnect ali7→ undo=0', 'finish 701 lost'], reason: 'لا «done» قبل أن يتمّ القطع');
      expect(noteOf(t, 'ppp-error'), contains('أثناء قطع الجلسة'));
      expect(dev.closed, 1);
      expect(dev.log.sublist(dev.log.indexOf('cut ali7') + 1), ['open', 'list']);
      await leave(t);
    });

    testWidgets('الراوتر رفض القطع: سببه يُعرض والسجلّ «failed»', (t) async {
      await open(t);
      dev.cutFails = RadioEditException('رفض الراوتر قطع الجلسة: failure: busy', code: 'refused');
      await t.tap(find.byKey(const ValueKey('ppp-cut-*A')));
      await settle(t);
      await t.tap(find.text('اقطع'));
      await settle(t);
      expect(journal, ['start 1514 ppp:routeros ali7 ppp_disconnect ali7→ undo=0', 'finish 701 failed']);
      expect(noteOf(t, 'ppp-error'), contains('busy'));
      await leave(t);
    });

    testWidgets('موظّفٌ بلا «تعديل الأجهزة»: يرى الجلسات والزرّ مقفلٌ بسببه لا مخفيّ — ولا تأكيد ولا سجلّ ولا راوتر', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: {'devices.view': true});
      await open(t);
      dev.log.clear();
      expect(has('ppp-cut-*A'), isTrue);
      await t.tap(find.byKey(const ValueKey('ppp-cut-*A')));
      await settle(t);
      expect(find.textContaining('تعديل الأجهزة'), findsWidgets);
      expect(find.text('قطع الجلسة'), findsNothing);
      expect(dev.log, isEmpty);
      expect(journal, isEmpty);
      await leave(t);
    });

    testWidgets('تحديثٌ تعذّر والقائمة معروضة: يُقال أنّها آخر ما قُرئ — والقطع بعده يفتح طريقاً جديداً ويعمل', (t) async {
      await open(t);
      dev.listFails = RadioEditException('انقطع الاتّصال بالراوتر — أعد المحاولة', code: 'net');
      await t.tap(find.byKey(const ValueKey('ppp-refresh')));
      await settle(t);
      expect(noteOf(t, 'ppp-stale'), contains('المعروض آخر ما قُرئ'));
      expect(has('ppp-*A'), isTrue);
      expect(dev.closed, 1);
      dev
        ..listFails = null
        ..log.clear();
      await t.tap(find.byKey(const ValueKey('ppp-cut-*A')));
      await settle(t);
      await t.tap(find.text('اقطع'));
      await settle(t);
      expect(dev.log, ['open', 'journal', 'cut ali7', 'list']);
      expect(has('ppp-stale'), isFalse);
      await leave(t);
    });

    testWidgets('تعذّرت القراءة عند الفتح: السبب وزرّ إعادةٍ بطريقٍ جديد', (t) async {
      dev.listFails = RadioEditException('هذه العمليّة تحتاج منفذ الـAPI (8728) مفتوحاً على الجهاز (IP ← Services ← api)', code: 'unsupported');
      await open(t);
      expect(find.textContaining('منفذ الـAPI'), findsOneWidget);
      dev
        ..listFails = null
        ..log.clear();
      await t.tap(find.byKey(const ValueKey('ppp-retry')));
      await settle(t);
      expect(dev.log, ['open', 'list']);
      expect(has('ppp-*A'), isTrue);
      await leave(t);
    });

    testWidgets('راوترٌ كبير: بحثٌ تعذّر يُعرض سببه ولا يُعرض «لا جلسة»', (t) async {
      dev.bigTotal = 900;
      await open(t);
      dev.findFails = RadioEditException('انقطع الاتّصال بالراوتر — أعد المحاولة', code: 'net');
      await t.enterText(find.byKey(const ValueKey('ppp-search')), 'ali7');
      await t.tap(find.byKey(const ValueKey('ppp-find')));
      await settle(t);
      expect(noteOf(t, 'ppp-error'), contains('انقطع الاتّصال'));
      expect(has('ppp-none'), isFalse);
      expect(dev.closed, 1, reason: 'طريقٌ انكسر يُغلق — والبحث التالي يفتح غيره');
      dev
        ..findFails = null
        ..log.clear();
      await t.tap(find.byKey(const ValueKey('ppp-find')));
      await settle(t);
      expect(dev.log, ['open', 'find ali7']);
      expect(has('ppp-*A'), isTrue);
      await leave(t);
    });

    for (final v in <({double width, bool dark, double scale})>[(width: 320, dark: false, scale: 1.2), (width: 480, dark: true, scale: 1)]) {
      testWidgets('لا فيضان ولا قصّ: ${v.width.toInt()} × خطّ ${v.scale} ${v.dark ? 'داكن' : 'فاتح'} — بأسماء طويلة ونافذة التأكيد', (t) async {
        dev.sessions = [
          const RosPppSession(id: '*F1', name: 'very.long.subscriber.username@some-long-realm.example.net', service: 'pppoe', callerId: 'AA:BB:CC:DD:EE:FF', address: '100.64.123.234', uptime: '9w6d23h59m59s'),
          ...dev.sessions,
        ];
        await open(t, width: v.width, dark: v.dark, scale: v.scale);
        expect(t.takeException(), isNull);
        await t.tap(find.byKey(const ValueKey('ppp-cut-*F1')));
        await settle(t);
        expect(t.takeException(), isNull);
        await t.tap(find.text('اقطع'));
        await settle(t);
        expect(has('ppp-result'), isTrue);
        expect(t.takeException(), isNull);
        await leave(t);
      });
    }
  });

  group('المدخل بصفحة الجهاز', () {
    setUp(DeviceCaps.resetForTest);
    tearDown(DeviceCaps.resetForTest);

    test('يظهر لميكروتك ببيانات دخول — حين فتح الخادم القدرة وحدها', () async {
      expect(RouterPppScreen.supports(_dev()), isTrue);
      expect(RouterPppScreen.supports(_dev(protocol: 'ssh')), isTrue, reason: 'الـAPI يُجرَّب عند الفتح');
      expect(RouterPppScreen.supports(_dev(protocol: 'snmp')), isFalse);
      expect(RouterPppScreen.supports(_dev(creds: false)), isFalse);
      expect(RouterPppScreen.supports(_dev(brand: 'cisco')), isFalse);
      expect(RouterPppScreen.available(_dev()), isFalse, reason: 'مغلقةٌ حتى تُجرَّب');
      DeviceCaps.fetch = () async => (enabled: true, caps: ['port:routeros', 'backup:routeros']);
      await DeviceCaps.ensure();
      expect(RouterPppScreen.available(_dev()), isFalse, reason: 'قدرات غيرها لا تفتحها');
      DeviceCaps.fetch = () async => (enabled: true, caps: ['ppp:routeros']);
      await DeviceCaps.ensure(force: true);
      expect(RouterPppScreen.available(_dev()), isTrue);
      expect(RouterPppScreen.available(_dev(brand: 'ubnt')), isFalse);
      expect(RouterPppScreen.cap, 'ppp:routeros');
      // العدد بتمييزه
      expect([for (final n in [1, 2, 3, 10, 11, 99, 100, 103, 2500]) RouterPppScreen.totalText(n).replaceFirst('على الراوتر الآن ', '')],
          ['جلسة واحدة.', 'جلستان.', '3 جلسات.', '10 جلسات.', '11 جلسة.', '99 جلسة.', '100 جلسة.', '103 جلسات.', '2500 جلسة.']);
      expect([for (final n in [1, 2, 5, 15]) RouterPppScreen.moreText(n)], [
        'خارج العرض جلسة واحدة — ضيّق البحث لتراها.',
        'خارج العرض جلستان — ضيّق البحث لتراهما.',
        'خارج العرض 5 جلسات — ضيّق البحث لتراها.',
        'خارج العرض 15 جلسة — ضيّق البحث لتراها.',
      ]);
      expect(File('lib/screens/network_devices/network_device_details_screen.dart').readAsStringSync().contains('RouterPppScreen.available(_d)'), isTrue);
    });
  });
}
