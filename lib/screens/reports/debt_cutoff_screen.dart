import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/debt_cutoff_api.dart';
import '../../api/company_route.dart';
import '../../api/debt_cutoff_rules_api.dart';
import '../../api/managers_api.dart';
import '../../api/packages_api.dart';
import '../../core/util/format.dart' show kCurrencyCode;
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/permission_locked.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../models/merged_company.dart' show MergedProvider;
import '../../services/merged_mode.dart';
import '../../widgets/merged_section.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/delivery_channels.dart';
import 'debt_cutoff_exempt_sheet.dart';
import '../../api/debt_cutoff_schedule_api.dart' show DebtCutoffScheduleApi;
import '../debt_cutoff/dc_postpone_sheet.dart';
import 'debt_cutoff_rules_screen.dart';
import 'debt_cutoff_manual_screen.dart';
import '../../api/debt_cutoff_manual_api.dart';
import 'v2/report_kit.dart';
import '../../core/widgets/fit_line.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «إيقاف المدينين» (٢٩ نوفمبر — المالك: «تمام الامور طيبه كمل التطبيق»): الصفحة نفسها في الموقع (client-v2
/// `pages/reports/DebtCutoff.tsx`) على عُدّة التقارير الموحّدة.
///
/// من خلصت مهلته («إيقاف» بتأكيدٍ باسمه / «أجّل 3 أيّام» / «لا يطفى أبداً»)، ومن أوقفناه («شغّله الآن» ومهلته الجديدة)، ومن اقتربت
/// مهلته، و«راجع حسابه» (دينه لا يطابق رصيده — لا يطفى). الإعدادات بمعاينةٍ قبل الحفظ، والمهلة لكلّ نوع خياراً أو أيّاماً معيّنة.
/// لا ينطفي أحدٌ بلا ضغطة الوكيل إلّا بـ«تلقائي» يختاره هو. القائمة صفحاتٌ من الخادم بمرشّحها و«عرض المزيد»، والعدّادات ومجموع
/// المستحقّ من الخادم للكلّ. الموظّف بلا «إيقاف الحساب» يرى الأزرار مقفلةً بمكانها، وبلا «تعديل الإعدادات» زرّها مقفل.
class DebtCutoffScreen extends StatefulWidget {
  const DebtCutoffScreen({super.key});

  static String get title => tl('إيقاف المدينين');

  /// «كل الشركات» (١٧ ديسمبر — المالك: «اكو هواي ميزات ما مفتوحة بالشركتين… حتى تعممها»): الصفحة نفسها للشركة المختارة بمكانها
  /// (قراءاتها بمفتاحها — companyRoutingAllow dc-*)، وقرار مشتركٍ واحد بنافذته في شركته (الإيقاف والتشغيل والتأجيل و«لا يُوقَف»)،
  /// وإعداداتها وقواعدها و«مواعيد الإيقاف» لها صراحةً. كتابتها الموجَّهة غير مُعلَنة (routed_writes ليس true) ⇒ كلّها مقفلةٌ بمكانها
  /// بسببه، والجماعيّ («إيقاف الكلّ»، التحديد، الإضافة بالبحث) للمفتوحة وحدها.
  static Widget mergedPage() => MergedSection(
      prefixes: const ['/api/v2/debt-cutoff'],
      perms: const ['subscribers.view'],
      lockTitle: title,
      serves: (c) => c.provider == MergedProvider.sas4 || c.provider == MergedProvider.earthlink || c.provider == MergedProvider.kit,
      servesNote: tl('هذه الشركة لا تعطي إيقاف المشترك من هنا — «إيقاف المدينين» غير ممكنٍ لها'),
      child: const DebtCutoffScreen());

  @override
  State<DebtCutoffScreen> createState() => _DebtCutoffScreenState();
}

/// المرشّحات بترتيب الموقع — `null` = الكلّ.
const List<(DcStatus?, String)> _filters = [
  (DcStatus.due, 'انتهت مهلته'),
  (DcStatus.disabled, 'موقوف'),
  (DcStatus.warn, 'خلال يوم'),
  (DcStatus.watch, 'ضمن المهلة'),
  (DcStatus.mismatch, 'يحتاج مراجعة'),
  (null, 'الكلّ'),
];

AppTone _toneOf(DcStatus s) => switch (s) {
      DcStatus.due => AppTone.danger,
      DcStatus.disabled => AppTone.neutral,
      DcStatus.warn => AppTone.warning,
      DcStatus.watch => AppTone.info,
      DcStatus.mismatch => AppTone.warning,
    };

class _DebtCutoffScreenState extends State<DebtCutoffScreen> {
  // شركة القسم ⇒ صلاحيّاتها تُقرأ لها (initState)؛ والمفتوحة كما كانت
  DcMe? _me;

  /// آخر ردٍّ للقائمة — الإعدادات والعدّادات منه.
  DcList? _page;

  /// قواعد «الإيقاف المجدول» لبطاقتها (null = لم تُقرأ أو تعذّرت — البطاقة تبقى وتفتح الشاشة).
  DcRules? _rules;

  /// «مواعيد الإيقاف» (١٠ ديسمبر): من حدّدت له «إيقاف بتاريخ» — null = لم تُقرأ (البطاقة تقول فارغة).
  DcManualList? _manual;
  final List<DcItem> _items = [];
  DcStatus? _filter = DcStatus.due;
  bool _loading = true;
  bool _listLoading = false;
  bool _moreBusy = false;
  bool _busy = false;
  String? _error;
  int _gen = 0;

  /// «لا يطفى» (٩ ديسمبر): قائمة المستثنين لبطاقتها (null = لم تُقرأ أو تعذّرت — لا بطاقة)، وطيّها، والتحديد للمجموعة.
  List<DcExemptItem>? _exempts;
  bool _exemptOpen = false;
  bool _selecting = false;
  final Set<String> _picked = {};

  bool get _off => _page != null && !_page!.settings.enabled;
  bool get _canToggle => (_me?.canToggle ?? false) && _routedLock == null;
  bool get _canManage => (_me?.canManage ?? false) && _routedLock == null;

  /// «كل الشركات»: شركة القسم المعروضة (null = المفتوحة، أو خارج الوضع).
  String? get _key => MergedSection.routeKeyOf(context);

  /// شركة القسم وكتابتها لا تُقبل الآن ⇒ سبب القفل (القراءة باقية): «كل الصفحات» للموظّف، أو routed_writes غير مُعلَن.
  String? get _routedLock {
    final key = _key;
    if (key == null) return null;
    return MergedOps.writeLockAt(key) ?? (_page?.routedWrites == true ? null : tl('من صفحتها الآن — افتحها وحدها من «شركاتي»'));
  }

  /// «الإيقاف المجدول» قواعد ساس — شركة قسمٍ غيرها بلا بطاقة.
  bool get _rulesOk {
    final key = _key;
    return key == null || MergedMode.companyOf(key)?.provider == MergedProvider.sas4;
  }

  String _titled(String text) => MergedOps.withCompany(text, _key);

  /// العمل الجماعيّ بشركة القسم ⇒ يُرفض بسببه ويُرجع true (الخادم يقبل الموجَّه لمشتركٍ واحد)؛ والمفتوحة ⇒ false.
  bool _refuseBulk() {
    if (_key == null) return false;
    showNoPermission(context, action: true, message: tl('من «كل الشركات» لمشتركٍ واحد — للعمل الجماعيّ افتح الشركة وحدها من «شركاتي»'));
    return true;
  }

  @override
  void initState() {
    super.initState();
    _me = _key == null ? DebtCutoffState.last : null;
    _load();
  }

  Future<void> _load() async {
    final gen = ++_gen;
    setState(() => _error = null);
    final key = _key;
    // شركة القسم: صلاحيّاتها هناك — لا حالة المفتوحة ولا تُكتب فيها
    final me = key == null ? await DebtCutoffState.refresh() : await CompanyRoute.run(key, DebtCutoffApi.me);
    if (!mounted || gen != _gen) return;
    if (me == null) {
      setState(() {
        _loading = false;
        _listLoading = false;
        _error = tl('تعذّر جلب القائمة');
      });
      return;
    }
    _me = me;
    if (!me.featureEnabled) {
      setState(() {
        _loading = false;
        _listLoading = false;
        _page = null;
        _items.clear();
      });
      return;
    }
    var r = await dcAt(key, () => DebtCutoffApi.list(status: _filter));
    if (!mounted || gen != _gen) return;
    // مطفأة بإعدادات الوكيل ⇒ الخادم لا يرسل إلّا من أوقفناه: قائمةٌ واحدة بلا مرشّح
    if (r.ok && !r.data!.settings.enabled && _filter != null) {
      r = await dcAt(key, () => DebtCutoffApi.list());
      if (!mounted || gen != _gen) return;
    }
    setState(() {
      _loading = false;
      _listLoading = false;
      if (!r.ok) {
        _error = r.message ?? tl('تعذّر جلب القائمة');
        return;
      }
      _page = r.data;
      _items
        ..clear()
        ..addAll(r.data!.items);
    });
    if (r.ok) {
      if (_rulesOk) _loadRules(gen);
      _loadExempts(gen);
      _loadManual(gen);
    }
  }

  /// بطاقة «مواعيد الإيقاف»: قراءةٌ خفيفة بعد القائمة، وتحدّث علامات المؤقّت بقائمة المشتركين.
  Future<void> _loadManual(int gen) async {
    final key = _key;
    final r = await dcAt(key, DebtCutoffManualApi.list);
    if (!mounted || gen != _gen) return;
    setState(() => _manual = r.ok ? r.data : _manual);
    // علامات قائمة المشتركين للمفتوحة وحدها
    if (r.ok && key == null) DcManualMarks.put(r.data!.items);
  }

  /// بطاقة «لا يطفى»: قراءةٌ خفيفة بعد القائمة — فشلها لا يُظهر خطأً (البطاقة تغيب حتى القراءة التالية).
  Future<void> _loadExempts(int gen) async {
    final r = await dcAt(_key, DebtCutoffApi.exemptList);
    if (!mounted || gen != _gen) return;
    setState(() => _exempts = r.ok ? r.data : null);
  }

  /// بطاقة «الإيقاف المجدول»: قراءةٌ خفيفة بعد القائمة — فشلها لا يُظهر خطأً (البطاقة تفتح الشاشة وهي تقرأ من جديد).
  Future<void> _loadRules(int gen) async {
    final r = await dcAt(_key, DebtCutoffRulesApi.list);
    if (!mounted || gen != _gen) return;
    setState(() => _rules = r.ok ? r.data : null);
  }

