import '../api/managers_api.dart';
import '../api/whatsapp_api.dart';
import '../core/util/format.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// نتيجة محاولة إرسال إشعار للمدير. يُرجع كلا الاتجاهين منفصلاً
/// عشان الـsnackbar يبيّن سبب فشل أيّهما إذا فشل.
class ManagerNoticeResult {
  const ManagerNoticeResult({
    required this.whatsAppOk,
    required this.pushOk,
    this.telegramOk = false,
    this.whatsAppMessage,
    this.pushMessage,
    this.telegramMessage,
  });
  final bool whatsAppOk;
  final bool pushOk;
  final bool telegramOk;
  final String? whatsAppMessage;
  final String? pushMessage;
  final String? telegramMessage;
}

/// مطلب 2026-06-12: إشعار للمدير الفرعي بعد كل عملية رصيد. مطابق
/// v1 _autoSendManagerNotice (managers_screen.dart:245). الـactionKind
/// يجب أن يكون أحد:
///   'deposit_cash' | 'deposit_loan' | 'withdraw' | 'sas_pay_debt'
///   | 'add_points' | 'debt_created' | 'debt_payment'
///
/// رسالة الواتساب تستعمل قالب `manager_agent` لو موجود، وإلا تستعمل
/// رسالة افتراضية مبنية على placeholders. الـpush يرسل عبر
/// /api/fcm/send-manager-balance-update.
class ManagerNoticeService {
  ManagerNoticeService._();

  static Future<ManagerNoticeResult> notify({
    required Manager manager,
    required num amount,
    required bool isLoan,
    required num previousCredit,
    required num previousDebt,
    required num currentCredit,
    required num currentDebt,
    required String actionKind,

    /// مطلب 2026-06-11 (مطابق v1 _ManagerFinancialNoticeData): الكاش
    /// والقالب يفصلان دين الـSAS عن الديون الأخرى. callers يعرفون
    /// التقسيم عند العملية ويمرّرونه؛ لو ما مرّر سيُحسب كله SAS.
    num sasDebts = 0,
    num otherDebts = 0,
    String? notes,
    bool sendWhatsApp = true,
    bool sendPush = true,

    /// ⚠️ الافتراضيّ **مطفأ**: تلغرام قناةٌ إضافيّة لا بديلة، وتشغيلها
    /// تلقائياً يعني رسالتين لكلّ مديرٍ مربوط في كلّ عمليّة. المُستدعي
    /// يقرّر — والواجهة تعرض المفتاح فقط لمن يستطيع استقباله.
    bool sendTelegram = false,

    /// «الفائدة» على الشحن الآجل كما سجّلها الخادم («فائدة 2% (2,000 د.ع)») — null/فارغ: لا فائدة أو لم يُسجَّل دينها.
    /// تصل في الإشعار (مع الملاحظة) وفي الرسالة: سطرٌ بالافتراضيّة، و`{fee}` بالقالب (وسطره يُحذف كلّه بلا فائدة).
    String? fee,
  }) async {
    final feeText = (fee ?? '').trim();
    bool whatsAppOk = false;
    bool pushOk = false;
    bool telegramOk = false;
    String? whatsAppMessage;
    String? pushMessage;
    String? telegramMessage;

    // ── نصُّ الرسالة يُبنى **مرّةً واحدة** ────────────────────────
    // ⚠️ كان يُبنى داخل فرع واتساب. وبناؤه مرّتين لقناتين يعني قالبين
    // يفترقان بصمت: يُعدَّل أحدهما وينسى الآخر، فيتلقّى المدير نصّين
    // مختلفين عن العمليّة نفسها.
    //
    // ويُجلب القالب مرّةً كذلك — نداء شبكةٍ واحد لا اثنان.
    String? body;
    if (sendWhatsApp || sendTelegram) {
      final templates = await WhatsAppApi.loadTemplates(refresh: true); // ما حفظه الوكيل الآن (٣٠ نوفمبر)
      WhatsTemplate? managerTemplate;
      if (templates != null) {
        for (final t in templates) {
          if (t.templateType == 'manager_agent' && t.isActive) {
            managerTemplate = t;
            break;
          }
        }
      }
      body = managerTemplate != null
          ? _renderTemplate(
              managerTemplate.messageContent,
              manager: manager,
              amount: amount,
              isLoan: isLoan,
              previousCredit: previousCredit,
              previousDebt: previousDebt,
              currentCredit: currentCredit,
              currentDebt: currentDebt,
              sasDebts: sasDebts,
              otherDebts: otherDebts,
              actionKind: actionKind,
              notes: notes,
              // وصف الفائدة كتبه الخادم («فائدة 2% (2,000 د.ع)») ⇒ بعملة الرسالة؛ الإشعار أدناه يبقى بنصّ الخادم
              fee: iqdText(feeText),
            )
          : _defaultMessage(
              manager: manager,
              amount: amount,
              isLoan: isLoan,
              previousCredit: previousCredit,
              previousDebt: previousDebt,
              currentCredit: currentCredit,
              currentDebt: currentDebt,
              sasDebts: sasDebts,
              otherDebts: otherDebts,
              actionKind: actionKind,
              notes: notes,
              fee: iqdText(feeText),
            );
    }

    // WhatsApp branch
    if (sendWhatsApp) {
      final phone = manager.mobile.trim();
      if (phone.isEmpty) {
        whatsAppMessage = tl('لا يوجد رقم هاتف للمدير');
      } else {
        final r = await WhatsAppApi.sendMessage(
          to: phone,
          message: body!,
          intent: 'manager_notice',
        );
        whatsAppOk = r.ok;
        whatsAppMessage = r.message;
      }
    }

    // Telegram branch — **نفس النصّ حرفيّاً**
    //
    // ⚠️ يُرسَل عبر بوت المدير نفسه إلى محادثته هو (الخادم يتولّى ذلك)،
    // لأنّ بوت تلغرام لا يستطيع بدء محادثة فلا يصل من لم يبدأ بوت
    // المُرسِل. وقناةٌ فاشلة لا تُفشل الأخرى: كلٌّ تُبلَّغ على حدة.
    if (sendTelegram) {
      if (!manager.telegramLinked) {
        telegramMessage = tl('المدير لم يربط حسابه بتلغرام');
      } else {
        final r = await ManagersApi.sendTelegram(
          id: manager.id,
          message: body!,
        );
        telegramOk = r.ok;
        telegramMessage = r.message;
      }
    }

    // Push branch
    if (sendPush) {
      final r = await ManagersApi.sendBalanceUpdatePush(
        manager: manager,
        amount: amount,
        isLoan: isLoan,
        previousCredit: previousCredit,
        previousDebt: previousDebt,
        currentCredit: currentCredit,
        currentDebt: currentDebt,
        actionKind: actionKind,
        // الفائدة مع الملاحظة (كالموقع): الخادم يبني نصّ الإشعار من الملاحظة
        notes: feeText.isEmpty
            ? notes
            : [if ((notes ?? '').trim().isNotEmpty) notes!.trim(), feeText].join(' — '),
      );
      pushOk = r.ok;
      pushMessage = r.message;
    }

    return ManagerNoticeResult(
      whatsAppOk: whatsAppOk,
      pushOk: pushOk,
      telegramOk: telegramOk,
      whatsAppMessage: whatsAppMessage,
      pushMessage: pushMessage,
      telegramMessage: telegramMessage,
    );
  }

