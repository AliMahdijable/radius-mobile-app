import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/screens/message_logs/message_logs_screen.dart';
import 'package:rad_mysvcs/screens/message_logs/message_logs_v2.dart';

import 'visual_perm/visual_perm_harness.dart';

/// صور مقترح «حالة الرسائل» (١٢ ديسمبر ٢٠٢٦) — قبل وبعد على **رسائل صفحة المالك ٢ الحقيقيّة**: ردّ الخادم نفسه
/// (`~/kits/sched_preview/msglogs.js 2 60` — استعلامه حرفاً + أسماء الساس) يُمرَّر ملفّاً بـ`--dart-define=MSGLOGS_JSON=<path>`
/// فلا تدخل بيانات المشتركين المستودع. أعداد المدد من الخادم أيضاً: اليوم 10، آخر 7 أيّام 72 (كلّها وصلت)، الكلّ 389 (فشلت 4).
/// بلا الملفّ ⇒ تُتخطّى.
const _jsonPath = String.fromEnvironment('MSGLOGS_JSON');
const _phone = VisualDevice('390', Size(390, 844), 3);
const _narrowDark = VisualDevice('320_dark', Size(320, 693), 3, dark: true);
final _now = DateTime(2026, 12, 12, 23, 40);

const _periodStats = <String, Map<String, int>>{
  'today': {'total': 10, 'sent': 10, 'pending': 0, 'failed': 0, 'cancelled': 0, 'processing': 0},
  'week': {'total': 72, 'sent': 72, 'pending': 0, 'failed': 0, 'cancelled': 0, 'processing': 0},
  'all': {'total': 389, 'sent': 385, 'pending': 0, 'failed': 4, 'cancelled': 0, 'processing': 0},
};

const _typeGroups = <String, Set<String>>{
  'activation': {'activation', 'activation_notice', 'activation_direct'},
  'extension': {'renewal', 'extension', 'extension_notice'},
  'renewal': {'renewal', 'extension', 'extension_notice'},
  'payment': {'payment', 'payment_confirmation'},
  'broadcast': {'broadcast', 'manual', ''},
};

