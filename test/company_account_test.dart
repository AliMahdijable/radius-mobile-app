import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_account_api.dart';
import 'package:rad_mysvcs/api/dashboard_api.dart';
import 'package:rad_mysvcs/screens/company_account/company_account_screen.dart';
import 'package:rad_mysvcs/screens/dashboard/widgets/stats_grid.dart';
import 'package:rad_mysvcs/screens/reports/v2/report_period.dart';
import 'package:rad_mysvcs/screens/reports/widgets/report_export.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'employee_ledger/ledger_fixture.dart' show LedgerDiskLoader;

/// «حسابي مع الشركة» (١٤ ديسمبر): النماذج، الصفحة (الملخّص، الحوالات بالشهر و«عرض المزيد»، سجلّ الديون، ما لا تعطيه الشركة لا يظهر ولا
/// يُطلب، «تعذّر» لا صفر)، الملفّ بكلّ صفوف التبويب، سطر «عليك للشركة» بالرئيسيّة، وأضيق شاشة بخطٍّ مكبّر.

Map<String, dynamic> _row(String id, String kind, num amount, String at, {String? note, String? by, num? balance}) =>
    {'id': id, 'kind': kind, 'amount': amount, 'at': at, 'note': note, 'by': by, 'balance': balance};

class _Server implements HttpClientAdapter {
  Map<String, dynamic> summary = {
    'success': true,
    'enabled': true,
    'caps': {'transfers': true, 'debt': true, 'journal': true},
    'owed': 3000000,
    'debt_value': -3000000,
    'balance': 2450000,
    'last_in': _row('31', 'in', 500000, '2026-12-06 18:21:53', by: 'staffA'),
  };
  final page1 = [
    _row('31', 'in', 500000, '2026-12-06 18:21:53', by: 'staffA', note: 'رصيد الأسبوع'),
    _row('30', 'in', 1000000, '2026-12-03 13:52:11', by: 'staffA', note: 'هديه'),
    _row('29', 'out', 200000, '2026-11-28 10:15:00', by: 'staffB'),
  ];
  final page2 = [_row('28', 'in', 750000, '2026-11-20 16:40:00', by: 'staffA')];
  final journal = [
    _row('12', 'debt', 1000000, '2026-12-03 13:52:11', balance: -3000000, note: 'deposit'),
    _row('11', 'paid', 500000, '2026-11-25 11:30:00', balance: -2000000),
    _row('10', 'debt', 2000000, '2026-11-05 09:10:00', balance: -2500000),
  ];
  bool failLists = false;

  /// خادمٌ أقدم لا يعرف الفترة ⇒ false (يعيد الكلّ بلا `period`).
  bool echoPeriod = true;
  final requests = <RequestOptions>[];

  /// all=1&from&to: حركات الفترة وحدها والفترة تعود بالردّ — كالخادم (server/companyAccountPeriod.js).
  Map<String, dynamic> _all(Map<String, dynamic> q, List<Map<String, dynamic>> rows, Map<String, dynamic> rest) {
    final from = q['from'] as String?, to = q['to'] as String?;
    if (from == null || to == null || !echoPeriod) return {'success': true, 'rows': rows, ...rest};
    final kept = rows.where((r) {
      final d = (r['at'] as String).substring(0, 10);
      return d.compareTo(from) >= 0 && d.compareTo(to) <= 0;
    }).toList();
    return {
      'success': true,
      'rows': kept,
      ...rest,
      'period': {'from': from, 'to': to}
    };
  }

