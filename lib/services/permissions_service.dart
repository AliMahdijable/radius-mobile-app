import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../api/company_route.dart';
import '../api/employees_api.dart';
import 'active_company.dart';

/// عنوان موحّد للتحقّق من صلاحيات العامل الحالي (admin أو employee).
///
///  • للـadmin (الذي سجّل بـ SAS4 token مباشرة): كل الصلاحيات true.
///  • للـemployee: نُخزّن الـ`permissions` map من
///    `/api/v2/employees/me` بعد تسجيل الدخول، ونقرأها هنا
///    synchronous من الـcache في الذاكرة.
///
/// كل شاشة/زر يستهلكها بـ`Perms.has('subscribers.view')` ويُخفي
/// نفسه إذا رجعت false. لا errors، لا "تعذّر جلب" — يختفي بصمت.
class PermissionsService {
  PermissionsService._();

  static const _storage = FlutterSecureStorage(
    // ٢٠٢٦-٠٩-٢٢: `encryptedSharedPreferences` أُهمل في 10.x (‏Google
    // أهملت Jetpack Security) ويُزال في 11. والهجرة إلى التشفير
    // الجديد تجري تلقائيّاً عند أوّل قراءة.
    aOptions: AndroidOptions(
      // ٢٠٢٦-٠٩-٢٢ — `resetOnError` انقلب افتراضيّاً في 10.x من false إلى
      // true، وDart يرسله دائماً فلا تُقرأ قيمة جافا الافتراضيّة أبداً.
      // معناه أنّ أيّ خطأ قراءةٍ عابر يحذف المفتاح بدل أن يُبلّغ عنه —
      // فيتحوّل عطلٌ مؤقّت إلى فقدٍ دائمٍ صامت. نُبقي سلوك 9.2.4.
      resetOnError: false,
    ),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );
  // مفتاحان منفصلان: الـmap نفسه + flag يقول هل العامل employee أم
  // admin. الـflag يحدّد سلوك `has()` لو الـmap فارغ:
  //   admin (flag=0)   → كل شي مسموح (افتراضي)
  //   employee (flag=1) → كل شي ممنوع إلا الـكلمات الموجودة بالـmap
  static const _kEmployeePerms = 'perms.employee_map';
  static const _kIsEmployee = 'perms.is_employee';
  /// ٨ نوفمبر — «موظّفٌ بأكثر من صفحة»: صفحات الموظّف (JSON) من `/api/v2/employees/me`.
  static const _kEmployeePages = 'perms.employee_pages';
  /// ٢ ديسمبر — «تابع لأكثر من مدير فرعي»: مدراء الموظّف (JSON) من `scopes` في `/api/v2/employees/me`.
  static const _kEmployeeScopes = 'perms.employee_scopes';
  /// «ما يراه الموظّف» (٢٣ نوفمبر): الأصناف المخفيّة عن الموظّف (JSON) من `hidden` في `/api/v2/employees/me`.
  static const _kEmployeeHidden = 'perms.employee_hidden';
  // Pro: قدرات المدير المعياريّة (subscribers.delete/show_password/…) من الساس.
  // المدير الفرعيّ فاعلٌ مقيَّد: الأزرار تُضبَط بهذه الخريطة، منفصلةً عن مسار
  // الموظّف. دلالةٌ مختلفة: مفتاحٌ **غير موجود** في الخريطة = مسموح (ميزةٌ
  // تطبيقيّةٌ لا يحكمها الساس)؛ موجودٌ = يُحترَم (false → يختفي الزرّ).
  static const _kManagerRestricted = 'perms.mgr_restricted';
  static const _kManagerCaps = 'perms.mgr_caps';

