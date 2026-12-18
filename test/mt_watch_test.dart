import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/agent_alerts_mt_api.dart';
import 'package:rad_mysvcs/api/mikrotik_api.dart';
import 'package:rad_mysvcs/api/mikrotik_binary_api.dart';
import 'package:rad_mysvcs/api/routeros_channel.dart';
import 'package:rad_mysvcs/screens/network_devices/mt_watch_card.dart';
import 'package:rad_mysvcs/services/mt_watch_installer.dart';

import 'sim_el/sim_harness.dart';

/// «الإنذار الفوريّ من المايكروتك» (١٢ ديسمبر — الخادم server/agentAlertsMt.js): النماذج وحرّاس الخطّة، المثبِّت على «راوتر» وهميّ
/// يتصرّف كـRouterOS (قوائم بمعرّفات «*N»، print/add/remove/run، الويب لا يعرف «?»)، والبطاقة بحالاتها على كلّ المقاسات.
/// الشكل نفسه جُرِّب حرفاً على RouterOS 6.49.24 و7.25.3 حقيقيّين (CHR) — هنا يُحرس ألّا يتغيّر.

const _tok = 'AbCdEfGhIjKlMnOpQrStUvWxYz012345';

Map<String, dynamic> _planJson({String pk = 'abc123', List<int> ids = const [7, 12]}) => {
      'page_key': pk,
      'major': 7,
      'remove': {'netwatch_prefix': 'mysvcs:$pk:', 'script': 'mysvcs-$pk', 'scheduler': 'mysvcs-$pk'},
      'netwatch': [
        for (final id in ids)
          {
            'host': '10.0.0.$id',
            'interval': '10s',
            'timeout': '3s',
            'comment': 'mysvcs:$pk:$id',
            'up-script': ':do {/tool fetch url="https://pro.mysvcs.net/api/v2/agent-alerts/mt/$_tok/ev\\?d=$id&s=u0" output=none} on-error={}',
            'down-script': ':do {/tool fetch url="https://pro.mysvcs.net/api/v2/agent-alerts/mt/$_tok/ev\\?d=$id&s=d0" output=none} on-error={}',
          },
      ],
      'script': {'name': 'mysvcs-$pk', 'policy': 'read,write,test', 'source': ':local up ""'},
      'scheduler': {'name': 'mysvcs-$pk', 'interval': '1m', 'start-time': 'startup', 'on-event': '/system script run mysvcs-$pk', 'policy': 'read,write,test'},
      'run_script': 'mysvcs-$pk',
    };

/// راوترٌ وهميّ: قوائم netwatch/script/scheduler بمعرّفات «*N» كـRouterOS.
class _FakeRos implements RouterOsChannel {
  _FakeRos({this.via = 'API', this.failOn, this.dropAddAt});
  @override
  final String via;
  final String version = '7.25.3';
  final String? failOn;
  final int? dropAddAt;
  final netwatch = <Map<String, String>>[];
  final scripts = <Map<String, String>>[];
  final scheds = <Map<String, String>>[];
  final log = <List<String>>[];
  var _id = 100;
  var _adds = 0;
  var runs = 0;
  var closed = false;

  void seed(String menu, Map<String, String> row) => _list(menu).add({'.id': '*${_id++}', ...row});
  List<Map<String, String>> _list(String c) => c.startsWith('/tool/netwatch') ? netwatch : c.startsWith('/system/script') ? scripts : scheds;

  @override
  Future<void> open() async {}
  @override
  Future<void> close() async => closed = true;

  @override
  Future<List<Map<String, String>>> query(List<String> words, {bool debugLog = false}) async {
    log.add(words);
    final cmd = words.first;
    if (failOn != null && cmd == failOn) throw MikrotikBinaryException('not enough permissions (9)');
    if (cmd == '/system/resource/print') return [{'version': version}];
    if (cmd == '/system/script/run') {
      runs += 1;
      return const [];
    }
    final p = routerOsParams(words);
    if (cmd.endsWith('/print')) return [for (final m in _list(cmd)) Map.of(m)];
    if (cmd.endsWith('/add')) {
      _adds += 1;
      if (cmd == '/tool/netwatch/add' && _adds == dropAddAt) return const []; // ضاع بصمت
      _list(cmd).add({'.id': '*${_id++}', ...p});
      return const [];
    }
    if (cmd.endsWith('/remove')) {
      _list(cmd).removeWhere((m) => m['.id'] == p['.id']);
      return const [];
    }
    throw MikrotikBinaryException('no such command');
  }
}

