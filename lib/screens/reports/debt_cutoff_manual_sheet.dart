import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/debt_cutoff_api.dart' show DcResult, dcIqd;
import '../../api/debt_cutoff_manual_api.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'debt_cutoff_screen.dart' show DcDayChip;
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/core/util/format.dart' show arDays;

/// بديل [DebtCutoffManualApi.schedule] للاختبار واللقطات.
typedef DcmSend = Future<DcResult<DcManual>> Function({String? idx, required String username, required int runAtMs, required bool warn});

/// بديل [DebtCutoffManualApi.cancel].
typedef DcmCancel = Future<DcResult<bool>> Function(int id);

/// ما خرجت به الورقة: موعدٌ حُفظ، أو أُلغي.
typedef DcmOutcome = ({DcManual? saved, bool cancelled});

/// الأيّام السريعة: باچر · بعد 3 أيّام · بعد أسبوع.
const List<int> dcmDayChoices = [1, 3, 7];

/// الساعات السريعة (بغداد): العاشرة صباحاً · الثانية ظهراً · السادسة مساءً.
const List<int> dcmHourChoices = [10, 14, 18];

/// أبعد موعدٍ يُقبل (الخادم يرفض ما بعده بالرقم نفسه).
const int dcmMaxDays = 90;

String dcmDayLabel(int d) => switch (d) {
      1 => tl('غداً'),
      7 => tl('بعد أسبوع'),
      _ => tl('بعد {0}', [arDays(d)]),
    };

String dcmHourLabel(int h) => '${h.toString().padLeft(2, '0')}:00';

/// يوم بغداد الحاليّ (منتصف ليله UTC) — الأيّام تُعدّ منه.
DateTime _bgToday(DateTime now) {
  final b = now.toUtc().add(const Duration(hours: 3));
  return DateTime.utc(b.year, b.month, b.day);
}

/// موعدٌ ببغداد ⇒ ms.
int dcmAt(DateTime bgDay, int hour, [int minute = 0]) =>
    DateTime.utc(bgDay.year, bgDay.month, bgDay.day, hour, minute).subtract(const Duration(hours: 3)).millisecondsSinceEpoch;

/// «إيقاف بتاريخ» لمشترك (من «المزيد» بصفحته، أو بقسم «مواعيد الإيقاف»): اليوم والساعة وتحذيرٌ قبلها بيوم ⇒ موعدٌ واحد ينتهي بتنفيذه
/// أو بإلغائه. [current] = موعده المعلّق ⇒ يُعرض ويُغيَّر ومعه «ألغِ الموعد». [debt] = دينه الآن (يُقال بالعنوان).
Future<DcmOutcome?> showDcManualSheet(
  BuildContext context, {
  String? idx,
  required String username,
  required String title,
  num? debt,
  DcManual? current,
  DcmSend? send,
  DcmCancel? cancel,
  DateTime? now,
}) {
  return showAppSheet<DcmOutcome>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => DcManualSheet(
      idx: idx,
      username: username,
      title: title,
      debt: debt,
      current: current,
      send: send,
      cancel: cancel,
      now: now,
    ),
  );
}

class DcManualSheet extends StatefulWidget {
  const DcManualSheet({
    super.key,
    this.idx,
    required this.username,
    required this.title,
    this.debt,
    this.current,
    this.send,
    this.cancel,
    this.now,
  });

  final String? idx;
  final String username;
  final String title;
  final num? debt;
  final DcManual? current;
  final DcmSend? send;
  final DcmCancel? cancel;

  /// «الآن» للاختبار واللقطات.
  final DateTime? now;

  @override
  State<DcManualSheet> createState() => _DcManualSheetState();
}

class _DcManualSheetState extends State<DcManualSheet> {
  late final DateTime _now = widget.now ?? DateTime.now();
  late final DateTime _today = _bgToday(_now);

