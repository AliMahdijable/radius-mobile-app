import 'etag_cache.dart';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';

import '../core/platform/app_platform.dart';
import '../services/auth_storage.dart';
import '../services/device_id.dart';
import '../services/employee_session.dart';
import '../services/permissions_service.dart';
import '../services/session_manager.dart';
import 'account_api.dart';
import 'api_error_tap.dart';
import 'auth_api.dart';
import 'company_route.dart';
import 'net_retry.dart';
import '../services/app_version.dart';
import '../services/update_gate.dart';

/// تنبيه عام لِلوصول 401 + فشل refresh — تستمع له الـMainShell/Splash
/// لتدفع المستخدم لـLoginScreen. القيمة عداد بسيط (bump على كل
/// authentication failure)، لا تحمل معلومات.
///
/// 2026-06-14: مطلوب للموظفين خاصة — refreshToken() ترفض التجديد لهم
/// (وإلا تكتب SAS4 admin token فوق empToken). فالـinterceptor يحتاج
/// قناة لإخبار الـUI أن الجلسة انتهت ولا فائدة من المتابعة.
final ValueNotifier<int> authExpiredSignal = ValueNotifier<int>(0);

/// إشارة "هذا المدير محظور من super-admin". تُطلق حين يرد السيرفر
/// 403 مع {blocked:true, message}. الـMainShell يستمع ويطرد المستخدم
/// لـLoginScreen مع عرض `blockedMessage`.
final ValueNotifier<int> accessBlockedSignal = ValueNotifier<int>(0);
String? blockedMessage;

/// عميلٌ واحدٌ مشترك: `dio` → خادمنا (rad.mysvcs.net).
///
/// ⚠️ **التطبيق لا يخاطب الساس مباشرةً، ولا يعرف عنوانه.** كان هنا
/// عميلٌ ثانٍ `sas4` مثبَّتٌ على `reseller-supernet.net` يخدم خمسة
/// widgets في الداشبورد؛ حُذفت نداءاته في 2026-08-31 (`a58acd7`) ثمّ
/// حُذف هو في 2026-09-15 مع آخر كودٍ ميّت يحمل العنوان.
///
/// ولحذفه سببٌ يتجاوز التنظيف: عنوان الساس كان **ثابتاً نصّيّاً**
/// يُبنى مرّةً عند تحميل الصنف، والمعترض يلصق `readToken()` — وهو
/// `empJWT` خادِمنا في حالة الموظّف — على كلّ طلب. فأيّ إحياءٍ لذلك
/// العميل يرسل توكن خادمنا إلى مضيفٍ ثالث، ويقصر التطبيق على ساسٍ
/// واحدٍ إلى الأبد. من احتاج رقماً من الساس فليطلبه من خادمنا: هناك
/// وحده يُعرف أيّ ساسٍ يخصّ هذا المدير. يحرسه `test/no_direct_sas_test.dart`.
///
/// والمعترض:
///   1. Attaches `Authorization: Bearer <token>` + `x-auth-token: <token>`
///      to every request (mirrors v1's AuthInterceptor.onRequest).
///   2. On 401 / 'Token has expired', calls /api/auth/refresh-token,
///      saves the new token, and retries the original request ONCE.
///      Matches v1's onError handler. The `_refreshing` future is shared
///      so 50 concurrent 401s collapse into one refresh call.
///   3. Skips auth on /api/auth/* requests themselves so login + refresh
///      don't recurse.
class ApiClient {
  ApiClient._();

  // Pro: هذا فرع البرو — منتَجه يخاطب خادم Pro (pro.mysvcs.net) وحده، فهو
  // الافتراضيّ هنا. والسبب ليس تنظيماً: طبقة الحساب `/api/account/*` تعيش على
  // خادم Pro **فقط**، وباب الحساب (AccountGateScreen) يعمل عند كلّ إقلاع ويطلب
  // `/api/account/me`. فلو بقي الافتراضيّ `rad.mysvcs.net` (الخادم الكلاسيكيّ،
  // لا طبقةَ حسابٍ فيه) لردّ 404 صفحةَ HTML، فيفشل فكّ الـJSON ويظهر «تعذّر
  // الوصول إلى حسابك» — بناءٌ بلا `--dart-define` يصير معطوباً صامتاً (حدث فعلاً).
  //
  // يبقى قابلاً للحقن وقت البناء لأيّ خادمٍ آخر (كالكلاسيكيّ للمقارنة):
  //   flutter build apk --dart-define=BASE_URL=https://rad.mysvcs.net
  // ويبقى const وعميلاً واحداً (يمرّ من no_direct_sas_test).
  static const String baseUrl =
      String.fromEnvironment('BASE_URL', defaultValue: 'https://pro.mysvcs.net');

  static final Dio dio = _buildDio(baseUrl, etag: true, netRetry: true);

  /// ممرّ «وضع VPN» (٧ نوفمبر — [VpnPipe]): الخادم نفسه ([baseUrl]) بمعترضاته نفسها، لكن بحوض اتّصالاتٍ منفصل — كلّ اتّصالٍ بجهاز
  /// عبر الـVPN يُبقي قراءةً معلّقة (≤ ١٥ث) تنتظر بايتاته، فلا تزاحم نداءات التطبيق الأخرى على اتّصالاتها الثمانية.
  static Dio get pipe => _pipe ??= _buildDio(baseUrl, maxConnections: 32);
  static Dio? _pipe;

