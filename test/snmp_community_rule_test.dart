import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/huawei_cli_reads.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/api/olt_profile.dart';
import 'package:rad_mysvcs/api/vsol_olt_api.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/vsol_live_panel.dart';
import 'package:rad_mysvcs/theme/typography.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_fonts.dart';

/// ١٩ ديسمبر: بدالة هواوي مسجّلة بـSSH ببيانات {user, pass} — `pass` كلمة سرّ سطر الأوامر، وكانت اللوحات تأخذها community
/// (`community ?? pass`) فتُرسَل بحزم SNMP المكشوفة ولا تُقرأ (مهلة). القاعدة الآن (NetworkDevicesApi.snmpCommunityOf):
/// `community` دائماً، و`pass` لجهاز snmp وحده (سجلٌّ قديم كُتبت فيه بخانة كلمة المرور). الخادم بالقاعدة نفسها (8494c988).
void main() {
  setUpAll(loadAppFonts);

  group('snmpCommunityOf', () {
    test('community دائماً — أيّاً كان البروتوكول', () {
      expect(NetworkDevicesApi.snmpCommunityOf({'community': ' c1 ', 'pass': 'p'}, 'ssh'), 'c1');
      expect(NetworkDevicesApi.snmpCommunityOf({'community': 'c2'}, null), 'c2');
    });
    test('pass لجهاز snmp وحده', () {
      expect(NetworkDevicesApi.snmpCommunityOf({'pass': ' legacy '}, 'snmp'), 'legacy');
      expect(NetworkDevicesApi.snmpCommunityOf({'community': '', 'pass': 'p3'}, 'SNMP'), 'p3');
    });
    test('⛔ كلمة سرّ SSH/telnet/الويب لا تصير community', () {
      for (final proto in ['ssh', 'telnet', 'http', 'api', null]) {
        expect(NetworkDevicesApi.snmpCommunityOf({'user': 'root', 'pass': 'cli-secret'}, proto), '', reason: '$proto');
      }
    });
  });

  group('لوحة الأولت', () {
    late List<String> fetched;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      fetched = [];
      VsolLivePanel.debugResetCli();
      HuaweiOltReads.debugOltState = () async => HuaweiOltCliState(readAt: DateTime.now());
    });
    tearDown(() {
      HuaweiOltReads.debugOltState = null;
      VsolOltApi.debugFetch = null;
    });

    Future<void> pump(WidgetTester tester, int id, {required String protocol, required Map<String, dynamic> creds}) async {
      final old = List<Interceptor>.of(ApiClient.dio.interceptors);
      ApiClient.dio.interceptors.clear();
      ApiClient.dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
        if (o.path.contains('/credentials')) {
          h.resolve(Response(requestOptions: o, statusCode: 200, data: <String, dynamic>{'success': true, 'credentials': creds}));
        } else {
          h.reject(DioException(requestOptions: o, error: 'offline fixture'));
        }
      }));
      addTearDown(() {
        ApiClient.dio.interceptors.clear(keepImplyContentTypeInterceptor: false);
        ApiClient.dio.interceptors.addAll(old);
      });
      tester.view.physicalSize = const Size(390 * 3, 1400 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final profile = OltProfile.resolve(OltProfile.fromRecord(brand: 'huawei', model: 'MA5608T'),
          sysObjectId: '1.3.6.1.4.1.2011.2.248', sysDescr: 'Huawei Integrated Access Software');
      VsolOltApi.debugFetch = () async {
        fetched.add('fetch');
        return VsolOltStats(sysDescr: 'Huawei Integrated Access Software', profile: profile, ponPorts: const [], onus: const []);
      };
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: AppType.family),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SingleChildScrollView(
              child: VsolLivePanel(
                device: NetworkDevice(
                  id: id,
                  adminId: 'fixture',
                  name: 'Huawei OLT',
                  type: 'other',
                  brand: 'huawei',
                  model: 'MA5608T',
                  ip: '10.255.255.1',
                  port: protocol == 'ssh' ? 22 : 161,
                  apiPort: protocol == 'ssh' ? 22 : 161,
                  protocol: protocol,
                  lastStatus: 'online',
                  createdAt: DateTime.utc(2026),
                ),
              ),
            ),
          ),
        ),
      ));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('بدالة بـSSH ببيانات {user, pass} ⇒ «أدخل الـcommunity» ولا قراءة SNMP بكلمة سرّ الأوامر', (tester) async {
      await pump(tester, 99301, protocol: 'ssh', creds: {'user': 'root', 'pass': 'cli-secret'});
      expect(find.textContaining('أدخل الـcommunity'), findsWidgets);
      expect(fetched, isEmpty, reason: 'لا SNMP بكلمة سرّ سطر الأوامر');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('جهاز snmp قديمٌ بالـcommunity في خانة كلمة المرور ⇒ يُقرأ كما كان', (tester) async {
      await pump(tester, 99302, protocol: 'snmp', creds: {'pass': 'legacy-community'});
      expect(fetched, isNotEmpty);
      expect(find.textContaining('أدخل الـcommunity'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });
  });
}
