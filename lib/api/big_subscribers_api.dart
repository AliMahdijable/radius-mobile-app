import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../models/subscriber.dart';
import '../services/auth_storage.dart';
import '../services/known_account_size.dart';
import 'api_client.dart';

/// الحسابات الكبيرة (٢١ أكتوبر ٢٠٢٦): من [threshold] مشتركاً فأكثر لا تُطلب القائمة الكاملة — ٨٩ ألف مشترك ≈ ٩٦ث و٥٩
/// ميغا (admin@full) تتجاوز مهلة ٣٠ث، وشاشة المشتركين كانت تعيدها كلّ ٥ ثوانٍ. تُجلب الصفحة المعروضة من الساس
/// (`/api/v2/subscribers?page=`) بتبويبها وبحثها وترتيبها وفلتر المدير، والعدّادات من `/api/v2/subscribers-summary?for=app`
/// — بتعريفات هذا التطبيق نفسها (summary.app: الفعّال/المنتهي/المتصل يشمل المعطّل، و«قارب الانتهاء» أقلّ من ٤ أيّام، والجرس:
/// انتهى اليوم وأقلّ من ٢٤ ساعة، والدين من notes حين يُعرف). الأصغر كما كان.
class BigSubscribersApi {
  BigSubscribersApi._();

  static const int threshold = 5000;
  static const Duration _probeTtl = Duration(minutes: 10);

  static int? _probeTotal;
  static DateTime? _probeAt;
  static String? _probeToken;
  static Future<int>? _probeInFlight;

  /// تجديد حكم الحجم في الخلفيّة ([KnownAccountSize.refreshAfter]) — بعد هذه المدّة من الفتح، فلا يزاحم قائمة المشتركين ولا
  /// بقيّة الرئيسيّة (مهلتها ٦ث) على الساس والشبكة.
  @visibleForTesting
  static Duration backgroundRefreshDelay = const Duration(seconds: 8);
  static bool _refreshScheduled = false;

  /// الملخّص يُطلب من ثلاث جهات معاً (الرئيسية، الجرس، المشتركين) — نداءٌ واحد لكلّ ٢٠ثانية لكلّ فلتر.
  static const Duration _summaryTtl = Duration(seconds: 20);
  static final Map<String, ({DateTime at, BigCounts value})> _summaryCache = {};
  static final Map<String, Future<BigCounts?>> _summaryInFlight = {};

  /// آخر ما عُرف: الحساب كبير (≥ [threshold]). لا يسأل الشبكة.
  static bool get knownBig => (_probeTotal ?? 0) > 0;

  /// من هذا العدد (ودون [threshold]) — «متوسّط»: الصفحة الأولى من الساس تُعرض فوراً والقائمة الكاملة تكمل في الخلفيّة،
  /// وحين تصل يعود كلّ شيءٍ كما كان (٢١ أكتوبر، المالك: «سوّي الهم سرعة وما يتأثر شي» — ساساتٌ بعيدة تجيب ١٬١٥٤ مشتركاً
  /// بـ٣٫٥ث و٢٬٥٣٢ بـ٨٫٥ث مهما شُكّلت الصفحات: حدّها الساس نفسه).
  static const int progressiveMin = 1000;

  /// مجموع مشتركي الحساب من آخر سؤال (أيّاً كان حجمه) — ٠ قبل السؤال أو لحسابٍ لا يرقّم (ايرث لنك/FTTH).
  static int _probeSize = 0;
  static int get knownSize => _probeSize;

  /// آخر ما عُرف: الحساب «متوسّط» (≥ [progressiveMin] و < [threshold]). لا يسأل الشبكة.
  static bool get knownProgressive => _probeSize >= progressiveMin && _probeSize < threshold;

