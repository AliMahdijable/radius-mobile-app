import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/app_status_api.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../widgets/app_status.dart';
import '../../desktop/desk_widgets.dart';
import 'fiber_filters.dart';
import 'sort_sheet.dart';
import 'subscriber_columns_menu.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// رأس قائمة المشتركين على الحاسبة بلغة الموقع (/v2): العنوان الكبير وعدده يميناً و«مشترك جديد»
/// والتحديث يساراً، ثمّ صفّ الفلاتر — البحث، المدير، الباقة، الترتيب واتّجاهه، فحص الأجهزة — كلّها
/// قوائمُ منسدلة في مكانها بدل أوراقٍ تصعد من أسفل شاشةٍ عريضة.
class SubscribersDesktopHeader extends StatelessWidget {
  const SubscribersDesktopHeader({
    super.key,
    required this.title,
    required this.subtitle,
    required this.searchController,
    required this.managers,
    required this.manager,
    required this.onManager,
    required this.packages,
    required this.package,
    required this.onPackage,
    required this.sortField,
    required this.descending,
    required this.onSortField,
    required this.onToggleDirection,
    required this.refreshing,
    required this.onRefresh,
    required this.probing,
    required this.onScanDevices,
    required this.onAdd,
    required this.addLocked,
    this.addLabel,
    this.fiber,
    this.app,
    this.single = false,
  });

  final String title;
  /// null = بلا سطر (موظّفٌ أخفى عنه مديره أعداد المشتركين).
  final Widget? subtitle;
  final TextEditingController searchController;

  /// المدراء والباقات: أكثر من واحدٍ بكلّ قائمة (٢ ديسمبر) — الفارغ = الكلّ؛ [single] (الحساب الكبير) = واحدٌ يستبدل ما قبله.
  final List<String> managers;
  final Set<String> manager;
  final ValueChanged<Set<String>> onManager;

  final List<String> packages;
  final Set<String> package;
  final ValueChanged<Set<String>> onPackage;
  final bool single;

  final SortField sortField;
  final bool descending;
  final ValueChanged<SortField> onSortField;
  final VoidCallback onToggleDirection;

  final bool refreshing;
  final VoidCallback onRefresh;

  final bool probing;
  final VoidCallback? onScanDevices;

  /// null = لا إضافة لهذا الحساب أصلاً (الزرّ يختفي)؛ [addLocked] = بمكانه مقفلاً.
  final VoidCallback? onAdd;
  final bool addLocked;

  /// نصّ زرّ الإضافة — بـ«كل الشركات» يسمّي الشركة التي يُضاف إليها (المفتوحة)؛ null ⇒ «مشترك جديد».
  final String? addLabel;

  /// ساس الوطني: «المنطقة / FDT / FAT» بصفٍّ تحت الفلاتر — null لغيره (لا صفّ).
  final DesktopFiberFilters? fiber;