  Future<void> _openRules() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => DebtCutoffRulesScreen(canManage: _canManage, masterEnabled: !_off, routeKey: _key),
    ));
    if (mounted) _load();
  }

  Future<void> _more() async {
    if (_moreBusy || _page == null) return;
    final gen = _gen;
    setState(() => _moreBusy = true);
    final r = await dcAt(_key, () => DebtCutoffApi.list(status: _off ? null : _filter, offset: _items.length));
    if (!mounted || gen != _gen) return;
    setState(() {
      _moreBusy = false;
      if (!r.ok) {
        showSheetSnack(context, r.message ?? tl('تعذّر جلب القائمة'), isError: true);
        return;
      }
      _page = r.data;
      final seen = {for (final it in _items) it.sub};
      _items.addAll(r.data!.items.where((it) => !seen.contains(it.sub)));
    });
  }

  void _setFilter(DcStatus? f) {
    if (f == _filter) return;
    HapticFeedback.selectionClick();
    setState(() {
      _filter = f;
      _items.clear();
      _listLoading = true;
    });
    _load();
  }

  /// كلّ أزرار السطور: بلا «إيقاف الحساب» ⇒ رسالة «ليس لديك صلاحيّة» (مقفلةٌ بمكانها)؛ وواحدةٌ في كلّ مرّة.
  Future<void> _guard(Future<void> Function() run) async {
    // شركة القسم وكتابتها لا تُقبل الآن ⇒ سببها هو (لا «ليس لديك صلاحيّة»)
    final why = _routedLock;
    if (why != null) {
      showNoPermission(context, action: true, message: why);
      return;
    }
    if (!_canToggle) {
      showNoPermission(context, action: true);
      return;
    }
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await run();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _say(String text, {bool error = false}) {
    if (mounted) showSheetSnack(context, text, isError: error);
  }

  /// نتيجة الإيقاف بسطرٍ واحد: من انطفى، ومن تعذّر وسببه، أو «ما بقي أحد مستحقّاً».
  void _sayDisabled(int done, List<DcActOne> failed) {
    if (failed.isNotEmpty) {
      final why = failed.first.message ?? '';
      _say(tl('{0}تعذّر إيقاف {1}{2}', [done > 0 ? tl('أُوقف {0} مشترك — و', [done]) : '', failed.length, why.isEmpty ? '' : ': $why']), error: true);
    } else if (done > 0) {
      _say(tl('أُوقف {0} مشترك', [done]));
    } else {
      _say(tl('لم يبقَ أحدٌ مستحقّاً — ربّما سدّد'));
    }
  }

  Future<void> _disable(DcItem it) => _guard(() async {
        final who = dcWho(it);
        final ok = await showConfirmSheet(
          context,
          title: tl('إيقاف المشترك'),
          subtitle: _titled(who.title),
          message: tl('إيقاف {0} الآن؟ يعود للعمل حين يسدّد.', [who.title]),
          confirmLabel: tl('إيقاف'),
          icon: LucideIcons.powerOff300,
          tone: AppTone.warning,
        );
        if (ok != true || !mounted) return;
        final key = _key;
        // شركة القسم: مشتركٌ واحد بنافذته (idx واليوزر ومفتاحه)
        final r = key == null
            ? await DebtCutoffApi.disable([it.sub])
            : await MergedOps.writeAt(key, it.idx, () => DebtCutoffApi.disable([it.sub], idx: it.idx, username: it.username));
        if (!mounted) return;
        if (!r.ok) {
          _say(r.message ?? tl('تعذّر الإيقاف — أعد المحاولة'), error: true);
        } else {
          _sayDisabled(r.data!.done, r.data!.failed);
        }
        await _load();
      });

  Future<void> _disableAll() => _guard(() async {
        if (_refuseBulk()) return;
        final n = _page?.counts.due ?? 0;
        final ok = await showConfirmSheet(
          context,
          title: tl('إيقاف الكلّ'),
          message: tl('إيقاف {0} مشترك الآن؟ يعودون للعمل حين يسدّدون.', [n]),
          confirmLabel: tl('إيقاف الكلّ ({0})', [n]),
          icon: LucideIcons.powerOff300,
          tone: AppTone.warning,
        );
        if (ok != true || !mounted) return;
        // المستحقّون كلّهم من الخادم (لا الصفحة المحمَّلة وحدها)، ثمّ الإيقاف دفعاتٍ بحدّ الخادم
        final all = await DebtCutoffApi.allDue();
        if (!mounted) return;
        if (!all.ok) {
          _say(all.message ?? tl('تعذّر جلب المستحقّين'), error: true);
          return;
        }
        final subs = [for (final it in all.data!) it.sub];
        var done = 0;
        final failed = <DcActOne>[];
        for (var i = 0; i < subs.length; i += DebtCutoffApi.maxBatch) {
          final r = await DebtCutoffApi.disable(subs.sublist(i, math.min(i + DebtCutoffApi.maxBatch, subs.length)));
          if (!mounted) return;
          if (!r.ok) {
            _say(r.message ?? tl('تعذّر الإيقاف — أعد المحاولة'), error: true);
            await _load();
            return;
          }
          done += r.data!.done;
          failed.addAll(r.data!.failed);
        }
        _sayDisabled(done, failed);
        await _load();
      });

  /// «أجّل» (١٦ ديسمبر — «مواعيد الإيقاف»): المدّة والسبب بورقة التأجيل، فيُسجَّل باسم من فعله (كان «أجّل 3 أيّام» بلا سبب).
  Future<void> _postpone(DcItem it) => _guard(() async {
        final d = await showDcDecisionSheet(context, title: _titled(dcWho(it).title), baseMs: it.postponedUntilMs);
        if (d == null || !mounted) return;
        final key = _key;
        final r = key == null
            ? await DebtCutoffScheduleApi.postpone([it.sub], d.days!, reason: d.reason, note: d.note)
            : await MergedOps.writeAt(key, it.idx,
                () => DebtCutoffScheduleApi.postpone([it.sub], d.days!, reason: d.reason, note: d.note, idx: it.idx, username: it.username));
        if (!mounted) return;
        if (!r.ok) {
          _say(r.message ?? tl('تعذّر التأجيل'), error: true);
        } else if (r.data!.postponed == 0) {
          _say(tl('لم يُؤجَّل — لا موعد إيقافٍ له الآن (ربّما سدّد)'), error: true);
        } else {
          _say(tl('تأجّل إيقافه حتى {0}', [dcDay(r.data!.untilMs)]));
        }
        await _load();
      });

  Future<void> _exempt(DcItem it, bool on) => on
      ? _openExempt(_key == null ? DcExemptTarget.sub(it.sub) : DcExemptTarget.subscriber(idx: it.idx, username: it.username), dcWho(it).title)
      : _unexempt(it.sub);

  /// رجوعه ضمن الإيقاف (سطر القائمة أو بطاقة «لا يطفى»). شركة القسم: بـidx واليوزر بنافذته (لا مفتاح الدفتر).
  Future<void> _unexempt(String sub) => _guard(() async {
        final key = _key;
        ({String? idx, String? username})? who;
        if (key != null) {
          for (final x in _exempts ?? const <DcExemptItem>[]) {
            if (x.sub == sub) who = (idx: x.idx, username: x.username);
          }
          for (final x in _items) {
            if (who == null && x.sub == sub) who = (idx: x.idx, username: x.username);
          }
        }
        final w = who;
        final r = key == null
            ? await DebtCutoffApi.exempt(sub, false)
            : w == null || w.idx == null
                ? DcResult<bool>(message: tl('تعذّر معرفة المشترك في شركته — افتحه من «المشتركين» ثمّ حاول'))
                : await MergedOps.writeAt(key, w.idx, () async {
                    final x = await DebtCutoffApi.exemptSet(DcExemptTarget.subscriber(idx: w.idx, username: w.username), false);
                    return x.ok ? const DcResult<bool>(data: true) : DcResult<bool>(message: x.message, code: x.code);
                  });
        if (!mounted) return;
        _say(r.ok ? tl('رجع ضمن الإيقاف') : r.message ?? tl('تعذّر الحفظ'), error: !r.ok);
        await _load();
      });

  /// ورقة «لا يطفى» (المدّة والسبب) لسطرٍ أو للمحدَّدين — ثمّ نصّ ما حُفظ والقائمة من جديد.
  Future<void> _openExempt(DcExemptTarget target, String title) => _guard(() async {
        final key = _key;
        // شركة القسم: مشتركٌ واحد بنافذته (المجموعات للمفتوحة وحدها)
        if (key != null && (target.subs != null || target.targets != null || target.sub != null)) {
          _refuseBulk();
          return;
        }
        if (key != null && target.idx == null) {
          _say(tl('تعذّر معرفة المشترك في شركته — افتحه من «المشتركين» ثمّ حاول'), error: true);
          return;
        }
        final idx = target.idx;
        final r = key == null
            ? await showDcExemptSheet(context, target: target, title: title)
            : await showDcExemptSheet(
                context,
                target: target,
                title: _titled(title),
                send: (t, on, {reason, days, until, maxDebt}) =>
                    MergedOps.writeAt(key, idx, () => DebtCutoffApi.exemptSet(t, on, reason: reason, days: days, until: until, maxDebt: maxDebt)),
              );
        if (r == null || !mounted) return;
        _say(dcExemptSavedText(r));
        setState(() {
          _selecting = false;
          _picked.clear();
        });
        await _load();
      });

  /// «أضف مشتركين بالبحث» (البند ١؛ ٩ ديسمبر: «تحديد اكثر من شخص بنفس اللحضه يعني يضيف دفعه وحده ناس»): بحث الشركة ⇒ المحدَّدون ⇒
  /// ورقة «لا يطفى» لهم — واحدٌ كصفحة المشترك ({idx, username})، وأكثر دفعةً واحدة ({targets}). من لا دين عليه يُستثنى مسبقاً.
  Future<void> _addExempt() async {
    // البحث في مشتركي المفتوحة — شركة القسم من صفحتها
    final why = _routedLock;
    if (_key != null) {
      showNoPermission(context, action: true, message: why ?? tl('من «كل الشركات» لمشتركٍ واحد — للعمل الجماعيّ افتح الشركة وحدها من «شركاتي»'));
      return;
    }
    final hits = await showDcAddExemptSheet(
      context,
      exempt: {
        for (final x in _exempts ?? const <DcExemptItem>[]) ...[(x.username ?? x.sub).toLowerCase(), if ((x.idx ?? '').isNotEmpty) '#${x.idx}'],
      },
    );
    if (hits == null || hits.isEmpty || !mounted) return;
    if (hits.length == 1) {
      final h = hits.single;
      await _openExempt(DcExemptTarget.subscriber(idx: h.idx, username: h.username), h.name.isNotEmpty ? h.name : h.username);
    } else {
      await _openExempt(
        DcExemptTarget.targets([for (final h in hits) (idx: h.idx, username: h.username)]),
        tl('{0} مشترك', [hits.length]),
      );
    }
  }

  void _toggleSelecting() {
    HapticFeedback.selectionClick();
    setState(() {
      _selecting = !_selecting;
      _picked.clear();
    });
  }

  void _togglePick(String sub) => setState(() => _picked.contains(sub) ? _picked.remove(sub) : _picked.add(sub));

  Future<void> _enable(DcItem it) => _guard(() async {
        final key = _key;
        final r = key == null
            ? await DebtCutoffApi.enable([it.sub])
            : await MergedOps.writeAt(key, it.idx, () => DebtCutoffApi.enable([it.sub], idx: it.idx, username: it.username));
        if (!mounted) return;
        if (!r.ok) {
          _say(r.message ?? tl('تعذّر التشغيل — أعد المحاولة'), error: true);
        } else if (r.data!.done == 0) {
          final f = r.data!.results.isEmpty ? null : r.data!.results.first;
          _say(f?.message ?? tl('تعذّر التشغيل — أعد المحاولة'), error: true);
        } else {
          final g = r.data!.results.where((y) => y.ok && y.untilMs != null).firstOrNull;
          _say(g != null ? tl('عاد للعمل — مهلته الجديدة حتى {0}', [dcDay(g.untilMs)]) : tl('عاد للعمل'));
        }
        await _load();
      });

  Future<void> _openSettings() async {
    final why = _routedLock;
    if (why != null) {
      showNoPermission(context, action: true, message: why);
      return;
    }
    if (!_canManage) {
      showNoPermission(context, action: true);
      return;
    }
    final s = _page?.settings;
    if (s == null) return;
    final saved = await showDebtCutoffSettingsSheet(context, current: s, routeKey: _key);
    if (saved == null || !mounted) return;
    _say(saved.enabled ? tl('حُفظت — «إيقاف المدينين» مفعّلة') : tl('أُطفئت'));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final showSettings = (_me?.featureEnabled ?? false) && _page != null;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        title: FitTitle(DebtCutoffScreen.title, style: AppType.title(color: AppColors.textHi)),
        actions: [
          if (showSettings)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: Sp.sm),
              // بأضيق شاشة بخطٍّ عريض لا يتّسع العنوان بجانب «الإعدادات» كلمةً ⇒ الأيقونة وحدها (والتلميح يقولها) — بالعرض المعتاد كما كان
              child: _settingsCompact(context)
                  ? IconButton(
                      key: const ValueKey('dc-settings-open'),
                      tooltip: tl('الإعدادات'),
                      onPressed: _openSettings,
                      icon: Icon(_canManage ? LucideIcons.settings2300 : LucideIcons.lock300, size: 18),
                      color: _canManage ? AppColors.brand : LockedStyle.title,
                    )
                  : TextButton.icon(
                      key: const ValueKey('dc-settings-open'),
                      onPressed: _openSettings,
                      icon: Icon(_canManage ? LucideIcons.settings2300 : LucideIcons.lock300, size: 16),
                      label: Text(tl('الإعدادات')),
                      style: TextButton.styleFrom(foregroundColor: _canManage ? AppColors.brand : LockedStyle.title),
                    ),
            ),
        ],
      ),
      body: SafeArea(child: _body()),
    );
  }

  /// العنوان بحجمه كاملاً + «الإعدادات» كلمةً + زرّ الرجوع لا يتّسعون في عرض الشاشة ⇒ الإعدادات أيقونةً وحدها.
  bool _settingsCompact(BuildContext context) {
    double w(String text, TextStyle st) {
      final tp = TextPainter(
        text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(st)),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final x = tp.width;
      tp.dispose();
      return x;
    }

    final need = 56 + 16 + w(DebtCutoffScreen.title, AppType.title()) + 16 + w(tl('الإعدادات'), AppType.button()) + 16 + 8 + 24 + Sp.sm;
    return need > MediaQuery.sizeOf(context).width;
  }

  Widget _body() {
    if (_loading) return const LookLoading(child: Center(child: CircularProgressIndicator()));
    if (_error != null && _page == null) {
      return _Notice(
        key: const ValueKey('dc-error'),
        icon: LucideIcons.cloudAlert300,
        text: _error!,
        tone: AppColors.error,
        action: TextButton(key: const ValueKey('dc-retry'), onPressed: _load, child: Text(tl('أعد المحاولة'))),
      );
    }
    final me = _me;
    if (me == null || !me.featureEnabled || _page == null) {
      return _Notice(key: ValueKey('dc-off'), icon: LucideIcons.powerOff300, text: tl('«إيقاف المدينين» غير مفعّلة لحسابك بعد'));
    }
    final p = _page!;
    final s = p.settings;
    final c = p.counts;
    final showList = !_off || _items.isNotEmpty;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        key: const ValueKey('dc-page'),
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.huge),
        children: [
          if (_off) ...[
            _StartCard(canManage: _canManage, held: c.disabled, onOpen: _openSettings, lockReason: _routedLock),
            // القواعد تُجهَّز والميزة مطفأة (لا تشتغل حتى تُشغَّل — شاشتها تقول ذلك)
            const SizedBox(height: Sp.sm),
            if (_rulesOk) ...[
              _RulesCard(rules: _rules, onOpen: _openRules),
              const SizedBox(height: Sp.sm),
            ],
            DcManualCard(list: _manual, onChanged: () => _loadManual(_gen), routeKey: _key),
          ] else ...[
            // «شلون تشتغل» (المالك ١٠ ديسمبر: «اشوفها معقدة … شرحها مو واضح … ترتبها او توضحها اكثر»): ثلاث خطوات بكلامه، وتحتها
            // إعداداته الحاليّة بسطرٍ واحد (كان السطر وحده بلا شرح).
            _HowCard(
              key: const ValueKey('dc-settings-line'),
              settings: '${dcSettingsLine(s)}${s.appliesFromMs != null ? ' · منذ ${dcDay(s.appliesFromMs)}' : ''}',
              auto: s.auto,
            ),
            if (s.quietNow) ...[
              const SizedBox(height: Sp.sm),
              Container(
                key: const ValueKey('dc-quiet-now'),
                padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
                decoration: BoxDecoration(
                  color: AppColors.warning.withValues(alpha: 0.10),
                  border: Border.all(color: AppColors.warning.withValues(alpha: 0.35)),
                  borderRadius: BorderRadius.circular(R.lg),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(LucideIcons.moon300, size: 16, color: AppColors.warning),
                    const SizedBox(width: Sp.sm),
                    Expanded(
                      child: Text(
                        tl('اليوم بلا إطفاء — لا إيقاف تلقائيّ ولا جدولة اليوم، والإيقاف اليدويّ متاح'),
                        style: AppType.muted(color: AppColors.textHi).copyWith(height: 1.5),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: Sp.sm),
            RpHeroKpi(
              key: const ValueKey('dc-hero'),
              kpi: RpKpi(
                id: 'due',
                label: tl('انتهت مهلتهم'),
                value: c.due,
                display: c.due > 0 ? tl('{0} مشترك · {1}', [c.due, rpMoney(c.dueSum)]) : tl('{0} مشترك', [c.due]),
                icon: LucideIcons.userX300,
                tone: c.due > 0 ? RpTone.loss : RpTone.neutral,
                isCount: true,
              ),
              compareWith: '',
              spark: const [],
              note: s.auto ? tl('يوقفهم النظام نهاراً تلقائيّاً ويُشعرك') : tl('لا يُوقَف أحدٌ دون موافقتك — «إيقاف» أو «أجّل»'),
            ),
            const SizedBox(height: Sp.sm),
            RpKpiGrid(
              keyPrefix: 'dc-kpi-',
              compareWith: '',
              kpis: [
                RpKpi(id: 'disabled', label: tl('موقوفون بسبب الدين'), value: c.disabled, icon: LucideIcons.powerOff300, tone: RpTone.neutral, isCount: true),
                RpKpi(id: 'warn', label: tl('تنتهي مهلتهم خلال يوم'), value: c.warn, icon: LucideIcons.bellRing300, tone: RpTone.debt, isCount: true),
                RpKpi(id: 'watch', label: tl('ضمن المهلة'), value: c.watch, icon: LucideIcons.timer300, tone: RpTone.info, isCount: true),
                if (c.mismatch > 0)
                  RpKpi(
                    id: 'mismatch',
                    label: tl('حسابهم يحتاج مراجعة'),
                    value: c.mismatch,
                    icon: LucideIcons.triangleAlert300,
                    tone: RpTone.debt,
                    isCount: true,
                    hint: tl('لا يُوقَف أحدٌ منهم'),
                  ),
              ],
            ),
            const SizedBox(height: Sp.sm),
            if (_rulesOk) ...[
              _RulesCard(rules: _rules, onOpen: _openRules),
              const SizedBox(height: Sp.sm),
            ],
            DcManualCard(list: _manual, onChanged: () => _loadManual(_gen), routeKey: _key),
          ],
          if (showList) ...[
            const SizedBox(height: Sp.sm),
            RpCard(
              key: const ValueKey('dc-list-card'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  RpTitle(
                    icon: LucideIcons.userX300,
                    title: _off ? tl('موقوفون بسببها') : tl('المشتركون'),
                    tone: RpTone.neutral,
                    trailing: Text(
                      '${_off ? c.disabled : c.of(_filter)}',
                      key: const ValueKey('dc-list-count'),
                      style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (!_off) ...[
                    const SizedBox(height: Sp.sm),
                    Wrap(
                      key: const ValueKey('dc-filters'),
                      spacing: Sp.x6,
                      runSpacing: Sp.x6,
                      children: [
                        for (final (f, label) in _filters)
                          if (f == null || f == DcStatus.due || c.of(f) > 0)
                            _FilterPill(
                              key: ValueKey('dc-filter-${f?.name ?? 'all'}'),
                              label: label,
                              count: c.of(f),
                              selected: _filter == f,
                              onTap: () => _setFilter(f),
                            ),
                      ],
                    ),
                  ],
                  // التحديد الجماعيّ للمفتوحة وحدها
                  if (!_off && _canToggle && _items.isNotEmpty && _key == null) ...[
                    const SizedBox(height: Sp.sm),
                    Wrap(
                      key: const ValueKey('dc-select-bar'),
                      spacing: Sp.xs,
                      runSpacing: Sp.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TextButton.icon(
                          key: const ValueKey('dc-select'),
                          onPressed: _busy ? null : _toggleSelecting,
                          icon: Icon(_selecting ? LucideIcons.x300 : LucideIcons.listChecks300, size: 16),
                          label: Text(_selecting ? tl('إلغاء التحديد') : tl('تحديد')),
                        ),
                        if (_selecting) ...[
                          TextButton(
                            key: const ValueKey('dc-select-all'),
                            onPressed: () => setState(() => _picked
                              ..clear()
                              ..addAll(_items.map((it) => it.sub))),
                            child: Text(tl('حدّد الظاهرين ({0})', [_items.length])),
                          ),
                          OutlinedButton.icon(
                            key: const ValueKey('dc-select-exempt'),
                            onPressed: _picked.isEmpty || _busy
                                ? null
                                : () => _openExempt(DcExemptTarget.many(_picked.toList()), tl('{0} مشترك', [_picked.length])),
                            icon: const Icon(LucideIcons.shieldCheck300, size: 16),
                            label: Text(tl('لا يُوقَف للمحدَّدين ({0})', [_picked.length])),
                          ),
                        ],
                      ],
                    ),
                  ],
                  if (!_off && _filter == DcStatus.due && c.due > 1) ...[
                    const SizedBox(height: Sp.sm),
                    _ActButton(
                      key: const ValueKey('dc-disable-all'),
                      label: tl('إيقاف الكلّ ({0})', [c.due]),
                      icon: LucideIcons.powerOff300,
                      kind: _ActKind.danger,
                      // بشركة القسم: جماعيّ ⇒ للمفتوحة وحدها، مقفلٌ بمكانه بسببه
                      locked: !_canToggle || _key != null,
                      lockReason: _routedLock ?? (_key != null ? tl('من «كل الشركات» لمشتركٍ واحد — للعمل الجماعيّ افتح الشركة وحدها من «شركاتي»') : null),
                      busy: _busy,
                      onPressed: _disableAll,
                    ),
                  ],
                  const SizedBox(height: Sp.sm),
                  if (_listLoading)
                    const Padding(padding: EdgeInsets.all(Sp.xl), child: LookLoading(child: Center(child: CircularProgressIndicator())))
                  else if (_items.isEmpty)
                    Padding(
                      key: const ValueKey('dc-empty'),
                      padding: const EdgeInsets.symmetric(vertical: Sp.xl),
                      child: Text(
                        _filter == DcStatus.due ? tl('لا أحد انتهت مهلته الآن') : tl('لا أحد هنا'),
                        textAlign: TextAlign.center,
                        style: AppType.muted(color: AppColors.textMid),
                      ),
                    )
                  else ...[
                    for (final it in _items) ...[
                      _DcItemCard(
                        it: it,
                        canToggle: _canToggle,
                        lockReason: _routedLock,
                        busy: _busy,
                        selecting: _selecting,
                        picked: _picked.contains(it.sub),
                        onPick: () => _togglePick(it.sub),
                        onDisable: () => _disable(it),
                        onEnable: () => _enable(it),
                        onPostpone: () => _postpone(it),
                        onExempt: (on) => _exempt(it, on),
                      ),
                      const SizedBox(height: Sp.sm),
                    ],
                    if (_page!.hasMore)
                      TextButton(
                        key: const ValueKey('dc-more'),
                        onPressed: _moreBusy ? null : _more,
                        child: Text(_moreBusy ? tl('يحمّل…') : tl('عرض المزيد')),
                      ),
                  ],
                ],
              ),
            ),
          ],
          if (_exempts != null && (_exempts!.isNotEmpty || _canToggle)) ...[
            const SizedBox(height: Sp.sm),
            _ExemptCard(
              items: _exempts!,
              open: _exemptOpen,
              canToggle: _canToggle,
              lockReason: _routedLock,
              busy: _busy,
              onToggle: () => setState(() => _exemptOpen = !_exemptOpen),
              onRemove: (sub) => _unexempt(sub),
              onAdd: _addExempt,
            ),
          ],
        ],
      ),
    );
  }
}

