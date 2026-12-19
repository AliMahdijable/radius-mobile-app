import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/screens/settings_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/filter_chips_bar.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/sort_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_mode.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_v3.dart';
import 'package:rad_mysvcs/services/known_slow_list.dart';
import 'package:rad_mysvcs/theme/colors.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «عرض المشتركين» (١٥ ديسمبر) على الشاشات الحقيقيّة: القائمة تتبدّل فوراً (ولو من ورقة الترتيب فوقها)، و«مختصر» لوحةٌ واحدة،
/// والاختيار من الإعدادات (بجانب «حجم العرض») ومن ورقة الترتيب («شكل القائمة») ويُحفظ للجهاز.
Future<void> _settle(WidgetTester t, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 250));
  }
}

Future<void> _openList(WidgetTester t, [Scenario scenario = s1bSasOwner]) async {
  await visualSetUp(scenario);
  KnownSlowList.adminId = () async => 'supernet:12';
  KnownSlowList.now = DateTime.now;
  SubscribersApi.clearAllCaches();
  BigSubscribersApi.reset();
  final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
  await pumpVisual(t, phone, home: (_) => SubscribersScreen(filterCmd: cmd));
  await _settle(t);
}

void main() {
  setUpAll(visualSetUpAll);
  tearDown(() async {
    SubscriberCardModePref.mode.value = SubscriberCardMode.card;
    await visualTearDown();
  });

  testWidgets('القائمة تتبدّل فوراً: الكارت ⇒ مختصر (لوحةٌ واحدة) ⇒ متوسط ⇒ الكارت', (t) async {
    await _openList(t);
    expect(find.byType(SubscriberCardV3), findsWidgets);
    expect(find.byKey(const ValueKey('sub-days-pill')), findsNothing);
    expect(find.byType(DecoratedSliver), findsNothing);
    final cards = find.byType(SubscriberCardV3).evaluate().length;

    SubscriberCardModePref.mode.value = SubscriberCardMode.compact;
    await _settle(t, 4);
    expect(find.byKey(const ValueKey('sub-days-pill')), findsWidgets);
    expect(find.byType(DecoratedSliver), findsOneWidget, reason: 'المختصر لوحةٌ واحدة لا صناديق');
    expect(find.byType(SubscriberCardV3).evaluate().length, greaterThan(cards), reason: 'صفوفٌ أكثر بالشاشة نفسها');
    expect(find.byKey(const ValueKey('sub-debt-pill')), findsWidgets, reason: 'مدينو العيّنة بشارة دينهم');

    SubscriberCardModePref.mode.value = SubscriberCardMode.medium;
    await _settle(t, 4);
    expect(find.byKey(const ValueKey('sub-days-pill')), findsNothing);
    expect(find.byType(DecoratedSliver), findsNothing);
    expect(find.byType(SubscriberCardV3).evaluate().length, greaterThan(cards));

    SubscriberCardModePref.mode.value = SubscriberCardMode.card;
    await _settle(t, 4);
    expect(find.byType(SubscriberCardV3).evaluate().length, cards, reason: 'الكارت كما كان');
    expect(t.takeException(), isNull);
  });

  testWidgets('ورقة الترتيب: «شكل القائمة» — نقرةٌ تبدّل القائمة خلفها فوراً وتُحفظ', (t) async {
    await _openList(t);
    final ctx = t.element(find.byType(SubscribersScreen));
    // ignore: unawaited_futures
    showSortSheet(ctx, currentField: SortField.values.first, currentDirection: SortDirection.asc);
    await _settle(t, 6);
    expect(find.text('شكل القائمة'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('sort-card-mode-compact')));
    await _settle(t, 3);
    expect(SubscriberCardModePref.mode.value, SubscriberCardMode.compact);
    expect(await const FlutterSecureStorage().read(key: SubscriberCardModePref.storageKey), 'compact');
    expect(find.byType(DecoratedSliver), findsOneWidget, reason: 'القائمة خلف الورقة تبدّلت قبل «تطبيق»');
    await t.tap(find.byKey(const ValueKey('sort-card-mode-card')));
    await _settle(t, 3);
    expect(SubscriberCardModePref.mode.value, SubscriberCardMode.card);
    expect(await const FlutterSecureStorage().read(key: SubscriberCardModePref.storageKey), isNull);
    expect(t.takeException(), isNull);
  });

  testWidgets('الإعدادات: «عرض المشتركين» بعد «حجم العرض» — ورقةٌ كورقة «نمط التصميم»', (t) async {
    await visualSetUp(s1bSasOwner);
    final nav = GlobalKey<NavigatorState>();
    await pumpVisual(t, phone, navigatorKey: nav, home: (_) => Scaffold(backgroundColor: AppColors.bg));
    await _settle(t, 4);
    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
    await _settle(t, 8);
    final row = find.byKey(const ValueKey('settings-card-mode'));
    await t.scrollUntilVisible(row, 300, scrollable: find.byType(Scrollable).first);
    await _settle(t, 2);
    final size = find.byKey(const ValueKey('settings-display-size'));
    expect(t.getTopLeft(row).dy, greaterThan(t.getTopLeft(size).dy), reason: 'بعد «حجم العرض»');
    expect(find.descendant(of: row, matching: find.text('الكارت')), findsOneWidget);
    await t.tap(row);
    await _settle(t, 4);
    for (final m in SubscriberCardMode.values) {
      expect(find.byKey(ValueKey('card-mode-${m.name}')), findsOneWidget);
    }
    expect(find.text('الكارت (الافتراضي)'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('card-mode-medium')));
    await _settle(t, 4);
    expect(SubscriberCardModePref.mode.value, SubscriberCardMode.medium);
    expect(find.byKey(const ValueKey('card-mode-medium')), findsNothing, reason: 'الورقة تُغلق بالاختيار');
    expect(find.descendant(of: row, matching: find.text('متوسط')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  group('نقرة شارة الأيّام ⇒ «تفعيل» (المالك ١٩ ديسمبر) على القائمة الحقيقيّة', () {
    testWidgets('المالك: البلاطة تفتح شيت «تجديد الاشتراك» نفسه، بالكارت والمختصر', (t) async {
      await _openList(t);
      for (final mode in [SubscriberCardMode.card, SubscriberCardMode.compact]) {
        SubscriberCardModePref.mode.value = mode;
        await _settle(t, 4);
        final tap = find.byKey(const ValueKey('sub-days-activate'));
        expect(tap, findsWidgets, reason: mode.name);
        await t.tap(tap.first);
        await _settle(t);
        expect(find.text('تجديد الآن'), findsOneWidget, reason: 'شيت التفعيل — ${mode.name}');
        // يُغلق بلا تفعيل (لا شيء يُرسل)
        Navigator.of(t.element(find.text('تجديد الآن'))).pop();
        await _settle(t, 4);
        expect(find.text('تجديد الآن'), findsNothing);
      }
      expect(t.takeException(), isNull);
    });

    testWidgets('وضع التحديد: لا اختصار — الشارة تحدّد كبقيّة الكارت ولا تفتح شيئاً', (t) async {
      await _openList(t);
      await t.longPress(find.byType(SubscriberCardV3).first);
      await _settle(t, 4);
      expect(find.byKey(const ValueKey('sub-days-activate')), findsNothing);
      await t.tap(find.byKey(const ValueKey('sub-days-tile')).at(1));
      await _settle(t, 4);
      expect(find.text('تجديد الآن'), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('موظّفٌ بلا صلاحيّة التفعيل: الشارة كما كانت (تفتح المشترك) — لا اختصار', (t) async {
      await _openList(t, s2ElEmpSubs);
      expect(find.byType(SubscriberCardV3), findsWidgets);
      expect(find.byKey(const ValueKey('sub-days-activate')), findsNothing);
      expect(t.takeException(), isNull);
    });
  });
}
