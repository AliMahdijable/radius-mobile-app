import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../core/util/ar_date.dart';
import '../core/util/format.dart';
import '../core/util/server_time.dart';
import 'api_client.dart';
import 'company_route.dart';

/// «الحوالات» (٢٣ نوفمبر — الخادم server/transferPay.js `abd6761`، الموقع `1f51a9a`): نداءات الخادم.
///
/// - `GET /api/v2/transfer-pay` ⇒ `{available, methods, names}` — هل تُعرض «استلمته» لهذه الصفحة (المفتاح `transfer_pay`،
///   ساس فور وحده الآن) وأسماء «أخرى» المستعملة.
/// - `GET /api/v2/transfer-pots` ⇒ `{available, pots, total, withdrawals, can_withdraw}` — رصيد كلّ طريقة وآخر السحوبات.
/// - `POST /api/v2/transfer-pots/withdraw` `{paid_via, paid_via_name?, amount, note?, client_ref}` — «سحب للصندوق»؛ المفتاح
///   نفسه ⇒ السحب نفسه (`duplicate`) فالإعادة لا تسحب مرّتين.
/// - `POST /api/v2/transfer-pots/withdrawals/:id/void` `{reason?}` — إلغاء سحب (مرّةً واحدة).
/// - `GET /api/v2/transfer-pots/covers?ids=` (٢٩ نوفمبر) — «لمن السحب»: الحوالات التي غطّاها كلّ سحب ([TransferPayApi.covers]).
///
/// السحب وإلغاؤه والكشوف للشركة المفتوحة ([CompanyRoute.runOpen]). القراءتان الأوليان ([TransferPayApi.info]، [TransferPayApi.pots])
/// تقبلان مفتاح شركةٍ معروضة في «كل الشركات» (١١ ديسمبر): خادمها يجيب عنها هي، و`routed_writes` في الأولى إعلانُه أنّ «استلمته»
/// تُقبل لها من هنا (المفتاح `transfer_routed`).
class TransferPotData {
  const TransferPotData({
    required this.key,
    required this.via,
    required this.name,
    required this.label,
    required this.received,
    required this.withdrawn,
    required this.balance,
    required this.count,
  });

  /// zaincash | master | other:<الاسم>
  final String key;

  /// zaincash | master | other
  final String via;
  final String? name;
  final String label;
  final num received;
  final num withdrawn;

  /// الباقي الآن = ما وصل − ما سُحب.
  final num balance;
  final int count;

  static TransferPotData? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final via = raw['via']?.toString() ?? '';
    if (via != 'zaincash' && via != 'master' && via != 'other') return null;
    final name = raw['name']?.toString();
    return TransferPotData(
      key: raw['key']?.toString() ?? via,
      via: via,
      name: (name ?? '').trim().isEmpty ? null : name!.trim(),
      label: raw['label']?.toString() ?? via,
      received: _num(raw['received']),
      withdrawn: _num(raw['withdrawn']),
      balance: _num(raw['balance']),
      count: _num(raw['count']).toInt(),
    );
  }
}

class TransferWithdrawalData {
  const TransferWithdrawalData({
    required this.id,
    required this.via,
    required this.name,
    required this.label,
    required this.amount,
    required this.isVoidRow,
    required this.voided,
    required this.note,
    required this.createdAt,
  });

  final int id;
  final String via;
  final String? name;
  final String label;

  /// موجبٌ للسحب، سالبٌ لسطر الإلغاء.
  final num amount;

  /// سطر إلغاء (`kind == 'withdraw_void'`).
  final bool isVoidRow;

  /// سحبٌ أُلغي (له سطر إلغاء).
  final bool voided;
  final String? note;
  final DateTime? createdAt;

  static TransferWithdrawalData? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = _num(raw['id']).toInt();
    if (id <= 0) return null;
    final name = raw['name']?.toString();
    final note = raw['note']?.toString();
    return TransferWithdrawalData(
      id: id,
      via: raw['via']?.toString() ?? '',
      name: (name ?? '').trim().isEmpty ? null : name!.trim(),
      label: raw['label']?.toString() ?? '',
      amount: _num(raw['amount']),
      isVoidRow: raw['kind']?.toString() == 'withdraw_void',
      voided: raw['voided'] == true,
      note: (note ?? '').trim().isEmpty ? null : note!.trim(),
      createdAt: _time(raw['created_at']),
    );
  }
}

class TransferPotsData {
  const TransferPotsData({required this.available, required this.pots, required this.total, required this.withdrawals, required this.canWithdraw});

  final bool available;
  final List<TransferPotData> pots;
  final num total;
  final List<TransferWithdrawalData> withdrawals;

  /// السحب وإلغاؤه للمدير وحده (المالك: «الى ان المدير يسحبها»).
  final bool canWithdraw;

