import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/message_style_api.dart';
import 'package:rad_mysvcs/api/receipt_settings_api.dart';
import 'package:rad_mysvcs/core/util/msg_format.dart';
import 'package:rad_mysvcs/core/widgets/copyable.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/screens/whatsapp/widgets/message_format_card.dart';
import 'package:rad_mysvcs/services/manual_wa_sender.dart';
import 'package:rad_mysvcs/services/msg_format_store.dart';
import 'package:rad_mysvcs/services/receipt_pdf.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «شكل المبالغ والتاريخ» (١٣ ديسمبر) بالتطبيق: البطاقة (طلبٌ بحقلٍ واحد، والمعاينة من الخادم، وخادمٌ أقدم ⇒ لا بطاقة)،
/// «نسخ كلّ المعلومات» (المال والتاريخ وحدهما، ولم يختر ⇒ كما كان)، الواتساب اليدويّ (النصّ بصيغتَي شركة المشترك قبل فتح
/// واتساب الوكيل)، والوصل («دينار عراقي» بدل «د.ع» وحدها). الصياغة نفسها مثبّتةٌ بعقد الخادم (msg_format_contract_test).

final _previews = {
  'currency': {'iqd': '45,000 IQD', 'dinar': '45,000 دينار عراقي', 'da': '45,000$kNnbspد.ع'},
  'date': {'ymd': '2027/01/06 12:24 مساءً', 'dmy': '06/01/2027 12:24 مساءً', 'words': 'الأربعاء 6 كانون الثاني 2027، 12:24 مساءً'},
  'sample': {
    'iqd:ymd': 'السعر: 45,000 IQD\nتاريخ الانتهاء: 2027/01/06 12:24 مساءً',
    'iqd:dmy': 'السعر: 45,000 IQD\nتاريخ الانتهاء: 06/01/2027 12:24 مساءً',
    'iqd:words': 'السعر: 45,000 IQD\nتاريخ الانتهاء: الأربعاء 6 كانون الثاني 2027، 12:24 مساءً',
    'dinar:ymd': 'السعر: 45,000 دينار عراقي\nتاريخ الانتهاء: 2027/01/06 12:24 مساءً',
    'dinar:dmy': 'السعر: 45,000 دينار عراقي\nتاريخ الانتهاء: 06/01/2027 12:24 مساءً',
    'dinar:words': 'السعر: 45,000 دينار عراقي\nتاريخ الانتهاء: الأربعاء 6 كانون الثاني 2027، 12:24 مساءً',
    'da:ymd': 'السعر: 45,000$kNnbspد.ع\nتاريخ الانتهاء: 2027/01/06 12:24 مساءً',
    'da:dmy': 'السعر: 45,000$kNnbspد.ع\nتاريخ الانتهاء: 06/01/2027 12:24 مساءً',
    'da:words': 'السعر: 45,000$kNnbspد.ع\nتاريخ الانتهاء: الأربعاء 6 كانون الثاني 2027، 12:24 مساءً',
  },
};

class _StyleServer implements HttpClientAdapter {
  _StyleServer(this.inner, {this.oldServer = false, this.putStatus = 200});
  final HttpClientAdapter inner;
  final bool oldServer;
  final int putStatus;
  String? currency;
  String? date;
  final puts = <Map<String, dynamic>>[];

