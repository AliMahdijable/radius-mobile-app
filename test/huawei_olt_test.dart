import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/bdcom_epon.dart';
import 'package:rad_mysvcs/api/huawei_olt.dart';
import 'package:rad_mysvcs/api/olt_get_tables.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/api/olt_profile.dart';
import 'package:rad_mysvcs/api/snmp_client.dart';
import 'package:rad_mysvcs/api/vsol_olt_api.dart';
import 'package:rad_mysvcs/api/device_identity.dart';
import 'package:rad_mysvcs/models/network_device.dart';

import 'support/fake_snmp_agent.dart';
import 'support/snmp_wire.dart';

/// أولت هواوي MA5608T ‏(R017) كما أجاب حيّاً ١٨ ديسمبر: ‏١٦ منفذ GPON، ‏١٩١ ONT على سبعة منافذ (‏١٥/١٧ · ٢٥/٢٩ · ٢٧/٢٨ ·
/// ٣١/٣٧ · ٣٢/٣٣ · ٢٤/٢٨ · ١٧/١٩)، والقيم الخام كما هي. الأرقام التسلسليّة والأوصاف **مزيّفة** («مشترك N …») — لا بيانات
/// مشتركين في المستودع.

Varbind _int(String oid, int v) {
  final out = <int>[];
  var x = v;
  while (true) {
    out.insert(0, x & 0xff);
    final sign = x & 0x80;
    x >>= 8;
    if ((x == 0 && sign == 0) || (x == -1 && sign != 0)) break;
  }
  return Varbind(oid: oid, rawTag: 0x02, rawBytes: Uint8List.fromList(out));
}

Varbind _str(String oid, List<int> bytes) => Varbind(oid: oid, rawTag: 0x04, rawBytes: Uint8List.fromList(bytes));
Varbind _absent(String oid) => Varbind(oid: oid, rawTag: 0x81, rawBytes: Uint8List(0));

List<int> _hex(String h) => [for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)];

/// أولتٌ وهميّ من التثبيتة: يعدّ طلبات GET والمسح، ويُجيب الغائب «غير موجود».
class _FakeOlt {
  _FakeOlt(this.fx);

  final Map<String, dynamic> fx;
  final Map<String, Varbind> extra = {};
  int gets = 0;
  final walks = <String>[];
  final getOids = <List<String>>[];
  bool failWalk = false;

  Map<String, Varbind> _all() {
    final m = <String, Varbind>{};
    void ints(String key, String base) {
      (fx[key] as Map<String, dynamic>).forEach((k, v) => m['$base.$k'] = _int('$base.$k', v as int));
    }

    ints('run', HuaweiOlt.runOid);
    ints('distance', HuaweiOlt.distanceOid);
    ints('cause', HuaweiOlt.lastDownCauseOid);
    ints('rx', HuaweiOlt.rxOid);
    ints('tx', HuaweiOlt.txOid);
    ints('temp', HuaweiOlt.tempOid);
    ints('volt', HuaweiOlt.voltOid);
    ints('oltrx', HuaweiOlt.oltRxOid);
    (fx['downtime'] as Map<String, dynamic>).forEach((k, v) =>
        m['${HuaweiOlt.lastDownTimeOid}.$k'] = _str('${HuaweiOlt.lastDownTimeOid}.$k', _hex(v as String)));
    (fx['sn'] as Map<String, dynamic>).forEach((k, v) => m['${HuaweiOlt.snOid}.$k'] = _str('${HuaweiOlt.snOid}.$k', _hex(v as String)));
    (fx['desc'] as Map<String, dynamic>)
        .forEach((k, v) => m['${HuaweiOlt.descOid}.$k'] = _str('${HuaweiOlt.descOid}.$k', utf8.encode(v as String)));
    (fx['equip'] as Map<String, dynamic>)
        .forEach((k, v) => m['${HuaweiOlt.equipOid}.$k'] = _str('${HuaweiOlt.equipOid}.$k', ascii.encode(v as String)));
    (fx['ifName'] as Map<String, dynamic>)
        .forEach((k, v) => m['${HuaweiOlt.ifNameOid}.$k'] = _str('${HuaweiOlt.ifNameOid}.$k', ascii.encode(v as String)));
    ints('ifOper', HuaweiOlt.ifOperOid);
    (fx['boards'] as Map<String, dynamic>).forEach((k, v) {
      final o = '${HuaweiOlt.boardOid}.$k';
      if (v is int) {
        m[o] = _int(o, v);
      } else if (k.startsWith('7.')) {
        m[o] = _str(o, ascii.encode(v as String));
      }
    });
    (fx['frame'] as Map<String, dynamic>).forEach((k, v) {
      if (v is int) m['1.3.6.1.4.1.2011.2.6.7.1.1.1.1.$k'] = _int('1.3.6.1.4.1.2011.2.6.7.1.1.1.1.$k', v);
    });
    (fx['ponddm'] as Map<String, dynamic>).forEach((k, v) => m['${HuaweiOlt.ponDdmOid}.$k'] = _int('${HuaweiOlt.ponDdmOid}.$k', v as int));
    ints('ifHigh', HuaweiOlt.ifHighSpeedOid);
    m.addAll(extra);
    return m;
  }

  static int _cmp(String a, String b) {
    final x = a.split('.').map(int.parse).toList(), y = b.split('.').map(int.parse).toList();
    for (var i = 0; i < x.length && i < y.length; i++) {
      if (x[i] != y[i]) return x[i].compareTo(y[i]);
    }
    return x.length.compareTo(y.length);
  }

