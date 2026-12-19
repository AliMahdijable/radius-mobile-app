import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'company_route.dart';

/// «ملاحظة العمليّة» (١٩ ديسمبر ٢٠٢٦ — المالك: «شلون نقدر نخلي هاي الملاحظة تخص تفعيل فلان طلب او فلان طلب؟ … ان كان طلب من برا
/// من بورتال، او ان كان انه تفعيل داخلي من تطبيق البرو»، ثمّ «تمام ابدي»).
///
/// ملاحظةٌ على العمليّة نفسها (سطرها) لا على المشترك — الخادم `server/opNotes.js`:
/// - تُكتب بنافذة التفعيل والتمديد وتنفيذ طلب البوّابة (`note` بالجسم — [SubscribersApi.activate] / extend و[RenewRequestsApi.execute])؛
///   ملاحظة المشترك من طلبه تنتقل وحدها (الخادم).
/// - تُقرأ لسطور التقارير بأرقامها (`GET /api/v2/op-notes?ids=`)، وتُضاف أو تُعدَّل لاحقاً (`PUT …/:id`) بسجلٍّ (`GET …/:id/history`).
/// - خادمٌ أقدم أو مفتاحٌ مطفأ ⇒ [status] مطفأ ⇒ لا خانة ولا حقل بالطلب (الطلب كما كان حرفاً).
/// «كل الشركات»: [key] شركة السطر/النافذة ⇒ بمفتاحها؛ null ⇒ المفتوحة صراحةً.
class OpNote {
  const OpNote({
    this.note,
    this.visible = false,
    this.sub,
    this.by,
    this.at,
    this.edited = false,
    this.canEdit = false,
  });

  final String? note;
  final bool visible;

  /// ملاحظة المشترك من طلبه بالبوّابة (حين نُفّذ منه).
  final String? sub;
  final String? by;

  /// وقت آخر تعديل (ISO) — null: كما كُتبت مع العمليّة.
  final String? at;
  final bool edited;
  final bool canEdit;

  bool get has => (note ?? '').trim().isNotEmpty || (sub ?? '').trim().isNotEmpty;

  static String? _s(Object? v) => v is String && v.trim().isNotEmpty ? v : null;

  factory OpNote.fromJson(Map<String, dynamic> j) => OpNote(
        note: _s(j['note']),
        visible: j['visible'] == true,
        sub: _s(j['sub']),
        by: _s(j['by']),
        at: _s(j['at']),
        edited: j['edited'] == true,
        canEdit: j['can_edit'] == true,
      );
}

class OpNoteHistory {
  const OpNoteHistory({this.original, this.originalBy, this.sub, this.edits = const []});
  final String? original;
  final String? originalBy;
  final String? sub;
  final List<({String? note, String? by, String? at})> edits;
}

class OpNotesApi {
  OpNotesApi._();

  static const int max = 300;
  static const int _chunk = 200;

  /// للاختبار: يحلّ محلّ نداء الحال (بلا شبكة).
  @visibleForTesting
  static Future<bool> Function({String? key})? debugStatus;

  /// يقصّ النصّ إلى الحدّ بالمحارف (لا بالوحدات — العربيّ والرموز).
  static String clip(String s) {
    final r = s.runes.toList();
    return r.length <= max ? s : String.fromCharCodes(r.take(max));
  }

  /// النصّ المُرسَل مع العمليّة: مقصوصٌ بلا فراغات الطرفين، وفارغٌ ⇒ null (لا حقل بالطلب).
  static String? bodyNote(String? s, {required bool on}) {
    if (!on || s == null) return null;
    final t = clip(s.trim());
    return t.isEmpty ? null : t;
  }

