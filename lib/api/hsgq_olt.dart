import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../services/fiber/fiber_band.dart';
import 'bdcom_epon.dart';
import 'hsgq_web.dart';
import 'olt_profile.dart';
import 'snmp_client.dart';
import 'vsol_olt_api.dart';

/// طلب GET واحد — `SnmpV2c.get` نفسه في الإنتاج، وأولتٌ وهميّ في الاختبار (فيُثبت الاختبار أنّنا لا نسأل إلّا GET).
typedef HsgqGet = Future<List<Varbind>> Function(List<String> oids);

/// قراءات **أولت HSGQ EPON** — وكلّ أولتٍ يحمل برمجيّته باسمٍ آخر (المالك ٢٨ أكتوبر: «مرات يجي باسم يختلف لكن نفس
/// القوائم والكونفك»). يُعرف بالمؤسّسة `50224` في `sysObjectID` (مسجّلةٌ في IANA لـShenzhen HS Fiber = HSGQ) لا بالاسم،
/// ووصفه «EPON OLT» وحده.
///
/// ثبت كلّه حيّاً ٢٨ أكتوبر على أولت المالك (‏4 PON · 4 GE · 4 XGE، برمجيّة `I_V3.1.20C_Rel`، ‏١٠٠ ONU) بالقراءة وحدها،
/// وطوبق بما يعرضه الجهاز: ١٠٠ ONU بماكاتٍ لا تتكرّر، وضوء الـ٦٩ المتّصلة وحدها، ولا ضوء لمفصولة.
///
/// | ما يُقرأ | المصدر | ملاحظة |
/// |---|---|---|
/// | الـONU وحالتها | `.3.3.2.1.8.<i>` | 1 متّصل · 2 مفصول · غائب = لا ONU في هذا الموضع |
/// | ماكها | `.3.3.2.1.7.<i>` | ستّة بايتات خام |
/// | اسمها | `.3.3.2.1.2.<i>` | الافتراضيّ «ONUpp/nn» لا يتبع الـONU إذا نُقلت — يُهمل |
/// | الصانع / الطراز | `.3.3.2.1.25` / `.26` | «HWTC» / «145C631» |
/// | الضوء | `.3.3.3.1.{4 rx · 5 tx · 7 V · 8 °C}.<i>.0.0` | بوحدة ٠٫٠١، للمتّصل وحده |
/// | المعالج | `.3.1.1.17.0` | ٪ — يتذبذب ٩–١٢ بين قراءاتٍ متتالية |
/// | المنافذ / البرمجيّة | `.3.1.1.8` (PON) و`.11` (الكلّ) / `.3.1.1.6` | |
///
/// (البادئة `1.3.6.1.4.1.50224`، والجداول على تخطيط NSCRTV-EPON-ONU-MIB نفسه تحت مؤسّسةٍ أخرى.) الفهرس `<i>` =
/// ‏`0x01000000 | منفذ<<8 | رقم الـONU` — ‏PON1 · ONU7 ⇒ ‏16777479.
///
/// ⚠️ **ثلاث مصائد، كلٌّ منها تُجمّد لوحةً كاملة** — لذا GET وحده بفهارس نحسبها:
///   ١. **GETBULK/GETNEXT على جدولي الـONU.** مسحٌ يعبر نهاية جدول الضوء يُعلّق الوكيل، وبعدها لا يُجيب أيّ GETBULK
///      على الجدولين (الـGET يبقى يعمل). أيّ أداة مراقبةٍ تمسح الشجرة كلّها توقعه في هذا.
///   ٢. **عدّادات ٦٤ بت (`ifHC*`).** لا تُرفض بل يُهمَل الطلب كلّه حتّى المهلة — ولو كانت معها قيمٌ سليمة.
///   ٣. **صفوف الـONU في IF-MIB.** اسمها خاطئٌ لـ٢٩ من ٦٨ متّصلة (اسم أوّل موضعٍ سُجّلت فيه)، وصفٌّ لـONU مفصولة، وأخرى
///      غائبة، وعدّاداتها أصفار — فلا هويّة منها ولا ترفك لكلّ مشترك.
///
/// وما لا يكشفه: سبب السقوط ولحظته، وأجهزة المشترك خلف الـONU (لا BRIDGE-MIB) — «—» لا تخمين.
///
/// **وأولت HSGQ GPON** (٢٥ ديسمبر — HSGQ-G08R) يحمل المؤسّسة نفسها بتخطيطٍ آخر للجداول: منافذه من جدول المصنّع لا
/// IF-MIB، ووحداته ONT بأرقامٍ تسلسليّة في `.12.2.1`، وفيه سبب آخر سقوطٍ ووقته. يُعرف من الجهاز (أيّ الجدولين يكشف)
/// لا من اسمه، وفهارس وحداته تحمل [gponBit] — التفصيل عند ثوابته أدناه.
class HsgqOlt {
  HsgqOlt._();

  static const ent = '1.3.6.1.4.1.50224.3';

  static const firmwareOid = '$ent.1.1.6.0';
  static const ponCountOid = '$ent.1.1.8.0';
  static const portCountOid = '$ent.1.1.11.0';
  static const cpuOid = '$ent.1.1.17.0';

  static const _onu = '$ent.3.2.1';
  static const _optics = '$ent.3.3.1';

  // ── تخطيط GPON (٢٥ ديسمبر — HSGQ-G08R ببرمجيّة `IGD_V1.0.18C_Rel`: ‏8 PON · 5 GE · 4 XGE و٣٨ ONT، قُرئ حيّاً) ──
  //
  // المؤسّسة والقيم العامّة (`.1.1.*`) وشكل الفهرس (`0x01000000 | منفذ<<8 | رقم`) كما في EPON، ويختلف ثلاثة:
  //   ١. **IF-MIB لا يُجيب GET أصلاً** (GETNEXT وحده) وأرقامه ‏257.. لا ‏1.. — فكان القارئ يقف عند «لم تظهر منافذ PON».
  //      المنافذ من جدول المصنّع `.2.1.1` ‏(2 الاسم «PON01» · 5 السرعة Mbps · 6 الحالة: **2 يعمل · 1 مفصول** — طوبقت
  //      بـifOperStatus للمنافذ الـ١٧)، وعدّاداتها من `.10.1.1` ‏(4 استقبال · 26 إرسال، ‏٦٤ بت، بالفهرس ثمّ `.0.0`،
  //      تتحدّث كلّ ~٣٣ث).
  //   ٢. **جدول الـONT** `.12.2.1` لا `.3.2.1`: ‏2 الاسم («ONT02/000» افتراضيّ) · 3 الحالة (1 متّصل · 0 مفصول) · 8 الصانع ·
  //      9 الطراز («HG8546M») · 15 الرقم التسلسليّ («HWTC» + ثماني خاناتٍ ست عشريّة — لا ماك للوحدة في GPON) · 21 وقت
  //      آخر سقوط · 22 سببه نصّاً («Power down»). وأرقام الـONT **تبدأ من صفر** حتى ‏127.
  //   ٣. **الضوء** `.12.3.1` بالأعمدة نفسها (‏4 استقبال · 5 إرسال · 7 جهد · 8 حرارة، ‏٠٫٠١) — والاستقبال بدقّة ‏1 dB.
  // والمصيدة نفسها: GETNEXT يعبر نهاية جدولٍ لم يُجب هنا أيضاً (مهلة) — فالـGET وحده كذلك.
  //
  // فهرس الـONT عندنا يحمل [gponBit] فوق فهرس الجهاز: به تعرف كلّ دالّةٍ تأخذ فهارس (الحالة، الضوء، الأسماء…) أيّ
  // جدولٍ تسأل بلا سياقٍ آخر، ولا يتصادم مع فهرس منفذ PON نفسه (‏ONT رقم 0 على المنفذ ٢ = فهرس المنفذ ٢ في جدوله).
  static const gponBit = 0x40000000;
  static const _ont = '$ent.12.2.1';
  static const _ontOptics = '$ent.12.3.1';
  static const _port = '$ent.2.1.1';
  static const _portStats = '$ent.10.1.1';

