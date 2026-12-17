import 'dart:async';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/subscribers_api.dart';
import '../../../core/util/format.dart';
import '../../../models/subscriber.dart';
import '../../../services/merged_mode.dart';
import '../../../services/subscriber_events.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../core/util/amount_input.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../widgets/merged_write_lock.dart';
import '../../../services/transfer_pay.dart';
import '../../../widgets/paid_via_picker.dart';
import '../../../services/op_date.dart';
import '../../../api/op_date_api.dart';
import '../../../widgets/op_date_picker.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Bottom sheet لإضافة رصيدٍ دائنٍ للمشترك — **عكس «إضافة الدين»** (طلب المالك
/// ٢٧ أكتوبر «اضافة مبلغ رصيد للمشترك … عكس الدين»). مرآةٌ لـ`showAddDebtSheet`
/// بإشارةٍ موجبة ولونٍ أخضر: الرصيد يزيد (`balance + amount`)، والمعاينة تُظهر
/// الناتج (دائن إن صار موجباً، أو ديناً متبقّياً إن بقي سالباً). يرسل إلى
/// `/api/v2/subscribers/:idx/add-credit`.
///
/// «نوع الرصيد» (١٧ نوفمبر — المالك: «اضمنها ضمن التقارير المالية وتقارير الارصده»): اختيارٌ صريح بلا اختيارٍ مسبق —
/// «استلمت نقداً» (مقدّمٌ يدخل الصندوق والنقد المُستلم الآن؛ والتفعيل منه لاحقاً «غير نقدي» لا يُعدّ نقداً ثانيةً) أو
/// «تعويض بلا نقد». الزرّ معطّلٌ حتى يُختار؛ ويُرسل `credit_kind`.
Future<bool?> showAddCreditSheet(BuildContext context, Subscriber sub, {int? initialAmount}) {
  if (mergedWriteBlocked(context, sub)) return Future.value(false);
  return showAppSheet<bool>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _AddCreditSheet(sub: sub, initialAmount: initialAmount),
  );
}

class _AddCreditSheet extends StatefulWidget {
  const _AddCreditSheet({required this.sub, this.initialAmount});
  final Subscriber sub;

  /// مبلغٌ مسبق من الأمر الصوتيّ (٧ نوفمبر): يظهر بالخانة، والتنفيذ بضغطة الوكيل كالعادة.
  final int? initialAmount;

  @override
  State<_AddCreditSheet> createState() => _AddCreditSheetState();
}

class _AddCreditSheetState extends State<_AddCreditSheet> {
  final _amountCtrl = TextEditingController();
  final _commentCtrl = TextEditingController();
  int _amount = 0;
  bool _submitting = false;
  bool _suppressFormat = false;

  /// `cash` | `comp` | null (لم يُختر بعد — الزرّ معطّل).
  String? _kind;

  /// «استلمته» تحت «استلمت المبلغ» (٢٣ نوفمبر — «الحوالات»): كاش افتراضيّاً، أو حوالة بطريقتها.
  /// صفّ شركةٍ بمفتاحها يأخذ اختياراً سُجّل لمشتركها هي (الرقم نفسه في شركةٍ أخرى مشتركٌ آخر).
  late PaidVia _paidVia = TransferPay.initialFor(widget.sub.idx, companyKey: widget.sub.companyKey);

  /// صفّ الشركة المفتوحة (أو بلا مفتاح) — «تاريخ العمليّة» لها وحدها.
  late bool _onOpenCompany = widget.sub.companyKey == null;

  /// شركة الصفّ حين ليست المفتوحة («كل الشركات»، ١١ ديسمبر): «استلمته» لها بما أعلنه خادمها هي ([TransferPay.onFor]) وبأسمائها.
  String? get _routedKey => _onOpenCompany ? null : widget.sub.companyKey;
  bool get _viaAnnounced => _onOpenCompany ? TransferPay.available.value : TransferPay.onFor(_routedKey);

  bool get _viaOn => _viaAnnounced;

  /// «تاريخ العمليّة» (٥ ديسمبر) — كالتسديد: لشركة الصفّ (صفُّ شركةٍ أخرى بقدرة شركته — ١٧ ديسمبر).
  OpDateChoice _opDate = OpDateChoice.now;

  /// «كل الشركات» (١٧ ديسمبر — الخادم moneyopts_routed): صفّ شركةٍ أخرى ⇒ قدرة «تاريخ العمليّة» لشركته هي (قراءةٌ موجَّهة —
  /// صلاحيّة الموظّف وأيّامه هناك)، والحقل يظهر حين يعلن خادمها كتابتها الموجَّهة. صفّ المفتوحة كما كان.
  OpDateCap? _rowOpCap;
  OpDateCap get _opCap => _onOpenCompany ? OpDate.cap.value : (_rowOpCap ?? OpDateCap.off);
  bool get _opOn => _opCap.can;

  void _onTransferSetting() {
    if (mounted) setState(() {});
  }

