import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../core/util/format.dart';
import '../core/util/server_time.dart';
import 'api_client.dart';
import 'company_route.dart';

/// «تسوية الحساب» — صندوق المدير (2026-10-02).
///
/// الصندوق = المُرحَّل + الواصل نقداً − الصرفيات منذ آخر تسوية. التسوية
/// لا تحذف حركة: تحفظ سنداً مرقّماً ويبدأ الحساب الحاليّ من الصفر.
/// العقود في الخادم `server/accountSettlements.js`، والويب يقرأ الشكل
/// نفسه في `client-v2/src/lib/settlements.ts`.

num _num(Object? v) => v is num ? v : num.tryParse(v?.toString() ?? '') ?? 0;

int _int(Object? v) => v is int
    ? v
    : (v is num ? v.toInt() : int.tryParse(v?.toString() ?? '') ?? 0);

int? _intOrNull(Object? v) {
  if (v == null) return null;
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString());
}

String? _str(Object? v) {
  final s = v?.toString();
  return (s == null || s.isEmpty) ? null : s;
}

Map<String, dynamic> _map(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : const <String, dynamic>{};

class MoneyCount {
  const MoneyCount(this.sum, this.count);
  final num sum;
  final int count;

  static MoneyCount fromJson(Object? raw) {
    final m = _map(raw);
    return MoneyCount(_num(m['sum']), _int(m['count']));
  }
}

/// حصّة منفّذٍ واحد: المدير نفسه (`employeeId == null`) أو موظّف.
class SettleCollector {
  const SettleCollector({
    required this.employeeId,
    required this.username,
    required this.name,
    required this.cashActivations,
    required this.debtPayments,
    required this.expenses,
    required this.net,
    this.salesCash = const MoneyCount(0, 0),
    this.goodsPurchases = const MoneyCount(0, 0),
    this.employeeMoves = const MoneyCount(0, 0),
    this.transferWithdrawals = const MoneyCount(0, 0),
    this.managerMoves = const MoneyCount(0, 0),
  });

  final int? employeeId;
  final String? username;
  final String? name;
  final MoneyCount cashActivations;
  final MoneyCount debtPayments;
  final MoneyCount expenses;
  final num net;

  /// بيع المواد نقداً (قسم «المبيعات») — صفرٌ من خادمٍ قبله.
  final MoneyCount salesCash;

  /// شراء المخزون «من الصندوق» (خارجٌ كالصرفيات) — صفرٌ من خادمٍ قبله.
  final MoneyCount goodsPurchases;

  /// «حركات الموظف» (١٣ نوفمبر): صافي أثرها على الصندوق — سالبٌ خرج (سلف وقروض وسحوبات)، موجبٌ عاد (تسديد واستقطاع رواتب).
  /// داخلٌ في المتوقَّع كما حسبه الخادم؛ صفرٌ من خادمٍ قبله.
  final MoneyCount employeeMoves;

  /// «سحب من الحوالات» (٢٣ نوفمبر — الخادم abd6761): ما سحبه المدير من رصيد زين كاش/ماستر/أخرى إلى الصندوق — داخلٌ في المتوقَّع
  /// كما حسبه الخادم، وإلغاؤه سالب؛ صفرٌ من خادمٍ قبله.
  final MoneyCount transferWithdrawals;

  /// «حركات المدراء» (٢٣ نوفمبر — server/managerBox.js): نقد المدراء الفرعيّين في الصندوق — الشحن النقديّ وتسديد دينهم (داخل)
  /// وسحب الرصيد (خارج)، الكاش وحده (حوالتهم لرصيد طريقتها). داخلٌ في المتوقَّع كما حسبه الخادم؛ صفرٌ من خادمٍ قبله.
  final MoneyCount managerMoves;

  bool get isManager => employeeId == null;
  int get inCount => cashActivations.count + debtPayments.count + salesCash.count;

  /// ما خرج: الصرفيات + شراء المواد من الصندوق.
  int get outCount => expenses.count + goodsPurchases.count;

  static SettleCollector fromJson(Map<String, dynamic> j) => SettleCollector(
        employeeId: _intOrNull(j['employee_id']),
        username: _str(j['username']),
        name: _str(j['name']),
        cashActivations: MoneyCount.fromJson(j['cash_activations']),
        debtPayments: MoneyCount.fromJson(j['debt_payments']),
        expenses: MoneyCount.fromJson(j['expenses']),
        net: _num(j['net_amount']),
        salesCash: MoneyCount.fromJson(j['sales_cash']),
        goodsPurchases: MoneyCount.fromJson(j['goods_purchases']),
        employeeMoves: MoneyCount.fromJson(j['employee_moves']),
        transferWithdrawals: MoneyCount.fromJson(j['transfer_withdrawals']),
        managerMoves: MoneyCount.fromJson(j['manager_moves']),
      );
}

List<SettleCollector> _collectors(Object? v) => v is List
    ? v
        .whereType<Map>()
        .map((m) => SettleCollector.fromJson(Map<String, dynamic>.from(m)))
        .toList()
    : const <SettleCollector>[];

/// سجلٌّ في سجلّ التسويات: بداية الحساب (`opening`) أو تسوية برقم سند.
class SettlementRecord {
  const SettlementRecord({
    required this.id,
    required this.kind,
    required this.number,
    required this.status,
    required this.periodStartAt,
    required this.cutAt,
    required this.openingBalance,
    required this.cashActivations,
    required this.debtPayments,
    required this.cashIn,
    required this.expenses,
    required this.newDebts,
    required this.expected,
    required this.received,
    required this.carried,
    required this.note,
    required this.actingEmployeeUsername,
    required this.voidedAt,
    required this.voidedBy,
    required this.voidReason,
    required this.collectors,
    this.salesCash = const MoneyCount(0, 0),
    this.goodsPurchases = const MoneyCount(0, 0),
    this.employeeMoves = const MoneyCount(0, 0),
    this.transferWithdrawals = const MoneyCount(0, 0),
    this.managerMoves = const MoneyCount(0, 0),
  });

  final int id;
  final String kind;
  final int? number;
  final String status;
  final DateTime? periodStartAt;
  final DateTime? cutAt;
  final num openingBalance;
  final MoneyCount cashActivations;
  final MoneyCount debtPayments;
  final num cashIn;
  final MoneyCount expenses;
  final MoneyCount newDebts;
  final num expected;
  final num received;
  final num carried;
  final String? note;
  final String? actingEmployeeUsername;
  final DateTime? voidedAt;
  final String? voidedBy;
  final String? voidReason;
  final List<SettleCollector> collectors;

  /// بيع المواد نقداً (صافي: بيع − إرجاع) — داخلٌ في [cashIn]؛ صفرٌ قبل القسم.
  final MoneyCount salesCash;

  /// شراء المخزون «من الصندوق» (صافي: شراء − إلغاؤه) — خارجٌ من [expected]؛ صفرٌ قبله.
  final MoneyCount goodsPurchases;

  /// «حركات الموظف» (١٣ نوفمبر): صافي أثرها على الصندوق — سالبٌ خرج (سلف وقروض وسحوبات)، موجبٌ عاد (تسديد واستقطاع رواتب).
  /// داخلٌ في المتوقَّع كما حسبه الخادم؛ صفرٌ من خادمٍ قبله.
  final MoneyCount employeeMoves;

  /// «سحب من الحوالات» (٢٣ نوفمبر — الخادم abd6761): ما سحبه المدير من رصيد زين كاش/ماستر/أخرى إلى الصندوق — داخلٌ في المتوقَّع
  /// كما حسبه الخادم، وإلغاؤه سالب؛ صفرٌ من خادمٍ قبله.
  final MoneyCount transferWithdrawals;

  /// «حركات المدراء» (٢٣ نوفمبر — server/managerBox.js): نقد المدراء الفرعيّين في الصندوق — الشحن النقديّ وتسديد دينهم (داخل)
  /// وسحب الرصيد (خارج)، الكاش وحده (حوالتهم لرصيد طريقتها). داخلٌ في المتوقَّع كما حسبه الخادم؛ صفرٌ من خادمٍ قبله.
  final MoneyCount managerMoves;

  bool get isOpening => kind == 'opening';
  bool get isVoided => status == 'voided';
  int get moveCount =>
      cashActivations.count + debtPayments.count + expenses.count + salesCash.count + goodsPurchases.count + employeeMoves.count +
      transferWithdrawals.count + managerMoves.count;

  static SettlementRecord? fromJson(Object? raw) {
    final j = _map(raw);
    final id = _intOrNull(j['id']);
    if (id == null) return null;
    return SettlementRecord(
      id: id,
      kind: j['kind']?.toString() ?? 'settlement',
      number: _intOrNull(j['number']),
      status: j['status']?.toString() ?? 'active',
      periodStartAt: parseServerUtc(_str(j['period_start_at'])),
      cutAt: parseServerUtc(_str(j['cut_at'])),
      openingBalance: _num(j['opening_balance']),
      cashActivations: MoneyCount.fromJson(j['cash_activations']),
      debtPayments: MoneyCount.fromJson(j['debt_payments']),
      cashIn: _num(j['cash_in']),
      expenses: MoneyCount.fromJson(j['expenses']),
      newDebts: MoneyCount.fromJson(j['new_debts']),
      expected: _num(j['expected_amount']),
      received: _num(j['received_amount']),
      carried: _num(j['carried_amount']),
      note: _str(j['note']),
      actingEmployeeUsername: _str(j['acting_employee_username']),
      voidedAt: parseServerUtc(_str(j['voided_at'])),
      voidedBy: _str(j['voided_by']),
      voidReason: _str(j['void_reason']),
      collectors: _collectors(j['collectors']),
      salesCash: MoneyCount.fromJson(j['sales_cash']),
      goodsPurchases: MoneyCount.fromJson(j['goods_purchases']),
        employeeMoves: MoneyCount.fromJson(j['employee_moves']),
        transferWithdrawals: MoneyCount.fromJson(j['transfer_withdrawals']),
        managerMoves: MoneyCount.fromJson(j['manager_moves']),
    );
  }
}

/// حدّ التسوية كما رآه المدير في المعاينة — يُعاد كما هو عند التأكيد،
/// فما رآه هو ما يُسوّى بالضبط.
class SettlementCut {
  const SettlementCut(this.headId, this.activityId, this.expenseId, {this.saleId, this.saleCashId});
  final int headId;
  final int activityId;
  final int expenseId;

  /// حدّا المبيعات (قسم «المبيعات») — يُعادان كما وصلا؛ خادمٌ قبله لا يرسلهما.
  final int? saleId;
  final int? saleCashId;

  Map<String, dynamic> toJson() => {
        'head_id': headId,
        'activity_id': activityId,
        'expense_id': expenseId,
        if (saleId != null) 'sale_id': saleId,
        if (saleCashId != null) 'sale_cash_id': saleCashId,
      };

  static SettlementCut? fromJson(Object? raw) {
    final j = _map(raw);
    final h = _intOrNull(j['head_id']);
    final a = _intOrNull(j['activity_id']);
    final e = _intOrNull(j['expense_id']);
    if (h == null || a == null || e == null) return null;
    return SettlementCut(h, a, e, saleId: _intOrNull(j['sale_id']), saleCashId: _intOrNull(j['sale_cash_id']));
  }
}

/// الحساب الحاليّ = معاينة التسوية. `started == false` حتى تُحدَّد البداية.
class CurrentAccount {
  const CurrentAccount({
    required this.started,
    required this.head,
    required this.periodStart,
    required this.cut,
    required this.openingBalance,
    required this.cashActivations,
    required this.debtPayments,
    required this.cashIn,
    required this.expenses,
    required this.newDebts,
    required this.expected,
    required this.collectors,
    required this.canSettle,
    required this.canVoid,
    required this.today,
    required this.monthStart,
    this.salesCash = const MoneyCount(0, 0),
    this.goodsPurchases = const MoneyCount(0, 0),
    this.employeeMoves = const MoneyCount(0, 0),
    this.transferWithdrawals = const MoneyCount(0, 0),
    this.managerMoves = const MoneyCount(0, 0),
    this.routedWrites,
  });

  final bool started;
  final SettlementRecord? head;

  /// «كل الشركات» (٨ نوفمبر): في الطلب الموجَّه وحده — هل يقبل الخادم بدء الحساب والتسوية والإلغاء لهذه الشركة من هنا
  /// (settlements_routed). null = طلبٌ عاديّ أو خادمٌ أقدم.
  final bool? routedWrites;
  final DateTime? periodStart;
  final SettlementCut? cut;
  final num openingBalance;
  final MoneyCount cashActivations;
  final MoneyCount debtPayments;
  final num cashIn;
  final MoneyCount expenses;
  final MoneyCount newDebts;
  final num expected;
  final List<SettleCollector> collectors;
  final bool canSettle;
  final bool canVoid;

  /// `YYYY-MM-DD` بتوقيت بغداد — حين لم يبدأ الحساب بعد.
  final String? today;
  final String? monthStart;

  /// بيع المواد نقداً بالفترة الحاليّة — داخلٌ في [cashIn] و[expected].
  final MoneyCount salesCash;

  /// شراء المخزون من الصندوق بالفترة — خارجٌ من [expected].
  final MoneyCount goodsPurchases;

  /// «حركات الموظف» (١٣ نوفمبر): صافي أثرها على الصندوق — سالبٌ خرج (سلف وقروض وسحوبات)، موجبٌ عاد (تسديد واستقطاع رواتب).
  /// داخلٌ في المتوقَّع كما حسبه الخادم؛ صفرٌ من خادمٍ قبله.
  final MoneyCount employeeMoves;

  /// «سحب من الحوالات» (٢٣ نوفمبر — الخادم abd6761): ما سحبه المدير من رصيد زين كاش/ماستر/أخرى إلى الصندوق — داخلٌ في المتوقَّع
  /// كما حسبه الخادم، وإلغاؤه سالب؛ صفرٌ من خادمٍ قبله.
  final MoneyCount transferWithdrawals;

  /// «حركات المدراء» (٢٣ نوفمبر — server/managerBox.js): نقد المدراء الفرعيّين في الصندوق — الشحن النقديّ وتسديد دينهم (داخل)
  /// وسحب الرصيد (خارج)، الكاش وحده (حوالتهم لرصيد طريقتها). داخلٌ في المتوقَّع كما حسبه الخادم؛ صفرٌ من خادمٍ قبله.
  final MoneyCount managerMoves;

  int get moveCount =>
      cashActivations.count + debtPayments.count + expenses.count + salesCash.count + goodsPurchases.count + employeeMoves.count +
      transferWithdrawals.count + managerMoves.count;
  bool get hasEmployees => collectors.any((c) => !c.isManager);

  static CurrentAccount? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final t = _map(j['totals']);
    final period = _map(j['period']);
    return CurrentAccount(
      started: j['started'] == true,
      head: SettlementRecord.fromJson(j['head']),
      periodStart: parseServerUtc(_str(period['start_at'])),
      cut: SettlementCut.fromJson(j['cut']),
      openingBalance: _num(t['opening_balance']),
      cashActivations: MoneyCount.fromJson(t['cash_activations']),
      debtPayments: MoneyCount.fromJson(t['debt_payments']),
      cashIn: _num(t['cash_in']),
      expenses: MoneyCount.fromJson(t['expenses']),
      newDebts: MoneyCount.fromJson(t['new_debts']),
      expected: _num(t['expected_amount']),
      collectors: _collectors(j['collectors']),
      canSettle: j['can_settle'] == true,
      canVoid: j['can_void'] == true,
      today: _str(j['today']),
      monthStart: _str(j['month_start']),
      salesCash: MoneyCount.fromJson(t['sales_cash']),
      goodsPurchases: MoneyCount.fromJson(t['goods_purchases']),
      employeeMoves: MoneyCount.fromJson(t['employee_moves']),
      transferWithdrawals: MoneyCount.fromJson(t['transfer_withdrawals']),
      managerMoves: MoneyCount.fromJson(t['manager_moves']),
      routedWrites: j['routed_writes'] is bool ? j['routed_writes'] as bool : null,
    );
  }
}

