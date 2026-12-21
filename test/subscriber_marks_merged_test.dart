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
import 'package:rad_mysvcs/api/auto_activate_api.dart';
import 'package:rad_mysvcs/api/auto_extend_api.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/api/debt_cutoff_api.dart';
import 'package:rad_mysvcs/api/debt_cutoff_manual_api.dart';
import 'package:rad_mysvcs/api/disable_schedule_api.dart';
import 'package:rad_mysvcs/models/merged_company.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/dc_timer_pill.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_mode.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_v3.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_table_row.dart';
import 'package:rad_mysvcs/screens/desktop/desk_table_scroll.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/subscriber_marks.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'employee_ledger/ledger_fixture.dart' show LedgerDiskLoader;

/// «كل الشركات» — علامات الجدولة بجانب الاسم وشارة «يُوقَف» بشريط الدين لكلّ شركة (٢١ ديسمبر — المالك: «بالرموز مال مؤقت والمجدولات وهالامور
/// هاي ما معممه بكل الشركات، هاي هم لازم تعممها»). كانت صفوف الوضع كلّها بلا علامات ولا مؤقّت (`companyKey != null ⇒ []`)، وعلامة
/// «التعطيل المجدول» لم تظهر حتى للشركة الوحدها (بوّابتها تسأل بلا صفوف). عقد الخادم (server/companyRoutingAllow.js): disable-schedules
/// ومواعيد الإيقاف (me/upcoming/manual) للساس وايرث لنك والمُضافة، وauto-activate/auto-extend للساس وايرث لنك، وفايبر اكس بلا شيء منها.
const _kA = 'c0000000000a1'; // ساس «ألف»
const _kB = 'c0000000000b2'; // ايرث لنك «باء»
const _kK = 'c0000000000c3'; // مُضافة «كاف»
const _kF = 'c0000000000f4'; // فايبر اكس

final _h = DateTime.now().millisecondsSinceEpoch;
const _day = 86400000;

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

final _all = [
  _co(_kA, MergedProvider.sas4, 'ألف', 1),
  _co(_kB, MergedProvider.earthlink, 'باء', 2),
  _co(_kK, MergedProvider.kit, 'كاف', 3),
  _co(_kF, MergedProvider.fiberx, 'فاء', 4),
];

Subscriber _sub(String idx, String user, {String? company, num balance = 0, String first = 'علي'}) {
  final s = Subscriber.fromJson({
    'idx': idx,
    'username': user,
    'firstname': first,
    'lastname': 'حسن',
    'expiration': '2027-01-20 10:00:00',
    'remaining_days': 30,
    'profile_name': 'FIBER 35',
    'enabled': 1,
    'balance': balance,
    // الدين من الملاحظات بإشارتها (سالب = دين) — كما يقرؤه الكرت
    if (balance != 0) 'notes': '$balance',
  });
  return company == null ? s : s.withCompany(company);
}

String _iso(int ms) => DateTime.fromMillisecondsSinceEpoch(ms).toUtc().toIso8601String();

/// خادمٌ بصدى المفتاح: لكلّ شركةٍ قوائمها — والرقم 9 في ثلاث شركاتٍ بثلاثة أشياء مختلفة (لا يلتبس).
class _Srv implements HttpClientAdapter {
  final asked = <String>[];
  final fail = <String>{};

