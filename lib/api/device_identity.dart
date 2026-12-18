import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/net/device_net.dart';
import 'mikrotik_api.dart';
import 'mikrotik_binary_api.dart';
import 'olt_profile.dart';
import 'snmp_client.dart';
import 'ubnt_api.dart';

/// «اسم الجهاز من الجهاز» — شاشة «اكتشاف الأجهزة» (١٣ ديسمبر ٢٠٢٦، المالك: «اريد يجلب اسم الجهاز تلقائي او اختياري بحيث
/// التلقائي ياخذ اسم الجهاز device name»).
///
/// ما قيس على أجهزةٍ حقيقيّة قبل البناء (عبر غرفة الـVPN الدائمة، ١٣ ديسمبر):
/// - **بلا دخول** قليلٌ يجيب عبر شبكةٍ موجَّهة: اكتشاف يوبيكويتي (UDP 10001) ردّ ٣ من ٤٠ جهازاً يصلها TCP (airOS 6.1.7 و6.3.11
///   وairFiber 60 LR)، وSNMP بـ`public` ٤ من ٢٣ مايكروتك (`sysName` = الـidentity، مثل «Sector(1)»)، وMNDP (UDP 5678) ٠ من ٢٣.
///   على شبكة الوكيل نفسها يجيب أكثر — لذلك يُسأل أثناء الفحص، رخيصاً (رسالةٌ واحدة لكلّ طريقة)، ولا يُعتمد عليه وحده.
/// - **بالدخول** يجيب كلّ جهاز: الـidentity بأمرٍ واحد في RouterOS، و`/proc/sys/kernel/hostname` في airOS (قُرئ حيّاً على
///   NanoStation M5 وPowerBeam M5 وairFiber 60 LR وairFiber 4X — يطابق اسم الاكتشاف حيث أجاب).
/// - اسم المصنع ليس اسماً: أجابت الأجهزة الثلاثة بـ«PowerBeam» و«PowerBeam M5 400» و«airFiber 60 LR» = طرازها، والمايكروتك
///   الذي لم يُسمَّ بـ«MikroTik» ⇒ [DeviceNames.isFactoryDefault].

/// من أين جاء الاسم (أو العلامة وحدها: صفحة الويب).
enum DeviceIdentitySource { discovery, snmp, login, web }

/// ما يقوله الجهاز عن نفسه.
@immutable
class DeviceIdentity {
  const DeviceIdentity({
    this.name,
    this.reported,
    this.model,
    this.brand,
    this.mac,
    this.firmware,
    this.viaSnmp = false,
    required this.source,
  });

  /// يُبنى من الاسم كما أرسله الجهاز: يُنظَّف، واسم المصنع لا يُعدّ اسماً ([name] = null و[reported] يبقى).
  factory DeviceIdentity.fromReported({
    String? reported,
    String? model,
    String? platform,
    String? descr,
    String? brand,
    String? mac,
    String? firmware,
    bool viaSnmp = false,
    required DeviceIdentitySource source,
  }) {
    final r = DeviceNames.clean(reported);
    final m = DeviceNames.clean(model ?? platform, max: 100);
    final factory = r == null || DeviceNames.isFactoryDefault(r, model: m, platform: platform, descr: descr);
    return DeviceIdentity(
      name: factory ? null : r,
      reported: r,
      model: m,
      brand: brand,
      mac: mac,
      firmware: DeviceNames.clean(firmware, max: 100),
      viaSnmp: viaSnmp,
      source: source,
    );
  }

  /// الاسم الذي كتبه صاحب الجهاز فيه (Identity · Device Name · sysName) — null إن لم يُكتب أو كان اسم المصنع.
  final String? name;

  /// الاسم كما أرسله الجهاز وإن كان اسم المصنع («MikroTik» · «PowerBeam M5 400»).
  final String? reported;

  /// الطراز كما يقوله الجهاز («PowerBeam M5 400» · «RB912UAG-5HPnD» · «AIRSPAN-C5c»).
  final String? model;

  /// الصانع حين يحسمه الجهاز نفسه (ردّ اكتشاف يوبيكويتي، أو مؤسّسة `sysObjectID`) — null إن لم يُحسم.
  final String? brand;

  /// ماك الجهاز (اكتشاف يوبيكويتي) بصيغة `aa:bb:cc:dd:ee:ff`.
  final String? mac;
  final String? firmware;

