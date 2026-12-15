import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/widgets/design_sheet.dart';
import '../../../services/subscriber_usage_store.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../services/employee_visibility.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'subscriber_card_mode.dart';

enum SortField {
  username,
  firstname,
  profileName,
  phone,
  expiration,
  remainingDays,
  notes,
  // «أيّام الدين» (٣٠ أكتوبر): منذ متى آخر دين — تنازليّاً الأقدم أوّلاً، ومن بلا عمرٍ أسفلَ بالاتّجاهين.
  debtAge,
  parentUsername,
  sessionTime, // for the 'متصل' filter — recent connects first when asc

  // ── مقاييس الأجهزة ──
  //
  // 🐛 أُعيدت 2026-08-31. حُذفت في d3f443b مع شريط شرائح الفرز بحجّة
  // أنّ «شيت ترتيب القائمة يغطّي الحاجة» — ولم يكن يغطّيها: الشريط
  // ذهب ولم يصل شيء إلى الشيت، فضاع الفرز بالإشارة والبور كلّيّاً.
  //
  // المستخدم طلب حذف **الشريط** لا الوظيفة، وهذا موضعها الصحيح.
  /// استهلاك اليوم — يأتي مجّاناً في صفّ المشترك
  /// (`daily_traffic_details`) فلا يكلّف نداءً. وهو أنفع فرز يوميّ:
  /// يُظهر فوراً مَن يشرب سعة البرج.
  dailyTraffic,

  /// استهلاك الشهر (٨ نوفمبر — المالك: «حسب الاستهلاك الشهري واليوم تصاعدي وتنازلي») — لا يأتي في صفّ المشترك: يُجلب لصفوف
  /// القائمة كلّها عند اختياره (SubscriberUsageStore.ensureFor)، ومن لم يُقرأ استهلاكه أسفل القائمة بالاتّجاهين.
  monthlyTraffic,

  deviceRx, // قوّة الاستقبال الضوئي (ONT) — سالبة، الأقرب للصفر أقوى
  deviceTemp, // حرارة الـONU — موجبة، الأعلى أخطر (طلب المستخدم 2026-10-01)
  deviceSignal, // إشارة اللاسلكي (UBNT) — سالبة كذلك
  deviceCcq, // جودة الاتصال — موجبة، الأعلى أفضل
  deviceLan, // سرعة منفذ LAN — موجبة، والمفصول -1 فيغوص دائماً
}

enum SortDirection { asc, desc }

// النصوص هنا مفاتيح ترجمة — تُترجم عند الاستخدام.
const _fieldDefs = <(SortField, String, IconData)>[
  (SortField.username, 'sort.username', LucideIcons.user300),
  (SortField.firstname, 'sort.firstname', LucideIcons.badgeCheck300),
  (SortField.profileName, 'sort.package', LucideIcons.package300),
  (SortField.phone, 'sort.phone', LucideIcons.phone300),
  (SortField.expiration, 'sort.expiration', LucideIcons.calendar300),
  (SortField.remainingDays, 'sort.remaining_days', LucideIcons.clock300),
  (SortField.sessionTime, 'sort.session_time', LucideIcons.timer300),
  (SortField.notes, 'sort.debts', LucideIcons.wallet300),
  (SortField.debtAge, 'sort.debt_age', LucideIcons.clock3300),
  (SortField.parentUsername, 'sort.parent', LucideIcons.userCog300),
  (SortField.dailyTraffic, 'sort.daily_traffic', LucideIcons.activity300),
  (SortField.monthlyTraffic, 'sort.monthly_traffic', LucideIcons.calendarRange300),
  (SortField.deviceRx, 'sort.device_rx', LucideIcons.zap300),
  (SortField.deviceTemp, 'sort.device_temp', LucideIcons.thermometer300),
  (SortField.deviceSignal, 'sort.device_signal', LucideIcons.wifi300),
  (SortField.deviceCcq, 'sort.device_ccq', LucideIcons.gauge300),
  (SortField.deviceLan, 'sort.device_lan', LucideIcons.cable300),
];

/// «ما يراه الموظّف» (٢٣ نوفمبر): لا ترتيب بصنفٍ أخفاه المدير عن الموظّف — كالموقع («ولا ترتيب بالدين»).
bool sortFieldSeen(SortField f) => switch (f) {
      SortField.username => Sees.usernames,
      SortField.phone => Sees.phones,
      SortField.notes || SortField.debtAge => Sees.debts,
      _ => true,
    };

/// حقول الفرز بترتيب الورقة — لقائمة الترتيب المنسدلة على الحاسبة.
List<SortField> get sortFieldOptions => [for (final d in _fieldDefs) if (sortFieldSeen(d.$1)) d.$1];

/// تسمية حقل الفرز المترجَمة — يستعملها شريط النتيجة أعلى القائمة
/// ليعرض «الأيام المتبقية» بجانب سهم الاتجاه (مطابق للمخطّط).
String sortFieldLabel(SortField f) {
  for (final d in _fieldDefs) {
    if (d.$1 == f) return d.$2.tr();
  }
  return '';
}

Future<({SortField field, SortDirection direction})?> showSortSheet(
  BuildContext context, {
  required SortField currentField,
  required SortDirection currentDirection,
}) {
  return showAppSheet<({SortField field, SortDirection direction})>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    builder: (_) => _SortSheet(
      currentField: currentField,
      currentDirection: currentDirection,
    ),
  );
}

class _SortSheet extends StatefulWidget {
  const _SortSheet({
    required this.currentField,
    required this.currentDirection,
  });
  final SortField currentField;
  final SortDirection currentDirection;

