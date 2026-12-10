import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/company_route.dart';
import '../../../api/pay_fixes_api.dart';
import '../../../api/payment_voids_api.dart';
import '../../../api/settlements_api.dart';
import '../../../api/transfer_pay_api.dart' show TwCover;
import '../../../core/util/format.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../services/settlement_print.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../settle_widgets.dart';
import '../settle_moves_export.dart';
import '../settle_search_view.dart';
import '../tw_cover_line.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/print_feedback.dart';
import '../../subscribers/sheets/pay_fix_sheet.dart';
import '../../subscribers/sheets/payment_void_sheet.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// سند التسوية: اللقطة، وحصص المنفّذين، والحركات، والطباعة، والإلغاء.
/// يُرجع `true` حين أُلغي السجلّ (فتعيد الشاشة الحساب).
///
/// [companyKey] («كل الشركات»، ٩ نوفمبر — مراجعة 179): شركة الصندوق لحظة فتح السند (null = المفتوحة) — قراءته وإلغاؤه لها
/// صراحةً مهما تبدّل تحته وهو مفتوح.
///
/// [onMoneyChanged] («إلغاء تسديد»، ١١ نوفمبر): تسديدٌ من حركات السند أُلغي — مبلغه خرج من **الحساب الحاليّ** (السند كما هو)،
/// فتعيد الشاشة حسابه فوراً ولو بقي السند مفتوحاً أو أُغلق بالسحب.
///
/// [initialSearch] («البحث بكلّ التسويات»، ٢٨ نوفمبر): فُتح من رأس تسويةٍ في النتائج ⇒ حركاته مفتوحةٌ مبحوثةً بالنصّ نفسه (بالخادم
/// على كلّ حركاته، لا المعروض).
Future<bool?> showSettlementDetailSheet(
  BuildContext context, {
  required int id,
  required int? headId,
  required bool canVoid,
  required String? companyKey,
  VoidCallback? onMoneyChanged,
  String initialSearch = '',
}) {
  return showAppSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => _DetailSheet(
      id: id,
      headId: headId,
      canVoid: canVoid,
      companyKey: companyKey,
      onMoneyChanged: onMoneyChanged,
      initialSearch: initialSearch,
    ),
  );
}

class _DetailSheet extends StatefulWidget {
  const _DetailSheet({
    required this.id,
    required this.headId,
    required this.canVoid,
    required this.companyKey,
    this.onMoneyChanged,
    this.initialSearch = '',
  });
  final int id;
  final int? headId;
  final bool canVoid;
  final String? companyKey;
  final VoidCallback? onMoneyChanged;
  final String initialSearch;

  @override
  State<_DetailSheet> createState() => _DetailSheetState();
}

class _DetailSheetState extends State<_DetailSheet> {
  SettlementRecord? _s;
  bool _loading = true;
  String? _error;
  bool _showMoves = false;
  bool _movesLoading = false;
  List<BoxMovement> _moves = const [];
  bool _movesMore = false;
  bool _printing = false;
  bool _voiding = false;

  /// البحث في حركات السند (٢٨ نوفمبر — بالخادم على كلّها): من رأسه في نتائج «البحث بكلّ التسويات» يبدأ بنصّها والحركات مفتوحة.
  late String _q = widget.initialSearch.trim();

  /// «إلغاء تسديد»: حال تسديدات حركات السند وهل يلغي هذا الفاعل — للشركة المفتوحة وحدها.
  PaymentVoidStatus _voids = PaymentVoidStatus.off;
  int _voidsGen = 0;

  /// «تصحيح الدفع» (١٠ ديسمبر): حال تفعيلات السند النقديّة — التصحيح يقع في الحساب الحاليّ والسند يبقى كما هو.
  PayFixStatus _fixes = PayFixStatus.off;
  int _fixGen = 0;

  /// «لمن السحب» (٢٩ نوفمبر): الحوالات التي غطّاها كلّ «سحب من الحوالات» في السند — للشركة المفتوحة وحدها.
  Map<int, TwCover> _covers = const {};
  int _coversGen = 0;