  /// ترويسات طلبٍ إلى [path] كما يرسلها [pipe] بمعترضاته كلّها (الجهاز، النسخة، الجلسة أو «كل الشركات») — لمصافحة «الاتّصال الواحد»
  /// لممرّ الـVPN (٢٥ نوفمبر — WebSocket لا يمرّ بـDio). لا يُرسل شيئاً: محوّلٌ يعيد الترويسات النهائيّة بعد المعترضات (وصدى مفتاح
  /// الشركة كي لا يرفضه حارس «كل الشركات»). null = المعترض ردّ محلّيّاً أو تعذّر ⇒ المستدعي يبقى على الطلبات العاديّة.
  static Future<Map<String, String>?> headersFor(String path) async {
    final d = _hdr ??= (_buildDio(baseUrl)..httpClientAdapter = _HeaderEchoAdapter());
    try {
      final r = await d.get<dynamic>(path);
      final data = r.data;
      if (r.statusCode != 200 || data is! Map || data['_echo'] != true || data['h'] is! Map) return null;
      final h = <String, String>{};
      (data['h'] as Map).forEach((k, v) => h['$k'] = '$v');
      return h;
    } catch (_) {
      return null;
    }
  }

  static Dio? _hdr;

  /// رقم النسخة لكلّ عميلٍ — والعملاء المستقلّون عن [dio] (التجديد، الحساب، المساعد بوضع الحساب) يضمّونه بأنفسهم: بوّابة
  /// التحديث (server/appGate.js) تحكم به، و3.0.15 لم يرسله منها فرُدّت «نسخةً قديمة» (٥ نوفمبر: «انتهاء الجلسة» بالهواتف —
  /// الخادم يمرّرها بلا رقمٍ منذ da9dcea، وهذا كي لا يحتاج استثناءً بعد اليوم).
  static Map<String, String> versionHeaders() => {
        if (AppVersion.buildNumber.isNotEmpty) 'x-app-build': AppVersion.buildNumber,
        if (AppVersion.version.isNotEmpty) 'x-app-version': AppVersion.version,
      };

  /// تجديد الجلسة بالمسار نفسه الذي يسلكه المعترض عند 401 — نداءٌ واحدٌ
  /// مشترك مع أيّ تجديدٍ جارٍ — لكن **بلا** مسحٍ للجلسة ولا طردٍ عند الرفض:
  /// المستدعي يقرّر. التجديد الجماعيّ يأخذ جلسة الساس المنتهية 409
  /// `SAS_SESSION_EXPIRED` لا 401 (فلا يطرد الويب في منتصف الدفعة)، فلا يجدّد
  /// المعترض وحده — يجدّد هذا ويعيد الصفّ مرّةً، والطرد (إن ماتت الجلسة
  /// حقّاً) يأتي مع أوّل 401 بعد إغلاق الورقة. الموظّف لا يُجدَّد
  /// (`serverRejected` بلا نداء — انظر [AuthApi.refreshTokenDetailed]).
  /// الاختبارات: كلّ اختبارٍ جلسةٌ جديدة — لا يرث «أُعلن موتها» من سابقه.
  @visibleForTesting
  static void debugResetSessionEnd() => _AuthInterceptor._resetSessionEnd();

  static Future<RefreshOutcome> refreshSession() =>
      _AuthInterceptor.sharedRefresh();

  /// المحوّلات التي بناها [_buildDio] وحدها تُستبدل في [resetConnections] — محوّل اختبارٍ وهميّ لا يُمسّ.
  static final Expando<bool> _ownAdapters = Expando<bool>('netOwn');
  static final Expando<int> _maxConn = Expando<int>('netMax');
  static DateTime? _lastReset;

  static HttpClientAdapter _newAdapter(int maxConnections) {
    final a = IOHttpClientAdapter(
      createHttpClient: () => HttpClient()
        // 15 لا 60: أطول من إيقاع الاستطلاع (5ث) فيبقى المكسب،
        // وأقصر من مهلة الإبقاء على معظم الخوادم فيقلّ احتمال
        // إرسال طلب في مقبس أغلقه الطرف الآخر.
        ..idleTimeout = const Duration(seconds: 15)
        ..maxConnectionsPerHost = maxConnections,
    );
    _ownAdapters[a] = true;
    return a;
  }

  /// مقابس جديدة لكلّ الطلبات التالية (١٦ ديسمبر): شبكة الهاتف تبدّلت ([NetworkWatch]) أو محاولةٌ لم تغادر الهاتف تُعاد
  /// ([NetRetryInterceptor]). المقبس الخامل بعد تبدّل الشبكة ميّت: طلبٌ يُكتب فيه ينتظر مهلة الردّ كاملةً ثمّ يصير «ربّما
  /// وصل» — فيُستبدل المحوّل، والطلبات الجارية تكمل على القديم ثمّ يُغلق (`close(force: false)`). محوّلٌ لم نبنه (اختبار)
  /// لا يُمسّ. مرّةً كلّ ثانيتين على الأكثر (موجة طلباتٍ فاشلة معاً = تبديلٌ واحد).
  static void resetConnections() {
    final now = DateTime.now();
    final last = _lastReset;
    if (last != null && now.difference(last) < const Duration(seconds: 2)) return;
    _lastReset = now;
    debugResetCalls++;
    _swapAdapter(dio);
    final p = _pipe;
    if (p != null) _swapAdapter(p);
  }

  /// شبكة الهاتف تبدّلت ([NetworkWatch]): لا «انقطاع» بعد الآن (ربّما رجعت) + مقابس جديدة.
  static void onNetworkChanged() {
    NetRetry.clearOutage();
    resetConnections();
  }

  static void _swapAdapter(Dio d) {
    final old = d.httpClientAdapter;
    if (_ownAdapters[old] != true) return;
    d.httpClientAdapter = _newAdapter(_maxConn[d] ?? 8);
    old.close(force: false);
  }

