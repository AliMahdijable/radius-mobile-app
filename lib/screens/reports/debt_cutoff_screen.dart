import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/debt_cutoff_api.dart';
import '../../api/debt_cutoff_rules_api.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/permission_locked.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/delivery_channels.dart';
import 'debt_cutoff_rules_screen.dart';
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

  static final title = tl('إيقاف المدينين');

  @override
  State<DebtCutoffScreen> createState() => _DebtCutoffScreenState();
}

/// المرشّحات بترتيب الموقع — `null` = الكلّ.
const List<(DcStatus?, String)> _filters = [
  (DcStatus.due, 'مستحقّ'),
  (DcStatus.disabled, 'موقوف'),
  (DcStatus.warn, 'قريباً'),
  (DcStatus.watch, 'ضمن المهلة'),
  (DcStatus.mismatch, 'راجع حسابه'),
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
  DcMe? _me = DebtCutoffState.last;

  /// آخر ردٍّ للقائمة — الإعدادات والعدّادات منه.
  DcList? _page;

  /// قواعد «الإيقاف المجدول» لبطاقتها (null = لم تُقرأ أو تعذّرت — البطاقة تبقى وتفتح الشاشة).
  DcRules? _rules;
  final List<DcItem> _items = [];
  DcStatus? _filter = DcStatus.due;
  bool _loading = true;
  bool _listLoading = false;
  bool _moreBusy = false;
  bool _busy = false;
  String? _error;
  int _gen = 0;

  bool get _off => _page != null && !_page!.settings.enabled;
  bool get _canToggle => _me?.canToggle ?? false;
  bool get _canManage => _me?.canManage ?? false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final gen = ++_gen;
    setState(() => _error = null);
    final me = await DebtCutoffState.refresh();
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
    var r = await DebtCutoffApi.list(status: _filter);
    if (!mounted || gen != _gen) return;
    // مطفأة بإعدادات الوكيل ⇒ الخادم لا يرسل إلّا من أوقفناه: قائمةٌ واحدة بلا مرشّح
    if (r.ok && !r.data!.settings.enabled && _filter != null) {
      r = await DebtCutoffApi.list();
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
    if (r.ok) _loadRules(gen);
  }

  /// بطاقة «الإيقاف المجدول»: قراءةٌ خفيفة بعد القائمة — فشلها لا يُظهر خطأً (البطاقة تفتح الشاشة وهي تقرأ من جديد).
  Future<void> _loadRules(int gen) async {
    final r = await DebtCutoffRulesApi.list();
    if (!mounted || gen != _gen) return;
    setState(() => _rules = r.ok ? r.data : null);
  }

  Future<void> _openRules() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => DebtCutoffRulesScreen(canManage: _canManage, masterEnabled: !_off),
    ));
    if (mounted) _load();
  }

  Future<void> _more() async {
    if (_moreBusy || _page == null) return;
    final gen = _gen;
    setState(() => _moreBusy = true);
    final r = await DebtCutoffApi.list(status: _off ? null : _filter, offset: _items.length);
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
      _say(tl('{0}تعذّر إيقاف {1}{2}', [done > 0 ? tl('انطفى {0} مشترك — و', [done]) : '', failed.length, why.isEmpty ? '' : ': $why']), error: true);
    } else if (done > 0) {
      _say(tl('انطفى {0} مشترك', [done]));
    } else {
      _say(tl('ما بقي أحد مستحقّاً — ربّما سدّد'));
    }
  }

  Future<void> _disable(DcItem it) => _guard(() async {
        final who = dcWho(it);
        final ok = await showConfirmSheet(
          context,
          title: tl('إيقاف المشترك'),
          subtitle: who.title,
          message: tl('إيقاف {0} الآن؟ يرجع يشتغل حين يسدّد.', [who.title]),
          confirmLabel: tl('إيقاف'),
          icon: LucideIcons.powerOff300,
          tone: AppTone.warning,
        );
        if (ok != true || !mounted) return;
        final r = await DebtCutoffApi.disable([it.sub]);
        if (!mounted) return;
        if (!r.ok) {
          _say(r.message ?? tl('تعذّر الإيقاف — أعد المحاولة'), error: true);
        } else {
          _sayDisabled(r.data!.done, r.data!.failed);
        }
        await _load();
      });

  Future<void> _disableAll() => _guard(() async {
        final n = _page?.counts.due ?? 0;
        final ok = await showConfirmSheet(
          context,
          title: tl('إيقاف الكلّ'),
          message: tl('إيقاف {0} مشترك الآن؟ يرجعون يشتغلون حين يسدّدون.', [n]),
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

  Future<void> _postpone(DcItem it) => _guard(() async {
        final r = await DebtCutoffApi.postpone([it.sub], 3);
        if (!mounted) return;
        _say(r.ok ? tl('تأجّل {0}', [dcDaysLabel(3)]) : r.message ?? tl('تعذّر التأجيل'), error: !r.ok);
        await _load();
      });

  Future<void> _exempt(DcItem it, bool on) => _guard(() async {
        final r = await DebtCutoffApi.exempt(it.sub, on);
        if (!mounted) return;
        _say(r.ok ? (on ? tl('صار «لا يطفى أبداً»') : tl('رجع ضمن الإيقاف')) : r.message ?? tl('تعذّر الحفظ'), error: !r.ok);
        await _load();
      });

  Future<void> _enable(DcItem it) => _guard(() async {
        final r = await DebtCutoffApi.enable([it.sub]);
        if (!mounted) return;
        if (!r.ok) {
          _say(r.message ?? tl('تعذّر التشغيل — أعد المحاولة'), error: true);
        } else if (r.data!.done == 0) {
          final f = r.data!.results.isEmpty ? null : r.data!.results.first;
          _say(f?.message ?? tl('تعذّر التشغيل — أعد المحاولة'), error: true);
        } else {
          final g = r.data!.results.where((y) => y.ok && y.untilMs != null).firstOrNull;
          _say(g != null ? tl('رجع يشتغل — مهلته الجديدة حتى {0}', [dcDay(g.untilMs)]) : tl('رجع يشتغل'));
        }
        await _load();
      });

  Future<void> _openSettings() async {
    if (!_canManage) {
      showNoPermission(context, action: true);
      return;
    }
    final s = _page?.settings;
    if (s == null) return;
    final saved = await showDebtCutoffSettingsSheet(context, current: s);
    if (saved == null || !mounted) return;
    _say(saved.enabled ? tl('حُفظت — «إيقاف المدينين» شغّالة') : tl('أُطفئت'));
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
            _StartCard(canManage: _canManage, held: c.disabled, onOpen: _openSettings),
            // القواعد تُجهَّز والميزة مطفأة (لا تشتغل حتى تُشغَّل — شاشتها تقول ذلك)
            const SizedBox(height: Sp.sm),
            _RulesCard(rules: _rules, onOpen: _openRules),
          ] else ...[
            RpCard(
              key: const ValueKey('dc-settings-line'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              child: Text(
                '${dcSettingsLine(s)}${s.appliesFromMs != null ? ' · منذ ${dcDay(s.appliesFromMs)}' : ''}',
                style: AppType.muted(color: AppColors.textMid),
              ),
            ),
            const SizedBox(height: Sp.sm),
            RpHeroKpi(
              key: const ValueKey('dc-hero'),
              kpi: RpKpi(
                id: 'due',
                label: tl('مستحقّون للإيقاف'),
                value: c.due,
                display: c.due > 0 ? tl('{0} مشترك · {1}', [c.due, rpMoney(c.dueSum)]) : tl('{0} مشترك', [c.due]),
                icon: LucideIcons.userX300,
                tone: c.due > 0 ? RpTone.loss : RpTone.neutral,
                isCount: true,
              ),
              compareWith: '',
              spark: const [],
              note: s.auto ? tl('يطفيهم النظام نهاراً وحده ويُشعرك') : tl('لا ينطفي أحدٌ بلا ضغطتك — «إيقاف» أو «أجّل»'),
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
                    label: tl('راجع حسابهم'),
                    value: c.mismatch,
                    icon: LucideIcons.triangleAlert300,
                    tone: RpTone.debt,
                    isCount: true,
                    hint: tl('لا يطفى أحدٌ منهم'),
                  ),
              ],
            ),
            const SizedBox(height: Sp.sm),
            _RulesCard(rules: _rules, onOpen: _openRules),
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
                  if (!_off && _filter == DcStatus.due && c.due > 1) ...[
                    const SizedBox(height: Sp.sm),
                    _ActButton(
                      key: const ValueKey('dc-disable-all'),
                      label: tl('إيقاف الكلّ ({0})', [c.due]),
                      icon: LucideIcons.powerOff300,
                      kind: _ActKind.danger,
                      locked: !_canToggle,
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
                        _filter == DcStatus.due ? tl('لا أحد خلصت مهلته الآن') : tl('لا أحد هنا'),
                        textAlign: TextAlign.center,
                        style: AppType.muted(color: AppColors.textMid),
                      ),
                    )
                  else ...[
                    for (final it in _items) ...[
                      _DcItemCard(
                        it: it,
                        canToggle: _canToggle,
                        busy: _busy,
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
  const _StartCard({required this.canManage, required this.held, required this.onOpen});
  final bool canManage;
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
            tl('شغّلها واختر مهلة كلّ نوع دين (تفعيل · بيع مواد · يدويّ). تنطبق على الديون الجديدة من لحظة التشغيل، ويوصل المشترك تحذيرٌ قبل '
            'الإيقاف بيوم، ويرجع يشتغل حين يسدّد.'),
            style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.6),
          ),
          if (held > 0) ...[
            const SizedBox(height: Sp.sm),
            Text(
              tl('{0} مشترك أوقفته قبل إطفائها — يرجع كلٌّ منهم حين يسدّد، أو شغّله بيدك من القائمة.', [held]),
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
            onPressed: onOpen,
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
  });
  final String label;
  final IconData icon;
  final _ActKind kind;
  final VoidCallback onPressed;
  final bool locked;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button));
    const pad = EdgeInsets.symmetric(horizontal: Sp.sm);
    final tap = locked ? () => showNoPermission(context, action: true) : (busy ? null : onPressed);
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
    required this.busy,
    required this.onDisable,
    required this.onEnable,
    required this.onPostpone,
    required this.onExempt,
  });
  final DcItem it;
  final bool canToggle;
  final bool busy;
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
      onPressed: !canToggle ? () => showNoPermission(context, action: true) : (busy ? null : () => onExempt(!it.exempt)),
      icon: Icon(!canToggle ? LucideIcons.lock300 : (it.exempt ? LucideIcons.undo2300 : LucideIcons.shieldCheck300), size: 15),
      label: Text(it.exempt ? tl('رجّعه ضمن الإيقاف') : tl('لا يطفى أبداً')),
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
                    ToneChip(key: ValueKey('dc-status-${it.sub}'), label: dcStatusLabel[s]!, tone: _toneOf(s), dense: true),
                    if (it.exempt) ToneChip(label: tl('لا يطفى أبداً'), tone: AppTone.success, dense: true),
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
              tl('انطفى {0}{1}', [dcDay(it.disabledAtMs), it.disabledBy != null && it.disabledBy != 'auto' ? tl(' — بواسطة {0}', [it.disabledBy]) : tl(' — تلقائيّاً')]),
              key: ValueKey('dc-off-at-${it.sub}'),
              style: small,
            ),
          if ((s == DcStatus.warn || s == DcStatus.watch) && it.nextAtMs != null) Text(tl('تنتهي مهلته {0}', [dcDay(it.nextAtMs)]), style: small),
          if (it.postponedUntilMs != null) Text(tl('مؤجَّل حتى {0}', [dcDay(it.postponedUntilMs)]), style: small),
          if (s == DcStatus.mismatch) Text(tl('حركات دينه لا تطابق رصيده — راجعه، ولا يطفى حتى يتطابق'), style: small.copyWith(color: AppColors.warning)),
          if (it.lastError != null) Text(tl('آخر محاولة: {0}', [it.lastError]), key: ValueKey('dc-err-${it.sub}'), style: small.copyWith(color: AppColors.error)),
          if (s == DcStatus.due) ...[
            const SizedBox(height: Sp.sm),
            Row(children: [
              Expanded(
                child: _ActButton(
                  key: ValueKey('dc-disable-${it.sub}'),
                  label: tl('إيقاف'),
                  icon: LucideIcons.powerOff300,
                  kind: _ActKind.danger,
                  locked: !canToggle,
                  busy: busy,
                  onPressed: onDisable,
                ),
              ),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: _ActButton(
                  key: ValueKey('dc-postpone-${it.sub}'),
                  label: tl('أجّل {0}', [dcDaysLabel(3)]),
                  icon: LucideIcons.pauseCircle300,
                  kind: _ActKind.outline,
                  locked: !canToggle,
                  busy: busy,
                  onPressed: onPostpone,
                ),
              ),
            ]),
          ],
          if (s == DcStatus.disabled) ...[
            const SizedBox(height: Sp.sm),
            _ActButton(
              key: ValueKey('dc-enable-${it.sub}'),
              label: tl('شغّله الآن'),
              icon: LucideIcons.power300,
              kind: _ActKind.success,
              locked: !canToggle,
              busy: busy,
              onPressed: onEnable,
            ),
          ],
          if (s != DcStatus.mismatch) Align(alignment: AlignmentDirectional.centerStart, child: exemptBtn),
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
Future<DcSettings?> showDebtCutoffSettingsSheet(BuildContext context, {required DcSettings current}) {
  return showAppSheet<DcSettings>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => DcSettingsSheet(current: current),
  );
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
  const DcSettingsSheet({super.key, required this.current});
  final DcSettings current;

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

  bool get _invalid => _custom.values.any((x) => dcParseDays(x.text) == null);

  @override
  void initState() {
    super.initState();
    for (final c in DcCat.values) {
      final v = widget.current.kinds[c];
      if (v != null && !dcIsPreset(v)) _custom[c] = (text: '$v', before: v);
      _ctl[c] = TextEditingController(text: _custom[c]?.text ?? '');
    }
    _schedulePreview(now: true);
  }

  @override
  void dispose() {
    _deb?.cancel();
    for (final c in _ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _schedulePreview({bool now = false}) {
    _deb?.cancel();
    _deb = Timer(now ? Duration.zero : const Duration(milliseconds: 350), _runPreview);
  }

  Future<void> _runPreview() async {
    final gen = ++_pgen;
    if (mounted) setState(() => _previewBusy = true);
    final r = await DebtCutoffApi.preview(_draft.toPreviewBody());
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
    final r = await DebtCutoffApi.saveSettings(body);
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
      message: tl('ما ينطفي أحدٌ جديد ولا يوصل تحذير. اللي انطفوا بسببها يرجعون حين يسدّدون، أو شغّلهم بيدك من القائمة.'),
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
        Text(tl('{0} — يطفى إذا ما سدّد خلال:', [dcCatLabel[c]]), style: AppType.label()),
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
                Text(widget.current.enabled ? tl('بهذه الإعدادات هسه:') : tl('لو شغّلتها هسه:'), style: style.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: Sp.xxs),
                Text(tl('مستحقّ إيقاف {0} · خلال يوم {1} · ضمن المهلة {2}', [p.due, p.warn, p.watch]), key: const ValueKey('dc-preview-counts'), style: style),
                Text(tl('من {0} مدين عندك', [p.indebt]), style: AppType.muted(color: AppColors.textMid)),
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
        subtitle: tl('كلّها اختياريّة — اختر ما يدخل ومتى'),
        onClose: _busy ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('dc-save'),
        label: _busy ? tl('جارٍ الحفظ...') : (_invalid ? tl('صحّح عدد الأيّام') : (widget.current.enabled ? tl('حفظ') : tl('شغّل «إيقاف المدينين»'))),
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
                  labels: [tl('يسألك أوّل'), tl('يطفي تلقائيّاً')],
                  selectedIndex: d.auto ? 1 : 0,
                  onSelect: (i) => _set(d.copyWith(mode: i == 1 ? 'auto' : 'ask')),
                ),
                const SizedBox(height: Sp.x6),
                Text(
                  d.auto ? tl('يطفيهم النظام نهاراً وحده ويُشعرك.') : tl('كلّ يوم يوصلك «خلصت مهلتهم» وتقرّر: إيقاف أو أجّل. بلا ضغطتك يبقى شغّالاً.'),
                  style: AppType.muted(color: AppColors.textMid),
                ),
              ],
            ),
          ),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: tl('يرجع يشتغل حين يسدّد'),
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
          _previewBox(),
        ],
      ),
    );
  }
}
