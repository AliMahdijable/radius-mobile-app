import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../core/util/arabic_text.dart' show latinDigits;
import 'api_client.dart';
import 'debt_cutoff_api.dart';
import 'package:rad_mysvcs/core/util/format.dart' show arCount;

/// «جدولة إيقاف المدينين» (٥ ديسمبر — المالك: «نضيف ميزة إيقاف المديونين المجدولة، يعني مثلا وكيل يحددها كل أسبوع، كل شهر، كل
/// تاريخ من شهر معين، كل يوم من تاريخ شهر، كل يوم من أسبوع. وهم يختار السكوب مالته… وأكثر من، أقل من»، ثمّ «تمام ابدي»).
///
/// القاعدة = متى (موعدٌ بساعة بغداد ١٠–١٩) + مَن (أنواع الدين، أكثر/أقلّ من، عمر أقدم دين) + شلون («يسألك أوّل» أو «تلقائي») +
/// رسالة تحذيرٍ قبلها اختياراً. الحساب كلّه بالخادم (server/debtCutoffCore.js + debtCutoff.js — `/api/v2/debt-cutoff/rules*`):
/// المطابقة، والموعد التالي، ووقت التحذير (لا ليلاً)، والتشغيل مرّةً واحدة، و«فات» إن مرّ الموعد والخادم متوقّف. هنا قراءةٌ وأزرار.

enum DcRuleKind { daily, weekdays, monthdays, range, once }

DcRuleKind? dcRuleKindOf(Object? v) {
  for (final k in DcRuleKind.values) {
    if (k.name == v) return k;
  }
  return null;
}

/// ساعات التشغيل المقبولة (server `RULE_HOUR_FROM`–`RULE_HOUR_TO`): التنفيذ نهاراً كالإيقاف التلقائيّ.
const int dcRuleHourFrom = 10;
const int dcRuleHourTo = 19;

/// وقت رسالة التحذير قبل التشغيل (server `WARN_HOURS`) — null = بلا تحذير.
const List<int?> dcRuleWarnChoices = [null, 3, 6, 12, 24, 48];

/// عمر أقدم دين (أيّام) — null = أيّ عمر.
const List<int?> dcRuleAgeChoices = [null, 7, 15, 30, 60, 90];

/// أقصى عدد قواعد للصفحة (server `MAX_RULES`).
const int dcRuleMax = 20;

/// أيّام الأسبوع بترتيب العراق (السبت أوّلاً) — الرقم كالخادم (0 = الأحد … 6 = السبت).
const List<(int, String)> dcWeekdays = [
  (6, 'السبت'),
  (0, 'الأحد'),
  (1, 'الإثنين'),
  (2, 'الثلاثاء'),
  (3, 'الأربعاء'),
  (4, 'الخميس'),
  (5, 'الجمعة'),
];

String dcWeekdayName(int d) => dcWeekdays.firstWhere((x) => x.$1 == d, orElse: () => (d, '$d')).$2;

/// بلا «ال» لسطر الموعد: «كلّ سبت وأربعاء».
const Map<int, String> _weekdayBare = {6: 'سبت', 0: 'أحد', 1: 'اثنين', 2: 'ثلاثاء', 3: 'أربعاء', 4: 'خميس', 5: 'جمعة'};

const Map<DcRuleKind, String> dcRuleKindLabel = {
  DcRuleKind.daily: 'كلّ يوم',
  DcRuleKind.weekdays: 'أيّام من الأسبوع',
  DcRuleKind.monthdays: 'تواريخ من الشهر',
  DcRuleKind.range: 'من يومٍ إلى يوم',
  DcRuleKind.once: 'مرّة واحدة',
};

int? _ms(Object? v) {
  if (v == null) return null;
  return DateTime.tryParse(v.toString())?.millisecondsSinceEpoch;
}

