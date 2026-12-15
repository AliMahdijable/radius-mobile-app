import 'package:flutter/foundation.dart';

/// مخزن قراءات الأجهزة — **على مستوى التطبيق لا الشاشة**.
///
/// ── العطل الذي يُصلحه ─────────────────────────────────────────────
/// 🐛 بلاغ ٢٠٢٦-٠٩-٠٢: «بكلّ جهاز أنقر عليه لازم يعيد من جديد إرسال
/// الطلب، وهذا مزعج. هو كلّهن طلب SSH واحد، مفروض بهذا الطلب يجلب كلّ
/// المعلومات ويبقى يحافظها — وقت ما أنقر على الكارت تطلع لي».
///
/// وكان المخزن يعيش في حالة «نظرة عامّة» وحدها. فالخروج منها يمحوه،
/// وصفحةُ التفاصيل تفتح جلستها **من الصفر** — فيُدفع ثمن الجلسة
/// مرّتين لكلّ جهاز، والمستخدم ينتظر مرّتين.
///
/// ── ما يحفظه ──────────────────────────────────────────────────────
/// - [raw]: حمولة العلامة كما جاءت (`MikrotikStats` · `UbntStats` ·
///   `MimosaStats`). منها تُبذَر اللوحة المفردة فتعرض فوراً بدل
///   انتظار جلسة.
/// - [sample]: عدّادات الأوكتِتات ولحظتها — أساس حساب المرور. حفظُها
///   يعني أنّ العودة إلى جهازٍ زرتَه لا تبدأ من «يقيس…».
///
/// ── لماذا لا يُخزَّن على القرص ────────────────────────────────────
/// هذه قراءاتٌ لحظيّة تفسد في ثوانٍ. حفظُها بين تشغيلين يُظهر معالجاً
/// بـ٧٪ من الأمس وكأنّه الآن — والرقم القديم المعروض بثقةٍ أسوأ من
/// غيابه. العمر عمرُ الجلسة.
class DeviceStatsCache {
  DeviceStatsCache._();
  static final DeviceStatsCache instance = DeviceStatsCache._();

  /// كم تبقى الحمولة الخام صالحةً لبذر لوحة.
  ///
  /// أطول من نافذة تجديد البطاقة (٢٠ث) عمداً: البذر يعرض رقماً عمره
  /// دقيقة **ثمّ يُحدّثه فوراً**، وهو أنفع من شاشةٍ فارغة تنتظر ثوانيَ.
  /// أمّا الأقدم من ذلك فيُطرح — الفراغ أصدق منه.
  static const seedTtl = Duration(minutes: 2);

  final Map<int, _Entry> _byId = {};

  /// الساعة — تُستبدل في الاختبار (أعمار «آخر قراءة» وحدودها).
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// كلّ قراءةٍ معروضة جديدة تُكتب لجهاز (الجدار/البرج) — المستمع يعرف أيّ جهاز فيعيد رسمه من المخزن بلا جلسةٍ ثانية
  /// (المالك ٢٨ أكتوبر: «تاكد منها تتحدث مع تزامن تحديث الاجهزه… شفت جهاز يكول عليه ٥ متصلين ويعرض ٣»).
  final ValueNotifier<({int id, int seq})> updated = ValueNotifier((id: 0, seq: 0));
  int _seq = 0;

  /// يحفظ حمولة علامةٍ خام بعد جلسةٍ ناجحة.
  ///
  /// [detailed] تُفرّق بين حمولةٍ خفيفة (ثلاثة أرقام) وأخرى كاملة (مع
  /// المنافذ والعملاء). فالبطاقة المطويّة تكتفي بالأولى، والمفتوحة
  /// واللوحة المفردة تحتاجان الثانية — وبلا هذا التمييز نظنّ الخفيفة
  /// كافيةً فنعرض تفصيلاً فارغاً.
  void putRaw(int deviceId, Object raw, {bool detailed = true}) {
    final e = _byId.putIfAbsent(deviceId, _Entry.new);

    // ⚠️ الخفيفة لا تمحو تفاصيل الكاملة الطازجة — **لكنّها تُحدّث
    // العمر**.
    //
    // 🐛 تجميدٌ أدخلتُه ثمّ كشفه تحذير المستخدم «المعلومات الحيّة ما
    // تتغيّر»: كان الفرع يعود صامتاً فلا يمسّ `rawAt`. فتُجدّد البطاقة
    // المطويّة أرقامها كلّ نبضة، والمخزن يحمل لقطةً تشيخ حتّى تُطرح بعد
    // دقيقتين — ومن يُبذَر منها يرى رقماً ميّتاً.
    //
    // فنُبقي الحمولة الغنيّة ونُقرّ بأنّ الجهاز رُئي الآن: البذرة تبقى
    // كاملة، وعمرُها يقول الحقيقة.
    if (e.detailed && !detailed && e.raw != null && _fresh(e.rawAt)) {
      e.rawAt = clock();
      return;
    }
    e.raw = raw;
    e.rawAt = clock();
    e.detailed = detailed;
  }