  /// عدد مشتركي الحساب إن كان كبيراً، وإلّا ٠. صفٌّ واحد من الساس (`?page=1&size=1`) — بلا القائمة الكاملة.
  /// ردٌّ بلا `paged` (ايرث لنك/FTTH، أو خادمٌ أقدم) أو فشلٌ = ليس كبيراً ⇒ المسار المعتاد كما كان. لا يرمي.
  static Future<int> probe() async {
    final token = await AuthStorage.readToken();
    if (token == null || token.isEmpty) return 0;
    final at = _probeAt;
    if (_probeTotal != null && at != null && _probeToken == token && DateTime.now().difference(at) < _probeTtl) {
      return _probeTotal!;
    }
    final running = _probeInFlight;
    if (running != null) return running;
    // ① (١٦ نوفمبر ٢٠٢٦): حسابٌ صغيرٌ يعرفه هذا الجهاز (KnownAccountSize — هامش ٨٠٪ من الحدّ، ≤ ٧ أيّام) ⇒ لا انتظار الساس:
    // القائمة الحيّة تبدأ فوراً، والحكم يتجدّد في الخلفيّة. الكبير والقريب من الحدّ والمجهول ⇒ الفحص قبل القائمة كما كان.
    final known = await KnownAccountSize.small();
    if (known != null) {
      // فحصٌ من الشبكة بدأ أثناء القراءة (نداءٌ متزامن) — جوابه أحدث
      final started = _probeInFlight;
      if (started != null) return started;
      _probeSize = known.size;
      _probeTotal = 0;
      _probeAt = DateTime.now();
      _probeToken = token;
      if (known.age >= KnownAccountSize.refreshAfter) _refreshLater(token);
      return 0;
    }
    final f = _probe(token);
    _probeInFlight = f;
    try {
      return await f;
    } finally {
      _probeInFlight = null;
    }
  }

  /// فحصٌ من الشبكة بعد [backgroundRefreshDelay] يُحدّث الحكم المحفوظ — لا ينتظره أحد. مرّةً واحدة لكلّ عمليّة، وللجلسة نفسها.
  static void _refreshLater(String token) {
    if (_refreshScheduled) return;
    _refreshScheduled = true;
    Future<void>.delayed(backgroundRefreshDelay, () async {
      _refreshScheduled = false;
      if (_probeInFlight != null) return;
      final current = await AuthStorage.readToken();
      if (current != token) return; // تبدّلت الجلسة/الشركة
      final f = _probe(token);
      _probeInFlight = f;
      try {
        await f;
      } finally {
        if (identical(_probeInFlight, f)) _probeInFlight = null;
      }
    });
  }

  static Future<int> _probe(String token) async {
    try {
      // الحساب لحظة السؤال — الجواب يُحفظ له ولو تبدّلت الشركة قبل وصوله
      final accountKey = await KnownAccountSize.currentKey();
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/subscribers',
        queryParameters: const {'page': 1, 'size': 1},
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final b = r.data ?? const {};
      final total = b['total'] is num ? (b['total'] as num).toInt() : int.tryParse('${b['total']}') ?? 0;
      final paged = b['success'] == true && b['paged'] == true;
      final big = paged && total >= threshold ? total : 0;
      _probeSize = paged ? total : 0;
      _probeTotal = big;
      _probeAt = DateTime.now();
      _probeToken = token;
      // ① الحكم للفتح القادم — من ردٍّ ناجحٍ وحده (ساسٌ متعطّل لحظتها لا يُحفظ «حساباً لا يرقّم»).
      if (b['success'] == true) unawaited(KnownAccountSize.note(key: accountKey, total: total, paged: paged));
      return big;
    } catch (e) {
      if (kDebugMode) debugPrint('🟡 big probe: $e');
      return 0; // لا نحكم بلا جواب — المسار المعتاد
    }
  }

