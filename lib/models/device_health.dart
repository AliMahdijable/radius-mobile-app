import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Device kind a probe resolved against. Used by the snapshot below
/// so the card can render kind-specific metric rows.
enum DeviceKind { ont, ubiquiti, other }

DeviceKind? deviceKindFromString(String? s) {
  switch (s?.toLowerCase()) {
    case 'ont':
      return DeviceKind.ont;
    case 'ubiquiti':
      return DeviceKind.ubiquiti;
    case 'other':
      return DeviceKind.other;
    default:
      return null;
  }
}

String deviceKindToString(DeviceKind k) {
  switch (k) {
    case DeviceKind.ont:
      return 'ont';
    case DeviceKind.ubiquiti:
      return 'ubiquiti';
    case DeviceKind.other:
      return 'other';
  }
}

/// Optical metrics from a Huawei ONT — direct port of v1's OntOpticalInfo.
class OntOpticalInfo {
  const OntOpticalInfo({
    required this.txPower,
    required this.rxPower,
    required this.voltage,
    required this.temperature,
    required this.bias,
    required this.sendStatus,
    this.vendor = 'huawei',
    this.model = '',
    this.canReboot = false,
  });
  final String txPower;
  final String rxPower;
  final String voltage;
  final String temperature;
  final String bias;
  final String sendStatus;

  /// المورّد: `huawei` (الأصل) أو `zte` (ZXIC MH80، ٢٥ أكتوبر) — يحدّد جلسة الترافيك وتوفّر إعادة التشغيل.
  final String vendor;

  /// الطراز كما يسمّيه الجهاز (ZTE: عنوان الصفحة «MH80») — فارغٌ حين لا يُعرف.
  final String model;

  /// ZTE وحده (١٤ نوفمبر، HS8546V2): في قائمة الحساب الذي دخل به الفحص صفحة إدارة الجهاز التي فيها زرّ «Reboot» ⇒ الكرت
  /// يُظهر زرّ إعادة التشغيل. هواوي لا يقرؤه (زرّه دائماً).
  final bool canReboot;

  bool get isZte => vendor == 'zte';

  OntOpticalInfo withReboot(bool can) => can == canReboot
      ? this
      : OntOpticalInfo(
          txPower: txPower,
          rxPower: rxPower,
          voltage: voltage,
          temperature: temperature,
          bias: bias,
          sendStatus: sendStatus,
          vendor: vendor,
          model: model,
          canReboot: can,
        );

  bool get txOk {
    final v = double.tryParse(txPower);
    return v != null && v >= 0.5 && v <= 5.0;
  }

  bool get rxOk {
    final v = double.tryParse(rxPower);
    return v != null && v >= -27.0 && v <= -3.0;
  }

  bool get voltageOk {
    final v = double.tryParse(voltage);
    return v != null && v >= 3100 && v <= 3500;
  }

  bool get biasOk {
    final v = double.tryParse(bias);
    return v != null && v >= 0 && v <= 90;
  }

  bool get tempOk {
    final v = double.tryParse(temperature);
    return v != null && v >= -10 && v <= 85;
  }

  Map<String, dynamic> toJson() => {
        'tx': txPower,
        'rx': rxPower,
        'v': voltage,
        't': temperature,
        'b': bias,
        's': sendStatus,
        if (vendor != 'huawei') 'vd': vendor,
        if (model.isNotEmpty) 'md': model,
        if (canReboot) 'rb': true,
      };

  /// مخزَّنٌ قبل حقل المورّد ⇒ هواوي كما كان.
  static OntOpticalInfo fromJson(Map<String, dynamic> j) => OntOpticalInfo(
        txPower: (j['tx'] ?? '').toString(),
        rxPower: (j['rx'] ?? '').toString(),
        voltage: (j['v'] ?? '').toString(),
        temperature: (j['t'] ?? '').toString(),
        bias: (j['b'] ?? '').toString(),
        sendStatus: (j['s'] ?? '').toString(),
        vendor: (j['vd'] ?? 'huawei').toString(),
        model: (j['md'] ?? '').toString(),
        canReboot: j['rb'] == true,
      );
}

class OntLoginResult {
  const OntLoginResult({required this.sessionCookie, required this.baseUrl});
  final String sessionCookie;
  final String baseUrl;
}

