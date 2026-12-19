import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/wa_send_settings_api.dart';
import 'package:rad_mysvcs/api/wa_share_models.dart';
import 'package:rad_mysvcs/api/whatsapp_api.dart';
import 'package:rad_mysvcs/screens/whatsapp/wa_send_settings_sheet.dart' show waSendPagesLabel;
import 'package:rad_mysvcs/screens/whatsapp/whatsapp_status_screen.dart';
import 'package:rad_mysvcs/screens/whatsapp/widgets/wa_send_settings_card.dart';
import 'package:rad_mysvcs/screens/whatsapp/widgets/wa_share_card.dart';
import 'package:rad_mysvcs/services/account_service.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'employee_ledger/ledger_fixture.dart' show LedgerDiskLoader;
import 'sim_el/sim_harness.dart';

/// «واتساب واحد لكلّ صفحاتك» + «وضع المخاطرة» بالتطبيق (١٨ ديسمبر ٢٠٢٦ — الخادم whatsapp/waShare.js وserver/waShareRoutes.js
/// وserver/waSendPrefs.js): النموذج بردود الخادم نفسها، طبقة الحساب (توكن الحساب وحده)، البطاقة بحالاتها (مضيف/مشارِك/بلا بطاقة)،
/// شاشة الواتساب للمشارِك (لا ربط ولا فصل)، «إعدادات الإرسال» للمشارِك (للقراءة)، ووضع المخاطرة (تشغيلٌ بحدٍّ وموافقة، وإطفاءٌ بتأكيد،
/// والموظّف مقفل)، وأضيق شاشة بخطٍّ مكبّر.

const _warn = 'وضع المخاطرة يرفع حدّ الأرقام الجديدة فوق الحدّ الآمن الذي يحمي رقمك. قد يقيّد واتساب رقمك أو يحظره نهائيّاً، '
    'والمسؤوليّة عليك وحدك. وإن نبّه واتساب رقمك نوقف الرسائل للأرقام الجديدة تلقائيّاً حمايةً له.';

Map<String, dynamic> _page(String id, String label,
        {bool enabled = true, bool connected = true, String? tail, String? from, List<String> sharers = const []}) =>
    {
      'admin_id': id,
      // ١٩ ديسمبر: الاسم بـname («اسم الوكيل») والرابط بـlabel — صفحات الشركة الواحدة رابطها واحد
      'name': label,
      'label': 'reseller-supernet.net',
      'sas_code': 'supernet',
      'username': 'u$id',
      'enabled': enabled,
      'wa': {'connected': connected, 'phone_tail': tail},
      'shares_from': from,
      'sharers': sharers,
    };

Map<String, dynamic> _state(List<Map<String, dynamic>> pages) => {'ok': true, 'pages': pages};

/// المضيف 900001 (…0568) تشاركه الكرادة 900002؛ المنصور 900003 مستقلّة؛ 900004 بلا واتساب؛ 900005 غير مفعّلة.
List<Map<String, dynamic>> _hostPages({bool mansourShares = false}) => [
      _page('900001', 'الصفحة الرئيسيّة', tail: '0568', sharers: ['900002', if (mansourShares) '900003']),
      _page('900002', 'صفحة الكرادة', tail: '0568', from: '900001'),
      _page('900003', 'صفحة المنصور', tail: mansourShares ? '0568' : '0990', from: mansourShares ? '900001' : null),
      _page('900004', 'صفحة بلا واتساب', connected: false),
      _page('900005', 'صفحة غير مفعّلة', enabled: false, tail: '1234'),
    ];

