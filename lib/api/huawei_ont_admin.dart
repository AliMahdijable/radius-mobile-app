import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'huawei_cli.dart';
import 'huawei_olt.dart';
import 'snmp_client.dart';

// إدارة الـONT على أولت هواوي (١٨ ديسمبر، بكلمة المالك «بدل بشي افتراضي وانشئ شي افتراضي وامسح متروك»):
// تبديل SN · الإضافة (من «أجهزة جديدة تنتظر الإضافة») · الحذف بنسخةٍ احتياطيّة تُرجعه كما كان.
//
// الأساس: `display current-configuration ont 0/S/P ID` يطبع إعداد الـONT أوامرَ جاهزة — سطر الإضافة (SN والملفّان والاسم)، ومنافذها
// (`ont port native-vlan`)، وخدمتها برقمها (`service-port N vlan …`). هذه هي النسخة: الحذف بعدها، والإرجاع بإعادة الأوامر نفسها
// (والاسم العربيّ بالـSNMP — سطر الأوامر يرفضه). ما لا نعرف إعادته من الأسطر يمنع الحذف الآليّ.

/// منفذٌ في الـONT بـVLAN أصليّ (`ont port native-vlan P ID eth N vlan V priority Q`).
@immutable
class HuaweiNativeVlan {
  const HuaweiNativeVlan({required this.eth, required this.vlan, required this.priority});
  final int eth, vlan, priority;

  Map<String, Object> toJson() => {'eth': eth, 'vlan': vlan, 'priority': priority};
  factory HuaweiNativeVlan.fromJson(Map<String, dynamic> j) =>
      HuaweiNativeVlan(eth: j['eth'] as int, vlan: j['vlan'] as int, priority: j['priority'] as int);
}

/// خدمةٌ (service-port) على الصيغة الشائعة: VLAN ‏+ GEM ‏+ user-vlan بتحويل translate وجدولَي سرعة.
@immutable
class HuaweiServicePort {
  const HuaweiServicePort({
    this.index,
    required this.vlan,
    required this.slot,
    required this.port,
    required this.ontId,
    required this.gem,
    required this.userVlan,
    required this.inTable,
    required this.outTable,
  });

  /// `null` = يختاره الجهاز (إضافةٌ جديدة)؛ والإرجاع بالرقم نفسه.
  final int? index;
  final int vlan, slot, port, ontId, gem, userVlan;

  /// جدولا السرعة — `null` = لا جدول (R013 يعرضه «-»: «the system does not limit the traffic rate»)، فلا يُكتب في الأمر.
  final int? inTable, outTable;

  String command({bool withIndex = true}) => 'service-port${withIndex && index != null ? ' $index' : ''} vlan $vlan '
      'gpon 0/$slot/$port ont $ontId gemport $gem multi-service user-vlan $userVlan tag-transform translate'
      '${inTable != null && outTable != null ? ' inbound traffic-table index $inTable outbound traffic-table index $outTable' : ''}';

  /// صفوف `display service-port port 0/S/P ont ID` ⇒ أرقام خدمات هذه الـONT (عمود VPI = رقمها). ‏R013 يطبع «0/0 /0».
  static List<int> tableIndexes(String text, {required int slot, required int port, required int ontId}) => [
        for (final m in RegExp(r'^\s*(\d+)\s+\d+\s+\S+\s+gpon\s+(\d+)\s*/\s*(\d+)\s*/\s*(\d+)\s+(\d+)\s', multiLine: true)
            .allMatches(text))
          if (int.parse(m.group(3)!) == slot && int.parse(m.group(4)!) == port && int.parse(m.group(5)!) == ontId)
            int.parse(m.group(1)!),
      ];