  /// صفحةٌ من التبويب — الصفوف بشكل القائمة الكاملة نفسه (الدين، الأسعار، الخصم)، و`total` مجموع التبويب كلّه.
  /// يرمي [BigListException] عند الفشل (الشاشة تقول «تعذّر» ولا تعرض قائمةً ناقصة).
  static Future<BigPage> page({
    required int page,
    int size = 50,
    required String tab,
    String? query,
    String? sort,
    String dir = 'asc',
    int? parentId,
    int? profileId,
    String? phone,
  }) async {
    final token = await AuthStorage.readToken();
    if (token == null || token.isEmpty) throw const BigListException('انتهت الجلسة — سجّل الدخول من جديد');
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/subscribers',
        queryParameters: {
          'page': page,
          'size': size,
          'tab': tab,
          if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
          if (sort != null) 'sort': sort,
          'dir': dir,
          if (parentId != null && parentId > 0) 'parent_id': parentId,
          if (profileId != null && profileId > 0) 'profile_id': profileId,
          // فلتر «رقم الهاتف» فوق التبويب (has|none|second) — يُرسل حين قالت عدّادات الخادم إنّ التبويب يدعمه ([phoneCounts])
          if (phone != null && phone.isNotEmpty) 'phone': phone,
        },
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final b = r.data ?? const {};
      if (b['success'] != true || b['paged'] != true) {
        // ApiClient يقبل 4xx ردّاً (لا استثناءً) — فالرمز يُقرأ هنا أيضاً (TAB_UNSUPPORTED ⇒ نصّ «مديون» لا خطأ)
        throw BigListException(
          (b['message'] as String?)?.trim().isNotEmpty == true ? b['message'] as String : 'تعذّر جلب صفحة المشتركين',
          code: b['code'] is String ? b['code'] as String : null,
        );
      }
      final rows = ((b['data'] as List?) ?? const [])
          .whereType<Map>()
          .map((m) => Subscriber.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      int n(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
      return BigPage(
        rows: rows,
        total: n(b['total']),
        lastPage: n(b['last_page']) <= 0 ? 1 : n(b['last_page']),
        approx: b['approx'] == true,
      );
    } on DioException catch (e) {
      final d = e.response?.data is Map ? e.response!.data as Map : const {};
      final m = d['message'];
      throw BigListException(
        m is String && m.trim().isNotEmpty ? m : 'تعذّر جلب صفحة المشتركين — تحقّق من الاتصال',
        code: d['code'] is String ? d['code'] as String : null,
      );
    }
  }

  /// صفحات [findOne] بعد أن تُخطئ الأولى: بحث الساس «يحتوي» (والاسم والملاحظات معه، و`_` فيه يطابق أيّ حرف)، فيوزرٌ قصيرٌ أو
  /// شائعٌ أو فيه `_` قد يأتي صفّه بعد عشرين غيره (مراجعة 179). ١٠٠ صفّ للصفحة، ٥ صفحاتٍ على الأكثر (≈٥٠٠ نتيجة).
  static const int findPageSize = 100;
  static const int findMaxPages = 5;

  /// مشتركٌ واحد بيوزره (ومعرّفه إن عُرف) — للحساب الكبير بدل البحث في القائمة الكاملة (فتح إشعار، تحديث شاشة التفاصيل).
  /// الصفحة الأولى (٢٠) تكفي غالباً؛ وإن أخطأته ونتائج البحث أكثر منها تُقرأ صفحاتٌ من [findPageSize] حتى [findMaxPages] —
  /// بالترتيب نفسه، المعرّف أوّلاً ثمّ اليوزر في كلّ صفحة. `null` إن لم يُوجد ضمنها أو فشل — لا يرمي (والمستدعي لا يعرض
  /// أرقاماً قديمة على أنّها حيّة: شاشة المشترك تقول «تعذّر التحديث» وتقفل المال).
  /// [deepPages]: الصفحات الإضافيّة — ٠ = الأولى وحدها (كما كان)، لمن يحلّ عشرات اليوزرات معاً لعرضٍ لا لمال (أجهزة الألياف).
  static Future<Subscriber?> findOne({String? idx, required String username, int deepPages = findMaxPages}) async {
    final u = username.trim();
    if (u.isEmpty) return null;
    Subscriber? pick(List<Subscriber> rows) {
      if (idx != null) {
        for (final s in rows) {
          if (s.idx == idx) return s;
        }
      }
      for (final s in rows) {
        if (s.username.toLowerCase() == u.toLowerCase()) return s;
      }
      return null;
    }

    try {
      final first = await page(page: 1, size: 20, tab: 'all', query: u);
      final hit = pick(first.rows);
      if (hit != null || first.lastPage <= 1) return hit;
      for (var n = 1; n <= deepPages; n++) {
        final p = await page(page: n, size: findPageSize, tab: 'all', query: u);
        final found = pick(p.rows);
        if (found != null) return found;
        if (p.rows.isEmpty || n >= p.lastPage) break;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// عدّادات الساس بتعريفات هذا التطبيق (summary.app) — لفلتر مديرٍ إن مُرّر. `null` عند الفشل — لا أصفار مزعومة.
  /// [fresh] يتخطّى ذاكرة الـ٢٠ثانية (السحب للتحديث، وبعد عمليّة).
  static Future<BigCounts?> summary({int? parentId, int? profileId, bool fresh = false}) async {
    final token = await AuthStorage.readToken();
    if (token == null || token.isEmpty) return null;
    final key = '${token.hashCode}|${parentId ?? -1}|${profileId ?? -1}';
    final hit = _summaryCache[key];
    if (!fresh && hit != null && DateTime.now().difference(hit.at) < _summaryTtl) return hit.value;
    final running = _summaryInFlight[key];
    if (running != null) return running;
    final f = _summary(token, parentId, profileId);
    _summaryInFlight[key] = f;
    try {
      final v = await f;
      if (v != null) _summaryCache[key] = (at: DateTime.now(), value: v);
      return v;
    } finally {
      _summaryInFlight.remove(key);
    }
  }

  static Future<BigCounts?> _summary(String token, int? parentId, int? profileId) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/subscribers-summary',
        queryParameters: {
          'for': 'app',
          if (parentId != null && parentId > 0) 'parent_id': parentId,
          if (profileId != null && profileId > 0) 'profile_id': profileId,
        },
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final b = r.data ?? const {};
      final s = b['summary'];
      if (b['success'] != true || s is! Map || s['app'] is! Map) return null;
      return BigCounts.fromJson(Map<String, dynamic>.from(s['app'] as Map));
    } catch (e) {
      if (kDebugMode) debugPrint('🟡 big summary: $e');
      return null;
    }
  }

  /// عدّادات فلتر «رقم الهاتف» لتبويبٍ وبحثه وفلتر مديره/باقته (٢٥ ديسمبر — المالك: «موافق» على تعريف الكبيرة): طلب الملخّص نفسه
  /// بـ`?phone_tab=`. `null` = الخادم (أو الشركة) بلا هذه العدّادات ⇒ لا قسم للفلتر. تعذّر الطلب ⇒ [BigPhoneCounts.failed] (لا أصفار
  /// مزعومة، والقسم يقول «تعذّر»). بلا ذاكرة: الخادم يحفظ حدوده دقيقة. لا يرمي.
  static Future<BigPhoneCounts?> phoneCounts({required String tab, String? query, int? parentId, int? profileId}) async {
    final token = await AuthStorage.readToken();
    if (token == null || token.isEmpty) return const BigPhoneCounts.failed();
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/subscribers-summary',
        queryParameters: {
          'for': 'app',
          'phone_tab': tab,
          if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
          if (parentId != null && parentId > 0) 'parent_id': parentId,
          if (profileId != null && profileId > 0) 'profile_id': profileId,
        },
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final b = r.data ?? const {};
      final s = b['summary'];
      if (b['success'] != true || s is! Map) return const BigPhoneCounts.failed();
      final p = s['phone'];
      if (p is! Map) return null; // خادمٌ أقدم، أو شركةٌ ملخّصها بلا فلتر الهاتف
      return BigPhoneCounts.fromJson(Map<String, dynamic>.from(p));
    } catch (e) {
      if (kDebugMode) debugPrint('🟡 big phone counts: $e');
      return const BigPhoneCounts.failed();
    }
  }

  /// مشتركون بأعيانهم للشاشات التي تعرض قوائمنا نحن (الخصومات القائمة، ارتباطات تلغرام) في الحساب الكبير —
  /// `POST /api/v2/subscribers/lookup` (≤ ١٠٠ لكلٍّ من اليوزرات والمعرّفات، من ساس المتّصل). فارغةٌ عند الفشل:
  /// الشاشة تعرض اليوزر/المعرّف كما كانت.
  static Future<List<Subscriber>> lookup({List<String> usernames = const [], List<String> idxs = const []}) async {
    final token = await AuthStorage.readToken();
    if (token == null || token.isEmpty) return const [];
    if (usernames.isEmpty && idxs.isEmpty) return const [];
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/subscribers/lookup',
        data: {'usernames': usernames.take(100).toList(), 'idxs': idxs.take(100).toList()},
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final b = r.data ?? const {};
      if (b['success'] != true) return const [];
      return ((b['data'] as List?) ?? const [])
          .whereType<Map>()
          .map((m) => Subscriber.fromJson(Map<String, dynamic>.from(m)))
          .toList();
    } catch (e) {
      if (kDebugMode) debugPrint('🟡 big lookup: $e');
      return const [];
    }
  }

