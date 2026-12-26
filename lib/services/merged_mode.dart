import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/account_api.dart';
import '../api/auth_api.dart';
import '../api/api_client.dart';
import '../api/big_subscribers_api.dart';
import '../api/company_route.dart';
import '../api/employee_merged_api.dart';
import '../api/subscribers_api.dart';
import '../models/merged_company.dart';
import '../models/subscriber.dart';
import 'account_service.dart';
import 'active_company.dart';
import 'auth_storage.dart';
import 'connection_alerts.dart';
import 'employee_session.dart';
import 'merged_bell.dart';
import 'merged_rows.dart';
import 'subscriber_marks.dart';
import 'permissions_service.dart';
import 'employee_visibility.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «كل الشركات» في التطبيق (٢١ أكتوبر، المالك: «ابدي بيها خل نكملها» — تصميمنا): الرئيسية والمشتركين تعرض شركات حساب Pro
/// كلّها معاً، والعمليّات على المشترك تُنفَّذ في مكانها — كلّ نداءٍ موجَّهٌ لشركة صفّه بتوكن الحساب وحده (CompanyRoute).
/// صاحب الحساب حين يفتحه الخادم (routing) ولحسابه شركتان صالحتان فأكثر. الجلسة المفتوحة تبقى كما هي: الأجهزة و«قوائم أخرى»
/// لها، والخروج من الوضع لا يمسح شيئاً.
///
/// **«كل الصفحات» للموظّف** (٩ نوفمبر — المالك: «الموظف… يشوف كل الصفحات مثل المدير… حاله حال المدير حسب الصلاحيات
/// المعطاه اله»): موظّفٌ مربوطٌ بصفحتين فأكثر يرى صفحاته بالشاشات نفسها — صفحاته من خادمنا بتوكنه
/// ([EmployeeMergedApi]، لا حساب له)، وكلّ طلبٍ موجَّهٍ بتوكنه هو + المفتاح فينفّذه الخادم بصفّه في تلك الصفحة وبصلاحيّاتها.
/// صفحته الحاليّة (`current`) هي «المفتوحة»، وكتابتها وحدها تُنفَّذ من هنا الآن (`writes` لكلّ صفحة — [writeLockFor]).
class MergedMode {
  MergedMode._();

  /// الوضع مفعّلٌ الآن.
  static final ValueNotifier<bool> active = ValueNotifier<bool>(false);

  /// آخر ردّ الشركات (null = لم يُعرف بعد).
  static final ValueNotifier<MergedCompaniesData?> data = ValueNotifier<MergedCompaniesData?>(null);

  /// الشركة المختارة داخل الوضع (null = كلّ الشركات) — مشتركةٌ بين الرئيسية والمشتركين والتقرير الماليّ كشريط الويب
  /// (client-v2 CompanyStrip ← setScope): شركةٌ مختارة تُعرض وحدها كأنّها مفتوحة، والكلّ مدموجٌ بلا تكرار.
  static final ValueNotifier<String?> focus = ValueNotifier<String?>(null);

  /// الشركة المختارة ما دامت صالحة — وإلّا null (الكلّ).
  static MergedCompany? get focused {
    final k = focus.value;
    if (k == null) return null;
    for (final c in usable) {
      if (c.key == k) return c;
    }
    return null;
  }

  static const freshFor = Duration(seconds: 60);

  @visibleForTesting
  static Future<Map<String, dynamic>?> Function() fetchRaw = AccountApi.mergedCompaniesRaw;

  /// صفحات الموظّف (ردّ [EmployeeMergedApi.companiesRaw] بتوكنه).
  @visibleForTesting
  static Future<Map<String, dynamic>?> Function() fetchEmployeeRaw = EmployeeMergedApi.companiesRaw;

  @visibleForTesting
  static String? Function() accountUid = () => AccountService.currentUser?.uid;

  /// اسم دخول الموظّف (صفّه الأصليّ) — مفتاح تفضيله: الشخص نفسه في كلّ صفحاته، لا صفّ الصفحة.
  @visibleForTesting
  static String? Function() employeeLogin = _defaultEmployeeLogin;

  static String? _defaultEmployeeLogin() {
    final pages = PermissionsService.employeePages;
    for (final p in pages) {
      if (p.primary && (p.loginUsername ?? '').trim().isNotEmpty) return p.loginUsername;
    }
    for (final p in pages) {
      if ((p.loginUsername ?? '').trim().isNotEmpty) return p.loginUsername;
    }
    final a = ActiveCompany.current;
    return a != null && a.isEmployee && a.username.trim().isNotEmpty ? a.username : null;
  }

  static DateTime? _at;
  static Future<MergedCompaniesData>? _inFlight;
  static int _generation = 0;

  /// المالك (صاحب الحساب أو مديرٌ — لا موظّف).
  static bool get ownerSession => !PermissionsService.isEmployee && !EmployeeSession.isActive;

  /// «كل الصفحات»: جلسة موظّف (مباشر، أو صفّ موظّفٍ من «شركاتي») — صفحاته من خادمنا بتوكنه.
  static bool get employeeSession => !ownerSession;

  static List<MergedCompany> get companies => data.value?.companies ?? const [];
  static List<MergedCompany> get usable => data.value?.usable ?? const [];
  static bool get writes => data.value?.writes ?? false;

  /// يُعرض خيار «كل الشركات» («كل الصفحات» للموظّف): التوجيه مفتوح، وشركتان (صفحتان) صالحتان فأكثر.
  static bool get eligible => (data.value?.routing ?? false) && usable.length >= 2;

  /// «كل الصفحات»: الخادم أطفأه (مفتاح الإيقاف — 409 COMPANY_ROUTE_DISABLED) — رسالته تُعرض في «صفحاتي» مكان الخيار.
  static final ValueNotifier<String?> stopped = ValueNotifier<String?>(null);

  /// يرتفع حين يُعاد الموظّف لصفحته لأنّ الخادم أطفأ الوضع وهو فيه — MainShell يعرض [stopped] مرّةً.
  static final ValueNotifier<int> fellBack = ValueNotifier<int>(0);

  /// صفحة الموظّف الحاليّة بين صفحاته (`current:true`) — «المفتوحة» في وضعه. null للمالك (ردّه بلا current).
  static MergedCompany? get currentPage {
    if (!employeeSession) return null;
    for (final c in companies) {
      if (c.current) return c;
    }
    return null;
  }

  /// معرّف مدير الشركة المفتوحة كما تقارنه شاشات الوضع بـ`MergedCompany.adminId`: المالك ⇒ معرّف جلسته المحفوظ (كما كان
  /// حرفاً)؛ الموظّف ⇒ معرّف صفحته الحاليّة من ردّ صفحاته — جلسته تحفظ معرّف مدير الصفحة بصيغةٍ قد تختلف.
  static Future<String?> openAdminId() async {
    final cur = currentPage;
    if (cur != null && cur.adminId.trim().isNotEmpty) return cur.adminId.trim();
    try {
      return (await AuthStorage.readAdminId())?.trim();
    } catch (_) {
      return null;
    }
  }