  /// لا مفتاح ولا رصيد ولا سحوبات ⇒ لا بطاقة (الشاشة كما كانت).
  bool get hidden => !available && pots.isEmpty && withdrawals.isEmpty;

  static TransferPotsData fromJson(Map<String, dynamic> d) => TransferPotsData(
        available: d['available'] == true,
        pots: [
          for (final p in (d['pots'] is List ? d['pots'] as List : const []))
            if (TransferPotData.fromJson(p) case final v?) v,
        ],
        total: _num(d['total']),
        withdrawals: [
          for (final w in (d['withdrawals'] is List ? d['withdrawals'] as List : const []))
            if (TransferWithdrawalData.fromJson(w) case final v?) v,
        ],
        canWithdraw: d['can_withdraw'] == true,
      );
}

/// نتيجة سحبٍ أو إلغاء: [unknown] = لم يصل ردٌّ (أو قال الخادم إنّه لم يتأكّد) — قد يكون نُفّذ، فلا «فشل» ولا «نجاح».
typedef TransferWriteResult = ({bool ok, bool duplicate, bool unknown, String? code, String? message});

abstract final class TransferPayApi {
  /// هل تُعرض «استلمته» + أسماء «أخرى». null = تعذّرت القراءة (يبقى ما كان). [companyKey]: شركةٌ معروضة غير المفتوحة — الطلب لها
  /// بمفتاحها صراحةً، و[routedWrites] إعلان خادمها (غائبٌ عند خادمٍ أقدم وعن الطلب العاديّ).
  static Future<({bool available, List<String> names, bool? routedWrites})?> info({String? companyKey}) async {
    // مفتاحٌ غير صالح يسقطه الموجّه بصمت ⇒ يذهب الطلب للمفتوحة: لا يُرسل
    if (companyKey != null && !CompanyRoute.keyRe.hasMatch(companyKey)) return null;
    try {
      final r = companyKey == null
          ? await CompanyRoute.runOpen(() => ApiClient.dio.get<Map<String, dynamic>>('/api/v2/transfer-pay'))
          : await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/transfer-pay', options: CompanyRoute.explicit(companyKey));
      final d = r.data?['data'];
      if (d is! Map) return null;
      final names = <String>[
        for (final n in (d['names'] is List ? d['names'] as List : const []))
          if (n is String && n.trim().isNotEmpty) n.trim(),
      ];
      return (
        available: d['available'] == true,
        names: names.take(8).toList(),
        routedWrites: d['routed_writes'] is bool ? d['routed_writes'] as bool : null,
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[transfer-pay] info: $e');
      return null;
    }
  }

  /// رصيد كلّ طريقة وآخر السحوبات (صلاحيّة settlements.view). null = تعذّرت القراءة. [limit]: عدد السحوبات (الخادم 30
  /// افتراضاً، حتى 200) — للتقرير الماليّ وحده («لمن السحب»). [companyKey]: «تسوية الحساب» لشركةٍ معروضة غير المفتوحة — رصيدها
  /// للعرض (السحب وإلغاؤه والكشوف من صفحتها).
  static Future<TransferPotsData?> pots({int? limit, String? companyKey}) async {
    if (companyKey != null && !CompanyRoute.keyRe.hasMatch(companyKey)) return null;
    try {
      final q = limit == null ? null : <String, dynamic>{'limit': limit};
      final r = companyKey == null
          ? await CompanyRoute.runOpen(() => ApiClient.dio.get<Map<String, dynamic>>('/api/v2/transfer-pots', queryParameters: q))
          : await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/transfer-pots', queryParameters: q, options: CompanyRoute.explicit(companyKey));
      final d = r.data?['data'];
      if (d is! Map) return null;
      return TransferPotsData.fromJson(Map<String, dynamic>.from(d));
    } catch (e) {
      if (kDebugMode) debugPrint('[transfer-pay] pots: $e');
      return null;
    }
  }

  /// مفتاح الطلب: نفسه لكلّ إعادةٍ من الشيت نفسه ⇒ الخادم يردّ السحب نفسه ولا يسحب مرّتين.
  static String newClientRef() {
    final r = Random.secure();
    return 'tw${List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
  }

  /// «سحب للصندوق» من رصيد [via] (+ [name] لـ«أخرى»).
  static Future<TransferWriteResult> withdraw({
    required String via,
    String? name,
    required num amount,
    String? note,
    required String clientRef,
  }) =>
      _write('/api/v2/transfer-pots/withdraw', {
        'paid_via': via,
        if (via == 'other') 'paid_via_name': name ?? '',
        'amount': amount,
        'client_ref': clientRef,
        if ((note ?? '').trim().isNotEmpty) 'note': note!.trim(),
      });

  /// إلغاء سحب [id] (مرّةً واحدة): يرجع المبلغ لرصيد طريقته ويخرج من الصندوق.
  static Future<TransferWriteResult> voidWithdrawal(int id, {String? reason}) =>
      _write('/api/v2/transfer-pots/withdrawals/$id/void', {
        if ((reason ?? '').trim().isNotEmpty) 'reason': reason!.trim(),
      });

  /// «لم تُسحب / سُحبت» لسطور حوالة (٢٦ نوفمبر — GET /api/v2/transfer-pots/rows، صلاحيّة «تسوية الحساب»): رقم السطر (activity_logs)
  /// ⇒ حاله. null حين تعذّر (لا صلاحيّة، خادمٌ أقدم، انقطاع) ⇒ لا كلمة على السطور (لا «لم تُسحب» كاذبة). للصفحة المفتوحة وحدها.
  /// [key] شركة السطور في «كل الشركات» (١٩ ديسمبر — المالك: «لازم يتعمم بكل الشركات»؛ الخادم transfer-pots-rows موجَّهاً) — صريحٌ بها؛
  /// وبلا مفتاح ⇒ المفتوحة صراحةً كما كان.
  static Future<Map<int, TwRowStatus>?> rowStatus(Iterable<int> ids, {String? key}) async {
    final list = ids.where((x) => x > 0).toSet().toList()..sort();
    if (list.isEmpty) return const {};
    final out = <int, TwRowStatus>{};
    try {
      for (var i = 0; i < list.length; i += 200) {
        final chunk = list.skip(i).take(200).join(',');
        Future<Response<Map<String, dynamic>>> get() =>
            ApiClient.dio.get<Map<String, dynamic>>('/api/v2/transfer-pots/rows', queryParameters: {'ids': chunk});
        final r = await (key == null ? CompanyRoute.runOpen(get) : CompanyRoute.run(key, get));
        final b = r.data;
        final d = b?['data'];
        if (b == null || b['success'] != true || d is! Map) return null;
        final rows = d['rows'];
        if (rows is! Map) return null;
        for (final e in rows.entries) {
          final id = int.tryParse('${e.key}');
          final st = TwRowStatus.fromJson(e.value);
          if (id != null && st != null) out[id] = st;
        }
      }
      return out;
    } catch (e) {
      if (kDebugMode) debugPrint('[transfer-pay] rows: $e');
      return null;
    }
  }

  /// «لمن السحب» (٢٩ نوفمبر — GET /api/v2/transfer-pots/covers، صلاحيّة «تسوية الحساب»): رقم السحب ⇒ الحوالات التي غطّاها (FIFO
  /// لكلّ طريقة، الأقدم أوّلاً — كـ«تقارير الأرصدة» و«لم تُسحب / سُحبت»). null حين تعذّر (لا صلاحيّة، خادمٌ أقدم، انقطاع) ⇒ لا سطر
  /// تحت السحب (لا كلمة كاذبة). للصفحة المفتوحة وحدها.
  static Future<Map<int, TwCover>?> covers(Iterable<int> ids) async {
    final list = ids.where((x) => x > 0).toSet().toList()..sort();
    if (list.isEmpty) return const {};
    final out = <int, TwCover>{};
    try {
      for (var i = 0; i < list.length; i += 200) {
        final chunk = list.skip(i).take(200).join(',');
        final r = await CompanyRoute.runOpen(
            () => ApiClient.dio.get<Map<String, dynamic>>('/api/v2/transfer-pots/covers', queryParameters: {'ids': chunk}));
        final b = r.data;
        final d = b?['data'];
        if (b == null || b['success'] != true || d is! Map) return null;
        final covers = d['covers'];
        if (covers is! Map) return null;
        for (final e in covers.entries) {
          final id = int.tryParse('${e.key}');
          final c = TwCover.fromJson(e.value);
          if (id != null && id > 0 && c != null) out[id] = c;
        }
      }
      return out;
    } catch (e) {
      if (kDebugMode) debugPrint('[transfer-pay] covers: $e');
      return null;
    }
  }

  static Future<TransferWriteResult> _write(String path, Map<String, Object?> body) async {
    try {
      final r = await CompanyRoute.runOpen(() => ApiClient.dio.post<Map<String, dynamic>>(path, data: body));
      final b = r.data ?? const {};
      final ok = b['success'] == true;
      return (ok: ok, duplicate: b['duplicate'] == true, unknown: false, code: b['code']?.toString(), message: b['message']?.toString());
    } on DioException catch (e) {
      final b = e.response?.data;
      final code = b is Map ? b['code']?.toString() : null;
      final message = b is Map ? b['message']?.toString() : null;
      // لا ردّ (انقطاع/مهلة) أو قال الخادم «لم نتأكّد» ⇒ قد يكون نُفّذ
      final unknown = e.response == null || code == 'TRANSFER_OUTCOME_UNKNOWN';
      if (kDebugMode) debugPrint('[transfer-pay] $path: ${e.response?.statusCode} $code');
      return (ok: false, duplicate: false, unknown: unknown, code: code, message: message);
    } catch (e) {
      if (kDebugMode) debugPrint('[transfer-pay] $path: $e');
      return (ok: false, duplicate: false, unknown: true, code: null, message: null);
    }
  }
}

num _num(Object? v) => v is num ? v : num.tryParse(v?.toString() ?? '') ?? 0;

DateTime? _time(Object? v) => parseServerUtc(v?.toString());

/// «النقد المُستلم» حسب الطريقة (GET /reports/finance → kpis.cash_by_via) — يُرسل حين توجد حوالةٌ بالفترة وحدها.
class CashByViaData {
  const CashByViaData({required this.cash, required this.transfersSum, required this.transfers});

