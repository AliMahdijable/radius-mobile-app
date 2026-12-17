import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'big_subscribers_api.dart';
import 'free_users_api.dart';
import '../models/subscriber.dart';
import '../services/auth_storage.dart';
import 'api_client.dart';
import 'archive_info.dart';
import 'cards_api.dart';
import 'subscribers_api.dart';
import 'whatsapp_api.dart';

void _logErr(String endpoint, Object err) {
  if (kReleaseMode) return;
  if (err is DioException) {
    final code = err.response?.statusCode;
    final body = err.response?.data;
    debugPrint('🔴 $endpoint failed: status=$code body=$body');
  } else {
    debugPrint('🔴 $endpoint failed: $err');
  }
}

void _logSilent(String endpoint, String reason, dynamic body) {
  if (kReleaseMode) return;
  debugPrint('🟡 $endpoint returned null: $reason | body=$body');
}

void _logStart(String endpoint) {
  if (kReleaseMode) return;
  debugPrint('🔵 $endpoint → calling');
}

/// Dashboard data fetchers. Each call returns a typed result or `null`
/// on failure — callers fall back to a previous value or a sensible
/// placeholder rather than blocking the whole screen on one slow call.

class DailyActivationsResult {
  const DailyActivationsResult({
    required this.activations,
    required this.extensions,
    required this.recent,
  });
  final int activations;
  final int extensions;
  final List<Map<String, dynamic>> recent;
}

class WhatsAppStatusResult {
  const WhatsAppStatusResult({
    required this.connected,
    required this.phone,
    this.needsPairing = false,
    this.sendingRestricted = false,
    this.cappingWarning = false,
  });
  final bool connected;
  final String phone;
  final bool needsPairing;
  final bool sendingRestricted;
  final bool cappingWarning;
}

class DebtorsResult {
  const DebtorsResult({
    required this.count,
    required this.total,
    required this.nearExpiry,
    required this.online,
    required this.offline,
    required this.active,
    required this.expired,
    required this.totalSubs,
    required this.onlineNoPlan,
    required this.disabled,
    this.abandoned = 0,
    this.debtsUnknown = false,
    this.debtsPending = false,
    this.expiringByDay,
    this.source,
  });
  final int count;
  final int total;

  /// القائمة التي عُدّت منها الأرقام ([DashboardApi.countsOf]) — لتُعدّ ثانيةً بلا طلب حين تصل تواريخ اليوزرات الفري بعدها
  /// ([FreeUsersState.gate]). null: أعدادٌ بلا قائمة (الحساب الكبير من الخادم، و«كل الشركات»).
  final List<Subscriber>? source;

  /// «التجديدات القادمة» على رئيسيّة الحاسبة: عدد من ينتهي اشتراكه في كلّ يومٍ من اليوم إلى ١٣ يوماً بعده
  /// (١٤ خانة، الأولى اليوم). من الحلقة نفسها على القائمة المحمَّلة أصلاً — بلا نداء. `null` = لا قائمة
  /// (الحسابات الكبيرة/«كل الشركات») فلا تفصيل يوميّ يُخترع.
  final List<int>? expiringByDay;

  /// الحسابات الكبيرة (BigSubscribersApi): العدّادات من الساس، والدين من notes حين يكتمل عدّه في الخادم — وإلّا «—» لا
  /// صفر ([count]/[total] صفرٌ لا يُعرض): شركةٌ دينها على دفترنا، أو [debtsPending] (جارٍ عدّه أوّل مرّة).
  final bool debtsUnknown;
  final bool debtsPending;

  /// Subscribers whose remaining days fall in [0, 3] — soon-to-expire.
  final int nearExpiry;

  /// مطلب 2026-06-11: حسابات حالة الاتصال من القائمة المحلية مثل v1
  /// لأن SAS4 widget الـactive يرجّع رقم خاطئ على بعض الحسابات
  /// (offline يحسب صفر مع وجود متصلين). نمشي بنفس predicate v1:
  ///   isOnline / isOffline = !isOnline && !isExpired / isExpired
  final int online;
  final int offline;
  final int active; // !isExpired && !isDisabled (or per model)
  final int expired;
  final int totalSubs;

