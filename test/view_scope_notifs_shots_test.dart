// لقطات «نطاق العرض» قبل/بعد «إخفاء إشعاراته» (١٣ ديسمبر ٢٠٢٦) — «قبل» = المفتاح مطفأ للصفحة (الشاشة كما كانت حرفاً)،
// «بعد» = مفتوح. ٣٩٠ فاتحاً وداكناً، ٣٢٠ بخطٍّ ١٫٢، والإنجليزيّ ٣٢٠ — ويُفشل على أيّ قصٍّ أو فيضان.
//   flutter test test/view_scope_notifs_shots_test.dart --dart-define=VISUAL_OUT=<dir>
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/screens/view_scope_screen.dart';

import 'visual_perm/visual_perm_harness.dart';

const _devices = [
  VisualDevice('390', Size(390, 844), 3),
  VisualDevice('390_dark', Size(390, 844), 3, dark: true),
  VisualDevice('320_x1.2', Size(320, 760), 3),
];

class _Server implements HttpClientAdapter {
  _Server(this.inner, {required this.notifHide});
  final HttpClientAdapter inner;
  final bool notifHide;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    if (o.uri.path == '/api/admin/view-scope') {
      return ResponseBody.fromString(
          jsonEncode({
            'success': true,
            'managers': [
              {'username': 'ali.najaf', 'hideDebts': false, 'hideSubscribers': false, 'hideNotifications': true},
              {'username': 'abbas.kufa', 'hideDebts': true, 'hideSubscribers': true, 'hideNotifications': true},
              {'username': 'hussein.karbala_tower2', 'hideDebts': false, 'hideSubscribers': false, 'hideNotifications': false},
            ],
            'hiddenCount': 1,
            'notifHide': notifHide,
            'sections': [
              for (final k in ['subscribers', 'wallet', 'revenue']) {'key': k, 'hidden': false},
            ],
          }),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          });
    }
    return inner.fetch(o, s, c);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> _shot(WidgetTester t, String name, VisualDevice d) async {
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
  final png = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: d.dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final f = File('${visualOutDir()}/vsnotif_${name}_${d.tag}.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(png!, flush: true);
  final ex = t.takeException();
  expect(ex, isNull, reason: 'استثناء في $name ${d.tag}:\n$ex');
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  setUpAll(visualSetUpAll);

  for (final d in _devices) {
    for (final on in [false, true]) {
      testWidgets('${on ? 'بعد' : 'قبل'} ${d.tag}', (t) async {
        if (d.tag.contains('x1.2')) {
          t.platformDispatcher.textScaleFactorTestValue = 1.2;
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        }
        final inner = await t.runAsync(() => visualSetUp(s1bSasOwner));
        ApiClient.dio.httpClientAdapter = _Server(inner!, notifHide: on);
        await pumpVisual(t, d, home: (_) => const ViewScopeScreen());
        await _settle(t);
        expect(find.text('إخفاء إشعاراته'), on ? findsNWidgets(3) : findsNothing);
        await _shot(t, on ? 'after' : 'before', d);
        await t.runAsync(visualTearDown);
      });
    }
  }

  testWidgets('الإنجليزيّ ٣٢٠ بعد', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    AppLang.code = 'en';
    addTearDown(() => AppLang.code = 'ar');
    const d = VisualDevice('320_en', Size(320, 760), 3);
    final inner = await t.runAsync(() => visualSetUp(s1bSasOwner));
    ApiClient.dio.httpClientAdapter = _Server(inner!, notifHide: true);
    await pumpVisual(t, d, home: (_) => const ViewScopeScreen(), startLocale: const Locale('en'));
    await _settle(t);
    // ٣٢٠ بخطٍّ ١٫٢: البطاقة الثالثة تحت الطيّة (القائمة تبني الظاهر وحده)
    expect(find.text('Hide their notifications'), findsWidgets);
    await _shot(t, 'after', d);
    await t.runAsync(visualTearDown);
  });
}