class _LogsStub implements HttpClientAdapter {
  _LogsStub(this.inner, this.rows);
  final HttpClientAdapter inner;
  final List<Map<String, dynamic>> rows;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (o.method.toUpperCase() == 'GET' && o.path.startsWith('/api/whatsapp/message-logs/')) {
      final q = o.queryParameters;
      final status = '${q['status'] ?? 'all'}';
      final type = '${q['type'] ?? 'all'}';
      final from = q['dateFrom']?.toString();
      final page = int.tryParse('${q['page'] ?? 1}') ?? 1;
      final limit = int.tryParse('${q['limit'] ?? 50}') ?? 50;
      final failed = [for (final r in rows) if (r['_failedOnly'] == true) r];
      final main = [for (final r in rows) if (r['_failedOnly'] != true) r];
      var src = switch (status) {
        'failed' => failed,
        'sent' => [for (final r in main) if (r['status'] == 'sent') r],
        'pending' || 'processing' || 'cancelled' => <Map<String, dynamic>>[],
        _ => main,
      };
      if (type != 'all') {
        final g = _typeGroups[type] ?? {type};
        src = [for (final r in src) if (g.contains('${r['message_type'] ?? ''}')) r];
      }
      if (from != null) src = [for (final r in src) if ('${r['created_at']}'.compareTo('$from 00:00:00') >= 0) r];
      final key = from == null ? 'all' : (from.endsWith('-12') ? 'today' : 'week');
      final base = Map<String, int>.from(_periodStats[key]!);
      final stats = type != 'all'
          ? {'total': src.length, 'sent': src.where((r) => r['status'] == 'sent').length, 'pending': 0, 'failed': src.where((r) => r['status'] == 'failed').length, 'cancelled': 0, 'processing': 0}
          : status == 'all'
              ? base
              : {for (final e in base.entries) e.key: (e.key == status || e.key == 'total') ? base[status] ?? 0 : 0};
      final slice = src.skip((page - 1) * limit).take(limit).map((r) => Map<String, dynamic>.from(r)..remove('_failedOnly')).toList();
      return ResponseBody.fromString(jsonEncode({'success': true, 'messages': slice, 'stats': stats, 'total': stats['total']}), 200,
          headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

Future<void> _shot(WidgetTester t, String name, VisualDevice d) async {
  final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
  final png = await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: d.dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  final f = File('${visualOutDir()}/msglogs_${name}_${d.tag}.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(png!, flush: true);
  final ex = t.takeException();
  expect(ex, isNull, reason: 'استثناء في $name ${d.tag}:\n$ex');
}

Future<void> _tall(WidgetTester t, VisualDevice d, double h) async {
  t.view.physicalSize = Size(d.size.width, h) * d.dpr;
  await t.pump();
  await settle(t, seconds: 1);
}

void main() {
  final have = _jsonPath.isNotEmpty && File(_jsonPath).existsSync();
  late List<Map<String, dynamic>> rows;
  setUpAll(() async {
    await visualSetUpAll();
    final loader = FontLoader('ChannelGlyphs')..addFont(rootBundle.load('assets/fonts/channel_glyphs.ttf'));
    await loader.load();
    if (have) {
      final j = jsonDecode(File(_jsonPath).readAsStringSync()) as Map<String, dynamic>;
      rows = [for (final m in j['messages'] as List) Map<String, dynamic>.from(m as Map)];
    }
  });

  Future<void> up() async {
    final vs = await visualSetUp(s1bSasOwner);
    ApiClient.dio.httpClientAdapter = _LogsStub(vs, rows);
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 16));
    await visualTearDown();
    t.platformDispatcher.clearTextScaleFactorTestValue();
  }

  void shots(String name, VisualDevice d, Future<void> Function(WidgetTester t) body) {
    testWidgets('$name ${d.tag}', skip: !have, (t) async {
      debugDisableShadows = false;
      if (d.dark) t.platformDispatcher.textScaleFactorTestValue = 1.2;
      try {
        await body(t);
        await down(t);
      } finally {
        debugDisableShadows = true;
      }
    });
  }

  for (final d in [_phone, _narrowDark]) {
    final h = d.size.width < 360 ? 1500.0 : 1700.0;
    shots('قبل: حالة الرسائل', d, (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => const MessageLogsScreen());
      await settle(t, seconds: 3);
      await _tall(t, d, h);
      await _shot(t, '1_before', d);
    });

    shots('بعد: حالة الرسائل (7 أيام)', d, (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => MessageLogsV2Screen(now: () => _now));
      await settle(t, seconds: 3);
      await _tall(t, d, h);
      expect(find.byKey(const ValueKey('ml-summary')), findsOneWidget);
      await _shot(t, '2_after_week', d);
    });

    shots('قبل: الفاشلة', d, (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => const MessageLogsScreen());
      await settle(t, seconds: 3);
      await t.tap(find.text('فاشلة').last);
      await settle(t, seconds: 3);
      await _shot(t, '3_before_failed', d);
    });

    shots('بعد: الفاشلة (الكلّ)', d, (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => MessageLogsV2Screen(now: () => _now, initialPeriod: MlPeriod.all, initialStatus: 'failed'));
      await settle(t, seconds: 3);
      await _shot(t, '4_after_failed', d);
    });

    shots('بعد: ورقة النوع', d, (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => MessageLogsV2Screen(now: () => _now));
      await settle(t, seconds: 3);
      await t.tap(find.byKey(const ValueKey('ml-type')));
      await settle(t, seconds: 2);
      expect(find.byKey(const ValueKey('ml-type-sheet')), findsOneWidget);
      await _shot(t, '5_after_type_sheet', d);
    });
  }
}
