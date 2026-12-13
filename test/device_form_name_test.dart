import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/device_identity.dart';
import 'package:rad_mysvcs/api/device_reach.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/network_device_form_sheet.dart';
import 'package:rad_mysvcs/services/device_read_health.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/theme/typography.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «إضافة جهاز» — اسم الجهاز من الجهاز (١٣ ديسمبر ٢٠٢٦، المالك: «اي سويها لإضافة جهاز هم» — كـ«اكتشاف أجهزة الشبكة»):
/// على الشيت الحقيقيّ وطلب الإضافة الحقيقيّ — بعد العنوان يُسأل الجهاز بلا دخول؛ و«إضافة» والاسم فارغ تسأله بالدخول ثمّ تحفظ؛
/// ما كتبه المستخدم لا يُمسّ؛ لا دخول أثناء كتابة كلمة السرّ؛ وبلا فيضانٍ من ٣٢٠ إلى ٤٨٠ بخطّ ١٫٢.
class _Api implements HttpClientAdapter {
  final posts = <Map<String, dynamic>>[];
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    Object data = {'success': true, 'data': []};
    if (o.method == 'POST' && o.uri.path == '/api/v2/admin/devices') {
      final b = (o.data is String ? jsonDecode(o.data as String) : o.data as Map).cast<String, dynamic>();
      posts.add(b);
      data = {
        'success': true,
        'data': {
          ...b,
          'id': 501,
          'admin_id': '2',
          'port': b['port'] ?? 80,
          'has_credentials': b['credentials'] == null ? 0 : 1,
          'created_at': '2026-12-13T15:00:00Z',
        },
      };
    }
    return ResponseBody.fromString(jsonEncode(data), 200, headers: {Headers.contentTypeHeader: ['application/json']});
  }

  @override
  void close({bool force = false}) {}
}

DeviceIdentity _custom(String name, {String? model, String brand = 'mikrotik', String? mac}) =>
    DeviceIdentity.fromReported(reported: name, model: model, brand: brand, mac: mac, viaSnmp: true, source: DeviceIdentitySource.snmp);

