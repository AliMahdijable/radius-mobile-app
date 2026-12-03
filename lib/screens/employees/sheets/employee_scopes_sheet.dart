import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/auth_api.dart';
import '../../../api/employees_api.dart';
import '../../../core/platform/store_policy.dart';
import '../../../core/util/bidi.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../services/active_company.dart';
import '../../../services/employee_session.dart';
import '../../../services/permissions_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../account/employee_login_screen.dart';
import '../../main_shell.dart';
import '../employee_scopes_all_screen.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// ٢ ديسمبر — «تابع لأكثر من مدير فرعي» (المالك: «اكو امكانيه اخلي يرى اكثر من مدير فرعي؟» ثمّ «الي تشوف اصح سوي وابدي بي…
/// والتطبيق من تكمل الويب وتنشر نكمله»): «مدرائي» لموظّفٍ قيّده مديره بأكثر من مديرٍ فرعيّ — كـ«المدير» أعلى صفحة الموقع. الحاليّ
/// معلَّم، والنقر على آخر يعمل عليه بتوكنه القائم ([AuthApi.employeeScopeSwitch]) — جلسة ذلك المدير كاملة (مشتركوه ورصيده)، ثمّ
/// الرئيسيّة من جديد؛ عمليّاته بعدها برصيد ذلك المدير، كالمقيَّد بواحدٍ حرفاً. وصفّ «كل مدرائي» أعلاها: مشتركو مدرائه كلّهم معاً.
Future<void> showEmployeeScopesSheet(BuildContext context) {
  HapticFeedback.selectionClick();
  return showAppSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => const EmployeeScopesSheet(),
  );
}

/// يعمل على [s] من مدراء الموظّف: جلسةٌ بذلك المدير ثمّ الرئيسيّة من جديد (و[then] فوقها — مشتركٌ بعينه من «كل مدرائي»).
/// يُرجع رسالة الرفض (والجلسة الحاليّة باقية كما هي)، أو null بعد النجاح.
Future<String?> switchEmployeeScope(BuildContext context, EmployeeScopeRef s, {WidgetBuilder? then}) async {
  final r = await EmployeeScopesSheet.switchCall(s.id);
  switch (r) {
    case final LoginFailure f:
      // لم يُصدَر شيء: الجلسة الحاليّة باقية
      return StorePolicy.storeSafe(f.message); // كشاشة دخول الموظّف: لا عرض شراءٍ/ترقيةٍ على iOS (3.1.1)
    case final LoginSuccess ok:
      // اسم دخوله نفسه — تغيّر المدير وحده
      final login = ActiveCompany.current?.username ?? '';
      final done = await EmployeeScopesSheet.complete(ok, login);
      if (!context.mounted) return null;
      final nav = Navigator.of(context, rootNavigator: true);
      // تعذّر صلاحيّاته على المدير الجديد ⇒ completeLogin مسح الجلسة كلّها (لا موظّفٌ بصلاحيّاتٍ مجهولة) — إلى دخول الموظّف
      nav.pushAndRemoveUntil(
        MaterialPageRoute(
          builder: (_) => done
              ? const MainShell()
              : EmployeeLoginScreen(message: tl('تعذّر تحميل صلاحيّاتك على ذلك المدير — سجّل الدخول من جديد')),
        ),
        (_) => false,
      );
      if (done && then != null) nav.push(MaterialPageRoute(builder: then));
      return null;
  }
}

class EmployeeScopesSheet extends StatefulWidget {
  const EmployeeScopesSheet({super.key});

  /// منفذ الاختبار: نداء التبديل وإكمال الجلسة (الخزنة الآمنة لا تعمل في `flutter test`).
  @visibleForTesting
  static Future<LoginResult> Function(String scopeId) switchCall = AuthApi.employeeScopeSwitch;
  @visibleForTesting
  static Future<bool> Function(LoginSuccess s, String username) complete =
      (s, username) => EmployeeSession.completeLogin(s, username: username);