/// معاينة البداية — `GET /api/v2/settlements/preview-start`.
///
/// قراءةٌ فقط: ترى ما سيكون في الصندوق لو بدأ الحساب من هذا التاريخ،
/// بلا إنشاء بداية.
///
/// ⚠️ [expected] هنا **بلا** الرصيد الافتتاحيّ، لأنّ الرصيد لم يُحفَظ
/// بعدُ — يكتبه المستخدم في الحقل. فالمعروض له `expected + opening`،
/// ويتحرّك مع الحقل بلا طلبٍ جديد. (`docs/settlements-prompt.md` §٣)
class StartPreview {
  const StartPreview({
    required this.start,
    required this.startAt,
    required this.cashActivations,
    required this.debtPayments,
    required this.cashIn,
    required this.expenses,
    required this.newDebts,
    required this.expected,
    required this.collectors,
    this.salesCash = const MoneyCount(0, 0),
    this.goodsPurchases = const MoneyCount(0, 0),
    this.employeeMoves = const MoneyCount(0, 0),
    this.transferWithdrawals = const MoneyCount(0, 0),
    this.managerMoves = const MoneyCount(0, 0),
  });

  /// ما أرسلناه كما ردّه الخادم: `now` أو `YYYY-MM-DD`. تُقرأ منه
  /// التسمية المعروضة، لا من حالة الشاشة — فالردّ المتأخّر لا يُسمّى
  /// باسم اختيارٍ أحدث.
  final String start;
  final DateTime? startAt;
  final MoneyCount cashActivations;
  final MoneyCount debtPayments;
  final num cashIn;
  final MoneyCount expenses;
  final MoneyCount newDebts;

