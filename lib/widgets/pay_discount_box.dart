import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/util/amount_input.dart';
import '../core/util/format.dart';
import '../core/widgets/design_sheet.dart';
import '../services/pay_discount.dart';
import '../theme/colors.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «تسديد بخصم» (٧ ديسمبر) في ورقة التسديد: بلا خصم (الافتراضيّ) · «خصم الباقي» (الدين − المستلم) · مبلغٌ يكتبه — شرائح صغيرة
/// كـ«استلمته»، وتحتها سطرٌ واحد. الموظّف بلا الصلاحيّة يراه مقفلاً بسببه (لا مخفيّاً)، و«كامل الدين» بلا خصم؛ والدين المخفيّ عن
/// الموظّف ⇒ بلا «خصم الباقي» (الخادم يحكم على المبلغ).
class PayDiscountBox extends StatelessWidget {
  const PayDiscountBox({
    super.key,
    required this.cap,
    required this.mode,
    required this.controller,
    required this.discount,
    required this.error,
    required this.debtKnown,
    required this.payAll,
    required this.onMode,
    required this.onDigits,
    this.enabled = true,
  });

  final PayDiscountCap cap;
  final PayDiscountMode mode;
  final TextEditingController controller;
  final double discount;
  final String? error;
  final bool debtKnown;
  final bool payAll;
  final ValueChanged<PayDiscountMode> onMode;
  final ValueChanged<int> onDigits;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final title = Row(
      children: [
        Icon(LucideIcons.tag300, size: 15, color: AppColors.textMid),
        const SizedBox(width: Sp.x6),
        Flexible(child: Text(tl('خصم على التسديد'), style: AppType.label(color: AppColors.textMid).copyWith(fontSize: 12.5))),
      ],
    );
    if (!cap.allowed) {
      return Column(
        key: const ValueKey('pay-discount-locked'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          title,
          const SizedBox(height: Sp.x6),
          Row(
            children: [
              Icon(LucideIcons.lock300, size: 14, color: AppColors.textLow),
              const SizedBox(width: Sp.x6),
              Expanded(
                child: Text(
                  tl('مقفل — اطلب صلاحيّته من مديرك'),
                  style: AppType.muted(color: AppColors.textLow).copyWith(fontSize: 12.5),
                ),
              ),
            ],
          ),
        ],
      );
    }
    final hint = PayDiscount.capHint(cap);
    Widget chip(PayDiscountMode m, String label) => SheetQuickChip(
          key: ValueKey('pay-discount-${m.name}'),
          label: label,
          selected: mode == m,
          enabled: enabled && !payAll,
          onTap: () => onMode(m),
        );
    return Column(
      key: const ValueKey('pay-discount-box'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        title,
        const SizedBox(height: Sp.x6),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            chip(PayDiscountMode.none, tl('بلا خصم')),
            if (debtKnown) chip(PayDiscountMode.rest, tl('خصم الباقي')),
            chip(PayDiscountMode.amount, tl('مبلغ الخصم')),
          ],
        ),
        if (payAll) ...[
          const SizedBox(height: Sp.x6),
          Text(tl('«كامل الدين» بلا خصم — اكتب المستلم لتخصم الباقي'),
              style: AppType.muted(color: AppColors.textLow).copyWith(fontSize: 12.5)),
        ] else if (mode == PayDiscountMode.amount) ...[
          const SizedBox(height: Sp.sm),
          SheetBox(
            focused: discount > 0,
            radius: 18,
            padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: 12),
            child: AmountTextField(
              key: const ValueKey('pay-discount-amount'),
              controller: controller,
              enabled: enabled,
              currency: kCurrencyCode,
              onValue: onDigits,
            ),
          ),
        ] else if (mode == PayDiscountMode.rest && discount > 0) ...[
          const SizedBox(height: Sp.x6),
          Row(
            children: [
              Expanded(
                child: Text(tl('الخصم'),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 13)),
              ),
              Text('$kCurrencyCode ${formatIQD(discount.round())}',
                  key: const ValueKey('pay-discount-rest-value'), style: AppType.rowValue()),
            ],
          ),
        ],
        if (!payAll && mode != PayDiscountMode.none && error != null) ...[
          const SizedBox(height: Sp.x6),
          Text(error!, key: const ValueKey('pay-discount-error'), style: AppType.muted(color: AppColors.warningOnSoft).copyWith(fontSize: 12.5)),
        ],
        if (hint.isNotEmpty) ...[
          const SizedBox(height: Sp.x6),
          Text(hint, key: const ValueKey('pay-discount-hint'), style: AppType.muted(color: AppColors.textLow).copyWith(fontSize: 12.5)),
        ],
      ],
    );
  }
}
