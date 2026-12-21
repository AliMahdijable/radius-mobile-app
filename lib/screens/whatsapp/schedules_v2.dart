import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/company_route.dart';
import '../../api/merged_dashboard_api.dart';
import '../../api/schedules_summary_api.dart';
import '../../core/util/format.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../services/merged_mode.dart';
import '../../services/permissions_service.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/company_tag.dart';
import '../desktop/desk_widgets.dart';
import 'whatsapp_schedules_screen.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «الرسائل المجدولة» (١٢–١٣ ديسمبر ٢٠٢٦؛ المالك: «مقترح اعداه تصميم جدوله الاشعارات واضافة هنت لجدوله تلقائي … بحيث يكدر يوكف او
/// يلغي الجدوله بشي احترافي»، ثمّ «الهنت كبير لو تخلي فد رمز ينقره ويفتحله بوب مودل من الاسفل»، ثمّ «تمام التصميم … وابدي»):
///   • رمزٌ صغير بجانب «واتساب متصل» بالرئيسيّة ⇒ ورقة الجدولتين: متى تخرج أوّل رسالة ولكم مشترك ⇒ ورقة إدارة كلٍّ منهما.
///   • ورقة الإدارة: الحالة، القادم بعدده (و«قرب الانتهاء» الأسبوع يوماً يوماً)، آخر تنفيذٍ بنتيجته، الرسالة كما تصل، ثمّ «ألغِ هذه المرّة»
///     و«أوقف مؤقّتاً» و«تعديل» و«إيقاف» آخراً.
///   • الشاشة (من «التواصل»): كرتٌ لكلّ جدولة بالقاعدة كلاماً وشارة الحالة والقادم وآخر مرّة؛ «تعديل» ⇒ شاشة الضبط القائمة.
/// الخادم server/scheduleControls.js (fffae4f8): الملخّص والتحكّم — والأعداد من expiry-calendar ومعاينة تذكير الدين.

enum SchedKind { expiry, debt }

enum SchedState { on, paused, skipNext, off }

/// موعدٌ قادم: وقته (بتوقيت بغداد = الهاتف) وكم مشتركاً يطابقه (null = لم يُعدّ بعد)، وموقوفٌ/ملغى.
class SchedDay {
  const SchedDay(this.at, this.count, {this.paused = false, this.skipped = false, this.first});
  final DateTime at;
  final int? count;
  final bool paused;
  final bool skipped;

  /// «بدون وقت» (٢١ ديسمبر): أوّل لحظةٍ قادمة في هذا اليوم 'HH:MM' (من العدّ) — null لـ«بوقت» أو قبل العدّ.
  final String? first;

  /// يُنفَّذ فعلاً (لا إيقاف ولا إلغاء).
  bool get runs => !paused && !skipped;
  SchedDay withCount(int? c) => SchedDay(at, c, paused: paused, skipped: skipped, first: first);
  SchedDay withCalendar(int? c, String? f) => SchedDay(at, c, paused: paused, skipped: skipped, first: f);
}

/// آخر تنفيذ: وقته وما أُرسل وما فشل.
class SchedLast {
  const SchedLast({required this.at, required this.sent, this.failed = 0});
  final DateTime at;
  final int sent;
  final int failed;
}

/// «الجدولة الموقوفة» (١٥ ديسمبر ٢٠٢٦ — الخادم server/scheduleHolds.js): رسائل الجدولة التي أوقفها تعديلها أو تعطيلها أو إيقافها
/// المؤقّت ولم تُستأنف بعد — المدير يعيدها بالموعد الجديد أو الآن، أو يلغيها. خادمٌ أقدم بلا الحقل ⇒ null فلا صندوق.
class SchedHeld {
  const SchedHeld({required this.count, required this.reason, this.since, this.until, this.resumeAt});
  final int count;

  /// edit · stop · pause
  final String reason;
  final DateTime? since;

  /// تُلغى وحدها بعده إن لم تُستأنف.
  final DateTime? until;

  /// «استئناف بالموعد الجديد» يعيدها لهذا الموعد — null: لا موعد قادم (الجدولة مطفأة).
  final DateTime? resumeAt;
}

class SchedSummary {
  const SchedSummary({
    required this.kind,
    required this.state,
    required this.hour,
    required this.minute,
    this.daysBefore,
    this.weekDays = const [0, 1, 2, 3, 4, 5, 6],
    this.monthDays = const [],
    this.upcoming = const [],
    this.last,
    this.weekSent,
    this.weekFailed = 0,
    this.debtors,
    this.noPhone,
    this.debtTotal,
    this.pausedUntil,
    this.pausedForever = false,
    this.skipDate,
    this.message,
    this.held,
    this.exact = false,
  });

  final SchedKind kind;
  final SchedState state;
  final int hour;
  final int minute;
  final int? daysBefore;

  /// 0 = الأحد … 6 = السبت (ترتيب الخادم).
  final List<int> weekDays;

  /// غير فارغة ⇒ شهريّة بهذه الأيّام.
  final List<int> monthDays;
  final List<SchedDay> upcoming;
  final SchedLast? last;
  final int? weekSent;
  final int weekFailed;

  /// «تذكير الدين»: المدينون كلّهم، ومن لا رقم له منهم، ومجموع ديونهم.
  final int? debtors;
  final int? noPhone;
  final num? debtTotal;
  final DateTime? pausedUntil;
  final bool pausedForever;
  final DateTime? skipDate;

  /// نصّ الرسالة كما تصل (مثال).
  final String? message;

  /// الموقوفة من هذه الجدولة، أو null.
  final SchedHeld? held;

  /// «قرب الانتهاء» بدون وقت (٢١ ديسمبر): كلّ مشترك قبل انتهائه بالضبط، كلّ يوم — مواعيده أيّام، وأوّل لحظةٍ في كلّ يوم [SchedDay.first].
  final bool exact;

  bool get monthly => monthDays.isNotEmpty;
  bool get counted => upcoming.any((d) => d.count != null);
  String get type => kind == SchedKind.debt ? 'debt_reminder' : 'expiry_warning';

  /// أوّل موعدٍ يُنفَّذ ويخرج فيه شيء — وقبل العدّ: أوّل موعدٍ يُنفَّذ.
  SchedDay? get firstSend {
    for (final d in upcoming) {
      if (d.runs && (d.count == null || d.count! > 0)) return d;
    }
    return null;
  }

  /// أوّل موعدٍ ملغى («ألغِ هذه المرّة»).
  SchedDay? get skipped {
    for (final d in upcoming) {
      if (d.skipped && !d.paused) return d;
    }
    return null;
  }

  SchedSummary copyWith({List<SchedDay>? upcoming, int? debtors, int? noPhone, num? debtTotal, String? message}) => SchedSummary(
        kind: kind,
        state: state,
        hour: hour,
        minute: minute,
        daysBefore: daysBefore,
        weekDays: weekDays,
        monthDays: monthDays,
        upcoming: upcoming ?? this.upcoming,
        last: last,
        weekSent: weekSent,
        weekFailed: weekFailed,
        debtors: debtors ?? this.debtors,
        noPhone: noPhone ?? this.noPhone,
        debtTotal: debtTotal ?? this.debtTotal,
        pausedUntil: pausedUntil,
        pausedForever: pausedForever,
        skipDate: skipDate,
        message: message ?? this.message,
        held: held,
        exact: exact,
      );

  /// بندٌ جديدٌ من الخادم بعد إجراء — يحمل أعداد هذا البند وصيغته (الأعداد بتاريخ الموعد).
  SchedSummary carryFrom(SchedSummary old) {
    final byAt = {for (final d in old.upcoming) d.at: d};
    return copyWith(
      upcoming: [for (final d in upcoming) d.withCalendar(byAt[d.at]?.count, byAt[d.at]?.first)],
      debtors: old.debtors,
      noPhone: old.noPhone,
      debtTotal: old.debtTotal,
      message: old.message,
    );
  }
}

/// جدولتا شركةٍ واحدة: ملخّص الخادم ثمّ الأعداد (تصل بعده). [key] null = الشركة المفتوحة (الوضع العاديّ كما كان حرفاً)، أو مفتاح
/// شركةٍ في «كل الشركات» (١٣ ديسمبر — المالك: «سوي الرسائل المجدولة لكل الشركات») ⇒ كلّ نداءاته بشركته ([zone]) ومعرّف مديرها.
class SchedStore {
  SchedStore(this.key);
  final String? key;

  final data = ValueNotifier<List<SchedSummary>?>(null);

  /// الخادم يعرف الإيقاف والإلغاء (عمودا الهجرة 182) — وإلّا تُقفل الأزرار.
  bool controls = true;
  bool loading = false;
  DateTime? _at;
  Future<void>? _inflight;

