import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/merged_finance_api.dart';
import 'package:rad_mysvcs/api/reports_api.dart';
import 'package:rad_mysvcs/screens/reports/v2/finance_report_v2_screen.dart';
import 'package:rad_mysvcs/screens/reports/v2/finance_view.dart';
import 'package:rad_mysvcs/screens/reports/v2/net_basis_toggle.dart';
import 'package:rad_mysvcs/screens/reports/v2/package_dist_v2_screen.dart';
import 'package:rad_mysvcs/screens/reports/v2/report_kit.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/report_net_basis.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'visual_perm/visual_perm_harness.dart';

// «احسب كلفة الباقات» (١٨ ديسمبر ٢٠٢٦ — المالك: «تمام بلش اي ضمنه وي ٢٢٠» على مقترح «وكلاء يريدون الصافي بلا طرح سعر الباقات»):
//  ١) [FinanceView] بالأساسين — أرقام صورة المالك: مبيعات 1,165,000 − مصاريف 405,000 − كلفة 734,000 = 26,000، والنقديّ
//     المستلم 955,000 − المصاريف 405,000 = 550,000؛ بلا كلفة (سوبرنت/الموظّف) لا اختيار ولا تغيير.
//  ٢) [ReportNetBasis]: النسخة المحلّيّة أوّلاً ثمّ الخادم، الحفظ يُعرض فوراً ويرجع إن تعذّر، الموظّف بلا طلب.
//  ٣) الشاشتان أمام خادمٍ وهميّ: المفتاح تحت البطاقة الكبرى يحفظ ويبدّل الرقم بلا طلب تقريرٍ جديد، وتقرير توزيع الباقات بلا «الربح».

final _now = DateTime(2026, 12, 18, 12);

Map<String, Object?> _kpis({bool prev = false, bool cost = true}) => {
      'activate_cash_sum': prev ? 800000 : 920000,
      'debt_pay_sum': 35000,
      'payments_sum': 0,
      'balance_deduct_sum': 0,
      'activate_non_cash_sum': prev ? 200000 : 245000,
      'balance_add_sum': 0,
      'expenses_sum': prev ? 300000 : 405000,
      'expenses_count': 4,
      'activations_count': 40,
      'extend_count': 3,
      if (cost) ...{'package_cost_sum': prev ? 600000 : 734000, 'cost_rows': 43, 'cost_known_rows': 43},
    };

FinanceKPIs _k({bool prev = false, bool cost = true, Map<String, Object?> extra = const {}}) =>
    FinanceKPIs.fromJson({..._kpis(prev: prev, cost: cost), ...extra}, includePackageCost: true);

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
        ...headers,
      },
    );

/// خادم الحساب (`/api/account/report-prefs`): ما حُفظ، وأجسام الحفظ، وتعذّرٌ عند الطلب.
class _Account implements HttpClientAdapter {
  String basis = 'cost';
  bool failPut = false;
  int gets = 0;
  final puts = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    if (o.uri.path != '/api/account/report-prefs') return _json(404, {'error': 'not-found'});
    expect(o.headers['x-account-token'], 'acct', reason: 'بتوكن الحساب لا توكن الصفحة');
    if (o.method.toUpperCase() == 'GET') {
      gets++;
      return _json(200, {'success': true, 'data': {'net_basis': basis}});
    }
    final body = o.data is String ? jsonDecode(o.data as String) as Map<String, dynamic> : Map<String, dynamic>.from(o.data as Map);
    puts.add(body);
    if (failPut) return _json(503, {'error': 'auth-unavailable'});
    basis = '${body['net_basis']}';
    return _json(200, {'success': true, 'data': {'net_basis': basis}});
  }

  @override
  void close({bool force = false}) {}
}

/// التقرير الماليّ بأرقام الصورة (والمقارنة بالأقلّ) فوق الحاضنة.
class _Finance implements HttpClientAdapter {
  _Finance(this.inner);
  final HttpClientAdapter inner;
  bool cost = true;
  int asked = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    if (o.method.toUpperCase() == 'GET' && o.uri.path == '/api/reports/finance') {
      asked++;
      final prev = o.queryParameters['limit_logs']?.toString() == '1';
      return _json(200, {
        'success': true,
        'data': {
          'kpis': _kpis(prev: prev, cost: cost),
          'perAdmin': const [],
          'timeseries': const [],
          'stacked': const [],
          'recentLogs': const [],
        },
      });
    }
    return inner.fetch(o, rs, cf);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _Account account;

  void hooks({bool employee = false}) {
    account = _Account();
    AccountApi.dio.httpClientAdapter = account;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    ReportNetBasis.uidSource = () => 'u1';
    ReportNetBasis.isEmployee = () => employee;
    ReportNetBasis.reset();
  }

