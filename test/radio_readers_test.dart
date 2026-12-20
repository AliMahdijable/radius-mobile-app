import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/mikrotik_api.dart';
import 'package:rad_mysvcs/api/mikrotik_snmp.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/api/snmp_client.dart';
import 'package:rad_mysvcs/api/ubnt_api.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/models/radio_band.dart';
import 'package:rad_mysvcs/screens/network_devices/device_vitals.dart';

import 'support/fake_routeros.dart';

/// راديوات الأجهزة كما يقرؤها كلّ طريق (٢٠ ديسمبر، «تشابك التردّدات»): النطاق من القناة الفعليّة، والضجيج، وما لا يُقرأ
/// يبقى بلا نطاق — لا تردّد إعدادٍ يُعرض كأنّه القناة، ولا عرض «2040».
void main() {
  String bands(Iterable<RadioInfo> rs) => rs.map((r) => '${r.name}:${r.band ?? '—'}').join(' | ');

  group('ميكروتك — الـAPI مقابل RouterOS وهميّ', () {
    late FakeRouterOs ros;
    setUp(() async {
      ros = FakeRouterOs();
      await ros.start();
    });
    tearDown(() => ros.stop());

    void base() {
      ros.rows['/system/resource/print'] = [
        {'uptime': '3w2d1h', 'version': '6.49.19 (long-term)', 'board-name': 'BaseBox 5', 'cpu-load': '6'},
      ];
      ros.rows['/interface/print'] = [
        {'name': 'ether1', 'type': 'ether', 'running': 'true', 'disabled': 'false'},
        {'name': 'wlan1', 'type': 'wlan', 'running': 'true', 'disabled': 'false'},
      ];
    }

    Map<String, String> wlan(String name, String mode,
            {String freq = '5660', String width = '20mhz', String ssid = 'S', bool disabled = false, String? master}) =>
        {
          'name': name,
          'mode': mode,
          'ssid': ssid,
          'frequency': freq,
          'band': '5ghz-a/n',
          'channel-width': width,
          'running': 'true',
          'disabled': '$disabled',
          if (master != null) 'master-interface': master,
        };

    Map<String, String> client(String iface, int i) => {
          'interface': iface,
          'mac-address': 'E8:29:3A:07:E1:1$i',
          'signal-strength': '-6$i@6Mbps',
          'tx-ccq': '90',
          'tx-rate': '87Mbps',
          'rx-rate': '78Mbps',
          'uptime': '1h2m3s',
        };

    Future<MikrotikStats> full() =>
        MikrotikApi.fetchStats(ip: '127.0.0.1', port: ros.port, user: 'admin', pass: 'mt-pass', timeout: const Duration(seconds: 5));
    Future<MikrotikStats> light({bool all = false}) => MikrotikApi.fetchStatsFor(
        ip: '127.0.0.1',
        protocol: 'api',
        apiPort: ros.port,
        creds: {'user': 'admin', 'pass': 'mt-pass'},
        vitalsOnly: true,
        sectorCcq: true,
        allRadios: all,
        timeout: const Duration(seconds: 5));
    List<List<String>> monitorAsks() => [for (final s in ros.sentences) if (s.first == '/interface/wireless/monitor') s];

    test('🚨 «20/40mhz-Ce» عرضه 40 لا 2040، والنطاق من قناة التحكّم واتّجاه الامتداد', () async {
      base();
      ros.rows['/interface/wireless/print'] = [wlan('wlan1', 'ap-bridge', freq: '5180', width: '20/40mhz-Ce')];
      ros.rows['/interface/wireless/registration-table/print'] = [];
      final s = await full();
      final w = s.wirelessInterfaces.single;
      expect(w.channelWidth, 40);
      expect(w.channelWidthRaw, '20/40mhz-Ce');
      expect('${w.radioBand}', '5180/40 [5170–5210]');
      final r = DeviceVitals.mikrotikResult(_dev(1, 'sector', ros.port), s, null, detailed: true);
      expect(r.detail.glance.widthMhz, 40);
      expect(bands(r.detail.radios), 'wlan1:5180/40 [5170–5210]');
      expect(r.detail.radios.single.isAp, isTrue);
      expect(r.detail.radios.single.clients, 0, reason: 'القائمة قُرئت فارغة — صفرٌ قاله الجهاز');
    });

    test('نقطة وصولٍ عليها مشتركون: القناة الفعليّة والضجيج من monitor نفسه (تغلب الإعداد)', () async {
      base();
      ros.rows['/interface/wireless/print'] = [wlan('wlan1', 'ap-bridge', freq: '5180', width: '20/40mhz-XX')];
      ros.rows['/interface/wireless/registration-table/print'] = [client('wlan1', 0), client('wlan1', 1)];
      ros.monitors['/interface/wireless/monitor|wlan1'] = {
        'overall-tx-ccq': '74',
        'channel': '5200/20-eC/an(27dBm)',
        'noise-floor': '-104',
      };
      final s = await full();
      final w = s.wirelessInterfaces.single;
      expect(w.monitorChannel, '5200/20-eC/an(27dBm)');
      expect(w.noiseFloor, -104);
      expect('${w.radioBand}', '5200/40 [5170–5210]', reason: 'الفعليّة: 5200 لأسفل — لا إعداد «5180 XX» المجهول الاتّجاه');
      final r = DeviceVitals.mikrotikResult(_dev(1, 'sector', ros.port), s, null, detailed: true);
      final radio = r.detail.radios.single;
      expect((radio.noise, radio.clients, radio.ccq, radio.isAp), (-104, 2, 74, true));
      expect(r.detail.glance.freqMhz, 5200);
      expect(r.detail.glance.noise, -104);
      expect(ros.forbidden, isEmpty);
    });

    test('المحطّة: تردّد إعدادها ليس قناتها — النطاق من monitor، وبلاه لا نطاق', () async {
      base();
      ros.rows['/interface/wireless/print'] = [wlan('wlan1', 'station-bridge', freq: '5180', width: '20/40mhz-Ce', ssid: 'Tower-7')];
      ros.rows['/interface/wireless/registration-table/print'] = [client('wlan1', 0)];
      ros.monitors['/interface/wireless/monitor|wlan1'] = {'channel': '5745/20-Ce/an', 'noise-floor': '-101dBm'};
      var r = DeviceVitals.mikrotikResult(_dev(2, 'link', ros.port), await full(), null, detailed: true);
      expect(bands(r.detail.radios), 'wlan1:5745/40 [5735–5775]');
      expect((r.detail.radios.single.isAp, r.detail.radios.single.noise, r.detail.radios.single.ssid), (false, -101, 'Tower-7'));
      expect(r.detail.radios.single.clients, isNull, reason: 'المحطّة لا «متّصلون» لها');
      ros.monitors.clear();
      r = DeviceVitals.mikrotikResult(_dev(2, 'link', ros.port), await full(), null, detailed: true);
      expect(bands(r.detail.radios), 'wlan1:—', reason: 'monitor مرفوض ⇒ لا قناة تُدّعى من إعداد 5180');
      expect(r.detail.radios.single.shownFreq, isNull);
    });

    test('الخفيفة (التسخين): راديوات البثّ بقناتها وضجيجها من الأمرين نفسيهما — والافتراضيّة والمعطَّلة والمحطّة خارجها', () async {
      base();
      ros.rows['/interface/wireless/print'] = [
        wlan('wlan1', 'ap-bridge', freq: '5660', width: '20mhz', ssid: 'Sector-1'),
        wlan('wlan2', 'ap-bridge', freq: '5500', width: '20/40mhz-eC', ssid: 'Sector-2'),
        wlan('wlan3', 'ap-bridge', freq: '5660', master: 'wlan1', ssid: 'Backhaul-7'),
        wlan('wlan4', 'ap-bridge', freq: '5300', disabled: true),
        wlan('wlan5', 'station', freq: '5180'),
      ];
      ros.monitors['/interface/wireless/monitor|wlan1'] = {
        'overall-tx-ccq': '74',
        'registered-clients': '3',
        'channel': '5660/20/an(27dBm)',
        'noise-floor': '-107',
      };
      ros.monitors['/interface/wireless/monitor|wlan2'] = {'overall-tx-ccq': '90', 'registered-clients': '1'};
      ros.monitors['/interface/wireless/monitor|wlan3'] = {'registered-clients': '2'};
      final s = await light();
      expect(s.wirelessInterfaces, isEmpty);
      expect(s.lightSectorClients, 6, reason: '3 + 1 + 2 على الافتراضيّة');
      final detail = DeviceVitals.mikrotikResult(_dev(3, 'sector', ros.port), s, null, detailed: false).detail;
      expect(bands(detail.radios), 'wlan1:5660/20 [5650–5670] | wlan2:5500/40 [5470–5510]');
      expect(s.lightRadios.first.noiseFloor, -107);
      // الافتراضيّة ليست راديو — لكنّ مشتركيها وشبكتها على راديو أمّها (بلا أمرٍ جديد: registered-clients من monitor نفسه)
      expect(s.lightRadios.map((w) => '${w.name}:${w.masterInterface}:${w.registeredClients}'), ['wlan1:null:3', 'wlan2:null:1', 'wlan3:wlan1:2']);
      expect(detail.radios.map((r) => r.clients), [5, 1]);
      expect(detail.radios.first.ssids, {'Sector-1', 'Backhaul-7'});
      expect(detail.radios.last.ssids, {'Sector-2'});
      expect((s.lightRadiosPartial, detail.radiosPartial), (true, true), reason: 'محطّة wlan5 المفعّلة لم تُسأل ⇒ القراءة ناقصة');
      expect(monitorAsks().map((m) => m[1]), ['=numbers=wlan1', '=numbers=wlan2', '=numbers=wlan3'], reason: 'المحطّة لا تُسأل بالتسخين');
      expect(ros.asked.where((c) => c.contains('registration-table')), isEmpty);
      expect(ros.forbidden, isEmpty);
    });

    test('شاشة التردّدات (allRadios): المحطّة تُسأل قناتها أيضاً — ولا تدخل عدّ المشتركين ولا المعدّل', () async {
      base();
      ros.rows['/interface/wireless/print'] = [
        wlan('wlan1', 'ap-bridge', freq: '5660'),
        wlan('wlan2', 'station-bridge', freq: '5180', ssid: 'Uplink'),
      ];
      ros.monitors['/interface/wireless/monitor|wlan1'] = {'overall-tx-ccq': '80', 'registered-clients': '4', 'channel': '5660/20/an'};
      ros.monitors['/interface/wireless/monitor|wlan2'] = {'channel': '5805/20/an', 'noise-floor': '-99'};
      final s = await light(all: true);
      expect((s.lightSectorClients, s.lightSectorCcq), (4, 80));
      final detail = DeviceVitals.mikrotikResult(_dev(4, 'link', ros.port), s, null, detailed: false).detail;
      final radios = detail.radios;
      expect(bands(radios), 'wlan1:5660/20 [5650–5670] | wlan2:5805/20 [5795–5815]');
      expect(radios.map((r) => r.isAp), [true, false]);
      expect(radios.map((r) => r.clients), [4, null], reason: 'المحطّة لا «متّصلون» لها');
      expect((s.lightRadiosPartial, detail.radiosPartial), (false, false), reason: 'كلّ راديو مفعّل سُئل');
      expect(monitorAsks(), hasLength(2));
      expect(ros.asked.where((c) => c.contains('registration-table')), isEmpty);
    });

    test('واجهة بثٍّ لم يقل الجهاز عدد مشتركيها ⇒ عدد راديوها مجهول — لا عدٌّ ناقص ولا صفر', () async {
      base();
      ros.rows['/interface/wireless/print'] = [
        wlan('wlan1', 'ap-bridge', freq: '5660'),
        wlan('wlan2', 'ap-bridge', freq: '5660', master: 'wlan1', ssid: 'Guest'),
        wlan('wlan3', 'ap-bridge', freq: '5500'),
      ];
      ros.monitors['/interface/wireless/monitor|wlan1'] = {'registered-clients': '3', 'channel': '5660/20/an'};
      ros.monitors['/interface/wireless/monitor|wlan2'] = {'channel': '5660/20/an'};
      ros.monitors['/interface/wireless/monitor|wlan3'] = {'registered-clients': '0', 'channel': '5500/20/an'};
      final detail = DeviceVitals.mikrotikResult(_dev(5, 'sector', ros.port), await light(), null, detailed: false).detail;
      expect(detail.radios.map((r) => '${r.name}=${r.clients}'), ['wlan1=null', 'wlan3=0']);
      expect(detail.radiosPartial, isFalse);
    });

    test('الكاملة: مشتركو الافتراضيّة يُعدّون من جدول المشتركين على راديو أمّها، وشبكتها معه', () async {
      base();
      ros.rows['/interface/wireless/print'] = [
        wlan('wlan1', 'ap-bridge', freq: '5660', ssid: 'Sector-1'),
        wlan('wlan9', 'ap-bridge', freq: '5660', master: 'wlan1', ssid: 'Backhaul-7'),
      ];
      ros.rows['/interface/wireless/registration-table/print'] = [client('wlan1', 0), client('wlan9', 1), client('wlan9', 2)];
      final r = DeviceVitals.mikrotikResult(_dev(6, 'sector', ros.port), await full(), null, detailed: true);
      expect(r.detail.radios.single.clients, 3);
      expect(r.detail.radios.single.ssids, {'Sector-1', 'Backhaul-7'});
      expect(r.detail.radiosPartial, isFalse);
    });

    test('DeviceVitals.fetch: «radio» يطلب الأمرين لأيّ نوعٍ مسجَّل — وبلاه اللنك كما كان بلا أمرٍ لاسلكيّ', () async {
      base();
      ros.rows['/interface/wireless/print'] = [wlan('wlan1', 'station-bridge', ssid: 'Uplink')];
      ros.monitors['/interface/wireless/monitor|wlan1'] = {'channel': '5805/20-Ce/an', 'noise-floor': '-99'};
      final d = _dev(991201, 'link', ros.port);
      NetworkDevicesApi.debugSeedCredentials(d.id, {'user': 'admin', 'pass': 'mt-pass'}, DateTime.now());
      final plain = await DeviceVitals.fetch(d);
      expect(plain.detail.radios, isEmpty);
      expect(ros.asked.where((c) => c.startsWith('/interface/wireless')), isEmpty, reason: 'التسخين للّنك كما كان');
      final r = await DeviceVitals.fetch(d, radio: true);
      expect(bands(r.detail.radios), 'wlan1:5805/40 [5795–5835]');
      expect(r.detail.glance.peersKnown, isFalse);
      expect(ros.asked.where((c) => c.contains('registration-table')), isEmpty);
    });
  });

  group('ميكروتك — SNMP', () {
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

    MapEntry<String, Varbind> i(String oid, int v) => MapEntry(oid, Varbind(oid: oid, rawTag: 0x02, rawBytes: signed(v)));
    MapEntry<String, Varbind> s(String oid, String v) =>
        MapEntry(oid, Varbind(oid: oid, rawTag: 0x04, rawBytes: Uint8List.fromList(utf8.encode(v))));
    const ap = MikrotikSnmp.wlApEntry;
    const st = MikrotikSnmp.wlStatEntry;

    Map<String, Varbind> tables({String band = '5660/20-Ce/an', int? noise}) => Map.fromEntries([
          s(MikrotikSnmp.sysDescr, 'RouterOS RB912UAG-5HPnD'),
          s('${MikrotikSnmp.ifName}.5', 'wlan1'),
          s('${MikrotikSnmp.ifName}.6', 'wlan2'),
          s('$ap.4.5', 'FastNet-S3'),
          i('$ap.6.5', 3),
          i('$ap.7.5', 5660),
          s('$ap.8.5', band),
          if (noise != null) i('$ap.9.5', noise),
          i('$ap.10.5', 74),
          s('$st.5.6', 'Uplink'),
          i('$st.7.6', 5805),
          s('$st.8.6', '5805/20/an'),
        ]);

    test('الكاملة: عمود «band» يحمل القناة ⇒ العرض والنطاق منه؛ والضجيج (.9) حين يبدو ضجيجاً', () {
      final stats = MikrotikSnmp.build(tables(noise: -105));
      final r = mikrotikRadios(stats, detailed: true);
      expect(bands(r), 'wlan1:5660/40 [5650–5690] | wlan2:5805/20 [5795–5815]');
      expect(stats.wirelessInterfaces.first.channelWidth, 40);
      expect((r.first.noise, r.first.isAp, r.last.isAp), (-105, true, false));
      expect(mikrotikRadios(MikrotikSnmp.build(tables(noise: 3)), detailed: true).first.noise, isNull, reason: 'ليس ضجيجاً ⇒ مجهول');
    });

    test('عمود «band» اسم نطاقٍ لا قناة («5ghz-a/n») ⇒ التردّد يُعرض والنطاق مجهول — لا عرض مخترع', () {
      final r = mikrotikRadios(MikrotikSnmp.build(tables(band: '5ghz-a/n')), detailed: true).first;
      expect(r.band, isNull);
      expect(r.shownFreq, 5660);
    });

    test('لا يقول الـSNMP من الافتراضيّ: صفّا بثٍّ بالقناة نفسها تماماً = راديو واحد بشبكتيه ومشتركيه — لا «راديوان على قناةٍ واحدة»', () {
      Map<String, Varbind> two(String band2, {int freq2 = 5660}) => Map.fromEntries([
            s(MikrotikSnmp.sysDescr, 'RouterOS RB912UAG-5HPnD'),
            s('${MikrotikSnmp.ifName}.5', 'wlan1'),
            s('${MikrotikSnmp.ifName}.7', 'wlan7'),
            s('$ap.4.5', 'FastNet-S3'),
            i('$ap.6.5', 3),
            i('$ap.7.5', 5660),
            s('$ap.8.5', '5660/20-Ce/an'),
            s('$ap.4.7', 'Guest'),
            i('$ap.6.7', 2),
            i('$ap.7.7', freq2),
            s('$ap.8.7', band2),
          ]);
      final same = mikrotikRadios(MikrotikSnmp.build(two('5660/20-Ce/an'), vitalsOnly: true), detailed: false);
      expect(bands(same), 'wlan1:5660/40 [5650–5690]');
      expect(same.single.clients, 5);
      expect(same.single.ssids, {'FastNet-S3', 'Guest'});
      // قناةٌ أخرى أو امتدادٌ آخر ⇒ راديوان حقيقيّان، كلٌّ بعدده
      final other = mikrotikRadios(MikrotikSnmp.build(two('5700/20/an', freq2: 5700), vitalsOnly: true), detailed: false);
      expect(bands(other), 'wlan1:5660/40 [5650–5690] | wlan7:5700/20 [5690–5710]');
      expect(other.map((r) => r.clients), [3, 2]);
      final otherExt = mikrotikRadios(MikrotikSnmp.build(two('5660/20-eC/an'), vitalsOnly: true), detailed: false);
      expect(otherExt, hasLength(2), reason: 'التردّد نفسه بامتدادٍ آخر ليس واجهةً افتراضيّة');
    });

    test('الخفيفة: بلا الجدولين لا راديوات؛ ومعهما (شاشة التردّدات) الراديوات نفسها بلا جدول المشتركين', () {
      final none = MikrotikSnmp.build(Map.fromEntries([s(MikrotikSnmp.sysDescr, 'RouterOS x'), i('$ap.10.5', 74), i('$ap.6.5', 3)]),
          vitalsOnly: true);
      expect(none.lightRadios, isEmpty);
      expect((none.lightSectorCcq, none.lightSectorClients), (74, 3));
      final stats = MikrotikSnmp.build(tables(), vitalsOnly: true);
      expect(stats.wirelessInterfaces, isEmpty);
      expect(bands(mikrotikRadios(stats, detailed: false)), 'wlan1:5660/40 [5650–5690] | wlan2:5805/20 [5795–5815]');
    });
  });

  group('يوبيكويتي', () {
    UbntStats parse(String mca) => UbntStats.fromMcaStatus(UbntApi.parseMcaStatusForTest(mca));
    const head = 'deviceName=PB,firmwareVersion=XW.v6.3.11,platform=PowerBeam M5 400\n';

    test('mca-status يكتب المركز: PowerBeam M5 ‏freq=5810 · centerFreq=5820 · chanbw=40 ⇒ 5800–5840 (كما قيس حيّاً)', () {
      final s = parse('${head}wlanOpmode=ap\nessid=Link\nfreq=5810\ncenterFreq=5820\nchanbw=40\nnoise=-97\n');
      expect(s.wireless!.centerFreq, 5820);
      expect('${s.wireless!.radioBand}', '5810/40 [5800–5840]');
    });

    test('بلا مركز: عرض 20 مؤكَّد، وعرض 40 اتّجاهه مجهول (لا يُدّعى)', () {
      expect('${parse('${head}wlanOpmode=ap\nessid=Link\nfreq=5700\nchanbw=20\n').wireless!.radioBand}', '5700/20 [5690–5710]');
      final b = parse('${head}wlanOpmode=ap\nessid=Link\nfreq=5700\nchanbw=40\n').wireless!.radioBand!;
      expect('$b', '5700/40 [5670–5730]?');
      expect(b.exact, isFalse);
    });

    test('بلا تردّدٍ أو بلا عرض ⇒ لا نطاق', () {
      final noFreq = parse('${head}wlanOpmode=ap\nessid=Link\nchanbw=20\n').wireless!;
      final noWidth = parse('${head}wlanOpmode=ap\nessid=Link\nfreq=5700\n').wireless!;
      expect((noFreq.radioBand, noWidth.radioBand), (null, null));
      expect(noWidth.frequency, 5700, reason: 'التردّد يُعرض وحده');
    });
  });

  group('قراءة الخادم (وضع VPN) وخلاصةٌ بلا واجهات', () {
    test('التردّد قناة تحكّم: 20 مؤكَّد، و40 اتّجاهه مجهول، وعرضٌ غير معقول («2040») ⇒ التردّد وحده بلا نطاق', () {
      RadioInfo one(DeviceGlance g) => radiosFromGlance(g, clients: 7).single;
      expect('${one(const DeviceGlance(freqMhz: 5660, widthMhz: 20, isAp: true)).band}', '5660/20 [5650–5670]');
      final wide = one(const DeviceGlance(freqMhz: 5660, widthMhz: 40, isAp: true, noise: -96, sectorCcq: 88));
      expect('${wide.band}', '5660/40 [5630–5690]?');
      expect((wide.noise, wide.clients, wide.ccq, wide.isAp), (-96, 7, 88, true));
      final odd = one(const DeviceGlance(freqMhz: 5660, widthMhz: 2040));
      expect(odd.band, isNull);
      expect(odd.shownFreq, 5660);
      expect('${one(const DeviceGlance(freqMhz: 60480, widthMhz: 2160)).band}', '60480/2160 [59400–61560]');
      expect(radiosFromGlance(const DeviceGlance(widthMhz: 20)), isEmpty, reason: 'بلا تردّد لا راديو');
    });
  });
}

NetworkDevice _dev(int id, String type, int port) => NetworkDevice(
      id: id,
      adminId: 'fixture',
      name: 'جهاز $id',
      type: type,
      brand: 'mikrotik',
      model: 'BaseBox 5',
      ip: '127.0.0.1',
      port: port,
      apiPort: port,
      protocol: 'api',
      lastStatus: 'online',
      createdAt: DateTime.utc(2026),
    );