  /// نداءٌ يخصّ هذه الشركة: المفتوحة كما هو، وغيرها موجَّهٌ لها صراحةً.
  Future<T> zone<T>(Future<T> Function() f) => key == null ? f() : CompanyRoute.run(key!, f);

  void _reset() {
    data.value = null;
    controls = true;
    loading = false;
    _at = null;
    _inflight = null;
  }

  void clear() {
    data.value = null;
    _at = null;
  }

  /// الملخّص (قراءة القاعدة) ثمّ الأعداد — مرّةً لكلّ دقيقتين ما لم يُطلب طازجاً، وطلبٌ واحدٌ جارٍ.
  Future<void> refresh({bool fresh = false}) {
    if (!fresh && _at != null && DateTime.now().difference(_at!) < const Duration(minutes: 2)) return Future.value();
    return _inflight ??= _load().whenComplete(() => _inflight = null);
  }

  Future<void> _load() async {
    loading = true;
    try {
      final r = await zone(SchedulesSummaryApi.load);
      if (r == null) return;
      _at = DateTime.now();
      controls = r.controls;
      // الأعداد السابقة تبقى حتى تصل الجديدة (لا رقمٌ يختفي ثمّ يعود)
      final old = {for (final s in data.value ?? const <SchedSummary>[]) s.kind: s};
      data.value = [for (final s in r.items) old[s.kind] == null ? s : s.carryFrom(old[s.kind]!)];
      await _counts(r.items);
    } finally {
      loading = false;
    }
  }

  Future<void> _counts(List<SchedSummary> items) async {
    final kinds = {for (final s in items) if (s.state != SchedState.off) s.kind};
    await Future.wait([
      if (kinds.contains(SchedKind.expiry))
        zone(SchedulesSummaryApi.expiryCalendar).then((cal) {
          if (cal == null) return;
          _patch(SchedKind.expiry, (s) => s.copyWith(upcoming: [
                for (final d in s.upcoming) d.withCalendar(cal[SchedHintState._key(d.at)]?.count, cal[SchedHintState._key(d.at)]?.first),
              ]));
        }),
      if (kinds.contains(SchedKind.debt))
        zone(SchedulesSummaryApi.debtAudience).then((a) {
          if (a == null) return;
          _patch(SchedKind.debt, (s) => s.copyWith(
                // الموعد القادم يصله من يطابق الآن (المعاينة نفسها) — ما بعده يُحسب عند تنفيذه
                upcoming: [for (var i = 0; i < s.upcoming.length; i++) i == SchedHintState._firstRun(s) ? s.upcoming[i].withCount(a.count) : s.upcoming[i]],
                debtors: a.audience,
                noPhone: a.missing,
                debtTotal: a.debtSum,
              ));
        }),
      for (final k in kinds)
        zone(() => SchedulesSummaryApi.templateText(k)).then((t) {
          if (t != null) _patch(k, (s) => s.copyWith(message: t));
        }),
    ]);
  }

  void _patch(SchedKind kind, SchedSummary Function(SchedSummary) f) {
    final list = data.value;
    if (list == null) return;
    data.value = [for (final s in list) s.kind == kind ? f(s) : s];
  }

  /// بندٌ عائدٌ من إجراء.
  void put(SchedSummary item) {
    final list = data.value ?? const <SchedSummary>[];
    final old = list.where((s) => s.kind == item.kind).firstOrNull;
    final next = old == null ? item : item.carryFrom(old);
    data.value = [for (final s in list) s.kind == item.kind ? next : s, if (old == null) next];
  }

  /// ما يعمل منها (ليس مطفأً).
  List<SchedSummary> get running => [for (final s in data.value ?? const <SchedSummary>[]) if (s.state != SchedState.off) s];
}

/// مصدر الرمز والأوراق والشاشة. الوضع العاديّ: [open] وحده (واجهة الأمس نفسها: [data] و[refresh] و[put]…). «كل الشركات»: مخزنٌ لكلّ
/// شركة ([of]) — [merged] ينبض بأيّ تغيّرٍ فيها، و[refreshMerged] يقرأ ملخّص كلّ شركةٍ بشركتها.
class SchedHintState {
  static final SchedStore open = SchedStore(null);
  static ValueNotifier<List<SchedSummary>?> get data => open.data;
  static bool get controls => open.controls;
  static set controls(bool v) => open.controls = v;
  static bool get loading => open.loading;

  /// الساعة (بتوقيت الهاتف = بغداد) — تُحقن في الاختبار.
  static DateTime Function() clock = DateTime.now;

  static final Map<String, SchedStore> _cos = {};

  /// «كل الشركات»: الشركات المعروضة بترتيبها، وينبض بأيّ تغيّرٍ في بياناتها (الرمز والورقة والشاشة تستمع له).
  static final merged = ValueNotifier<List<String>>(const []);

  static SchedStore of(String? key) {
    if (key == null) return open;
    return _cos.putIfAbsent(key, () {
      final st = SchedStore(key);
      st.data.addListener(_bump);
      return st;
    });
  }

  static void _bump() => merged.value = [...merged.value];

  /// مخازن الشركات المعروضة بترتيبها.
  static List<SchedStore> get companies => [for (final k in merged.value) of(k)];

  static void reset() {
    open._reset();
    for (final st in _cos.values) {
      st.data.removeListener(_bump);
    }
    _cos.clear();
    merged.value = const [];
    clock = DateTime.now;
  }

  static void clear() {
    open.clear();
    for (final st in _cos.values) {
      st.clear();
    }
    merged.value = const [];
  }

  static Future<void> refresh({bool fresh = false}) => open.refresh(fresh: fresh);

  /// «كل الشركات»: الشركات التي تُقرأ جدولاتها — المحسوبة في الرئيسيّة (بلا مكرّر المدير نفسه)، وللموظّف بلا صفحةٍ ليس له فيها أيّ
  /// صلاحيّة واتساب. مصدرٌ واحد للرئيسيّة والورقة والشاشة (تُفتح من «التواصل» قبل الرئيسيّة أيضاً).
  static List<String> mergedKeys() => [
        for (final c in MergedDashboardApi.countable())
          if (MergedMode.pagePermAny(c.key, MergedDashboardApi.waKeys) != false) c.key,
      ];

  /// «كل الشركات»: ملخّص كلّ شركةٍ من [keys] بشركتها (ما خرج من القائمة يُنسى). تعذُّر شركةٍ لا يُسقط غيرها.
  static Future<void> refreshMerged(List<String> keys, {bool fresh = false}) async {
    for (final k in _cos.keys.where((k) => !keys.contains(k)).toList()) {
      _cos.remove(k)?.data.removeListener(_bump);
    }
    merged.value = [...keys];
    await Future.wait([for (final k in keys) of(k).refresh(fresh: fresh).catchError((Object _) {})]);
  }

  static int _firstRun(SchedSummary s) => s.upcoming.indexWhere((d) => d.runs);

  static String _key(DateTime d) => '${d.year}-${_pad(d.month)}-${_pad(d.day)} ${_pad(d.hour)}:${_pad(d.minute)}';

  static void put(SchedSummary item) => open.put(item);
}

/* ───────────────────────── النصوص ───────────────────────── */

const _dayNames = ['الأحد', 'الإثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'];
const _dayShort = ['أحد', 'إثنين', 'ثلاثاء', 'أربعاء', 'خميس', 'جمعة', 'سبت'];

String _pad(int n) => n.toString().padLeft(2, '0');
String _dayName(DateTime d) => tl(_dayNames[d.weekday % 7]);

/// مسافةٌ لا يُكسر عندها السطر: «53 مشتركاً» و«9:00 صباحاً» تبقى كلٌّ منها على سطرٍ واحد.
String _nb(String s) => s.replaceAll(' ', ' ');

/// «9:00 صباحاً» · «4:00 مساءً» · «12:00 ظهراً» · «12:00 منتصف الليل»
String schedClock(int h, int m) {
  if (h == 0 && m == 0) return _nb(tl('12:00 منتصف الليل'));
  if (h == 12 && m == 0) return _nb(tl('12:00 ظهراً'));
  final h12 = h % 12 == 0 ? 12 : h % 12;
  final hm = '$h12:${_pad(m)}';
  return _nb(h < 12 ? tl('{0} صباحاً', [hm]) : tl('{0} مساءً', [hm]));
}

String _date(DateTime d) => '${d.year}/${d.month}/${d.day}';

int _daysFrom(DateTime now, DateTime at) =>
    DateTime(at.year, at.month, at.day).difference(DateTime(now.year, now.month, now.day)).inDays;

/// «اليوم 4:00 مساءً» · «غداً 9:00 صباحاً» · «الثلاثاء 9:00 صباحاً» (خلال الأسبوع) · «2026/11/15، 9:00 صباحاً»
String schedWhen(DateTime at, DateTime now) {
  final diff = _daysFrom(now, at);
  final c = schedClock(at.hour, at.minute);
  if (diff == 0) return tl('اليوم {0}', [c]);
  if (diff == 1) return tl('غداً {0}', [c]);
  if (diff == -1) return tl('أمس {0}', [c]);
  if (diff > 1 && diff < 7) return '${_dayName(at)} $c';
  return '${_date(at)}، $c';
}

