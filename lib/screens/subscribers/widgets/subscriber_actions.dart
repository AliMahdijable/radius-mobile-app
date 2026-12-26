import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/permission_locked.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../core/widgets/app_sheet.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// صفّ الإجراءات السريعة + شيت «إجراءات أخرى» — الشريحة 4 من مخطّط
/// إعادة التصميم (2026-08-29).
///
/// المخطّط يستبدل شبكة العمليّات الضخمة (18 بلاطة دفعةً واحدة أسفل
/// الصفحة) بثلاث طبقات:
///   1. **أربع بلاطات** فوراً تحت بلوك الدين: تمديد · تعديل · تعطيل ·
///      المزيد. هذه الأربعة تغطّي ~80% من نقرات المدير اليوميّة.
///   2. **زرّ التجديد** الأساسي أسفل الصفحة (`SubscriberPrimaryAction`).
///   3. **شيت «إجراءات أخرى»** مجموعات مسمّاة تحمل الباقي كاملاً.
///
/// ⚠️ لا عمليّة تُسقَط: كلّ ما كان في الشبكة القديمة موجود إمّا كبلاطة
/// أو داخل الشيت. بوّابات `Perms` تبقى كما هي — بناء القائمة يحصل في
/// الشاشة، وهذا الملفّ يعرض ما يُسلَّم له فقط.
///
/// بلاغ ٢٠٢٦-١٠-١٤: إجراءٌ بلا مفتاح لا يختفي بل يُسلَّم بـ`locked: true`،
/// فيبقى في مكانه خافتاً بقفل، ونقرته رسالة القفل وحدها (لا شيت ولا طلب).

/// عنصر إجراء واحد — يُستعمل في البلاطة وفي صفّ الشيت معاً.
class SubAction {
  const SubAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
    this.meta,
    this.busy = false,
    this.locked = false,
    this.unavailable,
    this.key,
    this.filled = false,
  });

  /// بلاطةٌ ممتلئة بالبراند — الإجراء الأساسيّ بين البلاطات (٢٦ نوفمبر، «اليوزرات الفري»: بيع/تجديد). المقفل يبقى بشكل المقفل.
  final bool filled;

  /// مفتاح البلاطة/الصفّ (اختياريّ — للاختبارات؛ ٢٦ نوفمبر مع «اليوزرات الفري»).
  final Key? key;

  final IconData icon;
  final String label;

  /// `null` → الصفّ يظهر معطّلاً (رماديّ، لا يستجيب). نستعمله حين
  /// تنقص `sub.idx` بدل إخفاء الإجراء تماماً — الاختفاء يربك المدير.
  final VoidCallback? onTap;

  /// عمليّةٌ يمنعها مزوّد الساس نفسه (لا صلاحيّةٌ ناقصة) — حذف مشترك ايرث
  /// لنك: الشكل المقفل نفسه، ونقرته هذا السبب مكان «اطلبها من مديرك».
  /// يتقدّم على [locked]: لا صلاحيّة تفتح ما لا يسمح به المزوّد.
  final String? unavailable;

  /// مقفلٌ بأيّ سبب — صلاحيّةً ([locked]) أو مزوّداً ([unavailable]).
  bool get isLocked => locked || unavailable != null;

  /// لون الأيقونة والنصّ. الافتراضي `brandAccent` للإجراءات العاديّة؛
  /// مرّرْ `AppColors.error` لمجموعة الخطر و`warning` للتعطيل (لا `warningFill`: تعبئة أزرار، تبهت نصّاً بالداكن).
  final Color? color;

  /// نصّ خافت في طرف الصفّ — «١٨ حركة»، «-19.75 dBm»، اسم الباقة.
  final String? meta;

  /// أثناء التنفيذ: يستبدل الأيقونة بمؤشّر دائري ويقفل النقر.
  final bool busy;

  /// لا يملك المستخدم مفتاحه: يبقى في مكانه خافتاً بقفل، ونقرته رسالة
  /// القفل. ⚠️ يغلب `onTap == null` — المقفل ليس معطّلاً صامتاً.
  final bool locked;
}

/// مجموعة مسمّاة داخل شيت «إجراءات أخرى».
class SubActionGroup {
  const SubActionGroup(this.label, this.items);
  final String label;
  final List<SubAction> items;
}