  /// أجاب بـSNMP (بالـcommunity التي سُئل بها) — جهازٌ يُقرأ بـSNMP (ميموسا، روجي، الأولت) يُحفظ بطريقه.
  final bool viaSnmp;
  final DeviceIdentitySource source;

  /// قراءتان لجهازٍ واحد: ما في هذه يتقدّم، والناقص من [other].
  DeviceIdentity merge(DeviceIdentity? other) {
    if (other == null) return this;
    return DeviceIdentity(
      name: name ?? other.name,
      reported: reported ?? other.reported,
      model: model ?? other.model,
      brand: brand ?? other.brand,
      mac: mac ?? other.mac,
      firmware: firmware ?? other.firmware,
      viaSnmp: viaSnmp || other.viaSnmp,
      source: name != null || other.name == null ? source : other.source,
    );
  }

  @override
  String toString() =>
      'DeviceIdentity(name: $name, reported: $reported, model: $model, brand: $brand, snmp: $viaSnmp, source: ${source.name})';
}

/// أسماء الأجهزة: التنظيف، واسم المصنع، والاسم الذي يُحفظ.
class DeviceNames {
  DeviceNames._();

  /// أطول اسمٍ يُؤخذ من الجهاز (الخادم يقبل ٢٠٠؛ ما بعد ٦٤ لا يُقرأ في القائمة).
  static const maxLength = 64;

  /// نصّ الجهاز ← اسمٌ نظيف: بلا محارف تحكّم (حشو NUL في برمجيّات الأولت)، ولا مسافاتٍ مكرّرة، ولا علامتَي تنصيص حوله،
  /// وبطولٍ أقصى. فارغٌ ⇒ null.
  static String? clean(String? s, {int max = maxLength}) {
    if (s == null) return null;
    var t = s.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.length >= 2 && t.startsWith('"') && t.endsWith('"')) t = t.substring(1, t.length - 1).trim();
    if (t.isEmpty) return null;
    if (t.length > max) t = t.substring(0, max).trim();
    return t;
  }

  /// أسماءٌ يضعها المصنع أو البرمجيّة — لا تميّز جهازاً عن جهاز.
  static const _generic = <String>{
    'mikrotik', 'routeros', 'ubnt', 'ubiquiti', 'airos', 'unifi', 'edgeswitch', 'edgerouter', 'airfiber', 'airmax',
    'mimosa', 'airspan', 'ruijie', 'reyee', 'cisco', 'switch', 'router', 'bdcom', 'vsol', 'hsgq', 'c-data', 'cdata',
    'huawei', 'ma5608t', 'ma5683t', 'ma5600t',
    'olt', 'epon', 'gpon', 'epon olt', 'gpon olt', 'gepon olt', 'easypath series pon switch access', 'openwrt',
    'localhost', 'default', 'device', 'none', '(none)', 'linux',
  };

  /// [name] اسم المصنع: من القائمة العامّة، أو هو الطراز نفسه، أو مقدّمته («PowerBeam» من «PowerBeam M5 400» — airOS 6.1.7).
  static bool isFactoryDefault(String name, {String? model, String? platform, String? descr}) {
    final n = name.trim().toLowerCase();
    if (n.isEmpty || _generic.contains(n)) return true;
    for (final m in [model, platform, descr]) {
      final x = m?.trim().toLowerCase();
      if (x == null || x.isEmpty) continue;
      if (n == x) return true;
      if (n.length >= 4 && x.startsWith('$n ')) return true;
    }
    return false;
  }

  /// الرقم الأخير من العنوان («10.0.0.12» ⇒ «12»).
  static String lastOctet(String ip) => ip.split('.').last;

  /// الاسم الذي يُحفظ للجهاز:
  /// 1. ما كتبه المستخدم له ([manual]) يتقدّم كلّ شيء.
  /// 2. «من الجهاز» ([fromDevice]): اسمه كما كتبه صاحبه؛ أو اسم المصنع + رقمه الأخير («MikroTik 12» — مميَّزٌ ومفهوم)؛
  /// 3. وإلّا: البادئة + الرقم الأخير («جهاز 12»)، وبادئةٌ فارغة ⇒ [fallbackLabel] (اسم الصانع) + الرقم.
  static String compose({
    required String ip,
    String? manual,
    required bool fromDevice,
    DeviceIdentity? identity,
    required String prefix,
    required String fallbackLabel,
  }) {
    final m = clean(manual, max: 200);
    if (m != null) return m;
    final octet = lastOctet(ip);
    if (fromDevice && identity != null) {
      if (identity.name != null) return identity.name!;
      if (identity.reported != null) return '${identity.reported} $octet';
    }
    final p = prefix.trim();
    return '${p.isEmpty ? fallbackLabel : p} $octet';
  }
}

