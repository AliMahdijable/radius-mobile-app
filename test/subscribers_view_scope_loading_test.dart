// «نطاق العرض» + الحساب المعروف ببطء قائمته (٨ ديسمبر ٢٠٢٦ — المالك بصورة «فايبر لنك كربلاء»: «نطاق العرض مفعّلٌ لهذا الحساب —
// تُعرض القائمة الكاملة» و«-2 مشترك • -2 متصل» و«0 نتيجة» دائماً).
// الخادم لا يرقّم حساباً يخفي مدراءه (409 PAGED_SCOPE) فالتدريجيّ ينتظر القائمة الكاملة: الشاشة «جارٍ التحميل» حتى تصل — لا رسالةٌ
// صفراء ولا «0 نتيجة» ولا «إعادة المحاولة» تعيد الرفض نفسه؛ وإن تعذّرت فسببها مكان «لا يوجد مشترك» و«إعادة المحاولة» تعيد القائمة.
// ومعه سطر العدد في التدريجيّ: «… مشترك • … متصل» لا «-2».
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/filter_chips_bar.dart';
import 'package:rad_mysvcs/services/known_slow_list.dart';
import 'package:rad_mysvcs/services/subscribers_offline_cache.dart';
import 'package:rad_mysvcs/widgets/skeleton.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'visual_perm/visual_perm_harness.dart';

const _scopeMsg = 'نطاق العرض مفعّلٌ لهذا الحساب — تُعرض القائمة الكاملة';
const _downMsg = 'ساس الشركة لا يستجيب الآن — جرّب بعد قليل';

final _pageRows = [
  for (var i = 1; i <= 3; i++)
    {
      'idx': 900 + i,
      'username': 'page$i@slow',
      'firstname': 'صفحة',
      'lastname': 'أولى $i',
      'profile_name': 'Economy',
      'profile_id': 7,
      'remaining_days': 10,
      'expiration': '2026-12-01 00:00:00',
      'enabled': 1,
      'notes': '',
      'debt': 0,
      'hasDebt': false,
      'package_price': 25000,
    },
];

/// ساسٌ بطيء وهميّ. [viewScope]: الصفحة 409 PAGED_SCOPE (والفحص «لا يرقّم» كالخادم). [fullDelay]: زمن القائمة الكاملة.
/// [fullFails]: عدد مرّات فشل القائمة الكاملة (503) قبل أن تنجح.
class _Sas implements HttpClientAdapter {
  _Sas(this.inner, {required this.viewScope, required this.fullDelay, this.fullFails = 0, this.probeBig = false});
  final HttpClientAdapter inner;
  final bool viewScope;
  /// الفحص يقول «كبير» (٦٠٠٠) رغم نطاق العرض — ذاكرة فحصٍ أقدم من تفعيل النطاق: الصفحة خارج التدريجيّ
  final bool probeBig;
  final Duration fullDelay;
  int fullFails;
  final order = <String>[];

  static ResponseBody _json(Object body, [int status = 200]) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    if (o.method.toUpperCase() == 'GET' && o.uri.path == '/api/v2/subscribers') {
      final q = o.uri.queryParameters;
      if (q.containsKey('page')) {
        if (q['size'] == '1') {
          order.add('probe');
          if (probeBig) return _json({'success': true, 'paged': true, 'data': [_pageRows.first], 'total': 6000, 'last_page': 6000});
          return viewScope
              ? _json({'success': true, 'paged': false, 'view_scope': true, 'data': []})
              : _json({'success': true, 'paged': true, 'data': [_pageRows.first], 'total': 17, 'last_page': 17});
        }
        order.add('page');
        return viewScope
            ? _json({'success': false, 'code': 'PAGED_SCOPE', 'message': _scopeMsg}, 409)
            : _json({'success': true, 'paged': true, 'data': _pageRows, 'total': 17, 'last_page': 1});
      }
      order.add('full');
      await Future<void>.delayed(fullDelay);
      if (fullFails > 0) {
        fullFails--;
        order.add('full-503');
        return _json({'success': false, 'code': 'SAS_UNREACHABLE', 'message': _downMsg}, 503);
      }
      order.add('full-done');
    }
    return inner.fetch(o, s, c);
  }

  @override
  void close({bool force = false}) {}
}

Future<_Sas> _setUp({required bool viewScope, required Duration fullDelay, int fullFails = 0, bool knownSlow = true, bool probeBig = false}) async {
  final srv = _Sas(await visualSetUp(s1bSasOwner), viewScope: viewScope, fullDelay: fullDelay, fullFails: fullFails, probeBig: probeBig);
  SharedPreferences.setMockInitialValues({
    if (knownSlow)
      'subs_known_slow_v1': jsonEncode({
        'supernet:12': {'size': 17, 'at': DateTime.now().millisecondsSinceEpoch},
      }),
  });
  KnownSlowList.adminId = () async => 'supernet:12';
  KnownSlowList.now = DateTime.now;
  ApiClient.dio.httpClientAdapter = srv;
  SubscribersApi.clearAllCaches();
  BigSubscribersApi.reset();
  return srv;
}

Future<void> _pumpFor(WidgetTester t, Duration d) async {
  final steps = d.inMilliseconds ~/ 250;
  for (var i = 0; i < steps; i++) {
    await t.pump(const Duration(milliseconds: 250));
  }
}

Future<void> _tearDown(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await _pumpFor(t, const Duration(seconds: 6));
}

