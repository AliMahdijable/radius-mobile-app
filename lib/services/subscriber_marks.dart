import 'dart:async';

import 'package:flutter/foundation.dart';

import 'auth_storage.dart';
import '../api/auto_activate_api.dart';
import '../api/auto_extend_api.dart';
import '../api/company_route.dart';
import '../api/debt_cutoff_api.dart';
import '../api/debt_cutoff_manual_api.dart' show dcmDate, dcmLeft, dcmWhen;
import '../api/debt_cutoff_schedule_api.dart';
import '../api/disable_schedule_api.dart';
import '../models/subscriber.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// علامات المشترك بجانب اسمه في القائمة (١٧ ديسمبر ٢٠٢٦ — المالك: «اضافة علامة امام المشتركين الي بيه اطفاء مجدول الي بي اطفاء محدد الي بي
/// تفعيل تلقائي رمز تمثل هلشي»، ثمّ «مع امكانيه النقر ع العلامه وشرح شنو تخص»، ثمّ على المقترح «تمام هاهيه اشتغل» ⇒ ستّ علامات).
///
/// المصادر كلّها موجودة: بوّابات الأقسام نفسها (قوائمها كاملةً، تُقرأ مرّةً كلّ ٥ دقائق وتُصفَّر مع الجلسة) — «التعطيل المجدول»
/// ([DisableScheduleState])، «التفعيل التلقائي» ([AutoActivateState])، «التمديد التلقائي» ([AutoExtendState]) — و«مواعيد الإيقاف»
/// (`/v2/debt-cutoff/upcoming?with=remind`: مهلة الدين و«إيقاف بتاريخ» و«موعد التسديد» بقائمةٍ واحدة) بكاشٍ هنا ([DcUpcomingMarks]).
/// لا نداءَ لمن لا يملك القسم (الموظّف بلا مفتاحه) ولا لقسمٍ مطفأ لصفحته. صفوف «كل الشركات» (companyKey) بلا علامات — كشارة «يُوقَف».
enum SubMarkKind {
  /// «التعطيل المجدول» — يُعطَّل بموعده ويرجع وحده.
  disableSchedule,

  /// «إيقاف بتاريخ» (ومعه «موعد التسديد» بنوع «يُوقَف») — يُوقَف بالموعد إن لم يسدّد.
  dcManual,

  /// «موعد التسديد» بنوع «تذكير فقط» — تذكيرٌ بلا إيقاف.
  dueRemind,

  /// مهلة «إيقاف المدينين» — يُوقَف بالقاعدة إن لم يسدّد (أو موقوفٌ بها الآن).
  debtAuto,

  /// «التفعيل التلقائي».
  autoActivate,

  /// «التمديد التلقائي» بالنقاط.
  autoExtend,
}

/// علامةٌ واحدة بتفاصيلها لهذا المشترك — [line] سطر الشرح الخاصّ به («يُوقَف 2026/12/20 · 10:00 — بعد 3 أيّام»).
class SubMark {
  const SubMark(this.kind, this.line);
  final SubMarkKind kind;
  final String line;

  @override
  bool operator ==(Object other) => other is SubMark && other.kind == kind && other.line == line;

  @override
  int get hashCode => Object.hash(kind, line);
}

/// كاش «مواعيد الإيقاف» للعلامات — كبوّابات الأقسام: ٢ دقيقة، وتعذّرٌ يُعاد بعد ٣٠ ثانية، وللصفحة المفتوحة وحدها.
class DcUpcomingMarks {
  DcUpcomingMarks._();

  static final ValueNotifier<DcSchedule?> current = ValueNotifier(null);
  static int _epoch = 0;
  static DateTime? _fetchedAt;
  static DateTime? _failedAt;
  static Future<void>? _inflight;
  static const ttl = Duration(minutes: 2);
  static const _cooldown = Duration(seconds: 30);

  /// للاختبارات: المصدر بدل الخادم.
  @visibleForTesting
  static Future<DcResult<DcSchedule>> Function()? debugFetch;

  /// القسم مفتوحٌ لصفحتي وأراه (الخادم يقولها بـ/me).
  static bool get allowed {
    final me = DebtCutoffState.gate.value;
    return me != null && me.featureEnabled && me.canView;
  }

