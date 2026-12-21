import 'dart:async';

import 'package:flutter/foundation.dart';

import 'auth_storage.dart';
import '../api/auto_activate_api.dart';
import '../api/auto_extend_api.dart';
import '../api/company_route.dart';
import '../api/debt_cutoff_api.dart';
import '../api/debt_cutoff_manual_api.dart' show DcManual, DcManualList, DcManualMarks, DebtCutoffManualApi, dcmDate, dcmLeft, dcmWhen;
import '../api/debt_cutoff_schedule_api.dart';
import '../api/disable_schedule_api.dart';
import '../models/merged_company.dart';
import '../models/subscriber.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// علامات المشترك بجانب اسمه في القائمة (١٧ ديسمبر ٢٠٢٦ — المالك: «اضافة علامة امام المشتركين الي بيه اطفاء مجدول الي بي اطفاء محدد الي بي
/// تفعيل تلقائي رمز تمثل هلشي»، ثمّ «مع امكانيه النقر ع العلامه وشرح شنو تخص»، ثمّ على المقترح «تمام هاهيه اشتغل» ⇒ ستّ علامات).
///
/// المصادر كلّها موجودة: بوّابات الأقسام نفسها (قوائمها كاملةً، تُقرأ مرّةً كلّ ٥ دقائق وتُصفَّر مع الجلسة) — «التعطيل المجدول»
/// ([DisableScheduleState])، «التفعيل التلقائي» ([AutoActivateState])، «التمديد التلقائي» ([AutoExtendState]) — و«مواعيد الإيقاف»
/// (`/v2/debt-cutoff/upcoming?with=remind`: مهلة الدين و«إيقاف بتاريخ» و«موعد التسديد» بقائمةٍ واحدة) بكاشٍ هنا ([DcUpcomingMarks]).
/// لا نداءَ لمن لا يملك القسم (الموظّف بلا مفتاحه) ولا لقسمٍ مطفأ لصفحته.
///
/// «كل الشركات» (٢١ ديسمبر — المالك: «بالرموز مال مؤقت والمجدولات وهالامور هاي ما معممه بكل الشركات، هاي هم لازم تعممها»): صفٌّ بمفتاح
/// شركةٍ يأخذ علامات شركته وحدها — مصادرها تُقرأ لكلّ شركةٍ بطلبها الموجَّه ([SubscriberMarks.warmCompanies])، ومعها مواعيد شارة «يُوقَف»
/// بشريط الدين ([DcManualMarks.putFor]). كانت صفوف الوضع كلّها بلا علامات.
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
      // البوّابة تسأل بلا صفوف ⇒ القائمة الكاملة للعلامات بعدها، لصفحةٍ قسمها مفتوحٌ لها (٢١ ديسمبر)
      () async {
        await DisableScheduleState.ensureFresh(force: force);
        if (DisableScheduleState.on) await DsMarksList.ensureFresh(force: force);
      }()
          .then(bump),
      AutoActivateState.ensureFresh(force: force).then(bump),
      AutoExtendState.ensureFresh(force: force).then(bump),
      // «مواعيد الإيقاف» بعد جواب /me (مفتوحٌ لصفحتي وأراه) — ومعها مواعيد شارة «يُوقَف» بشريط الدين (كانت تُقرأ من صفحة المشترك وحدها)
      () async {
        await DebtCutoffState.ensureFresh();
        if (!DcUpcomingMarks.allowed) return;
        await Future.wait<void>([DcUpcomingMarks.ensureFresh(force: force), DcManualMarks.load(force: force)]);
      }()
          .then(bump),
    ]).catchError((Object _) => const <void>[]);
  }

  static Object? _srcDs, _srcAa, _srcAx, _srcDc;
  static Map<String, List<SubMark>> _index = const {};

  /// علامات [sub] بترتيبٍ ثابت (الإيقاف أوّلاً ثمّ التلقائيّ). صفٌّ بمفتاح شركة ⇒ علامات شركته وحدها ([warmCompanies]).
  static List<SubMark> of(Subscriber sub, {DateTime? now}) {
    final key = sub.companyKey;
    if (key != null) return _lookup(_companyIndex(key, now: now), sub);
    final o = debugOverride;
    if (o != null) return o[sub.username] ?? const [];
    _rebuildIfNeeded(now: now);
    return _lookup(_index, sub);
  }

  static List<SubMark> _lookup(Map<String, List<SubMark>>? index, Subscriber sub) {
    if (index == null) return const [];
    final byIdx = sub.idx == null ? null : index['i:${sub.idx}'];
    if (byIdx != null) return byIdx;
    return index['u:${sub.username.toLowerCase()}'] ?? const [];
  }

  /// للّقطات وحدها: علاماتٌ جاهزة باليوزر بدل المصادر.
  @visibleForTesting
  static Map<String, List<SubMark>>? debugOverride;

  @visibleForTesting
  static void debugInvalidate() {
    _srcDs = _srcAa = _srcAx = _srcDc = null;
    _index = const {};
    for (final c in _co.values) {
      c.index = null;
    }
  }

  // ── «كل الشركات» (٢١ ديسمبر): مصادر كلّ شركةٍ بمفتاحها ──

  static final Map<String, _CoMarks> _co = {};
  static final Map<String, Future<void>> _coInflight = {};
  static int _coEpoch = 0;
  static const _coTtl = Duration(minutes: 3);
  static const _coCooldown = Duration(minutes: 1);

  /// مصادر العلامات ومواعيد «يُوقَف» لكلّ شركةٍ ظهرت صفوفها، بطلبها الموجَّه ([CompanyRoute.run]) — كلٌّ بمدّته، وتعذّرٌ يُعاد بعد دقيقة،
  /// وكتابةٌ موجَّهة على شركةٍ ([companyTouched]) تجعل قراءتها التالية طازجة. الأقسام كما يخدمها الخادم (companyRoutingAllow):
  /// التعطيل المجدول ومواعيد الإيقاف للساس وايرث لنك والمُضافة، والتفعيل/التمديد التلقائي للساس وايرث لنك؛ فايبر اكس والوطنيّ القديم بلا
  /// طلب. [may]: صلاحيّة الموظّف في تلك الصفحة (`MergedMode.pagePermAny`؛ غيابه ⇒ يُسأل الخادم وهو يحكم).
  static Future<void> warmCompanies(Iterable<MergedCompany> companies,
      {bool force = false, bool Function(String key, List<String> perms)? may}) {
    void bump([Object? _]) => version.value++;
    final byKey = {for (final c in companies) c.key: c};
    return Future.wait<void>([
      for (final c in byKey.values) _ensureCompany(c, force: force, may: may).then(bump),
    ]).catchError((Object _) => const <void>[]);
  }

  static Future<void> _ensureCompany(MergedCompany c, {required bool force, bool Function(String key, List<String> perms)? may}) {
    final key = c.key;
    if (!CompanyRoute.keyRe.hasMatch(key)) return Future<void>.value();
    final p = c.provider;
    final listsOn = p == MergedProvider.sas4 || p == MergedProvider.earthlink || p == MergedProvider.kit;
    final autoOn = p == MergedProvider.sas4 || p == MergedProvider.earthlink;
    if (!listsOn) return Future<void>.value();
    final running = _coInflight[key];
    if (running != null) return running;
    final now = DateTime.now();
    final cur = _co[key];
    if (!force && cur != null) {
      final at = cur.at;
      if (at != null && now.difference(at) < _coTtl) return Future<void>.value();
      final failed = cur.failedAt;
      if (failed != null && now.difference(failed) < _coCooldown) return Future<void>.value();
    }
    bool ok(List<String> perms) => may?.call(key, perms) ?? true;
    final epoch = _coEpoch;
    late final Future<void> run;
    run = CompanyRoute.run(
      key,
      () => _fetchCompany(key, epoch,
          ds: ok(const [kDsPerm, 'subscribers.view']), aa: autoOn && ok(const [kAaPerm]), ax: autoOn && ok(const [kAxPerm])),
    ).whenComplete(() {
      if (identical(_coInflight[key], run)) {
        // إزالةٌ بجسمٍ لا بسهم: remove تُرجع المستقبل نفسه، وإرجاعه من whenComplete يجعله ينتظر نفسه
        _coInflight.remove(key);
      }
    });
    _coInflight[key] = run;
    return run;
  }

  /// قراءات الشركة الأربع معاً داخل منطقتها الموجَّهة. جزءٌ تعذّر يُبقي آخر ما عُرف منه (لا تختفي علامةٌ بعثرة شبكة) ويُعاد بعد دقيقة.
  static Future<void> _fetchCompany(String key, int epoch, {required bool ds, required bool aa, required bool ax}) async {
    final dsF = ds ? DisableScheduleApi.list() : null;
    final aaF = aa ? AutoActivateApi.list(strict: true) : null;
    final axF = ax ? AutoExtendApi.list() : null;
    final dcF = _dcPart();
    final dsR = await dsF;
    final aaR = await aaF;
    final axR = await axF;
    final dcR = await dcF;
    if (epoch != _coEpoch) return;
    final c = _co[key] ??= _CoMarks();
    var failed = false;
    if (dsR == null) {
      c.ds = null;
    } else if (dsR.ok && dsR.data != null) {
      c.ds = dsR.data;
    } else {
      failed = true;
    }
    if (aaR == null) {
      c.aa = null;
    } else if (aaR.ok && aaR.data != null) {
      c.aa = aaR.data;
    } else {
      failed = true;
    }
    if (axR == null) {
      c.ax = null;
    } else if (axR.ok && axR.data != null) {
      c.ax = axR.data;
    } else {
      failed = true;
    }
    // «مواعيد الإيقاف»: قسمٌ مطفأ أو لا يراه ⇒ بلا علامات (ok بلا جدول)؛ تعذّر /me ⇒ يبقى المعروف
    if (dcR.ok || dcR.sched != null) c.dc = dcR.sched;
    final manual = dcR.manual;
    if (manual != null) DcManualMarks.putFor(key, manual);
    if (!dcR.ok) failed = true;
    c.index = null;
    final now = DateTime.now();
    c.at = failed ? null : now;
    c.failedAt = failed ? now : null;
  }

  /// «مواعيد الإيقاف» لشركة المنطقة: /me أوّلاً (القسم مفتوحٌ لصفحتها وأراه)، ثمّ الجدول القادم ومواعيد «إيقاف بتاريخ» معاً.
  static Future<({bool ok, DcSchedule? sched, List<DcManual>? manual})> _dcPart() async {
    final me = await DebtCutoffApi.me();
    if (me == null) return (ok: false, sched: null, manual: null);
    if (!me.featureEnabled || !me.canView) return (ok: true, sched: null, manual: const <DcManual>[]);
    final upF = DebtCutoffScheduleApi.upcoming(withRemind: true);
    final manF = DebtCutoffManualApi.list();
    final DcResult<DcSchedule> up = await upF;
    final DcResult<DcManualList> man = await manF;
    final upOk = up.ok && up.data != null;
    final manOk = man.ok && man.data != null;
    return (ok: upOk && manOk, sched: upOk ? up.data : null, manual: manOk ? man.data!.items : null);
  }

  static Map<String, List<SubMark>>? _companyIndex(String key, {DateTime? now}) {
    final c = _co[key];
    if (c == null) return null;
    if (now != null) return _buildIndex(c.ds, c.aa, c.ax, c.dc, now: now);
    return c.index ??= _buildIndex(c.ds, c.aa, c.ax, c.dc);
  }

  /// كتابةٌ موجَّهة على الشركة [key] (`CompanyRoute.onWrite`) — جدولٌ ضُبط أو دينٌ سُدّد ⇒ قراءتها التالية طازجة.
  static void companyTouched(String key) {
    final c = _co[key];
    if (c == null) return;
    c.at = null;
    c.failedAt = null;
  }

  /// تبديل شركةٍ أو خروج (`MergedMode.reset`): لا يرث أحدٌ علامات شركات سابقه ولا مواعيدها.
  static void resetCompanies() {
    _coEpoch++;
    _co.clear();
    _coInflight.clear();
    DcManualMarks.resetCompanies();
    version.value++;
  }

  static void _rebuildIfNeeded({DateTime? now}) {
    final ds = DsMarksList.current.value;
    final aa = AutoActivateState.gate.value;
    final ax = AutoExtendState.gate.value;
    final dc = DcUpcomingMarks.allowed ? DcUpcomingMarks.current.value : null;
    if (identical(ds, _srcDs) && identical(aa, _srcAa) && identical(ax, _srcAx) && identical(dc, _srcDc) && now == null) return;
    _srcDs = ds;
    _srcAa = aa;
    _srcAx = ax;
    _srcDc = dc;
    _index = _buildIndex(ds, aa, ax, dc, now: now);
  }

  /// الفهرس من المصادر الأربعة (`i:<idx>` و`u:<اليوزر>`) — للمفتوحة ولكلّ شركة بالمنطق نفسه.
  static Map<String, List<SubMark>> _buildIndex(DsList? ds, AaList? aa, AxList? ax, DcSchedule? dc, {DateTime? now}) {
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
    return {
      for (final e in out.entries)
        e.key: [for (final k in SubMarkKind.values) if (e.value[k] != null) e.value[k]!],
    };
  }
}

/// مصادر علامات شركةٍ واحدة في «كل الشركات» وفهرسها (يُبنى عند أوّل طلبٍ بعد كلّ قراءة).
class _CoMarks {
  DsList? ds;
  AaList? aa;
  AxList? ax;
  DcSchedule? dc;
  DateTime? at;
  DateTime? failedAt;
  Map<String, List<SubMark>>? index;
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
