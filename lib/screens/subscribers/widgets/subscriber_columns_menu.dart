import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'filter_chips_bar.dart';
import 'subscriber_columns.dart';

/// التبويب المفتوح أو أعمدته تغيّرت — يُعاد رسم الزرّ والقائمة.
final Listenable _columnsOrCard = Listenable.merge([SubscriberColumnPrefs.layout, SubscriberColumnPrefs.card]);

/// زرّ «الأعمدة» في رأس قائمة المشتركين على الحاسبة: قائمةٌ تحته يُظهَر فيها كلّ عمودٍ ويُخفى
/// بمربّع، ويُسحب من مقبضه لأعلى أو أسفل فيتغيّر مكانه في الجدول فوراً — ويُحفظ على هذا الجهاز.
///
/// ١٧ ديسمبر: لكلّ تبويبٍ أعمدته ([SubscriberColumnPrefs.defaultsFor]) والقائمة تعدّل أعمدة التبويب المفتوح وحده. والعدّاد على
/// الزرّ = ما أخفاه الوكيل بنفسه: يظهر حين تختلف أعمدة التبويب عن افتراضه فقط (ما يخفيه التبويب بطبعه ليس تنبيهاً).
class SubscriberColumnsButton extends StatelessWidget {
  const SubscriberColumnsButton({super.key});

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return MenuAnchor(
      alignmentOffset: const Offset(0, 6),
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(AppColors.surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(Sp.sm)),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(R.md),
          side: BorderSide(color: AppColors.border),
        )),
      ),
      menuChildren: const [SubscriberColumnsEditor()],
      builder: (context, controller, _) => ListenableBuilder(
        listenable: _columnsOrCard,
        builder: (context, _) {
          final layout = SubscriberColumnPrefs.layout.value;
          final custom = !listEquals(layout, SubscriberColumnPrefs.defaultsFor(SubscriberColumnPrefs.card.value));
          final hidden = custom ? layout.where((e) => !e.$2 && e.$1.available).length : 0;
          return SizedBox(
            height: 44,
            child: OutlinedButton.icon(
              onPressed: () => controller.isOpen ? controller.close() : controller.open(),
              style: OutlinedButton.styleFrom(
                backgroundColor: AppColors.surface,
                foregroundColor: AppColors.textHi,
                side: BorderSide(color: AppColors.border),
                padding: const EdgeInsets.symmetric(horizontal: Sp.md),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md)),
                textStyle: AppType.label().copyWith(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              icon: const Icon(LucideIcons.columns3300, size: 17),
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('desktop.columns'.tr()),
                  if (hidden > 0) ...[
                    const SizedBox(width: 6),
                    _Count(hidden),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count(this.n);

  final int n;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: AppColors.warningSoftBg,
        borderRadius: BorderRadius.circular(R.pill),
      ),
      child: Text(
        '$n',
        style: AppType.micro(color: AppColors.warningOnSoft).copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// محتوى القائمة: أعمدة التبويب المفتوح بترتيبها، كلٌّ بمقبض سحبٍ ومربّع إظهار — والعنوان يسمّي التبويب.
class SubscriberColumnsEditor extends StatelessWidget {
  const SubscriberColumnsEditor({super.key});

  static const double _row = 42;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ListenableBuilder(
      listenable: _columnsOrCard,
      builder: (context, _) {
        final layout = SubscriberColumnPrefs.layout.value;
        final card = SubscriberColumnPrefs.card.value;
        final cols = layout.where((e) => e.$1.available).toList();
        return SizedBox(
          width: 290,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(Sp.sm, Sp.xs, Sp.sm, Sp.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tl('الأعمدة الظاهرة في «{0}»', [subscriberFilterLabel(card)]),
                        key: const ValueKey('subs-columns-title'),
                        style: AppType.label(color: AppColors.textHi)
                            .copyWith(fontSize: 14, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(tl('لكلّ تبويبٍ أعمدته، والتعديل هنا لا يمسّ غيره.'),
                        style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5)),
                    Text('desktop.columns_hint'.tr(),
                        style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5)),
                  ],
                ),
              ),
              SizedBox(
                height: cols.length * _row,
                child: ReorderableListView(
                  buildDefaultDragHandles: false,
                  padding: EdgeInsets.zero,
                  // قائمةٌ بطولها لا تتمرّر — لا تأخذ متحكّم التمرير الأوّل من الجدول تحتها (على المنصّات التي تورّثه).
                  primary: false,
                  physics: const NeverScrollableScrollPhysics(),
                  proxyDecorator: (child, _, __) => Look.shadowed(radius: R.sm, child: Material(
                    color: AppColors.card,
                    elevation: 6,
                    shadowColor: AppColors.scrim,
                    borderRadius: BorderRadius.circular(Look.radius(R.sm)),
                    child: child,
                  )),
                  onReorderItem: (from, to) {
                    final next = [...cols];
                    next.insert(to, next.removeAt(from));
                    // غير المتاح لهذا المزوّد يبقى في آخر القائمة المحفوظة كما هو.
                    SubscriberColumnPrefs.set([
                      ...next,
                      ...layout.where((e) => !e.$1.available),
                    ]);
                  },
                  children: [
                    for (var i = 0; i < cols.length; i++)
                      _ColumnRow(
                        key: ValueKey(cols[i].$1),
                        index: i,
                        col: cols[i].$1,
                        visible: cols[i].$2,
                        height: _row,
                        onToggle: () => SubscriberColumnPrefs.set([
                          for (final e in layout) e.$1 == cols[i].$1 ? (e.$1, !e.$2) : e,
                        ]),
                      ),
                  ],
                ),
              ),
              // لا عمود يسقط بعد اليوم: ما لا يتّسع يتمرّر أفقيّاً، وعرض كلّ عمودٍ يُسحب من حافّته في الرأس.
              Padding(
                padding: const EdgeInsets.fromLTRB(Sp.sm, Sp.sm, Sp.sm, 0),
                child: Row(
                  children: [
                    Icon(LucideIcons.moveHorizontal300, size: 14, color: AppColors.textMid),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'desktop.columns_resize_hint'.tr(),
                        style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: Sp.lg, color: AppColors.border),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: () => SubscriberColumnPrefs.set([
                      for (final e in layout) (e.$1, true),
                    ]),
                    icon: const Icon(LucideIcons.eye300, size: 16),
                    label: Text('desktop.show_all'.tr()),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: SubscriberColumnPrefs.isDefault ? null : SubscriberColumnPrefs.reset,
                    icon: const Icon(LucideIcons.rotateCcw300, size: 16),
                    label: Text('desktop.columns_reset'.tr()),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ColumnRow extends StatefulWidget {
  const _ColumnRow({
    super.key,
    required this.index,
    required this.col,
    required this.visible,
    required this.height,
    required this.onToggle,
  });

  final int index;
  final SubCol col;
  final bool visible;
  final double height;
  final VoidCallback onToggle;

  @override
  State<_ColumnRow> createState() => _ColumnRowState();
}

class _ColumnRowState extends State<_ColumnRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Container(
        height: widget.height,
        decoration: BoxDecoration(
          color: _hover ? AppColors.surfaceSunken : Colors.transparent,
          borderRadius: BorderRadius.circular(R.sm),
        ),
        child: Row(
          children: [
            ReorderableDragStartListener(
              index: widget.index,
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: SizedBox(
                  width: 32,
                  height: widget.height,
                  child: Icon(LucideIcons.gripVertical300, size: 16, color: AppColors.textLow),
                ),
              ),
            ),
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(R.sm),
                onTap: widget.onToggle,
                child: Row(
                  children: [
                    Checkbox(
                      value: widget.visible,
                      onChanged: (_) => widget.onToggle(),
                      activeColor: AppColors.brand,
                      visualDensity: VisualDensity.compact,
                    ),
                    Expanded(
                      child: Text(
                        widget.col.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.body(color: widget.visible ? AppColors.textHi : AppColors.textMid)
                            .copyWith(fontSize: 14, fontWeight: FontWeight.w500),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
