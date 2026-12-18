import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../services/fiber/fiber_band.dart';
import 'bdcom_epon.dart';
import 'olt_profile.dart';
import 'snmp_client.dart';
import 'vsol_olt_api.dart';

/// طلب GET واحد — `SnmpV2c.get` في الإنتاج، وأولتٌ وهميّ في الاختبار.
typedef HuaweiGet = Future<List<Varbind>> Function(List<String> oids);

/// مسح عمودٍ كامل بـGETBULK — `SnmpV2c.walk` في الإنتاج.
typedef HuaweiWalk = Future<List<Varbind>> Function(String baseOid);

/// قراءات **أولت هواوي GPON** (سلسلة SmartAX: ‏MA5600T · MA5603T · MA5608T · MA5800). يُعرف بوصفه «Huawei Integrated
/// Access Software» مع مؤسّسة هواوي ‏`2011` ([OltProfile.isHuaweiOlt]).
///
/// ثبت كلّه حيّاً ١٨ ديسمبر على MA5608T ‏(`MA5600V800R017C10`، لوحتا H807GPBD/H806GPBD ‏١٦ منفذ GPON، ‏١٩١ ONT منها ١٧١
/// متّصلة) بالقراءة وحدها، وطوبق بالـCLI ‏(`display ont info summary 0/0`) واحدةً واحدة: الحالة والمسافة والضوء وسبب السقوط.
///
/// | ما يُقرأ | العمود ‏`…2011.6.128.1.1.2.<col>.<ifIndex>.<ontId>` | ملاحظة |
/// |---|---|---|
/// | الحالة | ‏46.1.15 | 1 متّصل · 2 مفصول — المسح يُجاب في أقلّ من ثانية للأولت كلّه |
/// | الرقم التسلسليّ | ‏43.1.3 | ثمانية بايتات: «HWTC» + أربعة ⇒ يُعرض ستّ عشرة خانة ‏(`48575443A18D189A`) كما في الـCLI |
/// | الوصف | ‏43.1.9 | ما كتبه المشغّل (غالباً اسم المشترك)؛ UTF-8 قد يُقصّ وسط حرف؛ «ONT_NO_DESCRIPTION» = لا وصف |
/// | الطراز | ‏45.1.4 | «120C» · «342R» · «HG8540M» |
/// | المسافة | ‏46.1.20 | متر؛ ‎-1 للمفصولة |
/// | سبب آخر سقوط · وقته | ‏46.1.24 · ‏46.1.23 | ‏2 «LOSi/LOBi» (الليف) · 13 «dying-gasp» (الكهرباء) · 31 أُعيد تشغيله بأمر · ‎-1 لا سقوط |
/// | الضوء | ‏51.1.4 rx · 3 tx · 1 حرارة · 5 جهد · 6 استقبال الأولت | rx/tx بوحدة ٠٫٠١ dBm؛ الجهد mV؛ استقبال الأولت (خام−10000)/100؛ ‏2147483647 = لا قراءة |
///
/// والمنافذ من ‏IF-MIB: ‏`ifName` «GPON 0/0/6» (‏`ifDescr` عامٌّ واحدٌ لكلّها فلا يُعتمد)، وفهرسها ‏4194304000 + slot×8192 +
/// port×256 — أكبر من ‏Integer32، فيُؤخذ من لاحقة الـOID لا من قيمة عمود ifIndex. والصعود «ethernet0/2/0…».
///
/// ⚡ **الضوء بطيء والباقي سريع:** أعمدة 43/45/46 محلّيّةٌ في الأولت (مسح ١٩١ صفّاً ≈ ٠٫٨–٣٫٥ث)، أمّا 51 فيسأل فيها الأولت
/// كلّ ONT حيّاً: ≈ ٠٫٠٩ث لكلّ ONT أيّاً كان عدد أعمدتها — فتُسأل أعمدة الـONT الواحدة معاً ([readings]): ١٧١ ONT ≈ ١٥ث.
class HuaweiOlt {
  HuaweiOlt._();

  static const _x = '1.3.6.1.4.1.2011.6.128.1.1.2';

  static const snOid = '$_x.43.1.3';
  static const descOid = '$_x.43.1.9';
  static const equipOid = '$_x.45.1.4';
  static const runOid = '$_x.46.1.15';
  static const distanceOid = '$_x.46.1.20';
  static const lastDownTimeOid = '$_x.46.1.23';
  static const lastDownCauseOid = '$_x.46.1.24';
  static const tempOid = '$_x.51.1.1';
  static const txOid = '$_x.51.1.3';
  static const rxOid = '$_x.51.1.4';
  static const voltOid = '$_x.51.1.5';
  static const oltRxOid = '$_x.51.1.6';

  /// بطاقات الإطار ‏(HWMUSA-DEV-MIB ‏`hwMusaBoardTable` ‏`…2011.2.6.7.1.1.2.1.<col>.<frame>.<slot>`) — محلّيّةٌ سريعة، طوبقت
  /// بالـCLI حيّاً: ‏5 المعالج٪ (`display cpu`) · 6 الذاكرة٪ (`display mem`) · 7 الاسم · 8 الحضور (1 موجودة) · 10 الحرارة °C
  /// (`display temperature`) · 11 الواط (`display power`) · 12 المنافذ العاملة.
  static const boardOid = '1.3.6.1.4.1.2011.2.6.7.1.1.2.1';
  static const boardCpu = 5, boardRam = 6, boardName = 7, boardOnline = 8, boardTemp = 10, boardPower = 11, boardPorts = 12;

