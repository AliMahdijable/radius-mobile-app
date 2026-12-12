// «إضافة رصيد» لموظّف ايرث لنك (١٢ ديسمبر — مراجعة صلاحيّات الموظّفين عبر الشركات بطلب المالك): الخادم يفرضها على موظّف ايرث لنك
// بمفتاح `subscribers.add_credit` (جدول بوّابته)، لكنّ محرّر الموظّف لم يعرضها — فلا تُمنح له أبداً وزرّها مقفلٌ عنده دائماً،
// مع أنّ «إلغاء إضافة رصيد» معروضة. الآن تُعرض وتُرسل، وتبقى خارج «موظّف عام».
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/employees_api.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

void main() {
  tearDown(() => ProviderService.debugSet(null));

  test('محرّر موظّف ايرث لنك يعرض «إضافة رصيد» ويرسلها — وما لا يعرضه لا يُرسل', () {
    ProviderService.debugSet('earthlink');
    expect(ElEmployeePerms.keys, contains('subscribers.add_credit'));
    expect(ElEmployeePerms.keys, contains(ElEmployeePerms.voidAddCreditKey), reason: 'وإلغاؤها كما كان');
    const catalog = ['subscribers.view', 'subscribers.add_credit', 'subscribers.delete'];
    expect(ElEmployeePerms.outgoing(catalog, const {'subscribers.view': true, 'subscribers.add_credit': true}),
        {'subscribers.view': true, 'subscribers.add_credit': true});
    expect(ElEmployeePerms.outgoing(catalog, const {'subscribers.view': true})['subscribers.add_credit'], isFalse);
    expect(ElEmployeePerms.outgoing(catalog, const {'subscribers.delete': true}).containsKey('subscribers.delete'), isFalse,
        reason: 'حذف المشترك لا تخدمه ايرث لنك');
    expect(ElEmployeePerms.offered(catalog), contains('subscribers.add_credit'));
    expect(ElEmployeePerms.offered(const ['subscribers.view']), isNot(contains('subscribers.add_credit')),
        reason: 'كتالوجٌ لا يعرضها ⇒ لا تُعرض');
  });

  test('«إضافة رصيد» خارج الأدوار الجاهزة: «موظّف عام» يبقى «موظّف عام» بلاها، ويصير مخصّصاً معها', () {
    ProviderService.debugSet('earthlink');
    final general = ElEmployeePerms.presets.firstWhere((p) => p.id == 'general');
    expect(general.keys, isNot(contains('subscribers.add_credit')));
    final perms = {for (final k in general.keys) k: true};
    expect(ElEmployeePerms.matching(perms)?.id, 'general');
    expect(ElEmployeePerms.matching({...perms, 'subscribers.add_credit': true}), isNull);
  });

  test('الشركة المُضافة وفايبر اكس كما كانتا: المُضافة تعرضها، وفايبر اكس لا يخدمها', () {
    ProviderService.debugSet('nabd');
    expect(ElEmployeePerms.kitKeys, contains('subscribers.add_credit'));
    ProviderService.debugSet('fiberx');
    expect(ElEmployeePerms.keys, isNot(contains('subscribers.add_credit')));
  });
}
