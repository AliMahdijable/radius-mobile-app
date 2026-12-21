import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../screens/whatsapp/schedules_v2.dart';
import '../services/auth_storage.dart';
import 'api_client.dart';
import 'company_route.dart';
import 'broadcast_api.dart';
import 'whatsapp_api.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «الرسائل المجدولة» — ملخّص الجدولتين وتحكّمهما (الخادم server/scheduleControls.js، ١٣ ديسمبر ٢٠٢٦):
///   GET  /api/whatsapp/schedules-summary/:adminId                  الحالة والمواعيد القادمة وآخر تنفيذٍ بنتيجته (القاعدة وحدها)
///   GET  /api/whatsapp/schedules-summary/:adminId/expiry-calendar  «قرب الانتهاء»: كم مشتركاً يطابق كلّ موعدٍ من السبعة (ساسٌ مخبّأ)
///   POST /api/whatsapp/schedule-control                            pause {days|forever} · resume · skip {date?} · unskip
///                                                                   «الجدولة الموقوفة» (١٥ ديسمبر): resume_rows {when: next|now} · cancel_rows
///                                                                   ⇒ { item, rows: {released, expired, duplicate, cancelled, at} }؛ والبند held
/// و«تذكير الدين» يُعدّ بمعاينة الجدولة نفسها (GET schedule-debt-preview بتحديدها المحفوظ). خادمٌ أقدم بلا المسار ⇒ null (لا رمز).
class SchedulesSummaryApi {
  /// معرّف المدير: داخل نطاق شركةٍ في «كل الشركات» (١٣ ديسمبر — [SchedStore.zone]) ⇒ مدير تلك الشركة (الخادم يطابقه: adminParam/
  /// bodyAdmin) — مجهولٌ ⇒ null فلا يُرسل شيء؛ وإلّا معرّف الجلسة كما كان حرفاً.
  static Future<String?> _admin() async {
    final key = CompanyRoute.currentKey;
    if (key != null) return CompanyRoute.adminIdOf?.call(key);
    return AuthStorage.readAdminId();
  }

