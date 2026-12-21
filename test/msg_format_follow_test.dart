import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:rad_mysvcs/core/util/format.dart';
import 'package:rad_mysvcs/api/device_config_api.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/api/message_style_api.dart';
import 'package:rad_mysvcs/api/receipt_settings_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/core/util/msg_format.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/manual_wa_sender.dart';
import 'package:rad_mysvcs/services/msg_format_store.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/services/receipt_pdf.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'sim_el/sim_harness.dart';

/// «شكل المبالغ والتاريخ» يُتَّبع فور الحفظ (١٤ ديسمبر — لنسخة فحص 212): إعدادات الوصل مخبّأةٌ ٥ دقائق، فيثبت هذا الملفّ أنّ
/// الاختيار الجديد يصل فوراً إلى ما يُنسَّق بالتطبيق — الوصل (ما تقرؤه خدمة الوصل)، والواتساب اليدويّ، و«نسخ كلّ المعلومات» في
/// صفحة مشتركٍ كانت مفتوحة لحظة الاختيار (بلا إعادة فتحها) — وأنّ ردّاً طُلب قبل الحفظ لا يعيد القديم إلى المخبأ.

const _rs = '/api/v2/receipt-settings';
const _ms = '/api/whatsapp/message-style/2';

/// حال الخادم: اختيار الوكيل، وبوّابةٌ تؤخّر ردّ إعدادات الوصل (بما كان لحظة وصول الطلب).
class _Server {
  String? currency;
  String? date;
  Completer<void>? gate;

  void serve(SimServer s) {
    s.on('GET', _rs, (_) async {
      final snap = {'currency': currency, 'date': date};
      final g = gate;
      if (g != null) await g.future;
      return SimReply(200, {
        'success': true,
        'data': {if (snap['currency'] != null || snap['date'] != null) 'msg_format': snap},
      });
    });
    s.on('PUT', _ms, (o) {
      final b = Map<String, dynamic>.from(o.data as Map);
      if (b.containsKey('currency')) currency = b['currency'] as String?;
      if (b.containsKey('date')) date = b['date'] as String?;
      return SimReply(200, {'success': true, 'data': {'currency': currency, 'date': date}});
    });
  }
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

Subscriber _sub() => Subscriber.fromJson({
      'idx': '7',
      'username': 'user7',
      'firstname': 'اثير',
      'lastname': 'الركابي',
      'phone': '9647765670141',
      'profile_name': '3--Standard',
      'profile_id': 7,
      'expiration': '2026-11-20 14:30:00',
      'online_status': 0,
      'enabled': 1,
      'notes': '-55000',
      'parent_username': 'admin@popq',
      'package_price': 45000,
    });

List<String> _mockClipboard(WidgetTester t) {
  final clips = <String>[];
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') clips.add((call.arguments as Map)['text'] as String);
    return null;
  });
  addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return clips;
}

ReceiptDoc _doc(ReceiptSettings look) => ReceiptDoc(
      kind: ReceiptKind.activation,
      issuedAt: DateTime.utc(2026, 12, 13, 15),
      shopName: 'محلّ',
      subscriberName: 'علي',
      username: 'u1',
      look: look,
      pay: ReceiptPay.partial,
      amount: 1250000,
      partialAmount: 750000,
      newBalance: -500000,
    );

