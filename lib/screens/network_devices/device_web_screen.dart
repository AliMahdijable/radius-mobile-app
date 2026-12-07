import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../core/platform/app_platform.dart';
import '../../core/util/bidi.dart';
import '../../core/util/clipboard_helper.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../topup/topup_pay_page.dart' show isFatalLoadError;
import 'widgets/device_ip_link.dart';

/// صفحة الجهاز داخل التطبيق (٧ ديسمبر ٢٠٢٦ — المالك: «بقسم الاجهزه نكدر نخلي النقر ع الجهاز ايبيه يفتح صفحه بداخل التطبيق»
/// ثمّ «اي … وابني صفحة الجهاز لـ206»). كان النقر على عنوان الجهاز ([DeviceIpLink]) يخرج للمتصفح؛ الآن واجهة إدارته نفسها
/// (`http://IP`) هنا: شريطٌ باسم الجهاز، وتحته العنوان الحاليّ ونسخه، و«تحديث»، و«افتح بالمتصفح» احتياطاً (رفع الفيرموير وحفظ
/// النسخة الاحتياطيّة يحتاجان المتصفح)، وشريط تحميل، ورسالةٌ واضحة حين لا يردّ الجهاز.
///
/// - أندرويد وآيفون والماك ([supported]) — ويندوز بلا WebView في التطبيق ⇒ المتصفح كما كان.
/// - شهادة https من صنع الجهاز (يونيفاي، بعض المايكروتك): عنوانٌ محلّيّ ([isLocalHost]) ⇒ نكمل ويظهر «شهادة غير موثّقة» بالشريط؛
///   عنوانٌ عامّ ⇒ يُسأل المدير أوّلاً.
/// - دخول HTTP (Basic) يكتبه المدير بنفسه — لا يُملأ من الاعتمادات المحفوظة (قرارٌ للمالك لم يُتّخذ) ولا يُحفظ.
/// - رسائل الصفحة (alert / confirm / prompt — «Reboot?» في مايكروتك) بورقة التطبيق؛ بدونها يرفضها الآيفون صامتاً.
/// - رجوع النظام يرجع داخل الصفحة أوّلاً ما دام لها سجلّ، و«✕» يغلقها.
class DeviceWebScreen extends StatefulWidget {
  const DeviceWebScreen({
    super.key,
    required this.url,
    required this.ip,
    this.title,
    this.engineFactory,
  });

  /// رابط الجهاز ([DeviceIpLink.urlFor]).
  final Uri url;

  /// العنوان كما سُجّل — يُنسخ.
  final String ip;

  /// اسم الجهاز لشريط العنوان؛ غيابه ⇒ العنوان نفسه.
  final String? title;

  final DeviceWebEngineFactory? engineFactory;

  /// للاختبار وحده: متصفّحٌ بديل.
  @visibleForTesting
  static DeviceWebEngineFactory? debugEngineFactory;

  /// للاختبار وحده: تُفتح الصفحة داخل التطبيق؟ (null = حسب المنصّة).
  @visibleForTesting
  static bool? debugSupported;

  /// صفحةٌ داخل التطبيق ممكنة: أندرويد وآيفون والماك؛ ويندوز (بلا WebView) ⇒ المتصفح. الاختبارات على الماك ⇒ المتصفح ما لم
  /// يُطلب غيره ([debugSupported]).
  static bool get supported {
    final d = debugSupported;
    if (d != null) return d;
    if (kIsWeb) return false;
    return Platform.isAndroid || Platform.isIOS || AppPlatform.isMacDesktop;
  }

