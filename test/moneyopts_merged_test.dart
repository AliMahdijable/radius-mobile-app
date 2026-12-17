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
import 'package:rad_mysvcs/screens/sales/sales_screen.dart' show showSellToSubscriber;
import 'package:rad_mysvcs/screens/subscribers/sheets/add_credit_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/add_debt_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/pay_debt_sheet.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/op_date.dart';
import 'package:rad_mysvcs/services/pay_discount.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/services/transfer_pay.dart';

import 'sim_el/sim_harness.dart';

/// «تاريخ العمليّة» و«التسديد بخصم» لمشتركِ شركةٍ أخرى في «كل الشركات» (١٧ ديسمبر — الخادم 1217mop: moneyopts_routed + القدرتان
/// موجَّهتان تعلنان routed_writes):
///   • نوافذ التسديد والدين والرصيد والبيع لصفّ شركةٍ أخرى تسأل قدرتَي **شركته** (بمفتاحها — لا المفتوحة)، والحقلان يظهران حين يعلن
///     خادمها كتابتهما الموجَّهة؛ والتسديد يُرسل op_at والخصم بمفتاح شركته ومرجع نافذة المشترك.
///   • غير مُعلَنة (أو خادمٌ لا يعلنها) ⇒ لا حقل، والطلب كما كان حرفاً.
///   • صفّ المفتوحة بمفتاحها وخارج الوضع: قدرة المفتوحة كما كانت (لا سؤال موجَّه).
const _v = SimVariant(390, dark: false);
const _kA = 'c0000000000aa'; // المفتوحة (ساس)
const _kB = 'c0000000000bb'; // ساسٌ أخرى

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) => ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

String _refOf(String key, String idx) => 'r_${key.substring(1)}x${idx.padLeft(9, '0')}';

/// الشركات خلف التوجيه: تصدي المفتاح، تسكّ مرجع النافذة، وتعلن [routedWrites] بالقدرتين (null = لا تعلنه)، وتسجّل التسديد.
class _Routed implements HttpClientAdapter {
  _Routed(this.inner);
  final HttpClientAdapter inner;
  final requests = <RequestOptions>[];
  bool? routedWrites = true;
  final pays = <RequestOptions>[];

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
    final flag = <String, Object?>{if (routedWrites != null) 'routed_writes': routedWrites};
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
    if (o.method == 'GET' && path == '/api/v2/op-date') {
      return _json(200, {'success': true, 'enabled': true, 'can': true, 'maxDays': 7, 'closed': [], ...flag}, headers: h);
    }
    if (o.method == 'GET' && path == '/api/v2/pay-discount') {
      return _json(200, {'success': true, 'enabled': true, 'allowed': true, 'caps': null, ...flag}, headers: h);
    }
    if (o.method == 'GET' && path == '/api/v2/transfer-pay') {
      return _json(200, {
        'success': true,
        'data': {'available': false, 'methods': ['cash'], 'names': []}
      }, headers: h);
    }
    if (o.method == 'POST' && path == '/api/v2/subscribers/1520/pay-debt') {
      if (o.headers['x-company-ref'] != _refOf(key, '1520')) {
        return _json(409, {'success': false, 'code': 'COMPANY_REF_REQUIRED', 'message': 'لم يُنفَّذ شيء'}, headers: h);
      }
      pays.add(o);
      return _json(200, {
        'success': true,
        'data': {'idx': '1520', 'amount_paid': 20000, 'new_balance': 0, 'remaining_debt': 0, 'credit': 0, 'discount': 15000, 'debt_before': 35000},
      }, headers: h);
    }
    if (o.method == 'GET' && path == '/api/v2/sales/items') {
      return _json(200, {
        'success': true,
        'enabled': true,
        'data': [
          {
            'id': 1, 'name': 'راوتر', 'code': null, 'unit': 'piece', 'unit_label': 'قطعة', 'sale_price': 45000, 'cost_avg': 32000, 'qty': 5,
            'stock_value': 160000, 'margin': 13000, 'active': true,
          },
        ],
        'totals': {'count': 1, 'stock_value': 160000, 'out_of_stock': 0, 'defective_items': 0, 'defective_value': 0},
        'routed_writes': true,
      }, headers: h);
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
      'notes': '-35000',
    }).withCompany(key);