  /// Render the `manager_agent` template. Placeholders mirror v1
  /// _ManagerFinancialNoticeData.applyTemplate (managers_screen:132):
  ///   {manager_name}, {manager_username}, {amount},
  ///   {action_type}      ← الـlabel القصير (مطابق v1)
  ///   {previous_credit}, {current_credit},
  ///   {previous_debt},   ← v2 كان ناسيها
  ///   {current_debt},
  ///   {sas_debts}, {other_debts}, {total_debts},
  ///   {movement_description} ← الـnotes إن وُجد، وإلا الـdescription
  ///                            الافتراضي للنوع.
  /// نُبقي `{action_label}` و `{notes}` كـaliases للقوالب القديمة
  /// التي قد يكون admin أنشأها بالأسماء V2 الأصلية.
  static String _renderTemplate(
    String template, {
    required Manager manager,
    required num amount,
    required bool isLoan,
    required num previousCredit,
    required num previousDebt,
    required num currentCredit,
    required num currentDebt,
    required num sasDebts,
    required num otherDebts,
    required String actionKind,
    String? notes,
    String fee = '',
  }) {
    final actionTypeLabel = _actionTypeLabel(actionKind, isLoan: isLoan);
    final movementDescription = _movementDescription(
      actionKind,
      isLoan: isLoan,
      notes: notes,
    );
    final managerName =
        manager.fullName.isNotEmpty ? manager.fullName : manager.username;
    final replacements = <String, String>{
      '{manager_name}': managerName,
      '{manager_username}': manager.username,
      '{amount}': _fmt(amount),
      '{action_type}': actionTypeLabel,
      '{action_label}': actionTypeLabel, // alias للتوافق
      '{previous_credit}': _fmt(previousCredit),
      '{current_credit}': _fmt(currentCredit),
      '{previous_debt}': _fmt(previousDebt),
      '{current_debt}': _fmt(currentDebt),
      '{sas_debts}': _fmt(sasDebts),
      '{other_debts}': _fmt(otherDebts),
      '{total_debts}': _fmt(sasDebts + otherDebts),
      '{movement_description}': movementDescription,
      '{notes}': (notes ?? '').trim(),
      '{fee}': fee,
    };
    // سطر {fee} بلا فائدة يُحذف كلّه (لا «الفائدة:» فارغة) — كقالب ايرث لنك بالخادم والموقع
    var result = fee.isNotEmpty
        ? template
        : template.split('\n').where((l) => !l.contains('{fee}')).join('\n');
    replacements.forEach((k, v) {
      result = result.replaceAll(k, v);
    });
    return result;
  }

