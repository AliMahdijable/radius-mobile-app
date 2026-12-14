import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/auth_api.dart';
import 'package:rad_mysvcs/api/employees_api.dart';
import 'package:rad_mysvcs/services/active_company.dart';
import 'package:rad_mysvcs/services/employee_session.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «اسم شركة الموظّف» (١٤ ديسمبر ٢٠٢٦ — بلاغ المالك: «ضايف موظف طالع على اليونيك يقول انا ضفته بالسبايسي»).
///
/// الموظّف بلا «شركاتي» فكان سطر الشركة أعلى تطبيقه يكتب رمز الصفحة الداخليّ من معرّف مديره: «uniquefi» لصفحات spicywifi
/// (صفحةٌ واحدة منذ ٣٠ نوفمبر، واسمها بالدليل «spicywifi»). الخادم يرسل الآن `company_label` (اسم الدليل) بردّ دخول الموظّف
/// وبـ`/api/v2/employees/me`؛ التطبيق يكتبه، وجلسةٌ دخلت قبل الحقل تُصحَّح من `/me`.
void main() {
  late SimServer api;
  setUpAll(simSetUpAll);
  setUp(() async {
    api = await simSetUp();
    PermissionsService.debugReset();
    await ActiveCompany.clear();
  });
  tearDown(() async {
    ProviderService.debugSet(null);
    await ActiveCompany.clear();
    PermissionsService.debugReset();
  });

  Map<String, dynamic> loginBody({Object? label = 'spicywifi', bool withLabel = true}) => {
        'success': true,
        'token': 'emp-token',
        'expiresAt': DateTime.now().toUtc().add(const Duration(hours: 12)).toIso8601String(),
        'user': {
          'id': 'uniquefi:2441',
          'username': 'owner1',
          'role': 'employee',
          'isEmployee': true,
          if (withLabel) 'company_label': label,
          'employee': {
            'id': 478,
            'username': 'emp1',
            'full_name': 'موظف تجربة',
            'permissions': {'subscribers.view': true, 'subscribers.activate': true},
          },
        },
      };

  /// مسار حفظ الجلسة الحقيقيّ كاملاً؛ تسجيل FCM ومجلّد الصندوق (بلا Firebase ولا path_provider في الاختبار) يُتجاهل خطؤهما وحده.
  Future<bool> complete(LoginSuccess s) {
    final done = Completer<bool>();
    runZonedGuarded(() async {
      final ok = await EmployeeSession.completeLogin(s, username: 'emp1');
      if (!done.isCompleted) done.complete(ok);
    }, (e, st) {
      final m = '$e';
      if (m.contains('no-app') || m.contains('MissingPluginException')) return;
      if (!done.isCompleted) done.completeError(e, st);
    });
    return done.future;
  }

  Map<String, dynamic> meBody({Object? label = 'spicywifi', String adminId = 'uniquefi:2441'}) => {
        'success': true,
        'data': {
          'is_employee': true,
          'admin_id': adminId,
          'admin_username': 'owner1',
          'employee_id': 478,
          'employee_username': 'emp1',
          'permissions': {'subscribers.view': true, 'subscribers.activate': true},
          'hidden': <String>[],
          if (label != null) 'company_label': label,
        },
      };

  test('١ البلاغ نفسه: دخول موظّف صفحة uniquefi ⇒ سطر الشركة «spicywifi» لا «uniquefi»', () async {
    api.reply('POST', '/api/auth/employee-login', 200, loginBody());
    // /me بلا الحقل هنا عمداً: الاسم يجب أن يأتي من ردّ الدخول نفسه (أوّل إطار) لا من تصحيح /me (الاختبار ٤)
    api.reply('GET', '/api/v2/employees/me', 200, meBody(label: null));
    final s = await AuthApi.employeeLogin(username: 'emp1', password: 'x') as LoginSuccess;
    expect(s.companyLabel, 'spicywifi');
    expect(await complete(s), isTrue);
    final info = ActiveCompany.current!;
    expect((info.label, info.shortLabel, info.resolved, info.isEmployee), ('spicywifi', 'spicywifi', true, true));
    expect(info.sasCode, 'uniquefi', reason: 'الهويّة كما هي — الاسم وحده تغيّر');
    expect(info.shownUsername, 'owner1');
  });

  test('٢ خادمٌ أقدم بلا الحقل ⇒ كما كان (الرمز) — لا شيء ينكسر', () async {
    api.reply('POST', '/api/auth/employee-login', 200, loginBody(withLabel: false));
    api.reply('GET', '/api/v2/employees/me', 200, meBody(label: null));
    final s = await AuthApi.employeeLogin(username: 'emp1', password: 'x') as LoginSuccess;
    expect(s.companyLabel, isNull);
    expect(await complete(s), isTrue);
    expect((ActiveCompany.current!.label, ActiveCompany.current!.resolved), ('uniquefi', false));
  });

  test('٣ قيمٌ لا تصلح اسماً (فراغ، رقم، قائمة) ⇒ null، والمسافات تُطوى', () {
    expect(AuthApi.companyLabelFrom('   '), isNull);
    expect(AuthApi.companyLabelFrom(''), isNull);
    expect(AuthApi.companyLabelFrom(null), isNull);
    expect(AuthApi.companyLabelFrom(5), isNull);
    expect(AuthApi.companyLabelFrom(const ['x']), isNull);
    expect(AuthApi.companyLabelFrom('  سبايسي \n واي  فاي '), 'سبايسي واي فاي');
    expect(CurrentIdentity.fromJson({'is_employee': true, 'company_label': ' spicywifi '})!.companyLabel, 'spicywifi');
    expect(CurrentIdentity.fromJson({'is_employee': true, 'company_label': 7})!.companyLabel, isNull);
    expect(CurrentIdentity.fromJson({'is_employee': true})!.companyLabel, isNull);
  });

  test('٤ جلسة موظّفٍ دخلت قبل الحقل («uniquefi») تُصحَّح من /me عند تحديث الصلاحيّات', () async {
    await ActiveCompany.saveFromLogin(
      sasUrl: '',
      adminId: 'uniquefi:2441',
      loginUsername: 'emp1',
      adminUsername: 'owner1',
      isEmployee: true,
    );
    expect(ActiveCompany.current!.label, 'uniquefi');
    api.reply('GET', '/api/v2/employees/me', 200, meBody());
    expect(await PermissionsService.refreshFromBackend(), isTrue);
    expect((ActiveCompany.current!.label, ActiveCompany.current!.resolved), ('spicywifi', true));
    // المالك غيّر الاسم بالدليل ⇒ يتبعه بالتحديث التالي
    api.reply('GET', '/api/v2/employees/me', 200, meBody(label: 'سبايسي واي فاي'));
    expect(await PermissionsService.refreshFromBackend(), isTrue);
    expect(ActiveCompany.current!.label, 'سبايسي واي فاي');
  });

  test('٥ لا يُكتب اسمٌ على غير صاحبه: جلسة مدير، أو شركةٌ أخرى، أو اسمٌ فارغ ⇒ بلا تغيير', () async {
    // مدير: اسمه من «شركاتي» وحدها
    await ActiveCompany.saveFromLogin(
      sasUrl: 'https://admin.spicywifi.com',
      adminId: 'uniquefi:2441',
      loginUsername: 'owner1',
      adminUsername: 'owner1',
      isEmployee: false,
      label: 'spicywifi',
    );
    await ActiveCompany.applyEmployeeLabel('اسمٌ آخر', adminId: 'uniquefi:2441');
    expect(ActiveCompany.current!.label, 'spicywifi');

    // موظّف صفحة uniquefi و/me لصفحة شركةٍ أخرى (الجلسة تبدّلت أثناء الطلب)
    await ActiveCompany.saveFromLogin(
      sasUrl: '',
      adminId: 'uniquefi:2441',
      loginUsername: 'emp1',
      adminUsername: 'owner1',
      isEmployee: true,
    );
    await ActiveCompany.applyEmployeeLabel('يونيك فاي2', adminId: 'admin2:534');
    expect(ActiveCompany.current!.label, 'uniquefi');
    await ActiveCompany.applyEmployeeLabel('   ', adminId: 'uniquefi:2441');
    await ActiveCompany.applyEmployeeLabel(null, adminId: 'uniquefi:2441');
    expect(ActiveCompany.current!.label, 'uniquefi');
    // صاحبه ⇒ يُكتب
    await ActiveCompany.applyEmployeeLabel('spicywifi', adminId: 'uniquefi:2441');
    expect(ActiveCompany.current!.label, 'spicywifi');
  });

  test('٦ الأصل والشركات المعروفة كما كانت بلا الحقل («سوبرنت»، «ايرث لنك»)', () async {
    await ActiveCompany.saveFromLogin(
      sasUrl: '',
      adminId: '2750',
      loginUsername: 'emp1',
      adminUsername: 'owner1',
      isEmployee: true,
    );
    expect(ActiveCompany.current!.label, 'سوبرنت');
    await ActiveCompany.saveFromLogin(
      sasUrl: '',
      adminId: 'earthlink:41879',
      loginUsername: 'emp1',
      adminUsername: 'owner1',
      isEmployee: true,
    );
    expect(ActiveCompany.current!.label, 'ايرث لنك');
  });
}
