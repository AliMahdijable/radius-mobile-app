import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/expenses_api.dart';
import 'package:rad_mysvcs/screens/expenses/expenses_screen.dart';
import 'package:rad_mysvcs/screens/expenses/widgets/expense_source_fields.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «من أين دُفع المبلغ؟» (١٩ ديسمبر ٢٠٢٦ — المالك: «للصروف العادي ميخير المدير او الموظف … منين انسحب المصروف مثل المصاريف
/// الثابتة»، ثمّ «الاثنين معاً»): الصرفيّة من الصندوق أو من النقد الذي بيد موظف أو من مالي الخاص — والخادم يحكم.
class _Srv implements HttpClientAdapter {
  _Srv(this.inner);
  final HttpClientAdapter inner;
  bool withOptions = true;
  bool switchOff = false;
  final posts = <Map<String, dynamic>>[];
  final puts = <Map<String, dynamic>>[];

  static ResponseBody _json(int status, Object body) =>
      ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

  static Map<String, dynamic> _body(RequestOptions o) =>
      o.data is Map ? Map<String, dynamic>.from(o.data as Map) : (o.data is String ? jsonDecode(o.data as String) as Map<String, dynamic> : {});

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final m = o.method.toUpperCase();
    if (o.path == '/api/admin/expenses' && m == 'GET') {
      return _json(200, {
        'success': true,
        'total': 35000,
        if (withOptions) ...{
          'source_options': switchOff ? {'hand': false, 'own': false, 'reason': 'off'} : {'hand': true, 'own': true},
          'expenses_own_sum': 30000,
          'expenses_own_count': 1,
        },
        'expenses': [
          {'id': 501, 'amount': '25000.00', 'note': 'مولّدة', 'expense_date': '2026-12-10T00:00:00.000Z', 'paid_from': 'hand',
            'paid_from_employee_id': 7, 'paid_from_employee_name': 'علي'},
          {'id': 502, 'amount': '10000.00', 'note': 'قرطاسية', 'expense_date': '2026-12-09T00:00:00.000Z', 'paid_from': 'box'},
          if (withOptions)
            {'id': 503, 'amount': '30000.00', 'note': 'إيجار', 'expense_date': '2026-12-08T00:00:00.000Z', 'paid_from': 'own'},
        ],
      });
    }
    if (o.path == '/api/v2/employees' && m == 'GET') {
      return _json(200, {
        'success': true,
        'data': [
          {'id': 7, 'username': 'e7', 'full_name': 'علي', 'is_active': 1},
          {'id': 8, 'username': 'e8', 'full_name': 'حسن', 'is_active': 1},
        ],
      });
    }
    if (o.path == '/api/v2/expenses/recurring' && m == 'GET') {
      return _json(200, {'success': true, 'enabled': true, 'today': '2026-12-19', 'data': const [], 'pending': const []});
    }
    if (o.path == '/api/admin/expenses' && m == 'POST') {
      posts.add(_body(o));
      return _json(200, {'success': true, 'id': 900});
    }
    if (o.path.startsWith('/api/admin/expenses/') && m == 'PUT') {
      puts.add(_body(o));
      return _json(200, {'success': true});
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

const _all = {'reports.expenses': true, 'reports.expenses_add': true, 'reports.expenses_edit': true, 'reports.expenses_delete': true};

void main() {
  setUpAll(visualSetUpAll);

  group('النموذج', () {
    test('الصفّ: المصدر وموظّف النقد، وغير المعروف صندوق', () {
      final h = ExpenseRow.fromJson({'id': 1, 'amount': 5, 'expense_date': '2026-12-19', 'paid_from': 'hand', 'paid_from_employee_id': '7',
        'paid_from_employee_name': 'علي'})!;
      expect((h.paidFrom, h.paidFromEmployeeId, h.paidFromEmployeeName), (ExpenseSource.hand, 7, 'علي'));
      expect(ExpenseRow.fromJson({'id': 2, 'amount': 5, 'expense_date': '2026-12-19'})!.paidFrom, ExpenseSource.box, reason: 'خادمٌ أقدم');
      expect(ExpenseRow.fromJson({'id': 3, 'amount': 5, 'expense_date': '2026-12-19', 'paid_from': 'bank'})!.paidFrom, ExpenseSource.box);
      expect(expenseSourceBadge(h), 'من نقد علي');
      expect(expenseSourceBadge(ExpenseRow.fromJson({'id': 4, 'amount': 5, 'expense_date': 'x', 'paid_from': 'own'})!), 'من مالي الخاص');
      expect(expenseSourceBadge(ExpenseRow.fromJson({'id': 5, 'amount': 5, 'expense_date': 'x'})!), isNull);
    });
  });

  group('الشاشة والشيت', () {
    tearDown(() {
      visualTearDown();
      PermissionsService.debugReset();
    });

    Future<_Srv> open(WidgetTester t, {required bool employee, bool withOptions = true, bool switchOff = false}) async {
      final server = _Srv(await visualSetUp(s1bSasOwner))
        ..withOptions = withOptions
        ..switchOff = switchOff;
      ApiClient.dio.httpClientAdapter = server;
      PermissionsService.debugSet(isEmployee: employee, permissions: _all);
      await pumpVisual(t, phoneTall, home: (_) => const ExpensesScreen());
      await settle(t, seconds: 2);
      expect(t.takeException(), isNull);
      return server;
    }

    Future<void> openAdd(WidgetTester t, {String amount = '25000'}) async {
      await t.tap(find.byType(FloatingActionButton));
      await settle(t);
      await t.enterText(find.widgetWithText(TextField, 'مثلاً 25,000'), amount);
      await t.pump();
    }

    Future<void> submit(WidgetTester t) async {
      final btn = find.textContaining('تسجيل');
      await t.ensureVisible(btn.last);
      await t.tap(btn.last);
      await settle(t);
    }

    testWidgets('المدير: سطر «مصاريف من مالك الخاص» وشارتا المصدر على الصفوف', (t) async {
      await open(t, employee: false);
      expect(find.byKey(const ValueKey('exp-own-expenses')), findsOneWidget);
      expect(find.text('مصاريف دفعتها من مالك الخاص: 30,000 — خارج إجمالي المصاريف'), findsOneWidget);
      expect(find.byKey(const ValueKey('exp-src-tag-501')), findsOneWidget);
      expect(find.text('من نقد علي'), findsOneWidget);
      expect(find.byKey(const ValueKey('exp-src-tag-503')), findsOneWidget);
      expect(find.byKey(const ValueKey('exp-src-tag-502')), findsNothing, reason: 'الصندوق بلا شارة كما كانت كلّ الصرفيّات');
    });

    testWidgets('المدير: «من مالي الخاص» يُرسل paid_from=own', (t) async {
      final s = await open(t, employee: false);
      await openAdd(t);
      expect(find.byKey(const ValueKey('exp-src-own')), findsOneWidget);
      expect(find.byKey(const ValueKey('exp-src-hand')), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('exp-src-own')));
      await t.tap(find.byKey(const ValueKey('exp-src-own')));
      await t.pump();
      expect(find.text('لا تدخل الصندوق ولا المصاريف ولا الصافي — تظهر بسطرٍ للعلم.'), findsOneWidget);
      await submit(t);
      expect(s.posts, hasLength(1));
      expect(s.posts.single['paid_from'], 'own');
      expect(s.posts.single.containsKey('paid_from_employee_id'), isFalse);
      expect(s.posts.single['amount'], 25000);
    });

    testWidgets('المدير: «من النقد الذي بيد موظف» يطلب الموظف قبل الإرسال ثمّ يُرسله', (t) async {
      final s = await open(t, employee: false);
      await openAdd(t);
      await t.ensureVisible(find.byKey(const ValueKey('exp-src-hand')));
      await t.tap(find.byKey(const ValueKey('exp-src-hand')));
      await settle(t);
      expect(find.byKey(const ValueKey('exp-src-employee')), findsOneWidget);
      // الإشعار يعيش ٣ ثوانٍ — يُقرأ بعد النقر مباشرةً (settle تنتظر ٥)
      final btn = find.textContaining('تسجيل');
      await t.ensureVisible(btn.last);
      await t.tap(btn.last);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('اختر الموظف الذي دفعها من النقد الذي بيده'), findsOneWidget);
      expect(s.posts, isEmpty, reason: 'بلا موظفٍ مختار لا إرسال');
      await t.pump(const Duration(seconds: 4));
      await t.ensureVisible(find.byKey(const ValueKey('exp-src-employee')));
      await t.tap(find.byKey(const ValueKey('exp-src-employee')));
      await settle(t);
      await t.tap(find.text('حسن').last);
      await settle(t);
      await submit(t);
      expect(s.posts, hasLength(1));
      expect((s.posts.single['paid_from'], s.posts.single['paid_from_employee_id']), ('hand', 8));
    });

    testWidgets('الموظّف: «من النقد الذي بيدي» بلا قائمة، ولا «من مالي الخاص»', (t) async {
      final s = await open(t, employee: true);
      await openAdd(t, amount: '7000');
      expect(find.byKey(const ValueKey('exp-src-own')), findsNothing);
      expect(find.text('من النقد الذي بيدي'), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('exp-src-hand')));
      await t.tap(find.byKey(const ValueKey('exp-src-hand')));
      await settle(t);
      expect(find.byKey(const ValueKey('exp-src-employee')), findsNothing);
      await submit(t);
      expect(s.posts, hasLength(1));
      expect(s.posts.single['paid_from'], 'hand');
      expect(s.posts.single.containsKey('paid_from_employee_id'), isFalse, reason: 'الخادم يجعله هو');
    });

    testWidgets('الصندوق (الافتراضيّ) لا يُرسل paid_from — كما كان حرفاً', (t) async {
      final s = await open(t, employee: false);
      await openAdd(t);
      await submit(t);
      expect(s.posts, hasLength(1));
      expect(s.posts.single.containsKey('paid_from'), isFalse);
    });

    testWidgets('خادمٌ أقدم (بلا source_options): لا حقل مصدر، ولا paid_from', (t) async {
      final s = await open(t, employee: false, withOptions: false);
      await openAdd(t);
      expect(find.byKey(const ValueKey('exp-source')), findsNothing);
      await submit(t);
      expect(s.posts.single.containsKey('paid_from'), isFalse);
    });

    testWidgets('المفتاح مطفأ (source_options بلا خيار): لا حقل بخيارٍ واحد، ولا paid_from', (t) async {
      final s = await open(t, employee: false, switchOff: true);
      await openAdd(t);
      expect(find.byKey(const ValueKey('exp-source')), findsNothing);
      await submit(t);
      expect(s.posts.single.containsKey('paid_from'), isFalse);
    });

    testWidgets('الموظّف لا يفتح تعديل صرفيّةٍ «من مال المدير الخاص» — السبب بلا طلب', (t) async {
      final s = await open(t, employee: true);
      await t.ensureVisible(find.byKey(const ValueKey('exp-row-503')));
      await t.tap(find.byKey(const ValueKey('exp-row-503')));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('هذه صرفيّةٌ من مال المدير الخاص — يعدّلها المدير وحده'), findsOneWidget);
      await t.pump(const Duration(seconds: 4));
      expect(s.puts, isEmpty);
    });

    testWidgets('تعديل صرفيّة «من نقد علي» يُبقي مصدرها وموظّفها', (t) async {
      final s = await open(t, employee: false);
      await t.ensureVisible(find.byKey(const ValueKey('exp-row-501')));
      await t.tap(find.byKey(const ValueKey('exp-row-501')));
      await settle(t);
      expect(find.byKey(const ValueKey('exp-src-hand')), findsOneWidget);
      final save = find.text('حفظ التعديل');
      await t.ensureVisible(save);
      await t.tap(save);
      await settle(t);
      expect(s.puts, hasLength(1));
      expect((s.puts.single['paid_from'], s.puts.single['paid_from_employee_id']), ('hand', 7));
    });
  });
}