  final num cash;
  final num transfersSum;
  final List<({String key, String via, String label, num sum, int count})> transfers;

  static CashByViaData? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final list = raw['transfers'];
    if (list is! List || list.isEmpty) return null;
    return CashByViaData(
      cash: _num(raw['cash']),
      transfersSum: _num(raw['transfers_sum']),
      transfers: [
        for (final t in list)
          if (t is Map)
            (
              key: t['key']?.toString() ?? '',
              via: t['via']?.toString() ?? '',
              label: t['label']?.toString() ?? '',
              sum: _num(t['sum']),
              count: _num(t['count']).toInt(),
            ),
      ],
    );
  }

  /// سطور العرض: الكاش = المجموع المعروض ([total] — بطاقة «الإيراد النقدي» نفسها) ناقص الحوالات، فيبقى المجموع هو نفسه.
  List<({String key, String via, String label, num sum, int? count})> rows(num total) => [
        (key: 'cash', via: 'cash', label: 'كاش', sum: total - transfersSum, count: null),
        for (final t in transfers) (key: t.key, via: t.via, label: t.label, sum: t.sum, count: t.count),
      ];

  /// سطر التصدير: «منه: كاش X · زين كاش Y · …».
  String exportLine(num total, String Function(num) money) => 'منه: ${rows(total).map((r) => '${r.label} ${money(r.sum)}').join(' · ')}';
}