  @override
  void initState() {
    super.initState();
    _load();
    if (_q.isNotEmpty) _showMoves = true; // النتائج من البحث؛ قائمة حركاته حين يُمسح
  }

  void _onQuery(String v) {
    setState(() => _q = v);
    if (v.isEmpty && _showMoves && _moves.isEmpty && !_movesLoading) _fetchMoves();
  }

  Future<void> _load() async {
    final r = await CompanyRoute.pin(widget.companyKey, () => SettlementsApi.get(widget.id));
    if (!mounted) return;
    setState(() {
      _s = r.data;
      _error = r.data == null ? (r.message ?? 'common.load_failed'.tr()) : null;
      _loading = false;
    });
  }

  /// الإلغاء لآخر سجلٍّ فعّال وحده، وللمدير صاحب الحساب.
  bool get _canVoidThis {
    final s = _s;
    return s != null && widget.canVoid && !s.isVoided && s.id == widget.headId;
  }

  Future<void> _toggleMoves() async {
    if (_showMoves) {
      setState(() => _showMoves = false);
      return;
    }
    setState(() => _showMoves = true);
    if (_moves.isNotEmpty || _q.isNotEmpty) return;
    await _fetchMoves();
  }

  Future<void> _fetchMoves() async {
    setState(() => _movesLoading = true);
    final r = await CompanyRoute.pin(widget.companyKey, () => SettlementsApi.movements(settlement: '${widget.id}', limit: 200));
    if (!mounted) return;
    setState(() {
      _moves = r.items;
      _movesMore = r.hasMore;
      _movesLoading = false;
    });
    _loadVoids(r.items);
    _loadCovers(r.items);
    _loadFixes(r.items);
  }

  Future<void> _loadFixes(List<BoxMovement> moves) async {
    final gen = ++_fixGen;
    final st = await loadSettleFixes(moves, openCompany: widget.companyKey == null);
    if (!mounted || gen != _fixGen) return;
    setState(() => _fixes = st);
  }

  PaymentVoidAction _fixActionFor(BoxMovement m) {
    if (widget.companyKey != null || (m.subscriber ?? '').isEmpty) return PaymentVoidAction.none;
    return _fixes.actionFor(settleFixActIdOf(m));
  }

  Future<void> _openFix(BoxMovement m) async {
    final id = settleFixActIdOf(m);
    final sub = m.subscriber ?? '';
    if (id == null || sub.isEmpty || widget.companyKey != null) return;
    final changed = await showPayFixSheet(context, activationId: id, cash: m.amount, subscriber: sub, name: m.subscriberName);
    if (!mounted) return;
    // السند نفسه لا يتغيّر (التصحيح يقع في الحساب الحاليّ): شارة التفعيل هنا، والصندوق عند الشاشة
    if (changed == true) widget.onMoneyChanged?.call();
    _loadFixes(_moves);
  }

  Future<void> _loadCovers(List<BoxMovement> moves) async {
    final gen = ++_coversGen;
    final c = await loadTwCovers(moves, openCompany: widget.companyKey == null);
    if (!mounted || gen != _coversGen) return;
    setState(() => _covers = c);
  }

  Future<void> _loadVoids(List<BoxMovement> moves) async {
    final gen = ++_voidsGen;
    final ids = widget.companyKey != null
        ? const <int>[]
        : [
            for (final m in moves)
              if (m.paymentActivityId != null) m.paymentActivityId!,
          ];
    final st = ids.isEmpty ? PaymentVoidStatus.off : await PaymentVoidsApi.status(ids);
    if (!mounted || gen != _voidsGen) return;
    setState(() => _voids = st);
  }

  PaymentVoidAction _voidActionFor(BoxMovement m) {
    if (widget.companyKey != null || (m.subscriber ?? '').isEmpty) return PaymentVoidAction.none;
    return _voids.actionFor(m.paymentActivityId);
  }

