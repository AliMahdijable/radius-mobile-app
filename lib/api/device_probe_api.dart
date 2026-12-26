import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/net/cpe_recipe.dart';
import '../core/net/cpe_recipe_engine.dart';
import '../core/net/device_net.dart';
import '../core/net/huawei_ont_service.dart';
import '../core/net/reyee_service.dart';
import '../core/net/tenda_service.dart';
import '../core/net/tenda_wm_service.dart';
import '../core/net/zte_ont_service.dart';
import '../core/net/tplink_agile_service.dart';
import '../core/net/mikrotik_cpe_service.dart';
import '../core/net/tplink_cgi_plain_service.dart';
import '../core/net/tplink_cgi_service.dart';
import '../core/net/tplink_classic_service.dart';
import '../core/net/tplink_mer_service.dart';
import '../core/net/tplink_pharos_service.dart';
import '../core/net/ubiquiti_service.dart';
import '../core/net/tcp_reachability.dart';
import '../core/net/windows_icmp.dart';
import '../models/device_health.dart';
import '../services/client_diag.dart';
import '../services/cpe_recipes_store.dart';
import '../services/cpe_unknown_reporter.dart';
import 'company_route.dart';
import 'device_config_api.dart';

/// لماذا لا قراءة لجهاز المشترك — يقوله الكرت بدل «لم يُتمكّن من الوصول» لكلّ شيء.
enum ProbeIssue {
  /// الجهاز ما يجاوب (أو ليس ONT/UBNT معروفاً).
  unreachable,

  /// الجهاز جاوب ورفض اليوزر أو الباسورد.
  loginRejected,

  /// اعتماداتٌ دخلت قبل ورُفضت الآن: صفحة الجهاز مفتوحة بمكانٍ ثانٍ.
  busy,

  /// قافلٌ دقيقة بعد ثلاث محاولاتٍ خاطئة.
  locked,

  /// دخلنا وما رجعت صفحة الضوء.
  readFailed,

  /// دخلنا والصفحات تُجاب، ولا ضوء فيها بصيغةٍ نعرفها — طرازٌ جديد (أثره يُبلَّغ بلا قيم).
  unknownFormat,

  /// صفحة دخول الجهاز تطلب رمزاً لا نعرف من أين تأخذه (برنامج ZTE جديد) — لم نرسل اليوزر والباسورد (دخولٌ ناقص يُحسب
  /// محاولةً غلط ويتّهم الباسورد زوراً)، وشكل الصفحة يُبلَّغ بلا قيم.
  unknownLogin,

  /// جهاز ZTE أو TP-Link ولا يوزر له من الوكيل — لا نجرّب افتراضاً من عندنا.
  needsCredentials,

  /// TP-Link عدّ محاولات دخولٍ غلط كثيرة (دون القفل) — لا نزيدها حتى لا ينقفل.
  tooManyFails,

  /// TP-Link جديد لم يُضبط، أو يطلب تغيير كلمة سرّه من صفحته أوّلاً.
  needsSetup,
}

/// Device probe API — 3-tier credential fallback (per-sub → admin → library)
/// with a stack of caches:
///
///   [_snapCache]     IP → snapshot, 5-min TTL. الأساسي.
///   [_snapByUser]    username → snapshot (نفس entry، فهرس ثاني للـUI).
///   [_kindByIp]      IP → آخر kind ناجح (ONT/UBNT). يجعل الـprobe التالي
///                    يذهب مباشرة للنوع الصحيح بدلاً من parallel race.
///                    مطلب المستخدم 2026-07-12 (تسريع ~50%).
///   [_deadCache]     IP → آخر وقت فشل. IPs الميتة تُتَجاهل 2 دقيقة قبل
///                    إعادة المحاولة (مطلب 2026-07-12، توفير bandwidth
///                    على silent refresh).
///   [_persistPrefs]  SharedPreferences يحفظ _snapCache على القرص بين
///                    الجلسات (مطلب 2026-07-12، "instant load").
///
/// Waves تدعم priority queue: الـpriorityUsernames تُفحص أوّلاً، الباقي
/// يلحق. يُستعمل مع viewport-visible subs في list view.
///
/// «كل الشركات» (٢٢ أكتوبر): كلّ نداءٍ يأخذ `company` (مفتاح شركة الصفّ، null في الوضع العاديّ). الفحص نفسه من الهاتف
/// إلى الجهاز كما هو؛ إعداد المشترك وافتراضات المدير من شركته (موجَّهة)، وكلّ مفاتيح الكاش بها
/// ([DeviceConfigApi.scoped]) — والوضع العاديّ بمفاتيحه القديمة حرفاً.
class DeviceProbeApi {
  static final _snapCache = <String, _Cached>{};
  static final _snapByUser = <String, _Cached>{};
  static final _kindByIp = <String, DeviceKind>{};
  static final _deadCache = <String, DateTime>{};

  /// الفحوص الجارية الآن، مفهرسة بالعنوان الفعّال. تمنع فحصين
  /// متوازيين لجهاز واحد حين تتزامن موجة القائمة مع فتح كارت.
  static final _inFlight = <String, Future<DeviceHealthSnapshot?>>{};

  /// سبب آخر فشلٍ بمفتاح العنوان وبمفتاح المشترك (العنوان الفعّال قد يكون مخصّصاً لا يعرفه الكرت).
  /// [vendor] من سجّل السبب (`zte` · `tplink`) — الكرت يصوغ جملته بحسبه (قفل ZTE دقيقة، وTP-Link ساعتان).
  static final _issueByKey = <String, ({ProbeIssue issue, int? lockLeft, DateTime at, String? vendor, String? brand})>{};
  static final _issueByUser = <String, ({ProbeIssue issue, int? lockLeft, DateTime at, String? vendor, String? brand})>{};

  /// عناوين بُلِّغ أثر «دخلنا ولم نقرأ الضوء» لها في هذه الجلسة.
  static final _readReported = <String>{};

  /// طول جزء رسالة التشخيص (الخادم يقصّ عند ٣٠٠)، وأقصى عدد أجزاء (أسماء صفحات جهازٍ جديد قد تبلغ ألف حرف).
  static const _diagChunk = 290;
  static const _diagParts = 5;

  /// ما سجّله فرع ZTE في الفحص الجاري (بالعنوان) — يُقرأ بعد انتهائه.
  static final _zteIssue = <String, ({ProbeIssue issue, int? lockLeft, DateTime at, String trace})>{};

  /// ما سجّله فرع TP-Link في الفحص الجاري (بالعنوان) — كفرع ZTE: يُقرأ بعد انتهائه.
  static final _tplinkIssue = <String, ({ProbeIssue issue, int? lockLeft, DateTime at, String trace})>{};

  /// مراحل فرع ZTE في الفحص الجاري بأوقاتها (تعرّف ← دخول ← قراءة): فحصٌ انتهت مهلته يُعرف أين وقف، ويُمدَّد ما دام ZTE
  /// في منتصف عمله (صفحاته ~١٤٠ ك.ب وواجهته بطيئة).
  static final _zteSteps = <String, List<({String stage, DateTime at})>>{};

  /// مهلةٌ إضافيّة لجهاز ZTE تجاوز [_probeCap] وهو يعمل — لا تُمنح لجهازٍ لا يجاوب (موجة القائمة لا تنتظره).
  /// ٢٧ أكتوبر على MH80: أوّل «حفظ وفحص» انتهى عند ١٥ ثانية بلا سبب، والثاني قرأ الضوء.
  static Duration _zteExtra = const Duration(seconds: 15);

  /// للاختبار: مهلتان قصيرتان بدل ١٥+١٥ ثانية.
  @visibleForTesting
  static void debugCaps({required Duration probe, required Duration zteExtra}) {
    _probeCap = probe;
    _zteExtra = zteExtra;
  }

  static void _zteMark(String ip, String stage) =>
      (_zteSteps[ip] ??= []).add((stage: stage, at: DateTime.now()));
  static Future<AdminDeviceDefaults>? _adminFetch;

  /// افتراضات كلّ شركةٍ من «كل الشركات» — النجاح يُحفظ للجلسة كالوضع العاديّ، والفشل لا (يُعاد بعد قاطع الدقيقة).
  static final _adminFetchBy = <String, Future<AdminDeviceDefaults?>>{};

  static String _k(String? company, String s) =>
      DeviceConfigApi.scoped(company, s);

  /// مفتاح ذاكرةٍ بطريق الاتّصال (٢٢ نوفمبر — كرت المشترك بـ«وضع VPN» يقرأ جهازه عبر الممرّ، [DeviceNet.cpeZone]): ما قيل عن
  /// عنوانٍ مباشرةً («لم يردّ» من موبايلٍ خارج شبكته) غير ما قيل عنه عبر الممرّ — فلا يُغلق أحدهما الآخر: «ميّت»، الفحص الجاري،
  /// البنگ، و«ليس TP-Link/ميكروتك/…» من تعرّفٍ لم يصل. ما نجح (اللقطة، النوع، الاعتماد الفائز) حقيقةٌ عن الجهاز فواحد.
  static String _rk(String key) => DeviceNet.cpePiped ? 'vpn|$key' : key;

  static const _ttl = Duration(minutes: 5);

  /// عمر القراءة الطازجة: ما دونه لا تعيده الموجة ([needsProbe]) — «الفحص العامّ» يعدّه من موجته.
  static const ttl = _ttl;
  // يطابق v1: 15s cap على probe واحد.
  static Duration _probeCap = const Duration(seconds: 15);

  /// عدد العمّال المتزامنين في موجة الفحص.
  ///
  /// ── لماذا هذا الرقم بالذات ──────────────────────────────────────
  /// زمن الموجة محكومٌ بمعادلةٍ واحدة:
  ///
  ///     (عدد غير القابلين للوصول × ١٥ ثانية) ÷ عدد العمّال
  ///
  /// والخمس عشرة ثابتةٌ لا تُخفَّض: هي `_probeCap`، وتساوي مهلة
  /// `HuaweiOntService` تماماً — وقد رُفعت إلى هذا الحدّ بطلب صاحب
  /// المشروع (٢٠٢٦-٠٧-١٢) بعد أن كانت أربعاً «تفشل مبكراً». فالمتغيّر
  /// الوحيد المتاح هو المقام.
  ///
  /// ورُفع من ٢٥ إلى ٤٠ (٢٠٢٦-٠٩-١٤): يحذف ٣٧٪ من زمن الموجة. وعلى
  /// قائمةٍ فيها ٤٧ جهازاً غير قابلٍ للوصول: ٢٨ ثانية ← ١٨.
  ///
  /// ⚠️ ولم يُرفع إلى ٥٠ رغم أنّها تُنصّف الزمن: الفحص يخرج من الهاتف
  /// **مباشرةً إلى الشبكة المحلّيّة** لا عبر خادمنا، وكلّ فحصٍ يفتح
  /// سلسلتين متوازيتين (Huawei وUBNT). فأربعون عاملاً حِملٌ محسوس على
  /// شبكةٍ متواضعة، والخمسون أكثر. وهذه خطوةٌ تُقاس قبل الزيادة.
  ///
  /// وإن ظهر أثرٌ على الشبكة فالعودة سطرٌ واحد هنا.
  static const _defaultWorkers = 40;

  /// عمّال الموجة على خطٍّ بعيد (VPN من خارج شبكة الوكيل).
  ///
  /// 🐛 ٢٩ أكتوبر (المالك على الماك: «الاشارات مال اجهزه مجاي تظهر شي مثل التطبيق حتى بعد اكمال الفحص»): الحاسبة
  /// تصل أجهزة المشتركين عبر VPN — ذهابٌ وإيابٌ ٢١١–٣٠٠٠ ملّي ث (الوسيط ٥٦٥) بدل بضعٍ على شبكة الوكيل. أربعون عاملاً
  /// يفتح كلٌّ ثلاثة اتّصالاتٍ معاً خنقت النفق: نصف الاتّصالات بلا ردّ في دقيقة الموجة، والفحوص تجاوزت سقفها فلا قراءة؛
  /// وفتح المشترك وحده (فحصٌ واحد) يقرأ. فالموجة تقيس بُعد الخطّ أوّلاً ([_workersForLink]) وتنزل إلى هذا العدد عليه.
  static const _slowLinkWorkers = 8;

  /// وسيط زمن فتح الاتّصال فوق هذا = خطٌّ بعيد.
  static const _slowLinkConnect = Duration(milliseconds: 150);

  /// للاختبار: زمن فتح الاتّصال بدل الشبكة.
  @visibleForTesting
  static Future<Duration?> Function(String address)? debugConnectTime;

  /// للاختبار: فحصٌ وهميّ بدل الشبكة (العنوان ⇒ اللقطة).
  @visibleForTesting
  static Future<DeviceHealthSnapshot?> Function(String ip)? debugRunProbe;

  /// عمّال آخر موجة — للاختبار.
  @visibleForTesting
  static int? lastWaveWorkers;

  /// موجاتٌ يراها المستخدم الآن (قائمة المشتركين) — فحص الخلفيّة (DeviceWarmService) يتنحّى ما دامت > ٠ (الأولويّة للأمام).
  static int foregroundWaves = 0;

  /// للاختبار: نتيجة المشترك و/أو العنوان أقدم بـ[by].
  @visibleForTesting
  static void debugBackdate({String? username, String? ip, String? company, required Duration by}) {
    void back(Map<String, _Cached> m, String key) {
      final c = m[key];
      if (c != null) m[key] = _Cached(c.snap, c.at.subtract(by));
    }

    if (username != null) back(_snapByUser, _k(company, username));
    if (ip != null) back(_snapCache, _k(company, ip.trim()));
  }

  /// يُنادى حين تصل قراءةٌ بعد أن تخلّى عنها فحصها (تجاوز سقفه) فتُحفظ — يوقظ من يقرأ الكاش (الجدول والبطاقات عبر
  /// `DeviceProbeBus`)؛ هذه الطبقة لا تعرف الواجهة.
  static void Function()? onLateResult;

  // IPs الميتة نتجاهلها 2د قبل إعادة المحاولة (يُلغى بـforce أو نجاح جديد).
  static const _deadTtl = Duration(minutes: 2);

  static const _prefsKey = 'device_probe.cache.v1';
  static bool _hydrated = false;
  static Timer? _persistDebounce;

  // Library defaults — last-resort. Matches v1.
  static const _kOntUser = 'telecomadmin';
  static const _kOntPass = 'admintelecom';
  static const _kUbntUser = 'ubnt';
  static const _kUbntPass = 'ubnt';

