// الاستطلاع الصامت لشاشة المشتركين (٢٦ أكتوبر، المالك: «تخفيف الطلبات المتكرّرة»): كلّ ٥ ثوانٍ كان يطلب «آخر الدفعات»
// و«روابط تلغرام» مع المتصلين (~٤٥ ألف طلبٍ يوميّاً منهما وحدهما)، وهما لا تتغيّران إلّا بعمليّة — والعمليّة تمرّ بالتحديث
// الكامل. الآن المتصلون كلّ ٥ ثوانٍ كما كانوا، وهاتان كلّ دقيقة. خادم الصلاحيّات الوهميّ يعدّ الطلبات.
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/filter_chips_bar.dart';
import 'package:rad_mysvcs/services/subscriber_events.dart';

import 'visual_perm/visual_perm_harness.dart';

class _Counting implements HttpClientAdapter {
  _Counting(this.inner);

  final HttpClientAdapter inner;
  final List<String> paths = [];

  int count(String prefix) => paths.where((p) => p.startsWith(prefix)).length;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) {
    paths.add(o.uri.path);
    return inner.fetch(o, s, c);
  }

  @override
  void close({bool force = false}) {}
}

const _online = '/api/v2/online-users';
const _payments = '/api/subscribers/last-financial-movements/';
const _telegram = '/api/telegram/bindings/';

Future<void> _tick(WidgetTester t, int ticks) async {
  for (var i = 0; i < ticks; i++) {
    await t.pump(const Duration(seconds: 5));
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUpAll(visualSetUpAll);

  testWidgets('المتصلون كلّ نبضتين (١٠ث)، و«آخر الدفعات» و«روابط تلغرام» كلّ دقيقة لا كلّ ٥ ثوانٍ', (t) async {
    final srv = _Counting(await visualSetUp(s1bSasOwner));
    ApiClient.dio.httpClientAdapter = srv;
    SubscribersApi.clearAllCaches();
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await pumpVisual(t, phone, home: (_) => SubscribersScreen(filterCmd: cmd));
    await settle(t, seconds: 2);

    final online0 = srv.count(_online);
    final pay0 = srv.count(_payments);
    final tg0 = srv.count(_telegram);
    expect(pay0, greaterThanOrEqualTo(1), reason: 'التحميل الأوّل يأخذهما');
    expect(tg0, greaterThanOrEqualTo(1));

    await _tick(t, 6); // ٣٠ ثانية
    // ١٤ ديسمبر: الخادم يجدّد المتصلين من الساس كلّ ١٠ث ⇒ نبضةٌ تطلب ونبضةٌ تعيد آخر قائمة (كانت ٥–٦ طلبات هنا)
    expect(srv.count(_online) - online0, inInclusiveRange(2, 3), reason: 'المتصلون كلّ نبضتين (١٠ث) لا كلّ نبضة');
    expect(srv.count(_payments) - pay0, 0, reason: 'لا «آخر دفعات» داخل الدقيقة');
    expect(srv.count(_telegram) - tg0, 0, reason: 'ولا «روابط تلغرام»');

    await _tick(t, 7); // تجاوزت الدقيقة
    expect(srv.count(_payments) - pay0, 1, reason: 'مرّةً بعد الدقيقة');
    expect(srv.count(_telegram) - tg0, 1);

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('بعد عمليّة (تغيّر البيانات) ⇒ تحديثٌ كامل يأخذهما فوراً — لا انتظار الدقيقة', (t) async {
    final srv = _Counting(await visualSetUp(s1bSasOwner));
    ApiClient.dio.httpClientAdapter = srv;
    SubscribersApi.clearAllCaches();
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await pumpVisual(t, phone, home: (_) => SubscribersScreen(filterCmd: cmd));
    await settle(t, seconds: 2);
    final pay0 = srv.count(_payments);
    final tg0 = srv.count(_telegram);

    final online0 = srv.count(_online);

    SubscriberEvents.notifyChange(); // تفعيل/تسديد/… من أيّ شاشة
    await _tick(t, 1); // النبضة الأولى بعد التحميل نبضةُ «إعادة» — لكنّ العمليّة تحديثٌ كامل يطلب المتصلين
    expect(srv.count(_online) - online0, greaterThanOrEqualTo(1), reason: 'المتصلون بعد العمليّة فوراً — لا قائمة معادة');
    await _tick(t, 1);
    expect(srv.count(_payments) - pay0, greaterThanOrEqualTo(1), reason: 'آخر دفعةٍ بعد العمليّة مباشرةً');
    expect(srv.count(_telegram) - tg0, greaterThanOrEqualTo(1));

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('قائمةٌ أقدم من ٩ ثوانٍ (رجوعٌ من الخلفيّة) لا تُعاد — نبضة «الإعادة» تطلبها', (t) async {
    final srv = _Counting(await visualSetUp(s1bSasOwner));
    ApiClient.dio.httpClientAdapter = srv;
    SubscribersApi.clearAllCaches();
    final cmd = ValueNotifier<SubscriberFilter?>(SubscriberFilter.all);
    await pumpVisual(t, phone, home: (_) => SubscribersScreen(filterCmd: cmd));
    await settle(t, seconds: 2);
    final online0 = srv.count(_online);

    SubscribersApi.debugAgeOnline(const Duration(seconds: 30));
    await _tick(t, 1); // نبضةٌ فرديّة (إعادة) — لكنّ القائمة شاخت
    expect(srv.count(_online) - online0, 1, reason: 'عمرها ٣٠ث > ٩ث ⇒ طلبٌ جديد');

    await _tick(t, 1); // زوجيّة ⇒ طلب
    await _tick(t, 1); // فرديّة وحديثة ⇒ إعادة
    expect(srv.count(_online) - online0, 2, reason: 'ثمّ كلّ نبضتين كالمعتاد');

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });
}
