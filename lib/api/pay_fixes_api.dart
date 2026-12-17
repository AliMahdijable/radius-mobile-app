import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../core/util/server_time.dart';
import 'api_client.dart';
import 'company_route.dart';
import 'payment_voids_api.dart' show PaymentVoidAction;

/// «تصحيح الدفع» (١٠ ديسمبر ٢٠٢٦ — المالك: «يفعلون عن خطأ نقدي وبعدين يريد يلغيها المدير ويرجع يضيف عليها دين»).
///
/// تفعيلٌ سُجّل نقداً (أو جزئيّاً بأكثر ممّا قُبض) والصحيح بالدين يُصحَّح بلا حذف: يصير الفرق ديناً على المشترك، وينقص من الصندوق
/// من حساب من سجّل التفعيل، والتفعيل نفسه يبقى بتاريخه (الساس فعّله فعلاً) — والتصحيح سطرٌ مقابلٌ بوقته. القواعد كلّها بالخادم
/// (`server/payFixes.js`، d48c09a6): النقد من سطر التفعيل لا من هنا، مرّةً واحدة لكلّ تفعيل، الساس وايرث لنك وحدهما، وصلاحيّة الموظّف
/// (`subscribers.fix_payment` — لتفعيلاته هو فقط). هذا الملفّ الأنواع ونداءاتها؛ والموقع يقرأ الشكل نفسه في
/// `client-v2/src/lib/pay-fixes.ts` (23c404ef).
///
/// ⚠️ كلّ نداءٍ هنا **للشركة المفتوحة صراحةً** ([CompanyRoute.explicit] بلا مفتاح): الخادم لا يوجّه التصحيح في «كل الشركات»،
/// فالشاشات لا تعرض الزرّ لصفٍّ من شركةٍ أخرى.

num _num(Object? v) => v is num ? v : num.tryParse(v?.toString() ?? '') ?? 0;

num? _numOrNull(Object? v) {
  if (v == null) return null;
  if (v is num) return v;
  return num.tryParse(v.toString());
}

int? _intOrNull(Object? v) {
  if (v == null) return null;
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString());
}

String? _str(Object? v) {
  final s = v?.toString();
  return (s == null || s.isEmpty) ? null : s;
}

Map<String, dynamic> _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : const <String, dynamic>{};

/// إلى ماذا يُصحَّح الدفع.
enum PayFixTo {
  /// «كلّه دين»: ما استُلم شيء — النقد المسجَّل كلّه يصير ديناً.
  debt('debt'),

  /// «جزئي»: استُلم جزء — المدفوع فعلاً يُكتب، والباقي دين.
  partial('partial');

  const PayFixTo(this.wire);
  final String wire;
}

/// حال تفعيلٍ في قيد التصحيح.
class PayFixItem {
  const PayFixItem({
    required this.fixId,
    required this.activationId,
    required this.status,
    required this.from,
    required this.to,
    required this.cashBefore,
    required this.cashAfter,
    required this.amount,
    this.by,
    this.byEmployeeId,
    this.reason,
    this.at,
  });

  final int fixId;

  /// رقم سطر التفعيل في السجلّ.
  final int activationId;

  /// `done` صُحّح · `unknown` لم يتأكّد إضافة الدين (يحسمه المدير) · `pending`/`restored` قيد الإتمام.
  final String status;

  /// `cash` · `partial` — كيف سُجّل التفعيل.
  final String from;

  /// `debt` · `partial` — إلى ماذا صُحّح.
  final String to;
  final num cashBefore;
  final num cashAfter;

  /// الفرق الذي صار ديناً.
  final num amount;
  final String? by;
  final int? byEmployeeId;
  final String? reason;
  final DateTime? at;

  bool get isDone => status == 'done';
  bool get isUnknown => status == 'unknown';
  bool get toPartial => to == 'partial';

