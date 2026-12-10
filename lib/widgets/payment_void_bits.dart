// `hide TextDirection`: الحزمة تصدّر نوع intl الذي يحجب نوع dart:ui.
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../api/op_voids_api.dart';
import '../api/pay_fixes_api.dart';
import '../api/payment_voids_api.dart';
import '../core/widgets/fit_line.dart';
import '../core/widgets/permission_locked.dart';
import '../theme/colors.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «إلغاء تسديد» على سطر التسديد — في حركات «تسوية الحساب» و«سجل الحركات» للمشترك: شارة الحال وزرّ الإلغاء.
/// القواعد في الخادم؛ هذه تعرض ما قاله ([PaymentVoidStatus]).

/// شارة حال التسديد في قيد الإلغاء: «ملغى» · «بانتظار حسم» · «قيد الإلغاء».
///
/// صغيرةٌ عمداً (أقصر من سطر العنوان): لا يكبر الكرت بها.
class PaymentVoidBadge extends StatelessWidget {
  const PaymentVoidBadge({super.key, required this.item});
  final PaymentVoidItem item;

  static String labelOf(PaymentVoidItem v) => v.isDone
      ? 'settle.pay_void_done'.tr()
      : v.isUnknown
          ? 'settle.pay_void_unknown'.tr()
          : 'settle.pay_void_pending'.tr();

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final tone = item.isDone ? AppTone.danger : AppTone.warning;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: tone.softBg,
        borderRadius: BorderRadius.circular(R.pill),
      ),
      // تصغر ولا تُقصّ (١٠ ديسمبر — «بانتظار حسم» كانت «بانتظ…» بسطر الحركة على ٣٢٠ بجانب الوقت)
      child: FitLine(
        child: Text(
          labelOf(item),
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: AppType.microBold(color: tone.onSoft),
        ),
      ),
    );
  }
}

/// زرّ «إلغاء التسديد» على سطر تسديد: يفتح النافذة · مقفلٌ بمكانه «لا صلاحيّة» (موظّفٌ بلا الصلاحيّة يراه ولا يُخفى عنه) ·
/// أو لا شيء ([PaymentVoidAction.none] — يأخذ صفراً من المساحة).
class PaymentVoidRowButton extends StatelessWidget {
  const PaymentVoidRowButton({
    super.key,
    required this.action,
    required this.onOpen,
    this.resume = false,
    this.size = 32,
    this.tipOpen,
    this.tipLocked,
    this.tipResume,
    this.icon,
  });

  final PaymentVoidAction action;
  final VoidCallback onOpen;

  /// أيقونة الفتح لغير الإلغاء («تصحيح الدفع» — قلم، ١٠ ديسمبر)؛ null ⇒ سهم الإلغاء. المقفل قفلٌ دائماً.
  final IconData? icon;

  /// تسمياتٌ لغير التسديد («إلغاء إضافة دين/رصيد» — ١٧ نوفمبر)؛ null ⇒ تسميات «إلغاء التسديد».
  final String? tipOpen;
  final String? tipLocked;
  final String? tipResume;

  /// إلغاءٌ بدأ ولم يكتمل (بانتظار حسم، أو عمليّةٌ انقطعت) — الزرّ يُكمله أو يحسمه.
  final bool resume;

  /// ضلع مساحة اللمس.
  final double size;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (action == PaymentVoidAction.none) return const SizedBox.shrink();
    final locked = action == PaymentVoidAction.locked;
    final tip = locked
        ? (tipLocked ?? 'settle.pay_void_locked'.tr())
        : (resume ? (tipResume ?? 'settle.pay_void_continue'.tr()) : (tipOpen ?? 'settle.pay_void_action'.tr()));
    return Tooltip(
      message: tip,
      child: InkResponse(
        onTap: locked ? () => showNoPermission(context, action: true) : onOpen,
        radius: size / 2,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(
            locked ? LucideIcons.lock300 : (icon ?? LucideIcons.undo2300),
            size: locked ? 13 : 16,
            color: locked
                ? LockedStyle.glyph
                : (resume ? AppTone.warning.fill : AppColors.textMid),
          ),
        ),
      ),
    );
  }
}

