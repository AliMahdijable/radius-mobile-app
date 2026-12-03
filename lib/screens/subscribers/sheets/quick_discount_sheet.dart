import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/subscribers_api.dart';
import '../../../core/util/format.dart';
import '../../../core/util/amount_input.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../models/subscriber.dart';
import '../../../services/merged_mode.dart';
import '../../../services/subscriber_events.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../core/widgets/app_sheet.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Bottom sheet for setting/removing a subscriber's package discount —
/// port of v1's `_showQuickDiscountSheet`. Layout:
///   1. Original price + current discount row pulled from
///      /api/v2/subscribers/:idx/activation-data (falls back to
///      sub.price + sub.discount if the call fails).
///   2. Amount field pre-populated with the current discount (so the
///      admin sees what's already set and can edit it in place).
///   3. Quick chips (1k / 2.5k / 5k / 10k / 15k / 20k) that REPLACE
///      the field — not accumulate (matches v1 — a discount preset
///      is a whole value, not a delta).
///   4. Live preview of the post-discount price with the original
///      price struck through.
///   5. Warning when amount >= price (final price would be zero).
///   6. Submit → /api/v2/subscribers/:idx/discount with `{amount}`.
///      amount=0 removes the discount; the submit button flips to
///      a red 'حذف الخصم' when the field is cleared on a sub that
///      already has a discount set.
Future<bool?> showQuickDiscountSheet(BuildContext context, Subscriber sub) {
  return showAppSheet<bool>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _QuickDiscountSheet(sub: sub),
  );
}

class _QuickDiscountSheet extends StatefulWidget {
  const _QuickDiscountSheet({required this.sub});
  final Subscriber sub;

  @override
  State<_QuickDiscountSheet> createState() => _QuickDiscountSheetState();
}

class _QuickDiscountSheetState extends State<_QuickDiscountSheet> {
  final _amountCtrl = TextEditingController();
  int _amount = 0;
  bool _loading = true;
  bool _submitting = false;
  bool _suppressFormat = false;

  double _originalPrice = 0;
  double _currentDiscount = 0;

  /// «أسعار المشتركين»: للمشترك سعرٌ ثابت سارٍ يلغي الخصم. الخصم يُحفظ
  /// ولا يُطبَّق ما دام الثابت قائماً.
  double? _fixedPrice;

  @override
  void initState() {
    super.initState();
    _amountCtrl.addListener(_onAmountChanged);
    _load();
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // Seed from the in-memory subscriber so the sheet has *something*
    // to render immediately while we wait for the activation-data
    // round-trip to refine the numbers.
    _originalPrice = (widget.sub.price ?? 0).toDouble();
    _currentDiscount = widget.sub.discount ?? 0;

    final idx = widget.sub.idx;
    if (idx != null) {
      final data = await MergedOps.run(widget.sub, () => SubscribersApi.fetchActivationData(idx));
      if (data != null) {
        num readNum(String key) {
          final v = data[key];
          if (v == null) return 0;
          if (v is num) return v;
          return num.tryParse(v.toString().replaceAll(',', '')) ?? 0;
        }

        // 🐛 مع «أسعار المشتركين» صار `user_price` الثابتَ حين يسري،
        // و`discount_amount` صفراً — فكانت الشيت ستعرض الثابت «سعراً
        // أصليّاً» وتُخفي الخصم القائم. الطبيعيّ في `base_price`، والخصم
        // الذي ألغاه الثابت في `overridden_discount`.
        final fixed = data['price_source']?.toString() == 'custom';
        final base = readNum('base_price');
        final p = base > 0 ? base : readNum('user_price');
        if (p > 0) _originalPrice = p.toDouble();
        final d = fixed
            ? readNum('overridden_discount')
            : readNum('discount_amount');
        if (d > 0) _currentDiscount = d.toDouble();
        final c = readNum('custom_price');
        _fixedPrice = fixed && c > 0 ? c.toDouble() : null;
      }
    }

    if (!mounted) return;
    // Pre-populate amount with the existing discount so the sheet
    // shows what's already in place.
    if (_currentDiscount > 0) {
      final whole = _currentDiscount.round();
      final formatted = _formatThousands(whole);
      _suppressFormat = true;
      _amountCtrl.value = TextEditingValue(
        text: formatted,
        selection: TextSelection.collapsed(offset: formatted.length),
      );
      _suppressFormat = false;
      _amount = whole;
    }
    setState(() => _loading = false);
  }

  void _onAmountChanged() {
    if (_suppressFormat) return;
    final digits = _amountCtrl.text.replaceAll(RegExp(r'[^0-9]'), '');
    final parsed = int.tryParse(digits) ?? 0;
    final formatted = _formatThousands(parsed);
    if (formatted != _amountCtrl.text) {
      _suppressFormat = true;
      _amountCtrl.value = TextEditingValue(
        text: formatted,
        selection: TextSelection.collapsed(offset: formatted.length),
      );
      _suppressFormat = false;
    }
    if (parsed != _amount) setState(() => _amount = parsed);
  }

  /// Chip REPLACES (not adds) — a discount preset is a full value, not
  /// a delta. Mirrors v1 behaviour.
  void _setAmount(int chip) {
    final formatted = _formatThousands(chip);
    _suppressFormat = true;
    _amountCtrl.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
    _suppressFormat = false;
    setState(() => _amount = chip);
  }