/// «غداً» · «الثلاثاء» · «2026/12/22» — اليوم وحده.
String schedDay(DateTime at, DateTime now) {
  final diff = _daysFrom(now, at);
  if (diff == 0) return tl('اليوم');
  if (diff == 1) return tl('غداً');
  if (diff > 1 && diff < 7) return _dayName(at);
  return _date(at);
}

/// «لمشتركٍ واحد» · «لمشتركَين» · «لـ5 مشتركين» · «لـ53 مشتركاً»
String schedForSubs(int n) {
  if (n == 1) return _nb(tl('لمشتركٍ واحد'));
  if (n == 2) return tl('لمشتركَين');
  return tl('لـ{0}', [_nb(arCount(n, one: tl('مشترك'), two: '', few: tl('مشتركين'), many: tl('مشتركاً')))]);
}

String _subsCount(int n) => _nb(arCount(n, one: tl('مشترك'), two: tl('مشتركان'), few: tl('مشتركين'), many: tl('مشتركاً')));

/// «رسالة» · «رسالتان» · «5 رسائل» · «49 رسالة»
String schedMessages(int n) => _nb(arCount(n, one: tl('رسالة'), two: tl('رسالتان'), few: tl('رسائل'), many: tl('رسالة')));

String schedTitle(SchedKind k) => k == SchedKind.debt ? tl('تذكير الدين') : tl('قرب انتهاء الاشتراك');
IconData schedIcon(SchedKind k) => k == SchedKind.debt ? LucideIcons.bellRing300 : LucideIcons.alarmClock300;

/// لون الجدولة — كهرمانيّ كتذكيرات «حالة الرسائل» و«المدينون»/«قاربوا الانتهاء» بالرئيسيّة.
Color schedColor(SchedKind k) => AppColors.warning;

/// نتيجة «استئناف»/«إلغاء» الموقوفة من الخادم: ما عاد، وما سقط (فات موعده / للمشترك أحدث منه)، وما أُلغي.
typedef SchedRows = ({int released, int expired, int duplicate, int cancelled});

/// لماذا أُوقفت الرسائل.
String schedHeldWhy(String reason) => switch (reason) {
      'stop' => tl('أُوقفت حين عطّلت الجدولة'),
      'pause' => tl('أُوقفت مع الإيقاف المؤقّت'),
      _ => tl('أُوقفت حين عدّلت الجدولة'),
    };

/// سطر التنبيه بعد الاستئناف أو الإلغاء (الفعل قبل العدد: «عادت رسالتان»).
String schedHeldDone(SchedRows? r, {required bool cancel}) {
  if (r == null) return cancel ? tl('أُلغيت الرسائل الموقوفة') : tl('عادت الرسائل إلى الطابور');
  if (cancel) return tl('أُلغيت {0}', [schedMessages(r.cancelled)]);
  final dropped = r.expired + r.duplicate;
  final back = r.released > 0 ? tl('عادت {0} إلى الطابور', [schedMessages(r.released)]) : null;
  final gone = dropped > 0 ? tl('سقطت {0}: فات موعدها أو للمشترك أحدث منها', [schedMessages(dropped)]) : null;
  if (back != null && gone != null) return '$back، و$gone';
  return back ?? gone ?? tl('لا رسائل موقوفة');
}

String _listAr(List<String> names) {
  if (names.length <= 1) return names.join();
  return '${names.sublist(0, names.length - 1).join('، ')} و${names.last}';
}

/// القاعدة بالكلام: «كلّ يوم 4:00 مساءً» · «يوم 15 من كلّ شهر، 9:00 صباحاً» · «الأحد والخميس 6:00 مساءً»
String schedRule(SchedSummary s) {
  if (s.exact) return tl('بدون وقت: في ساعة انتهاء كلّ مشترك');
  final c = schedClock(s.hour, s.minute);
  if (s.monthly) return tl('يوم {0} من كلّ شهر، {1}', [_listAr([for (final d in s.monthDays) d >= 31 ? tl('آخر الشهر') : '$d']), c]);
  if (s.weekDays.length >= 7) return tl('كلّ يوم {0}', [c]);
  return '${_listAr([for (final d in [...s.weekDays]..sort()) tl(_dayNames[d % 7])])} $c';
}

/// لمن تصل: «لمن ينتهي اشتراكه بعد 3 أيام» · «لكلّ من عليه دين»
String schedWho(SchedSummary s) =>
    s.kind == SchedKind.debt ? tl('لكلّ من عليه دين') : tl('لمن ينتهي اشتراكه بعد {0}', [arDays(s.daysBefore ?? 3)]);

/// «موقوفٌ حتى …» بالوقت، أو «حتى تعيده».
String _pausedText(SchedSummary s, DateTime now) =>
    s.pausedForever || s.pausedUntil == null ? tl('موقوف حتى تعيده') : tl('موقوف حتى {0}', [schedWhen(s.pausedUntil!, now)]);

/// شارة الحالة: النصّ ولونه — اللون للحالة وحدها.
(String, Color) schedStateLook(SchedSummary s, DateTime now) => switch (s.state) {
      SchedState.on => (tl('يعمل'), AppColors.success),
      SchedState.paused => (_pausedText(s, now), AppColors.warning),
      SchedState.skipNext => (tl('ملغى {0}', [schedDay((s.skipped ?? s.firstSend)?.at ?? now, now)]), AppColors.warning),
      SchedState.off => (tl('مطفأ'), AppColors.textLow),
    };

/// سطر الورقة والكرت: متى تخرج أوّل رسالة ولكم مشترك.
String schedHintLine(SchedSummary s, DateTime now) {
  switch (s.state) {
    case SchedState.paused:
      return _pausedText(s, now);
    case SchedState.off:
      return tl('مطفأ');
    case SchedState.on:
    case SchedState.skipNext:
      break;
  }
  final f = s.firstSend;
  // «بدون وقت» قبل العدّ: القاعدة نفسها (لا «اليوم» وحده)
  if (s.exact && !s.counted) return tl('كلّ يوم في ساعة انتهاء كلّ مشترك');
  if (f == null) return s.counted ? tl('لا أحد يطابقه خلال الأسبوع القادم') : tl('لا موعد قادم');
  final when = s.exact ? schedExactWhen(f, now) : schedWhen(f.at, now);
  final line = f.count == null ? when : '$when · ${schedForSubs(f.count!)}';
  final sk = s.skipped;
  return sk == null ? line : tl('ملغى {0} — بعده {1}', [schedDay(sk.at, now), line]);
}

/// «بدون وقت»: اليوم ومن أيّ ساعة — «اليوم من 2:30 مساءً» (قبل العدّ: اليوم وحده).
String schedExactWhen(SchedDay d, DateTime now) {
  final m = d.first == null ? null : RegExp(r'^(\d{2}):(\d{2})$').firstMatch(d.first!);
  final day = schedDay(d.at, now);
  if (m == null) return day;
  return tl('{0} من {1}', [day, schedClock(int.parse(m[1]!), int.parse(m[2]!))]);
}

bool get _canManage => Perms.has('whatsapp.schedules');

/// صلاحيّة «الجدولة» لشركة [key] («كل الشركات»: صلاحيّات تلك الصفحة للموظّف؛ المالك كلّها) — null = المفتوحة كما كان.
bool _canManageAt(String? key) => key == null ? _canManage : MergedMode.can(key, 'whatsapp.schedules');

/// نصّ القالب بقيمٍ مثاليّة («الرسالة كما تصل — مثال»): الاسم والباقة والسعر، والانتهاء والأيّام الباقية من موعده القادم.
String schedSample(SchedSummary s, String text) {
  final first = s.firstSend?.at ?? SchedHintState.clock();
  final daysLeft = s.kind == SchedKind.expiry ? (s.daysBefore ?? 3) : 5;
  final exp = first.add(Duration(days: daysLeft));
  final debt = s.kind == SchedKind.debt ? '50,000 IQD' : '0';
  final vars = <String, String>{
    '{firstname}': tl('أحمد'),
    '{subscriber_name}': tl('أحمد'),
    '{lastname}': '',
    '{username}': 'ahmed',
    '{package_name}': 'Fiber 35',
    '{sas_package_name}': 'Fiber 35',
    '{package_price}': '35,000 IQD',
    '{discounted_price}': '35,000 IQD',
    '{expiry_date}': _date(exp),
    '{expiration_date}': _date(exp),
    '{days_remaining}': '$daysLeft',
    '{remaining_days}': '$daysLeft',
    '{debt_amount}': debt,
    '{has_debt}': s.kind == SchedKind.debt ? tl('نعم') : tl('لا'),
  };
  var out = text;
  vars.forEach((k, v) => out = out.replaceAll(k, v));
  return out;
}

