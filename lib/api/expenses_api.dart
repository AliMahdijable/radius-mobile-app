import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'employee_filter.dart';
import 'api_client.dart';
import 'archive_info.dart';
import 'company_route.dart';

/// ردّ قائمة الصرفيّات ([ExpensesApi.list]) — نوعٌ واحد يسمّيه كلّ مستدعٍ (زاد حقلاً فكسر شاشةً تكتب السجلّ بشكله مرّتين).
/// [ownSalariesSum]/[ownSalariesCount] («رواتب من مالك الخاص»، ١٣ ديسمبر): خارج [rows] و[total] — سطرٌ للعلم.
/// [ownExpensesSum]/[ownExpensesCount] («مصاريف من مالك الخاص»، ١٩ ديسمبر): صرفيّاتٌ عاديّة دفعها المدير من ماله — مثلها.
/// [sources] («من وين انسحبت الفلوس؟»): ما يستطيع اختياره لهذه الشركة — null: خادمٌ أقدم (الخياران يُعرضان والخادم يحكم).
typedef ExpensesList = ({List<ExpenseRow> rows, num total, ArchiveInfo? archive, bool? routedWrites, bool ownOnly, num ownSalariesSum, int ownSalariesCount, num ownExpensesSum, int ownExpensesCount, ExpenseSourceOptions? sources});

/// ردٌّ فارغ (تعذّر أو بلا صرفيّات).
const ExpensesList expensesListEmpty =
    (rows: <ExpenseRow>[], total: 0, archive: null, routedWrites: null, ownOnly: false, ownSalariesSum: 0, ownSalariesCount: 0, ownExpensesSum: 0, ownExpensesCount: 0, sources: null);

/// «من وين انسحبت الفلوس؟» (١٩ ديسمبر ٢٠٢٦ — المالك: «ميخير المدير او الموظف … منين انسحب المصروف»): مصدر الصرفيّة.
///   box  من الصندوق (كما كانت كلّ الصرفيّات) · hand من النقد الذي بيد موظّف (يَنقص ما يسلّمه) · own من مال المدير الخاص (خارج الصندوق
///   والمصاريف والصافي — سطرٌ للعلم).
class ExpenseSource {
  ExpenseSource._();
  static const box = 'box';
  static const hand = 'hand';
  static const own = 'own';
  static String of(Object? v) => v == hand || v == own ? v as String : box;
}

/// ما يستطيع اختياره (source_options من الخادم): «من النقد الذي بيد موظف» و«من مالك الخاص».
class ExpenseSourceOptions {
  const ExpenseSourceOptions({required this.hand, required this.own});
  final bool hand;
  final bool own;

  /// خيارٌ غير «من الصندوق» متاح — وإلّا لا حقل (المفتاح مطفأ: حقلٌ بخيارٍ واحد يُربك).
  bool get any => hand || own;
  static ExpenseSourceOptions? fromJson(Object? raw) =>
      raw is Map ? ExpenseSourceOptions(hand: raw['hand'] == true, own: raw['own'] == true) : null;
}

/// One row from /api/admin/expenses. Backend returns ISO dates; we
/// parse to DateTime so the UI can sort and format consistently.
class ExpenseRow {
  const ExpenseRow({
    required this.id,
    required this.amount,
    required this.expenseDate,
    this.note,
    this.actingEmployeeUsername,
    this.settlementNumber,
    this.recurringName,
    this.recurringPeriod,
    this.payslipNumber,
    this.payslipEmployee,
    this.payslipOwn = false,
    this.paidFrom = ExpenseSource.box,
    this.paidFromEmployeeId,
    this.paidFromEmployeeName,
  });
  final int id;
  final num amount;

  /// 'YYYY-MM-DD' from the backend — kept as a string for round-trip
  /// safety (date-only, no TZ).
  final String expenseDate;
  final String? note;

  /// Set when an employee created the row instead of the admin.
  final String? actingEmployeeUsername;

  /// رقم التسوية التي أقفلت الصرفية (`null` = مفتوحة). المقفلة لا تُعدَّل
  /// ولا تُحذف — الخادم يرفضها بـ409 أيضاً (server/accountSettlements.js).
  final int? settlementNumber;

