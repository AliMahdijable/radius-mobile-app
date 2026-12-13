import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/employees_api.dart';
import 'package:rad_mysvcs/core/widgets/permission_locked.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

/// «الرسائل المجدولة» لموظّفي ايرث لنك وفايبر اكس والشركات المُضافة (١٣ ديسمبر — المالك: «جميع الميزات الي سويناها بالتحديث هذا الاخير
/// كون الموظف يكدر يضيفها اله المدير»): مسارات الواتساب ممرَّرةٌ لمعالجها العامّ عندها، وهو يفرض `whatsapp.schedules` على موظّفها — لكنّ
/// المفتاح لم يكن في محرّرها فلا يُمنح أبداً (وورقة الإدارة مقفلةٌ عنده دائماً). الآن: معروضٌ لكلّ شركة، يُرسل بقيمته، ويُمنح وحده
/// (لا يجعل «موظّف عام» مخصّصاً)، وزرّه للموظّف الذي لا يملكه يظهر مقفلاً بمكانه («اطلبها من مديرك» صار وعداً صادقاً).
void main() {
  tearDown(() {
    ProviderService.debugSet(null);
    PermissionsService.debugReset();
  });

  test('معروضٌ بمحرّر كلّ شركةٍ غير الساس (والساس من كتالوج الخادم كما كان)', () {
    for (final p in ['earthlink', 'fiberx', 'nabd', 'watani']) {
      ProviderService.debugSet(p);
      PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true});
      expect(ElEmployeePerms.keys.contains('whatsapp.schedules'), isTrue, reason: p);
    }
    expect(ElEmployeePerms.roleFreeKeys.contains('whatsapp.schedules'), isTrue);
  });

  test('يُرسل بقيمته حين يعرضه الكتالوج — ولا يُرسل حين لا يعرضه', () {
    ProviderService.debugSet('earthlink');
    final on = ElEmployeePerms.outgoing(const ['subscribers.view', 'whatsapp.schedules'], const {'subscribers.view': true, 'whatsapp.schedules': true});
    expect(on, {'subscribers.view': true, 'whatsapp.schedules': true});
    final off = ElEmployeePerms.outgoing(const ['subscribers.view', 'whatsapp.schedules'], const {'subscribers.view': true});
    expect(off['whatsapp.schedules'], isFalse, reason: 'معروضٌ غير ممنوح ⇒ false صريحة');
    expect(ElEmployeePerms.outgoing(const ['subscribers.view'], const {'whatsapp.schedules': true}).containsKey('whatsapp.schedules'), isFalse,
        reason: 'خادمٌ لا يعرضه ⇒ لا يُرسل');
  });

  test('يُمنح وحده: «موظّف عام» ومعه «الجدولة» يبقى «موظّف عام»، ولا دور جاهز يحمله', () {
    ProviderService.debugSet('earthlink');
    for (final p in ElEmployeePerms.presets) {
      expect(p.keys.contains('whatsapp.schedules'), isFalse, reason: p.id);
    }
    final general = ElEmployeePerms.presets.firstWhere((p) => p.id == 'general');
    final perms = {for (final k in general.keys) k: true, 'whatsapp.schedules': true};
    expect(ElEmployeePerms.matching(perms)?.id, 'general');
  });

  test('موظّف ايرث لنك بلا «الجدولة»: عنصرها يظهر مقفلاً (يُمنح الآن) لا مخفيّاً', () {
    ProviderService.debugSet('earthlink');
    PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true});
    expect(permShown(const ['whatsapp.schedules']), isTrue);
  });
}
