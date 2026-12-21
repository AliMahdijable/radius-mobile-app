import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/huawei_cli_reads.dart';
import '../../../api/huawei_ont_admin.dart';
import '../../../api/huawei_ont_rename.dart';
import '../../../api/vsol_olt_api.dart';
import '../../../core/util/bidi.dart';
import '../../../models/network_device.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// واجهات إدارة الـONT على أولت هواوي (١٨ ديسمبر): تبديل الجهاز، الحذف بتأكيدين، الإضافة من «الأجهزة الجديدة»، «المتروكة»،
/// و«المحذوفة مؤخّراً» — نوافذ وأوراقٌ خالصة؛ الأوامر نفسها في اللوحة ([HuaweiOntAdmin]).
class HuaweiAdminUi {
  HuaweiAdminUi._();

  /// المتروكة: مفصولةٌ منذ [threshold] فأكثر، أو لم تتّصل قطّ والبدالة تعمل منذ [threshold] فأكثر — الأقدم أوّلاً.
  static List<({VsolOnu onu, int? days})> abandoned(List<VsolOnu> onus,
      {Duration? oltUptime, DateTime? now, Duration threshold = const Duration(days: 30)}) {
    final t = now ?? DateTime.now();
    final out = <({VsolOnu onu, int? days})>[];
    for (final o in onus) {
      if (o.online) continue;
      final down = o.lastDownAt;
      if (down != null) {
        final d = t.difference(down);
        if (d >= threshold) out.add((onu: o, days: d.inDays));
      } else if (o.downCause == null && oltUptime != null && oltUptime >= threshold) {
        out.add((onu: o, days: null));
      }
    }
    out.sort((a, b) => (b.days ?? 1 << 30).compareTo(a.days ?? 1 << 30));
    return out;
  }

  /// سطر الحالة لمتروكةٍ واحدة.
  static String abandonedText(({VsolOnu onu, int? days}) a, Duration? oltUptime) => a.days == null
      ? tl('لم يتّصل منذ تشغيل البدالة ({0})', [arDaysText(oltUptime?.inDays ?? 0)])
      : tl('مفصولٌ منذ {0}', [arDaysText(a.days!)]);

  static String arDaysText(int d) => d == 1 ? tl('يوم') : (d == 2 ? tl('يومين') : tl('{0} يوماً', [d]));

  // ── تبديل الجهاز ─────────────────────────────────────────────

  /// SN الجديد (16 رمزاً) أو `null`. [found]: أجهزةٌ اكتشفها المنفذ نفسه — تُختار بلمسة.
  static Future<String?> askSn(BuildContext context, {required VsolOnu onu, List<HuaweiAutofind> found = const []}) =>
      showDialog<String>(context: context, builder: (_) => _SnDialog(onu: onu, found: found));

  // ── الحذف ───────────────────────────────────────────────────