  /// من `SessionManager` — لا يرث الحساب التالي حكم سابقه.
  static void reset() {
    _probeTotal = null;
    _probeSize = 0;
    _probeAt = null;
    _probeToken = null;
    _probeInFlight = null;
    // تجديدٌ خلفيّ مجدول للجلسة السابقة يسقط وحده (يقارن التوكن)؛ هذا يسمح بجدولة تجديد الجلسة الجديدة
    _refreshScheduled = false;
    _summaryCache.clear();
    _summaryInFlight.clear();
    _pageMemo.clear();
  }

  /// آخر صفحةٍ أولى لكلّ تبويبٍ أعادها الخادم — الجرس يعرضها فوراً ثمّ يحدّثها (٨ نوفمبر — المالك: «الاشعارات… يتاخر بشكل مو
  /// طبيعي بالاعداد الكبيرة والصغيرة»). تُمسح بالخروج وتبديل الشركة ([reset]).
  static final Map<String, ({DateTime at, BigPage page})> _pageMemo = {};

  static void remember(String tab, int size, BigPage p) => _pageMemo['$tab/$size'] = (at: DateTime.now(), page: p);

  /// الصفحة الأولى لـ[tab] كما أعادها الخادم آخر مرّة (≤ [maxAge]) — null إن لم تُجلب بعد.
  static BigPage? lastFirstPage(String tab, int size, {Duration maxAge = const Duration(minutes: 10)}) {
    final m = _pageMemo['$tab/$size'];
    if (m == null || DateTime.now().difference(m.at) > maxAge) return null;
    return m.page;
  }

