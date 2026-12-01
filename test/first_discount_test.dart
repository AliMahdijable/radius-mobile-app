import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/earthlink_api.dart';
import 'package:rad_mysvcs/api/employees_api.dart';
import 'package:rad_mysvcs/api/first_discount_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/first_discount_field.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_fonts.dart';

/// «خصم أوّل تفعيل» (٢٩ نوفمبر ٢٠٢٦ — الخادم `server/firstDiscount.js`، الويب `client-v2/src/lib/first-discount.ts`).
/// يحرس: الإدخال بالآلاف («5» ⇒ 5,000، الأرقام العربيّة)، المعاينة وأخطاؤها (فارغ/تالف/أكبر من السعر)، حال الخادم (أيّ ردٍّ غير صريح ⇒ مطفأ)،
/// الحقل نفسه (مطفأ افتراضاً، السطر الحيّ «الخصم … · السعر بعده ~~…~~ …»، المقفل بسببه للموظّف، التجريبيّ «بأوّل تفعيل»، ٣٢٠ بخطّ ١٢٠٪ بلا
/// فيض)، والجسم المُرسل (بلا خصمٍ ⇒ كما كان حرفاً) وتنبيه «لم يُحفظ».
void main() {
  group('الإدخال والمعاينة', () {
    test('parseFirstDiscountInput: الآلاف للمختصر، والأرقام العربيّة والفارسيّة والفواصل، والتالف null', () {
      expect(parseFirstDiscountInput(''), 0);
      expect(parseFirstDiscountInput('  '), 0);
      expect(parseFirstDiscountInput('5'), 5000);
      expect(parseFirstDiscountInput('٥'), 5000);
      expect(parseFirstDiscountInput('۵'), 5000);
      expect(parseFirstDiscountInput('2.5'), 2500);
      expect(parseFirstDiscountInput('٢٫٥'), 2500);
      expect(parseFirstDiscountInput('0.25'), 250);
      expect(parseFirstDiscountInput('7500'), 7500);
      expect(parseFirstDiscountInput('5,000'), 5000);
      expect(parseFirstDiscountInput('٥٬٠٠٠'), 5000);
      expect(parseFirstDiscountInput('1000'), 1000);
      expect(parseFirstDiscountInput('999'), 999000);
      for (final bad in ['abc', '-5', '5k', '1500.5', '5..5', '+5', '1e4']) {
        expect(parseFirstDiscountInput(bad), isNull, reason: bad);
      }
    });

    test('firstDiscountView: مطفأ ⇒ لا شيء؛ فارغ/تالف/كبير/أكبر من السعر ⇒ خطأٌ عربيّ؛ وإلّا السعر بعده', () {
      expect(firstDiscountView(on: false, raw: '5', price: 40000).toSend, isNull);
      expect(firstDiscountView(on: false, raw: '5', price: 40000).error, isNull);
      final empty = firstDiscountView(on: true, raw: '', price: 40000);
      expect(empty.error, contains('اكتب مبلغ الخصم'));
      expect(empty.toSend, isNull);
      expect(firstDiscountView(on: true, raw: 'x', price: 40000).error, contains('غير صالح'));
      expect(firstDiscountView(on: true, raw: '50', price: 40000).error, 'الخصم أكبر من سعر الباقة');
      expect(firstDiscountView(on: true, raw: '50', price: 40000).toSend, isNull);
      expect(firstDiscountView(on: true, raw: '20000', price: null).error, isNull, reason: 'سعرٌ غير معروف ⇒ الخادم يحكم');
      expect(firstDiscountView(on: true, raw: '99999999', price: null).error, 'مبلغ الخصم كبير جدّاً');
      final ok = firstDiscountView(on: true, raw: '5', price: 40000);
      expect([ok.amount, ok.after, ok.error, ok.toSend], [5000, 35000, null, 5000]);
      final full = firstDiscountView(on: true, raw: '40', price: 40000);
      expect([full.after, full.toSend], [0, 40000], reason: 'خصمٌ يساوي السعر مسموح ⇒ أوّل تفعيلٍ مجّانيّ');
      final noPrice = firstDiscountView(on: true, raw: '5', price: 0);
      expect([noPrice.after, noPrice.toSend], [null, 5000]);
    });

    test('FirstDiscountStatus.fromJson: الصريح وحده مفتوح؛ وغيره مطفأ', () {
      final on = FirstDiscountStatus.fromJson(const {'success': true, 'enabled': true, 'allowed': true, 'max': 10000000});
      expect([on.enabled, on.allowed, on.max, on.lockedReason], [true, true, 10000000, null]);
      final locked = FirstDiscountStatus.fromJson(const {'success': true, 'enabled': true, 'allowed': false, 'locked_reason': 'يحتاج صلاحيّة'});
      expect([locked.enabled, locked.allowed, locked.lockedReason], [true, false, 'يحتاج صلاحيّة']);
      for (final raw in <Object?>[
        null,
        'x',
        <String, dynamic>{},
        {'success': true, 'data': null, 'items': [], 'value': null, 'total': 0}, // ردّ الموجّه الآمن الفارغ
        {'success': false, 'enabled': true},
        {'success': true, 'enabled': 'true'},
      ]) {
        expect(FirstDiscountStatus.fromJson(raw).enabled, isFalse, reason: '$raw');
      }
      expect(FirstDiscountStatus.fromJson(const {'success': true, 'enabled': true, 'max': -1}).max, kFirstDiscountMax);
    });

    test('firstDiscountSaveWarning: saved:false وحده', () {
      expect(firstDiscountSaveWarning({'success': true, 'data': {'first_discount': {'amount': 5000, 'saved': false}}}), contains('لم يُحفظ'));
      expect(firstDiscountSaveWarning({'success': true, 'data': {'first_discount': {'amount': 5000, 'saved': true}}}), isNull);
      expect(firstDiscountSaveWarning({'success': true, 'data': {'username': 'x'}}), isNull);
      expect(firstDiscountSaveWarning(null), isNull);
    });

    test('محرّر موظّفي ايرث لنك والمُضافة: المفتاح بقائمتيهما، وخارج «موظّف عام»', () {
      expect(ElEmployeePerms.earthlinkKeys, contains('subscribers.first_discount'));
      expect(ElEmployeePerms.kitKeys, contains('subscribers.first_discount'));
      expect(ElEmployeePerms.fiberxKeys.contains('subscribers.first_discount'), isFalse);
      final general = ElEmployeePerms.presets.firstWhere((p) => p.id == 'general');
      expect(general.keys.contains('subscribers.first_discount'), isFalse);
    });
  });

  group('الحقل', () {
    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
      await loadAppFonts();
    });

    Future<void> pump(WidgetTester t, Widget child, {double width = 390, double scale = 1.0}) async {
      t.view.physicalSize = Size(width, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: MediaQuery(
            data: MediaQueryData(size: Size(width, 900), textScaler: TextScaler.linear(scale)),
            child: Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: child)),
          ),
        ),
      ));
      await t.pump();
    }

    const on = FirstDiscountStatus(enabled: true, allowed: true);

    testWidgets('الميزة مطفأة ⇒ لا شيء', (t) async {
      final c = TextEditingController();
      await pump(t, FirstDiscountField(status: FirstDiscountStatus.off, on: true, onToggle: (_) {}, controller: c, onChanged: (_) {}, view: FirstDiscountView.none));
      expect(find.byKey(const ValueKey('first-discount')), findsNothing);
    });

    testWidgets('مطفأ افتراضاً ⇒ يُفتح ⇒ «5» ⇒ «الخصم 5,000 · السعر بعده 40,000 35,000»', (t) async {
      final c = TextEditingController();
      var isOn = false;
      await pump(
        t,
        StatefulBuilder(
          builder: (ctx, set) => FirstDiscountField(
            status: on,
            on: isOn,
            onToggle: (v) => set(() => isOn = v),
            controller: c,
            onChanged: (_) => set(() {}),
            view: firstDiscountView(on: isOn, raw: c.text, price: 40000),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('first-discount')), findsOneWidget);
      expect(find.byKey(const ValueKey('first-discount-amount')), findsNothing, reason: 'مطفأ افتراضاً');
      await t.tap(find.byKey(const ValueKey('first-discount-toggle')));
      await t.pump();
      expect(find.byKey(const ValueKey('first-discount-amount')), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('first-discount-amount')), '5');
      await t.pump();
      final line = find.byKey(const ValueKey('first-discount-line'));
      expect(line, findsOneWidget);
      final text = t.widgetList<Text>(find.descendant(of: line, matching: find.byType(Text))).map((w) => w.textSpan?.toPlainText() ?? w.data ?? '').join(' | ');
      expect(text, contains('الخصم IQD 5,000')); // «عممها» (١ ديسمبر)
      expect(text, contains('السعر بعده \u206840,000\u2069 \u2068IQD 35,000\u2069')); // كلٌّ معزول
      await t.enterText(find.byKey(const ValueKey('first-discount-amount')), '50');
      await t.pump();
      expect(find.byKey(const ValueKey('first-discount-error')), findsOneWidget);
      expect(find.text('الخصم أكبر من سعر الباقة'), findsOneWidget);
    });

    testWidgets('الموظّف بلا صلاحيّة: مقفلٌ بسببه (المفتاح معطَّل، لا حقل مبلغ)', (t) async {
      final c = TextEditingController();
      await pump(
        t,
        FirstDiscountField(
          status: const FirstDiscountStatus(enabled: true, allowed: false, lockedReason: 'يحتاج صلاحيّة «خصم أوّل تفعيل» من مديرك'),
          on: true,
          onToggle: (_) {},
          controller: c,
          onChanged: (_) {},
          view: FirstDiscountView.none,
        ),
      );
      expect(find.textContaining('يحتاج صلاحيّة'), findsOneWidget);
      final sw = t.widget<Switch>(find.byType(Switch));
      expect(sw.onChanged, isNull);
      expect(sw.value, isFalse);
      expect(find.byKey(const ValueKey('first-discount-amount')), findsNothing);
    });

    testWidgets('التجريبيّ (ايرث لنك): «السعر بأوّل تفعيل»', (t) async {
      final c = TextEditingController(text: '5');
      await pump(
        t,
        FirstDiscountField(
          status: on,
          on: true,
          onToggle: (_) {},
          controller: c,
          onChanged: (_) {},
          view: firstDiscountView(on: true, raw: '5', price: 40000),
          deferred: true,
        ),
      );
      final line = find.byKey(const ValueKey('first-discount-line'));
      final text = t.widgetList<Text>(find.descendant(of: line, matching: find.byType(Text))).map((w) => w.textSpan?.toPlainText() ?? w.data ?? '').join(' | ');
      expect(text, contains('السعر بأوّل تفعيل \u206840,000\u2069 \u2068IQD 35,000\u2069'));
    });

    for (final w in [320.0, 390.0]) {
      testWidgets('عرض $w بخطّ ١٢٠٪: بلا فيضٍ ولا قصّ', (t) async {
        final c = TextEditingController(text: '5');
        await pump(
          t,
          SingleChildScrollView(
            child: FirstDiscountField(
              status: on,
              on: true,
              onToggle: (_) {},
              controller: c,
              onChanged: (_) {},
              view: firstDiscountView(on: true, raw: '5', price: 1500000),
            ),
          ),
          width: w,
          scale: 1.2,
        );
        expect(t.takeException(), isNull);
        expect(find.byKey(const ValueKey('first-discount-line')), findsOneWidget);
      });
    }
  });

  group('الجسم المُرسل', () {
    late _Server server;
    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({'token': 't'});
      SharedPreferences.setMockInitialValues({});
      server = _Server();
      ApiClient.dio.httpClientAdapter = server;
    });

    test('ساس فور/المُضافة: بلا خصم ⇒ لا first_discount (كما كان حرفاً)؛ بخصم ⇒ بالدينار؛ وsaved:false ⇒ تنبيه', () async {
      final a = await SubscribersApi.createSubscriber(username: 'n1', password: 'p', profileId: 9, parentId: 2);
      final b = await SubscribersApi.createSubscriber(username: 'n2', password: 'p', profileId: 9, parentId: 2, firstDiscount: 5000);
      server.unsaved = true;
      final c = await SubscribersApi.createSubscriber(username: 'n3', password: 'p', profileId: 9, parentId: 2, firstDiscount: 5000);
      final sent = server.bodies('/api/v2/subscribers');
      expect(sent[0].containsKey('first_discount'), isFalse);
      expect(sent[1]['first_discount'], 5000);
      expect([a.ok, b.ok, c.ok], [true, true, true]);
      expect([a.warning, b.warning], [null, null]);
      expect(c.warning, contains('لم يُحفظ'));
    });

    test('ايرث لنك: بلا خصم ⇒ لا first_discount؛ بخصم ⇒ بالدينار؛ وsaved:false ⇒ تنبيه', () async {
      Future<ElCreateResult> add(String u, {int? fd}) => EarthlinkApi.createSubscriber(
            method: 'deposit',
            username: u,
            password: 'p',
            firstname: 'علي',
            phone: '07701234567',
            profileId: 105,
            paymentType: 'debt',
            paidAmount: 0,
            firstDiscount: fd,
          );
      final a = await add('e1');
      final b = await add('e2', fd: 5000);
      server.unsaved = true;
      final c = await add('e3', fd: 5000);
      final sent = server.bodies('/api/v2/subscribers');
      expect(sent[0].containsKey('first_discount'), isFalse);
      expect(sent[1]['first_discount'], 5000);
      expect([a.ok, b.ok, c.ok], [true, true, true]);
      expect([a.firstDiscountWarning, b.firstDiscountWarning], [null, null]);
      expect(c.firstDiscountWarning, contains('لم يُحفظ'));
      final fromErr = EarthlinkApi.createResultFromError(DioException(requestOptions: RequestOptions(path: '/x')));
      expect(fromErr.firstDiscountWarning, isNull);
    });

    test('حال الخادم: GET first-discount/status — والرمي أو الردّ الآمن الفارغ ⇒ مطفأ', () async {
      server.status = {'success': true, 'enabled': true, 'allowed': false, 'max': 10000000, 'locked_reason': 'يحتاج صلاحيّة'};
      final s1 = await FirstDiscountApi.status();
      expect([s1.enabled, s1.allowed, s1.lockedReason], [true, false, 'يحتاج صلاحيّة']);
      server.status = {'success': true, 'data': null, 'items': [], 'value': null, 'total': 0};
      expect((await FirstDiscountApi.status()).enabled, isFalse);
      server.statusFails = true;
      expect((await FirstDiscountApi.status()).enabled, isFalse);
      // عميل التطبيق يعيد GET مرّةً بعد تعذّر الاتّصال (ApiClient) ⇒ ثلاثة نداءات أو أربعة
      expect(server.paths.where((p) => p == '/api/v2/first-discount/status').length, greaterThanOrEqualTo(3));
    });
  });
}

