// «وضع التوزيع» — الواجهة (٢٩ نوفمبر): الملخّص وأسطر المتّصلين، الترتيب، ورقة المتّصل وفتح المشترك، الفصل (تأكيدٌ ثمّ أمرٌ ثمّ شارة
// رجوعه)، قفل الفصل لموظّفٍ بلا صلاحيّة، الفشل وإعادة المحاولة، ولا نصّ يفيض (320–430 × 1.0/1.2، فاتح وداكن). ومعها صفحة الجهاز:
// مفتاح «القراءات | التوزيع» للسكتر لا للّنك، وإقلاع EdgeSwitch بأمر السويتش لا أمر الراديو.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/device_reach.dart';
import 'package:rad_mysvcs/api/edgeswitch_api.dart';
import 'package:rad_mysvcs/api/mikrotik_api.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/api/sector_flow_session.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/network_devices/network_device_details_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/sector_flow/sector_flow_view.dart';
import 'package:rad_mysvcs/services/device_read_health.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/sector_flow.dart';
import 'package:rad_mysvcs/services/sector_flow_controller.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/theme/typography.dart';

import 'visual_perm/visual_perm_harness.dart';

class _Sess implements SectorFlowSession {
  _Sess(this.frames, {this.hint = 'يعيد الاتّصال تلقائيّاً خلال ثوانٍ'});
  final List<List<FlowRead>> frames;
  int reads = 0;
  final kicked = <String>[];
  KickResult kickResult = const KickResult.ok();
  bool closed = false;
  final String hint;
  @override
  bool get canPing => false;
  @override
  String get via => 'API';
  @override
  Duration get cadence => const Duration(seconds: 3);
  @override
  String get kickReturnHint => hint;
  @override
  Future<List<FlowRead>> read() async => frames[reads < frames.length ? reads++ : frames.length - 1];
  @override
  Future<KickResult> kick(FlowRead peer) async {
    kicked.add(peer.mac);
    return kickResult;
  }

  @override
  Future<PingResult?> ping(String ip) async => null;
  @override
  Future<void> close() async => closed = true;
}

const _t = '/interface/wireless/registration-table';
FlowRead _r(int n, {required int tx, required int rx, int up = 5000, int sig = -55, int? txSig, int? ccq = 97, int? lat, String? name}) => FlowRead(
      mac: 'AA:BB:CC:00:00:${n.toString().padLeft(2, '0')}',
      name: name,
      signal: sig,
      txSignal: txSig,
      ccq: ccq,
      txRateMbps: 86,
      rxRateMbps: 78,
      uptimeSec: up,
      txBytes: tx,
      rxBytes: rx,
      latencyMs: lat,
      kickRef: '*$n',
      table: _t,
    );

/// عيّنتان بينهما ٣ ث: الأوّل يسحب 18 Mbps، الثاني 2 Mbps، والبقيّة ساكنون.
List<List<FlowRead>> _frames() => [
      [
        _r(1, tx: 0, rx: 0, sig: -63, txSig: -49, lat: 2),
        _r(2, tx: 0, rx: 0, sig: -50, txSig: -37, lat: 1, name: 'cpe-kareem'),
        _r(3, tx: 0, rx: 0, sig: -71, txSig: -83, ccq: 41, lat: 140),
        _r(4, tx: 0, rx: 0, sig: -62, ccq: null),
      ],
      [
        _r(1, tx: 6750000, rx: 150000, up: 5003, sig: -63, txSig: -49, lat: 2),
        _r(2, tx: 750000, rx: 37500, up: 5003, sig: -50, txSig: -37, lat: 1, name: 'cpe-kareem'),
        _r(3, tx: 3000, rx: 1500, up: 5003, sig: -71, txSig: -83, ccq: 41, lat: 140),
        _r(4, tx: 0, rx: 0, up: 5003, sig: -62, ccq: null),
      ],
    ];

final _sub = Subscriber(username: 'ali.hassan@net', firstname: 'علي حسن عبد الكريم', lastname: 'الموسوي', lastMac: 'AA:BB:CC:00:00:01');
FlowDirectory _dir() => FlowDirectory(macUsers: const {'aabbcc000001': 'ali.hassan@net'}, subs: {'ali.hassan@net': _sub});

