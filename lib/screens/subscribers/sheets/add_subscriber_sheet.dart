import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/first_discount_api.dart';
import '../../../api/subscribers_api.dart';
import '../../../core/util/contact_picker.dart';
import '../../../models/subscriber.dart';
import '../../../services/auth_storage.dart';
import '../../../services/provider_service.dart';
import '../../../services/subscriber_events.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import 'el_add_subscriber_sheet.dart';
import '../widgets/first_discount_field.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../widgets/merged_company_pick.dart';
import '../../../api/company_route.dart';
import '../../../models/merged_company.dart';
import '../../../services/merged_mode.dart';
import '../../../services/employee_visibility.dart';
import '../../../core/util/format.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Add new subscriber sheet — focused port of v1's add_subscriber_sheet
/// (mobile-app/lib/widgets/add_subscriber_sheet.dart) into v2's design
/// language. Six fields, all required for SAS4 to accept the create:
///   • اسم المستخدم — username, no @rezz suffix (backend appends)
///   • كلمة السر    — password (also used as confirm_password)
///   • الاسم        — firstname (Arabic)
///   • الكنية       — lastname  (Arabic)
///   • رقم الهاتف   — phone
///   • الباقة       — profile dropdown from cached packages
/// parent_id defaults to the logged-in admin's id (resolved from
/// AuthStorage). expiration is left blank so SAS4 falls back to the
/// package's default duration on first activation — matches v1.
Future<bool?> showAddSubscriberSheet(BuildContext context) async {
  // «كل الشركات» (٨ نوفمبر): «في أيّ شركة؟» أوّلاً كالموقع (P1c) — فلا يُضاف مشتركٌ لشركةٍ لم يقصدها المدير وهو يرى أخرى في
  // الشريط. المفتوحة ⇒ الإضافة كما كانت حرفاً؛ غيرها (المالك: «اضافة مشترك هم سويها») ⇒ نافذة الإضافة داخلها: نموذج مزوّدها
  // (ايرث لنك أو الساس/المُضافة) وكلّ طلبٍ فيه موجَّهٌ لها — مسار الموقع نفسه (subscriber-add، G2 PASS). خارج الوضع لا سؤال.
  MergedCompany? target;
  if (MergedMode.active.value) {
    final open = await pickOpenCompanyFor(
      context,
      action: 'مشترك جديد',
      reason: tl('الإضافة لها من صفحتها'),
      otherHint: tl('يُضاف إليها من هنا'),
      onOther: (c) async => target = c,
    );
    if (!open && target == null) return null;
  }
  if (!context.mounted) return null;
  final t = target;
  final earthlink = t != null ? t.provider == MergedProvider.earthlink : await _isEarthlinkSession();
  if (!context.mounted) return null;
  return showAppSheet<bool>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    useSafeArea: true,
    // ايرث لنك: لا سحب للإغلاق — سحب الشيت يُغلقه بـ`Navigator.pop` مباشرةً
    // متجاوزاً `PopScope` الذي يمنع الإغلاق أثناء الإضافة (مالٌ حقيقيّ)،
    // فتضيع رسالة «ربّما أُضيف» وتنبيه الدين. الإغلاق بـ✕ أو الرجوع أو
    // النقر خارجه (وكلّها تحترم `PopScope`) — كنمط `main_shell`.
    enableDrag: !earthlink,
    // ايرث لنك: شيتٌ مستقلّ (رصيد أونلاين/كارت/تجريبي) — مسار SAS4 كما هو.
    builder: (_) => earthlink ? ElAddSubscriberSheet(company: t) : _AddSheet(company: t),
  );
}

/// جلسة ايرث لنك؟ الحَكَم معرّف المدير المحفوظ لحظة الدخول نفسها
/// (`earthlink:<idx>` للمالك والموظّف معاً، ولساسات SAS4 رقمٌ عارٍ للأصل أو
/// `jt:6836` لشركةٍ أخرى): يُكتب مع كلّ دخولٍ ويُمسح مع الخروج، فلا يصف إلّا
/// الجلسة القائمة.
///
/// `ProviderService.isEarthlink` احتياطٌ فقط حين يتعذّر المعرّف أو يغيب: علمٌ
/// محفوظٌ لا يمسحه فشل `/api/auth/me`، فقد يبقى من جلسة ايرث لنك سابقة —
/// ولا يجوز أن يفتح شيت ايرث لنك لمدير SAS4.
Future<bool> _isEarthlinkSession() async {
  String? adminId;
  try {
    adminId = await AuthStorage.readAdminId();
  } catch (_) {
    adminId = null; // خزنةٌ تعذّرت قراءتها ⇒ العلم المحفوظ
  }
  final id = adminId?.trim().toLowerCase() ?? '';
  if (id.isNotEmpty) return id.startsWith('earthlink:');
  return ProviderService.isEarthlink;
}

