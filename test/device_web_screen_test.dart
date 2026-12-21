import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/device_config_api.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_logins.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_ip_link.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart' show SslErrorType, WebResourceErrorType;
import 'package:rad_mysvcs/screens/network_devices/device_web_inapp.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_windows.dart';
import 'package:webview_windows/webview_windows.dart' show WebviewPopupWindowPolicy;

import 'visual_perm/visual_perm_harness.dart';

/// صفحة الجهاز داخل التطبيق (٧ ديسمبر — المالك: «بقسم الاجهزه نكدر نخلي النقر ع الجهاز ايبيه يفتح صفحه بداخل التطبيق» ثمّ
/// «اي … وابني صفحة الجهاز لـ206»): النقر على العنوان يفتح [DeviceWebScreen] بمتصفّحٍ بديل يسجّل ما طُلب منه ويحرّك أحداثه —
/// التحميل، الشهادة، الدخول، رسائل الصفحة، العطل، الرجوع — وويندوز (بلا WebView) وعنوان المشترك بجدول المشتركين للمتصفح كما كانا.
class _Engine implements DeviceWebEngine {
  _Engine(this.cb);

  final DeviceWebCallbacks cb;
  final calls = <String>[];
  bool back = false;

  @override
  Widget view(BuildContext context) => const SizedBox.expand(key: ValueKey('fake-web'));

  @override
  Future<void> open(Uri url) async => calls.add('open $url');

  @override
  Future<void> reload() async => calls.add('reload');

  @override
  Future<bool> canGoBack() async => back;

  @override
  Future<void> goBack() async {
    calls.add('back');
    back = false;
  }

  @override
  Future<Object?> runScript(String js) async {
    calls.add('script');
    return 'none';
  }
}

const _narrow = VisualDevice('_320', Size(320, 760), 3);
const _narrowDark = VisualDevice('_320_dark', Size(320, 760), 3, dark: true);
const _mid = VisualDevice('_360', Size(360, 780), 3);
const _midDark = VisualDevice('_360_dark', Size(360, 780), 3, dark: true);

