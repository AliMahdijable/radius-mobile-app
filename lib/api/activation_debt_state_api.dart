import 'package:dio/dio.dart' show Response;
import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'company_route.dart';

/// «(سُدِّد)» بتقرير التفعيلات (١٢ ديسمبر ٢٠٢٦ — المالك: «اذا مشترك سدد دين بحركه التفعيلات نخلي بين قوسين بعدها ان سدد»، ثمّ
/// «نزلها بالاخير وخلي تاريخ الحركه مال تسديد»، ثمّ «والتطبيق كملته»): حال دين كلّ تفعيلٍ آجل الآن من الخادم
/// (GET /api/v2/activations/debt-state — الخادم 976ea76c/e3d26189: قاعدة «تقارير الأرصدة»، الأقدم أوّلاً بترتيب التسجيل).
/// كالموقع (client-v2 lib/activation-debt-state.ts) حرفاً. النصّ نفسه في [ActivationsView.debtMark] (طبقة العرض — tl).
class ActivationDebtState {
  const ActivationDebtState({
    required this.state,
    required this.debt,
    required this.paid,
    required this.writtenOff,
    required this.remaining,
    this.paidAtMs,
  });

  /// open · partly · paid · written_off.
  final String state;
  final num debt;

  /// ما سُدّد منه نقداً (أو حوالةً).
  final num paid;

  /// ما انغلق منه بلا تسديد (خصمٌ، أو تغيّرٌ بالساس خارج سجلّنا).
  final num writtenOff;
  final num remaining;

  /// وقت آخر حركة تسديدٍ سدّت منه كما سجّلها الوكيل (ولو بـ«تاريخ العمليّة») — null = لا تسديد أو خادمٌ أقدم.
  final int? paidAtMs;

  static const _states = {'open', 'partly', 'paid', 'written_off'};

  static ActivationDebtState? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final st = '${raw['state']}';
    if (!_states.contains(st)) return null;
    num n(Object? v) {
      final x = v is num ? v : num.tryParse('${v ?? ''}');
      return x == null || !x.isFinite || x < 0 ? 0 : x;
    }

    final at = n(raw['last_paid_at_ms']).toInt();
    return ActivationDebtState(
      state: st,
      debt: n(raw['debt']),
      paid: n(raw['paid']),
      writtenOff: n(raw['written_off']),
      remaining: n(raw['remaining']),
      paidAtMs: at > 0 ? at : null,
    );
  }
}

class ActivationDebtStateApi {
  ActivationDebtStateApi._();

  /// حال دين التفعيلات الآجلة لأرقام سطورها (activity_logs، 200 بالطلب). null حين تعذّر (خادمٌ أقدم، انقطاع، ردٌّ بشكلٍ آخر) ⇒ لا
  /// سطر على أيّ تفعيل (لا «(سُدِّد)» كاذبة). [key] شركة السطور في «كل الشركات» (١٩ ديسمبر — المالك: «لازم يتعمم بكل الشركات»؛ الخادم
  /// activations-debt-state موجَّهاً بنطاق التوكن المبدَّل) — صريحٌ بها؛ وبلا مفتاح ⇒ الصفحة المفتوحة صراحةً كما كان.
  static Future<Map<int, ActivationDebtState>?> fetch(Iterable<int> ids, {String? key}) async {
    final list = ids.where((x) => x > 0).toSet().toList()..sort();
    if (list.isEmpty) return const {};
    final out = <int, ActivationDebtState>{};
    try {
      for (var i = 0; i < list.length; i += 200) {
        final chunk = list.skip(i).take(200).join(',');
        Future<Response<Map<String, dynamic>>> get() =>
            ApiClient.dio.get<Map<String, dynamic>>('/api/v2/activations/debt-state', queryParameters: {'ids': chunk});
        final r = await (key == null ? CompanyRoute.runOpen(get) : CompanyRoute.run(key, get));
        final b = r.data;
        final d = b?['data'];
        if (b == null || b['success'] != true || d is! Map) return null;
        final rows = d['rows'];
        if (rows is! Map) return null;
        for (final e in rows.entries) {
          final id = int.tryParse('${e.key}');
          final st = ActivationDebtState.fromJson(e.value);
          if (id != null && st != null) out[id] = st;
        }
      }
      return out;
    } catch (e) {
      if (kDebugMode) debugPrint('activation debt-state: $e');
      return null;
    }
  }
}
