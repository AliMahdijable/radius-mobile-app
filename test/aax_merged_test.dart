import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/auto_activate_api.dart';
import 'package:rad_mysvcs/api/auto_extend_api.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/auto_activate/auto_activate_screen.dart';
import 'package:rad_mysvcs/screens/auto_extend/auto_extend_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/extend_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «التفعيل التلقائي» و«التمديد التلقائي» في «كل الشركات» (١٧ ديسمبر — المالك: «تمام اكمل بعد تعميم الميزات الاخرى بوضع الشركتين»؛
/// الخادم aa_routed/ax_routed + companyRoutingAllow auto-activate-*/auto-extend-*). ردود الشركة بأشكال الخادم الحقيقيّة (ruleOut):
///   • صفحة المشترك: زرّ «التفعيل التلقائي» لصفّ شركة ساسٍ أخرى يُقرأ بمفتاحها؛ كتابتها الموجَّهة غير مُعلَنة ⇒ مقفلٌ بمكانه بسببها؛
///     مُعلَنة ⇒ الحفظ بنافذة المشترك ومرجعها في شركته، واقتراح «موعد التسديد» منها. ايرث لنك وفايبر اكس ⇒ لا زرّ ولا سؤال.
///   • نافذة التمديد: قسم «التمديد التلقائي» لصفّ ساس/ايرث لنك بشركته؛ غير مُعلَنة ⇒ لا قسم؛ مُعلَنة ⇒ التشغيل بمرجع نافذته.
///   • القسمان في «قوائم أخرى»: قواعد شركة الشريط بمفتاحها (لا حالة المفتوحة العامّة)، والكتابة لمشتركٍ واحد بنافذته في شركته، أو
///     مقفلةٌ بسببها؛ شركةٌ لا تخدمها ⇒ «غير متاح» بلا طلب.
///   • الوضع العاديّ كما كان (بلا مفتاح).
const _v = SimVariant(390, dark: false);
const _kA = 'c0000000000aa'; // المفتوحة (ساس)
const _kB = 'c0000000000bb'; // ساسٌ أخرى
const _kE = 'c0000000000ee'; // ايرث لنك
const _kF = 'c0000000000ff'; // فايبر اكس (لا تدخل «كل الشركات» بالتطبيق)
const _kK = 'c0000000000cc'; // شركةٌ مُضافة (نبض)
const _lockText = 'من صفحتها الآن';

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) => ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

String _refOf(String key, String idx) => 'r_${key.substring(1)}x${idx.padLeft(9, '0')}';

String _quoteOf(String key, String idx) => 'r_${key.substring(1)}q${idx.padLeft(9, '0')}';

/// autoActivate.ruleOut — قاعدةٌ «عند انتهاء اشتراكه كلّ مرّة» بدين.
Map<String, dynamic> _aaRule({bool skipped = false}) => {
      'idx': '1520',
      'username': 'ali.k',
      'name': 'علي كريم',
      'mode': 'expiry',
      'runAt': null,
      'repeat': true,
      'payment': 'debt',
      'partialAmount': null,
      'notifyDays': 1,
      'dueDays': null,
      'dueMode': null,
      'kind': null,
      'maxDebt': null,
      'enabled': true,
      'nextAt': '2026-12-25T11:30:00.000Z',
      'skipped': skipped,
      'lastStatus': null,
      'lastMessage': null,
      'lastRunAt': null,
    };

/// autoExtend.ruleOut.
Map<String, dynamic> _axRule({bool enabled = true}) => {
      'idx': '1520',
      'username': 'ali.k',
      'name': 'علي كريم',
      'enabled': enabled,
      'hour': 23,
      'times': 3,
      'until': null,
      'done': 0,
      'profileId': '61',
      'nextAt': enabled ? '2026-12-25T20:00:00.000Z' : null,
      'stopReason': enabled ? null : 'manual',
      'lastStatus': null,
      'lastMessage': null,
      'lastRunAt': null,
    };

/// الشركات خلف التوجيه: تصدي المفتاح، تسكّ مرجع النافذة على GET المشترك وعرض السعر على خيارات التمديد، وترفض كتابات المشترك
/// بلا مرجعها الصحيح (companyRouting) ثمّ بلا إعلان كتابتها (aa_routed/ax_routed)، وتعلن [routedWrites] بقراءتي القائمتين.
class _Routed implements HttpClientAdapter {
  _Routed(this.inner);
  final HttpClientAdapter inner;
  final requests = <RequestOptions>[];
  bool? routedWrites = false;
  bool aaHasRule = true;
  bool axHasRule = true;

