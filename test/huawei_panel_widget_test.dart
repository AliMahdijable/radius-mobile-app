import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/bdcom_epon.dart';
import 'package:rad_mysvcs/api/olt_profile.dart';
import 'package:rad_mysvcs/api/vsol_olt_api.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/vsol_live_panel.dart';
import 'package:rad_mysvcs/services/device_stats_cache.dart';
import 'package:rad_mysvcs/theme/typography.dart';

import 'support/app_fonts.dart';

/// لوحة أولت هواوي على عرض ٣٢٠ (١٨ ديسمبر): الرقم التسلسليّ بدل الماك، والضوء للمتّصلة، وسبب السقوط ولحظته للمفصولة
/// («انقطعت الكهرباء عنده» · «انقطع الليف»)، ولا قسم «أجهزة خلف الـONU» (لا جدول لها عند هواوي). الأسماء والأرقام اصطناعيّة.
void main() {
  setUpAll(loadAppFonts);

  test('نصّ السقوط: السبب واللحظة، وما لا يُعرف لا يُكتب', () {
    final now = DateTime.now();
    VsolOnu o(String? cause, DateTime? at) =>
        VsolOnu(ifIndex: 1, slot: 0, ponPort: 1, onuId: 1, online: false, downCause: cause, lastDownAt: at);
    expect(VsolLivePanel.downText(o('power', now.subtract(const Duration(hours: 3)))), startsWith('انقطعت الكهرباء عنده · منذ'));
    expect(VsolLivePanel.downText(o('fiber', null)), 'انقطع الليف');
    expect(VsolLivePanel.downText(o('reset', null)), 'أُعيد تشغيله من الأولت');
    expect(VsolLivePanel.downText(o('self_reset', null)), 'أُعيد تشغيله من جهازه');
    expect(VsolLivePanel.downText(o('deactivated', null)), 'عُطّل من الأولت');
    expect(VsolLivePanel.downText(o('reregister', null)), 'أُعيد تسجيله من الأولت');
    expect(VsolLivePanel.downText(o(null, now.subtract(const Duration(minutes: 5)))), startsWith('انقطع منذ'));
    expect(VsolLivePanel.downText(o(null, null)), isNull);
  });

  for (final scale in [1.0, 1.2]) {
    testWidgets('هواوي على ٣٢٠ (خطّ ×$scale): SN والضوء وسبب السقوط بلا فيضان', (tester) async {
      final oldInterceptors = List<Interceptor>.of(ApiClient.dio.interceptors);
      ApiClient.dio.interceptors.clear();
      ApiClient.dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        handler.reject(DioException(requestOptions: options, error: 'offline fixture'));
      }));
      addTearDown(() {
        ApiClient.dio.interceptors.clear(keepImplyContentTypeInterceptor: false);
        ApiClient.dio.interceptors.addAll(oldInterceptors);
      });
      tester.view.physicalSize = const Size(320 * 3, 1400 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final id = 99018 + (scale * 10).round();
      final profile = OltProfile.resolve(
        OltProfile.fromRecord(brand: 'other', model: 'MA5608T'),
        sysObjectId: '1.3.6.1.4.1.2011.2.248',
        sysDescr: 'Huawei Integrated Access Software',
      );
      final at = DateTime.now();
      const pon = 4194305536; // GPON 0/0/6
      DeviceStatsCache.instance.putRaw(
        id,
        VsolOltStats(
          sysDescr: 'Huawei Integrated Access Software',
          profile: profile,
          chassis: const BdcomChassis(
            cpuPct: 10,
            ramPct: 35,
            boxTempC: 35,
            powerW: 144,
            boards: [
              OltBoard(slot: 0, name: 'H807GPBD', online: true, cpuPct: 7, ramPct: 31, tempC: 34, powerW: 30, activePorts: 7),
              OltBoard(slot: 2, name: 'H801MCUD', online: true, cpuPct: 10, ramPct: 35, tempC: 35, powerW: 26, activePorts: 1),
              OltBoard(slot: 4, name: 'H801MPWC', online: true, powerW: 3),
            ],
            ponOptics: {pon: BdcomOnuReading(txDbm: 7.11, tempC: 40, voltV: 3.18, biasMa: 38)},
          ),
          uplinks: const [
            VsolUplink(index: 234897408, name: 'ETH0/2/0', up: true, speedMbps: 1000, rxBytes: 0, txBytes: 0),
          ],
          ponPorts: const [
            VsolPonPort(
                index: pon,
                slot: 0,
                port: 6,
                up: true,
                rxBytes: 0,
                txBytes: 0,
                onuTotal: 3,
                onuOnline: 1,
                technology: VsolPonTechnology.gpon),
          ],
          onus: [
            VsolOnu(
              ifIndex: pon * 256,
              slot: 0,
              ponPort: 6,
              onuId: 0,
              online: true,
              technology: VsolPonTechnology.gpon,
              name: 'مشترك تجريبي أوّل G1-2',
              serial: '485754430A1B2C3D',
              vendor: 'HWTC',
              reading: const BdcomOnuReading(rxDbm: -18.4, txDbm: 2.1, tempC: 36, voltV: 3.22, oltRxDbm: -23.3),
              readingAt: at,
            ),
            VsolOnu(
              ifIndex: pon * 256 + 1,
              slot: 0,
              ponPort: 6,
              onuId: 1,
              online: false,
              technology: VsolPonTechnology.gpon,
              name: 'مشترك تجريبي باسمٍ أطول قليلاً من المعتاد G7-3',
              serial: '485754431A2B3C4D',
              vendor: 'HWTC',
              downCause: 'power',
              lastDownAt: at.subtract(const Duration(hours: 3)),
            ),
            VsolOnu(
              ifIndex: pon * 256 + 2,
              slot: 0,
              ponPort: 6,
              onuId: 2,
              online: false,
              technology: VsolPonTechnology.gpon,
              serial: '485754432A3B4C5D',
              vendor: 'HWTC',
              downCause: 'fiber',
              lastDownAt: at.subtract(const Duration(days: 2)),
            ),
          ],
        ),
      );

      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: AppType.family),
        home: MediaQuery(
          data: MediaQueryData(size: const Size(320, 1400), textScaler: TextScaler.linear(scale)),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: SingleChildScrollView(
                child: VsolLivePanel(
                  device: NetworkDevice(
                    id: id,
                    adminId: 'fixture',
                    name: 'Huawei OLT',
                    type: 'other',
                    brand: 'other',
                    model: 'MA5608T',
                    ip: '127.0.0.1',
                    port: 161,
                    apiPort: 161,
                    protocol: 'snmp',
                    lastStatus: 'online',
                    createdAt: DateTime.utc(2026),
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'لا فيضان على ٣٢٠');

      expect(find.text('SN 485754430A1B2C3D'), findsOneWidget);
      expect(find.textContaining('RX -18.4 dBm'), findsOneWidget);
      expect(find.textContaining('انقطعت الكهرباء عنده · منذ'), findsOneWidget);
      expect(find.textContaining('انقطع الليف · منذ'), findsOneWidget);
      expect(find.textContaining('أجهزة خلف'), findsNothing, reason: 'لا جدول أجهزةٍ خلف الـONT لهواوي');
      expect(find.text('GPON0/6:1'), findsOneWidget);
      // صحّة الجهاز: الرقائق، والبطاقات بوظيفتها، ووحدة ضوء المنفذ، والإشارة الصاعدة.
      expect(find.text('CPU 10%'), findsOneWidget);
      expect(find.text('RAM 35%'), findsOneWidget);
      expect(find.text('144 W'), findsOneWidget);
      expect(find.text('البطاقة 2 · التحكّم'), findsOneWidget);
      expect(find.text('البطاقة 4 · الكهرباء'), findsOneWidget);
      expect(find.text('البطاقة 0 · منافذ PON'), findsOneWidget);
      expect(find.text('H801MCUD · 35°C · CPU 10% · RAM 35% · 26 W'), findsOneWidget);
      expect(find.text('H801MPWC · 3 W'), findsOneWidget);
      expect(find.text('SFP TX 7.1 dBm · 40°C · 3.18V · 38mA'), findsOneWidget);
      expect(find.textContaining('OLT -23.3 dBm'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });
  }
}
