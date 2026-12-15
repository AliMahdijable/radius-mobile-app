import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/core/platform/app_platform.dart';
import 'package:rad_mysvcs/core/platform/desktop_layout.dart';
import 'package:rad_mysvcs/core/widgets/app_sheet.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/device_vitals.dart';
import 'package:rad_mysvcs/screens/network_devices/network_device_form_sheet.dart';
import 'package:rad_mysvcs/screens/network_devices/network_devices_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/regions_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/devices_filter_bar.dart';
import 'package:rad_mysvcs/services/ai_assistant_state.dart';
import 'package:rad_mysvcs/services/device_alerts_service.dart';
import 'package:rad_mysvcs/services/device_stats_cache.dart';

import 'sim_el/sim_harness.dart';
import 'support/ai_status_overlay.dart';
import 'support/devices_demo_data.dart';
import 'visual_perm/visual_perm_harness.dart';

/// شاشة الأجهزة تطلب صلاحيّة الإشعارات المحلّيّة عند فتحها — لا منصّة هنا.
class _NoLocalNotifications extends FlutterLocalNotificationsPlatform {}

/// أعلى صفحة الأجهزة بعد ١ نوفمبر (المالك: «٤ حقول فلاتر واضافات وتوزيع اجهزه ومناطق ماخذات هواي من الصفحه»):
/// سطر البحث وأدواته كما هو و«+» قائمة الإضافات كلّها، ثمّ شريطٌ رفيعٌ واحد بدل بلاطات الإجمالي/المتّصل/المفصول وصفّي
/// الأنواع والمناطق.
///
/// ١٥ ديسمبر (التصميم الثالث): مكان الشريط كارت «الشبكة الآن» — أوّلاً في قائمة الهاتف (devices_health_groups_test)، ثمّ
/// بكلمة المالك «نعم نطبقهم» في «بطاقات كبيرة» وعلى الحاسبة أيضاً (سطران على العريضة). فيه حبّتا «مفصولة/متقطّع» و«تصفية»
/// (الورقة نفسها)، والمرشّحات الفعّالة شرائحَ بـ✕. والشريط باقٍ لوضع التحديد وحده («تحديد الكلّ» يأخذ المعروض).
///
/// بياناتٌ تجريبيّة ([DevicesDemoData]): ١٤ جهازاً بأربع مناطق. والفحص الحيّ مطفأ (`isActive: false`) — في الاختبار يجعل
/// كلّ جهازٍ «مفصولاً»، فتبقى الحالات كما ردّها الخادم.
void main() {
  setUpAll(() async {
    await simSetUpAll();
    FlutterLocalNotificationsPlatform.instance = _NoLocalNotifications();
  });

  /// موظّفٌ بـ«عرض الأجهزة» وحدها — بلا إدارة.
  const viewer = Scenario(
    id: 'T_dev_filters_viewer',
    title: 'موظّف — عرض الأجهزة',
    actor: Actor.elEmployee,
    provider: null,
    keys: {'devices.view': true},
  );

  final names = {
    for (final j in DevicesDemoData.devices()) j['id'] as int: NetworkDevice.fromJson(j).name,
  };
  Finder device(int id) => find.text(names[id]!);
  Finder key(String k) => find.byKey(ValueKey(k));
  final sheet = find.byType(DevicesFilterSheet);
  Finder inSheet(String text) => find.descendant(of: sheet, matching: find.text(text));
  Finder inStrip(String text) => find.descendant(of: key('devices-strip'), matching: find.text(text));
  Finder inCard(String k, String text) => find.descendant(of: key(k), matching: find.text(text));

  /// الشريحة التي تحمل [label] في [scope] — لقراءة عددها وحالها.
  DeviceFilterChip chipIn(WidgetTester t, Finder scope, String label) => t.widget<DeviceFilterChip>(find
      .ancestor(of: find.descendant(of: scope, matching: find.text(label)), matching: find.byType(DeviceFilterChip))
      .first);

  Future<void> settle(WidgetTester t, {int ms = 1500}) async {
    for (var i = 0; i < ms ~/ 100; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester t, {Scenario s = s1bSasOwner, double width = 390, bool desk = false, bool big = true}) async {
    NetworkDevicesScreen.debugResetView();
    final inner = await visualSetUp(s);
    if (big && !desk) await const FlutterSecureStorage().write(key: 'devices.view.v1', value: DevicesView.big.key);
    ApiClient.dio.httpClientAdapter = AiStatusOverlay(inner, status: aiStatusOff, routes: DevicesDemoData.routes());
    AiAssistantState.reset();
    final screen = NetworkDevicesScreen(isActive: ValueNotifier<bool>(false));
    await pumpSim(t, SimVariant(width, dark: false),
        settle: false, home: (_) => desk ? DesktopScope(child: Scaffold(body: screen)) : screen);
    await settle(t);
    expect(t.takeException(), isNull);
  }

  Future<void> finish(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 25));
    await visualTearDown();
    AiAssistantState.reset();
    DeviceAlertsService.instance.unreadCount.value = 0;
    AppPlatform.debugIsDesktop = null;
  }

  /// «تصفية» من الكارت (أو من الشريط في وضع التحديد: [from] = `devices-filters`).
  Future<void> openSheet(WidgetTester t, {String from = 'devices-health-filter'}) async {
    await t.tap(key(from));
    await settle(t, ms: 800);
    expect(sheet.hitTestable(), findsOneWidget);
  }

  /// وضع التحديد من القائمة بضغطٍ مطوّل على [id] — رأسه الشريط.
  Future<void> select(WidgetTester t, int id) async {
    await t.longPress(device(id));
    await settle(t, ms: 500);
    expect(key('devices-strip'), findsOneWidget);
  }

  testWidgets('«بطاقات كبيرة»: كارت «الشبكة الآن» مكان الشريط — كم تعمل من كم، والمفصولة، و«تصفية» بلا عدد', (t) async {
    await open(t);
    expect(key('devices-health-card'), findsOneWidget);
    expect(key('devices-strip'), findsNothing, reason: 'الشريط لوضع التحديد وحده');
    // الكتل القديمة ذهبت: بلاطة «الإجمالي»، وصفّ المناطق («كلّ المناطق» في الورقة وحدها).
    expect(find.text('الإجمالي'), findsNothing);
    expect(find.text('كلّ المناطق'), findsNothing);
    final count = t.widget<Text>(key('devices-health-count')).textSpan!.toPlainText();
    expect(count, startsWith('11 '));
    expect(count, contains('من 14 تعمل'));
    expect(inCard('devices-health-offline', '2 مفصولة'), findsOneWidget);
    expect(inCard('devices-health-filter', 'تصفية'), findsOneWidget);
    expect(find.byKey(const ValueKey('devices-health-active-region')), findsNothing);
    // الهاتف: الكارت بأسطره (العدد فوق الشريط فوق الحبّات)، وأوّل بطاقةٍ كبيرة تبدأ في نصف الشاشة الأعلى.
    expect(t.getCenter(key('devices-health-bar')).dy, greaterThan(t.getRect(key('devices-health-count')).bottom));
    expect(t.getRect(key('devices-health-filter')).top, greaterThan(t.getCenter(key('devices-health-bar')).dy));
    expect(t.getTopLeft(device(9)).dy, lessThan(844 / 2));
    await finish(t);
  });

  testWidgets('«بطاقات كبيرة»: «مفصولة» من الكارت نقرةٌ تُرشِّح والثانية تُلغي', (t) async {
    await open(t);
    await t.tap(key('devices-health-offline'));
    await settle(t, ms: 500);
    expect(device(3), findsOneWidget);
    expect(device(13), findsOneWidget);
    expect(device(9), findsNothing, reason: 'المتّصل خارج المرشّح');
    // الكارت يصف الشبكة كلّها — أعداده لا تتغيّر بالمرشّح
    expect(inCard('devices-health-offline', '2 مفصولة'), findsOneWidget);
    expect(t.widget<Text>(key('devices-health-count')).textSpan!.toPlainText(), contains('من 14 تعمل'));
    await t.tap(key('devices-health-offline'));
    await settle(t, ms: 500);
    expect(device(9), findsOneWidget);
    await finish(t);
  });

  testWidgets('ورقة «تصفية» من الكارت: المنطقة والحالة معاً، فوراً — والفعّالة شرائح بـ✕ في الكارت تُزال بنقرة', (t) async {
    await open(t);
    await openSheet(t);
    for (final s in ['الحالة', 'النوع', 'المنطقة', 'كلّ المناطق', 'بلا منطقة']) {
      expect(inSheet(s), findsOneWidget, reason: s);
    }
    expect(inSheet('إدارة المناطق'), findsOneWidget, reason: 'المالك يدير المناطق من هنا أيضاً');
    expect(inSheet('عرض 14 جهازاً'), findsOneWidget);
    await t.tap(inSheet('الكورنيش'));
    await settle(t, ms: 400);
    expect(inSheet('عرض 3 أجهزة'), findsOneWidget);
    expect(inSheet('يعرض 3 من 14'), findsOneWidget);
    expect(chipIn(t, sheet, 'مفصول').count, 1, reason: 'المفصول في الكورنيش وحدها');
    expect(chipIn(t, sheet, 'برج الشهداء').count, 4, reason: 'عدّاد المناطق لا يتقيّد بالمنطقة المختارة');
    // تُطبَّق فوراً — القائمة خلف الورقة تغيّرت قبل إغلاقها.
    expect(device(9), findsNothing);
    await t.tap(inSheet('متّصل'));
    await settle(t, ms: 400);
    expect(inSheet('عرض جهازين'), findsOneWidget);
    await t.tap(inSheet('عرض جهازين'));
    await settle(t, ms: 800);
    expect(sheet, findsNothing);
    expect(device(5), findsOneWidget);
    expect(device(10), findsOneWidget);
    expect(device(13), findsNothing, reason: 'أولت الكورنيش مفصول');
    // الكارت: «تصفية» بعددها، والمنطقة و«متّصل» شريحتان بـ✕
    expect(inCard('devices-health-filter', 'تصفية · 2'), findsOneWidget);
    expect(inCard('devices-health-active-region', 'الكورنيش'), findsOneWidget);
    expect(inCard('devices-health-active-status', 'متّصل'), findsOneWidget);
    expect(find.descendant(of: key('devices-health-active-region'), matching: find.byIcon(LucideIcons.x300)), findsOneWidget);
    await t.tap(key('devices-health-active-region'));
    await settle(t, ms: 500);
    expect(key('devices-health-active-region'), findsNothing);
    expect(inCard('devices-health-filter', 'تصفية · 1'), findsOneWidget);
    expect(device(9), findsOneWidget, reason: 'المتّصل في كلّ المناطق');
    expect(inCard('devices-health-active-status', 'متّصل'), findsOneWidget, reason: '«متّصل» باقٍ');
    await t.tap(key('devices-health-active-status'));
    await settle(t, ms: 500);
    expect(key('devices-health-active-status'), findsNothing);
    expect(inCard('devices-health-filter', 'تصفية'), findsOneWidget);
    // لا مرشّح بعد ⇒ الأربعة عشر كلّها (المفصولة بعيدةٌ أسفل البطاقات الكبيرة — الورقة تقول العدد)
    await openSheet(t);
    expect(inSheet('عرض 14 جهازاً'), findsOneWidget);
    await finish(t);
  });

  testWidgets('«إعادة تعيين» في الورقة يمسح الثلاثة، و«بلا منطقة» مرشّحٌ كأيّ منطقة', (t) async {
    await open(t);
    await openSheet(t);
    await t.tap(inSheet('بلا منطقة'));
    await settle(t, ms: 400);
    expect(inSheet('عرض جهاز واحد'), findsOneWidget);
    await t.tap(inSheet('راوترات'));
    await t.tap(inSheet('مفصول'));
    await settle(t, ms: 400);
    expect(inSheet('لا نتائج — غيّر التصفية'), findsOneWidget, reason: 'راوتر الطوارئ لم يُفحص — ليس مفصولاً');
    await t.tap(inSheet('إعادة تعيين'));
    await settle(t, ms: 400);
    expect(inSheet('عرض 14 جهازاً'), findsOneWidget);
    expect(chipIn(t, sheet, 'كلّ المناطق').selected, isTrue);
    await t.tap(find.byIcon(Icons.close_rounded));
    await settle(t, ms: 800);
    expect(sheet, findsNothing);
    expect(inCard('devices-health-filter', 'تصفية'), findsOneWidget);
    for (final a in ['region', 'type', 'status']) {
      expect(key('devices-health-active-$a'), findsNothing, reason: a);
    }
    await finish(t);
  });

  testWidgets('نوعٌ من الورقة ⇒ شريحته بـ✕ في الكارت، و«بلا منطقة» باسمها', (t) async {
    await open(t);
    await openSheet(t);
    await t.tap(inSheet('أخرى'));
    await settle(t, ms: 400);
    await t.tap(inSheet('عرض جهازين'));
    await settle(t, ms: 1200);
    expect(inCard('devices-health-active-type', 'أخرى'), findsOneWidget);
    expect(device(8), findsOneWidget);
    expect(device(13), findsOneWidget);
    expect(device(9), findsNothing);
    await t.tap(key('devices-health-active-type'));
    await settle(t, ms: 500);
    expect(key('devices-health-active-type'), findsNothing);
    expect(device(9), findsOneWidget);
    await openSheet(t);
    await t.tap(inSheet('بلا منطقة'));
    await settle(t, ms: 400);
    await t.tap(inSheet('عرض جهاز واحد'));
    await settle(t, ms: 1200);
    expect(inCard('devices-health-active-region', 'بلا منطقة'), findsOneWidget);
    expect(device(14), findsOneWidget);
    expect(device(9), findsNothing);
    await finish(t);
  });

  testWidgets('«+» قائمة الإضافات: جهاز واكتشاف أجهزة الشبكة (المناطق في ورقة «تصفية») — و«إضافة جهاز» تفتح النموذج', (t) async {
    await open(t);
    await t.tap(find.byIcon(LucideIcons.plus300));
    await settle(t, ms: 600);
    for (final s in ['إضافة جهاز', 'اكتشاف أجهزة الشبكة']) {
      expect(find.text(s), findsOneWidget, reason: s);
    }
    expect(find.text('إدارة المناطق'), findsNothing, reason: 'زرّ الإضافة للإضافة — المناطق من ورقة «تصفية»');
    await t.tap(find.text('إضافة جهاز'));
    await settle(t, ms: 800);
    expect(find.byType(NetworkDeviceFormSheet), findsOneWidget);
    await finish(t);
  });

  testWidgets('«إدارة المناطق» من الورقة تُغلقها وتفتح شاشة المناطق', (t) async {
    await open(t);
    await openSheet(t);
    await t.tap(inSheet('إدارة المناطق'));
    await settle(t, ms: 1200);
    expect(sheet, findsNothing);
    expect(find.byType(RegionsScreen), findsOneWidget);
    await finish(t);
  });

  testWidgets('موظّفٌ بالعرض وحده: الكارت والورقة كما هما، بلا «+» ولا «إدارة المناطق»', (t) async {
    await open(t, s: viewer);
    expect(find.byIcon(LucideIcons.plus300), findsNothing);
    expect(key('devices-health-card'), findsOneWidget);
    await openSheet(t);
    expect(inSheet('المنطقة'), findsOneWidget);
    expect(inSheet('إدارة المناطق'), findsNothing);
    await finish(t);
  });

  testWidgets('وضع التحديد (القائمة): «مفصولة» من الكارت ثمّ ضغطٌ مطوّل — الشريط فوق التحديد والمرشّح يبقى، و«تحديد الكلّ» يأخذ المعروض', (t) async {
    await open(t, big: false);
    await t.tap(key('devices-health-offline'));
    await settle(t, ms: 500);
    await select(t, 13);
    expect(find.text('1 مُحدَّد'), findsOneWidget);
    expect(chipIn(t, key('devices-strip'), 'مفصول').selected, isTrue);
    await t.tap(find.byTooltip('تحديد الكل'));
    await settle(t, ms: 500);
    expect(find.text('2 مُحدَّد'), findsOneWidget);
    await finish(t);
  });

  testWidgets('وضع التحديد: شرائح الشريط نقرةٌ تُرشِّح والثانية تُلغي، ونوعٌ من الورقة يُسحب إلى النظر', (t) async {
    await open(t, big: false);
    await select(t, 3);
    expect(chipIn(t, key('devices-strip'), 'الكلّ').count, 14);
    expect(chipIn(t, key('devices-strip'), 'متّصل').count, 11);
    expect(chipIn(t, key('devices-strip'), 'مفصول').count, 2);
    expect(chipIn(t, key('devices-strip'), 'سكترات').count, 5);
    await t.tap(key('devices-status-offline'));
    await settle(t, ms: 500);
    expect(device(3), findsOneWidget);
    expect(device(13), findsOneWidget);
    expect(device(1), findsNothing, reason: 'المتّصل خارج المرشّح');
    expect(chipIn(t, key('devices-strip'), 'تصفية').badge, 1);
    expect(inStrip('لنكات'), findsNothing, reason: 'لا لنك مفصول — الشريط لا يملؤه صفر');
    await t.tap(key('devices-status-offline'));
    await settle(t, ms: 500);
    expect(device(1), findsOneWidget);
    expect(inStrip('أخرى').hitTestable(), findsNothing, reason: 'آخر الشريط على ٣٩٠ خارج الشاشة');
    await openSheet(t, from: 'devices-filters');
    await t.tap(inSheet('أخرى'));
    await settle(t, ms: 400);
    await t.tap(inSheet('عرض جهازين'));
    await settle(t, ms: 1200);
    expect(inStrip('أخرى').hitTestable(), findsOneWidget);
    expect(chipIn(t, key('devices-strip'), 'أخرى').selected, isTrue);
    expect(device(8), findsOneWidget);
    expect(device(13), findsOneWidget);
    await finish(t);
  });

  testWidgets('٣٢٠ وخطّ ١٫٢: الكارت بشرائحه الفعّالة والورقة بلا فيضان', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await open(t, width: 320);
    await openSheet(t);
    expect(t.takeException(), isNull);
    await t.tap(inSheet('الحيدريّة'));
    await t.tap(inSheet('راوترات'));
    await settle(t, ms: 400);
    expect(t.takeException(), isNull);
    await t.tap(find.byIcon(Icons.close_rounded));
    await settle(t, ms: 800);
    expect(key('devices-health-active-region'), findsOneWidget);
    expect(key('devices-health-active-type'), findsOneWidget);
    expect(t.takeException(), isNull);
    await finish(t);
  });

  testWidgets('الحاسبة: الكارت سطران (العدد والشريط والحبّات صفٌّ واحد)، والورقة نافذةٌ في الوسط، و«+» قائمة', (t) async {
    AppPlatform.debugIsDesktop = true;
    await open(t, width: 1260, desk: true);
    expect(key('devices-health-card'), findsOneWidget);
    expect(key('devices-strip'), findsNothing);
    // صفٌّ واحد: العدد والشريط و«تصفية» على خطٍّ أفقيٍّ واحد — والكارت أقصر من كارت الهاتف.
    final row = t.getCenter(key('devices-health-count')).dy;
    expect(t.getCenter(key('devices-health-bar')).dy, moreOrLessEquals(row, epsilon: 4));
    expect(t.getCenter(key('devices-health-filter')).dy, moreOrLessEquals(row, epsilon: 4));
    expect(t.getSize(key('devices-health-card')).height, lessThan(130));
    await t.tap(key('devices-health-filter'));
    await settle(t, ms: 800);
    expect(find.byType(DeskSheetDialog), findsOneWidget);
    expect(sheet, findsOneWidget);
    await t.tap(inSheet('المركز'));
    await settle(t, ms: 400);
    expect(inSheet('عرض 3 أجهزة'), findsOneWidget);
    await t.tap(inSheet('عرض 3 أجهزة'));
    await settle(t, ms: 800);
    expect(find.byType(DeskSheetDialog), findsNothing);
    expect(inCard('devices-health-filter', 'تصفية · 1'), findsOneWidget);
    expect(inCard('devices-health-active-region', 'المركز'), findsOneWidget);
    expect(t.getCenter(key('devices-health-active-region')).dy, moreOrLessEquals(row, epsilon: 4));
    await t.tap(find.byIcon(LucideIcons.plus300));
    await settle(t, ms: 600);
    expect(find.text('اكتشاف أجهزة الشبكة'), findsOneWidget);
    await finish(t);
  });

  // ١٥ ديسمبر (المالك: «اي ضيفه بالبطاقات الكبيرة وجدول الحاسبة هم»): «معدّل CCQ» عمودٌ بعد «الاستجابة».
  testWidgets('الحاسبة: عمود «معدّل CCQ» في الجدول — من آخر قراءة السكتر، و«—» لما لا رقم له، ويتجدّد مع القراءة', (t) async {
    AppPlatform.debugIsDesktop = true;
    addTearDown(DeviceStatsCache.instance.clear);
    DeviceStatsCache.instance.putLight(2, const DeviceDetail(glance: DeviceGlance(isAp: true, sectorCcq: 81)));
    await open(t, width: 1260, desk: true);
    expect(find.text('معدّل CCQ'), findsOneWidget, reason: 'رأس العمود');
    Finder cell(int id) => find.byKey(ValueKey(('devices-desk-ccq', id)));
    expect(t.widget<Text>(cell(2)).data, '81%', reason: 'سكتر ميكروتك بآخر قراءةٍ خفيفة');
    expect(t.widget<Text>(cell(4)).data, '—', reason: 'لنك ميموزا: لا معدّل');
    // قراءةٌ أحدث تُحدّث الخليّة بلا إعادة فتح
    DeviceStatsCache.instance.putLight(2, const DeviceDetail(glance: DeviceGlance(isAp: true, sectorCcq: 64)));
    await t.pump();
    expect(t.widget<Text>(cell(2)).data, '64%');
    expect(t.takeException(), isNull);
    await finish(t);
  });
}
