import 'package:flutter/foundation.dart';

import 'bridge_fdb.dart';
import 'huawei_cli.dart';
import 'huawei_olt.dart';

// قراءات سطر أوامر أولت هواوي — أوامر `display` وحدها (١٨ ديسمبر، مثبتة حيّاً على MA5608T R017):
// تفاصيل مشترك (اتّصاله، منافذ راوتره، الأجهزة خلفه، جهازه، سجلّ اتّصاله) وحال البدالة (الإنذارات، المراوح، الأجهزة الجديدة).
// ⚠️ بعد «?» ينفّذ الجهاز الجزء المكتوب عند الإدخال — فلا يُرسل هنا إلّا أمر عرضٍ كامل.

/// اتّصال WAN على جهاز المشترك (`display ont wan-info`).
@immutable
class HuaweiWan {
  const HuaweiWan({
    required this.name,
    this.service,
    this.connection,
    this.status,
    this.access,
    this.ip,
    this.mask,
    this.gateway,
    this.vlan,
    this.nat,
    this.mac,
  });

  final String name;

  /// Internet · TR069 · VOIP …
  final String? service;

  /// IP routed · Bridged …
  final String? connection;

  /// Connected · Disconnected · Connecting …
  final String? status;

  /// PPPoE · DHCP · Static.
  final String? access;
  final String? ip, mask, gateway, mac;
  final int? vlan;
  final bool? nat;

  bool get connected => status?.toLowerCase() == 'connected';
}

/// منفذ LAN في جهاز المشترك (`display ont port state … eth-port all`).
@immutable
class HuaweiLanPort {
  const HuaweiLanPort({required this.id, required this.type, required this.up, this.speedMbps, this.duplex});
  final int id;

  /// FE · GE.
  final String type;
  final bool up;
  final int? speedMbps;
  final String? duplex;
}

/// جهازٌ خلف الـONT (`display mac-address ont`).
@immutable
class HuaweiMacEntry {
  const HuaweiMacEntry({required this.mac, required this.portType, this.portId, this.vlan});

  /// بصيغة الجهاز `aabb-ccdd-eeff`.
  final String mac;
  final String portType;
  final int? portId;
  final int? vlan;

  /// `AA:BB:CC:DD:EE:FF`.
  String get colon {
    final h = mac.replaceAll('-', '').toUpperCase();
    if (h.length != 12) return mac;
    return [for (var i = 0; i < 12; i += 2) h.substring(i, i + 2)].join(':');
  }
}

/// ماكٌ في جدول البدالة نفسها لهذه الـONT (`display mac-address port 0/S/P`، عمود VPI = رقم الـONT) — ما يُمسح بـ«مسح الماك».
/// لـONT راوتر (PPPoE على الجهاز) هو ماك جهة الإنترنت فيه؛ ولـONT جسر هو ماك راوتر المشترك خلفه.
@immutable
class HuaweiOltMac {
  const HuaweiOltMac({required this.mac, required this.vlan, required this.ontId, this.type, this.servicePort, this.gem});

  /// بصيغة الجهاز `aabb-ccdd-eeff`.
  final String mac;
  final int vlan;
  final int ontId;

  /// dynamic · static.
  final String? type;
  final int? servicePort, gem;

  String get colon {
    final h = mac.replaceAll('-', '').toUpperCase();
    if (h.length != 12) return mac;
    return [for (var i = 0; i < 12; i += 2) h.substring(i, i + 2)].join(':');
  }
}

/// سطرٌ من سجلّ اتّصال الـONT (`display ont register-info`) — الأحدث أوّلاً.
@immutable
class HuaweiRegisterEntry {
  const HuaweiRegisterEntry({this.up, this.down, this.cause});
  final DateTime? up, down;
  final String? cause;
}

/// درجة ليف المشترك من نسبة الخطأ الصاعد وأحداثه.
enum HuaweiFiberGrade { good, weak, bad }

/// جودة ليف مشترك (`display statistics ont-line-quality P [ID]`): عدّاداتٌ تراكميّة ونسبة خطأٍ يقدّرها المنفذ.
///
/// حيّاً (١٨ ديسمبر، MA5608T R017، ١٩٠ ONT): ‏1E-8 فأقلّ ١٤٦ (سليم) · ‏1E-7 و1E-6 ستّةٌ وعشرون · ‏1E-5 حتى 1E-2 ثمانية عشر —
/// وأسوؤها ملايين أخطاء BIP؛ وخمسةٌ بانقطاع إطار (LOFi) أحدها ٥٤١ مرّة. ‏FEC صفرٌ في كلّها (مطفأ).
@immutable
class HuaweiLineQuality {
  const HuaweiLineQuality({
    required this.ontId,
    this.lofi,
    this.dowi,
    this.delimiter,
    this.bipUp,
    this.bipDown,
    this.fecCorrected,
    this.fecUncorrected,
    this.hec,
    this.berExp,
    this.berZero = false,
  });

  final int ontId;
  final int? lofi, dowi, delimiter, bipUp, bipDown, fecCorrected, fecUncorrected, hec;

  /// أُسّ نسبة الخطأ الصاعد: «1E-8» ⇒ ‎-8؛ `null` حين لا تُقدَّر («-»).
  final int? berExp;

  /// «0»: لا خطأ يُقاس.
  final bool berZero;

  /// «1E-8» · «0» · `null`.
  String? get berText => berZero ? '0' : (berExp == null ? null : '1E$berExp');