  /// هل [index] ‏ONT في تخطيط GPON (فهرسٌ صنعه [ontIndex])؟
  static bool isGpon(int index) => (index & gponBit) != 0;
  static int _dev(int index) => index & ~gponBit;

  /// فهرس ONT في تخطيط GPON (الرقم يبدأ من صفر) — ‏PON2 · ONT0 ⇒ ‏`gponBit | 16777728`.
  static int ontIndex(int pon, int ont) => gponBit | 0x01000000 | (pon << 8) | ont;

  /// فهرس المنفذ رقم [n] في جدول منافذ المصنّع (‏PON ثمّ GE ثمّ XGE) — ‏PON01 ⇒ ‏16777472.
  static int portIndex(int n) => 0x01000000 | (n << 8);

  /// هل [index] منفذٌ من جدول المصنّع — لا واجهة IF-MIB (أرقامٌ صغيرة) ولا ONU (رقمها ≥ 1 في EPON، وعَلَمٌ في GPON)؟
  static bool isVendorPort(int index) => !isGpon(index) && index >= 0x01000000 && (index & 0xff) == 0;

  static String nameOid(int i) => isGpon(i) ? '$_ont.2.${_dev(i)}' : '$_onu.2.$i';
  static String macOid(int i) => '$_onu.7.$i';
  static String serialOid(int i) => '$_ont.15.${_dev(i)}';
  static String statusOid(int i) => isGpon(i) ? '$_ont.3.${_dev(i)}' : '$_onu.8.$i';
  static String vendorOid(int i) => isGpon(i) ? '$_ont.8.${_dev(i)}' : '$_onu.25.$i';
  static String modelOid(int i) => isGpon(i) ? '$_ont.9.${_dev(i)}' : '$_onu.26.$i';
  static String downAtOid(int i) => '$_ont.21.${_dev(i)}';
  static String downCauseOid(int i) => '$_ont.22.${_dev(i)}';
  static String opticsOid(int col, int i) =>
      isGpon(i) ? '$_ontOptics.$col.${_dev(i)}.0.0' : '$_optics.$col.$i.0.0';

  static String portNameOid(int p) => '$_port.2.$p';
  static String portSpeedOid(int p) => '$_port.5.$p';
  static String portOperOid(int p) => '$_port.6.$p';
  static String portRxOid(int p) => '$_portStats.4.$p.0.0';
  static String portTxOid(int p) => '$_portStats.26.$p.0.0';

  static const _colRx = 4, _colTx = 5, _colVolt = 7, _colTemp = 8;

  static const _ifDescr = '1.3.6.1.2.1.2.2.1.2';
  static const _ifOper = '1.3.6.1.2.1.2.2.1.8';
  static const _ifHighSpeed = '1.3.6.1.2.1.31.1.1.1.15';

  /// العدّادان ٣٢ بت وحدهما — نسخة ٦٤ بت يُهمَل طلبها كلّه (المصيدة ٢).
  static const _ifIn32 = '1.3.6.1.2.1.2.2.1.10';
  static const _ifOut32 = '1.3.6.1.2.1.2.2.1.16';

  /// كم OID في طلب GET واحد (كـ[BdcomEpon]) — الوكيل يُجيب الستّ عشرة في ~٢٠ مللي.
  static const _perGet = 16;

  /// EPON ‏1:64؛ ومنفذٌ بلغت فيه ONU آخر الـ٦٤ يُسأل حتى ١٢٨ (طرزٌ تقسم أكثر).
  static const _maxOnu = 64;
  static const _wideMaxOnu = 128;

  /// GPON ‏1:128 — أرقام الـONT ‏0..127 كلّها تُسأل: لا يُفترض تسلسلٌ (المشغّل قد يكتب رقماً بعيداً بيده).
  static const _maxOnt = 128;

  /// دفعة مسح الحالة في GPON: ‏٣٢ موضعاً في الطلب (مقيس حيّاً: ‏16 و32 و48 تُجاب في الزمن نفسه، و64 يُهمَل طلبها كلّه) —
  /// فمسح ٨ منافذ × ١٢٨ = ‏٣٢ طلباً، كمسح أولت EPON بثمانية منافذ.
  static const _perScanGpon = 32;

  static int onuIndex(int pon, int onu) => 0x01000000 | (pon << 8) | onu;
  static int ponOf(int index) => (index >> 8) & 0xff;
  static int onuOf(int index) => index & 0xff;

  // ═══════════════════════════════════════════════════════════
  // التحويل — خالصٌ وقابلٌ للاختبار
  // ═══════════════════════════════════════════════════════════

  /// 1 متّصل، وأيّ رقمٍ آخر مفصول (2، و3 «اختبار» في تخطيط NSCRTV)، والغائب `null` = لا ONU في هذا الموضع.
  @visibleForTesting
  static bool? onlineFrom(Varbind? vb) {
    if (vb == null || vb.isAbsent || !vb.isNumeric) return null;
    return vb.asInt == 1;
  }

  /// البرمجيّة: بايتاتٌ حتّى أوّل صفر — «I_V3.1.20C_Rel» (الجهاز يحشوها بأصفار إلى ٣٢).
  @visibleForTesting
  static String? firmwareFrom(Varbind? vb) {
    if (vb == null || vb.isAbsent || vb.rawTag != 0x04) return null;
    final end = vb.rawBytes.indexOf(0);
    final b = end < 0 ? vb.rawBytes : vb.rawBytes.sublist(0, end);
    final t = String.fromCharCodes(b.where((c) => c >= 0x20 && c < 0x7f)).trim();
    return t.isEmpty ? null : t;
  }

