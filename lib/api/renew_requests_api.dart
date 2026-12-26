import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../services/auth_storage.dart';
import '../services/inbox_service.dart';
import 'api_client.dart';
import 'company_route.dart';
import '../services/employee_visibility.dart';
import '../services/pay_qr.dart' show payQrUrl;

/// «طلبات التفعيل» (٤ نوفمبر — الخادم server/portalRenew.js): المشترك يطلب تجديد اشتراكه من تطبيقه (أو /mysub) مع صورة التحويل
/// (زين كاش/ماستر)، والمدير يقبل أو يرفض، وأوّل تفعيلٍ للمشترك بعد الطلب (أو «تمّ التفعيل») يبلّغه «تم تفعيل اشتراكك بنجاح».
/// المبلغ للعرض وحده — لا تفعيل ولا مال من هنا. الصورة تُحذف من الخادم بعد ٢٤ ساعة.
///   GET  /api/v2/portal/renew-settings              ⇒ available · can_use · can_edit · scoped · enabled · zaincash · master · note
///   GET  /api/v2/portal/renew-requests?status=open|all ⇒ items · counts {pending, accepted}
///   GET  /api/v2/portal/renew-requests/:id/image    ⇒ JPEG (٤١٠ بعد الحذف)
///   POST /api/v2/portal/renew-requests/:id/accept | reject {reason} | done
///   PUT  /api/v2/portal/renew-settings              { enabled?, zaincash?, master?, note? }

DateTime? _time(Object? v) => v is String && v.isNotEmpty ? DateTime.tryParse(v)?.toLocal() : null;
int? _int(Object? v) => v is num ? v.round() : null;
String? _str(Object? v) {
  final s = v?.toString().trim();
  return s == null || s.isEmpty ? null : s;
}

class RenewRequest {
  const RenewRequest({
    required this.id,
    required this.status,
    required this.subscriberIdx,
    this.months,
    this.packageId,
    this.packageName,
    this.samePackage = true,
    this.unitPrice,
    this.amount,
    this.payMethod,
    this.createdAt,
    this.decidedAt,
    this.doneAt,
    this.rejectReason,
    this.username,
    this.name,
    this.currentPackage,
    this.note,
    this.via = 'app',
    this.imageAvailable = false,
    this.imageExpiresAt,
    this.decidedBy,
    this.doneSource,
    this.kind = 'renew',
    this.debtBefore,
    this.paidAmount,
    this.ai,
    this.creditFee,
    this.dueDays,
  });

  /// «زيادة الآجل» (٩ ديسمبر): الزيادة لكلّ شهر التي رآها المشترك وقت طلبه «بالآجل» — داخل [amount] أصلاً؛ null = بلا زيادة.
  final int? creditFee;

  /// «فحص صورة الحوالة بالذكاء» (١٨ نوفمبر — تنبيهٌ لا رفض): null بلا فحص.
  final RenewAi? ai;

  final int id;

  /// «تسديد ديونك» (١٨ نوفمبر): renew · debt — طلب التسديد بلا باقةٍ ولا أشهر.
  final String kind;

  /// التسديد: دينه وقت الطلب، والمبلغ المسجَّل فعلاً حين كُشف التسديد.
  final int? debtBefore;

  /// «موعد التسديد بالآجل» (١٤ ديسمبر): ما اختاره المشترك لطلبه بالآجل — أيّامٌ بعد التفعيل؛ null = لم يُسأل (نسخةٌ قديمة أو
  /// «بلا موعد» عند الوكيل). يُختار سلفاً بنافذة «تفعيل الآن» والوكيل يغيّره أو يشيله.
  final int? dueDays;
  final int? paidAmount;
  bool get isDebt => kind == 'debt';

  /// «بالآجل» (٨ ديسمبر): طلب تفعيلٍ بلا تحويل — التفعيل دينٌ عليه، ودينه وقت الطلب بـ[debtBefore] (null = غير معروف).
  bool get isCredit => !isDebt && payMethod == 'credit';

  /// pending · accepted · rejected · done · cancelled · expired
  final String status;
  final String subscriberIdx;
  final int? months;
  final String? packageId;
  final String? packageName;
  final bool samePackage;
  final int? unitPrice;
  final int? amount;

  /// zaincash · master · other · credit («بالآجل»)
  final String? payMethod;
  final DateTime? createdAt;
  final DateTime? decidedAt;
  final DateTime? doneAt;
  final String? rejectReason;
  final String? username;
  final String? name;
  final String? currentPackage;
  final String? note;

  /// app · web
  final String via;
  final bool imageAvailable;
  final DateTime? imageExpiresAt;
  final String? decidedBy;

  /// detected (سجلّ النشاط) · marked (زرّ المدير)
  final String? doneSource;

  bool get isPending => status == 'pending';
  bool get isOpen => status == 'pending' || status == 'accepted';

  /// اسمه وإلّا يوزره.
  /// «ما يراه الموظّف» (٢٣ نوفمبر): اليوزر مخفيّ ⇒ الاسم وإلّا «بلا اسم».
  String get title => !Sees.usernames && (username ?? '').isNotEmpty
      ? Sees.nameOf(name, username!)
      : ((name ?? '').trim().isNotEmpty ? name!.trim() : (username ?? '#$subscriberIdx'));