void main() {
  group('النماذج وحرّاس الخطّة', () {
    test('الخطّة تُقرأ كما هي؛ وبادئةٌ بغير شكلها أو مدخلٌ خارجها ⇒ لا خطّة (لا يُحذف ما ليس للصفحة)', () {
      final p = MtPlan.fromJson(_planJson())!;
      expect(p.netwatchPrefix, 'mysvcs:abc123:');
      expect(p.netwatch.length, 2);
      expect(p.netwatch.first['comment'], 'mysvcs:abc123:7');
      expect(p.scheduler['start-time'], 'startup');
      final bad1 = _planJson()..['remove'] = {'netwatch_prefix': 'mysvcs:', 'script': 'x', 'scheduler': 'y'};
      expect(MtPlan.fromJson(bad1), isNull, reason: 'بادئةٌ تحذف كلّ صفحات الراوتر');
      final bad2 = _planJson()..['remove'] = {'netwatch_prefix': '', 'script': 'x', 'scheduler': 'y'};
      expect(MtPlan.fromJson(bad2), isNull);
      final bad3 = _planJson();
      (bad3['netwatch'] as List).add({'host': '1.1.1.1', 'comment': 'my link'});
      expect(MtPlan.fromJson(bad3), isNull, reason: 'مدخلٌ خارج بادئة الصفحة');
      expect(MtPlan.removeOnly({'netwatch_prefix': 'mysvcs:abc123:', 'script': 'mysvcs-abc123', 'scheduler': 'mysvcs-abc123'})!.netwatch, isEmpty);
      expect(MtPlan.removeOnly({'netwatch_prefix': 'x'}), isNull);
    });

    test('الحال: الراوتر المثبَّت والمقترح (المثبَّت، ثمّ «راوتر» بيوزرٍ محفوظ، ثمّ ما له يوزر)', () {
      final st = MtStatus.fromJson({
        'available': true, 'can_use': true, 'can_edit': true, 'min_version': '6.43',
        'router': {'router_id': 4, 'state': 'active', 'last_hb_ms': 5, 'fresh': true, 'entries': 12, 'missing': 3},
        'candidates': [
          {'id': 2, 'name': 'سويتش', 'ip': '10.0.0.2', 'type': 'switch', 'has_creds': true},
          {'id': 4, 'name': 'راوتر البرج', 'ip': '10.0.0.1', 'type': 'router', 'has_creds': true},
        ],
      });
      expect(st.router!.entries, 12);
      expect(st.router!.missing, 3);
      expect(st.router!.pending, false);
      expect(st.suggested!.id, 4);
      final none = MtStatus.fromJson({'available': true, 'candidates': [
        {'id': 2, 'name': 'سويتش', 'ip': '10.0.0.2', 'type': 'switch', 'has_creds': true},
        {'id': 3, 'name': 'راوتر', 'ip': '10.0.0.3', 'type': 'router', 'has_creds': false},
      ]});
      expect(none.suggested!.id, 2, reason: 'الراوتر بلا يوزر لا يُقترح');
      expect(MtStatus.fromJson({'available': true, 'candidates': [{'id': 3, 'name': 'r', 'ip': 'x', 'has_creds': false}]}).suggested, isNull);
    });
  });

  group('المثبِّت', () {
    late _FakeRos ros;
    late List<String> calls;
    int? beatAt;

    setUp(() {
      ros = _FakeRos();
      calls = [];
      beatAt = null;
      MtWatchInstaller.openChannel = ({required String ip, String? protocol, int? apiPort, required Map<String, dynamic> creds}) async => ros;
      MtWatchInstaller.requestSetup = ({required int routerId, required String ros}) async {
        calls.add('setup:$routerId:$ros');
        return (setup: MtSetup(token: _tok, plan: MtPlan.fromJson(_planJson())!, devices: 2), message: null);
      };
      MtWatchInstaller.confirmInstalled = ({required String token, required String ros}) async {
        calls.add('installed:$token:$ros');
        beatAt = DateTime.now().millisecondsSinceEpoch;
        return true;
      };
      MtWatchInstaller.readStatus = () async =>
          MtStatus.fromJson({'available': true, 'router': {'router_id': 1, 'state': 'active', 'last_hb_ms': beatAt}});
      MtWatchInstaller.beatPoll = const Duration(milliseconds: 5);
      MtWatchInstaller.beatWait = const Duration(milliseconds: 200);
    });

    test('التثبيت: يحذف مداخل الصفحة القديمة وحدها، يضيف الخطّة بكلماتها، نبضةٌ فوراً، ثمّ «ثُبّت» وأوّل نبضة', () async {
      ros.seed('/tool/netwatch', {'comment': 'my link', 'host': '8.8.8.8'});
      ros.seed('/tool/netwatch', {'comment': 'mysvcs:ffffff:9', 'host': '10.0.0.9'}); // صفحةٌ أخرى على الراوتر نفسه
      ros.seed('/tool/netwatch', {'comment': 'mysvcs:abc123:3', 'host': '10.0.0.3'}); // تثبيتٌ قديم لهذه الصفحة
      ros.seed('/system/script', {'name': 'mysvcs-abc123'});
      ros.seed('/system/script', {'name': 'backup'});
      ros.seed('/system/scheduler', {'name': 'mysvcs-abc123'});
      final steps = <String>[];
      final r = await MtWatchInstaller.install(
          routerId: 1, ip: '10.0.0.1', protocol: 'api', creds: const {'user': 'admin', 'pass': 'x'},
          onStep: (s) => steps.add(s.phase == 'add' ? 'add${s.done}/${s.total}' : s.phase));
      expect(r.entries, 2);
      expect(r.beat, true);
      expect(r.ros, '7.25.3');
      expect(calls, ['setup:1:7.25.3', 'installed:$_tok:7.25.3']);
      expect(ros.netwatch.map((m) => m['comment']), ['my link', 'mysvcs:ffffff:9', 'mysvcs:abc123:7', 'mysvcs:abc123:12']);
      expect(ros.scripts.map((m) => m['name']), ['backup', 'mysvcs-abc123']);
      expect(ros.scheds.map((m) => m['name']), ['mysvcs-abc123']);
      expect(ros.runs, 1, reason: 'نبضةٌ فوراً');
      expect(steps, ['read', 'plan', 'clean', 'add1/2', 'add2/2', 'verify', 'beat']);
      expect(ros.closed, true);
      final add = ros.log.firstWhere((w) => w.first == '/tool/netwatch/add');
      expect(add.take(5).toList(), ['/tool/netwatch/add', '=host=10.0.0.7', '=interval=10s', '=timeout=3s', '=comment=mysvcs:abc123:7']);
      expect(add[5], startsWith('=up-script=:do {/tool fetch url="https://pro.mysvcs.net/api/v2/agent-alerts/mt/$_tok/ev\\?d=7&s=u0"'));
      expect(ros.log.where((w) => w.first.endsWith('/print')).every((w) => !w.any((x) => x.startsWith('?'))), true,
          reason: 'لا استعلامات «?» — الويب لا يعرفها');
    });

    test('بلا نبضةٍ خلال المهلة ⇒ ثُبّت (نجاح) و beat=false', () async {
      MtWatchInstaller.readStatus = () async => MtStatus.fromJson({'available': true, 'router': {'router_id': 1, 'state': 'pending'}});
      final r = await MtWatchInstaller.install(routerId: 1, ip: '10.0.0.1', creds: const {'user': 'a'});
      expect(r.beat, false);
      expect(ros.netwatch.length, 2);
    });

    test('SSH وحده ⇒ يُرفض قبل أيّ طلبٍ للخادم؛ وSNMP قبل الاتّصال', () async {
      ros = _FakeRos(via: 'SSH');
      await expectLater(MtWatchInstaller.install(routerId: 1, ip: '10.0.0.1', creds: const {'user': 'a'}),
          throwsA(isA<MtInstallException>().having((e) => e.message, 'm', contains('API أو الويب'))));
      expect(calls, isEmpty);
      expect(ros.closed, true);
      var opened = false;
      MtWatchInstaller.openChannel = ({required String ip, String? protocol, int? apiPort, required Map<String, dynamic> creds}) async {
        opened = true;
        return ros;
      };
      await expectLater(MtWatchInstaller.install(routerId: 1, ip: '10.0.0.1', protocol: 'snmp', creds: const {'community': 'p'}),
          throwsA(isA<MtInstallException>()));
      expect(opened, false);
    });

    test('رفض الخادم (إصدارٌ قديم) ⇒ رسالته، والراوتر لم يُمسّ', () async {
      MtWatchInstaller.requestSetup = ({required int routerId, required String ros}) async =>
          (setup: null, message: 'إصدار الراوتر 6.42.12 قديم — حدّثه إلى 6.43 أو أحدث ثمّ فعّل');
      ros.seed('/tool/netwatch', {'comment': 'mysvcs:abc123:3'});
      await expectLater(MtWatchInstaller.install(routerId: 1, ip: '10.0.0.1', creds: const {'user': 'a'}),
          throwsA(isA<MtInstallException>().having((e) => e.message, 'm', contains('6.43'))));
      expect(ros.log.where((w) => w.first.endsWith('/remove') || w.first.endsWith('/add')), isEmpty);
      expect(ros.netwatch.length, 1);
    });

    test('حسابٌ بلا صلاحيّة كتابة ⇒ رسالةٌ واضحة، ولا يبقى نصف تثبيت', () async {
      ros = _FakeRos(failOn: '/system/scheduler/add');
      await expectLater(MtWatchInstaller.install(routerId: 1, ip: '10.0.0.1', creds: const {'user': 'a'}),
          throwsA(isA<MtInstallException>().having((e) => e.message, 'm', contains('صلاحيّة الكتابة'))));
      expect(ros.netwatch.where((m) => (m['comment'] ?? '').startsWith('mysvcs:abc123:')), isEmpty);
      expect(ros.scripts.where((m) => m['name'] == 'mysvcs-abc123'), isEmpty);
      expect(calls, ['setup:1:7.25.3'], reason: 'لا «ثُبّت»');
    });

    test('مدخلٌ ضاع بصمت ⇒ «أُضيف 1 من 2» ويُحذف ما أُضيف', () async {
      ros = _FakeRos(dropAddAt: 2);
      await expectLater(MtWatchInstaller.install(routerId: 1, ip: '10.0.0.1', creds: const {'user': 'a'}),
          throwsA(isA<MtInstallException>().having((e) => e.message, 'm', contains('أُضيف 1 من 2'))));
      expect(ros.netwatch, isEmpty);
    });

    test('الإيقاف: عندنا أوّلاً ثمّ الراوتر؛ تعذّر الراوتر ⇒ نجاحٌ برسالة الحذف اليدويّ؛ تعذّر الخادم ⇒ لا يُمسّ الراوتر', () async {
      MtWatchInstaller.turnOff = () async =>
          (remove: MtPlan.removeOnly({'netwatch_prefix': 'mysvcs:abc123:', 'script': 'mysvcs-abc123', 'scheduler': 'mysvcs-abc123'}), message: null);
      ros.seed('/tool/netwatch', {'comment': 'mysvcs:abc123:7'});
      ros.seed('/tool/netwatch', {'comment': 'my link'});
      ros.seed('/system/script', {'name': 'mysvcs-abc123'});
      final r = await MtWatchInstaller.uninstall(ip: '10.0.0.1', creds: const {'user': 'a'});
      expect(r.ok, true);
      expect(r.routerError, isNull);
      expect(ros.netwatch.map((m) => m['comment']), ['my link']);
      expect(ros.scripts, isEmpty);
      MtWatchInstaller.openChannel = ({required String ip, String? protocol, int? apiPort, required Map<String, dynamic> creds}) async =>
          throw MikrotikException('الجهاز لا يستجيب');
      final r2 = await MtWatchInstaller.uninstall(ip: '10.0.0.1', creds: const {'user': 'a'});
      expect(r2.ok, true);
      expect(r2.routerError, contains('لا يستجيب'));
      MtWatchInstaller.turnOff = () async => (remove: null, message: 'تعذّر الآن — حاول بعد قليل');
      var opened = false;
      MtWatchInstaller.openChannel = ({required String ip, String? protocol, int? apiPort, required Map<String, dynamic> creds}) async {
        opened = true;
        return ros;
      };
      await expectLater(MtWatchInstaller.uninstall(ip: '10.0.0.1', creds: const {'user': 'a'}), throwsA(isA<MtInstallException>()));
      expect(opened, false);
    });
  });

  group('البطاقة', () {
    setUpAll(simSetUpAll);
    setUp(() async {
      await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'admin@m'});
      MtWatchCard.loadCreds = (id) async => {'user': 'admin', 'pass': 'x'};
      // التركيب يفحص الربط أوّلاً (١٨ ديسمبر) — هنا الراوتر يصل؛ test/mt_watch_precheck_test.dart يغطّي ما لا يصل
      MtWatchCard.runReach = (c, creds) async => (ok: true, reason: null, raw: null);
    });

    int ago(Duration d) => DateTime.now().subtract(d).millisecondsSinceEpoch;
    Map<String, dynamic> cands({bool creds = true, int n = 1}) => {
          'candidates': [
            {'id': 4, 'name': 'راوتر البرج الرئيسيّ', 'ip': '192.168.88.1', 'type': 'router', 'protocol': 'api', 'has_creds': creds},
            if (n > 1) {'id': 9, 'name': 'راوتر الحيّ', 'ip': '10.10.0.1', 'type': 'router', 'protocol': 'api', 'has_creds': true},
          ],
        };
    void serve(Map<String, dynamic> j) => MtWatchCard.loadStatus = () async => MtStatus.fromJson(j);
    var gen = 0;
    Future<void> pump(WidgetTester t, {SimVariant v = const SimVariant(390, dark: false)}) async {
      final k = ValueKey('card-${gen++}'); // بطاقةٌ جديدة بكلّ رسم ⇒ تقرأ الحال من جديد
      await pumpSim(t, v, home: (_) => Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [MtWatchCard(key: k)])));
      await t.pumpAndSettle();
    }

    testWidgets('غير مفتوحةٍ للحساب ⇒ لا تظهر', (t) async {
      serve({'available': false});
      await pump(t);
      expect(find.byKey(const ValueKey('mt-card')), findsNothing);
      await simDrain(t);
    });

    testWidgets('لا مايكروتك · بلا يوزر · جاهز (والموظّف بلا «إدارة الأجهزة» يراها مقفلة)', (t) async {
      serve({'available': true, 'can_use': true, 'can_edit': true, 'candidates': []});
      await pump(t);
      expect(find.textContaining('لا مايكروتك ضمن أجهزتك'), findsOneWidget);
      serve({'available': true, 'can_use': true, 'can_edit': true, ...cands(creds: false)});
      await pump(t);
      expect(find.textContaining('احفظ يوزر وباسورد المايكروتك'), findsOneWidget);
      serve({'available': true, 'can_use': true, 'can_edit': false, ...cands()});
      await pump(t);
      expect(find.text('على «راوتر البرج الرئيسيّ»'), findsOneWidget);
      expect(t.widget<FilledButton>(find.byKey(const ValueKey('mt-install'))).onPressed, isNull);
      expect(find.textContaining('للمدير أو لمن يملك «إدارة الأجهزة»'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('التفعيل: المراحل تظهر، ثمّ «فُعّل ✓» والبطاقة تقرأ حالها من جديد', (t) async {
      serve({'available': true, 'can_use': true, 'can_edit': true, ...cands()});
      final hold = Completer<MtInstallResult>();
      MtCandidate? used;
      late void Function(MtInstallStep) push;
      MtWatchCard.runInstall = (c, creds, onStep) {
        used = c;
        push = onStep;
        return hold.future;
      };
      await pump(t);
      await t.tap(find.byKey(const ValueKey('mt-install')));
      await t.pump();
      push(const MtInstallStep('add', done: 3, total: 12));
      await t.pump();
      expect(find.text('يضيف الفحص 3 من 12'), findsOneWidget);
      expect(used!.id, 4);
      serve({
        'available': true, 'can_use': true, 'can_edit': true, ...cands(),
        'router': {'router_id': 4, 'state': 'active', 'last_hb_ms': ago(const Duration(seconds: 5)), 'fresh': true, 'entries': 12},
      });
      hold.complete(const MtInstallResult(entries: 12, beat: true, ros: '7.25.3'));
      await t.pumpAndSettle();
      expect(find.text('فُعّل ✓ — راوترك يفحص 12 جهازاً ويخبرنا فوراً'), findsOneWidget);
      expect(find.text('يعمل'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('المثبَّت: يعمل · ينتظر · لا يتّصل · أجهزةٌ جديدة غير مفحوصة', (t) async {
      serve({
        'available': true, 'can_use': true, 'can_edit': true, ...cands(),
        'router': {'router_id': 4, 'name': 'راوتر البرج الرئيسيّ', 'state': 'active', 'last_hb_ms': ago(const Duration(seconds: 20)), 'fresh': true, 'entries': 12, 'missing': 3},
      });
      await pump(t);
      expect(find.text('يعمل'), findsOneWidget);
      expect(find.textContaining('«راوتر البرج الرئيسيّ» يفحص 12 جهازاً · آخر اتّصال'), findsOneWidget);
      expect(find.text('3 أجهزة أُضيفت بعد التفعيل ولا يفحصها — اضغط «تحديث»'), findsOneWidget);
      serve({'available': true, 'can_use': true, 'can_edit': true, ...cands(), 'router': {'router_id': 4, 'state': 'pending', 'entries': 12}});
      await pump(t);
      expect(find.text('ينتظر الاتّصال'), findsOneWidget);
      serve({
        'available': true, 'can_use': true, 'can_edit': true, ...cands(),
        'router': {'router_id': 4, 'state': 'active', 'last_hb_ms': ago(const Duration(minutes: 7)), 'silent_since_ms': ago(const Duration(minutes: 7)), 'entries': 12},
      });
      await pump(t);
      expect(find.text('لا يتّصل'), findsOneWidget);
      expect(find.text('«راوتر البرج الرئيسيّ» لا يتّصل بنا منذ 7 د'), findsOneWidget, reason: 'مدّةٌ بعد «منذ» لا «منذ قبل…»');
      await simDrain(t);
    });

    testWidgets('الإيقاف بتأكيد؛ تعذّر الراوتر ⇒ رسالة الحذف من Netwatch', (t) async {
      serve({'available': true, 'can_use': true, 'can_edit': true, ...cands(), 'router': {'router_id': 4, 'state': 'active', 'last_hb_ms': ago(const Duration(seconds: 9)), 'fresh': true, 'entries': 2}});
      var asked = 0;
      MtWatchCard.runUninstall = (c, creds) async {
        asked += 1;
        return (ok: true, routerError: 'الجهاز لا يستجيب');
      };
      await pump(t);
      await t.tap(find.byKey(const ValueKey('mt-off')));
      await t.pumpAndSettle();
      expect(find.text('إيقاف الإنذار الفوريّ؟'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('mt-off-confirm')));
      await t.pumpAndSettle();
      expect(asked, 1);
      expect(find.textContaining('Tools ← Netwatch'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('أكثر من مايكروتك ⇒ «تغيير» يختار غيره', (t) async {
      serve({'available': true, 'can_use': true, 'can_edit': true, ...cands(n: 2)});
      await pump(t);
      await t.tap(find.byKey(const ValueKey('mt-choose')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('mt-cand-9')));
      await t.pumpAndSettle();
      expect(find.text('على «راوتر الحيّ»'), findsOneWidget);
      await simDrain(t);
    });

    for (final v in simVariants) {
      testWidgets('بلا فيضٍ @${v.tag}', (t) async {
        serve({
          'available': true, 'can_use': true, 'can_edit': false, ...cands(n: 2),
          'router': {'router_id': 4, 'name': 'راوتر البرج الرئيسيّ في الحيّ الصناعيّ الجديد', 'state': 'active',
            'last_hb_ms': ago(const Duration(seconds: 20)), 'fresh': true, 'entries': 148, 'missing': 12},
        });
        await pump(t, v: v);
        expect(find.byKey(const ValueKey('mt-card')), findsOneWidget);
        expect(t.takeException(), isNull);
        await simDrain(t);
      });
    }
  });
}