/// بطاقة «لا يطفى»: كلّ المستثنين الآن (ومنهم من لا دين عليه) — مطويّةٌ بعددهم.
///
/// ٩ ديسمبر (ملاحظة المالك على نسخة 207: «لو تسوي العرض اقل وتحسن عرض المشترك وتسوي بحث وتحديد اكثر من شخص بنفس اللحضه»): الصفوف
/// صغيرة بشبكة (عمودٌ على الهاتف، وأكثر كلّما اتّسعت الشاشة — لا صفٌّ ممدودٌ بعرضها): الاسم وشارته، وتحته اليوزر ودينه، ثمّ السبب ومن
/// ومتى، و«رجّعه» زرٌّ صغير بطرفه (مقفلٌ بمكانه بلا «إيقاف الحساب»)؛ وخانة بحثٍ داخل القائمة حين تطول (> ٦)؛ و«أضف مشتركين بالبحث».
class _ExemptCard extends StatefulWidget {
  const _ExemptCard({
    required this.items,
    required this.open,
    required this.canToggle,
    required this.busy,
    required this.onToggle,
    required this.onRemove,
    required this.onAdd,
    this.lockReason,
  });
  final List<DcExemptItem> items;
  final bool open;
  final bool canToggle;
  final bool busy;
  final VoidCallback onToggle;
  final ValueChanged<String> onRemove;

