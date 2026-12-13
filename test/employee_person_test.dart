// «حساب الموظّف بكلّ شركاته» (١١ ديسمبر — وكيلٌ: «مفعّل بشركتين بس ما يظهر حركاته»، ثمّ المالك: «ابدي»): موظّفٌ بصفحتين — صفّه
// المفتوح (7، بلا مفتاح كما كان) وصفّه في JTSHOP (9، موجَّهٌ بمفتاحها). البطاقة تعرض كلّ شركة ومجموعها، والتسوية بضغطةٍ واحدة تسوّي
// كلّاً بحدّه وأرقامه ومفتاح تكراره، وما تعذّر يُسمّى ولا يُعدّ صفراً.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/employee_limits_api.dart';
import 'package:rad_mysvcs/screens/employees/employee_account_screen.dart';
import 'package:rad_mysvcs/screens/employees/employee_person.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _kOpen = 'c0000000000a1';
const _kB = 'c0000000000b2';

Map<String, dynamic> _companies() => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kOpen, 'code': 'earthlink', 'username': 'u0', 'name': 'ايرث لنك', 'status': 'ok', 'admin_id': 'earthlink:41879', 'ns': 'e', 'currency': 'IQD', 'color_index': 0},
        {'key': _kB, 'code': 'jt', 'username': 'jtboss', 'name': 'JTSHOP', 'status': 'ok', 'admin_id': 'jt:6836', 'ns': 'j', 'currency': 'IQD', 'color_index': 1},
      ],
    };

List<Map<String, dynamic>> _pages() => [
      {'employee_id': 7, 'page_id': 'earthlink:41879', 'page_name': 'ايرث لنك', 'primary': true, 'current': true, 'active': true},
      {'employee_id': 9, 'page_id': 'jt:6836', 'page_name': 'JTSHOP', 'primary': false, 'current': false, 'active': true},
    ];

Map<String, dynamic> _status(int id, {required double cash, required double debt, required int ops, bool started = true, Object? routed, Map<String, dynamic>? pre}) => {
      'employee': {'id': id, 'username': 'karar', 'name': 'كرار'},
      'feature_enabled': true,
      'enforcement_off': false,
      'installed': true,
      'limits': {'debt_cap': null, 'cash_cap': 2000000, 'profit_per_op': null},
      'started': started,
      if (started) 'period': {'start_at': '2026-12-11T11:28:37.000Z', 'head_id': 3},
      'cash_in': cash,
      'debt_out': debt,
      'open_debt': debt,
      'holds': {'count': 0, 'cash': 0, 'debt': 0},
      'cash_used': cash,
      'debt_used': debt,
      'ops_count': ops,
      'profit': 0,
      'breakdown': <String, dynamic>{},
      'holds_list': <Object>[],
      'settlements': <Object>[],
      if (id == 7) 'pages': _pages(),
      if (routed != null) 'routed_writes': routed,
      if (pre != null) 'pre_count': pre,
    };

Map<String, dynamic> _preview(int head, double cash, double debt, int ops) => {
      'cut': {'head_id': head, 'activity_id': 900 + head, 'debt_tx_id': 0, 'sale_cash_id': 0, 'sale_id': 0, 'hold_id': 0},
      'period': {'start_at': '2026-12-11T11:28:37.000Z'},
      'cash_in': cash,
      'debt_out': debt,
      'open_debt': debt,
      'settles': ['cash_in', 'ops_count', 'profit'],
      'holds': {'count': 0, 'cash': 0, 'debt': 0},
      'ops_count': ops,
      'profit': 0,
      'breakdown': <String, dynamic>{},
    };

