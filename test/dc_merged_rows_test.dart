import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/api/debt_cutoff_api.dart';
import 'package:rad_mysvcs/api/debt_due_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/dc_timer_pill.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «إيقاف المدينين» في «كل الشركات» (١٧ ديسمبر — المالك: «اكو هواي ميزات ما مفتوحة بالشركتين… روح تشيك يا ميزات عندنا متوقفة حتى
/// تعممها»؛ الخادم dc_routed + companyRoutingAllow dc-*):
///   • مرجع النافذة: كتابات المشترك الستّ (POST بـidx الجسم) تطلبه كجدول الخادم (bodySubject idxUser)، والقراءات وما برقم الموعد لا.
///   • «لا يُسقط قائمة الشركة»: الاستثناء والتأجيل و«إيقاف بتاريخ» و«موعد التسديد» (جداولنا)؛ الإيقاف والتشغيل يُسقطانها.
///   • صفحة مشترك شركة ساسٍ أخرى: قراءتا «لا يُوقَف» و«إيقاف بتاريخ» بمفتاح شركته — لا شيء للمفتوحة؛ وكتابتها الموجَّهة مطفأة
///     (routed_writes ليس true) ⇒ الزرّان مقفلان بمكانهما بسببه؛ ومفتوحة ⇒ الحفظ والإلغاء بنافذة المشترك ومرجعها في شركته.
///   • مشترك ايرث لنك: «إيقاف بتاريخ» بشركته و«لا يُوقَف» لا يُسأل (ممرّها لا يمرّر حاله)؛ فايبر اكس: لا هذا ولا ذاك.
///   • «موعد التسديد» بنافذة التجديد: قراءته بشركة الصفّ، وضبطه بعد التفعيل بنافذته ومرجعها؛ كتابته الموجَّهة مطفأة ⇒ لا قسم.
const _v = SimVariant(390, dark: false);
const _kA = 'c0000000000aa'; // المفتوحة (ساس)
const _kB = 'c0000000000bb'; // ساسٌ أخرى
const _kE = 'c0000000000ee'; // ايرث لنك
const _kF = 'c0000000000ff'; // فايبر اكس
const _lockText = 'من صفحتها الآن';

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) => ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

String _refOf(String key, String idx) => 'r_${key.substring(1)}x${idx.padLeft(9, '0')}';

/// مرجع عرض التفعيل (activation-data ⇒ activate) — بصيغة مراجع الخادم نفسها (r_ + ٢٢).
String _quoteOf(String key, String idx) => 'r_${key.substring(1)}q${idx.padLeft(9, '0')}';

// ٢٠ ديسمبر: كان 2026-12-20 07:00 UTC ثابتاً ⇒ بعد العاشرة بتوقيت بغداد من ذلك اليوم صار الموعد ماضياً فرفض الحفظ («اختر موعداً بعد
// الوقت الحاليّ») وسقط الطقم. الآن غداً العاشرة بتوقيت بغداد من يوم الفحص — مستقبلٌ دائماً.
final _runAt = () {
  final b = DateTime.now().toUtc().add(const Duration(hours: 3));
  return DateTime.utc(b.year, b.month, b.day + 1, 7).millisecondsSinceEpoch;
}();

Map<String, dynamic> _manualItem() => {'id': 12, 'idx': '1520', 'username': 'ali.k', 'run_at': _runAt, 'status': 'pending', 'warn': true};

