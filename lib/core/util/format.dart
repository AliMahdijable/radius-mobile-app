/// Tiny formatting helpers. No locale dance — IQD only, en_US digits for
/// readability (per user feedback: ٥٤٠٬٠٠٠ harder than 540,000).
library;

import 'package:rad_mysvcs/core/i18n/tl.dart';

final _grouper = RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))');

/// 540000 → "540,000". Negative-safe (strips the sign — callers add it).
String formatIQD(num value) {
  final s = value.abs().round().toString();
  return s.replaceAllMapped(_grouper, (m) => '${m[1]},');
}

/// كـ[formatIQD] لكن **بإشارة السالب** («−110,378,803»): لرصيدٍ قد يكون بالسالب — رصيد المدير في الساس (مديرٌ يعمل بالآجل،
/// والأدمن الرئيسيّ رصيده سالبٌ دائماً). يُعرض في نصٍّ اتّجاهه LTR (صفوف الأوراق) أو معزول — وإلّا قفز الناقص يمين الرقم.
String formatIQDSigned(num value) => '${value < 0 ? '−' : ''}${formatIQD(value)}';

/// رمز العملة بالتطبيق كلّه عدا الوصل (المالك ١ ديسمبر: «وحدهن IQD» ثمّ «عممها على كل التطبيق عدا الوصل»). الوصل المطبوع وإعداد
/// عملته ونصوص الرسائل تبقى كما هي («د.ع»).
const String kCurrencyCode = 'IQD';

/// نصٌّ من الخادم بمبالغ «2,000 د.ع» ⇒ «IQD 2,000» (الرمز قبل الرقم) — لرسائل التطبيق وعرضه حين يضمّ نصّاً كتبه الخادم (وصف
/// الفائدة). الخادم وسجلّاته وإشعاره كما هي («د.ع»). المالك ١ ديسمبر: «اي نعم» على نصوص الرسائل.
String iqdText(String s) =>
    s.replaceAllMapped(RegExp(r'(-?[\d,]+(?:\.\d+)?)\s*د\.ع'), (m) => '$kCurrencyCode ${m[1]}');

/// الرقم وعملته بمسافةٍ لاصقة (U+00A0) في نصّ رسالةٍ تخرج من واتساب الوكيل — كالخادم حرفاً (server/iqdText، ٢١ ديسمبر ٢٠٢٦؛
/// المالك على صورة «الدين الحالي : 40,000» و«IQD» وحدها بالسطر التالي: «ليش ما تطلع ويا السعر ملزقة فيه»). الواتساب يكسر السطر
/// عند آخر مسافةٍ تسعها الفقاعة، فكانت العملة تنزل وحدها؛ اللاصقة لا يُكسر عندها: الرقم وعملته ينزلان معاً. العرض والترتيب كما هما.
/// «N IQD» و«IQD N» و«N دينار [عراقي]»؛ «N د.ع» باختيار الوكيل لاصقةٌ أصلاً (U+202F). للرسائل وحدها — لا للـPDF (مكتبته تقسم
/// الأسطر عند كلّ مسافة وقد لا يملك خطّه رسمها). متساوية القوى.
String glueCurrency(String s) {
  var out = s;
  if (out.contains('IQD')) {
    out = out
        .replaceAllMapped(RegExp(r'(\d)[ \t]+(?=IQD(?![A-Za-z]))'), (m) => '${m[1]}\u00a0')
        .replaceAllMapped(RegExp(r'(?<![A-Za-z])(IQD)[ \t]+(?=-?\d)'), (m) => '${m[1]}\u00a0');
  }
  if (out.contains('دينار')) {
    out = out.replaceAllMapped(
        RegExp(r'(\d)[ \t]+دينار([ \t]+عراقي)?'), (m) => '${m[1]}\u00a0دينار${m[2] != null ? '\u00a0عراقي' : ''}');
  }
  return out;
}

/// المبلغ برمز العملة داخل نصّ: «IQD 1,285,000» — الرمز **قبل** الرقم: تسلسلٌ لاتينيّ واحد يُرسم كما كُتب في السطر العربيّ، فيقع
/// الرمز يسار الرقم كبلاطة الرصيد، بلا محارف اتّجاهٍ خفيّة (قد لا يملك خطّ PDF رسمها).
String withCurrency(String amount) => '$kCurrencyCode $amount';

