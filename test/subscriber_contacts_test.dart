import 'dart:async';

import 'package:dio/dio.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/subscriber_contacts_api.dart';
import 'package:rad_mysvcs/core/platform/app_platform.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_contacts_card.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «أرقام تواصل إضافيّة» (المالك ١٤ نوفمبر: «اضافة امكانيه اضافة رقم واتساب ومعرف او رقم تلي كرام للمشترك … يستعين بالرقم الثاني …
/// بمعرف تلي»): المتحكّم يجلبها مرّة، والورقة (من «المزيد») تحفظ الحقلين (PUT) وتُظهر خطأ الخادم تحت حقله، والمفتاح المطفأ ⇒ لا
/// ورقة، و«كل الشركات» ⇒ بشركة المشترك ومرجع نافذته (الدفعة ب، ٢١ نوفمبر). عرضها داخل بطاقة الهويّة (المالك ١٤ نوفمبر: «يظهرهن هنا وي كارت») ⇒
/// subscriber_hero_contacts_test.dart.
const _v = SimVariant(390, dark: false);
const _path = SubscriberContactsApi.path;

Subscriber _sub({String? companyKey}) => Subscriber.fromJson({
      'idx': '900004',
      'username': 'ali.hasan',
      'firstname': 'علي حسن',
      'phone': '07701234567',
      'expiration': '2026-12-01 18:00:00',
      'remaining_days': 17,
    }).withCompany(companyKey);

final _realPick = SubscriberContactsController.pickPhone;