void main() {
  group('القدرتان من ردٍّ موجَّه: تُقبلان بإعلان الخادم وحده', () {
    test('«تاريخ العمليّة»: routed_writes true ⇒ القدرة؛ false/غائب/نصّ ⇒ مطفأة؛ والردّ العاديّ كما كان', () {
      final body = {'success': true, 'enabled': true, 'can': true, 'maxDays': 7};
      expect(OpDateCap.fromJson({...body, 'routed_writes': true}, routed: true).can, isTrue);
      expect(OpDateCap.fromJson({...body, 'routed_writes': true}, routed: true).maxDays, 7);
      for (final rw in <Object?>[false, null, 'true', 1]) {
        expect(OpDateCap.fromJson({...body, if (rw != null) 'routed_writes': rw}, routed: true), OpDateCap.off, reason: '$rw');
      }
      expect(OpDateCap.fromJson(body).can, isTrue, reason: 'العاديّ كما كان');
    });

    test('«التسديد بخصم»: كذلك', () {
      final body = {'success': true, 'enabled': true, 'allowed': true, 'caps': null};
      expect(PayDiscountCap.fromJson({...body, 'routed_writes': true}, routed: true).enabled, isTrue);
      for (final rw in <Object?>[false, null, 'true', 1]) {
        expect(PayDiscountCap.fromJson({...body, if (rw != null) 'routed_writes': rw}, routed: true).enabled, isFalse, reason: '$rw');
      }
      expect(PayDiscountCap.fromJson(body).enabled, isTrue, reason: 'العاديّ كما كان');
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
    OpDate.reset();
    PayDiscount.reset();
    TransferPay.reset();
    // المفتوحة: «تاريخ العمليّة» و«الخصم» مطفآن لها — فما يظهر لصفّ «باء» من قدرة «باء» وحدها
    server.reply('GET', '/api/v2/op-date', 200, {'success': true, 'enabled': false, 'can': false, 'maxDays': 0});
    server.reply('GET', '/api/v2/pay-discount', 200, {'success': true, 'enabled': false, 'allowed': false, 'caps': null});
    server.reply('GET', '/api/v2/transfer-pay', 200, {
      'success': true,
      'data': {'available': false, 'methods': ['cash'], 'names': []}
    });
  });
  tearDown(() {
    AccountApi.tokenSource = origToken;
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
    MergedMode.reset();
    CompanyRoute.debugReset();
    OpDate.reset();
    PayDiscount.reset();
    TransferPay.reset();
  });

  Future<void> enterMerged(WidgetTester t) async {
    MergedMode.fetchRaw = () async => {
          'routing': true,
          'writes': true,
          'companies': [
            {'key': _kA, 'code': 'supernet', 'username': 'admin@a', 'name': 'شركة ألف', 'status': 'ok', 'admin_id': '2', 'ns': 'nA'},
            {'key': _kB, 'code': 'jt', 'username': 'admin@b', 'name': 'شركة باء', 'status': 'ok', 'admin_id': 'jt:7', 'ns': 'nB'},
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

  Future<void> openSheet(WidgetTester t, Future<Object?> Function(BuildContext c) open) async {
    await pumpSim(t, _v,
        home: (_) => Scaffold(
              body: Builder(builder: (c) => Center(child: TextButton(onPressed: () => open(c), child: const Text('افتح')))),
            ),
        settle: false);
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.text('افتح'));
    await pumpMore(t, 6);
  }

  Future<void> tapIn(WidgetTester t, Finder f) async {
    await t.runAsync(() => Scrollable.ensureVisible(t.element(f), alignment: 0.5));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(f);
    await pumpMore(t, 2);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  List<String?> keysOf(List<RequestOptions> l) => [for (final o in l) o.headers['x-company-key'] as String?];

  testWidgets('التسديد لصفّ «باء» والكتابة مُعلَنة: القدرتان من «باء» وحدها، والتسديد بأمس و«خصم الباقي» بمفتاحها ومرجع نافذته', (t) async {
    await enterMerged(t);
    srv.routedWrites = true;
    await openSheet(t, (c) => showPayDebtSheet(c, _sub(_kB)));
    expect(keysOf(srv.of('GET', '/api/v2/op-date')), [_kB]);
    expect(keysOf(srv.of('GET', '/api/v2/pay-discount')), [_kB]);
    expect(find.byKey(const ValueKey('op-date-picker')), findsOneWidget, reason: 'قدرة «باء» تفتح الحقل (والمفتوحة مطفأة)');
    expect(find.byKey(const ValueKey('pay-discount-box')), findsOneWidget);
    await tapIn(t, find.text('20,000').last);
    await tapIn(t, find.byKey(const ValueKey('pay-discount-rest')));
    await tapIn(t, find.byKey(const ValueKey('op-date-yesterday')));
    await tapIn(t, find.text('تسديد الآن').last);
    await pumpMore(t, 4);
    expect(srv.of('GET', '/api/v2/subscribers/1520', _kB), isNotEmpty, reason: 'نافذة المشترك تُسكّ أوّلاً');
    final p = srv.pays.single;
    expect([p.headers['x-company-key'], p.headers['x-company-ref']], [_kB, _refOf(_kB, '1520')]);
    final b = Map<String, dynamic>.from(p.data as Map);
    expect(b['amount'], 20000.0);
    expect(b['discountRest'], true);
    expect(b['op_at'], isA<String>(), reason: 'أمس يُرسل op_at');
    expect(DateTime.tryParse(b['op_at'] as String), isNotNull);
    expect(server.calls('POST', '/api/v2/subscribers/1520/pay-debt'), isEmpty, reason: 'لا تسديد للمفتوحة');
    await t.pump(const Duration(seconds: 12));
    await close(t);
  });

  testWidgets('غير مُعلَنة (أو لا يعلنها خادمها) ⇒ لا حقل، والتسديد بالمبلغ وحده كما كان', (t) async {
    await enterMerged(t);
    for (final flag in <bool?>[false, null]) {
      srv.routedWrites = flag;
      srv.pays.clear();
      await openSheet(t, (c) => showPayDebtSheet(c, _sub(_kB)));
      expect(keysOf(srv.of('GET', '/api/v2/op-date')).last, _kB);
      expect(find.byKey(const ValueKey('op-date-picker')), findsNothing, reason: '$flag');
      expect(find.byKey(const ValueKey('pay-discount-box')), findsNothing, reason: '$flag');
      await tapIn(t, find.text('20,000').last);
      await tapIn(t, find.text('تسديد الآن').last);
      await pumpMore(t, 4);
      final b = Map<String, dynamic>.from(srv.pays.single.data as Map);
      expect(b.keys.toSet(), {'amount'}, reason: '$flag: الطلب كما كان حرفاً');
      await t.pump(const Duration(seconds: 12));
      await close(t);
    }
  });

  testWidgets('الدين والرصيد لصفّ «باء»: «تاريخ العمليّة» بقدرة «باء» حين تُعلَن، ولا حقل حين لا', (t) async {
    await enterMerged(t);
    for (final open in <Future<Object?> Function(BuildContext)>[
      (c) => showAddDebtSheet(c, _sub(_kB)),
      (c) => showAddCreditSheet(c, _sub(_kB)),
    ]) {
      for (final flag in <bool?>[true, false]) {
        srv.routedWrites = flag;
        srv.requests.clear();
        await openSheet(t, open);
        expect(keysOf(srv.of('GET', '/api/v2/op-date')), [_kB], reason: 'قدرة شركة الصفّ');
        expect(find.byKey(const ValueKey('op-date-picker')), flag == true ? findsOneWidget : findsNothing, reason: '$flag');
        await close(t);
      }
    }
  });

  testWidgets('البيع لمشترك «باء»: «تاريخ العمليّة» بقدرة «باء» حين تُعلَن', (t) async {
    await enterMerged(t);
    for (final flag in <bool?>[true, false]) {
      srv.routedWrites = flag;
      srv.requests.clear();
      await openSheet(t, (c) => showSellToSubscriber(c, idx: '1520', username: 'ali.k', companyKey: _kB));
      expect(keysOf(srv.of('GET', '/api/v2/op-date')), [_kB]);
      expect(find.byKey(const ValueKey('sale-op-date')), flag == true ? findsOneWidget : findsNothing, reason: '$flag');
      await close(t);
    }
  });

  testWidgets('صفّ المفتوحة بمفتاحها وخارج الوضع: قدرة المفتوحة كما كانت — لا سؤال موجَّه', (t) async {
    // خارج الوضع
    await openSheet(t, (c) => showPayDebtSheet(c, _sub(null)));
    expect(srv.of('GET', '/api/v2/op-date'), isEmpty);
    expect(server.calls('GET', '/api/v2/op-date'), isNotEmpty, reason: 'قدرة المفتوحة');
    expect(find.byKey(const ValueKey('op-date-picker')), findsNothing, reason: 'المفتوحة مطفأة');
    await close(t);
    // المفتوحة بمفتاحها في «كل الشركات»
    await enterMerged(t);
    srv.requests.clear();
    await openSheet(t, (c) => showPayDebtSheet(c, _sub(_kA)));
    expect(srv.of('GET', '/api/v2/op-date'), isEmpty, reason: 'لا قدرة موجَّهة لصفّ المفتوحة');
    expect(srv.of('GET', '/api/v2/pay-discount'), isEmpty);
    await close(t);
  });
}
