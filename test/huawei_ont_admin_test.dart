import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/huawei_cli.dart';
import 'package:rad_mysvcs/api/huawei_ont_admin.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// إدارة الـONT على هواوي (١٨ ديسمبر): النسخة من `display current-configuration ont` (مخرجاتٌ حيّة من MA5608T R017 — SN والاسم
/// وهميّان)، وأوامر الحذف والإضافة والإرجاع وتبديل SN، والقائمة البيضاء.
void main() {
  late String dump;
  setUpAll(() {
    final fx = jsonDecode(File('test/fixtures/huawei_cli_reads_r017.json').readAsStringSync()) as Map<String, dynamic>;
    dump = fx['ontconfig'] as String;
  });
  const t = HuaweiCliTarget(host: 'h', user: 'u', pass: 'p');

  group('النسخة من إعداد الجهاز', () {
    test('سطر الإضافة الملتفّ يُجمع: SN والملفّان والاسم (بمسافة بدايته)، والمنافذ السبعة، والخدمة برقمها', () {
      final c = HuaweiOntConfig.parse(dump, slot: 0, port: 2, ontId: 2)!;
      expect((c.sn, c.lineProfileId, c.srvProfileId), ('4857544300000002', 100, 100));
      expect(c.desc, ' مشترك تجريبي B1-2');
      expect(c.nativeVlans.map((n) => (n.eth, n.vlan, n.priority)).toList(),
          [for (var e = 2; e <= 8; e++) (e, e, 0)]);
      final s = c.servicePorts.single;
      expect((s.index, s.vlan, s.slot, s.port, s.ontId, s.gem, s.userVlan, s.inTable, s.outTable),
          (24, 1, 0, 2, 2, 1, 10, 10, 10));
      expect(c.unknown, isEmpty);
      expect(c.restorable, isTrue);
    });

    test('رقم ONT آخر ⇒ لا نسخة، وسطرٌ لا نعرفه ⇒ لا حذف آليّ', () {
      expect(HuaweiOntConfig.parse(dump, slot: 0, port: 2, ontId: 3), isNull);
      final odd = '$dump\n ont wan-config 2 2 ip-index 1 profile-id 3\n';
      final c = HuaweiOntConfig.parse(odd, slot: 0, port: 2, ontId: 2)!;
      expect(c.restorable, isFalse);
      expect(c.unknown, ['ont wan-config 2 2 ip-index 1 profile-id 3']);
    });

    test('ذهابٌ وإياب بالـJSON بلا فقد', () {
      final c = HuaweiOntConfig.parse(dump, slot: 0, port: 2, ontId: 2)!;
      final b = HuaweiOntBackup(config: c, at: DateTime.utc(2026, 12, 18), descHex: 'aa', name: 'x', label: 'GPON0/2:2');
      final back = HuaweiOntBackup.fromJson(jsonDecode(jsonEncode(b.toJson())) as Map<String, dynamic>);
      expect(jsonEncode(back.toJson()), jsonEncode(b.toJson()));
    });
  });

  group('الأوامر', () {
    test('الحذف: الخدمة أوّلاً في الإعداد ثمّ الـONT في واجهة منفذها — وكلٌّ في القائمة البيضاء', () {
      final c = HuaweiOntConfig.parse(dump, slot: 0, port: 2, ontId: 2)!;
      final cmds = HuaweiOntAdmin.deleteCommands(c);
      expect(cmds, ['config', 'undo service-port 24', 'interface gpon 0/0', 'ont delete 2 2', 'quit']);
      expect(cmds.every(HuaweiCli.allowed), isTrue);
    });

    test('الإرجاع: الأوامر نفسها بالرقم نفسه — والاسم العربيّ خارج سطر الإضافة (بالـSNMP)', () {
      final c = HuaweiOntConfig.parse(dump, slot: 0, port: 2, ontId: 2)!;
      final cmds = HuaweiOntAdmin.addCommands(c);
      expect(cmds.first, 'config');
      expect(cmds[2], 'ont add 2 2 sn-auth 4857544300000002 omci ont-lineprofile-id 100 ont-srvprofile-id 100');
      expect(cmds.where((x) => x.startsWith('ont port native-vlan')), hasLength(7));
      expect(cmds.last,
          'service-port 24 vlan 1 gpon 0/0/2 ont 2 gemport 1 multi-service user-vlan 10 tag-transform translate inbound '
          'traffic-table index 10 outbound traffic-table index 10');
      expect(cmds.every(HuaweiCli.allowed), isTrue, reason: cmds.where((x) => !HuaweiCli.allowed(x)).join(' | '));
    });

    test('إضافةٌ جديدة على قالب جارتها: منفذها ورقمها وSN الجديد، والخدمة برقمٍ يختاره الجهاز، والاسم الإنجليزيّ في السطر', () {
      final tpl = HuaweiOntConfig.parse(dump, slot: 0, port: 2, ontId: 2)!;
      final c = tpl.retarget(slot: 0, port: 5, ontId: 34, sn: '48575443A1B2C3D4', desc: 'New Sub B9-9');
      final cmds = HuaweiOntAdmin.addCommands(c);
      expect(cmds[2],
          'ont add 5 34 sn-auth 48575443A1B2C3D4 omci ont-lineprofile-id 100 ont-srvprofile-id 100 desc "New Sub B9-9"');
      expect(cmds.last, startsWith('service-port vlan 1 gpon 0/0/5 ont 34 gemport 1 '));
      expect(cmds.every(HuaweiCli.allowed), isTrue);
    });

    test('تبديل SN: صيغ الإدخال الشائعة ⇒ 16 رمزاً، وغيرها يُرفض قبل أيّ اتّصال', () async {
      expect(HuaweiOntAdmin.normalizeSn('485754430a1b2c3d'), '485754430A1B2C3D');
      expect(HuaweiOntAdmin.normalizeSn('HWTC-0A1B2C3D'), '485754430A1B2C3D');
      expect(HuaweiOntAdmin.normalizeSn('hwtc0a1b2c3d'), '485754430A1B2C3D');
      expect(HuaweiOntAdmin.normalizeSn('12345'), isNull);
      expect(HuaweiOntAdmin.snLabel('485754430A1B2C3D'), 'HWTC-0A1B2C3D');
      final sent = <List<String>>[];
      HuaweiOntAdmin.debugSend = (c) async => sent.add(c);
      addTearDown(() => HuaweiOntAdmin.debugSend = null);
      await HuaweiOntAdmin.swapSn(t, slot: 0, port: 2, ontId: 4, sn: 'HWTC-FFFFFF01');
      expect(sent.single, ['config', 'interface gpon 0/0', 'ont modify 2 4 sn 48575443FFFFFF01', 'quit']);
      await expectLater(HuaweiOntAdmin.swapSn(t, slot: 0, port: 2, ontId: 4, sn: 'nope'), throwsA(isA<HuaweiCliException>()));
      expect(sent, hasLength(1));
    });

    test('القائمة البيضاء: لا «ont delete P all» ولا SN بصيغةٍ أخرى ولا خدمةٌ بغير الصيغة الشائعة', () {
      for (final bad in [
        'ont delete 2 all',
        'ont delete 2',
        'ont modify 2 4 sn HWTC-0A1B2C3D',
        'ont add 2 sn-auth 4857544300000002 omci ont-lineprofile-id 100 ont-srvprofile-id 100',
        'undo service-port all',
        'undo service-port port 0/0/2',
        'service-port vlan 1 gpon 0/0/2 ont 2 gemport 1 multi-service user-vlan 10 tag-transform transparent',
      ]) {
        expect(HuaweiCli.allowed(bad), isFalse, reason: bad);
      }
    });

    test('حذف إعدادٍ فيه ما لا يُستعاد يُرفض قبل أيّ اتّصال', () async {
      final sent = <List<String>>[];
      HuaweiOntAdmin.debugSend = (c) async => sent.add(c);
      addTearDown(() => HuaweiOntAdmin.debugSend = null);
      final c = HuaweiOntConfig.parse('$dump\n ont ipconfig 2 2 dhcp vlan 10\n', slot: 0, port: 2, ontId: 2)!;
      await expectLater(HuaweiOntAdmin.delete(t, c), throwsA(isA<HuaweiCliException>()));
      expect(sent, isEmpty);
    });

    test('أصغر رقمٍ حرّ على المنفذ', () {
      expect(HuaweiOntAdmin.freeOntId([0, 1, 2, 4]), 3);
      expect(HuaweiOntAdmin.freeOntId([]), 0);
      expect(HuaweiOntAdmin.freeOntId([for (var i = 0; i < 128; i++) i]), isNull);
    });
  });

  group('تكملة ما انقطع (حيّاً: الجهاز أغلق الجلسة بعد أربعة منافذ من سبعة)', () {
    late _Sim sim;
    setUp(() {
      sim = _Sim();
      HuaweiOntAdmin.debugDump = (slot, port, ont) async => sim.dump(slot, port, ont);
      HuaweiOntAdmin.debugSend = sim.send;
      HuaweiOntAdmin.retryPause = Duration.zero;
    });
    tearDown(() {
      HuaweiOntAdmin.debugDump = null;
      HuaweiOntAdmin.debugSend = null;
      HuaweiOntAdmin.retryPause = const Duration(seconds: 3);
    });

    test('الناقص وحده: المنافذ الباقية والخدمة — وSN آخر بالرقم نفسه يُرفض', () {
      final want = HuaweiOntConfig.parse(dump, slot: 0, port: 2, ontId: 2)!;
      expect(HuaweiOntAdmin.missingCommands(want, null), HuaweiOntAdmin.addCommands(want));
      final partial = HuaweiOntConfig(
          slot: 0, port: 2, ontId: 2, sn: want.sn, lineProfileId: 100, srvProfileId: 100,
          nativeVlans: want.nativeVlans.take(4).toList());
      expect(HuaweiOntAdmin.missingCommands(want, partial), [
        'config',
        'interface gpon 0/0',
        for (var e = 6; e <= 8; e++) 'ont port native-vlan 2 2 eth $e vlan $e priority 0',
        'quit',
        want.servicePorts.single.command(),
      ]);
      expect(HuaweiOntAdmin.missingCommands(want, want), isEmpty);
      const other = HuaweiOntConfig(
          slot: 0, port: 2, ontId: 2, sn: '48575443AAAAAAAA', lineProfileId: 100, srvProfileId: 100);
      expect(() => HuaweiOntAdmin.missingCommands(want, other), throwsA(isA<HuaweiCliException>()));
    });

    test('إضافةٌ انقطعت جلستها بعد أربعة منافذ: تُكمَل من حيث وقفت ثمّ تُطابَق', () async {
      final want = HuaweiOntConfig.parse(dump, slot: 0, port: 2, ontId: 2)!;
      sim.dropAfter = 7; // config · interface · ont add · ٤ منافذ ⇒ ينقطع
      final got = await HuaweiOntAdmin.add(t, want);
      expect(HuaweiOntAdmin.missingCommands(want, got), isEmpty);
      expect(got.nativeVlans, hasLength(7));
      expect(got.servicePorts.single.index, 24, reason: 'الإرجاع برقم الخدمة نفسه');
      expect(sim.sends, 2);
      expect(sim.log.where((c) => c.startsWith('ont add')), hasLength(1), reason: 'لا إضافة مكرّرة');
    });

    test('الحذف: الخدمات أوّلاً ثمّ الـONT، وانقطاعٌ في منتصفه يُكمَل، وجهازٌ تبدّل منذ القراءة لا يُحذف', () async {
      final want = HuaweiOntConfig.parse(dump, slot: 0, port: 2, ontId: 2)!;
      await HuaweiOntAdmin.add(t, want);
      sim.log.clear();
      sim.dropAfter = 2; // config · undo service-port ⇒ ينقطع قبل «ont delete»
      await HuaweiOntAdmin.delete(t, want);
      expect(sim.dump(0, 2, 2), isNot(contains('ont add')));
      expect(sim.log, containsAllInOrder(['undo service-port 24', 'ont delete 2 2']));
      await HuaweiOntAdmin.add(t, want);
      final swapped = want.retarget(slot: 0, port: 2, ontId: 2, sn: '48575443BBBBBBBB');
      await expectLater(HuaweiOntAdmin.delete(t, swapped), throwsA(isA<HuaweiCliException>()));
      expect(sim.dump(0, 2, 2), contains('ont add'));
    });
  });

  group('MA5608T R013 (٢١ ديسمبر — المالك: «أوامر … الحذف مجاي تشتغل بالبدالة»): الخدمات في جدولها لا في إعداد الـONT', () {
    const sp206 = HuaweiServicePort(index: 206, vlan: 3, slot: 0, port: 0, ontId: 0, gem: 3, userVlan: 3, inTable: 7, outTable: 7);
    const sp211 = HuaweiServicePort(index: 211, vlan: 2, slot: 0, port: 0, ontId: 0, gem: 3, userVlan: 2, inTable: null, outTable: null);
    // كما طبعه الجهاز حيّاً (0/0/0 رقم 0) — بلا الملاحظات.
    const table = '''  Switch-Oriented Flow List
  -----------------------------------------------------------------------------
   INDEX VLAN VLAN     PORT F/ S/ P VPI  VCI   FLOW  FLOW       RX   TX   STATE
         ID   ATTR     TYPE                    TYPE  PARA
  -----------------------------------------------------------------------------
     206    3 common   gpon 0/0 /0  0    3     vlan  3          7    7    up
     211    2 common   gpon 0/0 /0  0    3     vlan  2          -    -    up
  -----------------------------------------------------------------------------
   Total : 2  (Up/Down :    2/0)''';

    test('الجدول ⇒ أرقام خدمات الـONT وحدها، والتفاصيل ⇒ الخدمة كما هي («-» = لا جدول سرعة)', () {
      expect(HuaweiServicePort.tableIndexes(table, slot: 0, port: 0, ontId: 0), [206, 211]);
      expect(HuaweiServicePort.tableIndexes(table, slot: 0, port: 0, ontId: 1), isEmpty);
      final a = HuaweiServicePort.fromDetail(r013Detail(sp206), index: 206)!;
      expect((a.vlan, a.port, a.ontId, a.gem, a.userVlan, a.inTable, a.outTable), (3, 0, 0, 3, 3, 7, 7));
      final b = HuaweiServicePort.fromDetail(r013Detail(sp211), index: 211)!;
      expect((b.inTable, b.outTable), (null, null));
      expect(b.command(),
          'service-port 211 vlan 2 gpon 0/0/0 ont 0 gemport 3 multi-service user-vlan 2 tag-transform translate');
      expect(HuaweiCli.allowed(b.command()), isTrue, reason: 'بلا جدول سرعة — مسموح');
      expect(HuaweiCli.allowed(a.command()), isTrue);
      // ما لا نعرف إعادته حرفاً ⇒ null (يمنع الحذف الآليّ)
      expect(HuaweiServicePort.fromDetail(r013Detail(sp206, tag: 'transparent'), index: 206), isNull);
      expect(HuaweiServicePort.fromDetail(r013Detail(sp206, tx: '7', rx: '8'), index: 206), isNull, reason: 'جدولان مختلفان');
      expect(HuaweiServicePort.fromDetail(r013Detail(sp206), index: 999), isNull, reason: 'رقمٌ غير المطلوب');
      // نسخة الحذف على الهاتف: خدمةٌ بلا جدول تُحفظ وتُقرأ كما هي
      const c = HuaweiOntConfig(
          slot: 0, port: 0, ontId: 0, sn: '48575443A0B1C2D3', lineProfileId: 3, srvProfileId: 3, servicePorts: [sp206, sp211]);
      final backup = HuaweiOntBackup(config: c, at: DateTime.utc(2026, 12, 21), label: 'GPON0/0:0');
      final again = HuaweiOntBackup.fromJson(jsonDecode(jsonEncode(backup.toJson())) as Map<String, dynamic>);
      expect(again.config.servicePorts.map((x) => (x.index, x.inTable, x.outTable)), [(206, 7, 7), (211, null, null)]);
    });

    late _Sim sim;
    setUp(() {
      sim = _Sim()..r013 = true;
      sim.ont = const HuaweiOntConfig(
          slot: 0, port: 0, ontId: 0, sn: '48575443A0B1C2D3', lineProfileId: 3, srvProfileId: 3, servicePorts: [sp206, sp211]);
      HuaweiOntAdmin.debugDump = (slot, port, ont) async => sim.dump(slot, port, ont);
      HuaweiOntAdmin.debugSend = sim.send;
      HuaweiOntAdmin.debugShow = sim.show;
      HuaweiOntAdmin.retryPause = Duration.zero;
    });
    tearDown(() {
      HuaweiOntAdmin.debugDump = null;
      HuaweiOntAdmin.debugSend = null;
      HuaweiOntAdmin.debugShow = null;
      HuaweiOntAdmin.retryPause = const Duration(seconds: 3);
    });

    test('شاهد: بالنسخة وحدها (كما كان) لا خدمة ⇒ الحذف يُرسل «ont delete» مباشرةً والجهاز يرفضه', () async {
      HuaweiOntAdmin.debugShow = null;
      final c = (await HuaweiOntAdmin.readConfig(t, slot: 0, port: 0, ontId: 0))!;
      expect(c.servicePorts, isEmpty);
      await expectLater(HuaweiOntAdmin.delete(t, c), throwsA(isA<HuaweiCliException>()));
      expect(sim.ont, isNotNull);
    });

    test('النسخة تقرأ الخدمتين من جدولهما ⇒ الحذف: الخدمتان ثمّ الـONT ⇒ الإرجاع كما كان حرفاً', () async {
      final c = (await HuaweiOntAdmin.readConfig(t, slot: 0, port: 0, ontId: 0))!;
      expect(c.servicePorts.map((x) => x.index), [206, 211]);
      expect(c.restorable, isTrue);
      expect(sim.log, containsAllInOrder(['display service-port port 0/0/0 ont 0', 'display service-port 206', 'display service-port 211']));
      sim.log.clear();
      await HuaweiOntAdmin.delete(t, c);
      expect(sim.ont, isNull);
      expect(sim.log, containsAllInOrder(['undo service-port 206', 'undo service-port 211', 'ont delete 0 0']));
      final back = await HuaweiOntAdmin.add(t, c);
      expect(HuaweiOntAdmin.missingCommands(c, back), isEmpty);
      expect(back.servicePorts.map((x) => (x.index, x.inTable)), [(206, 7), (211, null)], reason: 'بالرقم نفسه، و211 بلا جدول');
    });

    test('خدمةٌ بتحويلٍ لا نعرفه ⇒ «غير مألوف»: لا حذف آليّ ولا أمر يُرسل', () async {
      HuaweiOntAdmin.debugShow = (cmd) async {
        if (cmd == 'display service-port 211') return r013Detail(sp211, tag: 'transparent');
        return sim.show(cmd);
      };
      final c = (await HuaweiOntAdmin.readConfig(t, slot: 0, port: 0, ontId: 0))!;
      expect(c.restorable, isFalse);
      expect(c.unknown, ['service-port 211']);
      sim.log.clear();
      await expectLater(HuaweiOntAdmin.delete(t, c), throwsA(isA<HuaweiCliException>()));
      expect(sim.log.where((x) => !x.startsWith('display')), isEmpty);
      expect(sim.ont, isNotNull);
    });

    test('رقم خدمةٍ تبدّل صاحبه بين الجدول والتفاصيل (ONT أخرى) ⇒ «غير مألوف» لا خدمةٌ لغيرها', () async {
      HuaweiOntAdmin.debugShow = (cmd) async {
        if (cmd == 'display service-port 211') {
          return r013Detail(const HuaweiServicePort(
              index: 211, vlan: 2, slot: 0, port: 0, ontId: 5, gem: 3, userVlan: 2, inTable: null, outTable: null));
        }
        return sim.show(cmd);
      };
      final c = (await HuaweiOntAdmin.readConfig(t, slot: 0, port: 0, ontId: 0))!;
      expect(c.servicePorts.map((x) => x.index), [206]);
      expect(c.unknown, ['service-port 211']);
      expect(c.restorable, isFalse);
    });

    test('جهازٌ بلا خدمة («No service virtual port») ليس خطأً — والإضافة على قالب جارٍ تأخذ خدماته من جدوله', () async {
      final tpl = (await HuaweiOntAdmin.readConfig(t, slot: 0, port: 0, ontId: 0))!;
      final fresh = tpl.retarget(slot: 0, port: 0, ontId: 5, sn: '48575443A0B1C2D9');
      expect(HuaweiOntAdmin.addCommands(fresh).where((x) => x.startsWith('service-port')),
          ['service-port vlan 3 gpon 0/0/0 ont 5 gemport 3 multi-service user-vlan 3 tag-transform translate inbound traffic-table index 7 outbound traffic-table index 7',
           'service-port vlan 2 gpon 0/0/0 ont 5 gemport 3 multi-service user-vlan 2 tag-transform translate']);
      sim.ont = const HuaweiOntConfig(slot: 0, port: 0, ontId: 9, sn: '48575443A0B1C2D8', lineProfileId: 3, srvProfileId: 3);
      final bare = (await HuaweiOntAdmin.readConfig(t, slot: 0, port: 0, ontId: 9))!;
      expect(bare.servicePorts, isEmpty);
      expect(bare.restorable, isTrue);
    });
  });

  test('نسخ المحذوفات على الهاتف: الأحدث أوّلاً، والإرجاع يحذف نسخته', () async {
    SharedPreferences.setMockInitialValues({});
    final c = HuaweiOntConfig.parse(dump, slot: 0, port: 2, ontId: 2)!;
    final a = HuaweiOntBackup(config: c, at: DateTime.utc(2026, 12, 18, 10), label: 'GPON0/2:2', name: 'أ');
    final b = HuaweiOntBackup(config: c.retarget(slot: 0, port: 2, ontId: 9, sn: '4857544300000009'),
        at: DateTime.utc(2026, 12, 18, 11), label: 'GPON0/2:9', name: 'ب');
    await HuaweiOntBackups.save(7, a);
    await HuaweiOntBackups.save(7, b);
    expect((await HuaweiOntBackups.list(7)).map((x) => x.label), ['GPON0/2:9', 'GPON0/2:2']);
    await HuaweiOntBackups.remove(7, b);
    expect((await HuaweiOntBackups.list(7)).map((x) => x.label), ['GPON0/2:2']);
    expect(await HuaweiOntBackups.list(8), isEmpty);
  });
}