  @visibleForTesting
  static void debugResetNet() => _lastReset = null;

  /// عدد التبديلات الفعليّة (بعد حدّ الثانيتين) — للاختبار.
  @visibleForTesting
  static int debugResetCalls = 0;

  @visibleForTesting
  static bool debugOwnsAdapter(Dio d) => _ownAdapters[d.httpClientAdapter] == true;

  static Dio _buildDio(String url, {int maxConnections = 8, bool etag = false, bool netRetry = false}) {
    final d = Dio(BaseOptions(
      baseUrl: url,
      // كانت ٢٠ث: رمشة نتٍّ لحظة الضغط تُبقي المحاولة على طريقٍ ميّت ٢٠ ثانية ثمّ «تعذّر» (فيديو ١٦ ديسمبر).
      // الآن ٨ث ثمّ إعادةٌ بمقبسٍ جديد ([NetRetryInterceptor]) — بمهلٍ تكبر للشبكة البطيئة حقّاً.
      connectTimeout: NetRetry.firstConnectTimeout,
      receiveTimeout: const Duration(seconds: 30),
      sendTimeout: const Duration(seconds: 30),
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      validateStatus: (s) => s != null && s < 500,
    ));
    // ⚡ إبقاء الاتّصال حيّاً 60 ثانية (تدقيق أداء 2026-08-31).
    //
    // `IOHttpClientAdapter` الافتراضيّ يضبط `idleTimeout` على **ثلاث**
    // ثوانٍ، وإيقاع التطبيق الغالب استطلاعٌ كلّ خمس — أي أنّ المقبس
    // يموت قبل الطلب التالي دائماً، فيدفع كلّ طلب مصافحة TCP + TLS
    // كاملة من جديد. على شبكة خلويّة عراقيّة هذه مئات الميلي ثانية
    // قبل أن تُرسَل بايت واحدة من الطلب.
    //
    // ستّون ثانية تغطّي كلّ الإيقاعات الدوريّة في التطبيق، والخادم
    // خلف nginx يدعمها أصلاً. (الإعداد في [_newAdapter] — ويُبنى نفسه من جديد في [resetConnections].)
    _maxConn[d] = maxConnections;
    d.httpClientAdapter = _newAdapter(maxConnections);
    // «ما تغيّر شي» (٢٤ نوفمبر، lib/api/etag_cache.dart): الردّ أوّلاً — 304 يصير 200 بالجسم المحفوظ قبل أيّ معترض.
    if (etag) d.interceptors.add(EtagResponseInterceptor());
    // «النت ينقطع ويرجع» (١٦ ديسمبر): ما لم يغادر الهاتف يُعاد وحده — قبل معترض الجلسة، فالإعادة تمرّ بالسلسلة كاملةً
    // (التوكن، «كل الشركات»، المرجع) كأيّ طلب. للعميل الرئيسيّ وحده: ممرّ الـVPN له منطق إعادته (VpnPipe).
    if (netRetry) d.interceptors.add(NetRetryInterceptor(d, onReset: resetConnections));
    d.interceptors.add(_AuthInterceptor(d));
    // والطلب بعد معترض الجلسة — يرى التوكن وقرار «كل الشركات» (الموجَّه خارجها).
    if (etag) d.interceptors.add(EtagRequestInterceptor());
    // «اشرحلي» (المساعد الذكيّ): آخر ردودٍ مرفوضة في الذاكرة — الرمز والرسالة
    // والمسار، بلا أيّ قيمةٍ من جسم الطلب. بعد معترض الجلسة: يرى الردّ النهائيّ.
    d.interceptors.add(ApiErrorTap());
    return d;
  }
}

class _AuthInterceptor extends Interceptor {
  _AuthInterceptor(this._dio);
  final Dio _dio;

  // Concurrency: many calls fire in parallel from the dashboard. When a
  // 401 hits, the first one starts a refresh; everyone else awaits the
  // same future so we don't hammer /refresh-token. Cleared on completion.
  static Future<RefreshOutcome>? _refreshing;

  /// جيلُ التجديد — يرتفع مع كلّ تجديدٍ ناجح.
  ///
  /// 🐛 علامة «حاولتُ بعد التجديد» كانت مطلقة، فطلبٌ استهلك محاولته
  /// في موجةٍ سابقة يُرفض في الموجة التالية **رغم أنّ الجلسة صارت
  /// سليمة** — فتظهر بطاقةٌ واحدة «تعذّر الجلب» في شاشةٍ كلّ ما فيها
  /// يعمل. والعلامة تعني «حاولتُ بهذا التوكن» لا «حاولتُ إلى الأبد».
  static int _refreshGen = 0;

  /// موت الجلسة يُعلَن **مرّةً واحدة** (المالك ٢٧ أكتوبر: «اكثر من ٢٠ مرّة انتهت الجلسة… والشاشة تتداخل»).
  ///
  /// موجةٌ من الطلبات المتوازية (اللوحة، أعمدة الجدول، فحص الأجهزة) تتقاسم تجديداً واحداً وتُرفض معاً، وكان
  /// كلّ طلبٍ منها يمسح الجلسة ويُطلق إشارته: عشرون رسالة وعشرون انتقالاً لشاشة الحساب يتراكب كلٌّ منها
  /// على سابقه فلا يكتمل أيّها، والمسح يُفرغ ذاكرة الجدول فيطلبها من جديد فتعود موجةٌ أخرى — حلقةٌ لا تقف.
  /// الآن: طلبٌ بدأ بالتوكن الذي أُعلن موته، أو بلا توكنٍ بعد إعلانٍ قريب (المسح وقع)، لا يمسح ولا يُعلن.
  static String? _endedToken;
  static DateTime? _endedAt;
  static const _endQuiet = Duration(seconds: 15);

