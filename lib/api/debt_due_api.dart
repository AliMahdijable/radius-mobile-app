import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'debt_cutoff_api.dart' show DcResult;
import 'debt_cutoff_manual_api.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/core/util/format.dart' show arDays;

/// «موعد التسديد» (١٤ ديسمبر ٢٠٢٦ — المالك على صور نافذة التجديد: «تمام ابدي باقتراحك»): بنافذة التجديد حين يبقى عليه دين —
/// موعدٌ (٣ أيّام · أسبوع · أسبوعين · تاريخ) و«إن لم يسدّد بالموعد»: «يُوقَف» | «تذكير فقط». الموعد موعدٌ بجدول «إيقاف بتاريخ» نفسه
/// (موعدٌ قائمٌ واحد لكلّ مشترك؛ يُلغى من «إيقاف بتاريخ»).
///
/// عقد الخادم (`server/debtCutoffRoutes.js`):
///   GET  /api/v2/debt-cutoff/due/sub ?idx=&username= → {success, supported, data|null: {sub, exempt, mode, days, presets, max_days,
///        remind_times, remind_gap_days, due_hour, today ('YYYY-MM-DD' ببغداد), item (موعده القائم أيّ نوع)|null, can_set, can_disable}}
///   POST /api/v2/debt-cutoff/due {idx, username, due_date: 'YYYY-MM-DD', mode: 'disable'|'remind', name} → {success, item, marked}
///        رفضٌ: 422 DUE_BAD_DATE/DUE_BAD_MODE، 409 DUE_NO_DEBT (لا دين بعد التجديد) · DUE_EXEMPT · DUE_NO_BOOK · DEBT_CUTOFF_OFF، 403.
class DueInfo {
  const DueInfo({
    required this.supported,
    this.exempt = false,
    this.mode = DcmMode.disable,
    this.days = 7,
    this.presets = const [3, 7, 14],
    this.maxDays = 90,
    this.remindTimes = 3,
    this.remindGapDays = 3,
    this.today,
    this.item,
    this.canSet = false,
    this.canDisable = false,
  });

  /// الميزة متاحةٌ لصفحته (لا ⇒ لا قسم).
  final bool supported;

  /// بقائمة «لا يُوقَف» ⇒ «يُوقَف» مقفل و«تذكير فقط» مقترح.
  final bool exempt;
  final DcmMode mode;
  final int days;
  final List<int> presets;
  final int maxDays;
  final int remindTimes;
  final int remindGapDays;

  /// اليوم ببغداد كما يقوله الخادم ('YYYY-MM-DD') — منه تُحسب «بعد أسبوع» (لا ساعة الجهاز).
  final String? today;

  /// موعده القائم الآن (أيّ نوع) — يُستبدل بالجديد.
  final DcManual? item;
  final bool canSet;
  final bool canDisable;

  static const off = DueInfo(supported: false);

  static DueInfo fromBody(Map body) {
    if (body['supported'] == false || body['data'] is! Map) return off;
    // «كل الشركات» (١٧ ديسمبر): صفّ شركةٍ أخرى وكتابتها الموجَّهة مطفأة (dc_routed) ⇒ لا قسم — كما كان قبلها
    if ((body['data'] as Map)['routed_writes'] == false) return off;
    final d = body['data'] as Map;
    int i(Object? v, int fb) => v is num ? v.round() : (int.tryParse('${v ?? ''}') ?? fb);
    final presets = d['presets'] is List ? [for (final x in d['presets'] as List) if (x is num && x > 0) x.round()] : const <int>[];
    final today = d['today']?.toString();
    return DueInfo(
      supported: true,
      exempt: d['exempt'] == true,
      mode: d['mode'] == 'remind' ? DcmMode.remind : DcmMode.disable,
      days: i(d['days'], 7),
      presets: presets.isEmpty ? const [3, 7, 14] : presets,
      maxDays: i(d['max_days'], 90),
      remindTimes: i(d['remind_times'], 3),
      remindGapDays: i(d['remind_gap_days'], 3),
      today: today != null && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(today) ? today : null,
      item: DcManual.fromJson(d['item']),
      canSet: d['can_set'] == true,
      canDisable: d['can_disable'] == true,
    );
  }
}

class DebtDueApi {
  DebtDueApi._();

  static const _base = '/api/v2/debt-cutoff/due';

  static DcResult<T> _fail<T>(Object e, String fallback) {
    if (e is DioException) {
      final body = e.response?.data;
      if (body is Map) return DcResult<T>(message: body['message']?.toString() ?? fallback, code: body['code']?.toString());
      return DcResult<T>(message: fallback);
    }
    if (!kReleaseMode) debugPrint('🔴 debt-due: $e');
    return DcResult<T>(message: fallback);
  }