  /// عنوانٌ من الشبكة المحلّيّة: IPv4 الخاصّة (10/8، 172.16/12، 192.168/16)، ومشتركة مزوّد الخدمة (100.64/10)، و169.254/16
  /// و127/8، وIPv6 المحلّيّة (fc00::/7، fe80::/10، ::1)، واسمٌ بلا نقطة أو بـ.local/.lan — شهادته غير الموثّقة طبيعيّة.
  @visibleForTesting
  static bool isLocalHost(String host) {
    var h = host.trim().toLowerCase();
    if (h.startsWith('[') && h.endsWith(']')) h = h.substring(1, h.length - 1);
    if (h.isEmpty) return false;
    final v4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$').firstMatch(h);
    if (v4 != null) {
      final o = [for (var i = 1; i <= 4; i++) int.parse(v4.group(i)!)];
      if (o.any((x) => x > 255)) return false;
      return o[0] == 10 ||
          o[0] == 127 ||
          (o[0] == 172 && o[1] >= 16 && o[1] <= 31) ||
          (o[0] == 192 && o[1] == 168) ||
          (o[0] == 169 && o[1] == 254) ||
          (o[0] == 100 && o[1] >= 64 && o[1] <= 127);
    }
    if (h.contains(':')) {
      if (h == '::1') return true;
      final first = int.tryParse(h.split(':').first, radix: 16);
      if (first == null) return false;
      return (first & 0xfe00) == 0xfc00 || (first & 0xffc0) == 0xfe80;
    }
    if (RegExp(r'^[\d.]+$').hasMatch(h)) return false; // أرقامٌ ليست عنواناً سليماً
    if (!h.contains('.')) return true;
    return h.endsWith('.local') || h.endsWith('.lan');
  }

  /// خطأ تحميل ⇒ ما يُقال للمدير، أو null: موردٌ ثانويّ أو إلغاءٌ عاديّ (الصفحة نفسها تبقى). أخطاء الشهادة في الآيفون بلا نوع:
  /// رموز NSURLError ‎-1200…-1206.
  @visibleForTesting
  static DeviceWebFailure? failureOf({WebResourceErrorType? type, required int code, bool? mainFrame}) {
    if (!isFatalLoadError(type: type, code: code, mainFrame: mainFrame)) return null;
    if (type == WebResourceErrorType.failedSslHandshake || (type == null && code <= -1200 && code >= -1206)) {
      return DeviceWebFailure.secure;
    }
    if (type == WebResourceErrorType.webContentProcessTerminated) return DeviceWebFailure.stopped;
    return DeviceWebFailure.unreachable;
  }

  /// اتّجاه نصٍّ من أوّل حرفٍ قويّ فيه — رسائل الأجهزة إنجليزيّة غالباً («Are you sure?» لا «?Are you sure»).
  @visibleForTesting
  static TextDirection directionOf(String s, {TextDirection fallback = TextDirection.rtl}) {
    for (final r in s.runes) {
      if ((r >= 0x0590 && r <= 0x08FF) || (r >= 0xFB1D && r <= 0xFDFF) || (r >= 0xFE70 && r <= 0xFEFF)) {
        return TextDirection.rtl;
      }
      if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A) || (r >= 0xC0 && r <= 0x24F)) return TextDirection.ltr;
    }
    return fallback;
  }

  @override
  State<DeviceWebScreen> createState() => _DeviceWebScreenState();
}

/// لماذا لم تظهر الصفحة.
enum DeviceWebFailure {
  /// لم يردّ الجهاز (مهلة، رفض، لا طريق) — الأغلب: الهاتف ليس على شبكة الجهاز.
  unreachable,

  /// اتّصالٌ آمن مرفوض (شهادةٌ رُفضت أو مصافحةٌ فشلت).
  secure,

  /// توقّفت الصفحة نفسها (عمليّة المتصفّح انتهت).
  stopped,
}

/// اسم المستخدم وكلمة المرور لدخول HTTP.
typedef DeviceWebLogin = ({String user, String password});

/// ما يبلّغ به المتصفّحُ الصفحةَ.
class DeviceWebCallbacks {
  const DeviceWebCallbacks({
    required this.onStarted,
    required this.onUrl,
    required this.onProgress,
    required this.onFinished,
    required this.onFailed,
    required this.onCertificate,
    required this.onLogin,
    required this.onAlert,
    required this.onConfirm,
    required this.onPrompt,
  });

  final void Function(String url) onStarted;

  /// تغيّر العنوان بلا تحميل (صفحاتٌ بمسارات # كـWebFig).
  final void Function(String url) onUrl;
  final void Function(int progress) onProgress;
  final void Function(String url) onFinished;
  final void Function(DeviceWebFailure failure) onFailed;

  /// شهادةٌ غير موثّقة ⇒ true: أكمل.
  final Future<bool> Function() onCertificate;