  /// استهلاك الإطار بالواط ‏(`hwMusaFramePower`) — ‏144 على أولت المالك كما يقول `display power 0`.
  static const framePowerOid = '1.3.6.1.4.1.2011.2.6.7.1.1.1.1.11';

  /// وحدة ضوء منفذ GPON ‏(`hwGponOltOpticsDdmInfoTable` ‏`…2011.6.128.1.1.2.23.1.<col>.<ifIndex>`): ‏1 الحرارة °C · 2 الجهد
  /// ‏(٠٫٠١V) · 3 تيّار الليزر mA · 4 الإرسال ‏(٠٫٠١ dBm) — ‏5 الاستقبال لا معنى له لمنفذ GPON (‏2147483647).
  static const ponDdmOid = '$_x.23.1';

  /// أعلى لوحٍ يُسأل (MA5608T أربع، وMA5683T/MA5800 حتى ٢١).
  static const maxSlot = 23;

  /// عدّادات كلّ ONT ‏(`hwGponOntStatisticTable` ‏`…2011.6.128.1.1.4.23.1.<col>.<ifIndex>.<ontId>`، Counter64): ‏3 بايتات الصاعد
  /// (رفع المشترك) · 4 بايتات النازل (تحميله). محلّيّةٌ سريعة (‏٠٫١٧ث لأربع قيم) وتتحرّك لحظيّاً — مقيسٌ حيّاً ١٨ ديسمبر.
  static const ontStatOid = '1.3.6.1.4.1.2011.6.128.1.1.4.23.1';

  static const ifNameOid = '1.3.6.1.2.1.31.1.1.1.1';
  static const ifOperOid = '1.3.6.1.2.1.2.2.1.8';
  static const ifHighSpeedOid = '1.3.6.1.2.1.31.1.1.1.15';
  static const ifHCInOid = '1.3.6.1.2.1.31.1.1.1.6';
  static const ifHCOutOid = '1.3.6.1.2.1.31.1.1.1.10';

  /// كم OID في طلب GET واحد.
  static const _perGet = 16;

  /// ما يُرجعه الأولت لقراءةٍ غائبة (ONT مفصولة) في أعمدة الضوء.
  static const invalid = 2147483647;

  // ═══════════════════════════════════════════════════════════
  // الفهارس
  // ═══════════════════════════════════════════════════════════

  /// مفتاح الـONT في اللقطة: فهرس منفذها في IF-MIB × 256 + رقمها — يكفي وحده لبناء OID أيّ عمود، ولا يلتقي بفهرس منفذ.
  /// (أكبره ≈ ‏1.07×10¹² — داخل حدود العدد الصحيح على كلّ المنصّات.)
  static int ontKey(int ponIfIndex, int ontId) => ponIfIndex * 256 + ontId;
  static int ponIfIndexOf(int key) => key ~/ 256;
  static int ontIdOf(int key) => key % 256;
  static String colOid(String col, int key) => '$col.${ponIfIndexOf(key)}.${ontIdOf(key)}';

  /// فهرس منفذ GPON المحسوب لـ0/slot/port (الإطار 0) — احتياطٌ حين لا يُعرف من IF-MIB.
  static int gponIfIndex(int slot, int port) => 4194304000 + slot * 8192 + port * 256;

  /// اللوحة والمنفذ من فهرس منفذٍ على الصيغة أعلاه، أو `null` لفهرسٍ لا يطابقها.
  static ({int slot, int port})? slotPortOfIfIndex(int ifIndex) {
    final d = ifIndex - 4194304000;
    if (d < 0 || d % 256 != 0 || d >= 8192 * 64) return null;
    return (slot: d ~/ 8192, port: (d % 8192) ~/ 256);
  }

  // ═══════════════════════════════════════════════════════════
  // التحويل — خالصٌ وقابلٌ للاختبار
  // ═══════════════════════════════════════════════════════════

  static final _rePon = RegExp(r'^\s*(?:x?gs?)?(g|e)pon\s*(\d+)\s*/\s*(\d+)\s*/\s*(\d+)\s*$', caseSensitive: false);
  static final _reEth = RegExp(r'^\s*(?:x?g?e|ethernet|gigabitethernet)\s*(\d+)\s*/\s*(\d+)\s*/\s*(\d+)\s*$',
      caseSensitive: false);

  /// «GPON 0/0/6» ← (gpon، لوحة 0، منفذ 6). وغيرها `null`.
  @visibleForTesting
  static ({VsolPonTechnology tech, int slot, int port})? ponOfName(String name) {
    final m = _rePon.firstMatch(name);
    if (m == null) return null;
    return (
      tech: m.group(1)!.toLowerCase() == 'g' ? VsolPonTechnology.gpon : VsolPonTechnology.epon,
      slot: int.parse(m.group(3)!),
      port: int.parse(m.group(4)!),
    );
  }

  /// «ethernet0/2/0» ← «ETH0/2/0». وغيرها `null` (‏InLoopBack0 · null0 · meth0 · vlanif1).
  @visibleForTesting
  static String? uplinkName(String name) {
    final m = _reEth.firstMatch(name);
    if (m == null) return null;
    return 'ETH${m.group(1)}/${m.group(2)}/${m.group(3)}';
  }