  /// «حالة تطبيق المشترك» (١١ ديسمبر — كان شريطاً فوق القائمة): قائمةٌ منسدلة بجانب المدير والباقة — null ⇒ لا قائمة.
  final DesktopAppFilter? app;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DeskPageHeader(
          title: title,
          subtitle: subtitle,
          actions: [
            DeskIconButton(
              icon: LucideIcons.refreshCw300,
              tooltip: 'desktop.refresh'.tr(),
              busy: refreshing,
              onTap: refreshing ? null : onRefresh,
            ),
            if (onAdd != null)
              DeskPrimaryButton(
                icon: LucideIcons.userPlus300,
                label: addLabel ?? 'desktop.new_subscriber'.tr(),
                locked: addLocked,
                onTap: onAdd!,
              ),
          ],
        ),
        const SizedBox(height: Sp.lg),
        // صفٌّ واحد حين يتّسع، وإلّا البحث سطرٌ والقوائم تحته بعرضه (لوحة التفاصيل مفتوحة).
        LayoutBuilder(builder: (context, c) {
          final narrow = c.maxWidth < 1080;
          Widget fit(double width, Widget child) =>
              narrow ? Expanded(child: child) : SizedBox(width: width, child: child);
          final filters = <Widget>[
            if (managers.isNotEmpty)
              fit(
                190,
                _MultiDropdown(
                  icon: LucideIcons.userCog300,
                  allLabel: 'desktop.all_managers'.tr(),
                  selected: manager,
                  items: managers,
                  single: single,
                  onChanged: onManager,
                ),
              ),
            if (packages.isNotEmpty)
              fit(
                190,
                _MultiDropdown(
                  icon: LucideIcons.package300,
                  allLabel: 'desktop.all_packages'.tr(),
                  selected: package,
                  items: packages,
                  single: single,
                  onChanged: onPackage,
                ),
              ),
            if (app != null)
              fit(
                190,
                _Dropdown<AppState?>(
                  key: const ValueKey('desk-app-filter'),
                  icon: LucideIcons.smartphone300,
                  label: app!.value == null ? tl('تطبيق MyServices') : tl('تطبيق: {0}', [appStateLabel(app!.value!)]),
                  active: app!.value != null,
                  value: app!.value,
                  items: [
                    (null, tl('كلّ المشتركين')),
                    for (final s in AppState.values) (s, '${appStateLabel(s)} (${app!.counts[s] ?? 0})'),
                  ],
                  onSelected: app!.onChanged,
                ),
              ),
            fit(
              200,
              _Dropdown<SortField>(
                icon: LucideIcons.arrowUpDown300,
                label: sortFieldLabel(sortField),
                active: false,
                value: sortField,
                items: [for (final f in sortFieldOptions) (f, sortFieldLabel(f))],
                onSelected: onSortField,
              ),
            ),
            DeskIconButton(
              icon: descending ? LucideIcons.arrowDown300 : LucideIcons.arrowUp300,
              tooltip: (descending ? 'desktop.sort_desc' : 'desktop.sort_asc').tr(),
              onTap: onToggleDirection,
            ),
            DeskIconButton(
              icon: LucideIcons.radar300,
              tooltip: 'desktop.scan_devices'.tr(),
              busy: probing,
              onTap: onScanDevices,
            ),
            const SubscriberColumnsButton(),
          ];
          List<Widget> spaced(List<Widget> items) => [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0) const SizedBox(width: Sp.sm),
                  items[i],
                ],
              ];
          final search = _SearchField(controller: searchController);
          if (!narrow) {
            return Row(children: spaced([Expanded(child: search), ...filters]));
          }
          return Column(
            children: [
              search,
              const SizedBox(height: Sp.sm),
              Row(children: spaced(filters)),
            ],
          );
        }),
        if (fiber != null) ...[
          const SizedBox(height: Sp.sm),
          _FiberRow(fiber: fiber!),
        ],
      ],
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(R.md),
      borderSide: BorderSide(color: AppColors.border),
    );
    return SizedBox(
      height: 44,
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, v, _) => TextField(
          controller: controller,
          textAlignVertical: TextAlignVertical.center,
          style: AppType.body(color: AppColors.textHi).copyWith(fontSize: 14),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: AppColors.surface,
            hintText: 'desktop.search_subscribers'.tr(),
            hintStyle: AppType.body(color: AppColors.textLow).copyWith(fontSize: 14),
            prefixIcon: Icon(LucideIcons.search300, size: 18, color: AppColors.textMid),
            suffixIcon: v.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'common.clear'.tr(),
                    icon: Icon(LucideIcons.x300, size: 16, color: AppColors.textMid),
                    onPressed: controller.clear,
                  ),
            contentPadding: const EdgeInsets.symmetric(horizontal: Sp.md),
            border: border,
            enabledBorder: border,
            focusedBorder: border.copyWith(
              borderSide: BorderSide(color: AppColors.brand, width: 1.5),
            ),
          ),
        ),
      ),
    );
  }
}

/// زرٌّ بإطار يفتح قائمةً منسدلة تحته (المدير، الباقة، الترتيب).
class _Dropdown<T> extends StatelessWidget {
  const _Dropdown({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.value,
    required this.items,
    required this.onSelected,
  });