  /// تبويب المشتركين من ملخّص الشركة المفتوحة («انتهت اليوم»/«قرب الانتهاء» — مراجعة 179): التبويب يعرض مختارة الشريط، فشركةٌ
  /// غيرها مختارة ⇒ تُختار المفتوحة في الشريط (أو «الكل» إن لم تُعرف بين الصالحة) ليعرض قائمتها. **لا يُنادى إلّا ولا شيء
  /// مفتوحٌ فوق الغلاف** ([MainShell]): الشريط مشتركٌ بين الأقسام، فلا يتبدّل تحت قسمٍ أو شيتٍ مفتوح. «الكلّ» في الجرس والإشعار
  /// بلا عنصر لا يبدّل الشريط أبداً — يفتح القسم مثبَّتاً للمفتوحة (`mergedPage(openCompany: true)`).
  static Future<void> selectOpenForSubscribersTab() async {
    if (!active.value || focused == null) return;
    final open = (await openAdminId()) ?? '';
    final f = focused;
    if (!active.value || f == null || (open.isNotEmpty && f.adminId == open)) return;
    String? key;
    for (final c in usable) {
      if (open.isNotEmpty && c.adminId == open) {
        key = c.key;
        break;
      }
    }
    focus.value = key;
  }

  /// [key] للشركة المفتوحة (مفتاح صفّها في «كل الشركات»، أو null = صفٌّ بلا مفتاح = المفتوحة). مفتاحٌ لا يُعرف ⇒ لا.
  static Future<bool> isOpenKey(String? key) async {
    if (key == null) return true;
    final c = companyOf(key);
    if (c == null) return false;
    final open = (await openAdminId())?.trim() ?? '';
    return open.isNotEmpty && c.adminId == open;
  }

  /// مفتاح الشركة المفتوحة بين الصالحة (null: لا تُعرف بينها، أو خارج الوضع) — لشارةٍ تسمّي صفّاً بلا مفتاح.
  static Future<String?> openKey() async {
    if (!active.value) return null;
    final open = (await openAdminId())?.trim() ?? '';
    if (open.isEmpty) return null;
    for (final c in usable) {
      if (c.adminId == open) return c.key;
    }
    return null;
  }

  /// اسم شركة صفٍّ لسطرٍ يسمّيها في «كل الشركات» (رأس صفحة المشترك وشيتات ماله، كشف حسابه — التحقّق الثالث من 179): بمفتاحه ⇒
  /// شركته؛ بلا مفتاح ⇒ المفتوحة (صفحة الموظّف الحاليّة، أو اسم الجلسة). null خارج الوضع: الشاشات كما كانت حرفاً.
  static String? rowCompanyName(String? key) {
    if (!active.value) return null;
    final n = (key != null ? companyOf(key)?.name : (currentPageName ?? ActiveCompany.current?.label))?.trim() ?? '';
    return n.isEmpty ? null : n;
  }

  /// اسم المفتوحة لسطور «للمفتوحة وحدها» — الموظّف: اسم صفحته الحاليّة من ردّ صفحاته؛ null ⇒ يبقى ما كان يُعرض.
  static String? get currentPageName {
    final n = currentPage?.name.trim() ?? '';
    return n.isEmpty ? null : n;
  }

  /// كتابةٌ على صفحةٍ غير صفحته الحاليّة — يُقفل قبل الإرسال (المرحلة الأولى: الخادم ينفّذ كتابة الصفحة الحاليّة وحدها).
  static String get writeLockedText => tl('انتقل إلى الصفحة من «صفحاتي» لتنفيذها');

  /// سبب قفل كتابات شركة فايبر اكس في «كل الشركات» (١٧ ديسمبر — المرحلة الأولى: القراءة) — نصّ الخادم FX_ROUTED_OFF نفسه.
  static String get fiberxReadOnlyText => tl('عمليّات فايبر اكس من صفحتها الآن — افتحها وحدها من «شركاتي»');

  /// الخادم أوقف التنفيذ من «كل الصفحات» حتى على صفحته الحاليّة — يخرج من الوضع وينفّذها في صفحته كالمعتاد.
  static String get writePausedHereText => tl('التنفيذ من «كل الصفحات» متوقّف الآن — اخرج منها ونفّذها من صفحتك');

  /// سبب قفل الكتابة على صفحة [key] من «كل الصفحات» — null: مفتوحة. المالك ⇒ null دائماً (الخادم يحكم كما كان، لا قفل مسبق).
  /// الموظّف: الصفحة مفتوحةٌ للكتابة إن فتح الخادم الكتابة (`writes`) وقالت صفحتها نعم (`writes` لكلّ صفحة؛ غيابها ⇒ صفحته
  /// الحاليّة وحدها).
  /// [money] (١٨ ديسمبر): مال المشترك — التسديد وإضافة الدين والتفعيل ([MergedOps.moneyLock]): يفتح مشترك فايبر اكس حين يفتحه الخادم
  /// لصفحتها (`fx_money`)؛ ولغيرها لا فرق.
  static String? writeLockFor(String? key, {bool money = false}) {
    if (key == null) return null;
    // فايبر اكس (١٧ ديسمبر): قراءةٌ وحدها في «كل الشركات» — كلّ كتابةٍ على مشتركها أو أقسامها مقفلةٌ بسببها، للمالك وللموظّف
    // (الخادم: لا كتابة موجَّهة لها، وسياقها «للقراءة» يرفض كلّ مفتاح كتابة FX_ROUTED_OFF)
    // والمرحلة الثانية (١٨ ديسمبر — المالك: «فايبر اكس اكملها»): مالُ مشتركها ([money]: التسديد وإضافة الدين والتفعيل) مفتوحٌ للمالك حين
    // يفتحه الخادم لصفحتها (`fx_money` — fxw_routed)؛ والموظّف لا يوجَّه لفايبر اكس أبداً (الخادم يرفض معرّفها له).
    final fx = companyOf(key);
    if (fx?.provider == MergedProvider.fiberx) {
      return money && !employeeSession && fx!.fxMoney == true ? null : fiberxReadOnlyText;
    }
    if (!employeeSession) return null;
    final d = data.value;
    final c = companyOf(key);
    if (d == null || c == null) return null;
    if (d.writes && (c.writes ?? c.current)) return null;
    return c.current ? writePausedHereText : writeLockedText;
  }

  /// صلاحيّته في تلك الصفحة غيرها هنا: رفضها يُسمّيها.
  static String deniedText(MergedCompany c) => tl('ليس لديك صلاحيّة لهذا في «{0}»', [c.name]);

  // ── صلاحيّاته لكلّ صفحة (٩ نوفمبر — المنسّق: «حسب الصلاحيات المعطاه اله» لكلّ صفحة؛ الخادم يرسل `permissions` لكلّ صفحة) ──
  // PermissionsService = صفحته الحاليّة وحدها؛ وكلّ بوّابةٍ في التطبيق تُطبَّق على كلّ صفحةٍ بخريطتها هي: ما لا يملكه هناك لا يُطلب
  // ويُسمّى «لا صلاحيّة لك …» باسمها، ولا يُجمع. لا خريطة (المالك، خادمٌ أقدم) ⇒ ما كان (null من [pagePerm]).

