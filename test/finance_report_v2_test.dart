import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/employee_filter.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/reports_api.dart';
import 'package:rad_mysvcs/core/util/ar_date.dart';
import 'package:rad_mysvcs/screens/reports/v2/cash_by_via_card.dart';
import 'package:rad_mysvcs/screens/reports/v2/finance_export.dart';
import 'package:rad_mysvcs/screens/reports/v2/finance_report_v2_screen.dart';
import 'package:rad_mysvcs/screens/reports/v2/finance_view.dart';
import 'package:rad_mysvcs/screens/reports/v2/report_kit.dart';
import 'package:rad_mysvcs/screens/reports/v2/report_period.dart';
import 'package:rad_mysvcs/screens/reports/v2/report_prefs.dart';
import 'package:rad_mysvcs/screens/reports/v2/report_sheets.dart';
import 'package:rad_mysvcs/screens/reports/widgets/report_export.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'employee_commissions_test.dart' show commJson;
import 'salary_due_test.dart' show dueJson;
import 'visual_perm/visual_perm_harness.dart';

// التقرير الماليّ على الشكل الموحّد (٢٢ نوفمبر — «اي التطبيق أوّلاً … وانطلق»):
//  ١) حساب الفترات ومقارنتها، والحفظ (ومدراء الشركة المفتوحة لا يُطبَّقون على غيرها).
//  ٢) [FinanceView]: القواعد نفسها حرفاً (الصافي، تسديد الديون بلا المقدّم نقداً، إضافة الدين اليدويّة، الأيّام، البحث، «يوماً بيوم»).
//  ٣) الشاشة الحقيقيّة أمام خادمٍ وهميّ: ما تطلبه (التواريخ، السقف، طلب المقارنة)، وما ترسمه — شركة منفردة و«كل الشركات»
//     (كلّ شركةٍ بمفتاحها ومديرها، المتعذّرة خارج المجموع ومعها «أعد»)، وفلتر النوع من السطور بلا مقارنة.

final _now = DateTime(2026, 11, 22, 18); // الأحد

String _d(DateTime d) => iqDateOf(d);

FinanceLog _log(int id, String type, num amount, {String? desc, String at = '2026-11-22 10:00:00', bool credit = false, String? kind, String? first, String? user}) =>
    FinanceLog(
      id: id,
      actionType: type,
      actionDescription: desc,
      amount: amount,
      createdAt: at,
      isCredit: credit,
      creditKind: kind,
      userFirstname: first,
      userUsername: user,
    );

// ═══════════════════════════════ الخادم الوهميّ ═══════════════════════════════

const _kSup = 'c000000000a01';
const _kEarth = 'c000000000a02';

Map<String, Object?> _companies() => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kSup, 'code': 'supernet', 'username': 'admin@sup', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': '11', 'ns': 'nA', 'currency': 'IQD', 'color_index': 0},
        {'key': _kEarth, 'code': 'earthlink', 'username': 'admin@el', 'name': 'ايرث لنك', 'status': 'ok', 'admin_id': 'earthlink:22', 'ns': 'nB', 'currency': 'IQD', 'color_index': 1},
      ],
    };

/// تقريرٌ بمقياس [k]: الصافي عند ١ = 11,450,000 − 1,150,000 = 10,300,000 (إضافة الدين 450,000 لا تُطرح — قرار المالك ١٨ ديسمبر). [logs] بدل السطور الستّة (شهرٌ مزدحم).
Map<String, Object?> _financeBody(double k, {List<Map<String, Object?>>? logs, bool debt = false}) {
  num r(num v) => (v * k / 1000).round() * 1000;
  Map<String, Object?> log(int id, String type, String desc, num amount, String first, String last, String at, {String? emp}) => {
        'id': id,
        'action_type': type,
        'action_description': desc,
        'amount': amount,
        'admin_username': 'admin@sup',
        if (emp != null) 'acting_employee_full_name': emp,
        'user_username': 'u$id',
        'user_firstname': first,
        'user_lastname': last,
        'created_at': at,
      };
  return {
    'success': true,
    'data': {
      'kpis': {
        'activate_cash_sum': r(9350000),
        'debt_pay_sum': r(2100000),
        'payments_sum': 0,
        'balance_deduct_sum': 0,
        'activate_non_cash_sum': r(3250000),
        'balance_add_sum': r(450000),
        'expenses_sum': r(1150000),
        'expenses_count': 23,
        'activations_count': 182,
        'extend_count': 64,
      },
      'perAdmin': [
        {'admin_id': '11', 'admin_username': 'admin@sup', 'revenue_total': r(7150000), 'debt_total': 0, 'expenses_total': 0, 'net_balance': 0, 'activations_count': 118, 'extend_count': 40, 'total_count': 190},
      ],
      // بلا debt_sum (خادم اليوم) ⇒ لا خطّ «الدين» صفراً
      'timeseries': [
        for (var d = 1; d <= 22; d++)
          {'date': '2026-11-${d.toString().padLeft(2, '0')}', 'payments_sum': r(500000 + d * 1000), 'payments_count': 9, if (debt) 'debt_sum': r(100000)},
      ],
      'stacked': [
        {'action_type': 'SUBSCRIBER_ACTIVATE', 'count': 182, 'amount_sum': r(12600000)},
      ],
      'recentLogs': logs ?? [
        log(1, 'SUBSCRIBER_ACTIVATE', 'تفعيل نقدي — FTTH 50 ميغا', 35000, 'محمد', 'عبد الله', '2026-11-22 15:05:00'),
        log(2, 'BALANCE_DEDUCT', 'تسديد دين', 20000, 'سارة', 'علي', '2026-11-22 14:40:00', emp: 'زينب'),
        log(3, 'SUBSCRIBER_ACTIVATE', 'تفعيل غير نقدي — Gaming 100', 45000, 'حسن', 'كاظم', '2026-11-22 13:12:00'),
        log(4, 'SUBSCRIBER_EXTEND', 'تمديد شهر — D-Active 75', 25000, 'زهراء', 'محمود', '2026-11-21 18:30:00', emp: 'حسين'),
        log(5, 'SUBSCRIBER_ACTIVATE', 'تفعيل نقدي — FTTH 50 ميغا', 35000, 'علي', 'جبار', '2026-11-21 17:15:00'),
        log(6, 'BALANCE_ADD', 'إضافة دين', 45000, 'كرار', 'هادي', '2026-11-21 16:02:00'),
      ],
    },
  };
}

class _Server implements HttpClientAdapter {
  _Server(this.inner);
  final VisualServer inner;

  /// طلبات التقرير بترتيبها: (مفتاح الشركة، المعاملات).
  final finance = <(String?, Map<String, dynamic>)>[];

  /// شركاتٌ يتعذّر تقريرها الآن.
  final failing = <String>{};

  /// شركاتٌ يرسل خادمها debt_sum يوماً بيوم (null = المفتوحة).
  final debtFor = <String?>{};

  /// شهرٌ مزدحم: السطور كلّها (الأحدث أوّلاً)، والخادم يرسل منها ما في الفترة بسقف 1000 — كالحقيقيّ.
  List<Map<String, Object?>>? month;

  /// مدراء المفتوحة (/api/v2/managers) — null = الحاضنة.
  List<Map<String, Object?>>? managers;

  /// خادمٌ بعد نشر d9 (fintyped1122): يطبّق فلتر النوع بالوضع الصارم ويعلّم ردّه بـtype_filter.
  bool strict = false;

  /// شركاتٌ خادمها أقدم من الصارم وإن كان [strict] (خليط «كل الشركات»، ٢١ ديسمبر).
  final notStrict = <String>{};

  /// خادمٌ بعد dff8f91: يطبّق employee_ids ويعلّم ردّه بـdata.employee_filter — false = خادمٌ قديم يتجاهلها.
  bool echoEmployees = true;

  /// مفاتيحٌ تُضاف لـkpis الفترة (لا المقارنة) — «الحوالات»: cash_by_via وtw (٢٦ نوفمبر).
  Map<String, Object?>? kpisExtra;

  /// مثل [kpisExtra] لشركةٍ بمفتاحها («كل الشركات»، ٢١ ديسمبر) — يسبقه لها.
  final kpisExtraFor = <String, Map<String, Object?>>{};

  /// كلّ مسارٍ طُلب بترتيبه.
  final paths = <String>[];

  /// «كل الشركات» (٢٥ ديسمبر): «رواتب مستحقّة» و«عمولات الموظفين» لشركةٍ بمفتاحها — غير المذكورة تردّ بلا بطاقة.
  final dueFor = <String, Map<String, dynamic>>{};
  final commFor = <String, Map<String, dynamic>>{};

  /// طلبات البطاقتين: (مفتاح الشركة أو null للمفتوحة، أيّهما).
  final cards = <(String?, String)>[];

  /// «رصيد الحوالات» (GET /api/v2/transfer-pots) — null = لا يُجاب (الحاضنة).
  Map<String, Object?>? pots;

  /// أجسام «سحب للصندوق» بترتيبها.
  final withdraws = <Map<String, dynamic>>[];

  List<Map<String, Object?>> _slice(Map<String, dynamic> q) {
    final lo = '${q['date_from']}', hi = '${q['date_to']}';
    final limit = int.tryParse('${q['limit_logs']}') ?? 50;
    final cap = limit < 1000 ? limit : 1000;
    return [
      for (final l in month!)
        if ('${l['created_at']}'.compareTo(lo) >= 0 && '${l['created_at']}'.compareTo(hi) <= 0) l,
    ].take(cap).toList();
  }

  ResponseBody _json(Object body, String? key) => ResponseBody.fromString(jsonEncode(body), 200, headers: {
        Headers.contentTypeHeader: ['application/json'],
        if (key != null) 'x-company-key': [key],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    final p = o.uri.path;
    paths.add(p);
    final key = o.headers['x-company-key']?.toString();
    if (o.method.toUpperCase() == 'GET' && p == '/api/reports/finance') {
      finance.add((key, Map<String, dynamic>.from(o.queryParameters)));
      if (key != null && failing.contains(key)) return _json({'success': false, 'message': 'انتهت جلستها'}, key);
      final prev = o.queryParameters['limit_logs']?.toString() == '1';
      final rows = month == null ? null : _slice(Map<String, dynamic>.from(o.queryParameters));
      final b = _financeBody((key == _kEarth ? 0.73 : 1) * (prev ? 0.9 : 1), logs: rows, debt: debtFor.contains(key));
      final extra = (key != null ? kpisExtraFor[key] : null) ?? kpisExtra;
      if (extra != null && !prev) (b['data'] as Map)['kpis'] = {...((b['data'] as Map)['kpis'] as Map).cast<String, Object?>(), ...extra};
      final emps = o.queryParameters['employee_ids']?.toString();
      if (echoEmployees && emps != null) (b['data'] as Map)['employee_filter'] = [for (final s in emps.split(',')) int.parse(s)];
      if (strict && !notStrict.contains(key) && o.queryParameters['strict_types']?.toString() == '1') {
        (b['data'] as Map)['type_filter'] = {
          'strict': true,
          'types': '${o.queryParameters['action_types']}'.split(','),
          'packages': null,
          'expenses': false,
        };
      }
      return _json(b, key);
    }
    if (p == '/api/v2/employee-ledger/salary-due' || p == '/api/v2/employee-ledger/commissions') {
      final which = p.endsWith('salary-due') ? 'salary-due' : 'commissions';
      cards.add((key, which));
      if (key != null) {
        final d = which == 'salary-due' ? dueFor[key] : commFor[key];
        return _json(d == null ? {'success': false} : {'success': true, 'data': d}, key);
      }
    }
    if (key != null) return _json({'success': true, 'data': const []}, key);
    if (managers != null && p == '/api/v2/managers') return _json({'success': true, 'data': managers}, null);
    if (pots != null && p == '/api/v2/transfer-pots' && o.method.toUpperCase() == 'GET') return _json({'success': true, 'data': pots}, null);
    if (p == '/api/v2/transfer-pots/withdraw' && o.method.toUpperCase() == 'POST') {
      withdraws.add(Map<String, dynamic>.from(o.data as Map));
      return _json({'success': true, 'duplicate': false, 'data': {'withdrawal': {'id': 8}, 'pots': pots?['pots'] ?? const []}}, null);
    }
    return inner.fetch(o, body, cancel);
  }

  @override
  void close({bool force = false}) {}
}

/// موظّفو الصفحة (/api/v2/employees) فوق الخادم الوهميّ.
class _People implements HttpClientAdapter {
  _People(this.inner);
  final HttpClientAdapter inner;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (o.method.toUpperCase() == 'GET' && o.uri.path == '/api/v2/employees') {
      return ResponseBody.fromString(
          jsonEncode({
            'success': true,
            'data': [
              {'id': 7, 'username': 'ali.k', 'full_name': 'علي كاظم', 'is_active': 1},
              {'id': 9, 'username': 'zainab.h', 'full_name': 'زينب حسن', 'is_active': 1},
            ],
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          });
    }
    return inner.fetch(o, body, cancel);
  }

