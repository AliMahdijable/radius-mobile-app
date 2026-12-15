import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/debt_cutoff_api.dart' show dcDay, dcDaysLabel;
import '../../api/debt_cutoff_schedule_api.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../reports/debt_cutoff_screen.dart' show DcDayChip;
import 'dc_texts.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// ما اختاره الوكيل بورقة التأجيل/الإلغاء: الأيّام (null بالإلغاء) والسبب وملاحظته.
typedef DcDecision = ({int? days, String reason, String? note});

/// خيارات أيّام التأجيل.
const List<int> kDcPostponeDays = [1, 2, 3, 7];

/// أطول ملاحظة يقبلها الخادم (server/debtCutoffPostpones.js `NOTE_MAX`).
const int kDcNoteMax = 300;

/// «أجّل الإيقاف» أو «ألغِ الموعد» بسببٍ يُسجَّل باسم من فعله (١٦ ديسمبر — «مواعيد الإيقاف»).
///
/// [cancel] = إلغاء موعدٍ (لا أيّام). [baseMs] = موعد إيقافه الآن (يُعرض «بعد التأجيل» منه). [limits] = حدود الموظّف (null = المدير بلا
/// حدود) — الأيّام فوق حدّه مقفلةٌ بسببها. [postpones30d] = كم أُجّل خلال ٣٠ يوماً (تنبيهٌ حين يتكرّر). ⇒ القرار أو null (أُغلقت).
Future<DcDecision?> showDcDecisionSheet(
  BuildContext context, {
  required String title,
  bool cancel = false,
  int? baseMs,
  DcLimits? limits,
  int postpones30d = 0,
  List<DcReason> reasons = kDcReasons,
  int count = 1,
}) {
  return showAppSheet<DcDecision>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => DcDecisionSheet(
      title: title,
      cancel: cancel,
      baseMs: baseMs,
      limits: limits,
      postpones30d: postpones30d,
      reasons: reasons,
      count: count,
    ),
  );
}

class DcDecisionSheet extends StatefulWidget {
  const DcDecisionSheet({
    super.key,
    required this.title,
    this.cancel = false,
    this.baseMs,
    this.limits,
    this.postpones30d = 0,
    this.reasons = kDcReasons,
    this.count = 1,
    this.now,
  });
  final String title;
  final bool cancel;
  final int? baseMs;
  final DcLimits? limits;
  final int postpones30d;
  final List<DcReason> reasons;
  final int count;

  /// الآن (للاختبار).
  final DateTime? now;

  @override
  State<DcDecisionSheet> createState() => _DcDecisionSheetState();
}

class _DcDecisionSheetState extends State<DcDecisionSheet> {
  final _note = TextEditingController();
  int? _days;
  String? _reason;