/// بروتوكول اكتشاف يوبيكويتي (الإصدار ١) — ما ترسله أداة الاكتشاف الرسميّة وما يجيب به airOS وairFiber وEdge.
///
/// الطلب أربعة بايتات `01 00 00 00` إلى UDP 10001؛ والردّ ‎`ver(1) cmd(1) len(2)`‎ ثمّ حقول ‎`type(1) len(2) value`‎. الحقول بردودٍ حقيقيّة
/// (١٣ ديسمبر): 0x0B الاسم · 0x0C الطراز المختصر («P5B-400») · 0x14 الطراز الكامل («PowerBeam M5 400») · 0x03 البرمجيّة ·
/// 0x01 الماك · 0x02 ماك + عنوان (قد يتكرّر، ومنها 169.254.x) · 0x0D الـSSID · 0x0A مدّة التشغيل.
class UbntDiscovery {
  UbntDiscovery._();

  static const port = 10001;
  static final Uint8List request = Uint8List.fromList(const [1, 0, 0, 0]);

  /// الردّ ← هويّة، أو null لما ليس ردّاً صالحاً (لا يرمي أبداً).
  static DeviceIdentity? parse(List<int> b) {
    if (b.length < 4 || b[0] != 1 || b[1] != 0) return null;
    final end = math.min(b.length, 4 + ((b[2] << 8) | b[3]));
    String? host, platform, model, fw, mac;
    var p = 4;
    while (p + 3 <= end) {
      final t = b[p];
      final l = (b[p + 1] << 8) | b[p + 2];
      p += 3;
      if (p + l > end) break;
      final v = b.sublist(p, p + l);
      p += l;
      switch (t) {
        case 0x0B:
          host ??= _text(v);
        case 0x0C:
          platform ??= _text(v);
        case 0x14:
          model ??= _text(v);
        case 0x03:
          fw ??= _text(v);
        case 0x01:
          if (l == 6) mac ??= _mac(v);
        case 0x02:
          if (l == 10) mac ??= _mac(v.sublist(0, 6));
      }
    }
    if (host == null && platform == null && model == null) return null;
    return DeviceIdentity.fromReported(
      reported: host,
      model: model ?? platform,
      platform: platform,
      brand: 'ubnt',
      mac: mac,
      firmware: fw,
      source: DeviceIdentitySource.discovery,
    );
  }
}

/// هويّة الجهاز من حقول النظام في SNMP (تجيب بها كلّ برمجيّةٍ فيها SNMP): الاسم `sysName` (الـidentity في RouterOS)، والوصف
/// `sysDescr`، وبصمة الصانع `sysObjectID`.
class SnmpIdentity {
  SnmpIdentity._();

  static const sysDescr = '1.3.6.1.2.1.1.1.0';
  static const sysObjectId = '1.3.6.1.2.1.1.2.0';
  static const sysName = '1.3.6.1.2.1.1.5.0';
  static const oids = [sysDescr, sysObjectId, sysName];

  /// اسم جهاز ميموسا كما في صفحته (BFIVE-MIB) — يُسأل في رسالةٍ ثانية لميموسا وحدها: سؤال مؤسّسةٍ غريبة في رسالة الحقول العامّة
  /// قد يُسقط الرسالة كلّها عند وكيلٍ ضعيف (أولت HSGQ يُسقط رسالةً فيها `ifHC*`).
  static const mimosaDeviceName = '1.3.6.1.4.1.43356.2.1.2.1.1.0';