  /// مفاتيح أخرجها الخادم من خريطة قدرات الساس (١٨ أكتوبر، 1ac4fb2) فلا تُقرأ
  /// من خريطة **المدير** أبداً — ولو حملتها خريطةٌ محفوظة قبل ذلك أو ردُّ خادمٍ قديم:
  ///  • `reports.financial` — التقرير الماليّ والإيرادات من بياناتنا، والرصيد رصيد
  ///    المدير نفسه؛ لا وحدة الفوترة في الساس (prm_billing). مديرٌ فرعيّ بلاها
  ///    (admin@hhnn على next-gen) رأى رصيده وإيراداته «لا صلاحيّة».
  ///  • `self.2fa` — المصادقة الثنائيّة منّا لا من الساس.
  /// غياب المفتاح عند المدير = مسموح. والموظّف لا يُمَسّ: خريطته من عندنا.
  static const retiredManagerKeys = {'reports.financial', 'self.2fa'};

  static Map<String, bool> _dropRetired(Map<String, bool> caps) => {
        for (final e in caps.entries)
          if (!retiredManagerKeys.contains(e.key)) e.key: e.value,
      };

  // الذاكرة الجارية — نقرأ منها مباشرةً، ونحدّثها عند save/load.
  static Map<String, bool>? _cached;
  static bool _isEmployee = false;
  static List<EmployeePageRef> _pages = const [];
  static List<EmployeeScopeRef> _scopes = const [];
  static Set<String> _hidden = const {};
  static Map<String, bool>? _managerCaps;
  static bool _managerRestricted = false;
  static bool _loaded = false;
  static final ValueNotifier<int> _version = ValueNotifier<int>(0);

  /// تنبيه لكل listener (مثلاً Widget في MainShell) لمّا تتغيّر
  /// الصلاحيات. كل setEmployee/clearEmployee يبَمب القيمة.
  static ValueListenable<int> get changes => _version;

  static bool get isLoaded => _loaded;
  static bool get isEmployee => _isEmployee;

  /// ٨ نوفمبر — صفحات الموظّف (صفحتان فأكثر)، وإلّا [] — «صفحاتي» في سطر الشركة وورقتها ([HeaderSwitch]).
  static List<EmployeePageRef> get employeePages => _isEmployee ? _pages : const [];

  /// ٢ ديسمبر — مدراء الموظّف الفرعيّون (اثنان فأكثر)، وإلّا [] — «مدرائي» في سطر الشركة ([HeaderSwitch]) و«كل مدرائي».
  static List<EmployeeScopeRef> get employeeScopes => _isEmployee ? _scopes : const [];

  /// «ما يراه الموظّف» (٢٣ نوفمبر — المالك: «المدير يقدر يخلي الموظف ما يشوف الديون او ما يشوف اليوزرية … ضيف الهاتف … عدد
  /// المشتركين»): ما أخفاه المدير عن هذا الموظّف — debts · usernames · phones · counts · balance · prices. يقرّره الخادم (`hidden` في
  /// /employees/me: الميزة مفتوحةٌ لصفحته وصلاحيّته false) ويخفي هو الديون والهاتف والرصيد من ردوده؛ الشاشات تخفي اليوزر
  /// والأعداد وتكتب «مخفي» بمكان ما أخفاه. صاحب الحساب والمدير يريان كلّ شيء.
  static Set<String> get hidden => _isEmployee ? _hidden : const {};

  /// يرى الموظّف هذا الصنف؟ ([hidden]) — صاحب الحساب والمدير: دائماً.
  static bool sees(String category) => !_isEmployee || !_hidden.contains(category);