  @override
  State<EmployeeScopesSheet> createState() => _EmployeeScopesSheetState();
}

class _EmployeeScopesSheetState extends State<EmployeeScopesSheet> {
  String? _busy;
  String? _error;

  Future<void> _switch(EmployeeScopeRef s) async {
    if (_busy != null || s.current) return;
    HapticFeedback.lightImpact();
    setState(() {
      _busy = s.id;
      _error = null;
    });
    final err = await switchEmployeeScope(context, s);
    if (!mounted || err == null) return;
    HapticFeedback.heavyImpact();
    setState(() {
      _busy = null;
      _error = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.userCheck300,
        title: tl('مدرائي'),
        subtitle: tl('تعمل على مديرٍ واحد في كلّ مرّة — عمليّاتك برصيده'),
        subtitleMaxLines: 2,
        onClose: () => Navigator.of(context).maybePop(),
      ),
      body: ValueListenableBuilder<int>(
        valueListenable: PermissionsService.changes,
        builder: (context, _, __) {
          final scopes = PermissionsService.employeeScopes;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_error != null) ...[
                Container(
                  key: const ValueKey('employee-scopes-error'),
                  padding: const EdgeInsets.all(Sp.md),
                  decoration: BoxDecoration(
                    color: AppColors.dangerSoftBg,
                    borderRadius: BorderRadius.circular(R.md),
                  ),
                  child: Text(_error!, style: AppType.body(color: AppColors.error)),
                ),
                const SizedBox(height: Sp.md),
              ],
              _ScopeRow(
                key: const ValueKey('employee-scopes-all'),
                icon: LucideIcons.layers300,
                title: tl('كل مدرائي'),
                subtitle: tl('مشتركو مدرائك كلّهم معاً، وجنب كلّ مشتركٍ مديره'),
                locked: _busy != null,
                onTap: () {
                  final nav = Navigator.of(context, rootNavigator: true);
                  Navigator.of(context).maybePop();
                  nav.push(MaterialPageRoute(builder: (_) => const EmployeeScopesAllScreen()));
                },
              ),
              const SizedBox(height: Sp.md),
              for (final s in scopes) ...[
                _ScopeRow(
                  key: ValueKey('employee-scope-${s.id}'),
                  icon: s.current ? LucideIcons.circleCheck300 : LucideIcons.userRound300,
                  title: iso(s.name),
                  subtitle: [
                    if (s.current) tl('تعمل عليه الآن'),
                    if (s.primary) tl('تدخل به'),
                  ].join(' · '),
                  selected: s.current,
                  busy: _busy == s.id,
                  locked: _busy != null && _busy != s.id,
                  onTap: s.current ? null : () => _switch(s),
                ),
                const SizedBox(height: Sp.sm),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ScopeRow extends StatelessWidget {
  const _ScopeRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle = '',
    this.selected = false,
    this.busy = false,
    this.locked = false,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final bool busy;
  final bool locked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final fg = selected ? AppColors.brand : AppColors.textHi;
    return Opacity(
      opacity: locked ? 0.5 : 1,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: locked || busy ? null : onTap,
          borderRadius: BorderRadius.circular(Look.radius(R.md)),
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
            decoration: Look.decor(BoxDecoration(
              color: selected ? AppColors.brandSoftBg : AppColors.surface,
              borderRadius: BorderRadius.circular(R.md),
              border: Border.all(color: selected ? AppColors.brand : AppColors.border),
            )),
            child: Row(
              children: [
                Icon(icon, size: 20, color: fg),
                const SizedBox(width: Sp.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(title, style: AppType.label(color: fg).copyWith(fontWeight: FontWeight.w700)),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(subtitle, style: AppType.muted(color: AppColors.textMid)),
                      ],
                    ],
                  ),
                ),
                if (busy)
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.brand),
                  )
                else if (onTap != null)
                  Icon(Icons.chevron_left_rounded, size: 20, color: AppColors.textLow),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
