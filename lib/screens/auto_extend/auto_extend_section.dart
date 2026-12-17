import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/auto_activate_api.dart' show AaResult;
import '../../api/auto_extend_api.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart' show showSheetSnack;
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

typedef AxLoad = Future<AaResult<AxList>> Function(String idx);
typedef AxSave = Future<AaResult<AxRule>> Function(String idx, {required int hour, int? times, String? until, String? profileId});
typedef AxStop = Future<AaResult<AxRule?>> Function(String idx);

/// «التمديد التلقائي» بنافذة التمديد (١٤ ديسمبر ٢٠٢٦ — المالك على الصور: «تمام ابدي باقتراحك»): مفتاحٌ يحفظ فوراً (تشغيله = حفظ القاعدة،
/// إطفاؤه = إيقافها)، والساعة و«حتى» (مرّة · ٣ · ٥ · تاريخ) تُحفظ ما دام يعمل، وسطرٌ يقول ما يحدث بالضبط. التمديد نفسه بالنقاط على الخادم كلّ
/// ليلة — لا شيء يحدث هنا غير القاعدة. [points]: نقاط باقة التمديد المختارة (للنصّ)، و[profileId] باقتها.
class AutoExtendSection extends StatefulWidget {
  const AutoExtendSection({super.key, required this.idx, this.points = 1, this.profileId, this.load, this.save, this.stop});
  final String idx;
  final int points;
  final String? profileId;
  final AxLoad? load;
  final AxSave? save;
  final AxStop? stop;

  @override
  State<AutoExtendSection> createState() => _AutoExtendSectionState();
}

class _AutoExtendSectionState extends State<AutoExtendSection> {
  AxList? _info;
  AxRule? _rule;
  bool _busy = false;
  int _hour = 23;
  int? _times = 3;
  String? _until;