  /// سيّئ: ‎1E-5 فأكثر أو FEC غير مصحَّح أو انقطاع إطارٍ ١٠ مرّاتٍ فأكثر · ضعيف: ‎1E-7 و1E-6 أو انقطاعٌ أو انحراف نافذة · سليم: ما سواه.
  HuaweiFiberGrade get grade {
    final e = berExp;
    if (!berZero && e != null && e >= -5) return HuaweiFiberGrade.bad;
    if ((fecUncorrected ?? 0) > 0 || (lofi ?? 0) >= 10) return HuaweiFiberGrade.bad;
    if (!berZero && e != null && e >= -7) return HuaweiFiberGrade.weak;
    if ((lofi ?? 0) > 0 || (dowi ?? 0) > 0) return HuaweiFiberGrade.weak;
    return HuaweiFiberGrade.good;
  }

  /// للترتيب: الأسوأ أوّلاً (الدرجة، ثمّ النسبة، ثمّ أخطاء BIP).
  static int worseFirst(HuaweiLineQuality a, HuaweiLineQuality b) {
    final g = b.grade.index.compareTo(a.grade.index);
    if (g != 0) return g;
    final e = (b.berZero ? -99 : b.berExp ?? -99).compareTo(a.berZero ? -99 : a.berExp ?? -99);
    if (e != 0) return e;
    return (b.bipUp ?? 0).compareTo(a.bipUp ?? 0);
  }
}

/// فحص جودة الليف لكلّ مشتركي البدالة بجلسةٍ واحدة (أمرٌ لكلّ منفذ). المفتاح «S/P/ID».
@immutable
class HuaweiFiberScan {
  const HuaweiFiberScan({required this.byOnt, this.failures = const {}, required this.readAt});
  final Map<String, HuaweiLineQuality> byOnt;

  /// «S/P» ← رسالة الجهاز لمنفذٍ تعذّرت قراءته.
  final Map<String, String> failures;
  final DateTime readAt;

  HuaweiLineQuality? of(int slot, int port, int ontId) => byOnt['$slot/$port/$ontId'];
}

/// الأجهزة خلف كلّ ONT من جدول البدالة — مسحٌ لكلّ المنافذ بجلسةٍ واحدة ([HuaweiOltReads.macScan]). المفتاح «S/P/ID».
@immutable
class HuaweiMacScan {
  const HuaweiMacScan({required this.byOnt, this.failures = const {}, required this.readAt, required this.ports});

  /// «S/P/ID» ⇒ ماكات الأجهزة خلفها بصيغة `AA:BB:CC:DD:EE:FF` (مرتّبة، بلا تكرار).
  final Map<String, List<String>> byOnt;

  /// «S/P» ⇒ رسالة الجهاز لمنفذٍ تعذّرت قراءته.
  final Map<String, String> failures;
  final DateTime readAt;

  /// اللوحة ⇒ منافذها التي سُئلت.
  final Map<int, Set<int>> ports;

  bool get complete => failures.isEmpty;

  /// بصيغة جدول الجسر (فهرس الـONT في جداول هواوي ⇒ ماكاتها) — يُدمج فوق اللقطة كأجهزة EPON ([VsolOnu.withEponDetails]).
  FdbSnapshot get fdb => FdbSnapshot(
        macsByIfIndex: {
          for (final e in byOnt.entries)
            if (RegExp(r'^(\d+)/(\d+)/(\d+)$').firstMatch(e.key) case final m?)
              HuaweiOlt.ontKey(HuaweiOlt.gponIfIndex(int.parse(m.group(1)!), int.parse(m.group(2)!)), int.parse(m.group(3)!)):
                  e.value,
        },
        complete: complete,
        supported: true,
      );
}

/// تفاصيل مشتركٍ من البدالة. ما لم يُقرأ قسمه `null` وسببه في [failures].
@immutable
class HuaweiOntDetails {
  const HuaweiOntDetails({
    this.runState,
    this.controlFlag,
    this.configState,
    this.matchState,
    this.distanceM,
    this.cpuPct,
    this.memPct,
    this.tempC,
    this.online,
    this.lastUp,
    this.lastDown,
    this.lastDyingGasp,
    this.lineProfile,
    this.serviceProfile,
    this.model,
    this.equipmentId,
    this.ontVersion,
    this.software,
    this.wans,
    this.lanPorts,
    this.macs,
    this.history,
    this.oltMacs,
    this.portSwitch,
    this.lineQuality,
    this.failures = const {},
  });

  final String? runState, controlFlag, configState, matchState;
  final int? distanceM, cpuPct, memPct, tempC;

  /// مدّة الاتّصال الحاليّ.
  final Duration? online;
  final DateTime? lastUp, lastDown, lastDyingGasp;
  final String? lineProfile, serviceProfile;

  /// «EchoLife HG8342R» من وصف المنتج، أو رمز الجهاز.
  final String? model;
  final String? equipmentId, ontVersion, software;
  final List<HuaweiWan>? wans;
  final List<HuaweiLanPort>? lanPorts;
  final List<HuaweiMacEntry>? macs;
  final List<HuaweiRegisterEntry>? history;

  /// ماكات هذه الـONT في جدول البدالة (تُمسح من هنا).
  final List<HuaweiOltMac>? oltMacs;

