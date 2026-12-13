import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_identity.dart';
import 'package:rad_mysvcs/api/mikrotik_api.dart';
import 'package:rad_mysvcs/api/mikrotik_binary_api.dart';
import 'package:rad_mysvcs/api/routeros_channel.dart';
import 'package:rad_mysvcs/api/snmp_client.dart';
import 'package:rad_mysvcs/core/net/device_net.dart';
import 'package:rad_mysvcs/core/net/vpn_pipe.dart';

import 'support/fake_snmp_agent.dart';
import 'support/snmp_wire.dart';

/// «اسم الجهاز من الجهاز» (١٣ ديسمبر ٢٠٢٦ — المالك: «التلقائي ياخذ اسم الجهاز device name»).
///
/// المثبّتات ردودٌ حقيقيّة التُقطت ذلك اليوم عبر غرفة الـVPN الدائمة (`~/kits/disc_probe`): بنيتها كما أرسلها الجهاز، والماك والعنوان
/// والـSSID مستبدَلة (ما يعرّف الوكيل لا يدخل المستودع).
const _ubnt = {
  // PowerBeam M5 400 · airOS 6.1.7 — اسمه «PowerBeam» (مقدّمة طرازه = اسم المصنع)، وعنوانٌ ثانٍ 169.254.x في الردّ نفسه.
  'powerbeamOld':
      'AQAAnAIACgIAAAAAoQoAAAICAAoCAAAAAKGp/joAAQAGAgAAAAChCgAEABE+3QsACVBvd2VyQmVhbQwAB1A1Qi00MDANAAhURVNUX05FVA4AAQMYAAQAAAAAAwArWFcuYXI5MzR4LnY2LjEuNy1saWNlbnNlZC4zMjU1NS4xODA1MjMuMTYyNRAAAuTlFAAQUG93ZXJCZWFtIE01IDQwMA==',
  // PowerBeam M5 400 · airOS 6.3.11 — اسمه طرازه حرفاً.
  'powerbeamM5':
      'AQAAlgIACgIAAAAAoQoAABICAAoCAAAAAKGp/qrqAQAGAgAAAAChCgAEAEW87QsAEFBvd2VyQmVhbSBNNSA0MDAMAAdQNUItNDAwDQADQVAxDgABAxgABAAAAAADACNYVy5hcjkzNHgudjYuMy4xMS4zMzM5Ni4yMzA0MjUuMTY0NBAAAuTlFAAQUG93ZXJCZWFtIE01IDQwMA==',
  // airFiber 60 LR · GP 2.6.8 — ترتيب حقولٍ آخر (الماك أوّلاً، 0x13 مكرّر الماك).
  'af60lr':
      'AQAAjwEABgIAAAAAoQIACgIAAAAAoQoAAMoDACNHUC5pcHE4MDZ4LnYyLjYuOC40ODQwOS4yNTEyMTcuMTExOAoABACgGHcLAA5haXJGaWJlciA2MCBMUgwAB0FGNjAtTFINAARMSU5LDgABAxAAAtyeEwAGAgAAAAChFAAOYWlyRmliZXIgNjAgTFIYAAQAAAAA',
  // ردّ PowerBeam نفسه باسمٍ كتبه صاحبه.
  'customName':
      'AQAAkwIACgIAAAAAoQoAABICAAoCAAAAAKGp/qrqAQAGAgAAAAChCgAEAEW87QsADVRvd2VyLU5vcnRoIDMMAAdQNUItNDAwDQADQVAxDgABAxgABAAAAAADACNYVy5hcjkzNHgudjYuMy4xMS4zMzM5Ni4yMzA0MjUuMTY0NBAAAuTlFAAQUG93ZXJCZWFtIE01IDQwMA==',
};

Uint8List _b(String k) => base64Decode(_ubnt[k]!);

Varbind _vb(String oid, int tag, List<int> b) => Varbind(oid: oid, rawTag: tag, rawBytes: Uint8List.fromList(b));