  Future<List<Varbind>> get(List<String> oids) async {
    gets++;
    getOids.add(oids);
    final m = _all();
    return [for (final o in oids) m[o] ?? _absent(o)];
  }

  Future<List<Varbind>> walk(String base) async {
    walks.add(base);
    if (failWalk) throw SnmpException('timeout');
    final m = _all();
    final keys = m.keys.where((k) => k.startsWith('$base.')).toList()..sort(_cmp);
    return [for (final k in keys) m[k]!];
  }
}

void main() {
  late Map<String, dynamic> fx;
  setUpAll(() {
    fx = jsonDecode(File('test/fixtures/huawei_ma5608t_r017.json').readAsStringSync()) as Map<String, dynamic>;
  });

  const descr = 'Huawei Integrated Access Software';
  const oid = '1.3.6.1.4.1.2011.2.248';

  group('الهويّة', () {
    test('وصف SmartAX مع مؤسّسة هواوي ⇒ أولت هواوي MA5608T، والوصف وحده يكفي', () {
      final p = OltProfile.resolve(OltProfile.unknown, sysObjectId: oid, sysDescr: descr);
      expect(p.vendor, OltVendor.huawei);
      expect(p.model, 'MA5608T');
      expect(p.identified, isTrue);
      expect(p.oltLikely, isTrue);
      expect(p.readsGetTables, isTrue);
      expect(p.readsHuaweiTables, isTrue);
      expect(p.hasOnuCounters, isTrue, reason: 'عدّادات كلّ ONT في جدول المصنّع (4.23.1)');
      expect(p.readsBridgeFdb, isFalse);
      expect(p.label, 'Huawei OLT');
      expect(OltGetTables.of(p), isNotNull);
    });

    test('سويتش هواوي (VRP) ليس أولت: يبقى السجلّ كما هو', () {
      final p = OltProfile.resolve(OltProfile.unknown,
          sysObjectId: '1.3.6.1.4.1.2011.2.23.102', sysDescr: 'Huawei Versatile Routing Platform Software');
      expect(p.vendor, OltVendor.unknown);
    });

    test('السجلّ: «other» بطراز MA5608T أو اسم «Huawei OLT» يفتح لوحة الأولت؛ سويتش هواوي باسمه لا', () {
      expect(OltProfile.fromRecord(brand: 'other', model: 'MA5608T').vendor, OltVendor.huawei);
      expect(OltProfile.fromRecord(brand: 'other', model: 'MA5608T').model, 'MA5608T');
      expect(OltProfile.fromRecord(brand: 'other', model: 'MA5608T').opensOltPanel, isTrue);
      expect(OltProfile.fromRecord(brand: 'other', model: '', name: 'Huawei OLT برج 2').vendor, OltVendor.huawei);
      expect(OltProfile.fromRecord(brand: 'other', model: 'ma5800-x7').model, 'MA5800-X7');
      expect(OltProfile.fromRecord(brand: 'other', model: 'S5700', name: 'Huawei switch').vendor, OltVendor.unknown);
      expect(OltProfile.fromRecord(brand: 'mikrotik', model: 'MA5608T').vendor, OltVendor.unknown);
    });
  });

  group('التحويل', () {
    test('اسم المنفذ والصعود والفهارس', () {
      expect(HuaweiOlt.ponOfName('GPON 0/0/6'), (tech: VsolPonTechnology.gpon, slot: 0, port: 6));
      expect(HuaweiOlt.ponOfName('EPON 0/1/3')?.tech, VsolPonTechnology.epon);
      expect(HuaweiOlt.ponOfName('vlanif1'), isNull);
      expect(HuaweiOlt.uplinkName('ethernet0/2/0'), 'ETH0/2/0');
      expect(HuaweiOlt.uplinkName('meth0'), isNull);
      expect(HuaweiOlt.uplinkName('InLoopBack0'), isNull);
      expect(HuaweiOlt.gponIfIndex(0, 6), 4194305536);
      expect(HuaweiOlt.gponIfIndex(1, 7), 4194313984);
      expect(HuaweiOlt.slotPortOfIfIndex(4194313984), (slot: 1, port: 7));
      expect(HuaweiOlt.slotPortOfIfIndex(234897408), isNull);
      final k = HuaweiOlt.keyOfOid('${HuaweiOlt.runOid}.4194305536.27', HuaweiOlt.runOid)!;
      expect(HuaweiOlt.ponIfIndexOf(k), 4194305536);
      expect(HuaweiOlt.ontIdOf(k), 27);
      expect(HuaweiOlt.colOid(HuaweiOlt.rxOid, k), '${HuaweiOlt.rxOid}.4194305536.27');
      expect(HuaweiOlt.keyOfOid('${HuaweiOlt.runOid}.4194305536', HuaweiOlt.runOid), isNull);
    });

    test('الرقم التسلسليّ كما في الـCLI، وصانعه من أوّل أربعة بايتات', () {
      final vb = _str('x', _hex('48575443A18D189A'));
      expect(HuaweiOlt.serialFrom(vb), '48575443A18D189A');
      expect(HuaweiOlt.vendorFromSerial('48575443A18D189A'), 'HWTC');
      expect(HuaweiOlt.vendorFromSerial('0000000000000000'), isNull);
      expect(HuaweiOlt.serialFrom(_str('x', [1, 2, 3])), isNull);
      expect(HuaweiOlt.serialFrom(_absent('x')), isNull);
    });

    test('الوصف: المقصوص وسط حرفٍ عربيّ لا يُرسم «�»، والافتراضيّ ليس اسماً', () {
      final full = utf8.encode('علي حسين G1-3');
      final cut = full.sublist(0, full.length - 9) + [0xD8];
      expect(HuaweiOlt.descFrom(_str('x', cut)), isNot(contains('\uFFFD')));
      expect(HuaweiOlt.descFrom(_str('x', utf8.encode('ONT_NO_DESCRIPTION'))), isNull);
      expect(HuaweiOlt.descFrom(_str('x', utf8.encode('  '))), isNull);
      expect(HuaweiOlt.descFrom(_str('x', utf8.encode('علي حسين G1-3'))), 'علي حسين G1-3');
    });

    test('الضوء: ٠٫٠١ dBm والجهد mV، و2147483647 لا قراءة', () {
      final r = HuaweiOlt.readingFrom(_int('a', -1844), _int('b', 214), _int('c', 36), _int('d', 3220))!;
      expect(r.rxDbm, -18.44);
      expect(r.txDbm, 2.14);
      expect(r.tempC, 36);
      expect(r.voltV, 3.22);
      const inv = HuaweiOlt.invalid;
      expect(HuaweiOlt.readingFrom(_int('a', inv), _int('b', inv), _int('c', inv), _int('d', inv)), isNull);
      expect(HuaweiOlt.rxFrom(_int('a', -4500)), isNull, reason: '‎-45 dBm ليس ضوءاً معقولاً');
      expect(HuaweiOlt.onlineFrom(_int('s', 1)), isTrue);
      expect(HuaweiOlt.onlineFrom(_int('s', 2)), isFalse);
      expect(HuaweiOlt.onlineFrom(_absent('s')), isNull);
    });
  });

  group('القراءة من الأولت (تثبيتةٌ حيّة)', () {
    late _FakeOlt dev;
    setUp(() => dev = _FakeOlt(fx));
    final profile = OltProfile.resolve(OltProfile.unknown, sysObjectId: oid, sysDescr: descr);

    test('البنية: المنافذ أوّلاً ثمّ الـONT، وأعداد كلّ منفذ كما في الـCLI', () async {
      final partials = <VsolOltStats>[];
      final s = await HuaweiOlt.fetchStats(dev.get, walk: dev.walk, profile: profile, onPartialReady: partials.add);
      expect(partials.first.ponPorts, hasLength(16));
      expect(partials.first.onus, isEmpty);
      expect(partials.last.onus, hasLength(191));
      expect(s.ponPorts, hasLength(16));
      final counts = {for (final p in s.ponPorts) if (p.onuTotal > 0) p.label: '${p.onuOnline}/${p.onuTotal}'};
      expect(counts, {
        'GPON0/1': '15/17',
        'GPON0/2': '25/29',
        'GPON0/3': '27/28',
        'GPON0/4': '31/37',
        'GPON0/5': '32/33',
        'GPON0/6': '24/28',
        'GPON0/7': '17/19',
      });
      expect(s.onus.where((o) => o.online), hasLength(171));
      expect(s.uplinks.map((u) => u.name), ['ETH0/2/0', 'ETH0/2/1', 'ETH0/2/2', 'ETH0/2/3']);
      expect(s.uplinks.first.up, isTrue);
      expect(s.onus.every((o) => o.serial != null && o.serial!.length == 16), isTrue);
      expect(s.onus.every((o) => o.vendor == 'HWTC'), isTrue);
      expect(s.onus.where((o) => o.name == null), hasLength(5), reason: 'خمسٌ «ONT_NO_DESCRIPTION»');
      expect(s.onus.first.label, 'GPON0/1:0');
      expect(s.onus.every((o) => o.technology == VsolPonTechnology.gpon), isTrue);
      expect(dev.gets, 0, reason: 'البنية بالمسح وحده');
      expect(dev.walks.toSet(), containsAll([HuaweiOlt.ifNameOid, HuaweiOlt.runOid, HuaweiOlt.snOid, HuaweiOlt.descOid]));
      expect(dev.walks, isNot(contains(HuaweiOlt.rxOid)), reason: 'الضوء البطيء لا يُمسح مع البنية');
    });

    test('بلا مسحٍ أو بمسحٍ لا يُجيب ⇒ خطأٌ صريح لا لقطةٌ فارغة', () async {
      expect(() => HuaweiOlt.fetchStats(dev.get, walk: null, profile: profile), throwsA(isA<VsolException>()));
      dev.failWalk = true;
      expect(() => HuaweiOlt.fetchStats(dev.get, walk: dev.walk, profile: profile), throwsA(isA<VsolException>()));
    });

    test('الضوء: أعمدة الـONT الواحدة في طلبٍ واحد، والمفصولة لا تُسأل', () async {
      final s = await HuaweiOlt.fetchStats(dev.get, walk: dev.walk, profile: profile);
      final online = [for (final o in s.onus) if (o.online) o.ifIndex];
      final r = await HuaweiOlt.readings(dev.get, online);
      expect(r.length, greaterThanOrEqualTo(170));
      expect(dev.gets, (online.length / 3).ceil());
      for (final req in dev.getOids) {
        final keys = {for (final o in req) o.split('.').sublist(o.split('.').length - 2).join('.')};
        expect(req.length, keys.length * 5, reason: 'أعمدة الـONT الخمسة في الطلب نفسه');
      }
      final withOlt = r.values.where((v) => v.oltRxDbm != null);
      expect(withOlt.length, greaterThan(160), reason: 'استقبال الأولت من كلّ متّصلة');
      expect(withOlt.every((v) => v.oltRxDbm! < -10 && v.oltRxDbm! > -35), isTrue);
      final rx = [for (final v in r.values) v.rxDbm!]..sort();
      expect(rx.first, greaterThanOrEqualTo(-30.5));
      expect(rx.last, lessThanOrEqualTo(-14));
      final offline = [for (final o in s.onus) if (!o.online) o.ifIndex];
      final none = await HuaweiOlt.readings(dev.get, offline);
      expect(none, isEmpty, reason: 'المفصولة 2147483647 في كلّ الأعمدة');
    });

    test('الحالة بالمسح تكشف ONT أُضيفت للتوّ ⇒ unknown فتُعاد البنية', () async {
      final s = await HuaweiOlt.fetchStats(dev.get, walk: dev.walk, profile: profile);
      final same = await HuaweiOlt.refreshStatus(dev.get, s, walk: dev.walk);
      expect(same!.unknown, 0);
      expect(same.stats.onus.where((o) => o.online), hasLength(171));
      const o = '${HuaweiOlt.runOid}.4194305536.120';
      dev.extra[o] = _int(o, 1);
      final grown = await HuaweiOlt.refreshStatus(dev.get, s, walk: dev.walk);
      expect(grown!.unknown, 1);
    });

    test('بلا مسحٍ: الحالة بالـGET للمعروفة وحدها', () async {
      final s = await HuaweiOlt.fetchStats(dev.get, walk: dev.walk, profile: profile);
      dev.gets = 0;
      final r = await HuaweiOlt.refreshStatus(dev.get, s);
      expect(r, isNotNull);
      expect(dev.gets, greaterThan(0));
      expect(r!.stats.onus.where((o) => o.online), hasLength(171));
    });

    test('الأوصاف والطراز والاستقبال وحده عبر واجهة القرّاء المشتركة', () async {
      final s = await HuaweiOlt.fetchStats(dev.get, walk: dev.walk, profile: profile);
      final g = OltGetTables.of(profile)!;
      final ids = s.onus.take(20).map((o) => o.ifIndex).toList();
      final names = await g.names(dev.get, ids);
      expect(names!.values.every((n) => n.startsWith('مشترك')), isTrue);
      final idn = await g.identities(dev.get, ids);
      expect(idn.values.map((v) => v.vendor).toSet(), {'HWTC'});
      expect(idn.values.map((v) => v.module).whereType<String>(), isNotEmpty);
      final on = [for (final o in s.onus.where((o) => o.online).take(16)) o.ifIndex];
      final rx = await g.rxOnly(dev.get, on);
      expect(rx, hasLength(16));
      final st = await g.statusOf(dev.get, ids);
      expect(st, hasLength(20));
      expect(await g.chassis(dev.get), isNotNull);
    });
  });

  group('سبب السقوط ولحظته', () {
    late _FakeOlt dev;
    setUp(() => dev = _FakeOlt(fx));
    final profile = OltProfile.resolve(OltProfile.unknown, sysObjectId: oid, sysDescr: descr);

    test('الرمز ← النوع كما طابق الـCLI، وما لم يُطابَق لا يُخمَّن', () {
      expect(HuaweiOlt.downCauseFrom(_int('c', 13)), 'power');
      expect(HuaweiOlt.downCauseFrom(_int('c', 2)), 'fiber');
      expect(HuaweiOlt.downCauseFrom(_int('c', 9)), 'reset');
      expect(HuaweiOlt.downCauseFrom(_int('c', 31)), 'self_reset');
      expect(HuaweiOlt.downCauseFrom(_int('c', 8)), 'deactivated');
      expect(HuaweiOlt.downCauseFrom(_int('c', 10)), 'reregister', reason: 'إعادة تسجيلٍ من الأولت — ثبت حيّاً');
      expect(HuaweiOlt.downCauseFrom(_int('c', -1)), isNull);
      expect(HuaweiOlt.downCauseFrom(_int('c', 7)), isNull);
      expect(HuaweiOlt.downCauseFrom(_absent('c')), isNull);
    });

    test('DateAndTime بفرق التوقيت ⇒ لحظةٌ مطلقة', () {
      final d = HuaweiOlt.dateFrom(_str('t', _hex('07EA0C0D113B0D002B0800')))!;
      expect(d.toUtc(), DateTime.utc(2026, 12, 13, 9, 59, 13));
      expect(HuaweiOlt.dateFrom(_str('t', List.filled(11, 0))), isNull);
      expect(HuaweiOlt.dateFrom(_str('t', [1, 2, 3])), isNull);
    });

    test('البنية تحمل السبب واللحظة: ١٥٤ كهرباء و٢٤ ليف وواحدةٌ أُعيدت من جهازها', () async {
      final s = await HuaweiOlt.fetchStats(dev.get, walk: dev.walk, profile: profile);
      final c = <String, int>{};
      for (final o in s.onus) {
        if (o.downCause != null) c[o.downCause!] = (c[o.downCause!] ?? 0) + 1;
      }
      expect(c, {'power': 154, 'fiber': 24, 'self_reset': 1});
      expect(s.onus.where((o) => o.lastDownAt != null).length, greaterThan(170));
    });

    test('ONT فصلت بين قراءتين ⇒ سببها ولحظتها الجديدان لا القديمان', () async {
      final s = await HuaweiOlt.fetchStats(dev.get, walk: dev.walk, profile: profile);
      final victim = s.onus.firstWhere((o) => o.online && o.downCause == 'power');
      final row = '${HuaweiOlt.ponIfIndexOf(victim.ifIndex)}.${HuaweiOlt.ontIdOf(victim.ifIndex)}';
      dev.extra['${HuaweiOlt.runOid}.$row'] = _int('${HuaweiOlt.runOid}.$row', 2);
      dev.extra['${HuaweiOlt.lastDownCauseOid}.$row'] = _int('${HuaweiOlt.lastDownCauseOid}.$row', 2);
      dev.extra['${HuaweiOlt.lastDownTimeOid}.$row'] =
          _str('${HuaweiOlt.lastDownTimeOid}.$row', _hex('07EA0C12123000002B0800'));
      final r = await HuaweiOlt.refreshStatus(dev.get, s, walk: dev.walk);
      final now = r!.stats.onus.firstWhere((o) => o.ifIndex == victim.ifIndex);
      expect(now.online, isFalse);
      expect(now.downCause, 'fiber');
      expect(now.lastDownAt!.toUtc(), DateTime.utc(2026, 12, 18, 10, 48));
      final other = r.stats.onus.firstWhere((o) => o.ifIndex != victim.ifIndex && o.downCause == 'power');
      expect(other.downCause, 'power', reason: 'غيرها كما هو');
    });

    test('ضوء الخلفيّة يُدمج في GPON هواوي (جدول المصنّع)، ولا يمسّ GPON على VSOL', () async {
      final s = await HuaweiOlt.fetchStats(dev.get, walk: dev.walk, profile: profile);
      final online = [for (final o in s.onus) if (o.online) o.ifIndex];
      final r = await HuaweiOlt.readings(dev.get, online.take(8));
      final merged = s.withEponDetails(OltEponDetails(readings: r, readingsAt: DateTime(2026, 12, 18)));
      expect(merged.onus.where((o) => o.reading?.rxDbm != null), hasLength(r.length));
      const vsol = VsolOltStats(
        profile: OltProfile.vsolDefault,
        onus: [
          VsolOnu(ifIndex: 1, slot: 0, ponPort: 1, onuId: 1, online: true, technology: VsolPonTechnology.gpon),
        ],
      );
      final m2 = vsol.withEponDetails(
          OltEponDetails(readings: const {1: BdcomOnuReading(rxDbm: -20)}, readingsAt: DateTime(2026, 12, 18)));
      expect(m2.onus.single.reading, isNull, reason: 'GPON على VSOL من جدول VSOL وحده كما كان');
    });
  });

  group('صحّة الجهاز: البطاقات والكهرباء ووحدات المنافذ', () {
    test('البطاقات الأربع كما يقول الـCLI، والتحكّم منها المعالج والذاكرة والحرارة، والإطار ١٤٤ واط', () async {
      final dev = _FakeOlt(fx);
      final c = await HuaweiOlt.chassis(dev.get);
      expect(c.boards.map((b) => '${b.slot}:${b.name}'), ['0:H807GPBD', '1:H806GPBD', '2:H801MCUD', '4:H801MPWC']);
      expect(c.boards.every((b) => b.online), isTrue);
      final mcu = c.boards.firstWhere((b) => b.isControl);
      expect(mcu.slot, 2);
      expect(c.cpuPct, 10, reason: 'المعالج لحظةَ التثبيتة');
      expect(c.ramPct, 35, reason: '`display mem 0/2` = 35%');
      expect(c.boxTempC, 35, reason: 'حرارة بطاقة التحكّم لحظة التثبيتة (الـCLI قالها 34–35)');
      expect(c.powerW, 144, reason: '`display power 0` = 144 W');
      final pwr = c.boards.firstWhere((b) => b.isPower);
      expect(pwr.powerW, 3);
      expect(pwr.tempC, isNull, reason: '2147483647 لا حرارة');
      expect(pwr.cpuPct, isNull, reason: '‎-1 لا معالج');
      expect(c.boards.where((b) => b.isPon).map((b) => b.slot), [0, 1]);
    });

    test('وحدة ضوء كلّ منفذ: الإرسال ٠٫٠١ dBm والجهد ٠٫٠١V والتيّار', () async {
      final dev = _FakeOlt(fx);
      final c = await HuaweiOlt.chassis(dev.get);
      expect(c.ponOptics.length, 16);
      final p0 = c.ponOptics[HuaweiOlt.gponIfIndex(0, 0)]!;
      expect(p0.txDbm, 7.15);
      expect(p0.tempC, 34);
      expect(p0.voltV, 3.15);
      expect(p0.biasMa, 39);
      expect(p0.rxDbm, isNull);
    });

    test('أولتٌ لا يكشف جدول البطاقات ⇒ صحّةٌ فارغة لا أصفار', () async {
      Future<List<Varbind>> none(List<String> oids) async => [for (final o in oids) _absent(o)];
      final c = await HuaweiOlt.chassis(none);
      expect(c.isEmpty, isTrue);
    });
  });

  group('كلّ بدالات هواوي في الفحص والتعرّف (١٨ ديسمبر)', () {
    test('طراز كلّ بدالة من رقمها (قائمة HUAWEI-MIB)، بنقطةٍ في أوّله أو بلا', () {
      for (final (oid, model) in [
        ('1.3.6.1.4.1.2011.2.248', 'MA5608T'),
        ('1.3.6.1.4.1.2011.2.133', 'MA5683T'),
        ('1.3.6.1.4.1.2011.2.80.8', 'MA5600T'),
        ('1.3.6.1.4.1.2011.2.317', 'MA5800-X2'),
        ('.1.3.6.1.4.1.2011.2.300', 'MA5800-X7'),
        ('1.3.6.1.4.1.2011.2.330', 'EA5800-X2'),
        ('1.3.6.1.4.1.2011.2.381', 'MA5801-GP16'),
      ]) {
        expect(OltProfile.huaweiModelOfObject(oid), model, reason: oid);
        expect(SnmpIdentity.brandOf(oid, descr), 'huawei', reason: oid);
        expect(SnmpIdentity.modelOf(oid, descr), model, reason: oid);
      }
    });

    test('جهاز هواوي الفرعيّ (MDU: ‏MA5620 · MA5626 · MA5821) بالوصف نفسه ليس بدالة', () {
      for (final mdu in ['1.3.6.1.4.1.2011.2.185', '1.3.6.1.4.1.2011.2.186', '1.3.6.1.4.1.2011.2.262', '.1.3.6.1.4.1.2011.2.296']) {
        expect(OltProfile.isHuaweiOlt(sysObjectId: mdu, sysDescr: descr), isFalse, reason: mdu);
        expect(SnmpIdentity.brandOf(mdu, descr), isNot('huawei'), reason: mdu);
      }
      expect(OltProfile.isHuaweiOlt(sysObjectId: '1.3.6.1.4.1.2011.2.999', sysDescr: descr), isTrue,
          reason: 'رقمٌ جديد بوصف SmartAX ⇒ بدالة (اسمها عامّ)');
      expect(SnmpIdentity.modelOf('1.3.6.1.4.1.2011.2.999', descr), 'Huawei OLT');
    });

    test('الفحص التلقائي: ترحيب SSH ‏«DOPRA» ⇒ هواوي (طريقها SNMP ‏161) لا «يوبيكويتي»', () {
      final g = NetworkDevicesApi.guessDeviceFromPort(22, banner: 'SSH-2.0-DOPRA-1.5');
      expect((g.brand, g.protocol, g.apiPort, g.sure), ('huawei', 'snmp', 161, true));
      expect(NetworkDevicesApi.brandFromBanner('SSH-2.0-HUAWEI-1.5'), isNot('huawei'),
          reason: 'سويتشات VRP تعلن HUAWEI — ليست بدالة');
      expect(NetworkDevicesApi.guessDeviceFromPort(22, banner: 'SSH-2.0-dropbear').brand, 'ubnt');
    });
  });

  group('علامة huawei', () {
    test('السجلّ بعلامة huawei يفتح لوحة الأولت، وطريقها SNMP 161', () {
      final p = OltProfile.fromRecord(brand: 'huawei', model: 'MA5608T');
      expect(p.vendor, OltVendor.huawei);
      expect(p.opensOltPanel, isTrue);
      expect(NetworkDeviceLabels.brands['huawei'], 'Huawei (OLT)');
      expect(NetworkDeviceLabels.autoRoute('huawei'), (protocol: 'snmp', port: 161));
      expect(NetworkDeviceLabels.protocolsFor('huawei'), ['snmp']);
      // اسمٌ يحوي «vsol» على سجلٍّ علامته huawei لا يجعله VSOL.
      expect(OltProfile.fromRecord(brand: 'huawei', model: '', name: 'vsol old').vendor, OltVendor.huawei);
    });

    test('فحص الشبكة: وصف SmartAX ⇒ huawei وطرازها، وسويتش هواوي لا', () {
      expect(SnmpIdentity.brandOf(oid, descr), 'huawei');
      expect(SnmpIdentity.modelOf(oid, descr), 'MA5608T');
      expect(SnmpIdentity.modelOf('1.3.6.1.4.1.2011.2.80', descr), 'MA5600', reason: 'من قائمة HUAWEI-MIB');
      expect(SnmpIdentity.modelOf('1.3.6.1.4.1.2011.2.999', descr), 'Huawei OLT', reason: 'رقمٌ لا نعرفه ⇒ اسمٌ عامّ');
      expect(SnmpIdentity.brandOf('1.3.6.1.4.1.2011.2.23.102', 'Huawei Versatile Routing Platform Software'), isNot('huawei'));
    });
  });

  group('ترفك كلّ مشترك', () {
    test('عدّادات الـONT: رفع = الصاعد (rx) وتحميل = النازل (tx)، ومعدّلٌ لكلّ مشترك بين لقطتين', () async {
      final dev = _FakeOlt(fx);
      const k1 = '4194304256.1';
      void put(int up, int down) {
        dev.extra['${HuaweiOlt.ontStatOid}.3.$k1'] = Varbind(
            oid: '${HuaweiOlt.ontStatOid}.3.$k1', rawTag: 0x46, rawBytes: Uint8List.fromList(_be(up)));
        dev.extra['${HuaweiOlt.ontStatOid}.4.$k1'] = Varbind(
            oid: '${HuaweiOlt.ontStatOid}.4.$k1', rawTag: 0x46, rawBytes: Uint8List.fromList(_be(down)));
      }

      put(8539884142889, 1217507531558);
      final profile = OltProfile.resolve(OltProfile.unknown, sysObjectId: oid, sysDescr: descr);
      expect(profile.hasOnuCounters, isTrue);
      final a = await HuaweiOlt.fetchStats(dev.get, walk: dev.walk, profile: profile, withCounters: true);
      final o1 = a.onus.firstWhere((o) => o.label == 'GPON0/1:1');
      expect((o1.rxBytes, o1.txBytes), (8539884142889, 1217507531558));
      // بعد ١٠ ثوانٍ (القيم الحيّة المقيسة): ‎+414718 صاعد · ‎+413172 نازل
      put(8539884557607, 1217507944730);
      final c = await HuaweiOlt.ontCounters(dev.walk);
      final t0 = DateTime(2026, 12, 18, 15);
      final before = a.copyWith(rxAt: t0, txAt: t0);
      final after = a.copyWith(
        rxAt: t0.add(const Duration(seconds: 10)),
        txAt: t0.add(const Duration(seconds: 10)),
        onus: [for (final o in a.onus) c![o.ifIndex] == null ? o : o.withBytes(c[o.ifIndex]!.up, c[o.ifIndex]!.down)],
      );
      final r = VsolTraffic.between(before, after, const Duration(seconds: 10))['GPON0/1:1']!;
      expect(r.rxBps!.round(), (414718 * 8 / 10).round(), reason: 'رفع المشترك ≈ ‏٣٣٢ كيلوبت');
      expect(r.txBps!.round(), (413172 * 8 / 10).round(), reason: 'تحميله ≈ ‏٣٣٠ كيلوبت');
    });

    test('عدّادات ONT لم تُجب ⇒ «—» لا «0 bps» كاذبة (لا تُنقل من اللقطة السابقة)، وما أجاب يُقرأ', () async {
      final dev = _FakeOlt(fx);
      const k1 = '4194304256.1';
      void put(int up, int down) {
        dev.extra['${HuaweiOlt.ontStatOid}.3.$k1'] = Varbind(
            oid: '${HuaweiOlt.ontStatOid}.3.$k1', rawTag: 0x46, rawBytes: Uint8List.fromList(_be(up)));
        dev.extra['${HuaweiOlt.ontStatOid}.4.$k1'] = Varbind(
            oid: '${HuaweiOlt.ontStatOid}.4.$k1', rawTag: 0x46, rawBytes: Uint8List.fromList(_be(down)));
      }

      put(8539884142889, 1217507531558);
      final profile = OltProfile.resolve(OltProfile.unknown, sysObjectId: oid, sysDescr: descr);
      final prev = await HuaweiOlt.fetchStats(dev.get, walk: dev.walk, profile: profile, withCounters: true);
      put(8539884557607, 1217507944730);
      // عدّادات المنافذ (‏IF-MIB ‏٦٤ بت) تُجيب ⇒ لقطةٌ سريعة جديدة بختمٍ جديد — كالجهاز الحيّ.
      for (final i in [for (final p in prev.ponPorts) p.index, for (final u in prev.uplinks) u.index]) {
        for (final (col, v) in [('6', 900000000 + i), ('10', 700000000 + i)]) {
          final o = '1.3.6.1.2.1.31.1.1.1.$col.$i';
          dev.extra[o] = Varbind(oid: o, rawTag: 0x46, rawBytes: Uint8List.fromList(_be(v)));
        }
      }
      final agent = FakeSnmpAgent(dev._all());
      var lose = true;
      final server = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((e) async {
        if (e != RawSocketEvent.read) return;
        final dg = server.receive();
        if (dg == null) return;
        final q = SnmpWireRequest.parse(dg.data);
        if (lose && q.oids.any((o) => o.startsWith('${HuaweiOlt.ontStatOid}.'))) return; // جدول الـONT لا يردّ
        final vbs =
            q.bulk ? await agent.getBulkColumns(q.oids, maxRepetitions: q.maxRepetitions) : agent.getSync(q.oids);
        server.send(q.reply(vbs), dg.address, dg.port);
      });
      Future<VsolOltStats> refresh() => VsolOltApi.refreshCounters(
          host: '127.0.0.1', port: server.port, community: 'public', previous: prev,
          timeout: const Duration(milliseconds: 300));

      final lost = await refresh();
      expect(lost.rxAt, isNotNull, reason: 'عدّادات المنافذ قُرئت — فالسؤال عن الـONT وحدها');
      expect(lost.narrowCounters, isFalse);
      final r = VsolTraffic.between(prev, lost, const Duration(seconds: 10))['GPON0/1:1']!;
      expect((r.rxBps, r.txBps), (null, null), reason: 'بايتاتٌ منقولة من السابقة كانت تُحسب 0 bps');

      lose = false;
      final ok = await refresh();
      final o1 = ok.onus.firstWhere((o) => o.label == 'GPON0/1:1');
      expect((o1.rxBytes, o1.txBytes), (8539884557607, 1217507944730));
      final other = ok.onus.firstWhere((o) => o.label != 'GPON0/1:1');
      expect((other.rxBytes, other.txBytes), (0, 0), reason: 'ONT بلا صفّ عدّادات ⇒ «—» لا صفرٌ محسوب');
    });
  });

  group('أولتٌ مشغول عبر UDP (٢٠ ديسمبر: «قراءةٌ ناقصة: لم يُجب الأولت بحالة الـONT»)', () {
    tearDown(SnmpV2c.debugResetSerial);

    test('دفعةٌ من عمود الحالة لم تُجب ⇒ تُعاد من حيث وقف المسح ولا تسقط القراءة الكاملة', () async {
      final dev = _FakeOlt(fx);
      dev.extra['1.3.6.1.2.1.1.1.0'] = _str('1.3.6.1.2.1.1.1.0', ascii.encode(descr));
      dev.extra['1.3.6.1.2.1.1.2.0'] =
          Varbind(oid: '1.3.6.1.2.1.1.2.0', rawTag: 0x06, rawBytes: Uint8List.fromList(_berOid(oid)));
      dev.extra['1.3.6.1.9.9.9.0'] = _int('1.3.6.1.9.9.9.0', 0); // آخر الشجرة: كلّ مسحٍ ينتهي عند حدّ عموده
      final agent = FakeSnmpAgent(dev._all());
      var dropped = 0;
      final server = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((e) async {
        if (e != RawSocketEvent.read) return;
        final dg = server.receive();
        if (dg == null) return;
        final q = SnmpWireRequest.parse(dg.data);
        // أوّل دفعةٍ من عمود الحالة لا تُجاب — وكيلٌ مشغول تعثّر ثانية.
        if (q.bulk && q.oids.first.startsWith(HuaweiOlt.runOid) && dropped == 0) {
          dropped++;
          return;
        }
        final vbs =
            q.bulk ? await agent.getBulkColumns(q.oids, maxRepetitions: q.maxRepetitions) : agent.getSync(q.oids);
        server.send(q.reply(vbs), dg.address, dg.port);
      });

      final s = await VsolOltApi.fetchStats(
          host: '127.0.0.1', port: server.port, community: 'public', timeout: const Duration(milliseconds: 300));
      expect(dropped, 1, reason: 'الدفعة سقطت فعلاً');
      final ref = await HuaweiOlt.fetchStats(dev.get,
          walk: dev.walk, profile: OltProfile.resolve(OltProfile.unknown, sysObjectId: oid, sysDescr: descr));
      expect(s.onus, isNotEmpty);
      expect(s.onus.length, ref.onus.length, reason: 'كلّ الوحدات — لا «قراءةٌ ناقصة»');
      expect(s.onus.where((o) => o.online).length, ref.onus.where((o) => o.online).length);
      expect(SnmpV2c.isSerial('127.0.0.1', server.port), isTrue, reason: 'هواوي بالدور من أوّل قراءة');
    });

    test('عدّادات الـONT: دفعةٌ لم تُجب تُعاد — بايتات المشترك تُقرأ لا «—»', () async {
      final dev = _FakeOlt(fx);
      const k1 = '4194304256.1';
      dev.extra['${HuaweiOlt.ontStatOid}.3.$k1'] =
          Varbind(oid: '${HuaweiOlt.ontStatOid}.3.$k1', rawTag: 0x46, rawBytes: Uint8List.fromList(_be(8539884557607)));
      dev.extra['${HuaweiOlt.ontStatOid}.4.$k1'] =
          Varbind(oid: '${HuaweiOlt.ontStatOid}.4.$k1', rawTag: 0x46, rawBytes: Uint8List.fromList(_be(1217507944730)));
      dev.extra['1.3.6.1.9.9.9.0'] = _int('1.3.6.1.9.9.9.0', 0);
      final prev = await HuaweiOlt.fetchStats(dev.get,
          walk: dev.walk, profile: OltProfile.resolve(OltProfile.unknown, sysObjectId: oid, sysDescr: descr));
      final agent = FakeSnmpAgent(dev._all());
      var dropped = 0;
      final server = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((e) async {
        if (e != RawSocketEvent.read) return;
        final dg = server.receive();
        if (dg == null) return;
        final q = SnmpWireRequest.parse(dg.data);
        if (q.bulk && q.oids.first.startsWith('${HuaweiOlt.ontStatOid}.3') && dropped == 0) {
          dropped++;
          return;
        }
        final vbs =
            q.bulk ? await agent.getBulkColumns(q.oids, maxRepetitions: q.maxRepetitions) : agent.getSync(q.oids);
        server.send(q.reply(vbs), dg.address, dg.port);
      });
      final c = await VsolOltApi.refreshCounters(
          host: '127.0.0.1', port: server.port, community: 'public', previous: prev,
          timeout: const Duration(milliseconds: 300));
      expect(dropped, 1);
      final o1 = c.onus.firstWhere((o) => o.label == 'GPON0/1:1');
      expect((o1.rxBytes, o1.txBytes), (8539884557607, 1217507944730));
    });
  });
}

/// قيمة OID بترميز BER (sysObjectID كما يردّه الجهاز).
List<int> _berOid(String dotted) {
  final p = dotted.split('.').map(int.parse).toList();
  final out = <int>[p[0] * 40 + p[1]];
  for (final v0 in p.skip(2)) {
    final chunk = <int>[v0 & 0x7f];
    var v = v0 >> 7;
    while (v > 0) {
      chunk.insert(0, (v & 0x7f) | 0x80);
      v >>= 7;
    }
    out.addAll(chunk);
  }
  return out;
}

List<int> _be(int v) {
  final out = <int>[];
  var x = v;
  do {
    out.insert(0, x & 0xff);
    x >>= 8;
  } while (x > 0);
  return out;
}
