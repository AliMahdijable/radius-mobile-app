import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show md5;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:pointycastle/export.dart'
    show AESEngine, CBCBlockCipher, KeyParameter, PKCS7Padding, PaddedBlockCipherImpl, PaddedBlockCipherParameters, ParametersWithIV;

import '../../models/device_health.dart';
import 'device_net.dart';
import 'router_types.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// راوتر Ruijie **Reyee** عند المشترك (٢١ ديسمبر ٢٠٢٦ — المالك: «جهاز جديد روجي… اهم شي دقة المعلومات وسرعتها»). قِيست حيّاً أربعة
/// طُرز بدخولٍ واحد بكلمة سرّ المالك وقراءةٍ فقط ثمّ خروج (عدّاد المحاولات الخاطئة بقي 0 قبل كلّ جلسةٍ وبعدها):
/// EW3000GX (ReyeeOS 1.317، واجهة `eweb-ehr-ax`) · EW1200G-PRO (1.219) · EW1200 (1.317) · EW1300G (1.303) — الثلاثة بواجهة `eweb-ehr`.
///
/// * HTTP على 80 وحده. «/» صفحةٌ تحوّل إلى `/cgi-bin/luci/?stamp=<ثوانٍ>` = صفحة الدخول (33–55 KB، 1–2.5 ث عبر الـVPN)، وفيها كلّ ما
///   يلزم قبل أيّ اعتماد: `var loginNum = +("N")` (المحاولات الخاطئة — يشترك فيها كلّ عميل)، `var loginTime`، الثابت
///   `GibberishAES.dec('<b64>', 'eweb')` (مفتاح تعمية كلمة السرّ)، و`var username = 'admin'` + `username: username` في طرازين.
/// * القفل: **١٠ محاولاتٍ خاطئة ⇒ ١٠ دقائق** (`loginNum > 9` و٦٠٠ث)، وثلاثٌ متتالية ⇒ ردٌّ نصّيّ «… بعد N ثانية» بدل JSON.
///   ⇒ لا دخول تلقائيّ عند ٥ فأكثر (٨ بعد «حفظ وفحص الجهاز»)، والمرفوضة لا تُعاد.
/// * الدخول `POST /cgi-bin/luci/api/auth` `{"method":"login","params":{"password":<GibberishAES>,["username":"admin",]"time":"<ثوانٍ>",
///   "encry":true,"limit":false,"setInit":false}}` ⇒ `{code, data:{token, sid, sn}}` + كوكي `<SN>=<hex>`؛ الرفض ⇒ data بلا sid.
///   GibberishAES = AES-256-CBC بصيغة OpenSSL (`Salted__` + ملح ٨ بايت، EVP_BytesToKey بـMD5) — طابق `openssl enc` حرفاً.
/// * القراءة `POST /cgi-bin/luci/api/cmd?auth=<sid>` + الكوكي: `cmdArr` بعدّة `devSta.get` في طلبٍ واحد (0.4–1.6 ث) ⇒ مصفوفة ردود
///   (كائنات، أو «''» لوحدةٍ لا يدعمها الطراز). الخروج `api/common` `logout` ⇒ ما بعده 403. **جلستان معاً لا تطرد إحداهما الأخرى**
///   (قيس على الطرازين) ⇒ النبضة الحيّة تبقى مفتوحة بجانب الفحص.
/// * الترافيك الحيّ: `overview.down_rate/up_rate` **بت/ثانية** (الجهاز يعرضها `rateTrans(x)+"bps"`) — في EW3000GX وحده؛ الثلاثة القديمة
///   تردّ «''» على overview (ولو بترويستَي التوقيع) ⇒ مجموع `flowDown/flowUp` للأجهزة المتّصلة حين يعطيها (EW1300G — طابق overview
///   في EW3000GX تماماً: 2.998 مقابل 3.001 Mbps…)، وإلّا لا رقم («لا يعطيها لحظيّاً» — لا صفرٌ كاذب). عدّادات البايت التراكميّة لكلّ جهاز
///   لا تصلح معدّلاً (لا تتحرّك ثوانيَ، ولا ترى ما يمرّ بتسريع العتاد).
/// * مدّة اتّصال الإنترنت = `runtime − uptime` من overview (معادلة صفحة الجهاز نفسها)؛ سرعة منفذ الـWAN من `port_status`.
/// * ⛔ لا يقرأ الفحص وحدتَي الإعداد `wireless` (مفاتيح الواي فاي) و`network` (باسورد PPPoE).
/// * الواي فاي (٢١ ديسمبر — المالك: «ضيف الريبوت وعرض باسورد الواي فاي وتغير الرمز»): `acConfig.get` وحدة `wireless` ⇒ `ssidList`
///   (الرئيسيّة wlanId 1 = 2.4G و2 = 5G، أو 1 وحدها بـ`relatedRadio:"1,2"` للنطاقين؛ 3/4 «ذكيّة»، 5 ألعاب، 7/8 ضيوف) بكلمة السرّ نصّاً.
///   التغيير كما تفعل الصفحة: الكائن كلّه كما قُرئ بلا `configId/configTime/currentTime`، والكلمة الجديدة في الرئيسيّة غير المفتوحة
///   وحدها ⇒ `acConfig.set` وحدة `wireless` ⇒ قراءةٌ تؤكّد («تسري خلال دقائق» كما تقول الصفحة). ⛔ لا وحدة غيرها ولا حقل غيرها.
/// * إعادة التشغيل = زرّ الصفحة نفسه: `POST api/system` `{"method":"reboot"}` (الصفحة تنتظر ٣٠ث ثمّ تعيد التحميل). ⛔ لا
///   `restoreConfig`/`devReboot` (الأخير لأجهزة الشبكة المتّصلة به) ولا أيّ method غير reboot.
enum ReyeeIssue { rejected, locked, tooManyFails, unknownLogin, unreachable, readFailed }

/// تعمية GibberishAES كما تفعلها صفحة الدخول — صيغة OpenSSL `enc -aes-256-cbc -md md5` (base64 بلا فواصل).
class ReyeeCrypto {
  ReyeeCrypto._();

  static final _magic = ascii.encode('Salted__');
  static final _rnd = Random.secure();

  /// EVP_BytesToKey بجولةٍ واحدة من MD5: D_i = MD5(D_{i-1} ‖ كلمة السرّ ‖ الملح) حتى ٤٨ بايت ⇒ مفتاح ٣٢ + IV ١٦.
  static ({Uint8List key, Uint8List iv}) _derive(List<int> pass, List<int> salt) {
    final out = <int>[];
    var prev = <int>[];
    while (out.length < 48) {
      prev = md5.convert([...prev, ...pass, ...salt]).bytes;
      out.addAll(prev);
    }
    return (key: Uint8List.fromList(out.sublist(0, 32)), iv: Uint8List.fromList(out.sublist(32, 48)));
  }