  // ═══════════════════════════════ ١) الأرقام ═══════════════════════════════

  group('FinanceView بالأساسين', () {
    test('بعد كلفة الباقات (الافتراضيّ): الرقم والاسم والصيغة كما كانت حرفاً', () {
      final k = _k();
      expect(FinanceView.costKnown(k), isTrue);
      final h = FinanceView.hero(k, _k(prev: true));
      expect(h.label, 'صافي الربح بعد كلفة الباقات');
      expect(h.value, 26000);
      expect(h.delta, closeTo((26000 - 100000) / 100000, 1e-9));
      // صيغة «بعد الكلفة» كما كانت (مفتاح ترجمتها نفسه — لا ترجمة بهذه المجموعة) لا الصيغة النقديّة
      expect(FinanceView.heroNote(k), isNot(startsWith('المال المستلم')));
      final card = FinanceView.kpis(k, null).firstWhere((x) => x.id == FinanceKpiIds.packageCost);
      expect(card.hint, isNull);
    });

    test('النقديّ: «الصافي النقدي» = المستلم − المصاريف، والمقارنة بالأساس نفسه، والكلفة بطاقةٌ للعلم', () {
      final k = _k();
      final h = FinanceView.hero(k, _k(prev: true), cash: true);
      expect(h.label, 'الصافي النقدي');
      expect(h.value, 550000);
      expect(h.value, k.netCash);
      expect(h.delta, closeTo((550000 - 535000) / 535000, 1e-9));
      expect(FinanceView.heroNote(k, cash: true), 'المال المستلم 955,000 − المصاريف 405,000');
      expect(FinanceView.heroNote(k, mergedRule: true, cash: true), 'المال المستلم 955,000 − المصاريف 405,000',
          reason: 'قاعدةٌ واحدة ⇒ لا «بقاعدتين»');
      final card = FinanceView.kpis(k, null, cash: true).firstWhere((x) => x.id == FinanceKpiIds.packageCost);
      expect(card.value, 734000);
      expect(card.hint, 'لا تُطرح من الصافي');
    });

    test('النقديّ وتنبيهات الكلفة الناقصة: لا تنبيه (الكلفة لا تُطرح) — وبعد الكلفة تبقى', () {
      final k = _k(extra: {'cost_known_rows': 40});
      expect(FinanceView.heroNotes(k), isNotEmpty);
      expect(FinanceView.heroNotes(k, cash: true), isEmpty);
    });

    test('النقديّ بإضافة دينٍ يدويّة وبيع مواد: الدين اليدويّ لا يُطرح (المالك ١٨ ديسمبر)، وكلفة المواد تُطرح، والسطر يساوي الرقم', () {
      final k = _k(extra: {'balance_add_sum': 45000, 'sales_cost_sum': 12000, 'sales_count': 2, 'sales_cash_sum': 20000});
      expect(k.manualDebtAddSum, 45000, reason: 'بطاقة «إضافة دين» تبقى للعلم');
      final h = FinanceView.hero(k, null, cash: true);
      expect(h.value, 975000 - 405000 - 12000);
      expect(h.value, k.netCash);
      expect(FinanceView.heroNote(k, cash: true), 'المال المستلم 975,000 − المصاريف 405,000 − كلفة المواد 12,000');
    });

    test('الدين اليدويّ وحده لا يمسّ الصافي النقديّ (كالموقع) — دينٌ أُضيف ثمّ سُدّد يدخل نقداً يوم يُسدَّد', () {
      final base = _k(cost: false);
      final added = _k(cost: false, extra: {'balance_add_sum': 100000});
      expect(added.netCash, base.netCash, reason: 'يوم الإضافة: لا نقص');
      final paid = _k(cost: false, extra: {'debt_pay_sum': 135000});
      expect(paid.netCash, base.netCash + 100000, reason: 'يوم التسديد: +100,000 نقداً');
      expect(FinanceView.hero(added, null).value, base.netCash);
      expect(FinanceView.heroNote(added), isNot(contains('إضافة الدين')));
    });

    test('«كل الشركات» بالنقديّ: الرقم الكبير = مجموع صافي كلّ شركة (كصفّ «حسب الشركة» والموقع)، وسطره يساويه', () {
      final a = _k(extra: {'balance_add_sum': 45000}); // إضافة دين 45,000 لا تُطرح ⇒ 550,000
      // شركةٌ ديْنها اليدويّ «سالب» (البيع على الدين أكبر من الإضافة) — لا يمسّ النقديّ ⇒ 250,000
      final b = FinanceKPIs.fromJson(
          {'activate_cash_sum': 300000, 'expenses_sum': 50000, 'balance_add_sum': 10000, 'balance_add_sales_sum': 20000},
          includePackageCost: true);
      expect(a.netCash, 550000);
      expect(b.netCash, 250000);
      final sum = MergedFinanceApi.sumKpis([a, b]);
      final h = FinanceView.hero(sum, null, cash: true);
      expect(h.label, 'الصافي النقدي');
      expect(h.value, 800000, reason: 'مجموع صافي الشركتين');
      expect(FinanceView.heroNote(sum, mergedRule: true, cash: true), 'المال المستلم 1,255,000 − المصاريف 455,000');
      expect(FinanceView.hero(sum, null).value, a.profitAfterCost! + b.netCash, reason: 'بعد الكلفة كما كان: كلٌّ بقاعدته');
    });

    test('بلا كلفة (سوبرنت): لا اختيار — «الصافي» النقديّ كما كان مهما كان الأساس', () {
      final k = _k(cost: false);
      expect(FinanceView.costKnown(k), isFalse);
      for (final cash in [false, true]) {
        final h = FinanceView.hero(k, null, cash: cash);
        expect(h.label, 'الصافي');
        expect(h.value, 550000);
        expect(FinanceView.heroNote(k, cash: cash), FinanceView.heroNote(k));
      }
    });
  });

