import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/manager_movements_api.dart';
import '../../services/merged_manager_debts.dart' show kManagerMovementsLimit;
import '../../api/managers_api.dart';
import '../../core/util/format.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../reports/widgets/report_export.dart';
import '../../core/util/amount_input.dart';
import '../desktop/desk_widgets.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Unified manager movements timeline — مطابق v1
/// mobile-app/lib/screens/managers/manager_movements_screen.dart.
///
/// The backend stitches three row types into one descending feed:
/// `balance` (deposits, withdraws, points, sas pay-debt), `debt_created`
/// (parent recorded a new custom debt), `debt_payment` (any payment
/// against a custom debt). Each row is editable / deletable depending
/// on its type.
class ManagerMovementsScreen extends StatefulWidget {
  const ManagerMovementsScreen({super.key, required this.manager});
  final Manager manager;

  @override
  State<ManagerMovementsScreen> createState() => _ManagerMovementsScreenState();
}

class _ManagerMovementsScreenState extends State<ManagerMovementsScreen> {
  bool _loading = true;
  List<ManagerMovement> _rows = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    // أقصى ما يعطيه الخادم (٢٢ نوفمبر: كان 200 فيغيب الأقدم عن التصدير بصمت) — بلوغه يُسمّى في رأس الملفّ
    final list = await ManagerMovementsApi.list(targetAdminId: widget.manager.id, limit: kManagerMovementsLimit);
    if (!mounted) return;
    setState(() {
      _rows = list;
      _loading = false;
    });
  }

  Future<void> _editBalance(ManagerMovement m) async {
    final noteCtrl = TextEditingController(text: m.note ?? '');
    final amountCtrl = TextEditingController(
      text: m.amount > 0 ? m.amount.toInt().toString() : '',
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(tl('تعديل {0}', [m.arabicLabel]),
            style:
                AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        // 🐛 بلاغ 2026-08-31: لوحة الأرقام بلا زرّ «تمّ» في النظامين،
        // فالنقر في الفراغ هو المخرج الوحيد. والمحتوى يُمرَّر كذلك:
        // الحوار يعلو فوق اللوحة (فلاتر يتكفّل بذلك) لكنّه قد يفيض على
        // الشاشات القصيرة، فيُقصّ الحقل الثاني أو زرّا الإجراء.
        content: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => FocusScope.of(context).unfocus(),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AmountShorthandBox(
                    controller: amountCtrl,
                    child: TextField(
                      controller: amountCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: tl('المبلغ'),
                        helperText:
                            tl('تعديل المبلغ يحدّث السجل فقط — لا يُعكَس على الساس'),
                        helperMaxLines: 2,
                      ),
                    )),
                const SizedBox(height: Sp.sm),
                TextField(
                  controller: noteCtrl,
                  decoration: InputDecoration(labelText: tl('الملاحظة')),
                  minLines: 1,
                  maxLines: 3,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(tl('إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(tl('حفظ')),
          ),
        ],
      ),
    );
    if (saved != true || !mounted) return;
    final newAmt =
        num.tryParse(amountCtrl.text.replaceAll(',', '').trim()) ?? m.amount;
    final r = await ManagerMovementsApi.update(
      id: m.id,
      note: noteCtrl.text.trim(),
      amount: newAmt == m.amount ? null : newAmt,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(r.ok ? tl('تم التعديل') : (r.message ?? tl('تعذّر التعديل'))),
        backgroundColor: r.ok ? AppColors.brand : AppColors.error,
      ),
    );
    if (r.ok) _load();
  }

  Future<void> _confirmDelete(ManagerMovement m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(tl('حذف من السجل')),
        content: Text(
          tl('حذف {0} بقيمة {1} {2}؟\n\n'
          'هذا يحذف القيد من سجل التطبيق فقط — لا يُعيد المبلغ على SAS4. '
          'استعمل عملية معاكسة (إيداع/سحب) لتصحيح الرصيد الفعلي.', [m.arabicLabel, kCurrencyCode, formatIQD(m.amount)]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(tl('إلغاء')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.errorFill),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(tl('حذف')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final r = await ManagerMovementsApi.delete(m.id);
    if (!mounted) return;
    if (r.ok) _load();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(r.ok ? tl('تم الحذف') : (r.message ?? tl('تعذّر الحذف'))),
        backgroundColor: r.ok ? AppColors.brand : AppColors.error,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.bg,
          foregroundColor: AppColors.textHi,
          elevation: 0,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.transparent,
          iconTheme: IconThemeData(color: AppColors.textHi),
          title: Text(
            tl('حركات {0}', [widget.manager.username]),
            style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16),
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: ReportExportBar(
                title: tl('حركات {0}', [widget.manager.username]),
                subtitle: tl('إجمالي {0} حركة', [_rows.length]),
                fileNameBase: 'manager_movements_${widget.manager.username}',
                details: [
                  tl('المدير: {0}', [widget.manager.username]),
                  if (_rows.length >= kManagerMovementsLimit) tl('ناقص: آخر {0} حركة فقط (حدّ الخادم) — الأقدم ليست في الملفّ', [kManagerMovementsLimit]),
                ],
                columns: [
                  tl('التاريخ'),
                  tl('النوع'),
                  tl('المبلغ'),
                  tl('الاتجاه'),
                  tl('المصدر'),
                  tl('الملاحظة'),
                ],
                // بالتسلسل (١٠ ديسمبر): الخادم يرسلها الأحدث أوّلاً ⇒ الملفّ من الأقدم
                rows: _rows.reversed
                    .map((m) => [
                          _fmtTime(m.eventAt),
                          m.arabicLabel,
                          formatIQD(m.amount),
                          m.signLabel.trim().isEmpty ? '' : m.signLabel.trim(),
                          m.source == MovementSource.sas4
                              ? tl('الساس')
                              : (m.source != null ? tl('يدوي') : ''),
                          (m.note ?? '').trim(),
                        ])
                    .toList(),
                columnWeights: const [1.4, 1.3, 1.0, 0.6, 0.7, 2.0],
              ),
            ),
          ],
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const LookLoading(child: Center(child: CircularProgressIndicator()))
            : _rows.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(Sp.huge),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(LucideIcons.activity300,
                              size: 36, color: AppColors.textLow),
                          const SizedBox(height: 10),
                          Text(
                            tl('لا توجد حركات بعد'),
                            style: AppType.label(color: AppColors.textMid),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(Sp.lg),
                    itemCount: _rows.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, i) => _MovementCard(
                      movement: _rows[i],
                      onEdit: _rows[i].rowType == 'balance'
                          ? () => _editBalance(_rows[i])
                          : null,
                      onDelete: () => _confirmDelete(_rows[i]),
                    ),
                  ),
      ),
    );
  }
}

