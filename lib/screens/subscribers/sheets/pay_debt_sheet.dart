import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/subscribers_api.dart';
import '../../../core/util/format.dart';
import '../../../core/util/amount_input.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../models/subscriber.dart';
import '../../../services/merged_mode.dart';
import '../../../services/manual_wa_prefs.dart';
import '../../../services/manual_wa_sender.dart';
import '../../../services/op_wa_notice.dart';
import '../../../services/receipt_service.dart';
import '../../../services/subscriber_events.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '_print_receipt_checkbox.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/print_feedback.dart';
import '../../../widgets/merged_write_lock.dart';
import '../../../services/transfer_pay.dart';
import '../../../widgets/paid_via_picker.dart';
import '../../../services/op_date.dart';
import '../../../widgets/op_date_picker.dart';
import '../../../services/employee_visibility.dart';
import '../../../services/pay_discount.dart';
import '../../../api/op_date_api.dart';
import '../../../widgets/pay_discount_box.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Bottom sheet for paying down a subscriber's debt — port of v1's
/// `_showPayDebtSheet` from mobile-app/lib/screens/subscribers/
/// subscriber_details_screen.dart. Layout:
///   1. Current-debt hero box with a progress bar that fills as the
///      amount field grows (so the admin sees how close they are to
///      clearing the debt at a glance).
///   2. Amount field + thousands formatter.
///   3. Quick chips (5k / 10k / 15k / 25k / 50k) filtered to < debt.
///      Chips ADD to the field (tap 25k twice → 50k) — matches v1.
///   4. 'تسديد كامل الدين' toggle that locks the field to debtAbs.
///   5. Optional notes — appended to the activity log + receipt.
///   6. Live 'بعد التسديد' preview row.
///   7. Submit → /api/v2/subscribers/:idx/pay-debt.
///
/// Returns true on success so the caller can refresh local state.
/// ⚠️ **يُمنَع فتحه على نسخةٍ محفوظة** (`offlineSnapshotAt != null`).
///
/// والمنع لا التحذير: الإرسال يفشل بلا شبكة على أيّ حال، فلا يُفقَد
/// شيء بالمنع. أمّا الضرر فليس في الإرسال بل فيما قبله — رقمُ دينٍ
/// قديم يُقرأ فيُنطَق أمام الزبون ويُطبَع على وصل. وشيتُ التسديد هو
/// بالضبط الموضع الذي تتحوّل فيه اللقطة البائتة إلى رقمٍ مُلزِم.
///
/// ويبقى كلّ شيءٍ آخر مقروءاً بلا نت — وهو غرض الكاش أصلاً.
Future<bool?> showPayDebtSheet(BuildContext context, Subscriber sub, {int? initialAmount}) {
  if (mergedWriteBlocked(context, sub, money: true)) return Future.value(false);
  // ⚠️ حارسٌ قبل العرض لا داخله: الشيت المفتوح يحمل الرقم القديم في
  // حالته، فلا يكفي أن نُعطّل زرّ الإرسال.
  if (SubscribersApi.offlineSnapshotAt != null) {
    showSheetSnack(
      context,
      tl('التسديد يحتاج اتصالاً — الأرقام المعروضة نسخةٌ محفوظة'),
      isError: true,
    );
    return Future.value(false);
  }
  return showAppSheet<bool>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _PayDebtSheet(sub: sub, initialAmount: initialAmount),
  );
}

class _PayDebtSheet extends StatefulWidget {
  const _PayDebtSheet({required this.sub, this.initialAmount});
  final Subscriber sub;

  /// مبلغٌ مسبق («سدّد دين فلان ٢٥ الف» من الأمر الصوتيّ — ٧ نوفمبر): يظهر بالخانة، والتنفيذ بضغطة الوكيل كالعادة.
  final int? initialAmount;

  @override
  State<_PayDebtSheet> createState() => _PayDebtSheetState();
}

class _PayDebtSheetState extends State<_PayDebtSheet> {
  /// «استلمته» (٢٣ نوفمبر — «الحوالات»): كاش افتراضيّاً، أو حوالة بطريقتها؛ طلب تسديدٍ حوّل بزين كاش/ماستر ⇒ طريقته مسبقاً.
  /// صفّ شركةٍ بمفتاحها يأخذ اختياراً سُجّل لمشتركها هي (الرقم نفسه في شركةٍ أخرى مشتركٌ آخر).
  late PaidVia _paidVia = TransferPay.initialFor(widget.sub.idx, companyKey: widget.sub.companyKey);

