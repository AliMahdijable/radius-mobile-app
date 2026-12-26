// شاشة «الفحص الشامل» (٦ نوفمبر): تقريرٌ منفصل لكلّ جهاز — الطافي أوّلاً، والسكتر بمشتركيه، والسويج بمنافذه، والأعداد فلاتر،
// والنقر يفتح الكلّ؛ واللقطة تُحفظ للفحص التالي. الشبكة بدائل (debugProbe/debugFetch/debugLimits).
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/network_devices/check/devices_check_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/device_vitals.dart';
import 'package:rad_mysvcs/services/device_stats_cache.dart';
import 'package:rad_mysvcs/services/device_sweep_coordinator.dart';
import 'package:rad_mysvcs/services/devices_check.dart';
import 'package:rad_mysvcs/services/devices_check_runner.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sim_el/sim_harness.dart';
import 'support/amber_scan.dart';

NetworkDevice _d(int id, String name, String type, {String brand = 'mikrotik', bool creds = true}) => NetworkDevice(
      id: id,
      adminId: '2',
      name: name,
      type: type,
      brand: brand,
      ip: '10.9.0.$id',
      port: 8728,
      protocol: 'api',
      hasCredentials: creds,
      lastStatus: 'online',
      createdAt: DateTime(2026, 11, 1),
    );

ProbeResult _r(DeviceDetail detail) => ProbeResult(vitals: const [], detail: detail, counters: const {});

