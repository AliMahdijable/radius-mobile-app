import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../services/auth_storage.dart';
import 'api_client.dart';
import 'company_route.dart';

/// «وصولات المدراء» (١٦ ديسمبر ٢٠٢٦ — المالك: «عمليات الشحن والإيداع والسحب والتسديد والديون الأخرى بالمدراء… خلينا في الزر إنه
/// يطبع وصل… وأريد أرشف الوصولات مال المدراء، مثلا واحد ما طبع حين يقدر يطبع هاي الحركة»).
///
/// الخادم `server/managerReceipts.js`:
///   GET  /api/printed-receipts/manager-archive   عمليّات المدراء ووصولها (?probe=1 ⇒ available + can_view)
///   POST /api/printed-receipts/manager-issue     { source, ref_id } ⇒ وصلٌ برقمٍ من عدّاد الصفحة (تسلسل وصولات المشتركين نفسه)،
///                                                أو القائم «نسخة»
///   POST /api/printed-receipts/manager-reprint   { id } ⇒ «نسخة» تُعدّ
/// ردّ كلّ عمليّة مدير ناجحة يحمل `receipt_ref {source, ref_id}` ⇒ خانة «طباعة وصل» في نوافذ المدراء. المحتوى من سطر العمليّة بالخادم
/// لا من هنا. الويب يقرأ الشكل نفسه في `client-v2/src/lib/manager-receipts.ts`.
///
/// الشركة المفتوحة وحدها ([CompanyRoute.explicit] null): عمليّات المدراء لا تُنفَّذ من «كل الشركات».

num? _num(Object? v) {
  if (v == null || v is bool) return null;
  if (v is num) return v.isFinite ? v : null;
  return num.tryParse(v.toString());
}

int? _int(Object? v) {
  final n = _num(v);
  return n == null || n != n.roundToDouble() ? null : n.toInt();
}

String? _str(Object? v) {
  final s = v?.toString().trim();
  return s == null || s.isEmpty ? null : s;
}

Map<String, dynamic> _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : const <String, dynamic>{};

DateTime? _time(Object? ms) {
  final n = _int(ms);
  return n == null || n <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(n, isUtc: true);
}

/// مصدر العمليّة كما يسمّيه الخادم.
const managerReceiptSources = <String>{'mbm', 'el', 'mdebt', 'mdpay'};

/// رقم عمليّة مدير لوصلها: الساس (mbm)، شحن ايرث لنك (el)، «دين آخر» (mdebt)، تسديده (mdpay).
@immutable
class ManagerReceiptRef {
  const ManagerReceiptRef(this.source, this.refId);

  final String source;
  final int refId;

  /// من ردّ الخادم — خادمٌ أقدم بلا الحقل أو ردٌّ تالف ⇒ null (فلا طباعة ولا خطأ).
  static ManagerReceiptRef? fromJson(Object? v) {
    final m = _map(v);
    final src = _str(m['source']);
    final id = _int(m['ref_id']);
    if (src == null || !managerReceiptSources.contains(src) || id == null || id <= 0) return null;
    return ManagerReceiptRef(src, id);
  }

  Map<String, dynamic> toJson() => {'source': source, 'ref_id': refId};

  @override
  bool operator ==(Object other) => other is ManagerReceiptRef && other.source == source && other.refId == refId;

  @override
  int get hashCode => Object.hash(source, refId);

  @override
  String toString() => '$source:$refId';
}

/// مجموعات التصفية كما يقبلها الخادم (`type=`).
enum ManagerReceiptType {
  deposit('deposit', 'إيداع وشحن'),
  withdraw('withdraw', 'سحب'),
  points('points', 'نقاط'),
  payDebt('pay_debt', 'تسديد دين'),
  otherDebt('other_debt', 'ديون أخرى');

  const ManagerReceiptType(this.wire, this.label);
  final String wire;
  final String label;
}

enum ManagerReceiptState {
  all('all'),
  printed('printed'),
  unprinted('unprinted');

  const ManagerReceiptState(this.wire);
  final String wire;
}

