import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'debt_cutoff_api.dart' show DcResult;

/// «مواعيد الإيقاف» (١٦ ديسمبر ٢٠٢٦ — الخادم server/debtCutoffPostpones.js): كلّ من له موعد إيقافٍ قائم بقائمةٍ واحدة (مهلة الدين و«إيقاف
/// بتاريخ» و«موعد التسديد»)، والتأجيل والإلغاء بسببٍ يُسجَّل باسم من فعله، وسجلّ كلّ مشترك، وتقرير التأجيلات.
///
/// المالك: «نقدر على اليوزر نأجل الإطفاء مالته نمدده يوم يومين، أو نلغيه» ثمّ «من يشوف التأجيل شنو سبب التأجيل كان ويا حركة سواها الموظف…
/// وبالتقارير نشوف هذا اليوزر كم عملية تأجيل صارت إليه».

int? _ms(Object? v) {
  if (v == null) return null;
  if (v is num) return v.toInt();
  final t = DateTime.tryParse(v.toString());
  return t?.millisecondsSinceEpoch;
}

num _num(Object? v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0;
int _int(Object? v) => _num(v).round();
String? _str(Object? v) {
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

/// سببٌ من أسباب التأجيل/الإلغاء — الخادم يرسلها (`reasons`)، وهذه نسختها حين لا يرسلها.
class DcReason {
  const DcReason(this.code, this.label);
  final String code;
  final String label;

  /// «أخرى» تحتاج ملاحظة.
  bool get needsNote => code == 'other';

  static List<DcReason> listFrom(Object? v) {
    final out = <DcReason>[
      if (v is List)
        for (final x in v)
          if (x is Map && _str(x['code']) != null) DcReason(_str(x['code'])!, _str(x['label']) ?? _str(x['code'])!),
    ];
    return out.isEmpty ? kDcReasons : out;
  }
}

const List<DcReason> kDcReasons = [
  DcReason('promise', 'وعد بالتسديد'),
  DcReason('partial', 'سدّد جزءاً'),
  DcReason('special', 'ظرف خاص'),
  DcReason('manager', 'بطلب المدير'),
  DcReason('other', 'أخرى'),
];

String? dcReasonLabel(String? code, [List<DcReason> reasons = kDcReasons]) {
  if (code == null) return null;
  for (final r in reasons) {
    if (r.code == code) return r.label;
  }
  return null;
}

/// حدود الموظّف: أقصى أيّامٍ للتأجيل الواحد، وأقصى تأجيلاتٍ للمشترك خلال ٣٠ يوماً (0 = بلا حدّ). المدير بلا حدود (null).
class DcLimits {
  const DcLimits({required this.maxDays, required this.per30d});
  final int maxDays;
  final int per30d;

  static DcLimits? fromJson(Object? v) {
    if (v is! Map) return null;
    final d = _int(v['max_days']);
    return DcLimits(maxDays: d <= 0 ? 3 : d, per30d: _int(v['per_30d']));
  }
}

/// قرارٌ واحد بسجلّ المشترك: تأجيلٌ أو إلغاء موعدٍ أو «لا يُوقَف».
class DcPostponeRow {
  const DcPostponeRow({
    required this.id,
    required this.sub,
    this.username,
    required this.source,
    this.refId,
    required this.action,
    this.fromMs,
    this.toMs,
    this.days,
    this.reason,
    this.reasonLabel,
    this.note,
    this.employeeId,
    this.by,
    this.atMs,
  });
  final int id;
  final String sub;
  final String? username;

  /// grace (مهلة الدين) · manual («إيقاف بتاريخ») · due («موعد التسديد»).
  final String source;
  final int? refId;

  /// postpone · cancel · exempt.
  final String action;
  final int? fromMs;
  final int? toMs;
  final int? days;
  final String? reason;
  final String? reasonLabel;
  final String? note;

  /// الموظّف الذي فعله (null = المدير).
  final int? employeeId;
  final String? by;
  final int? atMs;

  bool get byEmployee => employeeId != null;

  /// «وعد بالتسديد — يسدّد الخميس» أو «بلا سبب».
  String get why {
    final l = reasonLabel ?? dcReasonLabel(reason);
    final n = (note ?? '').trim();
    if (l == null) return n.isEmpty ? 'بلا سبب' : n;
    if (reason == 'other') return n.isEmpty ? l : n;
    return n.isEmpty ? l : '$l — $n';
  }

  static DcPostponeRow? fromJson(Object? v) {
    if (v is! Map || _str(v['sub']) == null) return null;
    return DcPostponeRow(
      id: _int(v['id']),
      sub: _str(v['sub'])!,
      username: _str(v['username']),
      source: _str(v['source']) ?? 'grace',
      refId: v['ref_id'] == null ? null : _int(v['ref_id']),
      action: _str(v['action']) ?? 'postpone',
      fromMs: _ms(v['from']),
      toMs: _ms(v['to']),
      days: v['days'] == null ? null : _int(v['days']),
      reason: _str(v['reason']),
      reasonLabel: _str(v['reason_label']),
      note: _str(v['note']),
      employeeId: v['employee_id'] == null ? null : _int(v['employee_id']),
      by: _str(v['by']),
      atMs: _ms(v['at']),
    );
  }
}

enum DcBucket { today, upcoming, disabled }

/// سطرٌ من «مواعيد الإيقاف».
class DcScheduleItem {
  const DcScheduleItem({
    required this.kind,
    required this.status,
    required this.bucket,
    required this.sub,
    this.username,
    this.idx,
    this.id,
    this.name,
    this.atMs,
    this.dueTotal,
    this.balance,
    this.postponedUntilMs,
    this.ruleName,
    this.small = false,
    this.exemptUntilMs,
    this.mode,
    this.warn = false,
    this.createdBy,
    this.dueAtMs,
    this.postpones30d = 0,
    this.lastPostpone,
  });

  /// grace (مهلة الدين) · manual («إيقاف بتاريخ») · due («موعد التسديد»).
  final String kind;

  /// مهلة الدين: due (انتهت مهلته) · warn (خلال يوم) · watch · disabled (أوقفناه)؛ المواعيد: pending.
  final String status;
  final DcBucket bucket;
  final String sub;
  final String? username;
  final String? idx;

  /// رقم الموعد (المواعيد وحدها).
  final int? id;
  final String? name;
  final int? atMs;
  final num? dueTotal;
  final num? balance;
  final int? postponedUntilMs;
  final String? ruleName;
  final bool small;
  final int? exemptUntilMs;

  /// مهلة الدين: ask (يسألك أوّل) · auto؛ المواعيد: disable (يُوقَف) · remind (تذكير فقط).
  final String? mode;
  final bool warn;
  final String? createdBy;
  final int? dueAtMs;
  final int postpones30d;
  final DcPostponeRow? lastPostpone;

  bool get isManual => kind != 'grace';
  bool get isGrace => kind == 'grace';
  bool get disabled => status == 'disabled';

  /// انتهت مهلته وينتظر قرارك (يسألك أوّل) أو الدورة (تلقائي).
  bool get overdue => isGrace && status == 'due';
  bool get postponed => postponedUntilMs != null && postponedUntilMs! > DateTime.now().millisecondsSinceEpoch;

  /// الدين المعروض: المستحقّ، أو رصيده المدين.
  num? get debt {
    if (dueTotal != null && dueTotal! > 0) return dueTotal;
    if (balance != null && balance! < 0) return -balance!;
    return dueTotal;
  }

  String get display => (name ?? '').trim().isNotEmpty ? name!.trim() : (username ?? sub);

  static DcScheduleItem? fromJson(Object? v) {
    if (v is! Map || _str(v['sub']) == null) return null;
    final b = switch (_str(v['bucket'])) { 'disabled' => DcBucket.disabled, 'upcoming' => DcBucket.upcoming, _ => DcBucket.today };
    final rule = v['rule'];
    return DcScheduleItem(
      kind: _str(v['kind']) ?? 'grace',
      status: _str(v['status']) ?? 'pending',
      bucket: b,
      sub: _str(v['sub'])!,
      username: _str(v['username']),
      idx: _str(v['idx']),
      id: v['id'] == null ? null : _int(v['id']),
      name: _str(v['name']),
      atMs: _ms(v['at']),
      dueTotal: v['due_total'] == null ? null : _num(v['due_total']),
      balance: v['balance'] == null ? null : _num(v['balance']),
      postponedUntilMs: _ms(v['postponed_until']),
      ruleName: rule is Map ? _str(rule['name']) : null,
      small: v['small'] == true,
      exemptUntilMs: _ms(v['exempt_until']),
      mode: _str(v['mode']),
      warn: v['warn'] == true,
      createdBy: _str(v['created_by']),
      dueAtMs: _ms(v['due_at']),
      postpones30d: _int(v['postpones_30d']),
      lastPostpone: DcPostponeRow.fromJson(v['last_postpone']),
    );
  }
}

class DcSchedule {
  const DcSchedule({
    required this.enabled,
    required this.mode,
    required this.items,
    required this.reasons,
    this.limits,
    this.windowDays = 30,
    this.routedWrites,
  });
  final bool enabled;
  final String? mode;
  final List<DcScheduleItem> items;
  final List<DcReason> reasons;
  final DcLimits? limits;
  final int windowDays;

  /// «كل الشركات» (١٧ ديسمبر — server/debtCutoffRoutes.js): للطلب الموجَّه وحده — هل تُقبل كتابته الآن (dc_routed)؛ null = عاديّ.
  final bool? routedWrites;

  int count(DcBucket b) => items.where((x) => x.bucket == b).length;

  static DcSchedule? fromJson(Object? v) {
    if (v is! Map || v['items'] is! List) return null;
    return DcSchedule(
      enabled: v['enabled'] != false,
      mode: _str(v['mode']),
      items: [for (final x in v['items'] as List) DcScheduleItem.fromJson(x)].whereType<DcScheduleItem>().toList(),
      reasons: DcReason.listFrom(v['reasons']),
      limits: DcLimits.fromJson(v['limits']),
      windowDays: v['window_days'] == null ? 30 : _int(v['window_days']),
      routedWrites: v['routed_writes'] is bool ? v['routed_writes'] as bool : null,
    );
  }
}

/// نتيجة التأجيل: كم تأجّل، وحتى متى (الأبعد)، ومن تُخطّي ولماذا (`clear` لا موعد له الآن، `disabled`، `mismatch`).
class DcPostponeOutcome {
  const DcPostponeOutcome({required this.postponed, this.untilMs, this.skipped = const []});
  final int postponed;
  final int? untilMs;
  final List<({String sub, String why})> skipped;
}

class DcPostponeHistory {
  const DcPostponeHistory({required this.items, required this.postpones30d, this.windowDays = 30});
  final List<DcPostponeRow> items;
  final int postpones30d;
  final int windowDays;
}

class DcReportSub {
  const DcReportSub({required this.sub, this.username, this.name, required this.count, required this.days, this.last});
  final String sub;
  final String? username;
  final String? name;
  final int count;
  final int days;
  final DcPostponeRow? last;

  String get display => (name ?? '').trim().isNotEmpty ? name!.trim() : (username ?? sub);
}

class DcPostponeReport {
  const DcPostponeReport({
    required this.fromMs,
    required this.toMs,
    required this.postpones,
    required this.subsCount,
    required this.days,
    required this.repeaters,
    required this.subs,
    required this.employees,
    required this.reasons,
    this.truncated = false,
  });
  final int fromMs;
  final int toMs;
  final int postpones;
  final int subsCount;
  final int days;

  /// مشتركون أُجّلوا ٣ مرّاتٍ فأكثر بالفترة.
  final int repeaters;
  final bool truncated;
  final List<DcReportSub> subs;
  final List<({int? employeeId, String? by, int count, int subs})> employees;
  final List<({String? reason, String? label, int count})> reasons;

  static DcPostponeReport? fromJson(Object? v) {
    if (v is! Map || v['summary'] is! Map) return null;
    final s = v['summary'] as Map;
    return DcPostponeReport(
      fromMs: _ms(v['from']) ?? 0,
      toMs: _ms(v['to']) ?? 0,
      postpones: _int(s['postpones']),
      subsCount: _int(s['subs']),
      days: _int(s['days']),
      repeaters: _int(s['repeaters']),
      truncated: s['truncated'] == true,
      subs: [
        if (v['subs'] is List)
          for (final x in v['subs'] as List)
            if (x is Map && _str(x['sub']) != null)
              DcReportSub(
                sub: _str(x['sub'])!,
                username: _str(x['username']),
                name: _str(x['name']),
                count: _int(x['count']),
                days: _int(x['days']),
                last: DcPostponeRow.fromJson(x['last']),
              ),
      ],
      employees: [
        if (v['employees'] is List)
          for (final x in v['employees'] as List)
            if (x is Map)
              (
                employeeId: x['employee_id'] == null ? null : _int(x['employee_id']),
                by: _str(x['by']),
                count: _int(x['count']),
                subs: _int(x['subs']),
              ),
      ],
      reasons: [
        if (v['reasons'] is List)
          for (final x in v['reasons'] as List)
            if (x is Map) (reason: _str(x['reason']), label: _str(x['label']), count: _int(x['count'])),
      ],
    );
  }
}

class DebtCutoffScheduleApi {
  DebtCutoffScheduleApi._();

  static const _base = '/api/v2/debt-cutoff';

  static DcResult<T> _fail<T>(Object e, String fallback) {
    if (e is DioException) {
      final body = e.response?.data;
      if (body is Map) return DcResult<T>(message: body['message']?.toString() ?? fallback, code: body['code']?.toString());
      return DcResult<T>(message: fallback);
    }
    if (!kReleaseMode) debugPrint('🔴 debt-cutoff schedule: $e');
    return DcResult<T>(message: fallback);
  }

  static DcResult<T> _refused<T>(Map body, String fallback) =>
      DcResult<T>(message: body['message']?.toString() ?? fallback, code: body['code']?.toString());

  /// كلّ مواعيد الإيقاف القائمة — [withRemind] ومعها «تذكير فقط».
  static Future<DcResult<DcSchedule>> upcoming({bool withRemind = false}) async {
    const fb = 'تعذّرت قراءة مواعيد الإيقاف';
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('$_base/upcoming', queryParameters: {if (withRemind) 'with': 'remind'});
      final b = r.data ?? const {};
      final s = DcSchedule.fromJson(b['data']);
      if (b['success'] != true || s == null) return _refused(b, fb);
      return DcResult(data: s);
    } catch (e) {
      return _fail(e, fb);
    }
  }

  /// تأجيل مشتركين (مهلة الدين) [days] يوماً من موعد كلٍّ — بسببه [reason] وملاحظته.
  /// [idx]/[username] («كل الشركات»، ١٧ ديسمبر): مشتركٌ واحد بنافذته — الخادم يطابق idx الجسم بالنافذة و[subs] بمفتاحه.
  static Future<DcResult<DcPostponeOutcome>> postpone(List<String> subs, int days,
      {required String reason, String? note, String? idx, String? username}) async {
    const fb = 'تعذّر التأجيل';
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('$_base/postpone', data: {
        'subs': subs,
        if (idx != null) 'idx': idx,
        if (idx != null && username != null) 'username': username,
        'days': days,
        'reason': reason,
        if ((note ?? '').trim().isNotEmpty) 'note': note!.trim(),
      });
      final b = r.data ?? const {};
      if (b['success'] != true || b['data'] is! Map) return _refused(b, fb);
      final d = b['data'] as Map;
      return DcResult(
        data: DcPostponeOutcome(
          postponed: _int(d['postponed']),
          untilMs: _ms(d['until']),
          skipped: [
            if (d['skipped'] is List)
              for (final x in d['skipped'] as List)
                if (x is Map && _str(x['sub']) != null) (sub: _str(x['sub'])!, why: _str(x['why']) ?? ''),
          ],
        ),
      );
    } catch (e) {
      return _fail(e, fb);
    }
  }

  /// تأجيل موعدٍ يدويّ أو موعد تسديد ⇒ موعده الجديد (ms).
  static Future<DcResult<int>> postponeManual(int id, int days, {required String reason, String? note}) async {
    const fb = 'تعذّر التأجيل';
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('$_base/manual/$id/postpone', data: {
        'days': days,
        'reason': reason,
        if ((note ?? '').trim().isNotEmpty) 'note': note!.trim(),
      });
      final b = r.data ?? const {};
      final item = b['item'];
      if (b['success'] != true || item is! Map) return _refused(b, fb);
      return DcResult(data: _ms(item['run_at']) ?? 0);
    } catch (e) {
      return _fail(e, fb);
    }
  }

  /// إلغاء موعدٍ يدويّ أو موعد تسديد بسببه.
  static Future<DcResult<bool>> cancelManual(int id, {required String reason, String? note}) async {
    const fb = 'تعذّر الإلغاء';
    try {
      final r = await ApiClient.dio.delete<Map<String, dynamic>>('$_base/manual/$id', queryParameters: {
        'reason': reason,
        if ((note ?? '').trim().isNotEmpty) 'note': note!.trim(),
      });
      final b = r.data ?? const {};
      if (b['success'] != true) return _refused(b, fb);
      return const DcResult(data: true);
    } catch (e) {
      return _fail(e, fb);
    }
  }

  /// سجلّ قرارات مشتركٍ واحد (الأحدث أوّلاً) وعدد تأجيلاته خلال ٣٠ يوماً.
  static Future<DcResult<DcPostponeHistory>> history({String? sub, String? idx, String? username}) async {
    const fb = 'تعذّرت قراءة السجلّ';
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('$_base/postpones', queryParameters: {
        if (sub != null) 'sub': sub,
        if (idx != null) 'idx': idx,
        if (username != null) 'username': username,
      });
      final b = r.data ?? const {};
      final d = b['data'];
      if (b['success'] != true || d is! Map || d['items'] is! List) return _refused(b, fb);
      return DcResult(
        data: DcPostponeHistory(
          items: [for (final x in d['items'] as List) DcPostponeRow.fromJson(x)].whereType<DcPostponeRow>().toList(),
          postpones30d: _int(d['postpones_30d']),
          windowDays: d['window_days'] == null ? 30 : _int(d['window_days']),
        ),
      );
    } catch (e) {
      return _fail(e, fb);
    }
  }

  /// تقرير التأجيلات بفترة ('YYYY-MM-DD' ببغداد) — [employeeIds] فلتر من أجّل، [reason] سببٌ واحد ('none' = بلا سبب).
  static Future<DcResult<DcPostponeReport>> report({String? from, String? to, List<int>? employeeIds, String? reason}) async {
    const fb = 'تعذّرت قراءة تقرير التأجيلات';
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('$_base/postpones/report', queryParameters: {
        if (from != null) 'from': from,
        if (to != null) 'to': to,
        if (employeeIds != null && employeeIds.isNotEmpty) 'employee_ids': employeeIds.join(','),
        if (reason != null) 'reason': reason,
      });
      final b = r.data ?? const {};
      final rep = DcPostponeReport.fromJson(b['data']);
      if (b['success'] != true || rep == null) return _refused(b, fb);
      return DcResult(data: rep);
    } catch (e) {
      return _fail(e, fb);
    }
  }
}