  /// فهرسا الصفّ من لاحقة OID تحت [base]: ‏`<base>.<ifIndex>.<ontId>`.
  @visibleForTesting
  static int? keyOfOid(String oid, String base) {
    if (!oid.startsWith('$base.')) return null;
    final parts = oid.substring(base.length + 1).split('.');
    if (parts.length != 2) return null;
    final pon = int.tryParse(parts[0]);
    final ont = int.tryParse(parts[1]);
    if (pon == null || ont == null || ont < 0 || ont > 255 || pon <= 0) return null;
    return ontKey(pon, ont);
  }

  /// 1 متّصل، 2 (وغيره) مفصول، والغائب `null`.
  @visibleForTesting
  static bool? onlineFrom(Varbind? vb) {
    if (vb == null || vb.isAbsent || !vb.isNumeric) return null;
    return vb.asInt == 1;
  }

  /// الرقم التسلسليّ كما يكتبه الـCLI: ثمانية بايتات ← ستّ عشرة خانةً ستّ عشريّة. وغير الثمانية `null`.
  @visibleForTesting
  static String? serialFrom(Varbind? vb) {
    if (vb == null || vb.isAbsent || vb.rawTag != 0x04 || vb.rawBytes.length != 8) return null;
    final b = vb.rawBytes;
    if (b.every((c) => c == 0)) return null;
    return [for (final c in b) c.toRadixString(16).padLeft(2, '0')].join().toUpperCase();
  }

  /// صانع الوحدة من أوّل أربعة بايتات في رقمها التسلسليّ («HWTC») — حين تكون حروفاً مطبوعة.
  @visibleForTesting
  static String? vendorFromSerial(String? serial) {
    if (serial == null || serial.length != 16) return null;
    final bytes = [for (var i = 0; i < 8; i += 2) int.parse(serial.substring(i, i + 2), radix: 16)];
    if (bytes.any((c) => c < 0x41 || c > 0x5a)) return null;
    return String.fromCharCodes(bytes);
  }

  static final _noDesc = RegExp(r'^(ont_no_description|null|none|n/?a|unknown|default|-+|0+)$', caseSensitive: false);

  /// الوصف كما كتبه المشغّل — UTF-8 قد يُقصّ وسط حرفٍ في آخره (حدّ الأولت بالبايت)، فالمكسور يُحذف لا يُرسم «�».
  @visibleForTesting
  static String? descFrom(Varbind? vb) {
    if (vb == null || vb.isAbsent || vb.rawTag != 0x04) return null;
    final end = vb.rawBytes.indexOf(0);
    final b = end < 0 ? vb.rawBytes : vb.rawBytes.sublist(0, end);
    final s = utf8.decode(b, allowMalformed: true).replaceAll(RegExp(r'[\x00-\x1F\x7F\uFFFD]'), '').trim();
    if (s.isEmpty || s.length > 64 || _noDesc.hasMatch(s)) return null;
    return s;
  }

  /// نصٌّ مطبوعٌ قصير (الطراز «120C»).
  @visibleForTesting
  static String? textFrom(Varbind? vb, {int max = 32}) {
    if (vb == null || vb.isAbsent || vb.rawTag != 0x04) return null;
    final t = String.fromCharCodes(vb.rawBytes.where((c) => c >= 0x20 && c < 0x7f)).trim();
    return t.isEmpty || t.length > max ? null : t;
  }

  static int? _num(Varbind? vb) {
    if (vb == null || vb.isAbsent || !vb.isNumeric) return null;
    final v = vb.asInt;
    return v == invalid ? null : v;
  }

  /// الاستقبال عند الـONT ‏(٠٫٠١ dBm) — وما لا يُعقل ضوءاً ([FiberBands.plausible]) `null`.
  @visibleForTesting
  static double? rxFrom(Varbind? vb) {
    final v = _num(vb);
    if (v == null) return null;
    final d = v / 100.0;
    return FiberBands.plausible(d) ? d : null;
  }

  /// الإرسال ‏(٠٫٠١ dBm) والحرارة ‏(°C) والجهد ‏(mV). المفصولة ‏2147483647 في كلّها ⇒ لا قراءة.
  @visibleForTesting
  static BdcomOnuReading? readingFrom(Varbind? rx, Varbind? tx, Varbind? temp, Varbind? volt, {Varbind? oltRx}) {
    final rxDbm = rxFrom(rx);
    final txRaw = _num(tx);
    final txDbm = txRaw == null ? null : txRaw / 100.0;
    final txOk = txDbm != null && txDbm >= -15 && txDbm <= 12 ? txDbm : null;
    final vRaw = _num(volt);
    final voltV = vRaw == null ? null : vRaw / 1000.0;
    final voltOk = voltV != null && voltV >= 2.5 && voltV <= 5.5 ? double.parse(voltV.toStringAsFixed(3)) : null;
    if (rxDbm == null && txOk == null && voltOk == null) return null;
    final tRaw = _num(temp);
    final tempC = tRaw != null && tRaw >= -30 && tRaw <= 120 ? tRaw.toDouble() : null;
    return BdcomOnuReading(rxDbm: rxDbm, txDbm: txOk, voltV: voltOk, tempC: tempC, oltRxDbm: oltRxFrom(oltRx));
  }

  /// ما يستقبله الأولت من الـONT: ‏(خام − 10000) / 100 dBm (‏7672 ⇒ ‎-23.28)، وما لا يُعقل ضوءاً `null`.
  @visibleForTesting
  static double? oltRxFrom(Varbind? vb) {
    final v = _num(vb);
    if (v == null) return null;
    final d = (v - 10000) / 100.0;
    return FiberBands.plausible(d) ? d : null;
  }