  /// بلا الرصيد الافتتاحيّ — انظر تعليق الصنف.
  final num expected;
  final List<SettleCollector> collectors;
  final MoneyCount salesCash;
  final MoneyCount goodsPurchases;
  final MoneyCount employeeMoves;

  /// «سحب من الحوالات» (٢٣ نوفمبر — الخادم abd6761): ما سحبه المدير من رصيد زين كاش/ماستر/أخرى إلى الصندوق — داخلٌ في المتوقَّع
  /// كما حسبه الخادم، وإلغاؤه سالب؛ صفرٌ من خادمٍ قبله.
  final MoneyCount transferWithdrawals;

  /// «حركات المدراء» (٢٣ نوفمبر — server/managerBox.js): نقد المدراء الفرعيّين في الصندوق — الشحن النقديّ وتسديد دينهم (داخل)
  /// وسحب الرصيد (خارج)، الكاش وحده (حوالتهم لرصيد طريقتها). داخلٌ في المتوقَّع كما حسبه الخادم؛ صفرٌ من خادمٍ قبله.
  final MoneyCount managerMoves;

  int get moveCount =>
      cashActivations.count + debtPayments.count + expenses.count + salesCash.count + goodsPurchases.count + employeeMoves.count +
      transferWithdrawals.count + managerMoves.count;