  /// صلاحيّة [perm] للموظّف في صفحة [key] من خريطتها — null: لا خريطة (المالك، أو خادمٌ أقدم، أو صفّ الوضع العاديّ بلا مفتاح).
  static bool? pagePerm(String? key, String perm) {
    if (!employeeSession || key == null) return null;
    final m = companyOf(key)?.permissions;
    if (m == null) return null;
    return m[perm] == true;
  }

  /// أيٌّ من [perms] في صفحة [key] — null: لا خريطة.
  static bool? pagePermAny(String? key, Iterable<String> perms) {
    if (!employeeSession || key == null) return null;
    final m = companyOf(key)?.permissions;
    if (m == null) return null;
    return perms.any((p) => m[p] == true);
  }

  /// صلاحيّة [perm] لصفّ صفحة [key] — خريطتها إن وُجدت، وإلّا صلاحيّات الجلسة (Perms) كما كان: لزرٍّ كان يقرأ Perms.has.
  static bool can(String? key, String perm) => pagePerm(key, perm) ?? PermissionsService.has(perm);

  /// «لا صلاحيّة لك على [what]» — سبب صفحةٍ خارج رقمٍ أو قائمة (يُسبق باسمها حيث يُعرض).
  static String noAccess(String what) => tl('لا صلاحيّة لك على {0}', [what]);

  /// نصّ تعذّر [c] من ردّ الخادم ([body]، و[status] إن عُرف): رسالته إن وُجدت وإلّا [fallback] — كما كان للمالك حرفاً. وفي
  /// «كل الصفحات» للموظّف يُسمّي الصفحة دائماً: رفض صلاحيّته فيها (403 — صلاحيّاته هناك غيرها هنا) ⇒ [deniedText]، ورسالةٌ لا
  /// تذكرها تُسبق باسمها — فلا يُقرأ رفض صفحةٍ كأنّه للكلّ، ولا يُعدّ صفراً.
  static String failText(MergedCompany c, Object? body, String fallback, {int? status}) {
    String? m;
    if (body is Map) {
      final x = body['message'];
      if (x is String && x.trim().isNotEmpty) m = x.trim();
    }
    if (!employeeSession) return m ?? fallback;
    final code = body is Map ? body['code'] : null;
    if (code == 'PERMISSION_DENIED' || (status == 403 && !CompanyRouteCodes.isEmployeeRouteCode(code))) return deniedText(c);
    final t = m ?? fallback;
    return t.contains(c.name) ? t : '«${c.name}»: $t';
  }

  static MergedCompany? companyOf(String? key) {
    if (key == null) return null;
    for (final c in companies) {
      if (c.key == key) return c;
    }
    return null;
  }

  /// شركات الحساب الآن (طلبٌ واحدٌ جارٍ على الأكثر) — وللموظّف صفحاته ([fetchEmployeeRaw]). لا يرمي — فشلٌ ⇒ آخر ما عُرف.
  static Future<MergedCompaniesData> load({bool fresh = false}) {
    final at = _at;
    final cur = data.value;
    if (!fresh && cur != null && at != null && DateTime.now().difference(at) < freshFor) return Future.value(cur);
    final emp = employeeSession;
    if (emp) _installEmployeeHooks();
    // اسم الشركة وكلمة «صفحة» لرسالة رفض الكتابة بلا شركةٍ صريحة (CompanyRoute.ambiguousText)
    CompanyRoute.nameOf ??= (k) => companyOf(k)?.name;
    CompanyRoute.employeeWords ??= () => employeeSession;
    CompanyRoute.adminIdOf ??= (k) => companyOf(k)?.adminId;
    CompanyRoute.mergedActive ??= () => active.value;
    final running = _inFlight;
    if (running != null) return running;
    final gen = _generation;
    late final Future<MergedCompaniesData> req;
    req = (emp ? fetchEmployeeRaw() : fetchRaw()).then((raw) {
      final d = MergedCompaniesData.from(raw);
      if (gen == _generation && raw != null) {
        data.value = d;
        _at = DateTime.now();
        if (emp) _afterEmployeeLoad(raw);
      }
      return raw == null ? (data.value ?? d) : d;
    }, onError: (_) => data.value ?? const MergedCompaniesData(routing: false, writes: false, companies: [])).whenComplete(() {
      if (identical(_inFlight, req)) _inFlight = null;
    });
    _inFlight = req;
    return req;
  }

  /// منافذ المعترض للموظّف: قفل الكتابة لكلّ صفحة، ومفتاح الإيقاف (دالّتان بلا حالٍ — تقرآن الوضع لحظة الطلب).
  static void _installEmployeeHooks() {
    CompanyRoute.writeLockOf ??= writeLockFor;
    CompanyRoute.onEmployeeRouteStopped ??= _routeStopped;
  }

  /// ردّ صفحاته وصل: رسالة الإيقاف إن أطفأه الخادم، ومن كان فيه ولم يعد متاحاً يعود لصفحته.
  static void _afterEmployeeLoad(Map<String, dynamic> raw) {
    String? stop;
    if (raw['stopped'] == true) {
      final m = '${raw['message'] ?? ''}'.trim();
      stop = m.isEmpty ? EmployeeMergedApi.stoppedText : m;
    }
    stopped.value = stop;
    if (active.value && !eligible) _fallBack(stop);
  }

  /// طلبٌ موجَّهٌ للموظّف ردّ 409 COMPANY_ROUTE_DISABLED: «كل الصفحات» أُطفئ الآن ⇒ يعود لصفحته برسالة الخادم.
  static void _routeStopped(String? message) {
    if (!employeeSession) return;
    final m = (message ?? '').trim();
    final text = m.isEmpty ? EmployeeMergedApi.stoppedText : m;
    // موجةٌ من الطلبات المتوازية تُرفض معاً — الأوّل يكفي (لا إعادة رسمٍ ولا رسالةٍ لكلٍّ منها)
    if (!active.value && stopped.value == text && !(data.value?.routing ?? false)) return;
    final cur = data.value;
    data.value = MergedCompaniesData(routing: false, writes: false, companies: cur?.companies ?? const []);
    _at = null; // السؤال التالي طازج: يعود الخيار حين يفتحه الخادم
    stopped.value = text;
    if (active.value) _fallBack(text);
  }

  /// يعود الموظّف لصفحته (الجلسة كما هي، والتفضيل باقٍ: يعود الوضع عند فتح التطبيق إن فتحه الخادم ثانيةً).
  static void _fallBack(String? why) {
    focus.value = null;
    active.value = false;
    MergedSubscribers.reset();
    if (why != null) fellBack.value = fellBack.value + 1;
  }

  static String? _prefKey() {
    if (employeeSession) {
      // مفتاح الموظّف غير مفتاح المالك: الشخص (اسم دخوله، مُجزَّأً) — لا يرث موظّفٌ وضع غيره على الجهاز نفسه
      final login = (employeeLogin() ?? '').trim().toLowerCase();
      if (login.isEmpty) return null;
      return 'merged.active.emp.${sha256.convert(utf8.encode(login)).toString().substring(0, 16)}';
    }
    final uid = accountUid();
    return uid == null || uid.isEmpty ? null : 'merged.active.$uid';
  }