  /// مفتاح كلّ منفذ LAN كما ضُبط (`Port switch`): ‏`false` = أُطفئ من البدالة — غير «لا رابط» (لا جهاز عليه).
  final Map<int, bool>? portSwitch;

  /// جودة ليفه كما يقيسها المنفذ.
  final HuaweiLineQuality? lineQuality;

  /// القسم (`info` · `version` · `wan` · `macs` · `oltMacs` · `ports` · `history` · `fiber`) ← رسالة الجهاز.
  final Map<String, String> failures;

  bool get isOnline => runState?.toLowerCase() == 'online';
}

/// صنف الإنذار كما يفهمه الوكيل.
enum HuaweiAlarmKind {
  /// dying-gasp: انقطعت الكهرباء عن جهاز المشترك.
  subscriberPower,

  /// LOSi/LOBi: انقطع الليف أو لا تصل إشارة الـONT.
  fiber,

  /// LCDGi وأمثاله: إشارةٌ رديئة.
  signal,

  /// مدخل كهرباء البدالة نفسها.
  oltPower,
  other,
}

/// إنذارٌ نشط في البدالة (`display alarm active all`).
@immutable
class HuaweiAlarm {
  const HuaweiAlarm({
    required this.id,
    required this.severity,
    required this.name,
    required this.kind,
    this.at,
    this.slot,
    this.port,
    this.ontId,
  });

  final int id;

  /// CRITICAL · MAJOR · MINOR · WARNING.
  final String severity;
  final String name;
  final HuaweiAlarmKind kind;
  final DateTime? at;
  final int? slot, port, ontId;

  /// `GPON0/1:3` حين يخصّ ONT.
  String? get ontLabel => (slot != null && port != null && ontId != null) ? 'GPON$slot/$port:$ontId' : null;
}

/// وحدة مراوح (`display emu`).
@immutable
class HuaweiFan {
  const HuaweiFan({required this.name, required this.state});
  final String name;
  final String state;
  bool get ok => state.toLowerCase() == 'normal';
}

/// ONT اكتشفها المنفذ ولم تُضف بعد (`display ont autofind all`).
@immutable
class HuaweiAutofind {
  const HuaweiAutofind({required this.slot, required this.port, required this.sn, this.equipment, this.foundAt});
  final int slot, port;

  /// 16 رمزاً ستّ‌عشريّاً كما في جدول الـONT.
  final String sn;
  final String? equipment;
  final DateTime? foundAt;
}

/// حال البدالة من سطر الأوامر. ما لم يُقرأ `null` وسببه في [failures].
@immutable
class HuaweiOltCliState {
  const HuaweiOltCliState({this.alarms, this.fans, this.autofind, this.failures = const {}, required this.readAt});
  final List<HuaweiAlarm>? alarms;
  final List<HuaweiFan>? fans;
  final List<HuaweiAutofind>? autofind;
  final Map<String, String> failures;
  final DateTime readAt;
}

/// محلّلات مخرجات `display` — نقيّة، مختبرةٌ بمخرجاتٍ حيّة (أسماءٌ وعناوين وهميّة).
class HuaweiCliParse {
  HuaweiCliParse._();

  static final _key = RegExp(r'^ {1,8}([A-Za-z][A-Za-z0-9 ()/.\-+]{0,40}?)\s*:\s?(.*)$');

  /// أزواج «المفتاح : القيمة» بترتيبها، والسطر المتّصل (مُزاحٌ أكثر من ثمانية) يُلحق بما قبله.
  @visibleForTesting
  static List<MapEntry<String, String>> pairs(String text) {
    final out = <MapEntry<String, String>>[];
    for (final raw in text.split('\n')) {
      final line = raw.replaceAll('\r', '');
      if (line.trim().isEmpty || RegExp(r'^\s*-{5,}').hasMatch(line)) continue;
      final m = _key.firstMatch(line);
      if (m != null) {
        out.add(MapEntry(m.group(1)!.trim(), m.group(2)!.trim()));
      } else if (out.isNotEmpty && line.startsWith('         ')) {
        final last = out.removeLast();
        out.add(MapEntry(last.key, '${last.value} ${line.trim()}'.trim()));
      }
    }
    return out;
  }

  static Map<String, String> _map(String text) => {for (final e in pairs(text)) e.key: e.value};

  static String? _v(Map<String, String> m, String key) {
    final v = m[key]?.trim();
    return (v == null || v.isEmpty || v == '-') ? null : v;
  }

  static int? _int(String? s) => s == null ? null : int.tryParse(RegExp(r'-?\d+').firstMatch(s)?.group(0) ?? '');

  /// «2026-12-18 20:00:11+08:00» ⇒ لحظةٌ مطلقة.
  @visibleForTesting
  static DateTime? time(String? s) {
    if (s == null) return null;
    final m = RegExp(r'(\d{4}-\d{2}-\d{2}) (\d{2}:\d{2}:\d{2})([+-]\d{2}:\d{2})?').firstMatch(s);
    if (m == null) return null;
    return DateTime.tryParse('${m.group(1)}T${m.group(2)}${m.group(3) ?? ''}');
  }

  /// «0 day(s), 1 hour(s), 15 minute(s), 19 second(s)».
  @visibleForTesting
  static Duration? duration(String? s) {
    if (s == null) return null;
    int part(String unit) => int.tryParse(RegExp('(\\d+) $unit').firstMatch(s)?.group(1) ?? '') ?? 0;
    if (!RegExp(r'\d+ (day|hour|minute|second)').hasMatch(s)) return null;
    return Duration(days: part('day'), hours: part('hour'), minutes: part('minute'), seconds: part('second'));
  }