  static void _resetSessionEnd() {
    _endedToken = null;
    _endedAt = null;
  }

  static Future<void> _endSession(String? token) async {
    final at = _endedAt;
    if (at != null) {
      final sameDead = token != null && token == _endedToken;
      final afterWipe = token == null && DateTime.now().difference(at) < _endQuiet;
      if (sameDead || afterWipe) return;
    }
    _endedToken = token;
    _endedAt = DateTime.now();
    await SessionManager.clearAllSessionData(unregisterFcm: false);
    authExpiredSignal.value = authExpiredSignal.value + 1;
  }

  @override
  void onRequest(
      RequestOptions options, RequestInterceptorHandler handler) async {
    // «كل الشركات»: الوجهة تُحسم أوّلاً — في دورة النداء نفسها قبل أيّ انتظار، فلا يغيّرها قسمٌ يُخفى أو يُغطّى بعده
    // (CompanyRoute.decide: الصريح أوّلاً، والكتابة لا تأخذ وجهة قسمٍ أبداً).
    final decision = CompanyRoute.decide(options);
    // معرّف الجهاز على كلّ طلب (حتى /api/auth/*) — الخادم يفحصه لحدّ الأجهزة
    // (ضدّ مشاركة الحساب). gateLogin يقرأه عند الدخول وتجديد التوكن.
    try {
      options.headers['x-device-id'] = await DeviceId.get();
    } catch (_) {/* لا يُفشل الطلب */}
    // نوع الجهاز لوصفه في «أجهزتي» (لاتينيّ: الترويسات لا تحمل العربيّة بأمان؛ الخادم يعرّبه).
    options.headers['x-device-label'] = AppPlatform.deviceLabel;
    // نسخة التطبيق (٣ نوفمبر — إجبار التحديث، server/appGate.js): ما قبل 3.0.15 لا يرسلها فيُعرف قديماً.
    options.headers.addAll(ApiClient.versionHeaders());
    // كتابةٌ لم تحدّد شركتها وقسمٌ يعرض شركةً أخرى لمسارها، أو كتابةٌ ضمنيّة على مشتركٍ في «كل الشركات» ⇒ لا تُرسل أبداً (لا
    // للمفتوحة ولا لتلك): ردٌّ محلّيّ «لم يُنفَّذ شيء».
    if (decision.refused) {
      return handler.resolve(Response(
        requestOptions: options,
        statusCode: 409,
        data: {
          'success': false,
          'code': CompanyRouteCodes.ambiguous,
          'message': decision.refusalText,
          'local': true,
        },
      ));
    }
    // «كل الشركات»: نداءٌ لشركةٍ من شركات الحساب — توكن الحساب وحده + مفتاحها (lib/api/company_route.dart). لا Bearer الشركة
    // المفتوحة: الخادم يرفض الهويّتين معاً (COMPANY_ROUTE_CONFLICT)، ولا يصل الهاتفَ توكنُ الشركة أبداً.
    final routeKey = decision.key;
    // «كل الصفحات» (٩ نوفمبر): جلسة موظّف ⇒ طريقه هو (توكنه كطلبه العاديّ + المفتاح) — طريق المالك أدناه كما هو حرفاً.
    if (routeKey != null && _employeeSession) return _onEmployeeRoutedRequest(routeKey, options, handler);
    if (routeKey != null) {
      options.headers.remove('Authorization');
      options.headers.remove('x-auth-token');
      String? acct;
      try {
        acct = await AccountApi.accountToken(force: options.extra['_acctForce'] == true);
      } catch (_) {
        acct = null;
      }
      if (acct != null) options.headers['x-account-token'] = acct;
      options.headers['x-company-key'] = routeKey;
      final need = CompanyRefs.requireOf(options.method, options.uri.path, options.data);
      if (need != null) {
        final ref = CompanyRefs.lookup(routeKey, need.idx, need.kind);
        if (ref != null) options.headers['x-company-ref'] = ref;
      }
      options.extra['_routed'] = routeKey;
      return handler.next(options);
    }
    // /api/auth/login + /api/auth/refresh-token must NOT carry a stale
    // token — login takes none, refresh uses adminId in the body.
    final isAuthEndpoint = options.path.contains('/api/auth/');
    if (!isAuthEndpoint) {
      // خزنةٌ لا تُفكّ ترمي هنا فيسقط كلّ طلبٍ بلا ردّ — بلا توكن يردّ الخادم 401 فيُعالَج كالمعتاد.
      String? token;
      try {
        token = await AuthStorage.readToken();
      } catch (_) {
        token = null;
      }
      if (token != null) {
        // v1 sends BOTH headers — Authorization (modern) and x-auth-token
        // (legacy backend routes still read it). Match exactly.
        options.headers['Authorization'] = 'Bearer $token';
        options.headers['x-auth-token'] = token;
      }
    }
    handler.next(options);
  }

  /// «كل الصفحات» (٩ نوفمبر): الجلسة جلسة موظّف — كـ`MergedMode.employeeSession` حرفاً (موظّفٌ مباشر، أو صفّ موظّفٍ من «شركاتي»).
  static bool get _employeeSession => PermissionsService.isEmployee || EmployeeSession.isActive;

