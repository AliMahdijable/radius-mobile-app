import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/models/device_region.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/models/radio_band.dart';
import 'package:rad_mysvcs/models/tower_layout.dart';
import 'package:rad_mysvcs/screens/network_devices/device_vitals.dart';
import 'package:rad_mysvcs/screens/network_devices/spectrum/spectrum_chart.dart';
import 'package:rad_mysvcs/screens/network_devices/spectrum/spectrum_logic.dart';
import 'package:rad_mysvcs/screens/network_devices/spectrum/spectrum_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/spectrum/spectrum_text.dart';
import 'package:rad_mysvcs/services/deep_probe_scheduler.dart';
import 'package:rad_mysvcs/services/device_stats_cache.dart';

import 'sim_el/sim_harness.dart';

/// «تشابك التردّدات» — الشاشة والرسم والنصوص (٢٠ ديسمبر، المرحلة الأولى؛ المالك: «أهمّ شي فحص التشباك الترددي للسكاتر…
/// وفحص أفضل قناة تردد فارغ»). الحساب نفسه في spectrum_logic_test، والقرّاء في radio_readers_test.

NetworkDevice _dev(int id, String name,
        {String type = 'sector', String brand = 'mikrotik', String? model, int? region, String status = 'online', bool creds = true}) =>
    NetworkDevice(
      id: id,
      adminId: '2',
      name: name,
      type: type,
      brand: brand,
      model: model ?? (brand == 'ubnt' ? 'PowerBeam M5 400' : 'BaseBox 5'),
      ip: '10.200.187.${id % 250}',
      port: 8728,
      protocol: 'api',
      regionId: region,
      lastStatus: status,
      lastResponseMs: 12,
      hasCredentials: creds,
      createdAt: DateTime.utc(2026, 9, 1),
    );

/// قراءة سكتر: راديو بثٍّ واحد بعرض [width] على [f].
DeviceDetail _ap(int f,
        {int width = 20,
        RadioBand? band,
        int? clients,
        int? ccq,
        int? noise,
        String? ssid,
        List<(int, int?)> peers = const [],
        bool partial = false}) =>
    DeviceDetail(
      radios: [
        RadioInfo(name: 'wlan1', band: band ?? RadioBand.centered(f, width), isAp: true, ssid: ssid, noise: noise, clients: clients, ccq: ccq),
      ],
      radiosPartial: partial,
      peers: [for (final (i, (rx, tx)) in peers.indexed) PeerLink(name: 'c$i', signal: rx, txSignal: tx)],
      glance: DeviceGlance(isAp: true, peersKnown: peers.isNotEmpty, sectorClients: clients, sectorCcq: ccq),
    );

ProbeResult _result(DeviceDetail d) => ProbeResult(vitals: const [], counters: const {}, detail: d);

SpectrumRadio _radio(int id, int f, {RadioBand? band, int region = 7}) => SpectrumRadio(
      device: _dev(id, 'R$id', region: region),
      radio: RadioInfo(band: band ?? RadioBand.centered(f, 20), isAp: true),
      site: region,
    );

/// النصّ بلا حرفَي عزل الاتّجاه — للمقارنة بما يقرؤه المستخدم.
String _plain(String s) => s.replaceAll(RegExp('[\u2066-\u2069]'), '');

final _regions = [
  DeviceRegion(id: 1, name: 'برج الشهداء', color: '#16A34A', createdAt: DateTime.utc(2026)),
  DeviceRegion(id: 2, name: 'برج الحيدريّة', color: '#2563EB', createdAt: DateTime.utc(2026)),
  DeviceRegion(id: 3, name: 'برج الكورنيش', color: '#EA580C', createdAt: DateTime.utc(2026)),
];

/// شبكة المالك كما قيست حيّاً: تسعة سكترات بعرض ٢٠ ولنك PowerBeam بعرض ٤٠ فوق سكترين، وجهازان لا يُقرآن.
List<NetworkDevice> _ownerNetwork() {
  final c = DeviceStatsCache.instance;
  c.putLight(9, _ap(5210, clients: 4, ccq: 93, noise: -104));
  c.putLight(13, _ap(5385, clients: 0, noise: -107));
  c.putLight(12, _ap(5420, clients: 0, noise: -106));
  c.putLight(14, _ap(5495, clients: 7, ccq: 90, noise: -103));
  c.putLight(10, _ap(5535, clients: 5, ccq: 58, noise: -101, peers: [(-60, -62), (-58, -61), (-63, -66), (-55, -57), (-61, -64)]));
  c.putLight(17, _ap(5590, clients: 9, ccq: 95, noise: -88));
  c.putLight(21, _ap(5790, clients: 6, ccq: 91, noise: -102));
  c.putLight(22, _ap(5810, clients: 6, ccq: 84, noise: -100));
  c.putLight(23, _ap(5830, clients: 3, ccq: 88, noise: -101));
  c.putLight(15, _ap(5810, band: RadioBand.fromUbnt(freq: 5810, centerFreq: 5820, chanbw: 40), clients: 0, noise: -97, ssid: 'PB-link'));
  return [
    _dev(9, 'سكتر الشمال', region: 2),
    _dev(13, 'سكتر الجنوب', region: 2),
    _dev(12, 'سكتر الشرق', region: 2),
    _dev(14, 'سكتر الغرب', region: 2),
    _dev(10, 'X8G', region: 3),
    _dev(17, 'X9G', region: 3),
    _dev(21, 'SEMZ', region: 1),
    _dev(22, 'SEMZ 2', region: 1),
    _dev(23, 'SEMZ 3'),
    _dev(15, 'لنك المركز', type: 'link', brand: 'ubnt', region: 1),
    _dev(30, 'سكتر المخزن', status: 'offline'),
    _dev(31, 'لنك القرية', type: 'link', creds: false),
  ];
}

