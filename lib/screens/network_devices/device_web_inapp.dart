import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';

import 'device_web_drag.dart';
import 'device_web_screen.dart';

/// متصفّح صفحة الجهاز على أندرويد والآيفون والماك (١١ ديسمبر ٢٠٢٦ — المالك: «من يفتح نافذه القوائم مجاي نكدر ننتقل بيها … مثلا
/// نريد نختار سكتر بالوايرلس ونضغط سكليت وهاي الامور مياخذ اي حدث … حاول تبحث عن متصفح يدعم الاجهزه الحديثه وتسوي بطريقة احترافيه
/// وخفيفه»).
///
/// متصفّح النظام نفسه (WebView بأندرويد، WKWebView بالآيفون والماك — لا محرّك يُحمَّل مع التطبيق) عبر flutter_inappwebview (تنفيذات
/// المنصّات الثلاث وحدها: ويندوز يبقى على [WindowsDeviceWebEngine] بلا إضافةٍ ثانية تنزّل WebView2 SDK آخر)، وفيه ما
/// كان ينقص webview_flutter: **النوافذ**. ما تفتحه الصفحة (`window.open` — «Select…» لمسح المحطّات في airOS، قوائم الاختيار، رابطٌ
/// بهدفٍ جديد) يُعرض بنافذةٍ فوقها ([DeviceWebCallbacks.onWindow]) يربطها النظام بفاتحها (`window.opener`) فيصل اختيارها للصفحة،
/// و`window.close()` يغلقها ([DeviceWebCallbacks.onClose]). والباقي كما كان: الشهادة والدخول ورسائل الصفحة بأوراق التطبيق، والدرع
/// بتوجيه المتصفّح نفسه (بيانات المواقع الافتراضيّة بالآيفون والماك، والتوجيه العامّ بأندرويد) — فالنوافذ تمرّ به كصفحتها.
class InAppDeviceWebEngine implements DeviceWebEngine {
  InAppDeviceWebEngine(this.cb, {this.windowId});

  final DeviceWebCallbacks cb;

  /// اللمس كلّه للصفحة من أوّل حركة (١٣ ديسمبر — المالك: «فتح صفحه متصفح داخل التطبيق … سكرول مايعمل حتى سحب وافلات»): المنظر
  /// الأصليّ لا يصله اللمس إلّا إذا تركته إيماءات فلاتر التي فوقه — لمسةٌ في الفراغ تُلغي التركيز (main.dart، فوق كلّ الصفحات)
  /// تحبس أوّل ١٨ نقطة من كلّ سحب، والسحب للرجوع من حافّة البداية (يمين العربيّ، ٢٠ نقطة) يحبس السحب الرأسيّ كلّه حتى رفع الإصبع
  /// (قيس على أندرويد: الصفحة ساكنةٌ والإصبع نازل ثمّ تقفز بعد الرفع؛ والآيفون يحجز لمس WKWebView حتى تُحسم الساحة كذلك). الرجوع
  /// بالسحب يبقى من الشريط العلويّ، و«✕» ورجوع النظام كما هما. الماك (WKWebView) وويندوز ([WindowsDeviceWebEngine]) لا يمرّان بها.
  static const Set<Factory<OneSequenceGestureRecognizer>> pageGestures = {
    Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
  };

  /// السحب بالفأرة يمرّر الصفحة كالموبايل ([deviceWebDragScript]) — في الصفحة وكلّ إطاراتها ونوافذها، قبل سكربتاتها. للفأرة وحدها:
  /// اللمس لا يمرّ به.
  static final UserScript dragScript = UserScript(
    groupName: 'mysvcs-drag-scroll',
    source: deviceWebDragScript,
    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
    forMainFrameOnly: false,
  );

  /// نافذةٌ فتحتها صفحة ([CreateWindowAction.windowId]) — يربطها النظام بفاتحها ويحمّل طلبها بنفسه (لا [open]).
  final int? windowId;

  PlatformInAppWebViewController? _c;
  final _ready = Completer<PlatformInAppWebViewController>();
  String _url = '';

  /// يُبنى مرّةً: إعادة بناء الصفحة لا تنشئ متصفّحاً جديداً.
  late final Widget _view = _build();

