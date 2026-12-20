import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../api/api_client.dart';
import '../core/util/amount_input.dart';
import '../screens/employees/employee_form_kit.dart';
import '../services/quick_discount.dart';
import '../theme/colors.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «الخصم السريع» عند التفعيل (٢٠ ديسمبر — server/quickDiscount.js): سقف خصم الموظّف بمحرّره — مبلغٌ لكلّ عمليّة. لمدير الصفحة وحده
/// وحين الميزة مفتوحةٌ لصفحته (الكتالوج يحمل صلاحيّتها؛ GET/PUT /api/v2/employees/:id/quick-discount-cap)؛ القفل نفسه صلاحيّة «خصم
/// سريع عند التفعيل النقديّ»، والسقف حدٌّ فوقها. فارغ = بلا حدّ. لم تُقرأ قيمته ⇒ لا حقل ولا حفظ (لا نكتب فوق قيمةٍ لم نقرأها).
class QuickDiscountCapForm {
  final amountCtrl = TextEditingController();
  int? _before;

  /// الحقل يُعرض: الميزة مفتوحة للصفحة، والمستعمل المدير، وقُرئ سقف الموظّف (أو هو موظّفٌ جديد).
  bool shown = false;

  /// الموظّف يملك الصلاحيّة الآن (سطر الشرح يقول ما يحتاجه إن لم يملكها).
  bool hasPerm = false;

  static int? _pos(Object? v) {
    final n = v is num ? v : num.tryParse('${v ?? ''}');
    return n != null && n.isFinite && n > 0 ? n.round() : null;
  }

  /// [employeeId] null = موظّفٌ جديد. [isManager]: المستعمل مدير الصفحة. [featureOn]: كتالوج الصلاحيّات يحمل صلاحيّة الخصم السريع
  /// (الخادم يُظهرها حين تُفتح الميزة للحساب). يُرجع true إن صار الحقل يُعرض.
  Future<bool> load(int? employeeId, {required bool isManager, required bool featureOn}) async {
    if (!isManager || !featureOn) return false;
    if (employeeId != null) {
      try {
        final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/employees/$employeeId/quick-discount-cap');
        final d = r.data?['data'];
        if (r.data?['success'] != true || d is! Map) return false;
        _before = _pos(d['max_amount']);
        hasPerm = d['has_permission'] == true;
        amountCtrl.text = _before == null ? '' : AmountShorthand.format(_before!);
      } catch (_) {
        return false;
      }
    }
    shown = true;
    return true;
  }

  int? get _amount {
    final n = AmountShorthand.parse(amountCtrl.text);
    return n > 0 ? n : null;
  }

  /// ما يمنع الحفظ قبل الخادم — null سليم.
  String? get problem {
    final a = _amount;
    if (a != null && a % kQuickDiscountStep != 0) return tl('المبلغ من مضاعفات 250');
    return null;
  }

  /// يحفظ إن تغيّر — null نجاح/لا تغيير، وإلّا السبب.
  Future<String?> save(int? employeeId) async {
    if (!shown || employeeId == null) return null;
    final bad = problem;
    if (bad != null) return bad;
    final a = _amount;
    if (a == _before) return null;
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>(
        '/api/v2/employees/$employeeId/quick-discount-cap',
        data: {'max_amount': a},
      );
      if (r.data?['success'] == true) {
        _before = a;
        return null;
      }
      return r.data?['message']?.toString() ?? tl('تعذّر حفظ سقف الخصم السريع');
    } on DioException catch (e) {
      final body = e.response?.data;
      return (body is Map ? body['message']?.toString() : null) ?? tl('تعذّر حفظ سقف الخصم السريع');
    } catch (_) {
      return tl('تعذّر حفظ سقف الخصم السريع');
    }
  }

  void dispose() {
    amountCtrl.dispose();
  }
}

/// حقل «سقف الخصم السريع» — يُرسم حين [QuickDiscountCapForm.shown] وحده.
class QuickDiscountCapField extends StatelessWidget {
  const QuickDiscountCapField({super.key, required this.form, required this.onChanged});
  final QuickDiscountCapForm form;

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
          fieldKey: const ValueKey('emp-quickdisc-amount'),
          controller: form.amountCtrl,
          label: tl('أقصى خصمٍ بالعمليّة'),
          hint: tl('بلا حدّ'),
          help: tl('أكبر خصمٍ سريع يمنحه عند التفعيل النقديّ.'),
          icon: LucideIcons.tag300,
          tone: EmpTone.debt,
          allowExact: true,
          onValue: (_) => onChanged(),
        ),
        EmpFieldHelp(form.hasPerm
            ? tl('فارغ = بلا حدّ، والخصم يُنقص ما يُقبض من المشترك.')
            : tl('يحتاج صلاحيّة «خصم سريع عند التفعيل النقديّ» من الصلاحيّات. فارغ = بلا حدّ.')),
        if (bad != null) ...[
          const SizedBox(height: Sp.x6),
          Text(bad, key: const ValueKey('emp-quickdisc-problem'), style: AppType.muted(color: AppColors.warningOnSoft).copyWith(fontSize: 12.5)),
        ],
      ],
    );
  }
}