/// صفّ القائمة: عمليّة مدير ووصلها إن طُبع.
@immutable
class ManagerArchiveItem {
  const ManagerArchiveItem({
    required this.source,
    required this.refId,
    required this.kind,
    required this.kindLabel,
    required this.managerId,
    required this.managerName,
    required this.amount,
    required this.points,
    required this.note,
    required this.at,
    required this.by,
    required this.voided,
    required this.printable,
    required this.receiptId,
    required this.receiptNo,
    required this.printedAt,
    required this.reprints,
  });

  final String source;
  final int refId;
  final String kind;
  final String kindLabel;
  final String managerId;
  final String? managerName;
  final num amount;

  /// النقاط بالنقاط لا بالدينار.
  final bool points;
  final String? note;
  final DateTime? at;

  /// الموظّف الذي نفّذها — المدير نفسه لا يُكتب.
  final String? by;
  final bool voided;
  final bool printable;
  final int? receiptId;
  final int? receiptNo;
  final DateTime? printedAt;
  final int reprints;

  String get key => '$source:$refId';
  bool get printed => receiptId != null;
  ManagerReceiptRef get ref => ManagerReceiptRef(source, refId);

  /// سبب منع الطباعة، أو null إن كان يُطبع.
  String? get blockedReason {
    if (voided) return 'أُلغيت هذه العمليّة — لا وصل لها';
    if (!printable) return 'لا مبلغ مسجَّلاً لهذه العمليّة';
    return null;
  }

  static ManagerArchiveItem? fromJson(Object? v) {
    final m = _map(v);
    final src = _str(m['source']);
    final id = _int(m['ref_id']);
    if (src == null || !managerReceiptSources.contains(src) || id == null) return null;
    final mgr = _map(m['manager']);
    final rc = m['receipt'] is Map ? _map(m['receipt']) : null;
    return ManagerArchiveItem(
      source: src,
      refId: id,
      kind: _str(m['kind']) ?? '',
      kindLabel: _str(m['kind_label']) ?? '',
      managerId: _str(mgr['id']) ?? '',
      managerName: _str(mgr['username']),
      amount: _num(m['amount']) ?? 0,
      points: _str(m['unit']) == 'points',
      note: _str(m['note']),
      at: _time(m['at']),
      by: _str(m['by']),
      voided: m['voided'] == true,
      printable: m['printable'] == true,
      receiptId: rc == null ? null : _int(rc['id']),
      receiptNo: rc == null ? null : _int(rc['receipt_no']),
      printedAt: rc == null ? null : _time(rc['printed_at']),
      reprints: rc == null ? 0 : (_int(rc['reprint_count']) ?? 0),
    );
  }
}

@immutable
class ManagerArchivePage {
  const ManagerArchivePage({required this.available, required this.items, required this.next, required this.ownOnly});

  final bool available;
  final List<ManagerArchiveItem> items;
  final String? next;

  /// الموظّف بلا «التقارير الماليّة» يرى عمليّاته وحدها.
  final bool ownOnly;
}

/// فائدة الشحنة كما سُجّلت (على وصل شحنتها).
@immutable
class ManagerReceiptFee {
  const ManagerReceiptFee({required this.amount, required this.cash, required this.percent, required this.value, required this.recorded});

  final num amount;
  final bool cash;
  final bool percent;
  final num value;
  final bool recorded;
}

/// الوصل كما يُطبع — محتواه من سطر العمليّة بالخادم وقت إصداره أوّل مرّة.
@immutable
class ManagerPrintable {
  const ManagerPrintable({
    required this.id,
    required this.receiptNo,
    required this.source,
    required this.refId,
    required this.kind,
    required this.title,
    required this.label,
    required this.managerName,
    required this.managerId,
    required this.amount,
    required this.points,
    required this.note,
    required this.payLoan,
    required this.fee,
    required this.debtReason,
    required this.debtTotal,
    required this.debtRemaining,
    required this.by,
    required this.operationAt,
    required this.printedBy,
    required this.reprints,
    required this.copy,
  });

  final int id;
  final int? receiptNo;
  final String source;
  final int refId;
  final String kind;
  final String title;
  final String label;
  final String? managerName;
  final String managerId;
  final num amount;
  final bool points;
  final String? note;

  /// طريقة الدفع: null لا تُطبع، true آجل، false نقداً.
  final bool? payLoan;
  final ManagerReceiptFee? fee;
  final String? debtReason;
  final num? debtTotal;