  static PayFixItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final fixId = _intOrNull(j['fix_id']);
    final activationId = _intOrNull(j['activation_id']);
    if (fixId == null || activationId == null) return null;
    return PayFixItem(
      fixId: fixId,
      activationId: activationId,
      status: j['status']?.toString() ?? 'pending',
      from: j['from']?.toString() == 'partial' ? 'partial' : 'cash',
      to: j['to']?.toString() == 'partial' ? 'partial' : 'debt',
      cashBefore: _num(j['cash_before']),
      cashAfter: _num(j['cash_after']),
      amount: _num(j['amount']),
      by: _str(j['by']),
      byEmployeeId: _intOrNull(j['by_employee_id']),
      reason: _str(j['reason']),
      at: parseServerUtc(_str(j['at'])),
    );
  }
}

/// حال التفعيلات المعروضة + ما يحقّ لهذا الفاعل.
class PayFixStatus {
  const PayFixStatus({
    required this.enabled,
    required this.canFix,
    required this.ownOnly,
    required this.items,
  });

  /// مطفأة (أو لم تُقرأ): لا زرّ ولا شارة.
  static const off = PayFixStatus(enabled: false, canFix: false, ownOnly: false, items: <int, PayFixItem>{});

  /// الميزة مفتوحةٌ لهذه الصفحة (المفتاح + شركةٌ مدعومة).
  final bool enabled;

  /// هذا الفاعل يصحّح (صاحب الصفحة، أو موظّفٌ بصلاحيّته).
  final bool canFix;

  /// موظّف: يصحّح تفعيلاته هو فقط.
  final bool ownOnly;

  /// بأرقام سطور التفعيل.
  final Map<int, PayFixItem> items;

  PayFixItem? of(int? activationId) => activationId == null ? null : items[activationId];

  /// زرّ سطر التفعيل [activationId]: المصحَّح بلا زرّ (شارته تكفي)؛ وما لم يكتمل (بانتظار حسم، أو عمليّةٌ انقطعت) يُفتح ليُكمَل أو
  /// يُحسم؛ وموظّفٌ بلا الصلاحيّة يرى الزرّ مقفلاً بمكانه (لا إخفاء).
  PaymentVoidAction actionFor(int? activationId) {
    if (!enabled || activationId == null || activationId <= 0) return PaymentVoidAction.none;
    final v = items[activationId];
    if (v != null && v.isDone) return PaymentVoidAction.none;
    if (canFix) return PaymentVoidAction.open;
    return v == null ? PaymentVoidAction.locked : PaymentVoidAction.none;
  }

  PayFixStatus _merge(PayFixStatus o) => PayFixStatus(
        enabled: enabled && o.enabled,
        canFix: canFix && o.canFix,
        ownOnly: ownOnly || o.ownOnly,
        items: {...items, ...o.items},
      );

  static PayFixStatus? fromJson(Map<String, dynamic> j) {
    // ردٌّ بلا `enabled` منطقيّة ليس حالاً (رفضٌ أو خادمٌ أقدم) ⇒ لا شيء.
    if (j['enabled'] is! bool) return null;
    final enabled = j['enabled'] == true;
    final items = <int, PayFixItem>{};
    final list = j['items'];
    if (list is List) {
      for (final raw in list) {
        final it = PayFixItem.fromJson(raw);
        if (it != null) items[it.activationId] = it;
      }
    }
    return PayFixStatus(
      enabled: enabled,
      canFix: enabled && j['can_fix'] == true,
      ownOnly: j['own_only'] == true,
      items: items,
    );
  }
}

/// ما يراه المدير قبل التأكيد.
class PayFixPreview {
  const PayFixPreview({
    required this.activationId,
    required this.subscriber,
    required this.at,
    required this.kind,
    required this.price,
    required this.cash,
    required this.recorderEmployeeId,
    required this.recorderUsername,
    required this.canFix,
    required this.blockedCode,
    required this.blockedMessage,
    required this.existing,
    required this.settlementNumber,
  });

  final int activationId;
  final String? subscriber;
  final DateTime? at;

  /// `cash` · `partial` — null حين لا يُصحَّح السطر.
  final String? kind;

  /// سعر التفعيل — قد يغيب.
  final num? price;

  /// النقد المسجَّل في التفعيل (ما يُصحَّح منه) — null حين لا يُصحَّح السطر.
  final num? cash;

  /// من سجّل التفعيل: موظّفٌ (برقمه واسمه) أو المدير (null).
  final int? recorderEmployeeId;
  final String? recorderUsername;