/// Ubiquiti LAN port (one row per eth interface in the airOS json).
class LanPort {
  const LanPort(
      {required this.name, required this.speed, required this.plugged});
  final String name;
  final String? speed;
  final bool plugged;

  /// موصولٌ والسرعة مجهولة — لا يُصدّرها كلّ جهاز (airOS 5 مثلاً
  /// يعطي `lan_state="ON"` ولا شيء غيرها).
  bool get speedUnknown => plugged && (speed == null || speed!.isEmpty);

  String get displaySpeed {
    if (!plugged) return 'Unplugged';
    // 🐛 كان «موصولٌ بلا سرعة» يُعرَض «Unplugged» — معلومةٌ **معكوسة**
    // تُرسل الفنّيّ إلى السطح والكبل بخير. والفرق بين «لا أعرف سرعته»
    // و«مفصول» هو الفرق بين إجراءين مختلفين تماماً.
    if (speedUnknown) return tl('متّصل');
    final s = speed;
    if (s == null || s == '0Mbps' || s.startsWith('0')) return 'Unplugged';
    if (s.contains('1000')) return '1 Gbps';
    final m = RegExp(r'(\d+)Mbps').firstMatch(s);
    if (m != null) return '${m.group(1)} Mbps';
    return s;
  }

  String get label => name.toUpperCase();

  Map<String, dynamic> toJson() => {
        'n': name,
        's': speed,
        'p': plugged ? 1 : 0,
      };

  static LanPort fromJson(Map<String, dynamic> j) => LanPort(
        name: (j['n'] ?? '').toString(),
        speed: j['s']?.toString(),
        plugged: (j['p'] ?? 0) == 1,
      );
}

/// شبكة واي فاي في راوتر المشترك (الرئيسيّة لكلّ نطاق — لا شبكة الضيوف) — «كلمة سرّ الواي فاي» في الكرت: عرضٌ ونسخٌ وتغيير.
class RouterWifi {
  const RouterWifi({required this.band, required this.ssid, required this.password, required this.enabled, required this.security, this.ref});

  /// «2.4G» · «5G» · '' (راوترٌ بنطاقٍ واحد).
  final String band;
  final String ssid;

  /// كلمة السرّ (PSK) كما يحفظها الراوتر — null لشبكةٍ مفتوحة أو Enterprise/WEP (لا كلمةٌ شخصيّة تُعرض أو تُغيَّر).
  final String? password;
  final bool enabled;

  /// للعرض: «WPA2» · «WPA/WPA2» · «WPA3» · «مفتوحة» · «Enterprise» — '' حين لا يُعرف.
  final String security;

  /// معرّف الشبكة عند الجهاز (طبقات MER «1,1,0»، فهرس CGI، رقم الواجهة…) — للكتابة وحدها.
  final String? ref;

  bool get canChange => password != null;
}

/// Unified snapshot the UI consumes — same shape regardless of kind.
/// جهازٌ متّصلٌ بالراوتر المنزليّ (قائمة المتّصلين المنسدلة في البطاقة). [ip]/[name] قد يكونان null حسب ما يصدّره الراوتر.
class RouterClient {
  const RouterClient({required this.mac, this.ip, this.name, this.wired = false, this.signalDbm, this.band});
  final String mac;
  final String? ip;
  final String? name;
  final bool wired;

  /// إشارة الجهاز اللاسلكيّ عند الراوتر (dBm) ونطاقه («2.4G»/«5G») — حين يقيسها الراوتر (Ruijie Reyee، ٢١ ديسمبر)؛ null لغيره.
  final int? signalDbm;
  final String? band;

  Map<String, dynamic> toJson() => {
        'm': mac,
        if (ip != null && ip!.isNotEmpty) 'i': ip,
        if (name != null && name!.isNotEmpty) 'n': name,
        if (wired) 'w': 1,
        if (signalDbm != null) 's': signalDbm,
        if (band != null && band!.isNotEmpty) 'b': band,
      };

  static RouterClient fromJson(Map<String, dynamic> j) => RouterClient(
        mac: (j['m'] ?? '').toString(),
        ip: j['i']?.toString(),
        name: j['n']?.toString(),
        wired: j['w'] == 1,
        signalDbm: j['s'] is int ? j['s'] as int : null,
        band: j['b']?.toString(),
      );
}