  static double? _centi(Varbind? vb, double lo, double hi) {
    if (vb == null || vb.isAbsent || !vb.isNumeric) return null;
    final v = vb.asInt / 100.0;
    return (v < lo || v > hi) ? null : v;
  }

  /// الاستقبال عند الـONU بوحدة ٠٫٠١ dBm ‏(‎-1823 ← ‎-18.23) — وما لا يُعقل ضوءاً ([FiberBands.plausible]) `null`.
  @visibleForTesting
  static double? rxFrom(Varbind? vb) {
    final v = _centi(vb, -45, 10);
    return FiberBands.plausible(v) ? v : null;
  }

  @visibleForTesting
  static BdcomOnuReading? readingFrom(Varbind? rx, Varbind? tx, Varbind? volt, Varbind? temp) {
    final r = BdcomOnuReading(
      rxDbm: rxFrom(rx),
      txDbm: _centi(tx, -15, 12),
      voltV: _centi(volt, 2.5, 5.5),
      tempC: _centi(temp, -30, 120),
    );
    return r.isEmpty ? null : r;
  }

  /// اسم الـONU كما كتبه المشغّل، أو `null` للافتراضيّ «ONU01/07»: يُكتب عند أوّل تسجيلٍ ولا يتبع الـONU إذا نُقلت
  /// (‏٤١ من ١٠٠ على أولت المالك تحمل اسم موضعٍ ليست فيه)، فعرضُه بجانب موضعها الحقيقيّ يُضلّل.
  @visibleForTesting
  static String? nameFrom(Varbind? vb) {
    if (vb == null || vb.isAbsent || vb.rawTag != 0x04) return null;
    final s = utf8.decode(vb.rawBytes, allowMalformed: true).replaceAll(RegExp(r'[\x00-\x1F\x7F�]'), '').trim();
    if (s.isEmpty || s.length > 64 || _defaultName.hasMatch(s) || _placeholder.hasMatch(s)) return null;
    return s;
  }

  static final _defaultName = RegExp(r'^ON[UT]\s*\d{1,3}\s*[/:._-]\s*\d{1,3}$', caseSensitive: false);
  static final _placeholder = RegExp(r'^(null|none|nil|n/?a|unknown|default|-+|0+)$', caseSensitive: false);

  /// نصٌّ قصيرٌ مطبوع (الصانع «HWTC»، الطراز «145C631») — والفارغ `null`.
  static String? _text(Varbind? vb) {
    if (vb == null || vb.isAbsent || vb.rawTag != 0x04) return null;
    final t = String.fromCharCodes(vb.rawBytes.where((c) => c >= 0x20 && c < 0x7f)).trim();
    return t.isEmpty || t.length > 32 ? null : t;
  }

  static int? _count(Varbind? vb, int max) {
    if (vb == null || vb.isAbsent || !vb.isNumeric) return null;
    final v = vb.asInt;
    return (v < 1 || v > max) ? null : v;
  }

  /// الرقم التسلسليّ لوحدة GPON كما يُطبع عليها: رمز الصانع (أربعة) + ثماني خاناتٍ ست عشريّة — «HWTC3E5D0212» (الجهاز
  /// يكتب الخانات صغيرةً فتُكبَّر)، أو ستّ عشرة خانةً ست عشريّة. وما ليس بهذا الشكل (فارغ، حشو) `null`.
  @visibleForTesting
  static String? serialFrom(Varbind? vb) {
    if (vb == null || vb.isAbsent || vb.rawTag != 0x04) return null;
    final end = vb.rawBytes.indexOf(0);
    final b = end < 0 ? vb.rawBytes : vb.rawBytes.sublist(0, end);
    final t = String.fromCharCodes(b.where((c) => c > 0x20 && c < 0x7f)).toUpperCase();
    return _serialShape.hasMatch(t) ? t : null;
  }

  static final _serialShape = RegExp(r'^(?:[A-Z0-9]{4}[0-9A-F]{8}|[0-9A-F]{16})$');
  static final _serialVendor = RegExp(r'^[A-Z]{4}(?=[0-9A-F]{8}$)');

  /// رمز الصانع من أوّل الرقم التسلسليّ («HWTC») — يبقى للمفصولة التي يُفرغ الجهاز عمود صانعها.
  @visibleForTesting
  static String? vendorOfSerial(String? serial) => serial == null ? null : _serialVendor.stringMatch(serial);

  /// سبب آخر سقوطٍ من نصّ الجهاز. ما ثبت حيّاً وحده: «Power down» (انطفأت الوحدة عند المشترك) ⇒ `power`؛ وغيره `null` —
  /// لا تخمين في نصٍّ لم يُرَ.
  @visibleForTesting
  static String? downCauseFrom(Varbind? vb) {
    final t = _text(vb)?.toLowerCase();
    return t != null && _causePower.hasMatch(t) ? 'power' : null;
  }

  static final _causePower = RegExp(r'(^|[^a-z])power([^a-z]|$)');

  /// وقت آخر سقوطٍ كما يكتبه الجهاز «2026/12/25 17:31:07+03:00» ⇒ لحظةٌ مطلقة؛ و«-» وما لا يُقرأ `null`. وما قبل إقلاع
  /// الأولت ([uptime]) أو في المستقبل مرفوض: الجدول يُمسح بالإقلاع، والجهاز يُقلع على ساعة ‏2022 حتى تُضبط — فتاريخٌ
  /// كهذا ليس وقت سقوط.
  @visibleForTesting
  static DateTime? downAtFrom(Varbind? vb, {Duration? uptime, DateTime? now}) {
    final t = _text(vb);
    final m = t == null ? null : _stamp.firstMatch(t);
    if (m == null) return null;
    int g(int i) => int.parse(m.group(i)!);
    if (g(2) < 1 || g(2) > 12 || g(3) < 1 || g(3) > 31 || g(4) > 23 || g(5) > 59 || g(6) > 59) return null;
    var utc = DateTime.utc(g(1), g(2), g(3), g(4), g(5), g(6));
    final off = Duration(hours: g(8), minutes: g(9));
    utc = m.group(7) == '-' ? utc.add(off) : utc.subtract(off);
    final ref = (now ?? DateTime.now()).toUtc();
    const slack = Duration(minutes: 10);
    if (utc.isAfter(ref.add(slack))) return null;
    if (uptime != null ? utc.isBefore(ref.subtract(uptime + slack)) : utc.year < 2024) return null;
    return utc.toLocal();
  }

  static final _stamp = RegExp(r'^(\d{4})/(\d{2})/(\d{2}) (\d{2}):(\d{2}):(\d{2})([+-])(\d{2}):(\d{2})$');

