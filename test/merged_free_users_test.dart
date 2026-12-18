import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/api/free_users_api.dart';
import 'package:rad_mysvcs/screens/free_users/free_users_screen.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «اليوزرات الفري» في «كل الشركات» (١٨ ديسمبر — بند «قيد العمل»؛ الخادم 1218free: free-users · free-user-* خلف free_routed):
///   • شركةٌ غير المفتوحة مختارة ⇒ قائمتها بمفتاحها، والكتابات مقفلةٌ بسببها ما لم يعلن الخادم routed_writes (لا طلب).
///   • routed_writes ⇒ البيع صريحٌ بمفتاحها ورأس نافذته يسمّيها؛ «تسديد» ⇒ دين /debt بمفتاحها ثمّ نافذة التسديد بشركته.
///   • فايبر اكس لا تعطيها ⇒ «غير متاح» بلا طلب؛ والمفتوحة ⇒ الطلب العاديّ كما كان.
///   • التخصيص: مرجع نافذة مشترك الجسم (idx) يُطلب للإضافة الموجَّهة وحدها.

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) => ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

const _v = SimVariant(390, dark: false);
const _kA = 'c0000000000aa'; // المفتوحة (ساس)
const _kB = 'c0000000000bb'; // ساسٌ آخر
const _kF = 'c0000000000f1'; // فايبر اكس
const _lock = 'من صفحتها الآن — افتحها وحدها من «شركاتي»';

Map<String, dynamic> _item(int id, {int? debt}) => {
      'id': id,
      'idx': '1520',
      'username': 'free@b',
      'sub_name': 'حامل باء',
      'sub_phone': '07701234567',
      'price': 35000,
      'state': 'active',
      'paid_until': '2026-12-26 12:33',
      'minutes_left': 43000,
      'sas_enabled': 1,
      'last_error': null,
      'fail_count': 0,
      'holder_from': '2026-11-26 12:30',
      if (debt != null) 'debt': debt,
      if (debt != null) 'debt_source': 'ledger',
    };

Map<String, dynamic> _list({bool? routedWrites, int? debt}) => {
      'success': true,
      'enabled': true,
      'family': 'sas4',
      'test': true,
      'items': [_item(7, debt: debt)],
      'summary': {'active': 1, 'expired': 0, 'pending': 0, 'ending_soon': 0},
      if (routedWrites != null) 'routed_writes': routedWrites,
    };

class _Routed implements HttpClientAdapter {
  _Routed(this.inner);
  final HttpClientAdapter inner;
  final asked = <String>[];
  final bodies = <String, Object?>{};
  bool? routedWrites;
  int? debt;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final key = o.headers['x-company-key'] as String?;
    if (key == null) return inner.fetch(o, requestStream, cancelFuture);
    final p = o.uri.path;
    asked.add('${o.method} $p $key');
    bodies['${o.method} $p'] = o.data;
    final h = <String, List<String>>{
      'x-company-key': [key],
    };
    if (o.method == 'GET' && p == '/api/v2/free-users') return _json(200, _list(routedWrites: routedWrites, debt: debt), headers: h);
    if (o.method == 'GET' && p == '/api/v2/free-users/7/debt') return _json(200, {'success': true, 'balance': -35000, 'source': 'ledger'}, headers: h);
    if (o.method == 'POST' && p == '/api/v2/free-users/7/sell') {
      return _json(200, {'success': true, 'paid_until': '2027-01-26 12:33:00'}, headers: h);
    }
    if (o.method == 'GET' && p.startsWith('/api/v2/auto-activate')) {
      return _json(409, {'success': false, 'code': 'COMPANY_ROUTE_NOT_ALLOWED', 'message': 'غير موجَّه'}, headers: h);
    }
    return _json(200, {'success': true, 'data': null}, headers: h);
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _companies() => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kA, 'code': 'supernet', 'username': 'admin@a', 'name': 'شركة ألف', 'status': 'ok', 'admin_id': '2', 'ns': 'nA'},
        {'key': _kB, 'code': 'speednet-iq', 'username': 'admin@b', 'name': 'شركة باء', 'status': 'ok', 'admin_id': 'speednet-iq:5', 'ns': 'nB'},
        {'key': _kF, 'code': 'fiberx', 'provider': 'fiberx', 'username': 'f@f', 'name': 'فايبر فاء', 'status': 'ok', 'admin_id': 'fiberx:12', 'ns': 'nF'},
      ],
    };

