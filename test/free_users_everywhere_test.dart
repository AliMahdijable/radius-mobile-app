import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_config_api.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/api/free_users_api.dart';
import 'package:rad_mysvcs/api/subscriber_contacts_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/extend_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_actions.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_v3.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «الفري بكل النظام» (١٥ ديسمبر — المالك: «اي ابدي بالبوابة وتاريخ الفري بقائمة المشتركين»): يوزر الفري يُعرض بقائمة المشتركين
/// وصفحته بـ«مدفوع حتى» لا بتاريخ شركته البعيد، بشارة «فري» بأوضاع الكارت الثلاثة؛ و«تجديد الاشتراك» له ⇒ «تجديد فري» (نافذة بيع الفري
/// بسعرها، بصلاحيّة «بيع اليوزرات الفري») — ومن أيّ مدخل تجديد (showActivateSheet) لا نافذة الشركة. «كل الشركات» وخادمٌ بلا حدود
/// التقويم (مفتاح free_users_until مطفأ) ⇒ كما كان.

Map<String, dynamic> _item({String idx = '7', String state = 'active', bool bounds = true}) => {
      'id': 1,
      'idx': idx,
      'username': 'user7',
      'sub_name': 'اثير الركابي',
      'sub_phone': '07765670141',
      'price': 15000,
      'state': state,
      'paid_until': switch (state) { 'pending' => null, 'expired' => '2026-12-01 12:33:00', _ => '2026-12-26 12:33:00' },
      'minutes_left': state == 'pending' ? null : (state == 'expired' ? -120 : 43000),
      'sas_enabled': state == 'active' ? 1 : 0,
      'fail_count': 0,
      if (bounds) ...{
        'sell_from': '2026-12-26 12:33:00',
        'until_min': '2026-12-27',
        'until_max': '2027-12-26',
        'set_until_min': '2026-12-16',
        'set_until_max': '2027-12-15',
      },
    };

FreeList _list(List<Map<String, dynamic>> items, {bool enabled = true}) => FreeList.fromJson({
      'success': true,
      'enabled': enabled,
      'family': 'sas4',
      'items': items,
      'summary': {'active': 1, 'expired': 0, 'pending': 0, 'ending_soon': 0},
    })!;

Subscriber _sub({String? companyKey}) => Subscriber.fromJson({
      'idx': '7',
      'username': 'user7',
      'firstname': 'اثير',
      'lastname': 'الركابي',
      'phone': '9647765670141',
      'profile_name': '3--Standard',
      'profile_id': 7,
      // تاريخ الشركة البعيد — اليوزر مدفوعٌ للشركة لسنة
      'expiration': '2027-11-30 23:59:00',
      'online_status': 0,
      'enabled': 1,
      'notes': '0',
      'parent_username': 'admin@popq',
      'package_price': 45000,
    }).withCompany(companyKey);