  @visibleForTesting
  static void debugSetBig(int total) {
    _probeTotal = total;
    _probeSize = total;
    _probeAt = DateTime.now();
  }
}

/// بحث الساس بعد توقّف الكتابة لشاشات «اختر من المشتركين» (الخصومات، الأسعار) في الحساب الكبير — صفحةٌ واحدة من «الكل»
/// (الأوائل بلا بحث). جيلٌ لكلّ طلب: جوابٌ سبقه بحثٌ أحدث لا يُسلَّم.
class BigSearch {
  BigSearch({this.size = 100, this.delay = const Duration(milliseconds: 350)});
  final int size;
  final Duration delay;
  Timer? _timer;
  int _gen = 0;

  /// آخر بحثٍ اكتمل — لـ«تحميل المزيد» ([more]) وسطر «يُعرض N من المجموع» (٢١ أكتوبر، المالك: «الخصومات والسعر الثابت
  /// يظهر بـ١٠٠ مشترك»). بحثٌ جديد يصفّر الصفحة فلا تُلحق صفحة بحثٍ سابق.
  String _q = '';
  int _page = 0;
  int _lastPage = 0;
  bool _loadingMore = false;

  /// مجموع نتائج آخر بحث (كلّ المشتركين بلا بحث) — ٠ قبل أوّل نتيجة.
  int total = 0;
  bool get hasMore => _page > 0 && _page < _lastPage;
  bool get loadingMore => _loadingMore;

