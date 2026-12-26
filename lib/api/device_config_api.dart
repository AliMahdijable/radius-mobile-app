import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'company_route.dart';
import '../models/device_health.dart';
import '../services/merged_mode.dart';
import '../services/permissions_service.dart';

/// Per-subscriber CPE credentials override. When non-null fields are
/// present, they take precedence over the admin-wide defaults during
/// the device probe credential chain.
class DeviceConfig {
  const DeviceConfig({
    this.deviceType,
    this.username,
    this.password,
    this.customIp,
    this.notes,
    this.secondAddress,
    this.secondUsername,
    this.secondPassword,
  });
  final DeviceKind? deviceType;
  final String? username;
  final String? password;

  /// عنوان الجهاز بدل آيبي الجلسة: «IP» أو «IP:منفذ»، أو «:منفذ» وحده = آيبي الجلسة بهذا المنفذ (راوترٌ يدير عن بعد على 8080).
  final String? customIp;
  final String? notes;

  /// «الجهاز الثاني» (نانو + راوتر، ١٢ نوفمبر — المالك: «فالكارت يطلع معلومات نانو ومعلومات راوترته»): عنوانٌ ثانٍ يُفحص مع الأوّل.
  /// «:منفذ» = آيبي جلسة المشترك بهذا المنفذ (الاتّصال على النانو والراوتر خلفه ببورت فورورد)، أو «IP[:منفذ]» (الاتّصال على الراوتر
  /// والنانو بآيبي ثابت). null = لا جهاز ثانٍ.
  final String? secondAddress;
  final String? secondUsername;
  final String? secondPassword;

  bool get hasSecond => (secondAddress ?? '').trim().isNotEmpty;

  /// إعداد الجهاز الثاني بشكل إعدادٍ عاديّ (اعتماده وحده، النوع تلقائيّ، عنوانه في [customIp]) — ليمرّ في مسار الفحص نفسه.
  DeviceConfig get asSecond => DeviceConfig(username: secondUsername, password: secondPassword, customIp: secondAddress);

  static DeviceConfig fromJson(Map<String, dynamic> j) => DeviceConfig(
        deviceType: deviceKindFromString(j['deviceType']?.toString()),
        username: _nullIfBlank(j['username']?.toString()),
        password: _nullIfBlank(j['password']?.toString()),
        customIp: _nullIfBlank(j['customIp']?.toString()),
        notes: _nullIfBlank(j['notes']?.toString()),
        secondAddress: _nullIfBlank(j['secondAddress']?.toString()),
        secondUsername: _nullIfBlank(j['secondUsername']?.toString()),
        secondPassword: _nullIfBlank(j['secondPassword']?.toString()),
      );

  Map<String, dynamic> toPutJson() => {
        if (deviceType != null) 'deviceType': deviceKindToString(deviceType!),
        if (username != null) 'username': username,
        if (password != null) 'password': password,
        if (customIp != null) 'customIp': customIp,
        // Always send notes (even null) so clearing it persists.
        'notes': notes,
        // الجهاز الثاني يُرسل دائماً (فراغه مسح) — الخادم لا يمسّه إلّا حين تحمل الطلب مفاتيحه، فنسخةٌ قديمة لا تمحوه.
        'secondAddress': secondAddress ?? '',
        'secondUsername': secondUsername ?? '',
        'secondPassword': secondPassword ?? '',
      };

  bool get isEmpty =>
      deviceType == null &&
      (username == null || username!.isEmpty) &&
      (password == null || password!.isEmpty) &&
      (customIp == null || customIp!.isEmpty) &&
      (notes == null || notes!.isEmpty) &&
      !hasSecond &&
      (secondUsername == null || secondUsername!.isEmpty) &&
      (secondPassword == null || secondPassword!.isEmpty);
}

/// يوزر/باسورد جهاز — الاعتمادان الإضافيّان لكلّ نوع (⑦، ٢٩ أكتوبر).
class DeviceCred {
  const DeviceCred(this.username, this.password);
  final String username;
  final String password;

