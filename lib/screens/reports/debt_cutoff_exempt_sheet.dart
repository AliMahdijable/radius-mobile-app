import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/debt_cutoff_api.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'debt_cutoff_screen.dart' show DcDayChip;
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// بديل [DebtCutoffApi.exemptSet] للاختبار.
typedef DcExemptSend = Future<DcResult<({bool exempt, int? untilMs})>> Function(
  DcExemptTarget target,
  bool on, {
  String? reason,
  int? days,
  String? until,
});

/// «لا يطفى» بسببٍ ومدّة (٩ ديسمبر — «إيقاف المدينين»، الإعدادات المتقدّمة؛ المالك: «يستثني فئة معينة … استثناء من الإطفاء» ثمّ «تمام
/// … ابدي»): المدّة (أبداً · أسبوع · شهر · 3 أشهر · حتى تاريخ) وسببٌ اختياريّ ⇒ [DebtCutoffApi.exemptSet] لمشتركٍ (سطر القائمة أو صفحته)
/// أو لمجموعة. المستثنى بمدّة تصله رسالة التحذير قبل نهايتها بيوم ثمّ يرجع ضمن الإيقاف. [current] = استثناؤه القائم (صفحة المشترك) ⇒
/// يُعرض ومعه «رجّعه ضمن الإيقاف». ⇒ true (صار مستثنىً) · false (رجع ضمن الإيقاف) · null (أُغلقت). النصّ بعد الحفظ يقوله المستدعي.
Future<({bool exempt, int? untilMs})?> showDcExemptSheet(
  BuildContext context, {
  required DcExemptTarget target,
  required String title,
  ({int? untilMs, String? reason})? current,
  DcExemptSend? send,
}) {
  return showAppSheet<({bool exempt, int? untilMs})>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => DcExemptSheet(target: target, title: title, current: current, send: send),
  );
}

class DcExemptSheet extends StatefulWidget {
  const DcExemptSheet({super.key, required this.target, required this.title, this.current, this.send});
  final DcExemptTarget target;
  final String title;
  final ({int? untilMs, String? reason})? current;
  final DcExemptSend? send;

  @override
  State<DcExemptSheet> createState() => _DcExemptSheetState();
}

class _DcExemptSheetState extends State<DcExemptSheet> {
  final _reason = TextEditingController();

