import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/main_traffic_api.dart';
import 'package:rad_mysvcs/api/mikrotik_api.dart' show MikrotikException;
import 'package:rad_mysvcs/api/routeros_channel.dart';
import 'package:rad_mysvcs/screens/main_traffic/main_traffic_card.dart';
import 'package:rad_mysvcs/screens/main_traffic/main_traffic_chart.dart';
import 'package:rad_mysvcs/screens/main_traffic/main_traffic_store.dart';
import 'package:rad_mysvcs/screens/main_traffic/main_traffic_text.dart';
import 'package:rad_mysvcs/services/main_traffic_installer.dart';
import 'package:rad_mysvcs/services/main_traffic_live.dart';
import 'package:rad_mysvcs/services/mt_watch_installer.dart' show MtInstallException;
import 'package:shared_preferences/shared_preferences.dart';

/// «حركة المرور» من السيرفر الرئيسيّ (٢١ ديسمبر) — النماذج، المثبِّت على قناةٍ وهميّة، قراءة «من التطبيق»، النصوص، والبطاقة بحالاتها.

class FakeChannel implements RouterOsChannel {
  FakeChannel({this.via = 'API', Map<String, List<Map<String, String>>>? replies, this.failOn});
  @override
  final String via;
  final Map<String, List<Map<String, String>>> _r = {};
  final List<List<String>> log = [];
  final String? failOn;
  final scripts = <Map<String, String>>[
    {'.id': '*1', 'name': 'user-backup'},
    {'.id': '*2', 'name': 'mysvcs-tr-abc123'},
    {'.id': '*9', 'name': 'mysvcs-tr-abc1234'},
  ];
  final schedulers = <Map<String, String>>[
    {'.id': '*5', 'name': 'mysvcs-tr-abc123'},
    {'.id': '*6', 'name': 'nightly'},
  ];
  int ifaceReads = 0;
  bool closed = false;

  @override
  Future<void> open() async {}

  @override
  Future<List<Map<String, String>>> query(List<String> words, {bool debugLog = false}) async {
    log.add(words);
    final cmd = words.first;
    if (failOn != null && cmd == failOn) throw Exception('failure: not enough permissions');
    switch (cmd) {
      case '/system/resource/print':
        return [
          {'version': '7.21.2 (stable)'}
        ];
      case '/system/script/print':
        return [...scripts];
      case '/system/scheduler/print':
        return [...schedulers];
      case '/system/script/remove':
        scripts.removeWhere((x) => '=.id=${x['.id']}' == words[1]);
        return const [];
      case '/system/scheduler/remove':
        schedulers.removeWhere((x) => '=.id=${x['.id']}' == words[1]);
        return const [];
      case '/system/script/add':
        scripts.add({'.id': '*s${scripts.length}', 'name': words.firstWhere((w) => w.startsWith('=name=')).substring(6)});
        return const [];
      case '/system/scheduler/add':
        schedulers.add({'.id': '*h${schedulers.length}', 'name': words.firstWhere((w) => w.startsWith('=name=')).substring(6)});
        return const [];
      case '/interface/print':
        ifaceReads += 1;
        final base = ifaceReads == 1 ? 0 : 1;
        return [
          {'name': 'sfp-sfpplus1', 'type': 'ether', 'running': 'true', 'disabled': 'false', 'rx-byte': '${1000 + base * 67000000}', 'tx-byte': '${500 + base * 9500000}'},
          {'name': 'bridge-lan', 'type': 'bridge', 'running': 'true', 'disabled': 'false', 'rx-byte': '${base * 9000000}', 'tx-byte': '${base * 66000000}'},
          {'name': 'ether1', 'type': 'ether', 'running': 'true', 'disabled': 'false', 'rx-byte': '${base * 3000000}', 'tx-byte': '${base * 750000}'},
          {'name': 'ether7', 'type': 'ether', 'running': 'false', 'disabled': 'true', 'rx-byte': '0', 'tx-byte': '0'},
        ];
      case '/ip/route/print':
        return [
          {'dst-address': '10.0.0.0/8', 'gateway': 'bridge-lan', 'active': 'true'},
          {'dst-address': '0.0.0.0/0', 'gateway': '100.64.0.1', 'immediate-gw': '100.64.0.1%sfp-sfpplus1', 'active': 'true'},
        ];
    }
    return _r[cmd] ?? const [];
  }