  /// اليوم المختار (منتصف ليل بغداد بـUTC) و«أيّامه» إن كان من الأزرار السريعة.
  late DateTime _day;
  int? _dayChoice;
  late int _hour;
  int _minute = 0;
  bool _hourCustom = false;
  bool _warn = true;
  bool _busy = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    final cur = widget.current;
    if (cur != null) {
      final b = DateTime.fromMillisecondsSinceEpoch(cur.runAtMs, isUtc: true).add(const Duration(hours: 3));
      _day = DateTime.utc(b.year, b.month, b.day);
      _hour = b.hour;
      _minute = b.minute;
      _hourCustom = !dcmHourChoices.contains(_hour) || _minute != 0;
      _warn = cur.warn;
      final diff = _day.difference(_today).inDays;
      _dayChoice = dcmDayChoices.contains(diff) ? diff : null;
    } else {
      _dayChoice = 1;
      _day = _today.add(const Duration(days: 1));
      _hour = 10;
    }
  }

  int get _runAt => dcmAt(_day, _hour, _minute);
  bool get _past => _runAt <= _now.millisecondsSinceEpoch + 5 * 60000;

  Future<void> _pickDay() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(_day.year, _day.month, _day.day),
      firstDate: DateTime(_today.year, _today.month, _today.day),
      lastDate: DateTime(_today.year, _today.month, _today.day).add(const Duration(days: dcmMaxDays)),
      helpText: tl('يوم الإيقاف'),
      cancelText: tl('إلغاء'),
      confirmText: tl('تأكيد'),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _day = DateTime.utc(picked.year, picked.month, picked.day);
      final diff = _day.difference(_today).inDays;
      _dayChoice = dcmDayChoices.contains(diff) ? diff : null;
      _err = null;
    });
  }

  Future<void> _pickHour() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _hour, minute: _minute),
      helpText: tl('ساعة الإيقاف'),
      cancelText: tl('إلغاء'),
      confirmText: tl('تأكيد'),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _hour = picked.hour;
      _minute = picked.minute;
      _hourCustom = !dcmHourChoices.contains(_hour) || _minute != 0;
      _err = null;
    });
  }

  Future<void> _save() async {
    if (_busy) return;
    if (_past) {
      setState(() => _err = tl('اختر موعداً بعد الوقت الحاليّ'));
      return;
    }
    setState(() {
      _busy = true;
      _err = null;
    });
    final send = widget.send ?? DebtCutoffManualApi.schedule;
    final r = await send(idx: widget.idx, username: widget.username, runAtMs: _runAt, warn: _warn);
    if (!mounted) return;
    if (r.ok) {
      Navigator.of(context).pop((saved: r.data, cancelled: false));
      return;
    }
    setState(() {
      _busy = false;
      _err = r.message ?? tl('تعذّر حفظ الموعد — أعد المحاولة');
    });
  }

  Future<void> _cancel() async {
    final cur = widget.current;
    if (_busy || cur == null) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final cancel = widget.cancel ?? DebtCutoffManualApi.cancel;
    final r = await cancel(cur.id);
    if (!mounted) return;
    if (r.ok) {
      Navigator.of(context).pop((saved: null, cancelled: true));
      return;
    }
    setState(() {
      _busy = false;
      _err = r.message ?? tl('تعذّر الإلغاء — أعد المحاولة');
    });
  }

  static const _dayNames = ['الإثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت', 'الأحد'];

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final cur = widget.current;
    final muted = AppType.muted(color: AppColors.textMid);
    final preview = DcManual(id: 0, username: widget.username, runAtMs: _runAt, status: DcManualStatus.pending);
    return DesignSheet(
      key: const ValueKey('dcm-sheet'),
      header: SheetHeaderBar(
        icon: LucideIcons.timer300,
        title: tl('إيقاف بتاريخ'),
        subtitle: widget.debt != null && widget.debt! > 0 ? tl('{0} · دينه {1}', [widget.title, dcIqd(widget.debt!)]) : widget.title,
        subtitleMaxLines: 2,
        tint: AppColors.warning,
        tintBg: AppColors.warning.withValues(alpha: 0.12),
        onClose: () {
          if (!_busy) Navigator.of(context).pop();
        },
      ),
      footer: SheetFooterBar(
        key: const ValueKey('dcm-save'),
        label: _busy ? tl('جارٍ الحفظ...') : (cur != null ? tl('احفظ الموعد الجديد') : tl('احفظ الموعد')),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: !_busy,
        onPressed: _save,
        above: cur != null
            ? TextButton.icon(
                key: const ValueKey('dcm-cancel'),
                onPressed: _busy ? null : _cancel,
                icon: const Icon(LucideIcons.timerOff300, size: 16),
                label: Text(tl('ألغِ الموعد')),
                style: TextButton.styleFrom(foregroundColor: AppColors.error),
              )
            : null,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (cur != null) ...[
            _Note(
              key: const ValueKey('dcm-current'),
              icon: LucideIcons.timer300,
              color: AppColors.warning,
              text: dcmTimerLine(cur, now: _now),
            ),
            const SizedBox(height: Sp.md),
          ],
          SheetSection(
            label: tl('اليوم'),
            child: Wrap(
              spacing: Sp.xs,
              runSpacing: Sp.xs,
              children: [
                for (final d in dcmDayChoices)
                  DcDayChip(
                    key: ValueKey('dcm-day-$d'),
                    label: dcmDayLabel(d),
                    selected: _dayChoice == d,
                    onTap: () => setState(() {
                      _dayChoice = d;
                      _day = _today.add(Duration(days: d));
                      _err = null;
                    }),
                  ),
                DcDayChip(
                  key: const ValueKey('dcm-day-pick'),
                  label: _dayChoice == null ? '${_day.year}/${_day.month.toString().padLeft(2, '0')}/${_day.day.toString().padLeft(2, '0')}' : tl('تاريخ آخر'),
                  selected: _dayChoice == null,
                  onTap: _busy ? () {} : _pickDay,
                ),
              ],
            ),
          ),
          const SizedBox(height: Sp.md),
          SheetSection(
            label: tl('الساعة'),
            child: Wrap(
              spacing: Sp.xs,
              runSpacing: Sp.xs,
              children: [
                for (final h in dcmHourChoices)
                  DcDayChip(
                    key: ValueKey('dcm-hour-$h'),
                    label: dcmHourLabel(h),
                    selected: !_hourCustom && _hour == h,
                    onTap: () => setState(() {
                      _hour = h;
                      _minute = 0;
                      _hourCustom = false;
                      _err = null;
                    }),
                  ),
                DcDayChip(
                  key: const ValueKey('dcm-hour-pick'),
                  label: _hourCustom ? '${_hour.toString().padLeft(2, '0')}:${_minute.toString().padLeft(2, '0')}' : tl('ساعة أخرى'),
                  selected: _hourCustom,
                  onTap: _busy ? () {} : _pickHour,
                ),
              ],
            ),
          ),
          const SizedBox(height: Sp.md),
          // ما سيحدث — بموعده المختار حرفاً (يتبدّل مع كلّ اختيار)
          _Note(
            key: const ValueKey('dcm-preview'),
            icon: LucideIcons.timer300,
            color: _past ? AppColors.error : AppColors.brand,
            text: _past
                ? tl('اختر موعداً بعد الوقت الحاليّ')
                : tl('يُوقَف {0} {1} — {2}', [_dayNames[_day.weekday - 1], dcmWhen(preview.runAtMs), dcmLeft(preview.runAtMs, now: _now)]),
          ),
          const SizedBox(height: Sp.sm),
          SheetSwitchRow(
            key: const ValueKey('dcm-warn'),
            label: tl('رسالة تحذير للمشترك قبل الموعد بيوم'),
            footnote: tl('تمرّ بقنوات التحذير — المستثنون من التذكيرات لا تصلهم'),
            value: _warn,
            onChanged: _busy ? null : (v) => setState(() => _warn = v),
          ),
          const SizedBox(height: Sp.sm),
          // شلون يشتغل — ثلاثة أسطر، بلا مصطلحات
          for (final (i, line) in [
            tl('عند الموعد: إن بقي عليه دين يُوقَف — مرّةً واحدة ولا يتكرّر.'),
            tl('إن سدّد دينه كاملاً قبل الموعد يُلغى الموعد تلقائيّاً.'),
            tl('إن سدّد بعد الإيقاف يعود للعمل تلقائيّاً — بحسب إعداد الرجوع عند التسديد.'),
          ].indexed) ...[
            if (i > 0) const SizedBox(height: Sp.xxs),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Container(width: 4, height: 4, decoration: BoxDecoration(color: AppColors.textMid, shape: BoxShape.circle)),
                ),
                const SizedBox(width: Sp.sm),
                Expanded(child: Text(line, maxLines: 4, style: muted.copyWith(height: 1.5))),
              ],
            ),
          ],
          if (_err != null && !_past) ...[
            const SizedBox(height: Sp.sm),
            Container(
              key: const ValueKey('dcm-error'),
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

/// سطرٌ بأيقونة داخل إطارٍ خفيف بلونه.
class _Note extends StatelessWidget {
  const _Note({super.key, required this.icon, required this.color, required this.text});
  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        border: Border.all(color: color.withValues(alpha: 0.30)),
        borderRadius: BorderRadius.circular(R.sm),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: Sp.sm),
          Expanded(child: Text(text, maxLines: 3, style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w600))),
        ],
      ),
    );
  }
}
