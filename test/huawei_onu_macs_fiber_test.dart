import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/huawei_cli.dart';
import 'package:rad_mysvcs/api/huawei_cli_reads.dart';
import 'package:rad_mysvcs/api/huawei_olt.dart';
import 'package:rad_mysvcs/api/olt_fiber_reads.dart';
import 'package:rad_mysvcs/api/olt_profile.dart';
import 'package:rad_mysvcs/api/snmp_client.dart';
import 'package:rad_mysvcs/api/vsol_olt_api.dart';
import 'package:rad_mysvcs/models/fiber_network.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/services/fiber/fiber_linker.dart';
import 'package:rad_mysvcs/services/fiber/fiber_monitor.dart';
import 'package:rad_mysvcs/services/fiber/fiber_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_snmp_agent.dart';

/// بدالة هواوي (٢١ ديسمبر — المالك: «الأجهزة خلف التحويلة… ممكن حتى بالأولتيات العاديّة»): لا جدول SNMP يسمّي الـONT، وسطر الأوامر
/// يسمّيها (`display mac-address port`، عمود VPI). «اقتراحات الربط» تطلب الأجهزة ⇒ المراقب يقرؤها بجلسةٍ واحدة ⇒ ماك جلسة المشترك
/// خلف جهازه ⇒ يُقترح «أكيد». الأسماء والماكات وهميّة.
const _hw = OltProfile(vendor: OltVendor.huawei, oltLikely: true, identified: true, model: 'MA5608T');
final _pon = HuaweiOlt.gponIfIndex(0, 1);
int _ont(int id) => HuaweiOlt.ontKey(_pon, id);

