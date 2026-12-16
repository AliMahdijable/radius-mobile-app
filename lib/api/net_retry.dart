import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../core/net/network_watch.dart';
import '../core/platform/app_platform.dart';

/// «التطبيق من يفقد النت ما يعيد محاولة الاتصال» (المالك ١٦ ديسمبر، فيديو «تعذّر التشغيل»):
///
/// الوكيل ضغط «تشغيل» لحظةَ رمشة نتّ الهاتف. الطلب لم يصل الخادم (لا أثر له بسجلّ الصفحة تلك الدقيقة)،
/// والتطبيق انتظر محاولة الاتّصال الأولى ٢٠ ثانية كاملة على الطريق الميّت ثمّ قال «تعذّر التشغيل» — والنتّ
/// عاد بعد أربع ثوانٍ. إعادة المحاولة كانت للقراءة (GET) وحدها ومرّةً واحدة، والكتابات لا تُعاد أبداً.
///
/// الآن: طلبٌ **لم يغادر الهاتف** ([neverSent]) يُعاد وحده — أيّاً كان نوعه، الكتابة والمال معاً، لأنّ الخادم
/// لم يرَ منه بايتاً — بمهلة اتّصالٍ قصيرة لكلّ محاولة (لا ٢٠ ثانيةً على طريقٍ ميّت)، وتوقظه عودة الشبكة
/// ([NetworkWatch]) فوراً، حتى سقفٍ كلّيّ. وما **ربّما وصل** (أُرسل ولم يأتِ ردّه) لا يُعاد هنا أبداً: المجهول
/// يبقى مجهولاً للمستدعي («تأكّد قبل الإعادة») — لا تكرار تفعيلٍ أو تسديد.
class NetRetry {
  NetRetry._();

  /// مهلة الاتّصال للمحاولة الأولى (كانت ٢٠ث) — طريقٌ ميّت يُترك سريعاً ويُفتح غيره.
  static const Duration firstConnectTimeout = Duration(seconds: 8);

  /// الطلب لم يغادر الهاتف — مؤكَّد من محوّل dio 5.11 (`io_adapter.dart`):
  /// - `connectionTimeout`: `openUrl` (البحث عن العنوان + فتح المقبس) لم يكتمل ⇒ لا ترويسة أُرسلت.
  /// - `connectionError` **بـ`SocketException`**: رُمي حول `openUrl` نفسه (لا شبكة، لا عنوان، رُفض الاتّصال).
  /// أمّا `connectionError` بـ`HttpException` («Connection closed before full header was received») فيُرمى **بعد**
  /// الإرسال (مقبسٌ قديم أغلقه الطرف) ⇒ ربّما وصل ⇒ ليس من هذا. وكذا مهلة الإرسال/الردّ و`unknown`.
  static bool neverSent(DioException e) =>
      e.response == null &&
      (e.type == DioExceptionType.connectionTimeout ||
          (e.type == DioExceptionType.connectionError && e.error is SocketException));

  static NetRetryPolicy? _override;

  /// للاختبار وحده: سياسةٌ بعينها (null = الافتراضيّة).
  @visibleForTesting
  static set debugPolicy(NetRetryPolicy? p) => _override = p;

  /// تحت `flutter test` الافتراضيّ «مطفأ» — الاختبارات القديمة تبقى كما كانت حرفاً (لا انتظار ولا محاولة ثانية)،
  /// والجديدة تشعلها صراحةً بـ[debugPolicy]. كـ`device_warm_service`.
  static NetRetryPolicy get policy => _override ?? policyFor(underTest: AppPlatform.isUnderTest);

  @visibleForTesting
  static NetRetryPolicy policyFor({required bool underTest}) =>
      underTest ? NetRetryPolicy.off : NetRetryPolicy.production;

  /// نصّ «لم يُرسل شيء» للمستدعي الذي يعرض رسالته هو (لا ترجمة بطبقة الـapi — تبقى عربيّة).
  static const String notSentText = 'لا يوجد اتصال بالإنترنت — لم يُنفَّذ شيء، أعد المحاولة';