  /// [_ActButton.lockReason] لـ«رجّعه».
  final String? lockReason;

  /// «أضف مشتركين بالبحث» (البند ١) — بصلاحيّة «إيقاف الحساب» وحدها (البطاقة لا تظهر فارغةً بلا صلاحيّة).
  final VoidCallback onAdd;

  @override
  State<_ExemptCard> createState() => _ExemptCardState();
}

class _ExemptCardState extends State<_ExemptCard> {
  final _filter = TextEditingController();

  /// أدنى عرضٍ لصفٍّ بالشبكة — دونه عمودٌ واحد.
  static const double _tileMin = 320;

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final items = widget.items;
    final open = widget.open;
    final canToggle = widget.canToggle;
    final shown = dcFilterExempt(items, _filter.text);
    return RpCard(
      key: const ValueKey('dc-exempt-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const ValueKey('dc-exempt-toggle'),
            onTap: widget.onToggle,
            borderRadius: BorderRadius.circular(R.md),
            child: Row(
              children: [
                Expanded(child: RpTitle(icon: LucideIcons.shieldCheck300, title: tl('لا يُوقَف'), tone: RpTone.neutral)),
                Text('${items.length}', key: const ValueKey('dc-exempt-count'), style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(width: Sp.xs),
                Icon(open ? LucideIcons.chevronUp300 : LucideIcons.chevronDown300, size: 18, color: AppColors.textMid),
              ],
            ),
          ),
          if (open && (canToggle || items.length > 6)) ...[
            const SizedBox(height: Sp.sm),
            LayoutBuilder(
              builder: (context, box) {
                final add = !canToggle
                    ? null
                    : OutlinedButton.icon(
                        key: const ValueKey('dc-exempt-add'),
                        onPressed: widget.busy ? null : widget.onAdd,
                        icon: const Icon(LucideIcons.userPlus300, size: 16),
                        label: Text(tl('أضف مشتركين بالبحث')),
                      );
                // بحثٌ داخل القائمة حين تطول
                final filter = items.length <= 6
                    ? null
                    : TextField(
                        key: const ValueKey('dc-exempt-filter'),
                        controller: _filter,
                        onChanged: (_) => setState(() {}),
                        textInputAction: TextInputAction.search,
                        style: AppType.body(color: AppColors.textHi),
                        decoration: InputDecoration(
                          hintText: tl('ابحث بالاسم أو اليوزر أو السبب'),
                          prefixIcon: const Icon(LucideIcons.search300, size: 16),
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                      );
                // الشاشة العريضة: الزرّ والخانة بسطرٍ واحد؛ الهاتف: الخانة بعرض البطاقة تحت الزرّ
                if (box.maxWidth >= 560) {
                  return Row(
                    children: [
                      if (add != null) add,
                      if (add != null && filter != null) const SizedBox(width: Sp.sm),
                      if (filter != null) SizedBox(width: 320, child: filter),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (add != null) Align(alignment: AlignmentDirectional.centerStart, child: add),
                    if (add != null && filter != null) const SizedBox(height: Sp.sm),
                    if (filter != null) filter,
                  ],
                );
              },
            ),
          ],
          if (open && items.isEmpty)
            Padding(
              key: const ValueKey('dc-exempt-empty'),
              padding: const EdgeInsets.symmetric(vertical: Sp.md),
              child: Text(tl('لا أحد مستثنىً الآن'), textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
            )
          else if (open && shown.isEmpty)
            Padding(
              key: const ValueKey('dc-exempt-nomatch'),
              padding: const EdgeInsets.symmetric(vertical: Sp.md),
              child: Text(tl('لا نتائج'), textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
            )
          else if (open) ...[
            const SizedBox(height: Sp.sm),
            LayoutBuilder(
              builder: (context, box) {
                // أعمدةٌ بقدر ما يسع العرض (حتى أربعة) — كلّ صفٍّ بعرضٍ واحد
                final cols = (box.maxWidth / _tileMin).floor().clamp(1, 4);
                final w = (box.maxWidth - Sp.sm * (cols - 1)) / cols;
                return Wrap(
                  key: const ValueKey('dc-exempt-grid'),
                  spacing: Sp.sm,
                  runSpacing: Sp.sm,
                  children: [
                    for (final x in shown)
                      SizedBox(
                        width: w,
                        child: _ExemptTile(
                            x: x, canToggle: canToggle, busy: widget.busy, lockReason: widget.lockReason, onRemove: () => widget.onRemove(x.sub)),
                      ),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

/// صفّ «لا يطفى» صغير: الاسم وشارته، وتحته اليوزر ودينه، ثمّ السبب ومن ومتى — و«رجّعه» بطرفه.
class _ExemptTile extends StatelessWidget {
  const _ExemptTile({required this.x, required this.canToggle, required this.busy, required this.onRemove, this.lockReason});
  final DcExemptItem x;
  final bool canToggle;
  final bool busy;
  final VoidCallback onRemove;
  final String? lockReason;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final small = AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.45);
    final named = (x.name ?? '').isNotEmpty;
    return Container(
      key: ValueKey('dc-exempt-item-${x.sub}'),
      padding: const EdgeInsetsDirectional.fromSTEB(Sp.md, Sp.sm, Sp.xs, Sp.sm),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: Sp.x6,
                  runSpacing: Sp.xxs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      named ? x.name! : (x.username ?? x.sub),
                      textDirection: named ? null : TextDirection.ltr,
                      style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
                    ),
                    ToneChip(key: ValueKey('dc-exempt-badge-${x.sub}'), label: dcExemptBadgeOf(untilMs: x.untilMs, maxDebt: x.maxDebt), tone: AppTone.success, dense: true),
                  ],
                ),
                if ((named && x.username != null) || x.debt > 0)
                  Wrap(
                    spacing: Sp.sm,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (named && x.username != null) Text(x.username!, textDirection: TextDirection.ltr, style: small),
                      if (x.debt > 0)
                        Text(dcIqd(x.debt), key: ValueKey('dc-exempt-debt-${x.sub}'), style: small.copyWith(color: AppColors.error, fontWeight: FontWeight.w700)),
                    ],
                  ),
                if (x.reason != null) Text(tl('السبب: {0}', [x.reason]), key: ValueKey('dc-exempt-reason-${x.sub}'), style: small),
                if (x.by != null || x.atMs != null)
                  Text(
                    [if (x.by != null) tl('بواسطة {0}', [x.by]), if (x.atMs != null) tl('منذ {0}', [dcDay(x.atMs)])].join(' · '),
                    style: AppType.micro(color: AppColors.textLow),
                  ),
              ],
            ),
          ),
          Tooltip(
            message: tl('أعِده ضمن الإيقاف'),
            child: TextButton.icon(
              key: ValueKey('dc-exempt-remove-${x.sub}'),
              onPressed: !canToggle ? () => showNoPermission(context, action: true, message: lockReason) : (busy ? null : onRemove),
              icon: Icon(!canToggle ? LucideIcons.lock300 : LucideIcons.undo2300, size: 14),
              label: Text(tl('أعِده')),
              style: TextButton.styleFrom(
                foregroundColor: !canToggle ? LockedStyle.title : AppColors.textMid,
                padding: const EdgeInsets.symmetric(horizontal: Sp.sm),
                minimumSize: const Size(0, 36),
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({super.key, required this.icon, required this.text, this.tone, this.action});
  final IconData icon;
  final String text;
  final Color? tone;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ListView(
      padding: const EdgeInsets.all(Sp.lg),
      children: [
        RpCard(
          child: Column(
            children: [
              Icon(icon, size: 28, color: tone ?? AppColors.textLow),
              const SizedBox(height: Sp.sm),
              Text(text, textAlign: TextAlign.center, style: AppType.body(color: tone ?? AppColors.textMid)),
              if (action != null) ...[const SizedBox(height: Sp.sm), action!],
            ],
          ),
        ),
      ],
    );
  }
}

class _StartCard extends StatelessWidget {
  const _StartCard({required this.canManage, required this.held, required this.onOpen, this.lockReason});
  final bool canManage;

  /// [_ActButton.lockReason] لـ«الإعدادات والتشغيل».
  final String? lockReason;
  final int held;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return RpCard(
      key: const ValueKey('dc-start'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Icon(LucideIcons.shieldCheck300, size: 18, color: AppColors.brand),
            const SizedBox(width: Sp.sm),
            Expanded(child: Text(tl('الميزة مطفأة'), style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700))),
          ]),
          const SizedBox(height: Sp.sm),
          Text(
            tl('شغّلها واختر مهلة كلّ نوع دين (تفعيل · بيع مواد · يدويّ). تنطبق على الديون الجديدة من لحظة التشغيل، ويصل المشترك تحذيرٌ قبل '
            'الإيقاف بيوم، ويعود للعمل حين يسدّد.'),
            style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.6),
          ),
          if (held > 0) ...[
            const SizedBox(height: Sp.sm),
            Text(
              tl('{0} مشترك أوقفته قبل إطفائها — يعود كلٌّ منهم للعمل حين يسدّد، أو شغّله يدويّاً من القائمة.', [held]),
              key: const ValueKey('dc-held'),
              style: AppType.muted(color: AppColors.warning).copyWith(fontWeight: FontWeight.w700, height: 1.6),
            ),
          ],
          const SizedBox(height: Sp.md),
          _ActButton(
            key: const ValueKey('dc-start-open'),
            label: tl('الإعدادات والتشغيل'),
            icon: LucideIcons.power300,
            kind: _ActKind.brand,
            locked: !canManage,
            lockReason: lockReason,
            onPressed: onOpen,
          ),
        ],
      ),
    );
  }
}

/// «شلون تشتغل»: ثلاث خطوات مرقّمة بكلام الوكيل + إعداداته الحاليّة بسطرٍ خافت.
class _HowCard extends StatelessWidget {
  const _HowCard({super.key, required this.settings, required this.auto});
  final String settings;
  final bool auto;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final steps = [
      tl('عليه دينٌ لم يسدّده'),
      auto ? tl('تنتهي مهلته أو يحين موعده: يُوقَف تلقائيّاً ويصلك إشعار') : tl('تنتهي مهلته: يظهر في «انتهت مهلتهم» وتقرّر أنت — إيقاف أو تأجيل'),
      tl('عند التسديد يعود للعمل تلقائيّاً'),
    ];
    return RpCard(
      padding: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, Sp.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tl('كيف تعمل'), style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: Sp.x6),
          for (final (i, t) in steps.indexed) ...[
            if (i > 0) const SizedBox(height: Sp.x6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 20,
                  height: 20,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: AppColors.brandSoftBg, shape: BoxShape.circle, border: Border.all(color: AppColors.brandSoftBorder)),
                  child: Text('${i + 1}', style: AppType.micro(color: AppColors.brandOnSoft).copyWith(fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: Sp.sm),
                Expanded(child: Text(t, maxLines: 3, style: AppType.body(color: AppColors.textHi).copyWith(height: 1.45))),
              ],
            ),
          ],
          const SizedBox(height: Sp.sm),
          Divider(height: 1, color: AppColors.border),
          const SizedBox(height: Sp.x6),
          Row(
            children: [
              Icon(LucideIcons.slidersHorizontal300, size: 14, color: AppColors.textMid),
              const SizedBox(width: Sp.x6),
              Expanded(child: Text(settings, maxLines: 3, style: AppType.muted(color: AppColors.textMid))),
            ],
          ),
        ],
      ),
    );
  }
}

