// «تحديث المعلومات» بكرت «معلومات الاتصال» (٢٦ ديسمبر — المالك: زرٌّ يعيد قراءة التحميل والرفع والـIP ومدّة الاتصال الآن).
//   • يقرأ المتّصلين وحدهم (لا قائمة المشتركين)، ولصفّ «كل الشركات» من شركته هو وطازجاً.
//   • يدور ثمّ «حُدِّثت الآن» ثمّ يعود؛ تعذّر ⇒ الأرقام كما هي ويُقال؛ انقطع ⇒ «غير متّصل الآن».
//   • عنوانٌ جديد ⇒ كرت الجهاز يفحص عليه.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/models/merged_company.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/subscriber_refresh_signal.dart';

import 'sim_el/sim_harness.dart';

const _path = '/api/v2/online-users';
const _key = 'c1234567890ab';

String _two(int n) => n.toString().padLeft(2, '0');

Subscriber _sub({bool online = true, String? company, String? pinned}) {
  final e = DateTime.now().add(const Duration(days: 6));
  final s = Subscriber.fromJson({
    'idx': '901',
    'username': 'Ali.Hasan@demo',
    'firstname': 'علي',
    'lastname': 'حسن جبار',
    'phone': '07701234567',
    'profile_name': 'FTTH 50',
    'profile_id': 7,
    'package_price': 35000,
    'expiration': '${e.year}-${_two(e.month)}-${_two(e.day)} 12:00:00',
    'remaining_days': 6,
    'online_status': online ? 1 : 0,
    'enabled': 1,
    if (online) ...{'ip': '10.20.30.41', 'session_time': 31500, 'download': 7812345678, 'upload': 912345678},
    if (pinned != null) 'static_ip': pinned,
  });
  return company == null ? s : s.withCompany(company);
}

Map<String, dynamic> _rows({String ip = '10.20.30.41', int secs = 32400, int dl = 9663676416, int ul = 1073741824, String user = 'ali.hasan@demo'}) => {
      'success': true,
      'data': [
        {'username': 'other@demo', 'ip': '10.9.9.9', 'session_time': 5, 'download_bytes': 1, 'upload_bytes': 1},
        {'username': user, 'ip': ip, 'mac': 'AA:BB:CC:00:11:22', 'session_time': secs, 'download_bytes': dl, 'upload_bytes': ul, 'device': 'Huawei'},
      ],
    };