/// لقطةٌ لمراجعة الشكل حين يُطلب (VISUAL_OUT) — وإلّا لا ملفّات.
Future<void> _shot(WidgetTester t, String name) async {
  final out = Platform.environment['VISUAL_OUT'] ?? '';
  if (out.isEmpty) return;
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
  final png = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final f = File('$out/devweb_$name.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(png!, flush: true);
}

void main() {
  setUpAll(visualSetUpAll);

  final opened = <Uri>[];
  _Engine? engine;

  setUp(() {
    // صفحةٌ تُفتح من عنوانها وحده تسأل قسم الأجهزة و«بيانات الدخول» — هنا بلا خادم: لا جهاز مسجَّل ولا بيانات
    DeviceWebSavedLogins.debugDevices = (_) async => const [];
    DeviceProbeApi.debugAdminDefaults(AdminDeviceDefaults.empty);
    opened.clear();
    engine = null;
    DeviceIpLink.launcher = (u) async {
      opened.add(u);
      return true;
    };
    DeviceWebScreen.debugSupported = true;
    DeviceWebScreen.debugEngineFactory = (cb) => engine = _Engine(cb);
  });

  tearDown(() {
    DeviceWebSavedLogins.debugDevices = null;
    DeviceProbeApi.debugAdminDefaults(null);
    DeviceWebScreen.debugSupported = null;
    DeviceWebScreen.debugEngineFactory = null;
  });

  Future<void> scale(WidgetTester t, double s) async {
    t.platformDispatcher.textScaleFactorTestValue = s;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  }

  Future<void> pumpLink(WidgetTester t, Widget link, {VisualDevice d = phone}) async {
    await pumpVisual(
      t,
      d,
      home: (_) => Scaffold(body: Center(child: Padding(padding: const EdgeInsets.all(16), child: link))),
    );
    await settle(t, seconds: 1); // الترجمة تُحمَّل قبل أوّل رسمٍ حقيقيّ
  }

  /// يفتح صفحة الجهاز بالنقر على عنوانه كما في القسم.
  Future<_Engine> openPage(
    WidgetTester t, {
    VisualDevice d = phone,
    String ip = '192.168.88.1',
    String? title = 'سكتر البرج',
  }) async {
    await pumpLink(t, DeviceIpLink(ip, title: title), d: d);
    await t.tap(find.text(ip));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(DeviceWebScreen), findsOneWidget);
    return engine!;
  }

  Future<void> sheetIn(WidgetTester t) async {
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
  }

  group('القواعد', () {
    test('عنوانٌ محلّيّ: الخاصّة وCGNAT والمحلّيّة وIPv6 المحلّيّة والأسماء القصيرة — والعامّة لا', () {
      for (final h in [
        '10.0.0.1', '172.16.5.1', '172.31.255.254', '192.168.88.1', '100.64.0.1', '100.127.255.1', '169.254.1.1',
        '127.0.0.1', 'fe80::1', '[fe80::1]', 'fd12:3456::1', '::1', 'router', 'olt-1', 'olt.local', 'sw1.lan',
      ]) {
        expect(DeviceWebScreen.isLocalHost(h), isTrue, reason: h);
      }
      for (final h in [
        '8.8.8.8', '185.10.10.10', '172.32.0.1', '172.15.0.1', '100.128.0.1', '100.63.0.1', '192.169.1.1',
        '2001:db8::1', 'example.com', '300.1.1.1', '1.2.3', '',
      ]) {
        expect(DeviceWebScreen.isLocalHost(h), isFalse, reason: h);
      }
    });

    test('العطل (متصفّح النظام): الجهاز ما ردّ / الاتّصال الآمن — والموارد الثانويّة والإلغاء وأخطاء WebKit لا شيء', () {
      DeviceWebFailure? f(WebResourceErrorType type, {bool? main = true, String d = ''}) =>
          InAppDeviceWebEngine.failureOf(type, description: d, mainFrame: main);
      expect(f(WebResourceErrorType.CANNOT_CONNECT_TO_HOST), DeviceWebFailure.unreachable);
      expect(f(WebResourceErrorType.TIMEOUT), DeviceWebFailure.unreachable);
      expect(f(WebResourceErrorType.HOST_LOOKUP), DeviceWebFailure.unreachable);
      expect(f(WebResourceErrorType.NETWORK_CONNECTION_LOST), DeviceWebFailure.unreachable);
      expect(f(WebResourceErrorType.UNKNOWN), DeviceWebFailure.unreachable);
      expect(f(WebResourceErrorType.FAILED_SSL_HANDSHAKE), DeviceWebFailure.secure);
      expect(f(WebResourceErrorType.SERVER_CERTIFICATE_UNTRUSTED), DeviceWebFailure.secure);
      expect(f(WebResourceErrorType.SECURE_CONNECTION_FAILED), DeviceWebFailure.secure);
      expect(f(WebResourceErrorType.CANNOT_CONNECT_TO_HOST, main: false), isNull, reason: 'صورةٌ داخل الصفحة لا تُسقطها');
      expect(f(WebResourceErrorType.CANNOT_CONNECT_TO_HOST, main: null), DeviceWebFailure.unreachable,
          reason: 'الآيفون لا يقول الإطار — خطأ التنقّل للصفحة نفسها');
      expect(f(WebResourceErrorType.CANCELLED), isNull, reason: 'إلغاء تنقّلٍ عاديّ');
      expect(f(WebResourceErrorType.UNSUPPORTED_SCHEME), isNull);
      expect(f(WebResourceErrorType.USER_AUTHENTICATION_FAILED), isNull, reason: 'الدخول له ورقته');
      expect(f(WebResourceErrorType.UNKNOWN, d: 'domain=WebKitErrorDomain, code=102, Frame load interrupted'), isNull,
          reason: 'تنزيل ملفٍّ (نسخةٌ احتياطيّة) يوقف التنقّل — ليس عطلاً');
    });

    test('الشهادة: الموثّقة بالآيفون والماك («غير محدّد») تُترك للنظام بلا سؤال — وأندرويد لا يسأل إلّا عن خطأ', () {
      expect(InAppDeviceWebEngine.trusted(SslErrorType.UNSPECIFIED, apple: true), isTrue);
      expect(InAppDeviceWebEngine.trusted(null, apple: true), isTrue);
      expect(InAppDeviceWebEngine.trusted(SslErrorType.RECOVERABLE_TRUST_FAILURE, apple: true), isFalse);
      expect(InAppDeviceWebEngine.trusted(SslErrorType.FATAL_TRUST_FAILURE, apple: true), isFalse);
      expect(InAppDeviceWebEngine.trusted(SslErrorType.UNTRUSTED, apple: false), isFalse);
      expect(InAppDeviceWebEngine.trusted(null, apple: false), isFalse);
    });

    test('النوافذ مفعّلة (بدونها لا يفتح «Select…» شيئاً): متصفّح النظام بنوافذ، وويندوز بنافذة Edge مربوطةٍ بفاتحها', () {
      final s = InAppDeviceWebEngine.settings();
      expect(s.supportMultipleWindows, isTrue);
      expect(s.javaScriptCanOpenWindowsAutomatically, isTrue);
      expect(s.javaScriptEnabled, isTrue);
      expect(s.useHybridComposition, isTrue);
      expect(WindowsDeviceWebEngine.popupPolicy, WebviewPopupWindowPolicy.allow,
          reason: '«في الصفحة نفسها» يضع القائمة مكان الصفحة بلا فاتح');
    });

    test('اتّجاه رسائل الجهاز من أوّل حرفٍ قويّ', () {
      expect(DeviceWebScreen.directionOf('Are you sure you want to reboot?'), TextDirection.ltr);
      expect(DeviceWebScreen.directionOf('  123 — Reboot'), TextDirection.ltr);
      expect(DeviceWebScreen.directionOf('هل تريد إعادة التشغيل؟'), TextDirection.rtl);
      expect(DeviceWebScreen.directionOf('123 ...', fallback: TextDirection.ltr), TextDirection.ltr);
      expect(DeviceWebScreen.directionOf(''), TextDirection.rtl);
    });
  });

  group('النقر على العنوان', () {
    testWidgets('يفتح صفحة الجهاز داخل التطبيق باسمه وعنوانه — لا المتصفح', (t) async {
      final e = await openPage(t);
      expect(e.calls, ['open http://192.168.88.1']);
      expect(opened, isEmpty);
      expect(find.text('سكتر البرج'), findsOneWidget);
      expect(find.text('192.168.88.1'), findsWidgets);
      expect(find.byKey(const ValueKey('device-web-host')), findsOneWidget);
      expect(find.byKey(const ValueKey('device-web-progress')), findsOneWidget);
    });

    testWidgets('بلا اسم ⇒ العنوان نفسه عنوانٌ للشريط، والمنفذ يبقى', (t) async {
      final e = await openPage(t, ip: '10.0.0.5:8080', title: null);
      expect(e.calls, ['open http://10.0.0.5:8080']);
      final title = t.widget<Text>(find.byKey(const ValueKey('device-web-title')));
      expect(title.data, '10.0.0.5:8080');
      expect(title.textDirection, TextDirection.ltr);
    });

    testWidgets('ويندوز (بلا WebView) ⇒ المتصفح كما كان، والتلميح «فتح بالمتصفح»', (t) async {
      DeviceWebScreen.debugSupported = false;
      await pumpLink(t, const DeviceIpLink('192.168.88.1', title: 'سكتر'));
      expect(find.byTooltip('فتح بالمتصفح'), findsOneWidget);
      await t.tap(find.text('192.168.88.1'));
      await t.pump();
      expect(opened.map((u) => '$u'), ['http://192.168.88.1']);
      expect(find.byType(DeviceWebScreen), findsNothing);
    });

    testWidgets('inApp: false ⇒ المتصفح ولو أمكنت الصفحة', (t) async {
      await pumpLink(t, const DeviceIpLink('10.1.2.3', inApp: false));
      expect(find.byTooltip('فتح بالمتصفح'), findsOneWidget);
      await t.tap(find.text('10.1.2.3'));
      await t.pump();
      expect(opened.map((u) => '$u'), ['http://10.1.2.3']);
      expect(engine, isNull);
    });

    testWidgets('التلميح «فتح صفحة الجهاز»، والضغط المطوّل ينسخ ولا يفتح', (t) async {
      await pumpLink(t, const DeviceIpLink('172.16.0.1', title: 'سويج'));
      expect(find.byTooltip('فتح صفحة الجهاز'), findsOneWidget);
      await t.longPress(find.text('172.16.0.1'));
      await t.pump(const Duration(seconds: 1));
      expect(engine, isNull);
      expect(opened, isEmpty);
      await t.pump(const Duration(seconds: 4));
    });
  });

  group('الصفحة', () {
    testWidgets('التحميل: الشريط يتقدّم ثمّ يختفي، والعنوان يتبع الصفحة (المضيف ثمّ المسار)', (t) async {
      final e = await openPage(t);
      e.cb.onStarted('http://192.168.88.1/webfig/');
      e.cb.onProgress(40);
      await t.pump();
      final bar = t.widget<LinearProgressIndicator>(find.byKey(const ValueKey('device-web-progress')));
      expect(bar.value, closeTo(0.4, 1e-9));
      e.cb.onFinished('http://192.168.88.1/webfig/#Interfaces');
      await t.pump();
      expect(find.byKey(const ValueKey('device-web-progress')), findsNothing);
      expect(t.widget<Text>(find.byKey(const ValueKey('device-web-host'))).data, '192.168.88.1');
      expect(t.widget<Text>(find.byKey(const ValueKey('device-web-path'))).data, '/webfig/#Interfaces');
      expect(find.byIcon(LucideIcons.globe300), findsOneWidget, reason: 'http عاديّ: لا قفل ولا تحذير');
    });

    testWidgets('شهادة الجهاز غير موثّقة على عنوانٍ محلّيّ ⇒ يكمل بلا سؤال، و«شهادة غير موثّقة» بالشريط', (t) async {
      final e = await openPage(t);
      e.cb.onStarted('https://192.168.88.1/');
      await t.pump();
      expect(find.byIcon(LucideIcons.lock300), findsOneWidget);
      expect(await e.cb.onCertificate(), isTrue);
      await t.pump();
      expect(find.text('شهادة غير موثّقة'), findsOneWidget);
      expect(find.byIcon(LucideIcons.triangleAlert300), findsOneWidget);
      expect(find.text('شهادة الصفحة غير موثّقة'), findsNothing, reason: 'لا ورقة سؤال للمحلّيّ');
      expect(await e.cb.onCertificate(), isTrue, reason: 'القرار يبقى للصفحة');
    });

    testWidgets('عنوانٌ عامّ ⇒ يسأل أوّلاً؛ «رجوع» يرفض ويبقى الرفض، ولا تحذير بالشريط', (t) async {
      final e = await openPage(t, ip: '185.10.10.10');
      final answer = e.cb.onCertificate();
      await sheetIn(t);
      expect(find.text('شهادة الصفحة غير موثّقة'), findsOneWidget);
      await t.tap(find.text('رجوع'));
      await sheetIn(t);
      expect(await answer, isFalse);
      expect(await e.cb.onCertificate(), isFalse);
      expect(find.text('شهادة غير موثّقة'), findsNothing);
    });

    testWidgets('عنوانٌ عامّ ⇒ «أكمل» يقبل ويظهر التحذير', (t) async {
      final e = await openPage(t, ip: '185.10.10.10');
      final answer = e.cb.onCertificate();
      await sheetIn(t);
      await t.tap(find.text('أكمل'));
      await sheetIn(t);
      expect(await answer, isTrue);
      expect(find.text('شهادة غير موثّقة'), findsOneWidget);
    });

    testWidgets('الجهاز ما ردّ ⇒ رسالةٌ وزرّان: «افتح بالمتصفح» على الصفحة، و«إعادة المحاولة» من أوّلها', (t) async {
      final e = await openPage(t);
      e.cb.onFailed(DeviceWebFailure.unreachable);
      await t.pump();
      expect(find.text('الجهاز ما ردّ'), findsOneWidget);
      expect(find.byKey(const ValueKey('device-web-progress')), findsNothing);
      await t.tap(find.byKey(const ValueKey('device-web-failed-browser')));
      await t.pump();
      expect(opened.map((u) => '$u'), ['http://192.168.88.1']);
      await t.tap(find.byKey(const ValueKey('device-web-retry')));
      await t.pump();
      expect(e.calls, ['open http://192.168.88.1', 'open http://192.168.88.1']);
      expect(find.text('الجهاز ما ردّ'), findsNothing);
    });

    testWidgets('الاتّصال الآمن المرفوض وتوقّف الصفحة لكلٍّ رسالته', (t) async {
      final e = await openPage(t);
      e.cb.onFailed(DeviceWebFailure.secure);
      await t.pump();
      expect(find.text('تعذّر الاتّصال الآمن بالجهاز'), findsOneWidget);
      e.cb.onFailed(DeviceWebFailure.stopped);
      await t.pump();
      expect(find.text('توقّفت الصفحة'), findsOneWidget);
    });

    testWidgets('«تحديث» يعيد الصفحة الحاليّة، و«افتح بالمتصفح» يفتحها هي بالمتصفح', (t) async {
      final e = await openPage(t);
      e.cb.onFinished('http://192.168.88.1/webfig/#Interfaces');
      await t.pump();
      await t.tap(find.byKey(const ValueKey('device-web-refresh')));
      await t.pump();
      expect(e.calls.last, 'reload');
      await t.tap(find.byKey(const ValueKey('device-web-browser')));
      await t.pump();
      expect(opened.map((u) => '$u'), ['http://192.168.88.1/webfig/#Interfaces']);
    });

    testWidgets('نسخ العنوان من الشريط', (t) async {
      String? copied;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await openPage(t);
      await t.tap(find.byKey(const ValueKey('device-web-copy')));
      await t.pump();
      expect(copied, '192.168.88.1');
      await t.pump(const Duration(seconds: 3));
    });

    testWidgets('دخول HTTP: يُرسل ما كُتب، والطلب الثاني «غير صحيحة»، و«إلغاء» لا شيء', (t) async {
      final e = await openPage(t);
      final first = e.cb.onLogin('192.168.88.1', 'RouterOS');
      await sheetIn(t);
      expect(find.text('الجهاز يطلب الدخول'), findsOneWidget);
      expect(find.byKey(const ValueKey('device-web-login-wrong')), findsNothing);
      await t.enterText(find.byKey(const ValueKey('device-web-login-user')), 'admin');
      await t.enterText(find.byKey(const ValueKey('device-web-login-pass')), 's3cret');
      await t.tap(find.text('دخول'));
      await sheetIn(t);
      expect(await first, (user: 'admin', password: 's3cret'));

      final second = e.cb.onLogin('192.168.88.1', 'RouterOS');
      await sheetIn(t);
      expect(find.byKey(const ValueKey('device-web-login-wrong')), findsOneWidget);
      await t.tap(find.text('إلغاء'));
      await sheetIn(t);
      expect(await second, isNull);

      // صفحةٌ اكتملت ⇒ الطلب التالي لا يُقال عنه «غير صحيحة»
      e.cb.onFinished('http://192.168.88.1/');
      final third = e.cb.onLogin('192.168.88.1', null);
      await sheetIn(t);
      expect(find.byKey(const ValueKey('device-web-login-wrong')), findsNothing);
      await t.tap(find.text('إلغاء'));
      await sheetIn(t);
      expect(await third, isNull);
    });

    testWidgets('رسائل الصفحة: confirm بنصّها من اليسار — «موافق» نعم و«إلغاء» لا؛ alert بـ«حسناً»', (t) async {
      final e = await openPage(t);
      final yes = e.cb.onConfirm('Are you sure you want to reboot?');
      await sheetIn(t);
      expect(find.text('الجهاز يسأل'), findsOneWidget);
      final msg = t.widget<Text>(find.byKey(const ValueKey('device-web-message')));
      expect(msg.data, 'Are you sure you want to reboot?');
      expect(msg.textDirection, TextDirection.ltr);
      await t.tap(find.text('موافق'));
      await sheetIn(t);
      expect(await yes, isTrue);

      final no = e.cb.onConfirm('Reset configuration?');
      await sheetIn(t);
      await t.tap(find.text('إلغاء'));
      await sheetIn(t);
      expect(await no, isFalse);

      final alert = e.cb.onAlert('تم الحفظ');
      await sheetIn(t);
      expect(find.text('رسالة من الجهاز'), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('device-web-message'))).textDirection, TextDirection.rtl);
      await t.tap(find.text('حسناً'));
      await sheetIn(t);
      await alert;
    });

    testWidgets('prompt: النصّ الافتراضيّ ويرجع ما كُتب', (t) async {
      final e = await openPage(t);
      final answer = e.cb.onPrompt('Identity', 'sector-1');
      await sheetIn(t);
      expect(find.text('sector-1'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('device-web-prompt')), 'sector-2');
      await t.tap(find.text('موافق'));
      await sheetIn(t);
      expect(await answer, 'sector-2');
    });

    testWidgets('رجوع النظام يرجع داخل الصفحة ما دام لها سجلّ، ثمّ يغلقها', (t) async {
      final e = await openPage(t);
      e.back = true;
      e.cb.onFinished('http://192.168.88.1/webfig/#Wireless');
      await t.pump();
      await t.pump();
      await t.binding.handlePopRoute();
      await t.pump();
      await t.pump();
      expect(e.calls.last, 'back');
      expect(find.byType(DeviceWebScreen), findsOneWidget);
      e.cb.onUrl('http://192.168.88.1/webfig/');
      await t.pump();
      await t.pump();
      await t.binding.handlePopRoute();
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      expect(find.byType(DeviceWebScreen), findsNothing);
      expect(e.calls.where((c) => c == 'back').length, 1);
    });

    testWidgets('«✕» يغلق الصفحة ولو كان لها سجلّ', (t) async {
      final e = await openPage(t);
      e.back = true;
      e.cb.onFinished('http://192.168.88.1/x');
      await t.pump();
      await t.pump();
      await t.tap(find.byKey(const ValueKey('device-web-close')));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      expect(find.byType(DeviceWebScreen), findsNothing);
      expect(e.calls.where((c) => c == 'back'), isEmpty);
    });
  });

  // المالك ١١ ديسمبر: «من يفتح نافذه القوائم مجاي نكدر ننتقل بيها … نريد نختار سكتر بالوايرلس ونضغط سكليت وهاي الامور مياخذ اي حدث».
  group('النوافذ — ما تفتحه الصفحة يظهر فوقها مربوطاً بها', () {
    Future<_Engine> popup(WidgetTester t, _Engine page, {String url = 'http://192.168.88.1/survey.cgi'}) async {
      expect(page.cb.onWindow, isNotNull, reason: 'الصفحة تقبل النوافذ');
      _Engine? child;
      expect(page.cb.onWindow!((cb) => child = _Engine(cb), url), isTrue);
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      expect(child, isNotNull, reason: 'متصفّح النافذة بُني');
      return child!;
    }

    testWidgets('«Select…» ⇒ نافذةٌ فوق الصفحة باسمها وعنوانها؛ window.close() بعد الاختيار يغلقها والصفحة باقية', (t) async {
      final e = await openPage(t);
      final w = await popup(t, e);
      expect(find.byKey(const ValueKey('device-web-popup')), findsOneWidget);
      expect(w.calls, isEmpty, reason: 'النظام يحمّل طلب النافذة بنفسه في متصفّحها المربوط — لا open');
      expect(find.text('نافذة من الجهاز'), findsOneWidget, reason: 'قبل أن تقول اسمها');
      w.cb.onStarted('http://192.168.88.1/survey.cgi');
      w.cb.onProgress(40);
      w.cb.onTitle!('Site Survey');
      await t.pump();
      expect(find.text('Site Survey'), findsOneWidget);
      expect(find.byKey(const ValueKey('device-web-popup-progress')), findsOneWidget);
      w.cb.onFinished('http://192.168.88.1/survey.cgi');
      await t.pump();
      expect(find.byKey(const ValueKey('device-web-popup-progress')), findsNothing);
      w.cb.onClose!();
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const ValueKey('device-web-popup')), findsNothing);
      expect(find.byType(DeviceWebScreen), findsOneWidget, reason: 'الصفحة تحتها كما هي');
      expect(e.calls.where((c) => c.startsWith('open')), hasLength(1), reason: 'لا تحميل من جديد');
    });

    testWidgets('«✕» يغلق النافذة وحدها؛ ونافذةٌ من النافذة تظهر فوقها', (t) async {
      final e = await openPage(t);
      final w = await popup(t, e);
      final w2 = await popup(t, w, url: 'http://192.168.88.1/scan.cgi');
      expect(find.byKey(const ValueKey('device-web-popup'), skipOffstage: false), findsNWidgets(2),
          reason: 'الأولى تحت الثانية');
      w2.cb.onClose!();
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const ValueKey('device-web-popup')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('device-web-popup-close')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const ValueKey('device-web-popup')), findsNothing);
      expect(find.byType(DeviceWebScreen), findsOneWidget);
      w.cb.onClose!(); // متأخّرٌ بعد الإغلاق ⇒ لا شيء (لا تُغلق الصفحة تحتها)
      await t.pump();
      expect(find.byType(DeviceWebScreen), findsOneWidget);
    });

    testWidgets('رسائل النافذة بأوراق التطبيق، وشهادتها بقرار الصفحة نفسه (لا سؤال ثانٍ)', (t) async {
      final e = await openPage(t, ip: '185.10.10.10');
      final first = e.cb.onCertificate();
      await sheetIn(t);
      await t.tap(find.text('أكمل'));
      await sheetIn(t);
      expect(await first, isTrue);
      final w = await popup(t, e, url: 'https://185.10.10.10/survey.cgi');
      expect(await w.cb.onCertificate(), isTrue);
      await t.pump();
      expect(find.text('شهادة الصفحة غير موثّقة'), findsNothing, reason: 'قرار الصفحة نفسه');
      final yes = w.cb.onConfirm('Select this AP?');
      await sheetIn(t);
      expect(find.text('الجهاز يسأل'), findsOneWidget);
      await t.tap(find.text('موافق'));
      await sheetIn(t);
      expect(await yes, isTrue);
      expect(find.byKey(const ValueKey('device-web-popup')), findsOneWidget, reason: 'الورقة أُغلقت لا النافذة');
    });

    testWidgets('window.close() وفوق النافذة ورقة ⇒ تُغلق النافذة وحدها والورقة تبقى بجوابها', (t) async {
      final e = await openPage(t);
      final w = await popup(t, e);
      final ask = w.cb.onConfirm('Apply?');
      await sheetIn(t);
      expect(find.text('الجهاز يسأل'), findsOneWidget);
      w.cb.onClose!();
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const ValueKey('device-web-popup')), findsNothing);
      expect(find.text('الجهاز يسأل'), findsOneWidget, reason: 'الورقة لم تُغلق بدلها');
      await t.tap(find.text('إلغاء'));
      await sheetIn(t);
      expect(await ask, isFalse);
      expect(find.byType(DeviceWebScreen), findsOneWidget);
    });

    testWidgets('عطل النافذة برسالته و«إعادة المحاولة» من عنوانها — بلا «افتح بالمتصفح»', (t) async {
      final e = await openPage(t);
      final w = await popup(t, e);
      w.cb.onStarted('http://192.168.88.1/survey.cgi');
      w.cb.onFailed(DeviceWebFailure.unreachable);
      await t.pump();
      expect(find.text('الجهاز ما ردّ'), findsOneWidget);
      expect(find.text('افتح بالمتصفح'), findsNothing);
      await t.tap(find.text('إعادة المحاولة'));
      await t.pump();
      expect(w.calls, ['open http://192.168.88.1/survey.cgi']);
    });
  });

  group('الشكل — لا نصّ يُقصّ ولا يفيض (320–430 × خطّ 100٪/120٪، فاتح وداكن)', () {
    const name = 'سكتر البرج الرئيسي — الحسينية الشمالي';
    const longUrl = 'https://192.168.100.254:8443/webfig/#Interfaces.Interface.1.Ethernet.Overview';

    /// المضيف كاملاً داخل سطر العنوان بين الأيقونة وزرّ النسخ (يُختصر المسار وحده؛ يصغر المضيف قليلاً إن لم يسعه وحده).
    void hostFits(WidgetTester t, String host, double screenW) {
      final f = find.byKey(const ValueKey('device-web-host'));
      expect(t.widget<Text>(f).data, host);
      final p = t.renderObject<RenderParagraph>(f);
      expect(p.didExceedMaxLines, isFalse, reason: 'المضيف قُصّ');
      final r = t.getRect(f);
      final copy = t.getRect(find.byKey(const ValueKey('device-web-copy')));
      expect(r.width / p.size.width, greaterThanOrEqualTo(0.85), reason: 'المضيف صغر كثيراً');
      expect(r.left, greaterThanOrEqualTo(copy.right - 0.5), reason: 'المضيف تحت زرّ النسخ');
      expect(r.right, lessThanOrEqualTo(screenW), reason: 'المضيف خارج الشاشة');
    }

    for (final d in [_narrow, _narrowDark, _mid, _midDark, phone, phoneDark]) {
      for (final s in [1.0, 1.2]) {
        testWidgets('${d.size.width.toInt()}${d.dark ? ' داكن' : ''} × $s', (t) async {
          await scale(t, s);
          final e = await openPage(t, d: d, ip: '192.168.100.254', title: name);
          final title = t.renderObject<RenderParagraph>(find.byKey(const ValueKey('device-web-title')));
          expect(title.didExceedMaxLines, isFalse, reason: 'اسم الجهاز قُصّ');
          e.cb.onStarted(longUrl);
          expect(await e.cb.onCertificate(), isTrue);
          await t.pump();
          hostFits(t, '192.168.100.254:8443', d.size.width);
          expect(find.text('شهادة غير موثّقة'), findsOneWidget);
          await _shot(t, 'page_${d.size.width.toInt()}_${d.dark ? 'dark' : 'light'}_$s');
          e.cb.onFailed(DeviceWebFailure.unreachable);
          await t.pump();
          for (final k in ['device-web-retry', 'device-web-failed-browser']) {
            final r = t.getRect(find.byKey(ValueKey(k)));
            expect(r.left >= 0 && r.right <= d.size.width, isTrue, reason: '$k خارج الشاشة');
          }
          await _shot(t, 'failed_${d.size.width.toInt()}_${d.dark ? 'dark' : 'light'}_$s');
          expect(t.takeException(), isNull);
        });
      }
    }

    for (final d in [_narrow, _narrowDark, phone]) {
      testWidgets('النافذة على ${d.size.width.toInt()}${d.dark ? ' داكن' : ''} × 1.2: اسمها الطويل والمضيف والأزرار داخل الشاشة', (t) async {
        await scale(t, 1.2);
        final e = await openPage(t, d: d, ip: '192.168.100.254', title: name);
        _Engine? w;
        expect(e.cb.onWindow!((cb) => w = _Engine(cb), 'https://192.168.100.254:8443/survey.cgi'), isTrue);
        await t.pump();
        await t.pump(const Duration(milliseconds: 600));
        w!.cb.onStarted('https://192.168.100.254:8443/survey.cgi?iface=ath0&scan=1');
        w!.cb.onTitle!('Site Survey — Wireless Stations (5 GHz, 40 MHz)');
        w!.cb.onProgress(35);
        await t.pump();
        final title = t.renderObject<RenderParagraph>(find.byKey(const ValueKey('device-web-title')));
        expect(title.didExceedMaxLines, isFalse, reason: 'اسم النافذة قُصّ');
        hostFits(t, '192.168.100.254:8443', d.size.width);
        for (final k in ['device-web-popup-close', 'device-web-popup-refresh']) {
          final r = t.getRect(find.byKey(ValueKey(k)));
          expect(r.left >= 0 && r.right <= d.size.width, isTrue, reason: '$k خارج الشاشة');
        }
        await _shot(t, 'popup_${d.size.width.toInt()}_${d.dark ? 'dark' : 'light'}');
        expect(t.takeException(), isNull);
      });
    }

    for (final d in [_narrow, _narrowDark]) {
      testWidgets('الأوراق على ${d.size.width.toInt()}${d.dark ? ' داكن' : ''} × 1.2: الدخول والسؤال برسالةٍ طويلة', (t) async {
        await scale(t, 1.2);
        final e = await openPage(t, d: d, title: name);
        final login = e.cb.onLogin('192.168.88.1', 'RouterOS Web Management');
        await sheetIn(t);
        await _shot(t, 'login_${d.dark ? 'dark' : 'light'}');
        await t.tap(find.text('إلغاء'));
        await sheetIn(t);
        expect(await login, isNull);
        final ask = e.cb.onConfirm(
            'Router will be rebooted and all unsaved changes will be lost. Are you sure you want to continue?');
        await sheetIn(t);
        await _shot(t, 'confirm_${d.dark ? 'dark' : 'light'}');
        await t.tap(find.text('موافق'));
        await sheetIn(t);
        expect(await ask, isTrue);
        expect(t.takeException(), isNull);
      });
    }
  });
}