/// «الإيقاف المجدول»: سطرٌ بعدد القواعد الشغّالة وأقرب موعد — ضغطةٌ تفتح الشاشة (القراءة للكلّ، الإضافة والتعديل بالإعدادات).
class _RulesCard extends StatelessWidget {
  const _RulesCard({required this.rules, required this.onOpen});
  final DcRules? rules;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final r = rules;
    final String line;
    if (r == null) {
      line = tl('قواعد توقف المدينين في مواعيد تختارها');
    } else if (r.rules.isEmpty) {
      line = tl('لا توجد قواعد — أضف قاعدةً تحدّد موعدها ومن تشمل');
    } else if (r.active == 0) {
      line = tl('عدد القواعد: {0} — لا موعد مجدول الآن', [r.rules.length]);
    } else {
      line = tl('القواعد العاملة: {0} · أقرب تشغيل: {1}', [r.active, dcWhen(r.nextAtMs)]);
    }
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.lg), side: BorderSide(color: AppColors.border)),
      child: InkWell(
        key: const ValueKey('dc-rules-open'),
        customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.lg)),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(Sp.md),
          child: Row(
            children: [
              Icon(LucideIcons.calendarClock300, size: 18, color: AppColors.brand),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tl('الإيقاف المجدول'), style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: Sp.xxs),
                    Text(line, key: const ValueKey('dc-rules-line'), style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.5)),
                  ],
                ),
              ),
              const SizedBox(width: Sp.sm),
              Icon(tlChevronFwd, size: 18, color: AppColors.textMid),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({super.key, required this.label, required this.count, required this.selected, required this.onTap});
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final fg = selected ? AppColors.onBrand : AppColors.textHi;
    return Material(
      color: selected ? AppColors.brand : AppColors.surface,
      shape: StadiumBorder(side: BorderSide(color: selected ? AppColors.brand : AppColors.controlBorder)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.x6),
          child: Text.rich(
            TextSpan(children: [
              TextSpan(text: label, style: AppType.label(color: fg).copyWith(fontWeight: FontWeight.w700, fontSize: 12.5)),
              TextSpan(text: '  $count', style: AppType.label(color: fg).copyWith(fontSize: 12.5)),
            ]),
          ),
        ),
      ),
    );
  }
}

enum _ActKind { danger, success, brand, outline }

/// زرّ سطرٍ بارتفاع الأزرار الموحّد؛ مقفلاً (بلا صلاحيّة): خافتٌ بقفلٍ مكان أيقونته، والنقر رسالة «ليس لديك صلاحيّة».
class _ActButton extends StatelessWidget {
  const _ActButton({
    super.key,
    required this.label,
    required this.icon,
    required this.kind,
    required this.onPressed,
    this.locked = false,
    this.busy = false,
    this.lockReason,
  });
  final String label;
  final IconData icon;
  final _ActKind kind;
  final VoidCallback onPressed;
  final bool locked;
  final bool busy;

  /// سبب القفل غير الصلاحيّة («كل الشركات»: كتابة شركة القسم لا تُقبل الآن) — null ⇒ «ليس لديك صلاحيّة».
  final String? lockReason;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button));
    const pad = EdgeInsets.symmetric(horizontal: Sp.sm);
    final tap = locked ? () => showNoPermission(context, action: true, message: lockReason) : (busy ? null : onPressed);
    final ic = Icon(locked ? LucideIcons.lock300 : icon, size: 16);
    final text = Text(label, maxLines: 2, textAlign: TextAlign.center);
    if (locked || kind == _ActKind.outline) {
      return OutlinedButton.icon(
        onPressed: tap,
        icon: ic,
        label: text,
        style: OutlinedButton.styleFrom(
          foregroundColor: locked ? LockedStyle.title : AppColors.textHi,
          minimumSize: const Size.fromHeight(50),
          padding: pad,
          shape: shape,
          side: BorderSide(color: AppColors.border),
        ),
      );
    }
    final bg = switch (kind) {
      _ActKind.danger => AppColors.errorFill,
      _ActKind.success => AppColors.success,
      _ => AppColors.brand,
    };
    return FilledButton.icon(
      onPressed: tap,
      icon: ic,
      label: text,
      style: FilledButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: AppColors.onBrand,
        minimumSize: const Size.fromHeight(50),
        padding: pad,
        shape: shape,
      ),
    );
  }
}

class _DcItemCard extends StatelessWidget {
  const _DcItemCard({
    required this.it,
    required this.canToggle,
    this.lockReason,
    required this.busy,
    this.selecting = false,
    this.picked = false,
    this.onPick,
    required this.onDisable,
    required this.onEnable,
    required this.onPostpone,
    required this.onExempt,
  });
  final DcItem it;
  final bool canToggle;
  final bool busy;

  /// [_ActButton.lockReason] لأزرار السطر.
  final String? lockReason;

