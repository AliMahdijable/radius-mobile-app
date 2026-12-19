import 'package:flutter/material.dart';

import '../../../api/company_route.dart';
import '../../../api/employees_api.dart';
import '../../../api/expenses_api.dart';
import '../../../core/i18n/tl.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../services/merged_mode.dart';
import '../../../services/permissions_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';

/// «من أيّ شركة؟» و«من أين دُفع المبلغ؟» في شيت الصرفيّة (١٩ ديسمبر ٢٠٢٦ — المالك: «للصروف العادي ميخير المدير او الموظف بوضع
/// الشركه او الشركتين منين انسحب المصروف مثل المصاريف الثابتة»، ثمّ اختار «الاثنين معاً»).
///
/// المصدر ([ExpenseSource]): من الصندوق (كما كانت كلّ الصرفيّات) · من النقد الذي بيد موظّف (يَنقص ما يسلّمه في تسويته) · من مالي
/// الخاص (للمدير وحده: خارج الصندوق والمصاريف والصافي — سطرٌ للعلم). الخادم يحكم في كلٍّ (المفتاح، والموظّف من الصفحة).

/// شركةٌ يُسجَّل فيها مصروف من «كل الشركات»: [key] = null للمفتوحة (تُرسل كما كانت)، وإلّا مفتاحها.
class ExpenseCompanyOption {
  const ExpenseCompanyOption({required this.key, required this.name, required this.colorIndex});
  final String? key;
  final String name;
  final int colorIndex;
}

/// شركات «كل الشركات» التي تُكتب فيها صرفيّة الآن (صالحةٌ، ومفتوحةٌ للكتابة، وصلاحيّة الإضافة فيها) — شركتان فأكثر وإلّا [].
/// [openKey]: مفتاح المفتوحة بينها (MergedMode.openKey) — تُعاد بمفتاحٍ null.
List<ExpenseCompanyOption> expenseCompanyOptions(String? openKey) {
  if (!MergedMode.active.value) return const [];
  final out = <ExpenseCompanyOption>[];
  for (final c in MergedMode.usable) {
    if (MergedMode.writeLockFor(c.key) != null) continue;
    if (MergedMode.pagePerm(c.key, 'reports.expenses_add') == false) continue;
    out.add(ExpenseCompanyOption(key: c.key == openKey ? null : c.key, name: c.name, colorIndex: c.colorIndex));
  }
  return out.length >= 2 ? out : const [];
}

/// اختيار الشركة — صفوفٌ بنقطة لونها واسمها كاملاً (لا قصّ: سطران).
class ExpenseCompanyField extends StatelessWidget {
  const ExpenseCompanyField({super.key, required this.options, required this.selected, required this.onChanged, this.enabled = true});
  final List<ExpenseCompanyOption> options;
  final String? selected;
  final ValueChanged<String?> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return SheetSection(
      label: tl('في أيّ شركة؟'),
      child: Column(
        key: const ValueKey('exp-company'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final o in options)
            _OptionRow(
              key: ValueKey('exp-company-${o.key ?? 'open'}'),
              on: o.key == selected,
              enabled: enabled,
              leading: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: AppColors.company(o.colorIndex), shape: BoxShape.circle),
              ),
              label: o.name,
              onTap: () => onChanged(o.key),
            ),
        ],
      ),
    );
  }
}

/// اختيار المصدر + موظّف النقد (للمدير). [employeesOf] شركة الصرفيّة (null = المفتوحة) — منها تُقرأ قائمة الموظفين وحدها (قراءة).
/// [options] ما يقبله الخادم لهذه الشركة (source_options) — null: لا يُعرض الحقل أصلاً (خادمٌ أقدم يسجّل الصندوق).
class ExpenseSourceField extends StatefulWidget {
  const ExpenseSourceField({
    super.key,
    required this.employeesOf,
    required this.options,
    required this.source,
    required this.employeeId,
    required this.onChanged,
    this.enabled = true,
  });
  final String? employeesOf;
  final ExpenseSourceOptions options;
  final String source;
  final int? employeeId;
  final void Function(String source, int? employeeId) onChanged;
  final bool enabled;

  @override
  State<ExpenseSourceField> createState() => _ExpenseSourceFieldState();
}

class _ExpenseSourceFieldState extends State<ExpenseSourceField> {
  /// موظّفو كلّ شركة (مرّةً لكلّ شيت) — null: لم تُقرأ بعد.
  final Map<String, List<Employee>?> _employees = {};
  final Map<String, String?> _errors = {};

  bool get _isEmployee => PermissionsService.isEmployee || MergedMode.employeeSession;
  String get _cacheKey => widget.employeesOf ?? '';

  @override
  void initState() {
    super.initState();
    if (widget.source == ExpenseSource.hand) _loadEmployees();
  }

  @override
  void didUpdateWidget(covariant ExpenseSourceField old) {
    super.didUpdateWidget(old);
    if (widget.source == ExpenseSource.hand && (old.employeesOf != widget.employeesOf || old.source != widget.source)) _loadEmployees();
  }

  Future<void> _loadEmployees() async {
    if (_isEmployee) return; // الموظّف يسجّلها من النقد الذي بيده هو
    final k = _cacheKey;
    if (_employees.containsKey(k) && _employees[k] != null) return;
    _employees[k] = null;
    final r = await CompanyRoute.run(widget.employeesOf, () => EmployeesApi.list());
    if (!mounted) return;
    setState(() {
      _employees[k] = r.rows.where((e) => e.isActive && !e.deleted).toList();
      _errors[k] = r.error;
    });
    // موظّفٌ واحد ⇒ يُختار وحده
    final rows = _employees[k] ?? const [];
    if (widget.source == ExpenseSource.hand && widget.employeeId == null && rows.length == 1) {
      widget.onChanged(ExpenseSource.hand, rows.first.id);
    }
  }