  static RenewRequest? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _int(j['id']);
    final status = _str(j['status']);
    final sub = j['subscriber'];
    final idx = sub is Map ? _str(sub['idx']) : null;
    if (id == null || status == null || idx == null) return null;
    final pkg = j['package'];
    final img = j['image'];
    return RenewRequest(
      id: id,
      status: status,
      subscriberIdx: idx,
      months: _int(j['months']),
      packageId: pkg is Map ? _str(pkg['id']) : null,
      packageName: pkg is Map ? _str(pkg['name']) : null,
      samePackage: pkg is Map ? pkg['same'] != false : true,
      unitPrice: _int(j['unit_price']),
      amount: _int(j['amount']),
      payMethod: _str(j['pay_method']),
      createdAt: _time(j['created_at']),
      decidedAt: _time(j['decided_at']),
      doneAt: _time(j['done_at']),
      rejectReason: _str(j['reject_reason']),
      username: sub is Map ? _str(sub['username']) : null,
      name: sub is Map ? _str(sub['name']) : null,
      currentPackage: _str(j['current_package']),
      note: _str(j['note']),
      via: _str(j['via']) ?? 'app',
      imageAvailable: img is Map && img['available'] == true,
      imageExpiresAt: img is Map ? _time(img['expires_at']) : null,
      decidedBy: _str(j['decided_by']),
      doneSource: _str(j['done_source']),
      kind: j['kind'] == 'debt' ? 'debt' : 'renew',
      debtBefore: _int(j['debt_before']),
      paidAmount: _int(j['paid_amount']),
      ai: RenewAi.fromJson(j['ai']),
      creditFee: (_int(j['credit_fee']) ?? 0) > 0 ? _int(j['credit_fee']) : null,
      dueDays: (_int(j['due_days']) ?? 0) > 0 && _int(j['due_days'])! <= 90 ? _int(j['due_days']) : null,
    );
  }
}

/// نتيجة فحص الصورة كما يرسلها الخادم: الحال (pending · done · unavailable)، والمستوى (warn · ok · info)، وسطورٌ عربيّة جاهزة.
class RenewAi {
  const RenewAi({required this.status, this.level, this.verdict, this.amount, this.lines = const []});
  final String status;
  final String? level;
  final String? verdict;
  final int? amount;
  final List<({String level, String text})> lines;

  bool get isWarn => status == 'done' && level == 'warn';

  static RenewAi? fromJson(Object? j) {
    if (j is! Map) return null;
    final st = _str(j['status']);
    if (st == null) return null;
    final lines = <({String level, String text})>[];
    final raw = j['lines'];
    if (raw is List) {
      for (final l in raw) {
        if (l is! Map) continue;
        final lv = _str(l['level']);
        final tx = _str(l['text']);
        if (lv == null || tx == null || !const {'warn', 'ok', 'info'}.contains(lv)) continue;
        lines.add((level: lv, text: tx.length > 140 ? tx.substring(0, 140) : tx));
        if (lines.length >= 6) break;
      }
    }
    return RenewAi(status: st, level: _str(j['level']), verdict: _str(j['verdict']), amount: _int(j['amount']), lines: lines);
  }
}

/// سطور الخادم (warn · ok · info) بنصٍّ عربيٍّ جاهز — بحدٍّ للعدد والطول.
List<({String level, String text})> _lines(Object? raw, {int max = 8, int cut = 220}) {
  final out = <({String level, String text})>[];
  if (raw is! List) return out;
  for (final l in raw) {
    if (l is! Map) continue;
    final lv = _str(l['level']);
    final tx = _str(l['text']);
    if (lv == null || tx == null || !const {'warn', 'ok', 'info'}.contains(lv)) continue;
    out.add((level: lv, text: tx.length > cut ? tx.substring(0, cut) : tx));
    if (out.length >= max) break;
  }
  return out;
}

/// «تفعيل الآن» (١٣ ديسمبر — server/renewExec.js): فحص الخادم قبل التنفيذ — الرصيد · الكارت · السعر · طريقة التسجيل، بسطورٍ
/// جاهزة. [blockedCode] = لا تنفيذ من الطلب (باقةٌ أخرى، كلمة الإيداع، لا دين، تنفيذٌ سابق لم يتأكّد، الباقي قرب الانتهاء…) وسببه
/// [blockedMessage]. [force] = الرصيد لا يكفي ولا كارت ⇒ «تفعيل رغم ذلك» صراحةً. [expect] يُعاد للخادم كما جاء — أيّ تغيّرٍ بعده
/// يردّه الخادم بفحصٍ جديد (PRECHECK_CHANGED) بلا تنفيذ.
class RenewCheck {
  const RenewCheck({
    required this.kind,
    required this.ok,
    this.force = false,
    this.blockedCode,
    this.blockedMessage,
    this.method,
    this.months,
    this.remaining,
    this.done,
    this.price,
    this.need,
    this.balance,
    this.cardsAvailable,
    this.payType,
    this.payVia,
    this.creditFee,
    this.amount,
    this.payAll = false,
    this.debtNow,
    this.lines = const [],
    this.expect,
  });

  /// renew · debt
  final String kind;
  final bool ok;
  final bool force;
  final String? blockedCode;
  final String? blockedMessage;

  /// credit (الرصيد) · card · deposit (ايرث لنك) · pay (تسديد)
  final String? method;
  final int? months;
  final int? remaining;
  final int? done;
  final int? price;
  final int? need;
  final int? balance;
  final int? cardsAvailable;

  /// cash · non-cash (بالآجل)
  final String? payType;

  /// cash · zaincash · master · other («الحوالات»)
  final String? payVia;
  final int? creditFee;

  /// التسديد: ما يُسدَّد، و«كامل دينه»، ودينه الآن.
  final int? amount;
  final bool payAll;
  final int? debtNow;
  final List<({String level, String text})> lines;
  final Map<String, dynamic>? expect;