  // ── انقطاعٌ طويل ──
  // حلقةٌ استنفدت سقفها ولم تغادر أيّ محاولةٍ منها الهاتف ⇒ «انقطاع». ما يبدأ بعدها خلال [outageHold] يحاول قليلاً وسريعاً
  // ([NetRetryPolicy.outageRetries] / [NetRetryPolicy.outageBudget]) — دفعة تشغيلٍ جماعيّ من ثلاثين صفّاً لا تنتظر ٤٥ ثانيةً لكلّ
  // صفّ. يزول بأوّل ردٍّ من الخادم (أيّ ردّ = الطريق يعمل) أو بتبدّل الشبكة ([ApiClient.onNetworkChanged]).
  static DateTime? _outageAt;
  static const Duration outageHold = Duration(seconds: 60);

  static bool get inOutage {
    final at = _outageAt;
    return at != null && DateTime.now().difference(at) < outageHold;
  }

  static void noteOutage() => _outageAt = DateTime.now();
  static void clearOutage() => _outageAt = null;
}

/// متى وكم تُعاد محاولةٌ لم تغادر الهاتف. دالّةٌ نقيّة ([next]) تُختبر بلا شبكة ولا ساعة.
@immutable
class NetRetryPolicy {
  const NetRetryPolicy({
    required this.enabled,
    this.writeBudget = const Duration(seconds: 45),
    this.readBudget = const Duration(seconds: 20),
    this.connectTimeouts = const [
      Duration(seconds: 8),
      Duration(seconds: 8),
      Duration(seconds: 10),
      Duration(seconds: 12),
      Duration(seconds: 15),
    ],
    this.backoff = const [
      Duration(milliseconds: 500),
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 3),
      Duration(seconds: 4),
      Duration(seconds: 5),
    ],
    this.quickRetry = const Duration(milliseconds: 300),
    this.minConnect = const Duration(seconds: 4),
    this.maxRetries = 12,
    this.fastFailure = const Duration(milliseconds: 1500),
    this.outageRetries = 2,
    this.outageBudget = const Duration(seconds: 10),
  });

  final bool enabled;

  /// السقف الكلّيّ من بدء الطلب الأوّل: الكتابة (تشغيل، تسديد، تفعيل…) أطول — الوكيل ينتظرها أمامه؛
  /// والقراءة أقصر — الاستطلاع الدوريّ يعيدها بنفسه بعد قليل.
  final Duration writeBudget;
  final Duration readBudget;

  /// مهلة الاتّصال لكلّ إعادة (تكبر قليلاً للشبكة البطيئة حقّاً؛ الأخيرة تتكرّر).
  final List<Duration> connectTimeouts;

  /// الانتظار قبل الإعادة حين فشلت المحاولة **سريعاً** (لا شبكة أصلاً) — تقطعه عودة الشبكة.
  final List<Duration> backoff;

  /// الانتظار حين استنفدت المحاولة مهلتها (الوقت مضى فعلاً) — شبه فوريّ.
  final Duration quickRetry;

  /// أقلّ مهلة اتّصالٍ تستحقّ محاولة (ما بقي من السقف أقلّ ⇒ توقّف).
  final Duration minConnect;
  final int maxRetries;

  /// فشلٌ أسرع من هذا = «سريع» (لا شبكة/لا عنوان) لا «مهلة».
  final Duration fastFailure;

  /// أثناء «انقطاعٍ طويل» ([NetRetry.inOutage]): إعاداتٌ أقلّ بسقفٍ أقصر.
  final int outageRetries;
  final Duration outageBudget;

  static const NetRetryPolicy production = NetRetryPolicy(enabled: true);
  static const NetRetryPolicy off = NetRetryPolicy(enabled: false);

  Duration budgetFor(String method) => method.toUpperCase() == 'GET' ? readBudget : writeBudget;

  /// الإعادة رقم [tries] (٠ = الأولى) بعد [elapsed] منذ بدء الطلب — كم ننتظر وبأيّ مهلة اتّصال؛ null = توقّف.
  ({Duration wait, Duration connect})? next(int tries, Duration elapsed,
      {required bool lastFast, required Duration budget, int? retries}) {
    if (!enabled || tries >= (retries ?? maxRetries)) return null;
    final wait = lastFast ? backoff[math.min(tries, backoff.length - 1)] : quickRetry;
    final left = budget - elapsed - wait;
    final want = connectTimeouts[math.min(tries, connectTimeouts.length - 1)];
    final connect = left < want ? left : want;
    if (connect < minConnect) return null;
    return (wait: wait, connect: connect);
  }
}