  String _hint(String source) {
    switch (source) {
      case ExpenseSource.hand:
        return _isEmployee
            ? tl('تُطرح من الصندوق، وتنقص ممّا تسلّمه أنت في تسويتك.')
            : tl('تُطرح من الصندوق، وتنقص ممّا يسلّمه الموظف في تسويته.');
      case ExpenseSource.own:
        return tl('لا تدخل الصندوق ولا المصاريف ولا الصافي — تظهر بسطرٍ للعلم.');
      default:
        return tl('تُطرح من الصندوق والمصاريف كالمعتاد.');
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final o = widget.options;
    final rows = _employees[_cacheKey];
    final err = _errors[_cacheKey];
    return SheetSection(
      label: tl('من أين دُفع المبلغ؟'),
      child: Column(
        key: const ValueKey('exp-source'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _OptionRow(
            key: const ValueKey('exp-src-box'),
            on: widget.source == ExpenseSource.box,
            enabled: widget.enabled,
            label: tl('من الصندوق'),
            onTap: () => widget.onChanged(ExpenseSource.box, null),
          ),
          if (o.hand)
            _OptionRow(
              key: const ValueKey('exp-src-hand'),
              on: widget.source == ExpenseSource.hand,
              enabled: widget.enabled,
              label: _isEmployee ? tl('من النقد الذي بيدي') : tl('من النقد الذي بيد موظف'),
              onTap: () {
                widget.onChanged(ExpenseSource.hand, _isEmployee ? null : widget.employeeId);
                _loadEmployees();
              },
            ),
          if (o.own && !_isEmployee)
            _OptionRow(
              key: const ValueKey('exp-src-own'),
              on: widget.source == ExpenseSource.own,
              enabled: widget.enabled,
              label: tl('من مالي الخاص'),
              onTap: () => widget.onChanged(ExpenseSource.own, null),
            ),
          if (widget.source == ExpenseSource.hand && !_isEmployee) ...[
            const SizedBox(height: Sp.x6),
            if (rows == null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Sp.sm),
                child: Text(tl('جارٍ جلب الموظفين…'), style: AppType.muted(color: AppColors.textMid)),
              )
            else if (rows.isEmpty)
              Text(err ?? tl('لا موظفين في هذه الصفحة — اختر «من الصندوق»'),
                  key: const ValueKey('exp-src-no-employees'),
                  style: AppType.muted(color: AppColors.warning).copyWith(height: 1.5))
            else
              Look.shadowed(
                radius: R.sm,
                child: Material(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(Look.radius(R.sm)),
                  child: DropdownButtonFormField<int>(
                    key: const ValueKey('exp-src-employee'),
                    initialValue: rows.any((e) => e.id == widget.employeeId) ? widget.employeeId : null,
                    isExpanded: true,
                    hint: Text(tl('اختر الموظف'), style: AppType.input(color: AppColors.textLow)),
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(R.sm),
                        borderSide: BorderSide(color: AppColors.borderSoft),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(R.sm),
                        borderSide: BorderSide(color: AppColors.borderSoft),
                      ),
                    ),
                    items: [
                      for (final e in rows)
                        DropdownMenuItem<int>(
                          value: e.id,
                          child: Text((e.fullName ?? '').trim().isNotEmpty ? e.fullName!.trim() : e.username,
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.input(color: AppColors.textHi)),
                        ),
                    ],
                    onChanged: widget.enabled ? (id) => widget.onChanged(ExpenseSource.hand, id) : null,
                  ),
                ),
              ),
          ],
          const SizedBox(height: Sp.x6),
          Text(_hint(widget.source),
              key: const ValueKey('exp-src-hint'), style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5, height: 1.5)),
        ],
      ),
    );
  }
}

/// صفّ اختيارٍ بدائرة (كـ«من أين يُدفع؟» في حركة الموظف) — التسمية سطرين لا تُقصّ.
class _OptionRow extends StatelessWidget {
  const _OptionRow({super.key, required this.on, required this.label, required this.onTap, this.leading, this.enabled = true});
  final bool on;
  final String label;
  final VoidCallback onTap;
  final Widget? leading;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.x6),
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        checked: on,
        button: true,
        child: Material(
          color: on ? AppColors.brandSoftBg : AppColors.surface,
          borderRadius: BorderRadius.circular(R.icon),
          child: InkWell(
            borderRadius: BorderRadius.circular(R.icon),
            onTap: enabled ? onTap : null,
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(R.icon),
                border: Border.all(color: on ? AppColors.brand : AppColors.controlBorder, width: on ? BW.selected : BW.normal),
              ),
              child: Row(
                children: [
                  Icon(on ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                      size: 20, color: on ? AppColors.brand : AppColors.textLow),
                  const SizedBox(width: Sp.sm),
                  if (leading != null) ...[leading!, const SizedBox(width: Sp.sm)],
                  Expanded(
                    child: Text(label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.input(color: on ? AppColors.brand : AppColors.textBody)
                            .copyWith(fontWeight: on ? FontWeight.w700 : FontWeight.w500)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// نصّ شارة الصفّ في قائمة الصرفيّات: «من مالي الخاص» · «من نقد علي» — null للصندوق.
String? expenseSourceBadge(ExpenseRow r) {
  if (r.paidFrom == ExpenseSource.own) return tl('من مالي الخاص');
  if (r.paidFrom == ExpenseSource.hand) {
    final n = (r.paidFromEmployeeName ?? '').trim();
    return n.isEmpty ? tl('من نقد موظف') : tl('من نقد {0}', [n]);
  }
  return null;
}