  bool get isDebt => kind == 'debt';
  bool get isBlocked => blockedCode != null || !ok;

  /// يُنفَّذ من الطلب: الفحص سليمٌ وله expect.
  bool get canRun => ok && blockedCode == null && expect != null;

  static RenewCheck? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = j['kind'] == 'debt' ? 'debt' : (j['kind'] == 'renew' ? 'renew' : null);
    if (kind == null) return null;
    final b = j['blocked'];
    final pay = j['pay'];
    final cards = j['cards'];
    final ex = j['expect'];
    return RenewCheck(
      kind: kind,
      ok: j['ok'] == true,
      force: j['force'] == true,
      blockedCode: b is Map ? (_str(b['code']) ?? 'EXEC_BLOCKED') : null,
      blockedMessage: b is Map ? _str(b['message']) : null,
      method: _str(j['method']),
      months: _int(j['months']),
      remaining: _int(j['remaining']),
      done: _int(j['done']),
      price: _int(j['price']),
      need: _int(j['need']),
      balance: _int(j['balance']),
      cardsAvailable: cards is Map ? _int(cards['available']) : null,
      payType: pay is Map ? _str(pay['type']) : null,
      payVia: pay is Map ? _str(pay['via']) : null,
      creditFee: pay is Map && (_int(pay['credit_fee']) ?? 0) > 0 ? _int(pay['credit_fee']) : null,
      amount: _int(j['amount']),
      payAll: j['pay_all'] == true,
      debtNow: _int(j['debt_now']),
      lines: _lines(j['lines']),
      expect: ex is Map ? Map<String, dynamic>.from(ex) : null,
    );
  }
}

/// نتيجة «تفعيل الآن»: applied (تمّ — الطلب «تمّ» وأُبلغ المشترك) · partial (بعض الأشهر — الطلب مقبول) · failed (لم يُنفَّذ — لا خصم) ·
/// unknown (لم يتأكّد — قد يكون نُفّذ؛ لا إعادة قبل التأكّد) · skipped (عمليّةٌ أخرى/تكرار — لا شيء الآن).
class RenewExecResult {
  const RenewExecResult({required this.status, this.code, this.message, this.done, this.months, this.paid, this.facts});
  final String status;
  final String? code;
  final String? message;
  final int? done;
  final int? months;
  final int? paid;

  /// «الوصل» (١٣ ديسمبر): حقائق آخر تفعيلٍ/تسديدٍ نجح كما ردّها الخادم (قائمةٌ بيضاء: updated.expiration/remaining_days، new_balance،
  /// amount_paid، discount) — بشكل `data` الذي يقرؤه [ReceiptFacts]. null بلا شيء (خادمٌ أقدم).
  final Map<String, dynamic>? facts;

  bool get applied => status == 'applied';
  bool get partial => status == 'partial';
  bool get unknown => status == 'unknown';

  /// تغيّر المشترك (أو قد يكون تغيّر) ⇒ القوائم تُقرأ من جديد.
  bool get touched => applied || partial || unknown;

  static RenewExecResult? fromJson(Object? j) {
    if (j is! Map) return null;
    final st = _str(j['status']);
    if (st == null || !const {'applied', 'partial', 'failed', 'unknown', 'skipped'}.contains(st)) return null;
    return RenewExecResult(
      status: st,
      code: _str(j['code']),
      message: _str(j['message']),
      done: _int(j['done']),
      months: _int(j['months']),
      paid: _int(j['paid']),
      facts: j['facts'] is Map ? Map<String, dynamic>.from(j['facts'] as Map) : null,
    );
  }
}

/// ردّ «تفعيل الآن»: [result] حين نُفّذ (أو حاول)؛ [check] حين ردّه الخادم قبل أيّ نداء مال بفحصٍ جديد (تغيّر شيءٌ، أو «رغم ذلك»
/// مطلوب، أو محجوب)؛ وإلّا [code]/[message] وحدهما.
typedef RenewExecReply = ({
  bool ok,
  String? code,
  String? message,
  RenewExecResult? result,
  RenewCheck? check,
  RenewRequest? request,
});

/// ما يملكه المستخدم من الميزة — يُقرأ لكلّ مستخدمٍ للحساب (الموظّف بلا صلاحيّة يرى القسم مقفلاً لا مخفيّاً).
/// «أقصى مدّة للتسديد» (١٤ ديسمبر): ما يختاره الوكيل حدّاً لموعد تسديد طلب المشترك بالآجل (أيّامٌ بعد التفعيل) — كالخادم.
const kRenewDueMaxChoices = <int>[1, 2, 3, 5, 7, 10, 14, 30];

class RenewAccess {
  const RenewAccess({
    required this.available,
    this.canUse = false,
    this.canEdit = false,
    this.scoped = false,
    this.enabled = false,
    this.zaincash,
    this.master,
    this.note,
    this.debtAvailable = false,
    this.debtEnabled = true,
    this.creditAvailable = false,
    this.creditEnabled = false,
    this.creditBlockDebtors = false,
    this.creditMaxMonths,
    this.creditDueMax,
    this.creditDueAvailable = false,
    this.creditFeeAvailable = false,
    this.creditFee,
    this.creditOwn = false,
    this.creditParent,
    this.creditFollows = false,
    this.subPages = const [],
    this.qrAvailable = false,
    this.zaincashQr,
    this.masterQr,
    this.zaincashQrOnly = false,
    this.masterQrOnly = false,
    this.exec = false,
  });