  bool get _on => _rule != null && _rule!.enabled;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await (widget.load ?? (idx) => AutoExtendApi.list(idx: idx))(widget.idx);
    if (!mounted || !r.ok || r.data == null) return;
    final l = r.data!;
    final rule = l.rules.where((x) => x.idx == widget.idx).firstOrNull;
    setState(() {
      _info = l;
      _rule = rule;
      _hour = rule?.hour ?? l.defaultHour;
      _times = rule != null ? rule.times : l.defaultTimes;
      _until = rule?.until;
    });
  }

  Future<void> _apply({required bool on}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final AaResult<Object?> r = on
        ? await (widget.save ?? AutoExtendApi.save)(widget.idx, hour: _hour, times: _until == null ? _times : null, until: _until, profileId: widget.profileId)
        : await (widget.stop ?? AutoExtendApi.stop)(widget.idx);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r.ok) {
        final d = r.data;
        if (d is AxRule) _rule = d;
        if (!on && d == null && _rule != null) _rule = null;
      }
    });
    if (!r.ok) {
      showSheetSnack(context, r.message ?? tl('تعذّر — أعد المحاولة'), isError: true);
    } else {
      showSheetSnack(context, on ? tl('شُغّل التمديد التلقائي — {0}', [axNextLabel(_rule?.nextAt)]) : tl('أُوقف التمديد التلقائي'));
    }
  }

  Future<void> _pickHour() async {
    // showAppSheet: ورقةٌ على الهاتف ونافذةٌ بالوسط على الحاسبة، وخلفيّتها scrim (لا أسود Material) — حارس design_scales.
    final picked = await showAppSheet<int>(
      context: context,
      backgroundColor: AppColors.surfaceSheet,
      barrierColor: AppColors.scrim,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: Sp.sm),
          children: [
            for (final h in const [18, 19, 20, 21, 22, 23, 0, 1, 2, 3, 6, 9, 12, 15])
              ListTile(
                key: ValueKey('ax-hour-$h'),
                title: Text(axHourLabel(h), style: AppType.body(color: AppColors.textHi)),
                trailing: h == _hour ? Icon(LucideIcons.check300, color: AppColors.brand) : null,
                onTap: () => Navigator.of(ctx).pop(h),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted || picked == _hour) return;
    setState(() => _hour = picked);
    if (_on) await _apply(on: true);
  }

  Future<void> _pickUntil() async {
    final now = DateTime.now().toUtc().add(const Duration(hours: 3));
    final today = DateTime(now.year, now.month, now.day);
    final last = today.add(Duration(days: _info?.untilMaxDays ?? 30));
    final cur = _until == null ? null : DateTime.tryParse(_until!);
    final picked = await showDatePicker(
      context: context,
      initialDate: cur != null && !cur.isBefore(today) && !cur.isAfter(last) ? cur : today.add(const Duration(days: 3)),
      firstDate: today,
      lastDate: last,
      helpText: tl('يمدّد حتى'),
      cancelText: tl('إلغاء'),
      confirmText: tl('تأكيد'),
    );
    if (picked == null || !mounted) return;
    setState(() => _until = '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}');
    if (_on) await _apply(on: true);
  }

  Future<void> _pickTimes(int n) async {
    setState(() {
      _times = n;
      _until = null;
    });
    if (_on) await _apply(on: true);
  }

  String get _note {
    final pts = widget.points <= 1 ? tl('بنقطةٍ واحدة') : tl('بـ{0} نقاط', [widget.points]);
    final upto = _until != null ? tl('حتى {0}', [_until!.replaceAll('-', '/')]) : tl('حتى {0}', [axTimesLabel(_times ?? 3)]);
    return tl('إذا انتهى اشتراكه ولم يجدّد يُمدَّد 24 ساعة الساعة {0} {1} — {2}. يتوقّف وحده إذا جدّد أو نفدت النقاط، ويصلك إشعار.',
        [axHourLabel(_hour), pts, upto]);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final info = _info;
    // «كل الشركات»: كتابة شركة الصفّ الموجَّهة غير مُعلَنة (routed_writes false) ⇒ لا قسم — كـ«موعد التسديد» بنافذة التجديد
    if (info == null || !info.enabled || !info.supported || info.routedWrites == false) return const SizedBox.shrink();
    final rule = _rule;
    final status = _on
        ? axHeadline(rule!).text
        : (rule != null ? axHeadline(rule).text : tl('متوقّف — شغّله ليمدّده كلّ ليلة'));
    return Container(
      key: const ValueKey('auto-extend'),
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: _on ? AppColors.brand.withValues(alpha: 0.45) : AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: AppColors.brandSoftBg, borderRadius: BorderRadius.circular(R.md)),
              child: Icon(LucideIcons.repeat300, size: 18, color: AppColors.brand),
            ),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tl('التمديد التلقائي'), style: AppType.bodyBold(color: AppColors.textHi)),
                Text(tl('يمدّده كلّ ليلة ما دام لم يجدّد'), maxLines: 2, style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5)),
              ]),
            ),
          ]),
          const SizedBox(height: Sp.sm),
          SheetSwitchRow(
            key: const ValueKey('ax-switch'),
            icon: LucideIcons.repeat300,
            label: tl('تمديدٌ تلقائيّ'),
            footnote: status,
            value: _on,
            enabled: !_busy,
            onChanged: _busy ? null : (v) => _apply(on: v),
          ),
          const SizedBox(height: Sp.sm),
          Row(children: [
            Expanded(
              child: SheetBox(
                icon: LucideIcons.hourglass300,
                child: Text(tl('24 ساعة'), maxLines: 1, style: AppType.bodyBold(color: AppColors.textHi)),
              ),
            ),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: InkWell(
                key: const ValueKey('ax-hour'),
                borderRadius: BorderRadius.circular(R.md),
                onTap: _busy ? null : _pickHour,
                child: SheetBox(
                  icon: LucideIcons.clock300,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(axHourLabel(_hour), maxLines: 1, style: AppType.bodyBold(color: AppColors.textHi)),
                  ),
                ),
              ),
            ),
          ]),
          const SizedBox(height: Sp.sm),
          Text(tl('حتى'), style: AppType.muted(color: AppColors.textMid)),
          const SizedBox(height: Sp.xs),
          Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
            for (final n in info.timesChoices)
              SheetQuickChip(
                key: ValueKey('ax-times-$n'),
                label: axTimesLabel(n),
                selected: _until == null && _times == n,
                enabled: !_busy,
                onTap: () => _pickTimes(n),
              ),
            SheetQuickChip(
              key: const ValueKey('ax-until'),
              label: _until == null ? tl('حتى تاريخ…') : tl('حتى {0}', [_until!.replaceAll('-', '/')]),
              icon: LucideIcons.calendarDays300,
              selected: _until != null,
              enabled: !_busy,
              onTap: _pickUntil,
            ),
          ]),
          const SizedBox(height: Sp.sm),
          Container(
            key: const ValueKey('ax-note'),
            padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 10),
            decoration: BoxDecoration(color: AppColors.infoSoftBg, borderRadius: BorderRadius.circular(R.md)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.info300, size: 16, color: AppColors.info)),
              const SizedBox(width: Sp.sm),
              Expanded(child: Text(_note, style: AppType.label(color: AppColors.info).copyWith(height: 1.5, fontWeight: FontWeight.w500))),
            ]),
          ),
        ],
      ),
    );
  }
}