/// ═══════════════ صفّ البلاطات الأربع ═══════════════
///
/// المخطّط: grid 4 أعمدة · gap 8 · بلاطة بيضاء r16 بحدّ 1px، حشوة
/// 12×6، عمود متمركز gap 7، أيقونة 22 ملوّنة فوق تسمية 11/w500.
///
/// نستعمل `Row`+`Expanded` لا `GridView`: العدد قد ينزل إلى ثلاثة حين
/// تنقص صلاحيّة، والشبكة الثابتة تترك فجوة بينما الصفّ يتمدّد بنظافة.
class SubscriberActionTiles extends StatelessWidget {
  const SubscriberActionTiles({super.key, required this.actions});
  final List<SubAction> actions;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (actions.isEmpty) return const SizedBox.shrink();
    final children = <Widget>[];
    for (var i = 0; i < actions.length; i++) {
      if (i > 0) children.add(const SizedBox(width: Sp.sm));
      children.add(Expanded(child: _ActionTile(key: actions[i].key, action: actions[i])));
    }
    // ⚠️ `IntrinsicHeight` ليس تجميلاً: الصفّ يعيش داخل `ListView`، أي
    // ارتفاع غير محدود. و`CrossAxisAlignment.stretch` وحده يمرّر
    // `h=Infinity` للبلاطات فيرمي «BoxConstraints forces an infinite
    // height» ويترك الـRenderFlex بلا تخطيط — وحينها **يسقط تخطيط الـ
    // sliver كلّه فيختفي كلّ ما بعد الصفّ** (كارت الاتصال والجهاز وزرّ
    // التجديد). حادثة 2026-08-29.
    //
    // `IntrinsicHeight` يقيس أطول بلاطة ويقيّد الصفّ بها، فيبقى
    // `stretch` يسوّي ارتفاعات البلاطات بلا لانهاية.
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({super.key, required this.action});
  final SubAction action;

  @override
  Widget build(BuildContext context) {
    final locked = action.isLocked;
    final enabled = !locked && action.onTap != null && !action.busy;
    final filled = action.filled && enabled;
    final color = enabled
        ? (filled ? AppColors.onBrand : (action.color ?? AppColors.brandAccent))
        : AppColors.textHint;
    final tile = LookPress(child: Look.shadowed(radius: R.lg, child: Material(
      color: filled ? AppColors.brand : Look.materialFill(AppColors.card),
      borderRadius: BorderRadius.circular(Look.radius(R.lg)),
      child: InkWell(
        onTap: locked
            ? () => showNoPermission(context,
                action: true, message: action.unavailable)
            : (enabled ? action.onTap : null),
        borderRadius: BorderRadius.circular(Look.radius(R.lg)),
        child: Ink(
          decoration: Look.decor(BoxDecoration(
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: filled ? AppColors.brand : AppColors.controlBorder),
          ), shadow: false, inner: !filled),
          padding:
              const EdgeInsets.symmetric(vertical: Sp.md, horizontal: Sp.x6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 22,
                width: 22,
                child: locked
                    ? PermLockBadge(
                        child: Icon(action.icon, size: 22, color: color))
                    : action.busy
                        ? Padding(
                            padding: const EdgeInsets.all(2),
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: color,
                            ),
                          )
                        : Icon(action.icon, size: 22, color: color),
              ),
              const SizedBox(height: Sp.sm),
              Text(
                action.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: AppType.muted(
                  color: enabled
                      ? (filled ? AppColors.onBrand : AppColors.textBody)
                      : AppColors.textHint,
                ),
              ),
            ],
          ),
        ),
      ),
    )));
    if (!locked) return tile;
    return Semantics(
      button: true,
      label: _lockedLabel(action),
      excludeSemantics: true,
      child: tile,
    );
  }
}

/// اسم الإجراء المقفل لقارئ الشاشة: «حذف — مقفل»، أو بسبب المزوّد
/// «حذف — ايرث لنك لا تسمح بحذف المشترك».
String _lockedLabel(SubAction a) => a.unavailable == null
    ? 'locked.a11y'.tr(args: [a.label])
    : '${a.label} — ${a.unavailable}';

/// ═══════════════ زرّ الإجراء الأساسي أسفل الصفحة ═══════════════
///
/// المخطّط يسمّي هذا القسم «danger zone» لكنّه فعليّاً الإجراء الأهمّ:
/// زرّ ممتلئ بالبراند بارتفاع 50 و r17 — «تجديد الاشتراك».
class SubscriberPrimaryAction extends StatelessWidget {
  const SubscriberPrimaryAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.busy = false,
    this.locked = false,
    this.lockedMessage,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool busy;

  /// بلا مفتاح التفعيل: يفقد تعبئته ويحمل قفلاً، ونقرته رسالة القفل.
  final bool locked;

