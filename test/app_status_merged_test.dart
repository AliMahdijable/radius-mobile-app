import 'dart:async';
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
import 'package:rad_mysvcs/api/app_status_api.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/models/merged_company.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/desktop/desk_table_scroll.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_mode.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_v3.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_table_row.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/subscriber_marks.dart';
import 'package:rad_mysvcs/widgets/app_status.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'employee_ledger/ledger_fixture.dart' show LedgerDiskLoader;

/// «كل الشركات» — «حالة تطبيق المشترك» بالقائمة لكلّ شركة (٢١ ديسمبر — المالك: «اي ميزه لها قابليه تنضاف بوضع الشركات الكل، يعني من يعرض كل
/// الشركات ضيفوها وعمموها»). كان رمز الهاتف بالكرت والجدول وفلتر «تطبيق MyServices» للمفتوحة وحدها (`companyKey == null`)؛ صفحة المشترك
/// وحدها كانت بلقطة شركته (١١ ديسمبر). الخادم: `GET /api/v2/portal/app-status` موجَّهٌ للساس وايرث لنك والمُضافة (companyRoutingAllow).
const _kA = 'c0000000000a1';
const _kB = 'c0000000000b2';
const _kF = 'c0000000000f4';

MergedCompany _co(String key, MergedProvider p, String name, int i) => MergedCompany(
      key: key,
      code: 'co$i',
      username: 'admin$i',
      name: name,
      provider: p,
      colorIndex: i,
      adminId: '${i}00',
      ns: 'ns$i',
      currency: 'IQD',
      home: false,
      status: MergedStatus.ok,
      index: i,
    );

final _companies = [
  _co(_kA, MergedProvider.sas4, 'ألف', 1),
  _co(_kB, MergedProvider.earthlink, 'باء', 2),
  _co(_kF, MergedProvider.fiberx, 'فاء', 4),
];

Subscriber _sub(String idx, {String? company, String first = 'علي'}) {
  final s = Subscriber.fromJson({
    'idx': idx,
    'username': 'u$idx',
    'firstname': first,
    'lastname': 'حسن',
    'expiration': '2027-01-20 10:00:00',
    'remaining_days': 30,
    'profile_name': 'FIBER 35',
    'enabled': 1,
  });
  return company == null ? s : s.withCompany(company);
}