void main() {
  late SimServer server;
  late _Server st;
  setUpAll(simSetUpAll);
  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'myservices'});
    SubscribersApi.clearAllCaches();
    DeviceConfigApi.clearAllCaches();
    await DeviceProbeApi.clearAllCaches();
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
    ReceiptSettingsApi.invalidate();
    MsgFormatStore.debugOverride = null;
    st = _Server()..serve(server);
  });
  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
    ReceiptSettingsApi.invalidate();
  });

  testWidgets('بعد الحفظ فوراً — لا بعد خمس دقائق: الوصل والواتساب اليدويّ بالاختيار الجديد', (t) async {
    final saved = UrlLauncherPlatform.instance;
    final fake = _FakeLauncher();
    UrlLauncherPlatform.instance = fake;
    addTearDown(() => UrlLauncherPlatform.instance = saved);
    const msg = 'الدين: IQD 25,000 — ينتهي 2027-01-06 23:59';

    await t.runAsync(() async {
      // قبل الاختيار: لم يختر، والمخبأ يعمل (قراءتان ⇒ طلبٌ واحد) — وإلّا لما كان للاختبار معنى
      expect(await MsgFormatStore.of(null), isNull);
      expect(await MsgFormatStore.of(null), isNull);
      expect(server.calls('GET', _rs).length, 1);
      expect(await openManualWa(phone: '07701234567', message: msg), isTrue);
      expect(_waText(fake.launched.last), 'الدين: IQD\u00a025,000 — ينتهي 2027-01-06 23:59',
          reason: 'لم يختر ⇒ كما هو، والرقم وعملته بمسافةٍ لاصقة (٢١ ديسمبر)');

      // الحفظ كما تفعل البطاقة: المبلغ ثمّ التاريخ (طلبان بحقلٍ واحد)
      expect((await MessageStyleApi.saveFormat(currency: 'dinar')).ok, isTrue);
      expect((await MessageStyleApi.saveFormat(date: 'words')).ok, isTrue);

      // فوراً: قراءةٌ جديدة من الخادم لا المخبأ القديم
      final f = await MsgFormatStore.of(null);
      expect(f?.currency, 'dinar');
      expect(f?.date, 'words');
      expect(server.calls('GET', _rs).length, greaterThan(1));

      // الواتساب اليدويّ
      expect(await openManualWa(phone: '07701234567', message: msg), isTrue);
      final sent = _waText(fake.launched.last);
      expect(sent, glueCurrency(formatMsgText(msg, f)));
      expect(sent, contains('25,000\u00a0دينار\u00a0عراقي'));
      expect(sent, contains('كانون الثاني'));

      // الوصل: خدمة الوصل تقرأ ReceiptSettingsApi.fetch (CompanyRoute.pin بشركة المشترك) — تحمل الاختيار الجديد
      final look = await ReceiptSettingsApi.fetch();
      expect(look?.msgFormat?.currency, 'dinar');
      expect(look?.msgFormat?.date, 'words');
      final doc = _doc(look!);
      final rows = doc.transactionRows.map((r) => r.$2).toList();
      expect(rows.where((v) => v.contains('د.ع')), isEmpty);
      expect(rows, contains('1,250,000 دينار عراقي'));
      expect(doc.dated('2027-01-06 23:59'), receiptDateText('2027-01-06 23:59', f));
      expect(doc.dated('2027-01-06 23:59'), contains('كانون الثاني'));
    });
  });

  testWidgets('ردٌّ طُلب قبل الحفظ (بالقديم) لا يعيد القديم إلى المخبأ', (t) async {
    await t.runAsync(() async {
      final g = Completer<void>();
      st.gate = g;
      final early = ReceiptSettingsApi.fetch(); // وصل الخادم والاختيار «لم يختر»
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(server.calls('GET', _rs).length, 1);
      st.gate = null;

      expect((await MessageStyleApi.saveFormat(currency: 'dinar')).ok, isTrue);
      g.complete(); // الردّ القديم يصل بعد الحفظ
      expect((await early)?.msgFormat, isNull, reason: 'من سأل قبل الحفظ يأخذ ما كان');

      final f = await MsgFormatStore.of(null);
      expect(f?.currency, 'dinar', reason: 'الردّ القديم لم يُخبّأ بعد الحفظ');
    });
  });

  testWidgets('صفحة مشتركٍ مفتوحة لحظة الاختيار: «نسخ كلّ المعلومات» يتبعه بلا إعادة فتح الصفحة', (t) async {
    final clips = _mockClipboard(t);
    await pumpSim(t, const SimVariant(390, dark: false), home: (_) => SubscriberDetailScreen(sub: _sub()), settle: false);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));

    await t.tap(find.byTooltip('copy.all'.tr()));
    await t.pump();
    final before = clips.last;
    expect(before, isNot(contains('دينار عراقي')));
    expect(before, isNot(contains('20/11/2026')));

    // الوكيل يختار من «قوالب الرسائل» والصفحة باقية (تبويب المشتركين)
    await t.runAsync(() async {
      expect((await MessageStyleApi.saveFormat(currency: 'dinar')).ok, isTrue);
      expect((await MessageStyleApi.saveFormat(date: 'dmy')).ok, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 80)); // قراءة الصفحة الجديدة
    });
    await t.pump();

    await t.tap(find.byTooltip('copy.all'.tr()));
    await t.pump();
    final after = clips.last;
    expect(after, contains('دينار عراقي'), reason: after);
    expect(after, contains('20/11/2026 14:30'), reason: after);
    expect(after, isNot(contains('IQD')), reason: after);

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  });
}