  static DeviceIdentity? fromVarbinds(Iterable<Varbind> vbs, {String? preferredName}) {
    String? descr, objectId, name;
    for (final v in vbs) {
      if (v.isAbsent) continue;
      switch (v.oid) {
        case sysDescr:
          descr = DeviceNames.clean(_text(v.rawBytes), max: 200);
        case sysObjectId:
          objectId = v.asString;
        case sysName:
          name = _text(v.rawBytes);
      }
    }
    if (descr == null && objectId == null && name == null) return null;
    return DeviceIdentity.fromReported(
      reported: DeviceNames.clean(preferredName) ?? name,
      model: modelOf(objectId, descr),
      descr: descr,
      brand: brandOf(objectId, descr),
      viaSnmp: true,
      source: DeviceIdentitySource.snmp,
    );
  }

  /// رقم المؤسّسة من `sysObjectID` («1.3.6.1.4.1.14988.1» ⇒ «14988»).
  static String? enterpriseOf(String? objectId) =>
      RegExp(r'^\.?1\.3\.6\.1\.4\.1\.(\d+)').firstMatch(objectId?.trim() ?? '')?.group(1);

  /// الصانع من البصمة ثمّ الوصف — null إن لم يُحسم (يبقى تخمين المنفذ).
  static String? brandOf(String? objectId, String? descr) {
    // هواوي: المؤسّسة 2011 لكلّ أجهزتها — الأولت بوصف SmartAX وحده (سويتشها/راوترها لا).
    if (OltProfile.isHuaweiOlt(sysObjectId: objectId, sysDescr: descr)) return 'huawei';
    switch (enterpriseOf(objectId)) {
      case '14988':
        return 'mikrotik';
      case '41112':
      case '10002': // airOS يعرّف نفسه بمؤسّسة Frogfoot
        return 'ubnt';
      case '43356':
        return 'mimosa';
      case '4881':
        return 'ruijie';
      case '9':
        return 'cisco';
      case '37950':
        return 'vsol';
      case '3320':
        return 'bdcom';
      case '50224':
        return 'hsgq';
      case '34592':
      // NSCRTV «EasyPath» (17409): قارئ أولتات GET نفسه يعرفه بالبصمة أيّاً كانت العلامة (OltProfile)، وسجلّ الوكيل الذي قُرئ
      // منه حيّاً علامته cdata.
      case '17409':
        return 'cdata';
    }
    final d = descr?.toLowerCase() ?? '';
    if (d.isEmpty) return null;
    if (d.contains('routeros')) return 'mikrotik';
    if (d.startsWith('cisco') || d.contains('cisco ios')) return 'cisco';
    if (d.contains('ruijie') || d.contains('reyee')) return 'ruijie';
    if (OltProfile.hasBdcomIdentity(descr)) return 'bdcom';
    if (d.contains('mimosa') || d.contains('airspan')) return 'mimosa';
    return null;
  }

  /// الطراز: من البصمة لأولتات لا تكتبه («HSGQ OLT» · «C-Data OLT»)، وإلّا من الوصف.
  static String? modelOf(String? objectId, String? descr) {
    if (objectId != null && objectId.startsWith(OltProfile.hsgqEnterprise)) return 'HSGQ OLT';
    if (OltProfile.isCdataObjectId(objectId)) return 'C-Data OLT';
    if (OltProfile.isHuaweiOlt(sysObjectId: objectId, sysDescr: descr)) return OltProfile.huaweiModelOfObject(objectId) ?? 'Huawei OLT';
    return modelFromSysDescr(descr);
  }

  /// يستخرج طرازاً معقولاً من `sysDescr` الحرّ («RouterOS RB912UAG-5HPnD» ⇒ «RB912UAG-5HPnD»).
  ///
  /// ⚠️ الحقل نصّ تسويقي لا معرّف: «Mimosa B5c ...» أو «Ruijie ...». نأخذ أوّل كلمة تحوي رقماً وحرفاً معاً — وإن لم توجد نُعيد
  /// null بدل تخمين، فالطراز الخطأ يُظهر صورة خطأ.
  static String? modelFromSysDescr(String? s) {
    if (s == null || s.trim().isEmpty) return null;
    // BDCOM: «BDCOM(tm) P3600-04 Software…» ← «BDCOM P3600-04» — اسم المصنّع يبقى مع الطراز: سجلٌّ قديم علامته `vsol` يُعرَف به
    // (`OltProfile`)، ولو كُتب الرمز وحده لعاد يُعامَل VSOL وفقد صورته.
    final bd = OltProfile.bdcomModelFrom(s);
    if (bd != null && OltProfile.hasBdcomIdentity(s)) return 'BDCOM $bd';
    for (final w in s.split(RegExp(r'[\s,;()]+'))) {
      final t = w.trim();
      if (t.length < 2 || t.length > 24) continue;
      final hasDigit = RegExp(r'[0-9]').hasMatch(t);
      final hasAlpha = RegExp(r'[A-Za-z]').hasMatch(t);
      if (hasDigit && hasAlpha) return t;
    }
    return null;
  }
}

