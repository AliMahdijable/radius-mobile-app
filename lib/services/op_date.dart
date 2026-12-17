import 'package:flutter/foundation.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

import '../api/op_date_api.dart';
import '../core/util/server_time.dart';

/// «تاريخ العمليّة» (٥ ديسمبر ٢٠٢٦): تسديد/دين/رصيد/بيع بتاريخٍ سابق. الخادم (server/opDate.js) يقرّر ويرفض قبل أيّ كتابة
/// (المفتاح op_date للصفحة، صلاحيّة الموظّف subscribers.backdate، المدير ٣١ يوماً والموظّف ٧، فترة الرصيد المغلقة)؛ هنا القدرة
/// (GET /api/v2/op-date) والاختيار وop_at. اليوم والساعة بتوقيت بغداد دائماً (UTC+3 بلا توقيتٍ صيفيّ) — لا منطقة الهاتف.
/// جزءٌ مقفل من فترة رصيدٍ مغلقة: [from، to) — من بدايتها حتى لحظة إغلاقها (ما بعده مسموح: ربحٌ بعد الإغلاق). UTC.
@immutable
class OpClosedRange {
  const OpClosedRange(this.from, this.to);
  final DateTime from;
  final DateTime to;

  bool contains(DateTime at) => !at.isBefore(from) && at.isBefore(to);

  @override
  bool operator ==(Object other) => other is OpClosedRange && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

@immutable
class OpDateCap {
  const OpDateCap({required this.enabled, required this.can, required this.maxDays, this.closed = const []});

  /// مفعّلٌ للصفحة ⇒ يظهر الحقل (مقفلاً للموظّف بلا صلاحيّة).
  final bool enabled;

  /// يقدر هذا الفاعل على تاريخٍ سابق.
  final bool can;

  /// أقصى أيّامٍ للخلف (المدير ٣١، الموظّف ٧).
  final int maxDays;

  /// الأجزاء المقفلة من فترات الرصيد داخل المدى (الخادم يرفض ما يقع فيها — هنا يُقال قبل التأكيد ولا يُختار يومٌ مقفلٌ كلّه).
  final List<OpClosedRange> closed;

  static const off = OpDateCap(enabled: false, can: false, maxDays: 0);

  /// ردّ الخادم ⇒ القدرة؛ أيّ شكلٍ آخر = مطفأ (الحقل لا يظهر والعمليّة «الآن» كما كانت).
  /// «كل الشركات» (١٧ ديسمبر — الخادم moneyopts_routed): القدرة من ردٍّ موجَّه تُقبل حين يعلن خادم الشركة كتابتها الموجَّهة
  /// (routed_writes: true) وحده — وإلّا مطفأة (لا حقل). الردّ العاديّ كما كان حرفاً.
  static OpDateCap fromJson(Object? body, {bool routed = false}) {
    if (body is! Map || body['enabled'] != true) return off;
    if (routed && body['routed_writes'] != true) return off;
    final raw = body['maxDays'];
    final n = raw is num ? raw.floor() : int.tryParse('${raw ?? ''}') ?? 0;
    final can = body['can'] == true && n > 0;
    final closed = <OpClosedRange>[];
    final rawClosed = body['closed'];
    if (can && rawClosed is List) {
      for (final r in rawClosed) {
        if (r is! Map) continue;
        final from = r['from'] is String ? DateTime.tryParse(r['from'] as String) : null;
        final to = r['to'] is String ? DateTime.tryParse(r['to'] as String) : null;
        if (from != null && to != null && to.isAfter(from)) closed.add(OpClosedRange(from.toUtc(), to.toUtc()));
      }
      closed.sort((a, b) => a.from.compareTo(b.from));
    }
    return OpDateCap(enabled: true, can: can, maxDays: can ? (n > 31 ? 31 : n) : 0, closed: List.unmodifiable(closed));
  }

  @override
  bool operator ==(Object other) =>
      other is OpDateCap &&
      other.enabled == enabled &&
      other.can == can &&
      other.maxDays == maxDays &&
      listEquals(other.closed, closed);

