import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/i18n/tl.dart';
import '../../../models/network_device.dart';
import '../../../services/device_stats_cache.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../widgets/company_tag.dart';
import '../../../widgets/vpn_now_bar.dart';
import '../device_groups.dart';
import '../device_vitals.dart';
import '../device_web_logins.dart';
import '_grade.dart';
import 'device_big_card.dart';
import 'device_image.dart';
import 'device_ip_link.dart';

/// واجهة التصميم الثالث لقائمة الأجهزة (١٥ ديسمبر — المالك: «الثالث حلو، ابدي بيه لنسخة 216»): كارت «الشبكة الآن»، ورأس
/// المجموعة، وصفّ الجهاز بسطرين. المنطق في [device_groups.dart]؛ هنا الرسم وحده.
///
/// قواعد شاشات العمل: اللون للأرقام والحالة وحدها، علامة حالةٍ واحدة لكلّ صفّ (نقطةٌ على الصورة)، الرقم الأهمّ يساراً بأرقامٍ
/// جدوليّة، ولا نصّ يُقصّ — الصفّ يلتفّ، وتحت ٣٣٠ فعليّاً (٣٢٠ × ١٫٢) ينزل الرقم سطراً تحت الوصف.

const _tabular = [FontFeature.tabularFigures()];

/// كم تبقى قراءة الصفّ صالحةً للعرض — بعدها «زمن الردّ» لا رقمٌ قديم.
const kDeviceRowReadingTtl = Duration(minutes: 30);

BoxDecoration deviceGroupDecoration() => Look.decor(BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(R.lg),
      border: Border.all(color: AppColors.border),
    ));

/// تحت هذا العرض الفعليّ (العرض ÷ تكبير الخطّ) يصير الصفّ أعمدةً فوق بعضها.
bool _stackedFor(BuildContext context, double width) => width / MediaQuery.textScalerOf(context).scale(1) < 330;

Color _toneColor(DeviceKeyTone t) => switch (t) {
      DeviceKeyTone.down => AppColors.error,
      DeviceKeyTone.flapping => AppColors.warningOnSoft,
      DeviceKeyTone.dim => AppColors.textLow,
      DeviceKeyTone.normal => AppColors.textHi,
    };

Color _dotColor(NetworkDevice d) => switch (attentionOf(d)) {
      DeviceAttention.down => AppColors.error,
      DeviceAttention.flapping => AppColors.warning,
      DeviceAttention.ok => d.lastStatus == 'online' ? AppColors.success : AppColors.textLow,
    };

// ═══════════════════════════════ «الشبكة الآن» ═══════════════════════════════

/// من هذا العرض الفعليّ (العرض ÷ تكبير الخطّ) يصير الكارت سطرين: العنوان، ثمّ العدد والشريط والحبّات في صفٍّ واحد —
/// الحاسبة والشاشات العريضة (١٥ ديسمبر، المالك: «نعم نطبقهم» — الكارت نفسه على «بطاقات كبيرة» والحاسبة).
const kDevicesHealthWide = 720.0;

/// مرشّحٌ فعّال غير حبّتَي الحالة (المنطقة، النوع، «متّصل» من الورقة) — شريحةٌ بـ✕ في سطر الحبّات تُزال بنقرة، فيُرى
/// ما يُصفّي القائمة دون فتح الورقة (كانت شريحة المنطقة في الشريط القديم).
@immutable
class DevicesActiveFilter {
  const DevicesActiveFilter({required this.id, required this.label, this.dot, this.icon, required this.onRemove});

  /// `region` · `type` · `status` — مفتاح الشريحة `devices-health-active-<id>`.
  final String id;
  final String label;
  final Color? dot;
  final IconData? icon;
  final VoidCallback onRemove;
}

class DevicesHealthCard extends StatelessWidget {
  const DevicesHealthCard({
    super.key,
    required this.total,
    required this.up,
    required this.down,
    required this.flapping,
    this.mass,
    this.probedAgo,
    this.offlineSelected = false,
    this.flappingSelected = false,
    this.filterCount = 0,
    this.active = const [],
    this.refreshing = false,
    required this.onOffline,
    required this.onFlapping,
    required this.onFilter,
    required this.onRefresh,
  });

  /// [up] المتّصلة فعلاً (آخر فحص)، [down] المفصولة؛ الباقي لم يُفحص بعد (رماديّ).
  final int total, up, down, flapping;
  final MassOutage? mass;
  final String? probedAgo;
  final bool offlineSelected, flappingSelected, refreshing;