/// صفحةٌ من واجهة الجهاز كما وصلت: الرمز والترويسات (أسماؤها صغيرة، والمكرّر مضمومٌ بسطر) وأوّل جسمها.
@immutable
class WebPage {
  const WebPage({required this.status, this.headers = const {}, this.body = ''});

  final int status;
  final Map<String, String> headers;
  final String body;
}

/// صاحب صفحة الويب بلا دخول (١٣ ديسمبر — المالك: «لازم تفهم كيف تضاف الاجهزه تلقائي»): الاكتشاف وSNMP بـ`public` يجيبان قليلاً
/// عبر شبكةٍ موجَّهة، وكلّ جهازٍ تقريباً يفتح واجهة ويب تقول من صنعه. **علاماتٌ صريحة وحدها**: اسم الصانع أو منتجه في العنوان
/// والترويسات والصفحة، وكوكي airOS (`AIROS_`) ومجلّد برمجيّته (`XM.ar7240.v6…`) وطريق «فحص الكوكي» فيه — صفحةٌ لا تقول ⇒ null،
/// وصفحةٌ تذكر صانعَين ⇒ null (لا تخمين).
abstract final class WebFingerprint {
  static final _airosFirmware = RegExp(r'\b(?:xm|xw|xc|ti|wa|2wa|xs2|xs5|sw|af|af5|af24|af60|gp|lm)\.(?:ar\d+|qca\d+|v\d)[\w.]*\.v\d', caseSensitive: false);
  static final _title = RegExp(r'<title[^>]*>([^<]{0,200})', caseSensitive: false);

  /// العلامة من الصفحات (الأولى وما حوّلت إليه من الجهاز نفسه).
  static String? brandOf(Iterable<WebPage> pages) {
    final found = <String>{};
    for (final p in pages) {
      final h = p.headers;
      final server = (h['server'] ?? '').toLowerCase();
      final cookie = (h['set-cookie'] ?? '').toLowerCase();
      final auth = (h['www-authenticate'] ?? '').toLowerCase();
      final location = (h['location'] ?? '').toLowerCase();
      final body = p.body.toLowerCase();
      final title = (_title.firstMatch(p.body)?.group(1) ?? '').toLowerCase();
      final text = '$title\n$server\n$auth\n$body';
      if (text.contains('routeros') || text.contains('mikrotik') || body.contains('/webfig/')) found.add('mikrotik');
      if (cookie.contains('airos_') ||
          location.contains('cookiechecker') ||
          location.contains('nocookies.html') ||
          _airosFirmware.hasMatch(body) ||
          RegExp(r'\b(airos|ubiquiti|ubnt|edgeswitch|unifi|airfiber|airmax)\b').hasMatch(text)) {
        found.add('ubnt');
      }
      if (text.contains('mimosa')) found.add('mimosa');
      if (server.contains('cisco') || auth.contains('level_15') || RegExp(r'\bcisco\b').hasMatch(text)) found.add('cisco');
      if (text.contains('ruijie') || text.contains('reyee')) found.add('ruijie');
      if (text.contains('v-sol') || text.contains('vsolution')) found.add('vsol');
      if (text.contains('bdcom')) found.add('bdcom');
      if (text.contains('hsgq')) found.add('hsgq');
      if (text.contains('c-data') || text.contains('cdatatec')) found.add('cdata');
    }
    return found.length == 1 ? found.single : null;
  }
}

/// الدخول رُفض (اسم المستخدم أو كلمة المرور) — من يقرأ مجموعةً يتوقّف بعد رفضين بلا نجاح: لا نجرّب كلمة سرٍّ خاطئة على كلّ
/// أجهزة الوكيل.
class DeviceAuthException implements Exception {
  const DeviceAuthException();
  @override
  String toString() => 'DeviceAuthException';
}

/// يسأل الجهاز عن اسمه.
class DeviceIdentityProbe {
  DeviceIdentityProbe._();

