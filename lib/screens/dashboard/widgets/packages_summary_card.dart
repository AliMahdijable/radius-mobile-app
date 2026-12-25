import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../api/package_report_api.dart';
import '../../../core/platform/desktop_layout.dart';
import '../../../core/util/format.dart';
import '../../../core/widgets/permission_locked.dart';
import '../../../services/app_resumed_signal.dart';
import '../../../services/dashboard_load_order.dart';
import '../../../services/dashboard_refresh_signal.dart';
import '../../../services/merged_mode.dart';
import '../../../services/subscriber_events.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../desktop/desk_widgets.dart';
import '../../reports/package_distribution_screen.dart' show packagePartText;
import '../../reports/v2/package_dist_v2_screen.dart';
import '../../reports/v2/report_period.dart';
import '../../reports/widgets/date_range_chip.dart';
import '../../reports/widgets/scope_helper.dart';
import 'pill_tabs.dart';
import '../../../core/widgets/money_text.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «توزيع الباقات» في الرئيسيّة (#٥ — طلب المالك ٢٥ أكتوبر: «مختصر منهن بشكل كارتات بالداش بورد وبالتطبيق يتضمنن بنطاق
/// العرض وصلاحيات الموظفين»).
///
/// مختصر التقرير لفترةٍ تُختار باختصار (اليوم · أمس · الأسبوع الماضي · الشهر الماضي) كبطاقة الويب: الفعّالون من الكلّ · التفعيلات وتمديداتها · الربح المقدَّر لصاحب الحساب وحده
/// (قرار الخادم: `owner`) أو عدد الباقات للموظّف · أكثر ٤ باقاتٍ فعّالين بشريط حصّة · «التقرير الكامل».
///
/// - القسم في «نطاق العرض» (`packages`) يُخفى كغيره؛ والمقفل (بلا «التقرير الماليّ») لا يبني هذه الودجة أصلاً — المتّصل
///   يعرض بطاقة القفل مكانها، فلا نداء. وردٌّ ٤٠٣ (صلاحيّةٌ سُحبت بعد آخر تحديث) ⇒ قفلٌ هنا لا «تعذّر».
/// - «كل الشركات»: للشركة المختارة في الشريط (موجَّهاً)؛ بلا اختيارٍ سطرٌ يطلبه — باقات الشركات لا تُجمع.
/// - تتحدّث مع أيّ عمليّة مشترك، والرجوع من الخلفيّة، وسحب التحديث — كبطاقة الإيرادات.
class PackagesSummaryCard extends StatefulWidget {
  const PackagesSummaryCard({super.key, this.embedded = false});

  /// داخل بطاقة الهاتف المدموجة ([MoneyTabsCard]): بلا إطارٍ ولا عنوانٍ (التبويب يسمّيها) — سطر الفترة و«التقرير الكامل».
  final bool embedded;

  static const top = 4;

  /// نطاق تقارير البطاقة (المدير المسجّل) — منفذ اختبار لسباق «الكارت يُغلق أثناء انتظاره» (٢٥ ديسمبر).
  @visibleForTesting
  static Future<List<String>> Function() scopeIds = loadScopeUserIds;

  /// اختصارات الفترة (المالك ٢٥ أكتوبر: «اختصارات سريعة تتغير مع القيمة: اليوم، أمس، الأسبوع الماضي، الشهر الماضي»).
  /// الفعّالون والربح المقدَّر حالةُ الآن — الفترة تغيّر التفعيلات والتمديدات وحركة الباقات.
  static const periods = ['today', 'yesterday', 'last_week', 'last_month'];

  static DateRange rangeOf(String period) => switch (period) {
        'yesterday' => DateRange.yesterday(),
        // أسبوع التقرير نفسه (السبت ⇐ الجمعة) — البطاقة تفتح التقرير بفترتها فالرقمان واحد
        'last_week' => _reportRange(RpPreset.lastWeek, 'reports.last_week'),
        'last_month' => DateRange.lastMonth(),
        _ => DateRange.today(),
      };

  static DateRange _reportRange(RpPreset p, String labelKey) {
    final r = RpRange.of(p, now: DateTime.now());
    return DateRange(r.from, r.to, label: labelKey.tr());
  }