void _snack(BuildContext context, String text, {bool error = false}) {
  final m = ScaffoldMessenger.maybeOf(context);
  m?.showSnackBar(SnackBar(
    content: Text(text),
    backgroundColor: error ? AppColors.error : AppColors.brand,
    behavior: SnackBarBehavior.floating,
  ));
}

/* ───────────────────────── قطع مشتركة ───────────────────────── */

class _Dot extends StatelessWidget {
  const _Dot(this.color);
  final Color color;

  @override
  Widget build(BuildContext context) =>
      Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
}

/// شارة الحالة: نقطةٌ ونصّ بلون الحالة على خلفيّةٍ خفيفة منه.
class SchedStatePill extends StatelessWidget {
  const SchedStatePill({super.key, required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.sm + 2, vertical: Sp.xs),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(R.pill)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Dot(color),
          const SizedBox(width: Sp.x6),
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.microBold(color: color)),
          ),
        ],
      ),
    );
  }
}

/// كتلةٌ بعنوانٍ صغير فوقها.
class _Block extends StatelessWidget {
  const _Block({required this.title, required this.child, this.keyName});
  final String title;
  final Widget child;
  final String? keyName;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: keyName == null ? null : ValueKey<String>(keyName!),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: Sp.x6, right: Sp.xxs, left: Sp.xxs),
          child: Text(title, style: AppType.labelBold(color: AppColors.textMid)),
        ),
        Container(
          padding: const EdgeInsets.all(Sp.md),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: AppColors.border),
          ),
          child: child,
        ),
      ],
    );
  }
}

/* ───────────────────────── ١) رمز الرئيسيّة + ورقته ───────────────────────── */

/// رمزٌ صغير بجانب «واتساب متصل» بالرئيسيّة: رمز الجدولة وعدد ما يعمل — الضغطة تفتح ورقة الرسائل المجدولة من الأسفل.
class ScheduledChip extends StatelessWidget {
  const ScheduledChip({super.key});

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    // «كل الشركات» (١٣ ديسمبر): ما يعمل من جدولات الشركات كلّها، كلٌّ بشركته
    return ValueListenableBuilder<bool>(
      valueListenable: MergedMode.active,
      builder: (context, merged, _) => merged
          ? ValueListenableBuilder<List<String>>(
              valueListenable: SchedHintState.merged,
              builder: (context, _, __) => _chip(context, [for (final st in SchedHintState.companies) ...st.running]),
            )
          : ValueListenableBuilder<List<SchedSummary>?>(
              valueListenable: SchedHintState.data,
              builder: (context, list, _) => _chip(context, [for (final s in list ?? const <SchedSummary>[]) if (s.state != SchedState.off) s]),
            ),
    );
  }

  Widget _chip(BuildContext context, List<SchedSummary> shown) {
        if (shown.isEmpty) return const SizedBox.shrink();
        final held = shown.any((s) => s.state == SchedState.paused || s.state == SchedState.skipNext);
        return Padding(
          padding: const EdgeInsetsDirectional.only(end: 6),
          child: Semantics(
            button: true,
            label: tl('الرسائل المجدولة'),
            child: GestureDetector(
              key: const ValueKey('sched-chip'),
              behavior: HitTestBehavior.opaque,
              onTap: () => showScheduledListSheet(context),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.surfaceInput,
                  borderRadius: BorderRadius.circular(R.pill),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(LucideIcons.calendarClock300, size: 13, color: held ? AppColors.warning : AppColors.textMid),
                    const SizedBox(width: 5),
                    Text('${shown.length}', style: AppType.microBold(color: AppColors.textHi)),
                  ],
                ),
              ),
            ),
          ),
        );
  }
}

/// ورقة «الرسائل المجدولة»: سطرٌ لكلّ جدولة (متى تخرج أوّل رسالة ولكم مشترك) — السطر يفتح ورقة إدارتها. «كل الشركات» ⇒ قسمٌ لكلّ
/// شركةٍ باسمها، وسطرها يفتح ورقة إدارتها بشركتها.
Future<void> showScheduledListSheet(BuildContext context) {
  final merged = MergedMode.active.value;
  if (merged) {
    unawaited(SchedHintState.refreshMerged(SchedHintState.mergedKeys()));
  } else {
    unawaited(SchedHintState.refresh());
  }
  return showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (ctx) => DesignSheet(
      key: const ValueKey('sched-list-sheet'),
      header: SheetHeaderBar(
        icon: LucideIcons.calendarClock300,
        title: tl('الرسائل المجدولة'),
        subtitle: tl('تصل مشتركيك وحدها في أوقاتها'),
        tint: AppColors.textMid,
        tintBg: AppColors.surfaceInput,
        onClose: () => Navigator.of(ctx).maybePop(),
      ),
      body: merged
          ? ValueListenableBuilder<List<String>>(
              valueListenable: SchedHintState.merged,
              builder: (ctx, _, __) => _mergedListBody(ctx),
            )
          : ValueListenableBuilder<List<SchedSummary>?>(
        valueListenable: SchedHintState.data,
        builder: (ctx, data, _) {
          final now = SchedHintState.clock();
          final list = [for (final s in data ?? const <SchedSummary>[]) if (s.state != SchedState.off) s];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: Sp.lg),
                  child: Text(tl('لا جدولة تعمل الآن'), textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
                )
              else
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(R.lg),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < list.length; i++) ...[
                        if (i > 0) Divider(height: 1, thickness: 1, indent: Sp.lg, endIndent: Sp.lg, color: AppColors.divider),
                        _HintRow(s: list[i], now: now),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: Sp.sm),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const ValueKey('sched-list-all'),
                  onPressed: () => Navigator.of(ctx).push(MaterialPageRoute<void>(builder: (_) => const SchedulesV2Screen())),
                  icon: Icon(LucideIcons.calendarClock300, size: 16, color: AppColors.brand),
                  label: Text(tl('كلّ الجدولات وإعداداتها'), style: AppType.labelBold(color: AppColors.brand)),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

/// «كل الشركات»: قسمٌ لكلّ شركةٍ تعمل لها جدولة — اسمها ثمّ سطورها.
Widget _mergedListBody(BuildContext ctx) {
  final now = SchedHintState.clock();
  final groups = [for (final st in SchedHintState.companies) if (st.running.isNotEmpty) st];
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (groups.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Sp.lg),
          child: Text(tl('لا جدولة تعمل الآن'), textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
        )
      else
        for (final st in groups) ...[
          Padding(
            key: ValueKey('sched-co-${st.key}'),
            padding: const EdgeInsets.only(bottom: Sp.x6, top: Sp.xs),
            child: CompanyTag(companyKey: st.key!, fontSize: 13),
          ),
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              children: [
                for (var i = 0; i < st.running.length; i++) ...[
                  if (i > 0) Divider(height: 1, thickness: 1, indent: Sp.lg, endIndent: Sp.lg, color: AppColors.divider),
                  _HintRow(s: st.running[i], now: now, companyKey: st.key),
                ],
              ],
            ),
          ),
          const SizedBox(height: Sp.sm),
        ],
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          key: const ValueKey('sched-list-all'),
          onPressed: () => Navigator.of(ctx).push(MaterialPageRoute<void>(builder: (_) => const SchedulesV2Screen(merged: true))),
          icon: Icon(LucideIcons.calendarClock300, size: 16, color: AppColors.brand),
          label: Text(tl('كلّ الجدولات'), style: AppType.labelBold(color: AppColors.brand)),
        ),
      ),
    ],
  );
}

class _HintRow extends StatelessWidget {
  const _HintRow({required this.s, required this.now, this.companyKey});
  final SchedSummary s;
  final DateTime now;

  /// شركة الجدولة في «كل الشركات» (null = المفتوحة كما كان).
  final String? companyKey;

  @override
  Widget build(BuildContext context) {
    final (_, tone) = schedStateLook(s, now);
    return InkWell(
      key: ValueKey(companyKey == null ? 'sched-hint-${s.kind.name}' : 'sched-hint-$companyKey-${s.kind.name}'),
      onTap: () => showSchedManageSheet(context, s.kind, companyKey: companyKey),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.sm + 2),
        child: Row(
          children: [
            _Dot(tone),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(schedTitle(s.kind), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: AppColors.textHi)),
                  const SizedBox(height: 2),
                  Text(schedHintLine(s, now),
                      key: ValueKey('sched-hint-line-${s.kind.name}'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.4)),
                ],
              ),
            ),
            const SizedBox(width: Sp.sm),
            Icon(LucideIcons.chevronLeft300, size: 18, color: AppColors.textLow),
          ],
        ),
      ),
    );
  }
}

/* ───────────────────────── ٢) ورقة الإدارة ───────────────────────── */

