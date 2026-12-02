import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/auth_api.dart';
import 'package:rad_mysvcs/api/employees_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/employees/employee_scopes_all_screen.dart';
import 'package:rad_mysvcs/screens/employees/sheets/employee_editor_sheet.dart';
import 'package:rad_mysvcs/screens/employees/sheets/employee_scopes_sheet.dart';
import 'package:rad_mysvcs/screens/top_actions.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'sim_el/sim_harness.dart';

/// ٢ ديسمبر — «تابع لأكثر من مدير فرعي» بالتطبيق (المالك: «اكو امكانيه اخلي يرى اكثر من مدير فرعي؟» ثمّ «الي تشوف اصح سوي وابدي بي…
/// والتطبيق من تكمل الويب وتنشر نكمله»؛ الخادم 0cf3e8a والموقع 8c188d2): قراءة القائمة من الخادم، وقواعد الحفظ كالموقع حرفاً،
/// و«مدرائي» (switch_scope بتوكن الموظّف)، و«كل مدرائي» (القراءة بترويسة x-emp-scope لكلّ مدير، والفتح على مديرٍ آخر يبدّل إليه أوّلاً).
const _scopes = [
  {'id': 'super-xwifi:5', 'username': 'sub.five', 'primary': true, 'current': true},
  {'id': 'super-xwifi:7', 'username': 'sub.seven', 'primary': false, 'current': false},
];

Subscriber _sub(String idx, String user, {String? parent, String exp = '2027-01-01 10:00:00'}) =>
    Subscriber.fromJson({'idx': idx, 'username': user, 'firstname': 'م$idx', 'lastname': '', 'expiration': exp, if (parent != null) 'parent_username': parent});

/// الحمولة بحقليها — قائمةٌ بمطابقة العناصر (السجلّ يقارن القوائم بالهويّة).
void _pay(({String? scopeAdminId, List<String>? scopeAdminIds}) p, String? id, List<String>? ids) {
  expect(p.scopeAdminId, id);
  expect(p.scopeAdminIds, ids);
}