  final bool canFix;

  /// سبب المنع بنصّ الخادم — حين [canFix] false.
  final String? blockedCode;
  final String? blockedMessage;

  /// قيد تصحيحٍ قائم لهذا التفعيل (صُحّح، بانتظار حسم، أو لم يكتمل).
  final PayFixItem? existing;

  /// التفعيل ضمن تسويةٍ محفوظة بهذا الرقم — التصحيح يقع في الحساب الحاليّ.
  final int? settlementNumber;

  bool get isPartial => kind == 'partial';

  static PayFixPreview? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final act = _map(j['activation']);
    final id = _intOrNull(act['id']);
    if (id == null) return null;
    final rec = _map(act['recorder']);
    final blocked = _map(j['blocked']);
    final canFix = j['can_fix'] == true;
    final kind = _str(act['kind']);
    return PayFixPreview(
      activationId: id,
      subscriber: _str(act['subscriber']),
      at: parseServerUtc(_str(act['at'])),
      kind: kind == 'cash' || kind == 'partial' ? kind : null,
      price: _numOrNull(act['price']),
      cash: _numOrNull(act['cash']),
      recorderEmployeeId: _intOrNull(rec['employee_id']),
      recorderUsername: _str(rec['username']),
      // بلا نقدٍ مقروء لا تصحيح — ولو قال الخادم غير ذلك (لا يُرسل مبلغٌ مجهول)
      canFix: canFix && _numOrNull(act['cash']) != null,
      blockedCode: canFix ? null : _str(blocked['code']),
      blockedMessage: canFix ? null : _str(blocked['message']),
      existing: PayFixItem.fromJson(j['fix']),
      settlementNumber: _intOrNull(j['settlement_number']),
    );
  }
}

/// نتيجة التصحيح أو الحسم. [code] `OUTCOME_UNKNOWN` ومعه [fixId]: الساس لم يؤكّد إضافة الدين — يُحسم بـ[PayFixesApi.resolve].
/// `NETWORK`: الطلب لم يصل الخادم بيقين — يُقرأ الحال من جديد قبل أيّ إعادة.
typedef PayFixResult = ({bool ok, bool duplicate, bool corrected, String? message, String? code, int? fixId});

class PayFixesApi {
  PayFixesApi._();

  /// «كل الشركات» (١٧ ديسمبر — الخادم voids_routed): [company] مفتاح شركة صفّ المشترك — كلّ نداءٍ بها صراحةً (null ⇒ المفتوحة كما
  /// كان). مفتاحٌ غير صالح ⇒ لا طلب (CompanyRoute.explicit كان سيردّه للمفتوحة).
  static bool _bad(String? company) => company != null && !CompanyRoute.keyRe.hasMatch(company);
  static const _badText = 'تعذّر تحديد شركة المشترك — أغلق النافذة وافتحها من جديد';

  /// سقف الخادم لأرقام طلب الحال الواحد (STATUS_MAX_IDS).
  static const maxIds = 300;

  /// صلاحيّة الموظّف (مطفأةٌ افتراضاً عند الخادم، وخارج كلّ دورٍ جاهز).
  static const permission = 'subscribers.fix_payment';

  static bool _on(Object? v) => v == true || v == 1 || v == '1' || v == 'true';

  /// سطر كشفٍ/سجلٍّ/صندوقٍ هو «تصحيح الدفع» نفسه — الخادم يعلّمه `pay_fix` (وفي الساس يبقى معه `pay_void` للنسخ الأقدم).
  static bool isFixRow(Map<String, dynamic> row) => _on(row['pay_fix']);

  /// تفعيلٌ نقديّ (أو جزئيّ) يُعرض عليه الزرّ: تفعيلٌ ليس «غير نقدي»، ولم يُزامَن من الساس (لا مال يمرّ بنا). الخادم يحكم بالباقي
  /// (النقد المقروء، الشركة، من سجّله).
  static bool isCashActivation({required String? actionType, required String? description, bool fromSas = false}) {
    final t = (actionType ?? '').toUpperCase().trim();
    if (t != 'SUBSCRIBER_ACTIVATE') return false;
    if (fromSas) return false;
    return !(description ?? '').contains('غير نقدي');
  }