  /// "بدون نت" — متصل + منتهي. المشترك يسحب data لكن اشتراكه انتهى.
  /// الإدمن يحتاج يمدّد أو يفصل. نحسبها هنا مرة واحدة لتُستهلك في
  /// dashboard KPI ولتفادي تمرير القائمة الكاملة للـstats-mapper.
  final int onlineNoPlan;

  /// المشتركون الموقوفون بيد المدير (`isDisabled`) — يختلفون عن
  /// المنتهين: هؤلاء انتهت باقتهم، وأولئك أوقفهم المدير عمداً.
  final int disabled;

  /// «مهمَل» — حساباتٌ لم تُفعَّل قطّ (خارج كلّ العدّادات أعلاه) — لصفّها في بطاقة المشتركين حين يختاره الوكيل («تصميم
  /// الرئيسيّة»، ١٧ ديسمبر).
  final int abandoned;
}

enum RevenuePeriod { day, week, month }

/// Manager wallet snapshot — balance (managers carry credit for activations)
/// + reward points (SAS4 incentive system). Pulled from /api/v2/admin-widgets
/// which wraps SAS4's wd_balance + wd_reward_points widgets.
class WalletResult {
  const WalletResult({required this.balance, required this.points, this.cards});
  final num balance;
  final num points;

  /// §١٢ «الكارتات المتبقّية» من الردّ نفسه — `null` = خادمٌ لا يعرفها.
  /// تُحفظ مع الرقمين فترسمها اللوحة فور الإقلاع البارد كما ترسم الرصيد
  /// (`CardsState.seed`).
  ///
  /// ⚠️ الكاش متوافقٌ في الاتّجاهين بلا رفع `v`: حمولةٌ قديمة بلا `cards`
  /// تُقرأ `null`، ونسخةٌ أقدم من التطبيق تتجاهل المفتاح الزائد.
  final CardsBadge? cards;

  Map<String, dynamic> toJson() => {
        'balance': balance,
        'points': points,
        if (cards != null) 'cards': cards!.toJson(),
      };
  factory WalletResult.fromJson(Map<String, dynamic> j) => WalletResult(
        balance: (j['balance'] as num?) ?? 0,
        points: (j['points'] as num?) ?? 0,
        cards: CardsBadge.fromJson(j['cards']),
      );
}

/// نقطة على منحنى الإيراد — يوم واحد ومجموعه.
class RevenuePoint {
  const RevenuePoint({required this.date, required this.amount});
  final DateTime date;
  final int amount;

  Map<String, dynamic> toJson() =>
      {'d': date.toIso8601String(), 'a': amount};
  factory RevenuePoint.fromJson(Map<String, dynamic> j) => RevenuePoint(
        date: DateTime.tryParse(j['d']?.toString() ?? '') ?? DateTime(2000),
        amount: (j['a'] as num?)?.toInt() ?? 0,
      );
}

class RevenueResult {
  const RevenueResult({
    required this.amount,
    this.series = const [],
    this.archive,
    this.deferred,
  });
  final int amount;

  /// ما بيع آجلاً (ديناً) في المدّة: التفعيلات غير النقديّة + الجزء غير المدفوع من الجزئيّ
  /// (`data.kpis.activate_non_cash_sum`). ليس من الإيرادات — هي ما دخل نقداً، والآجل يدخلها يوم يُسدَّد — فيُعرض تحت
  /// الرقم كي لا يُقرأ «0» على أنّه «لا حركة» (المالك ٢٩ أكتوبر: «الإيرادات اليوم كيف صفر… واكو حركة تفعيل!»).
  /// `null` = خادمٌ لا يرسله. خارج `toJson`/`fromJson` كـ[archive].
  final int? deferred;

