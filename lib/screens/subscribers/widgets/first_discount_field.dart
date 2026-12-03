import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/first_discount_api.dart';
import '../../../core/util/format.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../core/util/bidi.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «خصم أوّل تفعيل» بشيت الإضافة (٢٩ نوفمبر — [FirstDiscountApi]): مفتاحٌ مطفأ افتراضاً؛ يُفتح ⇒ مبلغٌ بالآلاف للمختصر («5» = 5,000)
/// وسطرٌ حيّ «الخصم … · السعر بعده …». الموظّف بلا صلاحيّته: مقفلٌ بمكانه بسببه (لا مخفيّ). المفتاح مطفأٌ للصفحة ⇒ لا شيء.
/// الويب: `components/subscribers/FirstDiscountField.tsx` بالسلوك نفسه.
class FirstDiscountField extends StatelessWidget {
  const FirstDiscountField({
    super.key,
    required this.status,
    required this.on,
    required this.onToggle,
    required this.controller,
    required this.onChanged,
    required this.view,
    this.deferred = false,
    this.enabled = true,
  });

  final FirstDiscountStatus status;
  final bool on;
  final ValueChanged<bool> onToggle;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final FirstDiscountView view;

  /// التجريبيّ (ايرث لنك): الخصم ينتظر أوّل تفعيلٍ مدفوع — «السعر بأوّل تفعيل» لا «بعده».
  final bool deferred;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (!status.enabled) return const SizedBox.shrink();
    final locked = !status.allowed;
    const cur = kCurrencyCode;
    return Container(
      key: const ValueKey('first-discount'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(color: AppColors.brandSoftBg, borderRadius: BorderRadius.circular(R.sm)),
                child: Icon(LucideIcons.tag300, size: 15, color: AppColors.brand),
              ),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            tl('خصم أوّل تفعيل'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.body(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700, fontSize: 13),
                          ),
                        ),
                        if (locked) ...[
                          const SizedBox(width: 4),
                          Icon(LucideIcons.lock300, size: 13, color: AppColors.textMid),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      locked
                          ? (status.lockedReason ?? tl('يحتاج صلاحيّة «خصم أوّل تفعيل» من مديرك'))
                          : tl('يُطرح من أوّل تفعيلٍ له وحده، ويظهر برسالة الترحيب والتفعيل'),
                      maxLines: 3,
                      style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11, height: 1.4),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Sp.sm),
              Switch.adaptive(
                key: const ValueKey('first-discount-toggle'),
                value: on && !locked,
                onChanged: locked || !enabled ? null : onToggle,
              ),
            ],
          ),
          if (on && !locked) ...[
            const SizedBox(height: Sp.sm),
            TextField(
              key: const ValueKey('first-discount-amount'),
              controller: controller,
              enabled: enabled,
              onChanged: onChanged,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.end,
              style: AppType.input(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
              decoration: InputDecoration(
                hintText: tl('مثلاً 5 = 5,000'),
                hintTextDirection: TextDirection.rtl,
                hintStyle: AppType.input(color: AppColors.textLow),
                filled: true,
                fillColor: AppColors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(R.sm),
                  borderSide: BorderSide(color: AppColors.border),
                ),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
              ),
            ),
            const SizedBox(height: Sp.x6),
            if (view.error != null)
              Text(
                view.error!,
                key: const ValueKey('first-discount-error'),
                style: AppType.muted(color: AppColors.warningOnSoft).copyWith(fontSize: 11.5),
              )
            else if (view.amount > 0)
              Wrap(
                key: const ValueKey('first-discount-line'),
                alignment: WrapAlignment.spaceBetween,
                spacing: Sp.md,
                runSpacing: 2,
                children: [
                  Text.rich(
                    TextSpan(children: [
                      TextSpan(text: tl('الخصم ')),
                      TextSpan(
                        text: '$cur ${formatIQD(view.amount)}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ]),
                    style: AppType.muted(color: AppColors.textHi).copyWith(fontSize: 12.5),
                  ),
                  if (view.after != null)
                    Text.rich(
                      TextSpan(children: [
                        TextSpan(text: deferred ? tl('السعر بأوّل تفعيل ') : tl('السعر بعده ')),
                        // سعر البيع قبله مشطوباً — قائمة الباقات تعرض سعر الشراء أحياناً، فلا يُقرأ الخصم منه
                        // كلٌّ معزولٌ اتّجاهيّاً (iso): بلاه يلتحم المشطوب بـ«IQD 35,000» في تسلسلٍ لاتينيّ واحد فيقع الرمز بين الرقمين.
                        TextSpan(
                          text: '${iso(formatIQD((view.after! + view.amount).round()))} ',
                          style: TextStyle(
                            color: AppColors.textMid,
                            decoration: TextDecoration.lineThrough,
                            decorationColor: AppColors.textMid,
                          ),
                        ),
                        TextSpan(
                          text: iso('$cur ${formatIQD(view.after!.round())}'),
                          style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.brandAccent),
                        ),
                      ]),
                      style: AppType.muted(color: AppColors.textHi).copyWith(fontSize: 12.5),
                    )
                  else
                    Text(
                      tl('يُطرح من سعر أوّل تفعيل'),
                      style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5),
                    ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}
