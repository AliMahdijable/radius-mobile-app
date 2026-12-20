import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../core/platform/app_platform.dart';
import '../core/platform/store_policy.dart';
import '../core/util/server_time.dart';
import '../services/account_service.dart';
import '../services/device_id.dart';
import 'api_client.dart';
import 'api_error_tap.dart';
import 'auth_api.dart';
import 'net_retry.dart';
import 'wa_share_models.dart';

/// Pro البند ٤ — نقاط طبقة الحساب على الخادم: `/api/account/*`.
///
/// ⚠️ عميل Dio **مستقلّ** عن `ApiClient.dio`: معترضه يُلصق توكن الساس على كلّ
/// طلب، ويعدّ أيّ 401 (أو رسالةً فيها expired) انتهاءَ جلسة الساس فيمسحها.
/// هنا التوكن توكن **الحساب** في `x-account-token` (لا Authorization — حارس
/// الحظر العامّ في الخادم يفكّ أيّ Bearer)، وأخطاؤه لا تمسّ جلسة الساس.
class AccountApi {
  AccountApi._();

  static final Dio _dio = _build();

  static Dio _build() {
    final d = Dio(BaseOptions(
      baseUrl: ApiClient.baseUrl,
      // ٨ث ثمّ إعادةٌ وحدها لما لم يغادر الهاتف (١٦ ديسمبر — [NetRetryInterceptor])، كان ١٥ث بلا إعادة.
      connectTimeout: NetRetry.firstConnectTimeout,
      receiveTimeout: const Duration(seconds: 20),
      validateStatus: (s) => s != null && s < 500,
      headers: const {'Accept': 'application/json'},
    ));
    d.interceptors
      // «النت ينقطع ويرجع»: أوّلاً — الإعادة تمرّ بالتنقية و«اشرحلي» كأيّ طلب.
      ..add(NetRetryInterceptor(d))
      // آيفون: رسائل الخادم الداعية للشراء («فعّل كوداً»، «رقِّ باقتك») تُنقّى
      // قبل أن تصل أيّ شاشة (App Store 3.1.1). غير آيفون: لا يلمس شيئاً.
      ..add(StoreSafeMessagesInterceptor())
      // «اشرحلي» في شاشات الحساب («شركاتي»): رمز الرفض ورسالته في الذاكرة —
      // بعد التنقية فيطابق ما يُعرض على آيفون.
      ..add(ApiErrorTap());
    return d;
  }

  /// منفذا الاختبار وحده (كمنفذَي `LoginScreen`): العميل — يُستبدل محوّله
  /// بخادمٍ وهميّ كما يُستبدل محوّل `ApiClient.dio` — ومصدر توكن الحساب،
  /// فـFirebase لا يعمل في `flutter test`.
  @visibleForTesting
  static Dio get dio => _dio;
  @visibleForTesting
  static Future<String?> Function({bool force}) tokenSource = AccountService.idToken;

  /// توكن الحساب (Firebase) — لنداءات «كل الشركات» الموجَّهة على ApiClient (x-account-token)، من منفذ الاختبار نفسه.
  static Future<String?> accountToken({bool force = false}) => tokenSource(force: force);

  static Future<Response<Map<String, dynamic>>> _send(
    String method,
    String path, {
    Object? data,
    Map<String, String> headers = const {},
  }) async {
    Future<Response<Map<String, dynamic>>> once(bool force) async {
      final token = await tokenSource(force: force);
      if (token == null) {
        throw const AccountApiException('no-account', 'account.err_signed_out', 401);
      }
      return _dio.request<Map<String, dynamic>>(
        path,
        data: data,
        options: Options(method: method, headers: {
          ...ApiClient.versionHeaders(),
          ...headers,
          'x-account-token': token,
          'x-device-id': await DeviceId.get(),
        }),
      );
    }

    try {
      var res = await once(false);
      final err = res.data?['error'];
      if (res.statusCode == 401 &&
          (err == 'account-token-expired' || err == 'invalid-account-token')) {
        res = await once(true); // توكنٌ قديم بعد تأكيد البريد/انقضاء الساعة
      }
      return res;
    } on DioException catch (e) {
      throw AccountApiException('network', 'account.err_network', e.response?.statusCode ?? 0);
    }
  }

  static AccountApiException _fail(Response<Map<String, dynamic>> res) {
    final b = res.data ?? const {};
    final code = (b['error'] ?? 'error').toString();
    final msg = (b['message'] as String?)?.trim();
    return AccountApiException(code, msg?.isNotEmpty == true ? msg! : _keyFor(code), res.statusCode ?? 0);
  }

  static String _keyFor(String code) => switch (code) {
        'email-not-verified' => 'account.err_not_verified',
        'account-disabled' => 'account.err_account_disabled',
        'auth-unavailable' => 'account.err_network',
        // توكن الحساب رُفض حتى بعد تجديده — «سجّل الدخول من جديد» لا «حدث خطأ».
        'no-account-token' || 'invalid-account-token' || 'account-token-expired' =>
          'account.err_signed_out',
        _ => 'account.err_generic',
      };

  /// أوّل دخول (ببريدٍ مؤكَّد): ينشئ الحساب، والتجربة ١٤ يوماً إن لم يأخذها
  /// البريد سابقاً. تكراره آمن (لا يجدّد التجربة).
  static Future<AccountMe> bootstrap() async {
    final res = await _send('POST', '/api/account/bootstrap');
    if (res.statusCode != 200) throw _fail(res);
    return AccountMe.fromJson(res.data ?? const {});
  }

  static Future<AccountMe> me() async {
    final res = await _send('GET', '/api/account/me');
    if (res.statusCode != 200) throw _fail(res);
    return AccountMe.fromJson(res.data ?? const {});
  }