  /// رمز سبب السقوط ← نوعه (ما ثبت حيّاً بمطابقة الـCLI وحده): ‏13 «dying-gasp» ⇒ `power` · ‏2 «LOSi/LOBi» ⇒ `fiber` ·
  /// ‏9 «reset» (أمر إعادة تشغيلٍ من الأولت — ثبت بإعادة تشغيل 0/0/1 رقم 3 بكلمة المالك ١٨ ديسمبر) ⇒ `reset` · ‏31 «ONT is reset by
  /// ONT command» (من جهاز المشترك نفسه) ⇒ `self_reset` · ‏8 تعطيلٌ من الأولت ⇒ `deactivated` · ‏10 «ONT Re-register» (ثبت بإعادة
  /// تسجيل 0/0/1 رقم 3، عاد بعد ٤ث) ⇒ `reregister`. وغيره (ومنه ‎-1 «لم يسقط») `null`.
  @visibleForTesting
  static String? downCauseFrom(Varbind? vb) {
    if (vb == null || vb.isAbsent || !vb.isNumeric) return null;
    return switch (vb.asInt) {
      13 => 'power',
      2 => 'fiber',
      9 => 'reset',
      31 => 'self_reset',
      8 => 'deactivated',
      10 => 'reregister',
      _ => null,
    };
  }

  /// DateAndTime ‏(RFC 2579): سنةٌ ببايتين، شهر، يوم، ساعة، دقيقة، ثانية، عُشر ثانية، ثمّ ‏(+/-، ساعات، دقائق) فرق التوقيت —
  /// الأولت على «+08:00» افتراضاً، فيُحوَّل إلى لحظةٍ مطلقة (‏`07 EA 0C 0D 11 3B 0D 00 2B 08 00` = ‏2026-12-13 17:59:13 +08).
  /// صفرٌ أو سنةٌ غير معقولة `null`.
  @visibleForTesting
  static DateTime? dateFrom(Varbind? vb) {
    if (vb == null || vb.isAbsent || vb.rawTag != 0x04) return null;
    final b = vb.rawBytes;
    if (b.length != 8 && b.length != 11) return null;
    final year = (b[0] << 8) | b[1];
    if (year < 2000 || year > 2100 || b[2] < 1 || b[2] > 12 || b[3] < 1 || b[3] > 31) return null;
    var utc = DateTime.utc(year, b[2], b[3], b[4], b[5], b[6]);
    if (b.length == 11) {
      final off = Duration(hours: b[9], minutes: b[10]);
      utc = b[8] == 0x2D ? utc.add(off) : utc.subtract(off);
    }
    return utc.toLocal();
  }