  /// يدخل الوضع (بعد سؤالٍ طازج) — false إن لم يعد متاحاً.
  static Future<bool> enter() async {
    await load(fresh: true);
    if (!eligible) return false;
    active.value = true;
    await _persist(true);
    return true;
  }

  /// يخرج إلى الشركة المفتوحة (لا يمسح شيئاً).
  static Future<void> exit() async {
    focus.value = null;
    active.value = false;
    MergedSubscribers.reset();
    await _persist(false);
  }

  /// عند فتح التطبيق: يعود الوضع إن كان مفعّلاً لهذا الحساب (أو لهذا الموظّف) وما زال متاحاً.
  static Future<void> restore() async {
    final k = _prefKey();
    if (k == null) return;
    try {
      final p = await SharedPreferences.getInstance();
      if (p.getBool(k) != true) return;
    } catch (_) {
      return;
    }
    await load(fresh: true);
    if (eligible) active.value = true;
  }

  static Future<void> _persist(bool on) async {
    final k = _prefKey();
    if (k == null) return;
    try {
      final p = await SharedPreferences.getInstance();
      if (on) {
        await p.setBool(k, true);
      } else {
        await p.remove(k);
      }
    } catch (_) {/* تفضيلٌ لا شرط */}
  }

  /// مع الجلسة (SessionManager): تبديل شركة أو خروج — لا يرث أحدٌ وضع سابقه ولا مراجعه.
  static void reset() {
    _generation++;
    _inFlight = null;
    _at = null;
    data.value = null;
    focus.value = null;
    active.value = false;
    stopped.value = null;
    CompanyRefs.reset();
    MergedSubscribers.reset();
    ConnectionAlertSettings.resetCompanies();
    // علامات كلّ شركة ومواعيد «يُوقَف» لها (٢١ ديسمبر)
    SubscriberMarks.resetCompanies();
    MergedDateField.reset();
    // ما ينتظر بالجرس من الشركات غير المفتوحة (٢٦ ديسمبر)
    MergedBell.reset();
  }
}

/// «كل الشركات» (٥ ديسمبر ٢٠٢٦ — المالك: «خليه يتبع صلاحية الشركة مو الشركة المفتوحة»): حقل «تاريخ الانتهاء» في «تعديل
/// المشترك» بصلاحيّة حسابك في شركة المشترك لا المفتوحة. سؤالٌ واحد لكلّ شركة (`GET /api/auth/me` موجَّهاً) يُحفظ ١٠ دقائق للجلسة
/// (يُمسح مع [MergedMode.reset])؛ تعذّره لا يُحفظ ⇒ null فيبقى حكم المفتوحة كما كان.
class MergedDateField {
  static const ttl = Duration(minutes: 10);
  static final _cache = <String, ({bool value, DateTime at})>{};
  static final _inFlight = <String, Future<bool?>>{};
  static int _generation = 0;

  /// للاختبار: بديل السؤال الموجَّه.
  @visibleForTesting
  static Future<bool?> Function(String key)? debugFetch;

  /// null ⇒ احكم بالمفتوحة: خارج الوضع، صفٌّ بلا مفتاح أو للمفتوحة، جلسة موظّف (كتابته لغير صفحته الحاليّة مرفوضةٌ أصلاً)،
  /// أو تعذّر السؤال.
  static Future<bool?> forRow(Subscriber s) async {
    if (!MergedMode.active.value) return null;
    final key = s.companyKey;
    if (key == null || key.isEmpty || MergedMode.employeeSession) return null;
    if (await MergedMode.isOpenKey(key)) return null;
    return of(key);
  }

  static Future<bool?> of(String key) {
    final hit = _cache[key];
    if (hit != null && DateTime.now().difference(hit.at) < ttl) return Future<bool?>.value(hit.value);
    final pending = _inFlight[key];
    if (pending != null) return pending;
    final gen = _generation;
    final fut = _fetch(key).then<bool?>((v) {
      if (gen == _generation && v != null) _cache[key] = (value: v, at: DateTime.now());
      return v;
    }, onError: (Object _) => null);
    _inFlight[key] = fut;
    fut.whenComplete(() {
      if (identical(_inFlight[key], fut)) _inFlight.remove(key);
    });
    return fut;
  }

  static Future<bool?> _fetch(String key) {
    final f = debugFetch;
    if (f != null) return f(key);
    return CompanyRoute.run<bool?>(key, () => AuthApi.fetchDateField());
  }

  static void reset() {
    _generation++;
    _cache.clear();
    _inFlight.clear();
  }
}

/// قائمة شركةٍ واحدة في «كل الشركات».
class MergedCompanyList {
  const MergedCompanyList({
    required this.company,
    this.rows,
    this.partial = false,
    this.error,
    this.bigTotal,
    this.denied = false,
    this.debtsUnavailable = false,
  });

  final MergedCompany company;

  /// صفوفها مربوطةً بها — null: لم تُجلب (خطأ، أو حسابٌ كبير).
  final List<Subscriber>? rows;

  /// قائمةٌ ناقصة من مزوّدها (partial) — الأرقام ظاهرة وقد تكون أقلّ.
  final bool partial;

  /// نصّ التعذّر العربيّ (من الخادم إن وُجد).
  final String? error;

  /// حسابٌ كبير (≥ BigSubscribersApi.threshold) — قائمته الكاملة لا تُجلب هنا (٨٩ ألفاً ≈ ٩٦ث)؛ يُفتح منفرداً.
  final int? bigTotal;

  /// «كل الصفحات»: لا صلاحيّة له على مشتركي هذه الصفحة (خريطتها بلا subscribers.view) — لم تُطلب، وتُسمّى ولا تُعدّ.
  final bool denied;

  /// وصلت القائمة ودفتر ديونها تعذّرت قراءته (علم الردّ نفسه `debts_unavailable` — ايرث لنك والشركات المُضافة):
  /// دين صفوفها ٠ لم يُقرأ ⇒ «المدينون» في «الكل» يسمّيها ولا يجمعها (قاعدة الويب debtStateOf). لا طلب زائد.
  final bool debtsUnavailable;
}

/// الصفوف المدموجة وحال قوائم الشركات تحتها.
class MergedListResult {
  const MergedListResult({required this.rows, required this.parts, required this.missing});

  final List<Subscriber> rows;
  final List<MergedCompanyList> parts;

  /// شركات الحساب غير الصالحة الآن (تحتاج دخول، موقوفة، FTTH من الويب…) — تُسمّى ولا تدخل.
  final List<MergedCompany> missing;

  List<MergedCompanyList> get failed => parts.where((p) => p.rows == null && p.bigTotal == null).toList();
  List<MergedCompanyList> get big => parts.where((p) => p.bigTotal != null).toList();
  List<MergedCompanyList> get partial => parts.where((p) => p.partial).toList();

  MergedCompanyList? partOf(String key) {
    for (final p in parts) {
      if (p.company.key == key) return p;
    }
    return null;
  }

  /// صفوف العرض: الكلّ مدموجاً بلا تكرار، أو قائمة الشركة المختارة كما وصلت (كأنّها مفتوحة وحدها — عددها عددها هناك).
  List<Subscriber> rowsFor(String? key) => key == null ? rows : (partOf(key)?.rows ?? const <Subscriber>[]);

