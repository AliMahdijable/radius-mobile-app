import 'dart:ui' as ui;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../services/dashboard_load_order.dart';
import '../../../services/merged_mode.dart';
import '../../../api/merged_dashboard_api.dart';
import '../../../api/archive_info.dart';
import '../../../api/dashboard_api.dart';
import '../../../core/util/format.dart';
import '../../../services/app_resumed_signal.dart';
import '../../../services/dashboard_refresh_signal.dart';
import '../../../services/subscriber_events.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../desktop/desk_widgets.dart';
import '../../../core/platform/desktop_layout.dart';
import 'pill_tabs.dart';
import '../../../services/merged_text.dart';
import '../../../core/widgets/width_switch.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Revenue hero card. Pulls live totals from /api/reports/finance for
/// the selected period (day/week/month). No mock fallbacks — while a
/// period is loading we show a spinner and dashes; on error we show an
/// inline error label. Sparkline is omitted until the timeseries field
/// is wired (it was previously rendering mock points, which the user
/// noticed and asked us to drop).
class HeroRevenueCard extends StatefulWidget {
  const HeroRevenueCard({super.key, this.embedded = false, this.initialPeriod = RevenuePeriod.day});

  /// داخل بطاقة الهاتف المدموجة ([MoneyTabsCard]): المحتوى وحده بلا إطاره — الإطار والحشوة للبطاقة الحاوية.
  final bool embedded;

  /// «تصميم الرئيسيّة» (١٧ ديسمبر): الفترة التي تُفتح عليها البطاقة — اليوم افتراضاً كما كانت.
  final RevenuePeriod initialPeriod;

  @override
  State<HeroRevenueCard> createState() => _HeroRevenueCardState();
}

class _HeroRevenueCardState extends State<HeroRevenueCard> {
  late RevenuePeriod _period = widget.initialPeriod;

  // null = not loaded yet; -1 = fetch failed; else = live total.
  // Using a sentinel keeps the cache shape simple without a parallel set.
  final Map<RevenuePeriod, int?> _amounts = {
    RevenuePeriod.day: null,
    RevenuePeriod.week: null,
    RevenuePeriod.month: null,
  };

  final Set<RevenuePeriod> _failed = {};
  RevenuePeriod? _loading;

  @override
  void initState() {
    super.initState();
    _refresh(_period, afterSubs: true);
    // Listen for subscriber mutations app-wide so revenue updates
    // immediately after any activate / extend / pay-debt / etc.
    // op succeeds. Without this the parent DashboardScreen
    // refreshed its other cards on the event but the revenue card
    // — owning its own state — kept the stale total visible until
    // the user pulled to refresh or switched periods (user report
    // 2026-06-09: "ما يتحدث بشكل حي مع الحركات").
    SubscriberEvents.dataChanged.addListener(_onDataChanged);
    // إعادة جلب على resume من الخلفيّة — الكارت يملك state خاص
    // ولا يعتمد على _refreshLive في DashboardScreen، فبدون هذا
    // الـlistener الإيرادات تبقى قديمة بعد رجوع التطبيق.
    AppResumedSignal.tick.addListener(_onDataChanged);
    // ⚠️ **سحب التحديث ودخول التبويب** — وهما ما كان ينقص.
    //
    // `onRefresh` في اللوحة ينادي دوالّها هي، ولا سبيل له إلى حالة
    // هذه الودجة. فكان المدير يسحب، فتتحدّث بقيّة الكارتات ويبقى هذا
    // على «تعذّر الجلب — اسحب للتحديث» مهما سحب. بلاغٌ حقيقيّ
    // (٢٠٢٦-٠٩-١٤): «من يرجع النت يكول اسحب للتحديث، اسحب ومايحدث».
    DashboardRefreshSignal.tick.addListener(_onDataChanged);
    // دخول «كل الشركات» أو الخروج منه: الأرقام من جديد (لا يبقى رقم الوضع السابق)
    MergedMode.active.addListener(_onMergedChanged);
    // شركةٌ مختارة في الشريط: رقمها وحده من المجموع المحفوظ — بلا طلب
    MergedMode.focus.addListener(_onFocusChanged);
  }

  void _onMergedChanged() {
    if (!mounted) return;
    setState(() {
      _amounts.clear();
      _archives.clear();
      _failed.clear();
      _mergedExcluded.clear();
      _mergedSums.clear();
    });
    _refresh(_period, afterSubs: true);
  }

  void _onFocusChanged() {
    if (!mounted || !MergedMode.active.value) return;
    setState(() {
      for (final e in _mergedSums.entries) {
        _showMerged(e.key, e.value);
      }
    });
  }

