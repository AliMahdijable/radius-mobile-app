import 'package:flutter/material.dart';

import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';

/// قطعٌ تشترك فيها شاشتا «تشابك التردّدات» و«فحص الجوّ».

/// أعرض ما يمتدّ إليه عمود الشاشة (الحاسبة واللوحيّ: عمودٌ مقروء في الوسط).
const kSpectrumMaxWidth = 760.0;

/// شرحٌ في وسط الشاشة حين لا شيء يُعرض.
class SpectrumEmpty extends StatelessWidget {
  const SpectrumEmpty({super.key, required this.icon, required this.title, required this.detail, this.action});
  final IconData icon;
  final String title, detail;

  /// زرٌّ تحت الشرح («أعد المحاولة»).
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(Sp.xxl),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 36, color: AppColors.textLow),
            const SizedBox(height: Sp.md),
            Text(title, textAlign: TextAlign.center, style: AppType.cardTitle()),
            const SizedBox(height: Sp.x6),
            Text(detail, textAlign: TextAlign.center, style: AppType.body(color: AppColors.textMid)),
            if (action != null) ...[const SizedBox(height: Sp.lg), action!],
          ]),
        ),
      );
}

/// بطاقة قسمٍ بعنوانها (وما بطرفه) — عنوانها يُنقر حين تُطوى.
class SpectrumCard extends StatelessWidget {
  const SpectrumCard({super.key, required this.title, this.child, this.trailing, this.onTitleTap});
  final String title;
  final Widget? child;
  final Widget? trailing;
  final VoidCallback? onTitleTap;

  @override
  Widget build(BuildContext context) {
    final head = Row(children: [
      Expanded(child: Text(title, style: AppType.labelBold(color: AppColors.textMid))),
      if (trailing != null) ...[const SizedBox(width: Sp.sm), trailing!],
    ]);
    return Container(
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      padding: const EdgeInsets.all(Sp.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (onTitleTap == null)
          head
        else
          InkWell(onTap: onTitleTap, borderRadius: BorderRadius.circular(R.sm), child: Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: head)),
        if (child != null) ...[const SizedBox(height: Sp.md), child!],
      ]),
    );
  }
}

/// صفوفٌ يفصلها خطّ.
class SpectrumRows extends StatelessWidget {
  const SpectrumRows(this.rows, {super.key});
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) Divider(height: Sp.md * 2 - 1, thickness: 1, color: AppColors.divider),
          rows[i],
        ],
      ]);
}