  /// تفاصيل `display service-port N` ⇒ خدمةٌ نعرف إعادتها حرفاً، أو `null`: منفذٌ غير gpon، أو تدفّقٌ غير vlan، أو تحويلٌ غير
  /// translate، أو جدولا سرعةٍ مختلفان (لا نعرف يقيناً أيّهما الداخل) — فتمنع الحذف الآليّ بدل إرجاعٍ مختلف.
  static HuaweiServicePort? fromDetail(String text, {required int index}) {
    String? f(String k) =>
        RegExp('^\\s*${RegExp.escape(k)}\\s*:\\s*(.*?)\\s*\$', multiLine: true).firstMatch(text)?.group(1);
    int? n(String? v) => v == null ? null : int.tryParse(v);
    final fsp = RegExp(r'^(\d+)\s*/\s*(\d+)\s*/\s*(\d+)$').firstMatch(f('F/S/P') ?? '');
    final vlan = n(f('VLAN ID')), ont = n(f('ONT ID')), gem = n(f('GEM port index')), para = n(f('Flow para'));
    if (n(f('Index')) != index || fsp == null || vlan == null || ont == null || gem == null || para == null) return null;
    if ((f('Port type') ?? '').toLowerCase() != 'gpon' || (f('Flow type') ?? '').toLowerCase() != 'vlan') return null;
    if ((f('Tag transform') ?? '').toLowerCase() != 'translate') return null;
    final tx = f('TX'), rx = f('RX');
    final none = tx == '-' && rx == '-';
    final txN = n(tx), rxN = n(rx);
    if (!none && (txN == null || rxN == null || txN != rxN)) return null;
    return HuaweiServicePort(
        index: index,
        vlan: vlan,
        slot: int.parse(fsp.group(2)!),
        port: int.parse(fsp.group(3)!),
        ontId: ont,
        gem: gem,
        userVlan: para,
        inTable: none ? null : txN,
        outTable: none ? null : rxN);
  }

  HuaweiServicePort retarget({required int slot, required int port, required int ontId, int? index}) => HuaweiServicePort(
      index: index,
      vlan: vlan,
      slot: slot,
      port: port,
      ontId: ontId,
      gem: gem,
      userVlan: userVlan,
      inTable: inTable,
      outTable: outTable);

  Map<String, Object?> toJson() => {
        'index': index,
        'vlan': vlan,
        'slot': slot,
        'port': port,
        'ontId': ontId,
        'gem': gem,
        'userVlan': userVlan,
        'in': inTable,
        'out': outTable,
      };

  factory HuaweiServicePort.fromJson(Map<String, dynamic> j) => HuaweiServicePort(
      index: j['index'] as int?,
      vlan: j['vlan'] as int,
      slot: j['slot'] as int,
      port: j['port'] as int,
      ontId: j['ontId'] as int,
      gem: j['gem'] as int,
      userVlan: j['userVlan'] as int,
      inTable: j['in'] as int?,
      outTable: j['out'] as int?);
}

/// إعداد ONT كما يطبعه الجهاز — يكفي لإعادتها.
@immutable
class HuaweiOntConfig {
  const HuaweiOntConfig({
    required this.slot,
    required this.port,
    required this.ontId,
    required this.sn,
    required this.lineProfileId,
    required this.srvProfileId,
    this.desc,
    this.nativeVlans = const [],
    this.servicePorts = const [],
    this.unknown = const [],
  });

  final int slot, port, ontId;

  /// ‏16 رمزاً ستّ‌عشريّاً كبيرة.
  final String sn;
  final int lineProfileId, srvProfileId;

  /// الاسم كما في سطر الإضافة (العربيّ يُعاد بالـSNMP من بايتاته المحفوظة في النسخة).
  final String? desc;
  final List<HuaweiNativeVlan> nativeVlans;
  final List<HuaweiServicePort> servicePorts;

  /// أسطرٌ من الإعداد لا نعرف إعادتها — وجودها يمنع الحذف الآليّ.
  final List<String> unknown;

  bool get restorable => unknown.isEmpty;

  String addCommand() {
    final d = desc;
    final ascii = d != null && d.isNotEmpty && RegExp(r'^[ !#-~]{1,64}$').hasMatch(d);
    return 'ont add $port $ontId sn-auth $sn omci ont-lineprofile-id $lineProfileId ont-srvprofile-id $srvProfileId'
        '${ascii ? ' desc "$d"' : ''}';
  }

