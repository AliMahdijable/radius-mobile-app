import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../platform/store_policy.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// يحوّل أيّ خطأ إلى جملة عربيّة قصيرة تصلح للعرض.
///
/// 🐛 بلاغ 2026-08-31 بصورة: شاشة الأجهزة تعرض
///   «DioException [connection timeout]: The request connection took longer
///    than 0:00:20.000000 … try raising the RequestOptions.connectTimeout»
///
/// نصٌّ إنجليزيّ يخاطب مبرمجاً لا مديراً، ويطلب منه تعديل إعداد في كود
/// لا يملكه. والمعلومة الوحيدة المفيدة فيه — «الشبكة لم تستجب» — مدفونة
/// في سطرين من تفاصيل داخليّة.
///
/// ⚠️ ولا يُصلَح هذا بترقيع موضع الشاشة: 91 موضعاً في المشروع تلمس نصّ
/// الاستثناء. مترجمٌ واحد يجعل الإصلاح لموضعٍ واحد، والجديد يرثه.
///
/// التفاصيل التقنيّة لا تضيع — تُطبع في وضع التطوير وتُرسَل إلى
/// Crashlytics كما كانت.
String humanError(Object? e, {String? fallback}) {
  if (kDebugMode) debugPrint('🔎 humanError: $e');

  if (e is DioException) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return tl('انتهت مهلة الاتصال — تحقّق من الشبكة وأعد المحاولة');
      case DioExceptionType.connectionError:
        return tl('تعذّر الوصول إلى الخادم — تحقّق من الإنترنت');
      case DioExceptionType.badCertificate:
        return tl('شهادة أمان غير صالحة');
      case DioExceptionType.cancel:
        return tl('أُلغي الطلب');
      case DioExceptionType.badResponse:
        return _fromStatus(e.response?.statusCode, e.response?.data);
      case DioExceptionType.transformTimeout:
        return tl('الردّ أكبر ممّا يمكن معالجته — أعد المحاولة');
      case DioExceptionType.unknown:
        // ⚠️ `unknown` بلا ردّ = عطل نقل غالباً (مقبس مقطوع، DNS).
        // Dio يضعه هنا حين لا يعرف، فنقرأ السبب لا النوع.
        final inner = e.error;
        if (inner is SocketException || inner is HttpException) {
          return tl('انقطع الاتصال بالخادم — أعد المحاولة');
        }
        if (inner is TimeoutException) {
          return tl('انتهت مهلة الاتصال — تحقّق من الشبكة');
        }
        return fallback ?? tl('تعذّر إتمام العمليّة');
    }
  }
  if (e is TimeoutException) return tl('انتهت المهلة — أعد المحاولة');
  if (e is SocketException) return tl('تعذّر الوصول إلى الخادم — تحقّق من الإنترنت');
  if (e is HttpException) return tl('انقطع الاتصال بالخادم — أعد المحاولة');
  if (e is FormatException) return tl('ردّ غير مفهوم من الخادم');
  return fallback ?? tl('تعذّر إتمام العمليّة');
}

/// رسالة الخادم إن كانت عربيّةً مفهومة، وإلّا جملةٌ حسب رمز الحالة.
///
/// الخادم يرسل `{success:false, message:'...'}` بالعربيّة في معظم
/// مساراته — وهي أدقّ من أيّ تعميم، فنقدّمها. لكن لا نعرض أيّ نصّ
/// إنجليزيّ قادمٍ منه: قد يكون أثر مكدّس أو نصّ إطار.
String _fromStatus(int? code, Object? body) {
  if (body is Map) {
    final m = body['message'];
    // آيفون: بلا «رقِّ باقتك»/«فعّل كوداً» ([StorePolicy.storeSafe]).
    if (m is String && m.trim().isNotEmpty && _looksArabic(m)) return StorePolicy.storeSafe(m.trim());
  }
  switch (code) {
    case 400:
      return tl('طلب غير صالح');
    case 401:
      return tl('انتهت الجلسة — سجّل الدخول من جديد');
    case 403:
      return tl('لا تملك صلاحيّة هذه العمليّة');
    case 404:
      return tl('غير موجود');
    case 409:
      return tl('تعارض — القيمة مستعملة سلفاً');
    case 429:
      return tl('محاولات كثيرة — انتظر قليلاً');
    case 502:
    case 503:
    case 504:
      return tl('الخادم لا يستجيب مؤقّتاً — أعد المحاولة');
    default:
      if (code != null && code >= 500) return tl('خطأ في الخادم');
      return tl('تعذّر إتمام العمليّة');
  }
}

/// أفيها حرفٌ عربيّ؟ يكفي للتمييز بين رسالة موجَّهة للمستخدم وأثرٍ تقنيّ.
bool _looksArabic(String s) => RegExp(r'[؀-ۿ]').hasMatch(s);