/// [companyKey]: شركة الجدولة في «كل الشركات» — قراءاتها وإجراءاتها بشركتها ([SchedStore.zone])؛ null = المفتوحة كما كان.
Future<void> showSchedManageSheet(BuildContext context, SchedKind kind, {String? companyKey}) {
  return showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => SchedManageSheet(kind: kind, companyKey: companyKey),
  );
}

class SchedManageSheet extends StatefulWidget {
  const SchedManageSheet({super.key, required this.kind, this.companyKey});
  final SchedKind kind;
  final String? companyKey;

  @override
  State<SchedManageSheet> createState() => _SchedManageSheetState();
}

class _SchedManageSheetState extends State<SchedManageSheet> {
  bool _busy = false;

  SchedStore get _st => SchedHintState.of(widget.companyKey);

  /// «كل الصفحات» للموظّف: صفحةٌ كتابتها مقفلة (غير صفحته) ⇒ السبب، والأزرار بمكانها مقفلة.
  String? get _lock => MergedOps.writeLockAt(widget.companyKey);
  bool get _can => _canManageAt(widget.companyKey) && _lock == null;

  /// «تعديل الوقت والأيّام» شاشة الضبط القائمة — للمفتوحة وحدها (الخادم لا يوجّه الضبط الكامل).
  bool _editable = true;

  @override
  void initState() {
    super.initState();
    if (widget.companyKey != null) {
      _editable = false;
      unawaited(MergedMode.isOpenKey(widget.companyKey).then((v) {
        if (mounted && v) setState(() => _editable = true);
      }));
    }
  }

  Future<void> _run(Future<({SchedSummary? item, String? message})> Function() call, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    final r = await call();
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.item != null) {
      _st.put(r.item!);
      _snack(context, done);
    } else {
      _snack(context, r.message ?? tl('تعذّر الحفظ — أعد المحاولة'), error: true);
    }
  }

  Future<bool> _confirm(String title, String body, String yes) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dc) => AlertDialog(
        title: Text(title, style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 16, fontWeight: FontWeight.w700)),
        content: Text(body, style: AppType.subtitle(color: AppColors.textMid)),
        actions: [
          TextButton(onPressed: () => Navigator.of(dc).pop(false), child: Text(tl('تراجع'))),
          FilledButton(key: const ValueKey('sched-confirm'), onPressed: () => Navigator.of(dc).pop(true), child: Text(yes)),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _skip(SchedSummary s, DateTime now) async {
    final f = s.firstSend;
    if (f == null) return;
    final what = f.count == null ? schedDay(f.at, now) : '${schedDay(f.at, now)} ${schedForSubs(f.count!)}';
    if (!await _confirm(tl('ألغِ هذه المرّة؟'), tl('لا يصل {0} {1}، ويعود في موعده بعده.', [schedTitle(s.kind), what]), tl('ألغِ'))) return;
    final date = '${f.at.year}-${_pad(f.at.month)}-${_pad(f.at.day)}';
    await _run(() => _st.zone(() => SchedulesSummaryApi.control(s.type, 'skip', date: date)), tl('أُلغي {0}', [schedDay(f.at, now)]));
  }

  Future<void> _stop(SchedSummary s) async {
    if (!await _confirm(tl('إيقاف {0}؟', [schedTitle(s.kind)]), tl('لا يُرسل شيءٌ منه حتى تشغّله من جديد.'), tl('أوقفه'))) return;
    setState(() => _busy = true);
    final r = await _st.zone(() => SchedulesSummaryApi.setEnabled(s.kind, false));
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) return _snack(context, r.message ?? tl('تعذّر الحفظ — أعد المحاولة'), error: true);
    _snack(context, tl('أُوقف {0}', [schedTitle(s.kind)]));
    await _st.refresh(fresh: true);
  }

  Future<void> _start(SchedSummary s) async {
    setState(() => _busy = true);
    final r = await _st.zone(() => SchedulesSummaryApi.setEnabled(s.kind, true));
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) return _snack(context, r.message ?? tl('تعذّر الحفظ — أعد المحاولة'), error: true);
    _snack(context, tl('يعمل {0}', [schedTitle(s.kind)]));
    await _st.refresh(fresh: true);
  }

  /// «الجدولة الموقوفة»: resume_rows {when: next|now} أو cancel_rows (بتأكيد) ⇒ البند الجديد والنتيجة بالتنبيه.
  Future<void> _held(SchedSummary s, String action, {String? when}) async {
    if (_busy || s.held == null) return;
    final cancel = action == 'cancel_rows';
    if (cancel && !await _confirm(tl('إلغاء الرسائل الموقوفة؟'), tl('لن يصل المشتركين شيءٌ منها، ولا يمكن إرجاعها.'), tl('ألغِها'))) return;
    setState(() => _busy = true);
    final r = await _st.zone(() => SchedulesSummaryApi.heldAction(s.type, action, when: when));
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.item != null) {
      _st.put(r.item!);
      _snack(context, schedHeldDone(r.rows, cancel: cancel));
    } else {
      _snack(context, r.message ?? tl('تعذّر الحفظ — أعد المحاولة'), error: true);
    }
  }

  Widget _heldBox(SchedSummary s, SchedHeld h, DateTime now) {
    final ctl = _can && !_busy && _st.controls;
    final since = h.since;
    final until = h.until;
    final at = h.resumeAt;
    final rows = <Widget>[];
    void add(Widget w) {
      if (rows.isNotEmpty) rows.add(Divider(height: 1, thickness: 1, indent: Sp.lg, endIndent: Sp.lg, color: AppColors.divider));
      rows.add(w);
    }

    add(_ActionRow(
      keyName: 'sched-held-next',
      icon: LucideIcons.calendarClock300,
      title: tl('استئناف بالموعد الجديد'),
      note: at == null ? tl('لا موعد قادم — شغّل الجدولة أو أرسلها الآن') : tl('تخرج {0}', [schedWhen(at, now)]),
      enabled: ctl && at != null,
      onTap: () => _held(s, 'resume_rows', when: 'next'),
    ));
    add(_ActionRow(
      keyName: 'sched-held-now',
      icon: LucideIcons.send300,
      title: tl('أرسلها الآن'),
      note: tl('تخرج بالدور مع حماية رقمك'),
      enabled: ctl,
      onTap: () => _held(s, 'resume_rows', when: 'now'),
    ));
    add(_ActionRow(
      keyName: 'sched-held-cancel',
      icon: LucideIcons.trash2300,
      title: tl('إلغاء الموقوفة'),
      danger: true,
      enabled: ctl,
      onTap: () => _held(s, 'cancel_rows'),
    ));
    return Column(
      key: const ValueKey('sched-held'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Block(
          title: tl('رسائل موقوفة'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${schedMessages(h.count)} · ${schedHeldWhy(h.reason)}${since == null ? '' : ' ${schedWhen(since, now)}'}',
                  key: const ValueKey('sched-held-line'), style: AppType.bodyBold(color: AppColors.textHi).copyWith(height: 1.45)),
              if (until != null) ...[
                const SizedBox(height: Sp.x6),
                Text(tl('إن لم تستأنفها تُلغى وحدها {0}', [schedWhen(until, now)]),
                    style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.45)),
              ],
              if (s.kind == SchedKind.expiry) ...[
                const SizedBox(height: Sp.x6),
                Text(tl('وما فات موعد انتهاء اشتراكه منها يسقط قبل ذلك'), style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.45)),
              ],
            ],
          ),
        ),
        const SizedBox(height: Sp.sm),
        Container(
          key: const ValueKey('sched-held-actions'),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(children: rows),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ValueListenableBuilder<List<SchedSummary>?>(
      valueListenable: _st.data,
      builder: (context, data, _) {
        final s = (data ?? const <SchedSummary>[]).where((x) => x.kind == widget.kind).firstOrNull;
        final now = SchedHintState.clock();
        if (s == null) return const SizedBox.shrink();
        final (label, tone) = schedStateLook(s, now);
        return DesignSheet(
          key: const ValueKey('sched-manage'),
          header: SheetHeaderBar(
            icon: schedIcon(s.kind),
            title: schedTitle(s.kind),
            // «كل الشركات»: الشركة مع القاعدة (خارج الوضع كما كان حرفاً)
            subtitle: MergedOps.withCompany('${schedRule(s)} · ${schedWho(s)}', widget.companyKey),
            subtitleMaxLines: 3,
            tint: schedColor(s.kind),
            tintBg: schedColor(s.kind).withValues(alpha: 0.12),
            onClose: () => Navigator.of(context).maybePop(),
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(alignment: AlignmentDirectional.centerStart, child: SchedStatePill(label: label, color: tone)),
              // «بدون وقت» (٢١ ديسمبر): سطر الليل تحت الحالة
              if (s.exact) ...[
                const SizedBox(height: Sp.x6),
                Text(schedExactNight(),
                    key: const ValueKey('sched-exact-night'), style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.45)),
              ],
              const SizedBox(height: Sp.md),
              if (s.held != null) ...[
                _heldBox(s, s.held!, now),
                const SizedBox(height: Sp.md),
              ],
              if (s.state != SchedState.off) ...[
                _Block(
                  title: tl('القادم'),
                  keyName: 'sched-next',
                  child: s.kind == SchedKind.debt ? _DebtNext(s: s, now: now) : _ExpiryWeek(s: s, now: now),
                ),
                const SizedBox(height: Sp.md),
              ],
              if (s.last != null) ...[
                _Block(title: tl('آخر تنفيذ'), keyName: 'sched-last', child: _LastRun(s: s, now: now)),
                const SizedBox(height: Sp.md),
              ],
              if (s.message != null) ...[
                _Block(title: tl('الرسالة كما تصل (مثال)'), keyName: 'sched-message', child: _Message(text: schedSample(s, s.message!))),
                const SizedBox(height: Sp.md),
              ],
              const SizedBox(height: Sp.xs),
              _actions(s, now),
              if (_lock != null) ...[
                const SizedBox(height: Sp.sm),
                Text(_lock!, key: const ValueKey('sched-page-lock'), style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.45)),
              ] else if (!_canManageAt(widget.companyKey)) ...[
                const SizedBox(height: Sp.sm),
                Text(tl('الإيقاف والإلغاء والتعديل تحتاج صلاحيّة «الجدولة» — اطلبها من مديرك.'),
                    key: const ValueKey('sched-locked-note'), style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.45)),
              ] else if (!_st.controls) ...[
                const SizedBox(height: Sp.sm),
                Text(tl('الإيقاف المؤقّت والإلغاء غير متاحين بعد — أعد المحاولة لاحقاً.'), style: AppType.muted(color: AppColors.textMid)),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _actions(SchedSummary s, DateTime now) {
    final can = _can && !_busy;
    final ctl = can && _st.controls;
    final rows = <Widget>[];
    void add(Widget w) {
      if (rows.isNotEmpty) rows.add(Divider(height: 1, thickness: 1, indent: Sp.lg, endIndent: Sp.lg, color: AppColors.divider));
      rows.add(w);
    }

    if (s.state == SchedState.off) {
      add(_ActionRow(
        keyName: 'sched-start',
        icon: LucideIcons.play300,
        title: tl('تشغيل {0}', [schedTitle(s.kind)]),
        enabled: can,
        onTap: () => _start(s),
      ));
    } else {
      final sk = s.skipped;
      if (sk != null) {
        add(_ActionRow(
          keyName: 'sched-unskip',
          icon: LucideIcons.rotateCcw300,
          title: tl('أرجِع {0}', [schedDay(sk.at, now)]),
          note: tl('يُرسل في موعده كما كان'),
          enabled: ctl,
          onTap: () => _run(() => _st.zone(() => SchedulesSummaryApi.control(s.type, 'unskip')), tl('رجع {0}', [schedDay(sk.at, now)])),
        ));
      } else if (s.state != SchedState.paused) {
        final f = s.firstSend;
        add(_ActionRow(
          keyName: 'sched-skip',
          icon: LucideIcons.skipForward300,
          title: tl('ألغِ هذه المرّة'),
          note: f == null
              ? tl('لا موعد قادم يخرج فيه شيء')
              : (f.count == null
                  ? tl('لا يُرسل {0}، ويعود في موعده بعده', [schedDay(f.at, now)])
                  : tl('لا يصل {0} {1}، ويعود في موعده بعده', [schedDay(f.at, now), schedForSubs(f.count!)])),
          enabled: ctl && f != null,
          onTap: () => _skip(s, now),
        ));
      }
      if (s.state == SchedState.paused) {
        add(_ActionRow(
          keyName: 'sched-resume',
          icon: LucideIcons.play300,
          title: tl('أعد التشغيل الآن'),
          note: tl('يعود إلى مواعيده من الموعد القادم'),
          enabled: ctl,
          onTap: () => _run(() => _st.zone(() => SchedulesSummaryApi.control(s.type, 'resume')), tl('رجع يعمل')),
        ));
      } else {
        add(_ActionRow(
          keyName: 'sched-pause',
          icon: LucideIcons.pause300,
          title: tl('أوقف مؤقّتاً'),
          note: tl('يوماً، أو 3 أيام، أو أسبوعاً، أو حتى تعيده'),
          enabled: ctl,
          onTap: () async {
            final pick = await showSchedPauseSheet(context, s);
            if (pick == null || !mounted) return;
            await _run(
              () => _st.zone(() => SchedulesSummaryApi.control(s.type, 'pause', days: pick.days, forever: pick.forever)),
              pick.forever ? tl('موقوف حتى تعيده') : tl('أُوقف مؤقّتاً'),
            );
          },
        ));
      }
    }
    add(_ActionRow(
      keyName: 'sched-edit',
      icon: LucideIcons.pencil300,
      title: tl('تعديل الوقت والأيّام'),
      // شاشة الضبط القائمة للشركة المفتوحة وحدها — غيرها بـ«كل الشركات» من صفحتها
      note: _editable ? null : tl('من صفحة الشركة نفسها — افتحها من «تبديل الشركة»'),
      enabled: can && _editable,
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WhatsAppSchedulesScreen()));
        await _st.refresh(fresh: true);
      },
    ));
    if (s.state != SchedState.off) {
      add(_ActionRow(
        keyName: 'sched-stop',
        icon: LucideIcons.power300,
        title: tl('إيقاف {0}', [schedTitle(s.kind)]),
        danger: true,
        enabled: can,
        onTap: () => _stop(s),
      ));
    }
    return Container(
      key: const ValueKey('sched-actions'),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(children: rows),
    );
  }
}