  /// سبب القفل غير الصلاحيّة (٩ نوفمبر — «كل الصفحات» للموظّف: صفحةٌ كتابتها من «صفحاتي») مكان «اطلبها من مديرك».
  final String? lockedMessage;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final enabled = !locked && onTap != null && !busy;
    final button = SizedBox(
      height: H.button,
      child: Material(
        color: enabled ? AppColors.brand : AppColors.surfaceDisabled,
        borderRadius: BorderRadius.circular(R.button),
        child: InkWell(
          onTap: locked
              ? () => showNoPermission(context, action: true, message: lockedMessage)
              : (enabled ? onTap : null),
          borderRadius: BorderRadius.circular(R.button),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (locked)
                  Icon(LucideIcons.lock300, size: 20, color: AppColors.textHint)
                else if (busy)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.onBrand,
                    ),
                  )
                else
                  Icon(icon,
                      size: 20,
                      color: enabled ? AppColors.onBrand : AppColors.textHint),
                const SizedBox(width: Sp.sm),
                Text(
                  label,
                  style: AppType.button(
                    color: enabled ? AppColors.onBrand : AppColors.textHint,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!locked) return button;
    return Semantics(
      button: true,
      label: 'locked.a11y'.tr(args: [label]),
      excludeSemantics: true,
      child: button,
    );
  }
}

/// ═══════════════ شيت «إجراءات أخرى» ═══════════════
///
/// المخطّط: سطح أبيض r30 أعلى · مقبض 42×4 · رأس (عنوان 16/w700 +
/// المعرّف 11.5 ltr) وزرّ إغلاق دائري 32 · ثمّ المجموعات: تسمية
/// 11/w600 خافتة فوق حاوية `surfaceSheet` r16 بحدّ خفيف تحمل الصفوف.
///
/// الشيت قابل للتمرير: المجموعات قد تتجاوز ارتفاع الشاشة حين تكون كلّ
/// الصلاحيّات مفتوحة (18 إجراءً).
Future<void> showMoreActionsSheet(
  BuildContext context, {
  required String subtitle,
  required List<SubActionGroup> groups,
}) {
  return showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (ctx) => _MoreActionsSheet(subtitle: subtitle, groups: groups),
  );
}

class _MoreActionsSheet extends StatelessWidget {
  const _MoreActionsSheet({required this.subtitle, required this.groups});
  final String subtitle;
  final List<SubActionGroup> groups;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final live = groups.where((g) => g.items.isNotEmpty).toList();
    return DesignSheet(
      header: SheetHeaderBar(
        icon: Icons.more_horiz_rounded,
        title: tl('إجراءات أخرى'),
        subtitle: subtitle,
        subtitleLtr: true,
        onClose: () => Navigator.of(context).pop(),
      ),
      maxHeightFactor: 0.88,
      scrollable: false,
      bodyPadding: EdgeInsets.zero,
      body: ListView.separated(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.lg, Sp.xl, Sp.xxl),
        itemCount: live.length,
        separatorBuilder: (_, __) => const SizedBox(height: Sp.md),
        itemBuilder: (_, i) => _Group(group: live[i]),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.group});
  final SubActionGroup group;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: Sp.xs, bottom: Sp.sm),
          child: Text(group.label,
              style: AppType.pillLabel().copyWith(letterSpacing: 0)),
        ),
        Container(
          decoration: BoxDecoration(
            color: AppColors.surfaceSheet,
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: AppColors.dividerStrong),
          ),
          padding:
              const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.xxs),
          child: Column(
            children: [
              for (var i = 0; i < group.items.length; i++) ...[
                if (i > 0) Divider(height: 1, color: AppColors.divider),
                _ActionRow(key: group.items[i].key, action: group.items[i]),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({super.key, required this.action});
  final SubAction action;

  @override
  Widget build(BuildContext context) {
    final locked = action.isLocked;
    final enabled = !locked && action.onTap != null && !action.busy;
    final color =
        enabled ? (action.color ?? AppColors.textBody) : AppColors.textHint;
    final row = InkWell(
      // المقفل لا يغلق الشيت: الرسالة تطفو فوقه ويبقى المدير في مكانه.
      onTap: locked
          ? () => showNoPermission(context,
              action: true, message: action.unavailable)
          : enabled
          ? () {
              // نغلق الشيت أوّلاً ثمّ ننفّذ — كلّ إجراء تقريباً يفتح شيتاً
              // آخر، وتركُ هذا مفتوحاً تحته يُنتج طبقتَي scrim.
              Navigator.of(context).pop();
              action.onTap!();
            }
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(
          children: [
            SizedBox(
              width: 19,
              height: 19,
              child: !locked && action.busy
                  ? Padding(
                      padding: const EdgeInsets.all(1.5),
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: color),
                    )
                  : Icon(action.icon, size: 19, color: color),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Text(
                action.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.input(color: color)
                    .copyWith(fontWeight: FontWeight.w500),
              ),
            ),
            if (!locked && (action.meta ?? '').isNotEmpty) ...[
              const SizedBox(width: Sp.sm),
              Text(
                action.meta!,
                style: AppType.muted(color: AppColors.textHint),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const SizedBox(width: Sp.x6),
            if (locked)
              const PermLockIcon(size: 14)
            else
              Icon(Icons.chevron_left_rounded,
                  size: 17, color: AppColors.borderStrong),
          ],
        ),
      ),
    );
    if (!locked) return row;
    return Semantics(
      button: true,
      label: _lockedLabel(action),
      excludeSemantics: true,
      child: row,
    );
  }
}