/// إعداد بدالةٍ في الذاكرة يطبّق الأوامر نفسها ويطبعها كما يطبعها الجهاز — و[dropAfter] يقطع الجلسة الأولى بعد عددٍ من الأوامر.
class _Sim {
  HuaweiOntConfig? ont;
  int? dropAfter;

  /// MA5608T R013 (٢١ ديسمبر حيّاً): إعداد الـONT بلا خدماتها — هي في جدولها ([show]).
  bool r013 = false;
  int sends = 0;
  final log = <String>[];
  int _nextIndex = 300;

  Future<void> send(List<String> commands) async {
    sends++;
    var n = 0;
    for (final c in commands) {
      if (dropAfter != null && n >= dropAfter!) {
        dropAfter = null;
        throw const HuaweiCliException('أغلق الجهاز الجلسة');
      }
      n++;
      log.add(c);
      _apply(c);
    }
  }

  void _apply(String c) {
    final add = RegExp(r'^ont add (\d+) (\d+) sn-auth (\S+) omci ont-lineprofile-id (\d+) ont-srvprofile-id (\d+)').firstMatch(c);
    if (add != null) {
      ont = HuaweiOntConfig(
          slot: 0,
          port: int.parse(add.group(1)!),
          ontId: int.parse(add.group(2)!),
          sn: add.group(3)!,
          lineProfileId: int.parse(add.group(4)!),
          srvProfileId: int.parse(add.group(5)!));
      return;
    }
    final o = ont;
    if (o == null) return;
    final nv = RegExp(r'^ont port native-vlan \d+ \d+ eth (\d+) vlan (\d+) priority (\d+)$').firstMatch(c);
    if (nv != null) {
      ont = _with(o, natives: [
        ...o.nativeVlans,
        HuaweiNativeVlan(eth: int.parse(nv.group(1)!), vlan: int.parse(nv.group(2)!), priority: int.parse(nv.group(3)!)),
      ]);
      return;
    }
    final sp = RegExp(r'^service-port(?: (\d+))? vlan (\d+) gpon 0/(\d+)/(\d+) ont (\d+) gemport (\d+) multi-service user-vlan (\d+) '
            r'tag-transform translate(?: inbound traffic-table index (\d+) outbound traffic-table index (\d+))?$')
        .firstMatch(c);
    if (sp != null) {
      ont = _with(o, services: [
        ...o.servicePorts,
        HuaweiServicePort(
            index: sp.group(1) != null ? int.parse(sp.group(1)!) : _nextIndex++,
            vlan: int.parse(sp.group(2)!),
            slot: int.parse(sp.group(3)!),
            port: int.parse(sp.group(4)!),
            ontId: int.parse(sp.group(5)!),
            gem: int.parse(sp.group(6)!),
            userVlan: int.parse(sp.group(7)!),
            inTable: sp.group(8) == null ? null : int.parse(sp.group(8)!),
            outTable: sp.group(9) == null ? null : int.parse(sp.group(9)!)),
      ]);
      return;
    }
    final undo = RegExp(r'^undo service-port (\d+)$').firstMatch(c);
    if (undo != null) {
      ont = _with(o, services: [for (final s in o.servicePorts) if (s.index != int.parse(undo.group(1)!)) s]);
      return;
    }
    if (RegExp(r'^ont delete \d+ \d+$').hasMatch(c)) {
      if (o.servicePorts.isNotEmpty) throw const HuaweiCliException('Failure: The ONT has service virtual ports');
      ont = null;
    }
  }