/// حال سطر حوالة (٢٦ نوفمبر — الجدول المعتمد: «… وسطر الحوالة يكتب «لم تُسحب» لو «سُحبت»»): ما لم يُسحب منه للصندوق، وما سُحب، ووقت
/// آخر سحبٍ أكل منه — FIFO لكلّ طريقة (الأقدم أوّلاً) كـ«تقارير الأرصدة».
class TwRowStatus {
  const TwRowStatus({required this.pending, required this.withdrawn, this.atMs});

  final num pending;
  final num withdrawn;
  final int? atMs;

  static TwRowStatus? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final at = _num(raw['at_ms']).toInt();
    return TwRowStatus(pending: _num(raw['pending']), withdrawn: _num(raw['withdrawn']), atMs: at > 0 ? at : null);
  }

  bool get isPending => pending > 0.5;

  /// «لم تُسحب» · «لم يُسحب منها 30,000» · «سُحبت للصندوق 2026/11/24».
  String text({int? nowMs}) {
    if (isPending) return withdrawn > 0.5 ? 'لم يُسحب منها ${formatIQD(pending)}' : 'لم تُسحب';
    final at = atMs;
    if (at == null) return 'سُحبت للصندوق';
    DateTime bag(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).add(const Duration(hours: 3));
    return 'سُحبت للصندوق ${iqDateOf(bag(at), today: bag(nowMs ?? DateTime.now().millisecondsSinceEpoch))}';
  }
}

// ═══════════════ «لمن السحب» (٢٩ نوفمبر) ═══════════════
// المالك على سطر «ماستر — سحب من الحوالات» بالتسوية: «لا بالتقارير ولا بالتسويه يكول ولا الفتره الزمنيه مال منو… مايعرف هاي الي
// سحبهن للصندوق مال اي يوزر». كالموقع (lib/transfer-pay.ts twCoverSummary) حرفاً.

/// حوالةٌ غطّاها سحب: اليوزر ([who]) واسمه العربيّ ([name])، العمليّة ([op])، مبلغ الحوالة وما سُحب منها بهذا السحب ([x]).
/// [id] null لبيع مواد ([saleId] رقمه).
class TwCoverItem {
  const TwCoverItem({this.id, this.saleId, required this.atMs, this.who, this.name, this.op, required this.amount, required this.x});

  final int? id;
  final int? saleId;
  final int atMs;
  final String? who;
  final String? name;
  final String? op;
  final num amount;
  final num x;

  /// جزءٌ من الحوالة (الباقي بسحبٍ آخر أو لم يُسحب).
  bool get partial => x + 0.5 < amount;