num _num(Object? v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0;

int _int(Object? v) => _num(v).round();

int? _intOrNull(Object? v) {
  if (v == null || v == '') return null;
  final n = v is num ? v : num.tryParse('$v');
  return n?.round();
}

num? _numOrNull(Object? v) {
  if (v == null || v == '') return null;
  return v is num ? v : num.tryParse('$v');
}

String? _str(Object? v) {
  final s = v?.toString().trim();
  return s == null || s.isEmpty ? null : s;
}

List<int> _ints(Object? v) => (v is List ? v : const []).map(_intOrNull).whereType<int>().toList();

/// متى تشتغل القاعدة.
class DcSchedule {
  const DcSchedule({required this.kind, required this.hour, this.days = const [], this.dates = const [], this.from, this.to, this.date});
  final DcRuleKind kind;
  final int hour;

  /// أيّام الأسبوع (0 = الأحد … 6 = السبت) — `weekdays`.
  final List<int> days;

  /// تواريخ الشهر ١–٣١ (ما بعد آخر الشهر ⇒ آخر يومٍ منه) — `monthdays`.
  final List<int> dates;

  /// المدى بكلّ شهر — `range`.
  final int? from;
  final int? to;

  /// YYYY-MM-DD — `once`.
  final String? date;

  static DcSchedule? fromJson(Object? v) {
    if (v is! Map) return null;
    final k = dcRuleKindOf(v['kind']);
    final h = _intOrNull(v['hour']);
    if (k == null || h == null) return null;
    return DcSchedule(kind: k, hour: h, days: _ints(v['days']), dates: _ints(v['dates']), from: _intOrNull(v['from']), to: _intOrNull(v['to']), date: _str(v['date']));
  }

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'hour': hour,
        if (kind == DcRuleKind.weekdays) 'days': days,
        if (kind == DcRuleKind.monthdays) 'dates': dates,
        if (kind == DcRuleKind.range) ...{'from': from, 'to': to},
        if (kind == DcRuleKind.once) 'date': date,
      };

  DcSchedule copyWith({DcRuleKind? kind, int? hour, List<int>? days, List<int>? dates, int? from, int? to, String? date}) => DcSchedule(
        kind: kind ?? this.kind,
        hour: hour ?? this.hour,
        days: days ?? this.days,
        dates: dates ?? this.dates,
        from: from ?? this.from,
        to: to ?? this.to,
        date: date ?? this.date,
      );

  /// ناقصٌ لا يُرسل (الخادم يرفضه بنصّه كذلك): يومٌ من الأسبوع، تاريخٌ من الشهر، «من» ≤ «إلى»، تاريخ المرّة.
  bool get complete => switch (kind) {
        DcRuleKind.daily => true,
        DcRuleKind.weekdays => days.isNotEmpty,
        DcRuleKind.monthdays => dates.isNotEmpty,
        DcRuleKind.range => from != null && to != null && from! <= to!,
        DcRuleKind.once => date != null,
      };
}

/// مَن تطفي القاعدة.
class DcRuleScope {
  const DcRuleScope({required this.cats, this.min, this.max, this.minAgeDays});
  final Set<DcCat> cats;

  /// «أكثر من» و«أقلّ من» على مجموع ديونه من الأنواع المختارة (شاملان) — null = بلا حدّ.
  final num? min;
  final num? max;

  /// أقدم دينٍ منها عمره هذا أو أكثر — null = أيّ عمر.
  final int? minAgeDays;

  static DcRuleScope fromJson(Object? v) {
    final m = v is Map ? v : const {};
    return DcRuleScope(
      cats: (m['cats'] is List ? m['cats'] as List : const []).map(dcCatOf).whereType<DcCat>().toSet(),
      min: _numOrNull(m['min']),
      max: _numOrNull(m['max']),
      minAgeDays: _intOrNull(m['min_age_days']),
    );
  }

  Map<String, dynamic> toJson() => {
        'cats': [for (final c in DcCat.values) if (cats.contains(c)) c.name],
        'min': min,
        'max': max,
        'min_age_days': minAgeDays,
      };

  bool get rangeOk => min == null || max == null || min! <= max!;
}

/// سطرٌ من سجلّ القاعدة: تشغيل · تحذير · فات · حُذفت.
class DcRuleRun {
  const DcRuleRun({
    required this.kind,
    this.plannedAtMs,
    this.atMs,
    this.matched = 0,
    this.amount = 0,
    this.disabled = 0,
    this.failed = 0,
    this.sent,
    this.mode,
  });