  @override
  int get hashCode => Object.hash(enabled, can, maxDays, Object.hashAll(closed));
}

enum OpDateMode { now, yesterday, pick }

/// اختيار الوكيل: «الآن» (الافتراضيّ) · «أمس» (قبل ٢٤ ساعة) · «يومٌ آخر» (لحظةٌ بعينها).
@immutable
class OpDateChoice {
  const OpDateChoice._(this.mode, this.picked);

  static const now = OpDateChoice._(OpDateMode.now, null);
  static const yesterday = OpDateChoice._(OpDateMode.yesterday, null);
  factory OpDateChoice.pick(DateTime instant) => OpDateChoice._(OpDateMode.pick, instant.toUtc());

  final OpDateMode mode;

  /// لحظة «يومٌ آخر» (UTC).
  final DateTime? picked;

  /// لحظة العمليّة (UTC) أو null = الآن.
  DateTime? atOf(DateTime now) => switch (mode) {
        OpDateMode.now => null,
        OpDateMode.yesterday => now.toUtc().subtract(const Duration(days: 1)),
        OpDateMode.pick => picked,
      };

  @override
  bool operator ==(Object other) => other is OpDateChoice && other.mode == mode && other.picked == picked;

  @override
  int get hashCode => Object.hash(mode, picked);
}

enum OpDateProblem { future, tooOld, closed }

abstract final class OpDate {
  static final ValueNotifier<OpDateCap> cap = ValueNotifier<OpDateCap>(OpDateCap.off);

  static DateTime? _at;
  static Future<void>? _inflight;
  static int _gen = 0;

  /// يسأل الخادم — مرّةً كلّ ٦٠ث (شيت مالٍ يُفتح ⇒ يسأل)، والطلبات المتزامنة طلبٌ واحد. تعذّرٌ يُبقي ما كان.
  static Future<void> refresh({bool force = false}) {
    final at = _at;
    if (!force && at != null && DateTime.now().difference(at) < const Duration(seconds: 60)) return Future<void>.value();
    final f = _inflight;
    if (f != null) return f;
    final next = _fetch();
    _inflight = next;
    return next;
  }

  static Future<void> _fetch() async {
    final gen = _gen;
    try {
      final r = await OpDateApi.capability();
      if (gen != _gen || r == null) return; // جلسةٌ أخرى بدأت بينهما، أو تعذّرت القراءة
      cap.value = r;
      _at = DateTime.now();
    } finally {
      if (gen == _gen) _inflight = null;
    }
  }

  @visibleForTesting
  static void debugSet(OpDateCap c) {
    cap.value = c;
    _at = DateTime.now();
  }

  /// جلسةٌ جديدة (خروج/تبديل شركة): لا يرث أحدٌ قدرة سابقه.
  static void reset() {
    _gen++;
    _inflight = null;
    _at = null;
    cap.value = OpDateCap.off;
  }

  static const _baghdad = Duration(hours: 3);
  static const _dayMs = 86400000;

  /// هامش الحدّ الأقدم: تأخّر الطلب لا يجعله «أقدم من المسموح» عند الخادم.
  static const oldMargin = Duration(minutes: 10);

  /// ساعة بغداد الجداريّة للحظةٍ (حقول year…minute = بغداد).
  static DateTime baghdadWall(DateTime instant) => instant.toUtc().add(_baghdad);

  /// يومٌ وساعةٌ ببغداد ⇒ اللحظة (UTC).
  static DateTime fromBaghdadWall(int y, int m, int d, int h, int min) => DateTime.utc(y, m, d, h, min).subtract(_baghdad);

  /// op_at للطلب (ISO بالثواني، Z) أو null — «الآن» لا يُرسل شيئاً (الطلب كما كان حرفاً). الخادم لا يقبل أكثر من ٣ خانات كسور.
  static String? opAtOf(OpDateChoice c, {DateTime? now}) {
    final at = c.atOf(now ?? DateTime.now());
    if (at == null) return null;
    final s = (at.millisecondsSinceEpoch ~/ 1000) * 1000;
    return DateTime.fromMillisecondsSinceEpoch(s, isUtc: true).toIso8601String();
  }