void main() {
  setUpAll(visualSetUpAll);

  final quick = <String>[];
  final logins = <LoginTarget>[];
  late Future<DeviceIdentity?> Function(String ip) quickReply;
  late Future<DeviceIdentity?> Function(LoginTarget t) loginReply;

  Future<_Api> open(WidgetTester t, {NetworkDevice? existing, double width = 390, double scale = 1.0, bool dark = false}) async {
    await visualSetUp(s1bSasOwner);
    final api = _Api();
    ApiClient.dio.httpClientAdapter = api;
    DeviceReadHealth.instance.debugReset();
    DeviceReach.resetForTest();
    NetworkDevicesApi.debugIcmpUsable = false;
    NetworkDevicesApi.debugService = (_) async => (status: 'online', responseMs: 5, packetLoss: 0.0);
    DeviceReach.debugConnect = (host, port, timeout) async => (port: port, reply: PortReply.silent, ms: null);
    quick.clear();
    logins.clear();
    quickReply = (_) async => null;
    loginReply = (_) async => null;
    DeviceIdentityProbe.debugQuick = (ip, brand) {
      quick.add(ip);
      return quickReply(ip);
    };
    DeviceIdentityProbe.debugLogin = (tg) {
      logins.add(tg);
      return loginReply(tg);
    };
    addTearDown(() async {
      DeviceIdentityProbe.debugQuick = null;
      DeviceIdentityProbe.debugLogin = null;
      NetworkDevicesApi.debugIcmpUsable = null;
      NetworkDevicesApi.debugService = null;
      DeviceReach.resetForTest();
      DeviceReadHealth.instance.debugReset();
      await visualTearDown();
    });
    t.view.physicalSize = Size(width, 900) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    AppColors.setDarkMode(dark);
    addTearDown(() => AppColors.setDarkMode(false));
    await t.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: AppType.family, brightness: dark ? Brightness.dark : Brightness.light),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: ctx,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => NetworkDeviceFormSheet(existing: existing),
                ),
                child: const Text('افتح'),
              ),
            ),
          ),
        ),
      ),
    ));
    await t.tap(find.text('افتح'));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    return api;
  }

  Future<void> finish(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  }

  Finder field(String label) => find.widgetWithText(TextFormField, label);
  Finder list() => find.byType(Scrollable).first;
  Future<String> nameText(WidgetTester t) async {
    await t.scrollUntilVisible(find.byKey(const ValueKey('device-form-name')), -200, scrollable: list());
    return t.widget<TextFormField>(find.byKey(const ValueKey('device-form-name'))).controller!.text;
  }

  Future<String> fieldText(WidgetTester t, String label, {double delta = -200}) async {
    await t.scrollUntilVisible(field(label), delta, scrollable: list());
    return t.widget<TextFormField>(field(label)).controller!.text;
  }

  Future<void> settle(WidgetTester t, {int ms = 1500}) async {
    for (var i = 0; i < ms ~/ 100; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> typeIp(WidgetTester t, String ip) async {
    await t.scrollUntilVisible(field('عنوان IP *'), 200, scrollable: list());
    await t.enterText(field('عنوان IP *'), ip);
    await settle(t);
  }

  Future<void> useApi(WidgetTester t, {String user = 'admin', String pass = 'secret'}) async {
    await t.scrollUntilVisible(find.text('API'), 200, scrollable: list());
    await t.tap(find.text('API'));
    await t.pump();
    await t.scrollUntilVisible(field('كلمة المرور'), 200, scrollable: list());
    await t.enterText(field('اسم المستخدم (اختياري لبعض UBNT)'), user);
    await t.enterText(field('كلمة المرور'), pass);
    await t.pump();
  }

  Future<void> add(WidgetTester t) async {
    await t.tap(find.text('إضافة الجهاز'));
    await settle(t, ms: 6000);
  }

  testWidgets('العنوان ⇒ يُسأل الجهاز بلا دخول: اسمه في خانته، والطراز، وسطرٌ يقول ذلك تحت العنوان', (t) async {
    final api = await open(t);
    quickReply = (_) async => _custom('Sector-7', model: 'RB912UAG-5HPnD');
    await typeIp(t, '10.0.0.12');
    expect(quick, ['10.0.0.12'], reason: 'سؤالٌ واحد بعد توقّف الكتابة — لا لكلّ حرف');
    expect(logins, isEmpty);
    expect(await nameText(t), 'Sector-7');
    expect(await fieldText(t, 'الطراز'), 'RB912UAG-5HPnD');
    expect(find.text('اسمه من الجهاز: Sector-7'), findsOneWidget);
    // الإضافة كما هي: الاسم المقروء، بلا دخول.
    await add(t);
    expect(api.posts.single['name'], 'Sector-7');
    expect(api.posts.single['model'], 'RB912UAG-5HPnD');
    expect(logins, isEmpty, reason: 'الاسم موجود ⇒ لا دخول');
    await finish(t);
  });

  testWidgets('اسمٌ كتبه المستخدم لا يُمسّ — ولا يُسأل الجهاز تلقائيّاً', (t) async {
    final api = await open(t);
    quickReply = (_) async => _custom('Sector-7');
    await t.enterText(field('اسم الجهاز *'), 'برج الحيّ');
    await typeIp(t, '10.0.0.12');
    expect(quick, isEmpty);
    expect(await nameText(t), 'برج الحيّ');
    await add(t);
    expect(api.posts.single['name'], 'برج الحيّ');
    await finish(t);
  });

  testWidgets('«إضافة» والاسم فارغ ⇒ بالدخول ببيانات الخانات ثمّ الحفظ', (t) async {
    final api = await open(t);
    loginReply = (_) async =>
        DeviceIdentity.fromReported(reported: 'Tower-B', model: 'BaseBox 5', brand: 'mikrotik', source: DeviceIdentitySource.login);
    await typeIp(t, '10.0.0.3');
    await useApi(t);
    expect(logins, isEmpty, reason: 'لا دخول أثناء الكتابة');
    await add(t);
    expect(logins.map((l) => (l.ip, l.brand, l.protocol, l.port, l.user, l.pass)).single,
        ('10.0.0.3', 'mikrotik', 'api', 8728, 'admin', 'secret'));
    expect(api.posts.single['name'], 'Tower-B');
    expect(api.posts.single['model'], 'BaseBox 5');
    expect(api.posts.single['credentials'], {'user': 'admin', 'pass': 'secret'});
    await finish(t);
  });

  testWidgets('لا اسم ولا بيانات ⇒ لا حفظ، والسبب تحت العنوان', (t) async {
    final api = await open(t);
    await typeIp(t, '10.0.0.4');
    await t.tap(find.text('إضافة الجهاز'));
    await settle(t, ms: 1500);
    expect(find.text('اكتب اسم الجهاز — لم يُقرأ من الجهاز'), findsOneWidget);
    await settle(t, ms: 5000);
    expect(api.posts, isEmpty);
    await t.scrollUntilVisible(field('عنوان IP *'), 200, scrollable: list());
    expect(find.textContaining('لم يُرسل الجهاز اسمه بلا دخول'), findsOneWidget);
    await finish(t);
  });

  testWidgets('بيانات دخولٍ خاطئة ⇒ لا حفظ، و«غير صحيحة» تحت العنوان — دخولٌ واحد لكلّ ضغطة', (t) async {
    final api = await open(t);
    loginReply = (_) async => throw const DeviceAuthException();
    await typeIp(t, '10.0.0.3');
    await useApi(t, pass: 'wrong');
    await add(t);
    expect(api.posts, isEmpty);
    expect(logins, hasLength(1));
    expect(find.textContaining('اسم المستخدم أو كلمة المرور غير صحيحة'), findsOneWidget);
    await finish(t);
  });

  testWidgets('كتابة كلمة السرّ حرفاً حرفاً لا تُرسل دخولاً — ولا كتابة العنوان بعد البيانات', (t) async {
    await open(t);
    await useApi(t, pass: 'sec');
    // العنوان بعد البيانات: السؤال التلقائيّ بلا دخول وحده.
    await typeIp(t, '10.0.0.3');
    expect(quick, ['10.0.0.3']);
    expect(logins, isEmpty);
    await t.scrollUntilVisible(field('كلمة المرور'), 200, scrollable: list());
    for (final p in ['s', 'se', 'sec', 'secr', 'secret']) {
      await t.enterText(field('كلمة المرور'), p);
      await settle(t, ms: 2000);
    }
    expect(logins, isEmpty);
    await finish(t);
  });

  testWidgets('زرّ «من الجهاز» يستبدل الاسم المكتوب — وبالدخول حين لا يُرسله بلا دخول', (t) async {
    await open(t);
    loginReply = (_) async => DeviceIdentity.fromReported(reported: 'Nano West', brand: 'mikrotik', source: DeviceIdentitySource.login);
    await t.enterText(field('اسم الجهاز *'), 'x');
    await typeIp(t, '10.0.0.5');
    await useApi(t);
    await t.scrollUntilVisible(field('اسم الجهاز *'), -200, scrollable: list());
    await t.tap(find.byKey(const ValueKey('device-form-name-fetch')));
    await settle(t);
    expect(await nameText(t), 'Nano West');
    expect(logins, hasLength(1));
    await finish(t);
  });

  testWidgets('الجهاز أرسل اسمه بلا دخول ⇒ لا دخول ولو كانت البيانات مكتوبة (الزرّ والإضافة)', (t) async {
    final api = await open(t);
    quickReply = (_) async => _custom('Sector-7');
    await useApi(t);
    await typeIp(t, '10.0.0.12');
    await t.scrollUntilVisible(find.byKey(const ValueKey('device-form-name-fetch')), -200, scrollable: list());
    await t.tap(find.byKey(const ValueKey('device-form-name-fetch')));
    await settle(t);
    expect(await nameText(t), 'Sector-7');
    await add(t);
    expect(logins, isEmpty, reason: 'لا دخول لا يلزم');
    expect(api.posts.single['name'], 'Sector-7');
    await finish(t);
  });

  testWidgets('تغيّر العنوان يمسح اسماً كتبناه لعنوانٍ آخر، ويسأل الجديد', (t) async {
    await open(t);
    quickReply = (ip) async => ip == '10.0.0.12' ? _custom('Sector-7') : null;
    await typeIp(t, '10.0.0.12');
    expect(await nameText(t), 'Sector-7');
    await t.scrollUntilVisible(field('عنوان IP *'), 200, scrollable: list());
    await t.enterText(field('عنوان IP *'), '10.0.0.13');
    await settle(t);
    expect(find.textContaining('لم يُرسل الجهاز اسمه بلا دخول'), findsOneWidget);
    expect(await nameText(t), '', reason: 'اسم جهازٍ آخر لا يبقى');
    expect(quick, ['10.0.0.12', '10.0.0.13']);
    await finish(t);
  });

  testWidgets('اسم المصنع ⇒ معه الرقم الأخير، و«الجهاز يقول إنّه Ubiquiti» ⇒ «اعتمده» يغيّر الصانع', (t) async {
    await open(t);
    quickReply = (_) async => DeviceIdentity.fromReported(
        reported: 'PowerBeam M5 400', model: 'PowerBeam M5 400', brand: 'ubnt', mac: '02:00:00:00:00:a1',
        source: DeviceIdentitySource.discovery);
    await typeIp(t, '10.0.0.22');
    expect(find.textContaining('اسم المصنع (PowerBeam M5 400)'), findsOneWidget);
    expect(find.text('الجهاز يقول إنّه Ubiquiti'), findsOneWidget);
    expect(await fieldText(t, 'MAC (اختياري)', delta: 200), '02:00:00:00:00:A1');
    await t.scrollUntilVisible(find.byKey(const ValueKey('device-form-brand-apply')), -200, scrollable: list());
    await t.tap(find.byKey(const ValueKey('device-form-brand-apply')));
    await t.pump();
    expect(find.text('الجهاز يقول إنّه Ubiquiti'), findsNothing);
    expect(await nameText(t), 'PowerBeam M5 400 22');
    await t.scrollUntilVisible(find.text('طراز UBNT'), -200, scrollable: list());
    expect(find.text('طراز UBNT'), findsOneWidget, reason: 'الصانع صار Ubiquiti (منتقي طراز UBNT ظهر)');
    await finish(t);
  });

  testWidgets('التعديل: لا زرّ ولا سؤال تلقائيّ (الإضافة وحدها)', (t) async {
    await open(t,
        existing: NetworkDevice.fromJson(const {
          'id': 7, 'admin_id': '2', 'name': 'جهاز 7', 'type': 'router', 'brand': 'mikrotik', 'ip': '10.0.0.7', 'port': 80,
          'created_at': '2026-12-01T00:00:00Z',
        }));
    expect(find.byKey(const ValueKey('device-form-name-fetch')), findsNothing);
    await typeIp(t, '10.0.0.8');
    expect(quick, isEmpty);
    await finish(t);
  });

  for (final w in [320.0, 480.0]) {
    for (final dark in [false, true]) {
      testWidgets('بلا فيضان ${w.toInt()} × 1.2 ${dark ? 'داكن' : 'فاتح'} — السطر الأطول وتنبيه الصانع', (t) async {
        await open(t, width: w, scale: 1.2, dark: dark);
        quickReply = (_) async => DeviceIdentity.fromReported(
            reported: 'airFiber 60 LR', model: 'airFiber 60 LR', brand: 'ubnt', source: DeviceIdentitySource.discovery);
        await typeIp(t, '172.16.255.254');
        expect(t.takeException(), isNull);
        expect(find.text('الجهاز يقول إنّه Ubiquiti'), findsOneWidget);
        quickReply = (_) async => null;
        await t.enterText(field('عنوان IP *'), '172.16.255.253');
        await settle(t);
        expect(t.takeException(), isNull);
        await t.scrollUntilVisible(field('اسم الجهاز *'), -200, scrollable: list());
        expect(find.byKey(const ValueKey('device-form-name-fetch')), findsOneWidget);
        expect(t.takeException(), isNull);
        await finish(t);
      });
    }
  }
}