  HuaweiOntConfig _with(HuaweiOntConfig o, {List<HuaweiNativeVlan>? natives, List<HuaweiServicePort>? services}) =>
      HuaweiOntConfig(
          slot: o.slot,
          port: o.port,
          ontId: o.ontId,
          sn: o.sn,
          lineProfileId: o.lineProfileId,
          srvProfileId: o.srvProfileId,
          desc: o.desc,
          nativeVlans: natives ?? o.nativeVlans,
          servicePorts: services ?? o.servicePorts);

  /// كما يطبعه `display current-configuration ont` (بلا لفّ).
  String dump(int slot, int port, int ontId) {
    final o = ont;
    if (o == null || o.port != port || o.ontId != ontId) return '[MA5600V800R017: 5610]\n#\nreturn';
    return [
      '[MA5600V800R017: 5610]',
      '#',
      '[gpon]',
      '  <gpon-0/$slot>',
      ' interface gpon 0/$slot',
      ' ont add $port $ontId sn-auth "${o.sn}" omci ont-lineprofile-id ${o.lineProfileId} ont-srvprofile-id ${o.srvProfileId}',
      for (final n in o.nativeVlans) ' ont port native-vlan $port $ontId eth ${n.eth} vlan ${n.vlan} priority ${n.priority}',
      '#',
      if (!r013) ...[
        '[bbs-config]',
        '  <bbs-config>',
        for (final s in o.servicePorts) ' ${s.command()}',
      ],
      '#',
      'return',
    ].join('\n');
  }