  /// الجهاز يطلب دخول HTTP ⇒ ما كتبه المدير، أو null: إلغاء.
  final Future<DeviceWebLogin?> Function(String host, String? realm) onLogin;
  final Future<void> Function(String message) onAlert;
  final Future<bool> Function(String message) onConfirm;
  final Future<String?> Function(String message, String? defaultText) onPrompt;
}

/// المتصفّح خلف الصفحة — WebView حقيقيّ في التطبيق، وبديلٌ في الاختبار.
abstract class DeviceWebEngine {
  Widget view(BuildContext context);
  Future<void> open(Uri url);
  Future<void> reload();
  Future<bool> canGoBack();
  Future<void> goBack();
}

typedef DeviceWebEngineFactory = DeviceWebEngine Function(DeviceWebCallbacks callbacks);

/// الـWebView الحقيقيّ: جافاسكربت (واجهات الأجهزة تحتاجه) بلا جسور؛ أندرويد بـHybrid Composition (لوحة المفاتيح في حقول الدخول
/// كما في صفحة الدفع). الكوكيز تبقى كمتصفّحٍ عاديّ — جلسة الجهاز لا تُطلب كلّ مرّة.
class WebViewDeviceWebEngine implements DeviceWebEngine {
  WebViewDeviceWebEngine(DeviceWebCallbacks cb) {
    _c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: cb.onStarted,
        onUrlChange: (c) {
          final u = c.url;
          if (u != null) cb.onUrl(u);
        },
        onProgress: cb.onProgress,
        onPageFinished: cb.onFinished,
        onWebResourceError: (e) {
          final f = DeviceWebScreen.failureOf(type: e.errorType, code: e.errorCode, mainFrame: e.isForMainFrame);
          if (f != null) cb.onFailed(f);
        },
        onSslAuthError: (e) async {
          var go = false;
          try {
            go = await cb.onCertificate();
          } catch (_) {
            go = false;
          }
          if (go) {
            await e.proceed();
          } else {
            await e.cancel();
            cb.onFailed(DeviceWebFailure.secure);
          }
        },
        onHttpAuthRequest: (r) async {
          DeviceWebLogin? login;
          try {
            login = await cb.onLogin(r.host, r.realm);
          } catch (_) {
            login = null;
          }
          if (login == null) {
            r.onCancel();
          } else {
            r.onProceed(WebViewCredential(user: login.user, password: login.password));
          }
        },
      ));
    unawaited(_c.setOnJavaScriptAlertDialog((r) => cb.onAlert(r.message)));
    unawaited(_c.setOnJavaScriptConfirmDialog((r) => cb.onConfirm(r.message)));
    unawaited(_c.setOnJavaScriptTextInputDialog((r) async => await cb.onPrompt(r.message, r.defaultText) ?? ''));
  }

  late final WebViewController _c;

  @override
  Widget view(BuildContext context) {
    final p = _c.platform;
    if (p is AndroidWebViewController) {
      return WebViewWidget.fromPlatformCreationParams(
        params: AndroidWebViewWidgetCreationParams(controller: p, displayWithHybridComposition: true),
      );
    }
    return WebViewWidget(controller: _c);
  }

  @override
  Future<void> open(Uri url) => _c.loadRequest(url);

  @override
  Future<void> reload() => _c.reload();

  @override
  Future<bool> canGoBack() => _c.canGoBack();

  @override
  Future<void> goBack() => _c.goBack();
}

class _DeviceWebScreenState extends State<DeviceWebScreen> {
  late final DeviceWebEngine _engine;
  int _progress = 0;
  bool _loading = true;
  DeviceWebFailure? _failure;

  /// أكملنا بشهادةٍ غير موثّقة — يظهر بالشريط.
  bool _untrusted = false;

  /// العنوان الحاليّ بالشريط.
  late String _shown = widget.url.toString();
  bool _canGoBack = false;

  /// قرار الشهادة لهذه الصفحة، وسؤالٌ جارٍ (لا ورقتان معاً).
  bool? _certOk;
  Future<bool>? _certAsk;

  /// أرسلنا دخولاً ولم تكتمل صفحةٌ بعده ⇒ طلبٌ ثانٍ = دخولٌ خاطئ.
  bool _loginSent = false;

  String get _host => widget.url.host.contains(':') ? '[${widget.url.host}]' : widget.url.host;

