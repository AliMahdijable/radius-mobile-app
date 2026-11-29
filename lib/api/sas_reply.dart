import 'package:dio/dio.dart';

// ─────────────────────────────────────────────────────────────────
// «ساس الشركة لم يُجب» — رسالة الخادم للمدير (٢٩ نوفمبر، المالك: «اي سوي الرسائل الواضحة بالتطبيق هم»).
//
// الخادم (`93537cf`، server/sasUpstream.js `noReply`): كلمة سرّ المشترك، وبيانات التفعيل، وخيارات التمديد، والمدراء
// (`/api/v2/managers` و`/full`) تردّ **503** `{code: SAS_UNREACHABLE | SAS_BUSY, message}` حين لا يجيب ساس الشركة (مهلة، قطع،
// 5xx، مشغول) — كانت 500 «فشل جلب…» (٢٨ نوفمبر: ٣٢ مرّةً مساءً). ApiClient يعيد GET المرفوض بـ503 مرّةً بعد ١٫٢ث، ثمّ يصل
// الخطأ هنا: نصّ الخادم العربيّ كما هو — بدل شاشةٍ فارغة («لا يوجد مدراء»)، أو مؤشّرٍ يدور بلا نهاية (كلمة السرّ)، أو «تعذّر» عامّة.
//
// null لغير هذين الرمزين (رفض الساس الصريح 401/403/404، صلاحيّتنا، الشبكة) ⇒ الشاشة تبقي سلوكها السابق حرفاً:
// المدير الفرعيّ بلا مدراء تحته يرى قائمةً فارغة كما كان، لا خطأً.
// ─────────────────────────────────────────────────────────────────

/// رموز «لم يُجب» كما يرسلها الخادم (REPLIES.down / REPLIES.busy).
const sasNoReplyCodes = {'SAS_UNREACHABLE', 'SAS_BUSY'};

const _fallback = {
  'SAS_UNREACHABLE': 'ساس الشركة لا يستجيب الآن — أعد المحاولة بعد قليل',
  'SAS_BUSY': 'الساس مشغولٌ الآن — أعد المحاولة بعد قليل',
};

/// رسالة الخادم حين لم يُجب ساس الشركة — من `DioException` (503) أو من جسم ردٍّ `success: false`؛ وإلّا null.
/// الرسالة الفارغة تأخذ نصّ الخادم نفسه لرمزها (لا يصل المديرَ رمزٌ لاتينيّ).
String? sasNoReplyMessage(Object? errorOrBody) {
  final body = errorOrBody is DioException ? errorOrBody.response?.data : errorOrBody;
  if (body is! Map) return null;
  final code = body['code'];
  if (code is! String || !sasNoReplyCodes.contains(code)) return null;
  final m = body['message'];
  final text = m is String ? m.trim() : '';
  return text.isNotEmpty ? text : _fallback[code];
}