  /// `display ont info F S P ID` + `display ont version F S P ID` ⇒ حقول الجهاز.
  static HuaweiOntDetails device(String? info, String? version) {
    final i = info == null ? const <String, String>{} : _map(info);
    final v = version == null ? const <String, String>{} : _map(version);
    final desc = _v(v, 'OntProductDescription');
    final model = desc == null ? null : RegExp(r'^(.*?)\s+(GPON|EPON|XG|10G)').firstMatch(desc)?.group(1)?.trim() ?? desc;
    return HuaweiOntDetails(
      runState: _v(i, 'Run state'),
      controlFlag: _v(i, 'Control flag'),
      configState: _v(i, 'Config state'),
      matchState: _v(i, 'Match state'),
      distanceM: _int(_v(i, 'ONT distance(m)')),
      cpuPct: _int(_v(i, 'CPU occupation')),
      memPct: _int(_v(i, 'Memory occupation')),
      tempC: _int(_v(i, 'Temperature')),
      online: duration(_v(i, 'ONT online duration')),
      lastUp: time(_v(i, 'Last up time')),
      lastDown: time(_v(i, 'Last down time')),
      lastDyingGasp: time(_v(i, 'Last dying gasp time')),
      lineProfile: _v(i, 'Line profile name'),
      serviceProfile: _v(i, 'Service profile name'),
      model: model,
      equipmentId: _v(v, 'Equipment-ID'),
      ontVersion: _v(v, 'ONT Version'),
      software: _v(v, 'Main Software Version'),
    );
  }

  /// `display ont wan-info F/S P ID` — اتّصالٌ لكلّ «Index».
  static List<HuaweiWan> wans(String text) {
    final out = <HuaweiWan>[];
    Map<String, String>? cur;
    void flush() {
      final c = cur;
      if (c == null) return;
      out.add(HuaweiWan(
        name: _v(c, 'Name') ?? 'WAN ${c['Index'] ?? out.length + 1}',
        service: _v(c, 'Service type'),
        connection: _v(c, 'Connection type'),
        status: _v(c, 'IPv4 Connection status'),
        access: _v(c, 'IPv4 access type'),
        ip: _v(c, 'IPv4 address'),
        mask: _v(c, 'Subnet mask'),
        gateway: _v(c, 'Default gateway'),
        vlan: _int(_v(c, 'Manage VLAN')),
        nat: switch (_v(c, 'NAT switch')?.toLowerCase()) { 'enable' => true, 'disable' => false, _ => null },
        mac: _v(c, 'MAC address')?.toLowerCase(),
      ));
    }

    for (final e in pairs(text)) {
      if (e.key == 'Index') {
        flush();
        cur = {};
      }
      cur?[e.key] = e.value;
    }
    flush();
    return out;
  }

  static final _portRow = RegExp(r'^\s*(\d+)\s+(\d+)\s+([A-Za-z]+)\s+(\d+|-)\s+(\S+)\s+(up|down)\b', caseSensitive: false);

  /// `display ont port state P ID eth-port all`.
  static List<HuaweiLanPort> lanPorts(String text) => [
        for (final l in text.split('\n'))
          if (_portRow.firstMatch(l) case final m?)
            HuaweiLanPort(
              id: int.parse(m.group(2)!),
              type: m.group(3)!.toUpperCase(),
              speedMbps: int.tryParse(m.group(4)!),
              duplex: m.group(5) == '-' ? null : m.group(5),
              up: m.group(6)!.toLowerCase() == 'up',
            ),
      ];

  static final _macRow =
      RegExp(r'^\s*\d+/\s*\d+/\s*\d+\s+\d+\s+([A-Za-z]+)\s+(\d+|-)\s+([0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4})\s+(\d+|-)');

  /// `display mac-address ont F/S/P ID`.
  static List<HuaweiMacEntry> macs(String text) => [
        for (final l in text.split('\n'))
          if (_macRow.firstMatch(l) case final m?)
            HuaweiMacEntry(
              mac: m.group(3)!.toLowerCase(),
              portType: m.group(1)!.toUpperCase(),
              portId: int.tryParse(m.group(2)!),
              vlan: int.tryParse(m.group(4)!),
            ),
      ];

  // صفٌّ: SRV-P · BUNDLE · TYPE · MAC · MAC TYPE · F /S /P · VPI (رقم الـONT) · VCI (الـGEM) · VLAN.
  // ٢١ ديسمبر (تحليلٌ جاء به المالك على MA5608T R013): صفوفٌ تأتي **ملتصقةً في سطرٍ واحد** — فلا تقسيم على الأسطر: كلّ صفٍّ يُلتقط
  // من النصّ كلّه (كانت المطابقة سطراً سطراً تُسقط الصفّ الثاني الملتصق).
  static final _portMacRow = RegExp(
      r'(\d+)\s+\S+\s+([A-Za-z]+)\s+([0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4})\s+([A-Za-z]+)\s+(\d+)\s*/\s*(\d+)\s*/\s*(\d+)\s+(\d+)\s+(\d+|-)\s+(\d+)');