Map<String, dynamic> _view({bool riskAvailable = true, bool riskOn = false, int riskCap = 600, String? sharedFrom, int? numberPages}) {
  final cap = riskOn ? riskCap : 50;
  return {
    'shared_from': sharedFrom,
    'risk_mode': {
      'available': riskAvailable && sharedFrom == null,
      'on': riskOn,
      'cap': riskOn ? riskCap : null,
      'min': 10,
      'max': 1000,
      'ack_at': riskOn ? '2026-12-18T09:15:00Z' : null,
      'warning': _warn,
      'shared_from': sharedFrom,
    },
    'smart': true,
    'mode': 'auto',
    'prefs': {
      'cap': null,
      'gap': 'normal',
      'meal': null,
      'start_hour': null,
      'stop_hour': null,
      'meals_per_day': null,
      'meal_hours': null,
      'gap_cold_s': null,
      'gap_warm_s': null
    },
    'auto': {
      'cap': 50,
      'meal': 6,
      'start_hour': 9,
      'stop_hour': 21,
      'gap': 'normal',
      'gap_cold_s': [30, 45],
      'gap_warm_s': [20, 30]
    },
    'effective': {
      'cap': cap,
      'meal': 6,
      'meals_per_day': 12,
      'start_hour': 9,
      'stop_hour': 21,
      'gap': 'normal',
      'gap_seconds': [30, 45],
      'batch_mode': 'hourly',
      'batch_size': 6,
      'batch_times': null,
      'warm_seconds': [20, 30]
    },
    'today': {
      'safe_cap': 50,
      'why': 'ladder',
      'used': 7,
      'left': cap - 7,
      'brake_until': null,
      if (numberPages != null) 'number_pages': numberPages,
    },
    'bounds': {
      'cap': [5, 50],
      'meal': [1, 40],
      'start_hour': [7, 12],
      'stop_hour': [13, 23],
      'gaps': [
        {
          'key': 'calm',
          'seconds': [45, 70]
        },
        {
          'key': 'normal',
          'seconds': [30, 45]
        },
        {
          'key': 'fast',
          'seconds': [20, 30]
        },
      ],
      'meals_per_day': [1, 12],
      'meal_hours': [7, 22],
      'batch_max': 40,
      'gap_cold_s': [20, 300],
      'gap_warm_s': [7, 300]
    },
    'risk': {
      'level': 'green',
      'reasons': ['إعداداتك ضمن الحدود الآمنة']
    },
  };
}

final _iso = RegExp('[\u2066-\u2069]');
String _clean(String s) => s.replaceAll(_iso, '');