  /// التحديد للمجموعة: مربّعٌ أوّل السطر، وأزرار السطر مخفيّة.
  final bool selecting;
  final bool picked;
  final VoidCallback? onPick;
  final VoidCallback onDisable;
  final VoidCallback onEnable;
  final VoidCallback onPostpone;
  final ValueChanged<bool> onExempt;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final who = dcWho(it);
    final small = AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.5);
    final s = it.status;
    final exemptBtn = TextButton.icon(
      key: ValueKey('dc-exempt-${it.sub}'),
      onPressed: !canToggle ? () => showNoPermission(context, action: true, message: lockReason) : (busy ? null : () => onExempt(!it.exempt)),
      icon: Icon(!canToggle ? LucideIcons.lock300 : (it.exempt ? LucideIcons.undo2300 : LucideIcons.shieldCheck300), size: 15),
      label: Text(it.exempt ? tl('أعِده ضمن الإيقاف') : tl('لا يُوقَف…')),
      style: TextButton.styleFrom(foregroundColor: !canToggle ? LockedStyle.title : AppColors.textMid),
    );
    return Container(
      key: ValueKey('dc-item-${it.sub}'),
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (selecting) ...[
                SizedBox(
                  width: 24,
                  height: 24,
                  child: Checkbox(
                    key: ValueKey('dc-pick-${it.sub}'),
                    value: picked,
                    onChanged: (_) => onPick?.call(),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                const SizedBox(width: Sp.sm),
              ],
              Expanded(
                child: Wrap(
                  spacing: Sp.x6,
                  runSpacing: Sp.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      who.title,
                      key: ValueKey('dc-title-${it.sub}'),
                      textDirection: who.user == null ? TextDirection.ltr : null,
                      style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
                    ),
                    // مستحقّه دون «الحدّ الأدنى»: «ضمن المهلة» عند الخادم ومهلته انتهت ⇒ يُقال سببه بدلها (لا «ضمن المهلة» مع «انتهت مهلته»)
                    // ٩ ديسمبر: الإعدادات تستثني بالباقة/بالمدير وباقته أو مديره لم تُقرأ بعد ⇒ لا يطفى ولا يُحذَّر حتى تُعرف
                    if (it.skip == 'unknown')
                      ToneChip(key: ValueKey('dc-pending-${it.sub}'), label: tl('تُقرأ باقته ومديره'), tone: AppTone.neutral, dense: true)
                    // (البند ٥) ضمن سقفه: «ضمن المهلة» عند الخادم ومهلته انتهت ⇒ يُقال سببه
                    else if (it.small && it.ceiling != null)
                      ToneChip(key: ValueKey('dc-ceiling-${it.sub}'), label: tl('ضمن سقفه ({0})', [dcIqd(it.ceiling!)]), tone: AppTone.success, dense: true)
                    else if (it.small)
                      ToneChip(key: ValueKey('dc-small-${it.sub}'), label: tl('دون الحدّ الأدنى'), tone: AppTone.neutral, dense: true)
                    else
                      ToneChip(key: ValueKey('dc-status-${it.sub}'), label: dcStatusLabel[s]!, tone: _toneOf(s), dense: true),
                    if (it.exempt) ToneChip(key: ValueKey('dc-exempt-tag-${it.sub}'), label: dcExemptBadge(it.exemptUntilMs), tone: AppTone.success, dense: true),
                    // تجاوز سقفه ⇒ يُعامل كغيره، والشارة تقول سقفه
                    if (it.ceiling != null && !it.small)
                      ToneChip(key: ValueKey('dc-ceiling-over-${it.sub}'), label: dcExemptBadgeOf(maxDebt: it.ceiling), tone: AppTone.neutral, dense: true),
                    if (it.ruleId != null)
                      ToneChip(
                        key: ValueKey('dc-rule-${it.sub}'),
                        label: (it.ruleName ?? '').isEmpty ? tl('بقاعدةٍ مجدولة') : tl('بقاعدة «{0}»', [it.ruleName]),
                        tone: AppTone.info,
                        dense: true,
                      ),
                  ],
                ),
              ),
              if (it.dueTotal > 0) ...[
                const SizedBox(width: Sp.sm),
                Text(dcIqd(it.dueTotal), style: AppType.label(color: AppColors.error).copyWith(fontWeight: FontWeight.w700)),
              ],
            ],
          ),
          if (who.user != null)
            Padding(
              padding: const EdgeInsets.only(top: Sp.xxs),
              child: Text(who.user!, key: ValueKey('dc-user-${it.sub}'), textDirection: TextDirection.ltr, textAlign: TextAlign.start, style: small),
            ),
          for (final d in it.due) Text(dcDebtLine(d), key: ValueKey('dc-debt-${it.sub}-${d.id ?? d.atMs}'), style: small),
          if (s == DcStatus.disabled && it.disabledAtMs != null)
            Text(
              tl('أُوقف {0}{1}', [dcDay(it.disabledAtMs), it.disabledBy != null && it.disabledBy != 'auto' ? tl(' — بواسطة {0}', [it.disabledBy]) : tl(' — تلقائيّاً')]),
              key: ValueKey('dc-off-at-${it.sub}'),
              style: small,
            ),
          if ((s == DcStatus.warn || s == DcStatus.watch) && it.nextAtMs != null) Text(tl('تنتهي مهلته {0}', [dcDay(it.nextAtMs)]), style: small),
          if (it.postponedUntilMs != null) Text(tl('مؤجَّل حتى {0}', [dcDay(it.postponedUntilMs)]), style: small),
          if (s == DcStatus.mismatch) Text(tl('حركات دينه لا تطابق رصيده — راجعه، ولن يُوقَف حتى تتطابق'), style: small.copyWith(color: AppColors.warning)),
          if (it.lastError != null) Text(tl('آخر محاولة: {0}', [it.lastError]), key: ValueKey('dc-err-${it.sub}'), style: small.copyWith(color: AppColors.error)),
          if (s == DcStatus.due && !selecting) ...[
            const SizedBox(height: Sp.sm),
            Row(children: [
              Expanded(
                child: _ActButton(
                  key: ValueKey('dc-disable-${it.sub}'),
                  label: tl('إيقاف'),
                  icon: LucideIcons.powerOff300,
                  kind: _ActKind.danger,
                  locked: !canToggle,
                  lockReason: lockReason,
                  busy: busy,
                  onPressed: onDisable,
                ),
              ),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: _ActButton(
                  key: ValueKey('dc-postpone-${it.sub}'),
                  label: tl('أجّل…'),
                  icon: LucideIcons.pauseCircle300,
                  kind: _ActKind.outline,
                  locked: !canToggle,
                  lockReason: lockReason,
                  busy: busy,
                  onPressed: onPostpone,
                ),
              ),
            ]),
          ],
          if (s == DcStatus.disabled && !selecting) ...[
            const SizedBox(height: Sp.sm),
            _ActButton(
              key: ValueKey('dc-enable-${it.sub}'),
              label: tl('شغّله الآن'),
              icon: LucideIcons.power300,
              kind: _ActKind.success,
              locked: !canToggle,
              lockReason: lockReason,
              busy: busy,
              onPressed: onEnable,
            ),
          ],
          if (s != DcStatus.mismatch && !selecting) Align(alignment: AlignmentDirectional.centerStart, child: exemptBtn),
        ],
      ),
    );
  }
}

/// خيار مهلةٍ مضغوط (كالموقع: «لا · 3 أيّام · أسبوع · أسبوعين · شهر» بسطرٍ واحد على ٣٢٠) — `SheetQuickChip` أعرض فينزل «شهر»
/// وحده لسطرٍ ثانٍ. المختار بلون العلامة، والباقي سطحٌ بحدّ.
class DcDayChip extends StatelessWidget {
  const DcDayChip({super.key, required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Material(
      color: selected ? AppColors.brand : AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(R.md),
        side: BorderSide(color: selected ? AppColors.brand : AppColors.controlBorder),
      ),
      child: InkWell(
        customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md)),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 40, minHeight: 36),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.x6),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                style: AppType.label(color: selected ? AppColors.onBrand : AppColors.textHi).copyWith(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────── الإعدادات ───────────────────────────

/// ورقة الإعدادات: تُرجع الإعدادات كما حُفظت عند الخادم، أو null إن تراجع.
Future<DcSettings?> showDebtCutoffSettingsSheet(BuildContext context, {required DcSettings current, String? routeKey}) {
  return showAppSheet<DcSettings>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => DcSettingsSheet(current: current, routeKey: routeKey),
  );
}

/// خانة «الحدّ الأدنى»: أرقامٌ لاتينيّة وحدها (العربيّة تُحوَّل)، تسع خاناتٍ على الأكثر.
class _DcMinFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final t = dcMinAmountInputText(newValue.text);
    if (t == newValue.text) return newValue;
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }
}

/// خانة الأيّام: أرقامٌ لاتينيّة وحدها (العربيّة تُحوَّل)، ثلاث خاناتٍ على الأكثر.
class _DcDaysFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final t = dcDaysInputText(newValue.text);
    if (t == newValue.text) return newValue;
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }
}

class DcSettingsSheet extends StatefulWidget {
  const DcSettingsSheet({super.key, required this.current, this.routeKey});
  final DcSettings current;

  /// «كل الشركات» (١٧ ديسمبر): شركة قسم «إيقاف المدينين» — باقاتها ومدراؤها ومعاينتها وحفظها لها صراحةً؛ null = المفتوحة.
  final String? routeKey;

  @override
  State<DcSettingsSheet> createState() => _DcSettingsSheetState();
}

class _DcSettingsSheetState extends State<DcSettingsSheet> {
  late DcSettings _draft = widget.current;

  /// «تحديد أيّامٍ معيّنة» (المالك ٢٩ نوفمبر): نصّ الخانة لكلّ نوع، وما كانت عليه المهلة قبل الكتابة (تفريغ الخانة يرجعها). مهلةٌ
  /// محفوظة ليست من الخيارات (١٠، ٢٠…) تفتح الخانة بها.
  final Map<DcCat, ({String text, int? before})> _custom = {};
  final Map<DcCat, TextEditingController> _ctl = {};
  DcCounts? _preview;
  bool _previewBusy = true;
  Timer? _deb;
  int _pgen = 0;
  bool _busy = false;

  /// «الحدّ الأدنى للدين» (٩ ديسمبر): نصّ الخانة، وفوق المسموح ⇒ الحفظ مقفل.
  late final _minCtl = TextEditingController(text: widget.current.minAmount > 0 ? '${widget.current.minAmount}' : '');
  bool _minBad = false;

  /// «استثناء بالباقة/بالمدير» (البندان ٢ و٣): باقات الصفحة ومدراؤها الفرعيّون للاختيار — null = لم تصل (أو تعذّرت: [_listsFailed]).
  List<Package>? _pkgs;
  List<ManagerLite>? _mgrList;
  bool _listsFailed = false;

  bool get _mgrsBad => !_draft.managers.off && _draft.managers.list.isEmpty;
  bool get _invalid => _custom.values.any((x) => dcParseDays(x.text) == null) || _minBad || _mgrsBad;

  Future<void> _loadLists() async {
    // مدراء المفتوحة (إعدادات «إيقاف المدينين» لصفحة الجلسة) — مثبَّتٌ لها كقسم «الباقات»؛ وشركة القسم: باقاتها ومدراؤها هي
    final key = widget.routeKey;
    final r = await Future.wait<Object?>(key == null
        ? [PackagesApi.list(), CompanyRoute.runOpen(ManagersApi.lite)]
        : [CompanyRoute.run(key, PackagesApi.list), CompanyRoute.run(key, ManagersApi.lite)]);
    if (!mounted) return;
    setState(() {
      _pkgs = r[0] as List<Package>;
      _mgrList = r[1] as List<ManagerLite>?;
      _listsFailed = _mgrList == null;
    });
  }

