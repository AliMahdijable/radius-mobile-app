import 'package:flutter/foundation.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

import '../api/api_client.dart';
import '../api/company_route.dart';
import '../core/util/format.dart';

/// «تسديد بخصم» (٧ ديسمبر ٢٠٢٦ — server/payDiscount.js): مشتركٌ عليه 60 يجيب 50 ويطلب خصماً — التسديد والخصم بعمليّةٍ واحدة.
/// الخادم يقرّر ويرفض قبل أيّ كتابة (المفتاح pay_discount للصفحة، صلاحيّة الموظّف subscribers.pay_debt_discount وسقفه،
/// المستلم + الخصم ≤ الدين)؛ هنا القدرة (GET /api/v2/pay-discount) والاختيار والتحقّق المسبق وجسم الطلب.
@immutable
class PayDiscountCap {
  const PayDiscountCap({required this.enabled, required this.allowed, this.maxAmount, this.maxPct});

  /// مفتوحٌ للصفحة ⇒ يظهر القسم (مقفلاً للموظّف بلا صلاحيّة).
  final bool enabled;

  /// يقدر هذا الفاعل على الخصم (المدير دائماً، والموظّف بصلاحيّته).
  final bool allowed;

  /// سقف الموظّف: أقصى مبلغٍ لكلّ عمليّة، وأقصى نسبةٍ من الدين قبل التسديد — null = بلا حدّ.
  final double? maxAmount;
  final int? maxPct;

  static const off = PayDiscountCap(enabled: false, allowed: false);

  static double? _pos(Object? v) {
    final n = v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
    return n != null && n.isFinite && n > 0 ? n : null;
  }