class UbiquitiStatus {
  const UbiquitiStatus({
    required this.hostname,
    required this.firmware,
    required this.uptimeSeconds,
    required this.ssid,
    required this.mode,
    required this.signalDbm,
    required this.noiseFloorDbm,
    required this.ccqPercent,
    required this.distanceMeters,
    required this.txRateKbps,
    required this.rxRateKbps,
    this.rxBytes,
    this.txBytes,
    required this.lanPorts,
    required this.peerMac,
    required this.peerCount,
    required this.baseUrl,
    this.vendor = 'ubnt',
    this.model = '',
    this.wanOnlineSeconds,
    this.dhcpCount,
    this.wanType = '',
    this.clients = const [],
    this.wanLinkMbps,
    this.apIp,
    this.apName,
    this.recipeKind = '',
    this.recipeId = '',
    this.brand = '',
  });

  /// [vendor] كلّ جهازٍ قُرئ بـ«وصفة» من الخادم («الكاشف»). اسم الشركة في الوصفة نصٌّ حرّ قد يطابق قارئاً مدمجاً («tenda») — لو كان هو المورّد
  /// لذهب إلى ذلك القارئ فحصُه التالي ونبضته وكلمات مروره وأوامره. فالجهاز وصفته ([recipeId])، واسم شركته للعرض وحده ([brand]).
  static const recipeVendor = 'recipe';

  /// نوع الجهاز حين قُرئ بوصفة (router/radio/ont) — يقود العرض بلا قائمة مورّدين مكتّبة بالكود، فنوعٌ جديد لا يحتاج تحديث تطبيق.
  final String recipeKind;

  /// معرّف وصفته — يبقى مع اللقطة المحفوظة، فأوّل فحصٍ بعد إعادة فتح التطبيق بها مباشرةً.
  final String recipeId;

  /// اسم شركته كما تقوله الوصفة («Tenda») — فارغٌ لغير الوصفات.
  final String brand;

  /// السكتر الذي يتّصل به النانو (١٦ ديسمبر — المالك: «اي بي السكتر المتصل عليه، والسيستم ايدنتيتي او الديفايس نيم مالته بين
  /// قوسين»): آيبيه واسمه كما يعرفهما النانو نفسه (airOS: ‎`sta.cgi` ‏— ‎`lastip` و‎`remote.hostname`). null = لا يعرفه الجهاز.
  final String? apIp;
  final String? apName;

  /// المورّد: `ubnt` (الأصل — airOS) أو `tplink` (TP-Link Pharos: CPE/WBS، ١٠ نوفمبر) أو `tpclassic` (راوتر TP-Link المنزليّ
  /// القديم — TL-WR741ND وأخواته، ١١ نوفمبر) — نفس القراءات والبطاقات، ويحدّد جلسة الترافيك وتوفّر إعادة التشغيل وتسمية الجهاز.
  final String vendor;

  /// الطراز كما يسمّيه الجهاز («CPE610 v2.0») — فارغٌ حين لا يُعرف (airOS يضعه في [firmware] أو لا يذكره).
  final String model;

  bool get isTplink => vendor == 'tplink';

  /// راوتر TP-Link المنزليّ القديم (واجهة userRpm بمصادقة HTTP Basic): لا رابط لاسلكيّ للمزوّد (لا إشارة ولا CCQ)، و[peerCount]
  /// = أجهزة الوايرلس المتّصلة **الآن** (صفحة Wireless Statistics — لا إيجارات DHCP)، ولا حالة منافذ يصدّرها.
  bool get isTpClassic => vendor == 'tpclassic';

  /// راوتر TP-Link الحديث «Agile» (Archer AX10 & kin — واجهة SPA، دخول RSA+AES، ١١ نوفمبر): كذلك راوترٌ منزليّ، [peerCount] من
  /// قائمتَي الأجهزة اللاسلكيّة والسلكيّة، ومدّة الاتصال من WAN.
  bool get isTpAgile => vendor == 'tpagile';