  /// «تفعيل الآن» (١٣ ديسمبر — المفتاح renew_exec): الخادم ينفّذ التفعيل/التسديد من الطلب بعد فحصه — لصفحة الجلسة المفتوحة وحدها.
  final bool exec;

  /// «يتبع الرئيسي» (١٠ ديسمبر — الخادم 0430e9e4): [creditOwn] = قرّر «بالآجل» بنفسه؛ [creditParent] = الوكيل الذي يتبعه حين لم يقرّر
  /// (يوزره)؛ [creditFollows] = يتبعه الآن (قيم «بالآجل» أعلاه قيم الوكيل كما يراها مشتركوه)؛ [subPages] = مدراؤه الفرعيّون بإعدادٍ خاصّ.
  final bool creditOwn;
  final RenewParentPage? creditParent;
  final bool creditFollows;
  final List<RenewSubPage> subPages;

  /// «باركود الدفع» (٢٥ نوفمبر — server/portalPayQr.js): مفتاح portal_pay_qr مفتوحٌ للحساب ⇒ رفع صور الباركود بالبطاقة.
  final bool qrAvailable;

  /// عنوان صورة الباركود المحفوظة (null بلا صورة)، و«الباركود وحده» (وإلّا مع الرقم).
  final String? zaincashQr;
  final String? masterQr;
  final bool zaincashQrOnly;
  final bool masterQrOnly;

  /// «تسديد ديونك» متاحٌ لهذا الحساب (مفتاح portal_debt_pay)، وخيار الوكيل (افتراضاً مفعّل مع «طلب التجديد»).
  final bool debtAvailable;
  final bool debtEnabled;

  /// «بالآجل» (٨ ديسمبر): مفتاح portal_renew_credit مفتوحٌ للحساب، وخيار الوكيل (موقوفٌ حتى يفعّله).
  final bool creditAvailable;
  final bool creditEnabled;

  /// خيارا الوكيل (هجرة 160): «لمن لا دين عليه فقط»، و«أقصى مدّة بالآجل» (null = بلا حدّ؛ وإلّا 1/2/3/6).
  final bool creditBlockDebtors;
  final int? creditMaxMonths;

  /// «أقصى مدّة للتسديد» (١٤ ديسمبر): المشترك يختار متى يسدّد طلبه بالآجل حتى هذه الأيّام — null = «بلا موعد» (الافتراضيّ: لا يُسأل).
  final int? creditDueMax;

  /// الخادم يعرف «أقصى مدّة للتسديد» (الحقل credit_due_max بالردّ ولو null) — خادمٌ أقدم بلاه ⇒ لا قسم (لا اختيارٌ يُرفض حفظه).
  final bool creditDueAvailable;

  /// «زيادة الآجل» (٩ ديسمبر — server/creditFee.js): مفتاح credit_fee مفتوحٌ للحساب ⇒ الإعداد بالبطاقة؛ والمبلغ لكلّ شهر (null = بلا
  /// زيادة). يسري على كلّ تفعيلٍ يبقى فيه دين (آجل أو جزئي) — مستقلٌّ عن «طلب التجديد من التطبيق». غيابهما = كما كان.
  final bool creditFeeAvailable;
  final int? creditFee;

  /// المفتاح العامّ portal_renew مفتوحٌ لهذا الحساب.
  final bool available;
  final bool canUse;
  final bool canEdit;

  /// موظّفٌ مقيَّدٌ بمديرٍ فرعيّ — القسم يشمل كلّ مشتركي الحساب فلا يُفتح له.
  final bool scoped;

  /// مفتاح الوكيل: مشتركوه يرون «طلب التجديد».
  final bool enabled;
  final String? zaincash;
  final String? master;
  final String? note;

  static const off = RenewAccess(available: false);

  static RenewAccess fromJson(Map j) => RenewAccess(
        available: j['available'] == true,
        canUse: j['can_use'] == true,
        canEdit: j['can_edit'] == true,
        scoped: j['scoped'] == true,
        enabled: j['enabled'] == true,
        zaincash: _str(j['zaincash']),
        master: _str(j['master']),
        note: _str(j['note']),
        debtAvailable: j['debt_available'] == true,
        debtEnabled: j['debt_enabled'] != false,
        creditAvailable: j['credit_available'] == true,
        creditEnabled: j['credit_enabled'] == true,
        creditBlockDebtors: j['credit_block_debtors'] == true,
        creditMaxMonths: const {1, 2, 3, 6}.contains(_int(j['credit_max_months'])) ? _int(j['credit_max_months']) : null,
        creditDueMax: kRenewDueMaxChoices.contains(_int(j['credit_due_max'])) ? _int(j['credit_due_max']) : null,
        creditDueAvailable: j.containsKey('credit_due_max'),
        creditFeeAvailable: j['credit_fee_available'] == true,
        creditFee: (_int(j['credit_fee']) ?? 0) > 0 ? _int(j['credit_fee']) : null,
        creditOwn: j['credit_own'] == true,
        creditParent: RenewParentPage.fromJson(j['credit_parent']),
        creditFollows: j['credit_follows'] == true,
        subPages: [if (j['sub_pages'] is List) for (final x in j['sub_pages'] as List) if (RenewSubPage.fromJson(x) case final p?) p],
        qrAvailable: j['qr_available'] == true,
        zaincashQr: payQrUrl(j['zaincash_qr']),
        masterQr: payQrUrl(j['master_qr']),
        zaincashQrOnly: j['zaincash_show'] == 'qr',
        masterQrOnly: j['master_show'] == 'qr',
        exec: j['exec'] == true,
      );
}

