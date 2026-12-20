import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../models/subscriber.dart';
import '../services/vitals_reporter.dart';
import '../services/auth_storage.dart';
import '../services/known_account_size.dart';
import '../services/known_slow_list.dart';
import '../services/subscribers_offline_cache.dart';
import 'agent_alerts_api.dart';
import 'api_client.dart';
import 'net_retry.dart';
import 'first_discount_api.dart' show firstDiscountSaveWarning;
import 'company_route.dart';
import 'big_subscribers_api.dart';
import 'bulk_activate_api.dart';
import 'el_deposit_password.dart';
import 'cards_api.dart';
import 'receipt_facts.dart';
import 'sas_reply.dart';
import '../services/transfer_pay.dart';

/// ردّ activate. `code` رمز الرفض حين يرسله الخادم (`NO_CARDS` ·
/// `CARD_NOT_ALLOWED`)، و`card` الكارت الذي سُحب في التفعيل بالكارت.
///
/// ايرث لنك: [debtWriteFailed] = نجاحٌ ومعه `debt_write.ok == false` — تمّ
/// التفعيل لكنّ دينه لم يُسجَّل في دفترنا؛ تنبيهٌ لا يمنع، برسالة الخادم
/// [debtWriteMessage] إن وُجدت (كشيت «مشترك جديد»). لا يمسّ مسار SAS4.
typedef ActivateResult = ({
  bool ok,
  String? message,
  String? code,
  WhatsAppSendInfo? wa,
  WaPreview? waPreview,
  ActivationCard? card,
  bool debtWriteFailed,
  String? debtWriteMessage,
});

/// [ActivateResult] ومعه ما يحكم به التجديد الجماعيّ على الصفّ والدفعة
/// (`SubscribersApi.activateDetailed`): [status] حالة HTTP (`null` بلا ردّ)،
/// و[sas4Code] رمز الساس الخام كما أرسله الخادم، و[noReply] = لم يعد ردٌّ
/// أصلاً (مهلة/انقطاع) — نتيجةٌ لا تُعرف، لا «فشل»، و[lastUncertain] =
/// حارس التكرار (`RECENT_DUPLICATE`) يقول إنّ المحاولة السابقة عليه لم يُعرف
/// إن نُفّذت (`last.uncertain`) — فلا يُعرض «لم يُنفَّذ» كأنّه آمنٌ للإعادة.
typedef ActivateOutcome = ({
  ActivateResult result,
  int? status,
  String? sas4Code,
  bool noReply,
  bool lastUncertain,
});

/// `last.uncertain` في ردّ حارس التكرار.
bool _lastUncertain(Object? body) {
  if (body is! Map) return false;
  final last = body['last'];
  return last is Map && last['uncertain'] == true;
}

/// ردّ activation-data بحالته: [data] `null` = لم تُجلب، و[status]/[code]/
/// [message] سبب ذلك كما قاله الخادم (`SubscribersApi.fetchActivationDataDetailed`).
typedef ActivationDataFetch = ({
  Map<String, dynamic>? data,
  int? status,
  String? code,
  String? message,
});

/// Outcome of a backend-initiated WhatsApp send (post-activate /
/// pay-debt / extend / add-subscriber). Surfaces in the returned
/// API record so the caller can decide whether to show a follow-up
/// snackbar after the main operation snackbar fires.
class WhatsAppSendInfo {
  const WhatsAppSendInfo({required this.sent, required this.reason});
  final bool sent;
  final String? reason;

  /// Parses `body['wa']` — backend shape is `{ sent: bool, reason: string }`.
  /// Returns null if the field is missing or malformed.
  static WhatsAppSendInfo? fromMap(dynamic raw) {
    if (raw is! Map) return null;
    final sent = raw['sent'] == true;
    final reason = raw['reason']?.toString();
    return WhatsAppSendInfo(sent: sent, reason: reason);
  }

  // ما يُقال للمدير من هذه النتيجة («أُرسلت» / «لم تُرسل» بسببها / لا شيء) ونصوصه في `OpWaNotice.verdictOf`
  // (services/op_wa_notice.dart) — مطلب ١١ يونيو باقٍ هناك: ما اختاره المدير بنفسه لا يُعرض.
}

/// حال رسالة العمليّة كما يقرؤها [SubscribersApi.opWa] من الخادم (سطر الحركة: wa_status / wa_reason).
class OpWaRead {
  const OpWaRead(this.state, this.reason);

  /// `sent` · `failed` · `skipped` · `pending` · `none` — و`unreachable` محلّيّة (لم يصل ردّ).
  final String state;
  final String? reason;

  static const states = {'sent', 'failed', 'skipped', 'pending', 'none'};

  /// لم يصل ردٌّ من الخادم (شبكة/مهلة) — يجوز السؤال ثانيةً.
  static const unreachable = OpWaRead('unreachable', null);

  /// النتيجة النهائيّة بشكل ردّ العمليّة نفسه ([WhatsAppSendInfo]) — null ما دامت لم تُحسم (pending/none/unreachable).
  WhatsAppSendInfo? get info => switch (state) {
        'sent' => const WhatsAppSendInfo(sent: true, reason: null),
        'failed' || 'skipped' => WhatsAppSendInfo(sent: false, reason: reason),
        _ => null,
      };
}

/// 2026-08-26 (manual WA phase 2): محتوى preview WA يُعاد من الـbackend
/// عندما skipAutoWa=true. الـsheet يفتح modal بمحتوى الرسالة و chip
/// auto/manual — المدير يقرّر يرسل من واتسابه الشخصي أو من السيرفر.
///
/// null من backend = لا preview متاح (لا هاتف / لا قالب / feature off /
/// notifications disabled / WA غير متصل). الـsheet يتخطّى preview
/// ويكمل مسار النجاح كالمعتاد.
class WaPreview {
  const WaPreview({
    required this.phone,
    required this.message,
    required this.intent,
    this.rawPhone,
    this.channel,
  });
  final String phone;
  final String? rawPhone;
  final String message;
  final String intent;
  final String? channel;

  static WaPreview? fromMap(dynamic raw) {
    if (raw is! Map) return null;
    final phone = raw['phone']?.toString() ?? '';
    final message = raw['message']?.toString() ?? '';
    final intent = raw['intent']?.toString() ?? '';
    if (phone.isEmpty || message.isEmpty) return null;
    return WaPreview(
      phone: phone,
      rawPhone: raw['raw_phone']?.toString(),
      message: message,
      intent: intent,
      channel: raw['channel']?.toString(),
    );
  }
}

/// Live session data for one currently-connected subscriber. Pulled
/// from /api/v2/online-users so we can show DL/UL bytes + session time
/// on the detail screen without per-row fetches.
class OnlineSessionInfo {
  const OnlineSessionInfo({
    this.ip,
    this.mac,
    this.sessionTime,
    this.downloadBytes,
    this.uploadBytes,
    this.device,
  });
  final String? ip;
  final String? mac;
  final int? sessionTime;
  final int? downloadBytes;
  final int? uploadBytes;

  /// `device` from /api/v2/online-users (SAS4 `oui` — Huawei/Mikrotik/etc).
  final String? device;
}

/// Set of usernames currently online (from /api/v2/online-users) and a
/// map of username→last-payment row (from /api/subscribers/
/// last-financial-movements). Both are merged into the subscribers list
/// on the screen side so cards can show the live flags + payment line
/// without re-fetching per row.
class LiveOverlay {
  const LiveOverlay({
    required this.onlineUsernames,
    required this.lastPaymentByUsername,
  });
  final Set<String> onlineUsernames;
  final Map<String, Map<String, dynamic>> lastPaymentByUsername;
}

/// Process-wide cache for the subscribers list — the with-phones
/// endpoint is the heaviest call on the dashboard (returns every row
/// for the admin) AND the same call powers the subscribers tab. Without
/// this cache the app fires it TWICE on initial open. The cache is
/// keyed by adminId and held for [_ttl]; both Dashboard.fetchDebtors and
/// SubscribersApi.loadAll go through this gate.
///
/// Also de-dupes in-flight requests so 2 concurrent callers share one
/// network call instead of racing.
class _SubsListCache {
  _SubsListCache._();
  static const _ttl = Duration(seconds: 45);

  static List<Subscriber>? _list;
  static DateTime? _at;
  static Future<List<Subscriber>?>? _inFlight;

  /// يزيد مع كلّ إسقاطٍ للذاكرة ([invalidate]/[reset]) — ١١ ديسمبر ٢٠٢٦ (المالك: «من يخفي ع نطاق المشتركين يتاخر يلا يحدث الداش
  /// بورد»): جلبٌ بدأ **قبل** الإسقاط (قبل حفظ «نطاق العرض» أو العمليّة) لا يُنضمّ إليه ولا تُكتب نتيجته — كان [get] يعيد الجلب
  /// الجاري القديم فتُحفظ قائمةُ ما قبل التغيير ٤٥ ثانية (إخفاءان متتاليان، أو المشتركون ثمّ الديون) والرئيسيّة لا تتحدّث.
  static int _gen = 0;
  static int _inFlightGen = -1;

  static bool get isFresh => _list != null && _at != null && DateTime.now().difference(_at!) < _ttl;

  /// قائمة الشبكة كما هي في الذاكرة إن لم تكن أقدم من [maxAge] — بلا أيّ طلب. نسخة القرص (بلا `_at`) لا تُعدّ.
  static List<Subscriber>? known(Duration maxAge) =>
      _list != null && _at != null && DateTime.now().difference(_at!) <= maxAge ? _list : null;
  static DateTime? get at => _at;

  static Future<List<Subscriber>?> get() {
    final now = DateTime.now();
    // ⚠️ `_at != null` يُقصي نسخة القرص من هذا الاختصار عمداً — فهي
    // لا تضبط `_at`. وبهذا تُحاوَل الشبكة في كلّ نداء ما دمنا نعرض
    // نسخةً قديمة، وهو ما يجعلها تتحدّث «من تلقاء نفسها» أوّل ما
    // تعود الشبكة.
    if (_list != null && _at != null && now.difference(_at!) < _ttl) {
      return Future.value(_list);
    }
    final running = _inFlight;
    if (running != null && _inFlightGen == _gen) return running;
    final gen = _gen;
    late final Future<List<Subscriber>?> fresh;
    fresh = _fetch(gen).whenComplete(() {
      // جلبٌ أقدم انتهى بعد أن بدأ أحدث منه: لا يمسح الأحدث
      if (identical(_inFlight, fresh)) _inFlight = null;
    });
    _inFlight = fresh;
    _inFlightGen = gen;
    return fresh;
  }

  /// عمر النسخة المعروضة حين تأتي من القرص — و`null` حين تأتي من
  /// الشبكة. الواجهة تقرؤه لتقول للمدير إنّ ما يراه قديم.
  static DateTime? _servedFromDiskAt;
  static DateTime? get servedFromDiskAt => _servedFromDiskAt;

  static Future<List<Subscriber>?> _fetch(int gen) async {
    {
      // الحسابات الكبيرة (≥ ٥٠٠٠، BigSubscribersApi): لا قائمة كاملة أصلاً — ٨٩ ألفاً ≈ ٩٦ث تتجاوز المهلة، وكانت تُعاد مع
      // كلّ نبضة. شاشة المشتركين والرئيسية والبحث تجلب بالصفحة والملخّص؛ وما سواها يرى «تعذّر» بدل انتظارٍ بلا نهاية أو
      // نسخة قرصٍ قديمة. صفٌّ واحد يحسم (مخزَّنٌ ١٠ دقائق).
      //
      // الحساب المعروف ببطء قائمته (١٤ نوفمبر، KnownSlowList — صغيرٌ دون الكبير): لا تنتظر القائمة ذلك الفحص (ثانيةٌ أو أكثر
      // على ساسٍ بطيء) — يجري معها ليبقى ما يُعرف عن الحساب حديثاً.
      final knownSlow = await KnownSlowList.size();
      if (knownSlow != null) {
        unawaited(BigSubscribersApi.probe());
      } else if (await BigSubscribersApi.probe() > 0) {
        return null;
      }
      final sizeKey = await KnownAccountSize.currentKey(); // الحساب لحظة الطلب (①)
      final sw = Stopwatch()..start();
      final result = await SubscribersApi._loadAllRaw();
      sw.stop();
      if (result != null) {
        // جلبٌ بدأ قبل إسقاطٍ أحدث: نتيجته لمن طلبها وحده — لا تُحفظ فوق ما سيجلبه الأحدث
        if (gen == _gen) {
          _list = result;
          _at = DateTime.now();
          _servedFromDiskAt = null; // طازجٌ من الشبكة
        }
        // زمنها يعلّم الحساب «معروفاً ببطئه» (≥ ٣ث) أو يمسحه (< ١٫٥ث) — عدد مشتركيه وحده
        unawaited(KnownSlowList.note(sw.elapsed, result.length));
        // ① حسابٌ قارب حدّ الكبير (≥ ٤٠٠٠ صفّ) ⇒ يُنسى حكم «صغير» فيُسأل الساس قبل القائمة في الفتح القادم (KnownAccountSize)
        unawaited(KnownAccountSize.noteList(result.length, key: sizeKey));
        return result;
      }
      // لم تصل بعد انتظارٍ طويل (مهلة الخادم ٢٨ث للساس البطيء) ⇒ بطءٌ يُتذكَّر بعدده المعروف؛ الفشل السريع (جلسة/صلاحيّة) لا يُعدّ.
      if (sw.elapsed >= const Duration(seconds: 15)) {
        final n = knownSlow ?? BigSubscribersApi.knownSize;
        if (n > 0) unawaited(KnownSlowList.note(null, n));
      }
      // ── الشبكة سقطت ──────────────────────────────────────────
      // ⚠️ الرجوع إلى القرص **هنا** لا في الشاشات: لو تركناه لكلّ
      // شاشة لاختلفت الشاشات في ما تعرضه وفي ما تقوله عن عمره.
      // وموضعٌ واحد يعني سلوكاً واحداً.
      //
      // ⚠️ وإن كانت النسخة محيّاةً سلفاً فلا نُعيد قراءة الملفّ.
      // شاشة المشتركين تنبض كلّ **٥ ثوانٍ**، فبلا هذا الشرط نقرأ
      // ملفّاً ونحلّل آلاف الصفوف اثنتي عشرة مرّةً في الدقيقة طوال
      // انقطاع الشبكة — استنزافٌ صامت لا يظهر إلّا في البطّاريّة.
      if (_list != null && _servedFromDiskAt != null) return _list;
      final disk = await SubscribersOfflineCache.read();
      if (disk == null) return null;
      final revived = disk.rows.map(Subscriber.fromJson).toList();
      if (gen != _gen) return revived;
      _servedFromDiskAt = disk.at;
      // ⚠️ **لا نضبط `_at`**: النسخة من القرص ليست جلباً حديثاً، ولو
      // عاملناها كذلك لأسكتنا المحاولة التالية ٤٥ ثانية. ونحن نريد
      // العكس تماماً — أن تُعاد المحاولة فور عودة الشبكة.
      _list = revived;
      return revived;
    }
  }