  /// الملخّص — null حين يتعذّر (أو خادمٌ أقدم).
  static Future<({List<SchedSummary> items, bool controls})?> load() async {
    final adminId = await _admin();
    if (adminId == null || adminId.isEmpty) return null;
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/whatsapp/schedules-summary/$adminId');
      final d = r.data ?? const {};
      if (r.statusCode != 200 || d['success'] != true || d['items'] is! List) return null;
      final items = <SchedSummary>[];
      for (final raw in d['items'] as List) {
        if (raw is! Map) continue;
        final s = schedFromJson(Map<String, dynamic>.from(raw));
        if (s != null) items.add(s);
      }
      return (items: items, controls: d['controls'] != false);
    } catch (e) {
      debugPrint('schedules-summary: $e');
      return null;
    }
  }

  /// «قرب الانتهاء»: العدّ لكلّ موعد ('YYYY-MM-DD HH:MM' ⇒ {count, noPhone, first}) — null حين يتعذّر (يُحسب عند التنفيذ).
  /// first: «بدون وقت» (٢١ ديسمبر) أوّل لحظةٍ قادمة في ذلك اليوم 'HH:MM' — null لـ«بوقت» أو لخادمٍ أقدم.
  static Future<Map<String, ({int count, int noPhone, String? first})>?> expiryCalendar() async {
    final adminId = await _admin();
    if (adminId == null || adminId.isEmpty) return null;
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/whatsapp/schedules-summary/$adminId/expiry-calendar',
        options: Options(receiveTimeout: const Duration(seconds: 60)),
      );
      final d = r.data ?? const {};
      if (r.statusCode != 200 || d['success'] != true || d['runs'] is! List) return null;
      final out = <String, ({int count, int noPhone, String? first})>{};
      for (final raw in d['runs'] as List) {
        if (raw is! Map) continue;
        final at = raw['at']?.toString();
        if (at == null) continue;
        final f = raw['first']?.toString();
        out[at] = (
          count: _int(raw['count']),
          noPhone: _int(raw['no_phone']),
          first: f != null && RegExp(r'^\d{2}:\d{2}$').hasMatch(f) ? f : null,
        );
      }
      return out;
    } catch (e) {
      debugPrint('schedules-summary/expiry-calendar: $e');
      return null;
    }
  }

  /// «تذكير الدين»: من يصله بتحديده المحفوظ (المعاينة نفسها التي بشاشة الجدولة) ⇒ (العدد، المدينون، بلا رقم، مجموع الدين).
  static Future<({int count, int audience, int missing, num? debtSum})?> debtAudience() async {
    final bundle = await WhatsAppApi.loadSchedulesBundle();
    if (bundle == null) return null;
    DebtFilter f = DebtFilter.none;
    for (final s in bundle.schedules) {
      if (s.scheduleType == 'debt_reminder') {
        final m = s.debtFilter;
        f = DebtFilter(
          minAgeDays: m['minAgeDays'],
          minAmount: m['minAmount'],
          maxAmount: m['maxAmount'],
          paidWithinDays: m['paidWithinDays'],
          paidMinPct: m['paidWithinDays'] != null ? m['paidMinPct'] : null,
        );
      }
    }
    final r = await WhatsAppApi.scheduleDebtPreview(f);
    final p = r.preview;
    if (p == null || p.pending) return null;
    return (count: p.count, audience: p.audience, missing: p.missing, debtSum: p.debtSum);
  }

  /// إجراء ⇒ البند بحالته الجديدة، أو رسالة الخادم.
  static Future<({SchedSummary? item, String? message})> control(String type, String action,
      {int? days, bool forever = false, String? date}) async {
    final adminId = await _admin();
    if (adminId == null || adminId.isEmpty) return (item: null, message: tl('لا توجد جلسة دخول'));
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('/api/whatsapp/schedule-control', data: {
        'adminId': adminId,
        'scheduleType': type,
        'action': action,
        if (days != null) 'days': days,
        if (forever) 'forever': true,
        if (date != null) 'date': date,
      });
      final d = r.data ?? const {};
      if (d['success'] == true && d['item'] is Map) {
        return (item: schedFromJson(Map<String, dynamic>.from(d['item'] as Map)), message: null);
      }
      return (item: null, message: d['message']?.toString() ?? tl('تعذّر الحفظ — أعد المحاولة'));
    } catch (e) {
      debugPrint('schedule-control: $e');
      return (item: null, message: tl('تعذّر الحفظ — أعد المحاولة'));
    }
  }

  /// «الجدولة الموقوفة»: resume_rows {when: next|now} · cancel_rows ⇒ البند الجديد ونتيجة الطابور، أو رسالة الخادم
  /// (NO_HELD_ROWS · NO_NEXT_RUN · WHEN_INVALID · HOLD_FAILED — عربيّةٌ كما هي).
  static Future<({SchedSummary? item, SchedRows? rows, String? message})> heldAction(String type, String action, {String? when}) async {
    final adminId = await _admin();
    if (adminId == null || adminId.isEmpty) return (item: null, rows: null, message: tl('لا توجد جلسة دخول'));
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('/api/whatsapp/schedule-control', data: {
        'adminId': adminId,
        'scheduleType': type,
        'action': action,
        if (when != null) 'when': when,
      });
      final d = r.data ?? const {};
      if (d['success'] == true && d['item'] is Map) {
        final rows = d['rows'] is Map ? Map<String, dynamic>.from(d['rows'] as Map) : null;
        return (
          item: schedFromJson(Map<String, dynamic>.from(d['item'] as Map)),
          rows: rows == null
              ? null
              : (released: _int(rows['released']), expired: _int(rows['expired']), duplicate: _int(rows['duplicate']), cancelled: _int(rows['cancelled'])),
          message: null,
        );
      }
      return (item: null, rows: null, message: d['message']?.toString() ?? tl('تعذّر الحفظ — أعد المحاولة'));
    } catch (e) {
      debugPrint('schedule-control held: $e');
      return (item: null, rows: null, message: tl('تعذّر الحفظ — أعد المحاولة'));
    }
  }

  /// «إيقاف»/«تشغيل» الجدولة — مسار التبديل القائم.
  static Future<({bool ok, String? message})> setEnabled(SchedKind kind, bool on) =>
      WhatsAppApi.toggleSchedule(scheduleType: kind == SchedKind.debt ? 'debt_reminder' : 'expiry_warning', isEnabled: on);

  /// نصّ قالب الجدولة المفعّل (أو null).
  static Future<String?> templateText(SchedKind kind) async {
    final list = await WhatsAppApi.loadTemplates();
    if (list == null) return null;
    final want = kind == SchedKind.debt ? 'debt_reminder' : 'expiry_warning';
    for (final t in list) {
      if (t.templateType == want && t.isActive) return t.messageContent;
    }
    return null;
  }
}