  /// المتبقّي بعد هذا التسديد (تسديد «ديون أخرى» وحده).
  final num? debtRemaining;
  final String? by;
  final DateTime? operationAt;
  final String? printedBy;
  final int reprints;

  /// إعادة طباعة ⇒ «نسخة».
  final bool copy;

  static ManagerPrintable? fromJson(Object? v) {
    final m = _map(v);
    final id = _int(m['id']);
    final src = _str(m['source']);
    if (id == null || src == null) return null;
    final mgr = _map(m['manager']);
    final feeM = m['fee'] is Map ? _map(m['fee']) : null;
    final debt = m['debt'] is Map ? _map(m['debt']) : null;
    final pay = _str(m['pay_type']);
    final feeAmount = feeM == null ? null : _num(feeM['amount']);
    return ManagerPrintable(
      id: id,
      receiptNo: _int(m['receipt_no']),
      source: src,
      refId: _int(m['ref_id']) ?? 0,
      kind: _str(m['kind']) ?? '',
      title: _str(m['title']) ?? 'وصل',
      label: _str(m['label']) ?? '',
      managerName: _str(mgr['username']),
      managerId: _str(mgr['id']) ?? '',
      amount: _num(m['amount']) ?? 0,
      points: _str(m['unit']) == 'points',
      note: _str(m['note']),
      payLoan: pay == 'loan' ? true : (pay == 'cash' ? false : null),
      fee: feeM == null || feeAmount == null || feeAmount <= 0
          ? null
          : ManagerReceiptFee(
              amount: feeAmount,
              cash: _str(feeM['collect']) == 'cash',
              percent: _str(feeM['kind']) == 'percent',
              value: _num(feeM['value']) ?? 0,
              recorded: feeM['recorded'] == true,
            ),
      debtReason: debt == null ? null : _str(debt['reason']),
      debtTotal: debt == null ? null : _num(debt['total']),
      debtRemaining: debt == null ? null : _num(debt['remaining']),
      by: _str(m['by']),
      operationAt: _time(m['operation_at']),
      printedBy: _str(m['printed_by']),
      reprints: _int(m['reprint_count']) ?? 0,
      copy: m['copy'] == true,
    );
  }
}

/// نتيجة الإصدار أو الإعادة: [receipt] حين نجح؛ وإلّا [message] بكلمات الخادم.
typedef ManagerPrintReply = ({ManagerPrintable? receipt, bool existing, String? message, String? code});

class ManagerReceiptsApi {
  ManagerReceiptsApi._();

  static const _base = '/api/printed-receipts';
  static const pageSize = 40;

  static void _log(String where, Object e) {
    if (kDebugMode) debugPrint('[ManagerReceiptsApi] $where: $e');
  }

  /// تبويب «المدراء» في الأرشيف: `available` (مفتاح الأرشيف للصفحة) و`canView` (المدير، أو موظّفٌ بصلاحيّة مدراء/«ديون أخرى»).
  /// null = تعذّر الوصول (لا شيء يظهر بلا تأكيد)؛ خادمٌ أقدم بلا المسار ⇒ (false, false).
  static Future<({bool available, bool canView})?> probe() async {
    String? token;
    try {
      token = await AuthStorage.readToken();
    } catch (_) {
      token = null;
    }
    if (token == null || token.isEmpty) return null;
    try {
      final r = await ApiClient.dio.get<Object?>(
        '$_base/manager-archive',
        queryParameters: const {'probe': '1'},
        options: CompanyRoute.explicit(null),
      );
      final code = r.statusCode ?? 0;
      final body = _map(r.data);
      if (code == 400 || code == 403 || code == 404) return (available: false, canView: false);
      if (code >= 400 || body['success'] != true) return null;
      return (available: body['available'] == true, canView: body['can_view'] == true);
    } catch (e) {
      _log('probe', e);
      return null;
    }
  }

  /// يوم بغداد «YYYY-MM-DD» لـ[t].
  @visibleForTesting
  static String baghdadDay(DateTime t) {
    final b = t.toUtc().add(const Duration(hours: 3));
    String two(int v) => v.toString().padLeft(2, '0');
    return '${b.year}-${two(b.month)}-${two(b.day)}';
  }