  /// مرشّحات غير الحبّتين (النوع، المنطقة، «متّصل») — تُكتب على «تصفية».
  final int filterCount;

  /// تلك المرشّحات نفسها شرائحَ تُزال — بعد «تصفية».
  final List<DevicesActiveFilter> active;
  final VoidCallback onOffline, onFlapping, onFilter, onRefresh;

  @override
  Widget build(BuildContext context) {
    final unknown = (total - up - down).clamp(0, total);
    // العنوان في أوّل السطر، ووقت الفحص وزرّ التحديث في آخره — كانا يقعان في منتصف الكارت (‏Expanded وFlexible يتقاسمان
    // العرض نصفين، فيبدأ الوقت بعد نصف العنوان).
    final head = Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Flexible(child: Text(tl('الشبكة الآن'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.textMid))),
      const SizedBox(width: Sp.sm),
      Flexible(
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (probedAgo != null) ...[
            Flexible(child: Text(probedAgo!, maxLines: 2, textAlign: TextAlign.end, style: AppType.muted(color: AppColors.textLow))),
            const SizedBox(width: 4),
          ],
          InkResponse(
            key: const ValueKey('devices-health-refresh'),
            onTap: refreshing ? null : onRefresh,
            radius: 20,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: refreshing
                  ? SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 1.6, color: AppColors.textMid))
                  : Icon(LucideIcons.refreshCw300, size: 16, color: AppColors.textMid, semanticLabel: tl('تحديث فوري')),
            ),
          ),
        ]),
      ),
    ]);
    final count = Text.rich(
      TextSpan(children: [
        TextSpan(text: '$up', style: AppType.statValue(color: AppColors.textHi).copyWith(fontSize: 30, fontFeatures: _tabular)),
        TextSpan(text: '  ${tl('من {0} تعمل', [total])}', style: AppType.cardTitle(color: AppColors.textMid)),
      ]),
      key: const ValueKey('devices-health-count'),
    );
    // النسبة الحقيقيّة: الأخضر للعاملة والأحمر للمفصولة (لا تدرّج ولا ألوانٌ أخرى)
    final bar = ClipRRect(
      key: const ValueKey('devices-health-bar'),
      borderRadius: BorderRadius.circular(R.pill),
      child: SizedBox(
        height: 6,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (up > 0) Expanded(flex: up, child: ColoredBox(color: AppColors.success)),
          if (up > 0 && down > 0) const SizedBox(width: 2),
          if (down > 0) Expanded(flex: down, child: ColoredBox(color: AppColors.error)),
          if (unknown > 0 && up + down > 0) const SizedBox(width: 2),
          if (unknown > 0) Expanded(flex: unknown, child: ColoredBox(color: AppColors.border)),
          if (total == 0) Expanded(child: ColoredBox(color: AppColors.border)),
        ]),
      ),
    );
    final massLine = mass == null
        ? null
        : Text(
            tl('{0} أجهزة انقطعت في الدقيقة نفسها {1}', [mass!.count, NetworkDeviceLabels.since(mass!.since) ?? '']),
            key: const ValueKey('devices-health-mass'),
            style: AppType.bodyBold(color: AppColors.error),
          );
    final pills = Wrap(spacing: Sp.sm, runSpacing: Sp.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (down > 0)
        _Pill(
          key: const ValueKey('devices-health-offline'),
          label: tl('{0} مفصولة', [down]),
          dot: AppColors.error,
          selected: offlineSelected,
          onTap: onOffline,
        ),
      if (flapping > 0)
        _Pill(
          key: const ValueKey('devices-health-flapping'),
          label: tl('{0} متقطّع', [flapping]),
          dot: AppColors.warning,
          selected: flappingSelected,
          onTap: onFlapping,
        ),
      if (down == 0 && flapping == 0 && total > 0 && up == total)
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(LucideIcons.circleCheck300, size: 16, color: AppColors.success),
          const SizedBox(width: 6),
          Text(tl('كلّ الأجهزة تعمل'), style: AppType.body(color: AppColors.textMid)),
        ]),
      _Pill(
        key: const ValueKey('devices-health-filter'),
        label: filterCount > 0 ? tl('تصفية · {0}', [filterCount]) : tl('تصفية'),
        icon: LucideIcons.slidersHorizontal300,
        selected: filterCount > 0,
        onTap: onFilter,
      ),
      for (final a in active)
        _Pill(
          key: ValueKey('devices-health-active-${a.id}'),
          label: a.label,
          dot: a.dot,
          icon: a.icon,
          soft: true,
          removable: true,
          onTap: a.onRemove,
        ),
    ]);
    return DecoratedBox(
      key: const ValueKey('devices-health-card'),
      decoration: deviceGroupDecoration(),
      child: Padding(
        padding: const EdgeInsets.all(Sp.lg),
        child: LayoutBuilder(builder: (context, c) {
          final wide = c.maxWidth / MediaQuery.textScalerOf(context).scale(1) >= kDevicesHealthWide;
          if (wide) {
            // الحاسبة: العدد ← الشريط بما بقي ← الحبّات — والحبّات لا تتجاوز نصف الكارت تقريباً (تلتفّ سطراً ثانياً إن كثرت).
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              head,
              const SizedBox(height: Sp.xs),
              Row(children: [
                count,
                const SizedBox(width: Sp.xl),
                Expanded(child: bar),
                const SizedBox(width: Sp.xl),
                ConstrainedBox(constraints: BoxConstraints(maxWidth: c.maxWidth * 0.55), child: pills),
              ]),
              if (massLine != null) ...[const SizedBox(height: Sp.sm), massLine],
            ]);
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            head,
            const SizedBox(height: Sp.xs),
            count,
            const SizedBox(height: Sp.md),
            bar,
            if (massLine != null) ...[const SizedBox(height: Sp.md), massLine],
            const SizedBox(height: Sp.md),
            pills,
          ]);
        }),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    super.key,
    required this.label,
    this.dot,
    this.icon,
    this.selected = false,
    this.soft = false,
    this.removable = false,
    required this.onTap,
  });
  final String label;
  final Color? dot;
  final IconData? icon;

  /// مختارة: تعبئة البراند. [soft]: مرشّحٌ فعّال — إبرازٌ خفيف لا يتنافس مع المختارة.
  final bool selected, soft;

  /// «✕» في الطرف — النقر يزيل المرشّح.
  final bool removable;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color bg, border, fg, glyph;
    if (selected) {
      bg = AppColors.brand;
      border = AppColors.brand;
      fg = AppColors.onBrand;
      glyph = AppColors.onBrand;
    } else if (soft) {
      bg = AppColors.brandSoftBg;
      border = AppColors.brandSoftBorder;
      fg = AppColors.brandOnSoft;
      glyph = AppColors.brandOnSoft;
    } else {
      bg = AppColors.surface;
      border = AppColors.controlBorder;
      fg = AppColors.textHi;
      glyph = AppColors.textMid;
    }
    Widget pill = Material(
      color: bg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md), side: BorderSide(color: border)),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(R.md),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 34),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (dot != null) ...[
                Container(width: 8, height: 8, decoration: BoxDecoration(color: selected ? AppColors.onBrand : dot, shape: BoxShape.circle)),
                const SizedBox(width: 6),
              ],
              if (icon != null) ...[
                Icon(icon, size: 15, color: glyph),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.bodyBold(color: fg).copyWith(fontFeatures: _tabular)),
              ),
              if (removable) ...[
                const SizedBox(width: 6),
                Icon(LucideIcons.x300, size: 14, color: glyph),
              ],
            ]),
          ),
        ),
      ),
    );
    if (removable) pill = Tooltip(message: tl('إزالة التصفية'), child: pill);
    return pill;
  }
}

