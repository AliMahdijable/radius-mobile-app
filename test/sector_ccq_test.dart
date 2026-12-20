import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/mikrotik_api.dart';
import 'package:rad_mysvcs/api/mikrotik_snmp.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/api/snmp_client.dart';
import 'package:rad_mysvcs/api/ubnt_api.dart';
import 'package:rad_mysvcs/core/platform/desktop_layout.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/device_row_metrics.dart';
import 'package:rad_mysvcs/screens/network_devices/device_vitals.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_big_card.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/mikrotik_live_panel.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/ubnt_live_panel.dart';
import 'package:rad_mysvcs/services/device_stats_cache.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/theme/typography.dart';

import 'support/app_fonts.dart';
import 'support/fake_routeros.dart';

/// «معدّل CCQ» للسكترات (١٥ ديسمبر ٢٠٢٦ — المالك: «معدل CCQ بالسكتر كUPNT وكمايكروتك… وتشوفه شلون ينحسب»، وعلى صورة
/// «العلوه» بلا CCQ المشترك).
///
/// كيف يحسبه الجهاز — قيس حيّاً على سكترات الوكلاء (قراءةٌ وحدها، `~/kits/ccq_1215/ccq_probe.js` على الخادم):
///   • مايكروتك BaseBox 5 ‏6.49.22، ثلاثة مشتركين tx-ccq [55,96,97]: «overall-tx-ccq» 74 (وقبلها بخمس ثوانٍ 97)، والمتوسّط
///     الموزون بما أُرسل لكلّ مشترك 69، والعاديّ 82.7 ⇒ الجهاز يزن بالترافيك (يتبع من ينزّل الآن).
///   • يوبيكويتي NanoStation M5 ‏XM 6.1.7، ثلاثة مشتركين ccq [98,98,99]: «ccq» الجهاز 989 (98.9)، والموزون 98.7، والعاديّ 98.3.
/// ولماذا «العلوه» بلا CCQ المشترك: مضافٌ بالـSNMP، وجدول التسجيل بالـSNMP (MIKROTIK-MIB ‏mtxrWlRtabTable) بلا عمود CCQ —
/// معدّل الجهاز وحده في جدول نقطة الوصول (mtxrWlApOverallTxCCQ = .10).
void main() {
  const ap = MikrotikWireless(
    name: 'wlan1',
    ssid: 'FastNet-S3',
    mode: 'ap-bridge',
    band: '5ghz-a/n',
    frequency: 5660,
    channelWidth: 20,
    txPower: 0,
    disabled: false,
    running: true,
  );
  MikrotikWirelessClient cl(String iface, int tx, {int rx = 0, String mac = 'E8:29:3A:07:E1:18'}) => MikrotikWirelessClient(
        mac: mac,
        iface: iface,
        signalStrength: -60,
        signalToNoise: 30,
        txCcq: tx,
        rxCcq: rx,
        txRate: 87,
        rxRate: 78,
        uptime: 600,
      );

  group('المايكروتك — الحساب', () {
    test('نسبةٌ صالحة وحدها: «74» و«74%» ⇒ 74، والصفر والفراغ وما فوق المئة ⇒ null', () {
      expect(MikrotikWireless.ccqOrNull('74'), 74);
      expect(MikrotikWireless.ccqOrNull('74%'), 74);
      expect(MikrotikWireless.ccqOrNull(100), 100);
      expect(MikrotikWireless.ccqOrNull('0'), isNull, reason: 'بلا ترافيك/بلا مشتركين — لا «0٪» كاذبة');
      expect(MikrotikWireless.ccqOrNull(''), isNull);
      expect(MikrotikWireless.ccqOrNull(null), isNull);
      expect(MikrotikWireless.ccqOrNull('101'), isNull);
    });

    test('معدّل الجهاز أوّلاً؛ وإلّا متوسّط مشتركي الواجهة نفسها؛ وبلا CCQ ⇒ null', () {
      final clients = [cl('wlan1', 55), cl('wlan1', 96), cl('wlan1', 97), cl('wlan2', 10)];
      const own = MikrotikWireless(
          name: 'wlan1', ssid: '', mode: 'ap-bridge', band: '5ghz-a/n', frequency: 5660, channelWidth: 20, txPower: 0,
          disabled: false, running: true, overallTxCcq: 74);
      expect(MikrotikStats.sectorCcq(own, clients), 74, reason: 'ما يحسبه الجهاز (موزوناً بالترافيك)');
      expect(MikrotikStats.sectorCcq(ap, clients), 83, reason: '(55+96+97)/3 = 82.7 — مشتركو wlan2 خارجه');
      expect(MikrotikStats.sectorCcq(ap, [cl('wlan1', 0, rx: 90)]), 90, reason: 'rx-ccq حين لا tx-ccq');
      expect(MikrotikStats.sectorCcq(ap, [cl('wlan1', 0)]), isNull, reason: 'مشتركو SNMP بلا CCQ — لا متوسّط من أصفار');
      expect(MikrotikStats.sectorCcq(ap, const []), isNull);
    });

    test('ليس سكتراً ⇒ لا معدّل: المحطّة والـ60 GHz', () {
      const sta = MikrotikWireless(
          name: 'wlan1', ssid: '', mode: 'station-bridge', band: '5ghz-a/n', frequency: 5180, channelWidth: 20, txPower: 0,
          disabled: false, running: true, overallTxCcq: 91);
      const g60 = MikrotikWireless(
          name: 'wlan60-1', ssid: '', mode: 'ap-bridge', band: '60ghz', frequency: 58320, channelWidth: 2160, txPower: 0,
          disabled: false, running: true);
      expect(MikrotikStats.sectorCcq(sta, [cl('wlan1', 91)]), isNull);
      expect(MikrotikStats.sectorCcq(g60, [cl('wlan60-1', 80)]), isNull);
    });
  });

  group('الجهاز كلّه والخلاصة (للبطاقات والجدول)', () {
    MikrotikStats st({List<MikrotikWireless> wl = const [], List<MikrotikWirelessClient> clients = const [], int? light}) =>
        MikrotikStats(
          cpuLoad: 6, memUsedPercent: 30, memTotalBytes: 64 << 20, memFreeBytes: 40 << 20, uptime: '3w', version: '6.49.22',
          boardName: 'BaseBox 5', architectureName: 'mipsbe', cpuCount: 1, cpuFrequencyMhz: 600, temperature: 41,
          interfaces: const [], pppActiveCount: 0, cpuKnown: true,
          wirelessInterfaces: wl, wirelessClients: clients, clientsRead: true, lightSectorCcq: light,
        );
    const w1 = MikrotikWireless(
        name: 'wlan1', ssid: '', mode: 'ap-bridge', band: '5ghz-a/n', frequency: 5660, channelWidth: 20, txPower: 0,
        disabled: false, running: true, overallTxCcq: 74);
    const w2 = MikrotikWireless(
        name: 'wlan2', ssid: '', mode: 'ap-bridge', band: '5ghz-a/n', frequency: 5180, channelWidth: 20, txPower: 0,
        disabled: false, running: true, overallTxCcq: 90);
    final four = [cl('wlan1', 55), cl('wlan1', 96), cl('wlan1', 97), cl('wlan2', 90)];

    test('sectorCcqAll: كلّ راديو موزوناً بمشتركيه؛ وبلا واجهاتٍ ⇒ رقم القراءة الخفيفة', () {
      expect(st(wl: [w1, w2], clients: four).sectorCcqAll, 78);
      expect(st(light: 66).sectorCcqAll, 66);
      expect(st().sectorCcqAll, isNull);
    });

    test('الخلاصة (DeviceGlance.sectorCcq): المفصّلة من الواجهات والخفيفة من رقمها', () {
      final d = NetworkDevice(
          id: 991201, adminId: 'fixture', name: 'سكتر', type: 'sector', brand: 'mikrotik', ip: '10.0.0.1', port: 8728,
          apiPort: 8728, protocol: 'api', lastStatus: 'online', createdAt: DateTime.utc(2026));
      expect(DeviceVitals.mikrotikResult(d, st(wl: [w1, w2], clients: four), null, detailed: true).detail.glance.sectorCcq, 78);
      expect(DeviceVitals.mikrotikResult(d, st(light: 66), null, detailed: false).detail.glance.sectorCcq, 66);
    });

    testWidgets('البطاقة الكبيرة: «معدّل CCQ» تحت «المتّصلون» للسكتر، ولا سطر بلا رقم', (t) async {
      await loadAppFonts();
      final now = DateTime(2026, 12, 15, 12);
      final d = NetworkDevice(
          id: 991202, adminId: 'fixture', name: 'سكتر العلوه', type: 'sector', brand: 'mikrotik', model: 'RB912UAG-5HPnD',
          ip: '10.0.0.2', port: 8728, apiPort: 8728, protocol: 'api', hasCredentials: true, lastStatus: 'online',
          lastResponseMs: 9, createdAt: DateTime.utc(2026));
      VitalsState state(int? ccq) => VitalsState(
            at: now.subtract(const Duration(seconds: 5)),
            vitals: const [
              Vital(label: 'المعالج', value: '6', unit: '٪', tone: AppTone.success, icon: LucideIcons.cpu300),
              Vital(label: 'الذاكرة', value: '30', unit: '٪', tone: AppTone.success, icon: LucideIcons.memoryStick300),
              Vital(label: 'الحرارة', value: '41', unit: '°', tone: AppTone.success, icon: LucideIcons.thermometer300),
            ],
            detail: DeviceDetail(
              peers: const [
                PeerLink(name: 'ali-home', signal: -61, ccq: 80),
                PeerLink(name: 'noor-shop', signal: -58, ccq: 100),
                PeerLink(name: 'karrar99', signal: -55, ccq: 100),
              ],
              glance: DeviceGlance(peersKnown: true, isAp: true, sectorCcq: ccq),
            ),
          );
      for (final (w, sc) in const [(390.0, 1.0), (320.0, 1.2)]) {
        t.view.physicalSize = Size(w * 2, 3000);
        t.view.devicePixelRatio = 2;
        t.platformDispatcher.textScaleFactorTestValue = sc;
        await t.pumpWidget(MaterialApp(
          theme: ThemeData(fontFamily: AppType.family),
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: SingleChildScrollView(child: DeviceBigCard(device: d, state: state(81), medianMs: 12, now: now))),
          ),
        ));
        await t.pump();
        final foot = find.textContaining('معدّل CCQ');
        expect(foot, findsOneWidget, reason: '$w × $sc');
        expect(t.widget<Text>(foot).data, contains('81'));
        expect(t.takeException(), isNull);
      }
      await t.pumpWidget(MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: SingleChildScrollView(child: DeviceBigCard(device: d, state: state(null), medianMs: 12, now: now))),
        ),
      ));
      await t.pump();
      expect(find.textContaining('معدّل CCQ'), findsNothing);
      t.view.reset();
      t.platformDispatcher.clearAllTestValues();
    });
  });

  group('المايكروتك — القارئ الحقيقيّ مقابل RouterOS وهميّ', () {
    late FakeRouterOs ros;
    setUp(() async {
      ros = FakeRouterOs();
      await ros.start();
    });
    tearDown(() => ros.stop());

    void sector({List<String> ccq = const ['55', '96', '97'], bool monitor = true}) {
      ros.rows['/system/resource/print'] = [
        {'uptime': '3w2d1h', 'version': '6.49.22 (long-term)', 'board-name': 'BaseBox 5', 'cpu-load': '6'},
      ];
      ros.rows['/interface/print'] = [
        {'name': 'ether1', 'type': 'ether', 'running': 'true', 'disabled': 'false'},
        {'name': 'wlan1', 'type': 'wlan', 'running': 'true', 'disabled': 'false'},
      ];
      ros.rows['/interface/wireless/print'] = [
        {'name': 'wlan1', 'mode': 'ap-bridge', 'ssid': 'FastNet-S3', 'frequency': '5660', 'band': '5ghz-a/n',
          'channel-width': '20mhz', 'running': 'true', 'disabled': 'false'},
      ];
      ros.rows['/interface/wireless/registration-table/print'] = [
        for (var i = 0; i < ccq.length; i++)
          {
            'interface': 'wlan1',
            'mac-address': 'E8:29:3A:07:E1:1$i',
            'signal-strength': '-6$i@6Mbps',
            'tx-signal-strength': '-5$i',
            'tx-ccq': ccq[i],
            'tx-rate': '87Mbps',
            'rx-rate': '78Mbps',
            'uptime': '1h2m3s',
          },
      ];
      if (monitor) {
        ros.monitors['/interface/wireless/monitor|wlan1'] = {'overall-tx-ccq': '74', 'registered-clients': '${ccq.length}'};
      }
    }

    Future<MikrotikStats> read() =>
        MikrotikApi.fetchStats(ip: '127.0.0.1', port: ros.port, user: 'admin', pass: 'mt-pass', timeout: const Duration(seconds: 5));

    List<List<String>> monitorAsks() => [for (final s in ros.sentences) if (s.first == '/interface/wireless/monitor') s];

    test('سكترٌ بمشتركين ⇒ «overall-tx-ccq» من monitor بقائمة خصائص صغيرة — قراءةٌ وحدها', () async {
      sector();
      final s = await read();
      final w = s.wirelessInterfaces.single;
      expect(w.overallTxCcq, 74);
      expect(s.sectorCcqOf(w), 74);
      expect(monitorAsks(), hasLength(1));
      expect(monitorAsks().single, containsAll(['=numbers=wlan1', '=once=', '=.proplist=overall-tx-ccq,channel,noise-floor']),
          reason: 'ردٌّ صغير يمرّ بالنفق (الطباعة الكاملة علقت حيّاً عبر الـVPN)');
      expect(ros.forbidden, isEmpty);
    });

    test('monitor مرفوض (أو قديم) ⇒ المعدّل من مشتركيه: (55+96+97)/3 ⇒ 83', () async {
      sector(monitor: false);
      final s = await read();
      final w = s.wirelessInterfaces.single;
      expect(w.overallTxCcq, isNull);
      expect(s.sectorCcqOf(w), 83);
      expect(s.wirelessClients, hasLength(3), reason: 'الرفض لا يُفسد ما بعده (trap ثمّ done)');
    });

    test('سكترٌ بلا مشتركين ⇒ لا monitor ولا معدّل', () async {
      sector(ccq: const []);
      final s = await read();
      expect(monitorAsks(), isEmpty);
      expect(s.sectorCcqOf(s.wirelessInterfaces.single), isNull);
    });

    Future<MikrotikStats> light({required bool ccq}) => MikrotikApi.fetchStatsFor(
        ip: '127.0.0.1', protocol: 'api', apiPort: ros.port, creds: {'user': 'admin', 'pass': 'mt-pass'},
        vitalsOnly: true, sectorCcq: ccq, timeout: const Duration(seconds: 5));

    test('القراءة الخفيفة لسكتر (الجدول والبطاقات): أمران صغيران، والمعدّل موزونٌ بمشتركي كلّ راديو', () async {
      sector();
      ros.rows['/interface/wireless/print']!.add(
          {'name': 'wlan2', 'mode': 'ap-bridge', 'ssid': 'S2', 'band': '5ghz-a/n', 'running': 'true', 'disabled': 'false'});
      ros.monitors['/interface/wireless/monitor|wlan2'] = {'overall-tx-ccq': '90', 'registered-clients': '1'};
      final s = await light(ccq: true);
      expect(s.lightSectorCcq, 78, reason: '(74×3 + 90×1) / 4');
      expect(s.lightSectorClients, 4, reason: 'عدد المشتركين من الردّ نفسه (3 + 1) — بلا أمرٍ جديد');
      expect(s.wirelessInterfaces, isEmpty, reason: 'الخفيفة لا تبني واجهات — أدوار البطاقات وأعلامها كما كانت');
      expect(s.sectorCcqAll, 78);
      expect(ros.asked.where((c) => c.contains('registration-table')), isEmpty, reason: 'بلا جدول المشتركين');
      expect(ros.sentences.firstWhere((x) => x.first == '/interface/wireless/print'),
          contains('=.proplist=name,mode,disabled,frequency,channel-width,band,ssid,master-interface'));
      expect(monitorAsks(), hasLength(2));
      expect(ros.forbidden, isEmpty);
    });

    test('الخفيفة: راديو بثٍّ لم يُرجع عدده ⇒ العدد مجهول (لا عدٌّ ناقص)، والمعدّل كما كان', () async {
      sector();
      ros.rows['/interface/wireless/print']!.add(
          {'name': 'wlan2', 'mode': 'ap-bridge', 'ssid': 'S2', 'band': '5ghz-a/n', 'running': 'true', 'disabled': 'false'});
      ros.monitors['/interface/wireless/monitor|wlan2'] = {'overall-tx-ccq': '90'};
      final s = await light(ccq: true);
      expect(s.lightSectorClients, isNull, reason: 'wlan2 بلا registered-clients: ٣ من مجموعٍ لا نعرفه ليست عدداً');
      expect(s.lightSectorCcq, 74, reason: 'الموزون بمن عُرف عددهم — كما كان قبل العدّ');
    });

    test('الخفيفة: سكترٌ ما عليه أحد ⇒ صفرٌ قاله الجهاز (لا مجهول)، والمعطَّل والمحطّة خارج العدّ', () async {
      sector(ccq: const []);
      ros.rows['/interface/wireless/print']!.addAll([
        {'name': 'wlan2', 'mode': 'ap-bridge', 'ssid': 'off', 'running': 'false', 'disabled': 'true'},
        {'name': 'wlan3', 'mode': 'station-bridge', 'ssid': 'up', 'running': 'true', 'disabled': 'false'},
      ]);
      final s = await light(ccq: true);
      expect(s.lightSectorClients, 0);
      expect(monitorAsks().map((m) => m.firstWhere((w) => w.startsWith('=numbers='))), ['=numbers=wlan1'],
          reason: 'واجهة البثّ المفعّلة وحدها تُسأل');
    });

    test('الخفيفة: لا واجهة بثٍّ (محطّة) ⇒ لا عدد ولا معدّل', () async {
      ros.sxtNano();
      final s = await light(ccq: true);
      expect(s.lightSectorClients, isNull);
      expect(s.lightSectorCcq, isNull);
    });

    test('الخفيفة بلا طلب المعدّل ⇒ لا أمر لاسلكيّ أصلاً (كما كانت)', () async {
      sector();
      final s = await light(ccq: false);
      expect(s.lightSectorCcq, isNull);
      expect(s.lightSectorClients, isNull);
      expect(ros.asked.where((c) => c.startsWith('/interface/wireless')), isEmpty);
    });

    test('التسخين (DeviceVitals.fetch خفيفاً): يطلبه للسكتر وحده، ويصل الخلاصة', () async {
      sector();
      NetworkDevice dev(int id, String type) => NetworkDevice(
            id: id, adminId: 'fixture', name: 'سكتر', type: type, brand: 'mikrotik', model: 'BaseBox 5', ip: '127.0.0.1',
            port: ros.port, apiPort: ros.port, protocol: 'api', lastStatus: 'online', createdAt: DateTime.utc(2026));
      NetworkDevicesApi.debugSeedCredentials(991101, {'user': 'admin', 'pass': 'mt-pass'}, DateTime.now());
      NetworkDevicesApi.debugSeedCredentials(991102, {'user': 'admin', 'pass': 'mt-pass'}, DateTime.now());
      final r = await DeviceVitals.fetch(dev(991101, 'sector'));
      expect(r.detail.glance.sectorCcq, 74);
      // ٢٠ ديسمبر: والعدد معه — القائمة لم تُقرأ ([peersKnown] false) والعدد معروف، فصفّ القائمة يعرضه ويُفرز به.
      expect(r.detail.glance.sectorClients, 3);
      expect(r.detail.glance.peersKnown, isFalse);
      expect(r.detail.peers, isEmpty);
      final m = DeviceRowMetrics.of(r.detail);
      expect((m.connected, m.signal, m.ccq), (3, null, 74), reason: 'متوسّط الإشارة يحتاج القائمة — غيابه null لا رقم');
      ros.asked.clear();
      final router = await DeviceVitals.fetch(dev(991102, 'router'));
      expect(router.detail.glance.sectorCcq, isNull);
      expect(router.detail.glance.sectorClients, isNull);
      expect(ros.asked.where((c) => c.startsWith('/interface/wireless')), isEmpty, reason: 'غير السكتر: الخفيفة كما كانت');
    });

    test('المحطّة (SXT عند المشترك) ⇒ لا معدّل؛ وmonitor يُسأل لقناتها الفعليّة وحدها (إعدادها ليس قناتها)', () async {
      ros.sxtNano();
      final s = await read();
      expect(monitorAsks().single, containsAll(['=numbers=wlan1', '=once=']));
      expect(s.sectorCcqOf(s.wirelessInterfaces.single), isNull);
    });
  });

  group('المايكروتك بالـSNMP («العلوه»)', () {
    Uint8List signed(int v) {
      final out = <int>[];
      var x = v;
      while (true) {
        out.insert(0, x & 0xff);
        final rest = x >> 8;
        final signBit = (x & 0x80) != 0;
        if ((rest == 0 && !signBit) || (rest == -1 && signBit)) break;
        x = rest;
      }
      return Uint8List.fromList(out);
    }

    Uint8List unsigned(int v) {
      final out = <int>[];
      var x = v;
      do {
        out.insert(0, x & 0xff);
        x >>= 8;
      } while (x > 0);
      return Uint8List.fromList(out);
    }

    MapEntry<String, Varbind> i(String oid, int v) => MapEntry(oid, Varbind(oid: oid, rawTag: 0x02, rawBytes: signed(v)));
    MapEntry<String, Varbind> g(String oid, int v) => MapEntry(oid, Varbind(oid: oid, rawTag: 0x42, rawBytes: unsigned(v)));
    MapEntry<String, Varbind> s(String oid, String v) =>
        MapEntry(oid, Varbind(oid: oid, rawTag: 0x04, rawBytes: Uint8List.fromList(utf8.encode(v))));

    Map<String, Varbind> alwa({int? overall}) {
      const rt = MikrotikSnmp.wlRtabEntry;
      const idx = '232.41.58.7.225.24.5'; // E8:29:3A:07:E1:18 على ifIndex 5
      return Map.fromEntries([
        s(MikrotikSnmp.sysDescr, 'RouterOS RB912UAG-5HPnD'),
        s('${MikrotikSnmp.ifName}.5', 'wlan1'),
        i('${MikrotikSnmp.ifType}.5', 71),
        i('${MikrotikSnmp.ifOper}.5', 1),
        s('${MikrotikSnmp.wlApEntry}.4.5', 'FastNet-S3'),
        i('${MikrotikSnmp.wlApEntry}.6.5', 1),
        i('${MikrotikSnmp.wlApEntry}.7.5', 5660),
        s('${MikrotikSnmp.wlApEntry}.8.5', '5660/20/an'),
        if (overall != null) i('${MikrotikSnmp.wlApEntry}.10.5', overall),
        i('$rt.3.$idx', -34),
        i('$rt.19.$idx', -46),
        g('$rt.8.$idx', 87000000),
        g('$rt.9.$idx', 78000000),
      ]);
    }

    test('المشترك بلا CCQ (الـMIB لا يعطيه)، ومعدّل السكتر من جدول نقطة الوصول (.10)', () {
      final st = MikrotikSnmp.build(alwa(overall: 87));
      final w = st.wirelessInterfaces.single;
      final c = st.wirelessClients.single;
      expect(c.txCcq, 0, reason: 'mtxrWlRtabTable بلا عمود CCQ');
      expect(c.signalStrength, -34);
      expect(c.txSignalStrength, -46);
      expect(w.overallTxCcq, 87);
      expect(st.sectorCcqOf(w), 87);
    });

    test('الخفيفة (الجدول والبطاقات): .10 موزوناً بعملاء كلّ راديو (.6)، وبلا .10 ⇒ null', () {
      final st = MikrotikSnmp.build(
          Map.fromEntries([
            s(MikrotikSnmp.sysDescr, 'RouterOS RB912UAG-5HPnD'),
            i('${MikrotikSnmp.wlApEntry}.10.5', 74),
            i('${MikrotikSnmp.wlApEntry}.6.5', 3),
            i('${MikrotikSnmp.wlApEntry}.10.6', 90),
            i('${MikrotikSnmp.wlApEntry}.6.6', 1),
          ]),
          vitalsOnly: true);
      expect(st.lightSectorCcq, 78);
      expect(st.sectorCcqAll, 78);
      expect(st.lightSectorClients, 4, reason: 'عمود العملاء (.6) نفسه: 3 + 1');
      final bare = MikrotikSnmp.build(Map.fromEntries([s(MikrotikSnmp.sysDescr, 'RouterOS x')]), vitalsOnly: true);
      expect(bare.lightSectorCcq, isNull);
      expect(bare.lightSectorClients, isNull, reason: 'العمود لم يُمسح ⇒ مجهول لا صفر');
    });

    test('الخفيفة: عمود العملاء بخانةٍ بلا رقم ⇒ العدد مجهول؛ وبصفرٍ صريح ⇒ صفر', () {
      MikrotikStats light(List<MapEntry<String, Varbind>> more) => MikrotikSnmp.build(
          Map.fromEntries([s(MikrotikSnmp.sysDescr, 'RouterOS RB912UAG-5HPnD'), i('${MikrotikSnmp.wlApEntry}.6.5', 3), ...more]),
          vitalsOnly: true);
      expect(light([s('${MikrotikSnmp.wlApEntry}.6.6', 'n/a')]).lightSectorClients, isNull);
      expect(light([i('${MikrotikSnmp.wlApEntry}.6.6', 0)]).lightSectorClients, 3);
      expect(
          MikrotikSnmp.build(
              Map.fromEntries([s(MikrotikSnmp.sysDescr, 'RouterOS x'), i('${MikrotikSnmp.wlApEntry}.6.5', 0)]),
              vitalsOnly: true).lightSectorClients,
          0);
    });

    test('بلا .10 ⇒ لا معدّل (لا صفرٌ ولا متوسّط من أصفار المشتركين)', () {
      final st = MikrotikSnmp.build(alwa());
      expect(st.sectorCcqOf(st.wirelessInterfaces.single), isNull);
      expect(MikrotikSnmp.build(alwa(overall: 0)).wirelessInterfaces.single.overallTxCcq, isNull);
    });
  });

  group('يوبيكويتي', () {
    UbntStats parse(String mca) => UbntStats.fromMcaStatus(UbntApi.parseMcaStatusForTest(mca));

    test('M بوضع البثّ: «ccq=989» ⇒ معدّل 99 (كما قيس على NanoStation M5)', () {
      final s = parse('deviceName=Alwa,firmwareVersion=XM.v6.1.7,platform=NanoStation M5\n'
          'wlanOpmode=ap\nessid=Tower\nccq=989\nwlanTxRate=125.7\nwlanRxRate=99.7\nwlanConnections=3\nfreq=5745\n');
      expect(s.isAp, isTrue);
      expect(s.wireless!.apCcq, 99);
      expect(s.sectorCcq, 99);
    });

    test('AC بوضع البثّ: لا CCQ له ⇒ لا معدّل — وإن قدّر القديم «CCQ» من السعة', () {
      final s = parse('deviceName=AC,firmwareVersion=XC.v8.7.22,platform=Rocket 5AC Lite\n'
          'wlanOpmode=ap-ptmp-mixed\nessid=Tower\nwlanTxRate=200\nwlanDownlinkCapacity=150000\nwlanConnections=4\n');
      expect(s.isAp, isTrue);
      expect(s.wireless!.ccq, greaterThan(0), reason: 'التقدير القديم من السعة باقٍ للوصلة كما كان');
      expect(s.wireless!.apCcq, 0);
      expect(s.sectorCcq, isNull);
    });

    test('المحطّة: CCQ وصلتها كما كان، ولا «معدّل»', () {
      final s = parse('deviceName=Home,firmwareVersion=XW.v6.3.6,platform=PowerBeam M5\nwlanOpmode=sta\nessid=Tower\nccq=950\n');
      expect(s.isAp, isFalse);
      expect(s.wireless!.ccq, 95);
      expect(s.sectorCcq, isNull);
    });
  });

  group('اللوحتان', () {
    // القياس بخطّ التطبيق الحقيقيّ — خطّ الاختبار الافتراضيّ مربّعٌ بعرض الحرف ولا يقيس شيئاً.
    setUpAll(loadAppFonts);
    var id = 990000;
    NetworkDevice device(int dev, String brand, {String protocol = 'api', int port = 8728}) => NetworkDevice(
          id: dev,
          adminId: 'fixture',
          name: 'العلوه',
          type: 'sector',
          brand: brand,
          model: brand == 'ubnt' ? 'NanoStation M5' : 'RB912UAG-5HPnD',
          ip: '127.0.0.1',
          port: port,
          apiPort: port,
          protocol: protocol,
          lastStatus: 'online',
          createdAt: DateTime.utc(2026),
        );

    void offline() {
      final old = List<Interceptor>.of(ApiClient.dio.interceptors);
      ApiClient.dio.interceptors.clear();
      ApiClient.dio.interceptors
          .add(InterceptorsWrapper(onRequest: (o, h) => h.reject(DioException(requestOptions: o, error: 'offline fixture'))));
      addTearDown(() {
        ApiClient.dio.interceptors.clear(keepImplyContentTypeInterceptor: false);
        ApiClient.dio.interceptors.addAll(old);
      });
    }

    Future<void> pump(WidgetTester t, Widget panel, {double width = 390, double scale = 1.0}) async {
      t.view.physicalSize = Size(width * 2, 8000);
      t.view.devicePixelRatio = 2;
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearAllTestValues);
      await t.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: AppType.family),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(12), child: panel))),
        ),
      ));
      await t.pump();
      for (var i = 0; i < 4; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump();
      }
    }

    Future<void> unmount(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 12));
    }

    MikrotikStats mk({required List<MikrotikWireless> wl, required List<MikrotikWirelessClient> clients}) => MikrotikStats(
          cpuLoad: 6,
          memUsedPercent: 30,
          memTotalBytes: 64 << 20,
          memFreeBytes: 40 << 20,
          uptime: '3w2d1h',
          version: '6.49.22',
          boardName: 'RB912UAG-5HPnD',
          architectureName: 'mipsbe',
          cpuCount: 1,
          cpuFrequencyMhz: 600,
          temperature: 41,
          interfaces: const [
            MikrotikInterface(name: 'ether1', type: 'ether', running: true, disabled: false, rxBytes: 1, txBytes: 1),
            MikrotikInterface(name: 'wlan1', type: 'wlan', running: true, disabled: false, rxBytes: 1, txBytes: 1),
          ],
          pppActiveCount: 0,
          cpuKnown: true,
          wirelessInterfaces: wl,
          wirelessClients: clients,
          clientsRead: true,
        );

    Future<void> mikrotik(WidgetTester t, MikrotikStats s, {bool desk = false}) async {
      offline();
      final dev = ++id;
      DeviceStatsCache.instance.putRaw(dev, s);
      MikrotikApi.debugFetch = () async => s;
      addTearDown(() => MikrotikApi.debugFetch = null);
      NetworkDevicesApi.debugSeedCredentials(dev, {'user': 'admin', 'pass': 'x'}, DateTime.now());
      final Widget live = MikrotikLivePanel(device: device(dev, 'mikrotik'));
      await pump(t, desk ? DesktopScope(child: live) : live, width: desk ? 1260 : 390);
    }

    testWidgets('مايكروتك (الهاتف): «معدّل CCQ» ببطاقة اللاسلكيّ — معدّل الجهاز، ولا سطر للمحطّة', (t) async {
      const own = MikrotikWireless(
          name: 'wlan1', ssid: 'FastNet-S3', mode: 'ap-bridge', band: '5660/20/an', frequency: 5660, channelWidth: 0, txPower: 0,
          disabled: false, running: true, overallTxCcq: 87);
      await mikrotik(t, mk(wl: [own], clients: [cl('wlan1', 0)]));
      expect(find.text('معدّل CCQ'), findsOneWidget);
      expect(find.textContaining('87%'), findsOneWidget);
      await unmount(t);

      const sta = MikrotikWireless(
          name: 'wlan1', ssid: 'Tower', mode: 'station-bridge', band: '5ghz-a/n', frequency: 5180, channelWidth: 20, txPower: 0,
          disabled: false, running: true);
      await mikrotik(t, mk(wl: [sta], clients: [cl('wlan1', 91)]));
      expect(find.text('معدّل CCQ'), findsNothing);
      await unmount(t);
    });

    testWidgets('مايكروتك (الحاسبة): «معدّل CCQ» بحقائق الراديو — متوسّط المشتركين حين لا يُرجعه الجهاز', (t) async {
      await mikrotik(t, mk(wl: [ap], clients: [cl('wlan1', 55, mac: 'E8:29:3A:00:00:01'), cl('wlan1', 96, mac: 'E8:29:3A:00:00:02')]),
          desk: true);
      expect(find.text('معدّل CCQ'), findsOneWidget);
      expect(find.textContaining('76%'), findsWidgets, reason: '(55+96)/2 = 75.5 ⇒ 76');
      await unmount(t);
    });

    Future<void> ubnt(WidgetTester t, UbntStats s, {double width = 390, double scale = 1.0}) async {
      offline();
      final dev = ++id;
      DeviceStatsCache.instance.putRaw(dev, s);
      UbntApi.debugFetch = () async => s;
      addTearDown(() => UbntApi.debugFetch = null);
      NetworkDevicesApi.debugSeedCredentials(dev, {'user': 'u', 'pass': 'p'}, DateTime.now());
      await pump(t, UbntLivePanel(device: device(dev, 'ubnt', protocol: 'ssh', port: 22)), width: width, scale: scale);
    }

    UbntStats u(String mode, {required int ccq, int apCcq = 0}) => UbntStats(
          host: const UbntHost(hostname: 'NSM5', devmodel: 'NanoStation M5', fwversion: 'XM.v6.1.7', uptime: 5000, cpuload: 7, temperature: 0),
          wireless: UbntWireless(
              essid: 'Tower', mode: mode, signal: -58, noise: -95, ccq: ccq, apCcq: apCcq, txRate: 126, rxRate: 104, channel: 0,
              frequency: 5745, distance: 0, chanbw: 20),
          interfaces: const [UbntInterface(ifname: 'eth0', hwaddr: 'F0:9F:C2:9C:36:24', enabled: true, plugged: true, rxBytes: 100, txBytes: 100)],
          memTotalKb: 29616,
          memFreeKb: 10316,
          memBuffersKb: 2400,
        );

    testWidgets('يوبيكويتي: «معدّل CCQ» للبثّ وحده بالبطاقة العلويّة (سطرٌ واحد حتى 320 × 120٪)، والمحطّة تبقى بـ«CCQ» وصلتها',
        (t) async {
      for (final (w, sc) in const [(390.0, 1.0), (320.0, 1.2)]) {
        await ubnt(t, u('ap-ptmp', ccq: 99, apCcq: 99), width: w, scale: sc);
        expect(find.text('معدّل CCQ'), findsOneWidget, reason: '$w × $sc');
        final p = t.renderObject<RenderParagraph>(find.text('معدّل CCQ'));
        expect(p.size.width + 0.5 >= p.getMaxIntrinsicWidth(double.infinity), isTrue, reason: 'منكسر على سطرين: $w × $sc');
        expect(t.takeException(), isNull);
        await unmount(t);
      }

      await ubnt(t, u('ap-ptmp', ccq: 100));
      expect(find.text('معدّل CCQ'), findsNothing, reason: 'AC: تقدير السعة ليس CCQ — لا سطر');
      await unmount(t);

      await ubnt(t, u('sta-ptp', ccq: 95));
      expect(find.text('معدّل CCQ'), findsNothing);
      expect(find.text('CCQ'), findsWidgets, reason: 'مقياس CCQ الوصلة كما كان');
      await unmount(t);
    });
  });
}