  /// يُستدعى مرّة واحدة عند boot لاستعادة snapshots من الجلسة السابقة.
  /// آمن للاستدعاء المتكرّر (idempotent).
  static Future<void> hydrateFromPrefs() async {
    if (_hydrated) return;
    _hydrated = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final data = jsonDecode(raw);
      if (data is! Map) return;
      final now = DateTime.now();
      for (final entry in data.entries) {
        final v = entry.value;
        if (v is! Map) continue;
        final at = DateTime.tryParse(v['at']?.toString() ?? '');
        if (at == null) continue;
        // نتجاهل entries أقدم من TTL — بيانات بائتة ما تفيد.
        if (now.difference(at) >= _ttl) continue;
        final snapJson = v['snap'];
        if (snapJson is! Map) continue;
        final snap =
            DeviceHealthSnapshot.fromJson(Map<String, dynamic>.from(snapJson));
        if (snap == null) continue;
        _snapCache[entry.key.toString()] = _Cached(snap, at);
        _remember(entry.key.toString(), snap);
        // ملاحظة: _snapByUser لا يُستعاد لأن key الـpersist بـIP فقط.
        // الجلسة الجديدة رح تُعبّئ _snapByUser مع أوّل probe.
      }
    } catch (_) {
      // Corrupt data — امسحه بدل ما نبقى نفشل كل boot.
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_prefsKey);
      } catch (_) {}
    }
  }

  /// مسح كل الـcaches عند logout. Admin جديد قد يكون له defaults مختلفة
  /// وما نريد نلصق snapshots على IPs قد تنتمي لشبكة admin سابق.
  static Future<void> clearAllCaches() async {
    _snapCache.clear();
    _snapByUser.clear();
    _kindByIp.clear();
    _deadCache.clear();
    _reachCache.clear();
    _ontWinner.clear();
    _ubntWinner.clear();
    _tplinkWinner.clear();
    _radioVendorByKey.clear();
    _tplinkSeen.clear();
    _tpClassicSeen.clear();
    _tpAgileSeen.clear();
    TplinkPharosService.reset();
    TplinkClassicService.reset();
    TplinkAgileService.reset();
    TendaService.reset();
    TendaWmService.reset();
    TplinkCgiService.reset();
    TplinkCgiPlainService.reset();
    TplinkMerService.reset();
    _mikrotikWinner.clear();
    _mtHello.clear();
    _mtSeen.clear();
    MikrotikCpeService.clear();
    _reyeeSeen.clear();
    ReyeeService.reset();
    // «الكاشف» (٢٦ ديسمبر): خرائط الوصفة بطبقة الفحص (المخزن والمبلّغ يُصفَّران عبر SessionManager عند الخروج).
    _recipeIdByKey.clear();
    _recipeWinner.clear();
    _recipeBrand.clear();
    _lookHello.clear();
    _lookSeen.clear();
    CpeRecipeEngine.reset();
    _adminFetch = null;
    _adminFetchBy.clear();
    _persistDebounce?.cancel();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey);
    } catch (_) {}
  }

  /// عنوانٌ مكتوب ⇒ العنوان الفعليّ: فارغ ⇒ [sessionIp]؛ «:منفذ» ⇒ آيبي الجلسة بهذا المنفذ (فارغ إن لا جلسة)؛ وإلّا كما هو.
  static String addressOf(String sessionIp, String? raw) {
    final s = sessionIp.trim();
    final r = (raw ?? '').trim();
    if (r.isEmpty) return s;
    if (r.startsWith(':')) return s.isEmpty ? '' : '$s$r';
    return r;
  }

  /// عنوان «الجهاز الثاني» الفعليّ. «:منفذ» = على **آيبي الساس** (الجلسة) كما كان؛ وإن لم يكن للمشترك آيبي بالساس فعلى
  /// **المثبَّت** للجهاز الأوّل (بلا منفذه) — قاعدة المالك (١٨ نوفمبر): «لازم يروح ع ايبي الساس او المثبت». كان على الجلسة وحدها
  /// ⇒ مشتركٌ عنوانه مثبَّت ولا جلسة له بالساس يُفحص راوتره على «» ⇒ «لم يُتمكّن من الوصول للجهاز» والراوتر واصل
  /// (z@zz: ضوئيّ HG8342R على 100.92.63.190 وراوتر WR940N على :8080). عنوانٌ كاملٌ مكتوب ⇒ كما هو.
  static String secondAddressOf(String sessionIp, String? customIp, String? secondRaw) {
    final r = (secondRaw ?? '').trim();
    if (r.isEmpty) return '';
    if (!r.startsWith(':')) return r;
    final s = sessionIp.trim();
    final base = s.isNotEmpty ? s : hostOnly(addressOf('', customIp));
    return base.isEmpty ? '' : '$base$r';
  }

  /// «مضيف:منفذ» ⇒ المضيف وحده (لا منفذ ⇒ كما هو).
  static String hostOnly(String address) {
    final a = address.trim();
    final m = RegExp(r'^([^:\s]+):\d{1,5}$').firstMatch(a);
    return m == null ? a : m.group(1)!;
  }

  /// الهدف بحسب الخانة: 1 = الجهاز الأوّل (عنوانه [DeviceConfig.customIp] وإلّا آيبي الجلسة، وإعداده كما هو)، 2 = «الجهاز الثاني»
  /// (نانو + راوتر، ١٢ نوفمبر): عنوانه [DeviceConfig.secondAddress] واعتماده من حقوله ([DeviceConfig.asSecond]) — لا جهاز ثانٍ ⇒ ''.
  static ({String ip, DeviceConfig? cfg}) _slotTarget(String sessionIp, DeviceConfig? cfg, int slot) {
    if (slot == 2) {
      if (cfg == null || !cfg.hasSecond) return (ip: '', cfg: null);
      return (ip: secondAddressOf(sessionIp, cfg.customIp, cfg.secondAddress), cfg: cfg.asSecond);
    }
    return (ip: addressOf(sessionIp, cfg?.customIp), cfg: cfg);
  }

  /// مفتاح المشترك في الكاش بخانته — الثاني «اسم#2» كي لا تختلط نتيجتا الجهازين.
  static String _slotUser(String username, int slot) => slot == 2 ? '$username#2' : username;

  // ── فحص وصولٍ سريع (بنگ) ─────────────────────────────────────────
  // لمسة شبكة على عنوان الجهاز وحده — لا دخول ولا قراءة — تُظهر «واصل/لا»
  // خلال ~ثانية، قبل أن يكمل الفحص الكامل (دخولٌ وقراءةٌ ~٤ث). لا تنتظر جلسة
  // الساس: customIp المخزَّن يكفي، وإلّا عنوان الساس المتوفّر. ويندوز: ICMP من
  // النظام؛ غيره: اتّصال TCP على 80/443/8080.
  static final Map<String, ({bool ok, DateTime at})> _reachCache = {};
  static const _reachTtl = Duration(seconds: 20);

  /// للاختبار: البنگ بلا شبكة (يُنادى في نطاق المستدعي — [DeviceNet.cpePiped] يقول طريقه؛ null = لا حكم).
  @visibleForTesting
  static Future<bool?> Function(String address)? debugReach;

  /// `true` واصل · `false` لا يردّ · `null` لا عنوان بعد (فلا حكم).
  static Future<bool?> reachable({
    required String fallbackIp,
    String? subscriberUsername,
    String? company,
    bool force = false,
    int slot = 1,
  }) async {
    var ip = fallbackIp.trim();
    if (subscriberUsername != null && subscriberUsername.isNotEmpty) {
      // peek فقط — لا جلبٌ شبكيّ: الفحص الكامل يجلب الإعداد، وهذا البنگ لا
      // يضيف طلباً. إن لم يكن customIp مخزَّناً بعد نُبنگ عنوان الساس، ويُعاد
      // البنگ من نهاية [_runInner] بعد أن يُعرف الإعداد.
      ip = _slotTarget(ip, DeviceConfigApi.peekConfig(subscriberUsername, company: company), slot).ip;
    } else if (slot == 2) {
      ip = '';
    }
    if (ip.isEmpty) return null;
    final key = _rk(_k(company, ip));
    if (!force) {
      final hit = _reachCache[key];
      if (hit != null && DateTime.now().difference(hit.at) < _reachTtl) {
        return hit.ok;
      }
    }
    bool ok;
    try {
      // عنوانٌ بمنفذ (IP مخصّص خلف تحويل منفذ) ⇒ اتّصالٌ بذلك المنفذ نفسه على كلّ منصّة. عبر الممرّ: TCP دائماً (ICMP ويندوز
      // من الهاتف نفسه لا يصل شبكة الوكيل).
      // الممرّ نفسه تعذّر (رفض العنوان، الخادم، الامتلاء) ⇒ لا حكم (null) — لا «لا يستجيب» عن جهازٍ لم يُسأل.
      final seam = debugReach;
      final bool? v = seam != null
          ? await seam(ip)
          : DeviceNet.cpePiped
              ? await TcpReachability.verdict(ip, timeout: const Duration(seconds: 3))
              : Platform.isWindows && TcpReachability.split(ip).port == null
                  ? (await WindowsIcmp.ping(ip, count: 2, timeout: const Duration(seconds: 1))).isNotEmpty
                  : await TcpReachability.isReachable(ip);
      if (v == null) return null;
      ok = v;
    } catch (_) {
      ok = false;
    }
    _reachCache[key] = (ok: ok, at: DateTime.now());
    return ok;
  }

  /// Resolves credentials + probes the device.
  ///
  /// * [fallbackIp] — SAS4 IP لو موجود.
  /// * [subscriberUsername] — يُستعمل لجلب DeviceConfig (customIp override).
  /// * [force=true] — يتخطّى snapshot + dead caches (زر تحديث يدوي).
  /// * [company] — صفٌّ من «كل الشركات»: إعداده وافتراضاته من شركته، وكاشه بها.
  /// [retryLogin]: الوكيل حفظ إعداد الجهاز للتوّ ⇒ اعتماداتٌ رُفضت قبل تُجرَّب مرّةً أخرى، ولا يُشارَك فحصٌ جارٍ بإعدادٍ
  /// قديم، والنتيجة تُبلَّغ تشخيصاً (مرحلة الفشل بلا اعتمادات).
  static Future<DeviceHealthSnapshot?> probe({
    int slot = 1,
    required String fallbackIp,
    String? subscriberUsername,
    bool force = false,
    bool retryLogin = false,
    String? company,
  }) async {
    final ip = fallbackIp.trim();

    // ⚠️ فحص كاش الـusername **قبل** `fetchConfig` لا بعده.
    //
    // كان الترتيب معكوساً: كلّ استدعاء يجلب DeviceConfig أوّلاً ثمّ
    // يفحص الكاش. فمَن يملك نتيجة طازجة أصلاً كان يدفع رحلة شبكيّة
    // قبل أن يُقال له «موجودة عندك». وهذا ما جعل فتح كارت مشترك يبدو
    // فحصاً ثانياً بعد فحص القائمة.
    //
    // الكاش بالـusername وحده آمن للاختصار المبكّر: الكاش بالـIP
    // مفهرس بالـIP **الفعّال** بعد تطبيق customIp، فقراءته بـfallbackIp
    // قد تُرجع نتيجة جهاز آخر لمشترك له تجاوز عنوان.
    final userKey = subscriberUsername == null || subscriberUsername.isEmpty
        ? null
        : _k(company, _slotUser(subscriberUsername, slot));
    // عبر الممرّ: فشلٌ محفوظ (غالباً من موبايلٍ خارج شبكته) لا يُصدَّق — يُفحص الجهاز عبر الممرّ. النجاح يُصدَّق.
    final piped = DeviceNet.cpePiped;
    if (!force && userKey != null) {
      final byUser = _snapByUser[userKey];
      if (byUser != null && DateTime.now().difference(byUser.at) < _ttl && !(piped && byUser.snap == null)) {
        return byUser.snap;
      }
    }

    DeviceConfig? cfg;
    String effectiveIp = ip;

    if (subscriberUsername != null && subscriberUsername.isNotEmpty) {
      cfg = await DeviceConfigApi.fetchConfig(subscriberUsername, company: company);
    }
    // «الجهاز الثاني» (slot 2) أو «:منفذ» على آيبي الجلسة — العنوان والإعداد الفعليّان
    final slotTarget = _slotTarget(ip, cfg, slot);
    effectiveIp = slotTarget.ip;
    cfg = slotTarget.cfg;
    if (effectiveIp.isEmpty) return null;
    final ipKey = _k(company, effectiveIp);
    // 🐛 ٢٧ أكتوبر: الحفظ يُبطل الـIP المخصّص وحده — ومشتركٌ على IP الساس (الحقل فارغ) بقي رفضه القديم محفوظاً، فـ«حفظ
    // وفحص الجهاز» لا يحاول أصلاً.
    if (retryLogin) {
      ZteOntService.forget(effectiveIp);
      TplinkPharosService.forget(effectiveIp, manual: true);
      TplinkClassicService.forget(effectiveIp);
      TplinkAgileService.forget(effectiveIp, manual: true);
      TendaService.forget(effectiveIp);
      TendaWmService.forget(effectiveIp);
      TplinkCgiService.forget(effectiveIp);
      TplinkCgiPlainService.forget(effectiveIp, manual: true);
      TplinkMerService.forget(effectiveIp);
      MikrotikCpeService.forget(effectiveIp);
      ReyeeService.forget(effectiveIp, manual: true);
      // «الكاشف» (٢٦ ديسمبر): ينسى رفض الوصفة المحفوظ ومعرّفها لهذا العنوان، ويُعيد تعرّفه فوراً.
      CpeRecipeEngine.forget(effectiveIp);
      _recipeIdByKey.remove(ipKey);
      _recipeWinner.remove(ipKey);
      _lookSeen.remove(_rk(effectiveIp));
    }

    // Dead-IP short-circuit — إلا لو force. الـUI zاليدوي يتخطّى هذا.
    if (!force) {
      final deadAt = _deadCache[_rk(ipKey)];
      if (deadAt != null && DateTime.now().difference(deadAt) < _deadTtl) {
        return null;
      }
    }

    // Snapshot cache
    if (!force) {
      final cached = _snapCache[ipKey];
      if (cached != null && DateTime.now().difference(cached.at) < _ttl && !(piped && cached.snap == null)) {
        // كمان نُثبّت _snapByUser لو مو موجود (hydrate case).
        if (userKey != null) {
          _snapByUser[userKey] ??= cached;
        }
        return cached.snap;
      }
    }

    // ⚠️ إلغاء ازدواج الفحوص الجارية على العنوان نفسه.
    //
    // بدونه: موجة القائمة تفحص جهازاً، وفي أثنائها يفتح المستخدم كارته
    // — فينطلق فحص ثانٍ متوازٍ لنفس العنوان لأنّ الكاش لا يمتلئ إلّا
    // بعد انتهاء الأوّل. جهاز واحد، فحصان، وضِعف الاستهلاك.
    final flightKey = _rk(ipKey);
    final pending = _inFlight[flightKey];
    if (pending != null) {
      if (!retryLogin) return pending;
      await pending; // فحصٌ بإعدادٍ قديم: ننتظره ثمّ نفحص بالجديد.
    }

    final future = _probeAndStore(effectiveIp, cfg, userKey, company, report: retryLogin);
    _inFlight[flightKey] = future;
    try {
      return await future;
    } finally {
      _inFlight.remove(flightKey);
    }
  }

  /// الفحص الفعلي + تخزين النتيجة. مفصولة عن `probe` ليتمكّن
  /// `_inFlight` من مشاركة المستقبَل الواحد بين كلّ الطالبين.
  /// [userKey] مفتاح المشترك في الكاش (بشركته)، والعنوان نفسه يُفحص كما هو.
  static Future<DeviceHealthSnapshot?> _probeAndStore(
    String effectiveIp,
    DeviceConfig? cfg,
    String? userKey,
    String? company, {
    bool report = false,
  }) async {
    var reportNow = report;
    final ipKey = _k(company, effectiveIp);
    final defaults = await _loadAdminDefaults(company);
    final started = DateTime.now();
    _zteSteps.remove(effectiveIp);
    final run = debugRunProbe?.call(effectiveIp) ?? _runProbe(effectiveIp, cfg, defaults, ipKey);
    Future<({DeviceHealthSnapshot? snap, bool done})> within(Duration d) =>
        run.then((s) => (snap: s, done: true)).timeout(d, onTimeout: () => (snap: null, done: false));
    var r = await within(_probeCap);
    // ZTE في منتصف الدخول أو القراءة ⇒ نمهله بدل أن نقطعه بلا سبب.
    final zteBusy = (_zteSteps[effectiveIp] ?? const []).any((e) => e.stage != 'detect');
    if (!r.done && zteBusy) r = await within(_zteExtra);
    final snap = r.snap;
    final timedOut = !r.done;
    final now = DateTime.now();
    final entry = _Cached(snap, now);
    _snapCache[ipKey] = entry;
    if (userKey != null) {
      _snapByUser[userKey] = entry;
    }
    // السبب: ما سجّله فرع ZTE أو TP-Link في هذا الفحص نفسه (الجهاز أحدهما لا كلاهما)، وإلّا «ما يجاوب».
    final z = _zteIssue[effectiveIp];
    final t = _tplinkIssue[effectiveIp];
    final freshT = t != null && !t.at.isBefore(started) ? t : null;
    final fresh = freshT ?? (z != null && !z.at.isBefore(started) ? z : null);
    // فرع Tenda يكتب في سجلّ TP-Link نفسه (بأثرٍ يبدأ بـ«tplink tenda») — جملة الكرت باسمه لا باسم TP-Link. وميكروتك كذلك
    // (أثرٌ يبدأ بـ«mikrotik»)، وRuijie Reyee (أثرٌ يبدأ بـ«reyee»).
    final vendor = fresh == null
        ? null
        : (freshT != null
            ? (freshT.trace.startsWith('tplink tenda')
                ? 'tenda'
                : (freshT.trace.startsWith('mikrotik')
                    ? 'mikrotik'
                    : (freshT.trace.startsWith('reyee')
                        ? ReyeeService.vendor
                        // «الكاشف» (٢٦ ديسمبر): أثرٌ «recipe …» — جملته باسم شركته ([_recipeBrand])، لا باسم قارئٍ مدمج.
                        : (freshT.trace.startsWith('recipe ') ? UbiquitiStatus.recipeVendor : 'tplink'))))
            : 'zte');
    if (snap == null) {
      final brand = vendor == UbiquitiStatus.recipeVendor ? _recipeBrand[effectiveIp] : null;
      final issue = (issue: fresh?.issue ?? ProbeIssue.unreachable, lockLeft: fresh?.lockLeft, at: now, vendor: vendor, brand: brand);
      _issueByKey[ipKey] = issue;
      if (userKey != null) _issueByUser[userKey] = issue;
    } else {
      _issueByKey.remove(ipKey);
      if (userKey != null) _issueByUser.remove(userKey);
    }
    // جهازٌ دخلناه ولم نقرأ ضوءه = صيغةٌ لا نعرفها (D401، ٢٧ أكتوبر) ⇒ أثره يُبلَّغ مرّةً لكلّ عنوانٍ بالجلسة ولو بلا «حفظ وفحص».
    // وصفحة دخولٍ برمزٍ لا نعرفه (برنامج ZTE جديد) مثلها: طرازٌ يحتاج إضافة، فشكل صفحته يصل السجلّ بلا انتظار «حفظ وفحص».
    final readMiss = fresh?.issue == ProbeIssue.readFailed ||
        fresh?.issue == ProbeIssue.unknownFormat ||
        fresh?.issue == ProbeIssue.unknownLogin;
    if (!reportNow && snap == null && readMiss && _readReported.add(ipKey)) reportNow = true;
    if (reportNow) {
      // مرحلة الفشل بلا اعتمادات ولا عنوان — تصل سجلّ الخادم فيُعرف السبب بالدليل.
      final code = snap != null ? 'ok' : (fresh?.issue ?? ProbeIssue.unreachable).name;
      final text = snap != null
          ? 'kind=${snap.kind.name} vendor=${snap.ont?.vendor ?? '-'}'
          : 'type=${cfg?.deviceType?.name ?? 'auto'} ${fresh?.trace ?? (timedOut ? 'timeout' : 'no-zte-trace')}'
              ' steps=${_steps(effectiveIp, started)} ms=${now.difference(started).inMilliseconds}';
      // السجلّ يقصّ الرسالة عند ٣٠٠ حرف ⇒ أثر الصفحات الطويل يُرسل أجزاءً (ما بعد الأوّل يبدأ بـ«+»).
      for (var i = 0; i < text.length && i < _diagParts * _diagChunk; i += _diagChunk) {
        ClientDiag.report('device_probe',
            code: code, message: '${i == 0 ? '' : '+'}${text.substring(i, (i + _diagChunk).clamp(0, text.length))}');
      }
    }
    final deadKey = _rk(ipKey);
    if (snap != null) {
      _remember(ipKey, snap);
      _deadCache.remove(deadKey); // نجاح → ما هو ميت
    } else {
      // فشل — نضيف لـdead cache حتى نوفّر محاولات متكرّرة قريبة.
      _deadCache[deadKey] = now;
      // Kind cache قد يكون قديم ونحن جربنا الـkind المخزّن وفشل — نمسحه
      // حتى المحاولة القادمة تفجّر parallel وتلقّط لو الجهاز اتبدّل.
      _kindByIp.remove(ipKey);
      // TP-Link المعروف يبقى معروفاً (فرعه يمسحه حين لا يعود الجهاز يعرّف نفسه): فشله بسببه — رفضٌ أو مشغول — لا يُرجع
      // طلبات هواوي وUBNT إليه كلّ موجة. وميكروتك مثله (١٦ نوفمبر): دخول airOS/هواوي عليه كلّ موجة ضجيجٌ في سجلّه.
      final kv = _radioVendorByKey[ipKey];
      if (kv != 'tplink' && !MikrotikCpeService.isVendor(kv)) _radioVendorByKey.remove(ipKey);
    }
    _schedulePersist();
    if (timedOut) _keepLate(run, entry, ipKey, userKey, deadKey);
    return snap;
  }

  /// ما يُحفظ عن جهازٍ قُرئ كي يذهب فحصه التالي إلى قارئه مباشرةً. والمقروء بوصفةٍ لا قارئ مدمجاً له ⇒ معرّف وصفته وحده: نوعه في اللقطة
  /// («راديو») لو حُفظ لأرسل فحصه التالي إلى يوبيكويتي.
  static void _remember(String key, DeviceHealthSnapshot snap) {
    final u = snap.ubnt;
    if (u != null && u.isRecipe) {
      _recipeIdByKey[key] = u.recipeId;
      return;
    }
    _recipeIdByKey.remove(key);
    _kindByIp[key] = snap.kind;
    if (u != null) _radioVendorByKey[key] = u.vendor;
  }

  /// قراءةٌ وصلت بعد سقف الفحص — كانت تُرمى: مستقبَلات Dart لا تُلغى، فالفحص يُكمل بعد أن نتخلّى عنه (على خطٍّ بعيد
  /// يُكمل كثيراً). تُحفظ ما دامت نتيجة الفشل التي كتبناها هي الأحدث — فحصٌ أحدث أو إبطالٌ بعدنا لا يُغطّى.
  static void _keepLate(Future<DeviceHealthSnapshot?> run, _Cached failed, String ipKey, String? userKey, String deadKey) {
    unawaited(run.then((late) {
      if (late == null || !identical(_snapCache[ipKey], failed)) return;
      final e = _Cached(late, DateTime.now());
      _snapCache[ipKey] = e;
      if (userKey != null && (_snapByUser[userKey] == null || identical(_snapByUser[userKey], failed))) {
        _snapByUser[userKey] = e;
      }
      _remember(ipKey, late);
      _deadCache.remove(deadKey);
      _issueByKey.remove(ipKey);
      if (userKey != null) _issueByUser.remove(userKey);
      _schedulePersist();
      onLateResult?.call();
    }, onError: (_) {}));
  }

  /// Drop one IP's cached snapshot — call after editing per-sub
  /// config so the next render re-probes with new credentials.
  static void invalidateIp(String ip, {String? company}) {
    final k = _k(company, ip.trim());
    _snapCache.remove(k);
    _kindByIp.remove(k);
    _deadCache.remove(k);
    _deadCache.remove('vpn|$k');
    _ontVendorByKey.remove(k);
    _ontWinner.remove(k);
    _ubntWinner.remove(k);
    _tplinkWinner.remove(k);
    _radioVendorByKey.remove(k);
    _ubntHttpsOnly.remove(k);
    for (final h in [ip.trim(), 'vpn|${ip.trim()}']) {
      _airOsSeen.remove(h);
      _tplinkSeen.remove(h);
      _tpClassicSeen.remove(h);
      _tpAgileSeen.remove(h);
      _mtSeen.remove(h);
      _reyeeSeen.remove(h);
      _lookSeen.remove(h);
    }
    // اعتماداتٌ جديدة تُجرَّب: الرفض السابق على هذا العنوان يُنسى (لا يُعاد إلّا المرفوض نفسه بلا تغيير).
    ZteOntService.forget(ip.trim());
    TplinkPharosService.forget(ip.trim());
    TplinkClassicService.forget(ip.trim());
    TplinkAgileService.forget(ip.trim());
    TendaService.forget(ip.trim());
    TendaWmService.forget(ip.trim());
    TplinkCgiService.forget(ip.trim());
    TplinkCgiPlainService.forget(ip.trim());
    TplinkMerService.forget(ip.trim());
    _mikrotikWinner.remove(k);
    MikrotikCpeService.forget(ip.trim());
    ReyeeService.forget(ip.trim());
    _recipeIdByKey.remove(k);
    _recipeWinner.remove(k);
    CpeRecipeEngine.forget(ip.trim());
    _schedulePersist();
  }

  /// يُنسى ما في الكاش لمشتركٍ بخانته (نتيجةً وسبب فشل) — بعد حفظ إعدادٍ يغيّر جهاز الخانة (عنوانٌ ثانٍ آخر) كي لا يُعرض جهازٌ قديم.
  static void forgetUser(String username, {String? company, int slot = 1}) {
    final k = _k(company, _slotUser(username, slot));
    _snapByUser.remove(k);
    _issueByUser.remove(k);
    _schedulePersist();
  }

  /// Read-only peek بالـIP.
  /// لماذا فشل آخر فحصٍ لهذا المشترك (بالمشترك أوّلاً ثمّ بالعنوان) — null: نجح أو لم يُفحص. [lockLeft] ما بقي من القفل الآن.
  /// [vendor] من سجّل السبب (`zte` · `tplink`) أو null — لصياغة الجملة.
  static ({ProbeIssue issue, int? lockLeft, String? vendor, String? brand})? issueFor({String? username, required String ip, String? company, int slot = 1}) {
    final byUser = username == null || username.isEmpty ? null : _issueByUser[_k(company, _slotUser(username, slot))];
    final e = byUser ?? (slot == 1 ? _issueByKey[_k(company, ip.trim())] : null);
    if (e == null) return null;
    final left = e.lockLeft == null ? null : e.lockLeft! - DateTime.now().difference(e.at).inSeconds;
    return (issue: e.issue, lockLeft: left == null || left <= 0 ? null : left, vendor: e.vendor, brand: e.brand);
  }

  /// مراحل ZTE بأوقاتها من بدء الفحص: `detect+0 login+340 read+1200` — لتشخيصٍ بلا محتوى.
  static String _steps(String ip, DateTime started) {
    final list = _zteSteps[ip];
    if (list == null || list.isEmpty) return '-';
    return list.map((e) => '${e.stage}+${e.at.difference(started).inMilliseconds}').join(',');
  }

  static DeviceHealthSnapshot? cached(String ip, {String? company}) {
    final c = _snapCache[_k(company, ip.trim())];
    if (c == null) return null;
    if (DateTime.now().difference(c.at) >= _ttl) return null;
    return c.snap;
  }

  /// Read-only peek بالـusername.
  static DeviceHealthSnapshot? cachedForUser(String username,
      {String? company}) {
    if (username.isEmpty) return null;
    final c = _snapByUser[_k(company, username)];
    if (c == null) return null;
    if (DateTime.now().difference(c.at) >= _ttl) return null;
    return c.snap;
  }

  /// Peek يتجاهل المهلة: يُرجع آخر نتيجة معروفة مهما قدُمت، مع عمرها.
  ///
  /// للواجهات التي تفضّل عرض نتيجة قديمة فوراً على إظهار دوّارة: الجهاز
  /// الذي فُحص مرّة لا ينبغي أن يبدو مجهولاً بعدها أبداً. المتصل بها
  /// يعرض القيمة ثمّ يُحدّث في الخلفيّة إن كانت `stale`.
  /// [at] وقت التقاط اللقطة — يحتاجه الكرت ليقول «آخر تحديث قبل كذا»
  /// بدل ثنائيّة «حديث/قديم» التي لا تُخبر المستخدم متى قُرئت البيانات.
  static ({DeviceHealthSnapshot? snap, bool stale, DateTime at})? peek({
    String? username,
    String? ip,
    String? company,
    int slot = 1,
  }) {
    _Cached? c;
    if (username != null && username.isNotEmpty) {
      c = _snapByUser[_k(company, _slotUser(username, slot))];
    }
    // الجهاز الثاني بمفتاح مشتركه وحده — آيبي الجلسة عنوان الأوّل.
    if (c == null && slot == 1 && ip != null && ip.trim().isNotEmpty) {
      c = _snapCache[_k(company, ip.trim())];
    }
    if (c == null) return null;
    return (
      snap: c.snap,
      stale: DateTime.now().difference(c.at) >= _ttl,
      at: c.at,
    );
  }

  /// تحتاج الموجة (غير المُجبَرة) فحص هذا الهدف؟ لا نتيجة له، أو نتيجته أقدم من [_ttl].
  ///
  /// 🐛 ٢٩ أكتوبر: كان الترشيح «لا نتيجة أصلاً» — فالمفحوص مرّةً لا تعيده الموجة ولو بعد ساعة، وقراءته تُعامَل منتهيةً
  /// بعد خمس دقائق ولا تتجدّد إلّا بـ«فحص الأجهزة».
  static bool needsProbe({String? username, String? ip, String? company}) {
    final p = peek(username: username, ip: ip, company: company);
    return p == null || p.stale;
  }

  /// عدد عمّال الموجة بحسب بُعد الخطّ: فتح اتّصالٍ بأوّل خمسة عناوين (الظاهرون أوّلاً) معاً — جولةٌ واحدة. وسيطٌ فوق
  /// [_slowLinkConnect] ⇒ [_slowLinkWorkers]؛ وإلّا — أو لم يردّ اثنان — [_defaultWorkers] كما كان (شبكة الوكيل لا تتغيّر).
  static Future<int> _workersForLink(List<ProbeTarget> ordered) async {
    final sample = <String>[];
    for (final t in ordered) {
      final custom = DeviceConfigApi.peekConfig(t.username, company: t.company)?.customIp?.trim();
      final ip = custom != null && custom.isNotEmpty ? custom : t.ip.trim();
      if (ip.isNotEmpty && !sample.contains(ip)) sample.add(ip);
      if (sample.length == 5) break;
    }
    if (sample.isEmpty) return _defaultWorkers;
    final measure = debugConnectTime ?? TcpReachability.connectTime;
    final times = (await Future.wait(sample.map(measure))).whereType<Duration>().toList()..sort();
    if (times.length < 2) return _defaultWorkers;
    return times[times.length ~/ 2] > _slowLinkConnect ? _slowLinkWorkers : _defaultWorkers;
  }

  /// Wave batched probe.
  ///
  /// * [priorityUsernames] — تُفحص أوّلاً. للـviewport-visible subs،
  ///   يمنح إحساس بأن الفحص "فوري" حتى مع قوائم كبيرة.
  /// * [concurrency] — عدد العمّال المتزامنين. حوضٌ منزلق لا دفعاتٌ
  ///   متتابعة: من فرغ أخذ الهدف التالي فوراً. راجع [_defaultWorkers]
  ///   لسبب الرقم. null ⇒ بحسب بُعد الخطّ ([_workersForLink]).
  /// * [onProgress] — يُنادى بعد **كلّ هدف** لا بعد كلّ دفعة. فليكن
  ///   رخيصاً؛ لا `setState` على شاشةٍ كاملة فيه.
  /// * `company` في الهدف — شركة الصفّ في «كل الشركات» (null في الوضع العاديّ): دفعة إعدادات لكلّ شركة، وحوضٌ واحد للكلّ.
  /// * [force] — «فحص الأجهزة»: كلّ هدفٍ يُفحص من جديد. 🐛 ٢٩ أكتوبر: كان الفحص المُجبَر يُبطل كاش العنوان وحده ثمّ يسأل
  ///   [probe] بلا force — فنتيجة المشترك المحفوظة (فشلٌ عمره دون خمس دقائق) تعود كما هي: «اكتمل الفحص» ولا جديد.
  static Future<void> warmProbe(
    List<ProbeTarget> targets, {
    Set<String>? priorityUsernames,
    int? concurrency,
    bool force = false,
    void Function(int done, int total)? onProgress,
    bool Function()? isCanceled,
  }) async {
    if (targets.isEmpty) {
      onProgress?.call(0, 0);
      return;
    }
    // Priority ordering — الـpriority أوّلاً، الباقي بعده.
    List<ProbeTarget> ordered;
    if (priorityUsernames != null && priorityUsernames.isNotEmpty) {
      final priority = <ProbeTarget>[];
      final rest = <ProbeTarget>[];
      for (final t in targets) {
        if (priorityUsernames.contains(t.username)) {
          priority.add(t);
        } else {
          rest.add(t);
        }
      }
      ordered = [...priority, ...rest];
    } else {
      ordered = targets;
    }

    // Prime DeviceConfig cache بـbatch endpoint (لو الـbackend يدعمه).
    // يمنع 500 fetch منفصلة عند أوّل wave.
    //
    // «كل الشركات»: دفعةٌ لكلّ شركة (موجَّهةٌ لها)، والكاش مرجعٌ لشركةٍ نجحت دفعتها وحدها.
    final byCompany = <String?, List<String>>{};
    for (final t in ordered) {
      (byCompany[t.company] ??= <String>[]).add(t.username);
    }
    final authoritative = <String?, bool>{};
    await Future.wait(byCompany.entries.map((e) async {
      try {
        authoritative[e.key] =
            await DeviceConfigApi.warmBatch(e.value, company: e.key);
      } catch (_) {
        authoritative[e.key] = false;
      }
    }));
    // شركةٌ تعذّرت دفعتها وقاطعها مفتوح: ما لا عنوان له لا يُعرف عنوانه المحفوظ الآن ولا يُسأل عنه (طلبٌ موجَّه لكلّ مشترك
    // يُنفق ميزانيّة الحساب) ⇒ يُترك لموجةٍ بعد القاطع؛ وما له عنوانٌ يُفحص بلا أيّ طلب.
    final configsAuthoritative = authoritative.values.any((ok) => ok) ||
        authoritative.keys.any(DeviceConfigApi.routedDown);

    // ── إسقاط ما لا عنوان له أصلاً ────────────────────────────────
    //
    // ⚠️ **ليس ترشيحاً على «متّصل»**: المشترك المطفأ يُفحص كما كان —
    // فقد يكون جهاز وصوله (ONT/UBNT) حيّاً وله عنوانٌ وبيانات دخولٍ
    // محفوظة، وخطّ الراديوس وحده هو المقطوع. هذا مطلبٌ صريح لصاحب
    // المشروع، ونقضُه يُعمي أهمّ حالةٍ تشخيصيّة عنده.
    //
    // إنّما نُسقط من **لا عنوان له في أيّ مكان**: لا عنوان راديوس ولا
    // `customIp` محفوظ. وهؤلاء لا يُفحصون أصلاً — `probe` يخرج عندهم
    // بـ`null` عند `effectiveIp.isEmpty`. لكنّه يخرج **بعد** أن يحجز
    // عاملاً وينتظر `fetchConfig`. فإسقاطهم هنا يُحرّر عمّالاً لمن
    // يستحقّ الفحص فعلاً.
    //
    // ⚠️ و**الفشل إلى الأمان**: لا نُرشّح إلّا إذا أكّد `warmBatch` أنّ
    // الكاش مرجعٌ موثوق. فلو سقطت الشبكة أو غابت نقطة الدفعات، صار
    // «لا إعداد في الكاش» يعني «لم نسأل» لا «لا يوجد» — والترشيح
    // عندها يُسقط بالضبط من له إعدادٌ محفوظ. نفحص الجميع حينها كما
    // كنّا: بطءٌ أهون من عمى.
    if (configsAuthoritative) {
      final before = ordered.length;
      ordered = ordered.where((t) {
        if (t.ip.trim().isNotEmpty) return true; // عنوان من الراديوس
        if (authoritative[t.company] != true) {
          // لم نعرف ⇒ نفحص — إلّا شركةً قاطعها مفتوح (لا عنوان ولا طريق لمعرفته الآن)
          return !DeviceConfigApi.routedDown(t.company);
        }
        final cfg = DeviceConfigApi.peekConfig(t.username, company: t.company);
        return (cfg?.customIp?.trim().isNotEmpty ?? false); // أو محفوظ
      }).toList();
      // ⚠️ `onProgress(0,0)` لا مجرّد `return`: المستدعي يُطفئ دوّارة
      //    الزرّ في `whenComplete`، لكنّ خروجاً صامتاً هنا يترك حالةً
      //    لا تُبلَّغ. والصفر/صفر يقول «لا شيء يُفحص» صراحةً.
      if (ordered.isEmpty) {
        onProgress?.call(0, 0);
        return;
      }
      // (`before` محفوظ للتشخيص عند الحاجة — لا طباعة هنا: الملفّ لا
      //  يستورد `foundation`، واستيرادٌ كامل لأجل سطرٍ تشخيصيّ مبالغة.)
      assert(before >= ordered.length);
    }

    // ── حوض عمّالٍ منزلق، لا دفعاتٍ متتابعة ───────────────────────
    //
    // ⚠️ البنية السابقة كانت `Future.wait` على كلّ ٢٥ ثمّ الانتقال —
    // أي أنّ **كلّ دفعةٍ تنتظر أبطأ عضوٍ فيها**.
    //
    // وتصحيحٌ لما كُتب هنا أوّلاً: المهل الداخليّة **ليست ثانيتين**.
    // الثانيتان مهلةُ فحص الوصول (ICMP/TCP/SNMP) في
    // `network_devices_api`. أمّا مسار HTTP فمهلته أطول بكثير:
    // Huawei ONT **١٥ ثانية** اتّصالاً واستقبالاً
    // (`huawei_ont_service.dart`)، وUBNT ٥/٨. ومهلةُ Huawei تساوي
    // `_probeCap` تماماً — ولذلك يكلّف الجهاز الصامت خمس عشرة ثانية
    // بالضبط، لا أقلّ.
    //
    // فجهازٌ صامتٌ واحد كان يُجمّد أربعةً وعشرين فحصاً انتهت سلفاً،
    // وهو ينتظر مهلته وحده. واليوم يحجز عاملاً واحداً لا خمسةً وعشرين.
    //
    // ⚠️ ولا يُخفَّض السقف: ١٥ ثانية مضبوطةٌ بطلب صاحب المشروع
    // (٢٠٢٦-٠٧-١٢) بعد أن كانت ٤ ثوانٍ «تفشل مبكراً» — والتحذير مكتوبٌ
    // في `huawei_ont_service` نفسه. وجهازٌ حيٌّ يُعلَن ميّتاً أسوأ من
    // فحصٍ بطيء.
    //
    // على ١١٢ هدفاً ذلك خمسة حواجز. ومع توزيعٍ واقعيّ (أغلبها يردّ في
    // جزءٍ من الثانية وبعضها ميّت) يصير الزمن الكلّيّ ≈ خمسة أضعاف
    // المهلة، بينما العمل الفعليّ أقلّ من ذلك بكثير.
    //
    // وهنا `concurrency` عاملاً يسحبون من مؤشّرٍ مشترك: من فرغ أخذ
    // التالي فوراً. فالزمن الكلّيّ يصير محكوماً بمجموع العمل مقسوماً
    // على عدد العمّال، لا بأبطأ عضوٍ في كلّ دفعة.
    //
    // ⚠️ والترتيب محفوظ: العمّال يسحبون بالتسلسل من `ordered`، فأهداف
    // الأولويّة (المرئيّون على الشاشة) تُلتقط أوّلاً كما كانت.
    var next = 0;
    var done = 0;
    var canceled = false;

    // ٢٤ نوفمبر (N+1 — المالك: «كمل على الباقي»): موجةٌ أطول من عمر مخبأ الإعدادات (٥ د) كانت تسأل الخادم عن إعداد كلّ مشترك
    // بعدها وحده (GET /api/subscribers/:u/device — حتى ٤٤ بالدقيقة من هاتفٍ واحد). الآن أوّل هدفٍ شاخ إعداده يجدّد إعدادات
    // الخمسين التي تبدأ به بطلبٍ واحد (warmBatch يتخطّى الطازج)، والعمّال على الموضع نفسه ينتظرون الطلب نفسه. شركةٌ تعذّرت دفعتها
    // (في البدء أو هنا) لا تُعاد لها في هذه الموجة: كلٌّ يسأل وحده كما كان.
    final refills = <int, Future<void>>{};
    final refillOff = <String?>{
      for (final e in authoritative.entries)
        if (e.value != true) e.key,
    };
    Future<void> refillFrom(int i) {
      final t = ordered[i];
      if (refillOff.contains(t.company) ||
          DeviceConfigApi.isFresh(t.username, company: t.company)) {
        return Future<void>.value();
      }
      return refills.putIfAbsent(i ~/ _refillBlock, () async {
        final byCompany = <String?, List<String>>{};
        for (final x in ordered.skip(i).take(_refillBlock)) {
          if (refillOff.contains(x.company)) continue;
          (byCompany[x.company] ??= <String>[]).add(x.username);
        }
        await Future.wait(byCompany.entries.map((e) async {
          var ok = false;
          try {
            ok = await DeviceConfigApi.warmBatch(e.value, company: e.key);
          } catch (_) {
            ok = false;
          }
          if (!ok) refillOff.add(e.key);
        }));
      });
    }

    Future<void> worker() async {
      while (true) {
        if (canceled) return;
        // ⚠️ الفحص هنا لا بين الدفعات: بلا حواجز لم يعد ثمّة «بين».
        //    وبدونه تُكمل الموجة بعد إغلاق الشاشة.
        if (isCanceled?.call() ?? false) {
          canceled = true;
          return;
        }
        // ⚠️ السحب والزيادة في نفس الخطوة المتزامنة. ومحرّك Dart أحاديّ
        //    الخيط فلا سباق هنا ما دام بينهما لا `await`.
        final i = next++;
        if (i >= ordered.length) return;
        final t = ordered[i];
        await refillFrom(i);
        try {
          await probe(
              fallbackIp: t.ip,
              subscriberUsername: t.username,
              force: force,
              company: t.company);
        } catch (_) {}
        // «مشترك بجهازين» (١٤ نوفمبر — مقترحٌ قبله المالك: «الاولية تكون للنانو وبالنسبة لوضع الراوتر فيكفي اظهار عدد المتصلين»):
        // له جهازٌ ثانٍ (راوتر خلف النانو) ⇒ يُفحص بعد النانو بالعامل نفسه (لا عاملٌ زائد)، فتظهر شريحة الراوتر بالقائمة ويحكم
        // «الفحص العامّ» بالنانو أوّلاً. النانو لم يردّ ⇒ لا يُسأل الراوتر (لا حكم عليه بلا النانو). لا جهاز ثانٍ ⇒ كما كان تماماً.
        if (!canceled &&
            !(isCanceled?.call() ?? false) &&
            (DeviceConfigApi.peekConfig(t.username, company: t.company)?.hasSecond ?? false) &&
            peek(username: t.username, ip: t.ip, company: t.company)?.snap != null) {
          try {
            await probe(
                slot: 2,
                fallbackIp: t.ip,
                subscriberUsername: t.username,
                force: force,
                company: t.company);
          } catch (_) {}
        }
        done++;
        // ⚠️ يُنادى الآن **لكلّ هدف** لا لكلّ دفعة. وهذا آمنٌ لأنّ
        //    المستدعي لم يعد يستدعي `setState` فيه — يوقظ بطاقات
        //    الأجهزة المرئيّة وحدها. ولو أُعيد `setState` يوماً فهذا
        //    الموضع هو ما يجب خنقه.
        onProgress?.call(done, ordered.length);
      }
    }

    final wanted = concurrency ?? await _workersForLink(ordered);
    lastWaveWorkers = wanted;
    final workers = wanted < ordered.length ? wanted : ordered.length;
    await Future.wait(List.generate(workers, (_) => worker()));
  }

  /// ٢٤ نوفمبر (N+1): كم هدفاً يجدّد طلبُ الإعدادات الواحد في موجة الفحص.
  static const _refillBlock = 50;

  static void invalidateAdminDefaults() {
    _adminFetch = null;
    _adminFetchBy.clear();
    _snapCache.clear();
    _snapByUser.clear();
    _kindByIp.clear();
    _deadCache.clear();
    // اعتماداتٌ جديدة ⇒ الفائز القديم قد لا يكون بينها.
    _ontWinner.clear();
    _ubntWinner.clear();
    _tplinkWinner.clear();
    _schedulePersist();
  }

  static Future<AdminDeviceDefaults> _loadAdminDefaults([String? company]) async {
    if (company == null) return _adminFetch ??= AdminDeviceDefaultsApi.fetch();
    if (DeviceConfigApi.routedDown(company)) return AdminDeviceDefaults.empty;
    final f = _adminFetchBy[company] ??=
        CompanyRoute.run(company, AdminDeviceDefaultsApi.tryFetch);
    final d = await f;
    if (d != null) return d;
    // تعذّرت ⇒ لا تُحفظ للجلسة (جلسة الشركة قد تعود)، وقاطع الدقيقة يمنع إعادتها مع كلّ هدف.
    if (identical(_adminFetchBy[company], f)) _adminFetchBy.remove(company);
    DeviceConfigApi.noteRoutedFailure(company);
    return AdminDeviceDefaults.empty;
  }

  /// [kindKey] مفتاح العنوان في كاش النوع (بشركته في «كل الشركات»)، و[ip] نفسه يُفحص.
  static Future<DeviceHealthSnapshot?> _runProbe(
    String ip,
    DeviceConfig? cfg,
    AdminDeviceDefaults defaults,
    String kindKey,
  ) async {
    if (ip.isEmpty) return null;

    final overridesOnt = cfg?.deviceType == DeviceKind.ont;
    final overridesUbnt = cfg?.deviceType == DeviceKind.ubiquiti;
    // ⑦: مرشّحو الاعتماد لكلّ نوع (الأوّل ثمّ إضافيّا المدير) — بالترتيب، والفائز يُحفظ لهذا العنوان.
    final c = candidatesFor(cfg, defaults);

    // Admin pinned kind → probe واحد فقط. «Ubiquiti» = جهاز المشترك اللاسلكيّ: يوبيكويتي أو TP-Link ([_probeRadio]).
    if (overridesOnt) return _probeOntAny(ip, c.ont, kindKey, factory: c.ontFactory);
    if (overridesUbnt) return _probeRadio(ip, c.ubnt, c.tplink, c.tprouter, c.mikrotik, kindKey, ruijie: c.ruijie, generic: c.generic);

    // جهازٌ عُرف أنّه TP-Link (ولو فشل دخوله: رفضٌ أو مشغول) ⇒ فرعه وحده — لا تطرقه طلبات هواوي وUBNT كلّ موجة.
    if (_radioVendorByKey[kindKey] == 'tplink') return _probeTplinkAny(ip, c.tplink, kindKey);
    // راوتر TP-Link كلاسيكيّ (١١ نوفمبر) — كذلك فرعه وحده.
    if (_radioVendorByKey[kindKey] == 'tpclassic') return _probeTpClassicAny(ip, c.tplink, kindKey);
    // راوتر TP-Link الحديث Agile (١١ نوفمبر) — كذلك فرعه وحده.
    if (_radioVendorByKey[kindKey] == 'tpagile') return _probeTpAgileAny(ip, c.tprouter, kindKey);
    // راوتر Tenda (١٢ نوفمبر) — كذلك فرعه وحده (كلمة سرٍّ وحدها).
    if (_radioVendorByKey[kindKey] == 'tenda') return _probeTendaAny(ip, c.tprouter, kindKey);
    // راوتر Tenda «Web Master» (٢٦ ديسمبر) — فرعه وحده (كلمة سرٍّ وحدها).
    if (_radioVendorByKey[kindKey] == 'tendawm') return _probeTendaWmAny(ip, c.tprouter, kindKey);
    // راوترا TP-Link: CGI+GDPR (Archer C50) بيوزر وباسورد، و$.su/MER (Archer C64) بكلمة سرٍّ وحدها (١٢ نوفمبر).
    if (_radioVendorByKey[kindKey] == 'tpcgi') return _probeTpCgiAny(ip, [...c.tplink, ...c.tprouter], kindKey);
    if (_radioVendorByKey[kindKey] == 'tpmer') return _probeTpMerAny(ip, c.tprouter, kindKey);
    // WR840N v6 / WR845N (واجهة «$.act» القديمة بكوكي خام، ١٥ نوفمبر) — فرعه وحده بيوزر وباسورد قائمة TP-Link.
    if (_radioVendorByKey[kindKey] == 'tp845') return _probeTp845Any(ip, c.tplink, kindKey);
    // ميكروتك (نانو أو راوتر، ١٦ نوفمبر) — فرعه وحده بقائمة ميكروتك.
    if (MikrotikCpeService.isVendor(_radioVendorByKey[kindKey])) return _probeMikrotikAny(ip, c.mikrotik, kindKey);
    // Ruijie Reyee (٢١ ديسمبر) — فرعه وحده بقائمة «باسورد فقط».
    if (_radioVendorByKey[kindKey] == ReyeeService.vendor) return _probeReyeeAny(ip, c.ruijie, kindKey);
    // «الكاشف» (٢٦ ديسمبر): جهازٌ عُرف بوصفةٍ من الخادم ⇒ فرعها وحده، باعتماد «راوترات أخرى».
    final recipe = await _knownRecipe(kindKey);
    if (recipe != null) return _probeRecipeAny(ip, recipe, c.generic, kindKey);

    // Kind cache — لو نعرف من probe سابق إن IP هذا ONT (أو UBNT)،
    // نفجّر النوع الصحيح فقط. توفير ~5s متوسط. مطلب المستخدم 2026-07-12.
    // احتياط: لو الـkind المخزّن فشل، نمسحه (فوق) والمحاولة القادمة
    // ترجع parallel لتتلاقط تغيير الجهاز.
    final knownKind = _kindByIp[kindKey];
    if (knownKind == DeviceKind.ont) {
      return _probeOntAny(ip, c.ont, kindKey, factory: c.ontFactory);
    }
    if (knownKind == DeviceKind.ubiquiti) {
      return _probeRadio(ip, c.ubnt, c.tplink, c.tprouter, c.mikrotik, kindKey, ruijie: c.ruijie, generic: c.generic);
    }

    // First-time أو kind cache cleared — parallel race.
    // «الكاشف» (٢٦ ديسمبر): وصفات الخادم تبدأ جلبها الآن — أوّل مرّةٍ بالجلسة تنتظر ≤٣ث مرّةً واحدة متداخلةً مع بقيّة الأسئلة.
    final recipesReady = CpeRecipesStore.ready();
    final ont = _probeOntAny(ip, c.ont, kindKey, factory: c.ontFactory, unlessTplink: true);
    final ubnt = _probeUbntAny(ip, c.ubnt, kindKey, unlessOther: true);
    final others = _firstNonNull<DeviceHealthSnapshot>([ont, ubnt]);
    // TP-Link يعرّف نفسه بطلبٍ واحد بلا دخول: إن كان هو فنتيجة فرعه هي الجواب — ولو فشلاً بسببه — ولا يُنتظر فرعا هواوي
    // وUBNT على جهازٍ ليس لهما؛ وإن لم يكن فالجواب جوابهما كما كان. والأسبق من (نجاح أحدهما · معرفة أنّه TP-Link) يحسم.
    // والراوتر الكلاسيكيّ (١١ نوفمبر) كذلك يعرّف نفسه بطلبٍ بلا دخول (401 + realm) — بعد أن يقول تعرّف Pharos «ليس أنا».
    final hello = _helloTplink(ip);
    final classic = _helloTpClassic(ip);
    final agile = _helloTpAgile(ip);
    final tenda = _helloTenda(ip);
    final tendawm = _helloTendaWm(ip);
    final cgi = _helloTpCgi(ip);
    final mer = _helloTpMer(ip);
    final tp845 = _helloTp845(ip);
    // ميكروتك (١٦ نوفمبر): منفذ الـAPI أو Winbox يقبل الاتّصال — بلا إرسال شيء.
    final mikrotik = _helloMikrotik(ip);
    // Ruijie Reyee (٢١ ديسمبر): صفحة الدخول وحدها — وفيها عدّاد المحاولات الخاطئة، فتُمرَّر للفرع (لا قراءةٌ ثانية).
    final reyee = _helloReyee(ip);
    // «الكاشف» (٢٦ ديسمبر): تعرّف وصفات الخادم مع بقيّة التحيّات — طلبٌ واحد على `/`، ونتيجته في noneYet (لا بعده) فلا يأخذ
    // الجهاز الصامت مهلةً ثانية. ونتيجته نفسها تُبصم للخادم إن لم يعرفه قارئٌ ولا وصفة.
    final look = _lookRecipe(ip, recipesReady);
    // ١٤ نوفمبر (المالك: «النانوات تفحص https لان بورت فورود اغلبه يستخدمون المشتركين ٨٠»): مشتركٌ خلف بورت فورورد — النانو
    // على 443 وراوتره على 80 بالعنوان نفسه. ردّ الراوتر على 80 كان يحسم وحده فلا يُجرَّب النانو أبداً. الآن: airOS يردّ على
    // https العنوان ⇒ النانو هو الجهاز الأوّل (دخوله على https وحده — لا دخول airOS على راوتر الـ80)، وما لم يُقرأ ⇒ الراوتر كما كان.
    final airos = _airOsHttps(ip);
    Future<DeviceHealthSnapshot?> viaRouter(Future<DeviceHealthSnapshot?> Function() router) async {
      if (!await airos) return router();
      final nano = await _probeUbntHttps(ip, c.ubnt, kindKey);
      return nano ?? await router();
    }

    final done = Completer<DeviceHealthSnapshot?>();
    var othersDone = false;
    var helloDone = false;
    var classicDone = false;
    var agileDone = false;
    var tendaDone = false;
    var tendawmDone = false;
    var cgiDone = false;
    var merDone = false;
    var tp845Done = false;
    var mikrotikDone = false;
    var reyeeDone = false;
    var lookDone = false;
    CpeLook? lookResult;
    void noneYet() {
      if (!done.isCompleted &&
          othersDone &&
          helloDone &&
          classicDone &&
          agileDone &&
          tendaDone &&
          tendawmDone &&
          cgiDone &&
          merDone &&
          tp845Done &&
          mikrotikDone &&
          reyeeDone &&
          lookDone) {
        // لا قارئ مدمج عرفه ولا وصفة ⇒ تُبصم صفحته للخادم (المبلّغ يتجاهل: من له وصفة، الصامت، وحين لا قائمة أو أطفأها المالك).
        final seen = lookResult;
        if (seen != null) CpeUnknownReporter.note(seen);
        done.complete(null);
      }
    }
    others.then((snap) {
      othersDone = true;
      if (done.isCompleted) return;
      if (snap != null) {
        done.complete(snap);
      } else {
        noneYet();
      }
    });
    hello.then((h) {
      helloDone = true;
      if (done.isCompleted) return;
      if (h != null) {
        done.complete(viaRouter(() => _probeTplinkAny(ip, c.tplink, kindKey, hello: h)));
      } else {
        noneYet();
      }
    });
    classic.then((h) {
      classicDone = true;
      if (done.isCompleted) return;
      if (h != null) {
        done.complete(viaRouter(() => _probeTpClassicAny(ip, c.tplink, kindKey, hello: h)));
      } else {
        noneYet();
      }
    });
    agile.then((yes) {
      agileDone = true;
      if (done.isCompleted) return;
      if (yes) {
        done.complete(viaRouter(() => _probeTpAgileAny(ip, c.tprouter, kindKey)));
      } else {
        noneYet();
      }
    });
    tenda.then((yes) {
      tendaDone = true;
      if (done.isCompleted) return;
      if (yes) {
        done.complete(viaRouter(() => _probeTendaAny(ip, c.tprouter, kindKey)));
      } else {
        noneYet();
      }
    });
    tendawm.then((yes) {
      tendawmDone = true;
      if (done.isCompleted) return;
      if (yes) {
        done.complete(viaRouter(() => _probeTendaWmAny(ip, c.tprouter, kindKey)));
      } else {
        noneYet();
      }
    });
    cgi.then((yes) {
      cgiDone = true;
      if (done.isCompleted) return;
      if (yes) {
        done.complete(viaRouter(() => _probeTpCgiAny(ip, [...c.tplink, ...c.tprouter], kindKey)));
      } else {
        noneYet();
      }
    });
    mer.then((yes) {
      merDone = true;
      if (done.isCompleted) return;
      if (yes) {
        done.complete(viaRouter(() => _probeTpMerAny(ip, c.tprouter, kindKey)));
      } else {
        noneYet();
      }
    });
    tp845.then((yes) {
      tp845Done = true;
      if (done.isCompleted) return;
      if (yes) {
        done.complete(viaRouter(() => _probeTp845Any(ip, c.tplink, kindKey)));
      } else {
        noneYet();
      }
    });
    mikrotik.then((yes) {
      mikrotikDone = true;
      if (done.isCompleted) return;
      if (yes) {
        done.complete(viaRouter(() => _probeMikrotikAny(ip, c.mikrotik, kindKey)));
      } else {
        noneYet();
      }
    });
    reyee.then((h) {
      reyeeDone = true;
      if (done.isCompleted) return;
      if (h != null) {
        done.complete(viaRouter(() => _probeReyeeAny(ip, c.ruijie, kindKey, hello: h)));
      } else {
        noneYet();
      }
    });
    look.then((res) {
      lookDone = true;
      lookResult = res;
      if (done.isCompleted) return;
      final r = res?.recipe;
      if (r != null) {
        done.complete(viaRouter(() => _probeRecipeAny(ip, r, c.generic, kindKey)));
      } else {
        noneYet();
      }
    });
    return done.future;
  }

  /// تعرّف ميكروتك الجاري لكلّ عنوان (منفذا الـAPI وWinbox) — نصف دقيقة كغيره. لا ينتظر تعرّف Pharos: اتّصال TCP على منفذٍ
  /// غير الويب لا يمسّ الـnonce الذي حفظه.
  static final _mtHello = <String, Future<bool>>{};
  static final _mtSeen = <String, ({bool yes, DateTime at})>{};

  static Future<bool> _helloMikrotik(String ip) {
    final k = _rk(ip);
    final running = _mtHello[k];
    if (running != null) return running;
    final seen = _mtSeen[k];
    if (seen != null && DateTime.now().difference(seen.at) < _tplinkSeenFor) return Future.value(seen.yes);
    final f = MikrotikCpeService.detect(ip).catchError((Object _) => false);
    _mtHello[k] = f;
    f.then((y) => _mtSeen[k] = (yes: y, at: DateTime.now()));
    f.whenComplete(() => _mtHello.remove(k));
    return f;
  }

  static Future<bool> _isMikrotik(String ip) => _helloMikrotik(ip);

  /// الاعتماد الذي دخل على كلّ جهاز ميكروتك (بمفتاح كاش النوع) — النبضة الحيّة تستعمله ([resolveTplinkCreds]).
  static final _mikrotikWinner = <String, DeviceCred>{};

  static void _mikrotikNote(String ip, ProbeIssue issue, String trace) =>
      _tplinkIssue[ip] = (issue: issue, lockLeft: null, at: DateTime.now(), trace: 'mikrotik $trace');

  /// جهاز ميكروتك (نانو أو راوتر): مرشّحو قائمة ميكروتك بالترتيب (الفائز أوّلاً) — قناة RouterOS ([MikrotikCpeService.readOnce]).
  /// المرفوض لا يُعاد، والتالي بعد رفضٍ صريحٍ وحده؛ لا افتراض مصنّع.
  static Future<DeviceHealthSnapshot?> _probeMikrotikAny(String ip, List<DeviceCred> cands, String kindKey) async {
    if (!MikrotikCpeService.isVendor(_radioVendorByKey[kindKey])) _radioVendorByKey[kindKey] = MikrotikCpeService.vendorRadio;
    if (cands.isEmpty) {
      _mikrotikNote(ip, ProbeIssue.needsCredentials, 'no-creds');
      return null;
    }
    final list = _winnerFirst(cands, _mikrotikWinner[kindKey]);
    for (var i = 0; i < list.length; i++) {
      UbiquitiStatus? status;
      try {
        status = await MikrotikCpeService.readOnce(ip, list[i].username, list[i].password);
      } catch (_) {
        _mikrotikNote(ip, ProbeIssue.unreachable, 'error');
        break;
      }
      if (status != null) {
        _mikrotikWinner[kindKey] = list[i];
        _radioVendorByKey[kindKey] = status.vendor;
        return DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: ip, ubnt: status);
      }
      final why = MikrotikCpeService.lastIssue(ip);
      _mikrotikNote(
        ip,
        switch (why?.issue) {
          MtCpeIssue.rejected => ProbeIssue.loginRejected,
          MtCpeIssue.apiClosed => ProbeIssue.needsSetup,
          MtCpeIssue.readFailed => ProbeIssue.readFailed,
          _ => ProbeIssue.unreachable,
        },
        why?.trace ?? '?',
      );
      if (why?.issue == MtCpeIssue.unreachable) {
        // لم يعد يجيب على أيّ طريق ⇒ الموجة التالية تبحث من جديد (لعلّه تبدّل)
        _radioVendorByKey.remove(kindKey);
        break;
      }
      if (why?.issue != MtCpeIssue.rejected) break;
    }
    return null;
  }

  // ───────── «الكاشف»: وصفات قراءةٍ من الخادم (٢٦ ديسمبر — راوترٌ جديد بلا تحديث تطبيق) ─────────

  /// جهازٌ عُرف بوصفةٍ ⇒ معرّفها (فرعها وحده الموجة التالية)، والاعتماد الفائز لها.
  static final _recipeIdByKey = <String, String>{};
  static final _recipeWinner = <String, DeviceCred>{};

  /// تعرّف الوصفة الجاري لكلّ عنوان (كبقيّة التحيّات) — ونتيجته تخدم المطابقة والبصمة معاً.
  static final _lookHello = <String, Future<CpeLook?>>{};
  static final _lookSeen = <String, ({CpeLook look, DateTime at})>{};

  /// اسم شركة آخر وصفةٍ قالت سبباً لعنوان — لجملة الكرت ([issueFor]).
  static final _recipeBrand = <String, String>{};

  /// وصفة جهازٍ عُرف بها، بأعلى مراجعةٍ عند الخادم (صُحّحت ⇒ تُلتقط؛ أطفأها المالك ⇒ تُنسى فيُتعرَّف الجهاز من جديد). تنتظر القائمة أوّل
  /// مرّةٍ بالجلسة: بعد إعادة فتح التطبيق يُعرف الجهاز من اللقطة المحفوظة قبل أن تصل.
  static Future<CpeRecipe?> _knownRecipe(String kindKey) async {
    final id = _recipeIdByKey[kindKey];
    if (id == null) return null;
    for (final r in await CpeRecipesStore.ready()) {
      if (r.id == id) return r;
    }
    _recipeIdByKey.remove(kindKey);
    return null;
  }

  /// تعرّف وصفات الخادم لكلّ عنوان (نصف دقيقة كغيره): ينتظر القائمة ثمّ يسأل الجهاز سؤالاً واحداً على `/` (والمحرّك لا يطرق 443
  /// على عنوانٍ بمنفذ — جهازٌ آخر خلف التوجيه). النتيجة تخدم المطابقة والبصمة. فشلٌ ⇒ null (لا يوقف فحصاً)، وما لم يكتمل سؤاله لا
  /// يُحفظ. ولا يُسأل الجهاز أصلاً حين أطفأ المالك الميزة أو لم تصل القائمة قطّ.
  static Future<CpeLook?> _lookRecipe(String ip, Future<List<CpeRecipe>> recipesReady) {
    final k = _rk(ip);
    final running = _lookHello[k];
    if (running != null) return running;
    final seen = _lookSeen[k];
    if (seen != null && DateTime.now().difference(seen.at) < _tplinkSeenFor) return Future.value(seen.look);
    final f = recipesReady
        .then<CpeLook?>((recipes) => CpeRecipesStore.collecting ? CpeRecipeEngine.look(ip, recipes) : null)
        .catchError((Object _) => null);
    _lookHello[k] = f;
    f.then((v) {
      if (v == null || v.miss == CpeMiss.unsure) return;
      final now = DateTime.now();
      _lookSeen.removeWhere((_, x) => now.difference(x.at) >= _tplinkSeenFor); // تحمل صفحاتٍ كاملة: لا تبقى بالذاكرة بعد عمرها
      _lookSeen[k] = (look: v, at: now);
    });
    f.whenComplete(() {
      _lookHello.remove(k);
    });
    return f;
  }

  /// هل يدخل الجهازَ بكلمة مرورٍ من يقرؤه بهذه الوصفة؟ ومن لا تُعرف وصفته الآن يُعدّ كذلك.
  static bool recipeSignsIn(String id) => !CpeRecipesStore.recipes.any((r) => r.id == id && r.loginType == 'none');

  static void _recipeNote(String ip, CpeRecipe r, ProbeIssue issue, String trace) {
    _recipeBrand[ip] = r.name;
    _tplinkIssue[ip] = (issue: issue, lockLeft: null, at: DateTime.now(), trace: 'recipe ${r.id} $trace');
  }

  /// للاختبار: سببٌ قالته وصفةٌ بفحصٍ جارٍ ([debugRunProbe]).
  @visibleForTesting
  static void debugRecipeIssue(String ip, CpeRecipe r, ProbeIssue issue) => _recipeNote(ip, r, issue, 'test');

  /// تنفيذ الوصفة باعتماد «راوترات أخرى» (المشترك أوّلاً، ثمّ قسم المدير)، أو بلا اعتمادٍ إن كانت بلا دخول. الفائز يُحفظ، والمرفوض
  /// لا يُعاد، وغير الرفض (مشغول/مقفول/تعذّر) يقف — ولم يعد يجيب ⇒ يُنسى معرّفها فيعود السباق.
  static Future<DeviceHealthSnapshot?> _probeRecipeAny(String ip, CpeRecipe r, List<DeviceCred> cands, String kindKey) async {
    _recipeIdByKey[kindKey] = r.id;
    final signsIn = r.loginType != 'none';
    final list = signsIn
        ? CpeRecipeEngine.inTurn(ip, r, _winnerFirst(cands, _recipeWinner[kindKey]), (c) => (username: c.username, password: c.password))
        : const <DeviceCred>[DeviceCred('', '')];
    if (signsIn && list.isEmpty) {
      _recipeNote(ip, r, ProbeIssue.needsCredentials, 'no-creds');
      return null;
    }
    for (var i = 0; i < list.length; i++) {
      UbiquitiStatus? status;
      try {
        status = await CpeRecipeEngine.readOnce(ip, r, list[i].password, username: list[i].username);
      } catch (_) {
        _recipeNote(ip, r, ProbeIssue.unreachable, 'error');
        break;
      }
      if (status != null) {
        if (signsIn) _recipeWinner[kindKey] = list[i];
        return DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: ip, ubnt: status);
      }
      final why = CpeRecipeEngine.lastIssue(ip);
      _recipeNote(
        ip,
        r,
        switch (why?.issue) {
          CpeIssue.rejected => ProbeIssue.loginRejected,
          CpeIssue.busy => ProbeIssue.busy,
          CpeIssue.locked => ProbeIssue.locked,
          CpeIssue.needsCredentials => ProbeIssue.needsCredentials,
          CpeIssue.readFailed => ProbeIssue.readFailed,
          _ => ProbeIssue.unreachable,
        },
        why?.trace ?? '?',
      );
      if (why?.issue == CpeIssue.unreachable || why?.issue == CpeIssue.readFailed) {
        // لم يعد يجيب، أو يجيب بما لا تفهمه وصفته ⇒ الموجة التالية تبحث من جديد (لعلّ العنوان صار لغيره)
        _recipeIdByKey.remove(kindKey);
        _lookSeen.remove(_rk(ip));
        break;
      }
      if (why?.issue != CpeIssue.rejected) break;
    }
    return null;
  }

  /// تعرّف عائلات الراوترات الجديدة (CGI، MER) الجاري لكلّ عنوان — نصف دقيقة كغيره، و**بعد** أن يقول تعرّف Pharos «ليس أنا».
  static final _familyHello = <String, Future<bool>>{};
  static final _familySeen = <String, ({bool yes, DateTime at})>{};

  static Future<bool> _helloFamily(String family, String ip, Future<bool> Function(String ip) detect) {
    final key = '$family|${_rk(ip)}';
    final running = _familyHello[key];
    if (running != null) return running;
    final seen = _familySeen[key];
    if (seen != null && DateTime.now().difference(seen.at) < _tplinkSeenFor) return Future.value(seen.yes);
    final f = (() async {
      if (await _isTplink(ip)) return false;
      return detect(ip);
    })()
        .catchError((Object _) => false);
    _familyHello[key] = f;
    f.then((y) => _familySeen[key] = (yes: y, at: DateTime.now()));
    f.whenComplete(() => _familyHello.remove(key));
    return f;
  }

  static Future<bool> _helloTpCgi(String ip) => _helloFamily('cgi', ip, TplinkCgiService.detect);
  static Future<bool> _isTpCgi(String ip) => _helloTpCgi(ip);
  static Future<bool> _helloTpMer(String ip) => _helloFamily('mer', ip, TplinkMerService.detect);
  static Future<bool> _isTpMer(String ip) => _helloTpMer(ip);
  // WR840N v6 / WR845N (صيغة دخول «rawbasic»، ١٥ نوفمبر): التعرّف بصفحة الدخول بلا اعتماد، ويحفظ عدّاد المحاولات لقراءةٍ تليه.
  static Future<bool> _helloTp845(String ip) => _helloFamily('tp845', ip, TplinkCgiPlainService.detect);
  static Future<bool> _isTp845(String ip) => _helloTp845(ip);

  /// راوتر TP-Link بواجهة CGI+GDPR: مرشّحو قائمة TP-Link (يوزر وباسورد) — دخولٌ بجلسةٍ على اتّصالٍ واحد، القراءة، الخروج
  /// ([TplinkCgiService.readOnce]). المرفوض لا يُعاد، والتالي بعد رفضٍ صريحٍ وحده (عشرٌ غلط تقفل الصفحة ساعتين).
  static Future<DeviceHealthSnapshot?> _probeTpCgiAny(String ip, List<DeviceCred> cands, String kindKey) async {
    _radioVendorByKey[kindKey] = 'tpcgi';
    if (cands.isEmpty) {
      _tplinkNote(ip, ProbeIssue.needsCredentials, 'cgi no-creds');
      return null;
    }
    final list = _winnerFirst(cands, _tplinkWinner[kindKey]);
    for (var i = 0; i < list.length; i++) {
      UbiquitiStatus? status;
      try {
        status = await TplinkCgiService.readOnce(ip, list[i].username, list[i].password);
      } catch (_) {
        _tplinkNote(ip, ProbeIssue.unreachable, 'cgi error');
        break;
      }
      if (status != null) {
        _tplinkWinner[kindKey] = list[i];
        return DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: ip, ubnt: status);
      }
      final why = TplinkCgiService.lastIssue(ip);
      _tplinkNote(
        ip,
        switch (why?.issue) {
          CgiIssue.rejected => ProbeIssue.loginRejected,
          CgiIssue.locked => ProbeIssue.locked,
          CgiIssue.busy => ProbeIssue.busy,
          CgiIssue.readFailed => ProbeIssue.readFailed,
          CgiIssue.needsUser => ProbeIssue.needsCredentials,
          _ => ProbeIssue.unreachable,
        },
        'cgi ${why?.trace ?? '?'}',
      );
      if (why?.issue == CgiIssue.unreachable) {
        _radioVendorByKey.remove(kindKey);
        break;
      }
      // المرفوض يُجرَّب بعده التالي؛ وكلمة «باسورد فقط» على صفحةٍ تسأل يوزراً لم تُرسَل أصلاً ⇒ التالي كذلك
      if (why?.issue != CgiIssue.rejected && why?.issue != CgiIssue.needsUser) break;
    }
    return null;
  }

  /// راوتر TP-Link بواجهة $.su/MER: كلمات السرّ وحدها (قائمة «باسورد فقط») — حالة الدخول تُقرأ قبل أيّ إرسال (مقفل/ممتلئ/خمس محاولاتٍ غلط
  /// ⇒ لا إرسال)، ثمّ دخول وقراءة وخروج ([TplinkMerService.readOnce]).
  static Future<DeviceHealthSnapshot?> _probeTpMerAny(String ip, List<DeviceCred> cands, String kindKey) async {
    _radioVendorByKey[kindKey] = 'tpmer';
    if (cands.isEmpty) {
      _tplinkNote(ip, ProbeIssue.needsCredentials, 'mer no-creds');
      return null;
    }
    final list = _winnerFirst(cands, _tplinkWinner[kindKey]);
    for (var i = 0; i < list.length; i++) {
      UbiquitiStatus? status;
      try {
        status = await TplinkMerService.readOnce(ip, list[i].password);
      } catch (_) {
        _tplinkNote(ip, ProbeIssue.unreachable, 'mer error');
        break;
      }
      if (status != null) {
        _tplinkWinner[kindKey] = list[i];
        return DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: ip, ubnt: status);
      }
      final why = TplinkMerService.lastIssue(ip);
      _tplinkNote(
        ip,
        switch (why?.issue) {
          MerIssue.rejected => ProbeIssue.loginRejected,
          MerIssue.locked => ProbeIssue.locked,
          MerIssue.busy => ProbeIssue.busy,
          MerIssue.readFailed => ProbeIssue.readFailed,
          _ => ProbeIssue.unreachable,
        },
        'mer ${why?.trace ?? '?'}',
      );
      if (why?.issue == MerIssue.unreachable) {
        _radioVendorByKey.remove(kindKey);
        break;
      }
      if (why?.issue != MerIssue.rejected) break;
    }
    return null;
  }

  /// راوتر TP-Link بواجهة «$.act» القديمة وكوكي خام (TL-WR840N v6 · TL-WR845N — [TplinkCgiPlainService]، مقيسٌ حيّاً ١٥ نوفمبر):
  /// مرشّحو قائمة TP-Link (يوزر وباسورد). حالة صفحة الدخول تُقرأ قبل أيّ إرسال (مقفل / خمس محاولاتٍ غلط / مديرٌ آخر داخل ⇒ لا
  /// إرسال)، ثمّ دخول وقراءة وخروج. المرفوض لا يُعاد، والتالي بعد رفضٍ صريحٍ وحده — العاشرة الغلط تقفل الراوتر ساعتين.
  static Future<DeviceHealthSnapshot?> _probeTp845Any(String ip, List<DeviceCred> cands, String kindKey) async {
    _radioVendorByKey[kindKey] = TplinkCgiPlainService.vendor;
    if (cands.isEmpty) {
      _tplinkNote(ip, ProbeIssue.needsCredentials, 'cgi-plain no-creds');
      return null;
    }
    final list = _winnerFirst(cands, _tplinkWinner[kindKey]);
    for (var i = 0; i < list.length; i++) {
      UbiquitiStatus? status;
      try {
        status = await TplinkCgiPlainService.readOnce(ip, list[i].username, list[i].password);
      } catch (_) {
        _tplinkNote(ip, ProbeIssue.unreachable, 'cgi-plain error');
        break;
      }
      if (status != null) {
        _tplinkWinner[kindKey] = list[i];
        return DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: ip, ubnt: status);
      }
      final why = TplinkCgiPlainService.lastIssue(ip);
      _tplinkNote(
        ip,
        switch (why?.issue) {
          CgiPlainIssue.rejected => ProbeIssue.loginRejected,
          CgiPlainIssue.locked => ProbeIssue.locked,
          CgiPlainIssue.tooManyFails => ProbeIssue.tooManyFails,
          CgiPlainIssue.busy => ProbeIssue.busy,
          CgiPlainIssue.readFailed => ProbeIssue.readFailed,
          _ => ProbeIssue.unreachable,
        },
        'cgi-plain ${why?.trace ?? '?'}',
        lockLeft: why?.lockLeft,
      );
      if (why?.issue == CgiPlainIssue.unreachable) {
        _radioVendorByKey.remove(kindKey);
        break;
      }
      if (why?.issue != CgiPlainIssue.rejected) break;
    }
    return null;
  }

  /// تعرّف Tenda الجاري لكلّ عنوان (صفحة الدخول وحدها) — نصف دقيقة كغيره. **بعد** أن يقول تعرّف Pharos «ليس أنا» (طلبٌ على Pharos قد
  /// يُبدّل الـnonce الذي حفظه تعرّفه).
  static final _tendaHello = <String, Future<bool>>{};
  static final _tendaSeen = <String, ({bool yes, DateTime at})>{};

  static Future<bool> _helloTenda(String ip) {
    final k = _rk(ip);
    final running = _tendaHello[k];
    if (running != null) return running;
    final seen = _tendaSeen[k];
    if (seen != null && DateTime.now().difference(seen.at) < _tplinkSeenFor) return Future.value(seen.yes);
    final f = (() async {
      if (await _isTplink(ip)) return false;
      return TendaService.detect(ip);
    })()
        .catchError((Object _) => false);
    _tendaHello[k] = f;
    f.then((y) => _tendaSeen[k] = (yes: y, at: DateTime.now()));
    f.whenComplete(() => _tendaHello.remove(k));
    return f;
  }

  static Future<bool> _isTenda(String ip) => _helloTenda(ip);

  /// تعرّف Tenda «Web Master» الجاري لكلّ عنوان (ترويسة Server: Http Server مع اسم Tenda — يميّزه عن GoAhead) — نصف دقيقة كغيره.
  static final _tendaWmHello = <String, Future<bool>>{};
  static final _tendaWmSeen = <String, ({bool yes, DateTime at})>{};

  static Future<bool> _helloTendaWm(String ip) {
    final k = _rk(ip);
    final running = _tendaWmHello[k];
    if (running != null) return running;
    final seen = _tendaWmSeen[k];
    if (seen != null && DateTime.now().difference(seen.at) < _tplinkSeenFor) return Future.value(seen.yes);
    final f = TendaWmService.detect(ip).catchError((Object _) => false);
    _tendaWmHello[k] = f;
    f.then((y) => _tendaWmSeen[k] = (yes: y, at: DateTime.now()));
    f.whenComplete(() => _tendaWmHello.remove(k));
    return f;
  }

  static Future<bool> _isTendaWm(String ip) => _helloTendaWm(ip);

  /// راوتر Tenda «Web Master»: كلمات السرّ وحدها (قائمة «باسورد فقط») — دخولٌ (md5) ⇒ الحالة والمتّصلون ⇒ خروج. المرفوضة لا تُعاد،
  /// والتالية بعد رفضٍ صريحٍ وحده؛ «مشغول»/«مقفول» لا تُجرَّب غيرها. الأثر «tendawm …» (الكرت يعامله كتندا بالرسالة — البادئة نفسها).
  static Future<DeviceHealthSnapshot?> _probeTendaWmAny(String ip, List<DeviceCred> cands, String kindKey) async {
    _radioVendorByKey[kindKey] = 'tendawm';
    if (cands.isEmpty) {
      _tplinkNote(ip, ProbeIssue.needsCredentials, 'tendawm no-creds');
      return null;
    }
    final list = _winnerFirst(cands, _tplinkWinner[kindKey]);
    for (var i = 0; i < list.length; i++) {
      UbiquitiStatus? status;
      try {
        status = await TendaWmService.readOnce(ip, list[i].password);
      } catch (_) {
        _tplinkNote(ip, ProbeIssue.unreachable, 'tendawm error');
        break;
      }
      if (status != null) {
        _tplinkWinner[kindKey] = list[i];
        return DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: ip, ubnt: status);
      }
      final why = TendaWmService.lastIssue(ip);
      _tplinkNote(
        ip,
        switch (why?.issue) {
          TendaWmIssue.rejected => ProbeIssue.loginRejected,
          TendaWmIssue.busy => ProbeIssue.busy,
          TendaWmIssue.locked => ProbeIssue.locked,
          TendaWmIssue.readFailed => ProbeIssue.readFailed,
          _ => ProbeIssue.unreachable,
        },
        'tendawm ${why?.trace ?? '?'}',
      );
      if (why?.issue == TendaWmIssue.unreachable) {
        _radioVendorByKey.remove(kindKey);
        break;
      }
      if (why?.issue != TendaWmIssue.rejected) break;
    }
    return null;
  }

  /// راوتر Tenda: كلمات السرّ وحدها (قائمة «باسورد فقط»: كلمة سرّ المشترك ثمّ المدير ثمّ TP-Link احتياطاً) — دخولٌ ⇒ الحالة والمتّصلون ⇒
  /// خروج ([TendaService.readOnce]). المرفوضة لا تُعاد، والتالية بعد رفضٍ صريحٍ وحده؛ «حتى ٤ مدراء» ⇒ مشغول بلا تجربة غيرها.
  static Future<DeviceHealthSnapshot?> _probeTendaAny(String ip, List<DeviceCred> cands, String kindKey) async {
    _radioVendorByKey[kindKey] = 'tenda';
    if (cands.isEmpty) {
      _tplinkNote(ip, ProbeIssue.needsCredentials, 'tenda no-creds');
      return null;
    }
    final list = _winnerFirst(cands, _tplinkWinner[kindKey]);
    for (var i = 0; i < list.length; i++) {
      UbiquitiStatus? status;
      try {
        status = await TendaService.readOnce(ip, list[i].password);
      } catch (_) {
        _tplinkNote(ip, ProbeIssue.unreachable, 'tenda error');
        break;
      }
      if (status != null) {
        _tplinkWinner[kindKey] = list[i];
        return DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: ip, ubnt: status);
      }
      final why = TendaService.lastIssue(ip);
      _tplinkNote(
        ip,
        switch (why?.issue) {
          TendaIssue.rejected => ProbeIssue.loginRejected,
          TendaIssue.busy => ProbeIssue.busy,
          TendaIssue.readFailed => ProbeIssue.readFailed,
          _ => ProbeIssue.unreachable,
        },
        'tenda ${why?.trace ?? '?'}',
      );
      if (why?.issue == TendaIssue.unreachable) {
        _radioVendorByKey.remove(kindKey);
        break;
      }
      if (why?.issue != TendaIssue.rejected) break;
    }
    return null;
  }

  /// تعرّف Ruijie Reyee الجاري لكلّ عنوان (صفحة الدخول وحدها، ٢١ ديسمبر) — نصف دقيقة كغيره، و**بعد** أن يقول تعرّف Pharos «ليس أنا».
  /// الإيجاب يحمل ما قالته الصفحة (عدّاد المحاولات، مفتاح التعمية، اليوزر إن طلبته) فيدخل الفرع بلا قراءةٍ ثانية ما دامت حديثة.
  static final _reyeeHello = <String, Future<ReyeeHello?>>{};
  static final _reyeeSeen = <String, ({ReyeeHello? hello, DateTime at})>{};

  static Future<ReyeeHello?> _helloReyee(String ip) {
    final k = _rk(ip);
    final running = _reyeeHello[k];
    if (running != null) return running;
    final seen = _reyeeSeen[k];
    if (seen != null && DateTime.now().difference(seen.at) < _tplinkSeenFor) return Future.value(seen.hello);
    final f = (() async {
      if (await _isTplink(ip)) return null;
      return ReyeeService.hello(ip);
    })()
        .catchError((Object _) => null);
    _reyeeHello[k] = f;
    f.then((h) => _reyeeSeen[k] = (hello: h, at: DateTime.now()));
    f.whenComplete(() => _reyeeHello.remove(k));
    return f;
  }

  static Future<bool> _isReyee(String ip) async => (await _helloReyee(ip)) != null;

  static void _reyeeNote(String ip, ProbeIssue issue, String trace, {int? lockLeft}) =>
      _tplinkIssue[ip] = (issue: issue, lockLeft: lockLeft, at: DateTime.now(), trace: 'reyee $trace');

  /// راوتر Ruijie Reyee: كلمات السرّ وحدها (قائمة «باسورد فقط»: كلمة سرّ المشترك ثمّ المدير ثمّ TP-Link احتياطاً) — صفحة الدخول ⇒ دخول ⇒
  /// قراءةٌ واحدة ([ReyeeService.readOnce]). المرفوضة لا تُعاد، والتالية بعد رفضٍ صريحٍ وحده وبعدّاد الصفحة كما صار بعد محاولتنا
  /// (لا قراءة صفحةٍ ثانية)؛ ٥ محاولاتٍ خاطئة على الجهاز (٨ بعد «حفظ وفحص») ⇒ لا دخول — قفله ١٠ دقائق عند العاشرة.
  static Future<DeviceHealthSnapshot?> _probeReyeeAny(String ip, List<DeviceCred> cands, String kindKey,
      {ReyeeHello? hello}) async {
    _radioVendorByKey[kindKey] = ReyeeService.vendor;
    if (cands.isEmpty) {
      _reyeeNote(ip, ProbeIssue.needsCredentials, 'no-creds ${hello?.model ?? ''}'.trim());
      return null;
    }
    final list = _winnerFirst(cands, _tplinkWinner[kindKey]);
    var h = hello;
    for (var i = 0; i < list.length; i++) {
      UbiquitiStatus? status;
      try {
        status = await ReyeeService.readOnce(ip, list[i].password, hello: h);
      } catch (_) {
        _reyeeNote(ip, ProbeIssue.unreachable, 'error');
        break;
      }
      if (status != null) {
        _tplinkWinner[kindKey] = list[i];
        return DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: ip, ubnt: status);
      }
      final why = ReyeeService.lastIssue(ip);
      _reyeeNote(
        ip,
        switch (why?.issue) {
          ReyeeIssue.rejected => ProbeIssue.loginRejected,
          ReyeeIssue.locked => ProbeIssue.locked,
          ReyeeIssue.tooManyFails => ProbeIssue.tooManyFails,
          ReyeeIssue.unknownLogin => ProbeIssue.unknownLogin,
          ReyeeIssue.readFailed => ProbeIssue.readFailed,
          _ => ProbeIssue.unreachable,
        },
        why?.trace ?? '?',
        lockLeft: why?.lockLeft,
      );
      if (why?.issue == ReyeeIssue.unreachable) {
        _radioVendorByKey.remove(kindKey);
        break;
      }
      if (why?.issue != ReyeeIssue.rejected) break;
      h = ReyeeService.lastHello(ip);
    }
    return null;
  }

  /// تعرّف الراوتر الكلاسيكيّ الجاري لكلّ عنوان — فرعه وفرع Ubiquiti يتشاركانه (طلبٌ واحد).
  static final _tpClassicHello = <String, Future<TpClassicHello?>>{};

  /// نتيجة آخر تعرّفٍ كلاسيكيّ لكلّ عنوان (نصف دقيقة كـPharos): الإيجاب يحمل التعرّف نفسه، والسلب null.
  static final _tpClassicSeen = <String, ({TpClassicHello? hello, DateTime at})>{};

  /// تعرّفٌ كلاسيكيّ — **بعد** أن يقول تعرّف Pharos إنّ العنوان ليس Pharos: طلب «/» على Pharos قد يُبدّل الـnonce الذي حفظه تعرّفه
  /// (الجهاز يحفظ آخر nonce طلبه أيّ عميل). على الكلاسيكيّ نفسه يجيب طلب Pharos بـ401 سريعاً، فلا يزيد الانتظار إلّا ~٠٫٤ث.
  static Future<TpClassicHello?> _helloTpClassic(String ip) {
    final k = _rk(ip);
    final running = _tpClassicHello[k];
    if (running != null) return running;
    final seen = _tpClassicSeen[k];
    if (seen != null && DateTime.now().difference(seen.at) < _tplinkSeenFor) return Future.value(seen.hello);
    final f = (() async {
      if (await _isTplink(ip)) return null;
      return TplinkClassicService.detect(ip);
    })()
        .catchError((Object _) => null);
    _tpClassicHello[k] = f;
    f.then((h) => _tpClassicSeen[k] = (hello: h, at: DateTime.now()));
    f.whenComplete(() => _tpClassicHello.remove(k));
    return f;
  }

  static Future<bool> _isTpClassic(String ip) async => (await _helloTpClassic(ip)) != null;

  /// راوتر TP-Link الكلاسيكيّ: مرشّحو قائمة TP-Link (الفائز المحفوظ أوّلاً) — قراءةٌ بمصادقة Basic بلا جلسة
  /// ([TplinkClassicService.readOnce]). لا افتراض مصنّع (قفله بعد الخطأ لم يُجرَّب)، والتالي لا يُجرَّب إلّا بعد رفضٍ صريح (401).
  /// رفضٌ ⇒ يبقى معروفاً «كلاسيكيّاً» (فلا تطرقه طلبات هواوي وUBNT كلّ موجة)؛ لا يجاوب ⇒ يُنسى فيُعاد التعرّف.
  static Future<DeviceHealthSnapshot?> _probeTpClassicAny(
      String ip, List<DeviceCred> cands, String kindKey, {TpClassicHello? hello}) async {
    _radioVendorByKey[kindKey] = 'tpclassic';
    final model = hello?.model ?? '';
    if (cands.isEmpty) {
      _tplinkNote(ip, ProbeIssue.needsCredentials, 'classic no-creds $model');
      return null;
    }
    final list = _winnerFirst(cands, _tplinkWinner[kindKey]);
    for (var i = 0; i < list.length; i++) {
      UbiquitiStatus? status;
      try {
        status = await TplinkClassicService.readOnce(ip, list[i].username, list[i].password, realmModel: model, hello: hello);
      } catch (_) {
        _tplinkNote(ip, ProbeIssue.unreachable, 'classic $model error');
        break;
      }
      if (status != null) {
        _tplinkWinner[kindKey] = list[i];
        return DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: ip, ubnt: status);
      }
      final why = TplinkClassicService.lastIssue(ip);
      _tplinkNote(
        ip,
        switch (why?.issue) {
          TpClassicIssue.rejected => ProbeIssue.loginRejected,
          TpClassicIssue.readFailed => ProbeIssue.readFailed,
          TpClassicIssue.busy => ProbeIssue.busy,
          TpClassicIssue.locked => ProbeIssue.locked,
          _ => ProbeIssue.unreachable,
        },
        'classic $model ${why?.trace ?? '?'}',
      );
      if (why?.issue == TpClassicIssue.unreachable) {
        _radioVendorByKey.remove(kindKey);
        break;
      }
      if (why?.issue != TpClassicIssue.rejected) break;
    }
    return null;
  }

  /// تعرّف الراوتر الحديث Agile (HTTPS، مصافحة keys العامّة) الجاري لكلّ عنوان — نصف دقيقة كغيره. مستقلٌّ عن تعرّف Pharos (HTTPS لا
  /// يمسّ nonce الـHTTP).
  static final _tpAgileHello = <String, Future<bool>>{};
  static final _tpAgileSeen = <String, ({bool yes, DateTime at})>{};

  static Future<bool> _helloTpAgile(String ip) {
    final k = _rk(ip);
    final running = _tpAgileHello[k];
    if (running != null) return running;
    final seen = _tpAgileSeen[k];
    if (seen != null && DateTime.now().difference(seen.at) < _tplinkSeenFor) return Future.value(seen.yes);
    final f = TplinkAgileService.detect(ip).catchError((Object _) => false);
    _tpAgileHello[k] = f;
    f.then((y) => _tpAgileSeen[k] = (yes: y, at: DateTime.now()));
    f.whenComplete(() => _tpAgileHello.remove(k));
    return f;
  }

  static Future<bool> _isTpAgile(String ip) => _helloTpAgile(ip);

  /// راوتر TP-Link الحديث Agile: مرشّحو قائمة TP-Link (الباسورد المحلّيّ؛ اليوزر يُمرَّر لمن تطلبه فيرموَيره، والافتراضيّ فارغ) —
  /// دخولٌ RSA+AES ثمّ قراءة `/admin/status` ([TplinkAgileService.readOnce]). لا افتراض مصنّع، والمرفوض لا يُعاد.
  static Future<DeviceHealthSnapshot?> _probeTpAgileAny(String ip, List<DeviceCred> cands, String kindKey) async {
    _radioVendorByKey[kindKey] = 'tpagile';
    if (cands.isEmpty) {
      _tplinkNote(ip, ProbeIssue.needsCredentials, 'agile no-creds');
      return null;
    }
    final list = _winnerFirst(cands, _tplinkWinner[kindKey]);
    for (var i = 0; i < list.length; i++) {
      UbiquitiStatus? status;
      try {
        status = await TplinkAgileService.readOnce(ip, list[i].password, username: list[i].username);
      } catch (_) {
        _tplinkNote(ip, ProbeIssue.unreachable, 'agile error');
        break;
      }
      if (status != null) {
        _tplinkWinner[kindKey] = list[i];
        return DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: ip, ubnt: status);
      }
      final why = TplinkAgileService.lastIssue(ip);
      _tplinkNote(
        ip,
        switch (why?.issue) {
          AgileIssue.rejected => ProbeIssue.loginRejected,
          AgileIssue.busy => ProbeIssue.busy,
          AgileIssue.locked => ProbeIssue.locked,
          AgileIssue.readFailed => ProbeIssue.readFailed,
          _ => ProbeIssue.unreachable,
        },
        'agile ${why?.trace ?? '?'}',
      );
      if (why?.issue == AgileIssue.unreachable) {
        _radioVendorByKey.remove(kindKey);
        break;
      }
      if (why?.issue != AgileIssue.rejected) break;
    }
    return null;
  }

  /// تعرّف TP-Link الجاري لكلّ عنوان — فرعه وفرع Ubiquiti يتشاركانه (طلبٌ واحد).
  static final _tplinkHello = <String, Future<PharosHello?>>{};

  /// نتيجة آخر تعرّفٍ لكلّ عنوان، لنصف دقيقة. الجهاز يحفظ **آخر** nonce طلبه أيّ عميلٍ وحده (قِيس): تعرّفٌ ثانٍ والأوّل لم
  /// يدخل بعدُ يُبطل nonce الأوّل — فمن يسأل «أهو TP-Link؟» فقط (فرع Ubiquiti بين مرشّحٍ وآخر) يُجاب من هنا بلا طلب.
  static final _tplinkSeen = <String, ({bool yes, DateTime at})>{};
  static const _tplinkSeenFor = Duration(seconds: 30);

  static ({bool yes, DateTime at})? _tplinkRecent(String ip) {
    final seen = _tplinkSeen[_rk(ip)];
    return seen != null && DateTime.now().difference(seen.at) < _tplinkSeenFor ? seen : null;
  }

  /// تعرّفٌ جديد (بـnonce دخوله). null بلا طلبٍ حين عُرف للتوّ أنّ العنوان ليس TP-Link.
  static Future<PharosHello?> _helloTplink(String ip) {
    final k = _rk(ip);
    final running = _tplinkHello[k];
    if (running != null) return running;
    if (_tplinkRecent(ip)?.yes == false) return Future.value(null);
    final f = TplinkPharosService.hello(ip).catchError((Object _) => null);
    _tplinkHello[k] = f;
    f.then((h) => _tplinkSeen[k] = (yes: h != null, at: DateTime.now()));
    f.whenComplete(() => _tplinkHello.remove(k));
    return f;
  }

  /// أهو TP-Link؟ من آخر تعرّفٍ قريب، وإلّا تعرّفٌ واحد.
  static Future<bool> _isTplink(String ip) async =>
      _tplinkRecent(ip)?.yes ?? (await _helloTplink(ip)) != null;

  /// آخر مورّد راديو نجح لكلّ عنوان (بمفتاح كاش النوع): `ubnt` أو `tplink` — الفحص التالي يذهب إليه وحده.
  static final _radioVendorByKey = <String, String>{};

  /// جهاز المشترك اللاسلكيّ (النوع «Ubiquiti» مثبَّتاً أو معروفاً من قبل): يوبيكويتي أو TP-Link. المورّد المحفوظ وحده —
  /// يوبيكويتي كما كان حرفاً بلا أيّ طلبٍ زائد — وإلّا التعرّف أوّلاً (طلبٌ بلا دخول) ثمّ فرعٌ واحد.
  static Future<DeviceHealthSnapshot?> _probeRadio(String ip, List<DeviceCred> ubnt, List<DeviceCred> tplink,
      List<DeviceCred> tprouter, List<DeviceCred> mikrotik, String kindKey,
      {List<DeviceCred> ruijie = const [], List<DeviceCred> generic = const []}) async {
    final recipe = await _knownRecipe(kindKey);
    if (recipe != null) return _probeRecipeAny(ip, recipe, generic, kindKey);
    final known = _radioVendorByKey[kindKey];
    if (MikrotikCpeService.isVendor(known)) return _probeMikrotikAny(ip, mikrotik, kindKey);
    // نانو على https وعلى الـ80 جهازٌ آخر ⇒ https وحده (لا دخول airOS على راوتر الـ80 حين يسقط النانو)
    if (known == 'ubnt') return _ubntHttpsOnly.contains(kindKey) ? _probeUbntHttps(ip, ubnt, kindKey) : _probeUbntAny(ip, ubnt, kindKey);
    if (known == 'tplink') return _probeTplinkAny(ip, tplink, kindKey);
    if (known == 'tpclassic') return _probeTpClassicAny(ip, tplink, kindKey);
    // راوترات «كلمة السرّ وحدها» بقائمتها (كانت Agile هنا تأخذ قائمة اليوزر+الباسورد).
    if (known == 'tpagile') return _probeTpAgileAny(ip, tprouter, kindKey);
    if (known == 'tenda') return _probeTendaAny(ip, tprouter, kindKey);
    if (known == 'tendawm') return _probeTendaWmAny(ip, tprouter, kindKey);
    if (known == 'tpcgi') return _probeTpCgiAny(ip, [...tplink, ...tprouter], kindKey);
    if (known == 'tpmer') return _probeTpMerAny(ip, tprouter, kindKey);
    if (known == 'tp845') return _probeTp845Any(ip, tplink, kindKey);
    if (known == ReyeeService.vendor) return _probeReyeeAny(ip, ruijie, kindKey);
    final look = _lookRecipe(ip, CpeRecipesStore.ready()); // مع التحيّات لا بعدها — ويُسأل جوابه حين تقول كلّها «ليس أنا»
    final hello = await _helloTplink(ip);
    if (hello != null) return _probeTplinkAny(ip, tplink, kindKey, hello: hello);
    final classic = await _helloTpClassic(ip);
    if (classic != null) return _probeTpClassicAny(ip, tplink, kindKey, hello: classic);
    if (await _helloTpAgile(ip)) return _probeTpAgileAny(ip, tprouter, kindKey);
    if (await _helloTenda(ip)) return _probeTendaAny(ip, tprouter, kindKey);
    if (await _helloTendaWm(ip)) return _probeTendaWmAny(ip, tprouter, kindKey);
    if (await _helloTpCgi(ip)) return _probeTpCgiAny(ip, tplink, kindKey);
    if (await _helloTpMer(ip)) return _probeTpMerAny(ip, tprouter, kindKey);
    if (await _helloTp845(ip)) return _probeTp845Any(ip, tplink, kindKey);
    if (await _helloMikrotik(ip)) return _probeMikrotikAny(ip, mikrotik, kindKey);
    final reyee = await _helloReyee(ip);
    if (reyee != null) return _probeReyeeAny(ip, ruijie, kindKey, hello: reyee);
    final seen = await look, matched = seen?.recipe;
    if (matched != null) return _probeRecipeAny(ip, matched, generic, kindKey);
    final snap = await _probeUbntAny(ip, ubnt, kindKey);
    if (snap == null && seen != null) CpeUnknownReporter.note(seen);
    return snap;
  }

  static void _tplinkNote(String ip, ProbeIssue issue, String trace, {int? lockLeft}) =>
      _tplinkIssue[ip] = (issue: issue, lockLeft: lockLeft, at: DateTime.now(), trace: 'tplink $trace');

  /// TP-Link: تعرّفٌ بلا دخول، ثمّ مرشّحو الوكيل بالترتيب (الفائز المحفوظ أوّلاً) — دخولٌ ← قراءةٌ ← خروج لكلٍّ
  /// ([TplinkPharosService.readOnce]). لا افتراض مصنّع: الجهاز يعدّ المحاولات الغلط ويقفل صفحته عند عشر. والتالي لا
  /// يُجرَّب إلّا بعد «رفض» صريح (مشغولٌ/قافلٌ/لا يجاوب ⇒ قف).
  static Future<DeviceHealthSnapshot?> _probeTplinkAny(
      String ip, List<DeviceCred> cands, String kindKey, {PharosHello? hello}) async {
    // جلسة الكرت الحيّة قائمة ⇒ القراءة بها: لا تعرّف ولا دخول (طلبٌ واحد خفيف كلّ نبضة).
    final live = TplinkPharosService.hasLive(ip);
    final first = hello ?? (live ? null : await _helloTplink(ip));
    if (first == null && !live) {
      // لم يعد يعرّف نفسه (تبدّل الجهاز أو لا يجاوب) ⇒ الفحص التالي يبحث من جديد.
      _radioVendorByKey.remove(kindKey);
      return null;
    }
    final model = first?.model ?? '';
    PharosHello? h = first;
    _radioVendorByKey[kindKey] = 'tplink';
    if (cands.isEmpty) {
      _tplinkNote(ip, ProbeIssue.needsCredentials, 'no-creds $model');
      return null;
    }
    final list = _winnerFirst(cands, _tplinkWinner[kindKey]);
    for (var i = 0; i < list.length; i++) {
      UbiquitiStatus? status;
      try {
        status = await TplinkPharosService.readOnce(ip, list[i].username, list[i].password, hello: h);
      } catch (_) {
        // خطأٌ غير متوقَّع في القراءة لا يُسقط الفحص كلّه (الكرت ينتظر جوابه): «ما يجاوب» ونقف.
        _tplinkNote(ip, ProbeIssue.unreachable, '$model error');
        break;
      }
      if (status != null) {
        _tplinkWinner[kindKey] = list[i];
        return DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: ip, ubnt: status);
      }
      final why = TplinkPharosService.lastIssue(ip);
      _tplinkNote(
        ip,
        switch (why?.issue) {
          PharosLoginIssue.rejected => ProbeIssue.loginRejected,
          PharosLoginIssue.busy => ProbeIssue.busy,
          PharosLoginIssue.locked => ProbeIssue.locked,
          PharosLoginIssue.tooManyFails => ProbeIssue.tooManyFails,
          PharosLoginIssue.needsSetup => ProbeIssue.needsSetup,
          PharosLoginIssue.readFailed => ProbeIssue.readFailed,
          _ => ProbeIssue.unreachable,
        },
        '$model ${why?.issue.name ?? '?'} ${why?.trace ?? ''}',
        lockLeft: why?.lockLeft,
      );
      if (why?.issue != PharosLoginIssue.rejected || i == list.length - 1) break;
      // رفضٌ ⇒ الاعتماد التالي بتعرّفٍ جديد: الـnonce استُهلك، وعدّاد الفشل زاد فيُعاد فحص حدّه.
      h = await _helloTplink(ip);
      if (h == null) break;
    }
    return null;
  }

  /// تعرّف ZTE الجاري لكلّ عنوان — فرع الـONT وفرع Ubiquiti يتشاركانه (طلبٌ واحد).
  static final _zteDetecting = <String, Future<bool>>{};

  static Future<bool> _isZte(String ip) {
    final k = _rk(ip);
    final running = _zteDetecting[k];
    if (running != null) return running;
    final f = ZteOntService.detect(ip);
    _zteDetecting[k] = f;
    f.whenComplete(() => _zteDetecting.remove(k));
    return f;
  }

  /// اعتمادات الفحص: ما ضبطه الوكيل لهذا المشترك أوّلاً، ثمّ افتراضات المدير، ثمّ افتراض المصنّع.
  ///
  /// 🐛 ٢٧ أكتوبر (المالك على ZTE MH80: «خليت يوزر وباسورد وميجلب شي»): كانت اعتمادات المشترك تُهمل ما بقي النوع
  /// «تلقائي» — لا تُستعمل إلّا إن اختار «ONT» أو «UBNT» صراحةً — فيُجرَّب الافتراض ويُرفض. الآن «تلقائي» يستعملها للنوعين:
  /// كلّ فرعٍ لا يدخل إلّا على واجهته (ZTE بعد التعرّف، وهواوي عند صفحة رمزه، وUBNT على airOS).
  /// [ontSet]: يوزر الـONT من الوكيل (للمشترك أو افتراضات المدير) لا افتراض مصنّع هواوي — ZTE لا يُجرَّب عليه افتراضٌ من
  /// عندنا (كلّ رفضٍ يقرّب قفله، وكلمة سرّه على ظهر كلّ جهاز).
  @visibleForTesting
  static ({String ontUser, String ontPass, String ubntUser, String ubntPass, bool ontSet}) credsFor(
    DeviceConfig? cfg,
    AdminDeviceDefaults defaults,
  ) {
    final kind = cfg?.deviceType;
    final ownForOnt = kind == null || kind == DeviceKind.ont;
    final ownForUbnt = kind == null || kind == DeviceKind.ubiquiti;
    final user = cfg?.username?.trim() ?? '';
    final pass = cfg?.password ?? '';
    String pick(bool own, String mine, String? admin, String factory) =>
        own && mine.isNotEmpty ? mine : (admin?.isNotEmpty == true ? admin! : factory);
    return (
      ontUser: pick(ownForOnt, user, defaults.ontUsername, _kOntUser),
      ontPass: pick(ownForOnt, pass, defaults.ontPassword, _kOntPass),
      ubntUser: pick(ownForUbnt, user, defaults.ubntUsername, _kUbntUser),
      ubntPass: pick(ownForUbnt, pass, defaults.ubntPassword, _kUbntPass),
      ontSet: (ownForOnt && user.isNotEmpty) || defaults.ontUsername?.isNotEmpty == true,
    );
  }

  /// ⑦ (٢٩ أكتوبر — المالك: «مرات عدهم أكثر من يوزر وباسورد موحّد»): مرشّحو الاعتماد لكلّ نوع بالترتيب. اعتماد
  /// المشترك ⇒ هو وحده (ضبطه الوكيل لهذا الجهاز)؛ وإلّا الخانة الأولى للمدير ثمّ إضافيّاه بلا تكرار. والخانة الأولى
  /// فارغة ⇒ افتراض المصنّع **آخراً** — هواوي وUBNT يجرّبانه كما كانا (لا يتوقّف جهازٌ يعمل به لأنّ الوكيل أضاف
  /// إضافيّاً)، و[ontFactory] يدلّ عليه فيُجرَّب بلا ontSet: جهاز ZTE لا يدخل به أبداً (افتراضٌ من عندنا يقرّب قفله).
  ///
  /// [tplink] (١٠ نوفمبر): اعتماد المشترك وحده، وإلّا خانة المدير الأولى ثمّ إضافيّاه — **بلا افتراض مصنّع أبداً**: جهاز
  /// TP-Link يعدّ المحاولات الغلط من كلّ الهواتف ويقفل صفحته عند عشر.
  ///
  /// [mikrotik] (١٦ نوفمبر): اعتماد المشترك وحده، وإلّا خانة المدير الأولى ثمّ إضافيّاه — **بلا افتراض مصنّع** (قواعد الحظر بميكروتك
  /// تعدّ الدخول الغلط). كلمة سرٍّ فارغة لاعتمادٍ بيوزر تُرسل فارغة (admin بلا كلمة سرّ).
  @visibleForTesting
  static ({
    List<DeviceCred> ont,
    List<DeviceCred> ubnt,
    DeviceCred? ontFactory,
    List<DeviceCred> tplink,
    List<DeviceCred> tprouter,
    List<DeviceCred> mikrotik,
    List<DeviceCred> ruijie,
    List<DeviceCred> generic,
  }) candidatesFor(
    DeviceConfig? cfg,
    AdminDeviceDefaults defaults,
  ) {
    final c = credsFor(cfg, defaults);
    final kind = cfg?.deviceType;
    final user = cfg?.username?.trim() ?? '';
    final ontOwn = (kind == null || kind == DeviceKind.ont) && user.isNotEmpty;
    final ubntOwn = (kind == null || kind == DeviceKind.ubiquiti) && user.isNotEmpty;
    // [first] = اختيار credsFor نفسه: اعتماد المشترك، وإلّا الخانة الأولى للمدير، وإلّا افتراض المصنّع.
    ({List<DeviceCred> list, DeviceCred? factory}) chain(DeviceCred first,
        {required bool own, required bool adminSet, required List<DeviceCred> extra}) {
      if (own) return (list: [first], factory: null);
      final out = <DeviceCred>[if (adminSet) first];
      for (final e in extra) {
        if (!out.contains(e)) out.add(e);
      }
      if (!adminSet && !out.contains(first)) {
        out.add(first);
        return (list: out, factory: first);
      }
      return (list: out, factory: null);
    }

    final ont = chain(DeviceCred(c.ontUser, c.ontPass),
        own: ontOwn, adminSet: defaults.ontUsername?.isNotEmpty == true, extra: defaults.ontExtra);
    final ubnt = chain(DeviceCred(c.ubntUser, c.ubntPass),
        own: ubntOwn, adminSet: defaults.ubntUsername?.isNotEmpty == true, extra: defaults.ubntExtra);
    final tplink = <DeviceCred>[];
    if (ubntOwn) {
      tplink.add(DeviceCred(user, cfg?.password ?? ''));
    } else {
      final first = defaults.tplinkUsername?.trim() ?? '';
      if (first.isNotEmpty) tplink.add(DeviceCred(first, defaults.tplinkPassword ?? ''));
      for (final e in defaults.tplinkExtra) {
        if (!tplink.contains(e)) tplink.add(e);
      }
    }
    // راوتر TP-Link الحديث (Agile): كلمات سرٍّ فقط، يوزرٌ فارغٌ دائماً (يوزرٌ غير فارغٍ يفسد هاش الدخول). اعتماد المشترك أوّلاً
    // (إن كان من عائلة الراديو)، ثمّ كلمات سرّ المدير المخصّصة، ثمّ باسوردات قائمة TP-Link العاديّة احتياطاً (لو أُدخلت هناك قبل الفصل).
    final tprouter = <DeviceCred>[];
    void addRouterPass(String p) {
      if (p.isEmpty || tprouter.any((e) => e.password == p)) return;
      tprouter.add(DeviceCred('', p));
    }

    // راوترات «كلمة السرّ وحدها» (Agile، Tenda): كلمة سرّ المشترك تكفي بلا يوزر (١٢ نوفمبر — المالك حفظ لمشتركَي Tenda كلمة سرٍّ
    // وحدها، وكانت تُهمَل لأنّ «اعتماد المشترك» كان مشروطاً باليوزر).
    final subPass = cfg?.password ?? '';
    if ((kind == null || kind == DeviceKind.ubiquiti) && subPass.isNotEmpty) addRouterPass(subPass);
    addRouterPass(defaults.tprouterPassword ?? '');
    for (final p in defaults.tprouterExtra) {
      addRouterPass(p);
    }
    addRouterPass(defaults.tplinkPassword ?? '');
    for (final e in defaults.tplinkExtra) {
      addRouterPass(e.password);
    }
    final mikrotik = <DeviceCred>[];
    if (ubntOwn) {
      mikrotik.add(DeviceCred(user, cfg?.password ?? ''));
    } else {
      final first = defaults.mikrotikUsername?.trim() ?? '';
      if (first.isNotEmpty) mikrotik.add(DeviceCred(first, defaults.mikrotikPassword ?? ''));
      for (final e in defaults.mikrotikExtra) {
        if (!mikrotik.contains(e)) mikrotik.add(e);
      }
    }
    // راوتر Ruijie Reyee (٢١ ديسمبر — المالك: «الجهاز يقره من الادخالات مال اجهزه نضيف قسم الروجي»): كلمة سرّ المشترك أوّلاً، ثمّ قسم
    // «Ruijie» في «بيانات الدخول»؛ والقسم فارغ (أو خادمٌ لا يحفظه بعد) ⇒ قائمة «راوتر — كلمة مرور فقط» كما كان قبله — لا تخمين، وكلّ
    // كلمةٍ مرفوضة تُحفظ فلا تُعاد (الجهاز يقفل الدخول ١٠ دقائق عند العاشرة).
    final ruijie = <DeviceCred>[];
    void addRuijie(String p) {
      if (p.isEmpty || ruijie.any((e) => e.password == p)) return;
      ruijie.add(DeviceCred('', p));
    }

    if ((kind == null || kind == DeviceKind.ubiquiti) && subPass.isNotEmpty) addRuijie(subPass);
    final ruijieSection = [defaults.ruijiePassword ?? '', ...defaults.ruijieExtra].where((p) => p.isNotEmpty).toList();
    if (ruijieSection.isNotEmpty) {
      ruijieSection.forEach(addRuijie);
    } else {
      for (final e in tprouter) {
        addRuijie(e.password);
      }
    }
    // «الكاشف» (٢٦ ديسمبر): اعتماد «راوترات أخرى» (يوزر + باسورد) تجرّبه الوصفات على نوعٍ لا قارئ مدمج له — اعتماد المشترك أوّلاً
    // (يوزر+باسورد وكلمة سرٍّ وحدها)، ثمّ قسم «راوترات أخرى» بالإعدادات. الوصفة تأخذ منه ما تحتاج (كلمة سرٍّ وحدها تُهمل اليوزر).
    final generic = <DeviceCred>[];
    void addGeneric(DeviceCred e) {
      if (!generic.contains(e)) generic.add(e);
    }

    if (kind == null || kind == DeviceKind.ubiquiti) {
      // يوزر+باسورد المشترك (الوصفة بلا يوزر تُهمله فيكفيها الباسورد منه)، أو كلمة سرٍّ وحدها إن لم يُكتب يوزر.
      if (user.isNotEmpty) {
        addGeneric(DeviceCred(user, cfg?.password ?? ''));
      } else if (subPass.isNotEmpty) {
        addGeneric(DeviceCred('', subPass));
      }
    }
    final gFirst = defaults.genericUsername?.trim() ?? '';
    if (gFirst.isNotEmpty || (defaults.genericPassword ?? '').isNotEmpty) {
      addGeneric(DeviceCred(gFirst, defaults.genericPassword ?? ''));
    }
    for (final e in defaults.genericExtra) {
      addGeneric(e);
    }
    return (
      ont: ont.list,
      ubnt: ubnt.list,
      ontFactory: ont.factory,
      tplink: tplink,
      tprouter: tprouter,
      mikrotik: mikrotik,
      ruijie: ruijie,
      generic: generic,
    );
  }

  /// ⑦: الاعتماد الذي دخل على كلّ عنوان (بمفتاح كاش النوع) — الفحص التالي يبدأ به، وجلسة الترافيك وإعادة التشغيل
  /// تستعملانه ([resolveOntCreds]/[resolveUbntCreds]).
  static final _ontWinner = <String, DeviceCred>{};
  static final _ubntWinner = <String, DeviceCred>{};
  static final _tplinkWinner = <String, DeviceCred>{};

  static List<DeviceCred> _winnerFirst(List<DeviceCred> c, DeviceCred? w) =>
      (w == null || !c.contains(w)) ? c : [w, ...c.where((x) => x != w)];

  /// ⑦: يجرّب مرشّحي ONT بالترتيب (الفائز المحفوظ أوّلاً)، ويقف حين لا يكون الاعتماد هو السبب ([_nextCredWorth]).
  /// [factory] افتراض المصنّع إن كان بالقائمة: يُجرَّب بلا ontSet ⇒ ZTE يردّ «يحتاج اعتمادات» بلا أيّ محاولة دخول.
  static Future<DeviceHealthSnapshot?> _probeOntAny(
      String ip, List<DeviceCred> cands, String kindKey,
      {DeviceCred? factory, bool unlessTplink = false}) async {
    final list = _winnerFirst(cands, _ontWinner[kindKey]);
    for (var i = 0; i < list.length; i++) {
      final started = DateTime.now();
      final snap = await _probeOnt(ip, list[i].username, list[i].password, kindKey,
          ontSet: list[i] != factory, unlessTplink: unlessTplink);
      if (snap != null) {
        _ontWinner[kindKey] = list[i];
        return snap;
      }
      if (i == list.length - 1 || !await _nextCredWorth(ip, started, nextIsFactory: list[i + 1] == factory)) break;
    }
    return null;
  }

  /// عناوين (بمفتاح كاش النوع) نانوها على https وعلى الـ80 جهازٌ آخر ⇒ دخول airOS عليها بـhttps وحده دائماً.
  static final _ubntHttpsOnly = <String>{};

  /// تعرّف airOS على https الجاري/الحديث لكلّ عنوان (طلبٌ واحد بلا دخول).
  static final _airOsSeen = <String, ({bool yes, DateTime at})>{};
  static final _airOsRunning = <String, Future<bool>>{};

  /// يُحقن في الاختبار (عنوان الاختبار المحلّيّ يحمل منفذاً دائماً).
  @visibleForTesting
  static Future<bool> Function(String ip)? debugAirOsHttps;

  /// قراءة النانو على https — تُحقن في الاختبار (لا خادم airOS وهميّ بـTLS).
  @visibleForTesting
  static Future<DeviceHealthSnapshot?> Function(String ip)? debugProbeUbntHttps;

  /// عنوان https للنانو — يُحقن في الاختبار.
  @visibleForTesting
  static String Function(String ip) ubntHttpsHost = (ip) => '$ip:443';

  /// يُنادى عند بدء محاولة دخول هواوي فعليّاً — للتحقّق في الاختبار أنّ موجة النوع الأولى لا تطرق راوتر TP-Link بدخول هواوي.
  @visibleForTesting
  static void Function(String ip)? debugOnHuaweiProbe;

  static bool _hasPort(String address) => RegExp(r':\d{1,5}$').hasMatch(address.trim());

  /// هل على https العنوان واجهة airOS؟ لعنوانٍ بلا منفذٍ صريح وحده (المنفذ الصريح يحدّد جهازه). نصف دقيقة ذاكرة.
  static Future<bool> _airOsHttps(String ip) {
    final dbg = debugAirOsHttps;
    if (dbg != null) return dbg(ip);
    if (_hasPort(ip)) return Future.value(false);
    final k = _rk(ip);
    final seen = _airOsSeen[k];
    if (seen != null && DateTime.now().difference(seen.at) < _tplinkSeenFor) return Future.value(seen.yes);
    final running = _airOsRunning[k];
    if (running != null) return running;
    final f = UbiquitiService.looksAirOsHttps(ip).then((yes) {
      _airOsSeen[k] = (yes: yes, at: DateTime.now());
      return yes;
    });
    _airOsRunning[k] = f;
    // 🐛 ١٦ نوفمبر: كان `.whenComplete(() => _airOsRunning.remove(ip))` مسلسلاً في [f] نفسه — `remove` يُرجع [f]، و`whenComplete`
    // ينتظر ما يُرجعه ⇒ [f] ينتظر نفسه فلا يكتمل أبداً. فكلّ أوّل فحصٍ لراوتر (TP-Link بعائلاته · Tenda · WR840 · ميكروتك) يعلق في
    // [viaRouter] حتى سقف الفحص ⇒ «تعذّرت قراءته»، وينجح الثاني خلال ٣٠ث من ذاكرة [_airOsSeen] وحدها (منذ 4c9357b9، إصدار 181).
    // الحذف سطرٌ منفصل يُهمَل ناتجه، والجسم لا يُرجع شيئاً.
    f.whenComplete(() {
      _airOsRunning.remove(k);
    });
    return f;
  }

  /// النانو على https العنوان وحده (على الـ80 جهازٌ آخر) — اللقطة بعنوان المشترك نفسه، والعنوان يُحفظ «https وحده».
  static Future<DeviceHealthSnapshot?> _probeUbntHttps(String ip, List<DeviceCred> cands, String kindKey) async {
    final dbg = debugProbeUbntHttps;
    final snap = dbg != null ? await dbg(ip) : await _probeUbntAny(ubntHttpsHost(ip), cands, kindKey);
    if (snap == null) return null;
    _ubntHttpsOnly.add(kindKey);
    return DeviceHealthSnapshot(kind: snap.kind, ip: ip, ubnt: snap.ubnt);
  }

  /// ⑦: مثل [_probeOntAny] لـUbiquiti.
  static Future<DeviceHealthSnapshot?> _probeUbntAny(
      String ip, List<DeviceCred> cands, String kindKey, {bool unlessOther = false}) async {
    final list = _winnerFirst(cands, _ubntWinner[kindKey]);
    for (var i = 0; i < list.length; i++) {
      final started = DateTime.now();
      final snap = await _probeUbnt(ip, list[i].username, list[i].password, unlessOther: unlessOther);
      if (snap != null) {
        _ubntWinner[kindKey] = list[i];
        return snap;
      }
      if (i == list.length - 1 || !await _nextCredWorth(ip, started)) break;
    }
    return null;
  }

  /// يستحقّ الاعتمادُ التالي المحاولة؟ ZTE سجّل سببه في هذه الجولة ⇒ «مرفوض» وحده، ولا يُنتقل منه إلى افتراض المصنّع
  /// ([nextIsFactory]) — فيبقى سبب الكرت «رفض اليوزر أو الباسورد» لا «يحتاج اعتمادات» (قفلٌ/مشغولٌ/لا يجاوب ⇒ قف، فلا
  /// يُطرَق جهازٌ يقترب من قفله)؛ هواوي وUBNT لا يقولان سببهما ⇒ التالي فقط إن كان الجهاز واصلاً (بنگ) — فلا ينتظر
  /// جهازٌ مطفأ مهلةً لكلّ اعتماد.
  static Future<bool> _nextCredWorth(String ip, DateTime started, {bool nextIsFactory = false}) async {
    final z = _zteIssue[ip];
    if (z != null && !z.at.isBefore(started)) return z.issue == ProbeIssue.loginRejected && !nextIsFactory;
    return (await reachable(fallbackIp: ip)) == true;
  }

  /// آخر مورّد ONT نجح لكلّ عنوان (بمفتاح كاش النوع) — الفحص التالي يذهب إليه وحده.
  static final _ontVendorByKey = <String, String>{};

  /// ONT: هواوي (الأصل) أو ZTE (ZXIC MH80، ٢٥ أكتوبر). أوّل مرّة الاثنان معاً والأسبق نجاحاً — فرع ZTE لا يدخل إلّا على
  /// واجهة ZTE ([ZteOntService.detect])، وهواوي على جهاز ZTE يقف عند صفحة رمزه (لا محاولة دخول)؛ فلا محاولةٌ خاطئة تقفل
  /// جهازاً. بعدها المورّد المحفوظ وحده، ويُنسى إن فشل (جهازٌ تبدّل).
  /// هل العنوان من عائلات راوترات TP-Link (أيّ تعرّفٍ بلا دخول: كلاسيكيّ/Agile/Tenda/CGI/MER/Pharos)؟ الطلبات مخبّأةٌ
  /// بكاش «رأيته» ٣٠ث، فلا تكلفة شبكةٍ مكرّرة حين تُستدعى داخل الموجة مع تعرّفات الراوتر نفسها.
  static Future<bool> _anyTpRouter(String ip) async {
    // وميكروتك (١٦ نوفمبر): لا دخول هواوي على RouterOS — صفحةٌ ليست له وضجيجٌ في سجلّه.
    final r = await Future.wait([
      _isTplink(ip),
      _isTpClassic(ip),
      _isTpAgile(ip),
      _isTenda(ip),
      _isTendaWm(ip),
      _isTpCgi(ip),
      _isTpMer(ip),
      _isTp845(ip),
      _isMikrotik(ip),
      _isReyee(ip),
    ]);
    return r.contains(true);
  }

  static Future<DeviceHealthSnapshot?> _probeOnt(
      String ip, String user, String pass, String kindKey,
      {bool ontSet = true, bool unlessTplink = false}) async {
    final known = _ontVendorByKey[kindKey];
    if (known != null) {
      final snap = known == 'zte'
          ? await _probeZte(ip, user, pass, ontSet: ontSet)
          : await _probeHuawei(ip, user, pass);
      if (snap == null) _ontVendorByKey.remove(kindKey);
      return snap;
    }
    // التعرّف أوّلاً (صفحةٌ بلا دخول) ثمّ فرعٌ واحد: هواوي لا يطرق جهاز ZTE بطلباته وهو يدخل، ولا العكس.
    _zteMark(ip, 'detect');
    final zte = _isZte(ip);
    // أوّل مرّة (موجة النوع): دخول هواوي لا يُرسَل على راوتر TP-Link — تماماً كبوّابة [_probeUbnt] لـairOS. هذا يمنع
    // إغراق راوترٍ ضعيفٍ بطلب دخولٍ ليس له فيتعذّر قراءته أوّل مرّة. حين يكون النوع معروفاً ONT (تثبيت المدير أو كاش
    // النوع) لا بوّابة — نثق بأنّه ONT ولا ندع تعرّف راوترٍ خاطئاً يحجب قراءته.
    Future<DeviceHealthSnapshot?> huawei() async {
      if (await zte) return null;
      if (unlessTplink && await _anyTpRouter(ip)) return null;
      return _probeHuawei(ip, user, pass);
    }
    Future<DeviceHealthSnapshot?> zteBranch() async =>
        await zte ? _probeZte(ip, user, pass, detected: true, ontSet: ontSet) : null;
    final snap = await _firstNonNull<DeviceHealthSnapshot>([huawei(), zteBranch()]);
    if (snap != null) _ontVendorByKey[kindKey] = snap.ont?.vendor ?? 'huawei';
    return snap;
  }

  /// ZTE: تعرّفٌ بلا دخول، ثمّ دخولٌ باعتمادات الوكيل وحدها (المرفوضة لا تُعاد)، والضوء، والخروج — الواجهة
  /// قد ترفض دخولاً ثانياً وجلسةٌ مفتوحة، فلا تبقى جلسة الفحص تزاحم جلسة الترافيك. سبب الفشل يُسجَّل للكرت.
  static Future<DeviceHealthSnapshot?> _probeZte(
      String ip, String user, String pass, {bool detected = false, bool ontSet = true}) async {
    if (!detected) {
      _zteMark(ip, 'detect');
      if (!await _isZte(ip)) return null;
    }
    if (!ontSet) {
      _zteIssue[ip] = (issue: ProbeIssue.needsCredentials, lockLeft: null, at: DateTime.now(), trace: 'zte no-creds');
      return null;
    }
    _zteMark(ip, 'login');
    final session = await ZteOntService.loginConfigured(ip, user, pass);
    if (session == null) {
      final z = ZteOntService.lastIssue(ip);
      _zteIssue[ip] = (
        issue: switch (z?.issue) {
          ZteLoginIssue.rejected => ProbeIssue.loginRejected,
          ZteLoginIssue.busy => ProbeIssue.busy,
          ZteLoginIssue.locked => ProbeIssue.locked,
          ZteLoginIssue.unknownForm => ProbeIssue.unknownLogin,
          _ => ProbeIssue.unreachable,
        },
        lockLeft: z?.lockLeft,
        at: DateTime.now(),
        trace: 'zte login ${z?.issue.name ?? '?'} ${z?.trace ?? ''}',
      );
      return null;
    }
    try {
      _zteMark(ip, 'read');
      final optical = await ZteOntService.fetchOptical(session);
      _zteMark(ip, 'readDone');
      if (optical == null) {
        final info = ZteOntService.lastPageInfo(session);
        _zteIssue[ip] = (
          issue: ZteOntService.lastReadUnknown(session) ? ProbeIssue.unknownFormat : ProbeIssue.readFailed,
          lockLeft: null,
          at: DateTime.now(),
          trace: 'zte read ${ZteOntService.lastPageTrace(session) ?? 'no-rx'}${info == null ? '' : ' | $info'}',
        );
        return null;
      }
      return DeviceHealthSnapshot(kind: DeviceKind.ont, ip: ip, ont: optical.withReboot(ZteOntService.canReboot(session)));
    } finally {
      await ZteOntService.logout(session);
    }
  }

  static Future<DeviceHealthSnapshot?> _probeHuawei(
      String ip, String user, String pass) async {
    debugOnHuaweiProbe?.call(ip);
    // ⚠️ ميزانيّةٌ تساوي سقف الفحص: المستدعي يتخلّى عنّا عند
    //    `_probeCap`، و`.timeout` لا يُلغي عملنا. فبلا هذه الميزانيّة
    //    نُكمل ثلاث محاولاتٍ أُخَر (٤٥ ثانية) لا يقرأ نتيجتها أحد —
    //    سلاسل يتيمة تتراكم وتضغط المقابس، فيُفشل الضغطُ جهازاً حيّاً
    //    بطيئاً ويُعلَن ميّتاً.
    final session =
        await HuaweiOntService.login(ip, user, pass, budget: _probeCap);
    if (session == null) return null;
    final optical = await HuaweiOntService.fetchOptical(session);
    if (optical == null) return null;
    return DeviceHealthSnapshot(kind: DeviceKind.ont, ip: ip, ont: optical);
  }

  /// بيانات دخول Ubiquiti لجهاز مشترك + عنوانه الفعّال.
  ///
  /// حلّ الاعتمادات يعيش هنا لا في الواجهة: نفس ترتيب أفضليّة الفحص
  /// (تجاوز المشترك ← افتراضات المدير ← ubnt/ubnt)، فلا يتفرّع منطقان
  /// يختلفان بصمت فيعمل الفحص ويفشل القياس على الجهاز نفسه.
  /// عنوان SSH لجهازٍ عنوانه قد يحمل منفذ الويب («IP:443» خلف بورت فورورد): الآيبي وحده — SSH على 22 لا على منفذ الويب.
  /// 🐛 ١٤ نوفمبر (صورة المالك: عنوانٌ مثبّت `…:443`، الإشارة تُقرأ والترافيك «تعذّرت قراءة الترافيك»): كان العنوان بمنفذه يُعطى
  /// لـSSH كما هو فلا يتّصل أبداً — والمنفذ 22 مفتوحٌ للنانو نفسه (dropbear).
  static String sshHost(String address) {
    final a = address.trim();
    final m = RegExp(r'^(\d{1,3}(?:\.\d{1,3}){3}):\d{1,5}$').firstMatch(a);
    return m == null ? a : m.group(1)!;
  }

  static Future<({String ip, String user, String pass})?> resolveUbntCreds({
    int slot = 1,
    required String fallbackIp,
    String? subscriberUsername,
    String? company,
  }) async {
    final ip = fallbackIp.trim();
    DeviceConfig? cfg;
    String effectiveIp = ip;
    if (subscriberUsername != null && subscriberUsername.isNotEmpty) {
      cfg = await DeviceConfigApi.fetchConfig(subscriberUsername, company: company);
    }
    // «الجهاز الثاني» (slot 2) أو «:منفذ» على آيبي الجلسة — العنوان والإعداد الفعليّان
    final slotTarget = _slotTarget(ip, cfg, slot);
    effectiveIp = slotTarget.ip;
    cfg = slotTarget.cfg;
    if (effectiveIp.isEmpty) return null;
    // ⑦: الاعتماد الذي دخل به الفحص على هذا العنوان — الترافيك وإعادة التشغيل بالاعتماد العامل نفسه.
    final won = _ubntWinner[_k(company, effectiveIp)];
    if (won != null) return (ip: effectiveIp, user: won.username, pass: won.password);
    final defaults = await _loadAdminDefaults(company);
    final overrides = (cfg?.username?.isNotEmpty ?? false) ||
        (cfg?.password?.isNotEmpty ?? false);
    final user = overrides && (cfg?.username?.isNotEmpty ?? false)
        ? cfg!.username!
        : (defaults.ubntUsername?.isNotEmpty == true
            ? defaults.ubntUsername!
            : _kUbntUser);
    final pass = overrides && (cfg?.password?.isNotEmpty ?? false)
        ? cfg!.password!
        : (defaults.ubntPassword?.isNotEmpty == true
            ? defaults.ubntPassword!
            : _kUbntPass);
    return (ip: effectiveIp, user: user, pass: pass);
  }

  /// بيانات دخول TP-Link لجهاز مشترك + عنوانه الفعّال — لجلسة الكرت الحيّة: الاعتماد الذي دخل به الفحص على هذا العنوان،
  /// وإلّا أوّل مرشّحي الوكيل ([candidatesFor])؛ null حين لا اعتماد له (لا افتراض من عندنا).
  static Future<({String ip, String user, String pass})?> resolveTplinkCreds({
    int slot = 1,
    required String fallbackIp,
    String? subscriberUsername,
    String? company,
  }) async {
    final ip = fallbackIp.trim();
    DeviceConfig? cfg;
    String effectiveIp = ip;
    if (subscriberUsername != null && subscriberUsername.isNotEmpty) {
      cfg = await DeviceConfigApi.fetchConfig(subscriberUsername, company: company);
    }
    // «الجهاز الثاني» (slot 2) أو «:منفذ» على آيبي الجلسة — العنوان والإعداد الفعليّان
    final slotTarget = _slotTarget(ip, cfg, slot);
    effectiveIp = slotTarget.ip;
    cfg = slotTarget.cfg;
    if (effectiveIp.isEmpty) return null;
    final key = _k(company, effectiveIp);
    // ميكروتك (١٦ نوفمبر): فائزه وقائمته — النبضة الحيّة للنانو والراوتر تمرّ من هنا ([RouterOps.openLive]).
    final vendorNow = _radioVendorByKey[key] ?? _snapCache[key]?.snap?.ubnt?.vendor;
    if (MikrotikCpeService.isVendor(vendorNow)) {
      final mw = _mikrotikWinner[key];
      if (mw != null) return (ip: effectiveIp, user: mw.username, pass: mw.password);
      final mc = candidatesFor(cfg, await _loadAdminDefaults(company)).mikrotik;
      if (mc.isEmpty) return null;
      return (ip: effectiveIp, user: mc.first.username, pass: mc.first.password);
    }
    final won = _tplinkWinner[key];
    if (won != null) return (ip: effectiveIp, user: won.username, pass: won.password);
    // 🐛 ١٢ نوفمبر: بلا فائزٍ في هذا التشغيل (فتحٌ من الكاش قبل أن يكمل الفحص) كان الاحتياط قائمة TP-Link (يوزر وباسورد) دائماً —
    // وراوترات كلمة السرّ وحدها (Tenda · C64/C80 · AX53) قائمتها «راوتر»، فالنبضة والواي فاي يقولان «لا كلمة سرّ» حتى فحصٍ جديد.
    final c = candidatesFor(cfg, await _loadAdminDefaults(company));
    final cands = switch (_radioVendorByKey[key] ?? _snapCache[key]?.snap?.ubnt?.vendor) {
      'tenda' || 'tendawm' || 'tpmer' || 'tpagile' => c.tprouter,
      ReyeeService.vendor => c.ruijie,
      UbiquitiStatus.recipeVendor => const <DeviceCred>[], // لا جلسة حيّة ولا أمر له — ولا كلمةٌ كُتبت لغيره
      _ => c.tplink,
    };
    if (cands.isEmpty) return null;
    return (ip: effectiveIp, user: cands.first.username, pass: cands.first.password);
  }

  /// بيانات دخول ONT لجهاز مشترك + عنوانه الفعّال — بنفس ترتيب
  /// أفضليّة [resolveUbntCreds] حرفاً بحرف، كي لا يعمل الفحص ويفشل
  /// أمرُ إعادة التشغيل على الجهاز نفسه.
  static Future<({String ip, String user, String pass})?> resolveOntCreds({
    int slot = 1,
    required String fallbackIp,
    String? subscriberUsername,
    String? company,
  }) async {
    final ip = fallbackIp.trim();
    DeviceConfig? cfg;
    String effectiveIp = ip;
    if (subscriberUsername != null && subscriberUsername.isNotEmpty) {
      cfg = await DeviceConfigApi.fetchConfig(subscriberUsername, company: company);
    }
    // «الجهاز الثاني» (slot 2) أو «:منفذ» على آيبي الجلسة — العنوان والإعداد الفعليّان
    final slotTarget = _slotTarget(ip, cfg, slot);
    effectiveIp = slotTarget.ip;
    cfg = slotTarget.cfg;
    if (effectiveIp.isEmpty) return null;
    // ⑦: الاعتماد الذي دخل به الفحص على هذا العنوان (انظر [resolveUbntCreds]).
    final won = _ontWinner[_k(company, effectiveIp)];
    if (won != null) return (ip: effectiveIp, user: won.username, pass: won.password);
    final defaults = await _loadAdminDefaults(company);
    final overrides = (cfg?.username?.isNotEmpty ?? false) ||
        (cfg?.password?.isNotEmpty ?? false);
    final user = overrides && (cfg?.username?.isNotEmpty ?? false)
        ? cfg!.username!
        : (defaults.ontUsername?.isNotEmpty == true
            ? defaults.ontUsername!
            : _kOntUser);
    final pass = overrides && (cfg?.password?.isNotEmpty ?? false)
        ? cfg!.password!
        : (defaults.ontPassword?.isNotEmpty == true
            ? defaults.ontPassword!
            : _kOntPass);
    return (ip: effectiveIp, user: user, pass: pass);
  }

  // ── بيانات الدخول لصفحة الجهاز داخل التطبيق (٨ ديسمبر ٢٠٢٦ — المالك: «اي سوي تعبئة الدخول من الاعتمادات المحفوظة») ──

  /// عائلة دخول العنوان من ذاكرة الفحص: `ont` · `ubnt` · `tplink` (يوزر + كلمة مرور) · `tprouter` (كلمة مرور فقط: Archer
  /// الحديث، Tenda، MER) · `mikrotik` · `generic` (وصفةٌ من الخادم — «راوترات أخرى») — null: لم يتعرّف عليه الفحص بعد.
  static String? _webFamilyOf(String key) {
    if (_recipeIdByKey.containsKey(key)) return 'generic';
    final v = _radioVendorByKey[key] ?? _snapCache[key]?.snap?.ubnt?.vendor;
    if (v != null) {
      if (MikrotikCpeService.isVendor(v)) return 'mikrotik';
      if (v == 'ubnt') return 'ubnt';
      if (v == 'tenda' || v == 'tendawm' || v == 'tpagile' || v == 'tpmer') return 'tprouter';
      if (v == ReyeeService.vendor) return 'ruijie';
      if (v.startsWith('tp')) return 'tplink';
    }
    return switch (_kindByIp[key]) {
      DeviceKind.ont => 'ont',
      DeviceKind.ubiquiti => 'ubnt',
      _ => null,
    };
  }

  /// مضيف العنوان بلا منفذٍ ولا قوسين، بحروفٍ صغيرة — «192.168.1.1:443» و«192.168.1.1» جهازان قد يختلفان، لكنّ المضيف واحد.
  static String _hostOfAddr(String a) {
    final s = a.trim().toLowerCase();
    final v6 = RegExp(r'^\[([^\]]+)\](?::\d{1,5})?$').firstMatch(s);
    if (v6 != null) return v6.group(1)!;
    final port = RegExp(r'^([^:]+):\d{1,5}$').firstMatch(s);
    return port == null ? s : port.group(1)!;
  }

  /// بيانات الدخول المعروفة لعنوان جهاز مشترك — لتعبئة صفحته داخل التطبيق. **لا اتّصال بالجهاز ولا افتراض مصنّع**: ما دخل به
  /// التطبيق عليه (الفائز)، وبيانات المشترك (إعداد جهازه)، و«بيانات الدخول» العامّة للوكيل — بترتيب [webLoginsOrder].
  /// [winnersOnly]: الفائزون وحدهم بلا نداء للخادم (عنوانٌ بلا مشترك: متّصلٌ بسكتر).
  static Future<List<({String user, String pass, String family, bool sure, bool proven})>> webLoginsFor({
    required String address,
    String? subscriberUsername,
    String? company,
    bool winnersOnly = false,
  }) async {
    final addr = address.trim();
    if (addr.isEmpty) return const [];
    final key = _k(company, addr);
    final host = _hostOfAddr(addr);
    final scoped = company != null && company.isNotEmpty;
    final winners = <({String family, DeviceCred cred, bool exact})>[];
    void scan(Map<String, DeviceCred> m, String family) {
      for (final e in m.entries) {
        final k = e.key;
        final String bare;
        if (scoped) {
          if (!k.startsWith('$company|')) continue;
          bare = k.substring(company.length + 1);
        } else {
          if (k.contains('|')) continue;
          bare = k;
        }
        if (_hostOfAddr(bare) != host) continue;
        // قائمة TP-Link تحفظ فائز راوترات «كلمة السرّ وحدها» أيضاً (يوزرٌ فارغ)
        final f = family != 'tplink' ? family : (_webFamilyOf(k) ?? (e.value.username.isEmpty ? 'tprouter' : 'tplink'));
        winners.add((family: f, cred: e.value, exact: k == key));
      }
    }

    scan(_ontWinner, 'ont');
    scan(_ubntWinner, 'ubnt');
    scan(_tplinkWinner, 'tplink');
    scan(_mikrotikWinner, 'mikrotik');
    scan(_recipeWinner, 'generic');
    final family = _webFamilyOf(key);
    if (winnersOnly) return webLoginsOrder(winners: winners, family: family);
    DeviceConfig? cfg;
    final user = subscriberUsername?.trim() ?? '';
    if (user.isNotEmpty) {
      try {
        cfg = await DeviceConfigApi.fetchConfig(user, company: company);
      } catch (_) {
        cfg = null;
      }
    }
    var defaults = AdminDeviceDefaults.empty;
    try {
      defaults = await _loadAdminDefaults(company);
    } catch (_) {
      defaults = AdminDeviceDefaults.empty;
    }
    return webLoginsOrder(winners: winners, family: family, cfg: cfg, defaults: defaults);
  }

  /// ترتيب [webLoginsFor] (نقيّ): ① ما دخل به التطبيق على العنوان نفسه — عائلته المعروفة أوّلاً؛ ② بيانات المشترك (الجهاز
  /// الأوّل)؛ ③ ما دخل به على المضيف نفسه بمنفذٍ آخر؛ ④ بيانات «الجهاز الثاني» للمشترك؛ ⑤ «بيانات الدخول» العامّة: عائلة
  /// الجهاز المعروفة أوّلاً ثمّ البقيّة. المكرّر (اليوزر وكلمة المرور نفسهما) يبقى بأوّل ظهوره.
  ///
  /// [sure] للأوّل وحده حين يُعرف أنّه لهذا الجهاز: فائز العنوان نفسه، أو بيانات المشترك، أو — بلا فائزٍ أصلاً — أوّل عائلة
  /// الجهاز المعروفة من الفحص. غير ذلك ⇒ لا تعبئة إلّا بنوع الصفحة نفسها، والقائمة للاختيار.
  @visibleForTesting
  static List<({String user, String pass, String family, bool sure, bool proven})> webLoginsOrder({
    List<({String family, DeviceCred cred, bool exact})> winners = const [],
    String? family,
    DeviceConfig? cfg,
    AdminDeviceDefaults defaults = AdminDeviceDefaults.empty,
  }) {
    final out = <({String user, String pass, String family, bool sure, bool proven})>[];
    void add(String f, String u, String p, {bool sure = false, bool proven = false}) {
      final user = u.trim();
      if (user.isEmpty && p.isEmpty) return;
      if (out.any((e) => e.user == user && e.pass == p)) return;
      out.add((user: user, pass: p, family: f, sure: sure && out.isEmpty, proven: proven));
    }

    int rank(String f) => f == family ? 0 : 1;
    final exact = winners.where((w) => w.exact).toList()..sort((a, b) => rank(a.family) - rank(b.family));
    final near = winners.where((w) => !w.exact).toList()..sort((a, b) => rank(a.family) - rank(b.family));
    for (final w in exact) {
      add(w.family, w.cred.username, w.cred.password, sure: true, proven: true);
    }
    // نوع بيانات المشترك من إعداد جهازه: ONT ⇒ `own-ont`، Ubiquiti (راديو: يوبيكويتي/TP-Link/ميكروتك) ⇒ `own-radio`، تلقائي ⇒ `own`
    final ownFamily = switch (cfg?.deviceType) {
      DeviceKind.ont => 'own-ont',
      DeviceKind.ubiquiti => 'own-radio',
      _ => 'own',
    };
    add(ownFamily, cfg?.username ?? '', cfg?.password ?? '', sure: true);
    for (final w in near) {
      add(w.family, w.cred.username, w.cred.password, proven: true);
    }
    add('own2', cfg?.secondUsername ?? '', cfg?.secondPassword ?? '');
    List<DeviceCred> withFirst(String? u, String? p, List<DeviceCred> extra) => [
          if ((u ?? '').trim().isNotEmpty) DeviceCred(u!.trim(), p ?? ''),
          ...extra,
        ];
    final lists = <String, List<DeviceCred>>{
      'ont': withFirst(defaults.ontUsername, defaults.ontPassword, defaults.ontExtra),
      'ubnt': withFirst(defaults.ubntUsername, defaults.ubntPassword, defaults.ubntExtra),
      'tplink': withFirst(defaults.tplinkUsername, defaults.tplinkPassword, defaults.tplinkExtra),
      'tprouter': [
        for (final p in [defaults.tprouterPassword ?? '', ...defaults.tprouterExtra])
          if (p.isNotEmpty) DeviceCred('', p),
      ],
      'mikrotik': withFirst(defaults.mikrotikUsername, defaults.mikrotikPassword, defaults.mikrotikExtra),
      'ruijie': [
        for (final p in [defaults.ruijiePassword ?? '', ...defaults.ruijieExtra])
          if (p.isNotEmpty) DeviceCred('', p),
      ],
      'generic': [
        for (final c in [DeviceCred((defaults.genericUsername ?? '').trim(), defaults.genericPassword ?? ''), ...defaults.genericExtra])
          if (c.username.isNotEmpty || c.password.isNotEmpty) c,
      ],
    };
    final saved = lists.entries.where((e) => e.value.isNotEmpty).map((e) => e.key).toList();
    final order = [if (family != null && lists.containsKey(family)) family, ...lists.keys.where((k) => k != family)];
    // ٨ ديسمبر (صورة المالك: صفحة ONU هواوي عُبّئت ببيانات Ubiquiti): «العائلة الوحيدة المحفوظة» لم تعد تؤكَّد — أن يحفظ الوكيل
    // بيانات Ubiquiti وحدها لا يعني أنّ كلّ جهازٍ يوبيكويتي. المؤكَّد بلا فائز: نوع العنوان من ذاكرة الفحص وحده — وصفحة الجهاز
    // نفسها ([DeviceWebScreen.familyScript]) تتقدّم عليه وعلى غيره حين تقول نوعها.
    final guess = winners.isEmpty && family != null && saved.contains(family);
    for (final f in order) {
      final l = lists[f]!;
      for (var i = 0; i < l.length; i++) {
        add(f, l[i].username, l[i].password, sure: guess && i == 0);
      }
    }
    return out;
  }

  /// للاختبار: فائزٌ بعنوان (ومعه نوعه)، كأنّ الفحص دخل به.
  @visibleForTesting
  static void debugSeedWinner({
    String? company,
    required String address,
    required String family,
    required DeviceCred cred,
    String? vendor,
  }) {
    final k = _k(company, address.trim());
    switch (family) {
      case 'ont':
        _ontWinner[k] = cred;
        _kindByIp[k] = DeviceKind.ont;
      case 'ubnt':
        _ubntWinner[k] = cred;
        _kindByIp[k] = DeviceKind.ubiquiti;
      case 'mikrotik':
        _mikrotikWinner[k] = cred;
        _kindByIp[k] = DeviceKind.ubiquiti;
      case 'generic':
        _recipeWinner[k] = cred;
        _recipeIdByKey[k] = 'test';
      default:
        _tplinkWinner[k] = cred;
        _kindByIp[k] = DeviceKind.ubiquiti;
    }
    if (vendor != null) _radioVendorByKey[k] = vendor;
  }

  /// للاختبار: «بيانات الدخول» العامّة للوكيل بلا خادم (null ⇒ تُقرأ من جديد).
  @visibleForTesting
  static void debugAdminDefaults(AdminDeviceDefaults? d) => _adminFetch = d == null ? null : Future.value(d);

  /// [unlessOther]: جهازٌ نوعه غير معروف بعد — دخول Ubiquiti لا يُرسل على جهاز ZTE (اعتماداتٌ لغير جهازها، و٢٧ أكتوبر
  /// صار يسبق فرع ZTE إليه حين طالت قراءته) ولا على TP-Link (١٠ نوفمبر). التعرّفان معاً — لا يزيد الثاني انتظاراً.
  static Future<DeviceHealthSnapshot?> _probeUbnt(
      String ip, String user, String pass, {bool unlessOther = false}) async {
    if (unlessOther) {
      // والراوتر الكلاسيكيّ (١١ نوفمبر): لا دخول airOS على جهازٍ ليس لها. وWR845N (١٥ نوفمبر) كذلك. وميكروتك (١٦ نوفمبر).
      final other = await Future.wait([
        _isZte(ip),
        _isTplink(ip),
        _isTpClassic(ip),
        _isTpAgile(ip),
        _isTenda(ip),
        _isTendaWm(ip),
        _isTpCgi(ip),
        _isTpMer(ip),
        _isTp845(ip),
        _isMikrotik(ip),
        _isReyee(ip),
      ]);
      if (other.contains(true)) return null;
    }
    final session =
        await UbiquitiService.login(ip, user, pass, budget: _probeCap);
    if (session == null) return null;
    final status = await UbiquitiService.fetchStatus(session);
    if (status == null) return null;
    return DeviceHealthSnapshot(
        kind: DeviceKind.ubiquiti, ip: ip, ubnt: status);
  }

  static Future<T?> _firstNonNull<T>(List<Future<T?>> futures) {
    final completer = Completer<T?>();
    var pending = futures.length;
    for (final f in futures) {
      f.then((v) {
        if (completer.isCompleted) return;
        if (v != null) {
          completer.complete(v);
        } else if (--pending == 0) {
          completer.complete(null);
        }
      }).catchError((_) {
        if (completer.isCompleted) return;
        if (--pending == 0) completer.complete(null);
      });
    }
    return completer.future;
  }

  /// Debounced persist — نكتب على القرص كل ~3s بدل بعد كل probe.
  /// يمنع I/O ثقيل أثناء waves كبيرة.
  static void _schedulePersist() {
    _persistDebounce?.cancel();
    _persistDebounce = Timer(const Duration(seconds: 3), _persist);
  }

  static Future<void> _persist() async {
    try {
      final now = DateTime.now();
      final map = <String, Map<String, dynamic>>{};
      for (final e in _snapCache.entries) {
        final snap = e.value.snap;
        if (snap == null) continue;
        if (now.difference(e.value.at) >= _ttl) continue;
        map[e.key] = {
          'at': e.value.at.toIso8601String(),
          'snap': snap.toJson(),
        };
      }
      final prefs = await SharedPreferences.getInstance();
      if (map.isEmpty) {
        await prefs.remove(_prefsKey);
      } else {
        await prefs.setString(_prefsKey, jsonEncode(map));
      }
    } catch (_) {
      // فشل الكتابة على القرص لا يجب أن يعطّل الـUI. تجاهل.
    }
  }
}

/// هدفٌ في موجة الفحص: المشترك وعنوانه من الراديوس، و[company] شركة صفّه في «كل الشركات» (null في الوضع العاديّ).
typedef ProbeTarget = ({String username, String ip, String? company});

class _Cached {
  const _Cached(this.snap, this.at);
  final DeviceHealthSnapshot? snap;
  final DateTime at;
}