  final IconData icon;
  final String label;
  final bool active;
  final T value;
  final List<(T, String)> items;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final fg = active ? AppColors.brandOnSoft : AppColors.textHi;
    return SizedBox(
      height: 44,
      child: PopupMenuButton<int>(
        tooltip: '',
        position: PopupMenuPosition.under,
        offset: const Offset(0, 6),
        color: AppColors.surface,
        constraints: const BoxConstraints(minWidth: 200, maxWidth: 320, maxHeight: 420),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(R.md),
          side: BorderSide(color: AppColors.border),
        ),
        onSelected: (i) => onSelected(items[i].$1),
        itemBuilder: (_) => [
          for (var i = 0; i < items.length; i++)
            PopupMenuItem<int>(
              value: i,
              height: 40,
              child: Row(
                children: [
                  SizedBox(
                    width: 22,
                    child: items[i].$1 == value
                        ? Icon(LucideIcons.check300, size: 16, color: AppColors.brandAccent)
                        : null,
                  ),
                  Expanded(
                    child: Text(
                      items[i].$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.body(color: AppColors.textHi).copyWith(
                        fontSize: 14,
                        fontWeight: items[i].$1 == value ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md),
          decoration: Look.decor(BoxDecoration(
            color: active ? AppColors.brandSoftBg : AppColors.surface,
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: active ? AppColors.brandSoftBorder : AppColors.border),
          )),
          child: Row(
            children: [
              Icon(icon, size: 17, color: active ? AppColors.brandAccent : AppColors.textMid),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.body(color: fg).copyWith(fontSize: 14, fontWeight: FontWeight.w600),
                ),
              ),
              Icon(LucideIcons.chevronDown300, size: 16, color: AppColors.textMid),
            ],
          ),
        ),
      ),
    );
  }
}

/// المدراء/الباقات بالحاسبة (٢ ديسمبر — «اكثر من مدير… اكثر من باقة»): القائمة تبقى مفتوحة وكلّ بندٍ يُختار ويُلغى بنقرة
/// (والقائمة خلفها تتحدّث فوراً)، و«الكل» تمسح وتُغلق. [single] (الحساب الكبير) = البند يستبدل ويُغلق كما كان.
/// العنوان: «الكل»، أو الاسم، أو «الاسم +N».
class _MultiDropdown extends StatelessWidget {
  const _MultiDropdown({
    required this.icon,
    required this.allLabel,
    required this.selected,
    required this.items,
    required this.onChanged,
    this.single = false,
  });

  final IconData icon;
  final String allLabel;
  final Set<String> selected;
  final List<String> items;
  final ValueChanged<Set<String>> onChanged;
  final bool single;

  String get _label => selected.isEmpty
      ? allLabel
      : selected.length == 1
          ? selected.first
          : '${selected.first} +${selected.length - 1}';

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final active = selected.isNotEmpty;
    final fg = active ? AppColors.brandOnSoft : AppColors.textHi;
    return SizedBox(
      height: 44,
      child: PopupMenuButton<int>(
        tooltip: '',
        position: PopupMenuPosition.under,
        offset: const Offset(0, 6),
        color: AppColors.surface,
        constraints: const BoxConstraints(minWidth: 200, maxWidth: 320, maxHeight: 420),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(R.md),
          side: BorderSide(color: AppColors.border),
        ),
        // يُغلق: «الكل» (-1) أو بندٌ في وضع الواحد
        onSelected: (i) => onChanged(i < 0 ? <String>{} : {items[i]}),
        itemBuilder: (_) {
          final sel = ValueNotifier<Set<String>>({...selected});
          return [
            _CheckEntry(label: allLabel, sel: sel, isOn: (s) => s.isEmpty, popValue: -1),
            for (var i = 0; i < items.length; i++)
              single
                  ? _CheckEntry(label: items[i], sel: sel, isOn: (s) => s.contains(items[i]), popValue: i)
                  : _CheckEntry(
                      label: items[i],
                      sel: sel,
                      box: true,
                      isOn: (s) => s.contains(items[i]),
                      onTap: () {
                        final next = {...sel.value};
                        if (!next.remove(items[i])) next.add(items[i]);
                        sel.value = next;
                        onChanged(next);
                      },
                    ),
          ];
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md),
          decoration: Look.decor(BoxDecoration(
            color: active ? AppColors.brandSoftBg : AppColors.surface,
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: active ? AppColors.brandSoftBorder : AppColors.border),
          )),
          child: Row(
            children: [
              Icon(icon, size: 17, color: active ? AppColors.brandAccent : AppColors.textMid),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Text(
                  _label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.body(color: fg).copyWith(fontSize: 14, fontWeight: FontWeight.w600),
                ),
              ),
              Icon(LucideIcons.chevronDown300, size: 16, color: AppColors.textMid),
            ],
          ),
        ),
      ),
    );
  }
}

