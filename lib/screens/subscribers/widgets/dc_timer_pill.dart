import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/debt_cutoff_manual_api.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// شارة المؤقّت «⏱ يُوقَف 12/15» (المالك ١٠ ديسمبر: «فد شي يبين انه هذا اليوزر عليه جدول تايمر مؤقت راح يطفى للدين»): بشريط الدين في
/// كرت القائمة ([dense]) وبكرت الدين في صفحة المشترك (التاريخ والساعة كاملين). بمقاسات [DebtAgePill] نفسها لتجاورها بسطرها.
class DcmTimerPill extends StatelessWidget {
  const DcmTimerPill({super.key, required this.item, this.dense = false, this.onTap});
  final DcManual item;
  final bool dense;
  final VoidCallback? onTap;

  static TextStyle _textStyle(Color fg, bool dense) =>
      AppType.pillBold(color: fg).copyWith(fontSize: dense ? 10.5 : 11.5, height: dense ? 1.1 : null);

  /// «تذكير فقط» (١٤ ديسمبر — «موعد التسديد»): «تذكير 12/20» بالقائمة، و«تذكير فقط · 2026/12/20» بصفحة المشترك — موعد التذكير التالي.
  static String textOf(DcManual item, {bool dense = false}) => item.remind
      ? (dense ? tl('تذكير {0}', [dcmShort(item.runAtMs)]) : tl('تذكير فقط · {0}', [dcmDate(item.runAtMs)]))
      : (dense ? tl('يُوقَف {0}', [dcmShort(item.runAtMs)]) : tl('يُوقَف {0}', [dcmWhen(item.runAtMs)]));

  /// عرضها كما تُرسم — للقياس قبل البناء (شريط الدين يقرّر بها «بجانب المبلغ أم تحته»).
  static double widthOf(BuildContext context, DcManual item, {bool dense = false}) {
    final tp = TextPainter(
      text: TextSpan(text: textOf(item, dense: dense), style: DefaultTextStyle.of(context).style.merge(_textStyle(AppColors.textBody, dense))),
      textDirection: TextDirection.rtl,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final w = tp.width;
    tp.dispose();
    return (dense ? 14 : 16) + 2 + (dense ? 11 : 12.5) + (dense ? 3 : 4) + w;
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    // «تذكير فقط» بلونٍ هادئ أخضر (لا إيقاف)، و«يُوقَف» كما كان
    final remind = item.remind;
    final fg = remind ? AppColors.success : AppColors.warningOnSoft;
    final pill = Semantics(
      label: dcmTimerLine(item),
      button: onTap != null,
      excludeSemantics: true,
      child: Container(
        key: ValueKey('dcm-pill-${item.id}'),
        height: dense ? 18 : 24,
        padding: EdgeInsets.symmetric(horizontal: dense ? 7 : 8),
        decoration: BoxDecoration(
          color: remind ? AppColors.successSoftBg : AppColors.warningSoftBg,
          borderRadius: BorderRadius.circular(R.pill),
          border: Border.all(color: remind ? AppColors.successSoftBorder : AppColors.warningSoftBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(remind ? LucideIcons.bellRing300 : LucideIcons.timer300, size: dense ? 11 : 12.5, color: fg),
            SizedBox(width: dense ? 3 : 4),
            Text(textOf(item, dense: dense), maxLines: 1, style: _textStyle(fg, dense)),
          ],
        ),
      ),
    );
    if (onTap == null) return pill;
    return GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: pill);
  }
}