  static TwCoverItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final at = _num(raw['at_ms']).toInt();
    if (at <= 0) return null;
    String? s(Object? v) => (v?.toString() ?? '').trim().isEmpty ? null : v.toString().trim();
    final id = _num(raw['id']).toInt();
    final sid = _num(raw['sale_id']).toInt();
    return TwCoverItem(
      id: id > 0 ? id : null,
      saleId: sid > 0 ? sid : null,
      atMs: at,
      who: s(raw['who']),
      name: s(raw['name']),
      op: s(raw['op']),
      amount: _num(raw['amount']),
      x: _num(raw['x']),
    );
  }

  /// حوالةٌ من عمليّة مشترك (لا مدير فرعيّ ولا بيع مواد) — يوزرها يتبع «ما يراه الموظّف».
  bool get isSubscriberOp => op == 'activate' || op == 'pay' || op == 'credit' || op == 'income';

  /// للعرض: الاسم العربيّ (أو اليوزر)، والمدير الفرعيّ باسمه، والبيع «بيع مواد». [usernames] false («ما يراه الموظّف»: اليوزر مخفيّ)
  /// ⇒ مشتركٌ بلا اسم — أو اسمه هو يوزره — «بلا اسم» (كـSees.nameOf).
  String whoText({bool usernames = true}) {
    final n = (name ?? '').trim();
    if (!usernames && isSubscriberOp) {
      return n.isEmpty || n.toLowerCase() == (who ?? '').trim().toLowerCase() ? 'بلا اسم' : n;
    }
    return n.isNotEmpty ? n : (who ?? twCoverOpLabel(op));
  }
}

/// ما غطّاه سحبٌ للصندوق: عدد الحوالات ومدى أوقاتها (الأقدم أوّلاً)، وما سُحب بلا حوالةٍ تقابله ([unmatched]).
class TwCover {
  const TwCover({required this.count, this.fromMs, this.toMs, required this.total, required this.unmatched, required this.items, this.more = 0});

  final int count;
  final int? fromMs;
  final int? toMs;
  final num total;
  final num unmatched;
  final List<TwCoverItem> items;
  final int more;

  static TwCover? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final items = [
      for (final x in (raw['items'] is List ? raw['items'] as List : const []))
        if (TwCoverItem.fromJson(x) case final v?) v,
    ];
    int? ms(Object? v) {
      final n = _num(v).toInt();
      return n > 0 ? n : null;
    }
    final count = _num(raw['count']).toInt();
    return TwCover(
      count: count > items.length ? count : items.length,
      fromMs: ms(raw['from_ms']),
      toMs: ms(raw['to_ms']),
      total: _num(raw['total']),
      unmatched: _num(raw['unmatched']),
      items: items,
      more: _num(raw['more']).toInt().clamp(0, 1 << 30),
    );
  }

  /// أجزاء سطر السحب (كالموقع twCoverParts): [lead] من/كم · [when] اليوم أو «من 25/11 إلى 28/11» (لا ينكسر) · [tail] ما سُحب
  /// بلا حوالةٍ تقابله. lead فارغ ⇒ لا سطر.
  ({String lead, String when, String tail}) get parts => partsFor();

  /// [parts] لمن يرى اليوزرات أو لا ([usernames] — «ما يراه الموظّف»).
  ({String lead, String when, String tail}) partsFor({bool usernames = true}) {
    final tail = unmatched > 0.5 ? 'و${formatIQD(unmatched.round())} بلا حوالةٍ مسجّلة تقابله' : '';
    final from = fromMs;
    if (count <= 0 || from == null) return (lead: tail.isEmpty ? '' : 'لا حوالة مسجّلة تقابله', when: '', tail: '');
    if (count == 1 && items.isNotEmpty) {
      final it = items.first;
      return (lead: '${it.partial ? 'جزء من حوالة' : 'حوالة'} ${it.whoText(usernames: usernames)}', when: twDay(it.atMs), tail: tail);
    }
    final a = twDay(from);
    final b = toMs == null ? a : twDay(toMs!);
    return (lead: twCountText(count), when: a == b ? a : 'من $a إلى $b', tail: tail);
  }

  /// سطرٌ تحت السحب: «حوالة قصي صادق · 27/11» · «جزء من حوالة …» · «3 حوالات · من 25/11 إلى 28/11» · «لا حوالة مسجّلة تقابله».
  /// '' لسحبٍ لا شيء عنه.
  String get summary {
    final p = parts;
    return [p.lead, p.when, p.tail].where((x) => x.isNotEmpty).join(' · ');
  }
}

/// نوع العمليّة التي جاءت بالحوالة.
String twCoverOpLabel(String? op) => switch (op) {
      'activate' => 'تفعيل',
      'pay' => 'تسديد دين',
      'credit' => 'إضافة رصيد',
      'income' => 'دفعة',
      'manager' => 'مدير فرعيّ',
      'sale' => 'بيع مواد',
      _ => 'حوالة',
    };