/// «يتبع الرئيسي»: الوكيل الذي يتبعه هذا الحساب بـ«بالآجل» (رقم صفحته ويوزره كما يعرضه الخادم).
class RenewParentPage {
  const RenewParentPage({required this.page, required this.label});
  final String page;
  final String label;
  static RenewParentPage? fromJson(Object? v) {
    if (v is! Map) return null;
    final page = '${v['page'] ?? ''}'.trim();
    if (page.isEmpty) return null;
    final label = '${v['label'] ?? ''}'.trim();
    return RenewParentPage(page: page, label: label.isEmpty ? page : label);
  }
}

/// مديرٌ فرعيّ للوكيل بإعدادٍ خاصّ: «بالآجل» عنده follows (يتبعك) أو on/off (قرّره هو).
class RenewSubPage {
  const RenewSubPage({required this.page, required this.label, required this.credit});
  final String page;
  final String label;
  final String credit;
  bool get follows => credit == 'follows';
  bool get on => credit == 'on';
  static RenewSubPage? fromJson(Object? v) {
    if (v is! Map) return null;
    final page = '${v['page'] ?? ''}'.trim();
    final credit = '${v['credit'] ?? ''}';
    if (page.isEmpty || !const {'follows', 'on', 'off'}.contains(credit)) return null;
    final label = '${v['label'] ?? ''}'.trim();
    return RenewSubPage(page: page, label: label.isEmpty ? page : label, credit: credit);
  }
}

/// صورة الحال للجرس والقائمة: المتاح وما يملكه المستخدم + الطلبات المفتوحة (بانتظارك أوّلاً).
class RenewSnapshot {
  const RenewSnapshot({required this.access, this.items = const [], this.pending = 0, this.accepted = 0});
  final RenewAccess access;
  final List<RenewRequest> items;
  final int pending;
  final int accepted;

  /// القسم متاحٌ لهذا المستخدم (المفتاح مفتوح ويملك القسم).
  bool get on => access.available && access.canUse;
}

/// المفتوحة: «بانتظارك» أوّلاً ثمّ المقبولة، والأحدث أوّلاً في كلٍّ.
List<RenewRequest> sortOpenFirst(Iterable<RenewRequest> list) => list.toList()..sort(compareOpenFirst);

/// مقارنة [sortOpenFirst] نفسها — لصفوفٍ تحمل شركتها مع الطلب (الجرس في «كل الشركات»).
int compareOpenFirst(RenewRequest a, RenewRequest b) {
  if (a.status == b.status) return b.id.compareTo(a.id);
  return a.isPending ? -1 : (b.isPending ? 1 : b.id.compareTo(a.id));
}

class RenewRequestsApi {
  RenewRequestsApi._();

  static String? _msg(Object? data) => data is Map ? _str(data['message']) : null;

