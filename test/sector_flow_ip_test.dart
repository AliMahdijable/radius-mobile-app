// «وضع التوزيع» — «IP النانو» و«IP الجلسة» بورقة المتّصل (٢٩ نوفمبر — المالك: «بوضع الحاسبه بكارت المشترك اليينفصل بوضع التوزيع
// للسكتر نكدر نضمن ايبي النانو falback ip و ايبي الجلسه» ثمّ «تمام سويها ويا زر افتح بالمتصفح»).
//
// IP النانو كما يراه السكتر (last-ip / lastip) بنسخه وفتحه بالمتصفح (`http://IP` — الزرّ بنصّه على الحاسبة وأيقونته على الهاتف)،
// وIP الجلسة من قائمة المتّصلين **حين تُفتح الورقة** ثمّ كلّ نصف دقيقة وهي مفتوحة — لا من دليل فتح الوضع (يتغيّر بعد فصلٍ أو إعادة
// اتّصال): «يقرأ…» قبل الردّ، و«لا جلسة» لغير المطابق أو غير المتّصل، و«تعذّرت قراءة الجلسة» حين لا ردّ — لا عنوانٌ قديم.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/sector_flow_session.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/core/platform/desktop_layout.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/network_devices/sector_flow/sector_flow_view.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_ip_link.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/sector_flow.dart';
import 'package:rad_mysvcs/services/sector_flow_controller.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/theme/typography.dart';

import 'visual_perm/visual_perm_harness.dart';

class _Sess implements SectorFlowSession {
  _Sess(this.frames);
  final List<List<FlowRead>> frames;
  int reads = 0;
  @override
  bool get canPing => false;
  @override
  String get via => 'API';
  @override
  Duration get cadence => const Duration(seconds: 3);
  @override
  String get kickReturnHint => 'يعيد الاتّصال تلقائيّاً خلال ثوانٍ';
  @override
  Future<List<FlowRead>> read() async => frames[reads < frames.length ? reads++ : frames.length - 1];
  @override
  Future<KickResult> kick(FlowRead peer) async => const KickResult.ok();
  @override
  Future<PingResult?> ping(String ip) async => null;
  @override
  Future<void> close() async {}
}

FlowRead _r(int n, {required int tx, String? ip, int up = 5000}) => FlowRead(
      mac: 'AA:BB:CC:00:00:${n.toString().padLeft(2, '0')}',
      signal: -60,
      txSignal: -52,
      ccq: 95,
      uptimeSec: up,
      txBytes: tx,
      rxBytes: tx ~/ 20,
      ip: ip,
      kickRef: '*$n',
      table: '/interface/wireless/registration-table',
    );

/// ١: مطابقٌ بالاسم وIP نانو · ٢: مطابقٌ ولا يعرف السكتر عنوانه · ٣: غير مطابق.
List<List<FlowRead>> _frames(String nanoIp) => [
      [_r(1, tx: 0, ip: nanoIp), _r(2, tx: 0), _r(3, tx: 0, ip: '192.168.1.20')],
      [_r(1, tx: 900000, ip: nanoIp, up: 5003), _r(2, tx: 30000, up: 5003), _r(3, tx: 1000, ip: '192.168.1.20', up: 5003)],
    ];

final _ali = Subscriber(username: 'ali.hassan@net', firstname: 'علي حسن', lastname: 'الموسوي', lastMac: 'AA:BB:CC:00:00:01');
final _sara = Subscriber(username: 'sara.k', firstname: 'سارة', lastname: 'كاظم', lastMac: 'AA:BB:CC:00:00:02');
FlowDirectory _dir() => FlowDirectory(
      macUsers: const {'aabbcc000001': 'ali.hassan@net', 'aabbcc000002': 'sara.k'},
      // ⚠️ الدليل يحمل عنوان جلسةٍ قديماً (من لحظة فتح الوضع) — لا يُعرض أبداً
      subs: {'ali.hassan@net': _ali.copyWithOnline(online: true, ip: '10.99.99.99'), 'sara.k': _sara},
    );

Map<String, Object?> _device() => {
      'id': 7,
      'admin_id': '2',
      'name': 'السكتر الاول',
      'type': 'sector',
      'brand': 'mikrotik',
      'model': 'BaseBox 5',
      'ip': '10.70.241.2',
      'port': 80,
      'api_port': 8728,
      'protocol': 'api',
      'has_credentials': 1,
      'last_status': 'online',
      'created_at': '2026-10-01T00:00:00Z',
    };

