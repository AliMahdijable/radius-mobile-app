import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/disable_schedule_api.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../reports/debt_cutoff_screen.dart' show DcDayChip;
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// ما انتهت به الورقة: الجدول بعد الحفظ/«شغّله الآن»/الإيقاف ونصّ الإشعار (ok = نجاحٌ تامّ)، أو null (أُغلقت بلا تغيير).
typedef DsSheetResult = ({DsItem item, String message, bool ok});

/// بدائل للاختبار.
typedef DsSaveFn = Future<DsResult<DsItem>> Function(String idx, DsBody body);
typedef DsActFn = Future<DsResult<DsItem>> Function(String idx);

/// «التعطيل المجدول» لمشترك (١٢ ديسمبر ٢٠٢٦): النوع (يوميّاً · أيّام محدّدة · مرّة واحدة)، الساعات، الأيّام، «حتى تاريخ»، ورسالةٌ
/// اختياريّة للمشترك بالمواعيد ⇒ [DisableScheduleApi.save]. وحين يكون له جدولٌ فعّال: حاله الآن من الخادم، و«شغّله الآن» (داخل فترةٍ
/// عطّلناه فيها) و«إيقاف الجدول». الخادم يقرأ المشترك من الشركة بجلسة الخلفيّة نفسها ويتحقّق ثانيةً.
Future<DsSheetResult?> showDisableScheduleSheet(
  BuildContext context, {
  required String idx,
  required String title,
  required String username,
  String? name,
  String? phone,
  DsItem? current,
  DsSaveFn? save,
  DsActFn? resume,
  DsActFn? stop,
  int Function()? now,
}) {
  return showAppSheet<DsSheetResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => DisableScheduleSheet(
      idx: idx,
      title: title,
      username: username,
      name: name,
      phone: phone,
      current: current,
      save: save,
      resume: resume,
      stop: stop,
      now: now,
    ),
  );
}

class DisableScheduleSheet extends StatefulWidget {
  const DisableScheduleSheet({
    super.key,
    required this.idx,
    required this.title,
    required this.username,
    this.name,
    this.phone,
    this.current,
    this.save,
    this.resume,
    this.stop,
    this.now,
  });
  final String idx;
  final String title;
  final String username;
  final String? name;
  final String? phone;
  final DsItem? current;
  final DsSaveFn? save;
  final DsActFn? resume;
  final DsActFn? stop;

  /// ساعةٌ بديلة للاختبار (ملّي).
  final int Function()? now;

  @override
  State<DisableScheduleSheet> createState() => _DisableScheduleSheetState();
}

class _DisableScheduleSheetState extends State<DisableScheduleSheet> {
  int _now() => (widget.now ?? () => DateTime.now().millisecondsSinceEpoch)();
  late final DsDraft _d = DsDraft.of(widget.current, _now());
  bool _busy = false;
  String? _err;

  void _set(VoidCallback f) => setState(() {
        f();
        _err = null;
      });

