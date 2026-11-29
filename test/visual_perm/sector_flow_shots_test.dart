import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/device_reach.dart';
import 'package:rad_mysvcs/api/mikrotik_api.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/api/sector_flow_session.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/network_devices/network_device_details_screen.dart';
import 'package:rad_mysvcs/services/device_read_health.dart';
import 'package:rad_mysvcs/services/sector_flow.dart';
import 'package:rad_mysvcs/services/sector_flow_controller.dart';
import 'package:rad_mysvcs/screens/network_devices/sector_flow/sector_flow_view.dart';

import 'visual_perm_harness.dart';

/// لقطات «وضع التوزيع» (٢٩ نوفمبر) — صفحة السكتر الحقيقيّة بمفتاح «القراءات | التوزيع»، وورقة المتّصل، وتأكيد الفصل، والضيّق
/// 320 بخطٍّ 120٪ (قاعدة المالك: لا نصّ يُقصّ ولا يطلع برّا). البيانات بأشكال ما قرأناه من سكترات حقيقيّة، بأسماء وماكات وهميّة.
class _Sess implements SectorFlowSession {
  _Sess(this.frames, this.hint);
  final List<List<FlowRead>> frames;
  final String hint;
  int reads = 0;
  @override
  String get via => 'API';
  @override
  Duration get cadence => const Duration(seconds: 3);
  @override
  bool get canPing => false;
  @override
  String get kickReturnHint => hint;
  @override
  Future<List<FlowRead>> read() async => frames[reads < frames.length ? reads++ : frames.length - 1];
  @override
  Future<KickResult> kick(FlowRead peer) async => const KickResult.ok();
  @override
  Future<PingResult?> ping(String ip) async => null;
  @override
  Future<void> close() async {}
}

class _Api implements HttpClientAdapter {
  _Api(this.inner);
  final HttpClientAdapter inner;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (o.uri.path.endsWith('/credentials')) {
      return ResponseBody.fromString(jsonEncode({'success': true, 'credentials': {'user': 'admin', 'pass': 'x'}}), 200,
          headers: {Headers.contentTypeHeader: ['application/json']});
    }
    if (o.uri.path.contains('/admin/devices') || o.uri.path.contains('/regions')) {
      return ResponseBody.fromString(jsonEncode({'success': true, 'data': []}), 200, headers: {Headers.contentTypeHeader: ['application/json']});
    }
    return inner.fetch(o, body, cancel);
  }

  @override
  void close({bool force = false}) {}
}