  /// null = تعذّر (شبكة/خادم)؛ [RenewAccess.off] = غير مفتوحٍ لحسابه.
  static Future<RenewAccess?> access() async {
    // بلا جلسة (قبل الدخول، أو اختبارٌ بلا خادم) لا نداء — كمسبار «المبيعات»
    String? token;
    try {
      token = await AuthStorage.readToken();
    } catch (_) {
      token = null;
    }
    if (token == null || token.isEmpty) return null;
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/portal/renew-settings');
      final d = r.data;
      if (r.statusCode == 200 && d != null && d['success'] == true) return RenewAccess.fromJson(d);
      // مسارٌ غير موجود (خادمٌ أقدم) أو بلا هويّة ⇒ لا ميزة
      if (r.statusCode == 404) return RenewAccess.off;
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ renew access: $e');
    }
    return null;
  }

  /// null = تعذّر. [routedWrites] («كل الشركات»، ١١ ديسمبر — الدفعة د): هل يقبل الخادم قرارات طلبات هذه الشركة **الموجَّهة** الآن
  /// (مفتاحه renew_routed)؟ — يعلنه للطلب الموجَّه وحده؛ null في الوضع العاديّ (وخادمٌ أقدم) ⇒ لا قرار موجَّه.
  static Future<({List<RenewRequest> items, int pending, int accepted, bool? routedWrites})?> list({bool all = false}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/portal/renew-requests',
          // kinds: طلبات «تسديد ديونك» و«بالآجل» معها (بلاها يردّ الخادم التجديد بالتحويل وحده — النسخ المنشورة)
          queryParameters: {'status': all ? 'all' : 'open', 'kinds': 'renew,debt,credit'});
      final d = r.data;
      if (r.statusCode == 200 && d != null && d['success'] == true) {
        final items = d['items'];
        final counts = d['counts'];
        return (
          items: items is List ? items.map(RenewRequest.fromJson).whereType<RenewRequest>().toList() : <RenewRequest>[],
          pending: counts is Map ? _int(counts['pending']) ?? 0 : 0,
          accepted: counts is Map ? _int(counts['accepted']) ?? 0 : 0,
          routedWrites: d['routed_writes'] is bool ? d['routed_writes'] as bool : null,
        );
      }
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ renew list: $e');
    }
    return null;
  }

  static final Map<int, Uint8List> _images = {};

  /// صورة التحويل (تُحفظ بالذاكرة للجلسة — لا قرص). gone = حُذفت بعد ٢٤ ساعة (٤١٠/٤٠٤).
  static Future<({Uint8List? bytes, bool gone})> image(int id) async {
    final hit = _images[id];
    if (hit != null) return (bytes: hit, gone: false);
    try {
      final r = await ApiClient.dio.get<List<int>>('/api/v2/portal/renew-requests/$id/image',
          options: Options(responseType: ResponseType.bytes));
      if (r.statusCode == 200 && r.data != null && r.data!.isNotEmpty) {
        final b = Uint8List.fromList(r.data!);
        if (_images.length >= 12) _images.remove(_images.keys.first);
        _images[id] = b;
        return (bytes: b, gone: false);
      }
      if (r.statusCode == 410 || r.statusCode == 404) return (bytes: null, gone: true);
    } catch (e) {
      if (kDebugMode) debugPrint('⚠️ renew image: $e');
    }
    return (bytes: null, gone: false);
  }

  /// accept · reject · done. request = الطلب كما صار (أو كما هو حين تغيّرت حاله — ٤٠٩).
  static Future<({bool ok, String? message, RenewRequest? request})> act(int id, String action, {String? reason}) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('/api/v2/portal/renew-requests/$id/$action',
          data: {if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim()});
      final d = r.data;
      final req = RenewRequest.fromJson(d?['request']);
      if (r.statusCode == 200 && d?['success'] == true) return (ok: true, message: null, request: req);
      return (ok: false, message: _msg(d) ?? 'تعذّر الآن — حاول مرّة ثانية', request: req);
    } catch (e) {
      return (ok: false, message: e is DioException ? _msg(e.response?.data) ?? 'تعذّر الاتصال' : 'تعذّر الآن', request: null);
    }
  }

  /// «تفعيل الآن» (١٣ ديسمبر): فحص الخادم الطازج (قراءةٌ وحدها — لا مال). check = null ⇒ [code]/[message] (الميزة غير مفتوحة،
  /// شركةٌ غير مدعومة، تعذّر الفحص…).
  static Future<({RenewCheck? check, RenewRequest? request, String? code, String? message})> precheck(int id) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/portal/renew-requests/$id/precheck',
          // قراءة بيانات التفعيل من الساس (والرصيد والكارتات) قد تطول على ساسٍ بطيء
          options: Options(receiveTimeout: const Duration(seconds: 60)));
      final d = r.data;
      final check = RenewCheck.fromJson(d?['check']);
      if (r.statusCode == 200 && d?['success'] == true && check != null) {
        return (check: check, request: RenewRequest.fromJson(d?['request']), code: null, message: null);
      }
      return (check: null, request: null, code: _str(d?['code']), message: _msg(d) ?? 'تعذّر الفحص الآن — أعد المحاولة');
    } catch (e) {
      final d = e is DioException ? e.response?.data : null;
      return (check: null, request: null, code: d is Map ? _str(d['code']) : null, message: _msg(d) ?? 'تعذّر الفحص الآن — تأكّد من الاتصال وأعد المحاولة');
    }
  }

  static const _unsureText = 'تعذّر التأكّد من النتيجة — افتح صفحة المشترك وتأكّد قبل أيّ إعادة';

  /// «تفعيل الآن» / «تسديد الآن»: [expect] كما جاء بالفحص الذي رآه الوكيل، و[force] لـ«رغم ذلك». بلا ردٍّ مفهوم (مهلة، انقطاع،
  /// 5xx) ⇒ «لم يتأكّد» (unknown) لا «فشل» — قد يكون نُفّذ؛ الفحص التالي يقول الحقيقة من يوميّة الخادم.
  static Future<RenewExecReply> execute(int id, Map<String, dynamic> expect, {bool force = false, String? opNote}) async {
    RenewExecReply parse(Object? raw, int? status) {
      final d = raw is Map ? raw : null;
      final result = RenewExecResult.fromJson(d?['result']);
      final check = RenewCheck.fromJson(d?['check']);
      final req = RenewRequest.fromJson(d?['request']);
      final ok = status == 200 && d?['success'] == true && result != null && (result.applied || result.partial);
      if (d == null || (status != null && status >= 500)) {
        return (ok: false, code: 'EXEC_UNSURE', message: _unsureText, result: const RenewExecResult(status: 'unknown', code: 'EXEC_UNSURE', message: _unsureText), check: null, request: null);
      }
      // «كل الشركات» (٢٦ ديسمبر): الطبقة الموجَّهة لا تعرف أثر الكتابة (انتهت جلسة الشركة أو لم يردّ خادمها أثناءها، أو ردٌّ بلا صدى
      // المفتاح) ⇒ «لم يتأكّد» كذلك — لا رسالةٌ عابرة تُبقي الزرّ.
      if (result == null && CompanyRouteCodes.writeOutcomeUnknown(_str(d['code']))) {
        return (ok: false, code: 'EXEC_UNSURE', message: _unsureText, result: const RenewExecResult(status: 'unknown', code: 'EXEC_UNSURE', message: _unsureText), check: null, request: null);
      }
      return (ok: ok, code: _str(d['code']), message: _msg(d) ?? result?.message, result: result, check: check, request: req);
    }

    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('/api/v2/portal/renew-requests/$id/execute',
          // «ملاحظة العمليّة» (١٩ ديسمبر): ملاحظتك على هذا التفعيل — وملاحظة المشترك من طلبه ينقلها الخادم وحده
          data: {'expect': expect, if (force) 'force': true, if (opNote != null && opNote.trim().isNotEmpty) 'note': opNote.trim()},
          // عدّة أشهر = تفعيلٌ وقراءةٌ لكلّ شهر على ساس الشركة — لا تُقطع النتيجة قبل وصولها
          options: Options(receiveTimeout: const Duration(minutes: 4), sendTimeout: const Duration(seconds: 30)));
      final reply = parse(r.data, r.statusCode);
      // ردٌّ بلا نتيجةٍ ولا فحصٍ ولا رمز (خادمٌ أقدم، ردٌّ مشوّه) ⇒ لا نحكم: لم يتأكّد
      if (!reply.ok && reply.result == null && reply.check == null && reply.code == null) {
        return (ok: false, code: 'EXEC_UNSURE', message: _unsureText, result: const RenewExecResult(status: 'unknown', code: 'EXEC_UNSURE', message: _unsureText), check: null, request: null);
      }
      return reply;
    } catch (e) {
      final resp = e is DioException ? e.response : null;
      if (resp != null && resp.data is Map && (resp.statusCode ?? 0) < 500) return parse(resp.data, resp.statusCode);
      if (kDebugMode) debugPrint('⚠️ renew execute: $e');
      return (ok: false, code: 'EXEC_UNSURE', message: _unsureText, result: const RenewExecResult(status: 'unknown', code: 'EXEC_UNSURE', message: _unsureText), check: null, request: null);
    }
  }

  static Future<({bool ok, String? message, RenewAccess? settings})> saveSettings({
    bool? enabled,
    String? zaincash,
    String? master,
    String? note,
    bool? debtEnabled,
    bool? creditEnabled,
    /// «خلّيه يتبع الرئيسي» (١٠ ديسمبر): credit_enabled = null ⇒ الخادم يعيد الوحدة كلّها لقيم الوكيل صاحب الرمز.
    bool creditFollow = false,
    bool? creditBlockDebtors,
    /// «أقصى مدّة بالآجل»: [setCreditMax] = يُرسل (و[creditMaxMonths] null = بلا حدّ).
    bool setCreditMax = false,
    int? creditMaxMonths,
    /// «أقصى مدّة للتسديد» (١٤ ديسمبر): [setCreditDueMax] = يُرسل (و[creditDueMax] null = «بلا موعد»).
    bool setCreditDueMax = false,
    int? creditDueMax,
    /// «زيادة الآجل»: [setCreditFee] = يُرسل (و[creditFee] null = بلا زيادة).
    bool setCreditFee = false,
    int? creditFee,
    Map<String, Object?> qr = const {},
  }) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('/api/v2/portal/renew-settings', data: {
        if (enabled != null) 'enabled': enabled,
        if (debtEnabled != null) 'debt_enabled': debtEnabled,
        if (creditFollow) 'credit_enabled': null else if (creditEnabled != null) 'credit_enabled': creditEnabled,
        if (creditBlockDebtors != null) 'credit_block_debtors': creditBlockDebtors,
        if (setCreditMax) 'credit_max_months': creditMaxMonths,
        if (setCreditDueMax) 'credit_due_max': creditDueMax,
        if (setCreditFee) 'credit_fee': creditFee,
        if (zaincash != null) 'zaincash': zaincash,
        if (master != null) 'master': master,
        if (note != null) 'note': note,
        // «باركود الدفع» (٢٥ نوفمبر): zaincash_qr / master_qr (data URL أو null للإزالة) و_show — ما تغيّر وحده
        ...qr,
      });
      final d = r.data;
      if (r.statusCode == 200 && d != null && d['success'] == true) {
        return (ok: true, message: null, settings: RenewAccess.fromJson(d));
      }
      return (ok: false, message: _msg(d) ?? 'تعذّر الحفظ', settings: null);
    } catch (e) {
      return (ok: false, message: e is DioException ? _msg(e.response?.data) ?? 'تعذّر الاتصال' : 'تعذّر الحفظ', settings: null);
    }
  }

  @visibleForTesting
  static void clearImages() => _images.clear();
}