  /// `display mac-address port 0/S/P` — ماكات البدالة على المنفذ، ولـONT واحدة حين يُعطى [ontId] (عمود VPI).
  static List<HuaweiOltMac> portMacs(String text, {int? ontId}) => [
        for (final m in _portMacRow.allMatches(text))
          if (ontId == null || int.parse(m.group(8)!) == ontId)
            HuaweiOltMac(
              mac: m.group(3)!.toLowerCase(),
              type: m.group(4)!.toLowerCase(),
              ontId: int.parse(m.group(8)!),
              gem: int.tryParse(m.group(9)!),
              vlan: int.parse(m.group(10)!),
              servicePort: int.tryParse(m.group(1)!),
            ),
      ];

  static final _attrRow = RegExp(r'^\s*\d+\s+(\d+)\s+ETH\s+\S+\s+\S+\s+\S+\s+(on|off)\b', caseSensitive: false);

  /// `display ont port attribute P ID eth` — مفتاح كلّ منفذ (on/off).
  static Map<int, bool> portSwitches(String text) => {
        for (final l in text.split('\n'))
          if (_attrRow.firstMatch(l) case final m?) int.parse(m.group(1)!): m.group(2)!.toLowerCase() == 'on',
      };

  /// `display snmp-agent community write` ⇒ أوّل community كتابة، أو `null`. سرٌّ: لا يُطبع ولا يُحفظ.
  static String? writeCommunity(String text) =>
      RegExp(r'^\s*Community name\s*:\s*(\S+)\s*$', multiLine: true, caseSensitive: false).firstMatch(text)?.group(1);

  /// `display ont register-info P ID` — الأحدث أوّلاً (كما يطبعه الجهاز بالفهرس التنازليّ).
  static List<HuaweiRegisterEntry> history(String text) {
    final out = <({int index, HuaweiRegisterEntry e})>[];
    Map<String, String>? cur;
    void flush() {
      final c = cur;
      if (c == null) return;
      out.add((
        index: _int(c['Index']) ?? 0,
        e: HuaweiRegisterEntry(up: time(_v(c, 'UpTime')), down: time(_v(c, 'DownTime')), cause: _v(c, 'DownCause')),
      ));
    }

    for (final e in pairs(text)) {
      if (e.key == 'Index') {
        flush();
        cur = {};
      }
      cur?[e.key] = e.value;
    }
    flush();
    out.sort((a, b) => b.index.compareTo(a.index));
    return [for (final r in out) r.e];
  }

  static final _alarmHead =
      RegExp(r'ALARM\s+(\d+)\s+\w+\s+(\w+)\s+0x[0-9a-fA-F]+\s+.*?(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}(?:[+-]\d{2}:\d{2})?)');

  /// `display alarm active all` — كتلةٌ لكلّ إنذار تنتهي بـ«--- END».
  static List<HuaweiAlarm> alarms(String text) {
    // رأس الإنذار يلتفّ عند «+» فيقع فرق التوقيت في السطر التالي.
    final t = text.replaceAllMapped(RegExp(r'\+\s*\n\s*(\d{2}:\d{2})'), (m) => '+${m.group(1)}');
    final out = <HuaweiAlarm>[];
    for (final block in t.split(RegExp(r'---\s*END'))) {
      final h = _alarmHead.firstMatch(block);
      if (h == null) continue;
      final m = _map(block.substring(h.end));
      final name = (m['ALARM NAME'] ?? '').trim();
      final params = m['PARAMETERS'] ?? '';
      int? p(String k) => _int(RegExp('$k:\\s*(\\d+)').firstMatch(params)?.group(1));
      out.add(HuaweiAlarm(
        id: int.parse(h.group(1)!),
        severity: h.group(2)!.toUpperCase(),
        at: time(h.group(3)),
        name: name,
        kind: kindOf(name),
        slot: p('SlotID'),
        port: p('PortID'),
        ontId: p('ONT ID'),
      ));
    }
    return out;
  }

  /// صنف الإنذار من اسمه.
  @visibleForTesting
  static HuaweiAlarmKind kindOf(String name) {
    final n = name.toLowerCase();
    if (n.contains('dying-gasp') || n.contains('dying gasp')) return HuaweiAlarmKind.subscriberPower;
    if (n.contains('power input') || (n.contains('power supply') && n.contains('shelf'))) return HuaweiAlarmKind.oltPower;
    if (n.contains('losi') || n.contains('lobi') || n.contains('fiber is broken') || n.contains('lofi')) {
      return HuaweiAlarmKind.fiber;
    }
    if (n.contains('lcdgi') || n.contains('sfi') || n.contains('sdi') || n.contains('dowi') || n.contains('lofi')) {
      return HuaweiAlarmKind.signal;
    }
    return HuaweiAlarmKind.other;
  }

  /// `display emu 0`.
  static List<HuaweiFan> fans(String text) {
    final out = <HuaweiFan>[];
    Map<String, String>? cur;
    void flush() {
      final c = cur;
      if (c == null) return;
      if ((c['EMU type'] ?? '').toUpperCase().contains('FAN')) {
        out.add(HuaweiFan(name: c['EMU name'] ?? 'FAN', state: c['EMU state'] ?? '-'));
      }
    }

    for (final e in pairs(text)) {
      if (e.key == 'EMU name') {
        flush();
        cur = {};
      }
      cur?[e.key] = e.value;
    }
    flush();
    return out;
  }