  /// يُستدعى مرّة واحدة عند بدء التشغيل (main / Splash). يقرأ
  /// المخزّن في الـsecure storage ويحمّله للذاكرة.
  static Future<void> init() async {
    if (_loaded) return;
    try {
      final flag = await _storage.read(key: _kIsEmployee);
      _isEmployee = flag == '1';
      final raw = await _storage.read(key: _kEmployeePerms);
      if (raw != null && raw.isNotEmpty) {
        final j = jsonDecode(raw);
        if (j is Map) {
          _cached = {
            for (final e in j.entries) e.key.toString(): e.value == true,
          };
        }
      }
      if (_isEmployee) {
        final praw = await _storage.read(key: _kEmployeePages);
        if (praw != null && praw.isNotEmpty) _pages = EmployeePageRef.listFrom(jsonDecode(praw));
        final sraw = await _storage.read(key: _kEmployeeScopes);
        if (sraw != null && sraw.isNotEmpty) _scopes = EmployeeScopeRef.listFrom(jsonDecode(sraw));
        final hraw = await _storage.read(key: _kEmployeeHidden);
        if (hraw != null && hraw.isNotEmpty) _hidden = hiddenFrom(jsonDecode(hraw));
      }
      // Pro: استعادة تقييد المدير كي يبقى بعد إعادة التشغيل/الدخول التلقائيّ
      // (وإلّا رجع المدير الفرعيّ كامل الصلاحيّات عند كلّ إقلاع).
      _managerRestricted =
          (await _storage.read(key: _kManagerRestricted)) == '1';
      final mraw = await _storage.read(key: _kManagerCaps);
      if (mraw != null && mraw.isNotEmpty) {
        final mj = jsonDecode(mraw);
        if (mj is Map) {
          // خريطةٌ حُفظت قبل أن يُخرج الخادم المفاتيح المتقاعدة تحملها false.
          _managerCaps = _dropRetired({
            for (final e in mj.entries) e.key.toString(): e.value == true,
          });
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('PermissionsService.init failed: $e');
    } finally {
      _loaded = true;
    }
  }

  /// يُستدعى بعد تسجيل الدخول (login_screen.dart) لجلب الصلاحيات من
  /// `/api/v2/employees/me` وحفظها. لو الـadmin (مو موظف) ينظّف
  /// الـcache + flag (employee=false → كل شي مسموح).
  ///
  /// يرجع `true` لو نجح الجلب وحُفظت الحالة، `false` لو فشلت الشبكة
  /// أو رجع response غير متوقّع. الـcaller (login flow) يستعملها ليقرر
  /// هل يكمل للـMainShell — لا نريد employee يدخل والـcache في حالة
  /// غير محدّدة (قد يرتفع لصلاحيات admin من بقايا جلسة سابقة).
  static Future<bool> refreshFromBackend() async {
    // صلاحيّات الجلسة المفتوحة — لها صراحةً (لا لقسم «الموظّفين» ظاهرٍ لشركةٍ أخرى ببادئته — مراجعة 179)
    final me = await CompanyRoute.runOpen(EmployeesApi.me);
    if (me == null) {
      // لا نُسقط الـcache الحالي — قد يكون فقط فشل شبكة. الـcaller يقرر.
      return false;
    }
    if (me.isEmployee && me.permissions != null) {
      // الصفحات قبل الحفظ: _saveEmployee يرفع [changes] فيُعاد رسم سطر الشركة بها
      _pages = me.pages;
      _scopes = me.scopes;
      try {
        if (_pages.isEmpty) {
          await _storage.delete(key: _kEmployeePages);
        } else {
          await _storage.write(key: _kEmployeePages, value: jsonEncode([for (final p in _pages) p.toJson()]));
        }
        if (_scopes.isEmpty) {
          await _storage.delete(key: _kEmployeeScopes);
        } else {
          await _storage.write(key: _kEmployeeScopes, value: jsonEncode([for (final x in _scopes) x.toJson()]));
        }
      } catch (e) {
        if (kDebugMode) debugPrint('PermissionsService.pages: $e');
      }
      await _saveEmployee(me.permissions!, hidden: me.hidden);
      // ١٤ ديسمبر — «اسم شركة الموظّف»: اسم الدليل لشركة صفحته بدل رمزها الداخليّ (جلسةٌ دخلت قبل الحقل تُصحَّح هنا).
      try {
        await ActiveCompany.applyEmployeeLabel(me.companyLabel, adminId: me.adminId);
      } catch (e) {
        if (kDebugMode) debugPrint('PermissionsService.companyLabel: $e');
      }
    } else {
      // admin = full access
      await _clearEmployee();
    }
    return true;
  }

  static Future<void> _saveEmployee(Map<String, bool> perms, {Set<String> hidden = const {}}) async {
    _isEmployee = true;
    _cached = Map<String, bool>.from(perms);
    _hidden = Set<String>.unmodifiable(hidden);
    await Future.wait([
      _storage.write(key: _kIsEmployee, value: '1'),
      _storage.write(key: _kEmployeePerms, value: jsonEncode(perms)),
      if (hidden.isEmpty) _storage.delete(key: _kEmployeeHidden) else _storage.write(key: _kEmployeeHidden, value: jsonEncode(hidden.toList()..sort())),
    ]);
    _version.value = _version.value + 1;
  }

  static Future<void> _clearEmployee() async {
    _isEmployee = false;
    _cached = null;
    _pages = const [];
    _scopes = const [];
    _hidden = const {};
    await Future.wait([
      _storage.delete(key: _kIsEmployee),
      _storage.delete(key: _kEmployeePerms),
      _storage.delete(key: _kEmployeePages),
      _storage.delete(key: _kEmployeeScopes),
      _storage.delete(key: _kEmployeeHidden),
    ]);
    _version.value = _version.value + 1;
  }

  /// Pro: يُستدعى بعد دخول **مديرٍ** (لا موظّف) لضبط قدراته المعياريّة من
  /// الساس. super-admin أو خريطةٌ فارغة → غير مقيَّد (كامل الصلاحيّات كما قبل).
  /// غيره → مقيَّد: أزرار الإجراءات المعياريّة تختفي حيث القيمة false. ويمسح
  /// حالة الموظّف لأنّ الفاعل مديرٌ لا موظّف.
  static Future<void> setManagerCapabilities({
    required bool isSuperAdmin,
    required Map<String, bool> canonical,
  }) async {
    _isEmployee = false;
    _cached = null;
    _pages = const [];
    _scopes = const [];
    _hidden = const {};
    // [retiredManagerKeys] لا تُحفظ ولا تُقرأ — فخريطةٌ لم يبقَ فيها غيرها فارغة.
    final caps = _dropRetired(canonical);
    if (isSuperAdmin || caps.isEmpty) {
      _managerRestricted = false;
      _managerCaps = null;
      await Future.wait([
        _storage.delete(key: _kIsEmployee),
        _storage.delete(key: _kEmployeePerms),
        _storage.delete(key: _kEmployeePages),
        _storage.delete(key: _kEmployeeScopes),
      _storage.delete(key: _kEmployeeScopes),
        _storage.delete(key: _kEmployeeHidden),
        _storage.delete(key: _kManagerRestricted),
        _storage.delete(key: _kManagerCaps),
      ]);
    } else {
      _managerRestricted = true;
      _managerCaps = caps;
      await Future.wait([
        _storage.delete(key: _kIsEmployee),
        _storage.delete(key: _kEmployeePerms),
        _storage.delete(key: _kEmployeePages),
        _storage.delete(key: _kEmployeeScopes),
      _storage.delete(key: _kEmployeeScopes),
        _storage.delete(key: _kEmployeeHidden),
        _storage.write(key: _kManagerRestricted, value: '1'),
        _storage.write(key: _kManagerCaps, value: jsonEncode(caps)),
      ]);
    }
    _version.value = _version.value + 1;
  }

  /// تُستدعى من فلو تسجيل الخروج (AuthStorage.clear). تمسح كل ما يخصّ هذا
  /// الفاعل (موظّف **أو** مدير) — لا نريد بقايا تظهر للحساب الجاي.
  static Future<void> clear() async {
    _isEmployee = false;
    _cached = null;
    _pages = const [];
    _scopes = const [];
    _hidden = const {};
    _managerRestricted = false;
    _managerCaps = null;
    await Future.wait([
      _storage.delete(key: _kIsEmployee),
      _storage.delete(key: _kEmployeePerms),
      _storage.delete(key: _kEmployeePages),
      _storage.delete(key: _kEmployeeScopes),
      _storage.delete(key: _kEmployeeHidden),
      _storage.delete(key: _kManagerRestricted),
      _storage.delete(key: _kManagerCaps),
    ]);
    _version.value = _version.value + 1;
  }

  /// منفذٌ للاختبار وحده: يضبط الحالة في الذاكرة بلا تخزينٍ آمن.
  ///
  /// ⚠️ **بلا هذا لا اختبارَ يكشف انحدار الحجب.** الخزنة الآمنة لا
  /// تعمل في `flutter test`، وكلّ الحرّاس كانت على **نصّ المصدر** —
  /// تُمسك حذف السطر ولا تُمسك منطقاً يكذب. (مراجعة الصلاحيّات
  /// ٢٠٢٦-١٠-٠٤)
  ///
  /// ولاحظ `_loaded = true`: قبل التحميل تُرجع `has` قيمة `true` لكلّ
  /// مفتاح (سطر 130)، فاختبارٌ ينسى ضبطه يرى كلّ الصلاحيّات ويمرّ كاذباً.
  ///
  /// والخريطة تُضبط كما هي، بلا إسقاط [retiredManagerKeys]: الاختبار يضبط ما
  /// يشاء ليفحص آليّة القفل نفسها؛ الإسقاط في [init] و[setManagerCapabilities].
  @visibleForTesting
  static void debugSet({
    required bool isEmployee,
    Map<String, bool> permissions = const {},
    bool managerRestricted = false,
    Map<String, bool> managerCaps = const {},
    List<EmployeePageRef> pages = const [],
    List<EmployeeScopeRef> scopes = const [],
    Set<String> hidden = const {},
  }) {
    _loaded = true;
    _isEmployee = isEmployee;
    _cached = isEmployee ? Map<String, bool>.from(permissions) : null;
    _pages = isEmployee ? pages : const [];
    _scopes = isEmployee ? scopes : const [];
    _hidden = isEmployee ? Set<String>.unmodifiable(hidden) : const {};
    _managerRestricted = !isEmployee && managerRestricted;
    _managerCaps =
        _managerRestricted ? Map<String, bool>.from(managerCaps) : null;
    _version.value = _version.value + 1;
  }

  /// يُعيد الحالة إلى «لم تُحمَّل» — لتنظيف الاختبارات بين الحالات.
  @visibleForTesting
  static void debugReset() {
    _loaded = false;
    _isEmployee = false;
    _cached = null;
    _pages = const [];
    _scopes = const [];
    _hidden = const {};
    _managerRestricted = false;
    _managerCaps = null;
    _version.value = _version.value + 1;
  }

  /// الفحص الرئيسي. مفتاح واحد:
  ///   • الـadmin (is_employee = false) → دائماً true.
  ///   • الـemployee → true إذا الـmap عنده هذا الـkey = true.
  /// لو الـservice ما تُحمَّل بعد (init لم تُنفَّذ) → نسمح افتراضياً
  /// (failover للسماح أفضل من إخفاء كل شي بدون قصد).
  static bool has(String key) {
    if (!_loaded) return true;
    if (_isEmployee) return _cached?[key] == true;
    if (_managerRestricted) {
      // المدير الفرعيّ: «التمديد» لا يُقفل أبداً على علم الساس (٢١ ديسمبر — المالك: «خلي التطبيق ما يقفل التمديد على المدراء
      // الفرعيّين»). قائمة الساس قد لا تصرّح بـprm_users_extend ومع ذلك يسمح الساس بالتمديد، والخادم لا يمنع المدير (قرار التنفيذ
      // للساس) — «لا رفض مسبق». «الكارتات» تبقى على القيمة الخام (canViewCards) فلا تُفتح بهذا الاستثناء.
      if (key == kExtend) return true;
      final caps = _managerCaps;
      // مفتاحٌ في خريطة الساس → احترم قيمته؛ غيره (ميزةٌ تطبيقيّة) → مسموح.
      if (caps != null && caps.containsKey(key)) return caps[key] == true;
      return true;
    }
    return true;
  }

  /// قيمة علم الساس الخام للمدير المقيَّد — بلا استثناء «التمديد» (٢١ ديسمبر). مفتاحٌ غائبٌ أو مديرٌ غير مقيَّد ⇒ مسموح، كـ[has].
  static bool _managerCapRaw(String key) {
    if (!_managerRestricted) return true;
    final caps = _managerCaps;
    if (caps != null && caps.containsKey(key)) return caps[key] == true;
    return true;
  }

  /// مفتاحٌ مفعّلٌ افتراضاً: موظّفٌ قديمٌ بلا المفتاح في صلاحيّاته المحفوظة يأخذ [missing] (كمحرّر الموظّفين: الكتالوج ثمّ المحفوظ).
  static bool _hasOr(String key, bool missing) {
    if (!_loaded) return true;
    if (!_isEmployee) return has(key);
    final c = _cached;
    if (c == null || !c.containsKey(key)) return missing;
    return c[key] == true;
  }

  // ── الفحصان بوجهين (٨ نوفمبر — المالك: «تفصله للموظف… بتخيره بوضع vpn او على الشبكه هم يكدر يختارهن الاثنين او واحد ع الاقل…
  //    الافتراضي يكون لديه صلاحيه على شبكه فقط»): على الشبكة مفعّلٌ افتراضاً، وعبر VPN بمفتاحه — والاثنان مطفآن ⇒ الميزة تختفي.
  //    الخادم يفرض ما عبر VPN (server/connVpn/agentRoutes.js). ──

  /// «ربط VPN»: صاحب الحساب، والموظّف بـ`conn_vpn.link`.
  static bool get canLinkVpn => !_isEmployee || has('conn_vpn.link');

  /// «عرض الكارتات» (١٣ ديسمبر — المالك: «افصلها وخليها صلاحيّة مستقلّة»): قسم «الكارتات» كان يُفتح بالتفعيل أو التمديد، فإطفاء
  /// التمديد (والتفعيل مطفأ) يُقفله. الموظّف الآن بمفتاحه [cardsKey]؛ صاحب الحساب كما كان ([cardsLegacyKeys])؛ وخادمٌ أقدم لا يرسل
  /// المفتاح ⇒ معناه القديم. الخادم يفرضه على مسارات الكارتات (server.js + جدول ايرث لنك).
  /// مفتاح «تمديد المشترك» — المدير الفرعيّ لا يُقفل عليه (انظر [has]).
  static const kExtend = 'subscribers.extend';
  static const cardsKey = 'cards.view';
  static const cardsLegacyKeys = <String>['subscribers.activate', 'subscribers.extend'];
  static bool get canViewCards {
    if (!_loaded) return true;
    // ٢١ ديسمبر: فتح «التمديد» للمدير الفرعيّ لا يُظهر «الكارتات» — نقرؤها بالقيمة الخام للساس (كما كانت قبل الاستثناء).
    if (!_isEmployee) return cardsLegacyKeys.any(_managerCapRaw);
    final c = _cached;
    if (c == null || !c.containsKey(cardsKey)) return hasAny(cardsLegacyKeys);
    return c[cardsKey] == true;
  }

  /// الفحص الشامل للأجهزة من الموبايل على شبكة الوكيل — `devices.deep_check` (مفعّلٌ افتراضاً).
  static bool get deepCheckNet => !_isEmployee || _hasOr('devices.deep_check', true);

  /// الفحص الشامل للأجهزة عبر VPN — `devices.deep_check_vpn` (مطفأ افتراضاً).
  static bool get deepCheckVpn => !_isEmployee || has('devices.deep_check_vpn');

  /// الفحص العامّ للمشتركين على الشبكة — `subscribers.check` (مفعّلٌ افتراضاً).
  static bool get subsCheckNet => !_isEmployee || _hasOr('subscribers.check', true);

  /// الفحص العامّ للمشتركين عبر VPN — `subscribers.vpn_check`، أو قسم «تنبيهات المشتركين» (زرّ «افحص الآن» منه، ٤ نوفمبر).
  static bool get subsCheckVpn => !_isEmployee || has('subscribers.vpn_check') || has('conn_alerts.use');

  /// «وضع VPN» بقسم الأجهزة (الممرّ): الفحص الشامل عبر VPN أو «ربط VPN».
  static bool get canDevicesVpn => !_isEmployee || has('devices.deep_check_vpn') || has('conn_vpn.link');

  // ── «صلاحيّات المصروفات» (١١ ديسمبر — المالك: «نقيده بس اضافة ما يقدر يمسح ولا يعدل»): أربعٌ بدل «المصروفات» الواحدة —
  //    العرض (reports.expenses) والإضافة والتعديل (ومعه المصروفات الثابتة) والحذف. جلسةٌ محفوظةٌ قبلها لا تحمل الثلاث ⇒ معنى
  //    «المصروفات» القديم (كلّها أو لا شيء) حتى تتحدّث من الخادم؛ والخادم يحكم على أيّ حال. ──

  static bool _expenseKey(String key) => _hasOr(key, has('reports.expenses'));

  /// عرض قائمة المصاريف كلّها ومجاميعها.
  static bool get canViewExpenses => has('reports.expenses');

  /// إضافة مصروف — وبلا «عرض» يرى ما أضافه هو وحده (الخادم: own_only).
  static bool get canAddExpense => _expenseKey('reports.expenses_add');

  /// تعديل مصروف وإدارة المصروفات الثابتة.
  static bool get canEditExpense => _expenseKey('reports.expenses_edit');

  /// حذف مصروف.
  static bool get canDeleteExpense => _expenseKey('reports.expenses_delete');

  /// قسم المصاريف يُفتح بالعرض أو بالإضافة وحدها.
  static bool get canOpenExpenses => canViewExpenses || canAddExpense;

  /// true إذا الـactor يملك واحدة على الأقل من المفاتيح.
  /// useful للشاشات اللي تجمع أكثر من tab/زر.
  static bool hasAny(Iterable<String> keys) {
    if (!_loaded) return true;
    if (_isEmployee) {
      for (final k in keys) {
        if (_cached?[k] == true) return true;
      }
      return false;
    }
    if (_managerRestricted) {
      for (final k in keys) {
        if (has(k)) return true;
      }
      return false;
    }
    return true;
  }

  /// true إذا الـactor يملك كل المفاتيح. شدّة الفحص للحالات التي
  /// تحتاج صلاحيات متعدّدة (مثلاً تعديل وحذف معاً).
  static bool hasAll(Iterable<String> keys) {
    if (!_loaded) return true;
    if (_isEmployee) {
      for (final k in keys) {
        if (_cached?[k] != true) return false;
      }
      return true;
    }
    if (_managerRestricted) {
      for (final k in keys) {
        if (!has(k)) return false;
      }
      return true;
    }
    return true;
  }
}

/// الأصناف المعروفة وحدها من قائمة الخادم (`hidden`) — غيرها يُتجاهل (خادمٌ أحدث لا يُخفي ما لا تعرف الشاشات إخفاءه).
Set<String> hiddenFrom(Object? raw) => raw is List
    ? {for (final e in raw) if (kSeeCategories.contains(e?.toString())) e.toString()}
    : const {};

/// «ما يراه الموظّف»: الأصناف الستّة (debts · usernames · phones · counts · balance · prices).
/// prices = «يرى سعر الباقة وكلفتها» (٣٠ نوفمبر): المبلغ المطلوب والسعر والخصم وكلفة الباقة والأرباح — للشاشات وحدها.
const kSeeCategories = {'debts', 'usernames', 'phones', 'counts', 'balance', 'prices'};

/// Alias قصيرة لتقصير الاستعمال:
///   Perms.has('subscribers.view')
typedef Perms = PermissionsService;
