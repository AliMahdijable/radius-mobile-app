import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/api/broadcast_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/models/whatsapp_schedule.dart';
import 'package:rad_mysvcs/screens/broadcast/broadcast_screen.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «استثنِ من سدّد خلال N يوم» بتحديد المدينين (٥ ديسمبر — المالك: «يكدر يفلتر الي سددو وبقى عليهم دين … النظام يسثنيهم»، ثمّ «توكل»
/// على «بشرط سدّد على الأقلّ» نسبةً من دينه). الخادم وهميّ بعقد whatsapp/broadcastDebtFilter (capability v4 + statsBody بـpaidOut/
/// paidList): الطلبات تُسجَّل لتُثبت ما يُرسَل حرفاً. ولقطات النشر لكلّ حالة (VISUAL_OUT، فاتحاً وداكناً، 1290×2796).
class _PaidServer implements HttpClientAdapter {
  _PaidServer(this.inner, {this.paid = true});
  final HttpClientAdapter inner;
  final bool paid;
  final requests = <RequestOptions>[];

  List<Map<String, dynamic>> previews() => [
        for (final r in requests)
          if (r.method == 'POST' && r.path == '/api/whatsapp/broadcast' && (r.data as Map)['dryRun'] == true) Map<String, dynamic>.from(r.data as Map),
      ];

  static ResponseBody _json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  static const _kept = [
    {'username': 'hussein77@najaf', 'name': 'حسين عبد الأمير', 'debt': 61000, 'days': 32, 'legacy': false},
    {'username': 'haider.s@najaf', 'name': 'حيدر سالم', 'debt': 52000, 'days': 18, 'legacy': false},
    {'username': 'ali1@najaf', 'name': 'علي حسن الموسوي', 'debt': 35000, 'days': 9, 'legacy': false},
    {'username': 'kareem.t@najaf', 'name': 'كريم طالب', 'debt': 20000, 'days': 4, 'legacy': false},
  ];
  static const _paidRows = [
    {'username': 'zainab.k@najaf', 'name': 'زينب كاظم', 'debt': 35000, 'paid': 40000, 'pct': 53, 'at': '2026-12-05T08:30:00.000Z'},
    {'username': 'maryam90@najaf', 'name': 'مريم جاسم', 'debt': 65000, 'paid': 15000, 'pct': 18, 'at': '2026-12-04T11:00:00.000Z'},
    {'username': 'abbas.r@najaf', 'name': 'عبّاس رضا', 'debt': 95000, 'paid': 50000, 'pct': 34, 'at': '2026-12-03T22:10:00.000Z'},
  ];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(o);
    final p = o.path;
    if (o.method == 'GET' && p == '/api/whatsapp/broadcast/debt-filter') {
      return _json(200, {
        'success': true,
        'debtFilter': {
          'version': paid ? 4 : 3, 'amount': true, 'age': true, 'ageMeaning': 'oldest_unpaid', 'telegram': true, 'bigPreview': 'async',
          'presets': [7, 15, 30, 60, 90], 'maxAgeDays': 3650, 'maxAmount': 10000000000, 'previewRequired': true,
          if (paid) ...{'paid': true, 'paidPresets': [1, 2, 3, 7, 14], 'paidPctPresets': [25, 50], 'maxPaidDays': 60},
        },
      });
    }
    if (o.method == 'POST' && p == '/api/whatsapp/broadcast') {
      final b = Map<String, dynamic>.from(o.data as Map);
      if (b['dryRun'] == true) {
        final df = b['debtFilter'] is Map ? Map<String, dynamic>.from(b['debtFilter'] as Map) : const <String, dynamic>{};
        final days = df['paidWithinDays'];
        final minPct = df['paidMinPct'] as int?;
        final out = days == null ? const <Map<String, Object>>[] : [for (final r in _paidRows) if (minPct == null || (r['pct'] as int) >= minPct) r];
        final outU = {for (final r in out) r['username']};
        final kept = [..._kept, for (final r in _paidRows) if (!outU.contains(r['username'])) {'username': r['username'], 'name': r['name'], 'debt': r['debt'], 'days': 6, 'legacy': false}];
        return _json(200, {
          'success': true, 'dryRun': true, 'mode': 'debtors', 'count': kept.length, 'audience': kept.length,
          'excludedHighRisk': 0, 'deduped': 0, 'rows': kept, 'truncated': false, 'audienceKey': 'p${kept.length}'.padRight(32, '0'), 'missing': 0,
          'debt_sum': kept.fold<num>(0, (a, r) => a + (r['debt'] as num)),
          'debtFilter': {
            'summary': 'x', 'considered': 7, 'kept': kept.length, 'amountOut': 0, 'ageOut': 0, 'unknownAge': 0, 'legacy': 0,
            if (days != null) ...{'paidOut': out.length, 'paidUnknown': 0, 'paidList': out, 'paidListTruncated': false},
          },
        });
      }
      return _json(200, {'success': true, 'message': 'تمت إضافة رسائل', 'summary': {'queued': 4, 'excludedHighRisk': 0}});
    }
    if (o.method == 'POST' && p == '/api/v2/whatsapp/bulk-risk') return _json(200, {'success': true, 'total': 0, 'noInbound': 0, 'highRisk': 0});
    if (o.method == 'GET' && p.startsWith('/api/whatsapp/send-scope/')) return _json(200, {'success': true, 'sendToAll': true, 'subManagers': []});
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}

