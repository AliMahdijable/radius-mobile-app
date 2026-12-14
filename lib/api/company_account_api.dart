import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../services/permissions_service.dart';
import '../services/provider_service.dart';
import 'api_client.dart';
import 'company_route.dart';

/// «حسابي مع الشركة» (١٤ ديسمبر — المالك: «الحوالات النقديه للوكيل مع الشركه … وهاي الميزة ايضا … ديون مستحقه عليك» ثمّ
/// «يا شركة توفر هاي المتغيرات ينظهر بيها … لازم تخلي حارس يفحص هاي المسارات»).
///
/// الخادم (server/companyAccount.js) يقرأ من ساس الصفحة ويقول ما تعطيه شركتها ([CompanyAccountCaps]): ما لا تعطيه لا يُعرض ولا
/// يُطلب. ساس فور وحده (الرئيسيّ والبعيد)؛ ايرث لنك والوطنيّ وفايبر اكس والشركات المضافة ⇒ لا شيء. الموظّف بـreports.financial.
/// كلّ نداءٍ للشركة **المفتوحة** صراحةً ([CompanyRoute.explicit]) — لا يُوجَّه في «كل الشركات».

num? _n(Object? v) {
  if (v is num) return v.isFinite ? v : null;
  if (v is String) return num.tryParse(v.trim());
  return null;
}

String? _s(Object? v) {
  final t = v?.toString().trim();
  return (t == null || t.isEmpty) ? null : t;
}

/// «2026-12-06 18:21:53» من الساس (توقيت الشركة كما يكتبه) — يُقرأ كما هو بلا تحويل منطقة.
DateTime? caTime(Object? v) {
  final t = _s(v);
  if (t == null) return null;
  return DateTime.tryParse(t.replaceFirst(' ', 'T'));
}

/// ما تعطيه شركة الصفحة: الحوالات (تقرير تحويل الأموال)، الدين (رقم «ديون مستحقة عليك»)، سجلّ الديون.
@immutable
class CompanyAccountCaps {
  const CompanyAccountCaps({this.transfers = false, this.debt = false, this.journal = false});
  final bool transfers, debt, journal;
  bool get any => transfers || debt || journal;

  /// الصفحة تعرض تبويبين حين تعطي الشركة الحوالات ومعها شيءٌ من الديون.
  bool get bothTabs => transfers && (debt || journal);

  static const none = CompanyAccountCaps();

  factory CompanyAccountCaps.fromJson(Object? raw) {
    if (raw is! Map) return none;
    return CompanyAccountCaps(transfers: raw['transfers'] == true, debt: raw['debt'] == true, journal: raw['journal'] == true);
  }
}

enum CaKind {
  /// وصلك من الشركة (أنت الدائن بتقرير التحويل).
  received,

  /// خُصم من رصيدك (أنت المدين).
  taken,

  /// زاد دينك للشركة.
  debt,

  /// سدّدت من دينك.
  paid;

  static CaKind? of(String? s) => switch (s) {
        'in' => CaKind.received,
        'out' => CaKind.taken,
        'debt' => CaKind.debt,
        'paid' => CaKind.paid,
        _ => null,
      };

  bool get isTransfer => this == received || this == taken;
}

@immutable
class CaRow {
  const CaRow({required this.id, required this.kind, required this.amount, this.at, this.atText, this.note, this.by, this.balance, this.op});
  final String? id;
  final CaKind kind;
  final num amount;
  final DateTime? at;

  /// النصّ كما أعطاه الساس — للملفّ حين لا يُقرأ تاريخاً.
  final String? atText;
  final String? note;

  /// الطرف الآخر بتقرير التحويل (حساب الشركة الذي أودع أو سحب).
  final String? by;

  /// سجلّ الديون: رصيد الدين بعد الحركة كما يعطيه الساس (السالب = عليك).
  final num? balance;
  final String? op;

  /// الباقي عليك بعد الحركة (موجب)، أو null بلا رصيد.
  num? get owedAfter => balance == null ? null : (balance! < 0 ? -balance! : 0);

  static CaRow? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = CaKind.of(_s(raw['kind']));
    final amount = _n(raw['amount']);
    if (kind == null || amount == null) return null;
    return CaRow(
      id: _s(raw['id']),
      kind: kind,
      amount: amount,
      at: caTime(raw['at']),
      atText: _s(raw['at']),
      note: _s(raw['note']),
      by: _s(raw['by']),
      balance: _n(raw['balance']),
      op: _s(raw['op']),
    );
  }
}

@immutable
class CaPage {
  const CaPage({required this.rows, this.page = 1, this.more = false, this.truncated = false, this.unreadable = 0});
  final List<CaRow> rows;
  final int page;
  final bool more, truncated;

  /// صفوفٌ أسقطها الخادم لأنّ مبلغها لا يُقرأ رقماً — تُذكر لا تُصفَّر.
  final int unreadable;

  factory CaPage.fromJson(Map body) {
    final rows = <CaRow>[];
    for (final r in (body['rows'] is List ? body['rows'] as List : const [])) {
      final row = CaRow.fromJson(r);
      if (row != null) rows.add(row);
    }
    return CaPage(
      rows: rows,
      page: (_n(body['page']) ?? 1).toInt(),
      more: body['more'] == true,
      truncated: body['truncated'] == true,
      unreadable: (_n(body['unreadable']) ?? 0).toInt(),
    );
  }
}

