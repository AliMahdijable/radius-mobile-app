import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/company_route.dart';
import '../../api/debt_cutoff_api.dart';
import '../../api/debt_cutoff_schedule_api.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart' show showSheetSnack;
import '../../models/merged_company.dart' show MergedProvider;
import '../../models/subscriber.dart';
import '../../services/merged_mode.dart';
import '../../services/notification_router.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/merged_section.dart';
import '../../widgets/skeleton.dart';
import '../desktop/desk_widgets.dart';
import '../reports/debt_cutoff_exempt_sheet.dart';
import '../subscribers/subscriber_detail_screen.dart';
import 'dc_postpone_sheet.dart';
import 'dc_postpones_report_screen.dart';
import 'dc_texts.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «مواعيد الإيقاف» (١٦ ديسمبر ٢٠٢٦ — المالك: «أريد بالقوائم الأخرى نضيف قسم اللي ذولا اللي إحنا مسوي لهم جدولة إطفاء… ونقدر على اليوزر نأجل
/// الإطفاء مالته نمدده يوم يومين، أو نلغيه أو نسوي أي حركات»): كلّ من له موعد إيقافٍ قائم — مهلة الدين و«إيقاف بتاريخ» و«موعد التسديد» —
/// بثلاثة أقسام (اليوم · القادمون · موقوفون للدين)، وبكلّ سطر: أجّل بسبب · ألغِ الموعد / «لا يُوقَف» · أوقفه الآن / شغّله · سجلّ قراراته ·
/// افتح المشترك. التأجيل والإلغاء يُسجَّلان بسببهما باسم من فعلهما، وتقريرها من الأيقونة أعلى الشاشة.
class DcScheduleScreen extends StatefulWidget {
  const DcScheduleScreen({super.key, this.load, this.me, this.postpone, this.postponeManual, this.cancelManual, this.history});

  /// بدائل الخادم للاختبار.
  final Future<DcResult<DcSchedule>> Function()? load;
  final DcMe? me;
  final Future<DcResult<DcPostponeOutcome>> Function(List<String> subs, int days, {required String reason, String? note})? postpone;
  final Future<DcResult<int>> Function(int id, int days, {required String reason, String? note})? postponeManual;
  final Future<DcResult<bool>> Function(int id, {required String reason, String? note})? cancelManual;
  final Future<DcResult<DcPostponeHistory>> Function(String sub)? history;

  static String get title => tl('مواعيد الإيقاف');

  /// «كل الشركات» (١٧ ديسمبر — المالك: «اكو هواي ميزات ما مفتوحة بالشركتين… حتى تعممها»): مواعيد الشركة المختارة بمكانها
  /// (قراءاتها بمفتاحها — companyRoutingAllow dc-upcoming/dc-postpones/dc-me)، وقرار مشتركٍ واحد بنافذته في شركته (التأجيل و«لا
  /// يُوقَف» والإيقاف والتشغيل بمرجع نافذته؛ تأجيل «إيقاف بتاريخ» وإلغاؤه برقمه). كتابتها الموجَّهة غير مُعلَنة (routed_writes ليس
  /// true) ⇒ للعرض وحده بسببه؛ والتحديد الجماعيّ للمفتوحة وحدها (الخادم يقبل الموجَّه لمشتركٍ واحد).
  static Widget mergedPage() => MergedSection(
      prefixes: const ['/api/v2/debt-cutoff'],
      perms: const ['debt_cutoff.view'],
      lockTitle: title,
      serves: (c) => c.provider == MergedProvider.sas4 || c.provider == MergedProvider.earthlink || c.provider == MergedProvider.kit,
      servesNote: tl('هذه الشركة لا تعطي إيقاف المشترك من هنا — لا مواعيد إيقافٍ لها'),
      child: const DcScheduleScreen());

  @override
  State<DcScheduleScreen> createState() => _DcScheduleScreenState();
}