void main() {
  tearDown(FreeUsersState.reset);

  group('العرض (نسخةٌ للعرض وحده)', () {
    test('يوزرٌ بقسم الفري ⇒ «مدفوع حتى» انتهاءً وأيّامه من الدقائق المتبقّية — والمشترك الأصليّ لا يتغيّر', () {
      FreeUsersState.seen(_list([_item()]));
      final s = _sub();
      final d = FreeUsersState.displayOf(s);
      expect(d.item?.id, 1);
      expect(d.sub.expiration, '2026-12-26 12:33:00');
      expect(d.sub.remainingDays, 29, reason: '43000 دقيقة');
      expect(d.sub.parsedExpiration, DateTime(2026, 12, 26, 12, 33));
      expect([d.sub.username, d.sub.idx, d.sub.profileName, d.sub.notes], [s.username, s.idx, s.profileName, s.notes]);
      expect(s.expiration, '2027-11-30 23:59:00', reason: 'العمليّات بالأصل');
    });

    test('بانتظار البيع ⇒ بلا انتهاء (لا تاريخ الشركة)؛ منتهٍ ⇒ أيّامٌ سالبة', () {
      FreeUsersState.seen(_list([_item(state: 'pending')]));
      final p = FreeUsersState.displayOf(_sub());
      expect([p.item?.id, p.sub.expiration, p.sub.remainingDays], [1, null, null]);
      FreeUsersState.seen(_list([_item(state: 'expired')]));
      final e = FreeUsersState.displayOf(_sub());
      expect([e.sub.remainingDays, e.sub.isExpired], [-1, true]);
    });

    test('كما كان: لا قائمة بعد · القسم مطفأ · بلا حدود التقويم (مفتاحٌ مطفأ أو خادمٌ أقدم) · يوزرٌ آخر · «كل الشركات»', () {
      final s = _sub();
      expect(FreeUsersState.displayOf(s).item, isNull, reason: 'لم تصل القائمة');
      FreeUsersState.seen(_list([_item()], enabled: false));
      expect(FreeUsersState.itemFor(s), isNull);
      FreeUsersState.seen(_list([_item(bounds: false)]));
      expect(FreeUsersState.itemFor(s), isNull);
      FreeUsersState.seen(_list([_item(idx: '8')]));
      expect(FreeUsersState.itemFor(s), isNull);
      FreeUsersState.seen(_list([_item()]));
      expect(FreeUsersState.itemFor(_sub(companyKey: 'c0123456789ab')), isNull);
      expect(FreeUsersState.displayOf(_sub(companyKey: 'c0123456789ab')).sub.expiration, '2027-11-30 23:59:00');
    });
  });

  group('الشاشات', () {
    late SimServer server;
    setUpAll(simSetUpAll);
    setUp(() async {
      server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'myservices'});
      SubscribersApi.clearAllCaches();
      DeviceConfigApi.clearAllCaches();
      await DeviceProbeApi.clearAllCaches();
      PermissionsService.debugSet(isEmployee: false);
      ProviderService.debugSet(null);
      FreeUsersState.reset();
      server.reply('GET', SubscriberContactsApi.path, 200, {'success': true, 'enabled': true, 'contact': null});
    });
    tearDown(() {
      PermissionsService.debugReset();
      ProviderService.debugSet(null);
      SubscriberCardModePref.mode.value = SubscriberCardMode.card;
    });

    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
    }

    Future<void> openDetail(WidgetTester t, {Subscriber? sub}) async {
      await pumpSim(t, const SimVariant(390, dark: false), home: (_) => SubscriberDetailScreen(sub: sub ?? _sub()), settle: false);
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
    }

    Future<void> scrollTo(WidgetTester t, Finder f) async {
      await t.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
      await t.pump(const Duration(milliseconds: 300));
    }

    testWidgets('الكارت بأوضاعه الثلاثة: شارة «فري» والتاريخ تاريخ الفري (لا الشركة)', (t) async {
      FreeUsersState.seen(_list([_item()]));
      final d = FreeUsersState.displayOf(_sub());
      for (final m in SubscriberCardMode.values) {
        await pumpSim(t, const SimVariant(390, dark: false),
            home: (_) => Scaffold(
                  body: ListView(children: [
                    SubscriberCardV3(sub: d.sub, free: d.item != null, mode: m, selected: false, onTap: () {}, onLongPress: () {}),
                  ]),
                ),
            settle: false);
        await t.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('sub-free-mark')), findsOneWidget, reason: '$m');
        expect(find.textContaining('2027'), findsNothing, reason: '$m: لا تاريخ الشركة البعيد');
      }
      await close(t);
    });

    testWidgets('صفحة المشترك: «تجديد فري» بدل «تجديد الاشتراك» ⇒ نافذة بيع الفري بسعرها — لا نافذة الشركة', (t) async {
      FreeUsersState.seen(_list([_item()]));
      await openDetail(t);
      final btn = find.byKey(const ValueKey('sub-free-renew'));
      await scrollTo(t, btn);
      expect(find.descendant(of: btn, matching: find.text('تجديد فري')), findsOneWidget);
      expect(find.byType(SubscriberPrimaryAction), findsOneWidget, reason: 'لا زرّ تجديدٍ من الشركة بجانبه');
      await t.tap(btn);
      await t.pump(const Duration(milliseconds: 600));
      expect(find.text('المدّة'), findsOneWidget, reason: 'نافذة البيع');
      expect(find.text('بيع IQD 15,000'), findsOneWidget, reason: 'سعر الفري لشهر');
      expect(server.calls('GET', '/api/v2/subscribers/7/activation-data'), isEmpty);
      await close(t);
    });

    testWidgets('بانتظار البيع ⇒ «بيع فري»؛ موظّفٌ بلا «بيع اليوزرات الفري» ⇒ مقفلٌ ونقرته لا تفتح شيئاً', (t) async {
      FreeUsersState.seen(_list([_item(state: 'pending')]));
      await openDetail(t);
      final btn = find.byKey(const ValueKey('sub-free-renew'));
      await scrollTo(t, btn);
      expect(find.descendant(of: btn, matching: find.text('بيع فري')), findsOneWidget);
      await close(t);

      PermissionsService.debugSet(isEmployee: true, permissions: {'subscribers.view': true, 'subscribers.activate': true, 'free.view': true});
      FreeUsersState.seen(_list([_item()]));
      await openDetail(t);
      await scrollTo(t, btn);
      await t.tap(btn);
      await t.pump(const Duration(milliseconds: 600));
      expect(find.text('المدّة'), findsNothing);
      await close(t);
    });

    testWidgets('أيّ مدخل تجديد (showActivateSheet) ليوزر الفري ⇒ بيع الفري؛ وبلا صلاحيّته ⇒ لا نافذة ولا نداء', (t) async {
      FreeUsersState.seen(_list([_item()]));
      Future<bool?>? r;
      await pumpSim(t, const SimVariant(390, dark: false),
          home: (_) => Scaffold(
                body: Builder(
                  builder: (c) => TextButton(onPressed: () => r = showActivateSheet(c, _sub()), child: const Text('go')),
                ),
              ),
          settle: false);
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('go'));
      await t.pump(const Duration(milliseconds: 600));
      expect(find.text('المدّة'), findsOneWidget);
      expect(server.calls('GET', '/api/v2/subscribers/7/activation-data'), isEmpty);
      Navigator.of(t.element(find.text('المدّة'))).pop();
      await t.pump(const Duration(milliseconds: 600));
      expect(await r, isFalse);

      await close(t);
      PermissionsService.debugSet(isEmployee: true, permissions: {'subscribers.view': true, 'subscribers.activate': true, 'free.view': true});
      await pumpSim(t, const SimVariant(390, dark: false),
          home: (_) => Scaffold(
                body: Builder(
                  builder: (c) => TextButton(onPressed: () => r = showActivateSheet(c, _sub()), child: const Text('go')),
                ),
              ),
          settle: false);
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('go'));
      await t.pump(const Duration(milliseconds: 600));
      expect(find.text('المدّة'), findsNothing);
      expect(await r, isFalse);
      expect(server.calls('GET', '/api/v2/subscribers/7/activation-data'), isEmpty);
      await close(t);
    });

    // «وقفل التمديد» (١٦ ديسمبر — المالك: «سوّي عدّادات الفلاتر بتاريخ الفري وقفل التمديد»)
    testWidgets('صفحة المشترك: بلاطة «تمديد» ليوزر الفري مقفلةٌ بسببها ونقرتها تقوله — لا نافذة تمديد ولا نداء', (t) async {
      server.reply('GET', '/api/v2/subscribers/7/extension-options', 200, {'success': true, 'data': {'packages': [], 'manager_balance': 0}});
      FreeUsersState.seen(_list([_item()]));
      await openDetail(t);
      final tiles = t.widget<SubscriberActionTiles>(find.byType(SubscriberActionTiles)).actions;
      final ext = tiles.singleWhere((a) => a.label == 'تمديد');
      expect(ext.isLocked, isTrue);
      expect(ext.unavailable, FreeUsersState.noExtendText);
      final tile = find.text('تمديد');
      await t.tap(tile.first);
      await t.pump(const Duration(milliseconds: 600));
      expect(find.textContaining('لا يُمدَّد من الشركة'), findsWidgets, reason: 'السبب');
      expect(server.calls('GET', '/api/v2/subscribers/7/extension-options'), isEmpty);
      await close(t);

      // غير الفري (قائمةٌ بيوزرٍ آخر) ⇒ «تمديد» كما كان
      FreeUsersState.seen(_list([_item(idx: '8')]));
      await openDetail(t);
      SubAction extTile() => t.widget<SubscriberActionTiles>(find.byType(SubscriberActionTiles)).actions.singleWhere((a) => a.label == 'تمديد');
      expect(extTile().isLocked, isFalse);
      // القائمة تصل والصفحة مفتوحة (بيعٌ أو تخصيصٌ للتوّ) ⇒ البلاطة تُقفل بلا إعادة فتح
      FreeUsersState.seen(_list([_item()]));
      await t.pump(const Duration(milliseconds: 300));
      expect(extTile().unavailable, FreeUsersState.noExtendText);
      await close(t);
    });

    testWidgets('أيّ مدخل تمديد (showExtendSheet: الحاسبة وقائمتها والأمر الصوتيّ) ليوزر الفري ⇒ السبب ولا نافذة ولا نداء؛ غيره ⇒ النافذة', (t) async {
      server.reply('GET', '/api/v2/subscribers/7/extension-options', 200, {'success': true, 'data': {'packages': [], 'manager_balance': 0}});
      FreeUsersState.seen(_list([_item()]));
      Future<bool?>? r;
      final extendSheet = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_ExtendSheet');
      Future<void> pumpGo() async {
        await pumpSim(t, const SimVariant(390, dark: false),
            home: (_) => Scaffold(
                  body: Builder(
                    builder: (c) => TextButton(onPressed: () => r = showExtendSheet(c, _sub()), child: const Text('go')),
                  ),
                ),
            settle: false);
        await t.pump(const Duration(milliseconds: 300));
        await t.tap(find.text('go'));
        await t.pump(const Duration(milliseconds: 600));
      }

      await pumpGo();
      expect(await r, isFalse);
      expect(find.textContaining('لا يُمدَّد من الشركة'), findsWidgets);
      expect(extendSheet, findsNothing);
      expect(server.calls('GET', '/api/v2/subscribers/7/extension-options'), isEmpty);
      await close(t);

      FreeUsersState.reset();
      await pumpGo();
      expect(find.textContaining('لا يُمدَّد من الشركة'), findsNothing);
      expect(extendSheet, findsOneWidget, reason: 'بلا قسم الفري ⇒ نافذة التمديد كما كانت');
      await close(t);
    });
  });
}