void main() {
  late SimServer api;

  setUpAll(simSetUpAll);

  setUp(() async {
    api = await simSetUp(secure: {'auth.token': 'emp-token', 'auth.admin_id': 'super-xwifi:5'});
    PermissionsService.debugSet(isEmployee: false);
  });

  tearDown(() {
    PermissionsService.debugReset();
    EmployeeScopesSheet.switchCall = AuthApi.employeeScopeSwitch;
    EmployeeScopesSheet.complete = (s, u) async => true;
    EmployeeScopesAllScreen.load = EmployeeScopesAllScreen.loadScope;
  });

  group('القراءة من الخادم', () {
    test('Employee: القائمة لأكثر من واحد بأسمائها، والواحد والبلا قيد كما كانا', () {
      final multi = Employee.fromJson({
        'id': 4, 'username': 'e', 'is_active': 1, 'permissions': {},
        'scope_admin_id': 'super-xwifi:5', 'scope_admin_username': 'sub.five',
        'scope_admin_ids': ['super-xwifi:5', 'super-xwifi:7', ' ', 'super-xwifi:11'],
        'scope_admin_usernames': {'super-xwifi:5': 'sub.five', 'super-xwifi:7': 'sub.seven'},
      })!;
      expect(multi.scopeIds, ['super-xwifi:5', 'super-xwifi:7', 'super-xwifi:11']);
      expect([for (final id in multi.scopeIds) multi.scopeNameOf(id)], ['sub.five', 'sub.seven', '11']);
      final one = Employee.fromJson({'id': 5, 'username': 'f', 'is_active': 1, 'permissions': {}, 'scope_admin_id': 'earthlink:7'})!;
      expect(one.scopeIds, ['earthlink:7']);
      expect(one.scopeNameOf('earthlink:7'), '7');
      final none = Employee.fromJson({'id': 6, 'username': 'g', 'is_active': 1, 'permissions': {}})!;
      expect(none.scopeIds, isEmpty);
    });

    test('EmployeeScopeRef: اثنان فأكثر بلا تكرارٍ ولا تالف، والاسم أو الرقم؛ و/employees/me ⇒ scopes', () {
      expect(EmployeeScopeRef.listFrom([_scopes.first]), isEmpty, reason: 'واحدٌ ليس «أكثر من مدير»');
      final l = EmployeeScopeRef.listFrom([..._scopes, _scopes.first, {'id': ''}, 'x', {'id': 'earthlink:9'}]);
      expect(l.map((s) => (s.id, s.name, s.primary, s.current)), [
        ('super-xwifi:5', 'sub.five', true, true),
        ('super-xwifi:7', 'sub.seven', false, false),
        ('earthlink:9', '9', false, false),
      ]);
      final me = CurrentIdentity.fromJson({'is_employee': true, 'permissions': {'subscribers.view': true}, 'scopes': _scopes})!;
      expect(me.scopes.map((s) => s.id), ['super-xwifi:5', 'super-xwifi:7']);
      expect(CurrentIdentity.fromJson({'is_employee': true, 'permissions': {}})!.scopes, isEmpty);
    });
  });

  group('قواعد الحفظ (كالموقع)', () {
    test('الإنشاء: واحدٌ بالحقل القديم، وأكثر ⇒ القائمة', () {
      _pay(scopePayload(isEdit: false, chosen: const []), null, null);
      _pay(scopePayload(isEdit: false, chosen: const ['5']), '5', null);
      _pay(scopePayload(isEdit: false, chosen: const ['5', '7']), null, ['5', '7']);
    });

    test('التعديل: بلا تغيير لا شيء؛ واحدٌ تغيّر بالحقل القديم (والفارغ مسح)؛ قائمةٌ كانت أكثر تُرسَل قائمةً حين تتغيّر', () {
      // المدير نفسه بصيغتين ليس تغييراً
      _pay(scopePayload(isEdit: true, chosen: const ['5'], original: const ['super-xwifi:5']), null, null);
      _pay(scopePayload(isEdit: true, chosen: const ['7'], original: const ['super-xwifi:5']), '7', null);
      _pay(scopePayload(isEdit: true, chosen: const [], original: const ['super-xwifi:5']), '', null);
      const two = ['super-xwifi:5', 'super-xwifi:7'];
      _pay(scopePayload(isEdit: true, chosen: const ['5', '7'], original: two), null, null);
      _pay(scopePayload(isEdit: true, chosen: const ['7', '5'], original: two), null, ['7', '5']);
      _pay(scopePayload(isEdit: true, chosen: const ['5'], original: two), null, ['5']);
      _pay(scopePayload(isEdit: true, chosen: const [], original: two), null, <String>[]);
      _pay(scopePayload(isEdit: true, chosen: const ['5', '9'], original: const ['super-xwifi:5']), null, ['5', '9']);
    });
  });

  group('«مدرائي»', () {
    test('سطر الشركة: «مدرائي» لموظّفٍ بمديرين فأكثر وحده', () {
      PermissionsService.debugSet(isEmployee: true, scopes: EmployeeScopeRef.listFrom(_scopes));
      expect((HeaderSwitch.employeeScopes, HeaderSwitch.available, HeaderSwitch.label), (true, true, 'مدرائي'));
      PermissionsService.debugSet(isEmployee: true);
      expect(HeaderSwitch.employeeScopes, isFalse);
      PermissionsService.debugSet(isEmployee: false, scopes: EmployeeScopeRef.listFrom(_scopes));
      expect(HeaderSwitch.employeeScopes, isFalse, reason: 'المدير لا «مدرائي» له');
    });

    test('employeeScopeSwitch: switch_scope بتوكن الموظّف، والرفض برسالة الخادم كما هي', () async {
      api.reply('POST', '/api/auth/employee-login', 200, {
        'success': true,
        'token': 'scope-7-token',
        'expiresAt': '2026-12-04T20:00:00.000Z',
        'user': {
          'id': 'super-xwifi:7',
          'username': 'sub.seven',
          'role': 'employee',
          'employee': {'id': 4, 'username': 'emp.multi', 'permissions': {'subscribers.view': true}},
        },
      });
      final r = await AuthApi.employeeScopeSwitch('super-xwifi:7', token: 'emp-token');
      expect(r, isA<LoginSuccess>());
      expect([(r as LoginSuccess).token, r.adminId, r.isEmployee], ['scope-7-token', 'super-xwifi:7', true]);
      final call = api.calls('POST', '/api/auth/employee-login').single;
      expect(call.data, {'switch_scope': 'super-xwifi:7'});
      expect(call.headers['Authorization'], 'Bearer emp-token');
      api.reply('POST', '/api/auth/employee-login', 403, {'success': false, 'code': 'SCOPE_NOT_ALLOWED', 'message': 'هذا المدير ليس من مدرائك'});
      final bad = await AuthApi.employeeScopeSwitch('super-xwifi:99', token: 'emp-token');
      expect((bad as LoginFailure).message, 'هذا المدير ليس من مدرائك');
    });

    testWidgets('الورقة: الحاليّ معلَّم ولا يُنقر، والآخر يبدّل بتوكنه — والرفض برسالته والجلسة باقية', (t) async {
      PermissionsService.debugSet(isEmployee: true, scopes: EmployeeScopeRef.listFrom(_scopes));
      final asked = <String>[];
      EmployeeScopesSheet.switchCall = (id) async {
        asked.add(id);
        return const LoginFailure('اشتراك هذا المدير منتهٍ — تواصل مع مديرك', code: 'subscription-ended');
      };
      await pumpSim(t, const SimVariant(320, dark: false), home: (_) => simLauncher((c) => showEmployeeScopesSheet(c)));
      await simOpen(t);
      expect(find.text('مدرائي'), findsOneWidget);
      expect(find.text('كل مدرائي'), findsOneWidget);
      expect(find.textContaining('تعمل عليه الآن'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('employee-scope-super-xwifi:5')));
      await t.pumpAndSettle();
      expect(asked, isEmpty, reason: 'الحاليّ لا يُنقر');
      await t.tap(find.byKey(const ValueKey('employee-scope-super-xwifi:7')));
      await t.pumpAndSettle();
      expect(asked, ['super-xwifi:7']);
      expect(find.text('اشتراك هذا المدير منتهٍ — تواصل مع مديرك'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  group('«كل مدرائي»', () {
    test('الدمج: المشترك مرّةً واحدة — لمديره المباشر إن كان بين المدراء، وإلّا لأوّلهما', () {
      const a = EmployeeScopeRef(id: 'super-xwifi:5', username: 'sub.five', primary: true, current: true);
      const b = EmployeeScopeRef(id: 'super-xwifi:7', username: 'sub.seven');
      final merged = mergeScopeLists([
        ScopeList(scope: a, rows: [_sub('1', 'u1'), _sub('2', 'u2', parent: 'sub.seven'), _sub('3', 'u3')]),
        ScopeList(scope: b, rows: [_sub('2', 'u2', parent: 'sub.seven'), _sub('4', 'u4'), _sub('3', 'u3', parent: 'other')]),
      ]);
      expect(merged.map((r) => (r.sub.idx, r.scopeId)), [
        ('1', 'super-xwifi:5'),
        ('2', 'super-xwifi:7'),
        ('3', 'super-xwifi:5'),
        ('4', 'super-xwifi:7'),
      ]);
    });

    test('القراءة: GET /api/v2/subscribers بترويسة المدير لكلّ مدير', () async {
      api.reply('GET', '/api/v2/subscribers', 200, {'success': true, 'data': [
        {'idx': '1', 'username': 'u1', 'firstname': 'أ', 'lastname': ''},
      ]});
      final l = await EmployeeScopesAllScreen.loadScope(const EmployeeScopeRef(id: 'super-xwifi:7', username: 'sub.seven'));
      expect((l.error, l.rows.single.username), (null, 'u1'));
      final call = api.calls('GET', '/api/v2/subscribers').single;
      expect(call.headers[kEmpScopeHeader], 'super-xwifi:7');
    });

    testWidgets('الشاشة: مشتركو المديرين معاً بمدير كلٍّ منهم، والتصفية بالمدير، وفتح مشتركٍ لمديرٍ آخر يبدّل إليه أوّلاً', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: {'subscribers.view': true}, scopes: EmployeeScopeRef.listFrom(_scopes));
      EmployeeScopesAllScreen.load = (s) async => s.id == 'super-xwifi:5'
          ? ScopeList(scope: s, rows: [_sub('1', 'u1'), _sub('2', 'u2', exp: '2020-01-01 10:00:00')])
          : s.id == 'super-xwifi:7'
              ? ScopeList(scope: s, rows: [_sub('4', 'u4')])
              : ScopeList(scope: s, error: 'x');
      final asked = <String>[];
      EmployeeScopesSheet.switchCall = (id) async {
        asked.add(id);
        return const LoginFailure('تعذّر التبديل الآن');
      };
      await pumpSim(t, const SimVariant(320, dark: true), home: (_) => const EmployeeScopesAllScreen());
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('scopes-all-row-super-xwifi:5-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('scopes-all-row-super-xwifi:7-4')), findsOneWidget);
      expect(find.textContaining('المدير: ', findRichText: true), findsNWidgets(3));
      // التصفية بالمدير الثاني
      await t.tap(find.byKey(const ValueKey('scopes-all-focus-super-xwifi:7')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('scopes-all-row-super-xwifi:5-1')), findsNothing);
      // فتح مشتركه ⇒ تبديلٌ إلى مديره أوّلاً (الرفض يبقى برسالته)
      await t.tap(find.byKey(const ValueKey('scopes-all-row-super-xwifi:7-4')));
      await t.pumpAndSettle();
      expect(asked, ['super-xwifi:7']);
      expect(find.text('تعذّر التبديل الآن'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });
}
