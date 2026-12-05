import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/screens/whatsapp/whatsapp_schedules_screen.dart';
import 'package:rad_mysvcs/widgets/debt_filter_panel.dart';
import 'package:rad_mysvcs/widgets/list_kit.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «استثنِ من سدّد خلال» داخل «تذكير بالديون المستحقة» المجدول (٥ ديسمبر — المالك: «بحيث النظام يسثنيهم … المجدول واليدوي»).
/// الخادم وهميّ بعقد whatsapp/scheduleDebtFilter (capability v4 بـpaid، ومعاينة بـpaidOut/paidList): ما يُرسَل للعدّ وللحفظ يُسجَّل
/// ليُثبت حرفاً، والمحفوظ يُقرأ ويُعرض بجملته. ولقطات النشر (VISUAL_OUT، فاتحاً وداكناً، 1290×2796).
class _SchedPaidServer implements HttpClientAdapter {
  _SchedPaidServer(this.inner, {this.paid = true});
  final HttpClientAdapter inner;
  final bool paid;

  /// المحفوظ على الخادم (null = بلا تحديد).
  Map<String, dynamic>? saved;

  final previews = <Map<String, dynamic>>[];
  final saves = <Map<String, dynamic>>[];

  static const _rows = [
    {'username': 'hussein77@najaf', 'name': 'حسين عبد الأمير', 'debt': 61000, 'days': 92, 'legacy': false},
    {'username': 'haider.s@najaf', 'name': 'حيدر سلمان', 'debt': 52000, 'days': 31, 'legacy': false},
    {'username': 'ali.m@najaf', 'name': 'علي مؤيد', 'debt': 45000, 'days': 40, 'legacy': false},
  ];

  static const _paidRows = [
    {'username': 'zainab.k@najaf', 'name': 'زينب كاظم', 'debt': 35000, 'paid': 40000, 'pct': 53, 'at': '2026-12-05T08:30:00.000Z'},
    {'username': 'maryam90@najaf', 'name': 'مريم جاسم', 'debt': 65000, 'paid': 15000, 'pct': 18, 'at': '2026-12-04T11:00:00.000Z'},
  ];