  /// تفعيل كود. الخادم يطبّع ما يكتبه المستخدم (شرطات، أرقام عربيّة…).
  /// كود «مقاعد الموظّفين» (٢٣ نوفمبر — الخادم e7c6700) يمنح مقاعد حتى موعدها ولا يمسّ الاشتراك ⇒ [AccountRedeem.seats] و`seatsUntil`.
  /// الرفض: رمزٌ معروف ⇒ صياغة التطبيق، وإلّا رسالة الخادم العربيّة، وإلّا «حدث خطأ» (كالموقع 190cba6).
  static Future<AccountRedeem> redeemCode(String code) async {
    final res = await _send('POST', '/api/account/redeem-code', data: {'code': code});
    final b = res.data ?? const {};
    if (res.statusCode == 200 && b['ok'] == true) {
      final s = b['subscription'];
      final sub = s is Map<String, dynamic> ? AccountSubscription.fromJson(s) : (await me()).subscription;
      return AccountRedeem(
        subscription: sub,
        seats: _count(b['seats']) ?? 0,
        seatsUntil: AccountSubscription._d(b['seatsUntil']),
      );
    }
    final code0 = (b['error'] ?? 'error').toString();
    final key = _redeemKey(code0);
    final msg = (b['message'] as String?)?.trim() ?? '';
    throw AccountApiException(code0, key == 'account.err_generic' && msg.isNotEmpty ? msg : key, res.statusCode ?? 0);
  }

  static String _redeemKey(String code) => switch (code) {
        'empty-code' => 'account.code_empty',
        'not-found' || 'invalid-code' => 'account.code_not_found',
        'already-used' => 'account.code_used',
        'revoked' => 'account.code_revoked',
        'too-many-attempts' => 'account.err_too_many',
        'in-progress' => 'account.code_in_progress',
        // «مقاعد الموظّفين»: الكود يُرفض ولا يُحرق
        'seats-unlimited' => 'account.code_seats_unlimited',
        'seats-inactive' => 'account.code_seats_inactive',
        'no-account' => 'account.err_generic',
        _ => 'account.err_generic',
      };

  static Future<List<LinkedCompany>> companies() async {
    final res = await _send('GET', '/api/account/companies');
    if (res.statusCode != 200) throw _fail(res);
    final list = res.data?['companies'];
    return list is List
        ? list.whereType<Map<String, dynamic>>().map(LinkedCompany.fromJson).toList()
        : const [];
  }

  /// ٢٠ ديسمبر — «المخزن المشترك» للمبيعات: صفحات الحساب ومخزنه (`GET /api/account/sales-pool`). مطفأٌ للحساب ⇒ enabled=false.
  /// يرمي [AccountApiException].
  static Future<SalesPoolAccount> salesPool() async {
    final res = await _send('GET', '/api/account/sales-pool');
    if (res.statusCode != 200 || res.data?['success'] != true) throw _fail(res);
    return SalesPoolAccount.fromJson(res.data ?? const {});
  }

  /// يُنشئ المخزن أو يضبط صفحاته (`PUT`): المنضمّة تنقل موادّها لصاحبه، والخارجة تستردّ ما أدخلته. ⇒ ok أو رسالة الخادم العربيّة
  /// (تعارض الأسماء/الأكواد بأسمائها، صفحةٌ مقفلة…). [unsure] = لم يصل حكم (انقطاع) — يُعاد فتح النافذة لرؤية الحال قبل أيّ إعادة.
  static Future<({bool ok, String? message, bool unsure})> setSalesPool(
      {required String holder, required List<String> members}) async {
    try {
      final res = await _send('PUT', '/api/account/sales-pool', data: {'holder': holder, 'members': members});
      if (res.statusCode == 200 && res.data?['success'] == true) return (ok: true, message: null, unsure: false);
      final m = (res.data?['message'] as String?)?.trim();
      return (ok: false, message: (m == null || m.isEmpty) ? null : m, unsure: res.data?['code'] == 'SALES_POOL_UNSURE');
    } on AccountApiException catch (e) {
      return (ok: false, message: e.message.startsWith('account.') ? null : e.message, unsure: e.code == 'network');
    }
  }

  /// «فكّ المخزن» (`DELETE`): كلّ صفحةٍ تستردّ ما أدخلته، وصاحبه يبقى بموادّه.
  static Future<({bool ok, String? message, bool unsure})> dissolveSalesPool(String holder) async {
    try {
      final res = await _send('DELETE', '/api/account/sales-pool?holder=${Uri.encodeQueryComponent(holder)}');
      if (res.statusCode == 200 && res.data?['success'] == true) return (ok: true, message: null, unsure: false);
      final m = (res.data?['message'] as String?)?.trim();
      return (ok: false, message: (m == null || m.isEmpty) ? null : m, unsure: res.data?['code'] == 'SALES_POOL_UNSURE');
    } on AccountApiException catch (e) {
      return (ok: false, message: e.message.startsWith('account.') ? null : e.message, unsure: e.code == 'network');
    }
  }

  /// ٨ نوفمبر — «موظّفٌ بأكثر من صفحة»: موظّفو صفحات الحساب وصفحاته (`GET /api/account/employees`) لورقة «إضافة من صفحةٍ أخرى».
  /// يرمي [AccountApiException] (رسالةٌ عربيّة أو مفتاح ترجمة `account.`).
  static Future<AccountEmployees> employees() async {
    final res = await _send('GET', '/api/account/employees');
    if (res.statusCode != 200 || res.data?['success'] != true) throw _fail(res);
    return AccountEmployees.fromJson(res.data ?? const {});
  }

