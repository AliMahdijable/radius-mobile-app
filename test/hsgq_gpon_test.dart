import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/bdcom_epon.dart';
import 'package:rad_mysvcs/api/hsgq_olt.dart';
import 'package:rad_mysvcs/api/olt_get_tables.dart';
import 'package:rad_mysvcs/api/olt_profile.dart';
import 'package:rad_mysvcs/api/snmp_client.dart';
import 'package:rad_mysvcs/api/vsol_olt_api.dart';
import 'package:rad_mysvcs/core/platform/desktop_layout.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/vsol_live_panel.dart';
import 'package:rad_mysvcs/services/device_stats_cache.dart';
import 'package:rad_mysvcs/theme/typography.dart';

import 'support/app_fonts.dart';
import 'support/snmp_wire.dart';

/// أولت HSGQ **GPON** (٢٥ ديسمبر — بلاغ المالك: «اصدار اولتي مجاي يشتغل»، HSGQ-G08R ببرمجيّة `IGD_V1.0.18C_Rel`). كان
/// القارئ يقف عند «قراءةٌ ناقصة: لم تظهر منافذ PON في جدول الواجهات» والمشتركون 0/0، والأولت فيه ٣٨ ONT.
///
/// كلّ ما هنا على ما قِيس حيّاً من الجهاز بالـGET وحده: IF-MIB لا يُجيب GET، وجدولا EPON غير موجودين في وكيله، والمنافذ
/// والـONT والضوء في جداول أخرى، وطلبٌ بأكثر من ٤٨ OID يُهمَل، ونحو ٤٪ من الطلبات تضيع بلا جواب. الأرقام التسلسليّة اصطناعيّة.

const _e = HsgqOlt.ent;
const _ifMib = '1.3.6.1.2.1.';

Uint8List _signed(int v) {
  final out = <int>[];
  var x = v;
  while (true) {
    out.insert(0, x & 0xff);
    final sign = x & 0x80;
    x >>= 8;
    if ((x == 0 && sign == 0) || (x == -1 && sign != 0)) break;
  }
  return Uint8List.fromList(out);
}

Uint8List _unsigned(int v) {
  final out = <int>[];
  var x = v;
  do {
    out.insert(0, x & 0xff);
    x >>= 8;
  } while (x > 0);
  return Uint8List.fromList(out);
}

Varbind _int(String oid, int v) => Varbind(oid: oid, rawTag: 0x02, rawBytes: _signed(v));
Varbind _c64(String oid, int v) => Varbind(oid: oid, rawTag: 0x46, rawBytes: _unsigned(v));
Varbind _str(String oid, List<int> bytes) => Varbind(oid: oid, rawTag: 0x04, rawBytes: Uint8List.fromList(bytes));
Varbind _noInstance(String oid) => Varbind(oid: oid, rawTag: 0x81, rawBytes: Uint8List(0));
Varbind _noObject(String oid) => Varbind(oid: oid, rawTag: 0x80, rawBytes: Uint8List(0));

/// أولتٌ وهميّ **لا يعرف إلّا GET**. [missing] يقول ما يردّه لما لا يملكه؛ طلبٌ بأكثر من ٤٨ OID يُهمَل كلّه (كالجهاز)،
/// و[drop] يُسقط طلباً بعينه بلا جواب. [maxInFlight] أكثر ما كان في الطريق معاً.
class _FakeOlt {
  _FakeOlt(this.missing);
  final Varbind Function(String oid) missing;
  final Map<String, Varbind> table = {};
  final List<String> asked = [];
  final List<List<String>> requests = [];
  bool Function(List<String> oids)? drop;
  int inFlight = 0, maxInFlight = 0;

  Future<List<Varbind>> get(List<String> oids) async {
    requests.add(List.of(oids));
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    try {
      await Future<void>.delayed(Duration.zero);
      if (oids.length > 48 || (drop?.call(oids) ?? false)) throw SnmpTimeoutException('timeout');
      asked.addAll(oids);
      return [for (final o in oids) table[o] ?? missing(o)];
    } finally {
      inFlight--;
    }
  }

  void put(Varbind vb) => table[vb.oid] = vb;
}

/// G08R: جدولا EPON ‏(`.3.*`) «noSuchObject»، وكلّ ما عداهما ممّا لا يملكه — ومنه IF-MIB كلّه — «noSuchInstance».
Varbind _g08rMissing(String o) => o.startsWith('$_e.3.') ? _noObject(o) : _noInstance(o);

int _o(int pon, int ont) => HsgqOlt.ontIndex(pon, ont);
int _p(int n) => HsgqOlt.portIndex(n);

/// الوقت كما يكتبه الجهاز (ساعته +03:00).
String _stamp(DateTime t) {
  final l = t.toUtc().add(const Duration(hours: 3));
  String two(int v) => v.toString().padLeft(2, '0');
  return '${l.year}/${two(l.month)}/${two(l.day)} ${two(l.hour)}:${two(l.minute)}:${two(l.second)}+03:00';
}

void _scalars(_FakeOlt f, {required int pons, required int ports, String fw = 'IGD_V1.0.18C_Rel'}) {
  f.put(_int(HsgqOlt.ponCountOid, pons));
  f.put(_int(HsgqOlt.portCountOid, ports));
  f.put(_str(HsgqOlt.firmwareOid, [...ascii.encode(fw), ...List.filled(32 - fw.length, 0)]));
  f.put(_int(HsgqOlt.cpuOid, 1));
}

void _ont(
  _FakeOlt f,
  int pon,
  int id, {
  required bool online,
  required String sn,
  List<int>? name,
  String vendor = '',
  String model = '',
  String downAt = '-',
  String cause = '',
  int? rx,
  int? tx,
  int? volt,
  int? temp,
}) {
  final i = _o(pon, id);
  f.put(_int(HsgqOlt.statusOid(i), online ? 1 : 0));
  f.put(_str(HsgqOlt.serialOid(i), ascii.encode(sn)));
  f.put(_str(HsgqOlt.nameOid(i),
      name ?? ascii.encode('ONT${pon.toString().padLeft(2, '0')}/${id.toString().padLeft(3, '0')}')));
  f.put(_str(HsgqOlt.vendorOid(i), ascii.encode(vendor)));
  f.put(_str(HsgqOlt.modelOid(i), ascii.encode(model)));
  f.put(_str(HsgqOlt.downAtOid(i), ascii.encode(downAt)));
  f.put(_str(HsgqOlt.downCauseOid(i), ascii.encode(cause)));
  if (rx != null) f.put(_int(HsgqOlt.opticsOid(4, i), rx));
  if (tx != null) f.put(_int(HsgqOlt.opticsOid(5, i), tx));
  if (volt != null) f.put(_int(HsgqOlt.opticsOid(7, i), volt));
  if (temp != null) f.put(_int(HsgqOlt.opticsOid(8, i), temp));
}