void main() {
  late SimServer api;
  late SimServer account;

  setUpAll(simSetUpAll);

  setUp(() async {
    api = await simSetUp(secure: {'auth.admin_id': '900001', 'auth.admin_username': 'admin@shots'});
    account = SimServer();
    AccountApi.dio.httpClientAdapter = account;
    AccountApi.tokenSource = ({bool force = false}) async => 'account-test';
    PermissionsService.debugSet(isEmployee: false);
  });

  tearDown(() {
    AccountApi.tokenSource = AccountService.idToken;
    PermissionsService.debugReset();
  });

  Widget app(Widget child, {double scale = 1.0}) => EasyLocalization(
        supportedLocales: const [Locale('ar'), Locale('en')],
        path: 'assets/translations',
        startLocale: const Locale('ar'),
        fallbackLocale: const Locale('ar'),
        saveLocale: false,
        assetLoader: const LedgerDiskLoader(),
        child: Builder(
          builder: (c) => MaterialApp(
            locale: c.locale,
            supportedLocales: c.supportedLocales,
            localizationsDelegates: c.localizationDelegates,
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Builder(
                builder: (ctx) => MediaQuery(
                  data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)),
                  child: Scaffold(body: SingleChildScrollView(child: child)),
                ),
              ),
            ),
          ),
        ),
      );

  Future<void> phone(WidgetTester t, {double width = 430, double height = 1800}) async {
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
  }

  Future<void> settle(WidgetTester t, {int ticks = 12}) async {
    for (var i = 0; i < ticks; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tapIt(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.tap(f);
    await settle(t, ticks: 8);
  }

  bool switchOn(WidgetTester t, String key) => t.widget<Switch>(find.byKey(ValueKey(key))).value;
  String textOf(WidgetTester t, String key) => _clean(t.widget<Text>(find.byKey(ValueKey(key))).data ?? '');

  // ───────────────────────────── النموذج وطبقة الحساب ─────────────────────────────

  test('أ النموذج بردود الخادم: الحال والمشارِك والمضيف، والرفض الشكليّ، والذيل المعزول، و«shared» بحال الاتّصال، والمخاطرة بالإعدادات',
      () {
    final st = WaShareState.fromJson(_state(_hostPages()))!;
    expect(st.pages.length, 5);
    expect(st.page('900002')!.isSharer, isTrue);
    expect(st.page('900002')!.sharesFrom, '900001');
    expect(st.page('900001')!.isHost, isTrue);
    expect(st.page('900001')!.name, 'الصفحة الرئيسيّة');
    expect(st.page('900004')!.connected, isFalse);
    expect(WaShareState.fromJson({'ok': false, 'pages': []}), isNull);
    expect(WaShareState.fromJson({'ok': true}), isNull);
    expect(
        WaShareState.fromJson({
          'ok': true,
          'pages': [
            {'label': 'بلا معرّف'}
          ]
        })!
            .pages,
        isEmpty,
        reason: 'صفٌّ بلا معرّف يُهمل');
    expect(WaSharePage.fromJson({'admin_id': '7', 'label': '', 'username': ''})!.name, '7');
    // ١٩ ديسمبر: الاسم ⇒ اليوزر ⇒ الرابط ⇒ المعرّف؛ وسطر التعريف «اليوزر · الرابط» بلا تكرار ما صار اسماً
    expect(st.page('900002')!.idLine, 'u900002 · reseller-supernet.net');
    final noName = WaSharePage.fromJson({'admin_id': '8', 'label': 'reseller-supernet.net', 'username': 'admin@poox', 'name': '  '})!;
    expect(noName.name, 'admin@poox', reason: 'اسمٌ فارغ ⇒ اليوزر');
    expect(noName.idLine, 'reseller-supernet.net');
    final linkOnly = WaSharePage.fromJson({'admin_id': '9', 'label': 'reseller-supernet.net'})!;
    expect(linkOnly.name, 'reseller-supernet.net');
    expect(linkOnly.idLine, '', reason: 'لا يتكرّر الاسم بسطر التعريف');
    expect(_clean(waPhoneTail('0568')), '…0568');
    expect(waPhoneTail('0568').startsWith('\u2066'), isTrue, reason: 'معزولٌ LTR داخل الجملة العربيّة');
    expect(waPhoneTail(null), '');

    final shared = WhatsConnectionStatus.fromJson({
      'success': true,
      'connected': true,
      'shared': {'host_admin_id': '900002', 'host_username': 'karada@shots'}
    });
    expect(shared.shared, isTrue);
    expect(shared.sharedHostUsername, 'karada@shots');
    expect(WhatsConnectionStatus.fromJson({'success': true, 'connected': true}).shared, isFalse);

    final on = WaSendSettings.fromJson(_view(riskOn: true))!;
    expect(on.riskMode!.on, isTrue);
    expect(on.riskMode!.cap, 600);
    expect(on.riskMode!.max, 1000);
    expect(on.riskMode!.warning, contains('يحظره نهائيّاً'));
    expect(on.effCap, 600);
    expect(on.shared, isFalse);
    final sh = WaSendSettings.fromJson(_view(sharedFrom: '900002'))!;
    expect(sh.shared, isTrue);
    expect(sh.riskMode!.available, isFalse);
    final old = Map<String, dynamic>.from(_view())
      ..remove('risk_mode')
      ..remove('shared_from');
    expect(WaSendSettings.fromJson(old)!.riskMode, isNull, reason: 'خادمٌ أقدم ⇒ لا «وضع المخاطرة»');
    expect(WaSendSettings.fromJson(old)!.shared, isFalse);
  });

  test('ب طبقة الحساب: القراءة والبدء والإيقاف بتوكن الحساب وحده (بلا Authorization الشركة)، والرفض بنصّ الخادم، و404 ⇒ null', () async {
    account.reply('GET', '/api/account/wa-share', 200, _state(_hostPages()));
    final st = await AccountApi.waShare();
    expect(st!.pages.length, 5);
    final g = account.calls('GET', '/api/account/wa-share').single;
    expect(g.headers['x-account-token'], 'account-test');
    expect(g.headers['Authorization'] ?? g.headers['authorization'], isNull, reason: 'لا توكن الساس على طبقة الحساب');

    account.reply('PUT', '/api/account/wa-share', 200, _state(_hostPages(mansourShares: true)));
    final r = await AccountApi.startWaShare('900003', '900001');
    expect(r.data!.page('900003')!.sharesFrom, '900001');
    expect(account.bodies('PUT', '/api/account/wa-share').single, {'admin_id': '900003', 'host_admin_id': '900001'});

    account.reply('DELETE', '/api/account/wa-share/900004', 409,
        {'ok': false, 'code': 'WA_SHARE_NOT_SHARED', 'message': 'هذه الصفحة لا تشارك واتساب صفحةٍ أخرى'});
    final d = await AccountApi.stopWaShare('900004');
    expect(d.data, isNull);
    expect(d.code, 'WA_SHARE_NOT_SHARED');
    expect(d.error, 'هذه الصفحة لا تشارك واتساب صفحةٍ أخرى');

    account.reply('PUT', '/api/account/wa-share', 500, {'ok': false});
    final e = await AccountApi.startWaShare('900003', '900001');
    expect(e.data, isNull);
    expect(e.error, contains('لم يتغيّر شيء'));

    account.reply('GET', '/api/account/wa-share', 404, {'error': 'not found'});
    expect(await AccountApi.waShare(), isNull, reason: 'خادمٌ أقدم ⇒ لا بطاقة');
  });

  // ───────────────────────────── البطاقة ─────────────────────────────

  testWidgets('ج البطاقة للمضيف: المفعّلة وحدها، ومفتاح صفحةٍ ⇒ تأكيد ⇒ PUT ⇒ تعمل من هذا الرقم؛ والإلغاء لا يرسل شيئاً',
      (t) async {
    await phone(t);
    account.reply('GET', '/api/account/wa-share', 200, _state(_hostPages()));
    account.reply('PUT', '/api/account/wa-share', 200, _state(_hostPages(mansourShares: true)));
    var changed = 0;
    await t.pumpWidget(app(WaShareCard(onChanged: () => changed++)));
    await settle(t);
    expect(find.byKey(const ValueKey('wa-share-card')), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-share-row-900003')), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-share-row-900005')), findsNothing, reason: 'المفتاح مطفأٌ لها ⇒ ليست بالقائمة');
    expect(switchOn(t, 'wa-share-toggle-900002'), isTrue);
    expect(switchOn(t, 'wa-share-toggle-900003'), isFalse);

    // الإلغاء أوّلاً
    await tapIt(t, find.byKey(const ValueKey('wa-share-toggle-900003')));
    expect(find.text('نعم، تتبعها'), findsOneWidget);
    expect(find.textContaining('وقوالبها ورسائلها المجدولة وإعدادات واتسابها تصير نسخةً من هذه الصفحة'), findsOneWidget);
    await tapIt(t, find.text('common.cancel'.tr()));
    expect(account.calls('PUT', '/api/account/wa-share'), isEmpty, reason: 'رفض التأكيد ⇒ لا طلب');

    await tapIt(t, find.byKey(const ValueKey('wa-share-toggle-900003')));
    await tapIt(t, find.text('نعم، تتبعها'));
    expect(account.bodies('PUT', '/api/account/wa-share').single, {'admin_id': '900003', 'host_admin_id': '900001'});
    expect(switchOn(t, 'wa-share-toggle-900003'), isTrue);
    expect(changed, 1);
    await simDrain(t);
  });

  testWidgets('د التابعة: «تتبع واتساب «صفحة الكرادة»» + يوزرها ورابطها، و«اربط واتساب مستقلّ» ⇒ DELETE لهذه الصفحة', (t) async {
    await phone(t);
    account.reply('GET', '/api/account/wa-share', 200,
        _state([_page('900001', 'الصفحة الرئيسيّة', tail: '0568', from: '900002'), _page('900002', 'صفحة الكرادة', tail: '0568', sharers: ['900001'])]));
    account.reply('DELETE', '/api/account/wa-share/900001', 200,
        _state([_page('900001', 'الصفحة الرئيسيّة', connected: false), _page('900002', 'صفحة الكرادة', tail: '0568')]));
    await t.pumpWidget(app(const WaShareCard()));
    await settle(t);
    expect(textOf(t, 'wa-share-from'), 'هذه الصفحة تتبع واتساب «صفحة الكرادة» …0568');
    expect(textOf(t, 'wa-share-from-id'), 'u900002 · reseller-supernet.net');
    expect(find.text('اربط واتساب مستقلّ'), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-share-list')), findsNothing);
    await tapIt(t, find.byKey(const ValueKey('wa-share-stop')));
    expect(find.textContaining('ترجع قوالبها ورسائلها المجدولة وإعدادات واتسابها كما كانت قبل المتابعة'), findsOneWidget);
    await tapIt(t, find.text('نعم، مستقلّة'));
    expect(account.calls('DELETE', '/api/account/wa-share/900001').length, 1);
    expect(find.byKey(const ValueKey('wa-share-from')), findsNothing, reason: 'عادت لواتسابها');
    await simDrain(t);
  });

  testWidgets('هـ لا بطاقة: الموظّف (بلا طلب)، صفحةٌ غير مفعّلة، لا صفحة أخرى مفعّلة، خادمٌ أقدم', (t) async {
    await phone(t);
    PermissionsService.debugSet(isEmployee: true, permissions: {'whatsapp.connect': true});
    await t.pumpWidget(app(const WaShareCard()));
    await settle(t);
    expect(find.byKey(const ValueKey('wa-share-card')), findsNothing);
    expect(account.requests, isEmpty, reason: 'الموظّف لا يسأل طبقة الحساب');
    PermissionsService.debugSet(isEmployee: false);

    final cases = <String, Map<String, dynamic>>{
      'هذه غير مفعّلة': _state([_page('900001', 'أ', enabled: false), _page('900002', 'ب')]),
      'لا أخرى مفعّلة': _state([_page('900001', 'أ'), _page('900002', 'ب', enabled: false)]),
    };
    for (final c in cases.entries) {
      account.reply('GET', '/api/account/wa-share', 200, c.value);
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(app(WaShareCard(key: ValueKey(c.key))));
      await settle(t);
      expect(find.byKey(const ValueKey('wa-share-card')), findsNothing, reason: c.key);
    }
    account.reply('GET', '/api/account/wa-share', 404, {'error': 'x'});
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(app(const WaShareCard(key: ValueKey('old'))));
    await settle(t);
    expect(find.byKey(const ValueKey('wa-share-card')), findsNothing, reason: 'خادمٌ أقدم');
  });

  testWidgets('و صفحةٌ بلا واتساب: «اتبع صفحةً أخرى» ⇒ الاختيار (اسمها ويوزرها ورابطها) ⇒ تأكيد ⇒ PUT؛ ورفض الخادم بنصّه',
      (t) async {
    await phone(t);
    account.reply('GET', '/api/account/wa-share', 200,
        _state([_page('900001', 'الرئيسيّة', connected: false), _page('900003', 'صفحة المنصور', tail: '0990')]));
    account.reply('PUT', '/api/account/wa-share', 409,
        {'ok': false, 'code': 'WA_SHARE_HOST_DOWN', 'message': 'واتساب الصفحة المختارة غير متّصل — اربطه من تلك الصفحة أوّلاً'});
    await t.pumpWidget(app(const WaShareCard()));
    await settle(t);
    expect(find.byKey(const ValueKey('wa-share-row-900003')), findsNothing, reason: 'غير متّصلة ⇒ لا قائمة «ترسل من رقمي»');
    await tapIt(t, find.byKey(const ValueKey('wa-share-use')));
    expect(find.textContaining('u900003 · reseller-supernet.net'), findsOneWidget, reason: 'تحت الاسم يوزرها ورابطها');
    await tapIt(t, find.byKey(const ValueKey('wa-share-host-900003')));
    await tapIt(t, find.text('نعم، اتبعها'));
    expect(account.bodies('PUT', '/api/account/wa-share').single, {'admin_id': '900001', 'host_admin_id': '900003'});
    expect(find.textContaining('اربطه من تلك الصفحة أوّلاً'), findsOneWidget);
    await simDrain(t);
  });

  // ───────────────────────────── شاشة الواتساب ─────────────────────────────

  testWidgets('ز شاشة الواتساب للتابعة: سطر «تتبع واتساب «karada@shots»» وطريق الاستقلال، ولا اتّصال/فصل/فكّ ولا طريقة ربط', (t) async {
    await phone(t);
    api.reply('GET', '/api/whatsapp/connection-status/900001', 200, {
      'success': true,
      'connected': false,
      'status': 'STOPPED',
      'shared': {'host_admin_id': '900002', 'host_username': 'karada@shots'},
    });
    account.reply('GET', '/api/account/wa-share', 404, {'error': 'x'});
    await t.pumpWidget(app(const SizedBox(height: 1700, child: WhatsAppStatusScreen())));
    await settle(t, ticks: 20);
    expect(find.byKey(const ValueKey('wa-shared-line')), findsOneWidget);
    expect(find.textContaining('karada@shots'), findsWidgets);
    expect(find.textContaining('هذه الصفحة تتبع واتساب «'), findsOneWidget);
    expect(find.textContaining('«اربط واتساب مستقلّ» من بطاقة «واتساب واحد لكلّ صفحاتك»'), findsOneWidget);
    expect(find.text('wa.connect_btn'.tr()), findsNothing, reason: 'لا زرّ اتّصال للمشارِك');
    expect(find.text('wa.disconnect_short'.tr()), findsNothing);
    expect(find.text('wa.unlink_btn'.tr()), findsNothing);
    expect(api.calls('POST', '/api/whatsapp/start-session'), isEmpty);
    await t.pumpWidget(const SizedBox());
    await simDrain(t);
  });

  // ───────────────────────────── «إعدادات الإرسال» و«وضع المخاطرة» ─────────────────────────────

  Future<void> openSheet(WidgetTester t, {double scale = 1.0}) async {
    await t.pumpWidget(app(const WaSendSettingsCard(), scale: scale));
    await settle(t);
    await tapIt(t, find.byKey(const ValueKey('wa-send-card-edit')));
  }

  testWidgets('ح وضع المخاطرة: المفتاح يفتح النموذج؛ بلا موافقة أو فوق الأعلى مقفل؛ ٦٠٠ + موافقة ⇒ PUT …/risk ⇒ «مفعّل»',
      (t) async {
    await phone(t);
    api.reply('GET', '/api/whatsapp/send-settings/900001', 200, {'success': true, 'data': _view()});
    api.on('PUT', '/api/whatsapp/send-settings/900001/risk', (r) {
      final b = r.data as Map;
      return SimReply(200, {'success': true, 'data': _view(riskOn: b['on'] == true, riskCap: (b['cap'] as int?) ?? 600)});
    });
    await openSheet(t);
    expect(find.byKey(const ValueKey('wa-risk')), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-risk-cap')), findsNothing, reason: 'النموذج مغلقٌ قبل المفتاح');
    await tapIt(t, find.byKey(const ValueKey('wa-risk-switch')));
    expect(find.byKey(const ValueKey('wa-risk-cap')), findsOneWidget);
    expect(find.textContaining('يحظره نهائيّاً'), findsOneWidget, reason: 'نصّ الخطر من الخادم');
    FilledButton save() => t.widget<FilledButton>(find.byKey(const ValueKey('wa-risk-save')));
    expect(save().onPressed, isNull, reason: 'بلا موافقة');
    await t.enterText(find.byKey(const ValueKey('wa-risk-cap')), '1500');
    await tapIt(t, find.byKey(const ValueKey('wa-risk-ack')));
    expect(save().onPressed, isNull, reason: '1500 فوق الأعلى 1000');
    await t.enterText(find.byKey(const ValueKey('wa-risk-cap')), '600');
    await settle(t, ticks: 2);
    expect(save().onPressed, isNotNull);
    expect(api.calls('PUT', '/api/whatsapp/send-settings/900001/risk'), isEmpty, reason: 'لا طلب قبل الضغط');
    await tapIt(t, find.byKey(const ValueKey('wa-risk-save')));
    expect(api.bodies('PUT', '/api/whatsapp/send-settings/900001/risk').single, {'on': true, 'cap': 600, 'ack': true});
    expect(find.byKey(const ValueKey('wa-risk-on')), findsOneWidget);
    expect(_clean(t.widget<Text>(find.byKey(const ValueKey('wa-risk-on'))).data!), contains('600 رقمٍ جديد'));
    expect(find.byKey(const ValueKey('wa-send-risk-on-strip')), findsOneWidget);
    await simDrain(t);
  });

  testWidgets('ط إطفاء وضع المخاطرة: تأكيد ⇒ {on:false} وحده ⇒ يختفي الشريط', (t) async {
    await phone(t);
    api.reply('GET', '/api/whatsapp/send-settings/900001', 200, {'success': true, 'data': _view(riskOn: true)});
    api.reply('PUT', '/api/whatsapp/send-settings/900001/risk', 200, {'success': true, 'data': _view()});
    await t.pumpWidget(app(const WaSendSettingsCard()));
    await settle(t);
    expect(find.byKey(const ValueKey('wa-send-card-risk')), findsOneWidget, reason: 'البطاقة: «وضع المخاطرة» بدل الطريقة');
    await tapIt(t, find.byKey(const ValueKey('wa-send-card-edit')));
    expect(find.byKey(const ValueKey('wa-send-risk-on-strip')), findsOneWidget);
    await tapIt(t, find.byKey(const ValueKey('wa-risk-switch')));
    expect(find.text('إطفاء وضع المخاطرة؟'), findsOneWidget);
    await tapIt(t, find.text('إطفاء'));
    expect(api.bodies('PUT', '/api/whatsapp/send-settings/900001/risk').single, {'on': false});
    expect(find.byKey(const ValueKey('wa-send-risk-on-strip')), findsNothing);
    await simDrain(t);
  });

  testWidgets('ي المشارِك بإعدادات الإرسال: سطر «تُضبط من صفحته»، الحفظ مقفل «تُضبط من صفحة الرقم»، ولا «وضع المخاطرة»', (t) async {
    await phone(t);
    api.reply('GET', '/api/whatsapp/send-settings/900001', 200, {'success': true, 'data': _view(sharedFrom: '900002')});
    await t.pumpWidget(app(const WaSendSettingsCard()));
    await settle(t);
    expect(find.byKey(const ValueKey('wa-send-card-shared')), findsOneWidget);
    await tapIt(t, find.byKey(const ValueKey('wa-send-card-edit')));
    expect(find.byKey(const ValueKey('wa-send-shared')), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-risk')), findsNothing);
    expect(find.text('تُضبط من صفحة الرقم'), findsOneWidget);
    expect(api.calls('PUT', '/api/whatsapp/send-settings/900001'), isEmpty);
    await simDrain(t);
  });

  testWidgets('ك الموظّف: «وضع المخاطرة» مقفلٌ بمكانه «لمدير الصفحة وحده» بلا مفتاح', (t) async {
    await phone(t);
    PermissionsService.debugSet(isEmployee: true, permissions: {'whatsapp.connect': true});
    api.reply('GET', '/api/whatsapp/send-settings/900001', 200, {'success': true, 'data': _view()});
    await openSheet(t);
    expect(find.byKey(const ValueKey('wa-risk')), findsOneWidget);
    expect(find.byKey(const ValueKey('wa-risk-switch')), findsNothing);
    expect(find.text('لمدير الصفحة وحده'), findsOneWidget);
    await simDrain(t);
  });

  test('م «الحدّ للرقم»: عدد صفحات الرقم من الخادم (غائبٌ ⇒ ١)، والعدد بتمييزه بعد «على»', () {
    expect(WaSendSettings.fromJson(_view(numberPages: 3))!.numberPages, 3);
    expect(WaSendSettings.fromJson(_view())!.numberPages, 1, reason: 'خادمٌ أقدم');
    expect(waSendPagesLabel(1), 'صفحةٍ واحدة');
    expect(waSendPagesLabel(2), 'صفحتين');
    expect(waSendPagesLabel(3), '3 صفحات');
    expect(waSendPagesLabel(11), '11 صفحةً');
    expect(waSendPagesLabel(100), '100 صفحةٍ');
  });

  testWidgets('ن «الحدّ للرقم» بالبطاقة والنافذة: «هذا الرقم على 3 صفحات» و«للرقم كلّه»؛ والمشارِك وصفحةٌ واحدة بلا السطر', (t) async {
    await phone(t);
    api.reply('GET', '/api/whatsapp/send-settings/900001', 200, {'success': true, 'data': _view(numberPages: 3)});
    await t.pumpWidget(app(const WaSendSettingsCard()));
    await settle(t);
    expect(textOf(t, 'wa-send-card-number'), 'هذا الرقم على 3 صفحات — «أُرسل اليوم» والحدّ يُعدّان للرقم كلّه');
    await tapIt(t, find.byKey(const ValueKey('wa-send-card-edit')));
    expect(_clean(t.widget<Text>(find.byKey(const ValueKey('wa-send-used'))).data!), contains('للرقم كلّه على 3 صفحات'));
    await simDrain(t);
    for (final v in [_view(), _view(sharedFrom: '900002', numberPages: 2)]) {
      api.reply('GET', '/api/whatsapp/send-settings/900001', 200, {'success': true, 'data': v});
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(app(WaSendSettingsCard(key: UniqueKey())));
      await settle(t);
      expect(find.byKey(const ValueKey('wa-send-card-number')), findsNothing);
    }
    await simDrain(t);
  });

  testWidgets('ل أضيق شاشة ٣٢٠ × ١٫٢: البطاقة ونموذج المخاطرة بلا فيضٍ ولا قصّ', (t) async {
    await phone(t, width: 320, height: 2400);
    account.reply('GET', '/api/account/wa-share', 200, _state(_hostPages()));
    api.reply('GET', '/api/whatsapp/send-settings/900001', 200, {'success': true, 'data': _view()});
    await t.pumpWidget(app(const WaShareCard(), scale: 1.2));
    await settle(t);
    expect(t.takeException(), isNull);
    await openSheet(t, scale: 1.2);
    await tapIt(t, find.byKey(const ValueKey('wa-risk-switch')));
    expect(t.takeException(), isNull);
    final cut = <String>[
      for (final e in find.byType(RichText).evaluate())
        if (e.renderObject is RenderParagraph && (e.renderObject! as RenderParagraph).didExceedMaxLines)
          (e.widget as RichText).text.toPlainText(),
    ];
    expect(cut, isEmpty, reason: 'نصٌّ مقصوص: $cut');
    await simDrain(t);
  });
}
