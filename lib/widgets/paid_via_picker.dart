import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/widgets/design_sheet.dart';
import '../services/transfer_pay.dart';
import '../theme/colors.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «استلمته» — كاش (الافتراضيّ) · زين كاش · ماستر · أخرى باسمها (٢٣ نوفمبر — «الحوالات»). شرائح صغيرة لا بلاطات (المالك:
/// «لا تخليها شكل كبير… حتى تكون انسب»)، وتحتها سطرٌ واحد بما يحدث للمبلغ: الكاش يدخل الصندوق، والحوالة رصيد طريقتها حتى تسحبه.
class PaidViaPicker extends StatefulWidget {
  const PaidViaPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.label = 'استلمته',
    this.noteOf,
    this.recentOthers,
  });

  final PaidVia value;
  final ValueChanged<PaidVia> onChanged;
  final bool enabled;
  final String label;

  /// سطر ما يحدث للمبلغ — غيابه = الاستلام ([defaultNote]: الكاش يدخل الصندوق، والحوالة رصيد طريقتها). نافذةٌ يخرج فيها المال
  /// (سحب رصيد المدير الفرعيّ — ٢٣) تمرّر نصّها: «يخرج من الصندوق.» / «يُخصم من رصيد «X».».
  final String Function(PaidVia v)? noteOf;

  /// أسماء «أخرى» للاختيار السريع. null = أسماء الشركة المفتوحة ([TransferPay.recentOthers]، كما كان)؛ قائمةٌ = أسماء شركة الصفّ في
  /// «كل الشركات» (١١ ديسمبر) — أسماء المفتوحة لا تُعرض على مال شركةٍ أخرى.
  final List<String>? recentOthers;

  /// سطر الاستلام الافتراضيّ.
  static String defaultNote(PaidVia v) => v.isCash
      ? tl('يدخل الصندوق.')
      : v.valid
          ? tl('يُحسب على رصيد «{0}» — لا يدخل الصندوق حتى تسحبه.', [v.label])
          : tl('اكتب اسم الطريقة.');

  @override
  State<PaidViaPicker> createState() => _PaidViaPickerState();
}

class _PaidViaPickerState extends State<PaidViaPicker> {
  late final TextEditingController _other = TextEditingController(text: widget.value.key == 'other' ? widget.value.name : '');

  @override
  void dispose() {
    _other.dispose();
    super.dispose();
  }

  void _pick(String key) {
    if (!widget.enabled) return;
    widget.onChanged(key == 'other' ? PaidVia('other', _other.text) : PaidVia(key));
  }

  Widget _recent(List<String> recent, PaidVia v) => recent.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: Sp.x6),
          child: Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final n in recent.take(4))
                SheetQuickChip(
                  label: n,
                  icon: LucideIcons.history300,
                  selected: v.name?.trim() == n,
                  enabled: widget.enabled,
                  onTap: () {
                    _other.text = n;
                    widget.onChanged(PaidVia('other', n));
                  },
                ),
            ],
          ),
        );

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final v = widget.value;
    Widget chip(String key, String label, IconData icon) => SheetQuickChip(
          key: ValueKey('paid-via-$key'),
          label: label,
          icon: icon,
          selected: v.key == key,
          enabled: widget.enabled,
          onTap: () => _pick(key),
        );
    return Column(
      key: const ValueKey('paid-via-picker'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.label, style: AppType.label(color: AppColors.textMid).copyWith(fontSize: 12.5)),
        const SizedBox(height: Sp.x6),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            chip('cash', tl('كاش'), LucideIcons.banknote300),
            chip('zaincash', tl('زين كاش'), LucideIcons.smartphone300),
            chip('master', tl('ماستر'), LucideIcons.landmark300),
            chip('other', tl('أخرى'), LucideIcons.plus300),
          ],
        ),
        if (v.key == 'other') ...[
          const SizedBox(height: Sp.sm),
          SheetBox(
            icon: LucideIcons.pencil300,
            child: TextField(
              key: const ValueKey('paid-via-other-name'),
              controller: _other,
              enabled: widget.enabled,
              maxLength: 40,
              style: AppType.input(),
              onChanged: (t) => widget.onChanged(PaidVia('other', t)),
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: tl('اسم الطريقة (مثلاً: آسيا حوالة)'),
                hintStyle: AppType.input(color: AppColors.textPlaceholder),
              ),
            ),
          ),
          if (widget.recentOthers case final own?)
            _recent(own, v)
          else
            ValueListenableBuilder<List<String>>(
              valueListenable: TransferPay.recentOthers,
              builder: (context, recent, _) => _recent(recent, v),
            ),
        ],
        const SizedBox(height: Sp.x6),
        Text(
          (widget.noteOf ?? PaidViaPicker.defaultNote)(v),
          key: const ValueKey('paid-via-note'),
          style: AppType.muted(color: v.isCash ? AppColors.textLow : AppColors.brandOnSoft).copyWith(fontSize: 12.5),
        ),
      ],
    );
  }
}