  @override
  void initState() {
    super.initState();
    final factory = widget.engineFactory ?? DeviceWebScreen.debugEngineFactory ?? WebViewDeviceWebEngine.new;
    _engine = factory(DeviceWebCallbacks(
      onStarted: _onStarted,
      onUrl: _onUrl,
      onProgress: _onProgress,
      onFinished: _onFinished,
      onFailed: _onFailed,
      onCertificate: _onCertificate,
      onLogin: _onLogin,
      onAlert: _onAlert,
      onConfirm: _onConfirm,
      onPrompt: _onPrompt,
    ));
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      await _engine.open(widget.url);
    } catch (_) {
      _onFailed(DeviceWebFailure.unreachable);
    }
  }

  void _onStarted(String url) {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _progress = 0;
      _shown = url;
    });
  }

  void _onUrl(String url) {
    if (!mounted) return;
    if (url != _shown) setState(() => _shown = url);
    unawaited(_syncBack());
  }

  void _onProgress(int p) {
    if (!mounted) return;
    setState(() => _progress = p.clamp(0, 100));
  }

  void _onFinished(String url) {
    if (!mounted) return;
    _loginSent = false;
    setState(() {
      _loading = false;
      _progress = 100;
      _shown = url;
    });
    unawaited(_syncBack());
  }

  void _onFailed(DeviceWebFailure f) {
    if (!mounted) return;
    setState(() {
      _failure = f;
      _loading = false;
    });
  }

  Future<void> _syncBack() async {
    var b = false;
    try {
      b = await _engine.canGoBack();
    } catch (_) {
      b = false;
    }
    if (mounted && b != _canGoBack) setState(() => _canGoBack = b);
  }

  Future<bool> _onCertificate() {
    final known = _certOk;
    if (known != null) return Future.value(known);
    return _certAsk ??= _decideCertificate();
  }

  Future<bool> _decideCertificate() async {
    var ok = DeviceWebScreen.isLocalHost(widget.url.host);
    if (!ok && mounted) {
      ok = await showConfirmSheet(
            context,
            title: tl('شهادة الصفحة غير موثّقة'),
            message: tl('عنوان {0} ليس من شبكتك المحلّيّة وشهادته غير موثّقة — أكمل فقط إذا كان هذا جهازك.', [iso(_host)]),
            confirmLabel: tl('أكمل'),
            cancelLabel: tl('رجوع'),
            icon: LucideIcons.shieldAlert300,
            tone: AppTone.warning,
          ) ==
          true;
    }
    _certOk = ok;
    _certAsk = null;
    if (ok && mounted && !_untrusted) setState(() => _untrusted = true);
    return ok;
  }

  Future<DeviceWebLogin?> _onLogin(String host, String? realm) async {
    if (!mounted) return null;
    final wrong = _loginSent;
    final login = await showAppSheet<DeviceWebLogin>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (_) => _LoginSheet(host: host.isEmpty ? _host : host, realm: realm, wrong: wrong),
    );
    _loginSent = login != null;
    return login;
  }

  Future<void> _onAlert(String message) async {
    if (!mounted) return;
    await _pageMessage(message, ask: false);
  }

  Future<bool> _onConfirm(String message) async {
    if (!mounted) return false;
    return await _pageMessage(message, ask: true) == true;
  }

  Future<bool?> _pageMessage(String message, {required bool ask}) => showAppSheet<bool>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: AppColors.scrim,
        builder: (_) => _PageMessageSheet(host: _host, message: message, ask: ask),
      );

  Future<String?> _onPrompt(String message, String? defaultText) async {
    if (!mounted) return null;
    return showAppSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (_) => _PromptSheet(host: _host, message: message, initial: defaultText ?? ''),
    );
  }

  /// «تحديث»: الصفحة الحاليّة من جديد — وبعد عطلٍ من أوّلها (الآيفون لا يعيد تحميل صفحةٍ لم تفتح أصلاً).
  Future<void> _refresh() async {
    final failed = _failure != null;
    setState(() {
      _failure = null;
      _loading = true;
      _progress = 0;
    });
    try {
      if (failed) {
        await _engine.open(widget.url);
      } else {
        await _engine.reload();
      }
    } catch (_) {
      _onFailed(DeviceWebFailure.unreachable);
    }
  }

  /// المتصفّح الخارجيّ على الصفحة نفسها (جلسة الجهاز لا تنتقل — قد يطلب الدخول ثانيةً).
  void _openOutside() {
    final u = Uri.tryParse(_shown);
    final target = u != null && (u.scheme == 'http' || u.scheme == 'https') && u.host.isNotEmpty ? _shown : widget.ip;
    unawaited(DeviceIpLink.open(context, target));
  }

  Future<void> _back() async {
    try {
      await _engine.goBack();
    } catch (_) {
      if (mounted) Navigator.of(context).maybePop();
    }
    unawaited(_syncBack());
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final rawTitle = (widget.title ?? '').trim();
    final title = rawTitle.isEmpty ? widget.ip : rawTitle;
    final barH = (MediaQuery.textScalerOf(context).scale(12.5) * 1.4 + 16).clamp(34.0, 48.0);
    return PopScope(
      canPop: !_canGoBack || _failure != null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        backgroundColor: AppColors.pageSurface,
        appBar: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          automaticallyImplyLeading: false,
          titleSpacing: Sp.xs,
          leading: IconButton(
            key: const ValueKey('device-web-close'),
            // يغلق الصفحة ولو كان لها سجلّ (maybePop يمرّ بـPopScope فيرجع داخلها)
            onPressed: () => Navigator.of(context).pop(),
            tooltip: tl('إغلاق'),
            icon: Icon(LucideIcons.x300, color: AppColors.textHi, size: 22),
          ),
          title: _BarTitle(title, ltr: rawTitle.isEmpty),
          actions: [
            IconButton(
              key: const ValueKey('device-web-refresh'),
              onPressed: _refresh,
              tooltip: tl('تحديث'),
              icon: Icon(LucideIcons.rotateCw300, color: AppColors.textHi, size: 20),
            ),
            IconButton(
              key: const ValueKey('device-web-browser'),
              onPressed: _openOutside,
              tooltip: tl('افتح بالمتصفح'),
              icon: Icon(LucideIcons.externalLink300, color: AppColors.textHi, size: 20),
            ),
            const SizedBox(width: Sp.xs),
          ],
          bottom: PreferredSize(
            preferredSize: Size.fromHeight(barH + 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: barH,
                  child: _AddressBar(
                    url: _shown,
                    untrusted: _untrusted,
                    onCopy: () => copyToClipboard(context, widget.ip.trim(), label: 'IP'),
                  ),
                ),
                SizedBox(
                  height: 2,
                  child: _loading && _failure == null
                      ? LinearProgressIndicator(
                          key: const ValueKey('device-web-progress'),
                          value: _progress <= 0 || _progress >= 100 ? null : _progress / 100,
                          minHeight: 2,
                          color: AppColors.brandAccent,
                          backgroundColor: Colors.transparent,
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
        body: Stack(
          children: [
            Positioned.fill(child: _engine.view(context)),
            if (_failure != null)
              Positioned.fill(
                child: _Failed(
                  failure: _failure!,
                  host: _host,
                  onRetry: _refresh,
                  onBrowser: _openOutside,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// اسم الجهاز بلا «…»: بحجمه إن وسعه سطره، وإلّا أصغر قليلاً، وإلّا على سطرين أصغر — و«…» لاسمٍ لا يسعه شيء من ذلك.
class _BarTitle extends StatelessWidget {
  const _BarTitle(this.text, {required this.ltr});

  final String text;

  /// العنوان نفسه (لا اسم) ⇒ من اليسار لليمين.
  final bool ltr;

  static const _tries = <(double, int)>[(1.0, 1), (0.92, 1), (0.84, 1), (0.84, 2), (0.76, 2), (0.68, 2)];

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final style = AppType.title(color: AppColors.textHi).copyWith(fontSize: 16);
    final ambient = MediaQuery.textScalerOf(context).scale(16) / 16;
    final dir = ltr ? TextDirection.ltr : Directionality.of(context);
    return LayoutBuilder(builder: (context, c) {
      final maxH = c.maxHeight.isFinite ? c.maxHeight : kToolbarHeight;
      var pick = _tries.last;
      for (final t in _tries) {
        final tp = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: dir,
          textScaler: TextScaler.linear(ambient * t.$1),
          maxLines: t.$2,
        )..layout(maxWidth: c.maxWidth);
        final ok = !tp.didExceedMaxLines && tp.height <= maxH;
        tp.dispose();
        if (ok) {
          pick = t;
          break;
        }
      }
      return Text(
        text,
        key: const ValueKey('device-web-title'),
        maxLines: pick.$2,
        overflow: TextOverflow.ellipsis,
        textDirection: dir,
        textScaler: TextScaler.linear(ambient * pick.$1),
        style: style,
      );
    });
  }
}

/// سطر العنوان تحت الشريط: أيقونة الحال (عاديّ · مشفّر · «شهادة غير موثّقة»)، ثمّ العنوان — المضيف أوّلاً كاملاً والمسار
/// باهتاً بعده (يُختصر آخره وحده؛ والمضيف الذي لا يسعه السطر وحده يصغر قليلاً ولا يُقصّ) — ثمّ نسخ عنوان الجهاز.
class _AddressBar extends StatelessWidget {
  const _AddressBar({required this.url, required this.untrusted, required this.onCopy});

  final String url;
  final bool untrusted;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final u = Uri.tryParse(url);
    final rawHost = u?.host ?? '';
    final host = rawHost.isEmpty
        ? url
        : '${rawHost.contains(':') ? '[$rawHost]' : rawHost}${u!.hasPort ? ':${u.port}' : ''}';
    var rest = '';
    if (u != null && rawHost.isNotEmpty) {
      rest = u.path == '/' ? '' : u.path;
      if (u.hasQuery) rest += '?${u.query}';
      if (u.hasFragment) rest += '#${u.fragment}';
    }
    final https = u?.scheme == 'https';
    final (IconData icon, Color tint) = untrusted
        ? (LucideIcons.triangleAlert300, AppColors.warning)
        : https
            ? (LucideIcons.lock300, AppColors.textMid)
            : (LucideIcons.globe300, AppColors.textLow);
    return Container(
      decoration: BoxDecoration(
        color: AppColors.appBar,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      padding: const EdgeInsetsDirectional.only(start: Sp.lg, end: Sp.xs),
      child: Row(
        children: [
          Icon(icon, size: 13, color: tint),
          const SizedBox(width: Sp.xs),
          if (untrusted) ...[
            Text(
              tl('شهادة غير موثّقة'),
              key: const ValueKey('device-web-untrusted'),
              maxLines: 1,
              style: AppType.micro(color: AppColors.warning),
            ),
            const SizedBox(width: Sp.sm),
          ],
          Expanded(
            child: LayoutBuilder(builder: (context, c) {
              final hostStyle = AppType.bodyStrong(color: AppColors.textBody);
              final hostText = Text(
                host,
                key: const ValueKey('device-web-host'),
                maxLines: 1,
                softWrap: false,
                textDirection: TextDirection.ltr,
                style: hostStyle,
              );
              final tp = TextPainter(
                text: TextSpan(text: host, style: hostStyle),
                textDirection: TextDirection.ltr,
                textScaler: MediaQuery.textScalerOf(context),
                maxLines: 1,
              )..layout();
              final hostW = tp.width;
              tp.dispose();
              final Widget line = hostW > c.maxWidth
                  // المضيف وحده لا يسعه السطر (٣٢٠ × ١٢٠٪ بجانب «شهادة غير موثّقة» ومنفذ) ⇒ يصغر قليلاً، ولا رقم يُقصّ
                  ? FittedBox(fit: BoxFit.scaleDown, child: hostText)
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      textDirection: TextDirection.ltr,
                      children: [
                        hostText,
                        if (rest.isNotEmpty)
                          Flexible(
                            child: Text(
                              rest,
                              key: const ValueKey('device-web-path'),
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                              textDirection: TextDirection.ltr,
                              style: AppType.body(color: AppColors.textLow),
                            ),
                          ),
                      ],
                    );
              return Align(alignment: AlignmentDirectional.centerStart, child: line);
            }),
          ),
          IconButton(
            key: const ValueKey('device-web-copy'),
            onPressed: onCopy,
            tooltip: tl('نسخ العنوان'),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 32),
            padding: EdgeInsets.zero,
            icon: Icon(LucideIcons.copy300, size: 15, color: AppColors.textMid),
          ),
        ],
      ),
    );
  }
}

/// الصفحة لم تظهر: السبب بكلامٍ واضح، و«إعادة المحاولة»، و«افتح بالمتصفح».
class _Failed extends StatelessWidget {
  const _Failed({required this.failure, required this.host, required this.onRetry, required this.onBrowser});

  final DeviceWebFailure failure;
  final String host;
  final VoidCallback onRetry;
  final VoidCallback onBrowser;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final (IconData icon, String title, String body) = switch (failure) {
      DeviceWebFailure.unreachable => (
          LucideIcons.wifiOff300,
          tl('الجهاز ما ردّ'),
          tl('تعذّر فتح صفحة {0}. تأكّد أنّك متّصل بشبكة الجهاز نفسها، ثمّ أعد المحاولة.', [iso(host)]),
        ),
      DeviceWebFailure.secure => (
          LucideIcons.shieldAlert300,
          tl('تعذّر الاتّصال الآمن بالجهاز'),
          tl('رُفض الاتّصال الآمن بصفحة {0}. جرّبها بالمتصفح.', [iso(host)]),
        ),
      DeviceWebFailure.stopped => (
          LucideIcons.triangleAlert300,
          tl('توقّفت الصفحة'),
          tl('أعد المحاولة، أو افتحها بالمتصفح.'),
        ),
    };
    return ColoredBox(
      key: ValueKey('device-web-failed-${failure.name}'),
      color: AppColors.bgSolid,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(Sp.xxl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 36, color: AppColors.textLow),
              const SizedBox(height: Sp.md),
              Text(title, textAlign: TextAlign.center, style: AppType.cardTitleBold(color: AppColors.textHi)),
              const SizedBox(height: Sp.xs),
              Text(body, textAlign: TextAlign.center, style: AppType.body(color: AppColors.textMid)),
              const SizedBox(height: Sp.lg),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: Sp.sm,
                runSpacing: Sp.sm,
                children: [
                  FilledButton.icon(
                    key: const ValueKey('device-web-retry'),
                    onPressed: onRetry,
                    icon: const Icon(LucideIcons.rotateCw300, size: 16),
                    label: Text(tl('إعادة المحاولة')),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('device-web-failed-browser'),
                    onPressed: onBrowser,
                    icon: const Icon(LucideIcons.externalLink300, size: 16),
                    label: Text(tl('افتح بالمتصفح')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// الجهاز يطلب الدخول (HTTP): اسم المستخدم وكلمة المرور يكتبهما المدير — يذهبان للجهاز وحده ولا يُحفظان.
class _LoginSheet extends StatefulWidget {
  const _LoginSheet({required this.host, required this.realm, required this.wrong});

  final String host;
  final String? realm;

  /// الدخول السابق لم يُقبل.
  final bool wrong;

  @override
  State<_LoginSheet> createState() => _LoginSheetState();
}

class _LoginSheetState extends State<_LoginSheet> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _hide = true;

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop<DeviceWebLogin>((user: _user.text, password: _pass.text));

  InputDecoration get _plain => const InputDecoration(
        isDense: true,
        border: InputBorder.none,
        contentPadding: EdgeInsets.zero,
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final realm = (widget.realm ?? '').trim();
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.keyRound300,
        title: tl('الجهاز يطلب الدخول'),
        subtitle: realm.isEmpty ? widget.host : '${widget.host} · $realm',
        subtitleLtr: true,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: tl('دخول'),
        icon: LucideIcons.logIn300,
        onPressed: _submit,
        leading: SheetSecondaryButton(label: tl('إلغاء'), onTap: () => Navigator.of(context).pop()),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.wrong) ...[
            Text(
              tl('اسم المستخدم أو كلمة المرور غير صحيحة — جرّب مرّةً ثانية'),
              key: const ValueKey('device-web-login-wrong'),
              style: AppType.body(color: AppColors.error),
            ),
            const SizedBox(height: Sp.md),
          ],
          Text(tl('اسم المستخدم'), style: AppType.label()),
          const SizedBox(height: Sp.xs),
          SheetBox(
            icon: LucideIcons.user300,
            child: TextField(
              key: const ValueKey('device-web-login-user'),
              controller: _user,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              textDirection: TextDirection.ltr,
              textInputAction: TextInputAction.next,
              style: AppType.input(),
              decoration: _plain,
            ),
          ),
          const SizedBox(height: Sp.md),
          Text(tl('كلمة المرور'), style: AppType.label()),
          const SizedBox(height: Sp.xs),
          SheetBox(
            icon: LucideIcons.lock300,
            padding: const EdgeInsetsDirectional.only(start: 15, end: Sp.xs, top: 4, bottom: 4).resolve(Directionality.of(context)),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('device-web-login-pass'),
                    controller: _pass,
                    obscureText: _hide,
                    autocorrect: false,
                    enableSuggestions: false,
                    textDirection: TextDirection.ltr,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submit(),
                    style: AppType.input(),
                    decoration: _plain,
                  ),
                ),
                IconButton(
                  onPressed: () => setState(() => _hide = !_hide),
                  tooltip: _hide ? tl('إظهار') : tl('إخفاء'),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(_hide ? LucideIcons.eye300 : LucideIcons.eyeOff300, size: 18, color: AppColors.textMid),
                ),
              ],
            ),
          ),
          const SizedBox(height: Sp.sm),
          Text(tl('تُرسل للجهاز وحده ولا تُحفظ في التطبيق.'), style: AppType.muted()),
        ],
      ),
    );
  }
}

/// رسالة الصفحة (alert) أو سؤالها (confirm) — نصّها بلغة الجهاز واتّجاهها منه.
class _PageMessageSheet extends StatelessWidget {
  const _PageMessageSheet({required this.host, required this.message, required this.ask});

  final String host;
  final String message;

  /// confirm ⇒ «موافق» و«إلغاء»؛ alert ⇒ «حسناً».
  final bool ask;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return DesignSheet(
      header: SheetHeaderBar(
        icon: ask ? LucideIcons.circleHelp300 : LucideIcons.messageSquare300,
        title: ask ? tl('الجهاز يسأل') : tl('رسالة من الجهاز'),
        subtitle: host,
        subtitleLtr: true,
        onClose: () => Navigator.of(context).pop(false),
      ),
      footer: SheetFooterBar(
        label: ask ? tl('موافق') : tl('حسناً'),
        icon: Icons.check_rounded,
        onPressed: () => Navigator.of(context).pop(true),
        leading: ask ? SheetSecondaryButton(label: tl('إلغاء'), onTap: () => Navigator.of(context).pop(false)) : null,
      ),
      body: Text(
        message,
        key: const ValueKey('device-web-message'),
        textDirection: DeviceWebScreen.directionOf(message, fallback: Directionality.of(context)),
        style: AppType.rowValue(color: AppColors.textBody).copyWith(height: 1.6),
      ),
    );
  }
}