  /// [{username, password}] من الخادم: اليوزر الفارغ يُسقط، ولحدّ [AdminDeviceDefaults.maxExtra].
  static List<DeviceCred> listFrom(Object? raw) {
    if (raw is! List) return const [];
    final out = <DeviceCred>[];
    for (final e in raw) {
      if (e is! Map) continue;
      final u = e['username']?.toString().trim() ?? '';
      if (u.isEmpty) continue;
      out.add(DeviceCred(u, e['password']?.toString() ?? ''));
      if (out.length >= AdminDeviceDefaults.maxExtra) break;
    }
    return List.unmodifiable(out);
  }

  Map<String, dynamic> toJson() => {'username': username, 'password': password};

  @override
  bool operator ==(Object other) =>
      other is DeviceCred && other.username == username && other.password == password;

  @override
  int get hashCode => Object.hash(username, password);
}

/// Admin-wide defaults for the two protocols. Empty fields fall back
/// to the library hard-coded values (telecomadmin/admintelecom, ubnt/ubnt).
///
/// TP-Link (Pharos، ١٠ نوفمبر — المالك: «صنف جديد من النانوات tplink يحتاج نضيفه ضمن الاعتمادات»): نوعٌ ثالث بلا افتراض
/// مصنّع — الجهاز يعدّ المحاولات الغلط ويقفل صفحته عند عشر، فلا يُجرَّب عليه إلّا ما كتبه الوكيل.
class AdminDeviceDefaults {
  const AdminDeviceDefaults({
    this.ontUsername,
    this.ontPassword,
    this.ubntUsername,
    this.ubntPassword,
    this.tplinkUsername,
    this.tplinkPassword,
    this.ontExtra = const [],
    this.ubntExtra = const [],
    this.tplinkExtra = const [],
    this.tprouterPassword,
    this.tprouterExtra = const [],
    this.mikrotikUsername,
    this.mikrotikPassword,
    this.mikrotikExtra = const [],
    this.ruijiePassword,
    this.ruijieExtra = const [],
    this.ruijieSupported = false,
    this.genericUsername,
    this.genericPassword,
    this.genericExtra = const [],
    this.genericSupported = false,
  });
  final String? ontUsername;
  final String? ontPassword;
  final String? ubntUsername;
  final String? ubntPassword;
  final String? tplinkUsername;
  final String? tplinkPassword;

  /// ⑦ (المالك ٢٩ أكتوبر: «مرات عدهم أكثر من يوزر وباسورد موحّد»): لحدّ اعتمادين إضافيّين لكلّ نوع — الفحص
  /// يجرّبهما بالترتيب بعد الأوّل ويحفظ الناجح لكلّ جهاز.
  final List<DeviceCred> ontExtra;
  final List<DeviceCred> ubntExtra;
  final List<DeviceCred> tplinkExtra;

  /// راوتر TP-Link الحديث «Agile» (Archer وأخواته، ١١ نوفمبر) يدخل بكلمة سرٍّ محلّيّة **بلا يوزر** (يفسد الهاش لو أُضيف يوزر) —
  /// فاعتماده هنا كلمات سرٍّ فقط، مستقلّةٌ عن قائمة [tplinkExtra] ذات اليوزر (CPE Pharos والكلاسيكيّ). الأولى + [maxExtra] إضافيّة.
  final String? tprouterPassword;
  final List<String> tprouterExtra;

  /// ميكروتك عند المشترك (نانو وراوتر، ١٦ نوفمبر — المالك: «نضيفلها اعتمادات»): يوزر وباسورد، الأوّل + [maxExtra] إضافيّة — بلا
  /// افتراض مصنّع (قواعد الحظر تعدّ الدخول الغلط). كلمة السرّ قد تكون فارغة (admin بلا كلمة) — تُرسل كما هي.
  final String? mikrotikUsername;
  final String? mikrotikPassword;
  final List<DeviceCred> mikrotikExtra;