  /// مشتركو شركةٍ بلا «المهمَل» (عدّاد الرئيسية والقائمة نفسه) — null: قائمتها لم تُجلب (كبيرة أو تعذّرت).
  int? countOf(String key) => partOf(key)?.rows?.where((s) => !s.isAbandoned).length;

  /// مشتركو «الكل» بلا «المهمَل».
  int get total => rows.where((s) => !s.isAbandoned).length;

  /// من تراه صفحتان مربوطتان (المدير الفرعيّ وأمّه) يُعدّ في «الكل» مرّةً: مجموع القوائم − المدموج. ربطان للمدير نفسه
  /// قائمةٌ واحدة لا تُعدّ هنا.
  int get folded {
    final same = sameManagerOf([for (final p in parts) p.company]);
    var sum = 0;
    for (final p in parts) {
      if (p.rows != null && !same.containsKey(p.company.key)) sum += p.rows!.where((s) => !s.isAbandoned).length;
    }
    final d = sum - total;
    return d > 0 ? d : 0;
  }
}

/// قوائم الشركات ودمجها. كلّ قائمةٍ تُطلب موجّهةً لشركتها (الطلب نفسه للوضع العاديّ: GET /api/v2/subscribers)، وتُخبّأ ٤٥ث
/// لكلّ شركة، ولا تلمس مخابئ الشركة المفتوحة (قائمتها ولا نسخة القرص).
class MergedSubscribers {
  MergedSubscribers._();

  static const ttl = Duration(seconds: 45);

  /// قائمتان ثقيلتان معاً على الأكثر — كخانات الخادم لكلّ حساب (ثقيلتان).
  static const concurrency = 2;

  static final Map<String, ({DateTime at, MergedCompanyList value})> _cache = {};
  static final Map<String, Future<MergedCompanyList>> _inFlight = {};
  static int _generation = 0;

  /// جلسات كلّ شركة (عنوان الجلسة ومدّتها والتحميل والجهاز) بمفتاح اليوزر بحروفٍ صغيرة — ٤٥ث كالقوائم. عليها تقوم حالة
  /// الاتصال بالكارت (٢٢ أكتوبر): قائمة المشتركين بلا عنوان جلسة، والوضع العاديّ يأخذه من online-users (_fetchAndMerge).
  static final Map<String, ({DateTime at, Map<String, OnlineSessionInfo> value})> _online = {};
  static final Map<String, Future<Map<String, OnlineSessionInfo>?>> _onlineFlight = {};

  /// جلساتٌ أقدم من هذا لا تُلصق بقائمةٍ جديدة (تجعل المشترك «متصلاً») — الإثراء التالي يجلب الطازجة.
  static const _sessionsReuse = Duration(minutes: 2);

  /// آخر دمجٍ (للشاشات التي تقرأ بلا طلب: الرئيسية بعد المشتركين).
  static final ValueNotifier<MergedListResult?> last = ValueNotifier<MergedListResult?>(null);

  /// متى كُتب [last] — من يطابق اسماً بلا انتظار الشبكة (الأمر الصوتيّ) يأخذه إن لم يكن قديماً.
  static DateTime? lastAt;

  static void _setLast(MergedListResult out) {
    last.value = out;
    lastAt = DateTime.now();
  }

  /// بعد كتابةٍ موجَّهة: قائمة شركتها تُجلب من جديد عند الطلب التالي — وعلاماتها ومواعيد «يُوقَف» (٢١ ديسمبر).
  static void install() => CompanyRoute.onWrite ??= _afterWrite;

  static void _afterWrite(String key) {
    invalidate(key);
    SubscriberMarks.companyTouched(key);
  }

  static void reset() {
    _generation++;
    _cache.clear();
    _inFlight.clear();
    _online.clear();
    _onlineFlight.clear();
    last.value = null;
    lastAt = null;
  }

  /// يُسقط قائمة شركةٍ بعد عمليّةٍ عليها فتُجلب من جديد.
  static void invalidate(String key) => _cache.remove(key);

  /// نصّ تعذّر قائمة [c] — [MergedMode.failText] (للمالك رسالة الخادم أو [fallback] كما كان؛ للموظّف باسم الصفحة دائماً).
  static String _err(MergedCompany c, Object? body, String fallback, [int? status]) =>
      MergedMode.failText(c, body, fallback, status: status);

  /// قائمة شركة: صفٌّ واحد يحسم «كبير؟» ثمّ القائمة الكاملة. صفحةٌ لا يرى الموظّف مشتركيها ⇒ لا طلب، وتُسمّى.
  static Future<MergedCompanyList> fetchCompany(MergedCompany c, {bool fresh = false}) {
    if (MergedMode.pagePerm(c.key, 'subscribers.view') == false) {
      return Future.value(MergedCompanyList(
        company: c,
        error: '«${c.name}»: ${MergedMode.noAccess('مشتركيها')}',
        denied: true,
      ));
    }
    final hit = _cache[c.key];
    if (!fresh && hit != null && DateTime.now().difference(hit.at) < ttl) return Future.value(hit.value);
    final running = _inFlight[c.key];
    if (running != null) return running;
    final gen = _generation;
    final f = CompanyRoute.run(c.key, () => _fetch(c)).then((v) {
      // آخر جلساتٍ طازجة لشركتها تُلصق فوراً — قائمةٌ جديدة (بعد عمليّة، أو تحديث) لا تُسقط عناوين الجلسات حتى الإثراء التالي
      final s = _online[c.key];
      final out = s != null && DateTime.now().difference(s.at) < _sessionsReuse ? _applySessions(v, s.value) : v;
      if (gen == _generation && out.rows != null) _cache[c.key] = (at: DateTime.now(), value: out);
      return out;
    }).whenComplete(() {
      // كتلةٌ لا سهم: remove يعيد المستقبل نفسه، وwhenComplete ينتظر ما يُعاد — فينتظر نفسه أبداً
      _inFlight.remove(c.key);
    });
    _inFlight[c.key] = f;
    return f;
  }

  /// جلسات شركة [c] موجَّهةً لها (GET /api/v2/online-users — مسار الوضع العاديّ نفسه، ثقيلٌ بالخادم). null: تعذّرت.
  static Future<Map<String, OnlineSessionInfo>?> fetchOnline(MergedCompany c, {bool fresh = false}) {
    final hit = _online[c.key];
    if (!fresh && hit != null && DateTime.now().difference(hit.at) < ttl) return Future.value(hit.value);
    final running = _onlineFlight[c.key];
    if (running != null) return running;
    final gen = _generation;
    final f = CompanyRoute.run(c.key, () => ApiClient.dio.get<Map<String, dynamic>>('/api/v2/online-users'))
        .then<Map<String, OnlineSessionInfo>?>((r) {
      final b = r.data ?? const {};
      if (b['success'] != true) return null;
      final m = SubscribersApi.onlineFromRows((b['data'] as List?) ?? const []);
      if (gen == _generation) _online[c.key] = (at: DateTime.now(), value: m);
      return m;
    }).catchError((Object _) => null).whenComplete(() {
      // كتلةٌ لا سهم (انظر fetchCompany)
      _onlineFlight.remove(c.key);
    });
    _onlineFlight[c.key] = f;
    return f;
  }