// ═══════════════════════════════ رأس المجموعة ═══════════════════════════════

class DeviceGroupHeader extends StatelessWidget {
  const DeviceGroupHeader({super.key, required this.group, this.summary, required this.collapsed, required this.onToggle});
  final DeviceGroup group;
  final String? summary;
  final bool collapsed;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onToggle,
        borderRadius: BorderRadius.vertical(top: const Radius.circular(R.lg), bottom: collapsed ? const Radius.circular(R.lg) : Radius.zero),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(Sp.md, Sp.md, Sp.md, Sp.md),
          child: LayoutBuilder(builder: (context, c) {
            final stacked = _stackedFor(context, c.maxWidth);
            final title = Text.rich(
              TextSpan(children: [
                TextSpan(text: deviceGroupTitle(group.role), style: AppType.cardTitle(color: AppColors.textHi)),
                TextSpan(text: '  ${group.devices.length}', style: AppType.body(color: AppColors.textLow)),
                if (group.down > 0) TextSpan(text: '  · ${tl('{0} مفصول', [group.down])}', style: AppType.body(color: AppColors.error)),
              ]),
            );
            final sum = summary == null
                ? null
                : Text(summary!, style: AppType.body(color: AppColors.textMid).copyWith(fontFeatures: _tabular));
            final chev = AnimatedRotation(
              turns: collapsed ? 0.25 : 0,
              duration: const Duration(milliseconds: 150),
              child: Icon(LucideIcons.chevronDown300, size: 16, color: AppColors.textLow),
            );
            final icon = Icon(group.role.icon, size: 16, color: AppColors.textMid);
            if (stacked) {
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [icon, const SizedBox(width: Sp.sm), Expanded(child: title), const SizedBox(width: Sp.sm), chev]),
                if (sum != null) ...[const SizedBox(height: 4), sum],
              ]);
            }
            return Row(children: [
              icon,
              const SizedBox(width: Sp.sm),
              Expanded(child: title),
              if (sum != null) ...[const SizedBox(width: Sp.sm), Flexible(child: sum)],
              const SizedBox(width: Sp.sm),
              chev,
            ]);
          }),
        ),
      );
}