// ── ردود SNMP الحقيقيّة (القيم كما أرسلها الجهاز) ──
const _descrRb912 = [
  0x52, 0x6f, 0x75, 0x74, 0x65, 0x72, 0x4f, 0x53, 0x20, 0x52, 0x42, 0x39, 0x31, 0x32, 0x55, 0x41, 0x47, 0x2d, 0x35, 0x48, //
  0x50, 0x6e, 0x44,
];
const _oidMikrotik = [0x2b, 0x06, 0x01, 0x04, 0x01, 0xf5, 0x0c, 0x01];

/// السكتر الأوّل للمالك (RouterOS، identity «Sector(1)»).
List<Varbind> _snmpSector1() => [
      _vb(SnmpIdentity.sysDescr, 0x04, _descrRb912),
      _vb(SnmpIdentity.sysObjectId, 0x06, _oidMikrotik),
      _vb(SnmpIdentity.sysName, 0x04, const [0x53, 0x65, 0x63, 0x74, 0x6f, 0x72, 0x28, 0x31, 0x29]),
    ];

/// مايكروتك لم يُسمَّ (identity المصنع «MikroTik»).
List<Varbind> _snmpDefault() => [
      _vb(SnmpIdentity.sysDescr, 0x04, _descrRb912),
      _vb(SnmpIdentity.sysObjectId, 0x06, _oidMikrotik),
      _vb(SnmpIdentity.sysName, 0x04, const [0x4d, 0x69, 0x6b, 0x72, 0x6f, 0x54, 0x69, 0x6b]),
    ];

/// ميموسا C5c (برمجيّة Airspan).
List<Varbind> _snmpMimosa() => [
      _vb(SnmpIdentity.sysDescr, 0x04, const [0x41, 0x49, 0x52, 0x53, 0x50, 0x41, 0x4e, 0x2d, 0x43, 0x35, 0x63]),
      _vb(SnmpIdentity.sysObjectId, 0x06, const [0x2b, 0x06, 0x01, 0x04, 0x01, 0x82, 0xd2, 0x5c, 0x01, 0x01, 0x07]),
      _vb(SnmpIdentity.sysName, 0x04, const [0x61, 0x69, 0x72, 0x73, 0x70, 0x61, 0x6e]),
    ];

/// ممرّ «وضع VPN» في الذاكرة: SNMP من وكيلٍ حقيقيّ البنية ([SnmpWirePipe])، واكتشاف يوبيكويتي (10001) بردٍّ ثابت.
class _Pipe extends SnmpWirePipe {
  _Pipe(super.agent, {this.ubnt});
  final Uint8List? ubnt;
  final List<int> ports = [];

  @override
  Future<({Uint8List data, int? ms})> udp(String host, int port, Uint8List data, Duration timeout) async {
    ports.add(port);
    if (port == UbntDiscovery.port) {
      if (ubnt == null) throw TimeoutException('لا ردّ', timeout);
      expect(data, UbntDiscovery.request, reason: 'طلب الاكتشاف القياسيّ وحده');
      return (data: ubnt!, ms: 3);
    }
    return super.udp(host, port, data, timeout);
  }
}

/// قناة RouterOS في الذاكرة: تجيب `/system/identity/print` و`/system/resource/print`، أو ترفض الدخول.
class _Ros implements RouterOsChannel {
  _Ros({this.identity, this.board, this.auth = true});
  final String? identity;
  final String? board;
  final bool auth;
  final List<List<String>> asked = [];

  @override
  String get via => 'API';

  @override
  Future<void> open() async {
    if (!auth) throw MikrotikBinaryException('اسم المستخدم أو كلمة المرور خاطئة', code: 'auth');
  }

  @override
  Future<List<Map<String, String>>> query(List<String> words, {bool debugLog = false}) async {
    asked.add(words);
    return switch (words.first) {
      '/system/identity/print' => [if (identity != null) {'name': identity!}],
      '/system/resource/print' => [if (board != null) {'board-name': board!}],
      _ => throw MikrotikBinaryException('no such command'),
    };
  }

  @override
  Future<void> close() async {}
}