class _MovementCard extends StatelessWidget {
  const _MovementCard({
    required this.movement,
    required this.onDelete,
    this.onEdit,
  });
  final ManagerMovement movement;
  final VoidCallback onDelete;
  final VoidCallback? onEdit;

  ({IconData icon, Color color}) get _style {
    if (movement.rowType == 'debt_created') {
      return (icon: LucideIcons.receipt300, color: AppColors.brandAccent);
    }
    if (movement.rowType == 'debt_payment') {
      return (icon: LucideIcons.banknote300, color: AppColors.brandAccent);
    }
    switch (movement.subKind) {
      case 'deposit_cash':
        return (icon: LucideIcons.plus300, color: AppColors.success);
      case 'deposit_loan':
        return (icon: LucideIcons.plus300, color: AppColors.warning);
      case 'withdraw':
        return (icon: LucideIcons.circleMinus300, color: AppColors.error);
      case 'points':
        return (icon: LucideIcons.star300, color: AppColors.brandAccent);
      case 'sas_pay_debt':
        return (icon: LucideIcons.banknote300, color: AppColors.warning);
      default:
        return (icon: LucideIcons.activity300, color: AppColors.textMid);
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final style = _style;
    return Container(
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border),
      )),
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: style.color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(R.sm),
            ),
            alignment: Alignment.center,
            child: Icon(style.icon, color: style.color, size: 18),
          ),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        movement.arabicLabel,
                        style: AppType.label(color: AppColors.textHi)
                            .copyWith(fontWeight: FontWeight.w700),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      '${movement.signLabel}${formatIQD(movement.amount)}',
                      style: AppType.rowLabelBold(color: style.color),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  _fmtTime(movement.eventAt),
                  style: AppType.muted(color: AppColors.textLow)
                      .copyWith(fontSize: 11),
                ),
                if ((movement.note ?? '').trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    movement.note!.trim(),
                    style: AppType.muted(color: AppColors.textMid)
                        .copyWith(fontSize: 12.5),
                  ),
                ],
                if (movement.source != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceInput,
                        borderRadius: BorderRadius.circular(R.sm),
                      ),
                      child: Text(
                        movement.source == MovementSource.sas4
                            ? tl('الساس')
                            : tl('يدوي'),
                        style: AppType.muted(color: AppColors.textMid)
                            .copyWith(fontSize: 10.5),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            icon: Icon(LucideIcons.ellipsisVertical300,
                size: 16, color: AppColors.textMid),
            onSelected: (v) {
              if (v == 'edit' && onEdit != null) onEdit!();
              if (v == 'delete') onDelete();
            },
            itemBuilder: (_) => [
              if (onEdit != null)
                PopupMenuItem(
                  value: 'edit',
                  child: Row(children: [
                    Icon(LucideIcons.pencil300, size: 14),
                    SizedBox(width: 6),
                    Text(tl('تعديل')),
                  ]),
                ),
              PopupMenuItem(
                value: 'delete',
                child: Row(children: [
                  Icon(LucideIcons.trash2300, size: 14),
                  SizedBox(width: 6),
                  Text(tl('حذف من السجل')),
                ]),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Baghdad-time DateTime → "yyyy-MM-dd HH:mm". The API already added
/// +3h so the value lands on the correct civil time; we just need to
/// strip the timezone marker and format.
String _fmtTime(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}