  static ResponseBody _json(int status, Object body) =>
      ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (o.path.startsWith('/api/whatsapp/message-style/')) {
      if (o.method == 'PUT') {
        final b = Map<String, dynamic>.from(o.data is String ? jsonDecode(o.data as String) as Map : o.data as Map);
        puts.add(b);
        if (putStatus != 200) return _json(putStatus, {'success': false, 'message': 'تعذّر حفظ إعداد الخطّ — أعد المحاولة'});
        if (b.containsKey('currency')) currency = b['currency'] as String?;
        if (b.containsKey('date')) date = b['date'] as String?;
        return _json(200, {'success': true, 'data': {'currency': currency, 'date': date}});
      }
      final base = {
        'weight': 'normal',
        'options': ['normal', 'values', 'bold'],
        'previews': {'normal': 'السعر: 45,000 IQD', 'values': 'السعر: *45,000 IQD*', 'bold': '*السعر: 45,000 IQD*'},
      };
      return _json(200, {
        'success': true,
        'data': oldServer
            ? base
            : {...base, 'currency': currency, 'date': date, 'currencies': MsgFormat.currencies, 'dates': ['ymd', 'dmy', 'words'], 'format_previews': _previews},
      });
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

class _FakeLauncher extends UrlLauncherPlatform with MockPlatformInterfaceMixin {
  final launched = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add(url);
    return true;
  }
}

String _waText(String url) => Uri.parse(url).queryParameters['text'] ?? '';

void main() {
  group('البطاقة', () {
    setUpAll(visualSetUpAll);
    tearDown(visualTearDown);

    Future<_StyleServer> open(WidgetTester t, {bool oldServer = false, int putStatus = 200, String? currency, String? date}) async {
      final inner = await visualSetUp(s1bSasOwner);
      final server = _StyleServer(inner, oldServer: oldServer, putStatus: putStatus)
        ..currency = currency
        ..date = date;
      ApiClient.dio.httpClientAdapter = server;
      await pumpVisual(t, phone, home: (_) => const Scaffold(body: SingleChildScrollView(child: MessageFormatCard())));
      await settle(t, seconds: 2);
      return server;
    }

    String sample(WidgetTester t) =>
        (t.widget<Text>(find.descendant(of: find.byKey(const ValueKey('msg-format-sample')), matching: find.byType(Text))).data ?? '');

    testWidgets('لم يختر ⇒ IQD والسنة أوّلاً بلا حفظ؛ «دينار عراقي» ثمّ «بالكلمات» ⇒ طلبان بحقلٍ واحدٍ كلٌّ منهما', (t) async {
      final s = await open(t);
      expect(find.text('شكل المبالغ والتاريخ'), findsOneWidget);
      expect(sample(t), _previews['sample']!['iqd:ymd']);
      expect(s.puts, isEmpty);
      for (final f in ['ymd', 'dmy', 'words']) {
        expect(find.text(_previews['date']![f]!), findsOneWidget, reason: f);
      }
      await t.tap(find.text('دينار عراقي'));
      await settle(t, seconds: 2);
      expect(s.puts, [
        {'currency': 'dinar'}
      ]);
      expect(sample(t), _previews['sample']!['dinar:ymd']);
      await t.tap(find.byKey(const ValueKey('msg-format-date-words')));
      await settle(t, seconds: 2);
      expect(s.puts.last, {'date': 'words'});
      expect(s.puts.length, 2);
      expect(sample(t), _previews['sample']!['dinar:words']);
      // الضغط على المختار لا يحفظ
      await t.tap(find.byKey(const ValueKey('msg-format-date-words')));
      await settle(t, seconds: 1);
      expect(s.puts.length, 2);
      await settle(t, seconds: 6);
    });

    testWidgets('اختيارٌ محفوظ يظهر؛ فشل الحفظ يعيد الاختيار', (t) async {
      final s = await open(t, currency: 'dinar', date: 'dmy', putStatus: 409);
      expect(sample(t), _previews['sample']!['dinar:dmy']);
      await t.tap(find.byKey(const ValueKey('msg-format-date-ymd')));
      await settle(t, seconds: 2);
      expect(s.puts, [
        {'date': 'ymd'}
      ]);
      expect(sample(t), _previews['sample']!['dinar:dmy'], reason: 'الحفظ فشل ⇒ كما كان');
      await settle(t, seconds: 6); // إشعار التعذّر يختفي وحده
    });

    testWidgets('«د.ع» (١٥ ديسمبر): الخيار الثالث ⇒ PUT {currency: da} وحده، والمعاينة من الخادم، ورسالة الحفظ', (t) async {
      final s = await open(t);
      expect(find.text('IQD'), findsOneWidget);
      expect(find.text('دينار عراقي'), findsOneWidget);
      expect(find.text(kDa), findsOneWidget);
      await t.tap(find.text(kDa));
      await settle(t, seconds: 2);
      expect(s.puts, [
        {'currency': 'da'}
      ]);
      expect(sample(t), _previews['sample']!['da:ymd']);
      expect(find.text('المبالغ في رسائلك «د.ع»'), findsOneWidget);
      await settle(t, seconds: 6);
    });

    testWidgets('خادمٌ أقدم (بلا الخيارات) ⇒ لا بطاقة', (t) async {
      await open(t, oldServer: true);
      expect(find.byKey(const ValueKey('msg-format-card')), findsNothing);
    });

    // لقطات (VISUAL_OUT=<dir>): ٣٢٠ بخطّ ١٢٠٪ و٤٣٠، فاتح وداكن — لا قصّ (استثناء الفيض يُفشل shoot)
    for (final d in const [
      VisualDevice('_320x1.2', Size(320, 760), 3),
      VisualDevice('_320x1.2_dark', Size(320, 760), 3, dark: true),
      VisualDevice('', Size(430, 932), 3),
      VisualDevice('_dark', Size(430, 932), 3, dark: true),
    ]) {
      testWidgets('لقطة البطاقة${d.tag}', (t) async {
        if (d.size.width == 320) t.platformDispatcher.textScaleFactorTestValue = 1.2;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        final inner = await visualSetUp(s1bSasOwner);
        final server = _StyleServer(inner)
          ..currency = 'dinar'
          ..date = 'words';
        ApiClient.dio.httpClientAdapter = server;
        await pumpVisual(t, d, home: (_) => const Scaffold(body: SingleChildScrollView(padding: EdgeInsets.all(16), child: MessageFormatCard())));
        await settle(t, seconds: 2);
        expect(find.byKey(const ValueKey('msg-format-card')), findsOneWidget);
        if (Platform.environment['VISUAL_OUT'] != null) await shoot(t, s1bSasOwner, 'msg_format_card', d, inner);
        expect(t.takeException(), isNull);
      });
    }
  });

  test('MessageStyle.fromJson: الصيغتان والخيارات والمعاينة، والردّ الأقدم بلا صيغة', () {
    final s = MessageStyle.fromJson({
      'weight': 'values',
      'options': ['normal', 'values', 'bold'],
      'previews': {'normal': 'a'},
      'currency': 'dinar',
      'date': null,
      'currencies': ['iqd', 'dinar'],
      'dates': ['ymd', 'dmy', 'words'],
      'format_previews': _previews,
    })!;
    expect([s.weight, s.currency, s.date, s.formats], ['values', 'dinar', null, true]);
    expect(s.formatPreviews['sample']!['dinar:words'], _previews['sample']!['dinar:words']);
    final old = MessageStyle.fromJson({'weight': 'bold', 'options': ['normal', 'values', 'bold'], 'previews': {}})!;
    expect([old.formats, old.currency, old.date], [false, null, null]);
    final c = s.copyWith(date: 'words');
    expect([c.weight, c.currency, c.date, c.formats], ['values', 'dinar', 'words', true]);
  });

  test('إعدادات الوصل: msg_format ⇒ msgFormat، وغيابه ⇒ null', () {
    expect(ReceiptSettings.fromJson({'msg_format': {'currency': 'dinar', 'date': 'words'}}).msgFormat,
        const MsgFormat(currency: 'dinar', date: 'words'));
    expect(ReceiptSettings.fromJson(const {}).msgFormat, isNull);
  });

  group('«نسخ كلّ المعلومات»', () {
    final sub = Subscriber.fromJson(Map<String, dynamic>.from({
      'idx': '7',
      'username': 'IQD7',
      'firstname': 'علي',
      'phone': '9647701234567',
      'profile_name': 'باقة 30 IQD',
      'expiration': '2099-11-20 14:30:00',
      'online_status': 0,
      'enabled': 1,
      'notes': '-35000',
      'package_price': 25000,
      'last_online': '2099-10-17 21:05:00',
    }));
    final now = DateTime(2099, 10, 18, 12);
    String? value(List<CopyField> f, String label) => f.where((c) => c.label == label).map((c) => c.value).firstOrNull;

    test('لم يختر ⇒ كما كان حرفاً', () {
      final base = subscriberCopyFields(sub, now: now);
      expect(subscriberCopyFields(sub, now: now, msgFormat: null), base);
      expect(value(base, 'الدين'), 'IQD 35,000');
      expect(value(base, 'تاريخ الانتهاء'), '2099/11/20 14:30');
    });

    test('دينار + بالكلمات ⇒ المال والتاريخ وحدهما، واليوزر والباقة كما هما', () {
      const f = MsgFormat(currency: 'dinar', date: 'words');
      final base = subscriberCopyFields(sub, now: now);
      final got = subscriberCopyFields(sub, now: now, msgFormat: f);
      expect(got.length, base.length);
      expect(value(got, 'الدين'), '35,000 دينار عراقي');
      expect(value(got, 'تاريخ الانتهاء'), formatMsgText('2099/11/20 14:30', f));
      expect(value(got, 'تاريخ الانتهاء'), contains('تشرين الثاني 2099، 14:30'));
      expect(value(got, 'آخر اتصال'), formatMsgText(value(base, 'آخر اتصال')!, f));
      for (var i = 0; i < got.length; i++) {
        if (!{'السعر', 'تاريخ الانتهاء', 'الدين', 'رصيد دائن', 'آخر اتصال', 'آخر تسديد'}.contains(got[i].label)) {
          expect(got[i], base[i], reason: got[i].label);
        }
      }
      expect(value(got, 'اسم المستخدم'), 'IQD7');
      expect(value(got, 'الباقة'), 'باقة 30 IQD');
      final dmy = subscriberCopyFields(sub, now: now, msgFormat: const MsgFormat(date: 'dmy'));
      expect(value(dmy, 'تاريخ الانتهاء'), '20/11/2099 14:30');
      expect(value(dmy, 'الدين'), 'IQD 35,000', reason: 'العملة لم تُختر');
    });

    test('«د.ع» ⇒ المال «N د.ع» بالمسافة الضيّقة، والتاريخ كما هو حين لم يُختر', () {
      final base = subscriberCopyFields(sub, now: now);
      final got = subscriberCopyFields(sub, now: now, msgFormat: const MsgFormat(currency: 'da'));
      expect(got.length, base.length);
      expect(value(got, 'الدين'), '35,000$kNnbspد.ع');
      expect(value(got, 'تاريخ الانتهاء'), value(base, 'تاريخ الانتهاء'));
      expect(value(got, 'اسم المستخدم'), 'IQD7');
      expect(value(got, 'الباقة'), 'باقة 30 IQD');
    });
  });

  group('الواتساب اليدويّ', () {
    late UrlLauncherPlatform saved;
    late _FakeLauncher fake;
    setUp(() {
      saved = UrlLauncherPlatform.instance;
      fake = _FakeLauncher();
      UrlLauncherPlatform.instance = fake;
    });
    tearDown(() {
      UrlLauncherPlatform.instance = saved;
      MsgFormatStore.debugOverride = null;
    });

    test('النصّ بصيغتَي شركة المشترك قبل فتح واتساب الوكيل؛ لم يختر ⇒ كما هو — والرقم وعملته بمسافةٍ لاصقة (٢١ ديسمبر)', () async {
      final asked = <String?>[];
      MsgFormatStore.debugOverride = (k) async {
        asked.add(k);
        return k == 'c000000000001' ? const MsgFormat(currency: 'dinar', date: 'dmy') : null;
      };
      const msg = 'الدين: IQD 25,000 — ينتهي 2027-01-06 23:59';
      expect(await openManualWa(phone: '07701234567', message: msg, companyKey: 'c000000000001'), isTrue);
      expect(_waText(fake.launched.last), 'الدين: 25,000\u00a0دينار\u00a0عراقي — ينتهي 06/01/2027 23:59');
      expect(await openManualWa(phone: '07701234567', message: msg), isTrue);
      expect(_waText(fake.launched.last), 'الدين: IQD\u00a025,000 — ينتهي 2027-01-06 23:59');
      expect(asked, ['c000000000001', null]);
    });

    test('«د.ع»: من واتساب الوكيل «N د.ع» بالمسافة الضيّقة ولا IQD', () async {
      MsgFormatStore.debugOverride = (k) async => const MsgFormat(currency: 'da', date: 'words');
      const msg = 'الدين: IQD 25,000 — ينتهي 2027-01-06 23:59';
      expect(await openManualWa(phone: '07701234567', message: msg, companyKey: 'c000000000001'), isTrue);
      expect(_waText(fake.launched.last), 'الدين: 25,000$kNnbspد.ع — ينتهي الأربعاء 6 كانون الثاني 2027، 23:59');
    });
  });

  test('الوصل: «دينار عراقي» بدل «د.ع» حين يختارها الوكيل، وغيرها كما كان', () {
    ReceiptDoc doc(MsgFormat? f) => ReceiptDoc(
          kind: ReceiptKind.activation,
          issuedAt: DateTime.utc(2026, 12, 13, 15),
          shopName: 'محلّ',
          subscriberName: 'علي',
          username: 'u1',
          look: ReceiptSettings(msgFormat: f),
          pay: ReceiptPay.partial,
          amount: 1250000,
          partialAmount: 750000,
          newBalance: -500000,
        );
    final plain = doc(null).transactionRows.map((r) => r.$2).toList();
    expect(plain.where((v) => v.contains('د.ع')).length, 3);
    final iqd = doc(const MsgFormat(currency: 'iqd', date: 'words')).transactionRows.map((r) => r.$2).toList();
    expect(iqd, plain, reason: 'IQD أو التاريخ وحده ⇒ الوصل كما كان');
    final dinar = doc(const MsgFormat(currency: 'dinar')).transactionRows.map((r) => r.$2).toList();
    expect(dinar.where((v) => v.contains('د.ع')), isEmpty);
    expect(dinar, contains('1,250,000 دينار عراقي'));
    expect(dinar, contains('500,000 دينار عراقي'));
    final da = doc(const MsgFormat(currency: 'da', date: 'words')).transactionRows.map((r) => r.$2).toList();
    expect(da, plain, reason: '«د.ع» ⇒ الوصل «د.ع» كما كان');
  });
}
