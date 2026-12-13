import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/disable_schedule/disable_schedules_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «تحديث الاتصال المجدول» و«التعطيل المجدول» في «كل الشركات» (١٣ ديسمبر — المالك: «وهاي المزيات هم لازم تشتغل بوضع الشركتين كون ما
/// تقيدها بوضع شركه وحده»؛ الخادم 5ea07e6c):
///   • مرجع النافذة: الحفظ والإيقاف و«جرّب الآن»/«شغّله الآن» تطلبه (كجدول الخادم)، والقراءات لا.
///   • صفحة مشترك شركة ساسٍ أخرى: قراءتا الميزتين بمفتاح شركته، و«تحديث الاتصال» يحفظ بنافذته (GET المشترك ثمّ PUT بمرجعه) و«جرّب الآن»
///     ونتيجته بشركته — لا شيء للمفتوحة. مشترك ايرث لنك: «التعطيل» بشركته و«تحديث الاتصال» لا يُسأل (لا تخدمه)؛ فايبر اكس: لا هذا ولا ذاك.
///   • شاشة «التعطيل المجدول» قسمٌ موجَّه: جداول الشركة المختارة بمفتاحها، و«إيقاف» صفٍّ منها بنافذة مشتركه في شركته.
const _v = SimVariant(390, dark: false);
const _kA = 'c0000000000aa'; // المفتوحة (ساس)
const _kB = 'c0000000000bb'; // ساسٌ أخرى
const _kE = 'c0000000000ee'; // ايرث لنك
const _kF = 'c0000000000ff'; // فايبر اكس

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) => ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

String _refOf(String key, String idx) => 'r_${key.substring(1)}x${idx.padLeft(9, '0')}';

Map<String, dynamic> _dsItem({String idx = '1520', bool live = true}) => {
      'idx': idx,
      'username': 'ali.k',
      'name': 'علي كريم',
      'status': live ? 'active' : 'stopped',
      'phase': 'idle',
      'kind': 'daily',
      'from': '23:00',
      'to': '07:00',
      'days': [0, 1, 2, 3, 4, 5, 6],
      'summary': 'يومياً من 11:00 مساءً إلى 7:00 صباحاً',
      'disabled_now': false,
      'owned': false,
    };

/// خادم الطلبات الموجَّهة: يصدي المفتاح، يسكّ مرجع النافذة على GET المشترك، ويرفض كتابة الميزتين بلا مرجعها الصحيح كما يرفضها الخادم.
class _Routed implements HttpClientAdapter {
  _Routed(this.inner);
  final HttpClientAdapter inner;
  final requests = <RequestOptions>[];