  static Future<DcResult<DueInfo>> forSub({String? idx, required String username}) async {
    const fb = 'تعذّرت قراءة موعد التسديد';
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('$_base/sub', queryParameters: {'idx': idx ?? '', 'username': username});
      final b = r.data ?? const {};
      if (b['success'] != true) return DcResult(message: b['message']?.toString() ?? fb, code: b['code']?.toString());
      return DcResult(data: DueInfo.fromBody(b));
    } catch (e) {
      return _fail(e, fb);
    }
  }

  static Future<DcResult<DcManual>> set({
    String? idx,
    required String username,
    required String dueDate,
    required DcmMode mode,
    String? name,
  }) async {
    const fb = 'تعذّر حفظ موعد التسديد';
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(_base, data: {
        'idx': idx,
        'username': username,
        'due_date': dueDate,
        'mode': mode == DcmMode.remind ? 'remind' : 'disable',
        if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      });
      final b = r.data ?? const {};
      final item = DcManual.fromJson(b['item']);
      if (b['success'] != true || item == null) return DcResult(message: b['message']?.toString() ?? fb, code: b['code']?.toString());
      return DcResult(data: item);
    } catch (e) {
      return _fail(e, fb);
    }
  }
}

// ─────────────────────────── التاريخ والنصوص ───────────────────────────

/// 'YYYY-MM-DD' ⇒ تاريخٌ (UTC، يومٌ تقويميّ) أو null.
DateTime? dueParse(String? ymd) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(ymd ?? '');
  if (m == null) return null;
  final d = DateTime.utc(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  return d.month == int.parse(m[2]!) && d.day == int.parse(m[3]!) ? d : null;
}

String dueYmd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// اليوم ببغداد بلا الخادم (احتياط): ساعة الجهاز بتوقيت بغداد.
String dueTodayLocal([DateTime? now]) => dueYmd((now ?? DateTime.now()).toUtc().add(const Duration(hours: 3)));

/// [today] + [days] يوماً تقويميّاً.
String dueAdd(String today, int days) => dueYmd((dueParse(today) ?? DateTime.now().toUtc()).add(Duration(days: days)));

/// عدد الأيّام التقويميّة من [today] إلى [ymd].
int dueDaysBetween(String today, String ymd) {
  final a = dueParse(today), b = dueParse(ymd);
  if (a == null || b == null) return 0;
  return b.difference(a).inDays;
}

/// «2026/12/20» (أرقامٌ لا اسم شهر — قاعدة التواريخ).
String dueSlash(String ymd) => ymd.replaceAll('-', '/');

/// اسم اليوم: «الأحد».
String dueWeekday(String ymd) {
  final d = dueParse(ymd);
  if (d == null) return '';
  return switch (d.weekday) {
    DateTime.saturday => tl('السبت'),
    DateTime.sunday => tl('الأحد'),
    DateTime.monday => tl('الاثنين'),
    DateTime.tuesday => tl('الثلاثاء'),
    DateTime.wednesday => tl('الأربعاء'),
    DateTime.thursday => tl('الخميس'),
    _ => tl('الجمعة'),
  };
}

/// «الأحد 2026/12/20».
String dueDayLabel(String ymd) => '${dueWeekday(ymd)} ${dueSlash(ymd)}';

/// «بعد 3 أيام» · «بعد أسبوع» · «بعد أسبوعين» · «غداً» · «بعد 10 أيام».
String dueAfterLabel(int days) {
  if (days <= 0) return tl('اليوم');
  if (days == 1) return tl('غداً');
  if (days == 7) return tl('بعد أسبوع');
  if (days == 14) return tl('بعد أسبوعين');
  return tl('بعد {0}', [arDays(days)]);
}

/// «موعد التسديد» بعد التفعيل التلقائي (١٤ ديسمبر — موعدٌ نسبيّ بالقاعدة): «بعد يوم» · «بعد 3 أيّام» · «بعد أسبوع» · «بعد أسبوعين».
String dueRelLabel(int days) => switch (days) {
      1 => tl('بعد يوم'),
      7 => tl('بعد أسبوع'),
      14 => tl('بعد أسبوعين'),
      _ => tl('بعد {0}', [arDays(days)]),
    };

/// اسم الزرّ السريع: «3 أيام» · «أسبوع» · «أسبوعين».
String duePresetLabel(int days) => switch (days) {
      7 => tl('أسبوع'),
      14 => tl('أسبوعين'),
      _ => arDays(days),
    };