/// خادمٌ يسجّل كلّ طلبٍ بمفتاح شركته ويردّ الموجَّه بصداه.
class _Srv implements HttpClientAdapter {
  final asked = <String>[];
  final bodies = <String, List<Map<String, dynamic>>>{};
  bool otherStarted = true;
  Object? otherRouted = true;
  bool otherFails = false;
  final List<(int, Map<String, dynamic>)> otherSettle = [];
  // «ابدأ العدّ هنا» (١٣ ديسمبر)
  bool openStarted = true;
  Map<String, dynamic>? openPre;
  Map<String, dynamic>? otherPre;
  final List<(int, Map<String, dynamic>)> startReplies = [];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final key = o.headers['x-company-key'] as String?;
    final path = o.uri.path;
    final m = o.method.toUpperCase();
    asked.add('$m $path ${key ?? '-'}');
    if (o.data is Map) bodies.putIfAbsent('$m $path ${key ?? '-'}', () => []).add(Map<String, dynamic>.from(o.data as Map));
    final h = <String, List<String>>{
      Headers.contentTypeHeader: [Headers.jsonContentType],
      if (key != null) 'x-company-key': [key],
    };
    ResponseBody j(int s, Object body) => ResponseBody.fromString(jsonEncode(body), s, headers: h);
    if (path == '/api/v2/employee-limits/7' && m == 'GET' && key == null) {
      return j(200, {'success': true, 'data': _status(7, cash: openStarted ? 65000 : 0, debt: openStarted ? 35000 : 0, ops: openStarted ? 2 : 0, started: openStarted, pre: openStarted ? null : openPre)});
    }
    if (path == '/api/v2/employee-limits/9' && m == 'GET' && key == _kB) {
      if (otherFails) return j(409, {'success': false, 'code': 'EMPLOYEE_LIMITS_UNAVAILABLE', 'message': 'تعذّرت العمليّة الآن'});
      return j(200, {'success': true, 'data': _status(9, cash: otherStarted ? 45000 : 0, debt: 0, ops: otherStarted ? 1 : 0, started: otherStarted, routed: otherRouted, pre: otherStarted ? null : otherPre)});
    }
    if (path == '/api/v2/employee-limits/7/count/start' && m == 'POST' && key == null) {
      if (startReplies.isNotEmpty) { final r = startReplies.removeAt(0); return j(r.$1, r.$2); }
      openStarted = true;
      return j(200, {'success': true, 'opened': true, 'data': _status(7, cash: 0, debt: 0, ops: 0)});
    }
    if (path == '/api/v2/employee-limits/9/count/start' && m == 'POST' && key == _kB) {
      if (startReplies.isNotEmpty) { final r = startReplies.removeAt(0); return j(r.$1, r.$2); }
      otherStarted = true;
      return j(200, {'success': true, 'opened': true, 'data': _status(9, cash: 0, debt: 0, ops: 0)});
    }
    if (path == '/api/v2/employee-limits/7/settlement/preview' && key == null) return j(200, {'success': true, 'data': _preview(3, 65000, 35000, 2)});
    if (path == '/api/v2/employee-limits/9/settlement/preview' && key == _kB) return j(200, {'success': true, 'data': _preview(8, 45000, 0, 1)});
    if (path == '/api/v2/employee-limits/7/settlement' && m == 'POST' && key == null) {
      return j(200, {'success': true, 'data': {'id': 5, 'number': 1, 'status': 'active', 'cash_in': 65000}});
    }
    if (path == '/api/v2/employee-limits/9/settlement' && m == 'POST' && key == _kB) {
      if (otherSettle.isNotEmpty) {
        final r = otherSettle.removeAt(0);
        return j(r.$1, r.$2);
      }
      return j(200, {'success': true, 'data': {'id': 6, 'number': 1, 'status': 'active', 'cash_in': 45000}});
    }
    return j(404, {'success': false, 'message': 'not found'});
  }

  @override
  void close({bool force = false}) {}
}

class _DiskLoader extends AssetLoader {
  const _DiskLoader();
  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) =>
      Future.value(jsonDecode(File('assets/translations/${locale.languageCode}.json').readAsStringSync()) as Map<String, dynamic>);
}

