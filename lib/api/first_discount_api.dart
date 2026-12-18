import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'company_route.dart';

/// «خصم أوّل تفعيل» (٢٩ نوفمبر ٢٠٢٦ — الخادم `server/firstDiscount.js`، المالك: «المشترك الجديد من نضيفه… نسويله توكل يكون معطل
/// خصم للمشترك… يكتب خصم ٥ يظهر خصم ٥٠٠٠ يظهر السعر ٣٥٠٠٠»، ثمّ «الخصم فقط لاول تفعيل» · «نضيفها صلاحيات للموظف» · «كل الشركات»).
///
/// - الحال من الخادم: `GET /api/v2/first-discount/status` ⇒ `{enabled, allowed, max, locked_reason?}` — enabled = المفتاح مفتوحٌ للصفحة
///   وشركتها تُضيف من هنا؛ allowed = المدير دائماً والموظّف بصلاحيّته (مقفلٌ لا مخفيّ). أيّ تعذّر ⇒ مطفأ (لا يظهر المفتاح).
/// - الإدخال بالآلاف للمختصر: أقلّ من ١٠٠٠ ⇒ ×١٠٠٠ («5» ⇒ 5,000، «2.5» ⇒ 2,500)، وما فوقه كما كُتب. يُرسل `first_discount` بالدينار.
/// - الخادم يحكم (يطرحه من سعره هو بالتفعيل الأوّل ولا يتجاوز السعر)؛ ما يُعرض هنا معاينةٌ بسعر الباقة المعروض.
/// الويب يقرأ الشكل نفسه في `client-v2/src/lib/first-discount.ts` — أيّ تغييرٍ هنا يُنقل هناك.

const int kFirstDiscountMax = 10000000;

@immutable
class FirstDiscountStatus {
  const FirstDiscountStatus({required this.enabled, required this.allowed, this.max = kFirstDiscountMax, this.lockedReason});

  final bool enabled;
  final bool allowed;
  final int max;
  final String? lockedReason;

  static const off = FirstDiscountStatus(enabled: false, allowed: false);

  /// ردّ الخادم ⇒ الحال (ردٌّ آمنٌ فارغ من موجّهٍ لا يعرف المسار، أو غير ذلك ⇒ مطفأ).
  factory FirstDiscountStatus.fromJson(Object? raw) {
    if (raw is! Map || raw['success'] != true || raw['enabled'] != true) return off;
    final m = raw['max'];
    final max = m is num && m > 0 ? m.toInt() : kFirstDiscountMax;
    final lr = raw['locked_reason'];
    return FirstDiscountStatus(
      enabled: true,
      allowed: raw['allowed'] == true,
      max: max,
      lockedReason: lr is String && lr.trim().isNotEmpty ? lr.trim() : null,
    );
  }
}

const _ar = '٠١٢٣٤٥٦٧٨٩';
const _fa = '۰۱۲۳۴۵۶۷۸۹';

String _latin(String raw) {
  final b = StringBuffer();
  for (final ch in raw.split('')) {
    final i = _ar.indexOf(ch);
    final j = _fa.indexOf(ch);
    b.write(i >= 0 ? '$i' : j >= 0 ? '$j' : (ch == '٫' ? '.' : ch));
  }
  return b.toString();
}

/// ما كتبه الوكيل ⇒ الدنانير: فارغ ⇒ 0، «5» ⇒ 5000، «2.5» ⇒ 2500، «7500» ⇒ 7500، وغير المفهوم ⇒ null.
int? parseFirstDiscountInput(String raw) {
  final s = _latin(raw).replaceAll(RegExp(r'[,،٬\s]'), '');
  if (s.isEmpty) return 0;
  if (!RegExp(r'^\d+(\.\d+)?$').hasMatch(s)) return null;
  final n = double.tryParse(s);
  if (n == null || !n.isFinite) return null;
  if (n < 1000) return (n * 1000).round();
  // ١٠٠٠ فما فوق كما كُتب: عددٌ صحيح وحده (1500.5 ⇒ تالف — كالموقع Number.isSafeInteger)
  if (n != n.truncateToDouble() || n > 9007199254740991) return null;
  return n.toInt();
}

