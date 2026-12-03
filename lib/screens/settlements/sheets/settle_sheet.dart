import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/company_route.dart';
import '../../../api/settlements_api.dart';
import '../../../core/util/amount_input.dart';
import '../../../core/util/format.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../settle_widgets.dart';
import '../../../core/widgets/app_sheet.dart';

/// شيت التسوية: معاينةٌ طازجة ← المبلغ المستلَم فعلاً ← تأكيد.
/// يُرجع السند المحفوظ عند النجاح، و`null` عند الإغلاق.
///
/// [companyKey] («كل الشركات»، ٩ نوفمبر — مراجعة 179): شركة الصندوق كما كانت لحظة فتح الشيت (null = المفتوحة) — المعاينة
/// والتسوية لها صراحةً مهما تبدّل تحته وهو مفتوح (كانت تُحسم لحظة الإرسال فتذهب لصندوقٍ آخر). [companyName] اسمها تحت العنوان.
Future<SettlementRecord?> showSettleSheet(BuildContext context, {required String? companyKey, String? companyName}) {
  return showAppSheet<SettlementRecord>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => _SettleSheet(companyKey: companyKey, companyName: companyName),
  );
}

class _SettleSheet extends StatefulWidget {
  const _SettleSheet({required this.companyKey, this.companyName});
  final String? companyKey;
  final String? companyName;

  @override
  State<_SettleSheet> createState() => _SettleSheetState();
}

class _SettleSheetState extends State<_SettleSheet> {
  final _amountCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  CurrentAccount? _preview;
  bool _loading = true;
  String? _error;
  int _received = 0;
  bool _submitting = false;

  /// مفتاح منع التكرار — يتجدّد مع كلّ معاينة (انظر [_apply]).
  String _key = SettlementsApi.newIdempotencyKey();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  /// معاينة طازجة لا ما في الشاشة: ما يراه المدير هنا هو ما يُسوّى.
  Future<void> _load() async {
    final r = await CompanyRoute.pin(widget.companyKey, SettlementsApi.current);
    if (!mounted) return;
    final d = r.data;
    if (d == null || !d.started || d.cut == null) {
      setState(() {
        _loading = false;
        _error = (d != null && !d.started)
            ? 'settle.no_start'.tr()
            : (r.message ?? 'common.load_failed'.tr());
      });
      return;
    }
    _apply(d);
  }

  int get _full => _preview == null || _preview!.expected <= 0
      ? 0
      : _preview!.expected.round();

  void _apply(CurrentAccount d) {
    setState(() {
      _preview = d;
      _loading = false;
      _error = null;
      _key = SettlementsApi.newIdempotencyKey();
    });
    _setReceived(_full);
  }

  void _setReceived(int v) {
    // المستمع في AmountTextField يقرأ النصّ ويُبلغ onValue بالقيمة.
    _amountCtrl.text = AmountShorthand.format(v);
    setState(() => _received = v);
  }