  @override
  Future<void> close() async => closed = true;
}

const _plan = {
  'page_key': 'abc123',
  'major': 7,
  'iface': 'sfp-sfpplus1',
  'remove': {'script': 'mysvcs-tr-abc123', 'scheduler': 'mysvcs-tr-abc123'},
  'script': {'name': 'mysvcs-tr-abc123', 'policy': 'read,write,test', 'source': ':local i [/interface find where name="sfp-sfpplus1"]'},
  'scheduler': {
    'name': 'mysvcs-tr-abc123',
    'interval': '1m',
    'start-time': 'startup',
    'on-event': '/system script run mysvcs-tr-abc123',
    'policy': 'read,write,test'
  },
  'run_script': 'mysvcs-tr-abc123',
};

Map<String, dynamic> statusJson({Map<String, dynamic>? config, bool canEdit = true, bool available = true}) => {
      'available': available,
      'can_edit': canEdit,
      'config': config,
      'candidates': [
        {'id': 1009, 'name': 'Sector(9)', 'ip': '10.0.0.9', 'type': 'sector', 'model': 'BaseBox 5', 'protocol': 'api', 'has_creds': true},
        {'id': 1514, 'name': 'سيرفر التوزيع', 'ip': '10.0.0.1', 'type': 'switch', 'model': 'CCR1009-7G-1C-1S+', 'protocol': 'api', 'has_creds': true},
        {'id': 7, 'name': 'R', 'ip': '10.0.0.7', 'type': 'router', 'model': 'hAP', 'protocol': 'api', 'has_creds': false},
      ],
      'min_version': '6.43',
    };

const _day = 1797800400000; // 2026-12-20T21:00:00Z = منتصف ليل بغداد ٢١ ديسمبر
int _m(int min) => _day + min * 60000;

