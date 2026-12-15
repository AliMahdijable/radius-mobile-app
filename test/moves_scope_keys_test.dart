import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/employees_api.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

/// «حركات منو يشوف بالتقارير» (١٥ ديسمبر — المالك: «نريد يشوف بس حركاته بالتقارير المالية … من يفتح صلاحية التقارير يخيره»؛ الخادم
/// server/movesScope.js): «يرى حركات بقيّة الموظّفين» و«يرى حركات المدير». محرّر الساس يأخذهما من كتالوج الخادم كما هو (يظهران حين تُفتح
/// الميزة للحساب، وافتراضهما للجديد مطفأ من defaults الكتالوج)؛ ومحرّر ايرث لنك وفايبر اكس والشركات المُضافة بقائمته الثابتة — فيجب أن
/// يكونا فيها، ويُرسلا بقيمتهما حين يعرضهما الكتالوج وحده، ولا يلمسهما دورٌ جاهز (لا يُقيَّد موجودٌ ولا يُرفع قيده بتطبيق دور).
void main() {
  const keys = ['reports.moves_staff', 'reports.moves_manager'];

  tearDown(() {
    ProviderService.debugSet(null);
    PermissionsService.debugReset();
  });

  test('معروضان بمحرّر كلّ شركةٍ غير الساس، وخارج الأدوار الجاهزة', () {
    for (final p in ['earthlink', 'fiberx', 'nabd', 'watani']) {
      ProviderService.debugSet(p);
      PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true});
      for (final k in keys) {
        expect(ElEmployeePerms.keys.contains(k), isTrue, reason: '$p · $k');
      }
    }
    expect(ElEmployeePerms.movesScopeKeys, keys.toSet());
    expect(ElEmployeePerms.roleFreeKeys.containsAll(keys), isTrue);
  });

  test('يُرسلان بقيمتهما حين يعرضهما الكتالوج — ولا يُرسلان حين لا يعرضهما (الميزة مطفأة للحساب)', () {
    ProviderService.debugSet('earthlink');
    final shown = ElEmployeePerms.outgoing(
      const ['subscribers.view', 'reports.financial', ...keys],
      const {'subscribers.view': true, 'reports.financial': true, 'reports.moves_staff': true},
    );
    expect(shown['reports.moves_staff'], isTrue);
    expect(shown['reports.moves_manager'], isFalse, reason: 'معروضٌ مطفأ ⇒ false صريحة (حركاته بلا المدير)');
    final hidden = ElEmployeePerms.outgoing(const ['subscribers.view'], const {'reports.moves_staff': false, 'reports.moves_manager': false});
    for (final k in keys) {
      expect(hidden.containsKey(k), isFalse, reason: 'خادمٌ لا يعرضه ⇒ لا يُرسل فيبقى المحفوظ ($k)');
    }
  });

  test('الأدوار الجاهزة لا تحملهما، ومطابقة الدور لا تتأثّر بهما', () {
    ProviderService.debugSet('earthlink');
    for (final p in ElEmployeePerms.presets) {
      for (final k in keys) {
        expect(p.keys.contains(k), isFalse, reason: '${p.id} · $k');
      }
    }
    final general = ElEmployeePerms.presets.firstWhere((p) => p.id == 'general');
    final perms = {for (final k in general.keys) k: true, 'reports.moves_staff': false, 'reports.moves_manager': true};
    expect(ElEmployeePerms.matching(perms)?.id, 'general');
  });
}