  /// راوتر Ruijie Reyee (٢١ ديسمبر — المالك: «لاتنسى الجهاز يقره من الادخالات مال اجهزه نضيف قسم الروجي»): كلمات سرٍّ وحدها (دخول
  /// Reyee بلا يوزر)، الأولى + [maxExtra] إضافيّة — قسمٌ مستقلّ. [ruijieSupported]: الخادم يعلن أنّه يحفظ المجموعة (`groups` في GET)
  /// — بلاه لا قسمٌ يُعرض ولا مفتاحٌ يُرسل (حفظٌ لا يُخزَّن يضيع بصمت).
  final String? ruijiePassword;
  final List<String> ruijieExtra;
  final bool ruijieSupported;

  /// «راوترات أخرى» (٢٦ ديسمبر — «الكاشف»، server/cpeRecipes.js): يوزر + كلمة مرور عامّان تجرّبهما وصفات الخادم على نوعٍ لا قارئ
  /// مدمج له، الأوّل + [maxExtra] إضافيّة. [genericSupported]: الخادم يعلن حفظ المجموعة (`groups` في GET) — بلاه لا قسمٌ يُعرض ولا
  /// مفتاحٌ يُرسل (حفظٌ لا يُخزَّن يضيع بصمت).
  final String? genericUsername;
  final String? genericPassword;
  final List<DeviceCred> genericExtra;
  final bool genericSupported;

  static const int maxExtra = 2;

  static const empty = AdminDeviceDefaults();

  static AdminDeviceDefaults fromJson(Map<String, dynamic> j, {bool ruijieSupported = false, bool genericSupported = false}) =>
      AdminDeviceDefaults(
        ontUsername: _nullIfBlank(j['ontUsername']?.toString()),
        ontPassword: _nullIfBlank(j['ontPassword']?.toString()),
        ubntUsername: _nullIfBlank(j['ubntUsername']?.toString()),
        ubntPassword: _nullIfBlank(j['ubntPassword']?.toString()),
        tplinkUsername: _nullIfBlank(j['tplinkUsername']?.toString()),
        // كلمة السرّ كما هي (لا تُقصّ): فراغٌ في أوّلها أو آخرها جزءٌ منها، وقصّه = محاولة غلط تُحسب على الجهاز.
        tplinkPassword: (j['tplinkPassword']?.toString() ?? '').isEmpty ? null : j['tplinkPassword'].toString(),
        ontExtra: DeviceCred.listFrom(j['ontExtra']),
        ubntExtra: DeviceCred.listFrom(j['ubntExtra']),
        tplinkExtra: DeviceCred.listFrom(j['tplinkExtra']),
        tprouterPassword:
            (j['tprouterPassword']?.toString() ?? '').isEmpty ? null : j['tprouterPassword'].toString(),
        tprouterExtra: _passwordList(j['tprouterExtra']),
        mikrotikUsername: _nullIfBlank(j['mikrotikUsername']?.toString()),
        mikrotikPassword: (j['mikrotikPassword']?.toString() ?? '').isEmpty ? null : j['mikrotikPassword'].toString(),
        mikrotikExtra: DeviceCred.listFrom(j['mikrotikExtra']),
        ruijiePassword: (j['ruijiePassword']?.toString() ?? '').isEmpty ? null : j['ruijiePassword'].toString(),
        ruijieExtra: _passwordList(j['ruijieExtra']),
        ruijieSupported: ruijieSupported,
        genericUsername: _nullIfBlank(j['genericUsername']?.toString()),
        genericPassword: (j['genericPassword']?.toString() ?? '').isEmpty ? null : j['genericPassword'].toString(),
        genericExtra: DeviceCred.listFrom(j['genericExtra']),
        genericSupported: genericSupported,
      );

  /// قائمة كلمات سرٍّ (نصوص غير فارغة) لحدّ [maxExtra] — كلمة السرّ كما هي بلا قصّ.
  static List<String> _passwordList(Object? raw) {
    if (raw is! List) return const [];
    final out = <String>[];
    for (final e in raw) {
      final p = e?.toString() ?? '';
      if (p.isEmpty) continue;
      out.add(p);
      if (out.length >= maxExtra) break;
    }
    return List.unmodifiable(out);
  }