// ═══════════════════════════════ صفّ الجهاز ═══════════════════════════════

class DeviceRowTile extends StatelessWidget {
  const DeviceRowTile({
    super.key,
    required this.device,
    this.regionName,
    this.regionColor,
    this.companyKey,
    this.selectionMode = false,
    this.selected = false,
    required this.onTap,
    this.onLongPress,
  });

  final NetworkDevice device;
  final String? regionName;
  final Color? regionColor;

  /// «كل الشركات»: شركة الجهاز.
  final String? companyKey;
  final bool selectionMode, selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<({int id, int seq})>(
        valueListenable: DeviceStatsCache.instance.updated,
        builder: (context, _, __) {
          final d = device;
          final reading = DeviceStatsCache.instance.listDetailOf(d.id, kDeviceRowReadingTtl);
          final detail = reading?.detail is DeviceDetail ? reading!.detail as DeviceDetail : null;
          final key = deviceKeyOf(d, detail);
          // ٢٠ ديسمبر: للسكتر المقروء ستاك القياسات (زمن الردّ · المتّصلون · الإشارة وCCQ) بدل سطرَي «الرقم الأهمّ».
          final stack = sectorStackOf(d, detail);
          return Material(
            color: selected ? AppColors.brandSoftBg : Colors.transparent,
            child: InkWell(
              onTap: onTap,
              onLongPress: onLongPress,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 10),
                child: LayoutBuilder(builder: (context, c) {
                  final stacked = _stackedFor(context, c.maxWidth);
                  final keyStyle = AppType.rowValue(color: _toneColor(key.tone)).copyWith(fontFeatures: _tabular);
                  final subStyle = AppType.body(color: AppColors.textLow).copyWith(fontFeatures: _tabular);
                  final meta = Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    runSpacing: 2,
                    children: [
                      Text(DeviceRole.live(d, detail).label, style: AppType.body(color: AppColors.textMid)),
                      Text(' · ', style: AppType.body(color: AppColors.textLow)),
                      DeviceIpLink(d.ip, title: d.name, logins: DeviceWebSavedLogins.ofDevice(d), quiet: true, style: AppType.body(color: AppColors.textMid)),
                      if (regionName != null) ...[
                        Text(' · ', style: AppType.body(color: AppColors.textLow)),
                        Container(
                          width: 6,
                          height: 6,
                          margin: const EdgeInsetsDirectional.only(end: 4),
                          decoration: BoxDecoration(color: regionColor ?? AppColors.textLow, shape: BoxShape.circle),
                        ),
                        Text(regionName!, style: AppType.body(color: AppColors.textMid)),
                      ],
                    ],
                  );
                  return Row(children: [
                    if (selectionMode) ...[
                      Icon(selected ? LucideIcons.checkSquare300 : LucideIcons.square300,
                          size: 20, color: selected ? AppColors.brand : AppColors.textLow),
                      const SizedBox(width: Sp.sm),
                    ],
                    SizedBox(
                      width: 44,
                      height: 44,
                      child: Stack(clipBehavior: Clip.none, children: [
                        DeviceImage(brand: d.brand, model: d.model, size: 44),
                        PositionedDirectional(
                          bottom: -1,
                          end: -1,
                          child: Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: _dotColor(d),
                              shape: BoxShape.circle,
                              border: Border.all(color: AppColors.surface, width: 2),
                            ),
                          ),
                        ),
                      ]),
                    ),
                    const SizedBox(width: Sp.md),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                        Text(d.name, style: AppType.listName(color: AppColors.textHi)),
                        const SizedBox(height: 3),
                        meta,
                        if (stacked) ...[
                          const SizedBox(height: 4),
                          if (stack != null)
                            SectorStackView(stack: stack, inline: true)
                          else
                            Text.rich(TextSpan(children: [
                              TextSpan(text: key.primary, style: keyStyle),
                              if (key.secondary != null) TextSpan(text: '  ${key.secondary}', style: subStyle),
                            ])),
                        ],
                        if (companyKey != null) ...[const SizedBox(height: 4), CompanyTag(companyKey: companyKey!)],
                        VpnDevicePill(id: d.id),
                      ]),
                    ),
                    if (!stacked) ...[
                      const SizedBox(width: Sp.sm),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: c.maxWidth * 0.42),
                        child: stack != null
                            ? SectorStackView(stack: stack)
                            : Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                                Text(key.primary, textAlign: TextAlign.end, style: keyStyle),
                                if (key.secondary != null) ...[
                                  const SizedBox(height: 3),
                                  Text(key.secondary!, textAlign: TextAlign.end, style: subStyle),
                                ],
                              ]),
                      ),
                    ],
                  ]);
                }),
              ),
            ),
          );
        },
      );
}

