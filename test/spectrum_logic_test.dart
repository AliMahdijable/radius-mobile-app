import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/models/radio_band.dart';
import 'package:rad_mysvcs/screens/network_devices/spectrum/spectrum_logic.dart';

/// «تشابك التردّدات» — الحساب (٢٠ ديسمبر): التشابك والفراغات والاقتراح ومؤشّر القناة الملوّثة، بلا شاشة.
NetworkDevice _dev(int id, String name, {String type = 'sector', int? region}) => NetworkDevice(
      id: id,
      adminId: '2',
      name: name,
      type: type,
      brand: 'mikrotik',
      ip: '10.0.0.$id',
      port: 8728,
      regionId: region,
      lastStatus: 'online',
      createdAt: DateTime.utc(2026),
    );

/// راديو بعرض ٢٠ على [f]، أو بنطاقٍ يُعطى.
SpectrumRadio _r(int id, String name, int f,
        {int? region,
        RadioBand? band,
        bool? ap = true,
        String? ssid,
        List<String> more = const [],
        int? noise,
        int? clients,
        int? ccq,
        int? sig,
        String type = 'sector'}) =>
    SpectrumRadio(
      device: _dev(id, name, type: type, region: region),
      radio: RadioInfo(
          band: band ?? RadioBand.centered(f, 20), isAp: ap, ssid: ssid, extraSsids: more, noise: noise, clients: clients, ccq: ccq),
      site: region ?? 0,
      avgSignal: sig,
    );