  List<RequestOptions> hits(String path) => requests.where((r) => r.path == path).toList();

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(o);
    (int, Map<String, dynamic>) reply;
    final q = o.queryParameters;
    if (o.path == '/api/v2/company-account') {
      reply = (summary['success'] == true ? 200 : 409, summary);
    } else if (failLists) {
      reply = (409, {'success': false, 'code': 'COMPANY_ACCOUNT_UNAVAILABLE', 'message': 'تعذّرت قراءة حسابك من الشركة الآن — حاول بعد قليل'});
    } else if (o.path == '/api/v2/company-account/transfers') {
      if (q['all'] == '1') {
        reply = (200, _all(q, [...page1, ...page2], {'page': 1, 'more': false, 'truncated': false, 'unreadable': 0}));
      } else {
        final p = int.parse('${q['page']}');
        reply = (200, {'success': true, 'rows': p == 1 ? page1 : page2, 'page': p, 'more': p == 1, 'unreadable': 0});
      }
    } else if (o.path == '/api/v2/company-account/journal') {
      reply = (
        200,
        q['all'] == '1'
            ? _all(q, journal, {'page': 1, 'more': false, 'unreadable': 0})
            : {'success': true, 'rows': journal, 'page': 1, 'more': false, 'unreadable': 1}
      );
    } else {
      reply = (404, {'success': false});
    }
    return ResponseBody.fromString(jsonEncode(reply.$2), reply.$1, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

/// غير الساس: «الصفحة» نافذةٌ من سجلّ الشركة (قد تخلو) — الملخّص من [_Server] والقائمة من [windows] حتى [last].
class _Windows implements HttpClientAdapter {
  _Windows(this.base, this.windows, {required this.last, this.needsPw = false});
  final _Server base;
  final Map<int, List<Map<String, dynamic>>> windows;
  final int last;
  final bool needsPw;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (o.path != '/api/v2/company-account/transfers' || o.queryParameters['all'] == '1') return base.fetch(o, requestStream, cancelFuture);
    base.requests.add(o);
    final (int, Map<String, dynamic>) reply;
    if (needsPw) {
      reply = (
        409,
        {'success': false, 'code': 'COMPANY_ACCOUNT_NEEDS_DEPOSIT_PASSWORD', 'message': 'حركات الشحن تحتاج كلمة مرور الإيداع محفوظةً — احفظها من الإعدادات'}
      );
    } else {
      final p = int.parse('${o.queryParameters['page']}');
      reply = (200, {'success': true, 'rows': windows[p] ?? const [], 'page': p, 'more': p < last, 'unreadable': 0});
    }
    return ResponseBody.fromString(jsonEncode(reply.$2), reply.$1, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _Server server;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    server = _Server();
    ApiClient.dio.httpClientAdapter = server;
    PermissionsService.debugReset();
    CompanyAccountState.reset();
    MergedMode.active.value = false;
    CompanyAccountScreen.debugNow = () => DateTime(2026, 12, 15, 10);
  });

  tearDown(() {
    ReportExportActions.debugSink = null;
    PermissionsService.debugReset();
    CompanyAccountState.reset();
    CompanyAccountScreen.debugNow = DateTime.now;
  });

  Widget app(Widget child) => EasyLocalization(
        supportedLocales: const [Locale('ar'), Locale('en')],
        path: 'assets/translations',
        startLocale: const Locale('ar'),
        fallbackLocale: const Locale('ar'),
        saveLocale: false,
        assetLoader: const LedgerDiskLoader(),
        child: Builder(
          builder: (c) => MaterialApp(
            locale: c.locale,
            supportedLocales: c.supportedLocales,
            localizationsDelegates: c.localizationDelegates,
            home: Directionality(textDirection: TextDirection.rtl, child: child),
          ),
        ),
      );

  Future<void> phone(WidgetTester t, {double width = 640, double height = 2400}) async {
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  test('النماذج: الملخّص (الدين موجباً، الرصيد، آخر حوالة) والصفحة (نوعٌ مجهول يُسقط، unreadable يُعدّ)', () {
    final s = CompanyAccountSummary.fromJson(const {
      'enabled': true,
      'caps': {'transfers': false, 'debt': true, 'journal': true},
      'owed': 3000000,
      'balance': 2450000,
      'last_in': null,
    });
    expect(s.visible, isTrue);
    expect(s.owesNow, isTrue);
    expect(s.caps.bothTabs, isFalse);
    expect(s.balance, 2450000);
    final none = CompanyAccountSummary.fromJson(const {'enabled': true, 'caps': {}, 'owed': 5});
    expect(none.visible, isFalse);
    expect(none.owesNow, isFalse, reason: 'بلا caps.debt لا سطر');
    final unavailable = CompanyAccountSummary.fromJson(const {
      'enabled': true,
      'caps': {'debt': true},
      'owed': null,
      'debt_unavailable': true
    });
    expect(unavailable.owesNow, isFalse, reason: 'تعذّر ≠ دين');
    expect(unavailable.debtUnavailable, isTrue);
    final p = CaPage.fromJson(const {
      'rows': [
        {'id': '1', 'kind': 'in', 'amount': 5, 'at': '2026-12-06 18:21:53'},
        {'id': '2', 'kind': 'weird', 'amount': 5},
        {'id': '3', 'kind': 'debt', 'amount': 'x'},
      ],
      'more': true,
      'unreadable': 2,
    });
    expect(p.rows.map((r) => r.id), ['1']);
    expect(p.rows.first.at, DateTime(2026, 12, 6, 18, 21, 53));
    expect(p.more, isTrue);
    expect(p.unreadable, 2);
    expect(const CaRow(id: 'a', kind: CaKind.paid, amount: 1, balance: -2000000).owedAfter, 2000000);
    expect(const CaRow(id: 'a', kind: CaKind.paid, amount: 1, balance: 0).owedAfter, 0);
  });

  testWidgets('الصفحة: الملخّص، الحوالات بالشهر، «عرض المزيد» يطلب الصفحة ٢، وتبويب سجلّ الديون بالباقي بعد كلّ حركة', (t) async {
    await phone(t);
    await t.pumpWidget(app(const CompanyAccountScreen()));
    await settle(t);
    expect(find.text('ديون مستحقة عليك'), findsOneWidget);
    expect(find.text('3,000,000'), findsOneWidget);
    expect(find.text('2,450,000'), findsOneWidget);
    expect(find.text('إيداع من الشركة'), findsNWidgets(2));
    expect(find.text('سحب الشركة من رصيدك'), findsOneWidget);
    expect(find.text('كانون الأول 2026'), findsOneWidget);
    expect(find.text('تشرين الثاني 2026'), findsOneWidget);
    expect(find.textContaining('حوالتان'), findsOneWidget, reason: 'العدد بتمييزه');
    expect(server.hits('/api/v2/company-account/journal'), isEmpty, reason: 'التبويب غير المفتوح لا يُطلب');
    await t.ensureVisible(find.byKey(const ValueKey('company-account-more')));
    await t.tap(find.byKey(const ValueKey('company-account-more')));
    await settle(t);
    expect(server.hits('/api/v2/company-account/transfers').map((r) => r.queryParameters['page']), ['1', '2']);
    expect(find.text('إيداع من الشركة'), findsNWidgets(3));
    expect(find.byKey(const ValueKey('company-account-more')), findsNothing);
    await t.ensureVisible(find.byKey(const ValueKey('company-account-tab-debts')));
    await t.tap(find.byKey(const ValueKey('company-account-tab-debts')));
    await settle(t);
    expect(find.text('دين جديد عليك'), findsNWidgets(2));
    expect(find.text('سدّدت للشركة'), findsOneWidget);
    expect(find.textContaining('الباقي عليك'), findsNWidgets(3));
    expect(find.textContaining('لم تُقرأ مبالغها'), findsOneWidget, reason: 'صفٌّ أسقطه الخادم يُذكر لا يُصفَّر');
  });

  testWidgets('شركةٌ بلا تقرير الحوالات: لا تبويبات، سجلّ الديون وحده، ولا طلب للحوالات', (t) async {
    await phone(t);
    server.summary = {
      ...server.summary,
      'caps': {'transfers': false, 'debt': true, 'journal': true},
      'last_in': null
    };
    await t.pumpWidget(app(const CompanyAccountScreen()));
    await settle(t);
    expect(find.byKey(const ValueKey('company-account-tab-transfers')), findsNothing);
    expect(find.text('دين جديد عليك'), findsNWidgets(2));
    expect(server.hits('/api/v2/company-account/transfers'), isEmpty);
    expect(find.textContaining('آخر حوالة من الشركة'), findsNothing);
  });

  testWidgets('تعذّر الملخّص ⇒ «تعذّر» مع «إعادة المحاولة» لا أصفار؛ والقائمة المتعذّرة كذلك؛ والدين المتعذّر «تعذّر» مكان الرقم', (t) async {
    await phone(t);
    server.summary = {'success': false, 'code': 'COMPANY_ACCOUNT_UNAVAILABLE', 'message': 'x'};
    await t.pumpWidget(app(const CompanyAccountScreen()));
    await settle(t);
    expect(find.byKey(const ValueKey('company-account-retry')), findsOneWidget);
    expect(find.text('0'), findsNothing);
    server.summary = {
      'success': true,
      'enabled': true,
      'caps': {'transfers': true, 'debt': true, 'journal': true},
      'owed': null,
      'debt_unavailable': true,
      'balance': 2450000,
    };
    server.failLists = true;
    await t.tap(find.byKey(const ValueKey('company-account-retry')));
    await settle(t);
    expect(find.text('تعذّر'), findsOneWidget, reason: 'الدين المتعذّر لا يُكتب صفراً');
    expect(find.byKey(const ValueKey('company-account-retry')), findsOneWidget, reason: 'القائمة المتعذّرة بزرّها');
    expect(find.textContaining('تعذّرت قراءة حسابك'), findsOneWidget);
  });

  /// ورقة الفترة: [pick] مفتاح فترةٍ جاهزة (null = كما هي) ثمّ «تصدير».
  Future<void> fileFor(WidgetTester t, String label, {String? pick}) async {
    await t.ensureVisible(find.text(label));
    await t.tap(find.text(label));
    await settle(t);
    if (pick != null) {
      await t.tap(find.byKey(ValueKey('ca-period-$pick')));
      await settle(t);
    }
    await t.tap(find.byKey(const ValueKey('ca-period-go')));
    await settle(t);
  }

  Iterable<RequestOptions> exports(String path) => server.hits(path).where((r) => r.queryParameters['all'] == '1');

  testWidgets('الملفّ (PDF · Excel · واتساب): ورقة الفترة أوّلاً ثمّ حركات الفترة وحدها من الخادم بأعمدتها وتفاصيلها', (t) async {
    await phone(t);
    final got = <ReportExportRequest>[];
    ReportExportActions.debugSink = (r) async => got.add(r);
    await t.pumpWidget(app(const CompanyAccountScreen()));
    await settle(t);
    await t.ensureVisible(find.text('PDF'));
    await t.tap(find.text('PDF'));
    await settle(t);
    expect(find.byKey(const ValueKey('ca-period-go')), findsOneWidget, reason: 'الفترة قبل الملفّ');
    expect(find.text('تصدير PDF'), findsOneWidget);
    final now = DateTime(2026, 12, 15, 10);
    expect(find.text(RpRange.of(RpPreset.thisMonth, now: now).rangeText), findsOneWidget, reason: '«هذا الشهر» افتراضاً');
    expect(exports('/api/v2/company-account/transfers'), isEmpty, reason: 'لا طلب قبل الاختيار');
    await t.tap(find.byKey(const ValueKey('ca-period-lastMonth')));
    await settle(t);
    final nov = RpRange.of(RpPreset.lastMonth, now: now);
    expect(find.text(nov.rangeText), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('ca-period-go')));
    await settle(t);
    expect(got.single.how, 'pdf');
    final exp = exports('/api/v2/company-account/transfers').single;
    expect([exp.queryParameters['from'], exp.queryParameters['to']], ['2026-11-01', '2026-11-30']);
    // الملفّ بطلبٍ واحد — مهلته ١٠٠ث، والتصفّح كما كان وبلا فترة
    expect(exp.receiveTimeout, CompanyAccountApi.exportTimeout);
    expect(CompanyAccountApi.exportTimeout, const Duration(seconds: 100));
    final page = server.hits('/api/v2/company-account/transfers').firstWhere((r) => r.queryParameters['page'] == '1');
    expect(page.receiveTimeout, isNot(CompanyAccountApi.exportTimeout));
    expect(page.queryParameters.containsKey('from'), isFalse);
    final pdf = got.single;
    expect(pdf.rows.length, 2, reason: 'نوفمبر وحده — لا كلّ الحركات');
    expect(pdf.columns.first, 'العمليّة', reason: 'البند أوّل عمودٍ من اليمين');
    expect(pdf.title, 'حوالات الشركة لك');
    expect(pdf.details, contains('الفترة: الشهر الماضي (${nov.rangeText})'));
    expect(pdf.details, contains('عدد الحوالات: 2'));
    expect(pdf.details.where((d) => d.contains('كلّ الحركات')), isEmpty);
    expect(pdf.rows.first[1], contains('−200,000'));
    // Excel ثمّ واتساب: آخر فترةٍ اختارها تبقى مختارة
    await fileFor(t, 'Excel');
    await fileFor(t, 'واتساب');
    expect(got.map((r) => r.how), ['pdf', 'csv', 'share']);
    expect(exports('/api/v2/company-account/transfers').map((r) => r.queryParameters['from']), ['2026-11-01', '2026-11-01', '2026-11-01']);
    // سجلّ الديون بفترته
    await t.ensureVisible(find.byKey(const ValueKey('company-account-tab-debts')));
    await t.tap(find.byKey(const ValueKey('company-account-tab-debts')));
    await settle(t);
    await fileFor(t, 'PDF', pick: 'thisMonth');
    expect(exports('/api/v2/company-account/journal').single.queryParameters['from'], '2026-12-01');
    expect(got.last.title, 'سجلّ ديونك للشركة');
    expect(got.last.rows.length, 1, reason: 'دين ٣ ديسمبر وحده');
  });

  testWidgets('خادمٌ أقدم لا يعيد الفترة ⇒ تُفصل هنا بتاريخ الحركة (لا يُصدَّر الكلّ باسم الفترة)', (t) async {
    await phone(t);
    server.echoPeriod = false;
    final got = <ReportExportRequest>[];
    ReportExportActions.debugSink = (r) async => got.add(r);
    await t.pumpWidget(app(const CompanyAccountScreen()));
    await settle(t);
    await fileFor(t, 'PDF');
    expect(got.single.rows.length, 2, reason: 'ديسمبر وحده من أربع');
    expect(got.single.details, contains('عدد الحوالات: 2'));
    final p = CaPage.fromJson(const {
      'rows': [
        {'id': '1', 'kind': 'in', 'amount': 5, 'at': '2026-11-30 23:59:59'},
        {'id': '2', 'kind': 'in', 'amount': 5, 'at': '2026-12-01 00:00:00'},
        {'id': '3', 'kind': 'in', 'amount': 5, 'at': null},
      ],
    }).within(DateTime(2026, 12, 1), DateTime(2026, 12, 15, 23, 59, 59));
    expect(p.rows.map((x) => x.id), ['2'], reason: 'اليومان شاملان');
    expect(p.unreadable, 1, reason: 'بلا تاريخٍ يُعدّ ولا يُخمَّن');
    expect(caDayParam(DateTime(2026, 3, 7)), '2026-03-07');
  });

  testWidgets('فترةٌ بلا حركات ⇒ رسالة «لا حركات في الفترة المختارة» ولا ملفّ؛ وإغلاق الورقة لا يطلب شيئاً', (t) async {
    await phone(t);
    server.page1.removeWhere((r) => (r['at'] as String).startsWith('2026-11'));
    server.page2.clear();
    final got = <ReportExportRequest>[];
    ReportExportActions.debugSink = (r) async => got.add(r);
    await t.pumpWidget(app(const CompanyAccountScreen()));
    await settle(t);
    await t.ensureVisible(find.text('PDF'));
    await t.tap(find.text('PDF'));
    await settle(t);
    await t.tapAt(const Offset(20, 20)); // خارج الورقة
    await settle(t);
    expect(find.byKey(const ValueKey('ca-period-go')), findsNothing);
    expect(exports('/api/v2/company-account/transfers'), isEmpty, reason: 'أُغلقت ⇒ لا طلب');
    await fileFor(t, 'PDF', pick: 'lastMonth');
    expect(got, isEmpty);
    final nov = RpRange.of(RpPreset.lastMonth, now: DateTime(2026, 12, 15, 10));
    expect(find.text('لا حركات في الفترة المختارة (${nov.rangeText})'), findsOneWidget);
  });

  testWidgets('سطر «عليك للشركة» ببطاقة الرصيد: يظهر بدينٍ فوق الصفر وحده، ولا في «كل الشركات»', (t) async {
    await phone(t, width: 430);
    Widget grid() => app(const Scaffold(body: StatsGrid(wallet: WalletResult(balance: 2450000, points: 120), debtors: null)));
    CompanyAccountState.summary.value = CompanyAccountSummary.fromJson(const {
      'enabled': true,
      'caps': {'debt': true},
      'owed': 3000000
    });
    await t.pumpWidget(grid());
    await settle(t);
    expect(find.byKey(const ValueKey('home-company-debt')), findsOneWidget);
    expect(find.text('عليك للشركة 3,000,000'), findsOneWidget);
    CompanyAccountState.summary.value = CompanyAccountSummary.fromJson(const {
      'enabled': true,
      'caps': {'debt': true},
      'owed': 0
    });
    await settle(t);
    expect(find.byKey(const ValueKey('home-company-debt')), findsNothing, reason: 'لا «0» بالرئيسيّة');
    CompanyAccountState.summary.value = CompanyAccountSummary.fromJson(const {
      'enabled': true,
      'caps': {'debt': true},
      'owed': 3000000
    });
    MergedMode.active.value = true;
    await settle(t);
    expect(find.byKey(const ValueKey('home-company-debt')), findsNothing, reason: 'لا في «كل الشركات»');
    MergedMode.active.value = false;
    await settle(t);
    expect(find.byKey(const ValueKey('home-company-debt')), findsOneWidget);
  });

  testWidgets('سطر «عليك للشركة» حين يضيق: يلتفّ لسطرٍ ثانٍ والرقم كاملٌ لا يُقصّ بنقاط', (t) async {
    // خطّ الاختبار مربّعاتٌ عريضة: بعرض 360 لا يتّسع النصّ والرقم بسطرٍ واحد (كأضيق هاتفٍ بخطٍّ مكبّر بالخطّ الحقيقيّ)
    await phone(t, width: 360, height: 900);
    CompanyAccountState.summary.value = CompanyAccountSummary.fromJson(const {
      'enabled': true,
      'caps': {'debt': true},
      'owed': 3000000
    });
    await t.pumpWidget(app(const MediaQuery(
      data: MediaQueryData(size: Size(360, 900)),
      child: Scaffold(body: StatsGrid(wallet: WalletResult(balance: 2450000, points: 120), debtors: null)),
    )));
    await settle(t);
    expect(t.takeException(), isNull);
    final p = t.renderObject<RenderParagraph>(find.descendant(of: find.byKey(const ValueKey('home-company-debt-text')), matching: find.byType(RichText)));
    expect(p.didExceedMaxLines, isFalse, reason: 'لا نقاط فوق الرقم');
    expect(p.text.toPlainText(), contains('3,000,000'));
  });

  test('الحالة: موظّفٌ بلا reports.financial لا يُسأل الخادم عنه', () async {
    PermissionsService.debugSet(isEmployee: true, permissions: const {'reports.financial': false});
    await CompanyAccountState.refresh();
    expect(server.hits('/api/v2/company-account'), isEmpty);
    expect(CompanyAccountState.summary.value, isNull);
    PermissionsService.debugSet(isEmployee: true, permissions: const {'reports.financial': true});
    await CompanyAccountState.refresh();
    expect(server.hits('/api/v2/company-account').length, 1);
    expect(CompanyAccountState.summary.value?.owesNow, isTrue);
  });

  // ═══════════════ غير الساس (١٥ ديسمبر): ايرث لنك وفايبر اكس والوطنيّ ═══════════════
  void providerShape(_Server s, {num balance = -400000}) {
    s.summary = {
      'success': true,
      'enabled': true,
      'provider': 'fiberx',
      'caps': {'transfers': true, 'debt': balance < 0, 'journal': false},
      if (balance < 0) 'owed': -balance,
      'balance': balance,
      'last_in': {..._row('a', 'in', 1000000, '2026-12-10 09:00:00', by: 'agent'), 'title': 'شحن المحفظة'},
    };
  }

  test('غير الساس: provider والعنوان من الخادم؛ الدين وحده لا يفتح تبويباً فارغاً؛ والوطنيّ القديم وحده خارجاً', () {
    final s = CompanyAccountSummary.fromJson(const {
      'enabled': true,
      'provider': 'earthlink',
      'caps': {'transfers': true, 'debt': true, 'journal': false},
      'owed': 5,
    });
    expect(s.isProvider, isTrue);
    expect(s.caps.bothTabs, isFalse, reason: 'لا سجلّ ديون ⇒ لا تبويبات');
    expect(
        CompanyAccountSummary.fromJson(const {
          'enabled': true,
          'caps': {'transfers': true}
        }).isProvider,
        isFalse);
    final r = CaRow.fromJson(const {'id': '1', 'kind': 'in', 'amount': 5, 'title': 'بيع كارت رصيد'})!;
    expect(caRowTitle(r), 'بيع كارت رصيد');
    expect(caRowTitle(const CaRow(id: '2', kind: CaKind.received, amount: 1)), 'إيداع من الشركة', reason: 'الساس كما كان');
  });

  testWidgets('غير الساس: الرصيد السالب بإشارته والدين فوقه، «آخر شحن لرصيدك»، الصفوف بأسمائها، ولا تبويبات', (t) async {
    await phone(t);
    providerShape(server);
    server.page1
      ..clear()
      ..addAll([
        {..._row('a', 'in', 1000000, '2026-12-10 09:00:00', by: 'agent', note: 'عبر زين كاش'), 'title': 'شحن المحفظة'},
        {..._row('b', 'out', 150000, '2026-12-02 11:00:00'), 'title': 'سحبٌ نقديّ'},
      ]);
    server.page2.clear();
    await t.pumpWidget(app(const CompanyAccountScreen()));
    await settle(t);
    expect(find.text('ديون مستحقة عليك'), findsOneWidget);
    expect(find.text('400,000'), findsOneWidget, reason: 'الدين موجباً');
    expect(find.textContaining('−400,000'), findsOneWidget, reason: 'الرصيد السالب بإشارته لا موجباً');
    expect(find.textContaining('آخر شحن لرصيدك'), findsOneWidget);
    expect(find.textContaining('آخر حوالة من الشركة'), findsNothing);
    expect(find.byKey(const ValueKey('company-account-tab-debts')), findsNothing);
    expect(find.text('شحن المحفظة'), findsOneWidget);
    expect(find.text('سحبٌ نقديّ'), findsOneWidget);
    expect(find.text('إيداع من الشركة'), findsNothing);
    expect(server.hits('/api/v2/company-account/journal'), isEmpty);
  });

  testWidgets('غير الساس: نوافذ قليلة الشحن ⇒ التالية بالنقرة نفسها حتى ١٠ حركات أو ٤ نوافذ؛ وما بعدها بالنقرة', (t) async {
    await phone(t);
    providerShape(server, balance: 900000);
    final windows = <int, List<Map<String, dynamic>>>{
      1: [],
      2: [],
      3: [
        {..._row('w', 'in', 2000000, '2026-10-01 10:00:00'), 'title': 'شحن المحفظة'}
      ],
    };
    server.page1.clear();
    server.page2.clear();
    final real = server;
    ApiClient.dio.httpClientAdapter = _Windows(real, windows, last: 12);
    await t.pumpWidget(app(const CompanyAccountScreen()));
    await settle(t);
    expect(find.text('شحن المحفظة'), findsOneWidget, reason: 'النافذتان الفارغتان قُرئتا ثمّ الثالثة بالفتح نفسه');
    expect(real.hits('/api/v2/company-account/transfers').map((r) => r.queryParameters['page']), ['1', '2', '3', '4'],
        reason: 'صفٌّ واحد < ١٠ ⇒ الرابعة أيضاً، ثمّ يقف عند ٤ نوافذ');
    expect(find.byKey(const ValueKey('company-account-more')), findsOneWidget, reason: 'قبلها سجلّ');
    // كلّ النوافذ التالية فارغة: نقرةٌ تقرأ أربعاً ثمّ تقف، والملاحظة لا تظهر لأنّ عنده صفّاً
    await t.ensureVisible(find.byKey(const ValueKey('company-account-more')));
    await t.tap(find.byKey(const ValueKey('company-account-more')));
    await settle(t);
    expect(real.hits('/api/v2/company-account/transfers').map((r) => r.queryParameters['page']), ['1', '2', '3', '4', '5', '6', '7', '8']);
    expect(find.byKey(const ValueKey('company-account-more')), findsOneWidget);
    // نافذةٌ فيها ١٠ حركات فأكثر تكفي النقرة وحدها
    final many = [
      for (var i = 0; i < 12; i++) {..._row('m$i', 'in', 1000 + i, '2026-09-${(i + 1).toString().padLeft(2, '0')} 10:00:00'), 'title': 'شحن المحفظة'}
    ];
    ApiClient.dio.httpClientAdapter = _Windows(real, {9: many}, last: 12);
    await t.ensureVisible(find.byKey(const ValueKey('company-account-more')));
    await t.tap(find.byKey(const ValueKey('company-account-more')));
    await settle(t);
    expect(real.hits('/api/v2/company-account/transfers').map((r) => r.queryParameters['page']).last, '9', reason: '١٢ حركة ⇒ نافذةٌ واحدة');
    expect(real.hits('/api/v2/company-account/transfers').length, 9);
  });

  testWidgets('غير الساس: «حركات الشحن» فارغة في كلّ ما قُرئ ⇒ الملاحظة و«عرض المزيد» معاً؛ وباسورد الإيداع برسالته', (t) async {
    await phone(t);
    providerShape(server, balance: 900000);
    final real = server;
    ApiClient.dio.httpClientAdapter = _Windows(real, const {}, last: 12);
    await t.pumpWidget(app(const CompanyAccountScreen()));
    await settle(t);
    expect(find.text('لا حركات شحن في الفترة المقروءة'), findsOneWidget);
    expect(find.byKey(const ValueKey('company-account-more')), findsOneWidget);
    // ايرث لنك بلا باسورد إيداع ⇒ رسالة الخادم كما هي مع «إعادة المحاولة»
    ApiClient.dio.httpClientAdapter = _Windows(real, const {}, last: 12, needsPw: true);
    await t.ensureVisible(find.byKey(const ValueKey('company-account-more')));
    await t.tap(find.byKey(const ValueKey('company-account-more')));
    await settle(t);
    expect(find.textContaining('كلمة مرور الإيداع'), findsOneWidget);
  });

  testWidgets('غير الساس: الملفّ بعنوان «حركات شحن رصيدك» وأسماء الحركات و«الداخل لرصيدك»', (t) async {
    await phone(t);
    providerShape(server, balance: 900000);
    server.page1
      ..clear()
      ..add({..._row('a', 'in', 1000000, '2026-12-10 09:00:00'), 'title': 'شحن المحفظة'});
    server.page2.clear();
    final got = <ReportExportRequest>[];
    ReportExportActions.debugSink = (r) async => got.add(r);
    await t.pumpWidget(app(const CompanyAccountScreen()));
    await settle(t);
    await fileFor(t, 'PDF');
    expect(got.single.title, 'حركات شحن رصيدك');
    expect(got.single.rows.first.first, 'شحن المحفظة');
    expect(got.single.details, contains('عدد الحركات: 1'));
    expect(got.single.summary.map((x) => x.label), contains('الداخل لرصيدك'));
  });

  testWidgets('أضيق شاشة (320) بخطٍّ مكبّر ×1.2: لا فيضان ولا استثناء', (t) async {
    await phone(t, width: 320, height: 2000);
    await t.pumpWidget(app(const MediaQuery(
      data: MediaQueryData(size: Size(320, 2000), textScaler: TextScaler.linear(1.2)),
      child: CompanyAccountScreen(),
    )));
    await settle(t);
    expect(t.takeException(), isNull);
    await t.ensureVisible(find.byKey(const ValueKey('company-account-tab-debts')));
    await t.tap(find.byKey(const ValueKey('company-account-tab-debts')));
    await settle(t);
    expect(t.takeException(), isNull);
  });

  testWidgets('غير الساس: ما حُمّل فارغ والفترة فيها شحن ⇒ الملفّ متاح ويُصدَّر بفترته', (t) async {
    await phone(t);
    providerShape(server, balance: 900000);
    server.page1
      ..clear()
      ..add({..._row('a', 'in', 1000000, '2026-11-10 09:00:00'), 'title': 'شحن المحفظة'});
    server.page2.clear();
    final real = server;
    ApiClient.dio.httpClientAdapter = _Windows(real, const {}, last: 12);
    final got = <ReportExportRequest>[];
    ReportExportActions.debugSink = (r) async => got.add(r);
    await t.pumpWidget(app(const CompanyAccountScreen()));
    await settle(t);
    expect(find.text('لا حركات شحن في الفترة المقروءة'), findsOneWidget);
    await fileFor(t, 'PDF', pick: 'lastMonth');
    expect(got.single.rows.single.first, 'شحن المحفظة');
    expect(exports('/api/v2/company-account/transfers').single.queryParameters['to'], '2026-11-30');
  });

  testWidgets('ورقة الفترة بأضيق شاشة (320) وخطٍّ مكبّر ×1.2: لا فيضان، والفترات كلّها ظاهرة', (t) async {
    await phone(t, width: 320, height: 1400);
    await t.pumpWidget(app(const MediaQuery(
      data: MediaQueryData(size: Size(320, 1400), textScaler: TextScaler.linear(1.2)),
      child: CompanyAccountScreen(),
    )));
    await settle(t);
    await t.ensureVisible(find.text('PDF'));
    await t.tap(find.text('PDF'));
    await settle(t);
    expect(t.takeException(), isNull);
    for (final k in ['thisMonth', 'lastMonth', 'last30', 'last90', 'thisYear', 'custom']) {
      expect(find.byKey(ValueKey('ca-period-$k')), findsOneWidget, reason: k);
    }
    expect(find.byKey(const ValueKey('ca-period-go')), findsOneWidget);
  });
}
