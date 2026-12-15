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

/// [paid]: «مدفوع حتى» ليوزر الفري (idx 1 — تاريخ شركته بالعيّنة بعد ٢٠ يوماً، متّصل؛ و5 بعد ١١ يوماً غير متّصل)؛ غيابه ⇒ بعد ٥ أيّام.
FreeList _list([DateTime? paid, List<String> idxs = const ['1']]) => FreeList.fromJson({
      'success': true,
      'enabled': true,
      'family': 'sas4',
      'items': [
        for (final idx in idxs)
        {
          'id': 40 + int.parse(idx),
          'idx': idx,
          'username': 'ali1@najaf',
          'sub_name': 'علي حسن',
          'price': 15000,
          'state': paid != null && paid.isBefore(DateTime.now()) ? 'expired' : 'active',
          'paid_until': paid == null ? _paidStr : '${paid.year}-${_two(paid.month)}-${_two(paid.day)} 12:33:00',
          'minutes_left': paid == null ? 5 * 1440 - 30 : paid.difference(DateTime.now()).inMinutes,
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

Future<void> _open(WidgetTester t, {bool desk = false, FreeList? free, ValueNotifier<SubscriberFilter?>? filter}) async {
  await visualSetUp(s1bSasOwner);
  KnownSlowList.adminId = () async => 'supernet:12';
  KnownSlowList.now = DateTime.now;
  SubscribersApi.clearAllCaches();
  BigSubscribersApi.reset();
  FreeUsersState.seen(free ?? _list());
  final cmd = filter ?? ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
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

  // «سوّي عدّادات الفلاتر بتاريخ الفري» (المالك، ١٦ ديسمبر): العدّاد والفلتر والفرز بانتهاء يوزر الفري كما تعرضه كارته
  Map<SubscriberFilter, int> counts(WidgetTester t) => t.widget<FilterChipsBar>(find.byType(FilterChipsBar).first).counts;

  testWidgets('العدّادات بتاريخ الفري: منتهٍ بالفري ⇒ «منتهي» +1 و«فعّال» −1 و«بدون نت» +1؛ قريبٌ ⇒ «قرب الانتهاء» +1', (t) async {
    // الأساس: قائمة فري بلا حدود التقويم (مفتاحٌ مطفأ) ⇒ تاريخ الشركة (٢٠ يوماً، متّصل)
    await _open(t, free: FreeList.fromJson({'success': true, 'enabled': false, 'family': 'sas4', 'items': [], 'summary': {}})!);
    final c0 = counts(t);
    expect([c0[SubscriberFilter.expired], c0[SubscriberFilter.nearExpiry]], [7, 2], reason: 'العيّنة');

    FreeUsersState.seen(_list(DateTime.now().subtract(const Duration(days: 2))));
    await _settle(t, 3);
    final c1 = counts(t);
    expect(c1[SubscriberFilter.expired], c0[SubscriberFilter.expired]! + 1);
    expect(c1[SubscriberFilter.active], c0[SubscriberFilter.active]! - 1);
    expect(c1[SubscriberFilter.online], c0[SubscriberFilter.online]! - 1, reason: 'متّصلٌ منتهٍ ⇒ «بدون نت»');
    expect(c1[SubscriberFilter.onlineNoPlan], c0[SubscriberFilter.onlineNoPlan]! + 1);
    expect(c1[SubscriberFilter.nearExpiry], c0[SubscriberFilter.nearExpiry]);
    expect(c1[SubscriberFilter.all], c0[SubscriberFilter.all]);

    FreeUsersState.seen(_list(DateTime.now().add(const Duration(days: 2))));
    await _settle(t, 3);
    final c2 = counts(t);
    expect(c2[SubscriberFilter.nearExpiry], c0[SubscriberFilter.nearExpiry]! + 1);
    expect([c2[SubscriberFilter.expired], c2[SubscriberFilter.active]], [c0[SubscriberFilter.expired], c0[SubscriberFilter.active]]);
    expect(t.takeException(), isNull);
  });

  testWidgets('الفلاتر بتاريخ الفري: «منتهي» و«بدون نت» يعرضانه منتهياً بالفري، و«فعّال» و«متصل» و«غير متصل» لا — وبلا القسم كما كان', (t) async {
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.expired);
    // 1 متّصل و5 غير متّصل — كلاهما منتهٍ بالفري (بتاريخ شركتيهما فعّالان)
    await _open(t, free: _list(DateTime.now().subtract(const Duration(days: 2)), const ['1', '5']), filter: cmd);
    Future<List<bool>> shown(SubscriberFilter f) async {
      cmd.value = f;
      await _settle(t, 3);
      return [find.byKey(const ValueKey('|1')).evaluate().isNotEmpty, find.byKey(const ValueKey('|5')).evaluate().isNotEmpty];
    }

    expect(await shown(SubscriberFilter.expired), [true, true], reason: 'منتهيان بالفري');
    expect(t.widget<SubscriberCardV3>(find.byKey(const ValueKey('|1'))).free, isTrue);
    expect(await shown(SubscriberFilter.onlineNoPlan), [true, false], reason: 'متّصلٌ منتهٍ ⇒ «بدون نت»');
    expect(await shown(SubscriberFilter.active), [false, false]);
    expect(await shown(SubscriberFilter.online), [false, false]);
    expect(await shown(SubscriberFilter.offline), [false, false], reason: 'غير المتّصل المنتهي ليس «غير متصل»');
    FreeUsersState.seen(_list(DateTime.now().add(const Duration(days: 2)), const ['1', '5']));
    expect(await shown(SubscriberFilter.nearExpiry), [true, true], reason: 'قريبان بالفري');
    FreeUsersState.reset();
    expect(await shown(SubscriberFilter.nearExpiry), [false, false], reason: 'بتاريخ الشركة (٢٠ و١١ يوماً) لا');
    expect(await shown(SubscriberFilter.expired), [false, false]);
    expect(await shown(SubscriberFilter.offline), [false, true]);
    expect(t.takeException(), isNull);
  });

  testWidgets('الفرز بالأيّام الباقية بتاريخ الفري (الحاسبة): بعد ٢ يوم ⇒ بين ٧ أيّام ويومين، لا بمكان العشرين — والصفّ بالأصل', (t) async {
    await _open(t, desk: true, free: _list(DateTime.now().add(const Duration(days: 2))));
    final order = [for (final r in t.widgetList<SubscriberTableRow>(find.byType(SubscriberTableRow))) r.sub.idx];
    // تنازليّ: ٦٨ · ٤٠ · ٢٥ · ١٥ · ١١ · ٩ · ٧ · (الفري: بعد يومين 12:33) · ٢ (بعد يومين 10:00) · ١ …
    expect(order.indexOf('1'), greaterThan(order.indexOf('9')), reason: '$order');
    expect(order.indexOf('1'), lessThan(order.indexOf('2')), reason: '$order');
    expect(t.widgetList<SubscriberTableRow>(find.byType(SubscriberTableRow)).singleWhere((r) => r.sub.idx == '1').sub.expiration,
        isNot(startsWith('${DateTime.now().add(const Duration(days: 2)).year}-${_two(DateTime.now().add(const Duration(days: 2)).month)}-${_two(DateTime.now().add(const Duration(days: 2)).day)} 12:33')),
        reason: 'الصفّ بالمشترك الأصليّ');
    FreeUsersState.reset();
    await _settle(t, 3);
    final o0 = [for (final r in t.widgetList<SubscriberTableRow>(find.byType(SubscriberTableRow))) r.sub.idx];
    expect(o0.indexOf('1'), lessThan(o0.indexOf('11')), reason: 'بتاريخ الشركة (٢٠) قبل الخمسة عشر: $o0');
    expect(t.takeException(), isNull);
  });
}
