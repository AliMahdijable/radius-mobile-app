import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/screens/managers/managers_screen.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «المدراء» حين لا يجيب ساس الشركة (المالك ٢٩ نوفمبر: «اي سوي الرسائل الواضحة بالتطبيق هم»): الخادم (`93537cf`) يردّ 503
/// `SAS_UNREACHABLE` برسالته — كانت الشاشة تقول «لا يوجد مدراء» كأنّ القائمة فارغة. الآن نصّ الخادم و«إعادة المحاولة»؛ ورفضٌ بلا
/// رمز ساس (403) يبقى «لا يوجد مدراء» كما كان؛ ولا فيض من ٣٢٠ إلى ٤٨٠ بخطٍّ ×1.2.
const _downMsg = 'ساس الشركة لا يستجيب الآن — أعد المحاولة بعد قليل';

class _Srv implements HttpClientAdapter {
  _Srv(this.inner);
  final HttpClientAdapter inner;

  /// ردّ `/api/v2/managers/full`: 'down' (503 برمز الساس) · 'forbidden' (403 بلا رمز) · 'ok'.
  String mode = 'down';
  int fullCalls = 0;

  static ResponseBody _json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (o.method == 'GET' && o.path == '/api/v2/managers/full') {
      fullCalls++;
      return switch (mode) {
        'down' => _json(503, {'success': false, 'code': 'SAS_UNREACHABLE', 'message': _downMsg}),
        'forbidden' => _json(403, {'success': false, 'message': 'Forbidden'}),
        _ => _json(200, {
            'success': true,
            'data': [
              {'id': 31, 'username': 'ahmed_najaf', 'firstname': 'أحمد', 'lastname': 'كاظم', 'balance': 1250000, 'users_count': 184, 'enabled': 1},
            ],
            'total': 1,
          }),
      };
    }
    if (o.method == 'GET' && o.path == '/api/admin/manager-debts/summary') {
      return _json(200, {'success': true, 'data': {'per_debtor': []}});
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(visualSetUpAll);
  tearDown(visualTearDown);

  Future<_Srv> open(WidgetTester t, {required String mode, double width = 390, double scale = 1.0}) async {
    final inner = await visualSetUp(s1bSasOwner);
    final srv = _Srv(inner)..mode = mode;
    ApiClient.dio.httpClientAdapter = srv;
    BigSubscribersApi.reset();
    await pumpVisual(
      t,
      VisualDevice('', Size(width, 1700), 2),
      home: (_) => const ManagersScreen(),
      wrap: (child) => Builder(
        builder: (ctx) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)), child: child),
      ),
    );
    await settle(t, seconds: 3);
    return srv;
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('503 ⇒ نصّ الخادم و«إعادة المحاولة» لا «لا يوجد مدراء»؛ والإعادة تعرض القائمة', (t) async {
    final srv = await open(t, mode: 'down');
    expect(find.byKey(const ValueKey('mgr-load-error')), findsOneWidget);
    expect(find.text(_downMsg), findsOneWidget);
    expect(find.text('mgr.empty_none'.tr()), findsNothing, reason: 'القائمة لم تُقرأ — لا أنّها فارغة');
    expect(srv.fullCalls, 2, reason: 'ApiClient يعيد GET المرفوض بـ503 مرّةً قبل الرسالة');
    expect(t.takeException(), isNull);

    srv.mode = 'ok';
    await t.tap(find.byKey(const ValueKey('mgr-load-retry')));
    await settle(t, seconds: 2);
    expect(find.byKey(const ValueKey('mgr-load-error')), findsNothing);
    expect(find.byKey(const ValueKey('mgr-row-31')), findsOneWidget);
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('رفضٌ بلا رمز ساس (403) ⇒ «لا يوجد مدراء» كما كان — لا خطأ', (t) async {
    await open(t, mode: 'forbidden');
    expect(find.byKey(const ValueKey('mgr-load-error')), findsNothing);
    expect(find.text('mgr.empty_none'.tr()), findsOneWidget);
    await close(t);
  });

  for (final width in [320.0, 480.0]) {
    testWidgets('الخطأ @$width ×1.2: بلا فيض', (t) async {
      await open(t, mode: 'down', width: width, scale: 1.2);
      expect(find.text(_downMsg), findsOneWidget);
      expect(t.takeException(), isNull);
      await close(t);
    });
  }
}