/// «تذكير الدين»: موعده القادم وعدده كبيراً، ثمّ من هم.
class _DebtNext extends StatelessWidget {
  const _DebtNext({required this.s, required this.now});
  final SchedSummary s;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    if (s.state == SchedState.paused) return Text(_pausedText(s, now), style: AppType.bodyBold(color: AppColors.textHi));
    final n = s.firstSend;
    if (n == null) return Text(tl('لا موعد قادم'), style: AppType.muted(color: AppColors.textMid));
    final sk = s.skipped;
    final noPhone = s.noPhone ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (sk != null) ...[
          Text(tl('ملغى {0} — بعده:', [schedWhen(sk.at, now)]), style: AppType.muted(color: AppColors.warning)),
          const SizedBox(height: Sp.xs),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(schedWhen(n.at, now), maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: AppColors.textHi)),
                  const SizedBox(height: 2),
                  Text(_date(n.at), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.muted(color: AppColors.textMid)),
                ],
              ),
            ),
            const SizedBox(width: Sp.md),
            if (n.count != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text('${n.count}', key: const ValueKey('sched-next-count'), style: AppType.statValue(color: AppColors.textHi)),
                  Text(n.count == 1 ? tl('مشترك') : (n.count! % 100 >= 3 && n.count! % 100 <= 10 ? tl('مشتركين') : tl('مشتركاً')),
                      style: AppType.micro(color: AppColors.textMid)),
                ],
              )
            else
              const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          ],
        ),
        if (s.debtors != null) ...[
          const SizedBox(height: Sp.sm),
          Divider(height: 1, thickness: 1, color: AppColors.divider),
          const SizedBox(height: Sp.sm),
          Text(
            noPhone > 0
                ? tl('عليهم دين {0}، و{1} منهم بلا رقم هاتف', [_subsCount(s.debtors!), '$noPhone'])
                : tl('عليهم دين {0}', [_subsCount(s.debtors!)]),
            style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.45),
          ),
          if (s.debtTotal != null && s.debtTotal! > 0)
            Text(tl('مجموع ديونهم {0}', [withCurrency(formatIQD(s.debtTotal!))]),
                style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.45)),
        ],
      ],
    );
  }
}

