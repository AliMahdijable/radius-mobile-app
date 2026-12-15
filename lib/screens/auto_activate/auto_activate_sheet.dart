import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/auto_activate_api.dart';
import '../../api/debt_cutoff_manual_api.dart' show DcmMode;
import '../../core/util/arabic_text.dart' show latinDigits;
import '../../core/util/format.dart' show formatIQD, kCurrencyCode;
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../reports/debt_cutoff_screen.dart' show DcDayChip;
import '../subscribers/sheets/debt_due_section.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// ما انتهت به الورقة: القاعدة بعد الحفظ/الإلغاء لهالمرّة، أو removed (أُوقف)، أو null (أُغلقت بلا تغيير).
typedef AaSheetResult = ({AaRule? rule, bool removed});

/// بدائل للاختبار.
typedef AaSaveFn = Future<AaResult<AaRule>> Function(String idx,
    {required AaMode mode,
    required bool repeat,
    DateTime? runAt,
    required AaPayment payment,
    int? partialAmount,
    required int notifyDays,
    int? dueDays,
    DcmMode? dueMode,
    int? maxDebt});
typedef AaSkipFn = Future<AaResult<AaRule>> Function(String idx, bool skip);
typedef AaRemoveFn = Future<AaResult<bool>> Function(String idx);

/// «التفعيل التلقائي» لمشترك (١٠ ديسمبر ٢٠٢٦): متى (عند انتهاء اشتراكه: كلّ مرّة/مرّة وحدة · أو بتاريخٍ وساعة)، الدفع (دين · نقداً ·
/// جزئي بمبلغ)، والإشعار قبل التفعيل بالأيّام (0 = قبله بـ٣ ساعات) ⇒ [AutoActivateApi.save]. وحين تكون له قاعدة: حالها وآخر نتيجة،
/// «ألغِ هذه المرّة/تراجع» و«إيقاف التفعيل التلقائي». الخادم يقرأ المشترك من الشركة ويحسب الموعد منه.
///
/// [free] (١٥ ديسمبر، «اليوزرات الفري» — المالك: «ينطفي بوقته وسقف الدين اختياري»): «التجديد التلقائي — فري» — بيع شهرٍ عند انتهاء
/// «مدفوع حتى» وحده (لا «بتاريخ» ولا «موعد تسديد»)، و«سقف الدين» اختياريّ. قاعدةٌ قائمة بـkind «free» تفتح بهذا الوضع وحدها.
Future<AaSheetResult?> showAutoActivateSheet(
  BuildContext context, {
  required String idx,
  required String title,
  String? username,
  AaRule? current,
  int notifyDaysMax = 30,
  bool frozen = false,
  bool free = false,
  AaSaveFn? save,
  AaSkipFn? skip,
  AaRemoveFn? remove,
  DueFetch? dueFetch,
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
      username: username,
      current: current,
      notifyDaysMax: notifyDaysMax,
      frozen: frozen,
      free: free,
      save: save,
      skip: skip,
      remove: remove,
      dueFetch: dueFetch,
    ),
  );
}

class AutoActivateSheet extends StatefulWidget {
  const AutoActivateSheet({
    super.key,
    required this.idx,
    required this.title,
    this.username,
    this.current,
    this.notifyDaysMax = 30,
    this.frozen = false,
    this.free = false,
    this.save,
    this.skip,
    this.remove,
    this.dueFetch,
  });
  final String idx;
  final String title;

  /// يوزرٌ فري (من قسم «اليوزرات الفري»): «التجديد التلقائي — فري».
  final bool free;

  /// يوزر المشترك — «موعد التسديد» يعرفه به (ايرث لنك)؛ null ⇒ يوزر القاعدة القائمة.
  final String? username;
  final AaRule? current;
  final int notifyDaysMax;
  final bool frozen;
  final AaSaveFn? save;
  final AaSkipFn? skip;
  final AaRemoveFn? remove;

  /// بديلٌ للاختبار لقراءة «موعد التسديد» (اقتراح الخادم).
  final DueFetch? dueFetch;

  @override
  State<AutoActivateSheet> createState() => _AutoActivateSheetState();
}