  /// Forces a refetch on next get() — used by pull-to-refresh on the
  /// subscribers screen so the admin always sees fresh data on demand.
  static void invalidate() {
    _list = null;
    _at = null;
    _gen++;
  }

  /// مطلب 2026-06-11: يُستدعى عند تسجيل الخروج عشان لا يرى الـadmin
  /// الجديد رواسب الـadmin السابق (التخزين العمري 45 ثانية كان كفيلاً
  /// بإظهار بيانات admin@A لـadmin@B إذا دخل خلال هاي الفترة).
  static void reset() {
    _list = null;
    _at = null;
    _inFlight = null;
    _servedFromDiskAt = null;
    _gen++;
  }
}

/// Subscribers API — wraps the same endpoints v1 uses so v2 reads the
/// exact same data the v1 mobile app reads. The list comes from the
/// backend /api/subscribers/with-phones endpoint which already joins
/// active subscribers with their stored phones, debts, and discounts.
class SubscribersApi {
  SubscribersApi._();

  // 2026-08-09: cache 5 دقائق للـpackages — كانت تُطلب كل 5s مع _silentRefresh
  // في subscribers_screen مما سبّب ضغط على السيرفر (Cloudflare 502 أحياناً).
  // الباقات نادراً ما تتغيّر — cache تُبطَل تلقائيّاً بعد 5د أو عند invalidate().
  // «كل الشركات»: الكتالوج لكلّ شركة ('' = الشركة المفتوحة، وإلّا مفتاح الطلب الموجَّه) — باقات شركةٍ لا تُعرض لأخرى.
  static final Map<String, Map<String, PackageInfo>> _packagesCache = {};
  static final Map<String, DateTime> _packagesCacheTime = {};
  static const _packagesCacheTtl = Duration(minutes: 5);

  static void invalidatePackagesCache() {
    _packagesCache.clear();
    _packagesCacheTime.clear();
  }

  /// GET /api/v2/packages — fetches the package catalogue (id → name
  /// + sale price) so we can fill in subscriber.profileName + price
  /// when the with-phones row only carried profile_id. Mirrors v1's
  /// loadPackages + _enrichWithPackage flow + priceList enrichment.
  static Future<Map<String, PackageInfo>?> loadPackages() async {
    // اقرأ من الـcache لو حديث
    final ck = CompanyRoute.currentKey ?? '';
    final ct = _packagesCacheTime[ck];
    final hit = _packagesCache[ck];
    if (hit != null &&
        ct != null &&
        DateTime.now().difference(ct) < _packagesCacheTtl) {
      return hit;
    }
    final token = await AuthStorage.readToken();
    if (token == null) return null;
    try {
      final r =
          await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/packages');
      final body = r.data ?? const {};
      if (body['success'] != true) {
        if (!kReleaseMode) {
          debugPrint('🟡 v2/packages: success!=true body=$body');
        }
        return null;
      }
      final rows = (body['data'] as List?) ?? const [];
      final out = <String, PackageInfo>{};
      for (final row in rows) {
        if (row is! Map) continue;
        final id = (row['id'] ?? row['profile_id'])?.toString();
        final name = (row['name'] ?? row['profile_name'])?.toString();
        if (id == null || id.isEmpty || name == null || name.isEmpty) continue;
        // Backend's /api/v2/packages returns `price` as the user-facing
        // sale price (priceList.user_price/sale_price). 0 means 'no
        // price loaded' — store as null so the card knows to hide the
        // chip instead of rendering '0 د.ع'.
        final rawPrice = row['price'] ?? row['user_price'] ?? row['sale_price'];
        num? price;
        if (rawPrice is num) {
          price = rawPrice > 0 ? rawPrice : null;
        } else {
          final parsed =
              num.tryParse((rawPrice ?? '').toString().replaceAll(',', ''));
          price = (parsed != null && parsed > 0) ? parsed : null;
        }
        out[id] = PackageInfo(name: name, price: price);
      }
      _packagesCache[ck] = out;
      _packagesCacheTime[ck] = DateTime.now();
      if (!kReleaseMode) {
        debugPrint('🟢 v2/packages: ${out.length} loaded (cached 5m)');
      }
      return out;
    } on DioException catch (e) {
      _log('v2/packages', e);
      return null;
    } catch (e) {
      _log('v2/packages', e);
      return null;
    }
  }

  /// GET /api/v2/online-users — keyed map from lowercase username to
  /// the live session row (IP, MAC, session_time, download_bytes,
  /// upload_bytes). The screen merges this into each subscriber so
  /// the detail page can show actual DL/UL numbers instead of zeros.
  ///
  /// [reuseLast] (الاستطلاع الصامت، نبضةٌ ونبضةٌ لا — ١٤ ديسمبر، المالك: «اي سويه بنسخة 213» بعد «بس مو رح تقل دقه القراءه؟»):
  /// آخر قائمةٍ ناجحة لهذا التوكن إن كان عمرها أقلّ من [onlineReuseMax] — الخادم نفسه لا يجدّدها من ساس الشركة أسرع من ١٠ ثوانٍ
  /// (`_onlineShare` في server.js: ١٠ث، والبطيئة ٣٠ث)، فالسؤال كلّ ٥ ثوانٍ كان نصفه يعود بالجواب نفسه. الدقّة كما هي؛
  /// والتحديث بعد عمليّة وبالسحب لا يمرّ بها (طلبٌ جديد دائماً).
  static Future<Map<String, OnlineSessionInfo>?> loadOnline({bool reuseLast = false}) async {
    final token = await AuthStorage.readToken();
    if (token == null) return null;
    final last = _onlineLast;
    final lastAt = _onlineLastAt;
    if (reuseLast && last != null && lastAt != null && _onlineLastToken == token &&
        DateTime.now().difference(lastAt) < onlineReuseMax) {
      return last;
    }
    // طلبٌ جارٍ يُنتظَر ولا يُكرَّر (١٣ نوفمبر — بلاغ «فايبر لنك كربلاء»): نبضة
    // الشاشة كلّ ٥ثوانٍ كانت تبدأ طلباً جديداً والسابق ما زال ينتظر ساساً
    // بطيئاً، فتتراكم الطلبات عليه ويزداد بطئاً.
    final running = _onlineInFlight;
    if (running != null && _onlineInFlightToken == token) return running;
    final f = _loadOnline(token);
    _onlineInFlight = f;
    _onlineInFlightToken = token;
    try {
      final v = await f;
      // آخر نتيجة لهذا التوكن (فشلٌ يمحوها: لا يُعاد ما لم يُقرأ حديثاً)
      if (identical(_onlineInFlight, f)) {
        _onlineLast = v;
        _onlineLastToken = v == null ? null : token;
        _onlineLastAt = v == null ? null : DateTime.now();
      }
      return v;
    } finally {
      if (identical(_onlineInFlight, f)) {
        _onlineInFlight = null;
        _onlineInFlightToken = null;
      }
    }
  }

  static Future<Map<String, OnlineSessionInfo>?>? _onlineInFlight;
  static String? _onlineInFlightToken;

  /// أقصى عمرٍ لقائمة المتصلين المعادة بالاستطلاع الصامت — دون تجديد الخادم (١٠ث) فلا تُعاد أقدم مما يعطيه.
  static const onlineReuseMax = Duration(seconds: 9);
  static Map<String, OnlineSessionInfo>? _onlineLast;
  static String? _onlineLastToken;
  static DateTime? _onlineLastAt;

  /// للاختبار: عمر آخر قائمة متصلين (رجوعٌ من الخلفيّة بعد دقائق ⇒ لا تُعاد).
  @visibleForTesting
  static void debugAgeOnline(Duration age) {
    if (_onlineLastAt != null) _onlineLastAt = DateTime.now().subtract(age);
  }