void main() {
  setUpAll(visualSetUpAll);

  late DateTime now;
  late int onlineCalls;
  late Future<Map<String, OnlineSessionInfo>?> Function() online;
  final launched = <Uri>[];
  String? clip;

  setUp(() {
    now = DateTime(2026, 11, 29, 22);
    onlineCalls = 0;
    online = () async => {'ali.hassan@net': const OnlineSessionInfo(ip: '100.64.12.7')};
    launched.clear();
    clip = null;
    SectorFlowView.debugOpen = (_) async => _Sess(_frames('10.20.30.41'));
    SectorFlowView.debugDirectory = () async => _dir();
    SectorFlowView.debugClock = () => now;
    SectorFlowView.debugLoadOnline = () {
      onlineCalls++;
      return online();
    };
    DeviceIpLink.launcher = (u) async {
      launched.add(u);
      return true;
    };
    Perms.debugReset();
  });
  tearDown(() {
    SectorFlowView.debugOpen = null;
    SectorFlowView.debugDirectory = null;
    SectorFlowView.debugClock = null;
    SectorFlowView.debugLoadOnline = null;
    Perms.debugReset();
  });

  final dev = NetworkDevice.fromJson(_device());

  Future<void> pumpView(WidgetTester t, {Size size = const Size(390, 1800), double scale = 1.0, bool dark = false, bool desk = false}) async {
    t.view.physicalSize = size * 2;
    t.view.devicePixelRatio = 2;
    t.platformDispatcher.textScaleFactorTestValue = scale;
    AppColors.setDarkMode(dark);
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(() => AppColors.setDarkMode(false));
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clip = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final view = Scaffold(body: ListView(padding: const EdgeInsets.all(12), children: [SectorFlowView(device: dev)]));
    await t.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: AppType.family, brightness: dark ? Brightness.dark : Brightness.light),
      home: Directionality(textDirection: TextDirection.rtl, child: desk ? DesktopScope(child: view) : view),
    ));
    await t.pump();
    await t.pump();
  }

  Future<void> beat(WidgetTester t, [int seconds = 3]) async {
    now = now.add(Duration(seconds: seconds));
    await t.pump(Duration(seconds: seconds));
    await t.pump();
    await t.pump();
  }

  Future<void> openPeer(WidgetTester t, int n) async {
    await t.tap(find.byKey(ValueKey('flow-peer-AA:BB:CC:00:00:${n.toString().padLeft(2, '0')}')));
    await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
  }

  Future<void> finish(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  String textOf(WidgetTester t, String key) => t.widget<Text>(find.byKey(ValueKey(key))).data!;

  testWidgets('المطابق: IP النانو من السكتر وIP الجلسة من المتّصلين الآن (لا من الدليل)، بنسخهما، والنانو يُفتح بالمتصفح', (t) async {
    await pumpView(t);
    await beat(t);
    expect(onlineCalls, 0, reason: 'لا قراءة متّصلين قبل فتح ورقة');
    await openPeer(t, 1);
    expect(onlineCalls, 1);
    expect(find.text('IP النانو'), findsOneWidget);
    expect(find.text('IP الجلسة'), findsOneWidget);
    expect(find.text('عنوان IP'), findsNothing, reason: 'التسمية القديمة صارت «IP النانو»');
    expect(textOf(t, 'flow-nano-ip'), '10.20.30.41');
    expect(textOf(t, 'flow-session-ip'), '100.64.12.7', reason: 'من قائمة المتّصلين الآن — لا 10.99.99.99 القديم من الدليل');
    expect(find.text('10.99.99.99'), findsNothing);

    await t.tap(find.byKey(const ValueKey('flow-copy-nano-ip')));
    await t.pump();
    expect(clip, '10.20.30.41');
    expect(find.text('نُسخ IP النانو'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    await t.tap(find.byKey(const ValueKey('flow-copy-session-ip')));
    await t.pump();
    expect(clip, '100.64.12.7');
    await t.pump(const Duration(seconds: 3));

    // الهاتف: الفتح أيقونةٌ بتلميح «افتح بالمتصفح» (لا نصٌّ يضيّق السطر)، وللنانو وحده
    expect(find.byKey(const ValueKey('flow-open-nano-ip')), findsOneWidget);
    expect(find.byKey(const ValueKey('flow-open-session-ip')), findsNothing);
    expect(find.byTooltip('افتح بالمتصفح'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('flow-open-nano-ip')));
    await t.pump();
    expect(launched, [Uri.parse('http://10.20.30.41')]);
    expect(t.takeException(), isNull);
    await finish(t);
  });

  testWidgets('الحاسبة: زرّ «افتح بالمتصفح» بنصّه جنب IP النانو', (t) async {
    await pumpView(t, size: const Size(1280, 1400), desk: true);
    await beat(t);
    await openPeer(t, 1);
    final btn = find.byKey(const ValueKey('flow-open-nano-ip'));
    expect(btn, findsOneWidget);
    expect(find.descendant(of: btn, matching: find.text('افتح بالمتصفح')), findsOneWidget);
    await t.tap(btn);
    await t.pump();
    expect(launched, [Uri.parse('http://10.20.30.41')]);
    expect(t.takeException(), isNull);
    await finish(t);
  });

  testWidgets('«يقرأ…» حتى يردّ الخادم ثمّ العنوان؛ وغير المطابق «لا جلسة»، والسكتر بلا عنوان «لا يعرفه السكتر» بلا نسخٍ ولا فتح', (t) async {
    final gate = Completer<Map<String, OnlineSessionInfo>?>();
    online = () => gate.future;
    await pumpView(t);
    await beat(t);
    await openPeer(t, 1);
    expect(textOf(t, 'flow-session-ip'), 'يقرأ…', reason: 'لا عنوانٌ قديم ولو لحظة');
    expect(find.byKey(const ValueKey('flow-copy-session-ip')), findsNothing);
    gate.complete({'ali.hassan@net': const OnlineSessionInfo(ip: '100.64.12.7')});
    await t.pump();
    await t.pump();
    expect(textOf(t, 'flow-session-ip'), '100.64.12.7');
    Navigator.of(t.element(find.byKey(const ValueKey('flow-session-ip')))).pop();
    await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));

    // ٣: غير مطابق — عنوان نانو (الفولباك) ولا جلسة
    await openPeer(t, 3);
    expect(textOf(t, 'flow-nano-ip'), '192.168.1.20');
    expect(textOf(t, 'flow-session-ip'), 'لا جلسة');
    Navigator.of(t.element(find.byKey(const ValueKey('flow-session-ip')))).pop();
    await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));

    // ٢: مطابقٌ لكنّه ليس بالمتّصلين، والسكتر لا يعرف عنوان نانوه
    await openPeer(t, 2);
    expect(textOf(t, 'flow-session-ip'), 'لا جلسة');
    expect(textOf(t, 'flow-nano-ip'), 'لا يعرفه السكتر');
    expect(find.byKey(const ValueKey('flow-copy-nano-ip')), findsNothing);
    expect(find.byKey(const ValueKey('flow-open-nano-ip')), findsNothing);
    expect(t.takeException(), isNull);
    await finish(t);
  });

  testWidgets('تعذّرت قراءة المتّصلين ⇒ «تعذّرت قراءة الجلسة» (لا عنوان الدليل القديم)', (t) async {
    online = () async => null;
    await pumpView(t);
    await beat(t);
    await openPeer(t, 1);
    expect(textOf(t, 'flow-session-ip'), 'تعذّرت قراءة الجلسة');
    expect(find.text('10.99.99.99'), findsNothing);
    await finish(t);
  });

  testWidgets('والورقة مفتوحة: تُقرأ الجلسة كلّ نصف دقيقة لا كلّ نبضة — إعادة اتّصالٍ بعنوانٍ جديد تظهر، وبعد الإغلاق لا قراءة', (t) async {
    await pumpView(t);
    await beat(t);
    await openPeer(t, 1);
    expect(onlineCalls, 1);
    for (var i = 0; i < 8; i++) {
      await beat(t); // ٢٤ ث من النبض
    }
    expect(onlineCalls, 1, reason: 'النبض كلّ ٣ ث لا يقرأ المتّصلين كلّ مرّة');
    online = () async => {'ali.hassan@net': const OnlineSessionInfo(ip: '100.64.40.2')};
    for (var i = 0; i < 3; i++) {
      await beat(t);
    }
    expect(onlineCalls, 2);
    expect(textOf(t, 'flow-session-ip'), '100.64.40.2', reason: 'العنوان الجديد بعد إعادة الاتّصال');
    Navigator.of(t.element(find.byKey(const ValueKey('flow-session-ip')))).pop();
    await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
    for (var i = 0; i < 20; i++) {
      await beat(t);
    }
    expect(onlineCalls, 2, reason: 'الورقة مغلقة ⇒ لا قراءة');
    await finish(t);
  });

  testWidgets('لا نصّ يفيض: 320–430 × 1.0/1.2، فاتح وداكن، بعنوانين طويلين', (t) async {
    SectorFlowView.debugOpen = (_) async => _Sess(_frames('192.168.100.200'));
    online = () async => {'ali.hassan@net': const OnlineSessionInfo(ip: '100.100.100.100')};
    for (final w in [320.0, 360.0, 430.0]) {
      for (final s in [1.0, 1.2]) {
        for (final dark in [false, true]) {
          await pumpView(t, size: Size(w, 1800), scale: s, dark: dark);
          await beat(t);
          await openPeer(t, 1);
          expect(t.takeException(), isNull, reason: '@$w × $s ${dark ? 'داكن' : 'فاتح'}');
          for (final k in ['flow-nano-ip', 'flow-session-ip', 'flow-copy-nano-ip', 'flow-copy-session-ip', 'flow-open-nano-ip']) {
            final r = t.getRect(find.byKey(ValueKey(k)));
            expect(r.left >= -0.5 && r.right <= w + 0.5, isTrue, reason: '$k داخل الشاشة @$w × $s: $r');
          }
          await finish(t);
        }
      }
    }
  });

  group('المتحكّم', () {
    test('حالات IP الجلسة، والقراءة بعمرٍ أدنى، وقراءةٌ قديمة لا تبقى بعد ٩٠ ث من التعثّر', () async {
      var clock = DateTime(2026, 11, 29, 22);
      var calls = 0;
      Map<String, OnlineSessionInfo>? next = {'Ali.Hassan@net': const OnlineSessionInfo(ip: '100.64.12.7')};
      final c = SectorFlowController(
        open: () async => _Sess(_frames('10.0.0.1')),
        loadDirectory: () async => _dir(),
        loadOnline: () async {
          calls++;
          return next;
        },
        clock: () => clock,
      );
      const matched = FlowPeer(read: FlowRead(mac: 'AA:BB:CC:00:00:01'), user: 'ali.hassan@net');
      const unmatched = FlowPeer(read: FlowRead(mac: 'AA:BB:CC:00:00:03'));
      // الدليل لم يُحمَّل بعد ⇒ لا مشترك مطابق ⇒ «لا جلسة»
      expect(c.sessionIpOf(matched), (ip: null, pending: false, failed: false));
      c.start();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(c.sessionIpOf(matched), (ip: null, pending: true, failed: false), reason: 'مطابقٌ لم تُقرأ جلسته بعد');
      await c.refreshSessions();
      expect(c.sessionIpOf(matched), (ip: '100.64.12.7', pending: false, failed: false), reason: 'اليوزر بلا حساسيّة أحرف');
      expect(c.sessionIpOf(unmatched), (ip: null, pending: false, failed: false));
      await c.refreshSessions();
      expect(calls, 1, reason: 'أحدث من ٢٠ ث ⇒ لا طلب');
      clock = clock.add(const Duration(seconds: 21));
      next = {'ali.hassan@net': const OnlineSessionInfo(ip: '0.0.0.0')};
      await c.refreshSessions();
      expect(calls, 2);
      expect(c.sessionIpOf(matched).ip, isNull, reason: '0.0.0.0 ليس عنواناً');
      // تعثّرٌ بعد قراءةٍ حديثة ⇒ تبقى؛ وبعد ٩٠ ث ⇒ «تعذّرت»
      next = null;
      clock = clock.add(const Duration(seconds: 30));
      await c.refreshSessions();
      expect(c.sessionIpOf(matched).failed, isFalse);
      clock = clock.add(const Duration(seconds: 70));
      await c.refreshSessions();
      expect(c.sessionIpOf(matched), (ip: null, pending: false, failed: true));
      c.dispose();
    });
  });
}
