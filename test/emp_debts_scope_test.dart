import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/employees_api.dart';
import 'package:rad_mysvcs/screens/employees/sheets/employee_editor_sheet.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';
import 'support/app_fonts.dart';

/// «ديون منو يشوف» (١٦ ديسمبر ٢٠٢٦ — الخادم server/debtsScope.js، المالك: «يشوف فقط ديون الموظف، او يشوف ديون موظفين معينين، او
/// يشوف الديون كلها ويا المدير» ثمّ «تمام»): المحرّر يعرض تحت «يرى كلّ الديون» حين يُطفأ اختيار من يرى ديونهم معه، ويرسل
/// `debts_scope_ids` (خارج الصلاحيّات — بوليان وحدها)، والنموذج يقرؤها. الخادم يحسب الحصّة بنفسه فلا شيء غيره بالتطبيق.

PermissionsCatalog _catalog({bool withDebtsAll = true}) => PermissionsCatalog.fromJson({
      'permissions': {
        'subscribers.view': {'category': 'subscribers', 'label': 'عرض المشتركين', 'default': true},
        'see.debts': {'category': 'see', 'label': 'يرى ديون المشتركين', 'default': true},
        if (withDebtsAll) 'see.debts_all': {'category': 'see', 'label': 'يرى كلّ الديون', 'default': false},
        'see.phones': {'category': 'see', 'label': 'يرى هاتف المشترك', 'default': true},
      },
      'categories': {'subscribers': {'label': 'المشتركون'}, 'see': {'label': 'ما يراه الموظّف'}},
      'defaults': {'subscribers.view': true, 'see.debts': true, if (withDebtsAll) 'see.debts_all': false, 'see.phones': true},
      'presets': {},
    });

Employee _emp({bool all = false, List<int> ids = const [], bool seeDebts = true}) => Employee.fromJson({
      'id': 7,
      'username': 'ahmed',
      'full_name': 'أحمد',
      'is_active': true,
      'permissions': {'subscribers.view': true, 'see.debts': seeDebts, 'see.debts_all': all, 'see.phones': true},
      'debts_scope_ids': ids,
    })!;

const _staff = [
  (id: 7, label: 'أحمد'),
  (id: 8, label: 'سالم'),
  (id: 9, label: 'محمد عبد الحسين جاسم الموسوي — موظّف المبيعات في فرع الكرادة الشرقيّة'),
];

void _noClipped(WidgetTester t) {
  for (final e in find.byType(RichText).evaluate()) {
    final p = e.renderObject! as RenderParagraph;
    expect(p.didExceedMaxLines, isFalse, reason: p.text.toPlainText());
  }
}

