import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_caps.dart';
import 'package:rad_mysvcs/api/device_changes_api.dart';
import 'package:rad_mysvcs/api/mikrotik_ports.dart';
import 'package:rad_mysvcs/api/mikrotik_radio_edit.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/models/radio_edit.dart';
import 'package:rad_mysvcs/screens/network_devices/router_ports/router_ports_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'sim_el/sim_harness.dart';
import 'support/fake_routeros.dart';

/// «منافذ الراوتر» (٢٦ ديسمبر — السطر ٧ من جدول تعديل الأجهزة): المحرّك الحقيقيّ (الـAPI الثنائيّ على loopback) أمام راوترٍ وهميّ
/// **بحالٍ تتغيّر** — منافذ تُعطَّل وتُشغَّل، ومهمّة رجوعٍ تُضاف وتُقرأ وتُحذف وتُنفَّذ، وساعة — ثمّ الشاشة بسجلّها. الترتيب الذي
/// يُثبَت: الرجوع يُسلَّح ويُقرأ **قبل** التعطيل، وكلّ ما لم يتأكّد ⇒ لا تعطيل.
class RosSwitch {
  RosSwitch(this.ros) {
    ros.onCommand = _on;
  }

  final FakeRouterOs ros;
  final ifaces = <Map<String, String>>[
    {'.id': '*1', 'name': 'ether1', 'type': 'ether', 'disabled': 'false', 'running': 'true', 'comment': 'uplink'},
    {'.id': '*2', 'name': 'ether2', 'type': 'ether', 'disabled': 'false', 'running': 'true'},
    {'.id': '*3', 'name': 'ether3', 'type': 'ether', 'disabled': 'true', 'running': 'false'},
    {'.id': '*4', 'name': 'wlan1', 'type': 'wlan', 'disabled': 'false', 'running': 'true'},
    {'.id': '*5', 'name': 'bridge1', 'type': 'bridge', 'disabled': 'false', 'running': 'true'},
    {'.id': '*F00001', 'name': '<pppoe-user7>', 'type': 'pppoe-in', 'disabled': 'false', 'running': 'true'},
  ];
  Map<String, String> poe = {'ether2': 'auto-on', 'ether3': 'off'};
  bool hasPoe = true;
  Map<String, String>? sched;
  final others = <Map<String, String>>[
    {'.id': '*9', 'name': 'owner-nightly', 'interval': '1d', 'on-event': '/system backup save', 'disabled': 'false', 'run-count': '40'},
  ];

  /// ثواني اليوم على ساعة الراوتر — خاطئةٌ عمداً (كما على السكترين الحقيقيَّين).
  int clock = 6 * 3600 + 5 * 60;
  bool canWrite = true;
  String? refuseSet;
  bool dropOnDisable = false;

  /// طريقٌ يتجاهل كلمات الاستعلام («?…») فيعيد الكلّ.
  bool ignoresQueries = false;

  /// أمرٌ ينقطع الاتّصال عنده بلا ردّ (ولو نُفّذ — [dropApplies]).
  String? dropOn;
  bool dropApplies = false;

  /// كم واجهةً أعادها الراوتر في آخر قراءة (قبل أيّ تصفيةٍ في التطبيق).
  int ifaceRowsSent = -1;
  /// 'ok' بعد المدّة المطلوبة · 'empty' بلا موعد · 'soon' بعد ثوانٍ خمس · 'far' بعد عشر دقائق.
  String nextRun = 'ok';
  String? tamperScript;

  /// راوترٌ يردّ «تمّ» ولا يطبّق (حذف المهمّة / تغيير المنفذ).
  bool removeNoop = false;
  bool setNoop = false;
  final writes = <List<String>>[];

  static String _hms(int s) {
    String two(int n) => n.toString().padLeft(2, '0');
    final x = s % 86400;
    return '${two(x ~/ 3600)}:${two((x % 3600) ~/ 60)}:${two(x % 60)}';
  }

  static int _secs(String hms) {
    final p = hms.split(':').map(int.parse).toList();
    return p[0] * 3600 + p[1] * 60 + p[2];
  }

  Map<String, String> port(String name) => ifaces.firstWhere((i) => i['name'] == name);

  /// استعلام RouterOS كما يوثّقه ميكروتك: «?k=v» تدفع نتيجة المقارنة، «?#|» تجمع آخر اثنتين بـ«أو»، وما بقي يُجمع بـ«و».
  List<Map<String, String>> _match(Iterable<Map<String, String>> rows, List<String> sentence) {
    final q = [for (final w in sentence) if (w.startsWith('?')) w];
    if (q.isEmpty || ignoresQueries) return rows.toList();
    bool ok(Map<String, String> r) {
      final st = <bool>[];
      for (final w in q) {
        if (w == '?#|') {
          final b = st.removeLast(), a = st.removeLast();
          st.add(a || b);
        } else {
          final eq = w.indexOf('=', 1);
          st.add(r[w.substring(1, eq)] == w.substring(eq + 1));
        }
      }
      return st.every((x) => x);
    }

    return rows.where(ok).toList();
  }

  /// المهمّة تعمل: سكربتها يُنفَّذ كما يقرؤه الراوتر — صيغته تُفسَّر هنا باستقلالٍ عن كود التطبيق.
  void fire({bool selfRemoves = true}) {
    final s = sched;
    if (s == null) return;
    final m = RegExp(r'^/interface enable \[find where name="((?:[^"\\]|\\.)*)"\]; /system scheduler remove \[find where name="([^"]+)"\]$').firstMatch(s['on-event']!);
    if (m == null) throw StateError('سكربتٌ لا يفهمه الراوتر: ${s['on-event']}');
    final name = m.group(1)!.replaceAllMapped(RegExp(r'\\(.)'), (x) => x.group(1)!);
    port(name)['disabled'] = 'false';
    if (m.group(2) == s['name'] && selfRemoves) {
      sched = null;
    } else {
      s['run-count'] = '${(int.tryParse(s['run-count'] ?? '0') ?? 0) + 1}';
    }
  }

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
      dropOn = null;
      if (dropApplies) _apply(cmd, p);
      ros.closeAfter = true;
      return const [];
    }
    return _apply(cmd, p, sentence);
  }

  List<List<String>>? _apply(String cmd, Map<String, String> p, [List<String> sentence = const []]) {
    switch (cmd) {
      case '/interface/print':
        final rows = _match(ifaces, sentence);
        ifaceRowsSent = rows.length;
        return _rows(rows);
      case '/interface/ethernet/print':
        if (!hasPoe) return _rows([for (final i in ifaces.where((i) => i['type'] == 'ether')) {'name': i['name']!}]);
        return _rows([
          for (final i in ifaces.where((i) => i['type'] == 'ether')) {'name': i['name']!, if (poe[i['name']] != null) 'poe-out': poe[i['name']]!},
        ]);
      case '/system/clock/print':
        return _rows([
          {'time': _hms(clock), 'date': 'jan/02/1970'},
        ]);
      case '/system/scheduler/print':
        return _rows(_match([...others, if (sched != null) sched!], sentence));
      case '/system/scheduler/add':
        writes.add(sentence);
        if (!canWrite) return _trap('not enough permissions (9)');
        if (sched != null) return _trap('failure: item with such name already exists');
        final next = switch (nextRun) {
          'empty' => '',
          'soon' => _hms(clock + 5),
          'far' => _hms(clock + 600),
          _ => _hms(clock + _secs(p['interval']!)),
        };
        sched = {
          '.id': '*1F',
          'name': p['name']!,
          'interval': '1m30s',
          'on-event': tamperScript ?? p['on-event']!,
          'disabled': 'false',
          'run-count': '0',
          if (next.isNotEmpty) 'next-run': next,
        };
        return [
          ['!done', '=ret=*1F'],
        ];
      case '/system/scheduler/remove':
        writes.add(sentence);
        if (sched != null && sched!['.id'] == p['.id']) {
          if (!removeNoop) sched = null;
          return [
            ['!done'],
          ];
        }
        final other = others.indexWhere((o) => o['.id'] == p['.id']);
        if (other < 0) return _trap('no such item');
        others.removeAt(other);
        return [
          ['!done'],
        ];
      case '/interface/set':
        writes.add(sentence);
        if (!canWrite) return _trap('not enough permissions (9)');
        if (refuseSet != null) return _trap(refuseSet!);
        final i = ifaces.where((x) => x['.id'] == p['.id']).firstOrNull;
        if (i == null) return _trap('no such item');
        if (setNoop) {
          return [
            ['!done'],
          ];
        }
        i['disabled'] = p['disabled'] == 'yes' ? 'true' : 'false';
        if (i['disabled'] == 'true') i['running'] = 'false';
        if (dropOnDisable && p['disabled'] == 'yes') {
          ros.closeAfter = true;
          return const [];
        }
        return [
          ['!done'],
        ];
      case '/interface/ethernet/poe/power-cycle':
        writes.add(sentence);
        if (!canWrite) return _trap('not enough permissions (9)');
        if (poe[p['numbers']] == null) return _trap('input does not match any value of numbers');
        return [
          ['!done'],
        ];
    }
    return null;
  }
}

