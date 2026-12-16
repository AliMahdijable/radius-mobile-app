import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/manager_debts_api.dart';
import '../../../api/managers_api.dart';
import '../../../core/util/format.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../services/subscriber_events.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../core/util/amount_input.dart';
import '../../../core/widgets/app_sheet.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'manager_receipt_mixin.dart';

/// تسديد جزئي/كلي لدين خارجي + عرض الدفعات السابقة. مطابق v1
/// _PayDebtUnifiedSheet (لمصدر custom debt).
Future<bool?> showPayCustomDebtSheet(
  BuildContext context,
  Manager manager,
  ManagerDebt debt,
) {
  return showAppSheet<bool>(
    barrierColor: AppColors.scrim,
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _PayDebtSheet(manager: manager, debt: debt),
  );
}

class _PayDebtSheet extends StatefulWidget {
  const _PayDebtSheet({required this.manager, required this.debt});
  final Manager manager;
  final ManagerDebt debt;

  @override
  State<_PayDebtSheet> createState() => _PayDebtSheetState();
}

class _PayDebtSheetState extends State<_PayDebtSheet> with ManagerReceiptPrintMixin<_PayDebtSheet> {
  final _amountCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  int _amount = 0;
  bool _submitting = false;
  bool _suppressFormat = false;
  bool _loadingPayments = true;
  List<ManagerDebtPayment> _payments = const [];
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _amountCtrl.addListener(_onAmount);
    _loadPayments();
  }

  Future<void> _loadPayments() async {
    final list = await ManagerDebtsApi.payments(widget.debt.id);
    if (!mounted) return;
    setState(() {
      _payments = list;
      _loadingPayments = false;
    });
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _onAmount() {
    if (_suppressFormat) return;
    final digits = _amountCtrl.text.replaceAll(RegExp(r'[^0-9]'), '');
    final parsed = int.tryParse(digits) ?? 0;
    final formatted = _fmt(parsed);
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

  static String _fmt(int v) {
    if (v == 0) return '';
    final s = v.toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  num get _remaining {
    final paid = _payments.fold<num>(0, (a, p) => a + p.amountPaid);
    final r = widget.debt.amount - paid;
    return r < 0 ? 0 : r;
  }

  void _fillFull() {
    final max = _remaining.toInt();
    _suppressFormat = true;
    _amountCtrl.value = TextEditingValue(
      text: _fmt(max),
      selection: TextSelection.collapsed(offset: _fmt(max).length),
    );
    _suppressFormat = false;
    setState(() => _amount = max);
  }

  Future<void> _submit() async {
    if (_submitting || _amount <= 0) return;
    if (_amount > _remaining) {
      showSheetSnack(
          context, tl('المبلغ يتجاوز المتبقي ({0})', [formatIQD(_remaining)]),
          isError: true);
      return;
    }
    setState(() => _submitting = true);
    final r = await ManagerDebtsApi.addPayment(
      debtId: widget.debt.id,
      amountPaid: _amount,
      note: _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    showSheetSnack(
        context, r.ok ? tl('تم التسديد') : (r.errorMessage ?? tl('تعذّر التسديد')),
        isError: (r.ok) ? false : true);
    if (r.ok) {
      SubscriberEvents.notifyChange();
      _changed = true;
      _amountCtrl.clear();
      _noteCtrl.clear();
      setState(() => _amount = 0);
      _loadPayments();
      // «وصولات المدراء»: الخانة معلَّمة ⇒ وصل هذا التسديد
      await printReceiptsAfterOp([r.receipt]);
    }
  }

  Future<void> _deletePayment(ManagerDebtPayment p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(tl('حذف التسديد')),
        content: Text(tl('حذف تسديد {0} {1}؟', [kCurrencyCode, formatIQD(p.amountPaid)])),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: Text(tl('إلغاء'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.errorFill),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(tl('حذف')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final r = await ManagerDebtsApi.deletePayment(p.id);
    if (!mounted) return;
    if (r.ok) {
      _changed = true;
      _loadPayments();
    }
    showSheetSnack(context, r.ok ? tl('تم الحذف') : (r.message ?? tl('تعذّر الحذف')),
        isError: (r.ok) ? false : true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final accent = AppColors.brandAccent;
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (_, __) {
        // ما نريد نرجع نتيجة 'true' إلا إذا انتقل شيء — بس
        // الـmodal تسمح pop عادي.
      },
      child: DesignSheet(
        header: SheetHeaderBar(
          icon: LucideIcons.banknote300,
          title: tl('تسديد دين'),
          subtitle: widget.manager.username,
          subtitleLtr: true,
          tint: AppColors.brandAccent,
          onClose:
              _submitting ? () {} : () => Navigator.of(context).pop(_changed),
        ),
        footer: SheetFooterBar(
          label: _submitting
              ? tl('جارٍ التسديد...')
              : (_amount > 0 ? tl('تسديد {0}', [formatIQD(_amount)]) : tl('تسديد')),
          icon: LucideIcons.check300,
          color: AppColors.brandAccent,
          enabled: _amount > 0 && !_submitting,
          busy: _submitting,
          onPressed: _submit,
          above: receiptCheckbox(),
        ),
        scrollable: false,
        bodyPadding: EdgeInsets.zero,
        body: ListView(
          padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.lg, Sp.xl, Sp.xxl),
          children: [
            _statBlock(accent),
            const SizedBox(height: Sp.md),
            _label(tl('مبلغ التسديد *')),
            AmountShorthandBox(
                controller: _amountCtrl,
                child: TextField(
                  controller: _amountCtrl,
                  keyboardType: TextInputType.number,
                  style: AppType.input(color: AppColors.textHi),
                  decoration: _dec(suffix: kCurrencyCode),
                )),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: _remaining > 0 ? _fillFull : null,
                      borderRadius: BorderRadius.circular(R.sm),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(R.sm),
                          border:
                              Border.all(color: accent.withValues(alpha: 0.3)),
                        ),
                        child: Text(
                          tl('تسديد كامل المتبقي'),
                          style: AppType.bodyBold(color: accent),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Sp.md),
            _label(tl('ملاحظة (اختياري)')),
            TextField(
              controller: _noteCtrl,
              maxLines: 2,
              style: AppType.input(color: AppColors.textHi),
              decoration: _dec(hint: tl('وصف الدفعة…')),
            ),
            const SizedBox(height: Sp.lg),
            _label(tl('سجل الدفعات')),
            _paymentsList(),
          ],
        ),
      ),
    );
  }

  Widget _statBlock(Color accent) {
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: accent.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Expanded(
              child:
                  _statLine(tl('الإجمالي'), widget.debt.amount, AppColors.textHi)),
          _statDivider(),
          Expanded(
              child: _statLine(
                  tl('المسدّد'), widget.debt.amount - _remaining, AppColors.brand)),
          _statDivider(),
          Expanded(child: _statLine(tl('المتبقي'), _remaining, AppColors.error)),
        ],
      ),
    );
  }

  Widget _statLine(String label, num value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(label, style: AppType.muted().copyWith(fontSize: 10.5)),
        const SizedBox(height: 2),
        Text(
          formatIQD(value),
          style: AppType.label(color: color)
              .copyWith(fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
      ],
    );
  }

  Widget _statDivider() => Container(
        width: 1,
        height: 24,
        margin: const EdgeInsets.symmetric(horizontal: 4),
        color: AppColors.border,
      );

  Widget _paymentsList() {
    if (_loadingPayments) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_payments.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(
          tl('لا يوجد دفعات سابقة'),
          style: AppType.muted().copyWith(fontSize: 11.5),
        ),
      );
    }
    return Column(
      children: [
        for (final p in _payments) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.surfaceInput,
              borderRadius: BorderRadius.circular(R.sm),
            ),
            child: Row(
              children: [
                Icon(LucideIcons.circleCheck300, size: 13, color: AppColors.brand),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$kCurrencyCode ${formatIQD(p.amountPaid)}',
                        style: AppType.label(color: AppColors.brand).copyWith(
                            fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                      Text(
                        _fmtIsoDate(p.paymentDate),
                        style: AppType.muted().copyWith(fontSize: 10.5),
                      ),
                      if ((p.note ?? '').isNotEmpty)
                        Text(
                          p.note!,
                          style: AppType.muted().copyWith(fontSize: 10.5),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                InkResponse(
                  onTap: () => _deletePayment(p),
                  radius: 16,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child:
                        Icon(LucideIcons.x300, size: 13, color: AppColors.error),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
        ],
      ],
    );
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 4, right: 2),
        child: Text(t,
            style: AppType.muted(color: AppColors.textMid)
                .copyWith(fontSize: 11, fontWeight: FontWeight.w700)),
      );

  InputDecoration _dec({String? hint, String? suffix}) => InputDecoration(
        hintText: hint,
        hintStyle: AppType.input(color: AppColors.textLow),
        filled: true,
        fillColor: AppColors.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.sm),
          borderSide: BorderSide(color: AppColors.borderSoft),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.sm),
          borderSide: BorderSide(color: AppColors.borderSoft),
        ),
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        suffixText: suffix,
      );
}

/// "yyyy-MM-dd" — used in the payment-history list to render the
/// payment date next to the amount.
String _fmtIsoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