  /// بدائل الاختبار: [quick] و[byLogin] كاملتين، أو رسالة UDP وحدها ([udp]).
  @visibleForTesting
  static Future<DeviceIdentity?> Function(String ip, String brandGuess)? debugQuick;
  @visibleForTesting
  static Future<DeviceIdentity?> Function(LoginTarget t)? debugLogin;
  @visibleForTesting
  static Future<Uint8List?> Function(String ip, int port, Uint8List data, Duration timeout) udp = _udp;

  /// مهلة السؤال بلا دخول: الهاتف على شبكة الجهاز يجيبه في أجزاءٍ من الثانية؛ عبر ممرّ «وضع VPN» أبطأ.
  static Duration quickTimeout(String ip) =>
      DeviceNet.viaPipe(ip) ? const Duration(milliseconds: 2500) : const Duration(milliseconds: 1200);

  /// بلا دخول: اكتشاف يوبيكويتي + حقول النظام في SNMP بالـ[community] + صفحة الويب ([web]) — معاً. جهازٌ حُسمت علامته من الفحص
  /// ([brandSure]: منفذ مايكروتك أو ترويسةٌ باسمها) يُسأل بـSNMP وحده (اسمه). الأدقّ يتقدّم: الاكتشاف (اسمه وطرازه وماكه) ثمّ SNMP
  /// ثمّ الويب (العلامة وحدها).
  static Future<DeviceIdentity?> quick(String ip,
      {String brandGuess = 'other', bool brandSure = false, int? openPort, String community = 'public', Duration? timeout}) async {
    final hook = debugQuick;
    if (hook != null) return hook(ip, brandGuess);
    final t = timeout ?? quickTimeout(ip);
    // «مايكروتك» لا يُخمَّن إلّا من منفذه أو ترويسته — محسوم.
    final sure = brandSure || brandGuess == 'mikrotik';
    final r = await Future.wait<DeviceIdentity?>([
      sure ? Future.value(null) : discoverUbnt(ip, timeout: t),
      snmp(ip, community: community, timeout: t),
      sure ? Future.value(null) : web(ip, openPort: openPort, timeout: timeout),
    ]);
    DeviceIdentity? out;
    for (final x in r) {
      out = out == null ? x : out.merge(x);
    }
    return out;
  }

  /// مهلة صفحة الويب: عبر الممرّ أطول (الاتّصال والـTLS طلباتٌ للخادم).
  static Duration webTimeout(String ip) =>
      DeviceNet.viaPipe(ip) ? const Duration(milliseconds: 3500) : const Duration(milliseconds: 1800);

  /// للاختبار وحده: صفحاتٌ جاهزة بدل الشبكة.
  @visibleForTesting
  static Future<List<WebPage>> Function(String ip, int port)? debugWeb;

  /// علامة الجهاز من صفحة الويب ([WebFingerprint]) — `GET /` وحده (قراءةٌ لا تغيّر شيئاً) على 80 ثمّ 443 (أو بالعكس إن فُتح 443
  /// أثناء الفحص)، تتبع التحويل داخل الجهاز نفسه (٣ مرّات)، وتقرأ أوّل ٦٤ ك.ب. عبر «وضع VPN» بالممرّ ([DeviceNet.adopt]).
  static Future<DeviceIdentity?> web(String ip, {int? openPort, Duration? timeout}) async {
    final t = timeout ?? webTimeout(ip);
    final ports = openPort == 443 ? const [443, 80] : const [80, 443];
    for (final port in ports) {
      List<WebPage> pages;
      try {
        final hook = debugWeb;
        pages = hook != null ? await hook(ip, port) : await webPages(ip, port, t).timeout(t * 2);
      } catch (_) {
        continue;
      }
      final b = WebFingerprint.brandOf(pages);
      if (b != null) return DeviceIdentity(brand: b, source: DeviceIdentitySource.web);
    }
    return null;
  }

