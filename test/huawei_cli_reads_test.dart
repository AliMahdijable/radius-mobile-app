import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/huawei_cli_reads.dart';

// مخرجات `display` حيّة من MA5608T R017 (١٨ ديسمبر، الـONT ‏0/0/1 رقم 3) — الاسم والرقم التسلسليّ والماكات والعناوين وهميّة.
void main() {
  late Map<String, dynamic> fx;
  setUpAll(() {
    fx = jsonDecode(File('test/fixtures/huawei_cli_reads_r017.json').readAsStringSync()) as Map<String, dynamic>;
  });
  String f(String k) => fx[k] as String;

  group('جهاز المشترك', () {
    test('display ont info + version: الحالة والمعالج والذاكرة والحرارة ومدّة الاتّصال والطراز والنسخة', () {
      final d = HuaweiCliParse.device(f('info'), f('version'));
      expect(d.runState, 'online');
      expect(d.isOnline, isTrue);
      expect(d.controlFlag, 'active');
      expect(d.matchState, 'match');
      expect(d.distanceM, 496);
      expect((d.cpuPct, d.memPct, d.tempC), (2, 79, 70));
      expect(d.online, const Duration(hours: 1, minutes: 15, seconds: 19));
      expect(d.lastUp, DateTime.utc(2026, 12, 18, 12, 0, 11), reason: '20:00:11+08:00');
      expect(d.lastDyingGasp, DateTime.utc(2026, 11, 27, 16, 52, 12));
      expect((d.lineProfile, d.serviceProfile), ('Line-VLAN-10', 'SRV-VLAN-10'));
      expect(d.model, 'EchoLife HG8342R', reason: 'من وصف المنتج قبل «GPON/EPON»');
      expect((d.equipmentId, d.ontVersion, d.software), ('342R', '3C3.E', 'V5R019C00S105'));
    });

    test('وصفٌ ملتفّ على ثلاثة أسطر يُجمع، وسطرٌ مزاحٌ فيه «:» لا يصير مفتاحاً', () {
      final p = {for (final e in HuaweiCliParse.pairs(f('version'))) e.key: e.value};
      expect(p['OntProductDescription'], startsWith('EchoLife HG8342R GPON/EPON Terminal (CLASS C+/P X20+/PRODUCT ID:'));
      expect(p.containsKey('X20+/PRODUCT ID'), isFalse);
    });

    test('مدّةٌ ووقتٌ بصيغة الجهاز', () {
      expect(HuaweiCliParse.duration('2 day(s), 0 hour(s), 3 minute(s), 0 second(s)'), const Duration(days: 2, minutes: 3));
      expect(HuaweiCliParse.duration('-'), isNull);
      expect(HuaweiCliParse.time('2026-12-18 19:59:57+08:00'), DateTime.utc(2026, 12, 18, 11, 59, 57));
      expect(HuaweiCliParse.time('-'), isNull);
    });
  });

  group('اتّصال المشترك ومنافذه والأجهزة خلفه', () {
    test('wan-info: PPPoE متّصل، العنوان والبوّابة والـVLAN والـNAT والماك', () {
      final w = HuaweiCliParse.wans(f('wan'));
      expect(w, hasLength(1));
      final x = w.single;
      expect(x.name, '1_INTERNET_R_VID_10');
      expect((x.service, x.connection, x.access), ('Internet', 'IP routed', 'PPPoE'));
      expect(x.connected, isTrue);
      expect((x.ip, x.mask, x.gateway), ('10.20.30.40', '255.255.255.255', '10.20.30.40'));
      expect((x.vlan, x.nat), (10, true));
      expect(x.mac, 'a0b1-c2d3-0001');
    });

    test('port state: منفذ 1 يعمل 100M كامل، والبقيّة مطفأة بلا سرعة', () {
      final p = HuaweiCliParse.lanPorts(f('ports'));
      expect(p.map((e) => e.id), [1, 2, 3, 4]);
      expect((p[0].type, p[0].up, p[0].speedMbps, p[0].duplex), ('FE', true, 100, 'full'));
      expect((p[1].up, p[1].speedMbps, p[1].duplex), (false, null, null));
    });

    test('mac-address ont: الجهاز خلفه على منفذ ETH 1 وVLAN‏ 4095، والماك بالنقطتين', () {
      final m = HuaweiCliParse.macs(f('macs'));
      expect(m, hasLength(1));
      expect((m.single.portType, m.single.portId, m.single.vlan), ('ETH', 1, 4095));
      expect(m.single.colon, 'A0:B1:C2:D3:00:02');
    });

    test('register-info: سجلّ الاتّصال الأحدث أوّلاً بأسبابه', () {
      final h = HuaweiCliParse.history(f('history'));
      expect(h, hasLength(6));
      expect(h.first.up, DateTime.utc(2026, 12, 18, 12, 0, 11));
      expect(h.first.down, isNull, reason: 'متّصلٌ الآن');
      expect(h.map((e) => e.cause).skip(1).toList(), [
        'ONT is deactivated',
        'ONT reset',
        'ONT dying-gasp',
        'ONT dying-gasp',
        'ONT is reset by ONT command',
      ]);
    });
  });

  group('ما يُعدَّل من التفاصيل', () {
    test('ماكات البدالة على المنفذ، ولـONT واحدة بعمود VPI', () {
      final all = HuaweiCliParse.portMacs(f('portmacs'));
      expect(all, hasLength(15));
      final mine = HuaweiCliParse.portMacs(f('portmacs'), ontId: 3);
      expect(mine, hasLength(1));
      final m = mine.single;
      expect((m.mac, m.vlan, m.type, m.servicePort, m.gem), ('a0b1-c2d3-000b', 1, 'dynamic', 46, 1));
      expect(m.colon, 'A0:B1:C2:D3:00:0B');
      expect(HuaweiCliParse.portMacs(f('portmacs'), ontId: 99), isEmpty);
    });

    test('صفّان ملتصقان في سطرٍ واحد (MA5608T R013، تحليلٌ جاء به المالك) يُقرآن كلاهما — والرأس لا يُقرأ صفّاً', () {
      const text = '''
   SRV-P BUNDLE TYPE MAC            MAC TYPE F /S /P   VPI  VCI   VLAN ID
  ----------------------------------------------------------------------
     444     -  gpon cc2d-21cc-8910 dynamic  0 /0 /0   38   2           2     153     -  gpon b40f-3b9f-107f dynamic  0 /0 /0   59   1           1
     206     -  gpon 58d9-d5ea-1538 dynamic  0 /0 /0   0    -           3
  ----------------------------------------------------------------------
  Total: 3''';
      final all = HuaweiCliParse.portMacs(text);
      expect([for (final m in all) (m.ontId, m.colon, m.vlan, m.servicePort)], [
        (38, 'CC:2D:21:CC:89:10', 2, 444),
        (59, 'B4:0F:3B:9F:10:7F', 1, 153),
        (0, '58:D9:D5:EA:15:38', 3, 206),
      ]);
      expect(all.last.gem, isNull, reason: 'VCI «-»');
      expect(HuaweiCliParse.portMacs(text, ontId: 59).single.colon, 'B4:0F:3B:9F:10:7F');
    });

    test('مفتاح كلّ منفذ (Port switch) من جدول الخصائص', () {
      final sw = HuaweiCliParse.portSwitches(f('portattr'));
      expect(sw.keys, [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(sw.values.every((on) => on), isTrue);
      expect(HuaweiCliParse.portSwitches('  3   2       ETH       enable   auto   auto   off    off     2      0'), {2: false});
    });

    test('community الكتابة من «display snmp-agent community write»، وغيابها null', () {
      expect(HuaweiCliParse.writeCommunity(f('wcomm')), 'fixture-w');
      expect(HuaweiCliParse.writeCommunity('  Total communities is 0'), isNull);
    });
  });

  group('حال البدالة', () {
    test('الإنذارات النشطة: ١٧ — كهرباء المشتركين والليف والإشارة، ومدخل كهرباء البدالة نفسها', () {
      final a = HuaweiCliParse.alarms(f('alarms'));
      expect(a, hasLength(17));
      final byKind = <HuaweiAlarmKind, int>{};
      for (final x in a) {
        byKind[x.kind] = (byKind[x.kind] ?? 0) + 1;
      }
      expect(byKind, {
        HuaweiAlarmKind.signal: 1,
        HuaweiAlarmKind.subscriberPower: 13,
        HuaweiAlarmKind.fiber: 2,
        HuaweiAlarmKind.oltPower: 1,
      });
      final first = a.first;
      expect((first.id, first.severity), (298985, 'WARNING'));
      expect(first.at, DateTime.utc(2026, 12, 18, 11, 42, 35), reason: 'رأسٌ ملتفّ عند «+» يُجمع');
      expect(first.ontLabel, 'GPON0/7:4');
      final power = a.firstWhere((x) => x.kind == HuaweiAlarmKind.oltPower);
      expect((power.slot, power.port, power.ontId), (4, null, null));
      expect(power.at, DateTime.utc(2026, 9, 10, 23, 58, 25));
      final fiber = a.firstWhere((x) => x.kind == HuaweiAlarmKind.fiber);
      expect(fiber.ontLabel, 'GPON0/1:13', reason: 'رقم الـONT ملتفٌّ بعد «Equipment ID»');
    });

    test('المراوح: وحدةٌ واحدة طبيعيّة', () {
      final fans = HuaweiCliParse.fans(f('emu'));
      expect(fans, hasLength(1));
      expect((fans.single.name, fans.single.ok), ('H831FCBB', true));
    });

    test('الأجهزة المكتشفة: لا شيء (رسالة «do not exist» فراغٌ لا خطأ)، وواحدٌ بصيغته', () {
      expect(HuaweiCliParse.autofind(f('autofind')), isEmpty);
      final one = HuaweiCliParse.autofind(f('autofind_one'));
      expect(one, hasLength(1));
      expect((one.single.slot, one.single.port, one.single.sn, one.single.equipment), (0, 5, '48575443A1B2C3D4', '342R'));
      expect(one.single.foundAt, DateTime.utc(2026, 12, 18, 13, 5, 44));
    });
  });


  group('جودة الليف (display statistics ont-line-quality)', () {
    test('المنفذ كاملاً بالنصّ الحيّ: ١٧ ONT بعدّاداتها، والدرجات الثلاث', () {
      final q = HuaweiCliParse.lineQuality(f('lq_port'));
      expect(q, hasLength(17));
      final byId = {for (final x in q) x.ontId: x};
      final three = byId[3]!;
      expect((three.lofi, three.delimiter, three.bipUp, three.bipDown, three.hec, three.fecUncorrected),
          (0, 1, 6, 0, 8, 0));
      expect((three.berExp, three.berText, three.grade), (-9, '1E-9', HuaweiFiberGrade.good));
      // ONT 13: ‏1E-4 و٥٤١ انقطاع إطار.
      expect((byId[13]!.lofi, byId[13]!.berExp, byId[13]!.grade), (541, -4, HuaweiFiberGrade.bad));
      expect(byId[9]!.grade, HuaweiFiberGrade.weak, reason: '1E-6');
      final grades = q.map((x) => x.grade).toList();
      expect(grades.where((g) => g == HuaweiFiberGrade.bad).length, 2, reason: 'ONT 11 و13 (1E-4)');
      expect(grades.where((g) => g == HuaweiFiberGrade.weak).length, 1);
    });

    test('الحدود: 1E-8 سليم · 1E-7 و1E-6 ضعيف · 1E-5 فأكثر سيّئ · «0» و«-» سليم · وأحداث الإطار وFEC', () {
      HuaweiLineQuality q(String ber, {int lofi = 0, int dowi = 0, int fecU = 0}) => HuaweiCliParse.lineQuality('''
  Line quality statistic ONTID          : 1
  LOFi alarm count                      : $lofi
  DOWi alarm count                      : $dowi
  Upstream frame FEC uncorrected blocks : $fecU
  Upstream frame bit error rate         : $ber
''').single;
      expect(q('1E-10').grade, HuaweiFiberGrade.good);
      expect(q('1E-8').grade, HuaweiFiberGrade.good);
      expect(q('1E-7').grade, HuaweiFiberGrade.weak);
      expect(q('1E-6').grade, HuaweiFiberGrade.weak);
      expect(q('1E-5').grade, HuaweiFiberGrade.bad);
      expect(q('1E-2').grade, HuaweiFiberGrade.bad);
      expect((q('0').grade, q('0').berText), (HuaweiFiberGrade.good, '0'));
      expect((q('-').grade, q('-').berText), (HuaweiFiberGrade.good, null));
      expect(q('5E-6').berExp, -5, reason: 'التقريب لأقرب أُسّ');
      expect(q('1E-9', lofi: 2).grade, HuaweiFiberGrade.weak);
      expect(q('1E-9', lofi: 10).grade, HuaweiFiberGrade.bad);
      expect(q('1E-9', dowi: 1).grade, HuaweiFiberGrade.weak);
      expect(q('1E-9', fecU: 1).grade, HuaweiFiberGrade.bad);
    });

    test('الترتيب: الأسوأ أوّلاً — الدرجة ثمّ النسبة ثمّ أخطاء BIP', () {
      final q = HuaweiCliParse.lineQuality(f('lq_port'))..sort(HuaweiLineQuality.worseFirst);
      // ‏11 و13 كلاهما 1E-4 ⇒ الأكثر أخطاء BIP أوّلاً (11: ‏١٫٥ مليون)، ثمّ الضعيف 9، والسليم آخراً.
      expect([q[0].ontId, q[1].ontId, q[2].ontId], [11, 13, 9]);
      expect(q.last.grade, HuaweiFiberGrade.good);
    });

    test('الكتلة الأولى بلا إزاحة (المخرجات المقصوصة) تُقرأ كذلك', () {
      final q = HuaweiCliParse.lineQuality('Line quality statistic ONTID          : 3\n'
          '  LOFi alarm count                      : 2\n  Upstream frame bit error rate         : 1E-9\n');
      expect(q.map((x) => (x.ontId, x.lofi, x.berExp)), [(3, 2, -9)]);
    });

    test('منفذٌ بلا ONT: «There is no ONT …» لا كتل', () {
      expect(HuaweiCliParse.lineQuality(f('lq_none')), isEmpty);
    });
  });
}
