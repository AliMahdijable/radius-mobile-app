import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/screens/dashboard/dashboard_screen.dart';
import 'package:rad_mysvcs/screens/whatsapp/schedules_v2.dart';
import 'package:rad_mysvcs/screens/whatsapp/whatsapp_schedules_screen.dart';

import 'visual_perm/visual_perm_harness.dart';

/// صور مقترح «الرسائل المجدولة» (١٢ ديسمبر ٢٠٢٦) — قبل وبعد، **بأرقام صفحة المالك ٢ الحقيقيّة** (قُرئت الليلة قراءةً وحدها):
///   • «قرب الانتهاء»: كلّ يوم 4:00 مساءً قبل الانتهاء بـ3 أيام؛ آخر تنفيذ اليوم أُرسلت رسالتان، وآخر 7 أيام 19 بلا فشل؛
///     القادم من ساسه: غداً 0، الإثنين 0، الثلاثاء 2، الأربعاء 4، الخميس 8، الجمعة 3، السبت 3.
///   • «تذكير الدين»: يوم 15 من كلّ شهر 9:00 صباحاً؛ آخر تنفيذ 2026/11/15 أُرسلت 49 بلا فشل؛ القادم الثلاثاء 2026/12/15 لـ53
///     (56 مديناً، 3 بلا رقم)، مجموع ديونهم 2,895,000.
///   • نصّ القالبين نصّ صفحته حرفاً، بمثالٍ مكان المتغيّرات (والرموز التعبيريّة محذوفة هنا وحدها: خطّ الاختبار بلا رموز).
/// الساعة 2026/12/12 11:10 مساءً. المخرجات: VISUAL_OUT (أو build/visual_perm).
const _phone = VisualDevice('390', Size(390, 844), 3);
const _narrowDark = VisualDevice('320_dark', Size(320, 693), 3, dark: true);

final _now = DateTime(2026, 12, 12, 23, 10);

final _emoji = RegExp(r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{231A}-\u{23FF}\u{FE0F}]', unicode: true);
String _noEmoji(String s) => s.split('\n').map((l) => l.replaceAll(_emoji, '').trim()).join('\n');

String _fill(String t, Map<String, String> v) {
  var s = t;
  v.forEach((k, x) => s = s.replaceAll('{$k}', x));
  return _noEmoji(s);
}

// نصّا قالبَي الصفحة ٢ حرفاً (whatsapp_templates).
const _debtTpl = '⚠️ تذكير بوجود ديون\n\nعزيزي {firstname}،\n\nنود تذكيرك بوجود مبلغ مستحق على حسابك، والتفاصيل كالتالي:\n\n'
    '📦 الباقة: {package_name}\n💰 السعر: {package_price}\n📅 تاريخ الانتهاء: {expiry_date}\n💳 المبلغ المستحق: {debt_amount}\n'
    '⏳ الأيام المتبقية: {days_remaining} يوم\n\nيرجى تسديد المبلغ لتفادي إيقاف الخدمة 🙏\nمع تحياتنا 🌟';
const _expTpl = '📢 تنبيه قرب انتهاء الاشتراك\n\nعزيزي {firstname}،\n\nنود إعلامك بقرب انتهاء اشتراكك، وهذه التفاصيل:\n\n'
    '📦 الباقة: {package_name}\n💰 السعر: {package_price}\n📅 تاريخ الانتهاء: {expiry_date}\n⏳ الأيام المتبقية: {days_remaining} يوم\n'
    '⚠️ الديون: {debt_amount}\n\nيرجى التجديد لتفادي انقطاع الخدمة 🙏\nمع تحياتنا 🌟';

DateTime _d(int day, int h) => DateTime(2026, 12, day, h);