  static StartPreview? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final t = _map(j['totals']);
    return StartPreview(
      start: j['start']?.toString() ?? '',
      startAt: parseServerUtc(_str(j['start_at'])),
      cashActivations: MoneyCount.fromJson(t['cash_activations']),
      debtPayments: MoneyCount.fromJson(t['debt_payments']),
      cashIn: _num(t['cash_in']),
      expenses: MoneyCount.fromJson(t['expenses']),
      newDebts: MoneyCount.fromJson(t['new_debts']),
      expected: _num(t['expected_amount']),
      collectors: _collectors(j['collectors']),
      salesCash: MoneyCount.fromJson(t['sales_cash']),
      goodsPurchases: MoneyCount.fromJson(t['goods_purchases']),
      employeeMoves: MoneyCount.fromJson(t['employee_moves']),
      transferWithdrawals: MoneyCount.fromJson(t['transfer_withdrawals']),
      managerMoves: MoneyCount.fromJson(t['manager_moves']),
    );
  }
}

/// حركةٌ في الصندوق: نقدٌ داخل (تفعيل نقديّ · تسديد دين) أو صرفية.
class BoxMovement {
  const BoxMovement({
    required this.source,
    required this.id,
    required this.kind,
    required this.isIn,
    required this.amount,
    required this.createdAt,
    required this.subscriber,
    this.subscriberName,
    required this.packageName,
    required this.description,
    required this.expenseDate,
    required this.backdated,
    required this.employeeId,
    required this.employeeUsername,
    required this.employeeName,
    this.paymentActivityId,
    this.manager,
    this.payFix = false,
  });

  final String source;
  final int id;

  /// «تصحيح الدفع» (١٠ ديسمبر — server/payFixes.js): حركةٌ خارجة بشكل «إلغاء تسديد» (`debt_payment_void`) هي نقد تفعيلٍ صار ديناً —
  /// الخادم يعلّمها `pay_fix`، وتُسمّى «تصحيح الدفع».
  final bool payFix;

  /// `cash_activation` · `debt_payment` · `expense` · `sale` (بيع مواد — داخل) ·
  /// `sale_void` (إلغاء بيع — إرجاع المبلغ، خارج) · `purchase` (شراء مخزونٍ من الصندوق —
  /// خارج) · `purchase_void` (إلغاؤه — يعود، داخل) · `debt_payment_void` («إلغاء تسديد» —
  /// تسديدٌ أُلغي فخرج مبلغه من الصندوق باسم من استلمه، ١١ نوفمبر)
  /// · حركات الموظفين (`source == 'employee'`، ١٣ نوفمبر): `emp_advance` · `emp_withdraw` · `emp_loan` (خارج) ·
  /// `emp_repayment` (داخل) · إلغاء كلٍّ منها (`…_void` — يعكس اتّجاهه) · `emp_payslip_recover` (استقطاع سلف وأقساط من كشف
  /// راتب — يعود). الاتّجاه من الخادم ([isIn]).
  final String kind;
  final bool isIn;
  final num amount;
  final DateTime? createdAt;
  final String? subscriber;

  /// اسم المشترك العربيّ (٢٣ نوفمبر — الخادم 93cd0f9، بدليل التقارير): يُرسل حين يُعرف ولا يساوي اليوزر — العنوان، واليوزر بعده.
  final String? subscriberName;
  final String? packageName;
  final String? description;

  /// التاريخ المكتوب على الصرفية (`YYYY-MM-DD …`).
  final String? expenseDate;

