import 'dart:math';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/widgets/brand_glyphs.dart';

import '../../../api/el_managers_api.dart';
import '../../../api/topup_fee_api.dart';
import '../../../core/util/amount_input.dart';
import '../../../core/util/format.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../services/permissions_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../widgets/el_deposit_password_field.dart';
import 'topup_fee_field.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'manager_receipt_mixin.dart';

/// «شحن رصيد» لمديرٍ تابع في ايرث لنك (٢٠ نوفمبر ٢٠٢٦): تحويلٌ من رصيد إيداع الوكيل عبر ايرث لنك نفسها — نقداً (استلام كاش الآن) أو
/// آجلاً (يُسجَّل المبلغ ديناً عليه في «ديون أخرى» بالعمليّة نفسها). أدنى مبلغ ٥٬٠٠٠ (شرط ايرث لنك)، وكلمة مرور الإيداع المحفوظة أو
/// تُكتب (الموظّف: المحفوظة وحدها — الخادم). تأكيدٌ قبل الإرسال؛ لا سحب ولا نقاط (ايرث لنك لا تسمح).
///
/// المال (مهارة money-change-review): مفتاح تكرارٍ لهذه النافذة — «غير مؤكَّد» أو انقطاع الردّ يقفل المدخلات ويصير الزرّ «تحقّق من
/// الشحن» بالمفتاح نفسه (الخادم يقرأ كشف الحساب ولا يشحن ثانيةً)؛ «المبلغ نفسه خلال ٥ دقائق» يسأل قبل أن يُعاد؛ ولا منع بالرصيد
/// (ايرث لنك تحكم — تنبيهٌ وحده). النجاح يُرجع النتيجة (رسالتها وسطر الإشعار) للشاشة.
Future<ElTopupResult?> showElTopupSheet(BuildContext context,
    {required ElManagerRow manager, num? balance, bool depositSaved = false}) {
  return showAppSheet<ElTopupResult>(
    barrierColor: AppColors.scrim,
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    useSafeArea: true,
    // عمليّة مالٍ قد تبقى «غير مؤكَّدة»: لا تُغلق بلمسةٍ خارجها ولا بسحبٍ — الإغلاق من زرّه وحده
    isDismissible: false,
    enableDrag: false,
    builder: (_) => _ElTopupSheet(manager: manager, balance: balance, depositSaved: depositSaved),
  );
}

class _ElTopupSheet extends StatefulWidget {
  const _ElTopupSheet({required this.manager, this.balance, this.depositSaved = false});
  final ElManagerRow manager;
  final num? balance;
  final bool depositSaved;

  @override
  State<_ElTopupSheet> createState() => _ElTopupSheetState();
}

class _ElTopupSheetState extends State<_ElTopupSheet> with ManagerReceiptPrintMixin<_ElTopupSheet> {
  final _amountCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  final _deposit = ElDepositPasswordController();
  int _amount = 0;
  bool _asDebt = false;
  bool _submitting = false;
  // إشعار المدير (المالك: «اشعار الوكيل الفرعي بالتطبيق والواتساب مثل ماعدنا بقيه الشركات») — مفعّلان حين يمكن
  late bool _notifyApp = widget.manager.hasApp;
  late bool _notifyWa = widget.manager.waPhone != null;
  // مفتاح تكرارٍ لهذه النافذة: إعادة الضغط أو انقطاعٌ بعد الإرسال لا يشحن مرّتين. يتجدّد بعد فشلٍ يقينيّ وحده (قد تتغيّر المدخلات).
  String _idem = _newKey();
  static String _newKey() => 'eltop-${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 30)}';
  // لم يُعرف إن تمّ الشحن (OUTCOME_UNKNOWN/IN_PROGRESS أو لا ردّ): المدخلات مقفلة والزرّ «تحقّق» بالمفتاح نفسه
  bool _uncertain = false;
  String? _uncertainMsg;
  // أكّد «اشحن ثانيةً» بعد RECENT_DUPLICATE — يبقى لهذه النافذة (إعادة «تحقّق» تحمله)
  bool _confirmedRepeat = false;
  final bool _employee = Perms.isEmployee;