  @override
  void close({bool force = false}) {}
}

/// يفتح قسماً مطويّاً بلمسة عنوانه (المالك ٢٢ نوفمبر: الأقسام الفرعيّة مقفولةٌ حتى يُنقر عليها).
Future<void> unfold(WidgetTester t, Type card) async {
  final title = find.descendant(of: find.byType(card), matching: find.byType(RpTitle)).first;
  await t.ensureVisible(title);
  await t.tap(title);
  await t.pump();
}

void main() {
  // ═══════════════════════════════ ١) الفترات ═══════════════════════════════

  group('RpRange', () {
    test('الفترات الجاهزة من الأحد ٢٢ نوفمبر — الأسبوع يبدأ السبت (أسبوع العراق)', () {
      RpRange of(RpPreset p) => RpRange.of(p, now: _now);
      expect([_d(of(RpPreset.today).from), _d(of(RpPreset.today).to)], ['2026/11/22', '2026/11/22']);
      expect(of(RpPreset.today).to, DateTime(2026, 11, 22, 23, 59, 59));
      expect(_d(of(RpPreset.yesterday).from), '2026/11/21');
      expect([_d(of(RpPreset.thisWeek).from), _d(of(RpPreset.thisWeek).to)], ['2026/11/21', '2026/11/22']);
      expect([_d(of(RpPreset.lastWeek).from), _d(of(RpPreset.lastWeek).to)], ['2026/11/14', '2026/11/20']);
      expect([_d(of(RpPreset.thisMonth).from), _d(of(RpPreset.thisMonth).to)], ['2026/11/01', '2026/11/22']);
      expect([_d(of(RpPreset.lastMonth).from), _d(of(RpPreset.lastMonth).to)], ['2026/10/01', '2026/10/31']);
      expect([_d(of(RpPreset.last30).from), _d(of(RpPreset.last30).to)], ['2026/10/24', '2026/11/22']);
      expect(of(RpPreset.last30).days, 30);
      expect([_d(of(RpPreset.thisYear).from), _d(of(RpPreset.thisYear).to)], ['2026/01/01', '2026/11/22']);
      // المخصّصة بالمقلوب تُعدَّل لا تُرفض
      final c = RpRange.of(RpPreset.custom, now: _now, from: DateTime(2026, 11, 10), to: DateTime(2026, 11, 3));
      expect([_d(c.from), _d(c.to), c.days], ['2026/11/03', '2026/11/10', 8]);
    });

    // المالك (٢٣ نوفمبر، سجلّ النشاط يوم إثنين): «اختار يوم يقره، سبوع ميقره» — كان الأسبوع يبدأ الإثنين فصار «هذا الأسبوع» اليوم وحده
    test('الأسبوع يبدأ السبت: الإثنين ٢٣ ⇐ من السبت ٢١، والسبت وحده يومٌ واحد، والجمعة سبعة، والماضي سبتٌ إلى جمعة', () {
      String w(RpPreset p, DateTime now) {
        final r = RpRange.of(p, now: now);
        return '${_d(r.from)}–${_d(r.to)} (${r.days})';
      }

      expect(w(RpPreset.thisWeek, DateTime(2026, 11, 23, 2)), '2026/11/21–2026/11/23 (3)', reason: 'الإثنين فجراً — لا «اليوم وحده»');
      expect(w(RpPreset.lastWeek, DateTime(2026, 11, 23, 2)), '2026/11/14–2026/11/20 (7)');
      expect(w(RpPreset.thisWeek, DateTime(2026, 11, 21, 9)), '2026/11/21–2026/11/21 (1)', reason: 'السبت أوّل الأسبوع');
      expect(w(RpPreset.thisWeek, DateTime(2026, 11, 27, 23)), '2026/11/21–2026/11/27 (7)', reason: 'الجمعة آخره');
      expect(w(RpPreset.lastWeek, DateTime(2026, 11, 27, 23)), '2026/11/14–2026/11/20 (7)');
      expect(w(RpPreset.lastWeek, DateTime(2026, 11, 28)), '2026/11/21–2026/11/27 (7)', reason: 'السبت التالي ⇒ الأسبوع الماضي هو الذي انتهى أمس');
      // عبر الشهر والسنة
      expect(w(RpPreset.thisWeek, DateTime(2026, 12, 1)), '2026/11/28–2026/12/01 (4)');
      expect(w(RpPreset.lastWeek, DateTime(2027, 1, 2)), '2026/12/26–2027/01/01 (7)');
      for (var i = 0; i < 400; i++) {
        final now = DateTime(2026, 1, 1 + i, 12);
        final tw = RpRange.of(RpPreset.thisWeek, now: now), lw = RpRange.of(RpPreset.lastWeek, now: now);
        expect(tw.from.weekday, DateTime.saturday, reason: '$now');
        expect(lw.from.weekday, DateTime.saturday, reason: '$now');
        expect(lw.to.weekday, DateTime.friday, reason: '$now');
        expect(DateTime(lw.to.year, lw.to.month, lw.to.day + 1), tw.from, reason: 'الماضي ينتهي قبل بداية هذا بيوم — $now');
        expect(tw.days, inInclusiveRange(1, 7));
      }
    });

    test('ما تُقارن به: الأيّام نفسها من الشهر/الأسبوع الماضي، والكاملة بالكاملة، والطول نفسه قبلها', () {
      String pv(RpRange r) => '${_d(r.previous.from)}–${_d(r.previous.to)}';
      expect(pv(RpRange.of(RpPreset.thisMonth, now: _now)), '2026/10/01–2026/10/22');
      expect(pv(RpRange.of(RpPreset.lastMonth, now: _now)), '2026/09/01–2026/09/30');
      expect(pv(RpRange.of(RpPreset.thisWeek, now: _now)), '2026/11/14–2026/11/15');
      expect(pv(RpRange.of(RpPreset.lastWeek, now: _now)), '2026/11/07–2026/11/13');
      expect(pv(RpRange.of(RpPreset.today, now: _now)), '2026/11/21–2026/11/21');
      expect(pv(RpRange.of(RpPreset.last30, now: _now)), '2026/09/24–2026/10/23');
      expect(pv(RpRange.of(RpPreset.thisYear, now: _now)), '2025/01/01–2025/11/22');
      expect(pv(RpRange.of(RpPreset.custom, now: _now, from: DateTime(2026, 11, 10), to: DateTime(2026, 11, 14))), '2026/11/05–2026/11/09');
      // ٣١ آذار ⇐ شباط ينتهي يوم ٢٨ (لا ٣ آذار)، و٢٩ شباط ٢٠٢٨ ⇐ ٢٨ شباط ٢٠٢٧
      expect(pv(RpRange.of(RpPreset.thisMonth, now: DateTime(2026, 3, 31))), '2026/02/01–2026/02/28');
      expect(pv(RpRange.of(RpPreset.thisYear, now: DateTime(2028, 2, 29))), '2027/01/01–2027/02/28');
      // طولها كطول الأصل
      for (final p in RpRange.presets) {
        final r = RpRange.of(p, now: _now);
        if (p == RpPreset.thisMonth || p == RpPreset.lastMonth || p == RpPreset.thisYear) continue;
        expect(r.previous.days, r.days, reason: p.name);
      }
    });

    test('الحفظ: الجاهزة باسمها (تُحسب من جديد)، والمخصّصة بتاريخيها، والمجهول ⇐ هذا الشهر', () {
      final c = RpRange.of(RpPreset.custom, now: _now, from: DateTime(2026, 11, 3), to: DateTime(2026, 11, 10));
      expect(RpRange.fromKey(c.key, now: _now), c);
      expect(RpRange.fromKey('thisMonth', now: DateTime(2026, 12, 5)).from, DateTime(2026, 12, 1));
      expect(RpRange.fromKey('شيء', now: _now).preset, RpPreset.thisMonth);
      expect(RpRange.fromKey(null, now: _now).preset, RpPreset.thisMonth);
    });

    test('الفرق: بلا أساس (صفر أو مجهول) ⇐ null لا «∞»، والسالب بقيمته المطلقة', () {
      expect(rpDelta(110, 100), closeTo(0.10, 1e-9));
      expect(rpDelta(5, 0), isNull);
      expect(rpDelta(5, null), isNull);
      expect(rpDelta(-50, -100), closeTo(0.5, 1e-9));
    });
  });

  group('RpPrefs', () {
    test('الموظّفون: الحفظ الأقدم (نصٌّ واحد لكلّ شركة) يُقرأ موظّفاً واحداً — وبلا قيمٍ فارغة', () async {
      SharedPreferences.setMockInitialValues({
        'report.v2.t': jsonEncode({
          'p': 'thisMonth',
          'e': {'open': '7', _kSup: '', _kEarth: null},
          'ot': '11',
        }),
      });
      final v = await RpPrefs.load('t', now: _now, openTag: '11');
      expect(v.employees, {
        RpPrefs.openGroup: {'7'},
      });
      expect(v.hasPeople, isTrue);
    });

    test('مدراء الشركة المفتوحة يُحفظون معها ويُسقطون حين تُفتح غيرها — ومفاتيح «كل الشركات» تبقى', () async {
      SharedPreferences.setMockInitialValues({});
      final v = RpFilterValue(
        range: RpRange.of(RpPreset.lastMonth, now: _now),
        compare: false,
        managers: {
          RpPrefs.openGroup: {'101'},
          _kEarth: {'5'},
        },
        employees: {
          RpPrefs.openGroup: {'7', '9'},
          _kSup: {'8'},
        },
        types: const ['ADMIN_EXPENSE'],
      );
      await RpPrefs.save('t', v, openTag: '11');
      final same = await RpPrefs.load('t', now: _now, openTag: '11');
      expect(same.range.preset, RpPreset.lastMonth);
      expect(same.compare, isFalse);
      expect(same.types, ['ADMIN_EXPENSE']);
      expect(same.managers, {
        RpPrefs.openGroup: {'101'},
        _kEarth: {'5'},
      });
      expect(same.employees, {
        RpPrefs.openGroup: {'7', '9'},
        _kSup: {'8'},
      });
      final other = await RpPrefs.load('t', now: _now, openTag: 'earthlink:22');
      expect(other.managers, {
        _kEarth: {'5'},
      }, reason: '«علي» (101) في شركةٍ لا يصير 101 في غيرها');
      expect(other.employees, {
        _kSup: {'8'},
      });
      expect(other.range.preset, RpPreset.lastMonth, reason: 'الفترة والنوع ليسا من شركة');
      expect(other.types, ['ADMIN_EXPENSE']);
    });
  });

  // ═══════════════════════════════ ٢) الأرقام ═══════════════════════════════

  group('FinanceView', () {
    test('البطاقة الكبرى: «الصافي» النقديّ بلا كلفة، و«صافي الربح بعد كلفة الباقات» معها — وفرقها عن السابقة', () {
      const k = FinanceKPIs(activateCashSum: 1000, debtPaySum: 500, expensesSum: 200, balanceAddSum: 100, activateNonCashSum: 400);
      final h = FinanceView.hero(k, const FinanceKPIs(activateCashSum: 1000));
      expect(h.label, 'الصافي');
      expect(h.value, 1300); // 1500 − 200 (إضافة الدين 100 لا تُطرح — ١٨ ديسمبر)
      expect(h.delta, closeTo(0.3, 1e-9));
      const withCost = FinanceKPIs(activateCashSum: 1000, activateNonCashSum: 400, expensesSum: 200, packageCost: PackageCostKpis(sum: 300));
      final c = FinanceView.hero(withCost, null);
      expect(c.label, 'صافي الربح بعد كلفة الباقات');
      expect(c.value, 900); // المبيعات 1400 − 200 − 300
      expect(c.delta, isNull);
      expect(FinanceView.hero(const FinanceKPIs(expensesSum: 50), null).tone, RpTone.loss);
    });

    test('البطاقات: «تسديد الديون» بلا المقدّم نقداً، و«إضافة دين» اليدويّة وحدها، والمشروطة حين يوجد ما تعرضه', () {
      const k = FinanceKPIs(debtPaySum: 900, creditCashSum: 300, balanceAddSum: 500, balanceAddSalesSum: 200, creditCompSum: 40);
      final byId = {for (final x in FinanceView.kpis(k, null)) x.id: x};
      expect(byId[FinanceKpiIds.debtPay]!.value, 600);
      expect(byId[FinanceKpiIds.debtAdd]!.value, 300);
      expect(byId[FinanceKpiIds.creditCash]!.value, 300);
      expect(byId[FinanceKpiIds.creditComp]!.value, 40);
      expect(byId[FinanceKpiIds.expenses]!.upIsGood, isFalse);
      expect(byId.containsKey(FinanceKpiIds.packageCost), isFalse, reason: 'لا كلفة ⇒ لا بطاقة «صفر»');
      final plain = {for (final x in FinanceView.kpis(const FinanceKPIs(), null)) x.id};
      expect(plain.contains(FinanceKpiIds.creditCash), isFalse);
      expect(plain.contains(FinanceKpiIds.goodsRevenue), isFalse);
    });

    test('«الحوالات» (٢٦ نوفمبر): «المال المستلم» = الكاش + ما سُحب للصندوق، والمعلّقة بسطرٍ تحته — والصافي كما هو', () {
      // شكل kpis.tw كما يرسله الخادم حرفاً (transferPay.financeTwOut — tests/finance-tw.unit.test.js)
      const tw = {
        'withdrawn': 30000,
        'withdrawn_by_via': [
          {'via': 'master', 'label': 'ماستر', 'sum': 30000},
        ],
        'pending_now': 60000,
        'pending_by_via': [
          {'via': 'zaincash', 'label': 'زين كاش', 'sum': 30000},
          {'via': 'master', 'label': 'ماستر', 'sum': 30000},
        ],
      };
      const byVia = {
        'cash': 1250000,
        'transfers_sum': 260000,
        'transfers': [
          {'key': 'zaincash', 'via': 'zaincash', 'label': 'زين كاش', 'sum': 175000, 'count': 5},
          {'key': 'master', 'via': 'master', 'label': 'ماستر', 'sum': 85000, 'count': 2},
        ],
      };
      final k = FinanceKPIs.fromJson({'activate_cash_sum': 1000000, 'debt_pay_sum': 510000, 'expenses_sum': 200000, 'cash_by_via': byVia, 'tw': tw});
      expect([k.tw!.withdrawn, k.tw!.pendingNow, k.tw!.withdrawnByVia.single.label, k.tw!.pendingByVia.length], [30000, 60000, 'ماستر', 2]);
      expect(k.totalCashRevenue, 1510000);
      final cash = FinanceView.kpis(k, const FinanceKPIs(activateCashSum: 900000)).firstWhere((x) => x.id == FinanceKpiIds.cash);
      expect(cash.label, 'المال المستلم');
      expect(cash.value, 1280000, reason: '1,510,000 − 260,000 حوالات بالفترة + 30,000 سُحبت');
      expect(cash.hint, 'كاش 1,250,000 • سُحب من الحوالات 30,000 • بالحوالات لم تُسحب 60,000');
      expect(cash.delta, isNull, reason: 'السابقة بلا السحب — لا فرقٌ مضلّل');
      expect(FinanceView.hero(k, null).value, 1310000, reason: 'الصافي كما هو: 1,510,000 − 200,000');
      expect(FinanceView.heroNote(k), 'نقد + حوالات − المصاريف');
      // سحبٌ بلا حوالةٍ بالفترة: الكاش كلّه + المسحوب
      final only = FinanceKPIs.fromJson({'activate_cash_sum': 500000, 'tw': tw});
      final c2 = FinanceView.kpis(only, null).firstWhere((x) => x.id == FinanceKpiIds.cash);
      expect([c2.label, c2.value, c2.hint], ['المال المستلم', 530000, 'كاش 500,000 • سُحب من الحوالات 30,000 • بالحوالات لم تُسحب 60,000']);
      expect(FinanceView.heroNote(only), 'الإيراد النقدي − المصاريف');
      // بلا الاثنين (خادمٌ أقدم، فلتر موظّفٍ/نوع، «كل الشركات»): البطاقة كما كانت حرفاً
      final plain = FinanceKPIs.fromJson({'activate_cash_sum': 500000});
      expect(plain.tw, isNull);
      final c3 = FinanceView.kpis(plain, const FinanceKPIs(activateCashSum: 400000)).firstWhere((x) => x.id == FinanceKpiIds.cash);
      expect([c3.label, c3.value, c3.hint, c3.delta], ['الإيراد النقدي', 500000, null, closeTo(0.25, 1e-9)]);
      expect(FinanceKPIs.fromJson({'tw': 'x'}).tw, isNull);
    });

    test('حركات البطاقة: ما يصنع رقمها وحده', () {
      final logs = [
        _log(1, 'SUBSCRIBER_ACTIVATE', 35000, desc: 'تفعيل نقدي'),
        _log(2, 'SUBSCRIBER_ACTIVATE', 45000, desc: 'تفعيل غير نقدي'),
        _log(3, 'BALANCE_ADD', 45000, desc: 'إضافة دين'),
        _log(4, 'BALANCE_ADD', -10000, desc: 'إضافة رصيد', credit: true, kind: 'cash'),
        _log(5, 'BALANCE_ADD', 15000, desc: 'دين - بيع #12'),
        _log(6, 'BALANCE_DEDUCT', 20000),
        _log(7, 'ADMIN_EXPENSE', 5000),
      ];
      List<int> ids(String id) => [for (final l in logs.where(FinanceView.drill(id))) l.id];
      expect(ids(FinanceKpiIds.activateCash), [1]);
      expect(ids(FinanceKpiIds.activateNonCash), [2]);
      expect(ids(FinanceKpiIds.debtAdd), [3], reason: 'لا المقدّم ولا دين البيع');
      expect(ids(FinanceKpiIds.creditCash), [4]);
      expect(ids(FinanceKpiIds.debtPay), [6]);
      expect(ids(FinanceKpiIds.expenses), [7]);
      expect(ids(FinanceKpiIds.cash), [1, 4, 6], reason: 'ما دخل الصندوق نقداً');
      expect(ids(FinanceKpiIds.hero).length, logs.length);
    });

    test('الأيّام: بتوقيت الجهاز، الأحدث أوّلاً، مجموع كلّ يوم نقدُه، و[limit] يقصّ السطور لا العدد', () {
      final logs = [
        _log(1, 'SUBSCRIBER_ACTIVATE', 35000, desc: 'تفعيل نقدي', at: '2026-11-22 09:00:00'),
        _log(2, 'SUBSCRIBER_ACTIVATE', 45000, desc: 'تفعيل غير نقدي', at: '2026-11-22 08:00:00'),
        _log(3, 'BALANCE_DEDUCT', 20000, at: '2026-11-21 22:30:00'),
        _log(4, 'ADMIN_EXPENSE', 5000, at: '2026-11-20 10:00:00'),
      ];
      String day(String at) => iqDateOf(DateTime.parse('${at.replaceFirst(' ', 'T')}Z').toLocal());
      final days = FinanceView.days(logs, limit: 3);
      final order = <String>[];
      for (final l in logs) {
        if (!order.contains(day(l.createdAt))) order.add(day(l.createdAt));
      }
      expect([for (final d in days) d.date], order.take(days.length).toList());
      num cash(FinanceLog l) => l.id == 1 ? 35000 : (l.id == 3 ? 20000 : 0); // غير النقديّ والصرفيّة لا يدخلان «واصل»
      for (final d in days) {
        final mine = logs.where((l) => day(l.createdAt) == d.date);
        expect(d.sum, mine.fold<num>(0, (a, l) => a + cash(l)), reason: d.date);
        expect(d.count, mine.length, reason: 'عدد اليوم كلّه ولو قُصّت سطوره');
      }
      expect(days.fold<int>(0, (a, d) => a + d.rows.length), 3);
      final r = FinanceView.row(logs.last);
      expect(r.negative, isTrue);
      expect(r.tone, RpTone.loss);
    });

    test('البحث: الاسم واليوزر والوصف، والأرقام بأيّ صيغة', () {
      final logs = [
        _log(1, 'SUBSCRIBER_ACTIVATE', 1, first: 'زهراء', user: 'z44'),
        _log(2, 'SUBSCRIBER_ACTIVATE', 1, first: 'علي', user: 'ali7', desc: 'FTTH 50'),
      ];
      expect([for (final l in FinanceView.search(logs, 'زهر')) l.id], [1]);
      expect([for (final l in FinanceView.search(logs, 'Z٤٤')) l.id], [1]);
      expect([for (final l in FinanceView.search(logs, 'ftth')) l.id], [2]);
      expect(FinanceView.search(logs, '  ').length, 2);
    });

    test('«يوماً بيوم»: أيّامٌ متّصلة بترتيبها ولو عبرت الشهر، والغائب صفر، وما زاد عن شهرين شهراً شهراً', () {
      final series = [
        FinanceDayRow(day: DateTime(2026, 10, 30), revenue: 700, count: 1),
        FinanceDayRow(day: DateTime(2026, 11, 2), revenue: 900, count: 1),
      ];
      final last30 = FinanceView.trend(series, RpRange.of(RpPreset.last30, now: _now));
      expect(last30.length, 30);
      expect([for (final p in last30) p.day], [for (var d = 24; d <= 31; d++) d, for (var d = 1; d <= 22; d++) d]);
      expect(last30[6].a, 700);
      expect(last30[9].a, 900);
      expect(last30.where((p) => p.a != 0).length, 2);
      final year = FinanceView.trend(series, RpRange.of(RpPreset.thisYear, now: _now));
      expect([for (final p in year) p.day], [for (var m = 1; m <= 11; m++) m]);
      expect(year[9].a, 700);
      expect(year[10].a, 900);
      expect(FinanceView.trend(series, RpRange.of(RpPreset.today, now: _now)), isEmpty);
    });

    test('السطور مقطوعةٌ عند سقف الخادم أو حين يقول إنّها ناقصة', () {
      FinanceReport rep(int n, {List<String> parts = const []}) => FinanceReport(
            kpis: const FinanceKPIs(),
            recentLogs: [for (var i = 0; i < n; i++) _log(i, 'SUBSCRIBER_EXTEND', 1)],
            unavailableParts: parts,
          );
      expect(FinanceView.truncated(rep(10)), isFalse);
      expect(FinanceView.truncated(rep(PackageCostKpis.recentLogsServerCap)), isTrue);
      expect(FinanceView.truncated(rep(3, parts: ['recent_logs'])), isTrue);
    });
  });

  // ═══════════════════════════════ ٢ب) التصدير كاملاً ═══════════════════════════════

  group('FinanceExportLoader', () {
    // شهرٌ مزدحم: [perDay] حركة يوميّاً من ١ إلى ٢٢ نوفمبر، والخادم يرسل من الفترة الأحدثَ بسقف 1000 — كالحقيقيّ
    List<FinanceLog> busy({int perDay = 60, Map<int, int> extra = const {}}) => [
          for (var d = 22; d >= 1; d--)
            for (var k = (perDay + (extra[d] ?? 0)) - 1; k >= 0; k--)
              _log(d * 10000 + k, 'DEBT_PAY', 1000,
                  at: '2026-11-${d.toString().padLeft(2, '0')} ${(6 + k ~/ 60 % 12).toString().padLeft(2, '0')}:${(k % 60).toString().padLeft(2, '0')}:00'),
        ];
    String key(DateTime d, {bool end = false}) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} ${end ? '23:59:59' : '00:00:00'}';
    FinanceReport rep(List<FinanceLog> all, DateTime a, DateTime b) => FinanceReport(
          kpis: const FinanceKPIs(),
          recentLogs: all
              .where((l) => l.createdAt.compareTo(key(a)) >= 0 && l.createdAt.compareTo(key(b, end: true)) <= 0)
              .take(PackageCostKpis.recentLogsServerCap)
              .toList(),
        );
    final from = DateTime(2026, 11, 1), to = DateTime(2026, 11, 22);

    test('مقصوصٌ عند 1000 ⇒ يُجلب كاملاً بأجزاء، الأحدث أوّلاً، بلا تكرارٍ ولا نقص', () async {
      final all = busy(); // 1320
      final asked = <String>[];
      final first = rep(all, from, to);
      expect(first.recentLogs.length, 1000, reason: 'ما يصل اليوم للشهر كلّه');
      final r = await FinanceExportLoader.load(
        from: from,
        to: to,
        first: first,
        fetch: (a, b) async {
          asked.add('${_d(a)}–${_d(b)}');
          return (ok: true, data: rep(all, a, b), error: null);
        },
      );
      expect(r.logs.length, all.length);
      expect([for (final l in r.logs) l.id], [for (final l in all) l.id], reason: 'الترتيب نفسه (الأحدث أوّلاً) بلا تكرار');
      expect(r.complete, isTrue);
      expect(r.requests, asked.length);
      expect(asked, ['2026/11/12–2026/11/22', '2026/11/01–2026/11/11']);
    });

    test('غير مقصوص ⇒ ما وصل نفسه بلا أيّ طلب', () async {
      final all = busy(perDay: 10);
      var calls = 0;
      final r = await FinanceExportLoader.load(
          from: from, to: to, first: rep(all, from, to), fetch: (a, b) async => (ok: true, data: null, error: (calls++).toString()));
      expect(r.logs.length, 220);
      expect(calls, 0);
      expect(r.complete, isTrue);
    });

    test('يومٌ وحده فوق 1000 ⇒ آخر 1000 منه ويُسمّى؛ وبقيّة الأيّام كاملة', () async {
      final all = busy(perDay: 20, extra: {15: 1100});
      final r = await FinanceExportLoader.load(
          from: from, to: to, first: rep(all, from, to), fetch: (a, b) async => (ok: true, data: rep(all, a, b), error: null));
      expect(r.gaps, ['2026/11/15: آخر 1000 حركة منه فقط']);
      expect(r.logs.length, all.length - 120);
      expect(r.logs.where((l) => l.createdAt.startsWith('2026-11-14')).length, 20);
    });

    test('جزءٌ تعذّر ⇒ يُسمّى بفترته ولا يُسقط غيره؛ وحدّ الطلبات يُسمّى ما بقي', () async {
      final all = busy();
      final r = await FinanceExportLoader.load(
        from: from,
        to: to,
        first: rep(all, from, to),
        fetch: (a, b) async =>
            a.day == 1 ? (ok: false, data: null, error: 'انتهت الجلسة') : (ok: true, data: rep(all, a, b), error: null),
      );
      expect(r.gaps, ['2026/11/01 – 2026/11/11: تعذّر جلبها (انتهت الجلسة)']);
      expect(r.logs.length, 660);
      final capped = await FinanceExportLoader.load(
          from: from, to: to, first: rep(all, from, to), maxRequests: 1, fetch: (a, b) async => (ok: true, data: rep(all, a, b), error: null));
      expect(capped.gaps.single, startsWith('2026/11/01 – 2026/11/11: لم يُجلب'));
      expect(capped.logs.length, 660);
    });

    test('الشركة قالت إنّ سجلّها ناقص ⇒ يُصدَّر ما وصل ويُسمّى', () async {
      final r = await FinanceExportLoader.load(
        from: from,
        to: to,
        first: FinanceReport(kpis: const FinanceKPIs(), recentLogs: [_log(1, 'DEBT_PAY', 1)], unavailableParts: const ['recent_logs']),
        fetch: (a, b) async => throw StateError('لا طلب'),
      );
      expect(r.logs.length, 1);
      expect(r.gaps.single, contains('لم يُقرأ كاملاً'));
    });
  });