  @override
  State<PackagesSummaryCard> createState() => _PackagesSummaryCardState();
}

class _PackagesSummaryCardState extends State<PackagesSummaryCard> {
  PackageReport? _data;
  String? _error;
  bool _loading = true;
  bool _denied = false;
  bool _needsFocus = false;
  int _gen = 0;

  /// الفترة المختارة — تُحفظ على الجهاز (آخر اختيارٍ يبقى).
  String _period = PackagesSummaryCard.periods.first;
  static const _periodKey = 'pkgcard.period';

  /// «الربح المقدَّر» مخفيٌّ حتى يُظهره صاحب الحساب (المالك ٢٥ أكتوبر: «خلي مخفي الا يظهر الشخص… حتى لاتصير خربطه
  /// بينه وبين الايرادات اعلاه») — واختياره يُحفظ على الجهاز كالفترة.
  bool _showProfit = false;

  /// تحميل التقرير الكامل جارٍ (إظهار الأرباح فوق ردّ «الأعداد وحدها») — المقدَّر مؤشّر تحميل لا «—» حتى يصل.
  bool _loadingFull = false;
  static const _profitKey = 'pkgcard.show_profit';

  @override
  void initState() {
    super.initState();
    _restorePrefs();
    SubscriberEvents.dataChanged.addListener(_load);
    AppResumedSignal.tick.addListener(_load);
    DashboardRefreshSignal.tick.addListener(_load);
    MergedMode.active.addListener(_onScopeChanged);
    MergedMode.focus.addListener(_onScopeChanged);
  }

  @override
  void dispose() {
    SubscriberEvents.dataChanged.removeListener(_load);
    AppResumedSignal.tick.removeListener(_load);
    DashboardRefreshSignal.tick.removeListener(_load);
    MergedMode.active.removeListener(_onScopeChanged);
    MergedMode.focus.removeListener(_onScopeChanged);
    super.dispose();
  }

  /// شركةٌ أخرى ⇒ لا تبقى أرقام السابقة لحظةً تحت اسم غيرها.
  void _onScopeChanged() {
    if (!mounted) return;
    setState(() {
      _data = null;
      _error = null;
    });
    _load();
  }

