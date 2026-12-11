// ١١ ديسمبر ٢٠٢٦ (المالك: «الداش بورد يبقى بس يحمل»): تعذّر جلب المشتركين ولا أرقام قبلها ⇒ بطاقة المشتركين «تعذّر جلب المشتركين» وزرّ
// «إعادة المحاولة» بارتفاع الهيكل نفسه، وخانة المدينين «—» — لا دوّارة إلى الأبد؛ ومحاولةٌ تلقائيّة بعد ٢٠ث. الأرقام الحاضرة تبقى
// كما هي إن تعذّر تحديثٌ لاحق. وعلى ٣٢٠ بخطٍّ ×١٫٢ لا فيضان.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/screens/dashboard/dashboard_screen.dart';
import 'package:rad_mysvcs/screens/dashboard/widgets/subscribers_card.dart';
import 'package:rad_mysvcs/services/dashboard_load_order.dart';
import 'package:rad_mysvcs/services/subscriber_events.dart';
import 'package:rad_mysvcs/services/subscribers_offline_cache.dart';

import 'visual_perm/visual_perm_harness.dart';

class _Flaky implements HttpClientAdapter {
  _Flaky(this.inner);
  final HttpClientAdapter inner;
  bool failing = true;
  int listCalls = 0;

  static ResponseBody _json(Object body, [int status = 200]) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    if (o.method.toUpperCase() == 'GET' && o.uri.path == '/api/v2/subscribers') {
      if (o.uri.queryParameters.containsKey('page')) return _json({'success': true, 'paged': false, 'data': const []});
      listCalls++;
      if (failing) return _json({'success': false, 'message': 'ساس الشركة لا يستجيب الآن — جرّب بعد قليل'}, 503);
      return _json({'success': true, 'data': fixtureSubscribers, 'total': fixtureSubscribers.length});
    }
    return inner.fetch(o, s, c);
  }

  @override
  void close({bool force = false}) {}
}

/// زمنٌ وهميّ بخطوات ١٠٠مث، ووقتٌ حقيقيّ قصير كلّ ثانية: بعد الفشل تُقرأ نسخة القرص (ملفٌّ حقيقيّ لا يكتمل داخل الزمن الوهميّ —
/// كاختبار «نطاق العرض» على شاشة المشتركين).
Future<void> _wait(WidgetTester t, double seconds) async {
  for (var i = 0; i < (seconds * 10).round(); i++) {
    await t.pump(const Duration(milliseconds: 100));
    if (i % 10 == 9) await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  }
}

bool _hasStats(WidgetTester t) {
  final f = find.byType(SubscribersCard);
  return f.evaluate().isNotEmpty && t.widget<SubscribersCard>(f.first).stats != null;
}

Future<_Flaky> _open(WidgetTester t, {VisualDevice device = phone}) async {
  final server = await visualSetUp(s1bSasOwner);
  BigSubscribersApi.reset();
  SubscribersApi.clearAllCaches();
  DashboardLoadOrder.debugReset();
  final flaky = _Flaky(server);
  ApiClient.dio.httpClientAdapter = flaky;
  // نسخة القرص عند الانقطاع تُعرض بدل «تعذّر» إن وُجدت (سياسةٌ قائمة لها اختباراتها) — اختبارٌ سابق نجح فحفظها
  await t.runAsync(SubscribersOfflineCache.clear);
  await pumpVisual(t, device, home: (_) => const DashboardScreen());
  await _wait(t, 3);
  return flaky;
}

Future<void> _close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 30));
  await visualTearDown();
}

void main() {
  setUpAll(visualSetUpAll);

  testWidgets('تعذّر ولا أرقام ⇒ «تعذّر» وزرّ الإعادة لا دوّارة، والمدينون «—»؛ والزرّ يجلب من جديد', (t) async {
    final f = await _open(t);
    expect(find.byKey(const ValueKey('subs-card-failed')), findsOneWidget);
    expect(find.descendant(of: find.byType(SubscribersCard), matching: find.byType(CircularProgressIndicator)), findsNothing);
    expect(find.byKey(const ValueKey('debt-card-failed')), findsOneWidget);
    expect(find.text('تعذّر جلب المشتركين'), findsNWidgets(2));
    f.failing = false;
    await t.tap(find.byKey(const ValueKey('subs-card-retry')));
    await _wait(t, 2);
    expect(_hasStats(t), isTrue, reason: 'الأرقام بعد الإعادة');
    expect(find.byKey(const ValueKey('subs-card-failed')), findsNothing);
    expect(find.byKey(const ValueKey('debt-card-failed')), findsNothing);
    expect(t.takeException(), isNull);
    await _close(t);
  });

  testWidgets('محاولةٌ تلقائيّة بعد ٢٠ث بلا ضغط — وما دام يتعذّر تُعاد كلّ ٢٠ث', (t) async {
    final f = await _open(t);
    final first = f.listCalls;
    expect(find.byKey(const ValueKey('subs-card-failed')), findsOneWidget);
    await _wait(t, 21);
    expect(f.listCalls, greaterThan(first), reason: 'أُعيد تلقائيّاً');
    expect(find.byKey(const ValueKey('subs-card-failed')), findsOneWidget, reason: 'ما زال يتعذّر');
    f.failing = false;
    await _wait(t, 21);
    expect(_hasStats(t), isTrue, reason: 'وصلت تلقائيّاً');
    expect(t.takeException(), isNull);
    await _close(t);
  });

  testWidgets('أرقامٌ حاضرة ثمّ تعذّر تحديثٌ صامت ⇒ تبقى الأرقام (لا «تعذّر» فوقها)', (t) async {
    final f = await _open(t);
    f.failing = false;
    await t.tap(find.byKey(const ValueKey('subs-card-retry')));
    await _wait(t, 2);
    expect(_hasStats(t), isTrue);
    f.failing = true;
    SubscriberEvents.notifyChange(); // عمليّةٌ أو حفظ «نطاق العرض» ⇒ تحديثٌ صامت يتعذّر
    await _wait(t, 5);
    expect(_hasStats(t), isTrue, reason: 'الأرقام كما هي');
    expect(find.byKey(const ValueKey('subs-card-failed')), findsNothing);
    expect(find.byKey(const ValueKey('debt-card-failed')), findsNothing);
    await _close(t);
  });

  for (final dark in [false, true]) {
    testWidgets('٣٢٠ بخطٍّ ×١٫٢${dark ? ' ليلاً' : ''}: «تعذّر» والزرّ بلا فيضان ولا قصّ', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 1.2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await _open(t, device: VisualDevice(dark ? '_320d' : '_320', const Size(320, 760), 2, dark: dark));
      expect(find.byKey(const ValueKey('subs-card-failed')), findsOneWidget);
      expect(find.byKey(const ValueKey('subs-card-retry')), findsOneWidget);
      expect(t.takeException(), isNull, reason: 'لا فيضان');
      await _close(t);
    });
  }
}