  @override
  State<_SortSheet> createState() => _SortSheetState();
}

class _SortSheetState extends State<_SortSheet> {
  late SortField _field = widget.currentField;
  late SortDirection _direction = widget.currentDirection;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.arrowDownUp300,
        title: 'sort.title'.tr(),
        subtitle: '',
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: 'common.apply'.tr(),
        icon: LucideIcons.check300,
        onPressed: () =>
            Navigator.of(context).pop((field: _field, direction: _direction)),
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: Sp.md),
          // Direction picker
          Row(
            children: [
              Expanded(
                child: _DirBtn(
                  label: 'sort.asc'.tr(),
                  icon: LucideIcons.arrowUp300,
                  selected: _direction == SortDirection.asc,
                  onTap: () => setState(() => _direction = SortDirection.asc),
                ),
              ),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: _DirBtn(
                  label: 'sort.desc'.tr(),
                  icon: LucideIcons.arrowDown300,
                  selected: _direction == SortDirection.desc,
                  onTap: () => setState(() => _direction = SortDirection.desc),
                ),
              ),
            ],
          ),
          const SizedBox(height: Sp.md),
          // Field grid
          Wrap(
            spacing: Sp.sm,
            runSpacing: Sp.sm,
            children: [
              for (final d in _fieldDefs.where((d) => sortFieldSeen(d.$1)))
                _FieldChip(
                  label: d.$2.tr(),
                  icon: d.$3,
                  selected: _field == d.$1,
                  onTap: () => setState(() => _field = d.$1),
                ),
            ],
          ),
          const SizedBox(height: Sp.lg),
          // «عرض المشتركين» (مقترح ١٥ ديسمبر): شكل القائمة — يسري فوراً كـ«عرض الاستهلاك» ويُحفظ للجهاز (وبالإعدادات أيضاً).
          Text(tl('شكل القائمة'),
              style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: Sp.sm),
          ValueListenableBuilder<SubscriberCardMode>(
            valueListenable: SubscriberCardModePref.mode,
            builder: (_, m, __) => Row(
              children: [
                for (final x in SubscriberCardMode.values) ...[
                  if (x != SubscriberCardMode.card) const SizedBox(width: Sp.sm),
                  Expanded(
                    child: _DirBtn(
                      key: ValueKey('sort-card-mode-${x.name}'),
                      label: switch (x) {
                        SubscriberCardMode.card => tl('الكارت'),
                        SubscriberCardMode.medium => tl('متوسط'),
                        SubscriberCardMode.compact => tl('مختصر'),
                      },
                      icon: switch (x) {
                        SubscriberCardMode.card => LucideIcons.stretchHorizontal300,
                        SubscriberCardMode.medium => LucideIcons.rows3300,
                        SubscriberCardMode.compact => LucideIcons.layoutList300,
                      },
                      selected: m == x,
                      onTap: () => SubscriberCardModePref.set(x),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: Sp.md),
          // «عرض الاستهلاك» — يسري فوراً (لا ينتظر «تطبيق»)، ويُحفظ للجهاز.
          ValueListenableBuilder<bool>(
            valueListenable: UsagePrefs.enabled,
            builder: (_, on, __) => _UsageToggle(
              on: on,
              onChanged: UsagePrefs.setEnabled,
            ),
          ),
        ],
      ),
    );
  }
}

class _DirBtn extends StatelessWidget {
  const _DirBtn({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final color = selected ? AppColors.brand : AppColors.textMid;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(R.md),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: Sp.md),
        decoration: BoxDecoration(
          color: selected ? AppColors.brandSoftBg : AppColors.surfaceInput,
          borderRadius: BorderRadius.circular(R.md),
          border: Border.all(
            color: selected ? AppColors.brand : AppColors.controlBorder,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: color, size: 16),
            const SizedBox(width: 6),
            Text(label,
                style: AppType.label(color: color).copyWith(
                  fontSize: 13, // Body tier — primary picker action
                  fontWeight: FontWeight.w700,
                )),
          ],
        ),
      ),
    );
  }
}

class _FieldChip extends StatelessWidget {
  const _FieldChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final color = selected ? AppColors.onBrand : AppColors.textMid;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(R.pill),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.brand : AppColors.surfaceInput,
          borderRadius: BorderRadius.circular(R.pill),
          border: Border.all(
            color: selected ? AppColors.brand : AppColors.controlBorder,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 13),
            const SizedBox(width: 6),
            Text(label,
                style: AppType.muted(color: color).copyWith(
                  fontSize: 12.5, // Card title tier
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                )),
          ],
        ),
      ),
    );
  }
}

class _UsageToggle extends StatelessWidget {
  const _UsageToggle({required this.on, required this.onChanged});
  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return InkWell(
      onTap: () => onChanged(!on),
      borderRadius: BorderRadius.circular(R.md),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
        decoration: BoxDecoration(
          color: on ? AppColors.brandSoftBg : AppColors.surfaceInput,
          borderRadius: BorderRadius.circular(R.md),
          border: Border.all(color: on ? AppColors.brand : AppColors.controlBorder),
        ),
        child: Row(
          children: [
            Icon(LucideIcons.chartColumn300,
                size: 16, color: on ? AppColors.brand : AppColors.textMid),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(tl('عرض الاستهلاك'),
                      style: AppType.label(color: AppColors.textHi)
                          .copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(tl('اليوم والشهر تحت كلّ مشترك'),
                      style: AppType.micro(color: AppColors.textMid)),
                ],
              ),
            ),
            Switch.adaptive(
              value: on,
              onChanged: onChanged,
              activeTrackColor: AppColors.brand,
            ),
          ],
        ),
      ),
    );
  }
}