  /// `run` · `warn` · `missed` · `deleted`.
  final String kind;
  final int? plannedAtMs;
  final int? atMs;
  final int matched;
  final num amount;
  final int disabled;
  final int failed;

  /// التحذير: كم وصلته الرسالة.
  final int? sent;
  final String? mode;

  static DcRuleRun? fromJson(Object? v) {
    if (v is! Map) return null;
    final k = _str(v['kind']);
    if (k == null) return null;
    final d = v['detail'] is Map ? v['detail'] as Map : const {};
    return DcRuleRun(
      kind: k,
      plannedAtMs: _ms(v['planned_at']),
      atMs: _ms(v['at']),
      matched: _int(v['matched']),
      amount: _num(v['amount']),
      disabled: _int(v['disabled']),
      failed: _int(v['failed']),
      sent: _intOrNull(d['sent']),
      mode: _str(v['mode']) ?? _str(d['mode']),
    );
  }
}

class DcRule {
  const DcRule({
    required this.id,
    required this.name,
    required this.enabled,
    required this.mode,
    required this.schedule,
    required this.scope,
    this.warnHours,
    this.nextAtMs,
    this.warnAtMs,
    this.done = false,
    this.lastRunAtMs,
    this.lastResult,
    this.runs = const [],
  });
  final int id;
  final String name;

  /// شغّالة (لا «متوقّفة مؤقّتاً»).
  final bool enabled;

  /// `ask` («يسألك أوّل») أو `auto` («يطفي تلقائيّاً»).
  final String mode;
  final DcSchedule schedule;
  final DcRuleScope scope;
  final int? warnHours;

  /// موعدها التالي — null حين تكون متوقّفة أو انتهت.
  final int? nextAtMs;

  /// متى تخرج رسالة التحذير قبله (لا ليلاً — الخادم يقدّمها لآخر النهار قبله).
  final int? warnAtMs;

  /// «مرّة واحدة» واشتغلت.
  final bool done;
  final int? lastRunAtMs;
  final DcRuleRun? lastResult;
  final List<DcRuleRun> runs;

  bool get auto => mode == 'auto';

  static DcRule? fromJson(Object? v) {
    if (v is! Map) return null;
    final id = _intOrNull(v['id']);
    final s = DcSchedule.fromJson(v['schedule']);
    if (id == null || s == null) return null;
    return DcRule(
      id: id,
      name: _str(v['name']) ?? '',
      enabled: v['enabled'] == true,
      mode: v['mode'] == 'auto' ? 'auto' : 'ask',
      schedule: s,
      scope: DcRuleScope.fromJson(v['scope']),
      warnHours: _intOrNull(v['warn_hours']),
      nextAtMs: _ms(v['next_at']),
      warnAtMs: _ms(v['warn_at']),
      done: v['done'] == true,
      lastRunAtMs: _ms(v['last_run_at']),
      lastResult: DcRuleRun.fromJson(v['last_result']),
      runs: (v['runs'] is List ? v['runs'] as List : const []).map(DcRuleRun.fromJson).whereType<DcRuleRun>().toList(),
    );
  }

  /// جسم الحفظ.
  Map<String, dynamic> toBody() => {
        'name': name,
        'schedule': schedule.toJson(),
        'scope': scope.toJson(),
        'mode': mode,
        'warn_hours': warnHours,
      };
}

class DcRules {
  const DcRules({required this.rules, this.max = dcRuleMax});
  final List<DcRule> rules;
  final int max;

  static DcRules? fromJson(Object? v) {
    if (v is! Map || v['rules'] is! List) return null;
    return DcRules(
      rules: (v['rules'] as List).map(DcRule.fromJson).whereType<DcRule>().toList(),
      max: _intOrNull(v['max']) ?? dcRuleMax,
    );
  }

  /// أقرب تشغيلٍ قادم بين الشغّالة — للسطر في الصفحة.
  int? get nextAtMs {
    int? best;
    for (final r in rules) {
      final t = r.enabled ? r.nextAtMs : null;
      if (t != null && (best == null || t < best)) best = t;
    }
    return best;
  }