  static ResponseBody _json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  Map<String, dynamic> get _debtRow => {
        'id': 12,
        'admin_id': 'supernet:12',
        'schedule_type': 'debt_reminder',
        'is_enabled': 1,
        'scheduled_time': '11:00:00',
        'active_days': [0, 1, 2, 3, 4, 5, 6],
        'schedule_mode': 'weekly',
        'month_days': null,
        'days_before': null,
        'channel_preference': 'auto',
        'debt_filter': saved,
      };

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final m = o.method.toUpperCase();
    final p = o.path;
    if (m == 'GET' && p.startsWith('/api/whatsapp/schedules/')) {
      return _json(200, {
        'success': true,
        'schedules': [
          {
            'id': 11, 'admin_id': 'supernet:12', 'schedule_type': 'expiry_warning', 'is_enabled': 1, 'scheduled_time': '13:00:00',
            'active_days': [0, 1, 2, 3, 4, 5, 6], 'schedule_mode': 'weekly', 'month_days': null, 'days_before': 3,
            'channel_preference': 'auto', 'debt_filter': null,
          },
          _debtRow,
        ],
        'debtFilter': {
          'version': paid ? 4 : 1, 'schedule': true, 'preview': true, 'amount': true, 'age': true, 'ageMeaning': 'oldest_unpaid',
          'presets': [7, 15, 30, 60, 90], 'maxAgeDays': 3650, 'maxAmount': 10000000000,
          if (paid) ...{'paid': true, 'paidPresets': [1, 2, 3, 7, 14], 'paidPctPresets': [25, 50], 'maxPaidDays': 60},
        },
      });
    }
    if (m == 'GET' && p.startsWith('/api/whatsapp/schedule-debt-preview/')) {
      final q = Map<String, dynamic>.from(o.queryParameters);
      previews.add(q);
      final days = q['paidWithinDays'];
      // نصف دينه فأكثر ⇒ زينب وحدها (53%)، ومريم (18%) تبقى ويصلها التذكير
      final out = days == null ? const <Map<String, Object>>[] : (q['paidMinPct'] == 50 ? [_paidRows.first] : _paidRows);
      final kept = days == null ? 5 : 5 - out.length;
      return _json(200, {
        'success': true, 'dryRun': true, 'scheduled': true, 'mode': 'debtors', 'count': kept, 'audience': kept, 'deduped': 0,
        'excludedHighRisk': 0, 'missing': 0, 'rows': _rows, 'truncated': kept > _rows.length, 'audienceKey': 'a'.padRight(32, '0'),
        'total': 9,
        'debtFilter': {
          'summary': 'x', 'considered': 9, 'kept': kept, 'amountOut': 0, 'ageOut': 4, 'unknownAge': 0, 'legacy': 0,
          if (days != null) ...{'paidOut': out.length, 'paidUnknown': 0, 'paidList': out, 'paidListTruncated': false},
        },
      });
    }
    if (m == 'POST' && p == '/api/whatsapp/save-schedule') {
      final b = Map<String, dynamic>.from(o.data as Map);
      saves.add(b);
      final sd = Map<String, dynamic>.from(b['scheduleData'] as Map);
      // قاعدة الخادم: المفتاح غائب ⇒ المحفوظ يبقى · null ⇒ يُمسح · كائن ⇒ يُحفظ كما هو
      if (b['scheduleType'] == 'debt_reminder' && sd.containsKey('debtFilter')) {
        saved = sd['debtFilter'] == null ? null : Map<String, dynamic>.from(sd['debtFilter'] as Map);
      }
      return _json(200, {'success': true, 'message': 'تم حفظ الجدولة بنجاح', 'cancelledPending': 0});
    }
    if (m == 'PATCH' && p == '/api/whatsapp/schedule-toggle') {
      return _json(200, {'success': true, 'message': 'تم'});
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

Map<String, dynamic> _dataOf(Map<String, dynamic> saveBody) => Map<String, dynamic>.from(saveBody['scheduleData'] as Map);

Future<_SchedPaidServer> _open(WidgetTester t, VisualDevice d, {Map<String, dynamic>? saved, bool paid = true}) async {
  final server = _SchedPaidServer(await visualSetUp(s1bSasOwner), paid: paid)..saved = saved;
  ApiClient.dio.httpClientAdapter = server;
  await pumpVisual(t, d, home: (_) => const WhatsAppSchedulesScreen());
  await settle(t, seconds: 2);
  return server;
}

Future<void> _tapKey(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await settle(t, seconds: 2);
}

Future<void> _saveDebt(WidgetTester t) async {
  await t.ensureVisible(find.text('حفظ الجدولة').last);
  await t.pump();
  await t.tap(find.text('حفظ الجدولة').last);
  await settle(t, seconds: 6); // الحفظ + إعادة الجلب + زوال الإشعار السفليّ
}

const _tall = VisualDevice('', Size(430, 2400), 2);

void main() {
  setUpAll(visualSetUpAll);

  group('الشاشة', () {
    tearDown(visualTearDown);

    testWidgets('«يومين» ثمّ «نصف دينه»: العدّ يرسلهما، والحفظ كائنٌ بهما، والمحفوظ يُعرض بجملته؛ «لا» يزيلهما', (t) async {
      final server = await _open(t, _tall, saved: {'minAgeDays': 30});
      expect(server.previews.single, {'minAgeDays': 30});
      expect(find.byKey(const ValueKey('df-paid-section')), findsOneWidget);
      expect(t.widget<ListFilterChip>(find.byKey(const ValueKey('df-paid-none'))).active, isTrue, reason: 'الافتراض «لا»');

      await _tapKey(t, 'df-paid-2');
      expect(server.previews.last, {'minAgeDays': 30, 'paidWithinDays': 2});
      expect(find.text('يخرج من سدّد خلال آخر يومين — والباقون يصلهم التذكير'), findsOneWidget);
      expect(find.byKey(const ValueKey('df-paid-out-toggle')), findsOneWidget, reason: 'استُثني 2 سدّدوا مؤخّراً');

      await _tapKey(t, 'df-pct-50');
      expect(server.previews.last, {'minAgeDays': 30, 'paidWithinDays': 2, 'paidMinPct': 50});
      expect(find.text('يخرج من سدّد 50% من دينه فأكثر خلال آخر يومين — ومن سدّد أقلّ يصله التذكير'), findsOneWidget);
      // المحفوظ ما زال القديم حتى يُحفظ
      expect(find.text('يصل الآن لمن: أقدم دين 30 يوماً فأكثر'), findsOneWidget);

      await _saveDebt(t);
      expect(_dataOf(server.saves.single)['debtFilter'], {'minAgeDays': 30, 'paidWithinDays': 2, 'paidMinPct': 50});
      expect(find.text('يصل الآن لمن: أقدم دين 30 يوماً فأكثر · بلا من سدّد 50% من دينه فأكثر خلال آخر يومين'), findsOneWidget);

      // «لا» ⇒ المدّة والنسبة تخرجان من العدّ ومن الحفظ معاً
      await _tapKey(t, 'df-paid-none');
      expect(server.previews.last, {'minAgeDays': 30});
      await _saveDebt(t);
      expect(_dataOf(server.saves.last)['debtFilter'], {'minAgeDays': 30});
      expect(server.saved, {'minAgeDays': 30});
      expect(find.text('يصل الآن لمن: أقدم دين 30 يوماً فأكثر'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('محفوظٌ بمدّةٍ ليست من الشرائح ونسبةٍ منها: يُقرأ كما هو، و«مدّة أخرى» مفتوحة عليه، وحفظ يومٍ وحده لا يمسّه', (t) async {
      final server = await _open(t, _tall, saved: {'paidWithinDays': 5, 'paidMinPct': 25});
      expect(server.previews.single, {'paidWithinDays': 5, 'paidMinPct': 25});
      expect(find.byKey(const ValueKey('df-paid-custom')), findsOneWidget);
      expect(t.widget<ListFilterChip>(find.byKey(const ValueKey('df-pct-25'))).active, isTrue);
      expect(find.textContaining('بلا من سدّد 25% من دينه فأكثر خلال آخر'), findsWidgets);
      await t.tap(find.widgetWithText(FilterChip, 'جمع').last);
      await t.pump();
      await _saveDebt(t);
      expect(_dataOf(server.saves.single).containsKey('debtFilter'), isFalse, reason: 'التحديد لم يتغيّر ⇒ لا مفتاح، والخادم يُبقيه');
      expect(server.saved, {'paidWithinDays': 5, 'paidMinPct': 25});
    });

    testWidgets('خادمٌ لا يعلن paid: لا قسم، والتحديد القديم يعمل كما كان', (t) async {
      final server = await _open(t, _tall, saved: {'minAgeDays': 30}, paid: false);
      expect(find.byType(DebtFilterPanel), findsOneWidget);
      expect(find.byKey(const ValueKey('df-paid-section')), findsNothing);
      expect(server.previews.single, {'minAgeDays': 30});
    });
  });

  // ── لقطات النشر: «تذكير بالديون» المجدول بالقسم الجديد، فاتحاً وداكناً بمقاس الهاتف 3× (1290×2796) ──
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
      final f = File('${visualOutDir()}/paid_sched_${name}_${d.tag}.png');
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
        await _open(t, d, saved: {'minAgeDays': 30});
        await _tapKey(t, 'df-paid-3');
        await _tapKey(t, 'df-pct-50');
        await scrollTo(t, 'df-paid-section', alignment: 0.0);
        await shot(t, '1_reminder_half_debt', d);
        await _saveDebt(t);
        // بعد الحفظ: جملة المحفوظ «يصل الآن لمن: … · بلا من سدّد 50% من دينه فأكثر خلال آخر 3 أيام» أعلى البطاقة
        await scrollTo(t, 'sched-df-saved', alignment: 0.05);
        await shot(t, '2_reminder_saved', d);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 1));
        await visualTearDown();
      });
    }
  });
}
