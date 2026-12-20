import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/sales_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/screens/sales/sales_screen.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «المخزن المشترك» للمبيعات (٢٠ ديسمبر — المالك: «مخزون واحد لأكثر من شركة» ثمّ «كلّ المخزون»، والربح والصندوق للبائعة): ردّ القائمة
/// يحمل pool، وحركة صفحةٍ أخرى other_page، والإدارة بتوكن الحساب (`/api/account/sales-pool`) — الخادم server/salesPool.js، والويب
/// lib/sales-pool.ts + components/sales/SalesPoolDialog.tsx بالسلوك نفسه.
class _PoolServer implements HttpClientAdapter {
  _PoolServer(this.inner);
  final HttpClientAdapter inner;

  /// المخزن القائم — null = لا مخزن (المخزون للصفحة وحدها).
  Map<String, dynamic>? pool;
  bool enabled = true;

  /// ردّ PUT (null ⇒ نجاح).
  Map<String, dynamic>? putReply;
  final writes = <(String, String, Object?)>[];

  static const pages = [
    {'admin_id': 'P1', 'name': 'شركة تجريبيّة', 'company': 'supernet', 'pool_holder': null, 'sales_enabled': true},
    {'admin_id': 'speednet-iq:1429', 'name': 'صفحة الكرادة', 'company': 'speednet-iq', 'pool_holder': null, 'sales_enabled': true},
    {'admin_id': 'earthlink:153357', 'name': 'ايرث لنك المنصور', 'company': 'earthlink', 'pool_holder': null, 'sales_enabled': false},
  ];

