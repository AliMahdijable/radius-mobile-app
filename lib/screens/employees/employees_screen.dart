import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../widgets/reveal_password_sheet.dart';

import '../../api/employee_ledger_api.dart';
import '../../api/employee_limits_api.dart';
import '../../api/employee_presence_api.dart';
import '../../api/employees_api.dart';
import '../../core/util/bidi.dart';
import '../../core/util/clipboard_helper.dart';
import '../../core/util/list_orders.dart';
import '../../core/util/order_rules.dart';
import '../../core/widgets/explain_action.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../services/active_company.dart';
import '../../services/ai_assistant_state.dart';
import '../../services/permissions_service.dart';
import '../../services/provider_service.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'employee_account_screen.dart';
import 'employee_ledger_widgets.dart';
import 'employee_presence_widgets.dart';
import 'sheets/employee_editor_sheet.dart';
import 'sheets/link_employee_sheet.dart';
import '../reports/v2/report_kit.dart';
import '../../services/auth_storage.dart';
import '../../services/linked_companies.dart';
import '../desktop/desk_widgets.dart';
import '../../core/platform/desktop_layout.dart';
import '../../core/platform/app_platform.dart';
import '../../widgets/merged_section.dart';
import '../../models/merged_company.dart';
import '../setup/section_help.dart';
import '../../core/widgets/fit_line.dart';
import '../../core/widgets/width_switch.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// شاشة الموظفين — مديرو الفرع يدخلون عبر حساب رئيسي، والموظفون
/// الفرعيون يحصلون على صلاحيات محددة. القائمة + add/edit/delete.
///
/// ايرث لنك (Pro البند ٤): المالك يدير موظّفي الشركة المفتوحة الآن بنفس
/// المسارات العامّة؛ المحرّر يُفتح بوضع ايرث لنك ([showEmployeeEditorSheet]).
class EmployeesScreen extends StatefulWidget {
  const EmployeesScreen({super.key});

  @override
  State<EmployeesScreen> createState() => _EmployeesScreenState();
}

class _EmployeesScreenState extends State<EmployeesScreen> {
  List<Employee> _rows = const [];

  /// «الترتيب بالنقر» (المرحلة ٤ — كالموقع): «رتّب حسب» فوق البطاقات — الأنفع ثمّ يقلب ثمّ ترتيب القائمة كما وصلت.
  OrderValue? _sort;
  PermissionsCatalog? _catalog;
  bool _loading = true;
  String? _error;

  /// «حدود الموظّف» (٩ نوفمبر): مفتوحةٌ لصفحة هذا المدير؟ — زرّ «حساب الموظف» لكلّ موظف (المدير وحده).
  bool _limitsFeature = false;

  Future<void> _loadLimitsFeature() async {
    if (PermissionsService.isEmployee) return;
    final me = await EmployeeLimitsApi.me();
    if (!mounted) return;
    final on = me != null && !me.isEmployee && me.featureEnabled;
    if (on != _limitsFeature) setState(() => _limitsFeature = on);
  }

  /// «حركات الموظف» (١٣ نوفمبر): من أنا في الميزة (المدير، أو موظّفٌ بصلاحيّة الرواتب)، وملخّص حساب كلّ موظّف (له/عليه، راتبٌ
  /// مستحقّ) برقمه. الميزة مطفأة لهذه الصفحة أو لا أدير بها ⇒ null وخريطةٌ فارغة، والشاشة كما كانت.
  LedgerMe? _ledgerMe;
  Map<int, LedgerSummary> _ledgerRows = const {};

  bool get _ledgerOn => _ledgerMe?.manages ?? false;

  /// رقم الموظّف المستعمل نفسه (صاحب الصلاحيّة لا يسجّل على نفسه).
  int? get _selfEmployeeId => _ledgerMe?.account?.summary.employeeId;

  Future<void> _loadLedger() async {
    // شركةٌ غير المفتوحة هنا للعرض وحده: هذه المسارات للمفتوحة — لا تُسأل ولا تُعرض فوق موظّفي غيرها.
    if (MergedSection.viewOnlyNow(context)) return;
    final me = await EmployeeLedgerApi.me();
    // تعذّر السؤال (شبكة) ⇒ يبقى ما نعرفه: لا تختفي الأزرار لانقطاعٍ عابر
    if (!mounted || me == null) return;
    EmployeeLedgerState.note(me);
    if (!me.manages) {
      if (_ledgerMe != null || _ledgerRows.isNotEmpty) {
        setState(() {
          _ledgerMe = null;
          _ledgerRows = const {};
        });
      }
      return;
    }
    final rows = await EmployeeLedgerApi.list();
    if (!mounted) return;
    setState(() {
      _ledgerMe = me;
      // تعذّرت القائمة ⇒ يبقى ما نعرفه (الأزرار تعمل، والشارات تنتظر)
      if (rows != null) _ledgerRows = {for (final r in rows) r.employeeId: r};
    });
  }

  /// «الموظف المتّصل الآن» (١٤ نوفمبر): حال كلّ موظّف (متّصل الآن / آخر ظهور / عمليّات اليوم) — لمدير الصفحة وحده والميزة
  /// مفتوحة لها. null = مطفأة أو لم تُقرأ ⇒ الشاشة كما كانت. تتجدّد كلّ دقيقة ما دامت الشاشة مفتوحة.
  /// «كل الشركات» (٢٦ ديسمبر — المالك: «كلها ب ٢٢٢»): لشركة الشريط المعروضة هنا كذلك — قراءةٌ بمفتاحها ([_presenceKey])، للعرض.
  PresenceList? _presence;
  Timer? _presenceTimer;