  /// يُرسل القوائم دائماً (ولو فارغة): هذه النسخة تملك القائمة كاملةً — والخادم لا يلمس ما لا يصله مفتاحه (نسخةٌ أقدم لا
  /// تعرف TP-Link لا تمسح اعتماده).
  Map<String, dynamic> toJson() => {
        'ontUsername': ontUsername,
        'ontPassword': ontPassword,
        'ubntUsername': ubntUsername,
        'ubntPassword': ubntPassword,
        'tplinkUsername': tplinkUsername,
        'tplinkPassword': tplinkPassword,
        'ontExtra': [for (final c in ontExtra) c.toJson()],
        'ubntExtra': [for (final c in ubntExtra) c.toJson()],
        'tplinkExtra': [for (final c in tplinkExtra) c.toJson()],
        'tprouterPassword': tprouterPassword,
        'tprouterExtra': tprouterExtra,
        'mikrotikUsername': mikrotikUsername,
        'mikrotikPassword': mikrotikPassword,
        'mikrotikExtra': [for (final c in mikrotikExtra) c.toJson()],
        // مفتاحا Ruijie حين يحفظهما الخادم وحده ([ruijieSupported]) — وحينها دائماً (ولو فارغين): هذه النسخة تملك القائمة.
        if (ruijieSupported) 'ruijiePassword': ruijiePassword,
        if (ruijieSupported) 'ruijieExtra': ruijieExtra,
        // «راوترات أخرى» (generic) حين يحفظها الخادم وحده — وحينها دائماً (ولو فارغة): هذه النسخة تملك القائمة.
        if (genericSupported) 'genericUsername': genericUsername,
        if (genericSupported) 'genericPassword': genericPassword,
        if (genericSupported) 'genericExtra': [for (final c in genericExtra) c.toJson()],
      };
}

String? _nullIfBlank(String? s) {
  if (s == null) return null;
  final t = s.trim();
  return t.isEmpty ? null : t;
}

class DeviceConfigApi {
  // مطلب المستخدم 2026-07-12: كاش 5د لـfetchConfig. v1 يستعمل Riverpod
  // family provider اللي يكاش تلقائياً؛ v2 كان يعمل network call لكل
  // مشترك في كل wave (500 مشترك × poll 5s = 6000 request/min).
  // الآن كاش يُلغى عند saveConfig/resetConfig.
  static final _cache = <String, _CachedConfig>{};
  static const _cacheTtl = Duration(minutes: 5);

  /// مفتاح كاشٍ لـ[s] (يوزر أو عنوان): [s] وحده في الوضع العاديّ كما كان حرفاً، و`<الشركة>|s` لصفٍّ من «كل الشركات» —
  /// اليوزر والعنوان فريدان داخل الساس الواحد وحده، فلا يلبس إعدادُ مشتركٍ أو قراءةُ جهازه مشتركاً بالاسم نفسه في شركةٍ أخرى.
  static String scoped(String? company, String s) =>
      company == null || company.isEmpty ? s : '$company|$s';

  /// «كل الشركات»: قراءةٌ موجَّهة فشلت لشركةٍ ⇒ لا نداء آخر لإعدادات أجهزتها دقيقةً. ميزانيّة الحساب للنداءات الموجَّهة
  /// (٦٠٠ لكلّ ١٠ دقائق، ٦ معاً) تتقاسمها القوائم والعمليّات، وموجة فحصٍ على شركةٍ تعذّرت كانت ستنفقها كلّها بطلبٍ لكلّ
  /// مشترك. الوضع العاديّ بلا قاطع كما كان.
  static final _routedDownAt = <String, DateTime>{};
  static const _routedRetry = Duration(minutes: 1);

  static bool routedDown(String? company) {
    if (company == null) return false;
    final at = _routedDownAt[company];
    return at != null && DateTime.now().difference(at) < _routedRetry;
  }

