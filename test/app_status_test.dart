import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/app_status_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/portal_settings/portal_settings_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/widgets/app_status.dart';
import 'package:rad_mysvcs/widgets/delivery_channels.dart';

import 'sim_el/sim_harness.dart';

/// «حالة تطبيق المشترك» للوكيل (١٠ ديسمبر ٢٠٢٦ — المالك: «… حتى الوكيل يعرف يامشترك مفعل شعارات بالتطبيق ووضعه تمام»)، أمام خادمٍ
/// وهميّ بعقد server/appStatus.js (6f940f98):
///   GET /api/v2/portal/app-status → {success, enabled, fresh_days, summary:{on,off,old,total,android,iphone},
///        subscribers:[{co, idx, s, seen, android, iphone, label}]}
const _path = '/api/v2/portal/app-status';
final _now = DateTime.now().millisecondsSinceEpoch;
const _day = 86400000;

Map<String, dynamic> _status({bool enabled = true}) => {
      'success': true,
      'enabled': enabled,
      'fresh_days': 60,
      if (enabled) ...{
        'summary': {'on': 2, 'off': 1, 'old': 1, 'total': 4, 'android': 3, 'iphone': 1},
        'subscribers': [
          {'co': 'supernet', 'idx': '102', 's': 'off', 'seen': _now - 3 * _day, 'android': 2, 'iphone': 0, 'label': 'zainab@x'},
          {'co': 'supernet', 'idx': '103', 's': 'old', 'seen': _now - 9 * _day, 'android': 1, 'iphone': 0, 'label': 'moh@x'},
          {'co': 'supernet', 'idx': '101', 's': 'on', 'seen': _now - _day, 'android': 1, 'iphone': 0, 'label': 'ali@x'},
          {'co': 'supernet', 'idx': '104', 's': 'on', 'seen': _now, 'android': 0, 'iphone': 1, 'label': null},
        ],
      },
    };

