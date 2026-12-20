import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/agent_alerts_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/models/tower_layout.dart';
import 'package:rad_mysvcs/screens/main_shell.dart';
import 'package:rad_mysvcs/screens/network_devices/agent_alerts_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/device_alerts_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/network_devices_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/spectrum/spectrum_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_big_card.dart';
import 'package:rad_mysvcs/screens/top_actions.dart';
import 'package:rad_mysvcs/services/ai_assistant_state.dart';
import 'package:rad_mysvcs/services/device_alerts_service.dart';
import 'package:rad_mysvcs/services/device_sweep_coordinator.dart';

import 'sim_el/sim_harness.dart';
import 'support/ai_status_overlay.dart';
import 'visual_perm/visual_perm_harness.dart';

/// شاشة الأجهزة تطلب صلاحيّة الإشعارات المحلّيّة عند فتحها — لا منصّة هنا.
class _NoLocalNotifications extends FlutterLocalNotificationsPlatform {}

/// تبويب «الأجهزة» بعد ٢٠ أكتوبر: لا AppBar — رأس التبويب الموحّد (العنوان +
/// أزرار الأعلى)، وأدوات القائمة التي كان الشريط يحملها (تنبيهات الأجهزة ·
/// التحديث · المزيد · الإضافة) جنب البحث في سطرٍ مثبَّت. لم تتغيّر وظيفة أيٍّ
/// منها — هذه الاختبارات تحرس أنّها كلّها باقية وتعمل، وأنّ «تحديث» يبقى طريق
/// إعادة المحاولة بعد فشل التحميل. (١ نوفمبر: «+» قائمة الإضافات كلّها، والشريط
/// تحت السطر في devices_filter_bar_test.)
void main() {
  setUpAll(() async {
    await simSetUpAll();
    FlutterLocalNotificationsPlatform.instance = _NoLocalNotifications();
  });

  late AiStatusOverlay server;
  const devicesPath = '/api/v2/admin/devices';

  /// موظّف ساس بـ«عرض الأجهزة» وحدها — بلا إدارة.
  const viewer = Scenario(
    id: 'T_dev_viewer',
    title: 'موظّف ساس — عرض الأجهزة',
    actor: Actor.elEmployee,
    provider: null,
    keys: {'devices.view': true},
  );

  final siren = find.byIcon(LucideIcons.siren300);
  final view = find.byIcon(LucideIcons.list300);
  final refresh = find.byIcon(LucideIcons.refreshCw300);
  final more = find.byIcon(LucideIcons.ellipsisVertical300);
  final add = find.byIcon(LucideIcons.plus300);

  Future<void> settle(WidgetTester t, {int seconds = 2}) async {
    for (var i = 0; i < seconds * 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester t, Scenario s, {Set<String>? failing, Map<String, Object>? routes}) async {
    NetworkDevicesScreen.debugResetView();
    AgentAlertsApi.forget();
    final inner = await visualSetUp(s);
    server = AiStatusOverlay(inner, status: aiStatusOff, failing: failing, routes: routes);
    ApiClient.dio.httpClientAdapter = server;
    AiAssistantState.reset();
    await pumpSim(t, const SimVariant(390, dark: false),
        settle: false,
        home: (_) =>
            NetworkDevicesScreen(isActive: ValueNotifier<bool>(true)));
    await settle(t);
  }

  Future<void> finish(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 25));
    await visualTearDown();
    AiAssistantState.reset();
    DeviceAlertsService.instance.unreadCount.value = 0;
    AgentAlertsApi.forget();
  }

  // ٧ نوفمبر (المالك: «القوائم والازرار صارت بتزاحم كبير»): جنب البحث على الهاتف التنبيهات · المزيد · الإضافة (و VPN حين
  // يظهر) — «نوع العرض» و«تحديث»/«فحص شامل» داخل «المزيد».
  testWidgets('المالك: العنوان الموحّد، والبحث وأدواته الثلاث بترتيبها',
      (t) async {
    await open(t, s1bSasOwner);
    expect(t.takeException(), isNull);
    expect(find.byType(AppBar), findsNothing, reason: 'لا شريط علويّ بعد الآن');
    expect(find.byType(TabHeader), findsOneWidget);
    expect(find.text('الأجهزة'), findsOneWidget);
    expect(find.byType(TopActions), findsOneWidget);
    for (final f in [siren, more, add]) {
      expect(f, findsOneWidget);
    }
    expect(view, findsNothing, reason: 'نوع العرض داخل «المزيد»');
    expect(refresh, findsNothing, reason: 'التحديث داخل «المزيد»');
    // من اليمين: البحث ← التنبيهات ← المزيد ← الإضافة.
    final search = t.getRect(find.byType(TextField));
    final xs = [siren, more, add].map((f) => t.getCenter(f).dx);
    expect(search.left, greaterThan(xs.first));
    final list = xs.toList();
    for (var i = 1; i < list.length; i++) {
      expect(list[i], lessThan(list[i - 1]));
    }
    // و«+» تحت الترس تماماً (عمودٌ واحد).
    final gear = find.byKey(const ValueKey('top-actions-settings'));
    expect(t.getCenter(add).dx, moreOrLessEquals(t.getCenter(gear).dx));
    // حسابٌ بلا أجهزة: لا كارت «الشبكة الآن» ولا شريط («٠ من ٠ تعمل» فوق «لا توجد أجهزة» ضجيج).
    expect(find.byKey(const ValueKey('devices-health-card')), findsNothing);
    expect(find.byKey(const ValueKey('devices-strip')), findsNothing);
    expect(find.text('لا توجد أجهزة'), findsOneWidget);
    await finish(t);
  });

  testWidgets('موظّفٌ بـ«عرض الأجهزة» وحدها: بلا «+»، و«إدارة المناطق» مقفلةٌ لا مخفيّة',
      (t) async {
    await open(t, viewer);
    expect(add, findsNothing);
    expect(siren, findsOneWidget);
    await t.tap(more);
    await t.pumpAndSettle();
    expect(find.text('تحديث فوري'), findsOneWidget);
    expect(find.text('نظرة عامّة'), findsNothing, reason: 'أُلغيت (٣١ أكتوبر) — مكانها نوع العرض');
    expect(find.text('اكتشاف أجهزة الشبكة'), findsNothing);
    // ١٥ ديسمبر: «إدارة المناطق» بـ«المزيد» مقفلةٌ لا مخفيّة — نقرتها رسالةٌ لا شاشة المناطق.
    final regions = find.ancestor(of: find.text('إدارة المناطق'), matching: find.byType(PopupMenuItem<String>));
    expect(regions, findsOneWidget);
    expect(find.descendant(of: regions, matching: find.byIcon(LucideIcons.lock300)), findsOneWidget);
    await t.tap(find.text('إدارة المناطق'));
    await t.pumpAndSettle();
    expect(find.text('إدارة المناطق تحتاج صلاحيّة إدارة الأجهزة'), findsOneWidget);
    expect(find.text('الأجهزة'), findsOneWidget, reason: 'بقي بقسم الأجهزة — لم تُفتح شاشة المناطق');
    await finish(t);
  });

  testWidgets('«المزيد» للمالك بمجموعاتٍ بعناوين (العرض · شبكتي · أدوات) — «إدارة المناطق» تحت «شبكتي»، والإضافة والاكتشاف في «+»', (t) async {
    await open(t, s1bSasOwner);
    await t.tap(more);
    await t.pumpAndSettle();
    expect(find.text('نظرة عامّة'), findsNothing, reason: 'أُلغيت (٣١ أكتوبر) — مكانها نوع العرض');
    expect(find.textContaining('الترتيب · '), findsOneWidget);
    expect(find.text('شبكة الألياف'), findsOneWidget);
    // ١٥ ديسمبر (التصميم الثالث): عناوين المجموعات
    for (final h in ['العرض', 'شبكتي', 'أدوات']) {
      expect(find.text(h), findsOneWidget, reason: h);
    }
    // ١٥ ديسمبر (المالك: «ادارة المناطق اختفت بال٣ نقاط»): «إدارة المناطق» تحت «شبكتي» بأيقونتها (لا قفل).
    final regions = find.ancestor(of: find.text('إدارة المناطق'), matching: find.byType(PopupMenuItem<String>));
    expect(regions, findsOneWidget);
    expect(find.descendant(of: regions, matching: find.byIcon(LucideIcons.mapPinPlus300)), findsOneWidget);
    expect(t.getTopLeft(regions).dy, greaterThan(t.getTopLeft(find.text('شبكتي')).dy), reason: 'تحت عنوان «شبكتي»');
    expect(t.getTopLeft(regions).dy, lessThan(t.getTopLeft(find.text('أدوات')).dy), reason: 'قبل «أدوات»');
    // الاكتشاف في «+» وحده — لا تكرار في «المزيد».
    expect(find.text('اكتشاف أجهزة الشبكة'), findsNothing);
    await t.tapAt(const Offset(10, 700));
    await t.pumpAndSettle();
    await t.tap(add);
    await t.pumpAndSettle();
    expect(find.text('إضافة جهاز'), findsOneWidget);
    expect(find.text('اكتشاف أجهزة الشبكة'), findsOneWidget);
    // «+» للإضافة وحدها — «إدارة المناطق» بـ«المزيد» (وبورقة «تصفية»).
    expect(find.text('إدارة المناطق'), findsNothing);
    await t.tapAt(const Offset(10, 700));
    await t.pumpAndSettle();
    await finish(t);
  });

  // ٢٠ ديسمبر (المالك: «أهمّ شي فحص التشباك الترددي للسكاتر… ابدي بالمرحلة الاولى»).
  testWidgets('«تشابك التردّدات» بـ«المزيد» تحت «شبكتي» بعد «عرض البرج» — نقرتها تفتح شاشتها بأجهزة الصفحة', (t) async {
    final reader = SpectrumScreen.readDevice;
    final layouts = SpectrumScreen.loadLayouts;
    // لا جلسة جهازٍ حقيقيّة في الاختبار
    SpectrumScreen.readDevice = (d) async => throw StateError('لا قراءة في الاختبار');
    SpectrumScreen.loadLayouts = () async => TowerLayouts.empty;
    addTearDown(() {
      SpectrumScreen.readDevice = reader;
      SpectrumScreen.loadLayouts = layouts;
    });
    NetworkDevicesApi.debugService = (d) async => (status: 'online', responseMs: 3, packetLoss: 0.0);
    addTearDown(() => NetworkDevicesApi.debugService = null);
    await open(t, s1bSasOwner, routes: {
      'GET $devicesPath': {
        'success': true,
        'data': [
          {'id': 1, 'admin_id': 2, 'name': 'سكتر الشمال', 'type': 'sector', 'brand': 'mikrotik', 'ip': '10.0.0.1',
            'port': 8728, 'has_credentials': 1, 'last_status': 'online', 'created_at': '2026-11-01T10:00:00Z'},
          {'id': 2, 'admin_id': 2, 'name': 'سويج', 'type': 'switch', 'brand': 'cisco', 'ip': '10.0.0.2',
            'port': 22, 'has_credentials': 1, 'last_status': 'online', 'created_at': '2026-11-01T10:00:00Z'},
        ],
      },
    });
    await t.tap(more);
    await t.pumpAndSettle();
    final item = find.ancestor(of: find.text('تشابك التردّدات'), matching: find.byType(PopupMenuItem<String>));
    expect(item, findsOneWidget);
    expect(find.descendant(of: item, matching: find.byIcon(LucideIcons.audioWaveform300)), findsOneWidget);
    expect(t.getTopLeft(item).dy, greaterThan(t.getTopLeft(find.text('عرض البرج')).dy), reason: 'بعد «عرض البرج»');
    expect(t.getTopLeft(item).dy, lessThan(t.getTopLeft(find.text('أدوات')).dy), reason: 'تحت «شبكتي»');
    await t.tap(item);
    await settle(t);
    final screen = t.widget<SpectrumScreen>(find.byType(SpectrumScreen));
    expect(screen.devices.map((d) => d.name), ['سكتر الشمال', 'سويج'], reason: 'أجهزة الصفحة المفتوحة — والشاشة تختار اللاسلكيّ منها');
    expect(find.text('سكتر الشمال'), findsWidgets);
    expect(screen.onOpenDevice, isNotNull, reason: 'نقرة الراديو تفتح جهازه');
    expect(find.byKey(const ValueKey('spectrum-summary')), findsOneWidget);
    expect(t.takeException(), isNull);
    await finish(t);
  });

  testWidgets('نوع العرض داخل «المزيد»: «قائمة» ⇄ «بطاقات كبيرة» (لا «جدول» على الهاتف) — والاختيار يبقى', (t) async {
    await open(t, s1bSasOwner);
    expect(find.byType(DeviceBigCard), findsNothing, reason: 'الافتراضيّ على الهاتف القائمة');
    final listItem = find.byKey(const ValueKey('devices-view-list'));
    final bigItem = find.byKey(const ValueKey('devices-view-big'));
    bool checked(Finder item) =>
        find.descendant(of: item, matching: find.byIcon(LucideIcons.check300)).evaluate().isNotEmpty;
    await t.tap(more);
    await t.pumpAndSettle();
    expect(find.text('عرض قائمة'), findsOneWidget);
    expect(find.text('عرض بطاقات كبيرة'), findsOneWidget);
    expect(find.text('عرض جدول'), findsNothing, reason: 'الجدول للحاسبة وحدها');
    expect(checked(listItem), isTrue, reason: 'المختار عليه ✓');
    expect(checked(bigItem), isFalse);
    await t.tap(bigItem);
    await settle(t);
    expect(t.takeException(), isNull);
    // (هذا الحساب بلا أجهزة — البطاقات نفسها في device_big_card_test.)
    // يبقى بعد إعادة بناء الشاشة (الخروج من التبويب والعودة)
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
    await pumpSim(t, const SimVariant(390, dark: false),
        settle: false, home: (_) => NetworkDevicesScreen(isActive: ValueNotifier<bool>(true)));
    await settle(t);
    await t.tap(more);
    await t.pumpAndSettle();
    expect(checked(bigItem), isTrue, reason: 'الاختيار يبقى بين الزيارات');
    expect(checked(listItem), isFalse);
    await t.tap(listItem);
    await settle(t);
    expect(find.byType(DeviceBigCard), findsNothing);
    await t.tap(more);
    await t.pumpAndSettle();
    expect(checked(listItem), isTrue);
    await t.tapAt(const Offset(10, 700));
    await t.pumpAndSettle();
    await finish(t);
  });

  testWidgets('🚨 فشل التحميل ⇒ الأدوات ظاهرة و«تحديث» يعيد المحاولة',
      (t) async {
    await open(t, s1bSasOwner, failing: {'GET $devicesPath'});
    expect(find.text('لا توجد أجهزة'), findsNothing);
    expect(more, findsOneWidget, reason: '«تحديث» فيه — طريق إعادة المحاولة الوحيد');
    expect(add, findsOneWidget);
    expect(find.byType(TopActions), findsOneWidget);
    final before = server.requests.where((r) => r.path == devicesPath).length;
    server.failing.clear();
    await t.tap(more);
    await t.pumpAndSettle();
    await t.tap(find.text('تحديث فوري'));
    await settle(t);
    expect(server.requests.where((r) => r.path == devicesPath).length,
        greaterThan(before));
    expect(find.text('لا توجد أجهزة'), findsOneWidget, reason: 'زال الخطأ');
    await finish(t);
  });

  testWidgets('تنبيهات الأجهزة: عددها على الصفّارة، والنقر يفتح شاشتها',
      (t) async {
    DeviceAlertsService.instance.unreadCount.value = 2;
    await open(t, s1bSasOwner);
    // الشارة على ركن الصفّارة نفسها (لا عددٌ آخر في الشاشة الفارغة).
    expect(find.text('2'), findsOneWidget);
    expect((t.getCenter(find.text('2')) - t.getCenter(siren)).distance,
        lessThan(40));
    await t.tap(siren);
    await settle(t);
    expect(find.byType(DeviceAlertsScreen), findsOneWidget);
    await finish(t);
  });

  // «تنبيهات أجهزتي» من الخادم (٤ نوفمبر — server/agentAlerts.js)
  Map<String, Object> agentAlerts(Map<String, dynamic> data) => {
        'GET /api/v2/agent-alerts/status': {'success': true, 'data': data},
        'GET /api/v2/agent-alerts/log': {'success': true, 'data': {'available': true, 'items': <Object>[]}},
      };

  testWidgets('«تنبيهات أجهزتي» من الخادم: الصفّارة تعدّ المنقطعة الآن وتفتحها، وتنبيه الهاتف المحمول المحلّيّ يسكت', (t) async {
    final since = DateTime.now().subtract(const Duration(minutes: 7)).millisecondsSinceEpoch;
    await open(t, s1bSasOwner, routes: agentAlerts({
      'available': true, 'enabled': true, 'notify_up': true, 'can_use': true, 'can_edit': true, 'devices': 3, 'monitored': 3,
      'down': [{'id': 1, 'name': 'سكتر 2', 'since_ms': since}, {'id': 2, 'name': 'لنك', 'since_ms': since}], 'quiet': <Object>[],
      'network_down': false,
    }));
    expect(server.requests.where((r) => r.path == '/api/v2/agent-alerts/status'), isNotEmpty, reason: 'يُقرأ مع أوّل تحميل');
    expect(find.text('2'), findsOneWidget, reason: 'العدّاد = المنقطعة الآن من الخادم');
    expect((t.getCenter(find.text('2')) - t.getCenter(siren)).distance, lessThan(40));
    expect(AgentAlertsApi.shouldFireLocalAlerts(), isFalse, reason: 'الخادم يقول الانطفاء ⇒ لا إشعار هاتف ثانٍ');
    await t.tap(siren);
    await settle(t);
    expect(find.byType(AgentAlertsScreen), findsOneWidget);
    expect(find.text('جهازان منقطعان الآن'), findsOneWidget);
    await finish(t);
  });

  testWidgets('«تنبيهات أجهزتي» أطفأها الوكيل ⇒ تفتح شاشتها لكنّ تنبيه الهاتف المحمول المحلّيّ يعود', (t) async {
    await open(t, s1bSasOwner, routes: agentAlerts({
      'available': true, 'enabled': false, 'notify_up': true, 'can_use': true, 'can_edit': true, 'devices': 3, 'monitored': 3,
      'down': <Object>[], 'quiet': <Object>[], 'network_down': false,
    }));
    expect(AgentAlertsApi.shouldFireLocalAlerts(), isTrue);
    await t.tap(siren);
    await settle(t);
    expect(find.byType(AgentAlertsScreen), findsOneWidget);
    expect(find.text('التنبيه مطفأ — لا يُقال لك شيء'), findsOneWidget);
    await finish(t);
  });

  testWidgets('غير مفتوحةٍ للحساب ⇒ الصفّارة كما كانت: عدّاد الهاتف المحمول وشاشته، والتنبيه المحلّيّ يعمل', (t) async {
    DeviceAlertsService.instance.unreadCount.value = 3;
    await open(t, s1bSasOwner, routes: agentAlerts({'available': false}));
    expect(find.text('3'), findsOneWidget);
    expect(AgentAlertsApi.shouldFireLocalAlerts(), isTrue);
    await t.tap(siren);
    await settle(t);
    expect(find.byType(DeviceAlertsScreen), findsOneWidget);
    expect(find.byType(AgentAlertsScreen), findsNothing);
    await finish(t);
  });

  testWidgets('الضغط المطوّل على الصفّارة ⇒ إشعارٌ تجريبيّ كما كان', (t) async {
    await open(t, s1bSasOwner);
    await t.longPress(siren);
    await settle(t, seconds: 1);
    expect(find.textContaining('إشعار تجريبي'), findsOneWidget);
    await settle(t, seconds: 4);
    await finish(t);
  });

  // أقصى سلّم خطٍّ يسمح به التطبيق (١٫٢) على أضيق شاشة: لا فيضان في أيّ
  // تبويب بعد إضافة المساعد جنب الجرس ونزول الأدوات جنب البحث.
  testWidgets('٣٢٠ وخطّ ١٫٢: التبويبات الأربعة بلا فيضان', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final inner = await visualSetUp(s1bSasOwner);
    server = AiStatusOverlay(inner, status: aiStatusOn);
    ApiClient.dio.httpClientAdapter = server;
    AiAssistantState.reset();
    await pumpSim(t, const SimVariant(320, dark: false),
        settle: false, home: (_) => const MainShell());
    await settle(t, seconds: 3);
    expect(t.takeException(), isNull, reason: 'الرئيسيّة');
    for (final tab in ['nav.subscribers', 'nav.devices', 'nav.more']) {
      await t.tap(find.text(tab.tr()).last);
      await settle(t, seconds: 3);
      expect(t.takeException(), isNull, reason: tab);
      expect(find.byType(TopActions), findsOneWidget, reason: tab);
    }
    await finish(t);
  });

  testWidgets('المراجعة: الفحص الجاري يوقف جولة الحال وانتهاؤه يستأنفها فوراً؛ وإغلاقه وهو يجري لا يكسر الشجرة', (t) async {
    var probes = 0;
    NetworkDevicesApi.debugService = (d) async {
      probes++;
      return (status: 'online', responseMs: 3, packetLoss: 0.0);
    };
    addTearDown(() => NetworkDevicesApi.debugService = null);
    await open(t, s1bSasOwner, routes: {
      'GET $devicesPath': {
        'success': true,
        'data': [
          {'id': 1, 'admin_id': 2, 'name': 'راوتر التوزيع', 'type': 'router', 'brand': 'mikrotik', 'ip': '10.0.0.1',
            'port': 8728, 'has_credentials': 1, 'last_status': 'online', 'created_at': '2026-11-01T10:00:00Z'},
        ],
      },
    });
    expect(probes, greaterThan(0), reason: 'جولة الفتح');
    final before = probes;
    DeviceSweep.acquire(); // فحصٌ شامل بدأ فوق القسم
    for (var i = 0; i < 7; i++) {
      await t.pump(const Duration(seconds: 10));
    }
    expect(probes, before, reason: '٧٠ث بلا جولة حال والفحص يجري');
    DeviceSweep.release(); // انتهى
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(probes, greaterThan(before), reason: 'جولةٌ فوريّة لا انتظار ٢٠ث');
    // فاحصٌ يُغلق وهو يجري (يُفلت الإمساك من dispose والشجرة مقفلة) ⇒ لا setState داخلها
    for (var i = 0; i < 3; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    final nav = Navigator.of(t.element(find.byType(NetworkDevicesScreen)));
    unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const _HoldWhileShown())));
    await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(DeviceSweep.suspended, isTrue);
    nav.pop();
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(t.takeException(), isNull, reason: 'setState() داخل شجرةٍ مقفلة');
    expect(DeviceSweep.suspended, isFalse);
    await finish(t);
  });

  testWidgets('المراجعة الثانية: فحصٌ انتهى والتطبيق بالخلفيّة ⇒ لا تعود حلقة العشرين ثانية هناك؛ والعودة تعيدها بجولةٍ فوريّة',
      (t) async {
    var probes = 0;
    NetworkDevicesApi.debugService = (d) async {
      probes++;
      return (status: 'online', responseMs: 3, packetLoss: 0.0);
    };
    addTearDown(() => NetworkDevicesApi.debugService = null);
    await open(t, s1bSasOwner, routes: {
      'GET $devicesPath': {
        'success': true,
        'data': [
          {'id': 1, 'admin_id': 2, 'name': 'راوتر التوزيع', 'type': 'router', 'brand': 'mikrotik', 'ip': '10.0.0.1',
            'port': 8728, 'has_credentials': 1, 'last_status': 'online', 'created_at': '2026-11-01T10:00:00Z'},
        ],
      },
    });
    void life(List<AppLifecycleState> states) {
      for (final s in states) {
        t.binding.handleAppLifecycleStateChanged(s);
      }
    }

    DeviceSweep.acquire(); // فحصٌ شامل يجري
    // الوكيل انتقل لتطبيقٍ آخر
    life(const [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
    await t.pump();
    final before = probes;
    DeviceSweep.release(); // انتهى بالخلفيّة
    for (var i = 0; i < 7; i++) {
      await t.pump(const Duration(seconds: 10));
    }
    expect(probes, before, reason: '٧٠ث بالخلفيّة بلا جولة حال ولا رفع نتائج');
    life(const [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(probes, greaterThan(before), reason: 'العودة ⇒ جولةٌ فوريّة');
    await finish(t);
  });
}

/// صفحةٌ تمسك القسم ما دامت ظاهرة وتفلته من dispose — كفاحصٍ أُغلق وهو يجري.
class _HoldWhileShown extends StatefulWidget {
  const _HoldWhileShown();
  @override
  State<_HoldWhileShown> createState() => _HoldWhileShownState();
}

class _HoldWhileShownState extends State<_HoldWhileShown> {
  @override
  void initState() {
    super.initState();
    DeviceSweep.acquire();
  }

  @override
  void dispose() {
    DeviceSweep.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox());
}
