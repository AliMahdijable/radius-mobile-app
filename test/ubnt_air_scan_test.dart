import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/ubnt_air_scan.dart';
import 'package:rad_mysvcs/api/ubnt_api.dart';
import 'package:rad_mysvcs/models/air_scan.dart';
import 'package:rad_mysvcs/models/radio_band.dart';

import 'support/airos_fixture.dart';

/// «فحص الجوّ» على يوبيكويتي airOS M (٢١ ديسمبر — المالك: «اي جرب على PowerBeam»). الصيغ والتسلسل هنا كما ردّها PowerBeam M5
/// له (XW v6.3.11، بثٌّ بلا طرفٍ متّصل): `mca-status` بسطره الأوّل المضغوط، وقائمة `scanparser` بقيمها النصّيّة، و«scanning» ثمّ
/// «stopped»، والحال العابرة (عرض 20) أثناء الفحص. الشاشة في air_scan_screen_test.

void main() {
  late FakeAirOs dev;
  Map<String, dynamic> creds() => {'user': 'admin', 'pass': 'ub-pass'};
  Future<List<AirRadioState>> radios() => UbntAirScan.radios(ip: '10.200.187.5', creds: creds());
  Future<AirScan> run(AirRadioState r, {void Function(AirScanStep, Duration)? onStep}) =>
      UbntAirScan.run(ip: '10.200.187.5', creds: creds(), radio: r, onStep: onStep);
  Matcher refusal(String part) => throwsA(isA<UbntException>().having((e) => e.message, 'message', contains(part)));

  setUp(() {
    dev = FakeAirOs()..install();
    dev.script[UbntAirScan.cmdStatus] = [mca()];
    dev.script[UbntAirScan.cmdStations] = ['[]'];
    dev.script[UbntAirScan.cmdChannels] = [chanlist];
  });
  tearDown(UbntAirScan.resetForTest);

  group('الصيغ الحيّة', () {
    test('mca-status: السطر الأوّل مضغوطٌ بفواصل والباقي سطرٌ لكلّ مفتاح — القناة مركزها وعرضها', () {
      final m = UbntAirScan.parseStatus(mca());
      expect((m['firmwareVersion'], m['platform'], m['wlanOpmode'], m['freq'], m['centerFreq'], m['chanbw']),
          ('XW.v6.3.11', 'PowerBeam M5 400', 'ap', '5810', '5820', '40'));
      expect('${UbntAirScan.bandOf(m)}', '5810/40 [5800–5840]', reason: 'قناة التحكّم 5810 والعرض 40 حول المركز 5820');
      expect(UbntAirScan.parseStatus(null), isEmpty);
      expect(UbntAirScan.parseStatus('ash: mca-status: not found'), isEmpty);
    });

    test('المحطّات وقائمة التردّدات: ما ليس قائمة ⇒ مجهول لا صفر', () {
      expect(UbntAirScan.stationCount('[]'), 0);
      expect(UbntAirScan.stationCount('[{"mac":"0A:00:00:00:00:01"},{"mac":"0A:00:00:00:00:02"}]\n'), 2);
      expect(UbntAirScan.stationCount(''), isNull);
      expect(UbntAirScan.stationCount('Unsupported platform'), isNull);
      expect(UbntAirScan.stationCount(null), isNull);
      final f = UbntAirScan.parseChannels(chanlist);
      expect((f.length, f.first, f.last), (237, 4920, 6100));
      expect(UbntAirScan.parseChannels('5180 5200\n5180  5220 99999 12 '), [5180, 5200, 5220]);
      expect(UbntAirScan.parseChannels(null), isEmpty);
    });

    test('مدّة الفحص من طول القائمة: 237 تردّداً ≈ 50 ثانية (قيس 46–50) — مقرَّبةً لخمس', () {
      expect(UbntAirScan.surveyTime(237).inSeconds, 50);
      expect(UbntAirScan.surveyTime(25).inSeconds, 10);
      expect(UbntAirScan.surveyTime(3).inSeconds, 10);
      expect(UbntAirScan.surveyTime(0), UbntAirScan.surveyDefault, reason: 'قائمةٌ لم تُقرأ ⇒ مدّة القائمة الكاملة');
      expect(UbntAirScan.surveyTime(2000).inSeconds, 150);
    });

    test('الإصدار: airOS 6 على سلسلة M وحده — ما لم يُجرَّب لا يُفحص', () {
      for (final fw in ['XW.v6.3.11', 'XM.v6.1.7', 'TI.v6.2.0', 'XW.ar934x.v6.3.11.33396.230425.1742']) {
        expect(UbntAirScan.supportedFirmware(fw), isTrue, reason: fw);
      }
      for (final fw in ['XM.v5.6.15', 'WA.v8.7.11', 'XC.v8.7.4', 'AF06.v4.1.0', 'v6.3.11', '', null]) {
        expect(UbntAirScan.supportedFirmware(fw), isFalse, reason: '$fw');
      }
    });

    test('قائمة scanparser: نصٌّ حولها لا يُفسدها، وما ليس قائمةً null؛ وعنصر الحال يُقرأ', () {
      final list = UbntAirScan.decodeSurvey('warning: x\n${survey([ap('0A:00:00:00:00:01', 5180, -65)], status: 'scanning')}\n')!;
      expect((list.length, UbntAirScan.statusOf(list)), (2, 'scanning'));
      expect(UbntAirScan.statusOf(UbntAirScan.decodeSurvey(survey([], status: 'stopped'))!), 'stopped');
      expect(UbntAirScan.statusOf(UbntAirScan.decodeSurvey(survey([ap('0A:00:00:00:00:01', 5180, -65)]))!), isNull, reason: 'ردّ أمر البدء بلا حال');
      for (final bad in ['', 'sh: /bin/scanparser: not found', '[ { "mac" : "0A', '{"scan_status":"stopped"}', null]) {
        expect(UbntAirScan.decodeSurvey(bad), isNull, reason: '$bad');
      }
    });

    test('الشبكات: التردّد GHz نصّاً، وhtcap 2 قناة 40 بلا اتّجاه، والمكرَّر مرّةً بأقوى إشارته — من الأقوى', () {
      final nets = AirScan.networksFromSurvey(UbntAirScan.decodeSurvey(survey([
        ap('e4:00:00:00:00:01', 5180, -65, htcap: '2', essid: 'Home-AC', mode: '802.11ac'),
        ap('E4:00:00:00:00:01', 5180, -61, htcap: '2', essid: 'Home-AC', mode: '802.11ac', nf: -94),
        ap('E4:00:00:00:00:02', 5305, -43, htcap: '1', essid: ''),
        ap('E4:00:00:00:00:03', 5745, -89, htcap: '0', mode: '802.11a'),
        {'mac': 'E4:00:00:00:00:04', 'frequency': '', 'signal_level': '-50'},
        {'frequency': '5.2', 'signal_level': '-50'},
      ], status: 'stopped'))!);
      expect(nets.map((n) => '${n.bssid.substring(15)} ${n.band} ${n.signal} nf=${n.noise} snr=${n.snr} ×${n.seen}'), [
        '02 5305/20 [5295–5315] -43 nf=-96 snr=53 ×1',
        '01 5180/40 [5150–5210]? -61 nf=-94 snr=33 ×2',
        '03 5745/20 [5735–5755] -89 nf=-96 snr=7 ×1',
      ]);
      expect(nets[1].ssid, 'Home-AC');
      expect((nets[1].band!.exact, nets[1].band!.coreLow, nets[1].band!.coreHigh), (false, 5170.0, 5190.0),
          reason: 'الحتميّ قناة التحكّم وحدها — الامتداد لأيٍّ من الجهتين');
      // القيم أرقاماً (إصدارٌ يكتبها بلا اقتباس) تُقرأ كذلك
      final typed = AirScan.networksFromSurvey([
        {'mac': 'AA', 'frequency': 5.18, 'signal_level': -70, 'noise_level': -95, 'htcap': 2},
        {'mac': 'BB', 'frequency': 2437, 'signal_level': '-55 dBm', 'htcap': 1},
      ]);
      expect(typed.map((n) => '${n.band} ${n.signal}'), ['2437/20 [2427–2447] -55', '5180/40 [5150–5210]? -70']);
      expect([AirScan.surveyMhz('5.305'), AirScan.surveyMhz('2.412'), AirScan.surveyMhz('abc'), AirScan.surveyMhz('0'), AirScan.surveyMhz('9.9')],
          [5305, 2412, null, null, null]);
    });
  });

  group('الاقتراح بالشبكات المرئيّة (لا نسبة انشغال في airOS)', () {
    String tag(AirPick p) =>
        '${p.band.controlMhz}${p.window == null ? '' : '[${p.window!.low.round()}–${p.window!.high.round()}]'}${p.neighbors == 0 ? '' : ' n${p.neighbors}@${p.strongest}'}${p.usedElsewhere ? '*' : ''}';

    test('🚨 النوافذ الخالية: موضعٌ واحد من كلّ نافذة — الأبعد عن أقرب شبكة ثمّ الأقرب لقناته', () {
      final s = scanOf(liveLike());
      expect(s.byNetworks, isTrue);
      expect(s.over(own).map((n) => n.signal), [-43, -60, -72], reason: 'ثلاث شبكاتٍ على قناته');
      expect(s.clearest(own, max: 5).map(tag), [
        '6015[5985–6110]', // هامش 20 فأكثر، والأقرب لقناته من نظيرتها
        '4935[4910–4985]', // هامش 20 فأكثر
        '5855[5840–5895]', // هامش 5 من الجهتين
        '5700[5690–5730]', // نافذةٌ بعرض القناة تماماً
        '5930[5915–5965]',
      ]);
      expect(s.clearest(own).map((p) => p.band.controlMhz), [6015, 4935, 5855], reason: 'ثلاثةٌ افتراضاً');
      for (final p in s.clearest(own, max: 5)) {
        expect((p.usePct, p.peakPct, p.neighbors, p.strongest), (null, null, 0, null), reason: 'لا نسبة انشغال تُدّعى: $p');
        expect(s.over(p.band), isEmpty);
        expect('${p.band}', endsWith(']'), reason: 'بعرض قناته وموضع قناة التحكّم فيها');
        expect((p.band.widthMhz, p.band.highMhz - p.band.lowMhz, p.band.controlMhz - p.band.lowMhz), (40, 40.0, 10.0));
      }
      expect(s.picksFor(own).map(tag), s.clearest(own).map(tag), reason: 'picksFor تختار طريق الشبكات لفحص يوبيكويتي');
      expect(s.quietest(own), isEmpty, reason: 'لا قياس انشغال');
    });

    test('قناةٌ عليها شبكةٌ قويّة لا تُقترح؛ وكلّ ما عليها ضعيف تُقترح بعد الخالية — من الأضعف', () {
      // زحام: شبكةٌ كلّ 20 MHz على 5180–5320، القويّة بينها عند 5220 و5300 فقط
      final aps = [
        for (var f = 5180; f <= 5320; f += 20) ap('0B:00:00:00:${f ~/ 100}:${f % 100}', f, (f == 5220 || f == 5300) ? -60 : (f == 5260 ? -88 : -80)),
      ];
      final like = RadioBand.centered(5180, 20);
      final s = scanOf(aps, scanned: [for (var f = 5180; f <= 5320; f += 5) f], like: like);
      final picks = s.clearest(like, max: 10);
      expect(picks.map(tag), ['5260 n1@-88', '5200 n1@-80', '5240 n1@-80', '5280 n1@-80', '5320 n1@-80'],
          reason: 'الأضعف أوّلاً ثمّ الأقرب؛ 5220 و5300 (−60) وما يتراكب معهما وقناته نفسها خارجها');
      expect(picks.every((p) => p.strongest! < AirScan.strongDbm && p.window == null), isTrue);
      // شبكةٌ بلا إشارةٍ مقروءة لا تبرّئ القناة
      final unknown = scanOf([
        ap('BB', 5180, -60),
        {'mac': 'AA', 'frequency': '5.26', 'htcap': '1'},
      ], scanned: [5180, 5200, 5220, 5240, 5260], like: like);
      expect(unknown.clearest(like, max: 10).map(tag), ['5220[5190–5250]'], reason: 'نافذةٌ واحدة خالية؛ و5260 مجهولة الإشارة لا تُقترح «ضعيفة»');
    });

    test('قناته خاليةٌ أصلاً: نافذتها لا تُقترح (إزاحة بضعة MHz ليست قناةً أخرى) — وتُقترح نافذةٌ غيرها', () {
      final like = RadioBand.centered(5500, 20);
      final s = scanOf([ap('AA', 5540, -70), ap('BB', 5600, -70)], scanned: [for (var f = 5480; f <= 5660; f += 5) f], like: like);
      expect(s.over(like), isEmpty);
      expect(s.clearest(like, max: 10).map(tag), ['5640[5610–5670]', '5570[5550–5590]'],
          reason: 'نافذة 5470–5530 فيها قناته؛ 5640 أقرب ما هامشه 20 في نافذته، و5570 وسط نافذتها (هامش 10) بعدها');
    });

    test('أجهزة الوكيل: القريبة لا يُقترح فوقها وتُحسب في الهامش، والبعيدة تُقترح أخيراً بعلامتها', () {
      final like = RadioBand.centered(5500, 20);
      final freqs = [for (var f = 5480; f <= 5700; f += 5) f];
      AirScan s() => scanOf([ap('AA', 5540, -70), ap('BB', 5600, -70), ap('CC', 5660, -70)], scanned: freqs, like: like);
      // 5700 هامشها 20 (لا شبكة فوقها) فتسبق؛ ثمّ نافذتا الهامش 10 بالأقرب لقناته
      expect(s().clearest(like, max: 10).map(tag), ['5700[5670–5710]', '5570[5550–5590]', '5630[5610–5650]']);
      // سكترٌ قريب للوكيل على 5630 (لا يظهر في الفحص: مطفأ لحظتها) ⇒ نافذتها تسقط
      expect(s().clearest(like, avoid: [RadioBand.centered(5630, 20)], max: 10).map(tag), ['5700[5670–5710]', '5570[5550–5590]']);
      // وجهازٌ له على برجٍ آخر عند 5570 ⇒ تُقترح بعلامتها بعد الفارغة من أجهزته
      expect(s().clearest(like, elsewhere: [RadioBand.centered(5570, 20)], max: 10).map(tag),
          ['5700[5670–5710]', '5630[5610–5650]', '5570[5550–5590]*']);
      // القريب يُحسب في الهامش: سكترٌ عند 5720 يدفع المقترح عنه داخل نافذته
      final wide = scanOf([ap('AA', 5540, -70)], scanned: [for (var f = 5480; f <= 5760; f += 5) f], like: like);
      expect(wide.clearest(like, avoid: [RadioBand.centered(5720, 20)], max: 1).map(tag), ['5580[5550–5710]'],
          reason: 'أقرب ما هامشه 20 من الشبكة (تنتهي 5550) — والنافذة تقف عند سكتره (5710)');
      expect(wide.clearest(like, avoid: [RadioBand.centered(5620, 20)], max: 1).map(tag), ['5580[5550–5610]'],
          reason: 'سكتره عند 5610: 5580 (5570–5590) هامشها 20 من الجهتين — لا أقرب منه لأحدهما');
    });

    test('ما لم يمرّ عليه الفحص لا يُقترح: فجوةٌ في قائمة الجهاز، وحافّتاها، وقائمةٌ لم تُقرأ', () {
      final like = RadioBand.control(5200, 40, blocksBelow: 0); // 5190–5230
      final gap = [for (var f = 5180; f <= 5320; f += 20) f, for (var f = 5500; f <= 5580; f += 20) f];
      final s = scanOf([ap('AA', 5180, -60), ap('BB', 5200, -60)], scanned: gap, like: like);
      expect(s.sweeps(RadioBand.centered(5300, 20)), isTrue);
      expect(s.sweeps(RadioBand.centered(5400, 20)), isFalse, reason: 'بين المدَيين');
      expect(s.sweeps(RadioBand.control(5320, 40, blocksBelow: 0)), isFalse, reason: 'يمتدّ إلى 5350 خارج المدى الأوّل');
      expect(s.sweeps(RadioBand.control(5300, 40, blocksBelow: 0)), isTrue, reason: '5290–5330 داخل 5170–5330');
      expect(s.clearest(like, max: 10).map(tag), ['5240[5210–5330]', '5500[5490–5590]'],
          reason: 'كلّ نافذةٍ داخل مدىً مرّ عليه الفحص — لا قناة تعبر الفجوة');
      final blind = scanOf(liveLike(), scanned: const []);
      expect(blind.clearest(own), isEmpty, reason: 'قائمةٌ لم تُقرأ ⇒ لا اقتراح');
      expect((blind.covered, blind.byNetworks), (null, true));
      expect(scanOf(liveLike()).covered, (low: 4920, high: 6100));
    });

    test('فحص ميكروتك لا يمرّ بهذا الطريق: الحكم عنده بالانشغال المقيس', () {
      final ros = AirScan(at: DateTime(2026, 12, 21), iface: 'wlan1', own: own, networks: AirScan.networksFromSurvey(liveLike()), scanned: allFreqs);
      expect(ros.byNetworks, isFalse);
      expect(ros.clearest(own), isEmpty);
      expect(ros.picksFor(own), isEmpty, reason: 'بلا قياس انشغال لا اقتراح عند ميكروتك');
    });
  });

  group('القارئ — أمام airOS وهميّ بالتسلسل الحيّ', () {
    test('الحال قبل الفحص: القناة والمحطّات وتردّدات الجهاز — ثلاث قراءاتٍ وحدها', () async {
      dev.script[UbntAirScan.cmdStations] = ['[{"mac":"0A:00:00:00:00:01"},{"mac":"0A:00:00:00:00:02"}]'];
      final r = (await radios()).single;
      expect((r.name, r.isAp, '${r.band}', r.clients, r.scanList, r.kind, r.freqs.length, r.surveyFor!.inSeconds),
          ('ath0', true, '5810/40 [5800–5840]', 2, '4920-6100', AirRadioKind.airOs, 237, 50));
      expect((r.measuresUse, r.backgroundOk), (false, false), reason: 'لا نسبة انشغال ولا فحص خفيف في airOS');
      expect(dev.asked, [UbntAirScan.cmdStatus, UbntAirScan.cmdStations, UbntAirScan.cmdChannels]);
      expect(dev.logins, ['admin']);
      expect(dev.closes, 1, reason: 'الجلسة تُغلق بعد القراءة');
    });

    test('محطّةٌ لا بثّ: تُعرف — وعدد محطّاتها لا يُدّعى؛ وقائمة wstalist التالفة ترجع لعدّاد الجهاز', () async {
      dev.script[UbntAirScan.cmdStatus] = [mca(opmode: 'sta')];
      final sta = (await radios()).single;
      expect((sta.isAp, sta.clients), (false, null));
      dev.script[UbntAirScan.cmdStatus] = [mca(conns: 4)];
      dev.script[UbntAirScan.cmdStations] = ['[{"mac":"0A:00'];
      expect((await radios()).single.clients, 4);
      dev.script[UbntAirScan.cmdStatus] = [mca().replaceAll('wlanConnections=0\n', '')];
      expect((await radios()).single.clients, isNull, reason: 'لا قائمة ولا عدّاد ⇒ مجهول');
      dev.script[UbntAirScan.cmdChannels] = [''];
      final blind = (await radios()).single;
      expect(blind.freqs, isEmpty);
      expect((blind.scanList, blind.surveyFor), ('', UbntAirScan.surveyDefault));
    });

    test('⛔ ما لم يُجرَّب يُرفض قبل أيّ فحص وباسم إصداره: airOS 5 و8، وجهازٌ بلا mca-status', () async {
      for (final (fw, part) in [('XM.v5.6.15', 'XM.v5.6.15'), ('WA.v8.7.11', 'WA.v8.7.11')]) {
        dev.asked.clear();
        dev.script[UbntAirScan.cmdStatus] = [mca(fw: fw)];
        await expectLater(radios(), refusal(part));
        expect(dev.asked, [UbntAirScan.cmdStatus], reason: 'لا سؤال بعد معرفة الإصدار');
      }
      dev.asked.clear();
      dev.script[UbntAirScan.cmdStatus] = [''];
      await expectLater(radios(), refusal('لم يُعرّف إصداره'));
      dev.script[UbntAirScan.cmdStatus] = [null];
      await expectLater(radios(), refusal('تعذّرت قراءة حال الراديو'));
      expect(dev.asked.where((c) => c == UbntAirScan.cmdScan || c == UbntAirScan.cmdLast), isEmpty);
    });

    test('الدخول: الاسم المحفوظ ثمّ الاحتياطيّات مرّةً — وجهازٌ لا يُوصل لا تُجرَّب عليه الأسماء', () async {
      dev.refused = {'admin'};
      expect((await radios()).single.isAp, isTrue);
      expect(dev.logins, ['admin', 'ubnt']);
      dev.logins.clear();
      dev.refused = {'admin', 'ubnt', 'root'};
      await expectLater(radios(), refusal('تعذّر الدخول'));
      expect(dev.logins, ['admin', 'ubnt', 'root']);
      dev.logins.clear();
      dev.reachable = false;
      await expectLater(radios(), refusal('تعذّر الوصول'));
      expect(dev.logins, ['admin'], reason: 'المنفذ لم يُفتح ⇒ اسمٌ آخر لن يغيّر شيئاً');
      await expectLater(UbntAirScan.radios(ip: '10.0.0.1', creds: {'user': 'admin', 'pass': ''}), refusal('بيانات الدخول'));
    });

    test('🚨 الفحص: بدءٌ واحد، ثمّ السؤال حتى «stopped» — النتيجة القائمة الأخيرة لا ذاكرة الفحص السابق', () async {
      final cached = [ap('0C:00:00:00:00:99', 5500, -50, essid: 'OLD-CACHE')];
      final full = liveLike();
      dev.script[UbntAirScan.cmdScan] = [survey(cached)]; // ردّ البدء: ما في ذاكرة الجهاز، بلا عنصر حال
      dev.script[UbntAirScan.cmdLast] = [
        survey(cached, status: 'stopped'), // السؤال التمهيديّ قبل البدء: الصيغة معروفة
        survey(full.take(5).toList(), status: 'scanning'),
        survey(full.take(20).toList(), status: 'scanning'),
        survey(full.take(35).toList(), status: 'scanning'),
        survey(full, status: 'stopped'),
      ];
      // أثناء الفحص يقول الجهاز عرض 20 ومركزه تردّده — وبعد انتهائه بثوانٍ يعود 40/5820
      dev.script[UbntAirScan.cmdStatus] = [mca(), mca(bw: 20, center: 5810), mca()];
      final r = (await radios()).single;
      dev.script[UbntAirScan.cmdStatus] = [mca(), mca(bw: 20, center: 5810), mca()];
      dev
        ..asked.clear()
        ..logins.clear()
        ..closes = 0
        ..at.clear();
      final steps = <String>[];
      final s = await run(r, onStep: (st, d) => steps.add('${st.name}:${d.inSeconds}'));

      expect(steps, ['networks:50', 'verify:14']);
      expect((s.kind, s.byNetworks, s.background, s.iface, '${s.own}', s.scanList, s.clientsBefore),
          (AirRadioKind.airOs, true, false, 'ath0', '5810/40 [5800–5840]', '4920-6100', 0));
      expect(s.usage, isEmpty, reason: 'airOS لا يقيس الانشغال');
      expect((s.networks.length, s.networks.first.signal, s.networks.first.ssid), (full.length, -43, 'Sector-5830'));
      expect(s.networks.any((n) => n.ssid == 'OLD-CACHE'), isFalse, reason: 'ردّ أمر البدء ذاكرةٌ قديمة — ليس النتيجة');
      expect((s.scanned.length, s.covered), (237, (low: 4920, high: 6100)));
      expect(s.backOnChannel, isTrue, reason: 'الحال العابرة (عرض 20) زالت في السؤال الثاني');
      expect(s.clearest(s.own!).map((p) => p.band.controlMhz), [6015, 4935, 5855]);

      expect(dev.count(UbntAirScan.cmdScan), 1, reason: 'أمر البدء مرّةً واحدة');
      expect(dev.asked, [
        UbntAirScan.cmdStatus,
        UbntAirScan.cmdLast, // هل يعطي القائمة بصيغتها؟ (لا يبدأ فحصاً)
        UbntAirScan.cmdScan,
        ...List.filled(4, UbntAirScan.cmdLast),
        UbntAirScan.cmdStatus,
        UbntAirScan.cmdStatus,
      ]);
      expect(dev.pauses.take(4), List.filled(4, UbntAirScan.pollEvery), reason: 'انتظارٌ قبل كلّ سؤال');
      expect(dev.logins, ['admin'], reason: 'جلسةٌ واحدة لعمر الفحص');
      expect(dev.closes, 1);
    });

    test('الراديو لم يعد لعرضه بعد الفحص ⇒ يُقال بعد ثمانية أسئلة — وتعذّر السؤال يبقيه مجهولاً', () async {
      final r = (await radios()).single;
      dev.script[UbntAirScan.cmdScan] = [survey([])];
      dev.script[UbntAirScan.cmdLast] = [survey(liveLike(), status: 'stopped')];
      dev.script[UbntAirScan.cmdStatus] = [mca(), mca(bw: 20, center: 5810)];
      // (السؤال التمهيديّ والنتيجة هنا الجواب نفسه: ردُّ البدء وصل فالـ«stopped» بعده فحصنا)
      dev
        ..asked.clear()
        ..at.clear();
      expect((await run(r)).backOnChannel, isFalse);
      expect(dev.count(UbntAirScan.cmdStatus), 1 + UbntAirScan.verifyTries);

      dev.script[UbntAirScan.cmdStatus] = [mca(), mca(freq: 5500, center: 5510)];
      dev.at.clear();
      expect((await run(r)).backOnChannel, isFalse, reason: 'تردّدٌ آخر (رادار؟)');

      dev.script[UbntAirScan.cmdStatus] = [mca(), mca(opmode: 'sta')];
      dev.at.clear();
      expect((await run(r)).backOnChannel, isFalse, reason: 'لم يعد بثّاً');

      dev.script[UbntAirScan.cmdStatus] = [mca(), ''];
      dev.at.clear();
      expect((await run(r)).backOnChannel, isNull, reason: 'لم يُجب ⇒ «لم يُتحقّق» لا «عاد»');
    });

    test('فحصٌ لا ينتهي: يُقال بعد مدّته وهامشه — وأمر البدء لا يُعاد', () async {
      final r = (await radios()).single;
      dev.script[UbntAirScan.cmdScan] = [survey([])];
      dev.script[UbntAirScan.cmdLast] = [survey([], status: 'stopped'), survey(liveLike(), status: 'scanning')];
      dev
        ..asked.clear()
        ..at.clear();
      await expectLater(run(r), refusal('لم يُنهِ الفحص'));
      expect(dev.count(UbntAirScan.cmdScan), 1);
      expect(dev.count(UbntAirScan.cmdLast), 1 + 48, reason: 'السؤال التمهيديّ، ثمّ (50 + 45) ثانية ÷ سؤالٌ كلّ ثانيتين');
    });

    test('🚨 ردّ أمر البدء ضاع: «stopped» بلا «scanning» قبلها ذاكرةٌ قديمة — لا تُقبل ولا يُعاد البدء', () async {
      final r = (await radios()).single;
      dev.script[UbntAirScan.cmdScan] = [null];
      dev.script[UbntAirScan.cmdLast] = [survey([ap('0C:00:00:00:00:99', 5500, -50, essid: 'OLD-CACHE')], status: 'stopped')];
      dev
        ..asked.clear()
        ..at.clear();
      await expectLater(run(r), refusal('لم يتأكّد أنّ الفحص بدأ'));
      expect((dev.count(UbntAirScan.cmdScan), dev.count(UbntAirScan.cmdLast)), (1, 2), reason: 'التمهيديّ ثمّ سؤالٌ واحد كشف الذاكرة القديمة');

      // وإن رُئي جارياً بعدها فهو فحصنا: يُكمَل
      dev.script[UbntAirScan.cmdLast] = [survey([], status: 'stopped'), survey([], status: 'scanning'), survey(liveLike(), status: 'stopped')];
      dev
        ..asked.clear()
        ..logins.clear()
        ..at.clear();
      final s = await run(r);
      expect((s.networks.length, dev.count(UbntAirScan.cmdScan)), (liveLike().length, 1));
      expect(dev.logins, ['admin', 'admin'], reason: 'الجلسة التي لم تردّ أُغلقت وفُتحت أخرى بالاسم نفسه');
    });

    test('الجلسة تسقط أثناء الفحص (الوصول عبر الوصلة نفسها): جلسةٌ جديدة تُكمل السؤال — والفحص لا يُعاد', () async {
      final r = (await radios()).single;
      dev.script[UbntAirScan.cmdScan] = [survey([])];
      dev.script[UbntAirScan.cmdLast] = [survey([], status: 'stopped'), survey([], status: 'scanning'), null, null, survey(liveLike(), status: 'stopped')];
      dev
        ..asked.clear()
        ..logins.clear()
        ..at.clear();
      final s = await run(r);
      expect((s.networks.length, s.backOnChannel), (liveLike().length, true));
      expect(dev.count(UbntAirScan.cmdScan), 1);
      expect(dev.logins, ['admin', 'admin', 'admin'], reason: 'كلّ سقوطٍ جلسةٌ جديدة بالاسم الذي دخل');
    });

    test('الاتّصال لا يعود: يُقال بوضوح — لا نتيجة ناقصة', () async {
      final r = (await radios()).single;
      dev.script[UbntAirScan.cmdScan] = [survey([])];
      dev.script[UbntAirScan.cmdLast] = [survey([], status: 'stopped'), null];
      dev.onAsk = (cmd) {
        if (cmd == UbntAirScan.cmdLast && dev.count(cmd) == 2) dev.reachable = false;
      };
      dev
        ..asked.clear()
        ..at.clear();
      await expectLater(run(r), refusal('انقطع الاتّصال'));
      expect((dev.count(UbntAirScan.cmdScan), dev.count(UbntAirScan.cmdLast)), (1, 2));
    });

    test('🚨 جهازٌ لا يعطي القائمة بصيغتها، أو صار محطّة: يُرفض قبل أن يترك راديوه قناته — أمر البدء لا يُرسل', () async {
      final r = (await radios()).single;
      for (final bad in ['', 'sh: /bin/scanparser: not found', null]) {
        dev.script[UbntAirScan.cmdLast] = [bad];
        dev
          ..asked.clear()
          ..at.clear();
        await expectLater(run(r), refusal('بالصيغة المعروفة'));
        expect(dev.asked, [UbntAirScan.cmdStatus, UbntAirScan.cmdLast], reason: 'سؤالٌ لا يبدأ فحصاً — ثمّ لا شيء ($bad)');
      }

      dev.script[UbntAirScan.cmdStatus] = [mca(opmode: 'sta')];
      dev
        ..asked.clear()
        ..at.clear();
      await expectLater(run(r), refusal('ليس بثّاً'));
      expect(dev.asked, [UbntAirScan.cmdStatus], reason: 'لا فحص على محطّة: وصلتها تنقطع');
    });

    test('فحصٌ جارٍ أصلاً (من صفحة الجهاز): لا يُبدأ فوقه آخر — يُنتظر هو وتُؤخذ نتيجته', () async {
      final r = (await radios()).single;
      dev.script[UbntAirScan.cmdLast] = [survey(liveLike().take(3).toList(), status: 'scanning'), survey(liveLike(), status: 'stopped')];
      dev
        ..asked.clear()
        ..at.clear();
      final s = await run(r);
      expect(s.networks.length, liveLike().length);
      expect(dev.count(UbntAirScan.cmdScan), 0, reason: 'لا أمر بدء');
    });

    test('ردّ البدء بغير الصيغة (أو فارغ) لا يُعدّ بدءاً مؤكَّداً: يُكمَل إن رُئي جارياً — وإلّا «لم يتأكّد»', () async {
      final r = (await radios()).single;
      dev.script[UbntAirScan.cmdScan] = [''];
      dev.script[UbntAirScan.cmdLast] = [survey([], status: 'stopped'), survey([], status: 'scanning'), survey(liveLike(), status: 'stopped')];
      dev
        ..asked.clear()
        ..at.clear();
      expect((await run(r)).networks.length, liveLike().length);
      dev.script[UbntAirScan.cmdLast] = [survey([], status: 'stopped')];
      dev
        ..asked.clear()
        ..at.clear();
      await expectLater(run(r), refusal('لم يتأكّد أنّ الفحص بدأ'));
      expect(dev.count(UbntAirScan.cmdScan), 1);
    });
  });

  group('حارس: القارئ لا يكتب على الجهاز', () {
    final src = File('lib/api/ubnt_air_scan.dart').readAsStringSync();
    final code = [for (final l in src.split('\n')) if (!l.trimLeft().startsWith('//')) l].join('\n');

    test('خمسة أوامر وحدها — وكلّ نصٍّ يُرسل للجهاز منها', () {
      expect(UbntAirScan.commands, [
        'mca-status 2>/dev/null',
        'wstalist 2>/dev/null',
        'cat /proc/sys/net/ath0/chanlist 2>/dev/null',
        'iwlist ath0 scan 2>/dev/null | /bin/scanparser 2>/dev/null',
        'iwlist ath0 scan last 2>/dev/null | /bin/scanparser 2>/dev/null',
      ]);
      // كلّ نداءٍ للجهاز بثابتٍ من القائمة: لا نصّ أمرٍ يُبنى في مكانه
      final calls = RegExp(r'(?:\.run|ask)\(([^)]*)\)').allMatches(code).map((m) => m.group(1)!.trim()).toSet();
      expect(calls, {'cmdStatus', 'cmdStations', 'cmdChannels', 'cmdScan', 'cmdLast', 'String cmd', 'cmd'});
    });

    test('لا أمر يغيّر إعداداً أو قناة — ولا إعادة تشغيل', () {
      for (final bad in ['iwconfig', 'iwpriv', 'cfgmtd', 'reboot', 'ifconfig', 'wlanconfig', 'system.cfg', 'sed ', 'echo ', 'kickmac', 'rm ', 'tee ']) {
        expect(code.contains(bad), isFalse, reason: 'في القارئ «$bad»');
      }
      // التحويل الوحيد في الأوامر إسكات الأخطاء — لا كتابة في ملفّ
      for (final c in UbntAirScan.commands) {
        expect(c.replaceAll('2>/dev/null', '').contains('>'), isFalse, reason: c);
      }
      expect(RegExp(r'cmdScan\b').allMatches(code).length, 3, reason: 'التعريف، والقائمة، ونداءٌ واحد — أمر البدء لا يُعاد في حلقة');
      // والسؤال التمهيديّ (لا يبدأ فحصاً) يسبق أمر البدء في نصّ القارئ
      expect(code.indexOf('ask(cmdLast)'), lessThan(code.indexOf('ask(cmdScan)')));
      expect(code.indexOf('ask(cmdLast)'), greaterThan(0));
    });
  });
}