  /// صفّ الشركة المفتوحة (أو بلا مفتاح) — «تاريخ العمليّة» و«تسديد بخصم» لها وحدها.
  late bool _onOpenCompany = widget.sub.companyKey == null;

  /// شركة الصفّ حين ليست المفتوحة («كل الشركات»، ١١ ديسمبر): «استلمته» لها بما أعلنه خادمها هي ([TransferPay.onFor]) وبأسمائها.
  String? get _routedKey => _onOpenCompany ? null : widget.sub.companyKey;
  bool get _viaAnnounced => _onOpenCompany ? TransferPay.available.value : TransferPay.onFor(_routedKey);
  /// وصل جواب خادم شركة الصفّ ([TransferPay.companyTick]) ⇒ «استلمته» وما يتبعها تُبنى من جديد.
  void _onCompanyTransfer() {
    if (mounted) setState(() {});
  }

  bool get _viaOn => _viaAnnounced;

  /// «كل الشركات» (١٧ ديسمبر — الخادم moneyopts_routed): صفّ شركةٍ أخرى ⇒ قدرة «تاريخ العمليّة» و«التسديد بخصم» لشركته هي (قراءةٌ موجَّهة —
  /// صلاحيّة الموظّف وأيّامه وسقفه هناك)، والحقل يظهر حين يعلن خادمها كتابتها الموجَّهة. صفّ المفتوحة كما كان.
  OpDateCap? _rowOpCap;
  PayDiscountCap? _rowPdCap;
  OpDateCap get _opCap => _onOpenCompany ? OpDate.cap.value : (_rowOpCap ?? OpDateCap.off);
  PayDiscountCap get _pdCap => _onOpenCompany ? PayDiscount.cap.value : (_rowPdCap ?? PayDiscountCap.off);

  /// «تاريخ العمليّة» (٥ ديسمبر): «الآن» افتراضيّاً؛ «أمس» أو يومٌ آخر حين يفتحه الخادم للصفحة (والموظّف بصلاحيّته) — لشركة الصفّ.
  OpDateChoice _opDate = OpDateChoice.now;
  bool get _opOn => _opCap.can;

  /// «تسديد بخصم» (٧ ديسمبر): بلا خصم افتراضيّاً؛ «خصم الباقي» أو مبلغٌ — للشركة المفتوحة حين يفتحه الخادم لها (والموظّف بصلاحيّته
  /// وسقفه). «كامل الدين» بلا خصم.
  PayDiscountMode _pdMode = PayDiscountMode.none;
  final _pdCtrl = TextEditingController();
  int _pdDigits = 0;
  PayDiscountMode get _pdModeNow =>
      _payAll || !_pdCap.enabled ? PayDiscountMode.none : _pdMode;
  PayDiscountPlan get _pdPlan => PayDiscount.plan(
        mode: _pdModeNow,
        digits: _pdDigits,
        amount: _effectiveAmount,
        debt: Sees.debts ? _currentDebt : null,
        cap: _pdCap,
      );

  final _amountCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  // 2026-07-13: checkbox داخل المودل — الافتراضي false
  bool _printReceiptChecked = false;
  int _amount = 0;
  bool _payAll = false;
  bool _submitting = false;
  bool _suppressFormat = false;

  /// قال الخادم «سُدّد» — والشيت يُغلق بعد الوصل والواتساب: لا تسديد ثانٍ بأيّ طريق حتى يُغلق (مراجعة 179).
  bool _done = false;

  /// وصل التسديد يُطبع الآن ⇒ «تمّ — جارٍ الطباعة…».
  bool _printingReceipt = false;

  late final double _currentDebt = widget.sub.debtAbs;
  // Signed current balance (negative=debt, positive=credit). The live
  // preview adds the payment to it so the displayed "after" reflects
  // whether the balance flips to a credit.
  late final double _currentBalance = widget.sub.balanceAmount;

