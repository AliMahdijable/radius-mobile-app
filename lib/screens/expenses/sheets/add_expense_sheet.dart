import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/company_route.dart';
import '../../../api/expenses_api.dart';
import '../../../services/merged_mode.dart';
import '../../../services/permissions_service.dart';
import '../widgets/expense_source_fields.dart';
import '../../../core/util/ar_date.dart';
import '../../../core/util/format.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../core/util/amount_input.dart';
import '../../../core/widgets/app_sheet.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Add admin expense sheet — wired from FAB → 'إضافة سريعة' →
/// 'إضافة صرفية'. Three fields:
///   • المبلغ        — required, accumulating chips
///   • التاريخ      — defaults to today, optional override
///   • ملاحظة       — optional free text
/// Submit → POST /api/admin/expenses.
///
/// [companyKey] («كل الشركات»، ٩ نوفمبر — مراجعة 179): شركة الصرفيّة **كما كانت لحظة فتح الشيت** — مفتاحها، أو null للمفتوحة
/// (الإضافة السريعة بعد «في أيّ شركة؟»، أو قسم الصرفيات يعرض المفتوحة). التسجيل لها صراحةً ([ExpensesApi.create]) مهما تبدّل
/// تحته وهو مفتوح: الشريط، أو إخفاء جزء القسم (الحاسبة)، أو صفحةٌ فوقه من إشعار — كان يُحسم لحظة «تسجيل» فيذهب لغيرها.
/// [companyName] اسمها تحت العنوان (شركةٌ غير المفتوحة).
///
/// «من أيّ شركة؟» و«من أين دُفع المبلغ؟» (١٩ ديسمبر — المالك: «ميخير المدير او الموظف … منين انسحب المصروف»): في «كل الشركات»
/// يختار الشركة هنا (المبدوءة = [companyKey])، والمصدر حين يقبله خادمها ([sourceOptions] من قائمة القسم، وإلّا يُسأل خادمها).
Future<bool?> showAddExpenseSheet(BuildContext context, {required String? companyKey, String? companyName, ExpenseSourceOptions? sourceOptions}) {
  return showAppSheet<bool>(
    barrierColor: AppColors.scrim,
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _AddExpenseSheet(companyKey: companyKey, companyName: companyName, sourceOptions: sourceOptions),
  );
}

class _AddExpenseSheet extends StatefulWidget {
  const _AddExpenseSheet({required this.companyKey, this.companyName, this.sourceOptions});
  final String? companyKey;
  final String? companyName;
  final ExpenseSourceOptions? sourceOptions;

  @override
  State<_AddExpenseSheet> createState() => _AddExpenseSheetState();
}

class _AddExpenseSheetState extends State<_AddExpenseSheet> {
  final _amountCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  int _amount = 0;
  DateTime _date = DateTime.now();
  bool _submitting = false;
  bool _suppressFormat = false;

  // «من أيّ شركة؟» (كل الشركات): المختارة (null = المفتوحة) والخيارات
  late String? _picked = widget.companyKey;
  List<ExpenseCompanyOption> _companies = const [];
  // «من أين دُفع المبلغ؟»: ما يقبله خادم الشركة المختارة (null: لا حقل — خادمٌ أقدم يسجّل الصندوق) والاختيار
  final Map<String, ExpenseSourceOptions?> _optionsBy = {};
  String _source = ExpenseSource.box;
  int? _employeeId;

  ExpenseSourceOptions? get _options => _optionsBy[_picked ?? ''];
  bool get _isEmployee => PermissionsService.isEmployee || MergedMode.employeeSession;

  @override
  void initState() {
    super.initState();
    _amountCtrl.addListener(_onAmountChanged);
    if (widget.sourceOptions != null) _optionsBy[widget.companyKey ?? ''] = widget.sourceOptions;
    _initCompanies();
  }

  Future<void> _initCompanies() async {
    final open = await MergedMode.openKey();
    if (!mounted) return;
    final list = expenseCompanyOptions(open);
    setState(() {
      _companies = list;
      // مفتاح المفتوحة ⇒ null (تُرسل كما كانت)
      if (_picked != null && _picked == open) _picked = null;
    });
    if (!_optionsBy.containsKey(_picked ?? '')) await _loadOptions(_picked);
  }

  /// ما يقبله خادم الشركة (source_options) من قائمة صرفيّات اليوم بصفٍّ واحد — قراءةٌ موجَّهة لشركتها.
  Future<void> _loadOptions(String? key) async {
    final k = key ?? '';
    if (_optionsBy.containsKey(k)) return;
    _optionsBy[k] = null;
    String two(int n) => n.toString().padLeft(2, '0');
    final now = DateTime.now();
    final day = '${now.year}-${two(now.month)}-${two(now.day)}';
    final r = await CompanyRoute.run(key, () => ExpensesApi.list(from: day, to: day, limit: 1));
    if (!mounted) return;
    setState(() => _optionsBy[k] = r.sources);
  }

  void _pickCompany(String? key) {
    if (key == _picked) return;
    setState(() {
      _picked = key;
      _employeeId = null; // موظّفو شركةٍ أخرى
    });
    _loadOptions(key);
  }