  static final _add = RegExp(r'^ont add (\d+) (\d+) sn-auth "?([0-9A-Fa-f]{16})"? omci ont-lineprofile-id (\d+) '
      r'ont-srvprofile-id (\d+)(?: desc "(.*)")?$');
  static final _native = RegExp(r'^ont port native-vlan (\d+) (\d+) eth (\d+) vlan (\d+) priority (\d+)$');
  static final _service = RegExp(r'^service-port (\d+) vlan (\d+) gpon 0/(\d+)/(\d+) ont (\d+) gemport (\d+) multi-service '
      r'user-vlan (\d+) tag-transform translate(?: inbound traffic-table index (\d+) outbound traffic-table index (\d+))?$');

  /// يجمع الأسطر الملتفّة (الجهاز يلفّ عند ٨٠ حرفاً: سطر الأمر يبدأ بمسافة، والملتفّ بلا مسافة) ثمّ يقرأ الأوامر.
  /// `null` = لا سطر إضافةٍ لهذه الـONT (غير موجودة).
  static HuaweiOntConfig? parse(String dump, {required int slot, required int port, required int ontId}) {
    final logical = <String>[];
    for (final raw in dump.replaceAll('\r', '').split('\n')) {
      if (raw.trim().isEmpty) continue;
      final starts = raw.startsWith(' ') || raw.startsWith('#') || raw.startsWith('[') || raw.startsWith('return');
      if (starts || logical.isEmpty) {
        logical.add(raw.trim());
      } else {
        logical[logical.length - 1] = '${logical.last} ${raw.trim()}';
      }
    }
    RegExpMatch? add;
    final natives = <HuaweiNativeVlan>[];
    final services = <HuaweiServicePort>[];
    final unknown = <String>[];
    for (final l0 in logical) {
      final l = l0.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (l.isEmpty || l == '#' || l == 'return' || l.startsWith('[') || l.startsWith('<') || l == 'interface gpon 0/$slot') {
        continue;
      }
      final a = _add.firstMatch(l);
      if (a != null && int.parse(a.group(1)!) == port && int.parse(a.group(2)!) == ontId) {
        add = a;
        continue;
      }
      final n = _native.firstMatch(l);
      if (n != null && int.parse(n.group(1)!) == port && int.parse(n.group(2)!) == ontId) {
        natives.add(HuaweiNativeVlan(
            eth: int.parse(n.group(3)!), vlan: int.parse(n.group(4)!), priority: int.parse(n.group(5)!)));
        continue;
      }
      final s = _service.firstMatch(l);
      if (s != null) {
        services.add(HuaweiServicePort(
          index: int.parse(s.group(1)!),
          vlan: int.parse(s.group(2)!),
          slot: int.parse(s.group(3)!),
          port: int.parse(s.group(4)!),
          ontId: int.parse(s.group(5)!),
          gem: int.parse(s.group(6)!),
          userVlan: int.parse(s.group(7)!),
          inTable: s.group(8) == null ? null : int.parse(s.group(8)!),
          outTable: s.group(9) == null ? null : int.parse(s.group(9)!),
        ));
        continue;
      }
      unknown.add(l);
    }
    final a = add;
    if (a == null) return null;
    return HuaweiOntConfig(
      slot: slot,
      port: port,
      ontId: ontId,
      sn: a.group(3)!.toUpperCase(),
      lineProfileId: int.parse(a.group(4)!),
      srvProfileId: int.parse(a.group(5)!),
      desc: a.group(6),
      nativeVlans: natives,
      servicePorts: services,
      unknown: unknown,
    );
  }

  /// إعداد ONT جديدة على قالب جارتها: الملفّان والمنافذ والخدمة نفسها، بمنفذها ورقمها وSN الجديد، والخدمة برقمٍ يختاره الجهاز.
  HuaweiOntConfig retarget({required int slot, required int port, required int ontId, required String sn, String? desc}) =>
      HuaweiOntConfig(
        slot: slot,
        port: port,
        ontId: ontId,
        sn: sn,
        lineProfileId: lineProfileId,
        srvProfileId: srvProfileId,
        desc: desc,
        nativeVlans: nativeVlans,
        servicePorts: [for (final s in servicePorts) s.retarget(slot: slot, port: port, ontId: ontId)],
      );

  Map<String, Object?> toJson() => {
        'slot': slot,
        'port': port,
        'ontId': ontId,
        'sn': sn,
        'line': lineProfileId,
        'srv': srvProfileId,
        'desc': desc,
        'native': [for (final n in nativeVlans) n.toJson()],
        'services': [for (final s in servicePorts) s.toJson()],
      };