int _int(Object? v) => v is int ? v : (v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0);

/// «YYYY-MM-DD HH:MM» (بغداد = توقيت الهاتف) ⇒ DateTime محلّيّ.
DateTime? _wall(Object? v) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})(?:[ T](\d{2}):(\d{2}))?').firstMatch('${v ?? ''}');
  if (m == null) return null;
  return DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), int.parse(m[4] ?? '0'), int.parse(m[5] ?? '0'));
}

List<int> _ints(Object? v) => v is List ? [for (final x in v) if (int.tryParse('$x') != null) int.parse('$x')] : const [];

/// بند الخادم ⇒ [SchedSummary] (الأعداد تُملأ بعده من expiryCalendar/debtAudience).
@visibleForTesting
SchedSummary? schedFromJson(Map<String, dynamic> j) {
  final type = j['type']?.toString();
  final kind = type == 'debt_reminder' ? SchedKind.debt : (type == 'expiry_warning' ? SchedKind.expiry : null);
  if (kind == null) return null;
  final state = switch (j['state']?.toString()) {
    'off' => SchedState.off,
    'paused' => SchedState.paused,
    'skip' => SchedState.skipNext,
    _ => SchedState.on,
  };
  final hm = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch('${j['time'] ?? ''}');
  final monthly = j['mode'] == 'monthly';
  final last = j['last'] is Map ? Map<String, dynamic>.from(j['last'] as Map) : null;
  final week = j['week'] is Map ? Map<String, dynamic>.from(j['week'] as Map) : null;
  final lastAt = last == null ? null : _wall(last['at']);
  final held = j['held'] is Map ? Map<String, dynamic>.from(j['held'] as Map) : null;
  final heldN = held == null ? 0 : _int(held['count']);
  return SchedSummary(
    kind: kind,
    state: state,
    // «بدون وقت» (٢١ ديسمبر) — لـ«قرب الانتهاء» وحده؛ خادمٌ أقدم بلا الحقل ⇒ بوقت
    exact: kind == SchedKind.expiry && j['send_mode']?.toString() == 'exact',
    hour: hm == null ? 10 : int.parse(hm[1]!),
    minute: hm == null ? 0 : int.parse(hm[2]!),
    daysBefore: j['days_before'] == null ? null : _int(j['days_before']),
    weekDays: j['active_days'] is List ? _ints(j['active_days']) : const [0, 1, 2, 3, 4, 5, 6],
    monthDays: monthly ? _ints(j['month_days']) : const [],
    upcoming: [
      if (j['upcoming'] is List)
        for (final u in j['upcoming'] as List)
          if (u is Map && _wall(u['at']) != null)
            SchedDay(_wall(u['at'])!, null, paused: u['paused'] == true, skipped: u['skipped'] == true),
    ],
    last: lastAt == null ? null : SchedLast(at: lastAt, sent: _int(last!['sent']), failed: _int(last['failed'])),
    weekSent: week == null ? null : _int(week['sent']),
    weekFailed: week == null ? 0 : _int(week['failed']),
    pausedUntil: _wall(j['paused_until']),
    pausedForever: j['paused_forever'] == true,
    skipDate: _wall(j['skip_date']),
    held: heldN > 0
        ? SchedHeld(
            count: heldN,
            reason: '${held!['reason'] ?? 'edit'}',
            since: _wall(held['since']),
            until: _wall(held['until']),
            resumeAt: _wall(held['resume_at']),
          )
        : null,
  );
}
