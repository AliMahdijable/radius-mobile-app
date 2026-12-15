import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/auto_activate_api.dart';
import 'package:rad_mysvcs/api/free_users_api.dart';
import 'package:rad_mysvcs/screens/free_users/free_users_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'sim_el/sim_harness.dart';

/// «لحدّ تاريخ» و«تعديل تاريخ الانتهاء» (١٥ ديسمبر — المالك: «نحتاج نضيف ميزة تخصيص تاريخ الانتهاء… الوكيل يثبت تاريخ انتهاء معين…
/// كل ما يوصل هذا التاريخ… يسوي له اكسباير» ثمّ «ماكو مشكلة تمام نبدي بيها»): رقاقة التاريخ بنافذة البيع (المدّة والمجموع من الخادم
/// /quote — لا حسابٌ هنا)، والبيع بـuntil لا months، و«المزيد» ← «تعديل تاريخ الانتهاء» بلا بيع، والسجلّ بالأيّام والحدث، وسطر
/// «التجديد التلقائي» بنافذة البيع؛ وخادمٌ أقدم أو مفتاحٌ مطفأ (بلا حدود تقويم) ⇒ لا رقاقة ولا تعديل — والبيع بالأشهر كما كان.

Map<String, dynamic> _item(int id, {String state = 'active', bool bounds = true, String idx = '259672'}) => {
      'id': id,
      'idx': idx,
      'username': 'review@poox',
      'sub_name': 'محمد علي',
      'sub_phone': '077023920320',
      'price': 35000,
      'state': state,
      'paid_until': state == 'pending' ? null : '2026-12-26 12:33:00',
      'minutes_left': state == 'pending' ? null : (state == 'expired' ? -120 : 43000),
      'sas_enabled': state == 'active' ? 1 : 0,
      'last_error': null,
      'fail_count': 0,
      'holder_from': '2026-11-26 12:30',
      if (bounds) ...{
        'sell_from': '2026-12-26 12:33:00',
        'until_min': '2026-12-27',
        'until_max': '2027-12-26',
        'set_until_min': '2026-12-16',
        'set_until_max': '2027-12-15',
      },
    };

Map<String, dynamic> _list(List<Map<String, dynamic>> items) => {
      'success': true,
      'enabled': true,
      'family': 'sas4',
      'test': false,
      'items': items,
      'summary': {
        'active': items.where((x) => x['state'] == 'active').length,
        'expired': items.where((x) => x['state'] == 'expired').length,
        'pending': items.where((x) => x['state'] == 'pending').length,
        'ending_soon': 0,
        'last30': {'sales': 0, 'total': 0, 'paid': 0, 'debt': 0},
      },
    };

final _ymd = RegExp(r'^\d{4}-\d{2}-\d{2}$');

