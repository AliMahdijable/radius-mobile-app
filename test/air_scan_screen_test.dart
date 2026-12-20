import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/mikrotik_air_scan.dart';
import 'package:rad_mysvcs/api/mikrotik_api.dart';
import 'package:rad_mysvcs/models/air_scan.dart';
import 'package:rad_mysvcs/models/device_region.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/models/radio_band.dart';
import 'package:rad_mysvcs/models/tower_layout.dart';
import 'package:rad_mysvcs/screens/network_devices/device_vitals.dart';
import 'package:rad_mysvcs/screens/network_devices/spectrum/air_scan_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/spectrum/air_scan_text.dart';
import 'package:rad_mysvcs/screens/network_devices/spectrum/spectrum_logic.dart';
import 'package:rad_mysvcs/screens/network_devices/spectrum/spectrum_screen.dart';
import 'package:rad_mysvcs/services/deep_probe_scheduler.dart';
import 'package:rad_mysvcs/services/device_stats_cache.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/theme/colors.dart';

import 'sim_el/sim_harness.dart';

/// «فحص الجوّ» — الشاشة والنصوص وربطها بشاشة «تشابك التردّدات» (٢٠ ديسمبر، المرحلة الثانية). القارئ والحساب في air_scan_test.

NetworkDevice _dev(int id, String name,
        {String type = 'sector', String brand = 'mikrotik', String protocol = 'api', int? region, String status = 'online'}) =>
    NetworkDevice(
      id: id,
      adminId: '2',
      name: name,
      type: type,
      brand: brand,
      model: brand == 'ubnt' ? 'PowerBeam M5 400' : 'BaseBox 5',
      ip: '10.200.187.${id % 250}',
      port: 8728,
      protocol: protocol,
      regionId: region,
      lastStatus: status,
      hasCredentials: true,
      createdAt: DateTime.utc(2026, 9, 1),
    );

AirRadioState _state({String name = 'wlan1', bool ap = true, int? clients = 0, String scan = '5200-5400', String protocol = '802.11', int freq = 5385}) =>
    AirRadioState(name: name, isAp: ap, band: RadioBand.centered(freq, 20), clients: clients, scanList: scan, protocol: protocol);

/// قياسٌ على 5200–5400: 30٪ في كلّ مكان، وادٍ هادئ عند 5255 (3٪)، وقناته 5385 بـ21٪. كلّ وادٍ مركزه ±10 (ما تغطّيه قناة 20).
AirScan _scan({bool background = false, bool? back = true, DateTime? at, Map<int, double> quiet = const {5255: 3, 5385: 21}}) {
  final v = <int, double>{};
  for (final e in quiet.entries) {
    for (var d = -10; d <= 10; d += 5) {
      v[e.key + d] = math.min(v[e.key + d] ?? double.infinity, e.value);
    }
  }
  final nets = AirScan.networksFromRows([
    {'address': 'A1', 'ssid': 'Al-Noor Net', 'channel': '5285/20/an', 'sig': '-64', 'nf': '-100', 'snr': '36'},
    {'address': 'A2', 'ssid': 'TowerNorth', 'channel': '5380/20/an', 'sig': '-71', 'nf': '-100', 'snr': '29'},
    {'address': 'A3', 'ssid': '', 'channel': '5200/20/a', 'sig': '-85'},
    for (var i = 0; i < 9; i++) {'address': 'B$i', 'ssid': 'Net-$i', 'channel': '${5300 + i * 5}/20/an', 'sig': '${-76 - i}'},
  ]);
  return AirScan(
    at: at ?? DateTime.now().subtract(const Duration(minutes: 2)),
    iface: 'wlan1',
    own: RadioBand.centered(5385, 20),
    background: background,
    usage: background ? const [] : [for (var f = 5200; f <= 5400; f += 5) AirUse(freqMhz: f, avgPct: v[f] ?? 30, peakPct: (v[f] ?? 30) + 6, noise: -100)],
    networks: nets,
    scanList: '5200-5400',
    backOnChannel: back,
    clientsBefore: 0,
  );
}

String _plain(String s) => s.replaceAll(RegExp('[\u2066-\u2069]'), '');