  static void noteRoutedFailure(String? company) {
    if (company != null) _routedDownAt[company] = DateTime.now();
  }

  /// موظّفٌ بلا صلاحيّة الأجهزة (٤ نوفمبر — جولة فحص الخادم: ~١٠ آلاف ردّ 403 يوميّاً من ٣–٤ أجهزة): الخادم يرفض إعداد جهاز
  /// المشترك (devices.view/monitor/manage) والتطبيق كان يسأل عن كلّ مشترك كلّ ٥ دقائق مع كلّ موجة فحص. الآن: لا نداء بلا
  /// الصلاحيّة، ورفضٌ 403 من الخادم يُحفظ للحساب كلّه نصف ساعة (الصلاحيّة للحساب لا للمشترك) — للشركة المفتوحة وحدها؛ صفوف
  /// «كل الشركات» لها قاطعها ([routedDown]).
  static const devicePerms = ['devices.view', 'devices.monitor', 'devices.manage'];
  static const _deniedFor = Duration(minutes: 30);
  static DateTime? _deniedAt;

  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  static bool _blocked(String? company) {
    if (company != null) return false;
    if (!Perms.hasAny(devicePerms)) return true;
    final at = _deniedAt;
    return at != null && now().difference(at) < _deniedFor;
  }

  static void _noteDenied(String? company, int? status) {
    if (company == null && status == 403) _deniedAt = now();
  }

  /// الحساب بلا أيّ صلاحيّةٍ للأجهزة (موظّف) — ليُسمّى سبب تعذّر القراءة في ورقة الإعداد «لا صلاحيّة» لا «أعد المحاولة».
  /// للشرح بعد رفض الخادم وحده: [fetchFresh] يسأل الخادم دائماً ولا يرفض بها مسبقاً.
  static bool get lacksPermission => !Perms.hasAny(devicePerms);

  /// GET /api/subscribers/:username/device — per-subscriber override.
  /// Returns an empty DeviceConfig when the subscriber has none pinned.
  /// Returns null on hard errors (network/auth) so the caller can
  /// degrade gracefully.
  ///
  /// يستفيد من كاش 5 دقائق للـwaves المتكرّرة (silent refresh).
  /// [company]: صفٌّ من «كل الشركات» — يُقرأ إعداده من شركته (موجَّهاً) لا من الشركة المفتوحة.
  static Future<DeviceConfig?> fetchConfig(String username,
      {String? company}) async {
    if (username.trim().isEmpty) return const DeviceConfig();
    final key = scoped(company, username.trim());
    final now = DateTime.now();
    final cached = _cache[key];
    if (cached != null && now.difference(cached.at) < _cacheTtl) {
      return cached.cfg;
    }
    if (routedDown(company)) return const DeviceConfig();
    if (_blocked(company)) return const DeviceConfig();
    try {
      final r = await CompanyRoute.run(
        company,
        () => ApiClient.dio.get<Map<String, dynamic>>(
          '/api/subscribers/$username/device',
        ),
      );
      _noteDenied(company, r.statusCode);
      final body = r.data ?? const {};
      // «كل الشركات»: رفضٌ موجَّه (409 COMPANY_*، 429 الضغط — والعميل يعدّ ما دون 500 نجاحاً) ليس «لا إعداد»: لا يُحفظ
      // ويفتح القاطع. الوضع العاديّ كما كان (الرفض يُحفظ فارغاً خمس دقائق).
      if (company != null && body['success'] != true) {
        noteRoutedFailure(company);
        return const DeviceConfig();
      }
      DeviceConfig cfg = const DeviceConfig();
      if (body['success'] == true) {
        final dev = body['device'];
        if (dev is Map) {
          cfg = DeviceConfig.fromJson(Map<String, dynamic>.from(dev));
        }
      }
      _cache[key] = _CachedConfig(cfg, now);
      return cfg;
    } catch (_) {
      noteRoutedFailure(company);
      return const DeviceConfig();
    }
  }