  @override
  void initState() {
    super.initState();
    // مبلغٌ مسبق (الأمر الصوتيّ): بفواصله قبل المستمع — لا setState أثناء البناء الأوّل
    final init = widget.initialAmount;
    if (init != null && init > 0) {
      _amount = init;
      _amountCtrl.text = _formatThousands(init);
    }
    _amountCtrl.addListener(_onAmountChanged);
    _loadAutoPrint();
    // «الحوالات»: إعداد الصفحة (مرّةً كلّ دقيقة) وهل الصفّ للشركة المفتوحة
    TransferPay.companyTick.addListener(_onCompanyTransfer);
    unawaited(TransferPay.refresh());
    unawaited(OpDate.refresh());
    unawaited(PayDiscount.refresh());
    if (widget.sub.companyKey != null) {
      MergedMode.isOpenKey(widget.sub.companyKey).then((v) {
        if (!mounted) return;
        if (v) {
          // صفّ المفتوحة بمفتاحها: إعدادها واختيارها المسبق كما كان
          setState(() {
            _onOpenCompany = true;
            _paidVia = TransferPay.initialFor(widget.sub.idx);
          });
        } else {
          // شركةٌ أخرى: خادمها هي يعلن «استلمته» لها (أو لا يعلن ⇒ كاشٌ كما كان) — وصول جوابه يعيد البناء ([_onCompanyTransfer])
          TransferPay.refreshCompany(widget.sub.companyKey!);
          // و«تاريخ العمليّة» و«التسديد بخصم» بقدرتَي شركته هي
          unawaited(_loadRowCaps());
        }
      });
    }
  }

  /// قدرتا شركة الصفّ (صفٌّ لغير المفتوحة) — تصلان فيُبنى الحقل.
  Future<void> _loadRowCaps() async {
    final key = widget.sub.companyKey;
    if (key == null) return;
    final op = await OpDateApi.capabilityFor(key);
    final pd = await PayDiscount.capabilityFor(key);
    if (!mounted || _onOpenCompany) return;
    setState(() {
      _rowOpCap = op ?? OpDateCap.off;
      _rowPdCap = pd ?? PayDiscountCap.off;
    });
  }

  /// «الطباعة التلقائيّة» في مصمّم وصل الموقع ⇒ الخانة معلَّمة من البداية (الموقع يطبع بلا سؤال).
  Future<void> _loadAutoPrint() async {
    final on = await ReceiptService.autoPrintFor(widget.sub.companyKey);
    if (on && mounted && !_printTouched) setState(() => _printReceiptChecked = true);
  }

  /// المستخدم غيّر الخانة بنفسه قبل وصول الإعداد — قراره يبقى.
  bool _printTouched = false;

  @override
  void dispose() {
    TransferPay.companyTick.removeListener(_onCompanyTransfer);
    _amountCtrl.dispose();
    _notesCtrl.dispose();
    _pdCtrl.dispose();
    super.dispose();
  }

  void _onAmountChanged() {
    if (_suppressFormat) return;
    final digits = _amountCtrl.text.replaceAll(RegExp(r'[^0-9]'), '');
    final parsed = int.tryParse(digits) ?? 0;
    final formatted = _formatThousands(parsed);
    if (formatted != _amountCtrl.text) {
      _suppressFormat = true;
      _amountCtrl.value = TextEditingValue(
        text: formatted,
        selection: TextSelection.collapsed(offset: formatted.length),
      );
      _suppressFormat = false;
    }
    if (parsed != _amount) setState(() => _amount = parsed);
  }

  void _addToAmount(int chip) {
    final next = _amount + chip;
    final formatted = _formatThousands(next);
    _suppressFormat = true;
    _amountCtrl.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
    _suppressFormat = false;
    setState(() => _amount = next);
  }

  void _togglePayAll() {
    setState(() {
      _payAll = !_payAll;
      if (_payAll) {
        final whole = _currentDebt.round();
        final formatted = _formatThousands(whole);
        _suppressFormat = true;
        _amountCtrl.value = TextEditingValue(
          text: formatted,
          selection: TextSelection.collapsed(offset: formatted.length),
        );
        _suppressFormat = false;
        _amount = whole;
      } else {
        _suppressFormat = true;
        _amountCtrl.clear();
        _suppressFormat = false;
        _amount = 0;
      }
    });
  }