class _DcScheduleScreenState extends State<DcScheduleScreen> {
  DcResult<DcSchedule>? _res;
  bool _loading = true;
  bool _busy = false;
  DcBucket _tab = DcBucket.today;
  String _q = '';
  bool _selecting = false;
  final Set<String> _picked = {};
  late DcMe? _me = widget.me ?? DebtCutoffState.last;
  bool _tabChosen = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    if (widget.me == null) {
      final key = _key;
      if (key != null) {
        // شركة القسم: صلاحيّاته هناك — لا حالة المفتوحة ولا تُكتب فيها
        _me = null;
        unawaited(CompanyRoute.run(key, DebtCutoffApi.me).then((m) {
          if (mounted && m != null) setState(() => _me = m);
        }));
      } else {
        unawaited(DebtCutoffState.refresh().then((m) {
          if (mounted && m != null) setState(() => _me = m);
        }));
      }
    }
  }

  /// «كل الشركات»: شركة القسم المعروضة (null = المفتوحة، أو خارج الوضع).
  String? get _key => MergedSection.routeKeyOf(context);

  /// شركة القسم وكتابتها لا تُقبل الآن ⇒ سبب القفل (القراءة باقية): «كل الصفحات» للموظّف، أو routed_writes غير مُعلَن.
  String? get _routedLock {
    final key = _key;
    if (key == null) return null;
    return MergedOps.writeLockAt(key) ?? (_res?.data?.routedWrites == true ? null : tl('من صفحتها الآن — افتحها وحدها من «شركاتي»'));
  }

  /// نداءٌ برقم الموعد لشركة القسم (لا مرجع مشترك) — وفي غيرها كما هو.
  Future<T> _at<T>(Future<T> Function() body) {
    final key = _key;
    return key == null ? body() : CompanyRoute.run(key, body);
  }

  String _titled(String text) => MergedOps.withCompany(text, _key);

  bool get _canPostpone => _me?.canPostpone ?? false;
  bool get _canCancel => _me?.canCancel ?? false;
  bool get _canToggle => _me?.canToggle ?? false;

  Future<void> _load() async {
    final r = await _at(widget.load ?? DebtCutoffScheduleApi.upcoming);
    if (!mounted) return;
    setState(() {
      _res = r;
      _loading = false;
      // أوّل فتح: القسم الذي فيه أحد (اليوم ثمّ القادمون)
      final s = r.data;
      if (!_tabChosen && s != null && s.count(DcBucket.today) == 0 && s.count(DcBucket.upcoming) > 0) _tab = DcBucket.upcoming;
      _picked.removeWhere((k) => s == null || !s.items.any((x) => x.sub == k && x.isGrace));
    });
  }

  void _say(String text, {bool error = false}) {
    if (mounted) unawaited(showSheetSnack(context, text, isError: error));
  }

  Future<void> _guard(Future<void> Function() fn) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await fn();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<DcScheduleItem> get _shown {
    final s = _res?.data;
    if (s == null) return const [];
    final q = _q.trim().toLowerCase();
    return [
      for (final x in s.items)
        if (x.bucket == _tab &&
            (q.isEmpty || x.display.toLowerCase().contains(q) || (x.username ?? '').toLowerCase().contains(q) || x.sub.toLowerCase().contains(q)))
          x,
    ];
  }

  // ── القرارات ──────────────────────────────────────────────────────
  Future<void> _postpone(List<DcScheduleItem> items) => _guard(() async {
        final s = _res?.data;
        if (items.isEmpty || s == null) return;
        final one = items.length == 1 ? items.first : null;
        final key = _key;
        if (key != null && (one == null || (!one.isManual && one.idx == null))) {
          _say(
              one == null
                  ? tl('من «كل الشركات» لمشتركٍ واحد — للتأجيل الجماعيّ افتح الشركة وحدها من «شركاتي»')
                  : tl('تعذّر معرفة المشترك في شركته — افتحه من «المشتركين» ثمّ حاول'),
              error: true);
          return;
        }
        final d = await showDcDecisionSheet(
          context,
          title: _titled(one != null ? one.display : dcSubsText(items.length)),
          baseMs: one?.atMs,
          limits: s.limits,
          postpones30d: one?.postpones30d ?? 0,
          reasons: s.reasons,
          count: items.length,
        );
        if (d == null || !mounted) return;
        if (one != null && one.isManual && one.id != null) {
          final r = await _at(() => (widget.postponeManual ?? DebtCutoffScheduleApi.postponeManual)(one.id!, d.days!, reason: d.reason, note: d.note));
          if (!mounted) return;
          _say(r.ok ? tl('تأجّل موعده حتى {0}', [dcDay(r.data)]) : r.message ?? tl('تعذّر التأجيل'), error: !r.ok);
        } else {
          final subs = [
            for (final x in items)
              if (x.isGrace) x.sub
          ];
          final r = key == null
              ? await (widget.postpone ?? DebtCutoffScheduleApi.postpone)(subs, d.days!, reason: d.reason, note: d.note)
              // شركة القسم: مشتركٌ واحد بنافذته (idx واليوزر ومفتاحه)
              : await MergedOps.writeAt(key, one!.idx,
                  () => DebtCutoffScheduleApi.postpone(subs, d.days!, reason: d.reason, note: d.note, idx: one.idx, username: one.username));
          if (!mounted) return;
          if (!r.ok) {
            _say(r.message ?? tl('تعذّر التأجيل'), error: true);
          } else if (r.data!.postponed == 0) {
            _say(tl('لم يُؤجَّل أحد — لا موعد إيقافٍ له الآن (ربّما سدّد)'), error: true);
          } else {
            final o = r.data!;
            _say(o.postponed == 1 ? tl('تأجّل إيقافه حتى {0}', [dcDay(o.untilMs)]) : tl('تأجّل إيقاف {0}', [dcSubsText(o.postponed)]));
          }
          setState(() {
            _selecting = false;
            _picked.clear();
          });
        }
        await _load();
      });

  Future<void> _cancel(DcScheduleItem it) => _guard(() async {
        final s = _res?.data;
        if (it.id == null || s == null) return;
        final d = await showDcDecisionSheet(context, title: _titled(it.display), cancel: true, reasons: s.reasons, postpones30d: it.postpones30d);
        if (d == null || !mounted) return;
        final r = await _at(() => (widget.cancelManual ?? DebtCutoffScheduleApi.cancelManual)(it.id!, reason: d.reason, note: d.note));
        if (!mounted) return;
        _say(r.ok ? tl('أُلغي موعد إيقافه') : r.message ?? tl('تعذّر الإلغاء'), error: !r.ok);
        await _load();
      });

  Future<void> _exempt(DcScheduleItem it) => _guard(() async {
        final key = _key;
        final r = key == null
            ? await showDcExemptSheet(context, target: DcExemptTarget.sub(it.sub), title: it.display)
            // شركة القسم: المشترك بـidx واليوزر (لا مفتاح دفترٍ) بنافذته في شركته
            : await showDcExemptSheet(
                context,
                target: DcExemptTarget.subscriber(idx: it.idx, username: it.username),
                title: _titled(it.display),
                send: (target, on, {reason, days, until, maxDebt}) => MergedOps.writeAt(
                    key, it.idx, () => DebtCutoffApi.exemptSet(target, on, reason: reason, days: days, until: until, maxDebt: maxDebt)),
              );
        if (r == null || !mounted) return;
        _say(dcExemptSavedText(r));
        await _load();
      });

  Future<void> _disable(DcScheduleItem it) => _guard(() async {
        final ok = await showConfirmSheet(
          context,
          title: tl('إيقاف المشترك'),
          subtitle: _titled(it.display),
          message: tl('إيقاف {0} الآن؟ يعود للعمل حين يسدّد.', [it.display]),
          confirmLabel: tl('إيقاف'),
          icon: LucideIcons.powerOff300,
          tone: AppTone.warning,
        );
        if (ok != true || !mounted) return;
        final key = _key;
        final r = key == null
            ? await DebtCutoffApi.disable([it.sub])
            : await MergedOps.writeAt(key, it.idx, () => DebtCutoffApi.disable([it.sub], idx: it.idx, username: it.username));
        if (!mounted) return;
        if (!r.ok) {
          _say(r.message ?? tl('تعذّر الإيقاف — أعد المحاولة'), error: true);
        } else if (r.data!.done > 0) {
          _say(tl('أُوقف {0}', [it.display]));
        } else {
          final f = r.data!.results.isEmpty ? null : r.data!.results.first;
          _say(f?.message ?? tl('لم يُوقَف — لم يعد مستحقّاً (ربّما سدّد)'), error: true);
        }
        await _load();
      });

  Future<void> _enable(DcScheduleItem it) => _guard(() async {
        final key = _key;
        final r = key == null
            ? await DebtCutoffApi.enable([it.sub])
            : await MergedOps.writeAt(key, it.idx, () => DebtCutoffApi.enable([it.sub], idx: it.idx, username: it.username));
        if (!mounted) return;
        if (!r.ok || r.data!.done == 0) {
          final f = r.data == null || r.data!.results.isEmpty ? null : r.data!.results.first;
          _say(r.message ?? f?.message ?? tl('تعذّر التشغيل — أعد المحاولة'), error: true);
        } else {
          _say(tl('عاد {0} للعمل', [it.display]));
        }
        await _load();
      });

  Future<void> _openSubscriber(DcScheduleItem it) async {
    final nav = Navigator.of(context);
    final key = _key;
    // شركة القسم: صفّه من قائمة شركته (بمفتاحها) — لا بحث المفتوحة
    final sub = key == null
        ? await NotificationRouter.findSubscriber(it.username ?? it.idx ?? it.sub)
        : (it.idx == null && it.username == null
            ? null
            : await MergedOps.refetch(Subscriber(idx: it.idx, username: it.username ?? '', firstname: '', lastname: '', companyKey: key), fresh: false));
    if (!mounted) return;
    if (sub == null) {
      _say(tl('تعذّر إيجاد المشترك الآن — ابحث عنه من «المشتركين»'), error: true);
      return;
    }
    await nav.push(MaterialPageRoute<void>(builder: (_) => SubscriberDetailScreen(sub: sub)));
    if (mounted) unawaited(_load());
  }

  Future<void> _showHistory(DcScheduleItem it) async {
    await showAppSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (_) => DcHistorySheet(
        title: _titled(it.display),
        load: () => _at(() => (widget.history ?? (s) => DebtCutoffScheduleApi.history(sub: s))(it.sub)),
      ),
    );
  }

  /// قائمة إجراءات السطر — المقفل بصلاحيّته يظهر بسببه.
  Future<void> _actions(DcScheduleItem it) async {
    final pick = await showAppSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (ctx) {
        // كتابةٌ بشركة القسم لا تُقبل الآن ⇒ مقفلةٌ بمكانها بسببها (قبل الصلاحيّة)
        final why = _routedLock;
        Widget act(String id, IconData icon, String label, {bool allowed = true, Color? color, bool write = true}) {
          final lock = write ? why : null;
          final ok = allowed && lock == null;
          return ListTile(
            key: ValueKey('dcs-act-$id'),
            leading: Icon(ok ? icon : LucideIcons.lock300, size: 20, color: ok ? (color ?? AppColors.textHi) : AppColors.textMid),
            title: Text(label, style: AppType.body(color: ok ? (color ?? AppColors.textHi) : AppColors.textMid)),
            subtitle: ok ? null : Text(lock ?? tl('لا تملك هذه الصلاحيّة'), style: AppType.muted(color: AppColors.textMid)),
            onTap: ok ? () => Navigator.of(ctx).pop(id) : null,
          );
        }

        return DesignSheet(
          header: SheetHeaderBar(
            icon: LucideIcons.calendarClock300,
            title: _titled(it.display),
            subtitle: dcWhenText(it),
            subtitleMaxLines: 2,
            tint: AppColors.warning,
            tintBg: AppColors.warning.withValues(alpha: 0.12),
            onClose: () => Navigator.of(ctx).pop(),
          ),
          // ListTile يرسم حبره على أقرب Material — الورقة مزخرفةٌ بلونها، فلها Material شفّافٌ خاصّ (وإلّا لا يظهر الحبر)
          body: Material(
            type: MaterialType.transparency,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (!it.disabled) act('postpone', LucideIcons.calendarPlus300, tl('أجّل الإيقاف…'), allowed: _canPostpone),
              if (it.isManual) act('cancel', LucideIcons.timerOff300, tl('ألغِ الموعد…'), allowed: _canCancel, color: AppColors.error),
              if (it.isGrace && !it.disabled) act('exempt', LucideIcons.shieldCheck300, tl('لا يُوقَف…'), allowed: _canCancel),
              if (it.overdue) act('disable', LucideIcons.powerOff300, tl('أوقفه الآن'), allowed: _canToggle, color: AppColors.error),
              if (it.disabled) act('enable', LucideIcons.power300, tl('شغّله الآن'), allowed: _canToggle),
              act('history', LucideIcons.history300, tl('سجلّ قراراته'), write: false),
              act('open', LucideIcons.user300, tl('افتح المشترك'), write: false),
            ]),
          ),
        );
      },
    );
    if (pick == null || !mounted) return;
    switch (pick) {
      case 'postpone':
        await _postpone([it]);
      case 'cancel':
        await _cancel(it);
      case 'exempt':
        await _exempt(it);
      case 'disable':
        await _disable(it);
      case 'enable':
        await _enable(it);
      case 'history':
        await _showHistory(it);
      case 'open':
        await _openSubscriber(it);
    }
  }

  // ── الواجهة ───────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final s = _res?.data;
    final pickedItems = [
      for (final x in s?.items ?? const <DcScheduleItem>[])
        if (_picked.contains(x.sub) && x.isGrace) x
    ];
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          iconTheme: IconThemeData(color: AppColors.textHi),
          title: Text(DcScheduleScreen.title, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
          actions: [
            IconButton(
              key: const ValueKey('dcs-report'),
              tooltip: tl('تقرير التأجيلات'),
              icon: const Icon(LucideIcons.chartColumn300, size: 20),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DcPostponesReportScreen())),
            ),
          ],
        ),
        title: DcScheduleScreen.title,
      ),
      bottomNavigationBar: _selecting && pickedItems.isNotEmpty
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.xs, Sp.lg, Sp.sm),
                child: FilledButton.icon(
                  key: const ValueKey('dcs-bulk-postpone'),
                  onPressed: _busy || !_canPostpone ? null : () => _postpone(pickedItems),
                  icon: const Icon(LucideIcons.calendarPlus300, size: 18),
                  label: Text(tl('أجّل المحدَّدين ({0})', [pickedItems.length])),
                ),
              ),
            )
          : null,
      body: _loading
          ? const LookLoading(child: Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge), children: _body()),
            ),
    );
  }

  List<Widget> _body() {
    final r = _res;
    final s = r?.data;
    if (r == null || !r.ok || s == null) {
      return [_center(LucideIcons.wifiOff300, r?.message ?? tl('تعذّرت قراءة مواعيد الإيقاف'), tl('اسحب للأسفل لإعادة المحاولة'))];
    }
    final rows = _shown;
    final graceShown = [
      for (final x in rows)
        if (x.isGrace && !x.disabled) x
    ];
    return [
      Row(children: [
        for (final b in DcBucket.values) ...[
          if (b != DcBucket.today) const SizedBox(width: Sp.sm),
          Expanded(child: _tabTile(b, s.count(b))),
        ],
      ]),
      const SizedBox(height: Sp.md),
      TextField(
        key: const ValueKey('dcs-search'),
        onChanged: (v) => setState(() => _q = v),
        style: AppType.body(color: AppColors.textHi),
        decoration: InputDecoration(
          isDense: true,
          prefixIcon: const Icon(LucideIcons.search300, size: 18),
          hintText: tl('ابحث باسم المشترك أو يوزره'),
          border: const OutlineInputBorder(),
        ),
      ),
      // التحديد الجماعيّ للمفتوحة وحدها (الخادم يقبل الموجَّه لمشتركٍ واحد)
      if (graceShown.isNotEmpty && _tab != DcBucket.disabled && _key == null) ...[
        const SizedBox(height: Sp.xs),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey('dcs-select'),
            onPressed: () => setState(() {
              _selecting = !_selecting;
              _picked.clear();
            }),
            icon: Icon(_selecting ? LucideIcons.x300 : LucideIcons.listChecks300, size: 16),
            label: Text(_selecting ? tl('إلغاء التحديد') : tl('تحديد أكثر من مشترك')),
          ),
        ),
      ] else
        const SizedBox(height: Sp.md),
      if (rows.isEmpty)
        _center(
          LucideIcons.calendarCheck300,
          switch (_tab) {
            DcBucket.today => tl('لا إيقاف اليوم'),
            DcBucket.upcoming => tl('لا مواعيد إيقافٍ قادمة'),
            DcBucket.disabled => tl('لا أحد موقوفٌ للدين الآن'),
          },
          _q.trim().isNotEmpty ? tl('لا نتيجة لبحثك') : '',
        )
      else
        for (final x in rows) ...[_row(x), const SizedBox(height: Sp.sm)],
    ];
  }

  Widget _tabTile(DcBucket b, int n) {
    final on = _tab == b;
    final (label, icon, tone) = switch (b) {
      DcBucket.today => (tl('اليوم'), LucideIcons.alarmClock300, AppColors.error),
      DcBucket.upcoming => (tl('القادمون'), LucideIcons.calendarClock300, AppColors.warning),
      DcBucket.disabled => (tl('موقوفون للدين'), LucideIcons.powerOff300, AppColors.textMid),
    };
    return Material(
      key: ValueKey('dcs-tab-${b.name}'),
      color: on ? AppColors.brand.withValues(alpha: 0.10) : AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(R.md),
        side: BorderSide(color: on ? AppColors.brand : AppColors.border, width: on ? 1 : 0.5),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.md),
        onTap: () => setState(() {
          _tab = b;
          _tabChosen = true;
          _selecting = false;
          _picked.clear();
        }),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.sm),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 16, color: tone),
            const SizedBox(height: Sp.xxs),
            Text('$n', style: AppType.title(color: AppColors.textHi)),
            Text(label, maxLines: 2, style: AppType.muted(color: AppColors.textMid)),
          ]),
        ),
      ),
    );
  }

  Widget _row(DcScheduleItem it) {
    final picked = _picked.contains(it.sub);
    final canPick = _selecting && it.isGrace && !it.disabled;
    final last = it.lastPostpone;
    final debt = it.debt;
    final tone = it.disabled
        ? AppColors.textMid
        : it.overdue
            ? AppColors.error
            : AppColors.warning;
    return Material(
      key: ValueKey('dcs-row-${it.kind}-${it.id ?? it.sub}'),
      color: picked ? AppColors.brand.withValues(alpha: 0.08) : AppColors.surface,
      shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md), side: BorderSide(color: picked ? AppColors.brand : AppColors.border, width: 0.5)),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.md),
        onTap: _busy
            ? null
            : canPick
                ? () => setState(() => picked ? _picked.remove(it.sub) : _picked.add(it.sub))
                : () => _actions(it),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (canPick) ...[
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(picked ? LucideIcons.squareCheck300 : LucideIcons.square300, size: 20, color: picked ? AppColors.brand : AppColors.textMid),
              ),
              const SizedBox(width: Sp.sm),
            ],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(
                  spacing: Sp.sm,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(it.display, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.bodyBold().copyWith(color: AppColors.textHi)),
                    if (debt != null && debt > 0)
                      Text(dcIqd(debt), textDirection: TextDirection.ltr, style: AppType.label(color: AppColors.error).copyWith(fontWeight: FontWeight.w700)),
                  ],
                ),
                const SizedBox(height: Sp.xxs),
                Text(dcKindText(it), style: AppType.muted(color: AppColors.textMid)),
                const SizedBox(height: Sp.xxs),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(it.disabled ? LucideIcons.powerOff300 : LucideIcons.clock300, size: 14, color: tone),
                  ),
                  const SizedBox(width: Sp.x6),
                  Expanded(
                    child: Text(dcWhenText(it),
                        key: ValueKey('dcs-when-${it.id ?? it.sub}'), maxLines: 3, style: AppType.label(color: tone).copyWith(height: 1.4)),
                  ),
                ]),
                if (it.postpones30d > 0) ...[
                  const SizedBox(height: Sp.xxs),
                  Text(
                    last == null
                        ? tl('أُجّل {0} خلال 30 يوماً', [dcTimesText(it.postpones30d)])
                        : tl('أُجّل {0} خلال 30 يوماً — آخرها: {1} ({2})', [dcTimesText(it.postpones30d), dcWhyText(last), dcByText(last)]),
                    key: ValueKey('dcs-postpones-${it.id ?? it.sub}'),
                    maxLines: 3,
                    style: AppType.muted(color: it.postpones30d >= 3 ? AppColors.warning : AppColors.textMid).copyWith(height: 1.4),
                  ),
                ],
              ]),
            ),
            if (!canPick) ...[
              const SizedBox(width: Sp.xs),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(LucideIcons.ellipsisVertical300, size: 18, color: AppColors.textMid),
              ),
            ],
          ]),
        ),
      ),
    );
  }

  Widget _center(IconData icon, String title, String sub) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Sp.huge),
        child: Column(children: [
          Icon(icon, size: 40, color: AppColors.textMid),
          const SizedBox(height: Sp.sm),
          Text(title, textAlign: TextAlign.center, style: AppType.bodyBold().copyWith(color: AppColors.textHi)),
          if (sub.isNotEmpty) ...[
            const SizedBox(height: Sp.xxs),
            Text(sub, textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
          ],
        ]),
      );
}