  /// «كل الشركات»: مجموع المدّة أو الشركة المختارة منه.
  final Map<RevenuePeriod, MergedSum<RevenueResult>> _mergedSums = {};

  void _showMerged(RevenuePeriod p, MergedSum<RevenueResult> sum) {
    final f = MergedMode.focused;
    final m = f == null ? sum : sum.only(f);
    _mergedExcluded[p] = m.excluded;
    final r = m.value;
    // «كل الشركات»: المجموع بلا سطر الآجل (لا يُجمع لكلّ شركة بعد).
    _deferreds[p] = null;
    if (r != null) {
      _amounts[p] = r.amount;
      _archives[p] = r.archive;
      _failed.remove(p);
    } else {
      _amounts[p] = null;
      _failed.add(p);
    }
  }

  void _onDataChanged() {
    if (!mounted) return;
    // Drop cached values for all 3 periods so the strip doesn't
    // briefly flash stale 'يومي/أسبوعي/شهري' totals when the user
    // switches tabs right after an op. Only re-fetch the active
    // period now — the others will re-fetch lazily when tapped.
    setState(() {
      _amounts[RevenuePeriod.day] = null;
      _amounts[RevenuePeriod.week] = null;
      _amounts[RevenuePeriod.month] = null;
      _deferreds.clear();
      _failed.clear();
      _mergedSums.clear();
    });
    _refresh(_period, afterSubs: true);
  }

  @override
  void dispose() {
    SubscriberEvents.dataChanged.removeListener(_onDataChanged);
    AppResumedSignal.tick.removeListener(_onDataChanged);
    DashboardRefreshSignal.tick.removeListener(_onDataChanged);
    MergedMode.active.removeListener(_onMergedChanged);
    MergedMode.focus.removeListener(_onFocusChanged);
    super.dispose();
  }

  /// [afterSubs]: جلبٌ تلقائيّ (فتح الرئيسيّة، عمليّة، رجوعٌ للتطبيق) ينتظر المشتركين أوّلاً ([DashboardLoadOrder] — المالك
  /// ١٤ نوفمبر: «الاولية لتحميل المشتركين ثم بقيه الامور»)؛ نقرة المدير على مدّةٍ تجلب فوراً.
  Future<void> _refresh(RevenuePeriod p, {bool afterSubs = false}) async {
    setState(() {
      _loading = p;
      _failed.remove(p);
    });
    if (afterSubs) {
      await DashboardLoadOrder.afterSubscribers();
      if (!mounted) return;
    }
    // Safety net: timeout 20 ثانية + catchError — نضمن أن الـUI ما
    // يعلق على spinner للأبد لو الشبكة هنغت أو الـauth refresh دخل
    // بلوب. المدير رفع screenshot 2026-07-22 يوضّح spinner ثابت في
    // كارت البطل بسبب /api/reports/finance بطيء.
    RevenueResult? r;
    final merged = MergedMode.active.value;
    MergedSum<RevenueResult>? sum;
    try {
      if (merged) {
        // «كل الشركات»: مجموع الشركات بالدينار، ومن لم يدخله يُسمّى تحت الرقم
        sum = await MergedDashboardApi.revenue(p).timeout(const Duration(seconds: 30));
      } else {
        r = await DashboardApi.fetchRevenue(p)
            .timeout(const Duration(seconds: 20));
      }
    } catch (_) {
      r = null;
    }
    if (!mounted) return;
    // الوضع تبدّل والطلب في الطريق: لا يُرسم رقم وضعٍ تحت عنوان الآخر
    if (merged != MergedMode.active.value) return;
    if (merged) {
      setState(() {
        _loading = null;
        if (sum == null) {
          _mergedSums.remove(p);
          _mergedExcluded[p] = const [];
          _amounts[p] = null;
          _failed.add(p);
        } else {
          _mergedSums[p] = sum;
          _showMerged(p, sum);
        }
      });
      return;
    }
    setState(() {
      _mergedExcluded[p] = const [];
      if (r != null) {
        _amounts[p] = r.amount;
        _archives[p] = r.archive;
        _deferreds[p] = r.deferred;
      } else {
        _failed.add(p);
      }
      _loading = null;
    });
  }

  /// وصف الأرشيف لكلّ مدّة — لا يُخزَّن، يُعاد قراءته مع كلّ جلبة.
  final Map<RevenuePeriod, ArchiveInfo?> _archives = {};

  /// ما بيع آجلاً في كلّ مدّة ([RevenueResult.deferred]) — سطرٌ تحت الرقم حين يزيد على صفر.
  final Map<RevenuePeriod, int?> _deferreds = {};

  /// «كل الشركات»: شركاتٌ خارج المجموع لكلّ مدّة («الاسم: السبب»).
  final Map<RevenuePeriod, List<String>> _mergedExcluded = {};

