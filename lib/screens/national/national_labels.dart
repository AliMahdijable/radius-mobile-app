import '../../theme/colors.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// أسماء المشروع الوطنيّ بالعربيّ — نسخة الموقع (`client-v2/src/components/ftth/ftth.ts`) حرفاً، فالشاشتان تقولان الكلمة نفسها.
/// لا «تمديد» أبداً (المالك ٢٠ أكتوبر: تمديد البوّابة تفعيل)؛ ما لا نعرفه يبقى كما جاء.

typedef NationalLabel = ({String label, AppTone tone});

Map<String, NationalLabel> get _ticketStatuses => _ticketStatusesTl.value;
final _ticketStatusesTl = TlMemo<Map<String, NationalLabel>>(() => {
  'new': (label: tl('جديدة'), tone: AppTone.info),
  'in progress': (label: tl('قيد المعالجة'), tone: AppTone.warning),
  'resolved': (label: tl('محلولة'), tone: AppTone.success),
  'closed': (label: tl('مغلقة'), tone: AppTone.neutral),
  'close': (label: tl('مغلقة'), tone: AppTone.neutral),
  'canceled': (label: tl('ملغاة'), tone: AppTone.neutral),
  'cancelled': (label: tl('ملغاة'), tone: AppTone.neutral),
  'contractor feedback': (label: tl('بانتظار ردّك'), tone: AppTone.warning),
  'reopened': (label: tl('أُعيد فتحها'), tone: AppTone.warning),
  'on hold': (label: tl('معلّقة'), tone: AppTone.neutral),
  'waiting for response': (label: tl('بانتظار الردّ'), tone: AppTone.info),
});
NationalLabel nationalTicketStatus(String s) =>
    _ticketStatuses[s.trim().toLowerCase()] ?? (label: s.isEmpty ? '—' : s, tone: AppTone.neutral);

Map<String, NationalLabel> get _requestStatuses => _requestStatusesTl.value;
final _requestStatusesTl = TlMemo<Map<String, NationalLabel>>(() => {
  'done': (label: tl('منجز'), tone: AppTone.success),
  'new': (label: tl('جديد'), tone: AppTone.info),
  'open': (label: tl('مفتوح'), tone: AppTone.info),
  'inprogress': (label: tl('قيد التنفيذ'), tone: AppTone.warning),
  'in progress': (label: tl('قيد التنفيذ'), tone: AppTone.warning),
  'error': (label: tl('خطأ'), tone: AppTone.danger),
  'canceled': (label: tl('ملغى'), tone: AppTone.neutral),
  'cancelled': (label: tl('ملغى'), tone: AppTone.neutral),
});
NationalLabel nationalRequestStatus(String s) =>
    _requestStatuses[s.trim().toLowerCase()] ?? (label: s.isEmpty ? '—' : s, tone: AppTone.neutral);

Map<String, String> get _requestTypes => _requestTypesTl.value;
final _requestTypesTl = TlMemo<Map<String, String>>(() => {
  'CustomerOnboardingRequest': tl('تسجيل زبون جديد'),
  'NewAddressRequest': tl('عنوان جديد'),
  'SubscriptionTransferRequest': tl('نقل ملكيّة اشتراك'),
  'SubscriptionTransferRequestNewCustomer': tl('نقل ملكيّة لزبون جديد'),
  'ChangeAccountInformationRequest': tl('تغيير معلومات الحساب'),
  'LegacySubscriptionMigrationRequest': tl('ترحيل من النظام القديم'),
});
String nationalRequestType(String type) => _requestTypes[type] ?? (type.isEmpty ? '—' : tl('طلب آخر'));

/// أسماء أنواع الطلبات كما تعطيها قائمة الأنواع (إنكليزيّة) ⇒ عربيّة — لفلتر النوع.
Map<String, String> get _requestTypeNames => _requestTypeNamesTl.value;
final _requestTypeNamesTl = TlMemo<Map<String, String>>(() => {
  'customer onboarding request': tl('تسجيل زبون جديد'),
  'new address onboarding request': tl('عنوان جديد'),
  'wireless customer onboarding request': tl('تسجيل زبون لاسلكيّ'),
  'wireless new address onboarding request': tl('عنوان جديد لاسلكيّ'),
  'change account information': tl('تغيير معلومات الحساب'),
  'subscription transfer request': tl('نقل ملكيّة اشتراك'),
  'subscription transfer request new customer': tl('نقل ملكيّة لزبون جديد'),
  'subscription migration request': tl('ترحيل من النظام القديم'),
});
String nationalRequestTypeName(String name) => _requestTypeNames[name.trim().toLowerCase()] ?? name;