  static PaddedBlockCipherImpl _cipher(bool forEncrypt, Uint8List key, Uint8List iv) {
    final c = PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(AESEngine()));
    c.init(forEncrypt, PaddedBlockCipherParameters(ParametersWithIV(KeyParameter(key), iv), null));
    return c;
  }

  /// `GibberishAES.enc(plain, pass)` — [salt] ثابتٌ للاختبار وحده (وإلّا عشوائيّ كالصفحة).
  static String encrypt(String plain, String pass, {List<int>? salt}) {
    final s = salt ?? List<int>.generate(8, (_) => _rnd.nextInt(256));
    final d = _derive(utf8.encode(pass), s);
    final ct = _cipher(true, d.key, d.iv).process(Uint8List.fromList(utf8.encode(plain)));
    return base64.encode([..._magic, ...s, ...ct]);
  }

  /// `GibberishAES.dec(b64, pass)` — null حين لا تُفكّ (ليست بصيغتها أو مفتاحٌ آخر).
  static String? decrypt(String b64, String pass) {
    try {
      final raw = base64.decode(b64.replaceAll(RegExp(r'\s+'), ''));
      if (raw.length < 32 || (raw.length - 16) % 16 != 0) return null;
      for (var i = 0; i < 8; i++) {
        if (raw[i] != _magic[i]) return null;
      }
      final d = _derive(utf8.encode(pass), raw.sublist(8, 16));
      return utf8.decode(_cipher(false, d.key, d.iv).process(Uint8List.fromList(raw.sublist(16))));
    } catch (_) {
      return null;
    }
  }
}

/// ما تقوله صفحة الدخول قبل أيّ اعتماد — التعرّف، وحارس القفل، وطريقة الدخول.
class ReyeeHello {
  const ReyeeHello({
    required this.key,
    required this.loginNum,
    this.loginTime,
    this.username,
    this.limit = false,
    this.model = '',
    this.theme = '',
    required this.at,
  });

  /// مفتاح تعمية كلمة السرّ (ثابت الصفحة بعد فكّه) — فارغ: صيغةٌ لا نعرفها ⇒ لا يُرسل شيء.
  final String key;

  /// المحاولات الخاطئة كما يعدّها الجهاز (لكلّ العملاء) — سالبٌ: لم تُقرأ ⇒ لا يُرسل شيء.
  final int loginNum;

  /// ثانية آخر تغيّرٍ للعدّاد بساعة الجهاز (يبدأ منها قفل العشر دقائق).
  final int? loginTime;

  /// «admin» حين ترسله الصفحة مع الدخول (EW1200G-PRO · EW1300G)، وإلّا null.
  final String? username;

  final bool limit;

  /// الطراز من رابط تطبيق Reyee في الصفحة («EW3000GX») — فارغ إن لم يُذكر.
  final String model;
  final String theme;

  /// متى قُرئت الصفحة — قراءةٌ أقدم من [ReyeeService.helloFreshFor] لا يُبنى عليها دخول.
  final DateTime at;

  static final _dec = RegExp(r"""GibberishAES\.dec\(\s*['"]([^'"]+)['"]\s*,\s*['"]([^'"]+)['"]\s*\)""");
  static final _num = RegExp(r'''var\s+loginNum\s*=\s*\+?\(?\s*["']?(\d+)["']?\s*\)?''');
  static final _time = RegExp(r'''var\s+loginTime\s*=\s*\+?\(?\s*["']?(\d+)["']?\s*\)?''');
  static final _user = RegExp(r'''var\s+username\s*=\s*['"]([^'"]*)['"]''');
  static final _limit = RegExp(r'''limit\s*:\s*['"]([^'"]*)['"]\s*===\s*['"]true['"]''');
  static final _model = RegExp(r'''[?&]d=(?:'\s*\+\s*|\$\{)"([A-Za-z0-9._-]{2,40})"''');
  static final _theme = RegExp(r'luci-static/(eweb-[a-z0-9-]+)/');

  /// صفحة الدخول ⇒ ما تقوله؛ null حين ليست صفحة Reyee (لا نموذج `api/auth` ولا GibberishAES).
  static ReyeeHello? parse(String page, {DateTime? at}) {
    if (!page.contains('/cgi-bin/luci/api/auth') || !page.contains('GibberishAES')) return null;
    final m = _dec.firstMatch(page);
    final key = m == null ? null : ReyeeCrypto.decrypt(m.group(1)!, m.group(2)!)?.replaceAll(RegExp(r'\s+'), '');
    final user = _user.firstMatch(page)?.group(1);
    return ReyeeHello(
      key: key ?? '',
      loginNum: int.tryParse(_num.firstMatch(page)?.group(1) ?? '') ?? -1,
      loginTime: int.tryParse(_time.firstMatch(page)?.group(1) ?? ''),
      username: user != null && user.isNotEmpty && RegExp(r'username\s*:\s*username').hasMatch(page) ? user : null,
      limit: _limit.firstMatch(page)?.group(1) == 'true',
      model: _model.firstMatch(page)?.group(1) ?? '',
      theme: _theme.firstMatch(page)?.group(1) ?? '',
      at: at ?? DateTime.now(),
    );
  }

  /// ثوانٍ باقيةٌ من قفل العشر محاولات (null = غير مقفل). ساعة الجهاز قد تخالف ساعتنا ⇒ بين ١ و٦٠٠.
  int? lockLeft(DateTime now) {
    if (loginNum <= 9) return null;
    final t = loginTime;
    if (t == null) return 600;
    final left = 600 - (now.millisecondsSinceEpoch ~/ 1000 - t);
    if (left <= 0) return null;
    return left > 600 ? 600 : left;
  }

  /// بعد محاولةٍ خاطئة أرسلناها نحن: العدّاد +1 (كما تفعل الصفحة) — لا قراءة ثانية للصفحة قبل المرشّح التالي.
  ReyeeHello afterFailure(DateTime now) => ReyeeHello(
        key: key,
        loginNum: loginNum + 1,
        loginTime: now.millisecondsSinceEpoch ~/ 1000,
        username: username,
        limit: limit,
        model: model,
        theme: theme,
        at: at,
      );
}

/// قارئاتٌ صرفة (بلا شبكة) — تُختبر بردود الطُّرز الأربعة الحقيقيّة (بقيمٍ وهميّة).
class ReyeeParse {
  ReyeeParse._();

  /// عنصر ردّ cmdArr ⇒ كائن: كائنٌ كما هو، أو نصّ JSON (كما تقبله الصفحة)؛ «''» أو غيره ⇒ null (الطراز لا يدعم الوحدة).
  static Map<String, dynamic>? item(Object? v) {
    if (v is Map) return Map<String, dynamic>.from(v);
    if (v is String && v.trim().startsWith('{')) {
      try {
        final j = jsonDecode(v);
        if (j is Map) return Map<String, dynamic>.from(j);
      } catch (_) {}
    }
    return null;
  }

  static String _s(Object? v) => v == null ? '' : v.toString().trim();

  /// عددٌ صحيح من رقمٍ أو نصٍّ رقميّ («-81» · «1000») — غيره (فارغ، «7%»، «172M») ⇒ null لا صفر.
  static int? intOf(Object? v) {
    if (v is int) return v;
    if (v is double) return v.round();
    final t = _s(v);
    return RegExp(r'^-?\d+$').hasMatch(t) ? int.parse(t) : null;
  }

  /// «ReyeeOS 1.317.1324;EW_3.0(1)B11P317,Release(12132412)» ⇒ «ReyeeOS 1.317.1324».
  static String firmware(Object? v) => _s(v).split(';').first.trim();

  static String wanTypeName(String proto) => switch (proto.toLowerCase()) {
        'pppoe' => 'PPPoE',
        'dhcp' => 'Dynamic IP',
        'static' => 'Static IP',
        'l2tp' => 'L2TP',
        'pptp' => 'PPTP',
        _ => proto,
      };