/// خادم الطلبات الموجَّهة: يصدي المفتاح، يسكّ مرجع النافذة على GET المشترك، ويرفض كتابات المشترك بلا مرجعها الصحيح كما يرفضها الخادم
/// (companyRouting: bodySubject idxUser). [routedWrites] = ما يعلنه الخادم لقراءات الميزة (dc_routed للصفحة)؛ null = لا يعلنه (خادمٌ أقدم).
class _Routed implements HttpClientAdapter {
  _Routed(this.inner);
  final HttpClientAdapter inner;
  final requests = <RequestOptions>[];
  final order = <String>[];
  bool? routedWrites = false;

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
    if (o.method == 'GET' && path == '/api/v2/debt-cutoff/exempt/sub') {
      return _json(
          200,
          {
            'success': true,
            'data': {'sub': 'u:ali.k', 'exempt': false, 'enabled': true, if (routedWrites != null) 'routed_writes': routedWrites}
          },
          headers: h);
    }
    if (o.method == 'GET' && path == '/api/v2/debt-cutoff/manual/sub') {
      return _json(200, {'success': true, 'supported': true, 'item': _manualItem(), if (routedWrites != null) 'routed_writes': routedWrites}, headers: h);
    }
    if (o.method == 'POST' && RegExp(r'^/api/v2/debt-cutoff/(exempt|manual)$').hasMatch(path)) {
      final b = Map<String, dynamic>.from(o.data as Map);
      final ref = o.headers['x-company-ref'];
      if (ref != _refOf(key, '${b['idx']}')) {
        return _json(409, {'success': false, 'code': ref == null ? 'COMPANY_REF_REQUIRED' : 'COMPANY_REF_MISMATCH', 'message': 'لم يُنفَّذ شيء'}, headers: h);
      }
      if (path.endsWith('/exempt')) {
        return _json(
            200,
            {
              'success': true,
              'data': {'exempt': true, 'until': null}
            },
            headers: h);
      }
      return _json(
          200,
          {
            'success': true,
            'item': {..._manualItem(), 'run_at': b['run_at']}
          },
          headers: h);
    }
    if (o.method == 'GET' && path == '/api/v2/subscribers/1520/activation-data') {
      return _json(200, {
        'success': true,
        'data': {
          'user_price': 46000,
          'price_after_discount': 46000,
          'profile_name': 'Economy',
          'profile_id': 7,
          'profile_duration': '30',
          'current_balance': 0,
          'manager_balance': 0,
        },
      }, headers: {
        ...h,
        'x-company-ref': [_quoteOf(key, '1520')]
      });
    }
    if (o.method == 'POST' && path == '/api/v2/subscribers/1520/activate') {
      if (o.headers['x-company-ref'] != _quoteOf(key, '1520')) {
        return _json(409, {'success': false, 'code': 'COMPANY_REF_REQUIRED', 'message': 'لم يُنفَّذ شيء'}, headers: h);
      }
      order.add('activate');
      return _json(
          200,
          {
            'success': true,
            'data': {
              'new_balance': -46000,
              'updated': {'expiration': '2027-01-14 10:00:00', 'remaining_days': 30},
            },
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
              'today': '2026-12-14',
              'item': null,
              'can_set': true,
              'can_disable': true,
              if (routedWrites != null) 'routed_writes': routedWrites,
            },
          },
          headers: h);
    }
    if (o.method == 'POST' && path == '/api/v2/debt-cutoff/due') {
      final b = Map<String, dynamic>.from(o.data as Map);
      if (o.headers['x-company-ref'] != _refOf(key, '${b['idx']}')) {
        return _json(409, {'success': false, 'code': 'COMPANY_REF_REQUIRED', 'message': 'لم يُنفَّذ شيء'}, headers: h);
      }
      order.add('due');
      return _json(
          200,
          {
            'success': true,
            'item': {..._manualItem(), 'id': 9, 'source': 'due', 'mode': b['mode'], 'warn': b['mode'] == 'disable'},
            'marked': true,
          },
          headers: h);
    }
    if (o.method == 'DELETE' && path == '/api/v2/debt-cutoff/manual/12') {
      return _json(200, {'success': true}, headers: h);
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
      'notes': '-25000', // مدينٌ: شارة الموعد بسطر أيّام الدين وزرّ «إيقاف بتاريخ»
    }).withCompany(key);