Subscriber _sub(String idx) => Subscriber.fromJson({'idx': idx, 'id': idx, 'username': 'u$idx', 'firstname': 'مشترك', 'lastname': idx});

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2251'});
    AppStatusStore.debugReset();
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
  });

  tearDown(() {
    AppStatusStore.debugReset();
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  group('العقد', () {
    test('اللقطة: الحالات والملخّص، ومن لا يرد ⇒ «بلا تطبيق»، والمطفأ ⇒ معطّلة', () {
      final s = AppStatusSnapshot.fromJson(_status());
      expect(s.enabled, isTrue);
      expect([s.on, s.off, s.old, s.total], [2, 1, 1, 4]);
      expect(s.stateOf('102'), AppState.off);
      expect(s.stateOf(' 101 '), AppState.on);
      expect(s.stateOf('999'), AppState.none);
      expect(s.stateOf(null), AppState.none);
      expect(s.listOf(AppState.on).map((e) => e.idx), containsAll(['101', '104']));
      expect(s.entries['102']!.android, 2);
      expect(s.entries['104']!.label, isNull);
      expect(AppStatusSnapshot.fromJson(_status(enabled: false)).enabled, isFalse);
      expect(AppStatusSnapshot.fromJson({'success': false}).enabled, isFalse);
      expect(AppStatusEntry.fromJson({'idx': '1', 's': 'weird'}), isNull);
    });

    test('«فتحه اليوم/أمس/قبل N أيام» بأيّام بغداد، والأجهزة', () {
      final now = DateTime.utc(2026, 12, 10, 9);
      expect(appSeenText(DateTime.utc(2026, 12, 10, 1), now: now), 'فتحه اليوم');
      expect(appSeenText(DateTime.utc(2026, 12, 9, 10), now: now), 'فتحه أمس');
      expect(appSeenText(DateTime.utc(2026, 12, 7, 10), now: now), 'فتحه قبل 3 أيام');
      expect(appSeenText(DateTime.utc(2026, 12, 8, 10), now: now), 'فتحه قبل يومين');
      expect(appSeenText(DateTime.utc(2026, 11, 29, 10), now: now), 'فتحه قبل 11 يوماً');
      expect(appSeenText(null, now: now), isNull);
      expect(appDevicesText(const AppStatusEntry(idx: '1', state: AppState.on, android: 2, iphone: 1)), 'أندرويد 2 + آيفون');
    });

    test('الجلب: لقطةٌ مشتركة ودقيقةٌ قبل إعادة الطلب', () async {
      server.reply('GET', _path, 200, _status());
      await AppStatusStore.load();
      await AppStatusStore.load();
      expect(server.calls('GET', _path).length, 1);
      expect(AppStatusStore.current.value.off, 1);
      await AppStatusStore.load(force: true);
      expect(server.calls('GET', _path).length, 2);
    });
  });

  group('الأماكن', () {
    Future<void> host(WidgetTester t, Widget child, {double w = 390}) async {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await pumpSim(t, SimVariant(w, dark: false), home: (_) => Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [child])));
      await t.pumpAndSettle();
    }

    testWidgets('صفحة المشترك: رمزٌ صغير ونقطة الحال، والنقرة تُظهر الحال وآخر فتحٍ والأجهزة؛ بلا تطبيق ⇒ باهتٌ بلا نقطة', (t) async {
      server.reply('GET', _path, 200, _status());
      await host(t, const Row(children: [AppStatusIcon(idx: '102'), AppStatusIcon(idx: '555'), AppStatusIcon(idx: '101')]));
      final icons = find.byKey(const ValueKey('sub-app-status'));
      expect(icons, findsNWidgets(3));
      const off = 'تطبيق MyServices: الإشعارات متوقّفة بهاتفه\nفتحه قبل 3 أيام · أندرويد 2';
      expect(find.byTooltip(off), findsOneWidget);
      expect(find.byTooltip('تطبيق MyServices: ليس لديه التطبيق'), findsOneWidget);
      expect(find.byTooltip('تطبيق MyServices: الإشعارات تعمل\nفتحه أمس · أندرويد'), findsOneWidget);
      // نقطةٌ لمن عنده التطبيق وحده (متوقّفة ذهبيّ، تعمل نعناعيّ) — بلا تطبيق بلا نقطة
      final dots = find.byKey(const ValueKey('sub-app-dot'));
      expect(dots, findsNWidgets(2));
      Color? dotOf(int i) => (t.widget<Container>(dots.at(i)).decoration! as BoxDecoration).color;
      expect([dotOf(0), dotOf(1)], [AppColors.onBrandWarn, AppColors.onBrandMint]);
      // رمزٌ لا بطاقة: مربّعٌ ٢٠ نقطة
      expect(t.getSize(icons.first), const Size(20, 20));
      expect(find.text('تطبيق MyServices'), findsNothing, reason: 'البطاقة أُزيلت');
      await t.tap(icons.first);
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text(off), findsOneWidget, reason: 'النقرة تُظهر النصّ');
      await t.pump(const Duration(seconds: 5));
      await simDrain(t);
    });

    testWidgets('المفتاح مطفأ ⇒ لا رمز ولا «عرض الأسماء»', (t) async {
      server.reply('GET', _path, 200, _status(enabled: false));
      await host(t, const Column(children: [AppStatusIcon(idx: '102'), AppOffNamesButton(), AppStatusSummaryCard()]));
      expect(find.byKey(const ValueKey('sub-app-status')), findsNothing);
      expect(find.byKey(const ValueKey('app-off-names')), findsNothing);
      expect(find.byKey(const ValueKey('app-status-summary')), findsNothing);
      await simDrain(t);
    });

    testWidgets('فلتر القائمة: العدد لكلّ حالٍ من الصفوف، والنقرة تختار والثانية تلغي', (t) async {
      server.reply('GET', _path, 200, _status());
      await t.runAsync(() => AppStatusStore.load());
      AppState? picked = AppState.on;
      final rows = [for (final i in ['101', '102', '103', '104', '105', '106']) _sub(i)];
      await host(
        t,
        StatefulBuilder(
          builder: (_, set) => AppStatusFilterBar(
            rows: rows,
            snap: AppStatusStore.current.value,
            value: picked,
            onChanged: (v) => set(() => picked = v),
          ),
        ),
      );
      expect(find.text('تطبيق MyServices:'), findsOneWidget);
      Finder chip(String k) => find.byKey(ValueKey('app-filter-$k'));
      expect(find.descendant(of: chip('on'), matching: find.text('2')), findsOneWidget);
      expect(find.descendant(of: chip('off'), matching: find.text('1')), findsOneWidget);
      expect(find.descendant(of: chip('old'), matching: find.text('1')), findsOneWidget);
      expect(find.descendant(of: chip('none'), matching: find.text('2')), findsOneWidget);
      await t.tap(chip('off'));
      await t.pumpAndSettle();
      expect(picked, AppState.off);
      await t.tap(chip('off'));
      await t.pumpAndSettle();
      expect(picked, isNull);
      await simDrain(t);
    });

    testWidgets('التبليغات: السطر كما كان + «عرض الأسماء» ⇒ يوزرات المتوقّفة وآخر فتح', (t) async {
      server.reply('GET', _path, 200, _status());
      // شاشة التبليغات تطلب اللقطة عند فتحها؛ الزرّ يقرؤها
      await t.runAsync(() => AppStatusStore.load());
      await host(
        t,
        DeliveryChannelsPicker(
          value: const DeliveryChoice.auto(),
          onChanged: (_) {},
          reach: const {DeliveryChannel.app: 5},
          appOff: 1,
          available: DeliveryChannel.values,
          locks: const {},
        ),
      );
      expect(t.widget<Text>(find.byKey(const ValueKey('channel-app-off'))).data,
          '1 ممّن لديهم التطبيق إشعارات هاتفهم متوقّفة — يصلهم في الصندوق بلا إشعار');
      await t.tap(find.byKey(const ValueKey('app-off-names')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('app-status-sheet')), findsOneWidget);
      expect(find.text('الإشعارات متوقّفة بهاتفه (1)'), findsOneWidget);
      expect(find.text('zainab@x'), findsOneWidget);
      expect(find.text('فتحه قبل 3 أيام'), findsOneWidget);
      expect(find.text('ali@x'), findsNothing);
      await simDrain(t);
    });

    testWidgets('بوّابة المشترك: «تطبيق مشتركيك» بالأعداد، والنقرة تفتح يوزراتهم', (t) async {
      server.reply('GET', _path, 200, _status());
      server.reply('GET', '/api/v2/portal/settings', 200, {'success': true, 'enabled': true, 'agent_code': '402917'});
      server.reply('GET', '/api/v2/portal/logins', 200, {'success': true, 'data': []});
      server.reply('GET', '/api/v2/portal/ads', 200, {'success': true, 'enabled': false, 'available': true, 'ads': [], 'limits': {}});
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await pumpSim(t, const SimVariant(390, dark: false), home: (_) => const PortalSettingsScreen(officeLiveMap: false));
      t.view.physicalSize = const Size(390, 2400);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('app-status-summary')), findsOneWidget);
      expect(find.text('4 عندهم التطبيق'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('app-summary-on')));
      await t.pumpAndSettle();
      expect(find.text('الإشعارات تعمل (2)'), findsOneWidget);
      expect(find.text('ali@x'), findsOneWidget);
      expect(find.text('104'), findsOneWidget, reason: 'بلا يوزر محفوظ ⇒ رقمه');
      await simDrain(t);
    });

    for (final w in const [320.0, 480.0]) {
      testWidgets('بلا فيض @ $w: الرمز والفلتر والملخّص', (t) async {
        server.reply('GET', _path, 200, _status());
        await t.runAsync(() => AppStatusStore.load());
        await host(
          t,
          Column(children: [
            const AppStatusIcon(idx: '103'),
            AppStatusFilterBar(rows: [_sub('101'), _sub('102')], snap: AppStatusStore.current.value, value: AppState.old, onChanged: (_) {}),
            const AppStatusSummaryCard(),
          ]),
          w: w,
        );
        expect(t.takeException(), isNull);
        await simDrain(t);
      });
    }
  });
}