class _Api implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    Object data = {'success': true, 'data': []};
    if (o.uri.path.endsWith('/credentials')) {
      data = {'success': true, 'credentials': {'user': 'admin', 'pass': 'x'}};
    }
    return ResponseBody.fromString(jsonEncode(data), 200, headers: {Headers.contentTypeHeader: ['application/json']});
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _device({String type = 'sector', String brand = 'mikrotik', String? model = 'BaseBox 5', String? protocol = 'api', int? apiPort = 8728}) => {
      'id': 7,
      'admin_id': '2',
      'name': 'السكتر الاول',
      'type': type,
      'brand': brand,
      'model': model,
      'ip': '10.70.241.2',
      'port': 80,
      'api_port': apiPort,
      'protocol': protocol,
      'has_credentials': 1,
      'last_status': 'online',
      'created_at': '2026-10-01T00:00:00Z',
    };

void main() {
  setUpAll(visualSetUpAll);

  late DateTime now;
  late _Sess sess;

  setUp(() {
    now = DateTime(2026, 11, 29, 5);
    sess = _Sess(_frames());
    SectorFlowView.debugOpen = (_) async => sess;
    SectorFlowView.debugDirectory = () async => _dir();
    SectorFlowView.debugClock = () => now;
    Perms.debugReset();
  });
  tearDown(() {
    SectorFlowView.debugOpen = null;
    SectorFlowView.debugDirectory = null;
    SectorFlowView.debugClock = null;
    Perms.debugReset();
  });

  final dev = NetworkDevice.fromJson(_device());

  Future<void> pumpView(WidgetTester t, {Size size = const Size(390, 1800), double scale = 1.0, bool dark = false}) async {
    t.view.physicalSize = size * 2;
    t.view.devicePixelRatio = 2;
    t.platformDispatcher.textScaleFactorTestValue = scale;
    AppColors.setDarkMode(dark);
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(() => AppColors.setDarkMode(false));
    await t.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: AppType.family, brightness: dark ? Brightness.dark : Brightness.light),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(body: ListView(padding: const EdgeInsets.all(12), children: [SectorFlowView(device: dev)])),
      ),
    ));
    await t.pump();
    await t.pump();
  }

  /// نبضةٌ تالية: الساعة والمؤقّت معاً.
  Future<void> beat(WidgetTester t, [int seconds = 3]) async {
    now = now.add(Duration(seconds: seconds));
    await t.pump(Duration(seconds: seconds));
    await t.pump();
    await t.pump();
  }

  Future<void> finish(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  String textOf(WidgetTester t, Key k) => t.widget<Text>(find.byKey(k)).data!;
  List<String> rowOrder(WidgetTester t) => [
        for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('flow-peer-')).evaluate())
          ((e.widget.key as ValueKey<String>).value).substring('flow-peer-AA:BB:CC:00:00:'.length),
      ];

  testWidgets('الملخّص والأسطر: الترافيك «…» قبل العيّنة الثانية ثمّ أرقامه وحصصه، والاسم العربيّ للمشترك', (t) async {
    await pumpView(t);
    expect(textOf(t, const ValueKey('flow-count')), 'المتّصلون: 4 · عبر API');
    expect(textOf(t, const ValueKey('flow-total-down')), '…', reason: 'لا صفر كاذب قبل أوّل معدّل');
    expect(find.text('علي حسن عبد الكريم الموسوي'), findsOneWidget);
    expect(find.text('cpe-kareem'), findsOneWidget);
    expect(find.text('AA:BB:CC:00:00:03'), findsOneWidget, reason: 'بلا اسمٍ ولا مطابقة ⇒ الماك');
    await beat(t);
    expect(textOf(t, const ValueKey('flow-total-down')), '20.0 Mbps');
    expect(textOf(t, const ValueKey('flow-total-up')), '504 kbps');
    expect(find.text('18.0 Mbps'), findsOneWidget);
    expect(find.text('2.00 Mbps'), findsOneWidget);
    expect(find.text('90%'), findsOneWidget);
    expect(find.text('10%'), findsOneWidget);
    // الإشارة كما يستقبلنا أوّلاً، وما نستقبله بعدها
    expect(find.text('-49 dBm · RX -63'), findsOneWidget);
    expect(find.text('-62 dBm'), findsOneWidget, reason: 'بلا tx ⇒ rx وحده');
    expect(find.text('140 ms'), findsWidgets);
    expect(find.text('41%'), findsOneWidget);
    await finish(t);
    expect(sess.closed, isTrue, reason: 'الجلسة تُغلق عند الخروج');
  });

  testWidgets('الترتيب: الأعلى استخداماً افتراضاً، ثمّ الأضعف إشارة والأقل CCQ والأبطأ استجابة', (t) async {
    await pumpView(t);
    await beat(t);
    expect(rowOrder(t), ['01', '02', '03', '04']);
    await t.tap(find.byKey(const ValueKey('flow-sort-signal')));
    await t.pump();
    expect(rowOrder(t), ['03', '04', '01', '02'], reason: '-83 ثمّ -62 (rx وحده) ثمّ -49 ثمّ -37');
    await t.tap(find.byKey(const ValueKey('flow-sort-ccq')));
    await t.pump();
    expect(rowOrder(t).first, '03');
    expect(rowOrder(t).last, '04', reason: 'بلا CCQ آخراً');
    await t.tap(find.byKey(const ValueKey('flow-sort-latency')));
    await t.pump();
    expect(rowOrder(t), ['03', '01', '02', '04']);
    await finish(t);
  });

  testWidgets('ورقة المتّصل: أرقامه، «افتح المشترك» للمطابق، والفصل بتأكيدٍ ثمّ شارة «بانتظار إعادة الاتّصال» ثمّ «أعاد الاتّصال بعد…»', (t) async {
    sess = _Sess([
      ..._frames(),
      // بعد الفصل: يغيب، ثمّ يرجع بمدّة اتّصالٍ جديدة
      [_frames()[1][1], _frames()[1][2], _frames()[1][3]],
      [_r(1, tx: 10, rx: 10, up: 2, sig: -63, txSig: -49), _frames()[1][1], _frames()[1][2], _frames()[1][3]],
    ], hint: 'يعيد الاتّصال تلقائيّاً بعد دقيقة إلى دقيقتين');
    await pumpView(t);
    await beat(t);
    await t.tap(find.byKey(const ValueKey('flow-peer-AA:BB:CC:00:00:01')));
    await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
    expect(find.text('ali.hassan@net'), findsOneWidget);
    expect(find.text('نسبة الاستخدام'), findsOneWidget);
    expect(find.text('إشارة الإرسال (TX)'), findsOneWidget);
    expect(find.byKey(const ValueKey('flow-open-subscriber')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('flow-kick')));
    await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
    expect(find.textContaining('يعيد الاتّصال تلقائيّاً بعد دقيقة إلى دقيقتين'), findsOneWidget);
    expect(find.text('الفصل لا يمنع المشترك من إعادة الاتّصال.'), findsOneWidget);
    expect(sess.kicked, isEmpty, reason: 'لا أمر قبل التأكيد');
    await t.tap(find.byKey(const ValueKey('flow-kick-confirm')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(sess.kicked, ['AA:BB:CC:00:00:01']);
    expect(find.textContaining('أُرسل أمر الفصل'), findsOneWidget);
    expect(find.text('فُصل — بانتظار إعادة الاتّصال'), findsWidgets);
    // النبضة التالية: غاب عن السكتر — الورقة تقولها والزرّ يتعطّل
    await beat(t);
    expect(find.byKey(const ValueKey('flow-sheet-gone')), findsOneWidget);
    expect(t.widget<OutlinedButton>(find.byKey(const ValueKey('flow-kick'))).onPressed, isNull);
    await beat(t, 97);
    expect(find.text('أعاد الاتّصال بعد 98 ث'), findsWidgets);
    await finish(t);
  });

  testWidgets('غير المطابق بلا «افتح المشترك»؛ وفشل الفصل يُقال بسببه ولا شارة', (t) async {
    sess.kickResult = const KickResult.fail('حساب الدخول للسكتر لا يملك صلاحيّة الفصل');
    await pumpView(t);
    await beat(t);
    await t.tap(find.byKey(const ValueKey('flow-peer-AA:BB:CC:00:00:03')));
    await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
    expect(find.byKey(const ValueKey('flow-open-subscriber')), findsNothing);
    await t.tap(find.byKey(const ValueKey('flow-kick')));
    await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
    await t.tap(find.byKey(const ValueKey('flow-kick-confirm')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('لم يُفصل: حساب الدخول للسكتر لا يملك صلاحيّة الفصل'), findsOneWidget);
    expect(find.byKey(const ValueKey('flow-kick-badge')), findsNothing);
    await finish(t);
  });

  testWidgets('موظّف بلا «تعديل الأجهزة»: زرّ الفصل بمكانه مقفلاً، والنقر لا يرسل أمراً', (t) async {
    Perms.debugSet(isEmployee: true, permissions: {'devices.monitor': true});
    await pumpView(t);
    await beat(t);
    await t.tap(find.byKey(const ValueKey('flow-peer-AA:BB:CC:00:00:02')));
    await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
    expect(find.byKey(const ValueKey('flow-kick')), findsOneWidget, reason: 'مقفلٌ لا مخفيّ');
    await t.tap(find.byKey(const ValueKey('flow-kick')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('flow-kick-confirm')), findsNothing);
    expect(sess.kicked, isEmpty);
    await t.pump(const Duration(seconds: 4));
    await finish(t);
  });

  testWidgets('تعذّر الاتّصال بالسكتر ⇒ رسالته وزرّ إعادة المحاولة؛ وسكترٌ بلا متّصلين يقولها', (t) async {
    var fail = true;
    SectorFlowView.debugOpen = (_) async {
      if (fail) throw FlowException('تعذّر الدخول إلى السكتر عبر SSH — تأكّد من بيانات الدخول وأنّ SSH مفعّل');
      return _Sess([[]]);
    };
    await pumpView(t);
    expect(textOf(t, const ValueKey('flow-error')), contains('SSH'));
    fail = false;
    await t.tap(find.byKey(const ValueKey('flow-retry')));
    await t.pump();
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey('flow-empty')), findsOneWidget);
    expect(textOf(t, const ValueKey('flow-count')), 'المتّصلون: 0 · عبر API');
    await finish(t);
  });

  testWidgets('لا نصّ يفيض: 320/360/390/430 × خطّ 1.0 و1.2 × فاتح وداكن — بأسماء طويلة وأرقام كبيرة وشارة فصل', (t) async {
    for (final w in [320.0, 360.0, 390.0, 430.0]) {
      for (final scale in [1.0, 1.2]) {
        for (final dark in [false, true]) {
          now = DateTime(2026, 11, 29, 5);
          sess = _Sess([
            [
              _r(1, tx: 0, rx: 0, sig: -63, txSig: -49, lat: 2),
              _r(2, tx: 0, rx: 0, sig: -88, txSig: -91, ccq: 12, lat: 1840, name: 'very-long-radio-name-of-a-subscriber-cpe-device-0123456789'),
            ],
            [
              _r(1, tx: 468750000, rx: 46875000, up: 5003, sig: -63, txSig: -49, lat: 2),
              _r(2, tx: 46875000, rx: 4687500, up: 5003, sig: -88, txSig: -91, ccq: 12, lat: 1840, name: 'very-long-radio-name-of-a-subscriber-cpe-device-0123456789'),
            ],
          ]);
          await pumpView(t, size: Size(w, 1400), scale: scale, dark: dark);
          await beat(t);
          expect(t.takeException(), isNull, reason: 'العرض $w × $scale ${dark ? 'داكن' : 'فاتح'}');
          expect(find.text('1.25 Gbps'), findsOneWidget);
          // الورقة أيضاً
          await t.tap(find.byKey(const ValueKey('flow-peer-AA:BB:CC:00:00:02')));
          await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
          expect(t.takeException(), isNull, reason: 'ورقة المتّصل عند $w × $scale');
          await finish(t);
        }
      }
    }
  });

  group('صفحة الجهاز', () {
    Future<void> setUpNet(WidgetTester t) async {
      await visualSetUp(s1bSasOwner);
      ApiClient.dio.httpClientAdapter = _Api();
      NetworkDevicesApi.invalidateCredentialsCache();
      DeviceReadHealth.instance.debugReset();
      DeviceReach.resetForTest();
      NetworkDevicesApi.debugIcmpUsable = false;
      NetworkDevicesApi.debugService = (_) async => (status: 'online', responseMs: 14, packetLoss: 0.0);
      DeviceReach.debugConnect = (host, port, timeout) async => (port: port, reply: PortReply.open, ms: 6);
      MikrotikApi.debugFetch = () async => throw MikrotikException('اسم المستخدم أو كلمة المرور خاطئة', code: 'auth');
      addTearDown(() async {
        MikrotikApi.debugFetch = null;
        EdgeSwitchApi.debugFetch = null;
        EdgeSwitchApi.debugReboot = null;
        NetworkDevicesApi.debugIcmpUsable = null;
        NetworkDevicesApi.debugService = null;
        DeviceReach.resetForTest();
        DeviceReadHealth.instance.debugReset();
        await visualTearDown();
      });
    }

    Future<void> pumpScreen(WidgetTester t, Map<String, Object?> json) async {
      t.view.physicalSize = const Size(390, 1600) * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: AppType.family),
        home: Directionality(textDirection: TextDirection.rtl, child: NetworkDeviceDetailsScreen(device: NetworkDevice.fromJson(json))),
      ));
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> finishScreen(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 30));
    }

    testWidgets('السكتر: مفتاح «القراءات | التوزيع» — و«التوزيع» يعرض نقطة التوزيع مكان اللوحة', (t) async {
      await setUpNet(t);
      await pumpScreen(t, _device());
      expect(find.byKey(const ValueKey('flow-mode-switch')), findsOneWidget);
      expect(find.byKey(const ValueKey('flow-summary')), findsNothing, reason: 'الافتراضيّ «القراءات»');
      expect(sess.reads, 0, reason: 'لا جلسة توزيع قبل اختياره');
      await t.tap(find.text('التوزيع'));
      await t.pump();
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('flow-summary')), findsOneWidget);
      expect(find.text('نقطة التوزيع'), findsOneWidget);
      await t.tap(find.text('القراءات'));
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('flow-summary')), findsNothing);
      expect(sess.closed, isTrue, reason: 'الرجوع للقراءات يغلق جلسة التوزيع');
      await finishScreen(t);
    });

    testWidgets('اللنك والراوتر بلا المفتاح (فصل طرف اللنك يقطع الوصلة)؛ وجهاز SNMP كذلك', (t) async {
      await setUpNet(t);
      await pumpScreen(t, _device(type: 'link'));
      expect(find.byKey(const ValueKey('flow-mode-switch')), findsNothing);
      await finishScreen(t);
      await pumpScreen(t, _device(type: 'router'));
      expect(find.byKey(const ValueKey('flow-mode-switch')), findsNothing, reason: 'راوتر بلا متّصلين معروفين');
      await finishScreen(t);
      await pumpScreen(t, _device(protocol: 'snmp', apiPort: 161));
      expect(find.byKey(const ValueKey('flow-mode-switch')), findsNothing);
      await finishScreen(t);
    });

    testWidgets('🚨 إقلاع EdgeSwitch بأمر السويتش (واجهته، المنفذ 443) لا أمر الراديو عبر SSH', (t) async {
      await setUpNet(t);
      EdgeSwitchApi.debugFetch = () async => null;
      final calls = <String>[];
      EdgeSwitchApi.debugReboot = ({required host, required user, required pass, required port}) async {
        calls.add('$host:$port:$user');
        return true;
      };
      await pumpScreen(t, _device(type: 'switch', brand: 'ubnt', model: 'EdgeSwitch 24 Lite', protocol: 'api', apiPort: 22));
      expect(find.byKey(const ValueKey('flow-mode-switch')), findsNothing);
      await t.tap(find.byTooltip('إعادة تشغيل الجهاز'));
      // نبضة «متّصل» في رأس الصفحة حركةٌ دائمة — لا pumpAndSettle هنا
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.tap(find.text('إعادة تشغيل'));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(calls, ['10.70.241.2:443:admin']);
      expect(find.textContaining('تمّ إرسال reboot'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      await finishScreen(t);
    });
  });
}