class _AddSheet extends StatefulWidget {
  const _AddSheet({this.company});

  /// «كل الشركات»: الإضافة داخل هذه الشركة — الباقات والمدراء والإنشاء موجَّهةٌ لها، والمدير الأب الافتراضيّ مديرها (لا مدير
  /// المفتوحة). null = المفتوحة كما كانت.
  final MergedCompany? company;

  @override
  State<_AddSheet> createState() => _AddSheetState();
}

class _AddSheetState extends State<_AddSheet> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _firstname = TextEditingController();
  final _lastname = TextEditingController();
  final _phone = TextEditingController();
  int? _profileId;
  Map<String, PackageInfo>? _packages;
  bool _loadingPackages = true;
  bool _saving = false;

  /// Permission gates — mirror v1's add_subscriber_sheet:
  ///   canPickParent     = canAccessManagers (super OR
  ///                       prm_managers_create)
  ///   canEditExpiration = canAccessManagers OR canAccessPackages
  /// Hidden entirely for sub-managers who hold neither, so they
  /// only fill the basic fields and the package picker.
  bool _canPickParent = false;
  bool _canEditExpiration = false;
  DateTime? _expiration;
  int? _parentId;
  List<({int id, String username, String firstname, String lastname})>?
      _managers;
  bool _loadingManagers = false;

  /// «خصم أوّل تفعيل» (٢٩ نوفمبر): مطفأ افتراضاً — يظهر حين يفتحه الخادم للصفحة (والموظّف بصلاحيّته، وإلّا مقفل). «كل الشركات»
  /// لشركةٍ غير المفتوحة: لا يُسأل (المسار غير موجَّه) فلا يظهر.
  FirstDiscountStatus _fdStatus = FirstDiscountStatus.off;
  bool _fdOn = false;
  final _fdCtrl = TextEditingController();

  /// سعر البيع للباقة المختارة — للمعاينة وحدها (الخادم يحسبه من سعر التفعيل الأوّل نفسه).
  FirstDiscountView get _fdView => firstDiscountView(
        on: _fdStatus.enabled && _fdStatus.allowed && _fdOn,
        raw: _fdCtrl.text,
        // «ما يراه الموظّف»: السعر مخفيّ ⇒ لا «بعد الخصم» (يكشفه) — الخادم يقصّ الخصم عند السعر عند التفعيل الأوّل
        price: _profileId == null || !Sees.prices ? null : _packages?['$_profileId']?.price,
        max: _fdStatus.max,
      );

  @override
  void initState() {
    super.initState();
    // Seed the expiration with the current moment (date + time down
    // to the second). مطلب 2026-06-10: 'خلي تاريخ اليوم وبنفس
    // الدقيقه والثانيه' بدل ما يطلع 'افتراضي باقة'. The admin can
    // still pick a different date — DatePicker preserves the time.
    _expiration = DateTime.now();
    _loadPackages();
    _resolveSuperAdmin();
    _loadFirstDiscount();
  }

  Future<void> _loadFirstDiscount() async {
    // «كل الشركات» (١٩ ديسمبر — «لازم يتعمم بكل الشركات»): شركة النافذة بمفتاحها، والمفتوحة كما كانت
    final st = await FirstDiscountApi.status(key: widget.company?.key);
    if (!mounted) return;
    setState(() => _fdStatus = st);
  }

  /// طلبٌ لشركة النافذة ([_AddSheet.company]) — خارج «كل الشركات» الطلب كما هو حرفاً. وفيها والمفتوحة هي المختارة: لها صراحةً
  /// ([CompanyRoute.runOpen]، ٩ نوفمبر — مانع 179) — قسمٌ موجَّهٌ لغيرها ببادئةٍ تطابق (المدراء على الحاسبة) كان يعطي «تابع إلى»
  /// مدراءَ شركة الشريط فيُنشأ المشترك هنا بمديرٍ منها.
  Future<T> _co<T>(Future<T> Function() f) {
    final c = widget.company;
    if (c != null) return CompanyRoute.run(c.key, f);
    return MergedMode.active.value ? CompanyRoute.runOpen(f) : f();
  }

  Future<void> _resolveSuperAdmin() async {
    final c = widget.company;
    if (c != null) {
      // شركةٌ غير المفتوحة: صلاحيّات المحفوظة للمفتوحة لا تخصّها — كالموقع: «مدير فوق مدراء» = قائمة مدرائها غير فارغة، وبها
      // يختار المدير الفرعيّ وتاريخ النفاذ؛ وإلّا يُنشأ تحت مديرها نفسه (الخادم: بلا parent ⇒ هويّة جلستها الموجَّهة).
      setState(() => _loadingManagers = true);
      final list = await _co(() => SubscribersApi.loadManagers());
      if (!mounted) return;
      final isSuper = (list?.isNotEmpty ?? false);
      setState(() {
        _managers = list;
        _loadingManagers = false;
        _canPickParent = isSuper;
        _canEditExpiration = isSuper;
      });
      return;
    }
    final canManagers = await AuthStorage.readCanAccessManagers();
    final canPackages = await AuthStorage.readCanAccessPackages();
    if (!mounted) return;
    setState(() {
      _canPickParent = canManagers;
      _canEditExpiration = canManagers || canPackages;
      _loadingManagers = canManagers;
    });
    if (canManagers) {
      final list = await _co(() => SubscribersApi.loadManagers());
      if (!mounted) return;
      setState(() {
        _managers = list;
        _loadingManagers = false;
      });
    }
  }

  Future<void> _loadPackages() async {
    final pkgs = await _co(() => SubscribersApi.loadPackages());
    if (!mounted) return;
    setState(() {
      _packages = pkgs;
      _loadingPackages = false;
    });
  }

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _firstname.dispose();
    _lastname.dispose();
    _phone.dispose();
    _fdCtrl.dispose();
    super.dispose();
  }

  String? _validate() {
    if (_username.text.trim().isEmpty) return tl('اسم المستخدم مطلوب');
    if (_password.text.isEmpty) return tl('كلمة المرور مطلوبة');
    if (_profileId == null) return tl('اختر الباقة');
    final fdErr = _fdView.error;
    if (fdErr != null) return fdErr;
    return null;
  }

  Future<void> _submit() async {
    if (_saving) return;
    final err = _validate();
    if (err != null) {
      showSheetSnack(context, err, isError: true);
      return;
    }
    // «كل الشركات»: مدير الشركة المختارة لا المفتوحة (معرّفها المؤهَّل «jt:22» ⇒ 22؛ المُضافة نصّيّ ⇒ بلا parent ⇒ هويّة جلستها).
    final adminId = widget.company?.adminId ?? await AuthStorage.readAdminId();
    // Permission-aware parent: if the admin can pick parent AND
    // chose one in the dropdown, use it; otherwise fall back to
    // their own admin id (default for sub-managers without the
    // canAccessManagers permission). A remote-SAS session stores its
    // id qualified («next-gen:175») — the SAS wants the number after
    // the last colon (int.tryParse on the whole id was null ⇒ every
    // remote sub-manager got «تعذّر تحديد المدير الأصلي»).
    final parentId = _canPickParent && _parentId != null
        ? _parentId
        : int.tryParse((adminId ?? '').split(':').last);
    // الشركة المُضافة (٣١ أكتوبر): معرّف جلستها نصّيّ (`accessgate:admin@kdm`) — بلا مديرٍ مختار يُنشأ المشترك تحت حسابها نفسه
    // (الخادم: بلا parent_id ⇒ حساب الجلسة)، فلا «تعذّر تحديد المدير الأصلي» لها.
    final isKit = widget.company != null ? widget.company!.provider == MergedProvider.kit : ProviderService.isKit;
    if (parentId == null && !isKit && widget.company == null) {
      if (!mounted) return;
      showSheetSnack(context, tl('تعذّر تحديد المدير الأصلي — أعد تسجيل الدخول'),
          isError: true);
      return;
    }
    setState(() => _saving = true);
    String? expirationStr;
    if (_canEditExpiration && _expiration != null) {
      final d = _expiration!;
      String two(int n) => n.toString().padLeft(2, '0');
      expirationStr =
          '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
    }
    final result = await _co(() => SubscribersApi.createSubscriber(
      username: _username.text.trim(),
      password: _password.text,
      profileId: _profileId!,
      parentId: parentId,
      firstname: _firstname.text.trim(),
      lastname: _lastname.text.trim(),
      phone: _phone.text.trim(),
      expiration: expirationStr,
      firstDiscount: _fdView.toSend,
    ));
    if (!mounted) return;
    setState(() => _saving = false);
    if (result.ok) SubscriberEvents.notifyChange();
    // أُضيف المشترك لكنّ «خصم أوّل تفعيل» لم يُحفظ ⇒ يُقال صراحةً (يحمل «أُضيف المشترك» نفسه) ويبقى أطول — على الطبقة العليا فيبقى بعد الإغلاق
    final fdWarn = result.ok ? result.warning : null;
    if (fdWarn != null) {
      showSheetSnack(context, fdWarn, isError: true, duration: const Duration(seconds: 8));
    } else {
      showSheetSnack(
          context,
          result.ok
              ? tl('تم إضافة المشترك بنجاح')
              : (result.message ?? tl('تعذّر الإضافة')),
          isError: (result.ok) ? false : true);
    }
    if (result.ok) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    // حشوة لوحة المفاتيح صارت داخل DesignSheet.
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.userPlus300,
        title: tl('مشترك جديد'),
        subtitle: widget.company == null ? tl('أدخل بيانات المشترك') : tl('أدخل بيانات المشترك — في «{0}»', [widget.company!.name]),
        onClose: _saving ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _saving ? tl('جارٍ الحفظ...') : tl('إضافة المشترك'),
        icon: LucideIcons.userPlus300,
        enabled: !_saving,
        busy: _saving,
        onPressed: _submit,
      ),
      scrollable: false,
      bodyPadding: EdgeInsets.zero,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.lg, Sp.xl, Sp.xxl),
        children: [
          _Lbl(tl('اسم المستخدم *')),
          _Field(
            controller: _username,
            hint: tl('مثال: ahmed@rezz'),
            enabled: !_saving,
            icon: LucideIcons.user300,
          ),
          const SizedBox(height: Sp.md),
          _Lbl(tl('كلمة المرور *')),
          _Field(
            controller: _password,
            hint: '••••••••',
            enabled: !_saving,
            icon: LucideIcons.lock300,
            obscure: true,
          ),
          const SizedBox(height: Sp.md),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Lbl(tl('الاسم')),
                    _Field(
                      controller: _firstname,
                      hint: tl('الاسم'),
                      enabled: !_saving,
                      icon: LucideIcons.user300,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Lbl(tl('الكنية')),
                    _Field(
                      controller: _lastname,
                      hint: tl('الكنية'),
                      enabled: !_saving,
                      icon: LucideIcons.user300,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: Sp.md),
          _Lbl(tl('رقم الهاتف')),
          _Field(
            controller: _phone,
            hint: '07XX XXX XXXX',
            enabled: !_saving,
            icon: LucideIcons.phone300,
            keyboardType: TextInputType.phone,
            suffix: !ContactPicker.supported ? null : IconButton(
              icon: const Icon(LucideIcons.contact300, size: 18),
              color: AppColors.brand,
              visualDensity: VisualDensity.compact,
              tooltip: tl('اختر من دليل الأسماء'),
              onPressed: _saving
                  ? null
                  : () async {
                      final r = await ContactPicker.pickPhone();
                      if (!mounted || !context.mounted) return;
                      if (r.phone != null) {
                        setState(() => _phone.text = r.phone!);
                      } else if (r.error != null) {
                        showSheetSnack(context, r.error!, isError: true);
                      }
                    },
            ),
          ),
          const SizedBox(height: Sp.md),
          _Lbl(tl('الباقة *')),
          _PackagePicker(
            packages: _packages,
            loading: _loadingPackages,
            selectedId: _profileId,
            enabled: !_saving,
            onSelect: (id) => setState(() => _profileId = id),
          ),
          if (_fdStatus.enabled) ...[
            const SizedBox(height: Sp.md),
            FirstDiscountField(
              status: _fdStatus,
              on: _fdOn,
              onToggle: (v) => setState(() => _fdOn = v),
              controller: _fdCtrl,
              onChanged: (_) => setState(() {}),
              view: _fdView,
              enabled: !_saving,
            ),
          ],
          if (_canEditExpiration) ...[
            const SizedBox(height: Sp.md),
            _Lbl(tl('تاريخ الانتهاء (اختياري)')),
            _ExpirationPicker(
              value: _expiration,
              enabled: !_saving,
              onPick: (d) => setState(() => _expiration = d),
            ),
          ],
          if (_canPickParent) ...[
            const SizedBox(height: Sp.md),
            _Lbl(tl('تابع إلى (المدير)')),
            _ManagerPicker(
              managers: _managers,
              loading: _loadingManagers,
              selectedId: _parentId,
              enabled: !_saving,
              onSelect: (id) => setState(() => _parentId = id),
            ),
          ],
          const SizedBox(height: Sp.md),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.brandSoftBg,
              borderRadius: BorderRadius.circular(R.sm),
              border: Border.all(
                color: AppColors.brandSoftBg,
              ),
            ),
            child: Row(
              children: [
                Icon(LucideIcons.info300, size: 14, color: AppColors.brand),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    tl('سيُضاف المشترك بدون تفعيل. فعّله من شاشة التفاصيل بعد الإنشاء.'),
                    style: AppType.muted(color: AppColors.textMid).copyWith(
                      fontSize: 11,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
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

class _Field extends StatelessWidget {
  const _Field({
    required this.controller,
    required this.hint,
    required this.enabled,
    required this.icon,
    this.obscure = false,
    this.keyboardType,
    this.suffix,
  });
  final TextEditingController controller;
  final String hint;
  final bool enabled;
  final IconData icon;
  final bool obscure;
  final TextInputType? keyboardType;

  /// Optional trailing widget — used by the phone field for the
  /// contact-picker icon.
  final Widget? suffix;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return TextField(
      controller: controller,
      enabled: enabled,
      obscureText: obscure,
      keyboardType: keyboardType,
      style: AppType.input(color: AppColors.textHi),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: AppType.input(color: AppColors.textLow),
        prefixIcon: Icon(icon, size: 16, color: AppColors.textMid),
        suffixIcon: suffix,
        filled: true,
        fillColor: AppColors.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.sm),
          borderSide: BorderSide(color: AppColors.border),
        ),
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      ),
    );
  }
}