  static Future<void> ensureFresh({bool force = false}) {
    if (!allowed) return Future<void>.value();
    final running = _inflight;
    if (running != null) return running;
    final now = DateTime.now();
    if (!force) {
      final at = _fetchedAt;
      if (at != null && now.difference(at) < ttl) return Future<void>.value();
    }
    final failed = _failedAt;
    if (failed != null && now.difference(failed) < _cooldown) return Future<void>.value();
    final epoch = _epoch;
    late final Future<void> run;
    run = CompanyRoute.runOpen(() => _fetch(epoch)).whenComplete(() {
      if (identical(_inflight, run)) _inflight = null;
    });
    _inflight = run;
    return run;
  }

  static Future<void> _fetch(int epoch) async {
    if (debugFetch == null) {
      String? token;
      try {
        token = await AuthStorage.readToken();
      } catch (_) {
        token = null;
      }
      if (epoch != _epoch) return;
      if ((token == null || token.isEmpty) && CompanyRoute.currentKey == null) return;
    }
    final r = await (debugFetch ?? () => DebtCutoffScheduleApi.upcoming(withRemind: true))();
    if (epoch != _epoch) return;
    if (!r.ok || r.data == null) {
      _failedAt = DateTime.now();
      return;
    }
    _fetchedAt = DateTime.now();
    _failedAt = null;
    current.value = r.data;
  }

  /// كتابةٌ غيّرت موعداً (تأجيل، إلغاء، ضبط) ⇒ القراءة التالية طازجة.
  static void touched() => _fetchedAt = null;

  static void reset() {
    _epoch++;
    _fetchedAt = null;
    _failedAt = null;
    _inflight = null;
    current.value = null;
  }
}

abstract final class SubscriberMarks {
  /// يزيد حين يكتمل جلب مصدرٍ طلبته [warm] — الكروت تعيد رسم علاماتها معه. عدّادٌ عاديّ عمداً لا البوّابات نفسها: الاستماع لبوّابة
  /// يطلبها من الخادم، والكرت لا يطلب شيئاً (يُرسم في شاشاتٍ واختباراتٍ كثيرة). وأيّ إعادة رسمٍ للقائمة تقرأ المصادر الحاليّة.
  static final ValueNotifier<int> version = ValueNotifier(0);
  static Listenable get changes => version;

  /// يطلب المصادر القديمة (القائمة تفتح أو تُسحب للتحديث). البوّابات تحرس نفسها (المفتاح والمدّة والتعذّر).
  static Future<void> warm({bool force = false}) {
    void bump([Object? _]) => version.value++;
    return Future.wait<void>([
      DisableScheduleState.ensureFresh(force: force).then(bump),
      AutoActivateState.ensureFresh(force: force).then(bump),
      AutoExtendState.ensureFresh(force: force).then(bump),
      // «مواعيد الإيقاف» بعد جواب /me (مفتوحٌ لصفحتي وأراه)
      DebtCutoffState.ensureFresh().then((_) => DcUpcomingMarks.ensureFresh(force: force)).then(bump),
    ]).catchError((Object _) => const <void>[]);
  }

  static Object? _srcDs, _srcAa, _srcAx, _srcDc;
  static Map<String, List<SubMark>> _index = const {};

  /// علامات [sub] بترتيبٍ ثابت (الإيقاف أوّلاً ثمّ التلقائيّ). صفوف «كل الشركات» بلا علامات.
  static List<SubMark> of(Subscriber sub, {DateTime? now}) {
    if (sub.companyKey != null) return const [];
    final o = debugOverride;
    if (o != null) return o[sub.username] ?? const [];
    _rebuildIfNeeded(now: now);
    final byIdx = sub.idx == null ? null : _index['i:${sub.idx}'];
    if (byIdx != null) return byIdx;
    return _index['u:${sub.username.toLowerCase()}'] ?? const [];
  }

  /// للّقطات وحدها: علاماتٌ جاهزة باليوزر بدل المصادر.
  @visibleForTesting
  static Map<String, List<SubMark>>? debugOverride;

  @visibleForTesting
  static void debugInvalidate() {
    _srcDs = _srcAa = _srcAx = _srcDc = null;
    _index = const {};
  }

