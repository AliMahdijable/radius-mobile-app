import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/screens/managers/managers_screen.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «المدراء» للشركات المُضافة في «كل الشركات» (١٨ ديسمبر — الخادم 1218mgk2: managers-full يُوجَّه للمُضافة أيضاً، قراءةٌ وحدها):
///   • قسم المدراء بمكانه لشركةٍ مُضافة مختارة في الشريط ⇒ قائمة مدرائها (managers/full) بمفتاحها، كالساس.
///   • ايرث لنك ما زالت خارج القسم ⇒ سطره بسببه بلا طلب.

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) => ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

const _v = SimVariant(390, dark: false);
const _kA = 'c0000000000aa'; // المفتوحة (ساس)
const _kK = 'c0000000000c1'; // شركةٌ مُضافة
const _kE = 'c0000000000e1'; // ايرث لنك
const _note = 'هذا القسم لشركات الساس والشركات المُضافة';

class _Routed implements HttpClientAdapter {
  _Routed(this.inner);
  final HttpClientAdapter inner;
  final asked = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final key = o.headers['x-company-key'] as String?;
    if (key == null) return inner.fetch(o, requestStream, cancelFuture);
    asked.add('${o.method} ${o.uri.path} $key');
    final h = <String, List<String>>{
      'x-company-key': [key],
    };
    if (o.method == 'GET' && o.uri.path == '/api/v2/managers/full' && key == _kK) {
      return _json(200, {
        'success': true,
        'total': 1,
        'data': [
          {'id': 501, 'username': 'kit.agent', 'firstname': 'وكيل', 'lastname': 'المضافة', 'balance': 25000, 'points': 0, 'debt': 0, 'enabled': 1},
        ],
      }, headers: h);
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
        {'key': _kK, 'code': 'nabd', 'provider': 'kit', 'username': 'k@k', 'name': 'نبض كاف', 'status': 'ok', 'admin_id': 'nabd:5', 'ns': 'nK'},
        {'key': _kE, 'code': 'earthlink', 'provider': 'earthlink', 'username': 'e@e', 'name': 'ايرث عين', 'status': 'ok', 'admin_id': 'earthlink:9', 'ns': 'nE'},
      ],
    };

void main() {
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
    MergedMode.reset();
    CompanyRoute.debugReset();
    await const FlutterSecureStorage().write(key: 'auth.can_access_managers', value: '1');
  });
  tearDown(() {
    AccountApi.tokenSource = origToken;
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
    MergedMode.reset();
    CompanyRoute.debugReset();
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

  testWidgets('شركةٌ مُضافة مختارة: قائمة مدرائها بمفتاحها ومدراؤها ظاهرون — كالساس', (t) async {
    await enter(t, _kK);
    await pumpSim(t, _v, home: (_) => ManagersScreen.mergedPage(), settle: false);
    await pumpMore(t);
    expect(srv.asked, contains('GET /api/v2/managers/full $_kK'), reason: '${srv.asked}');
    expect(find.textContaining('kit.agent'), findsWidgets);
    expect(find.text(_note), findsNothing);
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('ايرث لنك مختارة: سطر القسم بسببه بلا طلب قائمة', (t) async {
    await enter(t, _kE);
    await pumpSim(t, _v, home: (_) => ManagersScreen.mergedPage(), settle: false);
    await pumpMore(t);
    expect(srv.asked.where((a) => a.startsWith('GET /api/v2/managers/full')), isEmpty, reason: '${srv.asked}');
    expect(find.textContaining(_note), findsWidgets);
    expect(t.takeException(), isNull);
    await close(t);
  });
}
