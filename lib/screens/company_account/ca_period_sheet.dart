import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/i18n/tl.dart';
import '../../core/widgets/app_date_picker.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../reports/v2/report_period.dart';

/// «حسابي مع الشركة» — فترة الملفّ (١٥ ديسمبر — المالك: «هذا رفع الحد مايحتاج حركات قديمه هو بس يتصفح بيهم ومن يصدر نخلي يصدر ع
/// فتره يريدها مو يجلبهن كلهن»). الفترات الجاهزة كالتقارير ومعها «مخصّص…» (تقويم التطبيق نفسه)، ثمّ زرّ التصدير ⇒ [RpRange]،
/// أو null حين تُغلق الورقة. لا «كلّ الفترات»: الملفّ لفترةٍ بعينها، والتصفّح في الصفحة نفسها.
class CaPeriodSheet extends StatefulWidget {
  const CaPeriodSheet({super.key, required this.initial, required this.now, required this.subtitle, required this.action});

  final RpRange initial;
  final DateTime now;

  /// «حركات شحن رصيدك · PDF».
  final String subtitle;

  /// نصّ زرّ التصدير («تصدير PDF» · «تصدير Excel» · «مشاركة بواتساب»).
  final String action;

  static const presets = [RpPreset.thisMonth, RpPreset.lastMonth, RpPreset.last30, RpPreset.last90, RpPreset.thisYear];

  @override
  State<CaPeriodSheet> createState() => _CaPeriodSheetState();
}

class _CaPeriodSheetState extends State<CaPeriodSheet> {
  late RpRange _r = widget.initial;

  Future<void> _custom() async {
    final end = _r.to.isAfter(widget.now) ? widget.now : _r.to;
    final r = await showAppDateRangePicker(
      context: context,
      firstDate: DateTime(widget.now.year - 3),
      lastDate: widget.now,
      initialDateRange: DateTimeRange(start: _r.from.isAfter(end) ? end : _r.from, end: end),
    );
    if (r == null || !mounted) return;
    setState(() => _r = RpRange.of(RpPreset.custom, now: widget.now, from: r.start, to: r.end));
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.calendarRange300,
        title: tl('فترة الملفّ'),
        subtitle: widget.subtitle,
        onClose: () => Navigator.of(context).maybePop(),
      ),
      body: SheetSection(
        label: tl('الفترة'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: Sp.sm,
              runSpacing: Sp.sm,
              children: [
                for (final p in CaPeriodSheet.presets)
                  SheetQuickChip(
                    key: ValueKey('ca-period-${p.name}'),
                    label: RpRange.of(p, now: widget.now).name,
                    selected: _r.preset == p,
                    onTap: () => setState(() => _r = RpRange.of(p, now: widget.now)),
                  ),
                SheetQuickChip(
                  key: const ValueKey('ca-period-custom'),
                  label: _r.preset == RpPreset.custom ? _r.rangeText : tl('مخصّص…'),
                  selected: _r.preset == RpPreset.custom,
                  onTap: _custom,
                ),
              ],
            ),
            const SizedBox(height: Sp.md),
            // التاريخان بأرقامٍ تحت الاختيار (كسطر الفترة بالتقارير: الأوّل يميناً)
            Text(
              _r.rangeText,
              key: const ValueKey('ca-period-range'),
              style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5),
            ),
          ],
        ),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('ca-period-go'),
        label: widget.action,
        icon: LucideIcons.download300,
        onPressed: () => Navigator.of(context).pop(_r),
      ),
    );
  }
}

/// تفتح الورقة ⇒ الفترة المختارة أو null.
Future<RpRange?> showCaPeriodSheet(BuildContext context, {required RpRange initial, required String subtitle, required String action, DateTime? now}) {
  return showModalBottomSheet<RpRange>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => CaPeriodSheet(initial: initial, now: now ?? DateTime.now(), subtitle: subtitle, action: action),
  );
}