/// 0.12 → "+12%", -0.05 → "-5%", 0 → "0%".
String formatDeltaPct(double ratio) {
  final pct = (ratio * 100).round();
  if (pct == 0) return '0%';
  return '${pct > 0 ? '+' : ''}$pct%';
}

/// يحوّل الأرقام العربيّة الهنديّة (٠-٩) والفارسيّة (۰-۹) إلى Latin (0-9).
///
/// السبب: أسماء الأجهزة الي فيها أرقام هنديّة تظهر مشوّشة بالخط Cairo
/// (١ يشبه l، ٢ يشبه r)، والمستخدم يظنّ العرض مكسور. iOS يحوّل تلقائياً
/// عند الكتابة بلوحة عربيّة. نطبّق التحويل عند العرض بدون تعديل الـDB
/// (المستخدم يقدر يعدّل الاسم لاحقاً لو حبّ).
///
/// null-safe، empty-safe.
String? normalizeDigits(String? input) {
  if (input == null || input.isEmpty) return input;
  final arabicIndic = tl('٠١٢٣٤٥٦٧٨٩');
  final extendedArabic = tl('۰۱۲۳۴۵۶۷۸۹'); // Persian/Urdu
  final sb = StringBuffer();
  for (final code in input.runes) {
    // Arabic-Indic 0-9: U+0660 → U+0669
    if (code >= 0x0660 && code <= 0x0669) {
      sb.writeCharCode(0x0030 + (code - 0x0660));
    }
    // Extended Arabic-Indic (Persian/Urdu): U+06F0 → U+06F9
    else if (code >= 0x06F0 && code <= 0x06F9) {
      sb.writeCharCode(0x0030 + (code - 0x06F0));
    } else {
      sb.writeCharCode(code);
    }
  }
  final s = sb.toString();
  assert(!s.contains(RegExp('[$arabicIndic$extendedArabic]')));
  return s;
}

/// عددٌ بتمييزه على قواعد العربيّة (بالصيغة المجرورة بعد «منذ»): 1 «ساعة» · 2 «ساعتين» · 3–10 «7 ساعات»
/// · 11–99 «15 ساعة» · المئات «100 ساعة». المالك ٢٥ أكتوبر (صورة الأجهزة): «منذ 7 ساعة».
String arCount(int n, {required String one, required String two, required String few, required String many}) {
  if (n == 1) return AppLang.english ? '1 $one' : one; // بالإنجليزيّ «1 day ago» لا «day ago»
  if (n == 2) return two;
  final r = n % 100;
  if (r >= 3 && r <= 10) return '$n $few';
  if (r <= 2) return '$n $one';
  return '$n $many';
}

String arMinutes(int n) => arCount(n, one: tl('دقيقة'), two: tl('دقيقتين'), few: tl('دقائق'), many: tl('دقيقة'));
String arHours(int n) => arCount(n, one: tl('ساعة'), two: tl('ساعتين'), few: tl('ساعات'), many: tl('ساعة'));
String arDays(int n) => arCount(n, one: tl('يوم'), two: tl('يومين'), few: tl('أيام'), many: tl('يوماً'));
String arWeeks(int n) => arCount(n, one: tl('أسبوع'), two: tl('أسبوعين'), few: tl('أسابيع'), many: tl('أسبوعاً'));
String arMonths(int n) => arCount(n, one: tl('شهر'), two: tl('شهرين'), few: tl('أشهر'), many: tl('شهراً'));
/// «مرّة» · «مرّتين» · «5 مرّات» · «11 مرّة»؛ بالإنجليزيّ once · twice · N times (ترجمة «مرّة» وحدها once).
String arTimes(int n) => AppLang.english
    ? (n == 1 ? 'once' : (n == 2 ? 'twice' : '$n times'))
    : arCount(n, one: 'مرّة', two: 'مرّتين', few: 'مرّات', many: 'مرّة');

/// 3 → "قبل 3د", 67 → "قبل 1س", 1500 → "قبل يوم".
String humanMinutesAgo(int minutes) {
  if (minutes < 1) return tl('الآن');
  if (minutes < 60) return tl('قبل {0} د', [minutes]);
  final hours = minutes ~/ 60;
  if (hours < 24) return tl('قبل {0} س', [hours]);
  final days = hours ~/ 24;
  if (days == 1) return tl('قبل يوم');
  return tl('قبل {0}', [arDays(days)]);
}