@immutable
class FirstDiscountView {
  const FirstDiscountView({required this.amount, this.error, this.after});

  /// المبلغ بالدينار (0 = لا خصم).
  final int amount;

  /// سببٌ يمنع الإرسال (بالعربيّ) أو null.
  final String? error;

  /// السعر بعد الخصم حين يُعرف سعر الباقة، وإلّا null.
  final num? after;

  static const none = FirstDiscountView(amount: 0);

  /// جزء الجسم المُرسل: الخصم حين يُطلب خصمٌ صالح، وإلّا null (الطلب كما كان حرفاً).
  int? get toSend => amount > 0 && error == null ? amount : null;
}

/// حال الحقل للعرض والتحقّق: مطفأ ⇒ لا شيء؛ مفعَّلٌ فارغ ⇒ «اكتب مبلغ الخصم»؛ أكبر من سعر الباقة المعروف ⇒ خطأ.
FirstDiscountView firstDiscountView({required bool on, required String raw, num? price, int max = kFirstDiscountMax}) {
  if (!on) return FirstDiscountView.none;
  final amount = parseFirstDiscountInput(raw);
  final p = price != null && price > 0 ? price : null;
  if (amount == null) return const FirstDiscountView(amount: 0, error: 'مبلغ الخصم غير صالح — اكتبه رقماً (مثلاً 5 = 5,000)');
  if (amount <= 0) return const FirstDiscountView(amount: 0, error: 'اكتب مبلغ الخصم أو أطفئ «خصم أوّل تفعيل»');
  if (amount > max) return FirstDiscountView(amount: amount, error: 'مبلغ الخصم كبير جدّاً');
  if (p != null && amount > p) return FirstDiscountView(amount: amount, error: 'الخصم أكبر من سعر الباقة');
  return FirstDiscountView(amount: amount, after: p == null ? null : p - amount);
}

/// ردّ الإضافة ⇒ تنبيهٌ حين طُلب خصمٌ ولم يُحفظ (أُضيف المشترك بلاه) — أو null.
String? firstDiscountSaveWarning(Object? body) {
  final d = body is Map ? body['data'] : null;
  final fd = d is Map ? d['first_discount'] : null;
  if (fd is Map && fd['saved'] == false) return 'أُضيف المشترك لكن لم يُحفظ «خصم أوّل تفعيل» — اخصمه يدويّاً عند تفعيله الأوّل';
  return null;
}

class FirstDiscountApi {
  FirstDiscountApi._();

  /// للاختبار: يحلّ محلّ النداء (بلا شبكة).
  @visibleForTesting
  static Future<FirstDiscountStatus> Function()? debugStatus;

  /// حال صفحة النافذة — [key] شركةٌ من «كل الشركات» غير المفتوحة (١٩ ديسمبر — المالك: «لازم يتعمم بكل الشركات»): يُسأل خادمها
  /// بمفتاحها (مدخل first-discount-status الموجَّه)، والإضافة الموجَّهة تحمل المبلغ فيطبّق خادمها بوّاباته؛ null ⇒ المفتوحة صراحةً كما
  /// كانت. تعذّرٌ أو رفض الموجِّه (فايبر اكس بلا إضافة، خادمٌ أقدم) ⇒ مطفأ.
  static Future<FirstDiscountStatus> status({String? key}) async {
    final f = debugStatus;
    if (f != null) return f();
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/first-discount/status',
        options: CompanyRoute.explicit(key),
      );
      return FirstDiscountStatus.fromJson(r.data);
    } on DioException {
      return FirstDiscountStatus.off;
    } catch (_) {
      return FirstDiscountStatus.off;
    }
  }
}