  bool get isLocked => settlementNumber != null;

  /// «الصرفيات الثابتة»: كتبها قالب (`recurring` من الخادم) — تُعدَّل وتُحذف كأيّ صرفيّة.
  final String? recurringName;
  final String? recurringPeriod;
  bool get isRecurring => recurringName != null;

  /// «حركات الموظف» (١٣ نوفمبر): صرفيّة كشف راتب (`payslip` من الخادم) — رقم الكشف واسم الموظف. لا تُعدَّل ولا تُحذف من
  /// الصرفيات (الخادم يرفضها 409 PAYSLIP_EXPENSE): يُلغى الكشف من حساب الموظف فتُحذف معه.
  final int? payslipNumber;
  final String? payslipEmployee;

  /// صُرف «من مال المدير الخاص» (٢٣ نوفمبر) — مصروفٌ كغيره لا يُحسب على الصندوق.
  final bool payslipOwn;
  bool get isPayslip => payslipNumber != null;

  /// «من وين انسحبت الفلوس؟» (١٩ ديسمبر): [ExpenseSource] — وموظّف النقد واسمه حين hand.
  final String paidFrom;
  final int? paidFromEmployeeId;
  final String? paidFromEmployeeName;

  static ExpenseRow? fromJson(Map<String, dynamic> j) {
    final id = j['id'];
    if (id == null) return null;
    final idInt = id is int ? id : int.tryParse(id.toString());
    if (idInt == null) return null;
    final rawAmount = j['amount'];
    final amount = rawAmount is num
        ? rawAmount
        : num.tryParse(rawAmount?.toString() ?? '') ?? 0;
    // Backend's expense_date is TIMESTAMP — could come as ISO. Keep
    // just the date portion (yyyy-MM-dd) for the UI; full timestamp
    // brings noise we don't display.
    var date = (j['expense_date'] ?? j['expenseDate'] ?? '').toString();
    if (date.length >= 10) date = date.substring(0, 10);
    return ExpenseRow(
      id: idInt,
      amount: amount,
      expenseDate: date,
      note: j['note']?.toString(),
      actingEmployeeUsername:
          (j['acting_employee_full_name'] ?? j['acting_employee_username'])
              ?.toString(),
      settlementNumber: int.tryParse(j['settlement_number']?.toString() ?? ''),
      recurringName: j['recurring'] is Map ? (j['recurring'] as Map)['name']?.toString() : null,
      recurringPeriod: j['recurring'] is Map ? (j['recurring'] as Map)['period']?.toString() : null,
      payslipNumber: j['payslip'] is Map ? int.tryParse('${(j['payslip'] as Map)['number'] ?? ''}') : null,
      payslipEmployee: j['payslip'] is Map ? (j['payslip'] as Map)['employee_name']?.toString() : null,
      payslipOwn: j['payslip'] is Map && (j['payslip'] as Map)['source'] == 'own',
      paidFrom: ExpenseSource.of(j['paid_from']),
      paidFromEmployeeId: int.tryParse(j['paid_from_employee_id']?.toString() ?? ''),
      paidFromEmployeeName: j['paid_from_employee_name']?.toString(),
    );
  }
}

/// Admin expenses API — مطلب 2026-06-10 (FAB → 'إضافة صرفية').
/// Backend wraps the admin_expenses table at /api/admin/expenses.
class ExpensesApi {
  ExpensesApi._();

