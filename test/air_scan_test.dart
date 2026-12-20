import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/mikrotik_air_scan.dart';
import 'package:rad_mysvcs/api/mikrotik_api.dart';
import 'package:rad_mysvcs/models/air_scan.dart';
import 'package:rad_mysvcs/models/radio_band.dart';

import 'support/fake_routeros.dart';

/// «فحص الجوّ» — المرحلة الثانية من «تشابك التردّدات» (٢٠ ديسمبر): القراءة من صفوف الجهاز والحساب، ثمّ القارئ أمام
/// RouterOS وهميّ يردّ بالصيغ التي التُقطت حيّةً من سكترَي المالك الفارغين (BaseBox 5 · 6.49.19): `scan` بأقسامه المتكرّرة
/// (والخلفيّ بلا nf/snr)، و`frequency-monitor` بنسبٍ لحظيّة تتبدّل بين الأقسام.
void main() {
  Map<String, String> net(String addr, String ch, int sig, {String ssid = 'x', int? nf, int? snr, String? ros}) => {
        'address': addr,
        'ssid': ssid,
        'channel': ch,
        'sig': '$sig',
        if (nf != null) 'nf': '$nf',
        if (snr != null) 'snr': '$snr',
        if (ros != null) 'radio-name': 'R$addr',
        if (ros != null) 'routeros-version': ros,
      };
  Map<String, String> use(int f, String pct, {int nf = -100}) => {'freq': '$f', 'use': pct, 'nf': '$nf'};

  group('القراءة من صفوف الجهاز', () {
    test('scan: الشبكة مرّةً واحدة بعنوانها ولو تكرّرت بالأقسام — أقوى إشارةٍ رُئيت، ومن الأقوى', () {
      final rows = [
        {...net('AA:01', '5210/20/an', -62, nf: -100, snr: 38, ros: '6.49.19'), '.section': '1'},
        {...net('AA:02', '5265/20-Ce/an', -70, nf: -100, snr: 30, ros: '6.42.12'), '.section': '1'},
        {...net('AA:01', '5210/20/an', -63, nf: -100, snr: 37, ros: '6.49.19'), '.section': '2'},
        {...net('aa:02', '5265/20-Ce/an', -68, nf: -101, snr: 33, ros: '6.42.12'), '.section': '2'},
        {...net('AA:03', '5220/20-eeCe/ac', -82), '.section': '2'},
      ];
      final got = AirScan.networksFromRows(rows);
      expect(got.map((n) => '${n.bssid} ${n.channel} ${n.signal} ×${n.seen}'),
          ['AA:01 5210/20/an -62 ×2', 'AA:02 5265/20-Ce/an -68 ×2', 'AA:03 5220/20-eeCe/ac -82 ×1']);
      expect('${got[1].band}', '5265/40 [5255–5295]');
      expect('${got[2].band}', '5220/80 [5170–5250]', reason: 'eeCe: التحكّم ثالث أربع قطع');
      expect((got[0].noise, got[0].snr, got[0].routerOs), (-100, 38, '6.49.19'));
      expect((got[2].noise, got[2].snr, got[2].routerOs), (null, null, null), reason: 'غير ميكروتك، وبلا ضجيج');
    });

    test('scan الخلفيّ: بلا nf/snr — تبقى مجهولة لا صفراً؛ وصفٌّ بلا عنوان أو بإشارةٍ غير معقولة لا يخترع شيئاً', () {
      final got = AirScan.networksFromRows([
        net('AA:01', '5210/20/an', -62, ros: '6.49.19'),
        {'ssid': 'بلا عنوان', 'channel': '5300/20/an', 'sig': '-60'},
        net('AA:04', '5ghz-a/n', 0),
      ]);
      expect(got.map((n) => n.bssid), ['AA:01', 'AA:04']);
      expect((got[0].noise, got[0].snr), (null, null));
      expect((got[1].signal, got[1].band), (null, null), reason: 'إشارة «0» ليست إشارة، و«5ghz-a/n» ليست قناة');
    });

    test('frequency-monitor: متوسّطٌ وذروة بين الأقسام (5200: 55.7٪ ثمّ 6.6٪ كما قيس)، بترتيب التردّد', () {
      final got = AirScan.usageFromRows([
        {...use(5205, '14.2'), '.section': '1'},
        {...use(5200, '55.7'), '.section': '1'},
        {...use(5200, '6.6', nf: -98), '.section': '2'},
        {...use(5205, '2.5'), '.section': '2'},
        {...use(5210, '8'), '.section': '2'},
        {'freq': '5215', 'use': '', 'nf': '-100'},
        {'freq': '', 'use': '12'},
      ]);
      expect(got.map((u) => u.freqMhz), [5200, 5205, 5210]);
      expect(got[0].avgPct, closeTo(31.15, 0.001));
      expect((got[0].peakPct, got[0].samples, got[0].noise), (55.7, 2, -99));
      expect((got[2].avgPct, got[2].peakPct, got[2].samples), (8.0, 8.0, 1));
    });
  });

  group('أهدأ القنوات', () {
    // قياسٌ على 5200–5300 كلّ 5: كلّه 40٪ إلّا أوديةً — كلّ وادٍ يهدأ فيه مركزه ±10 (خمس قراءات: ما تغطّيه قناة 20)
    List<AirUse> flat(Map<int, double> valleys, {int lo = 5200, int hi = 5300, double base = 40}) {
      final v = <int, double>{};
      for (final e in valleys.entries) {
        for (var d = -10; d <= 10; d += 5) {
          v[e.key + d] = math.min(v[e.key + d] ?? double.infinity, e.value);
        }
      }
      return [for (var f = lo; f <= hi; f += 5) AirUse(freqMhz: f, avgPct: v[f] ?? base, peakPct: (v[f] ?? base) + 5, noise: -100)];
    }
    AirScan scan(List<AirUse> usage, {List<AirNetwork> networks = const [], RadioBand? own}) =>
        AirScan(at: DateTime(2026, 12, 20), iface: 'wlan1', own: own, usage: usage, networks: networks);

    test('🚨 قراءةٌ يتيمة هادئة بجوار مزدحمة لا تُصدَّق (قيس حيّاً: 5290 = 22٪ · 5295 = 0٪ · 5300 = 5٪) — انشغال القناة أعلى ما يتراكب معها', () {
      final live = [
        for (final (f, a) in [(5280, 24.0), (5285, 7.0), (5290, 22.0), (5295, 0.0), (5300, 5.0), (5305, 6.0), (5310, 4.0), (5315, 25.0)])
          AirUse(freqMhz: f, avgPct: a, peakPct: a + 3),
      ];
      final s = scan(live);
      expect(s.useOf(RadioBand.centered(5295, 20))!.usePct, 22.0, reason: 'لا 0٪: قناة 20 حول 5295 تغطّي 5285–5305');
      expect(s.useOf(RadioBand.centered(5300, 20))!.usePct, 22.0);
      expect(s.useOf(RadioBand.centered(5305, 20))!.usePct, 25.0);
      expect(s.useOf(RadioBand.centered(5320, 20)), isNull, reason: 'مركزها لم يُقَس');
      final best = s.quietest(RadioBand.centered(5745, 20), max: 1).single;
      expect(best.usePct, greaterThanOrEqualTo(22.0), reason: 'لا قناة «فارغة» من قراءةٍ واحدة');
    });

    test('قناة 20: أقلّ انشغالٍ أوّلاً، والمقترحات لا تتراكب فيما بينها', () {
      final s = scan(flat({5225: 4, 5270: 6, 5275: 2, 5280: 9}));
      final picks = s.quietest(RadioBand.centered(5300, 20));
      expect(picks.map((p) => '$p'), [
        '5275/20 use=2.0 n=0',
        '5225/20 use=4.0 n=0',
        '5255/20 use=40.0 n=0',
      ], reason: '5270 و5280 يتراكبان مع 5275 المختارة ⇒ يُتركان؛ والثالث من المتعادلات أقربها لقناته (5300) ممّا لا يتراكب معها');
      expect(s.quietest(RadioBand.centered(5300, 20), max: 30).any((p) => p.band.possibleOverlap(RadioBand.centered(5300, 20)) > 0), isFalse,
          reason: 'إزاحة 5 MHz عن قناته ليست «قناةً أخرى»');
      expect(picks.first.peakPct, 7.0);
    });

    test('قناة 40 (لأعلى): أسوأ قطعتَيها هو انشغالها — وقطعةٌ خارج القياس ⇒ لا تُقترح', () {
      final s = scan(flat({5220: 3, 5240: 5, 5260: 6, 5280: 30}));
      final like = RadioBand.fromMikrotikConfig(5745, '20/40mhz-Ce')!;
      final picks = s.quietest(like, max: 1);
      expect('${picks.single.band}', '5220/40 [5210–5250]');
      expect(picks.single.usePct, 5.0, reason: 'أسوأ القطعتين (5220: 3٪ و5240: 5٪)');
      // 5290 لأعلى تحتاج قطعة 5310 — خارج 5200–5300 المقيس
      expect(s.useOf(RadioBand.fromMikrotikConfig(5290, '20/40mhz-Ce')!), isNull);
      expect(s.useOf(RadioBand.fromMikrotikConfig(5280, '20/40mhz-Ce')!)!.usePct, 40.0);
    });

    test('ما يتراكب مع أجهزة الوكيل القريبة لا يُقترح؛ وما يشغله جهازه ببرجٍ آخر يُقترح بعلامته — القياس هو الحكم', () {
      var s = scan(flat({5225: 4, 5275: 2}));
      final like = RadioBand.centered(5300, 20);
      final near = s.quietest(like, avoid: [RadioBand.centered(5280, 20)]);
      expect(near.first.band.controlMhz, 5225, reason: '5275 تتراكب مع سكتره على 5280');
      String tag(AirPick p) => '${p.band.controlMhz}${p.usedElsewhere ? '*' : ''}';
      // أهدأ بدرجة (2٪ مقابل 4٪): تتقدّم ولو استعملها برجه الآخر — لم يُسمع هنا
      expect(s.quietest(like, elsewhere: [RadioBand.centered(5275, 20)], max: 2).map(tag), ['5275*', '5225']);
      // الدرجة نفسها (3.5٪ و4٪): الفارغ من أجهزته كلّها يتقدّم
      s = scan(flat({5225: 4, 5275: 3.5}));
      expect(s.quietest(like, elsewhere: [RadioBand.centered(5275, 20)], max: 2).map(tag), ['5225', '5275*']);
    });

    test('الشبكات المتراكبة مع المقترح تُعدّ بأقواها — وقناته الحاليّة مرجعٌ لا اقتراح', () {
      final nets = AirScan.networksFromRows([
        net('AA:01', '5230/20/an', -74),
        net('AA:02', '5220/20-Ce/an', -66),
        net('AA:03', '5290/20/an', -60),
      ]);
      final own = RadioBand.centered(5300, 20);
      final s = scan(flat({5225: 4}), networks: nets, own: own);
      final p = s.quietest(own, max: 1).single;
      expect((p.band.controlMhz, p.neighbors, p.strongest), (5225, 2, -66));
      expect(s.quietest(own, max: 30).any((x) => x.band.controlMhz == 5300), isFalse);
      final now = s.useOf(own)!;
      expect((now.usePct, s.over(own).single.signal), (40.0, -60));
    });

    test('فرقٌ دون ثلاث نقاط لا يُفاضَل به: القناة بلا شبكةٍ قويّة مرئيّة تتقدّم — وفرقٌ أكبر يغلب', () {
      final nets = AirScan.networksFromRows([net('AA:01', '5225/20/an', -60)]);
      // 5225: 4٪ وعليها شبكةٌ قويّة (−60) · 5275: 5٪ بلا شبكة ⇒ 5275 أوّلاً (الدرجة نفسها)
      var s = scan(flat({5225: 4, 5275: 5}), networks: nets);
      expect(s.quietest(RadioBand.centered(5300, 20), max: 2).map((p) => p.band.controlMhz), [5275, 5225]);
      // 5275: 12٪ ⇒ درجةٌ أعلى: الأهدأ فعلاً يتقدّم ولو عليه شبكة
      s = scan(flat({5225: 4, 5275: 12}), networks: nets);
      expect(s.quietest(RadioBand.centered(5300, 20), max: 2).map((p) => p.band.controlMhz), [5225, 5275]);
    });

    test('فحصٌ خلفيّ (بلا قياس انشغال) ⇒ لا اقتراح يُخترع — والتغطية مجهولة', () {
      final s = scan(const [], networks: AirScan.networksFromRows([net('AA:01', '5230/20/an', -74)]));
      expect(s.quietest(RadioBand.centered(5300, 20)), isEmpty);
      expect(s.covered, isNull);
      expect(scan(flat({})).covered, (low: 5200, high: 5300));
    });
  });

  group('حال الراديو قبل الفحص', () {
    test('قائمة المسح: مدىً واحد يُقرأ ومدّة القياس منه (أربع مرّاتٍ عليه، 12–26 ث) — و«default» أو ما لا يُعرف طوله 22 ثانية', () {
      const a = AirRadioState(name: 'wlan1', isAp: true, scanList: '5200-5400', protocol: '802.11');
      expect((a.scanRange, a.monitorFor.inSeconds, a.backgroundOk), ((low: 5200, high: 5400), 12, true));
      expect(const AirRadioState(name: 'wlan1', isAp: true, scanList: '5200-5300').monitorFor.inSeconds, 12, reason: 'لا أقلّ من 12: القراءة لحظيّة');
      const wide = AirRadioState(name: 'wlan1', isAp: true, scanList: '4920-6100', protocol: 'nv2');
      expect((wide.monitorFor.inSeconds, wide.backgroundOk), (26, false));
      for (final raw in ['default', '5180,5200,5220', '', '5400-5200']) {
        final r = AirRadioState(name: 'wlan1', isAp: true, scanList: raw);
        expect((r.scanRange, r.monitorFor.inSeconds), (null, 22), reason: raw);
      }
    });

    test('منفذ الـAPI: المسجَّل إن كان له، و8728 لجهازٍ مسجَّلٍ بالويب أو SSH', () {
      expect(MikrotikAirScan.apiPortOf(protocol: 'api', apiPort: 8728), 8728);
      expect(MikrotikAirScan.apiPortOf(protocol: 'api', apiPort: 8080), 8080);
      expect(MikrotikAirScan.apiPortOf(protocol: 'api'), 8728);
      expect(MikrotikAirScan.apiPortOf(protocol: 'ssh', apiPort: 2222), 8728);
      expect(MikrotikAirScan.apiPortOf(protocol: 'api', apiPort: 443), 8728);
    });
  });

  group('القارئ — أمام RouterOS وهميّ بالصيغ الحيّة', () {
    late FakeRouterOs ros;
    setUp(() async {
      ros = FakeRouterOs();
      await ros.start();
    });
    tearDown(() => ros.stop());

    Map<String, String> wlan(String name, String mode, {String freq = '5385', String scan = '5200-5400', String? master, bool disabled = false}) => {
          'name': name,
          'mode': mode,
          'disabled': '$disabled',
          'running': 'true',
          'frequency': freq,
          'channel-width': '20mhz',
          'band': '5ghz-a/n',
          'scan-list': scan,
          'wireless-protocol': 'any',
          if (master != null) 'master-interface': master,
        };
    void sector({int clients = 0, String protocol = '802.11'}) {
      ros.rows['/interface/wireless/print'] = [wlan('wlan1', 'ap-bridge')];
      ros.monitors['/interface/wireless/monitor|wlan1'] = {
        'status': 'running-ap',
        'channel': '5385/20/an',
        'registered-clients': '$clients',
        'wireless-protocol': protocol,
      };
    }

    Map<String, dynamic> creds() => {'user': 'admin', 'pass': 'mt-pass'};
    Future<List<AirRadioState>> radios() => MikrotikAirScan.radios(ip: '127.0.0.1', protocol: 'api', apiPort: ros.port, creds: creds());
    Future<AirScan> run(AirRadioState r, {bool background = false, void Function(AirScanStep, Duration)? onStep}) =>
        MikrotikAirScan.run(ip: '127.0.0.1', protocol: 'api', apiPort: ros.port, creds: creds(), radio: r, background: background, onStep: onStep);
    List<String> words(String cmd) => [for (final s in ros.sentences) if (s.first == cmd) s.skip(1).join(' ')];

    test('الحال قبل الفحص: القناة الفعليّة والمتّصلون وقائمة المسح والبروتوكول العامل — قراءةٌ وحدها', () async {
      sector(clients: 7);
      final r = (await radios()).single;
      expect((r.name, r.isAp, '${r.band}', r.clients, r.scanList, r.protocol, r.backgroundOk),
          ('wlan1', true, '5385/20 [5375–5395]', 7, '5200-5400', '802.11', true));
      expect(ros.asked, ['/interface/wireless/print', '/interface/wireless/monitor']);
      expect(ros.forbidden, isEmpty);
    });

    test('متّصلو الواجهة الافتراضيّة على راديو أمّها — وواحدةٌ بلا رقم ⇒ العدد مجهول؛ والمعطَّلة خارجها', () async {
      ros.rows['/interface/wireless/print'] = [
        wlan('wlan1', 'ap-bridge'),
        wlan('wlan9', 'ap-bridge', master: 'wlan1'),
        wlan('wlan2', 'station-bridge', freq: '5180'),
        wlan('wlan3', 'ap-bridge', disabled: true),
      ];
      ros.monitors['/interface/wireless/monitor|wlan1'] = {'status': 'running-ap', 'channel': '5385/20/an', 'registered-clients': '4', 'wireless-protocol': '802.11'};
      ros.monitors['/interface/wireless/monitor|wlan9'] = {'status': 'running-ap', 'registered-clients': '2'};
      ros.monitors['/interface/wireless/monitor|wlan2'] = {'status': 'connected-to-ess', 'channel': '5805/20-Ce/an', 'wireless-protocol': 'nv2'};
      var got = await radios();
      expect(got.map((r) => '${r.name}:${r.isAp}:${r.clients}:${r.band?.controlMhz}:${r.protocol}'),
          ['wlan1:true:6:5385:802.11', 'wlan2:false:null:5805:nv2']);
      ros.monitors['/interface/wireless/monitor|wlan9'] = {'status': 'running-ap'};
      got = await radios();
      expect(got.first.clients, isNull, reason: 'عدٌّ ناقص رقمٌ يكذب');
    });

    test('🚨 الفحص الكامل: انشغال التردّدات ثمّ الشبكات — أمران مؤقّتان بمدّتهما، ولا كتابة على الجهاز', () async {
      sector();
      ros.timed['/interface/wireless/frequency-monitor|wlan1'] = [
        [use(5200, '55.7'), use(5205, '14.2'), use(5210, '8')],
        [use(5200, '6.6'), use(5205, '2.5'), use(5210, '22.3')],
      ];
      ros.timed['/interface/wireless/scan|wlan1'] = [
        [net('AA:01', '5210/20/an', -62, nf: -100, snr: 38, ros: '6.49.19')],
        [net('AA:01', '5210/20/an', -63, nf: -100, snr: 37, ros: '6.49.19'), net('AA:02', '5205/20-Ce/an', -78, nf: -101, snr: 23)],
      ];
      final steps = <String>[];
      final r = (await radios()).single;
      final s = await run(r, onStep: (st, d) => steps.add('${st.name}:${d.inSeconds}'));
      expect(steps, ['usage:12', 'networks:8', 'verify:1']);
      expect(s.usage.map((u) => u.freqMhz), [5200, 5205, 5210]);
      expect(s.usage[0].avgPct, closeTo(31.15, 0.001));
      expect(s.usage.map((u) => u.peakPct), [55.7, 14.2, 22.3]);
      expect(s.usage[1].avgPct, closeTo(8.35, 0.001));
      expect(s.networks.map((n) => '${n.bssid}@${n.signal}'), ['AA:01@-62', 'AA:02@-78']);
      expect((s.background, s.iface, '${s.own}', s.scanList, s.clientsBefore, s.backOnChannel), (false, 'wlan1', '5385/20 [5375–5395]', '5200-5400', 0, true));
      expect(words('/interface/wireless/frequency-monitor'), ['=number=wlan1 =duration=12']);
      expect(words('/interface/wireless/scan'), ['=number=wlan1 =duration=8']);
      expect(ros.asked.toSet(), {
        '/interface/wireless/print',
        '/interface/wireless/monitor',
        '/interface/wireless/frequency-monitor',
        '/interface/wireless/scan',
      });
      expect(ros.forbidden, isEmpty, reason: 'لا set ولا add ولا remove — قائمة المسح تُقرأ كما هي');
      expect(ros.asked.where((c) => c.contains('registration-table')), isEmpty);
    });

    test('الفحص الخلفيّ: أمرٌ واحد `background=yes` بلا قياس انشغال — و802.11 وحده', () async {
      sector(clients: 12);
      ros.timed['/interface/wireless/scan|wlan1'] = [
        [net('AA:01', '5210/20/an', -62, ros: '6.49.19')],
      ];
      final r = (await radios()).single;
      final s = await run(r, background: true);
      expect(s.usage, isEmpty);
      expect((s.background, s.networks.single.noise, s.clientsBefore), (true, null, 12));
      expect(words('/interface/wireless/scan'), ['=number=wlan1 =duration=8 =background=yes']);
      expect(ros.asked.contains('/interface/wireless/frequency-monitor'), isFalse);

      sector(protocol: 'nv2');
      final nv2 = (await radios()).single;
      await expectLater(run(nv2, background: true),
          throwsA(isA<MikrotikException>().having((e) => e.message, 'message', contains('802.11'))));
    });

    test('لا شبكة مرئيّة ولا صفّ حتى نهاية المدّة: نتيجةٌ فارغة لا مهلة — العميل ينتظر مدّة الأمر', () async {
      sector();
      ros.timedGap = const Duration(milliseconds: 250);
      ros.timed['/interface/wireless/frequency-monitor|wlan1'] = [[use(5200, '3')]];
      ros.timed['/interface/wireless/scan|wlan1'] = [[]];
      final s = await run((await radios()).single);
      expect(s.networks, isEmpty);
      expect(s.usage.single.freqMhz, 5200);
    });

    test('الراديو لم يعد لقناته بعد الفحص ⇒ يُقال (backOnChannel false) — لا يُفترض أنّه عاد', () async {
      sector();
      ros.timed['/interface/wireless/frequency-monitor|wlan1'] = [[use(5200, '3')]];
      ros.timed['/interface/wireless/scan|wlan1'] = [[]];
      final r = (await radios()).single;
      ros.monitors['/interface/wireless/monitor|wlan1'] = {'status': 'searching-for-network', 'channel': '5385/20/an'};
      expect((await run(r)).backOnChannel, isFalse);
      ros.monitors['/interface/wireless/monitor|wlan1'] = {'status': 'running-ap', 'channel': '5500/20/an'};
      expect((await run(r)).backOnChannel, isFalse, reason: 'قناةٌ أخرى');
      ros.monitors.remove('/interface/wireless/monitor|wlan1');
      expect((await run(r)).backOnChannel, isNull, reason: 'تعذّر التحقّق ⇒ مجهول');
    });

    test('الجهاز يرفض الفحص: رسالته تصل كما هي؛ واسم واجهةٍ بحروفٍ غير لاتينيّة لا يُرسل أصلاً', () async {
      sector();
      ros.timedTraps['/interface/wireless/frequency-monitor|wlan1'] = 'failure: interface is not running';
      await expectLater(run((await radios()).single), throwsA(predicate((e) => '$e'.contains('interface is not running'))));
      final before = ros.asked.length;
      await expectLater(
          run(const AirRadioState(name: 'واي فاي 1', isAp: true, protocol: '802.11')), throwsA(isA<MikrotikException>()));
      expect(ros.asked.length, before, reason: 'لم يُرسل شيء');
    });

    test('SNMP لا يفحص، ومنفذ API مقفول يُقال بوضوح', () async {
      expect(() => MikrotikAirScan.radios(ip: '127.0.0.1', protocol: 'snmp', creds: {'community': 'public'}),
          throwsA(isA<MikrotikException>().having((e) => e.message, 'message', contains('SNMP'))));
      final port = ros.port;
      await ros.stop();
      await expectLater(MikrotikAirScan.radios(ip: '127.0.0.1', protocol: 'api', apiPort: port, creds: creds()),
          throwsA(isA<MikrotikException>().having((e) => e.message, 'message', contains('منفذ الـAPI'))));
      await ros.start();
    });

    test('جهازٌ بلا واجهات wireless (حزمة wifi الجديدة): يُقال — لا قائمةٌ فارغة', () async {
      await expectLater(radios(), throwsA(isA<MikrotikException>().having((e) => e.message, 'message', contains('wireless'))));
    });
  });
}
