import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/agent_alerts_api.dart';
import 'package:rad_mysvcs/api/agent_alerts_mt_api.dart';
import 'package:rad_mysvcs/screens/network_devices/agent_alert_levels_sheet.dart';
import 'package:rad_mysvcs/screens/network_devices/agent_alerts_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/mt_watch_card.dart';
import 'package:rad_mysvcs/services/mt_watch_installer.dart';

import 'sim_el/sim_harness.dart';

/// «تنبيهات أجهزتي» بعد ترتيب ١٧ ديسمبر (المالك: «يحتاج يترتب القسم دوخة صاير، والعالم ما جاي تعرف شلون تستخدمه… وتترتب الحدود
/// حتى تكون شي مفهوم وواضح»): سطر المراقبة، «لا هاتف يستلم تنبيهاتك»، التبويبات، أهمّيّة الأجهزة، درجات الحدود، القراءة القديمة،
/// و«افحص الربط» في الإنذار الفوريّ.
const _v = SimVariant(390, dark: false);

int _ago(Duration d) => DateTime.now().subtract(d).millisecondsSinceEpoch;

Map<String, dynamic> _status({
  Map<String, dynamic>? watch,
  Object? phones = 2,
  Map<String, dynamic>? remote,
  bool canEdit = true,
  List<Map<String, dynamic>> downStale = const [],
}) =>
    {
      'success': true,
      'data': {
        'available': true, 'dry_run': false, 'enabled': true, 'notify_up': true, 'can_use': true, 'can_edit': canEdit,
        'remote': remote, 'watch': watch, 'phones': phones,
        'devices': 6, 'monitored': 6, 'down': [], 'down_stale': downStale, 'quiet': [], 'network_down': false,
        'last_app_ms': _ago(const Duration(minutes: 1)), 'last_vpn_ms': null, 'last_mt_ms': null,
      },
    };

Map<String, dynamic> _devices({bool canEdit = true}) => {
      'success': true,
      'data': {
        'available': true,
        'can_edit': canEdit,
        'items': [
          {'id': 1, 'name': 'راوتر البرج', 'type': 'router', 'level': 'important', 'level_default': 'important', 'state': 'up'},
          {'id': 2, 'name': 'سويج 1', 'type': 'switch', 'level': 'important', 'level_default': 'important', 'state': 'up'},
          {'id': 5, 'name': 'سكتر الشمال', 'type': 'sector', 'level': 'normal', 'level_default': 'normal', 'state': 'up'},
          {'id': 6, 'name': 'سكتر الجنوب', 'type': 'sector', 'level': 'mute', 'level_default': 'normal', 'level_set': true, 'state': 'stale', 'checked_ms': 5},
          {'id': 8, 'name': 'لنك الحيّ', 'type': 'link', 'level': 'normal', 'level_default': 'normal', 'state': 'never'},
        ],
      },
    };

Map<String, dynamic> _vitals({String preset = 'medium', List<Map<String, dynamic>> alerts = const [], bool canEdit = true}) => {
      'success': true,
      'data': {
        'available': true, 'dry_run': false, 'can_use': true, 'can_edit': canEdit, 'watched': 8,
        'settings': {'enabled': true, 'volt_on': true, 'cpu_max': 90, 'temp_max': 80, 'volt_drop_pct': 15, 'signal_drop_db': 8, 'signal_min': -80, 'ccq_min': 50},
        'preset': preset,
        'presets': {
          'quiet': {'cpu_max': 95, 'temp_max': 85, 'volt_drop_pct': 20, 'signal_drop_db': 10, 'signal_min': -85, 'ccq_min': 40},
          'medium': {'cpu_max': 90, 'temp_max': 80, 'volt_drop_pct': 15, 'signal_drop_db': 8, 'signal_min': -80, 'ccq_min': 50},
          'sensitive': {'cpu_max': 80, 'temp_max': 70, 'volt_drop_pct': 10, 'signal_drop_db': 5, 'signal_min': -70, 'ccq_min': 70},
        },
        'alerts': alerts, 'power': [], 'power_learning': 0,
      },
    };