  static String _formatThousands(int v) {
    if (v == 0) return '';
    final s = v.toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  /// True when the sub already has a discount and the admin cleared
  /// the field to remove it.
  bool get _isRemoval => _currentDiscount > 0 && _amount == 0;

  bool get _canSubmit {
    if (_loading || _submitting) return false;
    if (widget.sub.idx == null) return false;
    if (_isRemoval) return true; // remove the existing discount
    if (_amount > 0) return true;
    return false;
  }

  Future<void> _submit() async {
    final idx = widget.sub.idx;
    if (idx == null) return;
    setState(() => _submitting = true);
    final result = await MergedOps.write(widget.sub, () => SubscribersApi.setDiscount(
      idx: idx,
      amount: _amount.toDouble(),
    ));
    if (!mounted) return;
    setState(() => _submitting = false);
    if (result.ok) SubscriberEvents.notifyChange();
    showSheetSnack(
      context,
      result.ok
          ? (_isRemoval
              ? tl('تم حذف الخصم')
              : (_amount > 0
                  ? tl('تم حفظ خصم {0} {1}', [kCurrencyCode, formatIQD(_amount)])
                  : tl('تم الحفظ')))
          : (result.message ?? tl('فشل حفظ الخصم')),
      isError: !result.ok,
    );
    if (result.ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    // الحذف يصبغ الزرّ أحمر؛ ما عداه أخضر accent كما في المخطّط.
    final accent = _isRemoval ? AppColors.error : AppColors.brandAccent;
    final finalPrice = _originalPrice > 0
        ? (_originalPrice - _amount).clamp(0.0, double.infinity)
        : 0.0;
    final overshoot =
        _amount > 0 && _originalPrice > 0 && _amount >= _originalPrice;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.tag300,
        title: tl('خصم سريع'),
        // «كل الشركات»: شركته مع اسمه — المال يُكتب لشركةٍ يراها قبل التأكيد
        subtitle: MergedOps.sheetSubtitle(widget.sub),
        tint: AppColors.brandAccent,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _submitting
            ? tl('جارٍ الحفظ...')
            : (_isRemoval ? tl('حذف الخصم') : (_amount > 0 ? tl('حفظ الخصم') : tl('حفظ'))),
        icon: _isRemoval ? LucideIcons.trash2300 : LucideIcons.tag300,
        color: accent,
        enabled: _canSubmit,
        busy: _submitting,
        onPressed: _submit,
      ),
      body: _loading
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: Sp.mega),
              child: Center(
                child: CircularProgressIndicator(
                    color: AppColors.brandAccent, strokeWidth: 2.5),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetSummaryBox(
                  label: tl('السعر الأصلي'),
                  value: '$kCurrencyCode ${formatIQD(_originalPrice.round())}',
                ),
                if (_currentDiscount > 0) ...[
                  const SizedBox(height: Sp.sm),
                  SheetSummaryBox(
                    label: tl('الخصم الحالي'),
                    value: '$kCurrencyCode ${formatIQD(_currentDiscount.round())}',
                    valueColor: AppColors.brandAccent,
                  ),
                ],
                const SizedBox(height: Sp.lg),
                SheetSection(
                  label: tl('قيمة الخصم'),
                  hint: tl('0 = إلغاء الخصم'),
                  gap: 9,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SheetBox(
                        focused: _amount > 0,
                        radius: 18,
                        padding: const EdgeInsets.symmetric(
                            horizontal: Sp.lg, vertical: 14),
                        child: AmountTextField(
                          controller: _amountCtrl,
                          currency: kCurrencyCode,
                          onValue: (v) => setState(() => _amount = v),
                        ),
                      ),
                      const SizedBox(height: 9),
                      // شرائح الخصم **تضبط** لا تُضيف (خلافاً لشيت الدين)
                      // — الخصم قيمة نهائيّة لا تراكميّة. سلوك v1.
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: [
                          for (final c in _chipScale)
                            SheetQuickChip(
                              label: _formatThousands(c),
                              selected: _amount == c,
                              onTap: () => _setAmount(c),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (_fixedPrice != null) ...[
                  const SizedBox(height: Sp.lg),
                  SheetResultBanner(
                    icon: LucideIcons.banknote300,
                    label: 'sp.fixed_overrides_discount'
                        .tr(args: [formatIQD(_fixedPrice!.round())]),
                    value: 'sp.discount_kept'.tr(),
                    tone: AppTone.info,
                  ),
                ] else if (_originalPrice > 0) ...[
                  const SizedBox(height: Sp.lg),
                  SheetBrandResultCard(
                    label: tl('السعر بعد الخصم'),
                    strikethrough:
                        _amount > 0 ? formatIQD(_originalPrice.round()) : null,
                    value: '$kCurrencyCode ${formatIQD(finalPrice.round())}',
                  ),
                ],
                if (overshoot) ...[
                  const SizedBox(height: Sp.md),
                  SheetResultBanner(
                    icon: LucideIcons.triangleAlert300,
                    label: tl('الخصم يساوي السعر أو يتجاوزه'),
                    value: 'السعر النهائي 0',
                    tone: AppTone.warning,
                  ),
                ],
              ],
            ),
    );
  }

  static const _chipScale = [1000, 2500, 5000, 10000, 15000, 20000];
}
