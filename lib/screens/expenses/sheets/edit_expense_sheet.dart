import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/expenses_api.dart';
import '../../../services/merged_mode.dart';
import '../../../services/permissions_service.dart';
import '../widgets/expense_source_fields.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../core/util/ar_date.dart';
import '../../../core/util/amount_input.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/util/format.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// تعديل صرفية قائمة. الـsheet مطابق visually للـadd لكن:
///  • Title 'تعديل صرفية'
///  • الحقول pre-filled من ExpenseRow
///  • Submit يستدعي PUT /api/admin/expenses/:id
///
/// يرجع true عند الحفظ الناجح فالـcaller يعيد تحميل القائمة.
///
/// [companyKey] («كل الشركات»، ٩ نوفمبر — مراجعة 179): شركة الصرفيّة كما كانت لحظة فتح الشيت (null = المفتوحة) — الحفظ لها
/// صراحةً ([ExpensesApi.update]) مهما تبدّل تحته. [companyName] اسمها تحت العنوان.
/// [sourceOptions] («من أين دُفع المبلغ؟»، ١٩ ديسمبر): ما يقبله خادمها — null: لا حقل، والتعديل يُبقي مصدرها.
Future<bool?> showEditExpenseSheet(BuildContext context, ExpenseRow row,
    {required String? companyKey, String? companyName, ExpenseSourceOptions? sourceOptions}) {
  return showAppSheet<bool>(
    barrierColor: AppColors.scrim,
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _EditExpenseSheet(row: row, companyKey: companyKey, companyName: companyName, sourceOptions: sourceOptions),
  );
}

class _EditExpenseSheet extends StatefulWidget {
  const _EditExpenseSheet({required this.row, required this.companyKey, this.companyName, this.sourceOptions});
  final ExpenseRow row;
  final String? companyKey;
  final String? companyName;
  final ExpenseSourceOptions? sourceOptions;

  @override
  State<_EditExpenseSheet> createState() => _EditExpenseSheetState();
}

class _EditExpenseSheetState extends State<_EditExpenseSheet> {
  late final TextEditingController _amountCtrl;
  late final TextEditingController _noteCtrl;
  late int _amount;
  late DateTime _date;
  bool _submitting = false;
  bool _suppressFormat = false;
  // «من أين دُفع المبلغ؟»: مصدرها الآن، وما يُختار (يُرسل حين يقبله خادمها وحده — وإلّا يبقى كما هو)
  late String _source = widget.row.paidFrom;
  late int? _employeeId = widget.row.paidFromEmployeeId;

  /// الموظّف يختار «من النقد الذي بيدي» بلا قائمة (الخادم يجعله هو).
  bool get _selfHand => _source == ExpenseSource.hand && (PermissionsService.isEmployee || MergedMode.employeeSession);

  @override
  void initState() {
    super.initState();
    _amount = widget.row.amount.toInt();
    _amountCtrl = TextEditingController(
        text: _amount > 0 ? _formatThousands(_amount) : '');
    _noteCtrl = TextEditingController(text: widget.row.note ?? '');
    _date = _parseDate(widget.row.expenseDate) ?? DateTime.now();
    _amountCtrl.addListener(_onAmountChanged);
  }

