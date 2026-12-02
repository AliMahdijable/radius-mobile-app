import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/employees_api.dart';
import 'package:rad_mysvcs/screens/employees/sheets/employee_editor_sheet.dart';
import 'package:rad_mysvcs/services/active_company.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_harness.dart';

/// «تابع لأكثر من مدير فرعي» بمحرّر الموظّف (٢ ديسمبر — المالك: «اكو امكانيه اخلي يرى اكثر من مدير فرعي؟» ثمّ «التطبيق من تكمل الويب
/// وتنشر نكمله»). المدير الأوّل من القائمة المنسدلة كما كان، و«مدراء آخرون» شرائح تحتها. ما يُحرس هنا (أجسام طلبات الحفظ، كالموقع):
///   • بلا لمس ⇒ لا قيد يُرسَل.  • إزالة مديرٍ من قائمةٍ كانت أكثر من واحد ⇒ القائمة الباقية (ولو واحداً).
///   • إضافة مديرٍ لمقيَّدٍ بواحد ⇒ القائمة كلّها (الأوّل به يدخل).  • «بلا قيد» ⇒ قائمةٌ فارغة (يُمسح الكلّ).
///   • مديرٌ من «الآخرين» صار الأوّل ⇒ يخرج من «الآخرين».
const _screen = 'sas_multi_scope';
const _list = '/api/v2/managers';
const _none = 'بلا قيد — يشاهد كل بياناتك';
const _seven = 'sub.seven';

final _catalog = PermissionsCatalog.fromJson({
  'permissions': {
    'subscribers.view': {'label': 'عرض المشتركين', 'category': 'subscribers'},
  },
  'categories': {
    'subscribers': {'label': 'المشتركون'},
  },
  'defaults': {'subscribers.view': true},
  'presets': <String, Object>{},
});

final _managers = {
  'success': true,
  'data': [
    {'id': 5, 'username': 'sub.five', 'firstname': 'علي', 'lastname': 'حسن'},
    {'id': 7, 'username': 'sub.seven', 'firstname': '', 'lastname': ''},
    {'id': 9, 'username': 'sub.nine', 'firstname': '', 'lastname': ''},
  ],
};

