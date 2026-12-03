import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/manager_debts_api.dart';
import '../../api/managers_api.dart';
import '../../core/util/format.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'sheets/add_custom_debt_sheet.dart';
import 'sheets/pay_custom_debt_sheet.dart';
import '../desktop/desk_widgets.dart';
import '../../core/widgets/money_text.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// شاشة "ديون أخرى" لمدير فرعي محدد. مطابق v1
/// manager_debts_provider + manager_movements_screen. تعرض:
///   • ملخص: إجمالي / المسدّد / المتبقي
///   • قائمة كل دين مفتوح/مغلق
///   • زر إضافة دين (FAB)
///   • نقر على الدين → sheet تسديد جزئي + قائمة الدفعات السابقة
class ManagerCustomDebtsScreen extends StatefulWidget {
  const ManagerCustomDebtsScreen({super.key, required this.manager});
  final Manager manager;

  @override
  State<ManagerCustomDebtsScreen> createState() =>
      _ManagerCustomDebtsScreenState();
}

class _ManagerCustomDebtsScreenState extends State<ManagerCustomDebtsScreen> {
  List<ManagerDebt> _debts = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final debts = await ManagerDebtsApi.list(debtorAdminId: widget.manager.id);
    if (!mounted) return;
    setState(() {
      _debts = debts;
      _loading = false;
    });
  }

  num get _totalOwed => _debts.fold<num>(0, (acc, d) => acc + d.amount);
  num get _totalPaid => _debts.fold<num>(0, (acc, d) => acc + d.paidAmount);
  num get _remaining {
    final r = _totalOwed - _totalPaid;
    return r < 0 ? 0 : r;
  }

  Future<void> _openAdd() async {
    final added = await showAddCustomDebtSheet(context, widget.manager);
    if (added == true) _load();
  }

  Future<void> _openDebt(ManagerDebt d) async {
    final changed = await showPayCustomDebtSheet(context, widget.manager, d);
    if (changed == true) _load();
  }

  Future<void> _confirmDelete(ManagerDebt d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(tl('حذف الدين')),
        content: Text(
          tl('حذف دين {0} {1}؟ هذا الإجراء لا يمكن التراجع عنه.', [kCurrencyCode, formatIQD(d.amount)]),
        ),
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
    final r = await ManagerDebtsApi.delete(d.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(r.ok ? tl('تم الحذف') : (r.message ?? tl('تعذّر الحذف'))),
        backgroundColor: r.ok ? AppColors.brand : AppColors.error,
        behavior: SnackBarBehavior.floating,
      ),
    );
    if (r.ok) _load();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final accent = AppColors.brandAccent;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(
            tl('ديون {0}', [widget.manager.username]),
            style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16),
          ),
          iconTheme: IconThemeData(color: AppColors.textHi),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: accent,
        foregroundColor: AppColors.onBrand,
        onPressed: _openAdd,
        icon: const Icon(LucideIcons.plus300, size: 16),
        label: Text(tl('دين جديد')),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          color: accent,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
                Sp.lg, Sp.md, Sp.lg, Sp.huge + Sp.huge),
            children: [
              _summaryCard(accent),
              const SizedBox(height: Sp.md),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: LookLoading(child: Center(child: CircularProgressIndicator())),
                )
              else if (_debts.isEmpty)
                _empty()
              else
                Column(
                  children: [
                    for (final d in _debts) ...[
                      _DebtTile(
                        debt: d,
                        onTap: () => _openDebt(d),
                        onDelete: () => _confirmDelete(d),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _summaryCard(Color accent) {
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            accent.withValues(alpha: 0.18),
            accent.withValues(alpha: 0.05),
          ],
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
        ),
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: accent.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(R.md),
                ),
                child: Icon(LucideIcons.receipt300, color: accent, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tl('الدين المتبقي'),
                      style: AppType.muted().copyWith(fontSize: 11),
                    ),
                    moneyText(
                      '$kCurrencyCode ${formatIQD(_remaining)}',
                      style: AppType.title(color: AppColors.textHi)
                          .copyWith(fontSize: 22, letterSpacing: -0.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: Sp.md),
          Row(
            children: [
              Expanded(
                  child: _miniStat(tl('الإجمالي'), _totalOwed, AppColors.textHi)),
              const SizedBox(width: 8),
              Expanded(
                  child: _miniStat(tl('المسدّد'), _totalPaid, AppColors.brand)),
              const SizedBox(width: 8),
              Expanded(
                  child: _miniStat(tl('عدد الديون'), _debts.length, accent,
                      isCount: true)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _miniStat(String label, num value, Color color,
      {bool isCount = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.borderSoft),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppType.muted().copyWith(fontSize: 10.5)),
          const SizedBox(height: 2),
          Text(
            isCount ? '${value.toInt()}' : '$kCurrencyCode ${formatIQD(value)}',
            style: AppType.label(color: color)
                .copyWith(fontSize: 12.5, fontWeight: FontWeight.w700),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _empty() {
    return Container(
      padding: const EdgeInsets.all(Sp.huge),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(
        children: [
          Icon(LucideIcons.receiptText300, size: 36, color: AppColors.textLow),
          const SizedBox(height: 10),
          Text(
            tl('لا توجد ديون مفتوحة'),
            style:
                AppType.muted(color: AppColors.textHi).copyWith(fontSize: 13),
          ),
          const SizedBox(height: 4),
          Text(
            tl('اضغط "دين جديد" لإضافة دين'),
            style: AppType.muted().copyWith(fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _DebtTile extends StatelessWidget {
  const _DebtTile({
    required this.debt,
    required this.onTap,
    required this.onDelete,
  });
  final ManagerDebt debt;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final closed = debt.isClosed;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(R.lg),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: Look.decor(BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(
              color: closed ? AppColors.brandSoftBorder : AppColors.border,
            ),
          )),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: (closed ? AppColors.brand : AppColors.brandAccent)
                          .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(R.md),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      closed ? LucideIcons.circleCheck300 : LucideIcons.receipt300,
                      size: 16,
                      color: closed ? AppColors.brand : AppColors.brandAccent,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$kCurrencyCode ${formatIQD(debt.amount)}',
                          style: AppType.title(color: AppColors.textHi)
                              .copyWith(fontSize: 14),
                        ),
                        Text(
                          _fmtIsoDate(debt.debtDate),
                          style: AppType.muted().copyWith(fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  if (closed)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.brandSoftBg,
                        borderRadius: BorderRadius.circular(R.sm),
                        border: Border.all(color: AppColors.brandSoftBorder),
                      ),
                      child: Text(
                        tl('مسدَّد'),
                        style: AppType.microBold(color: AppColors.brand),
                      ),
                    )
                  else
                    Text(
                      tl('تبقى {0}', [formatIQD(debt.remainingAmount)]),
                      style: AppType.label(color: AppColors.error).copyWith(
                          fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  const SizedBox(width: 6),
                  InkResponse(
                    onTap: onDelete,
                    radius: 18,
                    child: Container(
                      width: 30,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.dangerSoftBg,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(LucideIcons.trash2300,
                          size: 13, color: AppColors.error),
                    ),
                  ),
                ],
              ),
              if ((debt.note ?? '').trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  debt.note!.trim(),
                  style: AppType.muted(color: AppColors.textMid)
                      .copyWith(fontSize: 11, height: 1.4),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "yyyy-MM-dd" — used in the debt list to render `debt_date` next
/// to each row. ManagerDebt now exposes a DateTime (non-null), so we
/// no longer parse strings here.
String _fmtIsoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