  Future<void> _openVoid(BoxMovement m) async {
    final id = m.paymentActivityId;
    final sub = m.subscriber ?? '';
    if (id == null || sub.isEmpty) return;
    final changed = await showPaymentVoidSheet(context, paymentId: id, amount: m.amount, subscriber: sub, name: m.subscriberName);
    if (!mounted) return;
    // السند نفسه لا يتغيّر (الإلغاء يقع في الحساب الحاليّ): شارة التسديد هنا، والصندوق عند الشاشة
    if (changed == true) widget.onMoneyChanged?.call();
    _loadVoids(_moves);
  }

  Future<void> _print() async {
    final s = _s;
    if (s == null || _printing) return;
    setState(() => _printing = true);
    // باسم شركة الصندوق ومديرها (null = المفتوحة) — التحقّق الثاني من 179
    final r = await SettlementPrint.printVoucher(s, companyKey: widget.companyKey);
    if (!mounted) return;
    setState(() => _printing = false);
    showPrintResult(context, r);
  }

  Future<void> _void() async {
    final s = _s;
    if (s == null || _voiding) return;
    final reason = await _askVoidReason(context, opening: s.isOpening);
    if (reason == null || !mounted) return;
    setState(() => _voiding = true);
    final r = await SettlementsApi.voidSettlement(s.id, reason, companyKey: widget.companyKey);
    if (!mounted) return;
    setState(() => _voiding = false);
    showSheetSnack(
      context,
      r.message ?? (r.ok ? 'common.success'.tr() : 'common.load_failed'.tr()),
      isError: !r.ok,
    );
    if (r.ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final s = _s;
    final title = s == null
        ? 'settle.voucher'.tr()
        : (s.isOpening
            ? 'settle.opening_title'.tr()
            : 'settle.voucher_title'.tr(namedArgs: {'n': '${s.number}'}));
    return DesignSheet(
      header: SheetHeaderBar(
        icon: s?.isOpening == true ? LucideIcons.play300 : LucideIcons.receiptText300,
        title: title,
        subtitle: s == null ? '' : settleWhen(s.cutAt, weekday: true),
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: 'settle.print'.tr(),
        icon: LucideIcons.printer300,
        busy: _printing,
        enabled: s != null && !_voiding,
        onPressed: _print,
        leading: _canVoidThis
            ? SheetFooterIconButton(
                icon: LucideIcons.rotateCcw300,
                color: AppColors.error,
                onTap: _voiding ? null : _void,
              )
            : null,
      ),
      body: _loading
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: Sp.huge),
              child: Center(child: CircularProgressIndicator()),
            )
          : (s == null
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: Sp.xl),
                  child: Text(
                    _error ?? 'common.load_failed'.tr(),
                    style: AppType.body(color: AppColors.error),
                  ),
                )
              : _content(s)),
    );
  }

  Widget _content(SettlementRecord s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (s.isVoided) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: AppTone.danger.softBg,
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: AppTone.danger.softBorder),
            ),
            child: Text(
              'settle.voided_line'.tr(namedArgs: {
                'when': settleWhen(s.voidedAt),
                'who': s.voidedBy ?? '—',
                'reason': s.voidReason ?? '',
              }),
              style: AppType.body(color: AppTone.danger.onSoft),
            ),
          ),
          const SizedBox(height: Sp.lg),
        ],
        SheetRowsGroup(rows: [
          if (!s.isOpening)
            SheetRowData(label: 'settle.from'.tr(), value: settleWhen(s.periodStartAt)),
          SheetRowData(
            label: s.isOpening ? 'settle.starts_from'.tr() : 'settle.to'.tr(),
            value: settleWhen(s.cutAt),
          ),
          if ((s.actingEmployeeUsername ?? '').isNotEmpty)
            SheetRowData(label: 'settle.done_by'.tr(), value: s.actingEmployeeUsername!),
        ]),
        const SizedBox(height: Sp.lg),
        if (s.isOpening)
          SheetRowsGroup(rows: [
            SheetRowData(
              label: 'settle.opening_balance'.tr(),
              value: settleMoney(s.openingBalance),
              strong: true,
            ),
          ])
        else
          SheetRowsGroup(rows: [
            if (s.openingBalance != 0)
              SheetRowData(
                label: 'settle.carried_balance'.tr(),
                value: settleMoney(s.openingBalance),
              ),
            SheetRowData(
              label: '${'settle.cash_activations'.tr()} · ${s.cashActivations.count}',
              value: '+${formatIQD(s.cashActivations.sum)}',
              valueColor: AppColors.success,
            ),
            SheetRowData(
              label: '${'settle.debt_payments'.tr()} · ${s.debtPayments.count}',
              value: '+${formatIQD(s.debtPayments.sum)}',
              valueColor: AppColors.success,
            ),
            if (s.salesCash.count > 0)
              SheetRowData(
                label: '${'settle.sales_cash'.tr()} · ${s.salesCash.count}',
                value: '${s.salesCash.sum < 0 ? '−' : '+'}${formatIQD(s.salesCash.sum)}',
                valueColor: s.salesCash.sum < 0 ? AppColors.error : AppColors.success,
              ),
            SheetRowData(
              label: '${'settle.expenses'.tr()} · ${s.expenses.count}',
              value: '−${formatIQD(s.expenses.sum)}',
              valueColor: AppColors.error,
            ),
            if (s.goodsPurchases.count > 0)
              SheetRowData(
                label: '${goodsBoxLine(s.goodsPurchases).label} · ${s.goodsPurchases.count}',
                value: goodsBoxLine(s.goodsPurchases).value,
                valueColor: goodsBoxLine(s.goodsPurchases).out ? AppColors.error : AppColors.success,
              ),
            if (s.employeeMoves.count > 0)
              SheetRowData(
                label: '${employeeBoxLine(s.employeeMoves).label} · ${s.employeeMoves.count}',
                value: employeeBoxLine(s.employeeMoves).value,
                valueColor: employeeBoxLine(s.employeeMoves).out ? AppColors.error : AppColors.success,
              ),
            if (s.transferWithdrawals.count > 0)
              SheetRowData(
                label: '${transferBoxLine(s.transferWithdrawals).label} · ${s.transferWithdrawals.count}',
                value: transferBoxLine(s.transferWithdrawals).value,
                valueColor: transferBoxLine(s.transferWithdrawals).out ? AppColors.error : AppColors.success,
              ),
            if (s.managerMoves.count > 0)
              SheetRowData(
                label: '${managerBoxLine(s.managerMoves).label} · ${s.managerMoves.count}',
                value: managerBoxLine(s.managerMoves).value,
                valueColor: managerBoxLine(s.managerMoves).out ? AppColors.error : AppColors.success,
              ),
            SheetRowData(
              label: 'settle.expected'.tr(),
              value: settleMoney(s.expected),
              strong: true,
            ),
            SheetRowData(
              label: 'settle.received'.tr(),
              value: settleMoney(s.received),
              strong: true,
            ),
            SheetRowData(
              label: 'settle.carried'.tr(),
              value: settleMoney(s.carried),
            ),
          ]),
        if (!s.isOpening && s.newDebts.sum > 0) ...[
          const SizedBox(height: Sp.sm),
          Text(
            'settle.new_debts_short'.tr(namedArgs: {'amt': settleMoney(s.newDebts.sum)}),
            style: AppType.muted(),
          ),
        ],
        if (s.collectors.any((c) => !c.isManager)) ...[
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: 'settle.collectors_share'.tr(),
            child: CollectorsList(collectors: s.collectors),
          ),
        ],
        if ((s.note ?? '').isNotEmpty) ...[
          const SizedBox(height: Sp.lg),
          SheetBox(
            icon: LucideIcons.fileText300,
            alignTop: true,
            child: Text(s.note!, style: AppType.input()),
          ),
        ],
        if (!s.isOpening) ...[
          const SizedBox(height: Sp.lg),
          _movesSection(s),
        ],
      ],
    );
  }

  Widget _movesSection(SettlementRecord s) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: _toggleMoves,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'settle.voucher_moves'.tr(namedArgs: {'n': '${s.moveCount}'}),
                      style: AppType.bodyStrong(color: AppColors.textHi),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Icon(
                    _showMoves ? LucideIcons.chevronDown300 : tlChevronFwd,
                    size: 16,
                    color: AppColors.textLow,
                  ),
                ],
              ),
            ),
          ),
          // «سحب حركات التسوية» (٦ ديسمبر — المالك: «نريد سحب مو بس ملخص حتى الحركات»): كلّ حركات هذه التسوية بملفّ التقارير
          // (PDF · Excel · واتساب) — ظاهرٌ بلا فتح القائمة، والملفّ يجلبها كلّها لا المعروض (٢٠٠).
          if (s.moveCount > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: SettleMovesExportBar(key: const ValueKey('settle-dexport'), record: s, companyKey: widget.companyKey),
            ),
          if (_showMoves) ...[
            Divider(height: 1, color: AppColors.divider),
            Padding(
              padding: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, 0),
              child: SettleSearchField(
                key: const ValueKey('settle-dsearch-box'),
                fieldKey: const ValueKey('settle-dsearch'),
                hint: settleScopedHint,
                shortHint: settleScopedHintShort,
                initial: _q,
                onQuery: _onQuery,
              ),
            ),
            if (_q.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(Sp.md),
                child: SettleSearchView(q: _q, scope: '${widget.id}', companyKey: widget.companyKey),
              )
            else if (_movesLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: Sp.lg),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_moves.isEmpty)
              Padding(
                padding: const EdgeInsets.all(Sp.lg),
                child: Text('settle.no_moves_in_voucher'.tr(), style: AppType.muted()),
              )
            else ...[
              for (final m in _moves)
                MovementTile(
                  m: m,
                  voided: widget.companyKey == null ? _voids.of(m.paymentActivityId) : null,
                  cover: widget.companyKey == null ? twCoverFor(_covers, m) : null,
                  voidAction: _voidActionFor(m),
                  onVoid: () => _openVoid(m),
                  fixed: widget.companyKey == null ? _fixes.of(settleFixActIdOf(m)) : null,
                  fixAction: _fixActionFor(m),
                  onFix: () => _openFix(m),
                ),
              if (_movesMore)
                Padding(
                  padding: const EdgeInsets.all(Sp.md),
                  child: Text(
                    'settle.moves_truncated'.tr(),
                    style: AppType.muted(),
                    textAlign: TextAlign.center,
                  ),
                ),
            ],
          ],
        ],
      ),
    );
  }
}