  /// اسم المنفذ من جدول المصنّع: بايتاتٌ حتّى أوّل صفر («PON01» ثمّ صفر).
  static String? _portName(Varbind? vb) {
    if (vb == null || vb.isAbsent || vb.rawTag != 0x04) return null;
    final end = vb.rawBytes.indexOf(0);
    final b = end < 0 ? vb.rawBytes : vb.rawBytes.sublist(0, end);
    final t = String.fromCharCodes(b.where((c) => c >= 0x20 && c < 0x7f)).trim();
    return t.isEmpty ? null : t;
  }

  /// حالة منفذٍ في جدول المصنّع: **2 يعمل · 1 مفصول** (عكس IF-MIB — طوبقت بـifOperStatus). الغائب `null`.
  @visibleForTesting
  static bool? vendorPortUp(Varbind? vb) =>
      (vb == null || vb.isAbsent || !vb.isNumeric) ? null : vb.asInt == 2;

  static int _intOf(Map<String, Varbind> m, String oid) {
    final vb = m[oid];
    return (vb == null || vb.isAbsent || !vb.isNumeric) ? 0 : vb.asInt;
  }

  /// «PON01» ← منفذ PON ‏1. و«GE01»/«XGE01» ← صعود «GE1»/«XGE1» كما يكتبها جدول المنافذ في الجهاز. وغيرها يُهمل.
  static final _rePon = RegExp(r'^PON0*(\d+)$', caseSensitive: false);
  static final _reUplink = RegExp(r'^(X?GE|10GE|TE|SFP)0*(\d+)$', caseSensitive: false);