  /// راوتر Tenda (واجهة GoAhead — F3 وأخواته، ١٢ نوفمبر): دخولٌ بكلمة سرٍّ وحدها، والمتّصلون ومدّة الاتصال والترافيك الحيّ وسرعة منفذ
  /// الإنترنت من صفحتي الحالة والتحكّم بالشبكة.
  bool get isTenda => vendor == 'tenda';

  /// راوتر Tenda بواجهة «Web Master» (نظام Http Server/reasy-ui — سطر AC/FH الأقدم، ٢١ ديسمبر) — دخولٌ بـmd5(كلمة السرّ) واليوزر
  /// الثابت admin؛ قراءةٌ ونفس عمليّات الواي فاي وإعادة التشغيل كبقيّة الراوترات.
  bool get isTendaWm => vendor == 'tendawm';

  /// راوتر TP-Link بواجهة CGI وتعمية GDPR (Archer C50 v4 وأخواته، ١٢ نوفمبر) — يوزر وباسورد.
  bool get isTpCgi => vendor == 'tpcgi';

  /// راوتر TP-Link بواجهة «$.su» وبروتوكول MER (Archer C64 وأخواته على https:8443، ١٢ نوفمبر) — كلمة سرٍّ وحدها.
  bool get isTpMer => vendor == 'tpmer';

  /// راوتر TP-Link بواجهة «$.act» القديمة بلا تعمية وكوكي خام (TL-WR840N v6 · TL-WR845N، ١٥ نوفمبر) — يوزر وباسورد، قراءةٌ وحدها.
  bool get isTpCgiPlain => vendor == 'tp845';

  /// جهاز ميكروتك عند المشترك (١٦ نوفمبر): `mikrotik` نانو لاسلكيّ بوضع station (SXT · LHG · LDF…)، و`mtrouter` راوتر منزليّ
  /// (hAP · hEX…) — يُقرأ بالـAPI ([MikrotikCpeService]). لا SSH يوبيكويتي ولا إقلاعه عليه أبداً.
  bool get isMikrotik => vendor == 'mikrotik' || vendor == 'mtrouter';

  /// راوتر ميكروتك منزليّ عند المشترك.
  bool get isMtRouter => vendor == 'mtrouter';

  /// راوتر Ruijie Reyee (EW3000GX · EW1200G-PRO · EW1200 · EW1300G، ٢١ ديسمبر) — كلمة سرٍّ وحدها، والمتّصلون بإشارة كلّ جهاز،
  /// ومدّة الاتّصال والترافيك الحيّ حين يعطيهما الطراز.
  bool get isReyee => vendor == 'reyee';

  /// جهاز المشترك راوترٌ منزليّ (لا راديو) — ما يُعرض له يختلف: المتّصلون ومدّة الاتصال لا الإشارة والمنافذ.
  bool get isRouter => isTpClassic || isTpAgile || isTenda || isTendaWm || isTpCgi || isTpMer || isTpCgiPlain || isMtRouter || isReyee || recipeKind == 'router';

  /// جهازٌ قُرئ بوصفةٍ من الخادم (أيّ نوع).
  bool get isRecipe => vendor == recipeVendor;

  /// سرعة ربط منفذ الإنترنت (WAN) بالميغابت كما يقولها الراوتر («100») — null حين لا يصدّرها (TP-Link الكلاسيكيّ وAgile).
  final int? wanLinkMbps;

  /// مدّة اتّصال الإنترنت (PPPoE) بالثواني كما يعدّها الراوتر («Online Time») — غير [uptimeSeconds] (تشغيل الجهاز). null = غير معروفة.
  final int? wanOnlineSeconds;

  /// عدد إيجارات DHCP (سلكيّ + لاسلكيّ) — ثانويّ: الإيجار يبقى بعد خروج الجهاز، فلا يُعرض «متّصلاً الآن».
  final int? dhcpCount;

  /// نوع اتّصال الإنترنت كما يسمّيه الراوتر («PPPoE»، «Dynamic IP»…) — فارغٌ لغير الراوتر.
  final String wanType;