  /// [s] بجلسته إن وُجدت — كالوضع العاديّ حرفاً (_fetchAndMerge): الجلسة تُثري الصفّ (العنوان، المدّة، التحميل، الجهاز)
  /// وتجعله متصلاً، وغيابها لا يُنزله.
  static Subscriber withSession(Subscriber s, Map<String, OnlineSessionInfo> online) {
    final x = online[s.username.trim().toLowerCase()];
    if (x == null) return s;
    return s.copyWithOnline(
      online: true,
      ip: x.ip,
      session: x.sessionTime,
      dl: x.downloadBytes,
      ul: x.uploadBytes,
      device: x.device,
    );
  }

  static MergedCompanyList _applySessions(MergedCompanyList l, Map<String, OnlineSessionInfo> online) => l.rows == null
      ? l
      : MergedCompanyList(
          company: l.company,
          rows: [for (final s in l.rows!) withSession(s, online)],
          partial: l.partial,
          error: l.error,
          bigTotal: l.bigTotal,
          debtsUnavailable: l.debtsUnavailable,
        );

  /// آخر جلساتٍ معروفة لشركة (بلا طلب) — لصفٍّ يُعاد جلبه وحده بعد عمليّة.
  static Map<String, OnlineSessionInfo>? sessionsOf(String? key) => key == null ? null : _online[key]?.value;

  /// [r] بجلسات شركاتها — كالوضع العاديّ: القائمة تُعرض أوّلاً ثمّ تُثرى (شركتان معاً على الأكثر — خانتا الحساب الثقيلتان).
  /// المتعذّرة تبقى كما هي، والمُثرى يحلّ مكان الأصل في المخبأ (بوقته) فلا تومض الجلسات مع التحديث التالي.
  static Future<MergedListResult> withSessions(MergedListResult r, {bool fresh = false}) async {
    final gen = _generation;
    final todo = [
      for (final p in r.parts)
        if (p.rows != null) p,
    ];
    if (todo.isEmpty) return r;
    final sessions = <String, Map<String, OnlineSessionInfo>>{};
    var next = 0;
    Future<void> worker() async {
      while (next < todo.length) {
        final p = todo[next++];
        final m = await fetchOnline(p.company, fresh: fresh);
        if (m != null) sessions[p.company.key] = m;
      }
    }

    await Future.wait([for (var w = 0; w < concurrency && w < todo.length; w++) worker()]);
    if (sessions.isEmpty || gen != _generation) return r;
    final parts = [
      for (final p in r.parts)
        if (sessions[p.company.key] case final m?) _applySessions(p, m) else p,
    ];
    for (var i = 0; i < parts.length; i++) {
      final k = r.parts[i].company.key;
      final hit = _cache[k];
      if (hit != null && identical(hit.value, r.parts[i])) _cache[k] = (at: hit.at, value: parts[i]);
    }
    final out = _combine(parts, r.missing);
    if (gen == _generation) _setLast(out);
    return out;
  }

  static MergedListResult _combine(List<MergedCompanyList> parts, List<MergedCompany> missing) => MergedListResult(
        rows: mergeRows([
          for (final p in parts)
            if (p.rows != null) MergePart(company: p.company, rows: p.rows!, partial: p.partial),
        ]),
        parts: parts,
        missing: missing,
      );

  /// رفضُ سؤال الحجم ليس حكماً على الشركة حين يأتي من معالج القائمة نفسه (١٩ نوفمبر ٢٠٢٦ — صفحةٌ بـ«نطاق العرض» ردّها
  /// 409 PAGED_SCOPE فظهرت «تعذّرت» وقائمتها الكاملة سليمة): السؤال لم يُجَب فقط ⇒ القائمة الكاملة تحكم، كالوضع العاديّ
  /// ([BigSubscribersApi.probe]: «فشلٌ = ليس كبيراً») والويب. أمّا رفض التوجيه (جلسة الشركة، الإيقاف، بلا صدى، صفحة الموظّف)،
  /// والهويّة والصلاحيّة (401/403)، وعطل الخادم أو الشركة (5xx / بلا ردّ) فتعذّرٌ فوريّ كما كان — القائمة كانت ستلقى الردّ نفسه
  /// بطلبٍ أثقل.
  @visibleForTesting
  static bool probeUndecided(int? status, Object? body) {
    final code = body is Map ? body['code'] : null;
    if (CompanyRouteCodes.isEmployeeRouteCode(code) || code == 'PERMISSION_DENIED') return false;
    if (status == null || status == 401 || status == 403 || status >= 500) return false;
    return true;
  }

  /// الخادم نفسه يرفض القائمة الكاملة الموجَّهة لشركةٍ كبيرة (409 BIG_LIST بمجموعها) — كبيرةٌ لا متعذّرة حين لم يُحسم سؤال حجمها.
  /// ⇒ المجموع، أو null لأيّ ردٍّ آخر.
  static int? _bigListTotal(Object? body) {
    if (body is! Map || body['code'] != 'BIG_LIST') return null;
    final n = body['total'] is num ? (body['total'] as num).toInt() : int.tryParse('${body['total']}');
    return n != null && n > 0 ? n : null;
  }

  static Future<MergedCompanyList> _fetch(MergedCompany c) async {
    try {
      // سؤال الحجم: صفٌّ واحد يحسم «كبير؟» قبل القائمة الكاملة. جوابٌ برفض المعالج ⇒ لم يُحسم ([probeUndecided]).
      var pb = const <String, dynamic>{};
      var decided = true;
      try {
        final probe = await ApiClient.dio.get<Map<String, dynamic>>(
          '/api/v2/subscribers',
          queryParameters: const {'page': 1, 'size': 1},
        );
        pb = probe.data ?? const {};
        if (pb['success'] == false) {
          if (!probeUndecided(probe.statusCode, pb)) {
            return MergedCompanyList(company: c, error: _err(c, pb, tl('تعذّر جلب مشتركي «{0}» الآن', [c.name]), probe.statusCode));
          }
          decided = false;
        }
      } on DioException catch (e) {
        if (!probeUndecided(e.response?.statusCode, e.response?.data)) rethrow;
        decided = false;
      }
      final total = pb['total'] is num ? (pb['total'] as num).toInt() : int.tryParse('${pb['total']}') ?? 0;
      if (decided && pb['paged'] == true && total >= BigSubscribersApi.threshold) {
        return MergedCompanyList(company: c, bigTotal: total);
      }
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/subscribers');
      final b = r.data ?? const {};
      if (b['success'] != true) {
        final big = _bigListTotal(b);
        if (big != null) return MergedCompanyList(company: c, bigTotal: big);
        return MergedCompanyList(company: c, error: _err(c, b, tl('تعذّر جلب مشتركي «{0}» الآن', [c.name]), r.statusCode));
      }
      final rows = <Subscriber>[
        for (final m in (b['data'] as List?) ?? const [])
          if (m is Map) Subscriber.fromJson(Map<String, dynamic>.from(m)).withCompany(c.key),
      ];
      return MergedCompanyList(
          company: c, rows: rows, partial: b['partial'] == true, debtsUnavailable: b['debts_unavailable'] == true);
    } on DioException catch (e) {
      final body = e.response?.data;
      final big = _bigListTotal(body);
      if (big != null) return MergedCompanyList(company: c, bigTotal: big);
      return MergedCompanyList(
          company: c, error: _err(c, body, tl('تعذّر الوصول لمشتركي «{0}» الآن', [c.name]), e.response?.statusCode));
    } catch (_) {
      return MergedCompanyList(company: c, error: tl('تعذّر جلب مشتركي «{0}» الآن', [c.name]));
    }
  }

