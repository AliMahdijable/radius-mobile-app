import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/pay_offers_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/pay_offers_strip.dart';
import 'package:rad_mysvcs/services/active_company.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_fonts.dart';

/// «عرض الشهرين الخاص» (فايبر الجزيرة، ٢ ديسمبر) — بالعربيّة وبخطّ التطبيق وبعرض هاتف أمام خادمٍ وهميّ بعقد الخادم الحقيقيّ
/// (21f010a: GET /api/v2/pay-offers، activation-data?offer=، activate بـofferId/offerPrice). ما يحرسه: النافذة تسأل بالطلب، السعر
/// يبدأ بمبلغ العرض، الطلب يحمل offerId وسعر البيع ونوع الدفع بلا method ولا cardPin، المحفظة الناقصة والسعر غير الصالح يقفلان الزرّ،
/// الموظّف بلا أسعار لا يرسل سعراً، النتيجة غير المؤكَّدة لا تُعاد، والشريط لصفحات فايبر الجزيرة وحدها.
void main() {
  late _Server server;

  setUpAll(() async {
    await loadAppFonts();
    WidgetController.hitTestWarningShouldBeFatal = true;
  });

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    server = _Server();
    ApiClient.dio.httpClientAdapter = server;
  });

  tearDown(() async {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
    await ActiveCompany.clear();
  });

  Future<void> asCompany(String code, {String adminId = 'ftth:1460'}) => ActiveCompany.saveFromLogin(
        sasUrl: 'https://$code.example',
        adminId: adminId,
        loginUsername: 'admin@demo',
        adminUsername: 'admin@demo',
        isEmployee: false,
        label: code == 'ftth' ? 'فايبر الجزيرة' : 'سوبرنت',
        sasCode: code,
      );

  Future<void> pumpApp(WidgetTester t, WidgetBuilder home, {GlobalKey<NavigatorState>? navKey}) async {
    t.view.physicalSize = const Size(360, 800);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(EasyLocalization(
      supportedLocales: const [Locale('ar'), Locale('en')],
      path: 'assets/translations',
      startLocale: const Locale('ar'),
      fallbackLocale: const Locale('ar'),
      saveLocale: false,
      assetLoader: const _DiskLoader(),
      child: Builder(
        builder: (ctx) => MaterialApp(
          navigatorKey: navKey,
          locale: ctx.locale,
          supportedLocales: ctx.supportedLocales,
          localizationsDelegates: ctx.localizationDelegates,
          home: Scaffold(body: Builder(builder: home)),
        ),
      ),
    ));
    await t.pumpAndSettle();
  }

  final sub = Subscriber.fromJson({
    'idx': '5101',
    'username': 'sub_offer_1',
    'firstname': 'احمد',
    'lastname': 'علي',
    'profile_id': 197,
    'profile_name': 'Speed Plus',
  });

  Future<void> openOffer(WidgetTester t) async {
    await pumpApp(
      t,
      (c) => Center(
        child: TextButton(onPressed: () => showActivateSheet(c, sub, offerId: '69931'), child: const Text('open')),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Finder priceField() => find.descendant(of: find.byKey(const ValueKey('offer-price')), matching: find.byType(TextField));

  Future<void> drainSnack(WidgetTester t) async {
    await t.pump(const Duration(seconds: 7));
    await t.pumpAndSettle();
  }

  group('PayOffersApi', () {
    test('on/items كما يقولها الخادم، الطلب الناقص يُسقط، on:false بلا طلبات، والفشل null', () async {
      server.offersReply = (200, {
        'success': true,
        'data': {
          'on': true,
          'items': [_item1, _item2, {'id': '7', 'username': 'x'}],
        },
      });
      final r = await PayOffersApi.list();
      expect(r!.on, isTrue);
      expect(r.items.map((e) => e.id), ['69931', '69932']);
      expect(r.items.first.idx, '5101');
      expect(r.items.first.amount, 35000);
      expect(r.items.first.title, 'عرض الشهرين الخاص');
      expect(r.items.last.idx, isNull);
      expect(server.offersQueries.last.containsKey('fresh'), isFalse);

      server.offersReply = (200, {'success': true, 'data': {'on': false, 'items': [_item1]}});
      final off = await PayOffersApi.list(fresh: true);
      expect(off!.on, isFalse);
      expect(off.items, isEmpty);
      expect(server.offersQueries.last['fresh'], '1');

      server.offersReply = (403, {'success': false, 'message': 'لا صلاحيّة'});
      expect(await PayOffersApi.list(), isNull);
    });
  });

  group('شيت الموافقة', () {
    testWidgets('يسأل بالطلب، بطاقة الطلب، السعر يبدأ بمبلغ العرض، و«موافقة وتفعيل العرض» مفتوح', (t) async {
      await openOffer(t);
      expect(server.activationDataQueries.single['offer'], '69931');
      expect(find.text('موافقة على العرض'), findsOneWidget);
      expect(find.byKey(const ValueKey('pay-offer-card')), findsOneWidget);
      expect(find.text('طلب «عرض الشهرين الخاص» — شهران'), findsOneWidget);
      expect(find.textContaining('بانتظار موافقتك حتى'), findsOneWidget);
      expect(find.text('يُخصم من محفظتك بموقع الشحن'), findsOneWidget);
      expect(t.widget<TextField>(priceField()).controller!.text, '35,000');
      expect(find.text('موافقة وتفعيل العرض'), findsOneWidget);
      // pay_rail.option = null لا يوقف العرض، ولا «طريقة التفعيل» (بطاقة)
      expect(find.text('غير متاح عبر موقع الشحن'), findsNothing);
      expect(find.text('طريقة التفعيل'), findsNothing);
    });

    testWidgets('الافتراض دين: offerId + offerPrice 35000 بلا method ولا cardPin، والإشعار «تمّت الموافقة»', (t) async {
      await openOffer(t);
      await t.tap(find.text('موافقة وتفعيل العرض'));
      await t.pumpAndSettle();
      final body = server.activateBodies.single;
      expect(body['offerId'], '69931');
      expect(body['offerPrice'], 35000);
      expect(body['paymentType'], 'non-cash');
      expect(body.containsKey('method'), isFalse, reason: 'غياب method = رصيد (محفظة موقع الشحن)');
      expect(body.containsKey('cardPin'), isFalse);
      expect(find.textContaining('تمّت الموافقة على «عرض الشهرين الخاص» وتفعّل المشترك'), findsOneWidget);
      await drainSnack(t);
    });

    testWidgets('جزئي وسعرٌ آخر: offerPrice 40000 وpartialAmount 10000', (t) async {
      await openOffer(t);
      await t.enterText(priceField(), '40000');
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('جزئي'));
      await t.pumpAndSettle();
      await t.tap(find.text('جزئي'));
      await t.pumpAndSettle();
      final partial = find.descendant(
        of: find.ancestor(of: find.text('المبلغ المدفوع نقداً'), matching: find.byType(Column)).first,
        matching: find.byType(TextField),
      );
      await t.enterText(partial.first, '10000');
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('موافقة وتفعيل العرض'));
      await t.tap(find.text('موافقة وتفعيل العرض'));
      await t.pumpAndSettle();
      final body = server.activateBodies.single;
      expect(body['offerPrice'], 40000);
      expect(body['paymentType'], 'partial-cash');
      expect(body['partialAmount'], 10000);
      await drainSnack(t);
    });

    testWidgets('اختصار الآلاف: «40» يُرسل 40,000 بلا انتظار خروج المؤشّر', (t) async {
      await openOffer(t);
      await t.enterText(priceField(), '40');
      await t.pump();
      await t.tap(find.text('موافقة وتفعيل العرض'));
      await t.pumpAndSettle();
      expect(server.activateBodies.single['offerPrice'], 40000);
      await drainSnack(t);
    });

    testWidgets('أقلّ من سعر الشراء ⇒ تنبيهٌ والزرّ مفتوح؛ الفارغ ⇒ «سعر البيع غير صالح» بلا طلب', (t) async {
      await openOffer(t);
      await t.enterText(priceField(), '3500');
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('offer-price-low')), findsOneWidget);
      expect(find.text('موافقة وتفعيل العرض'), findsOneWidget);
      await t.enterText(priceField(), '');
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('offer-price-bad')), findsOneWidget);
      expect(find.text('سعر البيع غير صالح'), findsOneWidget);
      await t.tap(find.text('سعر البيع غير صالح'));
      await t.pumpAndSettle();
      expect(server.activateBodies, isEmpty);
    });

    testWidgets('المحفظة لا تكفي ⇒ التنبيه و«الرصيد لا يكفي» مقفل بلا طلب', (t) async {
      server.offerEnough = false;
      server.walletBalance = 700;
      await openOffer(t);
      expect(find.byKey(const ValueKey('pay-offer-short')), findsOneWidget);
      expect(find.text('الرصيد لا يكفي'), findsOneWidget);
      await t.tap(find.text('الرصيد لا يكفي'));
      await t.pumpAndSettle();
      expect(server.activateBodies, isEmpty);
    });

    testWidgets('موظّفٌ أُخفيت عنه الأسعار: لا حقل سعر ولا مبلغ، والطلب بلا offerPrice', (t) async {
      PermissionsService.debugSet(
        isEmployee: true,
        permissions: const {'subscribers.view': true, 'subscribers.activate': true},
        hidden: const {'prices'},
      );
      await openOffer(t);
      expect(priceField(), findsNothing);
      expect(find.text('يُخصم من محفظتك بموقع الشحن'), findsNothing);
      await t.tap(find.text('موافقة وتفعيل العرض'));
      await t.pumpAndSettle();
      final body = server.activateBodies.single;
      expect(body['offerId'], '69931');
      expect(body.containsKey('offerPrice'), isFalse);
      await drainSnack(t);
    });

    testWidgets('نتيجةٌ غير مؤكَّدة ⇒ رسالة الخادم، والزرّ يُقفل فلا طلب ثانٍ', (t) async {
      server.activateReply = (409, {'success': false, 'code': 'OUTCOME_UNKNOWN', 'message': 'لم يتأكّد موقع الشحن من الطلب بعد — راجع بعد دقيقة'});
      await openOffer(t);
      await t.tap(find.text('موافقة وتفعيل العرض'));
      await t.pumpAndSettle();
      expect(find.textContaining('لم يتأكّد موقع الشحن من الطلب بعد'), findsOneWidget);
      expect(find.text('راجع انتهاء المشترك أوّلاً'), findsOneWidget);
      // الزرّ مقفل (والإشعار فوقه) — لا ضغطة ثانية تصل
      expect(t.widget<SheetFooterBar>(find.byType(SheetFooterBar)).enabled, isFalse);
      expect(server.activateBodies, hasLength(1));
      await drainSnack(t);
    });
  });

  group('الشريط والقائمة', () {
    testWidgets('صفحة فايبر الجزيرة ⇒ «2 طلبات…» ⇒ القائمة؛ بلا رقم مشترك زرّه مقفل؛ «موافقة» تفتح النافذة بالطلب', (t) async {
      await asCompany('ftth');
      server.offersReply = (200, {'success': true, 'data': {'on': true, 'items': [_item1, _item2]}});
      await pumpApp(t, (_) => const Column(children: [PayOffersStrip()]));
      expect(find.textContaining('طلبات «عرض الشهرين» بانتظار موافقتك'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('pay-offers-strip')));
      await t.pumpAndSettle();
      expect(server.offersQueries.last['fresh'], '1', reason: 'القائمة تُقرأ طازجةً عند الفتح');
      expect(find.byKey(const ValueKey('pay-offer-69931')), findsOneWidget);
      expect(find.textContaining('المهلة حتى'), findsNWidgets(2));
      final second = t.widget<FilledButton>(find.byKey(const ValueKey('pay-offer-approve-69932')));
      expect(second.onPressed, isNull);
      expect(find.text('تعذّر إيجاد المشترك في الساس الآن — أعد بعد قليل'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('pay-offer-approve-69931')));
      await t.pumpAndSettle();
      expect(find.text('موافقة على العرض'), findsOneWidget);
      expect(server.activationDataQueries.last['offer'], '69931');
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('صفحةٌ أخرى (سوبرنت) ⇒ لا سؤال ولا شريط؛ والمفتاح مطفأ ⇒ لا شريط', (t) async {
      await asCompany('supernet', adminId: '2251');
      await pumpApp(t, (_) => const Column(children: [PayOffersStrip()]));
      expect(server.offersQueries, isEmpty);
      expect(find.byKey(const ValueKey('pay-offers-strip')), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());

      await asCompany('ftth');
      server.offersReply = (200, {'success': true, 'data': {'on': false, 'items': <Object>[]}});
      await pumpApp(t, (_) => const Column(children: [PayOffersStrip()]));
      expect(server.offersQueries, hasLength(1));
      expect(find.byKey(const ValueKey('pay-offers-strip')), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('الإشعار pay_offer ⇒ قائمة الطلبات؛ وغيره لا يُلتقط', (t) async {
      await asCompany('ftth');
      server.offersReply = (200, {'success': true, 'data': {'on': true, 'items': [_item1]}});
      final navKey = GlobalKey<NavigatorState>();
      await pumpApp(t, (_) => const SizedBox.shrink(), navKey: navKey);
      expect(await openPayOfferPush(navKey.currentState!, const {'type': 'renew_request'}), isFalse);
      final done = openPayOfferPush(navKey.currentState!, const {'type': 'pay_offer', 'offer_id': '69931'});
      await t.pumpAndSettle();
      expect(find.text('طلبات العرض'), findsOneWidget);
      expect(find.byKey(const ValueKey('pay-offer-69931')), findsOneWidget);
      navKey.currentState!.pop();
      await t.pumpAndSettle();
      expect(await done, isTrue);
    });
  });
}

const _item1 = {
  'id': '69931', 'username': 'sub_offer_1', 'offer_name': 'عرض الشهرين الخاص', 'offer_type': 'عرض خاص', 'amount': 35000, 'months': 2,
  'expires_at': '2026-12-02 21:05', 'created_at': '2026-12-01 21:05', 'idx': '5101', 'name': 'احمد علي', 'profile_name': 'Speed Plus',
  'expiration': '2026-11-30 10:00:00',
};
const _item2 = {
  'id': '69932', 'username': 'sub_offer_2', 'offer_name': 'عرض الشهرين الخاص', 'offer_type': 'عرض خاص', 'amount': 35000, 'months': 2,
  'expires_at': '2026-12-02 22:40', 'created_at': '2026-12-01 22:40', 'idx': null, 'name': null, 'profile_name': null, 'expiration': null,
};

/// الترجمات من القرص مباشرةً (كـactivate_card_sheet_test).
class _DiskLoader extends AssetLoader {
  const _DiskLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) => Future.value(
      jsonDecode(File('assets/translations/${locale.languageCode}.json').readAsStringSync()) as Map<String, dynamic>);
}

/// خادمٌ وهميّ بعقد الخادم الحقيقيّ (21f010a): activation-data بـ`?offer=` كما يبنيها `_ftthOffersPatchActivationData`.
class _Server implements HttpClientAdapter {
  bool offerEnough = true;
  num walletBalance = 35700;
  (int, Map<String, dynamic>) activateReply = (200, {'success': true, 'data': {'new_balance': -35000}});
  (int, Map<String, dynamic>) offersReply = (200, {'success': true, 'data': {'on': true, 'items': <Object>[]}});
  final _requests = <RequestOptions>[];

  List<Map<String, dynamic>> get activateBodies => _requests
      .where((r) => r.path.endsWith('/activate'))
      .map((r) => Map<String, dynamic>.from(r.data as Map))
      .toList();

  List<Map<String, dynamic>> get activationDataQueries =>
      _requests.where((r) => r.path.endsWith('/activation-data')).map((r) => Map<String, dynamic>.from(r.queryParameters)).toList();

  List<Map<String, dynamic>> get offersQueries =>
      _requests.where((r) => r.path == '/api/v2/pay-offers').map((r) => Map<String, dynamic>.from(r.queryParameters)).toList();

  Map<String, dynamic> _offerData() => {
        'user_price': 35000,
        'base_price': 35000,
        'price_after_discount': 35000,
        'discount_amount': 0,
        'first_discount': 0,
        'price_source': 'offer',
        'needs_repricing': false,
        'profile_name': 'Speed Plus',
        'profile_id': 197,
        'profile_duration': '30',
        'current_balance': 0,
        'manager_balance': walletBalance,
        'manager_cost': 35000,
        'activation_methods': {'credit': true, 'card': false},
        'cards': {'enabled': false, 'profile_id': 197, 'profile_name': 'Speed Plus', 'available': null},
        'pay_rail': {
          'on': true, 'ok': true, 'offer': true, 'balance': walletBalance, 'amount': 35000, 'option': null, 'options': <Object>[],
          'own_cards': null, 'requires_otp': false, 'loan_available': false, 'external_card': false,
        },
        'pay_offer': {
          'id': '69931', 'name': 'عرض الشهرين الخاص', 'type': 'عرض خاص', 'amount': 35000, 'months': 2,
          'expires_at': '2026-12-02 21:05', 'created_at': '2026-12-01 21:05', 'balance_enough': offerEnough,
        },
      };

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    _requests.add(options);
    final (int, Map<String, dynamic>) reply;
    if (options.path == '/api/v2/subscribers/5101/activation-data') {
      reply = options.queryParameters['offer'] == '69931'
          ? (200, {'success': true, 'data': _offerData()})
          : (200, {'success': true, 'data': {'user_price': 40000, 'price_after_discount': 40000, 'profile_name': 'Speed Plus', 'current_balance': 0}});
    } else if (options.path == '/api/v2/subscribers/5101/activate') {
      reply = activateReply;
    } else if (options.path == '/api/v2/pay-offers') {
      reply = offersReply;
    } else {
      reply = (404, {'success': false});
    }
    return ResponseBody.fromString(jsonEncode(reply.$2), reply.$1, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}