  /// مفتاح شركة القسم المعروضة لقراءة الحال (null = المفتوحة). الشاشة تُبنى من جديد لكلّ شركة، فالمفتاح ثابتٌ ما عاشت.
  String? get _presenceKey => MergedSection.routeKeyOf(context);

  Future<void> _loadPresence() async {
    if (PermissionsService.isEmployee) return;
    // شركةٌ غير المفتوحة: تُقرأ بمفتاحها حين يوجّهها الخادم لمزوّدها — وغيره لا يُسأل (لا طلب يُرفض كلّ دقيقة)
    final co = MergedSection.routedCompanyOf(context);
    if (co != null && !EmployeePresenceApi.servedRouted(co.provider)) return;
    final p = await EmployeePresenceApi.list(companyKey: co?.key);
    if (!mounted) return;
    // تعذّر السؤال أو أُطفئت ⇒ لا حال يُعرض (حالٌ قديم «متّصل الآن» يكذب)
    if (p != null || _presence != null) setState(() => _presence = p);
    // لا مؤقّت في اختبارات الواجهة (يُبقيها معلّقة) — وفي التطبيق يبدأ مع أوّل قراءةٍ ناجحة
    if (p != null && _presenceTimer == null && !AppPlatform.isUnderTest) {
      _presenceTimer = Timer.periodic(const Duration(seconds: 60), (_) => _loadPresence());
    }
  }

  /// «نشاط الموظفين»: الجميع بسطرٍ لكلٍّ منهم — من شارة «متّصل» أعلى القسم.
  Future<void> _openPresence() async {
    final p = _presence;
    if (p == null) return;
    await showEmployeesPresenceSheet(context, list: p, companyKey: _presenceKey);
    if (mounted) unawaited(_loadPresence());
  }

  void _openActivity(Employee e) {
    final name = (e.fullName?.isNotEmpty == true) ? e.fullName! : e.username;
    showEmployeeActivitySheet(context, employeeId: e.id, name: name, companyKey: _presenceKey);
  }