/// دليل أسماءٍ وهميّ: يُرجع [phone] (كما تُرجعه دالّة «إضافة مشترك» بعد تنظيفها) أو [error]، ويَعُدّ الفتحات.
int _picks = 0;
void _fakePick({String? phone, String? error}) {
  _picks = 0;
  SubscriberContactsController.pickPhone = () async {
    _picks++;
    return (phone: phone, error: error);
  };
}

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'myservices'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
  });

  tearDown(() {
    PermissionsService.debugReset();
    SubscriberContactsController.pickPhone = _realPick;
    AppPlatform.debugIsDesktop = null;
  });

  /// المتحكّم كما تملكه شاشة المشترك (يجلب عند إنشائه)، وزرٌّ يفتح ورقته كما يفتحها «المزيد».
  Future<SubscriberContactsController> open(WidgetTester t, {Subscriber? sub}) async {
    final c = SubscriberContactsController(sub ?? _sub());
    addTearDown(c.dispose);
    await pumpSim(t, _v, home: (_) => simLauncher((ctx) => c.edit(ctx)));
    unawaited(c.load());
    await t.pumpAndSettle();
    return c;
  }

  testWidgets('أرقامٌ قائمة: تظهر بالكرت، و«تعديل» يحفظ الحقلين ويُرسل رقم المشترك ليُرفض الرقم نفسه', (t) async {
    server.reply('GET', _path, 200, {'success': true, 'enabled': true, 'contact': {'wa_phone2': '07801234567', 'tg_contact': '@ali_hasan'}});
    server.on('PUT', _path, (o) {
      final b = o.data as Map;
      return SimReply(200, {'success': true, 'contact': {'wa_phone2': b['wa_phone2'], 'tg_contact': '@ali_new'}});
    });
    final c = await open(t);
    expect(server.calls('GET', _path).single.queryParameters['username'], 'ali.hasan');
    expect(c.contact?.waPhone2, '07801234567');
    expect(c.contact?.tgContact, '@ali_hasan');

    await simOpen(t);
    await t.enterText(find.byKey(const ValueKey('sub-contacts-wa_phone2')), '07901234567');
    await t.enterText(find.byKey(const ValueKey('sub-contacts-tg_contact')), 'ali_new');
    await t.pumpAndSettle();
    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    expect(server.bodies('PUT', _path).single,
        {'username': 'ali.hasan', 'wa_phone2': '07901234567', 'tg_contact': 'ali_new', 'phone': '07701234567', 'send_to': 'sas'});
    expect(c.contact?.waPhone2, '07901234567', reason: 'ما حُفظ يصل البطاقة عبر المتحكّم');
    expect(c.contact?.tgContact, '@ali_new');
    await simDrain(t);
  });

  testWidgets('خطأ الخادم بحقله: يظهر تحت الحقل والورقة باقية', (t) async {
    server.reply('GET', _path, 200, {'success': true, 'enabled': true, 'contact': {'wa_phone2': '07801234567'}});
    server.reply('PUT', _path, 400, {'success': false, 'field': 'wa_phone2', 'message': 'رقم الواتساب غير صحيح — اكتبه مثل 07701234567'});
    final c = await open(t);
    await simOpen(t);
    await t.enterText(find.byKey(const ValueKey('sub-contacts-wa_phone2')), '0770');
    await t.pumpAndSettle();
    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    expect(find.text('رقم الواتساب غير صحيح — اكتبه مثل 07701234567'), findsOneWidget);
    expect(find.byKey(const ValueKey('sub-contacts-wa_phone2')), findsOneWidget, reason: 'الورقة باقية للتصحيح');
    expect(c.contact?.waPhone2, '07801234567');
    await simDrain(t);
  });

  testWidgets('بلا أرقام: الإضافة من الورقة تملأ المتحكّم (فتظهر بالبطاقة)', (t) async {
    server.reply('GET', _path, 200, {'success': true, 'enabled': true, 'contact': null});
    server.reply('PUT', _path, 200, {'success': true, 'contact': {'wa_phone2': null, 'tg_contact': '@ali_hasan'}});
    final c = await open(t);
    expect(c.contact, isNull);
    expect(c.ready && c.enabled, isTrue);
    await simOpen(t);
    await t.enterText(find.byKey(const ValueKey('sub-contacts-tg_contact')), '@ali_hasan');
    await t.pumpAndSettle();
    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    expect(c.contact?.tgContact, '@ali_hasan');
    expect(c.contact?.waPhone2, isNull, reason: 'الواتساب الفارغ لا يُخترع');
    await simDrain(t);
  });

  testWidgets('حذف الرقمين والموقع المكتوب باقٍ: «حُذفت الأرقام» لا «حُفظت»، والموقع يبقى بالمتحكّم', (t) async {
    server.reply('GET', _path, 200, {
      'success': true, 'enabled': true, 'address': true,
      'contact': {'wa_phone2': '07801234567', 'tg_contact': null, 'address_text': 'حي الجامعة'},
    });
    server.reply('PUT', _path, 200, {'success': true, 'contact': {'wa_phone2': null, 'tg_contact': null, 'address_text': 'حي الجامعة'}});
    final c = await open(t);
    await simOpen(t);
    await t.enterText(find.byKey(const ValueKey('sub-contacts-wa_phone2')), '');
    await t.pumpAndSettle();
    await t.tap(find.text('حفظ'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('حُذفت الأرقام'), findsOneWidget);
    expect(find.text('حُفظت الأرقام'), findsNothing);
    await t.pumpAndSettle();
    expect(server.bodies('PUT', _path).single.containsKey('address_text'), isFalse, reason: 'ورقة الأرقام لا تمسّ الموقع');
    expect(c.contact?.addressText, 'حي الجامعة');
    expect(c.contact?.isEmpty, isTrue);
    await simDrain(t);
  });

  test('تحديثٌ تعذّر بعد جلبٍ ناجح يُبقي ما عُرف — والجلب الأوّل المتعذّر ليس معرفة، والمفتاح المطفأ يُطبَّق', () async {
    final c = SubscriberContactsController(_sub());
    addTearDown(c.dispose);
    const down = {'success': false, 'message': 'تعذّر الآن — حاول بعد قليل'};
    server.reply('GET', _path, 409, down);
    await c.load();
    expect((c.ready, c.enabled, c.contact), (false, false, null), reason: 'أوّل جلبٍ تعذّر ⇒ لا حفظ ولا عرض');
    server.reply('GET', _path, 200, {'success': true, 'enabled': true, 'contact': {'wa_phone2': '07801234567', 'tg_contact': '@ali_hasan'}});
    await c.load();
    expect((c.ready, c.enabled, c.contact?.waPhone2), (true, true, '07801234567'));
    server.reply('GET', _path, 409, down);
    await c.load();
    expect((c.ready, c.enabled, c.contact?.waPhone2, c.contact?.tgContact), (true, true, '07801234567', '@ali_hasan'));
    server.reply('GET', _path, 200, {'success': true, 'enabled': false, 'contact': null});
    await c.load();
    expect((c.ready, c.enabled, c.contact), (true, false, null));
  });

  testWidgets('المفتاح مطفأ للحساب: لا ورقة', (t) async {
    server.reply('GET', _path, 200, {'success': true, 'enabled': false, 'contact': null});
    final c = await open(t);
    expect(c.enabled, isFalse);
    await simOpen(t);
    expect(find.byType(TextField), findsNothing);
    await simDrain(t);
  });

  testWidgets('«كل الشركات» (الدفعة ب، ٢١ نوفمبر): الجلب والحفظ لشركة المشترك بمرجع نافذته (يوزره) — لا شيء للمفتوحة', (t) async {
    const key = 'c0000000000b2';
    final ref = 'r_${'k' * 22}';
    server.echoCompanyKey = true;
    final prev = AccountApi.tokenSource;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    addTearDown(() {
      AccountApi.tokenSource = prev;
      CompanyRefs.reset();
    });
    // نافذة المشترك فُتحت في شركته (صفحته) — الخادم سكّ مرجعها، والعميل يحفظه بيوزره أيضاً
    CompanyRefs.reset();
    CompanyRefs.capture(key, 'GET', '/api/v2/subscribers/900004', Headers.fromMap({'x-company-ref': [ref]}),
        {'success': true, 'data': {'idx': '900004', 'username': 'ali.hasan'}});
    server.reply('GET', _path, 200, {'success': true, 'enabled': true, 'contact': {'wa_phone2': '07801234567'}});
    server.on('PUT', _path, (o) {
      final b = o.data as Map;
      return SimReply(200, {'success': true, 'contact': {'wa_phone2': b['wa_phone2'], 'tg_contact': null}});
    });
    final c = await open(t, sub: _sub(companyKey: key));
    final g = server.calls('GET', _path).single;
    expect([g.headers['x-company-key'], g.queryParameters['username']], [key, 'ali.hasan'], reason: 'من شركة المشترك');
    expect(c.ready && c.enabled, isTrue);
    expect(c.contact?.waPhone2, '07801234567');
    await simOpen(t);
    await t.enterText(find.byKey(const ValueKey('sub-contacts-wa_phone2')), '07901234567');
    await t.pumpAndSettle();
    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    final p = server.calls('PUT', _path).single;
    expect([p.headers['x-company-key'], p.headers['x-company-ref']], [key, ref], reason: 'لشركته بمرجع نافذته');
    expect((p.data as Map)['username'], 'ali.hasan');
    expect(server.requests.where((o) => o.method != 'GET' && o.headers['x-company-key'] == null), isEmpty, reason: 'لا كتابة للمفتوحة');
    expect(c.contact?.waPhone2, '07901234567');
    await simDrain(t);
  });

  testWidgets('الموظّف بلا subscribers.edit: الأرقام تُقرأ (تظهر بالبطاقة) — والإضافة مقفلةٌ بمكانها في «المزيد»', (t) async {
    PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true});
    server.reply('GET', _path, 200, {'success': true, 'enabled': true, 'contact': {'wa_phone2': '07801234567'}});
    final c = await open(t);
    expect(c.ready && c.enabled, isTrue);
    expect(c.contact?.waPhone2, '07801234567');
    await simDrain(t);
  });
  // ── دليل الأسماء (المالك ٣٠ نوفمبر بلقطة الورقة: «اريدها تظهر مثل التعديل يعني يجلب رقم من الهاتف دليل الهاتف ويصححه اشبه بعمليه
  // اضافة مشترك الدالة موجوده هناك») ──

  testWidgets('دليل الأسماء: زرٌّ بالحقلين، والرقم المختار بصيغته المحلّيّة (+964… ⇒ 07…) ويُحفظ كما ظهر', (t) async {
    server.reply('GET', _path, 200, {'success': true, 'enabled': true, 'contact': null});
    server.on('PUT', _path, (o) {
      final b = o.data as Map;
      return SimReply(200, {'success': true, 'contact': {'wa_phone2': b['wa_phone2'], 'tg_contact': '+9647701112233'}});
    });
    final c = await open(t);
    await simOpen(t);
    expect(find.byKey(const ValueKey('sub-contacts-wa_phone2-pick')), findsOneWidget);
    expect(find.byKey(const ValueKey('sub-contacts-tg_contact-pick')), findsOneWidget);
    expect(find.byTooltip('اختر من دليل الأسماء'), findsNWidgets(2));

    _fakePick(phone: '+9647801234567');
    await t.tap(find.byKey(const ValueKey('sub-contacts-wa_phone2-pick')));
    await t.pumpAndSettle();
    expect(_picks, 1);
    expect(t.widget<TextField>(find.byKey(const ValueKey('sub-contacts-wa_phone2'))).controller!.text, '07801234567');

    _fakePick(phone: '009647701112233');
    await t.tap(find.byKey(const ValueKey('sub-contacts-tg_contact-pick')));
    await t.pumpAndSettle();
    expect(t.widget<TextField>(find.byKey(const ValueKey('sub-contacts-tg_contact'))).controller!.text, '07701112233');

    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    expect(server.bodies('PUT', _path).single,
        {'username': 'ali.hasan', 'wa_phone2': '07801234567', 'tg_contact': '07701112233', 'phone': '07701234567', 'send_to': 'sas'});
    expect(c.contact?.waPhone2, '07801234567');
    await simDrain(t);
  });

  testWidgets('دليل الأسماء: الصيغ الشائعة تُصحَّح، والأجنبيّ يبقى بـ+ (الخادم يقبله بها وحدها)', (t) async {
    server.reply('GET', _path, 200, {'success': true, 'enabled': true, 'contact': null});
    await open(t);
    await simOpen(t);
    final wa = find.byKey(const ValueKey('sub-contacts-wa_phone2'));
    for (final (picked, shown) in const [
      ('9647801234567', '07801234567'),
      ('7801234567', '07801234567'),
      ('07801234567', '07801234567'),
      ('+447911123456', '+447911123456'),
    ]) {
      _fakePick(phone: picked);
      await t.tap(find.byKey(const ValueKey('sub-contacts-wa_phone2-pick')));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(wa).controller!.text, shown, reason: picked);
    }
    await simDrain(t);
  });

  testWidgets('دليل الأسماء: خطؤه رسالةٌ والحقل كما هو، وخطأ الخادم بالحقل يزول باختيارٍ جديد', (t) async {
    server.reply('GET', _path, 200, {'success': true, 'enabled': true, 'contact': {'wa_phone2': '07801234567'}});
    server.reply('PUT', _path, 400, {'success': false, 'field': 'wa_phone2', 'message': 'رقم الواتساب غير صحيح — اكتبه مثل 07701234567'});
    await open(t);
    await simOpen(t);
    final wa = find.byKey(const ValueKey('sub-contacts-wa_phone2'));

    _fakePick(error: 'الجهة المختارة لا تحتوي على رقم هاتف');
    await t.tap(find.byKey(const ValueKey('sub-contacts-wa_phone2-pick')));
    await t.pumpAndSettle();
    expect(find.text('الجهة المختارة لا تحتوي على رقم هاتف'), findsOneWidget);
    expect(t.widget<TextField>(wa).controller!.text, '07801234567', reason: 'لا يُمسح ما كُتب');
    await simDrain(t); // الرسالة تطفو فوق «حفظ» حتى تختفي

    _fakePick(); // إلغاء الاختيار: لا رسالة ولا تغيير
    await t.tap(find.byKey(const ValueKey('sub-contacts-wa_phone2-pick')));
    await t.pumpAndSettle();
    expect(t.widget<TextField>(wa).controller!.text, '07801234567');

    await t.enterText(wa, '0770');
    await t.pumpAndSettle();
    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    expect(find.text('رقم الواتساب غير صحيح — اكتبه مثل 07701234567'), findsOneWidget);
    _fakePick(phone: '+9647901234567');
    await t.tap(find.byKey(const ValueKey('sub-contacts-wa_phone2-pick')));
    await t.pumpAndSettle();
    expect(t.widget<TextField>(wa).controller!.text, '07901234567');
    expect(find.text('رقم الواتساب غير صحيح — اكتبه مثل 07701234567'), findsNothing, reason: 'اختيارٌ جديد ⇒ خطأ القديم يزول');
    await simDrain(t);
  });

  testWidgets('ويندوز (لا دليل أسماء): لا زرّ — كورقة إضافة المشترك', (t) async {
    AppPlatform.debugIsDesktop = true;
    server.reply('GET', _path, 200, {'success': true, 'enabled': true, 'contact': null});
    await open(t);
    await simOpen(t);
    expect(find.byKey(const ValueKey('sub-contacts-wa_phone2')), findsOneWidget);
    expect(find.byTooltip('اختر من دليل الأسماء'), findsNothing);
    await simDrain(t);
  });

  testWidgets('«رقم الإرسال» (١٠ ديسمبر): المفتاح مع الثاني، يُحفظ send_to:wa2 والمتحكّم يحمله، ويفتح كما حُفظ', (t) async {
    server.reply('GET', _path, 200, {'success': true, 'enabled': true, 'contact': {'wa_phone2': '07801234567', 'tg_contact': null, 'send_to': 'sas'}});
    server.on('PUT', _path, (o) {
      final b = o.data as Map;
      return SimReply(200, {'success': true, 'contact': {'wa_phone2': b['wa_phone2'], 'tg_contact': null, 'send_to': b['send_to']}});
    });
    final c = await open(t);
    expect(c.contact?.sendToSecond, isFalse);
    await simOpen(t);
    final sw = find.byKey(const ValueKey('sub-contacts-send-to-switch'));
    expect(t.widget<Switch>(sw).value, isFalse);
    await t.tap(sw);
    await t.pumpAndSettle();
    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    expect(server.bodies('PUT', _path).single['send_to'], 'wa2');
    expect(c.contact?.sendToSecond, isTrue, reason: 'ما حُفظ يصل البطاقة');
    await simOpen(t);
    expect(t.widget<Switch>(find.byKey(const ValueKey('sub-contacts-send-to-switch'))).value, isTrue, reason: 'يفتح كما حُفظ');
    await simDrain(t);
  });

  testWidgets('«رقم الإرسال»: بلا ثانٍ المفتاح مقفلٌ وسببه، والكتابة تفتحه، والمسح يعيده للأوّل', (t) async {
    server.reply('GET', _path, 200, {'success': true, 'enabled': true, 'contact': null});
    server.on('PUT', _path, (o) => SimReply(200, {'success': true, 'contact': {'wa_phone2': null, 'tg_contact': '@ali_new'}}));
    await open(t);
    await simOpen(t);
    final sw = find.byKey(const ValueKey('sub-contacts-send-to-switch'));
    expect(t.widget<Switch>(sw).onChanged, isNull, reason: 'مقفل بلا ثانٍ');
    expect(find.text('اكتب الرقم الثاني أوّلاً.'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('sub-contacts-wa_phone2')), '07801234567');
    await t.pumpAndSettle();
    expect(t.widget<Switch>(sw).onChanged, isNotNull);
    await t.tap(sw);
    await t.pumpAndSettle();
    expect(t.widget<Switch>(sw).value, isTrue);
    await t.enterText(find.byKey(const ValueKey('sub-contacts-wa_phone2')), '');
    await t.enterText(find.byKey(const ValueKey('sub-contacts-tg_contact')), 'ali_new');
    await t.pumpAndSettle();
    expect(t.widget<Switch>(sw).value, isFalse, reason: 'مُسح الثاني ⇒ الأوّل');
    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    expect(server.bodies('PUT', _path).single['send_to'], 'sas');
    await simDrain(t);
  });
}
