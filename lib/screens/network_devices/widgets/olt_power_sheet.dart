import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/olt_power_events.dart';
import '../../../api/vsol_olt_api.dart';
import '../../../core/i18n/tl.dart';
import '../../../core/util/bidi.dart';
import '../../../core/util/format.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'huawei_ont_details_sheet.dart' show HuaweiOntDetailsSheet;

/// كلمات «انقطاع كهرباء منطقة» — مشتركةٌ بين صفّ اللوحة والورقة.
class OltPowerText {
  OltPowerText._();

  /// «3 مشتركين» · «12 مشتركاً» — العدد بتمييزه.
  static String subs(int n) =>
      arCount(n, one: tl('مشتركٌ واحد'), two: tl('مشتركان'), few: tl('مشتركين'), many: tl('مشتركاً'));

  /// «على المنفذ GPON0/3» · «على منفذين» · «على 6 منافذ».
  static String ports(OltPowerEvent e) {
    final p = e.byPort;
    if (p.length == 1) return tl('على المنفذ {0}', [iso(p.keys.first)]);
    return tl('على {0}', [arCount(p.length, one: tl('منفذٌ واحد'), two: tl('منفذين'), few: tl('منافذ'), many: tl('منفذاً'))]);
  }

  /// «عادوا كلّهم» · «عاد 23 من 25» · «ما زال 12 بلا كهرباء».
  static String state(OltPowerEvent e) {
    if (e.offlineNow == 0) return tl('عادوا كلّهم');
    if (e.ongoing) return tl('ما زال {0} بلا كهرباء', [subs(e.offlineNow)]);
    return tl('عاد {0} من {1}', [e.count - e.offlineNow, e.count]);
  }
}

/// «انقطاع الكهرباء الجماعيّ»: أحداث آخر ٢٤ ساعة (الجاري أوّلاً بالأحدث)، ومنافذ كلّ حدث، ومشتركوه — والنقر يفتح تفاصيل المشترك.
class OltPowerSheet extends StatelessWidget {
  const OltPowerSheet({super.key, required this.events, required this.onOpen, this.scroll});

  final List<OltPowerEvent> events;
  final ValueChanged<VsolOnu> onOpen;
  final ScrollController? scroll;

  static Future<void> show(BuildContext context,
          {required List<OltPowerEvent> events, required ValueChanged<VsolOnu> onOpen}) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        barrierColor: AppColors.scrim,
        builder: (ctx) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.8,
          minChildSize: 0.4,
          maxChildSize: 0.95,
          builder: (ctx, sc) => OltPowerSheet(events: events, onOpen: onOpen, scroll: sc),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return ListView(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(Sp.md, 0, Sp.md, Sp.lg),
      children: [
        Text(tl('انقطاع الكهرباء الجماعيّ'), style: AppType.sheetTitle()),
        const SizedBox(height: 4),
        Text(
            tl('مشتركون انطفأت أجهزتهم بسبب الكهرباء في اللحظة نفسها خلال آخر 24 ساعة — انقطاعٌ في المنطقة لا عطلٌ في الشبكة.'),
            style: AppType.muted()),
        for (final e in events) _event(e),
      ],
    );
  }

  Widget _event(OltPowerEvent e) {
    final (fg, bg, border) = e.ongoing
        ? (AppColors.error, AppColors.dangerSoftBg, AppColors.dangerSoftBorder)
        : e.offlineNow == 0
            ? (AppColors.success, AppColors.successSoftBg, AppColors.successSoftBorder)
            : (AppColors.warning, AppColors.warningSoftBg, AppColors.warningSoftBorder);
    return Container(
      key: ValueKey('power-event-${e.start.millisecondsSinceEpoch}'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(LucideIcons.plugZap300, size: 16, color: fg),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              isoJoin([iso(HuaweiOntDetailsSheet.when(e.start)), OltPowerText.subs(e.count), OltPowerText.ports(e)], ' · '),
              style: AppType.microBold(color: AppColors.textHi),
            ),
          ),
        ]),
        const SizedBox(height: 6),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(R.sm),
              border: Border.all(color: border),
            ),
            child: Text(OltPowerText.state(e), style: AppType.microBold(color: fg)),
          ),
        ),
        if (e.byPort.length > 1) ...[
          const SizedBox(height: 6),
          Text(isoJoin([for (final p in e.byPort.entries) '${iso(p.key)} (${p.value})'], ' · '),
              style: AppType.micro(color: AppColors.textMid)),
        ],
        const SizedBox(height: 4),
        for (final o in e.onus) _onu(o),
      ]),
    );
  }

  Widget _onu(VsolOnu o) {
    final name = (o.name ?? '').trim();
    return InkWell(
      key: ValueKey('power-ont-${o.label}'),
      borderRadius: BorderRadius.circular(R.sm),
      onTap: () => onOpen(o),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: o.online ? AppColors.success : AppColors.error, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(name.isEmpty ? o.label : name,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textHi)),
          ),
          const SizedBox(width: 8),
          Text(
            isoJoin([iso(o.label), o.online ? tl('عاد') : tl('بلا كهرباء')], ' · '),
            style: AppType.micro(color: o.online ? AppColors.textMid : AppColors.error),
          ),
        ]),
      ),
    );
  }
}
