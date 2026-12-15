import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/api/free_users_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/core/platform/desktop_layout.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/filter_chips_bar.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_mode.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_v3.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_table_row.dart';
import 'package:rad_mysvcs/services/known_slow_list.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «الفري بكل النظام» (١٥ ديسمبر — المالك: «… وتاريخ الفري بقائمة المشتركين») على شاشة المشتركين الحقيقيّة: يوزر الفري (idx 1 بعيّنة
/// الصفحة) بكارته بـ«مدفوع حتى» وشارة «فري» — بالهاتف (الكارت والمختصر) والحاسبة (الجدول، والصفّ يبقى بالمشترك الأصليّ لقائمة
/// عمليّاته)؛ والبقيّة كما كانوا.
Future<void> _settle(WidgetTester t, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 250));
  }
}

String _two(int n) => n.toString().padLeft(2, '0');
final _paid = DateTime.now().add(const Duration(days: 5));
final _paidStr = '${_paid.year}-${_two(_paid.month)}-${_two(_paid.day)} 12:33:00';

FreeList _list() => FreeList.fromJson({
      'success': true,
      'enabled': true,
      'family': 'sas4',
      'items': [
        {
          'id': 41,
          'idx': '1',
          'username': 'ali1@najaf',
          'sub_name': 'علي حسن',
          'price': 15000,
          'state': 'active',
          'paid_until': _paidStr,
          'minutes_left': 5 * 1440 - 30,
          'sas_enabled': 1,
          'fail_count': 0,
          'sell_from': _paidStr,
          'until_min': '2027-01-01',
          'until_max': '2027-12-01',
          'set_until_min': '2026-12-16',
          'set_until_max': '2027-12-15',
        },
      ],
      'summary': {'active': 1, 'expired': 0, 'pending': 0, 'ending_soon': 0},
    })!;

Future<void> _open(WidgetTester t, {bool desk = false}) async {
  await visualSetUp(s1bSasOwner);
  KnownSlowList.adminId = () async => 'supernet:12';
  KnownSlowList.now = DateTime.now;
  SubscribersApi.clearAllCaches();
  BigSubscribersApi.reset();
  FreeUsersState.seen(_list());
  final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
  if (desk) {
    await pumpVisual(t, const VisualDevice('desk', Size(1440, 1700), 1),
        home: (_) => DesktopScope(child: SubscribersScreen(filterCmd: cmd)));
  } else {
    await pumpVisual(t, phoneTall, home: (_) => SubscribersScreen(filterCmd: cmd));
  }
  await _settle(t);
}

const _mark = ValueKey('sub-free-mark');

void main() {
  setUpAll(visualSetUpAll);
  tearDown(() async {
    SubscriberCardModePref.mode.value = SubscriberCardMode.card;
    FreeUsersState.reset();
    await visualTearDown();
  });

  testWidgets('الهاتف: كارت يوزر الفري بـ«مدفوع حتى» وشارة «فري» (الكارت والمختصر) — والبقيّة كما كانوا', (t) async {
    await _open(t);
    final card = find.byKey(const ValueKey('|1'));
    expect(card, findsOneWidget);
    expect(t.widget<SubscriberCardV3>(card).sub.expiration, _paidStr, reason: 'لا تاريخ الشركة (٢٠ يوماً بالعيّنة)');
    expect(t.widget<SubscriberCardV3>(card).free, isTrue);
    expect(find.descendant(of: card, matching: find.byKey(_mark)), findsOneWidget);
    expect(find.byKey(_mark), findsOneWidget, reason: 'غيره بلا شارة');
    expect(t.widget<SubscriberCardV3>(find.byKey(const ValueKey('|2'))).free, isFalse);

    SubscriberCardModePref.mode.value = SubscriberCardMode.compact;
    await _settle(t, 4);
    expect(find.descendant(of: find.byKey(const ValueKey('|1')), matching: find.byKey(_mark)), findsOneWidget);
    expect(t.takeException(), isNull);

    // بيعٌ أو تعديلٌ يغيّر القائمة ⇒ الكارت يُعاد رسمه بلا سحب
    FreeUsersState.reset();
    await _settle(t, 2);
    expect(find.byKey(_mark), findsNothing);
    expect(t.widget<SubscriberCardV3>(find.byKey(const ValueKey('|1'))).sub.expiration, isNot(_paidStr));
  });

  testWidgets('الحاسبة: صفّ الجدول يعرض «مدفوع حتى» وشارة «فري» — وقائمة الصفّ (العمليّات) بالمشترك الأصليّ', (t) async {
    await _open(t, desk: true);
    final rows = t.widgetList<SubscriberTableRow>(find.byType(SubscriberTableRow)).toList();
    expect(rows, isNotEmpty);
    final r = rows.singleWhere((x) => x.sub.idx == '1');
    expect([r.free, r.shown?.expiration], [true, _paidStr]);
    expect(r.sub.expiration, isNot(_paidStr), reason: 'الأصل لقائمة الصفّ وعمليّاتها');
    expect(rows.where((x) => x.free), hasLength(1));
    expect(rows.where((x) => x.shown != null), hasLength(1));
    expect(find.byKey(_mark), findsOneWidget);
    // خانة «الانتهاء» تُرسم من نسخة العرض: ساعة «مدفوع حتى» (العيّنة كلّها 10:00)
    expect(find.text('12:33'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
