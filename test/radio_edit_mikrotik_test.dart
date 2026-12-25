import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/mikrotik_radio_edit.dart';
import 'package:rad_mysvcs/models/radio_edit.dart';

import 'support/fake_routeros.dart';

/// «تعديل إعدادات الراديو» على ميكروتك — الجلسة الحقيقيّة (الـAPI الثنائيّ على loopback) أمام جهازٍ وهميّ **بحالٍ تتغيّر**:
/// واجهةٌ تُكتب، ومهمّةٌ مجدولة تُضاف وتُقرأ وتُحذف وتُنفَّذ، وساعة. الترتيب الذي يُثبَت: التراجع يُسلَّح ويُقرأ **قبل** أيّ
/// تغيير، وكلّ ما لم يتأكّد ⇒ لا تغيير.
class RosRadio {
  RosRadio(this.ros) {
    ros.onCommand = _on;
  }

  final FakeRouterOs ros;

  Map<String, String> wlan = {
    '.id': '*5',
    'name': 'wlan1',
    'mode': 'ap-bridge',
    'disabled': 'false',
    'running': 'true',
    'frequency': '5385',
    'channel-width': '20mhz',
    'band': '5ghz-a/n',
    'scan-list': '5200-5400',
    'tx-power-mode': 'default',
    'ssid': 'Tower-1',
    'wireless-protocol': 'any',
  };
  List<Map<String, String>> extra = [];
  int clients = 12;
  Map<String, String>? sched;

  /// ثواني اليوم على ساعة الراوتر.
  int clock = 16 * 3600 + 40 * 60;
  bool canWrite = true;
  String? refuseSet;

  /// `next-run` كما يكتبه هذا الجهاز: 'ok' (وقتٌ فقط «06:07:00» — كما ردّ BaseBox 5 / 6.49.19 حيّاً) · 'dated' (تاريخٌ ووقت) ·
  /// 'empty' · 'startup'.
  String nextRun = 'ok';

  /// «00:01:30» ⇒ «1m30s» — صيغة المدّة في ردّ الجهاز الحقيقيّ.
  static String _span(String hms) {
    final s = _secs(hms);
    final h = s ~/ 3600, m = (s % 3600) ~/ 60, x = s % 60;
    return '${h > 0 ? '${h}h' : ''}${m > 0 ? '${m}m' : ''}${x > 0 || s == 0 ? '${x}s' : ''}';
  }

  /// يقطع الاتّصال عند `set` (بعد أن يطبّقه).
  bool dropOnSet = false;

  /// يحذف المهمّة قبل «ثبّت» (انتهت مهلتها).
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

  /// المهمّة تعمل: سكربتها يُنفَّذ كما يقرؤه الراوتر — صيغته تُفسَّر هنا باستقلالٍ عن كود التطبيق.
  void fire() {
    final s = sched;
    if (s == null) return;
    final m = RegExp(r'^/interface wireless set \[find where name="([^"]+)"\] (.*); /system scheduler remove \[find where name="([^"]+)"\]$')
        .firstMatch(s['on-event']!);
    if (m == null) throw StateError('سكربتٌ لا يفهمه الراوتر: ${s['on-event']}');
    if (m.group(1) != wlan['name']) throw StateError('واجهةٌ أخرى');
    for (final kv in RegExp(r'([a-z\-]+)="((?:[^"\\]|\\.)*)"').allMatches(m.group(2)!)) {
      wlan[kv.group(1)!] = kv.group(2)!.replaceAllMapped(RegExp(r'\\(.)'), (x) => x.group(1)!);
    }
    if (wlan['tx-power-mode'] == 'default') wlan.remove('tx-power');
    // [selfRemoves] false: راوترٌ يرفض حذف المهمّة من سكربتها (صلاحيّات) — تبقى وعدّادها يزيد
    if (m.group(3) == s['name'] && selfRemoves) {
      sched = null;
    } else {
      s['run-count'] = '${(int.tryParse(s['run-count'] ?? '0') ?? 0) + 1}';
    }
  }

  bool selfRemoves = true;

  List<List<String>> _rows(Iterable<Map<String, String>> rows) => [
        for (final r in rows) ['!re', for (final e in r.entries) '=${e.key}=${e.value}'],
        ['!done'],
      ];