  /// «الفائدة» على الآجل (٢٠ نوفمبر — server/managerTopupFees.js): حين يفتحها الخادم للصفحة، ومقترحها آخر فائدةٍ لهذا المدير.
  TopupFeeConfig _feeCfg = TopupFeeConfig.off;
  TopupFeeKind _feeKind = TopupFeeKind.none;
  final _feeCtrl = TextEditingController();
  bool _feeTouched = false;

  Future<void> _loadFeeConfig() async {
    final cfg = await TopupFeeApi.config(earthlink: true, manager: '${widget.manager.index}');
    if (!mounted) return;
    setState(() {
      _feeCfg = cfg;
      if (cfg.enabled && cfg.lastKind != null && cfg.lastValue != null && !_feeTouched) {
        _feeKind = cfg.lastKind!;
        _feeCtrl.text = TopupFee.valueText(cfg.lastKind!, cfg.lastValue!);
      }
    });
  }

  /// الحقل ظاهر؟ آجلٌ — أو نقديٌّ حين يقبله الخادم (٢١ نوفمبر: «بالحالاتين اجل او نقدي») — والميزة مفتوحة.
  bool get _feeShown => _feeCfg.enabled && (_asDebt || _feeCfg.cash);
  bool get _feeOn => _feeShown && _feeKind != TopupFeeKind.none;
  String? get _feeProblem => _feeOn ? TopupFee.problem(_feeKind, _feeCtrl.text, _amount) : null;

  /// الفائدة بالدينار كما ستُرسل (0 بلا فائدة أو مع خطئها).
  int get _feeAmount =>
      _feeOn && _feeProblem == null ? (TopupFee.amount(_feeKind, TopupFee.parseValue(_feeCtrl.text), _amount) ?? 0) : 0;