/// بندٌ في قائمة [_MultiDropdown] يتبع الاختيار الحيّ ([sel]) والقائمة مفتوحة: [box] مربّع اختيار (المتعدّد) وإلّا علامة ✓.
/// [popValue] يُغلق القائمة بقيمته («الكل» ووضع الواحد)، وإلّا [onTap] والقائمة باقية.
class _CheckEntry extends PopupMenuEntry<int> {
  const _CheckEntry({
    required this.label,
    required this.sel,
    required this.isOn,
    this.box = false,
    this.popValue,
    this.onTap,
  });

  final String label;
  final ValueNotifier<Set<String>> sel;
  final bool Function(Set<String>) isOn;
  final bool box;
  final int? popValue;
  final VoidCallback? onTap;

  @override
  double get height => 40;

  @override
  bool represents(int? value) => popValue != null && value == popValue;

  @override
  State<_CheckEntry> createState() => _CheckEntryState();
}

class _CheckEntryState extends State<_CheckEntry> {
  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ValueListenableBuilder<Set<String>>(
      valueListenable: widget.sel,
      builder: (context, s, _) {
        final on = widget.isOn(s);
        return InkWell(
          onTap: () => widget.popValue != null ? Navigator.pop(context, widget.popValue) : widget.onTap?.call(),
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  child: widget.box
                      ? Icon(on ? LucideIcons.squareCheck300 : LucideIcons.square300,
                          size: 16, color: on ? AppColors.brandAccent : AppColors.textMid)
                      : (on ? Icon(LucideIcons.check300, size: 16, color: AppColors.brandAccent) : null),
                ),
                Expanded(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.body(color: AppColors.textHi).copyWith(
                      fontSize: 14,
                      fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// ساس الوطني: الخيارات والقيمة وما يُستدعى عند التغيير (الشاشة تملك الحال).
/// «تطبيق MyServices» بالحاسبة: عدد كلّ حال، والمختار (null = الكل)، والتغيير.
class DesktopAppFilter {
  const DesktopAppFilter({required this.counts, required this.value, required this.onChanged});

  final Map<AppState, int> counts;
  final AppState? value;
  final ValueChanged<AppState?> onChanged;
}

class DesktopFiberFilters {
  const DesktopFiberFilters({required this.options, required this.value, required this.onChanged});

  final FiberOptions options;
  final FiberFilter value;
  final ValueChanged<FiberFilter> onChanged;
}

/// «المنطقة» و«FDT» و«FAT» — قوائم منسدلة كالمدير والباقة، كلٌّ بخياراته تحت ما اختير فوقه.
class _FiberRow extends StatelessWidget {
  const _FiberRow({required this.fiber});

  final DesktopFiberFilters fiber;

  @override
  Widget build(BuildContext context) {
    final o = fiber.options;
    final v = fiber.value;
    Widget drop(IconData icon, String all, List<(String, int)> items, String? current, FiberFilter Function(String?) pick) =>
        Expanded(
          child: _Dropdown<String?>(
            icon: icon,
            label: current ?? all,
            active: current != null,
            value: current,
            items: [(null, all), for (final (k, n) in items) (k, '$k ($n)')],
            onSelected: (x) => fiber.onChanged(pick(x)),
          ),
        );
    return Row(
      children: [
        drop(LucideIcons.mapPin300, tl('كل المناطق'), o.zones, v.zone, v.withZone),
        const SizedBox(width: Sp.sm),
        drop(LucideIcons.network300, tl('كل FDT'), o.fdts, v.fdt, v.withFdt),
        const SizedBox(width: Sp.sm),
        drop(LucideIcons.box300, tl('كل FAT'), o.fats, v.fat, v.withFat),
      ],
    );
  }
}
