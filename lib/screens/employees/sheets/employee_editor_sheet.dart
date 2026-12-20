import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/el_managers_api.dart';
import '../../../api/employee_limits_api.dart';
import '../../../api/employees_api.dart';
import '../../../api/subscribers_api.dart';
import '../../../core/platform/store_policy.dart';
import '../../../core/util/bidi.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../services/active_company.dart';
import '../../../services/auth_storage.dart';
import '../../../services/permissions_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../core/widgets/app_sheet.dart';
import '../employee_account_screen.dart' show EmployeeLimitsFields;
import '../../../widgets/pay_discount_cap_fields.dart';
import '../../../services/quick_discount.dart';
import '../../../widgets/quick_discount_cap_field.dart';
import '../employee_ledger_widgets.dart' show EmployeeSalaryFields, EmployeeSalaryForm;
import '../employee_form_kit.dart';
import '../../../core/util/fit_hint.dart';
import '../../../core/widgets/fit_line.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// نفس المدير؟ (٢٣ نوفمبر) الخادم يحفظ قيد ساسٍ غير الأصليّ مؤهَّلاً بساس الصفحة («super-xwifi:15» — 4e46ed9) وقائمة «المدراء»
/// ترجعه عارياً («15») ⇒ المقارنة بالرقم المحلّيّ داخل الصفحة الواحدة، وإلّا ظهر المدير مرّتين وعُدّ اختياره «تغييراً». ايرث لنك
/// (`earthlink:<رقم>`) حرفاً، وnull و'' = بلا قيد.
bool sameScopeId(String? a, String? b) {
  final x = a ?? '';
  final y = b ?? '';
  if (x == y) return true;
  if (x.isEmpty || y.isEmpty || x.startsWith('earthlink:') || y.startsWith('earthlink:')) return false;
  return x.substring(x.lastIndexOf(':') + 1) == y.substring(y.lastIndexOf(':') + 1);
}

/// ٢ ديسمبر — «تابع لأكثر من مدير فرعي» (كالموقع): ما يُرسَل لقيد المدير. مديرٌ واحد (أو بلا قيد) بالحقل القديم كما كان حرفاً؛ أكثر من
/// واحد ⇒ القائمة كلّها (الأوّل به يدخل)، وقائمةٌ **كانت** أكثر من واحد تُرسَل قائمةً حين تتغيّر (ولو صارت واحداً أو [] = بلا قيد) —
/// الحقل القديم بالمدير نفسه يُبقي البقيّة عند الخادم. [original] مدراؤه المحفوظون ([Employee.scopeIds]). كلاهما null = لا تغيير.
@visibleForTesting
({String? scopeAdminId, List<String>? scopeAdminIds}) scopePayload({
  required bool isEdit,
  required List<String> chosen,
  List<String> original = const [],
}) {
  if (chosen.length > 1 || (isEdit && original.length > 1)) {
    var same = chosen.length == original.length;
    for (var i = 0; same && i < chosen.length; i++) {
      same = sameScopeId(chosen[i], original[i]);
    }
    return (scopeAdminId: null, scopeAdminIds: (!isEdit || !same) ? List<String>.unmodifiable(chosen) : null);
  }
  final first = chosen.isEmpty ? null : chosen.first;
  if (!isEdit) return (scopeAdminId: first, scopeAdminIds: null);
  final was = original.isEmpty ? null : original.first;
  return (scopeAdminId: sameScopeId(first, was) ? null : (first ?? ''), scopeAdminIds: null);
}

/// Sheet إنشاء/تعديل موظف. tab1 = معلومات، tab2 = صلاحيات. الـpresets
/// (3 افتراضية من backend: cashier/assistant_manager/viewer) تطبّق
/// مجموعة جاهزة بضغطة واحدة.
///
/// [isEarthlink]: المالك موزّع ايرث لنك — المحرّر يعرض صلاحيّات موظّفي
/// ايرث لنك وحدها بأدوارها الجاهزة، ولا قيد بمدير فرعي (شجرة ساس لا وجود
/// لها هناك)، ويقول تحت أيّ شركة سيعمل الموظف، وبعد الإنشاء يبقى مفتوحاً
/// على لوحة بيانات الدخول. [onCreated] يُستدعى لحظة الإنشاء عندها، فتُحدَّث
/// القائمة خلف اللوحة (قد تُغلق بالسحب فلا يرجع الشيت `true`).
///
/// [elScope] (٢٢ نوفمبر — المالك: «اضافة موظف لايرثلنك ليش مايظهر جوة ليا صفحه… نكدر نخلي تابع اله»): ايرث لنك وحدها (لا فايبر
/// اكس ولا الشركات المُضافة) — حقل «مقيَّد بمدير فرعي» كالساس، قائمته حسابات الموزّع التابعة («المدراء») والقيمة
/// `earthlink:<رقمه>`؛ الموظّف يعمل بجلسة ذلك الحساب ورصيده (الخادم 521d86b يتحقّق أنّه تابعٌ له ودخل النظام مرّة).
/// «ترتيب الصلاحيّات» (١٦ ديسمبر): المجموعات تبدأ مطويّةً بعدّاداتها. الاختبارات التي تنقر صفوف الصلاحيّات مباشرةً تفتحها كلّها
/// من الإعداد المشترك (pumpSim/visualSetUp) — والطيّ نفسه له اختباره.
@visibleForTesting
bool debugPermGroupsStartOpen = false;

/// «ديون منو يشوف» (١٦ ديسمبر — الخادم server/debtsScope.js): مفتاح «يرى كلّ الديون» في الكتالوج.
const String kDebtsAllKey = 'see.debts_all';

/// [staff]: موظّفو الصفحة — يُختار منهم من يرى ديونهم معه حين يُطفأ «يرى كلّ الديون» ([kDebtsAllKey]).
Future<bool?> showEmployeeEditorSheet(
  BuildContext context, {
  required PermissionsCatalog catalog,
  Employee? employee,
  bool isEarthlink = false,
  bool elScope = false,
  VoidCallback? onCreated,
  List<({int id, String label})> staff = const [],
}) {
  return showAppSheet<bool>(
    barrierColor: AppColors.scrim,
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _EmployeeEditorSheet(
      catalog: catalog,
      employee: employee,
      isEarthlink: isEarthlink,
      elScope: isEarthlink && elScope,
      onCreated: onCreated,
      staff: staff,
    ),
  );
}

/// ايرث لنك: الشركة التي يعمل تحتها موظّفو المالك ويوزره فيها.
///
/// الموظّف يُنشأ تحت معرّف الشركة التي دخلها المالك **الآن**
/// (`parent_admin_id`)، فالمرجع الشركة المفتوحة ([ActiveCompany]) — اسمها من
/// الدليل/«شركاتي» إن حُسم، وإلّا الاسم العامّ. [fallbackOwner] يوزر الجلسة
/// المخزَّن إن لم تعرفه الشركة المفتوحة.
({String company, String owner}) elWorkplace(
  ActiveCompanyInfo? info, {
  String fallbackOwner = '',
}) {
  final label = info?.label.trim() ?? '';
  final company = (info != null && info.resolved && label.isNotEmpty)
      ? label
      : tl('ايرث لنك (Earthlink)');
  final owner = info?.shownUsername.trim() ?? '';
  return (
    company: company,
    owner: owner.isNotEmpty ? owner : fallbackOwner.trim(),
  );
}

class _EmployeeEditorSheet extends StatefulWidget {
  const _EmployeeEditorSheet({
    required this.catalog,
    this.employee,
    this.isEarthlink = false,
    this.elScope = false,
    this.onCreated,
    this.staff = const [],
  });
  final PermissionsCatalog catalog;
  final Employee? employee;
  final bool isEarthlink;
  final bool elScope;
  final VoidCallback? onCreated;
  final List<({int id, String label})> staff;

  @override
  State<_EmployeeEditorSheet> createState() => _EmployeeEditorSheetState();
}

