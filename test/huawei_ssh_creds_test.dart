import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/device_reach.dart';
import 'package:rad_mysvcs/api/huawei_cli.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/network_device_form_sheet.dart';
import 'package:rad_mysvcs/services/device_read_health.dart';
import 'package:rad_mysvcs/theme/typography.dart';

import 'visual_perm/visual_perm_harness.dart';

/// ٢٠ ديسمبر — بدّالة هواوي المسجّلة ببروتوكول SSH (بدّالة المالك MA5608T: نوع «أخرى»، كلمة SNMP محفوظةٌ لها بالخادم لقراءتها
/// ومراقبتها): (١) حفظ الجهاز من التطبيق لا يمسح ما لا تكتبه خانات بروتوكوله (كان يرسل {user, pass} وحدهما فتسقط الكلمة بصمت)،
/// (٢) أوامر الـONT تأخذ دخول الـSSH نفسه حين لا «دخول أوامر» (كانت لا تظهر لها).
Map<String, Object?> _json({String protocol = 'ssh', int apiPort = 22}) => {
      'id': 15915,
      'admin_id': '2',
      'name': 'Huawei OLT',
      'type': 'switch',
      'brand': 'other',
      'model': 'MA5608T',
      'ip': '10.100.43.10',
      'port': 80,
      'api_port': apiPort,
      'protocol': protocol,
      'has_credentials': 1,
      'last_status': 'online',
      'created_at': '2026-12-18T11:35:09Z',
    };

class _Api implements HttpClientAdapter {
  _Api(this.device);
  final Map<String, Object?> device;
  final puts = <Map<String, dynamic>>[];
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    Object data = {'success': true, 'data': []};
    if (o.method == 'PUT' && o.uri.path == '/api/v2/admin/devices/${device['id']}') {
      puts.add((o.data is String ? jsonDecode(o.data as String) : o.data as Map).cast<String, dynamic>());
      data = {'success': true, 'data': device};
    }
    return ResponseBody.fromString(jsonEncode(data), 200, headers: {Headers.contentTypeHeader: ['application/json']});
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('أوامر الـONT لبدّالةٍ مسجّلة بـSSH', () {
    test('«دخول الأوامر» المحفوظ يغلب، ومنفذه', () {
      final t = HuaweiCliTarget.fromCredentials('10.0.0.1', {'cli_user': 'c', 'cli_pass': 'p', 'cli_port': 2222, 'user': 'u', 'pass': 'x'},
          protocol: 'ssh', sshPort: 22)!;
      expect([t.user, t.pass, t.port], ['c', 'p', 2222]);
    });
    test('بلاه وبروتوكولها SSH ⇒ يوزرها وباسوردها ومنفذ بروتوكولها', () {
      final t = HuaweiCliTarget.fromCredentials('10.0.0.1', {'user': 'root', 'pass': 'secret', 'community': 'c9'},
          protocol: 'ssh', sshPort: 2200)!;
      expect([t.host, t.user, t.pass, t.port], ['10.0.0.1', 'root', 'secret', 2200]);
      expect(HuaweiCliTarget.fromCredentials('h', {'user': 'root', 'pass': 'secret'}, protocol: 'SSH')!.port, 22);
    });
    test('SNMP بلا «دخول أوامر» ⇒ لا أوامر (pass هنا قد تكون الـcommunity القديمة)، وSSH ناقص ⇒ لا أوامر', () {
      expect(HuaweiCliTarget.fromCredentials('h', {'community': 'c', 'pass': 'c'}, protocol: 'snmp'), isNull);
      expect(HuaweiCliTarget.fromCredentials('h', {'user': 'root'}, protocol: 'ssh'), isNull);
      expect(HuaweiCliTarget.fromCredentials('h', {'user': 'root', 'pass': 'x'}), isNull, reason: 'بلا بروتوكول كما كان');
    });
  });

  group('حفظ الجهاز لا يمسح ما لا يظهر', () {
    setUpAll(visualSetUpAll);

    Future<_Api> open(WidgetTester t, Map<String, Object?> device, Map<String, dynamic> creds) async {
      await visualSetUp(s1bSasOwner);
      final api = _Api(device);
      ApiClient.dio.httpClientAdapter = api;
      NetworkDevicesApi.invalidateCredentialsCache();
      NetworkDevicesApi.debugSeedCredentials(device['id']! as int, creds, DateTime.now());
      DeviceReadHealth.instance.debugReset();
      DeviceReach.resetForTest();
      NetworkDevicesApi.debugIcmpUsable = false;
      NetworkDevicesApi.debugService = (_) async => (status: 'online', responseMs: 5, packetLoss: 0.0);
      DeviceReach.debugConnect = (host, port, timeout) async => (port: port, reply: PortReply.silent, ms: null);
      addTearDown(() async {
        NetworkDevicesApi.debugIcmpUsable = null;
        NetworkDevicesApi.debugService = null;
        DeviceReach.resetForTest();
        DeviceReadHealth.instance.debugReset();
        await visualTearDown();
      });
      t.view.physicalSize = const Size(390, 900) * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: AppType.family),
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
                    builder: (_) => NetworkDeviceFormSheet(existing: NetworkDevice.fromJson(device)),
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

    Future<void> save(WidgetTester t) async {
      await t.scrollUntilVisible(find.text('حفظ التعديلات'), 200, scrollable: find.byType(Scrollable).first);
      await t.tap(find.text('حفظ التعديلات'));
      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> finish(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
    }

    testWidgets('بدّالة SSH بكلمة SNMP محفوظة: الحفظ بلا تغيير يُبقي الكلمة', (t) async {
      final api = await open(t, _json(), {'user': 'root', 'pass': 'secret', 'community': 'c9'});
      await save(t);
      expect(api.puts, hasLength(1));
      expect(api.puts.single['credentials'], {'user': 'root', 'pass': 'secret', 'community': 'c9'});
      expect(t.takeException(), isNull);
      await finish(t);
    });

    testWidgets('جهاز SSH عاديّ: الحفظ كما كان ({user, pass} وحدهما) حين لا شيء غيرهما محفوظ', (t) async {
      final api = await open(t, _json(), {'user': 'root', 'pass': 'secret'});
      await save(t);
      expect(api.puts.single['credentials'], {'user': 'root', 'pass': 'secret'});
      await finish(t);
    });
  });
}
