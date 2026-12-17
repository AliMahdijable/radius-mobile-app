import '../services/op_date.dart';
import 'api_client.dart';
import 'company_route.dart';

/// «تاريخ العمليّة» — GET /api/v2/op-date: مفعّلٌ للصفحة؟ يقدر هذا الفاعل (الموظّف بصلاحيّته)؟ وأقصى أيّامٍ للخلف.
/// للشركة المفتوحة وحدها (صفُّ شركةٍ أخرى في «كل الشركات» بلا حقل). ردٌّ بلا enabled:true (ومنه 404 خادمٍ أقدم) ⇒ مطفأ؛
/// null = لم يصل ردّ (شبكة) ⇒ يبقى ما كان (وأوّلاً مطفأ).
abstract final class OpDateApi {
  static Future<OpDateCap?> capability() async {
    try {
      final r = await CompanyRoute.runOpen(() => ApiClient.dio.get<Map<String, dynamic>>('/api/v2/op-date'));
      return OpDateCap.fromJson(r.data);
    } catch (_) {
      return null;
    }
  }

  /// «كل الشركات» (١٧ ديسمبر — الخادم moneyopts_routed): قدرة شركة الصفّ [key] نفسها (صلاحيّة الموظّف وأيّامه وفتراتها هناك)، تظهر
  /// حين يعلن خادمها كتابتها الموجَّهة. تعذّرٌ ⇒ null (لا حقل، والعمليّة «الآن» كما كانت).
  static Future<OpDateCap?> capabilityFor(String key) async {
    try {
      final r = await CompanyRoute.run(key, () => ApiClient.dio.get<Map<String, dynamic>>('/api/v2/op-date'));
      return OpDateCap.fromJson(r.data, routed: true);
    } catch (_) {
      return null;
    }
  }
}