/// حال «طلبات التفعيل» للجلسة — الجرس وصندوق الإشعارات و«قوائم أخرى» يستمعون له. يُقرأ عند أوّل مستمع، وعند العودة للتطبيق،
/// وحين يصل إشعار طلبٍ جديد (FCM أو تغذية الحاسبة — كلاهما يمرّ بصندوق الإشعارات)، وبعد كلّ إجراء.
class RenewRequestsState {
  RenewRequestsState._();

  /// null = لم يُعرف بعد.
  static final ValueNotifier<RenewSnapshot?> gate = _RenewGate();

  static int _epoch = 0;
  static DateTime? _fetchedAt;
  static DateTime? _failedAt;
  static RenewAccess? _access;
  static DateTime? _accessAt;
  static Future<void>? _inflight;
  static String? _lastInboxId;

  /// متى سُئلت القائمة المنشورة — ما وصل الصندوقَ قبله من إشعارات الطلبات حالُه فيها ([inboxDuplicates]).
  static DateTime? _countsAsOf;

  /// الشركة التي تعرض الحال طلباتها (المفتوحة، كما في بيانات دفعها `company_admin_id`).
  static String? _adminId;

  static const ttl = Duration(minutes: 2);
  static const _accessTtl = Duration(minutes: 10);
  static const _cooldown = Duration(seconds: 20);

  static bool get on => gate.value?.on ?? false;
  static int get pending => on ? gate.value!.pending : 0;

