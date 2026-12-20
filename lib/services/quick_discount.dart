import 'package:flutter/foundation.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

import '../core/util/format.dart';
import 'employee_visibility.dart';

/// «الخصم السريع» عند التفعيل (٢٠ ديسمبر ٢٠٢٦ — server/quickDiscount.js). المالك: «من يفعل نقدي نقدر نسوي له خصم سريع … الكارت عليه
/// ب40 فنسوي له خصم 5000 او مبلغ معين احنا نكتبه، فهذا المبلغ من ينخصم يكون يسجل بالتقارير … بس بالحالات النقدية، والحالات بالتفعيل
/// الجزئي كذلك … من ينطي [مبلغاً] قيمته اعلى من الاشتراك مو اقل». الخادم يقرّر ويرفض قبل أيّ نداءٍ للشركة (المفتاح quick_discount
/// للصفحة، صلاحيّة الموظّف subscribers.quick_discount وسقفه، النقديّ أو الجزئيّ الذي يغطّي الاشتراك، أقلّ من السعر)؛ هنا العرض من
/// نافذة التفعيل (activation-data.quick_discount)، والتحقّق المسبق، وسطر التقارير.
const int kQuickDiscountStep = 250;
const String kQuickDiscountPerm = 'subscribers.quick_discount';

/// مبالغ الضغطة الواحدة — يُعرض منها ما هو دون السعر وضمن السقف.
const List<int> kQuickDiscountPresets = [1000, 2000, 5000];

/// ما يعرضه الخادم بنافذة التفعيل حين تُفتح الميزة للصفحة — غيابه = لا حقل. [allowed] false = موظّفٌ بلا الصلاحيّة (مقفلٌ لا مخفيّ).
@immutable
class QuickDiscountQuote {
  const QuickDiscountQuote({required this.allowed, this.maxAmount, this.step = kQuickDiscountStep});

  final bool allowed;

  /// سقف الموظّف لكلّ عمليّة — null = بلا حدّ.
  final int? maxAmount;
  final int step;

  static int? _pos(Object? v) {
    final n = v is num ? v : num.tryParse('${v ?? ''}');
    return n != null && n.isFinite && n > 0 ? n.round() : null;
  }

  /// activation-data.quick_discount ⇒ العرض، أو null (لا حقل والتفعيل كما كان).
  static QuickDiscountQuote? parse(Object? v) {
    if (v is! Map) return null;
    return QuickDiscountQuote(allowed: v['allowed'] == true, maxAmount: _pos(v['max_amount']), step: _pos(v['step']) ?? kQuickDiscountStep);
  }
}

/// نوع الدفع كما يراه التحقّق (نافذة التفعيل تحوّل نوعها إليه).
enum QuickDiscountPay { cash, partial, debt }

/// المكتوب، وما يُرسل، وما يمنع الإرسال.
@immutable
class QuickDiscountState {
  const QuickDiscountState(this.amount, this.applied, this.error);

  /// ما كتبه الوكيل.
  final int amount;

  /// ما يُطرح ويُرسل `quickDiscount` — صفرٌ حين لا يسري أو فيه خطأ.
  final int applied;

  /// نصٌّ يمنع الإرسال — null سليم.
  final String? error;

  static const none = QuickDiscountState(0, 0, null);
}

abstract final class QuickDiscount {
  /// الخصم المطبَّق والتحقّق قبل الإرسال — قاعدة الخادم quickDiscount.decide نفسها. [price] = سعر هذا التفعيل قبل الخصم السريع
  /// (لكلّ أشهره)، [partial] = المدفوع بالجزئيّ، [fee] = «زيادة الآجل» المعروضة الآن.
  static QuickDiscountState state({
    required QuickDiscountQuote? quote,
    required int digits,
    required num price,
    required QuickDiscountPay pay,
    required num partial,
    required num fee,
  }) {
    final n = digits > 0 ? digits : 0;
    if (quote == null || !quote.allowed || n <= 0 || pay == QuickDiscountPay.debt) return QuickDiscountState(n, 0, null);
    QuickDiscountState err(String e) => QuickDiscountState(n, 0, e);
    final step = quote.step > 0 ? quote.step : kQuickDiscountStep;
    if (n % step != 0) return err(tl('الخصم من مضاعفات {0}', ['$step']));
    if (price <= 0) return err(tl('انتظر سعر التفعيل ثمّ اكتب الخصم'));
    if (n >= price) return err(tl('الخصم يجب أن يكون أقلّ من سعر التفعيل ({0})', [formatIQD(price)]));
    final cap = quote.maxAmount;
    if (cap != null && n > cap) return err(tl('أقصى خصمٍ لك بالعمليّة {0}', [formatIQD(cap)]));
    if (fee > 0) return err(tl('الخصم السريع لا يجتمع مع «زيادة الآجل» — أزل الزيادة أوّلاً'));
    if (pay == QuickDiscountPay.partial && !(partial >= price - n)) {
      return err(tl('مع الدفع الجزئيّ يُقبل الخصم حين يغطّي المدفوع الاشتراك بعد الخصم ({0})', [formatIQD(price - n)]));
    }
    return QuickDiscountState(n, n, null);
  }

  /// المبالغ الجاهزة المعروضة: دون السعر، وضمن سقف الموظّف، ومن مضاعفات الخطوة.
  static List<int> presets(QuickDiscountQuote quote, num price) {
    final step = quote.step > 0 ? quote.step : kQuickDiscountStep;
    final cap = quote.maxAmount;
    return [
      for (final p in kQuickDiscountPresets)
        if (p % step == 0 && price > 0 && p < price && (cap == null || p <= cap)) p,
    ];
  }

  /// ما خُصم من سعر تفعيلٍ بالخصم السريع — خارج مبلغ الحركة (المبلغ بعد الخصم). من وصف الحركة الذي يكتبه الخادم لكلّ الشركات
  /// («(خصم سريع 5000)» لساس فور، و«، خصم سريع 5000» لايرث لنك وفايبر اكس والمُضافة). 0 بلاه.
  static num ofDesc(String? desc) {
    final m = RegExp(r'خصم سريع\s*([0-9][0-9,٬]*)').firstMatch(desc ?? '');
    if (m == null) return 0;
    final n = num.tryParse(m.group(1)!.replaceAll(RegExp('[,٬]'), ''));
    return n != null && n.isFinite && n > 0 ? n : 0;
  }

  /// «بعد خصم سريع 5,000» — سطرٌ صغير تحت مبلغ الحركة (المبلغ بعد الخصم)؛ null بلاه. «ما يراه الموظّف»: الخصم من «سعر الباقة» ⇒
  /// لمن أُخفي عنه السعر لا سطر (كنافذة التفعيل).
  static String? note(num d) => d > 0 && Sees.prices ? tl('بعد خصم سريع {0}', [formatIQD(d)]) : null;
}