void main() {
  setUpAll(simSetUpAll);
  late SimServer server;
  setUp(() async {
    server = await simSetUp();
    SubscribersApi.clearAllCaches();
    BigSubscribersApi.reset();
    MergedSubscribers.reset();
    MergedMode.data.value = null;
  });
  tearDown(() {
    MergedMode.data.value = null;
    MergedSubscribers.reset();
  });

  Future<void> some(WidgetTester t, [int beats = 8]) async {
    for (var i = 0; i < beats; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester t, Subscriber s, {SimVariant v = const SimVariant(390, dark: false)}) async {
    await pumpSim(t, v, home: (_) => SubscriberDetailScreen(sub: s), settle: false);
    await some(t, 20);
    await t.ensureVisible(find.byKey(const ValueKey('session-refresh')));
    await some(t, 5);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(seconds: 3));
    }
  }

  final button = find.byKey(const ValueKey('session-refresh'));
  Finder label(String s) => find.descendant(of: button, matching: find.text(s));
  Future<void> press(WidgetTester t) async {
    await t.tap(button);
    await some(t);
  }

  testWidgets('يقرأ المتّصلين وحدهم ويحدّث الأربعة، ثمّ «حُدِّثت الآن» ثوانيَ ويعود', (t) async {
    await open(t, _sub());
    expect(find.text('7.3 GB'), findsOneWidget);
    server.requests.clear();
    server.reply('GET', _path, 200, _rows());
    final signal = SubscriberRefreshSignal.tick.value;
    await press(t);
    expect(find.text('9.0 GB'), findsOneWidget);
    expect(find.text('1.0 GB'), findsOneWidget);
    expect(find.textContaining('9س 0د'), findsWidgets, reason: 'مدّة الاتصال');
    expect(find.text('10.20.30.41'), findsWidgets);
    expect(label('حُدِّثت الآن'), findsOneWidget);
    expect(server.calls('GET', _path).length, 1);
    expect(server.requests.where((r) => r.path == '/api/v2/subscribers' && !r.queryParameters.containsKey('page')), isEmpty,
        reason: 'لا قائمة مشتركين كاملة لأجل كرتٍ واحد');
    expect(SubscriberRefreshSignal.tick.value, signal, reason: 'العنوان نفسه ⇒ لا فحص جهازٍ جديد');
    await t.pump(const Duration(seconds: 3));
    await some(t, 2);
    expect(label('تحديث المعلومات'), findsOneWidget);
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('أثناء القراءة: يدور ولا تتكرّر بنقرةٍ ثانية؛ وعنوانٌ جديد ⇒ كرت الجهاز يفحص عليه', (t) async {
    await open(t, _sub());
    server.reply('GET', _path, 200, _rows(ip: '10.20.30.99'));
    server.hold('GET', _path);
    final signal = SubscriberRefreshSignal.tick.value;
    await press(t);
    expect(label('جارٍ التحديث…'), findsOneWidget);
    expect(t.widget<OutlinedButton>(button).onPressed, isNull);
    server.release('GET', _path);
    await some(t);
    expect(find.text('10.20.30.99'), findsWidgets);
    expect(SubscriberRefreshSignal.tick.value, signal + 1);
    await close(t);
  });

  testWidgets('تعذّرت: الأرقام كما هي ويُقال، والزرّ يعود ليُعاد', (t) async {
    await open(t, _sub());
    server.reply('GET', _path, 503, {'success': false, 'message': 'الشركة لا تستجيب'});
    await press(t);
    // 503 يُعاد تلقائيّاً قبل أن يُقال «تعذّر» — والزرّ يدور حتى ذلك
    expect(label('جارٍ التحديث…'), findsOneWidget);
    for (var i = 0; i < 40 && label('جارٍ التحديث…').evaluate().isNotEmpty; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
    await some(t, 3);
    expect(find.text('7.3 GB'), findsOneWidget);
    expect(find.text('تعذّر تحديث المعلومات — أعد المحاولة'), findsOneWidget);
    expect(label('تحديث المعلومات'), findsOneWidget);
    await close(t);
  });

  testWidgets('ليس بين المتّصلين: «غير متّصل الآن» ولا أرقام جلسةٍ ميّتة؛ ويعود متّصلاً من «عنوان الجهاز»', (t) async {
    await open(t, _sub(pinned: '10.1.1.7'));
    server.reply('GET', _path, 200, _rows(user: 'someone@demo'));
    await press(t);
    expect(find.text('غير متّصل الآن'), findsOneWidget);
    expect(find.text('7.3 GB'), findsNothing);
    expect(find.text('10.1.1.7'), findsWidgets, reason: 'عنوانه المثبَّت باقٍ');
    server.reply('GET', _path, 200, _rows());
    await t.pump(const Duration(seconds: 6));
    await t.ensureVisible(button);
    await some(t, 5);
    await press(t);
    expect(find.text('9.0 GB'), findsOneWidget);
    await close(t);
  });

  testWidgets('«كل الشركات»: من شركة المشترك هو (مفتاحها على الطلب)، وطازجةً لا من المخبّأ', (t) async {
    server.echoCompanyKey = true;
    MergedMode.data.value = const MergedCompaniesData(routing: true, writes: true, companies: [
      MergedCompany(key: _key, code: 'jt', username: 'u', name: 'شركة ب', provider: MergedProvider.sas4, colorIndex: 1,
          adminId: 'jt:20', ns: 'jt', currency: 'IQD', home: false, status: MergedStatus.ok, index: 1),
    ]);
    server.reply('GET', _path, 200, _rows());
    server.reply('GET', '/api/v2/subscribers', 200, {'success': true, 'data': const []});
    await open(t, _sub(company: _key));
    await press(t);
    expect(find.text('9.0 GB'), findsOneWidget);
    server.reply('GET', _path, 200, _rows(dl: 10737418240));
    await t.pump(const Duration(seconds: 4));
    await press(t);
    expect(find.text('10.0 GB'), findsOneWidget);
    final calls = server.calls('GET', _path);
    expect(calls.length, 2);
    expect({for (final c in calls) c.headers['x-company-key']}, {_key});
    await close(t);
  });

  testWidgets('٣٢٠ بخطٍّ ×١٫٢ وبالداكن: بلا قصٍّ ولا فيض', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await open(t, _sub(), v: const SimVariant(320, dark: true));
    server.reply('GET', _path, 200, _rows());
    await press(t);
    expect(t.takeException(), isNull);
    await close(t);
  });
}