  // ═══════════════════════════════ ٣) الشاشة ═══════════════════════════════

  group('الشاشة', () {
    setUpAll(visualSetUpAll);
    late _Server server;

    Future<void> up({Map<String, Object>? prefs}) async {
      server = _Server(await visualSetUp(s1bSasOwner));
      ApiClient.dio.httpClientAdapter = server;
      if (prefs != null) SharedPreferences.setMockInitialValues(prefs);
      FinanceReportV2Screen.clock = () => _now;
    }

    Future<void> down(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      MergedMode.reset();
      FinanceReportV2Screen.clock = DateTime.now;
      await visualTearDown();
    }

    Future<void> open(WidgetTester t) async {
      await pumpVisual(t, const VisualDevice('', Size(430, 2400), 2), home: (_) => const FinanceReportV2Screen());
      for (var i = 0; i < 10; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> merged(WidgetTester t) async {
      AccountApi.tokenSource = ({bool force = false}) async => 'acct';
      MergedMode.reset();
      MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies());
      expect(await t.runAsync(() => MergedMode.enter()), isTrue);
    }

    RpHeroKpi hero(WidgetTester t) => t.widget<RpHeroKpi>(find.byType(RpHeroKpi));

    // المالك (٢٣ نوفمبر): «ماكدر اختار اكثر من موظف بالفلاتر بجميع التقارير»
    // ايرث لنك (d9 ٢٣ نوفمبر): صرفيّاتها والربح بعد الكلفة للحساب كلّه — لا تُفرز بالموظّف؛ يُقال تحت البطاقة الكبرى
    testWidgets('ايرث لنك بفلتر موظّف: «الصرفيّات والربح بعد الكلفة للحساب كلّه» تحت البطاقة الكبرى', (t) async {
      await up(prefs: {
        'report.v2.finance': jsonEncode({
          'p': 'thisMonth',
          'e': {
            'open': ['7'],
          },
          'ot': 'supernet:12',
        }),
      });
      ProviderService.debugSet('earthlink');
      try {
        await open(t);
        expect(hero(t).notes.any((n) => n.startsWith('ايرث لنك: الصرفيّات والربح بعد الكلفة للحساب كلّه')), isTrue);
        expect(t.takeException(), isNull);
      } finally {
        ProviderService.debugSet(null);
        await down(t);
      }
    });

    testWidgets('موظّفون محفوظون ⇒ أسماؤهم في الشارة ورأس الملفّ بلا فتح الورقة (كانت «موظّف، موظّف»)', (t) async {
      await up(prefs: {
        'report.v2.finance': jsonEncode({
          'p': 'thisMonth',
          'e': {
            'open': ['7', '9'],
          },
          'ot': 'supernet:12',
        }),
      });
      ApiClient.dio.httpClientAdapter = _People(server);
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      try {
        await open(t);
        expect(find.text('الموظّفون: علي كاظم، زينب حسن'), findsOneWidget);
        await t.scrollUntilVisible(find.text('Excel'), 600, scrollable: find.byType(Scrollable).first);
        await t.tap(find.text('Excel'));
        for (var i = 0; i < 10; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(got.single.details, contains('الموظّفون: علي كاظم، زينب حسن'));
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('الورقة: الموظّف يُختار أكثر من واحد كالمدراء، ولمسةٌ ثانية تلغيه', (t) async {
      await up();
      RpFilterValue? got;
      try {
        await pumpVisual(t, const VisualDevice('', Size(430, 2400), 2),
            home: (_) => Scaffold(
                  body: RpFilterSheet(
                    subtitle: 'التقرير الماليّ · هذا الشهر',
                    initial: RpFilterValue(range: RpRange.of(RpPreset.thisMonth, now: _now)),
                    people: const [
                      RpPeopleGroup(key: 'open', employees: [RpPerson('7', 'علي الموظّف'), RpPerson('9', 'زينب الموظّفة'), RpPerson('11', 'حسين')]),
                    ],
                    types: const [],
                    now: _now,
                    onDone: (v) => got = v,
                  ),
                ));
        await t.pump();
        expect(find.textContaining('واحدٌ أو أكثر'), findsOneWidget);
        for (final n in ['علي الموظّف', 'زينب الموظّفة', 'حسين', 'حسين']) {
          await t.ensureVisible(find.text(n));
          await t.tap(find.text(n));
          await t.pump();
        }
        await t.ensureVisible(find.text('عرض النتائج'));
        await t.tap(find.text('عرض النتائج'));
        await t.pump();
        expect(got?.employees, {
          'open': {'7', '9'},
        });
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    for (final echo in [true, false]) {
      testWidgets('موظّفان: employee_ids لكلّ طلب (الفترة والمقارنة) — ${echo ? 'الخادم يطبّقها ⇒ الأرقام' : 'خادمٌ قديم ⇒ «لا يدعم بعد» بلا أرقام'}',
          (t) async {
        await up(prefs: {
          'report.v2.finance': jsonEncode({
            'p': 'thisMonth',
            'c': true,
            'e': {
              'open': ['9', '7'],
            },
            'ot': 'supernet:12',
          }),
        });
        server.echoEmployees = echo;
        try {
          await open(t);
          expect(server.finance, isNotEmpty);
          for (final (_, q) in server.finance) {
            expect(q['employee_ids'], '7,9');
            expect(q.containsKey('employee_id'), isFalse, reason: 'لا employee_id مع اثنين');
          }
          if (echo) {
            expect(find.byType(RpHeroKpi), findsOneWidget);
            expect(find.textContaining('الموظّفون: '), findsOneWidget);
            expect(find.textContaining(kEmployeesUnsupported), findsNothing);
          } else {
            expect(find.textContaining(kEmployeesUnsupported), findsWidgets);
            expect(find.byType(RpHeroKpi), findsNothing, reason: 'لا أرقامٌ غير مفلترة كأنّها مفلترة');
          }
          expect(t.takeException(), isNull);
        } finally {
          await down(t);
        }
      });
    }

    testWidgets('«+ الفرعيّين» على الشارة حين ضُمّوا فعلاً — بشجرة parent_id، ولا قبلها', (t) async {
      for (final tree in [true, false]) {
        await up(prefs: {
          'report.v2.finance': jsonEncode({
            'p': 'thisMonth',
            'c': false,
            'm': {
              'open': ['101'],
            },
            'ws': true,
            'mm': 'actor',
            'ot': 'supernet:12',
          }),
        });
        server.managers = [
          {'id': 101, 'username': 'ali', if (tree) 'parent_id': null},
          {'id': 102, 'username': 'sub1', if (tree) 'parent_id': 101},
        ];
        try {
          await open(t);
          final ids = '${server.finance.first.$2['user_ids']}'.split(',');
          if (tree) {
            expect(ids.toSet(), {'101', '102'}, reason: 'مع فرعيّه');
            expect(find.textContaining('+ الفرعيّين'), findsOneWidget);
          } else {
            expect(ids, ['101']);
            expect(find.textContaining('+ الفرعيّين'), findsNothing, reason: 'لا شجرة ⇒ لا فرعيّون ضُمّوا ⇒ لا وعد بهم');
            expect(find.textContaining('المدير: ali'), findsOneWidget);
          }
          expect(t.takeException(), isNull);
        } finally {
          await down(t);
        }
      }
    });

    testWidgets('شركة منفردة: هذا الشهر حتى اليوم ثمّ الأيّام نفسها من الشهر الماضي بسطرٍ واحد — والصافي وفرقه', (t) async {
      await up();
      try {
        await open(t);
        expect(server.finance.length, 2);
        final (k1, cur) = server.finance[0];
        expect(k1, isNull, reason: 'الشركة المفتوحة بلا توجيه');
        expect(cur['date_from'], '2026-11-01 00:00:00');
        expect(cur['date_to'], '2026-11-22 23:59:59');
        expect(cur['limit_logs'], '2000');
        final (_, prev) = server.finance[1];
        expect(prev['date_from'], '2026-10-01 00:00:00');
        expect(prev['date_to'], '2026-10-22 23:59:59');
        expect(prev['limit_logs'], '1', reason: 'المقارنة أرقامٌ وحدها');
        expect(hero(t).kpi.value, 10300000);
        expect(hero(t).kpi.delta, closeTo((10300000 - 9270000) / 9270000, 1e-9));
        // «يوماً بيوم» أُلغي (المالك ٢٢ نوفمبر) — يبقى خطّ الصافي الصغير في البطاقة الكبرى من السلسلة نفسها
        expect(find.byType(RpTrendCard), findsNothing);
        expect(hero(t).spark.length, 22);
        expect(find.byType(RpCompanyChips), findsNothing);
        expect(find.byType(RpCompanyTable), findsNothing);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('لمس بطاقة ⇒ حركاتها وحدها؛ والبحث يصفّي الحركات', (t) async {
      await up();
      try {
        await open(t);
        await t.tap(find.text('تفعيل بالدين'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        final sheet = find.byType(RpDrillSheet);
        expect(sheet, findsOneWidget);
        expect(find.descendant(of: sheet, matching: find.text('حسن كاظم')), findsOneWidget);
        expect(find.descendant(of: sheet, matching: find.text('محمد عبد الله')), findsNothing);
        // بحثٌ داخل حركات الرقم (المالك ٢٢ نوفمبر: «أضف إمكانيّة بحث هنا»)
        final field = find.descendant(of: sheet, matching: find.byType(TextField));
        expect(field, findsOneWidget);
        await t.enterText(field, 'لا أحد بهذا الاسم');
        await t.pump(const Duration(milliseconds: 200));
        expect(find.descendant(of: sheet, matching: find.text('حسن كاظم')), findsNothing);
        expect(find.descendant(of: sheet, matching: find.text('لا حركة تطابق «لا أحد بهذا الاسم»')), findsOneWidget);
        await t.enterText(field, 'حسن');
        await t.pump(const Duration(milliseconds: 200));
        expect(find.descendant(of: sheet, matching: find.text('حسن كاظم')), findsOneWidget);
        Navigator.of(t.element(sheet)).pop();
        await t.pump(const Duration(milliseconds: 400));
        await t.pump(const Duration(seconds: 1));
        expect(find.byType(RpDrillSheet), findsNothing);

        await unfold(t, RpRowsCard);
        final rows = find.byType(RpRowsCard);
        await t.enterText(find.descendant(of: rows, matching: find.byType(TextField)), 'زهراء');
        await t.pump(const Duration(milliseconds: 200));
        expect(find.descendant(of: rows, matching: find.text('زهراء محمود')), findsOneWidget);
        expect(find.descendant(of: rows, matching: find.text('محمد عبد الله')), findsNothing);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('الأقسام الفرعيّة مطويّةٌ أوّل مرّة — المهمّات ظاهرة، ولمسة العنوان تفتح القسم، والشاشة تتذكّره', (t) async {
      await up(prefs: {});
      try {
        await open(t);
        // المهمّات: البطل والبطاقات ظاهرة
        expect(find.byType(RpHeroKpi), findsOneWidget);
        expect(find.byType(RpKpiGrid), findsOneWidget);
        // الفرعيّة: العنوان وحده — لا تبويبات «قسّم حسب» ولا حقل بحث الحركات ولا سطورها
        final rows = find.byType(RpRowsCard);
        expect(find.descendant(of: rows, matching: find.byType(TextField)), findsNothing);
        expect(find.descendant(of: rows, matching: find.text('زهراء محمود')), findsNothing);
        expect(find.descendant(of: rows, matching: find.text('الحركات')), findsOneWidget);
        final brk = find.byType(RpBreakdownCard);
        expect(find.descendant(of: brk, matching: find.text('قسّم حسب')), findsOneWidget);
        expect(find.descendant(of: brk, matching: find.byType(SingleChildScrollView)), findsNothing);

        await unfold(t, RpRowsCard);
        expect(find.descendant(of: rows, matching: find.byType(TextField)), findsOneWidget);
        expect(find.descendant(of: rows, matching: find.text('زهراء محمود')), findsWidgets);
        // الأوقات صباحاً ومساءً (المالك ٢٢ نوفمبر) وبسطرٍ RTL: الرقم ثمّ الكلمة
        final clock = RegExp(r'^(1[0-2]|[1-9]):[0-5]\d (صباحاً|مساءً)$');
        final times = find.descendant(of: rows, matching: find.byWidgetPredicate((w) => w is Text && clock.hasMatch(w.data ?? '')));
        expect(times, findsWidgets);
        for (final e in times.evaluate()) {
          expect(Directionality.of(e), TextDirection.rtl, reason: (e.widget as Text).data);
        }
        expect(find.descendant(of: rows, matching: find.byWidgetPredicate((w) => w is Text && RegExp(r'^\d{2}:\d{2}$').hasMatch(w.data ?? ''))),
            findsNothing, reason: 'لا وقت بساعة ٢٤');
        // البحث ثمّ الطيّ: يُذكر تحت العنوان، ويعود في الحقل حين يُفتح — لا قائمةٌ محصورةٌ ببحثٍ لا يُرى
        await t.enterText(find.descendant(of: rows, matching: find.byType(TextField)), 'زهراء');
        await t.pump(const Duration(milliseconds: 200));
        await unfold(t, RpRowsCard);
        expect(find.descendant(of: rows, matching: find.byType(TextField)), findsNothing);
        expect(find.descendant(of: rows, matching: find.text('البحث: «زهراء»')), findsOneWidget);
        await unfold(t, RpRowsCard);
        final field = t.widget<TextField>(find.descendant(of: rows, matching: find.byType(TextField)));
        expect(field.controller?.text, 'زهراء');
        expect(find.descendant(of: rows, matching: find.text('محمد عبد الله')), findsNothing);
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));

        // فتحٌ جديد للتقرير: الحركات مفتوحة كما تُركت، و«قسّم حسب» مطويّ
        await t.pumpWidget(const SizedBox());
        await open(t);
        expect(find.descendant(of: find.byType(RpRowsCard), matching: find.byType(TextField)), findsOneWidget);
        expect(find.descendant(of: find.byType(RpBreakdownCard), matching: find.byType(SingleChildScrollView)), findsNothing);
        final saved = (await t.runAsync(SharedPreferences.getInstance))!.getString('report.v2.finance.folds');
        expect(jsonDecode(saved!), {'rows': true});
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    test('RpFolds: الافتراض، والمحفوظ يغلبه، والتالف يُتجاهل', () async {
      SharedPreferences.setMockInitialValues({'report.v2.x.folds': jsonEncode({'a': true, 'b': 'نعم', 'c': false})});
      final f = RpFolds('x', const {'c': true, 'd': true});
      expect([f.open('a'), f.open('c'), f.open('d'), f.open('z')], [false, true, true, false], reason: 'قبل التحميل: الافتراض');
      await f.load();
      expect([f.open('a'), f.open('b'), f.open('c'), f.open('d')], [true, false, false, true]);
      f.toggle('d');
      await Future<void>.delayed(Duration.zero);
      final g = RpFolds('x', const {'d': true});
      await g.load();
      expect(g.open('d'), isFalse);
      SharedPreferences.setMockInitialValues({'report.v2.y.folds': 'ليس JSON'});
      final h = RpFolds('y', const {'k': true});
      await h.load();
      expect(h.open('k'), isTrue);
    });

    testWidgets('آخر 30 يوماً: من ٢٤ أكتوبر، والمقارنة بالثلاثين قبلها، و«يوماً بيوم» بترتيبه عبر الشهرين', (t) async {
      await up(prefs: {'report.v2.finance': jsonEncode({'p': 'last30'})});
      try {
        await open(t);
        expect(server.finance[0].$2['date_from'], '2026-10-24 00:00:00');
        expect(server.finance[1].$2['date_from'], '2026-09-24 00:00:00');
        expect(server.finance[1].$2['date_to'], '2026-10-23 23:59:59');
        expect(find.byType(RpTrendCard), findsNothing, reason: '«يوماً بيوم» أُلغي (المالك ٢٢ نوفمبر)');
        expect(hero(t).spark.length, 30, reason: 'الأيّام الثلاثون عبر الشهرين بترتيبها');
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('فلتر النوع: الأرقام من السطور كالشاشة السابقة، بلا طلب مقارنة ولا «يوماً بيوم»', (t) async {
      await up(prefs: {
        'report.v2.finance': jsonEncode({
          'p': 'thisMonth',
          't': ['SUBSCRIBER_ACTIVATE_CASH'],
        }),
      });
      try {
        await open(t);
        expect(server.finance.length, 1, reason: 'لا مقارنة تحت فلتر النوع ⇒ لا طلب لها');
        expect(hero(t).kpi.value, 70000, reason: 'تفعيلان نقديّان 35,000 من السطور');
        expect(hero(t).kpi.delta, isNull);
        expect(find.byType(RpTrendCard), findsNothing);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('«مع الفرعيّين» مطفأٌ افتراضاً: «s» القديم المحفوظ true لا يُورَث — المدير المختار وحده ولو وصلت الشجرة', (t) async {
      await up(prefs: {
        'report.v2.finance': jsonEncode({
          'p': 'thisMonth',
          'c': false,
          'm': {
            'open': ['101'],
          },
          's': true,
          'mm': 'actor',
          'ot': 'supernet:12',
        }),
      });
      server.managers = [
        {'id': 101, 'username': 'ali', 'parent_id': null},
        {'id': 102, 'username': 'sub1', 'parent_id': 101},
      ];
      try {
        await open(t);
        expect('${server.finance.first.$2['user_ids']}'.split(','), ['101'], reason: 'قرار المالك: الفرعيّون من المفتاح وحده');
        expect(find.textContaining('+ الفرعيّين'), findsNothing);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('فلتر النوع بالوضع الصارم (type_filter): أرقام الخادم للفترة كاملةً لا السطور، والمقارنة بالطلب نفسه', (t) async {
      await up(prefs: {
        'report.v2.finance': jsonEncode({
          'p': 'thisMonth',
          't': ['SUBSCRIBER_ACTIVATE_CASH'],
        }),
      });
      server.strict = true;
      try {
        await open(t);
        expect(server.finance.length, 2, reason: 'الصارم يُقارَن');
        final (_, cur) = server.finance[0];
        expect([cur['strict_types'], cur['action_types'], cur['limit_logs']], ['1', 'SUBSCRIBER_ACTIVATE_CASH', '2000']);
        final (_, prev) = server.finance[1];
        expect([prev['strict_types'], prev['action_types'], prev['limit_logs']], ['1', 'SUBSCRIBER_ACTIVATE_CASH', '1']);
        expect(hero(t).kpi.value, 10300000, reason: 'رقم الخادم للفترة كاملةً — لا 70,000 من السطور');
        expect(hero(t).kpi.delta, closeTo((10300000 - 9270000) / 9270000, 1e-9));
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('فلتر الباقة بالوضع الصارم: الأسماء كما يطلبها الخادم و«بلا باقة» برمزه، أرقام الخادم، والمقارنة بالفلتر نفسه', (t) async {
      await up(prefs: {
        'report.v2.finance': jsonEncode({
          'p': 'thisMonth',
          'pk': ['|Gaming 100', '|بلا باقة'],
          'ot': 'supernet:12',
        }),
      });
      server.strict = true;
      try {
        await open(t);
        expect(server.finance.length, 2, reason: 'الصارم يُقارَن');
        final (_, cur) = server.finance[0];
        expect(cur['strict_types'], '1');
        expect(cur['action_types'], isNull, reason: 'باقةٌ بلا نوع');
        expect(jsonDecode('${cur['packages']}'), ['Gaming 100', ':none:activate']);
        final (_, prev) = server.finance[1];
        expect([prev['strict_types'], prev['packages'], prev['limit_logs']], ['1', cur['packages'], '1']);
        expect(hero(t).kpi.value, 10300000, reason: 'رقم الخادم بفلتره');
        expect(find.textContaining('الباقة: Gaming 100'), findsOneWidget);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('فلتر الباقة وخادمٌ لا يطبّقه (بلا type_filter): يُقال تحت الرقم لا صفرٌ ولا رقمٌ بلا فلترٍ صامت', (t) async {
      await up(prefs: {
        'report.v2.finance': jsonEncode({
          'p': 'thisMonth',
          'c': false,
          'pk': ['|Gaming 100'],
          'ot': 'supernet:12',
        }),
      });
      try {
        await open(t);
        expect(hero(t).notes.any((n) => n.contains('فلتر الباقة لا يطبّقه')), isTrue, reason: '${hero(t).notes}');
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('فلتر النوع وخادمٌ لا يعرف الوضع الصارم (بلا type_filter): من السطور كما كان — والطلب يحمل المعاملين', (t) async {
      await up(prefs: {
        'report.v2.finance': jsonEncode({
          'p': 'thisMonth',
          't': ['SUBSCRIBER_ACTIVATE_CASH'],
        }),
      });
      try {
        await open(t);
        expect(server.finance.single.$2['strict_types'], '1');
        expect(hero(t).kpi.value, 70000, reason: 'تفعيلان نقديّان 35,000 من السطور');
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    // المالك (٢٥ ديسمبر) على المؤجَّل: «سويهن كلهن» — البطاقتان بتقرير «كل الشركات» لكلّ شركةٍ باسمها، للعرض (الصرف من صفحتها)
    testWidgets('كل الشركات: «رواتب مستحقّة» و«عمولات الموظفين» لكلّ شركةٍ بطلبها — بلا «صرف»، وبلا «بعد العمولات» لشركتين', (t) async {
      await up();
      server.dueFor[_kSup] = dueJson();
      server.commFor[_kSup] = commJson();
      try {
        await merged(t);
        await open(t);
        expect(server.cards.toSet(), {(_kSup, 'salary-due'), (_kEarth, 'salary-due'), (_kSup, 'commissions'), (_kEarth, 'commissions')},
            reason: 'كلّ شركةٍ بمفتاحها، ولا طلب للمفتوحة بلا مفتاح');
        expect(find.byKey(const ValueKey('co-cards-$_kSup')), findsOneWidget);
        expect(find.byKey(const ValueKey('co-cards-$_kEarth')), findsNothing, reason: 'لا مستحقّ ولا عمولة لها ⇒ لا بطاقة');
        expect(find.byKey(const ValueKey('salary-due-card-$_kSup')), findsOneWidget);
        expect(find.byKey(const ValueKey('salary-due-total')), findsOneWidget);
        expect(find.byKey(const ValueKey('salary-due-pay-7')), findsNothing, reason: 'للعرض: الصرف من صفحة الشركة');
        expect(find.text('صرف'), findsNothing);
        expect(find.byKey(const ValueKey('salary-due-note')), findsOneWidget);
        expect(find.byKey(const ValueKey('emp-comm-card-$_kSup')), findsOneWidget);
        expect(find.byKey(const ValueKey('emp-comm-net')), findsNothing, reason: 'الرقم الكبير لشركتين — لا «بعد العمولات»');
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('كل الشركات بشركةٍ واحدة مختارة: بطاقتاها هي، و«بعد العمولات» من صافيها', (t) async {
      await up(prefs: {
        'report.v2.finance': jsonEncode({
          'p': 'thisMonth',
          'co': [_kSup],
        }),
      });
      server.dueFor[_kSup] = dueJson();
      server.commFor[_kSup] = commJson();
      server.dueFor[_kEarth] = dueJson();
      try {
        await merged(t);
        await open(t);
        expect(server.cards.toSet(), {(_kSup, 'salary-due'), (_kSup, 'commissions')}, reason: 'الشركة غير المختارة لا تُسأل');
        expect(find.byKey(const ValueKey('salary-due-card-$_kSup')), findsOneWidget);
        expect(find.byKey(const ValueKey('co-cards-$_kEarth')), findsNothing);
        expect(find.byKey(const ValueKey('emp-comm-net')), findsOneWidget, reason: 'الرقم الكبير رقمها وحدها');
        expect(find.text('صرف'), findsNothing);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('كل الشركات: كلّ شركةٍ بمفتاحها ومديرها، والمجموع = جمع الشركات، و«الشركات · 2 من 2»', (t) async {
      await up();
      try {
        await merged(t);
        await open(t);
        final cur = [for (final r in server.finance) if (r.$2['limit_logs'] == '2000') r];
        expect({for (final r in cur) r.$1: r.$2['user_ids']}, {_kSup: '11', _kEarth: 'earthlink:22'});
        expect(server.finance.where((r) => r.$2['limit_logs'] == '1').length, 2, reason: 'مقارنةٌ لكلّ شركة');
        final table = t.widget<RpCompanyTable>(find.byType(RpCompanyTable));
        expect(table.lines.map((l) => l.state), everyElement(RpCompanyState.ok));
        expect(table.total[2], 10300000 + 7519000);
        expect(hero(t).kpi.value, 17819000); // 10,300,000 + 7,519,000
        expect(hero(t).kpi.delta, isNotNull);
        expect(find.text('الشركات · 2 من 2'), findsOneWidget);
        expect(table.outside, isNull);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    Future<void> tapExport(WidgetTester t, String label) async {
      await t.scrollUntilVisible(find.text(label), 600, scrollable: find.byType(Scrollable).first);
      await t.tap(find.text(label));
      for (var i = 0; i < 16; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    List<Map<String, Object?>> busyMonth() => [
          for (var d = 22; d >= 1; d--)
            for (var k = 59; k >= 0; k--)
              {
                'id': d * 1000 + k,
                'action_type': k.isEven ? 'SUBSCRIBER_ACTIVATE' : 'DEBT_PAY',
                'action_description': k.isEven ? 'تفعيل نقدي — FTTH 50 ميغا' : 'تسديد دين',
                'amount': k.isEven ? 35000 : 20000,
                'admin_username': 'admin@sup',
                'user_username': 'u${d * 1000 + k}',
                'user_firstname': 'مشترك',
                'user_lastname': '${d * 1000 + k}',
                'created_at': '2026-11-${d.toString().padLeft(2, '0')} ${(6 + k ~/ 10).toString().padLeft(2, '0')}:${(k % 10 * 5).toString().padLeft(2, '0')}:00',
              },
        ];

    testWidgets('التصدير: شهرٌ فوق 1000 حركة يخرج كاملاً (لا آخر 1000)، بالنوع المختار، ورأسه يسمّي الفلاتر', (t) async {
      await up(prefs: {
        'report.v2.finance': jsonEncode({
          'p': 'thisMonth',
          't': ['SUBSCRIBER_ACTIVATE_CASH'],
        }),
      });
      server.month = busyMonth(); // 1320 حركة، نصفها تفعيلٌ نقديّ
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      try {
        await open(t);
        await tapExport(t, 'Excel');
        expect(got, hasLength(1));
        final r = got.single;
        expect(r.how, 'csv');
        expect(r.rows.length, 660, reason: 'كلّ تفعيلات الشهر النقديّة — لا ما في آخر 1000 حركة وحدها (500)');
        expect(r.rows.every((row) => row.contains('تفعيل نقدي — FTTH 50 ميغا')), isTrue);
        expect(r.details, contains('عدد الحركات: 660'));
        expect(r.details.any((d) => d.startsWith('النوع: ')), isTrue);
        expect(r.details.any((d) => d.startsWith('ناقص')), isFalse);
        expect(r.subtitle, contains('2026/11/01 – 2026/11/22'));
        expect(server.finance.length, 3, reason: 'الشهر ثمّ نصفاه — لا مقارنة تحت فلتر النوع');
        // ملفّ Excel نفسه يبدأ بالعنوان والفلاتر ثمّ الجدول
        final table = ReportExportActions.csvTable(title: r.title, subtitle: r.subtitle, details: r.details, columns: r.columns, rows: r.rows);
        expect(table.first, [r.title]);
        expect(table[table.length - r.rows.length - 1], r.columns);
        expect(t.takeException(), isNull);
      } finally {
        ReportExportActions.debugSink = null;
        await down(t);
      }
    });

    // «الترتيب بالنقر» (المالك ٢٣ نوفمبر): الشاشة مقصوصة (آخر 1000) ⇒ ترتيبٌ غير الافتراض يجلب الفترة كلّها مرّةً (نافذة التقدّم نفسها)
    // فـ«الأكبر» من خارج آخر 1000 يصعد أوّلاً؛ والتصدير بما جُلب بلا جلبٍ ثانٍ، ورأسه يسمّي الترتيب.
    testWidgets('رتّب حسب المبلغ والشاشة مقصوصة: الفترة كلّها مرّةً، والأكبر القديم أوّلاً، والتصدير بلا جلبٍ ثانٍ', (t) async {
      await up(prefs: {
        'report.v2.finance': jsonEncode({'p': 'thisMonth'}),
        'report.v2.finance.folds': jsonEncode({'rows': true}),
      });
      final month = busyMonth();
      month[month.length - 5]['amount'] = 999000; // حركةٌ قديمة (١ نوفمبر) خارج آخر 1000
      server.month = month;
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      try {
        await open(t);
        RpRowsCard card() => t.widget<RpRowsCard>(find.byType(RpRowsCard));
        expect(card().total, 1000);
        expect(card().note, contains('تُعرض آخر 1000'));
        expect(card().days.first.flat, isFalse);
        final before = server.finance.length;
        final chip = find.byKey(RpSortChips.chipKey('amount'));
        await t.scrollUntilVisible(chip, 300, scrollable: find.byType(Scrollable).first);
        await t.tap(chip);
        for (var i = 0; i < 24; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(server.finance.length, greaterThan(before), reason: 'جُلبت الفترة كلّها للترتيب');
        expect(card().total, 1320);
        expect(card().note, startsWith('مرتّبةٌ من كلّ حركات الفترة'));
        final rows = card().days.single.rows;
        expect(rows.first.amount, 999000, reason: 'الأكبر في الفترة كلّها — من خارج آخر 1000');
        expect(rows.first.date, '2026/11/01');
        expect(rows.take(40).skip(1).every((r) => r.amount == 35000), isTrue);
        final fetched = server.finance.length;
        await tapExport(t, 'Excel');
        expect(server.finance.length, fetched, reason: 'التصدير بما جُلب للترتيب — لا جلبٌ ثانٍ');
        final r = got.single;
        expect(r.rows.length, 1320);
        expect(r.rows.first.contains('999000'), isTrue, reason: 'الملفّ بترتيب الشاشة');
        expect(r.details, contains('مرتّب حسب: المبلغ — الأكبر أوّلاً'));
        // الرجوع للتاريخ ⇒ آخر 1000 كما كانت بلا طلب
        final chipDate = find.byKey(RpSortChips.chipKey('date'));
        await t.ensureVisible(chipDate);
        await t.pump(const Duration(milliseconds: 100));
        await t.tap(chipDate);
        await t.pump(const Duration(milliseconds: 200));
        expect(card().total, 1000);
        expect(card().days.first.flat, isFalse);
        expect(server.finance.length, fetched);
        expect(t.takeException(), isNull);
      } finally {
        ReportExportActions.debugSink = null;
        await down(t);
      }
    });

    testWidgets('التصدير يتبع البحث كما على الشاشة، وتصدير بطاقةٍ ملموسة حركاتها وحدها', (t) async {
      await up();
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      try {
        await open(t);
        await unfold(t, RpRowsCard);
        final rows = find.byType(RpRowsCard);
        await t.scrollUntilVisible(find.descendant(of: rows, matching: find.byType(TextField)), 600,
            scrollable: find.byType(Scrollable).first);
        await t.enterText(find.descendant(of: rows, matching: find.byType(TextField)), 'زهراء');
        await t.pump(const Duration(milliseconds: 200));
        await tapExport(t, 'PDF');
        expect(got.single.how, 'pdf');
        expect(got.single.rows.length, 1);
        expect(got.single.rows.single, contains('زهراء محمود'));
        expect(got.single.details, contains('بحث: «زهراء»'));
        expect(got.single.columnWeights, isNotNull, reason: 'الاسم والوصف أعرض — كالتقرير السابق');
        expect(got.single.summary, isEmpty, reason: 'بطاقات الشاشة لا تصف صفوف البحث ⇒ لا ملخّص في رأس الـPDF');

        got.clear();
        await t.scrollUntilVisible(find.text('تفعيل بالدين'), -600, scrollable: find.byType(Scrollable).first);
        await t.tap(find.text('تفعيل بالدين'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(find.byType(RpDrillSheet), findsOneWidget);
        await t.tap(find.text('تصدير هذه الحركات'));
        for (var i = 0; i < 6; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(got.single.how, 'share');
        expect(got.single.title, 'تفعيل بالدين');
        expect([for (final r in got.single.rows) r[0]], ['حسن كاظم'], reason: 'حركات البطاقة وحدها، والبحث للقائمة لا للبطاقة');
        expect(got.single.details, contains('الحركات: تفعيل بالدين'));
        expect(got.single.summary, isEmpty, reason: 'حركات بطاقةٍ وحدها ⇒ لا بطاقات الشاشة كلّها');
        expect(t.takeException(), isNull);
      } finally {
        ReportExportActions.debugSink = null;
        await down(t);
      }
    });

    // تصميم الـPDF (٢٦ نوفمبر — المالك: «معلومات اوضح»): رأس الملفّ يحمل بطاقات الشاشة نفسها — عناوينها وقيمها حرفاً.
    testWidgets('PDF بلا بحث: البطاقة الكبرى ثمّ بطاقات الشاشة في رأسه بقيمها كما على الشاشة', (t) async {
      await up();
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      try {
        await open(t);
        // «احسب كلفة الباقات» (١٨ ديسمبر): الرقم الكبير الذي يراه يخرج أوّلاً بالملفّ
        final onScreen = [t.widget<RpHeroKpi>(find.byType(RpHeroKpi)).kpi, ...t.widget<RpKpiGrid>(find.byType(RpKpiGrid).first).kpis];
        await tapExport(t, 'PDF');
        final r = got.single;
        expect(r.how, 'pdf');
        expect([for (final s in r.summary) s.label], [for (final k in onScreen) k.label]);
        expect([for (final s in r.summary) s.value], [for (final k in onScreen) k.text]);
        expect(r.summary.first.label, 'الصافي');
        expect(r.summary.firstWhere((s) => s.label == 'المصاريف').tone, PdfTone.bad);
        expect(t.takeException(), isNull);
      } finally {
        ReportExportActions.debugSink = null;
        await down(t);
      }
    });

    testWidgets('«الحوالات» (٢٦ نوفمبر): «المال المستلم» وبطاقة الطرق بما سُحب ورصيد الآن من ردّ التقرير نفسه، والملفّ يسمّيهما', (t) async {
      await up();
      server.kpisExtra = {
        'cash_by_via': {
          'cash': 11200000,
          'transfers_sum': 250000,
          'transfers': [
            {'key': 'zaincash', 'via': 'zaincash', 'label': 'زين كاش', 'sum': 175000, 'count': 5},
            {'key': 'master', 'via': 'master', 'label': 'ماستر', 'sum': 75000, 'count': 2},
          ],
        },
        'tw': {
          'withdrawn': 100000,
          'withdrawn_by_via': [
            {'via': 'master', 'label': 'ماستر', 'sum': 100000},
          ],
          'pending_now': 210000,
          'pending_by_via': [
            {'via': 'zaincash', 'label': 'زين كاش', 'sum': 175000},
            {'via': 'master', 'label': 'ماستر', 'sum': 35000},
          ],
        },
      };
      server.pots = {
        'available': true,
        'pots': [
          {'key': 'zaincash', 'via': 'zaincash', 'name': null, 'label': 'زين كاش', 'received': 175000, 'withdrawn': 0, 'balance': 175000, 'count': 5},
          {'key': 'master', 'via': 'master', 'name': null, 'label': 'ماستر', 'received': 135000, 'withdrawn': 100000, 'balance': 35000, 'count': 3},
        ],
        'total': 210000,
        'withdrawals': [
          {'id': 7, 'via': 'master', 'name': null, 'label': 'ماستر', 'amount': 100000, 'kind': 'withdraw', 'ref_id': null, 'voided': false, 'note': null, 'created_at': '2026-11-20 18:10:00'},
        ],
        'can_withdraw': true,
      };
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      try {
        await open(t);
        final cash = t.widget<RpKpiGrid>(find.byType(RpKpiGrid).first).kpis.firstWhere((k) => k.id == FinanceKpiIds.cash);
        // 11,450,000 (كاش 11,200,000 + حوالات 250,000) ⇒ بيدك 11,200,000 + 100,000 سُحب = 11,300,000
        expect([cash.label, cash.value, cash.hint], ['المال المستلم', 11300000, 'كاش 11,200,000 • سُحب من الحوالات 100,000 • بالحوالات لم تُسحب 210,000']);
        expect(hero(t).kpi.value, 10300000, reason: 'الصافي لا يتغيّر');
        expect(hero(t).note, 'نقد + حوالات − المصاريف');
        if (find.byKey(const ValueKey('finance-tw-withdrawn')).evaluate().isEmpty) await unfold(t, CashByViaCard);
        await t.ensureVisible(find.byKey(const ValueKey('finance-cash-by-via')));
        await t.pump();
        expect(find.descendant(of: find.byKey(const ValueKey('finance-cash-by-via')), matching: find.text('المستلم حسب الطريقة')), findsOneWidget);
        expect(find.descendant(of: find.byKey(const ValueKey('finance-tw-withdrawn')), matching: find.textContaining('100,000')), findsOneWidget);
        // «رصيد الحوالات» بأزراره تحت بطاقة الطرق (بطاقة «تسوية الحساب» نفسها) — وسطر المجموع لا يتكرّر فيها
        expect(server.paths.where((x) => x == '/api/v2/transfer-pots').length, 1, reason: 'tw يقول إنّ شيئاً ينتظر السحب');
        expect(find.byKey(const ValueKey('finance-transfer-pots-now')), findsNothing);
        await t.ensureVisible(find.byKey(const ValueKey('transfer-pots-card')));
        await t.pump();
        expect(find.byKey(const ValueKey('transfer-pot-zaincash')), findsOneWidget);
        expect(find.byKey(const ValueKey('transfer-pot-master')), findsOneWidget);
        expect(t.widget<Text>(find.byKey(const ValueKey('transfer-pots-total'))).data, 'IQD 210,000');
        // «سحب للصندوق» من التقرير ⇒ السحب نفسه (كامل الرصيد افتراضاً) ثمّ يُقرأ التقرير من جديد
        final reads = server.finance.length;
        await t.ensureVisible(find.byKey(const ValueKey('transfer-withdraw-zaincash')));
        await t.pump();
        await t.tap(find.byKey(const ValueKey('transfer-withdraw-zaincash')));
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        await t.tap(find.byKey(const ValueKey('transfer-withdraw-confirm')));
        for (var i = 0; i < 12; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(server.withdraws.length, 1);
        expect([server.withdraws.single['paid_via'], server.withdraws.single['amount']], ['zaincash', 175000]);
        expect(server.finance.length, greaterThan(reads), reason: '«المال المستلم» يُقرأ من جديد بعد السحب');
        expect(server.paths.where((x) => x == '/api/v2/transfer-pots').length, greaterThanOrEqualTo(2));
        await tapExport(t, 'PDF');
        final r = got.single;
        expect(r.details, contains('منه: كاش IQD 11,200,000 · زين كاش IQD 175,000 · ماستر IQD 75,000'));
        expect(r.details, contains('المال المستلم: IQD 11,300,000 (كاش IQD 11,200,000 + سُحب من الحوالات IQD 100,000) · بالحوالات لم تُسحب: IQD 210,000'));
        final s = r.summary.firstWhere((x) => x.label == 'المال المستلم');
        expect(s.hint, cash.hint);
        expect(t.takeException(), isNull);
      } finally {
        ReportExportActions.debugSink = null;
        await down(t);
      }
    });

    testWidgets('«الحوالات»: لا شيء ينتظر السحب (tw.pending_now = 0) ⇒ لا طلب رصيدٍ ولا بطاقة، وسطر المسحوب وحده', (t) async {
      await up();
      server.pots = {'available': true, 'pots': [], 'total': 0, 'withdrawals': [], 'can_withdraw': true};
      server.kpisExtra = {
        'cash_by_via': {
          'cash': 11400000,
          'transfers_sum': 50000,
          'transfers': [
            {'key': 'master', 'via': 'master', 'label': 'ماستر', 'sum': 50000, 'count': 1},
          ],
        },
        'tw': {
          'withdrawn': 50000,
          'withdrawn_by_via': [
            {'via': 'master', 'label': 'ماستر', 'sum': 50000},
          ],
          'pending_now': 0,
          'pending_by_via': [],
        },
      };
      try {
        await open(t);
        final cash = t.widget<RpKpiGrid>(find.byType(RpKpiGrid).first).kpis.firstWhere((k) => k.id == FinanceKpiIds.cash);
        expect([cash.label, cash.value, cash.hint], ['المال المستلم', 11450000, 'كاش 11,400,000 • سُحب من الحوالات 50,000']);
        expect(server.paths, isNot(contains('/api/v2/transfer-pots')));
        expect(find.byKey(const ValueKey('transfer-pots-card')), findsNothing);
        expect(find.byKey(const ValueKey('finance-transfer-pots-now')), findsNothing);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    // المالك (٢١ ديسمبر): «كملهن» — كلّ ميزةٍ بـ«كل الشركات» كصفحة الشركة. كان المجموع يُسقط cash_by_via وtw ⇒ «الإيراد النقدي»
    // والحوالة التي لم تُسحب داخله، وبطاقة الطرق مخفيّة.
    testWidgets('كل الشركات: «المال المستلم» = ما بيد كلّ شركة، وبطاقة الطرق مجموعة بلا طلب «رصيد الحوالات» للمفتوحة، والملفّ يسمّيهما', (t) async {
      await up();
      // سوبرنت 11,450,000 نقداً (منها حوالات 250,000؛ سُحب 100,000؛ ينتظر 210,000) · ايرث لنك 8,359,000 (منها زين كاش 40,000 ينتظر)
      server.kpisExtraFor[_kSup] = {
        'cash_by_via': {
          'cash': 11200000,
          'transfers_sum': 250000,
          'transfers': [
            {'key': 'zaincash', 'via': 'zaincash', 'label': 'زين كاش', 'sum': 175000, 'count': 5},
            {'key': 'master', 'via': 'master', 'label': 'ماستر', 'sum': 75000, 'count': 2},
          ],
        },
        'tw': {
          'withdrawn': 100000,
          'withdrawn_by_via': [
            {'via': 'master', 'label': 'ماستر', 'sum': 100000},
          ],
          'pending_now': 210000,
          'pending_by_via': [
            {'via': 'zaincash', 'label': 'زين كاش', 'sum': 175000},
            {'via': 'master', 'label': 'ماستر', 'sum': 35000},
          ],
        },
      };
      server.kpisExtraFor[_kEarth] = {
        'cash_by_via': {
          'cash': 8319000,
          'transfers_sum': 40000,
          'transfers': [
            {'key': 'zaincash', 'via': 'zaincash', 'label': 'زين كاش', 'sum': 40000, 'count': 1},
          ],
        },
        'tw': {
          'withdrawn': 0,
          'withdrawn_by_via': [],
          'pending_now': 40000,
          'pending_by_via': [
            {'via': 'zaincash', 'label': 'زين كاش', 'sum': 40000},
          ],
        },
      };
      // لو سُئل «رصيد الحوالات» لكان للمفتوحة وحدها — رقمٌ مختلف يفضحه
      server.pots = {'available': true, 'pots': [], 'total': 999000, 'withdrawals': [], 'can_withdraw': true};
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      try {
        await merged(t);
        await open(t);
        final cash = t.widget<RpKpiGrid>(find.byType(RpKpiGrid).first).kpis.firstWhere((k) => k.id == FinanceKpiIds.cash);
        // النقد 19,809,000 − حوالات 290,000 = كاش 19,519,000؛ + سُحب 100,000 = بيدك 19,619,000؛ ينتظر 210,000 + 40,000
        expect([cash.label, cash.value, cash.hint], ['المال المستلم', 19619000, 'كاش 19,519,000 • سُحب من الحوالات 100,000 • بالحوالات لم تُسحب 250,000']);
        expect(hero(t).kpi.value, 17819000, reason: 'الصافي لا يتغيّر (10,300,000 + 7,519,000)');
        if (find.byKey(const ValueKey('finance-tw-withdrawn')).evaluate().isEmpty) await unfold(t, CashByViaCard);
        await t.ensureVisible(find.byKey(const ValueKey('finance-cash-by-via')));
        await t.pump();
        final card = find.byKey(const ValueKey('finance-cash-by-via'));
        expect(find.descendant(of: card, matching: find.text('المستلم حسب الطريقة')), findsOneWidget);
        expect(find.descendant(of: card, matching: find.text('IQD 215,000')), findsOneWidget, reason: 'زين كاش الشركتين معاً');
        expect(find.descendant(of: card, matching: find.text('IQD 19,809,000')), findsOneWidget, reason: 'المجموع نفسه');
        // رصيد الطرق من ردّي التقريرين — لا «تسوية الحساب» للمفتوحة، ولا قائمة طريقةٍ ولا «لمن؟» (للمفتوحة وحدها)
        expect(find.descendant(of: find.byKey(const ValueKey('finance-transfer-pots-now')), matching: find.text('IQD 250,000')), findsOneWidget);
        expect(server.paths, isNot(contains('/api/v2/transfer-pots')));
        expect(find.byKey(const ValueKey('transfer-pots-card')), findsNothing);
        expect(find.byKey(const ValueKey('finance-via-open-zaincash')), findsNothing);
        expect(find.byKey(const ValueKey('finance-via-hint')), findsNothing);
        expect(find.byKey(const ValueKey('finance-tw-withdrawn-toggle')), findsNothing);
        await tapExport(t, 'PDF');
        final r = got.single;
        expect(r.details, contains('منه: كاش IQD 19,519,000 · زين كاش IQD 215,000 · ماستر IQD 75,000'));
        expect(r.details, contains('المال المستلم: IQD 19,619,000 (كاش IQD 19,519,000 + سُحب من الحوالات IQD 100,000) · بالحوالات لم تُسحب: IQD 250,000'));
        expect(t.takeException(), isNull);
      } finally {
        ReportExportActions.debugSink = null;
        await down(t);
      }
    });

    testWidgets('كل الشركات: تقسيمٌ بلا tw بأيّ شركة ⇒ البطاقة بلا سطر رصيدٍ ولا طلب «رصيد الحوالات» (كان سيأتي للمفتوحة وحدها)', (t) async {
      await up();
      server.kpisExtraFor[_kEarth] = {
        'cash_by_via': {
          'cash': 8319000,
          'transfers_sum': 40000,
          'transfers': [
            {'key': 'zaincash', 'via': 'zaincash', 'label': 'زين كاش', 'sum': 40000, 'count': 1},
          ],
        },
      };
      server.pots = {'available': true, 'pots': [], 'total': 999000, 'withdrawals': [], 'can_withdraw': true};
      try {
        await merged(t);
        await open(t);
        final cash = t.widget<RpKpiGrid>(find.byType(RpKpiGrid).first).kpis.firstWhere((k) => k.id == FinanceKpiIds.cash);
        expect([cash.label, cash.value, cash.hint], ['المال المستلم', 19769000, 'كاش 19,769,000']);
        await t.ensureVisible(find.byKey(const ValueKey('finance-cash-by-via')));
        await t.pump();
        for (var i = 0; i < 4; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(server.paths, isNot(contains('/api/v2/transfer-pots')));
        expect(find.byKey(const ValueKey('finance-transfer-pots-now')), findsNothing);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('كل الشركات وفلتر النوع بلا الخادم الصارم: الأرقام من السطور ⇒ بلا تقسيم الحوالات (كالشركة الواحدة)', (t) async {
      await up(prefs: {
        'report.v2.finance': jsonEncode({
          'p': 'thisMonth',
          't': ['SUBSCRIBER_ACTIVATE_CASH'],
        }),
      });
      // سوبرنت بالخادم الصارم (أرقامه وتقسيمه منه)، وايرث لنك أقدم ⇒ أرقامها من سطورها — خليطٌ لا يُقسَّم
      server.strict = true;
      server.notStrict.add(_kEarth);
      server.kpisExtraFor[_kSup] = {
        'cash_by_via': {
          'cash': 11200000,
          'transfers_sum': 250000,
          'transfers': [
            {'key': 'zaincash', 'via': 'zaincash', 'label': 'زين كاش', 'sum': 250000, 'count': 5},
          ],
        },
      };
      try {
        await merged(t);
        await open(t);
        final cash = t.widget<RpKpiGrid>(find.byType(RpKpiGrid).first).kpis.firstWhere((k) => k.id == FinanceKpiIds.cash);
        expect(cash.label, 'الإيراد النقدي');
        expect(find.byKey(const ValueKey('finance-cash-by-via')), findsNothing);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('«لمن السحب»: فترةٌ فيها سحبٌ بلا حوالةٍ جديدة (لا cash_by_via) ⇒ بطاقة «السحب من الحوالات» بسطر السحب و«لمن؟» وحده', (t) async {
      await up();
      server.pots = {'available': true, 'pots': [], 'total': 0, 'withdrawals': [], 'can_withdraw': true};
      server.kpisExtra = {
        'tw': {
          'withdrawn': 35000,
          'withdrawn_by_via': [
            {'via': 'master', 'label': 'ماستر', 'sum': 35000},
          ],
          'pending_now': 0,
          'pending_by_via': [],
        },
      };
      try {
        await open(t);
        final card = find.byKey(const ValueKey('finance-cash-by-via'));
        await t.ensureVisible(card);
        expect(card, findsOneWidget, reason: 'سحبٌ بالفترة بلا حوالةٍ جديدة ⇒ البطاقة');
        expect(find.descendant(of: card, matching: find.text('السحب من الحوالات')), findsOneWidget);
        expect(find.descendant(of: card, matching: find.textContaining('المجموع (نفسه')), findsNothing);
        expect(find.byKey(const ValueKey('finance-tw-withdrawn-toggle')), findsOneWidget);
        expect(server.paths, isNot(contains('/api/v2/transfer-pots')), reason: 'لا قراءة قبل «لمن؟»');
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('التصدير في كل الشركات: عمود الشركة، والشركات المختارة في رأسه', (t) async {
      await up();
      final got = <ReportExportRequest>[];
      ReportExportActions.debugSink = (r) async => got.add(r);
      try {
        await merged(t);
        await open(t);
        await tapExport(t, 'Excel');
        final r = got.single;
        expect(r.columns.first, isNot('اسم المشترك'));
        expect(r.rows.length, 12);
        expect({for (final row in r.rows) row.first}, {'سوبرنت', 'ايرث لنك'});
        expect(r.details.first, 'الشركات: سوبرنت، ايرث لنك');
        expect(t.takeException(), isNull);
      } finally {
        ReportExportActions.debugSink = null;
        await down(t);
      }
    });

    testWidgets('كل الشركات: المتعذّرة تُسمّى خارج المجموع ولا تُجمع صفراً — و«أعد» يعيدها إليه', (t) async {
      await up();
      try {
        await merged(t);
        server.failing.add(_kEarth);
        await open(t);
        var table = t.widget<RpCompanyTable>(find.byType(RpCompanyTable));
        expect(table.lines.firstWhere((l) => l.company.key == _kEarth).state, RpCompanyState.failed);
        expect(table.outside, contains('ايرث لنك'));
        expect(hero(t).kpi.value, 10300000, reason: 'سوبرنت وحدها');

        server.failing.clear();
        await unfold(t, RpCompanyTable);
        await t.tap(find.text('أعد'));
        for (var i = 0; i < 8; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
          await t.pump(const Duration(milliseconds: 100));
        }
        table = t.widget<RpCompanyTable>(find.byType(RpCompanyTable));
        expect(table.lines.map((l) => l.state), everyElement(RpCompanyState.ok));
        expect(hero(t).kpi.value, 17819000); // 10,300,000 + 7,519,000
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });
  });
}