  /// هل الخانة مفتوحة لهذه الصفحة/الشركة؟ تعذّرٌ أو خادمٌ أقدم ⇒ لا.
  static Future<bool> status({String? key}) async {
    final f = debugStatus;
    if (f != null) return f(key: key);
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/op-notes/status', options: CompanyRoute.explicit(key));
      final b = r.data ?? const {};
      return r.statusCode == 200 && b['success'] == true && b['enabled'] == true;
    } catch (_) {
      return false;
    }
  }

  /// ملاحظات سطورٍ بأرقامها (200 بالطلب) — ما بنطاقك وحده. تعذّرٌ ⇒ null (لا «لا ملاحظات»).
  static Future<Map<String, OpNote>?> fetch(Iterable<String> ids, {String? key}) async {
    final list = ids.where((x) => RegExp(r'^\d{1,12}$').hasMatch(x)).toSet().toList();
    if (list.isEmpty) return const {};
    final out = <String, OpNote>{};
    try {
      for (var i = 0; i < list.length; i += _chunk) {
        final part = list.sublist(i, i + _chunk > list.length ? list.length : i + _chunk);
        final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/op-notes',
            queryParameters: {'ids': part.join(',')}, options: CompanyRoute.explicit(key));
        final b = r.data ?? const {};
        final d = b['data'];
        if (r.statusCode != 200 || b['success'] != true || d is! Map || d['unavailable'] == true) return null;
        final rows = d['rows'];
        if (rows is! Map) return null;
        rows.forEach((k, v) {
          if (v is Map) out['$k'] = OpNote.fromJson(Map<String, dynamic>.from(v));
        });
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  static String? _msg(Object? data) {
    if (data is Map && data['message'] is String && (data['message'] as String).trim().isNotEmpty) return data['message'] as String;
    return null;
  }

  /// إضافةٌ أو تعديلٌ أو حذف (نصٌّ فارغ) ⇒ (الملاحظة الجديدة، أو رسالة الخادم العربيّة).
  static Future<({OpNote? note, String? message})> save(String id, String note, {bool visible = false, String? key}) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('/api/v2/op-notes/$id',
          data: {'note': clip(note.trim()), 'note_visible': visible}, options: CompanyRoute.explicit(key));
      final b = r.data ?? const {};
      if (r.statusCode == 200 && b['success'] == true && b['data'] is Map) {
        return (note: OpNote.fromJson(Map<String, dynamic>.from(b['data'] as Map)), message: null);
      }
      return (note: null, message: _msg(b) ?? 'تعذّر حفظ الملاحظة');
    } on DioException catch (e) {
      return (note: null, message: _msg(e.response?.data) ?? 'تعذّر حفظ الملاحظة الآن — حاول بعد قليل');
    } catch (_) {
      return (note: null, message: 'تعذّر حفظ الملاحظة الآن — حاول بعد قليل');
    }
  }

  /// سجلّ تعديلات ملاحظة سطر — تعذّرٌ ⇒ null.
  static Future<OpNoteHistory?> history(String id, {String? key}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/op-notes/$id/history', options: CompanyRoute.explicit(key));
      final b = r.data ?? const {};
      final d = b['data'];
      if (r.statusCode != 200 || b['success'] != true || d is! Map) return null;
      final o = d['original'] is Map ? Map<String, dynamic>.from(d['original'] as Map) : const <String, dynamic>{};
      final edits = <({String? note, String? by, String? at})>[];
      if (d['edits'] is List) {
        for (final e in d['edits'] as List) {
          if (e is Map) edits.add((note: OpNote._s(e['note']), by: OpNote._s(e['by']), at: OpNote._s(e['at'])));
        }
      }
      return OpNoteHistory(original: OpNote._s(o['note']), originalBy: OpNote._s(o['by']), sub: OpNote._s(o['sub']), edits: edits);
    } catch (_) {
      return null;
    }
  }

  /// «2026/12/19 · 2:05 م» بتوقيت بغداد من ISO.
  static String? atText(String? iso) {
    if (iso == null) return null;
    final t = DateTime.tryParse(iso);
    if (t == null) return null;
    final b = t.toUtc().add(const Duration(hours: 3));
    final h12 = b.hour % 12 == 0 ? 12 : b.hour % 12;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${b.year}/${two(b.month)}/${two(b.day)} · $h12:${two(b.minute)} ${b.hour < 12 ? 'ص' : 'م'}';
  }
}
