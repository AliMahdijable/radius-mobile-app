import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../core/util/format.dart';
import '../services/auth_storage.dart';
import '../services/permissions_service.dart';
import 'api_client.dart';
import 'company_route.dart';
import 'debt_cutoff_manual_api.dart' show DcmMode;
import 'debt_due_api.dart' show dueRelLabel;
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «التفعيل التلقائي» (١٠ ديسمبر ٢٠٢٦ — الخادم ffbaf389، server/autoActivate.js؛ المالك: «اضافة ميزة التفعيل المجدول التلقائي لمشتركين
/// معينين مع اضافة شعار للوكيل بقرب تفعيلهم» + «ولازم تضيف الدفع والاشعار قبل كم يوم … وتخلي بيها صلاحيه للموظفين»).
/// قاعدةٌ لكلّ مشترك: متى (عند انتهاء اشتراكه — كلّ مرّة أو مرّة — أو بتاريخٍ وساعة)، الدفع (دين · نقداً · جزئي بمبلغ)، وقبل كم يوم يصل
/// الإشعار. الخادم يفعّل بمساري التفعيل نفسيهما بجلسة الصفحة — السعر والدين والتقارير ورسالة المشترك كتفعيلك بيدك. الساس وحده الآن.
///
/// «اليوزرات الفري» (١٥ ديسمبر — الخادم 1215freeauto2؛ المالك: «لازم نخلي مثل جدول التفعيل تلقائي بالدين او نقدي او اجل حال اليوزر
/// العادي» ثمّ «ينطفي بوقته وسقف الدين اختياري»): قاعدةٌ على يوزرٍ مخصَّصٍ بقسم الفري = [AaRule.kind] «free» — الخادم يبيعه شهراً بسعره
/// قبل انتهاء «مدفوع حتى» بدقائق (لا تفعيل الشركة)، و«سقف الدين» ([AaRule.maxDebt]) اختياريّ: بلغه دين الحامل ⇒ لا تجديد ويُطفأ بموعده.

const String kAaPerm = 'subscribers.auto_activate';
const List<int> kAaNotifyChoices = [0, 1, 2, 3, 5, 7];

/// نوع القاعدة لليوزر الفري (يقرّره الخادم من قسم الفري، لا العميل).
const String kAaKindFree = 'free';

/// أعلى «سقف دين» يقبله الخادم (AUTO_ACT_BAD_MAX_DEBT فوقه).
const int kAaMaxDebtMax = 100000000;

enum AaMode { expiry, date }

enum AaPayment { debt, cash, partial }

extension AaPaymentX on AaPayment {
  String get wire => switch (this) { AaPayment.debt => 'non-cash', AaPayment.cash => 'cash', AaPayment.partial => 'partial-cash' };
  static AaPayment of(Object? v) => switch ('$v') { 'cash' => AaPayment.cash, 'partial-cash' => AaPayment.partial, _ => AaPayment.debt };
}

class AaRule {
  const AaRule({
    required this.idx,
    this.username,
    this.name,
    required this.mode,
    this.runAt,
    required this.repeat,
    required this.payment,
    this.partialAmount,
    required this.notifyDays,
    this.dueDays,
    this.dueMode,
    this.kind,
    this.maxDebt,
    required this.enabled,
    this.nextAt,
    required this.skipped,
    this.lastStatus,
    this.lastMessage,
    this.lastRunAt,
  });

  final String idx;
  final String? username;
  final String? name;
  final AaMode mode;
  final DateTime? runAt;
  final bool repeat;
  final AaPayment payment;
  final int? partialAmount;
  final int notifyDays;

  /// «موعد التسديد» بعد التفعيل (١٤ ديسمبر): بعد كم يوم و«إن لم يسدّد بالموعد» — null = بلا موعد (القواعد الأقدم والنقديّة).
  final int? dueDays;
  final DcmMode? dueMode;

  /// «free» = يوزرٌ فري يُجدَّد ببيع شهر (١٥ ديسمبر)؛ null = تفعيلٌ عاديّ (والخادم الأقدم).
  final String? kind;

  /// سقف الدين للفري (IQD) — null = بلا سقف.
  final int? maxDebt;
  final bool enabled;
  final DateTime? nextAt;
  final bool skipped;
  final String? lastStatus;
  final String? lastMessage;
  final DateTime? lastRunAt;

  /// الاسم كما يُعرض: العربيّ ثمّ اليوزر ثمّ الرقم.
  String get display => (name ?? '').trim().isNotEmpty ? name!.trim() : ((username ?? '').trim().isNotEmpty ? username!.trim() : idx);

  bool get isFree => kind == kAaKindFree;

  static DateTime? _date(Object? v) => v is String && v.isNotEmpty ? DateTime.tryParse(v)?.toUtc() : null;
  static String? _s(Object? v) => v == null ? null : ('$v'.trim().isEmpty ? null : '$v'.trim());

  factory AaRule.fromJson(Map<String, dynamic> j) => AaRule(
        idx: '${j['idx'] ?? ''}',
        username: _s(j['username']),
        name: _s(j['name']),
        mode: j['mode'] == 'date' ? AaMode.date : AaMode.expiry,
        runAt: _date(j['runAt']),
        repeat: j['repeat'] == true,
        payment: AaPaymentX.of(j['payment']),
        partialAmount: j['partialAmount'] is num ? (j['partialAmount'] as num).round() : null,
        notifyDays: j['notifyDays'] is num ? (j['notifyDays'] as num).round() : 1,
        dueDays: j['dueDays'] is num && (j['dueDays'] as num) > 0 ? (j['dueDays'] as num).round() : null,
        dueMode: j['dueDays'] is num && (j['dueDays'] as num) > 0 ? (j['dueMode'] == 'remind' ? DcmMode.remind : DcmMode.disable) : null,
        kind: j['kind'] == kAaKindFree ? kAaKindFree : null,
        maxDebt: j['kind'] == kAaKindFree && j['maxDebt'] is num && (j['maxDebt'] as num) > 0 ? (j['maxDebt'] as num).round() : null,
        enabled: j['enabled'] == true,
        nextAt: _date(j['nextAt']),
        skipped: j['skipped'] == true,
        lastStatus: _s(j['lastStatus']),
        lastMessage: _s(j['lastMessage']),
        lastRunAt: _date(j['lastRunAt']),
      );
}

class AaList {
  const AaList(
      {required this.enabled,
      this.frozen = false,
      required this.supported,
      this.reason,
      this.notifyDaysMax = 30,
      this.rules = const [],
      this.routedWrites});
  final bool enabled;
  final bool frozen;
  final bool supported;
  final String? reason;
  final int notifyDaysMax;
  final List<AaRule> rules;

  /// «كل الشركات» (١٧ ديسمبر — الخادم aa_routed): للطلب الموجَّه وحده — هل تُقبل كتابته الآن؛ null = عاديّ.
  final bool? routedWrites;

  factory AaList.fromJson(Map<String, dynamic>? j) {
    final m = j ?? const <String, dynamic>{};
    final raw = m['rules'];
    return AaList(
      enabled: m['enabled'] == true,
      frozen: m['frozen'] == true,
      supported: m['supported'] != false,
      reason: m['reason'] is String ? m['reason'] as String : null,
      notifyDaysMax: m['notifyDaysMax'] is num ? (m['notifyDaysMax'] as num).round() : 30,
      rules: [if (raw is List) for (final r in raw) if (r is Map) AaRule.fromJson(Map<String, dynamic>.from(r))],
      routedWrites: m['routed_writes'] is bool ? m['routed_writes'] as bool : null,
    );
  }
}

class AaResult<T> {
  const AaResult({required this.ok, this.data, this.code, this.message});
  final bool ok;
  final T? data;
  final String? code;
  final String? message;
}

class AutoActivateApi {
  AutoActivateApi._();
  static const _base = '/api/v2/auto-activate';

  static AaResult<T> _fail<T>(Object e, String fallback) {
    if (e is DioException) {
      final b = e.response?.data;
      if (b is Map) {
        final msg = b['message'];
        return AaResult<T>(ok: false, code: b['code'] is String ? b['code'] as String : null, message: msg is String && msg.trim().isNotEmpty ? msg : fallback);
      }
    }
    if (kDebugMode) debugPrint('auto-activate: $e');
    return AaResult<T>(ok: false, message: fallback);
  }

  /// [strict] (علامات «كل الشركات»، ٢١ ديسمبر): ردٌّ بلا success (رفض التوجيه، تعذّر الشركة) تعذّرٌ لا قائمةٌ فارغة — فلا تختفي علامات
  /// شركةٍ بعثرة. بدونه كما كان حرفاً (شاشة القسم وصفحة المشترك تقرأ الرفض «مطفأ»).
  static Future<AaResult<AaList>> list({String? idx, bool strict = false}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(_base, queryParameters: idx == null ? null : {'idx': idx});
      if (strict && (r.data?['success'] != true || (r.statusCode ?? 200) >= 300)) {
        final msg = r.data?['message'];
        return AaResult(
            ok: false,
            code: r.data?['code'] is String ? r.data!['code'] as String : null,
            message: msg is String && msg.trim().isNotEmpty ? msg : tl('تعذّرت قراءة التفعيل التلقائي — أعد المحاولة'));
      }
      return AaResult(ok: true, data: AaList.fromJson(r.data));
    } catch (e) {
      return _fail(e, tl('تعذّرت قراءة التفعيل التلقائي — أعد المحاولة'));
    }
  }

  static Future<AaResult<AaRule>> save(
    String idx, {
    required AaMode mode,
    required bool repeat,
    DateTime? runAt,
    required AaPayment payment,
    int? partialAmount,
    required int notifyDays,
    int? dueDays,
    DcmMode? dueMode,
    int? maxDebt,
  }) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('$_base/${Uri.encodeComponent(idx)}', data: {
        'mode': mode == AaMode.date ? 'date' : 'expiry',
        'repeat': mode == AaMode.expiry ? repeat : false,
        if (mode == AaMode.date && runAt != null) 'runAt': runAt.toUtc().toIso8601String(),
        'payment': payment.wire,
        if (payment == AaPayment.partial) 'partialAmount': partialAmount,
        'notifyDays': notifyDays,
        // «موعد التسديد» (١٤ ديسمبر): لدفعٍ يبقى فيه دين وحده — غائبٌ = بلا موعد (الخادم الأقدم يتجاهله)
        if (payment != AaPayment.cash && dueDays != null) ...{'dueDays': dueDays, 'dueMode': dueMode == DcmMode.remind ? 'remind' : 'disable'},
        // «سقف الدين» للفري (١٥ ديسمبر): غائبٌ = بلا سقف (الخادم يحفظه للفري وحده) — كالموقع
        if (maxDebt != null) 'maxDebt': maxDebt,
      });
      final rule = r.data?['rule'];
      if (rule is! Map) return AaResult(ok: false, message: tl('تعذّر الحفظ — أعد المحاولة'));
      AutoActivateState.touched();
      return AaResult(ok: true, data: AaRule.fromJson(Map<String, dynamic>.from(rule)));
    } catch (e) {
      return _fail(e, tl('تعذّر الحفظ — أعد المحاولة'));
    }
  }

  static Future<AaResult<bool>> remove(String idx) async {
    try {
      await ApiClient.dio.delete<Map<String, dynamic>>('$_base/${Uri.encodeComponent(idx)}');
      AutoActivateState.touched();
      return const AaResult(ok: true, data: true);
    } catch (e) {
      return _fail(e, tl('تعذّر — أعد المحاولة'));
    }
  }

  /// علامات القائمة (/marks — بـ«عرض المشتركين»): هل الميزة مفتوحة للصفحة. null = تعذّر.
  static Future<bool?> featureOn() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('$_base/marks');
      return r.data?['enabled'] == true;
    } catch (_) {
      return null;
    }
  }

  static Future<AaResult<AaRule>> skip(String idx, bool skip) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('$_base/${Uri.encodeComponent(idx)}/skip', data: {'skip': skip});
      final rule = r.data?['rule'];
      if (rule is! Map) return AaResult(ok: false, message: tl('تعذّر — أعد المحاولة'));
      AutoActivateState.touched();
      return AaResult(ok: true, data: AaRule.fromJson(Map<String, dynamic>.from(rule)));
    } catch (e) {
      return _fail(e, tl('تعذّر — أعد المحاولة'));
    }
  }
}