  /// طلب موظّفٍ موجَّهٌ لصفحةٍ من صفحاته: **توكنه هو** كما يرسله طلبه العاديّ (Bearer + x-auth-token) + `x-company-key` ومرجع
  /// النافذة كالمالك — ولا `x-account-token` أبداً (لا حساب له). الخادم ينفّذه بصفّه في تلك الصفحة وبصلاحيّاتها هي.
  /// كتابةٌ على مشترك صفحةٍ كتابتها مغلقةٌ من هنا ([CompanyRoute.writeLockOf]) لا تُرسل: ردٌّ محلّيّ بسببها.
  Future<void> _onEmployeeRoutedRequest(String key, RequestOptions options, RequestInterceptorHandler handler) async {
    options.headers.remove('x-account-token');
    String? token;
    try {
      token = await AuthStorage.readToken();
    } catch (_) {
      token = null; // بلا توكن يردّ الخادم 401 بلا صدى ⇒ مسار الجلسة العاديّ
    }
    if (token != null) {
      options.headers['Authorization'] = 'Bearer $token';
      options.headers['x-auth-token'] = token;
    } else {
      options.headers.remove('Authorization');
      options.headers.remove('x-auth-token');
    }
    options.headers['x-company-key'] = key;
    final need = CompanyRefs.requireOf(options.method, options.uri.path, options.data);
    if (need != null) {
      final lock = CompanyRoute.writeLockOf?.call(key);
      if (lock != null) {
        return handler.resolve(Response(
          requestOptions: options,
          statusCode: 409,
          data: {'success': false, 'code': CompanyRouteCodes.writesPaused, 'message': lock, 'local': true},
        ));
      }
      final ref = CompanyRefs.lookup(key, need.idx, need.kind);
      if (ref != null) options.headers['x-company-ref'] = ref;
    }
    options.extra['_routed'] = key;
    options.extra['_routedEmp'] = true;
    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) async {
    final data = response.data;
    // نسخةٌ أقدم من حدّ الخادم ⇒ شاشة «حدّث التطبيق» فوق كلّ شيء (lib/services/update_gate.dart)
    UpdateGate.fromResponse(response.statusCode, data);

    // «كل الشركات»: ردٌّ موجَّه لا يمرّ بمسارات جلسة الشركة المفتوحة (لا تجديد ولا مسح ولا طرد بسببه).
    final routed = response.requestOptions.extra['_routed'];
    if (routed is String) return _onRoutedResponse(routed, response, handler);

    // 403 مع {blocked:true} → المدير محظور من super-admin. نمسح الجلسة
    // ونبعث إشارة للـUI ليطرده لـLoginScreen مع عرض السبب. نضع
    // blockedMessage قبل أن نطلق الإشارة عشان الـMainShell يقرأها.
    if (response.statusCode == 403 && data is Map && data['blocked'] == true) {
      final msg = data['message']?.toString();
      blockedMessage = (msg != null && msg.isNotEmpty)
          ? msg
          : 'تم إيقاف حسابك — تواصل مع الإدارة';
      // نمسح كل ما يتعلّق بالجلسة (token، caches). نلغي unregisterFcm
      // لأن الاتصال بالخادم قد يفشل الآن (لكن الـtoken غير نافع بأي حال).
      await SessionManager.clearAllSessionData(unregisterFcm: false);
      accessBlockedSignal.value = accessBlockedSignal.value + 1;
      return handler.next(response);
    }

    // 🐛 `validateStatus: s < 500` يجعل الـ401 **نجاحاً** في نظر Dio،
    // فيُعالَج هنا لا في `onError`. و`onError` وحده كان يستثني
    // `/api/auth/` — فموظّفٌ يُخطئ كلمة سرّه على `/api/auth/login`
    // يُشغّل مسار التجديد، وقد يُمحى حسابه بسبب خطأٍ مطبعيّ.
    //
    // والاستثناء لازمٌ في **الموضعين**: وجوده في `onError` وحده هو
    // ما أخفى العطل، لأنّ الردّ لا يمرّ بـ`onError` أصلاً.
    if (response.requestOptions.path.contains('/api/auth/')) {
      return handler.next(response);
    }

    // ردٌّ 200 يحمل `{success:false, message:'Token has expired'}` يُعامَل
    // معاملة 401. كان هذا سلوك widgets الساس المباشرة؛ خادمنا لا يُصدر
    // هذا المغلّف اليوم (فُحص: صفر موضع)، فالشرط احتياطٌ لا مسارٌ حيّ —
    // أبقيناه لأنّه مجّانيّ، لا لأنّ نداءً مباشراً على الساس عاد.
    final isExpiredEnvelope = response.statusCode == 401 ||
        (data is Map &&
            data['message'] is String &&
            (data['message'] as String).contains('expired'));
    if (!isExpiredEnvelope) {
      return handler.next(response);
    }
    _noteSuperseded(response.statusCode, data);
    final retry = await _refreshAndRetry(response.requestOptions);
    if (retry != null) {
      return handler.resolve(retry);
    }
    handler.next(response);
  }