void main() {
  test('النماذج: watch وphones والأجهزة بأهمّيّتها والدرجات والقراءة القديمة — وخادمٌ أقدم بلا الحقول', () {
    final st = AgentAlertsStatus.fromJson(Map<String, dynamic>.from(_status(watch: {'mode': 'router', 'ok': true}, phones: 0)['data'] as Map));
    expect([st.watchMode, st.watchOk, st.phones, st.alwaysWatched], ['router', true, 0, true]);
    final old = AgentAlertsStatus.fromJson({'available': true, 'remote': {'on': false, 'why': 'reverse_off'}});
    expect([old.watchMode, old.phones, old.alwaysWatched], [null, null, false], reason: 'خادمٌ أقدم ⇒ لا دعوى');
    final vpn = AgentAlertsStatus.fromJson({'available': true, 'remote': {'on': true, 'healthy': true}});
    expect(vpn.alwaysWatched, true);
    final d = AgentAlertDeviceLevel.fromJson((_devices()['data'] as Map)['items'][3])!;
    expect([d.id, d.level, d.levelDefault, d.levelSet, d.state, d.checkedMs], [6, 'mute', 'normal', true, 'stale', 5]);
    expect(AgentAlertDeviceLevel.fromJson({'id': 3, 'level': 'loud', 'level_default': '?'})!.level, 'normal', reason: 'قيمةٌ غريبة ⇒ عاديّ');
    expect(d.withLevel('normal').levelSet, false, reason: 'عاد لافتراض نوعه');
    final v = AgentVitalsStatus.fromJson(Map<String, dynamic>.from(_vitals(preset: 'sensitive', alerts: [
      {'id': 3, 'name': 'راوتر', 'metric': 'cpu', 'value': 97, 'since_ms': 1, 'last_ms': 9, 'stale': true},
    ])['data'] as Map));
    expect(v.preset, 'sensitive');
    expect(v.presets['sensitive']!.ccqMin, 70);
    expect([v.alerts.single.stale, v.alerts.single.lastMs], [true, 9]);
    final old2 = AgentVitalsStatus.fromJson({'available': true, 'settings': {}, 'alerts': [{'id': 1, 'name': 'x', 'metric': 'cpu'}]});
    expect([old2.preset, old2.presets, old2.alerts.single.stale], [null, isEmpty, false]);
  });

  group('الشاشة', () {
    late SimServer server;
    setUpAll(simSetUpAll);
    setUp(() async {
      AgentAlertsApi.forget();
      AgentAlertsScreen.phoneNotificationsOn = () async => true;
      MtWatchCard.loadStatus = () async => MtStatus.fromJson({'available': false});
      server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'admin@m'});
      server.reply('GET', '/api/v2/agent-alerts/log', 200, {'success': true, 'data': {'available': true, 'items': []}});
      server.reply('GET', '/api/v2/agent-alerts/vitals', 200, _vitals());
      server.reply('GET', '/api/v2/agent-alerts/devices', 200, _devices());
    });

    testWidgets('سطر المراقبة: راوترك · الخادم قائم · الخادم لا يصل · تطبيقك وحده (وزرّه يفتح «الإعدادات»)', (t) async {
      final cases = <(Map<String, dynamic>, String, bool)>[
        ({'mode': 'router', 'ok': true}, 'تُراقَب على مدار الساعة من راوترك — ولو كان التطبيق مغلقاً', false),
        ({'mode': 'server', 'ok': true}, 'تُراقَب على مدار الساعة من الخادم عبر الـVPN — ولو كان التطبيق مغلقاً', false),
        ({'mode': 'server', 'ok': false}, 'الخادم لا يصل شبكتك الآن عبر الـVPN — يعيد الاتّصال وحده', false),
        ({'mode': 'app', 'ok': true}, 'تُراقَب فقط وهاتفك على شبكتك وقسم الأجهزة مفتوح', true),
      ];
      for (final (w, text, button) in cases) {
        server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(watch: w));
        await pumpSim(t, _v, home: (_) => AgentAlertsScreen(key: UniqueKey()));
        await t.pumpAndSettle();
        expect(find.text(text), findsOneWidget, reason: '$w');
        expect(find.byKey(const ValueKey('aa-watch-always')), button ? findsOneWidget : findsNothing, reason: '$w');
      }
      await t.tap(find.byKey(const ValueKey('aa-watch-always')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('aa-how-head')).hitTestable(), findsOneWidget, reason: '«الإعدادات» ونزل إلى ما يشغّلها');
      await simDrain(t);
    });

    testWidgets('«شغّل المراقبة الدائمة» وأنت على «الإعدادات» ينزلك إلى «الإنذار الفوريّ من راوترك» (٢٠ ديسمبر — «انقره كلشي مجاي يسوي»)', (t) async {
      MtWatchCard.loadStatus = () async => MtStatus.fromJson({
            'available': true, 'can_use': true, 'can_edit': true,
            'candidates': [{'id': 4, 'name': 'راوتر البرج', 'ip': '192.168.88.1', 'type': 'router', 'protocol': 'api', 'has_creds': true}],
          });
      server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(watch: {'mode': 'app', 'ok': true}));
      await pumpSim(t, _v, home: (_) => AgentAlertsScreen(key: UniqueKey()));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('aa-tab-2')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('mt-card')).hitTestable(), findsNothing, reason: 'أسفل الشاشة قبل النقر');
      final list = find.byType(Scrollable).first;
      final before = t.state<ScrollableState>(list).position.pixels;
      await t.tap(find.byKey(const ValueKey('aa-watch-always')));
      await t.pumpAndSettle();
      expect(t.state<ScrollableState>(list).position.pixels, greaterThan(before), reason: 'كان لا يتحرّك شيء');
      expect(find.byKey(const ValueKey('mt-card')).hitTestable(), findsOneWidget, reason: 'البطاقة التي تشغّلها ظاهرة');
      await simDrain(t);
    });

    testWidgets('«لا هاتف يستلم تنبيهاتك» حين يعدّ الخادم صفراً — لا حين لا يُعرف؛ و«مطفأة على هذا الهاتف» بزرّ الإعدادات', (t) async {
      server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(watch: {'mode': 'app', 'ok': false}, phones: 0));
      await pumpSim(t, _v, home: (_) => AgentAlertsScreen(key: UniqueKey()));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('aa-no-phone')), findsOneWidget);
      expect(find.textContaining('لا هاتف يستلم تنبيهاتك'), findsOneWidget);
      expect(find.byKey(const ValueKey('aa-phone-off')), findsNothing);
      server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(watch: {'mode': 'app', 'ok': false}, phones: null));
      AgentAlertsScreen.phoneNotificationsOn = () async => false;
      await pumpSim(t, _v, home: (_) => AgentAlertsScreen(key: UniqueKey()));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('aa-no-phone')), findsNothing, reason: 'لا يُعرف ⇒ لا دعوى');
      expect(find.byKey(const ValueKey('aa-phone-off')), findsOneWidget);
      expect(find.byKey(const ValueKey('aa-phone-off-fix')), findsOneWidget);
      AgentAlertsScreen.phoneNotificationsOn = () async => throw Exception('no channel');
      await pumpSim(t, _v, home: (_) => AgentAlertsScreen(key: UniqueKey()));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('aa-phone-off')), findsNothing, reason: 'تعذّر ⇒ لا دعوى');
      expect(t.takeException(), isNull);
      await simDrain(t);
    });

    testWidgets('أهمّيّة الأجهزة: العدّ بالبطاقة؛ النافذة بنوعها؛ ما تغيّر وحده يُحفظ، والعائد لافتراضه «default»؛ ومن لا يعدّل يرى بلا حفظ',
        (t) async {
      server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(watch: {'mode': 'server', 'ok': true}));
      server.reply('PUT', '/api/v2/agent-alerts/levels', 200, {'success': true, 'data': {'updated': 2}});
      await pumpSim(t, _v, home: (_) => AgentAlertsScreen(key: UniqueKey(), initialTab: 2));
      await t.pumpAndSettle();
      expect(server.calls('GET', '/api/v2/agent-alerts/devices'), hasLength(1), reason: 'تُقرأ مع «الإعدادات»');
      expect(find.text('مهمّ 2 · عاديّ 2 · بلا تنبيه 1'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('aa-levels-edit')));
      await t.pumpAndSettle();
      expect(find.text('الراوترات (1)'), findsOneWidget);
      expect(find.text('السكترات (2)'), findsOneWidget);
      // سكتر الشمال ⇒ بلا تنبيه، وسكتر الجنوب (مكتوم) ⇒ عاديّ = افتراض نوعه
      await t.tap(find.descendant(of: find.byKey(const ValueKey('lv-seg-5')), matching: find.text('بلا تنبيه')));
      await t.pump();
      await t.tap(find.descendant(of: find.byKey(const ValueKey('lv-seg-6')), matching: find.text('عاديّ')));
      await t.pump();
      expect(find.text('حفظ (2)'), findsOneWidget);
      await t.tap(find.text('حفظ (2)'));
      await t.pumpAndSettle();
      expect(server.bodies('PUT', '/api/v2/agent-alerts/levels').single, {'levels': {'5': 'mute', '6': 'default'}});
      expect(server.calls('GET', '/api/v2/agent-alerts/devices'), hasLength(2), reason: 'تُقرأ من جديد بعد الحفظ');
      // للقراءة وحدها
      await t.pumpWidget(const SizedBox());
      final items = ((_devices()['data'] as Map)['items'] as List).map(AgentAlertDeviceLevel.fromJson).whereType<AgentAlertDeviceLevel>().toList();
      await pumpSim(t, _v, home: (_) => Scaffold(body: AgentAlertLevelsSheet(devices: items, canEdit: false)));
      await t.pumpAndSettle();
      expect(find.textContaining('حفظ'), findsNothing);
      expect(t.widget<SegmentedButton<String>>(find.byKey(const ValueKey('lv-seg-1'))).onSelectionChanged, isNull);
      await simDrain(t);
    });

    testWidgets('«الكلّ» لنوعٍ يغيّر أجهزته معاً', (t) async {
      final items = ((_devices()['data'] as Map)['items'] as List).map(AgentAlertDeviceLevel.fromJson).whereType<AgentAlertDeviceLevel>().toList();
      Map<int, String>? sent;
      AgentAlertLevelsSheet.save = (m) async {
        sent = m;
        return (ok: true, message: null);
      };
      addTearDown(() => AgentAlertLevelsSheet.save = AgentAlertsApi.setLevels);
      await pumpSim(t, _v, home: (_) => Scaffold(body: AgentAlertLevelsSheet(devices: items, canEdit: true)));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('lv-all-sector')));
      await t.pumpAndSettle();
      await t.tap(find.text('الكلّ: مهمّ').last);
      await t.pumpAndSettle();
      await t.tap(find.text('حفظ (2)'));
      await t.pumpAndSettle();
      expect(sent, {5: 'important', 6: 'important'});
      await simDrain(t);
    });

    testWidgets('الدرجات: «متوسّط» مختارة بكلماتها؛ «حسّاس» يرسل preset وحده؛ «مخصّص» يفتح الحدود رقماً رقماً', (t) async {
      server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(watch: {'mode': 'app', 'ok': true}));
      server.reply('PUT', '/api/v2/agent-alerts/vitals/settings', 200, {'success': true, 'data': {'preset': 'sensitive'}});
      await pumpSim(t, _v, home: (_) => AgentAlertsScreen(key: UniqueKey(), initialTab: 2));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.byKey(const ValueKey('aa-preset-card')), 300, scrollable: find.byType(Scrollable).first);
      expect(find.byKey(const ValueKey('aa-preset-check-medium')), findsOneWidget, reason: '«متوسّط» مختارة');
      expect(find.byKey(const ValueKey('aa-preset-check-sensitive')), findsNothing);
      expect(find.textContaining('الإشارة دون \u2068-80 dBm\u2069'), findsOneWidget, reason: 'معزولةً بوحدتها');
      expect(find.text('متوسّط: يناسب أغلب الشبكات'), findsOneWidget);
      expect(find.textContaining('المعالج فوق 90٪ لعشر دقائق'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('aa-preset-sensitive')));
      await t.pumpAndSettle();
      expect(server.bodies('PUT', '/api/v2/agent-alerts/vitals/settings').single, {'preset': 'sensitive'});
      await t.scrollUntilVisible(find.byKey(const ValueKey('aa-preset-custom')), 300, scrollable: find.byType(Scrollable).first);
      await t.tap(find.byKey(const ValueKey('aa-preset-custom')));
      await t.pumpAndSettle();
      expect(find.text('حدود القراءات الحسّاسة'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('قراءةٌ لم تتجدّد ٣٠ د: رماديّة «لم يُقرأ منذ…» لا «منذ» الإنذار', (t) async {
      server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(watch: {'mode': 'app', 'ok': true}));
      server.reply('GET', '/api/v2/agent-alerts/vitals', 200, _vitals(alerts: [
        {'id': 3, 'name': 'راوتر البرج', 'metric': 'cpu', 'value': 97, 'since_ms': _ago(const Duration(hours: 5)), 'last_ms': _ago(const Duration(hours: 2)), 'stale': true},
        {'id': 4, 'name': 'سكتر 2', 'metric': 'temp', 'value': 86, 'since_ms': _ago(const Duration(minutes: 12)), 'last_ms': _ago(const Duration(minutes: 1)), 'stale': false},
        {'id': 5, 'name': 'لنك', 'metric': 'ccq', 'value': 40, 'since_ms': 1, 'last_ms': null, 'stale': true},
      ]));
      await pumpSim(t, _v, home: (_) => AgentAlertsScreen(key: UniqueKey()));
      await t.pumpAndSettle();
      expect(find.text('لم يُقرأ منذ 2 س'), findsOneWidget);
      expect(find.text('منذ 12 د'), findsOneWidget);
      expect(find.text('لم يُقرأ منذ مدّة'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('ما لم يُفحص منذ مدّة لا يُعدّ منقطعاً: قسمه بعد «الآن»، ومع المراقبة الدائمة سطرٌ يقول إنّ الفحص لا يصله', (t) async {
      server.reply('GET', '/api/v2/agent-alerts/status', 200, _status(
        watch: {'mode': 'server', 'ok': true},
        downStale: [{'id': 9, 'name': 'لنك بعيد', 'since_ms': _ago(const Duration(days: 2)), 'checked_ms': _ago(const Duration(hours: 3))}],
      ));
      await pumpSim(t, _v, home: (_) => AgentAlertsScreen(key: UniqueKey()));
      await t.pumpAndSettle();
      expect(find.text('منقطعة الآن'), findsNothing);
      await t.scrollUntilVisible(find.text('لم تُفحص منذ مدّة'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('لا يصلها الفحص الآن'), findsOneWidget);
      await simDrain(t);
    });
  });

  group('«افحص الربط» (الإنذار الفوريّ)', () {
    setUpAll(simSetUpAll);
    setUp(() async {
      await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'admin@m'});
      MtWatchCard.loadCreds = (id) async => {'user': 'admin', 'pass': 'x'};
    });

    test('رسالة الراوتر ⇒ السبب بكلماتٍ يفهمها الوكيل', () {
      expect(MtWatchInstaller.reachWhy('failure: could not resolve dns name'), contains('DNS'));
      // رسائل RouterOS الحقيقيّة (CHR 7.25.3 و6.49.24 — ١٧ ديسمبر)
      expect(MtWatchInstaller.reachWhy('failure: resolving error'), contains('DNS'), reason: 'v7');
      expect(MtWatchInstaller.reachWhy('failure: unable to resolve hostname'), contains('DNS'), reason: 'v6');
      // حمايتنا رفضت (كلاودفلير) ⇒ العطل عندنا لا عند الراوتر
      expect(MtWatchInstaller.reachWhy('failure: closing connection: <403 Forbidden "https://pro.mysvcs.net/api/health"> 104.21.1.1:443'), contains('الحماية'));
      expect(MtWatchInstaller.reachWhy('failure: Fetch failed with status 403'), contains('الحماية'));
      expect(MtWatchInstaller.reachWhy('failure: Fetch failed with status 522'), contains('الحماية'));
      expect(MtWatchInstaller.reachWhy('failure: connection timeout'), contains('لا يصل الإنترنت'), reason: 'لا رمز ⇒ ليس حمايتنا');
      // ردّ خادمٍ برمز خطأ — الرسائل الحقيقيّة من CHR 7.25.3 و6.49.24
      for (final raw in [
        'failure: Status 403, Forbidden',
        'failure: Status 503, Service Unavailable',
        'failure: closing connection: <403 Forbidden> 10.0.2.2:39183 (4)',
        'failure: closing connection: <503 Service Unavailable> 10.0.2.2:39183 (4)',
      ]) {
        expect(MtWatchInstaller.reachWhy(raw), contains('الحماية'), reason: raw);
      }
      expect(MtWatchInstaller.reachWhy('failure: timeout connecting'), contains('لا يصل الإنترنت'), reason: 'v7 حين يُمنع الخروج');
      expect(MtWatchInstaller.reachWhy('failure: SSL: handshake failed (6)'), contains('ساعة الراوتر'));
      expect(MtWatchInstaller.reachWhy('failure: connection timeout'), contains('لا يصل الإنترنت'));
      expect(MtWatchInstaller.reachWhy('failure: connection refused'), contains('IP ← Routes'));
      expect(MtWatchInstaller.reachWhy('not enough permissions (9)'), contains('صلاحيّة'));
      expect(MtWatchInstaller.reachWhy('?'), 'الراوتر لم يصل خادمنا');
    });

    testWidgets('ثُبّت ولم يتّصل ⇒ السبب الأرجح + «افحص الربط» يقول السبب بالضبط؛ ويصل ⇒ «تحديث»', (t) async {
      MtWatchCard.loadStatus = () async => MtStatus.fromJson({
            'available': true, 'can_use': true, 'can_edit': true,
            'candidates': [{'id': 4, 'name': 'راوتر البرج', 'ip': '192.168.88.1', 'type': 'router', 'protocol': 'api', 'has_creds': true}],
            'router': {'router_id': 4, 'state': 'pending', 'entries': 12},
          });
      var calls = 0;
      MtWatchCard.runReach = (c, creds) async {
        calls += 1;
        return calls == 1
            ? (ok: false, reason: MtWatchInstaller.reachWhy('failure: could not resolve dns name'), raw: 'failure: could not resolve dns name')
            : (ok: true, reason: null, raw: null);
      };
      await pumpSim(t, _v, home: (_) => Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: const [MtWatchCard()])));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('mt-stuck-why')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('mt-reach-check')));
      await t.pumpAndSettle();
      expect(find.textContaining('أضف خادم DNS'), findsOneWidget);
      expect(find.text('failure: could not resolve dns name'), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-stuck-why')), findsNothing, reason: 'السبب الدقيق يحلّ محلّ الأرجح');
      await t.tap(find.byKey(const ValueKey('mt-reach-check')));
      await t.pumpAndSettle();
      expect(find.textContaining('الراوتر يصل خادمنا ✓'), findsOneWidget);
      // ويختفي الزرّ حين يعمل
      MtWatchCard.loadStatus = () async => MtStatus.fromJson({
            'available': true, 'can_use': true, 'can_edit': true,
            'candidates': [{'id': 4, 'name': 'راوتر البرج', 'ip': '192.168.88.1', 'type': 'router', 'protocol': 'api', 'has_creds': true}],
            'router': {'router_id': 4, 'state': 'active', 'last_hb_ms': _ago(const Duration(seconds: 5)), 'fresh': true, 'entries': 12},
          });
      await t.pump(MtWatchCard.refreshEvery + const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('mt-reach-check')), findsNothing);
      expect(find.byKey(const ValueKey('mt-reach')), findsNothing);
      await simDrain(t);
    });
  });
}