  int get active => rules.where((r) => r.enabled && r.nextAtMs != null).length;
}

/// مشتركٌ تطفيه القاعدة لو اشتغلت الآن (أكبرهم أوّلاً) — الاسم العربيّ ثمّ اليوزر كالقائمة.
class DcRuleHit {
  const DcRuleHit({required this.sub, this.username, this.name, required this.amount, this.oldestMs, this.cats = const []});
  final String sub;
  final String? username;
  final String? name;
  final num amount;
  final int? oldestMs;
  final List<DcCat> cats;

  static DcRuleHit? fromJson(Object? v) {
    if (v is! Map) return null;
    final sub = _str(v['sub']);
    if (sub == null) return null;
    return DcRuleHit(
      sub: sub,
      username: _str(v['username']),
      name: _str(v['name']),
      amount: _num(v['amount']),
      oldestMs: _ms(v['oldest']),
      cats: (v['cats'] is List ? v['cats'] as List : const []).map(dcCatOf).whereType<DcCat>().toList(),
    );
  }

  ({String title, String? user}) get who {
    final user = (username ?? sub).trim();
    final n = (name ?? '').trim();
    return n.isNotEmpty && n.toLowerCase() != user.toLowerCase() ? (title: n, user: user) : (title: user, user: null);
  }
}

/// المعاينة: كم مشتركٍ تطفي لو اشتغلت الآن وبكم، ومن استُبعد ولماذا، ومواعيدها القادمة.
class DcRulePreview {
  const DcRulePreview({
    required this.matched,
    required this.amount,
    this.exempt = 0,
    this.mismatch = 0,
    this.disabled = 0,
    this.postponed = 0,
    this.sample = const [],
    this.nextRuns = const [],
    this.warnAtMs,
    this.timeProblem,
    this.masterEnabled = true,
  });
  final int matched;
  final num amount;
  final int exempt;
  final int mismatch;
  final int disabled;
  final int postponed;
  final List<DcRuleHit> sample;
  final List<int> nextRuns;
  final int? warnAtMs;

  /// الموعد مضى أو أقرب من وقت التحذير (نصّ الخادم) — الحفظ يُرفض بالنصّ نفسه.
  final String? timeProblem;

  /// «إيقاف المدينين» مشغّلة؟ القواعد لا تشتغل وهي مطفأة.
  final bool masterEnabled;

  static DcRulePreview? fromJson(Object? v) {
    if (v is! Map) return null;
    final ex = v['excluded'] is Map ? v['excluded'] as Map : const {};
    return DcRulePreview(
      matched: _int(v['matched']),
      amount: _num(v['amount']),
      exempt: _int(ex['exempt']),
      mismatch: _int(ex['mismatch']),
      disabled: _int(ex['disabled']),
      postponed: _int(ex['postponed']),
      sample: (v['sample'] is List ? v['sample'] as List : const []).map(DcRuleHit.fromJson).whereType<DcRuleHit>().toList(),
      nextRuns: (v['next_runs'] is List ? v['next_runs'] as List : const []).map(_ms).whereType<int>().toList(),
      warnAtMs: _ms(v['warn_at']),
      timeProblem: _str(v['time_problem']),
      masterEnabled: v['master_enabled'] != false,
    );
  }

  int get excluded => exempt + mismatch + disabled + postponed;
}

// ─────────────────────────── نصوصٌ (نقيّة) ───────────────────────────

String _two(int n) => n.toString().padLeft(2, '0');

/// «10:00».
String dcHourLabel(int h) => '${_two(h)}:00';

/// «السبت 2026/12/06 · 10:00» بتوقيت بغداد.
String dcWhen(int? ms, {bool withDayName = true}) {
  if (ms == null) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).add(const Duration(hours: 3));
  final day = '${d.year}/${_two(d.month)}/${_two(d.day)}';
  final name = dcWeekdayName(d.weekday % 7);
  return '${withDayName ? '$name ' : ''}$day · ${_two(d.hour)}:${_two(d.minute)}';
}

String _list(List<String> xs) => xs.length <= 1 ? xs.join() : '${xs.sublist(0, xs.length - 1).join('، ')} و${xs.last}';