  /// «1E-8» ⇒ ‎-8 · «0» ⇒ صفر · «-» ⇒ `null`.
  static ({int? exp, bool zero}) _ber(String? v) {
    final t = (v ?? '').trim();
    if (t == '0') return (exp: null, zero: true);
    final m = RegExp(r'^(\d+(?:\.\d+)?)E([+-]?\d+)$', caseSensitive: false).firstMatch(t);
    if (m == null) return (exp: null, zero: false);
    final mant = double.parse(m.group(1)!);
    final e = int.parse(m.group(2)!);
    // «5E-6» أقرب إلى 1E-5 — المنفذ يطبع حيّاً «1E-n» وحدها، والتقريب احتياطٌ لنسخٍ أخرى.
    return (exp: mant >= 5 ? e + 1 : e, zero: false);
  }

  /// `display statistics ont-line-quality P [ID]` — كتلةٌ لكلّ ONT تبدأ بـ«Line quality statistic ONTID».
  static List<HuaweiLineQuality> lineQuality(String text) {
    // الجواب بلا سطر الشرطات الأوّل يصل مقصوصَ الإزاحة (المخرجات تُقصّ) — ومفتاح الكتلة يُقبل بلا إزاحة.
    text = text.replaceAll(RegExp(r'^Line quality statistic', multiLine: true), '  Line quality statistic');
    final out = <HuaweiLineQuality>[];
    Map<String, String>? cur;
    void flush() {
      final c = cur;
      if (c == null) return;
      final id = _int(c['Line quality statistic ONTID']);
      if (id == null) return;
      int? n(String k) => _int(_v(c, k));
      final ber = _ber(c['Upstream frame bit error rate']);
      out.add(HuaweiLineQuality(
        ontId: id,
        lofi: n('LOFi alarm count'),
        dowi: n('DOWi alarm count'),
        delimiter: n('Upstream frame delimiter error count'),
        bipUp: n('Upstream frame BIP error count'),
        bipDown: n('Downstream frame BIP error count'),
        fecCorrected: n('Upstream frame FEC corrected blocks'),
        fecUncorrected: n('Upstream frame FEC uncorrected blocks'),
        hec: n('Upstream frame HEC error count'),
        berExp: ber.exp,
        berZero: ber.zero,
      ));
    }

    for (final e in pairs(text)) {
      if (e.key == 'Line quality statistic ONTID') {
        flush();
        cur = {};
      }
      cur?[e.key] = e.value;
    }
    flush();
    return out;
  }

  /// `display ont autofind all`.
  static List<HuaweiAutofind> autofind(String text) {
    final out = <HuaweiAutofind>[];
    Map<String, String>? cur;
    void flush() {
      final c = cur;
      if (c == null) return;
      final fsp = RegExp(r'(\d+)\s*/\s*(\d+)\s*/\s*(\d+)').firstMatch(c['F/S/P'] ?? '');
      final sn = RegExp(r'[0-9A-Fa-f]{16}').firstMatch(c['Ont SN'] ?? '')?.group(0);
      if (fsp == null || sn == null) return;
      out.add(HuaweiAutofind(
        slot: int.parse(fsp.group(2)!),
        port: int.parse(fsp.group(3)!),
        sn: sn.toUpperCase(),
        equipment: _v(c, 'Ont EquipmentID'),
        foundAt: time(_v(c, 'Ont autofind time')),
      ));
    }

    for (final e in pairs(text)) {
      if (e.key == 'Number') {
        flush();
        cur = {};
      }
      cur?[e.key] = e.value;
    }
    flush();
    return out;
  }
}

/// جلسات القراءة — كلٌّ في دخولٍ واحد وخروجٍ نظيف.
class HuaweiOltReads {
  HuaweiOltReads._();

  /// الاختبارات: نتيجةٌ جاهزة بدل جلسةٍ حقيقيّة.
  @visibleForTesting
  static Future<HuaweiOntDetails> Function(int slot, int port, int ontId)? debugOntDetails;

  @visibleForTesting
  static Future<HuaweiOltCliState> Function()? debugOltState;

  static bool _empty(String message) =>
      RegExp(r'do(es)? not exist|there is no|no (mac|record|alarm)', caseSensitive: false).hasMatch(message);