Future<_PaidServer> _up(WidgetTester t, VisualDevice d, {bool paid = true}) async {
  final inner = await visualSetUp(s1bSasOwner);
  final srv = _PaidServer(inner, paid: paid);
  ApiClient.dio.httpClientAdapter = srv;
  BigSubscribersApi.reset();
  SubscribersApi.clearAllCaches();
  await pumpVisual(t, d, home: (_) => const BroadcastScreen());
  await settle(t, seconds: 2);
  await t.tap(find.text('المدينون'));
  await settle(t);
  return srv;
}

Future<void> _down(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 1));
  await visualTearDown();
  BigSubscribersApi.reset();
}

Future<void> _tapKey(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await settle(t, seconds: 2);
}

const _tall = VisualDevice('', Size(390, 2400), 3);

void main() {
  setUpAll(visualSetUpAll);

  group('النموذج', () {
    test('DebtFilter: المدّة والنسبة بالجسم (النسبة مع المدّة وحدها)، والفعّال، والخطأ، والوصف كالخادم', () {
      const f = DebtFilter(paidWithinDays: 3, paidMinPct: 50);
      expect(f.active, isTrue);
      expect(f.toJson(), {'paidWithinDays': 3, 'paidMinPct': 50});
      expect(const DebtFilter(paidMinPct: 50).toJson(), isEmpty, reason: 'نسبةٌ بلا مدّة لا تُرسَل');
      expect(const DebtFilter(paidMinPct: 50).active, isFalse);
      expect(const DebtFilter(minAmount: 5000, paidWithinDays: 1).toJson(), {'minAmount': 5000, 'paidWithinDays': 1});
      expect(const DebtFilter(paidWithinDays: 61).problem(), isNotNull);
      expect(const DebtFilter(paidWithinDays: 0).problem(), isNotNull);
      expect(const DebtFilter(paidWithinDays: 3, paidMinPct: 101).problem(), isNotNull);
      expect(const DebtFilter(paidWithinDays: 3, paidMinPct: 50).problem(), isNull);
      expect(DebtFilter.paidPhrase(1, null), 'سدّد اليوم');
      expect(DebtFilter.paidPhrase(3, 50), 'سدّد 50% من دينه فأكثر خلال آخر 3 أيام');
      expect(const DebtFilter(paidWithinDays: 2).describe(), 'بلا من سدّد خلال آخر يومين');
      expect(const DebtFilter(paidWithinDays: 2, paidMinPct: 25), const DebtFilter(paidWithinDays: 2, paidMinPct: 25));
      expect(const DebtFilter(paidWithinDays: 2) == const DebtFilter(paidWithinDays: 3), isFalse);
      expect(const DebtFilter(paidWithinDays: 2).copyWith(paidMinPct: () => 25), const DebtFilter(paidWithinDays: 2, paidMinPct: 25));
    });

    test('القدرة والمعاينة: paid وخياراته من الخادم، وغيابها = لا قسم؛ والمستثنون بأرقامهم ويومهم', () {
      final on = DebtFilterCapability.fromJson({
        'amount': true, 'age': true, 'presets': [7], 'paid': true, 'paidPresets': [1, 3], 'paidPctPresets': [25], 'maxPaidDays': 30,
      })!;
      expect(on.paid, isTrue);
      expect(on.paidPresets, [1, 3]);
      expect(on.paidPctPresets, [25]);
      expect(on.maxPaidDays, 30);
      final old = DebtFilterCapability.fromJson({'amount': true, 'age': true, 'presets': [7]})!;
      expect(old.paid, isFalse);
      final pv = BroadcastPreview.fromJson({
        'count': 4, 'audience': 4, 'rows': [],
        'debtFilter': {'paidOut': 2, 'paidUnknown': 1, 'paidListTruncated': true, 'paidList': [
          {'username': 'u1', 'name': ' ', 'debt': 35000, 'paid': '40000.00', 'pct': 53, 'at': '2026-12-05T08:30:00.000Z'},
          'x',
        ]},
      });
      expect(pv.paidOut, 2);
      expect(pv.paidUnknown, 1);
      expect(pv.paidListTruncated, isTrue);
      expect(pv.paidList.single.name, isNull);
      expect(pv.paidList.single.paid, 40000);
      expect(pv.paidList.single.at, DateTime.utc(2026, 12, 5, 8, 30));
      expect(BroadcastPreview.fromJson({'count': 1, 'audience': 1}).paidList, isEmpty);
      expect(const BroadcastPreview.pendingOf('…').paidOut, 0);
    });

    test('الجدولة: المحفوظ يحمل المدّة والنسبة', () {
      final s = WhatsAppSchedule.fromJson({
        'id': 1, 'admin_id': '2251', 'schedule_type': 'debt_reminder', 'scheduled_time': '10:00:00', 'active_days': '[0,1,2]',
        'debt_filter': {'paidWithinDays': 3, 'paidMinPct': 25, 'minAmount': 5000, 'x': 9},
      });
      expect(s.debtFilter, {'minAmount': 5000, 'paidWithinDays': 3, 'paidMinPct': 25});
    });
  });

  group('التبليغات — «استثنِ من سدّد خلال»', () {
    testWidgets('المدّة ⇒ المعاينة بها و«استُثني N» وقائمة المستثنين؛ النسبة ⇒ تُرسَل معها؛ «لا» يمسح', (t) async {
      final srv = await _up(t, _tall);
      expect(find.byKey(const ValueKey('df-paid-section')), findsOneWidget);
      expect(find.byKey(const ValueKey('df-pct-any')), findsNothing, reason: 'النسبة تحت المدّة حين تُختار');
      await _tapKey(t, 'df-paid-2');
      expect(srv.previews().last['debtFilter'], {'paidWithinDays': 2});
      expect(find.text('استُثني 3 سدّدوا مؤخّراً — عرض المستثنين'), findsOneWidget);
      expect(find.text('يخرج من سدّد خلال آخر يومين — والباقون يصلهم التذكير'), findsOneWidget);
      await _tapKey(t, 'df-paid-out-toggle');
      expect(find.byKey(const ValueKey('df-paid-out-list')), findsOneWidget);
      expect(find.text('زينب كاظم'), findsWidgets);
      expect(find.text('سدّد 40,000 (53%) · \u20662026-12-05\u2069'), findsOneWidget);
      expect(find.text('استُثني 3 سدّدوا مؤخّراً — إخفاء'), findsOneWidget);
      await _tapKey(t, 'df-pct-50');
      expect(srv.previews().last['debtFilter'], {'paidWithinDays': 2, 'paidMinPct': 50});
      expect(find.textContaining('استُثني 1 سدّدوا مؤخّراً'), findsOneWidget);
      // مدّةٌ ونسبةٌ يدويّتان
      await _tapKey(t, 'df-paid-other');
      await t.enterText(find.byKey(const ValueKey('df-paid-custom')), '5');
      await settle(t, seconds: 2);
      await _tapKey(t, 'df-pct-other');
      await t.enterText(find.byKey(const ValueKey('df-pct-custom')), '30');
      await settle(t, seconds: 2);
      expect(srv.previews().last['debtFilter'], {'paidWithinDays': 5, 'paidMinPct': 30});
      // «لا» يمسح المدّة والنسبة معاً
      await _tapKey(t, 'df-paid-none');
      expect(find.byKey(const ValueKey('df-pct-any')), findsNothing);
      expect(t.takeException(), isNull);
      await _down(t);
    });

    testWidgets('خادمٌ أقدم (بلا paid) ⇒ لا قسم', (t) async {
      await _up(t, _tall, paid: false);
      expect(find.byKey(const ValueKey('debt-filter-panel')), findsOneWidget);
      expect(find.byKey(const ValueKey('df-paid-section')), findsNothing);
      await _down(t);
    });
  });

  // ── لقطات النشر لكلّ حالة: فاتحاً وداكناً بمقاس الهاتف 3× (1290×2796)، وأضيق شاشةٍ بخطٍّ 1.2 للفحص ──
  group('لقطات', () {
    const devices = [
      VisualDevice('light', Size(430, 932), 3),
      VisualDevice('dark', Size(430, 932), 3, dark: true),
    ];
    Future<void> shot(WidgetTester t, String name, VisualDevice d) async {
      final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
      final png = await t.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: d.dpr);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        return data!.buffer.asUint8List();
      });
      final f = File('${visualOutDir()}/paid_${name}_${d.tag}.png');
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(png!, flush: true);
      expect(t.takeException(), isNull, reason: name);
    }

    Future<void> scrollTo(WidgetTester t, String key, {double alignment = 0.15}) async {
      await t.ensureVisible(find.byKey(ValueKey(key)));
      await t.pump();
      await Scrollable.ensureVisible(t.element(find.byKey(ValueKey(key))), alignment: alignment);
      await settle(t, seconds: 1);
    }

    for (final d in devices) {
      testWidgets('لقطات ${d.tag}', (t) async {
        await _up(t, d);
        await scrollTo(t, 'df-paid-section', alignment: 0.35);
        await shot(t, '1_section', d);
        await _tapKey(t, 'df-paid-2');
        await scrollTo(t, 'df-paid-section', alignment: 0.2);
        await shot(t, '2_two_days', d);
        await _tapKey(t, 'df-paid-out-toggle');
        await scrollTo(t, 'debt-filter-result', alignment: 0.05);
        await shot(t, '3_paid_out_list', d);
        await _tapKey(t, 'df-pct-50');
        await scrollTo(t, 'df-paid-section', alignment: 0.2);
        await shot(t, '4_half_debt', d);
        await _down(t);
      });
    }

    testWidgets('أضيق شاشة 320 بخطٍّ 1.2: لا فيض ولا قصّ', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 1.2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      const d = VisualDevice('320x1.2', Size(320, 900), 3);
      await _up(t, d);
      await _tapKey(t, 'df-paid-other');
      await t.enterText(find.byKey(const ValueKey('df-paid-custom')), '5');
      await settle(t, seconds: 2);
      await _tapKey(t, 'df-pct-other');
      await t.enterText(find.byKey(const ValueKey('df-pct-custom')), '30');
      await settle(t, seconds: 2);
      await _tapKey(t, 'df-paid-out-toggle');
      await scrollTo(t, 'df-paid-section', alignment: 0.1);
      await shot(t, '5_custom_narrow', d);
      await _down(t);
    });
  });
}