/// «حوالة» · «حوالتان» · «3 حوالات» · «11 حوالة».
String twCountText(int n) {
  if (n == 1) return 'حوالة';
  if (n == 2) return 'حوالتان';
  if (n >= 3 && n <= 10) return '$n حوالات';
  return '$n حوالة';
}

DateTime _bag(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).add(const Duration(hours: 3));

/// «27/11» بتوقيت بغداد.
String twDay(int ms) {
  final d = _bag(ms);
  return '${d.day}/${d.month}';
}

/// «27/11 18:47» بتوقيت بغداد.
String twDayTime(int ms) {
  final d = _bag(ms);
  return '${twDay(ms)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// مبلغ طريقةٍ واحدة (زين كاش / ماستر / «أخرى» باسمها) في [FinanceTwData].
typedef TwViaSum = ({String via, String? name, String label, num sum});

/// «الحوالات» بالتقرير الماليّ (٢٦ نوفمبر — المالك: «… وماينحسبن بالمال المستلم لان هنه بعدهن بالماستر الى ان يسحبهن … يلا
/// ينزلن» ثمّ «نعم موافق»؛ كالموقع FinanceTw): `kpis.tw` — ما سُحب للصندوق بالفترة (بتاريخ السحب؛ إلغاء السحب سالبٌ داخله) ورصيد
/// كلّ طريقةٍ الآن (لم يُسحب). يرسله الخادم حين يوجد منه شيءٌ وحده، وبلا فلتر موظّفٍ ولا نوع (السحب للمدير ولا نوع له).
class FinanceTwData {
  const FinanceTwData({required this.withdrawn, this.withdrawnByVia = const [], required this.pendingNow, this.pendingByVia = const []});

  final num withdrawn;
  final List<TwViaSum> withdrawnByVia;
  final num pendingNow;
  final List<TwViaSum> pendingByVia;

  static FinanceTwData? fromJson(Object? raw) {
    if (raw is! Map) return null;
    List<TwViaSum> list(Object? v) => [
          if (v is List)
            for (final x in v)
              if (x is Map)
                (
                  via: x['via']?.toString() ?? '',
                  name: (x['name']?.toString() ?? '').trim().isEmpty ? null : x['name'].toString().trim(),
                  label: x['label']?.toString() ?? '',
                  sum: _num(x['sum']),
                ),
        ];
    return FinanceTwData(
      withdrawn: _num(raw['withdrawn']),
      withdrawnByVia: list(raw['withdrawn_by_via']),
      pendingNow: _num(raw['pending_now']),
      pendingByVia: list(raw['pending_by_via']),
    );
  }
}

/// «المال المستلم» (٢٦ نوفمبر، كالموقع cashInHandOf) = الكاش (المجموع [total] ناقص ما استُلم حوالةً بالفترة) + ما سُحب للصندوق
/// بالفترة — null بلا حوالةٍ ولا سحب (البطاقة «الإيراد النقدي» كما كانت). الربح لا يتغيّر (الحوالة مالُك وإن لم تُسحب): هذا لما
/// بيدك وحده.
({num cash, num withdrawn, num inHand, num pending})? cashInHandOf(num total, CashByViaData? byVia, FinanceTwData? tw) {
  if (byVia == null && tw == null) return null;
  final cash = total - (byVia?.transfersSum ?? 0);
  final withdrawn = tw?.withdrawn ?? 0;
  return (cash: cash, withdrawn: withdrawn, inHand: cash + withdrawn, pending: tw?.pendingNow ?? 0);
}

// ═══════════════ «حوالات الطريقة» (٦ ديسمبر) ═══════════════
// وكيلٌ على بطاقة «رصيد الحوالات» (ماستر 35,000 · وصل 140,000) ونقلها المالك: «الحركات ما جا نعرفها … منو اللي يحوّل، لا بالتسوية ولا
// بالتقارير، بس مجموع كلّي طالع» ثمّ «دقق بهل شي بكل مكان يظهر بي … عرض المشترك وتحميلهم كاكسل و pdf وواتساب». الخادم
// (GET /api/v2/transfer-pots/list، `783b15ed`+`e9fe52af`) يعطي الحوالات وراء كلّ رقم بمقابلة «لمن السحب» نفسها (FIFO لكلّ طريقة) ⇒
// مجموع «لم تُسحب» = رصيد الطريقة. كالموقع (lib/transfer-pay.ts useTwList/twListPick/twListSums) حرفاً.

/// «لم تُسحب» (رصيد الطريقة الآن) · «الكلّ» (ما وصل) · «سُحبت» (ما سُحب منه شيء).
enum TwListTab { pending, all, withdrawn }

/// حال الحوالة: إلغاءٌ بمبلغٍ سالب · سُحب بعضها · لم تُسحب · سُحبت.
enum TwItemState { negative, partial, pending, withdrawn }

/// «المستلم حسب الطريقة» بالتقرير الماليّ يستثني سطور المدراء الفرعيّين ⇒ قائمته بلاها، فيطابق مجموعها رقمه حرفاً.
const List<String> kTwFinanceOps = ['activate', 'pay', 'credit', 'income', 'sale'];

/// حوالةٌ وراء رقم: صاحبها ([who] اليوزر أو اسم المدير الفرعيّ، و[name] اسمه العربيّ أو اسم زبون البيع)، العمليّة، المبلغ (سالبٌ لإلغاء
/// مقدّمٍ أو بيع)، ما بقي منها برصيد الطريقة ([pending]) وما سُحب ([withdrawn]) ووقت آخر سحبٍ أكل منها، ومن سجّلها؛ و[x] ما سُحب منها
/// بالسحب المطلوب (قائمة سحبٍ وحدها). [id] null لبيع مواد ([saleId] رقمه).
class TwListItem {
  const TwListItem({
    this.id,
    this.saleId,
    required this.atMs,
    this.op,
    this.who,
    this.name,
    this.emp,
    this.empName,
    required this.key,
    required this.via,
    required this.label,
    required this.amount,
    required this.pending,
    required this.withdrawn,
    this.lastWdMs,
    this.x,
  });

  final int? id;
  final int? saleId;
  final int atMs;
  final String? op;
  final String? who;
  final String? name;
  final String? emp;
  final String? empName;
  final String key;
  final String via;
  final String label;
  final num amount;
  final num pending;
  final num withdrawn;
  final int? lastWdMs;
  final num? x;

  static TwListItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final at = _num(raw['at_ms']).toInt();
    if (at <= 0) return null;
    String? s(Object? v) => (v?.toString() ?? '').trim().isEmpty ? null : v.toString().trim();
    final id = _num(raw['id']).toInt();
    final sid = _num(raw['sale_id']).toInt();
    final wd = _num(raw['last_wd_ms']).toInt();
    final xv = raw['x'];
    return TwListItem(
      id: id > 0 ? id : null,
      saleId: sid > 0 ? sid : null,
      atMs: at,
      op: s(raw['op']),
      who: s(raw['who']),
      name: s(raw['name']),
      emp: s(raw['emp']),
      empName: s(raw['emp_name']),
      key: s(raw['key']) ?? '',
      via: s(raw['via']) ?? '',
      label: s(raw['label']) ?? 'حوالة',
      amount: _num(raw['amount']),
      pending: max(0, _num(raw['pending'])),
      withdrawn: max(0, _num(raw['withdrawn'])),
      lastWdMs: wd > 0 ? wd : null,
      x: xv == null || num.tryParse(xv.toString()) == null ? null : _num(xv),
    );
  }

  /// حوالةٌ من عمليّة مشترك (لا مدير فرعيّ ولا بيع مواد) — يوزرها يتبع «ما يراه الموظّف».
  bool get isSubscriberOp => op == 'activate' || op == 'pay' || op == 'credit' || op == 'income';

  /// سطرٌ له يوزر مشترك: عمليّة مشترك، أو بيعٌ لزبونٍ مشترك.
  bool get hasUser => isSubscriberOp || op == 'sale';

  /// ما سُحب منها بالسحب المطلوب جزءٌ منها.
  bool get partialX => x != null && x! + 0.5 < amount;

  /// صاحب الحوالة (كالموقع twItemName): المشترك باسمه العربيّ (وإلّا يوزره)، والمدير الفرعيّ باسمه، وزبون البيع باسمه (وإلّا «زبون
  /// المحلّ»). [usernames] false («ما يراه الموظّف»: اليوزر مخفيّ) ⇒ الاسم أو «بلا اسم» — لا يوزر.
  String nameFor({bool usernames = true}) {
    final n = (name ?? '').trim();
    if (isSubscriberOp) {
      if (usernames) return n.isNotEmpty ? n : (who ?? 'بلا اسم');
      return n.isEmpty || n.toLowerCase() == (who ?? '').trim().toLowerCase() ? 'بلا اسم' : n;
    }
    if (op == 'sale') return n.isNotEmpty ? n : (usernames && who != null ? who! : 'زبون المحلّ');
    return n.isNotEmpty ? n : (who ?? twCoverOpLabel(op));
  }

  /// اليوزر بعد الاسم — حين يُرى وكان غير الاسم نفسه.
  String? userFor({bool usernames = true}) {
    if (!usernames || !hasUser || who == null) return null;
    return who == nameFor(usernames: true) ? null : who;
  }

  TwItemState get state {
    if (amount < 0) return TwItemState.negative;
    if (pending > 0.5 && withdrawn > 0.5) return TwItemState.partial;
    if (pending > 0.5) return TwItemState.pending;
    return TwItemState.withdrawn;
  }
}