  factory HuaweiOntConfig.fromJson(Map<String, dynamic> j) => HuaweiOntConfig(
        slot: j['slot'] as int,
        port: j['port'] as int,
        ontId: j['ontId'] as int,
        sn: j['sn'] as String,
        lineProfileId: j['line'] as int,
        srvProfileId: j['srv'] as int,
        desc: j['desc'] as String?,
        nativeVlans: [for (final n in (j['native'] as List? ?? const [])) HuaweiNativeVlan.fromJson(n as Map<String, dynamic>)],
        servicePorts: [
          for (final s in (j['services'] as List? ?? const [])) HuaweiServicePort.fromJson(s as Map<String, dynamic>)
        ],
      );
}

/// أوامر الإدارة — كلٌّ في جلسةٍ واحدة ثمّ خروجٌ نظيف.
class HuaweiOntAdmin {
  HuaweiOntAdmin._();

  /// الاختبارات: ما كان سيُرسل بالترتيب (بدل جلسةٍ حقيقيّة)، والإعداد المقروء.
  @visibleForTesting
  static Future<void> Function(List<String> commands)? debugSend;
  @visibleForTesting
  static Future<String> Function(int slot, int port, int ontId)? debugDump;

  /// الاختبارات: بايتات الاسم للنسخة (ستّ‌عشريّاً) بدل قراءة SNMP.
  @visibleForTesting
  static Future<String?> Function(int ontKey)? debugDescHex;

  /// بايتات اسم الـONT كما خُزّنت (ستّ‌عشريّاً، للنسخة) بقراءة SNMP — `null` حين لا تُقرأ.
  static Future<String?> readDescHex(String host, int snmpPort, String community, int ontKey) async {
    final hook = debugDescHex;
    if (hook != null) return hook(ontKey);
    try {
      final v = (await SnmpV2c(host: host, port: snmpPort, community: community)
              .get([HuaweiOlt.colOid(HuaweiOlt.descOid, ontKey)]))
          .first;
      if (v.isAbsent || v.rawTag != 0x04) return null;
      return [for (final b in v.rawBytes) b.toRadixString(16).padLeft(2, '0')].join();
    } catch (_) {
      return null;
    }
  }

  /// SN بصيغة الجهاز (16 رمزاً كبيرة) من «485754430A1B2C3D» أو «HWTC-0A1B2C3D»، أو `null`.
  static String? normalizeSn(String input) {
    final s = input.trim().replaceAll(' ', '');
    if (RegExp(r'^[0-9A-Fa-f]{16}$').hasMatch(s)) return s.toUpperCase();
    final m = RegExp(r'^([A-Za-z0-9]{4})-?([0-9A-Fa-f]{8})$').firstMatch(s);
    if (m != null && RegExp(r'[A-Za-z]').hasMatch(m.group(1)!)) {
      final vendor = m.group(1)!.toUpperCase().codeUnits.map((c) => c.toRadixString(16).padLeft(2, '0')).join();
      return '${vendor.toUpperCase()}${m.group(2)!.toUpperCase()}';
    }
    return null;
  }

  /// «HWTC-0A1B2C3D» للعرض من 16 رمزاً.
  static String snLabel(String sn) {
    if (sn.length != 16) return sn;
    final v = String.fromCharCodes([for (var i = 0; i < 8; i += 2) int.parse(sn.substring(i, i + 2), radix: 16)]);
    return RegExp(r'^[A-Z0-9]{4}$').hasMatch(v) ? '$v-${sn.substring(8)}' : sn;
  }

  /// أصغر رقم ONT حرٍّ على المنفذ (‏0–127)، أو `null` إن امتلأ.
  static int? freeOntId(Iterable<int> used) {
    final u = used.toSet();
    for (var i = 0; i <= 127; i++) {
      if (!u.contains(i)) return i;
    }
    return null;
  }

  static void _check(int slot, int port, int ontId) {
    if (slot < 0 || slot > 99 || port < 0 || port > 99 || ontId < 0 || ontId > 127) {
      throw const HuaweiCliException('رقم المنفذ أو الـONT غير صالح');
    }
  }

