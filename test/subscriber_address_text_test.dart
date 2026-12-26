import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/subscriber_contacts_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/location_sheets.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_v3.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/services/subscriber_address_index.dart';
import 'package:rad_mysvcs/services/subscriber_contacts_index.dart';

import 'sim_el/sim_harness.dart';

/// «اكتب الموقع» (المالك ٢٦ ديسمبر: «باضافة الموقع نريد كتابه الموقع كتابه ويظهر بورقة المشترك بكارد المشترك»): نصٌّ يكتبه الوكيل
/// في ورقة الموقع، يُحفظ على خادمنا (عمود address_text بأرقام التواصل) لا الساس — فحفظه وحده لا يكتب الإحداثيّات ولا يفصل المشترك،
/// ولا يمسّ الرقمين الإضافيّين؛ ويظهر بكرت القائمة. خادمٌ أقدم (بلا علامة address) ⇒ لا حقل.
const _v = SimVariant(390, dark: false);
const _path = SubscriberContactsApi.path;

Subscriber _sub({bool gps = false}) => Subscriber.fromJson({
      'idx': '900004',
      'username': 'ali.hasan',
      'firstname': 'علي حسن',
      'phone': '07701234567',
      'expiration': '2026-12-01 18:00:00',
      'remaining_days': 17,
      if (gps) 'latitude': 33.315,
      if (gps) 'longitude': 44.366,
    });

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'myservices'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
    SubscriberAddressIndex.reset();
    SubscriberAddressIndex.debugFetch = null;
  });

  tearDown(() {
    PermissionsService.debugReset();
    SubscriberAddressIndex.debugFetch = null;
    SubscriberAddressIndex.reset();
  });

  Future<void> openSheet(WidgetTester t, Subscriber sub) async {
    await pumpSim(t, _v, home: (_) => simLauncher((ctx) => showLocationEditSheet(ctx, sub: sub)));
    await t.tap(find.text(simOpenLabel));
    await t.pumpAndSettle();
  }

  test('النموذج: الموقع وحده صفٌّ لا null، و«لا أرقام» كما كان، وخادمٌ أقدم بلا الحقل', () {
    final a = SubscriberContacts.fromJson({'wa_phone2': null, 'tg_contact': null, 'address_text': ' حي الجامعة '});
    expect(a, isNotNull);
    expect(a!.addressText, 'حي الجامعة');
    expect(a.isEmpty, isTrue, reason: 'الموقع ليس رقماً');
    expect(a.hasAddress, isTrue);
    expect(SubscriberContacts.fromJson({'wa_phone2': '', 'tg_contact': '', 'address_text': ''}), isNull);
    final old = SubscriberContacts.fromJson({'wa_phone2': '07801234567', 'tg_contact': null});
    expect(old!.addressText, isNull);
    expect(old.hasAddress, isFalse);
  });

  testWidgets('ورقة الموقع: الحقل بنصّه المحفوظ، والحفظ يرسل الموقع وحده — لا الرقمين ولا الإحداثيّات — والكرت يعرفه فوراً', (t) async {
    server.reply('GET', _path, 200, {
      'success': true,
      'enabled': true,
      'address': true,
      'contact': {'wa_phone2': '07801234567', 'tg_contact': null, 'address_text': 'حي الجامعة'},
    });
    server.on('PUT', _path, (o) {
      final b = o.data as Map;
      return SimReply(200, {
        'success': true,
        'contact': {'wa_phone2': '07801234567', 'tg_contact': null, 'address_text': b['address_text']},
      });
    });
    final sub = _sub(gps: true);
    await openSheet(t, sub);
    final field = find.byKey(const ValueKey('location-address-text'));
    expect(field, findsOneWidget);
    expect(t.widget<TextField>(field).controller!.text, 'حي الجامعة');
    expect(find.byKey(const ValueKey('location-address-locked')), findsNothing);

    await t.enterText(field, 'قرب جامع النور');
    await t.pump();
    await t.tap(find.text('حفظ').last);
    await t.pumpAndSettle();

    final puts = server.bodies('PUT', _path);
    expect(puts, hasLength(1));
    expect(puts.single, {'username': 'ali.hasan', 'address_text': 'قرب جامع النور'}, reason: 'لا wa_phone2 ولا tg_contact — يبقيان');
    expect(server.calls('PATCH', '/api/v2/subscribers/900004/location'), isEmpty, reason: 'الإحداثيّات لم تتغيّر ⇒ لا كتابة بالساس');
    expect(SubscriberAddressIndex.addressOf(sub), 'قرب جامع النور');
    await simDrain(t);
  });

  testWidgets('خادمٌ أقدم (بلا علامة address): لا حقل — فلا حفظٌ بلا الرقمين يمسحهما', (t) async {
    server.reply('GET', _path, 200, {
      'success': true,
      'enabled': true,
      'contact': {'wa_phone2': '07801234567', 'tg_contact': null},
    });
    await openSheet(t, _sub());
    expect(find.byKey(const ValueKey('location-address-text')), findsNothing);
    expect(server.calls('PUT', _path), isEmpty);
  });

  testWidgets('موظّفٌ بلا «تعديل المشترك»: الحقل ظاهرٌ مقفلٌ بسببه (لا مخفيّ)', (t) async {
    PermissionsService.debugSet(isEmployee: true);
    server.reply('GET', _path, 200, {
      'success': true,
      'enabled': true,
      'address': true,
      'contact': {'address_text': 'حي الجامعة'},
    });
    await openSheet(t, _sub());
    final field = find.byKey(const ValueKey('location-address-text'));
    expect(field, findsOneWidget);
    expect(t.widget<TextField>(field).enabled, isFalse);
    expect(find.byKey(const ValueKey('location-address-locked')), findsOneWidget);
  });

  test('الفهرس: المفتوحة بطلبٍ واحد، والمحفوظ يظهر فوراً، والخروج يمسحه', () async {
    var n = 0;
    SubscriberAddressIndex.debugFetch = (key) async {
      n++;
      return (supported: true, addr: {'ali.hasan': 'حي الجامعة'});
    };
    final sub = _sub();
    expect(SubscriberAddressIndex.addressOf(sub), isNull);
    await Future.wait([SubscriberAddressIndex.ensure(), SubscriberAddressIndex.ensure()]);
    expect(n, 1, reason: 'طلبٌ واحدٌ للمتزامنين');
    expect(SubscriberAddressIndex.addressOf(sub), 'حي الجامعة');
    await SubscriberAddressIndex.ensure();
    expect(n, 1, reason: 'ضمن المدّة لا جلب');
    SubscriberAddressIndex.remember(sub, 'قرب جامع النور');
    expect(SubscriberAddressIndex.addressOf(sub), 'قرب جامع النور');
    SubscriberAddressIndex.remember(sub, '');
    expect(SubscriberAddressIndex.addressOf(sub), isNull);
    SubscriberAddressIndex.reset();
    expect(SubscriberAddressIndex.addressOf(sub), isNull);
  });

  test('طلبٌ واحد لكلّ الصفحة: من يرى الهواتف يقرأ الموقع من جلب فهرس الأرقام نفسه، وردّ جلسةٍ سابقة لا يُحفظ', () async {
    final sub = _sub();
    SubscriberAddressIndex.reset(); // يربط الردّ بهذا الفهرس
    server.reply('GET', '$_path/all', 200, {
      'success': true,
      'enabled': true,
      'address': true,
      'contacts': {
        'ali.hasan': {'wa_phone2': '07801234567', 'tg_contact': null, 'send_to': 'sas', 'address_text': 'حي الجامعة', 'updated_at': null},
      },
    });
    await SubscriberContactsApi.allContacts();
    expect(SubscriberAddressIndex.addressOf(sub), 'حي الجامعة');
    expect(server.calls('GET', '$_path/all'), hasLength(1));
    // ردٌّ بدأ قبل الخروج ووصل بعده ⇒ لا يُحفظ
    final f = SubscriberContactsApi.allContacts();
    SubscriberAddressIndex.reset();
    await f;
    expect(SubscriberAddressIndex.addressOf(sub), isNull);
  });

  test('البحث السريع يجلب الأرقام قبل فتح القائمة: مواقع ردّه لا تضيع، ولا طلب ثانٍ بعدها', () async {
    // تطبيقٌ أقلع للتوّ: لم يربط أحدٌ بعد
    SubscriberContactsApi.onAddresses = null;
    SubscriberContactsApi.addressesGen = null;
    SubscriberContactsIndex.reset();
    addTearDown(SubscriberContactsIndex.reset);
    server.reply('GET', '$_path/all', 200, {
      'success': true,
      'enabled': true,
      'address': true,
      'contacts': {
        'ali.hasan': {'wa_phone2': null, 'tg_contact': null, 'address_text': 'حي الجامعة'},
      },
    });
    await SubscriberContactsIndex.ensure();
    expect(SubscriberAddressIndex.addressOf(_sub()), 'حي الجامعة');
    await SubscriberAddressIndex.ensure();
    expect(server.calls('GET', '$_path/all'), hasLength(1));
  });

  testWidgets('كرت القائمة: سطر الموقع المكتوب برمز الدبّوس حين يُكتب — وبلا نصّ لا سطر', (t) async {
    final sub = _sub();
    SubscriberAddressIndex.debugFetch = (key) async => (supported: true, addr: {'ali.hasan': 'حي الجامعة قرب جامع النور'});
    await SubscriberAddressIndex.ensure();
    await pumpSim(t, _v, home: (_) => Scaffold(
          body: ListView(children: [
            SubscriberCardV3(sub: sub, selected: false, onTap: () {}, onLongPress: () {}),
          ]),
        ));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('sub-card-address')), findsOneWidget);
    expect(find.text('حي الجامعة قرب جامع النور'), findsOneWidget);
    SubscriberAddressIndex.remember(sub, '');
    await t.pump();
    expect(find.byKey(const ValueKey('sub-card-address')), findsNothing);
  });
}