  /// يضيف [employeeId] (من صفحةٍ في الحساب) إلى الصفحة [toPageId] بصلاحيّاته الحاليّة — صفٌّ خاصٌّ بها مربوطٌ بشخصه، ويدخل باسمه
  /// الأصليّ ويتنقّل بين صفحاته. الرفض برسالة الخادم العربيّة (ليس في حسابك، مضافٌ أصلاً، حدّ الموظّفين…).
  /// ⇒ ok، أو رسالة الرفض. أوّل إضافةٍ للشخص لصفحةٍ أخرى (مراجعة ٨ نوفمبر): [newPassword] كلمة مروره الجديدة — مرّةً واحدة يسلّمها
  /// المالك له (القديمة لم تعد تعمل: من كان يعرفها لا يدخل صفحات الحساب الأخرى)، و[loginUsername] اسم دخوله.
  static Future<({bool ok, String? message, String? newPassword, String? loginUsername})> linkEmployee(
      {required int employeeId, required String toPageId}) async {
    try {
      final res = await _send('POST', '/api/account/employees/link', data: {'employee_id': employeeId, 'to_page_id': toPageId});
      if (res.statusCode == 200 && res.data?['success'] == true) {
        final pw = (res.data?['new_password'] as String?)?.trim();
        final login = (res.data?['login_username'] as String?)?.trim();
        return (
          ok: true,
          message: null,
          newPassword: (pw == null || pw.isEmpty) ? null : pw,
          loginUsername: (login == null || login.isEmpty) ? null : login,
        );
      }
      final m = (res.data?['message'] as String?)?.trim();
      return (ok: false, message: (m == null || m.isEmpty) ? 'تعذّرت الإضافة — حاول بعد قليل' : m, newPassword: null, loginUsername: null);
    } on AccountApiException catch (e) {
      return (ok: false, message: e.message.startsWith('account.') ? null : e.message, newPassword: null, loginUsername: null);
    }
  }

  /// «كل الشركات»: شركات الحساب وحال كلٍّ منها (`GET /api/account/merged/companies` — لا قائمة مشتركين ولا توكن). الجسم كما
  /// وصل، أو `null`: التوجيه مطفأٌ لهذا الحساب (409 COMPANY_ROUTE_DISABLED) أو تعذّر — فلا وضع «كل الشركات».
  static Future<Map<String, dynamic>?> mergedCompaniesRaw() async {
    try {
      final res = await _send('GET', '/api/account/merged/companies');
      if (res.statusCode != 200) return null;
      return res.data;
    } on AccountApiException {
      return null;
    }
  }

  /// «استئناف الشركة» — دخول شركةٍ مربوطةٍ بالحساب **كمدير** بلا كلمة سرٍّ ولا رمز صورة: الخادم يسلّم جلسته المحفوظة
  /// لها (ساسها يؤكّدها) أو يجدّدها بتجديده المحروس، وايرث لنك توكن جلستنا — بحرّاس الدخول نفسها (الاشتراك، حدّ
  /// الأجهزة بمعرّف هذا الجهاز، الحظر، حدّ الشركات، والتحقّق بخطوتين ⇒ لا استئناف). مسار الويب نفسه منذ ١٨ أكتوبر.
  ///
  /// ردٌّ ناجح بشكل ردّ الدخول ⇒ [LoginSuccess]. وأيّ شيءٍ غيره ⇒ `null` بلا رسالة: المتّصل يكمل بالدخول المعتاد
  /// (كلمة السرّ المحفوظة، أو النموذج) فيرى المدير رسالة ذلك الدخول إن رُفض — مفتاح الإيقاف (503)، ساسٌ يطلب كابتشا
  /// وجلسته قاربت الانتهاء، كلمة سرٍّ تغيّرت، التحقّق بخطوتين، الوطنيّ للويب وحده، الشبكة…
  ///
  /// ⚠️ `x-device-label` لازم: به يعرف الخادم أنّ الطلب من التطبيق (الوطنيّ للويب وحده ما لم يُفتح للشريك)، ومعرّف
  /// الجهاز من `x-device-id` كالدخول (لا كوكي لهذا العميل) — الجهاز نفسه في «أجهزتي».
  static Future<LoginResult?> resumeCompany(LinkedCompany c) async {
    if (c.isEmployee || c.sasCode.trim().isEmpty || c.username.trim().isEmpty) return null;
    try {
      final res = await _send('POST', '/api/account/companies/resume',
          data: {'sas_code': c.sasCode, 'username': c.username},
          headers: {'x-device-label': AppPlatform.deviceLabel});
      final body = res.data;
      if (res.statusCode != 200 || body == null || body['success'] != true) return null;
      final s = AuthApi.sessionFromBody(body);
      return s is LoginSuccess ? s : null;
    } catch (_) {
      return null;
    }
  }

  /// «إشعارات كلّ شركاتي» (٤ نوفمبر — المالك: «اي هاي ضروريه لان كل وكيل اذا عدنه اكثر من شركه كيف بهيج حاله»): توكن دفع
  /// الهاتف للحساب (`POST /api/account/push/register`)، فيصله دفع كلّ شركةٍ مربوطةٍ به كمدير — باسمها — لا المفتوحة وحدها.
  /// صامت: false = لا حساب على الجهاز أو تعذّر (يُعاد عند الدخول التالي أو تجدّد التوكن).
  static Future<bool> registerPush(String token, String deviceInfo) async {
    try {
      final res = await _send('POST', '/api/account/push/register', data: {'token': token, 'deviceInfo': deviceInfo});
      return res.statusCode == 200 && res.data?['success'] == true;
    } catch (_) {
      return false;
    }
  }

  /// الخروج من الحساب: الهاتف لا يبقى له (قبل خروج Firebase — توكن الحساب ما زال صالحاً). صامت.
  static Future<bool> unregisterPush(String token) async {
    try {
      final res = await _send('POST', '/api/account/push/unregister', data: {'token': token});
      return res.statusCode == 200 && res.data?['success'] == true;
    } catch (_) {
      return false;
    }
  }