class _PackagePicker extends StatelessWidget {
  const _PackagePicker({
    required this.packages,
    required this.loading,
    required this.selectedId,
    required this.enabled,
    required this.onSelect,
  });
  final Map<String, PackageInfo>? packages;
  final bool loading;
  final int? selectedId;
  final bool enabled;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (loading) {
      return SizedBox(
        height: 38,
        child: Center(
          child: SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AppColors.brand,
            ),
          ),
        ),
      );
    }
    final pkgs = packages;
    if (pkgs == null || pkgs.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.sm),
          border: Border.all(color: AppColors.border),
        )),
        child: Text(
          tl('تعذّر جلب الباقات'),
          style: AppType.subtitle(color: AppColors.textMid),
        ),
      );
    }
    final entries = pkgs.entries.toList()
      ..sort((a, b) => a.value.name.compareTo(b.value.name));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.border),
      )),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: selectedId,
          hint: Text(
            tl('اختر الباقة'),
            style: AppType.input(color: AppColors.textLow),
          ),
          isExpanded: true,
          icon:
              Icon(LucideIcons.chevronDown300, size: 16, color: AppColors.textMid),
          onChanged: enabled
              ? (v) {
                  if (v != null) onSelect(v);
                }
              : null,
          items: [
            for (final e in entries)
              DropdownMenuItem<int>(
                value: int.tryParse(e.key),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        e.value.name,
                        style: AppType.input(color: AppColors.textHi),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    // «ما يراه الموظّف» (٣٠ نوفمبر): لا سعر بجانب الباقة حين يُخفى
                    if (e.value.price != null && Sees.prices) ...[
                      const SizedBox(width: 6),
                      Text(
                        '$kCurrencyCode ${e.value.price!.round()}',
                        style: AppType.muted(color: AppColors.warning).copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Tap-to-pick expiration date — super-admin only.
class _ExpirationPicker extends StatelessWidget {
  const _ExpirationPicker({
    required this.value,
    required this.enabled,
    required this.onPick,
  });
  final DateTime? value;
  final bool enabled;
  final ValueChanged<DateTime> onPick;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    String two(int n) => n.toString().padLeft(2, '0');
    final label = value == null
        ? '—'
        : '${value!.year}/${two(value!.month)}/${two(value!.day)} '
            '${two(value!.hour)}:${two(value!.minute)}:${two(value!.second)}';
    return Look.shadowed(radius: R.sm, child: Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(Look.radius(R.sm)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled
            ? () async {
                final now = DateTime.now();
                final initial = value ?? now.add(const Duration(days: 30));
                final picked = await showDatePicker(
                  context: context,
                  initialDate: initial,
                  firstDate: now.subtract(const Duration(days: 30)),
                  lastDate: DateTime(now.year + 5),
                  helpText: tl('اختر تاريخ الانتهاء'),
                  cancelText: tl('إلغاء'),
                  confirmText: tl('تأكيد'),
                );
                if (picked == null) return;
                if (!context.mounted) return;
                // 2026-07-16: بعد التاريخ، منتقي الوقت — كان المدير
                // يقدر يغيّر التاريخ فقط، الوقت يبقى نفس اللحظة الحالية.
                final src = value ?? DateTime.now();
                final pickedTime = await showTimePicker(
                  context: context,
                  initialTime: TimeOfDay(hour: src.hour, minute: src.minute),
                  helpText: tl('اختر وقت الانتهاء'),
                  cancelText: tl('إلغاء'),
                  confirmText: tl('تأكيد'),
                );
                // لو المدير ألغى منتقي الوقت، نحافظ على الوقت الأصلي.
                final hour = pickedTime?.hour ?? src.hour;
                final minute = pickedTime?.minute ?? src.minute;
                onPick(DateTime(
                  picked.year,
                  picked.month,
                  picked.day,
                  hour,
                  minute,
                  src.second,
                ));
              }
            : null,
        borderRadius: BorderRadius.circular(Look.radius(R.sm)),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Look.radius(R.sm)),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Icon(LucideIcons.calendar300, size: 16, color: AppColors.textMid),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: AppType.input(
                    color: value == null ? AppColors.textLow : AppColors.textHi,
                  ),
                ),
              ),
              Icon(LucideIcons.chevronDown300, size: 14, color: AppColors.textLow),
            ],
          ),
        ),
      ),
    ));
  }
}

