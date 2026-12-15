import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_actions.dart';

import 'sim_el/sim_harness.dart';

/// «تجديد الاشتراك» قبل كارت الاتصال (المالك ١٥ ديسمبر: «مقترح نقل زر التجديد قبل كارت الاتصال اعطيني صور حقيقه» ثمّ على الصور:
/// «سوّيه وادخله وية 216»): الزرّ تحت بلاطات الإجراءات مباشرةً وفوق «معلومات الاتصال» / «عنوان الجهاز» و«آخر اتصال» و«معلومات
/// الجهاز» — ظاهرٌ بأوّل شاشةٍ بلا تمرير. كان آخر الصفحة.
String _two(int n) => n.toString().padLeft(2, '0');
String _fmt(DateTime t) => '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}:00';

Map<String, dynamic> _online() {
  final now = DateTime.now();
  return {
    'idx': '901',
    'username': 'ali.hasan@demo',
    'firstname': 'علي',
    'lastname': 'حسن جبار',
    'phone': '07701234567',
    'profile_name': 'FTTH 50',
    'profile_id': 7,
    'package_price': 35000,
    'expiration': _fmt(now.add(const Duration(days: 6, hours: 3))),
    'remaining_days': 6,
    'online_status': 1,
    'enabled': 1,
    'ip': '10.20.30.41',
    'session_time': 31500,
    'download': 7812345678,
    'upload': 912345678,
    'notes': '-25000',
  };
}

Map<String, dynamic> _expired() {
  final now = DateTime.now();
  return {
    'idx': '902',
    'username': 'mustafa.j@demo',
    'firstname': 'مصطفى',
    'lastname': 'جاسم',
    'phone': '07801234567',
    'profile_name': 'Standard',
    'profile_id': 8,
    'package_price': 35000,
    'expiration': _fmt(now.subtract(const Duration(days: 4))),
    'remaining_days': -4,
    'online_status': 0,
    'enabled': 1,
    'last_online': _fmt(now.subtract(const Duration(days: 4, hours: 2))),
    'last_mac': '68:FF:7B:8A:CD:11',
    'static_ip': '10.20.30.77',
  };
}

void main() {
  setUpAll(simSetUpAll);
  setUp(() async {
    await simSetUp();
    SubscribersApi.clearAllCaches();
  });

  const v = SimVariant(430, dark: false);

  Future<void> open(WidgetTester t, Map<String, dynamic> json) async {
    await pumpSim(t, v, home: (_) => SubscriberDetailScreen(sub: Subscriber.fromJson(json)), settle: false);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
  }

  // فحص الجهاز (للمتّصل بعنوان) يحفظ نتيجته بمؤقّت ٣ث بعد أن يُجيب — مهلةٌ تكفيهما معاً قبل نهاية الاختبار.
  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(seconds: 3));
    }
  }

  Rect rectOf(WidgetTester t, Finder f) => t.getRect(f.first);

  double screenHeight(WidgetTester t) => t.view.physicalSize.height / t.view.devicePixelRatio;

  testWidgets('متصل: «تجديد الاشتراك» تحت البلاطات وفوق «معلومات الاتصال» — ظاهرٌ بلا تمرير', (t) async {
    await open(t, _online());
    final renew = find.byType(SubscriberPrimaryAction);
    final tiles = find.byType(SubscriberActionTiles);
    final conn = find.textContaining('معلومات الاتصال');
    expect(renew, findsOneWidget);
    expect(tiles, findsOneWidget);
    expect(conn, findsWidgets, reason: 'كارت الاتصال للمتّصل');
    expect(rectOf(t, renew).top, greaterThan(rectOf(t, tiles).bottom), reason: 'تحت البلاطات');
    expect(rectOf(t, renew).bottom, lessThan(rectOf(t, conn).top), reason: 'فوق كارت الاتصال');
    expect(rectOf(t, renew).bottom, lessThanOrEqualTo(screenHeight(t)), reason: 'بأوّل شاشة بلا تمرير');
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('منتهٍ غير متصل: فوق «عنوان الجهاز» و«آخر اتصال» و«معلومات الجهاز»', (t) async {
    await open(t, _expired());
    final renew = rectOf(t, find.byType(SubscriberPrimaryAction));
    for (final title in ['عنوان الجهاز', 'آخر اتصال', 'معلومات الجهاز']) {
      final f = find.textContaining(title);
      if (f.evaluate().isEmpty) continue; // بطاقةٌ تقرّر ظهورها بنفسها
      expect(renew.bottom, lessThan(rectOf(t, f).top), reason: 'فوق «$title»');
    }
    expect(renew.top, greaterThan(rectOf(t, find.byType(SubscriberActionTiles)).bottom));
    expect(renew.bottom, lessThanOrEqualTo(screenHeight(t)));
    expect(t.takeException(), isNull);
    await close(t);
  });
}
