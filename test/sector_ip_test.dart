// «IP السكتر (اسمه)» بكارت «معلومات الجهاز» (١٧ ديسمبر — المالك: «بالمعلومات بالاخير اي بي السكتر المتصل عليه، والسيستم ايدنتيتي
// او الديفايس نيم مالته بين قوسين … خلي امكانية النقر ع ايبي وفتحه داخل متصفح مثل ماعدنا»، ثمّ «اي ايبيات السكتر ابدي بيها»).
// ما يعرفه النانو نفسه وحده: airOS 8/6 أوّل `sta` بوضع المحطّة (`lastip` و`remote.hostname`) أو `sta.cgi` لـairOS 6، ومايكروتك صفّ
// السكتر بجدول التسجيل (`last-ip` و`radio-name`). لا سكتر لجهازٍ AP (صفوف sta محطّاته)، ولا رقم كاذب (0.0.0.0 / فراغ ⇒ null).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/core/net/mikrotik_cpe_service.dart';
import 'package:rad_mysvcs/core/net/ubiquiti_service.dart';
import 'package:rad_mysvcs/models/device_health.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_logins.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_ip_link.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/device_probe_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_routeros.dart';
import 'visual_perm/visual_perm_harness.dart';

Map<String, dynamic> _status({String mode = 'sta-ptmp', List<Map<String, dynamic>>? sta}) => {
      'host': {'hostname': 'Ali-Home (UBNT)', 'fwversion': 'v8.7.11', 'uptime': 86400},
      'wireless': {
        'mode': mode,
        'essid': 'North-5G',
        'signal': -55,
        'noisef': -96,
        'ccq': 950,
        'count': 1,
        'sta': sta ??
            [
              {
                'mac': '24:A4:3C:1F:7E:20',
                'lastip': '10.10.20.2',
                'remote': {'hostname': 'Rocket-North', 'platform': 'Rocket 5AC'},
              },
            ],
      },
      'interfaces': [
        {
          'ifname': 'eth0',
          'enabled': true,
          'status': {'plugged': 1, 'speed': 100, 'duplex': 1, 'rx_bytes': 10, 'tx_bytes': 20}
        },
        {
          'ifname': 'ath0',
          'enabled': true,
          'status': {'plugged': 0, 'speed': 0, 'rx_bytes': 30, 'tx_bytes': 40}
        },
      ],
    };

MtCpeRows _mtRows(FakeRouterOs f) => MtCpeRows(
      resource: f.rows['/system/resource/print']?.first ?? const {},
      identity: f.rows['/system/identity/print']?.first ?? const {},
      ifaces: f.rows['/interface/print'] ?? const [],
      wireless: f.rows['/interface/wireless/print'] ?? const [],
      wirelessReg: f.rows['/interface/wireless/registration-table/print'] ?? const [],
      wifi: const [],
      wifiReg: const [],
      ether: f.monitors['/interface/ethernet/monitor|ether1'] == null ? null : {...f.monitors['/interface/ethernet/monitor|ether1']!},
      pppoe: f.monitors['/interface/pppoe-client/monitor|pppoe-out1'],
      leases: f.rows['/ip/dhcp-server/lease/print'] ?? const [],
    );

UbiquitiStatus _nano({String? apIp, String? apName}) => UbiquitiStatus(
      hostname: 'PBE-M5-400',
      firmware: 'v6.1.7',
      uptimeSeconds: 3 * 86400,
      ssid: 'North-5G',
      mode: 'sta',
      signalDbm: -51,
      noiseFloorDbm: -96,
      ccqPercent: 96,
      distanceMeters: 1200,
      txRateKbps: 130000,
      rxRateKbps: 117000,
      lanPorts: const [LanPort(name: 'eth0', speed: '100Mbps-Full', plugged: true)],
      peerMac: '24:A4:3C:1F:7E:20',
      peerCount: null,
      baseUrl: 'http://10.66.12.40',
      apIp: apIp,
      apName: apName,
    );