  /// المدّة: أيّامٌ من [dcExemptChoices] (null = أبداً)، أو [_date] ('YYYY-MM-DD') حين «حتى تاريخ».
  int? _days;
  String? _date;
  bool _busy = false;
  String? _err;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  static String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final cur = _date == null ? null : DateTime.tryParse(_date!);
    final picked = await showDatePicker(
      context: context,
      initialDate: cur ?? today.add(const Duration(days: 7)),
      firstDate: today,
      lastDate: today.add(const Duration(days: dcExemptDaysMax)),
      helpText: tl('لا يطفى حتى نهاية يوم'),
      cancelText: tl('إلغاء'),
      confirmText: tl('تأكيد'),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _date = _ymd(picked);
      _err = null;
    });
  }

  Future<void> _save(bool on) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final send = widget.send ?? DebtCutoffApi.exemptSet;
    final r = await send(
      widget.target,
      on,
      reason: on ? _reason.text : null,
      days: on && _date == null ? _days : null,
      until: on ? _date : null,
    );
    if (!mounted) return;
    if (r.ok) {
      Navigator.of(context).pop((exempt: r.data!.exempt, untilMs: r.data!.untilMs));
      return;
    }
    setState(() {
      _busy = false;
      _err = r.message ?? tl('تعذّر الحفظ — أعد المحاولة');
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final cur = widget.current;
    final forever = _date == null && _days == null;
    final muted = AppType.muted(color: AppColors.textMid);
    return DesignSheet(
      key: const ValueKey('dc-exempt-sheet'),
      header: SheetHeaderBar(
        icon: LucideIcons.shieldCheck300,
        title: tl('لا يطفى بسبب الدين'),
        subtitle: widget.title,
        subtitleMaxLines: 2,
        tint: AppColors.success,
        tintBg: AppColors.success.withValues(alpha: 0.12),
        onClose: () {
          if (!_busy) Navigator.of(context).pop();
        },
      ),
      footer: SheetFooterBar(
        key: const ValueKey('dc-exempt-save'),
        label: _busy ? tl('جارٍ الحفظ...') : tl('حفظ'),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: !_busy,
        onPressed: () => _save(true),
        above: cur != null
            ? TextButton.icon(
                key: const ValueKey('dc-exempt-remove'),
                onPressed: _busy ? null : () => _save(false),
                icon: const Icon(LucideIcons.undo2300, size: 16),
                label: Text(tl('رجّعه ضمن الإيقاف')),
                style: TextButton.styleFrom(foregroundColor: AppColors.error),
              )
            : null,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (cur != null) ...[
            Container(
              key: const ValueKey('dc-exempt-current'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(
                color: AppColors.success.withValues(alpha: 0.10),
                border: Border.all(color: AppColors.success.withValues(alpha: 0.35)),
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    cur.untilMs != null ? tl('مستثنىً حتى {0}', [dcUntilDay(cur.untilMs)]) : tl('مستثنىً «أبداً»'),
                    style: AppType.label(color: AppColors.success).copyWith(fontWeight: FontWeight.w700),
                  ),
                  if ((cur.reason ?? '').isNotEmpty) ...[
                    const SizedBox(height: Sp.xxs),
                    Text(tl('السبب: {0}', [cur.reason]), style: AppType.muted(color: AppColors.textHi)),
                  ],
                ],
              ),
            ),
            const SizedBox(height: Sp.md),
          ],
          Text(cur != null ? tl('غيّر المدّة') : tl('المدّة'), style: AppType.label(color: AppColors.textMid)),
          const SizedBox(height: Sp.x6),
          Wrap(
            spacing: Sp.xs,
            runSpacing: Sp.xs,
            children: [
              for (final d in dcExemptChoices)
                DcDayChip(
                  key: ValueKey('dc-exempt-choice-${d ?? 'never'}'),
                  label: dcExemptChoiceLabel(d),
                  selected: _date == null && _days == d,
                  onTap: () => setState(() {
                    _days = d;
                    _date = null;
                    _err = null;
                  }),
                ),
              DcDayChip(
                key: const ValueKey('dc-exempt-choice-date'),
                label: tl('حتى تاريخ'),
                selected: _date != null,
                onTap: _busy ? () {} : _pickDate,
              ),
            ],
          ),
          if (_date != null) ...[
            const SizedBox(height: Sp.x6),
            Text(tl('حتى نهاية يوم {0}', [_date!.replaceAll('-', '/')]), key: const ValueKey('dc-exempt-date-line'), style: AppType.label(color: AppColors.textHi)),
          ],
          const SizedBox(height: Sp.x6),
          Text(
            forever
                ? tl('لا يطفى بسبب الدين حتى ترجّعه بيدك.')
                : tl('لا يطفى حتى نهاية المدّة، وتصله رسالة التحذير قبل نهايتها بيوم، ثمّ يرجع ضمن الإيقاف.'),
            style: muted.copyWith(height: 1.5),
          ),
          const SizedBox(height: Sp.md),
          TextField(
            key: const ValueKey('dc-exempt-reason'),
            controller: _reason,
            enabled: !_busy,
            maxLength: dcExemptReasonMax,
            maxLengthEnforcement: MaxLengthEnforcement.enforced,
            style: AppType.body(color: AppColors.textHi),
            decoration: InputDecoration(
              hintText: tl('السبب (اختياري) — مثلاً: مسافر، يسدّد آخر الشهر'),
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) {
              if (_err != null) setState(() => _err = null);
            },
          ),
          if (_err != null) ...[
            const SizedBox(height: Sp.sm),
            Container(
              key: const ValueKey('dc-exempt-error'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(
                color: AppColors.dangerSoftBg,
                border: Border.all(color: AppColors.dangerSoftBorder),
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Text(_err!, style: AppType.label(color: AppColors.dangerOnSoft)),
            ),
          ],
        ],
      ),
    );
  }
}