void main() {
  setUpAll(() async {
    await loadAppFonts();
    await simSetUpAll();
  });
  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
    debugPermGroupsStartOpen = true;
  });

  test('النموذج: debts_scope_ids أرقاماً (والتالف يسقط)، وغيابها []، والصلاحيّات بوليان كما هي', () {
    final e = Employee.fromJson({
      'id': 5, 'username': 'x', 'permissions': {'see.debts_all': false},
      'debts_scope_ids': [8, '9', 'x', 0, -3, null],
    })!;
    expect(e.debtsScopeIds, [8, 9]);
    expect(e.permissions['see.debts_all'], isFalse);
    expect(Employee.fromJson({'id': 5, 'username': 'x', 'permissions': {}})!.debtsScopeIds, isEmpty);
  });

  late SimServer server;
  Future<void> openEditor(WidgetTester t, {Employee? employee, PermissionsCatalog? catalog, double w = 390}) async {
    server = await simSetUp(secure: {'auth.admin_id': '2251', 'auth.admin_username': 'mgr'});
    server.reply('GET', '/api/v2/managers', 200, {'success': true, 'data': []});
    server.reply('PUT', '/api/v2/employees/7', 200, {'success': true});
    server.reply('POST', '/api/v2/employees', 200, {'success': true, 'data': {'id': 10, 'username': 'new1', 'permissions': {}}});
    ProviderService.debugSet(null);
    PermissionsService.debugSet(isEmployee: false);
    debugPermGroupsStartOpen = true;
    await pumpSim(t, SimVariant(w, dark: false),
        home: (_) => simLauncher((ctx) => showEmployeeEditorSheet(ctx, catalog: catalog ?? _catalog(), employee: employee, staff: _staff)));
    await simOpen(t);
    await t.tap(find.textContaining('الصلاحيات ('));
    await t.pumpAndSettle();
  }

  Future<void> scrollTo(WidgetTester t, Finder f) async {
    await t.dragUntilVisible(f, find.byKey(const ValueKey('emp-perms-list')), const Offset(0, -150));
    await t.pumpAndSettle();
  }

  testWidgets('«يرى كلّ الديون» مطفأ ⇒ الاختيار تحته بموظّفي الصفحة (بلا صاحبها)، والمختار محدَّد، والتبديل يرسل القائمة', (t) async {
    await openEditor(t, employee: _emp(ids: [8]));
    await scrollTo(t, find.byKey(const ValueKey('emp-debts-scope-picker')));
    expect(find.text('يرى معه ديون هؤلاء الموظّفين'), findsOneWidget);
    expect(find.byKey(const ValueKey('emp-debts-scope-7')), findsNothing, reason: 'لا يُختار نفسه');
    expect(find.byKey(const ValueKey('emp-debts-scope-8')), findsOneWidget);
    // سالم محدَّد (علامة) ⇒ إلغاؤه، واختيار الثالث
    expect(find.descendant(of: find.byKey(const ValueKey('emp-debts-scope-8')), matching: find.byType(Icon)), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('emp-debts-scope-8')));
    await t.tap(find.byKey(const ValueKey('emp-debts-scope-9')));
    await t.pumpAndSettle();
    await t.tap(find.text('حفظ').last);
    await t.pumpAndSettle();
    final put = server.calls('PUT', '/api/v2/employees/7');
    expect(put, hasLength(1));
    final body = put.single.data as Map;
    expect(body['debts_scope_ids'], [9]);
    expect((body['permissions'] as Map).values.every((v) => v is bool), isTrue, reason: 'القائمة خارج الصلاحيّات');
    await simDrain(t);
  });

  testWidgets('التعديل بلا تغيير المختارين ⇒ لا يُرسل الحقل (لا يمسّ المحفوظ)', (t) async {
    await openEditor(t, employee: _emp(ids: [8]));
    await t.tap(find.text('حفظ').last);
    await t.pumpAndSettle();
    final body = server.calls('PUT', '/api/v2/employees/7').single.data as Map;
    expect(body.containsKey('debts_scope_ids'), isFalse);
    await simDrain(t);
  });

  testWidgets('«يرى كلّ الديون» قائم ⇒ لا اختيار؛ وإطفاؤه يُظهره', (t) async {
    await openEditor(t, employee: _emp(all: true));
    expect(find.byKey(const ValueKey('emp-debts-scope-picker')), findsNothing);
    await scrollTo(t, find.text('يرى كلّ الديون'));
    final sw = find.descendant(of: find.ancestor(of: find.text('يرى كلّ الديون'), matching: find.byType(Row)).first, matching: find.byType(Switch));
    await t.tap(sw.first);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('emp-debts-scope-picker')), findsOneWidget);
    await simDrain(t);
  });

  testWidgets('«يرى ديون المشتركين» مطفأ ⇒ لا اختيار (لا ديون أصلاً)', (t) async {
    await openEditor(t, employee: _emp(seeDebts: false));
    expect(find.byKey(const ValueKey('emp-debts-scope-picker')), findsNothing);
    await simDrain(t);
  });

  testWidgets('خادمٌ بلا المفتاح (الميزة مطفأة) ⇒ لا اختيار ولا حقل بالحفظ', (t) async {
    await openEditor(t, employee: _emp(), catalog: _catalog(withDebtsAll: false));
    expect(find.byKey(const ValueKey('emp-debts-scope-picker')), findsNothing);
    await t.tap(find.text('حفظ').last);
    await t.pumpAndSettle();
    final body = server.calls('PUT', '/api/v2/employees/7').single.data as Map;
    expect(body.containsKey('debts_scope_ids'), isFalse);
    await simDrain(t);
  });

  for (final w in [320.0, 360.0, 480.0]) {
    testWidgets('عرض $w: الاسم الطويل يلتفّ ولا يُقصّ ولا يفيض', (t) async {
      await openEditor(t, employee: _emp(ids: [9]), w: w);
      await scrollTo(t, find.byKey(const ValueKey('emp-debts-scope-9')));
      expect(t.takeException(), isNull);
      _noClipped(t);
      final chip = t.getRect(find.byKey(const ValueKey('emp-debts-scope-9')));
      final box = t.getRect(find.byKey(const ValueKey('emp-debts-scope-picker')));
      expect(chip.width <= box.width, isTrue);
      await simDrain(t);
    });
  }
}