  /// كلّ الشركات الصالحة (قائمتان معاً على الأكثر) ثمّ الدمج.
  static Future<MergedListResult> load({bool fresh = false}) async {
    install();
    final d = await MergedMode.load();
    final usable = d.usable;
    final missing = d.companies.where((c) => !c.usable).toList();
    final gen = _generation;
    final results = List<MergedCompanyList?>.filled(usable.length, null);
    var next = 0;
    Future<void> worker() async {
      while (next < usable.length) {
        final i = next++;
        results[i] = await fetchCompany(usable[i], fresh: fresh);
      }
    }

    await Future.wait([for (var w = 0; w < concurrency && w < usable.length; w++) worker()]);
    final parts = results.whereType<MergedCompanyList>().toList();
    final out = _combine(parts, missing);
    if (gen == _generation) _setLast(out);
    return out;
  }
}

/// العمليّات على مشتركٍ مدموج: كلّ نداءٍ يخصّه موجَّهٌ لشركة صفّه (Subscriber.companyKey)، والكتابة تسبقها هويّته من ساس
/// شركته (GET /api/v2/subscribers/:idx — يسكّ الخادم عليها مرجع النافذة الذي تطلبه كلّ كتابة). الوضع العاديّ كما هو حرفاً.
class MergedOps {
  MergedOps._();

  /// قراءةٌ أو نداءٌ بمرجعه الخاصّ (عرض السعر للتفعيل والتمديد) — موجَّهٌ لشركة [s]. صفٌّ بلا مفتاح في «كل الشركات» ⇒
  /// للمفتوحة صراحةً ([pinned]).
  static Future<T> run<T>(Subscriber s, Future<T> Function() body) => pinned(s.companyKey, body);

  /// كتابةٌ على [s] (تسديد، دين، خصم، فصل، تعطيل، تعديل، حذف…): مرجع النافذة أوّلاً ثمّ النداء موجَّهاً.
  static Future<T> write<T>(Subscriber s, Future<T> Function() body) => writeAt(s.companyKey, s.idx, body);

  /// [write] بمفتاح الشركة والـidx (شاشاتٌ لا تحمل الصفّ كاملاً: السعر الثابت).
  static Future<T> writeAt<T>(String? key, String? idx, Future<T> Function() body) async {
    if (key == null) return pinned(null, body);
    await ensureSubjectAt(key, idx);
    return CompanyRoute.run(key, body);
  }

  /// [writeAt] لكتابةٍ **بلا مال** (إعداد جهاز المشترك — ٢١ ديسمبر، صفحة مشتركٍ من ايرث لنك مفتوحة ٣٧ دقيقة: «تعذّر الحفظ» ١٠ مرّات):
  /// مرجع النافذة يعيش بالخادم ٢٠ دقيقة من آخر قراءةٍ للنافذة (وإعادة تشغيل الخادم تمحوه)، وكارت الجهاز يبقى مفتوحاً أطول من ذلك.
  /// رفضه (COMPANY_REF_EXPIRED/REQUIRED) يأتي قبل المعالج — لم يُنفَّذ شيء — فتُقرأ النافذة من جديد ويُعاد الطلب **مرّةً واحدة**.
  /// ⛔ لا لكتابات المال: هناك يفتح المدير النافذة من جديد فيرى بياناتها الحاضرة قبل أن يدفع (رسالة الخادم تقول له ذلك).
  static Future<Response<T>> writeAtRenewing<T>(String? key, String? idx, Future<Response<T>> Function() body) async {
    final r = await writeAt(key, idx, body);
    if (key == null || idx == null || idx.isEmpty || r.statusCode != 409) return r;
    final data = r.data;
    final code = data is Map ? data['code'] : null;
    if (code != CompanyRouteCodes.refExpired && code != CompanyRouteCodes.refRequired) return r;
    await renewSubjectAt(key, idx);
    return CompanyRoute.run(key, body);
  }

  /// يقرأ نافذة المشترك [idx] في الشركة [key] من جديد ولو كان مرجعها محفوظاً (انتهى بالخادم) — فيُحفظ المرجع الجديد بخاناته.
  static Future<void> renewSubjectAt(String key, String idx) async {
    CompanyRefs.forgetSubject(key, idx);
    await ensureSubjectAt(key, idx);
  }

  /// شركة صفٍّ لنداءٍ يخصّه (٩ نوفمبر — مراجعة 179): مفتاحٌ ⇒ له؛ وبلا مفتاح في «كل الشركات» ⇒ **المفتوحة صراحةً**
  /// ([CompanyRoute.runOpen]) — مشتركٌ فُتح من إشعارٍ أو الجرس أو طلبٍ أو تذكرة (صفٌّ من قائمة المفتوحة بلا مفتاح) كان يرث قسماً
  /// ظاهراً لشركةٍ أخرى («تابع إلى» مدراؤها في نافذة تعديله). خارج الوضع النداء كما هو حرفاً.
  static Future<T> pinned<T>(String? key, Future<T> Function() body) {
    if (key != null) return CompanyRoute.run(key, body);
    return MergedMode.active.value ? CompanyRoute.runOpen(body) : body();
  }

  /// يسكّ مرجع النافذة لـ[s] إن لم يكن محفوظاً. فشله لا يرمي: الكتابة بعده يرفضها الخادم برسالته («لم يُنفَّذ شيء»).
  static Future<void> ensureSubject(Subscriber s) => ensureSubjectAt(s.companyKey, s.idx);

  /// فتح صفحة المشترك وسحبها للتحديث في «كل الشركات» (٢١ ديسمبر): هويّته تُقرأ من جديد **ولو كان مرجعها محفوظاً** — المرجع يعيش بالخادم
  /// ٢٠ دقيقة من آخر قراءةٍ للنافذة وتمحوه إعادة تشغيله، وكان الفتح يتخطّى القراءة ([ensureSubject]) فلا تنفع رسالة الخادم «أغلقها وافتحها
  /// من جديد» (اليوم ٢٢ رفضاً: تسديد ٦، تشغيل/تعطيل ٤…). الخادم يُبقي المرجع الحيّ نفسه ويجدّد مهلته؛ والميّت يُستبدل. فشلها لا يرمي
  /// ويُبقي المحفوظ. الكتابة نفسها لا تُعاد وحدها هنا (المال يُفتح من جديد بيد المدير).
  static Future<void> refreshSubject(Subscriber s) async {
    final key = s.companyKey;
    final idx = s.idx;
    if (key == null || idx == null || idx.isEmpty) return;
    try {
      await CompanyRoute.run(key, () => ApiClient.dio.get<dynamic>('/api/v2/subscribers/${Uri.encodeComponent(idx)}'));
    } catch (_) {/* يبقى المحفوظ — والكتابة يرفضها الخادم برسالته إن مات */}
  }

