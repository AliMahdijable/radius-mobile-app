import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_config_api.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_inapp.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_logins.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_ip_link.dart';

import 'visual_perm/visual_perm_harness.dart';

/// صفحة الجهاز تستلم لمسها من أوّل حركة (١٣ ديسمبر — المالك: «فتح صفحه متصفح داخل التطبيق … سكرول مايعمل حتى سحب وافلات
/// بلاماوس ميعمل»): متصفّح النظام منظرٌ أصليّ لا يصله اللمس إلّا إذا تركته إيماءات فلاتر التي فوقه — لمسةٌ في الفراغ تُلغي التركيز
/// (main.dart، فوق كلّ الصفحات)، والسحب للرجوع من الحافّة. بلا [InAppDeviceWebEngine.pageGestures] كان السحب يُحبس عندها: أوّل
/// ١٨ نقطة في كلّ سحب، والسحب كلّه حتى رفع الإصبع إن بدأ من شريط الحافّة. المنظر هنا كما يبنيه تنفيذ أندرويد (سطحٌ بإيماءات
/// المعاملات نفسها)، وما يصل [_View.events] هو ما يصل الصفحة.
class _View extends PlatformViewController {
  final events = <PointerEvent>[];

  @override
  int get viewId => 7;

  @override
  Future<void> dispatchPointerEvent(PointerEvent event) async => events.add(event);

  @override
  Future<void> dispose() async {}

  @override
  Future<void> clearFocus() async {}
}

class _Platform extends InAppWebViewPlatform {
  final view = _View();
  final made = <PlatformInAppWebViewWidgetCreationParams>[];

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(PlatformInAppWebViewWidgetCreationParams params) {
    made.add(params);
    return _Widget(params, view);
  }
}

class _Widget extends PlatformInAppWebViewWidget {
  _Widget(super.params, this.view) : super.implementation();

  final _View view;

  @override
  Widget build(BuildContext context) => PlatformViewSurface(
        controller: view,
        gestureRecognizers: params.gestureRecognizers ?? const <Factory<OneSequenceGestureRecognizer>>{},
        hitTestBehavior: PlatformViewHitTestBehavior.opaque,
      );

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) => controller as T;

  @override
  void dispose() {}
}