Map<String, NationalLabel> get _taskStatuses => _taskStatusesTl.value;
final _taskStatusesTl = TlMemo<Map<String, NationalLabel>>(() => {
  'completed': (label: tl('مكتملة'), tone: AppTone.success),
  'not started': (label: tl('لم تبدأ'), tone: AppTone.info),
  'open': (label: tl('مفتوحة'), tone: AppTone.info),
  'new': (label: tl('جديدة'), tone: AppTone.info),
  'in progress': (label: tl('قيد التنفيذ'), tone: AppTone.warning),
  'inprogress': (label: tl('قيد التنفيذ'), tone: AppTone.warning),
  'canceled': (label: tl('ملغاة'), tone: AppTone.neutral),
  'cancelled': (label: tl('ملغاة'), tone: AppTone.neutral),
});
NationalLabel nationalTaskStatus(String s) =>
    _taskStatuses[s.trim().toLowerCase()] ?? (label: s.isEmpty ? '—' : s, tone: AppTone.neutral);

Map<String, String> get _taskTitles => _taskTitlesTl.value;
final _taskTitlesTl = TlMemo<Map<String, String>>(() => {
  'connect customer': tl('توصيل زبون'),
  'sign contract': tl('توقيع عقد'),
  'maintenance': tl('صيانة'),
});
String nationalTaskTitle(String t) => _taskTitles[t.trim().toLowerCase()] ?? (t.isEmpty ? '—' : t);

/// أنواع الحركات الماليّة (transactions/types — ٤٥ نوعاً، حيّاً ٣١ أكتوبر).
Map<String, String> get nationalTxTypes => _nationalTxTypesTl.value;
final _nationalTxTypesTl = TlMemo<Map<String, String>>(() => {
  'PLAN_RENEW': tl('تجديد'),
  'PLAN_PURCHASE': tl('اشتراك جديد'),
  'PLAN_CHANGE': tl('تغيير باقة'),
  'AUTO_RENEW': tl('تجديد تلقائيّ'),
  'PLAN_C_RENEW': tl('تجديد مع تغيير'),
  'PLAN_EMI_RENEW': tl('تجديد بالتقسيط'),
  'PLAN_PURCHASE_S': tl('اشتراك جديد (مجدول)'),
  'PLAN_REACTIVATE': tl('إعادة تفعيل'),
  'PLAN_SCHEDULE': tl('تغيير مجدول'),
  'SCHEDULE_CANCEL': tl('إلغاء تغيير مجدول'),
  'PLAN_SUSPEND': tl('إيقاف مؤقّت'),
  'PLAN_EXPIRATION': tl('انتهاء الباقة'),
  'CHANGE_DATE': tl('تغيير التاريخ'),
  'TRIAL_PERIOD': tl('فترة تجريبيّة'),
  'TERMINATE': tl('إنهاء'),
  'TERMINATE_SUBSCRIPTION': tl('إنهاء اشتراك'),
  'GRACE_DAY_GRANT': tl('منح أيّام سماح'),
  'RENEW_REVERSAL': tl('عكس تجديد'),
  'CHANGE_REVERSAL': tl('عكس تغيير باقة'),
  'PURCHASE_REVERSAL': tl('عكس اشتراك'),
  'WALLET_TOPUP': tl('شحن المحفظة'),
  'WALLET_TOPUP_PRLN': tl('شحن المحفظة بكارت'),
  'WALLET_TRANSFER': tl('تحويل رصيد'),
  'WALLET_TRANSFER_FEE': tl('رسوم تحويل'),
  'WALLET_TRANSFER_COMMISSION': tl('عمولة تحويل'),
  'WALLET_REFUND': tl('استرجاعٌ للمحفظة'),
  'WALLET_REVERSAL': tl('عكس حركة محفظة'),
  'BAL_CARD_SELL': tl('بيع كارت رصيد'),
  'BAL_CARD_PRLN': tl('كارت رصيد'),
  'CASHOUT': tl('سحبٌ نقديّ'),
  'CASHBACK_COMMISSION': tl('عمولة كاش باك'),
  'COMMISSION_TRANSFER': tl('تحويل عمولة'),
  'COMMISSION_ADJUSTMENT_CREDIT': tl('تسوية عمولة (إضافة)'),
  'COMMISSION_ADJUSTMENT_DEBIT': tl('تسوية عمولة (خصم)'),
  'PURCHASE_COMMISSION': tl('عمولة اشتراك'),
  'PURCH_COMM_REVERSAL': tl('عكس عمولة اشتراك'),
  'MAINTENANCE_COMMISSION': tl('عمولة صيانة'),
  'MAINT_COMM_REVERSAL': tl('عكس عمولة صيانة'),
  'REFILL_TEAM_MEMBER_BALANCE': tl('تعبئة رصيد موظّف'),
  'TOPUP_INVOICE_PAYMENT': tl('دفع فاتورة شحن'),
  'TOPUP_INVOICE_REFUND': tl('استرجاع فاتورة شحن'),
  'SHOP_CASH_SALE_PAYMENT': tl('بيعٌ نقديّ (المتجر)'),
  'SHOP_CASH_WALLET_TOPUP': tl('شحنٌ نقديّ (المتجر)'),
  'SHOP_CASH_WALLET_REFUND': tl('استرجاعٌ نقديّ (المتجر)'),
  'SHOP_CASH_WITHDRAWAL': tl('سحبٌ نقديّ (المتجر)'),
  // في قائمة البوّابة البرمجيّة لا في transactions/types (١ نوفمبر) — بأسماء البوّابة حيث وُجدت، فلا تظهر «حركة أخرى».
  'SCHEDULE_CHANGE': tl('تغيير مجدول'),
  'COMMIT_CHANGE': tl('تأكيد التغيير'),
  'HIERACHY_COMMISSION': tl('عمولة التسلسل الهرميّ'),
  'HIER_COMM_REVERSAL': tl('عكس عمولة التسلسل'),
  'B2B_POSTPAID_DISCOUNT': tl('خصم الدفع الآجل'),
  'HARDWARE_SELL': tl('بيع جهاز'),
  'HARDWARE_PRLN': tl('جهاز بكارت'),
  'ONLINE_PAYMENT': tl('الدفع عبر الإنترنت'),
  'PAUSE': tl('إيقاف مؤقّت'),
  'RESUME': tl('استئناف'),
  'REFILL_BALANCE': tl('تعبئة رصيد'),
  'TEAM_MEMBER_BALANCE': tl('رصيد عضو الفريق'),
});
String nationalTxType(String t) => nationalTxTypes[t.trim().toUpperCase()] ?? (t.isEmpty ? '—' : tl('حركة أخرى'));