  /// قائمة اختيارٍ بسيطة (ورقة) ⇒ المختار أو null.
  Future<String?> _pickFrom(String title, List<({String key, String label})> items) {
    return showAppSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (ctx) => DesignSheet(
        header: SheetHeaderBar(icon: LucideIcons.listChecks300, title: title, subtitle: tl('اختر من القائمة'), onClose: () => Navigator.of(ctx).pop()),
        body: items.isEmpty
            ? Padding(padding: const EdgeInsets.all(Sp.lg), child: Text(tl('لا شيء للاختيار'), style: AppType.muted(color: AppColors.textMid)))
            // Material شفّافٌ للسطور: لون الورقة فوقها يخفي حبر النقر (ListTile يرسمه على أقرب Material)
            : Material(
                type: MaterialType.transparency,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final x in items)
                      ListTile(
                        key: ValueKey('dc-pick-item-${x.key}'),
                        dense: true,
                        title: Text(x.label, style: AppType.body(color: AppColors.textHi)),
                        onTap: () => Navigator.of(ctx).pop(x.key),
                      ),
                  ],
                ),
              ),
      ),
    );
  }

  Future<void> _addPackage() async {
    final have = {for (final p in _draft.skipPackages) p.id};
    final opts = [for (final p in _pkgs ?? const <Package>[]) if (!have.contains('${p.id}')) (key: '${p.id}', label: p.name)];
    final k = await _pickFrom(tl('أضف باقة'), opts);
    if (k == null || !mounted || _draft.skipPackages.length >= dcSkipPackagesMax) return;
    final p = (_pkgs ?? const <Package>[]).where((x) => '${x.id}' == k).firstOrNull;
    if (p == null) return;
    _set(_draft.copyWith(skipPackages: [..._draft.skipPackages, DcSkipPackage(id: '${p.id}', name: p.name)]));
  }

  Future<void> _addManager() async {
    final have = {for (final u in _draft.managers.list) u.toLowerCase()};
    final opts = [for (final m in _mgrList ?? const <ManagerLite>[]) if (!have.contains(m.username.toLowerCase())) (key: m.username, label: m.username)];
    final k = await _pickFrom(tl('أضف مديراً'), opts);
    if (k == null || !mounted || _draft.managers.list.length >= dcManagersMax) return;
    _set(_draft.copyWith(managers: _draft.managers.copyWith(list: [..._draft.managers.list, k])));
  }

  @override
  void initState() {
    super.initState();
    for (final c in DcCat.values) {
      final v = widget.current.kinds[c];
      if (v != null && !dcIsPreset(v)) _custom[c] = (text: '$v', before: v);
      _ctl[c] = TextEditingController(text: _custom[c]?.text ?? '');
    }
    _schedulePreview(now: true);
    _loadLists();
  }

  @override
  void dispose() {
    _deb?.cancel();
    _minCtl.dispose();
    for (final c in _ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _typedMin(String raw) {
    final p = dcParseMinAmount(raw);
    setState(() => _minBad = p.bad);
    if (!p.bad) _set(_draft.copyWith(minAmount: p.value ?? 0));
  }

  /// «أيّامٌ بلا إطفاء» لا تغيّر العدّ ⇒ لا معاينة جديدة لأجلها.
  void _setQuiet(DcQuiet q) => setState(() => _draft = _draft.copyWith(quiet: q));

  void _toggleDay(int d) {
    final q = _draft.quiet;
    final days = q.days.contains(d) ? (q.days.where((x) => x != d).toList()) : ([...q.days, d]..sort());
    _setQuiet(q.copyWith(days: days));
  }

  static String _ymdOf(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<String?> _pickDay(String help, {String? initial}) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final init = initial == null ? null : DateTime.tryParse(initial);
    final picked = await showDatePicker(
      context: context,
      initialDate: init != null && !init.isBefore(today) ? init : today,
      firstDate: today,
      lastDate: today.add(const Duration(days: 730)),
      helpText: help,
      cancelText: tl('إلغاء'),
      confirmText: tl('تأكيد'),
    );
    return picked == null ? null : _ymdOf(picked);
  }

  Future<void> _addDate() async {
    final d = await _pickDay(tl('يومٌ بلا إطفاء'));
    if (d == null || !mounted) return;
    final q = _draft.quiet;
    if (q.dates.contains(d) || q.dates.length >= dcQuietDatesMax) return;
    _setQuiet(q.copyWith(dates: [...q.dates, d]..sort()));
  }

  Future<void> _pickUntil() async {
    final d = await _pickDay(tl('إيقاف مؤقّت حتى نهاية يوم'), initial: _draft.quiet.untilYmd);
    if (d == null || !mounted) return;
    _setQuiet(_draft.quiet.copyWith(untilDay: d));
  }

  /// الإعدادات المتقدّمة: «لا يطفى من دينه المستحقّ أقلّ من» و«أيّامٌ بلا إطفاء» (أيّام الأسبوع، تواريخ، «إيقاف مؤقّت حتى»).
  Widget _advanced() {
    final q = _draft.quiet;
    final muted = AppType.muted(color: AppColors.textMid);
    return Column(
      key: const ValueKey('dc-advanced'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tl('إعدادات متقدّمة'), style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: Sp.md),
        Text(tl('لا يُوقَف من دينه المستحقّ أقلّ من'), style: AppType.label()),
        const SizedBox(height: Sp.x6),
        Wrap(
          spacing: Sp.sm,
          runSpacing: Sp.x6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 140,
              child: TextField(
                key: const ValueKey('dc-min'),
                controller: _minCtl,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                textDirection: TextDirection.ltr,
                inputFormatters: [_DcMinFormatter()],
                onChanged: _typedMin,
                style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: tl('بلا حدّ'),
                  filled: true,
                  fillColor: AppColors.surface,
                  contentPadding: const EdgeInsets.symmetric(horizontal: Sp.xs, vertical: Sp.sm),
                  enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: _minBad ? AppColors.error : AppColors.controlBorder)),
                  focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: _minBad ? AppColors.error : AppColors.brand, width: 1.5)),
                ),
              ),
            ),
            Text(kCurrencyCode, style: muted),
          ],
        ),
        const SizedBox(height: Sp.xs),
        Text(
          _minBad ? tl('أكبر من المسموح') : tl('ولا تصله رسالة تحذير حتى يبلغه — فارغ = بلا حدّ'),
          key: const ValueKey('dc-min-note'),
          style: _minBad ? AppType.muted(color: AppColors.error).copyWith(fontWeight: FontWeight.w700) : muted,
        ),
        const SizedBox(height: Sp.lg),
        Text(tl('أيّامٌ بلا إطفاء'), style: AppType.label()),
        const SizedBox(height: Sp.x6),
        Wrap(
          spacing: Sp.xs,
          runSpacing: Sp.xs,
          children: [
            // بترتيب العراق (السبت أوّلاً)، والرقم كالخادم (0 = الأحد)
            for (final (i, name) in dcWeekdays)
              Builder(builder: (_) {
                final on = q.days.contains(i);
                // الأيّام السبعة كلّها مرفوضة (الخادم): السادس يقفل السابع
                final lock = !on && q.days.length >= 6;
                return Opacity(
                  opacity: lock ? 0.4 : 1,
                  child: IgnorePointer(
                    ignoring: lock,
                    child: DcDayChip(key: ValueKey('dc-quiet-day-$i'), label: name, selected: on, onTap: () => _toggleDay(i)),
                  ),
                );
              }),
          ],
        ),
        const SizedBox(height: Sp.x6),
        Text(tl('لا إيقاف تلقائيّ ولا جدولة فيها — رسائل التحذير تبقى، والإيقاف اليدويّ متاح'), style: muted.copyWith(height: 1.5)),
        const SizedBox(height: Sp.sm),
        Wrap(
          key: const ValueKey('dc-quiet-dates'),
          spacing: Sp.xs,
          runSpacing: Sp.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final d in q.dates)
              InputChip(
                key: ValueKey('dc-quiet-date-$d'),
                label: Text(d.replaceAll('-', '/'), textDirection: TextDirection.ltr),
                onDeleted: () => _setQuiet(q.copyWith(dates: q.dates.where((x) => x != d).toList())),
                deleteButtonTooltipMessage: tl('احذف'),
                visualDensity: VisualDensity.compact,
              ),
            TextButton.icon(
              key: const ValueKey('dc-quiet-date-add'),
              onPressed: q.dates.length >= dcQuietDatesMax ? null : _addDate,
              icon: const Icon(LucideIcons.calendarPlus300, size: 16),
              label: Text(tl('أضف تاريخاً')),
            ),
          ],
        ),
        Wrap(
          key: const ValueKey('dc-quiet-until'),
          spacing: Sp.xs,
          runSpacing: Sp.xxs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(
              key: const ValueKey('dc-quiet-until-pick'),
              onPressed: _pickUntil,
              icon: const Icon(LucideIcons.calendarClock300, size: 16),
              label: Text(q.untilYmd == null ? tl('إيقاف مؤقّت حتى…') : tl('إيقاف مؤقّت حتى {0}', [q.untilYmd!.replaceAll('-', '/')])),
            ),
            if (q.untilYmd != null)
              TextButton(
                key: const ValueKey('dc-quiet-until-clear'),
                onPressed: () => _setQuiet(q.copyWith(clearUntil: true)),
                child: Text(tl('مسح')),
              ),
          ],
        ),
        const SizedBox(height: Sp.lg),
        Text(tl('لا يُوقَف مشتركو هذه الباقات'), style: AppType.label()),
        const SizedBox(height: Sp.x6),
        Wrap(
          key: const ValueKey('dc-skip-packages'),
          spacing: Sp.xs,
          runSpacing: Sp.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final p in _draft.skipPackages)
              InputChip(
                key: ValueKey('dc-skip-package-${p.id ?? p.name}'),
                label: Text(p.name.isNotEmpty ? p.name : '#${p.id}'),
                onDeleted: () => _set(_draft.copyWith(skipPackages: _draft.skipPackages.where((x) => x != p).toList())),
                deleteButtonTooltipMessage: tl('احذف'),
                visualDensity: VisualDensity.compact,
              ),
            TextButton.icon(
              key: const ValueKey('dc-skip-package-add'),
              onPressed: _pkgs == null || _draft.skipPackages.length >= dcSkipPackagesMax ? null : _addPackage,
              icon: const Icon(LucideIcons.plus300, size: 16),
              label: Text(_pkgs == null ? tl('يحمّل الباقات…') : tl('أضف باقة')),
            ),
          ],
        ),
        Text(tl('مثل باقات الشركات أو الـVIP — بالإيقاف بالمهلة والمجدول معاً'), style: muted.copyWith(height: 1.5)),
        const SizedBox(height: Sp.lg),
        Text(tl('المدراء الفرعيّون'), style: AppType.label()),
        const SizedBox(height: Sp.x6),
        Wrap(
          key: const ValueKey('dc-managers-mode'),
          spacing: Sp.xs,
          runSpacing: Sp.xs,
          children: [
            for (final (v, label) in [('off', tl('الكلّ')), ('except', tl('استثنِ هؤلاء')), ('only', tl('هؤلاء وحدهم'))])
              DcDayChip(
                key: ValueKey('dc-managers-mode-$v'),
                label: label,
                selected: _draft.managers.mode == v,
                onTap: () => _set(_draft.copyWith(managers: _draft.managers.copyWith(mode: v))),
              ),
          ],
        ),
        if (!_draft.managers.off) ...[
          const SizedBox(height: Sp.x6),
          Wrap(
            key: const ValueKey('dc-managers'),
            spacing: Sp.xs,
            runSpacing: Sp.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final u in _draft.managers.list)
                InputChip(
                  key: ValueKey('dc-manager-$u'),
                  label: Text(u, textDirection: TextDirection.ltr),
                  onDeleted: () => _set(_draft.copyWith(managers: _draft.managers.copyWith(list: _draft.managers.list.where((x) => x != u).toList()))),
                  deleteButtonTooltipMessage: tl('احذف'),
                  visualDensity: VisualDensity.compact,
                ),
              TextButton.icon(
                key: const ValueKey('dc-manager-add'),
                onPressed: _mgrList == null || _draft.managers.list.length >= dcManagersMax ? null : _addManager,
                icon: const Icon(LucideIcons.plus300, size: 16),
                label: Text(_mgrList == null ? (_listsFailed ? tl('تعذّر جلب المدراء') : tl('يحمّل المدراء…')) : tl('أضف مديراً')),
              ),
            ],
          ),
        ],
        const SizedBox(height: Sp.x6),
        Text(
          _mgrsBad
              ? tl('اختر مديراً واحداً على الأقلّ')
              : _draft.managers.mode == 'except'
                  ? tl('لا يُطفأ مشتركوهم المباشرون')
                  : _draft.managers.mode == 'only'
                      ? tl('الإيقاف لمشتركيهم المباشرين وحدهم')
                      : tl('الإيقاف لمشتركي كلّ المدراء'),
          key: const ValueKey('dc-managers-note'),
          style: _mgrsBad ? AppType.muted(color: AppColors.error).copyWith(fontWeight: FontWeight.w700) : muted,
        ),
        // (البند ٦) «الملتزمون بالدفع»: من سدّد كلّ ديونه بمهلتها خلال آخر 3 أو 6 أشهر لا يُطفأ — خيارٌ يشغّله الوكيل إن أراد
        const SizedBox(height: Sp.lg),
        Text(tl('الملتزمون بالدفع لا يُطفؤون'), style: AppType.label()),
        const SizedBox(height: Sp.x6),
        Wrap(
          key: const ValueKey('dc-good-payers'),
          spacing: Sp.xs,
          runSpacing: Sp.xs,
          children: [
            for (final m in dcGoodPayerChoices)
              DcDayChip(
                key: ValueKey('dc-good-payers-$m'),
                label: m == 3 ? tl('3 أشهر') : m == 6 ? tl('6 أشهر') : tl('بلا'),
                selected: _draft.goodPayers == m,
                onTap: () => _set(_draft.copyWith(goodPayers: m)),
              ),
          ],
        ),
        const SizedBox(height: Sp.x6),
        Text(tl('من سدّد كلّ ديونه بمهلتها خلال المدّة (دينٌ واحدٌ على الأقلّ) لا يُطفأ — وتأخّرٌ واحد يُخرجه'), style: muted.copyWith(height: 1.5)),
      ],
    );
  }

  void _schedulePreview({bool now = false}) {
    _deb?.cancel();
    _deb = Timer(now ? Duration.zero : const Duration(milliseconds: 350), _runPreview);
  }

  Future<void> _runPreview() async {
    final gen = ++_pgen;
    if (mounted) setState(() => _previewBusy = true);
    final body = _draft.toPreviewBody();
    final r = await dcAt(widget.routeKey, () => DebtCutoffApi.preview(body));
    if (!mounted || gen != _pgen) return;
    setState(() {
      _previewBusy = false;
      _preview = r.data;
    });
  }

  void _set(DcSettings next) {
    setState(() => _draft = next);
    _schedulePreview();
  }

  /// القناة لا تغيّر العدّ ⇒ لا معاينة جديدة لأجلها.
  void _setChannels(DeliveryChoice v) => setState(() => _draft = _draft.copyWith(channels: v));

  void _pick(DcCat c, int? v) {
    _ctl[c]!.text = '';
    _custom.remove(c);
    _set(_draft.withKind(c, v));
  }

  void _typed(DcCat c, String text) {
    final cu = _custom[c];
    final before = cu != null ? cu.before : _draft.kinds[c];
    if (text.isEmpty) {
      _custom.remove(c);
      _set(_draft.withKind(c, before));
      return;
    }
    _custom[c] = (text: text, before: before);
    _set(_draft.withKind(c, dcParseDays(text) ?? before));
  }

  Future<void> _save(Map<String, dynamic> body) async {
    if (_busy) return;
    setState(() => _busy = true);
    final r = await dcAt(widget.routeKey, () => DebtCutoffApi.saveSettings(body));
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      showSheetSnack(context, r.message ?? tl('تعذّر الحفظ'), isError: true);
      return;
    }
    Navigator.of(context).pop(r.data);
  }

  Future<void> _turnOff() async {
    final ok = await showConfirmSheet(
      context,
      title: tl('أطفئ الميزة'),
      message: tl('لن يُوقَف أحدٌ جديد ولن يصل تحذير. ومن أُوقفوا بسببها يعودون للعمل حين يسدّدون، أو شغّلهم يدويّاً من القائمة.'),
      confirmLabel: tl('أطفئ الميزة'),
      icon: LucideIcons.powerOff300,
      tone: AppTone.warning,
    );
    if (ok == true && mounted) await _save({'enabled': false});
  }

  Widget _kindRow(DcCat c) {
    final cu = _custom[c];
    final n = cu == null ? null : dcParseDays(cu.text);
    final bad = cu != null && n == null;
    final border = bad ? AppColors.error : (cu != null ? AppColors.brand : AppColors.controlBorder);
    // عنوانٌ يلتفّ (لا `SheetSection`: تسميتها سطرٌ واحد للعناوين القصيرة — «دين بيع مواد — يطفى إذا ما سدّد خلال:» تفيض على ٣٨٠)
    return Column(
      key: ValueKey('dc-kind-${c.name}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tl('{0} — يُوقَف إن لم يسدّد خلال:', [dcCatLabel[c]]), style: AppType.label()),
        const SizedBox(height: Sp.x6),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: Sp.xs,
              runSpacing: Sp.xs,
              children: [
                for (final d in dcDayChoices)
                  DcDayChip(
                    key: ValueKey('dc-day-${c.name}-${d ?? 0}'),
                    label: dcDaysLabel(d),
                    selected: cu == null && _draft.kinds[c] == d,
                    onTap: () => _pick(c, d),
                  ),
              ],
            ),
            const SizedBox(height: Sp.sm),
            // سطرٌ يلتفّ (لا `Row` بنصٍّ مرن يزاحمه الحقل — حارس flex_text_guard): التسمية بعرضها، وإن ضاق السطر نزل الحقل تحتها
            Wrap(
              spacing: Sp.sm,
              runSpacing: Sp.x6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(tl('أو حدّد عدد الأيّام:'), style: AppType.muted(color: AppColors.textMid)),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 68,
                      child: TextField(
                        key: ValueKey('dc-days-${c.name}'),
                        controller: _ctl[c],
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        textDirection: TextDirection.ltr,
                        inputFormatters: [_DcDaysFormatter()],
                        onChanged: (v) => _typed(c, v),
                        style: AppType.label(color: cu != null && n != null ? AppColors.onBrand : AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: '—',
                          filled: true,
                          fillColor: cu != null && n != null ? AppColors.brand : AppColors.surface,
                          contentPadding: const EdgeInsets.symmetric(horizontal: Sp.xs, vertical: Sp.sm),
                          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: border)),
                          focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: bad ? AppColors.error : AppColors.brand, width: 1.5)),
                        ),
                      ),
                    ),
                    const SizedBox(width: Sp.x6),
                    Text(tl('يوم'), style: AppType.muted(color: AppColors.textMid)),
                  ],
                ),
              ],
            ),
            if (bad)
              Padding(
                padding: const EdgeInsets.only(top: Sp.xs),
                child: Text(tl('من 1 إلى {0} يوماً', [dcMaxDays]),
                    key: ValueKey('dc-days-${c.name}-bad'), style: AppType.muted(color: AppColors.error).copyWith(fontWeight: FontWeight.w700)),
              ),
          ],
        ),
      ],
    );
  }

  Widget _previewBox() {
    final p = _preview;
    final style = AppType.body(color: AppColors.textHi);
    return Container(
      key: const ValueKey('dc-preview'),
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: p == null
          ? Text(_previewBusy ? tl('يحسب…') : tl('تعذّرت المعاينة'), style: AppType.muted(color: AppColors.textMid))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.current.enabled ? tl('بهذه الإعدادات الآن:') : tl('لو شغّلتها الآن:'), style: style.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: Sp.xxs),
                Text(tl('مستحقّ إيقاف {0} · خلال يوم {1} · ضمن المهلة {2}', [p.due, p.warn, p.watch]), key: const ValueKey('dc-preview-counts'), style: style),
                Text(
                  p.small > 0 ? tl('من {0} مدين عندك · دون الحدّ الأدنى {1}', [p.indebt, p.small]) : tl('من {0} مدين عندك', [p.indebt]),
                  key: const ValueKey('dc-preview-indebt'),
                  style: AppType.muted(color: AppColors.textMid),
                ),
                if (p.skipPackage + p.skipManager + p.pending + p.goodPayer + p.ceiling > 0)
                  Text(
                    [
                      if (p.skipPackage > 0) tl('مستثنى بباقته {0}', [p.skipPackage]),
                      if (p.skipManager > 0) tl('بمديره {0}', [p.skipManager]),
                      if (p.pending > 0) tl('تُقرأ باقته {0}', [p.pending]),
                      if (p.goodPayer > 0) tl('ملتزم {0}', [p.goodPayer]),
                      if (p.ceiling > 0) tl('ضمن سقفه {0}', [p.ceiling]),
                    ].join(' · '),
                    key: const ValueKey('dc-preview-skip'),
                    style: AppType.muted(color: AppColors.textMid),
                  ),
              ],
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final d = _draft;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.settings2300,
        title: tl('إعدادات «إيقاف المدينين»'),
        subtitle: MergedOps.withCompany(tl('كلّها اختياريّة — اختر ما يدخل ومتى'), widget.routeKey),
        onClose: _busy ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('dc-save'),
        label: _busy
            ? tl('جارٍ الحفظ...')
            : (_minBad
                ? tl('صحّح الحدّ الأدنى')
                : _mgrsBad
                    ? tl('اختر مديراً')
                    : _invalid
                        ? tl('صحّح عدد الأيّام')
                        : (widget.current.enabled ? tl('حفظ') : tl('شغّل «إيقاف المدينين»'))),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: !_invalid,
        onPressed: () => _save(_draft.toBody()),
        above: widget.current.enabled
            ? TextButton.icon(
                key: const ValueKey('dc-turn-off'),
                onPressed: _busy ? null : _turnOff,
                icon: const Icon(LucideIcons.powerOff300, size: 16),
                label: Text(tl('أطفئ الميزة')),
                style: TextButton.styleFrom(foregroundColor: AppColors.error),
              )
            : null,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final c in const [DcCat.activation, DcCat.sale, DcCat.manual]) ...[_kindRow(c), const SizedBox(height: Sp.lg)],
          SheetSection(
            label: tl('قبل الإيقاف'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetSegmented(
                  key: const ValueKey('dc-mode'),
                  labels: [tl('يسألك أوّلاً'), tl('يوقف تلقائيّاً')],
                  selectedIndex: d.auto ? 1 : 0,
                  onSelect: (i) => _set(d.copyWith(mode: i == 1 ? 'auto' : 'ask')),
                ),
                const SizedBox(height: Sp.x6),
                Text(
                  d.auto ? tl('يوقفهم النظام نهاراً تلقائيّاً ويُشعرك.') : tl('كلّ يوم تصلك «انتهت مهلتهم» وتقرّر: إيقاف أو تأجيل. ودون موافقتك يبقى الاشتراك يعمل.'),
                  style: AppType.muted(color: AppColors.textMid),
                ),
              ],
            ),
          ),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: tl('يعود للعمل حين يسدّد'),
            child: SheetSegmented(
              key: const ValueKey('dc-reenable'),
              labels: [tl('دينه كلّه'), tl('حتى الجزئيّ')],
              selectedIndex: d.reenable == 'partial' ? 1 : 0,
              onSelect: (i) => _set(d.copyWith(reenable: i == 1 ? 'partial' : 'full')),
            ),
          ),
          const SizedBox(height: Sp.lg),
          SheetSwitchRow(
            key: const ValueKey('dc-warn'),
            label: tl('رسالة تحذير للمشترك قبل يوم'),
            footnote: tl('المستثنون من «التذكيرات» لا تصلهم'),
            value: d.warn,
            onChanged: (v) => _set(d.copyWith(warn: v)),
          ),
          if (d.warn) ...[
            const SizedBox(height: Sp.md),
            // عنوانٌ يلتفّ كعناوين المهل (تسمية `SheetSection` سطرٌ واحد — تفيض على ٣٢٠ بخطّ ×1.2)
            Text(tl('تمرّ رسالة التحذير عبر'), style: AppType.label()),
            const SizedBox(height: Sp.x6),
            DeliveryChannelsPicker(key: const ValueKey('dc-channels'), value: d.channels, onChanged: _setChannels),
          ],
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: tl('أيّ الديون'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetSegmented(
                  key: const ValueKey('dc-scope'),
                  labels: [tl('الجديدة من الآن'), tl('كلّ الديون')],
                  selectedIndex: d.scope == 'all' ? 1 : 0,
                  onSelect: (i) => _set(d.copyWith(scope: i == 1 ? 'all' : 'new')),
                ),
                if (d.scope == 'all') ...[const SizedBox(height: Sp.md), _kindRow(DcCat.old)],
              ],
            ),
          ),
          const SizedBox(height: Sp.lg),
          const Divider(height: 1),
          const SizedBox(height: Sp.lg),
          _advanced(),
          const SizedBox(height: Sp.lg),
          _previewBox(),
        ],
      ),
    );
  }
}