/// جلسة الشاشة الوهميّة: حالٌ تتغيّر وأعطالٌ تُحقن.
class _Ports implements RouterPortsSession {
  var ports = <RosPort>[
    const RosPort(id: '*1', name: 'ether1', type: 'ether', running: true, comment: 'uplink'),
    const RosPort(id: '*2', name: 'ether2', type: 'ether', running: true, poeOut: 'auto-on'),
    const RosPort(id: '*3', name: 'ether3', type: 'ether', disabled: true, poeOut: 'off'),
    const RosPort(id: '*4', name: 'wlan1', type: 'wlan', running: true),
  ];
  RosPortPending? pending;
  DateTime Function() now = DateTime.now;
  Object? readFails;
  Object? disableFails;
  Object? confirmFails;
  Object? enableFails;
  Object? poeFails;
  final log = <String>[];
  int closed = 0;

  void _set(String name, {required bool disabled}) => ports = [
        for (final p in ports)
          if (p.name == name) RosPort(id: p.id, name: p.name, type: p.type, disabled: disabled, running: !disabled, comment: p.comment, poeOut: p.poeOut) else p,
      ];

  /// الراوتر شغّل المنفذ وحده (انتهت المهلة).
  void fire() {
    final p = pending;
    if (p == null) return;
    _set(p.port, disabled: false);
    pending = null;
  }

  @override
  Future<RosPortsState> read() async {
    log.add('read');
    if (readFails != null) throw readFails!;
    return RosPortsState(ports: List.of(ports), pending: pending);
  }

  @override
  Future<RosPortPending> disable(RosPort p) async {
    log.add('disable ${p.name}');
    final armed = RosPortPending(token: '*1F', port: p.name, deadline: now().add(const Duration(seconds: 90)));
    if (disableFails is PortLinkLost) {
      _set(p.name, disabled: true);
      pending = armed;
      throw PortLinkLost(armed);
    }
    if (disableFails != null) throw disableFails!;
    _set(p.name, disabled: true);
    return pending = armed;
  }

  /// «ثبّت» يصل الراوتر ويُنفَّذ ثمّ يضيع ردّه.
  bool confirmReplyLost = false;

  @override
  Future<void> confirm(RosPortPending p) async {
    log.add('confirm');
    if (confirmReplyLost) {
      confirmReplyLost = false;
      pending = null;
      throw RadioEditException('انقطع الاتّصال بالراوتر أثناء التثبيت — يُقرأ ما تمّ عند عودته', code: 'net');
    }
    if (confirmFails != null) throw confirmFails!;
    pending = null;
  }

  @override
  Future<void> revert(RosPortPending p) async {
    log.add('revert');
    _set(p.port, disabled: false);
    pending = null;
  }

  @override
  Future<void> enable(RosPort p) async {
    log.add('enable ${p.name}');
    if (enableFails != null) throw enableFails!;
    _set(p.name, disabled: false);
  }

  @override
  Future<void> poeCycle(RosPort p) async {
    log.add('poe ${p.name}');
    if (poeFails != null) throw poeFails!;
  }

  @override
  Future<void> close() async => closed++;
}

String _plain(String s) => s.replaceAll(RegExp('[\u2066-\u2069\u2060]'), '');