/// «قرب الانتهاء»: الأسبوع القادم يوماً يوماً — كم يطابقه كلّ موعد، وأوّل يومٍ تخرج فيه رسالة مميَّز.
class _ExpiryWeek extends StatelessWidget {
  const _ExpiryWeek({required this.s, required this.now});
  final SchedSummary s;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    if (s.state == SchedState.paused && s.upcoming.every((d) => d.paused)) {
      return Text(_pausedText(s, now), style: AppType.bodyBold(color: AppColors.textHi));
    }
    final first = s.firstSend;
    final days = s.upcoming.take(7).toList();
    final empty = [for (final d in days) if (d.runs && d.count == 0 && (first == null || d.at.isBefore(first.at))) d];
    final String head;
    if (!s.counted) {
      head = first == null ? tl('لا موعد قادم') : tl('القادم {0}', [s.exact ? schedExactWhen(first, now) : schedWhen(first.at, now)]);
    } else {
      head = first == null
          ? tl('لا أحد ينتهي اشتراكه خلال الأسبوع القادم')
          : tl('أوّل رسالة {0} · {1}', [s.exact ? schedExactWhen(first, now) : schedWhen(first.at, now), schedForSubs(first.count!)]);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(head, style: AppType.bodyBold(color: AppColors.textHi).copyWith(height: 1.45)),
        if (empty.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            tl('{0}: لا أحد ينتهي اشتراكه بعد {1}', [_listAr([for (final d in empty) schedDay(d.at, now)]), arDays(s.daysBefore ?? 3)]),
            style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.45),
          ),
        ],
        const SizedBox(height: Sp.md),
        Row(
          key: const ValueKey('sched-week'),
          children: [
            for (var i = 0; i < days.length; i++) ...[
              if (i > 0) const SizedBox(width: Sp.xs),
              Expanded(child: _DayCell(day: days[i], now: now, first: first != null && days[i].at == first.at)),
            ],
          ],
        ),
        if (!s.counted) ...[
          const SizedBox(height: Sp.sm),
          Text(SchedHintState.loading ? tl('يُحسب من سيصله…') : tl('العدد يُحسب عند التنفيذ'), style: AppType.micro(color: AppColors.textLow)),
        ],
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({required this.day, required this.now, required this.first});
  final SchedDay day;
  final DateTime now;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final diff = _daysFrom(now, day.at);
    final name = diff == 0 ? tl('اليوم') : (diff == 1 ? tl('غداً') : tl(_dayShort[day.at.weekday % 7]));
    final off = !day.runs;
    final has = (day.count ?? 0) > 0;
    final String value = off ? '–' : (day.count == null ? '·' : '${day.count}');
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Sp.sm),
      decoration: BoxDecoration(
        color: first ? AppColors.brand.withValues(alpha: 0.10) : AppColors.surfaceInput,
        borderRadius: BorderRadius.circular(R.sm),
        border: first ? Border.all(color: AppColors.brand.withValues(alpha: 0.45)) : null,
      ),
      child: Column(
        children: [
          FittedBox(fit: BoxFit.scaleDown, child: Text(name, maxLines: 1, style: AppType.micro(color: AppColors.textMid))),
          const SizedBox(height: 2),
          Text(value,
              style: (has && !off ? AppType.bodyBold(color: AppColors.textHi) : AppType.body(color: AppColors.textLow))
                  .copyWith(fontFeatures: const [FontFeature.tabularFigures()], decoration: off ? TextDecoration.lineThrough : null)),
        ],
      ),
    );
  }
}

class _LastRun extends StatelessWidget {
  const _LastRun({required this.s, required this.now});
  final SchedSummary s;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l = s.last!;
    final ok = l.failed == 0;
    final result = l.sent == 0 && l.failed == 0
        ? tl('لم يطابقه أحد')
        : (ok
            ? tl('أُرسلت {0}، ولم تفشل أيّ رسالة', [schedMessages(l.sent)])
            : tl('أُرسلت {0}، وفشلت {1}', [schedMessages(l.sent), '${l.failed}']));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(ok ? LucideIcons.circleCheck300 : LucideIcons.circleAlert300, size: 18, color: ok ? AppColors.success : AppColors.warning),
            ),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(schedWhen(l.at, now), maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.bodyBold(color: AppColors.textHi)),
                  const SizedBox(height: 2),
                  Text(result, style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.4)),
                ],
              ),
            ),
          ],
        ),
        if (s.weekSent != null) ...[
          const SizedBox(height: Sp.sm),
          Divider(height: 1, thickness: 1, color: AppColors.divider),
          const SizedBox(height: Sp.sm),
          Text(
            s.weekFailed == 0
                ? tl('آخر 7 أيام: {0}، بلا فشل', [schedMessages(s.weekSent!)])
                : tl('آخر 7 أيام: {0}، وفشلت {1}', [schedMessages(s.weekSent!), '${s.weekFailed}']),
            style: AppType.muted(color: AppColors.textMid),
          ),
        ],
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(color: AppColors.surfaceInput, borderRadius: BorderRadius.circular(R.md)),
      child: Text(text, maxLines: 24, overflow: TextOverflow.fade, style: AppType.body(color: AppColors.textBody).copyWith(height: 1.55)),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.keyName,
    required this.icon,
    required this.title,
    this.note,
    this.danger = false,
    this.enabled = true,
    required this.onTap,
  });
  final String keyName;
  final IconData icon;
  final String title;
  final String? note;
  final bool danger;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final base = danger ? AppColors.error : AppColors.textHi;
    final c = enabled ? base : AppColors.textLow;
    return InkWell(
      key: ValueKey(keyName),
      onTap: enabled ? onTap : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(enabled ? icon : LucideIcons.lock300, size: 20, color: enabled ? (danger ? AppColors.error : AppColors.textMid) : AppColors.textLow),
            ),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppType.bodyBold(color: c)),
                  if (note != null) ...[
                    const SizedBox(height: 2),
                    Text(note!, style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.4)),
                  ],
                ],
              ),
            ),
            if (!danger && enabled) ...[
              const SizedBox(width: Sp.sm),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(LucideIcons.chevronLeft300, size: 18, color: AppColors.textLow),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/* ───────────────────────── ٣) «أوقف مؤقّتاً» ───────────────────────── */

/// ورقة المدّة ⇒ (days) أو (forever) أو null.
Future<({int? days, bool forever})?> showSchedPauseSheet(BuildContext context, SchedSummary s) {
  return showAppSheet<({int? days, bool forever})>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => SchedPauseSheet(s: s, now: SchedHintState.clock()),
  );
}

class SchedPauseSheet extends StatefulWidget {
  const SchedPauseSheet({super.key, required this.s, required this.now, this.initial = 1});
  final SchedSummary s;
  final DateTime now;

  /// الخيار المختار أوّلاً.
  final int initial;

  @override
  State<SchedPauseSheet> createState() => _SchedPauseSheetState();
}

class _SchedPauseSheetState extends State<SchedPauseSheet> {
  late int _pick = widget.initial;