  /// الاختبارات: ردّ أوامر العرض بعد النسخة (جدول الخدمات وتفاصيلها) — `null` = لا يُسأل غير النسخة.
  @visibleForTesting
  static Future<String> Function(String command)? debugShow;

  /// الإعداد كما يطبعه الجهاز. `null` = لا ONT بهذا الرقم.
  static Future<HuaweiOntConfig?> readConfig(HuaweiCliTarget t, {required int slot, required int port, required int ontId}) async {
    _check(slot, port, ontId);
    final hook = debugDump;
    if (hook != null) {
      final c = HuaweiOntConfig.parse(await hook(slot, port, ontId), slot: slot, port: port, ontId: ontId);
      final show = debugShow;
      if (c == null || c.servicePorts.isNotEmpty || show == null) return c;
      return _withTablePorts(c, show);
    }
    final cli = await HuaweiCli.open(host: t.host, port: t.port, user: t.user, pass: t.pass);
    try {
      final dump = await cli.run('display current-configuration ont 0/$slot/$port $ontId', timeout: const Duration(seconds: 30));
      final c = HuaweiOntConfig.parse(dump, slot: slot, port: port, ontId: ontId);
      if (c == null || c.servicePorts.isNotEmpty) return c;
      return await _withTablePorts(c, (cmd) => cli.run(cmd, timeout: const Duration(seconds: 30)));
    } finally {
      await cli.close();
    }
  }

  /// 🐛 ٢١ ديسمبر (المالك بصورة: «أوامر … الحذف مجاي تشتغل بالبدالة» — «Failure: This configured object has some service virtual
  /// ports»): على MA5608T **R013** (‏10.11.104.2) إعداد الـONT لا يحمل خدماتها كما في R017 — فكانت النسخة بلا خدمة، والحذف يُرسل
  /// `ont delete` مباشرةً فيرفضه الجهاز، والإضافة على قالب جارٍ «غير مألوف». الخدمات هنا من جدولها ثمّ تفاصيل كلٍّ (التحويل وجدولا
  /// السرعة)؛ وما لا نعرف إعادته حرفاً يُسجَّل «غير مألوف» فيمنع الحذف الآليّ (لا إرجاعٌ مختلف).
  static Future<HuaweiOntConfig> _withTablePorts(HuaweiOntConfig c, Future<String> Function(String command) show) async {
    final String table;
    try {
      table = await show('display service-port port 0/${c.slot}/${c.port} ont ${c.ontId}');
    } on HuaweiCliException catch (e) {
      // لا خدمة لها: «Failure: No service virtual port can be operated» (أو ما يشبهها).
      if (RegExp(r'no service|not exist|no record|there is no', caseSensitive: false).hasMatch(e.message)) return c;
      rethrow;
    }
    final indexes = HuaweiServicePort.tableIndexes(table, slot: c.slot, port: c.port, ontId: c.ontId);
    if (indexes.isEmpty) return c;
    final ports = <HuaweiServicePort>[];
    final unknown = [...c.unknown];
    for (final i in indexes) {
      final p = HuaweiServicePort.fromDetail(await show('display service-port $i'), index: i);
      if (p != null && p.slot == c.slot && p.port == c.port && p.ontId == c.ontId) {
        ports.add(p);
      } else {
        unknown.add('service-port $i');
      }
    }
    return HuaweiOntConfig(
      slot: c.slot,
      port: c.port,
      ontId: c.ontId,
      sn: c.sn,
      lineProfileId: c.lineProfileId,
      srvProfileId: c.srvProfileId,
      desc: c.desc,
      nativeVlans: c.nativeVlans,
      servicePorts: ports,
      unknown: unknown,
    );
  }

  static final _yes = RegExp(r'delete|service|port|release|sure', caseSensitive: false);

  static Future<void> _send(HuaweiCliTarget t, List<String> commands) async {
    for (final c in commands) {
      if (!HuaweiCli.allowed(c)) throw HuaweiCliException('أمرٌ غير مسموح: $c');
    }
    final hook = debugSend;
    if (hook != null) return hook(commands);
    final cli = await HuaweiCli.open(host: t.host, port: t.port, user: t.user, pass: t.pass);
    try {
      for (final c in commands) {
        await cli.run(c, confirm: _yes);
      }
    } finally {
      await cli.close();
    }
  }