class _Api implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    final Object data = o.uri.path.endsWith('/fiber/rx') && o.method == 'GET' ? {'success': true, 'rows': []} : {'success': true};
    return ResponseBody.fromString(jsonEncode(data), 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

class _Backend extends FiberBackend {
  _Backend(this.agent, {this.cli = true});
  final FakeSnmpAgent agent;
  final bool cli;

  @override
  Future<String?> community(NetworkDevice d) async => 'fixture';

  @override
  SnmpV2c snmp(NetworkDevice d, String community) => agent;

  @override
  Future<HuaweiCliTarget?> huaweiCli(NetworkDevice d) async => cli ? const HuaweiCliTarget(host: '10.0.0.9', user: 'u', pass: 'p') : null;

  @override
  Future<VsolOltStats> structure(NetworkDevice d, String community, OltProfile p, {Map<int, String>? knownNames}) async =>
      VsolOltStats(
        sysDescr: 'Huawei Integrated Access Software',
        profile: _hw,
        ponPorts: [
          VsolPonPort(
              index: _pon,
              slot: 0,
              port: 1,
              up: true,
              rxBytes: 0,
              txBytes: 0,
              onuTotal: 3,
              onuOnline: 2,
              technology: VsolPonTechnology.gpon),
        ],
        onus: [
          VsolOnu(ifIndex: _ont(5), slot: 0, ponPort: 1, onuId: 5, online: true, technology: VsolPonTechnology.gpon),
          VsolOnu(ifIndex: _ont(7), slot: 0, ponPort: 1, onuId: 7, online: true, technology: VsolPonTechnology.gpon),
          VsolOnu(ifIndex: _ont(9), slot: 0, ponPort: 1, onuId: 9, online: false, technology: VsolPonTechnology.gpon),
          // منفذٌ كلّ أجهزته مفصولة ⇒ لا يُسأل
          VsolOnu(
              ifIndex: HuaweiOlt.ontKey(HuaweiOlt.gponIfIndex(0, 2), 1),
              slot: 0,
              ponPort: 2,
              onuId: 1,
              online: false,
              technology: VsolPonTechnology.gpon),
        ],
      );

  @override
  Future<VsolOltStats> hot(NetworkDevice d, String community, VsolOltStats prev) async => prev;
}

NetworkDevice _dev() => NetworkDevice(
      id: 4416,
      adminId: '5',
      name: 'Huawei',
      type: 'olt',
      brand: 'huawei',
      model: 'MA5608T',
      ip: '10.0.0.9',
      port: 161,
      apiPort: 161,
      protocol: 'snmp',
      hasCredentials: true,
      lastStatus: 'online',
      createdAt: DateTime.utc(2026),
    );

void main() {
  final asked = <Map<int, Set<int>>>[];

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({'auth.token': 't', 'auth.admin_id': '5'});
    SharedPreferences.setMockInitialValues({});
    ApiClient.dio.httpClientAdapter = _Api();
    final interceptors = List<Interceptor>.of(ApiClient.dio.interceptors);
    ApiClient.dio.interceptors.clear();
    addTearDown(() => ApiClient.dio.interceptors
      ..clear(keepImplyContentTypeInterceptor: false)
      ..addAll(interceptors));
    OltFiberReads.debugReset();
    HuaweiMacCache.debugReset();
    asked.clear();
    HuaweiOltReads.debugMacScan = (ports) async {
      asked.add(ports);
      return HuaweiMacScan(
        byOnt: const {
          '0/1/5': ['50:3E:AA:01:02:03'],
          '0/1/7': ['50:3E:AA:04:05:06'],
        },
        readAt: DateTime.now(),
        ports: ports,
      );
    };
    FiberMonitor.debugReset();
    FiberMonitor.backend = _Backend(FakeSnmpAgent({OltFiberReads.sysUpTimeOid: snmpTicks('', 50000000)}));
    FiberStore.reset();
  });

  tearDown(() {
    FiberMonitor.debugReset();
    HuaweiOltReads.debugMacScan = null;
    HuaweiMacCache.debugReset();
  });

  test('اقتراحات الربط: ماك جلسة المشترك خلف جهازه ⇒ «نفس الماك بجلسته الحاليّة» أكيد — لمنافذ المتّصلين بجلسةٍ واحدة', () async {
    final m = FiberMonitor.of(_dev())..wantDevices = true;
    await m.tick();
    expect(asked, [
      {
        0: {1}
      }
    ]);
    final five = m.onus.firstWhere((o) => o.onu.ifIndex == _ont(5));
    expect(five.onu.learnedMacs, ['50:3E:AA:01:02:03']);
    final plan = FiberLinker.plan(
      oltId: 4416,
      onus: m.onus,
      layout: FiberLayout.empty,
      sessionMacByUser: {'sub_five': '50:3e:aa:01:02:03', 'sub_seven': '50-3E-AA-04-05-06'},
    );
    final byKey = {for (final s in plan.suggestions) s.key: s};
    expect(byKey[five.key]?.username, 'sub_five');
    expect(byKey[five.key]?.source, FiberLinkSource.mac);
    expect(byKey[five.key]?.sure, isTrue);
    expect(byKey[m.onus.firstWhere((o) => o.onu.ifIndex == _ont(7)).key]?.username, 'sub_seven');
    expect(plan.suggestions, hasLength(2));
  });

  test('بلا «اقتراحات الربط» (لا تُطلب الأجهزة) لا جلسة؛ وبلا يوزر «دخول الأوامر» لا جلسة ولا خطأ', () async {
    final m = FiberMonitor.of(_dev());
    await m.tick();
    expect(asked, isEmpty);
    FiberMonitor.debugReset();
    FiberMonitor.backend = _Backend(FakeSnmpAgent({OltFiberReads.sysUpTimeOid: snmpTicks('', 50000000)}), cli: false);
    final n = FiberMonitor.of(_dev())..wantDevices = true;
    await n.tick();
    expect(asked, isEmpty);
    expect(n.onus.every((o) => o.onu.learnedMacs.isEmpty), isTrue);
  });

  test('الذاكرة المشتركة: مسحٌ واحد للطلبات المتزامنة، ولا مسح جديد قبل مهلته لمنافذ يشملها الأخير — ومنفذٌ جديد يُسأل', () async {
    const t = HuaweiCliTarget(host: '10.0.0.9', user: 'u', pass: 'p');
    final a = HuaweiMacCache.get(1, t, ports: {0: {1, 2}});
    final b = HuaweiMacCache.get(1, t, ports: {0: {1}});
    expect(identical(await a, await b), isTrue);
    expect(asked, hasLength(1), reason: 'جلسةٌ واحدة لطلبين متزامنين');
    await HuaweiMacCache.get(1, t, ports: {0: {2}});
    expect(asked, hasLength(1), reason: 'الأخير يشمل المنفذ وعمره دون المهلة');
    await HuaweiMacCache.get(1, t, ports: {0: {3}});
    expect(asked, hasLength(2), reason: 'منفذٌ لم يُسأل');
    await HuaweiMacCache.get(1, t, ports: {0: {3}}, maxAge: Duration.zero);
    expect(asked, hasLength(3), reason: 'انتهت المهلة');
    expect(HuaweiMacCache.last(1)?.ports, {0: {3}});
  });
}
