import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_config_api.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_ip_link.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// المالك ٧ ديسمبر: «اي خليه داخل التطبيق هم بجدول المشتركين والكارت» — عنوانا الكارت (الجلسة والمثبَّت) يفتحان صفحة الجهاز
/// داخل التطبيق باسم المشترك، لا المتصفح؛ وويندوز (بلا WebView) يبقى على المتصفح، والضغط المطوّل ينسخ كما كان.
class _Engine implements DeviceWebEngine {
  _Engine(this.cb);

  final DeviceWebCallbacks cb;
  final opened = <String>[];

  @override
  Widget view(BuildContext context) => const SizedBox.expand();

  @override
  Future<void> open(Uri url) async => opened.add('$url');

  @override
  Future<void> reload() async {}

  @override
  Future<bool> canGoBack() async => false;

  @override
  Future<void> goBack() async {}

  @override
  Future<Object?> runScript(String js) async => 'none';
}

String _inDays(int d) {
  final t = DateTime.now().add(Duration(days: d));
  String two(int x) => x.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} 14:30:00';
}

Subscriber _sub() => Subscriber.fromJson({
      'idx': '7',
      'username': 'user7',
      'firstname': 'اثير',
      'lastname': 'الركابي',
      'phone': '9647765670141',
      'profile_name': '3--Standard',
      'profile_id': 7,
      'expiration': _inDays(20),
      'online_status': 1,
      'enabled': 1,
      'notes': '0',
      'parent_username': 'admin@popq',
      'package_price': 45000,
      'ip': '10.20.30.40',
      'session_time': 3600,
      'static_ip': '10.99.0.7',
    });

void main() {
  setUpAll(simSetUpAll);

  final launched = <String>[];
  _Engine? engine;

  setUp(() async {
    await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'myservices'});
    SubscribersApi.clearAllCaches();
    DeviceConfigApi.clearAllCaches();
    await DeviceProbeApi.clearAllCaches();
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
    launched.clear();
    engine = null;
    DeviceIpLink.launcher = (u) async {
      launched.add('$u');
      return true;
    };
    DeviceWebScreen.debugSupported = true;
    DeviceWebScreen.debugEngineFactory = (cb) => engine = _Engine(cb);
  });

  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
    DeviceWebScreen.debugSupported = null;
    DeviceWebScreen.debugEngineFactory = null;
  });

  Future<void> open(WidgetTester t) async {
    await pumpSim(t, const SimVariant(390, dark: false), home: (_) => SubscriberDetailScreen(sub: _sub()), settle: false);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  }

  Future<void> tapIp(WidgetTester t, String ip) async {
    final f = find.text(ip).hitTestable();
    await t.scrollUntilVisible(find.text(ip), 120, scrollable: find.byType(Scrollable).first);
    await t.pump();
    await t.tap(f.first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
  }

  testWidgets('عنوان الجلسة بالكارت ⇒ صفحة الجهاز داخل التطبيق باسم المشترك، لا المتصفح', (t) async {
    await open(t);
    await tapIp(t, '10.20.30.40');
    expect(find.byType(DeviceWebScreen), findsOneWidget);
    expect(engine!.opened, ['http://10.20.30.40']);
    expect(launched, isEmpty);
    expect(t.widget<Text>(find.byKey(const ValueKey('device-web-title'))).data, 'اثير الركابي');
    await t.tap(find.byKey(const ValueKey('device-web-close')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(DeviceWebScreen), findsNothing);
    await close(t);
  });

  testWidgets('العنوان المثبَّت بالكارت ⇒ صفحته داخل التطبيق', (t) async {
    await open(t);
    await tapIp(t, '10.99.0.7');
    expect(find.byType(DeviceWebScreen), findsOneWidget);
    expect(engine!.opened, ['http://10.99.0.7']);
    expect(launched, isEmpty);
    await close(t);
  });

  testWidgets('ويندوز (بلا WebView) ⇒ المتصفح كما كان', (t) async {
    DeviceWebScreen.debugSupported = false;
    await open(t);
    await tapIp(t, '10.20.30.40');
    expect(find.byType(DeviceWebScreen), findsNothing);
    expect(engine, isNull);
    expect(launched, ['http://10.20.30.40']);
    await close(t);
  });
}