  /// أوامر الحذف بالترتيب: خدماتها أوّلاً (الجهاز يرفض حذف ONT لها خدمة) ثمّ الـONT.
  static List<String> deleteCommands(HuaweiOntConfig c) => [
        'config',
        for (final s in c.servicePorts)
          if (s.index != null) 'undo service-port ${s.index}',
        'interface gpon 0/${c.slot}',
        'ont delete ${c.port} ${c.ontId}',
        'quit',
      ];

  /// أوامر الإضافة (أو الإرجاع) بالترتيب: الـONT ⇒ منافذها ⇒ خدمتها (برقمها حين يُحفظ).
  static List<String> addCommands(HuaweiOntConfig c) => [
        'config',
        'interface gpon 0/${c.slot}',
        c.addCommand(),
        for (final n in c.nativeVlans)
          'ont port native-vlan ${c.port} ${c.ontId} eth ${n.eth} vlan ${n.vlan} priority ${n.priority}',
        'quit',
        for (final s in c.servicePorts) s.command(),
      ];

  /// الناقص ليصير الإعداد [actual] كما في [desired]: كلّه إن غابت الـONT، أو منافذها وخدماتها الناقصة إن انقطعت جلسةٌ في منتصفها
  /// (حدث حيّاً ١٨ ديسمبر: الجهاز أغلق الجلسة بعد أربعة منافذ من سبعة). ONT بـSN آخر بالرقم نفسه ⇒ خطأ لا كتابة فوقها.
  @visibleForTesting
  static List<String> missingCommands(HuaweiOntConfig desired, HuaweiOntConfig? actual) {
    if (actual == null) return addCommands(desired);
    if (actual.sn != desired.sn) {
      throw HuaweiCliException('الرقم ${desired.ontId} على المنفذ مشغولٌ بجهازٍ آخر — لا كتابة فوقه');
    }
    final natives = [
      for (final n in desired.nativeVlans)
        if (!actual.nativeVlans.any((a) => a.eth == n.eth && a.vlan == n.vlan && a.priority == n.priority))
          'ont port native-vlan ${desired.port} ${desired.ontId} eth ${n.eth} vlan ${n.vlan} priority ${n.priority}',
    ];
    bool same(HuaweiServicePort a, HuaweiServicePort b) =>
        a.vlan == b.vlan && a.gem == b.gem && a.userVlan == b.userVlan && a.inTable == b.inTable && a.outTable == b.outTable;
    final services = [
      for (final s in desired.servicePorts)
        if (!actual.servicePorts.any((a) => s.index != null ? a.index == s.index && same(a, s) : same(a, s))) s.command(),
    ];
    if (natives.isEmpty && services.isEmpty) return const [];
    return [
      'config',
      if (natives.isNotEmpty) ...['interface gpon 0/${desired.slot}', ...natives, 'quit'],
      ...services,
    ];
  }

  static bool _dropped(HuaweiCliException e) => e.message.contains('أغلق') || e.message.contains('لم يردّ');

  /// يحذف ويتحقّق: يقرأ الإعداد الحاليّ (خدماتٌ أُضيفت بعد النسخة تُحذف معها) ⇒ الحذف ⇒ قراءةٌ تؤكّد الغياب. جلسةٌ انقطعت ⇒ إعادة.
  static Future<void> delete(HuaweiCliTarget t, HuaweiOntConfig c, {int attempts = 3}) async {
    _check(c.slot, c.port, c.ontId);
    if (!c.restorable) {
      throw const HuaweiCliException('في إعداد هذا الجهاز ما لا يُستعاد آليّاً — احذفه من البدالة مباشرةً');
    }
    for (var i = 1;; i++) {
      final now = await readConfig(t, slot: c.slot, port: c.port, ontId: c.ontId);
      if (now == null) return;
      if (now.sn != c.sn) throw const HuaweiCliException('تغيّر الجهاز على هذا الرقم منذ القراءة — لا حذف');
      try {
        await _send(t, deleteCommands(now));
      } on HuaweiCliException catch (e) {
        if (!_dropped(e) || i >= attempts) rethrow;
        await Future<void>.delayed(retryPause);
      }
      if (i >= attempts) break;
    }
    if (await readConfig(t, slot: c.slot, port: c.port, ontId: c.ontId) != null) {
      throw const HuaweiCliException('لم يُحذف الجهاز — أعد المحاولة');
    }
  }

