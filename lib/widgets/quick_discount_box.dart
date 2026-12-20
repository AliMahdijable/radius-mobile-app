import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/util/amount_input.dart';
import '../core/util/format.dart';
import '../core/widgets/design_sheet.dart';
import '../services/quick_discount.dart';
import '../theme/colors.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «الخصم السريع» بنافذة التفعيل (٢٠ ديسمبر — server/quickDiscount.js؛ كالموقع QuickDiscountBox): للنقديّ، وللجزئيّ الذي يغطّي
/// مدفوعُه الاشتراك — مبلغٌ بضغطةٍ أو يُكتب، يُطرح من سعر هذا التفعيل وحده ويظهر بالتقارير. شرائح صغيرة كـ«استلمته»؛ حقل المبلغ مع
/// «مبلغ آخر» وحده. الموظّف بلا الصلاحيّة يراه مقفلاً بسببه (لا مخفيّاً).
class QuickDiscountBox extends StatelessWidget {
  const QuickDiscountBox({
    super.key,
    required this.quote,
    required this.price,
    required this.digits,
    required this.custom,
    required this.controller,
    required this.applied,
    required this.error,
    required this.total,
    required this.onPick,
    required this.onCustom,
    required this.onDigits,
    this.enabled = true,
  });

  final QuickDiscountQuote quote;

  /// سعر هذا التفعيل قبل الخصم السريع.
  final num price;

  /// المبلغ المكتوب/المختار الآن.
  final int digits;

  /// «مبلغ آخر» مفتوح (حقل الكتابة ظاهر).
  final bool custom;
  final TextEditingController controller;
  final int applied;
  final String? error;

  /// ما على المشترك بهذا التفعيل بعد الخصم.
  final num total;

  /// مبلغٌ جاهز (0 = بلا خصم) — يُغلق «مبلغ آخر».
  final ValueChanged<int> onPick;
  final VoidCallback onCustom;
  final ValueChanged<int> onDigits;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final title = Row(
      children: [
        Icon(LucideIcons.tag300, size: 15, color: AppColors.textMid),
        const SizedBox(width: Sp.x6),
        Flexible(child: Text(tl('خصم سريع'), style: AppType.label(color: AppColors.textMid).copyWith(fontSize: 12.5))),
      ],
    );
    if (!quote.allowed) {
      return Column(
        key: const ValueKey('quick-discount-locked'),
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
    final cap = quote.maxAmount;
    return Column(
      key: const ValueKey('quick-discount-box'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        title,
        const SizedBox(height: Sp.x6),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            SheetQuickChip(
              key: const ValueKey('quick-discount-none'),
              label: tl('بلا خصم'),
              selected: !custom && digits == 0,
              enabled: enabled,
              onTap: () => onPick(0),
            ),
            for (final p in QuickDiscount.presets(quote, price))
              SheetQuickChip(
                key: ValueKey('quick-discount-$p'),
                label: formatIQD(p),
                selected: !custom && digits == p,
                enabled: enabled,
                onTap: () => onPick(p),
              ),
            SheetQuickChip(
              key: const ValueKey('quick-discount-custom'),
              label: tl('مبلغ آخر'),
              selected: custom,
              enabled: enabled,
              onTap: onCustom,
            ),
          ],
        ),
        if (custom) ...[
          const SizedBox(height: Sp.sm),
          SheetBox(
            focused: digits > 0,
            radius: 18,
            padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: 12),
            child: AmountTextField(
              key: const ValueKey('quick-discount-amount'),
              controller: controller,
              enabled: enabled,
              currency: kCurrencyCode,
              allowExact: true,
              onValue: onDigits,
            ),
          ),
        ],
        if (error != null) ...[
          const SizedBox(height: Sp.x6),
          Text(error!, key: const ValueKey('quick-discount-error'), style: AppType.muted(color: AppColors.warningOnSoft).copyWith(fontSize: 12.5)),
        ] else if (applied > 0) ...[
          const SizedBox(height: Sp.x6),
          Row(
            children: [
              Expanded(
                child: Text(tl('على المشترك بعد الخصم'),
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 13)),
              ),
              const SizedBox(width: Sp.sm),
              Text('$kCurrencyCode ${formatIQD(total.round())}', key: const ValueKey('quick-discount-total'), style: AppType.rowValue()),
            ],
          ),
        ],
        const SizedBox(height: Sp.x6),
        Text(
          cap != null
              ? tl('يُطرح من سعر هذا التفعيل وحده ويظهر بالتقارير — أقصاه لك {0}', ['$kCurrencyCode ${formatIQD(cap)}'])
              : tl('يُطرح من سعر هذا التفعيل وحده ويظهر بالتقارير'),
          key: const ValueKey('quick-discount-hint'),
          style: AppType.muted(color: AppColors.textLow).copyWith(fontSize: 12.5),
        ),
      ],
    );
  }
}
