import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

import '../core/widgets/design_sheet.dart';
import '../services/op_date.dart';
import '../theme/colors.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'package:rad_mysvcs/core/util/format.dart' show arDays;

enum OpDateKind { pay, debt, credit, sale }

/// «تاريخ العمليّة» (٥ ديسمبر ٢٠٢٦): شرائح «الآن · أمس · يومٌ آخر» بشكل «استلمته» نفسه ([PaidViaPicker])، وتحتها سطرٌ واحد بما
/// يحدث. مطفأ للصفحة ⇒ لا شيء. موظّفٌ بلا صلاحيّة ⇒ «الآن» مقفلة وسببها (مقفلٌ لا مخفيّ). اليوم والساعة بتوقيت بغداد.
class OpDatePicker extends StatefulWidget {
  const OpDatePicker({
    super.key,
    required this.cap,
    required this.value,
    required this.onChanged,
    required this.kind,
    this.enabled = true,
  });

  final OpDateCap cap;
  final OpDateChoice value;
  final ValueChanged<OpDateChoice> onChanged;
  final OpDateKind kind;
  final bool enabled;

  static String afterText(OpDateKind k) => switch (k) {
        OpDateKind.pay => tl('وتُحسب بتقارير ذلك اليوم، ورسالة التأكيد للمشترك تذكر التاريخ.'),
        OpDateKind.debt => tl('ويُحسب الدين وعمره من ذلك اليوم.'),
        OpDateKind.credit => tl('وتُحسب بتقارير ذلك اليوم.'),
        OpDateKind.sale => tl('ويُحسب البيع ونقده بتقارير ذلك اليوم.'),
      };

  @override
  State<OpDatePicker> createState() => _OpDatePickerState();
}