const _t = '/interface/wireless/registration-table';
FlowRead _r(int n, int tx, int rx, {int sig = -55, int? txSig, int? ccq = 97, int? lat, String? name, int up = 400000}) => FlowRead(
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

List<List<FlowRead>> _frames() {
  List<FlowRead> at(int k) => [
        _r(1, k * 6750000, k * 150000, sig: -63, txSig: -49, lat: 2, up: 400000 + 3 * k),
        _r(2, k * 1500000, k * 60000, sig: -50, txSig: -37, lat: 1, name: 'cpe-kareem', up: 77000 + 3 * k),
        _r(3, k * 560000, k * 45000, sig: -71, txSig: -83, ccq: 41, lat: 140, up: 9000 + 3 * k),
        _r(4, k * 90000, k * 12000, sig: -58, txSig: -52, ccq: 92, lat: 3, name: 'cpe-zahraa', up: 120000 + 3 * k),
        _r(5, k * 3000, k * 1500, sig: -66, txSig: -61, ccq: 88, lat: 4, up: 250000 + 3 * k),
        _r(6, 0, 0, sig: -47, txSig: -40, ccq: 100, lat: 1, name: 'cpe-store', up: 1100000 + 3 * k),
      ];
  return [at(0), at(1), at(2)];
}

final _subs = [
  Subscriber(username: 'ali.hassan@net', firstname: 'علي حسن عبد الكريم', lastname: 'الموسوي', lastMac: 'AA:BB:CC:00:00:01'),
  Subscriber(username: 'm.jabbar@net', firstname: 'مقتدى جبار حمد', lastname: 'المترفي', lastMac: 'AA:BB:CC:00:00:03'),
  Subscriber(username: 'salem.a@net', firstname: 'سالم علوان', lastname: 'عطاطفه', lastMac: 'AA:BB:CC:00:00:05'),
];

Map<String, Object?> _device({String name = 'السكتر الاول'}) => {
      'id': 7,
      'admin_id': '2',
      'name': name,
      'type': 'sector',
      'brand': 'mikrotik',
      'model': 'BaseBox 5',
      'ip': '10.70.241.2',
      'port': 80,
      'api_port': 8728,
      'protocol': 'api',
      'has_credentials': 1,
      'last_status': 'online',
      'last_response_ms': 14,
      'created_at': '2026-10-01T00:00:00Z',
    };

void main() {
  setUpAll(visualSetUpAll);

  const narrow = VisualDevice('_320x120', Size(320, 1900), 2);
  const narrowSheet = VisualDevice('_320x120', Size(320, 760), 3);

  void shotCase(String name, Future<void> Function(WidgetTester t, VisualServer server, DateTime Function() clock, void Function(int) advance) body,
      {double? textScale, String hint = 'يعيد الاتّصال تلقائيّاً خلال ثوانٍ'}) {
    testWidgets(name, (t) async {
      debugDisableShadows = false;
      var now = DateTime(2026, 11, 29, 5);
      if (textScale != null) t.platformDispatcher.textScaleFactorTestValue = textScale;
      final server = await visualSetUp(s1bSasOwner);
      ApiClient.dio.httpClientAdapter = _Api(ApiClient.dio.httpClientAdapter);
      NetworkDevicesApi.invalidateCredentialsCache();
      DeviceReadHealth.instance.debugReset();
      DeviceReach.resetForTest();
      NetworkDevicesApi.debugIcmpUsable = false;
      NetworkDevicesApi.debugService = (_) async => (status: 'online', responseMs: 14, packetLoss: 0.0);
      DeviceReach.debugConnect = (host, port, timeout) async => (port: port, reply: PortReply.open, ms: 6);
      MikrotikApi.debugFetch = () async => throw MikrotikException('غير مستعمل في اللقطة');
      SectorFlowView.debugOpen = (_) async => _Sess(_frames(), hint);
      SectorFlowView.debugDirectory =
          () async => FlowDirectory(macUsers: {for (final s in _subs) s.lastMac!.replaceAll(':', '').toLowerCase(): s.username}, subs: {for (final s in _subs) s.username: s});
      SectorFlowView.debugClock = () => now;
      try {
        await body(t, server, () => now, (sec) => now = now.add(Duration(seconds: sec)));
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 30));
      } finally {
        MikrotikApi.debugFetch = null;
        SectorFlowView.debugOpen = null;
        SectorFlowView.debugDirectory = null;
        SectorFlowView.debugClock = null;
        NetworkDevicesApi.debugIcmpUsable = null;
        NetworkDevicesApi.debugService = null;
        DeviceReach.resetForTest();
        DeviceReadHealth.instance.debugReset();
        await visualTearDown();
        debugDisableShadows = true;
        t.platformDispatcher.clearTextScaleFactorTestValue();
      }
    });
  }

  Future<void> frames(WidgetTester t, [int n = 12]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> openFlow(WidgetTester t, VisualDevice d, void Function(int) advance, {String? name}) async {
    await pumpVisual(t, d,
        home: (_) => NetworkDeviceDetailsScreen(device: NetworkDevice.fromJson(name == null ? _device() : _device(name: name))));
    await frames(t, 20);
    await t.tap(find.text('التوزيع'));
    await frames(t, 5);
    // النبضة الثانية والثالثة ⇒ الترافيك محسوب
    for (var k = 0; k < 2; k++) {
      advance(3);
      await t.pump(const Duration(seconds: 3));
      await frames(t, 3);
    }
  }

  shotCase('flow_phone', (t, server, clock, advance) async {
    await openFlow(t, phoneTall, advance);
    await shoot(t, s1bSasOwner, 'sector_flow', phoneTall, server);
  });

  shotCase('flow_dark', (t, server, clock, advance) async {
    await openFlow(t, phoneDark, advance);
    await shoot(t, s1bSasOwner, 'sector_flow', phoneDark, server);
  });

  shotCase('flow_sheet', (t, server, clock, advance) async {
    await openFlow(t, phone, advance);
    await t.ensureVisible(find.byKey(const ValueKey('flow-peer-AA:BB:CC:00:00:01')));
    await frames(t, 3);
    await t.tap(find.byKey(const ValueKey('flow-peer-AA:BB:CC:00:00:01')));
    await frames(t, 8);
    await shoot(t, s1bSasOwner, 'sector_flow_peer_sheet', phone, server);
  });

  shotCase('flow_kick_confirm', hint: 'يعيد الاتّصال تلقائيّاً بعد دقيقة إلى دقيقتين', (t, server, clock, advance) async {
    await openFlow(t, phone, advance);
    await t.ensureVisible(find.byKey(const ValueKey('flow-peer-AA:BB:CC:00:00:03')));
    await frames(t, 3);
    await t.tap(find.byKey(const ValueKey('flow-peer-AA:BB:CC:00:00:03')));
    await frames(t, 8);
    await t.tap(find.byKey(const ValueKey('flow-kick')));
    await frames(t, 8);
    await shoot(t, s1bSasOwner, 'sector_flow_kick_confirm', phone, server);
  });

  shotCase('flow_narrow', textScale: 1.2, (t, server, clock, advance) async {
    await openFlow(t, narrow, advance);
    await shoot(t, s1bSasOwner, 'sector_flow', narrow, server);
  });

  // اسمٌ لا يسعه شريط العنوان على أصغر شاشة بالخطّ المكبَّر ⇒ كاملاً رأساً لبطاقة الهويّة (لا «…»)
  shotCase('flow_narrow_long_name', textScale: 1.2, (t, server, clock, advance) async {
    const longName = VisualDevice('_long_name_320x120', Size(320, 1900), 2);
    await openFlow(t, longName, advance, name: 'سكتر برج الشهداء الجنوبيّ الجديد');
    await shoot(t, s1bSasOwner, 'sector_flow', longName, server);
  });

  shotCase('flow_narrow_sheet', textScale: 1.2, (t, server, clock, advance) async {
    await openFlow(t, narrowSheet, advance);
    await t.ensureVisible(find.byKey(const ValueKey('flow-peer-AA:BB:CC:00:00:01')));
    await frames(t, 3);
    await t.tap(find.byKey(const ValueKey('flow-peer-AA:BB:CC:00:00:01')));
    await frames(t, 8);
    await shoot(t, s1bSasOwner, 'sector_flow_peer_sheet', narrowSheet, server);
  });
}