class _AutoActivateSheetState extends State<AutoActivateSheet> {
  // «التجديد التلقائي — فري»: من قسم الفري، أو قاعدةٌ قائمة يعرفها الخادم فريّاً (فُتحت من صفحة المشترك أو القائمة)
  late final bool _isFree = widget.free || (widget.current?.isFree ?? false);
  late AaMode _mode = _isFree ? AaMode.expiry : (widget.current?.mode ?? AaMode.expiry);
  late bool _repeat = widget.current == null ? true : (widget.current!.mode == AaMode.date ? true : widget.current!.repeat);
  late DateTime? _runAt = widget.current?.mode == AaMode.date ? widget.current!.runAt?.toLocal() : null;
  late AaPayment _payment = widget.current?.payment ?? AaPayment.debt;
  late final _partialCtl = TextEditingController(
      text: (widget.current?.partialAmount ?? 0) > 0 ? '${widget.current!.partialAmount}' : '');
  late int? _notify = widget.current?.notifyDays ?? 1;
  late final _notifyCtl = TextEditingController(text: '${widget.current?.notifyDays ?? 1}');
  // «سقف الدين» للفري (اختياريّ): فارغ = بلا سقف
  late final _maxDebtCtl = TextEditingController(text: (widget.current?.maxDebt ?? 0) > 0 ? '${widget.current!.maxDebt}' : '');
  // «موعد التسديد» بعد التفعيل (١٤ ديسمبر — المالك: «لازم نكمل كلشي حبي»): لدفعٍ يبقى فيه دين (دين/جزئي) — بعد كم يوم و«إن لم يسدّد بالموعد»
  // كنافذة التجديد؛ الاقتراح من الخادم (أو القاعدة القائمة)، والمحرّك يضبطه بعد التفعيل.
  late final DebtDueController _due = DebtDueController(
    idx: widget.idx,
    username: (widget.username ?? widget.current?.username ?? '').trim(),
    fetch: widget.dueFetch,
    initialDays: widget.current?.dueDays,
    initialMode: widget.current?.dueMode,
  );
  bool _busy = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    // الفري بلا «موعد تسديد» (الخادم لا يضبطه للفري) ⇒ لا قراءة
    if (_payment != AaPayment.cash && !_isFree) _due.ensureLoaded();
  }

  @override
  void dispose() {
    _partialCtl.dispose();
    _notifyCtl.dispose();
    _maxDebtCtl.dispose();
    _due.dispose();
    super.dispose();
  }

  void _pay(AaPayment p) => setState(() {
        _payment = p;
        _err = null;
        if (p != AaPayment.cash && !_isFree) _due.ensureLoaded();
      });

  int? get _partial {
    final s = latinDigits(_partialCtl.text).replaceAll(RegExp(r'\D'), '');
    final n = int.tryParse(s);
    return n != null && n > 0 && n <= 10000000 ? n : null;
  }

  bool get _partialBad => _payment == AaPayment.partial && _partial == null;
  bool get _runBad => _mode == AaMode.date && (_runAt == null || _runAt!.isBefore(DateTime.now().add(const Duration(minutes: 5))));
  bool get _notifyBad => _notify == null || _notify! < 0 || _notify! > widget.notifyDaysMax;

  /// سقف الدين: فارغ ⇒ null (بلا سقف)؛ وإلّا من ١ إلى [kAaMaxDebtMax] (كالخادم).
  int? get _maxDebt {
    final s = latinDigits(_maxDebtCtl.text).replaceAll(RegExp(r'\D'), '');
    return s.isEmpty ? null : int.tryParse(s);
  }

  bool get _maxDebtBad {
    if (!_isFree) return false;
    final hasText = latinDigits(_maxDebtCtl.text).replaceAll(RegExp(r'\D'), '').isNotEmpty;
    final n = _maxDebt;
    return hasText && (n == null || n < 1 || n > kAaMaxDebtMax);
  }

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
    if (_busy || _partialBad || _runBad || _notifyBad || _maxDebtBad) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final fn = widget.save ?? AutoActivateApi.save;
    // الفري: عند انتهاء «مدفوع حتى» وحده (الخادم يرفض غيره)، بلا «موعد تسديد»، و«سقف الدين» إن كُتب
    final mode = _isFree ? AaMode.expiry : _mode;
    final withDue = !_isFree && _payment != AaPayment.cash;
    final r = await fn(
      widget.idx,
      mode: mode,
      repeat: mode == AaMode.expiry ? _repeat : false,
      runAt: mode == AaMode.date ? _runAt : null,
      payment: _payment,
      partialAmount: _payment == AaPayment.partial ? _partial : null,
      notifyDays: _notify ?? 1,
      // «موعد التسديد» اختياريّ: بلا موعد ⇒ null (لا يُضبط بعد التفعيل)
      dueDays: withDue ? _due.ruleDaysOrNull : null,
      dueMode: withDue && _due.ruleDaysOrNull != null ? _due.mode : null,
      maxDebt: _isFree ? _maxDebt : null,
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
    final canSave = !_busy && !widget.frozen && !_partialBad && !_runBad && !_notifyBad && !_maxDebtBad;
    final free = _isFree;
    return DesignSheet(
      key: const ValueKey('aa-sheet'),
      header: SheetHeaderBar(
        icon: LucideIcons.calendarClock300,
        title: free ? tl('التجديد التلقائي — فري') : tl('التفعيل التلقائي'),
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
        label: _busy
            ? tl('جارٍ الحفظ...')
            : (cur != null ? tl('حفظ التعديل') : (free ? tl('تشغيل التجديد التلقائي') : tl('تشغيل التفعيل التلقائي'))),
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
                    label: Text(free ? tl('إيقاف التجديد التلقائي') : tl('إيقاف التفعيل التلقائي')),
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
            Text(free ? tl('التجديد التلقائي موقوفٌ مؤقّتاً.') : tl('التفعيل التلقائي موقوفٌ مؤقّتاً.'), style: AppType.muted(color: AppColors.warning)),
            const SizedBox(height: Sp.md),
          ],
          _label(free ? tl('متى يُجدَّد') : tl('متى يتفعّل')),
          // الفري: عند انتهاء «مدفوع حتى» وحده (لا «بتاريخ») — الخادم يرفض غيره
          if (!free) ...[
            _chips([
              DcDayChip(key: const ValueKey('aa-mode-expiry'), label: tl('عند انتهاء اشتراكه'), selected: _mode == AaMode.expiry,
                  onTap: () => setState(() { _mode = AaMode.expiry; _err = null; })),
              DcDayChip(key: const ValueKey('aa-mode-date'), label: tl('بتاريخ'), selected: _mode == AaMode.date,
                  onTap: () => setState(() { _mode = AaMode.date; _err = null; })),
            ]),
            const SizedBox(height: Sp.x6),
          ],
          if (_mode == AaMode.expiry)
            _chips([
              DcDayChip(key: const ValueKey('aa-repeat-each'), label: free ? tl('كلّ شهر') : tl('كلّ مرّة ينتهي'), selected: _repeat,
                  onTap: () => setState(() => _repeat = true)),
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
            free
                ? tl('يُباع له شهرٌ بسعره قبل انتهاء «مدفوع حتى» بدقائق، كبيعك بيدك — وإن تعذّر البيع أو بلغ دينه السقف يُطفأ بموعده كالمعتاد.')
                : _mode == AaMode.expiry
                    ? tl('يُفعَّل قبل انتهائه بدقائق بباقته نفسها — وإن جدّدته يدويّاً قبل ذلك فلن يتكرّر.')
                    : (_runAt != null && _runBad ? tl('يجب أن يكون موعد التفعيل بعد خمس دقائق على الأقلّ') : tl('يتفعّل مرّة وحدة بالموعد بنفس باقته.')),
            key: const ValueKey('aa-when-hint'),
            style: muted.copyWith(height: 1.45),
          ),
          const SizedBox(height: Sp.md),
          _label(tl('الدفع')),
          _chips([
            DcDayChip(key: const ValueKey('aa-pay-debt'), label: tl('دين على المشترك'), selected: _payment == AaPayment.debt,
                onTap: () => _pay(AaPayment.debt)),
            DcDayChip(key: const ValueKey('aa-pay-cash'), label: tl('نقداً'), selected: _payment == AaPayment.cash,
                onTap: () => _pay(AaPayment.cash)),
            DcDayChip(key: const ValueKey('aa-pay-partial'), label: tl('جزئي'), selected: _payment == AaPayment.partial,
                onTap: () => _pay(AaPayment.partial)),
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
          // «سقف الدين» للفري (اختياريّ — المالك: «وسقف الدين اختياري»): فارغ = بلا سقف
          if (free) ...[
            const SizedBox(height: Sp.md),
            _label(tl('سقف الدين (اختياري)')),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 150,
                  child: TextField(
                    key: const ValueKey('aa-max-debt'),
                    controller: _maxDebtCtl,
                    enabled: !_busy && !widget.frozen,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    textDirection: TextDirection.ltr,
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9٠-٩]')), LengthLimitingTextInputFormatter(9)],
                    onChanged: (_) => setState(() => _err = null),
                    style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: tl('بلا سقف'),
                      border: const OutlineInputBorder(),
                      contentPadding: const EdgeInsets.symmetric(horizontal: Sp.xs, vertical: Sp.sm),
                    ),
                  ),
                ),
                const SizedBox(width: Sp.x6),
                Text(kCurrencyCode, style: muted),
              ],
            ),
            const SizedBox(height: Sp.x6),
            Text(
              _maxDebtBad
                  ? tl('اكتب مبلغاً من 1 إلى {0} أو اتركه فارغاً', [formatIQD(kAaMaxDebtMax)])
                  : tl('إذا بلغ دينه هذا المبلغ لا يُجدَّد ويُطفأ بموعده — اتركه فارغاً بلا سقف.'),
              key: const ValueKey('aa-max-debt-hint'),
              style: (_maxDebtBad ? AppType.muted(color: AppColors.error) : muted).copyWith(height: 1.45),
            ),
          ],
          // «موعد التسديد» لا يُضبط للفري (الخادم يتجاهله)
          if (_payment != AaPayment.cash && !free) ...[
            const SizedBox(height: Sp.md),
            DebtDueSection(key: const ValueKey('aa-due'), controller: _due, relative: true, enabled: !_busy && !widget.frozen),
          ],
          const SizedBox(height: Sp.md),
          _label(free ? tl('يصلك إشعار قبل التجديد') : tl('يصلك إشعار قبل التفعيل')),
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
                : tl('{0} — نهاراً، لك ولموظّفيك الذين لديهم صلاحيّته', [aaNotifyLabel(_notify ?? 1, free: free)]),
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