class _Server implements HttpClientAdapter {
  final _requests = <RequestOptions>[];
  bool unsaved = false;
  bool statusFails = false;
  Map<String, dynamic> status = {'success': true, 'enabled': true, 'allowed': true, 'max': 10000000};

  Iterable<String> get paths => _requests.map((r) => r.path);

  List<Map<String, dynamic>> bodies(String suffix) => _requests
      .where((r) => r.path.endsWith(suffix) && r.method == 'POST')
      .map((r) => Map<String, dynamic>.from(r.data as Map))
      .toList();

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    _requests.add(options);
    final (int, Map<String, dynamic>) reply;
    if (options.path == '/api/v2/first-discount/status') {
      if (statusFails) throw DioException(requestOptions: options, type: DioExceptionType.connectionError);
      reply = (200, status);
    } else if (options.path == '/api/v2/subscribers' && options.method == 'POST') {
      final b = Map<String, dynamic>.from(options.data as Map);
      final fd = b['first_discount'];
      reply = (200, {
        'success': true,
        'data': {
          'username': b['username'],
          if (fd != null) 'first_discount': {'amount': fd, 'pending': true, 'saved': !unsaved},
        },
      });
    } else {
      reply = (200, {'success': true, 'data': []});
    }
    return ResponseBody.fromString(jsonEncode(reply.$2), reply.$1, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}