  Future<void> _submit() async {
    final p = _preview;
    final cut = p?.cut;
    if (p == null || cut == null || _submitting) return;
    setState(() => _submitting = true);
    final r = await SettlementsApi.settle(
      cut: cut,
      expected: p.expected,
      received: _received,
      note: _noteCtrl.text.trim(),
      idempotencyKey: _key,
      companyKey: widget.companyKey,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    final saved = r.settlement;
    if (r.ok && saved != null) {
      showSheetSnack(
        context,
        r.message ?? 'settle.done'.tr(namedArgs: {'n': '${saved.number}'}),
      );
      Navigator.of(context).pop(saved);
      return;
    }
    // تغيّرت صرفيةٌ أو سُجّلت تسويةٌ أخرى منذ المعاينة: الخادم يرسل
    // الأرقام الجديدة، فتُعرض ويُعاد التأكيد عليها لا على القديمة.
    final fresh = r.current;
    if ((r.code == 'STALE' || r.code == 'HEAD_CHANGED') &&
        fresh != null &&
        fresh.cut != null) {
      _apply(fresh);
    }
    showSheetSnack(context, r.message ?? 'common.load_failed'.tr(), isError: true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final p = _preview;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.handCoins300,
        title: 'settle.sheet_title'.tr(),
        subtitle: [
          if ((widget.companyName ?? '').trim().isNotEmpty) '«${widget.companyName!.trim()}»',
          p == null
              ? 'settle.loading'.tr()
              : 'settle.sheet_from'.tr(namedArgs: {'when': settleWhen(p.periodStart, weekday: true)}),
        ].join(' · '),
        onClose: _submitting ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: p == null
            ? 'settle.confirm_plain'.tr()
            : 'settle.confirm'.tr(namedArgs: {'amt': formatIQD(_received)}),
        icon: LucideIcons.handCoins300,
        enabled: p != null && !_loading,
        busy: _submitting,
        onPressed: _submit,
      ),
      body: _loading
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: Sp.huge),
              child: Center(child: CircularProgressIndicator()),
            )
          : (p == null
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: Sp.xl),
                  child: Text(
                    _error ?? 'common.load_failed'.tr(),
                    style: AppType.body(color: AppColors.error),
                  ),
                )
              : _content(p)),
    );
  }

  Widget _content(CurrentAccount p) {
    final opening = p.head?.isOpening ?? true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetRowsGroup(rows: [
          if (p.openingBalance != 0)
            SheetRowData(
              label: opening
                  ? 'settle.opening_balance'.tr()
                  : 'settle.carried_balance'.tr(),
              value: settleMoney(p.openingBalance),
            ),
          SheetRowData(
            label: '${'settle.cash_activations'.tr()} · ${p.cashActivations.count}',
            value: '+${formatIQD(p.cashActivations.sum)}',
            valueColor: AppColors.success,
          ),
          SheetRowData(
            label: '${'settle.debt_payments'.tr()} · ${p.debtPayments.count}',
            value: '+${formatIQD(p.debtPayments.sum)}',
            valueColor: AppColors.success,
          ),
          if (p.salesCash.count > 0)
            SheetRowData(
              label: '${'settle.sales_cash'.tr()} · ${p.salesCash.count}',
              value: '${p.salesCash.sum < 0 ? '−' : '+'}${formatIQD(p.salesCash.sum)}',
              valueColor: p.salesCash.sum < 0 ? AppColors.error : AppColors.success,
            ),
          SheetRowData(
            label: '${'settle.expenses'.tr()} · ${p.expenses.count}',
            value: '−${formatIQD(p.expenses.sum)}',
            valueColor: AppColors.error,
          ),
          if (p.goodsPurchases.count > 0)
            SheetRowData(
              label: '${goodsBoxLine(p.goodsPurchases).label} · ${p.goodsPurchases.count}',
              value: goodsBoxLine(p.goodsPurchases).value,
              valueColor: goodsBoxLine(p.goodsPurchases).out ? AppColors.error : AppColors.success,
            ),
          if (p.employeeMoves.count > 0)
            SheetRowData(
              label: '${employeeBoxLine(p.employeeMoves).label} · ${p.employeeMoves.count}',
              value: employeeBoxLine(p.employeeMoves).value,
              valueColor: employeeBoxLine(p.employeeMoves).out ? AppColors.error : AppColors.success,
            ),
          if (p.transferWithdrawals.count > 0)
            SheetRowData(
              label: '${transferBoxLine(p.transferWithdrawals).label} · ${p.transferWithdrawals.count}',
              value: transferBoxLine(p.transferWithdrawals).value,
              valueColor: transferBoxLine(p.transferWithdrawals).out ? AppColors.error : AppColors.success,
            ),
          if (p.managerMoves.count > 0)
            SheetRowData(
              label: '${managerBoxLine(p.managerMoves).label} · ${p.managerMoves.count}',
              value: managerBoxLine(p.managerMoves).value,
              valueColor: managerBoxLine(p.managerMoves).out ? AppColors.error : AppColors.success,
            ),
          SheetRowData(
            label: 'settle.expected'.tr(),
            value: settleMoney(p.expected),
            strong: true,
          ),
        ]),
        if (p.hasEmployees) ...[
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: 'settle.collectors_give'.tr(),
            child: CollectorsList(collectors: p.collectors),
          ),
        ],
        const SizedBox(height: Sp.lg),
        // الفرق فوق الحقل لا تحته: الكيبورد كان يغطّيه وهو يكتب (المالك ٢٤ أكتوبر: «التنبيه يكون بالاعلى»).
        _diff(p),
        const SizedBox(height: Sp.md),
        SheetSection(
          label: 'settle.received_label'.tr(),
          gap: 9,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetBox(
                focused: true,
                padding:
                    const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: 14),
                // ⚠️ بلا اختصار الآلاف: الحقل مملوءٌ بالمبلغ الدقيق، ومتوقَّعٌ
                // أقلّ من ألف كان سيصير ألوفاً بمجرّد لمس الحقل والخروج منه —
                // في تأكيد مال.
                child: AmountTextField(
                  controller: _amountCtrl,
                  currency: kCurrencyCode,
                  shorthand: false,
                  onValue: (v) => setState(() => _received = v),
                ),
              ),
              const SizedBox(height: 9),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  // بأيقونة: الشريحة بلا أيقونة تفرض LTR (مصمَّمة للأرقام).
                  SheetQuickChip(
                    label: 'settle.full_amount'.tr(),
                    icon: LucideIcons.checkCheck300,
                    selected: _received == _full,
                    onTap: () => _setReceived(_full),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: Sp.lg),
        SheetSection(
          label: 'settle.note_label'.tr(),
          child: SheetNoteField(
            controller: _noteCtrl,
            hint: 'settle.note_hint'.tr(),
            maxLength: 500,
            minLines: 2,
            maxLines: 4,
          ),
        ),
      ],
    );
  }

  /// الفرق بين المتوقّع والمستلَم — يُرحَّل رصيداً للفترة التالية.
  Widget _diff(CurrentAccount p) {
    final carried = p.expected - _received;
    if (carried.abs() < 0.005) {
      return SheetResultBanner(
        icon: LucideIcons.circleCheck300,
        label: 'settle.diff_zero'.tr(),
        value: '0',
        tone: AppTone.success,
      );
    }
    if (carried > 0) {
      return SheetResultBanner(
        icon: LucideIcons.info300,
        label: 'settle.diff_left'.tr(),
        value: settleMoney(carried),
        tone: AppTone.warning,
      );
    }
    if (p.expected < 0 && _received == 0) {
      return SheetResultBanner(
        icon: LucideIcons.triangleAlert300,
        label: 'settle.diff_deficit'.tr(),
        value: settleMoney(carried),
        tone: AppTone.danger,
      );
    }
    return SheetResultBanner(
      icon: LucideIcons.info300,
      label: 'settle.diff_over'.tr(),
      value: settleMoney(carried),
      tone: AppTone.info,
    );
  }
}