  /// تأكيدان: الأوّل يعرض ما يُحذف ويَعِد بالنسخة، والثاني نهائيّ.
  static Future<bool> confirmDelete(BuildContext context,
      {required String who, required VsolOnu onu, required HuaweiOntConfig config}) async {
    final first = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tl('حذف «{0}» من البدالة؟', [iso(who)]), maxLines: 3, overflow: TextOverflow.ellipsis),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            isoJoin([onu.label, 'SN ${HuaweiOntAdmin.snLabel(config.sn)}'], ' · '),
            style: AppType.micro(color: AppColors.textMid),
          ),
          const SizedBox(height: 8),
          Text(tl('يُحذف الجهاز وخدمته ({0}) — ينقطع المشترك نهائيّاً حتى يُضاف من جديد.', [config.servicePorts.length])),
          const SizedBox(height: 8),
          Text(tl('تُحفظ نسخةٌ كاملة على هاتفك تُرجعه كما كان من «المحذوفة مؤخّراً».'),
              style: AppType.micro(color: AppColors.success)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tl('إلغاء'))),
          FilledButton(
            key: const ValueKey('ont-delete-next'),
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            child: Text(tl('متابعة')),
          ),
        ],
      ),
    );
    if (first != true || !context.mounted) return false;
    final second = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tl('تأكيدٌ أخير')),
        content: Text(tl('حذف {0} نهائيّاً من البدالة؟', [isoJoin([onu.label], '')])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tl('إلغاء'))),
          FilledButton(
            key: const ValueKey('ont-delete-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            child: Text(tl('احذف')),
          ),
        ],
      ),
    );
    return second == true;
  }

  // ── الإضافة ─────────────────────────────────────────────────

  /// اسم المشترك الجديد (قد يكون فارغاً) أو `null` للإلغاء.
  static Future<String?> askAdd(BuildContext context,
          {required HuaweiAutofind found,
          required int ontId,
          required HuaweiOntConfig template,
          required String templateLabel,
          String? templateName}) =>
      showDialog<String>(
        context: context,
        builder: (_) => _AddDialog(
            found: found, ontId: ontId, template: template, templateLabel: templateLabel, templateName: templateName),
      );

  // ── الأوراق ─────────────────────────────────────────────────

  static Future<void> showAbandoned(
    BuildContext context, {
    required List<({VsolOnu onu, int? days})> items,
    required Duration? oltUptime,
    required bool canControl,
    required Future<void> Function(VsolOnu onu) onDelete,
  }) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        barrierColor: AppColors.scrim,
        builder: (ctx) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.75,
          maxChildSize: 0.95,
          builder: (ctx, sc) => ListView(
            controller: sc,
            padding: const EdgeInsets.fromLTRB(Sp.md, 0, Sp.md, Sp.lg),
            children: [
              Text(tl('أجهزة متروكة ({0})', [items.length]), style: AppType.sheetTitle()),
              const SizedBox(height: 4),
              Text(tl('مفصولةٌ منذ شهرٍ فأكثر، أو لم تتّصل قطّ — مرشّحةٌ للحذف من البدالة.'), style: AppType.muted()),
              const SizedBox(height: 8),
              for (final a in items)
                ListTile(
                  key: ValueKey('abandoned-${a.onu.label}'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(a.days == null ? LucideIcons.circleDashed300 : LucideIcons.unplug300,
                      color: AppColors.textMid),
                  title: Text(a.onu.name?.isNotEmpty == true ? a.onu.name! : a.onu.label,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(isoJoin([a.onu.label, abandonedText(a, oltUptime)], ' · '),
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: canControl
                      ? TextButton(
                          key: ValueKey('abandoned-delete-${a.onu.label}'),
                          onPressed: () {
                            Navigator.pop(ctx);
                            onDelete(a.onu);
                          },
                          style: TextButton.styleFrom(foregroundColor: AppColors.error),
                          child: Text(tl('حذف')),
                        )
                      : null,
                ),
            ],
          ),
        ),
      );

  static Future<void> showDeleted(
    BuildContext context, {
    required List<HuaweiOntBackup> backups,
    required bool canControl,
    required Future<void> Function(HuaweiOntBackup b) onRestore,
  }) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        barrierColor: AppColors.scrim,
        builder: (ctx) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          maxChildSize: 0.95,
          builder: (ctx, sc) => ListView(
            controller: sc,
            padding: const EdgeInsets.fromLTRB(Sp.md, 0, Sp.md, Sp.lg),
            children: [
              Text(tl('المحذوفة مؤخّراً ({0})', [backups.length]), style: AppType.sheetTitle()),
              const SizedBox(height: 4),
              Text(tl('نسخٌ على هذا الهاتف تُرجع الجهاز كما كان: إعداده وخدمته واسمه.'), style: AppType.muted()),
              const SizedBox(height: 8),
              for (final b in backups)
                ListTile(
                  key: ValueKey('deleted-${b.label}-${b.at.millisecondsSinceEpoch}'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(LucideIcons.archiveRestore300, color: AppColors.textMid),
                  title: Text(b.name?.isNotEmpty == true ? b.name! : b.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    isoJoin([b.label, 'SN ${HuaweiOntAdmin.snLabel(b.config.sn)}', NetworkDeviceLabels.since(b.at) ?? ''], ' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: canControl
                      ? TextButton(
                          key: ValueKey('deleted-restore-${b.label}'),
                          onPressed: () {
                            Navigator.pop(ctx);
                            onRestore(b);
                          },
                          child: Text(tl('إرجاع')),
                        )
                      : null,
                ),
            ],
          ),
        ),
      );
}

class _SnDialog extends StatefulWidget {
  const _SnDialog({required this.onu, required this.found});
  final VsolOnu onu;
  final List<HuaweiAutofind> found;

  @override
  State<_SnDialog> createState() => _SnDialogState();
}

class _SnDialogState extends State<_SnDialog> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sn = HuaweiOntAdmin.normalizeSn(_c.text);
    final same = sn != null && sn == widget.onu.serial?.toUpperCase();
    return AlertDialog(
      title: Text(tl('تبديل جهاز المشترك')),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tl('يبقى الاسم والخدمة كما هما، ويتّصل الجهاز الجديد بدل القديم.'), style: AppType.micro(color: AppColors.textMid)),
          if (widget.onu.serial != null) ...[
            const SizedBox(height: 6),
            Text(isoJoin([tl('الحاليّ'), 'SN ${HuaweiOntAdmin.snLabel(widget.onu.serial!)}'], ': '),
                style: AppType.micro(color: AppColors.textMid)),
          ],
          if (widget.found.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(tl('ظاهرٌ على المنفذ نفسه:'), style: AppType.labelBold()),
            const SizedBox(height: 4),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final f in widget.found)
                ActionChip(
                  key: ValueKey('sn-found-${f.sn}'),
                  label: Text(isoJoin([HuaweiOntAdmin.snLabel(f.sn), if (f.equipment != null) f.equipment!], ' · ')),
                  onPressed: () => setState(() => _c.text = f.sn),
                ),
            ]),
          ],
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('sn-field'),
            controller: _c,
            autofocus: widget.found.isEmpty,
            textDirection: TextDirection.ltr,
            maxLines: 1,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: tl('SN الجهاز الجديد'),
              helperText: tl('16 رمزاً، أو بصيغة HWTC-XXXXXXXX كما على ملصقه'),
              helperMaxLines: 2,
              errorText: _c.text.isEmpty || sn != null ? (same ? tl('هذا هو الجهاز الحاليّ') : null) : tl('صيغةٌ غير صالحة'),
            ),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tl('إلغاء'))),
        FilledButton(
          key: const ValueKey('sn-save'),
          onPressed: sn == null || same ? null : () => Navigator.pop(context, sn),
          child: Text(tl('تبديل')),
        ),
      ],
    );
  }
}