  /// GET /api/admin/expenses — list expenses for the caller admin.
  /// Optional `from`/`to` ISO date strings (YYYY-MM-DD) filter the
  /// window. Returns the rows AND the SUM(amount) for the window so
  /// the screen can show a running total without a separate request.
  ///
  /// ما غطّته تسويةٌ فعّالة مخفيٌّ **افتراضيّاً** من الخادم،
  /// و[includeArchived] تُرجعه. ووصف الأرشيف في `archive` على **جذر**
  /// الجسم بجوار `expenses` و`total`، لا تحت `data`
  /// (`docs/settlements-prompt.md` §٤).
  /// [ownOnly] («صلاحيّات المصروفات»، ١١ ديسمبر): موظّفٌ بالإضافة وحدها — القائمة ما أضافه هو (own_only من الخادم).
  static Future<ExpensesList> list({
    String? from,
    String? to,
    int limit = 500,
    bool includeArchived = false,
    int? employeeId,
    List<int>? employeeIds,
  }) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(
        '/api/admin/expenses',
        queryParameters: {
          if (from != null && from.isNotEmpty) 'from': from,
          if (to != null && to.isNotEmpty) 'to': to,
          'limit': limit,
          if (includeArchived) 'include_archived': 1,
          // صرفيّات موظّفٍ واحد (كصفحة الصرفيّات بالموقع) — سجلّ الحركات بفلتر الموظّف
          ...employeeQuery([if (employeeId != null) employeeId, ...?employeeIds]),
        },
      );
      final body = r.data ?? const {};
      if (body['success'] != true) {
        return expensesListEmpty;
      }
      // اثنان فأكثر بلا علامة الخادم ⇒ لا صرفيّات غير مفلترة (السجلّ نفسه يقول «لا يدعم بعد»)
      // ما أضافه هو وحده (own_only): لا فلتر «موظّف» يُطبَّق فلا صدى له — القائمة صحيحة كما هي
      if (body['own_only'] != true && !employeeFilterHonored([if (employeeId != null) employeeId, ...?employeeIds], body)) {
        return expensesListEmpty;
      }
      // «كل الشركات» (٨ نوفمبر): الطلب الموجَّه وحده يحمل routed_writes (expenses_routed) — null عاديّاً.
      final rw = body['routed_writes'] is bool ? body['routed_writes'] as bool : null;
      final list = body['expenses'];
      final own = body['own_only'] == true;
      final sources = ExpenseSourceOptions.fromJson(body['source_options']);
      if (list is! List) return (rows: const <ExpenseRow>[], total: 0, archive: null, routedWrites: rw, ownOnly: own, ownSalariesSum: 0, ownSalariesCount: 0, ownExpensesSum: 0, ownExpensesCount: 0, sources: sources);
      final rows = list
          .whereType<Map>()
          .map((m) => ExpenseRow.fromJson(Map<String, dynamic>.from(m)))
          .whereType<ExpenseRow>()
          .toList();
      final rawTotal = body['total'];
      final total = rawTotal is num
          ? rawTotal
          : num.tryParse(rawTotal?.toString() ?? '') ?? 0;
      // «رواتب من مالك الخاص» (١٣ ديسمبر): صافي كشوفٍ دفعها المدير من ماله — خارج القائمة والإجمالي (الخادم أخرجها)، سطرٌ للعلم
      final ownSum = body['salaries_own_sum'];
      final ownCount = body['salaries_own_count'];
      // «مصاريف من مالك الخاص» (١٩ ديسمبر): صرفيّاتٌ عاديّة من مال المدير الخاص — خارج القائمة والإجمالي، سطرٌ للعلم
      final ownExp = body['expenses_own_sum'];
      final ownExpN = body['expenses_own_count'];
      return (
        rows: rows,
        total: total,
        archive: ArchiveInfo.fromJson(body['archive']),
        routedWrites: rw,
        ownOnly: own,
        ownSalariesSum: ownSum is num ? ownSum : num.tryParse(ownSum?.toString() ?? '') ?? 0,
        ownSalariesCount: ownCount is num ? ownCount.toInt() : int.tryParse(ownCount?.toString() ?? '') ?? 0,
        ownExpensesSum: ownExp is num ? ownExp : num.tryParse(ownExp?.toString() ?? '') ?? 0,
        ownExpensesCount: ownExpN is num ? ownExpN.toInt() : int.tryParse(ownExpN?.toString() ?? '') ?? 0,
        sources: sources,
      );
    } on DioException catch (e) {
      _log('admin/expenses (GET)', e);
      return expensesListEmpty;
    } catch (e) {
      _log('admin/expenses (GET)', e);
      return expensesListEmpty;
    }
  }

  /// PUT /api/admin/expenses/:id — edit an existing row.
  ///
  /// [companyKey] («كل الشركات»، ٩ نوفمبر — مراجعة 179): شركة الصرفيّة **صراحةً** — مفتاحها، أو null للمفتوحة. مالٌ في شركةٍ
  /// بعينها: لا يأخذ وجهةً ممّا يُعرض لحظة الإرسال ([CompanyRoute.explicit])، فيلتقطه الشيت لحظة فتحه.
  static Future<({bool ok, String? message})> update({
    required int id,
    required num amount,
    String? note,
    String? expenseDate,
    required String? companyKey,
    String? paidFrom,
    int? paidFromEmployeeId,
  }) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>(
        '/api/admin/expenses/$id',
        data: {
          'amount': amount,
          'note': note,
          'expenseDate': expenseDate,
          // «من وين انسحبت الفلوس؟»: غيابه ⇒ يبقى مصدرها (خادمٌ أقدم يتجاهله)
          if (paidFrom != null) 'paid_from': paidFrom,
          if (paidFrom == ExpenseSource.hand && paidFromEmployeeId != null) 'paid_from_employee_id': paidFromEmployeeId,
        },
        options: CompanyRoute.explicit(companyKey),
      );
      final body = r.data ?? const {};
      return (
        ok: body['success'] == true,
        message: body['message']?.toString()
      );
    } on DioException catch (e) {
      _log('admin/expenses (PUT)', e);
      final body = e.response?.data;
      final msg = body is Map ? body['message']?.toString() : null;
      return (ok: false, message: msg ?? 'تعذّر التعديل');
    } catch (e) {
      _log('admin/expenses (PUT)', e);
      return (ok: false, message: 'تعذّر التعديل');
    }
  }

  /// DELETE /api/admin/expenses/:id — [companyKey] كـ[update] (صراحةً، null = المفتوحة).
  static Future<({bool ok, String? message})> delete(int id, {required String? companyKey}) async {
    try {
      final r = await ApiClient.dio.delete<Map<String, dynamic>>(
        '/api/admin/expenses/$id',
        options: CompanyRoute.explicit(companyKey),
      );
      final body = r.data ?? const {};
      return (
        ok: body['success'] == true,
        message: body['message']?.toString()
      );
    } on DioException catch (e) {
      _log('admin/expenses (DELETE)', e);
      final body = e.response?.data;
      final msg = body is Map ? body['message']?.toString() : null;
      return (ok: false, message: msg ?? 'تعذّر الحذف');
    } catch (e) {
      _log('admin/expenses (DELETE)', e);
      return (ok: false, message: 'تعذّر الحذف');
    }
  }

  /// POST /api/admin/expenses — create a new expense row for the
  /// logged-in admin. expenseDate accepts 'YYYY-MM-DD' or null (the
  /// backend defaults to today's date in Baghdad time).
  ///
  /// [companyKey] كـ[update] (صراحةً، null = المفتوحة).
  static Future<({bool ok, String? message, int? id})> create({
    required num amount,
    String? note,
    String? expenseDate,
    required String? companyKey,
    String? paidFrom,
    int? paidFromEmployeeId,
  }) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>(
        '/api/admin/expenses',
        data: {
          'amount': amount,
          if (note != null && note.isNotEmpty) 'note': note,
          if (expenseDate != null && expenseDate.isNotEmpty)
            'expenseDate': expenseDate,
          // «من وين انسحبت الفلوس؟» (١٩ ديسمبر): الصندوق لا يُرسل (كما كان حرفاً)
          if (paidFrom != null && paidFrom != ExpenseSource.box) 'paid_from': paidFrom,
          if (paidFrom == ExpenseSource.hand && paidFromEmployeeId != null) 'paid_from_employee_id': paidFromEmployeeId,
        },
        options: CompanyRoute.explicit(companyKey),
      );
      final body = r.data ?? const {};
      final ok = body['success'] == true;
      final rawId = body['id'];
      final id = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
      return (ok: ok, message: body['message']?.toString(), id: id);
    } on DioException catch (e) {
      _log('admin/expenses (POST)', e);
      final body = e.response?.data;
      final msg = body is Map ? body['message']?.toString() : null;
      return (
        ok: false,
        message: msg ?? 'تعذّر إضافة المصروف',
        id: null,
      );
    } catch (e) {
      _log('admin/expenses (POST)', e);
      return (ok: false, message: 'تعذّر إضافة المصروف', id: null);
    }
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