class _OpDatePickerState extends State<OpDatePicker> {
  Future<void> _pickMoment() async {
    if (!widget.enabled) return;
    final now = DateTime.now();
    final wallNow = OpDate.baghdadWall(now);
    final first = OpDate.baghdadWall(OpDate.earliest(widget.cap.maxDays, now: now));
    final cur = OpDate.baghdadWall(widget.value.picked ?? now.toUtc().subtract(const Duration(days: 1)));
    final firstDay = DateTime(first.year, first.month, first.day);
    final lastDay = DateTime(wallNow.year, wallNow.month, wallNow.day);
    var initial = DateTime(cur.year, cur.month, cur.day);
    if (initial.isBefore(firstDay)) initial = firstDay;
    if (initial.isAfter(lastDay)) initial = lastDay;
    // «فترة الرصيد المغلقة»: يومٌ مقفلٌ كلّه لا يُختار (اليوم نفسه لا يُقفل كلّه — الإغلاق مضى وما بعده مفتوح)
    final closed = widget.cap.closed;
    bool selectable(DateTime d) => !OpDate.dayFullyClosed(closed, d);
    while (!selectable(initial) && initial.isBefore(lastDay)) {
      initial = initial.add(const Duration(days: 1));
    }
    final d = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: firstDay,
      lastDate: lastDay,
      selectableDayPredicate: selectable(initial) ? selectable : null,
      helpText: tl('يوم العمليّة'),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: cur.hour, minute: cur.minute),
      helpText: tl('ساعة العمليّة (بتوقيت بغداد)'),
    );
    if (!mounted) return;
    final tt = t ?? TimeOfDay(hour: cur.hour, minute: cur.minute);
    widget.onChanged(OpDateChoice.pick(OpDate.fromBaghdadWall(d.year, d.month, d.day, tt.hour, tt.minute)));
  }

  void _choose(OpDateMode m) {
    if (!widget.enabled) return;
    switch (m) {
      case OpDateMode.now:
        widget.onChanged(OpDateChoice.now);
      case OpDateMode.yesterday:
        widget.onChanged(OpDateChoice.yesterday);
      case OpDateMode.pick:
        if (widget.value.mode != OpDateMode.pick) {
          // يبدأ من «أمس بهذه الساعة» — ضمن الحدّ دائماً — ثمّ يفتح اليوم والساعة
          widget.onChanged(OpDateChoice.pick(DateTime.now().toUtc().subtract(const Duration(days: 1))));
        }
        _pickMoment();
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final cap = widget.cap;
    if (!cap.enabled) return const SizedBox.shrink();
    final title = Text(tl('تاريخ العمليّة'), style: AppType.label(color: AppColors.textMid).copyWith(fontSize: 12.5));
    if (!cap.can) {
      return Column(
        key: const ValueKey('op-date-picker-locked'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          title,
          const SizedBox(height: Sp.x6),
          Wrap(children: [
            SheetQuickChip(
              key: const ValueKey('op-date-locked'),
              label: tl('الآن'),
              icon: LucideIcons.lock300,
              selected: false,
              enabled: false,
              onTap: () {},
            ),
          ]),
          const SizedBox(height: Sp.x6),
          Text(
            tl('تسجيلها بتاريخٍ سابق يحتاج صلاحيةً من مديرك.'),
            style: AppType.muted(color: AppColors.textLow).copyWith(fontSize: 12.5),
          ),
        ],
      );
    }
    final now = DateTime.now();
    final v = widget.value;
    final at = v.atOf(now);
    final problem = OpDate.problemOf(v, cap.maxDays, now: now, closed: cap.closed);
    // «فترة الرصيد المغلقة» (المالك ٥ ديسمبر — «سوي ١»): يُقال قبل التأكيد، ومعه ما يفعله
    final hit = problem == OpDateProblem.closed && at != null ? OpDate.closedAt(cap.closed, at) : null;
    final lastClosed = cap.closed.isEmpty ? null : cap.closed.reduce((a, b) => b.to.isAfter(a.to) ? b : a);
    final oldDebt = widget.kind == OpDateKind.debt && problem == null && at != null && now.toUtc().difference(at) >= const Duration(days: 2);
    Widget chip(OpDateMode m, String label, IconData icon) => SheetQuickChip(
          key: ValueKey('op-date-${m.name}'),
          label: label,
          icon: icon,
          selected: v.mode == m,
          enabled: widget.enabled,
          onTap: () => _choose(m),
        );
    final String note;
    final Color noteColor;
    if (problem == OpDateProblem.future) {
      note = tl('لا يُسجَّل تاريخٌ في المستقبل.');
      noteColor = AppColors.dangerOnSoft;
    } else if (problem == OpDateProblem.tooOld) {
      note = tl('أقدم تاريخٍ مسموح {0} للخلف.', [arDays(cap.maxDays)]);
      noteColor = AppColors.dangerOnSoft;
    } else if (problem == OpDateProblem.closed && hit != null) {
      note = widget.kind == OpDateKind.pay
          ? tl('فترة الرصيد مغلقة حتى {0} — سجّلها بتاريخٍ بعدها (تسديد دينها يُحسب ربحاً بعد الإغلاق) أو افتح الفترة من «تقارير الأرصدة».',
              [OpDate.momentLabel(hit.to)])
          : tl('فترة الرصيد مغلقة حتى {0} — سجّلها بتاريخٍ بعدها أو افتح الفترة من «تقارير الأرصدة».', [OpDate.momentLabel(hit.to)]);
      noteColor = AppColors.dangerOnSoft;
    } else if (at == null) {
      note = tl('تُسجَّل الآن.');
      noteColor = AppColors.textLow;
    } else {
      note = '${tl('تُسجَّل بتاريخ {0}', [OpDate.label(at)])} — ${OpDatePicker.afterText(widget.kind)}';
      noteColor = AppColors.brandOnSoft;
    }
    return Column(
      key: const ValueKey('op-date-picker'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        title,
        const SizedBox(height: Sp.x6),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            chip(OpDateMode.now, tl('الآن'), LucideIcons.clock300),
            chip(OpDateMode.yesterday, tl('أمس'), LucideIcons.history300),
            chip(OpDateMode.pick, tl('يومٌ آخر'), LucideIcons.calendarDays300),
          ],
        ),
        if (v.mode == OpDateMode.pick && at != null) ...[
          const SizedBox(height: Sp.sm),
          SheetBox(
            icon: LucideIcons.calendarClock300,
            child: InkWell(
              key: const ValueKey('op-date-moment'),
              onTap: widget.enabled ? _pickMoment : null,
              child: Row(
                children: [
                  Expanded(
                    // سطران لا «…» (١٠ ديسمبر — «الخميس 2026/12/10، 4:37 م…» على ٣٢٠ ×١٫٢)، بحدٍّ لا يسحقه «تغيير» (حارس السحق)
                    child: Text(
                      OpDate.label(at),
                      style: AppType.input(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(tl('تغيير'), style: AppType.label(color: AppColors.brandOnSoft).copyWith(fontSize: 12.5)),
                ],
              ),
            ),
          ),
        ],
        if (v.mode == OpDateMode.pick && lastClosed != null && problem != OpDateProblem.closed) ...[
          const SizedBox(height: Sp.x6),
          Text(
            tl('فترة رصيدٍ مغلقة حتى {0} — ما قبلها لا يُسجَّل فيه.', [OpDate.momentLabel(lastClosed.to)]),
            key: const ValueKey('op-date-closed-hint'),
            style: AppType.muted(color: AppColors.textLow).copyWith(fontSize: 12.5),
          ),
        ],
        const SizedBox(height: Sp.x6),
        Text(
          note,
          key: const ValueKey('op-date-note'),
          style: AppType.muted(color: noteColor).copyWith(fontSize: 12.5),
        ),
        if (oldDebt) ...[
          const SizedBox(height: Sp.x6),
          Row(
            key: const ValueKey('op-date-debt-warn'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(LucideIcons.triangleAlert300, size: 13, color: AppColors.warningOnSoft),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  tl('دينٌ بتاريخٍ قديم قد يشمله «إيقاف المدينين» أو تذكير الدين من أوّل دورة، حسب عمره.'),
                  style: AppType.muted(color: AppColors.warningOnSoft).copyWith(fontSize: 12.5),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