  /// صفحات `GET /` على [port] وما حوّلت إليه داخل الجهاز — https على 443 و8443.
  @visibleForTesting
  static Future<List<WebPage>> webPages(String ip, int port, Duration t) async {
    final client = DeviceNet.adopt(HttpClient()
      ..connectionTimeout = t
      ..idleTimeout = t
      ..userAgent = 'Mozilla/5.0'
      ..badCertificateCallback = (_, __, ___) => true);
    final pages = <WebPage>[];
    try {
      var uri = Uri(scheme: port == 443 || port == 8443 ? 'https' : 'http', host: ip, port: port, path: '/');
      for (var hop = 0; hop < 4; hop++) {
        final req = await client.getUrl(uri).timeout(t);
        req.followRedirects = false;
        final res = await req.close().timeout(t);
        final headers = <String, String>{};
        res.headers.forEach((k, v) => headers[k.toLowerCase()] = v.join('\n'));
        const cap = 64 * 1024;
        final bytes = <int>[];
        try {
          await for (final chunk in res.timeout(t)) {
            bytes.addAll(chunk.length > cap - bytes.length ? chunk.sublist(0, cap - bytes.length) : chunk);
            if (bytes.length >= cap) break;
          }
        } catch (_) {
          // ما وصل يكفي
        }
        pages.add(WebPage(status: res.statusCode, headers: headers, body: utf8.decode(bytes, allowMalformed: true)));
        final loc = headers['location'];
        if (!res.isRedirect || loc == null || loc.isEmpty) break;
        final next = uri.resolve(loc.split('\n').first.trim());
        if (next.host.isNotEmpty && next.host != ip) break; // لا نخرج من الجهاز
        uri = next;
      }
    } finally {
      client.close(force: true);
    }
    return pages;
  }

  /// اكتشاف يوبيكويتي لعنوانٍ واحد.
  static Future<DeviceIdentity?> discoverUbnt(String ip, {Duration? timeout}) async {
    final b = await udp(ip, UbntDiscovery.port, UbntDiscovery.request, timeout ?? quickTimeout(ip));
    return b == null ? null : UbntDiscovery.parse(b);
  }

  /// حقول النظام في SNMP (GET وحده — لا مسح: أولتات HSGQ تعلق بالمسح). ميموسا ⇒ اسم صفحتها برسالةٍ ثانية.
  static Future<DeviceIdentity?> snmp(String ip, {int port = 161, String community = 'public', Duration? timeout}) async {
    if (community.trim().isEmpty) return null;
    final s = SnmpV2c(host: ip, port: port, community: community.trim(), timeout: timeout ?? quickTimeout(ip));
    try {
      final vbs = await s.get(SnmpIdentity.oids);
      String? mimosaName;
      final oid = vbs.where((v) => v.oid == SnmpIdentity.sysObjectId && !v.isAbsent).map((v) => v.asString).firstOrNull;
      if (SnmpIdentity.enterpriseOf(oid) == '43356') {
        try {
          final m = await s.get(const [SnmpIdentity.mimosaDeviceName]);
          mimosaName = m.where((v) => !v.isAbsent).map((v) => _text(v.rawBytes)).firstOrNull;
        } catch (_) {/* الاسم العامّ يكفي */}
      }
      return SnmpIdentity.fromVarbinds(vbs, preferredName: mimosaName);
    } catch (_) {
      return null;
    }
  }

  /// بالدخول — للجهاز الذي لم يُرسل اسمه بلا دخول: مايكروتك `/system/identity` (بطريق لوحته: API ثمّ الويب ثمّ SSH)، يوبيكويتي
  /// `hostname` عبر SSH، وما يُقرأ بـSNMP بالـcommunity. يرمي [DeviceAuthException] حين يُرفض الدخول؛ وما سواه (لا ردّ، أمرٌ لا
  /// يعرفه الجهاز) ⇒ null.
  static Future<DeviceIdentity?> byLogin(LoginTarget t) async {
    final hook = debugLogin;
    if (hook != null) return hook(t);
    if (t.protocol == 'snmp') {
      return snmp(t.ip, port: t.port, community: t.community ?? '', timeout: const Duration(seconds: 3));
    }
    final user = t.user?.trim() ?? '';
    if (user.isEmpty) return null;
    switch (t.brand) {
      case 'mikrotik':
        try {
          final r = await MikrotikApi.identityFor(
            ip: t.ip,
            protocol: t.protocol,
            apiPort: t.port,
            creds: {'user': user, 'pass': t.pass ?? ''},
          );
          if (r.name == null && r.board == null) return null;
          return DeviceIdentity.fromReported(
              reported: r.name, model: r.board, brand: 'mikrotik', source: DeviceIdentitySource.login);
        } on MikrotikBinaryException catch (e) {
          if (e.code == 'auth') throw const DeviceAuthException();
          return null;
        } catch (_) {
          return null;
        }
      case 'ubnt':
        var reached = false;
        final s = await UbntTrafficSession.open(
          ip: t.ip,
          port: t.port,
          user: user,
          pass: t.pass ?? '',
          timeout: const Duration(seconds: 8),
          onFail: (r) => reached = r,
        );
        // المنفذ فُتح ولم تتمّ الجلسة ⇒ رفض الدخول (أو مصافحةٌ مرفوضة) — يُعدّ رفضاً كي لا نكرّر كلمة سرٍّ خاطئة.
        if (s == null) {
          if (reached) throw const DeviceAuthException();
          return null;
        }
        try {
          final host = hostnameFromOutput(await s.runCommand('cat /proc/sys/kernel/hostname'));
          final model = await s.readBoardName();
          if (host == null && model == null) return null;
          return DeviceIdentity.fromReported(
              reported: host, model: model, brand: 'ubnt', source: DeviceIdentitySource.login);
        } finally {
          s.close();
        }
    }
    return null;
  }