  // ═══════════════════════════════ ٢) الحفظ ═══════════════════════════════

  group('ReportNetBasis', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      hooks();
    });
    tearDown(ReportNetBasis.reset);

    test('النسخة المحلّيّة تُعرض أوّلاً ثمّ يحكم الخادم ويُحفظ ما قاله', () async {
      SharedPreferences.setMockInitialValues({'reports.net_basis.v1.u1': 'cash'});
      account.basis = 'cost';
      final seen = <bool>[];
      void l() => seen.add(ReportNetBasis.cash.value);
      ReportNetBasis.cash.addListener(l);
      await ReportNetBasis.ensure();
      ReportNetBasis.cash.removeListener(l);
      expect(seen, [true, false]);
      expect((await SharedPreferences.getInstance()).getString('reports.net_basis.v1.u1'), 'cost');
      await ReportNetBasis.ensure();
      expect(account.gets, 1, reason: 'مرّةً بالجلسة');
    });

    test('الحفظ: يُعرض فوراً ويُرسل للخادم ويُحفظ محلّيّاً', () async {
      await ReportNetBasis.ensure();
      expect(await ReportNetBasis.set(true), isTrue);
      expect(ReportNetBasis.cash.value, isTrue);
      expect(account.puts.single, {'net_basis': 'cash'});
      expect((await SharedPreferences.getInstance()).getString('reports.net_basis.v1.u1'), 'cash');
      expect(await ReportNetBasis.set(false), isTrue);
      expect(account.puts.last, {'net_basis': 'cost'});
    });

    test('تعذّر الحفظ ⇒ يرجع لما كان ويُقال (false)', () async {
      await ReportNetBasis.ensure();
      account.failPut = true;
      expect(await ReportNetBasis.set(true), isFalse);
      expect(ReportNetBasis.cash.value, isFalse);
      expect(account.basis, 'cost');
    });

    test('الموظّف: لا قراءة ولا حفظ — الافتراضيّ', () async {
      hooks(employee: true);
      await ReportNetBasis.ensure();
      expect(await ReportNetBasis.set(true), isFalse);
      expect(account.gets, 0);
      expect(account.puts, isEmpty);
      expect(ReportNetBasis.cash.value, isFalse);
    });

    test('حسابٌ آخر: لا يرث الاختيار — يُقرأ له من جديد', () async {
      account.basis = 'cash';
      await ReportNetBasis.ensure();
      expect(ReportNetBasis.cash.value, isTrue);
      ReportNetBasis.reset();
      expect(ReportNetBasis.cash.value, isFalse);
      ReportNetBasis.uidSource = () => 'u2';
      account.basis = 'cost';
      await ReportNetBasis.ensure();
      expect(ReportNetBasis.cash.value, isFalse);
      expect(account.gets, 2);
    });
  });

  // ═══════════════════════════════ ٣) الشاشتان ═══════════════════════════════

  group('الشاشة', () {
    setUpAll(visualSetUpAll);
    late _Finance server;

    Future<void> settle(WidgetTester t, [int n = 12]) async {
      for (var i = 0; i < n; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> up({String basis = 'cost', bool cost = true}) async {
      server = _Finance(await visualSetUp(s1bSasOwner));
      server.cost = cost;
      ApiClient.dio.httpClientAdapter = server;
      hooks();
      account.basis = basis;
      FinanceReportV2Screen.clock = () => _now;
      PackageDistV2Screen.clock = () => _now;
    }

    Future<void> down(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      MergedMode.reset();
      ReportNetBasis.reset();
      FinanceReportV2Screen.clock = DateTime.now;
      PackageDistV2Screen.clock = DateTime.now;
      await visualTearDown();
    }

    RpHeroKpi hero(WidgetTester t) => t.widget<RpHeroKpi>(find.byType(RpHeroKpi));

    Future<void> open(WidgetTester t, Widget screen) async {
      await pumpVisual(t, const VisualDevice('', Size(430, 2400), 2), home: (_) => screen);
      await settle(t);
    }

    testWidgets('التقرير الماليّ: المفتاح تحت البطاقة الكبرى، يطفأ ⇒ «الصافي النقدي» 550,000 ويُحفظ بلا طلب تقريرٍ جديد', (t) async {
      await up();
      try {
        await open(t, const FinanceReportV2Screen());
        expect(hero(t).kpi.label, 'صافي الربح بعد كلفة الباقات');
        expect(hero(t).kpi.value, 26000);
        expect(find.byType(NetBasisToggle), findsOneWidget);
        expect(t.widget<Switch>(find.byKey(const ValueKey('net-basis-switch'))).value, isTrue);
        final asked = server.asked;

        await t.ensureVisible(find.byKey(const ValueKey('net-basis-switch')));
        await t.tap(find.byKey(const ValueKey('net-basis-switch')));
        await settle(t, 6);
        expect(account.puts.single, {'net_basis': 'cash'});
        expect(hero(t).kpi.label, 'الصافي النقدي');
        expect(hero(t).kpi.value, 550000);
        expect(hero(t).note, 'المال المستلم 955,000 − المصاريف 405,000');
        expect(t.widget<Switch>(find.byKey(const ValueKey('net-basis-switch'))).value, isFalse);
        final grid = t.widget<RpKpiGrid>(find.byType(RpKpiGrid));
        expect(grid.kpis.firstWhere((k) => k.id == FinanceKpiIds.packageCost).hint, 'لا تُطرح من الصافي');
        expect(server.asked, asked, reason: 'الرقم من الردّ نفسه');
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('اختيارٌ محفوظ بالخادم (من الموقع مثلاً) ⇒ الشاشة تفتح به', (t) async {
      await up(basis: 'cash');
      try {
        await open(t, const FinanceReportV2Screen());
        expect(hero(t).kpi.label, 'الصافي النقدي');
        expect(hero(t).kpi.value, 550000);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('تعذّر الحفظ ⇒ الرقم يرجع والمفتاح، ورسالةٌ تقول ذلك', (t) async {
      await up();
      account.failPut = true;
      try {
        await open(t, const FinanceReportV2Screen());
        await t.ensureVisible(find.byKey(const ValueKey('net-basis-switch')));
        await t.tap(find.byKey(const ValueKey('net-basis-switch')));
        await settle(t, 6);
        expect(hero(t).kpi.label, 'صافي الربح بعد كلفة الباقات');
        expect(t.widget<Switch>(find.byKey(const ValueKey('net-basis-switch'))).value, isTrue);
        expect(find.text('تعذّر حفظ اختيارك الآن — أعد المحاولة'), findsOneWidget);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('بلا كلفة (سوبرنت): لا مفتاح، و«الصافي» كما كان', (t) async {
      await up(cost: false);
      try {
        await open(t, const FinanceReportV2Screen());
        expect(find.byType(NetBasisToggle), findsNothing);
        expect(hero(t).kpi.label, 'الصافي');
        expect(hero(t).kpi.value, 550000);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });

    testWidgets('توزيع الباقات: مطفأٌ ⇒ لا «الربح» (تبويباً ولا بطاقتين) والإيراد يبقى؛ ويُشغَّل ⇒ يعود', (t) async {
      await up(basis: 'cash');
      try {
        await open(t, const PackageDistV2Screen());
        expect(find.byType(NetBasisToggle), findsOneWidget);
        final card = t.widget<RpBreakdownCard>(find.byType(RpBreakdownCard));
        expect(card.tabs, ['المشتركون', 'الحركة', 'الإيراد']);
        final ids = {for (final k in t.widget<RpKpiGrid>(find.byType(RpKpiGrid)).kpis) k.id};
        expect(ids.contains('profit'), isFalse);
        expect(ids.contains('est'), isFalse);
        expect(hero(t).kpi.id, 'revenue');

        await t.ensureVisible(find.byKey(const ValueKey('net-basis-switch')));
        await t.tap(find.byKey(const ValueKey('net-basis-switch')));
        await settle(t, 6);
        expect(account.puts.single, {'net_basis': 'cost'});
        expect(t.widget<RpBreakdownCard>(find.byType(RpBreakdownCard)).tabs, ['المشتركون', 'الحركة', 'الإيراد', 'الربح']);
        expect({for (final k in t.widget<RpKpiGrid>(find.byType(RpKpiGrid)).kpis) k.id}.contains('profit'), isTrue);
        expect(t.takeException(), isNull);
      } finally {
        await down(t);
      }
    });
  });
}