  /// الأجهزة المتّصلة بالراوتر المنزليّ (آيبي/ماك/اسم) — تُعرض في قائمةٍ منسدلةٍ بالبطاقة (مغلقةٌ حتى ينقرها الوكيل). فارغةٌ لغير الراوتر
  /// أو حين لا يصدّر الراوتر تفاصيلها. قد تكون أقصر من [peerCount] إن أعطى الراوتر العدّ دون التفاصيل الكاملة.
  final List<RouterClient> clients;

  final String hostname;
  final String firmware;
  final int? uptimeSeconds;
  final String ssid;
  final String mode;
  final int? signalDbm;
  final int? noiseFloorDbm;
  final int? ccqPercent;
  final int? distanceMeters;
  final int? txRateKbps;
  final int? rxRateKbps;
  final List<LanPort> lanPorts;
  final String? peerMac;
  final int? peerCount;

  /// مجموع عدّادات البايت على واجهات البيانات لحظة القراءة.
  ///
  /// airOS يضعها داخل `interfaces[].status` — نفس الكائن الذي تُقرأ
  /// منه `plugged` و`speed`. كانت تصل في كلّ استجابة وتُرمى.
  ///
  /// ⚠️ عدّاد تراكميّ لا معدّل: المعدّل = فرق قراءتين ÷ الزمن بينهما.
  /// ولا ضمان بوجودها — بعض الإصدارات لا تُصدّرها، فتبقى null.
  final int? rxBytes;
  final int? txBytes;
  final String baseUrl;

  /// كيبل المشترك من منافذ الجهاز: أوّل منفذٍ موصولٍ **بسرعةٍ معروفة**، ثمّ أوّل موصول (airOS 5 لا يصدّر سرعة)، ثمّ الأوّل.
  ///
  /// «نانو بمنفذين» (٩ ديسمبر — المالك مع صورة «ETH0 · مفصول» و«ETH1 · 100 Mbps»): NanoStation قدرتها على Main بلا رابط بيانات والراوتر
  /// على Secondary ⇒ الحكم من المنفذ الذي عليه الرابط. وموصولٌ بسرعة صفر (`plugged:1, speed:0` ⇒ سرعةٌ مجهولة هنا) لا يغلب منفذاً برابطٍ
  /// حقيقيّ. قاعدة الخادم نفسها (server/connVpn/prober.js readingOf ‏b8f56bbe) — الهاتف والـVPN يحكمان على الكيبل نفسه.
  LanPort? get primaryLan {
    if (lanPorts.isEmpty) return const LanPort(name: '', speed: null, plugged: false);
    for (final p in lanPorts) {
      if (p.plugged && !p.speedUnknown) return p;
    }
    for (final p in lanPorts) {
      if (p.plugged) return p;
    }
    return lanPorts.first;
  }

  bool get lanUp => primaryLan?.plugged ?? false;
  String? get lanSpeedShort =>
      primaryLan?.plugged == true ? primaryLan?.displaySpeed : null;

  String get signalHealth {
    final s = signalDbm;
    if (s == null) return 'unknown';
    if (s > -65) return 'good';
    if (s > -75) return 'warn';
    return 'bad';
  }

  String get ccqHealth {
    final c = ccqPercent;
    if (c == null) return 'unknown';
    return c >= 80 ? 'good' : 'bad';
  }

  String get lanHealth {
    // الراوتر المنزليّ لا يصدّر حالة منافذه — «مجهول» لا «مفصول» (لا إنذارٌ أحمر كاذب على كلّ راوتر). والوصفة لا تقرأ منافذ لأيّ نوع.
    if (isRouter || isRecipe) return 'unknown';
    if (!lanUp) return 'bad';
    // موصولٌ والسرعة مجهولة ليس عطلاً — لا نصبغه بالأحمر.
    if (primaryLan?.speedUnknown ?? false) return 'unknown';
    final s = primaryLan?.speed ?? '';
    final m = RegExp(r'^(\d+)Mbps').firstMatch(s);
    final mbps = m == null ? null : int.tryParse(m.group(1)!);
    if (mbps == null) return 'bad';
    return mbps >= 100 ? 'good' : 'bad';
  }

  int? get snrDb {
    final s = signalDbm;
    final n = noiseFloorDbm;
    if (s == null || n == null) return null;
    return s - n;
  }