void main() {
  setUpAll(visualSetUpAll);

  late _Platform platform;

  setUp(() {
    platform = _Platform();
    InAppWebViewPlatform.instance = platform;
    DeviceWebScreen.debugSupported = true;
    DeviceWebScreen.debugEngineFactory = InAppDeviceWebEngine.new;
    DeviceWebScreen.debugNeedsPipe = (_) async => false;
    // الصفحة تُفتح من عنوانها وحده ⇒ تسأل قسم الأجهزة و«بيانات الدخول»؛ هنا بلا خادم
    DeviceWebSavedLogins.debugDevices = (_) async => const [];
    DeviceProbeApi.debugAdminDefaults(AdminDeviceDefaults.empty);
  });

  tearDown(() {
    DeviceWebScreen.debugSupported = null;
    DeviceWebScreen.debugEngineFactory = null;
    DeviceWebScreen.debugNeedsPipe = null;
    DeviceWebSavedLogins.debugDevices = null;
    DeviceProbeApi.debugAdminDefaults(null);
  });

  /// صفحة الجهاز بالنقر على عنوانه، داخل تطبيقٍ بأغلفة main.dart: اللمس في الفراغ يُلغي التركيز، والسحب للرجوع (ثيم الاختبار).
  Future<Rect> openPage(WidgetTester t) async {
    await pumpVisual(
      t,
      phone,
      wrap: (child) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        child: child,
      ),
      home: (_) => const Scaffold(body: Center(child: DeviceIpLink('192.168.88.1', title: 'سكتر البرج'))),
    );
    await settle(t, seconds: 1);
    await t.tap(find.text('192.168.88.1'));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(DeviceWebScreen), findsOneWidget);
    expect(find.byType(PlatformViewSurface), findsOneWidget);
    return t.getRect(find.byType(PlatformViewSurface));
  }

  /// سحبٌ رأسيّ بطيء من [from]: ما وصل الصفحة بعد أوّل ٦ نقاط، وبعد ٣٠، وبعد رفع الإصبع.
  Future<(int, int, int)> drag(WidgetTester t, Offset from) async {
    final events = platform.view.events..clear();
    int moves() => events.whereType<PointerMoveEvent>().length;
    final g = await t.startGesture(from);
    await t.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 3; i++) {
      await g.moveBy(const Offset(0, -2));
      await t.pump(const Duration(milliseconds: 16));
    }
    final early = moves();
    for (var i = 0; i < 12; i++) {
      await g.moveBy(const Offset(0, -2));
      await t.pump(const Duration(milliseconds: 16));
    }
    final mid = moves();
    await g.up();
    await t.pump(const Duration(milliseconds: 16));
    return (early, mid, moves());
  }

  testWidgets('المتصفّح يأخذ اللمس كلّه: إيماءات الصفحة تُعطى له قبل أيّ إيماءةٍ لفلاتر', (t) async {
    await openPage(t);
    final g = platform.made.single.gestureRecognizers;
    expect(g, isNotNull);
    expect(g!.map((f) => f.constructor()).whereType<EagerGestureRecognizer>(), hasLength(1));
    expect(identical(g, InAppDeviceWebEngine.pageGestures), isTrue);
  });

  testWidgets('سحبٌ وسط الصفحة يصلها من أوّل حركة — لا تحبسه لمسة «إلغاء التركيز» حتى ١٨ نقطة', (t) async {
    final r = await openPage(t);
    final (early, mid, all) = await drag(t, r.center);
    expect(platform.view.events.first, isA<PointerDownEvent>());
    expect(early, 3, reason: 'الحركات الثلاث الأولى (٦ نقاط) وصلت الصفحة وقتها');
    expect(mid, 15);
    expect(all, 15);
    expect(platform.view.events.last, isA<PointerUpEvent>());
  });

  testWidgets('سحبٌ رأسيّ من شريط حافّة الرجوع يمرّر الصفحة وقته — لا حتى رفع الإصبع', (t) async {
    final r = await openPage(t);
    // العربيّ: حافّة البداية يمين الشاشة (شريط السحب للرجوع ٢٠ نقطة)
    final (early, mid, all) = await drag(t, Offset(r.right - 8, r.center.dy));
    expect(early, 3);
    expect(mid, 15, reason: 'كان صفراً: السحب للرجوع يُبقي الساحة مفتوحة فيُحبس السحب كلّه حتى الرفع');
    expect(all, 15);
    expect(find.byType(DeviceWebScreen), findsOneWidget, reason: 'السحب الرأسيّ لا يغلق الصفحة');
  });

  testWidgets('النقر يصل الصفحة كما كان، ونوافذها (Select…) بالإيماءات نفسها', (t) async {
    final r = await openPage(t);
    platform.view.events.clear();
    await t.tapAt(r.center);
    await t.pump(const Duration(milliseconds: 50));
    expect(platform.view.events.whereType<PointerDownEvent>(), hasLength(1));
    expect(platform.view.events.whereType<PointerUpEvent>(), hasLength(1));
    // نافذةٌ تفتحها الصفحة: متصفّحٌ بـwindowId — الإيماءات نفسها
    final popup = InAppDeviceWebEngine(
      DeviceWebCallbacks(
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
      ),
      windowId: 3,
    );
    await t.pumpWidget(Directionality(textDirection: TextDirection.rtl, child: Builder(builder: popup.view)));
    final made = platform.made.last;
    expect(made.windowId, 3);
    expect(identical(made.gestureRecognizers, InAppDeviceWebEngine.pageGestures), isTrue);
  });
}