/// ردّ القائمة: السطور (الأقدم أوّلاً)، وما سُحب بلا حوالة، وهل السحب قائم ([found] — قائمة سحب)، وتعذّر الأسماء ([namesOk] false
/// ⇒ يظهر اليوزر)، ورصيد كلّ طريقةٍ الآن ([pots] — للمطابقة).
class TwListData {
  const TwListData({required this.items, required this.unmatched, required this.found, required this.namesOk, required this.pots});

  final List<TwListItem> items;
  final num unmatched;
  final bool found;
  final bool namesOk;
  final List<TransferPotData> pots;

  static TwListData? fromJson(Object? raw) {
    if (raw is! Map || raw['items'] is! List) return null;
    return TwListData(
      items: [
        for (final x in raw['items'] as List)
          if (TwListItem.fromJson(x) case final v?) v,
      ],
      unmatched: _num(raw['unmatched']),
      found: raw['found'] != false,
      namesOk: raw['names_ok'] != false,
      pots: [
        for (final p in (raw['pots'] is List ? raw['pots'] as List : const []))
          if (TransferPotData.fromJson(p) case final v?) v,
      ],
    );
  }
}

typedef TwListSums = ({int count, num amount, num pending, num withdrawn, num x});

TwListSums twListSums(Iterable<TwListItem> items) {
  num r2(num n) => (n * 100).round() / 100;
  var count = 0;
  num amount = 0, pending = 0, withdrawn = 0, x = 0;
  for (final it in items) {
    count++;
    amount += it.amount;
    pending += it.pending;
    withdrawn += it.withdrawn;
    x += it.x ?? 0;
  }
  return (count: count, amount: r2(amount), pending: r2(pending), withdrawn: r2(withdrawn), x: r2(x));
}

