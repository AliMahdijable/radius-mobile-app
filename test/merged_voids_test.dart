import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/api/op_voids_api.dart';
import 'package:rad_mysvcs/api/pay_fixes_api.dart';
import 'package:rad_mysvcs/api/payment_voids_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/movements_sheet.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/widgets/payment_void_bits.dart';

import 'sim_el/sim_harness.dart';

/// «إلغاء تسديد» و«إلغاء إضافة دين/رصيد» و«تصحيح الدفع» لصفّ شركةٍ أخرى في «كل الشركات» (١٧ ديسمبر — المالك: «اكمل بعد تعميم الميزات
/// الاخرى بوضع الشركتين»؛ الخادم voids_routed): كلّ نداءٍ بمفتاح شركة الصفّ صراحةً؛ حالها تُقبل حين تُعلن routed_writes وإلّا لا زرّ؛
/// موظّفٌ على صفحةٍ ليست صفحته لا يُسأل عنها؛ والمفتوحة كما كانت حرفاً (للمفتوحة صراحةً، بلا مفتاح).
const _v = SimVariant(390, dark: false);
const _kA = 'c0000000000aa'; // المفتوحة
const _kB = 'c0000000000bb';
const _badText = 'تعذّر تحديد شركة المشترك — أغلق النافذة وافتحها من جديد';

ResponseBody _json(int status, Object body, {String? key}) => ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      if (key != null) 'x-company-key': [key],
    });

/// خادم الإلغاءات لكلّ شركة ('' = المفتوحة بلا مفتاح): كشف المشترك، وحال العائلات الثلاث (الموجَّه يعلن routed_writes من [rw])،
/// والمعاينة والإلغاء والحسم — يسجّل كلّ طلبٍ بمفتاحه.
class _V implements HttpClientAdapter {
  _V(this.inner);
  final HttpClientAdapter inner;
  final requests = <RequestOptions>[];

  /// routed_writes لكلّ شركة (null ⇒ لا حقل).
  final Map<String, bool?> rw = {_kB: true};

  static String keyOf(RequestOptions o) => (o.headers['x-company-key'] as String?) ?? '';

  List<RequestOptions> of(String method, String path) => [
        for (final o in requests)
          if (o.method == method && o.uri.path == path) o,
      ];

  List<RequestOptions> get writes => [
        for (final o in requests)
          if (o.method != 'GET') o,
      ];