// ── النصوص ──
String aaPaymentLabel(AaPayment p, [int? partial]) => switch (p) {
      AaPayment.cash => tl('نقداً'),
      AaPayment.partial => partial != null && partial > 0 ? tl('جزئيّاً {0} والباقي دين', ['$kCurrencyCode ${formatIQD(partial)}']) : tl('جزئيّاً والباقي دين'),
      AaPayment.debt => tl('دين على المشترك'),
    };

/// «يوم 15/12 الساعة 2:30 م» بتوقيت بغداد.
String aaWhen(DateTime? t) {
  if (t == null) return '';
  final b = t.toUtc().add(const Duration(hours: 3));
  final h12 = ((b.hour + 11) % 12) + 1;
  final d = '${b.day}/${b.month}';
  final hm = '$h12:${b.minute.toString().padLeft(2, '0')}';
  // صباحاً/مساءً داخل الجملة (لا «م» وحدها: مترجمها «m» للمتر)
  return b.hour < 12 ? tl('يوم {0} الساعة {1} ص', [d, hm]) : tl('يوم {0} الساعة {1} م', [d, hm]);
}

/// «15/12 2:30م» — قصيرٌ لسطر الزرّ.
String aaWhenShort(DateTime? t) {
  if (t == null) return '';
  final b = t.toUtc().add(const Duration(hours: 3));
  final h12 = ((b.hour + 11) % 12) + 1;
  final d = '${b.day}/${b.month}';
  final hm = '$h12:${b.minute.toString().padLeft(2, '0')}';
  return b.hour < 12 ? tl('{0} {1}ص', [d, hm]) : tl('{0} {1}م', [d, hm]);
}