  /// الترافيك الحيّ لـWAN من overview (بت/ثانية) — null حين لا يحمله.
  static ({int down, int up})? rates(Map<String, dynamic>? ov) {
    if (ov == null) return null;
    final d = intOf(ov['down_rate']);
    final u = intOf(ov['up_rate']);
    if (d == null || u == null || d < 0 || u < 0) return null;
    return (down: d, up: u);
  }

  /// مدّة اتّصال الإنترنت (ث) = runtime − uptime (الثانية التي اتّصل فيها) — معادلة صفحة الجهاز. «unconnected» ⇒ 0.
  static int? wanOnline(Map<String, dynamic>? ov) {
    if (ov == null) return null;
    if (_s(ov['status']).toLowerCase() == 'unconnected') return 0;
    final run = intOf(ov['runtime']);
    final up = intOf(ov['uptime']);
    if (run == null || up == null || up < 0 || run < up) return null;
    return run - up;
  }

  static List<Map<String, dynamic>> _list(Map<String, dynamic>? m, String key) {
    final l = m?[key];
    if (l is! List) return const [];
    return [
      for (final e in l)
        if (e is Map) Map<String, dynamic>.from(e)
    ];
  }

  /// هل يعطي الطراز معدّل كلّ جهاز (flowUp/flowDown)؟ true: قيمةٌ غير فارغة لأحدهم · false: كلّهم فارغ · null: لا أجهزة ليُحكم.
  static bool? flowsSupported(Map<String, dynamic>? users) {
    final l = _list(users, 'list');
    if (l.isEmpty) return null;
    return l.any((c) => _s(c['flowUp']).isNotEmpty || _s(c['flowDown']).isNotEmpty);
  }

  /// معدّل الـWAN = مجموع معدّلات الأجهزة (بت/ثانية) — null حين لا يحمل جهازٌ واحدٌ معدّلاً (الطراز لا يعطيها، أو لا أجهزة) أو قيمةٌ لا
  /// تُقرأ: لا صفرٌ كاذب أبداً.
  static ({int down, int up})? flowRates(Map<String, dynamic>? users) {
    if (users == null) return null;
    var d = 0, u = 0;
    var any = false;
    for (final c in _list(users, 'list')) {
      final fd = _s(c['flowDown']), fu = _s(c['flowUp']);
      if (fd.isEmpty && fu.isEmpty) continue;
      final a = intOf(fd.isEmpty ? '0' : fd), b = intOf(fu.isEmpty ? '0' : fu);
      if (a == null || b == null || a < 0 || b < 0) return null;
      any = true;
      d += a;
      u += b;
    }
    return any ? (down: d, up: u) : null;
  }

  /// المتّصلون الآن من user_list: الاسم = ملاحظة الوكيل ثمّ اسم الجهاز (لا «*»)؛ وللّاسلكيّ إشارته ونطاقه كما يقيسها الراوتر.
  static List<RouterClient> clients(Map<String, dynamic>? users) {
    final out = <RouterClient>[];
    for (final c in _list(users, 'list')) {
      final mac = _s(c['mac']);
      if (mac.isEmpty) continue;
      final note = _s(c['name']);
      final host = _s(c['hostName']);
      final name = note.isNotEmpty ? note : (host.isEmpty || host == '*' || host.toLowerCase() == 'unknown' ? null : host);
      final ip = _s(c['userIp']);
      final wired = _s(c['connectType']).toLowerCase() == 'wire';
      final rssi = intOf(c['rssi']);
      final band = _s(c['band']);
      out.add(RouterClient(
        mac: mac.toUpperCase(),
        ip: ip.isEmpty ? null : ip,
        name: name,
        wired: wired,
        signalDbm: wired || rssi == null || rssi >= 0 || rssi < -120 ? null : rssi,
        band: wired || band.isEmpty ? null : band,
      ));
    }
    return out;
  }

  /// سرعة منفذ الإنترنت بالميغابت — المنفذ «WAN» موصولاً بسرعةٍ معلومة، وإلّا null (لا «0» كاذب).
  static int? wanLinkMbps(Map<String, dynamic>? ports) {
    for (final p in _list(ports, 'List')) {
      final isWan = _s(p['name']).toUpperCase() == 'WAN' || _s(p['panel_name']).toUpperCase() == 'WAN';
      if (!isWan) continue;
      if (_s(p['status']).toLowerCase() != 'on') return null;
      final s = intOf(p['speed']);
      return s != null && s > 0 ? s : null;
    }
    return null;
  }

  /// عدد المتّصلين: overview أوّلاً (عدّ الجهاز نفسه)، وإلّا user_list.
  static int? online(Map<String, dynamic>? ov, Map<String, dynamic>? users) {
    final o = intOf(ov?['online_users']);
    if (o != null && o >= 0) return o;
    if (users == null) return null;
    final l = users['list'];
    if (l is List) return l.length;
    return intOf(users['total']);
  }

  static int? dhcpCount(Map<String, dynamic>? dhcp) {
    if (dhcp == null) return null;
    final n = intOf(dhcp['count']) ?? intOf(dhcp['total']);
    if (n != null && n >= 0) return n;
    final l = dhcp['List'];
    return l is List ? l.length : null;
  }

  /// ردود الوحدات ⇒ لقطة الراوتر. null حين لا تحمل sysinfo (الجلسة لم تُقرأ).
  static UbiquitiStatus? status(Map<String, Object?> mods, {required String baseUrl}) {
    final sys = item(mods['sysinfo']);
    if (sys == null) return null;
    final ov = item(mods['overview']);
    final ip = item(mods['ipinfo']);
    final wan = ip?['wan'] is Map ? Map<String, dynamic>.from(ip!['wan'] as Map) : null;
    final users = item(mods['user_list']);
    final model = _s(sys['model']).isNotEmpty ? _s(sys['model']) : _s(sys['product_class']);
    return UbiquitiStatus(
      hostname: '',
      firmware: firmware(sys['software_version']),
      uptimeSeconds: intOf(ov?['runtime']),
      ssid: '',
      mode: 'router',
      signalDbm: null,
      noiseFloorDbm: null,
      ccqPercent: null,
      distanceMeters: null,
      txRateKbps: null,
      rxRateKbps: null,
      lanPorts: const [],
      peerMac: null,
      peerCount: online(ov, users),
      baseUrl: baseUrl,
      vendor: ReyeeService.vendor,
      model: model,
      wanOnlineSeconds: wanOnline(ov),
      dhcpCount: dhcpCount(item(mods['dhcp_lease'])),
      wanType: wanTypeName(_s(wan?['proto'])),
      clients: clients(users),
      wanLinkMbps: wanLinkMbps(item(mods['port_status'])),
    );
  }
}

/// واي فاي Reyee (وحدة `wireless`) — قارئٌ وبانٍ صرفان.
class ReyeeWifi {
  ReyeeWifi._();

  /// الشبكات الرئيسيّة كما تجمعها صفحة الجهاز («masterWifi»: wlanId 1 و2) — لا الذكيّة ولا الألعاب ولا الضيوف.
  static bool isMain(Map<String, dynamic> e) {
    final id = '${e['wlanId'] ?? ''}'.trim();
    return (id == '1' || id == '2') && '${e['guest'] ?? ''}' != 'true';
  }