  /// R013: `display service-port port 0/S/P ont ID` (جدولها) و`display service-port N` (تفاصيلها) — بصيغة الجهاز حيّاً.
  Future<String> show(String cmd) async {
    log.add(cmd);
    final o = ont;
    final t = RegExp(r'^display service-port port 0/(\d+)/(\d+) ont (\d+)$').firstMatch(cmd);
    if (t != null) {
      final mine = o == null || o.port != int.parse(t.group(2)!) || o.ontId != int.parse(t.group(3)!) ? const <HuaweiServicePort>[] : o.servicePorts;
      if (mine.isEmpty) throw const HuaweiCliException('Failure: No service virtual port can be operated');
      String tb(int? v) => v == null ? '-' : '$v';
      return [
        '  Switch-Oriented Flow List',
        '  -----------------------------------------------------------------------------',
        '   INDEX VLAN VLAN     PORT F/ S/ P VPI  VCI   FLOW  FLOW       RX   TX   STATE',
        '         ID   ATTR     TYPE                    TYPE  PARA',
        '  -----------------------------------------------------------------------------',
        for (final x in mine)
          '     ${x.index}    ${x.vlan} common   gpon 0/${x.slot} /${x.port}  ${x.ontId}    ${x.gem}     vlan  ${x.userVlan}          ${tb(x.outTable)}    ${tb(x.inTable)}    up',
        '  -----------------------------------------------------------------------------',
        '   Total : ${mine.length}  (Up/Down :    ${mine.length}/0)',
      ].join('\n');
    }
    final d = RegExp(r'^display service-port (\d+)$').firstMatch(cmd);
    if (d == null) throw const HuaweiCliException('% Unknown command');
    final x = o?.servicePorts.where((s) => s.index == int.parse(d.group(1)!)).firstOrNull;
    if (x == null) throw const HuaweiCliException('Failure: The service virtual port does not exist');
    return r013Detail(x);
  }
}