  /// ⚠️ **خارج `toJson`/`fromJson` عمداً.**
  ///
  /// الرقم المعروض قد يكون «ما بعد التسوية #N»، والمستخدم يحتاج أن
  /// يعرف ذلك. لكنّ الحقل **لا يُخزَّن**: `dashboard_cache` يحفظ
  /// الرقم والسلسلة، ووصف الأرشيف يشيخ في ثوانٍ — فيُعاد قراءته مع
  /// كلّ جلبة. (وسبعة اختباراتٍ في `revenue_series_test` تحرس شكل
  /// التخزين.)
  final ArchiveInfo? archive;

  /// سلسلة يوميّة للمدى نفسه. مجموعها = `amount` بالضبط: الخادم يجمع
  /// الدلاء الأربعة ذاتها في الاثنين (أُصلح 2026-08-30 — كان يجمع
  /// دلوين في السلسلة وأربعة في الرقم، فتظهر أعمدة صفريّة تحت ملايين).
  final List<RevenuePoint> series;

  Map<String, dynamic> toJson() =>
      {'amount': amount, 'series': series.map((p) => p.toJson()).toList()};
  factory RevenueResult.fromJson(Map<String, dynamic> j) => RevenueResult(
        amount: (j['amount'] as num?)?.toInt() ?? 0,
        series: ((j['series'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => RevenuePoint.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class DashboardApi {
  DashboardApi._();

  /// GET /api/activities/daily-activations?admin_id=X
  /// Backend aggregates today's activation + extension counts and the
  /// last N recent activity rows. Same endpoint v1 uses.
  /// «آخر النشاطات» بالرئيسيّة: أحدث خمسة وحدها (المالك ١٤ نوفمبر ٢٠٢٦: «يجلب بس ٥ قراءات احدث شي حتى لايشغل الداش بورد»).
  /// الخادم (95aab05) يعيد أحدث [recentLimit] سطراً ويجلب أسماءها وحدها؛ والعدّادات (تفعيل/تمديد) من سطور اليوم كلّها كما كانت.
  /// والقصّ هنا أيضاً: خادمٌ أقدم يعيد اليوم كلّه — يُعرض منه أحدث خمسة.
  static const int recentLimit = 5;

  static Future<DailyActivationsResult?> fetchDailyActivations({String? adminIdOverride}) async {
    _logStart('daily-activations');
    final token = await AuthStorage.readToken();
    final adminId = adminIdOverride ?? await AuthStorage.readAdminId();
    if (token == null || adminId == null) {
      _logSilent(
          'daily-activations',
          'missing token or adminId (token=${token != null} adminId=$adminId)',
          null);
      return null;
    }
    try {
      // include_payments=1 → backend also returns DEBT_PAY /
      // BALANCE_DEDUCT / PAYMENT_ADD / BALANCE_ADD rows alongside the
      // activations/extensions. Without this flag the web's "تفعيلات
      // اليوم" report stays activations-only as before; the mobile
      // dashboard wants the broader revenue stream so the recent
      // activity feed shows debt payments too (مطلب 2026-06-07).
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/activities/daily-activations',
        queryParameters: {
          'admin_id': adminId,
          'include_payments': '1',
          // «إلغاء تسديد» (١١ نوفمبر): سطره في السجلّ تسديدٌ بمبلغٍ سالب — الخادم لا يعيده إلّا لمن يطلبه (تطبيقٌ أقدم كان
          // سيعرضه «تسديد دين» بمبلغه)، ومعه pay_void ومبلغه ومن ألغاه ([RecentActivities]).
          'include_voids': '1',
          'limit': '$recentLimit',
        },
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final body = r.data ?? const {};
      if (body['success'] != true) {
        _logSilent('daily-activations', 'success != true', body);
        return null;
      }
      final counts = (body['counts'] as Map?) ?? const {};
      final list = (body['data'] as List?) ?? const [];
      return DailyActivationsResult(
        activations:
            _toInt(counts['activations']) ?? _toInt(counts['activate']) ?? 0,
        extensions:
            _toInt(counts['extensions']) ?? _toInt(counts['extend']) ?? 0,
        recent: list
            .whereType<Map>()
            .take(recentLimit)
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
      );
    } on DioException catch (e) {
      _logErr('daily-activations', e);
      return null;
    } catch (e) {
      _logErr('daily-activations', e);
      return null;
    }
  }

  /// GET /api/subscribers/with-phones — single pass over the subscriber
  /// list. Returns the debtors metric (count + total IQD) AND the
  /// near-expiry counter (subs whose remaining_days fall in [0, 3]).
  /// Replaces v1's two-pass approach with one network call + one loop.

  /// خانة «التجديدات القادمة» لمشترك: كم يوماً بالتقويم بين اليوم ويوم انتهائه (٠ = ينتهي اليوم)؛ `null` لمن انتهى أو
  /// موقوفٌ أو بلا تاريخٍ ولا أيّام. الفرق بتواريخ UTC لا محلّيّة: بين منتصفَي ليلٍ محلّيَّين يحدث ٢٣ ساعة حيث يوجد توقيتٌ
  /// صيفيّ فيُنقص يوماً.
  static int? expiryDayOf(Subscriber s, DateTime now) {
    if (s.isDisabled) return null;
    final exp = s.parsedExpiration;
    if (exp == null) {
      final d = s.remainingDays;
      return d == null || d < 0 ? null : d;
    }
    if (exp.isBefore(now)) return null;
    return DateTime.utc(exp.year, exp.month, exp.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  }

  static Future<DebtorsResult?> fetchDebtors() async {
    _logStart('subscribers/with-phones (debtors)');
    // الحسابات الكبيرة (≥ ٥٠٠٠): عدّادات الساس نفسها بتعريفات هذا التطبيق (summary.app) — لا قائمة كاملة (٨٩ ألفاً ≈ ٩٦ث).
    if (await BigSubscribersApi.probe() > 0) {
      final c = await BigSubscribersApi.summary();
      if (c == null) return null;
      final known = c.debtors != null && c.totalDebt != null;
      return DebtorsResult(
        count: c.debtors ?? 0,
        total: (c.totalDebt ?? 0).round(),
        nearExpiry: c.nearExpiry,
        online: c.online,
        offline: c.offline,
        active: c.active,
        expired: c.expired,
        totalSubs: c.all,
        onlineNoPlan: c.onlineNoPlan,
        disabled: c.disabled,
        debtsUnknown: !known,
        debtsPending: !known && c.debtorsPending,
      );
    }
    // Goes through SubscribersApi's process-wide cache so the dashboard
    // and the subscribers tab share ONE fetch on app open instead of
    // double-fetching the same heavy endpoint.
    final list = await SubscribersApi.loadAll();
    if (list == null) {
      _logSilent('subscribers/with-phones', 'loadAll returned null', null);
      return null;
    }
    return countsOf(list);
  }

  /// عدّادات الرئيسيّة (الحلقة والمدينون و«التجديدات القادمة») من قائمةٍ محمَّلة — بلا شبكة.
  ///
  /// «الفري بكل النظام» (١٦ ديسمبر — المالك: «اي سوّي عدّادات الرئيسية والجرس بتاريخ الفري»): يوزر الفري بانتهائه كما تعرضه كارته
  /// وعدّادات شاشة المشتركين («مدفوع حتى» — [FreeUsersState.displayOf])، لا بتاريخ الشركة البعيد؛ الاتّصال والتعطيل والدين والمهمَل من
  /// الصفّ نفسه. بلا قسم الفري (أو «كل الشركات»، أو موظّفٌ بلا «عرض اليوزرات الفري») ⇒ هو نفسه كما كان.
  static DebtorsResult countsOf(List<Subscriber> list) {
    var debtCount = 0;
    var debtTotal = 0;
    var nearExpiry = 0;
    var online = 0;
    var offline = 0;
    var active = 0;
    var expired = 0;
    var onlineNoPlan = 0;
    var disabled = 0;
    var abandoned = 0;
    final now = DateTime.now();
    final byDay = List<int>.filled(14, 0);
    for (final s in list) {
      // 2026-10-12: الحسابات المهمَلة (لم تُفعَّل قطّ) تُستثنى من كلّ
      // عدّادات اللوحة — ليست متّصلة ولا منتهية ولا مدينة، بل بطاقات
      // فارغة أنشأها الخادم. لها فلتر «مهمَل» في شاشة المشتركين، وصفٌّ في البطاقة لمن يختاره («تصميم الرئيسيّة»).
      if (s.isAbandoned) {
        abandoned++;
        continue;
      }
      if (s.hasDebt) {
        debtCount++;
        debtTotal += s.debtAbs.round();
      }
      // الانتهاء كما يُعرض (يوزر الفري ⇒ «مدفوع حتى»)؛ بانتظار البيع ⇒ بلا انتهاء (لا تاريخ الشركة البعيد).
      final e = FreeUsersState.displayOf(s).sub;
      if (e.isNearExpiry) nearExpiry++;
      // 2026-07-16: "متصل" في الداشبورد يستثني المنتهين — عندهم فلتر
      // مخصّص onlineNoPlan (بدون نت). المستخدم يريد الفصل الدقيق.
      if (s.isOnline && !e.isExpired) online++;
      if (e.isOffline) offline++; // !isOnline && !isExpired
      if (e.isExpired) expired++;
      if (e.isActive) active++; // matches isExpired==false
      if (s.isOnline && e.isExpired) onlineNoPlan++;
      // 2026-08-30: «غير مفعّل» — حساب موقوف بيد المدير، لا منتهٍ.
      // يُحسب هنا لأنّ الحلقة تمرّ على القائمة مرّةً واحدة أصلاً،
      // فالعدّاد الجديد بلا كلفة شبكيّة ولا مرور ثانٍ.
      if (s.isDisabled) disabled++;
      final day = expiryDayOf(e, now);
      if (day != null && day < byDay.length) byDay[day]++;
    }
    return DebtorsResult(
      count: debtCount,
      total: debtTotal,
      nearExpiry: nearExpiry,
      online: online,
      offline: offline,
      active: active,
      expired: expired,
      totalSubs: list.where((s) => !s.isAbandoned).length,
      onlineNoPlan: onlineNoPlan,
      disabled: disabled,
      abandoned: abandoned,
      expiringByDay: byDay,
      source: list,
    );
  }

  /// GET /api/reports/finance?date_from=...&date_to=...
  /// Same endpoint the v1 web Financial Reports page uses. Returns
  /// `data.totals.total_payments` which v1 displays as "الإيرادات" —
  /// the sum of PAYMENT_ADD + DEBT_PAY + BALANCE_DEDUCT + ACTIVATE_CASH
  /// over the date range. We build the range from a [period] enum:
  ///   day   → today 00:00:00 → 23:59:59
  ///   week  → 7 days ago → now
  ///   month → 30 days ago → now
  /// [adminIdOverride]: «كل الشركات» — معرّف مدير الشركة الموجَّه إليها النداء (لا الشركة المفتوحة).
  static Future<RevenueResult?> fetchRevenue(RevenuePeriod period, {String? adminIdOverride}) async {
    _logStart('reports/finance(${period.name})');
    final token = await AuthStorage.readToken();
    final adminId = adminIdOverride ?? await AuthStorage.readAdminId();
    if (token == null) {
      _logSilent('reports/finance', 'missing token', null);
      return null;
    }
    final (from, to) = _rangeFor(period);
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/reports/finance',
        queryParameters: {
          'date_from': from,
          'date_to': to,
          if (adminId != null) 'user_id': adminId,
          'limit_logs': 1,
        },
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      final body = r.data ?? const {};
      if (body['success'] != true) {
        _logSilent('reports/finance', 'success != true', body);
        return null;
      }
      final totals = (body['data'] as Map?)?['totals'] as Map?;
      final v = totals?['total_payments'];
      if (v == null) {
        _logSilent(
            'reports/finance', 'data.totals.total_payments missing', body);
        return null;
      }
      final amount =
          v is num ? v.toInt() : (num.tryParse(v.toString())?.round() ?? 0);

      // السلسلة اختياريّة: غيابها لا يمنع عرض الرقم — الخادم القديم
      // (قبل إصلاح 2026-08-30) يُرجعها صفريّة، والأقدم لا يُرجعها.
      final series = parseRevenueSeries((body['data'] as Map?)?['timeseries']);
      final dv = ((body['data'] as Map?)?['kpis'] as Map?)?['activate_non_cash_sum'];
      return RevenueResult(
        amount: amount,
        series: series,
        // `data.archive` لا الجذر — انظر `ArchiveInfo`.
        archive: ArchiveInfo.fromJson((body['data'] as Map?)?['archive']),
        deferred: dv is num ? dv.toInt() : (dv == null ? null : num.tryParse(dv.toString())?.round()),
      );
    } on DioException catch (e) {
      _logErr('reports/finance(${period.name}) from=$from to=$to', e);
      return null;
    } catch (e) {
      _logErr('reports/finance(${period.name})', e);
      return null;
    }
  }

  /// يحلّل `data.timeseries` من استجابة تقرير المالية.
  ///
  /// ⚠️ مكشوفة للاختبار عمداً. كانت مدفونة داخل الدالّة الشبكيّة،
  /// فاختباري الأوّل فحص `RevenueResult.fromJson` — وهي تقرأ مفاتيح
  /// التخزين المحلّي (`d`/`a`) لا مفاتيح الخادم (`date`/`payments_sum`).
  /// مرّ الاختبار والعطل قائم. (2026-08-30)
  static List<RevenuePoint> parseRevenueSeries(Object? raw) {
    final series = <RevenuePoint>[];
    if (raw is List) {
      for (final e in raw) {
        if (e is! Map) continue;
        final d = DateTime.tryParse(e['date']?.toString() ?? '');
        if (d == null) continue;
        final a = e['payments_sum'];
        series.add(RevenuePoint(
          date: DateTime(d.year, d.month, d.day),
          // ⚠️ `num.tryParse` لا `int.tryParse`: العمود DECIMAL وسائق
          // MySQL يُرجعه **نصّاً** («35000.00»)، و`int.tryParse` عليه
          // تُعيد null فتصير كلّ نقطة صفراً والرسم لا يظهر إطلاقاً رغم
          // أنّ الخادم يُرجع القيم صحيحة.
          //
          // والرقم المُجمَّع لم يُصَب لأنّه يُبنى في JS بـ`Number()`
          // فيصل رقماً — ولهذا ظهر 520,000 صحيحاً فوق رسم فارغ.
          amount: a is num
              ? a.toInt()
              : (num.tryParse(a.toString())?.round() ?? 0),
        ));
      }
      series.sort((x, y) => x.date.compareTo(y.date));
    }
    return series;
  }

  static (String, String) _rangeFor(RevenuePeriod p) {
    // Backend expects YYYY-MM-DD HH:mm:ss in Baghdad time. We compute
    // in the device's local TZ — close enough for one-shot dashboard
    // queries (Iraq is the only operating region; the device clocks
    // there match Asia/Baghdad).
    final now = DateTime.now();
    String d(DateTime t) => '${t.year.toString().padLeft(4, '0')}-'
        '${t.month.toString().padLeft(2, '0')}-'
        '${t.day.toString().padLeft(2, '0')}';
    final today = d(now);
    final to = '$today 23:59:59';
    String from;
    switch (p) {
      case RevenuePeriod.day:
        from = '$today 00:00:00';
      case RevenuePeriod.week:
        from = '${d(now.subtract(const Duration(days: 6)))} 00:00:00';
      case RevenuePeriod.month:
        from = '${d(now.subtract(const Duration(days: 29)))} 00:00:00';
    }
    return (from, to);
  }

  /// GET /api/v2/admin-widgets — `{success, balance, points}`.
  /// Backend already aggregates SAS4's wd_balance + wd_reward_points
  /// widgets for us.
  static Future<WalletResult?> fetchWallet() async {
    _logStart('v2/admin-widgets');
    // قبل أيّ انتظار: ردٌّ يصل بعد خروج صاحبه لا يُكتب في شارة الكارتات.
    final cardsEpoch = CardsState.epoch;
    final token = await AuthStorage.readToken();
    if (token == null) {
      _logSilent('v2/admin-widgets', 'missing token', null);
      return null;
    }
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/admin-widgets',
      );
      final body = r.data ?? const {};
      if (body['success'] != true) {
        _logSilent('v2/admin-widgets', 'success != true', body);
        return null;
      }
      // §١٢: شارة «الكارتات المتبقّية» تركب الطلب نفسه بلا نداءٍ إضافيّ.
      // وغياب الحقل (خادمٌ أقدم) لا يمسح ما نعرفه.
      CardsState.applyAdminWidgets(body['cards'], epoch: cardsEpoch);
      final balance = body['balance'];
      final points = body['points'];
      return WalletResult(
        balance:
            balance is num ? balance : (num.tryParse(balance.toString()) ?? 0),
        points: points is num ? points : (num.tryParse(points.toString()) ?? 0),
        cards: CardsBadge.fromJson(body['cards']),
      );
    } on DioException catch (e) {
      _logErr('v2/admin-widgets', e);
      return null;
    } catch (e) {
      _logErr('v2/admin-widgets', e);
      return null;
    }
  }

  /// GET /api/whatsapp/connection-status/:adminId
  /// Returns whether the admin's WhatsApp session is live + the bound
  /// phone number for display. Used by the dashboard header chip.
  static Future<WhatsAppStatusResult?> fetchWhatsAppStatus() async {
    _logStart('whatsapp/connection-status');
    final token = await AuthStorage.readToken();
    final adminId = await AuthStorage.readAdminId();
    if (token == null || adminId == null) {
      _logSilent(
          'whatsapp/connection-status',
          'missing token or adminId (token=${token != null} adminId=$adminId)',
          null);
      return null;
    }
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/whatsapp/connection-status/$adminId',
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      return _waFrom(r.data ?? const {});
    } on DioException catch (e) {
      _logErr('whatsapp/connection-status', e);
      return null;
    } catch (e) {
      _logErr('whatsapp/connection-status', e);
      return null;
    }
  }

  /// «كل الشركات» (٨ نوفمبر — المالك: «واتساب يضل جاري التحقق ميعرف يحفص كل الصفحات بيها واتساب او لا»): حال واتساب
  /// شركةٍ بمعرّف مديرها — يُنادى داخل CompanyRoute.run(شركتها) (الخادم يطابق :adminId بمدير جلستها، companyRoutingAllow
  /// whatsapp-connection-status). بلا live: لا إعادة ربط من هنا. null = تعذّر (لا «منقطع» كاذبة).
  static Future<WhatsAppStatusResult?> fetchWhatsAppStatusAt(String adminId) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/whatsapp/connection-status/${Uri.encodeComponent(adminId)}',
      );
      final body = r.data ?? const {};
      if (body['success'] == false) return null;
      return _waFrom(body);
    } catch (e) {
      _logErr('whatsapp/connection-status (company)', e);
      return null;
    }
  }

  static WhatsAppStatusResult _waFrom(Map<String, dynamic> body) {
    final status = WhatsConnectionStatus.fromJson(body);
    return WhatsAppStatusResult(
      connected: status.connected,
      phone: (body['phone'] ?? body['whatsappPhone'] ?? '').toString(),
      needsPairing: status.needsPairing,
      sendingRestricted: status.hasSendingRestriction,
      cappingWarning: status.messageCapping?.isWarning == true,
    );
  }

  static int? _toInt(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString());
  }
}