  Map<String, dynamic> toJson() => {
        'h': hostname,
        'f': firmware,
        'up': uptimeSeconds,
        'ssid': ssid,
        'm': mode,
        'sig': signalDbm,
        'nf': noiseFloorDbm,
        'ccq': ccqPercent,
        'dist': distanceMeters,
        'tx': txRateKbps,
        'rx': rxRateKbps,
        'lan': lanPorts.map((p) => p.toJson()).toList(),
        'pm': peerMac,
        'pc': peerCount,
        'b': baseUrl,
        if (vendor != 'ubnt') 'vd': vendor,
        if (model.isNotEmpty) 'md': model,
        if (wanOnlineSeconds != null) 'wos': wanOnlineSeconds,
        if (dhcpCount != null) 'dh': dhcpCount,
        if (wanType.isNotEmpty) 'wt': wanType,
        if (clients.isNotEmpty) 'cl': clients.map((c) => c.toJson()).toList(),
        if (wanLinkMbps != null) 'wl': wanLinkMbps,
        if (apIp != null && apIp!.isNotEmpty) 'ai': apIp,
        if (apName != null && apName!.isNotEmpty) 'an': apName,
        if (recipeKind.isNotEmpty) 'rk': recipeKind,
        if (recipeId.isNotEmpty) 'ri': recipeId,
        if (brand.isNotEmpty) 'br': brand,
      };

  static UbiquitiStatus fromJson(Map<String, dynamic> j) => UbiquitiStatus(
        hostname: (j['h'] ?? '').toString(),
        firmware: (j['f'] ?? '').toString(),
        uptimeSeconds: j['up'] is int ? j['up'] as int : null,
        ssid: (j['ssid'] ?? '').toString(),
        mode: (j['m'] ?? '').toString(),
        signalDbm: j['sig'] is int ? j['sig'] as int : null,
        noiseFloorDbm: j['nf'] is int ? j['nf'] as int : null,
        ccqPercent: j['ccq'] is int ? j['ccq'] as int : null,
        distanceMeters: j['dist'] is int ? j['dist'] as int : null,
        txRateKbps: j['tx'] is int ? j['tx'] as int : null,
        rxRateKbps: j['rx'] is int ? j['rx'] as int : null,
        lanPorts: (j['lan'] as List? ?? const [])
            .whereType<Map>()
            .map((m) => LanPort.fromJson(Map<String, dynamic>.from(m)))
            .toList(),
        peerMac: j['pm']?.toString(),
        peerCount: j['pc'] is int ? j['pc'] as int : null,
        baseUrl: (j['b'] ?? '').toString(),
        // مخزَّنٌ قبل حقل المورّد ⇒ يوبيكويتي كما كان.
        vendor: (j['vd'] ?? 'ubnt').toString(),
        model: (j['md'] ?? '').toString(),
        wanOnlineSeconds: j['wos'] is int ? j['wos'] as int : null,
        dhcpCount: j['dh'] is int ? j['dh'] as int : null,
        wanType: (j['wt'] ?? '').toString(),
        clients: (j['cl'] as List? ?? const [])
            .whereType<Map>()
            .map((m) => RouterClient.fromJson(Map<String, dynamic>.from(m)))
            .toList(),
        wanLinkMbps: j['wl'] is int ? j['wl'] as int : null,
        apIp: j['ai']?.toString(),
        apName: j['an']?.toString(),
        recipeKind: (j['rk'] ?? '').toString(),
        recipeId: (j['ri'] ?? '').toString(),
        brand: (j['br'] ?? '').toString(),
      );

