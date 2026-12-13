import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/screens/expenses/expenses_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «صلاحيّات المصروفات» (١١ ديسمبر ٢٠٢٦ — المالك: «نقيده بس اضافة ما يقدر يمسح ولا يعدل … ونقدر نضيفن الى ذني كميزات»): أربعٌ بدل
/// «المصروفات» الواحدة — العرض والإضافة والتعديل (ومعه الثابتة) والحذف. الممنوع مقفلٌ بمكانه (قفلٌ والنقر يقول السبب) لا مخفيّ،
/// والإضافة وحدها ⇒ «تظهر هنا المصروفات التي أضفتها أنت فقط» (own_only من الخادم). جلسةٌ محفوظةٌ قبلها (بلا الثلاث) ⇒ المعنى القديم.
class _Srv implements HttpClientAdapter {
  _Srv(this.inner);
  final HttpClientAdapter inner;
  bool ownOnly = false;
  num ownSalaries = 0; // «رواتب من مالك الخاص» (١٣ ديسمبر): salaries_own_* من الخادم
  final writes = <String>[];

  static ResponseBody _json(int status, Object body) =>
      ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final m = o.method.toUpperCase();
    if (o.path == '/api/admin/expenses' && m == 'GET') {
      return _json(200, {
        'success': true,
        'total': 35000,
        if (ownOnly) 'own_only': true,
        if (ownSalaries > 0) ...{'salaries_own_sum': ownSalaries, 'salaries_own_count': 2},
        'expenses': [
          {'id': 501, 'amount': '25000.00', 'note': 'مولّدة', 'expense_date': '2026-12-10T00:00:00.000Z', 'acting_employee_username': 'moh883'},
          {'id': 502, 'amount': '10000.00', 'note': 'قرطاسية', 'expense_date': '2026-12-09T00:00:00.000Z'},
        ],
      });
    }
    if (o.path == '/api/v2/expenses/recurring' && m == 'GET') {
      return _json(200, {
        'success': true,
        'enabled': true,
        'today': '2026-12-11',
        'data': [
          {
            'id': 1, 'name': 'إيجار المحل', 'amount': 250000, 'day': 1, 'every': 1, 'start_period': '2026-10', 'end_period': null,
            'mode': 'auto', 'note': null, 'status': 'active', 'next_due': {'period': '2027-01', 'due_date': '2027-01-01'},
            'last': null, 'runs_count': 2, 'created_by': 'admin@x',
          },
        ],
        'pending': const [],
      });
    }
    if (o.path.startsWith('/api/admin/expenses') || o.path.startsWith('/api/v2/expenses/recurring')) {
      writes.add('$m ${o.path}');
      return _json(200, {'success': true});
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

const _addOnly = {'reports.expenses': false, 'reports.expenses_add': true, 'reports.expenses_edit': false, 'reports.expenses_delete': false};
const _viewOnly = {'reports.expenses': true, 'reports.expenses_add': false, 'reports.expenses_edit': false, 'reports.expenses_delete': false};
const _all = {'reports.expenses': true, 'reports.expenses_add': true, 'reports.expenses_edit': true, 'reports.expenses_delete': true};

void main() {
  setUpAll(visualSetUpAll);

  group('PermissionsService — المفاتيح الأربع', () {
    tearDown(PermissionsService.debugReset);

    test('المدير: كلّها', () {
      PermissionsService.debugSet(isEmployee: false);
      expect((Perms.canViewExpenses, Perms.canAddExpense, Perms.canEditExpense, Perms.canDeleteExpense, Perms.canOpenExpenses),
          (true, true, true, true, true));
    });
    test('جلسةٌ محفوظةٌ قبلها (بلا الثلاث): «المصروفات» القديمة كلّها أو لا شيء', () {
      PermissionsService.debugSet(isEmployee: true, permissions: const {'reports.expenses': true});
      expect((Perms.canAddExpense, Perms.canEditExpense, Perms.canDeleteExpense), (true, true, true));
      PermissionsService.debugSet(isEmployee: true, permissions: const {'reports.expenses': false});
      expect((Perms.canAddExpense, Perms.canEditExpense, Perms.canDeleteExpense, Perms.canOpenExpenses), (false, false, false, false));
    });
    test('الصريحة كما هي: الإضافة وحدها تفتح القسم بلا عرض، والعرض وحده بلا كتابة', () {
      PermissionsService.debugSet(isEmployee: true, permissions: _addOnly);
      expect((Perms.canViewExpenses, Perms.canAddExpense, Perms.canEditExpense, Perms.canDeleteExpense, Perms.canOpenExpenses),
          (false, true, false, false, true));
      PermissionsService.debugSet(isEmployee: true, permissions: _viewOnly);
      expect((Perms.canViewExpenses, Perms.canAddExpense, Perms.canEditExpense, Perms.canDeleteExpense, Perms.canOpenExpenses),
          (true, false, false, false, true));
    });
  });

  group('الشاشة', () {
    tearDown(() {
      visualTearDown();
      PermissionsService.debugReset();
    });

    Future<_Srv> open(WidgetTester t, Map<String, bool> perms, {bool ownOnly = false, num ownSalaries = 0}) async {
      final server = _Srv(await visualSetUp(s1bSasOwner))
        ..ownOnly = ownOnly
        ..ownSalaries = ownSalaries;
      ApiClient.dio.httpClientAdapter = server;
      PermissionsService.debugSet(isEmployee: true, permissions: perms);
      await pumpVisual(t, phoneTall, home: (_) => const ExpensesScreen());
      await settle(t, seconds: 2);
      expect(t.takeException(), isNull);
      return server;
    }

    Finder fabIcon(IconData i) => find.descendant(of: find.byType(FloatingActionButton), matching: find.byIcon(i));
    Finder delIcon(int id, IconData i) => find.descendant(of: find.byKey(ValueKey('exp-del-$id')), matching: find.byIcon(i));

    testWidgets('الإضافة وحدها: «ما أضفتها أنت فقط»، الإضافة مفتوحة، والتعديل والحذف مقفلان والنقر يقول السبب بلا طلب', (t) async {
      final s = await open(t, _addOnly, ownOnly: true);
      expect(find.byKey(const ValueKey('exp-own-only')), findsOneWidget);
      expect(find.text('تظهر هنا المصروفات التي أضفتها أنت فقط'), findsOneWidget);
      expect(fabIcon(LucideIcons.plus300), findsOneWidget);
      expect(delIcon(501, LucideIcons.lock300), findsOneWidget);
      expect(delIcon(501, LucideIcons.trash2300), findsNothing);
      await t.tap(find.byKey(const ValueKey('exp-del-501')));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('لا تملك صلاحيّة «المصروفات — حذف»'), findsOneWidget);
      await t.pump(const Duration(seconds: 4));
      await t.tap(find.byKey(const ValueKey('exp-row-502')));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('لا تملك صلاحيّة «المصروفات — تعديل»'), findsOneWidget);
      await t.pump(const Duration(seconds: 4));
      expect(s.writes, isEmpty, reason: 'لا طلب كتابةٍ من زرٍّ مقفل');
    });

    testWidgets('«رواتب من مالك الخاص» (١٣ ديسمبر): سطرٌ تحت الإجمالي حين يرسله الخادم — والإجمالي كما أرسله (خارجه)', (t) async {
      await open(t, _viewOnly, ownSalaries: 1000000);
      expect(find.byKey(const ValueKey('exp-own-salaries')), findsOneWidget);
      expect(find.text('رواتب دفعتها من مالك الخاص: 1,000,000 — خارج إجمالي المصاريف'), findsOneWidget);
    });

    testWidgets('العرض وحده: «إضافة» بقفلٍ يقول السبب، والثابتة للعرض فقط', (t) async {
      final s = await open(t, _viewOnly);
      expect(find.byKey(const ValueKey('exp-own-only')), findsNothing);
      expect(find.byKey(const ValueKey('exp-own-salaries')), findsNothing, reason: 'بلا رواتب من المال الخاص ⇒ لا سطر');
      expect(fabIcon(LucideIcons.lock300), findsOneWidget);
      await t.tap(find.byType(FloatingActionButton));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('لا تملك صلاحيّة «المصروفات — إضافة»'), findsOneWidget);
      await t.pump(const Duration(seconds: 4));
      await t.tap(find.text('المصاريف الثابتة'));
      await settle(t);
      expect(find.byKey(const ValueKey('rexp-locked')), findsOneWidget);
      expect(find.text('للعرض فقط — إدارتها تحتاج صلاحيّة «المصروفات — تعديل»'), findsOneWidget);
      expect(s.writes, isEmpty);
    });

    testWidgets('الأربع: لا قفل ولا ملاحظة (كما كان)', (t) async {
      await open(t, _all);
      expect(fabIcon(LucideIcons.plus300), findsOneWidget);
      expect(delIcon(501, LucideIcons.trash2300), findsOneWidget);
      expect(find.byKey(const ValueKey('exp-own-only')), findsNothing);
      await t.tap(find.text('المصاريف الثابتة'));
      await settle(t);
      expect(find.byKey(const ValueKey('rexp-locked')), findsNothing);
    });

    testWidgets('جلسةٌ قبلها بـ«المصروفات» القديمة: كلّها مفتوحة كما كانت', (t) async {
      await open(t, const {'reports.expenses': true});
      expect(fabIcon(LucideIcons.plus300), findsOneWidget);
      expect(delIcon(502, LucideIcons.trash2300), findsOneWidget);
    });
  });
}