  static bool _fresh(DateTime? at) =>
      at != null && clock().difference(at) <= seedTtl;

  /// هل الحمولة المحفوظة تحمل التفاصيل (منافذ · عملاء)؟
  bool isDetailed(int deviceId) {
    final e = _byId[deviceId];
    return e != null && e.detailed && _fresh(e.rawAt);
  }

  /// جهازٌ قُرئ خفيفاً وينتظر ترقيةً إلى الكامل.
  bool needsUpgrade(int deviceId) {
    final e = _byId[deviceId];
    return e != null && e.raw != null && !e.detailed && _fresh(e.rawAt);
  }

  /// حمولةٌ خام صالحة للبذر، أو `null`.
  ///
  /// [T] نوع العلامة المتوقَّع — جهازٌ غُيّرت علامته يحمل حمولةً من
  /// النوع القديم، وبذرُها في لوحةٍ أخرى يرمي. الفحص هنا لا عند
  /// المستدعي.
  T? seedFor<T>(int deviceId) {
    final e = _byId[deviceId];
    if (e == null || e.raw == null || e.rawAt == null) return null;
    if (clock().difference(e.rawAt!) > seedTtl) return null;
    final r = e.raw;
    return r is T ? r : null;
  }

  /// الحمولة الخام ولحظتها إن كانت أحدث من [maxAge] (٩ نوفمبر — «آخر قراءة» للفحص الشامل حين لا تكتمل قراءته).
  /// ⚠️ [detailed] true قد تحمل لحظةً جدّدتها قراءةٌ خفيفة بعدها ([putRaw]) — أرقامها أقدم من لحظتها.
  ({Object raw, DateTime at, bool detailed})? rawOf(int deviceId, Duration maxAge) {
    final e = _byId[deviceId];
    if (e == null || e.raw == null || e.rawAt == null) return null;
    if (clock().difference(e.rawAt!) > maxAge) return null;
    return (raw: e.raw!, at: e.rawAt!, detailed: e.detailed);
  }

  /// عمر الحمولة المحفوظة — لعرض «آخر قراءة قبل…».
  Duration? ageOf(int deviceId) {
    final at = _byId[deviceId]?.rawAt;
    return at == null ? null : clock().difference(at);
  }

  /// يحفظ القراءة المعروضة — لتُعاد البطاقة بلا جلسة.
  ///
  /// 🐛 بلاغ المستخدم ٢٠٢٦-٠٩-٠٤: «إذا أطلع وأطبّ للتطبيق عشر مرّات كلّ
  /// مرّة يرجع يفحصهن». والسبب أنّ حالة الشاشة تموت مع الشاشة، والمخزن
  /// لم يكن يحمل ما يُعيد الرسم — فلا خيار إلّا جلسةٌ جديدة.
  void putVitals(int deviceId, List<Object?> vitals, Object? detail) {
    final e = _byId.putIfAbsent(deviceId, _Entry.new);
    e.vitals = vitals;
    e.detail = detail;
    e.vitalsAt = clock();
    updated.value = (id: deviceId, seq: ++_seq);
  }

  /// القراءة المحفوظة إن كانت أحدث من [maxAge]، وإلّا `null`.
  ({List<Object?> vitals, Object? detail, DateTime at})? vitalsOf(
    int deviceId,
    Duration maxAge,
  ) {
    final e = _byId[deviceId];
    if (e == null || e.vitals == null || e.vitalsAt == null) return null;
    if (clock().difference(e.vitalsAt!) > maxAge) return null;
    return (vitals: e.vitals!, detail: e.detail, at: e.vitalsAt!);
  }