  Future<void> _restorePrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getString(_periodKey);
      if (v != null && PackagesSummaryCard.periods.contains(v)) _period = v;
      _showProfit = prefs.getBool(_profitKey) ?? false;
    } catch (_) {/* الافتراضيّ: اليوم، والربح مخفيّ */}
    _load();
  }

  void _setShowProfit(bool v) {
    setState(() => _showProfit = v);
    SharedPreferences.getInstance().then((p) => p.setBool(_profitKey, v)).catchError((_) => false);
    // ١٤ نوفمبر (الخيار «٣»): المعروض «أعدادٌ وحدها» بلا أسعار ⇒ الإظهار يجلب الكامل حيّاً الآن
    if (v && (_data?.countsOnly ?? false)) {
      setState(() => _loadingFull = true); // المؤشّر من لحظة الضغط، لا «—» ثمّ مؤشّر
      _load(user: true);
    }
  }

  void _pick(String period) {
    if (period == _period) return;
    setState(() {
      _period = period;
      _data = null;
      _error = null;
    });
    _load(user: true);
    SharedPreferences.getInstance().then((p) => p.setString(_periodKey, period)).catchError((_) => false);
  }

  /// [user]: اختيار المدير مدّةً — يجلب فوراً. غيره (الفتح، عمليّة، رجوعٌ للتطبيق) ينتظر المشتركين أوّلاً ([DashboardLoadOrder]،
  /// المالك ١٤ نوفمبر: «الاولية لتحميل المشتركين ثم بقيه الامور»).
  Future<void> _load({bool user = false}) async {
    if (!mounted) return;
    final gen = ++_gen;
    if (!user) {
      await DashboardLoadOrder.afterSubscribers();
      if (!mounted || gen != _gen) return;
    }
    final merged = MergedMode.active.value;
    final focused = merged ? MergedMode.focused : null;
    if (merged && focused == null) {
      setState(() {
        _needsFocus = true;
        _loading = false;
        _loadingFull = false;
        _data = null;
        _error = null;
      });
      return;
    }
    // «كل الصفحات» للموظّف: الصفحة المختارة بلا reports.packages بخريطتها ⇒ لا طلب، والبطاقة «لا صلاحيّة» كرفض الخادم
    if (focused != null && MergedMode.pagePerm(focused.key, 'reports.packages') == false) {
      setState(() {
        _needsFocus = false;
        _loading = false;
        _denied = true;
        _loadingFull = false;
        _data = null;
        _error = null;
      });
      return;
    }
    setState(() {
      _needsFocus = false;
      _loading = _data == null;
    });
    final range = PackagesSummaryCard.rangeOf(_period);
    final ids = focused == null ? await PackagesSummaryCard.scopeIds() : null;
    // ٢٥ ديسمبر (Crashlytics 220 «Null check» داخل setState، ٢٠ حدثاً): قراءة رقم المدير من التخزين الآمن تبطؤ على بعض الهواتف،
    // والكارت قد يُغلق أثناءها (تبديل صفحة، خروج) ⇒ لا تحديث لكارتٍ مغلق ولا لطلبٍ أحدث منه — ولا طلب تقريرٍ لا يُعرض.
    if (!mounted || gen != _gen) return;
    // ١٤ نوفمبر (المالك: الخيار «٣»): الأرباح مخفيّة ⇒ الأعداد وحدها (لا انتظار أسعار الساس ٢٫٥ث)؛ ظاهرةٌ ⇒ الكامل حيّاً
    final wantFull = _showProfit;
    if (wantFull) setState(() => _loadingFull = true);
    final r = await PackageReportApi.fetch(
      from: range.from,
      to: range.to,
      userIds: ids,
      companyKey: focused?.key,
      countsOnly: !wantFull,
    );
    if (!mounted || gen != _gen) return;
    setState(() {
      _loading = false;
      _loadingFull = false;
      _denied = r.status == 403;
      if (r.data != null) {
        _data = r.data;
        _error = null;
      } else {
        // تحديثٌ صامتٌ فشل والأرقام معروضة: تبقى (لا وميض «تعذّر» فوق أرقامٍ صحيحةٍ قبل لحظة).
        _error =
            _data == null ? (r.error ?? 'pkgdist.fetch_failed'.tr()) : null;
      }
    });
  }

  /// التقرير الموحّد بفترة البطاقة نفسها (لهذا الفتح وحده) — فالرقمان واحد.
  void _openReport() {
    final preset = switch (_period) {
      'yesterday' => RpPreset.yesterday,
      'last_week' => RpPreset.lastWeek,
      'last_month' => RpPreset.lastMonth,
      _ => RpPreset.today,
    };
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PackageDistV2Screen(initialPreset: preset)),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    // ٤٠٣: صلاحيّةٌ سُحبت بعد آخر تحديث — مقفلةٌ بمكانها كبقيّة الأقسام، لا «تعذّر».
    if (_denied) {
      return LockedCard(
          title: 'pkgdist.card_title'.tr(), icon: LucideIcons.package300);
    }
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        widget.embedded ? _embeddedHeader() : _header(),
        const SizedBox(height: Sp.sm),
        _periodBar(),
        const SizedBox(height: Sp.sm),
        ..._body(),
      ],
    );
    if (widget.embedded) return content;
    final desk = DesktopScope.of(context);
    return Container(
      // الحاسبة: بحدّ بطاقاتها وظلّها كبقيّة الرئيسيّة؛ الهاتف كبطاقة الإيرادات.
      decoration: desk
          ? DeskCard.decoration(radius: R.lg)
          : BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: AppColors.border),
            ),
      padding: const EdgeInsets.all(Sp.md),
      child: content,
    );
  }

  /// داخل البطاقة المدموجة: التبويب يسمّي القسم، فيبقى سطر الفترة («تفعيلات اليوم») و«التقرير الكامل».
  Widget _embeddedHeader() {
    return Row(
      children: [
        Expanded(
          child: Text(
            'pkgdist.card_period_x'.tr(namedArgs: {'period': PackagesSummaryCard.rangeOf(_period).label}),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.label(color: AppColors.textMid)
                .copyWith(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ),
        _fullReportButton(),
      ],
    );
  }

  Widget _fullReportButton() {
    return TextButton.icon(
      onPressed: _openReport,
      style: TextButton.styleFrom(
        foregroundColor: AppColors.brand,
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm),
        visualDensity: VisualDensity.compact,
      ),
      icon: Icon(tlChevronFwd, size: 16),
      label: Text(
        'pkgdist.full_report'.tr(),
        style: AppType.label(color: AppColors.brand)
            .copyWith(fontSize: 12.5, fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _header() {
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: AppColors.brand.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(R.sm),
          ),
          child: Icon(LucideIcons.package300, size: 16, color: AppColors.brand),
        ),
        const SizedBox(width: Sp.sm),
        // `Expanded` لا نصّ عارٍ: يُقصّ العنوان ولا يُخرج «التقرير الكامل» عن الحافّة (كبطاقة الإيرادات).
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'pkgdist.card_title'.tr(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.label(color: AppColors.textHi)
                    .copyWith(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
              Text(
                'pkgdist.card_period_x'.tr(namedArgs: {'period': PackagesSummaryCard.rangeOf(_period).label}),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.micro(color: AppColors.textLow),
              ),
            ],
          ),
        ),
        _fullReportButton(),
      ],
    );
  }

  /// الاختصارات الأربعة بشكل فترات بطاقة الإيرادات («يومي · أسبوعي · شهري»): حبوبٌ في مسارٍ واحد بطرف البطاقة.
  Widget _periodBar() {
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: PillTabs<String>(
        options: [for (final p in PackagesSummaryCard.periods) (p, PackagesSummaryCard.rangeOf(p).label)],
        current: _period,
        onSelect: _pick,
      ),
    );
  }

  List<Widget> _body() {
    if (_needsFocus) {
      return [
        _note(LucideIcons.info300, 'pkgdist.pick_company'.tr(), AppColors.textLow)
      ];
    }
    if (_loading) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Sp.lg),
          child: Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                  strokeWidth: 2.2, color: AppColors.brand),
            ),
          ),
        ),
      ];
    }
    final d = _data;
    if (d == null) {
      return [
        InkWell(
          onTap: _load,
          borderRadius: BorderRadius.circular(R.sm),
          child: _note(
              LucideIcons.triangleAlert300,
              '${_error ?? 'pkgdist.fetch_failed'.tr()} — ${'pkgdist.retry'.tr()}',
              AppColors.error),
        ),
      ];
    }
    final t = d.totals;
    final (:top, :rest) = d.topRows(PackagesSummaryCard.top);
    final byActive = d.countsKnown;
    final max = top.fold<int>(0, (m, r) {
      final v = byActive ? (r.subscribersActive ?? 0) : r.activations;
      return v > m ? v : m;
    });
    return [
      Row(
        children: [
          Expanded(
            child: _Stat(
              icon: LucideIcons.users300,
              color: AppColors.brand,
              label: 'pkgdist.active'.tr(),
              value: t.subscribersActive == null
                  ? '—'
                  : formatIQD(t.subscribersActive!),
              hint: t.subscribersTotal == null
                  ? 'pkgdist.unavailable'.tr()
                  : 'pkgdist.of_total'
                      .tr(namedArgs: {'total': formatIQD(t.subscribersTotal!)}),
            ),
          ),
          Container(width: 1, height: 40, color: AppColors.border),
          Expanded(
            child: _Stat(
              icon: LucideIcons.zap300,
              color: AppColors.success,
              label: 'pkgdist.activations'.tr(),
              value: formatIQD(t.activations),
              hint: 'pkgdist.extensions_n'
                  .tr(namedArgs: {'n': formatIQD(t.extensions)}),
            ),
          ),
          if (!d.owner) ...[
            Container(width: 1, height: 40, color: AppColors.border),
            Expanded(
              child: _Stat(
                icon: LucideIcons.package300,
                color: AppColors.warning,
                label: 'pkgdist.packages'.tr(),
                value: formatIQD(t.packages),
                hint: 'pkgdist.packages_hint'.tr(),
              ),
            ),
          ],
        ],
      ),
      // الأرباح (مبالغ طويلة) بعرض السطر لا ثلثه — رقمٌ ماليٌّ مقصوصٌ يُقرأ خطأً. مخفيّةٌ افتراضيّاً: لا رقم بجانب التفعيلات
      // يُظنّ إيراداً — سطرٌ «إظهار» مكانها. بعده: المتحقّق (تفعيلات الفترة) فوق المقدَّر (المالك ٢٥ أكتوبر: «نضيف وي توزيع
      // الباقات الربح المستلم اعلى الربح المقدر… الايرادات يشوفها وحده»).
      if (d.owner) ...[
        const SizedBox(height: Sp.sm),
        _showProfit
            ? _ProfitsBlock(
                total: t.profitTotal,
                estimated: d.countsOnly ? null : t.profitEstimated,
                estimating: d.countsOnly && _loadingFull,
                period: PackagesSummaryCard.rangeOf(_period).label,
                onHide: () => _setShowProfit(false),
              )
            : _ProfitReveal(onShow: () => _setShowProfit(true)),
      ],
      const SizedBox(height: Sp.sm),
      if (top.isEmpty)
        _note(LucideIcons.package300, 'pkgdist.empty'.tr(), AppColors.textLow)
      else
        for (final r in top)
          _TopRow(
            name: r.name,
            meta: byActive
                ? 'pkgdist.row_counts'.tr(namedArgs: {
                    'active': formatIQD(r.subscribersActive ?? 0),
                    'acts': formatIQD(r.activations),
                  })
                : 'pkgdist.row_acts'
                    .tr(namedArgs: {'acts': formatIQD(r.activations)}),
            share: max > 0
                ? (byActive ? (r.subscribersActive ?? 0) : r.activations) / max
                : 0,
          ),
      if (rest > 0)
        Padding(
          padding: const EdgeInsets.only(top: Sp.xs),
          child: Text(
            rest == 1
                ? 'pkgdist.more_one'.tr()
                : 'pkgdist.more_n'.tr(namedArgs: {'n': '$rest'}),
            style: AppType.micro(color: AppColors.textLow),
          ),
        ),
      for (final p in d.unavailableParts)
        Padding(
          padding: const EdgeInsets.only(top: Sp.xs),
          child: Text(packagePartText(p),
              style: AppType.micro(color: AppColors.warning)),
        ),
      if (d.subscribersPartial)
        Padding(
          padding: const EdgeInsets.only(top: Sp.xs),
          child: Text('pkgdist.partial'.tr(),
              style: AppType.micro(color: AppColors.textLow)),
        ),
    ];
  }

  Widget _note(IconData icon, String text, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Sp.sm),
      child: Row(
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: AppType.label(color: color)
                  .copyWith(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
    required this.hint,
  });

  final IconData icon;
  final Color color;
  final String label;
  final String value;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(height: 4),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppType.micro(color: AppColors.textLow),
        ),
        // يتقلّص ولا يُقصّ (كملخّص التفعيلات): رقمٌ مبتورٌ يُقرأ خطأً.
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            maxLines: 1,
            style: AppType.title(color: AppColors.textHi).copyWith(
                fontSize: 17, fontWeight: FontWeight.w700, height: 1.15),
          ),
        ),
        Text(
          hint,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppType.micro(color: AppColors.textLow),
        ),
      ],
    );
  }
}