  List<RequestOptions> of(String method, String path, [String? key]) => [
        for (final o in requests)
          if (o.method == method && o.uri.path == path && (key == null || o.headers['x-company-key'] == key)) o,
      ];

  List<String> get writes => [
        for (final o in requests)
          if (o.method != 'GET' && !CompanyRoute.isRead(o.method, o.uri.path)) '${o.method} ${o.uri.path}'
      ];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final key = o.headers['x-company-key'] as String?;
    if (key == null) return inner.fetch(o, requestStream, cancelFuture);
    requests.add(o);
    final h = <String, List<String>>{
      'x-company-key': [key],
    };
    final path = o.uri.path;
    final detail = RegExp(r'^/api/v2/subscribers/(\d+)$').firstMatch(path);
    if (o.method == 'GET' && detail != null) {
      return _json(200, {
        'success': true,
        'data': {'idx': detail.group(1), 'username': 'ali.k'}
      }, headers: {
        ...h,
        'x-company-ref': [_refOf(key, detail.group(1)!)]
      });
    }
    if (o.method == 'GET' && path == '/api/v2/subscribers/1520/extension-options') {
      return _json(200, {
        'success': true,
        'data': {
          'current_profile_id': 4,
          'current_profile_name': 'Plus',
          'manager_balance': 100000,
          'reward_points_balance': 23,
          'packages': [
            {'id': 61, 'name': '1Day', 'price': 0, 'reward_points_required': 1, 'duration': 'يوم'},
          ],
        },
      }, headers: {
        ...h,
        'x-company-ref': [_quoteOf(key, '1520')]
      });
    }
    final aw = RegExp(r'^/api/v2/(auto-activate|auto-extend)/(\d+)(?:/(skip|stop))?$').firstMatch(path);
    if (aw != null && o.method != 'GET') {
      final idx = aw.group(2)!;
      final ref = o.headers['x-company-ref'];
      if (ref != _refOf(key, idx)) {
        return _json(409, {'success': false, 'code': ref == null ? 'COMPANY_REF_REQUIRED' : 'COMPANY_REF_MISMATCH', 'message': 'لم يُنفَّذ شيء'},
            headers: h);
      }
      final aa = aw.group(1) == 'auto-activate';
      if (routedWrites != true) {
        return _json(409, {'success': false, 'code': aa ? 'AA_ROUTED_OFF' : 'AX_ROUTED_OFF', 'message': 'لم يُحفظ شيء'}, headers: h);
      }
      final tail = aw.group(3);
      if (o.method == 'DELETE') return _json(200, {'success': true, 'deleted': true}, headers: h);
      if (aa && tail == 'skip') {
        return _json(200, {'success': true, 'rule': _aaRule(skipped: (o.data as Map)['skip'] == true)}, headers: h);
      }
      if (!aa && tail == 'stop') return _json(200, {'success': true, 'stopped': true, 'rule': _axRule(enabled: false)}, headers: h);
      return _json(200, {'success': true, 'rule': aa ? _aaRule() : _axRule()}, headers: h);
    }
    if (o.method == 'GET' && path == '/api/v2/auto-activate') {
      return _json(
          200,
          {
            'success': true,
            'enabled': true,
            'supported': true,
            'notifyDaysMax': 30,
            if (routedWrites != null) 'routed_writes': routedWrites,
            'rules': [if (aaHasRule) _aaRule()],
          },
          headers: h);
    }
    if (o.method == 'GET' && (path == '/api/v2/auto-activate/marks' || path == '/api/v2/auto-extend/marks')) {
      return _json(200, {'success': true, 'enabled': true, 'marks': {}}, headers: h);
    }
    if (o.method == 'GET' && path == '/api/v2/auto-extend') {
      return _json(
          200,
          {
            'success': true,
            'enabled': true,
            'supported': true,
            'defaults': {
              'hour': 23,
              'times': 3,
              'timesChoices': [1, 3, 5],
              'untilMaxDays': 30
            },
            'tonight': 1,
            if (routedWrites != null) 'routed_writes': routedWrites,
            'rules': [if (axHasRule) _axRule()],
          },
          headers: h);
    }
    if (o.method == 'GET' && path == '/api/v2/debt-cutoff/due/sub') {
      return _json(
          200,
          {
            'success': true,
            'supported': true,
            'data': {
              'sub': 'u:ali.k',
              'exempt': false,
              'mode': 'disable',
              'days': 7,
              'presets': [3, 7, 14],
              'max_days': 90,
              'remind_times': 3,
              'remind_gap_days': 3,
              'due_hour': 12,
              'today': '2026-12-17',
              'item': null,
              'can_set': true,
              'can_disable': true,
              'routed_writes': true,
            },
          },
          headers: h);
    }
    return _json(200, {'success': true}, headers: h);
  }

  @override
  void close({bool force = false}) {}
}