void main() {
  setUpAll(visualSetUpAll);

  test('subscriberCountLabel: -2 «…»، وأيّ سالبٍ آخر «—»، والعدد كما هو', () {
    expect(subscriberCountLabel(-2), '…');
    expect(subscriberCountLabel(-1), '—');
    expect(subscriberCountLabel(-7), '—');
    expect(subscriberCountLabel(0), '0');
    expect(subscriberCountLabel(86), '86');
  });

  testWidgets('نطاق العرض: «جارٍ التحميل» حتى تصل القائمة الكاملة — لا رسالة صفراء ولا «0 نتيجة» ولا «-2»', (t) async {
    final srv = await _setUp(viewScope: true, fullDelay: const Duration(seconds: 4));
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await pumpVisual(t, phone, home: (_) => SubscribersScreen(filterCmd: cmd));
    await _pumpFor(t, const Duration(seconds: 1));

    expect(srv.order, containsAll(<String>['page', 'full']), reason: '${srv.order}');
    expect(find.textContaining(_scopeMsg), findsNothing, reason: 'الرفض ليس عطلاً');
    expect(find.textContaining('-2'), findsNothing);
    expect(find.textContaining('نتيجة'), findsNothing, reason: 'لا «0 نتيجة» قبل وصول القائمة');
    expect(find.byType(LookLoading), findsOneWidget, reason: '«جارٍ التحميل»');

    await _pumpFor(t, const Duration(seconds: 5));
    expect(srv.order, contains('full-done'));
    expect(find.byType(LookLoading), findsNothing);
    expect(find.textContaining('الموسوي'), findsWidgets, reason: 'صفوف القائمة الكاملة');
    expect(find.textContaining(_scopeMsg), findsNothing);
    expect(find.textContaining('-2'), findsNothing);
    expect(srv.order.where((x) => x == 'page').length, 1, reason: 'لا إعادةٌ للصفحة المرفوضة: ${srv.order}');
    await _tearDown(t);
  });

  testWidgets('نطاق العرض والقائمة تتعذّر: سببها مكان «لا يوجد مشترك»، و«إعادة المحاولة» تعيد القائمة الكاملة', (t) async {
    // مرّتان: الطلب وإعادة ApiClient الواحدة لـ503 — ثمّ تنجح عند «إعادة المحاولة»
    final srv = await _setUp(viewScope: true, fullDelay: const Duration(seconds: 1), fullFails: 2);
    // نسخة القرص عند الانقطاع (سياسةٌ قائمة، لها اختباراتها) تُعرض بدل السبب إن وُجدت — الاختبار السابق حفظها
    await t.runAsync(SubscribersOfflineCache.clear);
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await pumpVisual(t, phone, home: (_) => SubscribersScreen(filterCmd: cmd));
    await _pumpFor(t, const Duration(seconds: 6));
    // بعد الفشل تُقرأ نسخة القرص (قراءة ملفٍّ حقيقيّة — لا تكتمل داخل الزمن الوهميّ) ⇒ وقتٌ حقيقيّ قصير ثمّ إطار
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    await _pumpFor(t, const Duration(milliseconds: 500));

    expect(srv.order.where((x) => x == 'full-503').length, 2, reason: '${srv.order}');
    expect(find.textContaining(_downMsg), findsWidgets, reason: 'السبب ظاهر');
    expect(find.textContaining(_scopeMsg), findsNothing);
    expect(find.byType(LookLoading), findsNothing);
    final retry = find.widgetWithText(TextButton, 'إعادة المحاولة');
    expect(retry, findsWidgets);

    await t.tap(retry.first);
    await _pumpFor(t, const Duration(seconds: 3));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await _pumpFor(t, const Duration(milliseconds: 500));
    expect(srv.order.last, 'full-done', reason: '${srv.order}');
    expect(find.textContaining('الموسوي'), findsWidgets);
    expect(find.textContaining(_downMsg), findsNothing);
    expect(srv.order.where((x) => x == 'page').length, 1, reason: '«إعادة المحاولة» لا تطلب الصفحة المرفوضة: ${srv.order}');
    await _tearDown(t);
  });

  testWidgets('التدريجيّ بلا نطاق عرض: سطر العدد «… مشترك • … متصل» قبل القائمة الكاملة، ثمّ الأعداد', (t) async {
    final srv = await _setUp(viewScope: false, fullDelay: const Duration(seconds: 6));
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await pumpVisual(t, phone, home: (_) => SubscribersScreen(filterCmd: cmd));
    await _pumpFor(t, const Duration(seconds: 1));

    expect(find.textContaining('أولى 1'), findsWidgets, reason: 'الصفحة الأولى ظاهرة');
    expect(find.textContaining('-2'), findsNothing, reason: 'لا «-2 مشترك»');
    expect(find.textContaining('… مشترك'), findsWidgets);

    await _pumpFor(t, const Duration(seconds: 7));
    expect(srv.order, contains('full-done'));
    expect(find.textContaining('… مشترك'), findsNothing);
    expect(find.textContaining('-2'), findsNothing);
    await _tearDown(t);
  });

  testWidgets('الصفحة خارج التدريجيّ (فحصٌ قديم يقول «كبير») ورفض نطاق العرض: الرسالة كما كانت — لا قائمةٌ فارغة صامتة', (t) async {
    final srv = await _setUp(viewScope: true, fullDelay: const Duration(seconds: 1), knownSlow: false, probeBig: true);
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await pumpVisual(t, phone, home: (_) => SubscribersScreen(filterCmd: cmd));
    await _pumpFor(t, const Duration(seconds: 2));
    expect(srv.order.first, 'probe', reason: '${srv.order}');
    expect(srv.order, contains('page'));
    expect(find.textContaining(_scopeMsg), findsWidgets, reason: 'خارج التدريجيّ لا قائمةٌ في الطريق ⇒ السبب ظاهر');
    expect(find.byType(LookLoading), findsNothing);
    await _tearDown(t);
  });
}