  /// رقم سطر التفعيل في سطر كشف المشترك — كشف الساس سطوره سطور السجلّ (`id` = رقم التفعيل)؛ كشف دفتر ايرث لنك لا يحمل
  /// تفعيلاً (أنواعه «إضافة دين/تسديد» وحدها) فلا رقم.
  static int? activationIdOf(Map<String, dynamic> txn) {
    final isCash = isCashActivation(
      actionType: txn['action_type']?.toString(),
      description: (txn['description'] ?? txn['action_description'])?.toString(),
      fromSas: _on(txn['from_sas']),
    );
    if (!isCash) return null;
    final id = _intOrNull(txn['id']);
    return id != null && id > 0 ? id : null;
  }

  /// المدفوع فعلاً كما كُتب — أرقامٌ عربيّة/فارسيّة وفواصل مقبولة ⇒ رقمٌ صحيح، أو null.
  static int? parsePaid(String raw) {
    const ar = '٠١٢٣٤٥٦٧٨٩';
    const fa = '۰۱۲۳۴۵۶۷۸۹';
    final b = StringBuffer();
    for (final ch in raw.split('')) {
      final a = ar.indexOf(ch);
      final f = fa.indexOf(ch);
      if (a >= 0) {
        b.write(a);
      } else if (f >= 0) {
        b.write(f);
      } else if (!RegExp(r'[,٬،\s]').hasMatch(ch)) {
        b.write(ch);
      }
    }
    final s = b.toString();
    if (!RegExp(r'^\d{1,13}$').hasMatch(s)) return null;
    return int.tryParse(s);
  }

  /// GET /api/v2/pay-fixes/status?ids= — حال التفعيلات المعروضة. تعذّرها ⇒ [PayFixStatus.off] (لا زرّ ولا شارة).
  /// الأحدث أوّلاً، وما زاد على سقف الخادم بطلبٍ ثانٍ.
  static Future<PayFixStatus> status(Iterable<int> ids, {String? company}) async {
    final list = ids.where((n) => n > 0).toSet().toList()..sort((a, b) => b.compareTo(a));
    if (list.isEmpty || _bad(company)) return PayFixStatus.off;
    PayFixStatus? out;
    for (var i = 0; i < list.length; i += maxIds) {
      final part = list.sublist(i, min(i + maxIds, list.length));
      final r = await _statusOnce(part, company);
      if (r == null) return PayFixStatus.off;
      out = out == null ? r : out._merge(r);
      if (!r.enabled) break;
    }
    return out ?? PayFixStatus.off;
  }