/// سطور الشريحة (كالموقع twListPick): «لم تُسحب» ما بقي منه شيء، «سُحبت» ما سُحب منه شيء، و«الكلّ» كلّها.
List<TwListItem> twListPick(List<TwListItem> items, TwListTab tab) => switch (tab) {
      TwListTab.pending => [for (final it in items) if (it.pending > 0.5) it],
      TwListTab.withdrawn => [for (final it in items) if (it.withdrawn > 0.5) it],
      TwListTab.all => [...items],
    };

/// بحثٌ بالاسم أو اليوزر (حين يُرى) أو الموظّف أو العمليّة أو المبلغ — الأرقام العربيّة كالإنجليزيّة.
List<TwListItem> twListSearch(List<TwListItem> items, String q, {bool usernames = true}) {
  String norm(String s) => s
      .replaceAllMapped(RegExp('[٠-٩]'), (m) => '${'٠١٢٣٤٥٦٧٨٩'.indexOf(m[0]!)}')
      .toLowerCase()
      .trim();
  final w = norm(q);
  if (w.isEmpty) return [...items];
  return [
    for (final it in items)
      if ([
        it.name,
        if (usernames || !it.isSubscriberOp) it.who,
        it.empName,
        it.emp,
        twCoverOpLabel(it.op),
        it.amount.round().toString(),
      ].whereType<String>().map(norm).join(' ').contains(w))
        it,
  ];
}

/// «2026/12/05 10:05» بتوقيت بغداد — للملفّ.
String twStamp(int ms) {
  final d = _bag(ms);
  String p(int n) => n.toString().padLeft(2, '0');
  return '${d.year}/${p(d.month)}/${p(d.day)} ${p(d.hour)}:${p(d.minute)}';
}

/// الحوالات وراء رقم (صلاحيّة «تسوية الحساب»، الشركة المفتوحة وحدها). null حين تعذّر (لا صلاحيّة، خادمٌ أقدم، انقطاع) ⇒ «تعذّرت» لا
/// «لا حوالات». [from]/[to] أيّام بغداد YYYY-MM-DD؛ [hideArchived] ⇒ ما دخل تسويةً فعّالة خارجها (التقرير الماليّ بلا «مع الأرشيف»).
Future<TwListData?> twListFetch({String? key, String? from, String? to, List<String>? ops, int? wid, bool hideArchived = false}) async {
  final q = <String, Object>{
    if (wid != null) 'wid': wid,
    if (wid == null && key != null && key.isNotEmpty) 'key': key,
    if (wid == null && from != null) 'from': from,
    if (wid == null && to != null) 'to': to,
    if (wid == null && ops != null && ops.isNotEmpty) 'ops': ops.join(','),
    if (wid == null && hideArchived) 'archived': 'exclude',
  };
  try {
    final r = await CompanyRoute.runOpen(() => ApiClient.dio.get<Map<String, dynamic>>('/api/v2/transfer-pots/list', queryParameters: q));
    final b = r.data;
    if (b == null || b['success'] != true) return null;
    return TwListData.fromJson(b['data']);
  } catch (e) {
    if (kDebugMode) debugPrint('[transfer-pay] list: $e');
    return null;
  }
}