  /// صرفيةٌ سُجّلت بعد بداية الفترة بتاريخٍ سابق لها.
  final bool backdated;
  final int? employeeId;
  final String? employeeUsername;
  final String? employeeName;

  /// رقم سطر التسديد في السجلّ — لزرّ «إلغاء التسديد». الخادم يرسله لحركات `debt_payment` وحدها (عند ايرث لنك أرقام
  /// الحركات أرقام دفتر، فهذا الحقل لا [id] هو ما يُلغى به).
  final int? paymentActivityId;

  /// «حركات المدراء» (`source == 'manager'`): اسم المدير الفرعيّ — العنوان.
  final String? manager;

  static BoxMovement? fromJson(Map<String, dynamic> j) {
    final id = _intOrNull(j['id']);
    if (id == null) return null;
    return BoxMovement(
      source: j['source']?.toString() ?? 'activity',
      id: id,
      kind: j['kind']?.toString() ?? 'debt_payment',
      isIn: j['direction']?.toString() != 'out',
      amount: _num(j['amount']),
      createdAt: parseServerUtc(_str(j['created_at'])),
      subscriber: _str(j['subscriber']),
      subscriberName: _str(j['subscriber_name']),
      packageName: _str(j['package_name']),
      description: _str(j['description']),
      expenseDate: _str(j['expense_date']),
      backdated: j['backdated'] == true,
      employeeId: _intOrNull(j['employee_id']),
      employeeUsername: _str(j['employee_username']),
      employeeName: _str(j['employee_name']),
      paymentActivityId: _paymentId(j),
      manager: _str(j['manager']),
      payFix: j['pay_fix'] == true || j['pay_fix'] == 1,
    );
  }

  /// رقمٌ موجب لحركة تسديدٍ وحدها — وإلّا null (لا زرّ).
  static int? _paymentId(Map<String, dynamic> j) {
    if (j['kind']?.toString() != 'debt_payment') return null;
    final id = _intOrNull(j['payment_activity_id']);
    return id != null && id > 0 ? id : null;
  }
}

// ── «البحث بكلّ التسويات» (٢٨ نوفمبر — المالك على «سجلّ التسويات»: «ماكو بحث هنا» ⇒ «ابلش») ─────────────────────────────
// GET /api/v2/settlements/search?q=&settlement=all|current|<id>&offset=&limit= — حركات التسوية نفسها (listMovements) مصفّاةً بالخادم
// (server/settlementSearch.js)، تحت تسويتها و«الحساب الحاليّ»، والملغاة لا تُكرَّر. المطابقة: المشترك واسمه العربيّ (بلا همزة)، البند،
// المنفّذ، الباقة. الموقع يقرأ الشكل نفسه (client-v2 src/lib/settlements.ts)، والعقد test/settlements/server_contract_settle_search.json.

/// حال البحث بالاسم العربيّ حين لم يتمّ (الخادم: `name_search`) — النتائج بالحقول الأخرى.
enum SettleNameSearch {
  short('short', 'اكتب حرفين أو أكثر للبحث باسم المشترك — النتائج الآن باليوزر والبند والمنفّذ'),
  off('off', 'البحث باسم المشترك غير متاح هنا — ابحث بيوزره أو البند أو المنفّذ'),
  unavailable('unavailable', 'تعذّر البحث بأسماء المشتركين الآن — النتائج باليوزر والبند والمنفّذ. أعد البحث بعد قليل'),
  tooMany('too_many', 'الاسم يطابق مشتركين كثيرين — اكتبه أطول (الاسم الأوّل والأخير). النتائج الآن باليوزر والبند والمنفّذ');

  const SettleNameSearch(this.wire, this.text);
  final String wire;
  final String text;

  static SettleNameSearch? of(Object? v) {
    for (final s in values) {
      if (s.wire == v) return s;
    }
    return null;
  }
}

/// مجموعةٌ في نتائج البحث: تسوية (أو بدايةٌ/ملغاة حين تُفتح وحدها)، أو «الحساب الحاليّ» ([settlementId] null).
class SettleSearchGroup {
  const SettleSearchGroup({
    required this.settlementId,
    required this.kind,
    required this.number,
    required this.status,
    required this.periodStartAt,
    required this.cutAt,
    required this.count,
    this.truncated = false,
  });

  final int? settlementId;

  /// `current` · `settlement` · `opening`
  final String kind;
  final int? number;

  /// `active` · `voided`
  final String status;
  final DateTime? periodStartAt;
  final DateTime? cutAt;

  /// كلّ ما طابق فيها (لا المحمّل وحده).
  final int count;

  /// حركاتها أكثر من سقف البحث (٢٠ ألفاً) — النتائج من أحدثها.
  final bool truncated;

  bool get isCurrent => settlementId == null;

  static SettleSearchGroup fromJson(Map<String, dynamic> j) => SettleSearchGroup(
        settlementId: _intOrNull(j['settlement_id']),
        kind: j['kind']?.toString() ?? (j['settlement_id'] == null ? 'current' : 'settlement'),
        number: _intOrNull(j['number']),
        status: j['status']?.toString() ?? 'active',
        periodStartAt: parseServerUtc(_str(j['period_start_at'])),
        cutAt: parseServerUtc(_str(j['cut_at'])),
        count: _int(j['count']),
        truncated: j['truncated'] == true,
      );
}

/// حركةٌ من النتائج بتسويتها ([settlementId] null = الحساب الحاليّ).
class SettleSearchHit {
  const SettleSearchHit(this.move, this.settlementId);
  final BoxMovement move;
  final int? settlementId;
}