  /// دليل الشركات المعروفة (يضبطه المالك) — «إضافة شركة» تختار منه.
  static Future<List<DirectoryCompany>> sasDirectory() async {
    final res = await _send('GET', '/api/account/sas-directory');
    if (res.statusCode != 200) throw _fail(res);
    final list = res.data?['companies'];
    return list is List
        ? list.whereType<Map<String, dynamic>>().map(DirectoryCompany.fromJson).where((c) => c.url.isNotEmpty).toList()
        : const [];
  }

  /// «احسب كلفة الباقات» (١٨ ديسمبر): أساس «الصافي» بالتقارير لحساب صاحبها — `true` = النقديّ (المال المستلم − المصاريف، بلا
  /// طرح كلفة الباقات)، `false` = بعد كلفة الباقات (الافتراضيّ، كما كان). خادمٌ أقدم (404) ⇒ الافتراضيّ.
  static Future<bool> reportCashBasis() async {
    final res = await _send('GET', '/api/account/report-prefs');
    if (res.statusCode == 404) return false;
    if (res.statusCode != 200 || res.data?['success'] != true) throw _fail(res);
    final d = res.data?['data'];
    return d is Map && d['net_basis'] == 'cash';
  }

  /// يحفظ أساس «الصافي» لحساب صاحبه ويعيد ما حفظه الخادم.
  static Future<bool> setReportCashBasis(bool cash) async {
    final res = await _send('PUT', '/api/account/report-prefs', data: {'net_basis': cash ? 'cash' : 'cost'});
    if (res.statusCode != 200 || res.data?['success'] != true) throw _fail(res);
    final d = res.data?['data'];
    return d is Map && d['net_basis'] == 'cash';
  }

  /// «طبّقه على كل صفحاتي» (١٩ ديسمبر — المالك: «كل صفحه منفصله مو احسن او خيار يعمهه على الكل»): «اسمك في السجلات» نفسه لكلّ
  /// صفحةٍ مربوطةٍ بالحساب كمدير (`PUT /api/account/manager-alias/all`، الخادم 0e767112)؛ الفارغ يمسحه منها كلّها. [pages] = كم صفحةً
  /// كُتب فيها، و[skipped] = روابط قديمة بلا معرّف لم تُمسّ. لا يرمي: الرفض أو تعذّر الشبكة ⇒ `ok: false` ورسالة الخادم إن كانت.
  static Future<({bool ok, int pages, int skipped, String? message})> setManagerAliasAll(String alias) async {
    try {
      final res = await _send('PUT', '/api/account/manager-alias/all', data: {'alias': alias.trim()});
      final b = res.data ?? const <String, dynamic>{};
      if (res.statusCode != 200 || b['success'] != true) {
        final m = (b['message'] as String?)?.trim();
        return (ok: false, pages: 0, skipped: 0, message: (m == null || m.isEmpty) ? null : m);
      }
      return (ok: true, pages: (b['pages'] as num?)?.toInt() ?? 0, skipped: (b['skipped'] as num?)?.toInt() ?? 0, message: null);
    } catch (_) {
      return (ok: false, pages: 0, skipped: 0, message: null);
    }
  }

  /// «واتساب واحد لكلّ صفحاتك» (١٨ ديسمبر — [WaShareState]): صفحات الحساب وحال واتسابها ومشاركاتها. خادمٌ أقدم (404) أو مفتاحٌ
  /// مطفأ أو ليس مدير الحساب أو أيّ تعذّر ⇒ null (لا بطاقة).
  static Future<WaShareState?> waShare() async {
    try {
      final res = await _send('GET', '/api/account/wa-share');
      return res.statusCode == 200 ? WaShareState.fromJson(res.data) : null;
    } catch (_) {
      return null;
    }
  }

  /// الصفحة [adminId] ترسل من واتساب الصفحة [hostId].
  static Future<WaShareResult> startWaShare(String adminId, String hostId) =>
      _waShareWrite('PUT', '/api/account/wa-share', {'admin_id': adminId, 'host_admin_id': hostId});

  /// الصفحة [adminId] تعود لواتسابها.
  static Future<WaShareResult> stopWaShare(String adminId) =>
      _waShareWrite('DELETE', '/api/account/wa-share/${Uri.encodeComponent(adminId)}', null);

  static const _waShareFailed = 'تعذّر الحفظ الآن — لم يتغيّر شيء، أعد المحاولة';

  static Future<WaShareResult> _waShareWrite(String method, String path, Object? data) async {
    try {
      final res = await _send(method, path, data: data);
      final st = res.statusCode == 200 ? WaShareState.fromJson(res.data) : null;
      if (st != null) return (data: st, error: null, code: null);
      final b = res.data ?? const <String, dynamic>{};
      final msg = (b['message'] as String?)?.trim();
      return (data: null, error: msg?.isNotEmpty == true ? msg : _waShareFailed, code: b['code']?.toString());
    } catch (_) {
      return (data: null, error: _waShareFailed, code: null);
    }
  }

  static Future<void> removeCompany(LinkedCompany c) async {
    final res = await _send('POST', '/api/account/companies/remove',
        data: {'sasCode': c.sasCode, 'username': c.username});
    if (res.statusCode != 200 && res.statusCode != 404) throw _fail(res);
  }