  /// ردٌّ موجَّه: توكن الحساب انتهى ⇒ تجديده وإعادةٌ واحدة؛ بلا صدى المفتاح ⇒ لا يُقبل (409 بنصٍّ عربيّ)؛ وإلّا يُحفظ المرجع
  /// إن سُكّ، ويُسقط عرض السعر بعد نجاح تفعيلٍ/تمديد، ويمرّ الردّ كما هو (رفض الخادم يحمل رسالته العربيّة في message).
  Future<void> _onRoutedResponse(String key, Response response, ResponseInterceptorHandler handler) async {
    final o = response.requestOptions;
    final data = response.data;
    if (o.extra['_routedEmp'] == true) return _onEmployeeRoutedResponse(key, response, handler);
    if (response.statusCode == 401 &&
        data is Map &&
        (data['error'] == 'account-token-expired' || data['error'] == 'invalid-account-token') &&
        o.extra['_acctForce'] != true) {
      o.extra['_acctForce'] = true;
      try {
        return handler.resolve(await _dio.fetch<dynamic>(o));
      } catch (_) {
        return handler.next(response);
      }
    }
    final echo = response.headers.value('x-company-key');
    // رفضٌ من حرّاس التوجيه نفسه (COMPANY_*) يمرّ برسالته — لا بيانات فيه تُنسب لشركةٍ خطأ
    final routeRejection = data is Map && CompanyRouteCodes.isRouteCode(data['code']) && data['success'] == false;
    if (echo != key && !routeRejection) {
      return handler.resolve(Response(
        requestOptions: o,
        statusCode: 409,
        data: const {
          'success': false,
          'code': CompanyRouteCodes.echo,
          'message': 'تعذّر التأكّد من الشركة — أعد المحاولة',
        },
      ));
    }
    CompanyRefs.capture(key, o.method, o.uri.path, response.headers, response.data);
    if (o.method.toUpperCase() != 'GET' && !CompanyRoute.keeps(o.uri.path)) CompanyRoute.onWrite?.call(key);
    final ok = (response.statusCode ?? 0) < 300 && !(data is Map && data['success'] == false);
    if (ok) CompanyRefs.consume(key, o.method, o.uri.path);
    handler.next(response);
  }

  /// ردٌّ على طلب موظّفٍ موجَّه. لا تجديد لتوكن حساب (لا حساب له). و**٤٠١ بلا صدى المفتاح** = جلسته هو انتهت عند وسيط
  /// الموظّفين قبل التوجيه (EMPLOYEE_SESSION_REVOKED / EMPLOYEE_DISABLED / SESSION_SUPERSEDED) ⇒ مسار طلبه العاديّ نفسه: السبب
  /// ([_noteSuperseded]) ثمّ التجديد (مرفوضٌ للموظّف) ⇒ طردٌ برسالته — لا 409 الصدى المصطنع. رفض صفحةٍ (بصداه، ولو ٤٠١) يمرّ
  /// برسالته ولا يمسّ جلسته. «كل الصفحات» أُطفئ (COMPANY_ROUTE_DISABLED) ⇒ [CompanyRoute.onEmployeeRouteStopped].
  Future<void> _onEmployeeRoutedResponse(String key, Response response, ResponseInterceptorHandler handler) async {
    final o = response.requestOptions;
    final data = response.data;
    final echo = response.headers.value('x-company-key');
    if (response.statusCode == 401 && echo != key) {
      _noteSuperseded(401, data);
      final retry = await _refreshAndRetry(o);
      if (retry != null) return handler.resolve(retry);
      return handler.next(response);
    }
    final routeRejection = data is Map && CompanyRouteCodes.isEmployeeRouteCode(data['code']) && data['success'] == false;
    if (echo != key && !routeRejection) {
      return handler.resolve(Response(
        requestOptions: o,
        statusCode: 409,
        data: const {
          'success': false,
          'code': CompanyRouteCodes.echo,
          'message': 'تعذّر التأكّد من الصفحة — أعد المحاولة',
        },
      ));
    }
    if (data is Map && data['success'] == false && data['code'] == CompanyRouteCodes.disabled) {
      CompanyRoute.onEmployeeRouteStopped?.call(data['message']?.toString());
    }
    CompanyRefs.capture(key, o.method, o.uri.path, response.headers, response.data);
    if (o.method.toUpperCase() != 'GET' && !CompanyRoute.keeps(o.uri.path)) CompanyRoute.onWrite?.call(key);
    final ok = (response.statusCode ?? 0) < 300 && !(data is Map && data['success'] == false);
    if (ok) CompanyRefs.consume(key, o.method, o.uri.path);
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    // ── إعادة محاولة واحدة على مقبس ميت ──
    //
    // 🐛 بلاغ 2026-08-31: «HttpException: Connection reset by peer» على
    // نداءات SAS4، وطلبات تعود بـ`status=null body=null`.
    //
    // هذا الأثر الجانبيّ المعروف لإبقاء الاتّصال حيّاً (أُضيف في
    // 4.1.0): المقبس المُعاد استعماله قد يكون الخادم أو الوسيط قد أغلقه
    // بالفعل، فيُرسَل الطلب في أنبوب ميت ويعود «reset by peer». لا
    // يكشفه العميل إلّا بالمحاولة — فالمحاولة الثانية تفتح مقبساً
    // جديداً وتنجح.
    //
    // مقصورةٌ على GET: وحدها آمنة التكرار. وعلى أخطاء النقل وحدها —
    // لا على ردٍّ وصل بحالة خطأ.
    // ما لم يغادر الهاتف تملكه [NetRetryInterceptor] (أعاده أو قرّر ألّا يُعاد) — لا إعادةٌ ثانية هنا فوقه. وحين تكون
    // سياستها مطفأة (تحت الاختبار) يبقى هذا المسار كما كان حرفاً.
    final netOwned = NetRetry.policy.enabled && NetRetry.neverSent(err);
    final isTransport = !netOwned &&
        (err.type == DioExceptionType.connectionError ||
            (err.type == DioExceptionType.unknown && err.response == null));

    // ── وبوّابة عابرة من الوسيط ──
    //
    // 🐛 بلاغ 2026-08-31: موجة 502 من Cloudflare بجسمٍ يقول صراحةً
    // `origin_bad_gateway` و`retryable: true`. الطابع الزمنيّ طابق
    // إعادة تشغيل الخادم إلى الثانية: كلّ طلب كان في الطريق أثناء
    // نافذة الإقلاع (~ثانيتان) ارتدّ لأنّ المنفذ كان مغلقاً.
    //
    // وهذا يتكرّر مع **كلّ** نشر. ووضع cluster بنسختين — الحلّ
    // المعتاد — خطرٌ هنا: نسختان تعنيان جدولَي مهامّ ورسائل واتساب
    // مكرّرة. فالمكان الصحيح للمعالجة هو العميل.
    //
    // 502/503/504 وحدها: أخطاء وسيط عابرة. 500 مستثناة عمداً — عطل
    // تطبيقٍ حقيقي، وإعادته تُخفي الخلل وتضاعف الحمل.
    final code = err.response?.statusCode ?? 0;
    final isGatewayBlip = code == 502 || code == 503 || code == 504;

    final isIdempotent = err.requestOptions.method.toUpperCase() == 'GET';
    if ((isTransport || isGatewayBlip) &&
        isIdempotent &&
        err.requestOptions.extra['_retried'] != true) {
      err.requestOptions.extra['_retried'] = true;
      // مهلة قبل إعادة بوّابة عابرة: الخادم يحتاج ثوانيَ ليقلع، وإعادة
      // فوريّة تصطدم بالنافذة نفسها. أمّا المقبس البائت فيُعاد فوراً —
      // المقبس الجديد جاهز حالاً.
      if (isGatewayBlip) {
        await Future<void>.delayed(const Duration(milliseconds: 1200));
      }
      try {
        final res = await _dio.fetch<dynamic>(err.requestOptions);
        return handler.resolve(res);
      } catch (_) {
        // فشلت الثانية أيضاً — انقطاع حقيقي لا نافذة إقلاع.
        return handler.next(err);
      }
    }

    if (err.response?.statusCode != 401) {
      return handler.next(err);
    }
    // الموجَّه لا يلمس جلسة الشركة المفتوحة (لا تجديد ولا مسح) — إلّا طلب موظّفٍ عاد ٤٠١ بلا صدى المفتاح: جلسته هو انتهت
    // قبل التوجيه ⇒ مسار طلبه العاديّ أدناه (كـ[_onEmployeeRoutedResponse]).
    final routed = err.requestOptions.extra['_routed'];
    if (routed is String) {
      final ownSession =
          err.requestOptions.extra['_routedEmp'] == true && err.response?.headers.value('x-company-key') != routed;
      if (!ownSession) return handler.next(err);
    }
    if (err.requestOptions.path.contains('/api/auth/')) {
      return handler.next(err);
    }
    _noteSuperseded(err.response?.statusCode, err.response?.data);
    final retry = await _refreshAndRetry(err.requestOptions);
    if (retry != null) {
      return handler.resolve(retry);
    }
    handler.next(err);
  }

