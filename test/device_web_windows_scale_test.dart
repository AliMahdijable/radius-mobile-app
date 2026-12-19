import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/core/platform/app_platform.dart';
import 'package:rad_mysvcs/core/platform/desk_ui_scale.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_logins.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_ip_link.dart';
import 'package:webview_windows/webview_windows.dart';

import 'visual_perm/visual_perm_harness.dart';

/// صفحة الجهاز على ويندوز وحجم الواجهة (١٩ ديسمبر — المالك: «في وضع الحاسوب عند فتح ايبي مشترك او جهاز الدقة تكون جدا
/// رديئة»): الحاسبة تصغّر الواجهة كلّها أو تكبّرها ([DeskUiScaleScope] — تلقائيّاً ٨٠–٩٥٪ على أغلب المحمولة)، والمتصفّح
/// (WebView2) صورةٌ يرسمها بمقاس منظره × كثافة الشاشة. كان المنظر بوحدات الواجهة المصغَّرة فتأتي الصورة أكبر من مكانها
/// ويصغّرها التحويل بلا تنعيم (أقرب نقطة) — حروفٌ متكسّرة. الآن تُبنى بمقاسها على الشاشة كما في الماك ([DeviceWebScreen.unscaleNative]).
///
/// هنا المتصفّح الحقيقيّ (`third_party/webview_windows` بقناةٍ وهميّة كاختبار العجلة) داخل صفحة الجهاز الحقيقيّة، مفتوحةً من
/// عنوانها، تحت [DeskUiScaleScope] الحقيقيّ كما في main.dart: ما يُرسَل للمتصفّح (المقاس والكثافة وموضع المؤشّر) يُقارَن
/// بمكان الصورة على الشاشة.
class _WinEngine implements DeviceWebEngine {
  _WinEngine(this.cb, this.c);

  final DeviceWebCallbacks cb;
  final WebviewController c;

  // كـWindowsDeviceWebEngine.view: المتصفّح حين يُهيّأ
  @override
  Widget view(BuildContext context) => ValueListenableBuilder<WebviewValue>(
        valueListenable: c,
        builder: (context, v, _) => v.isInitialized ? Webview(c) : const SizedBox.expand(),
      );

  @override
  Future<void> open(Uri url) async {}

  @override
  Future<void> reload() async {}

  @override
  Future<bool> canGoBack() async => false;

  @override
  Future<void> goBack() async {}

  @override
  Future<Object?> runScript(String js) async => null;
}

/// حاسبةٌ محمولة 1280×720 منطقيّاً (1920×1080 بتكبير ويندوز ١٥٠٪ ⇒ حجم الواجهة التلقائيّ ٨٠٪). الكثافة 3 لا 1.5: المتصفّح يقرأ
/// كثافة المحرّك مباشرةً (`window.devicePixelRatio` في webview.dart)، وهي تحت flutter_tester ‏3 مهما قيل لـ`tester.view` — فتُطابَق.
const _laptop = VisualDevice('_laptop', Size(1280, 720), 3);