  late final double _currentBalance = widget.sub.balanceAmount;
  late final double _currentDebt =
      _currentBalance < 0 ? _currentBalance.abs() : 0.0;
  late final double _currentCredit =
      _currentBalance > 0 ? _currentBalance : 0.0;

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
    // «الحوالات»: إعداد الصفحة (مرّةً كلّ دقيقة) — وصوله يعيد البناء؛ وهل الصفّ للشركة المفتوحة
    TransferPay.available.addListener(_onTransferSetting);
    TransferPay.companyTick.addListener(_onTransferSetting);
    TransferPay.refresh();
    // «تاريخ العمليّة»: قدرة الصفحة (مرّةً كلّ دقيقة) — الحقل يُبنى بمستمعه
    OpDate.refresh();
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
          // شركةٌ أخرى: خادمها هي يعلن «استلمته» لها (أو لا يعلن ⇒ كاشٌ كما كان) — وصول جوابه يعيد البناء ([_onTransferSetting])
          TransferPay.refreshCompany(widget.sub.companyKey!);
          // و«تاريخ العمليّة» بقدرة شركته هي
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
    if (!mounted || _onOpenCompany) return;
    setState(() {
      _rowOpCap = op ?? OpDateCap.off;
    });
  }

  @override
  void dispose() {
    TransferPay.available.removeListener(_onTransferSetting);
    TransferPay.companyTick.removeListener(_onTransferSetting);
    _amountCtrl.dispose();
    _commentCtrl.dispose();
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

  bool get _canSubmit =>
      !_submitting &&
      widget.sub.idx != null &&
      _amount > 0 &&
      _kind != null &&
      // «الحوالات»: «أخرى» بلا اسم لا تُرسل
      (_kind != 'cash' || !_viaOn || _paidVia.valid) &&
      // «تاريخ العمليّة»: مستقبلٌ أو أقدم من الحدّ لا يُرسل
      (!_opOn || OpDate.problemOf(_opDate, _opCap.maxDays, closed: _opCap.closed) == null);

  Future<void> _confirmAndSubmit() async {
    final amount = _amount.toDouble();
    final newBalance = _currentBalance + amount;
    final after = newBalance >= 0
        ? tl('الرصيد الجديد (دائن): {0} {1}', [kCurrencyCode, formatIQD(newBalance.round())])
        : tl('الدين المتبقّي: {0} {1}', [kCurrencyCode, formatIQD(newBalance.abs().round())]);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          tl('تأكيد إضافة الرصيد'),
          style: AppType.label(color: AppColors.textHi)
              .copyWith(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: Text(
          tl('سيتم إضافة {0} {1} كرصيدٍ دائن إلى '
          '"{2}" — {3}.\n{4}', [kCurrencyCode, formatIQD(amount.round()), widget.sub.fullName, _kind == 'comp' ? tl('تعويض بلا نقد') : _viaOn && _paidVia.isTransfer ? tl('استلمته {0}', [_paidVia.label]) : tl('استلمت المبلغ نقداً'), after]),
          style: AppType.subtitle(color: AppColors.textMid),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tl('إلغاء')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.successFill,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tl('تأكيد')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _submit();
  }

  Future<void> _submit() async {
    final idx = widget.sub.idx;
    if (idx == null) return;
    setState(() => _submitting = true);
    final kind = _kind;
    if (kind == null) return;
    // «الحوالات»: لقطةٌ قبل الانتظار — مع «استلمت المبلغ» وحده، والكاش (أو الميزة مطفأة) لا يُرسل شيئاً
    final paidVia = kind == 'cash' && _viaOn ? _paidVia : PaidVia.cash;
    final opAt = _opOn ? OpDate.opAtOf(_opDate) : null;
    final result = await MergedOps.write(widget.sub, () => SubscribersApi.addCredit(
      idx: idx,
      amount: _amount.toDouble(),
      creditKind: kind,
      comment:
          _commentCtrl.text.trim().isEmpty ? null : _commentCtrl.text.trim(),
      paidVia: paidVia,
      opAt: opAt,
    ));
    if (!mounted) return;
    setState(() => _submitting = false);
    if (result.ok) SubscriberEvents.notifyChange();
    showSheetSnack(
      context,
      result.ok
          ? (kind == 'comp'
              ? tl('تم إضافة الرصيد (تعويض)')
              : paidVia.isTransfer
                  ? tl('تم إضافة الرصيد ({0})', [paidVia.label])
                  : tl('تم إضافة الرصيد (نقداً)')) +
              OpDate.doneSuffix(opAt)
          : (result.message ?? tl('فشل إضافة الرصيد')),
      isError: !result.ok,
    );
    if (result.ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final newBalance = _currentBalance + _amount.toDouble();
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.coins300,
        title: tl('إضافة رصيد'),
        // «كل الشركات»: شركته مع اسمه — المال يُكتب لشركةٍ يراها قبل التأكيد
        subtitle: MergedOps.sheetSubtitle(widget.sub),
        tint: AppColors.successFill,
        tintBg: AppColors.successSoftBg,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _submitting ? tl('جارٍ الإضافة...') : tl('إضافة رصيد'),
        icon: LucideIcons.plus300,
        color: AppColors.successFill,
        enabled: _canSubmit,
        busy: _submitting,
        onPressed: _confirmAndSubmit,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _currentStatus(),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: tl('قيمة الرصيد المضاف'),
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
                    currency: kCurrencyCode,
                    onValue: (v) => setState(() => _amount = v),
                  ),
                ),
                const SizedBox(height: 9),
                // الشرائح **تُضيف** لا تستبدل (نقر 10k مرّتين = 20k) — كـ«إضافة الدين».
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: [
                    for (final c in _chips)
                      SheetQuickChip(
                        label: _formatThousands(c),
                        selected: _amount == c,
                        onTap: () => _addToAmount(c),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: tl('نوع الرصيد'),
            gap: 9,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetChoiceTiles(
                  compact: true,
                  // «الحوالات»: «استلمت المبلغ» كاشاً أو حوالة (تحتها)؛ قبل أن يعرفها الخادم «استلمت نقداً» كما كانت
                  labels: [_viaOn ? tl('استلمت المبلغ') : tl('استلمت نقداً'), tl('تعويض بلا نقد')],
                  icons: const [LucideIcons.banknote300, LucideIcons.gift300],
                  selectedIndex: _kind == 'cash' ? 0 : _kind == 'comp' ? 1 : -1,
                  enabled: !_submitting,
                  onSelect: (i) => setState(() => _kind = i == 0 ? 'cash' : 'comp'),
                ),
                if (_kind == 'cash' && _viaOn) ...[
                  const SizedBox(height: Sp.md),
                  PaidViaPicker(
                    value: _paidVia,
                    recentOthers: _routedKey == null ? null : TransferPay.namesFor(_routedKey),
                    enabled: !_submitting,
                    onChanged: (v) => setState(() => _paidVia = v),
                  ),
                ],
                const SizedBox(height: 7),
                Text(
                  _kind == 'cash'
                      // «الحوالات»: أين يذهب المبلغ يقوله سطر «استلمته» فوق — هنا ما بعده وحده
                      ? (_viaOn
                          ? tl('يُحسب مستلَماً الآن، والتفعيل منه لاحقاً لا يُحسب مرّةً ثانية.')
                          : tl('يدخل الصندوق والنقد المُستلم الآن، والتفعيل منه لاحقاً لا يُحسب نقداً مرّةً ثانية.'))
                      : _kind == 'comp'
                          ? tl('لا نقد: لا يدخل الصندوق ولا النقد المُستلم.')
                          : tl('اختر: استلمت المبلغ من المشترك نقداً، أم هو تعويضٌ منك بلا نقد؟'),
                  style: AppType.muted(),
                ),
              ],
            ),
          ),
          const SizedBox(height: Sp.lg),
          SheetBox(
            icon: LucideIcons.fileText300,
            child: TextField(
              controller: _commentCtrl,
              style: AppType.input(),
              maxLength: 120,
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: tl('سبب إضافة الرصيد (اختياري)'),
                hintStyle: AppType.input(color: AppColors.textPlaceholder),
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
                      kind: OpDateKind.credit,
                      enabled: !_submitting,
                      onChanged: (v) => setState(() => _opDate = v),
                    ),
                  );
            },
          ),
          if (_amount > 0) ...[
            const SizedBox(height: Sp.lg),
            SheetResultBanner(
              icon: LucideIcons.arrowLeft300,
              label: newBalance >= 0 ? tl('الرصيد بعد الإضافة (دائن)') : tl('الدين بعد الإضافة'),
              value: '$kCurrencyCode ${formatIQD(newBalance.abs().round())}',
              tone: newBalance >= 0 ? AppTone.success : AppTone.warning,
            ),
          ],
        ],
      ),
    );
  }

  static const _chips = [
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

  /// صندوق الحالة أعلى الشيت — الدين الحاليّ (أحمر) أو الرصيد الدائن (أخضر) أو لا شيء.
  Widget _currentStatus() {
    if (_currentDebt > 0) {
      return SheetSummaryBox(
        label: tl('الدين الحالي'),
        value: '$kCurrencyCode ${formatIQD(_currentDebt.round())}',
        valueColor: AppColors.error,
      );
    }
    if (_currentCredit > 0) {
      return SheetSummaryBox(
        label: tl('الرصيد الحالي (له)'),
        value: '$kCurrencyCode ${formatIQD(_currentCredit.round())}',
        valueColor: AppColors.brandAccent,
      );
    }
    return SheetSummaryBox(
      label: tl('الرصيد الحالي'),
      value: 'لا يوجد',
      valueColor: AppColors.textMid,
    );
  }
}