  /// الفاصل قبل إعادة جلسةٍ انقطعت (الاختبارات تُقصّره).
  @visibleForTesting
  static Duration retryPause = const Duration(seconds: 3);

  /// يضيف (أو يُرجع) ويتحقّق: يُرسل الناقص وحده ثمّ يقرأ — وجلسةٌ انقطعت في منتصفها تُكمَل من حيث وقفت.
  static Future<HuaweiOntConfig> add(HuaweiCliTarget t, HuaweiOntConfig c, {int attempts = 3}) async {
    _check(c.slot, c.port, c.ontId);
    if (normalizeSn(c.sn) != c.sn) throw const HuaweiCliException('SN غير صالح');
    for (var i = 1;; i++) {
      final now = await readConfig(t, slot: c.slot, port: c.port, ontId: c.ontId);
      final missing = missingCommands(c, now);
      if (missing.isEmpty) return now!;
      if (i > attempts) break;
      try {
        await _send(t, missing);
      } on HuaweiCliException catch (e) {
        if (!_dropped(e) || i >= attempts) rethrow;
        await Future<void>.delayed(retryPause);
      }
    }
    throw const HuaweiCliException('لم يكتمل إعداد الجهاز — أعد المحاولة');
  }

  /// تبديل جهاز المشترك: الـONT نفسها (ملفّاتها وخدمتها واسمها) بـSN الجهاز الجديد.
  static Future<void> swapSn(HuaweiCliTarget t,
      {required int slot, required int port, required int ontId, required String sn}) async {
    _check(slot, port, ontId);
    final n = normalizeSn(sn);
    if (n == null) throw const HuaweiCliException('SN غير صالح — 16 رمزاً أو بصيغة HWTC-XXXXXXXX');
    await _send(t, ['config', 'interface gpon 0/$slot', 'ont modify $port $ontId sn $n', 'quit']);
  }
}

/// نسخةٌ من ONT حُذفت — تُرجعها كما كانت (الإعداد + بايتات الاسم كما قرأها الـSNMP).
@immutable
class HuaweiOntBackup {
  const HuaweiOntBackup({required this.config, required this.at, this.descHex, this.name, required this.label});
  final HuaweiOntConfig config;
  final DateTime at;

  /// بايتات الاسم كما خُزّنت (العربيّ يُعاد بها بالـSNMP).
  final String? descHex;
  final String? name;
  final String label;

  Map<String, Object?> toJson() =>
      {'config': config.toJson(), 'at': at.toIso8601String(), 'descHex': descHex, 'name': name, 'label': label};

  factory HuaweiOntBackup.fromJson(Map<String, dynamic> j) => HuaweiOntBackup(
        config: HuaweiOntConfig.fromJson(j['config'] as Map<String, dynamic>),
        at: DateTime.parse(j['at'] as String),
        descHex: j['descHex'] as String?,
        name: j['name'] as String?,
        label: j['label'] as String,
      );
}

/// نسخ المحذوفات لكلّ جهاز على الهاتف (آخر ٣٠) — «المحذوفة مؤخّراً» تُرجع منها.
class HuaweiOntBackups {
  HuaweiOntBackups._();
  static const _max = 30;
  static String _key(int deviceId) => 'huawei_ont_backups_v1_$deviceId';

  static Future<List<HuaweiOntBackup>> list(int deviceId) async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_key(deviceId));
    if (raw == null) return const [];
    try {
      return [for (final j in jsonDecode(raw) as List) HuaweiOntBackup.fromJson(j as Map<String, dynamic>)];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _write(int deviceId, List<HuaweiOntBackup> all) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key(deviceId), jsonEncode([for (final b in all.take(_max)) b.toJson()]));
  }

  static Future<void> save(int deviceId, HuaweiOntBackup b) async => _write(deviceId, [b, ...await list(deviceId)]);

  static Future<void> remove(int deviceId, HuaweiOntBackup b) async => _write(deviceId, [
        for (final x in await list(deviceId))
          if (!(x.at == b.at && x.config.sn == b.config.sn)) x,
      ]);
}