/// الرقم 9 بحالين مختلفين في شركتين؛ 10 في «ألف» بنسخةٍ قديمة؛ «باء» بلا 10.
class _Srv implements HttpClientAdapter {
  final asked = <String>[];
  bool bOff = false;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final key = o.headers['x-company-key'] as String?;
    asked.add('${o.method} ${o.uri.path} ${key ?? '-'}');
    final h = <String, List<String>>{
      Headers.contentTypeHeader: [Headers.jsonContentType],
      if (key != null) 'x-company-key': [key],
    };
    ResponseBody j(Object b, [int s = 200]) => ResponseBody.fromString(jsonEncode(b), s, headers: h);
    if (o.uri.path == AppStatusStore.path) {
      if (key == _kB && bOff) return j({'success': true, 'enabled': false});
      return j({
        'success': true,
        'enabled': true,
        'summary': {'on': 1, 'off': 0, 'old': key == _kA ? 1 : 0, 'total': 2},
        'subscribers': [
          {'idx': '9', 's': key == _kA ? 'on' : 'off', 'seen': 1766300000000},
          if (key == _kA) {'idx': '10', 's': 'old'},
        ],
      });
    }
    return j({'success': false}, 404);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Srv srv;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({'auth.token': 'tok', 'auth.admin_id': 'supernet:12'});
    SharedPreferences.setMockInitialValues({});
    srv = _Srv();
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    CompanyRefs.reset();
    AppStatusStore.debugReset();
    SubscriberMarks.resetCompanies();
    MergedMode.data.value = MergedCompaniesData(routing: true, writes: true, companies: _companies);
  });
  tearDown(() {
    MergedMode.data.value = null;
    AppStatusStore.debugReset();
  });

  group('اللقطة لكلّ شركة', () {
    test('كلّ صفٍّ بلقطة شركته — الرقم نفسه بحالين في شركتين، وفايبر اكس لا يُسأل، وبلا مفتاح ⇒ المفتوحة', () async {
      await AppStatusStore.loadCompanies([_kA, _kB, _kF]);
      expect(AppStatusStore.stateFor(_sub('9', company: _kA)), AppState.on);
      expect(AppStatusStore.stateFor(_sub('9', company: _kB)), AppState.off);
      expect(AppStatusStore.stateFor(_sub('10', company: _kA)), AppState.old);
      expect(AppStatusStore.stateFor(_sub('10', company: _kB)), AppState.none);
      expect(AppStatusStore.knownFor(_sub('9', company: _kF)), isFalse);
      expect(AppStatusStore.knownFor(_sub('9')), isFalse, reason: 'المفتوحة لم تُقرأ');
      expect(srv.asked, unorderedEquals(['GET ${AppStatusStore.path} $_kA', 'GET ${AppStatusStore.path} $_kB']));
    });

    test('العدّ لصفوفٍ من شركاتٍ عدّة: كلٌّ بلقطة شركته، وشركةٌ بلا لقطةٍ مفعّلة خارج العدّ (لا «بلا تطبيق» كاذبة)', () async {
      srv.bOff = true;
      await AppStatusStore.loadCompanies([_kA, _kB, _kF]);
      final rows = [
        _sub('9', company: _kA),
        _sub('10', company: _kA),
        _sub('11', company: _kA),
        _sub('9', company: _kB),
        _sub('9', company: _kF),
      ];
      final c = appStateCountsFor(rows);
      expect(c[AppState.on], 1);
      expect(c[AppState.old], 1);
      expect(c[AppState.none], 1, reason: '11 في «ألف» وحده — «باء» مطفأة وفايبر اكس لا تُسأل');
      expect(c[AppState.off], 0);
    });
  });

  group('الرمز بالقائمة', () {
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
              home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: child)),
            ),
          ),
        );

    Future<void> pump(WidgetTester t, Widget w, {double width = 400}) async {
      await EasyLocalization.ensureInitialized();
      t.view.physicalSize = Size(width, 1800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(w));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    for (final mode in SubscriberCardMode.values) {
      testWidgets('${mode.name}: الكرت بشارة تطبيق شركة صفّه — والرقم نفسه في الأخرى بحالها هي', (t) async {
        await t.runAsync(() => AppStatusStore.loadCompanies([_kA, _kB]));
        SubscriberCardModePref.mode.value = mode;
        addTearDown(() => SubscriberCardModePref.mode.value = SubscriberCardMode.card);
        await pump(
            t,
            ListView(children: [
              SubscriberCardV3(sub: _sub('9', company: _kA, first: 'أحمد'), selected: false, onLongPress: () {}, onTap: () {}, mode: mode),
              SubscriberCardV3(sub: _sub('9', company: _kB, first: 'باقر'), selected: false, onLongPress: () {}, onTap: () {}, mode: mode),
            ]));
        expect(find.byKey(const ValueKey('sub-app-mark-on')), findsOneWidget);
        expect(find.byKey(const ValueKey('sub-app-mark-off')), findsOneWidget);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('جدول الحاسبة: رمز التطبيق بجانب الاسم بلقطة شركة الصفّ', (t) async {
      await t.runAsync(() => AppStatusStore.loadCompanies([_kA, _kB]));
      final scroll = DeskHScroll();
      addTearDown(scroll.dispose);
      Widget row(Subscriber s) => SubscriberTableRow(
            sub: s,
            columns: const SubscriberTableColumns(shown: [], widths: {}, nameWidth: 420, viewport: 1398, content: 1398),
            scroll: scroll,
            open: false,
            selected: false,
            selectionMode: false,
            onTap: () {},
            onToggleSelect: null,
          );
      await pump(
          t,
          ListView(children: [
            row(_sub('10', company: _kA, first: 'أحمد')),
            row(_sub('9', company: _kB, first: 'باقر')),
            row(_sub('9', company: _kF, first: 'فهد')),
          ]),
          width: 1400);
      expect(find.byKey(const ValueKey('sub-app-mark-old')), findsOneWidget);
      expect(find.byKey(const ValueKey('sub-app-mark-off')), findsOneWidget);
      expect(find.byKey(const ValueKey('sub-app-mark')), findsNWidgets(2), reason: 'فايبر اكس بلا رمز');
      expect(t.takeException(), isNull);
    });
  });

  test('الربط بالشاشة: القائمة المدموجة تجلب لقطة كلّ شركة، والفلتر يظهر بها ويعدّ بشركة كلّ صفّ، والشاشة تُعاد مع لقطات الشركات', () {
    final src = File('lib/screens/subscribers/subscribers_screen.dart').readAsStringSync();
    final start = src.indexOf('Future<void> _loadMerged(');
    final end = src.indexOf('Future<void> _loadMergedSide(', start);
    expect(src.substring(start, end), contains('AppStatusStore.loadCompanies('));
    expect(src, contains('AppStatusStore.companyTick.addListener(_onAppStatus)'));
    expect(src, contains('AppStatusStore.companyTick.removeListener(_onAppStatus)'));
    expect(src, isNot(contains('appStateCounts(_managerScoped')), reason: 'العدّ بـappStateCountsFor (لقطة شركة كلّ صفّ)');
    expect(src, contains('AppStatusStore.knownFor(s) && AppStatusStore.stateFor(s) == appF'));
    expect(src, isNot(contains('AppStatusStore.current.value.enabled && !_big && !(_all.isNotEmpty && _all.first.companyKey != null)')));
  });
}