String aaNotifyLabel(int days, {bool free = false}) => switch (days) {
      <= 0 => free ? tl('قبل التجديد بـ٣ ساعات') : tl('قبل التفعيل بـ٣ ساعات'),
      1 => tl('قبله بيوم'),
      2 => tl('قبله بيومين'),
      _ => tl('قبله بـ{0} أيّام', [days]),
    };

/// سطر الحال: النصّ ونبرته (ok = يتفعّل بموعده).
({String text, bool ok}) aaHeadline(AaRule r) {
  if (!r.enabled) return (text: tl('متوقّف — انتهت مرّته'), ok: false);
  if (r.nextAt != null && r.skipped) return (text: tl('ألغيته لهالمرّة ({0})', [aaWhen(r.nextAt)]), ok: false);
  if (r.nextAt != null && r.isFree) {
    // «اليوزرات الفري» (١٥ ديسمبر): تجديدٌ ببيع شهرٍ قبل «مدفوع حتى» بدقائق، وسقف الدين إن ضُبط — كسطر الموقع
    final pay = aaPaymentLabel(r.payment, r.partialAmount);
    final head = tl('يُجدَّد تلقائياً شهراً {0} — {1}', [aaWhen(r.nextAt), pay]);
    final cap = r.maxDebt != null ? tl('سقف الدين {0}', ['$kCurrencyCode ${formatIQD(r.maxDebt!)}']) : null;
    return (text: cap == null ? head : '$head · $cap', ok: true);
  }
  if (r.nextAt != null) {
    final pay = aaPaymentLabel(r.payment, r.partialAmount);
    // «موعد التسديد» بالقاعدة (١٤ ديسمبر): « · موعد التسديد بعد أسبوع» — بلا موعدٍ السطر كما كان
    final due = r.payment != AaPayment.cash && r.dueDays != null ? tl('موعد التسديد {0}', [dueRelLabel(r.dueDays!)]) : null;
    final head = tl('يتفعّل تلقائياً {0} — {1}', [aaWhen(r.nextAt), pay]);
    return (text: due == null ? head : '$head · $due', ok: true);
  }
  if (r.lastStatus == 'waiting') return (text: r.lastMessage ?? tl('ينتظر — نحاول بعد قليل'), ok: false);
  if (r.lastStatus == 'waiting_manual' && (r.lastMessage ?? '').isNotEmpty) return (text: r.lastMessage!, ok: false);
  return (text: tl('ينتظر تفعيلك اليدويّ — ثمّ يعود تلقائيّاً'), ok: false);
}