  @override
  void initState() {
    super.initState();
    _loadFeeConfig();
    _feeCtrl.addListener(() {
      if (mounted) setState(() => _feeTouched = true);
    });
    _amountCtrl.addListener(() {
      final v = int.tryParse(_amountCtrl.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      if (v != _amount) setState(() => _amount = v);
    });
    _deposit.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    _deposit.dispose();
    _feeCtrl.dispose();
    super.dispose();
  }

  bool get _willApp => _notifyApp && widget.manager.hasApp;
  bool get _willWa => _notifyWa && widget.manager.waPhone != null;

  // تنبيهٌ لا منع (M5): ايرث لنك تحكم على الرصيد
  bool get _overBalance => widget.balance != null && _amount > widget.balance!;
  bool get _locked => _submitting || _uncertain;
  bool get _canSubmit =>
      !_submitting &&
      (_uncertain || (_amount >= ElManagersApi.minTopup && (_employee || _deposit.ready) && _feeProblem == null));

  /// [skipConfirm]: إعادةٌ بعد «نعم، اشحن ثانيةً» (سؤال التكرار) — أكّد للتوّ، فلا تأكيدٌ ثانٍ.
  Future<void> _submit({bool skipConfirm = false}) async {
    if (!_canSubmit) return;
    final name = widget.manager.name;
    if (!_uncertain && !skipConfirm && !await _confirm(name)) return;
    if (!mounted) return;
    setState(() => _submitting = true);
    final r = await ElManagersApi.topup(
      index: widget.manager.index,
      amount: _amount,
      asDebt: _asDebt,
      idempotencyKey: _idem,
      notifyApp: _willApp,
      notifyWhatsapp: _willWa,
      depositPassword: _employee ? null : _deposit.passwordToSend,
      rememberDepositPassword: !_employee && _deposit.rememberToSend,
      note: _noteCtrl.text,
      confirmRepeat: _confirmedRepeat,
      fee: _feeOn ? TopupFee.body(_feeKind, _feeCtrl.text, _amount) : null,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (r.ok) {
      // «وصولات المدراء»: الخانة معلَّمة ⇒ وصل الشحنة قبل الإغلاق
      await printReceiptsAfterOp([r.receipt]);
      if (mounted) Navigator.of(context).pop(r);
      return;
    }
    if (r.repeatPrompt) {
      final again = await _askRepeat(r.message);
      if (again == true && mounted) {
        _confirmedRepeat = true;
        await _submit(skipConfirm: true);
      }
      return;
    }
    if (r.uncertain) {
      setState(() {
        _uncertain = true;
        _uncertainMsg = r.message;
      });
      return;
    }
    // فشلٌ يقيناً (رفض ايرث لنك، الجلسة، المدخلات…): مفتاحٌ جديد للمحاولة التالية
    _idem = _newKey();
    _confirmedRepeat = false;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: Text(r.message ?? tl('تعذّر الشحن')),
      backgroundColor: AppColors.errorFill,
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<bool?> _askRepeat(String? message) => showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tl('شحنٌ مكرَّر؟')),
          content: Text(message ?? tl('شحنت المبلغ نفسه لهذا المدير قبل قليل — تشحنه مرّةً ثانية؟'),
              style: const TextStyle(height: 1.6)),
          actions: [
            TextButton(onPressed: () => Navigator.of(c).pop(false), child: Text(tl('لا'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.brand),
              onPressed: () => Navigator.of(c).pop(true),
              child: Text(tl('نعم، اشحن ثانيةً')),
            ),
          ],
        ),
      );

  Future<bool> _confirm(String name) async {
    final feeAmt = _feeAmount;
    final feeValue = TopupFee.parseValue(_feeCtrl.text) ?? 0;
    final debtLine = feeAmt > 0
        ? tl('\n\nآجل: يُسجَّل {0} {1} ديناً عليه + {2} في «ديون أخرى»'
            ' — المجموع {3} {4}.', [kCurrencyCode, formatIQD(_amount), TopupFee.displayLabel(_feeKind, feeValue, feeAmt), kCurrencyCode, formatIQD(_amount + feeAmt)])
        : tl('\n\nآجل: يُسجَّل {0} {1} ديناً عليه في «ديون أخرى».', [kCurrencyCode, formatIQD(_amount)]);
    final cashLine = feeAmt > 0
        ? tl('\n\nنقداً: استلمتَ منه الآن {0} {1} — الشحن {2} {3} + {4}.', [kCurrencyCode, formatIQD(_amount + feeAmt), kCurrencyCode, formatIQD(_amount), TopupFee.displayLabel(_feeKind, feeValue, feeAmt)])
        : tl('\n\nنقداً: استلمتَ المبلغ منه الآن.');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tl('تأكيد الشحن')),
        content: Text(
          tl('تحويل {0} {1} من رصيد إيداعك إلى «{2}».'
          '{3}'
          '{4}', [kCurrencyCode, formatIQD(_amount), name, _asDebt ? debtLine : cashLine, _willApp || _willWa ? tl('\n\nيصله {0}.', [[if (_willApp) tl('إشعارٌ بالتطبيق'), if (_willWa) tl('رسالة واتساب')].join(tl(' و'))]) : '']),
          style: const TextStyle(height: 1.6),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(c).pop(false), child: Text(tl('إلغاء'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.brand),
            onPressed: () => Navigator.of(c).pop(true),
            child: Text(tl('شحن')),
          ),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final bal = widget.balance;
    final after = bal == null ? null : bal - _amount;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.arrowUpToLine300,
        title: tl('شحن رصيد'),
        subtitle: widget.manager.name,
        tint: AppColors.brand,
        tintBg: AppColors.brandSoftBg,
        onClose: _submitting ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _submitting
            ? (_uncertain ? tl('جارٍ التحقّق…') : tl('جارٍ الشحن…'))
            : _uncertain
                ? tl('تحقّق من الشحن')
                : (_amount >= ElManagersApi.minTopup ? tl('شحن {0} {1}', [kCurrencyCode, formatIQD(_amount)]) : tl('شحن')),
        icon: _uncertain ? LucideIcons.searchCheck300 : LucideIcons.arrowUpToLine300,
        color: AppColors.brand,
        enabled: _canSubmit,
        busy: _submitting,
        onPressed: _submit,
        above: receiptCheckbox(),
      ),
      scrollable: false,
      bodyPadding: EdgeInsets.zero,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.lg, Sp.xl, Sp.xxl),
        children: [
          if (_uncertain) ...[
            _uncertainBanner(),
            const SizedBox(height: Sp.md),
          ],
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [
                AppColors.brand.withValues(alpha: 0.16),
                AppColors.brand.withValues(alpha: 0.04),
              ]),
              borderRadius: BorderRadius.circular(R.md),
              border: Border.all(color: AppColors.brand.withValues(alpha: 0.3)),
            ),
            child: Row(
              children: [
                Icon(LucideIcons.wallet300, size: 16, color: AppColors.textMid),
                const SizedBox(width: 8),
                Text(tl('رصيد إيداعك '), style: AppType.muted().copyWith(fontSize: 12.5)),
                Text(bal == null ? '—' : '$kCurrencyCode ${formatIQDSigned(bal)}',
                    style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 14, fontWeight: FontWeight.w700)),
              ],
            ),
          ),
          const SizedBox(height: Sp.md),
          _label(tl('طريقة الدفع')),
          Row(
            children: [
              Expanded(child: _payChip(debt: false)),
              const SizedBox(width: 8),
              Expanded(child: _payChip(debt: true)),
            ],
          ),
          const SizedBox(height: Sp.md),
          _label(tl('المبلغ *')),
          AmountShorthandBox(
            controller: _amountCtrl,
            child: TextField(
              controller: _amountCtrl,
              enabled: !_locked,
              keyboardType: TextInputType.number,
              style: AppType.input(color: AppColors.textHi),
              decoration: InputDecoration(
                hintText: tl('مثلاً 50,000'),
                hintStyle: AppType.input(color: AppColors.textLow),
                filled: true,
                fillColor: AppColors.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(R.sm),
                  borderSide: BorderSide(color: AppColors.border),
                ),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                suffixText: kCurrencyCode,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final v in const [25000, 50000, 100000, 250000]) _quickChip(v)],
          ),
          const SizedBox(height: 6),
          Text(
            _overBalance
                ? tl('المبلغ أكبر من رصيد إيداعك — ايرث لنك سترفضه على الأرجح')
                : tl('أدنى مبلغ {0} {1} — شرط ايرث لنك', [kCurrencyCode, formatIQD(ElManagersApi.minTopup)]),
            style: AppType.muted(color: _overBalance ? AppColors.warning : AppColors.textMid).copyWith(fontSize: 11),
          ),
          if (_feeShown) ...[
            const SizedBox(height: Sp.md),
            TopupFeeField(
              base: _amount,
              kind: _feeKind,
              controller: _feeCtrl,
              enabled: !_locked,
              cash: !_asDebt,
              onKind: (k) => setState(() {
                _feeTouched = true;
                _feeKind = k;
              }),
            ),
          ],
          const SizedBox(height: Sp.md),
          _label(tl('إشعار المدير')),
          _notifyBox(),
          // الموظّف يشحن بكلمة الإيداع المحفوظة وحدها (الخادم) — لا حقل له
          if (!_employee) ...[
            const SizedBox(height: Sp.md),
            _label(tl('كلمة مرور الإيداع')),
            ElDepositPasswordField(controller: _deposit, enabled: !_locked, hint: '••••••'),
          ],
          const SizedBox(height: Sp.md),
          _label(tl('ملاحظة (اختياري)')),
          TextField(
            controller: _noteCtrl,
            enabled: !_locked,
            maxLines: 2,
            style: AppType.input(color: AppColors.textHi),
            decoration: InputDecoration(
              hintText: tl('سبب الشحن…'),
              hintStyle: AppType.input(color: AppColors.textLow),
              filled: true,
              fillColor: AppColors.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(R.sm),
                borderSide: BorderSide(color: AppColors.border),
              ),
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            ),
          ),
          if (after != null && _amount > 0) ...[
            const SizedBox(height: Sp.md),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.surfaceInput,
                borderRadius: BorderRadius.circular(R.sm),
                border: Border.all(color: AppColors.borderSoft),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sumRow(tl('رصيدك بعد الشحن'), '$kCurrencyCode ${formatIQDSigned(after)}'),
                  if (_asDebt) ...[
                    const SizedBox(height: 6),
                    _sumRow(tl('ديون أخرى عليه بعدها'),
                        '$kCurrencyCode ${formatIQD(widget.manager.otherDebt + _amount + _feeAmount)}',
                        color: AppColors.warning),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// «لم يتأكّد»: لا تُعِد بمفتاحٍ جديد — «تحقّق» يسأل الخادم عن هذه العمليّة نفسها (يقرأ كشف الحساب ولا يشحن).
  Widget _uncertainBanner() => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.warning.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(R.md),
          border: Border.all(color: AppColors.warning.withValues(alpha: 0.45)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(LucideIcons.triangleAlert300, size: 16, color: AppColors.warning),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                tl('{0}\nاضغط «تحقّق من الشحن» — لا يُشحن مرّةً ثانية.', [_uncertainMsg ?? tl('لم يتأكّد الشحن من ايرث لنك')]),
                style: AppType.body(color: AppColors.textHi).copyWith(fontSize: 12.5, height: 1.55),
              ),
            ),
          ],
        ),
      );

  Widget _label(String s) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(s, style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 12.5, fontWeight: FontWeight.w700)),
      );

  Widget _sumRow(String k, String v, {Color? color}) => Row(
        children: [
          // التسمية سطران عند الحاجة (لا «…» تقصّ نصّاً — 320 بخطٍّ مكبَّر)
          Expanded(child: Text(k, maxLines: 2, style: AppType.muted().copyWith(fontSize: 12.5))),
          Text(v,
              style: TextStyle(
                  fontSize: 13,
                  height: 1.35,
                  fontWeight: FontWeight.w700,
                  color: color ?? AppColors.textHi,
                  fontFeatures: const [FontFeature.tabularFigures()])),
        ],
      );

  /// كتوجّه شيت مدراء الساس (balance_op_sheet _notifyToggles): Material بحدٍّ يحمل البلاطات فيظهر حبر النقر.
  Widget _notifyBox() {
    final m = widget.manager;
    final hasWa = m.waPhone != null;
    return Material(
      color: AppColors.surfaceInput,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.sm), side: BorderSide(color: AppColors.borderSoft)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Column(
          children: [
            CheckboxListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: m.hasApp && _notifyApp,
              onChanged: m.hasApp && !_locked ? (v) => setState(() => _notifyApp = v ?? false) : null,
              title: _notifyTitle(LucideIcons.bell300, AppColors.brandAccent,
                  m.hasApp ? tl('إشعار بتطبيقه') : tl('إشعار بالتطبيق — لا يستعمل التطبيق بحسابه')),
            ),
            CheckboxListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: hasWa && _notifyWa,
              onChanged: hasWa && !_locked ? (v) => setState(() => _notifyWa = v ?? false) : null,
              title: _notifyTitle(ChannelIcons.whatsapp, AppColors.channelWhatsApp,
                  hasWa ? tl('رسالة واتساب — {0}', [m.waPhone]) : tl('رسالة واتساب — لا رقم له (أضفه من بطاقته)')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _notifyTitle(IconData icon, Color color, String text) => Row(
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5, height: 1.4, fontWeight: FontWeight.w600)),
          ),
        ],
      );

  Widget _payChip({required bool debt}) {
    final active = _asDebt == debt;
    final color = debt ? AppColors.warning : AppColors.brand;
    return Material(
      color: active ? color.withValues(alpha: 0.10) : AppColors.surfaceInput,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(R.sm),
        side: BorderSide(color: active ? color.withValues(alpha: 0.5) : AppColors.borderSoft),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.sm),
        onTap: _locked ? null : () => setState(() => _asDebt = debt),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            children: [
              Icon(debt ? LucideIcons.handCoins300 : LucideIcons.banknote300, size: 15, color: active ? color : AppColors.textMid),
              const SizedBox(width: 7),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(debt ? tl('شحن آجل') : tl('شحن نقدي'),
                        style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 12.5, fontWeight: FontWeight.w700)),
                    Text(debt ? tl('يُسجَّل ديناً عليه') : tl('استلام كاش الآن'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.muted().copyWith(fontSize: 10.5, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _quickChip(int v) {
    return ActionChip(
      label: Text(formatIQD(v), style: AppType.pillBold(color: AppColors.textHi)),
      backgroundColor: AppColors.surfaceInput,
      side: BorderSide(color: AppColors.border),
      onPressed: _locked ? null : () => _amountCtrl.text = formatIQD(v),
    );
  }
}