const _portNames = [
  'PON01', 'PON02', 'PON03', 'PON04', 'PON05', 'PON06', 'PON07', 'PON08', //
  'GE01', 'GE02', 'GE03', 'GE04', 'GE05', 'XGE01', 'XGE02', 'XGE03', 'XGE04',
];

/// صورة أولت المالك مصغّرة: ‏8 PON · 5 GE · 4 XGE؛ ثلاثة منافذ PON بلا وحدات (مفصولة)؛ ONT برقم صفر وأخرى برقم ‏127؛
/// مفصولةٌ يُفرغ الجهاز صانعها؛ اسمٌ عربيّ مكتوب بين أسماءٍ افتراضيّة؛ سببُ سقوطٍ ثبت («Power down») وآخر لم يثبت
/// («LOS»)؛ ووقتُ سقوطٍ من ساعةٍ لم تُضبط (2022)؛ ورقمٌ تسلسليّ فارغ.
_FakeOlt _g08r({DateTime? now}) {
  final t = now ?? DateTime.now();
  final f = _FakeOlt(_g08rMissing);
  _scalars(f, pons: 8, ports: 17);
  const up = {2, 3, 4, 7, 8, 9, 10};
  for (var n = 1; n <= 17; n++) {
    f.put(_str(HsgqOlt.portNameOid(_p(n)), [...ascii.encode(_portNames[n - 1]), 0]));
    f.put(_int(HsgqOlt.portOperOid(_p(n)), up.contains(n) ? 2 : 1));
    f.put(_int(HsgqOlt.portSpeedOid(_p(n)), n <= 8 ? 2500 : (up.contains(n) ? 1000 : 0)));
    f.put(_c64(HsgqOlt.portRxOid(_p(n)), n == 9 ? 39106191076 : (n == 7 ? 2074571807 : n * 1000)));
    f.put(_c64(HsgqOlt.portTxOid(_p(n)), n == 9 ? 2888704077 : (n == 7 ? 16314037404 : n * 2000)));
  }
  _ont(f, 2, 0, online: true, sn: 'HWTC0a000200', vendor: 'HWTC', model: 'HG8546M', rx: -3000, tx: 216, volt: 328, temp: 3900);
  _ont(f, 2, 1,
      online: true, sn: 'HWTC0a000201', name: utf8.encode('برج ٢ - أحمد'), vendor: 'HWTC', model: 'HG8120C', rx: -2200, tx: 221, volt: 326, temp: 4200);
  _ont(f, 2, 3, online: false, sn: 'HWTC0a000203');
  _ont(f, 2, 6,
      online: true, sn: 'HWTC0a000206', vendor: 'HWTC', model: 'HG8342R', cause: 'Power down', downAt: _stamp(t.subtract(const Duration(minutes: 20))));
  _ont(f, 7, 10, online: false, sn: 'HWTC0a00070a', cause: 'Power down', downAt: _stamp(t.subtract(const Duration(minutes: 5))));
  _ont(f, 7, 127, online: true, sn: 'HWTC0a00077f', vendor: 'HWTC', model: 'HG8321R', rx: -1300);
  _ont(f, 8, 0, online: true, sn: '', vendor: 'HWTC', model: 'HG8120C');
  _ont(f, 8, 9, online: false, sn: 'ZTEG0b000809', cause: 'LOS', downAt: '2022/12/09 03:27:01+03:00');
  return f;
}

/// أولت EPON صغير (التخطيط القديم): IF-MIB يُجيب GET، وجدول الـONU في `.3.2.1`.
_FakeOlt _epon() {
  final f = _FakeOlt(_noInstance);
  _scalars(f, pons: 1, ports: 2, fw: 'I_V3.1.20C_Rel');
  f.put(_str('${_ifMib}2.2.1.2.1', ascii.encode('PON01')));
  f.put(_str('${_ifMib}2.2.1.2.2', ascii.encode('GE01')));
  f.put(_int('${_ifMib}2.2.1.8.1', 1));
  f.put(_int('${_ifMib}2.2.1.8.2', 1));
  final i = HsgqOlt.onuIndex(1, 1);
  f.put(_int(HsgqOlt.statusOid(i), 1));
  f.put(_str(HsgqOlt.macOid(i), [0x02, 0, 0, 1, 1, 0]));
  return f;
}

final _profile = OltProfile.resolve(OltProfile.fromRecord(brand: 'vsol'),
    sysObjectId: '1.3.6.1.4.1.50224.3.1.1', sysDescr: 'HSGQ-G08R');

Future<VsolOltStats> _fetch(_FakeOlt f, {void Function(VsolOltStats)? onPartial, bool counters = true}) =>
    HsgqOlt.fetchStats(f.get,
        profile: _profile,
        sysDescr: 'HSGQ-G08R',
        sysName: 'OLT',
        uptime: const Duration(hours: 1),
        withCounters: counters,
        onPartialReady: onPartial);

VsolOnu _onu(VsolOltStats s, int pon, int ont) => s.onus.firstWhere((o) => o.ifIndex == _o(pon, ont));

