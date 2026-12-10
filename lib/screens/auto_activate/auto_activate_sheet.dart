import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/auto_activate_api.dart';
import '../../core/util/arabic_text.dart' show latinDigits;
import '../../core/util/format.dart' show kCurrencyCode;
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../reports/debt_cutoff_screen.dart' show DcDayChip;
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// ما انتهت به الورقة: القاعدة بعد الحفظ/الإلغاء لهالمرّة، أو removed (أُوقف)، أو null (أُغلقت بلا تغيير).
typedef AaSheetResult = ({AaRule? rule, bool removed});

/// بدائل للاختبار.
typedef AaSaveFn = Future<AaResult<AaRule>> Function(String idx,
    {required AaMode mode, required bool repeat, DateTime? runAt, required AaPayment payment, int? partialAmount, required int notifyDays});
typedef AaSkipFn = Future<AaResult<AaRule>> Function(String idx, bool skip);
typedef AaRemoveFn = Future<AaResult<bool>> Function(String idx);

/// «التفعيل التلقائي» لمشترك (١٠ ديسمبر ٢٠٢٦): متى (عند انتهاء اشتراكه: كلّ مرّة/مرّة وحدة · أو بتاريخٍ وساعة)، الدفع (دين · نقداً ·
/// جزئي بمبلغ)، والإشعار قبل التفعيل بالأيّام (0 = قبله بـ٣ ساعات) ⇒ [AutoActivateApi.save]. وحين تكون له قاعدة: حالها وآخر نتيجة،
/// «ألغِ هذه المرّة/تراجع» و«إيقاف التفعيل التلقائي». الخادم يقرأ المشترك من الشركة ويحسب الموعد منه.
Future<AaSheetResult?> showAutoActivateSheet(
  BuildContext context, {
  required String idx,
  required String title,
  AaRule? current,
  int notifyDaysMax = 30,
  bool frozen = false,
  AaSaveFn? save,
  AaSkipFn? skip,
  AaRemoveFn? remove,
}) {
  return showAppSheet<AaSheetResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => AutoActivateSheet(
      idx: idx,
      title: title,
      current: current,
      notifyDaysMax: notifyDaysMax,
      frozen: frozen,
      save: save,
      skip: skip,
      remove: remove,
    ),
  );
}

class AutoActivateSheet extends StatefulWidget {
  const AutoActivateSheet({
    super.key,
    required this.idx,
    required this.title,
    this.current,
    this.notifyDaysMax = 30,
    this.frozen = false,
    this.save,
    this.skip,
    this.remove,
  });
  final String idx;
  final String title;
  final AaRule? current;
  final int notifyDaysMax;
  final bool frozen;
  final AaSaveFn? save;
  final AaSkipFn? skip;
  final AaRemoveFn? remove;

  @override
  State<AutoActivateSheet> createState() => _AutoActivateSheetState();
}

class _AutoActivateSheetState extends State<AutoActivateSheet> {
  late AaMode _mode = widget.current?.mode ?? AaMode.expiry;
  late bool _repeat = widget.current == null ? true : (widget.current!.mode == AaMode.date ? true : widget.current!.repeat);
  late DateTime? _runAt = widget.current?.mode == AaMode.date ? widget.current!.runAt?.toLocal() : null;
  late AaPayment _payment = widget.current?.payment ?? AaPayment.debt;
  late final _partialCtl = TextEditingController(
      text: (widget.current?.partialAmount ?? 0) > 0 ? '${widget.current!.partialAmount}' : '');
  late int? _notify = widget.current?.notifyDays ?? 1;
  late final _notifyCtl = TextEditingController(text: '${widget.current?.notifyDays ?? 1}');
  bool _busy = false;
  String? _err;

  @override
  void dispose() {
    _partialCtl.dispose();
    _notifyCtl.dispose();
    super.dispose();
  }

  int? get _partial {
    final s = latinDigits(_partialCtl.text).replaceAll(RegExp(r'\D'), '');
    final n = int.tryParse(s);
    return n != null && n > 0 && n <= 10000000 ? n : null;
  }

  bool get _partialBad => _payment == AaPayment.partial && _partial == null;
  bool get _runBad => _mode == AaMode.date && (_runAt == null || _runAt!.isBefore(DateTime.now().add(const Duration(minutes: 5))));
  bool get _notifyBad => _notify == null || _notify! < 0 || _notify! > widget.notifyDaysMax;