  static Future<Map<String, OnlineSessionInfo>?> _loadOnline(String token) async {
    // الحساب الكبير: لا قائمة متصلين كاملة (عشرات الآلاف ⇒ دقائق) — حالة الاتّصال من صفّ المشترك نفسه.
    if (await BigSubscribersApi.probe() > 0) return null;
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/online-users',
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final body = r.data ?? const {};
      if (body['success'] != true) {
        if (!kReleaseMode) {
          debugPrint('🟡 v2/online-users: success!=true body=$body');
        }
        return null;
      }
      // 2026-08-09: diagnostic log كان ينفجر مع polling 5s (spam مزعج).
      // معطّل الآن — لو حبيت تشخّص DL/UL، أعِد تفعيله مؤقّتاً.
      return onlineFromRows((body['data'] as List?) ?? const []);
    } on DioException catch (e) {
      _log('v2/online-users', e);
      return null;
    } catch (e) {
      _log('v2/online-users', e);
      return null;
    }
  }

  /// صفوف `/api/v2/online-users` ⇒ جلسةٌ لكلّ يوزر (بحروفٍ صغيرة). مشتركةٌ بين [loadOnline] و«كل الشركات» (جلسات كلّ
  /// شركةٍ موجَّهةً لها — MergedSubscribers.fetchOnline) فلا يفترق التحليل بين الوضعين.
  static Map<String, OnlineSessionInfo> onlineFromRows(List rows) {
    final out = <String, OnlineSessionInfo>{};
    int? toInt(dynamic v) {
      if (v == null) return null;
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse(v.toString());
    }

    for (final row in rows) {
      if (row is! Map) continue;
      // .trim() — defense-in-depth: لو SAS4 رجّع username بمسافة زائدة
      // ولم يُنقَ في backend، الـmap يستعمل مفتاح مطابق للـsubscribers list
      // (اللي كذلك يُطبَّق عليه .trim() في backend الآن). حادثة ame@rezz
      // 2026-07-13 — كان "ame@rezz " مع مسافة يمنع merge كل معلومات
      // الاتصال حتى للـsubscriber online.
      final u = row['username']?.toString().trim().toLowerCase();
      if (u == null || u.isEmpty) continue;
      out[u] = OnlineSessionInfo(
        ip: row['ip']?.toString(),
        mac: row['mac']?.toString(),
        sessionTime: toInt(row['session_time']),
        downloadBytes: toInt(row['download_bytes']),
        uploadBytes: toInt(row['upload_bytes']),
        device: row['device']?.toString(),
      );
    }
    return out;
  }

  /// GET /api/subscribers/last-financial-movements/{adminId} — recent
  /// payment per subscriber. Same endpoint v1 hits; falls back to
  /// last-payments if the modern one isn't available.
  /// [adminIdOverride]: «كل الشركات» — آخر دفعات شركةٍ أخرى بمعرّف مديرها، والطلب موجَّهٌ إليها (CompanyRoute) على المسار
  /// المسموح بالتوجيه وحده (last-payments؛ last-financial-movements خارج جدول الخادم).
  static Future<Map<String, Map<String, dynamic>>?> loadLastPayments({String? adminIdOverride}) async {
    final token = await AuthStorage.readToken();
    final adminId = adminIdOverride ?? await AuthStorage.readAdminId();
    if (token == null || adminId == null) return null;
    Future<Map<String, Map<String, dynamic>>?> tryUrl(String url) async {
      try {
        final r = await ApiClient.dio.get<Map<String, dynamic>>(
          url,
          options: Options(headers: {'Authorization': 'Bearer $token'}),
        );
        final body = r.data ?? const {};
        if (body['success'] != true) return null;
        final list = (body['payments'] as List?) ?? const [];
        final out = <String, Map<String, dynamic>>{};
        for (final p in list) {
          if (p is Map) {
            final u = p['subscriber_username']?.toString();
            if (u != null && u.isNotEmpty) {
              out[u] = Map<String, dynamic>.from(p);
            }
          }
        }
        return out;
      } catch (e) {
        _log(url, e);
        return null;
      }
    }

    if (adminIdOverride != null) {
      return tryUrl('/api/subscribers/last-payments/$adminId');
    }
    final modern =
        await tryUrl('/api/subscribers/last-financial-movements/$adminId');
    if (modern != null) return modern;
    return tryUrl('/api/subscribers/last-payments/$adminId');
  }

  /// GET /api/subscribers/with-phones — process-wide cached for 45s
  /// so Dashboard and SubscribersScreen don't double-fetch on app
  /// open. Use [refreshAll] for pull-to-refresh.
  static Future<List<Subscriber>?> loadAll() => _SubsListCache.get();

  /// في الذاكرة قائمةٌ طازجة (≤ ٤٥ث من الشبكة) — loadAll تعيدها فوراً بلا طلب.
  static bool get hasFreshList => _SubsListCache.isFresh;

  /// نفس `loadAll` لكن يدمج بيانات الجلسة المباشرة (IP + DL/UL + الجهاز)
  /// من `/api/v2/online-users`. الاستدعاءان يعملان بالتوازي.
  ///
  /// السبب: Inbox والبحث السريع كانا يعرضان `isOnline` (من base list) بس،
  /// وما يعرضان الاستهلاك ولا IP لأن مصدرهما `loadAll` الأساسي.
  /// الشاشة الرئيسيّة (subscribers_screen) تعمل نفس الدمج يدوياً — هنا
  /// نغلّفه ليكون قابلاً لإعادة الاستخدام دون ازدواج فتشات.
  static Future<List<Subscriber>?> loadAllWithOnline() async {
    final results = await Future.wait([
      loadAll(),
      loadOnline(),
    ]);
    final base = results[0] as List<Subscriber>?;
    if (base == null) return null;
    return withOnline(base, results[1] as Map<String, OnlineSessionInfo>?);
  }

  /// آخر قائمةٍ كاملة بحال اتّصالها كما جُلبت (٨ نوفمبر — المالك: «الاشعارات… الي يظهر المنتهي وقريب الانتهاء يتاخر»): الجرس
  /// يعرضها فوراً ثمّ يحدّثها، بدل الانتظار خلف القائمة والمتّصلين معاً (المتّصلون p99 ‏٥٫٦ث وأقصاه ٢٢ث). تُمسح بالخروج وتبديل
  /// الشركة ([clearAllCaches])، ولا تُعرض أقدم من [maxAge].
  static List<Subscriber>? _lastWithOnline;
  static DateTime? _lastWithOnlineAt;

  static List<Subscriber>? lastWithOnline({Duration maxAge = const Duration(minutes: 15)}) {
    final at = _lastWithOnlineAt;
    if (_lastWithOnline == null || at == null || DateTime.now().difference(at) > maxAge) return null;
    return _lastWithOnline;
  }

  /// أحدث قائمةٍ كاملة في الذاكرة **بلا أيّ طلب** (≤ [maxAge]) — لمن يطابق اسماً ولا ينتظر الشبكة (الأمر الصوتيّ، ١١ نوفمبر:
  /// «الاوامر الصوتيه صار يتاخر»): آخر قائمةٍ بحال اتّصالها أو قائمة الشبكة المخبّأة، أيّهما أحدث. null: لا شيء صالح (أوّل
  /// فتح، حسابٌ كبير، أو أقدم من المهلة).
  static List<Subscriber>? knownList({Duration maxAge = const Duration(minutes: 15)}) {
    final a = lastWithOnline(maxAge: maxAge);
    final b = _SubsListCache.known(maxAge);
    if (a == null || b == null) return a ?? b;
    return _SubsListCache.at!.isAfter(_lastWithOnlineAt!) ? b : a;
  }

  /// [base] بجلسات المتّصلين [onlineMap] (null/فارغة ⇒ كما هي). تحفظ النتيجة لـ[lastWithOnline] حين تحمل حال الاتّصال.
  static List<Subscriber> withOnline(List<Subscriber> base, Map<String, OnlineSessionInfo>? onlineMap) {
    if (onlineMap == null) return base;
    final merged = onlineMap.isEmpty ? base : _mergeOnline(base, onlineMap);
    _lastWithOnline = merged;
    _lastWithOnlineAt = DateTime.now();
    return merged;
  }

  static List<Subscriber> _mergeOnline(List<Subscriber> base, Map<String, OnlineSessionInfo> onlineMap) {
    return base.map((s) {
      final sess = onlineMap[s.username.toLowerCase()];
      if (sess == null) return s;
      return s.copyWithOnline(
        online: true,
        ip: sess.ip,
        session: sess.sessionTime,
        dl: sess.downloadBytes,
        ul: sess.uploadBytes,
        device: sess.device,
      );
    }).toList();
  }

  /// مطلب 2026-06-11: مسح كل cache داخل process. يستعمله flow
  /// تسجيل الخروج عشان admin جديد ما يشوف بيانات admin السابق.
  static void clearAllCaches() {
    _SubsListCache.reset();
    _lastWithOnline = null;
    _lastWithOnlineAt = null;
    _onlineLast = null;
    _onlineLastToken = null;
    _onlineLastAt = null;
    // ⚠️ ومسحُ القرص **ليس هنا** بل في `SessionManager` ضمن كتلته
    // المنتظَرة: هذه الدالّة متزامنة، و`unawaited` فيها يترك نافذةً
    // يموت فيها التطبيق بعد الخروج والملفّ لم يُحذف بعد.
    // 2026-08-28 (Google 2027 audit HIGH): _packagesCache كان يبقى لـ5د
    // بعد logout — invalidatePackagesCache موجودة لكن غير مستدعاة.
    invalidatePackagesCache();
    // حكم التجديد الجماعيّ (صلاحيّات ساس هذا المدير) يخصّ هذه الجلسة وحدها.
    BulkActivateApi.reset();
    // «الحساب كبير؟» يخصّ هذه الجلسة وحدها.
    BigSubscribersApi.reset();
    // «تنبيهات أجهزتي» (هل يقول الخادم الانطفاء لهذه الشركة؟) كذلك، وقراءاتها الحسّاسة المعلّقة.
    AgentAlertsApi.forget();
    VitalsReporter.instance.reset();
  }

  /// Forces the next `loadAll` to re-fetch from the backend instead
  /// of serving the cached list. Hooked to the subscribers screen
  /// pull-to-refresh.
  static Future<List<Subscriber>?> refreshAll() {
    _SubsListCache.invalidate();
    return _SubsListCache.get();
  }

  /// Drop the cached list WITHOUT triggering a fetch. Used by the
  /// app-lifecycle resume handler (main.dart) so the next dashboard/
  /// subscribers refresh always hits the backend after the app returns
  /// from background — without forcing an eager network call from
  /// main.dart itself.
  static void invalidateListCache() {
    _SubsListCache.invalidate();
  }

  /// متى أُخذت النسخة المعروضة، حين تكون من القرص لا من الشبكة.
  /// `null` = البيانات طازجة.
  ///
  /// ⚠️ الواجهة **ملزَمة** بعرض هذا. رقمٌ قديمٌ بلا علامةٍ عمره ليس
  /// أفضل من لا رقم — هو أسوأ، لأنّه يُتّخذ عليه قرار. وهذا بالضبط ما
  /// ينقص `DashboardCache` اليوم (تعليقه يقول صراحةً إنّه لا يفرض
  /// عمراً، «فالقيمة القديمة أفضل من دوّارة»).
  static DateTime? get offlineSnapshotAt => _SubsListCache.servedFromDiskAt;

  /// Raw fetch — used internally by the cache. Don't call directly.
  /// Hits /api/v2/subscribers (NOT /api/subscribers/with-phones).
  /// The legacy with-phones endpoint asks SAS4 for column 'idx' which
  /// SAS4 doesn't honor — the response comes back without a primary
  /// key, breaking activate/extend/disconnect (user's logs showed
  /// id=null idx=null on every row). /api/v2/subscribers asks SAS4
  /// for BOTH 'idx' AND 'id' so the primary key always lands, exactly
  /// like v1's direct SAS4 admin_list call.
  static Future<List<Subscriber>?> _loadAllRaw() async {
    final token = await AuthStorage.readToken();
    if (token == null) return null;
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/subscribers',
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final body = r.data ?? const {};
      if (body['success'] != true) {
        if (!kReleaseMode) {
          debugPrint('🟡 subscribers/with-phones: success!=true body=$body');
        }
        _lastListError = listErrorText(body);
        return null;
      }
      _lastListError = null;
      final data = (body['data'] as List?) ?? const [];
      // (Removed 5 diagnostic prints — كانت تنفّذ interpolation ثقيل لكل
      //  subscriber على كل load. المشكلة اللي أُضيفت من أجلها انحلّت.)
      final maps = data
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
      // ⚠️ نحفظ **الخام** قبل التحليل لا الكائنات بعده: القراءة من
      //    القرص تمرّ بـ`fromJson` نفسها، فمحلّلٌ واحد لا اثنان.
      // ⚠️ وبلا `await`: الكتابة على القرص لا يجوز أن تُبطئ شاشةً
      //    وصلت بياناتها. وفشلُها مبتلَعٌ داخل `save` نفسها.
      unawaited(SubscribersOfflineCache.save(maps));
      return maps.map(Subscriber.fromJson).toList();
    } on DioException catch (e) {
      _log('with-phones', e);
      _lastListError = listErrorText(e.response?.data, timedOut: _isTimeout(e));
      return null;
    } catch (e) {
      _log('with-phones', e);
      _lastListError = listErrorText(null);
      return null;
    }
  }

  // ── لماذا لم تصل القائمة (١٣ نوفمبر — بلاغ «فايبر لنك كربلاء») ──
  //
  // كانت الشاشة تقول «0 مشترك · لا يوجد مشترك في هذا الفلتر» حين يفشل
  // الجلب، فيظنّ الوكيل أنّ مشتركيه اختفوا وسيرفر شركته هو البطيء. الآن
  // نصّ الخادم نفسه («ساس الشركة لا يستجيب الآن…») أو نصّ المهلة يُحفظ
  // هنا، وتعرضه الشاشة مكان «لا يوجد مشترك» ما دامت القائمة فارغة.
  // يُمسح مع أوّل جلبٍ ناجح.
  static String? _lastListError;

  /// نصّ آخر فشلٍ لجلب القائمة الكاملة — null بعد أوّل نجاح.
  static String? get lastListError => _lastListError;

  static bool _isTimeout(DioException e) =>
      e.type == DioExceptionType.receiveTimeout ||
      e.type == DioExceptionType.connectionTimeout ||
      e.type == DioExceptionType.sendTimeout;

  /// نصّ الفشل للمدير: رسالة الخادم العربيّة إن وُجدت (503 بـ`{code, message}`)،
  /// وإلّا نصّ المهلة أو الانقطاع. عامّةٌ للاختبار.
  @visibleForTesting
  static String listErrorText(Object? body, {bool timedOut = false}) {
    if (timedOut) {
      return 'خادم الشركة بطيء ولم يُكمل القائمة خلال ٣٠ ثانية — نعيد المحاولة تلقائيّاً';
    }
    if (body is Map) {
      final m = body['message'];
      if (m is String && m.trim().isNotEmpty) return m.trim();
    }
    return 'تعذّر جلب المشتركين الآن — تحقّق من الاتصال، ونعيد المحاولة تلقائيّاً';
  }

  /// GET /api/v2/subscribers/:idx/activation-data — pulls everything
  /// the activate sheet needs to display in one round-trip:
  ///   - sale price (user_price), already adjusted for sub-reseller
  ///     n_required_amount fallback
  ///   - active discount + price after discount
  ///   - profile name + duration + units (renewal length)
  ///   - current balance (subscriber notes)
  ///   - manager balance + reward points
  /// The whole map is cached on the screen side and re-sent on activate
  /// (the backend enforces this — see /activate endpoint comment about
  /// SAS4 session lock).
  static Future<Map<String, dynamic>?> fetchActivationData(String idx) async =>
      (await fetchActivationDataDetailed(idx)).data;

  /// [fetchActivationData] ومعه حالة الردّ ورسالته — للتجديد الجماعيّ: جلبٌ
  /// يُرفض بـ401/403 لن ينجح لغيره من الصفوف، فيقف الجلب بدل مئات النداءات.
  ///
  /// [offerId] («عرض الشهرين الخاص»، فايبر الجزيرة — ٢ ديسمبر): نافذة الموافقة على طلب المشترك المعلّق بموقع الشحن ⇒
  /// `?offer=<id>` والخادم يضع `pay_offer` (المبلغ، المهلة، كفاية المحفظة) ويجعل المبلغ كلفةً وسعراً افتراضيّاً.
  static Future<ActivationDataFetch> fetchActivationDataDetailed(
      String idx, {String? offerId}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/activation-data',
        queryParameters: offerId == null ? null : {'offer': offerId},
      );
      final body = r.data ?? const {};
      if (body['success'] != true) {
        if (!kReleaseMode) {
          debugPrint('🟡 activation-data($idx): success!=true body=$body');
        }
        return (
          data: null,
          status: r.statusCode,
          code: body['code']?.toString(),
          message: body['message']?.toString(),
        );
      }
      return (
        data: (body['data'] as Map?)?.cast<String, dynamic>(),
        status: r.statusCode,
        code: null,
        message: null,
      );
    } on DioException catch (e) {
      _log('activation-data/$idx', e);
      final body = e.response?.data;
      return (
        data: null,
        status: e.response?.statusCode,
        code: body is Map ? body['code']?.toString() : null,
        message: body is Map ? body['message']?.toString() : null,
      );
    } catch (e) {
      _log('activation-data/$idx', e);
      return (data: null, status: null, code: null, message: null);
    }
  }

  /// Result of an activate call. ok=true on success; ok=false carries
  /// the backend's Arabic error message for the UI.
  ///
  /// §١٢ التفعيل بالكارت: [method] = 'credit' (الافتراض) أو 'card'.
  /// ⚠️ يُرسَل `method` **للكارت وحده** — غيابه عند الخادم = رصيد، فطلب
  /// الرصيد يبقى حرفيّاً كما كان (وخادمٌ أقدم لا يرى حقلاً جديداً).
  /// والكارت يختاره الخادم من مخزون الوكيل؛ الـPIN لا يمرّ من هنا أبداً.
  static Future<ActivateResult> activate({
    required String idx,
    required String paymentType, // 'cash' | 'partial-cash' | 'non-cash'
    required Map<String, dynamic> activationData,
    int? partialAmount,
    bool skipAutoWa = false,
    String method = 'credit', // SAS4: 'credit'|'card' — ايرث لنك: 'credit'|'deposit'|'card'
    // ── ايرث لنك (البند ٤) ──
    String? depositPassword, // method=='deposit' (رصيد أونلاين) — null ⇒ المحفوظ بالخادم
    bool rememberDepositPassword = false, // «احفظه» — صاحب الحساب وحده (الخادم يتحقّق)
    String? identifier, // method=='card' (رقم الكارت — مكتوب لا من المخزون)
    String? pin, // method=='card'
    int? profileId, // باقة مختارة (مبدّل)
    bool confirmRepeat = false, // تجاوز حارس التكرار RECENT_DUPLICATE
    // ── فايبر اكس (٢٩ أكتوبر) ──
    String? changeType, // باقةٌ غير الحاليّة: 'now' | 'expiry' (الخادم يرفض بلاها CHANGE_TYPE_REQUIRED)
    bool confirmCooloff = false, // تجاوز «تفعيلٌ مكرّر» عند فايبر اكس (FIBERX_COOLOFF) — بتأكيدٍ صريح وحده
    // ── الشركة المُضافة: عدّة أشهر (المشروع الوطنيّ، ١ نوفمبر — مفتاح <name>_months) ──
    int? months, // > 1 وحده يُرسل؛ الخادم يعاين طازجاً ويرفض ما لا تقبله الشركة
    num? expectedCost, // الكلفة التي رآها الوكيل في المعاينة — حارسٌ لا مبلغ (تغيّرت ⇒ 409 PRICE_CHANGED بلا تفعيل)
    // ── «طريق موقع الشحن» (فايبر الجزيرة، ١٤ نوفمبر) ──
    String? cardPin, // رقم بطاقةٍ خارجيّة (٨ خانات) مع method=='card' — يُرسل مع الطلب وحده ولا يُحفظ
    // ── «الحوالات» (٢٣ نوفمبر): «استلمته» للنقديّ والجزئيّ — الكاش لا يُرسل شيئاً (كما كان حرفاً) ──
    PaidVia paidVia = PaidVia.cash,
    // ── «ثمن القسيمة على الوكيل» (٢٩ نوفمبر): مع method=='customer_wallet' وحده — البيع عندنا بـpaymentType كأيّ تفعيل ──
    bool agentPaid = false,
    // ── «عرض الشهرين الخاص» (فايبر الجزيرة، ٢ ديسمبر): الموافقة على طلب المشترك — رقمه، وسعر البيع (null ⇒ الخادم يأخذ مبلغ العرض) ──
    String? offerId,
    int? offerPrice,
    // ── «زيادة الآجل» (٩ ديسمبر): ما عرضته النافذة (0 = لا تسري لهذا النوع أو أُزيلت) — null ⇒ لا يُرسل (الطلب كما كان حرفاً) ──
    int? creditFee,
    // ── «الخصم السريع» (٢٠ ديسمبر): ما كتبه الوكيل بالنافذة للنقديّ (وللجزئيّ الذي يغطّي الاشتراك) — null/0 ⇒ لا يُرسل (الطلب كما كان حرفاً) ──
    int? quickDiscount,
    // ── «ملاحظة العمليّة» (١٩ ديسمبر — OpNotesApi): على هذا التفعيل نفسه — null/فارغ ⇒ لا حقل (الطلب كما كان حرفاً) ──
    String? opNote,
  }) async =>
      (await activateDetailed(
        idx: idx,
        paymentType: paymentType,
        activationData: activationData,
        partialAmount: partialAmount,
        skipAutoWa: skipAutoWa,
        method: method,
        depositPassword: depositPassword,
        rememberDepositPassword: rememberDepositPassword,
        identifier: identifier,
        pin: pin,
        profileId: profileId,
        confirmRepeat: confirmRepeat,
        changeType: changeType,
        confirmCooloff: confirmCooloff,
        months: months,
        expectedCost: expectedCost,
        cardPin: cardPin,
        paidVia: paidVia,
        agentPaid: agentPaid,
        offerId: offerId,
        offerPrice: offerPrice,
        creditFee: creditFee,
        quickDiscount: quickDiscount,
        opNote: opNote,
      ))
          .result;

  /// الأشهر التي تفعّل بها آخر تفعيلٍ ناجح لهذا المشترك (ردّ الخادم `months`) — يُقرأ مرّةً. null = لم يقلها الخادم.
  static int? takeActivatedMonths(String idx) => _activatedMonths.remove(idx);
  static final Map<String, int> _activatedMonths = {};

  /// «الخصم السريع» (٢٠ ديسمبر) الذي أكّده الخادم بآخر تفعيلٍ ناجح لهذا المشترك (ردّه `quick_discount` — بأعلى الردّ للشركات المُضافة
  /// وفايبر اكس، وداخل `data` لساس فور وايرث لنك) — يُقرأ مرّةً. 0 = لم يطبّق خصماً: خادمٌ أقدم يتجاهل الحقل فيفعّل بالسعر الكامل،
  /// والنافذة تقول ذلك صراحةً ولا تطرحه من الوصل. [companyKey] شركة الصفّ في «كل الشركات» (الرقم يتكرّر بين شركتين).
  static int takeAppliedQuickDiscount(String idx, {String? companyKey}) =>
      _appliedQuickDiscount.remove(_quickDiscountKey(companyKey, idx)) ?? 0;
  static final Map<String, int> _appliedQuickDiscount = {};
  static String _quickDiscountKey(String? companyKey, String idx) => '${companyKey ?? ''}|$idx';
  static int _quickDiscountOfBody(Map<String, dynamic> body) {
    final data = body['data'];
    final v = body['quick_discount'] ?? (data is Map ? data['quick_discount'] : null);
    final n = v is num ? v : num.tryParse('${v ?? ''}');
    return n != null && n.isFinite && n > 0 ? n.round() : 0;
  }

  /// معاينة المزوّد لعدّة أشهر (GET /api/v2/subscribers/:idx/activation-quote — للعرض؛ التفعيل يعاين طازجاً على الخادم):
  /// {months, cost, single_month_cost, offers[], offers_discount, monthly_price, price, sale_price_missing, blocked, new_expiration}.
  static Future<({Map<String, dynamic>? data, String? message})> activationQuote(String idx, {required int months, String? profileId}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/activation-quote',
        queryParameters: {'months': months, if (profileId != null && profileId.isNotEmpty) 'profile_id': profileId},
        options: Options(receiveTimeout: const Duration(seconds: 60)),
      );
      final b = r.data ?? const {};
      if (b['success'] != true || b['data'] is! Map) return (data: null, message: b['message']?.toString());
      return (data: Map<String, dynamic>.from(b['data'] as Map), message: null);
    } on DioException catch (e) {
      _log('activation-quote/$idx', e);
      final b = e.response?.data;
      return (data: null, message: b is Map ? b['message']?.toString() : null);
    } catch (e) {
      _log('activation-quote/$idx', e);
      return (data: null, message: null);
    }
  }

  /// [activate] نفسه ومعه ما يحتاجه التجديد الجماعيّ ليحكم «أُكمل أم أقف»:
  /// حالة HTTP، ورمز الساس الخام (`rsp_insufficient_balance`…)، وهل عاد ردٌّ
  /// أصلاً. [ActivateOutcome.result] هو ما يعيده [activate] حرفيّاً.
  ///
  /// [bulk] (التجديد الجماعيّ وحده) = `bulk: true` في الجسم: الخادم يرفض
  /// قبل أن يلمس الساس ما لا يمكن أن ينجح في دفعة — 409
  /// `BULK_ACTIVATE_UNSUPPORTED` (حسابٌ في الساس بلا تفعيلٍ من الرصيد، ايرث
  /// لنك)، ويقول جلسة الساس المنتهية 409 `SAS_SESSION_EXPIRED` لا 401. خادمٌ
  /// أقدم يتجاهلها، والتفعيل المفرد لا يرسلها فيبقى طلبه حرفيّاً كما كان.
  static Future<ActivateOutcome> activateDetailed({
    required String idx,
    required String paymentType,
    required Map<String, dynamic> activationData,
    int? partialAmount,
    bool skipAutoWa = false,
    String method = 'credit',
    String? depositPassword,
    bool rememberDepositPassword = false,
    String? identifier,
    String? pin,
    int? profileId,
    bool confirmRepeat = false,
    bool bulk = false,
    String? changeType,
    bool confirmCooloff = false,
    int? months,
    num? expectedCost,
    String? cardPin,
    PaidVia paidVia = PaidVia.cash,
    bool agentPaid = false,
    String? offerId,
    int? offerPrice,
    int? creditFee,
    int? quickDiscount,
    String? opNote,
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/activate',
        data: {
          'paymentType': paymentType,
          'activationData': activationData,
          if (paymentType == 'partial-cash' && partialAmount != null)
            'partialAmount': partialAmount,
          if (skipAutoWa) 'skipAutoWa': true,
          // غياب method عند الخادم = 'credit' (رصيد). يُرسَل لأيّ طريقة غير credit:
          // يبقى سلوك SAS4 (الرصيد/الكارت) حرفيّاً، ويغطّي deposit/card لايرث لنك.
          if (method != 'credit') 'method': method,
          if (depositPassword != null && depositPassword.isNotEmpty)
            'depositPassword': depositPassword,
          if (rememberDepositPassword &&
              depositPassword != null &&
              depositPassword.isNotEmpty)
            'rememberDepositPassword': true,
          if (identifier != null && identifier.isNotEmpty)
            'identifier': identifier,
          if (pin != null && pin.isNotEmpty) 'pin': pin,
          if (profileId != null) 'profile_id': profileId,
          if (confirmRepeat) 'confirmRepeat': true,
          if (bulk) 'bulk': true,
          if (changeType != null && changeType.isNotEmpty) 'change_type': changeType,
          if (confirmCooloff) 'confirmCooloff': true,
          if (months != null && months > 1) 'months': months,
          if (months != null && months > 1 && expectedCost != null) 'expected_cost': expectedCost,
          // «طريق موقع الشحن»: بطاقةٌ خارجيّة برقمها — للكارت وحده، وغيابه = بطاقات الوكيل في الموقع
          if (method == 'card' && cardPin != null && cardPin.isNotEmpty) 'cardPin': cardPin,
          // «ثمن القسيمة على الوكيل»: من محفظة المشترك ومعه بيعٌ عندنا (نقدي/دين/جزئي) — وغيابه «من رصيده» كما كان حرفاً
          if (agentPaid && method == 'customer_wallet') 'agent_paid': true,
          // «الحوالات»: paid_via (+ اسم «أخرى») مع النقديّ والجزئيّ وحدهما — الآجل لا مال فيه، والكاش {}
          if (paymentType == 'cash' || paymentType == 'partial-cash') ...paidVia.toBody(),
          // «عرض الشهرين الخاص»: الطلب المعلّق بموقع الشحن (يُؤكَّد من محفظة الوكيل هناك) — وسعر البيع إن كتبه
          if (offerId != null && offerId.isNotEmpty) 'offerId': offerId,
          if (offerId != null && offerId.isNotEmpty && offerPrice != null) 'offerPrice': offerPrice,
          // «زيادة الآجل»: ما عرضته النافذة — الخادم يطابقه قبل أيّ نداءٍ للشركة (غيره ⇒ 409 CREDIT_FEE_CHANGED بلا تفعيل)
          if (creditFee != null) 'creditFee': creditFee,
          // «الخصم السريع»: الخادم يقرّره قبل أيّ نداءٍ للشركة (المفتاح، صلاحيّة الموظّف وسقفه، النقديّ) — المرفوض لا يُفعَّل معه شيء
          if (quickDiscount != null && quickDiscount > 0) 'quickDiscount': quickDiscount,
          // «ملاحظة العمليّة»: الخادم يفحصها (≤٣٠٠، وإلّا 422 بلا تنفيذ) ويضعها بسطر هذا التفعيل وحده
          if (opNote != null && opNote.trim().isNotEmpty) 'note': opNote.trim(),
        },
        // الخادم قد ينتظر قفل كارتات الوكيل ثمّ الساس (حتى ٩٠ث للتفعيل نفسه):
        // مهلة الثلاثين كانت تقطع طلباً يكمله الخادم بعدها، فيقول التطبيق
        // «تعذّر» والمشترك تفعّل — وتُغري الضغطة الثانية بكارتٍ ثانٍ.
        options: Options(receiveTimeout: const Duration(seconds: 200)),
      );
      // باسورد الإيداع حُفظ الآن، أو المحفوظ رفضته ايرث لنك فمُسح (saved_cleared).
      if (method == 'deposit') ElDepositPassword.observe(r.data);
      final body = r.data ?? const <String, dynamic>{};
      if (body['success'] == true) ReceiptFacts.capture(idx, body);
      // «الخصم السريع»: ما أكّده الخادم لهذا التفعيل — بلا تأكيدٍ صفر (خادمٌ أقدم يتجاهل الحقل: التفعيل بالسعر الكامل)
      _appliedQuickDiscount[_quickDiscountKey(CompanyRoute.currentKey, idx)] = body['success'] == true ? _quickDiscountOfBody(body) : 0;
      if (body['success'] == true && body['months'] is num) {
        _activatedMonths[idx] = (body['months'] as num).toInt();
      } else {
        _activatedMonths.remove(idx);
      }
      return (
        result: activateResultFromBody(body),
        status: r.statusCode,
        sas4Code: body['sas4_code']?.toString(),
        noReply: false,
        lastUncertain: _lastUncertain(body),
      );
    } on DioException catch (e) {
      _log('activate/$idx', e);
      final body = e.response?.data;
      if (method == 'deposit') ElDepositPassword.observe(body);
      final msg = body is Map ? body['message']?.toString() : null;
      // بلا ردٍّ (مهلة/انقطاع) لا نعرف إن نُفّذ: نتيجةٌ غير مؤكّدة، لا «تعذّر».
      final noReply = e.response == null;
      return (
        result: (
          ok: false,
          message: msg ?? (noReply ? null : 'تعذّر التفعيل'),
          code: body is Map
              ? body['code']?.toString()
              : (noReply ? activateOutcomeUnknown : null),
          wa: null,
          waPreview: null,
          card: null,
          debtWriteFailed: false,
          debtWriteMessage: null,
        ),
        status: e.response?.statusCode,
        sas4Code: body is Map ? body['sas4_code']?.toString() : null,
        noReply: noReply,
        lastUncertain: _lastUncertain(body),
      );
    } catch (e) {
      _log('activate/$idx', e);
      return (
        result: (
          ok: false,
          message: 'تعذّر التفعيل',
          code: null,
          wa: null,
          waPreview: null,
          card: null,
          debtWriteFailed: false,
          debtWriteMessage: null,
        ),
        status: null,
        sas4Code: null,
        noReply: false,
        lastUncertain: false,
      );
    }
  }

  /// نتيجة تفعيلٍ غير مؤكّدة — من الخادم (409) أو مهلةٍ بلا ردّ عندنا.
  static const activateOutcomeUnknown = 'OUTCOME_UNKNOWN';

  /// رموزٌ تعني «ربّما نُفّذ»: لا تُعاد الضغطة قبل مراجعة انتهاء المشترك.
  static const activateUnclearCodes = {
    activateOutcomeUnknown,
    'FIBERX_OUTCOME_UNKNOWN', // فايبر اكس: لا ندري إن تمّ — لا دين سُجّل ولا إعادة عمياء
    'NOT_CONFIRMED',
    'APPLIED_WITH_ERRORS',
    'IN_PROGRESS',
  };

  /// يقرأ جسم ردّ activate — والرفض يصل هنا لا في `on DioException`
  /// (`validateStatus: s < 500`)، فـ`code` يُقرأ من الجسم: `NO_CARDS` (409)
  /// و`CARD_NOT_ALLOWED` (403). و`card` للنجاح وحده.
  @visibleForTesting
  static ActivateResult activateResultFromBody(Map<String, dynamic> body) {
    final ok = body['success'] == true;
    // ايرث لنك: نجاحٌ وخرج المال من الوكيل لكنّ دفترنا لم يُكتب (debt_write.ok
    // == false) — يُبلَّغ ولا يُلغي النجاح. SAS4 لا يرسل الحقل فيبقى false.
    final dw = body['debt_write'];
    final debt = dw is Map ? dw : null;
    final debtFailed = ok && debt != null && debt['ok'] == false;
    return (
      ok: ok,
      message: body['message']?.toString(),
      code: ok ? null : body['code']?.toString(),
      wa: WhatsAppSendInfo.fromMap(body['wa']),
      waPreview: WaPreview.fromMap(body['wa_preview']),
      card: ok ? ActivationCard.fromJson(body['card']) : null,
      debtWriteFailed: debtFailed,
      debtWriteMessage: debtFailed ? debt['message']?.toString() : null,
    );
  }

  /// GET /api/v2/subscribers/:idx/extension-options — the list of
  /// packages this subscriber can extend INTO + current
  /// manager_balance + reward_points_balance. The current profile is
  /// excluded by the backend (you can't extend into the same package).
  /// Each entry: id, name, price, reward_points_required, duration.
  static Future<Map<String, dynamic>?> fetchExtensionOptions(String idx) async =>
      (await fetchExtensionOptionsDetailed(idx)).data;

  /// [fetchExtensionOptions] ومعه [message]: نصّ الخادم حين لم يُجب ساس الشركة ([sasNoReplyMessage]) — يعرضه شيت التمديد
  /// مكان «تعذّر جلب خيارات التمديد» العامّة. null لغير ذلك (السلوك السابق).
  static Future<({Map<String, dynamic>? data, String? message})>
      fetchExtensionOptionsDetailed(String idx) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/extension-options',
      );
      final body = r.data ?? const {};
      if (body['success'] != true) {
        if (!kReleaseMode) {
          debugPrint('🟡 extension-options($idx): success!=true body=$body');
        }
        return (data: null, message: sasNoReplyMessage(body));
      }
      return (data: (body['data'] as Map?)?.cast<String, dynamic>(), message: null);
    } on DioException catch (e) {
      _log('extension-options/$idx', e);
      return (data: null, message: sasNoReplyMessage(e));
    } catch (e) {
      _log('extension-options/$idx', e);
      return (data: null, message: null);
    }
  }

  /// POST /api/v2/subscribers/:idx/extend — extend into a new package.
  /// Method: 'balance' (charge manager wallet) or 'points' (deduct
  /// reward points).
  ///
  /// [confirmRepeat]: يتجاوز حارس التكرار (409 `RECENT_DUPLICATE`) في خادم
  /// البرو — يُرسَل فقط بعد أن يؤكّد المدير الإعادة (كالتجديد). غيابه عند
  /// خادم SAS4 لا يغيّر شيئاً، فالتمديد العاديّ يبقى حرفيّاً كما كان.
  static Future<
      ({
        bool ok,
        String? message,
        String? code,
        WhatsAppSendInfo? wa,
        WaPreview? waPreview
      })> extend({
    required String idx,
    required String profileId,
    required String method, // 'balance' | 'points'
    bool skipAutoWa = false,
    bool confirmRepeat = false,
    String? opNote, // «ملاحظة العمليّة» (١٩ ديسمبر) — null/فارغ ⇒ لا حقل
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/extend',
        data: {
          'profile_id': profileId,
          'method': method,
          if (skipAutoWa) 'skipAutoWa': true,
          if (confirmRepeat) 'confirmRepeat': true,
          if (opNote != null && opNote.trim().isNotEmpty) 'note': opNote.trim(),
        },
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      if (ok) ReceiptFacts.capture(idx, body);
      return (
        ok: ok,
        message: body['message']?.toString(),
        // رمز الرفض حين يصل ردّاً (409 RECENT_DUPLICATE عبر validateStatus<500).
        code: ok ? null : body['code']?.toString(),
        wa: WhatsAppSendInfo.fromMap(body['wa']),
        waPreview: WaPreview.fromMap(body['wa_preview']),
      );
    } on DioException catch (e) {
      _log('extend/$idx', e);
      final body = e.response?.data;
      final msg = body is Map ? body['message']?.toString() : null;
      return (
        ok: false,
        message: msg ?? 'تعذّر التمديد',
        // ورمزه حين يصل رميةً (لو تجاوز validateStatus مستقبلاً).
        code: body is Map ? body['code']?.toString() : null,
        wa: null,
        waPreview: null
      );
    } catch (e) {
      _log('extend/$idx', e);
      return (
          ok: false,
          message: 'تعذّر التمديد',
          code: null,
          wa: null,
          waPreview: null);
    }
  }

  /// «تأكيد رقم المشترك بالواتساب» — فايبر الجزيرة على طريق موقع الشحن (١٤ نوفمبر): الموقع لا يفعّل مشتركاً رقمه غير مؤكَّد
  /// (`pay_rail.requires_otp`) حتى يُرسل رمزاً بالواتساب لرقمه ويُدخل الوكيل الرمز. بلا [code] ⇒ «أرسل الرمز» لـ[phone]
  /// (`POST …/pay-otp/send`)، وبه ⇒ التأكيد (`…/pay-otp/confirm`). الخادم يردّ رفض الموقع بنصّه (4xx) فيُقرأ ولا يُرمى.
  static Future<({bool ok, String? message, String? code})> payOtp(String idx, {String? phone, String? code}) async {
    final send = code == null;
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/pay-otp/${send ? 'send' : 'confirm'}',
        data: send ? {'phone': phone ?? ''} : {'code': code},
        options: Options(validateStatus: (s) => s != null && s < 500),
      );
      final b = r.data ?? const <String, dynamic>{};
      final ok = b['success'] == true;
      return (
        ok: ok,
        message: b['message']?.toString() ?? (ok ? null : (send ? 'تعذّر إرسال الرمز' : 'تعذّر تأكيد الرمز')),
        code: ok ? null : b['code']?.toString(),
      );
    } on DioException catch (e) {
      _log('pay-otp/$idx', e);
      final b = e.response?.data;
      return (
        ok: false,
        message: (b is Map ? b['message']?.toString() : null) ?? 'تعذّر الوصول لموقع الشحن الآن — أعد المحاولة',
        code: b is Map ? b['code']?.toString() : null,
      );
    } catch (e) {
      _log('pay-otp/$idx', e);
      return (ok: false, message: 'تعذّر الوصول لموقع الشحن الآن — أعد المحاولة', code: null);
    }
  }

  /// POST /api/v2/subscribers/:idx/disconnect — يفصل جلسة المشترك الحيّة.
  /// الـbackend يلتقط acctsessionid عبر /index/online ثم يستدعي
  /// /user/disconnect/acctid/{acctid} لأن SAS4 يحتاج acctid لا الـidx.
  /// مطابق سلوك v1 toggle-enabled disconnect step (server.js:10256+).
  static Future<({bool ok, String? message})> disconnect(String idx) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/disconnect',
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      return (ok: ok, message: body['message']?.toString());
    } on DioException catch (e) {
      _log('v2 disconnect/$idx', e);
      final body = e.response?.data;
      final msg = body is Map ? body['message']?.toString() : null;
      return (ok: false, message: msg ?? 'تعذّر الفصل');
    } catch (e) {
      _log('v2 disconnect/$idx', e);
      return (ok: false, message: 'تعذّر الفصل');
    }
  }

  /// GET /api/reports/account-statement — financial movements for a
  /// single subscriber. Mirrors v1's _SubscriberMovementsSheet load,
  /// hitting the same endpoint with a 5-year wide window so the sheet
  /// can show full history without paging. Returns the raw transaction
  /// rows for the sheet to group/render; null on auth or network
  /// failure so the caller can branch to an error state.
  ///
  /// Each row carries: action_type / action_description (or description)
  /// / action_data / target_name / admin_name / amount / created_at.
  ///
  /// [from] (٢٦ نوفمبر — «كشف حساب» يوزرٍ فري من بداية حامله): بدل نافذة السنوات الخمس.
  /// أنواع «سجل الحركات» (١٢ ديسمبر — المالك: «سجل الحركات هنا لا يظهر حركات فصل وتشغيل»): الحركات الماليّة كما كان الكشف
  /// يطلبها افتراضاً، ومعها عمليّات الحال (تشغيل · تعطيل · فصل) — مسجَّلةٌ بالخادم أصلاً والكشف كان يطلب الماليّة وحدها.
  /// خادمٌ لا يعرف نوعاً يتجاهله فيبقى كشفه كما كان.
  static const movementMoneyTypes = ['SUBSCRIBER_ACTIVATE', 'SUBSCRIBER_EXTEND', 'DEBT_PAY', 'BALANCE_ADD', 'BALANCE_DEDUCT'];
  static const movementStateTypes = ['SUBSCRIBER_ENABLE', 'SUBSCRIBER_DISABLE', 'SUBSCRIBER_DISCONNECT'];

  static Future<List<Map<String, dynamic>>?> loadMovements({
    required String username,
    String? idx,
    DateTime? from,
  }) async {
    // «كل الشركات»: النداء الموجَّه بتوكن الحساب ومفتاح الشركة (المعترض يحذف Authorization) — لا يلزمه توكن جلسة مفتوحة.
    final token = await AuthStorage.readToken();
    if (token == null && CompanyRoute.currentKey == null) return null;
    final now = DateTime.now();
    final start = from ?? DateTime(now.year - 5, now.month, now.day);
    String fmt(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/reports/account-statement',
        queryParameters: {
          'username': username,
          if (idx != null) 'user_id': idx,
          'date_from': '${fmt(start)} 00:00:00',
          'date_to': '${fmt(now)} 23:59:59',
          'action_types': [...movementMoneyTypes, ...movementStateTypes].join(','),
        },
        options: token == null ? null : Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final body = r.data ?? const {};
      if (body['success'] != true) {
        _log('account-statement', 'success!=true body=$body');
        return null;
      }
      final data = body['data'] as Map?;
      final txs = (data?['transactions'] as List?) ?? const [];
      return txs.whereType<Map>().map(Map<String, dynamic>.from).toList();
    } on DioException catch (e) {
      _log('account-statement', e);
      return null;
    } catch (e) {
      _log('account-statement', e);
      return null;
    }
  }

  /// GET /api/v2/subscribers/:idx/password — fetches the cleartext
  /// password from SAS4's /user/overview/:idx endpoint (the regular
  /// /user/:idx response hides it). Matches what the v2 web edit
  /// modal does. Backend requires subscribers.edit permission so
  /// view-only admins won't accidentally see passwords.
  ///
  /// Returns null on permission failure / network issue — the edit
  /// sheet then keeps the password field empty so the admin can
  /// still set a new value.
  static Future<String?> fetchPassword(String idx) async =>
      (await fetchPasswordDetailed(idx)).password;

  /// [fetchPassword] بحاله: [ok] = ردٌّ ناجح (وقد تكون كلمة السرّ فارغة)، و[message] نصّ الخادم حين لم يُجب ساس الشركة
  /// ([sasNoReplyMessage]) — بطاقة المشترك تعرضه مكان مؤشّرٍ يدور بلا نهاية، وشيت التعديل تحت الحقل. [unsupported] = شركته لا
  /// تعرض كلمة المرور أصلاً (`PROVIDER_UNSUPPORTED` — شركةٌ مُضافة بلا قدرتها): ليس عطلاً يُعاد، فخانتها تختفي.
  static Future<({bool ok, String? password, String? message, bool unsupported})>
      fetchPasswordDetailed(String idx) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/password',
      );
      final body = r.data ?? const {};
      if (body['success'] != true) {
        return (ok: false, password: null, message: sasNoReplyMessage(body), unsupported: body['code'] == 'PROVIDER_UNSUPPORTED');
      }
      final data = body['data'] as Map?;
      return (ok: true, password: data?['password']?.toString(), message: null, unsupported: false);
    } on DioException catch (e) {
      _log('v2/subscribers/$idx/password', e);
      // (ردود 4xx — ومنها 409 `PROVIDER_UNSUPPORTED` — تصل ردّاً لا استثناءً: validateStatus < 500؛ هنا الشبكة و5xx وحدهما)
      return (ok: false, password: null, message: sasNoReplyMessage(e), unsupported: false);
    } catch (e) {
      _log('v2/subscribers/$idx/password', e);
      return (ok: false, password: null, message: null, unsupported: false);
    }
  }

  /// GET /api/v2/managers — list of all sub-managers visible to the
  /// logged-in admin. Used by the super-admin "تابع إلى" picker on
  /// the add + edit subscriber sheets. Returns null on auth /
  /// permission failure so the caller can hide the picker.
  ///
  /// 2026-08-26: نحمل firstname/lastname خام بدل displayName مسبَق-التسلسل.
  /// السبب: SAS4 كثيراً يخزّن firstname=lastname=username (نموذج الإنشاء
  /// يعبّئها بنفس الـusername)، فـ"admin@ota6 admin@ota6 (admin@ota6)"
  /// كان يظهر ٣ مرات. الآن الـUI يقرّر التنسيق (اسم رئيسي + username
  /// ثانوي بلون مختلف عند اختلافهما).
  static Future<
          List<({int id, String username, String firstname, String lastname})>?>
      loadManagers() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/managers',
      );
      final body = r.data ?? const {};
      if (body['success'] != true) return null;
      final list = (body['data'] as List?) ?? const [];
      final out =
          <({int id, String username, String firstname, String lastname})>[];
      for (final row in list) {
        if (row is! Map) continue;
        final rawId = row['id'];
        final id = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
        if (id == null) continue;
        final username = (row['username'] ?? '').toString();
        out.add((
          id: id,
          username: username,
          firstname: (row['firstname'] ?? '').toString().trim(),
          lastname: (row['lastname'] ?? '').toString().trim(),
        ));
      }
      out.sort((a, b) => a.username.compareTo(b.username));
      return out;
    } on DioException catch (e) {
      _log('v2/managers', e);
      return null;
    } catch (e) {
      _log('v2/managers', e);
      return null;
    }
  }

  /// POST /api/v2/subscribers — create a new subscriber. Backend
  /// wraps the SAS4 /user create endpoint so we don't have to deal
  /// with payload encryption client-side. `parent_id` is required;
  /// admins typically pass their own adminId unless they're managing
  /// a sub-admin's subscriber tree.
  ///
  /// [parentId] null = بلا `parent_id`: الشركات المُضافة (نبض، AccessGate…) تُنشئ المشترك تحت حساب الجلسة نفسه، ومعرّفها
  /// نصّيّ (`accessgate:admin@kdm`) لا رقم مديرٍ في الساس (٣١ أكتوبر — كان النموذج يقف «تعذّر تحديد المدير الأصلي»).
  /// [firstDiscount] «خصم أوّل تفعيل» (٢٩ نوفمبر — الخادم يفحص الصلاحيّة والمفتاح قبل الإنشاء): بالدينار، null ⇒ الطلب كما كان حرفاً.
  /// [warning]: أُضيف المشترك لكنّ الخصم لم يُحفظ (firstDiscountSaveWarning) — يُقال صراحةً.
  static Future<({bool ok, String? message, String? warning})> createSubscriber({
    required String username,
    required String password,
    required int profileId,
    required int? parentId,
    String? firstname,
    String? lastname,
    String? phone,
    String? expiration,
    int? firstDiscount,
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/subscribers',
        data: {
          'username': username,
          'password': password,
          'profile_id': profileId,
          if (parentId != null) 'parent_id': parentId,
          if (firstname != null && firstname.isNotEmpty) 'firstname': firstname,
          if (lastname != null && lastname.isNotEmpty) 'lastname': lastname,
          if (phone != null && phone.isNotEmpty) 'phone': phone,
          if (expiration != null && expiration.isNotEmpty)
            'expiration': expiration,
          if (firstDiscount != null && firstDiscount > 0) 'first_discount': firstDiscount,
        },
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      return (ok: ok, message: body['message']?.toString(), warning: ok ? firstDiscountSaveWarning(body) : null);
    } on DioException catch (e) {
      _log('v2/subscribers (POST)', e);
      final body = e.response?.data;
      final msg = body is Map ? body['message']?.toString() : null;
      return (ok: false, message: msg ?? 'تعذّر إضافة المشترك', warning: null);
    } catch (e) {
      _log('v2/subscribers (POST)', e);
      return (ok: false, message: 'تعذّر إضافة المشترك', warning: null);
    }
  }

  /// PUT /api/v2/subscribers/:idx — partial update. Only fields
  /// present in the args land in the body so the backend only
  /// touches what actually changed (rename, package change, name,
  /// phone, password). Returns a structured result so the caller
  /// can show the backend's specific rejection message.
  ///
  /// [changeType] — متى تتغيّر الباقة في SAS4 (خيار الساس نفسه، ١٨ أكتوبر):
  /// `'immediate'` «حالاً» أو `'schedule'` «عند انتهاء الاشتراك». يُرسَل مع
  /// [profileId] وحده؛ غيابه عند الخادم = immediate (سلوك التطبيقات القديمة).
  /// ولا يُرسَل لايرث لنك (قاعدتها canChangeAccount).
  ///
  /// [code] رمز الرفض من الخادم إن أرسله — `PACKAGE_CHANGE_ACTIVE_FORBIDDEN`
  /// (صلاحيّة الساس لا تسمح بتغيير باقة الفعّال) · `PACKAGE_CHANGE_FORBIDDEN`
  /// (ولا باقة أيّ مشترك) · `PACKAGE_CHANGE_REJECTED` · `PENDING_CANCEL_FAILED`
  /// (مجدولٌ سابق تعذّر إلغاؤه) · `PACKAGE_CHANGE_UNCONFIRMED` (لا ردّ حاسم من الساس —
  /// تأكّد قبل الإعادة) · `SCHEDULE_WITH_DATE_EDIT`؛ وقد يكون تغيير الاسم قبلها قد حُفظ
  /// (الرسالة تقوله). و[pendingCancelled] = الخادم ألغى المجدول السابق قبل أن يُرفض الجديد
  /// (فلم يعد عند الساس — يزول سطر «مجدول»).
  /// و[data] جسم النجاح — `change_type` (ما نُفِّذ فعلاً) و`expiration_kept`.
  static Future<
      ({
        bool ok,
        String? message,
        String? code,
        Map<String, dynamic>? data,
        bool pendingCancelled,
      })> updateSubscriber({
    required String idx,
    String? username,
    String? password,
    String? firstname,
    String? lastname,
    String? phone,
    int? profileId,
    String? changeType,
    int? parentId,
    String? expiration,
  }) async {
    final body = <String, dynamic>{};
    if (username != null) body['username'] = username;
    if (password != null && password.isNotEmpty) {
      body['password'] = password;
    }
    if (firstname != null) body['firstname'] = firstname;
    if (lastname != null) body['lastname'] = lastname;
    if (phone != null) body['phone'] = phone;
    if (profileId != null) {
      body['profile_id'] = profileId;
      if (changeType != null && changeType.isNotEmpty) {
        body['change_type'] = changeType;
      }
    }
    // parent_id + expiration — super-admin only on the client side
    // (UI gated by AuthStorage.readIsSuperAdmin). Backend doesn't
    // care; if a non-super tries to send them and SAS4 rejects, the
    // structured error message surfaces in the snackbar.
    if (parentId != null) body['parent_id'] = parentId;
    if (expiration != null && expiration.isNotEmpty) {
      body['expiration'] = expiration;
    }
    if (body.isEmpty) {
      return (
        ok: true,
        message: 'لا توجد تغييرات',
        code: null,
        data: null,
        pendingCancelled: false,
      );
    }
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx',
        data: body,
      );
      final data = r.data ?? const {};
      final ok = data['success'] == true;
      final payload = data['data'];
      return (
        ok: ok,
        message: data['message']?.toString(),
        code: data['code']?.toString(),
        data: payload is Map ? payload.cast<String, dynamic>() : null,
        pendingCancelled: data['pending_cancelled'] == true,
      );
    } on DioException catch (e) {
      _log('v2/subscribers/$idx (PUT)', e);
      final body = e.response?.data;
      final msg = body is Map ? body['message']?.toString() : null;
      final code = body is Map ? body['code']?.toString() : null;
      return (
        ok: false,
        message: msg ?? 'تعذّر التعديل',
        code: code,
        data: null,
        pendingCancelled: body is Map && body['pending_cancelled'] == true,
      );
    } catch (e) {
      _log('v2/subscribers/$idx (PUT)', e);
      return (
        ok: false,
        message: 'تعذّر التعديل',
        code: null,
        data: null,
        pendingCancelled: false,
      );
    }
  }

  /// POST /api/v2/subscribers/:idx/cancel-profile-change — يلغي تغيير باقةٍ
  /// **مجدولاً** («عند انتهاء الاشتراك») كزرّ «Cancel» في لوحة الساس نفسها
  /// (`user/cancelProfileChange`). بلا مال، ولا يمسّ الباقة الحاليّة ولا التاريخ.
  /// الصلاحيّة عند الخادم `subscribers.edit` كالتعديل. و[cancelled] = false حين
  /// لم يكن عند الساس مجدولٌ أصلاً (نجاحٌ بلا شيء) — null إن لم يقله الخادم.
  static Future<({bool ok, String? message, bool? cancelled})>
      cancelProfileChange(String idx) async {
    const fallback = 'تعذّر إلغاء تغيير الباقة المجدول';
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/cancel-profile-change',
        data: const <String, dynamic>{},
      );
      final data = r.data ?? const {};
      final ok = data['success'] == true;
      final payload = data['data'];
      final cancelled = payload is Map ? payload['cancelled'] : null;
      return (
        ok: ok,
        message: data['message']?.toString() ?? (ok ? null : fallback),
        cancelled: cancelled is bool ? cancelled : null,
      );
    } on DioException catch (e) {
      _log('v2/subscribers/$idx/cancel-profile-change', e);
      final body = e.response?.data;
      final msg = body is Map ? body['message']?.toString() : null;
      return (ok: false, message: msg ?? fallback, cancelled: null);
    } catch (e) {
      _log('v2/subscribers/$idx/cancel-profile-change', e);
      return (ok: false, message: fallback, cancelled: null);
    }
  }

  // ═══════════ المشروع الوطنيّ: «تغيير الباقة» من «تعديل» (٦ ديسمبر — الخادم 294d6ff2) ═══════════

  /// GET /api/v2/subscribers/:idx/profile-change — حال تغيير الباقة الآن (الباقة، الفعّال، المجدول). للوطنيّ يحمل
  /// `paid_change` («حالاً» عبر «تفعيل»، و«عند الانتهاء» المدفوع يوم يبدأ). null = تعذّر (المهلة 20 ث — البوّابة بطيئة أحياناً).
  static Future<Map<String, dynamic>?> fetchProfileChange(String idx) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/profile-change',
        options: Options(receiveTimeout: const Duration(seconds: 20)),
      );
      final body = r.data ?? const {};
      final d = body['data'];
      return body['success'] == true && d is Map ? d.cast<String, dynamic>() : null;
    } on DioException catch (e) {
      _log('v2/subscribers/$idx/profile-change', e);
      return null;
    } catch (e) {
      _log('v2/subscribers/$idx/profile-change', e);
      return null;
    }
  }

  /// GET /api/v2/subscribers/:idx/plan-schedule?profile_id= — معاينة «عند الانتهاء»: الموعدان، سعر البيع، الكلفة يوم
  /// تبدأ، ورصيد المحفظة. لا يكتب شيئاً. [message] = نصّ الخادم حين يرفض (مجدولٌ آخر، لا سعر بيع…).
  static Future<({Map<String, dynamic>? data, String? message, String? code})> fetchPlanScheduleQuote(
      String idx, String profileId) async {
    const fallback = 'تعذّر قراءة السعر وموعد البدء الآن';
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/plan-schedule',
        queryParameters: {'profile_id': profileId},
        options: Options(receiveTimeout: const Duration(seconds: 30)),
      );
      final body = r.data ?? const {};
      final d = body['data'];
      if (body['success'] == true && d is Map) return (data: d.cast<String, dynamic>(), message: null, code: null);
      return (data: null, message: body['message']?.toString() ?? fallback, code: body['code']?.toString());
    } on DioException catch (e) {
      _log('v2/subscribers/$idx/plan-schedule (GET)', e);
      final body = e.response?.data;
      return (
        data: null,
        message: (body is Map ? body['message']?.toString() : null) ?? fallback,
        code: body is Map ? body['code']?.toString() : null,
      );
    } catch (e) {
      _log('v2/subscribers/$idx/plan-schedule (GET)', e);
      return (data: null, message: fallback, code: null);
    }
  }

  /// POST /api/v2/subscribers/:idx/plan-schedule — يجدول «عند الانتهاء» عند البوّابة. لا مال الآن: البيع/الدين والكلفة يوم
  /// يبدأ. نتيجةٌ لم تتأكّد (مهلةٌ بعد الإرسال، أو `OUTCOME_UNKNOWN` من الخادم) ⇒ [code] = `OUTCOME_UNKNOWN` — لا «فشل» ولا
  /// إعادة: يُقرأ الحال من جديد.
  static Future<({bool ok, String? message, String? code, Map<String, dynamic>? data})> schedulePlanChange({
    required String idx,
    required String profileId,
    required String paymentType,
    int? partialAmount,
  }) async {
    const fallback = 'تعذّر جدولة تغيير الباقة';
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/plan-schedule',
        data: {
          'profile_id': int.tryParse(profileId) ?? profileId,
          'paymentType': paymentType,
          if (paymentType == 'partial-cash' && partialAmount != null) 'partialAmount': partialAmount,
        },
        options: Options(receiveTimeout: const Duration(seconds: 90)),
      );
      final body = r.data ?? const {};
      final d = body['data'];
      return (
        ok: body['success'] == true,
        message: body['message']?.toString() ?? (body['success'] == true ? null : fallback),
        code: body['code']?.toString(),
        data: d is Map ? d.cast<String, dynamic>() : null,
      );
    } on DioException catch (e) {
      _log('v2/subscribers/$idx/plan-schedule (POST)', e);
      final body = e.response?.data;
      // أُرسل ولم يصل ردّه (مهلة الردّ/الإرسال، أو انقطاعٌ بعد الإرسال) ⇒ مجهول. تعذّر الاتصال أصلاً (connectionError /
      // connectionTimeout) لم يُرسل شيئاً ⇒ فشلٌ صريح.
      final lost = e.response == null &&
          (e.type == DioExceptionType.receiveTimeout ||
              e.type == DioExceptionType.sendTimeout ||
              e.type == DioExceptionType.unknown);
      if (lost) {
        // الطلب قد وصل والجدولة قد سُجّلت — لا يُقال «فشل»
        return (
          ok: false,
          message: 'لم يتأكّد إن جُدول التغيير — افتح «تعديل» المشترك بعد دقيقة قبل أيّ إعادة (لا دين الآن)',
          code: 'OUTCOME_UNKNOWN',
          data: null,
        );
      }
      return (
        ok: false,
        message: (body is Map ? body['message']?.toString() : null) ?? fallback,
        code: body is Map ? body['code']?.toString() : null,
        data: null,
      );
    } catch (e) {
      _log('v2/subscribers/$idx/plan-schedule (POST)', e);
      return (ok: false, message: fallback, code: null, data: null);
    }
  }

  /// POST /api/v2/subscribers/:idx/pay-debt — apply a payment against
  /// the subscriber's debt. `comment` is optional and appears in the
  /// activity log + receipt. Mirrors v1's payDebt provider.
  ///
  /// Response carries an extra `wa` field with the WhatsApp send
  /// result ({sent, reason}) so the sheet can surface a secondary
  /// snackbar if the admin's feature is on but the send failed
  /// (e.g. واتساب غير متصل). reasons like 'feature_off' or
  /// 'notifications_disabled' stay silent — admin intentionally
  /// disabled them.
  static Future<
      ({
        bool ok,
        String? message,
        WhatsAppSendInfo? wa,
        WaPreview? waPreview
      })> payDebt({
    required String idx,
    required double amount,
    String? comment,
    bool skipAutoWa = false,

    /// «سدّد كامل الدين» — يُرسَل علَماً لا مبلغاً.
    ///
    /// ⚠️ والفرق جوهريّ لا تجميليّ: المبلغ المحسوب في التطبيق مأخوذٌ
    /// من كائنٍ قد يكون قديماً (كاش الذاكرة ٤٥ ثانية، وكاش القرص حتّى
    /// ثلاثة أيّام). فلو سدّد الزبون ١٠٬٠٠٠ عند الموظّف ثمّ ضغط المدير
    /// «كامل الدين» على لقطةٍ تقول ١٥٬٠٠٠ — قُبض ١٠٬٠٠٠ زائدةً.
    ///
    /// أمّا العلَم فيجعل الخادم يقرأ الدين **حيّاً من الساس** ويسدّده
    /// بالضبط. فالزيادة تصير مستحيلةً رياضيّاً لا مُضيَّقةً.
    bool payAll = false,

    /// «الحوالات» (٢٣ نوفمبر): «استلمته» — الكاش لا يُرسل شيئاً (كما كان حرفاً)، والحوالة paid_via (+ اسم «أخرى»).
    PaidVia paidVia = PaidVia.cash,

    /// «تاريخ العمليّة» (٥ ديسمبر): ISO بالثواني ([OpDate.opAtOf]) — null = الآن (لا يُرسل شيء، كما كان حرفاً).
    String? opAt,

    /// «تسديد بخصم» (٧ ديسمبر): [PayDiscount.body] — `discount` أو `discountRest`؛ فارغٌ = بلا خصم (الطلب كما كان حرفاً).
    Map<String, Object> discount = const {},
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/pay-debt',
        data: {
          // ⚠️ لا نرسل الاثنين: الخادم يُفضّل `payAll` ويتجاهل المبلغ،
          //    لكنّ إرسال رقمٍ لا يُقرأ يُضلّل من يقرأ السجلّ لاحقاً.
          if (payAll) 'payAll': true else 'amount': amount,
          if (comment != null && comment.isNotEmpty) 'comment': comment,
          if (skipAutoWa) 'skipAutoWa': true,
          ...paidVia.toBody(),
          if (opAt != null) 'op_at': opAt,
          ...discount,
        },
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      if (ok) ReceiptFacts.capture(idx, body);
      return (
        ok: ok,
        message: body['message']?.toString(),
        wa: WhatsAppSendInfo.fromMap(body['wa']),
        waPreview: WaPreview.fromMap(body['wa_preview']),
      );
    } on DioException catch (e) {
      _log('pay-debt/$idx', e);
      final body = e.response?.data;
      final msg = body is Map ? body['message']?.toString() : null;
      return (
        ok: false,
        message: msg ?? 'تعذّر التسديد',
        wa: null,
        waPreview: null,
      );
    } catch (e) {
      _log('pay-debt/$idx', e);
      return (ok: false, message: 'تعذّر التسديد', wa: null, waPreview: null);
    }
  }

  /// «هل أُرسلت رسالة العمليّة؟» — GET /api/v2/subscribers/:idx/op-wa?op=pay|activate|extend&age_ms=<كم مضى على ضغط الزرّ>.
  ///
  /// العمليّة تردّ فور ثبوتها ولا تنتظر الإشعار (الخادم ١٧ نوفمبر)، فنتيجته قد لا تكون في ردّها: تُقرأ من هنا بعد ثوانٍ.
  /// [OpWaRead.state]: `sent` · `failed` · `skipped` (والسبب في `reason`) · `pending` (لم ينتهِ بعد) · `none` (لا إشعار
  /// لهذه العمليّة). `age_ms` فرقٌ بساعة الهاتف نفسها لا وقتٌ مطلق — ساعةٌ خاطئة لا تضرّ.
  ///
  /// `null` = ردٌّ لا يُقرأ (رفض، خادمٌ بلا المسار) ⇒ لا يُعاد السؤال. [OpWaRead.unreachable] = لم يصل ردٌّ أصلاً (شبكة) ⇒
  /// يجوز السؤال ثانيةً. قراءةٌ وحدها — لا تُرسل شيئاً ولا تغيّر شيئاً.
  static Future<OpWaRead?> opWa(String idx, {required String op, required int ageMs}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/subscribers/${Uri.encodeComponent(idx)}/op-wa',
        queryParameters: {'op': op, 'age_ms': ageMs < 0 ? 0 : ageMs},
        options: Options(receiveTimeout: const Duration(seconds: 12)),
      );
      final body = r.data ?? const <String, dynamic>{};
      final data = body['data'];
      if (body['success'] != true || data is! Map) return null;
      final state = data['state']?.toString() ?? '';
      if (!OpWaRead.states.contains(state)) return null;
      final reason = data['reason']?.toString();
      return OpWaRead(state, reason == null || reason.isEmpty ? null : reason);
    } on DioException catch (e) {
      _log('op-wa/$idx', e);
      return e.response == null ? OpWaRead.unreachable : null;
    } catch (e) {
      _log('op-wa/$idx', e);
      return null;
    }
  }

  /// POST /api/v2/subscribers/:idx/add-debt — push the subscriber's
  /// balance further into negative. Mirrors v1's addDebt provider.
  static Future<({bool ok, String? message})> addDebt({
    required String idx,
    required double amount,
    String? comment,

    /// «تاريخ العمليّة» — كالتسديد.
    String? opAt,
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/add-debt',
        data: {
          'amount': amount,
          if (comment != null && comment.isNotEmpty) 'comment': comment,
          if (opAt != null) 'op_at': opAt,
        },
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      return (ok: ok, message: body['message']?.toString());
    } on DioException catch (e) {
      _log('add-debt/$idx', e);
      final body = e.response?.data;
      final msg = body is Map ? body['message']?.toString() : null;
      return (ok: false, message: msg ?? 'تعذّر إضافة الدين');
    } catch (e) {
      _log('add-debt/$idx', e);
      return (ok: false, message: 'تعذّر إضافة الدين');
    }
  }

  /// POST /api/v2/subscribers/:idx/add-credit — عكس «إضافة الدين»: يزيد
  /// رصيد المشترك (الموجب = دائن). مرآةُ [addDebt].
  ///
  /// [creditKind] (١٧ نوفمبر): `cash` = مقدّمٌ استُلم نقداً (يدخل الصندوق والنقد المُستلم)، `comp` = تعويضٌ بلا نقد —
  /// الخادم يرفض غيرهما 400؛ والنسخ الأقدم بلاه تُعدّ «نقداً» عنده.
  static Future<({bool ok, String? message})> addCredit({
    required String idx,
    required double amount,
    required String creditKind,
    String? comment,

    /// «الحوالات» (٢٣ نوفمبر): «استلمته» تحت «استلمت المبلغ» وحده — التعويض بلا مالٍ فلا طريقة له (الخادم يرفضهما معاً).
    PaidVia paidVia = PaidVia.cash,

    /// «تاريخ العمليّة» — كالتسديد.
    String? opAt,
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/add-credit',
        data: {
          'amount': amount,
          'credit_kind': creditKind,
          if (comment != null && comment.isNotEmpty) 'comment': comment,
          if (creditKind == 'cash') ...paidVia.toBody(),
          if (opAt != null) 'op_at': opAt,
        },
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      return (ok: ok, message: body['message']?.toString());
    } on DioException catch (e) {
      _log('add-credit/$idx', e);
      final body = e.response?.data;
      final msg = body is Map ? body['message']?.toString() : null;
      return (ok: false, message: msg ?? 'تعذّر إضافة الرصيد');
    } catch (e) {
      _log('add-credit/$idx', e);
      return (ok: false, message: 'تعذّر إضافة الرصيد');
    }
  }

  /// GET /api/v2/subscribers/:idx/transfer-targets — المدراء الفرعيّون المتاحون
  /// لنقل مشترك EarthLink إليهم + الحاليّ (بوّابة الإدارة admin.earthlink.iq).
  /// للمالك وحده؛ [portalPassword] اختياريّةٌ إن اختلفت كلمة مرور البوّابة.
  static Future<({bool ok, String? current, List<String> targets, String? code, String? message})>
      getTransferTargets({required String idx, String? portalPassword}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/transfer-targets',
        queryParameters: {
          if (portalPassword != null && portalPassword.isNotEmpty)
            'portal_password': portalPassword,
        },
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      final data = body['data'];
      final cur = data is Map ? data['current']?.toString() : null;
      final raw = data is Map ? data['targets'] : null;
      final targets = raw is List
          ? raw.map((e) => e.toString()).where((s) => s.isNotEmpty).toList()
          : <String>[];
      return (
        ok: ok,
        current: cur,
        targets: targets,
        code: body['code']?.toString(),
        message: body['message']?.toString()
      );
    } on DioException catch (e) {
      _log('transfer-targets/$idx', e);
      final body = e.response?.data;
      final code = body is Map ? body['code']?.toString() : null;
      final msg = body is Map ? body['message']?.toString() : null;
      return (
        ok: false,
        current: null,
        targets: <String>[],
        code: code,
        message: msg ?? 'تعذّر جلب قائمة المدراء الفرعيّين'
      );
    } catch (e) {
      _log('transfer-targets/$idx', e);
      return (
        ok: false,
        current: null,
        targets: <String>[],
        code: null,
        message: 'تعذّر جلب قائمة المدراء الفرعيّين'
      );
    }
  }

  /// POST /api/v2/subscribers/:idx/transfer — نقل مشترك EarthLink للمدير الفرعيّ
  /// المختار (بوّابة الإدارة، تحقّقٌ بعديٌّ على الخادم). للمالك وحده.
  static Future<({bool ok, bool changed, String? code, String? message})>
      transferSubscriber({
    required String idx,
    required String target,
    String? portalPassword,
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/transfer',
        data: {
          'target': target,
          if (portalPassword != null && portalPassword.isNotEmpty)
            'portal_password': portalPassword,
        },
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      return (
        ok: ok,
        changed: body['changed'] == true,
        code: body['code']?.toString(),
        message: body['message']?.toString()
      );
    } on DioException catch (e) {
      _log('transfer/$idx', e);
      final body = e.response?.data;
      final code = body is Map ? body['code']?.toString() : null;
      final msg = body is Map ? body['message']?.toString() : null;
      return (
        ok: false,
        changed: false,
        code: code,
        message: msg ?? 'تعذّر نقل المشترك'
      );
    } catch (e) {
      _log('transfer/$idx', e);
      return (ok: false, changed: false, code: null, message: 'تعذّر نقل المشترك');
    }
  }

  /// POST /api/v2/subscribers/:idx/discount — set or remove the
  /// subscriber's package discount. amount=0 removes the current
  /// discount. Returns the same success envelope as pay/add debt.
  static Future<({bool ok, String? message})> setDiscount({
    required String idx,
    required double amount,
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/discount',
        data: {'amount': amount},
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      return (ok: ok, message: body['message']?.toString());
    } on DioException catch (e) {
      _log('discount/$idx', e);
      final body = e.response?.data;
      final msg = body is Map ? body['message']?.toString() : null;
      return (ok: false, message: msg ?? 'تعذّر حفظ الخصم');
    } catch (e) {
      _log('discount/$idx', e);
      return (ok: false, message: 'تعذّر حفظ الخصم');
    }
  }

  /// POST /api/v2/subscribers/:idx/toggle-enabled — enable or disable
  /// the subscriber's SAS4 account. On disable the backend ALSO sends
  /// a RADIUS disconnect for any live session (so the user gets
  /// kicked off the network immediately, not just blocked from the
  /// next reconnect). The legacy /api/subscribers/{id}/toggle path
  /// used here previously doesn't exist on this backend; the call
  /// silently failed which is why bulk/single disable did nothing.
  static Future<bool> toggle(String id, {required bool enable}) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/subscribers/$id/toggle-enabled',
        data: {'enabled': enable},
      );
      return r.data?['success'] == true;
    } on DioException catch (e) {
      _log('v2/subscribers/$id/toggle-enabled', e);
      return false;
    } catch (e) {
      _log('v2/subscribers/$id/toggle-enabled', e);
      return false;
    }
  }

  /// كـ[toggle] لمشتركٍ واحد مع ما يقوله الخادم: رسالته العربيّة عند الرفض (409 — «الاشتراك منتهٍ — البوّابة لا تعلّق المنتهي…»،
  /// «عمليّات تعليق كثيرة…»، «ما نعرف…»)، و`unchanged` حين كان المشترك على الحال المطلوبة أصلاً (المشروع الوطنيّ، ١ نوفمبر —
  /// الفحص المسبق لا يرسل شيئاً). الرفض يصل جسماً لا استثناءً (validateStatus < 500)، و5xx/انقطاعٌ ⇒ رسالة الخادم إن وُجدت.
  static Future<({bool ok, bool unchanged, String? message, String? code})> toggleResult(String id,
      {required bool enable}) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/subscribers/$id/toggle-enabled',
        data: {'enabled': enable},
      );
      return toggleResultOf(r.data);
    } on DioException catch (e) {
      _log('v2/subscribers/$id/toggle-enabled', e);
      // لم يغادر الهاتف حتى بعد إعادات [NetRetryInterceptor] (النتّ مقطوعٌ أطول من سقفها) ⇒ لا شيء نُفّذ — يُقال صراحةً،
      // لا «تعذّر التشغيل» العامّة (فيديو ١٦ ديسمبر).
      if (NetRetry.neverSent(e)) {
        return (ok: false, unchanged: false, message: NetRetry.notSentText, code: 'NOT_SENT');
      }
      final b = e.response?.data;
      return toggleResultOf(b is Map ? b : null);
    } catch (e) {
      _log('v2/subscribers/$id/toggle-enabled', e);
      return (ok: false, unchanged: false, message: null, code: null);
    }
  }

  /// جسم ردّ toggle-enabled ⇒ النتيجة (للاختبار أيضاً).
  @visibleForTesting
  static ({bool ok, bool unchanged, String? message, String? code}) toggleResultOf(Map? b) {
    final ok = b?['success'] == true;
    final d = b?['data'];
    final m = b?['message']?.toString().trim();
    return (
      ok: ok,
      unchanged: ok && d is Map && d['unchanged'] == true,
      message: !ok && m != null && m.isNotEmpty && m.length <= 240 ? m : null,
      code: b?['code']?.toString(),
    );
  }

  /// 2026-08-26: تعديل موقع GPS للمشترك.
  /// - `lat/lng` = تعيين موقع.
  /// - `clear=true` = حذف الموقع.
  ///
  /// backend يرفض بـ409 لو حقل address في SAS4 يحمل نصّاً يدوياً بلا
  /// prefix `gps:` (حماية من الكتابة فوقه صامتاً). `existingText`
  /// يعرض للمدير النصّ الذي يجب حذفه من SAS4 يدوياً أوّلاً.
  static Future<
          ({bool ok, String? message, String? code, String? existingText})>
      setLocation(String idx,
          {double? lat, double? lng, bool clear = false}) async {
    try {
      final r = await ApiClient.dio.patch<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/location',
        data: clear ? {'clear': true} : {'lat': lat, 'lng': lng},
      );
      final data = r.data ?? const {};
      if (data['success'] == true) {
        return (ok: true, message: null, code: null, existingText: null);
      }
      return (
        ok: false,
        message: data['message']?.toString() ?? 'فشل تحديث الموقع',
        code: data['code']?.toString(),
        existingText: data['existing']?.toString(),
      );
    } on DioException catch (e) {
      _log('v2/subscribers/$idx/location', e);
      final body = e.response?.data;
      if (body is Map) {
        return (
          ok: false,
          message: body['message']?.toString() ?? 'فشل تحديث الموقع',
          code: body['code']?.toString(),
          existingText: body['existing']?.toString(),
        );
      }
      return (
        ok: false,
        message: 'خطأ في الشبكة',
        code: null,
        existingText: null,
      );
    } catch (e) {
      _log('v2/subscribers/$idx/location', e);
      return (ok: false, message: e.toString(), code: null, existingText: null);
    }
  }

  /// DELETE /api/v2/subscribers/:idx — removes the subscriber from
  /// SAS4. Backend rejects with 400 when the subscriber still has
  /// debt (notes < 0) so we surface that message directly. Returns
  /// a structured result so the caller can show 'لا يمكن الحذف —
  /// عليه دين 25,000' vs 'تعذّر الحذف' generically.
  ///
  /// The legacy /api/subscribers/{id} path used here previously
  /// doesn't exist on this backend — the call silently failed which
  /// is why bulk delete worked half the time at best.
  /// «تمديد» فايبر اكس — `POST /api/v2/fiberx/subscribers/:uuid/extend-notice`: رسالة واتساب **منهم** للمشترك ليمدّد من
  /// تطبيقهم (لا مال). [delivered] = وصلت (لا «قُبلت» وحدها). الرموز: `RECENT_DUPLICATE` (أُرسلت خلال دقيقتين ⇒ تأكيدٌ ثمّ
  /// [confirmRepeat])، `FIBERX_EXTEND_UNKNOWN` (لا نعرف هل وصلت — لا «فشل»)، `IN_PROGRESS`، `FIBERX_EXTEND_*`، `FIBERX_RELOGIN`.
  static Future<({bool ok, bool delivered, String? code, String? message})>
      fiberxExtendNotice({required String idx, bool confirmRepeat = false}) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/fiberx/subscribers/${Uri.encodeComponent(idx)}/extend-notice',
        data: confirmRepeat ? {'confirmRepeat': true} : const <String, dynamic>{},
      );
      final body = r.data ?? const {};
      if (body['success'] != true) {
        return (
          ok: false,
          delivered: false,
          code: body['code']?.toString(),
          message: body['message']?.toString(),
        );
      }
      return (ok: true, delivered: body['status'] == 'delivered', code: null, message: null);
    } on DioException catch (e) {
      final b = e.response?.data;
      return (
        ok: false,
        delivered: false,
        code: b is Map ? b['code']?.toString() : null,
        message: b is Map ? b['message']?.toString() : null,
      );
    } catch (_) {
      return (ok: false, delivered: false, code: null, message: null);
    }
  }

  /// POST /api/v2/subscribers/:idx/portal-qr-token
  /// يولّد token طويل الأمد (30 يوم، multi-use) لدخول المشترك عبر QR.
  /// `linkUrl` (https://pro.mysvcs.net/v2/user-info/<token>) محتوى الرمز وحده — يُشفَّر كـQR code ولا يُعرض
  /// رابطاً (١٩ نوفمبر: فتحه بالمتصفّح صفحة تعليمات لا معلومات).
  static Future<({bool ok, String? linkUrl, int? expiresAt, String? message})>
      generatePortalQrToken({required String idx}) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/portal-qr-token',
      );
      final body = r.data ?? const {};
      if (body['success'] != true) {
        return (
          ok: false,
          linkUrl: null,
          expiresAt: null,
          message: body['message']?.toString() ?? 'فشل توليد رمز الدخول',
        );
      }
      final data = body['data'];
      if (data is! Map) {
        return (
          ok: false,
          linkUrl: null,
          expiresAt: null,
          message: 'استجابة غير متوقّعة من الخادم',
        );
      }
      final m = Map<String, dynamic>.from(data);
      final linkUrl = m['linkUrl']?.toString();
      final expiresAtRaw = m['expiresAt'];
      final expiresAt = expiresAtRaw is int
          ? expiresAtRaw
          : int.tryParse(expiresAtRaw?.toString() ?? '');
      if (linkUrl == null || linkUrl.isEmpty) {
        return (
          ok: false,
          linkUrl: null,
          expiresAt: null,
          message: 'الرابط ناقص',
        );
      }
      return (ok: true, linkUrl: linkUrl, expiresAt: expiresAt, message: null);
    } on DioException catch (e) {
      final msg = e.response?.data is Map
          ? (e.response!.data as Map)['message']?.toString()
          : null;
      return (
        ok: false,
        linkUrl: null,
        expiresAt: null,
        message: msg ?? 'خطأ في الشبكة',
      );
    } catch (e) {
      return (
        ok: false,
        linkUrl: null,
        expiresAt: null,
        message: e.toString(),
      );
    }
  }

  /// POST /api/v2/subscribers/:idx/generate-link — رمز QR على الوصل، كما يطبعه الموقع. الساس وايرث لنك (٢ ديسمبر — [ReceiptService.noQrFor])،
  /// وبصلاحيّة `subscribers.generate_link`. null على أيّ فشل: الوصل يُطبع بلا رمز.
  ///
  /// ١٩ نوفمبر (الخادم `c4a6e68` — المالك: «الكيو ار اللي يطلع بالطابع… نفسه اللي يمسح به البرنامج، مو اللي يشوفه
  /// الموقع»): الرمز صار **رمز دخول تطبيق المشترك** (30 يوماً، كرمز نافذة «رمز دخول المشترك») لا رابط «معلومات المشترك»
  /// لساعة — المسار والشكل كما هما، فكلّ النسخ المنشورة تطبعه بلا تحديث.
  static Future<String?> receiptLink(String idx) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx/generate-link',
        options: Options(receiveTimeout: const Duration(seconds: 8)),
      );
      final body = r.data ?? const {};
      final data = body['data'];
      if (body['success'] != true || data is! Map) return null;
      final url = '${data['linkUrl'] ?? ''}'.trim();
      return url.startsWith('http') ? url : null;
    } catch (e) {
      _log('generate-link/$idx', e);
      return null;
    }
  }

  /// رقم مشترك الوطني طازجاً من البوّابة (١٨ نوفمبر، الخادم `6e1b55b`): `GET /api/v2/subscribers/:idx/contact` ⇒ الرقم كما هو
  /// عند البوّابة الآن، أو null حين لم يُقرأ الآن (جدار/زحام ⇒ `fresh:false`، مزوّدٌ بلا قدرة 409، أو خطأ) — فتبقى اللوحة على
  /// رقم القائمة كما كانت.
  static Future<String?> freshContact(String idx) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/subscribers/${Uri.encodeComponent(idx)}/contact',
      );
      final b = r.data ?? const {};
      final d = b['data'];
      if (b['success'] != true || d is! Map || d['fresh'] != true) return null;
      return '${d['phone'] ?? ''}'.trim();
    } catch (e) {
      _log('contact/$idx', e);
      return null;
    }
  }

  static Future<({bool ok, String? message})> delete(String idx) async {
    try {
      final r = await ApiClient.dio.delete<Map<String, dynamic>>(
        '/api/v2/subscribers/$idx',
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      return (ok: ok, message: body['message']?.toString());
    } on DioException catch (e) {
      _log('v2/subscribers/$idx', e);
      final body = e.response?.data;
      final msg = body is Map ? body['message']?.toString() : null;
      return (ok: false, message: msg ?? 'تعذّر الحذف');
    } catch (e) {
      _log('v2/subscribers/$idx', e);
      return (ok: false, message: 'تعذّر الحذف');
    }
  }

  static void _log(String endpoint, Object err) {
    if (kReleaseMode) return;
    if (err is DioException) {
      debugPrint(
        '🔴 $endpoint: status=${err.response?.statusCode} body=${err.response?.data}',
      );
    } else {
      debugPrint('🔴 $endpoint: $err');
    }
  }
}