void main() {
  setUpAll(visualSetUpAll);
  TestWidgetsFlutterBinding.ensureInitialized();
  const plugin = MethodChannel('io.jns.webview.win');
  const view = MethodChannel('io.jns.webview.win/5');
  const events = EventChannel('io.jns.webview.win/5/events');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(plugin, (call) async => call.method == 'initialize' ? {'textureId': 5} : null);
    m.setMockMethodCallHandler(view, (call) async {
      calls.add(call);
      return null;
    });
    m.setMockStreamHandler(events, MockStreamHandler.inline(onListen: (_, __) {}));
    DeviceIpLink.launcher = (u) async => true;
    DeviceWebScreen.debugSupported = true;
    AppPlatform.debugIsDesktop = true;
  });

  tearDown(() async {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(plugin, null);
    m.setMockMethodCallHandler(view, null);
    m.setMockStreamHandler(events, null);
    DeviceWebScreen.debugSupported = null;
    DeviceWebScreen.debugEngineFactory = null;
    DeviceWebScreen.debugUnscaleNative = null;
    AppPlatform.debugIsDesktop = null;
    DeskUiScale.choice.value = null;
    DeskUiScale.current = 1;
    await DeviceProbeApi.clearAllCaches();
  });

  /// يفتح صفحة الجهاز من عنوانه بحجم واجهةٍ [s] — والمتصفّح الحقيقيّ مهيّأ. يرجع مكان المتصفّح على الشاشة ومقاسه بوحداته.
  Future<({Rect onScreen, Size own})> openAt(WidgetTester t, double s) async {
    final c = WebviewController();
    await c.initialize();
    DeviceWebScreen.debugEngineFactory = (cb) => _WinEngine(cb, c);
    DeskUiScale.choice.value = s;
    await pumpVisual(
      t,
      _laptop,
      wrap: (child) => DeskUiScaleScope(child: child),
      home: (_) => Scaffold(
        body: Center(
          child: DeviceIpLink('192.168.88.1', title: 'سكتر البرج', logins: () async => const <DeviceWebSaved>[]),
        ),
      ),
    );
    await settle(t, seconds: 1);
    expect(DeskUiScale.current, s, reason: 'الواجهة بالحجم المطلوب (DeskUiScaleScope الحقيقيّ)');
    await t.tap(find.text('192.168.88.1'));
    await t.pump();
    await settle(t, seconds: 1);
    expect(find.byType(DeviceWebScreen), findsOneWidget);
    final web = find.byType(Webview);
    expect(web, findsOneWidget);
    return (onScreen: t.getRect(web), own: t.renderObject<RenderBox>(web).size);
  }

  /// آخر مقاسٍ أُرسل للمتصفّح: [العرض، الارتفاع، الكثافة] — الصورة = العرض × الكثافة نقطةً حقيقيّة.
  List<double> lastSize() =>
      (calls.lastWhere((c) => c.method == 'setSize').arguments as List).map((v) => (v as num).toDouble()).toList();

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump();
  }

  group('ويندوز: صورة صفحة الجهاز بنقاط الشاشة نفسها مهما كان حجم الواجهة', () {
    test('الحاسبة (ماك وويندوز) تُبنى الصفحة بمقاسها على الشاشة، والهاتف كما كان', () {
      DeviceWebScreen.debugUnscaleNative = null;
      AppPlatform.debugIsDesktop = true;
      expect(DeviceWebScreen.unscaleNative, isTrue);
      AppPlatform.debugIsDesktop = false;
      expect(DeviceWebScreen.unscaleNative, isFalse, reason: 'بلا DeskUiScale لا شيء يُعكس');
    });

    for (final s in const [0.8, 0.95, 1.25]) {
      testWidgets('حجم ${(s * 100).round()}٪ ⇒ لا تحويل على الصورة، ومقاسها المرسَل = مكانها على الشاشة × الكثافة', (t) async {
        final r = await openAt(t, s);
        expect(find.byKey(const ValueKey('device-web-native-scale')), findsOneWidget);
        // لا تصغير ولا تكبير صافٍ بين المتصفّح والشاشة
        expect(r.onScreen.width / r.own.width, closeTo(1, 1e-6));
        expect(r.onScreen.height / r.own.height, closeTo(1, 1e-6));
        // ما يرسمه المتصفّح = نقاط مكانه على الشاشة بالضبط (المقاس المنطقيّ × كثافة الشاشة)
        final size = lastSize();
        expect(size[0], closeTo(r.onScreen.width, 0.01));
        expect(size[1], closeTo(r.onScreen.height, 0.01));
        expect(size[2], _laptop.dpr);
        // الصورة تملأ مكانها (مساحة الصفحة تحت شريطها) تماماً
        final body = t.getRect(find.descendant(of: find.byType(DeviceWebScreen), matching: find.byType(OverflowBox)));
        expect(r.onScreen.left, closeTo(body.left, 0.5));
        expect(r.onScreen.top, closeTo(body.top, 0.5));
        expect(r.onScreen.width, closeTo(body.width, 0.5));
        expect(r.onScreen.height, closeTo(body.height, 0.5));
        await close(t);
      });
    }

    testWidgets('المؤشّر والعجلة: الموضع المرسَل = موضعه على الشاشة داخل الصفحة (× الكثافة نقطةً حقيقيّة)', (t) async {
      final r = await openAt(t, 0.8);
      calls.clear();
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      final at = r.onScreen.topLeft + const Offset(300, 120);
      await t.sendEventToBinding(mouse.addPointer(location: at - const Offset(1, 1)));
      await t.sendEventToBinding(mouse.hover(at));
      await t.pump();
      final hover = calls.lastWhere((c) => c.method == 'setCursorPos').arguments as List;
      expect((hover[0] as num).toDouble(), closeTo(300, 0.01));
      expect((hover[1] as num).toDouble(), closeTo(120, 0.01));
      calls.clear();
      await t.sendEventToBinding(mouse.scroll(const Offset(0, 120)));
      await t.pump();
      final seq = calls.map((c) => c.method).where((m) => m == 'setCursorPos' || m == 'setScrollDelta').toList();
      expect(seq, ['setCursorPos', 'setScrollDelta']);
      final wheel = calls.firstWhere((c) => c.method == 'setCursorPos').arguments as List;
      expect((wheel[0] as num).toDouble(), closeTo(300, 0.01));
      expect((wheel[1] as num).toDouble(), closeTo(120, 0.01));
      await close(t);
    });

    testWidgets('تغيير الحجم والصفحة مفتوحة (١٠٠ ⇒ ٨٥ ⇒ ١٠٠ ⇒ ١٢٥٪): المتصفّح نفسه لا يُنشأ من جديد، وصورته تتبع مكانها', (t) async {
      // كان الغلاف يُترك عند ١٠٠٪ فيتغيّر شكل الشجرة عند عبوره: منظرٌ جديد — على الماك صفحةٌ سوداء بلا محتوى (قيس ١٩ ديسمبر)
      final r = await openAt(t, 1.0);
      expect(r.onScreen.width / r.own.width, closeTo(1, 1e-6));
      final first = t.state(find.byType(Webview));
      for (final s in const [0.85, 1.0, 1.25]) {
        calls.clear();
        DeskUiScale.choice.value = s;
        await t.pump();
        await settle(t, seconds: 2); // ومضة «حجم الواجهة» ثانيةٌ ونصف
        expect(DeskUiScale.current, s);
        expect(identical(t.state(find.byType(Webview)), first), isTrue, reason: 'المتصفّح نفسه عند ${(s * 100).round()}٪');
        final rect = t.getRect(find.byType(Webview));
        final own = t.renderObject<RenderBox>(find.byType(Webview)).size;
        expect(rect.width / own.width, closeTo(1, 1e-6));
        expect(calls.where((c) => c.method == 'setSize'), isNotEmpty, reason: 'مكانه على الشاشة تغيّر بتغيّر شريط الصفحة');
        final size = lastSize();
        expect(size[0], closeTo(rect.width, 0.01));
        expect(size[1], closeTo(rect.height, 0.01));
      }
      await close(t);
    });

    testWidgets('الضابط (ما كان قبل ١٩ ديسمبر): بلا العكس عند ٨٠٪ تأتي الصورة أكبر من مكانها بالرُّبع ثمّ تُصغَّر', (t) async {
      DeviceWebScreen.debugUnscaleNative = false;
      final r = await openAt(t, 0.8);
      expect(find.byKey(const ValueKey('device-web-native-scale')), findsNothing);
      expect(r.onScreen.width / r.own.width, closeTo(0.8, 1e-6), reason: 'تحويلٌ صافٍ ٨٠٪ على الصورة');
      final size = lastSize();
      expect(size[0], closeTo(r.onScreen.width / 0.8, 0.01), reason: 'صورةٌ بعرض 1.25 × مكانها');
      expect(size[2], _laptop.dpr);
      await close(t);
    });
  });
}