@immutable
class CompanyAccountSummary {
  const CompanyAccountSummary({
    required this.enabled,
    required this.caps,
    this.owed,
    this.debtUnavailable = false,
    this.lastIn,
    this.lastInUnavailable = false,
    this.balance,
    this.balanceUnavailable = false,
  });
  final bool enabled;
  final CompanyAccountCaps caps;

  /// «ديون مستحقة عليك» موجباً (0 = لا دين). null مع [debtUnavailable] = تعذّرت قراءته الآن (لا صفر).
  final num? owed;
  final bool debtUnavailable;
  final CaRow? lastIn;
  final bool lastInUnavailable;

  /// «رصيدك الآن» (ودجت الرصيد نفسه). null مع [balanceUnavailable] = تعذّر الآن.
  final num? balance;
  final bool balanceUnavailable;

  /// سطر الرئيسيّة: الشركة تعطي الدين وعليه دينٌ فوق الصفر.
  bool get owesNow => visible && caps.debt && (owed ?? 0) > 0;

  bool get visible => enabled && caps.any;

  factory CompanyAccountSummary.fromJson(Map body) => CompanyAccountSummary(
        enabled: body['enabled'] == true,
        caps: CompanyAccountCaps.fromJson(body['caps']),
        owed: _n(body['owed']),
        debtUnavailable: body['debt_unavailable'] == true,
        lastIn: CaRow.fromJson(body['last_in']),
        lastInUnavailable: body['last_in_unavailable'] == true,
        balance: _n(body['balance']),
        balanceUnavailable: body['balance_unavailable'] == true,
      );
}

/// نتيجة قائمة: الصفحة أو رسالة الخادم العربيّة.
typedef CaResult = ({CaPage? page, String? message});

class CompanyAccountApi {
  CompanyAccountApi._();

  static const _base = '/api/v2/company-account';
  static Options get _open => CompanyRoute.explicit(null);

  /// ساس فور وحده.
  static bool get providerSupported =>
      !ProviderService.isEarthlink && !ProviderService.isFtth && !ProviderService.isFiberx && !ProviderService.isKit;

  static void _log(String what, Object e) {
    if (!kReleaseMode) debugPrint('🔴 company-account $what: $e');
  }

  /// الملخّص والحارس. null = تعذّر السؤال نفسه (لا يُعرض شيء بالرئيسيّة، والصفحة تقول «تعذّر»).
  static Future<CompanyAccountSummary?> summary({bool fresh = false}) async {
    if (!providerSupported) return const CompanyAccountSummary(enabled: false, caps: CompanyAccountCaps.none);
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(_base, queryParameters: fresh ? const {'fresh': '1'} : null, options: _open);
      final body = r.data ?? const {};
      if (body['success'] != true) return null;
      return CompanyAccountSummary.fromJson(body);
    } catch (e) {
      _log('summary', e);
      return null;
    }
  }

  static Future<CaResult> _list(String what, {int page = 1, int count = 50, bool all = false}) async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('$_base/$what',
          queryParameters: all ? const {'all': '1'} : {'page': '$page', 'count': '$count'}, options: _open);
      final body = r.data ?? const {};
      if (body['success'] != true) return (page: null, message: _s(body['message']) ?? 'تعذّرت قراءة حسابك من الشركة الآن — حاول بعد قليل');
      return (page: CaPage.fromJson(body), message: null);
    } catch (e) {
      _log(what, e);
      return (page: null, message: 'تعذّرت قراءة حسابك من الشركة الآن — حاول بعد قليل');
    }
  }

  static Future<CaResult> transfers({int page = 1, int count = 50, bool all = false}) => _list('transfers', page: page, count: count, all: all);
  static Future<CaResult> journal({int page = 1, int count = 50, bool all = false}) => _list('journal', page: page, count: count, all: all);
}

/// ما تقرؤه الرئيسيّة (سطر «عليك للشركة») و«قوائم أخرى» (ظهور «حسابي مع الشركة») — يُحدَّث مع الرئيسيّة ويُمحى بتبدّل الجلسة.
class CompanyAccountState {
  CompanyAccountState._();

  static final ValueNotifier<CompanyAccountSummary?> summary = ValueNotifier(null);
  static Future<void>? _inflight;

  /// يُسأل الخادم مرّةً واحدة في كلّ وقت (والخادم يحفظ الملخّص دقيقة). موظّفٌ بلا reports.financial ⇒ لا سؤال.
  static Future<void> refresh({bool fresh = false}) {
    if (!CompanyAccountApi.providerSupported || !Perms.has('reports.financial')) {
      summary.value = null;
      return Future.value();
    }
    return _inflight ??= () async {
      try {
        final s = await CompanyAccountApi.summary(fresh: fresh);
        // تعذّر السؤال نفسه ⇒ يبقى ما عُرف قبلها (لا يختفي السطر بعطلٍ عابر)
        if (s != null) summary.value = s;
      } finally {
        _inflight = null;
      }
    }();
  }

  static void reset() => summary.value = null;
}