/// «تصحيح الدفع» (١٠ ديسمبر): شارة حال التفعيل في قيد التصحيح — «صُحّح: دين» · «صُحّح: جزئي» · «بانتظار حسم» · «قيد التصحيح» —
/// بحجم شارة التسديد، كهرمانيّةٌ دائماً (التفعيل تمّ فعلاً، وصار نقده أو بعضه ديناً — لا «ملغى» أحمر).
class PayFixBadge extends StatelessWidget {
  const PayFixBadge({super.key, required this.item});
  final PayFixItem item;

  static String labelOf(PayFixItem v) => v.isDone
      ? (v.toPartial ? tl('صُحّح: جزئي') : tl('صُحّح: دين'))
      : (v.isUnknown ? tl('بانتظار حسم') : tl('قيد التصحيح'));

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    const tone = AppTone.warning;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.pill)),
      // تصغر ولا تُقصّ (١٠ ديسمبر — «بانتظار حسم» كانت «بانتظ…» بسطر الحركة على ٣٢٠ بجانب الوقت)
      child: FitLine(
        child: Text(
          labelOf(item),
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: AppType.microBold(color: tone.onSoft),
        ),
      ),
    );
  }
}

/// «تصحيح الدفع» تحت تفاصيل التفعيل النقديّ في «سجلّ الحركات» (الشكل الموحّد — `RpRow.extra`): شارة «صُحّح» · زرٌّ صغير بنصّه يفتح
/// النافذة (أو يُكمل/يحسم ما لم يكتمل — بنصّ حاله) · مقفلٌ بمكانه لموظّفٍ بلا الصلاحيّة (النقر رسالةٌ لا نافذة) · أو لا شيء.
class PayFixInline extends StatelessWidget {
  const PayFixInline({super.key, required this.action, required this.onOpen, this.item});
  final PaymentVoidAction action;
  final VoidCallback onOpen;
  final PayFixItem? item;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final v = item;
    Widget at(Widget child) => Padding(
          padding: const EdgeInsets.only(top: Sp.xs),
          child: Align(alignment: AlignmentDirectional.centerStart, child: child),
        );
    // المصحَّح شارةٌ وحدها؛ وما لم يكتمل لمن لا يحقّ له أن يحسمه شارته كذلك
    if (v != null && (v.isDone || action == PaymentVoidAction.none)) return at(PayFixBadge(item: v));
    if (action == PaymentVoidAction.none) return const SizedBox.shrink();
    final locked = action == PaymentVoidAction.locked;
    final label = v != null ? PayFixBadge.labelOf(v) : tl('تصحيح الدفع');
    return at(Semantics(
      button: true,
      label: locked ? tl('تصحيح الدفع — لا صلاحيّة') : label,
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey('payfix-inline'),
          onTap: locked ? () => showNoPermission(context, action: true) : onOpen,
          borderRadius: BorderRadius.circular(R.sm),
          child: Container(
            constraints: const BoxConstraints(minHeight: 28),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: v != null ? AppTone.warning.softBg : null,
              borderRadius: BorderRadius.circular(R.sm),
              border: Border.all(color: v != null ? AppTone.warning.softBorder : AppColors.controlBorder),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  locked ? LucideIcons.lock300 : LucideIcons.pencilLine300,
                  size: 12,
                  color: locked ? LockedStyle.glyph : (v != null ? AppTone.warning.onSoft : AppColors.textMid),
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.microBold(
                      color: locked ? AppColors.textLow : (v != null ? AppTone.warning.onSoft : AppColors.textMid),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ));
  }
}

/// شارة حال «إضافة دين/رصيد» في قيد الإلغاء (١٧ نوفمبر): «ملغاة» · «بانتظار حسم» · «قيد الإلغاء» — بحجم شارة التسديد.
class OpVoidBadge extends StatelessWidget {
  const OpVoidBadge({super.key, required this.item});
  final OpVoidItem item;

  static String labelOf(OpVoidItem v) => v.isDone ? tl('ملغاة') : (v.isUnknown ? tl('بانتظار حسم') : tl('قيد الإلغاء'));

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final tone = item.isDone ? AppTone.danger : AppTone.warning;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.pill)),
      // تصغر ولا تُقصّ (١٠ ديسمبر — «بانتظار حسم» كانت «بانتظ…» بسطر الحركة على ٣٢٠ بجانب الوقت)
      child: FitLine(
        child: Text(
          labelOf(item),
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: AppType.microBold(color: tone.onSoft),
        ),
      ),
    );
  }
}
