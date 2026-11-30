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
import 'package:rad_mysvcs/screens/more_modules_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/filter_chips_bar.dart';
import 'package:rad_mysvcs/services/employee_visibility.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «يرى سعر الباقة وكلفتها» (٣٠ نوفمبر — المالك: «كلفة الباقة والسعر المطلوب تكون من صلاحيه المدير اخفاءاها ع الموظف»):
/// الشاشات مرّتين — بعيون المدير، وبعيون موظّفٍ أطفأ عنه مديره السعر وحده. السعر لا يُخفيه الخادم (للشاشات كاليوزر)، فالردود كما هي.
/// تُكتب الصور حين يُعطى VISUAL_OUT وحده؛ وبلاه تبقى أسئلة الشاشة (لا سعر، «مخفي»، لا استثناء).
const _devices = [
  VisualDevice('390', Size(390, 844), 3),
  VisualDevice('390_dark', Size(390, 844), 3, dark: true),
];

const _empKeys = {
  'subscribers.view': true,
  'subscribers.activate': true,
  'subscribers.extend': true,
  'subscribers.pay_debt': true,
  'subscribers.send_whatsapp': true,
  'subscribers.view_activity': true,
  'packages.view': true,
  'discounts.view': true,
  'discounts.manage': true,
  'subscriber_prices.view': true,
  'subscriber_prices.manage': true,
  'notifications.view': true,
};

/// نافذة التفعيل: سعر الباقة 35,000 وخصمٌ 5,000 ⇒ 30,000، وسعر الشراء 21,000.
class _ActivationServer implements HttpClientAdapter {
  _ActivationServer(this.inner);
  final HttpClientAdapter inner;

  static const _activation = {
    'success': true,
    'data': {
      'idx': '3',
      'username': 'hussein77@najaf',
      'firstname': 'حسين',
      'lastname': 'عبد الأمير',
      'user_price': 35000,
      'base_price': 35000,
      'discount_amount': 5000,
      'price_after_discount': 30000,
      'price_source': 'normal',
      'profile_name': 'Plus',
      'profile_id': 7,
      'profile_duration': '30',
      'current_balance': -35000,
      'manager_balance': 1505000,
      'manager_cost': 21000,
      'activation_methods': {'credit': true, 'card': false},
      'cards': {'enabled': false},
    },
  };

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (o.path.endsWith('/activation-data')) {
      return ResponseBody.fromString(jsonEncode(_activation), 200, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> _shot(WidgetTester t, String name, VisualDevice d) async {
  final out = Platform.environment['VISUAL_OUT'];
  if (out == null || out.isEmpty) return;
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
  final png = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: d.dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final f = File('$out/empprice_${name}_${d.tag}.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(png!, flush: true);
}

Future<void> _up({required bool restricted}) async {
  final server = await visualSetUp(s1bSasOwner);
  ApiClient.dio.httpClientAdapter = _ActivationServer(server);
  if (restricted) {
    PermissionsService.debugSet(isEmployee: true, permissions: _empKeys, hidden: {'prices'});
  }
}

Future<void> _down(WidgetTester t) async {
  await t.pumpWidget(const SizedBox.shrink());
  await t.pump(const Duration(seconds: 4));
  await visualTearDown();
}

Subscriber _hussein() => Subscriber.fromJson(Map<String, dynamic>.from(fixtureSubscribers[2]));

void main() {
  setUpAll(visualSetUpAll);

  for (final restricted in [false, true]) {
    final who = restricted ? 'b_employee' : 'a_owner';
    for (final d in _devices) {
      if (!restricted && d.tag.contains('dark')) continue; // المدير مرجعٌ بالفاتح وحده

      testWidgets('المشتركون — $who ${d.tag}', (t) async {
        await _up(restricted: restricted);
        final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
        await pumpVisual(t, d, home: (_) => SubscribersScreen(filterCmd: cmd));
        await settle(t, seconds: 4);
        if (restricted) expect(Sees.prices, isFalse);
        await _shot(t, '1_subscribers_$who', d);
        expect(t.takeException(), isNull);
        await _down(t);
      });

      testWidgets('كرت المشترك — $who ${d.tag}', (t) async {
        await _up(restricted: restricted);
        await pumpVisual(t, d, home: (_) => SubscriberDetailScreen(sub: _hussein()));
        await settle(t, seconds: 4);
        if (restricted) {
          expect(find.textContaining('الباقة ·'), findsNothing, reason: 'الباقة بلا سعرها');
        }
        await _shot(t, '2_subscriber_$who', d);
        expect(t.takeException(), isNull);
        await _down(t);
      });

      testWidgets('نافذة التجديد — $who ${d.tag}', (t) async {
        await _up(restricted: restricted);
        final sub = _hussein();
        await pumpVisual(
          t,
          d,
          home: (c) =>
              Scaffold(body: Center(child: TextButton(onPressed: () => showActivateSheet(c, sub), child: const Text('افتح')))),
        );
        await settle(t, seconds: 1);
        await t.tap(find.text('افتح'));
        await settle(t, seconds: 3);
        if (restricted) {
          // «-5,000» لا «5,000»: الدين 35,000 ورصيد المدير 1,505,000 يحويانها نصّاً
          for (final p in ['30,000', '21,000', '-5,000']) {
            expect(find.textContaining(p), findsNothing, reason: '$p رقم سعرٍ أو كلفة');
          }
          expect(find.text(kHiddenWord), findsOneWidget, reason: 'بمكان المبلغ المطلوب');
        } else {
          expect(find.textContaining('30,000'), findsWidgets);
        }
        await _shot(t, '3_renew_$who', d);
        expect(t.takeException(), isNull);
        await _down(t);
      });

      testWidgets('قوائم أخرى — $who ${d.tag}', (t) async {
        await _up(restricted: restricted);
        await pumpVisual(t, d, home: (_) => const MoreModulesScreen());
        await settle(t, seconds: 3);
        await _shot(t, '4_more_$who', d);
        expect(t.takeException(), isNull);
        await _down(t);
      });
    }
  }
}