  List<List<String>> _trap(String msg) => [
        ['!trap', '=message=$msg'],
        ['!done'],
      ];

  FutureOr<List<List<String>>?> _on(String cmd, Map<String, String> p, List<String> sentence) {
    switch (cmd) {
      case '/interface/wireless/print':
        return _rows([wlan, ...extra]);
      case '/interface/wireless/monitor':
        final name = p['numbers'];
        if (name == wlan['name']) {
          final w = wlan['channel-width']!;
          final ch = w == '20mhz' ? '${wlan['frequency']}/20/an' : '${wlan['frequency']}/20-${w.split('-').last}/an';
          return _rows([
            {'status': 'running-ap', 'channel': ch, 'registered-clients': '$clients', 'wireless-protocol': '802.11'},
          ]);
        }
        final v = extra.where((e) => e['name'] == name).firstOrNull;
        if (v == null) return _trap('no such item');
        return _rows([
          {'status': 'running-ap', 'registered-clients': v['_clients'] ?? '0'},
        ]);
      case '/interface/wireless/info/allowed-channels':
        return _rows([
          {'channels': [for (var f = 5180; f <= 5825; f += 5) '$f/20/an'].join(',')},
        ]);
      case '/system/clock/print':
        return _rows([
          {'time': _hms(clock), 'date': 'dec/25/2026'},
        ]);
      case '/system/scheduler/print':
        final want = sentence.where((w) => w.startsWith('?name=')).map((w) => w.substring(6)).firstOrNull;
        final s = sched;
        if (s == null || (want != null && s['name'] != want)) return _rows(const []);
        return _rows([s]);
      case '/system/scheduler/add':
        writes.add(sentence);
        if (!canWrite) return _trap('not enough permissions (9)');
        if (sched != null) return _trap('failure: item with such name already exists');
        final next = switch (nextRun) {
          'empty' => '',
          'startup' => '',
          'dated' => 'dec/25/2026 ${_hms(clock + _secs(p['interval']!))}',
          _ => _hms(clock + _secs(p['interval']!)),
        };
        sched = {
          '.id': '*1F',
          'name': p['name']!,
          'interval': _span(p['interval']!),
          'on-event': p['on-event']!,
          'disabled': 'false',
          'run-count': '0',
          'start-time': nextRun == 'startup' ? 'startup' : _hms(clock),
          if (next.isNotEmpty) 'next-run': next,
        };
        return [
          ['!done', '=ret=*1F'],
        ];
      case '/system/scheduler/remove':
        writes.add(sentence);
        if (sched == null || sched!['.id'] != p['.id']) return _trap('no such item');
        sched = null;
        return [
          ['!done'],
        ];
      case '/interface/wireless/set':
        writes.add(sentence);
        if (!canWrite) return _trap('not enough permissions (9)');
        if (refuseSet != null) return _trap(refuseSet!);
        if (p['.id'] != wlan['.id']) return _trap('no such item');
        for (final e in p.entries) {
          if (e.key != '.id') wlan[e.key] = e.value;
        }
        if (wlan['tx-power-mode'] == 'default') wlan.remove('tx-power');
        if (dropOnSet) {
          ros.closeAfter = true;
          return const [];
        }
        return [
          ['!done'],
        ];
    }
    return null;
  }
}

