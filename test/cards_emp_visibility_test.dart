import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/cards_api.dart';
import 'package:rad_mysvcs/api/employee_sections_api.dart';
import 'package:rad_mysvcs/screens/cards/cards_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_fonts.dart';

/// «يظهر لموظّفيك» بشاشة «الكارتات» (١٣ ديسمبر — المالك: «ميزه الكارتات خلي المدير يكدر يخفيها ويظهرها للموظفين»؛ الخادم
/// server/employeeSections.js): لصاحب الحساب وحده، يقرأ حاله من GET /api/v2/employee-sections ويكتبه PUT …/cards {hidden}؛ الحفظ
/// يفشل ⇒ يرجع المفتاح ويُقال السبب؛ الموظّف وخادمٌ لا يعرف الميزة ⇒ لا مفتاح؛ ٣٢٠ بخطٍّ مكبَّر بلا فيضان.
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
    final adapter = ApiClient.dio.httpClientAdapter;
    ApiClient.dio.httpClientAdapter = server;
    addTearDown(() => ApiClient.dio.httpClientAdapter = adapter);
    CardsState.reset();
    PermissionsService.debugSet(isEmployee: false);
    addTearDown(PermissionsService.debugReset);
  });

  Future<void> pumpCards(WidgetTester t, {double width = 360, double textScale = 1.0}) async {
    t.view.physicalSize = Size(width, 800);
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
          locale: ctx.locale,
          supportedLocales: ctx.supportedLocales,
          localizationsDelegates: ctx.localizationDelegates,
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: const CardsScreen(),
        ),
      ),
    ));
    await t.pumpAndSettle();
  }

  Switch sw(WidgetTester t) => t.widget<Switch>(find.byKey(const ValueKey('cards-emp-visible-switch')));

  testWidgets('صاحب الحساب: المفتاح يقرأ حاله، والإطفاء يُرسل hidden:true ويقول «أُخفيت»، والإظهار يُرسل false', (t) async {
    await pumpCards(t);
    expect(find.byKey(const ValueKey('cards-emp-visibility')), findsOneWidget);
    expect(find.text('يظهر لموظّفيك'), findsOneWidget);
    expect(sw(t).value, isTrue);
    expect(find.text('أطفئه ليختفي قسم «الكارتات» عن كلّ موظّفيك'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('cards-emp-visible-switch')));
    await t.pumpAndSettle();
    expect(server.puts, [
      {'hidden': true}
    ]);
    expect(sw(t).value, isFalse);
    expect(find.text('أُخفيت «الكارتات» عن موظّفيك'), findsOneWidget);
    expect(find.text('مخفيٌّ عن كلّ موظّفيك — لا يرونه في القائمة ولا في الرئيسيّة'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));

    await t.tap(find.byKey(const ValueKey('cards-emp-visible-switch')));
    await t.pumpAndSettle();
    expect(server.puts.last, {'hidden': false});
    expect(sw(t).value, isTrue);
    expect(find.text('«الكارتات» ظاهرةٌ لموظّفيك الآن'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('مخفيّةٌ من قبل ⇒ المفتاح مطفأ من أوّل فتح', (t) async {
    server.hidden = true;
    await pumpCards(t);
    expect(sw(t).value, isFalse);
  });

  testWidgets('الحفظ يفشل ⇒ يرجع المفتاح كما كان ويُقال سبب الخادم', (t) async {
    server.putReply = (409, {'success': false, 'code': 'UNAVAILABLE', 'message': 'تعذّر الحفظ الآن — حاول بعد قليل'});
    await pumpCards(t);
    await t.tap(find.byKey(const ValueKey('cards-emp-visible-switch')));
    await t.pumpAndSettle();
    expect(server.puts, [
      {'hidden': true}
    ]);
    expect(sw(t).value, isTrue, reason: 'يرجع');
    expect(find.text('تعذّر الحفظ الآن — حاول بعد قليل'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('الموظّف: لا مفتاح ولا سؤال للخادم عنه', (t) async {
    PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.activate': true});
    await pumpCards(t);
    expect(find.byKey(const ValueKey('cards-emp-visibility')), findsNothing);
    expect(server.gets, 0);
  });

  testWidgets('خادمٌ لا يعرف الميزة (٤٠٤) ⇒ لا مفتاح', (t) async {
    server.getReply = (404, {'success': false});
    await pumpCards(t);
    expect(find.byKey(const ValueKey('cards-emp-visibility')), findsNothing);
  });

  testWidgets('٣٢٠ بخطٍّ مكبَّر ×1.3: المفتاح والنصّ بلا فيضان', (t) async {
    await pumpCards(t, width: 320, textScale: 1.3);
    expect(find.byKey(const ValueKey('cards-emp-visibility')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  test('العقد: الحفظ ناجحٌ فقط حين يعيد الخادم القيمة نفسها', () async {
    final adapter = ApiClient.dio.httpClientAdapter;
    server.putReply = (200, {'success': true, 'data': {'key': 'cards', 'hidden': false}});
    expect(await EmployeeSectionsApi.setCardsHidden(true), isNotNull);
    server.putReply = null;
    expect(await EmployeeSectionsApi.setCardsHidden(true), isNull);
    server.getReply = (200, {'success': true, 'data': {'sections': [{'key': 'cards', 'hidden': 'yes'}]}});
    expect(await EmployeeSectionsApi.cardsHidden(), isNull, reason: 'قيمةٌ غير منطقيّة لا تُفسَّر');
    expect(ApiClient.dio.httpClientAdapter, same(adapter));
  });
}

class _DiskLoader extends AssetLoader {
  const _DiskLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) => Future.value(
        jsonDecode(File('assets/translations/${locale.languageCode}.json').readAsStringSync()) as Map<String, dynamic>,
      );
}

/// خادمٌ وهميّ: ملخّص كارتاتٍ فيه باقة، وشراءٌ مطفأ، و«أقسامٌ يخفيها المدير» بحالٍ تحفظه PUT.
class _Server implements HttpClientAdapter {
  bool hidden = false;
  int gets = 0;
  final puts = <Map<String, dynamic>>[];
  (int, Map<String, dynamic>)? getReply;
  (int, Map<String, dynamic>)? putReply;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final (int, Map<String, dynamic>) reply;
    final p = o.path;
    if (p == '/api/v2/employee-sections' && o.method == 'GET') {
      gets++;
      reply = getReply ??
          (200, {
            'success': true,
            'data': {
              'is_owner': true,
              'sections': [
                {'key': 'cards', 'label': 'الكارتات', 'hidden': hidden}
              ],
            },
          });
    } else if (p == '/api/v2/employee-sections/cards' && o.method == 'PUT') {
      final body = Map<String, dynamic>.from(o.data as Map);
      puts.add(body);
      if (putReply != null) {
        reply = putReply!;
      } else {
        hidden = body['hidden'] == true;
        reply = (200, {'success': true, 'data': {'key': 'cards', 'label': 'الكارتات', 'hidden': hidden}});
      }
    } else if (p == '/api/v2/cards/purchase/options') {
      reply = (200, {'success': true, 'enabled': false, 'hidden': true});
    } else if (p == '/api/v2/cards/summary') {
      reply = (200, {
        'success': true,
        'enabled': true,
        'totals': {'qty': 10, 'used': 4, 'remaining': 6},
        'profiles': [
          {'profile_id': 1, 'profile_name': 'Plus', 'qty': 10, 'used': 4, 'remaining': 6, 'value': 22000}
        ],
        'series': [],
      });
    } else {
      reply = (404, {'success': false});
    }
    return ResponseBody.fromString(
      jsonEncode(reply.$2),
      reply.$1,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
