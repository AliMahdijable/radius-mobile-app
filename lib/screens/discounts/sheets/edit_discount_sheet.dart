import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/discounts_api.dart';
import '../../../core/util/format.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../core/util/amount_input.dart';
import '../../../core/widgets/app_sheet.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

Future<bool?> showEditDiscountSheet(BuildContext context, Discount d) {
  return showAppSheet<bool>(
    barrierColor: AppColors.scrim,
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _EditDiscountSheet(discount: d),
  );
}

class _EditDiscountSheet extends StatefulWidget {
  const _EditDiscountSheet({required this.discount});
  final Discount discount;

  @override
  State<_EditDiscountSheet> createState() => _EditDiscountSheetState();
}

class _EditDiscountSheetState extends State<_EditDiscountSheet> {
  late final TextEditingController _amountCtrl;
  late int _amount;
  bool _submitting = false;
  bool _suppressFormat = false;

  @override
  void initState() {
    super.initState();
    _amount = widget.discount.discountAmount.toInt();
    _amountCtrl = TextEditingController(text: _amount > 0 ? _fmt(_amount) : '');
    _amountCtrl.addListener(_onAmount);
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    super.dispose();
  }

  void _onAmount() {
    if (_suppressFormat) return;
    final digits = _amountCtrl.text.replaceAll(RegExp(r'[^0-9]'), '');
    final parsed = int.tryParse(digits) ?? 0;
    final formatted = _fmt(parsed);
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

  static String _fmt(int v) {
    if (v == 0) return '';
    final s = v.toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  Future<void> _submit() async {
    if (_submitting || _amount < 0) return;
    setState(() => _submitting = true);
    final r = await DiscountsApi.update(
      id: widget.discount.id,
      discountAmount: _amount,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    showSheetSnack(
        context, r.ok ? tl('تم التعديل') : (r.message ?? tl('تعذّر التعديل')),
        isError: (r.ok) ? false : true);
    if (r.ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final accent = AppColors.success;
    final d = widget.discount;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.tag300,
        title: tl('تعديل الخصم'),
        subtitle: '',
        onClose: _submitting ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _submitting ? tl('جارٍ التعديل...') : tl('حفظ التعديل'),
        icon: LucideIcons.save300,
        enabled: !_submitting && _amount >= 0,
        busy: _submitting,
        onPressed: _submit,
      ),
      scrollable: false,
      bodyPadding: EdgeInsets.zero,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.lg, Sp.xl, Sp.xxl),
        children: [
          if (d.packagePrice != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surfaceInput,
                borderRadius: BorderRadius.circular(R.md),
                border: Border.all(color: AppColors.border),
              ),
              // ⚠️ لا `Spacer` مع نصٍّ مرن — بل `Expanded` يلفّ المجموعة.
              //
              // 🐛 لم يكن في هذا الصفّ **مرنٌ واحد**، وفيه ثلاثة نصوصٍ
              // متغيّرة الطول. فمصيره عند الضيق فيضٌ أحمر لا قصّ.
              //
              // والحيلة نفسها المستعملة في `_debtBar`: `Expanded` يلفّ
              // المجموعة النصّيّة فيؤدّي دور `Spacer` (يدفع الحبّة إلى
              // الطرف) **وفي الوقت نفسه** يحدّ المجموعة فتتنازل
              // التسمية داخله. مرنٌ واحدٌ لا اثنان يقتسمان.
              child: Row(
                children: [
                  Icon(LucideIcons.tag300, size: 13, color: AppColors.textMid),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            tl('السعر الأصلي '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.muted().copyWith(fontSize: 11),
                          ),
                        ),
                        Text(
                          '$kCurrencyCode ${formatIQD(d.packagePrice!)}',
                          maxLines: 1,
                          style: AppType.label(color: AppColors.textHi)
                              .copyWith(
                                  fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: Sp.sm),
                  if (_amount > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.brandSoftBg,
                        borderRadius: BorderRadius.circular(R.sm),
                        border: Border.all(
                            color: AppColors.brand.withValues(alpha: 0.3)),
                      ),
                      child: Text(
                        tl('بعد الخصم {0}', [formatIQD((d.packagePrice! - _amount).clamp(0, double.infinity))]),
                        style: AppType.label(color: AppColors.brand).copyWith(
                            fontSize: 11, fontWeight: FontWeight.w700),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: Sp.md),
          ],
          Padding(
            padding: const EdgeInsets.only(bottom: 4, right: 2),
            child: Text(
              tl('قيمة الخصم *'),
              style: AppType.muted(color: AppColors.textMid).copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          AmountShorthandBox(
              controller: _amountCtrl,
              child: TextField(
                controller: _amountCtrl,
                keyboardType: TextInputType.number,
                style: AppType.input(color: AppColors.textHi),
                decoration: InputDecoration(
                  hintText: tl('مثلاً 5,000'),
                  hintStyle: AppType.input(color: AppColors.textLow),
                  filled: true,
                  fillColor: AppColors.surface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(R.sm),
                    borderSide: BorderSide(color: AppColors.border),
                  ),
                  isDense: true,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  suffixText: kCurrencyCode,
                ),
              )),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final v in const [1000, 2500, 5000, 10000])
                _quick(v, accent),
            ],
          ),
        ],
      ),
    );
  }

  Widget _quick(int v, Color accent) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          final next = _amount + v;
          final f = _fmt(next);
          _suppressFormat = true;
          _amountCtrl.value = TextEditingValue(
              text: f, selection: TextSelection.collapsed(offset: f.length));
          _suppressFormat = false;
          setState(() => _amount = next);
        },
        borderRadius: BorderRadius.circular(R.sm),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(R.sm),
            border: Border.all(color: accent.withValues(alpha: 0.3)),
          ),
          child: Text(
            '+${_fmt(v)}',
            style: AppType.pillBold(color: accent),
          ),
        ),
      ),
    );
  }
}