  /// يبني اللقطة من قراءاتٍ خام (نقيّ — للاختبار): المنافذ، ثمّ الـONU مرتّبةً وعدّ كلّ منفذ.
  @visibleForTesting
  static VsolOltStats buildStats({
    required OltProfile profile,
    required List<VsolIfRow> ports,
    required Map<int, bool> status,
    Map<int, String> macs = const {},
    Map<int, String> names = const {},
    Map<int, String> serials = const {},
    Map<int, String> downCauses = const {},
    Map<int, DateTime> lastDowns = const {},
    bool gpon = false,
    String? sysDescr,
    String? sysName,
    Duration? uptime,
    DateTime? rxAt,
    DateTime? txAt,
  }) {
    final tech = gpon ? VsolPonTechnology.gpon : VsolPonTechnology.epon;
    final pons = <VsolPonPort>[];
    final uplinks = <VsolUplink>[];
    final ifNames = <int, String>{};
    for (final r in ports) {
      final p = _rePon.firstMatch(r.name.trim());
      final u = _reUplink.firstMatch(r.name.trim());
      if (p != null) {
        pons.add(VsolPonPort(
            index: r.index, slot: 0, port: int.parse(p.group(1)!), up: r.up, rxBytes: r.rxBytes, txBytes: r.txBytes, technology: tech));
      } else if (u != null) {
        uplinks.add(VsolUplink(
          index: r.index,
          name: '${u.group(1)!.toUpperCase()}${int.parse(u.group(2)!)}',
          up: r.up,
          speedMbps: r.speedMbps,
          rxBytes: r.rxBytes,
          txBytes: r.txBytes,
        ));
      } else {
        continue;
      }
      ifNames[r.index] = r.name;
    }
    final idx = status.keys.toList()..sort();
    final onus = [
      for (final i in idx)
        VsolOnu(
          ifIndex: i,
          slot: 0,
          ponPort: ponOf(i),
          onuId: onuOf(i),
          online: status[i]!,
          mac: macs[i],
          name: names[i],
          technology: isGpon(i) ? VsolPonTechnology.gpon : VsolPonTechnology.epon,
          serial: serials[i],
          vendor: vendorOfSerial(serials[i]),
          downCause: downCauses[i],
          lastDownAt: lastDowns[i],
        ),
    ];
    for (final o in onus) {
      ifNames[o.ifIndex] = o.label;
    }
    pons.sort((a, b) => a.port.compareTo(b.port));
    return VsolOltStats(
      sysDescr: sysDescr,
      sysName: sysName,
      uptime: uptime,
      uplinks: uplinks,
      ponPorts: [
        for (final p in pons)
          p.withCounts(
            onuTotal: onus.where((o) => o.ponPort == p.port).length,
            onuOnline: onus.where((o) => o.ponPort == p.port && o.online).length,
          ),
      ],
      onus: onus,
      // IF-MIB: ‏٣٢ بت دائماً — لا نسأل عن ٦٤ أصلاً، ولا تُدفع مهلتها لتُتعلَّم. ومنافذ جدول المصنّع عدّاداتها ‏٦٤ بت.
      narrowCounters: !ports.any((r) => isVendorPort(r.index)),
      rxAt: rxAt,
      txAt: txAt,
      profile: profile,
      ifNames: Map.unmodifiable(ifNames),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // القراءة — GET وحده
  // ═══════════════════════════════════════════════════════════

  /// كلّ [oids] بدفعات GET. [strict]: دفعةٌ لا تُجيب ⇒ `null` للكلّ (قراءةٌ ناقصة لا تُعرض كأنّها كاملة)؛ وإلّا
  /// تُتجاوز وحدها ويُرجع ما أجاب — و`null` إن لم تُجب دفعةٌ واحدة.
  static Future<Map<String, Varbind>?> _getAll(
    HsgqGet get,
    List<String> oids, {
    bool strict = false,
    bool Function()? isCancelled,
    int tries = 1,
  }) async {
    final out = <String, Varbind>{};
    var answered = oids.isEmpty;
    for (var s = 0; s < oids.length; s += _perGet) {
      if (isCancelled?.call() == true) return strict ? null : (answered ? out : null);
      final chunk = oids.sublist(s, math.min(s + _perGet, oids.length));
      for (var left = tries;; left--) {
        try {
          for (final vb in await get(chunk)) {
            out[vb.oid] = vb;
          }
          answered = true;
          break;
        } catch (_) {
          if (left > 1 && isCancelled?.call() != true) continue;
          if (strict) return null;
          break;
        }
      }
    }
    return answered ? out : null;
  }

  /// محاولات الدفعة الواحدة: اثنتان لتخطيط GPON — وكيل G08R يُسقط نحو ٤٪ من الطلبات بلا جواب (مقيس حيّاً: ‏18 من 432، والـping
  /// على الخطّ نفسه ‏٠٫٨٪)، فدفعةٌ واحدة ضائعة لا تُسقط قراءةً كاملة. وEPON محاولةٌ واحدة كما كان.
  static int _triesFor(Iterable<int> idx) => idx.any(isGpon) ? _gponTries : 1;
  static const _gponTries = 2;

  /// مسح مواضع كثيرة بدفعاتٍ متوازية (تخطيط GPON): [width] طلباتٍ في الطريق معاً، وكلّ دفعةٍ بمحاولتين. `null` = دفعةٌ
  /// لم تُجب بعد محاولتيها (قراءةٌ ناقصة لا تُعرض كأنّها كاملة) أو أُلغي.
  ///
  /// مقيسٌ حيّاً على G08R عبر خطٍّ زمن ردّه ١٥٠ مللي: ‏٣٢ دفعةً بالتتابع ≈ ٧ث، وبأربعٍ في الطريق ≈ ٠٫٧ث — والوكيل يُجيب
  /// الأربع في زمن الواحدة.
  static Future<Map<String, Varbind>?> _scanAll(
    HsgqGet get,
    List<String> oids, {
    required int per,
    int width = _scanWidth,
    bool Function()? isCancelled,
  }) async {
    final chunks = [
      for (var s = 0; s < oids.length; s += per) oids.sublist(s, math.min(s + per, oids.length)),
    ];
    final out = <String, Varbind>{};
    var next = 0;
    var failed = false;
    Future<void> worker() async {
      while (!failed) {
        if (isCancelled?.call() == true) {
          failed = true;
          return;
        }
        final k = next++;
        if (k >= chunks.length) return;
        for (var left = _gponTries;; left--) {
          try {
            for (final vb in await get(chunks[k])) {
              out[vb.oid] = vb;
            }
            break;
          } catch (_) {
            if (left > 1 && !failed) continue;
            failed = true;
            return;
          }
        }
      }
    }

    await Future.wait([for (var w = 0; w < math.min(width, chunks.length); w++) worker()]);
    return failed ? null : out;
  }

  static const _scanWidth = 3;

  /// حالة كلّ ONU موجودة (فهرس ← متّصل؟) بسؤال كلّ موضعٍ ممكن: ١..٦٤ لكلّ منفذ، وإلى ١٢٨ لمنفذٍ بلغ آخر الـ٦٤.
  /// الموضع الفارغ يُجاب «غير موجود» فوراً — مقيس: ٢٥٦ موضعاً في ١٧٠ مللي. `null` = دفعةٌ لم تُجب.
  static Future<Map<int, bool>?> scanOnus(HsgqGet get, int pons, {bool Function()? isCancelled}) async {
    Future<Map<int, bool>?> scan(List<int> idx) async {
      final got = await _getAll(get, [for (final i in idx) statusOid(i)], strict: true, isCancelled: isCancelled);
      if (got == null) return null;
      final out = <int, bool>{};
      for (final i in idx) {
        final on = onlineFrom(got[statusOid(i)]);
        if (on != null) out[i] = on;
      }
      return out;
    }

    final out = await scan([
      for (var p = 1; p <= pons; p++)
        for (var o = 1; o <= _maxOnu; o++) onuIndex(p, o),
    ]);
    if (out == null) return null;
    final wide = {for (final i in out.keys) if (onuOf(i) > _maxOnu - 8) ponOf(i)}.toList()..sort();
    if (wide.isNotEmpty) {
      final more = await scan([
        for (final p in wide)
          for (var o = _maxOnu + 1; o <= _wideMaxOnu; o++) onuIndex(p, o),
      ]);
      if (more == null) return null;
      out.addAll(more);
    }
    return out;
  }

  /// حالة كلّ ONT في تخطيط GPON (فهرسٌ بـ[gponBit] ← متّصل؟): كلّ موضعٍ ‏0..127 لكلّ منفذ. `null` = دفعةٌ لم تُجب.
  static Future<Map<int, bool>?> scanOnts(HsgqGet get, int pons, {bool Function()? isCancelled}) async {
    final idx = [
      for (var p = 1; p <= pons; p++)
        for (var o = 0; o < _maxOnt; o++) ontIndex(p, o),
    ];
    final got = await _scanAll(get, [for (final i in idx) statusOid(i)], per: _perScanGpon, isCancelled: isCancelled);
    if (got == null) return null;
    final out = <int, bool>{};
    for (final i in idx) {
      final on = onlineFrom(got[statusOid(i)]);
      if (on != null) out[i] = on;
    }
    return out;
  }

  /// هل يكشف الجهاز جدول الـONT (تخطيط GPON)؟ «غير موجود في الوكيل» (noSuchObject) = لا جدول؛ وأيّ جوابٍ آخر — قيمةٌ أو
  /// «لا صفّ هنا» — جدولٌ موجود. وما لم يُجب = لا (فيُسلك طريق EPON كما كان).
  static Future<bool> _hasOntTable(HsgqGet get) async {
    final probe = statusOid(ontIndex(1, 0));
    final vb = (await _getAll(get, [probe], tries: _gponTries))?[probe];
    return vb != null && vb.rawTag != 0x80;
  }

  /// حالة ONU بعينها (وضع الفنّي و«التقط بالفصل»): ما أجاب وحده — الغائب لا يُملأ.
  static Future<Map<int, bool>?> statusOf(HsgqGet get, Iterable<int> idx, {bool Function()? isCancelled}) async {
    final want = idx.toSet().toList()..sort();
    final got =
        await _getAll(get, [for (final i in want) statusOid(i)], isCancelled: isCancelled, tries: _triesFor(want));
    if (got == null) return null;
    return {
      for (final i in want)
        if (onlineFrom(got[statusOid(i)]) != null) i: onlineFrom(got[statusOid(i)])!,
    };
  }

  /// ماك كلّ ONU واسمها المكتوب (لا الافتراضيّ). للمفصولة أيضاً: الماك هويّتها المسجّلة في الجهاز، لا ماكٌ «قديم»
  /// تعلّمه — ١٠٠ ماك مختلفة لمئة موضع على أولت المالك.
  static Future<({Map<int, String> macs, Map<int, String> names})> details(
    HsgqGet get,
    Iterable<int> idx, {
    bool Function()? isCancelled,
  }) async {
    final want = idx.toSet().toList()..sort();
    final got = await _getAll(get, [for (final i in want) ...[macOid(i), nameOid(i)]], isCancelled: isCancelled) ?? const {};
    final macs = <int, String>{};
    final names = <int, String>{};
    for (final i in want) {
      final vb = got[macOid(i)];
      final m = (vb == null || vb.isAbsent || vb.rawTag != 0x04) ? null : BdcomEpon.macOfBytes(vb.rawBytes);
      if (m != null) macs[i] = m;
      final n = nameFrom(got[nameOid(i)]);
      if (n != null) names[i] = n;
    }
    return (macs: macs, names: names);
  }

  /// هويّة كلّ ONT في تخطيط GPON: رقمها التسلسليّ (للمفصولة أيضاً — هويّتها المسجّلة في الجهاز) واسمها المكتوب، وسبب
  /// آخر سقوطٍ ووقته. ما لا يُقرأ يغيب.
  static Future<({Map<int, String> serials, Map<int, String> names, Map<int, String> causes, Map<int, DateTime> downs})>
      ontDetails(HsgqGet get, Iterable<int> idx, {Duration? uptime, bool Function()? isCancelled}) async {
    final want = idx.where(isGpon).toSet().toList()..sort();
    final got = await _getAll(
            get, [for (final i in want) ...[serialOid(i), nameOid(i), downAtOid(i), downCauseOid(i)]],
            isCancelled: isCancelled, tries: _gponTries) ??
        const {};
    final serials = <int, String>{};
    final names = <int, String>{};
    final causes = <int, String>{};
    final downs = <int, DateTime>{};
    for (final i in want) {
      final sn = serialFrom(got[serialOid(i)]);
      if (sn != null) serials[i] = sn;
      final n = nameFrom(got[nameOid(i)]);
      if (n != null) names[i] = n;
      final c = downCauseFrom(got[downCauseOid(i)]);
      if (c != null) causes[i] = c;
      final t = downAtFrom(got[downAtOid(i)], uptime: uptime);
      if (t != null) downs[i] = t;
    }
    return (serials: serials, names: names, causes: causes, downs: downs);
  }

  /// سبب آخر سقوطٍ ووقته لـONT بعينها (ما فصل للتوّ) — الغائب لا يُملأ.
  static Future<({Map<int, String> causes, Map<int, DateTime> downs})> downOf(HsgqGet get, Iterable<int> idx,
      {Duration? uptime}) async {
    final want = idx.where(isGpon).toSet().toList()..sort();
    final got =
        await _getAll(get, [for (final i in want) ...[downAtOid(i), downCauseOid(i)]], tries: _gponTries) ?? const {};
    final causes = <int, String>{};
    final downs = <int, DateTime>{};
    for (final i in want) {
      final c = downCauseFrom(got[downCauseOid(i)]);
      if (c != null) causes[i] = c;
      final t = downAtFrom(got[downAtOid(i)], uptime: uptime);
      if (t != null) downs[i] = t;
    }
    return (causes: causes, downs: downs);
  }

  /// أسماء الـONU المكتوبة وحدها (شبكة الألياف). `null` = لم يُجب.
  static Future<Map<int, String>?> names(HsgqGet get, Iterable<int> idx, {bool Function()? isCancelled}) async {
    final want = idx.toSet().toList()..sort();
    final got = await _getAll(get, [for (final i in want) nameOid(i)], isCancelled: isCancelled, tries: _triesFor(want));
    if (got == null) return null;
    return {
      for (final i in want)
        if (nameFrom(got[nameOid(i)]) != null) i: nameFrom(got[nameOid(i)])!,
    };
  }

  /// صانع الـONU («HWTC») ورمز طرازها («145C631») — يبقيان للمفصولة من آخر تسجيل، ويغيبان عمّا لم يُسجَّل قطّ.
  static Future<Map<int, BdcomOnuReading>> identities(HsgqGet get, Iterable<int> idx, {bool Function()? isCancelled}) async {
    final want = idx.toSet().toList()..sort();
    final got = await _getAll(get, [for (final i in want) ...[vendorOid(i), modelOid(i)]],
            isCancelled: isCancelled, tries: _triesFor(want)) ??
        const {};
    final out = <int, BdcomOnuReading>{};
    for (final i in want) {
      final r = BdcomOnuReading(vendor: _text(got[vendorOid(i)]), module: _text(got[modelOid(i)]));
      if (!r.isEmpty) out[i] = r;
    }
    return out;
  }

  /// قراءات الضوء للمتّصلة: الاستقبال والإرسال والجهد والحرارة. المفصولة بلا صفٍّ في الجدول أصلاً — فلا تُسأل.
  static Future<Map<int, BdcomOnuReading>> readings(HsgqGet get, Iterable<int> online, {bool Function()? isCancelled}) async {
    final want = online.toSet().toList()..sort();
    const cols = [_colRx, _colTx, _colVolt, _colTemp];
    final got = await _getAll(get, [for (final i in want) for (final c in cols) opticsOid(c, i)],
            isCancelled: isCancelled, tries: _triesFor(want)) ??
        const {};
    final out = <int, BdcomOnuReading>{};
    for (final i in want) {
      final r = readingFrom(got[opticsOid(_colRx, i)], got[opticsOid(_colTx, i)], got[opticsOid(_colVolt, i)],
          got[opticsOid(_colTemp, i)]);
      if (r != null) out[i] = r;
    }
    return out;
  }

  /// عمود الاستقبال وحده (شبكة الألياف، كلّ دقيقة). `null` = لم يُجب.
  static Future<Map<int, double>?> rxOnly(HsgqGet get, Iterable<int> online, {bool Function()? isCancelled}) async {
    final want = online.toSet().toList()..sort();
    if (want.isEmpty) return const {};
    final got = await _getAll(get, [for (final i in want) opticsOid(_colRx, i)],
        isCancelled: isCancelled, tries: _triesFor(want));
    if (got == null) return null;
    return {
      for (final i in want)
        if (rxFrom(got[opticsOid(_colRx, i)]) != null) i: rxFrom(got[opticsOid(_colRx, i)])!,
    };
  }

  /// المعالج ٪. ما لا يُجاب `null`.
  static Future<BdcomChassis> chassis(HsgqGet get) async {
    final got = await _getAll(get, const [cpuOid]);
    final vb = got?[cpuOid];
    final cpu = (vb == null || vb.isAbsent || !vb.isNumeric || vb.asInt < 0 || vb.asInt > 100) ? null : vb.asInt;
    return BdcomChassis(cpuPct: cpu);
  }

  /// منافذ الجهاز من IF-MIB بالـGET: ‏١..[count] (المنافذ أوّل الجدول — PON ثمّ GE ثمّ XGE، وبعدها صفوف الـONU التي لا
  /// نقرؤها). `null` = لم يُجب.
  static Future<({List<VsolIfRow> rows, DateTime? rxAt, DateTime? txAt})?> ports(
    HsgqGet get,
    int count, {
    bool counters = false,
  }) async {
    final idx = [for (var i = 1; i <= count; i++) i];
    final base = await _getAll(get, [for (final i in idx) ...['$_ifDescr.$i', '$_ifOper.$i', '$_ifHighSpeed.$i']], strict: true);
    if (base == null) return null;
    Map<String, Varbind> inOct = const {}, outOct = const {};
    DateTime? rxAt, txAt;
    // لا اسم واجهةٍ واحد أجاب (تخطيط GPON: IF-MIB لا يُجيب GET) ⇒ لا تُسأل عدّاداتها — أربع دفعاتٍ بلا جواب نافع.
    final named = idx.any((i) {
      final d = base['$_ifDescr.$i'];
      return d != null && !d.isAbsent;
    });
    if (counters && named) {
      final a = await _getAll(get, [for (final i in idx) '$_ifIn32.$i']);
      rxAt = a == null ? null : DateTime.now();
      final b = await _getAll(get, [for (final i in idx) '$_ifOut32.$i']);
      txAt = b == null ? null : DateTime.now();
      inOct = a ?? const {};
      outOct = b ?? const {};
    }
    int intOf(Map<String, Varbind> m, String oid) {
      final vb = m[oid];
      return (vb == null || vb.isAbsent || !vb.isNumeric) ? 0 : vb.asInt;
    }

    final rows = <VsolIfRow>[];
    for (final i in idx) {
      final d = base['$_ifDescr.$i'];
      if (d == null || d.isAbsent || d.rawTag != 0x04) continue;
      final name = String.fromCharCodes(d.rawBytes.where((c) => c >= 0x20 && c < 0x7f)).trim();
      if (name.isEmpty) continue;
      rows.add(VsolIfRow(
        index: i,
        name: name,
        up: intOf(base, '$_ifOper.$i') == 1,
        mac: null,
        speedMbps: intOf(base, '$_ifHighSpeed.$i'),
        rxBytes: intOf(inOct, '$_ifIn32.$i'),
        txBytes: intOf(outOct, '$_ifOut32.$i'),
      ));
    }
    return (rows: rows, rxAt: rxAt, txAt: txAt);
  }

  /// منافذ الجهاز من **جدول المصنّع** بالـGET (تخطيط GPON — IF-MIB هناك لا يُجيب GET): ‏١..[count] بالاسم والسرعة
  /// والحالة، وعدّاداتها ‏٦٤ بت من جدول الإحصاء. فهرس كلّ منفذٍ [portIndex]. `null` = لم يُجب.
  static Future<({List<VsolIfRow> rows, DateTime? rxAt, DateTime? txAt})?> vendorPorts(
    HsgqGet get,
    int count, {
    bool counters = false,
  }) async {
    final idx = [for (var n = 1; n <= count; n++) portIndex(n)];
    final base = await _getAll(
        get, [for (final p in idx) ...[portNameOid(p), portOperOid(p), portSpeedOid(p)]],
        strict: true, tries: _gponTries);
    if (base == null) return null;
    Map<String, Varbind> inOct = const {}, outOct = const {};
    DateTime? rxAt, txAt;
    if (counters) {
      final a = await _getAll(get, [for (final p in idx) portRxOid(p)]);
      rxAt = a == null ? null : DateTime.now();
      final b = await _getAll(get, [for (final p in idx) portTxOid(p)]);
      txAt = b == null ? null : DateTime.now();
      inOct = a ?? const {};
      outOct = b ?? const {};
    }
    final rows = <VsolIfRow>[];
    for (final p in idx) {
      final name = _portName(base[portNameOid(p)]);
      if (name == null) continue;
      rows.add(VsolIfRow(
        index: p,
        name: name,
        up: vendorPortUp(base[portOperOid(p)]) ?? false,
        mac: null,
        speedMbps: _intOf(base, portSpeedOid(p)),
        rxBytes: _intOf(inOct, portRxOid(p)),
        txBytes: _intOf(outOct, portTxOid(p)),
      ));
    }
    return (rows: rows, rxAt: rxAt, txAt: txAt);
  }

  /// عدّادات منافذ جدول المصنّع فوق آخر بنية (نبضة الترفك): ما لم يُجب يبقى كما كان. `null` = لا منفذ في [previous] من
  /// جدول المصنّع (أولت EPON يقرأ عدّاداته من IF-MIB كما كان).
  static Future<VsolOltStats?> refreshPortCounters(HsgqGet get, VsolOltStats previous) async {
    final idx = [
      for (final p in previous.ponPorts)
        if (isVendorPort(p.index)) p.index,
      for (final u in previous.uplinks)
        if (isVendorPort(u.index)) u.index,
    ];
    if (idx.isEmpty) return null;
    final a = await _getAll(get, [for (final p in idx) portRxOid(p)]);
    final rxAt = DateTime.now();
    final b = await _getAll(get, [for (final p in idx) portTxOid(p)]);
    final txAt = DateTime.now();
    if (a == null && b == null) return previous;
    int? v(Map<String, Varbind>? m, String oid) {
      final vb = m?[oid];
      return (vb == null || vb.isAbsent || !vb.isNumeric) ? null : vb.asInt;
    }

    return previous.copyWith(
      rxAt: rxAt,
      txAt: txAt,
      uplinks: [
        for (final u in previous.uplinks)
          u.withBytes(v(a, portRxOid(u.index)) ?? u.rxBytes, v(b, portTxOid(u.index)) ?? u.txBytes),
      ],
      ponPorts: [
        for (final p in previous.ponPorts)
          p.withBytes(v(a, portRxOid(p.index)) ?? p.rxBytes, v(b, portTxOid(p.index)) ?? p.txBytes),
      ],
    );
  }

  /// لقطةٌ كاملة البنية: المنافذ، ثمّ حالة كلّ ONU، ثمّ ماكها واسمها — ونشرٌ بعد كلّ مرحلة. يرمي [VsolException] لما
  /// يمنع لقطةً صادقة (لا جداول أولت، أو منافذ أو حالةٌ لم تُجب كاملة) فتبقى آخر قراءةٍ صحيحة معروضة.
  static Future<VsolOltStats> fetchStats(
    HsgqGet get, {
    required OltProfile profile,
    String? sysDescr,
    String? sysName,
    Duration? uptime,
    bool withCounters = false,
    void Function(VsolOltStats partial)? onPartialReady,
    String? host,
  }) async {
    // برمجيّةٌ قديمة بدخول صفحةٍ محفوظ: القائمة تُطلب الآن فتتوازى مع المنافذ ([HsgqWeb.prefetch]) — ٧ ث ⇒ ~٤ ث حيّاً.
    if (host != null) HsgqWeb.prefetch(host);
    final id = await _getAll(get, const [ponCountOid, portCountOid, firmwareOid], strict: true);
    final pons = _count(id?[ponCountOid], 64);
    final count = _count(id?[portCountOid], 256);
    if (id == null || pons == null || count == null) {
      throw VsolException('جهاز HSGQ لا يكشف جداول الأولت — تأكّد أنّه أولت EPON وأنّ SNMP مفعّل للقراءة');
    }
    final fw = firmwareFrom(id[firmwareOid]);
    final descr = [
      if (sysDescr != null && sysDescr.trim().isNotEmpty) sysDescr.trim(),
      if (fw != null) fw,
    ].join(' · ');
    var pr = await ports(get, count, counters: withCounters);
    if (pr == null) throw VsolException('تعذّرت قراءة منافذ الأولت — لم يُجب الجهاز');
    // تخطيط الجداول: EPON كما كان، أو GPON ([gponBit]) — يُعرف من الجهاز نفسه لا من اسمه.
    var gpon = false;
    VsolOltStats snap(
      Map<int, bool> status, {
      Map<int, String> macs = const {},
      Map<int, String> names = const {},
      Map<int, String> serials = const {},
      Map<int, String> causes = const {},
      Map<int, DateTime> downs = const {},
    }) =>
        buildStats(
          profile: profile,
          ports: pr!.rows,
          status: status,
          macs: macs,
          names: names,
          serials: serials,
          downCauses: causes,
          lastDowns: downs,
          gpon: gpon,
          sysDescr: descr.isEmpty ? null : descr,
          sysName: sysName,
          uptime: uptime,
          rxAt: pr.rxAt,
          txAt: pr.txAt,
        );
    var early = snap(const {});
    if (early.ponPorts.isEmpty) {
      // ٢٥ ديسمبر (HSGQ-G08R): IF-MIB لا يُجيب GET — المنافذ من جدول المصنّع، ثمّ يُسأل الجهاز أيكشف جدول الـONT.
      final vp = await vendorPorts(get, count, counters: withCounters);
      if (vp != null && vp.rows.any((r) => _rePon.hasMatch(r.name.trim()))) {
        pr = vp;
        gpon = await _hasOntTable(get);
        early = snap(const {});
      }
    }
    if (early.ponPorts.isEmpty) throw VsolException('قراءةٌ ناقصة: لم تظهر منافذ PON في جدول الواجهات');
    onPartialReady?.call(early);
    final status = gpon ? await scanOnts(get, pons) : await scanOnus(get, pons);
    if (status == null) throw VsolException('قراءةٌ ناقصة: لم يُجب الأولت بحالة كلّ الـONU');
    // ١٦ نوفمبر (HSGQ-E04 ببرمجيّة V3.0.18): لا ONU في أيّ موضع — أهو أولتٌ فارغ («noSuchInstance» لكلّ موضع) أم أولتٌ لا جدول
    // له أصلاً («noSuchObject»)؟ الثاني تُملأ قائمته من صفحته ([HsgqWeb]) — وإن لم يُسجَّل دخولها أو فشل فرسالةٌ تقول ما يلزم،
    // لا «٠ مشترك» على أولتٍ يخدم مئة.
    if (!gpon && status.isEmpty) {
      final probe = statusOid(onuIndex(1, 1));
      final vb = (await _getAll(get, [probe]))?[probe];
      if (vb != null && vb.rawTag == 0x80) {
        final viaWeb = host != null && HsgqWeb.has(host);
        throw VsolException(viaWeb
            ? 'تعذّرت قراءة قائمة الـONU من صفحة الأولت: ${HsgqWeb.issueFor(host) ?? 'لم تردّ'}'
            : 'هذا الأولت (HSGQ ببرمجيّةٍ قديمة) لا يكشف قائمة الـONU عبر SNMP — أضف «دخول صفحة الأولت» '
                '(اسم المستخدم وكلمة المرور) في تعديل الجهاز فيقرؤها التطبيق من صفحته');
      }
    }
    onPartialReady?.call(snap(status));
    if (gpon) {
      final d = await ontDetails(get, status.keys, uptime: uptime);
      if (kDebugMode) {
        debugPrint('══════ HSGQ OLT (GPON) ══════');
        debugPrint('  $descr · pon ${early.ponPorts.length} · ont ${status.length} '
            '(${status.values.where((v) => v).length} متّصل) · SN ${d.serials.length}');
      }
      return snap(status, names: d.names, serials: d.serials, causes: d.causes, downs: d.downs);
    }
    final d = await details(get, status.keys);
    if (kDebugMode) {
      debugPrint('══════ HSGQ OLT ══════');
      debugPrint('  $descr · pon ${early.ponPorts.length} · onu ${status.length} '
          '(${status.values.where((v) => v).length} متّصل) · ماك ${d.macs.length}');
    }
    return snap(status, macs: d.macs, names: d.names);
  }

  /// الحالة وحدها فوق آخر بنية: كلّ موضعٍ ممكن (فتظهر ONU سُجّلت للتوّ في [unknown] فيُعيد المستدعي البنية) وحالة
  /// المنافذ. `null` = لم يُجب كاملاً — تبقى آخر قراءةٍ صحيحة.
  static Future<({VsolOltStats stats, int unknown})?> refreshStatus(HsgqGet get, VsolOltStats previous) async {
    var pons = previous.ponPorts.fold<int>(0, (m, p) => math.max(m, p.port));
    if (pons == 0) {
      final id = await _getAll(get, const [ponCountOid], strict: true);
      pons = _count(id?[ponCountOid], 64) ?? 0;
    }
    if (pons == 0) return null;
    final gpon = previous.ponPorts.isNotEmpty
        ? previous.ponPorts.first.technology == VsolPonTechnology.gpon
        : previous.onus.any((o) => isGpon(o.ifIndex));
    final status = gpon ? await scanOnts(get, pons) : await scanOnus(get, pons);
    if (status == null) return null;
    final oper = <int, bool>{...status};
    final portIdx = [for (final p in previous.ponPorts) p.index, for (final u in previous.uplinks) u.index];
    if (portIdx.isNotEmpty) {
      // منفذٌ من جدول المصنّع (تخطيط GPON) تُسأل حالته هناك (2 يعمل)، وواجهة IF-MIB كما كانت (1 يعمل).
      String operOid(int i) => isVendorPort(i) ? portOperOid(i) : '$_ifOper.$i';
      final got = await _getAll(get, [for (final i in portIdx) operOid(i)],
          strict: true, tries: portIdx.any(isVendorPort) ? _gponTries : 1);
      if (got == null) return null;
      for (final i in portIdx) {
        final vb = got[operOid(i)];
        if (isVendorPort(i)) {
          final up = vendorPortUp(vb);
          if (up != null) oper[i] = up;
        } else if (vb != null && !vb.isAbsent && vb.isNumeric) {
          oper[i] = vb.asInt == 1;
        }
      }
    }
    final applied = VsolOltApi.applyStatus(previous, oper);
    if (applied == null || !gpon) return applied;
    // ما فصل للتوّ: سببه ووقته الجديدان (وإلّا بقي سقوطٌ قديمٌ معروضاً كأنّه هذا).
    final was = {for (final o in previous.onus) o.ifIndex: o.online};
    final dropped = [
      for (final o in applied.stats.onus)
        if (!o.online && was[o.ifIndex] == true) o.ifIndex,
    ];
    if (dropped.isEmpty) return applied;
    final d = await downOf(get, dropped, uptime: previous.uptime);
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
                lastDownAt: d.downs[o.ifIndex],
              )
            : o,
    ];
    return (stats: applied.stats.copyWith(onus: onus), unknown: applied.unknown);
  }
}