  static DateTime? _parseDate(String s) {
    if (s.length < 10) return null;
    return DateTime.tryParse(s.substring(0, 10));
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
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

  Future<void> _submit() async {
    if (_submitting) return;
    if (_amount <= 0) {
      showSheetSnack(context, tl('أدخل المبلغ'), isError: true);
      return;
    }
    final withSource = widget.sourceOptions != null;
    if (withSource && _source == ExpenseSource.hand && _employeeId == null && !_selfHand) {
      showSheetSnack(context, tl('اختر الموظف الذي دفعها من النقد الذي بيده'), isError: true);
      return;
    }
    setState(() => _submitting = true);
    String two(int n) => n.toString().padLeft(2, '0');
    final dateStr = '${_date.year}-${two(_date.month)}-${two(_date.day)}';
    final result = await ExpensesApi.update(
      id: widget.row.id,
      amount: _amount,
      note: _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim(),
      expenseDate: dateStr,
      companyKey: widget.companyKey,
      paidFrom: withSource ? _source : null,
      paidFromEmployeeId: withSource && _source == ExpenseSource.hand && !_selfHand ? _employeeId : null,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    showSheetSnack(
        context, result.ok ? tl('تم التعديل') : (result.message ?? tl('تعذّر التعديل')),
        isError: (result.ok) ? false : true);
    if (result.ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    // «24 تشرين الأوّل» لا «2026/10/24» (المالك ٢٤ أكتوبر).
    final dateLabel = iqDateOf(_date);
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.pencil300,
        title: tl('تعديل المصروف'),
        subtitle: (widget.companyName ?? '').trim().isEmpty ? '' : tl('في «{0}»', [widget.companyName!.trim()]),
        onClose: _submitting ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _submitting ? tl('جارٍ التعديل...') : tl('حفظ التعديل'),
        icon: LucideIcons.save300,
        enabled: !_submitting && _amount > 0,
        busy: _submitting,
        onPressed: _submit,
      ),
      scrollable: false,
      bodyPadding: EdgeInsets.zero,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.lg, Sp.xl, Sp.xxl),
        children: [
          _label(tl('المبلغ *')),
          AmountShorthandBox(
              controller: _amountCtrl,
              child: TextField(
                controller: _amountCtrl,
                keyboardType: TextInputType.number,
                style: AppType.input(color: AppColors.textHi),
                decoration: InputDecoration(
                  hintText: tl('مثلاً 25,000'),
                  hintStyle: AppType.input(color: AppColors.textLow),
                  filled: true,
                  fillColor: AppColors.surface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(R.sm),
                    borderSide: BorderSide(color: AppColors.border),
                  ),
                  isDense: true,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  suffixText: kCurrencyCode,
                ),
              )),
          if (widget.sourceOptions != null && (widget.sourceOptions!.any || widget.row.paidFrom != ExpenseSource.box)) ...[
            const SizedBox(height: Sp.md),
            ExpenseSourceField(
              employeesOf: widget.companyKey,
              options: widget.sourceOptions!,
              source: _source,
              employeeId: _employeeId,
              enabled: !_submitting,
              onChanged: (s, e) => setState(() {
                _source = s;
                _employeeId = e;
              }),
            ),
          ],
          const SizedBox(height: Sp.md),
          _label(tl('التاريخ')),
          Look.shadowed(radius: R.sm, child: Material(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(Look.radius(R.sm)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _submitting
                  ? null
                  : () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _date,
                        firstDate: DateTime(_date.year - 2, 1, 1),
                        lastDate: DateTime.now(),
                        helpText: tl('اختر تاريخ المصروف'),
                        cancelText: tl('إلغاء'),
                        confirmText: tl('تأكيد'),
                      );
                      if (picked != null) {
                        setState(() => _date = picked);
                      }
                    },
              borderRadius: BorderRadius.circular(Look.radius(R.sm)),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(Look.radius(R.sm)),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    Icon(LucideIcons.calendar300,
                        size: 16, color: AppColors.textMid),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        dateLabel,
                        style: AppType.input(color: AppColors.textHi),
                      ),
                    ),
                    Icon(LucideIcons.chevronDown300,
                        size: 14, color: AppColors.textLow),
                  ],
                ),
              ),
            ),
          )),
          const SizedBox(height: Sp.md),
          _label(tl('ملاحظة (اختياري)')),
          TextField(
            controller: _noteCtrl,
            maxLines: 2,
            style: AppType.input(color: AppColors.textHi),
            decoration: InputDecoration(
              hintText: tl('وصف المصروف…'),
              hintStyle: AppType.input(color: AppColors.textLow),
              filled: true,
              fillColor: AppColors.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(R.sm),
                borderSide: BorderSide(color: AppColors.border),
              ),
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            ),
          ),
        ],
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 4, right: 2),
        child: Text(
          text,
          style: AppType.muted(color: AppColors.textMid).copyWith(
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
}