/// تفاصيل خدمةٍ كما يطبعها R013 (‏`display service-port N`، حيّاً ٢١ ديسمبر).
String r013Detail(HuaweiServicePort x, {String tag = 'translate', String? tx, String? rx}) => [
      '  -------------------------------------------------------------',
      '  Index               : ${x.index}',
      '  VLAN ID             : ${x.vlan}',
      '  VLAN attr           : common',
      '  Port type           : gpon',
      '  F/S/P               : 0/${x.slot}/${x.port}',
      '  ONT ID              : ${x.ontId}',
      '  GEM port index      : ${x.gem}',
      '  Flow type           : vlan',
      '  Flow para           : ${x.userVlan}',
      '  TX                  : ${tx ?? x.inTable ?? '-'}',
      '  Inbound table name  : ${x.inTable == null ? '-' : 'ip-traffic-table_${x.inTable}'}',
      '  RX                  : ${rx ?? x.outTable ?? '-'}',
      '  Outbound table name : ${x.outTable == null ? '-' : 'ip-traffic-table_${x.outTable}'}',
      '  Admin status        : enable',
      '  State               : up',
      '  Max MAC count       : 1023',
      '  Tag transform       : $tag',
      '  Description         : ',
      '  -------------------------------------------------------------',
    ].join('\n');