void main() {
  group('مرجع النافذة لكتابات «إيقاف المدينين» (كجدول الخادم — bodySubject idxUser)', () {
    test('POST الستّة بـidx الجسم ⇒ مرجع نافذته؛ بلا idx صالح أو GET أو برقم الموعد أو غيرها ⇒ لا', () {
      for (final p in ['exempt', 'postpone', 'disable', 'enable', 'manual', 'due']) {
        final path = '/api/v2/debt-cutoff/$p';
        for (final body in [
          {'idx': '1520', 'username': 'ali.k'},
          {'idx': 1520},
          {'idx': ' 1520 ', 'subs': <String>[]},
        ]) {
          final r = CompanyRefs.requireOf('POST', path, body);
          expect(r?.idx, '1520', reason: '$path $body');
          expect(r?.kind, CompanyRefKind.subject, reason: '$path $body');
        }
        for (final body in <Object?>[
          {'username': 'ali.k'},
          {
            'subs': ['u:ali.k']
          },
          {'sub': 'u:ali.k'},
          {'idx': '15x0'},
          {'idx': ''},
          {'idx': '1234567890123'},
          null,
        ]) {
          expect(CompanyRefs.requireOf('POST', path, body), isNull, reason: '$path $body');
        }
        expect(CompanyRefs.requireOf('GET', path, {'idx': '1520'}), isNull, reason: 'GET $path');
        expect(CompanyRefs.requireOf('PUT', path, {'idx': '1520'}), isNull, reason: 'PUT $path');
      }
      for (final (m, p) in [
        ('POST', '/api/v2/debt-cutoff/mark'),
        ('POST', '/api/v2/debt-cutoff/settings'),
        ('POST', '/api/v2/debt-cutoff/rules'),
        ('POST', '/api/v2/debt-cutoff/preview'),
        ('DELETE', '/api/v2/debt-cutoff/manual/12'),
        ('POST', '/api/v2/debt-cutoff/manual/12/postpone'),
        ('GET', '/api/v2/debt-cutoff/exempt/sub'),
        ('GET', '/api/v2/debt-cutoff/manual/sub'),
        ('POST', '/api/v2/debt-cutoff/exempt/x'),
      ]) {
        expect(CompanyRefs.requireOf(m, p, {'idx': '1520', 'username': 'ali.k'}), isNull, reason: '$m $p');
      }
    });

    test('«لا يُسقط قائمة الشركة»: الاستثناء والتأجيل و«إيقاف بتاريخ» (وبرقمه) و«موعد التسديد»؛ الإيقاف والتشغيل يُسقطانها', () {
      for (final p in [
        '/api/v2/debt-cutoff/exempt',
        '/api/v2/debt-cutoff/postpone',
        '/api/v2/debt-cutoff/manual',
        '/api/v2/debt-cutoff/due',
        '/api/v2/debt-cutoff/manual/12',
        '/api/v2/debt-cutoff/manual/12/postpone',
      ]) {
        expect(CompanyRoute.keeps(p), isTrue, reason: p);
      }
      for (final p in [
        '/api/v2/debt-cutoff/disable',
        '/api/v2/debt-cutoff/enable',
        '/api/v2/debt-cutoff/mark',
        '/api/v2/debt-cutoff/manual/x',
        '/api/v2/debt-cutoff/manual/12/run',
        '/api/v2/debt-cutoff/manual/12/postpone/x',
        '/api/v2/debt-cutoff/manual/12345678901234567',
        '/api/v2/debt-cutoff/exempt/sub',
      ]) {
        expect(CompanyRoute.keeps(p), isFalse, reason: p);
      }
    });

    test('routed_writes يُقرأ لـ«لا يُوقَف» كما هو (bool وحده)، و«موعد التسديد» بكتابةٍ موجَّهة مطفأة ⇒ لا قسم', () {
      expect(DcExemptOne.fromJson({'sub': 'u:ali.k', 'enabled': true, 'routed_writes': false})!.routedWrites, isFalse);
      expect(DcExemptOne.fromJson({'sub': 'u:ali.k', 'enabled': true, 'routed_writes': true})!.routedWrites, isTrue);
      expect(DcExemptOne.fromJson({'sub': 'u:ali.k', 'enabled': true})!.routedWrites, isNull, reason: 'الطلب العاديّ لا يحمله');
      expect(DcExemptOne.fromJson({'sub': 'u:ali.k', 'routed_writes': 'false'})!.routedWrites, isNull);
      final data = {'days': 7, 'can_set': true, 'today': '2026-12-17'};
      expect(
          identical(
              DueInfo.fromBody({
                'success': true,
                'data': {...data, 'routed_writes': false}
              }),
              DueInfo.off),
          isTrue);
      final on = DueInfo.fromBody({
        'success': true,
        'data': {...data, 'routed_writes': true}
      });
      expect(on.supported, isTrue);
      expect(on.canSet, isTrue);
      expect(DueInfo.fromBody({'success': true, 'data': data}).supported, isTrue, reason: 'الوضع العاديّ كما كان');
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
    await t.pump(const Duration(seconds: 5));
  }

  List<String?> keysOf(List<RequestOptions> l) => [for (final o in l) o.headers['x-company-key'] as String?];

  testWidgets('صفّ شركة ساسٍ أخرى: القراءتان بمفتاحه — لا شيء للمفتوحة؛ والكتابة الموجَّهة مطفأة ⇒ «لا يُوقَف» و«إيقاف بتاريخ» مقفلان بسببه', (t) async {
    await enterMerged(t);
    srv.routedWrites = false;
    await openDetail(t, _kB);
    final ex = srv.of('GET', '/api/v2/debt-cutoff/exempt/sub');
    expect(keysOf(ex), [_kB]);
    expect(ex.single.queryParameters, {'idx': '1520', 'username': 'ali.k'});
    final man = srv.of('GET', '/api/v2/debt-cutoff/manual/sub');
    expect(keysOf(man), [_kB]);
    expect(man.single.queryParameters['idx'], '1520');
    expect(server.calls('GET', '/api/v2/debt-cutoff/exempt/sub'), isEmpty, reason: 'لا قراءة للمفتوحة');
    expect(server.calls('GET', '/api/v2/debt-cutoff/manual/sub'), isEmpty);

    // شارة الموعد تظهر (من شركته) ونقرتها لا تفتح الورقة وهي مقفلة
    expect(find.byType(DcmTimerPill), findsOneWidget);
    await t.tap(find.byType(DcmTimerPill));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('dcm-sheet')), findsNothing);

    await openMore(t, const ValueKey('sub-dc-exempt'));
    await t.tap(find.byKey(const ValueKey('sub-dc-exempt')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('dc-exempt-sheet')), findsNothing, reason: 'مقفلٌ بمكانه — لا ورقة');
    expect(find.textContaining(_lockText), findsWidgets, reason: 'السبب: افتحها وحدها');
    await t.pump(const Duration(seconds: 5));

    final manTile = find.byKey(const ValueKey('sub-dc-manual'));
    await t.scrollUntilVisible(manTile, 200, scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(manTile);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('dcm-sheet')), findsNothing);
    expect(find.textContaining(_lockText), findsWidgets);
    expect([
      for (final o in srv.requests)
        if (o.method != 'GET') '${o.method} ${o.uri.path}'
    ], isEmpty, reason: 'لا كتابة');
    await close(t);
  });

  testWidgets('خادمٌ لا يعلن routed_writes (أقدم من الميزة) ⇒ مقفلان كذلك — لا كتابة موجَّهة لم تُعلَن', (t) async {
    await enterMerged(t);
    srv.routedWrites = null;
    await openDetail(t, _kB);
    expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/exempt/sub')), [_kB]);
    await t.tap(find.byType(DcmTimerPill));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('dcm-sheet')), findsNothing);
    await openMore(t, const ValueKey('sub-dc-exempt'));
    await t.tap(find.byKey(const ValueKey('sub-dc-exempt')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('dc-exempt-sheet')), findsNothing);
    expect(find.textContaining(_lockText), findsWidgets);
    expect([
      for (final o in srv.requests)
        if (o.method != 'GET') '${o.method} ${o.uri.path}'
    ], isEmpty);
    await close(t);
  });

  testWidgets('والكتابة الموجَّهة مفتوحة: «لا يُوقَف» يحفظ بنافذة المشترك (GET ثمّ POST بمرجعها وبمفتاح شركته وidx الجسم) — لا شيء للمفتوحة', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    await openDetail(t, _kB);
    await openMore(t, const ValueKey('sub-dc-exempt'));
    await t.tap(find.byKey(const ValueKey('sub-dc-exempt')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('dc-exempt-sheet')), findsOneWidget);
    expect(find.textContaining('«شركة باء»'), findsOneWidget, reason: 'الورقة تسمّي شركة المشترك');
    await t.tap(find.descendant(of: find.byKey(const ValueKey('dc-exempt-save')), matching: find.text('حفظ')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(srv.of('GET', '/api/v2/subscribers/1520', _kB), hasLength(1), reason: 'نافذة المشترك تُسكّ أوّلاً');
    final post = srv.of('POST', '/api/v2/debt-cutoff/exempt').single;
    expect(post.headers['x-company-key'], _kB);
    expect(post.headers['x-company-ref'], _refOf(_kB, '1520'));
    expect((post.data as Map)['idx'], '1520');
    expect((post.data as Map)['username'], 'ali.k');
    expect((post.data as Map)['on'], true);
    expect(server.calls('POST', '/api/v2/debt-cutoff/exempt'), isEmpty, reason: 'لا كتابة للمفتوحة');
    expect(find.byKey(const ValueKey('dc-exempt-sheet')), findsNothing, reason: 'نجح الحفظ ⇒ أُغلقت');
    expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/exempt/sub')), [_kB, _kB], reason: 'يُعاد قراءته من شركته');
    await close(t);
  });

  testWidgets('«إيقاف بتاريخ» لمشترك شركةٍ أخرى: الضبط بمرجع نافذته، والإلغاء برقم موعده في شركته', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    await openDetail(t, _kB);
    await openMore(t, const ValueKey('sub-dc-manual'));
    await t.tap(find.byKey(const ValueKey('sub-dc-manual')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('dcm-sheet')), findsOneWidget);
    expect(find.textContaining('«شركة باء»'), findsOneWidget);
    await t.tap(find.descendant(of: find.byKey(const ValueKey('dcm-save')), matching: find.text('احفظ الموعد الجديد')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    final post = srv.of('POST', '/api/v2/debt-cutoff/manual').single;
    expect(post.headers['x-company-key'], _kB);
    expect(post.headers['x-company-ref'], _refOf(_kB, '1520'));
    expect((post.data as Map)['idx'], '1520');
    expect(server.calls('POST', '/api/v2/debt-cutoff/manual'), isEmpty);
    expect(server.calls('GET', '/api/v2/debt-cutoff/manual'), isEmpty, reason: 'علامات قائمة المفتوحة لا تُعاد لصفّ شركةٍ أخرى');
    expect(find.byKey(const ValueKey('dcm-sheet')), findsNothing, reason: 'نجح الضبط ⇒ أُغلقت');
    await t.pump(const Duration(seconds: 4));

    // الإلغاء: برقم الموعد في شركته (لا مرجع مشترك بالمسار — الخادم يربطه بصفحته)
    await t.tap(find.byType(DcmTimerPill));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('dcm-sheet')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('dcm-cancel')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(keysOf(srv.of('DELETE', '/api/v2/debt-cutoff/manual/12')), [_kB]);
    expect(server.calls('DELETE', '/api/v2/debt-cutoff/manual/12'), isEmpty);
    expect(find.byKey(const ValueKey('dcm-sheet')), findsNothing);
    expect(find.byType(DcmTimerPill), findsNothing, reason: 'أُلغي ⇒ لا شارة');
    await close(t);
  });

  testWidgets('مشترك ايرث لنك: «إيقاف بتاريخ» و«لا يُوقَف» بشركته (٢١ ديسمبر — الخادم 1222dcex يمرّر حاله)؛ فايبر اكس: لا هذا ولا ذاك', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    await openDetail(t, _kE);
    expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/exempt/sub')), [_kE], reason: 'حال «لا يُوقَف» من شركة الصفّ');
    expect(server.calls('GET', '/api/v2/debt-cutoff/exempt/sub'), isEmpty, reason: 'لا قراءة للمفتوحة');
    await openMore(t, const ValueKey('sub-dc-exempt'));
    expect(find.byKey(const ValueKey('sub-dc-exempt')), findsOneWidget, reason: 'زرّ «لا يُوقَف» لصفّ ايرث لنك');
    expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/manual/sub')), [_kE]);
    expect(find.byType(DcmTimerPill), findsOneWidget);
    await close(t);

    srv.requests.clear();
    await openDetail(t, _kF);
    expect(srv.of('GET', '/api/v2/debt-cutoff/exempt/sub'), isEmpty);
    expect(srv.of('GET', '/api/v2/debt-cutoff/manual/sub'), isEmpty, reason: 'فايبر اكس لا تعطي الإيقاف');
    expect(server.calls('GET', '/api/v2/debt-cutoff/exempt/sub'), isEmpty);
    expect(server.calls('GET', '/api/v2/debt-cutoff/manual/sub'), isEmpty);
    expect(find.byType(DcmTimerPill), findsNothing);
    await close(t);
  });
  group('«موعد التسديد» بنافذة التجديد لصفّ شركةٍ أخرى', () {
    Future<ValueNotifier<Object?>> openRenew(WidgetTester t, String key) async {
      final closed = ValueNotifier<Object?>(#open);
      await pumpSim(t, _v,
          home: (_) => Scaffold(
                body: Builder(
                  builder: (c) => Center(
                    child: TextButton(onPressed: () async => closed.value = await showActivateSheet(c, _sub(key)), child: const Text('open')),
                  ),
                ),
              ),
          settle: false);
      await t.pump(const Duration(milliseconds: 500));
      await t.tap(find.text('open'));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 500));
      }
      return closed;
    }

    Future<void> tapIn(WidgetTester t, Finder f) async {
      await t.ensureVisible(f);
      await t.pump(const Duration(milliseconds: 400));
      await t.tap(f);
      await t.pump(const Duration(milliseconds: 400));
    }

    testWidgets('ساسٌ أخرى، والكتابة الموجَّهة مفتوحة: القراءة بشركته، والضبط بعد التفعيل بنافذته ومرجعها — لا شيء للمفتوحة', (t) async {
      await enterMerged(t);
      srv.routedWrites = true;
      final closed = await openRenew(t, _kB);
      expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/due/sub')), [_kB]);
      expect(server.calls('GET', '/api/v2/debt-cutoff/due/sub'), isEmpty, reason: 'لا قراءة للمفتوحة');
      expect(find.byKey(const ValueKey('debt-due')), findsOneWidget);
      await tapIn(t, find.byKey(const ValueKey('debt-due-preset-7')));
      // سبب قفلٍ ظاهر (إن وُجد) يغطّي الزرّ أسفل النافذة ⇒ يُنتظر زواله
      await t.pump(const Duration(seconds: 6));
      await tapIn(t, find.text('تجديد الآن').last);
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 500));
      }
      expect(srv.order, ['activate', 'due'], reason: 'الموعد بعد نجاح التفعيل وحده');
      final due = srv.of('POST', '/api/v2/debt-cutoff/due').single;
      expect(due.headers['x-company-key'], _kB);
      expect(due.headers['x-company-ref'], _refOf(_kB, '1520'));
      expect((due.data as Map)['idx'], '1520');
      expect((due.data as Map)['username'], 'ali.k');
      expect(srv.of('GET', '/api/v2/subscribers/1520', _kB), isNotEmpty, reason: 'نافذة المشترك تُسكّ قبل الضبط');
      expect(server.calls('POST', '/api/v2/debt-cutoff/due'), isEmpty, reason: 'لا ضبط للمفتوحة');
      expect(closed.value, isTrue);
      await t.pump(const Duration(seconds: 12));
      await close(t);
    });

    testWidgets('والكتابة الموجَّهة مطفأة ⇒ لا قسم، والتجديد كما كان بلا ضبط', (t) async {
      await enterMerged(t);
      srv.routedWrites = false;
      final closed = await openRenew(t, _kB);
      expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/due/sub')), [_kB]);
      expect(find.byKey(const ValueKey('debt-due')), findsNothing);
      await t.pump(const Duration(seconds: 6));
      await tapIn(t, find.text('تجديد الآن').last);
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 500));
      }
      expect(srv.order, ['activate']);
      expect(srv.of('POST', '/api/v2/debt-cutoff/due'), isEmpty);
      expect(closed.value, isTrue);
      await t.pump(const Duration(seconds: 12));
      await close(t);
    });

    testWidgets('ايرث لنك: القراءة بشركته؛ فايبر اكس: لا قراءة ولا قسم', (t) async {
      await enterMerged(t);
      srv.routedWrites = true;
      await openRenew(t, _kE);
      expect(keysOf(srv.of('GET', '/api/v2/debt-cutoff/due/sub')), [_kE]);
      await close(t);
      srv.requests.clear();
      await openRenew(t, _kF);
      expect(srv.of('GET', '/api/v2/debt-cutoff/due/sub'), isEmpty);
      expect(server.calls('GET', '/api/v2/debt-cutoff/due/sub'), isEmpty);
      expect(find.byKey(const ValueKey('debt-due')), findsNothing);
      await close(t);
    });
  });
}