  static String _formatThousands(int v) {
    if (v == 0) return '';
    final s = v.toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  double get _effectiveAmount => _payAll ? _currentDebt : _amount.toDouble();

  bool get _canSubmit {
    if (_submitting || _done) return false;
    if (widget.sub.idx == null) return false;
    if (_currentDebt <= 0) return false;
    // «الحوالات»: «أخرى» بلا اسم لا تُرسل
    if (_viaOn && !_paidVia.valid) return false;
    // «تاريخ العمليّة»: مستقبلٌ أو أقدم من الحدّ لا يُرسل
    if (_opOn && OpDate.problemOf(_opDate, _opCap.maxDays, closed: _opCap.closed) != null) return false;
    // «تسديد بخصم»: خصمٌ لا يصحّ (تجاوز الدين، السقف، مضاعفات 250) لا يُرسل
    if (_pdPlan.error != null) return false;
    return _effectiveAmount > 0;
  }

  Future<void> _submit() async {
    // سُدّد للتوّ ⇒ لا تسديد ثانٍ (الزرّ «تمّ» معطّل؛ وهذا لما يصل غيره — Enter على الحاسبة).
    if (_done) return;
    final idx = widget.sub.idx;
    if (idx == null) return;
    setState(() => _submitting = true);
    // لحظة الضغط — منها يُسأل الخادم لاحقاً «هل أُرسلت رسالة التأكيد؟» (OpWaNotice).
    final pressedAt = DateTime.now();
    // 2026-08-26 (manual WA phase 2): لو المدير مفعّل الوضع اليدوي، backend
    // ما يرسل WA تلقائياً — يرجع wa_preview بالنصّ الجاهز، ونفتح modal بعد
    // النجاح ليختار المدير: إرسال يدوي من واتسابه أو تلقائي من السيرفر.
    final manualMode = ManualWaPrefs.enabled.value;
    // «الحوالات»: لقطةٌ قبل الانتظار — الكاش (أو الميزة مطفأة) لا يُرسل شيئاً
    final paidVia = _viaOn ? _paidVia : PaidVia.cash;
    // «تاريخ العمليّة»: «الآن» لا يُرسل شيئاً
    final opAt = _opOn ? OpDate.opAtOf(_opDate) : null;
    // «تسديد بخصم»: لقطةٌ قبل الانتظار — بلا خصمٍ لا يُرسل شيء (الطلب كما كان)
    final pdBody = PayDiscount.body(_pdModeNow, _pdDigits, _pdCap);
    final pdShown = pdBody.isEmpty ? 0.0 : _pdPlan.discount;
    final result = await MergedOps.write(widget.sub, () => SubscribersApi.payDebt(
      idx: idx,
      // ⚠️ حين يكون «كامل الدين» مفعّلاً نرسل **العلَم لا الرقم**:
      //    رقمُنا مأخوذٌ من كائنٍ قد يكون قديماً، والخادم يقرأ الدين
      //    حيّاً من الساس. فالقبض الزائد يصير مستحيلاً لا مُضيَّقاً.
      payAll: _payAll,
      amount: _effectiveAmount,
      comment: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
      skipAutoWa: manualMode,
      paidVia: paidVia,
      opAt: opAt,
      discount: pdBody,
    ));
    if (!mounted) return;
    setState(() {
      _submitting = false;
      _done = result.ok;
    });
    if (!result.ok) {
      showSheetSnack(context, result.message ?? tl('فشل التسديد'), isError: true);
      return;
    }
    SubscriberEvents.notifyChange();
    // النجاح ومعه نتيجة رسالة التأكيد: «أُرسلت» دائماً، و«لم تُرسل» بسببها حين يملك المدير ما يفعله (مطلب ١١ يونيو:
    // ما اختاره بنفسه — الإشعار مطفأ، القالب معطَّل — لا يُقال). الخادم يردّ فور التسديد ولا ينتظر الإشعار، فالنتيجة من
    // الردّ إن حضرت وإلّا تُسأل بعد ثوانٍ؛ والإشعار على الطبقة الجذريّة فيبقى بعد إغلاق الورقة.
    unawaited(OpWaNotice.show(
      context,
      sub: widget.sub,
      op: OpWaKind.pay,
      okText: tl('تم التسديد بنجاح') +
          (pdShown > 0 ? tl(' · خصم {0}', ['$kCurrencyCode ${formatIQD(pdShown.round())}']) : '') +
          OpDate.doneSuffix(opAt),
      pressedAt: pressedAt,
      wa: result.wa,
      manual: manualMode,
    ));
    // 2026-07-13: طباعة تلقائية بعد النجاح لو الـcheckbox داخل المودل مُفعَّل.
    if (_printReceiptChecked) {
      setState(() => _printingReceipt = true);
      final printed = await ReceiptService.printDebtPayment(
        sub: widget.sub,
        paid: _effectiveAmount,
      );
      // ورقة سبب طابعة الوصولات تُفتح فوق هذه الورقة: تُنتظر قبل pop، وإلّا أغلقها pop بدل هذه (مراجعة 179).
      if (mounted) await showPrintResult(context, printed);
      if (mounted) setState(() => _printingReceipt = false);
    }
    if (!mounted) return;
    // 2026-08-26: preview WA بعد النجاح.
    // لو manualMode مفعّل والـbackend نجح ببناء الرسالة → افتح modal.
    // لو manualMode مفعّل لكن preview=null → snackbar يوضح السبب.
    if (manualMode) {
      if (result.waPreview != null) {
        await handleWaPreviewAfterOp(
          context: context,
          preview: result.waPreview!,
          opTitle: tl('تأكيد التسديد'),
          sub: widget.sub,
        );
        if (!mounted) return;
      } else {
        final reason = result.wa?.reason;
        if (reason == 'no_phone') {
          showSheetSnack(context, tl('لم يُبنَ preview: لا رقم هاتف للمشترك'),
              isError: true);
        } else if (reason == 'no_template') {
          showSheetSnack(context,
              tl('لم يُبنَ preview: قالب "تسديد" غير موجود — أضفه من إعدادات الواتساب'),
              isError: true);
        }
        // reasons أخرى (feature_off/notifications_disabled ما تصير مع
        // previewOnly) → صامتة كما كان الأدمن يريد الإخفاء.
      }
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final pdPlan = _pdPlan;
    // «تسديد بخصم»: «بعد التسديد» بالمستلم والخصم معاً (خصمٌ لا يصحّ لا يُحسب)
    final livePreview = _currentBalance + _effectiveAmount + (pdPlan.error == null ? pdPlan.discount : 0);
    // سلّم المبالغ يُقصّ عند الدين — عرض شريحة 50,000 لدين 20,000
    // يدفع المدير لتجاوز المبلغ ثمّ تصحيحه.
    // «ما يراه الموظّف»: الدين مخفيّ (لا يصل) ⇒ يكتب ما استلمه والسلّم كاملاً، بلا «كامل الدين» ولا «المتبقّي» — المالك: «اي يسدّد»
    final debtHidden = !Sees.debts;
    final chips = debtHidden ? _chipScale : _chipScale.where((c) => c < _currentDebt).toList();
    final hasDebt = _currentDebt > 0 || debtHidden;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.banknote300,
        title: tl('تسديد دين'),
        // «كل الشركات»: شركته مع اسمه — المال يُكتب لشركةٍ يراها قبل التأكيد
        subtitle: MergedOps.sheetSubtitle(widget.sub),
        tint: AppColors.brandAccent,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _done
            ? (_printingReceipt ? 'sheets.done_printing'.tr() : 'common.done'.tr())
            : (_submitting ? tl('جارٍ التسديد...') : tl('تسديد الآن')),
        icon: LucideIcons.banknote300,
        color: AppColors.brandAccent,
        enabled: _canSubmit,
        busy: _submitting,
        onPressed: _submit,
        // المخطّط يضع خانة الطباعة داخل الشريط السفلي فوق الزرّ —
        // آخر ما تقع عليه العين قبل التأكيد.
        above: hasDebt
            ? PrintReceiptCheckbox(
                value: _printReceiptChecked,
                onChanged: (v) => setState(() {
                  _printTouched = true;
                  _printReceiptChecked = v;
                }),
              )
            : null,
      ),
      body: !hasDebt
          ? _noDebtState()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetSummaryBox(
                  label: tl('الدين الحالي'),
                  value: debtHidden ? kHiddenWord : '$kCurrencyCode ${formatIQD(_currentDebt.round())}',
                  valueColor: debtHidden ? AppColors.textMid : AppColors.error,
                ),
                const SizedBox(height: Sp.lg),
                SheetSection(
                  label: tl('المبلغ المسدد'),
                  gap: 9,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SheetBox(
                        focused: _amount > 0,
                        radius: 18,
                        padding: const EdgeInsets.symmetric(
                            horizontal: Sp.lg, vertical: 14),
                        child: AmountTextField(
                          controller: _amountCtrl,
                          enabled: !_payAll,
                          currency: kCurrencyCode,
                          onValue: (v) => setState(() => _amount = v),
                        ),
                      ),
                      const SizedBox(height: 9),
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: [
                          for (final c in chips)
                            SheetQuickChip(
                              label: _formatThousands(c),
                              selected: !_payAll && _amount == c,
                              enabled: !_payAll,
                              onTap: () => _addToAmount(c),
                            ),
                          // «كامل الدين» بديل عن مفتاح منفصل — المخطّط
                          // يجعلها شريحة في نفس السطر لا صفّاً مستقلّاً.
                          if (!debtHidden)
                          SheetQuickChip(
                            label: tl('كامل الدين'),
                            icon: LucideIcons.checkCheck300,
                            suggested: true,
                            selected: _payAll,
                            onTap: _togglePayAll,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                ValueListenableBuilder<PayDiscountCap>(
                  valueListenable: PayDiscount.cap,
                  builder: (context, openCap, _) {
                    final cap = _onOpenCompany ? openCap : (_rowPdCap ?? PayDiscountCap.off);
                    return !cap.enabled
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(top: Sp.lg),
                          child: PayDiscountBox(
                            cap: cap,
                            mode: _pdModeNow,
                            controller: _pdCtrl,
                            discount: pdPlan.discount,
                            error: pdPlan.error,
                            debtKnown: !debtHidden,
                            payAll: _payAll,
                            enabled: !_submitting && !_done,
                            onMode: (m) => setState(() => _pdMode = m),
                            onDigits: (v) => setState(() => _pdDigits = v),
                          ),
                        );
                  },
                ),
                ValueListenableBuilder<bool>(
                  valueListenable: TransferPay.available,
                  builder: (context, _, __) => !_viaAnnounced
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(top: Sp.lg),
                          child: PaidViaPicker(
                            value: _paidVia,
                            recentOthers: _routedKey == null ? null : TransferPay.namesFor(_routedKey),
                            enabled: !_submitting && !_done,
                            onChanged: (v) => setState(() => _paidVia = v),
                          ),
                        ),
                ),
                ValueListenableBuilder<OpDateCap>(
                  valueListenable: OpDate.cap,
                  builder: (context, openCap, _) {
                    final cap = _onOpenCompany ? openCap : (_rowOpCap ?? OpDateCap.off);
                    return !cap.enabled
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(top: Sp.lg),
                          child: OpDatePicker(
                            cap: cap,
                            value: _opDate,
                            kind: OpDateKind.pay,
                            enabled: !_submitting && !_done,
                            onChanged: (v) => setState(() => _opDate = v),
                          ),
                        );
                  },
                ),
                const SizedBox(height: Sp.lg),
                SheetBox(
                  icon: LucideIcons.fileText300,
                  child: TextField(
                    controller: _notesCtrl,
                    style: AppType.input(),
                    maxLength: 120,
                    decoration: InputDecoration(
                      isDense: true,
                      counterText: '',
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                      hintText: tl('ملاحظات (اختياري)'),
                      hintStyle:
                          AppType.input(color: AppColors.textPlaceholder),
                    ),
                  ),
                ),
                if (_effectiveAmount > 0 && !debtHidden) ...[
                  const SizedBox(height: Sp.lg),
                  // القيمة قد تنقلب إلى رصيد دائن حين يتجاوز المسدَّد
                  // الدين — البانر يبدّل التسمية بدل عرض سالب.
                  SheetResultBanner(
                    icon: LucideIcons.arrowLeft300,
                    label: livePreview >= 0
                        ? tl('الرصيد للمشترك بعد التسديد')
                        : tl('الدين المتبقي'),
                    value: '$kCurrencyCode ${formatIQD(livePreview.abs().round())}',
                    tone: AppTone.brand,
                  ),
                ],
              ],
            ),
    );
  }

  static const _chipScale = [
    5000,
    10000,
    15000,
    20000,
    25000,
    30000,
    35000,
    40000,
    45000,
    50000,
  ];

  Widget _noDebtState() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Sp.huge),
      child: Column(
        children: [
          Icon(LucideIcons.circleCheck300, size: 34, color: AppColors.textHint),
          const SizedBox(height: Sp.md),
          Text(tl('لا يوجد دين على هذا المشترك'),
              style: AppType.rowValue(color: AppColors.textMid)),
        ],
      ),
    );
  }
}