  /// قراءةٌ **طازجة** لورقة «إعدادات جهاز المشترك» (١٥ نوفمبر — المالك: «من اخزن الاعتماد يدوي مجرد اخرج وادخل يروح الحفظ»):
  /// تتخطّى كاش الخمس دقائق، وتُرجع `null` حين **تعذّرت** القراءة (شبكة، رفض، ردٌّ غير ناجح) — لا إعداداً فارغاً.
  ///
  /// [fetchConfig] يردّ فارغاً عند التعذّر (الفحص يمضي بالافتراضات)، وهذا لا يصلح لورقةٍ تحفظ: «حفظ وفحص» فوق حقولٍ فارغةٍ
  /// سببها تعذّر القراءة — أو كاشٌ قديم وجهازٌ آخر حفظ بعده — يمسح ما هو محفوظ (الخادم يكتب الحقول كلّها). نجاحها يحدّث الكاش.
  ///
  /// [company] (الدفعة ب، ٢١ نوفمبر): صفٌّ من «كل الشركات» ⇒ القراءة موجَّهةٌ لشركته ومخبؤها بمفتاحها؛ بلا مفتاح كما كان حرفاً.
  static Future<DeviceConfig?> fetchFresh(String username, {String? company}) async {
    final u = username.trim();
    if (u.isEmpty) return const DeviceConfig();
    try {
      final r = await CompanyRoute.run(
          company, () => ApiClient.dio.get<Map<String, dynamic>>('/api/subscribers/$username/device'));
      _noteDenied(company, r.statusCode);
      final body = r.data ?? const {};
      if (body['success'] != true) return null;
      final dev = body['device'];
      final cfg = dev is Map ? DeviceConfig.fromJson(Map<String, dynamic>.from(dev)) : const DeviceConfig();
      _cache[scoped(company, u)] = _CachedConfig(cfg, DateTime.now());
      return cfg;
    } catch (_) {
      return null;
    }
  }

  /// يُستدعى بعد saveConfig/resetConfig حتى الـprobe التالي يستعمل
  /// الاعتمادات الجديدة بدلاً من الكاش القديم.
  static void invalidateCache(String username, {String? company}) {
    _cache.remove(scoped(company, username.trim()));
  }

  /// يُستدعى عند logout حتى admin جديد لا يقرأ رواسب config للأدمن السابق.
  static void clearAllCaches() {
    _cache.clear();
    _routedDownAt.clear();
    _deniedAt = null;
  }

  /// مطلب المستخدم 2026-07-12: batch prime قبل probe wave. يجلب configs
  /// كل الـusernames بـcall واحد ويعبّئ الكاش. لو الـbackend ما يدعم
  /// الـbatch endpoint، يفشل بصمت (fallback على الـfetchConfig الفردي).
  ///
  /// آمن للاستدعاء المتكرّر: يتخطّى الـusernames اللي في الكاش أصلاً.
  /// قراءةٌ **متزامنة** من الكاش — بلا أيّ رحلة شبكيّة.
  ///
  /// تُرجع `null` حين لا يكون هذا المستخدم في الكاش أو شاخ سجلّه، و
  /// `DeviceConfig()` فارغاً حين يكون مفحوصاً ولا إعداد له. والفرق
  /// بينهما جوهريّ لمن يبني عليه قراراً: «لا أعرف» ليست «لا يوجد».
  /// يُشيّخ كلّ المخبأ بمدّة — للاختبار وحده (موجةٌ أطول من عمر المخبأ بلا انتظار خمس دقائق).
  @visibleForTesting
  static void debugAgeAll(Duration by) {
    for (final k in _cache.keys.toList()) {
      final c = _cache[k]!;
      _cache[k] = _CachedConfig(c.cfg, c.at.subtract(by));
    }
  }

  /// ٢٤ نوفمبر (N+1): لإعداد هذا المشترك نسخةٌ طازجة في المخبأ؟ — موجة الفحص تجدّد دفعة ما شاخ بطلبٍ واحد قبل فحصه.
  static bool isFresh(String username, {String? company}) => peekConfig(username, company: company) != null;