Subscriber _sub(String? key) => Subscriber.fromJson({
      'idx': '1520',
      'username': 'ali.k',
      'firstname': 'علي',
      'lastname': 'كريم',
      'phone': '07801112233',
      'profile_name': 'Economy',
      'profile_id': 7,
      'expiration': '2026-12-25 14:30:00',
      'remaining_days': 12,
      'online_status': 1,
      'enabled': 1,
    }).withCompany(key);

void main() {
  group('العقد: مرجع النافذة و«لا يُسقط القائمة» وإعلان الكتابة', () {
    test('الكتابات الستّ برقم المشترك ⇒ مرجع نافذته؛ غيرها (طريقةٌ أو ذيلٌ أو رقمٌ غير صالح أو قراءة) ⇒ لا', () {
      for (final (m, p) in [
        ('PUT', '/api/v2/auto-activate/1520'),
        ('DELETE', '/api/v2/auto-activate/1520'),
        ('POST', '/api/v2/auto-activate/1520/skip'),
        ('PUT', '/api/v2/auto-extend/1520'),
        ('DELETE', '/api/v2/auto-extend/1520'),
        ('POST', '/api/v2/auto-extend/1520/stop'),
        ('put', '/api/v2/auto-extend/1520/'),
      ]) {
        final r = CompanyRefs.requireOf(m, p, {'skip': true});
        expect(r?.idx, '1520', reason: '$m $p');
        expect(r?.kind, CompanyRefKind.subject, reason: '$m $p');
      }
      for (final (m, p) in [
        ('POST', '/api/v2/auto-activate/1520'),
        ('POST', '/api/v2/auto-extend/1520'),
        ('POST', '/api/v2/auto-activate/1520/stop'),
        ('POST', '/api/v2/auto-extend/1520/skip'),
        ('PUT', '/api/v2/auto-activate/1520/skip'),
        ('DELETE', '/api/v2/auto-extend/1520/stop'),
        ('GET', '/api/v2/auto-activate/1520'),
        ('PUT', '/api/v2/auto-activate/marks'),
        ('PUT', '/api/v2/auto-extend/runs'),
        ('PUT', '/api/v2/auto-activate/15x0'),
        ('PUT', '/api/v2/auto-activate/1234567890123'),
        ('POST', '/api/v2/auto-activate/1520/skip/x'),
        ('PUT', '/api/v2/auto-activates/1520'),
      ]) {
        expect(CompanyRefs.requireOf(m, p, {'skip': true}), isNull, reason: '$m $p');
      }
    });

    test('قاعدة المشترك في جدولنا لا تُسقط قائمة شركته؛ والقراءات وما ليس كتابةً لا', () {
      for (final p in [
        '/api/v2/auto-activate/1520',
        '/api/v2/auto-activate/1520/skip',
        '/api/v2/auto-extend/1520',
        '/api/v2/auto-extend/1520/stop',
      ]) {
        expect(CompanyRoute.keeps(p), isTrue, reason: p);
      }
      for (final p in [
        '/api/v2/auto-activate/marks',
        '/api/v2/auto-extend/runs',
        '/api/v2/auto-activate/1520/stop',
        '/api/v2/auto-extend/1520/skip',
        '/api/v2/auto-activate/1520/x',
        '/api/v2/auto-activate/1234567890123',
      ]) {
        expect(CompanyRoute.keeps(p), isFalse, reason: p);
      }
    });

    test('routed_writes يُقرأ كما هو (bool وحده) للقائمتين؛ الطلب العاديّ لا يحمله', () {
      expect(AaList.fromJson({'enabled': true, 'routed_writes': true}).routedWrites, isTrue);
      expect(AaList.fromJson({'enabled': true, 'routed_writes': false}).routedWrites, isFalse);
      expect(AaList.fromJson({'enabled': true}).routedWrites, isNull);
      expect(AaList.fromJson({'enabled': true, 'routed_writes': 'true'}).routedWrites, isNull);
      expect(AxList.fromJson({'enabled': true, 'routed_writes': true}).routedWrites, isTrue);
      expect(AxList.fromJson({'enabled': true, 'routed_writes': false}).routedWrites, isFalse);
      expect(AxList.fromJson({'enabled': true}).routedWrites, isNull);
      expect(AxList.fromJson({'enabled': true, 'routed_writes': 1}).routedWrites, isNull);
    });
  });

  late SimServer server;
  late _Routed srv;
  final origToken = AccountApi.tokenSource;
  setUpAll(simSetUpAll);
  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'myservices'});
    srv = _Routed(server);
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct-1';
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
    SubscribersApi.clearAllCaches();
    MergedMode.reset();
    CompanyRoute.debugReset();
    AutoActivateState.reset();
    AutoExtendState.reset();
  });
  tearDown(() {
    AccountApi.tokenSource = origToken;
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
    MergedMode.reset();
    CompanyRoute.debugReset();
    AutoActivateState.reset();
    AutoExtendState.reset();
  });

  Future<void> enterMerged(WidgetTester t) async {
    MergedMode.fetchRaw = () async => {
          'routing': true,
          'writes': true,
          'companies': [
            {'key': _kA, 'code': 'supernet', 'username': 'admin@a', 'name': 'شركة ألف', 'status': 'ok', 'admin_id': '2', 'ns': 'nA'},
            {'key': _kB, 'code': 'jt', 'username': 'admin@b', 'name': 'شركة باء', 'status': 'ok', 'admin_id': 'jt:7', 'ns': 'nB'},
            {
              'key': _kE,
              'code': 'earthlink',
              'provider': 'earthlink',
              'username': 'el@e',
              'name': 'ايرث هاء',
              'status': 'ok',
              'admin_id': 'earthlink:5',
              'ns': 'nE'
            },
            {'key': _kF, 'code': 'fiberx', 'provider': 'fiberx', 'username': 'fx@f', 'name': 'فايبر فاء', 'status': 'ok', 'admin_id': 'fiberx:9', 'ns': 'nF'},
            {'key': _kK, 'code': 'nabd', 'provider': 'kit', 'username': 'nb@k', 'name': 'نبض كاف', 'status': 'ok', 'admin_id': 'nabd:3', 'ns': 'nK'},
          ],
        };
    await t.runAsync(() => MergedMode.load(fresh: true));
    MergedMode.active.value = true;
  }

  Future<void> pumpMore(WidgetTester t, [int n = 4]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
  }

  Future<void> openDetail(WidgetTester t, String? key) async {
    await pumpSim(t, _v, home: (_) => SubscriberDetailScreen(sub: _sub(key)), settle: false);
    await pumpMore(t);
  }

  Future<void> openMore(WidgetTester t, Key tileKey) async {
    await t.tap(find.text('المزيد'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final tile = find.byKey(tileKey);
    await t.scrollUntilVisible(tile, 200, scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  List<String?> keysOf(List<RequestOptions> l) => [for (final o in l) o.headers['x-company-key'] as String?];

  group('صفحة المشترك — «التفعيل التلقائي»', () {
    testWidgets('صفّ شركة ساسٍ أخرى والكتابة الموجَّهة مطفأة: القراءة بمفتاحه وحده، والزرّ مقفلٌ بمكانه بسببها — لا ورقة ولا كتابة', (t) async {
      await enterMerged(t);
      srv.routedWrites = false;
      await openDetail(t, _kB);
      final l = srv.of('GET', '/api/v2/auto-activate');
      expect(keysOf(l), [_kB]);
      expect(l.single.queryParameters, {'idx': '1520'});
      expect(server.calls('GET', '/api/v2/auto-activate'), isEmpty, reason: 'لا قراءة للمفتوحة');
      await openMore(t, const ValueKey('sub-auto-activate'));
      await t.tap(find.byKey(const ValueKey('sub-auto-activate')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('aa-sheet')), findsNothing, reason: 'مقفلٌ بمكانه — لا ورقة');
      expect(find.textContaining(_lockText), findsWidgets, reason: 'السبب: افتحها وحدها');
      expect(srv.writes, isEmpty);
      await close(t);
    });

    testWidgets('خادمٌ لا يعلن routed_writes ⇒ مقفلٌ كذلك', (t) async {
      await enterMerged(t);
      srv.routedWrites = null;
      await openDetail(t, _kB);
      expect(keysOf(srv.of('GET', '/api/v2/auto-activate')), [_kB]);
      await openMore(t, const ValueKey('sub-auto-activate'));
      await t.tap(find.byKey(const ValueKey('sub-auto-activate')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('aa-sheet')), findsNothing);
      expect(find.textContaining(_lockText), findsWidgets);
      expect(srv.writes, isEmpty);
      await close(t);
    });

    testWidgets('موظّفٌ بلا صلاحيّة «التفعيل التلقائي»: علامات شركة الصفّ بمفتاحها ⇒ الزرّ مقفلٌ بمكانه — لا قائمة ولا كتابة', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true});
      MergedMode.fetchEmployeeRaw = () async => {
            'routing': true,
            'writes': true,
            'companies': [
              {'key': _kA, 'code': 'supernet', 'username': 'admin@a', 'name': 'شركة ألف', 'status': 'ok', 'admin_id': '2', 'ns': 'nA'},
              {'key': _kB, 'code': 'jt', 'username': 'admin@b', 'name': 'شركة باء', 'status': 'ok', 'admin_id': 'jt:7', 'ns': 'nB'},
            ],
          };
      await t.runAsync(() => MergedMode.load(fresh: true));
      MergedMode.active.value = true;
      srv.routedWrites = true;
      await openDetail(t, _kB);
      expect(keysOf(srv.of('GET', '/api/v2/auto-activate/marks')), [_kB], reason: 'علامات شركته لا المفتوحة');
      expect(server.calls('GET', '/api/v2/auto-activate/marks'), isEmpty);
      expect(srv.of('GET', '/api/v2/auto-activate'), isEmpty, reason: 'بلا صلاحيّة لا تُقرأ القواعد');
      await openMore(t, const ValueKey('sub-auto-activate'));
      expect(find.byKey(const ValueKey('sub-auto-activate')), findsOneWidget, reason: 'مقفلٌ بمكانه لا مخفيّ');
      await t.tap(find.byKey(const ValueKey('sub-auto-activate')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('aa-sheet')), findsNothing);
      expect(srv.writes, isEmpty);
      await close(t);
    });

    testWidgets('مُعلَنة: الورقة تسمّي الشركة، واقتراح الموعد منها، والحفظ بنافذة المشترك ومرجعها بمفتاح شركته — لا شيء للمفتوحة', (t) async {
      await enterMerged(t);
      srv.routedWrites = true;
      await openDetail(t, _kB);
      await openMore(t, const ValueKey('sub-auto-activate'));
      await t.tap(find.byKey(const ValueKey('sub-auto-activate')));
      await pumpMore(t, 3);
      expect(find.byKey(const ValueKey('aa-sheet')), findsOneWidget);
      expect(find.textContaining('«شركة باء»'), findsWidgets, reason: 'الورقة تسمّي شركة المشترك');
      expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/due/sub')), [_kB], reason: '«موعد التسديد» يُقترح من شركته');
      expect(server.calls('GET', '/api/v2/debt-cutoff/due/sub'), isEmpty);
      final save = find.descendant(of: find.byKey(const ValueKey('aa-save')), matching: find.text('حفظ التعديل'));
      await t.ensureVisible(save);
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(save);
      await pumpMore(t);
      expect(srv.of('GET', '/api/v2/subscribers/1520', _kB), isNotEmpty, reason: 'نافذة المشترك تُسكّ أوّلاً');
      final put = srv.of('PUT', '/api/v2/auto-activate/1520').single;
      expect([put.headers['x-company-key'], put.headers['x-company-ref']], [_kB, _refOf(_kB, '1520')]);
      expect((put.data as Map)['mode'], 'expiry');
      expect((put.data as Map)['payment'], 'non-cash', reason: 'الدين على المشترك بلفظ الخادم');
      expect(server.calls('PUT', '/api/v2/auto-activate/1520'), isEmpty, reason: 'لا كتابة للمفتوحة');
      expect(find.byKey(const ValueKey('aa-sheet')), findsNothing, reason: 'نجح الحفظ ⇒ أُغلقت');
      await close(t);
    });

    testWidgets('«ألغِ هالمرّة» والإيقاف بمرجع نافذته كذلك', (t) async {
      await enterMerged(t);
      srv.routedWrites = true;
      await openDetail(t, _kB);
      await openMore(t, const ValueKey('sub-auto-activate'));
      await t.tap(find.byKey(const ValueKey('sub-auto-activate')));
      await pumpMore(t, 3);
      final skip = find.byKey(const ValueKey('aa-skip'));
      await t.ensureVisible(skip);
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(skip);
      await pumpMore(t);
      final p = srv.of('POST', '/api/v2/auto-activate/1520/skip').single;
      expect([p.headers['x-company-key'], p.headers['x-company-ref']], [_kB, _refOf(_kB, '1520')]);
      expect(p.data, {'skip': true});
      await t.pump(const Duration(seconds: 5));
      await openMore(t, const ValueKey('sub-auto-activate'));
      await t.tap(find.byKey(const ValueKey('sub-auto-activate')));
      await pumpMore(t, 3);
      final stop = find.byKey(const ValueKey('aa-stop'));
      await t.ensureVisible(stop);
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(stop);
      await pumpMore(t);
      final d = srv.of('DELETE', '/api/v2/auto-activate/1520').single;
      expect([d.headers['x-company-key'], d.headers['x-company-ref']], [_kB, _refOf(_kB, '1520')]);
      expect(server.calls('DELETE', '/api/v2/auto-activate/1520'), isEmpty);
      expect(server.calls('POST', '/api/v2/auto-activate/1520/skip'), isEmpty);
      await close(t);
    });

    testWidgets('صفّ ايرث لنك (١٧ ديسمبر — «لكل الشركات»): القراءة بمفتاحه وحده والزرّ بمكانه — والتخطّي بنافذته ومرجعها', (t) async {
      await enterMerged(t);
      srv.routedWrites = true;
      await openDetail(t, _kE);
      final l = srv.of('GET', '/api/v2/auto-activate');
      expect(keysOf(l), [_kE]);
      expect(l.single.queryParameters, {'idx': '1520'});
      expect(server.calls('GET', '/api/v2/auto-activate'), isEmpty, reason: 'لا قراءة للمفتوحة');
      await openMore(t, const ValueKey('sub-auto-activate'));
      expect(find.byKey(const ValueKey('sub-auto-activate')), findsOneWidget);
      await close(t);
    });

    testWidgets('المُضافة وفايبر اكس: لا سؤال ولا زرّ (الخادم للساس وايرث لنك)', (t) async {
      await enterMerged(t);
      srv.routedWrites = true;
      for (final k in [_kK, _kF]) {
        await openDetail(t, k);
        expect(srv.of('GET', '/api/v2/auto-activate'), isEmpty, reason: k);
        expect(srv.of('GET', '/api/v2/auto-activate/marks'), isEmpty, reason: k);
        expect(server.calls('GET', '/api/v2/auto-activate'), isEmpty, reason: k);
        expect(find.byKey(const ValueKey('sub-auto-activate')), findsNothing);
        await close(t);
      }
    });

    testWidgets('الوضع العاديّ كما كان: القراءة والحفظ للجلسة بلا مفتاح', (t) async {
      server.reply('GET', '/api/v2/auto-activate', 200, {
        'success': true,
        'enabled': true,
        'supported': true,
        'notifyDaysMax': 30,
        'rules': [_aaRule()],
      });
      server.reply('PUT', '/api/v2/auto-activate/1520', 200, {'success': true, 'rule': _aaRule()});
      server.reply('GET', '/api/v2/debt-cutoff/due/sub', 200, {'success': true, 'supported': false});
      await openDetail(t, null);
      final l = server.calls('GET', '/api/v2/auto-activate');
      expect(l, hasLength(1));
      expect(l.single.headers['x-company-key'], isNull);
      await openMore(t, const ValueKey('sub-auto-activate'));
      await t.tap(find.byKey(const ValueKey('sub-auto-activate')));
      await pumpMore(t, 3);
      final save = find.descendant(of: find.byKey(const ValueKey('aa-save')), matching: find.text('حفظ التعديل'));
      await t.ensureVisible(save);
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(save);
      await pumpMore(t);
      final put = server.calls('PUT', '/api/v2/auto-activate/1520').single;
      expect(put.headers['x-company-key'], isNull);
      expect(put.headers['x-company-ref'], isNull);
      expect(srv.requests, isEmpty, reason: 'لا طلب موجَّه');
      await close(t);
    });
  });

  group('نافذة التمديد — «التمديد التلقائي»', () {
    Future<void> openExtend(WidgetTester t, String key) async {
      await pumpSim(t, _v,
          home: (_) => Scaffold(
                body: Builder(
                  builder: (c) => Center(child: TextButton(onPressed: () => showExtendSheet(c, _sub(key)), child: const Text('open'))),
                ),
              ),
          settle: false);
      await t.pump(const Duration(milliseconds: 500));
      await t.tap(find.text('open'));
      await pumpMore(t, 6);
    }

    testWidgets('ساسٌ أخرى ومُعلَنة: القسم بشركته، والتشغيل بنافذة المشترك ومرجعها — لا شيء للمفتوحة', (t) async {
      await enterMerged(t);
      srv.routedWrites = true;
      srv.axHasRule = false;
      await openExtend(t, _kB);
      final l = srv.of('GET', '/api/v2/auto-extend');
      expect(keysOf(l), [_kB]);
      expect(l.single.queryParameters, {'idx': '1520'});
      expect(server.calls('GET', '/api/v2/auto-extend'), isEmpty);
      final sw = find.byKey(const ValueKey('ax-switch'));
      expect(sw, findsOneWidget);
      await t.runAsync(() => Scrollable.ensureVisible(t.element(sw), alignment: 0.5));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.descendant(of: sw, matching: find.byType(Switch)).first);
      await pumpMore(t);
      expect(srv.of('GET', '/api/v2/subscribers/1520', _kB), isNotEmpty, reason: 'نافذة المشترك تُسكّ أوّلاً');
      final put = srv.of('PUT', '/api/v2/auto-extend/1520').single;
      expect([put.headers['x-company-key'], put.headers['x-company-ref']], [_kB, _refOf(_kB, '1520')]);
      expect((put.data as Map)['hour'], 23);
      expect('${(put.data as Map)['profileId']}', '61');
      expect(server.calls('PUT', '/api/v2/auto-extend/1520'), isEmpty);
      await t.pump(const Duration(seconds: 6));
      // يعمل الآن ⇒ الإطفاء يوقفه بمرجع نافذته كذلك
      await t.runAsync(() => Scrollable.ensureVisible(t.element(sw), alignment: 0.5));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.descendant(of: sw, matching: find.byType(Switch)).first);
      await pumpMore(t);
      final stop = srv.of('POST', '/api/v2/auto-extend/1520/stop').single;
      expect([stop.headers['x-company-key'], stop.headers['x-company-ref']], [_kB, _refOf(_kB, '1520')]);
      expect(server.calls('POST', '/api/v2/auto-extend/1520/stop'), isEmpty);
      await t.pump(const Duration(seconds: 6));
      await close(t);
    });

    testWidgets('الكتابة الموجَّهة غير مُعلَنة (أو لا يعلنها) ⇒ لا قسم ولا كتابة', (t) async {
      await enterMerged(t);
      for (final flag in <bool?>[false, null]) {
        srv.routedWrites = flag;
        await openExtend(t, _kB);
        expect(keysOf(srv.of('GET', '/api/v2/auto-extend')).last, _kB);
        if (flag == false) expect(find.byKey(const ValueKey('auto-extend')), findsNothing, reason: '$flag');
        await close(t);
      }
      expect(srv.writes, isEmpty);
    });

    testWidgets('ايرث لنك: القراءة بشركته؛ المُضافة: لا سؤال', (t) async {
      await enterMerged(t);
      srv.routedWrites = true;
      await openExtend(t, _kE);
      expect(keysOf(srv.of('GET', '/api/v2/auto-extend')), [_kE]);
      await close(t);
      srv.requests.clear();
      await openExtend(t, _kK);
      expect(srv.of('GET', '/api/v2/auto-extend'), isEmpty);
      expect(server.calls('GET', '/api/v2/auto-extend'), isEmpty);
      expect(find.byKey(const ValueKey('auto-extend')), findsNothing);
      await close(t);
    });
  });

  group('القسمان في «قوائم أخرى» لشركة الشريط', () {
    Future<void> openAa(WidgetTester t, String key) async {
      MergedMode.focus.value = key;
      await pumpSim(t, _v, home: (_) => AutoActivateScreen.mergedPage(), settle: false);
      await pumpMore(t, 6);
    }

    Future<void> openAx(WidgetTester t, String key) async {
      MergedMode.focus.value = key;
      await pumpSim(t, _v, home: (_) => AutoExtendScreen.mergedPage(), settle: false);
      await pumpMore(t, 6);
    }

    testWidgets('«التفعيل التلقائي»: قواعد الشركة المختارة بمفتاحها وحده، ولا تُكتب في حالة المفتوحة العامّة', (t) async {
      await enterMerged(t);
      srv.routedWrites = true;
      await openAa(t, _kB);
      expect(keysOf(srv.of('GET', '/api/v2/auto-activate')), [_kB]);
      expect(server.calls('GET', '/api/v2/auto-activate'), isEmpty);
      expect(find.byKey(const ValueKey('aa-row-1520')), findsOneWidget);
      expect(AutoActivateState.gate.value, isNull, reason: 'قواعد شركةٍ أخرى لا تُكتب في حالة المفتوحة');
      await close(t);
    });

    testWidgets('«التفعيل التلقائي» والكتابة غير مُعلَنة: الصفّ مقفلٌ بمكانه بسببها — لا ورقة ولا طلب', (t) async {
      await enterMerged(t);
      for (final flag in <bool?>[false, null]) {
        srv.routedWrites = flag;
        await openAa(t, _kB);
        await t.tap(find.byKey(const ValueKey('aa-row-1520')));
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
        expect(find.byKey(const ValueKey('aa-sheet')), findsNothing, reason: '$flag');
        expect(find.textContaining(_lockText), findsWidgets, reason: '$flag');
        await close(t);
      }
      expect(srv.writes, isEmpty);
    });

    testWidgets('«التفعيل التلقائي» مُعلَنة: الورقة تسمّي الشركة، والإيقاف بنافذة المشترك ومرجعها، ثمّ تُقرأ من شركته', (t) async {
      await enterMerged(t);
      srv.routedWrites = true;
      await openAa(t, _kB);
      await t.tap(find.byKey(const ValueKey('aa-row-1520')));
      await pumpMore(t, 3);
      expect(find.byKey(const ValueKey('aa-sheet')), findsOneWidget);
      expect(find.textContaining('«شركة باء»'), findsWidgets);
      expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/due/sub')), [_kB], reason: 'اقتراح الموعد من شركة القسم');
      final stop = find.byKey(const ValueKey('aa-stop'));
      await t.ensureVisible(stop);
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(stop);
      await pumpMore(t);
      final d = srv.of('DELETE', '/api/v2/auto-activate/1520').single;
      expect([d.headers['x-company-key'], d.headers['x-company-ref']], [_kB, _refOf(_kB, '1520')]);
      expect(srv.of('GET', '/api/v2/subscribers/1520', _kB), isNotEmpty);
      expect(server.calls('DELETE', '/api/v2/auto-activate/1520'), isEmpty);
      expect(keysOf(srv.of('GET', '/api/v2/auto-activate')), [_kB, _kB], reason: 'تُعاد قراءتها من شركتها');
      await close(t);
    });

    testWidgets('«التفعيل التلقائي»: ايرث لنك يخدمه (١٧ ديسمبر) — قواعدها بمفتاحها؛ والمُضافة ⇒ «غير متاح» بلا طلب', (t) async {
      await enterMerged(t);
      srv.routedWrites = true;
      await openAa(t, _kE);
      expect(keysOf(srv.of('GET', '/api/v2/auto-activate')), [_kE]);
      expect(find.byKey(const ValueKey('merged-not-served-$_kE')), findsNothing);
      expect(find.byKey(const ValueKey('aa-row-1520')), findsOneWidget);
      await close(t);
      srv.requests.clear();
      for (final k in [_kK]) {
        await openAa(t, k);
        expect(find.byKey(ValueKey('merged-not-served-$k')), findsOneWidget, reason: k);
        expect(find.textContaining('للساس وايرث لنك'), findsWidgets, reason: k);
        await close(t);
      }
      expect(srv.of('GET', '/api/v2/auto-activate'), isEmpty);
      expect(server.calls('GET', '/api/v2/auto-activate'), isEmpty);
    });

    testWidgets('«التمديد التلقائي»: قواعد الشركة بمفتاحها؛ غير مُعلَنة ⇒ «إيقاف» مقفلٌ بسببها؛ مُعلَنة ⇒ بنافذة المشترك ومرجعها', (t) async {
      await enterMerged(t);
      srv.routedWrites = false;
      await openAx(t, _kB);
      expect(keysOf(srv.of('GET', '/api/v2/auto-extend')), [_kB]);
      expect(server.calls('GET', '/api/v2/auto-extend'), isEmpty);
      expect(AutoExtendState.gate.value, isNull, reason: 'قواعد شركةٍ أخرى لا تُكتب في حالة المفتوحة');
      await t.tap(find.byKey(const ValueKey('ax-toggle-1520')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.textContaining(_lockText), findsWidgets);
      expect(srv.writes, isEmpty);
      await close(t);

      srv.routedWrites = true;
      await openAx(t, _kB);
      await t.tap(find.byKey(const ValueKey('ax-toggle-1520')));
      await pumpMore(t);
      final s = srv.of('POST', '/api/v2/auto-extend/1520/stop').single;
      expect([s.headers['x-company-key'], s.headers['x-company-ref']], [_kB, _refOf(_kB, '1520')]);
      expect(server.calls('POST', '/api/v2/auto-extend/1520/stop'), isEmpty);
      await close(t);
    });

    testWidgets('«التمديد التلقائي»: ايرث لنك تخدمه (قراءةٌ بمفتاحها)، والمُضافة «غير متاح» بلا طلب', (t) async {
      await enterMerged(t);
      srv.routedWrites = true;
      await openAx(t, _kE);
      expect(keysOf(srv.of('GET', '/api/v2/auto-extend')), [_kE]);
      await close(t);
      srv.requests.clear();
      await openAx(t, _kK);
      expect(find.byKey(const ValueKey('merged-not-served-$_kK')), findsOneWidget);
      expect(find.textContaining('للساس وايرث لنك'), findsWidgets);
      expect(srv.of('GET', '/api/v2/auto-extend'), isEmpty);
      expect(server.calls('GET', '/api/v2/auto-extend'), isEmpty);
      await close(t);
    });
  });
}