void main() {
  setUpAll(simSetUpAll);

  final defaultLayouts = SpectrumScreen.loadLayouts;
  final defaultReader = SpectrumScreen.readDevice;
  late List<int> readCalls;

  setUp(() async {
    await simSetUp();
    DeviceStatsCache.instance.clear();
    DeepProbeScheduler.instance.resetForTest();
    readCalls = [];
    SpectrumScreen.loadLayouts = () async => TowerLayouts.empty;
    // لا قراءة حقيقيّة في الاختبار: ما لم يُجهَّز له قارئ يفشل بسببٍ مقروء
    SpectrumScreen.readDevice = (d) async {
      readCalls.add(d.id);
      throw StateError('قراءةٌ لم تُجهَّز لـ${d.name}');
    };
  });

  tearDown(() {
    SpectrumScreen.loadLayouts = defaultLayouts;
    SpectrumScreen.readDevice = defaultReader;
    DeviceStatsCache.instance.clear();
    DeepProbeScheduler.instance.resetForTest();
  });

  Future<void> open(WidgetTester t, List<NetworkDevice> devices,
      {double width = 390, bool dark = true, double scale = 1, double height = 3200, void Function(NetworkDevice)? onOpen}) async {
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpSim(t, SimVariant(width, dark: dark),
        settle: false, home: (_) => SpectrumScreen(devices: devices, regions: _regions, onOpenDevice: onOpen));
    // شاشةٌ طويلة: القائمة كسولة، والاختبار يقرأ أقسامها كلّها
    t.view.physicalSize = Size(width, height);
    await t.pump(const Duration(milliseconds: 200));
    await t.pump(const Duration(milliseconds: 200));
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  }

  String textOf(WidgetTester t, Key key) => _plain(t.widget<Text>(find.byKey(key)).data!);
  Finder within(Key card, String text) => find.descendant(of: find.byKey(card), matching: find.text(text));
  const conflicts = ValueKey('spectrum-conflicts');
  const moves = ValueKey('spectrum-moves');
  const findings = ValueKey('spectrum-findings');
  const minor = ValueKey('spectrum-minor');
  const radios = ValueKey('spectrum-radios');
  const unread = ValueKey('spectrum-unread');
  const headline = ValueKey('spectrum-headline');
  const progress = ValueKey('spectrum-progress');

  group('الرسم — توزيعٌ صِرف', () {
    test('المدى مقرَّبٌ لعشرات الميغا بهامش، والمقياس خطّيّ من اليسار (الأدنى تردّداً)', () {
      final l = layoutSpectrum([_radio(1, 5210), _radio(2, 5830)], width: 330);
      expect((l.lowMhz, l.highMhz), (5190.0, 5850.0));
      expect(l.scale, 0.5);
      expect((l.xOf(5190), l.xOf(5850), l.xOf(5520)), (0.0, 330.0, 165.0));
      expect((l.xOf(100), l.xOf(9000)), (0.0, 330.0), reason: 'خارج المدى يُقصّ عند الحافّة');
      expect(l.bars.map((b) => '${b.radio.id}:${b.x0}–${b.x1}'), ['1:5.0–15.0', '2:315.0–325.0']);
      expect(l.lanes, 1);
    });

    test('المتراكبة في مساراتٍ متتالية فلا يحجب مستطيلٌ جاره، وغير المتراكب يعود للمسار الأوّل', () {
      final pb = _radio(15, 5810, band: RadioBand.fromUbnt(freq: 5810, centerFreq: 5820, chanbw: 40));
      final l = layoutSpectrum([_radio(21, 5790), _radio(22, 5810), _radio(23, 5830), pb, _radio(9, 5210)], width: 330);
      final lane = {for (final b in l.bars) b.radio.id: b.lane};
      expect(lane[9], 0);
      expect(lane[21], 0);
      expect({lane[22], lane[15], lane[23]}.length, greaterThanOrEqualTo(2), reason: 'اللنك لا يشارك مسار سكترٍ يغطّيه');
      expect(lane[22] == lane[15], isFalse);
      expect(lane[23] == lane[15], isFalse);
      expect(l.lanes, 3, reason: '5790 ملاصقٌ لـ5810 (بكسلٌ فاصل) ⇒ مسارٌ ثالث');
    });

    test('اتّجاه الامتداد مجهول: المستطيل أوسع الاحتمال وداخله الحتميّ (قناة التحكّم)', () {
      final l = layoutSpectrum([_radio(1, 5700, band: RadioBand.control(5700, 40))], width: 400, padMhz: 5);
      expect((l.lowMhz, l.highMhz), (5660.0, 5740.0));
      final b = l.bars.single;
      expect((b.x0, b.x1), (l.xOf(5670), l.xOf(5730)));
      expect((b.coreX0, b.coreX1), (l.xOf(5690), l.xOf(5710)));
    });

    test('بلا راديوات أو بلا عرضٍ للرسم ⇒ فارغ', () {
      expect(layoutSpectrum(const [], width: 300).bars, isEmpty);
      expect(layoutSpectrum([_radio(1, 5210)], width: 0).bars, isEmpty);
    });

    test('علامات المحور: أصغر خطوةٍ مستديرة تسع رقمها', () {
      expect(tickStep(0.5), 100);
      expect(tickStep(330 / 60), 10);
      expect(tickStep(7.5), 10, reason: 'خمسة ميغا بـ37 بكسلاً لا تسع الرقم');
      expect(tickStep(9), 5);
      expect(tickStep(0.0000001), 10000);
    });

    test('حال المستطيل: متشابك · متلاصق · سليم', () {
      final a = _radio(1, 5180);
      final b = _radio(2, 5180);
      final c = _radio(3, 5200);
      final d = _radio(4, 5500);
      final rep = analyzeSpectrum([a, b, c, d]);
      expect([for (final r in [a, b, c, d]) barStateOf(r, rep)],
          [SpectrumBarState.conflict, SpectrumBarState.conflict, SpectrumBarState.adjacent, SpectrumBarState.clear]);
    });
  });

  group('النصوص', () {
    test('العنوان والسطر تحته: النتيجة في جملة، وصيغ العدد', () {
      expect(spectrumHeadline(const SpectrumReport()), 'لا تردّدات مقروءة بعد');
      expect(spectrumSubline(const SpectrumReport(), unread: 3), '3 لم تُقرأ', reason: 'لا «0 راديو مقروء»');
      final clean = analyzeSpectrum([_radio(1, 5180)]);
      expect(spectrumHeadline(clean), 'لا تشابك بين أجهزتك المقروءة');
      expect(spectrumSubline(clean, unread: 0), 'راديو واحد مقروء');
      expect(spectrumSubline(clean, unread: 1), 'راديو واحد مقروء · واحدٌ لم يُقرأ');
      final two = analyzeSpectrum([_radio(1, 5180), _radio(2, 5180)]);
      expect(spectrumHeadline(two), 'تشابكٌ في التردّد بين جهازين');
      expect(spectrumSubline(two, unread: 2), 'راديوان مقروءان · اثنان لم يُقرآ');
      expect(spectrumSubline(two, unread: 12), 'راديوان مقروءان · 12 لم يُقرأ');
      final three = analyzeSpectrum([_radio(1, 5180), _radio(2, 5180), _radio(3, 5190)]);
      expect(spectrumHeadline(three), 'تشابكٌ في التردّد بين 3 أجهزة');
    });

    test('راديوا جهازٍ واحد متراكبان: عنوانه يقول ذلك لا «بين جهاز»', () {
      final d = _dev(5, 'Dual', region: 7);
      final rep = analyzeSpectrum([
        SpectrumRadio(device: d, radio: RadioInfo(name: 'wlan1', band: RadioBand.centered(5180, 20), isAp: true), site: 7, multi: true),
        SpectrumRadio(device: d, radio: RadioInfo(name: 'wlan2', band: RadioBand.centered(5190, 20), isAp: true), site: 7, multi: true),
      ]);
      expect(spectrumHeadline(rep), 'راديوا جهازٍ واحد على قناتين متشابكتين');
      expect(conflictSite(rep.conflicts.single, (_) => 'برج'), 'الجهاز نفسه');
    });

    test('التشابك المحتمل وحده يُقال «محتمل» في السطر — ومع مؤكَّدٍ لا', () {
      final wide = _radio(1, 5700, band: RadioBand.control(5700, 40));
      final maybe = analyzeSpectrum([wide, _radio(2, 5725)]);
      expect(spectrumSubline(maybe, unread: 0), 'راديوان مقروءان · التشابك محتمل لا مؤكَّد');
      expect(_plain(conflictText(maybe.conflicts.single)), 'قد يتراكبان حتى 15 MHz — اتّجاه عرض القناة لم يُقرأ');
      final sure = analyzeSpectrum([wide, _radio(2, 5725), _radio(3, 5700)]);
      expect(spectrumSubline(sure, unread: 0), '3 راديوات مقروءة');
    });

    test('نصّ التشابك ومكانه', () {
      String line(List<SpectrumRadio> rs) {
        final c = analyzeSpectrum(rs).conflicts.first;
        return '${_plain(conflictText(c))} · ${conflictSite(c, (s) => s == 7 ? 'برج النور' : null)}';
      }

      expect(line([_radio(1, 5180), _radio(2, 5180)]), 'على القناة نفسها · برج النور');
      expect(line([_radio(1, 5180), _radio(2, 5190)]), 'يتراكبان 10 MHz · برج النور');
      expect(line([_radio(1, 5180), _radio(2, 5200)]), 'متلاصقتان بلا فاصل · برج النور');
      expect(line([_radio(1, 5180, region: 9), _radio(2, 5180, region: 9)]), 'على القناة نفسها · البرج نفسه', reason: 'منطقةٌ لا اسم لها عندنا');
      expect(line([_radio(1, 5180), _radio(2, 5180, region: 8)]), 'على القناة نفسها · برجان مختلفان');
      expect(line([_radio(1, 5180), _radio(2, 5180, region: 0)]), 'على القناة نفسها · بلا منطقة — لا يُعرف هل هما متجاوران');
    });

    test('الاقتراح والقناة الملوّثة والأرقام بإشارتها', () {
      final a = _radio(1, 5180);
      final rep = analyzeSpectrum([a, _radio(2, 5180)]);
      final m = rep.moves.single;
      expect(_plain(moveTitle(m)), 'انقل ${m.radio.label} إلى ${m.to.controlMhz} MHz');
      expect(_plain(moveDetail(m)), '${m.to.lowMhz.round()}–${m.to.highMhz.round()} · فارغة من كلّ أجهزتك');
      expect(_plain(moveDetail(SpectrumMove(radio: a, to: RadioBand.centered(5300, 20), networkFree: false, clearMhz: 40))),
          '5290–5310 · فارغة على برجه — مستعملة ببرجٍ آخر');
      expect(_plain(findingText(SpectrumFinding(radio: a, kind: PollutionKind.noise, value: -88, severe: false))), 'ضجيج مرتفع −88 dBm');
      expect(_plain(findingText(SpectrumFinding(radio: a, kind: PollutionKind.noise, value: -80, severe: true))), 'ضجيج عالٍ −80 dBm');
      final q = SpectrumFinding(
          radio: SpectrumRadio(device: a.device, radio: a.radio, site: 7, avgSignal: -62), kind: PollutionKind.quality, value: 58, severe: false);
      expect(_plain(findingText(q)), 'CCQ 58% وإشارة مشتركيه جيّدة (−62) — تداخلٌ محتمل');
      expect((signedText(-104), signedText(0), signedText(7)), ('−104', '0', '7'));
      expect(_plain(widthText(RadioBand.centered(5180, 20))), 'عرض القناة 20');
      expect(_plain(spanText(RadioBand.centered(5180, 20))), '5170–5190');
      expect(_plain(spanText(RadioBand.control(5180, 40))), 'قد يشغل 5150–5210', reason: 'اتّجاه الامتداد مجهول ⇒ أوسع الاحتمال بصيغته');
      expect(_plain(rangeText(RadioBand.centered(5180, 5))), '5177.5–5182.5');
      expect((modeText(const RadioInfo(isAp: true)), modeText(const RadioInfo(isAp: false)), modeText(const RadioInfo())), ('بثّ', 'محطّة', null));
    });
  });

  group('من يدخل الخريطة', () {
    SpectrumCandidacy of(NetworkDevice d, [DeviceDetail? last]) => SpectrumScreen.candidacy(d, last);
    const yes = SpectrumCandidacy.yes;
    const maybe = SpectrumCandidacy.maybe;
    const no = SpectrumCandidacy.no;

    test('علامةٌ لاسلكيّة ونوعه سكتر/لنك/نقطة وصول — والأولت والعلامات السلكيّة خارجها', () {
      expect(of(_dev(1, 'S', model: '')), yes);
      expect(of(_dev(2, 'L', type: 'link', brand: 'ubnt', model: '')), yes);
      expect(of(_dev(3, 'A', type: 'ap', brand: 'mimosa', model: '')), yes);
      expect(of(_dev(4, 'C', type: 'switch', brand: 'cisco')), no);
      expect(of(_dev(5, 'O', type: 'sector', brand: 'vsol')), no);
      expect(of(_dev(6, 'B', type: 'sector', brand: 'ruijie', model: 'RG-EST350')), yes, reason: 'نوعه سكتر — علامة روجي وحدها لا تنفيه');
    });

    test('🚨 الموديل أوّلاً: الـBaseBox المسجَّلة «راوتر» سكتر (كما عند المالك) — والـCCR والـCRS ليسا راديو', () {
      expect(of(_dev(1, 'جهاز 3', type: 'router', model: 'BaseBox 5')), yes);
      expect(of(_dev(2, 'جهاز 10', type: 'router', model: 'SXT SA5')), yes);
      expect(of(_dev(3, 'لنك', type: 'other', brand: 'ubnt', model: 'PowerBeam M5 400')), yes);
      expect(of(_dev(4, 'سيرفر التوزيع', type: 'router', model: 'CCR1009-7G-1C-1S+')), no);
      expect(of(_dev(5, 'سويج', type: 'other', model: 'CRS326-24G-2S+')), no);
      expect(of(_dev(6, 'سويج', type: 'switch', model: '')), no);
    });

    test('راوتر/«أخرى» لا يقول موديله شيئاً: «ربّما» حتى يُقرأ — ثمّ قراءته تحسم', () {
      final r = _dev(7, 'R', type: 'router', model: '');
      expect(of(r), maybe);
      expect(of(_dev(8, 'X', type: 'other', model: 'RB912')), maybe);
      expect(of(r, _ap(5180)), yes);
      expect(of(r, const DeviceDetail(glance: DeviceGlance(hasRadio: true))), yes, reason: 'له راديو ولم يُقرأ تردّده ⇒ يُذكر');
      expect(of(r, const DeviceDetail(glance: DeviceGlance(hasRadio: false))), no);
      expect(of(r, const DeviceDetail()), maybe, reason: 'قراءةٌ لم تقل شيئاً');
      expect(of(_dev(9, 'CCR', type: 'router', model: 'CCR1009'), _ap(5180)), yes, reason: 'القراءة تغلب الموديل');
    });
  });

  group('الشاشة — شبكة المالك', () {
    for (final (name, width, dark, scale) in [
      ('390 ليل', 390.0, true, 1.0),
      ('390 فاتح', 390.0, false, 1.0),
      ('320 × خطّ 1.2 ليل', 320.0, true, 1.2),
      ('320 × خطّ 1.2 فاتح', 320.0, false, 1.2),
    ]) {
      testWidgets('$name: كلّ الأقسام بلا فيضان ولا استثناء', (t) async {
        await open(t, _ownerNetwork(), width: width, dark: dark, scale: scale, height: 4200);
        expect(t.takeException(), isNull);
        expect(textOf(t, headline), 'تشابكٌ في التردّد بين 3 أجهزة');
        expect(find.text('10 راديوات مقروءة · اثنان لم يُقرآ'), findsOneWidget);
        expect(find.byKey(const ValueKey('spectrum-chart-g5')), findsOneWidget);
        expect(find.byKey(const ValueKey('spectrum-chart-g24')), findsNothing, reason: 'لا راديو 2.4 ⇒ لا شريط له');
        for (final k in [conflicts, moves, findings, minor, radios, unread]) {
          expect(find.byKey(k), findsOneWidget, reason: '$k');
        }
        expect(readCalls, isEmpty, reason: 'كلّ المقروء راديوه كامل، والباقيان لا يُقرآن (غير متّصل · بلا بيانات دخول)');
        await close(t);
      });
    }

    testWidgets('التشابك مجموعةٌ مكبَّرة: اللنك فوق سكترَيه بأسمائها وتردّداتها، ثمّ سبب كلّ زوجٍ ومكانه', (t) async {
      await open(t, _ownerNetwork());
      final up = find.descendant(of: find.byKey(conflicts), matching: find.byType(SpectrumCloseUp));
      expect(up, findsOneWidget, reason: 'ثلاثة راديوات يربطها اللنك = مجموعةٌ واحدة');
      final labels = [for (final e in find.descendant(of: up, matching: find.byType(Text)).evaluate()) _plain((e.widget as Text).data ?? '')];
      expect(labels, [
        'لنك المركز', '5810 / 40',
        'SEMZ 2', '5810 / 20',
        'SEMZ 3', '5830 / 20',
        // حوافّ النطاقات على المحور
        '5800', '5820', '5840',
      ]);
      expect(within(conflicts, _isoPair('SEMZ 2', 'لنك المركز')), findsOneWidget);
      expect(find.descendant(of: find.byKey(conflicts), matching: find.textContaining('برج الشهداء')), findsOneWidget);
      expect(find.descendant(of: find.byKey(conflicts), matching: find.textContaining('بلا منطقة — لا يُعرف هل هما متجاوران')), findsOneWidget,
          reason: 'SEMZ 3 بلا منطقة ⇒ يُقال، ولا يُفترض أنّه بعيد');
      await close(t);
    });

    testWidgets('الاقتراح نقلةٌ واحدة تحلّ التشابكين، بتحذيره — والفراغات بين أجهزته', (t) async {
      await open(t, _ownerNetwork());
      final title = find.descendant(of: find.byKey(moves), matching: find.textContaining(' إلى '));
      expect(_plain(t.widget<Text>(title).data!), 'انقل لنك المركز إلى 5710 MHz');
      expect(find.descendant(of: find.byKey(moves), matching: find.textContaining('فارغة من كلّ أجهزتك')), findsOneWidget);
      expect(find.descendant(of: find.byKey(moves), matching: find.textContaining('تأكّد أنّ القناة مسموحةٌ على الجهاز وأنّ الجوّ حوله فارغ')),
          findsOneWidget);
      final gaps = find.descendant(of: find.byKey(const ValueKey('spectrum-gaps')), matching: find.byType(Text));
      expect([for (final e in gaps.evaluate()) _plain((e.widget as Text).data!)],
          ['فارغة من أجهزتك:', '5220–5375', '5430–5485', '5505–5525', '5545–5580', '5600–5780']);
      expect(find.textContaining('«فارغة» تعني فارغةً من أجهزتك — لا أنّ الجوّ فارغ'), findsOneWidget);
      await close(t);
    });

    testWidgets('قنواتٌ تستحقّ النظر: جودةٌ منخفضة بإشارةٍ جيّدة، وضجيجٌ مرتفع', (t) async {
      await open(t, _ownerNetwork());
      final texts = [
        for (final e in find.descendant(of: find.byKey(findings), matching: find.byType(Text)).evaluate()) _plain((e.widget as Text).data ?? '')
      ];
      expect(texts, containsAll(['X8G · 5535 MHz', 'CCQ 58% وإشارة مشتركيه جيّدة (−62) — تداخلٌ محتمل', 'X9G · 5590 MHz', 'ضجيج مرتفع −88 dBm']));
      await close(t);
    });

    testWidgets('التلاصق وتشابك الأبراج مطويٌّ بعدده — يُفتح بنقرة ويُطوى بأخرى', (t) async {
      await open(t, _ownerNetwork());
      expect(find.text('تلاصقٌ وتشابكٌ بين الأبراج (3)'), findsOneWidget);
      expect(find.descendant(of: find.byKey(minor), matching: find.textContaining('متلاصقتان بلا فاصل')), findsNothing);
      await t.tap(find.text('تلاصقٌ وتشابكٌ بين الأبراج (3)'));
      await t.pump();
      expect(find.descendant(of: find.byKey(minor), matching: find.textContaining('متلاصقتان بلا فاصل')), findsNWidgets(3));
      expect(within(minor, _isoPair('5790 / 20', '5810 / 40', sep: '  ·  ')), findsOneWidget, reason: 'بلا تكبير ⇒ سطر التردّدين');
      expect(t.takeException(), isNull);
      await t.tap(find.text('تلاصقٌ وتشابكٌ بين الأبراج (3)'));
      await t.pump();
      expect(find.descendant(of: find.byKey(minor), matching: find.textContaining('متلاصقتان بلا فاصل')), findsNothing);
      await close(t);
    });

    testWidgets('الراديوات بترتيب التردّد بأرقامها، والمتشابك مميَّز — ونقرة الصفّ تفتح جهازه', (t) async {
      final opened = <String>[];
      await open(t, _ownerNetwork(), onOpen: (d) => opened.add(d.name));
      final names = ['سكتر الشمال', 'سكتر الجنوب', 'سكتر الشرق', 'سكتر الغرب', 'X8G', 'X9G', 'SEMZ', 'SEMZ 2', 'لنك المركز', 'SEMZ 3'];
      final ys = [for (final n in names) t.getTopLeft(within(radios, n)).dy];
      expect(ys, [...ys]..sort(), reason: 'من الأدنى تردّداً');
      expect(within(radios, 'بثّ · برج الحيدريّة'), findsNWidgets(4));
      expect(within(radios, 'بثّ'), findsOneWidget, reason: 'SEMZ 3 بلا منطقة');
      expect(find.descendant(of: find.byKey(radios), matching: find.text(_iso('5800–5840'))), findsOneWidget);
      expect(find.descendant(of: find.byKey(radios), matching: find.textContaining('9 متّصل')), findsOneWidget);
      await t.tap(within(radios, 'X9G'));
      await t.pump();
      expect(opened, ['X9G']);
      await close(t);
    });

    testWidgets('خارج الحساب: كلّ جهازٍ لم يُقرأ بسببه', (t) async {
      await open(t, _ownerNetwork());
      expect(within(unread, 'سكتر المخزن'), findsOneWidget);
      expect(within(unread, 'غير متّصل'), findsOneWidget);
      expect(within(unread, 'لنك القرية'), findsOneWidget);
      expect(within(unread, 'بلا بيانات دخول'), findsOneWidget);
      await close(t);
    });
  });

  group('الشاشة — بقيّة الأحوال', () {
    testWidgets('لا تشابك: عنوانٌ أخضر بلا قسم تشابكٍ ولا اقتراح', (t) async {
      DeviceStatsCache.instance.putLight(1, _ap(5180, clients: 3));
      DeviceStatsCache.instance.putLight(2, _ap(5500, clients: 3));
      await open(t, [_dev(1, 'A', region: 1), _dev(2, 'B', region: 1)]);
      expect(textOf(t, headline), 'لا تشابك بين أجهزتك المقروءة');
      expect(find.text('راديوان مقروءان'), findsOneWidget);
      for (final k in [conflicts, moves, findings, minor, unread]) {
        expect(find.byKey(k), findsNothing, reason: '$k');
      }
      expect(find.byKey(radios), findsOneWidget);
      await close(t);
    });

    testWidgets('لا أجهزة لاسلكيّة: شرحٌ لا شاشةٌ فارغة، وزرّ الإعادة معطَّل', (t) async {
      await open(t, [_dev(1, 'سويج', type: 'switch', brand: 'cisco')]);
      expect(find.text('لا أجهزة لاسلكيّة في قائمتك'), findsOneWidget);
      expect(t.widget<IconButton>(find.byKey(const ValueKey('spectrum-refresh'))).onPressed, isNull);
      await close(t);
    });

    testWidgets('🚨 سكتراتٌ مسجَّلة «راوتر» ولم تُقرأ بعد تدخل بموديلها: تُقرأ هنا ولا تغيب بصمت', (t) async {
      SpectrumScreen.readDevice = (d) async {
        readCalls.add(d.id);
        return _result(_ap(d.id == 1 ? 5180 : 5190, clients: 4));
      };
      final devices = [
        _dev(1, 'جهاز 3', type: 'router', model: 'BaseBox 5', region: 1),
        _dev(2, 'جهاز 6', type: 'router', model: 'BaseBox 5', region: 1),
        _dev(3, 'سيرفر التوزيع', type: 'router', model: 'CCR1009-7G-1C-1S+', region: 1),
      ];
      for (final d in devices) {
        NetworkDevicesApi.debugSeedCredentials(d.id, const {'user': 'admin', 'pass': 'x'}, DateTime.now());
      }
      await open(t, devices);
      expect(readCalls, [1, 2], reason: 'الـCCR لا يُسأل');
      expect(textOf(t, headline), 'تشابكٌ في التردّد بين جهازين');
      expect(within(radios, 'جهاز 3'), findsOneWidget);
      expect(find.text('سيرفر التوزيع'), findsNothing);
      await close(t);
    });

    testWidgets('راوتر بلا موديلٍ يُعرف يُقرأ بهدوء: له راديو ⇒ يدخل؛ بلا راديو أو لم يُجب ⇒ لا يُذكر', (t) async {
      DeviceStatsCache.instance.putLight(1, _ap(5180, clients: 3));
      final pending = <int, Completer<ProbeResult>>{};
      SpectrumScreen.readDevice = (d) {
        readCalls.add(d.id);
        return (pending[d.id] = Completer<ProbeResult>()).future;
      };
      final devices = [
        _dev(1, 'سكتر', region: 1),
        _dev(2, 'لوحة قديمة', type: 'router', model: '', region: 1),
        _dev(3, 'راوتر المكتب', type: 'router', model: '', region: 1),
        _dev(4, 'راوتر صامت', type: 'other', model: '', region: 1),
        _dev(5, 'واي فاي جديد', type: 'router', model: '', region: 1),
      ];
      for (final d in devices) {
        NetworkDevicesApi.debugSeedCredentials(d.id, const {'user': 'admin', 'pass': 'x'}, DateTime.now());
      }
      await open(t, devices);
      expect(readCalls, [2, 3, 4, 5]);
      expect(textOf(t, progress), 'يقرأ التردّدات… 0 من 4');
      expect(find.byKey(unread), findsNothing, reason: 'ما لم يثبت له راديو لا يُذكر — حتى وهو يُقرأ');
      pending[2]!.complete(_result(_ap(5185, clients: 2)));
      pending[3]!.complete(_result(const DeviceDetail(glance: DeviceGlance(hasRadio: false))));
      pending[4]!.completeError(StateError('boom'));
      // له راديو (wifi بـRouterOS 7) ولم يُقرأ تردّده ⇒ يُذكر بسببه
      pending[5]!.complete(_result(const DeviceDetail(glance: DeviceGlance(hasRadio: true))));
      await t.pump();
      await t.pump();
      expect(find.byKey(progress), findsNothing);
      expect(within(radios, 'لوحة قديمة'), findsOneWidget);
      expect(textOf(t, headline), 'تشابكٌ في التردّد بين جهازين');
      expect(find.text('راوتر المكتب'), findsNothing);
      expect(find.text('راوتر صامت'), findsNothing);
      expect(within(unread, 'واي فاي جديد'), findsOneWidget);
      expect(within(unread, 'لا راديو مقروء عليه'), findsOneWidget);
      expect(find.text('راديوان مقروءان · واحدٌ لم يُقرأ'), findsOneWidget);
      await close(t);
    });

    testWidgets('راوتراتٌ قُرئت كلّها ولا راديو لأحدها ⇒ شرح «لا أجهزة لاسلكيّة» لا خلاصةٌ فارغة', (t) async {
      SpectrumScreen.readDevice = (d) async {
        readCalls.add(d.id);
        return _result(const DeviceDetail(glance: DeviceGlance(hasRadio: false)));
      };
      await open(t, [_dev(1, 'راوتر', type: 'router', model: '', region: 1)]);
      expect(readCalls, [1]);
      expect(find.text('لا أجهزة لاسلكيّة في قائمتك'), findsOneWidget);
      expect(find.byKey(const ValueKey('spectrum-summary')), findsNothing);
      await close(t);
    });

    testWidgets('راديو قُرئ تردّده ولم يُعرف عرضه: خارج الحساب بتردّده — لا عرض مخترع', (t) async {
      DeviceStatsCache.instance.putLight(1, _ap(5180));
      DeviceStatsCache.instance
          .putLight(2, const DeviceDetail(radios: [RadioInfo(freqMhz: 5180, isAp: true)], glance: DeviceGlance(isAp: true)));
      DeviceStatsCache.instance.putLight(3, const DeviceDetail(radios: [RadioInfo(isAp: false)]));
      await open(t, [_dev(1, 'A', region: 1), _dev(2, 'روجي', brand: 'ruijie', region: 1), _dev(3, 'محطّة', type: 'link', region: 1)]);
      expect(textOf(t, headline), 'لا تشابك بين أجهزتك المقروءة', reason: 'ما بلا نطاق لا يُحكم عليه');
      expect(find.text('راديو واحد مقروء · اثنان لم يُقرآ'), findsOneWidget);
      expect(_plain(t.widget<Text>(find.descendant(of: find.byKey(unread), matching: find.textContaining('عرض القناة لم يُقرأ'))).data!),
          '5180 MHz — عرض القناة لم يُقرأ');
      expect(within(unread, 'تردّده لم يُقرأ'), findsOneWidget);
      await close(t);
    });

    testWidgets('ما لم يُقرأ راديوه يُقرأ هنا: تقدّمٌ بالعدد، ثمّ يدخل الخريطة — والفاشل بسببه', (t) async {
      DeviceStatsCache.instance.putLight(1, _ap(5180, clients: 3));
      final pending = <int, Completer<ProbeResult>>{};
      SpectrumScreen.readDevice = (d) {
        readCalls.add(d.id);
        return (pending[d.id] = Completer<ProbeResult>()).future;
      };
      final devices = [_dev(1, 'مقروء', region: 1), _dev(2, 'جديد', region: 1), _dev(3, 'صامت', region: 1)];
      // الاعتمادات جاهزة ⇒ لا طلب دفعةٍ من الخادم في الاختبار
      for (final d in devices) {
        NetworkDevicesApi.debugSeedCredentials(d.id, const {'user': 'admin', 'pass': 'x'}, DateTime.now());
      }
      await open(t, devices);
      expect(readCalls, [2, 3], reason: 'المقروء لا يُعاد');
      expect(textOf(t, progress), 'يقرأ التردّدات… 0 من 2');
      expect(within(unread, 'يُقرأ الآن…'), findsNWidgets(2));
      expect(t.widget<IconButton>(find.byKey(const ValueKey('spectrum-refresh'))).onPressed, isNull, reason: 'لا إعادة أثناء القراءة');

      pending[2]!.complete(_result(_ap(5180, clients: 9)));
      await t.pump();
      await t.pump();
      expect(textOf(t, progress), 'يقرأ التردّدات… 1 من 2');
      expect(textOf(t, headline), 'تشابكٌ في التردّد بين جهازين', reason: 'الجديد على قناة المقروء');
      expect(within(radios, 'جديد'), findsOneWidget);

      pending[3]!.completeError(StateError('boom'));
      await t.pump();
      await t.pump();
      expect(find.byKey(progress), findsNothing);
      expect(within(unread, 'صامت'), findsOneWidget);
      expect(within(unread, 'تعذّرت قراءته'), findsOneWidget);
      expect(find.text('راديوان مقروءان · واحدٌ لم يُقرأ'), findsOneWidget);
      await close(t);
    });

    testWidgets('جهازٌ لا يجيب: «لم يُجب في المهلة» بعد مهلة الشاشة — لا «يقرأ…» معلّقاً', (t) async {
      SpectrumScreen.readDevice = (d) {
        readCalls.add(d.id);
        return Completer<ProbeResult>().future;
      };
      await open(t, [_dev(2, 'معلّق', region: 1)]);
      expect(within(unread, 'يُقرأ الآن…'), findsOneWidget);
      await t.pump(SpectrumScreen.readTimeout + const Duration(seconds: 1));
      await t.pump();
      expect(within(unread, 'لم يُجب في المهلة'), findsOneWidget);
      expect(find.byKey(progress), findsNothing);
      await close(t);
    });

    testWidgets('قراءة القائمة الناقصة (سألت واجهات البثّ وحدها) تُعاد كاملةً هنا — والكاملة لا', (t) async {
      DeviceStatsCache.instance.putLight(1, _ap(5180, clients: 3, partial: true));
      DeviceStatsCache.instance.putLight(2, _ap(5500, clients: 3));
      SpectrumScreen.readDevice = (d) async {
        readCalls.add(d.id);
        // الكاملة: راديو البثّ ومعه محطّة الوصلة على اللوحة نفسها
        return _result(DeviceDetail(radios: [
          RadioInfo(name: 'wlan1', band: RadioBand.centered(5180, 20), isAp: true, clients: 3),
          RadioInfo(name: 'wlan2', band: RadioBand.centered(5500, 20), isAp: false, ssid: 'Uplink'),
        ]));
      };
      await open(t, [_dev(1, 'لوحة بكرتين', region: 1), _dev(2, 'سكتر', region: 1)]);
      expect(readCalls, [1]);
      expect(within(radios, 'لوحة بكرتين · wlan1'), findsOneWidget);
      expect(within(radios, 'لوحة بكرتين · wlan2'), findsOneWidget);
      expect(textOf(t, headline), 'تشابكٌ في التردّد بين جهازين', reason: 'محطّة الوصلة على قناة السكتر — كانت تفوت بقراءة القائمة');
      await close(t);
    });

    testWidgets('«أعد القراءة» يقرأ الكلّ من جديد — إلّا ما لا يُقرأ أصلاً', (t) async {
      DeviceStatsCache.instance.putLight(1, _ap(5180, clients: 3));
      DeviceStatsCache.instance.putLight(2, _ap(5500, clients: 3));
      var next = 5200;
      SpectrumScreen.readDevice = (d) async {
        readCalls.add(d.id);
        return _result(_ap(next += 100, clients: 1));
      };
      final devices = [_dev(1, 'A', region: 1), _dev(2, 'B', region: 1), _dev(3, 'مطفأ', status: 'offline')];
      for (final d in devices) {
        NetworkDevicesApi.debugSeedCredentials(d.id, const {'user': 'admin', 'pass': 'x'}, DateTime.now());
      }
      await open(t, devices);
      expect(readCalls, isEmpty);
      await t.tap(find.byKey(const ValueKey('spectrum-refresh')));
      await t.pump();
      await t.pump();
      expect(readCalls, [1, 2]);
      expect(find.descendant(of: find.byKey(radios), matching: find.text(_iso('5300'))), findsOneWidget, reason: 'القراءة الجديدة تُعرض');
      expect(within(unread, 'غير متّصل'), findsOneWidget);
      await close(t);
    });

    testWidgets('ترتيب الأبراج يُسقط ما ليس تشابكاً: سكتران ثبّتهما الوكيل متعاكسين، وطرفا وصلةٍ ربطها في «الترابط»', (t) async {
      DeviceStatsCache.instance.putLight(1, _ap(5180, clients: 3));
      DeviceStatsCache.instance.putLight(2, _ap(5180, clients: 3));
      DeviceStatsCache.instance.putLight(3, _ap(5500, clients: 1, ssid: 'x'));
      DeviceStatsCache.instance.putLight(
          4, DeviceDetail(radios: [RadioInfo(name: 'wlan1', band: RadioBand.centered(5500, 20), isAp: false, ssid: 'y')]));
      final layouts = Completer<TowerLayouts>();
      SpectrumScreen.loadLayouts = () => layouts.future;
      await open(t, [
        _dev(1, 'شمال', region: 1),
        _dev(2, 'جنوب', region: 1),
        _dev(3, 'طرف أ', type: 'link', region: 1),
        _dev(4, 'طرف ب', type: 'link', region: 1),
      ]);
      expect(textOf(t, headline), 'تشابكٌ في التردّد بين 4 أجهزة', reason: 'قبل وصول ترتيب الأبراج: الحساب بلا استثناءاته');
      layouts.complete(const TowerLayouts(
        placements: {
          1: TowerPlacement(deviceId: 1, level: TowerLevel.upper, azimuth: 0, fixed: true),
          2: TowerPlacement(deviceId: 2, level: TowerLevel.upper, azimuth: 180, fixed: true),
        },
        links: [TowerLink(id: 1, aDeviceId: 3, bDeviceId: 4)],
      ));
      await t.pump();
      await t.pump();
      expect(textOf(t, headline), 'لا تشابك بين أجهزتك المقروءة');
      expect(find.byKey(conflicts), findsNothing);
      await close(t);
    });

    testWidgets('عرضٌ ٤٠ لم يُقرأ اتّجاهه: الصفّ يقولها ويعرض أوسع الاحتمال، والتشابك «محتمل» — بلا فيضان على 320 × 1.2', (t) async {
      DeviceStatsCache.instance.putLight(1, _ap(5700, band: RadioBand.control(5700, 40), clients: 3));
      DeviceStatsCache.instance.putLight(2, _ap(5725, clients: 3));
      await open(t, [_dev(1, 'سكتر باسمٍ طويلٍ جدّاً على البرج الشماليّ', region: 1), _dev(2, 'جار', region: 1)], width: 320, scale: 1.2);
      expect(t.takeException(), isNull);
      expect(within(radios, 'اتّجاه الامتداد لم يُقرأ'), findsOneWidget);
      expect(find.descendant(of: find.byKey(radios), matching: find.textContaining('قد يشغل')), findsOneWidget);
      expect(find.text('راديوان مقروءان · التشابك محتمل لا مؤكَّد'), findsOneWidget);
      expect(find.descendant(of: find.byKey(conflicts), matching: find.textContaining('قد يتراكبان حتى')), findsOneWidget);
      // الاسم الطويل يبقى له عرضٌ يُقرأ به (لا يُسحق بعمود الأرقام)
      final name = t.getSize(within(radios, 'سكتر باسمٍ طويلٍ جدّاً على البرج الشماليّ'));
      expect(name.width, greaterThan(110));
      await close(t);
    });

    testWidgets('تعذّر جلب ترتيب الأبراج لا يوقف الشاشة — الحساب بلا استثناءاته', (t) async {
      DeviceStatsCache.instance.putLight(1, _ap(5180, clients: 3));
      DeviceStatsCache.instance.putLight(2, _ap(5180, clients: 3));
      SpectrumScreen.loadLayouts = () async => throw StateError('offline');
      await open(t, [_dev(1, 'A', region: 1), _dev(2, 'B', region: 1)]);
      expect(t.takeException(), isNull);
      expect(textOf(t, headline), 'تشابكٌ في التردّد بين جهازين');
      await close(t);
    });

    testWidgets('نطاقان (2.4 و5): شريطٌ لكلٍّ بعنوانه', (t) async {
      DeviceStatsCache.instance.putLight(1, _ap(2437, clients: 3));
      DeviceStatsCache.instance.putLight(2, _ap(2437, clients: 3));
      DeviceStatsCache.instance.putLight(3, _ap(5500, clients: 3));
      await open(t, [_dev(1, 'A', region: 1), _dev(2, 'B', region: 1), _dev(3, 'C', region: 1)]);
      expect(find.byKey(const ValueKey('spectrum-chart-g24')), findsOneWidget);
      expect(find.byKey(const ValueKey('spectrum-chart-g5')), findsOneWidget);
      expect(find.text(_iso('2.4 GHz')), findsOneWidget);
      expect(find.text(_iso('5 GHz')), findsOneWidget);
      expect(find.text('متشابك'), findsOneWidget, reason: 'المفتاح في شريط النطاق المتشابك وحده');
      await close(t);
    });
  });
}

String _iso(String s) => '\u2068$s\u2069';
String _isoPair(String a, String b, {String sep = ' ↔ '}) => '${_iso(a)}$sep${_iso(b)}';