  static const _arabicDigits = '٠١٢٣٤٥٦٧٨٩';

  /// معاملات القائمة: المدّة أيّامٌ بتوقيت بغداد حتى اليوم؛ البحث أرقامٌ وحدها ⇒ رقم الوصل، وغيره ⇒ اسم المدير.
  @visibleForTesting
  static Map<String, dynamic> params({
    String query = '',
    ManagerReceiptType? type,
    ManagerReceiptState state = ManagerReceiptState.all,
    int spanDays = 30,
    String? cursor,
    required DateTime now,
  }) {
    final q = query.trim().split('').map((c) {
      final i = _arabicDigits.indexOf(c);
      return i >= 0 ? '$i' : c;
    }).join();
    final digits = q.replaceAll(RegExp(r'\s+'), '');
    final days = spanDays.clamp(1, 400);
    return {
      'limit': pageSize,
      'to': baghdadDay(now),
      'from': baghdadDay(now.subtract(Duration(days: days - 1))),
      if (q.isNotEmpty && RegExp(r'^\d{1,9}$').hasMatch(digits)) 'no': '${int.parse(digits)}',
      if (q.isNotEmpty && !RegExp(r'^\d{1,9}$').hasMatch(digits)) 'manager': q.length > 64 ? q.substring(0, 64) : q,
      if (type != null) 'type': type.wire,
      if (state != ManagerReceiptState.all) 'state': state.wire,
      if (cursor != null) 'cursor': cursor,
    };
  }

  static Future<({ManagerArchivePage? page, String? error})> page({
    String query = '',
    ManagerReceiptType? type,
    ManagerReceiptState state = ManagerReceiptState.all,
    int spanDays = 30,
    String? cursor,
    DateTime? now,
  }) async {
    try {
      final r = await ApiClient.dio.get<Object?>(
        '$_base/manager-archive',
        queryParameters: params(query: query, type: type, state: state, spanDays: spanDays, cursor: cursor, now: now ?? DateTime.now()),
        options: CompanyRoute.explicit(null),
      );
      final body = _map(r.data);
      if ((r.statusCode ?? 0) >= 400 || body['success'] != true) {
        return (page: null, error: _str(body['message']) ?? 'تعذّر تحميل وصولات المدراء الآن');
      }
      final rows = body['data'] is List ? body['data'] as List : const [];
      return (
        page: ManagerArchivePage(
          available: body['available'] == true,
          items: [
            for (final x in rows)
              if (ManagerArchiveItem.fromJson(x) case final ManagerArchiveItem it) it,
          ],
          next: _str(body['next']),
          ownOnly: body['own_only'] == true,
        ),
        error: null,
      );
    } catch (e) {
      _log('page', e);
      return (page: null, error: 'تعذّر تحميل وصولات المدراء الآن');
    }
  }

  /// وصلٌ لعمليّة (أو القائم «نسخة»).
  static Future<ManagerPrintReply> issue(ManagerReceiptRef ref) =>
      _post('manager-issue', ref.toJson(), 'تعذّر إصدار الوصل الآن — اطبعه لاحقاً من «أرشيف الوصولات»');

  /// إعادة طباعة وصلٍ مؤرشف — تُعدّ في الخادم.
  static Future<ManagerPrintReply> reprint(int receiptId) =>
      _post('manager-reprint', {'id': receiptId}, 'تعذّرت إعادة الطباعة الآن — أعد المحاولة');

  static Future<ManagerPrintReply> _post(String name, Map<String, dynamic> data, String fallback) async {
    try {
      final r = await ApiClient.dio.post<Object?>('$_base/$name', data: data, options: CompanyRoute.explicit(null));
      final body = _map(r.data);
      final receipt = body['success'] == true ? ManagerPrintable.fromJson(body['receipt']) : null;
      if (receipt == null) {
        return (receipt: null, existing: false, message: _str(body['message']) ?? fallback, code: _str(body['code']));
      }
      return (receipt: receipt, existing: body['existing'] == true, message: null, code: null);
    } on DioException catch (e) {
      _log(name, e);
      return (receipt: null, existing: false, message: fallback, code: null);
    } catch (e) {
      _log(name, e);
      return (receipt: null, existing: false, message: fallback, code: null);
    }
  }
}