  static ResponseBody _json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  static Map<String, dynamic> _item(int id, String name, {num qty = 3}) => {
        'id': id, 'name': name, 'code': null, 'unit': 'piece', 'unit_label': 'قطعة', 'sale_price': 25000, 'cost_avg': 20000,
        'qty': qty, 'stock_value': qty * 20000, 'margin': 5000, 'active': true, 'category_id': null,
      };

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final m = o.method.toUpperCase();
    final get = m == 'GET';
    if (o.path == '/api/v2/sales/probe') {
      return _json(200, {'success': true, 'enabled': true, 'can': {'view': true, 'sell': true, 'items': true, 'void': true}});
    }
    if (o.path == '/api/v2/sales/items' && get) {
      return _json(200, {
        'success': true, 'enabled': true, 'data': [_item(11, 'راوتر TP-Link Archer C6'), _item(12, 'راوتر Tenda F3')],
        'totals': {'count': 2, 'stock_value': 120000, 'out_of_stock': 0},
        if (pool != null) 'pool': {...pool!, 'is_holder': pool!['holder'] == 'P1'},
      });
    }
    if (o.path == '/api/v2/sales/categories' && get) {
      return _json(200, {'success': true, 'enabled': true, 'data': const [], 'uncategorized': {'items': 2, 'qty': 6, 'stock_value': 120000}, 'max_depth': 4});
    }
    if (o.path == '/api/v2/sales' && get) {
      return _json(200, {
        'success': true, 'enabled': true, 'data': const [],
        'totals': {'count': 0, 'revenue': 0, 'cost': 0, 'profit': 0, 'cash': 0, 'debt': 0}, 'unresolved': 0,
      });
    }
    if (o.path.startsWith('/api/account/sales-pool')) {
      if (get) {
        return _json(200, {
          'success': true, 'enabled': enabled, 'max_pages': 10, 'pool': pool,
          'pages': [for (final p in pages) {...p, 'pool_holder': pool?['holder']}],
        });
      }
      writes.add((m, o.uri.toString(), o.data));
      if (m == 'PUT' && putReply != null) return _json(409, putReply!);
      return _json(200, {'success': true, 'data': const {}});
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

Finder _inSheet(Finder f) => find.descendant(of: find.byType(DesignSheet).last, matching: f);

void main() {
  setUpAll(visualSetUpAll);

  group('النماذج (كالويب lib/sales-pool.ts)', () {
    test('StockPool: صاحبٌ وأعضاء وهل هذه صاحبته — والغائب/الفاسد null', () {
      final p = StockPool.fromJson({'holder': ' h1 ', 'members': ['h1', 'a1', '', null, 'c1'], 'is_holder': false})!;
      expect(p.holder, 'h1');
      expect(p.members, ['h1', 'a1', 'c1']);
      expect(p.pages, 3);
      expect(p.isHolder, isFalse);
      for (final bad in [null, 'x', 7, const <String, dynamic>{}, {'holder': ''}, {'members': ['a']}]) {
        expect(StockPool.fromJson(bad), isNull, reason: '$bad');
      }
    });

    test('حركة صفحةٍ أخرى: other_page وpage_admin_id — والقديم بلاهما كما كان', () {
      final m = StockMove.fromJson({'id': 5, 'kind': 'purchase', 'qty': 2, 'qty_after': 4, 'other_page': true, 'page_admin_id': 'a1', 'voidable': false})!;
      expect(m.otherPage, isTrue);
      expect(m.pageAdminId, 'a1');
      final old = StockMove.fromJson({'id': 6, 'kind': 'sale', 'qty': -1, 'qty_after': 3})!;
      expect(old.otherPage, isFalse);
      expect(old.pageAdminId, isNull);
    });

    test('SalesPoolAccount: المفتاح والصفحات والمخزن — واسم صفحةٍ مجهولة = معرّفها', () {
      final a = SalesPoolAccount.fromJson({
        'success': true, 'enabled': true, 'max_pages': 10,
        'pool': {'holder': 'P1', 'members': ['P1', 'speednet-iq:1429']},
        'pages': [..._PoolServer.pages, {'admin_id': ''}],
      });
      expect(a.enabled, isTrue);
      expect(a.holder, 'P1');
      expect(a.members, ['P1', 'speednet-iq:1429']);
      expect(a.pages.length, 3, reason: 'صفحةٌ بلا معرّف تُسقط');
      expect(a.nameOf('speednet-iq:1429'), 'صفحة الكرادة');
      expect(a.nameOf('zz'), 'zz');
      expect(SalesPoolAccount.fromJson(const {'enabled': false}).enabled, isFalse);
      expect(SalesPoolAccount.fromJson(const {'enabled': true, 'max_pages': 1}).maxPages, 10);
    });
  });

  group('الشاشة', () {
    final origToken = AccountApi.tokenSource;
    late HttpClientAdapter origAcct;
    tearDown(() async {
      AccountApi.tokenSource = origToken;
      AccountApi.dio.httpClientAdapter = origAcct;
      await visualTearDown();
    });

    Future<_PoolServer> open(WidgetTester t, {Map<String, dynamic>? pool, bool enabled = true}) async {
      final server = _PoolServer(await visualSetUp(s1bSasOwner))
        ..pool = pool
        ..enabled = enabled;
      ApiClient.dio.httpClientAdapter = server;
      origAcct = AccountApi.dio.httpClientAdapter;
      AccountApi.dio.httpClientAdapter = server;
      AccountApi.tokenSource = ({bool force = false}) async => 'acct-1';
      await pumpVisual(t, phoneTall, home: (_) => const SalesScreen());
      await settle(t, seconds: 2);
      await t.tap(find.text('الموادّ والمخزون'));
      await settle(t, seconds: 1);
      return server;
    }

    testWidgets('بلا مخزن: اللافتة وزرّ «مخزنٌ مشترك» ⇒ اختيار صفحة ⇒ الحفظ يرسل صاحبه والصفحتين — والتكرار يُعرض بأسمائه', (t) async {
      final server = await open(t)
        ..putReply = {
          'success': false, 'code': 'POOL_CONFLICT',
          'message': 'لا تنضمّ الصفحة قبل حلّ التكرار — أسماءٌ موجودة بالصفحتين: «راوتر Tenda F3»',
        };
      expect(find.textContaining('مخزون هذه الصفحة لها وحدها'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('sales-pool-manage')));
      await settle(t, seconds: 1);
      expect(_inSheet(find.text('صفحة الكرادة')), findsOneWidget);
      expect(_inSheet(find.textContaining('المبيعات غير مفعّلة لها')), findsOneWidget, reason: 'ايرث لنك بلا مبيعات');
      expect(_inSheet(find.text('صاحب المخزن')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('pool-page-speednet-iq:1429')));
      await settle(t, seconds: 1);
      expect(_inSheet(find.text('اجعل المخزون مشتركاً (2)')), findsOneWidget);
      await t.tap(_inSheet(find.text('اجعل المخزون مشتركاً (2)')));
      await settle(t, seconds: 2);
      expect(server.writes.length, 1);
      expect(server.writes.single.$1, 'PUT');
      expect(server.writes.single.$3, {'holder': 'P1', 'members': ['P1', 'speednet-iq:1429']});
      expect(find.byKey(const ValueKey('pool-error')), findsOneWidget);
      expect(_inSheet(find.textContaining('«راوتر Tenda F3»')), findsOneWidget, reason: 'رسالة الخادم بأسماء التكرار');
      expect(find.byType(DesignSheet), findsOneWidget, reason: 'تبقى النافذة مفتوحة للتصحيح');
    });

    testWidgets('مخزنٌ قائم: اللافتة بعدد الصفحات وصاحبه ⇒ «فكّ المخزن» بتأكيد ⇒ DELETE بصاحبه وتُغلق النافذة', (t) async {
      final server = await open(t, pool: {'holder': 'P1', 'members': ['P1', 'speednet-iq:1429', 'earthlink:153357']});
      expect(find.textContaining('المخزون مشترك بين 3 صفحات'), findsOneWidget);
      expect(find.textContaining('«هذه الصفحة»'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('sales-pool-manage')));
      await settle(t, seconds: 1);
      expect(_inSheet(find.text('حفظ التعديل')), findsOneWidget);
      expect(find.byKey(const ValueKey('pool-holder-speednet-iq:1429')), findsNothing, reason: 'صاحب مخزنٍ قائم لا يتغيّر هنا');
      await t.ensureVisible(find.byKey(const ValueKey('pool-dissolve')));
      await t.tap(find.byKey(const ValueKey('pool-dissolve')));
      await settle(t, seconds: 1);
      expect(server.writes, isEmpty, reason: 'التأكيد أوّلاً');
      await t.ensureVisible(find.byKey(const ValueKey('pool-dissolve-confirm')));
      await t.tap(find.byKey(const ValueKey('pool-dissolve-confirm')));
      await settle(t, seconds: 2);
      expect(server.writes.single.$1, 'DELETE');
      expect(server.writes.single.$2, contains('holder=P1'));
      expect(find.byType(DesignSheet), findsNothing);
      await settle(t, seconds: 4); // مؤقّت الإشعار
    });

    testWidgets('المفتاح مطفأ للحساب وبلا مخزن ⇒ لا لافتة ولا زرّ (الشاشة كما كانت)', (t) async {
      await open(t, enabled: false);
      expect(find.byKey(const ValueKey('sales-pool-banner')), findsNothing);
      expect(find.byKey(const ValueKey('sales-pool-manage')), findsNothing);
    });

    testWidgets('صفحةٌ بمخزنٍ قائم والمفتاح مطفأ لحسابها ⇒ اللافتة وحدها بلا زرّ', (t) async {
      await open(t, pool: {'holder': 'speednet-iq:1429', 'members': ['speednet-iq:1429', 'P1']}, enabled: false);
      expect(find.textContaining('المخزون مشترك بين 2 صفحات'), findsOneWidget);
      expect(find.byKey(const ValueKey('sales-pool-manage')), findsNothing);
    });
  });
}