  Future<void> _openAccount(Employee e) async {
    final name = (e.fullName?.isNotEmpty == true) ? e.fullName! : e.username;
    final me = _ledgerMe;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => EmployeeAccountScreen(
        employeeId: e.id,
        title: name,
        limitsOn: _limitsFeature && !PermissionsService.isEmployee,
        ledger: me != null && me.manages ? (canWrite: e.id != _selfEmployeeId, canVoid: me.isManager) : null,
      ),
    ));
    // عاد من حسابه: سلفةٌ أو كشفٌ غيّر شارته
    if (mounted && _ledgerOn) unawaited(_loadLedger());
  }

  /// «حركة موظف» من رأس القسم: «على أيّ موظف؟» ثمّ ورقة الحركة.
  Future<void> _quickMove() async {
    final rows = [
      for (final e in _rows)
        if (e.id != _selfEmployeeId) _ledgerRows[e.id] ?? LedgerSummary(employeeId: e.id, username: e.username, name: e.fullName, active: e.isActive),
    ];
    final picked = await showEmployeePickSheet(context, employees: rows);
    if (picked == null || !mounted) return;
    final done = await showEmployeeMoveSheet(context, employeeId: picked.employeeId, name: picked.displayName, owes: _ledgerRows[picked.employeeId]?.owesTotal);
    if (done == null || !mounted) return;
    showSheetSnack(context, done, isError: false);
    unawaited(_loadLedger());
  }

  /// المالك موزّع ايرث لنك؟ المصدر `ProviderService` (من `/api/auth/me`)،
  /// وكود الشركة المفتوحة احتياطٌ يُعرف لحظة الدخول قبل أن يردّ ذلك النداء
  /// (لا يُنتظر بعد الدخول) — كي لا يرى مالك ايرث لنك محرّر SAS4.
  ///
  /// فايبر اكس (٣١ أكتوبر) مثله: موظّفونا لحسابه بمفاتيحه وحدها ([ElEmployeePerms.keys] تتبع الشركة المفتوحة).
  static bool get _isEarthlink =>
      ProviderService.isEarthlink ||
      ProviderService.isFiberx ||
      ProviderService.isKit ||
      ActiveCompany.current?.sasCode == 'earthlink' ||
      ActiveCompany.current?.sasCode == 'fiberx';

  /// ايرث لنك وحدها (لا فايبر اكس ولا المُضافة) — ٢٢ نوفمبر: «مقيَّد بمدير فرعي» بحسابات الموزّع التابعة كالساس
  /// (المالك: «اضافة موظف لايرثلنك ليش مايظهر جوة ليا صفحه… نكدر نخلي تابع اله»).
  static bool get _isEarthlinkOnly =>
      !ProviderService.isFiberx &&
      !ProviderService.isKit &&
      (ProviderService.isEarthlink || ActiveCompany.current?.sasCode == 'earthlink');

  @override
  void initState() {
    super.initState();
    ProviderService.changes.addListener(_onContextChanged);
    ActiveCompany.listenable.addListener(_onContextChanged);
    _load();
    _loadLimitsFeature();
    unawaited(OrderPrefs.loadTri(OrderPrefs.listKey('employees'), empSort).then((v) {
      if (mounted && v != null) setState(() => _sort = v);
    }));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadLedger();
      _loadPresence();
    });
  }

  @override
  void dispose() {
    ProviderService.changes.removeListener(_onContextChanged);
    ActiveCompany.listenable.removeListener(_onContextChanged);
    _presenceTimer?.cancel();
    super.dispose();
  }

  void _onContextChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    // حالة المساعد (مفتاحه بالمحرّر) — بالخلفيّة، بلا انتظار ولا خطأ يظهر.
    unawaited(AiAssistantState.ensureFresh());
    // الـcatalog مهم للـeditor؛ نحمّله مع القائمة. لو الـcatalog فشل
    // الـeditor ما يفتح (يحتاج presets لرسم الـUI).
    // «كل الشركات» (٨ نوفمبر — صورة المالك «تعذّر تحميل كتالوج الصلاحيات»): شركةٌ غير المفتوحة هنا للعرض وحده — لا محرّر،
    // فلا كتالوج يُطلب (ليس في قائمة التوجيه) ولا يُعرض فشله خطأً فوق قائمةٍ وصلت.
    final viewOnly = MergedSection.viewOnlyNow(context);
    final results = await Future.wait([
      EmployeesApi.list(),
      viewOnly ? Future<PermissionsCatalog?>.value(null) : EmployeesApi.catalog(),
    ]);
    if (!mounted) return;
    final listResult = results[0] as ({List<Employee> rows, String? error});
    final cat = results[1] as PermissionsCatalog?;
    setState(() {
      _rows = listResult.rows;
      _catalog = cat;
      _error = listResult.error ??
          (cat == null && !viewOnly ? tl('تعذّر تحميل كتالوج الصلاحيات') : null);
      _loading = false;
    });
    // السحب للتحديث يحدّث الشارات أيضاً (أوّل تحميل يسأل من initState)
    if (_ledgerMe != null) unawaited(_loadLedger());
    if (_presence != null) unawaited(_loadPresence());
  }

  Future<void> _openEditor({Employee? employee}) async {
    final full = _catalog;
    if (full == null) return;
    // المساعد الذكي: مفتاحه لا يظهر بالمحرّر قبل أن يقول الخادم إنّه مفعّلٌ
    // لهذا الحساب (مخفيٌّ لا مقفل — الميزة نفسها مخفيّة)، ولا يُرسَل فيُبقي
    // الخادم قيمة الموظّف المحفوظة.
    final cat = AiAssistantState.status?.enabled == true
        ? full
        : full.without(const {ElEmployeePerms.assistantKey});
    // ايرث لنك: الإنشاء يُبقي الشيت مفتوحاً على لوحة بيانات الدخول، فتُحدَّث
    // القائمة لحظة الإنشاء لا عند الإغلاق (قد يُغلق بالسحب فلا يرجع true).
    var reloaded = false;
    final changed = await showEmployeeEditorSheet(
      context,
      catalog: cat,
      employee: employee,
      isEarthlink: _isEarthlink,
      elScope: _isEarthlinkOnly,
      // «ديون منو يشوف» (١٦ ديسمبر): من يُختار لترى ديونهم معه — موظّفو الصفحة (المحذوفون خارجاً)
      staff: [
        for (final r in _rows)
          if (!r.deleted) (id: r.id, label: (r.fullName?.trim().isNotEmpty ?? false) ? r.fullName!.trim() : r.username),
      ],
      onCreated: () {
        reloaded = true;
        _load();
      },
    );
    if (changed == true && !reloaded) _load();
  }

  Future<void> _confirmDelete(Employee emp) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(tl('حذف الموظف'),
            style:
                AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        content: Text(
          tl('حذف "{0}"؟ '
          'لا يمكن التراجع.', [emp.fullName?.isNotEmpty == true ? emp.fullName : emp.username]),
          style:
              AppType.subtitle(color: AppColors.textMid).copyWith(height: 1.5),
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
    final r = await EmployeesApi.delete(emp.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      explainableSnackBar(
        context,
        r.ok ? tl('تم حذف الموظف') : (r.message ?? tl('تعذّر الحذف')),
        error: !r.ok,
        backgroundColor: r.ok ? AppColors.brand : AppColors.error,
      ),
    );
    if (r.ok) _load();
  }

  /// 2026-08-26: عرض كلمة سرّ الموظّف من `employees.password_encrypted`.
  Future<void> _showEmployeePassword(Employee emp) async {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tl('جارٍ الجلب...')),
      duration: Duration(seconds: 1),
      behavior: SnackBarBehavior.floating,
    ));
    final res = await EmployeesApi.fetchPassword(emp.id);
    if (!mounted) return;
    if (res.password == null) {
      ScaffoldMessenger.of(context).showSnackBar(explainableSnackBar(
        context,
        res.message ?? tl('تعذّر جلب كلمة المرور'),
        error: true,
        backgroundColor: AppColors.errorFill,
      ));
      return;
    }
    await showRevealPasswordSheet(
      context,
      title: emp.fullName?.isNotEmpty == true ? emp.fullName! : emp.username,
      subtitle: tl('كلمة مرور الموظّف'),
      password: res.password!,
      accentColor: AppColors.brandAccent,
    );
  }

  /// ٨ نوفمبر — «موظّفٌ بأكثر من صفحة»: المالك بحساب «شركاتي» فيه صفحتان فأكثر يضيف موظّفاً من صفحةٍ أخرى إلى هذه.
  bool get _canLinkFromOtherPages =>
      _catalog != null && Perms.has('employees.manage') && LinkedCompanies.switcherVisible;

  Future<void> _linkFromOtherPage() async {
    final pageId = await AuthStorage.readAdminId();
    if (!mounted || pageId == null || pageId.isEmpty) return;
    final added = await showLinkEmployeeSheet(context, pageId: pageId);
    if (!mounted || !added) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tl('أُضيف الموظف لهذه الصفحة — يدخل باسمه نفسه ويتنقّل من «صفحاتي»')),
      behavior: SnackBarBehavior.floating,
    ));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final accent = AppColors.brandAccent;
    // «كل الشركات»: شركةٌ غير المفتوحة ⇒ مزوّدها هي (عدّ الصلاحيّات بمفاتيحها) وللعرض وحده (لا إضافة ولا تعديل ولا حذف ولا
    // كلمة سرّ — من صفحتها).
    final section = MergedSection.of(context);
    final routed = section?.routed ?? false;
    final viewOnly = section?.viewOnly ?? false;
    final focusedProvider = section?.company?.provider;
    final isEl = routed && focusedProvider != null
        ? (focusedProvider == MergedProvider.earthlink ||
            focusedProvider == MergedProvider.fiberx ||
            focusedProvider == MergedProvider.kit)
        : _isEarthlink;
    // شارة «مقيَّد» على البطاقة: الساس وايرث لنك (٢٢ نوفمبر) — فايبر اكس والمُضافة بلا مدراء فرعيّين
    final scopeShown = !isEl ||
        (routed && focusedProvider != null ? focusedProvider == MergedProvider.earthlink : _isEarthlinkOnly);
    final canManage = Perms.has('employees.manage') && !viewOnly;
    // «حركات الموظف»: للشركة المفتوحة وحدها
    final ledgerOn = _ledgerOn && !viewOnly;
    final limitsOn = _limitsFeature && !viewOnly && !PermissionsService.isEmployee;
    // «الموظف المتّصل الآن»: للشركة المعروضة (المفتوحة، أو شركة الشريط بمفتاحها — للعرض)
    final presence = _presence;
    final sortFields = empSortShown(presence: presence != null, ledger: ledgerOn);
    final shown = sortOrKeep<Employee>(_rows, _sort, sortFields, (e, k) {
      final p = presence?.of(e.id);
      return empSortValue(k,
          username: e.username,
          fullName: e.fullName,
          lastLoginAt: e.lastLoginAt,
          createdAt: e.createdAt,
          presence: p == null ? null : (online: p.online, lastSeenAt: p.lastSeenAt, opsToday: p.opsToday),
          owes: ledgerOn ? _ledgerRows[e.id]?.owesTotal : null);
    });
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        title: tl('الموظفون'),
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          // «؟» جنب اسم القسم — «شرح الأقسام» (٢٩ نوفمبر)
          title: HelpTitle(tl('الموظفون'),
              section: HelpSection.employees,
              style:
                  AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
          iconTheme: IconThemeData(color: AppColors.textHi),
          actions: [
            if (ledgerOn && _rows.isNotEmpty)
              IconButton(
                key: const ValueKey('employees-ledger-move'),
                icon: Icon(LucideIcons.banknote300, color: AppColors.textHi),
                tooltip: tl('حركة موظف'),
                onPressed: _quickMove,
              ),
            if (_canLinkFromOtherPages && canManage)
              IconButton(
                key: const ValueKey('employees-link-other-page'),
                icon: Icon(Icons.group_add_outlined, color: AppColors.textHi),
                tooltip: tl('موظف من صفحة أخرى'),
                onPressed: _linkFromOtherPage,
              ),
          ],
        ),
        actions: [
          if (ledgerOn && _rows.isNotEmpty)
            IconButton(
              icon: Icon(LucideIcons.banknote300, color: AppColors.textHi),
              tooltip: tl('حركة موظف'),
              onPressed: _quickMove,
            ),
          if (_canLinkFromOtherPages && canManage)
            IconButton(
              icon: Icon(Icons.group_add_outlined, color: AppColors.textHi),
              tooltip: tl('موظف من صفحة أخرى'),
              onPressed: _linkFromOtherPage,
            ),
        ],
        primary: (_catalog == null || !canManage)
            ? null
            : DeskPrimaryButton(
                icon: LucideIcons.userPlus300,
                label: tl('موظف جديد'),
                onTap: () => _openEditor(),
              ),
      ),
      floatingActionButton: (DesktopScope.of(context) ||
              _catalog == null ||
              !canManage)
          ? null
          : FloatingActionButton.extended(
              backgroundColor: accent,
              foregroundColor: AppColors.onBrand,
              onPressed: () => _openEditor(),
              icon: const Icon(LucideIcons.userPlus300, size: 16),
              label: Text(tl('موظف جديد')),
            ),
      body: MergedSectionBody(child: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          color: accent,
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? _errorState(_error!)
                  : _rows.isEmpty
                      ? _emptyState(isEl: isEl, viewOnly: viewOnly)
                      : ListView(
                          padding: EdgeInsets.only(
                              bottom:
                                  MediaQuery.paddingOf(context).bottom + 96),
                          children: [
                            // سطر «موظفو <الشركة المفتوحة>» لا يُرسم تحت شركةٍ أخرى (شريط القسم يسمّيها)
                            DeskSection(children: [_compactHero(accent, isEl: isEl && !routed)]),
                            // الهاتف: فسحةٌ بين الرأس وأوّل بطاقة (الحاسبة يفصلها DeskSection نفسه).
                            if (!DesktopScope.of(context)) const SizedBox(height: Sp.md),
                            if (_rows.length > 1)
                              DeskSection(children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.sm),
                                  child: RpSortChips(
                                    key: const ValueKey('employees-sort'),
                                    fields: sortFields,
                                    value: _sort,
                                    onPick: (k) => setState(() => _sort = pickTri('employees', _sort, empSort, k)),
                                  ),
                                ),
                              ]),
                            DeskSection(children: [
                              for (final e in shown)
                                _EmployeeTile(
                                  emp: e,
                                  // ايرث لنك: ما يملكه الموظف فعلاً — مفاتيح
                                  // ايرث لنك وحدها.
                                  permsCount: isEl
                                      ? ElEmployeePerms.activeCount(e.permissions)
                                      : e.activePermsCount,
                                  showScope: scopeShown,
                                  onTap: canManage
                                      ? () => _openEditor(employee: e)
                                      : null,
                                  onDelete: canManage
                                      ? () => _confirmDelete(e)
                                      : null,
                                  // نسخة صفحةٍ مضافة يدخل صاحبها باسمه الأصليّ — لا كلمة مرورٍ لها هنا
                                  onShowPassword: canManage && !e.isLinkedCopy
                                      ? () => _showEmployeePassword(e)
                                      : null,
                                  // حساب الموظف: حدوده وتسويته (المدير وحده) و/أو «له / عليه» (المدير أو صاحب صلاحيّة الرواتب)
                                  onAccount: limitsOn || ledgerOn ? () => _openAccount(e) : null,
                                  ledger: ledgerOn ? _ledgerRows[e.id] : null,
                                  // حاله الآن: نقطةٌ على صورته حين يتّصل، والنقر عليها يفتح نشاطه
                                  presence: presence?.of(e.id),
                                  onActivity: presence == null ? null : () => _openActivity(e),
                                ),
                            ]),
                          ],
                        ),
        ),
      )),
    );
  }

  /// 2026-08-26 redesign: header compact بلا gradient بلا حواف ثقيلة.
  /// سطر واحد ينظم العدد الكلّي + الحالة (مفعّل/معطّل) على اليمين.
  ///
  /// ايرث لنك: وسطرٌ تحته بالشركة التي تعرض القائمة موظّفيها — الموظّف يتبع
  /// الشركة المفتوحة الآن، فموظّفو شركاته الأخرى لا يظهرون هنا.
  Widget _compactHero(Color accent, {bool isEl = false}) {
    final activeCount = _rows.where((e) => e.isActive).length;
    final disabledCount = _rows.length - activeCount;
    final counts = _heroCounts(activeCount, disabledCount);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        // امتدادٌ للرأس فبلونه: «زجاجي» لوحٌ شفّاف كالشريط فوقه (كان أبيض صلباً يقطع الشفق)؛ أساسي ومودرن الأبيض نفسه
        color: AppColors.appBar,
        border: Border(
          bottom: BorderSide(color: AppColors.border, width: 0.5),
        ),
      ),
      child: isEl
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                counts,
                const SizedBox(height: Sp.sm),
                _elCompanyLine(),
              ],
            )
          : counts,
    );
  }

  /// ايرث لنك: «موظفو <الشركة> · <يوزر المالك>».
  Widget _elCompanyLine() {
    final w = elWorkplace(ActiveCompany.current);
    return Row(
      children: [
        Icon(LucideIcons.building2300, size: 12, color: AppColors.textLow),
        const SizedBox(width: Sp.x6),
        Expanded(
          child: Text(
            tl('موظفو {0}'
            '{1}', [iso(w.company), w.owner.isEmpty ? '' : ' · ${iso(w.owner)}']),
            style: AppType.muted(color: AppColors.textMid),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _heroCounts(int activeCount, int disabledCount) {
    final presence = _presence;
    return Row(
      children: [
        Expanded(
          flex: 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tl('عدد الموظفين'),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textMid,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${_rows.length}',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textHi,
                  letterSpacing: -0.4,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
        // الشارات تلتفّ لسطرٍ ثانٍ حين يضيق العرض (ثلاث شارات على ٣٢٠) بدل أن تفيض
        Flexible(
          flex: 5,
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 6,
            runSpacing: 6,
            children: [
              // «N متّصل» — النقر يفتح «نشاط الموظفين» (الجميع بسطرٍ لكلٍّ منهم)
              if (presence != null)
                InkWell(
                  key: const ValueKey('employees-presence-badge'),
                  borderRadius: BorderRadius.circular(R.sm),
                  onTap: _openPresence,
                  child: _statBadge(
                    label: tl('متّصل'),
                    count: presence.onlineCount,
                    color: presence.onlineCount > 0 ? AppColors.success : AppColors.textMid,
                    dot: true,
                  ),
                ),
              _statBadge(label: tl('مفعّل'), count: activeCount, color: AppColors.success),
              if (disabledCount > 0) _statBadge(label: tl('معطّل'), count: disabledCount, color: AppColors.textLow),
            ],
          ),
        ),
      ],
    );
  }

  Widget _statBadge({
    required String label,
    required int count,
    required Color color,
    bool dot = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(R.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot) ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: count > 0 ? AppColors.successDot : color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            '$count',
            style: TextStyle(
              fontSize: 12.5, height: 1.4,
              fontWeight: FontWeight.w700,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: AppType.pillBold(color: color),
          ),
        ],
      ),
    );
  }

  Widget _errorState(String msg) {
    return ListView(
      padding: const EdgeInsets.all(Sp.huge),
      children: [
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(LucideIcons.circleAlert300, size: 36, color: AppColors.error),
              const SizedBox(height: 10),
              Text(msg,
                  style: AppType.label(color: AppColors.textMid),
                  textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _load,
                icon: const Icon(LucideIcons.refreshCw300, size: 14),
                label: Text(tl('إعادة المحاولة')),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// ايرث لنك: الموظفون مدعومون الآن — الحالة الفارغة تقول كيف يعمل الموظف
  /// (يتبع هذه الشركة ويدخل من «دخول موظف») بدل أن توحي بأنّ القسم لا يخصّها.
  Widget _emptyState({bool isEl = false, bool viewOnly = false}) {
    return ListView(
      padding: const EdgeInsets.all(Sp.huge),
      children: [
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(LucideIcons.userX300, size: 36, color: AppColors.textLow),
              const SizedBox(height: 10),
              Text(
                isEl ? tl('لا يوجد موظفون بعد.') : tl('لا يوجد موظفون.'),
                style: AppType.label(color: AppColors.textMid),
              ),
              const SizedBox(height: 4),
              if (!viewOnly)
                Text(
                  isEl
                      ? tl('اضغط "موظف جديد" لإضافة موظف لهذه الشركة — يدخل من '
                          'شاشة «دخول موظف» باسم المستخدم وكلمة المرور.')
                      : tl('اضغط "موظف جديد" لإضافة أول موظف.'),
                  style: AppType.muted().copyWith(fontSize: 12.5),
                  textAlign: TextAlign.center,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EmployeeTile extends StatelessWidget {
  const _EmployeeTile({
    required this.emp,
    required this.permsCount,
    required this.onTap,
    this.showScope = true,
    this.onDelete,
    this.onShowPassword,
    this.onAccount,
    this.ledger,
    this.presence,
    this.onActivity,
  });
  final Employee emp;

  /// حاله الآن («الموظف المتّصل الآن»): نقطةٌ خضراء على صورته حين يتّصل — بلا سطرٍ جديد؛ والحاسبة تكتب سطره بجانب الصلاحيّات.
  final PresenceRow? presence;

  /// نقر صورته يفتح «نشاط الموظف» (null ⇒ الميزة مطفأة: الصورة كما كانت).
  final VoidCallback? onActivity;

  /// ملخّص «له / عليه» (حين الميزة مفتوحة): نقطةٌ على زرّ حسابه — كهرمانيّة لراتبٍ مستحقّ، حمراء لما عليه — بلا سطرٍ جديد
  /// في البطاقة؛ والحاسبة (صفٌّ عريض) تكتبها بسطر الصلاحيّات.
  final LedgerSummary? ledger;

  /// «حساب الموظف» (حدوده وتسويته) — null يُخفي الزرّ (ليس المدير أو الميزة مطفأة).
  final VoidCallback? onAccount;

  /// عدد الصلاحيّات المعروض — ايرث لنك يعدّ مفاتيحه وحدها.
  final int permsCount;

  /// شارة «مقيَّد بـ@…» — لا قيد بمدير فرعي عند ايرث لنك.
  final bool showScope;

  /// null لو الـactor ما عنده صلاحية التعديل — InkWell يصير inert
  /// (لا ripple، لا فعل) بدل ما يفتح editor فاضي.
  final VoidCallback? onTap;

  /// null لو الـactor ما عنده صلاحية الحذف — يخفي زر الحذف بدل
  /// تعطيله.
  final VoidCallback? onDelete;

  /// 2026-08-26: إظهار كلمة سرّ الموظّف الحاليّة (طلب المستخدم).
  final VoidCallback? onShowPassword;

  /// سطر اليوزر والصلاحيّات: الحاسبة كما كان؛ الهاتف بالقياس (سطرٌ واحد إن اتّسع، وإلّا سطران).
  /// اسم الموظّف و«معطّل» بجانبه حين يتّسعان (كما كان حرفاً)؛ وإلّا «معطّل» تحت الاسم فيأخذ الاسم العرض كلّه — أضيق شاشة ×١٫٢
  /// بخطٍّ عريض (Cairo) كان الاسم يُكسر وسط كلمته «مصطف / ى الـ…». WidthSwitch: يُجيب الأبعاد الذاتيّة.
  static Widget _nameRow(BuildContext context, String display, bool active) {
    final nameStyle = TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textHi, height: 1.15);
    final name = Text(
      display,
      style: nameStyle,
      // سطران حين لا يتّسع (أضيق شاشة: «مصطف…» بجانب «معطّل» والأزرار) — كاسم كرت المشترك
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    if (active) return Row(children: [Flexible(child: name)]);
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: AppColors.textLow.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(R.pill),
      ),
      child: Text(tl('معطّل'), style: AppType.daysWordBold(color: AppColors.textLow)),
    );
    final base = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);
    final dir = Directionality.of(context);
    double w(String text, TextStyle st) {
      final tp = TextPainter(text: TextSpan(text: text, style: base.merge(st)), textDirection: dir, textScaler: scaler, maxLines: 1)..layout();
      final x = tp.width;
      tp.dispose();
      return x;
    }

    final chipW = w(tl('معطّل'), AppType.daysWordBold()) + 10 + 6;
    final words = display.split(RegExp(r'\s+')).where((x) => x.isNotEmpty);
    final longest = words.isEmpty ? 0.0 : words.map((x) => w(x, nameStyle)).reduce((a, b) => a > b ? a : b);
    final full = w(display, nameStyle);
    return WidthSwitch(
      fits: (width) => longest <= width - chipW - 1 && full <= 2 * (width - chipW) - 8,
      wide: Row(children: [Flexible(child: name), const SizedBox(width: 6), chip]),
      narrow: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [name, const SizedBox(height: 3), chip],
      ),
    );
  }

  static Widget _metaLine({required bool desk, required bool Function(double) fits, required Widget wide, required Widget narrow}) =>
      desk ? wide : WidthSwitch(fits: fits, wide: wide, narrow: narrow);

  /// يتّسع «اليوزر  ·  🛡 N صلاحية» بسطرٍ واحد بعرض [width]؟ — بأنماط الرسم نفسها (النمط المحيط مدموجاً + سلّم الخطّ) وهامش بكسل.
  static bool _metaFits(({TextStyle base, TextScaler scaler, TextDirection dir}) fit, String user, TextStyle userStyle, String perms,
      double width) {
    double w(String t, TextStyle st) {
      final tp = TextPainter(text: TextSpan(text: t, style: fit.base.merge(st)), textDirection: fit.dir, textScaler: fit.scaler, maxLines: 1)
        ..layout();
      final r = tp.width;
      tp.dispose();
      return r;
    }

    final need = w(user, userStyle) + w('  ·  ', AppType.muted()) + 10 + 3 + w(perms, AppType.pillBold(color: AppColors.brand));
    return need <= width - 1;
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final display =
        (emp.fullName?.isNotEmpty == true) ? emp.fullName! : emp.username;
    final accentColor = emp.isActive ? AppColors.success : AppColors.textLow;
    final desk = DesktopScope.of(context);
    // هاتفٌ ضيّق (دون ٤٠٠): أزرار الصفّ بمقاسها المرسوم (٣٢) لا بحشوة اللمس (٤٨) — أربعة أزرار كانت تترك للاسم ٥٩ نقطة بعرض ٣٦٠
    // فيفيض سطر الصلاحيّات. الأعرض كما كان.
    final tightButtons = !desk && MediaQuery.sizeOf(context).width < 400
        ? IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap)
        : null;
    // «له / عليه»: راتبٌ مستحقّ يحتاج فعلاً (كهرمانيّ) يسبق «عليه» (أحمر)
    final lg = ledger;
    final balance = ledgerBalanceText(lg);
    final ledgerParts = [
      if (lg != null && lg.salaryDue) lg.salary.dueCount == 1 ? tl('راتبٌ مستحقّ') : tl('{0} رواتب مستحقّة', [lg.salary.dueCount]),
      if (balance != null) balance.text,
    ];
    final ledgerTip = ledgerParts.isEmpty ? null : ledgerParts.join(' · ');
    final Color? ledgerDot = lg == null
        ? null
        : lg.salaryDue
            ? AppColors.warning
            : lg.owesTotal > 0
                ? AppColors.error
                : null;
    // نسخة صفحةٍ مضافة: اسم دخوله الأصليّ لا الداخليّ
    final loginName = emp.linked?.loginUsername ?? emp.username;
    final userStyle = TextStyle(
      fontSize: 11, height: 1.25,
      fontWeight: FontWeight.w600,
      color: AppColors.textMid,
    );
    final permsText = tl('{0} صلاحية', [permsCount]);
    // مدخلات القياس تُلتقط بالبناء (النمط المحيط بتباعد حروف الثيم + سلّم خطّ الهاتف) — القياس أثناء التخطيط بلا context
    final fit = (base: DefaultTextStyle.of(context).style, scaler: MediaQuery.textScalerOf(context), dir: Directionality.of(context));
    final body = Padding(
      padding: const EdgeInsetsDirectional.only(
          start: 12, end: 4, top: 10, bottom: 10),
      child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // 3dp rail — نفس النمط بكارت المشتركين. مفعّل = teal، معطّل = رمادي.
              Container(
                width: 3,
                height: 36,
                decoration: BoxDecoration(
                  color: accentColor,
                  borderRadius: BorderRadius.circular(R.pill),
                ),
              ),
              const SizedBox(width: 12),
              // Small avatar 36dp (بدل 40 السابق) — ومعها نقطة «متّصل الآن»، ونقرها يفتح نشاطه
              GestureDetector(
                key: ValueKey('employee-avatar-${emp.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: onActivity,
                child: Tooltip(
                  message: presence == null ? display : tl('{0} — اضغط لنشاطه', [presence!.line()]),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: accentColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(R.card),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          display.characters.isEmpty ? '?' : display.characters.first,
                          style: AppType.buttonBold(color: accentColor),
                        ),
                      ),
                      if (presence != null && presence!.online)
                        PositionedDirectional(
                          bottom: -2,
                          end: -2,
                          child: PresenceDot(
                            key: ValueKey('employee-online-${emp.id}'),
                            online: true,
                            size: 11,
                            ring: AppColors.surface,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _nameRow(context, display, emp.isActive),
                    const SizedBox(height: 3),
                    // ١ ديسمبر (أضيق شاشة، بالأنماط الثلاثة): اليوزر والصلاحيّات بسطرٍ واحد حين يتّسع بالقياس (كما كان حرفاً)؛ وإلّا
                    // سطران — اليوزر كاملاً (يصغر ولا يُبتر) ثمّ الصلاحيّات — بدل «...ali.». الحاسبة عريضة: السطر الواحد كما كان.
                    // WidthSwitch لا LayoutBuilder: يُجيب الأبعاد الذاتيّة.
                    _metaLine(
                      desk: desk,
                      fits: (w) => _metaFits(fit, loginName, userStyle, permsText, w),
                      narrow: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FitLine(child: Text(loginName, style: userStyle, maxLines: 1, overflow: TextOverflow.ellipsis)),
                          const SizedBox(height: 2),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(LucideIcons.shield300, size: 10, color: AppColors.brand),
                              const SizedBox(width: 3),
                              Text(permsText, style: AppType.pillBold(color: AppColors.brand)),
                            ],
                          ),
                        ],
                      ),
                      wide: Row(
                      children: [
                        // مرنٌ: يُختصر «…» حين يضيق الصفّ (أربعة أزرار بعرض ٣٢٠) بدل أن يفيض
                        Flexible(
                          child: Text(
                            loginName,
                            style: userStyle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text('  ·  ',
                            style: AppType.muted()),
                        Icon(LucideIcons.shield300,
                            size: 10, color: AppColors.brand),
                        const SizedBox(width: 3),
                        Text(
                          permsText,
                          style: AppType.pillBold(color: AppColors.brand),
                        ),
                        // الحاسبة: الصفّ عريض — حاله الآن بجانب الصلاحيّات (الهاتف: نقطة صورته)
                        if (desk && presence != null) ...[
                          Text('  ·  ', style: AppType.muted()),
                          Flexible(
                            child: Text(
                              presence!.line(),
                              key: ValueKey('employee-presence-text-${emp.id}'),
                              style: AppType.pillBold(color: presence!.online ? AppColors.success : AppColors.textMid),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                        // الحاسبة: الصفّ عريض — تُكتب بجانب الصلاحيّات (الهاتف: نقطة زرّ الحساب)
                        if (desk && ledgerTip != null) ...[
                          Text('  ·  ', style: AppType.muted()),
                          Flexible(
                            child: Text(
                              ledgerTip,
                              key: ValueKey('employee-ledger-text-${emp.id}'),
                              style: AppType.pillBold(color: ledgerDot ?? AppColors.success),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ],
                    ),
                    ),
                    // ٨ نوفمبر — «موظّفٌ بأكثر من صفحة»
                    if (emp.linked != null) ...[
                      const SizedBox(height: 3),
                      Row(
                        key: ValueKey('employee-linked-${emp.id}'),
                        children: [
                          Icon(Icons.layers_outlined, size: 11, color: AppColors.brand),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              emp.isLinkedCopy
                                  ? tl('مضاف من صفحةٍ أخرى — يدخل باسمه نفسه')
                                  : tl('يعمل في {0} صفحات', [emp.linked!.pages]),
                              style: AppType.microBold(color: AppColors.brand),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                    // 2026-08-26: شارة قيد الـscope — الموظّف مقيَّد بمدير فرعي.
                    if (showScope && emp.isScoped) ...[
                      const SizedBox(height: 3),
                      // ٢ ديسمبر — «تابع لأكثر من مدير فرعي»: العدد والأسماء كلّها (تلتفّ ولا تُقصّ)
                      if (emp.scopeIds.length > 1)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Icon(LucideIcons.userCheck300, size: 10, color: AppColors.brandAccent),
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                tl('تابع لـ{0} مدراء: '
                                '{1}', [emp.scopeIds.length, [for (final id in emp.scopeIds) iso(emp.scopeNameOf(id))].join(tl('، '))]),
                                key: ValueKey('emp-scopes-${emp.id}'),
                                style: AppType.microBold(color: AppColors.brandAccent),
                              ),
                            ),
                          ],
                        )
                      else
                      Row(
                        children: [
                          Icon(LucideIcons.userCheck300,
                              size: 10, color: AppColors.brandAccent),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              // يوزر ايرث لنك فيه @ أصلاً (admin@najaf40) — لا @@
                              () {
                                final who = emp.scopeAdminUsername ?? emp.scopeAdminId ?? '';
                                return tl('مقيَّد بـ{0}', [who.contains('@') ? who : '@$who']);
                              }(),
                              style: AppType.microBold(color: AppColors.brandAccent),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              // Actions — flat icon buttons، بلا حواف.
              // 2026-08-26: زر نسخ اليوزر — يتوفّر لأي حساب مصادَق (بلا
              // perm gating لأن الـusername ليس بيانات حسّاسة).
              IconButton(
                  style: tightButtons,
                icon:
                    Icon(LucideIcons.copy300, color: AppColors.textMid, size: 15),
                onPressed: () => copyToClipboard(context, emp.linked?.loginUsername ?? emp.username,
                    label: tl('اسم المستخدم')),
                tooltip: tl('نسخ اسم المستخدم'),
                splashRadius: 18,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              ),
              if (onAccount != null)
                IconButton(
                  style: tightButtons,
                  key: ValueKey('employee-account-${emp.id}'),
                  icon: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(LucideIcons.handCoins300, color: AppColors.brand, size: 16),
                      if (ledgerDot != null)
                        PositionedDirectional(
                          top: -3,
                          end: -4,
                          child: Container(
                            key: ValueKey('employee-ledger-dot-${emp.id}'),
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: ledgerDot,
                              shape: BoxShape.circle,
                              border: Border.all(color: AppColors.surface, width: 1.5),
                            ),
                          ),
                        ),
                    ],
                  ),
                  onPressed: onAccount,
                  tooltip: ledgerTip == null ? tl('حساب الموظف') : tl('حساب الموظف — {0}', [ledgerTip]),
                  splashRadius: 18,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                ),
              if (onShowPassword != null)
                IconButton(
                  style: tightButtons,
                  icon: Icon(LucideIcons.keyRound300,
                      color: AppColors.brandAccent, size: 16),
                  onPressed: onShowPassword,
                  tooltip: tl('إظهار كلمة المرور'),
                  splashRadius: 18,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 32, minHeight: 32),
                ),
              if (onDelete != null)
                IconButton(
                  style: tightButtons,
                  icon: Icon(LucideIcons.trash2300,
                      color: AppColors.error, size: 15),
                  onPressed: onDelete,
                  tooltip: tl('حذف'),
                  splashRadius: 18,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 32, minHeight: 32),
                ),
            ],
          ),
        );
    if (desk) {
      // الحاسبة: صفٌّ ضمن بطاقة القسم المجمّعة بفاصلٍ رفيع (كما كان).
      return Material(
        color: AppColors.surface,
        child: InkWell(
          onTap: onTap,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: AppColors.border, width: 0.5),
              ),
            ),
            child: body,
          ),
        ),
      );
    }
    // الهاتف: بطاقةٌ مستقلّة لكلّ موظّفٍ كبطاقات المشتركين، مع إبقاء كثافة الصفّ.
    // (المالك ٢٧ أكتوبر — تجانس القوائم) وبهامش قائمة المشتركين نفسه (١٦ جانباً، ٦ بين البطاقات) — بلاه
    // التصقت البطاقات بحافّتي الشاشة وبالرأس (لقطة المالك ٢٨ أكتوبر: «الالتصاق… الهيدر والمحتوى»).
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.x6),
      child: Look.shadowed(radius: R.lg, child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(Look.radius(R.lg)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Look.radius(R.lg)),
              border: Border.all(color: AppColors.border),
            ),
            child: body,
          ),
        ),
      )),
    );
  }

  @Deprecated('unused — old badge helper')
  // ignore: unused_element
  Widget _badge({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return const SizedBox.shrink();
  }
}