  /// إشعارات طلبات تجديدٍ غير مقروءة في الصندوق يعدّها [pending] أصلاً — تُطرح من رقم الجرس (`TopActions`) فيُعدّ كلّ طلبٍ مرّةً واحدة
  /// (مراجعة 3.0.18 — قاعدة التذاكر نفسها، `TicketsState.inboxDuplicates`: طلبٌ جديد والتطبيق مفتوح كان ٢ — إشعاره غير المقروء
  /// والطلب). المعدود: إشعارٌ لطلبٍ بانتظارك الآن، أو وصل قبل آخر سؤالٍ للقائمة فحاله فيها (بانتظارك ⇒ معدود، قُبل أو رُفض أو
  /// فُعّل ⇒ لا ينتظرك). وما سواه يُعدّ كأيّ إشعار: طلبٌ جديد لم تُقرأ القائمة بعده (حتى تُقرأ — فلا يتأخّر الرقم ولا يتضاعف)، أو
  /// لشركةٍ أخرى («إشعارات كلّ شركاتي» — الجرس لطلبات المفتوحة وحدها)، أو والقسم مقفلٌ له.
  static int get inboxDuplicates {
    if (!on) return 0;
    final waiting = {for (final r in gate.value!.items) if (r.isPending) r.id};
    final asOf = _countsAsOf;
    var n = 0;
    for (final x in InboxService.all) {
      if (x.isRead || x.data['type'] != 'renew_request') continue;
      final company = (x.data['company_admin_id'] ?? '').trim();
      if (company.isNotEmpty && company != _adminId) continue;
      final id = int.tryParse(x.data['request_id'] ?? '');
      if ((id != null && waiting.contains(id)) || (asOf != null && !x.receivedAt.isAfter(asOf))) n++;
    }
    return n;
  }

  static Future<void> ensureFresh({bool force = false}) {
    final running = _inflight;
    if (running != null) return running;
    final now = DateTime.now();
    if (!force) {
      final at = _fetchedAt;
      if (at != null && now.difference(at) < ttl) return Future<void>.value();
    }
    final failed = _failedAt;
    if (failed != null && now.difference(failed) < _cooldown) return Future<void>.value();
    final epoch = _epoch;
    late final Future<void> run;
    run = CompanyRoute.runOpen(() => _fetch(epoch, force)).whenComplete(() {
      if (identical(_inflight, run)) _inflight = null;
    });
    _inflight = run;
    return run;
  }

  static Future<void> _fetch(int epoch, bool force) async {
    final now = DateTime.now();
    String? adminId;
    try {
      adminId = (await AuthStorage.readAdminId())?.trim();
    } catch (_) {
      adminId = null;
    }
    if (epoch != _epoch) return;
    var acc = _access;
    final accAt = _accessAt;
    if (force || acc == null || accAt == null || now.difference(accAt) >= _accessTtl) {
      final a = await RenewRequestsApi.access();
      if (epoch != _epoch) return;
      if (a == null) {
        _failedAt = DateTime.now();
        return;
      }
      acc = a;
      _access = a;
      _accessAt = DateTime.now();
    }
    if (!acc.available || !acc.canUse) {
      _fetchedAt = DateTime.now();
      _failedAt = null;
      gate.value = RenewSnapshot(access: acc);
      return;
    }
    final asked = DateTime.now();
    final l = await RenewRequestsApi.list();
    if (epoch != _epoch) return;
    if (l == null) {
      _failedAt = DateTime.now();
      return;
    }
    _fetchedAt = DateTime.now();
    _failedAt = null;
    _countsAsOf = asked;
    _adminId = adminId;
    gate.value = RenewSnapshot(access: acc, items: sortOpenFirst(l.items), pending: l.pending, accepted: l.accepted);
  }

  /// العودة للتطبيق: إشعارٌ وصل والتطبيق بالخلفيّة لم يمرّ هنا — يُقرأ ثانيةً (بمهلةٍ قصيرة لا كلّ رجوع).
  static Future<void> onResume() {
    final at = _fetchedAt;
    if (at != null && DateTime.now().difference(at) < const Duration(seconds: 20)) return Future<void>.value();
    return ensureFresh(force: true);
  }

  /// صندوق الإشعارات تغيّر: إشعار طلب تجديدٍ لم نره ⇒ القائمة من جديد (الجرس يعدّه فوراً).
  static void onInboxChanged() {
    String? id;
    for (final x in InboxService.all) {
      if (x.data['type'] == 'renew_request') {
        id = x.id;
        break;
      }
    }
    if (id == null || id == _lastInboxId) return;
    final first = _lastInboxId == null;
    _lastInboxId = id;
    // أوّل قراءةٍ للصندوق تعرّفنا بآخر إشعارٍ قائم ولا تعني طلباً جديداً — إلّا والحال معروفٌ أصلاً.
    if (first && gate.value == null) return;
    unawaited(ensureFresh(force: true));
  }

  /// تبديل الجلسة: لا يرى المدير التالي طلبات سابقه ولا صوره.
  static void reset() {
    _epoch++;
    _fetchedAt = null;
    _failedAt = null;
    _access = null;
    _accessAt = null;
    _inflight = null;
    _countsAsOf = null;
    _adminId = null;
    gate.value = null;
    RenewRequestsApi.clearImages();
  }

  @visibleForTesting
  static void debugSet(RenewSnapshot? s, {String? adminId}) {
    _epoch++;
    _inflight = null;
    _failedAt = null;
    _access = s?.access;
    _accessAt = s == null ? null : DateTime.now();
    _fetchedAt = s == null ? null : DateTime.now();
    _countsAsOf = _fetchedAt;
    _adminId = adminId;
    gate.value = s;
  }

  @visibleForTesting
  static void debugResetInbox() => _lastInboxId = null;
}

class _RenewGate extends ValueNotifier<RenewSnapshot?> {
  _RenewGate() : super(null);

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    // بعد البناء لا أثناءه: الجلب يكتب القيمة فيُعيد بناء المستمعين.
    scheduleMicrotask(RenewRequestsState.ensureFresh);
  }
}