/// «الأرباح» مخفيّةً — بمكان [_ProfitsBlock]، بلا رقم؛ النقر يُظهرها.
class _ProfitReveal extends StatelessWidget {
  const _ProfitReveal({required this.onShow});

  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'pkgdist.profit_show_full'.tr(),
      excludeSemantics: true,
      child: Material(
        color: AppColors.warning.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(R.md),
        child: InkWell(
          onTap: onShow,
          borderRadius: BorderRadius.circular(R.md),
          child: Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
            child: Row(
              children: [
                Icon(LucideIcons.eye300, size: 16, color: AppColors.warning),
                const SizedBox(width: Sp.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('pkgdist.profits'.tr(),
                          style: AppType.micro(color: AppColors.textMid)),
                      Text('pkgdist.profit_hidden_hint'.tr(),
                          style: AppType.micro(color: AppColors.textLow)),
                    ],
                  ),
                ),
                Text('pkgdist.profit_show'.tr(),
                    style: AppType.labelBold(color: AppColors.brand)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// الأرباح ظاهرةً: المتحقّق من تفعيلات الفترة (البيع − كلفة الباقات) فوق المقدَّر شهريّاً من الفعّالين الآن، وزرّ «إخفاء».
class _ProfitsBlock extends StatelessWidget {
  const _ProfitsBlock({
    required this.total,
    required this.estimated,
    required this.period,
    required this.onHide,
    this.estimating = false,
  });

  final num? total;
  final num? estimated;

  /// المقدَّر يُحسب الآن (التقرير الكامل في الطريق) — مؤشّرٌ صغير مكان «—».
  final bool estimating;
  final String period;
  final VoidCallback onHide;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsetsDirectional.only(
          start: Sp.md, end: Sp.md, top: 2, bottom: Sp.xs),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(R.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ProfitLine(
            icon: LucideIcons.check300,
            label: 'pkgdist.profit_total'.tr(),
            hint: 'pkgdist.profit_total_hint'.tr(namedArgs: {'period': period}),
            value: total,
          ),
          Divider(height: 1, thickness: 1, color: AppColors.warningSoftBorder),
          _ProfitLine(
            icon: LucideIcons.sparkles300,
            label: 'pkgdist.profit_est'.tr(),
            hint: 'pkgdist.profit_est_hint'.tr(),
            value: estimated,
            loading: estimating,
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Tooltip(
              message: 'pkgdist.profit_hide'.tr(),
              child: InkResponse(
                onTap: onHide,
                radius: 18,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(LucideIcons.eyeOff300, size: 13, color: AppColors.textLow),
                      const SizedBox(width: 4),
                      Text('pkgdist.hide'.tr(),
                          style: AppType.micro(color: AppColors.textMid)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfitLine extends StatelessWidget {
  const _ProfitLine({
    required this.icon,
    required this.label,
    required this.hint,
    required this.value,
    this.loading = false,
  });

  final IconData icon;
  final String label;
  final String hint;
  final num? value;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final v = value;
    final color = v == null
        ? AppColors.textLow
        : (v < 0 ? AppColors.error : AppColors.success);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Sp.sm),
      child: Row(
        children: [
          Icon(icon, size: 16, color: AppColors.warning),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.micro(color: AppColors.textHi)
                        .copyWith(fontWeight: FontWeight.w700)),
                Text(hint, style: AppType.micro(color: AppColors.textLow)),
              ],
            ),
          ),
          if (loading && v == null)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: Sp.sm),
              child: SizedBox(
                key: const ValueKey('pkgdist-est-loading'),
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.warning),
              ),
            )
          else
          FittedBox(
            fit: BoxFit.scaleDown,
            child: moneyText(
              v == null
                  ? '—'
                  : '$kCurrencyCode ${v < 0 ? '-' : ''}${formatIQD(v)}',
              maxLines: 1,
              style: AppType.title(color: color)
                  .copyWith(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _TopRow extends StatelessWidget {
  const _TopRow({required this.name, required this.meta, required this.share});

  final String name;
  final String meta;
  final double share;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                // سطران (١ ديسمبر): اسم الباقة الطويل بشاشة ٣٢٠ بخطٍّ مكبَّر كان يُبتر («D-Active 75 مي…») — يلتفّ؛ وما يتّسع سطراً كما كان.
                child: Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.label(color: AppColors.textHi)
                      .copyWith(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: Sp.sm),
              Text(meta, style: AppType.micro(color: AppColors.textMid)),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(R.pill),
            child: LinearProgressIndicator(
              value: share.clamp(0, 1).toDouble(),
              minHeight: 5,
              backgroundColor: AppColors.border,
              color: AppColors.brand,
            ),
          ),
        ],
      ),
    );
  }
}