/// سجلّ قرارات مشتركٍ واحد: كلّ تأجيلٍ وإلغاءٍ و«لا يُوقَف» بسببه ومن فعله ومتى.
class DcHistorySheet extends StatefulWidget {
  const DcHistorySheet({super.key, required this.title, required this.load});
  final String title;
  final Future<DcResult<DcPostponeHistory>> Function() load;

  @override
  State<DcHistorySheet> createState() => _DcHistorySheetState();
}

class _DcHistorySheetState extends State<DcHistorySheet> {
  DcResult<DcPostponeHistory>? _res;

  @override
  void initState() {
    super.initState();
    unawaited(widget.load().then((r) {
      if (mounted) setState(() => _res = r);
    }));
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final r = _res;
    final h = r?.data;
    return DesignSheet(
      key: const ValueKey('dc-history-sheet'),
      header: SheetHeaderBar(
        icon: LucideIcons.history300,
        title: tl('سجلّ قراراته'),
        subtitle: widget.title,
        subtitleMaxLines: 2,
        tint: AppColors.info,
        tintBg: AppColors.info.withValues(alpha: 0.12),
        onClose: () => Navigator.of(context).pop(),
      ),
      body: r == null
          ? const Padding(padding: EdgeInsets.all(Sp.xl), child: Center(child: CircularProgressIndicator()))
          : h == null
              ? Text(r.message ?? tl('تعذّرت قراءة السجلّ'), style: AppType.body(color: AppColors.error))
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(
                    h.postpones30d == 0 ? tl('لم يُؤجَّل خلال 30 يوماً') : tl('أُجّل {0} خلال 30 يوماً', [dcTimesText(h.postpones30d)]),
                    key: const ValueKey('dc-history-count'),
                    style: AppType.label(color: h.postpones30d >= 3 ? AppColors.warning : AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: Sp.sm),
                  if (h.items.isEmpty)
                    Text(tl('لا قرارات مسجّلة له بعد'), style: AppType.muted(color: AppColors.textMid))
                  else
                    for (final x in h.items)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Sp.sm),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Icon(
                              x.action == 'cancel'
                                  ? LucideIcons.timerOff300
                                  : x.action == 'exempt'
                                      ? LucideIcons.shieldCheck300
                                      : LucideIcons.calendarPlus300,
                              size: 16,
                              color: AppColors.textMid,
                            ),
                          ),
                          const SizedBox(width: Sp.sm),
                          Expanded(child: Text(dcDecisionLine(x), maxLines: 4, style: AppType.body(color: AppColors.textHi).copyWith(height: 1.5))),
                        ]),
                      ),
                ]),
    );
  }
}
