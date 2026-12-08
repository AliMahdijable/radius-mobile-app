import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/receipt_settings_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/pay_debt_sheet.dart';
import 'package:rad_mysvcs/services/phone_output.dart';
import 'package:rad_mysvcs/services/print_output.dart';
import 'package:rad_mysvcs/services/receipt_printer/escpos.dart';
import 'package:rad_mysvcs/services/receipt_printer/receipt_printer.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_fonts.dart';
import 'support/fake_receipt_printer.dart';

/// «تسديد بخصم» على الوصل (٨ ديسمبر) — ورقة التسديد الحقيقيّة أمام خادمٍ وهميّ وطابعة وصولاتٍ وهميّة، بالمسار كما على الهاتف:
/// الخادم يردّ `data.discount` ⇒ ReceiptFacts ⇒ ReceiptService.printDebtPayment ⇒ حمولة الأرشيف (`POST /api/printed-receipts`) تحمل
/// الخصم (فإعادة الطباعة من «أرشيف الوصولات» تطبعه كما كان) والوصل يُطبع. وبلا خصمٍ الحمولة كما كانت حرفاً (لا مفتاح discount).
void main() {
  late _Server server;
  late ReceiptPrinterHarness h;
  final navKey = GlobalKey<NavigatorState>();

  setUpAll(() async {
    await loadAppFonts();
    await PdfFonts.theme();
    WidgetController.hitTestWarningShouldBeFatal = true;
  });

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({'auth.admin_id': '1', 'auth.admin_username': 'agent1'});
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    ReceiptSettingsApi.clearCache();
    server = _Server();
    ApiClient.dio.httpClientAdapter = server;
    h = ReceiptPrinterHarness()..useBluetooth();
    PhoneOutput.debugActive = true;
    PhoneOutput.navigatorKey = navKey;
  });

  tearDown(() {
    h.restore();
    PhoneOutput.debugActive = null;
    PhoneOutput.navigatorKey = null;
    ReceiptSettingsApi.clearCache();
  });

  final sub = Subscriber.fromJson({
    'idx': '55',
    'username': 'ali@net',
    'firstname': 'علي',
    'lastname': 'حسن',
    'profile_id': 4,
    'profile_name': 'Family',
    'notes': '-15000',
  });

  Future<ValueNotifier<Object?>> open(WidgetTester t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final closedWith = ValueNotifier<Object?>(#open);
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
          home: Scaffold(
            body: Builder(
              builder: (c) => Center(
                child: TextButton(
                  onPressed: () async => closedWith.value = await showPayDebtSheet(c, sub, initialAmount: 10000),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    return closedWith;
  }

  Future<void> settleWhile(WidgetTester t, bool Function() waiting) async {
    for (var i = 0; i < 100 && waiting(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.pumpAndSettle();
  }

  /// يسدّد ويطبع على طابعة الوصولات الوهميّة حتى تُغلق الورقة.
  Future<void> payAndPrint(WidgetTester t, ValueNotifier<Object?> closed) async {
    await t.tap(find.text('تسديد الآن'));
    final choice = find.byKey(const ValueKey('output-receipt-printer'));
    await settleWhile(t, () => choice.evaluate().isEmpty);
    expect(choice, findsOneWidget, reason: 'نافذة «اطبع على …»');
    await t.tap(choice);
    await settleWhile(t, () => identical(closed.value, #open));
    // الإشعار وتشخيص الفشل ينقضيان
    await t.pump(const Duration(seconds: 7));
    await t.pumpAndSettle();
  }

  testWidgets('بخصم: حمولة أرشيف الوصل تحمل الخصم الذي ردّه الخادم، والمسدَّد ما سدّده فعلاً، والوصل يُطبع', (t) async {
    server.pay = {'amount_paid': 10000, 'new_balance': 0, 'discount': 5000, 'debt_before': 15000};
    final closed = await open(t);
    await payAndPrint(t, closed);
    expect(server.count('/api/v2/subscribers/55/pay-debt'), 1);
    final a = server.archive.single;
    expect((a['operation_type'], a['amount']), ('pay_debt', 10000));
    final p = a['payload'] as Map;
    expect((p['receiptType'], p['amount'], p['newBalance'], p['discount']), ('payment', 10000, 0, 5000));
    expect(h.bridge.connects, 1, reason: 'الوصل خرج للطابعة');
    expect(closed.value, isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('الوصل الذي يصل الطابعة نفسه أطول بصفّ «الخصم» (الرصيد نفسه بعد التسديد)', (t) async {
    // الطابعة الوهميّة ترسم صورةً ثابتة — يُلتقط الوصل (PrintDoc) قبل رسمه
    final docs = <PrintDoc>[];
    h.printer.render = (doc, paper) async {
      docs.add(doc);
      return MonoImage.blank(paper.dots, 130);
    };
    server.pay = {'amount_paid': 10000, 'new_balance': 0};
    await payAndPrint(t, await open(t));
    // الوصل الثاني للمشترك نفسه خلال ٤ ث يُعدّ تكراراً (اسم الوصل نفسه) — يُنسى هنا كما بعد ٤ ث
    ReceiptPrinter.instance.forget();
    server.pay = {'amount_paid': 10000, 'new_balance': 0, 'discount': 5000, 'debt_before': 15000};
    await payAndPrint(t, await open(t));
    expect(docs, hasLength(2));
    expect(docs[1].format.height, greaterThan(docs[0].format.height), reason: 'صفٌّ زائد في الوصل نفسه');
    expect(server.archive.map((a) => (a['payload'] as Map)['discount']), [null, 5000]);
    expect(t.takeException(), isNull);
  });

  testWidgets('بلا خصم: الحمولة كما كانت — لا مفتاح discount', (t) async {
    server.pay = {'amount_paid': 10000, 'new_balance': -5000};
    final closed = await open(t);
    await payAndPrint(t, closed);
    final p = server.archive.single['payload'] as Map;
    expect(p.containsKey('discount'), isFalse);
    expect((p['amount'], p['newBalance']), (10000, -5000));
    expect(t.takeException(), isNull);
  });
}

class _DiskLoader extends AssetLoader {
  const _DiskLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) => Future.value(
        jsonDecode(File('assets/translations/${locale.languageCode}.json').readAsStringSync()) as Map<String, dynamic>,
      );
}

/// خادمٌ وهميّ: التسديد ينجح بـ[pay]، و«الطباعة التلقائيّة» معلَّمة، وأرشيف الوصل يُسجَّل جسمه.
class _Server implements HttpClientAdapter {
  final _requests = <RequestOptions>[];
  Map<String, dynamic> pay = const {};
  final archive = <Map<String, dynamic>>[];

  int count(String path) => _requests.where((r) => r.method == 'POST' && r.path == path).length;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    _requests.add(options);
    if (options.method == 'POST' && options.path == '/api/printed-receipts') {
      archive.add(Map<String, dynamic>.from(options.data as Map));
    }
    final (int, Map<String, dynamic>) reply = switch (options.path) {
      '/api/v2/subscribers/55/pay-debt' => (200, {'success': true, 'data': pay}),
      // رقمٌ جديد لكلّ وصل — طابعة الوصولات ترفض الوصل نفسه (الاسم نفسه) خلال ٤ ث تكراراً
      '/api/printed-receipts' => (200, {'success': true, 'receipt_no': 40 + archive.length}),
      '/api/v2/receipt-settings' => (
          200,
          {
            'success': true,
            // ترويسةٌ وخطٌّ أكبر: الوصل أطول من أقصر ورق الكاشير (٨٠ ملم) فيظهر طول صفّ «الخصم» في الشرائط
            'data': {
              'auto_print': true,
              'show_qr': false,
              'shop_name': 'مكتب النور للإنترنت',
              'shop_address': 'النجف — حيّ الأمير',
              'shop_phone': '0780 111 2222',
              'footer_text': 'شكراً لكم',
              'design': {'font_size_base': 18, 'font_size_title': 22},
            },
          }
        ),
      _ => (404, {'success': false}),
    };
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