  /// الإعدادات — [javaScriptCanOpenWindowsAutomatically] و[supportMultipleWindows] هما «النوافذ» (بدونهما لا يفتح «Select…»
  /// شيئاً: العطل نفسه).
  @visibleForTesting
  static InAppWebViewSettings settings() => InAppWebViewSettings(
        javaScriptEnabled: true,
        javaScriptCanOpenWindowsAutomatically: true,
        supportMultipleWindows: true,
        // أندرويد: Hybrid Composition (لوحة المفاتيح في خانات الدخول كما في صفحة الدفع)
        useHybridComposition: true,
        domStorageEnabled: true,
        supportZoom: true,
        builtInZoomControls: true,
        displayZoomControls: false,
        useWideViewPort: true,
        loadWithOverviewMode: true,
        isInspectable: kDebugMode,
      );

  /// خطأ تحميل ⇒ ما يُقال للمدير، أو null: موردٌ داخل الصفحة، أو إلغاءٌ عاديّ، أو ما لا يخصّ الاتّصال (الدخول له ورقته). أخطاء
  /// WebKit في الآيفون والماك بلا نوع (‎102 «أوقفته السياسة» — تنزيل ملفٍّ مثلاً) — تُعرف بوصفها.
  @visibleForTesting
  static DeviceWebFailure? failureOf(WebResourceErrorType type, {String description = '', bool? mainFrame}) {
    if (mainFrame == false) return null;
    if (description.contains('WebKitErrorDomain')) return null;
    if (_ignored.contains(type)) return null;
    if (_secure.contains(type)) return DeviceWebFailure.secure;
    return DeviceWebFailure.unreachable;
  }

  static final _ignored = {
    WebResourceErrorType.CANCELLED,
    WebResourceErrorType.UNSUPPORTED_SCHEME,
    WebResourceErrorType.USER_AUTHENTICATION_FAILED,
    WebResourceErrorType.USER_AUTHENTICATION_REQUIRED,
    WebResourceErrorType.USER_CANCELLED_AUTHENTICATION,
    WebResourceErrorType.UNSUPPORTED_AUTH_SCHEME,
    WebResourceErrorType.PROXY_AUTHENTICATION,
    WebResourceErrorType.FILE_NOT_FOUND,
    WebResourceErrorType.GENERIC_FILE_ERROR,
    WebResourceErrorType.UNSAFE_RESOURCE,
  };

  static final _secure = {
    WebResourceErrorType.FAILED_SSL_HANDSHAKE,
    WebResourceErrorType.SECURE_CONNECTION_FAILED,
    WebResourceErrorType.SERVER_CERTIFICATE_HAS_BAD_DATE,
    WebResourceErrorType.SERVER_CERTIFICATE_UNTRUSTED,
    WebResourceErrorType.SERVER_CERTIFICATE_HAS_UNKNOWN_ROOT,
    WebResourceErrorType.SERVER_CERTIFICATE_NOT_YET_VALID,
    WebResourceErrorType.CLIENT_CERTIFICATE_REJECTED,
    WebResourceErrorType.CLIENT_CERTIFICATE_REQUIRED,
  };

  /// شهادةٌ موثّقة فلا سؤال؟ الآيفون والماك يسألان عن **كلّ** اتّصالٍ آمن، والموثّقة نتيجتها «غير محدّد» (UNSPECIFIED) — تُترك
  /// للنظام. أندرويد لا يسأل إلّا عن خطأ.
  @visibleForTesting
  static bool trusted(SslErrorType? code, {required bool apple}) =>
      apple && (code == null || code == SslErrorType.UNSPECIFIED);