/// معترض الإعادة — يُضاف قبل معترض الجلسة ([ApiClient]) وفي عميل الحساب.
///
/// - يعيد **ما لم يغادر الهاتف** وحده ([NetRetry.neverSent])؛ وأوّل محاولةٍ ربّما وصلت (أو ردّ عليها الخادم) تُنهي
///   الحلقة ويصل المستدعي **حكمها هي** لا حكم الأولى: «لم يُرسل» لا يُقال إلّا إن لم تُرسل أيّ محاولة.
/// - طلبٌ ملغى، أو جسمه تدفّق/نموذج ملفّات (لا يُعاد إرساله) ⇒ لا إعادة.
/// - قبل كلّ إعادة [onReset] (مقابس جديدة: المقبس الخامل بعد تبدّل الشبكة ميّت، والكتابة فيه تصير «ربّما وصلت»).
class NetRetryInterceptor extends Interceptor {
  NetRetryInterceptor(this._dio, {this.onReset});

  final Dio _dio;
  final void Function()? onReset;

  static const _t0Key = '_netT0';
  static const _loopKey = '_netLoop';

  /// عدد الإعادات التي جرت لهذا الطلب (للاختبار والتشخيص).
  static const triesKey = '_netTries';

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.extra[_t0Key] ??= DateTime.now();
    handler.next(options);
  }

  /// أيّ ردٍّ من الخادم (ولو رفضاً) = الطريق يعمل ⇒ لا انقطاع.
  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    NetRetry.clearOutage();
    handler.next(response);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final o = err.requestOptions;
    final policy = NetRetry.policy;
    if (!policy.enabled || !NetRetry.neverSent(err) || o.extra[_loopKey] == true || !_replayable(o)) {
      return handler.next(err);
    }
    o.extra[_loopKey] = true;
    final t0 = o.extra[_t0Key] is DateTime ? o.extra[_t0Key] as DateTime : DateTime.now();
    final outage = NetRetry.inOutage;
    final budget = outage ? policy.outageBudget : policy.budgetFor(o.method);
    final retries = outage ? policy.outageRetries : policy.maxRetries;
    final firstTook = DateTime.now().difference(t0);
    var lastFast = firstTook < policy.fastFailure;
    var tries = 0;
    DioException last = err;
    try {
      while (true) {
        final step =
            policy.next(tries, DateTime.now().difference(t0), lastFast: lastFast, budget: budget, retries: retries);
        if (step == null) break;
        await NetworkWatch.waitForChange(step.wait);
        if (o.cancelToken?.isCancelled == true) break;
        onReset?.call();
        o.connectTimeout = step.connect;
        tries++;
        o.extra[triesKey] = tries;
        final started = DateTime.now();
        try {
          final res = await _dio.fetch<dynamic>(o);
          return handler.resolve(res);
        } on DioException catch (e) {
          // ردّ الخادم، أو محاولةٌ ربّما وصلت ⇒ حكمها هي للمستدعي (السلسلة الداخليّة عالجته بمعترضاتها كلّها).
          if (!NetRetry.neverSent(e)) return handler.reject(e);
          last = e;
          lastFast = DateTime.now().difference(started) < policy.fastFailure;
        }
      }
    } finally {
      o.extra.remove(_loopKey);
    }
    // لم تُرسل أيّ محاولة ⇒ «لم يُرسل» صادق، والطريق مقطوعٌ منذ بدء الطلب ⇒ «انقطاع» لما بعده. بلا إعادة ⇒ الخطأ الأصليّ يكمل طريقه.
    if (tries > 0 && o.cancelToken?.isCancelled != true) NetRetry.noteOutage();
    return tries == 0 ? handler.next(err) : handler.reject(last);
  }

  static bool _replayable(RequestOptions o) => o.data is! Stream && o.data is! FormData;
}