  @override
  void initState() {
    super.initState();
    // أصغر مدّةٍ مسموحة مختارةٌ سلفاً (الحدّ قد يكون يوماً واحداً)
    if (!widget.cancel) _days = kDcPostponeDays.first;
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  int get _nowMs => (widget.now ?? DateTime.now()).millisecondsSinceEpoch;
  bool _allowed(int d) => widget.limits == null || d <= widget.limits!.maxDays;
  DcReason? get _picked {
    for (final r in widget.reasons) {
      if (r.code == _reason) return r;
    }
    return null;
  }

  bool get _noteMissing => (_picked?.needsNote ?? false) && _note.text.trim().isEmpty;
  bool get _ready => _reason != null && !_noteMissing && (widget.cancel || (_days != null && _allowed(_days!)));

  /// موعد الإيقاف بعد التأجيل (من موعده الآن، أو من الآن إن مضى).
  int? get _after {
    if (_days == null) return null;
    final base = widget.baseMs == null || widget.baseMs! < _nowMs ? _nowMs : widget.baseMs!;
    return base + _days! * Duration.millisecondsPerDay;
  }

  void _done() {
    if (!_ready) return;
    final note = _note.text.trim();
    Navigator.of(context).pop<DcDecision>((days: widget.cancel ? null : _days, reason: _reason!, note: note.isEmpty ? null : note));
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final muted = AppType.muted(color: AppColors.textMid);
    final lim = widget.limits;
    final repeat = widget.postpones30d;
    return DesignSheet(
      key: const ValueKey('dc-decision-sheet'),
      header: SheetHeaderBar(
        icon: widget.cancel ? LucideIcons.timerOff300 : LucideIcons.calendarClock300,
        title: widget.cancel ? tl('إلغاء موعد الإيقاف') : tl('تأجيل الإيقاف'),
        subtitle: widget.title,
        subtitleMaxLines: 2,
        tint: widget.cancel ? AppColors.error : AppColors.warning,
        tintBg: (widget.cancel ? AppColors.error : AppColors.warning).withValues(alpha: 0.12),
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('dc-decision-save'),
        label: widget.cancel
            ? tl('ألغِ الموعد')
            : widget.count > 1
                ? tl('أجّل {0}', [dcSubsText(widget.count)])
                : tl('أجّل'),
        icon: widget.cancel ? LucideIcons.timerOff300 : LucideIcons.check300,
        enabled: _ready,
        onPressed: _done,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (repeat >= 2) ...[
            Container(
              key: const ValueKey('dc-decision-repeat'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.10),
                border: Border.all(color: AppColors.warning.withValues(alpha: 0.35)),
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Text(tl('أُجّل {0} خلال 30 يوماً', [dcTimesText(repeat)]), style: AppType.label(color: AppColors.textHi)),
            ),
            const SizedBox(height: Sp.md),
          ],
          if (!widget.cancel) ...[
            Text(tl('المدّة'), style: AppType.label(color: AppColors.textMid)),
            const SizedBox(height: Sp.x6),
            Wrap(
              key: const ValueKey('dc-decision-days'),
              spacing: Sp.xs,
              runSpacing: Sp.xs,
              children: [
                for (final d in kDcPostponeDays)
                  Opacity(
                    opacity: _allowed(d) ? 1 : 0.45,
                    child: DcDayChip(
                      key: ValueKey('dc-decision-day-$d'),
                      label: dcDaysLabel(d),
                      selected: _days == d,
                      onTap: () {
                        if (_allowed(d)) setState(() => _days = d);
                      },
                    ),
                  ),
              ],
            ),
            if (lim != null) ...[
              const SizedBox(height: Sp.x6),
              Text(
                lim.per30d > 0
                    ? tl('حدّك: حتى {0} للتأجيل الواحد، و{1} للمشترك خلال 30 يوماً — لأكثر يحتاج موافقة المدير', [dcDaysLabel(lim.maxDays), dcTimesText(lim.per30d)])
                    : tl('حدّك: حتى {0} للتأجيل الواحد — لأكثر يحتاج موافقة المدير', [dcDaysLabel(lim.maxDays)]),
                key: const ValueKey('dc-decision-limits'),
                style: muted.copyWith(height: 1.5),
              ),
            ],
            if (widget.count == 1 && _after != null) ...[
              const SizedBox(height: Sp.x6),
              Text(
                widget.baseMs != null && widget.baseMs! > _nowMs
                    ? tl('موعده الآن {0} ⇐ بعد التأجيل {1}', [dcDay(widget.baseMs), dcDay(_after)])
                    : tl('يُوقَف بعد التأجيل يوم {0}', [dcDay(_after)]),
                key: const ValueKey('dc-decision-after'),
                style: AppType.label(color: AppColors.textHi),
              ),
            ],
            const SizedBox(height: Sp.md),
          ],
          Text(tl('السبب'), style: AppType.label(color: AppColors.textMid)),
          const SizedBox(height: Sp.x6),
          Wrap(
            key: const ValueKey('dc-decision-reasons'),
            spacing: Sp.xs,
            runSpacing: Sp.xs,
            children: [
              for (final r in widget.reasons)
                DcDayChip(
                  key: ValueKey('dc-decision-reason-${r.code}'),
                  label: dcReasonText(r.code, r.label),
                  selected: _reason == r.code,
                  onTap: () => setState(() => _reason = r.code),
                ),
            ],
          ),
          const SizedBox(height: Sp.md),
          TextField(
            key: const ValueKey('dc-decision-note'),
            controller: _note,
            maxLength: kDcNoteMax,
            maxLengthEnforcement: MaxLengthEnforcement.enforced,
            style: AppType.body(color: AppColors.textHi),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: (_picked?.needsNote ?? false)
                  ? tl('اكتب السبب')
                  : tl('ملاحظة (اختياري) — مثلاً: يسدّد يوم الخميس'),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: Sp.xs),
          Text(
            widget.cancel
                ? tl('يُلغى الموعد ولا يُوقَف بسببه، ويُسجَّل السبب باسمك.')
                : tl('يُسجَّل التأجيل وسببه باسمك، ويظهر في سجلّ المشترك وتقرير التأجيلات.'),
            style: muted.copyWith(height: 1.5),
          ),
        ],
      ),
    );
  }
}