void main() {
  group('الهويّة والفهارس', () {
    test('المؤسّسة 50224 ووصف «HSGQ-G08R» ⇒ HSGQ بقارئ الـGET، أيّاً كان المكتوب في السجلّ', () {
      expect(_profile.vendor, OltVendor.hsgq);
      expect(_profile.opensOltPanel, isTrue);
      expect(_profile.readsGetTables, isTrue);
      expect(OltGetTables.of(_profile), isNotNull);
    });

    test('الـOIDs كما قِيست حيّاً — حرفاً', () {
      final i = _o(2, 0);
      expect(HsgqOlt.statusOid(i), '1.3.6.1.4.1.50224.3.12.2.1.3.16777728');
      expect(HsgqOlt.nameOid(i), '1.3.6.1.4.1.50224.3.12.2.1.2.16777728');
      expect(HsgqOlt.vendorOid(i), '1.3.6.1.4.1.50224.3.12.2.1.8.16777728');
      expect(HsgqOlt.modelOid(i), '1.3.6.1.4.1.50224.3.12.2.1.9.16777728');
      expect(HsgqOlt.serialOid(i), '1.3.6.1.4.1.50224.3.12.2.1.15.16777728');
      expect(HsgqOlt.downAtOid(i), '1.3.6.1.4.1.50224.3.12.2.1.21.16777728');
      expect(HsgqOlt.downCauseOid(i), '1.3.6.1.4.1.50224.3.12.2.1.22.16777728');
      expect(HsgqOlt.opticsOid(4, i), '1.3.6.1.4.1.50224.3.12.3.1.4.16777728.0.0');
      expect(HsgqOlt.portNameOid(_p(1)), '1.3.6.1.4.1.50224.3.2.1.1.2.16777472');
      expect(HsgqOlt.portSpeedOid(_p(1)), '1.3.6.1.4.1.50224.3.2.1.1.5.16777472');
      expect(HsgqOlt.portOperOid(_p(1)), '1.3.6.1.4.1.50224.3.2.1.1.6.16777472');
      expect(HsgqOlt.portRxOid(_p(9)), '1.3.6.1.4.1.50224.3.10.1.1.4.16779520.0.0');
      expect(HsgqOlt.portTxOid(_p(9)), '1.3.6.1.4.1.50224.3.10.1.1.26.16779520.0.0');
    });

    test('فهرس الـONT يحمل عَلَم GPON ولا يتصادم مع منفذه ولا مع فهرس EPON', () {
      final i = _o(2, 0);
      expect(HsgqOlt.isGpon(i), isTrue);
      expect((HsgqOlt.ponOf(i), HsgqOlt.onuOf(i)), (2, 0));
      expect((HsgqOlt.ponOf(_o(8, 127)), HsgqOlt.onuOf(_o(8, 127))), (8, 127));
      expect(i == _p(2), isFalse, reason: 'في الجهاز ‏ONT0 على المنفذ ٢ ومنفذ PON02 بالرقم نفسه (16777728) — العَلَم يفصلهما');
      expect(i & ~HsgqOlt.gponBit, _p(2));
      // فهارس EPON كما كانت: بلا عَلَم، وجداولها القديمة
      final e = HsgqOlt.onuIndex(2, 1);
      expect(HsgqOlt.isGpon(e), isFalse);
      expect(HsgqOlt.statusOid(e), '1.3.6.1.4.1.50224.3.3.2.1.8.16777729');
      expect(HsgqOlt.opticsOid(4, e), '1.3.6.1.4.1.50224.3.3.3.1.4.16777729.0.0');
      // منفذ جدول المصنّع: لا واجهة IF-MIB، ولا ONU في EPON (رقمها ≥ 1)، ولا ONT في GPON
      expect(HsgqOlt.isVendorPort(_p(1)), isTrue);
      expect(HsgqOlt.isVendorPort(_p(17)), isTrue);
      expect(HsgqOlt.isVendorPort(12), isFalse);
      expect(HsgqOlt.isVendorPort(e), isFalse);
      expect(HsgqOlt.isVendorPort(i), isFalse);
    });
  });

  group('التحويل', () {
    test('الرقم التسلسليّ: يُكبَّر ويُقصّ عند الصفر، والفارغ والحشو لا رقم', () {
      expect(HsgqOlt.serialFrom(_str('x', ascii.encode('HWTC3e5d0212'))), 'HWTC3E5D0212');
      expect(HsgqOlt.serialFrom(_str('x', [...ascii.encode('HWTC3e5d0212'), 0, 0, 0])), 'HWTC3E5D0212');
      expect(HsgqOlt.serialFrom(_str('x', ascii.encode('485754433e5d0212'))), '485754433E5D0212');
      expect(HsgqOlt.serialFrom(_str('x', const [])), isNull);
      expect(HsgqOlt.serialFrom(_str('x', ascii.encode('-'))), isNull);
      expect(HsgqOlt.serialFrom(_str('x', ascii.encode('HWTC3e5d02'))), isNull, reason: 'ناقص');
      expect(HsgqOlt.serialFrom(_str('x', ascii.encode('HWTC3e5d021g'))), isNull, reason: 'ليست ست عشريّة');
      expect(HsgqOlt.serialFrom(_int('x', 5)), isNull);
      expect(HsgqOlt.serialFrom(_noInstance('x')), isNull);
      expect(HsgqOlt.vendorOfSerial('HWTC3E5D0212'), 'HWTC');
      expect(HsgqOlt.vendorOfSerial('485754433E5D0212'), isNull, reason: 'ستّ عشرة خانة: لا رمز صانعٍ مقروء');
      expect(HsgqOlt.vendorOfSerial(null), isNull);
    });

    test('سبب السقوط: «Power down» وحده ثبت — وغيره لا يُخمَّن', () {
      expect(HsgqOlt.downCauseFrom(_str('x', ascii.encode('Power down'))), 'power');
      expect(HsgqOlt.downCauseFrom(_str('x', ascii.encode('power off'))), 'power');
      expect(HsgqOlt.downCauseFrom(_str('x', ascii.encode('LOS'))), isNull);
      expect(HsgqOlt.downCauseFrom(_str('x', ascii.encode('Powerful'))), isNull, reason: 'كلمةٌ أخرى');
      expect(HsgqOlt.downCauseFrom(_str('x', const [])), isNull);
      expect(HsgqOlt.downCauseFrom(_str('x', ascii.encode('-'))), isNull);
      expect(HsgqOlt.downCauseFrom(_noInstance('x')), isNull);
    });

    test('وقت السقوط: فرق توقيت الجهاز يُحوَّل؛ وما قبل الإقلاع أو في المستقبل أو «-» لا وقت', () {
      final now = DateTime.utc(2026, 12, 25, 15, 0, 0);
      DateTime? at(String s, {Duration? uptime = const Duration(hours: 1)}) =>
          HsgqOlt.downAtFrom(_str('x', ascii.encode(s)), uptime: uptime, now: now);
      expect(at('2026/12/25 17:31:07+03:00')!.toUtc(), DateTime.utc(2026, 12, 25, 14, 31, 7));
      expect(at('2026/12/25 09:31:07-05:00')!.toUtc(), DateTime.utc(2026, 12, 25, 14, 31, 7));
      expect(at('-'), isNull);
      expect(at(''), isNull);
      expect(at('2026/12/25 17:31'), isNull, reason: 'شكلٌ آخر');
      expect(at('2026/13/25 17:31:07+03:00'), isNull, reason: 'شهرٌ لا يُعقل');
      expect(at('2026/11/32 10:00:00+03:00', uptime: const Duration(days: 60)), isNull,
          reason: 'يوم ٣٢ لا يُدحرج إلى ٢ ديسمبر فيُقبل تاريخاً لم يكتبه الجهاز');
      expect(at('2026/12/01 10:00:00+03:00', uptime: const Duration(days: 60)), isNotNull);
      expect(at('2022/12/09 03:27:01+03:00'), isNull, reason: 'قبل إقلاع الأولت — ساعةٌ لم تُضبط');
      expect(at('2026/12/25 16:30:00+03:00'), isNull, reason: '13:30 UTC: قبل الإقلاع (ساعة) بأكثر من السماح');
      expect(at('2026/12/25 19:00:00+03:00'), isNull, reason: 'في المستقبل');
      expect(at('2026/12/25 18:05:00+03:00'), isNotNull, reason: 'خمس دقائق قُدّام: ضمن السماح (ساعتان غير متطابقتين)');
      // بلا مدّة تشغيل: يُقبل ما لا يسبق ٢٠٢٤
      expect(at('2026/12/20 10:00:00+03:00', uptime: null), isNotNull);
      expect(at('2022/12/09 03:27:01+03:00', uptime: null), isNull);
      expect(HsgqOlt.downAtFrom(_noInstance('x'), now: now), isNull);
    });

    test('حالة منفذ جدول المصنّع: 2 يعمل و1 مفصول (عكس IF-MIB)، والغائب لا يُعرف', () {
      expect(HsgqOlt.vendorPortUp(_int('x', 2)), isTrue);
      expect(HsgqOlt.vendorPortUp(_int('x', 1)), isFalse);
      expect(HsgqOlt.vendorPortUp(_noInstance('x')), isNull);
      expect(HsgqOlt.vendorPortUp(_str('x', ascii.encode('2'))), isNull);
      expect(HsgqOlt.vendorPortUp(null), isNull);
    });

    test('الاسم الافتراضيّ «ONT02/000» يُهمل كـ«ONU01/07»، والمكتوب يبقى', () {
      expect(HsgqOlt.nameFrom(_str('x', ascii.encode('ONT02/000'))), isNull);
      expect(HsgqOlt.nameFrom(_str('x', ascii.encode('ont 7/127'))), isNull);
      expect(HsgqOlt.nameFrom(_str('x', ascii.encode('ONU01/07'))), isNull);
      expect(HsgqOlt.nameFrom(_str('x', utf8.encode('برج ٢ - أحمد'))), 'برج ٢ - أحمد');
      expect(HsgqOlt.nameFrom(_str('x', ascii.encode('ONT-roof'))), 'ONT-roof');
    });
  });

  group('القراءة — GET وحده من جداول GPON', () {
    test('لقطةٌ كاملة: منافذ GPON بحالتها وعدّاداتها، وكلّ ONT (رقم صفر و127) برقمها التسلسليّ وسبب سقوطها', () async {
      final now = DateTime.now();
      final f = _g08r(now: now);
      final partials = <VsolOltStats>[];
      final s = await _fetch(f, onPartial: partials.add);

      expect(s.ponPorts.map((p) => p.label), [for (var n = 1; n <= 8; n++) 'GPON0/$n']);
      expect(s.ponPorts.map((p) => p.index), [for (var n = 1; n <= 8; n++) _p(n)]);
      expect(s.ponPorts.map((p) => p.up), [false, true, true, true, false, false, true, true]);
      expect(s.ponPorts.map((p) => '${p.onuOnline}/${p.onuTotal}'), ['0/0', '3/4', '0/0', '0/0', '0/0', '0/0', '1/2', '1/2']);
      expect((s.ponPorts[6].rxBytes, s.ponPorts[6].txBytes), (2074571807, 16314037404), reason: 'عدّاد ٦٤ بت فوق ٤ غيغا');
      expect(s.uplinks.map((u) => u.name), ['GE1', 'GE2', 'GE3', 'GE4', 'GE5', 'XGE1', 'XGE2', 'XGE3', 'XGE4']);
      expect(s.uplinks.map((u) => u.up), [true, true, false, false, false, false, false, false, false]);
      expect(s.uplinks.map((u) => u.speedMbps).take(3), [1000, 1000, 0]);
      expect((s.uplinks.first.rxBytes, s.uplinks.first.txBytes), (39106191076, 2888704077));
      expect(s.uplinks.first.index, _p(9));
      expect(s.narrowCounters, isFalse, reason: 'جدول المصنّع ٦٤ بت — لا التفافٌ عند ٤ غيغا');
      expect(s.sysDescr, 'HSGQ-G08R · IGD_V1.0.18C_Rel');
      expect(s.rxAt, isNotNull);

      expect(s.onus.map((o) => o.label),
          ['GPON0/2:0', 'GPON0/2:1', 'GPON0/2:3', 'GPON0/2:6', 'GPON0/7:10', 'GPON0/7:127', 'GPON0/8:0', 'GPON0/8:9']);
      expect(s.onus.every((o) => o.technology == VsolPonTechnology.gpon && HsgqOlt.isGpon(o.ifIndex)), isTrue);
      expect(s.onus.every((o) => o.mac == null), isTrue, reason: 'لا ماك لوحدة GPON — هويّتها رقمها التسلسليّ');
      expect(s.onus.map((o) => o.online), [true, true, false, true, false, true, true, false]);
      expect(s.onus.map((o) => o.serial),
          ['HWTC0A000200', 'HWTC0A000201', 'HWTC0A000203', 'HWTC0A000206', 'HWTC0A00070A', 'HWTC0A00077F', null, 'ZTEG0B000809']);
      expect(s.onus.map((o) => o.name), [null, 'برج ٢ - أحمد', null, null, null, null, null, null]);
      expect(s.onus.map((o) => o.vendor), ['HWTC', 'HWTC', 'HWTC', 'HWTC', 'HWTC', 'HWTC', null, 'ZTEG'],
          reason: 'الصانع من أوّل الرقم التسلسليّ — يبقى للمفصولة التي يُفرغ الجهاز عمود صانعها');
      expect(s.onus.map((o) => o.downCause), [null, null, null, 'power', 'power', null, null, null]);
      expect(_onu(s, 2, 6).lastDownAt!.difference(now.subtract(const Duration(minutes: 20))).inSeconds.abs(), lessThan(3));
      expect(_onu(s, 7, 10).lastDownAt!.difference(now.subtract(const Duration(minutes: 5))).inSeconds.abs(), lessThan(3));
      expect(_onu(s, 8, 9).lastDownAt, isNull, reason: 'تاريخ 2022 قبل إقلاع الأولت');
      expect((s.ifNames[_p(2)], s.ifNames[_o(2, 0)]), ('PON02', 'GPON0/2:0'));

      // النشر على مراحل: المنافذ أوّلاً ثمّ الوحدات
      expect(partials.first.ponPorts, hasLength(8));
      expect(partials.first.onus, isEmpty);
      expect(partials.first.ponPorts.first.technology, VsolPonTechnology.gpon, reason: 'لا «EPON» يومض ثمّ يتبدّل');
      expect(partials.last.onus, hasLength(8));

      // ما سُئل: لا جدول EPON، ولا IF-MIB بعد أن لم يُجب (أسماء المنافذ وحدها — بلا عدّادات)، والمسح ٣٢ دفعةً من ٣٢
      expect(f.asked.where((o) => o.startsWith('$_e.3.')), isEmpty);
      expect(f.asked.where((o) => o.startsWith(_ifMib)).length, 17 * 3);
      final scan = f.requests.where((r) => r.length > 1 && r.first.startsWith('$_e.12.2.1.3.')).toList();
      expect(scan, hasLength(32));
      expect(scan.every((r) => r.length == 32), isTrue);
      expect(f.requests.every((r) => r.length <= 48), isTrue, reason: 'الجهاز يُهمل طلباً أكبر');
      expect(f.maxInFlight, 3, reason: 'المسح بثلاث دفعاتٍ في الطريق — لا أكثر');
    });

    test('بنيةٌ بلا عدّادات: لا يُسأل جدول الإحصاء', () async {
      final f = _g08r();
      final s = await _fetch(f, counters: false);
      expect(s.ponPorts, hasLength(8));
      expect(f.asked.where((o) => o.startsWith('$_e.10.')), isEmpty);
      expect(s.rxAt, isNull);
    });

    test('دفعةٌ ضاعت مرّةً تُعاد — في المسح والمنافذ والهويّة — فلا «قراءة ناقصة»', () async {
      for (final target in [
        HsgqOlt.statusOid(_o(7, 96)),
        HsgqOlt.portNameOid(_p(5)),
        HsgqOlt.serialOid(_o(2, 0)),
        HsgqOlt.statusOid(_o(1, 0)),
      ]) {
        final f = _g08r();
        var hits = 0;
        f.drop = (oids) => oids.contains(target) && hits++ == 0;
        final s = await _fetch(f);
        expect(hits, greaterThanOrEqualTo(2), reason: 'أُعيدت: $target');
        expect(s.onus, hasLength(8));
        expect(_onu(s, 2, 0).serial, 'HWTC0A000200');
        expect(s.ponPorts, hasLength(8));
      }
    });

    test('دفعةٌ لا تُجيب في محاولتيها ⇒ استثناءٌ (تبقى آخر قراءةٍ صحيحة)، لا لقطةٌ ناقصة', () async {
      final f = _g08r()..drop = (oids) => oids.contains(HsgqOlt.statusOid(_o(7, 96)));
      await expectLater(_fetch(f), throwsA(isA<VsolException>().having((e) => e.message, 'message', contains('لم يُجب الأولت بحالة'))));
      final g = _g08r()..drop = (oids) => oids.contains(HsgqOlt.portNameOid(_p(1)));
      await expectLater(_fetch(g), throwsA(isA<VsolException>().having((e) => e.message, 'message', contains('لم تظهر منافذ PON'))));
    });

    test('جهازٌ لا يكشف منافذه في أيّ الجدولين ⇒ الرسالة كما كانت، ولا يُسأل جدول الـONT', () async {
      final f = _FakeOlt(_g08rMissing);
      _scalars(f, pons: 8, ports: 17);
      await expectLater(_fetch(f), throwsA(isA<VsolException>().having((e) => e.message, 'message', contains('لم تظهر منافذ PON'))));
      expect(f.asked.where((o) => o.startsWith('$_e.12.')), isEmpty);
    });

    test('الموضع الأوّل نفسه (المنفذ ١ · رقم صفر) فيه ONT: الجدول موجودٌ بقيمةٍ لا بـ«لا صفّ هنا» — يُقرأ GPON كذلك', () async {
      final f = _g08r();
      _ont(f, 1, 0, online: true, sn: 'HWTC0a000100');
      final s = await _fetch(f);
      expect(s.onus, hasLength(9));
      expect((s.onus.first.label, s.onus.first.serial), ('GPON0/1:0', 'HWTC0A000100'));
      expect(s.ponPorts.first.onuTotal, 1);
    });

    test('أولتٌ بلا أيّ ONT: منافذه تظهر والمشتركون صفرٌ حقيقيّ — لا رسالة «برمجيّة قديمة»', () async {
      final f = _g08r();
      f.table.removeWhere((k, _) => k.startsWith('$_e.12.'));
      final s = await _fetch(f);
      expect(s.ponPorts, hasLength(8));
      expect(s.ponPorts.first.technology, VsolPonTechnology.gpon);
      expect(s.onus, isEmpty);
    });
  });

  group('الحالة فوق آخر بنية', () {
    test('يتبدّل المتّصل والمنفذ، وONT جديدة تُعدّ ‹unknown›، وما فصل للتوّ بسببه ووقته الجديدين', () async {
      final now = DateTime.now();
      final f = _g08r(now: now);
      final s = await _fetch(f);
      // (2,1) تنطفئ الآن · (2,6) تفصل بسببٍ لم يثبت نصّه — سببها القديم «power» لا يبقى · (7,10) تعود · PON04 يسقط · (3,0) جديدة
      f.put(_int(HsgqOlt.statusOid(_o(2, 1)), 0));
      f.put(_str(HsgqOlt.downCauseOid(_o(2, 1)), ascii.encode('Power down')));
      f.put(_str(HsgqOlt.downAtOid(_o(2, 1)), ascii.encode(_stamp(now.subtract(const Duration(minutes: 1))))));
      f.put(_int(HsgqOlt.statusOid(_o(2, 6)), 0));
      f.put(_str(HsgqOlt.downCauseOid(_o(2, 6)), ascii.encode('LOSi')));
      f.put(_str(HsgqOlt.downAtOid(_o(2, 6)), ascii.encode(_stamp(now))));
      f.put(_int(HsgqOlt.statusOid(_o(7, 10)), 1));
      f.put(_int(HsgqOlt.portOperOid(_p(4)), 1));
      f.put(_int(HsgqOlt.statusOid(_o(3, 0)), 1));
      f.asked.clear();
      final r = (await HsgqOlt.refreshStatus(f.get, s))!;
      expect(r.unknown, 1, reason: 'ONT جديدة ⇒ يُعيد المستدعي البنية');
      final a = _onu(r.stats, 2, 1), b = _onu(r.stats, 2, 6);
      expect((a.online, a.downCause), (false, 'power'));
      expect(a.lastDownAt!.difference(now.subtract(const Duration(minutes: 1))).inSeconds.abs(), lessThan(3));
      expect((a.serial, a.name, a.vendor, a.technology), ('HWTC0A000201', 'برج ٢ - أحمد', 'HWTC', VsolPonTechnology.gpon));
      expect((b.online, b.downCause), (false, null), reason: 'سببٌ قديم لا يُعرض لسقوطٍ جديد');
      expect(b.lastDownAt!.difference(now).inSeconds.abs(), lessThan(3));
      expect(_onu(r.stats, 7, 10).online, isTrue);
      expect(r.stats.ponPorts.map((p) => p.up), [false, true, true, false, false, false, true, true]);
      expect(r.stats.ponPorts.map((p) => '${p.onuOnline}/${p.onuTotal}'), ['0/0', '1/4', '0/0', '0/0', '0/0', '0/0', '2/2', '1/2']);
      expect(r.stats.uplinks.map((u) => u.up).take(2), [true, true]);
      expect(f.asked.where((o) => o.startsWith(_ifMib) || o.startsWith('$_e.3.')), isEmpty, reason: 'لا IF-MIB ولا جدول EPON');
      expect(f.asked.where((o) => o.startsWith('$_e.12.2.1.21.')).toSet(),
          {HsgqOlt.downAtOid(_o(2, 1)), HsgqOlt.downAtOid(_o(2, 6))},
          reason: 'سبب السقوط يُسأل لما فصل للتوّ وحده — لا لكلّ مفصولةٍ في كلّ نبضة');
      expect(f.maxInFlight, lessThanOrEqualTo(3));
    });

    test('لم يُجب كاملاً ⇒ null (تبقى آخر قراءة)', () async {
      final f = _g08r();
      final s = await _fetch(f);
      f.drop = (oids) => oids.contains(HsgqOlt.portOperOid(_p(1)));
      expect(await HsgqOlt.refreshStatus(f.get, s), isNull);
      f.drop = (oids) => oids.contains(HsgqOlt.statusOid(_o(4, 40)));
      expect(await HsgqOlt.refreshStatus(f.get, s), isNull);
      var hits = 0;
      f.drop = (oids) => oids.contains(HsgqOlt.statusOid(_o(4, 40))) && hits++ == 0;
      expect(await HsgqOlt.refreshStatus(f.get, s), isNotNull, reason: 'ضياعٌ واحد يُعاد');
    });
  });

  group('ما يأخذ فهارس — يسأل جدول كلّ فهرسٍ من عَلَمه', () {
    test('الحالة والأسماء والصانع/الطراز والضوء والاستقبال وحده والمعالج', () async {
      final f = _g08r();
      final s = await _fetch(f);
      final t = OltGetTables.of(_profile)!;
      final idx = [for (final o in s.onus) o.ifIndex];
      final online = [for (final o in s.onus) if (o.online) o.ifIndex];
      f.asked.clear();
      expect(await t.statusOf(f.get, idx), {
        _o(2, 0): true, _o(2, 1): true, _o(2, 3): false, _o(2, 6): true, //
        _o(7, 10): false, _o(7, 127): true, _o(8, 0): true, _o(8, 9): false,
      });
      expect(await t.names(f.get, idx), {_o(2, 1): 'برج ٢ - أحمد'});
      final ids = await t.identities(f.get, idx);
      expect(ids.map((k, v) => MapEntry(k, '${v.vendor}/${v.module}')), {
        _o(2, 0): 'HWTC/HG8546M', _o(2, 1): 'HWTC/HG8120C', _o(2, 6): 'HWTC/HG8342R', //
        _o(7, 127): 'HWTC/HG8321R', _o(8, 0): 'HWTC/HG8120C',
      });
      final rd = await t.readings(f.get, online);
      expect(rd.keys.toSet(), {_o(2, 0), _o(2, 1), _o(7, 127)}, reason: 'بلا ضوءٍ مقروء لا قراءة — لا صفر');
      final r = rd[_o(2, 0)]!;
      expect((r.rxDbm, r.txDbm, r.voltV, r.tempC), (-30.0, 2.16, 3.28, 39.0));
      expect(await t.rxOnly(f.get, online), {_o(2, 0): -30.0, _o(2, 1): -22.0, _o(7, 127): -13.0});
      expect(f.asked.every((o) => o.startsWith('$_e.12.')), isTrue, reason: 'جدولا GPON وحدهما');
      expect((await t.chassis(f.get)).cpuPct, 1);
    });

    test('عدّادات المنافذ من جدول الإحصاء؛ وما لم يُجب يبقى؛ ولقطة EPON لا تمرّ من هنا', () async {
      final f = _g08r();
      final s = await _fetch(f);
      f.put(_c64(HsgqOlt.portRxOid(_p(9)), 39557471837));
      f.put(_c64(HsgqOlt.portTxOid(_p(7)), 16474340980));
      f.asked.clear();
      final h = (await HsgqOlt.refreshPortCounters(f.get, s))!;
      expect(h.uplinks.first.rxBytes, 39557471837);
      expect(h.ponPorts[6].txBytes, 16474340980);
      expect(h.ponPorts[6].rxBytes, 2074571807);
      expect(h.onus, hasLength(8));
      expect(f.asked.every((o) => o.startsWith('$_e.10.1.1.')), isTrue);
      expect(f.asked, hasLength(34));
      f.table.remove(HsgqOlt.portRxOid(_p(9)));
      f.table.remove(HsgqOlt.portTxOid(_p(2)));
      final part = (await HsgqOlt.refreshPortCounters(f.get, h))!;
      expect(part.uplinks.first.rxBytes, 39557471837, reason: 'عدّادٌ غاب عن الجواب يبقى على قيمته — لا صفر يُحسب منه معدّلٌ كاذب');
      expect(part.ponPorts[1].txBytes, h.ponPorts[1].txBytes);
      f.drop = (_) => true;
      expect(identical(await HsgqOlt.refreshPortCounters(f.get, s), s), isTrue, reason: 'لم يُجب ⇒ اللقطة كما هي، لا أصفار');
      final epon = await HsgqOlt.fetchStats(_epon().get, profile: _profile);
      expect(await HsgqOlt.refreshPortCounters(f.get, epon), isNull, reason: 'منافذ IF-MIB تُقرأ من مكانها كما كانت');
    });
  });

  group('أولت EPON كما كان', () {
    test('لا يُسأل عن جدول منافذ المصنّع ولا جدول الـONT ولا الإحصاء — بنيةً وحالةً', () async {
      final f = _epon();
      final s = await HsgqOlt.fetchStats(f.get, profile: _profile, withCounters: true);
      expect(s.ponPorts.single.label, 'EPON0/1');
      expect(s.ponPorts.single.index, 1);
      expect(s.onus.single.label, 'EPON0/1:1');
      expect((s.onus.single.mac, s.onus.single.serial, s.onus.single.technology), ('02:00:00:01:01:00', null, VsolPonTechnology.epon));
      expect(s.narrowCounters, isTrue);
      final r = await HsgqOlt.refreshStatus(f.get, s);
      expect(r!.stats.onus.single.online, isTrue);
      expect(f.asked.where((o) => o.startsWith('$_e.2.') || o.startsWith('$_e.10.') || o.startsWith('$_e.12.')), isEmpty);
      expect(f.maxInFlight, 1, reason: 'دفعةٌ بعد دفعة كما كان');
      // ومحاولةٌ واحدة للدفعة كما كان — الإعادة لتخطيط GPON وحده
      final t = OltGetTables.of(_profile)!;
      final i = HsgqOlt.onuIndex(1, 1);
      for (final call in <Future<Object?> Function()>[
        () => t.statusOf(f.get, [i]),
        () => t.names(f.get, [i]),
        () => t.rxOnly(f.get, [i]),
        () => t.readings(f.get, [i]),
        () => t.identities(f.get, [i]),
      ]) {
        f.requests.clear();
        f.drop = (_) => true;
        await call();
        expect(f.requests, hasLength(1));
      }
      f.drop = null;
    });

    test('منافذ من جدول المصنّع وجدول ONU بتخطيط EPON (لا جدول ONT): يُقرأ EPON، وحالة منافذه من جدول المصنّع', () async {
      final f = _FakeOlt((o) => o.startsWith('$_e.12.') ? _noObject(o) : _noInstance(o));
      _scalars(f, pons: 1, ports: 2);
      f.put(_str(HsgqOlt.portNameOid(_p(1)), [...ascii.encode('PON01'), 0]));
      f.put(_str(HsgqOlt.portNameOid(_p(2)), [...ascii.encode('GE01'), 0]));
      f.put(_int(HsgqOlt.portOperOid(_p(1)), 2));
      f.put(_int(HsgqOlt.portOperOid(_p(2)), 2));
      final i = HsgqOlt.onuIndex(1, 1);
      f.put(_int(HsgqOlt.statusOid(i), 1));
      f.put(_str(HsgqOlt.macOid(i), [0x02, 0, 0, 1, 1, 0]));
      final s = await HsgqOlt.fetchStats(f.get, profile: _profile);
      expect(s.ponPorts.single.label, 'EPON0/1');
      expect(s.ponPorts.single.index, _p(1));
      expect((s.onus.single.label, s.onus.single.mac), ('EPON0/1:1', '02:00:00:01:01:00'));
      expect(s.narrowCounters, isFalse);
      f.put(_int(HsgqOlt.portOperOid(_p(1)), 1));
      final r = (await HsgqOlt.refreshStatus(f.get, s))!;
      expect(r.stats.ponPorts.single.up, isFalse);
      expect(r.stats.onus.single.online, isTrue);
    });
  });

  group('على السلك', () {
    test('🚨 عميل SnmpV2c الحقيقيّ + وكيل UDP: البنية والحالة ونبضة الترفك كلّها GET — لا GETBULK، وعدّاداتٌ من جدول المصنّع', () async {
      final olt = _g08r();
      olt.put(_str('1.3.6.1.2.1.1.1.0', ascii.encode('HSGQ-G08R')));
      // sysObjectID = 1.3.6.1.4.1.50224.3.1.1 (BER)
      olt.put(Varbind(
          oid: '1.3.6.1.2.1.1.2.0',
          rawTag: 0x06,
          rawBytes: Uint8List.fromList([0x2B, 0x06, 0x01, 0x04, 0x01, 0x83, 0x88, 0x30, 0x03, 0x01, 0x01])));
      olt.put(_str('1.3.6.1.2.1.1.5.0', ascii.encode('OLT')));
      olt.put(Varbind(oid: '1.3.6.1.2.1.1.3.0', rawTag: 0x43, rawBytes: _unsigned(360000)));
      final sock = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(sock.close);
      var bulk = 0;
      sock.listen((e) async {
        if (e != RawSocketEvent.read) return;
        final dg = sock.receive();
        if (dg == null) return;
        final req = SnmpWireRequest.parse(Uint8List.fromList(dg.data));
        if (req.pdu != 0xA0) bulk++;
        sock.send(req.reply(await olt.get(req.oids)), dg.address, dg.port);
      });
      final s = await VsolOltApi.fetchStats(
          host: '127.0.0.1', port: sock.port, community: 'public', profile: OltProfile.fromRecord(brand: 'vsol'));
      expect(s.profile.vendor, OltVendor.hsgq, reason: 'السجلّ «vsol» والهويّة الحيّة تحكم');
      expect(s.ponPorts, hasLength(8));
      expect(s.onus, hasLength(8));
      expect(s.onus.where((o) => o.serial != null), hasLength(7));
      expect(s.uptime, const Duration(hours: 1));
      expect(_onu(s, 7, 10).downCause, 'power');

      olt.put(_int(HsgqOlt.statusOid(_o(7, 127)), 0));
      final r = await VsolOltApi.refreshStatus(host: '127.0.0.1', port: sock.port, community: 'public', previous: s);
      expect(_onu(r!.stats, 7, 127).online, isFalse);

      olt.put(_c64(HsgqOlt.portRxOid(_p(9)), 39557471837));
      olt.asked.clear();
      final hot = await VsolOltApi.refreshHotCounters(host: '127.0.0.1', port: sock.port, community: 'public', previous: r.stats);
      expect(hot.uplinks.first.rxBytes, 39557471837);
      expect(hot.rxAt, isNotNull);
      expect(olt.asked.where((o) => o.startsWith(_ifMib)), isEmpty, reason: 'لا عدّادات IF-MIB — لا تُجيب GET على هذا الجهاز');
      final full = await VsolOltApi.refreshCounters(host: '127.0.0.1', port: sock.port, community: 'public', previous: r.stats);
      expect(full.uplinks.first.rxBytes, 39557471837);
      expect(bulk, 0, reason: 'GET وحده');
    });
  });

  group('اللوحة', () {
    late List<Interceptor> oldInterceptors;
    setUpAll(loadAppFonts);
    setUp(() {
      oldInterceptors = List<Interceptor>.of(ApiClient.dio.interceptors);
      ApiClient.dio.interceptors
        ..clear()
        ..add(InterceptorsWrapper(onRequest: (o, h) => h.reject(DioException(requestOptions: o, error: 'offline fixture'))));
    });
    tearDown(() {
      ApiClient.dio.interceptors
        ..clear(keepImplyContentTypeInterceptor: false)
        ..addAll(oldInterceptors);
    });

    VsolOltStats seed() {
      final at = DateTime.now();
      return HsgqOlt.buildStats(
        profile: _profile,
        gpon: true,
        sysDescr: 'HSGQ-G08R · IGD_V1.0.18C_Rel',
        sysName: 'OLT',
        ports: [
          for (var k = 1; k <= 8; k++)
            VsolIfRow(index: _p(k), name: 'PON0$k', up: k == 2, mac: null, speedMbps: 2500, rxBytes: 0, txBytes: 0),
          VsolIfRow(index: _p(9), name: 'GE01', up: true, mac: null, speedMbps: 1000, rxBytes: 0, txBytes: 0),
          VsolIfRow(index: _p(14), name: 'XGE01', up: false, mac: null, speedMbps: 0, rxBytes: 0, txBytes: 0),
        ],
        status: {_o(2, 0): true, _o(2, 3): false},
        serials: {_o(2, 0): 'HWTC0A000200', _o(2, 3): 'HWTC0A000203'},
        downCauses: {_o(2, 3): 'power'},
        lastDowns: {_o(2, 3): at.subtract(const Duration(hours: 3))},
      ).withEponDetails(OltEponDetails(
        readings: {_o(2, 0): const BdcomOnuReading(rxDbm: -30.0, txDbm: 2.16, tempC: 39, voltV: 3.28)},
        readingsAt: at,
        identities: {_o(2, 0): const BdcomOnuReading(vendor: 'HWTC', module: 'HG8546M')},
        macsAt: at,
        chassis: const BdcomChassis(cpuPct: 1),
        chassisAt: at,
      ));
    }

    NetworkDevice device(int id) => NetworkDevice(
          id: id,
          adminId: 'fixture',
          name: 'OLT',
          type: 'other',
          brand: 'hsgq',
          ip: '127.0.0.1',
          port: 161,
          apiPort: 161,
          protocol: 'snmp',
          lastStatus: 'online',
          createdAt: DateTime.utc(2026),
        );

    testWidgets('هاتف ٣٢٠: منافذ GPON، والرقم التسلسليّ للمتّصلة والمفصولة، والضوء، وسبب السقوط', (tester) async {
      tester.view.physicalSize = const Size(320 * 3, 1400 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      const id = 99005041;
      DeviceStatsCache.instance.putRaw(id, seed());
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: AppType.family),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: SingleChildScrollView(child: VsolLivePanel(device: device(id)))),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'لا فيضان على ٣٢٠');
      expect(find.byKey(const ValueKey('GPON0/2:0')), findsOneWidget);
      expect(find.byKey(const ValueKey('GPON0/2:3')), findsOneWidget);
      expect(find.text('SN HWTC0A000200'), findsOneWidget);
      expect(find.text('SN HWTC0A000203'), findsOneWidget, reason: 'رقم المفصولة هويّتها المسجّلة');
      expect(find.textContaining('RX -30.0 dBm'), findsOneWidget);
      expect(find.textContaining('انقطعت الكهرباء عنده'), findsOneWidget);
      expect(find.text('CPU 1%'), findsOneWidget);
      expect(find.textContaining('EPON'), findsNothing, reason: 'أولت GPON لا يُسمّى EPON في أيّ سطر');
      expect(find.descendant(of: find.byKey(const ValueKey('GPON0/2:0')), matching: find.text('▼ تحميل')), findsNothing,
          reason: 'لا عدّادات لكلّ وحدة — لا سطر ترفكٍ كاذب');

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('الحاسبة: جدول المشتركين بالرقم التسلسليّ', (tester) async {
      tester.view.physicalSize = const Size(1260, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const id = 99005042;
      DeviceStatsCache.instance.putRaw(id, seed());
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: AppType.family),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: DesktopScope(child: Scaffold(body: SingleChildScrollView(child: VsolLivePanel(device: device(id))))),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      // الخلايا معزولة الاتّجاه (علامات bidi حول النصّ) — فالبحث بالاحتواء.
      expect(find.textContaining('HWTC0A000200'), findsOneWidget);
      expect(find.textContaining('HWTC0A000203'), findsOneWidget);
      expect(find.textContaining('انقطعت الكهرباء عنده'), findsWidgets);
      expect(find.textContaining('GPON0/2:0'), findsWidgets);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });
  });
}
