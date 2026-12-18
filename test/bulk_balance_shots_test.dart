import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/bulk_activate_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/bulk_activate_sheet.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/theme/colors.dart';

import 'visual_perm/visual_perm_harness.dart';

/// صور ورقة «تجديد جماعي» بسطر الرصيد الجديد (١٨ ديسمبر — المالك: «شكد كلفة وشكد الرصيد وشكد متبقي واذا ميكفي
/// ميتحقق امر تفعيل»): يكفي · يكفي بعضهم · لا يكفي · بالسالب · موظّفٌ لا يرى الأسعار — بعرض 320 و480 وخطّ ×1.2،
/// ولا نصّ يُقصّ ولا فيضان. الصور إلى `VISUAL_OUT` (أو build/visual_perm المتجاهَل).
///
/// ⚠️ لا تفعيل: الخادم وهميّ، ولا يُضغط زرّ التجديد.

const _w320 = VisualDevice('_320d', Size(320, 640), 2, dark: true);
const _w480 = VisualDevice('_480', Size(480, 900), 2);

class _Srv implements HttpClientAdapter {
  _Srv(this.inner, this.data);
  final VisualServer inner;
  final Map<String, Object?> Function(String idx) data;

  static final _dataRe = RegExp(r'^/api/v2/subscribers/([^/]+)/activation-data$');

  static ResponseBody _json(int status, Object body) =>
      ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    final get = o.method.toUpperCase() == 'GET';
    if (get && o.path == BulkActivateApi.path) {
      return _json(200, {
        'success': true,
        'data': {
          'provider': 'sas4',
          'supported': true,
          'code': 'OK',
          'reason': null,
          'method': 'credit',
          'checked': true,
          'limits': {'max_batch': 100, 'prefetch_concurrency': 4, 'run_concurrency': 1},
        },
      });
    }
    final m = _dataRe.firstMatch(o.path);
    if (get && m != null) return _json(200, {'success': true, 'data': data(m.group(1)!)});
    if (!get && o.path.endsWith('/activate')) {
      throw StateError('لا تفعيل في اختبار الصور');
    }
    return inner.fetch(o, s, c);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

Map<String, Object?> Function(String) _data({required int balance, required int Function(String idx) cost}) =>
    (idx) => {
          'idx': idx,
          'username': 'u$idx',
          'user_price': cost(idx) + 15000,
          'price_after_discount': cost(idx) + 15000,
          'discount_amount': 0,
          'base_price': cost(idx) + 15000,
          'current_balance': 0,
          'manager_cost': cost(idx),
          'manager_balance': balance,
          'profile_name': 'Economy',
          'units': 1,
        };

List<Subscriber> _subs(int n) => [
      for (var i = 1; i <= n; i++)
        Subscriber.fromJson({
          'idx': '$i',
          'username': 'user$i@najaf',
          'firstname': 'مشترك',
          'lastname': 'رقم $i',
          'profile_name': 'Economy',
          'profile_id': 7,
          'expiration': '2026-12-16 00:00:00',
          'enabled': 1,
        }),
    ];

void main() {
  setUpAll(visualSetUpAll);

  final cases = <(String, Map<String, Object?> Function(String), bool)>[
    ('enough', _data(balance: 2000000, cost: (_) => 350000), false),
    ('partial', _data(balance: 750000, cost: (_) => 350000), false),
    ('none', _data(balance: 150000, cost: (_) => 350000), false),
    ('first', _data(balance: 400000, cost: (i) => i == '1' ? 1250000 : 350000), false),
    ('negative', _data(balance: -110378803, cost: (_) => 1250000), false),
    ('employee', _data(balance: 750000, cost: (_) => 350000), true),
  ];

  for (final d in [_w320, _w480]) {
    for (final (name, data, employee) in cases) {
      testWidgets('صورة ${d.tag} $name: سطر الرصيد بلا قصٍّ ولا فيضان (×1.2)', (t) async {
        final inner = await visualSetUp(s1bSasOwner);
        BulkActivateApi.reset();
        ApiClient.dio.httpClientAdapter = _Srv(inner, data);
        if (employee) {
          PermissionsService.debugSet(
            isEmployee: true,
            permissions: const {'subscribers.view': true, 'subscribers.activate': true},
            hidden: const {'prices'},
          );
        }
        t.platformDispatcher.textScaleFactorTestValue = 1.2;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpVisual(t, d,
            home: (_) => Scaffold(
                  backgroundColor: AppColors.bg,
                  body: Builder(
                    builder: (c) => Center(
                      child: TextButton(
                        onPressed: () => showBulkActivateSheet(c, subs: _subs(3)),
                        child: const Text('افتح'),
                      ),
                    ),
                  ),
                ));
        await settle(t, seconds: 1);
        await t.tap(find.text('افتح'));
        await settle(t, seconds: 2);
        expect(find.byKey(const ValueKey('bulk-preflight')), findsOneWidget);
        // لا نصّ مقصوص داخل سطر الرصيد.
        for (final p in t.renderObjectList<RenderParagraph>(find.descendant(
            of: find.byKey(const ValueKey('bulk-preflight')), matching: find.byType(RichText)))) {
          expect(p.didExceedMaxLines, isFalse, reason: 'نصٌّ مقصوص: ${p.text.toPlainText()}');
        }
        await shoot(t, s1bSasOwner, 'bulk_balance_$name', d, inner);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 8));
        BulkActivateApi.reset();
        if (employee) PermissionsService.debugReset();
        await visualTearDown();
      });
    }
  }
}