  /// تفاصيل مشتركٍ واحد: الجهاز ⇒ اتّصالاته ⇒ الأجهزة خلفه ⇒ (واجهة المنفذ) منافذه وسجلّ اتّصاله.
  ///
  /// الجلسة كلّها ~١٣ث حيّاً (الدخول وحده ~٤ث) ⇒ [onPartial] بعد كلّ قسم: تظهر الأقسام أوّلاً بأوّل لا دفعةً في الآخر.
  static Future<HuaweiOntDetails> ontDetails(HuaweiCliTarget t,
      {required int slot,
      required int port,
      required int ontId,
      void Function(HuaweiOntDetails partial)? onPartial}) async {
    if (slot < 0 || slot > 99 || port < 0 || port > 99 || ontId < 0 || ontId > 255) {
      throw const HuaweiCliException('رقم المنفذ أو الـONT غير صالح');
    }
    final hook = debugOntDetails;
    if (hook != null) return hook(slot, port, ontId);
    final cli = await HuaweiCli.open(host: t.host, port: t.port, user: t.user, pass: t.pass);
    final fails = <String, String>{};
    String? info, version, wan, macs, portMacs, ports, attrs, history, fiber;
    HuaweiOntDetails build() {
      final d = HuaweiCliParse.device(info, version);
      return HuaweiOntDetails(
        runState: d.runState,
        controlFlag: d.controlFlag,
        configState: d.configState,
        matchState: d.matchState,
        distanceM: d.distanceM,
        cpuPct: d.cpuPct,
        memPct: d.memPct,
        tempC: d.tempC,
        online: d.online,
        lastUp: d.lastUp,
        lastDown: d.lastDown,
        lastDyingGasp: d.lastDyingGasp,
        lineProfile: d.lineProfile,
        serviceProfile: d.serviceProfile,
        model: d.model,
        equipmentId: d.equipmentId,
        ontVersion: d.ontVersion,
        software: d.software,
        wans: switch (wan) { final w? => HuaweiCliParse.wans(w), _ => null },
        lanPorts: switch (ports) { final p? => HuaweiCliParse.lanPorts(p), _ => null },
        macs: switch (macs) { final m? => HuaweiCliParse.macs(m), _ => null },
        history: switch (history) { final h? => HuaweiCliParse.history(h), _ => null },
        oltMacs: switch (portMacs) { final m? => HuaweiCliParse.portMacs(m, ontId: ontId), _ => null },
        portSwitch: switch (attrs) { final a? => HuaweiCliParse.portSwitches(a), _ => null },
        lineQuality: switch (fiber) {
          final f? => HuaweiCliParse.lineQuality(f).where((q) => q.ontId == ontId).firstOrNull,
          _ => null,
        },
        failures: Map.unmodifiable(fails),
      );
    }

    Future<String?> show(String key, String cmd) async {
      String? out;
      try {
        out = await cli.run(cmd);
      } on HuaweiCliException catch (e) {
        if (_empty(e.message)) {
          out = '';
        } else {
          fails[key] = e.message;
        }
      }
      return out;
    }

    try {
      info = await show('info', 'display ont info 0 $slot $port $ontId');
      version = await show('version', 'display ont version 0 $slot $port $ontId');
      onPartial?.call(build());
      wan = await show('wan', 'display ont wan-info 0/$slot $port $ontId');
      onPartial?.call(build());
      macs = await show('macs', 'display mac-address ont 0/$slot/$port $ontId');
      portMacs = await show('oltMacs', 'display mac-address port 0/$slot/$port');
      onPartial?.call(build());
      try {
        await cli.run('config');
        await cli.run('interface gpon 0/$slot');
        ports = await show('ports', 'display ont port state $port $ontId eth-port all');
        attrs = await show('ports', 'display ont port attribute $port $ontId eth');
        onPartial?.call(build());
        history = await show('history', 'display ont register-info $port $ontId');
        onPartial?.call(build());
        fiber = await show('fiber', 'display statistics ont-line-quality $port $ontId');
        await cli.run('quit');
      } on HuaweiCliException catch (e) {
        if (ports == null) fails.putIfAbsent('ports', () => e.message);
        if (history == null) fails.putIfAbsent('history', () => e.message);
        if (fiber == null) fails.putIfAbsent('fiber', () => e.message);
      }
      return build();
    } finally {
      await cli.close();
    }
  }

  /// الاختبارات: نتيجةٌ جاهزة بدل الجهاز.
  @visibleForTesting
  static Future<HuaweiFiberScan> Function(Map<int, Set<int>> ports, void Function(int done, int total)? onProgress)?
      debugFiberScan;

  /// جودة ليف كلّ المشتركين: أمرٌ واحد لكلّ منفذ في جلسةٍ واحدة (حيّاً: ٨ منافذ و١٩٠ ONT في ~١٦ث).
  /// [ports] اللوحة ← منافذها (من لقطة اللوحة). [onProgress] بعد كلّ منفذ.
  static Future<HuaweiFiberScan> fiberScan(HuaweiCliTarget t,
      {required Map<int, Set<int>> ports, void Function(int done, int total)? onProgress}) async {
    for (final e in ports.entries) {
      if (e.key < 0 || e.key > 99 || e.value.any((p) => p < 0 || p > 99)) {
        throw const HuaweiCliException('رقم المنفذ أو الـONT غير صالح');
      }
    }
    final hook = debugFiberScan;
    if (hook != null) return hook(ports, onProgress);
    final total = ports.values.fold<int>(0, (a, b) => a + b.length);
    final cli = await HuaweiCli.open(host: t.host, port: t.port, user: t.user, pass: t.pass);
    final out = <String, HuaweiLineQuality>{};
    final fails = <String, String>{};
    var done = 0;
    try {
      await cli.run('config');
      for (final slot in ports.keys.toList()..sort()) {
        final list = ports[slot]!.toList()..sort();
        try {
          await cli.run('interface gpon 0/$slot');
        } on HuaweiCliException catch (e) {
          for (final p in list) {
            fails['$slot/$p'] = e.message;
          }
          done += list.length;
          onProgress?.call(done, total);
          continue;
        }
        for (final p in list) {
          try {
            final text = await cli.run('display statistics ont-line-quality $p', timeout: const Duration(seconds: 40));
            for (final q in HuaweiCliParse.lineQuality(text)) {
              out['$slot/$p/${q.ontId}'] = q;
            }
          } on HuaweiCliException catch (e) {
            if (!_empty(e.message)) fails['$slot/$p'] = e.message;
          }
          onProgress?.call(++done, total);
        }
        await cli.run('quit');
      }
      return HuaweiFiberScan(byOnt: out, failures: fails, readAt: DateTime.now());
    } finally {
      await cli.close();
    }
  }

