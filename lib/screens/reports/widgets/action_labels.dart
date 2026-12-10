/// تسميات عربية لأنواع الحركات — تُستعمل في exports (Excel/PDF) بدل
/// الرموز الإنجليزية (SUBSCRIBER_ACTIVATE, BALANCE_DEDUCT...) حتى الشيت
/// يكون مفهوم للمستخدم النهائي.
///
/// المصدر: نفس mapping في [report_log_tile.dart::_actionMeta] — نُبقيه
/// متزامن يدوياً (لأن _actionMeta يرجع widget-meta معه أيقونة/لون، وما
/// نحتاجه هنا هو مجرد string). التعديل في مكان واحد ينعكس على كل شاشات
/// التقارير الأربعة.
library;

import 'package:rad_mysvcs/core/i18n/tl.dart';

String arabicActionLabel(String actionType, [String description = '']) {
  final at = actionType.trim().toUpperCase();
  final nonCash = description.contains('غير نقدي');
  // «إضافة رصيد» (١٧ نوفمبر): BALANCE_ADD (أو DEBT_PAY من كشف دفتر ايرث لنك) ووصفه «إضافة رصيد …» — لا «إضافة دين».
  if ((at == 'BALANCE_ADD' || at == 'DEBT_PAY') && description.trimLeft().startsWith('إضافة رصيد')) {
    return description.contains('(تعويض)') ? tl('إضافة رصيد (تعويض)') : tl('إضافة رصيد');
  }
  // «تصحيح الدفع» (١٠ ديسمبر — server/payFixes.js): سطر التصحيح تسديدٌ سالب بمسار «إلغاء تسديد» ووصفه «تصحيح دفع تفعيل …» — باسمه.
  if (at == 'BALANCE_DEDUCT' && description.trimLeft().startsWith('تصحيح دفع')) return tl('تصحيح الدفع');
  switch (at) {
    case 'SUBSCRIBER_ACTIVATE':
      // مُزامَنٌ من الساس (صفحة الساس أو تطبيقٌ آخر): بلا نقدٍ ولا دين عندنا.
      if (description.contains('من الساس')) return tl('تفعيل (من الساس)');
      return nonCash ? tl('تفعيل (غير نقدي)') : tl('تفعيل');
    case 'SUBSCRIBER_EXTEND':
      return nonCash ? tl('تمديد (غير نقدي)') : tl('تمديد');
    case 'SUBSCRIBER_ADD':
      if (description.contains('تفعيل')) return tl('تفعيل');
      return tl('إضافة مشترك');
    case 'SUBSCRIBER_EDIT':
      return tl('تعديل مشترك');
    case 'SUBSCRIBER_DELETE':
      return tl('حذف مشترك');
    case 'SUBSCRIBER_ENABLE':
      return tl('تشغيل');
    case 'SUBSCRIBER_DISABLE':
      return tl('تعطيل');
    case 'SUBSCRIBER_DISCONNECT':
      return tl('فصل المستخدم');
    case 'BALANCE_ADD':
      if (description.startsWith('إلغاء بيع')) return tl('إنقاص دين (إلغاء بيع)');
      return tl('إضافة دين');
    case 'BALANCE_DEDUCT':
      return tl('تسديد دين');
    case 'DEBT_PAY':
      return tl('تسديد دين');
    case 'PAYMENT_ADD':
      return tl('دفعة');
    case 'EXPENSE_ADD':
    case 'ADMIN_EXPENSE':
      return tl('مصروف');
    case 'SALE':
      return tl('بيع مواد');
    case 'SALE_VOID':
      return tl('إلغاء بيع');
    case 'GOODS_LOSS':
      return description.startsWith('إلغاء خسارة') ? tl('إلغاء خسارة مواد') : tl('خسارة مواد');
    case 'EMPLOYEE_MOVE':
      return employeeMoveLabel(description);
    case 'EXPENSE_EDIT':
      return tl('تعديل مصروف');
    case 'EXPENSE_DELETE':
      return tl('حذف مصروف');
    case 'ACCOUNT_SETTLE':
      return tl('تسوية حساب');
    case 'ACCOUNT_SETTLE_VOID':
      return tl('إلغاء تسوية');
    case 'ACCOUNT_OPEN':
      return tl('بداية الحساب');
    case 'DEVICE_CREDENTIALS_VIEW':
      return tl('عرض بيانات دخول جهاز');
    case 'MANAGER_ADD':
      return tl('إضافة مدير');
    case 'MANAGER_EDIT':
      return tl('تعديل مدير');
    case 'MANAGER_DELETE':
      return tl('حذف مدير');
    case 'ADMIN_ADD':
      return tl('إضافة موظف');
    case 'ADMIN_EDIT':
      return tl('تعديل موظف');
    case 'ADMIN_DELETE':
      return tl('حذف موظف');
    case 'PACKAGE_EDIT':
      return tl('تعديل باقة');
    case 'DISCOUNT_SET':
      return tl('تطبيق خصم');
    case 'DISCOUNT_REMOVE':
      return tl('إزالة خصم');
    case 'WHATSAPP_SEND_MESSAGE':
      return tl('إرسال واتساب');
    case 'WHATSAPP_CONNECT':
      return tl('اتصال واتساب');
    case 'WHATSAPP_DISCONNECT':
      return tl('فصل واتساب');
    case 'WHATSAPP_TEMPLATE_SAVE':
      return tl('حفظ قالب WA');
    case 'WHATSAPP_TEMPLATE_DELETE':
      return tl('حذف قالب WA');
    case 'PRINT_RECEIPT':
      return tl('طباعة وصل');
    case 'PRINT_TEMPLATE_SAVE':
      return tl('حفظ قالب طباعة');
    case 'LOGIN':
      return tl('تسجيل دخول');
    case 'LOGOUT':
      return tl('تسجيل خروج');
    case 'LOGIN_FAILED':
      return tl('فشل دخول');
    case 'EXPIRY_NOTIFICATION':
      return tl('إشعار انتهاء');
    case 'SYSTEM_ERROR':
      return tl('خطأ');
    default:
      return actionType;
  }
}

/// «حركة موظف» في التقرير الماليّ: نوعها من أوّل وصفها («سلفة: أحمد …») — «سلفة موظف».
String employeeMoveLabel(String description) {
  for (final k in [tl('سلفة'), tl('قرض'), tl('سحب'), tl('مكافأة'), tl('خصم'), tl('تسديد')]) {
    if (description.startsWith(k)) return tl('{0} موظف', [k]);
  }
  return tl('حركة موظف');
}