  /// Fallback message لو ما يوجد قالب manager_agent فعّال. النصّ
  /// مبسّط يطابق preview v1 (managers_screen:160) — تحية + سطر
  /// العملية + الرصيد + الدين + الملاحظة.
  static String _defaultMessage({
    required Manager manager,
    required num amount,
    required bool isLoan,
    required num previousCredit,
    required num previousDebt,
    required num currentCredit,
    required num currentDebt,
    required num sasDebts,
    required num otherDebts,
    required String actionKind,
    String? notes,
    String fee = '',
  }) {
    final name =
        manager.fullName.isNotEmpty ? manager.fullName : manager.username;
    final label = _actionTypeLabel(actionKind, isLoan: isLoan);
    final totalDebt =
        sasDebts + otherDebts > 0 ? sasDebts + otherDebts : currentDebt;
    final lines = <String>[
      tl('عزيزي المدير {0}، 👋', [name]),
      '',
      tl('🧾 العملية: {0}', [label]),
      // «IQD» بالرسائل (المالك ١ ديسمبر: «اي نعم») — الرمز قبل الرقم كالتطبيق كلّه
      tl('💵 المبلغ: {0} {1}', [kCurrencyCode, _fmt(amount)]),
      '',
      tl('💳 رصيدك الحالي: {0} {1}', [kCurrencyCode, _fmt(currentCredit)]),
      if (previousDebt > 0) tl('↩️ الدين السابق: {0} {1}', [kCurrencyCode, _fmt(previousDebt)]),
      if (totalDebt > 0) tl('📊 الدين الحالي: {0} {1}', [kCurrencyCode, _fmt(totalDebt)]),
      if (fee.isNotEmpty) '➕ $fee — ${isLoan ? 'تُضاف على دينك' : 'مدفوعة نقداً مع الشحن'}',
      if ((notes ?? '').trim().isNotEmpty) tl('📝 ملاحظة: {0}', [notes!.trim()]),
    ];
    return lines.join('\n');
  }

  /// مطابق v1 _ManagerFinancialNoticeData.actionTypeLabel.
  static String _actionTypeLabel(String kind, {required bool isLoan}) {
    switch (kind) {
      case 'cash_deposit':
      case 'deposit_cash':
        return tl('إيداع نقدي');
      case 'loan_deposit':
      case 'deposit_loan':
        return tl('إيداع دين');
      case 'withdraw':
        return tl('سحب رصيد');
      case 'sas_pay_debt':
      case 'debt_payment':
        return tl('تسديد دين');
      case 'add_points':
        return tl('إضافة نقاط');
      case 'debt_created':
        return tl('إضافة دين');
      case 'info':
        return tl('معلومات الحساب');
      default:
        return tl('حركة رصيد');
    }
  }

  /// مطابق v1 _ManagerFinancialNoticeData.movementDescription —
  /// لو الـadmin مرّر ملاحظة نظهرها، وإلا الـdescription الافتراضي.
  static String _movementDescription(
    String kind, {
    required bool isLoan,
    String? notes,
  }) {
    final trimmed = (notes ?? '').trim();
    if (trimmed.isNotEmpty) return trimmed;
    switch (kind) {
      case 'cash_deposit':
      case 'deposit_cash':
        return tl('إضافة رصيد نقدي');
      case 'loan_deposit':
      case 'deposit_loan':
        return tl('إضافة رصيد آجل');
      case 'withdraw':
        return tl('سحب رصيد من الحساب');
      case 'sas_pay_debt':
      case 'debt_payment':
        return tl('تسديد دين مدير');
      case 'add_points':
        return tl('إضافة نقاط مكافأة');
      case 'debt_created':
        return tl('تسجيل دين جديد');
      case 'info':
        return tl('استعلام عن الحساب');
      default:
        return tl('حركة على الحساب');
    }
  }

  static String _fmt(num v) {
    final s = v.toInt().toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }
}
