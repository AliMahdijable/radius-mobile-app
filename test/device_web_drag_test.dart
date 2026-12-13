import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_drag.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_inapp.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_windows.dart';

/// السحب بالفأرة يمرّر صفحة الجهاز كالموبايل (١٣ ديسمبر — المالك: «اي سوي السحب بالماوس يمرّر مثل الموبايل»): السكربت نفسه
/// يُحقن في متصفّح النظام (الماك والآيفون وأندرويد، الصفحة وإطاراتها ونوافذها) وفي Edge المدمج بويندوز قبل أوّل صفحة. سلوكه
/// داخل المتصفّح (سحبٌ وقذف، النقرة كما هي، لا تحديد، الخانات والمنزلقات تُترك) جُرّب في Chrome حقيقيّ بأحداث فأرةٍ موثوقة
/// (عدّة ~/release_work/webdrag_1213) — هنا أنّه يُحقن حيث يجب.
class _Platform extends InAppWebViewPlatform {
  final made = <PlatformInAppWebViewWidgetCreationParams>[];

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(PlatformInAppWebViewWidgetCreationParams params) {
    made.add(params);
    return _Widget(params);
  }
}

class _Widget extends PlatformInAppWebViewWidget {
  _Widget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) => controller as T;

  @override
  void dispose() {}
}

DeviceWebCallbacks _cb() => DeviceWebCallbacks(
      onStarted: (_) {},
      onUrl: (_) {},
      onProgress: (_) {},
      onFinished: (_) {},
      onFailed: (_) {},
      onCertificate: () async => false,
      onLogin: (_, __) async => null,
      onAlert: (_) async {},
      onConfirm: (_) async => false,
      onPrompt: (_, __) async => null,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('السكربت', () {
    test('للفأرة وحدها (اللمس كما هو)، والعتبة نفسها بالسكربت وبالكود', () {
      expect(deviceWebDragScript, contains("e.pointerType !== 'mouse'"));
      expect(deviceWebDragScript, contains('var TH = $deviceWebDragThreshold;'));
      // مرّةً في كلّ صفحة ولو حُقن مرّتين، ولا ينتظر شيئاً من خارجه
      expect(deviceWebDragScript, contains('if (window.__mysvcsDragScroll) return;'));
      expect(deviceWebDragScript.trim(), startsWith('(function () {'));
      expect(deviceWebDragScript.trim(), endsWith('})();'));
      // النقرة بعد السحب لا تُحسب، والتحديد لا يبدأ، والخانات والمنزلقات تُترك
      for (final s in ["addEventListener('click'", "addEventListener('selectstart'", 'input,textarea,select', 'e.defaultPrevented']) {
        expect(deviceWebDragScript, contains(s), reason: s);
      }
    });
  });

  group('متصفّح النظام (الماك والآيفون وأندرويد)', () {
    late _Platform platform;
    setUp(() {
      platform = _Platform();
      InAppWebViewPlatform.instance = platform;
    });

    testWidgets('الصفحة ونوافذها يُحقن فيها السكربت قبل سكربتاتها وفي كلّ إطار', (t) async {
      for (final windowId in [null, 4]) {
        final e = InAppDeviceWebEngine(_cb(), windowId: windowId);
        await t.pumpWidget(Directionality(textDirection: TextDirection.rtl, child: Builder(builder: e.view)));
        final scripts = platform.made.last.initialUserScripts;
        expect(scripts, isNotNull, reason: 'windowId=$windowId');
        final drag = scripts!.single;
        expect(drag.source, deviceWebDragScript);
        expect(drag.injectionTime, UserScriptInjectionTime.AT_DOCUMENT_START);
        expect(drag.forMainFrameOnly, isFalse, reason: 'إطارات صفحات الـONT والراوترات تتمرّر أيضاً');
        expect(drag.allowedOriginRules, {'*'});
        expect(drag.contentWorld, ContentWorld.PAGE, reason: 'يرى منع الصفحة للافتراضيّ (منزلق، خريطة)');
      }
    });
  });

  group('ويندوز (Edge المدمج)', () {
    const plugin = MethodChannel('io.jns.webview.win');
    const view = MethodChannel('io.jns.webview.win/9');
    const events = EventChannel('io.jns.webview.win/9/events');
    final calls = <String>[];
    String? injected;

    setUp(() {
      calls.clear();
      injected = null;
      WindowsWeb.debugReset();
      final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      m.setMockMethodCallHandler(plugin, (call) async {
        calls.add('plugin.${call.method}');
        return call.method == 'initialize' ? {'textureId': 9} : null;
      });
      m.setMockMethodCallHandler(view, (call) async {
        calls.add(call.method);
        if (call.method == 'addScriptToExecuteOnDocumentCreated') {
          injected = call.arguments as String;
          return 'script-1';
        }
        return null;
      });
      m.setMockStreamHandler(events, MockStreamHandler.inline(onListen: (_, __) {}));
    });

    tearDown(() {
      final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      m.setMockMethodCallHandler(plugin, null);
      m.setMockMethodCallHandler(view, null);
      m.setMockStreamHandler(events, null);
      WindowsWeb.debugReset();
    });

    test('يُحقن مرّةً قبل تحميل أوّل صفحة', () async {
      final e = WindowsDeviceWebEngine(_cb());
      await e.open(Uri.parse('http://10.0.0.1'));
      await e.reload();
      expect(injected, deviceWebDragScript);
      expect(calls.where((c) => c == 'addScriptToExecuteOnDocumentCreated'), hasLength(1));
      expect(calls.indexOf('addScriptToExecuteOnDocumentCreated'), lessThan(calls.indexOf('loadUrl')));
      await e.dispose();
    });

    test('تعذّر الحقن لا يمنع الصفحة', () async {
      final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      m.setMockMethodCallHandler(view, (call) async {
        calls.add(call.method);
        if (call.method == 'addScriptToExecuteOnDocumentCreated') throw PlatformException(code: 'x');
        return null;
      });
      final e = WindowsDeviceWebEngine(_cb());
      await e.open(Uri.parse('http://10.0.0.1'));
      expect(calls, contains('loadUrl'));
      await e.dispose();
    });
  });
}