/// صفحةٌ من نتائج البحث (الخادم يرسل المجموعات كاملةً في كلّ صفحة، والحركات صفحاتٍ من ٣٠).
class SettleSearchPage {
  const SettleSearchPage({
    required this.q,
    required this.nameSearch,
    required this.groups,
    required this.hits,
    required this.total,
    required this.offset,
    required this.hasMore,
  });

  final String q;
  final SettleNameSearch? nameSearch;
  final List<SettleSearchGroup> groups;
  final List<SettleSearchHit> hits;
  final int total;
  final int offset;
  final bool hasMore;

  static SettleSearchPage? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final groups = j['groups'];
    final moves = _map(j['movements']);
    final items = moves['items'];
    if (groups is! List || items is! List) return null; // ردٌّ بغير شكله لا يُقرأ «لا نتيجة»
    return SettleSearchPage(
      q: j['q']?.toString() ?? '',
      nameSearch: SettleNameSearch.of(j['name_search']),
      groups: [for (final g in groups.whereType<Map>()) SettleSearchGroup.fromJson(Map<String, dynamic>.from(g))],
      hits: [
        for (final m in items.whereType<Map>())
          if (BoxMovement.fromJson(Map<String, dynamic>.from(m)) case final mv?) SettleSearchHit(mv, _intOrNull(m['settlement_id'])),
      ],
      total: _int(moves['total']),
      offset: _int(moves['offset']),
      hasMore: moves['has_more'] == true,
    );
  }
}

/// صفحة نتائج البحث (كالموقع: ٣٠).
const settleSearchPageSize = 30;

/// نصّ الإرشاد كاملاً حيث يتّسع، والقصير حيث يضيق (هاتف ٣٢٠ أو خطٌّ مكبَّر) — لا يُقصّ أبداً.
const settleSearchHint = 'ابحث بكلّ التسويات: اسم، يوزر، بند، منفّذ';
const settleSearchHintShort = 'ابحث بكلّ التسويات';
const settleScopedHint = 'ابحث باسم المشترك أو البند أو المنفّذ';
const settleScopedHintShort = 'ابحث في الحركات';

/// «حركة» / «حركات» (٣–١٠) بالعدد — كالموقع.
String settleMovesLabel(int n) => '${formatIQD(n)} ${n >= 3 && n <= 10 ? 'حركات' : 'حركة'}';

String _settlementsCount(int n) => n == 1
    ? 'تسوية واحدة'
    : n == 2
        ? 'تسويتين'
        : n <= 10
            ? '${formatIQD(n)} تسويات'
            : '${formatIQD(n)} تسوية';

/// «7 حركة في الحساب الحاليّ و3 تسويات» — خلاصة البحث بكلّ التسويات (كـsettleSearchSummary بالموقع).
String settleSearchSummary(SettleSearchPage p) {
  final cur = p.groups.any((g) => g.isCurrent && g.count > 0);
  final n = p.groups.where((g) => !g.isCurrent && g.count > 0).length;
  final where = [if (cur) 'الحساب الحاليّ', if (n > 0) _settlementsCount(n)].join(' و');
  return '${settleMovesLabel(p.total)}${where.isEmpty ? '' : ' في $where'}';
}

class SettlementsApi {
  SettlementsApi._();

  /// مفتاح منع التكرار: ثابتٌ للنيّة الواحدة (ضغطتان أو شبكةٌ انقطعت بعد
  /// الحفظ = تسوية واحدة)، ويتجدّد مع كلّ معاينة جديدة.
  static String newIdempotencyKey() {
    final r = Random.secure();
    return List.generate(32, (_) => r.nextInt(16).toRadixString(16)).join();
  }

  /// GET /api/v2/settlements/current
  static Future<({CurrentAccount? data, String? message, String? code})>
      current() async {
    try {
      final r = await ApiClient.dio
          .get<Map<String, dynamic>>('/api/v2/settlements/current');
      final body = r.data ?? const {};
      if (body['success'] != true) {
        return (
          data: null,
          message: body['message']?.toString(),
          code: body['code']?.toString(),
        );
      }
      return (
        data: CurrentAccount.fromJson(body['data']),
        message: null,
        code: null
      );
    } on DioException catch (e) {
      _log('settlements/current', e);
      return (
        data: null,
        message: _message(e, 'تعذّر حساب الصندوق'),
        code: _code(e)
      );
    } catch (e) {
      _log('settlements/current', e);
      return (data: null, message: 'تعذّر حساب الصندوق', code: null);
    }
  }

