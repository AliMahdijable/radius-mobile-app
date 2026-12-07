import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../api/api_client.dart';
import '../core/util/amount_input.dart';
import '../screens/employees/employee_form_kit.dart';
import '../services/pay_discount.dart';
import '../theme/colors.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «تسديد بخصم» (٧ ديسمبر — server/payDiscount.js): سقف خصم الموظّف بمحرّره — مبلغٌ لكلّ عمليّة و/أو نسبةٌ من الدين قبل التسديد.
/// لمدير الصفحة وحده وحين الميزة مفتوحةٌ لصفحته (GET/PUT /api/v2/employees/:id/pay-discount-cap)؛ القفل نفسه صلاحيّة «خصم على
/// التسديد»، والسقف حدٌّ فوقها. فارغ = بلا حدّ. لم تُقرأ قيمه ⇒ لا حقول ولا حفظ (لا نكتب فوق قيمٍ لم نقرأها).
class PayDiscountCapForm {
  final amountCtrl = TextEditingController();
  final pctCtrl = TextEditingController();
  double? _beforeAmount;
  int? _beforePct;

  /// الحقول تُعرض: الميزة مفتوحة للصفحة، والمستعمل المدير، وقُرئ سقف الموظّف (أو هو موظّفٌ جديد).
  bool shown = false;

  /// الموظّف يملك الصلاحيّة الآن (سطر الشرح يقول ما يحتاجه إن لم يملكها).
  bool hasPerm = false;

  static double? _pos(Object? v) {
    final n = v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
    return n != null && n.isFinite && n > 0 ? n : null;
  }

  /// [employeeId] null = موظّفٌ جديد. [isManager]: المستعمل مدير الصفحة. يُرجع true إن صارت الحقول تُعرض.
  Future<bool> load(int? employeeId, {required bool isManager}) async {
    if (!isManager) return false;
    await PayDiscount.refresh(force: true);
    if (!PayDiscount.cap.value.enabled) return false;
    if (employeeId != null) {
      try {
        final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/employees/$employeeId/pay-discount-cap');
        final d = r.data?['data'];
        if (r.data?['success'] != true || d is! Map) return false;
        _beforeAmount = _pos(d['max_amount']);
        final p = _pos(d['max_pct']);
        _beforePct = p?.round();
        hasPerm = d['has_permission'] == true;
        amountCtrl.text = _beforeAmount == null ? '' : AmountShorthand.format(_beforeAmount!.round());
        pctCtrl.text = _beforePct == null ? '' : '$_beforePct';
      } catch (_) {
        return false;
      }
    }
    shown = true;
    return true;
  }

  double? get _amount {
    final n = AmountShorthand.parse(amountCtrl.text);
    return n > 0 ? n.toDouble() : null;
  }

  int? get _pct {
    final n = int.tryParse(pctCtrl.text.replaceAll(RegExp(r'[^0-9]'), ''));
    return n != null && n > 0 ? n : null;
  }

  /// ما يمنع الحفظ قبل الخادم — null سليم.
  String? get problem {
    final a = _amount;
    final p = _pct;
    if (p != null && p > 100) return tl('النسبة من 1 إلى 100');
    if (a != null && a.round() % 250 != 0) return tl('المبلغ من مضاعفات 250');
    return null;
  }

  /// يحفظ إن تغيّر — null نجاح/لا تغيير، وإلّا السبب.
  Future<String?> save(int? employeeId) async {
    if (!shown || employeeId == null) return null;
    final bad = problem;
    if (bad != null) return bad;
    final a = _amount;
    final p = _pct;
    if (a == _beforeAmount && p == _beforePct) return null;
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>(
        '/api/v2/employees/$employeeId/pay-discount-cap',
        data: {'max_amount': a?.round(), 'max_pct': p},
      );
      if (r.data?['success'] == true) {
        _beforeAmount = a;
        _beforePct = p;
        return null;
      }
      return r.data?['message']?.toString() ?? tl('تعذّر حفظ سقف الخصم');
    } on DioException catch (e) {
      final body = e.response?.data;
      return (body is Map ? body['message']?.toString() : null) ?? tl('تعذّر حفظ سقف الخصم');
    } catch (_) {
      return tl('تعذّر حفظ سقف الخصم');
    }
  }

  void dispose() {
    amountCtrl.dispose();
    pctCtrl.dispose();
  }
}

/// حقلا «سقف الخصم على التسديد» — تُرسم حين [PayDiscountCapForm.shown] وحده.
class PayDiscountCapFields extends StatelessWidget {
  const PayDiscountCapFields({super.key, required this.form, required this.onChanged});
  final PayDiscountCapForm form;

  /// بعد كلّ تغيير (المضيف يعيد البناء ويمسح خطأه).
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (!form.shown) return const SizedBox.shrink();
    final bad = form.problem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EmpAmountField(
          fieldKey: const ValueKey('emp-paydisc-amount'),
          controller: form.amountCtrl,
          label: tl('أقصى خصمٍ بالعمليّة'),
          hint: tl('بلا حدّ'),
          help: tl('أكبر خصمٍ يمنحه عند تسديد دين مشترك.'),
          icon: LucideIcons.tag300,
          tone: EmpTone.debt,
          allowExact: true,
          onValue: (_) => onChanged(),
        ),
        const SizedBox(height: Sp.md),
        EmpFieldLabel(tl('أقصى نسبةٍ من الدين %')),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.surfaceSunken,
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: AppColors.borderSoft),
          ),
          child: Row(
            children: [
              Icon(LucideIcons.percent300, size: 16, color: EmpTone.debt.fg),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: TextField(
                  key: const ValueKey('emp-paydisc-pct'),
                  controller: form.pctCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.end,
                  style: AppType.input(),
                  onChanged: (_) => onChanged(),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: tl('بلا حدّ'),
                    hintStyle: AppType.input(color: AppColors.textPlaceholder),
                  ),
                ),
              ),
            ],
          ),
        ),
        EmpFieldHelp(form.hasPerm
            ? tl('من الدين قبل التسديد. فارغ = بلا حدّ، والخصم يُطرح من صافي الربح.')
            : tl('يحتاج صلاحيّة «خصم على التسديد» من الصلاحيّات. فارغ = بلا حدّ.')),
        if (bad != null) ...[
          const SizedBox(height: Sp.x6),
          Text(bad, key: const ValueKey('emp-paydisc-problem'), style: AppType.muted(color: AppColors.warningOnSoft).copyWith(fontSize: 12.5)),
        ],
      ],
    );
  }
}