void main() {
  setUpAll(simSetUpAll);

  final defaultRadios = AirScanScreen.loadRadios;
  final defaultRun = AirScanScreen.runScan;
  late List<String> calls;

  setUp(() async {
    await simSetUp();
    AirScanStore.instance.clear();
    DeviceStatsCache.instance.clear();
    DeepProbeScheduler.instance.resetForTest();
    PermissionsService.debugSet(isEmployee: false);
    calls = [];
    AirScanScreen.loadRadios = (d) async {
      calls.add('radios');
      return [_state()];
    };
    AirScanScreen.runScan = (d, r, bg, onStep) async {
      calls.add(bg ? 'light' : 'full');
      return _scan(background: bg, at: DateTime.now());
    };
  });

  tearDown(() {
    AirScanScreen.loadRadios = defaultRadios;
    AirScanScreen.runScan = defaultRun;
    AirScanStore.instance.clear();
    DeviceStatsCache.instance.clear();
    PermissionsService.debugReset();
  });

  Future<void> open(WidgetTester t, NetworkDevice d,
      {double width = 390, bool dark = true, double scale = 1, double height = 3000, List<RadioBand> avoid = const [], List<RadioBand> elsewhere = const []}) async {
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpSim(t, SimVariant(width, dark: dark), settle: false, home: (_) => AirScanScreen(device: d, avoid: avoid, elsewhere: elsewhere));
    t.view.physicalSize = Size(width, height);
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  }

  String textOf(WidgetTester t, String key) => _plain(t.widget<Text>(find.byKey(ValueKey(key))).data!);
  Finder within(String card, String text) => find.descendant(of: find.byKey(ValueKey(card)), matching: find.text(text));
  List<String> textsIn(WidgetTester t, String card) => [
        for (final e in find.descendant(of: find.byKey(ValueKey(card)), matching: find.byType(Text)).evaluate()) _plain((e.widget as Text).data ?? ''),
      ];

  group('النصوص', () {
    test('حال الراديو: المتّصلون بصيغ العدد، والتغطية كما كتبها الجهاز', () {
      expect(airClientsText(_state(clients: 0)), 'بلا متّصلين الآن');
      expect(airClientsText(_state(clients: 1)), 'متّصل واحد الآن');
      expect(airClientsText(_state(clients: 2)), 'متّصلان الآن');
      expect(airClientsText(_state(clients: 7)), '7 متّصلين الآن');
      expect(airClientsText(_state(clients: 12)), '12 متّصلاً الآن');
      expect(airClientsText(_state(clients: null)), 'عدد المتّصلين لم يُقرأ', reason: 'لا صفر مخترع');
      expect(_plain(airCoverageText('5200-5400')), 'يغطّي الفحص قائمة مسح الجهاز وحدها: 5200–5400');
      expect(_plain(airCoverageText('5180,5200,5220')), 'يغطّي الفحص قائمة مسح الجهاز وحدها: 5180,5200,5220');
      expect(airCoverageText('default'), 'يغطّي الفحص كلّ ما يسمح به الجهاز (قائمة مسحه الافتراضيّة)');
      expect(airCoverageText(''), airCoverageText('default'));
      expect(_plain(airBandText(_state())), '5385 / 20');
      expect(airBandText(const AirRadioState(name: 'wlan1', isAp: true)), 'قناته لم تُقرأ');
    });

    test('التأكيد بأرقام الراديو: الفارغ والمشغول والمجهول، ووصلة البرجين', () {
      expect(airFullSeconds(_state()), 20, reason: '12 قياس + 8 شبكات لقائمة 5200–5400');
      expect(airFullSeconds(_state(scan: 'default')), 30);
      expect(airConfirmText(_state(clients: 0)), 'لا متّصلين عليه الآن. الراديو يترك قناته نحو 20 ثانية ليقيس الجوّ ثمّ يعود.');
      expect(airConfirmText(_state(clients: 6)),
          'عليه 6 متّصلين الآن: ينقطعون نحو 20 ثانية أثناء الفحص ثمّ يعودون وحدهم — الأفضل خارج وقت الذروة.');
      expect(airConfirmText(_state(clients: null)), startsWith('عدد المتّصلين عليه لم يُقرأ'));
      const behind = ' وإن كان راديو وصلةٍ بين برجين فكلّ ما خلفها ينقطع المدّة نفسها.';
      expect(airConfirmText(_state(clients: 1)), endsWith(behind), reason: 'متّصلٌ واحد = غالباً طرف وصلة');
      expect(airConfirmText(_state(clients: 0), link: true), endsWith(behind));
      expect(airConfirmText(_state(clients: 6)), isNot(contains('وصلةٍ')));
    });

    test('الانشغال ودرجته، والشبكات، وعمر الفحص، وخطوات التقدّم', () {
      expect((airPct(0.4), airPct(6.4), airPct(86.6)), ('<1%', '6%', '87%'));
      expect((airTone(9.9), airTone(10), airTone(29.9), airTone(30)), (AppTone.success, AppTone.warning, AppTone.warning, AppTone.danger));
      expect(_plain(airUseText(6.2, 12.4)), 'انشغال 6% · ذروة 12%');
      expect(airNeighborsText(0, null), 'لا شبكة مرئيّة عليها');
      expect(_plain(airNeighborsText(1, -72)), 'شبكة واحدة عليها، أقواها −72');
      expect(_plain(airNeighborsText(3, -68)), '3 شبكات عليها، أقواها −68');
      expect(airNeighborsText(2, null), 'شبكتان عليها');
      final now = DateTime(2026, 12, 20, 21, 30);
      expect(airWhenText(_scan(at: now), now), 'فحص كامل · الآن');
      expect(airWhenText(_scan(background: true, at: now.subtract(const Duration(minutes: 3))), now), 'فحص خفيف · قبل 3 د');
      expect(airStepText(AirScanStep.usage, 3, 8), 'يقيس انشغال التردّدات… 3 من 8 ث');
      expect(airStepText(AirScanStep.networks, 1, 8), 'يبحث عن الشبكات حوله… 1 من 8 ث');
      expect(airSsidText(const AirNetwork(bssid: 'x')), 'بلا اسم');
    });

    test('أيّ جهازٍ يُفحص هنا: ميكروتك بطريقٍ يصل الـAPI — لا SNMP ولا علامةٌ أخرى', () {
      expect(AirScanScreen.supports(_dev(1, 'S')), isTrue);
      expect(AirScanScreen.supports(_dev(2, 'S', protocol: 'ssh')), isTrue, reason: 'الـAPI يُجرَّب على 8728');
      expect(AirScanScreen.supports(_dev(3, 'S', protocol: 'snmp')), isFalse);
      expect(AirScanScreen.supports(_dev(4, 'PB', brand: 'ubnt')), isFalse, reason: 'airOS ينتظر تجربةً حيّة لصيغه');
    });
  });

  group('الشاشة', () {
    for (final (name, width, dark, scale) in [
      ('390 ليل', 390.0, true, 1.0),
      ('390 فاتح', 390.0, false, 1.0),
      ('320 × خطّ 1.2 ليل', 320.0, true, 1.2),
      ('320 × خطّ 1.2 فاتح', 320.0, false, 1.2),
    ]) {
      testWidgets('$name: حال الراديو والأزرار والنتيجة كاملةً بلا فيضان', (t) async {
        final d = _dev(17013, 'سكتر الجنوب بالاسم الطويل على البرج');
        AirScanStore.instance.put(d.id, _scan());
        AirScanScreen.loadRadios = (_) async => [_state(clients: 6)];
        await open(t, d, width: width, dark: dark, scale: scale, avoid: [RadioBand.centered(5420, 20)]);
        expect(t.takeException(), isNull);
        expect(textOf(t, 'air-radio-band'), '5385 / 20 · بثّ');
        expect(textOf(t, 'air-radio-clients'), '6 متّصلين الآن');
        for (final k in ['air-full', 'air-light', 'air-now', 'air-picks', 'air-usage', 'air-usage-chart', 'air-networks']) {
          expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
        }
        await close(t);
      });
    }

    testWidgets('🚨 الفحص الكامل: تأكيدٌ بأرقام الراديو أوّلاً — والإلغاء لا يفحص', (t) async {
      AirScanScreen.loadRadios = (_) async => [_state(clients: 6)];
      await open(t, _dev(1, 'سكتر الجنوب'));
      expect(textOf(t, 'air-full-hint'), 'يقيس انشغال التردّدات ويرى الشبكات حوله — الراديو يترك قناته نحو 20 ثانية.');
      await t.tap(find.byKey(const ValueKey('air-full')));
      await t.pumpAndSettle();
      expect(find.text('عليه 6 متّصلين الآن: ينقطعون نحو 20 ثانية أثناء الفحص ثمّ يعودون وحدهم — الأفضل خارج وقت الذروة.'), findsOneWidget);
      await t.tap(find.text('إلغاء'));
      await t.pumpAndSettle();
      expect(calls, isEmpty, reason: 'لا فحص بلا تأكيد');
      expect(find.byKey(const ValueKey('air-now')), findsNothing);

      await t.tap(find.byKey(const ValueKey('air-full')));
      await t.pumpAndSettle();
      await t.tap(find.text('افحص الآن'));
      await t.pumpAndSettle();
      expect(calls, ['full']);
      expect(find.byKey(const ValueKey('air-now')), findsOneWidget);
      expect(AirScanStore.instance.of(1, 'wlan1'), isNotNull, reason: 'النتيجة تُحفظ لشاشة التردّدات');
      await close(t);
    });

    testWidgets('التقدّم خطوةً خطوة بالثواني، والأزرار تختفي أثناء الفحص — ثمّ النتيجة', (t) async {
      final done = Completer<AirScan>();
      late void Function(AirScanStep, Duration) step;
      AirScanScreen.runScan = (d, r, bg, onStep) {
        calls.add('full');
        step = onStep;
        return done.future;
      };
      await open(t, _dev(1, 'سكتر'));
      await t.tap(find.byKey(const ValueKey('air-full')));
      await t.pumpAndSettle();
      await t.tap(find.text('افحص الآن'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(textOf(t, 'air-step'), 'يتّصل بالجهاز…');
      expect(find.byKey(const ValueKey('air-full')), findsNothing);
      step(AirScanStep.usage, const Duration(seconds: 8));
      await t.pump();
      expect(textOf(t, 'air-step'), 'يقيس انشغال التردّدات… 0 من 8 ث');
      step(AirScanStep.networks, const Duration(seconds: 8));
      await t.pump();
      expect(textOf(t, 'air-step'), 'يبحث عن الشبكات حوله… 0 من 8 ث');
      step(AirScanStep.verify, const Duration(seconds: 1));
      await t.pump();
      expect(textOf(t, 'air-step'), 'يتأكّد أنّ الراديو عاد لقناته…');
      done.complete(_scan(at: DateTime.now()));
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('air-progress')), findsNothing);
      expect(find.byKey(const ValueKey('air-full')), findsOneWidget);
      expect(find.byKey(const ValueKey('air-picks')), findsOneWidget);
      await close(t);
    });

    testWidgets('النتيجة: قناته الآن بانشغالها، وأهدأ القنوات بأرقامها — لا فوق جاره القريب، والمستعمَلة ببرجٍ آخر بعلامتها', (t) async {
      final d = _dev(1, 'سكتر');
      AirScanStore.instance.put(d.id, _scan(quiet: const {5255: 3, 5385: 21, 5300: 5, 5345: 2}));
      await open(t, d, avoid: [RadioBand.centered(5345, 20)], elsewhere: [RadioBand.centered(5300, 20)]);
      expect(textOf(t, 'air-now-use'), 'انشغال 21% · ذروة 27%');
      expect(textOf(t, 'air-now-neighbors'), 'شبكة واحدة عليها، أقواها −71');
      expect(textOf(t, 'air-when'), 'فحص كامل · قبل 2 د');
      final picks = textsIn(t, 'air-picks');
      expect(picks, containsAllInOrder(['انشغال 3% · ذروة 9%', 'لا شبكة مرئيّة عليها', 'فارغة من أجهزتك', '5255 / 20', '5245–5265']));
      expect(picks.any((x) => x.startsWith('5345 /')), isFalse, reason: '5345 (2٪) فوق سكتره القريب ⇒ لا تُقترح');
      expect(picks, containsAllInOrder(['5255 / 20', 'مستعملة ببرجٍ آخر عندك', '5300 / 20']),
          reason: 'المستعمَلة ببرجٍ آخر (5٪) تُقترح بعلامتها بعد الأهدأ بدرجة (3٪)');
      expect(picks.where((x) => x == 'ليست أهدأ من قناتك'), isNotEmpty, reason: 'ثالث المقترحات 30٪ وقناته 21٪ — يُقال');
      await close(t);
    });

    testWidgets('الشبكات المرئيّة: الأقوى أوّلاً بثمانٍ، والباقي بـ«اعرض الكلّ»؛ والمخفيّة «بلا اسم»', (t) async {
      final d = _dev(1, 'سكتر');
      AirScanStore.instance.put(d.id, _scan());
      await open(t, d);
      expect(find.text('الشبكات المرئيّة (12)'), findsOneWidget);
      expect(within('air-networks', '\u2068Al-Noor Net\u2069'), findsOneWidget);
      expect(within('air-networks', 'بلا اسم'), findsNothing, reason: 'الأضعف (−85) خلف «اعرض الكلّ»');
      await t.tap(find.byKey(const ValueKey('air-networks-more')));
      await t.pump();
      expect(within('air-networks', 'بلا اسم'), findsOneWidget);
      expect(find.text('اعرض الأقوى وحدها'), findsOneWidget);
      await close(t);
    });

    testWidgets('الفحص الخفيف: بلا تأكيد، يعرض الشبكات ولا يقترح قناةً (لا قياس انشغال)', (t) async {
      await open(t, _dev(1, 'سكتر'));
      await t.tap(find.byKey(const ValueKey('air-light')));
      await t.pumpAndSettle();
      expect(calls, ['radios', 'light']);
      expect(textOf(t, 'air-now-use'), 'الفحص الخفيف لا يقيس الانشغال');
      expect(find.byKey(const ValueKey('air-picks')), findsNothing);
      expect(find.byKey(const ValueKey('air-usage')), findsNothing);
      expect(find.byKey(const ValueKey('air-networks')), findsOneWidget);
      await close(t);
    });

    testWidgets('بروتوكول غير 802.11 (nv2): لا زرّ للفحص الخفيف — الكامل وحده', (t) async {
      AirScanScreen.loadRadios = (_) async => [_state(protocol: 'nv2')];
      await open(t, _dev(1, 'سكتر'));
      expect(find.byKey(const ValueKey('air-full')), findsOneWidget);
      expect(find.byKey(const ValueKey('air-light')), findsNothing);
      await close(t);
    });

    testWidgets('🚨 الراديو لم يعد لقناته بعد الفحص ⇒ تحذيرٌ صريح أعلى النتيجة', (t) async {
      final d = _dev(1, 'سكتر');
      AirScanStore.instance.put(d.id, _scan(back: false));
      await open(t, d);
      expect(find.byKey(const ValueKey('air-not-back')), findsOneWidget);
      AirScanStore.instance.put(d.id, _scan(back: null));
      await t.pump();
      expect(find.byKey(const ValueKey('air-not-back')), findsNothing, reason: 'تعذّر التحقّق ليس «لم يعد»');
      await close(t);
    });

    testWidgets('موظّفٌ بلا «إدارة الأجهزة»: الزرّان مقفلان بسببهما لا مخفيّان — ولا فحص', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: {'devices.view': true});
      await open(t, _dev(1, 'سكتر'));
      expect(find.byKey(const ValueKey('air-locked')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('air-full')), matching: find.byIcon(LucideIcons.lock300)), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('air-full')));
      await t.pump();
      expect(find.text('فحص الجوّ يحتاج صلاحيّة إدارة الأجهزة'), findsNWidgets(2), reason: 'السطر والإشعار');
      expect(calls, ['radios']);
      await t.pump(const Duration(seconds: 5));
      await close(t);
    });

    testWidgets('محطّة: فحصها يقطع وصلتها — لا زرّ، وبسببه؛ وجهازٌ بكرتين يُختار راديوه', (t) async {
      AirScanScreen.loadRadios = (_) async => [_state(name: 'wlan2', ap: false, freq: 5805), _state(name: 'wlan1', clients: 4)];
      await open(t, _dev(1, 'لوحة بكرتين'));
      expect(textOf(t, 'air-radio-band'), '5385 / 20 · بثّ', reason: 'راديو البثّ أوّلاً ولو جاء ثانياً');
      await t.tap(find.byKey(const ValueKey('air-radio-wlan2')));
      await t.pump();
      expect(textOf(t, 'air-radio-band'), '5805 / 20 · محطّة');
      expect(find.byKey(const ValueKey('air-station')), findsOneWidget);
      expect(find.byKey(const ValueKey('air-full')), findsNothing);
      await close(t);
    });

    testWidgets('تعذّر قراءة الحال أو الفحص: السبب بنصّه وزرّ إعادة — ورسالة الجهاز تُنسب له', (t) async {
      var fail = true;
      AirScanScreen.loadRadios = (_) async {
        calls.add('radios');
        if (fail) throw MikrotikException('فحص الجوّ يحتاج منفذ الـAPI (8728) مفتوحاً على الجهاز (IP ← Services ← api)');
        return [_state()];
      };
      await open(t, _dev(1, 'سكتر'));
      expect(find.text('فحص الجوّ يحتاج منفذ الـAPI (8728) مفتوحاً على الجهاز (IP ← Services ← api)'), findsOneWidget);
      fail = false;
      await t.tap(find.byKey(const ValueKey('air-retry')));
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('air-full')), findsOneWidget);

      AirScanScreen.runScan = (d, r, bg, onStep) async => throw MikrotikException('failure: interface is not running');
      await t.tap(find.byKey(const ValueKey('air-light')));
      await t.pumpAndSettle();
      expect(textOf(t, 'air-error'), 'رفض الجهاز الفحص: failure: interface is not running');
      expect(find.byKey(const ValueKey('air-full')), findsOneWidget, reason: 'يُعاد من الزرّ نفسه');
      await close(t);
    });

    testWidgets('جهازٌ غير متّصل: لا قراءة أصلاً — سببه', (t) async {
      await open(t, _dev(1, 'سكتر', status: 'offline'));
      expect(find.text('غير متّصل'), findsOneWidget);
      expect(calls, isEmpty);
      await close(t);
    });
  });

  group('من شاشة «تشابك التردّدات»', () {
    final layouts = SpectrumScreen.loadLayouts;
    final reader = SpectrumScreen.readDevice;
    setUp(() {
      SpectrumScreen.loadLayouts = () async => TowerLayouts.empty;
      SpectrumScreen.readDevice = (d) async => throw StateError('لا قراءة');
    });
    tearDown(() {
      SpectrumScreen.loadLayouts = layouts;
      SpectrumScreen.readDevice = reader;
    });

    DeviceDetail ap(int f, {int clients = 3}) => DeviceDetail(
          radios: [RadioInfo(name: 'wlan1', band: RadioBand.centered(f, 20), isAp: true, clients: clients)],
          glance: DeviceGlance(isAp: true, sectorClients: clients),
        );
    final regions = [DeviceRegion(id: 1, name: 'برج الشهداء', color: '#16A34A', createdAt: DateTime.utc(2026))];

    Future<void> spectrum(WidgetTester t, List<NetworkDevice> devices) async {
      await pumpSim(t, const SimVariant(390, dark: true), settle: false, home: (_) => SpectrumScreen(devices: devices, regions: regions));
      t.view.physicalSize = const Size(390, 3000);
      await t.pump(const Duration(milliseconds: 200));
      await t.pump(const Duration(milliseconds: 200));
    }

    testWidgets('«افحص الجوّ» بصفّ راديو البثّ لميكروتك وحده — ويفتح الشاشة بجيرانه (القريب لا يُقترح فوقه)', (t) async {
      DeviceStatsCache.instance.putLight(1, ap(5385));
      DeviceStatsCache.instance.putLight(2, ap(5420));
      DeviceStatsCache.instance.putLight(3, ap(5210));
      DeviceStatsCache.instance.putLight(4, ap(5700));
      DeviceStatsCache.instance
          .putLight(5, DeviceDetail(radios: [RadioInfo(name: 'wlan1', band: RadioBand.centered(5805, 20), isAp: false, ssid: 'up')]));
      final devices = [
        _dev(1, 'سكتر الجنوب', region: 1),
        _dev(2, 'سكتر الشرق', region: 1),
        _dev(3, 'سكتر بعيد', region: 9),
        _dev(4, 'لنك يوبيكويتي', type: 'link', brand: 'ubnt', region: 1),
        _dev(5, 'محطّة ميكروتك', type: 'link', region: 1),
        _dev(6, 'سكتر SNMP', protocol: 'snmp', region: 1),
      ];
      DeviceStatsCache.instance.putLight(6, ap(5500));
      await spectrum(t, devices);
      expect(find.byKey(const ValueKey('spectrum-air-1-wlan1')), findsOneWidget);
      expect(find.byKey(const ValueKey('spectrum-air-2-wlan1')), findsOneWidget);
      expect(find.byKey(const ValueKey('spectrum-air-4-wlan1')), findsNothing, reason: 'يوبيكويتي لم يُدعم بعد');
      expect(find.byKey(const ValueKey('spectrum-air-5-wlan1')), findsNothing, reason: 'محطّة');
      expect(find.byKey(const ValueKey('spectrum-air-6-wlan1')), findsNothing, reason: 'SNMP قراءةٌ فقط');
      await t.tap(find.byKey(const ValueKey('spectrum-air-1-wlan1')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      final screen = t.widget<AirScanScreen>(find.byType(AirScanScreen));
      expect((screen.device.id, screen.iface), (1, 'wlan1'));
      expect(screen.avoid.map((b) => b.controlMhz).toSet(), {5420, 5700, 5805, 5500}, reason: 'أجهزة برجه — بثّاً ومحطّةً ولنكاً');
      expect(screen.elsewhere.map((b) => b.controlMhz), [5210], reason: 'برجٌ آخر');
      await close(t);
    });

    testWidgets('بعد الفحص: صفّ الراديو يعرض «أهدأ قناة»، والاقتراح يقول الجوّ عند هدفه — أو أنّه لم يُفحص', (t) async {
      DeviceStatsCache.instance.putLight(1, ap(5385, clients: 2));
      DeviceStatsCache.instance.putLight(2, ap(5385, clients: 9));
      final devices = [_dev(1, 'سكتر أ', region: 1), _dev(2, 'سكتر ب', region: 1)];
      await spectrum(t, devices);
      expect(_plain(t.widget<Text>(find.byKey(const ValueKey('spectrum-move-air'))).data!),
          'افحص الجوّ من صفّه بالأسفل قبل النقل — الاقتراح من أجهزتك وحدها');
      final target = analyzeSpectrum([
        for (final d in devices)
          SpectrumRadio(device: d, radio: (DeviceStatsCache.instance.listDetailOf(d.id, const Duration(hours: 1))!.detail as DeviceDetail).radios.single, site: 1),
      ]).moves.single;
      expect(target.radio.id, 1, reason: 'الأقلّ مشتركين يُنقل');
      // فحصٌ يغطّي هدف الاقتراح بانشغال 4٪
      AirScanStore.instance.put(1, _scan(quiet: {target.to.controlMhz: 4, 5255: 3, 5385: 21}));
      await t.pump();
      final within5400 = target.to.controlMhz >= 5210 && target.to.controlMhz <= 5390;
      expect(_plain(t.widget<Text>(find.byKey(const ValueKey('spectrum-move-air'))).data!),
          within5400 ? 'الجوّ عندها بآخر فحص: انشغال 4% · ذروة 10%' : 'الجوّ عند هذه القناة لم يُفحص — خارج قائمة مسح الجهاز');
      expect(find.descendant(of: find.byKey(const ValueKey('spectrum-air-1-wlan1')), matching: find.textContaining('أهدأ قناة')), findsOneWidget);
      // فحصٌ قديم (أكثر من نصف ساعة) لا يُبنى عليه
      AirScanStore.instance.put(1, _scan(at: DateTime.now().subtract(const Duration(minutes: 45))));
      await t.pump();
      expect(find.descendant(of: find.byKey(const ValueKey('spectrum-air-1-wlan1')), matching: find.textContaining('أهدأ قناة')), findsNothing);
      await close(t);
    });
  });
}