  static bool get _apple =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS);

  Widget _build() => _SystemWebView(PlatformInAppWebViewWidgetCreationParams(
        controllerFromPlatform: (c) => c,
        windowId: windowId,
        gestureRecognizers: pageGestures,
        initialUserScripts: UnmodifiableListView([dragScript]),
        initialSettings: settings(),
        onWebViewCreated: (c) {
          final controller = c as PlatformInAppWebViewController;
          _c = controller;
          if (!_ready.isCompleted) _ready.complete(controller);
        },
        onLoadStart: (_, u) {
          if (u != null) _url = u.toString();
          cb.onStarted(_url);
        },
        onUpdateVisitedHistory: (_, u, __) {
          if (u == null) return;
          _url = u.toString();
          cb.onUrl(_url);
        },
        onProgressChanged: (_, p) => cb.onProgress(p),
        onLoadStop: (_, u) {
          if (u != null) _url = u.toString();
          cb.onFinished(_url);
        },
        onTitleChanged: (_, t) => cb.onTitle?.call((t ?? '').trim()),
        onReceivedError: (_, request, error) {
          final f = failureOf(error.type, description: error.description, mainFrame: request.isForMainFrame);
          if (f != null) cb.onFailed(f);
        },
        onRenderProcessGone: (_, __) => cb.onFailed(DeviceWebFailure.stopped),
        onWebContentProcessDidTerminate: (_) => cb.onFailed(DeviceWebFailure.stopped),
        onReceivedServerTrustAuthRequest: (_, challenge) => _trust(challenge),
        onReceivedHttpAuthRequest: (_, challenge) => _login(challenge),
        onJsAlert: (_, r) async {
          await cb.onAlert(r.message ?? '');
          return JsAlertResponse(handledByClient: true, action: JsAlertResponseAction.CONFIRM);
        },
        onJsConfirm: (_, r) async {
          final ok = await cb.onConfirm(r.message ?? '');
          return JsConfirmResponse(
            handledByClient: true,
            action: ok ? JsConfirmResponseAction.CONFIRM : JsConfirmResponseAction.CANCEL,
          );
        },
        onJsPrompt: (_, r) async {
          final v = await cb.onPrompt(r.message ?? '', r.defaultValue);
          return JsPromptResponse(
            handledByClient: true,
            value: v,
            action: v == null ? JsPromptResponseAction.CANCEL : JsPromptResponseAction.CONFIRM,
          );
        },
        onCreateWindow: (_, action) async => _window(action),
        onCloseWindow: (_) => cb.onClose?.call(),
      ));

  Future<ServerTrustAuthResponse?> _trust(URLAuthenticationChallenge challenge) async {
    if (trusted(challenge.protectionSpace.sslError?.code, apple: _apple)) return null;
    var go = false;
    try {
      go = await cb.onCertificate();
    } catch (_) {
      go = false;
    }
    if (go) return ServerTrustAuthResponse(action: ServerTrustAuthResponseAction.PROCEED);
    cb.onFailed(DeviceWebFailure.secure);
    return ServerTrustAuthResponse(action: ServerTrustAuthResponseAction.CANCEL);
  }

  Future<HttpAuthResponse?> _login(URLAuthenticationChallenge challenge) async {
    DeviceWebLogin? login;
    try {
      login = await cb.onLogin(challenge.protectionSpace.host, challenge.protectionSpace.realm);
    } catch (_) {
      login = null;
    }
    if (login == null) return HttpAuthResponse(action: HttpAuthResponseAction.CANCEL);
    return HttpAuthResponse(username: login.user, password: login.password, action: HttpAuthResponseAction.PROCEED);
  }

  /// نافذةٌ من الصفحة ⇒ متصفّحٌ مربوطٌ بها ([windowId]) تعرضه الصفحة فوقها. لا مكان لها ⇒ false: النظام يفتح طلبها في الصفحة نفسها.
  bool _window(CreateWindowAction action) {
    final show = cb.onWindow;
    if (show == null) return false;
    try {
      return show((child) => InAppDeviceWebEngine(child, windowId: action.windowId), action.request.url?.toString() ?? '');
    } catch (_) {
      return false;
    }
  }

  @override
  Widget view(BuildContext context) => _view;

  @override
  Future<void> open(Uri url) async {
    final c = await _ready.future;
    _url = url.toString();
    await c.loadUrl(urlRequest: URLRequest(url: WebUri.uri(url)));
  }

  @override
  Future<void> reload() async {
    final c = await _ready.future;
    await c.reload();
  }

  @override
  Future<bool> canGoBack() async => await _c?.canGoBack() ?? false;

  @override
  Future<void> goBack() async {
    await _c?.goBack();
  }

  @override
  Future<Object?> runScript(String js) async {
    final c = _c;
    if (c == null) return null;
    return c.evaluateJavascript(source: js);
  }
}

/// المتصفّح نفسه بلا الحزمة الجامعة: منظر المنصّة يُنشأ مرّةً ويُتلف مع خروجه (كما تفعل `InAppWebView`).
class _SystemWebView extends StatefulWidget {
  const _SystemWebView(this.params);

  final PlatformInAppWebViewWidgetCreationParams params;

  @override
  State<_SystemWebView> createState() => _SystemWebViewState();
}

class _SystemWebViewState extends State<_SystemWebView> {
  late final PlatformInAppWebViewWidget _platform = PlatformInAppWebViewWidget(widget.params);

  @override
  Widget build(BuildContext context) => _platform.build(context);

  @override
  void dispose() {
    _platform.dispose();
    super.dispose();
  }
}