  static Future<void> ensureSubjectAt(String? key, String? idx) async {
    if (key == null || idx == null || idx.isEmpty) return;
    if (CompanyRefs.lookup(key, idx, CompanyRefKind.subject) != null) return;
    try {
      await CompanyRoute.run(key, () => ApiClient.dio.get<dynamic>('/api/v2/subscribers/${Uri.encodeComponent(idx)}'));
    } catch (_) {/* الخادم يرفض الكتابة بلا مرجعٍ برسالته */}
  }

  /// إجراءٌ مساره خارج جدول التوجيه: في «كل الشركات» لا يُنفَّذ (كان سيقع على الشركة المفتوحة لا شركة الصفّ).
  static String? unsupported(Subscriber s) => unsupportedAt(s.companyKey);

  /// [unsupported] بمفتاح الشركة وحده — لودجتٍ لا تحمل الصفّ كاملاً (كارت الجهاز: حفظ إعداد الجهاز خارج جدول التوجيه).
  static String? unsupportedAt(String? key) => key == null
      ? null
      : MergedMode.employeeSession
          ? tl('هذا الإجراء يعمل من الصفحة وحدها — انتقل إليها من «صفحاتي»')
          : tl('هذا الإجراء يعمل من الشركة وحدها — افتحها من «تبديل الشركة»');

  /// العمليّات الجماعيّة (تسديد، تجديد، تعطيل، حذف، فصل) لا تُوجَّه لكلّ صفٍّ بشركته — مساراتها للجلسة المفتوحة وحدها (٩ نوفمبر —
  /// التحقّق الثاني من 179، مانع: «تحديد الكلّ» برأس جدول الحاسبة كان يرسل أرقام صفوف شركاتٍ أخرى للمفتوحة). صفٌّ بمفتاح شركة
  /// (صفوف «كل الشركات»، والمفتوحة منها) ⇒ السبب، ولا يُرسل شيء؛ null ⇒ الصفوف كلّها من الجلسة المفتوحة (الوضع العاديّ).
  static String? bulkRefusal(Iterable<Subscriber> rows) {
    if (!rows.any((s) => s.companyKey != null)) return null;
    return MergedMode.employeeSession
        ? tl('العمليّات الجماعيّة لصفحةٍ واحدة — في «كل الصفحات» نفّذها لكلّ مشتركٍ من صفحته، أو انتقل للصفحة من «صفحاتي»')
        : tl('العمليّات الجماعيّة لشركةٍ واحدة — في «كل الشركات» نفّذها لكلّ مشتركٍ من صفحته، أو افتح الشركة من «تبديل الشركة»');
  }

  /// سطر رأس شيت مال المشترك (تسديد، دين، رصيد، تفعيل، تمديد، خصم، سعر): اسمه، وفي «كل الشركات» شركته معه (بلا مفتاح ⇒
  /// المفتوحة) — المال يُكتب لشركةٍ يراها المدير قبل التأكيد (التحقّق الثالث من 179). خارج الوضع: الاسم وحده كما كان.
  // «ما يراه الموظّف»: الاسم، واليوزر مخفيّ ⇒ «بلا اسم» لمن لا اسم له
  static String sheetSubtitle(Subscriber s) => withCompany(Sees.nameOf(s.fullName, s.username), s.companyKey);

  /// [text] ومعه اسم شركة الصفّ [key] في «كل الشركات» ([MergedMode.rowCompanyName]) — وخارجه [text] كما هو.
  static String withCompany(String text, String? key) {
    final co = MergedMode.rowCompanyName(key);
    if (co == null) return text;
    return text.trim().isEmpty ? '«$co»' : '$text · «$co»';
  }

  /// «كل الصفحات» للموظّف: كتابةٌ على مشترك [s] مقفلةٌ قبل الإرسال — سببها ([MergedMode.writeLockFor]) أو null (مفتوحة؛
  /// والمالك دائماً null). الزرّ يبقى بمكانه مقفلاً بهذا السبب، والمعترض لا يرسلها ولو وصلت.
  static String? writeLock(Subscriber s) => MergedMode.writeLockFor(s.companyKey);

  /// [writeLock] بمفتاح الصفحة وحده.
  static String? writeLockAt(String? key) => MergedMode.writeLockFor(key);

  /// مالُ مشترك [s] — التسديد وإضافة الدين والتفعيل (١٨ ديسمبر): كـ[writeLock] حرفاً، إلّا مشترك فايبر اكس مفتوحٌ للمالك حين يفتحه
  /// الخادم لصفحتها (`fx_money`). بقيّة كتاباته بـ[writeLock] كما كانت.
  static String? moneyLock(Subscriber s) => MergedMode.writeLockFor(s.companyKey, money: true);

  /// [moneyLock] بمفتاح الصفحة وحده.
  static String? moneyLockAt(String? key) => MergedMode.writeLockFor(key, money: true);

  /// مزوّد شركة الصفّ المدموج (null في الوضع العاديّ ⇒ مزوّد الجلسة المفتوحة يحسم كما كان): شاشةٌ تفرّق بين ساسٍ وايرث لنك
  /// تسأل عن شركة المشترك لا الشركة المفتوحة.
  static bool? isEarthlink(Subscriber s) {
    final c = MergedMode.companyOf(s.companyKey);
    return c == null ? null : c.provider == MergedProvider.earthlink;
  }

  /// الصفّ نفسه من قائمة شركته الطازجة (بعد عمليّة) — null إن تعذّر.
  ///
  /// الحساب الكبير (٥٠٠٠+، ٩ نوفمبر — التحقّق الثالث من 179): لا قائمة كاملة له ([MergedCompanyList.bigTotal]) ⇒ صفّه وحده من ساس
  /// شركته بيوزره ([BigSubscribersApi.findOne] موجَّهاً، كالبحث السريع وكصفحة الكبير في الوضع العاديّ). كانت صفحة مشتركه لا تتحدّث
  /// بعد تسديدٍ أو دين فيبقى الدين القديم وزرّ «تسديد» يدعو لدفعةٍ ثانية.
  /// [fresh] false (١١ ديسمبر — فتح مشترك طلبٍ من شركته): قائمة شركته المحفوظة تكفي (حتى ٤٥ث) — لا جلبٌ جديد لكلّ فتح.
  static Future<Subscriber?> refetch(Subscriber s, {bool fresh = true}) async {
    final c = MergedMode.companyOf(s.companyKey);
    if (c == null) return null;
    final l = await MergedSubscribers.fetchCompany(c, fresh: fresh);
    if (l.rows == null && l.bigTotal != null) {
      final one = await CompanyRoute.run(c.key, () => BigSubscribersApi.findOne(idx: s.idx, username: s.username));
      if (one == null) return null;
      final sessions = MergedSubscribers.sessionsOf(c.key);
      final row = one.withCompany(c.key);
      return sessions == null ? row : MergedSubscribers.withSession(row, sessions);
    }
    for (final r in l.rows ?? const <Subscriber>[]) {
      if (s.idx != null && r.idx == s.idx) return r;
    }
    for (final r in l.rows ?? const <Subscriber>[]) {
      if (r.username == s.username) return r;
    }
    return null;
  }
}