  Future<int?> _pickTime(int min, String help) async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: min ~/ 60, minute: min % 60),
      helpText: help,
      cancelText: tl('إلغاء'),
      confirmText: tl('تأكيد'),
    );
    return t == null ? null : t.hour * 60 + t.minute;
  }

  Future<DateTime?> _pickDay(DateTime initial, String help) async {
    final today = dsBagDay(_now());
    return showDatePicker(
      context: context,
      initialDate: initial.isBefore(today) ? today : initial,
      firstDate: today,
      lastDate: today.add(const Duration(days: 365)),
      helpText: help,
      cancelText: tl('إلغاء'),
      confirmText: tl('تأكيد'),
    );
  }

  Future<void> _save(DsSched s) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final body = dsBodyOf(s, username: widget.username, name: widget.name, phone: widget.phone, notify: _d.notify);
    final r = await (widget.save ?? DisableScheduleApi.save)(widget.idx, body);
    if (!mounted) return;
    if (r.ok && r.data != null) {
      final sent = r.extra?['sent'];
      final msg = !_d.notify
          ? tl('حُفظ الجدول')
          : (sent == true ? tl('حُفظ الجدول وأُرسلت الرسالة للمشترك') : tl('حُفظ الجدول — لم تُرسَل الرسالة للمشترك: لا رقم له أو لا قناة متاحة'));
      Navigator.of(context).pop<DsSheetResult>((item: r.data!, message: msg, ok: !_d.notify || sent == true));
      return;
    }
    setState(() {
      _busy = false;
      _err = r.message ?? tl('تعذّر الحفظ — أعد المحاولة');
    });
  }

  Future<void> _act(bool stop) async {
    if (_busy) return;
    if (stop) {
      final cut = widget.current?.disabledNow == true;
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tl('إيقاف جدول التعطيل؟')),
          content: Text(cut ? tl('هو معطّلٌ بسببه الآن — فسيُشغَّل.') : tl('لن يُعطَّل بعد الآن بهذا الجدول.')),
          actions: [
            TextButton(onPressed: () => Navigator.of(c).pop(false), child: Text(tl('تراجع'))),
            TextButton(
              key: const ValueKey('ds-stop-confirm'),
              onPressed: () => Navigator.of(c).pop(true),
              style: TextButton.styleFrom(foregroundColor: AppColors.error),
              child: Text(tl('إيقاف الجدول')),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() {
      _busy = true;
      _err = null;
    });
    final fn = stop ? (widget.stop ?? DisableScheduleApi.stop) : (widget.resume ?? DisableScheduleApi.resume);
    final r = await fn(widget.idx);
    if (!mounted) return;
    if (r.ok && r.data != null) {
      final res = '${r.extra?['result'] ?? ''}';
      final t = stop ? dsStopText(res) : dsResumeText(res);
      Navigator.of(context).pop<DsSheetResult>((item: r.data!, message: t.text, ok: t.ok));
      return;
    }
    setState(() {
      _busy = false;
      _err = r.message ?? tl('تعذّر — أعد المحاولة');
    });
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(bottom: Sp.x6),
        child: Text(t, style: AppType.label(color: AppColors.textMid).copyWith(fontWeight: FontWeight.w700)),
      );

  Widget _chips(List<Widget> c) => Wrap(spacing: Sp.xs, runSpacing: Sp.xs, children: c);

  /// زرّ اختيارٍ بنصّه (الساعة بالعربيّ أو التاريخ) — يتّسع ويلتفّ ولا يُقصّ.
  Widget _pick({required Key key, required IconData icon, required String text, required VoidCallback? onTap}) {
    return OutlinedButton.icon(
      key: key,
      onPressed: _busy ? null : onTap,
      icon: Icon(icon, size: 16),
      label: Text(text, softWrap: true),
      style: OutlinedButton.styleFrom(
        alignment: AlignmentDirectional.centerStart,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.x6),
      ),
    );
  }

  String _dayText(DateTime d) => '${d.year}/${d.month}/${d.day}';

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final cur = widget.current;
    final live = cur?.isLive == true;
    final muted = AppType.muted(color: AppColors.textMid);
    final chk = _d.check(_now());
    final s = chk.sched;
    final tone = cur == null ? DsTone.muted : dsTone(cur.state);
    final toneColor = switch (tone) { DsTone.cut => AppColors.warning, DsTone.bad => AppColors.error, DsTone.ok => AppColors.textHi, DsTone.muted => AppColors.textMid };
    return DesignSheet(
      key: const ValueKey('ds-sheet'),
      header: SheetHeaderBar(
        icon: LucideIcons.calendarOff300,
        title: tl('التعطيل المجدول'),
        subtitle: widget.title,
        subtitleMaxLines: 2,
        tint: AppColors.brand,
        tintBg: AppColors.brand.withValues(alpha: 0.12),
        onClose: () {
          if (!_busy) Navigator.of(context).pop();
        },
      ),
      footer: SheetFooterBar(
        key: const ValueKey('ds-save'),
        label: _busy ? tl('جارٍ الحفظ...') : (live ? tl('حفظ التعديل') : tl('حفظ الجدول')),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: !_busy && s != null,
        onPressed: s == null ? null : () => _save(s),
        above: !live
            ? null
            : Wrap(
                alignment: WrapAlignment.center,
                spacing: Sp.sm,
                children: [
                  if (cur!.canResume)
                    TextButton.icon(
                      key: const ValueKey('ds-resume'),
                      onPressed: _busy ? null : () => _act(false),
                      icon: const Icon(LucideIcons.play300, size: 16),
                      label: Text(tl('شغّله الآن')),
                    ),
                  TextButton.icon(
                    key: const ValueKey('ds-stop'),
                    onPressed: _busy ? null : () => _act(true),
                    icon: const Icon(LucideIcons.trash2300, size: 16),
                    label: Text(tl('إيقاف الجدول')),
                    style: TextButton.styleFrom(foregroundColor: AppColors.error),
                  ),
                ],
              ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (cur != null) ...[
            Container(
              key: const ValueKey('ds-current'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(
                color: (tone == DsTone.cut ? AppColors.warning : (live ? AppColors.brand : AppColors.textMid)).withValues(alpha: 0.08),
                border: Border.all(color: (tone == DsTone.cut ? AppColors.warning : (live ? AppColors.brand : AppColors.controlBorder)).withValues(alpha: 0.5)),
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(cur.summary, key: const ValueKey('ds-current-summary'), style: AppType.label(color: AppColors.textHi).copyWith(height: 1.45)),
                  const SizedBox(height: Sp.xxs),
                  Text(cur.stateText,
                      key: const ValueKey('ds-current-state'),
                      style: AppType.label(color: toneColor).copyWith(fontWeight: FontWeight.w700, height: 1.45)),
                ],
              ),
            ),
            const SizedBox(height: Sp.md),
          ],
          _label(tl('متى يُعطَّل')),
          _chips([
            DcDayChip(key: const ValueKey('ds-kind-daily'), label: tl('يوميّاً'), selected: _d.kind == DsKind.daily, onTap: () => _set(() => _d.kind = DsKind.daily)),
            DcDayChip(key: const ValueKey('ds-kind-weekly'), label: tl('أيّام محدّدة'), selected: _d.kind == DsKind.weekly, onTap: () => _set(() => _d.kind = DsKind.weekly)),
            DcDayChip(key: const ValueKey('ds-kind-once'), label: tl('مرّة واحدة'), selected: _d.kind == DsKind.once, onTap: () => _set(() => _d.kind = DsKind.once)),
          ]),
          const SizedBox(height: Sp.md),
          if (_d.kind == DsKind.weekly) ...[
            _label(tl('الأيّام')),
            _chips([
              for (final x in kDsWeekOrder)
                DcDayChip(
                  key: ValueKey('ds-day-$x'),
                  label: dsDayShort(x),
                  selected: _d.days.contains(x),
                  onTap: () => _set(() => _d.days.contains(x) ? _d.days.remove(x) : _d.days.add(x)),
                ),
            ]),
            const SizedBox(height: Sp.x6),
            Text(tl('يبدأ الإيقاف في اليوم المختار — وإن عبر منتصف الليل ينتهي صباح اليوم التالي.'), style: muted.copyWith(height: 1.45)),
            const SizedBox(height: Sp.md),
          ],
          if (_d.kind == DsKind.once) ...[
            _label(tl('من')),
            Wrap(spacing: Sp.sm, runSpacing: Sp.x6, children: [
              _pick(
                key: const ValueKey('ds-from-day'),
                icon: LucideIcons.calendarDays300,
                text: _dayText(_d.fromDay),
                onTap: () async {
                  final d = await _pickDay(_d.fromDay, tl('يوم بداية الإيقاف'));
                  if (d != null && mounted) _set(() => _d.fromDay = d);
                },
              ),
              _pick(
                key: const ValueKey('ds-from-time'),
                icon: LucideIcons.clock300,
                text: dsClockAr(_d.fromMin),
                onTap: () async {
                  final m = await _pickTime(_d.fromMin, tl('ساعة بداية الإيقاف'));
                  if (m != null && mounted) _set(() => _d.fromMin = m);
                },
              ),
            ]),
            const SizedBox(height: Sp.md),
            _label(tl('إلى')),
            Wrap(spacing: Sp.sm, runSpacing: Sp.x6, children: [
              _pick(
                key: const ValueKey('ds-to-day'),
                icon: LucideIcons.calendarDays300,
                text: _dayText(_d.toDay),
                onTap: () async {
                  final d = await _pickDay(_d.toDay, tl('يوم نهاية الإيقاف'));
                  if (d != null && mounted) _set(() => _d.toDay = d);
                },
              ),
              _pick(
                key: const ValueKey('ds-to-time'),
                icon: LucideIcons.clock300,
                text: dsClockAr(_d.toMin),
                onTap: () async {
                  final m = await _pickTime(_d.toMin, tl('ساعة نهاية الإيقاف'));
                  if (m != null && mounted) _set(() => _d.toMin = m);
                },
              ),
            ]),
          ] else ...[
            Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
              Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                _label(tl('من الساعة')),
                _pick(
                  key: const ValueKey('ds-start'),
                  icon: LucideIcons.clock300,
                  text: dsClockAr(_d.start),
                  onTap: () async {
                    final m = await _pickTime(_d.start, tl('ساعة بداية الإيقاف'));
                    if (m != null && mounted) _set(() => _d.start = m);
                  },
                ),
              ]),
              Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                _label(tl('إلى الساعة')),
                _pick(
                  key: const ValueKey('ds-end'),
                  icon: LucideIcons.clock300,
                  text: dsClockAr(_d.end),
                  onTap: () async {
                    final m = await _pickTime(_d.end, tl('ساعة نهاية الإيقاف'));
                    if (m != null && mounted) _set(() => _d.end = m);
                  },
                ),
              ]),
            ]),
            if (_d.crossesMidnight) ...[
              const SizedBox(height: Sp.x6),
              Text(tl('تنتهي في اليوم التالي'), key: const ValueKey('ds-next-day'), style: muted),
            ],
            const SizedBox(height: Sp.md),
            _label(tl('إلى متى')),
            _chips([
              DcDayChip(key: const ValueKey('ds-until-off'), label: tl('مستمرّ'), selected: !_d.untilOn, onTap: () => _set(() => _d.untilOn = false)),
              DcDayChip(
                key: const ValueKey('ds-until-on'),
                label: tl('حتى تاريخ'),
                selected: _d.untilOn,
                onTap: () => _set(() {
                  _d.untilOn = true;
                  _d.until ??= dsYmd(dsBagDay(_now()).add(const Duration(days: 30)));
                }),
              ),
            ]),
            if (_d.untilOn) ...[
              const SizedBox(height: Sp.x6),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: _pick(
                  key: const ValueKey('ds-until-day'),
                  icon: LucideIcons.calendarDays300,
                  text: _d.until == null ? tl('اختر آخر يوم') : tl('آخر يوم: {0}', [_d.until!.replaceAll('-', '/')]),
                  onTap: () async {
                    final init = dsYmdStart(_d.until) == null ? dsBagDay(_now()) : DateTime.parse(_d.until!);
                    final d = await _pickDay(init, tl('آخر يومٍ للجدول'));
                    if (d != null && mounted) _set(() => _d.until = dsYmd(d));
                  },
                ),
              ),
            ],
          ],
          const SizedBox(height: Sp.md),
          // ما سيحدث — بنصّ الخادم حرفاً
          Container(
            key: const ValueKey('ds-preview'),
            padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
            decoration: BoxDecoration(
              color: (s != null ? AppColors.brand : AppColors.warning).withValues(alpha: 0.08),
              border: Border.all(color: (s != null ? AppColors.brand : AppColors.warning).withValues(alpha: 0.4)),
              borderRadius: BorderRadius.circular(R.sm),
            ),
            child: s == null
                ? Text(chk.why ?? '', key: const ValueKey('ds-why'), style: AppType.label(color: AppColors.warning).copyWith(fontWeight: FontWeight.w700, height: 1.45))
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tl('يُعطَّل {0}', [dsSummaryText(s)]),
                          key: const ValueKey('ds-preview-text'), style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700, height: 1.45)),
                      const SizedBox(height: Sp.xxs),
                      Text(
                        s.kind == DsKind.once
                            ? tl('عند البداية يُعطَّل الحساب وتُفصل جلسته، وعند النهاية يُشغَّل تلقائيّاً. إن كان معطّلاً قبل موعده فلا يُمسّ.')
                            : tl('ببداية كلّ فترة يُعطَّل الحساب وتُفصل جلسته، وبنهايتها يُشغَّل تلقائيّاً. إن كان معطّلاً قبل موعده فلا يُمسّ.'),
                        style: muted.copyWith(height: 1.45),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: Sp.sm),
          InkWell(
            key: const ValueKey('ds-notify'),
            borderRadius: BorderRadius.circular(R.sm),
            onTap: _busy ? null : () => _set(() => _d.notify = !_d.notify),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Sp.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 32,
                    height: 24,
                    child: Checkbox(
                      value: _d.notify,
                      onChanged: _busy ? null : (v) => _set(() => _d.notify = v == true),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                  const SizedBox(width: Sp.x6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tl('أرسل للمشترك رسالةً بالمواعيد الآن'), style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
                        Text(tl('مرّةً واحدة — بواتساب أو تلغرام أو تطبيقه، والمستثنون من الرسائل لا تصلهم'), style: muted.copyWith(height: 1.4)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_d.notify && s != null) ...[
            const SizedBox(height: Sp.x6),
            Container(
              key: const ValueKey('ds-notice'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(
                color: AppColors.surface,
                border: Border.all(color: AppColors.border),
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Text(dsNoticeText(s), textDirection: TextDirection.rtl, style: muted.copyWith(height: 1.5)),
            ),
          ],
          if (_err != null) ...[
            const SizedBox(height: Sp.md),
            Text(_err!, key: const ValueKey('ds-error'), style: AppType.muted(color: AppColors.error).copyWith(height: 1.45)),
          ],
        ],
      ),
    );
  }
}