class _AddDialog extends StatefulWidget {
  const _AddDialog(
      {required this.found, required this.ontId, required this.template, required this.templateLabel, this.templateName});
  final HuaweiAutofind found;
  final int ontId;
  final HuaweiOntConfig template;
  final String templateLabel;

  /// اسم الجار الذي يُنسخ إعداده (وصف الـONT) — يُعرض بدل موضعه حين يوجد.
  final String? templateName;

  @override
  State<_AddDialog> createState() => _AddDialogState();
}

class _AddDialogState extends State<_AddDialog> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.found;
    final why = _c.text.trim().isEmpty ? null : HuaweiOntRename.problem(_c.text);
    final s = widget.template.servicePorts.isEmpty ? null : widget.template.servicePorts.first;
    return AlertDialog(
      title: Text(tl('إضافة جهاز جديد')),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // بكلام الوكيل (٢١ ديسمبر — المالك: «طريقة الاضافة كيف»): الجهاز ومكانه، ومِن أيّ جارٍ يأخذ إعداده؛ والأرقام للفنّي.
          Text(isoJoin([if (f.equipment != null) f.equipment!, 'SN ${HuaweiOntAdmin.snLabel(f.sn)}'], ' · '),
              style: AppType.micro(color: AppColors.textMid)),
          Text(tl('على المنفذ {0} برقم {1}', [iso('GPON${f.slot}/${f.port}'), widget.ontId]),
              style: AppType.micro(color: AppColors.textMid)),
          const SizedBox(height: 6),
          Text(
            tl('يأخذ إعداد جاره «{0}» على المنفذ نفسه', [
              iso(widget.templateName?.trim().isNotEmpty == true ? widget.templateName!.trim() : widget.templateLabel),
            ]),
            style: AppType.micro(color: AppColors.textHi),
          ),
          Text(
            tl('للفنّي: {0} · الملفّان {1}/{2}{3}', [
              iso(widget.templateLabel),
              widget.template.lineProfileId,
              widget.template.srvProfileId,
              s == null ? '' : tl(' · VLAN {0}', [s.userVlan]),
            ]),
            style: AppType.micro(color: AppColors.textLow),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('add-name-field'),
            controller: _c,
            autofocus: true,
            maxLines: 1,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: tl('اسم المشترك (اختياريّ)'), errorText: why),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tl('إلغاء'))),
        FilledButton(
          key: const ValueKey('add-save'),
          onPressed: why != null ? null : () => Navigator.pop(context, HuaweiOntRename.normalize(_c.text)),
          child: Text(tl('إضافة')),
        ),
      ],
    );
  }
}