  ArchiveInfo? get _archive => _archives[_period];

  bool get _periodFailed => _failed.contains(_period);
  bool get _periodLoading => _loading == _period && _amounts[_period] == null;
  int? get _amount => _amounts[_period];

  TextStyle get _titleStyle =>
      AppType.label(color: AppColors.textMid).copyWith(fontSize: 12.5, fontWeight: FontWeight.w600);

  /// يتّسع العنوان بسطرين — وكلّ كلمةٍ منه بسطرها لا مكسورة — بجانب تبويبات المدّة بعرضها الطبيعيّ (حشوة ٢ + لكلّ تبويبٍ
  /// ١٠ + ١٠ حول تسميته بالوزن الأعرض)؟ القياس كما يرسمه Text (فوق نمط النصّ المحيط، بتكبير خطّ الهاتف).
  bool _titleFitsBesideTabs(_FitInputs fit, double width) {
    final (base, scaler, dir) = (fit.base, fit.scaler, fit.dir);
    double w(String t, TextStyle st) {
      final tp = TextPainter(text: TextSpan(text: t, style: base.merge(st)), textDirection: dir, textScaler: scaler, maxLines: 1)
        ..layout();
      final out = tp.width;
      tp.dispose();
      return out;
    }

    final tabStyle = AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11, fontWeight: FontWeight.w700);
    var tabs = 4.0;
    for (final l in ['dashboard.period_daily'.tr(), 'dashboard.period_weekly'.tr(), 'dashboard.period_monthly'.tr()]) {
      tabs += 20 + w(l, tabStyle);
    }
    final avail = width - 6 - Sp.sm - tabs - 1;
    final title = '${'dashboard.revenue'.tr()} • $_periodLabel';
    if (avail <= 0 || title.split(' ').any((word) => w(word, _titleStyle) > avail)) return false;
    final tp = TextPainter(
      text: TextSpan(text: title, style: base.merge(_titleStyle)),
      textDirection: dir,
      textScaler: scaler,
      maxLines: 2,
    )..layout(maxWidth: avail);
    final fits = !tp.didExceedMaxLines;
    tp.dispose();
    return fits;
  }

  String get _periodLabel => switch (_period) {
        RevenuePeriod.day => 'reports.today'.tr(),
        RevenuePeriod.week => 'reports.this_week'.tr(),
        RevenuePeriod.month => 'reports.this_month'.tr(),
      };

  void _select(RevenuePeriod p) {
    if (p == _period) return;
    HapticFeedback.selectionClick();
    setState(() => _period = p);
    if (_amounts[p] == null && !_failed.contains(p)) _refresh(p);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final content = _content();
    if (widget.embedded) return content;
    return Container(
      // الحاسبة: بحدّ بطاقاتها وظلّها كبقيّة الرئيسيّة؛ الهاتف كما كان.
      decoration: DesktopScope.of(context)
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

  Widget _content() {
    final fit = (base: DefaultTextStyle.of(context).style, scaler: MediaQuery.textScalerOf(context), dir: Directionality.of(context));
    return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ١ ديسمبر (V4): بالخطوط العريضة (Noto Kufi) وشاشة ٣٢٠ بخطٍّ ×١٫٢ لا يتّسع العنوان بسطرين بجانب تبويبات المدّة
          // («الإيرادات • ال…») ⇒ تنزل التبويبات تحته. القرار بالقياس؛ وحيث يتّسع فالصفّ كما كان حرفاً. WidthSwitch لا LayoutBuilder:
          // البطاقة داخل IntrinsicHeight بلوحة الحاسبة.
          WidthSwitch(
            fits: (w) => _titleFitsBesideTabs(fit, w),
            wide: Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: AppColors.brand,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: Sp.sm),
                  // ⚠️ `Expanded` لا `Flexible` ولا نصّ عارٍ.
                  //
                  // ابنُ `Row` بلا flex يحصل على قيدٍ غير محدود فلا يُقصّ
                  // أبداً، فيدفع `Spacer` إلى الصفر ويُخرج تبويبات المدّة
                  // (يومي/أسبوعي/شهري) خارج حافّة الكارت. و`Flexible`
                  // فضفاضة: تأخذ عرضها الطبيعيّ ويصير الباقي فراغاً
                  // خلفيّاً، فتنزلق التبويبات عن الطرف. `Expanded` تملأ
                  // فتلتصق التبويبات بالحافّة كما هي مصمَّمة.
                  Expanded(
                    // سطران لا «…» حين تضيق (٣٢٠ بخطٍّ ×١٫٢: «الإيرادات • ال…»)؛ وحيث يتّسع سطرٌ فكما كان.
                    child: Text(
                      '${'dashboard.revenue'.tr()} • $_periodLabel',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.label(color: AppColors.textMid)
                          .copyWith(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                  PillTabs<RevenuePeriod>(
                    options: [
                      (RevenuePeriod.day, 'dashboard.period_daily'.tr()),
                      (RevenuePeriod.week, 'dashboard.period_weekly'.tr()),
                      (RevenuePeriod.month, 'dashboard.period_monthly'.tr()),
                    ],
                    current: _period,
                    onSelect: _select,
                  ),
                ],
              ),
            narrow: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(color: AppColors.brand, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: Sp.sm),
                    Expanded(
                      child: Text(
                        '${'dashboard.revenue'.tr()} • $_periodLabel',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: _titleStyle,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Sp.sm),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: PillTabs<RevenuePeriod>(
                    options: [
                      (RevenuePeriod.day, 'dashboard.period_daily'.tr()),
                      (RevenuePeriod.week, 'dashboard.period_weekly'.tr()),
                      (RevenuePeriod.month, 'dashboard.period_monthly'.tr()),
                    ],
                    current: _period,
                    onSelect: _select,
                  ),
                ),
              ],
            ),
          ),
          // ⚠️ **سطرٌ ثانٍ لا إلحاقٌ بالعنوان.**
          //
          // الـ`Expanded` أعلاه يأخذ نحو ١١٠ نقطةٍ على شاشة ٣٢٠ (بعد
          // تبويبات المدّة)، والعنوان وحده يملؤها تقريباً. فإلحاق
          // « · بعد التسوية #N» به يُقَصّ صامتاً بالـellipsis ولا
          // يُقرأ. والرقم هنا ناقصٌ فعلاً، فحقُّ المدير أن يعرف لماذا.
          if (_archive?.hidden == true && _archive?.lastNumber != null) ...[
            const SizedBox(height: Sp.xs),
            Text(
              'archive.after_settlement'.tr(args: ['${_archive!.lastNumber}']),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.micro(color: AppColors.textLow),
            ),
          ],
          const SizedBox(height: Sp.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (_periodLoading)
                SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: AppColors.brand,
                  ),
                )
              else if (_periodFailed)
                Row(
                  children: [
                    Icon(LucideIcons.triangleAlert300,
                        color: AppColors.error, size: 16),
                    const SizedBox(width: 6),
                    Text(
                      'dashboard.fetch_failed_swipe'.tr(),
                      style: AppType.label(color: AppColors.error).copyWith(
                          fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ],
                )
              else if (_amount != null) ...[
                Text(
                  formatIQD(_amount!),
                  style: AppType.title(color: AppColors.textHi).copyWith(
                    fontSize: Look.num(22),
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                    height: 1.05,
                  ),
                ),
                const SizedBox(width: 6),
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text(
                    kCurrencyCode, // «وحدهن IQD» (١ ديسمبر) — كبلاطتي الرصيد والمدينين
                    style: AppType.subtitle(color: AppColors.textLow)
                        .copyWith(fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ],
          ),
          // تفعيلاتٌ على الدين في المدّة: ليست إيراداً بعد (تدخله يوم تُسدَّد) — تُقال كي لا يُقرأ «0» «لا حركة».
          if (!_periodLoading && !_periodFailed && _amount != null && (_deferreds[_period] ?? 0) > 0) ...[
            const SizedBox(height: Sp.xs),
            Text(
              'dashboard.revenue_deferred'.tr(args: [formatIQD(_deferreds[_period]!)]),
              style: AppType.micro(color: AppTone.warning.fill).copyWith(height: 1.45),
            ),
          ],
          // «كل الشركات»: من لم يدخل المجموع ولماذا — لا رقمٌ يبدو كاملاً وهو ناقص
          if ((_mergedExcluded[_period] ?? const <String>[]).isNotEmpty) ...[
            const SizedBox(height: Sp.xs),
            Text(
              'merged.not_in_sum'.trm(args: [_mergedExcluded[_period]!.join(tl('، '))]),
              style: AppType.micro(color: AppColors.textLow).copyWith(height: 1.45),
            ),
          ],
        ],
    );
  }

}

/// أعمدة الإيراد اليوميّ — رسم يدويّ لا مكتبة.
///
// Sparkline (fl_chart LineChart) dropped along with mock data — re-add
// once /api/reports/finance's `data.timeseries` is wired into RevenueResult.

/// مدخلات قياس النصّ كما يُرسم (نمط النصّ المحيط، سلّم خطّ الهاتف، الاتّجاه) — تُحسب بالبناء لأنّ القياس يجري أثناء التخطيط.
typedef _FitInputs = ({TextStyle base, TextScaler scaler, ui.TextDirection dir});
