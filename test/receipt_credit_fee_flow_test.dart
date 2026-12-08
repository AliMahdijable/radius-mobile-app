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
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/services/phone_output.dart';
import 'package:rad_mysvcs/services/print_output.dart';
import 'package:rad_mysvcs/services/receipt_printer/escpos.dart';
import 'package:rad_mysvcs/services/receipt_printer/receipt_printer.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_fonts.dart';
import 'support/fake_receipt_printer.dart';

/// «زيادة الآجل» على الوصل (٩ ديسمبر — بند العقد 35) — نافذة التفعيل الحقيقيّة أمام خادمٍ وهميّ وطابعة وصولاتٍ وهميّة، بالمسار كما على
/// الهاتف: التفعيل بالدين بزيادة 5,000 ⇒ ReceiptService.printActivation(price, creditFee) ⇒ حمولة الأرشيف (`POST /api/printed-receipts`):
/// «المبلغ» 51,000 (السعر + الزيادة)، «سعر الباقة» 46,000 بلاها، و`creditFee` 5,000 (فإعادة الطباعة من «أرشيف الوصولات» تطبعها) —
/// والوصل نفسه أطول بصفّها. وبلا زيادةٍ (نقدي، أو أُزيلت) الحمولة كما كانت حرفاً (لا مفتاح creditFee).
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
                  onPressed: () async => closedWith.value = await showActivateSheet(c, sub),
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

  /// يفعّل ويطبع على طابعة الوصولات الوهميّة حتى تُغلق الورقة.
  Future<void> activateAndPrint(WidgetTester t, ValueNotifier<Object?> closed, {bool cash = false}) async {
    if (cash) {
      await t.tap(find.text('نقدي'));
      await t.pumpAndSettle();
    }
    final go = find.text('تجديد الآن');
    await t.ensureVisible(go.last);
    await t.pumpAndSettle();
    await t.tap(go.last);
    final choice = find.byKey(const ValueKey('output-receipt-printer'));
    await settleWhile(t, () => choice.evaluate().isEmpty);
    expect(choice, findsOneWidget, reason: 'نافذة «اطبع على …»');
    await t.tap(choice);
    await settleWhile(t, () => identical(closed.value, #open));
    await t.pump(const Duration(seconds: 7));
    await t.pumpAndSettle();
  }

  testWidgets('بالدين بزيادة: الأرشيف «المبلغ» 51,000 و«سعر الباقة» 46,000 وcreditFee 5,000، والوصل يُطبع', (t) async {
    server.fee = 5000;
    final closed = await open(t);
    await activateAndPrint(t, closed);
    expect(server.activateBodies.single['creditFee'], 5000);
    final a = server.archive.single;
    expect((a['operation_type'], a['amount'], a['package_price']), ('activate', 51000, 46000));
    final p = a['payload'] as Map;
    expect((p['receiptType'], p['amount'], (p['subscriber'] as Map)['packagePrice'], p['creditFee']), ('activation', 51000, 46000, 5000));
    expect(h.bridge.connects, 1, reason: 'الوصل خرج للطابعة');
    expect(closed.value, isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('نقدي (لا تسري): الحمولة كما كانت — لا مفتاح creditFee، و«المبلغ» = السعر', (t) async {
    server.fee = 5000;
    final closed = await open(t);
    await activateAndPrint(t, closed, cash: true);
    expect(server.activateBodies.single['creditFee'], 0);
    final a = server.archive.single;
    expect((a['amount'], a['package_price']), (46000, 46000));
    expect((a['payload'] as Map).containsKey('creditFee'), isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('الوصل الذي يصل الطابعة نفسه أطول بصفّ «زيادة الآجل»', (t) async {
    final docs = <PrintDoc>[];
    h.printer.render = (doc, paper) async {
      docs.add(doc);
      return MonoImage.blank(paper.dots, 130);
    };
    server.fee = null;
    await activateAndPrint(t, await open(t));
    ReceiptPrinter.instance.forget();
    server.fee = 5000;
    await activateAndPrint(t, await open(t));
    expect(docs, hasLength(2));
    expect(docs[1].format.height, greaterThan(docs[0].format.height), reason: 'صفٌّ زائد في الوصل نفسه');
    expect(server.archive.map((a) => (a['payload'] as Map)['creditFee']), [null, 5000]);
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

/// خادمٌ وهميّ: activation-data بزيادة [fee] (null = خادمٌ بلاها)، والتفعيل ينجح، و«الطباعة التلقائيّة» معلَّمة، وأرشيف الوصل يُسجَّل.
class _Server implements HttpClientAdapter {
  final _requests = <RequestOptions>[];
  num? fee;
  final archive = <Map<String, dynamic>>[];

  List<Map<String, dynamic>> get activateBodies => [
        for (final r in _requests)
          if (r.method == 'POST' && r.path == '/api/v2/subscribers/55/activate') Map<String, dynamic>.from(r.data as Map),
      ];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    _requests.add(options);
    if (options.method == 'POST' && options.path == '/api/printed-receipts') {
      archive.add(Map<String, dynamic>.from(options.data as Map));
    }
    final body = options.data is Map ? options.data as Map : const {};
    final sent = body['creditFee'] is num ? body['creditFee'] as num : 0;
    final (int, Map<String, dynamic>) reply = switch (options.path) {
      '/api/v2/subscribers/55/activation-data' => (
          200,
          {
            'success': true,
            'data': {
              'user_price': 46000,
              'price_after_discount': 46000,
              'profile_name': 'Family',
              'profile_id': 4,
              'profile_duration': '30',
              'current_balance': 0,
              'manager_balance': 0,
              if (fee != null) 'credit_fee': {'amount': fee, 'months': 1, 'total': fee, 'can_waive': true},
            },
          }
        ),
      '/api/v2/subscribers/55/activate' => (
          200,
          {
            'success': true,
            'data': {
              'new_balance': body['paymentType'] == 'cash' ? 0 : -(46000 + sent),
              'package_price': 46000 + sent,
              if (sent > 0) 'credit_fee': sent,
              if (sent > 0) 'price_before_credit_fee': 46000,
              'updated': {'expiration': '2027-01-09 10:00:00', 'remaining_days': 30},
            },
          }
        ),
      // رقمٌ جديد لكلّ وصل — طابعة الوصولات ترفض الوصل نفسه (الاسم نفسه) خلال ٤ ث تكراراً
      '/api/printed-receipts' => (200, {'success': true, 'receipt_no': 50 + archive.length}),
      '/api/v2/receipt-settings' => (
          200,
          {
            'success': true,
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