  static Future<PayFixStatus?> _statusOnce(List<int> ids, [String? company]) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/pay-fixes/status',
        queryParameters: {'ids': ids.join(',')},
        options: CompanyRoute.explicit(company),
      );
      // «كل الشركات»: حال شركةٍ أخرى تُقبل حين تُعلن قبول كتابتها الموجَّهة (routed_writes — voids_routed)، وإلّا مطفأة (لا زرّ)
      if (company != null && (r.data ?? const {})['routed_writes'] != true) return PayFixStatus.off;
      return PayFixStatus.fromJson(r.data ?? const {});
    } catch (e) {
      _log('pay-fixes/status', e);
      return null;
    }
  }

  /// GET /api/v2/pay-fixes/preview/:id — قراءةٌ بلا كتابة.
  static Future<({PayFixPreview? data, String? message, String? code})> preview(int activationId, {String? company}) async {
    if (_bad(company)) return (data: null, message: _badText, code: null);
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/pay-fixes/preview/$activationId',
        options: CompanyRoute.explicit(company),
      );
      final body = r.data ?? const {};
      // ⚠️ الرفض يصل ردّاً لا رميةً (`validateStatus: s < 500`) — رسالة الخادم العربيّة في الجسم.
      final data = body['success'] == true ? PayFixPreview.fromJson(body['data']) : null;
      if (data == null) {
        return (data: null, message: _str(body['message']) ?? 'تعذّرت قراءة التفعيل', code: _str(body['code']));
      }
      return (data: data, message: null, code: null);
    } on DioException catch (e) {
      _log('pay-fixes/preview', e);
      return (data: null, message: _message(e, 'تعذّرت قراءة التفعيل — تحقّق من الاتصال'), code: _code(e));
    } catch (e) {
      _log('pay-fixes/preview', e);
      return (data: null, message: 'تعذّرت قراءة التفعيل', code: null);
    }
  }

  /// POST /api/v2/pay-fixes — يصحّح دفع التفعيل [activationId].
  ///
  /// [expectCash] و[expectSubscriber]: ما عُرض (النقد من المعاينة، ويوزر المشترك من القائمة) — الخادم يطابقهما بسطر التفعيل قبل
  /// أيّ شيء (رقمٌ من قائمةٍ أخرى أو صفحةٌ قديمة لا يصحّحان تفعيلاً غير المقصود). [paid] للجزئيّ وحده: المدفوع فعلاً.
  static Future<PayFixResult> run({
    required int activationId,
    required PayFixTo to,
    int? paid,
    required num expectCash,
    required String expectSubscriber,
    String? reason,
    String? company,
  }) {
    final why = (reason ?? '').trim();
    return _post('/api/v2/pay-fixes', {
      'activation_id': activationId,
      'to': to.wire,
      if (to == PayFixTo.partial && paid != null) 'paid': paid,
      'expect_cash': expectCash == expectCash.roundToDouble() ? expectCash.round() : expectCash,
      'expect_subscriber': expectSubscriber,
      if (why.isNotEmpty) 'reason': why,
    }, 'تعذّر تصحيح الدفع', company);
  }

  /// POST /api/v2/pay-fixes/:id/resolve — حسم تصحيحٍ لم تتأكّد نتيجته: [applied] true «انضاف الدين» (يُسجَّل التصحيح بلا إضافةٍ
  /// ثانية) · false «ما انضاف» (يُسقط القيد والتفعيل كما كان).
  static Future<PayFixResult> resolve(int fixId, {required bool applied, String? company}) =>
      _post('/api/v2/pay-fixes/$fixId/resolve', {'applied': applied}, 'تعذّر الحسم', company);

  static Future<PayFixResult> _post(String path, Map<String, dynamic> data, String fallback, [String? company]) async {
    if (_bad(company)) return (ok: false, duplicate: false, corrected: false, message: _badText, code: null, fixId: null);
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        path,
        data: data,
        options: CompanyRoute.explicit(company),
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      final d = _map(body['data']);
      return (
        ok: ok,
        duplicate: ok && body['duplicate'] == true,
        corrected: ok && d['corrected'] == true,
        message: ok ? null : (_str(body['message']) ?? fallback),
        code: ok ? null : _str(body['code']),
        fixId: _intOrNull(ok ? d['fix_id'] : body['fix_id']),
      );
    } on DioException catch (e) {
      _log(path, e);
      // انقطع أو ردّ 5xx: لا نعرف هل نُفّذ — الخادم لا يكرّر (قيدٌ واحد لكلّ تفعيل)، والحال يُقرأ من جديد قبل أيّ إعادة.
      return (
        ok: false,
        duplicate: false,
        corrected: false,
        message: _message(e, 'انقطع الاتصال — حدّث القائمة لترى حال التفعيل قبل أن تعيد'),
        code: _code(e) ?? 'NETWORK',
        fixId: null,
      );
    } catch (e) {
      _log(path, e);
      return (ok: false, duplicate: false, corrected: false, message: fallback, code: null, fixId: null);
    }
  }

  static String _message(DioException e, String fallback) {
    final b = e.response?.data;
    final m = b is Map ? b['message']?.toString() : null;
    return (m == null || m.isEmpty) ? fallback : m;
  }

  static String? _code(DioException e) {
    final b = e.response?.data;
    return b is Map ? b['code']?.toString() : null;
  }

  static void _log(String endpoint, Object err) {
    if (kReleaseMode) return;
    if (err is DioException) {
      debugPrint('🔴 $endpoint: status=${err.response?.statusCode} body=${err.response?.data}');
    } else {
      debugPrint('🔴 $endpoint: $err');
    }
  }
}