  void search(String q, {required void Function(List<Subscriber> rows) onRows, void Function(String message)? onError, bool now = false}) {
    _timer?.cancel();
    final gen = ++_gen;
    _page = 0;
    _lastPage = 0;
    Future<void> run() async {
      try {
        final t = q.trim();
        final p = await BigSubscribersApi.page(page: 1, size: size, tab: 'all', query: t.isEmpty ? null : t);
        if (gen != _gen) return;
        _q = t;
        _page = 1;
        _lastPage = p.lastPage;
        total = p.total;
        onRows(p.rows);
      } on BigListException catch (e) {
        if (gen == _gen) onError?.call(e.message);
      }
    }

    if (now) {
      unawaited(run());
    } else {
      _timer = Timer(delay, run);
    }
  }

  /// الصفحة التالية لآخر بحثٍ اكتمل — صفوفها وحدها (المستدعي يلحقها بقائمته)، أو null: لا مزيد، أو جارٍ، أو بدأ بحثٌ
  /// أحدث، أو فشل.
  Future<List<Subscriber>?> more() async {
    if (!hasMore || _loadingMore) return null;
    final gen = _gen;
    _loadingMore = true;
    try {
      final p = await BigSubscribersApi.page(page: _page + 1, size: size, tab: 'all', query: _q.isEmpty ? null : _q);
      if (gen != _gen) return null;
      _page += 1;
      _lastPage = p.lastPage;
      total = p.total;
      return p.rows;
    } on BigListException {
      return null;
    } finally {
      _loadingMore = false;
    }
  }

  void dispose() => _timer?.cancel();
}

class BigPage {
  const BigPage({required this.rows, required this.total, required this.lastPage, this.approx = false});
  final List<Subscriber> rows;
  final int total;
  final int lastPage;

  /// المجموع تقريبيّ (مثلاً «مديون» قبل أن يكتمل عدّه في الخادم).
  final bool approx;

  /// [extra] أوّلاً — صفوفٌ من خارج بحث الساس (من يطابقه «الرقم الثاني»، ١ ديسمبر) — والمجموع معها.
  BigPage withLeading(List<Subscriber> extra) =>
      BigPage(rows: [...extra, ...rows], total: total + extra.length, lastPage: lastPage, approx: approx);
}

/// عدّادات فلتر «رقم الهاتف» لتبويبٍ من الخادم (summary.phone). بالقائمة الكبيرة: «بلا رقم» = حقل الهاتف فارغٌ بالشركة ولا رقم ثانٍ
/// عندنا. [unsupported]: تبويبٌ لا يرشّحه الساس مباشرةً (قارب الانتهاء، مديون، مهمَل) أو من لا يرى الأرقام؛ [unavailable]: تعذّر الآن
/// (لا صفر مزعوم)؛ [approx]: تقريبيّ (أصحاب الرقم الثاني كثيرون، أو بحثٌ ومعه أصحاب رقمٍ ثانٍ).
class BigPhoneCounts {
  const BigPhoneCounts({required this.none, required this.has, required this.second, this.approx = false, this.unsupported = false, this.unavailable = false})
      : requestFailed = false;