  String? _companyNameOf(String? key) {
    if (key == null) return null;
    for (final c in _companies) {
      if (c.key == key) return c.name;
    }
    return key == widget.companyKey ? widget.companyName : null;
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

  Future<void> _submit() async {
    if (_submitting) return;
    if (_amount <= 0) {
      showSheetSnack(context, tl('أدخل المبلغ'), isError: true);
      return;
    }
    final withSource = _options != null;
    if (withSource && _source == ExpenseSource.hand && !_isEmployee && _employeeId == null) {
      showSheetSnack(context, tl('اختر الموظف الذي دفعها من النقد الذي بيده'), isError: true);
      return;
    }
    setState(() => _submitting = true);
    String two(int n) => n.toString().padLeft(2, '0');
    final dateStr = '${_date.year}-${two(_date.month)}-${two(_date.day)}';
    final key = _picked;
    final result = await ExpensesApi.create(
      amount: _amount,
      note: _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim(),
      expenseDate: dateStr,
      companyKey: _picked,
      paidFrom: withSource ? _source : null,
      paidFromEmployeeId: withSource && _source == ExpenseSource.hand ? _employeeId : null,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    final elsewhere = key != widget.companyKey ? _companyNameOf(key) ?? (key == null ? tl('الشركة المفتوحة') : null) : null;
    showSheetSnack(context,
        result.ok
            ? (elsewhere != null ? tl('تم تسجيل المصروف في «{0}»', [elsewhere]) : tl('تم تسجيل المصروف'))
            : (result.message ?? tl('تعذّر التسجيل')),
        isError: (result.ok) ? false : true);
    if (result.ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final accent = AppColors.brandAccent;
    // «24 تشرين الأوّل» لا «2026/10/24» (المالك ٢٤ أكتوبر).
    final dateLabel = iqDateOf(_date);
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.receipt300,
        title: tl('مصروف جديد'),
        subtitle: _companyLine(_picked == widget.companyKey ? widget.companyName : _companyNameOf(_picked)),
        onClose: _submitting ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _submitting
            ? tl('جارٍ التسجيل...')
            : (_amount > 0
                ? tl('تسجيل {0} {1}', [kCurrencyCode, formatIQD(_amount)])
                : tl('تسجيل المصروف')),
        icon: LucideIcons.receipt300,
        enabled: !_submitting && _amount > 0,
        busy: _submitting,
        onPressed: _submit,
      ),
      scrollable: false,
      bodyPadding: EdgeInsets.zero,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.lg, Sp.xl, Sp.xxl),
        children: [
          if (_companies.isNotEmpty) ...[
            ExpenseCompanyField(options: _companies, selected: _picked, onChanged: _pickCompany, enabled: !_submitting),
            const SizedBox(height: Sp.md),
          ],
          _Lbl(tl('المبلغ *')),
          _AmountField(
            controller: _amountCtrl,
            accent: accent,
            onClear: () {
              _suppressFormat = true;
              _amountCtrl.clear();
              _suppressFormat = false;
              setState(() => _amount = 0);
            },
            chips: const [5000, 10000, 25000, 50000, 100000],
            onChipTap: _addToAmount,
          ),
          if (_options != null && (_options!.any || _source != ExpenseSource.box)) ...[
            const SizedBox(height: Sp.md),
            ExpenseSourceField(
              key: ValueKey('exp-source-${_picked ?? 'open'}'),
              employeesOf: _picked,
              options: _options!,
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
          _Lbl(tl('التاريخ')),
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
                        firstDate: DateTime(_date.year - 1, 1, 1),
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
                  border: Border.all(color: AppColors.borderSoft),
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
          _Lbl(tl('ملاحظة (اختياري)')),
          TextField(
            controller: _noteCtrl,
            maxLines: 2,
            style: AppType.input(color: AppColors.textHi),
            decoration: InputDecoration(
              hintText: tl('وصف المصروف…'),
              hintStyle: AppType.input(color: AppColors.textLow),
              prefixIcon: Padding(
                padding: const EdgeInsets.only(left: 8, right: 4, bottom: 16),
                child: Icon(LucideIcons.fileText300,
                    size: 16, color: AppColors.textMid),
              ),
              prefixIconConstraints:
                  const BoxConstraints(minWidth: 28, minHeight: 28),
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
            ),
          ),
        ],
      ),
    );
  }
}

class _Lbl extends StatelessWidget {
  const _Lbl(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Padding(
      padding: const EdgeInsets.only(bottom: 4, right: 2),
      child: Text(
        label,
        style: AppType.muted(color: AppColors.textMid).copyWith(
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _AmountField extends StatelessWidget {
  const _AmountField({
    required this.controller,
    required this.accent,
    required this.onClear,
    required this.chips,
    required this.onChipTap,
  });
  final TextEditingController controller;
  final Color accent;
  final VoidCallback onClear;
  final List<int> chips;
  final ValueChanged<int> onChipTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: accent.withValues(alpha: 0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AmountShorthandBox(
              controller: controller,
              child: TextField(
                controller: controller,
                keyboardType: TextInputType.number,
                style: AppType.input(color: AppColors.textHi),
                decoration: InputDecoration(
                  hintText: tl('مثلاً 25,000'),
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
                  suffixText: kCurrencyCode,
                  suffixIcon: controller.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(LucideIcons.x300, size: 16),
                          onPressed: onClear,
                          visualDensity: VisualDensity.compact,
                        )
                      : null,
                ),
              )),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final amount in chips)
                InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onChipTap(amount);
                  },
                  borderRadius: BorderRadius.circular(R.pill),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(R.pill),
                      border: Border.all(
                        color: accent.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Text(
                      formatIQD(amount),
                      style: AppType.muted(color: accent).copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// سطر الشركة تحت عنوان شيت الصرفيّة («كل الشركات»): شركةٌ غير المفتوحة ⇒ اسمها — لا يُسجَّل مالٌ في شركةٍ لا تُرى.
String _companyLine(String? name) => (name == null || name.trim().isEmpty) ? '' : tl('في «{0}»', [name.trim()]);
