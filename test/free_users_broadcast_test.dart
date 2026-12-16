import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/api/free_users_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/screens/broadcast/broadcast_screen.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «التبليغ الجماعي بتاريخ الفري» (١٦ ديسمبر — المالك: «اي سوّي التبليغ الجماعي هم بتاريخ الفري»): فئات «الفعّالون/منتهي الصلاحية/
/// قرب الانتهاء» وعدّاداتها بانتهاء يوزر الفري كما يُعرض («مدفوع حتى»)، كاختيار الخادم لنطاق «الكلّ» (shownList)؛ والقائمة تُرسل
/// يوزرات المشتركين أنفسهم. بلا قسم الفري كما كانت حرفاً.
class _Server implements HttpClientAdapter {
  _Server(this.inner, this.rows);
  final HttpClientAdapter inner;
  final List<Map<String, Object?>> rows;
  final requests = <RequestOptions>[];

  List<Map<String, dynamic>> sends() => [
        for (final r in requests)
          if (r.method == 'POST' && r.path == '/api/whatsapp/broadcast') Map<String, dynamic>.from(r.data as Map),
      ];

  static ResponseBody _json(int status, Object body) =>
      ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(o);
    final p = o.path;
    if (o.method == 'POST' && p == '/api/whatsapp/broadcast') {
      return _json(200, {'success': true, 'message': 'تمت إضافة رسائل', 'summary': {'queued': 2, 'excludedHighRisk': 0}});
    }
    if (o.method == 'POST' && p == '/api/v2/whatsapp/bulk-risk') {
      return _json(200, {'success': true, 'total': 0, 'noInbound': 0, 'highRisk': 0});
    }
    if (o.method == 'GET' && p.startsWith('/api/whatsapp/send-scope/')) {
      return _json(200, {'success': true, 'sendToAll': true, 'subManagers': const []});
    }
    if (o.method == 'GET' && p == '/api/whatsapp/broadcast/channels') {
      return _json(200, {'success': true, 'app': {'enabled': false}, 'reach': const {'telegram': 13}, 'locks': const {}});
    }
    if (o.method == 'GET' && p == '/api/whatsapp/broadcast/debt-filter') {
      return _json(404, {'success': false});
    }
    if (o.method == 'GET' && p == '/api/v2/subscribers' && o.queryParameters['page'] == null) {
      return _json(200, {'success': true, 'data': rows});
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}

String _two(int n) => n.toString().padLeft(2, '0');
String _sas(DateTime t) => '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}:00';

/// ساعة بغداد الجداريّة الآن (تاريخ الساس يُقرأ بها).
DateTime _wall() {
  final b = DateTime.now().toUtc().add(const Duration(hours: 3));
  return DateTime(b.year, b.month, b.day, b.hour, b.minute);
}

Map<String, Object?> _row(String idx, String u, String expiration, String phone) => {
      'idx': idx,
      'username': u,
      'firstname': u,
      'lastname': '',
      'phone': phone,
      'profile_name': 'Economy',
      'profile_id': 7,
      'expiration': expiration,
      'online_status': 0,
      'enabled': 1,
    };

List<Map<String, Object?>> _rows() => [
      _row('501', 'free.exp@x', '2099-01-01 10:00:00', '07701110001'), // مدفوعٌ حتى قبل يومين ⇒ منتهٍ
      _row('502', 'free.soon@x', '2099-01-01 10:00:00', '07701110002'), // مدفوعٌ حتى بعد ٣٠ ساعة ⇒ قرب الانتهاء
      _row('503', 'free.pend@x', '2099-01-01 10:00:00', '07701110003'), // بانتظار البيع ⇒ لا فعّال ولا منتهٍ ولا قريب
      _row('504', 'free.comp@x', '2020-01-01 10:00:00', '07701110004'), // منتهٍ بالشركة ومدفوعٌ لبعد ٢٠ يوماً ⇒ فعّال
      _row('505', 'plain.far@x', '2030-01-01 10:00:00', '07701110005'),
      _row('506', 'plain.gone@x', '2020-01-01 10:00:00', '07701110006'),
    ];

FreeList _free() {
  final w = _wall();
  Map<String, Object?> it(String idx, String u, DateTime? paid) => {
        'id': int.parse(idx),
        'idx': idx,
        'username': u,
        'sub_name': 'حامل',
        'price': 15000,
        'state': paid == null ? 'pending' : (paid.isBefore(w) ? 'expired' : 'active'),
        'paid_until': paid == null ? null : _sas(paid),
        'minutes_left': paid?.difference(w).inMinutes,
        'sas_enabled': 1,
        'fail_count': 0,
        'until_min': '2027-01-01',
        'until_max': '2027-12-01',
      };
  return FreeList.fromJson({
    'success': true,
    'enabled': true,
    'family': 'sas4',
    'items': [
      it('501', 'free.exp@x', w.subtract(const Duration(days: 2))),
      it('502', 'free.soon@x', w.add(const Duration(hours: 30))),
      it('503', 'free.pend@x', null),
      it('504', 'free.comp@x', w.add(const Duration(days: 20))),
    ],
    'summary': {'active': 2, 'expired': 1, 'pending': 1, 'ending_soon': 1},
  })!;
}

const _p390 = VisualDevice('', Size(390, 1600), 3);

/// العدد الظاهر على بطاقة الفئة [label].
String? _countOn(WidgetTester t, String label) {
  final card = find.ancestor(of: find.text(label), matching: find.byType(InkWell)).first;
  for (final w in t.widgetList<Text>(find.descendant(of: card, matching: find.byType(Text)))) {
    final d = w.data ?? '';
    if (RegExp(r'^\d+$').hasMatch(d)) return d;
  }
  return null;
}

void main() {
  setUpAll(visualSetUpAll);
  tearDown(FreeUsersState.reset);

  Future<_Server> open(WidgetTester t, {bool free = true}) async {
    final inner = await visualSetUp(s1bSasOwner);
    final srv = _Server(inner, _rows());
    ApiClient.dio.httpClientAdapter = srv;
    BigSubscribersApi.reset();
    SubscribersApi.clearAllCaches();
    if (free) FreeUsersState.seen(_free());
    await pumpVisual(t, _p390, home: (_) => const BroadcastScreen());
    await settle(t, seconds: 2);
    return srv;
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
    await visualTearDown();
    BigSubscribersApi.reset();
  }

  testWidgets('العدّادات بـ«مدفوع حتى»: الفعّالون 3 · منتهي 2 · قرب الانتهاء 1 — وزوال قائمة الفري يعيدها لتاريخ الشركة بلا طلب', (t) async {
    final srv = await open(t);
    expect(_countOn(t, 'كل المشتركين'), '6');
    expect(_countOn(t, 'الفعّالون'), '3', reason: 'free.soon + free.comp + plain.far — لا المنتهي بالفري ولا بانتظار البيع');
    expect(_countOn(t, 'منتهي الصلاحية'), '2', reason: 'free.exp + plain.gone — لا free.comp المدفوع');
    expect(_countOn(t, 'قرب الانتهاء (3 أيام)'), '1', reason: 'free.soon');
    // قائمة الفئة نفسها («الكلّ (N)» بنطاق الإرسال) بالقاعدة نفسها
    for (final (label, n) in [('الفعّالون', 3), ('منتهي الصلاحية', 2), ('قرب الانتهاء (3 أيام)', 1)]) {
      await t.ensureVisible(find.text(label));
      await t.tap(find.text(label));
      await settle(t);
      expect(find.text('الكلّ ($n)'), findsOneWidget, reason: label);
    }
    final listCalls = srv.requests.where((r) => r.path == '/api/v2/subscribers').length;

    FreeUsersState.reset();
    await settle(t);
    expect(_countOn(t, 'الفعّالون'), '4', reason: 'بتاريخ الشركة: free.exp + free.soon + free.pend + plain.far');
    expect(_countOn(t, 'منتهي الصلاحية'), '2', reason: 'free.comp + plain.gone');
    expect(_countOn(t, 'قرب الانتهاء (3 أيام)'), '0');
    expect(srv.requests.where((r) => r.path == '/api/v2/subscribers').length, listCalls, reason: 'بلا طلب قائمةٍ ثانٍ');
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('«منتهي الصلاحية» للكلّ: النوع expired والخادم يختار؛ و«أختار بنفسي»: يوزر الفري المنتهي بقائمة الاختيار ويُرسَل بيوزره', (t) async {
    final srv = await open(t);
    await t.tap(find.text('منتهي الصلاحية'));
    await settle(t);
    // «أختار بنفسي» يعرض قائمة الفئة: المنتهي بالفري فيها، والمدفوع (free.comp) ليس فيها
    await t.ensureVisible(find.text('أختار بنفسي').first);
    await t.tap(find.text('أختار بنفسي').first);
    await settle(t);
    expect(find.text('free.exp@x'), findsWidgets);
    expect(find.text('plain.gone@x'), findsWidgets);
    expect(find.text('free.comp@x'), findsNothing);
    await t.tap(find.text('free.exp@x').first);
    await settle(t);
    await t.enterText(find.byType(TextField).last, 'جدّد اشتراكك');
    await settle(t);
    await t.tap(find.byKey(const ValueKey('broadcast-send')));
    await settle(t);
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('إرسال')));
    await settle(t, seconds: 2);
    final send = srv.sends().single;
    expect(send['type'], 'expired');
    expect(send['targetUsernames'], ['free.exp@x'], reason: 'يوزر المشترك نفسه');
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('بلا قسم الفري: كما كان حرفاً', (t) async {
    await open(t, free: false);
    expect(_countOn(t, 'الفعّالون'), '4');
    expect(_countOn(t, 'منتهي الصلاحية'), '2');
    expect(_countOn(t, 'قرب الانتهاء (3 أيام)'), '0');
    expect(t.takeException(), isNull);
    await close(t);
  });
}