  static DeviceConfig? peekConfig(String username, {String? company}) {
    if (username.trim().isEmpty) return null;
    final c = _cache[scoped(company, username.trim())];
    if (c == null) return null;
    if (DateTime.now().difference(c.at) >= _cacheTtl) return null;
    return c.cfg;
  }

  /// يُرجع `true` حين يصير الكاش **مرجعاً موثوقاً** لهؤلاء المستخدمين
  /// — أي أنّ غياب الإعداد عن الكاش يعني حقّاً أنّه لا إعداد له.
  ///
  /// ⚠️ وهذا ليس ترفاً: من يبني ترشيحاً على الكاش يجب أن يعرف الفرق
  /// بين «سألنا فلم نجد» و«لم نسأل أصلاً». وكانت الدالّة تبتلع كلّ
  /// فشلٍ صامتةً وتُرجع `void`، فيبدو الفشل نجاحاً — ومن يُرشّح عندها
  /// يُسقط كلّ من له إعدادٌ محفوظ.
  ///
  /// [company]: صفوف شركةٍ واحدة من «كل الشركات» — الدفعة موجَّهةٌ لها ومفاتيح كاشها بها.
  static Future<bool> warmBatch(List<String> usernames,
      {String? company}) async {
    if (usernames.isEmpty) return true;
    final now = DateTime.now();
    final needed = <String>[];
    for (final u in usernames) {
      final key = u.trim();
      if (key.isEmpty) continue;
      final cached = _cache[scoped(company, key)];
      if (cached != null && now.difference(cached.at) < _cacheTtl) continue;
      needed.add(key);
    }
    if (needed.isEmpty) return true; // الكاش يغطّيهم سلفاً
    if (routedDown(company)) return false;
    if (_blocked(company)) return false;
    try {
      // نُقسّم لدفعات صغيرة (100/دفعة) لتفادي URL/body ضخم.
      for (var i = 0; i < needed.length; i += 100) {
        final chunk = needed.skip(i).take(100).toList();
        final r = await CompanyRoute.run(
          company,
          () => ApiClient.dio.post<Map<String, dynamic>>(
            '/api/v2/subscribers/device-batch',
            data: {'usernames': chunk},
          ),
        );
        _noteDenied(company, r.statusCode);
        final body = r.data ?? const {};
        final configs = body['configs'];
        if (body['success'] != true || configs is! Map) {
          // backend لا يدعم أو رفض — وفي «كل الشركات» يفتح القاطع (رفضٌ موجَّه بلا استثناء)
          noteRoutedFailure(company);
          return false;
        }
        for (final entry in configs.entries) {
          final key = entry.key.toString();
          final val = entry.value;
          DeviceConfig cfg = const DeviceConfig();
          if (val is Map) {
            cfg = DeviceConfig.fromJson(Map<String, dynamic>.from(val));
          }
          _cache[scoped(company, key)] = _CachedConfig(cfg, now);
        }
        // usernames اللي لم يرجعوا في الـconfigs = ما عندهم override.
        // نُخزّن DeviceConfig() فارغ لهم حتى ما نعيد fetch لاحقاً.
        final returned = (configs).keys.map((k) => k.toString()).toSet();
        for (final u in chunk) {
          if (!returned.contains(u)) {
            _cache[scoped(company, u)] =
                _CachedConfig(const DeviceConfig(), now);
          }
        }
      }
      return true;
    } catch (_) {
      // Backend endpoint غير موجود أو خطأ شبكة — تجاهل، الـfetchConfig
      // الفردي يبقى الطريق الاحتياطي. لكنّ الكاش **ليس مرجعاً** الآن.
      noteRoutedFailure(company);
      return false;
    }
  }