  List<RequestOptions> of(String method, String path, [String? key]) => [
        for (final o in requests)
          if (o.method == method && o.uri.path == path && (key == null || o.headers['x-company-key'] == key)) o,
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
    final w = RegExp(r'^/api/v2/(conn-refresh|disable-schedules)/(\d+)(?:/(run|resume))?$').firstMatch(path);
    if (w != null && o.method != 'GET') {
      final ref = o.headers['x-company-ref'];
      if (ref != _refOf(key, w.group(2)!)) {
        return _json(409, {'success': false, 'code': ref == null ? 'COMPANY_REF_REQUIRED' : 'COMPANY_REF_MISMATCH', 'message': 'لم يُنفَّذ شيء'}, headers: h);
      }
      if (w.group(1) == 'conn-refresh') {
        if (w.group(3) == 'run') return _json(200, {'success': true, 'run_id': '91'}, headers: h);
        if (o.method == 'DELETE') return _json(200, {'success': true, 'deleted': true}, headers: h);
        final b = Map<String, dynamic>.from(o.data as Map);
        return _json(
            200,
            {
              'success': true,
              'rule': {'idx': w.group(2), 'time': b['time'], 'every_days': b['every_days'], 'enabled': true, 'action': b['action'] ?? 'session'}
            },
            headers: h);
      }
      return _json(
          200,
          {
            'success': true,
            'data': {
              'item': _dsItem(live: o.method != 'DELETE'),
              'result': o.method == 'DELETE' ? 'stopped' : 'enabled',
            }
          },
          headers: h);
    }
    if (o.method == 'GET' && path == '/api/v2/conn-refresh') {
      return _json(
          200,
          {
            'success': true,
            'enabled': true,
            'supported': true,
            'rules': [],
            'runs': [],
            'running': false,
            'reboot': {'on': true, 'allowed': true, 'available': true},
          },
          headers: h);
    }
    if (o.method == 'GET' && path == '/api/v2/conn-refresh/runs/91') {
      return _json(
          200,
          {
            'success': true,
            'run': {'id': '91', 'idx': '1520', 'kind': 'manual', 'outcome': 'done', 'back_s': 105, 'action': 'reboot'}
          },
          headers: h);
    }
    if (o.method == 'GET' && path == '/api/v2/disable-schedules') {
      return _json(
          200,
          {
            'success': true,
            'data': {
              'available': true,
              'supported': true,
              'reason': null,
              'items': [_dsItem()]
            }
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
      'notes': '0',
    }).withCompany(key);

void main() {
  group('مرجع النافذة لكتابات الميزتين (كجدول الخادم)', () {
    test('الحفظ والإيقاف و«جرّب الآن»/«شغّله الآن» تطلبه؛ القراءات وما يشبهها لا', () {
      for (final (m, p) in [
        ('PUT', '/api/v2/conn-refresh/1520'),
        ('DELETE', '/api/v2/conn-refresh/1520'),
        ('POST', '/api/v2/conn-refresh/1520/run'),
        ('PUT', '/api/v2/disable-schedules/1520'),
        ('DELETE', '/api/v2/disable-schedules/1520'),
        ('POST', '/api/v2/disable-schedules/1520/resume'),
        ('PUT', '/api/v2/conn-refresh/1520/'),
      ]) {
        final r = CompanyRefs.requireOf(m, p);
        expect(r?.idx, '1520', reason: '$m $p');
        expect(r?.kind, CompanyRefKind.subject, reason: '$m $p');
      }
      for (final (m, p) in [
        ('GET', '/api/v2/conn-refresh'),
        ('GET', '/api/v2/conn-refresh/runs/91'),
        ('GET', '/api/v2/disable-schedules'),
        ('POST', '/api/v2/conn-refresh/1520'),
        ('POST', '/api/v2/conn-refresh/1520/resume'),
        ('POST', '/api/v2/disable-schedules/1520/run'),
        ('PUT', '/api/v2/conn-refresh/abc'),
        ('PUT', '/api/v2/conn-refresh/status'),
        ('PUT', '/api/v2/disable-schedules'),
        ('DELETE', '/api/v2/conn-refresh/1520/run'),
      ]) {
        expect(CompanyRefs.requireOf(m, p), isNull, reason: '$m $p');
      }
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
  });
  tearDown(() {
    AccountApi.tokenSource = origToken;
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
    MergedMode.reset();
    CompanyRoute.debugReset();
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
          ],
        };
    await t.runAsync(() => MergedMode.load(fresh: true));
    MergedMode.active.value = true;
  }

  Future<void> openDetail(WidgetTester t, String key) async {
    await pumpSim(t, _v, home: (_) => SubscriberDetailScreen(sub: _sub(key)), settle: false);
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  }

  testWidgets('مشترك شركة ساسٍ أخرى: القراءتان بمفتاحه، والحفظ بنافذته ومرجعها، و«جرّب الآن» ونتيجته بشركته — لا شيء للمفتوحة', (t) async {
    await enterMerged(t);
    await openDetail(t, _kB);
    final crGet = srv.of('GET', '/api/v2/conn-refresh');
    expect(crGet.map((o) => o.headers['x-company-key']), [_kB]);
    expect(crGet.single.queryParameters, {'idx': '1520', 'username': 'ali.k'});
    expect(srv.of('GET', '/api/v2/disable-schedules').map((o) => o.headers['x-company-key']), [_kB]);
    expect(server.calls('GET', '/api/v2/conn-refresh'), isEmpty, reason: 'لا قراءة للمفتوحة');
    expect(server.calls('GET', '/api/v2/disable-schedules'), isEmpty);

    // الورقة ⇒ «إعادة تشغيل الجهاز» ⇒ الحفظ: نافذة المشترك أوّلاً ثمّ PUT بمرجعها وبمفتاح شركته
    await t.tap(find.text('المزيد'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final tile = find.byKey(const ValueKey('sub-conn-refresh'));
    await t.scrollUntilVisible(tile, 200, scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(tile);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('«شركة باء»'), findsOneWidget, reason: 'الورقة تسمّي شركة المشترك');
    await t.tap(find.byKey(const ValueKey('cr-act-reboot')));
    await t.pump();
    await t.tap(find.descendant(of: find.byKey(const ValueKey('cr-save')), matching: find.text('تشغيل الجدول')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(srv.of('GET', '/api/v2/subscribers/1520', _kB), hasLength(1), reason: 'نافذة المشترك تُسكّ أوّلاً');
    final put = srv.of('PUT', '/api/v2/conn-refresh/1520').single;
    expect(put.headers['x-company-key'], _kB);
    expect(put.headers['x-company-ref'], _refOf(_kB, '1520'));
    expect(put.data, {'time': '05:00', 'every_days': 1, 'enabled': true, 'action': 'reboot'});
    expect(server.calls('PUT', '/api/v2/conn-refresh/1520'), isEmpty, reason: 'لا كتابة للمفتوحة');
    expect(find.byKey(const ValueKey('cr-sheet')), findsNothing, reason: 'نجح الحفظ ⇒ أُغلقت');
    await close(t);
  });

  testWidgets('«جرّب الآن» لمشترك شركةٍ أخرى: POST بمرجع نافذته، ونتيجته تُقرأ بشركته', (t) async {
    await enterMerged(t);
    await openDetail(t, _kB);
    await t.tap(find.text('المزيد'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final tile = find.byKey(const ValueKey('sub-conn-refresh'));
    await t.scrollUntilVisible(tile, 200, scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(tile);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byKey(const ValueKey('cr-act-reboot')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('cr-try')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const ValueKey('cr-try-confirm')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final run = srv.of('POST', '/api/v2/conn-refresh/1520/run').single;
    expect([
      run.headers['x-company-key'],
      run.headers['x-company-ref'],
      run.data
    ], [
      _kB,
      _refOf(_kB, '1520'),
      {'action': 'reboot'}
    ]);
    await t.pump(const Duration(seconds: 3));
    await t.pump(const Duration(milliseconds: 300));
    expect(srv.of('GET', '/api/v2/conn-refresh/runs/91').map((o) => o.headers['x-company-key']), [_kB]);
    expect(find.descendant(of: find.byKey(const ValueKey('cr-trial')), matching: find.textContaining('أُعيد تشغيل جهازه ورجع متّصلاً')), findsOneWidget);
    expect(server.calls('POST', '/api/v2/conn-refresh/1520/run'), isEmpty);
    await close(t);
  });

  testWidgets('مشترك ايرث لنك: «التعطيل المجدول» بشركته و«تحديث الاتصال» لا يُسأل؛ فايبر اكس: لا هذا ولا ذاك', (t) async {
    await enterMerged(t);
    await openDetail(t, _kE);
    expect(srv.of('GET', '/api/v2/conn-refresh'), isEmpty, reason: 'ايرث لنك لا تخدمه — الخادم لا يوجّهه');
    expect(srv.of('GET', '/api/v2/disable-schedules').map((o) => o.headers['x-company-key']), [_kE]);
    await close(t);

    srv.requests.clear();
    await openDetail(t, _kF);
    expect(srv.of('GET', '/api/v2/conn-refresh'), isEmpty);
    expect(srv.of('GET', '/api/v2/disable-schedules'), isEmpty, reason: 'فايبر اكس لا تعطي الإيقاف');
    expect(server.calls('GET', '/api/v2/conn-refresh'), isEmpty);
    expect(server.calls('GET', '/api/v2/disable-schedules'), isEmpty);
    await close(t);
  });

  testWidgets('شاشة «التعطيل المجدول» قسمٌ موجَّه: جداول الشركة المختارة بمفتاحها، و«إيقاف» صفٍّ بنافذة مشتركه في شركته', (t) async {
    await enterMerged(t);
    MergedMode.focus.value = _kB;
    await pumpSim(t, _v, home: (_) => DisableSchedulesScreen.mergedPage(), settle: false);
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
    expect(srv.of('GET', '/api/v2/disable-schedules').map((o) => o.headers['x-company-key']), [_kB]);
    expect(server.calls('GET', '/api/v2/disable-schedules'), isEmpty);
    final row = find.byKey(const ValueKey('ds-row-1520'));
    expect(row, findsOneWidget);
    await t.tap(row);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('ds-sheet')), findsOneWidget);
    expect(find.textContaining('«شركة باء»'), findsOneWidget, reason: 'الورقة تسمّي شركة القسم');
    await t.tap(find.byKey(const ValueKey('ds-stop')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.byKey(const ValueKey('ds-stop-confirm')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    final del = srv.of('DELETE', '/api/v2/disable-schedules/1520');
    expect(del, hasLength(1), reason: 'الإيقاف موجَّهٌ لشركة القسم');
    expect([del.single.headers['x-company-key'], del.single.headers['x-company-ref']], [_kB, _refOf(_kB, '1520')]);
    expect(server.calls('DELETE', '/api/v2/disable-schedules/1520'), isEmpty, reason: 'لا شيء للمفتوحة');
    await close(t);
  });
}