void main() {
  List<String> conflicts(SpectrumReport r) => [for (final c in r.conflicts) '$c'];

  group('شبكة المالك كما قيست حيّاً (٩ BaseBox بعرض 20 + PowerBeam بثٌّ بعرض 40)', () {
    final pb = _r(1515, 'PB', 5810, region: 1, band: RadioBand.fromUbnt(freq: 5810, centerFreq: 5820, chanbw: 40), type: 'link');
    final net = [
      _r(1009, 'S5210', 5210, clients: 4),
      _r(17013, 'S5385', 5385, clients: 0),
      _r(1012, 'S5420', 5420, clients: 0),
      _r(1014, 'S5495', 5495),
      _r(17010, 'S5535', 5535, clients: 5, ccq: 88),
      _r(17012, 'S5590', 5590),
      _r(1013, 'S5790', 5790, region: 1),
      _r(1010, 'S5810', 5810, region: 1, clients: 6),
      _r(17011, 'S5830', 5830, clients: 3),
      pb,
    ];
    final rep = analyzeSpectrum(net);

    test('التشابك: اللنك فوق سكتر برجه (5810) ومع سكتر 5830، وملاصقٌ لـ5790 — مرتّبةً بالأهمّ', () {
      expect(conflicts(rep), [
        'PB~S5810 overlap 20 same',
        'PB~S5830 overlap 20 unknown',
        'S5790~PB adjacent 0 same',
        'S5790~S5810 adjacent 0 same',
        'S5810~S5830 adjacent 0 unknown',
      ]);
      expect(rep.pressing, hasLength(2));
      expect(rep.isConflicted(pb), isTrue);
      expect(rep.isConflicted(net[0]), isFalse);
    });

    test('الفراغات بين أجهزته: الكبيران 5220–5375 و5600–5780 وما بينهما — ودون 20 لا يُذكر', () {
      expect('${rep.gaps[RadioFamily.g5]}', '[5220–5375, 5430–5485, 5505–5525, 5545–5580, 5600–5780]');
    });

    test('الاقتراح: نقلةٌ واحدة تحلّ التشابكين — اللنك إلى أقرب فراغٍ يسعه بفاصل 40 من الجهتين (5710 ⇒ 5700–5740)', () {
      expect(rep.moves.map((m) => '$m'), ['PB ⇒ 5710 (net, +40)']);
      expect('${rep.moves.single.to}', '5710/40 [5700–5740]');
    });

    test('المجموعة: اللنك فوق سكترين مجموعةٌ واحدة من ثلاثة (لا زوجان) — من الأدنى تردّداً، والمتلاصق خارجها', () {
      final g = conflictClusters(rep).single;
      expect(g.radios.map((r) => r.label), ['PB', 'S5810', 'S5830']);
      expect(g.conflicts.map((c) => '$c'), ['PB~S5810 overlap 20 same', 'PB~S5830 overlap 20 unknown']);
    });
  });

  group('مجموعات التشابك', () {
    test('تشابكان لا يربطهما راديو ⇒ مجموعتان بترتيب التردّد؛ وسلسلةٌ أ~ب~ج مجموعةٌ واحدة ولو لم يتراكب طرفاها', () {
      final rep = analyzeSpectrum([
        _r(1, 'H1', 5800, region: 7),
        _r(2, 'H2', 5800, region: 7),
        _r(3, 'L1', 5180, region: 7),
        _r(4, 'L2', 5190, region: 7),
        _r(5, 'L3', 5205, region: 7),
      ]);
      final groups = conflictClusters(rep);
      expect(groups.map((g) => g.radios.map((r) => r.label).join('+')), ['L1+L2+L3', 'H1+H2']);
      expect(groups.first.conflicts.map((c) => '$c'), ['L1~L2 overlap 10 same', 'L2~L3 overlap 5 same'], reason: 'L1 وL3 لا يتراكبان');
    });

    test('لا تشابك يستحقّ التصرّف (تلاصقٌ أو برجان) ⇒ لا مجموعات', () {
      expect(conflictClusters(analyzeSpectrum([_r(1, 'A', 5180, region: 7), _r(2, 'B', 5200, region: 7)])), isEmpty);
      expect(conflictClusters(analyzeSpectrum([_r(1, 'A', 5180, region: 7), _r(2, 'B', 5180, region: 8)])), isEmpty);
      expect(conflictClusters(const SpectrumReport()), isEmpty);
    });
  });

  group('التشابك', () {
    test('سكتران على برجٍ واحد وقناةٍ واحدة: «نفس القناة»؛ ويُنقل الأقلّ مشتركين', () {
      final a = _r(1, 'A', 5180, region: 7, clients: 30);
      final b = _r(2, 'B', 5180, region: 7, clients: 4);
      final rep = analyzeSpectrum([a, b]);
      expect(conflicts(rep), ['A~B same 20 same']);
      expect(rep.moves.single.radio.label, 'B');
      expect(rep.moves.single.to.possibleOverlap(a.band), lessThanOrEqualTo(0));
    });

    test('قناتان متجاورتان بفاصلٍ كافٍ نظيفتان؛ والمتلاصقتان على برجٍ واحد «متلاصقتان» لا تشابك', () {
      expect(analyzeSpectrum([_r(1, 'A', 5180, region: 7), _r(2, 'B', 5205, region: 7)]).conflicts, isEmpty);
      final touch = analyzeSpectrum([_r(1, 'A', 5180, region: 7), _r(2, 'B', 5200, region: 7)]);
      expect(conflicts(touch), ['A~B adjacent 0 same']);
      expect(touch.pressing, isEmpty);
      expect(touch.moves, isEmpty, reason: 'التلاصق تنبيهٌ لا نقل');
    });

    test('اتّجاه الامتداد مجهول ⇒ «محتمل» لا مؤكَّد — ولا يتقدّم على المؤكَّد', () {
      final wide = _r(1, 'W', 5700, region: 7, band: RadioBand.fromUbnt(freq: 5700, chanbw: 40));
      final above = _r(2, 'Up', 5720, region: 7);
      final same = _r(3, 'On', 5700, region: 7);
      final rep = analyzeSpectrum([wide, above, same]);
      expect(conflicts(rep), ['W~On overlap 20 same', 'W~Up overlap 20? same', 'On~Up adjacent 0 same']);
    });

    test('برجان مختلفان: يُذكر تشابكهما أخيراً، ولا تلاصق بينهما، ولا يُقترح نقل', () {
      final rep = analyzeSpectrum([_r(1, 'A', 5180, region: 7), _r(2, 'B', 5180, region: 8), _r(3, 'C', 5200, region: 8)]);
      expect(conflicts(rep), ['A~B same 20 other', 'B~C adjacent 0 same'], reason: 'تشابكٌ حقيقيّ قبل التلاصق؛ ولا «A~C» المتلاصقين ببرجين');
      expect(rep.pressing, isEmpty);
      expect(rep.moves, isEmpty);
    });

    test('2.4 و5 لا يُقارنان؛ وراديوا الجهاز الواحد المتراكبان تشابك', () {
      expect(analyzeSpectrum([_r(1, 'A', 2437, region: 7), _r(2, 'B', 5180, region: 7)]).conflicts, isEmpty);
      final d = _dev(5, 'Dual', region: 7);
      final r1 = SpectrumRadio(device: d, radio: RadioInfo(name: 'wlan1', band: RadioBand.centered(5180, 20), isAp: true), site: 7, multi: true);
      final r2 = SpectrumRadio(device: d, radio: RadioInfo(name: 'wlan2', band: RadioBand.centered(5190, 20), isAp: true), site: 7, multi: true);
      expect(conflicts(analyzeSpectrum([r1, r2])), ['Dual · wlan1~Dual · wlan2 overlap 10 same']);
    });
  });

  group('ما ليس تشابكاً', () {
    test('طرفا الوصلة الواحدة: نقطة وصولٍ ومحطّتها بالـSSID نفسه — وسكتران بالـSSID نفسه يتشابكان', () {
      final ap = _r(1, 'AP', 5745, region: 7, ssid: 'L1', type: 'link');
      final sta = _r(2, 'STA', 5745, region: 8, ssid: 'L1', ap: false, type: 'link');
      expect(analyzeSpectrum([ap, sta]).conflicts, isEmpty);
      final twin = _r(3, 'AP2', 5745, region: 7, ssid: 'L1');
      expect(conflicts(analyzeSpectrum([ap, twin])), ['AP~AP2 same 20 same']);
    });

    test('محطّةٌ على شبكة الواجهة الافتراضيّة للسكتر طرف وصلةٍ معه — لا جارٌ على قناته', () {
      final sector = _r(1, 'Sector', 5745, region: 7, ssid: 'Sector-1', more: ['Backhaul-7']);
      final sta = _r(2, 'Far', 5745, ssid: 'Backhaul-7', ap: false, type: 'link');
      expect(analyzeSpectrum([sector, sta]).conflicts, isEmpty);
      final stranger = _r(3, 'Other', 5745, ssid: 'Backhaul-9', ap: false, type: 'link');
      expect(conflicts(analyzeSpectrum([sector, stranger])), ['Other~Sector same 20 unknown']);
      // شبكةٌ فارغة لا تجمع أحداً
      expect(analyzeSpectrum([_r(4, 'A', 5500, ssid: ''), _r(5, 'B', 5500, ssid: '', ap: false)]).conflicts, hasLength(1));
    });

    test('زوجٌ ربطه الوكيل في «الترابط» طرفا وصلة ولو اختلف الـSSID المقروء', () {
      final a = _r(1, 'A', 5745, region: 7, ssid: 'x', type: 'link');
      final b = _r(2, 'B', 5745, region: 7, ssid: 'y', ap: false, type: 'link');
      expect(analyzeSpectrum([a, b]).conflicts, hasLength(1));
      expect(analyzeSpectrum([a, b], hints: SpectrumSiteHints(linked: {SpectrumSiteHints.pairKey(2, 1)})).conflicts, isEmpty);
    });

    test('ظهراً لظهر: اتّجاهان ثبّتهما الوكيل بأكثر من 120° — قاعدة «عرض البرج» نفسها؛ و120 فما دون تشابك', () {
      final a = _r(1, 'N', 5180, region: 7);
      final b = _r(2, 'S', 5180, region: 7);
      expect(analyzeSpectrum([a, b], hints: const SpectrumSiteHints(fixedAzimuth: {1: 0, 2: 180})).conflicts, isEmpty);
      expect(analyzeSpectrum([a, b], hints: const SpectrumSiteHints(fixedAzimuth: {1: 350, 2: 110})).conflicts, hasLength(1));
      expect(analyzeSpectrum([a, b], hints: const SpectrumSiteHints(fixedAzimuth: {1: 0})).conflicts, hasLength(1),
          reason: 'اتّجاهٌ واحد لا يكفي');
    });
  });

  group('الاقتراح', () {
    test('نقطة الوصول وحدها تُنقل — والمحطّة المتشابكة تُحلّ بنقل الطرف الآخر', () {
      final sector = _r(1, 'Sector', 5500, region: 7, clients: 20);
      final sta = _r(2, 'Uplink', 5500, region: 7, ap: false, ssid: 'far', type: 'link');
      final rep = analyzeSpectrum([sector, sta]);
      expect(rep.moves.single.radio.label, 'Sector');
    });

    test('الوصلة وحدة: نقطة الوصول تُنقل إلى قناةٍ فارغة على برجها **وبرج محطّتها** معاً', () {
      final ap = _r(1, 'LinkAP', 5500, region: 7, ssid: 'L', type: 'link', clients: 1);
      final sta = _r(2, 'LinkSTA', 5500, region: 8, ssid: 'L', ap: false, type: 'link');
      final farSector = _r(3, 'Far', 5500, region: 8, clients: 9);
      final nearSector = _r(4, 'Near', 5540, region: 7, clients: 9);
      final rep = analyzeSpectrum([ap, sta, farSector, nearSector]);
      expect(conflicts(rep), ['Far~LinkSTA same 20 same', 'Far~LinkAP same 20 other'],
          reason: 'المحطّة على برج السكتر البعيد تشابكٌ يُحلّ؛ ونقطة الوصول على برجٍ آخر تُذكر أخيراً');
      final m = rep.moves.single;
      expect(m.radio.label, 'LinkAP', reason: 'الأقلّ مشتركين (طرفٌ واحد مقابل تسعة) — والمحطّة تتبعه');
      expect(m.to.possibleOverlap(farSector.band), lessThanOrEqualTo(0));
      expect(m.to.possibleOverlap(nearSector.band), lessThanOrEqualTo(0));
    });

    test('يُفضَّل الفارغ من الشبكة كلّها على المستعمَل ببرجٍ آخر', () {
      final a = _r(1, 'A', 5180, region: 7, clients: 9);
      final b = _r(2, 'B', 5180, region: 7, clients: 1);
      final other = [for (var f = 5200; f <= 5300; f += 20) _r(100 + f, 'O$f', f, region: 9)];
      final rep = analyzeSpectrum([a, b, ...other]);
      final m = rep.moves.single;
      expect(m.networkFree, isTrue);
      for (final o in other) {
        expect(m.to.possibleOverlap(o.band), lessThanOrEqualTo(0));
      }
    });

    test('لا فراغ على موقعه ⇒ لا اقتراح (لا قناة تُخترع)', () {
      // 5170–5835 مملوءةٌ كلّها بأجهزة البرج نفسه
      final wall = [for (var f = 5180; f <= 5820; f += 20) _r(f, 'W$f', f, region: 7, clients: 50)];
      final extra = _r(1, 'X', 5180, region: 7, clients: 1);
      expect(analyzeSpectrum([...wall, extra]).moves, isEmpty);
    });

    test('60 GHz: تشابكٌ يُذكر بلا اقتراح قناة', () {
      final a = SpectrumRadio(device: _dev(1, 'A', region: 7), radio: RadioInfo(band: RadioBand.centered(60480, 2160), isAp: true), site: 7);
      final b = SpectrumRadio(device: _dev(2, 'B', region: 7), radio: RadioInfo(band: RadioBand.centered(60480, 2160), isAp: true), site: 7);
      final rep = analyzeSpectrum([a, b]);
      expect(rep.conflicts, hasLength(1));
      expect(rep.moves, isEmpty);
    });
  });

  group('بلا نطاق، والقناة الملوّثة', () {
    test('راديو بلا نطاق يُسمّى ولا يُحسب', () {
      final unread = SpectrumRadio(device: _dev(9, 'Ruijie'), radio: const RadioInfo(freqMhz: 5745, isAp: false));
      final rep = analyzeSpectrum([_r(1, 'A', 5745, region: 7), unread]);
      expect(rep.radios.map((r) => r.label), ['A']);
      expect(rep.noBand.map((r) => r.label), ['Ruijie']);
      expect(rep.conflicts, isEmpty);
    });

    test('الضجيج: −90 فأعلى «مرتفع» و−85 فأعلى «عالٍ»؛ والنظيف والمجهول لا شيء', () {
      final rep = analyzeSpectrum([
        _r(1, 'Clean', 5180, noise: -104),
        _r(2, 'High', 5300, noise: -88),
        _r(3, 'Severe', 5500, noise: -80),
        _r(4, 'Unknown', 5700),
      ]);
      expect(rep.findings.map((f) => '$f'), ['Severe noise -80!', 'High noise -88']);
    });

    test('الجودة: CCQ منخفض مع إشارة مشتركين جيّدة ⇒ تداخلٌ محتمل؛ ومع إشارةٍ ضعيفة أو مجهولة لا يُنسب للتداخل', () {
      final rep = analyzeSpectrum([
        _r(1, 'Interf', 5180, ccq: 55, sig: -62, clients: 8),
        _r(2, 'Weak', 5300, ccq: 55, sig: -82, clients: 8),
        _r(3, 'NoSig', 5500, ccq: 30),
        _r(4, 'Fine', 5700, ccq: 92, sig: -60, clients: 8),
        _r(5, 'Bad', 5800, ccq: 30, sig: -60, clients: 8),
      ]);
      expect(rep.findings.map((f) => '$f'), ['Bad quality 30!', 'Interf quality 55']);
    });
  });
}