  /// يتقدّم بعد كلّ حفظٍ أو مسحٍ لإعداد جهاز مشترك — كرت «الجهاز الثاني» يعيد السؤال به (يظهر/يختفي بلا إعادة فتح الصفحة).
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// PUT /api/subscribers/:username/device — saves override.
  ///
  /// «كل الشركات» (الدفعة ب، ٢١ نوفمبر — الخادم 342c96b): صفٌّ بمفتاح [company] ⇒ الحفظ موجَّهٌ لشركته بمرجع نافذة مشتركه
  /// (الخادم يطابق يوزر المسار بيوزر النافذة حرفاً؛ [idx] يفتح النافذة إن لم تُفتح — [MergedOps.writeAt]). بلا مفتاح كما كان حرفاً.
  /// مرجعٌ انتهى بالخادم (صفحة المشترك مفتوحة أكثر من ٢٠ دقيقة) ⇒ تُقرأ النافذة من جديد ويُعاد الحفظ مرّة ([MergedOps.writeAtRenewing]).
  static Future<bool> saveConfig(String username, DeviceConfig cfg, {String? company, String? idx}) async {
    try {
      final r = await MergedOps.writeAtRenewing(
        company,
        idx,
        () => ApiClient.dio.put<Map<String, dynamic>>(
          '/api/subscribers/$username/device',
          data: cfg.toPutJson(),
        ),
      );
      final ok = r.data?['success'] == true;
      if (ok) {
        invalidateCache(username, company: company);
        revision.value++;
      }
      return ok;
    } catch (_) {
      return false;
    }
  }

  /// DELETE /api/subscribers/:username/device — drops the override
  /// so the probe falls through to admin defaults + library defaults. [company]/[idx] كـ[saveConfig].
  static Future<bool> resetConfig(String username, {String? company, String? idx}) async {
    try {
      final r = await MergedOps.writeAtRenewing(
        company,
        idx,
        () => ApiClient.dio.delete<Map<String, dynamic>>(
          '/api/subscribers/$username/device',
        ),
      );
      final ok = r.data?['success'] == true;
      if (ok) {
        invalidateCache(username, company: company);
        revision.value++;
      }
      return ok;
    } catch (_) {
      return false;
    }
  }
}

class _CachedConfig {
  const _CachedConfig(this.cfg, this.at);
  final DeviceConfig cfg;
  final DateTime at;
}

class AdminDeviceDefaultsApi {
  /// One fetch per session at most — but we don't cache here; the
  /// DeviceProbeApi memoizes the resolved credentials inline since it
  /// already runs serially per IP.
  static Future<AdminDeviceDefaults> fetch() async =>
      await tryFetch() ?? AdminDeviceDefaults.empty;

  /// [fetch] بلا ابتلاع الفشل: `null` حين تعذّرت القراءة (شبكة/رفض)، و`empty` حين لا افتراضات محفوظة. والفرق لمن يحفظ
  /// النتيجة: «لا يوجد» يُحفظ للجلسة، و«لم نعرف» لا يُحفظ («كل الشركات»: جلسة الشركة قد تعود بعد دقيقة).
  static Future<AdminDeviceDefaults?> tryFetch() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/admin/device-defaults',
      );
      final body = r.data ?? const {};
      if (body['success'] != true) return null;
      // المجموعات التي يحفظها الخادم (٢١ ديسمبر) — خادمٌ أقدم لا يعلنها ⇒ لا قسم Ruijie ولا «راوترات أخرى».
      final groups = body['groups'];
      final ruijie = groups is List && groups.contains('ruijie');
      final generic = groups is List && groups.contains('generic');
      final d = body['defaults'];
      if (d is! Map) {
        return ruijie || generic
            ? AdminDeviceDefaults(ruijieSupported: ruijie, genericSupported: generic)
            : AdminDeviceDefaults.empty;
      }
      return AdminDeviceDefaults.fromJson(Map<String, dynamic>.from(d), ruijieSupported: ruijie, genericSupported: generic);
    } catch (_) {
      return null;
    }
  }

  /// PUT /api/admin/device-defaults — saves the 4 fields. Returns true
  /// on success so the caller can show a confirmation snackbar.
  static Future<bool> save(AdminDeviceDefaults d) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>(
        '/api/admin/device-defaults',
        data: d.toJson(),
      );
      return r.data?['success'] == true;
    } catch (_) {
      return false;
    }
  }
}