  /// GET /api/v2/settlements/preview-start?start=now|YYYY-MM-DD
  ///
  /// `settlements.view` تكفي، ولا تكتب شيئاً. أخطاؤها المتوقّعة
  /// `BAD_START` (تاريخٌ قادم أو قبل 2025-01-01) و`ALREADY_STARTED`،
  /// ورسالتها عربيّةٌ جاهزة للعرض.
  static Future<({StartPreview? data, String? message, String? code})>
      previewStart(String start) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/settlements/preview-start',
        queryParameters: {'start': start},
      );
      final body = r.data ?? const {};
      if (body['success'] != true) {
        return (
          data: null,
          message: body['message']?.toString(),
          code: body['code']?.toString(),
        );
      }
      return (
        data: StartPreview.fromJson(body['data']),
        message: null,
        code: null,
      );
    } on DioException catch (e) {
      _log('settlements/preview-start', e);
      return (
        data: null,
        message: _message(e, 'تعذّر حساب المعاينة'),
        code: _code(e),
      );
    } catch (e) {
      _log('settlements/preview-start', e);
      return (data: null, message: 'تعذّر حساب المعاينة', code: null);
    }
  }

  /// GET /api/v2/settlements/movements?settlement=current|<id>
  ///
  /// [offset] (٦ ديسمبر — «سحب حركات التسوية»): صفحاتٌ من ٥٠٠ (سقف الخادم) حتى `has_more: false` — يُرسل حين يزيد على صفر وحده،
  /// فطلب الشاشة كما كان حرفاً.
  static Future<({List<BoxMovement> items, bool hasMore, String? message})>
      movements({String settlement = 'current', int limit = 100, int offset = 0}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/settlements/movements',
        queryParameters: {'settlement': settlement, 'limit': limit, if (offset > 0) 'offset': offset},
      );
      final body = r.data ?? const {};
      // ⚠️ **الرفض يصل ردّاً لا رميةً** — `validateStatus: s < 500`.
      // فـ403 و409 يسقطان هنا لا في `on DioException`، ورسالة الخادم
      // العربيّة الجاهزة تضيع إن لم تُقرأ من الجسم.
      if (body['success'] != true) {
        return (
          items: const <BoxMovement>[],
          hasMore: false,
          message: body['message']?.toString() ?? 'تعذّر جلب الحركات',
        );
      }
      final data = _map(body['data']);
      final list = data['items'];
      final items = list is List
          ? list
              .whereType<Map>()
              .map((m) => BoxMovement.fromJson(Map<String, dynamic>.from(m)))
              .whereType<BoxMovement>()
              .toList()
          : const <BoxMovement>[];
      return (items: items, hasMore: data['has_more'] == true, message: null);
    } on DioException catch (e) {
      _log('settlements/movements', e);
      return (
        items: const <BoxMovement>[],
        hasMore: false,
        message: _message(e, 'تعذّر جلب الحركات'),
      );
    } catch (e) {
      _log('settlements/movements', e);
      return (
        items: const <BoxMovement>[],
        hasMore: false,
        message: 'تعذّر جلب الحركات'
      );
    }
  }

  /// GET /api/v2/settlements/search — «البحث بكلّ التسويات» (scope = `all`) أو داخل فترةٍ/تسوية (`current` | رقمها).
  /// الرفض ردٌّ لا رمية (`validateStatus: s < 500`) ⇒ رسالة الخادم العربيّة؛ وردٌّ بغير شكله ⇒ تعذّر (لا «لا نتيجة» كاذبة).
  static Future<({SettleSearchPage? data, String? message})> search(
    String q, {
    String scope = 'all',
    int offset = 0,
    int limit = settleSearchPageSize,
  }) async {
    const fallback = 'تعذّر البحث في التسويات';
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/settlements/search',
        queryParameters: {'q': q, 'settlement': scope, 'offset': offset, 'limit': limit},
      );
      final body = r.data ?? const {};
      if (body['success'] != true) return (data: null, message: body['message']?.toString() ?? fallback);
      final page = SettleSearchPage.fromJson(body['data']);
      return (data: page, message: page == null ? fallback : null);
    } on DioException catch (e) {
      _log('settlements/search', e);
      return (data: null, message: _message(e, fallback));
    } catch (e) {
      _log('settlements/search', e);
      return (data: null, message: fallback);
    }
  }

  /// GET /api/v2/settlements — الأحدث أوّلاً (يشمل البداية والملغاة).
  static Future<({List<SettlementRecord> items, int total, String? message})>
      list({
    int limit = 30,
  }) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/v2/settlements',
        queryParameters: {'limit': limit},
      );
      final body = r.data ?? const {};
      // ⚠️ **الرفض يصل ردّاً لا رميةً** — `validateStatus: s < 500`.
      // فـ403 و409 يسقطان هنا لا في `on DioException`، ورسالة الخادم
      // العربيّة الجاهزة تضيع إن لم تُقرأ من الجسم.
      // 🐛 وبلا ذلك تظهر «لا تسويات بعد» بجوار عدّادٍ يقول ٤٧ حركة:
      // قائمةٌ فارغة تُقرأ «لا شيء» وهي في الحقيقة «لم نستطع القراءة».
      if (body['success'] != true) {
        return (
          items: const <SettlementRecord>[],
          total: 0,
          message: body['message']?.toString() ?? 'تعذّر جلب السجلّ',
        );
      }
      final data = _map(body['data']);
      final list = data['items'];
      final items = list is List
          ? list
              .map((m) => SettlementRecord.fromJson(m))
              .whereType<SettlementRecord>()
              .toList()
          : const <SettlementRecord>[];
      return (items: items, total: _int(data['total']), message: null);
    } on DioException catch (e) {
      _log('settlements (GET)', e);
      return (
        items: const <SettlementRecord>[],
        total: 0,
        message: _message(e, 'تعذّر جلب السجلّ'),
      );
    } catch (e) {
      _log('settlements (GET)', e);
      return (
        items: const <SettlementRecord>[],
        total: 0,
        message: 'تعذّر جلب السجلّ',
      );
    }
  }

  /// GET /api/v2/settlements/:id — مع حصص المنفّذين.
  static Future<({SettlementRecord? data, String? message})> get(int id) async {
    try {
      final r = await ApiClient.dio
          .get<Map<String, dynamic>>('/api/v2/settlements/$id');
      final body = r.data ?? const {};
      // ⚠️ **الرفض يصل ردّاً لا رميةً** — `validateStatus: s < 500`.
      // فـ403 و409 يسقطان هنا لا في `on DioException`، ورسالة الخادم
      // العربيّة الجاهزة تضيع إن لم تُقرأ من الجسم.
      if (body['success'] != true) {
        return (
          data: null,
          message: body['message']?.toString() ?? 'تعذّر جلب التسوية',
        );
      }
      return (data: SettlementRecord.fromJson(body['data']), message: null);
    } on DioException catch (e) {
      _log('settlements/:id', e);
      return (data: null, message: _message(e, 'تعذّر جلب التسوية'));
    } catch (e) {
      _log('settlements/:id', e);
      return (data: null, message: 'تعذّر جلب التسوية');
    }
  }

  /// POST /api/v2/settlements/open — بداية الحساب.
  /// [start]: `now` أو `YYYY-MM-DD` بتوقيت بغداد.
  ///
  /// [companyKey] («كل الشركات»، ٩ نوفمبر — مراجعة 179): شركة الصندوق **صراحةً** — مفتاحها أو null للمفتوحة؛ كتابات التسوية لا
  /// تأخذ وجهةً ممّا يُعرض لحظة الإرسال ([CompanyRoute.explicit]).
  static Future<({bool ok, String? message})> open({
    required String start,
    num openingBalance = 0,
    required String? companyKey,
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/settlements/open',
        data: {'start': start, 'opening_balance': openingBalance},
        options: CompanyRoute.explicit(companyKey),
      );
      final body = r.data ?? const {};
      return (
        ok: body['success'] == true,
        message: body['message']?.toString()
      );
    } on DioException catch (e) {
      _log('settlements/open', e);
      return (ok: false, message: _message(e, 'تعذّر بدء الحساب'));
    } catch (e) {
      _log('settlements/open', e);
      return (ok: false, message: 'تعذّر بدء الحساب');
    }
  }

  /// POST /api/v2/settlements — التسوية.
  ///
  /// رفض `STALE` أو `HEAD_CHANGED` (409) يحمل معاينةً أحدث في [current]:
  /// تغيّرت صرفيةٌ أو سُجّلت تسويةٌ أخرى منذ فتح المعاينة.
  static Future<
      ({
        bool ok,
        SettlementRecord? settlement,
        String? message,
        String? code,
        CurrentAccount? current,
      })> settle({
    required SettlementCut cut,
    required num expected,
    required num received,
    String? note,
    required String idempotencyKey,
    required String? companyKey,
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/settlements',
        data: {
          'cut': cut.toJson(),
          'expected_amount': expected,
          'received_amount': received,
          if (note != null && note.isNotEmpty) 'note': note,
          'idempotency_key': idempotencyKey,
        },
        options: CompanyRoute.explicit(companyKey),
      );
      final body = r.data ?? const {};
      // ⚠️ **الرفض يصل هنا لا في `on DioException`.**
      //
      // 🐛 `validateStatus: s < 500` في `api_client.dart:66` يجعل الـ409
      // **نجاحاً** في نظر Dio، فالفرع أدناه لا يُدخَل إلّا على 5xx أو
      // عطل نقل. وكان هذا المسار يكتب `code: null` حرفيّاً — فمعالجة
      // `STALE` و`HEAD_CHANGED` في `settle_sheet.dart` شيفرةٌ ميّتة،
      // والشيت يبقى على أرقامٍ وحدٍّ بائتين فتُرفض كلّ ضغطةٍ تالية
      // بالرفض نفسه. (والعقد §٣ يقول: «الجسم فيه `current` جديد:
      // حدّث الشيت به واطلب تأكيداً جديداً».)
      //
      // و`current()` و`previewStart()` في هذا الملفّ تقرآن الرمز من
      // الجسم على المسار الحيّ — `settle()` وحدها شذّت.
      if (body['success'] != true) {
        return (
          ok: false,
          settlement: null,
          message: body['message']?.toString() ?? 'تعذّرت التسوية',
          code: body['code']?.toString(),
          current: CurrentAccount.fromJson(body['current']),
        );
      }
      final s = SettlementRecord.fromJson(body['data']);
      return (
        ok: s != null,
        settlement: s,
        message: body['message']?.toString(),
        code: body['code']?.toString(),
        current: null,
      );
    } on DioException catch (e) {
      // احتياطٌ لـ5xx وأعطال النقل وحدها — انظر أعلاه.
      _log('settlements (POST)', e);
      final b = _map(e.response?.data);
      return (
        ok: false,
        settlement: null,
        message: b['message']?.toString() ?? 'تعذّرت التسوية',
        code: b['code']?.toString(),
        current: CurrentAccount.fromJson(b['current']),
      );
    } catch (e) {
      _log('settlements (POST)', e);
      return (
        ok: false,
        settlement: null,
        message: 'تعذّرت التسوية',
        code: null,
        current: null,
      );
    }
  }

  /// POST /api/v2/settlements/:id/void — لآخر سجلٍّ فعّال، وللمدير وحده. [companyKey] كـ[open] (صراحةً).
  static Future<({bool ok, String? message})> voidSettlement(
    int id,
    String reason, {
    required String? companyKey,
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/v2/settlements/$id/void',
        data: {'reason': reason},
        options: CompanyRoute.explicit(companyKey),
      );
      final body = r.data ?? const {};
      return (
        ok: body['success'] == true,
        message: body['message']?.toString()
      );
    } on DioException catch (e) {
      _log('settlements/void', e);
      return (ok: false, message: _message(e, 'تعذّر الإلغاء'));
    } catch (e) {
      _log('settlements/void', e);
      return (ok: false, message: 'تعذّر الإلغاء');
    }
  }

  static String _message(DioException e, String fallback) {
    final b = e.response?.data;
    final m = b is Map ? b['message']?.toString() : null;
    return (m == null || m.isEmpty) ? fallback : m;
  }

  static String? _code(DioException e) {
    final b = e.response?.data;
    return b is Map ? b['code']?.toString() : null;
  }

  static void _log(String endpoint, Object err) {
    if (kReleaseMode) return;
    if (err is DioException) {
      debugPrint(
        '🔴 $endpoint: status=${err.response?.statusCode} body=${err.response?.data}',
      );
    } else {
      debugPrint('🔴 $endpoint: $err');
    }
  }
}