void main() {
  group('القراءة', () {
    test('airOS 8/6 بوضع المحطّة: أوّل sta هو السكتر — آيبيه واسمه', () {
      final u = UbiquitiService.debugParseStatus(_status());
      expect((u.apIp, u.apName), ('10.10.20.2', 'Rocket-North'));
    });

    test('جهاز AP (ap-ptmp): صفوف sta محطّاته — لا «سكتر»', () {
      final u = UbiquitiService.debugParseStatus(_status(mode: 'ap-ptmp'));
      expect((u.apIp, u.apName), (null, null));
    });

    test('ما لا يعرفه الجهاز لا يُخترع: 0.0.0.0 والفراغ ⇒ null، والاسم من name حين لا remote', () {
      final a = UbiquitiService.debugParseStatus(_status(sta: [
        {
          'mac': 'x',
          'lastip': '0.0.0.0',
          'remote': {'hostname': ''}
        },
      ]));
      expect((a.apIp, a.apName), (null, null));
      final b = UbiquitiService.debugParseStatus(_status(sta: [
        {'mac': 'x', 'lastip': '10.0.0.9', 'name': 'Sector-B'},
      ]));
      expect((b.apIp, b.apName), ('10.0.0.9', 'Sector-B'));
      final c = UbiquitiService.debugParseStatus(_status(sta: const []));
      expect((c.apIp, c.apName), (null, null));
    });

    test('isStationMode: sta وsta-ptmp وsta-ptp وmanaged محطّة؛ ap وap-ptmp وفراغ لا', () {
      for (final m in ['sta', 'sta-ptmp', 'STA-PTP', 'managed']) {
        expect(UbiquitiService.isStationMode(m), isTrue, reason: m);
      }
      for (final m in ['ap', 'ap-ptmp', 'ap-ptp', '']) {
        expect(UbiquitiService.isStationMode(m), isFalse, reason: m);
      }
    });

    test('مايكروتك (نانو محطّة): last-ip وradio-name من صفّ السكتر بجدول التسجيل', () {
      final f = FakeRouterOs()..sxtNano();
      f.rows['/interface/wireless/registration-table/print']!.first['last-ip'] = '10.10.30.1';
      final u = MikrotikCpeParse.status(host: '10.0.0.5', rows: _mtRows(f));
      expect((u.apIp, u.apName), ('10.10.30.1', 'SECTOR-N1'));
      final g = FakeRouterOs()..sxtNano();
      g.rows['/interface/wireless/registration-table/print']!.first
        ..remove('radio-name')
        ..['last-ip'] = '0.0.0.0';
      final v = MikrotikCpeParse.status(host: '10.0.0.5', rows: _mtRows(g));
      expect((v.apIp, v.apName), (null, null));
    });
  });

  group('النموذج', () {
    test('الحفظ والاسترجاع (ai/an)، ونبضة الكرت تبقيه، وwithSector لا يمسّ غيره', () {
      final u = _nano(apIp: '10.10.20.2', apName: 'Rocket-North');
      final back = UbiquitiStatus.fromJson(jsonDecode(jsonEncode(u.toJson())) as Map<String, dynamic>);
      expect((back.apIp, back.apName), ('10.10.20.2', 'Rocket-North'));
      final live = back.withLive(signalDbm: -60);
      expect((live.apIp, live.apName, live.signalDbm), ('10.10.20.2', 'Rocket-North', -60));
      final w = _nano().withSector(apIp: '10.0.0.1');
      expect((w.apIp, w.apName, w.signalDbm, w.peerMac), ('10.0.0.1', null, -51, '24:A4:3C:1F:7E:20'));
      expect(_nano().toJson().containsKey('ai'), isFalse, reason: 'لا مفتاح فارغ');
    });

    test('النسخ: «السكتر» = «IP (الاسم)» والاسم معزول؛ بلا سكتر لا سطر', () {
      DeviceHealthSnapshot snap(UbiquitiStatus u) => DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: '10.66.12.40', ubnt: u);
      final f = deviceCopyFields(snap(_nano(apIp: '10.10.20.2', apName: 'Rocket-North'))).where((x) => x.label == 'السكتر').toList();
      expect(f.single.value, '10.10.20.2 (\u2068Rocket-North\u2069)');
      final onlyIp = deviceCopyFields(snap(_nano(apIp: '10.10.20.2'))).where((x) => x.label == 'السكتر').single;
      expect(onlyIp.value, '10.10.20.2');
      expect(deviceCopyFields(snap(_nano())).where((x) => x.label == 'السكتر'), isEmpty);
    });
  });

  group('الكرت', () {
    setUpAll(visualSetUpAll);

    Future<void> pumpCard(WidgetTester t, UbiquitiStatus u, VisualDevice d, {double scale = 1.0, String? company}) async {
      await visualSetUp(s1bSasOwner);
      final snap = DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: '10.66.12.40', ubnt: u);
      SharedPreferences.setMockInitialValues({
        'device_probe.cache.v1': jsonEncode({
          '10.66.12.40': {'at': DateTime.now().toIso8601String(), 'snap': snap.toJson()},
        }),
      });
      await DeviceProbeApi.clearAllCaches();
      await DeviceProbeApi.hydrateFromPrefs();
      DeviceProbeApi.debugRunProbe = (_) async => snap;
      DeviceProbeApi.debugReach = (_) async => true;
      if (scale != 1.0) {
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      }
      await pumpVisual(t, d,
          home: (_) => Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(12, 60, 12, 40),
                  child: DeviceProbeCard(username: 'ali.k', ip: '10.66.12.40', company: company),
                ),
              ));
      await settle(t, seconds: 3);
    }

    Future<void> done(WidgetTester t) async {
      DeviceProbeApi.debugRunProbe = null;
      DeviceProbeApi.debugReach = null;
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      await DeviceProbeApi.clearAllCaches();
      await visualTearDown();
    }

    testWidgets('سطر «السكتر»: الآيبي رابطٌ يفتح الصفحة، والاسم بين قوسين', (t) async {
      await pumpCard(t, _nano(apIp: '10.10.20.2', apName: 'Rocket-North'), const VisualDevice('_390', Size(390, 880), 3));
      expect(find.text('السكتر'), findsOneWidget);
      final link = find.byWidgetPredicate((w) => w is DeviceIpLink && w.ip == '10.10.20.2');
      expect(link, findsOneWidget);
      expect(find.textContaining('Rocket-North'), findsOneWidget);
      expect(t.takeException(), isNull);
      await done(t);
    });

    // ٢١ ديسمبر — المالك بصورة صفحة سكترٍ فارغة الخانات فُتحت من كارت مشترك («مشكلة ملئ الباسورد بعض الاجهزه مجاي تنمنلي
    // تلقائي»): الرابط كان لا يسأل قسم الأجهزة عن السكتر، وهو محفوظٌ فيه ببياناته.
    testWidgets('رابط «السكتر» يحمل بيانات السكتر المسجَّل بقسم الأجهزة — من شركة صفّه', (t) async {
      final asked = <String?>[];
      DeviceWebSavedLogins.debugDevices = (c) async {
        asked.add(c);
        return [
          NetworkDevice(
            id: 5121,
            adminId: '2',
            name: 'diyaa@5',
            type: 'sector',
            brand: 'ubnt',
            ip: '10.179.171.15',
            port: 22,
            hasCredentials: true,
            lastStatus: 'online',
            createdAt: DateTime(2026, 12, 21),
          ),
        ];
      };
      NetworkDevicesApi.debugSeedCredentials(5121, {'user': 'sec-admin', 'pass': 'sec-p'}, DateTime.now());
      addTearDown(() {
        DeviceWebSavedLogins.debugDevices = null;
        NetworkDevicesApi.invalidateCredentialsCache();
      });
      await pumpCard(t, _nano(apIp: '10.179.171.15', apName: 'diyaa@5'), const VisualDevice('_390', Size(390, 880), 3));
      final link = t.widget<DeviceIpLink>(find.byWidgetPredicate((w) => w is DeviceIpLink && w.ip == '10.179.171.15'));
      expect(link.logins, isNotNull, reason: 'الرابط يعطي مصدر بياناته — لا يُترك لـ«ما دخل به التطبيق وحده»');
      final saved = (await t.runAsync(() => link.logins!()))!;
      expect(saved.single.user, 'sec-admin');
      expect(saved.single.password, 'sec-p');
      expect(saved.single.sure, isTrue, reason: 'بيانات الجهاز نفسه ⇒ تُعبّأ وحدها');
      expect(asked, [null], reason: 'الوضع العاديّ ⇒ أجهزة الشركة المفتوحة');
      await done(t);

      // «كل الشركات»: سكتر مشتركٍ من شركةٍ أخرى يُبحث عنه في أجهزة شركته هو
      asked.clear();
      await pumpCard(t, _nano(apIp: '10.179.171.15', apName: 'diyaa@5'), const VisualDevice('_390', Size(390, 880), 3),
          company: 'c0123456789ab');
      final routed = t.widget<DeviceIpLink>(find.byWidgetPredicate((w) => w is DeviceIpLink && w.ip == '10.179.171.15'));
      await t.runAsync(() => routed.logins!());
      expect(asked, ['c0123456789ab']);
      await done(t);
    });

    testWidgets('بلا سكتر معروف: لا سطر', (t) async {
      await pumpCard(t, _nano(), const VisualDevice('_390', Size(390, 880), 3));
      expect(find.text('السكتر'), findsNothing);
      await done(t);
    });

    testWidgets('٣٢٠ بخطٍّ ×١٫٢ واسمٌ طويل: بلا فيض', (t) async {
      await pumpCard(t, _nano(apIp: '172.16.200.254', apName: 'Sector-North-Tower-Rocket-5AC-Prism-Long'),
          const VisualDevice('_320', Size(320, 880), 3),
          scale: 1.2);
      expect(find.text('السكتر'), findsOneWidget);
      expect(t.takeException(), isNull);
      await done(t);
    });
  });
}