  /// الاختبارات: نتيجةٌ جاهزة بدل الجهاز.
  @visibleForTesting
  static Future<HuaweiMacScan> Function(Map<int, Set<int>> ports)? debugMacScan;

  /// الأجهزة خلف كلّ ONT (٢١ ديسمبر — المالك: «الأجهزة خلف التحويلة… ممكن»، بتحليلٍ على MA5608T): `display mac-address port 0/S/P`
  /// لكلّ منفذٍ في جلسةٍ واحدة، وعمود VPI = رقم الـONT. قراءةٌ وحدها. المنفذ بلا ماكات ليس فشلاً.
  /// اختبارات حال البدالة الوهميّة ([debugOltState]) بلا مسحٍ وهميّ ⇒ لا جلسة حقيقيّة (نتيجةٌ فارغة).
  static Future<HuaweiMacScan> macScan(HuaweiCliTarget t, {required Map<int, Set<int>> ports}) async {
    for (final e in ports.entries) {
      if (e.key < 0 || e.key > 99 || e.value.any((p) => p < 0 || p > 99)) {
        throw const HuaweiCliException('رقم المنفذ غير صالح');
      }
    }
    final hook = debugMacScan;
    if (hook != null) return hook(ports);
    if (debugOltState != null) return HuaweiMacScan(byOnt: const {}, readAt: DateTime.now(), ports: ports);
    final cli = await HuaweiCli.open(host: t.host, port: t.port, user: t.user, pass: t.pass);
    final out = <String, Set<String>>{};
    final fails = <String, String>{};
    try {
      for (final slot in ports.keys.toList()..sort()) {
        for (final p in ports[slot]!.toList()..sort()) {
          try {
            final text = await cli.run('display mac-address port 0/$slot/$p', timeout: const Duration(seconds: 40));
            for (final m in HuaweiCliParse.portMacs(text)) {
              out.putIfAbsent('$slot/$p/${m.ontId}', () => <String>{}).add(m.colon);
            }
          } on HuaweiCliException catch (e) {
            if (!_empty(e.message)) fails['$slot/$p'] = e.message;
          }
        }
      }
      return HuaweiMacScan(
        byOnt: {for (final e in out.entries) e.key: List.unmodifiable(e.value.toList()..sort())},
        failures: fails,
        readAt: DateTime.now(),
        ports: ports,
      );
    } finally {
      await cli.close();
    }
  }

  /// حال البدالة: الإنذارات النشطة، المراوح، والأجهزة المكتشفة غير المضافة.
  static Future<HuaweiOltCliState> oltState(HuaweiCliTarget t) async {
    final hook = debugOltState;
    if (hook != null) return hook();
    final cli = await HuaweiCli.open(host: t.host, port: t.port, user: t.user, pass: t.pass);
    final fails = <String, String>{};
    Future<String?> show(String key, String cmd) async {
      try {
        return await cli.run(cmd, timeout: const Duration(seconds: 30));
      } on HuaweiCliException catch (e) {
        if (_empty(e.message)) return '';
        fails[key] = e.message;
        return null;
      }
    }

    try {
      final alarms = await show('alarms', 'display alarm active all');
      final fans = await show('fans', 'display emu 0');
      final auto = await show('autofind', 'display ont autofind all');
      return HuaweiOltCliState(
        alarms: alarms == null ? null : HuaweiCliParse.alarms(alarms),
        fans: fans == null ? null : HuaweiCliParse.fans(fans),
        autofind: auto == null ? null : HuaweiCliParse.autofind(auto),
        failures: fails,
        readAt: DateTime.now(),
      );
    } finally {
      await cli.close();
    }
  }
}

/// آخر مسحٍ لماكات كلّ بدالة هواوي — تتشاركه اللوحة و«شبكة الألياف»: جلسةٌ واحدة في المرّة لكلّ جهاز، وما قُرئ قبل أقلّ من [get]
/// `maxAge` لمنافذ تشمل المطلوبة يُعاد بلا جلسة (البدالات القديمة تحدّ جلسات اليوزر — «Reenter times have reached the upper limit»).
class HuaweiMacCache {
  HuaweiMacCache._();

  static final Map<int, HuaweiMacScan> _last = {};
  static final Map<int, Future<HuaweiMacScan>> _running = {};

  static HuaweiMacScan? last(int deviceId) => _last[deviceId];

  static Future<HuaweiMacScan> get(int deviceId, HuaweiCliTarget t,
      {required Map<int, Set<int>> ports, Duration maxAge = const Duration(minutes: 5)}) {
    final c = _last[deviceId];
    if (c != null && DateTime.now().difference(c.readAt) < maxAge && _covers(c.ports, ports)) return Future.value(c);
    final r = _running[deviceId];
    if (r != null) return r;
    final run = HuaweiOltReads.macScan(t, ports: ports).then((s) {
      _last[deviceId] = s;
      return s;
    }).whenComplete(() {
      // ⚠️ بجسم كتلة: `=> _running.remove(…)` يُرجع المسح نفسه فينتظر whenComplete نفسه إلى الأبد.
      _running.remove(deviceId);
    });
    _running[deviceId] = run;
    return run;
  }

  static bool _covers(Map<int, Set<int>> have, Map<int, Set<int>> want) =>
      want.entries.every((e) => have[e.key]?.containsAll(e.value) ?? false);

  @visibleForTesting
  static void debugReset() {
    _last.clear();
    _running.clear();
  }
}