  /// Pro: `401 {code}` — جلسة موظّفٍ أنهاها الخادم، ولكلّ رمزٍ سببه:
  /// `SESSION_SUPERSEDED` (دخل من جهازٍ آخر)، `EMPLOYEE_DISABLED` (عطّله
  /// المدير)، `EMPLOYEE_SESSION_REVOKED` (حُذف أو تغيّر مديره/نطاقه) — الخادم
  /// يطرده فوراً منذ 05d47d3 لا بعد ٢٤ ساعة. يُحفظ السبب (نصّ الخادم، وإلّا
  /// نصّ الرمز) قبل مسار التجديد؛ والتجديد مرفوضٌ للموظّف فيمسح
  /// [_refreshAndRetry] الجلسة ويُطلق [authExpiredSignal] كالمعتاد، ويعرض
  /// MainShell السبب لا «انتهت الجلسة».
  static final _employeeEndedText = {
    'SESSION_SUPERSEDED': EmployeeSession.supersededMessage,
    'EMPLOYEE_DISABLED': 'حساب الموظف معطّل — راجع المدير',
    'EMPLOYEE_SESSION_REVOKED': 'انتهت جلسة الموظف — سجّل الدخول من جديد',
  };

  static void _noteSuperseded(int? status, Object? data) {
    if (status != 401 || data is! Map) return;
    final fallback = _employeeEndedText[data['code']];
    if (fallback == null) return;
    EmployeeSession.noteSuperseded(data['message']?.toString(),
        fallback: fallback);
  }

