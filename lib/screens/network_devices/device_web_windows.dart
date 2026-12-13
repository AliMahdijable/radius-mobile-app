import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_windows/webview_windows.dart';

import '../../core/net/device_web_relay.dart';
import 'device_web_drag.dart';
import 'device_web_screen.dart';

/// صفحة الجهاز داخل البرنامج على ويندوز (٨ ديسمبر ٢٠٢٦ — المالك: «الويندوز نخليه يفتح من داخل الصفحة مال البرنامج، وكذلك عن طريق
/// ال VPN إذا هو مثلا مكان بعيد»): متصفّح Edge المدمج بويندوز 10/11 (WebView2) بدل المتصفّح الخارجيّ.
///
/// بيئة WebView2 تُهيّأ **مرّةً للعمليّة** ([ensure]) — موجَّهةً إلى وسيطٍ دائم في البرنامج ([relay]، SOCKS5 على 127.0.0.1) يقرّر
/// لكلّ صفحة: عبر الدرع (عنوان الجهاز وحده عبر الممرّ، [DeviceWebRelay.pipeHost]) أو مباشرةً. وشهادات الأجهزة ذاتيّة التوقيع
/// تُقبل (البيئة للبرنامج وحده، ولا يفتح بها إلّا صفحات الأجهزة). رسائل الصفحة ودخول HTTP بنوافذ Edge نفسها.
class WindowsWeb {
  WindowsWeb._();

  static Future<DeviceWebRelay?>? _env;
  static bool? _available;

  /// WebView2 موجود (ويندوز 10/11 غالباً) — وإلّا المتصفّح الخارجيّ كما كان.
  static Future<bool> available() async {
    final known = _available;
    if (known != null) return known;
    try {
      return _available = (await WebviewController.getWebViewVersion()) != null;
    } catch (_) {
      return _available = false;
    }
  }

  /// البيئة والوسيط — مرّةً. null ⇒ تعذّر الوسيط (الصفحة تعمل مباشرةً بلا درع).
  static Future<DeviceWebRelay?> ensure() => _env ??= () async {
        DeviceWebRelay? relay;
        try {
          relay = await DeviceWebRelay.start(null);
        } catch (_) {
          relay = null;
        }
        final args = [
          if (relay != null) '--proxy-server=socks5://127.0.0.1:${relay.port}',
          if (relay != null) '--proxy-bypass-list=<-loopback>',
          '--ignore-certificate-errors',
        ].join(' ');
        try {
          await WebviewController.initializeEnvironment(additionalArguments: args);
        } catch (_) {
          // هُيّئت قبلنا (لا يقع) — نكمل بها
        }
        return relay;
      }();

  @visibleForTesting
  static void debugReset() {
    _env = null;
    _available = null;
  }
}

/// المتصفّح على ويندوز خلف [DeviceWebScreen].
class WindowsDeviceWebEngine implements DeviceWebEngine {
  WindowsDeviceWebEngine(this.cb);

  final DeviceWebCallbacks cb;

  /// نوافذ الصفحة (١١ ديسمبر — «Select…» لمسح المحطّات في airOS): نافذة Edge نفسها مربوطةً بفاتحها (`window.opener`) فيصل
  /// اختيارها، و`window.close()` يغلقها، وبيئتها هي البيئة (الدرع وقبول شهادات الأجهزة). كانت «في الصفحة نفسها» ⇒ القائمة تحلّ محلّ
  /// الصفحة بلا فاتحٍ فلا يحدث شيء.
  static const popupPolicy = WebviewPopupWindowPolicy.allow;

  final _c = WebviewController();
  Future<void>? _ready;
  final _subs = <StreamSubscription<Object?>>[];
  bool _canBack = false;
  String _url = '';
  bool _disposed = false;

  Future<void> _init() => _ready ??= () async {
        await WindowsWeb.ensure();
        await _c.initialize();
        await _c.setPopupWindowPolicy(popupPolicy);
        // السحب بالفأرة يمرّر الصفحة كالموبايل ([deviceWebDragScript]) — قبل أوّل صفحة، فيعمل فيها وفي إطاراتها.
        try {
          await _c.addScriptToExecuteOnDocumentCreated(deviceWebDragScript);
        } catch (_) {
          // بدونه تبقى الصفحة بالعجلة والشريط كما كانت
        }
        _subs
          ..add(_c.url.listen((u) {
            _url = u;
            cb.onUrl(u);
          }))
          ..add(_c.loadingState.listen((s) {
            if (s == LoadingState.loading) cb.onStarted(_url);
            if (s == LoadingState.navigationCompleted) cb.onFinished(_url);
          }))
          ..add(_c.onLoadError.listen((e) {
            final f = failureOf(e);
            if (f != null) cb.onFailed(f);
          }))
          ..add(_c.historyChanged.listen((h) => _canBack = h.canGoBack));
      }();

  /// خطأ WebView2 ⇒ ما يقال للمدير؛ الإلغاء (تنقّلٌ جديد) لا شيء.
  @visibleForTesting
  static DeviceWebFailure? failureOf(WebErrorStatus e) => switch (e) {
        WebErrorStatus.WebErrorStatusOperationCanceled ||
        WebErrorStatus.WebErrorStatusValidAuthenticationCredentialsRequired =>
          null,
        WebErrorStatus.WebErrorStatusCertificateCommonNameIsIncorrect ||
        WebErrorStatus.WebErrorStatusCertificateExpired ||
        WebErrorStatus.WebErrorStatusClientCertificateContainsErrors ||
        WebErrorStatus.WebErrorStatusCertificateRevoked ||
        WebErrorStatus.WebErrorStatusCertificateIsInvalid =>
          DeviceWebFailure.secure,
        _ => DeviceWebFailure.unreachable,
      };

  @override
  Widget view(BuildContext context) => ValueListenableBuilder<WebviewValue>(
        valueListenable: _c,
        builder: (context, v, _) =>
            v.isInitialized ? Webview(_c) : const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );

  @override
  Future<void> open(Uri url) async {
    await _init();
    _url = url.toString();
    await _c.loadUrl(_url);
  }

  @override
  Future<void> reload() async {
    await _init();
    await _c.reload();
  }

  @override
  Future<bool> canGoBack() async => _canBack;

  @override
  Future<void> goBack() async {
    await _init();
    await _c.goBack();
  }

  @override
  Future<Object?> runScript(String js) async {
    await _init();
    return _c.executeScript(js);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final s in _subs) {
      await s.cancel();
    }
    try {
      await _c.dispose();
    } catch (_) {}
  }
}