/// أصناف التذاكر الثلاثة (support/tickets/categories — ٣١ أكتوبر).
String nationalTicketCategory(String c) =>
    {'service request': tl('طلب خدمة'), 'inquiry': tl('استفسار'), 'incident': tl('عطل / انقطاع')}[c.trim().toLowerCase()] ?? (c.isEmpty ? '—' : c);

String nationalPayMethod(String m) => {
      'Wallet': tl('محفظة'),
      'Card': tl('بطاقة'),
      'Tabadul': tl('بطاقة'),
      'BalanceCard': tl('بطاقة رصيد'),
      'Balance Card': tl('بطاقة رصيد'),
      'Cash': tl('نقد'),
      'FastPay': tl('فاست باي'),
      'Fastpay': tl('فاست باي'),
    }[m] ??
    (m.isEmpty ? '—' : m);
String nationalPayer(String p) => {'Partner': tl('الوكيل'), 'Customer': tl('المشترك')}[p] ?? p;
String nationalPlanKind(String k) => {'BASE_PLAN': tl('باقة'), 'VAS': tl('خدمة مضافة')}[k] ?? k;

/// مجموعات «محفظتي» السريعة (الخادم `TX_GROUPS` ⇒ transactionTypes): المفتاح كما يُرسل `group=`.
const List<({String key, String label})> nationalTxGroups = [
  (key: 'activations', label: 'حركات التفعيل'),
  (key: 'topups', label: 'الشحن والتحويل'),
  (key: 'refunds', label: 'المرتجعات'),
  (key: 'commissions', label: 'العمولات'),
];

/// نوع المحفظة: الرئيسيّة أو العمولة (أسماء البوّابة).
String nationalWalletType(String w) => {'Main': tl('الرئيسي'), 'Commission': tl('العمولة')}[w] ?? '';

/// مالك المحفظة في «التحويلات».
String nationalWalletOwner(String o) => {'Partner': tl('محفظة الوكيل'), 'Customer': tl('محفظة المشترك')}[o] ?? '';

/// نوع التغيير: مجدول أو فوري.
String nationalChangeType(String c) => {'Scheduled': tl('مجدول'), 'Instant': tl('فوري')}[c] ?? '';

/// نوع الدفع: دفعة واحدة أو دفعات شهريّة (displayValue البوّابة أو رمزنا).
String nationalSalesType(String t) =>
    {'Upfront': tl('دفعة واحدة'), 'upfront': tl('دفعة واحدة'), 'Installment': tl('دفعات شهرية'), 'installment': tl('دفعات شهرية')}[t] ?? '';

/// «المنفّذ» على حركة محفظة (العقد §5، ١ نوفمبر): «أنت» لحركاتك، واسم عضو «فريقي» حين يعرفه الخادم (`by_name` — ولو كان `by` null:
/// عضوٌ يوزره ليس هاتفاً)، وإلّا «مستخدمٌ آخر لحسابك» لمن لا يُعرف اسمه؛ ولا شيء يُعرف ⇒ null (لا سطر). «محفظتي» ومحفظة المشترك معاً.
String? nationalMaker(String? by, String? byName) {
  final name = byName?.trim() ?? '';
  if (by == 'me') return tl('المنفّذ: أنت');
  if (name.isNotEmpty) return tl('المنفّذ: {0}', [name]);
  if (by == 'team') return tl('المنفّذ: مستخدمٌ آخر لحسابك');
  return null;
}