  static bool _open(Object? mode) => '${mode ?? ''}'.trim().toLowerCase() == 'open';

  /// relatedRadio ⇒ النطاق: «1» 2.4G · «2» 5G · «1,2» للنطاقين.
  static String band(Object? related) {
    final r = '${related ?? ''}'.split(RegExp(r'\s*,\s*')).where((x) => x.isNotEmpty).toSet();
    if (r.contains('1') && r.contains('2')) return '2.4G/5G';
    if (r.contains('1')) return '2.4G';
    if (r.contains('2')) return '5G';
    return '';
  }

  static String security(Object? mode) {
    final m = '${mode ?? ''}'.trim().toLowerCase();
    if (m.isEmpty) return '';
    if (_open(m)) return tl('مفتوحة');
    final wpa3 = m.contains('wpa3') || m.contains('sae');
    final wpa2 = m.contains('wpa2');
    final wpa1 = RegExp(r'(^|[^a-z0-9])wpa(-|_|$)').hasMatch(m) || m.startsWith('wpa_') || m.startsWith('wpa-psk');
    if (wpa2 && wpa3) return 'WPA2/WPA3';
    if (wpa3) return 'WPA3';
    if (wpa1 && wpa2) return 'WPA/WPA2';
    if (wpa2) return 'WPA2';
    if (wpa1) return 'WPA';
    return m.toUpperCase();
  }

  static List<Map<String, dynamic>> _ssids(Map<String, dynamic> w) {
    final l = w['ssidList'];
    if (l is! List) return const [];
    return [for (final e in l) if (e is Map) Map<String, dynamic>.from(e)];
  }

  /// الإعداد ⇒ الشبكات الرئيسيّة مرتّبةً بـwlanId. كلمة سرّ null = مفتوحة (لا شيء يُغيَّر).
  static List<RouterWifi> parse(Map<String, dynamic> w) {
    final main = _ssids(w).where(isMain).toList()
      ..sort((a, b) => '${a['wlanId']}'.compareTo('${b['wlanId']}'));
    return [
      for (final e in main)
        RouterWifi(
          band: band(e['relatedRadio']),
          ssid: '${e['ssidName'] ?? ''}',
          password: _open(e['encryptionMode']) ? null : '${e['password'] ?? ''}',
          enabled: '${e['enable'] ?? 'true'}' != 'false',
          security: security(e['encryptionMode']),
          ref: '${e['wlanId']}',
        ),
    ];
  }

  /// كلمة الشبكات الرئيسيّة غير المفتوحة كلّها = [pass]؟ (تأكيد الحفظ بقراءةٍ جديدة)
  static bool saved(Map<String, dynamic> w, String pass) {
    final locked = _ssids(w).where(isMain).where((e) => !_open(e['encryptionMode'])).toList();
    return locked.isNotEmpty && locked.every((e) => '${e['password'] ?? ''}' == pass);
  }

  /// جسم تغيير الاسم ([names]: wlanId ⇒ الاسم الجديد، للرئيسيّة وحدها) بطريقة [submit] نفسها، ومعه الحكم: `taken` حين يطابق اسمٌ جديد
  /// اسم شبكةٍ أخرى (اسمٌ واحدٌ للنطاقين يجعل الصفحة تدمجهما — ليس تغيير اسم)، و`none` حين لا شبكة رئيسيّة بهذه المعرّفات.
  static ({Map<String, dynamic>? body, String? why}) rename(Map<String, dynamic> w, Map<String, String> names) {
    final copy = jsonDecode(jsonEncode(w)) as Map<String, dynamic>;
    copy
      ..remove('configId')
      ..remove('configTime')
      ..remove('currentTime');
    final list = copy['ssidList'];
    if (list is! List) return (body: null, why: 'none');
    final kept = <Object?>[];
    final hit = <String>{};
    for (final e in list) {
      if (e is! Map) {
        kept.add(e);
        continue;
      }
      if ('${e['ssidName'] ?? ''}'.isEmpty) continue;
      final id = '${e['wlanId'] ?? ''}'.trim();
      if (isMain(Map<String, dynamic>.from(e)) && names.containsKey(id)) {
        e['ssidName'] = names[id];
        hit.add(id);
      }
      kept.add(e);
    }
    if (hit.isEmpty) return (body: null, why: 'none');
    final all = [for (final e in kept) if (e is Map) '${e['ssidName'] ?? ''}'];
    if (all.toSet().length != all.length) return (body: null, why: 'taken');
    copy['ssidList'] = kept;
    return (body: copy, why: null);
  }

  /// أسماء الرئيسيّة كما طُلبت؟ (تأكيد تغيير الاسم بقراءةٍ جديدة)
  static bool named(Map<String, dynamic> w, Map<String, String> names) {
    final main = {for (final e in _ssids(w).where(isMain)) '${e['wlanId']}'.trim(): '${e['ssidName'] ?? ''}'};
    return names.entries.every((n) => main[n.key] == n.value);
  }

  /// جسم الحفظ كما تبنيه الصفحة: الكائن المقروء كلّه بلا configId/configTime/currentTime (يحذفها `$apiArr`) وبلا شبكةٍ بلا اسم
  /// (`_postWifiData`)، والكلمة الجديدة في الرئيسيّة غير المفتوحة وحدها — كلّ حقلٍ آخر كما قُرئ. null ⇒ لا شبكة رئيسيّة بكلمة سرّ.
  static Map<String, dynamic>? submit(Map<String, dynamic> w, String newPass) {
    final copy = jsonDecode(jsonEncode(w)) as Map<String, dynamic>;
    copy
      ..remove('configId')
      ..remove('configTime')
      ..remove('currentTime');
    final list = copy['ssidList'];
    if (list is! List) return null;
    var any = false;
    final kept = <Object?>[];
    for (final e in list) {
      if (e is! Map) {
        kept.add(e);
        continue;
      }
      if ('${e['ssidName'] ?? ''}'.isEmpty) continue;
      final m = Map<String, dynamic>.from(e);
      if (isMain(m) && !_open(m['encryptionMode'])) {
        e['password'] = newPass;
        any = true;
      }
      kept.add(e);
    }
    if (!any) return null;
    copy['ssidList'] = kept;
    return copy;
  }
}

/// جلسة دخولٍ واحدة على جهاز.
class _Sess {
  _Sess(this.key, this.host, this.sid, this.cookie, this.tag);
  final String key;
  final String host;
  final String sid;
  final String cookie;

  /// بصمة كلمة السرّ التي فتحتها (لا تُتبنّى بكلمةٍ أخرى).
  final String tag;
  bool lost = false;
  bool closed = false;
  Timer? linger;
}

class ReyeeService {
  ReyeeService._();

  static const vendor = 'reyee';
  static const _connect = Duration(seconds: 4);
  static const _read = Duration(seconds: 8);

  /// ما يقرؤه الفحص في طلبٍ واحد — ⛔ لا `wireless` ولا `network` (فيهما مفاتيح الواي فاي وباسورد PPPoE).
  static const readModules = ['sysinfo', 'overview', 'ipinfo', 'port_status', 'user_list', 'dhcp_lease'];
  static const _userListData = {'devType': 'all', 'dataType': 'timely'};

  /// صفحة دخولٍ أقدم من هذا تُقرأ من جديد قبل الدخول (العدّاد يتغيّر بمحاولات غيرنا).
  static const helloFreshFor = Duration(seconds: 10);