/// ستاك قياسات السكتر بطرف صفّه ([sectorStackOf] — ٢٠ ديسمبر، المالك اختار «ستاك بالطرف» على صورته): زمن الردّ خافتاً، ثمّ
/// عدد المتّصلين شارةً بارزة، ثمّ متوسّط الإشارة · معدّل CCQ صغيرَين بلون درجتهما ([Grade]). ما لم يُعرف لا يُرسم — لا صفر
/// ولا «…». [inline] للصفّ الضيّق (الأرقام تحت الوصف): الثلاثة في سطرٍ يلتفّ ولا يُقصّ.
class SectorStackView extends StatelessWidget {
  const SectorStackView({super.key, required this.stack, this.inline = false});

  final SectorStack stack;
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final low = AppType.micro(color: AppColors.textLow).copyWith(fontFeatures: _tabular);
    final ms = stack.ms == null ? null : Text(stack.ms!, style: low);
    // «ما عليه أحد» رماديّة — الأخضر يُقرأ «سليم»، والصفر ليس خبراً طيّباً ولا عطلاً مؤكَّداً.
    final tone = stack.connectedCount == 0 ? AppTone.neutral : AppTone.brand;
    final badge = stack.connected == null
        ? null
        : Semantics(
            label: tl('{0} متّصل', [stack.connected!]),
            excludeSemantics: true,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
              decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.pill)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(LucideIcons.users300, size: 12, color: tone.onSoft),
                const SizedBox(width: 4),
                Text(stack.connected!, style: AppType.bodyBold(color: tone.onSoft).copyWith(fontFeatures: _tabular)),
              ]),
            ),
          );
    final graded = low.copyWith(fontWeight: FontWeight.w700);
    final parts = <InlineSpan>[
      if (stack.signal != null) TextSpan(text: stack.signal, style: graded.copyWith(color: Grade.signal(stack.signalDbm).fill)),
      if (stack.signal != null && stack.ccq != null) TextSpan(text: ' · ', style: low),
      if (stack.ccq != null) TextSpan(text: stack.ccq, style: graded.copyWith(color: Grade.percentHigherBetter(stack.ccqPct).fill)),
    ];
    // سطرٌ تقنيّ يُقرأ من اليسار: الإشارة ثمّ CCQ — لا يقلبه اتّجاه الواجهة.
    final line = parts.isEmpty ? null : Text.rich(TextSpan(children: parts), textDirection: TextDirection.ltr);
    if (inline) {
      return Wrap(spacing: Sp.sm, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (badge != null) badge,
        if (line != null) line,
        if (ms != null) ms,
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
      if (ms != null) ms,
      if (badge != null) ...[const SizedBox(height: 2), badge],
      if (line != null) ...[const SizedBox(height: 3), line],
    ]);
  }
}

/// نصّ المرور للمجموعة (يُعرض في رأسها) — من صفوفها بقراءاتها المحفوظة.
String? deviceGroupSummary(DeviceGroup g) => groupSummaryOf(g.role, g.devices, (d) {
      final r = DeviceStatsCache.instance.listDetailOf(d.id, kDeviceRowReadingTtl);
      return r?.detail is DeviceDetail ? r!.detail as DeviceDetail : null;
    });