/// آخر نتيجة: «آخر مرّة: تمّ التفعيل» … — null بلا نتيجة.
String? aaLastText(AaRule r) {
  final base = switch (r.lastStatus) {
    'applied' => tl('آخر مرّة: تمّ التفعيل'),
    'failed' => tl('آخر مرّة: لم يتمّ'),
    'unknown' => tl('آخر مرّة: غير مؤكَّد — تأكّد من انتهائه قبل أن تفعّله يدويّاً'),
    'skipped' => tl('آخر مرّة: لم يُفعَّل'),
    'missed' => tl('آخر مرّة: فات موعده'),
    _ => null,
  };
  if (base == null) return null;
  final m = r.lastMessage;
  return m != null && m.isNotEmpty && r.lastStatus != 'unknown' ? '$base — $m' : base;
}

/// حال الميزة للصفحة (لقائمة الأقسام وصفحة المشترك): null = لم يُعرف بعد. الموظّف بلا [kAaPerm] لا يسأل.
class AutoActivateState {
  AutoActivateState._();

  static final ValueNotifier<AaList?> gate = _AaGate();
  static int _epoch = 0;
  static DateTime? _fetchedAt;
  static DateTime? _failedAt;
  static Future<void>? _inflight;
  static const ttl = Duration(minutes: 5);
  static const _cooldown = Duration(seconds: 30);