  /// نسخةٌ بقراءاتٍ حيّة أحدث (نبضة الكرت) — ما لم يُعطَ يبقى كما هو؛ والمنافذ تُستبدل كلّها حين تُعطى.
  UbiquitiStatus withLive({
    int? signalDbm,
    int? noiseFloorDbm,
    int? ccqPercent,
    int? txRateKbps,
    int? rxRateKbps,
    int? uptimeSeconds,
    List<LanPort>? lanPorts,
    int? peerCount,
    int? wanOnlineSeconds,
    int? dhcpCount,
    List<RouterClient>? clients,
  }) =>
      UbiquitiStatus(
        hostname: hostname,
        firmware: firmware,
        uptimeSeconds: uptimeSeconds ?? this.uptimeSeconds,
        ssid: ssid,
        mode: mode,
        signalDbm: signalDbm ?? this.signalDbm,
        noiseFloorDbm: noiseFloorDbm ?? this.noiseFloorDbm,
        ccqPercent: ccqPercent ?? this.ccqPercent,
        distanceMeters: distanceMeters,
        txRateKbps: txRateKbps ?? this.txRateKbps,
        rxRateKbps: rxRateKbps ?? this.rxRateKbps,
        rxBytes: rxBytes,
        txBytes: txBytes,
        lanPorts: lanPorts ?? this.lanPorts,
        peerMac: peerMac,
        peerCount: peerCount ?? this.peerCount,
        baseUrl: baseUrl,
        vendor: vendor,
        model: model,
        wanOnlineSeconds: wanOnlineSeconds ?? this.wanOnlineSeconds,
        dhcpCount: dhcpCount ?? this.dhcpCount,
        wanType: wanType,
        clients: clients ?? this.clients,
        wanLinkMbps: wanLinkMbps,
        apIp: apIp,
        apName: apName,
        recipeKind: recipeKind,
        recipeId: recipeId,
        brand: brand,
      );

  /// نسخةٌ بالسكتر وحده (airOS 6: آيبيه واسمه من `sta.cgi` بعد `status.cgi`) — كلّ ما سواه كما هو.
  UbiquitiStatus withSector({String? apIp, String? apName}) => UbiquitiStatus(
        hostname: hostname,
        firmware: firmware,
        uptimeSeconds: uptimeSeconds,
        ssid: ssid,
        mode: mode,
        signalDbm: signalDbm,
        noiseFloorDbm: noiseFloorDbm,
        ccqPercent: ccqPercent,
        distanceMeters: distanceMeters,
        txRateKbps: txRateKbps,
        rxRateKbps: rxRateKbps,
        rxBytes: rxBytes,
        txBytes: txBytes,
        lanPorts: lanPorts,
        peerMac: peerMac,
        peerCount: peerCount,
        baseUrl: baseUrl,
        vendor: vendor,
        model: model,
        wanOnlineSeconds: wanOnlineSeconds,
        dhcpCount: dhcpCount,
        wanType: wanType,
        clients: clients,
        wanLinkMbps: wanLinkMbps,
        apIp: apIp ?? this.apIp,
        apName: apName ?? this.apName,
        recipeKind: recipeKind,
        recipeId: recipeId,
        brand: brand,
      );
}

class UbiquitiLoginResult {
  const UbiquitiLoginResult({
    required this.baseUrl,
    required this.sessionCookie,
    required this.airosVariant,
    this.csrfToken,
  });
  final String baseUrl;
  final String sessionCookie;
  final String? csrfToken;
  final String airosVariant;
}

/// Final unified snapshot the subscriber detail card renders. One of
/// `ont` / `ubnt` is non-null depending on which probe won.
class DeviceHealthSnapshot {
  const DeviceHealthSnapshot({
    required this.kind,
    required this.ip,
    this.ont,
    this.ubnt,
  });
  final DeviceKind kind;
  final String ip;
  final OntOpticalInfo? ont;
  final UbiquitiStatus? ubnt;

  Map<String, dynamic> toJson() => {
        'k': deviceKindToString(kind),
        'ip': ip,
        if (ont != null) 'ont': ont!.toJson(),
        if (ubnt != null) 'ubnt': ubnt!.toJson(),
      };

  static DeviceHealthSnapshot? fromJson(Map<String, dynamic> j) {
    final k = deviceKindFromString(j['k']?.toString());
    if (k == null) return null;
    final ip = (j['ip'] ?? '').toString();
    if (ip.isEmpty) return null;
    OntOpticalInfo? ont;
    UbiquitiStatus? ubnt;
    if (j['ont'] is Map) {
      ont = OntOpticalInfo.fromJson(Map<String, dynamic>.from(j['ont']));
    }
    if (j['ubnt'] is Map) {
      ubnt = UbiquitiStatus.fromJson(Map<String, dynamic>.from(j['ubnt']));
    }
    return DeviceHealthSnapshot(kind: k, ip: ip, ont: ont, ubnt: ubnt);
  }
}