  /// ما يفوته الإيقاف حتى [until] (null = حتى يعيده): كم موعداً يخرج فيه شيء ولكم مشترك.
  String _misses(DateTime? until) {
    if (until == null) return tl('لا يُرسل شيء حتى تعيده');
    final hit = [for (final d in widget.s.upcoming) if (d.runs && (d.count ?? 1) > 0 && d.at.isBefore(until)) d];
    if (hit.isEmpty) return tl('لا يفوّت شيئاً');
    final known = hit.every((d) => d.count != null);
    final n = hit.fold<int>(0, (a, d) => a + (d.count ?? 0));
    if (hit.length == 1) {
      return known ? tl('يفوّت {0} {1}', [schedDay(hit.first.at, widget.now), schedForSubs(n)]) : tl('يفوّت موعد {0}', [schedDay(hit.first.at, widget.now)]);
    }
    return known ? tl('يفوّت {0} {1}', [arTimes(hit.length), schedForSubs(n)]) : tl('يفوّت {0}', [arTimes(hit.length)]);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final now = widget.now;
    final options = <(String, int?)>[
      (tl('يوماً واحداً'), 1),
      (tl('3 أيام'), 3),
      (tl('أسبوعاً'), 7),
      (tl('حتى أعيده'), null),
    ];
    return DesignSheet(
      key: const ValueKey('sched-pause-sheet'),
      header: SheetHeaderBar(
        icon: LucideIcons.pause300,
        title: tl('أوقف مؤقّتاً'),
        subtitle: schedTitle(widget.s.kind),
        tint: AppColors.textMid,
        tintBg: AppColors.surfaceInput,
        onClose: () => Navigator.of(context).maybePop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('sched-pause-go'),
        label: tl('أوقف'),
        icon: LucideIcons.pause300,
        busy: false,
        enabled: true,
        onPressed: () {
          final d = options[_pick].$2;
          Navigator.of(context).pop<({int? days, bool forever})>((days: d, forever: d == null));
        },
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tl('يعود للعمل وحده بعد المدّة، وما يفوته لا يُرسل لاحقاً.'), style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5)),
          const SizedBox(height: Sp.md),
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              children: [
                for (var i = 0; i < options.length; i++) ...[
                  if (i > 0) Divider(height: 1, thickness: 1, indent: Sp.lg, endIndent: Sp.lg, color: AppColors.divider),
                  InkWell(
                    key: ValueKey('sched-pause-$i'),
                    onTap: () => setState(() => _pick = i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Icon(_pick == i ? Icons.radio_button_checked : Icons.radio_button_off,
                                size: 20, color: _pick == i ? AppColors.brand : AppColors.textLow),
                          ),
                          const SizedBox(width: Sp.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(options[i].$1, style: AppType.bodyBold(color: AppColors.textHi)),
                                const SizedBox(height: 2),
                                Text(
                                  options[i].$2 == null
                                      ? _misses(null)
                                      : tl('يعود {0} · {1}', [
                                          schedWhen(now.add(Duration(days: options[i].$2!)), now),
                                          _misses(now.add(Duration(days: options[i].$2!))),
                                        ]),
                                  style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.4),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/* ───────────────────────── ٤) الشاشة ───────────────────────── */

class SchedulesV2Screen extends StatefulWidget {
  const SchedulesV2Screen({super.key, this.merged = false});

  /// «كل الشركات» (١٣ ديسمبر): قسمٌ لكلّ شركةٍ باسمها وكروت جدولاتها، وكرتها يفتح ورقة إدارتها بشركتها.
  final bool merged;

  @override
  State<SchedulesV2Screen> createState() => _SchedulesV2ScreenState();
}

class _SchedulesV2ScreenState extends State<SchedulesV2Screen> {
  bool _first = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    if (widget.merged) {
      // من «التواصل» قبل الرئيسيّة: الشركات من «كل الشركات» نفسها لا ممّا قرأته الرئيسيّة
      await SchedHintState.refreshMerged(SchedHintState.mergedKeys(), fresh: true);
    } else {
      await SchedHintState.refresh(fresh: true);
    }
    if (mounted) setState(() => _first = false);
  }

  Future<void> _openEditor() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WhatsAppSchedulesScreen()));
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(tl('الرسائل المجدولة'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
          iconTheme: IconThemeData(color: AppColors.textHi),
          actions: [
            if (!widget.merged)
              IconButton(
                key: const ValueKey('sched-settings'),
                tooltip: tl('ضبط الجدولة'),
                icon: Icon(LucideIcons.settings2300, size: 20, color: AppColors.textMid),
                onPressed: _canManage ? _openEditor : null,
              ),
          ],
        ),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.brand,
          onRefresh: _reload,
          child: widget.merged
              ? ValueListenableBuilder<List<String>>(valueListenable: SchedHintState.merged, builder: (context, _, __) => _mergedBody(context))
              : ValueListenableBuilder<List<SchedSummary>?>(
            valueListenable: SchedHintState.data,
            builder: (context, data, _) {
              final now = SchedHintState.clock();
              final byKind = {for (final s in data ?? const <SchedSummary>[]) s.kind: s};
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
                children: [
                  Text(
                    tl('رسائل تصل مشتركيك وحدها في أوقاتها. اضغط أيّاً منها لترى القادم، وتلغيه أو توقفه.'),
                    style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5),
                  ),
                  const SizedBox(height: Sp.md),
                  if (_first && data == null)
                    const Padding(padding: EdgeInsets.all(Sp.huge), child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
                  else
                    for (final k in SchedKind.values) ...[
                      byKind[k] == null ? _NotSetCard(kind: k, onSetup: _canManage ? _openEditor : null) : SchedCard(s: byKind[k]!, now: now),
                      const SizedBox(height: Sp.md),
                    ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// «كل الشركات»: شركةٌ شركة — اسمها ثمّ كروت جدولاتها (ما لم يُضبط بعد يُضبط من صفحة الشركة نفسها).
  Widget _mergedBody(BuildContext context) {
    final now = SchedHintState.clock();
    final stores = SchedHintState.companies;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
      children: [
        Text(
          tl('رسائل تصل مشتركي كلّ شركةٍ وحدها في أوقاتها. اضغط أيّاً منها لترى القادم، وتلغيه أو توقفه.'),
          style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5),
        ),
        const SizedBox(height: Sp.md),
        if (_first && stores.every((st) => st.data.value == null))
          const Padding(padding: EdgeInsets.all(Sp.huge), child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
        else
          for (final st in stores) ...[
            Padding(
              key: ValueKey('sched-screen-co-${st.key}'),
              padding: const EdgeInsets.only(bottom: Sp.sm),
              child: CompanyTag(companyKey: st.key!, fontSize: 14),
            ),
            if (st.data.value == null)
              Padding(
                padding: const EdgeInsets.only(bottom: Sp.md),
                child: Text(tl('تعذّرت قراءة جدولات هذه الشركة — اسحب للأسفل لإعادة المحاولة'), style: AppType.muted(color: AppColors.textMid)),
              )
            else if (st.data.value!.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: Sp.md),
                child: Text(tl('لا جدولة لهذه الشركة بعد — تُضبط من صفحتها'), style: AppType.muted(color: AppColors.textMid)),
              )
            else
              for (final s in st.data.value!) ...[
                SchedCard(s: s, now: now, companyKey: st.key),
                const SizedBox(height: Sp.md),
              ],
          ],
      ],
    );
  }
}

/// كرت جدولة: الاسم وشارة الحالة، القاعدة بالكلام، ثمّ القادم وآخر مرّة — الضغطة تفتح ورقة الإدارة.
class SchedCard extends StatelessWidget {
  const SchedCard({super.key, required this.s, required this.now, this.companyKey});
  final SchedSummary s;
  final DateTime now;

  /// شركة الجدولة في «كل الشركات» (null = المفتوحة كما كان).
  final String? companyKey;

  @override
  Widget build(BuildContext context) {
    final (label, tone) = schedStateLook(s, now);
    final l = s.last;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey(companyKey == null ? 'sched-card-${s.kind.name}' : 'sched-card-$companyKey-${s.kind.name}'),
        borderRadius: BorderRadius.circular(R.lg),
        onTap: () => showSchedManageSheet(context, s.kind, companyKey: companyKey),
        child: Ink(
          padding: const EdgeInsets.all(Sp.lg),
          decoration: Look.decor(BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: AppColors.border),
          )),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(color: schedColor(s.kind).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(R.sm)),
                    child: Icon(schedIcon(s.kind), size: 16, color: schedColor(s.kind)),
                  ),
                  const SizedBox(width: Sp.sm),
                  Expanded(
                    child: Text(schedTitle(s.kind),
                        maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.cardTitleBold(color: AppColors.textHi)),
                  ),
                  const SizedBox(width: Sp.sm),
                  Flexible(child: SchedStatePill(label: label, color: tone)),
                ],
              ),
              const SizedBox(height: Sp.x6),
              Text('${schedRule(s)} · ${schedWho(s)}', style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.45)),
              if (s.exact) Text(schedExactNight(), style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.45)),
              const SizedBox(height: Sp.md),
              Divider(height: 1, thickness: 1, color: AppColors.divider),
              const SizedBox(height: Sp.md),
              _Fact(label: tl('القادم'), value: schedHintLine(s, now)),
              if (s.held != null) ...[
                const SizedBox(height: Sp.sm),
                _Fact(
                  key: const ValueKey('sched-card-held'),
                  label: tl('موقوفة'),
                  value: tl('{0} بانتظار قرارك', [schedMessages(s.held!.count)]),
                ),
              ],
              if (l != null) ...[
                const SizedBox(height: Sp.sm),
                _Fact(
                  label: tl('آخر مرّة'),
                  value: l.sent == 0 && l.failed == 0
                      ? '${schedWhen(l.at, now)} · ${tl('لم يطابقه أحد')}'
                      : '${schedWhen(l.at, now)} · ${l.failed == 0 ? tl('أُرسلت {0}', [schedMessages(l.sent)]) : tl('أُرسلت {0}، وفشلت {1}', [schedMessages(l.sent), '${l.failed}'])}',
                ),
              ],
              const SizedBox(height: Sp.md),
              Row(
                children: [
                  Text(tl('إدارة'), style: AppType.labelBold(color: AppColors.brand)),
                  const SizedBox(width: Sp.xxs),
                  Icon(LucideIcons.chevronLeft300, size: 16, color: AppColors.brand),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// جدولةٌ لم تُعدّ بعد (لا صفّ لها) — زرّ «إعداد» يفتح شاشة الضبط.
class _NotSetCard extends StatelessWidget {
  const _NotSetCard({required this.kind, required this.onSetup});
  final SchedKind kind;
  final VoidCallback? onSetup;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey('sched-notset-${kind.name}'),
      padding: const EdgeInsets.all(Sp.lg),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      child: Row(
        children: [
          Icon(schedIcon(kind), size: 20, color: AppColors.textLow),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(schedTitle(kind), style: AppType.cardTitleBold(color: AppColors.textHi)),
                const SizedBox(height: 2),
                Text(tl('غير مُعدّة بعد'), style: AppType.muted(color: AppColors.textMid)),
              ],
            ),
          ),
          TextButton(onPressed: onSetup, child: Text(tl('إعداد'))),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({super.key, required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 74,
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.textLow)),
        ),
        Expanded(child: Text(value, style: AppType.body(color: AppColors.textHi).copyWith(height: 1.45))),
      ],
    );
  }
}
