import 'package:dio/dio.dart';

import 'api_client.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «أقسامٌ يخفيها المدير عن موظّفيه» (١٣ ديسمبر ٢٠٢٦ — المالك على صورة «الكارتات» بحاسبة موظّف: «ميزه الكارتات خلي المدير يكدر يخفيها
/// ويظهرها للموظفين»؛ الخادم server/employeeSections.js): ما أخفاه صاحب الصفحة عن كلّ موظّفيه، وإخفاؤه وإظهاره (له وحده).
///
/// أوّله «الكارتات»: المخفيّة يقول الخادم للوحة الموظّف إنّها غير مفعّلة (فيختفي القسم في كلّ نسخة) ويرفض مساراتها له.
abstract final class EmployeeSectionsApi {
  /// هل «الكارتات» مخفيّة عن موظّفي هذه الصفحة؟ null = تعذّرت القراءة أو خادمٌ لا يعرف الميزة (لا يُعرض المفتاح).
  static Future<bool?> cardsHidden() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/employee-sections');
      final b = r.data;
      if (r.statusCode != 200 || b == null || b['success'] != true) return null;
      final data = b['data'];
      final secs = data is Map ? data['sections'] : null;
      if (secs is! List) return null;
      for (final s in secs) {
        if (s is Map && s['key'] == 'cards') {
          final h = s['hidden'];
          return h is bool ? h : null;
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// يُخفي «الكارتات» عن الموظّفين أو يُظهرها ⇒ null = حُفظ، وإلّا رسالةٌ للمدير.
  static Future<String?> setCardsHidden(bool hidden) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>(
        '/api/v2/employee-sections/cards',
        data: {'hidden': hidden},
      );
      final b = r.data;
      if (r.statusCode == 200 && b != null && b['success'] == true) {
        final d = b['data'];
        if (d is Map && d['hidden'] == hidden) return null;
      }
      final m = b == null ? null : b['message'];
      return m is String && m.trim().isNotEmpty ? m : tl('تعذّر الحفظ — أعد المحاولة');
    } on DioException catch (e) {
      final d = e.response?.data;
      final m = d is Map ? d['message'] : null;
      return m is String && m.trim().isNotEmpty ? m : tl('تعذّر الحفظ — أعد المحاولة');
    } catch (_) {
      return tl('تعذّر الحفظ — أعد المحاولة');
    }
  }
}