  Future<void> _pickRunAt() async {
    final now = DateTime.now();
    final base = _runAt ?? now.add(const Duration(days: 1));
    final d = await showDatePicker(
      context: context,
      initialDate: DateTime(base.year, base.month, base.day),
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
      helpText: tl('يوم التفعيل'),
      cancelText: tl('إلغاء'),
      confirmText: tl('تأكيد'),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: base.hour, minute: base.minute),
      helpText: tl('ساعة التفعيل'),
      cancelText: tl('إلغاء'),
      confirmText: tl('تأكيد'),
    );
    if (t == null || !mounted) return;
    setState(() {
      _runAt = DateTime(d.year, d.month, d.day, t.hour, t.minute);
      _err = null;
    });
  }

  Future<void> _save() async {
    if (_busy || _partialBad || _runBad || _notifyBad) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final fn = widget.save ?? AutoActivateApi.save;
    final r = await fn(
      widget.idx,
      mode: _mode,
      repeat: _mode == AaMode.expiry ? _repeat : false,
      runAt: _mode == AaMode.date ? _runAt : null,
      payment: _payment,
      partialAmount: _payment == AaPayment.partial ? _partial : null,
      notifyDays: _notify ?? 1,
    );
    if (!mounted) return;
    if (r.ok && r.data != null) {
      Navigator.of(context).pop<AaSheetResult>((rule: r.data, removed: false));
      return;
    }
    setState(() {
      _busy = false;
      _err = r.message ?? tl('تعذّر الحفظ — أعد المحاولة');
    });
  }

  Future<void> _skip(bool on) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final r = await (widget.skip ?? AutoActivateApi.skip)(widget.idx, on);
    if (!mounted) return;
    if (r.ok && r.data != null) {
      Navigator.of(context).pop<AaSheetResult>((rule: r.data, removed: false));
      return;
    }
    setState(() {
      _busy = false;
      _err = r.message ?? tl('تعذّر — أعد المحاولة');
    });
  }

  Future<void> _stop() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final r = await (widget.remove ?? AutoActivateApi.remove)(widget.idx);
    if (!mounted) return;
    if (r.ok) {
      Navigator.of(context).pop<AaSheetResult>((rule: null, removed: true));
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

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final cur = widget.current;
    final muted = AppType.muted(color: AppColors.textMid);
    final head = cur == null ? null : aaHeadline(cur);
    final last = cur == null ? null : aaLastText(cur);
    final canSave = !_busy && !widget.frozen && !_partialBad && !_runBad && !_notifyBad;
    return DesignSheet(
      key: const ValueKey('aa-sheet'),
      header: SheetHeaderBar(
        icon: LucideIcons.calendarClock300,
        title: tl('التفعيل التلقائي'),
        subtitle: widget.title,
        subtitleMaxLines: 2,
        tint: AppColors.brand,
        tintBg: AppColors.brand.withValues(alpha: 0.12),
        onClose: () {
          if (!_busy) Navigator.of(context).pop();
        },
      ),
      footer: SheetFooterBar(
        key: const ValueKey('aa-save'),
        label: _busy ? tl('جارٍ الحفظ...') : (cur == null ? tl('تشغيل التفعيل التلقائي') : tl('حفظ التعديل')),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: canSave,
        onPressed: _save,
        above: cur == null
            ? null
            : Wrap(
                alignment: WrapAlignment.center,
                spacing: Sp.sm,
                children: [
                  if (cur.enabled && cur.nextAt != null)
                    TextButton.icon(
                      key: const ValueKey('aa-skip'),
                      onPressed: _busy || widget.frozen ? null : () => _skip(!cur.skipped),
                      icon: Icon(cur.skipped ? LucideIcons.undo2300 : LucideIcons.skipForward300, size: 16),
                      label: Text(cur.skipped ? tl('تراجع') : tl('ألغِ هذه المرّة')),
                    ),
                  TextButton.icon(
                    key: const ValueKey('aa-stop'),
                    onPressed: _busy ? null : _stop,
                    icon: const Icon(LucideIcons.trash2300, size: 16),
                    label: Text(tl('إيقاف التفعيل التلقائي')),
                    style: TextButton.styleFrom(foregroundColor: AppColors.error),
                  ),
                ],
              ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (head != null) ...[
            Container(
              key: const ValueKey('aa-current'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(
                color: (head.ok ? AppColors.brand : AppColors.textMid).withValues(alpha: 0.08),
                border: Border.all(color: (head.ok ? AppColors.brand : AppColors.controlBorder).withValues(alpha: 0.5)),
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(head.text, style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700, height: 1.45)),
                  if (last != null) ...[
                    const SizedBox(height: Sp.xxs),
                    Text(last,
                        key: const ValueKey('aa-last'),
                        style: AppType.muted(color: cur!.lastStatus == 'applied' ? AppColors.success : AppColors.warning).copyWith(height: 1.4)),
                  ],
                ],
              ),
            ),
            const SizedBox(height: Sp.md),
          ],
          if (widget.frozen) ...[
            Text(tl('التفعيل التلقائي موقوفٌ مؤقّتاً.'), style: AppType.muted(color: AppColors.warning)),
            const SizedBox(height: Sp.md),
          ],
          _label(tl('متى يتفعّل')),
          _chips([
            DcDayChip(key: const ValueKey('aa-mode-expiry'), label: tl('عند انتهاء اشتراكه'), selected: _mode == AaMode.expiry,
                onTap: () => setState(() { _mode = AaMode.expiry; _err = null; })),
            DcDayChip(key: const ValueKey('aa-mode-date'), label: tl('بتاريخ'), selected: _mode == AaMode.date,
                onTap: () => setState(() { _mode = AaMode.date; _err = null; })),
          ]),
          const SizedBox(height: Sp.x6),
          if (_mode == AaMode.expiry)
            _chips([
              DcDayChip(key: const ValueKey('aa-repeat-each'), label: tl('كلّ مرّة ينتهي'), selected: _repeat, onTap: () => setState(() => _repeat = true)),
              DcDayChip(key: const ValueKey('aa-repeat-once'), label: tl('مرّة وحدة'), selected: !_repeat, onTap: () => setState(() => _repeat = false)),
            ])
          else
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                key: const ValueKey('aa-run-at'),
                onPressed: _busy ? null : _pickRunAt,
                icon: const Icon(LucideIcons.calendarDays300, size: 16),
                label: Text(_runAt == null ? tl('اختر اليوم والساعة') : aaWhen(_runAt)),
              ),
            ),
          const SizedBox(height: Sp.x6),
          Text(
            _mode == AaMode.expiry
                ? tl('يُفعَّل قبل انتهائه بدقائق بباقته نفسها — وإن جدّدته يدويّاً قبل ذلك فلن يتكرّر.')
                : (_runAt != null && _runBad ? tl('يجب أن يكون موعد التفعيل بعد خمس دقائق على الأقلّ') : tl('يتفعّل مرّة وحدة بالموعد بنفس باقته.')),
            style: muted.copyWith(height: 1.45),
          ),
          const SizedBox(height: Sp.md),
          _label(tl('الدفع')),
          _chips([
            DcDayChip(key: const ValueKey('aa-pay-debt'), label: tl('دين على المشترك'), selected: _payment == AaPayment.debt,
                onTap: () => setState(() { _payment = AaPayment.debt; _err = null; })),
            DcDayChip(key: const ValueKey('aa-pay-cash'), label: tl('نقداً'), selected: _payment == AaPayment.cash,
                onTap: () => setState(() { _payment = AaPayment.cash; _err = null; })),
            DcDayChip(key: const ValueKey('aa-pay-partial'), label: tl('جزئي'), selected: _payment == AaPayment.partial,
                onTap: () => setState(() { _payment = AaPayment.partial; _err = null; })),
          ]),
          if (_payment == AaPayment.partial) ...[
            const SizedBox(height: Sp.x6),
            Wrap(
              spacing: Sp.sm,
              runSpacing: Sp.x6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(tl('المبلغ المستلم'), style: muted),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 130,
                      child: TextField(
                        key: const ValueKey('aa-partial'),
                        controller: _partialCtl,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        textDirection: TextDirection.ltr,
                        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9٠-٩]')), LengthLimitingTextInputFormatter(8)],
                        onChanged: (_) => setState(() => _err = null),
                        style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: '10000',
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: Sp.xs, vertical: Sp.sm),
                        ),
                      ),
                    ),
                    const SizedBox(width: Sp.x6),
                    Text(tl('{0} والباقي دين', [kCurrencyCode]), style: muted),
                  ],
                ),
              ],
            ),
          ],
          const SizedBox(height: Sp.md),
          _label(tl('يصلك إشعار قبل التفعيل')),
          _chips([
            for (final d in kAaNotifyChoices)
              DcDayChip(
                key: ValueKey('aa-notify-$d'),
                label: switch (d) { 0 => tl('نفس اليوم'), 1 => tl('يوم'), 2 => tl('يومين'), _ => tl('{0} أيّام', [d]) },
                selected: _notify == d,
                onTap: () => setState(() {
                  _notify = d;
                  _notifyCtl.text = '$d';
                  _err = null;
                }),
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 56,
                  child: TextField(
                    key: const ValueKey('aa-notify-days'),
                    controller: _notifyCtl,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    textDirection: TextDirection.ltr,
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9٠-٩]')), LengthLimitingTextInputFormatter(2)],
                    onChanged: (v) => setState(() {
                      _notify = int.tryParse(latinDigits(v));
                      _err = null;
                    }),
                    style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
                    decoration: const InputDecoration(
                      isDense: true,
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(horizontal: Sp.xs, vertical: Sp.sm),
                    ),
                  ),
                ),
                const SizedBox(width: Sp.x6),
                Text(tl('يوم'), style: muted),
              ],
            ),
          ]),
          const SizedBox(height: Sp.x6),
          Text(
            _notifyBad
                ? tl('من 0 إلى {0} يوماً', [widget.notifyDaysMax])
                : tl('{0} — نهاراً، لك ولموظّفيك الذين لديهم صلاحيّته', [aaNotifyLabel(_notify ?? 1)]),
            key: const ValueKey('aa-notify-hint'),
            style: (_notifyBad ? AppType.muted(color: AppColors.error) : muted).copyWith(height: 1.45),
          ),
          if (_err != null) ...[
            const SizedBox(height: Sp.md),
            Text(_err!, key: const ValueKey('aa-error'), style: AppType.muted(color: AppColors.error).copyWith(height: 1.45)),
          ],
        ],
      ),
    );
  }
}