  /// ما يمنع التأكيد قبل الخادم (الخادم يحكم أخيراً).
  static OpDateProblem? problemOf(OpDateChoice c, int maxDays, {DateTime? now, List<OpClosedRange> closed = const []}) {
    final n = (now ?? DateTime.now()).toUtc();
    final at = c.atOf(n);
    if (at == null) return null;
    if (at.isAfter(n.add(const Duration(minutes: 1)))) return OpDateProblem.future;
    if (n.difference(at) > Duration(milliseconds: maxDays * _dayMs) - oldMargin) return OpDateProblem.tooOld;
    if (closedAt(closed, at) != null) return OpDateProblem.closed;
    return null;
  }

  /// جاهزٌ للإرسال؟ — بلا قدرةٍ = «الآن» دائماً (لا op_at).
  static bool ready(OpDateCap cap, OpDateChoice c, {DateTime? now}) =>
      !cap.can || problemOf(c, cap.maxDays, now: now, closed: cap.closed) == null;

  /// الجزء المقفل الذي تقع فيه اللحظة (أحدثها بدايةً) أو null — بقاعدة الخادم نفسها [from، to).
  static OpClosedRange? closedAt(List<OpClosedRange> closed, DateTime at) {
    OpClosedRange? hit;
    for (final r in closed) {
      if (r.contains(at.toUtc())) hit = r;
    }
    return hit;
  }

  /// يومٌ ببغداد (حقول year/month/day) مقفلٌ كلّه؟ — لا يُختار بالتقويم (المقفل جزئيّاً يُختار، والساعة تُفحص بعده).
  static bool dayFullyClosed(List<OpClosedRange> closed, DateTime baghdadDay) {
    final start = fromBaghdadWall(baghdadDay.year, baghdadDay.month, baghdadDay.day, 0, 0);
    final end = start.add(const Duration(days: 1));
    return closed.any((r) => !r.from.isAfter(start) && !r.to.isBefore(end));
  }

  /// أقدم لحظةٍ يُعرض اختيارها.
  static DateTime earliest(int maxDays, {DateTime? now}) =>
      (now ?? DateTime.now()).toUtc().subtract(Duration(milliseconds: maxDays * _dayMs)).add(oldMargin);

  static String _two(int n) => n.toString().padLeft(2, '0');

  /// «2026/12/02» ببغداد — أرقامٌ لا اسم شهر (قاعدة المالك ١٦ نوفمبر).
  static String dayLabel(DateTime instant) {
    final b = baghdadWall(instant);
    return '${b.year}/${_two(b.month)}/${_two(b.day)}';
  }

  static List<String> get _weekdays =>
      [tl('الاثنين'), tl('الثلاثاء'), tl('الأربعاء'), tl('الخميس'), tl('الجمعة'), tl('السبت'), tl('الأحد')];

  /// «الجمعة 2026/12/04، 5:08 مساءً» ببغداد.
  static String label(DateTime instant) {
    final b = baghdadWall(instant);
    return '${_weekdays[b.weekday - 1]} ${dayLabel(instant)}، ${clock12Ar(b)}';
  }

  /// «2026/12/03، 4:10 مساءً» ببغداد — لحظة (إغلاق فترة) بلا اسم اليوم.
  static String momentLabel(DateTime instant) => '${dayLabel(instant)}، ${clock12Ar(baghdadWall(instant))}';

  /// لاحقة رسالة النجاح: « · بتاريخ 2026/12/02» أو '' (الآن).
  static String doneSuffix(String? opAt) {
    final t = opAt == null ? null : DateTime.tryParse(opAt);
    return t == null ? '' : ' · ${tl('بتاريخ {0}', [dayLabel(t)])}';
  }

  /// بيانات سطرٍ مؤرَّخ (action_data: op_backdated/entered_at/entered_by) ⇒ «مؤرَّخة · سُجّلت … بيد …» أو null.
  static String? backdatedNote(Map<String, dynamic>? data) {
    if (data == null || data['op_backdated'] != true) return null;
    final raw = data['entered_at'];
    final t = raw is String ? DateTime.tryParse(raw) : null;
    final byRaw = data['entered_by'];
    final by = byRaw is String && byRaw.trim().isNotEmpty ? byRaw.trim() : null;
    if (t == null) return tl('مؤرَّخة');
    final when = '${dayLabel(t)}، ${clock12Ar(baghdadWall(t))}';
    return by == null ? tl('مؤرَّخة · سُجّلت {0}', [when]) : tl('مؤرَّخة · سُجّلت {0} بيد {1}', [when, by]);
  }
}