  /// «موظّفو الصفحة» (١٠ ديسمبر — حادثة moh883: مديرٌ أزال صفحته فتوقّف موظّفوه): عدد الموظّفين الفعّالين لكلّ صفحةٍ يديرها
  /// الحساب، بمفتاح «رمز|يوزر» كمفتاح صفّ «شركاتي». خادمٌ أقدم (404) أو أيّ تعذّر ⇒ خريطةٌ فارغة — نافذة الإزالة كما كانت.
  static Future<Map<String, int>> companyEmployees() async {
    try {
      final res = await _send('GET', '/api/account/companies/employees');
      final body = res.statusCode == 200 ? res.data : null;
      final pages = body?['pages'];
      if (pages is! List) return const {};
      final out = <String, int>{};
      for (final p in pages.whereType<Map>()) {
        final code = p['sasCode'], user = p['username'], n = p['employees'];
        if (code is String && user is String && n is num) out['$code|$user'] = n.toInt();
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  // ───────────── حذف الحساب (إرشاد أبل 5.1.1(v)) ─────────────

  /// يحذف حساب Pro على الخادم: الحساب وربط شركاته وأجهزته المسجّلة. بيانات
  /// الساس ومشتركوه لا تُمسّ (هي ملك الساس لا الحساب).
  ///
  /// النجاح: 200 (ما لم يقل `ok:false`)، أو 404 `no-account` — الحساب محذوفٌ
  /// سلفاً (من جهازٍ آخر)، والنتيجة التي أرادها المستخدم حاصلة. أيّ 404 آخر
  /// (مسارٌ غير منشور مثلاً) **خطأ** لا نجاح: لا نُبلغ «حُذف» ولم يُحذف شيء.
  /// خطأ الخادم (٥xx) يُقرأ «تعذّر الحذف الآن» لا «تأكّد من الإنترنت».
  static Future<void> deleteAccount() async {
    final Response<Map<String, dynamic>> res;
    try {
      res = await _send('POST', '/api/account/delete');
    } on AccountApiException catch (e) {
      if (e.code == 'network' && e.status >= 500) {
        throw AccountApiException('server-error', 'account.delete_err_server', e.status);
      }
      rethrow;
    }
    final b = res.data ?? const {};
    final status = res.statusCode ?? 0;
    final code = (b['error'] ?? '').toString();
    if (status == 200 && b['ok'] != false) return;
    if (status == 404 && code == 'no-account') return;
    final msg = (b['message'] as String?)?.trim();
    throw AccountApiException(
      code.isEmpty ? 'delete-failed' : code,
      msg?.isNotEmpty == true ? msg! : _deleteKey(code),
      status,
    );
  }

  static String _deleteKey(String code) => switch (code) {
        'requires-recent-login' || 'recent-login-required' => 'account.delete_err_recent_login',
        'too-many-attempts' => 'account.err_too_many',
        'in-progress' => 'account.delete_err_in_progress',
        'account-disabled' => 'account.err_account_disabled',
        'auth-unavailable' => 'account.delete_err_server',
        'no-account-token' || 'invalid-account-token' || 'account-token-expired' =>
          'account.err_signed_out',
        _ => 'account.delete_failed',
      };

  // ───────────── «أجهزتي» (حدّ الأجهزة = شركات الباقة + ١) ─────────────

  /// الأجهزة النشطة للحساب (ظهرت خلال ٣٠ يوماً) وحدّها.
  ///
  /// بتوكن الحساب وحده: حدّ الأجهزة يُفحص عند دخول الساس وتجديد توكنه لا
  /// هنا، فتعمل والجهاز نفسه مرفوضٌ عند الحدّ — وهي مخرجه الوحيد منه.
  /// «هذا الجهاز» كما يراه الخادم (`current` = معرّف `x-device-id`)، وإن لم
  /// يُرسله فمعرّفنا المحلّيّ — هو نفسه ما أُرسل.
  static Future<AccountDevices> listDevices() async {
    final res = await _devicesCall('GET', '/api/account/devices', 'account.devices_err_load');
    final b = res.data ?? const {};
    final server = b['current']?.toString().trim() ?? '';
    return AccountDevices.fromJson(b, currentId: server.isNotEmpty ? server : await DeviceId.get());
  }

  /// يزيل جهازاً من الحساب فيتحرّر مكانه فوراً. يُرجع القائمة بعد الإزالة
  /// (null إن لم يُرسلها الخادم ← يُعاد الجلب). 404 = أُزيل سابقاً من جهازٍ
  /// آخر — والنتيجة التي أرادها المستخدم حاصلة، فليست خطأً.
  static Future<List<AccountDevice>?> removeDevice(String deviceId) async {
    final res = await _devicesCall('POST', '/api/account/devices/remove', 'account.devices_err_remove',
        data: {'deviceId': deviceId}, ok404: true);
    return AccountDevices.parseList(res.data?['devices']);
  }

  /// نداءٌ لـ«أجهزتي» برسالةٍ تخصّه: خطأ الخادم (٥xx يرميه Dio فيصل «شبكةً»
  /// من [_send]) يُقرأ «تعذّر تحميل الأجهزة الآن» لا «تأكّد من الإنترنت» —
  /// الإنترنت سليم، والمستخدم العالق عند الحدّ لا يحتاج تشخيصاً خاطئاً.
  static Future<Response<Map<String, dynamic>>> _devicesCall(
    String method,
    String path,
    String serverErrorKey, {
    Object? data,
    bool ok404 = false,
  }) async {
    final Response<Map<String, dynamic>> res;
    try {
      res = await _send(method, path, data: data);
    } on AccountApiException catch (e) {
      if (e.code == 'network' && e.status >= 500) {
        throw AccountApiException('server-error', serverErrorKey, e.status);
      }
      rethrow;
    }
    final s = res.statusCode ?? 0;
    if (s == 200 || (ok404 && s == 404)) return res;
    throw _fail(res);
  }
}

class AccountApiException implements Exception {
  const AccountApiException(this.code, this.message, this.status);

  /// رمز الخادم (`email-not-verified`، `subscription-ended`…) أو `network`.
  final String code;

  /// رسالة الخادم العربيّة، أو مفتاح ترجمة (يبدأ بـ`account.`).
  final String message;
  final int status;

  bool get isNetwork => code == 'network' || status == 503;

  @override
  String toString() => 'AccountApiException($code, $status)';
}

class AccountSubscription {
  const AccountSubscription({
    required this.status,
    required this.active,
    required this.daysLeft,
    this.endsAt,
    this.trialEndsAt,
    this.validUntil,
    this.maxDevices,
    this.devicesUsed,
    this.maxEmployees,
    this.employeeSeats = AccountEmployeeSeats.none,
  });

  /// none | trial | active | expired
  final String status;
  final bool active;
  final int daysLeft;
  final DateTime? endsAt;
  final DateTime? trialEndsAt;
  final DateTime? validUntil;

  /// حدّ الأجهزة (شركات الباقة + ١) والأجهزة النشطة الآن — null إن لم
  /// يُرسلهما الخادم (نسخةٌ أقدم).
  final int? maxDevices;
  final int? devicesUsed;

  /// حدّ الموظّفين شاملاً المقاعد الفعّالة — null بلا حدّ (أو خادمٌ أقدم).
  final int? maxEmployees;

  /// «مقاعد الموظّفين» (٢٣ نوفمبر): الفعّالة الآن ومِنَحها.
  final AccountEmployeeSeats employeeSeats;

  bool get isTrial => status == 'trial';

  /// البريد أخذ تجربته سابقاً (بحسابٍ آخر) — لا تجربة لهذا الحساب.
  bool get trialUsedElsewhere => status == 'expired' && trialEndsAt == null && validUntil == null;

  static DateTime? _d(Object? v) => v == null ? null : DateTime.tryParse(v.toString())?.toLocal();

  factory AccountSubscription.fromJson(Map<String, dynamic> j) => AccountSubscription(
        status: (j['status'] ?? 'none').toString(),
        active: j['active'] == true,
        daysLeft: (j['daysLeft'] as num?)?.toInt() ?? 0,
        endsAt: _d(j['endsAt']),
        trialEndsAt: _d(j['trialEndsAt']),
        validUntil: _d(j['validUntil']),
        maxDevices: _limit(j['maxDevices']),
        devicesUsed: _count(j['devicesUsed']),
        maxEmployees: _limit(j['maxEmployees']),
        employeeSeats: AccountEmployeeSeats.fromJson(j['employeeSeats']),
      );
}

/// «مقاعد الموظّفين» (٢٣ نوفمبر — `subscription.employeeSeats` من /account/me): الفعّالة الآن (داخلةٌ في [AccountSubscription.maxEmployees])
/// والمِنَح — الفعّالة وما انتهى خلال ٦٠ يوماً، الأحدث أوّلاً.
class AccountEmployeeSeats {
  const AccountEmployeeSeats({this.active = 0, this.grants = const []});

  static const none = AccountEmployeeSeats();

  final int active;
  final List<AccountSeatGrant> grants;

  /// أقرب انتهاءٍ بين المِنَح الفعّالة (غير الملغاة) — null بلا مقاعد.
  DateTime? get nearestEnd {
    DateTime? out;
    for (final g in grants) {
      final e = g.expiresAt;
      if (!g.active || g.revokedAt != null || e == null) continue;
      if (out == null || e.isBefore(out)) out = e;
    }
    return out;
  }

  factory AccountEmployeeSeats.fromJson(Object? raw) {
    if (raw is! Map) return none;
    final list = raw['list'];
    return AccountEmployeeSeats(
      active: _count(raw['active']) ?? 0,
      grants: list is List
          ? [for (final x in list) if (x is Map) AccountSeatGrant.fromJson(x.cast<String, dynamic>())]
          : const [],
    );
  }
}

/// منحة مقاعد من كود: عددها ومدّتها وموعدها.
class AccountSeatGrant {
  const AccountSeatGrant({required this.seats, required this.days, required this.active, this.expiresAt, this.revokedAt});

  final int seats;
  final int days;
  final bool active;
  final DateTime? expiresAt;
  final DateTime? revokedAt;

  factory AccountSeatGrant.fromJson(Map<String, dynamic> j) => AccountSeatGrant(
        seats: _count(j['seats']) ?? 0,
        days: _count(j['days']) ?? 0,
        active: j['active'] == true,
        expiresAt: AccountSubscription._d(j['expiresAt']),
        revokedAt: AccountSubscription._d(j['revokedAt']),
      );
}

/// نتيجة تفعيل كود: الاشتراك كما صار، ولكود المقاعد عددها وموعدها (وإلّا ٠ وnull).
class AccountRedeem {
  const AccountRedeem({required this.subscription, this.seats = 0, this.seatsUntil});

  final AccountSubscription subscription;
  final int seats;
  final DateTime? seatsUntil;

  bool get isSeats => seats > 0;
}

/// عددٌ صحيح غير سالب من ردّ الخادم (رقمٌ أو نصّ)، وإلّا null.
int? _count(Object? v) {
  final n = v is num ? v.toInt() : int.tryParse('${v ?? ''}'.trim());
  return n != null && n >= 0 ? n : null;
}

/// حدٌّ موجب، وإلّا null — ٠ ليس حدّاً بل غيابه.
int? _limit(Object? v) {
  final n = _count(v);
  return n != null && n > 0 ? n : null;
}

/// جهازٌ دخل بالحساب — صفٌّ من `GET /api/account/devices`.
class AccountDevice {
  const AccountDevice({required this.deviceId, this.label, this.createdAt, this.lastSeenAt});

  final String deviceId;

  /// اسمٌ من الخادم — لا يضعه اليوم (العمود موجود)؛ وغيابه ← «جهاز» + [shortId].
  final String? label;

  /// أوّل دخول (تسجيل الجهاز) وآخر نشاط (آخر دخول ساسٍ أو تجديد توكنٍ منه).
  final DateTime? createdAt;
  final DateTime? lastSeenAt;

  /// معرّفٌ قصير للعرض حين لا اسم: أوّل ستّة محارف بأحرفٍ كبيرة — يكفي
  /// لتمييز أجهزة حسابٍ واحد بعضها عن بعض.
  String get shortId {
    final s = deviceId.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    return (s.length > 6 ? s.substring(0, 6) : s).toUpperCase();
  }

  factory AccountDevice.fromJson(Map<String, dynamic> j) {
    final label = j['label']?.toString().trim() ?? '';
    return AccountDevice(
      deviceId: (j['deviceId'] ?? '').toString().trim(),
      label: label.isEmpty ? null : label,
      // توقيتات جدولنا (موسومة UTC) ← بتوقيت الجهاز.
      createdAt: parseServerUtc(j['createdAt']?.toString()),
      lastSeenAt: parseServerUtc(j['lastSeenAt']?.toString()),
    );
  }
}

/// ردّ «أجهزتي»: القائمة + الحدّ + معرّف هذا الجهاز.
class AccountDevices {
  const AccountDevices({required this.devices, this.maxDevices, this.currentId});

  /// الأحدث نشاطاً أوّلاً (ترتيب الخادم).
  final List<AccountDevice> devices;

  /// حدّ الباقة. null = لم يُرسله الخادم.
  final int? maxDevices;

  /// معرّف هذا الجهاز (`x-device-id`).
  final String? currentId;

  bool isCurrent(AccountDevice d) => currentId != null && d.deviceId == currentId;

  /// هذا الجهاز مسجَّلٌ في الحساب. غيابه عند امتلاء الحدّ = سبب الرفض.
  bool get hasCurrent => devices.any(isCurrent);

  /// الحدّ ممتلئ: جهازٌ جديد لا يدخل حتى يُزال أحدها.
  bool get full => maxDevices != null && devices.length >= maxDevices!;

  AccountDevices withDevices(List<AccountDevice> list) =>
      AccountDevices(devices: list, maxDevices: maxDevices, currentId: currentId);

  /// null حين ليست قائمةً أصلاً (لا «قائمة فارغة» صامتة).
  static List<AccountDevice>? parseList(Object? raw) => raw is List
      ? raw
          .whereType<Map>()
          .map((m) => AccountDevice.fromJson(m.cast<String, dynamic>()))
          .where((d) => d.deviceId.isNotEmpty)
          .toList()
      : null;

  factory AccountDevices.fromJson(Map<String, dynamic> j, {String? currentId}) => AccountDevices(
        devices: parseList(j['devices']) ?? const [],
        maxDevices: _limit(j['maxDevices']),
        currentId: currentId,
      );
}

/// «تواصل معنا» — يضبطها المالك من لوحته (لا تُكتب في التطبيق).
class SupportInfo {
  const SupportInfo({this.telegram, this.whatsapp});

  /// اسم مستخدم تيليجرام بلا @.
  final String? telegram;

  /// رقمٌ دوليّ بلا + (مثلاً 9647XXXXXXXXX).
  final String? whatsapp;

  bool get isEmpty => (telegram ?? '').isEmpty && (whatsapp ?? '').isEmpty;

  static String? _s(Object? v) {
    final t = v?.toString().trim() ?? '';
    return t.isEmpty ? null : t;
  }

  factory SupportInfo.fromJson(Map<String, dynamic>? j) =>
      SupportInfo(telegram: _s(j?['telegram']), whatsapp: _s(j?['whatsapp']));
}

class AccountMe {
  const AccountMe({
    required this.registered,
    required this.email,
    required this.accountStatus,
    required this.subscription,
    this.support = const SupportInfo(),
  });

  final bool registered;
  final String? email;
  final String? accountStatus;
  final AccountSubscription subscription;
  final SupportInfo support;

  bool get disabled => accountStatus == 'disabled';

  factory AccountMe.fromJson(Map<String, dynamic> j) => AccountMe(
        registered: j['registered'] == true,
        email: j['email']?.toString(),
        accountStatus: j['accountStatus']?.toString(),
        subscription: AccountSubscription.fromJson(
            (j['subscription'] as Map?)?.cast<String, dynamic>() ?? const {}),
        support: SupportInfo.fromJson((j['support'] as Map?)?.cast<String, dynamic>()),
      );
}

class LinkedCompany {
  const LinkedCompany({
    required this.sasCode,
    required this.sasUrl,
    required this.username,
    required this.label,
    required this.role,
    this.lastLoginAt,
    this.locked = false,
    this.adminId,
  });

  final String sasCode;

  /// رابط الساس كما يعرفه الخادم — يُرسَل مع الدخول فيصل الساس الصحيح.
  final String? sasUrl;
  final String username;
  final String label;

  /// admin | employee
  final String role;
  final DateTime? lastLoginAt;

  /// «انتهت التجربة» (الخادم، ٢٨ أكتوبر): اشتراكٌ غير نشط ⇒ الشركة متوقّفة (غير سوبرنت، أو سوبرنت أُلغي إعفاؤه). للعرض:
  /// «شركاتي» تقول السبب وتُظهر الحذف — والقرار لدخول الساس نفسه. خادمٌ أقدم لا يرسله ⇒ false كما كان.
  /// صفّ الموظّف لا يُقفل أبداً: يعمل تحت اشتراك مديره لا اشتراك هذا الحساب (الخادم 79ac70a، وهنا احتياطاً).
  final bool locked;

  /// معرّف الشركة بخادمنا كما في دفعها (`company_admin_id`) — «إشعارات كلّ شركاتي» (٤ نوفمبر): نقرة إشعارها تفتحها.
  /// null = خادمٌ أقدم، أو ربطٌ قديمٌ لم يُثبَت معرّفه (لا دفع له من الحساب أصلاً).
  final String? adminId;

  bool get isEmployee => role == 'employee';

  factory LinkedCompany.fromJson(Map<String, dynamic> j) => LinkedCompany(
        sasCode: (j['sasCode'] ?? '').toString(),
        sasUrl: j['sasUrl']?.toString(),
        username: (j['username'] ?? '').toString(),
        label: (j['label'] ?? j['sasCode'] ?? '').toString(),
        role: (j['role'] ?? 'admin').toString(),
        lastLoginAt: j['lastLoginAt'] == null
            ? null
            : DateTime.tryParse(j['lastLoginAt'].toString())?.toLocal(),
        locked: j['locked'] == true && (j['role'] ?? 'admin').toString() != 'employee',
        adminId: (j['adminId'] ?? '').toString().trim().isEmpty ? null : j['adminId'].toString().trim(),
      );
}

class DirectoryCompany {
  const DirectoryCompany({required this.code, required this.name, required this.url});
  final String code;
  final String name;
  final String url;

  String get host => Uri.tryParse(url)?.host ?? url;

  factory DirectoryCompany.fromJson(Map<String, dynamic> j) => DirectoryCompany(
        code: (j['code'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        url: (j['url'] ?? '').toString(),
      );
}

/// ٢٠ ديسمبر — «المخزن المشترك»: صفحةٌ من الحساب تدعم المبيعات، ومخزنها الآن ([poolHolder]).
class SalesPoolPage {
  const SalesPoolPage({required this.adminId, required this.name, this.company, this.poolHolder, this.salesEnabled = false});
  final String adminId;
  final String name;
  final String? company;
  final String? poolHolder;
  final bool salesEnabled;

  static SalesPoolPage? fromJson(Map<String, dynamic> j) {
    final id = '${j['admin_id'] ?? ''}'.trim();
    if (id.isEmpty) return null;
    String? s(Object? v) {
      final t = '${v ?? ''}'.trim();
      return t.isEmpty ? null : t;
    }

    return SalesPoolPage(
      adminId: id,
      name: s(j['name']) ?? id,
      company: s(j['company']),
      poolHolder: s(j['pool_holder']),
      salesEnabled: j['sales_enabled'] == true,
    );
  }
}

/// `GET /api/account/sales-pool`: مفعّلٌ للحساب؟ وصفحاته ومخزنه القائم (صاحبه وأعضاؤه).
class SalesPoolAccount {
  const SalesPoolAccount({required this.enabled, this.maxPages = 10, this.holder, this.members = const [], this.pages = const []});
  final bool enabled;
  final int maxPages;
  final String? holder;
  final List<String> members;
  final List<SalesPoolPage> pages;

  String nameOf(String id) => pages.firstWhere((p) => p.adminId == id, orElse: () => SalesPoolPage(adminId: id, name: id)).name;

  static SalesPoolAccount fromJson(Map<String, dynamic> j) {
    final pool = j['pool'];
    final holder = pool is Map ? '${pool['holder'] ?? ''}'.trim() : '';
    final mem = pool is Map && pool['members'] is List
        ? (pool['members'] as List).map((e) => '${e ?? ''}'.trim()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    final pages = j['pages'] is List
        ? (j['pages'] as List).whereType<Map>().map((m) => SalesPoolPage.fromJson(Map<String, dynamic>.from(m))).whereType<SalesPoolPage>().toList()
        : const <SalesPoolPage>[];
    final max = j['max_pages'];
    return SalesPoolAccount(
      enabled: j['enabled'] == true,
      maxPages: max is int && max >= 2 ? max : 10,
      holder: holder.isEmpty ? null : holder,
      members: mem,
      pages: pages,
    );
  }
}

/// ٨ نوفمبر — «موظّفٌ بأكثر من صفحة»: صفحات الحساب وموظّفوها (`GET /api/account/employees`).
class AccountEmployees {
  const AccountEmployees({required this.pages, required this.employees});
  final List<AccountPage> pages;
  final List<AccountEmployee> employees;

  factory AccountEmployees.fromJson(Map<String, dynamic> j) => AccountEmployees(
        pages: [
          for (final m in (j['pages'] is List ? j['pages'] as List : const []).whereType<Map>())
            AccountPage(
              id: (m['id'] ?? '').toString(),
              name: ((m['name'] ?? '').toString().trim().isEmpty ? (m['id'] ?? '').toString() : m['name'].toString().trim()),
              code: m['code']?.toString(),
            ),
        ].where((p) => p.id.isNotEmpty).toList(),
        employees: [
          for (final m in (j['employees'] is List ? j['employees'] as List : const []).whereType<Map>())
            if (int.tryParse(m['id']?.toString() ?? '') != null)
              AccountEmployee(
                id: int.parse(m['id'].toString()),
                username: (m['username'] ?? '').toString(),
                loginUsername: (m['login_username'] ?? m['username'] ?? '').toString(),
                fullName: (m['full_name'] as String?)?.trim().isEmpty == true ? null : m['full_name']?.toString(),
                pageId: (m['page_id'] ?? '').toString(),
                isActive: m['is_active'] == true,
                primary: m['primary'] != false,
                pages: [for (final p in (m['pages'] is List ? m['pages'] as List : const [])) p.toString()],
              ),
        ],
      );

  /// موظّفون يُضافون لـ[pageId]: من صفحةٍ أخرى، فعّالون، صفّهم الأصليّ (لا نسخة)، وليس للشخص صفٌّ فيها أصلاً.
  List<AccountEmployee> addableTo(String pageId) => [
        for (final e in employees)
          if (e.pageId != pageId && e.isActive && e.primary && !e.pages.contains(pageId)) e,
      ];

  String pageName(String id) => pages.firstWhere((p) => p.id == id, orElse: () => AccountPage(id: id, name: id)).name;
}

class AccountPage {
  const AccountPage({required this.id, required this.name, this.code});
  final String id;
  final String name;
  final String? code;
}

class AccountEmployee {
  const AccountEmployee({
    required this.id,
    required this.username,
    required this.loginUsername,
    this.fullName,
    required this.pageId,
    required this.isActive,
    required this.primary,
    required this.pages,
  });
  final int id;
  final String username;
  final String loginUsername;
  final String? fullName;
  final String pageId;
  final bool isActive;
  final bool primary;
  final List<String> pages;
}