  /// ردّ الخادم ⇒ القدرة؛ أيّ شكلٍ آخر (ومنه 404 خادمٍ أقدم) = مطفأ — لا قسم، والتسديد كما كان.
  /// «كل الشركات» (١٧ ديسمبر — الخادم moneyopts_routed): القدرة من ردٍّ موجَّه تُقبل حين يعلن خادم الشركة كتابتها الموجَّهة
  /// (routed_writes: true) وحده — وإلّا مطفأة (لا حقل). الردّ العاديّ كما كان حرفاً.
  static PayDiscountCap fromJson(Object? body, {bool routed = false}) {
    if (body is! Map || body['enabled'] != true) return off;
    if (routed && body['routed_writes'] != true) return off;
    final caps = body['caps'] is Map ? body['caps'] as Map : const {};
    final pct = _pos(caps['max_pct']);
    return PayDiscountCap(
      enabled: true,
      allowed: body['allowed'] == true,
      maxAmount: _pos(caps['max_amount']),
      maxPct: pct == null ? null : (pct > 100 ? 100 : pct.round()),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PayDiscountCap && other.enabled == enabled && other.allowed == allowed && other.maxAmount == maxAmount && other.maxPct == maxPct;

  @override
  int get hashCode => Object.hash(enabled, allowed, maxAmount, maxPct);
}

/// بلا خصم (الافتراضيّ) · «خصم الباقي» (الدين − المستلم) · مبلغٌ يكتبه الوكيل.
enum PayDiscountMode { none, rest, amount }

/// الخصم المتوقَّع وما يمنع الإرسال (قاعدة الخادم payDiscount.decide نفسها).
@immutable
class PayDiscountPlan {
  const PayDiscountPlan(this.discount, this.error);
  final double discount;
  final String? error;
  static const none = PayDiscountPlan(0, null);
}

abstract final class PayDiscount {
  static final ValueNotifier<PayDiscountCap> cap = ValueNotifier<PayDiscountCap>(PayDiscountCap.off);

  static DateTime? _at;
  static Future<void>? _inflight;
  static int _gen = 0;

  /// يسأل الخادم — مرّةً كلّ ٦٠ث (شيت التسديد يُفتح ⇒ يسأل)، والطلبات المتزامنة طلبٌ واحد. تعذّرٌ يُبقي ما كان.
  static Future<void> refresh({bool force = false}) {
    final at = _at;
    if (!force && at != null && DateTime.now().difference(at) < const Duration(seconds: 60)) return Future<void>.value();
    final f = _inflight;
    if (f != null) return f;
    final next = _fetch();
    _inflight = next;
    return next;
  }

  /// «كل الشركات» (١٧ ديسمبر — الخادم moneyopts_routed): قدرة شركة الصفّ [key] نفسها (المدير، أو الموظّف بصلاحيّته وسقفه هناك)، تظهر
  /// حين يعلن خادمها كتابتها الموجَّهة. تعذّرٌ ⇒ null (لا قسم، والتسديد كما كان).
  static Future<PayDiscountCap?> capabilityFor(String key) async {
    try {
      final res = await CompanyRoute.run(key, () => ApiClient.dio.get<Map<String, dynamic>>('/api/v2/pay-discount'));
      return PayDiscountCap.fromJson(res.data, routed: true);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _fetch() async {
    final gen = _gen;
    try {
      PayDiscountCap? r;
      try {
        final res = await CompanyRoute.runOpen(() => ApiClient.dio.get<Map<String, dynamic>>('/api/v2/pay-discount'));
        r = PayDiscountCap.fromJson(res.data);
      } catch (_) {
        r = null;
      }
      if (gen != _gen || r == null) return; // جلسةٌ أخرى بدأت بينهما، أو تعذّرت القراءة
      cap.value = r;
      _at = DateTime.now();
    } finally {
      if (gen == _gen) _inflight = null;
    }
  }

  @visibleForTesting
  static void debugSet(PayDiscountCap c) {
    cap.value = c;
    _at = DateTime.now();
  }

  /// جلسةٌ جديدة (خروج/تبديل شركة): لا يرث أحدٌ قدرة سابقه.
  static void reset() {
    _gen++;
    _inflight = null;
    _at = null;
    cap.value = PayDiscountCap.off;
  }

  static String _fmt(num n) {
    final s = n.round().abs().toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  /// الخصم المتوقَّع قبل الإرسال. debt = null ⇒ الدين مخفيٌّ عن الموظّف: لا «خصم الباقي» ولا تحقّقٌ بالدين (الخادم يحكم).
  static PayDiscountPlan plan({
    required PayDiscountMode mode,
    required int digits,
    required double amount,
    required double? debt,
    required PayDiscountCap cap,
  }) {
    if (mode == PayDiscountMode.none || !cap.enabled || !cap.allowed) return PayDiscountPlan.none;
    final amt = amount.isFinite && amount > 0 ? amount : 0.0;
    double d;
    if (mode == PayDiscountMode.rest) {
      if (debt == null) return PayDiscountPlan(0, tl('اكتب مبلغ الخصم'));
      if (amt <= 0) return PayDiscountPlan(0, tl('اكتب المبلغ المستلم أوّلاً'));
      d = ((debt - amt) * 100).roundToDouble() / 100;
      if (d <= 0) return PayDiscountPlan(0, tl('المستلم يغطّي الدين كلّه — لا باقي للخصم'));
    } else {
      d = digits.toDouble();
      if (d <= 0) return PayDiscountPlan(0, tl('اكتب مبلغ الخصم'));
      if (digits % 250 != 0) return PayDiscountPlan(d, tl('الخصم يجب أن يكون من مضاعفات 250'));
      if (debt != null && amt + d > debt) {
        return PayDiscountPlan(d, tl('المستلم والخصم ({0}) أكثر من الدين ({1})', [_fmt(amt + d), _fmt(debt)]));
      }
    }
    final maxA = cap.maxAmount;
    if (maxA != null && d > maxA) return PayDiscountPlan(d, tl('أقصى خصمٍ لك بالعمليّة {0}', [_fmt(maxA)]));
    final pct = cap.maxPct;
    if (pct != null && debt != null) {
      final lim = (debt * pct / 100 * 100).roundToDouble() / 100;
      if (d > lim) return PayDiscountPlan(d, tl('أقصى خصمٍ لك {0}% من الدين ({1})', ['$pct', _fmt(lim)]));
    }
    return PayDiscountPlan(d, null);
  }

  /// جسم الطلب: لا شيء بلا خصم (الطلب كما كان حرفاً).
  static Map<String, Object> body(PayDiscountMode mode, int digits, PayDiscountCap cap) {
    if (!cap.enabled || !cap.allowed || mode == PayDiscountMode.none) return const {};
    if (mode == PayDiscountMode.rest) return const {'discountRest': true};
    return digits > 0 ? {'discount': digits} : const {};
  }

  /// سطر سقف الموظّف تحت القسم — '' للمدير وبلا سقف.
  static String capHint(PayDiscountCap cap) {
    final parts = <String>[
      if (cap.maxAmount != null) tl('{0} بالعمليّة', ['$kCurrencyCode ${_fmt(cap.maxAmount!)}']),
      if (cap.maxPct != null) tl('{0}% من الدين', ['${cap.maxPct}']),
    ];
    return parts.isEmpty ? '' : tl('أقصى خصمٍ لك: {0}', [parts.join(' · ')]);
  }
}