/// «كلّ يوم · 10:00» · «كلّ سبت وأحد · 10:00» · «يوم 1 و15 من كلّ شهر · 10:00» · «كلّ يوم من 5 إلى 10 بالشهر · 10:00» ·
/// «مرّة: 2026/12/31 · 10:00».
String dcScheduleText(DcSchedule s) {
  final h = dcHourLabel(s.hour);
  switch (s.kind) {
    case DcRuleKind.daily:
      return 'كلّ يوم · $h';
    case DcRuleKind.weekdays:
      final names = [for (final (d, _) in dcWeekdays) if (s.days.contains(d)) _weekdayBare[d]!];
      return names.length == 7 ? 'كلّ يوم · $h' : 'كلّ ${_list(names)} · $h';
    case DcRuleKind.monthdays:
      final ds = [...s.dates]..sort();
      return 'يوم ${_list([for (final d in ds) '$d'])} من كلّ شهر · $h';
    case DcRuleKind.range:
      return 'كلّ يومٍ من ${s.from} إلى ${s.to} من كلّ شهر · $h';
    case DcRuleKind.once:
      return 'مرّة واحدة: ${(s.date ?? '').replaceAll('-', '/')} · $h';
  }
}

/// «دين تفعيل + دين بيع مواد · أكثر من 30,000 · أقدم دين عمره 30 يوماً فأكثر».
String dcScopeText(DcRuleScope sc) {
  final parts = <String>[
    [for (final c in DcCat.values) if (sc.cats.contains(c)) dcCatLabel[c]!].join(' + '),
    if (sc.min != null && sc.max != null)
      'بين ${dcIqd(sc.min!)} و${dcIqd(sc.max!)}'
    else if (sc.min != null)
      'من ${dcIqd(sc.min!)} فأكثر'
    else if (sc.max != null)
      'حتى ${dcIqd(sc.max!)}',
    if (sc.minAgeDays != null) 'أقدم دين عمره ${arCount(sc.minAgeDays!, one: 'يوم', two: 'يومين', few: 'أيام', many: 'يوماً')} فأكثر',
  ];
  return parts.where((x) => x.isNotEmpty).join(' · ');
}

/// خيار التحذير على الرقاقة: «لا» · «3 ساعات» · «12 ساعة» · «يوم» · «يومان».
String dcWarnLabel(int? h) => switch (h) {
      null => 'لا',
      24 => 'يوم',
      48 => 'يومان',
      final n when n >= 3 && n <= 10 => '$n ساعات',
      final n => '$n ساعة',
    };

/// التحذير في جملة: «بيوم» · «بيومين» · «بـ3 ساعات» — null ⇒ ''.
String dcWarnBefore(int? h) => switch (h) {
      null => '',
      24 => 'بيوم',
      48 => 'بيومين',
      final n when n >= 3 && n <= 10 => 'بـ$n ساعات',
      final n => 'بـ$n ساعة',
    };

/// «يسألك أوّلاً · رسالة تحذير للمشترك قبلها بيوم».
String dcModeText(DcRule r) =>
    '${r.auto ? 'يوقف تلقائيّاً' : 'يسألك أوّلاً'}${r.warnHours != null ? ' · رسالة تحذير للمشترك قبلها ${dcWarnBefore(r.warnHours)}' : ''}';

/// سطر نتيجة تشغيل: «المستحقّون للإيقاف: 4 · IQD 185,000» · «أُوقف 2 من 3 (تعذّر 1)» · «لم تعمل في موعدها» · «رسائل التحذير: أُرسلت 2 من 3».
/// النصوص كلّها فصحى (المالك ٥ ديسمبر: «وكلمات خليها عربيه فصحه التنبيها والهنت الشرح»).
String dcRunText(DcRuleRun x) {
  switch (x.kind) {
    case 'missed':
      return 'لم تعمل في موعدها — ستعمل في موعدها القادم';
    case 'warn':
      return 'رسائل التحذير: أُرسلت ${x.sent ?? 0} من ${x.matched}';
    case 'deleted':
      return 'حُذفت';
    default:
      if (x.matched == 0) return 'لم يطابقها أحد';
      final base = x.mode == 'auto' || x.disabled > 0 || x.failed > 0
          ? 'أُوقف ${x.disabled} من ${x.matched}${x.failed > 0 ? ' (تعذّر ${x.failed})' : ''}'
          : 'المستحقّون للإيقاف: ${x.matched}';
      return '$base · ${dcIqd(x.amount)}';
  }
}