/// سبب الإلغاء — إلزاميّ، ثلاثة أحرف على الأقلّ (كالخادم).
Future<String?> _askVoidReason(BuildContext context, {required bool opening}) {
  return showAppSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => _VoidReasonSheet(opening: opening),
  );
}

class _VoidReasonSheet extends StatefulWidget {
  const _VoidReasonSheet({required this.opening});
  final bool opening;

  @override
  State<_VoidReasonSheet> createState() => _VoidReasonSheetState();
}

class _VoidReasonSheetState extends State<_VoidReasonSheet> {
  final _ctrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _ctrl.removeListener(_changed);
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final ok = _ctrl.text.trim().length >= 3;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.rotateCcw300,
        title: widget.opening
            ? 'settle.void_opening_title'.tr()
            : 'settle.void_title'.tr(),
        subtitle: '',
        tint: AppColors.error,
        tintBg: AppColors.dangerSoftBg,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: 'settle.void_confirm'.tr(),
        icon: LucideIcons.rotateCcw300,
        color: AppColors.errorFill,
        enabled: ok,
        onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.opening
                ? 'settle.void_explain_opening'.tr()
                : 'settle.void_explain'.tr(),
            style: AppType.rowValue(color: AppColors.textBody).copyWith(height: 1.6),
          ),
          const SizedBox(height: Sp.lg),
          SheetNoteField(
            controller: _ctrl,
            hint: 'settle.void_reason_hint'.tr(),
            maxLength: 500,
            minLines: 2,
            maxLines: 4,
          ),
        ],
      ),
    );
  }
}