  static final _families = RegExp(r'^/api/v2/(payment-voids|op-voids|pay-fixes)(/.*)?$');

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final p = o.uri.path;
    final fam = _families.firstMatch(p);
    if (fam == null && p != '/api/reports/account-statement') return inner.fetch(o, requestStream, cancelFuture);
    requests.add(o);
    final k = keyOf(o);
    final echo = k.isEmpty ? null : k;
    if (p == '/api/reports/account-statement') {
      return _json(200, {
        'success': true,
        'data': {
          'subscriber': {'username': 'ali.k@sn'},
          'transactions': [
            {
              'id': k.isEmpty ? 900001 : 500001,
              'created_at': '2026-12-16T09:12:00Z',
              'action_type': 'BALANCE_DEDUCT',
              'description': 'تسديد دين 35,000 د.ع للمشترك ali.k@sn',
              'amount': 35000,
              'balance_after': 0,
              'admin_name': 'mahdi',
              'payment_activity_id': k.isEmpty ? 900001 : 500001,
            },
            {
              'id': 500002, 'created_at': '2026-12-15T10:00:00Z', 'action_type': 'BALANCE_ADD',
              'description': 'إضافة دين 20000 د.ع للمشترك ali.k@sn', 'amount': 20000, 'balance_after': -35000, 'admin_name': 'mahdi',
              'op_activity_id': 500002, 'op_kind': 'add_debt',
            },
            {
              'id': 500003, 'created_at': '2026-12-14T10:00:00Z', 'action_type': 'SUBSCRIBER_ACTIVATE',
              'description': 'تفعيل مشترك نقدي — FTTH 50', 'amount': 40000, 'balance_after': -15000, 'admin_name': 'hussein',
            },
          ],
        },
      }, key: echo);
    }
    final family = fam!.group(1)!;
    final rest = fam.group(2) ?? '';
    final routed = k.isEmpty ? const <String, Object?>{} : {if (rw[k] != null) 'routed_writes': rw[k]};
    if (o.method == 'GET' && rest == '/status') {
      return _json(200, {
        'success': true,
        'enabled': true,
        'own_only': false,
        'items': const [],
        ...switch (family) {
          'payment-voids' => {'can_void': true, 'can_link': false},
          'op-voids' => {'can_void_debt': true, 'can_void_credit': true},
          _ => {'can_fix': true},
        },
        ...routed,
      }, key: echo);
    }
    final pv = RegExp(r'^/preview/(\d+)$').firstMatch(rest);
    if (o.method == 'GET' && pv != null && family == 'payment-voids') {
      final id = int.parse(pv.group(1)!);
      return _json(200, {
        'success': true,
        'data': {
          'payment': {'id': id, 'amount': 35000, 'subscriber': 'ali.k@sn', 'idx': '4411', 'at': '2026-12-16T09:12:00Z',
            'collector': {'employee_id': null, 'username': 'mahdi'}},
          'can_void': true,
          'void': null,
          'settlement_number': null,
          'candidates': const [],
          'can_link': false,
        },
      }, key: echo);
    }
    if (o.method == 'GET' && pv != null && family == 'op-voids') {
      return _json(200, {
        'success': true,
        'data': {
          'op': {'id': int.parse(pv.group(1)!), 'kind': 'add_debt', 'credit_kind': null, 'amount': 20000, 'subscriber': 'ali.k@sn', 'idx': '4411',
            'at': '2026-12-15T10:00:00Z', 'origin': {'employee_id': null, 'username': 'mahdi'}},
          'balance_delta': 20000,
          'effects': {'new_debts': -20000, 'cash': 0, 'profit': 0},
          'can_void': true,
          'void': null,
          'settlement_number': null,
        },
      }, key: echo);
    }
    if (o.method == 'GET' && pv != null && family == 'pay-fixes') {
      return _json(200, {
        'success': true,
        'data': {
          'activation': {'id': int.parse(pv.group(1)!), 'subscriber': 'ali.k@sn', 'idx': '4411', 'kind': 'cash', 'price': 40000, 'cash': 40000,
            'recorder': {'employee_id': null, 'username': 'hussein'}, 'at': '2026-12-14T10:00:00Z'},
          'can_fix': true,
          'fix': null,
          'settlement_number': null,
        },
      }, key: echo);
    }
    if (o.method == 'GET') return _json(200, {'success': false, 'code': 'NOT_IN_FIXTURE', 'message': 'غير مُعدّ'}, key: echo);
    return _json(200, {'success': true, 'data': {'void_id': 7, 'status': 'done'}}, key: echo);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late SimServer server;
  late _V srv;
  final origToken = AccountApi.tokenSource;
  final origFetch = MergedMode.fetchRaw;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'myservices'});
    srv = _V(server);
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct-1';
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
    SubscribersApi.clearAllCaches();
    MergedMode.reset();
    CompanyRoute.debugReset();
    CompanyRefs.reset();
  });

  tearDown(() {
    AccountApi.tokenSource = origToken;
    MergedMode.fetchRaw = origFetch;
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
    MergedMode.reset();
    CompanyRoute.debugReset();
    CompanyRefs.reset();
  });

  Map<String, dynamic> companies() => {
        'routing': true,
        'writes': true,
        'companies': [
          {'key': _kA, 'code': 'supernet', 'username': 'admin@a', 'name': 'شركة ألف', 'status': 'ok', 'admin_id': '2', 'ns': 'nA'},
          {'key': _kB, 'code': 'jt', 'username': 'admin@b', 'name': 'شركة باء', 'status': 'ok', 'admin_id': 'jt:7', 'ns': 'nB'},
        ],
      };

  Future<void> enterW(WidgetTester t) async {
    MergedMode.fetchRaw = () async => companies();
    await t.runAsync(() => MergedMode.load(fresh: true));
    MergedMode.active.value = true;
  }

  Future<void> pumpMore(WidgetTester t, [int n = 6]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
  }

  Subscriber sub(String? key) => Subscriber(idx: '4411', username: 'ali.k@sn', firstname: 'علي', lastname: 'كريم').withCompany(key);

  Future<void> openMovements(WidgetTester t, String? key) async {
    final s = sub(key);
    await pumpSim(t, _v,
        home: (_) => Builder(
            builder: (c) => Scaffold(body: Center(child: TextButton(onPressed: () => showMovementsSheet(c, s), child: const Text('افتح'))))),
        settle: false);
    await pumpMore(t, 2);
    await t.tap(find.text('افتح'));
    await pumpMore(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  /// زرّ الإلغاء/التصحيح على سطر الكشف [id] بعينه (الكشف يمرَّر إليه أوّلاً).
  Finder rowButton(String id) => find.descendant(of: find.byKey(ValueKey('movement-$id')), matching: find.byType(PaymentVoidRowButton));

  bool opensOpen(RequestOptions o) => o.extra['companyOpen'] == true && o.headers['x-company-key'] == null;

  group('النداءات بشركة الصفّ صراحةً', () {
    test('الحال للعائلات الثلاث: بمفتاح شركته ومعلنةً ⇒ تُقبل؛ false أو غيابها ⇒ مطفأة؛ وبلا شركةٍ للمفتوحة صراحةً كما كانت', () async {
      Future<bool> pv(String? co) async => (await PaymentVoidsApi.status([501, 502], company: co)).enabled;
      Future<bool> ov(String? co) async => (await OpVoidsApi.status([601], company: co)).enabled;
      Future<bool> pf(String? co) async => (await PayFixesApi.status([701], company: co)).enabled;
      for (final (name, f, path) in [
        ('payment', pv, '/api/v2/payment-voids/status'),
        ('op', ov, '/api/v2/op-voids/status'),
        ('fix', pf, '/api/v2/pay-fixes/status'),
      ]) {
        srv.requests.clear();
        srv.rw[_kB] = true;
        expect(await f(_kB), isTrue, reason: '$name مُعلنة');
        srv.rw[_kB] = false;
        expect(await f(_kB), isFalse, reason: '$name false');
        srv.rw[_kB] = null;
        expect(await f(_kB), isFalse, reason: '$name بلا الحقل');
        expect([for (final o in srv.of('GET', path)) _V.keyOf(o)], [_kB, _kB, _kB], reason: name);
        srv.requests.clear();
        expect(await f(null), isTrue, reason: '$name المفتوحة بلا routed_writes كما كانت');
        expect(opensOpen(srv.of('GET', path).single), isTrue, reason: '$name للمفتوحة صراحةً');
      }
    });

    test('المعاينة والإلغاء والحسم بمفتاحها وأجسامها كما كانت — وبلا شركةٍ للمفتوحة صراحةً', () async {
      for (final co in <String?>[_kB, null]) {
        srv.requests.clear();
        await PaymentVoidsApi.preview(501, company: co);
        await PaymentVoidsApi.run(paymentId: 501, expectAmount: 35000, expectSubscriber: 'ali.k@sn', company: co);
        await PaymentVoidsApi.resolve(7, applied: true, company: co);
        await OpVoidsApi.preview(601, company: co);
        await OpVoidsApi.run(opId: 601, expectKind: OpKind.addDebt, expectAmount: 5000, expectSubscriber: 'ali.k@sn', company: co);
        await OpVoidsApi.resolve(8, applied: false, company: co);
        await PayFixesApi.preview(701, company: co);
        await PayFixesApi.run(activationId: 701, to: PayFixTo.debt, expectCash: 25000, expectSubscriber: 'ali.k@sn', company: co);
        await PayFixesApi.resolve(9, applied: true, company: co);
        expect([for (final o in srv.requests) '${o.method} ${o.uri.path}'], [
          'GET /api/v2/payment-voids/preview/501',
          'POST /api/v2/payment-voids',
          'POST /api/v2/payment-voids/7/resolve',
          'GET /api/v2/op-voids/preview/601',
          'POST /api/v2/op-voids',
          'POST /api/v2/op-voids/8/resolve',
          'GET /api/v2/pay-fixes/preview/701',
          'POST /api/v2/pay-fixes',
          'POST /api/v2/pay-fixes/9/resolve',
        ]);
        for (final o in srv.requests) {
          if (co == null) {
            expect(opensOpen(o), isTrue, reason: '${o.uri.path} للمفتوحة صراحةً');
          } else {
            expect(_V.keyOf(o), co, reason: o.uri.path);
          }
        }
        expect(srv.of('POST', '/api/v2/payment-voids').single.data, {'payment_id': 501, 'expect_amount': 35000, 'expect_subscriber': 'ali.k@sn'});
        expect(srv.of('POST', '/api/v2/op-voids').single.data,
            {'op_id': 601, 'expect_kind': OpKind.addDebt.wire, 'expect_amount': 5000, 'expect_subscriber': 'ali.k@sn'});
        expect(srv.of('POST', '/api/v2/pay-fixes').single.data,
            {'activation_id': 701, 'to': PayFixTo.debt.wire, 'expect_cash': 25000, 'expect_subscriber': 'ali.k@sn'});
        expect(srv.of('POST', '/api/v2/op-voids/8/resolve').single.data, {'applied': false});
      }
    });

    test('مفتاحٌ غير صالح ⇒ لا طلب (كان يذهب للمفتوحة) — والحال مطفأة وسببٌ يقوله', () async {
      const bad = 'jt:7';
      expect((await PaymentVoidsApi.status([501], company: bad)).enabled, isFalse);
      expect((await OpVoidsApi.status([601], company: bad)).enabled, isFalse);
      expect((await PayFixesApi.status([701], company: bad)).enabled, isFalse);
      expect([
        (await PaymentVoidsApi.preview(501, company: bad)).message,
        (await PaymentVoidsApi.run(paymentId: 501, expectAmount: 1, expectSubscriber: 'x', company: bad)).message,
        (await PaymentVoidsApi.resolve(7, applied: true, company: bad)).message,
        (await OpVoidsApi.preview(601, company: bad)).message,
        (await OpVoidsApi.run(opId: 601, expectKind: OpKind.addDebt, expectAmount: 1, expectSubscriber: 'x', company: bad)).message,
        (await OpVoidsApi.resolve(8, applied: true, company: bad)).message,
        (await PayFixesApi.preview(701, company: bad)).message,
        (await PayFixesApi.run(activationId: 701, to: PayFixTo.debt, expectCash: 1, expectSubscriber: 'x', company: bad)).message,
        (await PayFixesApi.resolve(9, applied: true, company: bad)).message,
      ], List.filled(9, _badText));
      expect(srv.requests, isEmpty);
      expect(server.requests.where((o) => o.uri.path.contains('voids') || o.uri.path.contains('pay-fixes')), isEmpty);
    });
  });

  group('كشف المشترك', () {
    testWidgets('صفّ «باء» والكتابة مُعلنة: الكشف وحاله بمفتاحه، والزرّ ⇒ معاينته ثمّ الإلغاء بمفتاحه وما عُرض — ولا شيء للمفتوحة', (t) async {
      await enterW(t);
      await openMovements(t, _kB);
      expect(srv.of('GET', '/api/reports/account-statement').map(_V.keyOf), [_kB]);
      expect(srv.of('GET', '/api/v2/payment-voids/status').map(_V.keyOf), [_kB]);
      expect(srv.of('GET', '/api/v2/payment-voids/status').single.queryParameters['ids'], '500001');
      expect(srv.of('GET', '/api/v2/op-voids/status').map(_V.keyOf), [_kB]);
      expect(srv.of('GET', '/api/v2/pay-fixes/status').map(_V.keyOf), [_kB]);
      expect(find.byType(PaymentVoidRowButton), findsNWidgets(3), reason: 'التسديد وإضافة الدين والتفعيل النقديّ');
      await t.tap(rowButton('500001'));
      await pumpMore(t);
      expect(srv.of('GET', '/api/v2/payment-voids/preview/500001').map(_V.keyOf), [_kB]);
      await t.tap(find.text('تأكيد الإلغاء'));
      await pumpMore(t);
      final post = srv.of('POST', '/api/v2/payment-voids');
      expect(post.map(_V.keyOf), [_kB]);
      expect(post.single.data, {'payment_id': 500001, 'expect_amount': 35000, 'expect_subscriber': 'ali.k@sn'});
      expect({for (final o in srv.requests) _V.keyOf(o)}, {_kB}, reason: 'لا طلب إلغاءٍ ولا كشفٍ للمفتوحة');
      await close(t);
    });

    testWidgets('صفّ «باء»: «إلغاء إضافة دين» و«تصحيح الدفع» من الكشف — المعاينة والتنفيذ بمفتاحه وما عُرض', (t) async {
      await enterW(t);
      await openMovements(t, _kB);
      await t.tap(rowButton('500002'));
      await pumpMore(t);
      expect(srv.of('GET', '/api/v2/op-voids/preview/500002').map(_V.keyOf), [_kB]);
      await t.tap(find.text('تأكيد الإلغاء'));
      await pumpMore(t);
      final op = srv.of('POST', '/api/v2/op-voids');
      expect(op.map(_V.keyOf), [_kB]);
      expect(op.single.data, {'op_id': 500002, 'expect_kind': 'add_debt', 'expect_amount': 20000, 'expect_subscriber': 'ali.k@sn'});
      await pumpMore(t);

      await t.tap(rowButton('500003'));
      await pumpMore(t);
      expect(srv.of('GET', '/api/v2/pay-fixes/preview/500003').map(_V.keyOf), [_kB]);
      await t.tap(find.byKey(const ValueKey('payfix-to-debt')));
      await t.pump();
      await t.tap(find.text('تأكيد التصحيح'));
      await pumpMore(t);
      final fx = srv.of('POST', '/api/v2/pay-fixes');
      expect(fx.map(_V.keyOf), [_kB]);
      expect(fx.single.data, {'activation_id': 500003, 'to': 'debt', 'expect_cash': 40000, 'expect_subscriber': 'ali.k@sn'});
      expect({for (final o in srv.requests) _V.keyOf(o)}, {_kB});
      await close(t);
    });

    testWidgets('صفّ «باء» والكتابة غير مُعلنة (false وغيابها): لا زرّ ولا معاينة ولا كتابة', (t) async {
      await enterW(t);
      for (final flag in <bool?>[false, null]) {
        srv.rw[_kB] = flag;
        srv.requests.clear();
        await openMovements(t, _kB);
        expect(srv.of('GET', '/api/v2/payment-voids/status').map(_V.keyOf), [_kB], reason: '$flag');
        expect(find.byType(PaymentVoidRowButton), findsNothing, reason: '$flag');
        await close(t);
      }
      expect(srv.writes, isEmpty);
      expect(srv.requests.where((o) => o.uri.path.contains('/preview/')), isEmpty);
    });

    testWidgets('موظّفٌ على صفحةٍ ليست صفحته: لا سؤال عن حالها ولا زرّ (الكتابة لصفحته الحاليّة)', (t) async {
      final origEmp = MergedMode.fetchEmployeeRaw;
      addTearDown(() => MergedMode.fetchEmployeeRaw = origEmp);
      PermissionsService.debugSet(isEmployee: true, permissions: {'subscribers.view': true, 'subscribers.void_payment': true});
      MergedMode.reset();
      MergedMode.fetchEmployeeRaw = () async => {
            'success': true,
            'routing': true,
            'writes': true,
            'companies': [
              {'key': _kA, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'a',
                'currency': 'IQD', 'color_index': 0, 'employee_id': 11, 'current': true, 'primary': true, 'writes': true},
              {'key': _kB, 'code': 'jt', 'username': 'u1', 'name': 'شركة باء', 'status': 'ok', 'admin_id': 'jt:7', 'ns': 'b',
                'currency': 'IQD', 'color_index': 1, 'employee_id': 13, 'current': false, 'primary': false, 'writes': false},
            ],
          };
      expect(await t.runAsync(() => MergedMode.enter()), isTrue);
      expect(MergedOps.writeLock(sub(_kB)), isNotNull);
      await openMovements(t, _kB);
      expect(srv.of('GET', '/api/reports/account-statement').map(_V.keyOf), [_kB], reason: 'الكشف قراءةٌ كما كان');
      expect(srv.requests.where((o) => o.uri.path.startsWith('/api/v2/payment-voids')), isEmpty);
      expect(find.byType(PaymentVoidRowButton), findsNothing);
      await close(t);
    });

    testWidgets('الوضع العاديّ (صفٌّ بلا مفتاح): كما كان حرفاً — للمفتوحة صراحةً، والزرّ والإلغاء بلا مفتاح', (t) async {
      await openMovements(t, null);
      final st = srv.of('GET', '/api/v2/payment-voids/status').single;
      expect([opensOpen(st), st.queryParameters['ids']], [true, '900001']);
      expect(find.byType(PaymentVoidRowButton), findsNWidgets(3));
      await t.tap(rowButton('900001'));
      await pumpMore(t);
      await t.tap(find.text('تأكيد الإلغاء'));
      await pumpMore(t);
      final post = srv.of('POST', '/api/v2/payment-voids').single;
      expect([opensOpen(post), post.data], [true, {'payment_id': 900001, 'expect_amount': 35000, 'expect_subscriber': 'ali.k@sn'}]);
      expect({for (final o in srv.requests) _V.keyOf(o)}, {''});
      await close(t);
    });
  });
}