  /// قراءةٌ **خفيفة** لصفوف القائمة وحدها (١٥ ديسمبر — تصميم القسم الثالث: «الرقم الأهمّ» بجانب كلّ جهاز).
  ///
  /// ⚠️ مكانٌ منفصل عن [putVitals] عمداً: البطاقة الكبيرة تُبذَر من [vitalsOf] **وتُسكت قراءتها المفصّلة** إن وجدته طازجاً
  /// ([DeviceLiveCard]) — لو كتب التسخين قراءته الخفيفة هناك لبقيت البطاقة بلا متّصلين (ميكروتك الخفيف `peersKnown:false`).
  /// فالقائمة تقرأ المفصّلة إن وُجدت، وإلّا هذه ([listDetailOf]).
  void putLight(int deviceId, Object? detail) {
    if (detail == null) return;
    final e = _byId.putIfAbsent(deviceId, _Entry.new);
    e.light = detail;
    e.lightAt = clock();
    updated.value = (id: deviceId, seq: ++_seq);
  }

  /// ما تعرضه صفوف القائمة لجهاز: المفصّلة الأحدث من [maxAge]، وإلّا الخفيفة الأحدث منها — وإلّا null (لا رقم قديم).
  ({Object detail, DateTime at})? listDetailOf(int deviceId, Duration maxAge) {
    final e = _byId[deviceId];
    if (e == null) return null;
    final now = clock();
    final full = e.detail != null && e.vitalsAt != null && now.difference(e.vitalsAt!) <= maxAge ? (detail: e.detail!, at: e.vitalsAt!) : null;
    final light = e.light != null && e.lightAt != null && now.difference(e.lightAt!) <= maxAge ? (detail: e.light!, at: e.lightAt!) : null;
    if (full == null) return light;
    if (light == null) return full;
    // الأحدث يغلب — إلّا أنّ المفصّلة لا تُستبدل بخفيفةٍ أحدث منها بثوانٍ (التسخين بعد فتح اللوحة)
    return light.at.isAfter(full.at.add(const Duration(minutes: 2))) ? light : full;
  }

  /// عيّنة عدّادات لحساب المرور.
  void putSample(int deviceId, Map<String, ({int rx, int tx})> counters) {
    if (counters.isEmpty) return;
    final e = _byId.putIfAbsent(deviceId, _Entry.new);
    e.counters = counters;
    e.countersAt = clock();
  }

  ({Map<String, ({int rx, int tx})> counters, DateTime at})? sampleOf(
      int deviceId) {
    final e = _byId[deviceId];
    if (e == null || e.counters == null || e.countersAt == null) return null;
    return (counters: e.counters!, at: e.countersAt!);
  }

  /// يُفرَغ عند الخروج من الحساب — قراءاتُ مديرٍ لا تُعرض لغيره.
  void clear() => _byId.clear();

  @visibleForTesting
  int get size => _byId.length;
}

class _Entry {
  Object? raw;
  DateTime? rawAt;

  /// القراءة **المعروضة** كما بُنيت من الحمولة — لا الحمولة نفسها.
  ///
  /// ⚠️ بلا هذا لا سبيل لإعادة رسم بطاقةٍ من المخزن: تحويل `raw` إلى
  /// خاناتٍ يقع داخل `DeviceVitals.fetch` التي تبدأ بفتح جلسة. فكانت
  /// `seedTtl` نافذةَ **بذرٍ للوحة المفردة** لا نافذةَ منعِ فحص.
  List<Object?>? vitals;
  Object? detail;
  DateTime? vitalsAt;

  /// هل تحمل المنافذ والعملاء، أم ثلاثة أرقام فقط؟
  bool detailed = false;

  /// القراءة الخفيفة لصفوف القائمة ([DeviceStatsCache.putLight]) — لا تبذر البطاقة الكبيرة.
  Object? light;
  DateTime? lightAt;
  Map<String, ({int rx, int tx})>? counters;
  DateTime? countersAt;
}