  /// Coordinates a single refresh + retries the failed request with the
  /// new token. Concurrent callers (5 dashboard fetches racing) all wait
  /// on the same future so refresh-token is hit at most once.
  Future<Response?> _refreshAndRetry(RequestOptions failed) async {
    // 🐛 كان هذا الفحص **بعد** التجديد، فكلّ ٤٠١ يُطلق تجديدَين:
    // الأوّل يضع العلامة، والمحاولة المُعادة تفشل فتدخل هنا فتُجدّد
    // ثانيةً قبل أن تقرأ العلامة. تقديمه يوقف الازدواج من أصله.
    // الرفض يقع فقط إن كانت المحاولة السابقة **بهذا التوكن نفسه**.
    // ٢٠٢٦-٠٩-٢٢ — سقفٌ مطلق فوق حارس الجيل. الحارس أدناه يقارن ختماً
    // أُخذ **قبل** التجديد بعدّادٍ يزيده التجديد الناجح — فلا يتساويان
    // أبداً ما دام التجديد ينجح. وخادمٌ يمنح توكناً جديداً في كلّ مرّة
    // ثمّ يردّ ٤٠١ عليه (حسابٌ أُوقف، صلاحيّةٌ سُحبت) كان يُدخلنا دورةً
    // لا تنتهي: تجديد ← إعادة ← ٤٠١ ← تجديد… تقصف الخادم وتُجمّد الواجهة.
    final attempts = (failed.extra['__refresh_attempts'] as int?) ?? 0;
    if (attempts >= 2) return null;
    failed.extra['__refresh_attempts'] = attempts + 1;

    if (failed.extra['__retried_after_refresh'] == true &&
        failed.extra['__refresh_gen'] == _refreshGen) {
      return null;
    }
    failed.extra['__retried_after_refresh'] = true;
    failed.extra['__refresh_gen'] = _refreshGen;

    // نلتقط التوكن **قبل** التجديد لنعرف لاحقاً هل تغيّر فعلاً.
    final before = await AuthStorage.readToken();
    final outcome = await _runRefresh();
    if (outcome != RefreshOutcome.ok) {
      // 2026-07-12 fix (v1 parity): refresh فشل حقيقي (شبكة/توكن الأب
      // منتهي). نمسح ونرمي المستخدم لـlogin. سابقاً كان الموظف يمسح
      // فوراً حتى عند 401 عابر بدون refresh — تم الإصلاح بالسماح للـ
      // refresh أوّلاً في AuthApi.refreshToken.
      // الجلسة لا تُمحى إلّا بحكمٍ صريح من الخادم. انقطاعُ شبكةٍ أو
      // مهلةٌ أو حدُّ طلبات ليست دليلاً على موت الجلسة — وكانت تُخرج
      // الموظّف من حسابه وسط عمله.
      if (outcome == RefreshOutcome.networkFailure) return null;
      // 🐛 كان المسح مشروطاً بكون المستخدم موظّفاً — فمديرٌ عاديّ
      // رُفضت جلسته صراحةً لا يُمحى ولا يُطالَب بالدخول أبداً، إذ لا
      // سبيل آخر في التطبيق كلّه إلى شاشة الدخول. الرفض الصريح ينهي
      // الجلسة أيّاً كان صاحبها.
      // 2026-07-14: نمسح كل caches الجلسة عبر SessionManager بدلاً
      // من Auth + Perms فقط — سابقاً كان الأدمن التالي يشوف رواسب
      // (subscribers list، device snapshots) من الجلسة السابقة. ومرّةً لكلّ جلسة ([_endSession]).
      await _endSession(before);
      return null;
    }
    // كلّ نداءات التطبيق تمرّ على خادمنا (/api/**)، فالتوكن الصحيح هو
    // `token` دائماً — `admin token` للأدمن. والموظّف لا يصل هنا أصلاً:
    // `AuthApi.refreshToken()` تردّ null له، فيمرّ من فرع الطرد أعلاه.
    // ولا يوجد توكن ساسٍ على الجهاز: حُذف في 2026-09-15 لأنّه كان
    // يُكتب ولا يُقرأ (انظر `_kSas4TokenLegacy`).
    //
    // ⚠️ وحارس «لا تُعِد مرّتين» لم يُنقَل إلى هنا في الدمج: هو أعلى
    // في الدالّة بصيغةٍ أقوى — سقفُ محاولاتٍ مطلق فوق حارس الجيل.
    // وضعُ نسخةٍ ثانيةٍ هنا يجعل الأولى ميّتةً ويُخفي أيّهما يعمل.
    final newToken = await AuthStorage.readToken();
    if (newToken == null) return null;
    failed.headers['Authorization'] = 'Bearer $newToken';
    failed.headers['x-auth-token'] = newToken;
    Response? retried;
    try {
      retried = await _dio.fetch(failed);
    } catch (e) {
      if (!kReleaseMode) debugPrint('🔴 retry after refresh failed: $e');
      return null;
    }

    // ⚠️ **الجلسة الشبح.**
    //
    // تجديد الموظّف «ينجح» ولا يُجدّد شيئاً: يكتب في `auth.sas4_token`
    // بينما التوكن المُرسَل هو `auth.token` ولا يُمسّ. فلو اكتفينا بـ
    // `outcome == ok` لَما خرج الموظّف أبداً بعد موت توكنه (٢٤ ساعة)،
    // ولبقي يرى شاشاتٍ فارغة إلى الأبد بلا طلب دخولٍ ولا سبيل تعافٍ.
    //
    // والحكم القاطع: تجديدٌ **لم يغيّر التوكن** ثمّ محاولةٌ عادت ٤٠١
    // ⇒ الجلسة ميتة حقّاً. وهذا ليس تعثّر شبكة، فالخادم ردّ فعلاً.
    final unchanged = before != null && before == newToken;
    if (unchanged && retried.statusCode == 401) {
      await _endSession(before);
      return null;
    }
    return retried;
  }

  Future<RefreshOutcome> _runRefresh() => sharedRefresh();

  /// التجديد المشترك — للمعترض و[ApiClient.refreshSession] معاً، فموجة 401
  /// وصفٌّ جماعيٌّ انتهت جلسته في اللحظة نفسها يتقاسمان نداءً واحداً.
  static Future<RefreshOutcome> sharedRefresh() async {
    final inFlight = _refreshing;
    if (inFlight != null) return inFlight;
    final f = AuthApi.refreshTokenDetailed();
    _refreshing = f;
    try {
      final r = await f;
      // جيلٌ جديد ⇒ التوكن تغيّر ⇒ من استهلك محاولته سابقاً يستحقّ أخرى.
      if (r == RefreshOutcome.ok) _refreshGen++;
      return r;
    } finally {
      _refreshing = null;
    }
  }
}

/// محوّلٌ لا يتّصل: يعيد ترويسات الطلب النهائيّة (بعد المعترضات) جسماً — لـ[ApiClient.headersFor].
class _HeaderEchoAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final h = <String, String>{};
    options.headers.forEach((k, v) {
      if (v != null) h[k] = '$v';
    });
    final key = h['x-company-key'];
    return ResponseBody.fromString(
      jsonEncode({'_echo': true, 'h': h}),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
        if (key != null) 'x-company-key': [key],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