void main() {
  test('القائمة: routed_writes يُقرأ كما أرسله الخادم — وغيابه null (الكتابة الموجَّهة مقفلة)', () {
    expect(FreeList.fromJson(_list(routedWrites: true))!.routedWrites, isTrue);
    expect(FreeList.fromJson(_list(routedWrites: false))!.routedWrites, isFalse);
    expect(FreeList.fromJson(_list())!.routedWrites, isNull);
  });

  test('التخصيص: مرجع نافذة مشترك الجسم (idx أرقامٌ ١–١٢) للإضافة وحدها — لا للبيع ولا للتعديل', () {
    expect(CompanyRefs.requireOf('POST', '/api/v2/free-users', {'idx': '1520', 'price': 20000}), (idx: '1520', kind: CompanyRefKind.subject));
    expect(CompanyRefs.requireOf('POST', '/api/v2/free-users', {'idx': 1520}), (idx: '1520', kind: CompanyRefKind.subject));
    expect(CompanyRefs.requireOf('POST', '/api/v2/free-users', {'idx': ' 1520 '}), (idx: '1520', kind: CompanyRefKind.subject));
    for (final bad in ['abc', '', '1234567890123', null]) {
      expect(CompanyRefs.requireOf('POST', '/api/v2/free-users', {'idx': bad}), isNull, reason: '$bad');
    }
    expect(CompanyRefs.requireOf('GET', '/api/v2/free-users', {'idx': '1520'}), isNull);
    expect(CompanyRefs.requireOf('POST', '/api/v2/free-users/7/sell', {'idx': '1520'}), isNull);
    expect(CompanyRefs.requireOf('PUT', '/api/v2/free-users/7', {'idx': '1520'}), isNull);
  });

  group('القسم', () {
    late SimServer server;
    late _Routed srv;
    final origToken = AccountApi.tokenSource;
    setUpAll(simSetUpAll);
    setUp(() async {
      FreeUsersState.reset();
      server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'admin@a'});
      srv = _Routed(server);
      ApiClient.dio.httpClientAdapter = srv;
      AccountApi.tokenSource = ({bool force = false}) async => 'acct-1';
      PermissionsService.debugSet(isEmployee: false);
      ProviderService.debugSet(null);
      MergedMode.reset();
      CompanyRoute.debugReset();
    });
    tearDown(() {
      AccountApi.tokenSource = origToken;
      PermissionsService.debugReset();
      ProviderService.debugSet(null);
      MergedMode.reset();
      CompanyRoute.debugReset();
      FreeUsersState.reset();
    });

    Future<void> enter(WidgetTester t, String focus) async {
      MergedMode.fetchRaw = () async => _companies();
      await t.runAsync(() => MergedMode.load(fresh: true));
      MergedMode.active.value = true;
      MergedMode.focus.value = focus;
    }

    Future<void> pumpMore(WidgetTester t, [int n = 6]) async {
      for (var i = 0; i < n; i++) {
        await t.pump(const Duration(milliseconds: 500));
      }
    }

    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
    }

    testWidgets('شركة باء مختارة بلا routed_writes: قائمتها بمفتاحها، و«تجديد» مقفلٌ بسببه بلا نافذةٍ ولا طلب', (t) async {
      await enter(t, _kB);
      await pumpSim(t, _v, home: (_) => FreeUsersScreen.mergedPage(), settle: false);
      await pumpMore(t);
      expect(srv.asked, contains('GET /api/v2/free-users $_kB'), reason: '${srv.asked}');
      expect(server.calls('GET', '/api/v2/free-users'), isEmpty, reason: 'لا طلب للمفتوحة');
      expect(find.text('حامل باء'), findsOneWidget);
      expect(FreeUsersState.gate.value, isNull, reason: 'حال المفتوحة العامّة لا تُكتب بشركةٍ غيرها');
      await t.tap(find.byKey(const ValueKey('free-btn-sell-7')));
      await pumpMore(t, 3);
      expect(find.textContaining(_lock), findsWidgets, reason: 'سبب القفل');
      expect(find.text('بيع IQD 35,000'), findsNothing, reason: 'لا نافذة بيع');
      expect(srv.asked.where((a) => a.startsWith('POST')), isEmpty);
      expect(t.takeException(), isNull);
      await close(t);
    });

    testWidgets('routed_writes: البيع صريحٌ بمفتاح شركة باء ورأس نافذته يسمّيها', (t) async {
      srv.routedWrites = true;
      await enter(t, _kB);
      await pumpSim(t, _v, home: (_) => FreeUsersScreen.mergedPage(), settle: false);
      await pumpMore(t);
      await t.tap(find.byKey(const ValueKey('free-btn-sell-7')));
      await pumpMore(t, 3);
      expect(find.textContaining('«شركة باء»'), findsWidgets, reason: 'رأس نافذة البيع باسم الشركة');
      await t.tap(find.text('بيع IQD 35,000'));
      await pumpMore(t, 4);
      expect(srv.asked, contains('POST /api/v2/free-users/7/sell $_kB'), reason: '${srv.asked}');
      expect(srv.bodies['POST /api/v2/free-users/7/sell'], {'months': 1, 'paymentType': 'cash', 'confirmRepeat': false});
      expect(server.calls('POST', '/api/v2/free-users/7/sell'), isEmpty, reason: 'لا شيء للمفتوحة');
      expect(t.takeException(), isNull);
      await close(t);
    });

    testWidgets('«تسديد»: الدين من /debt بمفتاح شركة باء ثمّ نافذة التسديد بشركته', (t) async {
      srv.routedWrites = true;
      srv.debt = 35000;
      await enter(t, _kB);
      await pumpSim(t, _v, home: (_) => FreeUsersScreen.mergedPage(), settle: false);
      await pumpMore(t);
      await t.ensureVisible(find.byKey(const ValueKey('free-btn-pay-7')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('free-btn-pay-7')));
      await pumpMore(t, 4);
      expect(srv.asked, contains('GET /api/v2/free-users/7/debt $_kB'), reason: '${srv.asked}');
      expect(server.calls('GET', '/api/v2/free-users/7/debt'), isEmpty);
      expect(find.text('تسديد دين'), findsOneWidget);
      expect(find.textContaining('«شركة باء»'), findsWidgets, reason: 'نافذة المال تسمّي شركة المشترك');
      expect(t.takeException(), isNull);
      await close(t);
    });

    testWidgets('فايبر اكس مختارة: «غير متاح» بسببه بلا طلب', (t) async {
      await enter(t, _kF);
      await pumpSim(t, _v, home: (_) => FreeUsersScreen.mergedPage(), settle: false);
      await pumpMore(t);
      expect(srv.asked.where((a) => a.contains('/api/v2/free-users')), isEmpty, reason: '${srv.asked}');
      expect(server.calls('GET', '/api/v2/free-users'), isEmpty);
      expect(find.textContaining('هذه الشركة لا تعطي «اليوزرات الفري»'), findsWidgets);
      expect(t.takeException(), isNull);
      await close(t);
    });

    testWidgets('المفتوحة مختارة: الطلب العاديّ بلا مفتاح كما كان، وحالها العامّة تُكتب', (t) async {
      server.reply('GET', '/api/v2/free-users', 200, _list());
      await enter(t, _kA);
      await pumpSim(t, _v, home: (_) => FreeUsersScreen.mergedPage(), settle: false);
      await pumpMore(t);
      expect(server.calls('GET', '/api/v2/free-users'), hasLength(1));
      expect(srv.asked.where((a) => a.contains('/api/v2/free-users')), isEmpty, reason: '${srv.asked}');
      expect(find.text('حامل باء'), findsOneWidget);
      expect(FreeUsersState.gate.value, isNotNull);
      expect(t.takeException(), isNull);
      await close(t);
    });
  });
}