final _expiry = SchedSummary(
  kind: SchedKind.expiry,
  state: SchedState.on,
  hour: 16,
  minute: 0,
  daysBefore: 3,
  upcoming: [
    SchedDay(_d(13, 16), 0),
    SchedDay(_d(14, 16), 0),
    SchedDay(_d(15, 16), 2),
    SchedDay(_d(16, 16), 4),
    SchedDay(_d(17, 16), 8),
    SchedDay(_d(18, 16), 3),
    SchedDay(_d(19, 16), 3),
  ],
  last: SchedLast(at: _d(12, 16), sent: 2),
  weekSent: 19,
  message: _fill(_expTpl, {
    'firstname': 'أحمد',
    'package_name': 'Fiber 35',
    'package_price': '35,000',
    'expiry_date': '2026/12/18',
    'days_remaining': '3',
    'debt_amount': '0',
  }),
);

final _debt = SchedSummary(
  kind: SchedKind.debt,
  state: SchedState.on,
  hour: 9,
  minute: 0,
  monthDays: const [15],
  upcoming: [SchedDay(_d(15, 9), 53)],
  last: SchedLast(at: DateTime(2026, 11, 15, 9), sent: 49),
  debtors: 56,
  noPhone: 3,
  debtTotal: 2895000,
  message: _fill(_debtTpl, {
    'firstname': 'أحمد',
    'package_name': 'Fiber 35',
    'package_price': '35,000',
    'expiry_date': '2026/12/20',
    'debt_amount': '50,000',
    'days_remaining': '8',
  }),
);

/// ردّ الخادم لصفوف جدولة الصفحة ٢ كما هي (whatsapp_schedules) — «قبل».
class _SchedStub implements HttpClientAdapter {
  _SchedStub(this.inner);
  final HttpClientAdapter inner;