  /// قوائم المفتوحة (بلا مفتاح): «التعطيل المجدول» بلا صفوف على `?idx=-` (البوّابة) وبصفّها كاملةً.
  bool openHasSchedule = true;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final key = o.headers['x-company-key'] as String?;
    final m = o.method.toUpperCase();
    final path = o.uri.path;
    final q = o.uri.query;
    asked.add('$m $path${q.isEmpty ? '' : '?$q'} ${key ?? '-'}');
    final h = <String, List<String>>{
      Headers.contentTypeHeader: [Headers.jsonContentType],
      if (key != null) 'x-company-key': [key],
    };
    ResponseBody j(Object b, [int s = 200]) => ResponseBody.fromString(jsonEncode(b), s, headers: h);
    if (key != null && fail.contains(key)) {
      return j({'success': false, 'code': 'COMPANY_UPSTREAM_UNAVAILABLE', 'message': 'تعذّر'}, 409);
    }
    if (m != 'GET') return j({'success': true});
    final co = key ?? 'open';
    switch (path) {
      case '/api/v2/disable-schedules':
        final probe = o.uri.queryParameters['idx'] == '-';
        final items = probe
            ? const <Object>[]
            : switch (co) {
                _kA => [
                    {'id': 1, 'idx': '9', 'username': 'ali', 'kind': 'daily', 'start': '22:00', 'end': '06:00', 'status': 'active', 'state': 'waiting', 'summary': 'يوميّاً 10:00 م ⇠ 6:00 ص', 'state_text': 'ينتظر موعده'},
                  ],
                _kK => [
                    {'id': 2, 'idx': '9', 'username': 'kit9', 'kind': 'once', 'status': 'active', 'state': 'waiting', 'summary': 'مرّة واحدة', 'state_text': 'ينتظر موعده'},
                  ],
                'open' when openHasSchedule => [
                    {'id': 3, 'idx': '5', 'username': 'open5', 'kind': 'daily', 'start': '23:00', 'end': '07:00', 'status': 'active', 'state': 'waiting', 'summary': 'يوميّاً 11:00 م ⇠ 7:00 ص', 'state_text': 'ينتظر موعده'},
                  ],
                _ => const <Object>[],
              };
        return j({'success': true, 'data': {'available': true, 'supported': true, 'items': items}});
      case '/api/v2/auto-activate':
        return j({
          'success': true,
          'enabled': true,
          'supported': true,
          'rules': [
            if (co == _kB)
              {'idx': '9', 'username': 'ali@net', 'mode': 'expiry', 'payment': 'cash', 'enabled': true, 'nextAt': _iso(_h + 3 * _day), 'skipped': false},
          ],
        });
      case '/api/v2/auto-extend':
        return j({
          'success': true,
          'enabled': true,
          'supported': true,
          'rules': [
            if (co == _kA) {'idx': '10', 'username': 'b', 'enabled': true, 'hour': 23, 'times': 3, 'done': 1, 'nextAt': _iso(_h + _day)},
          ],
        });
      case '/api/v2/debt-cutoff/me':
        return j({'success': true, 'data': {'feature_enabled': true, 'can_view': true, 'can_manage': true, 'can_toggle': true}});
      case '/api/v2/debt-cutoff/upcoming':
        return j({
          'success': true,
          'data': {
            'enabled': true,
            'items': [
              if (co == _kA)
                {'kind': 'manual', 'status': 'pending', 'bucket': 'upcoming', 'sub': '11', 'idx': '11', 'username': 'c', 'id': 7, 'at': _iso(_h + 2 * _day), 'mode': 'disable'},
            ],
          },
        });
      case '/api/v2/debt-cutoff/manual':
        return j({
          'success': true,
          'supported': true,
          'items': [
            if (co == _kA) {'id': 7, 'idx': '11', 'username': 'c', 'run_at': _h + 2 * _day, 'status': 'pending', 'mode': 'disable'},
            if (co == _kB) {'id': 8, 'idx': '9', 'username': 'ali@net', 'run_at': _h + 4 * _day, 'status': 'pending', 'mode': 'disable'},
          ],
        });
    }
    return j({'success': false, 'message': 'غير معروف'}, 404);
  }

  @override
  void close({bool force = false}) {}

  List<String> of(String? key) => [for (final a in asked) if (a.endsWith(' ${key ?? '-'}')) a.substring(0, a.lastIndexOf(' '))];
}

void _resetAll() {
  DisableScheduleState.reset();
  AutoActivateState.reset();
  AutoExtendState.reset();
  DebtCutoffState.reset();
  DcUpcomingMarks.reset();
  DcManualMarks.reset();
  SubscriberMarks.debugOverride = null;
  SubscriberMarks.resetCompanies();
  SubscriberMarks.debugInvalidate();
}