  /// تعذّر الطلب نفسه (شبكة، جلسة) — يُعرض كـ[unavailable]، ولا يُعدّ جواباً من الخادم ([requestFailed]).
  const BigPhoneCounts.failed() : none = 0, has = 0, second = 0, approx = false, unsupported = false, unavailable = true, requestFailed = true;

  final int none;
  final int has;
  final int second;
  final bool approx;
  final bool unsupported;
  final bool unavailable;

  /// لم يصل جوابٌ من الخادم أصلاً — فلا يُعرف بعدُ إن كان يعدّ لهذا الحساب.
  final bool requestFailed;

  /// أعدادٌ يُعرض بها الفلتر ويُرسل.
  bool get usable => !unsupported && !unavailable;

  /// ردٌّ بلا الأعداد الثلاثة وبلا سببٍ مذكور ⇒ «تعذّر» (لا أصفار تُعرض كأنّها عدّ).
  factory BigPhoneCounts.fromJson(Map<String, dynamic> j) {
    int? n(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');
    final none = n(j['none']), has = n(j['has']), second = n(j['second']);
    final unsupported = j['unsupported'] == true;
    final known = none != null && has != null && second != null && none >= 0 && has >= 0 && second >= 0;
    return BigPhoneCounts(
      none: none ?? 0,
      has: has ?? 0,
      second: second ?? 0,
      approx: j['approx'] == true,
      unsupported: unsupported,
      unavailable: j['unavailable'] == true || (!unsupported && !known),
    );
  }
}

/// عدّادات summary.app. الدين `null` حين لا يُعرف (شركةٌ دينها على دفترنا، أو قبل أن يكتمل عدّه: [debtorsPending]).
class BigCounts {
  const BigCounts({
    required this.all,
    required this.active,
    required this.expired,
    required this.online,
    required this.offline,
    required this.disabled,
    required this.nearExpiry,
    required this.onlineNoPlan,
    this.expiredToday,
    this.expiring24h,
    this.debtors,
    this.totalDebt,
    this.debtorsPending = false,
    this.debtorsAt,
  });

  final int all;
  final int active;
  final int expired;
  final int online;
  final int offline;
  final int disabled;
  final int nearExpiry;
  final int onlineNoPlan;

  /// الجرس وصندوق الإشعارات: انتهى اليوم، ومتبقٍّ أقلّ من ٢٤ ساعة. `null` من خادمٍ أقدم.
  final int? expiredToday;
  final int? expiring24h;

  /// المدينون ومجموع ديونهم (notes سالبة) — `null` = غير معروف (لا صفر).
  final int? debtors;
  final double? totalDebt;
  final bool debtorsPending;
  final DateTime? debtorsAt;

  factory BigCounts.fromJson(Map<String, dynamic> j) {
    int n(String k) => j[k] is num ? (j[k] as num).toInt() : int.tryParse('${j[k]}') ?? 0;
    int? on(String k) => j[k] == null ? null : (j[k] is num ? (j[k] as num).toInt() : int.tryParse('${j[k]}'));
    final td = j['totalDebt'];
    final at = j['debtorsAt'];
    return BigCounts(
      all: n('all'),
      active: n('active'),
      expired: n('expired'),
      online: n('online'),
      offline: n('offline'),
      disabled: n('disabled'),
      nearExpiry: n('nearExpiry'),
      onlineNoPlan: n('onlineNoPlan'),
      expiredToday: on('expiredToday'),
      expiring24h: on('expiring24h'),
      debtors: on('debtors'),
      totalDebt: td is num ? td.toDouble() : double.tryParse('${td ?? ''}'),
      debtorsPending: j['debtorsPending'] == true,
      debtorsAt: at is num ? DateTime.fromMillisecondsSinceEpoch(at.toInt()) : null,
    );
  }
}

class BigListException implements Exception {
  const BigListException(this.message, {this.code});
  final String message;

  /// رمز الخادم إن وُجد (TAB_UNSUPPORTED: «مديون» لشركةٍ دينها على دفترنا).
  final String? code;
  @override
  String toString() => message;
}