void main() {
  group('اكتشاف يوبيكويتي — ردودٌ حقيقيّة', () {
    test('اسم المصنع ليس اسماً: «PowerBeam» مقدّمة طرازه — والطراز الكامل والماك والبرمجيّة تُقرأ', () {
      final id = UbntDiscovery.parse(_b('powerbeamOld'))!;
      expect(id.brand, 'ubnt');
      expect(id.reported, 'PowerBeam');
      expect(id.name, isNull);
      expect(id.model, 'PowerBeam M5 400', reason: '0x14 قبل الطراز المختصر 0x0C');
      expect(id.mac, '02:00:00:00:00:a1', reason: 'الماك الأوّل — لا 169.254 الذي يليه');
      expect(id.firmware, startsWith('XW.ar934x.v6.1.7'));
      expect(id.source, DeviceIdentitySource.discovery);
      expect(id.viaSnmp, isFalse);
    });

    test('اسمه طرازه حرفاً ⇒ اسم المصنع؛ وترتيب حقول airFiber 60 يُقرأ مثله', () {
      final pb = UbntDiscovery.parse(_b('powerbeamM5'))!;
      expect((pb.reported, pb.name, pb.model), ('PowerBeam M5 400', null, 'PowerBeam M5 400'));
      final af = UbntDiscovery.parse(_b('af60lr'))!;
      expect((af.reported, af.name, af.model), ('airFiber 60 LR', null, 'airFiber 60 LR'));
      expect(af.firmware, startsWith('GP.ipq806x.v2.6.8'));
      expect(af.mac, '02:00:00:00:00:a1');
    });

    test('الاسم الذي كتبه صاحبه يُؤخذ كما هو', () {
      final id = UbntDiscovery.parse(_b('customName'))!;
      expect(id.name, 'Tower-North 3');
      expect(id.model, 'PowerBeam M5 400');
    });

    test('ما ليس ردّاً لا يُفسَّر ولا يرمي: طلبنا المرتدّ، إصدارٌ آخر، قطعٌ ناقصة، عشوائيّ', () {
      expect(UbntDiscovery.parse(UbntDiscovery.request), isNull);
      expect(UbntDiscovery.parse(const [2, 6, 0, 0]), isNull);
      expect(UbntDiscovery.parse(const []), isNull);
      expect(UbntDiscovery.parse(List<int>.generate(40, (i) => (i * 37) & 0xff)), isNull);
      final full = _b('customName');
      // مقطوعٌ داخل حقل الاسم ⇒ ما قبله لا يحمل اسماً ولا طرازاً ⇒ لا هويّة (لا اسمٌ ناقص).
      expect(UbntDiscovery.parse(full.sublist(0, 60)), isNull);
      // طولٌ مُعلَنٌ أكبر من الحاصل ⇒ ما وصل كاملاً يُقرأ.
      final grown = Uint8List.fromList(full)..[3] = 0xff;
      expect(UbntDiscovery.parse(grown)!.name, 'Tower-North 3');
    });
  });

  group('SNMP — ردودٌ حقيقيّة', () {
    test('مايكروتك «Sector(1)»: الاسم = الـidentity، والصانع من البصمة، والطراز من الوصف', () {
      final id = SnmpIdentity.fromVarbinds(_snmpSector1())!;
      expect((id.name, id.brand, id.model), ('Sector(1)', 'mikrotik', 'RB912UAG-5HPnD'));
      expect(id.viaSnmp, isTrue);
      expect(id.source, DeviceIdentitySource.snmp);
    });

    test('«MikroTik» identity المصنع ⇒ بلا اسم (يبقى «reported»)', () {
      final id = SnmpIdentity.fromVarbinds(_snmpDefault())!;
      expect((id.name, id.reported, id.brand), (null, 'MikroTik', 'mikrotik'));
    });

    test('ميموسا (Airspan): الصانع من المؤسّسة 43356، و«airspan» اسمٌ عامّ؛ واسم الصفحة يتقدّم حين يُقرأ', () {
      final id = SnmpIdentity.fromVarbinds(_snmpMimosa())!;
      expect((id.name, id.brand, id.model), (null, 'mimosa', 'AIRSPAN-C5c'));
      final named = SnmpIdentity.fromVarbinds(_snmpMimosa(), preferredName: 'Link Tower 2')!;
      expect(named.name, 'Link Tower 2');
    });

    test('كلّ الحقول غائبة (noSuchObject) ⇒ لا هويّة', () {
      expect(SnmpIdentity.fromVarbinds([for (final o in SnmpIdentity.oids) _vb(o, 0x80, const [])]), isNull);
    });

    test('الصانع من مؤسّسة البصمة، ثمّ من الوصف؛ وغير المعروف null', () {
      String? b(String oid, [String? d]) => SnmpIdentity.brandOf(oid, d);
      expect(b('1.3.6.1.4.1.14988.1'), 'mikrotik');
      expect(b('1.3.6.1.4.1.41112.1.4'), 'ubnt');
      expect(b('1.3.6.1.4.1.10002.1'), 'ubnt');
      expect(b('1.3.6.1.4.1.43356.1.1.7'), 'mimosa');
      expect(b('1.3.6.1.4.1.4881.1.1.10.1.252'), 'ruijie');
      expect(b('1.3.6.1.4.1.9.1.716'), 'cisco');
      expect(b('1.3.6.1.4.1.37950.1.1.5.10'), 'vsol');
      expect(b('1.3.6.1.4.1.3320.1.177'), 'bdcom');
      expect(b('1.3.6.1.4.1.50224.3.1.1'), 'hsgq');
      expect(b('1.3.6.1.4.1.34592'), 'cdata');
      expect(b('1.3.6.1.4.1.17409'), 'cdata');
      expect(b('1.3.6.1.4.1.4413'), isNull, reason: 'Broadcom (EdgeSwitch) — يبقى تخمين المنفذ');
      expect(b('', 'RouterOS CCR1016-12G'), 'mikrotik');
      expect(b('', 'Cisco IOS Software, C2960 Software'), 'cisco');
      expect(b('', 'BDCOM(tm) P3600-04 Software'), 'bdcom');
      expect(b('', 'Linux 4.4'), isNull);
      expect(SnmpIdentity.modelOf('1.3.6.1.4.1.50224.3.1.1', 'EPON OLT'), 'HSGQ OLT');
      expect(SnmpIdentity.modelOf('1.3.6.1.4.1.34592', 'GEPON OLT'), 'C-Data OLT');
      expect(SnmpIdentity.modelFromSysDescr('BDCOM(tm) P3600-04 Software, Version 10.1.0E'), 'BDCOM P3600-04');
    });
  });

  group('الاسم الذي يُحفظ', () {
    const ip = '10.0.0.12';
    final custom = UbntDiscovery.parse(_b('customName'))!;
    final factory = SnmpIdentity.fromVarbinds(_snmpDefault())!;
    String c({String? manual, bool fromDevice = true, DeviceIdentity? id, String prefix = 'جهاز'}) =>
        DeviceNames.compose(ip: ip, manual: manual, fromDevice: fromDevice, identity: id, prefix: prefix, fallbackLabel: 'Mikrotik');

    test('«من الجهاز»: اسمه · اسم المصنع + رقمه · البادئة + رقمه', () {
      expect(c(id: custom), 'Tower-North 3');
      expect(c(id: factory), 'MikroTik 12');
      expect(c(), 'جهاز 12');
      expect(c(prefix: '  '), 'Mikrotik 12', reason: 'بادئةٌ فارغة ⇒ اسم الصانع لا مسافةٌ أوّل الاسم');
    });

    test('«بادئة + رقم» تتجاهل اسم الجهاز، واليدويّ يتقدّم في الحالتين', () {
      expect(c(id: custom, fromDevice: false), 'جهاز 12');
      expect(c(id: custom, manual: ' سكتر الحيّ 3 '), 'سكتر الحيّ 3');
      expect(c(id: custom, manual: 'سكتر الحيّ 3', fromDevice: false), 'سكتر الحيّ 3');
      expect(c(id: custom, manual: '   '), 'Tower-North 3', reason: 'يدويٌّ فارغ = لا يدويّ');
    });

    test('التنظيف: محارف التحكّم وحشو NUL والتنصيص والطول', () {
      expect(DeviceNames.clean('  Sector\t(1)\u0000\u0000 '), 'Sector (1)');
      expect(DeviceNames.clean('"Tower 2"'), 'Tower 2');
      expect(DeviceNames.clean('\u0000\u0000'), isNull);
      expect(DeviceNames.clean('x' * 100)!.length, DeviceNames.maxLength);
    });

    test('اسم المصنع: العامّ، والطراز نفسه أو مقدّمته — لا اسمٌ حقيقيٌّ يشبهه', () {
      bool f(String n, {String? model}) => DeviceNames.isFactoryDefault(n, model: model);
      expect(f('MikroTik'), isTrue);
      expect(f('mikrotik'), isTrue);
      expect(f('Switch'), isTrue);
      expect(f('EasyPath Series PON Switch Access'), isTrue);
      expect(f('PowerBeam', model: 'PowerBeam M5 400'), isTrue);
      expect(f('powerbeam m5 400', model: 'PowerBeam M5 400'), isTrue);
      expect(f('Sector(1)', model: 'RB912UAG-5HPnD'), isFalse);
      expect(f('Nano Jeran', model: 'NanoStation M5'), isFalse);
      expect(f('Nano', model: 'NanoStation M5'), isFalse, reason: 'مقدّمة كلمةٍ لا كلمةٌ كاملة');
      expect(f('MikroTik-2'), isFalse);
    });
  });

  group('السؤال عبر «وضع VPN» (عميل SNMP الحقيقيّ والممرّ)', () {
    late VpnPipeTransport before;
    setUp(() {
      before = VpnPipe.transport;
      // صفحة الويب لها اختبارها (device_scan_route_test) — هنا الاكتشاف وSNMP عبر الممرّ وحدهما
      DeviceIdentityProbe.debugWeb = (_, __) async => const [];
    });
    tearDown(() {
      VpnPipe.transport = before;
      VpnPipe.used = false;
      VpnPipe.resetBackoff();
      DeviceIdentityProbe.debugWeb = null;
    });

    test('يوبيكويتي يجيب الاكتشاف ⇒ اسمه وماكه؛ وSNMP بلا ردّ لا يُسقطه', () async {
      final pipe = _Pipe(FakeSnmpAgent({}), ubnt: _b('customName'));
      VpnPipe.transport = pipe;
      final id = await DeviceNet.vpn(() => DeviceIdentityProbe.quick('10.0.0.12', brandGuess: 'ubnt'));
      expect((id?.name, id?.brand, id?.model), ('Tower-North 3', 'ubnt', 'PowerBeam M5 400'));
      expect(pipe.ports.toSet(), {UbntDiscovery.port, 161});
    });

    test('مايكروتك: لا يُرسل له طلب يوبيكويتي — وSNMP يعطي الـidentity والطراز', () async {
      final pipe = _Pipe(FakeSnmpAgent({for (final v in _snmpSector1()) v.oid: v}));
      VpnPipe.transport = pipe;
      final id = await DeviceNet.vpn(() => DeviceIdentityProbe.quick('10.0.0.2', brandGuess: 'mikrotik'));
      expect((id?.name, id?.brand, id?.model, id?.viaSnmp), ('Sector(1)', 'mikrotik', 'RB912UAG-5HPnD', true));
      expect(pipe.ports, [161], reason: 'رسالة SNMP واحدة — لا 10001');
    });

    test('الاثنان يجيبان ⇒ اكتشاف يوبيكويتي يتقدّم، وSNMP يكمّل (viaSnmp)', () async {
      final pipe = _Pipe(FakeSnmpAgent({for (final v in _snmpDefault()) v.oid: v}), ubnt: _b('customName'));
      VpnPipe.transport = pipe;
      final id = await DeviceNet.vpn(() => DeviceIdentityProbe.quick('10.0.0.12', brandGuess: 'other'));
      expect(id?.name, 'Tower-North 3');
      expect(id?.brand, 'ubnt');
      expect(id?.viaSnmp, isTrue);
    });

    test('صفحة الويب تكمل العلامة حين يسكت الاكتشاف وSNMP — وجهازٌ حُسمت علامته لا تُطلب صفحته', () async {
      final asked = <String>[];
      DeviceIdentityProbe.debugWeb = (ip, port) async {
        asked.add('$ip:$port');
        return [const WebPage(status: 200, body: '<title>Mimosa B5c</title>')];
      };
      VpnPipe.transport = _Pipe(FakeSnmpAgent({}));
      final id = await DeviceNet.vpn(() => DeviceIdentityProbe.quick('10.0.0.31', brandGuess: 'mimosa', openPort: 443));
      expect((id?.brand, id?.source, id?.name), ('mimosa', DeviceIdentitySource.web, null));
      expect(asked, ['10.0.0.31:443'], reason: '443 أوّلاً لأنّه فُتح أثناء الفحص');
      asked.clear();
      await DeviceNet.vpn(() => DeviceIdentityProbe.quick('10.0.0.32', brandGuess: 'ubnt', brandSure: true));
      await DeviceNet.vpn(() => DeviceIdentityProbe.quick('10.0.0.2', brandGuess: 'mikrotik'));
      expect(asked, isEmpty);
    });

    test('لا ردّ من أيّ طريق ⇒ null بلا انتظارٍ أطول من المهلة', () async {
      VpnPipe.transport = _Pipe(FakeSnmpAgent({}));
      final sw = Stopwatch()..start();
      final id = await DeviceNet.vpn(() => DeviceIdentityProbe.quick('10.0.0.9', timeout: const Duration(milliseconds: 300)));
      expect(id, isNull);
      expect(sw.elapsed, lessThan(const Duration(seconds: 3)));
    });

    test('ميموسا: رسالةٌ ثانية لاسم صفحتها — لمؤسّسة 43356 وحدها', () async {
      final agent = FakeSnmpAgent({
        for (final v in _snmpMimosa()) v.oid: v,
        SnmpIdentity.mimosaDeviceName: snmpText(SnmpIdentity.mimosaDeviceName, 'Link Tower 2'),
      });
      final pipe = _Pipe(agent);
      VpnPipe.transport = pipe;
      final id = await DeviceNet.vpn(() => DeviceIdentityProbe.snmp('10.0.0.31'));
      expect((id?.name, id?.brand), ('Link Tower 2', 'mimosa'));
      expect(pipe.asked.where((o) => o == SnmpIdentity.mimosaDeviceName), hasLength(1));
      // مايكروتك لا يُسأل عنها.
      final pipe2 = _Pipe(FakeSnmpAgent({for (final v in _snmpSector1()) v.oid: v}));
      VpnPipe.transport = pipe2;
      await DeviceNet.vpn(() => DeviceIdentityProbe.snmp('10.0.0.2'));
      expect(pipe2.asked, isNot(contains(SnmpIdentity.mimosaDeviceName)));
    });
  });

  group('على شبكة الجهاز (UDP حقيقيّ على الحلقة المحلّيّة)', () {
    test('SNMP: وكيلٌ على منفذٍ محلّيّ يجيب حقول النظام ⇒ الهويّة', () async {
      final agent = FakeSnmpAgent({for (final v in _snmpSector1()) v.oid: v});
      final sock = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(sock.close);
      sock.listen((e) {
        if (e != RawSocketEvent.read) return;
        final dg = sock.receive();
        if (dg == null) return;
        final q = SnmpWireRequest.parse(Uint8List.fromList(dg.data));
        sock.send(q.reply(agent.getSync(q.oids)), dg.address, dg.port);
      });
      final id = await DeviceIdentityProbe.snmp('127.0.0.1', port: sock.port, timeout: const Duration(seconds: 2));
      expect(id?.name, 'Sector(1)');
    });

    test('UDP على الحلقة: جواب العنوان المسؤول يُقبل، ومنفذٌ لا يجيب ⇒ null بعد المهلة', () async {
      final sock = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(sock.close);
      sock.listen((e) {
        if (e != RawSocketEvent.read) return;
        final dg = sock.receive();
        if (dg != null) sock.send(_b('customName'), dg.address, dg.port);
      });
      // جوابٌ من العنوان المسؤول نفسه.
      final ok = await DeviceIdentityProbe.udp('127.0.0.1', sock.port, UbntDiscovery.request, const Duration(seconds: 2));
      expect(UbntDiscovery.parse(ok!)!.name, 'Tower-North 3');
      // منفذٌ لا يجيب ⇒ null بعد المهلة.
      final dead = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      final deadPort = dead.port;
      dead.close();
      expect(await DeviceIdentityProbe.udp('127.0.0.1', deadPort, UbntDiscovery.request, const Duration(milliseconds: 300)),
          isNull);
    });
  });

  group('بالدخول', () {
    tearDown(() {
      MikrotikApi.resetRoutesForTest();
    });

    test('مايكروتك: الـidentity والطراز بجلسةٍ واحدة (بطريق اللوحة)', () async {
      final before = MikrotikApi.channelFactory;
      addTearDown(() => MikrotikApi.channelFactory = before);
      final ros = _Ros(identity: 'Tower-B', board: 'RB912UAG-5HPnD');
      MikrotikApi.channelFactory = (route, ip, port, user, pass, timeout) => ros;
      final id = await DeviceIdentityProbe.byLogin(
          const LoginTarget(ip: '10.0.0.3', brand: 'mikrotik', protocol: 'api', port: 8728, user: 'admin', pass: 'x'));
      expect((id?.name, id?.model, id?.source), ('Tower-B', 'RB912UAG-5HPnD', DeviceIdentitySource.login));
      expect(ros.asked.map((w) => w.first), ['/system/identity/print', '/system/resource/print']);
    });

    test('مايكروتك: الدخول مرفوض ⇒ DeviceAuthException (المستدعي يتوقّف)', () async {
      final before = MikrotikApi.channelFactory;
      addTearDown(() => MikrotikApi.channelFactory = before);
      MikrotikApi.channelFactory = (route, ip, port, user, pass, timeout) => _Ros(auth: false);
      expect(
        () => DeviceIdentityProbe.byLogin(
            const LoginTarget(ip: '10.0.0.3', brand: 'mikrotik', protocol: 'api', port: 8728, user: 'admin', pass: 'bad')),
        throwsA(isA<DeviceAuthException>()),
      );
    });

    test('بلا اسم مستخدم لا دخول (null)', () async {
      expect(
          await DeviceIdentityProbe.byLogin(const LoginTarget(ip: '10.0.0.3', brand: 'mikrotik', protocol: 'api', port: 8728)),
          isNull);
      expect(await DeviceIdentityProbe.byLogin(const LoginTarget(ip: '10.0.0.5', brand: 'ubnt', protocol: 'ssh', port: 22, user: ' ')),
          isNull);
    });

    test('سكربت SSH لـidentity: قائمةٌ مفردة ⇒ get بلا رقم، ومخرجه صفٌّ واحد', () {
      final s = SshRouterOsChannel.scriptFor(['/system/identity/print'])!;
      expect(s, contains('[/system identity get]'));
      expect(SshRouterOsChannel.parseRows('START|name=Sector(1)\r\n').single['name'], 'Sector(1)');
    });

    test('مخرج أمر الاسم في airOS: السطر الأوّل — ورسائل الخطأ ليست أسماء', () {
      String? h(String? o) => DeviceIdentityProbe.hostnameFromOutput(o);
      expect(h('Nano Jeran\n'), 'Nano Jeran');
      expect(h('\n  Master Kasef  \n'), 'Master Kasef');
      expect(h('sh: cat: not found'), isNull);
      expect(h('% Invalid input detected at \'^\' marker.'), isNull);
      expect(h('cat: can\'t open \'/proc/sys/kernel/hostname\': No such file or directory'), isNull);
      expect(h(''), isNull);
      expect(h(null), isNull);
    });
  });
}