class _EmployeeEditorSheetState extends State<_EmployeeEditorSheet>
    with SingleTickerProviderStateMixin {
  late TabController _tab;
  late TextEditingController _userCtrl;
  late TextEditingController _fullNameCtrl;
  late TextEditingController _phoneCtrl;
  late TextEditingController _passCtrl;
  late bool _isActive;
  late Map<String, bool> _perms;
  bool _saving = false;

  /// «ديون منو يشوف» (١٦ ديسمبر — المالك: «يشوف فقط ديون الموظف، او ديون موظفين معينين، او الديون كلها ويا المدير»): من يرى
  /// ديونهم معه حين يُطفأ «يرى كلّ الديون». الخادم يتحقّق أنّهم من صفحتك ويحسب الحصّة بنفسه.
  late List<int> _debtsIds;
  late List<int> _debtsIdsBefore;

  /// يُعرض الاختيار: المفتاح في الكتالوج ومطفأ، و«يرى ديون المشتركين» قائم (وإلّا لا ديون أصلاً) — بمحرّر الساس (ايرث لنك والمُضافة
  /// لا تعرض «ما يراه الموظّف»).
  bool get _debtsPickerOn =>
      !_el &&
      widget.catalog.permissions.containsKey(kDebtsAllKey) &&
      _perms[kDebtsAllKey] == false &&
      _perms['see.debts'] != false;

  /// 2026-08-26: scope — يقيّد الموظّف بمدير فرعي محدَّد.
  /// null = يشاهد بيانات الأب كاملة (الافتراضي).
  String? _scopeAdminId;

  /// ٢ ديسمبر — مدراء آخرون بعد الأوّل ([_scopeAdminId] — به يدخل): يبدّل بينهم من «مدرائي» ويرى مشتركيهم معاً بـ«كل مدرائي».
  List<String> _scopeExtras = [];

  /// كلّ مدرائه بالترتيب كما سيُحفظ.
  List<String> get _chosenScopes => [
        if ((_scopeAdminId ?? '').isNotEmpty) _scopeAdminId!,
        if ((_scopeAdminId ?? '').isNotEmpty) ..._scopeExtras,
      ];

  /// خيارات الـdropdown (القيمة المُرسَلة + نصّها) — تُحمَّل في initState: مدراء الساس الفرعيّون، أو حسابات موزّع
  /// ايرث لنك التابعة (`earthlink:<رقمه>`). null = تُحمَّل، [] = لا حقل.
  List<({String value, String label})>? _scopeOptions;

  /// الحقل يُعرض ويُرسَل: الساس، وايرث لنك وحدها من مزوّدي «البرو».
  bool get _scopeOn => !_el || widget.elScope;

  /// رسالة الخطأ المعروضة بأعلى الـsheet. تنمسح عند بدء الكتابة في
  /// أي حقل عشان المستخدم ما يشوف خطأ قديم بعد ما يصحّح. لو null لا
  /// banner.
  String? _error;

  /// ايرث لنك: حقل اسم المستخدم يُركَّز عليه حين يُرفض الاسم (محجوز/غير صالح).
  final FocusNode _userFocus = FocusNode();

  /// «ترتيب الصلاحيّات» (١٦ ديسمبر): البحث، والمجموعات المفتوحة (مفاتيح [PermGroup.key]؛ '*' = كلّها).
  final TextEditingController _permSearch = TextEditingController();
  String _permQuery = '';
  final Set<String> _openGroups = {if (debugPermGroupsStartOpen) '*'};

  /// ايرث لنك: يوزر الجلسة المخزَّن — احتياط سطر «سيعمل الموظف على».
  String _storedOwnerUsername = '';

  /// ايرث لنك: الموظف الذي أُنشئ للتوّ. وجوده يقلب الشيت إلى لوحة بيانات
  /// الدخول بدل الإغلاق.
  ({String username, String password, String name})? _created;

  bool get _isEdit => widget.employee != null;
  bool get _el => widget.isEarthlink;

  // ── «حدود الموظّف» (٩ نوفمبر): المدير وحده يرى الحقول الثلاثة ويضبطها — الموظّف (ولو مَلَك employees.manage) لا يراها، والخادم
  //    يرفض غير المدير. تظهر حين يقول الخادم إنّ الميزة مفتوحة لصفحته؛ تُحفظ بعد حفظ الموظف (PUT /api/v2/employee-limits/:id). ──
  bool _limitsShown = false;
  EmployeeLimits _limitsBefore = const EmployeeLimits();
  final _debtCapCtrl = TextEditingController();
  final _cashCapCtrl = TextEditingController();
  final _profitCtrl = TextEditingController();

  Future<void> _loadLimits() async {
    if (PermissionsService.isEmployee) return;
    final me = await EmployeeLimitsApi.me();
    if (!mounted || me == null || me.isEmployee || !me.featureEnabled) return;
    final e = widget.employee;
    if (e != null) {
      final r = await EmployeeLimitsApi.get(e.id);
      if (!mounted) return;
      final l = r.data?.limits;
      if (l == null) return; // تعذّر ⇒ لا حقول (لا نكتب فوق قيمٍ لم نقرأها)
      _limitsBefore = l;
      _debtCapCtrl.text = EmployeeLimitsFields.initialText(l.debtCap);
      _cashCapCtrl.text = EmployeeLimitsFields.initialText(l.cashCap);
      _profitCtrl.text = EmployeeLimitsFields.initialText(l.profitPerOp);
    }
    setState(() => _limitsShown = true);
  }

  // ── «راتب الموظف» (١٣ نوفمبر — «حركات الموظف»): المدير وحده، وحين الميزة مفتوحة لصفحته. يُحفظ بعد حفظ الموظف والحدود
  //    (PUT /api/v2/employee-ledger/:id/salary)؛ لم تُقرأ قيمه ⇒ لا حقول ولا حفظ. ──
  final _salary = EmployeeSalaryForm();

  Future<void> _loadSalary() async {
    if (PermissionsService.isEmployee) return;
    final shown = await _salary.load(widget.employee?.id);
    if (mounted && shown) setState(() {});
  }

  // ── «تسديد بخصم» (٧ ديسمبر): سقف خصم الموظّف — المدير وحده وحين الميزة مفتوحة لصفحته؛ يُحفظ بعد الراتب
  //    (PUT /api/v2/employees/:id/pay-discount-cap)؛ لم تُقرأ قيمه ⇒ لا حقول ولا حفظ. ──
  final _pdCap = PayDiscountCapForm();

  Future<void> _loadPdCap() async {
    final shown = await _pdCap.load(widget.employee?.id, isManager: !PermissionsService.isEmployee);
    if (mounted && shown) setState(() {});
  }

  // ── «الخصم السريع» عند التفعيل (٢٠ ديسمبر): سقف خصم الموظّف — المدير وحده وحين يحمل الكتالوج صلاحيّته (الخادم يُظهرها حين تُفتح
  //    الميزة للحساب)؛ يُحفظ بعد سقف «تسديد بخصم» (PUT /api/v2/employees/:id/quick-discount-cap). ──
  final _qdCap = QuickDiscountCapForm();

  Future<void> _loadQdCap() async {
    final shown = await _qdCap.load(
      widget.employee?.id,
      isManager: !PermissionsService.isEmployee,
      featureOn: widget.catalog.permissions.containsKey(kQuickDiscountPerm),
    );
    if (mounted && shown) setState(() {});
  }

  /// يحفظ الحدود إن تغيّرت — null نجاح/لا تغيير، وإلّا رسالة الخادم.
  Future<String?> _saveLimits(int? employeeId) async {
    if (!_limitsShown || employeeId == null) return null;
    final want = EmployeeLimitsFields.read(_debtCapCtrl, _cashCapCtrl, _profitCtrl);
    if (want.sameAs(_limitsBefore)) return null;
    final r = await EmployeeLimitsApi.put(employeeId, want);
    if (r.ok) {
      _limitsBefore = want;
      return null;
    }
    return r.message ?? tl('تعذّر حفظ الحدود');
  }

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 2, vsync: this);
    final e = widget.employee;
    // نسخة صفحةٍ مضافة: اسم دخوله الأصليّ (للعرض — الاسم لا يُرسَل بالتعديل)
    _userCtrl = TextEditingController(text: e?.linked?.loginUsername ?? e?.username ?? '');
    _fullNameCtrl = TextEditingController(text: e?.fullName ?? '');
    _phoneCtrl = TextEditingController(text: e?.phone ?? '');
    _passCtrl = TextEditingController();
    _isActive = e?.isActive ?? true;
    _scopeAdminId = e?.scopeAdminId; // null = بدون قيد
    _scopeExtras = [...?e?.scopeIds.skip(1)];
    _perms = {
      ...widget.catalog.defaults,
      if (e != null) ...e.permissions,
    };
    _debtsIdsBefore = [...?e?.debtsScopeIds];
    _debtsIds = [..._debtsIdsBefore];
    if (_el) {
      // ايرث لنك/فايبر اكس/المُضافة: يوزر المالك احتياطاً لسطر «سيعمل الموظف على» إن لم تعرفه الشركة المفتوحة.
      // ايرث لنك وحدها (٢٢ نوفمبر): «مقيَّد بمدير فرعي» من حسابات الموزّع التابعة — تعذّرها ⇒ لا حقل (لا «تحميل» دائم).
      if (widget.elScope) {
        () async {
          List<({String value, String label})> opts = const [];
          try {
            final r = await ElManagersApi.list();
            if (r.enabled && r.message == null) {
              opts = [
                for (final m in r.rows)
                  if (m.index > 0 && m.name.trim().isNotEmpty)
                    (value: 'earthlink:${m.index}', label: m.name.trim()),
              ];
            }
          } catch (_) {/* لا حقل */}
          if (mounted) setState(() => _scopeOptions = opts);
        }();
      }
      if ((ActiveCompany.current?.shownUsername.trim() ?? '').isEmpty) {
        () async {
          try {
            final u = (await AuthStorage.readAdminUsername())?.trim() ?? '';
            if (mounted && u.isNotEmpty) {
              setState(() => _storedOwnerUsername = u);
            }
          } catch (_) {/* السطر يُعرض بلا يوزر */}
        }();
      }
    } else {
      // حمّل قائمة المدراء الفرعيّين للـdropdown (best-effort).
      () async {
        try {
          final list = await SubscribersApi.loadManagers();
          if (mounted && list != null) {
            setState(() => _scopeOptions = [
                  for (final m in list) (value: m.id.toString(), label: _managerLabel(m)),
                ]);
          }
        } catch (_) {/* fallback: hide dropdown */}
      }();
    }
    // مسح الـerror banner تلقائياً لما المستخدم يبدأ يصحّح أي حقل.
    void clearOnEdit() {
      if (_error != null) setState(() => _error = null);
    }

    // ايرث لنك: يُمسح عند تغيّر **النصّ** وحده. رفضُ الاسم (محجوز/غير صالح)
    // يركّز حقله آليّاً ([_showUsernameError])، ولوحة مفاتيح أندرويد تعلّم
    // الكلمة عندها (منطقة تركيب) فيُبلَّغ المستمع بلا أيّ كتابة — فكانت
    // رسالة الرفض تُمحى لحظة ظهورها.
    void listen(TextEditingController c) {
      if (!_el) {
        c.addListener(clearOnEdit);
        return;
      }
      var last = c.text;
      c.addListener(() {
        if (c.text == last) return;
        last = c.text;
        clearOnEdit();
      });
    }

    listen(_userCtrl);
    listen(_passCtrl);
    listen(_fullNameCtrl);
    listen(_phoneCtrl);
    _loadLimits();
    _loadSalary();
    _loadPdCap();
    _loadQdCap();
  }

  @override
  void dispose() {
    _tab.dispose();
    _userCtrl.dispose();
    _fullNameCtrl.dispose();
    _phoneCtrl.dispose();
    _passCtrl.dispose();
    _userFocus.dispose();
    _permSearch.dispose();
    _debtCapCtrl.dispose();
    _salary.dispose();
    _pdCap.dispose();
    _qdCap.dispose();
    _cashCapCtrl.dispose();
    _profitCtrl.dispose();
    super.dispose();
  }

  /// دورٌ جاهز من كتالوج الخادم: يضبط المفاتيح كلّها إلّا الفحصين وما عبر VPN والتنبيهات — تبقى كما هي ([PermPreset.applyTo]).
  void _applyPreset(PermPreset p) {
    setState(() => _perms = p.applyTo(_perms));
    showSheetSnack(context, tl('تم تطبيق {0}', [p.label]), isError: false);
  }

  /// ايرث لنك: الدور يضبط مفاتيح ايرث لنك كلّها (المدرجة تُفعَّل والباقي
  /// يُطفأ)، ثمّ يعدّل المالك ما يشاء.
  ///
  /// بلا إشعار: الشريحة نفسها تُملأ بعلامة ✓ ويتبدّل سطر الوصف تحتها —
  /// والإشعار يغطّي زرّ «حفظ» ثلاث ثوانٍ، والمعتاد «دورٌ ثمّ حفظ» مباشرةً
  /// فكانت أوّل ضغطةٍ على الحفظ تُغلق الإشعار لا تحفظ.
  /// ما لا يعرضه الكتالوج لا يُلمس — كان يُعَدّ في «الصلاحيات (N)» ولا يُرسَل.
  /// ولا [ElEmployeePerms.roleFreeKeys] (الفحصان وما عبر VPN والتنبيهات، ٩ نوفمبر): تُمنح فرادى، فالدور لا يُطفئ الفحص المفعّل افتراضاً.
  void _applyElPreset(ElPermPreset p) {
    setState(() {
      for (final k
          in ElEmployeePerms.offered(widget.catalog.permissions.keys)) {
        if (ElEmployeePerms.roleFreeKeys.contains(k)) continue;
        _perms[k] = p.keys.contains(k);
      }
    });
  }

  void _setAll(bool v) {
    setState(() {
      for (final k in _perms.keys) {
        _perms[k] = v;
      }
    });
  }

  /// يعرض الخطأ في الـbanner أعلى الـsheet ويرجع الـadmin للـtab
  /// المعلوم للحقل المتأثّر.
  void _showError(String msg, {int tabIndex = 0}) {
    setState(() => _error = msg);
    if (_tab.index != tabIndex) _tab.animateTo(tabIndex);
  }

  /// ايرث لنك: خطأٌ في اسم المستخدم — الرسالة ثمّ التركيز على الحقل بعد أن
  /// يستقرّ تبويب المعلومات (قد يكون الحفظ ضُغط من تبويب الصلاحيّات).
  void _showUsernameError(String msg) {
    final switching = _tab.index != 0;
    _showError(msg);
    Future<void>.delayed(
      switching ? kTabScrollDuration : Duration.zero,
      () {
        if (mounted && _created == null) _userFocus.requestFocus();
      },
    );
  }

  Future<void> _save() async {
    final username = _userCtrl.text.trim();
    if (username.isEmpty) {
      _showError(tl('اسم المستخدم مطلوب'));
      return;
    }
    if (_el) {
      // ايرث لنك: قواعد الخادم نفسها (createEmployee/updateEmployee) تُفحص
      // قبل الإرسال برسالةٍ أوضح من رفضه.
      if (!_isEdit &&
          !RegExp(r'^[a-z0-9._@-]{3,100}$').hasMatch(username.toLowerCase())) {
        _showUsernameError(
            tl('اسم المستخدم: ٣ أحرف على الأقل — حروف إنجليزيّة وأرقام و . _ - @ فقط'));
        return;
      }
      final pass = _passCtrl.text;
      if ((!_isEdit || pass.isNotEmpty) && pass.length < 6) {
        _showError(tl('كلمة المرور ٦ أحرف على الأقل'));
        return;
      }
    } else if (!_isEdit && _passCtrl.text.length < 4) {
      _showError(tl('كلمة المرور ٤ أحرف على الأقل'));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    // ايرث لنك/فايبر اكس/الشركات المُضافة: المحرّر يعرض مفاتيح موظّفيها وحدها، فما سواها لا يُرسَل (٩ نوفمبر): الخادم يكتبه
    // false — لا يُمنح ما لم يره المالك — إلّا ما يُبقيه على المحفوظ/الافتراضيّ (الفحصان المفعّلان افتراضاً…).
    // غير ايرث لنك: مفاتيح الكتالوج المعروض وحدها — مفتاحٌ مخفيّ عنه (المساعد
    // الذكي قبل تفعيله) لا يُرسَل، فيُبقي الخادم قيمته المحفوظة.
    final perms = _el
        ? ElEmployeePerms.outgoing(widget.catalog.permissions.keys, _perms)
        : {
            for (final e in _perms.entries)
              if (widget.catalog.permissions.containsKey(e.key)) e.key: e.value,
          };
    // «ديون منو يشوف»: المختارون حين «يرى كلّ الديون» مطفأ — بالإنشاء إن اختير أحد، وبالتعديل إن تغيّروا (null = لا يُرسل).
    List<int>? debtsIds;
    if (!_el && widget.catalog.permissions.containsKey(kDebtsAllKey) && _perms[kDebtsAllKey] == false) {
      final same = _debtsIds.length == _debtsIdsBefore.length && _debtsIds.every(_debtsIdsBefore.contains);
      if (_isEdit ? !same : _debtsIds.isNotEmpty) debtsIds = [..._debtsIds];
    }
    // مطلب 2026-06-11: الـrecords في Dart لا تُكسر cast عبر dynamic،
    // فنحلّ كل فرع بنفسه ونستخرج ok/message محلياً.
    bool ok;
    String? message;
    int? status;
    String? createdUsername;
    int? savedId = widget.employee?.id;
    if (_isEdit) {
      // scopeAdminId ثلاثيّ: null (لا تغيير)، '' (مسح)، id (تحديد).
      // نستفسر: هل الـscope تغيّر عن الأصلي؟
      // فايبر اكس والمُضافة: لا قيد بمدير فرعي — لا يُرسَل الحقل؛ ايرث لنك منذ ٢٢ نوفمبر كالساس.
      // نفس المدير بصيغتين (المحفوظ مؤهَّل والقائمة عارية) ليس تغييراً — sameScopeId. ٢ ديسمبر: والقائمة لأكثر من مدير ([scopePayload]).
      final scope = _scopeOn
          ? scopePayload(isEdit: true, chosen: _chosenScopes, original: widget.employee!.scopeIds)
          : (scopeAdminId: null, scopeAdminIds: null);
      final r = await EmployeesApi.update(
        id: widget.employee!.id,
        fullName: _fullNameCtrl.text.trim(),
        phone: _phoneCtrl.text.trim(),
        password: _passCtrl.text.isEmpty ? null : _passCtrl.text,
        isActive: _isActive,
        permissions: perms,
        permsShownOnly: _el,
        scopeAdminId: scope.scopeAdminId, // null = لا تغيير، '' = مسح
        scopeAdminIds: scope.scopeAdminIds,
        debtsScopeIds: debtsIds,
      );
      ok = r.ok;
      message = r.message;
    } else {
      final r = await EmployeesApi.create(
        username: username,
        password: _passCtrl.text,
        fullName: _fullNameCtrl.text.trim().isEmpty
            ? null
            : _fullNameCtrl.text.trim(),
        phone: _phoneCtrl.text.trim().isEmpty ? null : _phoneCtrl.text.trim(),
        isActive: _isActive,
        permissions: perms,
        permsShownOnly: _el,
        scopeAdminId: _scopeOn ? scopePayload(isEdit: false, chosen: _chosenScopes).scopeAdminId : null,
        scopeAdminIds: _scopeOn ? scopePayload(isEdit: false, chosen: _chosenScopes).scopeAdminIds : null,
        debtsScopeIds: debtsIds,
      );
      ok = r.ok;
      message = r.message;
      status = r.status;
      createdUsername = r.employee?.username;
      savedId = r.employee?.id;
    }
    // الحدود ثمّ الراتب بعد حفظ الموظف (المدير وحده) — فشلهما لا يلغي حفظه: يُقال صراحةً.
    final limitsOnlyError = ok ? await _saveLimits(savedId) : null;
    final salaryError = ok ? await _salary.save(savedId) : null;
    final pdCapError = ok ? await _pdCap.save(savedId) : null;
    final qdCapError = ok ? await _qdCap.save(savedId) : null;
    final limitsError = [
      if (limitsOnlyError != null) tl('الحدود: {0}', [limitsOnlyError]),
      if (salaryError != null) tl('الراتب: {0}', [salaryError]),
      if (pdCapError != null) tl('سقف الخصم: {0}', [pdCapError]),
      if (qdCapError != null) tl('سقف الخصم السريع: {0}', [qdCapError]),
    ].join(' · ');
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok && limitsError.isNotEmpty && _isEdit) {
      _showError(tl('حُفظ الموظف، لكن تعذّر حفظ {0}', [limitsError]));
      return;
    }
    if (ok && limitsError.isNotEmpty) _snack(tl('حُفظ الموظف، لكن تعذّر حفظ {0}', [limitsError]), warn: true);
    if (ok) {
      if (_el && !_isEdit) {
        // ايرث لنك: لوحة بيانات الدخول بدل الإغلاق، والقائمة تُحدَّث خلفها.
        // اليوزر كما حفظه الخادم (يصغّر الحروف) — به يدخل الموظف.
        final saved = createdUsername?.trim() ?? '';
        widget.onCreated?.call();
        FocusScope.of(context).unfocus();
        setState(() => _created = (
              username: saved.isNotEmpty ? saved : username.toLowerCase(),
              password: _passCtrl.text,
              name: _fullNameCtrl.text.trim(),
            ));
        return;
      }
      _snack(_isEdit ? tl('تم حفظ التعديلات') : tl('تم إنشاء الموظف'));
      Navigator.of(context).pop(true);
    } else if (_el &&
        !_isEdit &&
        (status == 409 || (message ?? '').contains('محجوز'))) {
      // الأسماء فريدةٌ على مستوى النظام كلّه، لا عند المالك وحده — فقد
      // يكون الاسم لموظّف شركةٍ أخرى لا يراه.
      _showUsernameError(tl('اسم المستخدم «{0}» محجوز — '
          'أسماء الموظفين فريدة على مستوى النظام كلّه، اختر اسماً آخر', [username.toLowerCase()]));
    } else {
      // آيفون: حدّ الموظّفين بلا «رقِّ باقتك لإضافة المزيد».
      _showError(StorePolicy.storeSafe(message ?? tl('فشل الحفظ')));
    }
  }

  void _snack(String msg, {bool warn = false}) {
    // 2026-08-25 (bug fix): كان isError مُثبَّت true دائماً حتى للنجاح
    // ("تم حفظ التعديلات" كان يظهر بأحمر). الآن يحترم warn.
    showSheetSnack(context, msg, isError: warn);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final created = _created;
    if (created != null) return _elCreatedSheet(created);
    // بلا «المساعد الذكي» في الحالين — كبلاطة القائمة ([Employee.activePermsCount]).
    final activeCount = _el
        ? ElEmployeePerms.activeCount(_perms)
        : _perms.entries
            .where((e) => e.value && e.key != ElEmployeePerms.assistantKey)
            .length;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: _isEdit ? LucideIcons.userCog300 : LucideIcons.userPlus300,
        title: _isEdit ? tl('تعديل موظف') : tl('موظف جديد'),
        subtitle: '',
        onClose: _saving ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _saving ? tl('جارٍ الحفظ...') : tl('حفظ'),
        icon: LucideIcons.save300,
        color: AppColors.brandAccent,
        busy: _saving,
        onPressed: _save,
      ),
      maxHeightFactor: 0.95,
      scrollable: false,
      bodyPadding: EdgeInsets.zero,
      body: Column(
        children: [
          if (_error != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, 0),
              padding:
                  const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.dangerSoftBg,
                borderRadius: BorderRadius.circular(R.md),
                border: Border.all(color: AppColors.dangerSoftBorder),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(LucideIcons.circleAlert300,
                      size: 14, color: AppColors.error),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _error!,
                      style: AppType.bodyBold(color: AppColors.error),
                    ),
                  ),
                  InkWell(
                    onTap: () => setState(() => _error = null),
                    borderRadius: BorderRadius.circular(R.pill),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child:
                          Icon(LucideIcons.x300, size: 14, color: AppColors.error),
                    ),
                  ),
                ],
              ),
            ),
          // ⚠️ `TabBar` سقط عند نقل الشيت إلى القوقعة: بقي `TabBarView`
          // و`TabController` بلا أيّ مبدّل ظاهر، فلا سبيل للوصول إلى
          // تبويب الصلاحيات إلّا برمجيّاً عند فشل التحقّق (سطر 128).
          Padding(
            padding: const EdgeInsets.fromLTRB(Sp.xl, 0, Sp.xl, Sp.md),
            child: AnimatedBuilder(
              animation: _tab,
              builder: (_, __) => SheetSegmented(
                labels: [tl('المعلومات'), tl('الصلاحيات ({0})', [activeCount])],
                icons: const [LucideIcons.userCog300, LucideIcons.shieldCheck300],
                selectedIndex: _tab.index,
                onSelect: (i) => _tab.animateTo(i),
              ),
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tab,
              children: [
                _infoTab(),
                _permsTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
      children: [
        // ايرث لنك: تحت أيّ شركة سيعمل الموظف — الشركة المفتوحة الآن.
        if (_el) ...[
          _elCompanyBanner(),
          const SizedBox(height: Sp.md),
        ],
        _field(
          ctrl: _userCtrl,
          hint:
              _isEdit ? _userCtrl.text : tl('اسم المستخدم — يستعمله الموظف للدخول'),
          fitHint: !_isEdit,
          icon: LucideIcons.atSign300,
          enabled: !_isEdit, // username غير قابل للتعديل بعد الإنشاء
          focusNode: _el ? _userFocus : null,
          // ايرث لنك: اسم دخولٍ لا كلمة — التصحيح التلقائيّ يبدّل الكلمة قبل
          // «.» أو «_» فيُنشأ الموظف باسمٍ غير الذي كتبه المالك.
          plainLogin: _el && !_isEdit,
          // ايرث لنك: ما يقبله الخادم وحده، وبالحروف الصغيرة التي يحفظها —
          // فيرى المالك الاسم كما سيكتبه الموظف عند الدخول.
          formatters: _el && !_isEdit
              ? [
                  FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9._@-]')),
                  TextInputFormatter.withFunction((_, v) =>
                      v.copyWith(text: v.text.toLowerCase())),
                ]
              : null,
        ),
        if (_el && !_isEdit)
          _fieldNote(tl('حروف إنجليزيّة وأرقام و . _ - @ — '
              'الاسم فريد على مستوى النظام كلّه')),
        const SizedBox(height: Sp.md),
        // ٨ نوفمبر — «موظّفٌ بأكثر من صفحة»: نسخة صفحةٍ مضافة يدخل صاحبها باسمه وكلمة مروره في صفحته الأصليّة — لا كلمة مرورٍ هنا
        if (widget.employee?.isLinkedCopy ?? false)
          _fieldNote(tl('يدخل باسمه ({0}) وكلمة مروره '
              'في صفحته الأصليّة — غيّرها هناك', [widget.employee!.linked!.loginUsername ?? widget.employee!.username]))
        else
        _field(
          ctrl: _passCtrl,
          hint: _isEdit
              ? tl('كلمة مرور جديدة (اتركها فارغة لإبقائها)')
              : _el
                  ? tl('كلمة المرور (6 أحرف على الأقل)')
                  : tl('كلمة المرور (4 أحرف على الأقل)'),
          icon: LucideIcons.key300,
          obscure: true,
        ),
        const SizedBox(height: Sp.md),
        _field(
          ctrl: _fullNameCtrl,
          hint: tl('الاسم الكامل'),
          icon: LucideIcons.user300,
        ),
        const SizedBox(height: Sp.md),
        _field(
          ctrl: _phoneCtrl,
          hint: tl('الهاتف'),
          icon: LucideIcons.phone300,
          keyboard: TextInputType.phone,
          formatters: [FilteringTextInputFormatter.digitsOnly],
        ),
        const SizedBox(height: Sp.md),
        // 2026-08-26: قيد الـscope — الموظّف مقيَّد بمدير فرعي؟
        // ايرث لنك (٢٢ نوفمبر): حسابات الموزّع التابعة؛ فايبر اكس والمُضافة: لا مدراء فرعيّون — لا يُعرض.
        if (_scopeOn) ...[
          _scopePicker(),
          const SizedBox(height: Sp.md),
        ],
        // يلفّه Material شفّاف ليجد ListTile سطحه المادّيّ — يُسكِت خطأ
        // «ListTile background color or ink splashes may be invisible»
        // (SwitchListTile داخل سطح DesignSheet الملوّن). شفّافٌ ⇒ لا تغيير
        // في المظهر لمحرّري ايرث لنك وSAS4 معاً.
        Material(
          type: MaterialType.transparency,
          child: SwitchListTile(
            value: _isActive,
            onChanged: (v) => setState(() => _isActive = v),
            title: Text(tl('الحساب مفعّل'),
                style: AppType.label(color: AppColors.textHi)
                    .copyWith(fontWeight: FontWeight.w700)),
            subtitle: Text(
              _isActive
                  ? tl('يستطيع تسجيل الدخول وتنفيذ الصلاحيات الممنوحة')
                  : tl('لا يستطيع الموظّف تسجيل الدخول حاليّاً'),
              style: AppType.muted().copyWith(fontSize: 11),
            ),
            contentPadding: EdgeInsets.zero,
            activeThumbColor: AppColors.brand,
          ),
        ),
        // ١٤ نوفمبر (المالك: «تصميم تعبان مال الايرادات والنقود بالموظفين حسّنه»): القسمان بطاقتان برأسٍ ملوّن وحقولٍ بصناديق ظاهرة
        // (employee_form_kit.dart) — كانا عنواناً ونصّاً عارياً.
        if (_limitsShown) ...[
          const SizedBox(height: Sp.lg),
          EmpFormSection(
            icon: LucideIcons.shieldCheck300,
            tone: EmpTone.profit,
            title: tl('حدود الموظف'),
            titleKey: const ValueKey('emp-limits-section'),
            subtitle: tl('سقف دينه ونقده، وربحه عن كلّ عمليّة'),
            child: EmployeeLimitsFields(
              debtCtrl: _debtCapCtrl,
              cashCtrl: _cashCapCtrl,
              profitCtrl: _profitCtrl,
              onChanged: () {
                if (_error != null) setState(() => _error = null);
              },
            ),
          ),
        ],
        if (_salary.shown) ...[
          const SizedBox(height: Sp.md),
          EmpFormSection(
            icon: LucideIcons.calendarClock300,
            tone: EmpTone.time,
            title: tl('راتب الموظف'),
            titleKey: const ValueKey('emp-salary-section'),
            subtitle: tl('ثابت أو عمولة أو الاثنان — تصرفه أنت'),
            child: EmployeeSalaryFields(
              form: _salary,
              onChanged: () => setState(() => _error = null),
            ),
          ),
        ],
        if (_pdCap.shown) ...[
          const SizedBox(height: Sp.md),
          EmpFormSection(
            icon: LucideIcons.tag300,
            tone: EmpTone.debt,
            title: tl('سقف الخصم على التسديد'),
            titleKey: const ValueKey('emp-paydisc-section'),
            subtitle: tl('أقصى خصمٍ بالعمليّة ونسبته من الدين'),
            child: PayDiscountCapFields(
              form: _pdCap,
              onChanged: () => setState(() => _error = null),
            ),
          ),
        ],
        if (_qdCap.shown) ...[
          const SizedBox(height: Sp.md),
          EmpFormSection(
            icon: LucideIcons.tag300,
            tone: EmpTone.debt,
            title: tl('سقف الخصم السريع عند التفعيل'),
            titleKey: const ValueKey('emp-quickdisc-section'),
            subtitle: tl('أقصى خصمٍ سريع بالعمليّة'),
            child: QuickDiscountCapField(
              form: _qdCap,
              onChanged: () => setState(() => _error = null),
            ),
          ),
        ],
      ],
    );
  }

  /// سطر شرحٍ خافت تحت حقل.
  Widget _fieldNote(String text) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 4, top: 5),
      child: Text(text, style: AppType.micro(color: AppColors.textLow)),
    );
  }

  /// ايرث لنك: «سيعمل الموظف على: <الشركة> · <يوزر المالك>». يتبع الشركة
  /// المفتوحة حيّاً (قد يُحسم اسمها من الدليل والشيت مفتوح).
  Widget _elCompanyBanner() {
    return ValueListenableBuilder<ActiveCompanyInfo?>(
      valueListenable: ActiveCompany.listenable,
      builder: (context, info, _) {
        final w = elWorkplace(info, fallbackOwner: _storedOwnerUsername);
        final fg = AppColors.brandOnSoft;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.brandSoftBg,
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: AppColors.brandSoftBorder),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(LucideIcons.building2300, size: 15, color: fg),
              ),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // كلّ مقطعٍ معزولٌ اتّجاهيّاً: اسمٌ عربيّ بجانب يوزرٍ
                    // لاتينيّ يتفكّك ترتيبه بلا عزل (core/util/bidi.dart).
                    Text.rich(TextSpan(children: [
                      TextSpan(
                        text: tl('سيعمل الموظف على: '),
                        style: AppType.body(color: fg),
                      ),
                      TextSpan(
                        text: iso(w.company),
                        style: AppType.bodyBold(color: fg),
                      ),
                      if (w.owner.isNotEmpty) ...[
                        TextSpan(text: ' · ', style: AppType.body(color: fg)),
                        TextSpan(
                          text: iso(w.owner),
                          style: AppType.bodyStrong(color: fg),
                        ),
                      ],
                    ])),
                    const SizedBox(height: 2),
                    Text(
                      tl('يتبع الشركة المفتوحة الآن — لموظفٍ في شركةٍ أخرى ادخلها أوّلاً'),
                      style: AppType.micro(color: AppColors.textMid),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _permsTab() {
    if (_el) return _elPermsTab();
    final presets = widget.catalog.presets.values.toList();
    final byCat = widget.catalog.permsByCategory;
    final cats = widget.catalog.categories;
    // «ترتيب الصلاحيّات» (١٦ ديسمبر): تُبنى كلّها (بالعشرات، والمجموعات مطويّةٌ غالباً) — كانت ListView كسولة، فالصفّ البعيد لا يُبنى حتى
    // يُمرَّر إليه (والبحث والعدّادات تحتاجها كلّها)
    return SingleChildScrollView(
      key: const ValueKey('emp-perms-list'),
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Presets
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            tl('أدوار جاهزة'),
            style: AppType.muted(color: AppColors.textMid).copyWith(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
            ),
          ),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final p in presets)
              _PresetChip(
                preset: p,
                onTap: () => _applyPreset(p),
              ),
            _ActionChip(
              icon: LucideIcons.checkCheck300,
              label: tl('تفعيل الكل'),
              onTap: () => _setAll(true),
              color: AppColors.brand,
            ),
            _ActionChip(
              icon: LucideIcons.eraser300,
              label: tl('إلغاء الكل'),
              onTap: () => _setAll(false),
              color: AppColors.error,
            ),
          ],
        ),
        const SizedBox(height: Sp.lg),
        // الصلاحيات: مجموعاتٌ تُطوى وتُفتح، وبحثٌ فوقها (١٦ ديسمبر)
        ..._permSections(byCat, cats, hintOf: (p) => p.hint),
      ],
      ),
    );
  }

  /// ايرث لنك: مفاتيح موظّفي ايرث لنك وحدها ([ElEmployeePerms]) بفئاتها
  /// وتسمياتها من الكتالوج، وأدوارها الجاهزة أعلاها. «تفعيل الكل» لا يُعرض:
  /// «موظّف عام» هو نفسه.
  Widget _elPermsTab() {
    final byCat =
        widget.catalog.permsByCategoryWhere(ElEmployeePerms.keys.contains);
    final cats = widget.catalog.categories;
    final current = ElEmployeePerms.matching(_perms,
        catalogKeys: widget.catalog.permissions.keys);
    final none = ElEmployeePerms.activeCount(_perms) == 0;
    return SingleChildScrollView(
      key: const ValueKey('emp-perms-list'),
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            tl('أدوار جاهزة'),
            style: AppType.muted(color: AppColors.textMid).copyWith(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
            ),
          ),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final p in ElEmployeePerms.presets)
              _ElPresetChip(
                label: p.label,
                icon: switch (p.id) {
                  'general' => LucideIcons.briefcase300,
                  'collect' => LucideIcons.handCoins300,
                  _ => LucideIcons.eye300,
                },
                selected: p.id == current?.id,
                onTap: () => _applyElPreset(p),
              ),
            _ActionChip(
              icon: LucideIcons.eraser300,
              label: tl('إلغاء الكل'),
              onTap: () => _setAll(false),
              color: AppColors.error,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          current != null
              ? ElEmployeePerms.captionFor(current, _perms, catalogKeys: widget.catalog.permissions.keys)
              : (none
                  ? tl('بلا صلاحيّات — لن يرى الموظف شيئاً بعد الدخول')
                  : tl('مخصّص — عدّلت الصلاحيّات يدويّاً')),
          style: AppType.muted(color: none ? AppColors.error : AppColors.textMid),
        ),
        const SizedBox(height: Sp.lg),
        ..._permSections(byCat, cats, hintOf: (p) => ElEmployeePerms.hintFor(p.key) ?? p.hint),
        _elOwnerOnlyNote(),
      ],
      ),
    );
  }

  /// ايرث لنك: ما لا يُمنح لموظّفٍ أصلاً (لا مفتاح له) — كي لا يبحث المالك عنه.
  Widget _elOwnerOnlyNote() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(LucideIcons.lock300, size: 14, color: AppColors.textMid),
          ),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              tl('تبقى لك وحدك ولا تُمنح لموظّف: كشف الإيداع وكلمة مروره، '
              'إلغاء التسوية، وإدارة الموظفين. وشحن رصيد المدراء تمنحه وحده — بكلمة الإيداع المحفوظة.'),
              style: AppType.body(color: AppColors.textMid),
            ),
          ),
        ],
      ),
    );
  }

  /// نصٌّ للبحث: بلا تشكيلٍ ولا همزاتٍ على الألف، والتاء المربوطة هاءً، والألف المقصورة ياءً.
  static String _norm(String v) => v
      .toLowerCase()
      .replaceAll(RegExp('[\u064B-\u0652\u0640]'), '')
      .replaceAll(RegExp('[أإآ]'), 'ا')
      .replaceAll('ة', 'ه')
      .replaceAll('ى', 'ي');

  static IconData _groupIcon(String name) => switch (name) {
        'Users' => LucideIcons.users300,
        'BarChart3' => LucideIcons.chartColumn300,
        'MessageCircle' => LucideIcons.messageCircle300,
        'Router' => LucideIcons.router300,
        'Settings' => LucideIcons.settings300,
        _ => LucideIcons.folder300,
      };

  /// الفئات داخل مجموعاتها (ترتيب المجموعات من الخادم، وفئةٌ بلا مجموعة ⇒ الأخيرة)، وبحثٌ يفتح ما يطابق وحده.
  List<Widget> _permSections(Map<String, List<PermissionDef>> byCat, Map<String, PermCategory> cats,
      {required String? Function(PermissionDef p) hintOf}) {
    final groups = widget.catalog.groups;
    final q = _norm(_permQuery.trim());
    bool match(PermissionDef p) =>
        q.isEmpty || _norm(p.label).contains(q) || _norm(hintOf(p) ?? '').contains(q) || _norm(cats[p.category]?.label ?? '').contains(q);
    final placed = <String>{};
    final sections = <({PermGroup group, List<MapEntry<String, List<PermissionDef>>> cats})>[];
    for (var i = 0; i < groups.length; i++) {
      final g = groups[i];
      final mine = <MapEntry<String, List<PermissionDef>>>[];
      for (final c in g.categories) {
        final defs = byCat[c];
        if (defs == null || placed.contains(c)) continue;
        placed.add(c);
        mine.add(MapEntry(c, defs));
      }
      // فئةٌ لا تذكرها مجموعة ⇒ الأخيرة (لا تضيع صلاحيّةٌ من المحرّر)
      if (i == groups.length - 1) {
        for (final e in byCat.entries) {
          if (placed.add(e.key)) mine.add(e);
        }
      }
      if (mine.isNotEmpty) sections.add((group: g, cats: mine));
    }
    final out = <Widget>[
      TextField(
        key: const ValueKey('emp-perm-search'),
        controller: _permSearch,
        onChanged: (v) => setState(() => _permQuery = v),
        style: AppType.body(color: AppColors.textHi),
        decoration: InputDecoration(
          isDense: true,
          prefixIcon: const Icon(LucideIcons.search300, size: 18),
          suffixIcon: _permQuery.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(LucideIcons.x300, size: 16),
                  onPressed: () => setState(() {
                    _permSearch.clear();
                    _permQuery = '';
                  }),
                ),
          hintText: tl('ابحث عن صلاحيّة…'),
          border: const OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: Sp.md),
    ];
    var any = false;
    for (final sec in sections) {
      final all = [for (final e in sec.cats) ...e.value];
      final hits = [for (final e in sec.cats) MapEntry(e.key, e.value.where(match).toList())].where((e) => e.value.isNotEmpty).toList();
      if (q.isNotEmpty && hits.isEmpty) continue;
      any = true;
      final open = q.isNotEmpty || _openGroups.contains('*') || _openGroups.contains(sec.group.key);
      out.add(_groupHeader(sec.group, all, open));
      if (open) {
        for (final e in hits) {
          out.add(_categoryHeader(cats[e.key]?.label ?? tl('أخرى'), e.value));
          for (final p in e.value) {
            out.add(_permRow(p, hint: hintOf(p)));
          }
          out.add(const SizedBox(height: Sp.sm));
        }
      }
      out.add(const SizedBox(height: Sp.sm));
    }
    if (!any) {
      out.add(Padding(
        key: const ValueKey('emp-perm-search-none'),
        padding: const EdgeInsets.symmetric(vertical: Sp.lg),
        child: Text(tl('لا صلاحيّة بهذا الاسم'), textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
      ));
    }
    return out;
  }

  /// رأس مجموعة: أيقونتها واسمها و«مفعّلة من الكلّ»، وعلامة ما فُعّل من «حسّاسة» — نقرةٌ تطويها أو تفتحها.
  Widget _groupHeader(PermGroup g, List<PermissionDef> perms, bool open) {
    final on = perms.where((p) => _perms[p.key] == true).length;
    final sensOn = perms.where((p) => _perms[p.key] == true && widget.catalog.sensitive.contains(p.key)).length;
    return Material(
      key: ValueKey('emp-perm-group-${g.key}'),
      color: AppColors.surfaceSunken,
      borderRadius: BorderRadius.circular(R.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.md),
        onTap: _permQuery.trim().isNotEmpty
            ? null
            : () => setState(() {
                  if (_openGroups.contains('*')) {
                    _openGroups
                      ..remove('*')
                      ..addAll([for (final x in widget.catalog.groups) x.key])
                      ..remove(g.key);
                  } else if (!_openGroups.remove(g.key)) {
                    _openGroups.add(g.key);
                  }
                }),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
          child: Row(
            children: [
              Icon(_groupIcon(g.icon), size: 18, color: on > 0 ? AppColors.brand : AppColors.textMid),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(g.label, maxLines: 2, style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
                    Text(
                      sensOn > 0 ? tl('{0} مفعّلة من {1} — منها {2} حسّاسة', [on, perms.length, sensOn]) : tl('{0} مفعّلة من {1}', [on, perms.length]),
                      key: ValueKey('emp-perm-group-count-${g.key}'),
                      maxLines: 2,
                      style: AppType.muted(color: sensOn > 0 ? AppColors.warning : AppColors.textMid),
                    ),
                  ],
                ),
              ),
              Icon(open ? LucideIcons.chevronUp300 : LucideIcons.chevronDown300, size: 18, color: AppColors.textMid),
            ],
          ),
        ),
      ),
    );
  }

  Widget _categoryHeader(String label, List<PermissionDef> perms) {
    final activeInCat = perms.where((p) => _perms[p.key] == true).length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4, top: 4),
      child: Row(
        children: [
          Icon(LucideIcons.folder300, size: 12, color: AppColors.textMid),
          const SizedBox(width: 4),
          Text(
            label,
            style: AppType.label(color: AppColors.textHi)
                .copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: AppColors.surfaceInput,
              borderRadius: BorderRadius.circular(R.pill),
            ),
            child: Text(
              '$activeInCat / ${perms.length}',
              style: AppType.muted(color: AppColors.textMid).copyWith(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// «ديون منو يشوف» (١٦ ديسمبر): تحت «يرى كلّ الديون» حين يُطفأ — من يرى ديونهم معه من موظّفي صفحتك. بلا اختيار = ديونه وحده.
  /// الأسماء كاملةً تلتفّ ولا تُقصّ (٣٢٠ بكسل).
  Widget _debtsScopePicker() {
    final staff = [for (final s in widget.staff) if (s.id != widget.employee?.id) s];
    final chosen = _debtsIds.toSet();
    return Container(
      key: const ValueKey('emp-debts-scope-picker'),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surfaceInput,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tl('يرى معه ديون هؤلاء الموظّفين'),
            style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 2),
          Text(
            tl('بلا اختيار: يرى الديون التي سجّلها هو وحده — ولا يرى ديونك أنت.'),
            style: AppType.micro(color: AppColors.textMid),
          ),
          const SizedBox(height: 8),
          if (staff.isEmpty)
            Text(tl('لا موظّفين آخرين في صفحتك.'), style: AppType.micro(color: AppColors.textMid))
          else
            LayoutBuilder(
              builder: (context, c) => Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final s in staff)
                    _DebtsStaffChip(
                      key: ValueKey('emp-debts-scope-${s.id}'),
                      label: s.label,
                      selected: chosen.contains(s.id),
                      maxWidth: c.maxWidth,
                      onTap: () => setState(() {
                        if (!_debtsIds.remove(s.id)) _debtsIds.add(s.id);
                      }),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// [hint]: ايرث لنك — ما يشمله المفتاح هناك ولا تقوله تسميته.
  Widget _permRow(PermissionDef p, {String? hint}) {
    final row = _permRowTile(p, hint: hint);
    if (p.key == kDebtsAllKey && _debtsPickerOn) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [row, _debtsScopePicker()]);
    }
    return row;
  }

  Widget _permRowTile(PermissionDef p, {String? hint}) {
    final value = _perms[p.key] == true;
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 4),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.border),
      )),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: Sp.x6,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      p.label,
                      style: AppType.label(color: AppColors.textHi)
                          .copyWith(fontSize: 12.5),
                    ),
                    if (widget.catalog.sensitive.contains(p.key))
                      Container(
                        key: ValueKey('emp-perm-sensitive-${p.key}'),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppColors.warning.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(R.pill),
                        ),
                        child: Text(tl('حسّاسة'), style: AppType.micro(color: AppColors.warning)),
                      ),
                  ],
                ),
                if (hint != null)
                  Text(hint, style: AppType.micro(color: AppColors.brandAccent)),
                // ٨ نوفمبر — المالك: «بس الاسماء بالعربي… الخاصيه ميحتاج تذكر مفتاحها اجنبي» ⇒ لا مفتاح تحت الاسم
              ],
            ),
          ),
          Switch.adaptive(
            value: value,
            onChanged: (v) => setState(() => _perms[p.key] = v),
          ),
        ],
      ),
    );
  }

  // ═══════════════ ايرث لنك: لوحة «تمّ إنشاء الموظف» ═══════════════

  /// بيانات الدخول + زرّ نسخها + كيف يدخل الموظف. الإغلاق (أيّاً كان) لا
  /// يُفقد شيئاً: القائمة حُدّثت لحظة الإنشاء ([_EmployeeEditorSheet.onCreated])،
  /// وكلمة السرّ تُستعاد لاحقاً من زرّ المفتاح في القائمة.
  Widget _elCreatedSheet(
      ({String username, String password, String name}) c) {
    final w = elWorkplace(ActiveCompany.current,
        fallbackOwner: _storedOwnerUsername);
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.userCheck300,
        title: tl('تمّ إنشاء الموظف'),
        subtitle: c.name,
        tint: AppColors.success,
        tintBg: AppColors.successSoftBg,
        onClose: () => Navigator.of(context).pop(true),
      ),
      footer: SheetFooterBar(
        label: tl('تم'),
        icon: LucideIcons.check300,
        color: AppColors.brandAccent,
        onPressed: () => Navigator.of(context).pop(true),
      ),
      maxHeightFactor: 0.95,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetSection(
            label: tl('بيانات الدخول'),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: Look.decor(BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(R.lg),
                border: Border.all(color: AppColors.border),
              )),
              child: Column(
                children: [
                  _credentialRow(tl('اسم المستخدم'), c.username),
                  Divider(height: 1, color: AppColors.divider),
                  _credentialRow(tl('كلمة المرور'), c.password),
                ],
              ),
            ),
          ),
          const SizedBox(height: Sp.md),
          SizedBox(
            height: H.search,
            child: OutlinedButton.icon(
              onPressed: () => _copyText(
                tl('اسم المستخدم: {0}\nكلمة المرور: {1}', [c.username, c.password]),
                tl('بيانات الدخول'),
              ),
              icon: const Icon(LucideIcons.copy300, size: 16),
              label: Text(
                tl('نسخ اسم المستخدم وكلمة المرور'),
                style: AppType.rowLabelBold(color: AppColors.brandAccent),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.brandAccent,
                side: BorderSide(color: AppColors.brandSoftBorder),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(R.md),
                ),
              ),
            ),
          ),
          const SizedBox(height: Sp.lg),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 10),
            decoration: BoxDecoration(
              color: AppTone.info.softBg,
              borderRadius: BorderRadius.circular(R.md),
              border: Border.all(color: AppTone.info.softBorder),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(LucideIcons.logIn300,
                      size: 15, color: AppTone.info.fill),
                ),
                const SizedBox(width: Sp.sm),
                Expanded(
                  child: Text(
                    tl('الموظف يدخل من شاشة «دخول موظف» باسم المستخدم وكلمة '
                    'المرور — جلسة واحدة فقط (الدخول من جهازٍ ثانٍ يُخرج الأوّل)'),
                    style: AppType.body(color: AppTone.info.onSoft),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: Sp.md),
          Row(
            children: [
              Icon(LucideIcons.building2300, size: 13, color: AppColors.textLow),
              const SizedBox(width: Sp.x6),
              Expanded(
                child: Text(
                  tl('يعمل على: {0}'
                  '{1}', [iso(w.company), w.owner.isEmpty ? '' : ' · ${iso(w.owner)}']),
                  style: AppType.muted(color: AppColors.textMid),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// صفّ بيانات دخول: التسمية فوق القيمة (لاتينيّة، قابلة للتحديد) وزرّ نسخها.
  Widget _credentialRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: AppType.label()),
                const SizedBox(height: 2),
                SelectableText(
                  value,
                  textDirection: TextDirection.ltr,
                  style: AppType.rowValue().copyWith(
                    fontSize: 15,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: Icon(LucideIcons.copy300,
                size: 16, color: AppColors.brandAccent),
            onPressed: () => _copyText(value, label),
            tooltip: tl('نسخ {0}', [label]),
            splashRadius: 18,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          ),
        ],
      ),
    );
  }

  /// نسخٌ للحافظة بتأكيدٍ فوق الشيت — `ScaffoldMessenger` يرسم تحته فلا يُرى.
  Future<void> _copyText(String text, String what) async {
    HapticFeedback.selectionClick();
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showSheetSnack(context, tl('تمّ نسخ {0}', [what]));
  }

  /// 2026-08-26: قيد الـscope — يظهر بشكل حقل form مطابق للـfields
  /// الأخرى (اسم/باسورد/هاتف). أيقونة يمين + Dropdown ملء العرض + شرح
  /// hint صغير تحت. تصميم نظيف بلا Row مزدوج.
  Widget _scopePicker() {
    final list = _scopeOptions;
    if (list == null) {
      // Loading skeleton بنفس ارتفاع الحقول الأخرى
      return _fieldContainer(
        child: Row(
          children: [
            Icon(LucideIcons.userCheck300, size: 16, color: AppColors.textMid),
            const SizedBox(width: 10),
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 1.5),
            ),
            const SizedBox(width: 8),
            Text(tl('جارٍ تحميل المدراء...'),
                style: AppType.body(color: AppColors.textLow)),
          ],
        ),
      );
    }
    if (list.isEmpty) return const SizedBox.shrink();
    // القيمة المعروضة = خيار القائمة لنفس المدير إن وُجد: القيد المحفوظ قد يكون مؤهَّلاً («super-xwifi:15») والقائمة عارية («15»)
    final stored = _scopeAdminId;
    ({String value, String label})? match;
    if (stored != null) {
      for (final o in list) {
        if (sameScopeId(o.value, stored)) {
          match = o;
          break;
        }
      }
    }
    final selected = match?.value ?? stored;
    // قيدٌ محفوظ لمديرٍ لم يعد في القائمة: يبقى ظاهراً باسمه (لا يُمسح صامتاً، ولا يتعطّل الـdropdown بقيمةٍ بلا عنصر)
    final keep = stored != null && match == null
        ? (value: stored, label: widget.employee?.scopeAdminUsername ?? stored)
        : null;
    final options = [...list, if (keep != null) keep];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _fieldContainer(
          child: Row(
            children: [
              Icon(LucideIcons.userCheck300, size: 16, color: AppColors.textMid),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String?>(
                    value: selected,
                    isExpanded: true,
                    icon: Icon(LucideIcons.chevronDown300,
                        size: 16, color: AppColors.textMid),
                    hint: Text(
                      tl('مقيَّد بمدير فرعي (بلا قيد)'),
                      style: AppType.subtitle(color: AppColors.textLow),
                    ),
                    items: [
                      DropdownMenuItem<String?>(
                        value: null,
                        child: Text(
                          tl('بلا قيد — يشاهد كل بياناتك'),
                          style: TextStyle(
                            fontFamily: AppType.family,
                            fontSize: 13, height: 1.35,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textHi,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      for (final o in options)
                        DropdownMenuItem<String?>(
                          value: o.value,
                          child: Text(
                            o.label,
                            style: TextStyle(
                              fontFamily: AppType.family,
                              fontSize: 13, height: 1.35,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textHi,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      setState(() {
                        _scopeAdminId = v;
                        // بلا قيد ⇒ لا مدراء آخرون؛ ومديرٌ صار الأوّل يخرج من «الآخرين»
                        _scopeExtras = v == null ? [] : [for (final x in _scopeExtras) if (!sameScopeId(x, v)) x];
                      });
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        if (selected != null) _scopeExtrasRow(options, selected),
        // Hint خفيف تحت الحقل — يوضّح الأثر بدون ازدحام
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4, top: 5),
          child: Text(
            selected != null && _scopeExtras.isNotEmpty
                ? tl('تابع لـ{0} مدراء — يدخل بالأوّل، ويبدّل بينهم من «مدرائي»، ويرى مشتركيهم معاً في «كل مدرائي».', [_scopeExtras.length + 1])
                : widget.elScope
                ? (selected == null
                    ? tl('الموظّف يعمل بحسابك أنت: كلّ مشتركيك ورصيدك.')
                    : tl('الموظّف تابع — يعمل بحساب المدير الفرعي المختار: مشتركوه ورصيده فقط.'))
                : (selected == null
                    ? tl('الموظّف يشاهد كل مشتركين ومدراء حسابك.')
                    : tl('الموظّف مقيَّد — يرى بيانات المدير الفرعي المختار فقط.')),
            style: TextStyle(
              fontFamily: AppType.family,
              fontSize: 10.5, height: 1.3,
              fontWeight: FontWeight.w500,
              color:
                  selected == null ? AppColors.textLow : AppColors.brandAccent,
            ),
          ),
        ),
      ],
    );
  }

  /// ٢ ديسمبر — «مدراء آخرون» تحت المدير الأوّل: شريحةٌ لكلّ مدير (× يزيله) و«+ مدير آخر» يفتح اختياراً متعدّداً من الباقين.
  Widget _scopeExtrasRow(List<({String value, String label})> options, String primary) {
    String labelOf(String id) {
      for (final o in options) {
        if (sameScopeId(o.value, id)) return o.label;
      }
      return widget.employee?.scopeNameOf(id) ?? scopeLocalId(id);
    }

    final rest = [
      for (final o in options)
        if (!sameScopeId(o.value, primary) && !_scopeExtras.any((x) => sameScopeId(x, o.value))) o,
    ];
    return Padding(
      padding: const EdgeInsetsDirectional.only(top: Sp.sm),
      child: Wrap(
        key: const ValueKey('scope-extras'),
        spacing: Sp.xs,
        runSpacing: Sp.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final id in _scopeExtras)
            InputChip(
              key: ValueKey('scope-extra-$id'),
              label: Text(iso(labelOf(id)), style: AppType.label(color: AppColors.textHi)),
              onDeleted: () => setState(() => _scopeExtras = [for (final x in _scopeExtras) if (x != id) x]),
              deleteButtonTooltipMessage: tl('إزالة'),
            ),
          if (rest.isNotEmpty)
            ActionChip(
              key: const ValueKey('scope-extra-add'),
              avatar: Icon(LucideIcons.plus300, size: 14, color: AppColors.brand),
              label: Text(tl('مدير آخر'), style: AppType.label(color: AppColors.brand)),
              onPressed: () => _pickExtraScopes(rest),
            ),
        ],
      ),
    );
  }

  Future<void> _pickExtraScopes(List<({String value, String label})> rest) async {
    final picked = await showAppSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (_) => _ScopeMultiPick(options: rest),
    );
    if (!mounted || picked == null || picked.isEmpty) return;
    setState(() => _scopeExtras = [..._scopeExtras, for (final x in picked) if (!_scopeExtras.contains(x)) x]);
  }

  /// Container مطابق لتصميم الـTextField في _field() — نفس المقاسات
  /// والحدود، يعطي الـdropdown مظهر form-field متسق.
  Widget _fieldContainer({required Widget child}) {
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.border, width: 1),
      )),
      alignment: AlignmentDirectional.centerStart,
      child: child,
    );
  }

  String _managerLabel(
      ({int id, String username, String firstname, String lastname}) m) {
    final full =
        [m.firstname, m.lastname].where((s) => s.isNotEmpty).join(' ').trim();
    if (full.isNotEmpty && full != m.username) return '$full · ${m.username}';
    return m.username;
  }

  Widget _field({
    required TextEditingController ctrl,
    required String hint,
    required IconData icon,
    bool obscure = false,
    bool enabled = true,
    TextInputType? keyboard,
    List<TextInputFormatter>? formatters,
    FocusNode? focusNode,

    /// اسم دخول: بلا تصحيحٍ تلقائيّ ولا اقتراحات (ايرث لنك وحده).
    bool plainLogin = false,

    /// التلميح يصغر ولا يُبتر حين لا يتّسع (أضيق شاشة: «اسم المستخدم — يستعمله الموظف للدخول» كان يُبتر) — النصّ نفسه.
    bool fitHint = false,
    Widget? hintWidget,
  }) {
    if (fitHint) {
      return LayoutBuilder(builder: (context, c) {
        final hintStyle = AppType.input(color: AppColors.textLow);
        final fits = fittingHint(
              context,
              maxWidth: c.maxWidth - 48 - 20 - 4,
              style: hintStyle,
              fieldStyle: AppType.input(color: AppColors.textHi),
              candidates: [hint, ''],
            ) ==
            hint;
        return _field(
            ctrl: ctrl, hint: hint, icon: icon, obscure: obscure, enabled: enabled, keyboard: keyboard,
            formatters: formatters, focusNode: focusNode, plainLogin: plainLogin,
            hintWidget: fits ? null : FitLine(child: Text(hint, style: hintStyle, maxLines: 1, overflow: TextOverflow.ellipsis)));
      });
    }
    return TextField(
      controller: ctrl,
      focusNode: focusNode,
      autocorrect: !plainLogin,
      enableSuggestions: !plainLogin,
      obscureText: obscure,
      enabled: enabled,
      keyboardType: keyboard,
      inputFormatters: formatters,
      style: AppType.input(color: AppColors.textHi),
      decoration: InputDecoration(
        // مطلب 2026-06-11: hint فقط، لا label عائم. التصميم أنظف
        // والـplaceholder يختفي تلقائياً لما تكتب.
        hintText: hintWidget == null ? hint : null,
        hint: hintWidget,
        hintStyle: AppType.input(color: AppColors.textLow),
        prefixIcon: Icon(icon, size: 16),
        filled: true,
        fillColor: AppColors.surface,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.sm),
          borderSide: BorderSide(color: AppColors.borderSoft),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.sm),
          borderSide: BorderSide(color: AppColors.borderSoft),
        ),
      ),
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({required this.preset, required this.onTap});
  final PermPreset preset;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Material(
      color: AppColors.brandSoftBg,
      borderRadius: BorderRadius.circular(R.sm),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.sm),
            border: Border.all(color: AppColors.brandSoftBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(LucideIcons.sparkles300,
                  size: 11, color: AppColors.brandAccent),
              const SizedBox(width: 4),
              Text(
                preset.label,
                style: AppType.pillBold(color: AppColors.brandAccent),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// ايرث لنك: شريحة دورٍ جاهز — مملوءةٌ بالبراند حين تطابق الصلاحيّات المفعّلة
/// الدورَ تماماً، فيرى المالك أيّ دورٍ مطبَّق وأنّ تعديله جعله «مخصّصاً».
class _ElPresetChip extends StatelessWidget {
  const _ElPresetChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final fg = selected ? AppColors.onBrand : AppColors.brandAccent;
    return Material(
      color: selected ? AppColors.brand : AppColors.brandSoftBg,
      borderRadius: BorderRadius.circular(R.sm),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.sm),
            border: Border.all(
              color: selected ? AppColors.brand : AppColors.brandSoftBorder,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(selected ? LucideIcons.check300 : icon, size: 11, color: fg),
              const SizedBox(width: 4),
              Text(label, style: AppType.pillBold(color: fg)),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
    required this.color,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Material(
      color: color.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(R.sm),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.sm),
            border: Border.all(color: color.withValues(alpha: 0.3)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 11, color: color),
              const SizedBox(width: 4),
              Text(
                label,
                style: AppType.pillBold(color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


/// ٢ ديسمبر — اختيار «مدراء آخرين» للموظّف (أكثر من واحد): قائمةٌ بمربّعات اختيار، وبحثٌ حين تطول (أكثر من ٨).
class _ScopeMultiPick extends StatefulWidget {
  const _ScopeMultiPick({required this.options});
  final List<({String value, String label})> options;

  @override
  State<_ScopeMultiPick> createState() => _ScopeMultiPickState();
}

class _ScopeMultiPickState extends State<_ScopeMultiPick> {
  final _picked = <String>[];
  String _q = '';

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final needle = _q.trim().toLowerCase();
    final list = needle.isEmpty
        ? widget.options
        : [for (final o in widget.options) if (o.label.toLowerCase().contains(needle)) o];
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.userCheck300,
        title: tl('مدراء آخرون'),
        subtitle: tl('يبدّل بينهم من «مدرائي» ويرى مشتركيهم معاً'),
        subtitleMaxLines: 2,
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.options.length > 8) ...[
            TextField(
              key: const ValueKey('scope-pick-search'),
              onChanged: (v) => setState(() => _q = v),
              decoration: InputDecoration(hintText: tl('ابحث عن مدير'), prefixIcon: Icon(Icons.search_rounded)),
            ),
            const SizedBox(height: Sp.sm),
          ],
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Sp.lg),
              child: Text(tl('لا مدير بهذا الاسم'), textAlign: TextAlign.center, style: AppType.subtitle(color: AppColors.textMid)),
            ),
          for (final o in list)
            CheckboxListTile(
              key: ValueKey('scope-pick-${o.value}'),
              value: _picked.contains(o.value),
              onChanged: (v) => setState(() => v == true ? _picked.add(o.value) : _picked.remove(o.value)),
              title: Text(iso(o.label), style: AppType.body(color: AppColors.textHi)),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
            ),
        ],
      ),
      footer: Padding(
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.lg),
        child: FilledButton(
          key: const ValueKey('scope-pick-done'),
          onPressed: _picked.isEmpty ? null : () => Navigator.of(context).pop(List<String>.unmodifiable(_picked)),
          child: Text(_picked.isEmpty ? tl('اختر مديراً أو أكثر') : tl('إضافة ({0})', [_picked.length])),
        ),
      ),
    );
  }
}

/// «ديون منو يشوف» (١٦ ديسمبر): موظّفٌ يُختار لترى ديونه معه — رقاقةٌ يلتفّ اسمها ولا يُقصّ ([maxWidth] عرض السطر).
class _DebtsStaffChip extends StatelessWidget {
  const _DebtsStaffChip({
    super.key,
    required this.label,
    required this.selected,
    required this.maxWidth,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final double maxWidth;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? AppColors.brandAccent : AppColors.textHi;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Material(
        color: selected ? AppColors.brandAccent.withValues(alpha: 0.12) : AppColors.surface,
        shape: StadiumBorder(side: BorderSide(color: selected ? AppColors.brandAccent : AppColors.border)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected) ...[
                  Icon(LucideIcons.check300, size: 13, color: fg),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    label,
                    softWrap: true,
                    style: AppType.label(color: fg)
                        .copyWith(fontSize: 12.5, fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