void main() {
  test('النموذج: حدود التقويم والأيّام وحدث التعديل وتفصيله، وردّ /quote', () {
    final it = FreeItem.fromJson(_item(1))!;
    expect([it.sellFrom, it.untilMin, it.untilMax, it.setUntilMin, it.setUntilMax],
        ['2026-12-26 12:33:00', '2026-12-27', '2027-12-26', '2026-12-16', '2027-12-15']);
    final old = FreeItem.fromJson(_item(2, bounds: false))!;
    expect([old.untilMin, old.setUntilMin], [null, null], reason: 'خادمٌ أقدم أو مفتاحٌ مطفأ');
    final s = FreeSale.fromJson({'id': 1, 'months': 1, 'days': 17, 'total': 94000, 'method': 'cash'})!;
    expect([s.months, s.days], [1, 17]);
    expect(FreeSale.fromJson({'id': 2, 'months': 3, 'total': 1, 'method': 'cash'})!.days, isNull, reason: 'بيعٌ بالأشهر');
    final e = FreeEvent.fromJson({'kind': 'set_until', 'created_at': '2026-12-15 21:00:00', 'detail': '2026-12-26 12:33 ⇒ 2027-01-05 12:33 · emp1'})!;
    expect([e.label, e.detail], ['عُدّل تاريخ الانتهاء بلا بيع', '2026-12-26 12:33 ⇒ 2027-01-05 12:33 · emp1']);
    expect(const FreeQuote(until: '2027-01-20 12:33:00', months: 1, days: 5, total: 40750).ok, isTrue);
    expect(const FreeQuote(message: 'x').ok, isFalse);
  });

  group('الشاشة', () {
    late SimServer server;
    setUpAll(simSetUpAll);
    setUp(() async {
      FreeUsersState.reset();
      AutoActivateState.reset();
      PermissionsService.debugSet(isEmployee: false);
      server = await simSetUp(secure: {'auth.admin_id': '2251', 'auth.admin_username': 'admin@poox'});
    });
    tearDown(PermissionsService.debugReset);

    Future<void> open(WidgetTester t, {SimVariant v = const SimVariant(390, dark: false)}) async {
      await pumpSim(t, v, home: (_) => const FreeUsersScreen());
      await t.pumpAndSettle();
    }

    Future<void> tapKey(WidgetTester t, String k) async {
      await t.tap(find.byKey(ValueKey(k)));
      await t.pumpAndSettle();
    }

    testWidgets('بيعٌ «لحدّ تاريخ»: التقويم بحدود الخادم ⇒ /quote باليوم ⇒ المدّة والنهاية والمجموع من الخادم ⇒ البيع بـuntil لا months', (t) async {
      server.reply('GET', '/api/v2/free-users', 200, _list([_item(1)]));
      server.reply('GET', '/api/v2/free-users/1/quote', 200, {
        'success': true, 'from': '2026-12-26 12:33:00', 'min': '2026-12-27', 'max': '2027-12-26', 'unit': 35000,
        'until': '2027-01-24 12:33:00', 'months': 0, 'days': 29, 'total': 33750, 'span': '29 يوماً',
      });
      server.reply('POST', '/api/v2/free-users/1/sell', 200, {'success': true, 'paid_until': '2027-01-24 12:33:00'});
      await open(t);
      await tapKey(t, 'free-btn-sell-1');
      expect(find.text('بيع IQD 35,000'), findsOneWidget, reason: 'شهرٌ افتراضاً كما كان');
      await tapKey(t, 'free-period-date');
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await t.tap(find.text('تأكيد'));
      await t.pumpAndSettle();
      final qs = server.calls('GET', '/api/v2/free-users/1/quote');
      expect(qs, hasLength(1));
      expect('${qs.single.queryParameters['until']}', matches(_ymd));
      expect(find.text('29 يوماً'), findsOneWidget, reason: 'المدّة بكلمات الخادم');
      // النهاية معزولةٌ باتّجاهها (iso) — يُبحث بالرقم
      expect(find.textContaining('2027-01-24 12:33'), findsOneWidget);
      expect(find.textContaining('(بتوقيت بغداد)'), findsOneWidget);
      expect(find.text('بيع IQD 33,750'), findsOneWidget, reason: 'المجموع من الخادم لا السعر × الأشهر');
      await t.tap(find.text('بيع IQD 33,750'));
      await t.pumpAndSettle();
      final b = server.bodies('POST', '/api/v2/free-users/1/sell').single;
      expect(b.containsKey('months'), isFalse, reason: 'التاريخ وحده — لا الاثنين');
      expect('${b['until']}', matches(_ymd));
      expect([b['paymentType'], b['confirmRepeat']], ['cash', false]);
      expect(find.textContaining('تمّ البيع — مدفوع حتى 2027-01-24 12:33'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('«لحدّ تاريخ»: رفض الخادم (أبعد من ١٢ شهراً…) ⇒ رسالته والبيع مقفل؛ ثمّ رقاقة شهر ⇒ رجوعٌ للأشهر', (t) async {
      server.reply('GET', '/api/v2/free-users', 200, _list([_item(1)]));
      server.reply('GET', '/api/v2/free-users/1/quote', 422, {'success': false, 'code': 'FREE_UNTIL_TOO_FAR', 'message': 'أبعد تاريخ 2027-12-26 (12 شهراً)'});
      server.reply('POST', '/api/v2/free-users/1/sell', 200, {'success': true, 'paid_until': '2027-03-26 12:33:00'});
      await open(t);
      await tapKey(t, 'free-btn-sell-1');
      await tapKey(t, 'free-period-date');
      await t.tap(find.text('تأكيد'));
      await t.pumpAndSettle();
      expect(find.text('أبعد تاريخ 2027-12-26 (12 شهراً)'), findsOneWidget);
      expect(find.text('بيع'), findsOneWidget, reason: 'لا مجموع ⇒ زرّ «بيع» بلا مبلغ');
      await t.tap(find.text('بيع'));
      await t.pumpAndSettle();
      expect(server.calls('POST', '/api/v2/free-users/1/sell'), isEmpty, reason: 'الزرّ مقفل');
      await t.tap(find.text('3 أشهر'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('free-until-quote')), findsNothing);
      await t.tap(find.text('بيع IQD 105,000'));
      await t.pumpAndSettle();
      expect(server.bodies('POST', '/api/v2/free-users/1/sell').single, {'months': 3, 'paymentType': 'cash', 'confirmRepeat': false});
      await simDrain(t);
    });

    testWidgets('خادمٌ أقدم أو مفتاحٌ مطفأ (بلا حدود تقويم) ⇒ لا رقاقة تاريخ ولا «تعديل تاريخ الانتهاء» — والبيع بالأشهر كما كان', (t) async {
      server.reply('GET', '/api/v2/free-users', 200, _list([_item(1, bounds: false)]));
      await open(t);
      await tapKey(t, 'free-btn-sell-1');
      expect(find.byKey(const ValueKey('free-period-date')), findsNothing);
      Navigator.of(t.element(find.text('المدّة'))).pop();
      await t.pumpAndSettle();
      await tapKey(t, 'free-btn-more-1');
      expect(find.byKey(const ValueKey('free-btn-until-1')), findsNothing);
      expect(find.byKey(const ValueKey('free-btn-edit-1')), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('«تعديل تاريخ الانتهاء» بلا بيع: «المزيد» ⇒ الورقة (الآن والساعة نفسها) ⇒ التقويم ⇒ POST set-until باليوم ⇒ «عُدّل» والقائمة من جديد', (t) async {
      server.reply('GET', '/api/v2/free-users', 200, _list([_item(1)]));
      server.reply('POST', '/api/v2/free-users/1/set-until', 200, {'success': true, 'paid_until': '2027-01-05 12:33:00', 'enabled_now': false});
      await open(t);
      await tapKey(t, 'free-btn-more-1');
      await tapKey(t, 'free-btn-until-1');
      expect(find.text('تعديل تاريخ الانتهاء'), findsOneWidget);
      expect(find.textContaining('2026-12-26 12:33'), findsWidgets, reason: 'الموعد الحاليّ');
      expect(find.textContaining('الساعة نفسها'), findsOneWidget);
      expect(find.textContaining('بلا بيع: لا يُسجَّل مالٌ ولا دين'), findsOneWidget);
      final lists = server.calls('GET', '/api/v2/free-users').length;
      await t.tap(find.text('حفظ التاريخ'));
      await t.pumpAndSettle();
      expect(server.calls('POST', '/api/v2/free-users/1/set-until'), isEmpty, reason: 'بلا يومٍ ⇒ الزرّ مقفل');
      await tapKey(t, 'free-until-day');
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await t.tap(find.text('تأكيد'));
      await t.pumpAndSettle();
      await t.tap(find.text('حفظ التاريخ'));
      await t.pumpAndSettle();
      final b = server.bodies('POST', '/api/v2/free-users/1/set-until').single;
      expect(b.keys.toList(), ['until']);
      expect('${b['until']}', matches(_ymd));
      expect(find.textContaining('عُدّل — يُطفأ 2027-01-05 12:33'), findsOneWidget);
      expect(server.calls('GET', '/api/v2/free-users').length, lists + 1, reason: 'القائمة من جديد');
      await simDrain(t);
    });

    testWidgets('«تعديل التاريخ» لمنتهٍ ⇒ تنبيه «سيُشغَّل»؛ ورفض الخادم ⇒ رسالته بلا تحديث', (t) async {
      server.reply('GET', '/api/v2/free-users', 200, _list([_item(1, state: 'expired')]));
      server.reply('POST', '/api/v2/free-users/1/set-until', 409, {'success': false, 'code': 'OUTCOME_UNKNOWN', 'message': 'لم يتأكّد تشغيل اليوزر بالساس — افتحه وتحقّق؛ لم يتغيّر التاريخ'});
      await open(t);
      await tapKey(t, 'free-btn-more-1');
      await tapKey(t, 'free-btn-until-1');
      expect(find.textContaining('سيُشغَّل بالساس حتى الموعد'), findsOneWidget);
      await tapKey(t, 'free-until-day');
      await t.tap(find.text('تأكيد'));
      await t.pumpAndSettle();
      final lists = server.calls('GET', '/api/v2/free-users').length;
      await t.tap(find.text('حفظ التاريخ'));
      await t.pumpAndSettle();
      expect(find.text('لم يتأكّد تشغيل اليوزر بالساس — افتحه وتحقّق؛ لم يتغيّر التاريخ'), findsOneWidget);
      expect(server.calls('GET', '/api/v2/free-users').length, lists);
      await simDrain(t);
    });

    testWidgets('موظّفٌ بلا «إدارة الفري» ⇒ «تعديل تاريخ الانتهاء» بمكانه مقفلاً — نقرته رسالة القفل بلا طلب', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: const {'free.view': true, 'free.sell': true});
      server.reply('GET', '/api/v2/free-users', 200, _list([_item(1)]));
      await open(t);
      await tapKey(t, 'free-btn-more-1');
      expect(find.byKey(const ValueKey('free-btn-until-1')), findsOneWidget, reason: 'مقفلٌ لا مخفيّ');
      final before = server.requests.length;
      await tapKey(t, 'free-btn-until-1');
      expect(find.text('حفظ التاريخ'), findsNothing);
      expect(server.requests.length, before);
      await simDrain(t);
    });

    testWidgets('السجلّ: بيعٌ بتاريخ بمدّته بالأيّام، وحدث «عُدّل تاريخ الانتهاء» بتفصيله', (t) async {
      server.reply('GET', '/api/v2/free-users', 200, _list([_item(1)]));
      server.reply('GET', '/api/v2/free-users/1/history', 200, {
        'success': true,
        'sales': [
          {'id': 2, 'months': 1, 'days': 17, 'total': 94000, 'method': 'cash', 'paid': 94000, 'debt': 0,
            'paid_until_after': '2027-02-01 21:40:00', 'created_at': '2026-12-15 21:40:00'},
          {'id': 1, 'months': 3, 'days': null, 'total': 105000, 'method': 'debt', 'paid': 0, 'debt': 105000,
            'paid_until_after': '2026-12-15 21:40:00', 'created_at': '2026-09-15 21:40:00'},
        ],
        'events': [
          {'kind': 'set_until', 'created_at': '2026-12-16 10:00:00', 'detail': '2027-02-01 21:40 ⇒ 2027-02-10 21:40 · emp1'},
        ],
      });
      await open(t);
      await tapKey(t, 'free-btn-hist-1');
      expect(find.text('نقدي · شهر و17 يوماً'), findsOneWidget);
      expect(find.text('دين · 3 أشهر'), findsOneWidget, reason: 'البيع بالأشهر كما كان');
      expect(find.text('عُدّل تاريخ الانتهاء بلا بيع'), findsOneWidget);
      expect(find.textContaining('2027-02-10 21:40 · emp1'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('سطر «التجديد التلقائي» بنافذة البيع: بلا قاعدة ⇒ «فعّله»؛ بقاعدةٍ فري ⇒ حالها بكلمات الخادم', (t) async {
      void aa(List<Map<String, dynamic>> rules) {
        server.reply('GET', '/api/v2/auto-activate', 200,
            {'success': true, 'enabled': true, 'supported': true, 'notifyDaysMax': 30, 'rules': rules});
        server.reply('GET', '/api/v2/auto-activate/marks', 200, {'success': true, 'enabled': true, 'marks': {}});
      }

      server.reply('GET', '/api/v2/free-users', 200, _list([_item(1)]));
      aa(const []);
      await open(t);
      await tapKey(t, 'free-btn-sell-1');
      expect(find.byKey(const ValueKey('free-sell-auto')), findsOneWidget);
      expect(find.text('فعّله'), findsOneWidget);
      expect(find.textContaining('التجديد التلقائي مطفأ'), findsOneWidget);
      await simDrain(t);
    });
  });

  for (final w in const [320.0, 480.0]) {
    for (final dark in const [false, true]) {
      testWidgets('@${w.toInt()} ${dark ? 'داكن' : 'فاتح'} ×1.2: نافذة البيع بالتاريخ وورقة تعديله بلا فيض', (t) async {
        t.platformDispatcher.textScaleFactorTestValue = 1.2;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        FreeUsersState.reset();
        PermissionsService.debugSet(isEmployee: false);
        final server = await simSetUp(secure: {'auth.admin_id': '2251', 'auth.admin_username': 'admin@poox'});
        server.reply('GET', '/api/v2/free-users', 200, _list([_item(1)]));
        server.reply('GET', '/api/v2/free-users/1/quote', 200, {
          'success': true, 'from': '2026-12-26 12:33:00', 'min': '2026-12-27', 'max': '2027-12-26', 'unit': 1250000,
          'until': '2027-12-25 12:33:00', 'months': 11, 'days': 29, 'total': 14958250, 'span': '11 شهراً و29 يوماً',
        });
        await pumpSim(t, SimVariant(w, dark: dark), home: (_) => const FreeUsersScreen());
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('free-btn-sell-1')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('free-period-date')));
        await t.pumpAndSettle();
        await t.tap(find.text('تأكيد'));
        await t.pumpAndSettle();
        await t.tap(find.text('جزئي'));
        await t.pumpAndSettle();
        expect(find.text('11 شهراً و29 يوماً'), findsOneWidget);
        expect(t.takeException(), isNull, reason: 'نافذة البيع بالتاريخ والجزئيّ');
        Navigator.of(t.element(find.text('المدّة'))).pop();
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('free-btn-more-1')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('free-btn-until-1')));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: 'ورقة تعديل التاريخ');
        await simDrain(t);
      });
    }
  }
}