void main() {
  late _Srv srv;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    srv = _Srv();
    ApiClient.dio.httpClientAdapter = srv;
    PermissionsService.debugReset();
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    MergedMode.reset();
    MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies());
  });
  tearDown(() {
    MergedMode.reset();
    PermissionsService.debugReset();
  });

  Widget app(Widget child) => EasyLocalization(
        supportedLocales: const [Locale('ar'), Locale('en')],
        path: 'assets/translations',
        startLocale: const Locale('ar'),
        fallbackLocale: const Locale('ar'),
        saveLocale: false,
        assetLoader: const _DiskLoader(),
        child: Builder(
          builder: (c) => MaterialApp(
            locale: c.locale,
            supportedLocales: c.supportedLocales,
            localizationsDelegates: c.localizationDelegates,
            home: Directionality(textDirection: TextDirection.rtl, child: child),
          ),
        ),
      );

  Future<void> phone(WidgetTester t, {double width = 400}) async {
    t.view.physicalSize = Size(width, 2400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
  }

  /// وقتٌ حقيقيّ للطلبات (الموجَّهة تمرّ بمعترضٍ غير متزامن) + إطارات.
  Future<void> settle(WidgetTester t, {int rounds = 8}) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  /// يفكّ الشاشة ويمرّر وقت الإشعار المنبثق (مؤقّته) قبل نهاية الاختبار.
  Future<void> drain(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  String textOf(WidgetTester t, String key) {
    final w = t.widget<Text>(find.byKey(ValueKey(key)));
    return (w.data ?? w.textSpan?.toPlainText() ?? '').replaceAll(RegExp(r'[\u2066-\u2069\u200e\u200f]'), '');
  }

  group('النموذج', () {
    test('pages وrouted_writes من ردّ الخادم؛ الصفوف المعطوبة تُسقط، وغيابهما ⇒ كما كان', () {
      final s = EmployeeLimitStatus.fromJson({
        ..._status(7, cash: 1, debt: 0, ops: 0),
        'pages': [..._pages(), {'employee_id': 0, 'page_id': 'x'}, {'employee_id': 3, 'page_id': ''}, 'bad'],
        'routed_writes': false,
      })!;
      expect(s.pages.map((p) => (p.employeeId, p.pageId, p.current)).toList(), [(7, 'earthlink:41879', true), (9, 'jt:6836', false)]);
      expect(s.pages.last.pageName, 'JTSHOP');
      expect(s.routedWrites, isFalse);
      final old = EmployeeLimitStatus.fromJson(_status(9, cash: 1, debt: 0, ops: 0))!;
      expect(old.pages, isEmpty);
      expect(old.routedWrites, isNull);
    });
  });

  testWidgets('البطاقة: كلّ شركة ومجموعها — المفتوحة بلا مفتاح، وصفّه في JTSHOP بمفتاحها', (t) async {
    await phone(t);
    await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'كرار')));
    await settle(t);
    expect(find.byKey(const ValueKey('emp-person-card')), findsOneWidget);
    expect(srv.asked, containsAll(['GET /api/v2/employee-limits/7 -', 'GET /api/v2/employee-limits/9 $_kB']));
    expect(srv.asked.where((a) => a.contains('/employee-limits/9') && !a.endsWith(_kB)), isEmpty, reason: 'صفّ الشركة الأخرى لا يُطلب إلّا بمفتاحها');
    expect(textOf(t, 'emp-person-co-0-cash'), 'IQD 65,000');
    expect(textOf(t, 'emp-person-co-1-cash'), 'IQD 45,000');
    expect(textOf(t, 'emp-person-total-cash'), 'IQD 110,000');
    expect(textOf(t, 'emp-person-total-debt'), 'IQD 35,000');
    expect(textOf(t, 'emp-person-total-ops'), '3');
    expect(find.text('ايرث لنك'), findsWidgets);
    expect(find.text('JTSHOP'), findsOneWidget);
    expect(find.byKey(const ValueKey('emp-settle-person')), findsOneWidget);
    expect(find.text('تسوية «ايرث لنك» وحدها'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('شركةٌ لم تُضبط حدوده فيها ⇒ تُقال ولا تدخل المجموع، ولا تسوية جامعة', (t) async {
    await phone(t);
    srv.otherStarted = false;
    await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'كرار')));
    await settle(t);
    expect(find.text('لم يبدأ العدّ في هذه الشركة بعد.'), findsOneWidget, reason: 'تُبدأ من هنا (الموجَّهة مقبولة)');
    expect(find.byKey(const ValueKey('emp-person-co-1-start')), findsOneWidget);
    expect(textOf(t, 'emp-person-total-cash'), 'IQD 65,000');
    expect(find.byKey(const ValueKey('emp-person-total-left')), findsNothing, reason: 'ليست تعذّراً');
    expect(find.byKey(const ValueKey('emp-settle-person')), findsNothing);
    expect(find.byKey(const ValueKey('emp-settle-open')), findsOneWidget, reason: 'تسوية المفتوحة كما كانت');
  });

  testWidgets('تعذّرت قراءة شركة ⇒ تُسمّى في «لا يدخل المجموع» ولا صفر مكانها', (t) async {
    await phone(t);
    srv.otherFails = true;
    await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'كرار')));
    await settle(t);
    expect(textOf(t, 'emp-person-total-cash'), 'IQD 65,000');
    expect(find.textContaining('لا يدخل المجموع: «JTSHOP»'), findsOneWidget);
    expect(find.byKey(const ValueKey('emp-person-co-1-cash')), findsNothing);
    expect(find.byKey(const ValueKey('emp-settle-person')), findsNothing);
  });

  testWidgets('التسوية الموجَّهة غير مفعّلة لـJTSHOP ⇒ لا تسوية جامعة، وسطرٌ يقول «من صفحتها»', (t) async {
    await phone(t);
    srv.otherRouted = false;
    await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'كرار')));
    await settle(t);
    expect(find.byKey(const ValueKey('emp-settle-person')), findsNothing);
    expect(find.text('تسويته في «JTSHOP» من صفحتها الآن.'), findsOneWidget);
  });

  testWidgets('«تسوية مع الموظف — كلّ الشركات»: معاينتان ثمّ تأكيدٌ واحد يسوّي كلّاً بأرقامه ومفتاح تكراره', (t) async {
    await phone(t);
    await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'كرار')));
    await settle(t);
    await t.ensureVisible(find.byKey(const ValueKey('emp-settle-person')));
    await t.tap(find.byKey(const ValueKey('emp-settle-person')));
    await settle(t);
    expect(srv.asked, containsAll(['GET /api/v2/employee-limits/7/settlement/preview -', 'GET /api/v2/employee-limits/9/settlement/preview $_kB']));
    expect(textOf(t, 'emp-person-settle-total'), 'IQD 110,000');
    expect(textOf(t, 'emp-person-settle-0-cash'), 'IQD 65,000');
    expect(textOf(t, 'emp-person-settle-1-cash'), 'IQD 45,000');
    await t.tap(find.text('تأكيد التسوية — تصفير النقد'));
    await settle(t);
    final a = srv.bodies['POST /api/v2/employee-limits/7/settlement -']!;
    final b = srv.bodies['POST /api/v2/employee-limits/9/settlement $_kB']!;
    expect(a.length, 1);
    expect(b.length, 1);
    expect((a.single['cut'] as Map)['head_id'], 3, reason: 'كلٌّ بحدّه');
    expect((b.single['cut'] as Map)['head_id'], 8);
    expect((a.single['expected'] as Map)['cash_in'], 65000);
    expect((b.single['expected'] as Map)['cash_in'], 45000);
    expect(a.single['idempotency_key'], isNot(b.single['idempotency_key']), reason: 'مفتاح تكرارٍ لكلّ شركة');
    expect(find.byKey(const ValueKey('emp-person-settle-total')), findsNothing, reason: 'أُغلق الشيت');
    expect(srv.asked.where((x) => x == 'GET /api/v2/employee-limits/9 $_kB').length, greaterThanOrEqualTo(2), reason: 'أُعيدت القراءة بعدها');
    expect(t.takeException(), isNull);
    await drain(t);
  });

  testWidgets('لم يتأكّد ردّ JTSHOP ⇒ «أكّد من جديد» بالمفتاح نفسه (لا تسويتان)، والمفتوحة لا تُعاد', (t) async {
    await phone(t);
    srv.otherSettle.add((409, {'success': false, 'code': 'COMPANY_UPSTREAM_UNAVAILABLE', 'message': 'تعذّر الوصول للشركة'}));
    await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'كرار')));
    await settle(t);
    await t.ensureVisible(find.byKey(const ValueKey('emp-settle-person')));
    await t.tap(find.byKey(const ValueKey('emp-settle-person')));
    await settle(t);
    await t.tap(find.text('تأكيد التسوية — تصفير النقد'));
    await settle(t);
    expect(find.byKey(const ValueKey('emp-person-settle-0-done')), findsOneWidget);
    expect(textOf(t, 'emp-person-settle-1-out'), contains('لا تتكرّر التسوية'));
    expect(textOf(t, 'emp-person-settle-total'), 'IQD 45,000', reason: 'الباقي وحده');
    await t.tap(find.text('تأكيد التسوية — تصفير النقد'));
    await settle(t);
    final b = srv.bodies['POST /api/v2/employee-limits/9/settlement $_kB']!;
    expect(b.length, 2);
    expect(b[1]['idempotency_key'], b[0]['idempotency_key'], reason: 'الإعادة بالمفتاح نفسه');
    expect(srv.bodies['POST /api/v2/employee-limits/7/settlement -']!.length, 1, reason: 'المسوّاة لا تُعاد');
    expect(find.byKey(const ValueKey('emp-person-settle-total')), findsNothing, reason: 'اكتملت ⇒ أُغلق');
    await drain(t);
  });

  testWidgets('رفضٌ صريح لـJTSHOP (مفتاحها مطفأ) ⇒ يُقال ولا يُعاد، والمفتوحة سُوّيت', (t) async {
    await phone(t);
    srv.otherSettle.add((409, {'success': false, 'code': 'EMPLOYEE_LIMITS_ROUTED_OFF', 'message': 'تسوية الموظف في هذه الشركة من صفحتها الآن — افتحها وحدها من «شركاتي» (لم يُحفظ شيء)'}));
    await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'كرار')));
    await settle(t);
    await t.ensureVisible(find.byKey(const ValueKey('emp-settle-person')));
    await t.tap(find.byKey(const ValueKey('emp-settle-person')));
    await settle(t);
    await t.tap(find.text('تأكيد التسوية — تصفير النقد'));
    await settle(t);
    expect(find.byKey(const ValueKey('emp-person-settle-0-done')), findsOneWidget);
    expect(textOf(t, 'emp-person-settle-1-out'), contains('لم يُحفظ شيء'));
    expect(find.text('تمّ'), findsOneWidget, reason: 'لا شيء يُرسل بعدها');
    await t.tap(find.text('تمّ'));
    await settle(t);
    expect(srv.bodies['POST /api/v2/employee-limits/9/settlement $_kB']!.length, 1);
    expect(find.byKey(const ValueKey('emp-person-settle-total')), findsNothing);
    await drain(t);
  });

  testWidgets('٣٢٠ بكسلاً × ١٫٢: بطاقة «حسب الشركة» وشيت التسوية بلا فيضانٍ ولا رقمٍ مقصوص', (t) async {
    await phone(t, width: 320);
    t.platformDispatcher.textScaleFactorTestValue = 1.2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final open = EmployeeLimitStatus.fromJson(_status(7, cash: 1250000, debt: 835000, ops: 112))!;
    final other = EmployeeLimitStatus.fromJson(_status(9, cash: 2450000, debt: 0, ops: 98, routed: true))!;
    final cos = [
      PersonCompany(name: 'ايرث لنك — مكتب الصدر الرئيسيّ', isOpen: true, employeeId: 7, status: open),
      PersonCompany(name: 'JTSHOP للإنترنت والاتّصالات', isOpen: false, key: _kB, employeeId: 9, status: other),
      const PersonCompany(name: 'الوطني — فرع البصرة', isOpen: false, key: 'c0000000000c3', employeeId: 11, reason: 'تحتاج دخولاً من «شركاتي» لتُقرأ هنا.'),
    ];
    await t.pumpWidget(app(Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(12), child: EmployeePersonCard(companies: cos))))));
    await settle(t, rounds: 2);
    expect(textOf(t, 'emp-person-total-cash'), 'IQD 3,700,000');
    expect(t.takeException(), isNull);
    await t.pumpWidget(app(Scaffold(body: EmployeePersonSettleSheet(name: 'كرار فرحان', companies: cos))));
    await settle(t);
    expect(find.byKey(const ValueKey('emp-person-settle-total')), findsOneWidget);
    expect(find.textContaining('«الوطني — فرع البصرة»'), findsOneWidget, reason: 'ما لا يُسوّى يُسمّى بسببه');
    expect(t.takeException(), isNull);
    await drain(t);
  });

  testWidgets('صفٌّ غير مربوط (بلا pages) ⇒ لا «كل الشركات» ولا طلبٌ موجَّه — الشاشة كما كانت', (t) async {
    await phone(t);
    var asked = 0;
    MergedMode.fetchRaw = () async {
      asked++;
      return Map<String, dynamic>.from(_companies());
    };
    srv = _SrvNoPages();
    ApiClient.dio.httpClientAdapter = srv;
    await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'كرار')));
    await settle(t);
    expect(find.byKey(const ValueKey('emp-person-card')), findsNothing);
    expect(asked, 0, reason: 'لا قراءة لشركات الحساب');
    expect(srv.asked.where((a) => !a.endsWith(' -')), isEmpty);
    expect(find.byKey(const ValueKey('emp-settle-open')), findsOneWidget);
  });

  // ─────────── «ابدأ العدّ هنا» + سطر «منذ ربطه» (١٣ ديسمبر — المالك: «تمام ابدي بالزر والسطر») ───────────
  group('ابدأ العدّ هنا — النموذج والسطر', () {
    test('pre_count من ردّ الخادم: الأعداد، والسالب والتالف صفر، وغيابه null', () {
      final s = EmployeeLimitStatus.fromJson({
        ..._status(9, cash: 0, debt: 0, ops: 0, started: false),
        'pre_count': {'since': '2026-12-11T10:55:21.000Z', 'activations': 2, 'extensions': '1', 'debt_payments': -3, 'debts_added': 'x'},
      })!;
      final p = s.preCount!;
      expect([p.activations, p.extensions, p.debtPayments, p.debtsAdded, p.total], [2, 1, 0, 0, 3]);
      expect(p.since, DateTime.utc(2026, 12, 11, 10, 55, 21).toLocal());
      expect(EmployeeLimitStatus.fromJson(_status(9, cash: 0, debt: 0, ops: 0))!.preCount, isNull);
      expect(EmployeeLimitStatus.fromJson({..._status(9, cash: 0, debt: 0, ops: 0), 'pre_count': 'bad'})!.preCount, isNull);
    });
    test('السطر بالعدد وتمييزه وأنواعه بترتيبٍ ثابت، ولا سطر بلا عمليّات', () {
      expect(preCountLine(const EmployeePreCount(activations: 2, debtPayments: 1)), 'نفّذ هنا منذ ربطه 3 عمليّات خارج العدّ: تفعيل 2 · تسديد 1.');
      expect(preCountLine(const EmployeePreCount(activations: 1)), 'نفّذ هنا منذ ربطه عمليّة خارج العدّ: تفعيل 1.');
      expect(preCountLine(const EmployeePreCount(extensions: 1, debtsAdded: 1)), 'نفّذ هنا منذ ربطه عمليّتين خارج العدّ: تمديد 1 · إضافة دين أو رصيد 1.');
      expect(preCountLine(const EmployeePreCount(activations: 10, extensions: 2)), 'نفّذ هنا منذ ربطه 12 عمليّةً خارج العدّ: تفعيل 10 · تمديد 2.');
      expect(preCountLine(const EmployeePreCount()), isNull);
      expect(preCountLine(null), isNull);
    });
  });

  testWidgets('شركةٌ لم يبدأ عدّها والموجَّهة مقبولة ⇒ السطر والزرّ، والتأكيد يبدأ العدّ بمفتاحها ثمّ تظهر أرقامها', (t) async {
    await phone(t);
    srv.otherStarted = false;
    srv.otherPre = {'since': '2026-12-11T10:55:21.000Z', 'activations': 2, 'extensions': 0, 'debt_payments': 0, 'debts_added': 0};
    await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'كرار')));
    await settle(t);
    expect(textOf(t, 'emp-person-co-1-note'), 'لم يبدأ العدّ في هذه الشركة بعد.');
    expect(textOf(t, 'emp-person-co-1-pre'), 'نفّذ هنا منذ ربطه عمليّتين خارج العدّ: تفعيل 2.');
    expect(find.byKey(const ValueKey('emp-person-co-0-start')), findsNothing, reason: 'المفتوحة بدأ عدّها');
    await t.ensureVisible(find.byKey(const ValueKey('emp-person-co-1-start')));
    await t.tap(find.byKey(const ValueKey('emp-person-co-1-start')));
    await settle(t);
    expect(find.text('ابدأ العدّ في «JTSHOP»؟'), findsOneWidget);
    expect(srv.asked.where((a) => a.contains('/count/start')), isEmpty, reason: 'لا شيء قبل التأكيد');
    await t.tap(find.text('ابدأ العدّ'));
    await settle(t);
    expect(srv.asked.where((a) => a.contains('/count/start')).toList(), ['POST /api/v2/employee-limits/9/count/start $_kB'], reason: 'صفّه في JTSHOP بمفتاحها، مرّةً واحدة');
    expect(find.text('بدأ العدّ في «JTSHOP»'), findsOneWidget);
    expect(find.byKey(const ValueKey('emp-person-co-1-start')), findsNothing, reason: 'أُعيدت القراءة وبدأ العدّ');
    expect(find.byKey(const ValueKey('emp-person-co-1-cash')), findsOneWidget);
    expect(find.byKey(const ValueKey('emp-settle-person')), findsOneWidget, reason: 'صارت تُسوّى من هنا');
    expect(t.takeException(), isNull);
    await drain(t);
  });

  testWidgets('إلغاء التأكيد ⇒ لا طلب', (t) async {
    await phone(t);
    srv.otherStarted = false;
    await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'كرار')));
    await settle(t);
    await t.ensureVisible(find.byKey(const ValueKey('emp-person-co-1-start')));
    await t.tap(find.byKey(const ValueKey('emp-person-co-1-start')));
    await settle(t);
    await t.tap(find.text('إلغاء'));
    await settle(t);
    expect(srv.asked.where((a) => a.contains('/count/start')), isEmpty);
    expect(find.byKey(const ValueKey('emp-person-co-1-start')), findsOneWidget);
    await drain(t);
  });

  testWidgets('الموجَّهة غير مقبولة لـJTSHOP ⇒ النصّ القديم بلا زرّ، والسطر يبقى للعلم', (t) async {
    await phone(t);
    srv.otherStarted = false;
    srv.otherRouted = false;
    srv.otherPre = {'activations': 0, 'extensions': 1, 'debt_payments': 2, 'debts_added': 0};
    await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'كرار')));
    await settle(t);
    expect(textOf(t, 'emp-person-co-1-note'), 'لم تُضبط حدوده في هذه الشركة — اضبطها من صفحتها.');
    expect(find.byKey(const ValueKey('emp-person-co-1-start')), findsNothing);
    expect(textOf(t, 'emp-person-co-1-pre'), 'نفّذ هنا منذ ربطه 3 عمليّات خارج العدّ: تمديد 1 · تسديد 2.');
  });

  testWidgets('المفتوحة لم يبدأ عدّها ⇒ زرّها يبدأ العدّ بلا مفتاح (كما كانت)', (t) async {
    await phone(t);
    srv.openStarted = false;
    srv.openPre = {'activations': 0, 'extensions': 0, 'debt_payments': 1, 'debts_added': 0};
    await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'كرار')));
    await settle(t);
    expect(textOf(t, 'emp-person-co-0-note'), 'لم يبدأ العدّ هنا بعد.');
    expect(textOf(t, 'emp-person-co-0-pre'), 'نفّذ هنا منذ ربطه عمليّة خارج العدّ: تسديد 1.');
    await t.ensureVisible(find.byKey(const ValueKey('emp-person-co-0-start')));
    await t.tap(find.byKey(const ValueKey('emp-person-co-0-start')));
    await settle(t);
    await t.tap(find.text('ابدأ العدّ'));
    await settle(t);
    expect(srv.asked.where((a) => a.contains('/count/start')).toList(), ['POST /api/v2/employee-limits/7/count/start -']);
    expect(find.byKey(const ValueKey('emp-person-co-0-start')), findsNothing);
    expect(find.text('الفترة الحاليّة'), findsOneWidget, reason: 'حدوده وتسويته: الفترة بدأت');
    await drain(t);
  });

  testWidgets('رفض الخادم ⇒ رسالته، ولا قراءةٌ تُخفي الزرّ', (t) async {
    await phone(t);
    srv.otherStarted = false;
    srv.startReplies.add((409, {'success': false, 'code': 'EMPLOYEE_LIMITS_ROUTED_OFF', 'message': 'تسوية الموظف في هذه الشركة من صفحتها الآن — افتحها وحدها من «شركاتي» (لم يُحفظ شيء)'}));
    await t.pumpWidget(app(const EmployeeAccountScreen(employeeId: 7, title: 'كرار')));
    await settle(t);
    await t.ensureVisible(find.byKey(const ValueKey('emp-person-co-1-start')));
    await t.tap(find.byKey(const ValueKey('emp-person-co-1-start')));
    await settle(t);
    await t.tap(find.text('ابدأ العدّ'));
    await settle(t);
    expect(find.textContaining('لم يُحفظ شيء'), findsOneWidget);
    expect(find.byKey(const ValueKey('emp-person-co-1-start')), findsOneWidget);
    await drain(t);
  });

  testWidgets('٣٢٠ بكسلاً × ١٫٢: الشركة التي لم يبدأ عدّها بسطرها وزرّها بلا فيضان', (t) async {
    await phone(t, width: 320);
    t.platformDispatcher.textScaleFactorTestValue = 1.2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final open = EmployeeLimitStatus.fromJson(_status(7, cash: 1250000, debt: 835000, ops: 112))!;
    final other = EmployeeLimitStatus.fromJson(_status(9, cash: 0, debt: 0, ops: 0, started: false, routed: true,
        pre: {'activations': 12, 'extensions': 3, 'debt_payments': 7, 'debts_added': 2}))!;
    final cos = [
      PersonCompany(name: 'ايرث لنك — مكتب الصدر الرئيسيّ', isOpen: true, employeeId: 7, status: open),
      PersonCompany(name: 'sas-safer.com للإنترنت والاتّصالات', isOpen: false, key: _kB, employeeId: 9, status: other),
    ];
    await t.pumpWidget(app(Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(12), child: EmployeePersonCard(companies: cos, onStartCount: (_) {}))))));
    await settle(t, rounds: 2);
    expect(find.byKey(const ValueKey('emp-person-co-1-start')), findsOneWidget);
    expect(textOf(t, 'emp-person-co-1-pre'), 'نفّذ هنا منذ ربطه 24 عمليّةً خارج العدّ: تفعيل 12 · تمديد 3 · تسديد 7 · إضافة دين أو رصيد 2.');
    expect(t.takeException(), isNull);
    await drain(t);
  });
}

class _SrvNoPages extends _Srv {
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    if (o.uri.path == '/api/v2/employee-limits/7' && o.method.toUpperCase() == 'GET') {
      asked.add('GET /api/v2/employee-limits/7 ${o.headers['x-company-key'] ?? '-'}');
      final body = _status(7, cash: 65000, debt: 35000, ops: 2)..remove('pages');
      return ResponseBody.fromString(jsonEncode({'success': true, 'data': body}), 200, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });
    }
    return super.fetch(o, rs, cf);
  }
}