  /// للاختبار: أصل الجهاز (منفذٌ محلّيّ لجهازٍ وهميّ).
  @visibleForTesting
  static String Function(String host) baseFor = (h) => 'http://$h';

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// للاختبار: ملحٌ ثابت لتعمية كلمة السرّ (null ⇒ عشوائيّ كالصفحة).
  @visibleForTesting
  static List<int>? Function() saltFor = () => null;

  /// جلسة الفحص تبقى مركونةً هذه المدّة لتتبنّاها نبضة الكرت الحيّة (لا صفحةٌ ولا دخولٌ ثانٍ عند فتح الكرت)، ثمّ تُغلق.
  /// صفرٌ ⇒ خروجٌ فوريّ بعد القراءة (الاختبارات).
  @visibleForTesting
  static Duration linger = const Duration(seconds: 12);

  static final _issues = <String, ({ReyeeIssue issue, String trace, int? lockLeft, DateTime at})>{};
  static final _rejected = <String, Set<String>>{};
  static final _manualAt = <String, DateTime>{};
  static final _hellos = <String, ReyeeHello>{};
  static final _parked = <String, _Sess>{};
  static final _live = <String, Set<ReyeeLive>>{};

  static ({ReyeeIssue issue, String trace, int? lockLeft})? lastIssue(String host) {
    final i = _issues[host.trim()];
    return i == null ? null : (issue: i.issue, trace: i.trace, lockLeft: i.lockLeft);
  }

  /// آخر ما نعرفه من صفحة دخول الجهاز (بعدّاده كما صار بعد محاولاتنا) — للمرشّح التالي بلا قراءةٍ ثانية.
  static ReyeeHello? lastHello(String host) => _hellos[host.trim()];

  /// «حفظ وفحص الجهاز» ([manual]): المرفوضة تُجرَّب مرّةً، والحدّ ٨ محاولاتٍ دقيقةً واحدة. وبلاه (اعتماداتٌ تغيّرت): الرفض وحده يُنسى.
  static void forget(String host, {bool manual = false}) {
    final h = host.trim();
    _issues.remove(h);
    _rejected.remove(h);
    if (manual) _manualAt[h] = clock();
  }

  static void reset() {
    _issues.clear();
    _rejected.clear();
    _manualAt.clear();
    _hellos.clear();
    for (final s in _parked.values.toList()) {
      s.linger?.cancel();
      unawaited(_logout(s));
    }
    _parked.clear();
    _live.clear();
  }

  static void _note(String host, ReyeeIssue issue, String trace, {int? lockLeft}) =>
      _issues[host] = (issue: issue, trace: trace, lockLeft: lockLeft, at: clock());

  static String _tag(String pass) => md5.convert(utf8.encode('reyee:$pass')).toString();

  /// مفتاح الجلسات بطريقها (مباشر أو ممرّ «وضع VPN») — جلسةٌ فُتحت من طريقٍ لا تُستعمل من الآخر.
  static String _key(String host) => '${DeviceNet.cpePiped ? 'vpn|' : ''}${host.trim()}';

  static const _salt = 'Web@Rj\$2020!';

  /// ترويستا التوقيع اللتان ترسلهما واجهة الجهاز مع كلّ نداء API (`md5(ثابت + طول الجسم)` و`md5(ثابت + الجسم)`) — لا تفرضهما
  /// البرامج المقيسة، ونرسلهما كالصفحة كي لا يتغيّر شيءٌ إن فرضهما برنامجٌ أحدث.
  static Map<String, String> _sign(String body) => {
        'Content-Accept': md5.convert(utf8.encode('$_salt${utf8.encode(body).length}')).toString(),
        'Contents-Accept': md5.convert(utf8.encode('$_salt$body')).toString(),
      };

