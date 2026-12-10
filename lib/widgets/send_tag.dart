import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

import '../theme/colors.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';

/// «رقم الإرسال» (١٠ ديسمبر ٢٠٢٦ — المالك: «يميز المشترك بفد ايقونه … حتى يعرف من الرقم اللي يرسل له ومن الرقم اللي متجاهل النظام»):
/// وسمٌ صغير هادئ بجانب الرقم — «رقم الإرسال» (أخضر شاحب وأيقونة إرسالٍ رفيعة) للرقم الثاني الذي اختاره الوكيل، و«متجاهَل» (رماديّ)
/// لرقمه بالشركة. اللون للحالة وحدها (التصميم الهادئ). لا يُقصّ: سطرٌ واحد بحجمه.
class SendTag extends StatelessWidget {
  const SendTag({super.key, required this.send});

  /// true ⇒ «رقم الإرسال»؛ false ⇒ «متجاهَل».
  final bool send;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final fg = send ? AppColors.success : AppColors.textMid;
    return Tooltip(
      message: send ? tl('كلّ الرسائل التلقائيّة تذهب لهذا الرقم') : tl('رقمه بالشركة — الرسائل التلقائيّة لا تذهب له'),
      child: Container(
        key: ValueKey(send ? 'send-tag-send' : 'send-tag-ignored'),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: send ? AppColors.successSoftBg : AppColors.surfaceSunken,
          borderRadius: BorderRadius.circular(R.pill),
          border: Border.all(color: send ? AppColors.successSoftBorder : AppColors.border, width: 0.6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (send) ...[
              Icon(LucideIcons.send300, size: 10.5, color: fg),
              const SizedBox(width: 3),
            ],
            Text(
              send ? tl('رقم الإرسال') : tl('متجاهَل'),
              maxLines: 1,
              softWrap: false,
              style: AppType.muted(color: fg).copyWith(fontSize: 10.5, fontWeight: send ? FontWeight.w700 : FontWeight.w500, height: 1.3),
            ),
          ],
        ),
      ),
    );
  }
}