  static ResponseBody _json(Object body) =>
      ResponseBody.fromString(jsonEncode(body), 200, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (o.method.toUpperCase() == 'GET' && o.path.startsWith('/api/whatsapp/schedules/')) {
      return _json({
        'success': true,
        'schedules': [
          {
            'id': 1, 'admin_id': 'supernet:12', 'schedule_type': 'expiry_warning', 'is_enabled': 1, 'scheduled_time': '16:00:00',
            'active_days': [0, 1, 2, 3, 4, 5, 6], 'schedule_mode': 'weekly', 'month_days': null, 'days_before': 3,
            'channel_preference': 'auto', 'debt_filter': null, 'last_run_at': '2026-12-12 16:00:08', 'execution_count': 714,
          },
          {
            'id': 2, 'admin_id': 'supernet:12', 'schedule_type': 'debt_reminder', 'is_enabled': 1, 'scheduled_time': '09:00:00',
            'active_days': [5], 'schedule_mode': 'monthly', 'month_days': [15], 'days_before': null,
            'channel_preference': 'auto', 'debt_filter': null, 'last_run_at': '2026-11-15 09:02:17', 'execution_count': 22,
          },
        ],
        'debtFilter': {
          'version': 1, 'schedule': true, 'preview': true, 'amount': true, 'age': true, 'ageMeaning': 'oldest_unpaid',
          'presets': [7, 15, 30, 60, 90], 'maxAgeDays': 3650, 'maxAmount': 10000000000,
        },
        'appChannel': {'enabled': true},
      });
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
  final f = File('${visualOutDir()}/sched_${name}_${d.tag}.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(png!, flush: true);
  final ex = t.takeException();
  expect(ex, isNull, reason: 'استثناء في $name ${d.tag}:\n$ex');
}

/// طول الشاشة = طول محتوى الصفحة (ولا أقصر من الهاتف).
Future<void> _fit(WidgetTester t, VisualDevice d) async {
  Future<void> resize(double h) async {
    t.view.physicalSize = Size(d.size.width, h) * d.dpr;
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
  }

  final lists = find.byType(Viewport);
  if (lists.evaluate().isEmpty) return resize(d.size.height);
  await resize(6000);
  final viewport = t.renderObject<RenderViewport>(lists.first);
  var content = 0.0;
  for (var s = viewport.firstChild; s != null; s = viewport.childAfter(s)) {
    content += s.geometry?.scrollExtent ?? 0;
  }
  final top = viewport.localToGlobal(Offset.zero).dy;
  final below = 6000 - (top + viewport.size.height);
  await resize(math.max(d.size.height, (top + content + below).ceilToDouble()));
}

Future<void> _tall(WidgetTester t, VisualDevice d, double h) async {
  t.view.physicalSize = Size(d.size.width, h) * d.dpr;
  await t.pump();
  await settle(t, seconds: 1);
}

void main() {
  setUpAll(visualSetUpAll);

  Future<void> up({bool hint = true}) async {
    final vs = await visualSetUp(s1bSasOwner);
    ApiClient.dio.httpClientAdapter = _SchedStub(vs);
    SchedHintState.clock = () => _now;
    SchedHintState.data.value = hint ? [_debt, _expiry] : null;
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 4));
    await visualTearDown();
    SchedHintState.reset();
    t.platformDispatcher.clearTextScaleFactorTestValue();
  }

  void shots(String name, VisualDevice d, Future<void> Function(WidgetTester t) body) {
    testWidgets('$name ${d.tag}', (t) async {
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
    shots('قبل: الرئيسيّة', d, (t) async {
      await up(hint: false);
      await pumpVisual(t, d, home: (_) => const DashboardScreen());
      await settle(t, seconds: 4);
      await _fit(t, d);
      await _shot(t, '1_home_before', d);
    });

    shots('بعد: الرئيسيّة بالحبّة', d, (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => const DashboardScreen());
      await settle(t, seconds: 4);
      expect(find.byKey(const ValueKey('sched-chip')), findsOneWidget);
      await _shot(t, '2_home_after', d);
    });

    shots('بعد: ورقة الرسائل المجدولة من الحبّة', d, (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => const DashboardScreen());
      await settle(t, seconds: 4);
      await t.tap(find.byKey(const ValueKey('sched-chip')));
      await settle(t, seconds: 2);
      expect(find.byKey(const ValueKey('sched-list-sheet')), findsOneWidget);
      await _shot(t, '2b_home_sheet', d);
    });

    shots('قبل: شاشة الجدولة', d, (t) async {
      await up(hint: false);
      await pumpVisual(t, d, home: (_) => const WhatsAppSchedulesScreen());
      await settle(t, seconds: 3);
      await _fit(t, d);
      await _shot(t, '3_screen_before', d);
    });

    shots('بعد: شاشة الجدولة', d, (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => SchedulesV2Screen(items: [_expiry, _debt]));
      await settle(t, seconds: 2);
      await _fit(t, d);
      await _shot(t, '4_screen_after', d);
    });

    shots('بعد: ورقة تذكير الدين', d, (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => SchedulesV2Screen(items: [_expiry, _debt]));
      await settle(t, seconds: 2);
      await _tall(t, d, d.size.width < 360 ? 1900 : 1560);
      await t.tap(find.byKey(const ValueKey('sched-card-debt')));
      await settle(t, seconds: 2);
      expect(find.byKey(const ValueKey('sched-manage')), findsOneWidget);
      await _shot(t, '5_manage_debt', d);
    });

    shots('بعد: ورقة قرب الانتهاء', d, (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => SchedulesV2Screen(items: [_expiry, _debt]));
      await settle(t, seconds: 2);
      await _tall(t, d, d.size.width < 360 ? 2000 : 1640);
      await t.tap(find.byKey(const ValueKey('sched-card-expiry')));
      await settle(t, seconds: 2);
      expect(find.byKey(const ValueKey('sched-week')), findsOneWidget);
      await _shot(t, '6_manage_expiry', d);
    });

    shots('بعد: أوقف مؤقّتاً', d, (t) async {
      await up();
      await pumpVisual(t, d, home: (_) => SchedulesV2Screen(items: [_expiry, _debt]));
      await settle(t, seconds: 2);
      await t.tap(find.byKey(const ValueKey('sched-card-debt')));
      await settle(t, seconds: 2);
      final ctx = t.element(find.byKey(const ValueKey('sched-manage')));
      // الورقة فوق ورقة الإدارة كما يفتحها الزرّ
      // ignore: unawaited_futures
      showSchedPauseSheet(ctx, _debt);
      await settle(t, seconds: 2);
      await t.tap(find.byKey(const ValueKey('sched-pause-1')));
      await settle(t, seconds: 1);
      await _shot(t, '7_pause_debt', d);
    });
  }
}