NetworkDevice _dev({String brand = 'mikrotik', String protocol = 'api', bool creds = true}) => NetworkDevice(
      id: 1514,
      adminId: '2',
      name: 'سويتش البرج',
      type: 'switch',
      brand: brand,
      ip: '10.200.187.2',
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
    late RosSwitch dev;
    late int sshTries;
    final t0 = DateTime(2026, 12, 26, 4, 0);

    setUp(() async {
      ros = FakeRouterOs();
      await ros.start();
      dev = RosSwitch(ros);
      sshTries = 0;
      MikrotikPorts.clock = () => t0;
      MikrotikRadioEdit.sshConnect = ({required ip, required port, required user, required pass, required timeout, required onFail}) async {
        sshTries++;
        onFail(false, false);
        return null;
      };
    });
    tearDown(() async {
      MikrotikPorts.resetForTest();
      MikrotikRadioEdit.resetForTest();
      await ros.stop();
    });

    Future<MikrotikPorts> open({Duration timeout = const Duration(seconds: 8), String protocol = 'api'}) =>
        MikrotikPorts.open(ip: '127.0.0.1', protocol: protocol, apiPort: ros.port, creds: {'user': 'admin', 'pass': 'mt-pass'}, timeout: timeout);
    List<String> cmds() => [for (final s in ros.sentences) s.first];

    test('القراءة: المنافذ والراديوهات وحدها (لا جسور ولا جلسات)، وإعداد الـPoE — ولا كتابة', () async {
      final s = await open();
      final st = await s.read();
      expect([for (final p in st.ports) p.name], ['ether1', 'ether2', 'ether3', 'wlan1']);
      expect([for (final p in st.ports) '${p.disabled}/${p.running}/${p.poeOut}/${p.feedsPoe}'], ['false/true/null/false', 'false/true/auto-on/true', 'true/false/off/false', 'false/true/null/false']);
      expect([st.ports.first.id, st.ports.first.comment, st.ports.first.isEthernet, st.ports.last.isEthernet], ['*1', 'uplink', true, false]);
      expect(st.pending, isNull);
      expect(dev.writes, isEmpty);
      expect(cmds().where(MikrotikPorts.writeCommands.contains), isEmpty);
      await s.close();
    });

    test('راوترٌ بلا PoE: المنافذ بلا تغذية — ولا خطأ', () async {
      dev.hasPoe = false;
      final s = await open();
      expect((await s.read()).ports.every((p) => p.poeOut == null), isTrue);
      await s.close();
    });

    test('🚨 التعطيل: الرجوع يُسلَّح ويُقرأ من الراوتر ثمّ يُعطَّل المنفذ — والموعد بفرق ساعة الراوتر لا بساعته', () async {
      final s = await open();
      final st = await s.read();
      final before = cmds().length;
      final p = await s.disable(st.byName('ether2')!);
      final after = cmds().sublist(before);
      final add = after.indexOf('/system/scheduler/add'), set = after.indexOf('/interface/set');
      expect(add >= 0 && set > add, isTrue, reason: 'التسليح قبل التعطيل');
      expect(after.sublist(add + 1, set), contains('/system/scheduler/print'), reason: 'المهمّة تُقرأ من الراوتر بين التسليح والتعطيل');
      expect(after.sublist(0, add), contains('/system/scheduler/print'), reason: 'ولا تعطيل فوق تعطيلٍ معلّق: يُسأل أوّلاً');
      expect(dev.writes, [
        ['/system/scheduler/add', '=name=ms-port-undo', '=interval=00:01:30',
          '=on-event=/interface enable [find where name="ether2"]; /system scheduler remove [find where name="ms-port-undo"]', '=policy=read,write', '=comment=MyServices: port disable auto-undo'],
        ['/interface/set', '=.id=*2', '=disabled=yes'],
      ]);
      expect(dev.writes.first, MikrotikPorts.armWords(MikrotikPorts.undoScript('ether2')!));
      expect(MikrotikPorts.schedQuery, ['/system/scheduler/print', '?name=ms-port-undo', '=.proplist=.id,name,next-run,interval,disabled,on-event,run-count']);
      expect(ros.sentences.where((x) => x.first == '/system/scheduler/print').every((x) => x.join(' ') == MikrotikPorts.schedQuery.join(' ')), isTrue);
      expect([p.token, p.port, p.deadline], ['*1F', 'ether2', t0.add(const Duration(seconds: 90))]);
      expect(dev.port('ether2')['disabled'], 'true');
      // والحال تُقرأ بالتعطيل المعلّق
      final now = await s.read();
      expect([now.byName('ether2')!.disabled, now.pending!.port, now.pending!.token], [true, 'ether2', '*1F']);
      await s.close();
    });

    test('المهمّة تعمل عند موعدها: المنفذ يعود للعمل والمهمّة تحذف نفسها — بسكربتٍ يفهمه راوترٌ مستقلّ عن كودنا', () async {
      final s = await open();
      await s.disable((await s.read()).byName('ether2')!);
      dev.fire();
      final st = await s.read();
      expect([st.byName('ether2')!.disabled, st.pending], [false, null]);
      expect(dev.others.single['name'], 'owner-nightly', reason: 'مهامّ المالك لم تُمسّ');
      await s.close();
    });

    test('الراوتر رفض التسليح (حساب قراءةٍ فقط) أو لم يسلّح كما طُلب ⇒ لا تعطيل', () async {
      dev.canWrite = false;
      final s = await open();
      final st = await s.read();
      await expectLater(s.disable(st.byName('ether2')!), fails('للقراءة فقط', code: 'perm'));
      expect(dev.port('ether2')['disabled'], 'false');
      // سكربتٌ ليس سكربتنا، أو موعدٌ لا يُقرأ ⇒ يُلغى التسليح ولا يُعطَّل
      dev
        ..canWrite = true
        ..tamperScript = '/interface enable [find where name="ether9"]';
      await expectLater(s.disable(st.byName('ether2')!), fails('لم يسلّح', code: 'unsupported'));
      expect([dev.port('ether2')['disabled'], dev.sched], ['false', null]);
      dev
        ..tamperScript = null
        ..nextRun = 'empty';
      await expectLater(s.disable(st.byName('ether2')!), fails('لم يسلّح', code: 'unsupported'));
      expect([dev.port('ether2')['disabled'], dev.sched], ['false', null]);
      // موعدٌ يسبق أن يحسم الوكيل (ثوانٍ)، أو أبعد ممّا طُلب (المنفذ يبقى مقطوعاً دقائق) ⇒ ليس الرجوع الذي طُلب
      for (final when in ['soon', 'far']) {
        dev.nextRun = when;
        await expectLater(s.disable(st.byName('ether2')!), fails('لم يسلّح', code: 'unsupported'), reason: when);
        expect([dev.port('ether2')['disabled'], dev.sched], ['false', null], reason: when);
      }
      expect(dev.writes.where((w) => w.first == '/interface/set'), isEmpty);
      await s.close();
    });

    test('الراوتر رفض التعطيل ⇒ يُلغى التسليح ولم يُغيَّر شيء', () async {
      dev.refuseSet = 'failure: cannot disable';
      final s = await open();
      await expectLater(s.disable((await s.read()).byName('ether2')!), fails('cannot disable', code: 'refused'));
      expect([dev.port('ether2')['disabled'], dev.sched], ['false', null]);
      await s.close();
    });

    test('🚨 المنفذ كان طريقنا: انقطع الاتّصال بعد التعطيل ⇒ PortLinkLost بموعده، والراوتر يعيده وحده', () async {
      dev.dropOnDisable = true;
      final s = await open(timeout: const Duration(seconds: 2));
      final st = await s.read();
      await expectLater(
          s.disable(st.byName('ether1')!),
          throwsA(isA<PortLinkLost>().having((e) => e.pending.port, 'port', 'ether1').having((e) => e.pending.deadline, 'deadline', t0.add(const Duration(seconds: 90)))));
      expect([dev.port('ether1')['disabled'], dev.sched != null], ['true', true]);
      dev.fire();
      expect([dev.port('ether1')['disabled'], dev.sched], ['false', null]);
      await s.close();
    });

    test('«ثبّت»: المهمّة تُحذف ويبقى المنفذ معطَّلاً؛ وبعد فوات المهلة يُقال «انتهت»', () async {
      final s = await open();
      final p = await s.disable((await s.read()).byName('ether2')!);
      await s.confirm(p);
      expect([dev.sched, dev.port('ether2')['disabled']], [null, 'true']);
      expect(dev.writes.last, ['/system/scheduler/remove', '=.id=*1F']);
      // مهلةٌ سبقت التثبيت
      await s.enable((await s.read()).byName('ether2')!);
      final p2 = await s.disable((await s.read()).byName('ether2')!);
      dev.fire();
      await expectLater(s.confirm(p2), fails('انتهت المهلة', code: 'expired'));
      // المهمّة حذفها غيرنا (ثُبّت من هاتفٍ آخر) والمنفذ معطَّل ⇒ مثبَّت: لا «انتهت المهلة — عاد المنفذ» وهو لم يعد
      await s.enable((await s.read()).byName('ether2')!);
      final px = await s.disable((await s.read()).byName('ether2')!);
      dev.sched = null;
      await s.confirm(px);
      expect([dev.port('ether2')['disabled'], dev.sched], ['true', null]);
      await s.enable((await s.read()).byName('ether2')!);
      // راوترٌ ردّ «تمّ» والمهمّة باقية ⇒ لا يُقال ثُبّت
      final p3 = await s.disable((await s.read()).byName('ether2')!);
      dev.removeNoop = true;
      await expectLater(s.confirm(p3), fails('لم يُلغَ الرجوع'));
      await s.close();
    });

    test('«شغّله الآن»: يُشغَّل ثمّ تُحذف المهمّة', () async {
      final s = await open();
      final p = await s.disable((await s.read()).byName('ether2')!);
      dev.writes.clear();
      await s.revert(p);
      expect(dev.writes, [
        ['/interface/set', '=.id=*2', '=disabled=no'],
        ['/system/scheduler/remove', '=.id=*1F'],
      ]);
      expect([dev.port('ether2')['disabled'], dev.sched], ['false', null]);
      await s.close();
    });

    test('تعطيلٌ معلّق يمنع تعطيلاً ثانياً، والمعطَّل أصلاً يُرفض — بلا أيّ أمر', () async {
      final s = await open();
      final st = await s.read();
      await s.disable(st.byName('ether2')!);
      dev.writes.clear();
      await expectLater(s.disable(st.byName('ether1')!), fails('لم يُحسم', code: 'refused'));
      await expectLater(s.disable(st.byName('ether3')!), fails('معطَّلٌ أصلاً', code: 'refused'));
      expect(dev.writes, isEmpty);
      expect(dev.port('ether1')['disabled'], 'false');
      await s.close();
    });

    test('مهمّةٌ عملت وبقيت (لم تحذف نفسها) تُحذف عند القراءة ولا تُعدّ معلّقة — ومهامّ الراوتر الأخرى لا تُمسّ ولو أعادها الفلتر', () async {
      final s = await open();
      await s.disable((await s.read()).byName('ether2')!);
      dev.fire(selfRemoves: false);
      dev.ignoresQueries = true;
      final st = await s.read();
      expect([st.pending, dev.sched], [null, null]);
      expect(dev.others.single['name'], 'owner-nightly');
      expect(dev.writes.where((w) => w.first == '/system/scheduler/remove').every((w) => w.contains('=.id=*1F')), isTrue);
      await s.close();
    });

    test('🚨 طريقٌ يتجاهل الاستعلام: مهمّتنا المسلَّحة تُقرأ بين مهامّ المالك — لا تُحذف بجريرة مهمّةٍ له عملت، ولا يُحسب موعدٌ بعيد', () async {
      dev.ignoresQueries = true;
      final s = await open();
      final p = await s.disable((await s.read()).byName('ether2')!);
      final st = await s.read();
      expect([st.pending?.token, st.pending?.port, st.pending?.deadline], ['*1F', 'ether2', p.deadline]);
      expect(dev.sched, isNotNull, reason: 'مهمّة الرجوع باقيةٌ على الراوتر');
      expect(dev.others.single['run-count'], '40');
      // موعدٌ لا يُصدَّق (ساعات) ⇒ «مسلَّحٌ ولم يُعرف موعده» لا عدٌّ كاذب
      dev.sched!['next-run'] = RosSwitch._hms(dev.clock + 5 * 3600);
      expect((await s.read()).pending!.deadline, isNull);
      await s.close();
    });

    test('التشغيل: أمرٌ واحد ثمّ تحقّق؛ ورفض الراوتر بنصّه', () async {
      final s = await open();
      await s.enable((await s.read()).byName('ether3')!);
      expect(dev.writes, [
        ['/interface/set', '=.id=*3', '=disabled=no'],
      ]);
      expect(dev.port('ether3')['disabled'], 'false');
      dev.refuseSet = 'failure: busy';
      await expectLater(s.enable(const RosPort(id: '*3', name: 'ether3', type: 'ether', disabled: true)), fails('busy', code: 'refused'));
      await expectLater(s.enable(const RosPort(id: '', name: 'ether3', type: 'ether', disabled: true)), fails('معرّف'));
      // ردّ «تمّ» والمنفذ ما زال معطَّلاً ⇒ لا يُقال شُغّل
      dev
        ..refuseSet = null
        ..setNoop = true
        ..port('ether3')['disabled'] = 'true';
      await expectLater(s.enable(const RosPort(id: '*3', name: 'ether3', type: 'ether', disabled: true)), fails('ما زال معطَّلاً', code: 'unsupported'));
      await s.close();
    });

    test('إعادة تشغيل التغذية: أمرٌ واحد باسم المنفذ ومدّته — والراوتر يعيدها وحده؛ منفذٌ بلا PoE يُرفض بلا أمر', () async {
      final s = await open();
      final st = await s.read();
      await s.poeCycle(st.byName('ether2')!);
      expect(dev.writes, [
        ['/interface/ethernet/poe/power-cycle', '=numbers=ether2', '=duration=5s'],
      ]);
      await expectLater(s.poeCycle(st.byName('ether1')!), fails('بلا تغذية', code: 'refused'));
      await expectLater(s.poeCycle(st.byName('wlan1')!), fails('بلا تغذية', code: 'refused'));
      expect(dev.writes.length, 1);
      dev.canWrite = false;
      await expectLater(s.poeCycle(st.byName('ether2')!), fails('للقراءة فقط', code: 'perm'));
      await s.close();
    });

    test('القائمة تُطلب بأنواعها وحدها: راوترٌ عليه جلسات PPPoE لا يعيدها أصلاً — وطريقٌ يتجاهل الاستعلام يُصفّى في التطبيق', () async {
      expect(MikrotikPorts.ifaceQuery, [
        '/interface/print',
        '?type=ether', '?type=wlan', '?#|', '?type=wifi', '?#|', '?type=cap', '?#|', '?type=lte', '?#|', '?type=w60g', '?#|',
        '=.proplist=.id,name,type,disabled,running,comment',
      ]);
      for (var i = 0; i < 40; i++) {
        dev.ifaces.add({'.id': '*F1${i.toRadixString(16)}', 'name': '<pppoe-u$i>', 'type': 'pppoe-in', 'disabled': 'false', 'running': 'true'});
      }
      final s = await open();
      expect([for (final p in (await s.read()).ports) p.name], ['ether1', 'ether2', 'ether3', 'wlan1']);
      expect(dev.ifaceRowsSent, 4, reason: 'الراوتر نفسه لم يُرسل غير المنافذ والراديوهات');
      expect(ros.sentences.where((x) => x.first == '/interface/print').every((x) => x.join(' ') == MikrotikPorts.ifaceQuery.join(' ')), isTrue);
      dev.ignoresQueries = true;
      expect([for (final p in (await s.read()).ports) p.name], ['ether1', 'ether2', 'ether3', 'wlan1']);
      expect(dev.ifaceRowsSent, 46);
      await s.close();
    });

    test('🚨 قائمةٌ قديمة: منفذٌ تغيّر اسمه أو حُذف أو عُطّل منذ قُرئت ⇒ يُرفض بلا أيّ كتابة (الرجوع بالاسم والتعطيل بالمعرّف)', () async {
      final s = await open();
      final st = await s.read();
      // أُعيدت تسميته على الراوتر: سكربت الرجوع كان سيبحث عن اسمٍ لم يعد موجوداً فيبقى المنفذ معطَّلاً
      dev.port('ether2')['name'] = 'ether2-renamed';
      await expectLater(s.disable(st.byName('ether2')!), fails('تغيّر المنفذ', code: 'refused'));
      // حُذفت الواجهة وأخذت غيرها معرّفها
      dev.ifaces.removeWhere((i) => i['.id'] == '*4');
      dev.ifaces.add({'.id': '*4', 'name': 'wlan9', 'type': 'wlan', 'disabled': 'false', 'running': 'true'});
      await expectLater(s.disable(st.byName('wlan1')!), fails('تغيّر المنفذ', code: 'refused'));
      // عطّله غيرنا في الأثناء
      dev.port('ether1')['disabled'] = 'true';
      await expectLater(s.disable(st.byName('ether1')!), fails('معطَّلٌ أصلاً', code: 'refused'));
      // والتشغيل كذلك: معرّفٌ صار لغير ما عُرض
      dev.port('ether3')['name'] = 'ether3-x';
      await expectLater(s.enable(st.byName('ether3')!), fails('تغيّر المنفذ', code: 'refused'));
      expect(dev.writes, isEmpty);
      expect(dev.sched, isNull);
      await s.close();
    });

    test('🚨 اتّصالٌ انكسر وسط القراءة ≠ «لا مهمّة رجوع»: القراءة تفشل بسببها ولا تُعيد حالاً بلا مهمّة', () async {
      final s = await open(timeout: const Duration(seconds: 2));
      await s.disable((await s.read()).byName('ether2')!);
      dev.dropOn = '/system/scheduler/print';
      await expectLater(s.read(), fails('انقطع الاتّصال', code: 'net'));
      expect(dev.sched, isNotNull, reason: 'المهمّة ما زالت مسلَّحة على الراوتر');
      await s.close();
    });

    test('انقطاعٌ قبل التعطيل (عند التسليح أو قراءته) ⇒ «المنفذ لم يُعطَّل» — لا PortLinkLost ولا أمر تعطيل', () async {
      for (final at in ['/system/scheduler/add', '/system/clock/print']) {
        dev
          ..sched = null
          ..writes.clear()
          ..dropOn = at;
        final s = await open(timeout: const Duration(seconds: 2));
        final st = await s.read();
        dev.dropOn = at;
        await expectLater(s.disable(st.byName('ether2')!), fails('المنفذ لم يُعطَّل', code: 'net'), reason: at);
        expect(dev.port('ether2')['disabled'], 'false', reason: at);
        expect(dev.writes.where((w) => w.first == '/interface/set'), isEmpty, reason: at);
        await s.close();
      }
    });

    test('«ثبّت» أُرسل وانقطع الاتّصال قبل ردّه ⇒ مآلٌ مجهول (net) لا «تعذّر» قاطع', () async {
      final s = await open(timeout: const Duration(seconds: 2));
      final p = await s.disable((await s.read()).byName('ether2')!);
      dev
        ..dropOn = '/system/scheduler/remove'
        ..dropApplies = true;
      await expectLater(s.confirm(p), fails('أثناء التثبيت', code: 'net'));
      expect([dev.sched, dev.port('ether2')['disabled']], [null, 'true'], reason: 'وصل الراوتر ونُفّذ — الردّ وحده ضاع');
      await s.close();
    });

    test('سكربت الرجوع: اسم المنفذ بحروفٍ خاصّة يُنصَّص ويُقرأ كما كُتب؛ وغير اللاتينيّ يُرفض', () {
      const nasty = r'ether5 - "up" $x\y';
      final script = MikrotikPorts.undoScript(nasty)!;
      expect(script, r'/interface enable [find where name="ether5 - \"up\" \$x\\y"]; /system scheduler remove [find where name="ms-port-undo"]');
      expect(MikrotikPorts.portOfUndo(script), nasty);
      expect(MikrotikPorts.portOfUndo('/system reboot'), '');
      expect(MikrotikPorts.portOfUndo('$script; /system reboot'), '');
      expect(MikrotikPorts.undoScript('منفذ'), isNull);
      expect(MikrotikPorts.undoScript(''), isNull);
      expect(MikrotikPorts.undoScript('a\nb'), isNull);
      expect(MikrotikPorts.secondsOfDay('06:07:00'), 6 * 3600 + 7 * 60);
      expect(MikrotikPorts.secondsOfDay('dec/25/2026 23:59:59'), 86399);
      expect(MikrotikPorts.secondsOfDay('25:00:00'), isNull);
    });

    test('⛔ الكتابة أربعة أوامر وحدها، والمهمّة باسمها هي لا باسم مهمّة الراديو', () {
      expect(MikrotikPorts.writeCommands, ['/system/scheduler/add', '/system/scheduler/remove', '/interface/set', '/interface/ethernet/poe/power-cycle']);
      expect(MikrotikPorts.undoName, 'ms-port-undo');
      expect(MikrotikPorts.undoName, isNot(MikrotikRadioEdit.undoName));
      final src = File('lib/api/mikrotik_ports.dart').readAsStringSync();
      for (final banned in ['/system/reboot', '/interface/remove', '/ip/', '/export', '/system/reset', '/user']) {
        expect(src.contains(banned), isFalse, reason: banned);
      }
    });

    test('الـAPI وحده: منفذه المقفل يُقال بسببه، ولا يُجرَّب SSH أصلاً (ولو سُجّل الجهاز به)', () async {
      final port = ros.port;
      await ros.stop();
      await expectLater(MikrotikPorts.open(ip: '127.0.0.1', protocol: 'ssh', apiPort: port, creds: {'user': 'a', 'pass': 'b'}), fails('الـAPI'));
      expect(sshTries, 0);
      await ros.start();
    });
  });

  group('الشاشة', () {
    late _Ports dev;
    late List<String> journal;
    Object? startFails;
    var now = DateTime(2026, 12, 26, 4, 0);

    setUpAll(simSetUpAll);

    setUp(() async {
      await simSetUp();
      PermissionsService.debugSet(isEmployee: false);
      DeviceCaps.resetForTest();
      DeviceCaps.fetch = () async => (enabled: true, caps: ['port:routeros', 'poe:routeros', 'radio:routeros']);
      await DeviceCaps.ensure();
      now = DateTime(2026, 12, 26, 4, 0);
      dev = _Ports()..now = () => now;
      journal = [];
      startFails = null;
      RouterPortsScreen.clock = () => now;
      RouterPortsScreen.opener = (d) async {
        dev.log.add('open');
        return dev;
      };
      DeviceChangesApi.startCall = (id, body) async {
        if (startFails != null) throw startFails!;
        final l = (body['lines'] as List).single as Map;
        journal.add('start $id ${body['kind']}:${body['engine']} ${body['iface']} ${l['what']} ${l['from']}→${l['to']} undo=${body['undo_seconds']}');
        dev.log.add('journal');
        return 500 + journal.where((j) => j.startsWith('start')).length;
      };
      DeviceChangesApi.finishCall = (id, body) async => journal.add('finish $id ${body['outcome']}');
    });

    tearDown(() {
      RouterPortsScreen.resetForTest();
      DeviceChangesApi.resetForTest();
      DeviceCaps.resetForTest();
      PermissionsService.debugReset();
    });

    Future<void> open(WidgetTester t, {double width = 390, bool dark = true, double scale = 1}) async {
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpSim(t, SimVariant(width, dark: dark), settle: false, home: (_) => RouterPortsScreen(device: _dev()));
      t.view.physicalSize = Size(width, 2600);
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
    }

    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 120));
      }
    }

    /// يمرّ الوقت على الهاتف وعلى الشاشة (نبضاتها ومؤقّتها).
    Future<void> pass(WidgetTester t, Duration d) async {
      now = now.add(d);
      await t.pump(d);
      await settle(t);
    }

    Future<void> leave(WidgetTester t) async {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(milliseconds: 50));
    }

    bool has(String key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty;
    String textOf(WidgetTester t, String key) => _plain(t.widget<Text>(find.byKey(ValueKey(key))).data!);
    String noteOf(WidgetTester t, String key) =>
        _plain(t.widget<Text>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Text)).first).data!);

    testWidgets('تفتح: المنافذ بحالها — «عطّل» للعامل، «شغّل» للمعطَّل، و«أعد تشغيل التغذية» لمن يغذّي', (t) async {
      await open(t);
      expect(dev.log, ['open', 'read']);
      for (final n in ['ether1', 'ether2', 'ether3', 'wlan1']) {
        expect(has('port-$n'), isTrue, reason: n);
      }
      expect([has('port-disable-ether1'), has('port-enable-ether1'), has('port-poe-ether1')], [true, false, false]);
      expect([has('port-disable-ether2'), has('port-poe-ether2')], [true, true]);
      expect([has('port-disable-ether3'), has('port-enable-ether3'), has('port-poe-ether3')], [false, true, false]);
      expect(find.text('معطَّل'), findsOneWidget);
      expect(find.text('يغذّي PoE'), findsOneWidget);
      expect(find.text('PoE مطفأة'), findsOneWidget);
      expect(has('ports-armed'), isFalse);
      expect(journal, isEmpty);
      expect(t.takeException(), isNull);
      await leave(t);
    });

    testWidgets('ما لم يفتحه الخادم لا يظهر زرّه: التعطيل وحده، أو التغذية وحدها', (t) async {
      DeviceCaps.fetch = () async => (enabled: true, caps: ['poe:routeros']);
      await DeviceCaps.ensure(force: true);
      await open(t);
      expect([has('port-disable-ether1'), has('port-enable-ether3'), has('port-poe-ether2')], [false, false, true]);
      expect([has('port-disable-ether2'), has('port-disable-wlan1')], [false, false], reason: 'ولا لمنفذٍ ظهر صفّ أزراره لأجل التغذية');
      await leave(t);
      DeviceCaps.fetch = () async => (enabled: true, caps: ['port:routeros']);
      await DeviceCaps.ensure(force: true);
      await open(t);
      expect([has('port-disable-ether1'), has('port-enable-ether3'), has('port-poe-ether2')], [true, true, false]);
      expect([has('port-disable-ether2'), has('port-disable-wlan1')], [true, true]);
      await leave(t);
    });

    testWidgets('🚨 «عطّل»: التأكيد يقول المهلة والقطع؛ ثمّ السجلّ قبل الراوتر؛ ثمّ العدّ — و«ثبّت التعطيل» يُنهيها', (t) async {
      await open(t);
      dev.log.clear();
      await t.tap(find.byKey(const ValueKey('port-disable-ether2')));
      await settle(t);
      expect(find.textContaining('دقيقة ونصف'), findsOneWidget);
      expect(find.textContaining('إن كان اتّصالك بالراوتر يمرّ من هذا المنفذ'), findsOneWidget);
      expect(dev.log, isEmpty, reason: 'قبل التأكيد لا شيء');
      await t.tap(find.text('عطّل المنفذ').last);
      await settle(t);
      expect(dev.log.take(2), ['journal', 'disable ether2']);
      expect(journal, ['start 1514 port:routeros ether2 port_state enabled→disabled undo=90']);
      expect(textOf(t, 'ports-armed-line'), contains('المنفذ ether2 معطَّل تجربةً — يعود للعمل وحده بعد 1:30'));
      expect(has('port-disable-ether1'), isTrue);
      expect(t.widget<OutlinedButton>(find.byKey(const ValueKey('port-disable-ether1'))).onPressed, isNull, reason: 'تعطيلٌ واحد في المرّة');
      await pass(t, const Duration(seconds: 20));
      expect(textOf(t, 'ports-armed-line'), contains('1:1'));
      await t.tap(find.byKey(const ValueKey('ports-confirm')));
      await settle(t);
      expect(dev.log.contains('confirm'), isTrue);
      expect(journal.last, 'finish 501 confirmed');
      expect(noteOf(t, 'ports-result'), 'ثُبّت تعطيل المنفذ ether2.');
      expect(has('ports-armed'), isFalse);
      expect(has('port-enable-ether2'), isTrue);
      await leave(t);
      expect(journal.where((j) => j.contains('left')), isEmpty);
    });

    testWidgets('«إلغاء» في التأكيد لا يسجّل ولا يلمس الراوتر', (t) async {
      await open(t);
      dev.log.clear();
      await t.tap(find.byKey(const ValueKey('port-disable-ether2')));
      await settle(t);
      await t.tap(find.text('إلغاء'));
      await settle(t);
      expect(dev.log, isEmpty);
      expect(journal, isEmpty);
      await leave(t);
    });

    testWidgets('«شغّله الآن»: المنفذ يعمل والسجلّ «reverted»', (t) async {
      await open(t);
      await t.tap(find.byKey(const ValueKey('port-disable-ether2')));
      await settle(t);
      await t.tap(find.text('عطّل المنفذ').last);
      await settle(t);
      await t.tap(find.byKey(const ValueKey('ports-revert')));
      await settle(t);
      expect(journal.last, 'finish 501 reverted');
      expect(noteOf(t, 'ports-result'), 'شُغّل المنفذ ether2 من جديد.');
      expect(has('port-disable-ether2'), isTrue);
      await leave(t);
    });

    testWidgets('لم يُثبَّت: الراوتر أعاد المنفذ وحده ⇒ النتيجة تقول ذلك والسجلّ «auto_reverted»', (t) async {
      await open(t);
      await t.tap(find.byKey(const ValueKey('port-disable-ether2')));
      await settle(t);
      await t.tap(find.text('عطّل المنفذ').last);
      await settle(t);
      await pass(t, const Duration(seconds: 88));
      dev.fire();
      await pass(t, const Duration(seconds: 4));
      expect(journal.last, 'finish 501 auto_reverted');
      expect(noteOf(t, 'ports-result'), contains('عاد المنفذ ether2 للعمل وحده'));
      expect(has('ports-armed'), isFalse);
      await leave(t);
    });

    testWidgets('🚨 المنفذ كان طريقنا: انقطع الاتّصال ⇒ العدّ ظاهرٌ والأزرار معطَّلة؛ ثمّ يعود المنفذ فيعود الاتّصال ويُقرأ المآل', (t) async {
      await open(t);
      dev.disableFails = PortLinkLost(const RosPortPending(token: 'x', port: 'ether1'));
      await t.tap(find.byKey(const ValueKey('port-disable-ether1')));
      await settle(t);
      await t.tap(find.text('عطّل المنفذ').last);
      await settle(t);
      expect(has('ports-link-down'), isTrue);
      expect(t.widget<FilledButton>(find.byKey(const ValueKey('ports-confirm'))).onPressed, isNull);
      expect(t.widget<OutlinedButton>(find.byKey(const ValueKey('ports-revert'))).onPressed, isNull);
      expect(textOf(t, 'ports-armed-line'), contains('ether1'));
      // الطريق مقطوع: القراءة تتعذّر حتى يعود المنفذ
      dev.readFails = RadioEditException('تعذّر الوصول', code: 'net');
      await pass(t, const Duration(seconds: 30));
      expect(has('ports-link-down'), isTrue);
      expect(journal.where((j) => j.startsWith('finish')), isEmpty);
      // انتهت المهلة: الراوتر شغّل المنفذ، فعاد الطريق
      await pass(t, const Duration(seconds: 62));
      dev
        ..fire()
        ..readFails = null;
      await pass(t, const Duration(seconds: 4));
      expect(journal.last, 'finish 501 auto_reverted');
      expect(has('ports-armed'), isFalse);
      expect(has('port-disable-ether1'), isTrue);
      await leave(t);
    });

    testWidgets('لم يعد الاتّصال بعد المهلة وهامشها ⇒ المآل «لم يُعرف» — لا «عاد» ولا «ثُبّت»', (t) async {
      await open(t);
      dev.disableFails = PortLinkLost(const RosPortPending(token: 'x', port: 'ether1'));
      await t.tap(find.byKey(const ValueKey('port-disable-ether1')));
      await settle(t);
      await t.tap(find.text('عطّل المنفذ').last);
      await settle(t);
      dev.readFails = RadioEditException('تعذّر الوصول', code: 'net');
      await pass(t, const Duration(seconds: 100));
      expect(journal.where((j) => j.startsWith('finish')), isEmpty, reason: 'داخل الهامش');
      await pass(t, const Duration(seconds: 60));
      expect(journal.last, 'finish 501 lost');
      expect(noteOf(t, 'ports-result'), contains('لم يُعرف هل عاد المنفذ ether1'));
      await leave(t);
    });

    testWidgets('«ثبّت» بعد فوات المهلة: يقول انتهت — لا «ثُبّت»', (t) async {
      await open(t);
      await t.tap(find.byKey(const ValueKey('port-disable-ether2')));
      await settle(t);
      await t.tap(find.text('عطّل المنفذ').last);
      await settle(t);
      dev.confirmFails = RadioEditException('انتهت المهلة قبل التثبيت — عاد المنفذ للعمل وحده', code: 'expired');
      dev.fire();
      await t.tap(find.byKey(const ValueKey('ports-confirm')));
      await settle(t);
      expect(journal.last, 'finish 501 auto_reverted');
      expect(noteOf(t, 'ports-result'), contains('انتهت المهلة'));
      await leave(t);
    });

    testWidgets('الخادم رفض التسجيل (القدرة لم تُفتح / صلاحيّة): لا يُلمس الراوتر والسبب يُعرض', (t) async {
      await open(t);
      dev.log.clear();
      startFails = DeviceChangeRefused('هذه العمليّة لم تُفتح لحسابك بعد — نفّذها من صفحة الجهاز', code: 'DEVICE_CONFIG_CLOSED');
      await t.tap(find.byKey(const ValueKey('port-disable-ether2')));
      await settle(t);
      await t.tap(find.text('عطّل المنفذ').last);
      await settle(t);
      expect(dev.log, isEmpty);
      expect(noteOf(t, 'ports-error'), contains('لم تُفتح'));
      expect(has('ports-armed'), isFalse);
      await leave(t);
    });

    testWidgets('الراوتر رفض التعطيل: سببه يُعرض والسجلّ «failed» ولا تجربة', (t) async {
      await open(t);
      dev.disableFails = RadioEditException('رفض الراوتر تعطيل المنفذ — لم يُغيَّر شيء: cannot disable', code: 'refused');
      await t.tap(find.byKey(const ValueKey('port-disable-ether2')));
      await settle(t);
      await t.tap(find.text('عطّل المنفذ').last);
      await settle(t);
      expect(journal.last, 'finish 501 failed');
      expect(noteOf(t, 'ports-error'), contains('cannot disable'));
      expect(has('ports-armed'), isFalse);
      await leave(t);
    });

    testWidgets('«شغّل» لمنفذٍ معطَّل: السجلّ ثمّ الراوتر، والمآل «done»', (t) async {
      await open(t);
      dev.log.clear();
      await t.tap(find.byKey(const ValueKey('port-enable-ether3')));
      await settle(t);
      expect(dev.log, ['journal', 'enable ether3', 'read']);
      expect(journal, ['start 1514 port:routeros ether3 port_state disabled→enabled undo=0', 'finish 501 done']);
      expect(noteOf(t, 'ports-result'), 'شُغّل المنفذ ether3.');
      expect(has('port-disable-ether3'), isTrue);
      await leave(t);
    });

    testWidgets('🚨 «أعد تشغيل التغذية»: تأكيدٌ يقول ما يحدث للجهاز؛ السجلّ بنوعه «poe» ثمّ الراوتر — وانقطاعٌ = «lost» وطريقٌ جديد', (t) async {
      await open(t);
      dev.log.clear();
      await t.tap(find.byKey(const ValueKey('port-poe-ether2')));
      await settle(t);
      expect(find.textContaining('خمس ثوانٍ'), findsOneWidget);
      await t.tap(find.text('أعد التشغيل'));
      await settle(t);
      expect(dev.log, ['journal', 'poe ether2', 'read']);
      expect(journal, ['start 1514 poe:routeros ether2 port_poe on→restart undo=0', 'finish 501 done']);
      expect(noteOf(t, 'ports-result'), contains('أُعيد تشغيل تغذية المنفذ ether2'));

      dev.poeFails = RadioEditException('انقطع الاتّصال بالراوتر أثناء إعادة تشغيل التغذية — الراوتر يعيدها وحده بعد 5 ثوانٍ', code: 'net');
      dev.log.clear();
      await t.tap(find.byKey(const ValueKey('port-poe-ether2')));
      await settle(t);
      await t.tap(find.text('أعد التشغيل'));
      await settle(t);
      expect(journal.last, 'finish 502 lost');
      expect(dev.closed, 1);
      expect(dev.log.sublist(dev.log.indexOf('poe ether2') + 1), ['open', 'read']);
      await leave(t);
    });

    testWidgets('موظّفٌ بلا «تعديل الأجهزة»: الأزرار مقفلةٌ بسببها لا مخفيّة — ولا سجلّ ولا راوتر', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: {'devices.view': true});
      await open(t);
      dev.log.clear();
      for (final k in ['port-disable-ether2', 'port-enable-ether3', 'port-poe-ether2']) {
        expect(has(k), isTrue, reason: k);
        await t.tap(find.byKey(ValueKey(k)));
        await settle(t);
        // ولا نافذة تأكيدٍ تُفتح لمن لا يملك الصلاحيّة
        expect(find.text('تعطيل المنفذ'), findsNothing, reason: k);
        expect(find.text('إعادة تشغيل التغذية'), findsNothing, reason: k);
      }
      expect(find.textContaining('تعديل الأجهزة'), findsWidgets);
      expect(dev.log, isEmpty);
      expect(journal, isEmpty);
      await leave(t);
    });

    testWidgets('تعطيلٌ معلّق وُجد عند الفتح: يُعرض ليُحسم — والخروج به لا يكتب سطراً ليس لهذه الشاشة', (t) async {
      dev
        .._set('ether2', disabled: true)
        ..pending = RosPortPending(token: '*1F', port: 'ether2', deadline: now.add(const Duration(seconds: 40)));
      await open(t);
      expect(has('ports-armed'), isTrue);
      expect(textOf(t, 'ports-armed-line'), contains('0:40'));
      await t.tap(find.byKey(const ValueKey('ports-revert')));
      await settle(t);
      expect(dev.log.contains('revert'), isTrue);
      expect(journal, isEmpty, reason: 'لا سطر فتحته هذه الشاشة');
      await leave(t);
    });

    testWidgets('الخروج والتعطيل لم يُحسم: السجلّ «left» — والمنفذ يعود وحده', (t) async {
      await open(t);
      await t.tap(find.byKey(const ValueKey('port-disable-ether2')));
      await settle(t);
      await t.tap(find.text('عطّل المنفذ').last);
      await settle(t);
      await leave(t);
      expect(journal.last, 'finish 501 left');
      expect(dev.closed, 1);
    });

    testWidgets('🚨 «ثبّت» ضاع ردّه: لا «ثُبّت» ولا «تعذّر» قاطع — النبضة تقرأ الراوتر: المهمّة حُذفت والمنفذ معطَّل ⇒ «confirmed»', (t) async {
      await open(t);
      await t.tap(find.byKey(const ValueKey('port-disable-ether2')));
      await settle(t);
      await t.tap(find.text('عطّل المنفذ').last);
      await settle(t);
      dev.confirmReplyLost = true;
      await t.tap(find.byKey(const ValueKey('ports-confirm')));
      await settle(t);
      expect(noteOf(t, 'ports-error'), contains('أثناء التثبيت'));
      expect(journal.where((j) => j.startsWith('finish')), isEmpty, reason: 'المآل لم يُعرف بعد');
      expect(has('ports-armed'), isTrue);
      expect(t.widget<FilledButton>(find.byKey(const ValueKey('ports-confirm'))).onPressed, isNull);
      expect(dev.closed, 1, reason: 'طريقٌ انكسر يُغلق');
      await pass(t, const Duration(seconds: 4));
      expect(journal.last, 'finish 501 confirmed');
      expect(noteOf(t, 'ports-result'), 'ثُبّت تعطيل المنفذ ether2.');
      expect(has('ports-armed'), isFalse);
      await leave(t);
    });

    testWidgets('«ثبّت» رُفض صراحةً ثمّ اختفت المهمّة والمنفذ معطَّل ⇒ ليس تثبيتاً منّا: «lost» ويُقال راجعه', (t) async {
      await open(t);
      await t.tap(find.byKey(const ValueKey('port-disable-ether2')));
      await settle(t);
      await t.tap(find.text('عطّل المنفذ').last);
      await settle(t);
      dev.confirmFails = RadioEditException('تعذّر التثبيت: failure', code: null);
      await t.tap(find.byKey(const ValueKey('ports-confirm')));
      await settle(t);
      expect(noteOf(t, 'ports-error'), contains('تعذّر التثبيت'));
      expect(t.widget<FilledButton>(find.byKey(const ValueKey('ports-confirm'))).onPressed, isNotNull, reason: 'رفضٌ صريح: يُعاد');
      dev.pending = null; // حذفها غيرنا
      await pass(t, const Duration(seconds: 4));
      expect(journal.last, 'finish 501 lost');
      expect(noteOf(t, 'ports-result'), contains('ما زال معطَّلاً'));
      await leave(t);
    });

    testWidgets('تحديثٌ تعذّر والقائمة معروضة: يُقال أنّها آخر ما قُرئ — والزرّ بعده يفتح طريقاً جديداً ويعمل (لا زرّ صامت)', (t) async {
      await open(t);
      dev.readFails = RadioEditException('انقطع الاتّصال بالراوتر — أعد المحاولة', code: 'net');
      await t.tap(find.byKey(const ValueKey('ports-refresh')));
      await settle(t);
      expect(noteOf(t, 'ports-stale'), contains('المعروض آخر ما قُرئ'));
      expect(noteOf(t, 'ports-stale'), contains('انقطع الاتّصال'));
      expect(has('port-ether1'), isTrue);
      expect(dev.closed, 1);
      dev
        ..readFails = null
        ..log.clear();
      await t.tap(find.byKey(const ValueKey('port-enable-ether3')));
      await settle(t);
      expect(dev.log, ['open', 'journal', 'enable ether3', 'read']);
      expect(journal.last, 'finish 501 done');
      expect(has('ports-stale'), isFalse, reason: 'قراءةٌ نجحت');
      // والتعطيل كذلك بعد طريقٍ أُسقط
      dev.readFails = RadioEditException('انقطع', code: 'net');
      await t.tap(find.byKey(const ValueKey('ports-refresh')));
      await settle(t);
      dev
        ..readFails = null
        ..log.clear();
      await t.tap(find.byKey(const ValueKey('port-disable-ether2')));
      await settle(t);
      await t.tap(find.text('عطّل المنفذ').last);
      await settle(t);
      expect(dev.log.take(3), ['open', 'journal', 'disable ether2']);
      expect(has('ports-armed'), isTrue);
      await leave(t);
    });

    testWidgets('الطريق لم يُفتح عند «عطّل»: يُقال ولا يُسجَّل شيء ولا يُلمس الراوتر', (t) async {
      await open(t);
      dev.readFails = RadioEditException('انقطع', code: 'net');
      await t.tap(find.byKey(const ValueKey('ports-refresh')));
      await settle(t);
      dev.log.clear();
      RouterPortsScreen.opener = (d) async => throw RadioEditException('تعذّر الوصول إلى الجهاز', code: 'net');
      await t.tap(find.byKey(const ValueKey('port-disable-ether2')));
      await settle(t);
      await t.tap(find.text('عطّل المنفذ').last);
      await settle(t);
      expect(noteOf(t, 'ports-error'), contains('تعذّر الوصول'));
      expect(dev.log, isEmpty);
      expect(journal, isEmpty);
      await leave(t);
    });

    testWidgets('نبضةٌ وتحديثٌ معاً والطريق مُسقَط ⇒ طريقٌ واحد يُفتح لا اثنان', (t) async {
      await open(t);
      dev.disableFails = PortLinkLost(const RosPortPending(token: 'x', port: 'ether1'));
      await t.tap(find.byKey(const ValueKey('port-disable-ether1')));
      await settle(t);
      await t.tap(find.text('عطّل المنفذ').last);
      await settle(t);
      var opens = 0;
      final gate = Completer<void>();
      RouterPortsScreen.opener = (d) async {
        opens++;
        await gate.future;
        return dev;
      };
      now = now.add(const Duration(seconds: 3));
      await t.pump(const Duration(seconds: 3)); // النبضة تطلب الطريق
      await t.tap(find.byKey(const ValueKey('ports-refresh'))); // والتحديث يطلبه وهو يُفتح
      await t.pump(const Duration(milliseconds: 50));
      gate.complete();
      await settle(t);
      expect(opens, 1);
      await leave(t);
    });

    testWidgets('أُغلقت الشاشة والطريق ما زال يُفتح ⇒ يُغلق حال وصوله (لا اتّصال يبقى مفتوحاً على الراوتر)', (t) async {
      final gate = Completer<void>();
      RouterPortsScreen.opener = (d) async {
        await gate.future;
        return dev;
      };
      await open(t);
      expect(has('ports-loading'), isTrue);
      await leave(t);
      gate.complete();
      await t.pump(const Duration(milliseconds: 50));
      expect(dev.closed, 1);
      expect(dev.log, isEmpty, reason: 'ولا قراءة بعد الإغلاق');
    });

    testWidgets('تعذّرت القراءة: السبب وزرّ إعادةٍ بطريقٍ جديد', (t) async {
      dev.readFails = RadioEditException('هذه العمليّة تحتاج منفذ الـAPI (8728) مفتوحاً على الجهاز (IP ← Services ← api)', code: 'unsupported');
      await open(t);
      expect(find.textContaining('منفذ الـAPI'), findsOneWidget);
      dev.readFails = null;
      dev.log.clear();
      await t.tap(find.byKey(const ValueKey('ports-retry')));
      await settle(t);
      expect(dev.log, ['open', 'read']);
      expect(has('port-ether1'), isTrue);
      await leave(t);
    });

    for (final v in <({double width, bool dark, double scale})>[(width: 320, dark: false, scale: 1.2), (width: 480, dark: true, scale: 1)]) {
      testWidgets('لا فيضان ولا قصّ: ${v.width.toInt()} × خطّ ${v.scale} ${v.dark ? 'داكن' : 'فاتح'} — بأسماء طويلة وتجربةٍ قائمة', (t) async {
        dev.ports = [
          const RosPort(id: '*1', name: 'sfp-sfpplus1-uplink-to-core-router', type: 'ether', running: true, comment: 'الوصلة الرئيسيّة إلى الراوتر الأساسيّ في المقرّ', poeOut: 'forced-on'),
          ...dev.ports,
        ];
        await open(t, width: v.width, dark: v.dark, scale: v.scale);
        expect(t.takeException(), isNull);
        await t.tap(find.byKey(const ValueKey('port-disable-ether2')));
        await settle(t);
        expect(t.takeException(), isNull);
        await t.tap(find.text('عطّل المنفذ').last);
        await settle(t);
        expect(has('ports-armed'), isTrue);
        expect(t.takeException(), isNull);
        await leave(t);
      });
    }
  });

  group('المدخل بصفحة الجهاز', () {
    setUp(DeviceCaps.resetForTest);
    tearDown(DeviceCaps.resetForTest);

    test('يظهر لميكروتك ببيانات دخول — حين فتح الخادم إحدى القدرتين وحدها', () async {
      expect(RouterPortsScreen.supports(_dev()), isTrue);
      expect(RouterPortsScreen.supports(_dev(protocol: 'ssh')), isTrue, reason: 'الـAPI يُجرَّب عند الفتح');
      expect(RouterPortsScreen.supports(_dev(protocol: 'snmp')), isFalse);
      expect(RouterPortsScreen.supports(_dev(creds: false)), isFalse);
      expect(RouterPortsScreen.supports(_dev(brand: 'cisco')), isFalse);
      expect(RouterPortsScreen.available(_dev()), isFalse, reason: 'مغلقةٌ حتى تُجرَّب');
      DeviceCaps.fetch = () async => (enabled: true, caps: ['poe:routeros']);
      await DeviceCaps.ensure();
      expect(RouterPortsScreen.available(_dev()), isTrue);
      DeviceCaps.fetch = () async => (enabled: true, caps: ['port:routeros']);
      await DeviceCaps.ensure(force: true);
      expect(RouterPortsScreen.available(_dev()), isTrue);
      expect(RouterPortsScreen.available(_dev(brand: 'ubnt')), isFalse);
      expect([RouterPortsScreen.capPort, RouterPortsScreen.capPoe], ['port:routeros', 'poe:routeros']);
      // وصف المدخل لا يعد بما لم يُفتح: التعطيل وحده بلا ذكرٍ للتغذية، والتغذية وحدها بلا ذكرٍ للتعطيل
      expect(RouterPortsScreen.tileDetail().contains('PoE'), isFalse);
      DeviceCaps.fetch = () async => (enabled: true, caps: ['poe:routeros']);
      await DeviceCaps.ensure(force: true);
      expect([RouterPortsScreen.tileDetail().contains('PoE'), RouterPortsScreen.tileDetail().contains('تعطيل')], [true, false]);
      DeviceCaps.fetch = () async => (enabled: true, caps: ['poe:routeros', 'port:routeros']);
      await DeviceCaps.ensure(force: true);
      expect([RouterPortsScreen.tileDetail().contains('PoE'), RouterPortsScreen.tileDetail().contains('تعطيل')], [true, true]);
      expect(File('lib/screens/network_devices/network_device_details_screen.dart').readAsStringSync().contains('RouterPortsScreen.available(_d)'), isTrue);
    });
  });
}