/// المبلغ يكتبه الوكيل: أرقامٌ لاتينيّة وحدها (العربيّة تُحوَّل)، بلا فواصل — فارغ ⇒ null.
num? dcParseAmount(String raw) {
  final t = latinDigits(raw).replaceAll(RegExp(r'[^0-9]'), '');
  if (t.isEmpty) return null;
  return num.tryParse(t);
}

// ─────────────────────────── الخادم ───────────────────────────

class DebtCutoffRulesApi {
  DebtCutoffRulesApi._();

  static const _base = '/api/v2/debt-cutoff/rules';

  static DcResult<T> _fail<T>(Object e, String fallback) {
    if (e is DioException) {
      final body = e.response?.data;
      if (body is Map) return DcResult<T>(message: body['message']?.toString() ?? fallback, code: body['code']?.toString());
      return DcResult<T>(message: fallback);
    }
    if (!kReleaseMode) debugPrint('🔴 debt-cutoff rules: $e');
    return DcResult<T>(message: fallback);
  }

  static DcResult<T> _refused<T>(Map body, String fallback) =>
      DcResult<T>(message: body['message']?.toString() ?? fallback, code: body['code']?.toString());

  static Future<DcResult<DcRules>> list() async {
    const fb = 'تعذّر جلب القواعد';
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(_base);
      final b = r.data ?? const {};
      final l = DcRules.fromJson(b['data']);
      if (b['success'] != true || l == null) return _refused(b, fb);
      return DcResult(data: l);
    } catch (e) {
      return _fail(e, fb);
    }
  }

  static Future<DcResult<DcRule>> _one(Future<Response<Map<String, dynamic>>> call, String fb) async {
    try {
      final r = await call;
      final b = r.data ?? const {};
      final x = DcRule.fromJson(b['data']);
      if (b['success'] != true || x == null) return _refused(b, fb);
      return DcResult(data: x);
    } catch (e) {
      return _fail(e, fb);
    }
  }

  static Future<DcResult<DcRule>> create(Map<String, dynamic> body) =>
      _one(ApiClient.dio.post<Map<String, dynamic>>(_base, data: body), 'تعذّر حفظ القاعدة');

  static Future<DcResult<DcRule>> update(int id, Map<String, dynamic> body) =>
      _one(ApiClient.dio.put<Map<String, dynamic>>('$_base/$id', data: body), 'تعذّر حفظ القاعدة');

  /// إيقافٌ مؤقّت ([on] false) أو استئناف — الاستئناف يحسب موعدها من الآن.
  static Future<DcResult<DcRule>> setEnabled(int id, bool on) =>
      _one(ApiClient.dio.put<Map<String, dynamic>>('$_base/$id', data: {'enabled': on}), on ? 'تعذّر تشغيل القاعدة' : 'تعذّر إيقاف القاعدة');

  /// الحذف ⇒ كم مشتركٍ معلَّقٍ بها خرج من «مستحقّ».
  static Future<DcResult<int>> delete(int id) async {
    const fb = 'تعذّر حذف القاعدة';
    try {
      final r = await ApiClient.dio.delete<Map<String, dynamic>>('$_base/$id');
      final b = r.data ?? const {};
      if (b['success'] != true) return _refused(b, fb);
      final d = b['data'];
      return DcResult(data: d is Map ? _int(d['dropped']) : 0);
    } catch (e) {
      return _fail(e, fb);
    }
  }

  static Future<DcResult<DcRulePreview>> preview(Map<String, dynamic> body) async {
    const fb = 'تعذّرت المعاينة';
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('$_base/preview', data: body);
      final b = r.data ?? const {};
      final p = DcRulePreview.fromJson(b['data']);
      if (b['success'] != true || p == null) return _refused(b, fb);
      return DcResult(data: p);
    } catch (e) {
      return _fail(e, fb);
    }
  }
}