class _ManagerPicker extends StatelessWidget {
  const _ManagerPicker({
    required this.managers,
    required this.loading,
    required this.selectedId,
    required this.enabled,
    required this.onSelect,
  });
  final List<({int id, String username, String firstname, String lastname})>?
      managers;
  final bool loading;
  final int? selectedId;
  final bool enabled;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (loading) {
      return SizedBox(
        height: 38,
        child: Center(
          child: SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AppColors.brand,
            ),
          ),
        ),
      );
    }
    final list = managers;
    if (list == null || list.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.sm),
          border: Border.all(color: AppColors.border),
        )),
        child: Text(
          tl('لا يوجد مدراء — يُسجَّل تحت حسابك'),
          style: AppType.subtitle(color: AppColors.textMid),
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.border),
      )),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: list.any((m) => m.id == selectedId) ? selectedId : null,
          hint: Text(
            tl('افتراضي: حسابك'),
            style: AppType.input(color: AppColors.textLow),
          ),
          isExpanded: true,
          icon:
              Icon(LucideIcons.chevronDown300, size: 16, color: AppColors.textMid),
          onChanged: enabled
              ? (v) {
                  if (v != null) onSelect(v);
                }
              : null,
          items: [
            for (final m in list)
              DropdownMenuItem<int>(
                value: m.id,
                child: _ManagerItemLabel(
                  firstname: m.firstname,
                  lastname: m.lastname,
                  username: m.username,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 2026-08-26: عرض المدير في dropdown — اسم رئيسي بارز + @username
/// ثانوي بلون مميّز. يُخفى الثانوي لو الاسم == username لتفادي التكرار
/// السابق ("admin@ota6 admin@ota6 (admin@ota6)").
class _ManagerItemLabel extends StatelessWidget {
  const _ManagerItemLabel({
    required this.firstname,
    required this.lastname,
    required this.username,
  });
  final String firstname;
  final String lastname;
  final String username;

  @override
  Widget build(BuildContext context) {
    final full =
        [firstname, lastname].where((s) => s.isNotEmpty).join(' ').trim();
    final primary = full.isNotEmpty ? full : username;
    final showSecondary = full.isNotEmpty && full != username;
    // الاسم `Expanded` والمعرّف بمقاسه: مرنان بالوزن نفسه يقتسمان
    // مناصفةً، فيُقصّ «عبد الرحمن الجبوري» (١٢٨٫٣ نقطة) في حدٍّ قدره
    // ١٢١ بينما «@najaf650» يترك نصفه فارغاً.
    return Row(
      children: [
        Expanded(
          child: Text(
            primary,
            style: AppType.input(color: AppColors.textHi),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (showSecondary) ...[
          const SizedBox(width: 6),
          Text(
            '@$username',
            style: AppType.subtitle(color: AppColors.textLow),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ],
    );
  }
}

// ───────── shared sheet chrome (copy of activate_sheet's) ─────────