  /// يبني اللقطة من قراءاتٍ خام (نقيّ — للاختبار): المنافذ، ثمّ الـONT مرتّبةً وعدّ كلّ منفذ.
  @visibleForTesting
  static VsolOltStats buildStats({
    required OltProfile profile,
    required List<VsolIfRow> ports,
    required Map<int, bool> status,
    Map<int, String> serials = const {},
    Map<int, String> names = const {},
    Map<int, String> downCauses = const {},
    Map<int, DateTime> lastDowns = const {},
    String? sysDescr,
    String? sysName,
    Duration? uptime,
    DateTime? rxAt,
    DateTime? txAt,
  }) {
    final pons = <VsolPonPort>[];
    final uplinks = <VsolUplink>[];
    final ifNames = <int, String>{};
    final ponByIf = <int, ({VsolPonTechnology tech, int slot, int port})>{};
    for (final r in ports) {
      final pon = ponOfName(r.name);
      final up = pon == null ? uplinkName(r.name) : null;
      if (pon != null) {
        ponByIf[r.index] = pon;
        pons.add(VsolPonPort(
          index: r.index,
          slot: pon.slot,
          port: pon.port,
          up: r.up,
          rxBytes: r.rxBytes,
          txBytes: r.txBytes,
          technology: pon.tech,
        ));
      } else if (up != null) {
        uplinks.add(VsolUplink(
          index: r.index,
          name: up,
          up: r.up,
          speedMbps: r.speedMbps,
          rxBytes: r.rxBytes,
          txBytes: r.txBytes,
        ));
      } else {
        continue;
      }
      ifNames[r.index] = r.name.trim();
    }
    final keys = status.keys.toList()..sort();
    final onus = <VsolOnu>[];
    for (final k in keys) {
      final pif = ponIfIndexOf(k);
      final pon = ponByIf[pif];
      final sp = pon == null ? slotPortOfIfIndex(pif) : (slot: pon.slot, port: pon.port);
      if (sp == null) continue;
      final sn = serials[k];
      onus.add(VsolOnu(
        ifIndex: k,
        slot: sp.slot,
        ponPort: sp.port,
        onuId: ontIdOf(k),
        online: status[k]!,
        technology: pon?.tech ?? VsolPonTechnology.gpon,
        name: names[k],
        serial: sn,
        vendor: vendorFromSerial(sn),
        downCause: downCauses[k],
        lastDownAt: lastDowns[k],
      ));
    }
    for (final o in onus) {
      ifNames[o.ifIndex] = o.label;
    }
    pons.sort((a, b) => a.slot != b.slot ? a.slot.compareTo(b.slot) : a.port.compareTo(b.port));
    return VsolOltStats(
      sysDescr: sysDescr,
      sysName: sysName,
      uptime: uptime,
      uplinks: uplinks,
      ponPorts: [
        for (final p in pons)
          p.withCounts(
            onuTotal: onus.where((o) => o.technology == p.technology && o.slot == p.slot && o.ponPort == p.port).length,
            onuOnline: onus
                .where((o) => o.technology == p.technology && o.slot == p.slot && o.ponPort == p.port && o.online)
                .length,
          ),
      ],
      onus: onus,
      rxAt: rxAt,
      txAt: txAt,
      profile: profile,
      ifNames: Map.unmodifiable(ifNames),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // القراءة
  // ═══════════════════════════════════════════════════════════

  /// كلّ [oids] بدفعات GET. [strict]: دفعةٌ لا تُجيب ⇒ `null` للكلّ؛ وإلّا تُتجاوز وحدها — و`null` إن لم تُجب دفعة.
  static Future<Map<String, Varbind>?> _getAll(
    HuaweiGet get,
    List<String> oids, {
    bool strict = false,
    bool Function()? isCancelled,
    int perGet = _perGet,
  }) async {
    final out = <String, Varbind>{};
    var answered = oids.isEmpty;
    for (var s = 0; s < oids.length; s += perGet) {
      if (isCancelled?.call() == true) return strict ? null : (answered ? out : null);
      final chunk = oids.sublist(s, math.min(s + perGet, oids.length));
      try {
        for (final vb in await get(chunk)) {
          out[vb.oid] = vb;
        }
        answered = true;
      } catch (_) {
        if (strict) return null;
      }
    }
    return answered ? out : null;
  }

  /// عمودٌ ممسوح ← (مفتاح ONT ← القيمة).
  static Map<int, Varbind> _byKey(List<Varbind> vbs, String base) {
    final out = <int, Varbind>{};
    for (final vb in vbs) {
      final k = keyOfOid(vb.oid, base);
      if (k != null) out[k] = vb;
    }
    return out;
  }

  /// منافذ الجهاز من IF-MIB بالمسح (‏٢٤ صفّاً على MA5608T، أقلّ من ثانية). `null` = لم يُجب.
  static Future<({List<VsolIfRow> rows, DateTime? rxAt, DateTime? txAt})?> ports(
    HuaweiWalk walk, {
    bool counters = false,
  }) async {
    Map<int, Varbind> col(List<Varbind> vbs, String base) {
      final out = <int, Varbind>{};
      for (final vb in vbs) {
        if (!vb.oid.startsWith('$base.')) continue;
        final i = int.tryParse(vb.oid.substring(base.length + 1));
        if (i != null) out[i] = vb;
      }
      return out;
    }

    final List<Varbind> names, oper, speed;
    try {
      names = await walk(ifNameOid);
      oper = await walk(ifOperOid);
      speed = await walk(ifHighSpeedOid);
    } catch (_) {
      return null;
    }
    if (names.isEmpty) return null;
    Map<int, Varbind> inOct = const {}, outOct = const {};
    DateTime? rxAt, txAt;
    if (counters) {
      try {
        inOct = col(await walk(ifHCInOid), ifHCInOid);
        rxAt = DateTime.now();
        outOct = col(await walk(ifHCOutOid), ifHCOutOid);
        txAt = DateTime.now();
      } catch (_) {}
    }
    final n = col(names, ifNameOid), o = col(oper, ifOperOid), sp = col(speed, ifHighSpeedOid);
    int intOf(Map<int, Varbind> m, int i) {
      final vb = m[i];
      return (vb == null || vb.isAbsent || !vb.isNumeric) ? 0 : vb.asInt;
    }

    final rows = <VsolIfRow>[];
    for (final e in n.entries) {
      final vb = e.value;
      if (vb.isAbsent || vb.rawTag != 0x04) continue;
      final name = String.fromCharCodes(vb.rawBytes.where((c) => c >= 0x20 && c < 0x7f)).trim();
      if (name.isEmpty) continue;
      rows.add(VsolIfRow(
        index: e.key,
        name: name,
        up: intOf(o, e.key) == 1,
        mac: null,
        speedMbps: intOf(sp, e.key),
        rxBytes: intOf(inOct, e.key),
        txBytes: intOf(outOct, e.key),
      ));
    }
    rows.sort((a, b) => a.index.compareTo(b.index));
    return (rows: rows, rxAt: rxAt, txAt: txAt);
  }

  /// بايتات كلّ ONT (مفتاح ← (رفع، تحميل)) بمسح عمودين. `null` = لم يُجب.
  static Future<Map<int, ({int up, int down})>?> ontCounters(HuaweiWalk walk) async {
    try {
      final up = _byKey(await walk('$ontStatOid.3'), '$ontStatOid.3');
      final down = _byKey(await walk('$ontStatOid.4'), '$ontStatOid.4');
      if (up.isEmpty && down.isEmpty) return null;
      int v(Varbind? vb) => (vb == null || vb.isAbsent || !vb.isNumeric) ? 0 : vb.asInt;
      return {
        for (final k in {...up.keys, ...down.keys}) k: (up: v(up[k]), down: v(down[k])),
      };
    } catch (_) {
      return null;
    }
  }

  /// حالة كلّ ONT مُعدّة بمسح عمود الحالة. `null` = لم يُجب.
  static Future<Map<int, bool>?> scanStatus(HuaweiWalk walk) async {
    final List<Varbind> vbs;
    try {
      vbs = await walk(runOid);
    } catch (_) {
      return null;
    }
    final out = <int, bool>{};
    for (final e in _byKey(vbs, runOid).entries) {
      final on = onlineFrom(e.value);
      if (on != null) out[e.key] = on;
    }
    return out;
  }

  /// الرقم التسلسليّ والوصف لكلّ ONT بالمسح (عمودان محلّيّان، ≈ ثانية للأولت كلّه).
  static Future<({Map<int, String> serials, Map<int, String> names})> scanIdentity(HuaweiWalk walk) async {
    final serials = <int, String>{};
    final names = <int, String>{};
    try {
      for (final e in _byKey(await walk(snOid), snOid).entries) {
        final s = serialFrom(e.value);
        if (s != null) serials[e.key] = s;
      }
    } catch (_) {}
    try {
      for (final e in _byKey(await walk(descOid), descOid).entries) {
        final d = descFrom(e.value);
        if (d != null) names[e.key] = d;
      }
    } catch (_) {}
    return (serials: serials, names: names);
  }

  /// سبب آخر سقوطٍ ولحظته لكلّ ONT بالمسح (عمودان محلّيّان، ≈ ثانيةٌ لكلٍّ).
  static Future<({Map<int, String> causes, Map<int, DateTime> times})> scanDown(HuaweiWalk walk) async {
    final causes = <int, String>{};
    final times = <int, DateTime>{};
    try {
      for (final e in _byKey(await walk(lastDownCauseOid), lastDownCauseOid).entries) {
        final c = downCauseFrom(e.value);
        if (c != null) causes[e.key] = c;
      }
    } catch (_) {}
    try {
      for (final e in _byKey(await walk(lastDownTimeOid), lastDownTimeOid).entries) {
        final d = dateFrom(e.value);
        if (d != null) times[e.key] = d;
      }
    } catch (_) {}
    return (causes: causes, times: times);
  }

  /// سبب السقوط ولحظته لـONT بعينها بالـGET (ما فصل للتوّ بين قراءتين كاملتين).
  static Future<({Map<int, String> causes, Map<int, DateTime> times})> downOf(HuaweiGet get, Iterable<int> idx) async {
    final want = idx.toSet().toList()..sort();
    final got = await _getAll(get, [for (final i in want) ...[colOid(lastDownCauseOid, i), colOid(lastDownTimeOid, i)]]) ??
        const {};
    final causes = <int, String>{};
    final times = <int, DateTime>{};
    for (final i in want) {
      final c = downCauseFrom(got[colOid(lastDownCauseOid, i)]);
      if (c != null) causes[i] = c;
      final d = dateFrom(got[colOid(lastDownTimeOid, i)]);
      if (d != null) times[i] = d;
    }
    return (causes: causes, times: times);
  }

  /// لقطةٌ كاملة البنية: المنافذ، ثمّ حالة كلّ ONT، ثمّ رقمها التسلسليّ ووصفها — ونشرٌ بعد كلّ مرحلة. يرمي
  /// [VsolException] لما يمنع لقطةً صادقة فتبقى آخر قراءةٍ صحيحة معروضة.
  static Future<VsolOltStats> fetchStats(
    HuaweiGet get, {
    required HuaweiWalk? walk,
    required OltProfile profile,
    String? sysDescr,
    String? sysName,
    Duration? uptime,
    bool withCounters = false,
    void Function(VsolOltStats partial)? onPartialReady,
  }) async {
    if (walk == null) throw VsolException('قراءة أولت هواوي تحتاج مسح الجداول (GETBULK)');
    final pr = await ports(walk, counters: withCounters);
    if (pr == null) throw VsolException('تعذّرت قراءة منافذ الأولت — لم يُجب الجهاز');
    VsolOltStats snap(Map<int, bool> status,
            {Map<int, String> serials = const {},
            Map<int, String> names = const {},
            Map<int, String> causes = const {},
            Map<int, DateTime> downs = const {}}) =>
        buildStats(
          profile: profile,
          ports: pr.rows,
          status: status,
          serials: serials,
          names: names,
          downCauses: causes,
          lastDowns: downs,
          sysDescr: sysDescr,
          sysName: sysName,
          uptime: uptime,
          rxAt: pr.rxAt,
          txAt: pr.txAt,
        );
    final early = snap(const {});
    if (early.ponPorts.isEmpty) throw VsolException('قراءةٌ ناقصة: لم تظهر منافذ GPON في جدول الواجهات');
    onPartialReady?.call(early);
    final status = await scanStatus(walk);
    if (status == null) throw VsolException('قراءةٌ ناقصة: لم يُجب الأولت بحالة الـONT');
    onPartialReady?.call(snap(status));
    final id = await scanIdentity(walk);
    final down = await scanDown(walk);
    // مع العدّادات: بايتات كلّ ONT أيضاً — فيُحسب ترفك المشتركين من أوّل تحديثٍ بعدها لا من الرابع.
    final counters = withCounters ? await ontCounters(walk) : null;
    if (kDebugMode) {
      debugPrint('══════ Huawei OLT ══════');
      debugPrint('  ${profile.model ?? '-'} · pon ${early.ponPorts.length} · ont ${status.length} '
          '(${status.values.where((v) => v).length} متّصل) · SN ${id.serials.length}');
    }
    final full = snap(status, serials: id.serials, names: id.names, causes: down.causes, downs: down.times);
    if (counters == null || counters.isEmpty) return full;
    return full.copyWith(onus: [
      for (final o in full.onus) counters[o.ifIndex] == null ? o : o.withBytes(counters[o.ifIndex]!.up, counters[o.ifIndex]!.down),
    ]);
  }

  /// الحالة وحدها فوق آخر بنية. بالمسح (حين يُعطى [walk]) تظهر ONT أُضيفت للتوّ في `unknown` فيُعيد المستدعي البنية؛
  /// وبلا مسح GET للمعروفة وحدها. `null` = لم يُجب كاملاً — تبقى آخر قراءةٍ صحيحة.
  static Future<({VsolOltStats stats, int unknown})?> refreshStatus(
    HuaweiGet get,
    VsolOltStats previous, {
    HuaweiWalk? walk,
  }) async {
    final Map<int, bool>? status;
    if (walk != null) {
      status = await scanStatus(walk);
    } else {
      status = await statusOf(get, [for (final o in previous.onus) o.ifIndex]);
    }
    if (status == null) return null;
    final oper = <int, bool>{...status};
    final portIdx = [for (final p in previous.ponPorts) p.index, for (final u in previous.uplinks) u.index];
    if (portIdx.isNotEmpty) {
      final got = await _getAll(get, [for (final i in portIdx) '$ifOperOid.$i'], strict: true);
      if (got == null) return null;
      for (final i in portIdx) {
        final vb = got['$ifOperOid.$i'];
        if (vb != null && !vb.isAbsent && vb.isNumeric) oper[i] = vb.asInt == 1;
      }
    }
    final applied = VsolOltApi.applyStatus(previous, oper);
    if (applied == null) return null;
    // ما فصل للتوّ: سببه ووقته الجديدان (وإلّا بقي سقوطٌ قديمٌ معروضاً كأنّه هذا).
    final was = {for (final o in previous.onus) o.ifIndex: o.online};
    final dropped = [for (final o in applied.stats.onus) if (!o.online && was[o.ifIndex] == true) o.ifIndex];
    if (dropped.isEmpty) return applied;
    final d = await downOf(get, dropped);
    final onus = [
      for (final o in applied.stats.onus)
        dropped.contains(o.ifIndex)
            ? VsolOnu(
                ifIndex: o.ifIndex,
                slot: o.slot,
                ponPort: o.ponPort,
                onuId: o.onuId,
                online: o.online,
                technology: o.technology,
                name: o.name,
                serial: o.serial,
                vendor: o.vendor,
                module: o.module,
                downCause: d.causes[o.ifIndex],
                lastDownAt: d.times[o.ifIndex],
              )
            : o,
    ];
    return (stats: applied.stats.copyWith(onus: onus), unknown: applied.unknown);
  }

  /// حالة ONT بعينها (وضع الفنّي و«التقط بالفصل»): ما أجاب وحده.
  static Future<Map<int, bool>?> statusOf(HuaweiGet get, Iterable<int> idx, {bool Function()? isCancelled}) async {
    final want = idx.toSet().toList()..sort();
    final got = await _getAll(get, [for (final i in want) colOid(runOid, i)], isCancelled: isCancelled);
    if (got == null) return null;
    return {
      for (final i in want)
        if (onlineFrom(got[colOid(runOid, i)]) != null) i: onlineFrom(got[colOid(runOid, i)])!,
    };
  }

  /// أوصاف الـONT المكتوبة وحدها (شبكة الألياف). `null` = لم يُجب.
  static Future<Map<int, String>?> names(HuaweiGet get, Iterable<int> idx, {bool Function()? isCancelled}) async {
    final want = idx.toSet().toList()..sort();
    final got = await _getAll(get, [for (final i in want) colOid(descOid, i)], isCancelled: isCancelled);
    if (got == null) return null;
    return {
      for (final i in want)
        if (descFrom(got[colOid(descOid, i)]) != null) i: descFrom(got[colOid(descOid, i)])!,
    };
  }

  /// صانع الوحدة (من رقمها التسلسليّ) وطرازها ‏(`120C`) — محلّيّان في الأولت، فيُقرآن للمفصولة أيضاً.
  static Future<Map<int, BdcomOnuReading>> identities(HuaweiGet get, Iterable<int> idx,
      {bool Function()? isCancelled}) async {
    final want = idx.toSet().toList()..sort();
    final got = await _getAll(get, [for (final i in want) ...[colOid(snOid, i), colOid(equipOid, i)]],
            isCancelled: isCancelled) ??
        const {};
    final out = <int, BdcomOnuReading>{};
    for (final i in want) {
      final r = BdcomOnuReading(
        vendor: vendorFromSerial(serialFrom(got[colOid(snOid, i)])),
        module: textFrom(got[colOid(equipOid, i)]),
      );
      if (!r.isEmpty) out[i] = r;
    }
    return out;
  }

  /// قراءات الضوء للمتّصلة: الاستقبال والإرسال والحرارة والجهد — أعمدة الـONT الواحدة في طلبٍ واحد (الكلفة لكلّ ONT لا
  /// لكلّ عمود). المفصولة لا تُسأل.
  static Future<Map<int, BdcomOnuReading>> readings(HuaweiGet get, Iterable<int> online,
      {bool Function()? isCancelled}) async {
    final want = online.toSet().toList()..sort();
    const cols = [rxOid, txOid, tempOid, voltOid, oltRxOid];
    // ثلاث ONT (١٥ قيمة) في الطلب: أعمدة الوحدة الواحدة لا تتوزّع على طلبين — الكلفة لكلّ ONT.
    final got = await _getAll(get, [for (final i in want) for (final c in cols) colOid(c, i)],
            isCancelled: isCancelled, perGet: cols.length * 3) ??
        const {};
    final out = <int, BdcomOnuReading>{};
    for (final i in want) {
      final r = readingFrom(got[colOid(rxOid, i)], got[colOid(txOid, i)], got[colOid(tempOid, i)],
          got[colOid(voltOid, i)],
          oltRx: got[colOid(oltRxOid, i)]);
      if (r != null) out[i] = r;
    }
    return out;
  }

  /// عمود الاستقبال وحده (شبكة الألياف). `null` = لم يُجب.
  static Future<Map<int, double>?> rxOnly(HuaweiGet get, Iterable<int> online, {bool Function()? isCancelled}) async {
    final want = online.toSet().toList()..sort();
    if (want.isEmpty) return const {};
    final got = await _getAll(get, [for (final i in want) colOid(rxOid, i)], isCancelled: isCancelled);
    if (got == null) return null;
    return {
      for (final i in want)
        if (rxFrom(got[colOid(rxOid, i)]) != null) i: rxFrom(got[colOid(rxOid, i)])!,
    };
  }

  /// بطاقات الإطار ٠ ‏(‏0..[maxSlot]) من جدولها بالـGET: الاسم والحضور والمعالج والذاكرة والحرارة والواط والمنافذ العاملة.
  /// الموضع الفارغ «غير موجود» فلا يُعدّ. `null` = لم يُجب.
  static Future<List<OltBoard>?> boards(HuaweiGet get) async {
    const cols = [boardName, boardOnline, boardCpu, boardRam, boardTemp, boardPower, boardPorts];
    String oid(int c, int slot) => '$boardOid.$c.0.$slot';
    final got = await _getAll(get, [for (var s = 0; s <= maxSlot; s++) for (final c in cols) oid(c, s)]);
    if (got == null) return null;
    int? pct(Varbind? vb) {
      final v = _num(vb);
      return v == null || v < 0 || v > 100 ? null : v;
    }

    int? val(Varbind? vb, int max) {
      final v = _num(vb);
      return v == null || v < 0 || v > max ? null : v;
    }

    final out = <OltBoard>[];
    for (var s = 0; s <= maxSlot; s++) {
      final name = textFrom(got[oid(boardName, s)]);
      if (name == null || name.isEmpty) continue;
      out.add(OltBoard(
        slot: s,
        name: name,
        online: _num(got[oid(boardOnline, s)]) == 1,
        cpuPct: pct(got[oid(boardCpu, s)]),
        ramPct: pct(got[oid(boardRam, s)]),
        tempC: val(got[oid(boardTemp, s)], 150),
        powerW: val(got[oid(boardPower, s)], 5000),
        activePorts: val(got[oid(boardPorts, s)], 512),
      ));
    }
    return out;
  }

  /// وحدة ضوء كلّ منفذ في بطاقات PON ‏(0..15 لكلّ بطاقة؛ الغائب لا يُعدّ): الإرسال والحرارة والجهد والتيّار.
  static Future<Map<int, BdcomOnuReading>> ponOptics(HuaweiGet get, Iterable<OltBoard> pon) async {
    final ports = [
      for (final b in pon)
        for (var p = 0; p < 16; p++) gponIfIndex(b.slot, p),
    ];
    String oid(int c, int i) => '$ponDdmOid.$c.$i';
    final got = await _getAll(get, [for (final i in ports) for (final c in const [1, 2, 3, 4]) oid(c, i)]) ?? const {};
    final out = <int, BdcomOnuReading>{};
    for (final i in ports) {
      final t = _num(got[oid(1, i)]);
      final v = _num(got[oid(2, i)]);
      final bias = _num(got[oid(3, i)]);
      final tx = _num(got[oid(4, i)]);
      final txDbm = tx == null ? null : tx / 100.0;
      final r = BdcomOnuReading(
        txDbm: txDbm != null && txDbm > -15 && txDbm < 15 ? txDbm : null,
        tempC: t != null && t > -30 && t < 120 ? t.toDouble() : null,
        voltV: v != null && v > 250 && v < 550 ? v / 100.0 : null,
        biasMa: bias != null && bias > 0 && bias < 200 ? bias.toDouble() : null,
      );
      if (!r.isEmpty) out[i] = r;
    }
    return out;
  }

  /// صحّة الجهاز: بطاقاته، ومعالج بطاقة التحكّم وذاكرتها وحرارتها، واستهلاك الإطار، ووحدة ضوء كلّ منفذ PON. المراوح لا
  /// تُكشف بالـSNMP على MA5608T ‏(EMU «FAN» يُقرأ بالـCLI وحده) — «—» لا تخمين.
  static Future<BdcomChassis> chassis(HuaweiGet get) async {
    final list = await boards(get);
    if (list == null || list.isEmpty) return const BdcomChassis();
    final ctrl = list.where((b) => b.isControl).toList();
    final c = ctrl.isEmpty ? null : ctrl.first;
    final temps = [for (final b in list) if (b.tempC != null) b.tempC!];
    int? power;
    final fp = await _getAll(get, ['$framePowerOid.0']);
    final pv = _num(fp?['$framePowerOid.0']);
    if (pv != null && pv > 0 && pv < 20000) power = pv;
    final optics = await ponOptics(get, list.where((b) => b.isPon));
    return BdcomChassis(
      cpuPct: c?.cpuPct,
      ramPct: c?.ramPct,
      boxTempC: c?.tempC ?? (temps.isEmpty ? null : temps.reduce(math.max)),
      powerW: power,
      boards: List.unmodifiable(list),
      ponOptics: Map.unmodifiable(optics),
    );
  }
}