void main() {
  late FakeRouterOs ros;
  late RosRadio dev;
  final t0 = DateTime(2026, 12, 25, 16, 40);

  setUp(() async {
    ros = FakeRouterOs();
    await ros.start();
    dev = RosRadio(ros);
    MikrotikRadioEdit.clock = () => t0;
    // لا SSH في هذا الملفّ: الرجوع إليه «لا يُوصَل» — ولا اتّصال حقيقيّ بمنفذ 22 على جهاز الاختبار
    MikrotikRadioEdit.sshConnect = ({required ip, required port, required user, required pass, required timeout, required onFail}) async {
      onFail(false, false);
      return null;
    };
  });
  tearDown(() async {
    MikrotikRadioEdit.resetForTest();
    await ros.stop();
  });

  Future<MikrotikRadioEdit> open({String? iface, Duration timeout = const Duration(seconds: 8)}) => MikrotikRadioEdit.open(
      ip: '127.0.0.1', protocol: 'api', apiPort: ros.port, creds: {'user': 'admin', 'pass': 'mt-pass'}, iface: iface, timeout: timeout);

  List<String> cmds() => [for (final s in ros.sentences) s.first];
  Matcher fails(String part, {String? code}) => throwsA(isA<RadioEditException>()
      .having((e) => e.message, 'message', contains(part))
      .having((e) => e.code, 'code', code ?? anything));

  group('القراءة', () {
    test('إعداد الراديو وحاله: التردّد والعرض والمتّصلون والمسموح — ولا كتابة', () async {
      final s = await open();
      final st = await s.read();
      expect((st.kind, st.iface, st.isAp, st.freqMhz, st.widthMhz, st.blocksBelow, st.txPower, st.ssid, st.scanList, st.clients),
          (RadioEditKind.routerOs, 'wlan1', true, 5385, 20, 0, null, 'Tower-1', '5200-5400', 12));
      expect('${st.liveBand}', '5385/20 [5375–5395]');
      expect((st.allowedFreqs.first, st.allowedFreqs.last, st.allowedFreqs.length), (5180, 5825, 130));
      expect(st.pending, isNull);
      expect(dev.writes, isEmpty);
      await s.close();
    });
    test('عرض 40 لأسفل وباورٌ ثابت يُقرآن بموضعهما وقيمتهما', () async {
      dev.wlan['channel-width'] = '20/40mhz-eC';
      dev.wlan['tx-power-mode'] = 'all-rates-fixed';
      dev.wlan['tx-power'] = '23';
      final s = await open();
      final st = await s.read();
      expect((st.widthMhz, st.blocksBelow, st.txPower), (40, 1, 23));
      expect('${st.band}', '5385/40 [5355–5395]');
      await s.close();
    });
    test('المتّصلون = على الراديو وواجهاته الافتراضيّة؛ والافتراضيّة ليست راديو يُعدَّل', () async {
      dev.extra = [
        {'.id': '*9', 'name': 'wlan2', 'mode': 'ap-bridge', 'disabled': 'false', 'master-interface': 'wlan1', 'ssid': 'Guest', '_clients': '3'},
      ];
      final s = await open(iface: 'wlan2');
      final st = await s.read();
      expect((st.iface, st.clients), ('wlan1', 15));
      await s.close();
    });
    test('جهازٌ بلا قائمة wireless ⇒ رسالةٌ تسمّي السبب', () async {
      ros.onCommand = null;
      final s = await open();
      await expectLater(s.read(), fails('واجهات wireless', code: 'unsupported'));
      await s.close();
    });
    test('SNMP وكلمة سرٍّ خاطئة ومنفذٌ مقفل: كلٌّ برسالته قبل أيّ أمر', () async {
      await expectLater(MikrotikRadioEdit.open(ip: '127.0.0.1', protocol: 'snmp', creds: {'community': 'public'}), fails('SNMP'));
      await expectLater(
          MikrotikRadioEdit.open(ip: '127.0.0.1', protocol: 'api', apiPort: ros.port, creds: {'user': 'admin', 'pass': 'x'}),
          fails('كلمة المرور', code: 'auth'));
      final port = ros.port;
      await ros.stop();
      await expectLater(MikrotikRadioEdit.open(ip: '127.0.0.1', protocol: 'api', apiPort: port, creds: {'user': 'admin', 'pass': 'mt-pass'}),
          fails('منفذ الـAPI', code: 'net'));
      ros = FakeRouterOs();
      await ros.start();
    });
  });

  group('التطبيق: التراجع أوّلاً', () {
    test('الترتيب: إضافة المهمّة ⇒ قراءتها وساعة الراوتر ⇒ التغيير — والقيم بحروفها', () async {
      final s = await open();
      final st = await s.read();
      final plan = RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700, widthMhz: 40, blocksBelow: 0));
      ros.sentences.clear();
      final p = await s.apply(plan);
      expect(cmds(), [
        '/system/scheduler/print', // لا تغيير سابق معلّق
        '/system/scheduler/add',
        '/system/scheduler/print',
        '/system/clock/print',
        '/interface/wireless/set',
      ]);
      final add = ros.sentences[1];
      expect(add, contains('=name=ms-radio-undo'));
      expect(add, contains('=interval=00:01:30'));
      expect(add, contains('=policy=read,write'));
      expect(
          add,
          contains('=on-event=/interface wireless set [find where name="wlan1"] frequency="5385" channel-width="20mhz"; '
              '/system scheduler remove [find where name="ms-radio-undo"]'));
      expect(ros.sentences.last, ['/interface/wireless/set', '=.id=*5', '=frequency=5700', '=channel-width=20/40mhz-Ce']);
      expect((p.token, p.deadline), ('*1F', t0.add(const Duration(seconds: 90))));
      expect(p.undo, {'frequency': '5385', 'channel-width': '20mhz'});
      expect((dev.wlan['frequency'], dev.wlan['channel-width']), ('5700', '20/40mhz-Ce'));
      expect(dev.sched, isNotNull);
      await s.close();
    });
    test('«ثبّت»: تُحذف المهمّة ويبقى الجديد', () async {
      final s = await open();
      final st = await s.read();
      final p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)));
      await s.confirm(p);
      expect(dev.sched, isNull);
      expect(dev.wlan['frequency'], '5700');
      final after = await s.read(full: false);
      expect((after.freqMhz, after.pending), (5700, null));
      await s.close();
    });
    test('لم يُثبَّت: المهمّة تعمل ⇒ الجهاز على إعداده القديم، و«ثبّت» بعدها يقول انتهت المهلة', () async {
      final s = await open();
      final st = await s.read();
      final p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700, widthMhz: 40, blocksBelow: 1, scanList: '5180-5825')));
      expect((dev.wlan['frequency'], dev.wlan['channel-width'], dev.wlan['scan-list']), ('5700', '20/40mhz-eC', '5180-5825'));
      dev.fire();
      expect((dev.wlan['frequency'], dev.wlan['channel-width'], dev.wlan['scan-list']), ('5385', '20mhz', '5200-5400'));
      expect(dev.sched, isNull);
      await expectLater(s.confirm(p), fails('انتهت المهلة', code: 'expired'));
      await s.close();
    });
    test('🚨 مهمّةٌ عملت ولم تحذف نفسها: أوّل قراءةٍ تحذفها — لا تبقى تعيد الإعداد القديم فوق كلّ تغييرٍ لاحق', () async {
      dev.selfRemoves = false;
      final s = await open();
      final st = await s.read();
      await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)));
      dev.fire();
      expect((dev.wlan['frequency'], dev.sched != null), ('5385', true), reason: 'رجع، والمهمّة عالقة');
      final after = await s.read(full: false);
      expect(after.pending, isNull, reason: 'ليست تغييراً معلّقاً: عملت وانتهت');
      expect(dev.sched, isNull, reason: 'حُذفت');
      // وتغييرٌ جديد يمضي
      final p = await s.apply(RadioEditPlanner.plan(after, const RadioTarget(freqMhz: 5600)));
      await s.confirm(p);
      expect((dev.wlan['frequency'], dev.sched), ('5600', null));
      await s.close();
    });
    test('«ارجع الآن»: القديم يُكتب والمهمّة تُحذف', () async {
      final s = await open();
      final st = await s.read();
      final p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)));
      await s.revert(p);
      expect((dev.wlan['frequency'], dev.sched), ('5385', null));
      expect(dev.writes.last.first, '/system/scheduler/remove');
      await s.close();
    });
    test('الباور من الافتراضيّ: التراجع يعيد الوضع الافتراضيّ (بلا قيمةٍ عالقة)', () async {
      final s = await open();
      final st = await s.read();
      await s.apply(RadioEditPlanner.plan(st, const RadioTarget(txPower: 18)));
      expect((dev.wlan['tx-power-mode'], dev.wlan['tx-power']), ('all-rates-fixed', '18'));
      dev.fire();
      expect((dev.wlan['tx-power-mode'], dev.wlan['tx-power']), ('default', null));
      await s.close();
    });
    test('اسم شبكةٍ فيه علامات تنصيص ودولار: يدخل سكربت التراجع مهرَّباً ويعود حرفاً', () async {
      dev.wlan['ssid'] = r'T"1 $x\y';
      final s = await open();
      final st = await s.read();
      await s.apply(RadioEditPlanner.plan(st, const RadioTarget(ssid: 'Tower-2')));
      expect(dev.wlan['ssid'], 'Tower-2');
      dev.fire();
      expect(dev.wlan['ssid'], r'T"1 $x\y');
      await s.close();
    });
  });

  group('ما لم يتأكّد ⇒ لا تغيير', () {
    Future<void> expectNoChange(Future<void> Function(MikrotikRadioEdit s, RadioPlan plan) body) async {
      final s = await open();
      final st = await s.read();
      final plan = RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700));
      await body(s, plan);
      expect(dev.wlan['frequency'], '5385', reason: 'الجهاز لم يتغيّر');
      expect(dev.sched, isNull, reason: 'لا مهمّة عالقة');
      await s.close();
    }

    test('حسابٌ بلا صلاحيّة الكتابة: يُرفض عند التسليح ولا يُرسل التغيير أصلاً', () async {
      dev.canWrite = false;
      await expectNoChange((s, plan) async {
        await expectLater(s.apply(plan), fails('للقراءة فقط', code: 'perm'));
        expect(dev.writes.map((w) => w.first), ['/system/scheduler/add']);
      });
    });
    test('المهمّة أُضيفت بلا موعد (next-run فارغ): تُحذف ولا تغيير', () async {
      dev.nextRun = 'empty';
      await expectNoChange((s, plan) async {
        await expectLater(s.apply(plan), fails('لم يسلّح التراجع', code: 'unsupported'));
        expect(dev.writes.map((w) => w.first), ['/system/scheduler/add', '/system/scheduler/remove']);
      });
    });
    test('موعدٌ أبعد من المهلة (ساعة الراوتر قفزت): تُحذف ولا تغيير', () async {
      await expectNoChange((s, plan) async {
        final orig = ros.onCommand!;
        ros.onCommand = (cmd, p, sentence) {
          if (cmd == '/system/clock/print') dev.clock -= 600; // الراوتر يقول إنّ الموعد بعد 11.5 دقيقة
          return orig(cmd, p, sentence);
        };
        await expectLater(s.apply(plan), fails('لم يسلّح التراجع'));
      });
    });
    test('الجهاز رفض القيمة (trap والاتّصال سليم): يُلغى التسليح ولا تغيير', () async {
      dev.refuseSet = 'failure: frequency 5700 not allowed';
      await expectNoChange((s, plan) async {
        await expectLater(s.apply(plan), fails('frequency 5700 not allowed', code: 'refused'));
        expect(dev.writes.map((w) => w.first), ['/system/scheduler/add', '/interface/wireless/set', '/system/scheduler/remove']);
      });
    });
    test('تغييرٌ سابق لم يُحسم: لا يُسلَّح فوقه ولا يُغيَّر', () async {
      final s = await open();
      final st = await s.read();
      await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)));
      final again = await s.read();
      expect(again.pending, isNotNull);
      dev.writes.clear();
      await expectLater(s.apply(RadioEditPlanner.plan(again, const RadioTarget(freqMhz: 5600))), fails('لم يُثبَّت', code: 'refused'));
      expect(dev.writes, isEmpty);
      expect(dev.wlan['frequency'], '5700');
      await s.close();
    });
    test('مهلةٌ خارج المدى، وخطّةٌ فارغة، وخطّة يوبيكويتي: تُرفض قبل أيّ أمر', () async {
      final s = await open();
      final st = await s.read();
      final plan = RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700));
      ros.sentences.clear();
      await expectLater(s.apply(plan, undoAfter: const Duration(seconds: 10)), fails('مهلة التراجع'));
      await expectLater(s.apply(plan, undoAfter: const Duration(minutes: 11)), fails('مهلة التراجع'));
      await expectLater(s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5385))), fails('لا تغيير'));
      expect(ros.sentences, isEmpty);
      await s.close();
    });
  });

  group('انقطاع الاتّصال بعد التسليح', () {
    test('انقطع عند التغيير: RadioLinkLost بموعد الرجوع، والمهمّة باقيةٌ على الجهاز لترجعه', () async {
      dev.dropOnSet = true;
      final s = await open(timeout: const Duration(seconds: 1));
      final st = await s.read();
      RadioLinkLost? lost;
      try {
        await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)));
      } on RadioLinkLost catch (e) {
        lost = e;
      }
      expect(lost, isNotNull);
      expect((lost!.pending.token, lost.pending.deadline), ('*1F', t0.add(const Duration(seconds: 90))));
      expect(lost.pending.undo, {'frequency': '5385'});
      expect(dev.sched, isNotNull, reason: 'لم تُحذف: هي ما يعيد الجهاز');
      expect(dev.wlan['frequency'], '5700');
      await s.close();
      // الجهاز يرجع وحده
      dev.fire();
      expect(dev.wlan['frequency'], '5385');
    });
    test('جلسةٌ جديدة بعد الانقطاع ترى التغيير المعلّق بقيمه وتثبّته أو ترجعه', () async {
      dev.dropOnSet = true;
      final s = await open(timeout: const Duration(seconds: 1));
      final st = await s.read();
      await expectLater(s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700, widthMhz: 40, blocksBelow: 0))), throwsA(isA<RadioLinkLost>()));
      await s.close();
      dev.dropOnSet = false;
      dev.clock += 30;

      final s2 = await open();
      final now = await s2.read();
      expect(now.freqMhz, 5700);
      expect(now.pending!.undo, {'frequency': '5385', 'channel-width': '20mhz'});
      expect(now.pending!.deadline, t0.add(const Duration(seconds: 60)), reason: 'ما بقي على ساعة الراوتر');
      await s2.revert(now.pending!);
      expect((dev.wlan['frequency'], dev.wlan['channel-width'], dev.sched), ('5385', '20mhz', null));
      await s2.close();
    });
  });

  group('الحراسة', () {
    test('كلّ ما كُتب على الجهاز من الأوامر الثلاثة وحدها', () async {
      final s = await open();
      final st = await s.read();
      final p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700, txPower: 20, ssid: 'T2', scanList: 'default')));
      await s.revert(p);
      final st2 = await s.read();
      final p2 = await s.apply(RadioEditPlanner.plan(st2, const RadioTarget(freqMhz: 5600)));
      await s.confirm(p2);
      await s.close();
      final writeLike = ros.asked.where((c) => !c.endsWith('/print') && !c.endsWith('/monitor') && !c.endsWith('/allowed-channels')).toSet();
      expect(writeLike, MikrotikRadioEdit.writeCommands.toSet());
      expect(ros.asked.where((c) => c.contains('reboot') || c.contains('reset') || c.startsWith('/user') || c.startsWith('/export')), isEmpty);
    });
    test('سكربت التراجع: اسم واجهةٍ أو قيمةٌ بغير ASCII لا يُكتب (null) — ولا يُرسل شيء', () async {
      expect(MikrotikRadioEdit.undoScript('wlan 1', {'frequency': '5385'}), isNull);
      expect(MikrotikRadioEdit.undoScript('wlan1', {'ssid': 'برج'}), isNull);
      expect(MikrotikRadioEdit.undoScript('wlan1', {'ssid': 'a\nb'}), isNull);
      expect(MikrotikRadioEdit.undoScript('wlan1', {'Frequency;x': '1'}), isNull);
      expect(MikrotikRadioEdit.undoScript('wlan1', const {}), isNull);
      dev.wlan['name'] = 'wlan 1';
      final s = await open();
      final st = await s.read();
      await expectLater(s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700))), fails('سكربت التراجع', code: 'unsupported'));
      expect(dev.writes, isEmpty);
      await s.close();
    });
    test('parseUndoScript عكس undoScript؛ وسكربتٌ ليس بصيغتنا ⇒ {}', () {
      final undo = {'frequency': '5385', 'channel-width': '20/40mhz-Ce', 'ssid': r'a"b $c\d', 'scan-list': '5200-5400,default'};
      expect(MikrotikRadioEdit.parseUndoScript(MikrotikRadioEdit.undoScript('wlan1', undo)!), undo);
      expect(MikrotikRadioEdit.parseUndoScript('/system reboot'), isEmpty);
      expect(MikrotikRadioEdit.parseUndoScript(''), isEmpty);
    });
    test('ساعة الراوتر: الصيغ الثلاث، وموعدٌ بعد منتصف الليل', () async {
      expect(MikrotikRadioEdit.secondsOfDay('16:42:37'), 16 * 3600 + 42 * 60 + 37);
      expect(MikrotikRadioEdit.secondsOfDay('dec/25/2026 16:42:37'), 16 * 3600 + 42 * 60 + 37);
      expect(MikrotikRadioEdit.secondsOfDay('2026-12-25 00:00:05'), 5);
      expect(MikrotikRadioEdit.secondsOfDay('startup'), isNull);
      expect(MikrotikRadioEdit.secondsOfDay(''), isNull);
      expect(MikrotikRadioEdit.secondsOfDay('25:00:00'), isNull);
      dev.clock = 23 * 3600 + 59 * 60 + 30; // 23:59:30 ⇒ الموعد 00:01:00
      final s = await open();
      final st = await s.read();
      final p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)));
      expect(p.deadline, t0.add(const Duration(seconds: 90)));
      await s.close();
    });
  });

  group('مهامّ الراوتر الأخرى', () {
    test('🚨 جهازٌ يتجاهل فلتر الاسم ويعيد كلّ مهامّه: مهمّة المالك لا تُعدّ تراجعاً معلّقاً ولا تُحذف أبداً', () async {
      const foreign = ['!re', '=.id=*A', '=name=backup-nightly', '=next-run=03:00:00', '=interval=1d', '=disabled=false', '=on-event=/system backup save', '=run-count=7'];
      final base = ros.onCommand!;
      final removed = <String>[];
      ros.onCommand = (cmd, p, sentence) async {
        if (cmd == '/system/scheduler/remove') removed.add(p['.id'] ?? '');
        final out = await base(cmd, p, sentence);
        if (cmd == '/system/scheduler/print' && out != null) return [foreign, ...out];
        return out;
      };
      final s = await open();
      final st = await s.read();
      expect(st.pending, isNull, reason: 'مهمّة المالك ليست تراجعنا');
      // التسليح يتحقّق من مهمّتنا وحدها بين الصفوف
      final p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)));
      expect(p.token, '*1F');
      await s.revert(p);
      expect(removed, ['*1F']);
      // جهازٌ يرفض القيمة ⇒ يُلغى التسليح: مهمّتنا وحدها
      dev.refuseSet = 'invalid value for argument frequency';
      final again = await s.read();
      await expectLater(s.apply(RadioEditPlanner.plan(again, const RadioTarget(freqMhz: 5705))), fails('رفض الجهاز'));
      expect(removed, ['*1F', '*1F'], reason: 'لم يُحذف «*A» (مهمّة المالك) في أيّ طريق');
      expect((await s.read(full: false)).pending, isNull);
      await s.close();
    });
  });

  group('ردود جهازٍ حقيقيّ — BaseBox 5 · RouterOS 6.49.19 (جملٌ التُقطت بالتجربة الحيّة ٢٥ ديسمبر؛ اسم الشبكة وحده مبدَّل)', () {
    // كلّ جملةٍ هنا كما وصلت من سكتر المالك الفارغ حرفاً — لا كما نتوقّعها
    const wl5420 = '=.id=*2|=name=wlan1|=mode=ap-bridge|=disabled=false|=running=false|=frequency=5420|=channel-width=20mhz|=band=5ghz-a/n|'
        '=scan-list=5200-5300|=tx-power-mode=default|=ssid=Sector-N|=wireless-protocol=any';
    const wlFixed = '=.id=*2|=name=wlan1|=mode=ap-bridge|=disabled=false|=running=false|=frequency=5460|=channel-width=10mhz|=band=5ghz-a/n|'
        '=scan-list=5200-5500|=tx-power=15|=tx-power-mode=all-rates-fixed|=ssid=Sector-N|=wireless-protocol=any';
    const wl40 = '=.id=*2|=name=wlan1|=mode=ap-bridge|=disabled=false|=running=false|=frequency=5440|=channel-width=20/40mhz-Ce|=band=5ghz-a/n|'
        '=scan-list=5200-5300|=tx-power-mode=default|=ssid=Sector-N|=wireless-protocol=any';
    const undo = '/interface wireless set [find where name="wlan1"] frequency="5420"; /system scheduler remove [find where name="ms-radio-undo"]';
    late Map<String, List<List<String>>> said;
    List<String> re(String row) => ['!re', ...row.split('|')];
    const done = ['!done'];

    setUp(() {
      said = {
        '/interface/wireless/print': [re(wl5420), done],
        '/interface/wireless/monitor': [re('=status=running-ap|=channel=5420/20/an|=registered-clients=0|=wireless-protocol=802.11'), done],
        '/interface/wireless/info/allowed-channels': [
          ['!re', '=channels=${[for (var f = 4920; f <= 6100; f += 5) '$f/20/an'].join(',')}'],
          done,
        ],
        '/system/scheduler/print': [done],
        '/system/clock/print': [re('=time=06:05:30'), done],
      };
      ros.onCommand = (cmd, p, sentence) => said[cmd];
    });

    test('القراءة: نقطة وصولٍ بلا متّصلين خاصيّتها running=false — والحال من monitor (تعمل)', () async {
      final s = await open();
      final st = await s.read();
      expect((st.iface, st.isAp, st.freqMhz, st.widthMhz, st.blocksBelow, st.txPower, st.scanList, st.clients, st.protocol),
          ('wlan1', true, 5420, 20, 0, null, '5200-5300', 0, '802.11'));
      expect(st.running, isTrue, reason: 'status=running-ap يحكم، لا خاصيّة running');
      expect('${st.liveBand}', '5420/20 [5410–5430]');
      expect((st.allowedFreqs.length, st.allowedFreqs.first, st.allowedFreqs.last), (237, 4920, 6100));
      expect(st.pending, isNull);
      await s.close();
    });

    test('التسليح: المهمّة تُقرأ «next-run=06:07:00» و«interval=1m30s» وساعة الراوتر 06:05:30 ⇒ الموعد بعد 90 ثانية بالضبط', () async {
      final s = await open();
      final st = await s.read();
      final plan = RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5440));
      expect(MikrotikRadioEdit.undoScript('wlan1', plan.undo), undo, reason: 'السكربت الذي نفّذه الجهاز الحقيقيّ وحذف مهمّته');
      said['/system/scheduler/add'] = [
        ['!done', '=ret=*0'],
      ];
      said['/interface/wireless/set'] = [done];
      // بعد الإضافة يردّ الجهاز بصفّها
      final armed = re('=.id=*0|=name=ms-radio-undo|=next-run=06:07:00|=interval=1m30s|=disabled=false|=on-event=$undo|=run-count=0');
      var added = false;
      ros.onCommand = (cmd, p, sentence) {
        if (cmd == '/system/scheduler/add') added = true;
        if (cmd == '/system/scheduler/print') return added ? [armed, done] : [done];
        return said[cmd];
      };
      final p = await s.apply(plan);
      expect((p.token, p.deadline), ('*0', t0.add(const Duration(seconds: 90))));
      expect(p.undo, {'frequency': '5420'});
      expect(cmds().where((c) => c == '/interface/wireless/set').length, 1);
      // ثمّ عمل السكربت: أعاد التردّد وحذف مهمّته بنفسه ⇒ لا صفّ، ولا حذف منّا
      added = false;
      final after = await s.read(full: false);
      expect(after.pending, isNull);
      expect(cmds().where((c) => c == '/system/scheduler/remove'), isEmpty);
      await s.close();
    });

    test('الحال الحيّة كما يكتبها الجهاز: «5440/20-Ce/an» = 40 لأعلى، «5460/10/an» = 10، والباور الثابت بقيمته', () async {
      said['/interface/wireless/print'] = [re(wl40), done];
      said['/interface/wireless/monitor'] = [re('=status=running-ap|=channel=5440/20-Ce/an|=registered-clients=0|=wireless-protocol=802.11'), done];
      var s = await open();
      var st = await s.read(full: false);
      expect((st.freqMhz, st.widthMhz, st.blocksBelow, '${st.liveBand}'), (5440, 40, 0, '5440/40 [5430–5470]'));
      await s.close();
      said['/interface/wireless/print'] = [re(wlFixed), done];
      said['/interface/wireless/monitor'] = [re('=status=running-ap|=channel=5460/10/an|=registered-clients=0|=wireless-protocol=802.11'), done];
      s = await open();
      st = await s.read(full: false);
      expect((st.freqMhz, st.widthMhz, st.txPower, st.scanList, '${st.liveBand}'), (5460, 10, 15, '5200-5500', '5460/10 [5455–5465]'));
      await s.close();
    });
  });
}
