import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/pay_offers_strip.dart';
import 'package:rad_mysvcs/services/active_company.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «عرض الشهرين الخاص» (فايبر الجزيرة، ٢ ديسمبر) — لقطاتٌ للمراجعة: شريط الطلبات وقائمتها، ونافذة الموافقة (أعلاها، وطرق الدفع،
/// والمحفظة لا تكفي) بعرض ٣٢٠ بخطٍّ ١٫٢ و٣٩٠ داكناً و٤٨٠. بياناتٌ تجريبيّة وحدها. ولا استثناء رسمٍ (فيضٌ/نصٌّ مسحوق) في أيٍّ منها.
/// المخرجات: VISUAL_OUT (أو build/visual_perm المُتجاهَل بgit).
const _devices = [
  VisualDevice('320_x1.2', Size(320, 760), 3),
  VisualDevice('390_dark', Size(390, 844), 3, dark: true),
  VisualDevice('480', Size(480, 960), 2),
];

Future<void> _shot(WidgetTester t, String name, VisualDevice d) async {
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
  final png = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: d.dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final f = File('${visualOutDir()}/offers_${name}_${d.tag}.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(png!, flush: true);
  final ex = t.takeException();
  expect(ex, isNull, reason: 'استثناء في $name ${d.tag}:\n$ex');
}

void _scale(WidgetTester t, VisualDevice d) {
  if (!d.tag.contains('x1.2')) return;
  t.platformDispatcher.textScaleFactorTestValue = 1.2;
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
}

void main() {
  setUpAll(visualSetUpAll);

  final sub = Subscriber.fromJson({
    'idx': '5101',
    'username': 'sub_offer_1',
    'firstname': 'احمد',
    'lastname': 'علي',
    'profile_id': 197,
    'profile_name': 'Speed Plus',
  });

  for (final d in _devices) {
    testWidgets('نافذة الموافقة ${d.tag}', (t) async {
      _scale(t, d);
      await visualSetUp(s1bSasOwner);
      for (final enough in [true, false]) {
        ApiClient.dio.httpClientAdapter = _OffersServer(enough: enough);
        await pumpVisual(
          t,
          d,
          home: (_) => Scaffold(
            body: Builder(
              builder: (c) => Center(
                child: TextButton(onPressed: () => showActivateSheet(c, sub, offerId: '69931'), child: const Text('open')),
              ),
            ),
          ),
        );
        await settle(t, seconds: 1);
        await t.tap(find.text('open'));
        await settle(t, seconds: 2);
        await _shot(t, enough ? '01_sheet_top' : '03_sheet_short', d);
        if (enough) {
          await t.ensureVisible(find.text('دين').last);
          await settle(t, seconds: 1);
          await _shot(t, '02_sheet_pay', d);
        }
        await t.pumpWidget(const SizedBox.shrink());
        await t.pump(const Duration(seconds: 4));
      }
      await visualTearDown();
    });

    testWidgets('الشريط وقائمته ${d.tag}', (t) async {
      _scale(t, d);
      await visualSetUp(s1bSasOwner);
      await ActiveCompany.saveFromLogin(
        sasUrl: 'https://ftth.example',
        adminId: 'ftth:1460',
        loginUsername: 'admin@demo',
        adminUsername: 'admin@demo',
        isEmployee: false,
        label: 'فايبر الجزيرة',
        sasCode: 'ftth',
      );
      ApiClient.dio.httpClientAdapter = _OffersServer(enough: true);
      await pumpVisual(
        t,
        d,
        home: (_) => const Scaffold(
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [PayOffersStrip(), Expanded(child: Center(child: Text('قائمة المشتركين')))],
            ),
          ),
        ),
      );
      await settle(t, seconds: 2);
      await _shot(t, '04_strip', d);
      await t.tap(find.byKey(const ValueKey('pay-offers-strip')));
      await settle(t, seconds: 2);
      await _shot(t, '05_list', d);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 4));
      await visualTearDown();
    });
  }
}

/// خادمٌ وهميّ بعقد الخادم الحقيقيّ (21f010a).
class _OffersServer implements HttpClientAdapter {
  _OffersServer({required this.enough});
  final bool enough;

  static const _items = [
    {
      'id': '69931', 'username': 'sub_offer_1', 'offer_name': 'عرض الشهرين الخاص', 'offer_type': 'عرض خاص', 'amount': 35000,
      'months': 2, 'expires_at': '2026-12-02 21:05', 'created_at': '2026-12-01 21:05', 'idx': '5101', 'name': 'احمد علي',
      'profile_name': 'Speed Plus', 'expiration': '2026-11-30 10:00:00',
    },
    {
      'id': '69932', 'username': 'sub_offer_2', 'offer_name': 'عرض الشهرين الخاص', 'offer_type': 'عرض خاص', 'amount': 35000,
      'months': 2, 'expires_at': '2026-12-02 22:40', 'created_at': '2026-12-01 22:40', 'idx': null, 'name': null,
      'profile_name': null, 'expiration': null,
    },
  ];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final bal = enough ? 35700 : 700;
    final Map<String, dynamic> body;
    if (options.path.endsWith('/activation-data')) {
      body = {
        'success': true,
        'data': {
          'user_price': 35000, 'base_price': 35000, 'price_after_discount': 35000, 'discount_amount': 0, 'first_discount': 0,
          'price_source': 'offer', 'profile_name': 'Speed Plus', 'profile_id': 197, 'profile_duration': '30', 'current_balance': 0,
          'manager_balance': bal, 'manager_cost': 35000,
          'activation_methods': {'credit': true, 'card': false},
          'cards': {'enabled': false, 'profile_id': 197, 'profile_name': 'Speed Plus', 'available': null},
          'pay_rail': {
            'on': true, 'ok': true, 'offer': true, 'balance': bal, 'amount': 35000, 'option': null, 'options': <Object>[],
            'own_cards': null, 'requires_otp': false, 'loan_available': false, 'external_card': false,
          },
          'pay_offer': {
            'id': '69931', 'name': 'عرض الشهرين الخاص', 'type': 'عرض خاص', 'amount': 35000, 'months': 2,
            'expires_at': '2026-12-02 21:05', 'created_at': '2026-12-01 21:05', 'balance_enough': enough,
          },
        },
      };
    } else if (options.path == '/api/v2/pay-offers') {
      body = {'success': true, 'data': {'on': true, 'items': _items}};
    } else {
      body = {'success': true, 'data': <String, dynamic>{}};
    }
    return ResponseBody.fromString(jsonEncode(body), 200, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}