List<SubMarkKind> _kinds(Subscriber s) => SubscriberMarks.of(s).map((m) => m.kind).toList();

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
    _resetAll();
  });
  tearDown(_resetAll);

  group('لكلّ شركةٍ علاماتها', () {
    test('صفّ كلّ شركةٍ يأخذ علامات شركته وحدها — والرقم نفسه في ثلاث شركاتٍ لا يلتبس، وبلا مفتاح ⇒ المفتوحة', () async {
      await SubscriberMarks.warmCompanies(_all);
      expect(_kinds(_sub('9', 'ali', company: _kA)), [SubMarkKind.disableSchedule]);
      expect(_kinds(_sub('9', 'ali@net', company: _kB)), [SubMarkKind.autoActivate]);
      expect(_kinds(_sub('9', 'kit9', company: _kK)), [SubMarkKind.disableSchedule]);
      expect(_kinds(_sub('9', 'x', company: _kF)), isEmpty);
      expect(_kinds(_sub('10', 'b', company: _kA)), [SubMarkKind.autoExtend]);
      expect(_kinds(_sub('11', 'c', company: _kA)), [SubMarkKind.dcManual]);
      expect(_kinds(_sub('11', 'c', company: _kB)), isEmpty, reason: 'موعد «ألف» لا يظهر على صفٍّ بالرقم نفسه في «باء»');
      expect(_kinds(_sub('9', 'ali')), isEmpty, reason: 'صفٌّ بلا مفتاح ⇒ المفتوحة (لم تُقرأ هنا)');
      // سطر العلامة من شركتها
      expect(SubscriberMarks.of(_sub('9', 'ali', company: _kA)).single.line, 'يوميّاً 10:00 م ⇠ 6:00 ص · ينتظر موعده');
    });

    test('شارة «يُوقَف» بشريط الدين: مواعيد كلّ شركةٍ بمفتاحها، وبلا مفتاح ⇒ المفتوحة', () async {
      await SubscriberMarks.warmCompanies(_all);
      expect(DcManualMarks.ofFor(_kB, idx: '9', username: 'ali@net')?.id, 8);
      expect(DcManualMarks.ofFor(_kA, idx: '9', username: 'ali'), isNull);
      expect(DcManualMarks.ofFor(_kA, idx: '11', username: 'c')?.id, 7);
      expect(DcManualMarks.ofFor(_kK, idx: '11', username: 'c'), isNull);
      expect(DcManualMarks.ofFor(null, idx: '11', username: 'c'), isNull, reason: 'المفتوحة لم تُقرأ');
      expect(DcManualMarks.ofFor(_kB, username: 'ALI@net')?.id, 8, reason: 'باليوزر بلا حالة حروف');
    });

    test('الطلبات بما يخدمه الخادم: الساس وايرث لنك ستّ قراءات، والمُضافة بلا التلقائيّ، وفايبر اكس بلا شيء — كلٌّ بمفتاحه', () async {
      await SubscriberMarks.warmCompanies(_all);
      const six = {
        'GET /api/v2/disable-schedules',
        'GET /api/v2/auto-activate',
        'GET /api/v2/auto-extend',
        'GET /api/v2/debt-cutoff/me',
        'GET /api/v2/debt-cutoff/upcoming?with=remind',
        'GET /api/v2/debt-cutoff/manual?with=remind',
      };
      expect(srv.of(_kA).toSet(), six);
      expect(srv.of(_kB).toSet(), six);
      expect(srv.of(_kK).toSet(), six.difference({'GET /api/v2/auto-activate', 'GET /api/v2/auto-extend'}));
      expect(srv.of(_kF), isEmpty);
      expect(srv.of(null), isEmpty, reason: 'لا طلب للمفتوحة بلا مفتاح من هنا');
    });

    test('صلاحيّة الموظّف في صفحته: ما لا يملكه لا يُسأل', () async {
      await SubscriberMarks.warmCompanies([_all[0]], may: (k, perms) => !perms.contains(kAaPerm) && !perms.contains(kAxPerm));
      expect(srv.of(_kA), isNot(contains('GET /api/v2/auto-activate')));
      expect(srv.of(_kA), isNot(contains('GET /api/v2/auto-extend')));
      expect(srv.of(_kA), contains('GET /api/v2/disable-schedules'));
    });
  });

  group('المدّة والتجديد', () {
    test('ضمن مدّتها لا طلب، وكتابةٌ موجَّهة على شركةٍ تجعلها وحدها طازجة، والسحب يقرأ الكلّ', () async {
      await SubscriberMarks.warmCompanies(_all);
      final n = srv.asked.length;
      await SubscriberMarks.warmCompanies(_all);
      expect(srv.asked.length, n, reason: 'ضمن مدّتها');
      SubscriberMarks.companyTouched(_kA);
      srv.asked.clear();
      await SubscriberMarks.warmCompanies(_all);
      expect(srv.of(_kA), isNotEmpty);
      expect(srv.of(_kB), isEmpty);
      srv.asked.clear();
      await SubscriberMarks.warmCompanies(_all, force: true);
      expect(srv.of(_kA), isNotEmpty);
      expect(srv.of(_kB), isNotEmpty);
    });

    test('كتابةٌ موجَّهة حقيقيّة (onWrite) تُسقط علامات شركتها وقائمتها', () async {
      final prev = CompanyRoute.onWrite;
      CompanyRoute.onWrite = null;
      MergedSubscribers.install();
      addTearDown(() => CompanyRoute.onWrite = prev);
      await SubscriberMarks.warmCompanies(_all);
      await CompanyRoute.run(_kB, () => ApiClient.dio.put<dynamic>('/api/v2/disable-schedules/9', data: {'kind': 'once'}));
      srv.asked.clear();
      await SubscriberMarks.warmCompanies(_all);
      expect(srv.of(_kB), isNotEmpty, reason: 'شركة الكتابة طازجة');
      expect(srv.of(_kA), isEmpty);
    });

    test('تعذّر شركةٍ: يبقى آخر ما عُرف منها، ولا يُعاد طلبها قبل دقيقة، والأخرى تعمل', () async {
      await SubscriberMarks.warmCompanies(_all);
      srv.fail.add(_kB);
      SubscriberMarks.companyTouched(_kB);
      await SubscriberMarks.warmCompanies(_all);
      expect(_kinds(_sub('9', 'ali@net', company: _kB)), [SubMarkKind.autoActivate], reason: 'لا تختفي علامةٌ بعثرة');
      expect(DcManualMarks.ofFor(_kB, idx: '9')?.id, 8);
      srv.asked.clear();
      await SubscriberMarks.warmCompanies(_all);
      expect(srv.of(_kB), isEmpty, reason: 'التعذّر يُعاد بعد دقيقة');
      // شركةٌ تتعذّر من أوّل مرّة ⇒ بلا علامات (لا شيء معروف)
      SubscriberMarks.resetCompanies();
      await SubscriberMarks.warmCompanies(_all);
      expect(_kinds(_sub('9', 'ali@net', company: _kB)), isEmpty);
      expect(_kinds(_sub('9', 'ali', company: _kA)), [SubMarkKind.disableSchedule]);
    });

    test('تبديل الشركة أو الخروج (MergedMode.reset) يمسح علامات الشركات ومواعيدها', () async {
      await SubscriberMarks.warmCompanies(_all);
      expect(_kinds(_sub('9', 'ali', company: _kA)), isNotEmpty);
      MergedMode.reset();
      expect(_kinds(_sub('9', 'ali', company: _kA)), isEmpty);
      expect(DcManualMarks.ofFor(_kB, idx: '9'), isNull);
    });

    test('جوابٌ يصل بعد التبديل لا يُكتب (عهدٌ جديد)', () async {
      final pending = SubscriberMarks.warmCompanies(_all);
      SubscriberMarks.resetCompanies();
      await pending;
      expect(_kinds(_sub('9', 'ali', company: _kA)), isEmpty);
      expect(DcManualMarks.ofFor(_kB, idx: '9'), isNull);
    });
  });

  test('الربط بالشاشة: القائمة المدموجة تطلب علامات كلّ شركةٍ ظهرت صفوفها بصلاحيّة الموظّف في صفحتها', () {
    final src = File('lib/screens/subscribers/subscribers_screen.dart').readAsStringSync();
    final start = src.indexOf('Future<void> _loadMerged(');
    final end = src.indexOf('Future<void> _loadMergedSide(', start);
    expect(start, greaterThan(0));
    final body = src.substring(start, end);
    expect(body, contains('SubscriberMarks.warmCompanies('));
    expect(body, contains('MergedMode.pagePermAny'));
  });

  group('الشركة الوحدها', () {
    test('«التعطيل المجدول» من القائمة الكاملة لا من البوّابة (كانت بلا صفوف فلم تظهر العلامة قطّ)', () async {
      await SubscriberMarks.warm(force: true);
      expect(srv.of(null), contains('GET /api/v2/disable-schedules?idx=-'), reason: 'البوّابة كما هي');
      expect(srv.of(null), contains('GET /api/v2/disable-schedules'), reason: 'والقائمة الكاملة للعلامات');
      expect(_kinds(_sub('5', 'open5')), [SubMarkKind.disableSchedule]);
      expect(SubscriberMarks.of(_sub('5', 'open5')).single.line, 'يوميّاً 11:00 م ⇠ 7:00 ص · ينتظر موعده');
    });

    test('شارة «يُوقَف» تُقرأ مع القائمة (لا تنتظر فتح صفحة مشترك)، وبلا جلسةٍ لا طلب', () async {
      await SubscriberMarks.warm(force: true);
      expect(srv.of(null), contains('GET /api/v2/debt-cutoff/manual?with=remind'));
      FlutterSecureStorage.setMockInitialValues({});
      DcManualMarks.reset();
      srv.asked.clear();
      await DcManualMarks.load(force: true);
      expect(srv.asked, isEmpty);
    });
  });

  group('الكرت والجدول', () {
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

    for (final mode in SubscriberCardMode.values) {
      testWidgets('${mode.name}: صفّ «كل الشركات» بعلامته وشارة «يُوقَف» من شركته — وصفّ شركةٍ أخرى بالرقم نفسه بلا شارة', (t) async {
        await t.runAsync(() => SubscriberMarks.warmCompanies(_all));
        SubscriberCardModePref.mode.value = mode;
        addTearDown(() => SubscriberCardModePref.mode.value = SubscriberCardMode.card);
        await EasyLocalization.ensureInitialized();
        t.view.physicalSize = const Size(400, 1800);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final b = _sub('9', 'ali@net', company: _kB, balance: -15000, first: 'باقر');
        final a = _sub('9', 'ali', company: _kA, balance: -15000, first: 'أحمد');
        await t.pumpWidget(app(ListView(children: [
          SubscriberCardV3(sub: b, selected: false, onLongPress: () {}, onTap: () {}, mode: mode),
          SubscriberCardV3(sub: a, selected: false, onLongPress: () {}, onTap: () {}, mode: mode),
        ])));
        for (var i = 0; i < 6; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(find.byKey(const ValueKey('sub-mark-autoActivate')), findsOneWidget, reason: 'علامة «باء»');
        expect(find.byKey(const ValueKey('sub-mark-disableSchedule')), findsOneWidget, reason: 'علامة «ألف»');
        // المختصر سطرٌ واحد بمبلغ الدين وحده (بلا شارة مؤقّت بتصميمه، كالشركة الوحدها)
        expect(find.byType(DcmTimerPill), mode == SubscriberCardMode.compact ? findsNothing : findsOneWidget, reason: 'موعد «باء» وحده');
        expect(t.takeException(), isNull);
      });
    }
    testWidgets('جدول الحاسبة: علامات الجدولة بجانب الاسم (كانت للكارت وحده) — صفّ «كل الشركات» بعلامة شركته، ونقرتها تشرح', (t) async {
      await t.runAsync(() => SubscriberMarks.warmCompanies(_all));
      await EasyLocalization.ensureInitialized();
      t.view.physicalSize = const Size(1400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final scroll = DeskHScroll();
      addTearDown(scroll.dispose);
      var opened = 0;
      Widget row(Subscriber s) => SubscriberTableRow(
            sub: s,
            // «المشترك» وحده (خانة الأيّام تتجاوز نصف بكسلٍ بخطّ الفحص — سابقٌ وخارج العلامات)
            columns: const SubscriberTableColumns(shown: [], widths: {}, nameWidth: 420, viewport: 1398, content: 1398),
            scroll: scroll,
            open: false,
            selected: false,
            selectionMode: false,
            onTap: () => opened++,
            onToggleSelect: null,
          );
      await t.pumpWidget(app(ListView(children: [
        row(_sub('9', 'ali@net', company: _kB, first: 'باقر')),
        row(_sub('9', 'x', company: _kF, first: 'فهد')),
        row(_sub('9', 'ali', first: 'بلا مفتاح')),
      ])));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(const ValueKey('sub-mark-autoActivate')), findsOneWidget);
      expect(find.byKey(const ValueKey('sub-marks')), findsOneWidget, reason: 'فايبر اكس والمفتوحة (لم تُقرأ) بلا علامات');
      await t.tap(find.byKey(const ValueKey('sub-marks')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('sub-marks-sheet')), findsOneWidget);
      expect(opened, 0, reason: 'نقرة العلامة تشرح، لا تفتح المشترك');
      expect(t.takeException(), isNull);
    });
  });
}