Map<String, dynamic> cfgJson({bool fresh = true, int? lastAt, bool noIface = false, bool missing = false, String method = 'push', bool reading = true, int? installed, int? push}) => {
      'device_id': 1514,
      'device_name': 'سيرفر التوزيع',
      'device_model': 'CCR1009-7G-1C-1S+',
      'device_missing': missing,
      'iface': 'sfp-sfpplus1',
      'method': method,
      'state': reading ? 'active' : 'pending',
      'installed_ms': installed,
      'last': reading ? {'rx_bps': 268000000, 'tx_bps': 38000000, 'at_ms': lastAt ?? _m(1380)} : null,
      'fresh': fresh,
      'push_ms': push,
      'no_iface': noIface,
      'version': '7.21.2',
      'today': {
        'from_ms': _day,
        'samples': reading ? 1300 : 0,
        'coverage': reading ? 0.94 : 0,
        'series': reading
            ? [for (var i = 0; i < 24; i++) {'t_ms': _m(i * 60), 'rx_bps': (100 + (i * 9)) * 1000000, 'tx_bps': (14 + i) * 1000000}]
            : [],
        'max': reading ? {'bps': 303000000, 'at_ms': _m(21 * 60 + 10)} : null,
        'min': reading ? {'bps': 38000000, 'at_ms': _m(5 * 60 + 40)} : null,
        'avg_bps': reading ? 166000000 : null,
        'rx_bytes': reading ? 1700000000000 : 0,
        'tx_bytes': reading ? 230000000000 : 0,
      },
    };

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    MainTrafficStore.reset();
    MtTrafficPanel.nowMs = () => _m(1381);
    // القراءة اللحظيّة هنا «لا تصل» (التطبيق خارج شبكة السيرفر) — حالاتها الحيّة في main_traffic_live_test.dart
    MainTrafficLive.debugReset();
    MainTrafficLive.nowMs = () => _m(1381);
    MainTrafficLive.credsOf = (id) async => const {'user': 'u', 'pass': 'p'};
    MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async => throw MikrotikException('لا طريق');
    MainTrafficLive.vpnOffer = () async => false;
  });

  group('النماذج', () {
    test('الحال: الإعداد واليوم والمرشّحون', () {
      final s = MainTrafficStatus.fromJson(statusJson(config: cfgJson()));
      expect(s.available, isTrue);
      expect(s.canEdit, isTrue);
      final c = s.config!;
      expect([c.deviceId, c.iface, c.method, c.rxBps, c.txBps, c.fresh, c.push], [1514, 'sfp-sfpplus1', 'push', 268000000, 38000000, true, true]);
      expect(c.today!.series.length, 24);
      expect(c.today!.max!.bps, 303000000);
      expect(c.today!.min!.atMs, _m(5 * 60 + 40));
      expect(s.candidates.map((x) => x.id), [1009, 1514, 7]);
      expect(MainTrafficStatus.off.available, isFalse);
    });
    test('المقترح: المضاف، وإلّا اسمٌ/موديلٌ يدلّ على سيرفر باعتمادات، وإلّا راوترٌ باعتمادات', () {
      expect(MainTrafficStatus.fromJson(statusJson()).suggested!.id, 1514);
      final noMain = statusJson()
        ..['candidates'] = [
          {'id': 1, 'name': 'a', 'ip': 'x', 'type': 'sector', 'has_creds': true},
          {'id': 2, 'name': 'b', 'ip': 'x', 'type': 'router', 'has_creds': true},
        ];
      expect(MainTrafficStatus.fromJson(noMain).suggested!.id, 2);
      final cfg = statusJson(config: cfgJson()..['device_id'] = 1009);
      expect(MainTrafficStatus.fromJson(cfg).suggested!.id, 1009);
    });
    test('الخطّة تُقبل باسمها وحده (mysvcs-tr-<٦ hex>) — غيره لا يُحذف ولا يُنفَّذ', () {
      expect(MtTrafficPlan.fromJson(_plan)!.scriptName, 'mysvcs-tr-abc123');
      for (final bad in ['user-backup', 'mysvcs-tr-ABC123', 'mysvcs-tr-abc1234', 'mysvcs-abc123']) {
        final p = Map<String, dynamic>.from(_plan)
          ..['remove'] = {'script': bad, 'scheduler': bad}
          ..['script'] = {'name': bad, 'source': 'x'}
          ..['scheduler'] = {'name': bad};
        expect(MtTrafficPlan.fromJson(p), isNull, reason: bad);
      }
      final mismatch = Map<String, dynamic>.from(_plan)..['script'] = {'name': 'mysvcs-tr-ffffff', 'source': 'x'};
      expect(MtTrafficPlan.fromJson(mismatch), isNull);
      expect(MtTrafficPlan.removeOnly({'script': 'mysvcs-tr-abc123', 'scheduler': 'mysvcs-tr-abc123'}), isNotNull);
      expect(MtTrafficPlan.removeOnly({'script': 'x', 'scheduler': 'y'}), isNull);
    });
  });

  group('المثبِّت', () {
    late FakeChannel ch;
    late List<String> calls;
    setUp(() {
      ch = FakeChannel();
      calls = [];
      MainTrafficInstaller.openChannel = ({required ip, protocol, apiPort, required creds}) async => ch;
      MainTrafficInstaller.requestSetup = ({required deviceId, required iface, required method, ros = ''}) async {
        calls.add('setup:$deviceId:$iface:$method:$ros');
        return (result: MtSetupResult(method: 'push', token: 'T' * 32, plan: MtTrafficPlan.fromJson(_plan)), message: null);
      };
      MainTrafficInstaller.confirmInstalled = ({required token, required ros}) async {
        calls.add('installed:${token.length}:$ros');
        return true;
      };
      MainTrafficInstaller.turnOff = () async {
        calls.add('off');
        return (remove: MtTrafficPlan.removeOnly({'script': 'mysvcs-tr-abc123', 'scheduler': 'mysvcs-tr-abc123'}), message: null);
      };
      MainTrafficInstaller.readStatus = () async => MainTrafficStatus.fromJson(
          statusJson(config: cfgJson(push: DateTime.now().millisecondsSinceEpoch + 1000)));
      MainTrafficInstaller.sampleGap = Duration.zero;
      MainTrafficInstaller.firstWait = const Duration(seconds: 2);
      MainTrafficInstaller.firstPoll = const Duration(milliseconds: 10);
    });

    test('المسار الافتراضيّ: v7 immediate-gw · v6 gateway-status · PPPoE بوّابته منفذ · المعطَّل لا يُعدّ', () {
      final names = {'ether1', 'sfp-sfpplus1', 'pppoe-out1'};
      expect(MainTrafficInstaller.defaultRouteIface([{'dst-address': '0.0.0.0/0', 'gateway': '1.1.1.1', 'immediate-gw': '1.1.1.1%sfp-sfpplus1'}], names), 'sfp-sfpplus1');
      expect(MainTrafficInstaller.defaultRouteIface([{'dst-address': '0.0.0.0/0', 'gateway': '1.1.1.1', 'gateway-status': '1.1.1.1 reachable via  ether1'}], names), 'ether1');
      expect(MainTrafficInstaller.defaultRouteIface([{'dst-address': '0.0.0.0/0', 'gateway': 'pppoe-out1'}], names), 'pppoe-out1');
      expect(MainTrafficInstaller.defaultRouteIface([{'dst-address': '0.0.0.0/0', 'gateway': 'pppoe-out1', 'disabled': 'true'}], names), isNull);
      expect(MainTrafficInstaller.defaultRouteIface([{'dst-address': '0.0.0.0/0', 'gateway': 'pppoe-out1', 'active': 'false'}], names), isNull);
      expect(MainTrafficInstaller.defaultRouteIface([{'dst-address': '10.0.0.0/8', 'gateway': 'ether1'}], names), isNull);
    });

    test('القراءة: المعدّل من قراءتين، المسار الافتراضيّ أوّلاً ومقترح، والمعطَّل آخراً', () async {
      final r = await MainTrafficInstaller.scan(ip: '10.0.0.1', creds: const {});
      expect(r.ros, '7.21.2 (stable)');
      expect(r.ifaces.first.name, 'sfp-sfpplus1');
      expect(r.ifaces.first.defaultRoute, isTrue);
      expect(r.suggested, 'sfp-sfpplus1');
      expect(r.ifaces.last.name, 'ether7');
      expect(ch.closed, isTrue);
      // بلا مسارٍ افتراضيّ: الأعلى تحميلاً من غير الجسور
      final b = MainTrafficInstaller.build(
        [{'name': 'bridge1', 'type': 'bridge', 'rx-byte': '0', 'tx-byte': '0', 'running': 'true'}, {'name': 'ether2', 'type': 'ether', 'rx-byte': '0', 'tx-byte': '0', 'running': 'true'}],
        [{'name': 'bridge1', 'type': 'bridge', 'rx-byte': '90000000', 'tx-byte': '0', 'running': 'true'}, {'name': 'ether2', 'type': 'ether', 'rx-byte': '10000000', 'tx-byte': '0', 'running': 'true'}],
        2, const [], '6.49');
      expect(b.suggested, 'ether2');
      expect(b.ifaces.firstWhere((i) => i.name == 'ether2').rxBps, 40000000);
    });

    test('التثبيت: يحذف اسمي الصفحة وحدهما، يضيف السكربت والمجدول، يشغّل فوراً، يخبر الخادم، وينتظر أوّل بلاغ', () async {
      final steps = <String>[];
      final r = await MainTrafficInstaller.install(deviceId: 1514, ip: '10.0.0.1', creds: const {}, iface: 'sfp-sfpplus1', onStep: steps.add);
      expect(r.reached, isTrue);
      expect(steps, ['read', 'plan', 'add', 'wait']);
      expect(calls.first, 'setup:1514:sfp-sfpplus1:push:7.21.2 (stable)');
      expect(calls, contains('installed:32:7.21.2 (stable)'));
      // لم يُمسّ سكربت الوكيل ولا الاسم الشبيه ولا مجدوله
      expect(ch.scripts.map((x) => x['name']), containsAll(['user-backup', 'mysvcs-tr-abc1234']));
      expect(ch.schedulers.map((x) => x['name']), contains('nightly'));
      expect(ch.log.where((w) => w.first == '/system/script/remove').map((w) => w[1]), ['=.id=*2']);
      expect(ch.log.where((w) => w.first == '/system/scheduler/remove').map((w) => w[1]), ['=.id=*5']);
      final add = ch.log.firstWhere((w) => w.first == '/system/script/add');
      expect(add, containsAll(['=name=mysvcs-tr-abc123', '=policy=read,write,test']));
      expect(ch.log.any((w) => w.first == '/system/script/run'), isTrue);
      expect(ch.closed, isTrue);
    });

    test('فشلٌ بعد الإعداد: يُحذف ما أُضيف ويُلغى الإعداد عندنا، والرسالة بكلماتٍ يفهمها الوكيل', () async {
      ch = FakeChannel(failOn: '/system/scheduler/add');
      await expectLater(
        MainTrafficInstaller.install(deviceId: 1514, ip: '10.0.0.1', creds: const {}, iface: 'sfp-sfpplus1'),
        throwsA(isA<MtInstallException>().having((e) => e.message, 'message', contains('صلاحيّة'))),
      );
      expect(calls, contains('off'));
      expect(ch.scripts.any((x) => x['name'] == 'mysvcs-tr-abc123'), isFalse);
    });

    test('SSH للقراءة وحدها ⇒ يرفض بلا لمس؛ SNMP لا يكفي', () async {
      ch = FakeChannel(via: 'SSH');
      await expectLater(MainTrafficInstaller.install(deviceId: 1, ip: 'x', creds: const {}, iface: 'ether1'), throwsA(isA<MtInstallException>()));
      expect(calls, isEmpty);
      await expectLater(MainTrafficInstaller.scan(ip: 'x', protocol: 'snmp', creds: const {}), throwsA(isA<MtInstallException>()));
    });

    test('الاسم الآمن كالخادم', () {
      for (final ok in ['ether1', 'sfp-sfpplus1', 'pppoe-out1', 'WAN 1', 'خط المزود']) {
        expect(MainTrafficInstaller.validName(ok), isTrue, reason: ok);
      }
      for (final bad in ['', 'a"b', r'a\b', r'a$b', 'a;b', 'a[b']) {
        expect(MainTrafficInstaller.validName(bad), isFalse, reason: bad);
      }
    });
  });

  group('من التطبيق', () {
    test('قراءتان بفاصل دقيقة ⇒ عيّنةٌ تُرسل؛ عدّادٌ نقص ⇒ لا شيء', () async {
      var t = _m(100);
      final reads = [(rx: 0, tx: 0), (rx: 2250000000, tx: 150000000), (rx: 10, tx: 10)];
      var i = 0;
      final sent = <Map<String, int>>[];
      MainTrafficStore.nowMs = () => t;
      MainTrafficStore.credsOf = (id) async => const {};
      MainTrafficStore.readCounters = ({required ip, protocol, apiPort, required creds, required iface}) async => reads[i++];
      MainTrafficStore.postSamples = (l) async {
        sent.addAll(l);
        return l.length;
      };
      final s = MainTrafficStatus.fromJson(statusJson(config: cfgJson(method: 'app')));
      expect(await MainTrafficStore.sampleOnce(s), isNull);
      t += 60000;
      final one = await MainTrafficStore.sampleOnce(s);
      expect(one, {'at_ms': t, 'rx_bps': 300000000, 'tx_bps': 20000000});
      expect(sent.length, 1);
      t += 60000;
      expect(await MainTrafficStore.sampleOnce(s), isNull);
      // push لا يقرأ من التطبيق
      expect(await MainTrafficStore.sampleOnce(MainTrafficStatus.fromJson(statusJson(config: cfgJson()))), isNull);
    });
  });

  group('النصوص', () {
    test('المعدّل والحجم ووقت بغداد و«قبل…»', () {
      expect(MtText.rate(268000000), ('268', 'Mbps'));
      expect(MtText.rate(38500000), ('38.5', 'Mbps'));
      expect(MtText.rate(1250000000), ('1.25', 'Gbps'));
      expect(MtText.rate(820000), ('820', 'Kbps'));
      expect(MtText.rate(null), ('—', ''));
      expect(MtText.bytes(1700000000000), '1.7 TB');
      expect(MtText.bytes(820000000000), '820 GB');
      expect(MtText.axis(300000000), '300M');
      expect(MtText.axis(1500000000), '1.5G');
      expect(MtText.hhmm(_m(21 * 60 + 10)), '21:10');
      expect(MtText.hhmm(_day), '00:00');
      expect(MtText.ago(_m(10), _m(11)), 'قبل دقيقة');
      expect(MtText.ago(_m(0), _m(5)), 'قبل 5 دقائق');
      expect(MtText.ago(_m(0), _m(120)), 'قبل ساعتين');
      expect(MtChartPainter.niceMax(303000000), 450000000);
      expect(MtChartPainter.niceMax(90000000), 120000000);
      expect(MtChartPainter.niceMax(0), 3000000);
    });
  });

  group('البطاقة', () {
    Future<void> pumpCard(WidgetTester t, MainTrafficStatus? s, {double width = 400, double scale = 1.0, Widget? child}) async {
      MainTrafficStore.fetch = () async => s;
      t.view.physicalSize = Size(width, 1600);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: Size(width, 1600), textScaler: TextScaler.linear(scale)),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: child ?? const MainTrafficCard()))),
          ),
        ),
      ));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
    }

    Future<void> done(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump();
    }

    testWidgets('غير مفتوح ⇒ لا شيء', (t) async {
      await pumpCard(t, MainTrafficStatus.off);
      expect(find.byKey(const ValueKey('mt-ask')), findsNothing);
      expect(find.byKey(const ValueKey('mt-panel')), findsNothing);
      await done(t);
    });

    testWidgets('قبل الإضافة: يطلب السيرفر ويقترح «سيرفر التوزيع»؛ «ليس الآن» يخفيها', (t) async {
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson()));
      expect(find.text('اعرف حركة الإنترنت في شبكتك'), findsOneWidget);
      expect(find.text('سيرفر التوزيع'), findsOneWidget);
      expect(find.text('أضِف السيرفر الرئيسيّ'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('mt-later')));
      await t.pump();
      expect(find.byKey(const ValueKey('mt-ask')), findsNothing);
      expect(MainTrafficStore.hidden.value, isTrue);
      await done(t);
    });

    testWidgets('قبل الإضافة بلا «إدارة الأجهزة» ⇒ لا شيء', (t) async {
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson(canEdit: false)));
      expect(find.byKey(const ValueKey('mt-ask')), findsNothing);
      await done(t);
    });

    testWidgets('بلا قراءةٍ لحظيّة: معدّل آخر دقيقة (لا «مباشر») والرسمة والأعلى والمتوسّط والأدنى والاستهلاك — وسبب غياب اللحظيّ', (t) async {
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson(config: cfgJson())));
      expect(find.text('حركة المرور'), findsOneWidget);
      // «مباشر» للقراءة اللحظيّة وحدها — بلاغ الدقيقة يُقال بعمره
      expect(find.text('مباشر'), findsNothing);
      expect(find.text('قبل دقيقة'), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-live-hint')), findsOneWidget);
      expect(find.textContaining('المعروض معدّل آخر دقيقة.'), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-live-vpn')), findsNothing);
      expect(find.text('268'), findsOneWidget);
      expect(find.text('38.0'), findsOneWidget);
      expect(find.byType(MtChart), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-max')), findsOneWidget);
      expect(find.textContaining('21:10'), findsOneWidget);
      expect(find.textContaining('05:40'), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-volume')), findsOneWidget);
      expect(find.textContaining('1.9 TB'), findsOneWidget);
      expect(find.textContaining('قُرئ'), findsOneWidget);
      await done(t);
    });

    testWidgets('ساكت: «السيرفر لا يرسل الآن» بآخر قراءة و«افحص الربط»', (t) async {
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson(config: cfgJson(fresh: false, lastAt: _m(1371)))));
      expect(find.text('السيرفر لا يرسل الآن'), findsOneWidget);
      expect(find.text('آخر قراءة قبل 10 دقائق.'), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-reach')), findsOneWidget);
      await done(t);
    });

    testWidgets('لم تصل قراءة: «ننتظر أوّل قراءة» — وبعد ٣ دقائق بلا بلاغ «لم يصلنا شيء» و«افحص الربط»', (t) async {
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson(config: cfgJson(reading: false, fresh: false, installed: _m(1380)))));
      expect(find.text('ننتظر أوّل قراءة'), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-reach')), findsNothing);
      await done(t);
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson(config: cfgJson(reading: false, fresh: false, installed: _m(1370)))));
      expect(find.text('لم يصلنا شيءٌ من السيرفر بعد'), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-reach')), findsOneWidget);
      await done(t);
    });

    testWidgets('المنفذ غاب ⇒ تحذيرٌ باسمه و«اختر المنفذ»؛ الجهاز حُذف ⇒ تحذيره', (t) async {
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson(config: cfgJson(noIface: true))));
      expect(find.textContaining('لم يعد موجوداً على السيرفر'), findsOneWidget);
      expect(find.text('اختر المنفذ'), findsOneWidget);
      await done(t);
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson(config: cfgJson(missing: true))));
      expect(find.textContaining('حُذف من «الأجهزة»'), findsOneWidget);
      await done(t);
    });

    testWidgets('٣٢٠ بخطٍّ ١٫٢ ⇒ بلا قصٍّ ولا فيض', (t) async {
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson(config: cfgJson())), width: 320, scale: 1.2);
      expect(t.takeException(), isNull);
      await done(t);
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson()), width: 320, scale: 1.2);
      expect(t.takeException(), isNull);
      await done(t);
    });

    testWidgets('«الترابط»: مدخل الإنترنت بالاسم والمعدّلين؛ بلا سيرفر ⇒ دعوةٌ لإضافته', (t) async {
      MainTrafficStore.status.value = MainTrafficStatus.fromJson(statusJson(config: cfgJson()));
      await pumpCard(t, MainTrafficStore.status.value, child: const MainTrafficEntry());
      expect(find.text('الإنترنت ← سيرفر التوزيع'), findsOneWidget);
      expect(find.text('268 Mbps'), findsOneWidget);
      await done(t);
      MainTrafficStore.status.value = MainTrafficStatus.fromJson(statusJson());
      await pumpCard(t, MainTrafficStore.status.value, child: const MainTrafficEntry());
      expect(find.byKey(const ValueKey('mt-entry-add')), findsOneWidget);
      await done(t);
    });
  });
}