/// الصفحة تطلب نصّاً (prompt).
class _PromptSheet extends StatefulWidget {
  const _PromptSheet({required this.host, required this.message, required this.initial});

  final String host;
  final String message;
  final String initial;

  @override
  State<_PromptSheet> createState() => _PromptSheetState();
}

class _PromptSheetState extends State<_PromptSheet> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final dir = DeviceWebScreen.directionOf(widget.message, fallback: Directionality.of(context));
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.textCursorInput300,
        title: tl('الجهاز يسأل'),
        subtitle: widget.host,
        subtitleLtr: true,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: tl('موافق'),
        icon: Icons.check_rounded,
        onPressed: () => Navigator.of(context).pop(_text.text),
        leading: SheetSecondaryButton(label: tl('إلغاء'), onTap: () => Navigator.of(context).pop()),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.message.trim().isNotEmpty) ...[
            Text(
              widget.message,
              textDirection: dir,
              style: AppType.rowValue(color: AppColors.textBody).copyWith(height: 1.6),
            ),
            const SizedBox(height: Sp.md),
          ],
          SheetBox(
            child: TextField(
              key: const ValueKey('device-web-prompt'),
              controller: _text,
              autofocus: true,
              textDirection: dir,
              style: AppType.input(),
              decoration: const InputDecoration(isDense: true, border: InputBorder.none, contentPadding: EdgeInsets.zero),
            ),
          ),
        ],
      ),
    );
  }
}