  static void _rebuildIfNeeded({DateTime? now}) {
    final ds = DisableScheduleState.gate.value;
    final aa = AutoActivateState.gate.value;
    final ax = AutoExtendState.gate.value;
    final dc = DcUpcomingMarks.allowed ? DcUpcomingMarks.current.value : null;
    if (identical(ds, _srcDs) && identical(aa, _srcAa) && identical(ax, _srcAx) && identical(dc, _srcDc) && now == null) return;
    _srcDs = ds;
    _srcAa = aa;
    _srcAx = ax;
    _srcDc = dc;
    final out = <String, Map<SubMarkKind, SubMark>>{};
    void add(String? idx, String? username, SubMark m) {
      final keys = [if ((idx ?? '').isNotEmpty) 'i:$idx', if ((username ?? '').trim().isNotEmpty) 'u:${username!.trim().toLowerCase()}'];
      for (final k in keys) {
        // علامةٌ واحدة لكلّ نوع — الأقرب موعداً أوّلاً (المصادر مرتّبة بالأقرب)
        (out[k] ??= {}).putIfAbsent(m.kind, () => m);
      }
    }

    if (ds != null && ds.usable) {
      for (final it in ds.items) {
        if (!it.isLive) continue;
        add(it.idx, it.username, SubMark(SubMarkKind.disableSchedule, dsMarkLine(it)));
      }
    }
    if (dc != null && dc.enabled) {
      for (final it in dc.items) {
        final m = dcMarkOf(it, now: now);
        if (m != null) add(it.idx, it.username ?? (it.isGrace ? null : it.sub), m);
      }
    }
    if (aa != null && aa.enabled && aa.supported) {
      for (final r in aa.rules) {
        if (!r.enabled) continue;
        add(r.idx, r.username, SubMark(SubMarkKind.autoActivate, aaHeadline(r).text));
      }
    }
    if (ax != null && ax.enabled && ax.supported) {
      for (final r in ax.rules) {
        if (!r.enabled) continue;
        add(r.idx, r.username, SubMark(SubMarkKind.autoExtend, axHeadline(r).text));
      }
    }
    _index = {
      for (final e in out.entries)
        e.key: [for (final k in SubMarkKind.values) if (e.value[k] != null) e.value[k]!],
    };
  }
}

/// سطر «التعطيل المجدول»: ملخّص الجدول من الخادم ثمّ حاله الآن («يوميّاً 10:00 م ⇠ 6:00 ص · معطّلٌ الآن حتى …»).
String dsMarkLine(DsItem it) {
  final parts = [it.summary.trim(), it.stateText.trim()].where((x) => x.isNotEmpty).toList();
  return parts.isEmpty ? tl('عليه جدول تعطيل') : parts.join(' · ');
}

/// علامة سطرٍ من «مواعيد الإيقاف»: المواعيد (يدويّ/موعد التسديد) بنوعها، ومهلة الدين بحالها. null ⇒ بلا علامة.
SubMark? dcMarkOf(DcScheduleItem it, {DateTime? now}) {
  final at = it.atMs;
  if (it.isManual) {
    if (at == null) return null;
    if (it.mode == 'remind') {
      return SubMark(SubMarkKind.dueRemind, tl('تذكيرٌ بالتسديد {0} — {1} (بلا إيقاف)', [dcmDate(at), dcmLeft(at, now: now)]));
    }
    final line = tl('يُوقَف {0} — {1} إن لم يسدّد', [dcmWhen(at), dcmLeft(at, now: now)]);
    return SubMark(SubMarkKind.dcManual, it.postponed ? '$line · ${tl('مؤجَّل حتى {0}', [dcmWhen(it.postponedUntilMs!)])}' : line);
  }
  // مهلة الدين
  if (it.disabled) {
    return SubMark(SubMarkKind.debtAuto, at == null ? tl('موقوفٌ الآن بسبب الدين') : tl('موقوفٌ بسبب الدين منذ {0}', [dcmWhen(at)]));
  }
  if (it.postponed) return SubMark(SubMarkKind.debtAuto, tl('مهلة دينه مؤجَّلة حتى {0}', [dcmWhen(it.postponedUntilMs!)]));
  if (it.overdue) {
    return SubMark(
        SubMarkKind.debtAuto, it.mode == 'auto' ? tl('انتهت مهلة دينه — يُوقَف بالدورة القادمة') : tl('انتهت مهلة دينه — ينتظر قرارك («مواعيد الإيقاف»)'));
  }
  if (at == null) return null;
  return SubMark(SubMarkKind.debtAuto, tl('يُوقَف {0} — {1} إن لم يسدّد (مهلة الدين)', [dcmWhen(at), dcmLeft(at, now: now)]));
}