void main() {
  setUpAll(simSetUpAll);

  final devices = [
    _d(1, 'راوتر التوزيع', 'router'),
    _d(2, 'سكتر الشمال', 'sector', brand: 'ubnt'),
    _d(3, 'سويج الكابينة', 'switch'),
    _d(4, 'لنك القرية', 'link', brand: 'ubnt'),
    _d(5, 'كاميرا', 'camera', brand: 'other', creds: false),
    _d(6, 'سيرفر', 'router'),
  ];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DevicesCheckRunner.debugLimits = () async => const CheckLimits(subSignal: -70, subCcq: 50);
    DevicesCheckRunner.debugSubscribers = () async => [
          Subscriber.fromJson(const {'idx': '7', 'username': 'weak.user@popq', 'last_mac': 'AA:BB:CC:00:00:01'}),
        ];
    DevicesCheckRunner.debugProbe = (d) async => (
          status: d.id == 4 ? 'offline' : 'online',
          responseMs: d.id == 4 ? null : 3,
          packetLoss: d.id == 6 ? 33.0 : 0.0,
          serviceOk: true,
        );
    DevicesCheckRunner.debugFetch = (d) async => switch (d.id) {
          1 => _r(const DeviceDetail(glance: DeviceGlance(cpu: 96, mem: 40, temp: 50, uptimeSec: 86400 * 9, ppp: 340))),
          2 => _r(const DeviceDetail(glance: DeviceGlance(isAp: true, cpu: 20), peers: [
              PeerLink(name: 'ali.home', signal: -61, ccq: 95, txRate: 130, rxRate: 117),
              PeerLink(name: 'omar.weak', signal: -79, ccq: 80),
              PeerLink(name: 'zaid.ccq', signal: -66, ccq: 35),
              PeerLink(name: 'sami', signal: -58, ccq: 90),
              PeerLink(name: 'huda', signal: -60, ccq: 92),
            ])),
          3 => _r(const DeviceDetail(glance: DeviceGlance(uptimeSec: 86400 * 3), ports: [
              PortTraffic(name: 'ether1', up: true, linkSpeed: '1Gbps'),
              PortTraffic(name: 'ether2', up: true, linkSpeed: '10Mbps'),
              PortTraffic(name: 'ether3', up: false),
            ])),
          6 => _r(const DeviceDetail(glance: DeviceGlance(cpu: 5, uptimeSec: 86400))),
          _ => throw StateError('no'),
        };
  });

  tearDown(() {
    DevicesCheckRunner.debugLimits = null;
    DevicesCheckRunner.debugProbe = null;
    DevicesCheckRunner.debugFetch = null;
    DevicesCheckRunner.debugSubscribers = null;
  });

  /// القائمة كسولة: يُرجَع لأعلاها ثمّ يُنزَل حتّى يظهر المطلوب.
  Future<void> see(WidgetTester t, Finder f) async {
    final list = find.byType(Scrollable).first;
    await t.scrollUntilVisible(find.byKey(const ValueKey('check-head')), -300, scrollable: list);
    await t.scrollUntilVisible(f, 300, scrollable: list);
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('ليلاً: شريحة «ملاحظات» المختارة بالأصفر الثابت تحت نصّها الأبيض — ولا أصفر باهت بالتقرير (٢٦ ديسمبر)', (t) async {
    await pumpSim(t, const SimVariant(390, dark: true), settle: false, home: (_) => DevicesCheckScreen(devices: devices, viaVpn: false));
    await settle(t);
    final chip = find.byKey(const ValueKey('check-count-warn'));
    await see(t, chip);
    await t.tap(chip);
    await settle(t);
    final box = t.widget<AnimatedContainer>(find.descendant(of: chip, matching: find.byType(AnimatedContainer))).decoration! as BoxDecoration;
    expect(box.color, AppColors.warningFill);
    expect((box.border! as Border).top.color, AppColors.warningFill);
    expect([whiteOnLightAmber(t), dimAmberInk(t)], [isEmpty, isEmpty]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('تقريرٌ لكلّ جهاز: الطافي أوّلاً، والسكتر بمشتركيه المشكلة، والسويتش بمنفذه — والأعداد تصفية', (t) async {
    await pumpSim(t, const SimVariant(390, dark: false), settle: false,
        home: (_) => DevicesCheckScreen(devices: devices, viaVpn: false));
    await settle(t);
    expect(t.takeException(), isNull);
    expect(find.text('فُحصت 6 أجهزة'), findsOneWidget);
    // الترتيب: طافي ⇒ ملاحظات ⇒ لم يُقرأ ⇒ سليم
    final ys = {for (final id in [4, 1]) id: t.getTopLeft(find.byKey(ValueKey('check-card-$id'))).dy};
    expect(ys[4]!, lessThan(ys[1]!), reason: 'الطافي فوق ذي الملاحظات (والترتيب كلّه باختبار المقيِّم)');
    expect(find.text('لا يستجيب'), findsOneWidget);
    await see(t, find.text('المعالج 96٪ — عالي'));
    await see(t, find.text('فقدان حزم 33٪ — الطريق إليه متقطّع'));
    await see(t, find.textContaining('بلا بيانات دخول'));
    // السكتر: المشكلة ظاهرة والسليم مطويّ
    await see(t, find.text('المشتركون 5 — 2 فيهم مشكلة'));
    expect(find.text('omar.weak'), findsOneWidget);
    expect(find.text('zaid.ccq'), findsOneWidget);
    expect(find.text('ali.home'), findsNothing);
    await see(t, find.text('عرض كلّ المشتركين (3)'));
    await t.tap(find.text('عرض كلّ المشتركين (3)'));
    await settle(t);
    await see(t, find.text('ali.home'));
    // السويج: المنفذ ذو الملاحظة ظاهر
    await see(t, find.text('يعمل 10Mbps — كيبل أو موصل'));
    // فلتر «طافي»
    await see(t, find.byKey(const ValueKey('check-count-down')));
    await t.tap(find.byKey(const ValueKey('check-count-down')));
    await settle(t);
    expect(find.byKey(const ValueKey('check-card-4')), findsOneWidget);
    expect(find.byKey(const ValueKey('check-card-1')), findsNothing);
    // اللقطة حُفظت للفحص التالي
    final memo = await DevicesCheckMemoStore.load();
    expect(memo[3]!.ports['ether2']!.mbps, 10);
    expect(memo[2]!.peers, 5);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('٦ نوفمبر: كلّ قسمٍ يُفتح وحده (المشتركون لا يفتحون المنافذ)، والسرعة بـMbps', (t) async {
    final mt = _d(7, 'سكتر مايكروتك', 'sector');
    DevicesCheckRunner.debugFetch = (d) async => _r(const DeviceDetail(glance: DeviceGlance(isAp: true), peers: [
          PeerLink(name: 'weak.one', signal: -80, txSignal: -79, ccq: 90, txRate: 86, rxRate: 13, mac: 'aa:bb:cc:00:00:01'),
          PeerLink(name: 'good.one', signal: -55, txSignal: -57, ccq: 99, txRate: 130, rxRate: 117),
        ], ports: [
          PortTraffic(name: 'ether1', up: true, linkSpeed: '1Gbps'),
          PortTraffic(name: 'ether2', up: true, linkSpeed: '10Mbps'),
          PortTraffic(name: 'ether3', up: true, linkSpeed: '1Gbps'),
        ]));
    await pumpSim(t, const SimVariant(390, dark: false), settle: false, home: (_) => DevicesCheckScreen(devices: [mt], viaVpn: false));
    await settle(t);
    // ماك المحطّة طابق ماك جلسة مشترك ⇒ يوزره بدل الاسم، والماك تحته (للنسخ)
    expect(find.text('weak.user@popq'), findsOneWidget);
    expect(find.text('\u2066AA:BB:CC:00:00:01\u2069'), findsOneWidget);
    expect(find.text('good.one'), findsNothing);
    expect(find.text('ether3'), findsNothing, reason: 'المنفذ السليم مطويّ');
    expect(find.text(' Mbps'), findsOneWidget, reason: 'السرعة بوحدتها');
    await see(t, find.byKey(const ValueKey('check-more-7:subs')));
    await t.tap(find.byKey(const ValueKey('check-more-7:subs')));
    await settle(t);
    await see(t, find.text('good.one'));
    expect(find.text('ether3'), findsNothing, reason: 'فتح المشتركين لا يفتح المنافذ');
    await see(t, find.byKey(const ValueKey('check-more-7:ports')));
    await t.tap(find.byKey(const ValueKey('check-more-7:ports')));
    await settle(t);
    await see(t, find.text('ether3'));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('٣٢٠ داكن وخطّ ١٫٢: بلا فيضان', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpSim(t, const SimVariant(320, dark: true), settle: false,
        home: (_) => DevicesCheckScreen(devices: devices, viaVpn: false));
    await settle(t);
    expect(t.takeException(), isNull);
    final sector = find.byKey(const ValueKey('check-card-2'));
    await t.scrollUntilVisible(sector, 300, scrollable: find.byType(Scrollable).first);
    await t.tap(sector);
    await settle(t);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('المراجعة: الفحص يمسك قسم الأجهزة ما دام **يجري** — يفلته بانتهائه والتقرير مفتوح، ويمسكه ثانيةً بالإعادة', (t) async {
    expect(DeviceSweep.suspended, isFalse);
    final slow = Completer<ProbeResult>();
    final slow2 = Completer<ProbeResult>();
    final base = DevicesCheckRunner.debugFetch!;
    var failSix = true;
    DevicesCheckRunner.debugFetch = (d) => d.id == 6 ? (failSix ? slow.future : slow2.future) : base(d);
    addTearDown(() {
      if (!slow.isCompleted) slow.complete(_r(const DeviceDetail(glance: DeviceGlance(cpu: 1))));
      if (!slow2.isCompleted) slow2.complete(_r(const DeviceDetail(glance: DeviceGlance(cpu: 1))));
    });
    await pumpSim(t, const SimVariant(390, dark: false), settle: false,
        home: (_) => DevicesCheckScreen(devices: devices, viaVpn: false));
    await settle(t);
    expect(DeviceSweep.suspended, isTrue, reason: 'الفحص جارٍ (جهازٌ بطيء) — جولة الحال والبطاقات والتسخين تقف');
    slow.completeError(const SocketException('Connection refused'));
    await settle(t);
    expect(find.text('فُحصت 6 أجهزة'), findsOneWidget);
    expect(DeviceSweep.suspended, isFalse, reason: 'انتهى والتقرير مفتوح ⇒ القسم يعود (رفع النتائج والتنبيهات)');
    failSix = false;
    await t.tap(find.byKey(const ValueKey('check-rerun-unread')));
    await t.pump();
    expect(DeviceSweep.suspended, isTrue, reason: 'الإعادة تجري ⇒ يُمسك ثانيةً');
    slow2.complete(_r(const DeviceDetail(glance: DeviceGlance(cpu: 5, uptimeSec: 86400))));
    await settle(t);
    expect(DeviceSweep.suspended, isFalse);
    await t.pumpWidget(const SizedBox());
    expect(DeviceSweep.suspended, isFalse);
  });

  testWidgets('٩ نوفمبر: الجهاز البطيء «يقرأ…» بسطره، والرأس «بانتظار 1 جهاز بطيء…»، والنسخ متاحٌ أثناءه — ثمّ تقريره', (t) async {
    DevicesCheckRunner.debugTimes = (soft: const Duration(seconds: 1), hard: const Duration(seconds: 8));
    addTearDown(() => DevicesCheckRunner.debugTimes = null);
    final base = DevicesCheckRunner.debugFetch!;
    DevicesCheckRunner.debugFetch = (d) => d.id == 6
        ? Future.delayed(const Duration(seconds: 4), () => _r(const DeviceDetail(glance: DeviceGlance(cpu: 5, uptimeSec: 86400))))
        : base(d);
    await pumpSim(t, const SimVariant(390, dark: false), settle: false,
        home: (_) => DevicesCheckScreen(devices: devices, viaVpn: false));
    // الترجمة تُحمَّل أوّلاً — ننتظر حتى يبلغ الجهاز البطيء مهلته الأولى
    const waiting = 'بانتظار 1 جهاز بطيء…';
    for (var i = 0; i < 40 && find.text(waiting).evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text(waiting), findsOneWidget);
    await see(t, find.byKey(const ValueKey('check-card-6')));
    expect(find.descendant(of: find.byKey(const ValueKey('check-card-6')), matching: find.text('يقرأ…')), findsOneWidget);
    expect(t.widget<IconButton>(find.byKey(const ValueKey('check-copy'))).onPressed, isNotNull, reason: 'يُنسخ ما اكتمل');
    await t.scrollUntilVisible(find.byKey(const ValueKey('check-head')), -300, scrollable: find.byType(Scrollable).first);
    for (var i = 0; i < 60 && find.text('فُحصت 6 أجهزة').evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('فُحصت 6 أجهزة'), findsOneWidget);
    await see(t, find.byKey(const ValueKey('check-card-6')));
    expect(find.descendant(of: find.byKey(const ValueKey('check-card-6')), matching: find.text('يقرأ…')), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('٩ نوفمبر: من آخر قراءة ⇒ الحال بعمرها «… · قبل لحظات» — لا يُقدَّم طازجاً', (t) async {
    DeviceStatsCache.instance.clear();
    addTearDown(DeviceStatsCache.instance.clear);
    DeviceStatsCache.instance.putVitals(
        6, const [], const DeviceDetail(glance: DeviceGlance(cpu: 8, uptimeSec: 86400 * 2)));
    DevicesCheckRunner.debugFetch = (d) => Future<ProbeResult>.error(const SocketException('Connection timed out'));
    await pumpSim(t, const SimVariant(390, dark: false), settle: false,
        home: (_) => DevicesCheckScreen(devices: [devices.last], viaVpn: false));
    // فقدان الحزم ٣٣٪ من بنك هذا الفحص ⇒ «ملاحظات» — والعمر بجانبها
    for (var i = 0; i < 40 && find.text('ملاحظات · قبل لحظات').evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('ملاحظات · قبل لحظات'), findsOneWidget);
    expect(find.textContaining('آخر قراءة قبل لحظات؛ الجديدة:'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('٩ نوفمبر: «الحال فقط» شريحةٌ وحدها، و«أعد قراءة غير المقروء» تعيد ما لم يُقرأ وحده', (t) async {
    final calls = <int, int>{};
    final base = DevicesCheckRunner.debugFetch!;
    var fail = true;
    DevicesCheckRunner.debugFetch = (d) {
      calls[d.id] = (calls[d.id] ?? 0) + 1;
      if (d.id == 6 && fail) return Future<ProbeResult>.error(const SocketException('Connection refused'));
      return base(d);
    };
    await pumpSim(t, const SimVariant(390, dark: false), settle: false,
        home: (_) => DevicesCheckScreen(devices: devices, viaVpn: false));
    await settle(t);
    expect(find.byKey(const ValueKey('check-count-statusOnly')), findsOneWidget, reason: 'الكاميرا بلا بيانات دخول');
    final rerun = find.byKey(const ValueKey('check-rerun-unread'));
    expect(rerun, findsOneWidget);
    expect(find.text('أعد قراءة غير المقروء (1)'), findsOneWidget);
    fail = false;
    await t.tap(rerun);
    await settle(t);
    expect(calls[6], 2);
    expect(calls[1], 1, reason: 'المقروء لا يُعاد');
    expect(rerun, findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('المراجعة: شريحتا «يقرأ» و«آخر قراءة» وحدهما، والشارة بعمرها أثناء القراءة، والنسخ أثناءه «لم يكتمل»', (t) async {
    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    DeviceStatsCache.instance.clear();
    addTearDown(DeviceStatsCache.instance.clear);
    // الراوتر (1) قرأته بطاقته قبل قليل وقراءته الآن بطيئة؛ والسويج (3) قراءته تفشل ⇒ آخر قراءة
    DeviceStatsCache.instance.putVitals(1, const [], const DeviceDetail(glance: DeviceGlance(cpu: 11, uptimeSec: 86400 * 9)));
    DeviceStatsCache.instance.putVitals(3, const [], const DeviceDetail(glance: DeviceGlance(cpu: 6, uptimeSec: 86400 * 3)));
    DevicesCheckRunner.debugTimes = (soft: const Duration(seconds: 1), hard: const Duration(seconds: 30));
    addTearDown(() => DevicesCheckRunner.debugTimes = null);
    final base = DevicesCheckRunner.debugFetch!;
    final slow = Completer<ProbeResult>();
    addTearDown(() {
      if (!slow.isCompleted) slow.complete(_r(const DeviceDetail(glance: DeviceGlance(cpu: 1))));
    });
    DevicesCheckRunner.debugFetch = (d) => switch (d.id) {
          1 => slow.future,
          3 => Future<ProbeResult>.error(const SocketException('Connection refused')),
          _ => base(d),
        };
    await pumpSim(t, const SimVariant(390, dark: false), settle: false,
        home: (_) => DevicesCheckScreen(devices: devices, viaVpn: false));
    for (var i = 0; i < 40 && find.byKey(const ValueKey('check-count-pending')).evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    Finder chip(String k, String n) =>
        find.descendant(of: find.byKey(ValueKey('check-count-$k')), matching: find.text(n));
    expect(chip('pending', '1'), findsOneWidget);
    expect(chip('stale', '1'), findsOneWidget);
    expect(chip('ok', '0'), findsOneWidget, reason: 'لا طازج سليم — المؤقّت والقديم لا يُعدّان «سليماً»');
    await see(t, find.byKey(const ValueKey('check-card-1')));
    expect(find.descendant(of: find.byKey(const ValueKey('check-card-1')), matching: find.text('يقرأ… · آخر قراءة قبل لحظات')),
        findsOneWidget);
    await t.scrollUntilVisible(find.byKey(const ValueKey('check-head')), -300, scrollable: find.byType(Scrollable).first);
    await t.tap(find.byKey(const ValueKey('check-copy')));
    await t.pump();
    expect(copied, contains('لم يكتمل: 5 من 6'));
    expect(copied, contains('يقرأ 1'));
    expect(copied, contains('آخر قراءة 1'));
    slow.complete(_r(const DeviceDetail(glance: DeviceGlance(cpu: 1))));
    await settle(t);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('المراجعة: رأس ضوء الأولت — الجزئيّ «الضوء n من N — المقروء جيّد» لا «ضوءهم كلّه جيّد»، والكامل بعدد الـONU', (t) async {
    DevicesCheckRunner.debugFetch = (d) async => switch (d.id) {
          // ١٩٥ متّصلة والمهلة انتهت: ٣ أجابت، ٢ بقيمة ⇒ «ما لحق» للباقي و«بلا قراءة ضوء: 1»
          7 => _r(const DeviceDetail(
              glance: DeviceGlance(onusOnline: 195, onusTotal: 200),
              onuLights: [OnuLight(name: 'ONU 1/1', rx: -19.5), OnuLight(name: 'ONU 1/2', rx: -21.0)],
              onuLightsWanted: 195,
              onuLightsAnswered: 3)),
          // قُرئت كلّها وواحدةٌ ضعيفة
          8 => _r(const DeviceDetail(
              glance: DeviceGlance(onusOnline: 2, onusTotal: 2),
              onuLights: [OnuLight(name: 'ONU 2/1', rx: -18.0), OnuLight(name: 'ONU 2/2', rx: -29.0)],
              onuLightsWanted: 2,
              onuLightsAnswered: 2)),
          // قُرئت كلّها وكلّها جيّدة
          9 => _r(const DeviceDetail(
              glance: DeviceGlance(onusOnline: 1, onusTotal: 1),
              onuLights: [OnuLight(name: 'ONU 3/1', rx: -17.0)],
              onuLightsWanted: 1,
              onuLightsAnswered: 1)),
          _ => throw StateError('no'),
        };
    NetworkDevice olt(int id, String name) => NetworkDevice(
        id: id, adminId: '2', name: name, type: 'olt', brand: 'vsol', ip: '10.9.0.$id', port: 161, protocol: 'snmp',
        hasCredentials: true, lastStatus: 'online', createdAt: DateTime(2026, 11, 1));
    final olts = [olt(7, 'أولت البرج'), olt(8, 'أولت الحيّ'), olt(9, 'أولت القرية')];
    await pumpSim(t, const SimVariant(390, dark: false), settle: false,
        home: (_) => DevicesCheckScreen(devices: olts, viaVpn: false));
    await settle(t);
    expect(t.takeException(), isNull);
    Finder inCard(int id, String s) => find.descendant(of: find.byKey(ValueKey('check-card-$id')), matching: find.text(s));
    await see(t, find.byKey(const ValueKey('check-card-7')));
    expect(inCard(7, 'الضوء 2 من 195 — المقروء جيّد'), findsOneWidget);
    expect(inCard(7, 'الضوء: قُرئ 2 من 195 — الباقي ما لحق'), findsOneWidget);
    expect(inCard(7, 'بلا قراءة ضوء: 1'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('check-card-7')), matching: find.textContaining('كلّه جيّد')), findsNothing);
    await see(t, find.byKey(const ValueKey('check-card-8')));
    expect(inCard(8, 'المشتركون (ONU) 2 — 1 ضوءهم ضعيف'), findsOneWidget);
    await see(t, find.byKey(const ValueKey('check-card-9')));
    expect(inCard(9, 'المشتركون (ONU) 1 — ضوءهم كلّه جيّد'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