  static bool get on {
    final v = gate.value;
    return v != null && v.enabled && v.supported;
  }

  static Future<void> ensureFresh({bool force = false}) {
    if (Perms.isEmployee && !Perms.has(kAaPerm)) return Future<void>.value();
    final running = _inflight;
    if (running != null) return running;
    final now = DateTime.now();
    if (!force) {
      final at = _fetchedAt;
      if (at != null && now.difference(at) < ttl) return Future<void>.value();
    }
    final failed = _failedAt;
    if (failed != null && now.difference(failed) < _cooldown) return Future<void>.value();
    final epoch = _epoch;
    late final Future<void> run;
    run = CompanyRoute.runOpen(() => _fetch(epoch)).whenComplete(() {
      if (identical(_inflight, run)) _inflight = null;
    });
    _inflight = run;
    return run;
  }

  static Future<void> _fetch(int epoch) async {
    String? token;
    try {
      token = await AuthStorage.readToken();
    } catch (_) {
      token = null;
    }
    if (epoch != _epoch) return;
    if ((token == null || token.isEmpty) && CompanyRoute.currentKey == null) return;
    final r = await AutoActivateApi.list();
    if (epoch != _epoch) return;
    if (!r.ok || r.data == null) {
      _failedAt = DateTime.now();
      return;
    }
    _fetchedAt = DateTime.now();
    _failedAt = null;
    gate.value = r.data;
  }

  /// ما رأته الشاشة نفسها (أحدث) — بلا نداءٍ ثانٍ.
  static void seen(AaList l) {
    _fetchedAt = DateTime.now();
    _failedAt = null;
    gate.value = l;
  }

  /// حُفظت قاعدةٌ أو حُذفت ⇒ القراءة التالية طازجة.
  static void touched() => _fetchedAt = null;

  static void reset() {
    _epoch++;
    _fetchedAt = null;
    _failedAt = null;
    _inflight = null;
    gate.value = null;
  }
}

class _AaGate extends ValueNotifier<AaList?> {
  _AaGate() : super(null);

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    scheduleMicrotask(AutoActivateState.ensureFresh);
  }
}