Employee _emp({String? scope, List<String>? scopes}) => Employee.fromJson({
      'id': 42,
      'username': 'emp.multi',
      'full_name': 'موظف بمديرين',
      'is_active': 1,
      'permissions': {'subscribers.view': true},
      if (scope != null) 'scope_admin_id': scope,
      if (scope != null) 'scope_admin_username': 'sub.five',
      if (scopes != null) 'scope_admin_ids': scopes,
      if (scopes != null) 'scope_admin_usernames': {'super-xwifi:5': 'sub.five', 'super-xwifi:7': 'sub.seven'},
    })!;

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp();
    ProviderService.debugSet('sas4');
    await ActiveCompany.saveFromLogin(
      sasUrl: '',
      adminId: 'super-xwifi:1',
      loginUsername: 'owner.x',
      adminUsername: 'owner.x',
      isEmployee: false,
      label: 'شبكة النور',
      sasCode: 'super-xwifi',
    );
    server.reply('GET', _list, 200, _managers);
    server.reply('PUT', '/api/v2/employees/42', 200, {
      'success': true,
      'data': {'id': 42, 'username': 'emp.multi', 'is_active': 1, 'permissions': {'subscribers.view': true}},
    });
  });

  tearDown(ActiveCompany.clear);

  Future<void> tolerate(Future<void> Function() body) async {
    final prev = FlutterError.onError;
    FlutterError.onError = (d) {
      if (d.exceptionAsString().contains('ListTile background color or ink splashes may be invisible')) return;
      prev?.call(d);
    };
    try {
      await body();
    } finally {
      FlutterError.onError = prev;
    }
  }

  Future<void> open(WidgetTester t, SimVariant v, Employee employee) async {
    await pumpSim(t, v, home: (_) => simLauncher((c) => showEmployeeEditorSheet(c, catalog: _catalog, employee: employee)));
    await simOpen(t);
  }

  Finder dropdown() => find.byWidgetPredicate((w) => w is DropdownButton<String?>);

  Future<void> choose(WidgetTester t, String label) async {
    await t.ensureVisible(dropdown());
    await t.pumpAndSettle();
    await t.tap(dropdown());
    await t.pumpAndSettle();
    await t.tap(find.text(label).last);
    await t.pumpAndSettle();
  }

  Future<Map<String, dynamic>> save(WidgetTester t) async {
    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    return server.bodies('PUT', '/api/v2/employees/42').single;
  }

  simCase(_screen, 'multi_untouched', (t, v) => tolerate(() async {
        await open(t, v, _emp(scope: 'super-xwifi:5', scopes: ['super-xwifi:5', 'super-xwifi:7']));
        expect(find.byKey(const ValueKey('scope-extra-super-xwifi:7')), findsOneWidget, reason: 'المدير الثاني شريحةٌ تحت الأوّل');
        expect(find.textContaining('تابع لـ2 مدراء', findRichText: true), findsOneWidget);
        final body = await save(t);
        expect(body.containsKey('scope_admin_id'), isFalse);
        expect(body.containsKey('scope_admin_ids'), isFalse, reason: 'بلا لمس لا قيد يُرسَل');
        await simDrain(t);
      }));

  simCase(_screen, 'multi_remove_extra', (t, v) => tolerate(() async {
        await open(t, v, _emp(scope: 'super-xwifi:5', scopes: ['super-xwifi:5', 'super-xwifi:7']));
        final chip = find.byKey(const ValueKey('scope-extra-super-xwifi:7'));
        await t.ensureVisible(chip);
        await t.pumpAndSettle();
        await t.tap(find.descendant(of: chip, matching: find.byTooltip('إزالة')));
        await t.pumpAndSettle();
        expect(chip, findsNothing);
        final body = await save(t);
        expect(body['scope_admin_ids'], ['super-xwifi:5'], reason: 'قائمةٌ كانت أكثر من واحد ⇒ الباقية قائمةً (ولو واحداً)');
        expect(body.containsKey('scope_admin_id'), isFalse);
        await simDrain(t);
      }));

  simCase(_screen, 'single_add_extra', (t, v) => tolerate(() async {
        await open(t, v, _emp(scope: 'super-xwifi:5'));
        final add = find.byKey(const ValueKey('scope-extra-add'));
        await t.ensureVisible(add);
        await t.pumpAndSettle();
        await t.tap(add);
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('scope-pick-5')), findsNothing, reason: 'الأوّل لا يُعرض بين «الآخرين»');
        await t.tap(find.byKey(const ValueKey('scope-pick-7')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('scope-pick-done')));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('scope-extra-7')), findsOneWidget);
        final body = await save(t);
        expect(body['scope_admin_ids'], ['super-xwifi:5', '7'], reason: 'القائمة كلّها والأوّل به يدخل');
        expect(body.containsKey('scope_admin_id'), isFalse);
        await simDrain(t);
      }));

  simCase(_screen, 'multi_clear', (t, v) => tolerate(() async {
        await open(t, v, _emp(scope: 'super-xwifi:5', scopes: ['super-xwifi:5', 'super-xwifi:7']));
        await choose(t, _none);
        expect(find.byKey(const ValueKey('scope-extras')), findsNothing, reason: '«بلا قيد» لا مدراء آخرون');
        final body = await save(t);
        expect(body['scope_admin_ids'], <String>[], reason: '«بلا قيد» ⇒ القائمة فارغة (يُمسح الكلّ)');
        await simDrain(t);
      }));

  simCase(_screen, 'multi_primary_from_extras', (t, v) => tolerate(() async {
        await open(t, v, _emp(scope: 'super-xwifi:5', scopes: ['super-xwifi:5', 'super-xwifi:7']));
        await choose(t, _seven);
        expect(find.byKey(const ValueKey('scope-extra-super-xwifi:7')), findsNothing, reason: 'صار الأوّل فخرج من «الآخرين»');
        final body = await save(t);
        expect(body['scope_admin_ids'], ['7']);
        await simDrain(t);
      }));
}