  /// مخرج أمر الاسم ← الاسم، أو null لما ليس اسماً: سطرٌ فارغ، أو رسالة خطأ من صدفةٍ لا تعرف الأمر («sh: cat: not found»،
  /// «% Invalid input» في واجهة EdgeSwitch).
  static String? hostnameFromOutput(String? out) {
    if (out == null) return null;
    final line = out.split(RegExp(r'[\r\n]+')).map((l) => l.trim()).firstWhere((l) => l.isNotEmpty, orElse: () => '');
    if (line.isEmpty || line.startsWith('%')) return null;
    final low = line.toLowerCase();
    if (low.contains('not found') || low.contains('invalid') || low.contains('denied') || low.contains('no such') ||
        low.contains('error') || low.contains('unknown command')) {
      return null;
    }
    return DeviceNames.clean(line);
  }

  static Future<Uint8List?> _udp(String ip, int port, Uint8List data, Duration timeout) async {
    if (DeviceNet.viaPipe(ip)) {
      try {
        return await DeviceNet.udp(ip, port, data, timeout);
      } catch (_) {
        return null;
      }
    }
    final addr = InternetAddress.tryParse(ip);
    if (addr == null) return null;
    RawDatagramSocket? sock;
    StreamSubscription<RawSocketEvent>? sub;
    Timer? again;
    try {
      final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      sock = s;
      final done = Completer<Uint8List?>();
      sub = s.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final dg = s.receive();
        // ردّ العنوان المسؤول وحده — لا ما يصل المنفذ من غيره.
        if (dg != null && dg.address.address == addr.address && !done.isCompleted) done.complete(dg.data);
      }, onError: (_) {
        if (!done.isCompleted) done.complete(null);
      });
      s.send(data, addr, port);
      // رسالةٌ ضاعت تُعاد مرّةً عند ٤٥٪ من المهلة (كقارئ SNMP)، والمهلة الكلّيّة كما هي.
      again = Timer(timeout * 0.45, () {
        try {
          s.send(data, addr, port);
        } catch (_) {}
      });
      return await done.future.timeout(timeout, onTimeout: () => null);
    } catch (_) {
      return null;
    } finally {
      again?.cancel();
      try {
        await sub?.cancel();
      } catch (_) {}
      sock?.close();
    }
  }
}

/// جهازٌ يُقرأ اسمه بالدخول.
@immutable
class LoginTarget {
  const LoginTarget({
    required this.ip,
    required this.brand,
    required this.protocol,
    required this.port,
    this.user,
    this.pass,
    this.community,
  });
  final String ip;
  final String brand;
  final String protocol;
  final int port;
  final String? user;
  final String? pass;
  final String? community;
}

/// نصّ الجهاز: UTF-8 حين يصحّ، وإلّا كما هو بايتاً بايتاً (برمجيّاتٌ قديمة تكتب Latin-1).
String? _text(List<int> v) {
  if (v.isEmpty) return null;
  try {
    return DeviceNames.clean(utf8.decode(v), max: 500);
  } on FormatException {
    return DeviceNames.clean(latin1.decode(v), max: 500);
  }
}

String _mac(List<int> v) => v.map((b) => b.toRadixString(16).padLeft(2, '0')).join(':');