  static Future<({int status, HttpHeaders headers, String body})?> _send(
    String host,
    String method,
    String path, {
    String? cookie,
    String? json,
    bool sign = false,
    Duration? timeout,
  }) async {
    final base = baseFor(host);
    final client = DeviceNet.cpeHttp(HttpClient()..connectionTimeout = _connect);
    try {
      final req = await client.openUrl(method, Uri.parse('$base$path')).timeout(_connect);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.refererHeader, '$base/cgi-bin/luci/');
      if (cookie != null && cookie.isNotEmpty) req.headers.set(HttpHeaders.cookieHeader, cookie);
      if (json != null) {
        final bytes = utf8.encode(json);
        req.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
        if (sign) _sign(json).forEach(req.headers.set);
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(timeout ?? _read);
      final bytes = await res.fold<List<int>>(<int>[], (a, b) => a..addAll(b)).timeout(timeout ?? _read);
      return (status: res.statusCode, headers: res.headers, body: utf8.decode(bytes, allowMalformed: true));
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Object? _json(String body) {
    try {
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }

  /// صفحة الدخول وحدها (بلا اعتماد) ⇒ ما تقوله، وإلّا null (لا يجاوب أو ليس Reyee).
  static Future<ReyeeHello?> hello(String host, {Duration? timeout}) async {
    final h = host.trim();
    final r = await _send(h, 'GET', '/cgi-bin/luci/?stamp=${clock().millisecondsSinceEpoch ~/ 1000}',
        timeout: timeout ?? const Duration(seconds: 7));
    if (r == null || r.status != 200) return null;
    final hello = ReyeeHello.parse(r.body, at: clock());
    if (hello != null) _hellos[h] = hello;
    return hello;
  }

  /// أهو Reyee؟ (التعرّف وحده — صفحة الدخول بلا اعتماد).
  static Future<bool> detect(String host) async => (await hello(host)) != null;

  static String _cookieFrom(HttpHeaders h) {
    final out = <String>[];
    for (final c in h[HttpHeaders.setCookieHeader] ?? const <String>[]) {
      final kv = c.split(';').first.trim();
      if (kv.contains('=')) out.add(kv);
    }
    return out.join('; ');
  }

  static bool _manual(String h) {
    final at = _manualAt[h];
    return at != null && clock().difference(at) < const Duration(minutes: 1);
  }

  /// دخولٌ واحد بحرّاس الصفحة ⇒ الجلسة، وإلّا null والسبب في [lastIssue]. المرفوضة لا تُرسل ثانيةً.
  static Future<_Sess?> _login(String h, String pass, ReyeeHello hello) async {
    if (hello.key.isEmpty || hello.loginNum < 0) {
      _note(h, ReyeeIssue.unknownLogin, 'login page without key/counter');
      return null;
    }
    final left = hello.lockLeft(clock());
    if (left != null) {
      _note(h, ReyeeIssue.locked, 'locked ${hello.loginNum}', lockLeft: left);
      return null;
    }
    final cap = _manual(h) ? 8 : 5;
    if (hello.loginNum >= cap) {
      _note(h, ReyeeIssue.tooManyFails, 'fails ${hello.loginNum}');
      return null;
    }
    final tag = _tag(pass);
    if (_rejected[h]?.contains(tag) ?? false) {
      _note(h, ReyeeIssue.rejected, 'remembered');
      return null;
    }
    final body = jsonEncode({
      'method': 'login',
      'params': {
        'password': ReyeeCrypto.encrypt(pass, hello.key, salt: saltFor()),
        if (hello.username != null) 'username': hello.username,
        'time': '${clock().millisecondsSinceEpoch ~/ 1000}',
        'encry': true,
        'limit': hello.limit,
        'setInit': false,
      },
    });
    final r = await _send(h, 'POST', '/cgi-bin/luci/api/auth', json: body);
    if (r == null) {
      _note(h, ReyeeIssue.unreachable, 'login no-reply');
      return null;
    }
    final j = r.status == 200 ? _json(r.body) : null;
    if (j is! Map) {
      _note(h, ReyeeIssue.readFailed, 'login http ${r.status}');
      return null;
    }
    final data = j['data'];
    if (data is String) {
      // «3 محاولات فاشلة متتالية… بعد N ثانية» — رفضٌ قبل فحص كلمة السرّ (الكلمة الخامسة عدد الثواني كما تقرؤها الصفحة)
      final parts = data.trim().split(RegExp(r'\s+'));
      final n = parts.length > 4 ? int.tryParse(parts[4]) : null;
      _note(h, ReyeeIssue.locked, 'cooldown', lockLeft: n ?? 60);
      return null;
    }
    final sid = data is Map ? '${data['sid'] ?? ''}' : '';
    if (sid.isNotEmpty && sid != 'null' && (data as Map)['result'] != 'fail') {
      _issues.remove(h);
      return _Sess(_key(h), h, sid, _cookieFrom(r.headers), tag);
    }
    // رفضٌ صريح كما تحكم الصفحة (data بلا sid، أو result:fail) — عُدّ على الجهاز، فلا يُعاد.
    (_rejected[h] ??= <String>{}).add(tag);
    _hellos[h] = hello.afterFailure(clock());
    _note(h, ReyeeIssue.rejected, 'login rejected');
    return null;
  }

  static Future<void> _logout(_Sess s) async {
    if (s.closed) return;
    s.closed = true;
    s.linger?.cancel();
    if (s.lost) return;
    const body = '{"method":"logout","params":{}}';
    await _send(s.host, 'POST', '/cgi-bin/luci/api/common?auth=${s.sid}',
        cookie: s.cookie, json: body, sign: true, timeout: const Duration(seconds: 4));
  }

  /// طلب cmdArr واحد بعدّة وحدات ⇒ ردّ كلّ وحدةٍ باسمها. [lost]: الجلسة انتهت (403) — لا تُستعمل بعدها.
  static Future<({Map<String, Object?>? mods, bool lost})> _cmd(_Sess s, List<String> modules) async {
    final body = jsonEncode({
      'method': 'cmdArr',
      'params': {
        'device': 'pc',
        'params': [
          for (final m in modules)
            {
              'method': 'devSta.get',
              'params': {
                'module': m,
                if (m == 'user_list') 'data': _userListData,
                if (m == 'dhcp_lease') 'data': const <String, Object>{},
              },
            },
        ],
      },
    });
    final r = await _send(s.host, 'POST', '/cgi-bin/luci/api/cmd?auth=${s.sid}', cookie: s.cookie, json: body, sign: true);
    if (r == null) return (mods: null, lost: false);
    if (r.status == 401 || r.status == 403) {
      s.lost = true;
      return (mods: null, lost: true);
    }
    final j = r.status == 200 ? _json(r.body) : null;
    final data = j is Map ? j['data'] : null;
    if (data is! List || data.length != modules.length) return (mods: null, lost: false);
    return (mods: {for (var i = 0; i < modules.length; i++) modules[i]: data[i]}, lost: false);
  }

  static void _park(_Sess s) {
    if (linger == Duration.zero || s.lost || s.closed) {
      unawaited(_logout(s));
      return;
    }
    final old = _parked[s.key];
    if (old != null && !identical(old, s)) {
      old.linger?.cancel();
      unawaited(_logout(old));
    }
    _parked[s.key] = s;
    s.linger?.cancel();
    s.linger = Timer(linger, () {
      if (identical(_parked[s.key], s)) _parked.remove(s.key);
      unawaited(_logout(s));
    });
  }

  static _Sess? _takeParked(String key, String tag) {
    final s = _parked[key];
    if (s == null || s.tag != tag || s.lost || s.closed) return null;
    _parked.remove(key);
    s.linger?.cancel();
    s.linger = null;
    return s;
  }

  static ReyeeLive? _liveFor(String key, String tag) {
    for (final l in _live[key] ?? const <ReyeeLive>{}) {
      if (!l._s.lost && !l._s.closed && l._s.tag == tag) return l;
    }
    return null;
  }

  /// قراءةٌ كاملة في طلبٍ واحد. جلسة الكرت الحيّة أو جلسةٌ مركونة ⇒ بها (لا صفحة ولا دخول)؛ وإلّا الصفحة ⇒ دخول ⇒ القراءة ⇒ ركنٌ
  /// قصير ثمّ خروج. [hello]: صفحةٌ قُرئت للتوّ (تعرّف السباق) — أقدم من [helloFreshFor] تُقرأ من جديد. null ⇒ السبب في [lastIssue].
  static Future<UbiquitiStatus?> readOnce(String host, String password, {ReyeeHello? hello}) async {
    final h = host.trim();
    final key = _key(h);
    final tag = _tag(password);
    final live = _liveFor(key, tag);
    if (live != null) {
      final r = await _cmd(live._s, readModules);
      if (r.mods != null) return _status(h, r.mods!);
      if (!r.lost) {
        _note(h, ReyeeIssue.unreachable, 'live read no-reply');
        return null;
      }
    }
    final parked = _takeParked(key, tag);
    if (parked != null) {
      final r = await _cmd(parked, readModules);
      if (r.mods != null) {
        _park(parked);
        return _status(h, r.mods!);
      }
      if (!r.lost) {
        _park(parked);
        _note(h, ReyeeIssue.unreachable, 'parked read no-reply');
        return null;
      }
    }
    final fresh = hello != null && clock().difference(hello.at) < helloFreshFor ? hello : await ReyeeService.hello(h);
    if (fresh == null) {
      _note(h, ReyeeIssue.unreachable, 'no login page');
      return null;
    }
    final s = await _login(h, password, fresh);
    if (s == null) return null;
    final r = await _cmd(s, readModules);
    if (r.mods == null) {
      _note(h, r.lost ? ReyeeIssue.readFailed : ReyeeIssue.unreachable, r.lost ? 'session refused read' : 'read no-reply');
      if (linger == Duration.zero) {
        await _logout(s);
      } else {
        unawaited(_logout(s));
      }
      return null;
    }
    final snap = _status(h, r.mods!);
    if (linger == Duration.zero) {
      await _logout(s);
    } else {
      _park(s);
    }
    return snap;
  }

  static UbiquitiStatus? _status(String h, Map<String, Object?> mods) {
    final snap = ReyeeParse.status(mods, baseUrl: baseFor(h));
    if (snap == null) {
      _note(h, ReyeeIssue.readFailed, 'sysinfo unreadable');
      return null;
    }
    _issues.remove(h);
    return snap;
  }

  /// جلسةٌ حيّة لنبضة الكرت: تتبنّى جلسة الفحص المركونة إن وُجدت (لا دخولٌ ثانٍ)، وإلّا الصفحة ⇒ دخول. null ⇒ السبب في [lastIssue].
  static Future<RouterLive?> openLive(String host, String password) async {
    final h = host.trim();
    final key = _key(h);
    final tag = _tag(password);
    var s = _takeParked(key, tag);
    if (s == null) {
      final hl = await ReyeeService.hello(h);
      if (hl == null) {
        _note(h, ReyeeIssue.unreachable, 'no login page');
        return null;
      }
      s = await _login(h, password, hl);
      if (s == null) return null;
    }
    final l = ReyeeLive._(s);
    (_live[key] ??= <ReyeeLive>{}).add(l);
    return l;
  }

  /// للاختبار: جلساتٌ مركونة الآن.
  @visibleForTesting
  static int get parkedCount => _parked.length;

  /// للاختبار: مهلة ما بين الحفظ وقراءة التأكيد (الجهاز يكتب الإعداد ثمّ يطبّقه).
  @visibleForTesting
  static Duration verifyDelay = const Duration(milliseconds: 1500);

  /// عمليّةٌ بجلسة: جلسة الكرت الحيّة أو المركونة إن وُجدت (لا صفحة ولا دخول)، وإلّا صفحة ⇒ دخول. جلسةٌ رُفضت (403) قبل أن تُنفَّذ ⇒
  /// دخولٌ جديد مرّةً واحدة. بعدها تُركن للتالية ([keep]) أو تُغلق.
  static Future<T?> _withSession<T>(String h, String pass, Future<T?> Function(_Sess s) fn, {bool keep = true}) async {
    final key = _key(h);
    final tag = _tag(pass);
    final live = _liveFor(key, tag);
    if (live != null) {
      final r = await fn(live._s);
      if (!live._s.lost) return r;
    }
    final parked = _takeParked(key, tag);
    if (parked != null) {
      final r = await fn(parked);
      if (!parked.lost) {
        if (keep) {
          _park(parked);
        } else {
          parked.closed = true;
        }
        return r;
      }
    }
    final hl = await ReyeeService.hello(h);
    if (hl == null) {
      _note(h, ReyeeIssue.unreachable, 'no login page');
      return null;
    }
    final s = await _login(h, pass, hl);
    if (s == null) return null;
    final r = await fn(s);
    if (!keep || s.lost) {
      s.closed = true;
    } else if (linger == Duration.zero) {
      await _logout(s);
    } else {
      _park(s);
    }
    return r;
  }

  static RouterFail _fail(String h) => switch (_issues[h]?.issue) {
        ReyeeIssue.rejected => RouterFail.rejected,
        ReyeeIssue.locked || ReyeeIssue.tooManyFails => RouterFail.locked,
        ReyeeIssue.unreachable => RouterFail.unreachable,
        _ => RouterFail.failed,
      };

  /// إعداد الواي فاي كما تقرؤه الصفحة (`acConfig.get` وحدة `wireless`) — null: لم يُقرأ (والجلسة قد تُعلَّم ضائعة).
  static Future<Map<String, dynamic>?> _wireless(_Sess s) async {
    final r = await _call(s, 'acConfig.get', {'module': 'wireless', ..._uiParams});
    return r == null ? null : ReyeeParse.item(r);
  }

  /// ما يضيفه `$apiArr` في الصفحة لكلّ وحدة بقيمه الافتراضيّة (noParse/async/remoteIp) — نرسله كما ترسله لوحدة الواي فاي.
  static const _uiParams = <String, Object?>{'noParse': false, 'async': null, 'remoteIp': false};

  /// نداء cmdArr واحد بأمرٍ واحد ⇒ عنصر ردّه (كائن أو «''»)؛ null: لا ردّ أو رفضٌ (403 ⇒ الجلسة ضائعة).
  static Future<Object?> _call(_Sess s, String method, Map<String, Object?> params) async {
    final body = jsonEncode({
      'method': 'cmdArr',
      'params': {
        'device': 'pc',
        'params': [
          {'method': method, 'params': params},
        ],
      },
    });
    final r = await _send(s.host, 'POST', '/cgi-bin/luci/api/cmd?auth=${s.sid}',
        cookie: s.cookie, json: body, sign: true, timeout: const Duration(seconds: 20));
    if (r == null) return null;
    if (r.status == 401 || r.status == 403) {
      s.lost = true;
      return null;
    }
    final j = r.status == 200 ? _json(r.body) : null;
    if (j is! Map) return null;
    final code = '${j['code'] ?? '0'}';
    if (code != '0') return null;
    final data = j['data'];
    if (data is! List || data.isEmpty) return '';
    return data.first ?? '';
  }

  /// ردّ حفظٍ صريحٌ بالرفض (كائنٌ بـcode غير 0 أو result:fail)؟ — الحكم الأخير لقراءة التأكيد.
  static bool _refused(Object? item) {
    final m = ReyeeParse.item(item);
    if (m == null) return false;
    final code = '${m['code'] ?? '0'}';
    return code != '0' || '${m['result'] ?? ''}'.toLowerCase() == 'fail';
  }

  /// شبكات الواي فاي الرئيسيّة بكلمات سرّها (عرضٌ ونسخ).
  static Future<RouterResult<List<RouterWifi>>> readWifi(String host, String password) async {
    final h = host.trim();
    final w = await _withSession<Map<String, dynamic>>(h, password, _wireless);
    if (w == null) {
      if (_issues[h] == null || _issues[h]!.issue == ReyeeIssue.readFailed) {
        _note(h, ReyeeIssue.readFailed, 'wifi read');
      }
      return RouterResult.fail(_fail(h), _issues[h]?.trace);
    }
    final list = ReyeeWifi.parse(w);
    if (list.isEmpty) return const RouterResult.fail(RouterFail.noPsk, 'no main wifi');
    return RouterResult.ok(list);
  }

  /// كلمة سرّ الواي فاي الجديدة بحفظ الصفحة نفسه (`acConfig.set` وحدة `wireless` — الإعداد كلّه كما قُرئ والكلمة وحدها جديدة)،
  /// ثمّ قراءةٌ تؤكّد (ومرّةً ثانية بعد ٣ث إن لم يظهر بعد). ⛔ لا يُرسل شيءٌ لكلمةٍ يرفضها [wifiPasswordProblem].
  static Future<RouterResult<List<RouterWifi>>> setWifiPassword(String host, String password, String newPass) async {
    final h = host.trim();
    final bad = wifiPasswordProblem(newPass);
    if (bad != null) return RouterResult.fail(RouterFail.failed, bad);
    final res = await _withSession<RouterResult<List<RouterWifi>>>(h, password, (s) async {
      final cur = await _wireless(s);
      if (cur == null) return s.lost ? null : const RouterResult.fail(RouterFail.failed, 'wifi read');
      final body = ReyeeWifi.submit(cur, newPass);
      if (body == null) return const RouterResult.fail(RouterFail.noPsk);
      final put = await _call(s, 'acConfig.set', {'module': 'wireless', ..._uiParams, 'data': body});
      if (s.lost) return null;
      if (_refused(put)) return const RouterResult.fail(RouterFail.failed, 'wireless set refused');
      // ردٌّ ضائع لا يُحكم عليه — القراءة تحسم
      await Future<void>.delayed(verifyDelay);
      var after = await _wireless(s);
      if (after != null && !ReyeeWifi.saved(after, newPass)) {
        await Future<void>.delayed(verifyDelay * 2);
        after = await _wireless(s);
      }
      if (after == null) return const RouterResult.fail(RouterFail.failed, 'verify read');
      return ReyeeWifi.saved(after, newPass)
          ? RouterResult.ok(ReyeeWifi.parse(after))
          : const RouterResult.fail(RouterFail.failed, 'not saved');
    });
    return res ?? RouterResult.fail(_fail(h), _issues[h]?.trace);
  }

  /// اسم الشبكة الجديد ([names]: wlanId ⇒ الاسم — 2.4G و5G كلٌّ باسمه، أو واحدٌ للنطاقين) بحفظ الصفحة نفسه كما في الكلمة، ثمّ قراءةٌ
  /// تؤكّد. ⛔ لا يُرسل شيءٌ لاسمٍ يرفضه [wifiNameProblem] أو يطابق اسم شبكةٍ أخرى في الراوتر.
  static Future<RouterResult<List<RouterWifi>>> setWifiNames(String host, String password, Map<String, String> names) async {
    final h = host.trim();
    if (names.isEmpty) return const RouterResult.fail(RouterFail.failed, 'no names');
    for (final n in names.values) {
      final bad = wifiNameProblem(n);
      if (bad != null) return RouterResult.fail(RouterFail.failed, bad);
    }
    if (names.values.toSet().length != names.length) return const RouterResult.fail(RouterFail.nameTaken);
    final res = await _withSession<RouterResult<List<RouterWifi>>>(h, password, (s) async {
      final cur = await _wireless(s);
      if (cur == null) return s.lost ? null : const RouterResult.fail(RouterFail.failed, 'wifi read');
      final b = ReyeeWifi.rename(cur, names);
      if (b.why == 'taken') return const RouterResult.fail(RouterFail.nameTaken);
      if (b.body == null) return const RouterResult.fail(RouterFail.failed, 'no main wifi');
      final put = await _call(s, 'acConfig.set', {'module': 'wireless', ..._uiParams, 'data': b.body});
      if (s.lost) return null;
      if (_refused(put)) return const RouterResult.fail(RouterFail.failed, 'wireless set refused');
      await Future<void>.delayed(verifyDelay);
      var after = await _wireless(s);
      if (after != null && !ReyeeWifi.named(after, names)) {
        await Future<void>.delayed(verifyDelay * 2);
        after = await _wireless(s);
      }
      if (after == null) return const RouterResult.fail(RouterFail.failed, 'verify read');
      return ReyeeWifi.named(after, names)
          ? RouterResult.ok(ReyeeWifi.parse(after))
          : const RouterResult.fail(RouterFail.failed, 'not saved');
    });
    return res ?? RouterResult.fail(_fail(h), _issues[h]?.trace);
  }

  /// إعادة التشغيل بأمر زرّ الصفحة (`api/system` «reboot»). ردٌّ بالقبول ⇒ مؤكَّد؛ أُرسل وانقطع ⇒ يقلع غالباً. الجلسات كلّها تنتهي معه.
  /// ⛔ لا method غير «reboot» (جاره restoreConfig).
  static Future<RouterResult<RouterReboot>> reboot(String host, String password) async {
    final h = host.trim();
    final res = await _withSession<RouterResult<RouterReboot>>(h, password, (s) async {
      const body = '{"method":"reboot"}';
      final r = await _send(h, 'POST', '/cgi-bin/luci/api/system?auth=${s.sid}',
          cookie: s.cookie, json: body, sign: true, timeout: const Duration(seconds: 10));
      if (r == null) return const RouterResult.ok(RouterReboot(confirmed: false));
      if (r.status == 401 || r.status == 403) {
        s.lost = true;
        return null;
      }
      final j = r.status == 200 ? _json(r.body) : null;
      if (j is Map && '${j['code'] ?? ''}' == '0') return const RouterResult.ok(RouterReboot(confirmed: true));
      await _logout(s);
      return RouterResult.fail(RouterFail.failed, 'reboot http ${r.status}${j is Map ? ' code ${j['code']}' : ''}');
    }, keep: false);
    if (res == null) return RouterResult.fail(_fail(h), _issues[h]?.trace);
    if (res.ok) {
      // الجهاز يقلع: لا جلسةٌ مركونة تُتبنّى ولا حيّةٌ تُطرق
      final key = _key(h);
      final p = _parked.remove(key);
      p?.linger?.cancel();
      if (p != null) p.closed = true;
      for (final l in _live[key] ?? const <ReyeeLive>{}) {
        l._s.lost = true;
      }
    }
    return res;
  }
}

/// نبضة الكرت الحيّة: جلسةٌ واحدة، وطلبٌ واحدٌ خفيف كلّ نبضة — overview (الطراز الذي يعطيه) ومعه قائمة الأجهزة كلّ رابعة؛ وبلا
/// overview قائمة الأجهزة كلّ نبضة (معدّلاتها = الترافيك)، أو كلّ خامسة حين لا يعطي الطراز أيّ معدّل ([RouterSample.rateless]).
class ReyeeLive implements RouterLive {
  ReyeeLive._(this._s);
  final _Sess _s;
  int _n = 0;

  /// يعطي الطراز overview؟ ومعدّل كلّ جهاز؟ (null: لم يُحكم بعد).
  bool? _overview;
  bool? _flows;

  @override
  bool get lost => _s.lost;

  bool get _rateless => _overview == false && _flows == false;

  @override
  Future<RouterSample?> sample() async {
    final i = _n++;
    final wantOverview = _overview != false;
    final wantUsers = _overview == false ? (!_rateless || i % 5 == 0) : (_overview == null || i % 4 == 0);
    if (!wantOverview && !wantUsers) return RouterSample(rateless: true, at: ReyeeService.clock());
    final mods = [if (wantOverview) 'overview', if (wantUsers) 'user_list'];
    final r = await ReyeeService._cmd(_s, mods);
    final got = r.mods;
    if (got == null) return null;
    final ov = wantOverview ? ReyeeParse.item(got['overview']) : null;
    if (wantOverview) _overview = ov != null;
    final users = wantUsers ? ReyeeParse.item(got['user_list']) : null;
    if (users != null && _flows == null) _flows = ReyeeParse.flowsSupported(users);
    // بلا overview: مجموع معدّلات الأجهزة حين يعطيها الطراز — ولا أجهزة متّصلة أصلاً ⇒ صفرٌ حقيقيّ (لا أحد يسحب).
    final ({int down, int up})? rate = ov != null
        ? ReyeeParse.rates(ov)
        : (_flows == true && users != null
            ? (ReyeeParse.flowRates(users) ?? (ReyeeParse.clients(users).isEmpty ? (down: 0, up: 0) : null))
            : null);
    return RouterSample(
      downBps: rate?.down,
      upBps: rate?.up,
      clients: users != null ? ReyeeParse.clients(users) : null,
      online: ov != null ? ReyeeParse.online(ov, null) : null,
      wanOnlineSeconds: ReyeeParse.wanOnline(ov),
      rateless: _rateless,
      at: ReyeeService.clock(),
    );
  }

  /// الكرت يُغلقها قبل كلّ عمليّة (واي فاي/إقلاع) وحين يُغلق — تُركن لحظاتٍ فتتبنّاها العمليّة أو النبضة التالية بلا صفحةٍ ولا دخول،
  /// ثمّ تُغلق (أو فوراً حين لا ركن).
  @override
  Future<void> close() async {
    ReyeeService._live[_s.key]?.remove(this);
    if (_s.lost || _s.closed) return;
    if (ReyeeService.linger == Duration.zero) {
      await ReyeeService._logout(_s);
    } else {
      ReyeeService._park(_s);
    }
  }
}
