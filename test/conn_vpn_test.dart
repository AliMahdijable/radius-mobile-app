import 'dart:convert';
import 'dart:typed_data';

// منتقي الملفّات الوهميّ — الحزمة تأتي مع file_selector (لا تبعيّة جديدة بالـpubspec)
// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/conn_vpn_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/screens/whatsapp/conn_vpn_screen.dart';

import 'sim_el/sim_harness.dart';

/// «ربط VPN» بالتطبيق (٣ نوفمبر): نفق الشركة / الربط التلقائيّ بقالب سوبرنت / ملفّ الوكيل، و«فحص الاتصال» والاتصال العكسي.
/// وفورتي — FortiClient SSL VPN (١٠ ديسمبر): النموذج والحفظ والتعديل والتبديل مع ملفّ OpenVPN.
/// وWireGuard (١٠ ديسمبر): زرّه حين يقبله الخادم (kinds)، اللصق والملفّ، الرفض الباقي، المحفوظ والاستبدال، وملفّه من زرّ OpenVPN.
const _v = SimVariant(390, dark: false);

/// خادمٌ يقبل WireGuard (status.kinds)
const _kinds = ['ovpn', 'forti', 'wg'];
const _wgConf = '[Interface]\nPrivateKey = yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=\nAddress = 10.66.66.2/32\nDNS = 1.1.1.1\n\n'
    '[Peer]\nPublicKey = xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg=\nEndpoint = vpn.hawaizen.iq:51820\nAllowedIPs = 0.0.0.0/0\nPersistentKeepalive = 25\n';
const _wgProfile = {'saved': true, 'status': 'up', 'has_auth': false, 'kind': 'wg', 'host': 'vpn.hawaizen.iq', 'port': 51820, 'address': '10.66.66.2/32'};

Map<String, dynamic> _status({
  Map<String, dynamic>? company,
  Map<String, dynamic>? auto,
  Map<String, dynamic>? main,
  Map<String, dynamic>? profile,
  bool reverse = false,
  Map<String, dynamic>? lastTest,
  List<String>? kinds,
}) =>
    {
      'success': true,
      'data': {
        if (kinds != null) 'kinds': kinds,
        'company_tunnel': company,
        'auto_link': auto,
        'main': main,
        'profile': profile,
        'reverse_enabled': reverse,
        'last_test': lastTest,
        'last_sweep': {'at_ms': DateTime.now().subtract(const Duration(minutes: 5)).millisecondsSinceEpoch, 'online': 4, 'reachable': 3, 'readable': 2},
      },
    };

void main() {
  test('الحالة: الربط التلقائيّ لا يظهر لمن يصله نفق الشركة أو له ملفّه؛ الفحص متاحٌ بأيٍّ منها', () {
    final auto = ConnVpnStatus.fromJson(Map<String, dynamic>.from(_status(auto: {'label': 'سوبرنت الثالث', 'user': '@m'})['data'] as Map));
    expect((auto.autoLinked, auto.canTest, auto.covered), (true, true, false));
    final both = ConnVpnStatus.fromJson(Map<String, dynamic>.from(
        _status(auto: {'label': 'x', 'user': '@m'}, profile: {'saved': true, 'has_auth': true})['data'] as Map));
    expect((both.autoLinked, both.profileSaved, both.canTest), (false, true, true));
    final none = ConnVpnStatus.fromJson(Map<String, dynamic>.from(_status(reverse: true)['data'] as Map));
    expect(none.canTest, false);
    expect(none.remoteScan, false, reason: '«الاتصال العكسي» بلا ربط ⇒ لا فحص');
    expect(auto.remoteScan, false, reason: 'ربطٌ بلا «الاتصال العكسي» ⇒ لا فحص');
    final on = ConnVpnStatus.fromJson(Map<String, dynamic>.from(_status(company: {'label': 'x', 'healthy': true}, reverse: true)['data'] as Map));
    expect(on.remoteScan, true);
    expect(none.sweepReachable, 3);
    final a = ConnVpnAnalysis.fromJson({'ok': true, 'errors': [], 'needs_auth': false, 'embedded_auth': true, 'needs_key_password': true, 'servers': 1});
    expect((a.needsKeyPassword, a.embeddedAuth), (true, true));
  });

  test('صفحةٌ تمرّ من VPN صفحتها الرئيسيّة: الفحص متاحٌ بلا ملفّ، وليست «ربطاً تلقائيّاً»؛ ملفّها هي أو نفق شركتها يغلبان', () {
    ConnVpnStatus of(Map<String, dynamic> j) => ConnVpnStatus.fromJson(Map<String, dynamic>.from(j['data'] as Map));
    final via = of(_status(auto: {'label': 'VPN-ALL', 'user': '@s'}, main: {'label': 'main100'}));
    expect((via.viaMain, via.autoLinked, via.canTest, via.mainLabel), (true, false, true, 'main100'));
    expect(via.remoteScan, false, reason: 'مفتاحها هي مطفأ — حالها تقوله الشاشة: «تمرّ من VPN صفحتك الرئيسيّة»');
    final own = of(_status(main: {'label': 'main100'}, profile: {'saved': true, 'has_auth': true}));
    expect((own.viaMain, own.profileSaved), (false, true));
    final co = of(_status(main: {'label': 'main100'}, company: {'label': 'x', 'healthy': true}));
    expect((co.viaMain, co.covered), (false, true));
    expect(of(_status(auto: {'label': 'VPN-ALL', 'user': '@s'})).viaMain, false, reason: 'خادمٌ أقدم بلا الحقل ⇒ كما كان');
    expect(of(_status(main: {'label': null})).viaMain, true, reason: 'بلا اسم ⇒ تمرّ منها والسطر بلا اسم');
    // ١١ نوفمبر (المالك: «خليها بلا موافقة يفتح تلقائي»): المدير الفرعيّ الداخل بحسابه هو ⇒ kin manager — «مديرك» لا «صفحتك»
    expect((via.viaManager, via.mainKin), (false, null), reason: 'صفحة حسابه — خادمٌ أقدم بلا الحقل كذلك');
    final mgr = of(_status(auto: {'label': 'VPN-ALL', 'user': '@s'}, main: {'label': 'main100', 'kin': 'manager'}));
    expect((mgr.viaMain, mgr.viaManager, mgr.autoLinked, mgr.canTest), (true, true, false, true));
    expect(of(_status(main: {'label': 'main100', 'kin': 'manager'}, profile: {'saved': true})).viaManager, false, reason: 'ملفّه هو يغلب');
  });

  test('فورتي (١٠ ديسمبر): النوع والعنوان من الحالة؛ خادمٌ أقدم بلا kind ⇒ ملفّ OpenVPN', () {
    ConnVpnStatus of(Map<String, dynamic> j) => ConnVpnStatus.fromJson(Map<String, dynamic>.from(j['data'] as Map));
    final f = of(_status(profile: {'saved': true, 'has_auth': true, 'user': 'agent.1', 'kind': 'forti', 'host': '199.74.190.100', 'port': 4433}));
    expect((f.isForti, f.fortiWhere, f.profileUser, f.canTest), (true, '199.74.190.100:4433', 'agent.1', true));
    final noPort = of(_status(profile: {'saved': true, 'kind': 'forti', 'host': 'vpn.co.iq'}));
    expect(noPort.fortiWhere, 'vpn.co.iq:443');
    final ovpn = of(_status(profile: {'saved': true, 'has_auth': true, 'kind': 'ovpn'}));
    expect((ovpn.isForti, ovpn.fortiWhere), (false, ''));
    expect(of(_status(profile: {'saved': true, 'has_auth': true})).isForti, false, reason: 'خادمٌ أقدم');
    expect(of(_status()).isForti, false);
  });

  test('WireGuard (١٠ ديسمبر): الخادم يقول ما يقبله (kinds)، والمحفوظ بنقطة خادمه وعنوانه؛ خادمٌ أقدم ⇒ لا WireGuard', () {
    ConnVpnStatus of(Map<String, dynamic> j) => ConnVpnStatus.fromJson(Map<String, dynamic>.from(j['data'] as Map));
    final w = of(_status(kinds: _kinds, profile: _wgProfile));
    expect((w.isWg, w.isForti, w.wgWhere, w.wgAddress, w.wgSupported, w.canTest), (true, false, 'vpn.hawaizen.iq:51820', '10.66.66.2/32', true, true));
    expect(of(_status(kinds: _kinds, profile: {'saved': true, 'kind': 'wg', 'host': 'wg.co.iq'})).wgWhere, 'wg.co.iq:51820', reason: 'منفذ WireGuard المعتاد');
    final old = of(_status());
    expect(old.kinds, isEmpty, reason: 'خادمٌ أقدم بلا الحقل');
    expect((old.wgSupported, old.isWg), (false, false));
    expect(of(_status(kinds: ['ovpn', 'forti'])).wgSupported, false);
    final f = of(_status(kinds: _kinds, profile: {'saved': true, 'kind': 'forti', 'host': '199.74.190.100', 'port': 4433}));
    expect((f.isWg, f.isForti), (false, true));
    final a = ConnVpnAnalysis.fromJson({'ok': false, 'errors': ['هذا ملفّ WireGuard لا OpenVPN'], 'servers': 0, 'kind': 'wg'});
    expect((a.isWg, ConnVpnAnalysis.fromJson({'ok': true, 'errors': [], 'servers': 1}).isWg), (true, false));
  });

  group('الشاشة', () {
    late SimServer server;
    setUpAll(simSetUpAll);
    setUp(() async {
      server = await simSetUp(secure: {'auth.admin_id': '2957', 'auth.admin_username': 'admin@m'});
    });

    testWidgets('غير متاح (موظّف أو لم يُفتح) ⇒ رسالةٌ لا أخطاء', (t) async {
      server.reply('GET', '/api/v2/conn-vpn/status', 403, {'success': false, 'message': 'لصاحب الحساب وحده'});
      await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
      await t.pumpAndSettle();
      expect(find.textContaining('غير متاحٍ لحسابك'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('تنبيه اليوزر (المالك ١٨ ديسمبر): قبل رفع الملفّ وتحت المحفوظ؛ لا لنفق الشركة بلا ملفّ ولا لصفحةٍ تمرّ من رئيسيّتها', (t) async {
      Future<void> open(Map<String, dynamic> st) async {
        server.reply('GET', '/api/v2/conn-vpn/status', 200, st);
        await t.pumpWidget(const SizedBox()); // شاشةٌ جديدة لا حالة السابقة
        await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
        await t.pumpAndSettle();
      }

      final warn = find.byKey(const ValueKey('vpn-user-warn'));
      await open(_status());
      await t.scrollUntilVisible(warn, 200, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('يوزر VPN خاصّاً بنظامنا'), findsOneWidget);
      expect(find.textContaining('فقد ينقطع اتّصالك'), findsOneWidget);
      await open(_status(profile: {'saved': true, 'has_auth': true, 'user': 'agent.1'}));
      await t.scrollUntilVisible(warn, 200, scrollable: find.byType(Scrollable).first);
      expect(warn, findsOneWidget, reason: 'تحت الملفّ المحفوظ');
      await open(_status(company: {'label': 'ايرث لنك', 'healthy': true}));
      expect(warn, findsNothing, reason: 'نفق الشركة لا يستعمل يوزره');
      await open(_status(auto: {'label': 'VPN-ALL', 'user': '@s'}, main: {'label': 'main100'}));
      expect(warn, findsNothing, reason: 'تمرّ من رئيسيّتها');
      expect(t.takeException(), isNull);
      await simDrain(t);
    });

    testWidgets('سوبرنت بالقالب: «تُربط تلقائيّاً… بحسابك @m» + رفعٌ اختياريّ، و«فحص الاتصال» يستطلع حتى النتيجة', (t) async {
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _status(auto: {'label': 'سوبرنت الثالث (VPN-ALL)', 'user': '@m'}));
      server.reply('POST', '/api/v2/conn-vpn/test', 200, {'success': true, 'data': {'test_id': 'abc'}});
      server.reply('GET', '/api/v2/conn-vpn/test/abc', 200, {
        'success': true,
        'data': {'state': 'done', 'result': {'connected': true, 'message': 'اتّصل ✓ — وصل 3 من 4 من مشتركيك، وقُرئ جهاز 2', 'at_ms': DateTime.now().millisecondsSinceEpoch}},
      });
      await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
      await t.pumpAndSettle();
      expect(find.textContaining('متاحٌ ربطك عبر سوبرنت الثالث (VPN-ALL)'), findsOneWidget);
      expect(find.text('الفحص الآن من هاتفك وأنت على شبكتك فقط'), findsOneWidget, reason: 'بلا «الاتصال العكسي» لا فحص من الخادم');
      expect(find.textContaining('@m'), findsOneWidget);
      expect(find.text('ارفع ملفّك بيوزرك (اختياريّ)'), findsOneWidget);
      expect(find.textContaining('آخر جولة'), findsOneWidget);
      await t.tap(find.text('فحص الاتصال'));
      await t.pump();
      expect(find.text('يفحص… (قد يأخذ دقيقة)'), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
      expect(find.textContaining('وصل 3 من 4'), findsOneWidget);
      expect(server.calls('GET', '/api/v2/conn-vpn/test/abc'), hasLength(1));
      await simDrain(t);
    });

    testWidgets('صفحةٌ فرعيّة: «تمرّ من VPN صفحتك الرئيسيّة» باسمها، بلا «الاتصال العكسي» ولا «ربطك عبر…»، و«فحص الاتصال» يقول من أين مرّ', (t) async {
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _status(auto: {'label': 'سوبرنت الثالث (VPN-ALL)', 'user': '@s'}, main: {'label': 'main100'}));
      server.reply('POST', '/api/v2/conn-vpn/test', 200, {'success': true, 'data': {'test_id': 'm1'}});
      server.reply('GET', '/api/v2/conn-vpn/test/m1', 200, {
        'success': true,
        'data': {
          'state': 'done',
          'result': {'connected': true, 'via': 'main', 'message': 'اتّصل عبر VPN صفحتك الرئيسيّة «main100» ✓ — وصل 3 من 4 من مشتركيك، وقُرئ جهاز 2', 'at_ms': DateTime.now().millisecondsSinceEpoch},
        },
      });
      await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
      await t.pumpAndSettle();
      expect(find.textContaining('تمرّ من VPN صفحتك الرئيسيّة'), findsOneWidget);
      expect(find.textContaining('main100'), findsOneWidget);
      expect(find.textContaining('يمرّ من VPN صفحتك الرئيسيّة بلا ملفٍّ هنا'), findsOneWidget);
      expect(find.textContaining('متاحٌ ربطك عبر'), findsNothing, reason: 'ليست ربطاً تلقائيّاً بيوزرها');
      expect(find.text('الفحص الآن من هاتفك وأنت على شبكتك فقط'), findsNothing);
      expect(find.byType(Switch), findsNothing, reason: 'الفحص التلقائيّ يتبع الرئيسيّة — لا مفتاح هنا');
      expect(find.text('ارفع ملفّ VPN لهذه الصفحة (اختياريّ)'), findsOneWidget);
      await t.tap(find.text('فحص الاتصال'));
      await t.pump();
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
      expect(find.textContaining('اتّصل عبر VPN صفحتك الرئيسيّة'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('المدير الفرعيّ بحسابه (kin manager): «تمرّ من VPN مديرك الرئيسيّ» — مشتركوه وتنبيههم، وأجهزته تحتاج ملفّاً لها؛ بلا «الاتصال العكسي»', (t) async {
      server.reply('GET', '/api/v2/conn-vpn/status', 200,
          _status(auto: {'label': 'سوبرنت الثالث (VPN-ALL)', 'user': '@s'}, main: {'label': 'main100', 'kin': 'manager'}));
      await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
      await t.pumpAndSettle();
      expect(find.textContaining('تمرّ من VPN مديرك الرئيسيّ'), findsOneWidget);
      expect(find.textContaining('main100'), findsOneWidget);
      expect(find.textContaining('فحص مشتركي هذه الصفحة وتنبيههم يمرّ من VPN مديرك الرئيسيّ'), findsOneWidget);
      expect(find.textContaining('أجهزة هذه الصفحة تحتاج ملفّ VPN لها'), findsOneWidget);
      expect(find.textContaining('صفحتك الرئيسيّة'), findsNothing, reason: 'ليست صفحةً من حسابه');
      expect(find.textContaining('متاحٌ ربطك عبر'), findsNothing);
      expect(find.byType(Switch), findsNothing, reason: 'الفحص التلقائيّ يتبع «الاتصال العكسي» عند مديره');
      expect(find.text('ارفع ملفّ VPN لهذه الصفحة (اختياريّ)'), findsOneWidget);
      expect(find.text('فحص الاتصال'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('فورتي: زرّه بجانب رفع الملفّ ⇒ النموذج ⇒ الحفظ يرسل kind/host/port/username/password كما كُتبت ⇒ «فورتي محفوظ مشفّراً» بعنوانه', (t) async {
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _status());
      server.reply('PUT', '/api/v2/conn-vpn/profile', 200, {'success': true, 'message': 'حُفظ مشفّراً — جرّب «فحص الاتصال»', 'data': {'kind': 'forti'}});
      await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
      await t.pumpAndSettle();
      expect(find.text('ارفع ملفّ VPN (‎.ovpn)'), findsOneWidget);
      await t.tap(find.text('فورتي (FortiClient)'));
      await t.pumpAndSettle();
      expect(find.textContaining('اكتبها كما في FortiClient'), findsOneWidget);
      expect(find.text('ارفع ملفّ VPN (‎.ovpn)'), findsNothing, reason: 'النموذج مكان الأزرار');
      expect(find.textContaining('اترك كلمة المرور فارغة'), findsNothing, reason: 'أوّل حفظ: الباسورد مطلوب');
      SheetFooterBar save() => t.widget<SheetFooterBar>(find.byType(SheetFooterBar));
      expect(save().enabled, false);
      await t.enterText(find.widgetWithText(TextField, 'عنوان الخادم'), 'https://199.74.190.100:4433/remote/login');
      await t.enterText(find.widgetWithText(TextField, 'اليوزر'), 'agent.1');
      await t.pump();
      expect(save().enabled, false, reason: 'بلا باسورد');
      await t.enterText(find.widgetWithText(TextField, 'المنفذ'), '44a33');
      await t.enterText(find.widgetWithText(TextField, 'كلمة المرور'), ' p w ');
      await t.pump();
      expect(save().enabled, true);
      server.reply('GET', '/api/v2/conn-vpn/status', 200,
          _status(profile: {'saved': true, 'has_auth': true, 'user': 'agent.1', 'kind': 'forti', 'host': '199.74.190.100', 'port': 4433}));
      await t.ensureVisible(find.byType(SheetFooterBar));
      await t.tap(find.text('احفظ'));
      await t.pumpAndSettle();
      expect(server.bodies('PUT', '/api/v2/conn-vpn/profile').single,
          {'kind': 'forti', 'host': 'https://199.74.190.100:4433/remote/login', 'port': '4433', 'username': 'agent.1', 'password': ' p w '},
          reason: 'المنفذ أرقامٌ وحدها، والباسورد كما كُتب');
      expect(find.textContaining('حُفظ مشفّراً'), findsOneWidget);
      expect(find.text('فورتي محفوظ مشفّراً'), findsOneWidget);
      expect(find.textContaining('199.74.190.100:4433'), findsOneWidget);
      expect(find.textContaining('agent.1'), findsOneWidget);
      expect(find.text('أو بدلاً منه:'), findsOneWidget);
      expect(find.text('ملفّ OpenVPN'), findsOneWidget);
      expect(find.textContaining('WireGuard'), findsNothing, reason: 'خادمٌ أقدم بلا kinds ⇒ لا رابط WireGuard');
      expect(find.text('فحص الاتصال'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('فورتي المحفوظ: «تعديل» بعنوانه ويوزره والباسورد فارغٌ يبقى المحفوظ؛ خطأ الخادم يُقال والنموذج يبقى؛ الحذف باسمه', (t) async {
      server.reply('GET', '/api/v2/conn-vpn/status', 200,
          _status(profile: {'saved': true, 'has_auth': true, 'user': 'agent.1', 'kind': 'forti', 'host': 'vpn.co.iq', 'port': 10443, 'realm': 'sales'}));
      server.reply('PUT', '/api/v2/conn-vpn/profile', 400,
          {'success': false, 'code': 'UNREACHABLE', 'message': 'ما وصلنا خادم فورتي vpn.co.iq:10443 — تأكّد من العنوان والمنفذ'});
      await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
      await t.pumpAndSettle();
      expect(find.textContaining('vpn.co.iq:10443'), findsOneWidget);
      expect(find.text('ارفع ملفّ VPN (‎.ovpn)'), findsNothing);
      await t.tap(find.byTooltip('تعديل إعداد فورتي'));
      await t.pumpAndSettle();
      String text(String label) => t.widget<TextField>(find.widgetWithText(TextField, label)).controller!.text;
      expect((text('عنوان الخادم'), text('المنفذ'), text('اليوزر'), text('كلمة المرور')), ('vpn.co.iq/sales', '10443', 'agent.1', ''));
      expect(find.textContaining('اترك كلمة المرور فارغة لتبقى المحفوظة'), findsOneWidget);
      final bar = t.widget<SheetFooterBar>(find.byType(SheetFooterBar));
      expect(bar.enabled, true, reason: 'المحفوظ فورتي ⇒ الباسورد الفارغ يبقى المحفوظ');
      await t.ensureVisible(find.byType(SheetFooterBar));
      await t.tap(find.text('احفظ'));
      await t.pumpAndSettle();
      expect(server.bodies('PUT', '/api/v2/conn-vpn/profile').single,
          {'kind': 'forti', 'host': 'vpn.co.iq/sales', 'port': '10443', 'username': 'agent.1', 'password': ''});
      expect(find.textContaining('ما وصلنا خادم فورتي'), findsOneWidget);
      expect(find.textContaining('اكتبها كما في FortiClient'), findsOneWidget, reason: 'الخطأ لا يغلق النموذج');
      await t.tap(find.text('إلغاء'));
      await t.pumpAndSettle();
      expect(find.text('فورتي محفوظ مشفّراً'), findsOneWidget);
      await t.tap(find.byTooltip('حذف'));
      await t.pumpAndSettle();
      expect(find.text('حذف إعداد فورتي؟'), findsOneWidget);
      await t.tap(find.text('إلغاء').last);
      await t.pumpAndSettle();
      await simDrain(t);
    });

    testWidgets('ملفّ OpenVPN المحفوظ: كما كان (✎ واستبدال) + «أو بدلاً منه: فورتي» يفتح نموذجاً فارغاً', (t) async {
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _status(profile: {'saved': true, 'has_auth': true, 'user': 'u1', 'kind': 'ovpn'}));
      await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
      await t.pumpAndSettle();
      expect(find.textContaining('ملفّك محفوظ مشفّراً'), findsOneWidget);
      expect(find.byTooltip('استبدال'), findsOneWidget);
      expect(find.text('أو بدلاً منه:'), findsOneWidget);
      expect(find.text('ملفّ OpenVPN'), findsNothing, reason: 'المحفوظ OpenVPN');
      expect(find.textContaining('WireGuard'), findsNothing, reason: 'خادمٌ أقدم بلا kinds');
      await t.tap(find.text('فورتي (FortiClient)'));
      await t.pumpAndSettle();
      String text(String label) => t.widget<TextField>(find.widgetWithText(TextField, label)).controller!.text;
      expect((text('عنوان الخادم'), text('اليوزر')), ('', ''), reason: 'المحفوظ ليس فورتي ⇒ لا يُملأ بيوزر الملفّ');
      expect(t.widget<SheetFooterBar>(find.byType(SheetFooterBar)).enabled, false);
      await simDrain(t);
    });

    testWidgets('رفض الحفظ (المالك ١٠ ديسمبر: «خلّي السبب يبقى ظاهر»): السبب أحمر فوق «احفظ» ويبقى بعد زوال الإشعارات، ويزول بحفظٍ ناجح', (t) async {
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _status());
      server.reply('PUT', '/api/v2/conn-vpn/profile', 400,
          {'success': false, 'code': 'UNREACHABLE', 'message': 'ما وصلنا خادم فورتي 199.74.190.100:443 — تأكّد من العنوان والمنفذ (وقد تحجب شركتك الاتّصال من خارج العراق)'});
      await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
      await t.pumpAndSettle();
      await t.tap(find.text('فورتي (FortiClient)'));
      await t.pumpAndSettle();
      await t.enterText(find.widgetWithText(TextField, 'عنوان الخادم'), '199.74.190.100');
      await t.enterText(find.widgetWithText(TextField, 'المنفذ'), '443');
      await t.enterText(find.widgetWithText(TextField, 'اليوزر'), 'a10@zz');
      await t.enterText(find.widgetWithText(TextField, 'كلمة المرور'), '1');
      await t.pump();
      expect(find.byKey(const ValueKey('vpn-save-error')), findsNothing);
      await t.ensureVisible(find.byType(SheetFooterBar));
      await t.tap(find.text('احفظ'));
      await t.pumpAndSettle();
      final box = find.byKey(const ValueKey('vpn-save-error'));
      expect(box, findsOneWidget);
      expect(find.descendant(of: box, matching: find.textContaining('199.74.190.100:443')), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing, reason: 'السبب بمكانه — لا إشعارٌ يختفي');
      await t.pump(const Duration(seconds: 8));
      await t.pumpAndSettle();
      expect(box, findsOneWidget, reason: 'يبقى حتى المحاولة التالية');
      // تعديل الحقل لا يُسقطه (مرجعٌ وهو يصحّح المنفذ)؛ والمحاولة التالية الناجحة تُغلق النموذج والسبب معه
      await t.enterText(find.widgetWithText(TextField, 'المنفذ'), '4433');
      await t.pump();
      expect(box, findsOneWidget);
      server.reply('PUT', '/api/v2/conn-vpn/profile', 200, {'success': true, 'message': 'حُفظ مشفّراً — جرّب «فحص الاتصال»', 'data': {'kind': 'forti'}});
      server.reply('GET', '/api/v2/conn-vpn/status', 200,
          _status(profile: {'saved': true, 'has_auth': true, 'user': 'a10@zz', 'kind': 'forti', 'host': '199.74.190.100', 'port': 4433}));
      await t.ensureVisible(find.byType(SheetFooterBar));
      await t.tap(find.text('احفظ'));
      await t.pumpAndSettle();
      expect(box, findsNothing);
      expect(find.text('فورتي محفوظ مشفّراً'), findsOneWidget);
      expect(server.bodies('PUT', '/api/v2/conn-vpn/profile').last['port'], '4433');
      await simDrain(t);
    });

    testWidgets('بعد حفظ VPN جديد: نتيجة الفحص القديمة لا تُعرض (تخصّ الطريق القديم)، ورفض الفحص «انتظر دقيقة…» يبقى مكان النتيجة', (t) async {
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _status(auto: {'label': 'سوبرنت الثالث (VPN-ALL)', 'user': '@poox'}, lastTest: {
        'connected': false, 'message': 'لم يتّصل حسابك على سوبرنت الثالث (VPN-ALL) (جُرّب @poox ثمّ poox) — ارفع ملفّك بيوزرك', 'at_ms': 1,
      }));
      server.reply('PUT', '/api/v2/conn-vpn/profile', 200, {'success': true, 'message': 'حُفظ مشفّراً — جرّب «فحص الاتصال»', 'data': {'kind': 'forti'}});
      await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
      await t.pumpAndSettle();
      expect(find.textContaining('لم يتّصل حسابك'), findsOneWidget, reason: 'قبل الحفظ تُعرض آخر نتيجة كما كانت');
      await t.tap(find.text('فورتي (FortiClient)'));
      await t.pumpAndSettle();
      await t.enterText(find.widgetWithText(TextField, 'عنوان الخادم'), '199.74.190.100');
      await t.enterText(find.widgetWithText(TextField, 'المنفذ'), '4433');
      await t.enterText(find.widgetWithText(TextField, 'اليوزر'), 'a10@zz');
      await t.enterText(find.widgetWithText(TextField, 'كلمة المرور'), '1');
      await t.pump();
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _status(
          profile: {'saved': true, 'has_auth': true, 'user': 'a10@zz', 'kind': 'forti', 'host': '199.74.190.100', 'port': 4433},
          lastTest: {'connected': false, 'message': 'لم يتّصل حسابك على سوبرنت الثالث (VPN-ALL) (جُرّب @poox ثمّ poox) — ارفع ملفّك بيوزرك', 'at_ms': 1}));
      await t.ensureVisible(find.byType(SheetFooterBar));
      await t.tap(find.text('احفظ'));
      await t.pumpAndSettle();
      expect(find.text('فورتي محفوظ مشفّراً'), findsOneWidget);
      expect(find.textContaining('لم يتّصل حسابك'), findsNothing, reason: 'نتيجة الطريق القديم لا تُنسب لفورتي');
      // الفحص يُرفض (دقيقة بين فحصين): السبب يبقى مكان النتيجة بعد زوال أيّ إشعار
      server.reply('POST', '/api/v2/conn-vpn/test', 429, {'success': false, 'message': 'انتظر دقيقة بين فحصٍ وآخر'});
      await t.ensureVisible(find.text('فحص الاتصال'));
      await t.tap(find.text('فحص الاتصال'));
      await t.pumpAndSettle();
      final err = find.byKey(const ValueKey('vpn-test-error'));
      expect(err, findsOneWidget);
      expect(find.descendant(of: err, matching: find.text('انتظر دقيقة بين فحصٍ وآخر')), findsOneWidget);
      await t.pump(const Duration(seconds: 8));
      await t.pumpAndSettle();
      expect(err, findsOneWidget);
      expect(find.textContaining('لم يتّصل حسابك'), findsNothing);
      // فحصٌ ناجح بعدها ⇒ نتيجته مكان السبب
      server.reply('POST', '/api/v2/conn-vpn/test', 200, {'success': true, 'data': {'test_id': 'f1'}});
      server.reply('GET', '/api/v2/conn-vpn/test/f1', 200, {
        'success': true,
        'data': {'state': 'done', 'result': {'connected': true, 'message': 'اتّصل ✓ — وصل 3 من 4 من مشتركيك، وقُرئ جهاز 2', 'at_ms': 2}},
      });
      await t.tap(find.text('فحص الاتصال'));
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
      expect(err, findsNothing);
      expect(find.textContaining('اتّصل ✓'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('رفض حفظ ملفّ OpenVPN كذلك: السبب أحمر فوق «احفظ» ويبقى، و«إلغاء» يُسقطه', (t) async {
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _status());
      server.reply('POST', '/api/v2/conn-vpn/analyze', 200,
          {'success': true, 'data': {'ok': true, 'errors': [], 'servers': 1, 'needs_auth': false, 'embedded_auth': true, 'needs_key_password': false}});
      server.reply('PUT', '/api/v2/conn-vpn/profile', 400, {'success': false, 'message': 'الملفّ مرفوض: شهادة الخادم منتهية (2024-01-01)'});
      // اختيار الملفّ من النظام: منتقٍ وهميّ يعيد ملفّاً صغيراً (لا نافذة نظام في الاختبار)
      final before = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = _FakePicker();
      addTearDown(() => FileSelectorPlatform.instance = before);
      await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
      await t.pumpAndSettle();
      await t.tap(find.text('ارفع ملفّ VPN (‎.ovpn)'));
      await t.pumpAndSettle();
      expect(find.textContaining('الملفّ سليم'), findsOneWidget);
      await t.ensureVisible(find.byType(SheetFooterBar));
      await t.tap(find.text('احفظ'));
      await t.pumpAndSettle();
      final box = find.byKey(const ValueKey('vpn-save-error'));
      expect(box, findsOneWidget);
      expect(find.descendant(of: box, matching: find.textContaining('شهادة الخادم منتهية')), findsOneWidget);
      await t.pump(const Duration(seconds: 8));
      await t.pumpAndSettle();
      expect(box, findsOneWidget);
      await t.tap(find.text('إلغاء'));
      await t.pumpAndSettle();
      expect(box, findsNothing);
      await simDrain(t);
    });

    testWidgets('WireGuard: زرٌّ ثالث حين يقبله الخادم ⇒ نموذج اللصق ⇒ الرفض أحمرُ يبقى ⇒ الحفظ يرسل kind:wg والنصّ كما لُصق ⇒ «WireGuard محفوظ مشفّراً»', (t) async {
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _status(kinds: _kinds));
      server.reply('PUT', '/api/v2/conn-vpn/profile', 400, {
        'success': false, 'code': 'BAD_WG', 'message': 'إعداد WireGuard مرفوض: المفتاح العامّ للخادم (PublicKey) بقسم [Peer] مفقودٌ أو غير صالح',
      });
      await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
      await t.pumpAndSettle();
      expect(find.text('فورتي (FortiClient)'), findsOneWidget);
      await t.tap(find.text('WireGuard'));
      await t.pumpAndSettle();
      expect(find.textContaining('الصق نصّ ملفّ الإعداد'), findsOneWidget);
      expect(find.textContaining('المفتاح نفسه لا يعمل من جهازين معاً'), findsOneWidget);
      expect(find.textContaining('المحفوظ لا يُعرض'), findsNothing, reason: 'لا محفوظ بعد');
      expect(find.text('فورتي (FortiClient)'), findsNothing, reason: 'النموذج مكان الأزرار');
      SheetFooterBar save() => t.widget<SheetFooterBar>(find.byType(SheetFooterBar));
      expect(save().enabled, false, reason: 'الحقل فارغ');
      await t.enterText(find.byKey(const ValueKey('wg-conf')), _wgConf);
      await t.pump();
      expect(save().enabled, true);
      await t.ensureVisible(find.byType(SheetFooterBar));
      await t.tap(find.text('احفظ'));
      await t.pumpAndSettle();
      expect(server.bodies('PUT', '/api/v2/conn-vpn/profile').single, {'kind': 'wg', 'conf': _wgConf}, reason: 'النصّ كما لُصق — الخادم يتحقّق وينظّف');
      final box = find.byKey(const ValueKey('vpn-save-error'));
      expect(find.descendant(of: box, matching: find.textContaining('PublicKey')), findsOneWidget);
      await t.pump(const Duration(seconds: 8));
      await t.pumpAndSettle();
      expect(box, findsOneWidget, reason: 'يبقى حتى المحاولة التالية');
      expect(find.textContaining('الصق نصّ ملفّ الإعداد'), findsOneWidget, reason: 'الرفض لا يغلق النموذج');
      server.reply('PUT', '/api/v2/conn-vpn/profile', 200, {
        'success': true, 'message': 'حُفظ مشفّراً — جرّب «فحص الاتصال»', 'data': {'kind': 'wg', 'host': 'vpn.hawaizen.iq', 'port': 51820, 'address': '10.66.66.2/32'},
      });
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _status(kinds: _kinds, profile: _wgProfile));
      await t.ensureVisible(find.byType(SheetFooterBar));
      await t.tap(find.text('احفظ'));
      await t.pumpAndSettle();
      expect(box, findsNothing);
      expect(find.text('WireGuard محفوظ مشفّراً'), findsOneWidget);
      expect(find.textContaining('vpn.hawaizen.iq:51820'), findsOneWidget);
      expect(find.text('أو بدلاً منه:'), findsOneWidget);
      expect(find.text('ملفّ OpenVPN'), findsOneWidget);
      expect(find.text('فورتي (FortiClient)'), findsOneWidget);
      expect(find.text('WireGuard'), findsNothing, reason: 'المحفوظ WireGuard ⇒ لا رابط له');
      expect(find.text('فحص الاتصال'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('خادمٌ أقدم بلا kinds: لا WireGuard زرّاً ولا رابطاً — الشاشة كما كانت', (t) async {
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _status());
      await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
      await t.pumpAndSettle();
      expect(find.text('فورتي (FortiClient)'), findsOneWidget);
      expect(find.textContaining('WireGuard'), findsNothing);
      await simDrain(t);
    });

    testWidgets('ملفّ OpenVPN المحفوظ وخادمٌ يقبل WireGuard: «أو بدلاً منه: فورتي · WireGuard» — رابط WireGuard يفتح نموذجه', (t) async {
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _status(kinds: _kinds, profile: {'saved': true, 'has_auth': true, 'user': 'u1', 'kind': 'ovpn'}));
      await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
      await t.pumpAndSettle();
      expect(find.text('ملفّ OpenVPN'), findsNothing);
      await t.tap(find.text('WireGuard'));
      await t.pumpAndSettle();
      expect(find.textContaining('الصق نصّ ملفّ الإعداد'), findsOneWidget);
      expect(find.textContaining('المحفوظ لا يُعرض'), findsNothing, reason: 'المحفوظ ليس WireGuard');
      expect(find.textContaining('ملفّك محفوظ مشفّراً'), findsNothing, reason: 'النموذج مكان سطر المحفوظ');
      await t.tap(find.text('إلغاء'));
      await t.pumpAndSettle();
      expect(find.textContaining('ملفّك محفوظ مشفّراً'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('WireGuard المحفوظ: «استبدال» يفتح النموذج فارغاً (المفتاح الخاصّ لا يُعرض) و«إلغاء» يرجع؛ الحذف باسمه', (t) async {
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _status(kinds: _kinds, profile: _wgProfile));
      await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
      await t.pumpAndSettle();
      expect(find.text('WireGuard محفوظ مشفّراً'), findsOneWidget);
      expect(find.textContaining('ارفع ملفّ VPN'), findsNothing);
      await t.tap(find.byTooltip('استبدال إعداد WireGuard'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(find.byKey(const ValueKey('wg-conf'))).controller!.text, '');
      expect(find.textContaining('المحفوظ لا يُعرض لأنّ فيه المفتاح الخاصّ'), findsOneWidget);
      expect(t.widget<SheetFooterBar>(find.byType(SheetFooterBar)).enabled, false);
      await t.tap(find.text('إلغاء'));
      await t.pumpAndSettle();
      expect(find.text('WireGuard محفوظ مشفّراً'), findsOneWidget);
      await t.tap(find.byTooltip('حذف'));
      await t.pumpAndSettle();
      expect(find.text('حذف إعداد WireGuard؟'), findsOneWidget);
      await t.tap(find.text('إلغاء').last);
      await t.pumpAndSettle();
      expect(server.calls('DELETE', '/api/v2/conn-vpn/profile'), isEmpty);
      await simDrain(t);
    });

    testWidgets('ملفّ WireGuard من «ارفع ملفّ VPN»: الخادم يعرفه ⇒ نموذج WireGuard بنصّه لا «الملفّ مرفوض»', (t) async {
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _status(kinds: _kinds));
      server.reply('POST', '/api/v2/conn-vpn/analyze', 200, {
        'success': true,
        'data': {'ok': false, 'errors': ['هذا ملفّ WireGuard لا OpenVPN — اضغط «WireGuard» وارفعه هناك'], 'servers': 0,
          'needs_auth': false, 'embedded_auth': false, 'needs_key_password': false, 'kind': 'wg'},
      });
      final before = FileSelectorPlatform.instance;
      FileSelectorPlatform.instance = _FakePicker(name: 'wg0.conf', text: _wgConf);
      addTearDown(() => FileSelectorPlatform.instance = before);
      await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
      await t.pumpAndSettle();
      await t.tap(find.textContaining('ارفع ملفّ VPN'));
      await t.pumpAndSettle();
      expect(server.bodies('POST', '/api/v2/conn-vpn/analyze').single['ovpn'], _wgConf);
      expect(find.textContaining('الملفّ مرفوض'), findsNothing);
      expect(t.widget<TextField>(find.byKey(const ValueKey('wg-conf'))).controller!.text, _wgConf);
      expect(t.widget<SheetFooterBar>(find.byType(SheetFooterBar)).enabled, true);
      await simDrain(t);
    });

    testWidgets('«اختر ملفّ .conf» داخل النموذج يملأ الحقل بنصّه؛ ملفٌّ أكبر من حدّ الخادم ⇒ السبب أحمر والحقل كما هو', (t) async {
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _status(kinds: _kinds));
      final before = FileSelectorPlatform.instance;
      final picker = _FakePicker(name: 'wg0.conf', text: _wgConf);
      FileSelectorPlatform.instance = picker;
      addTearDown(() => FileSelectorPlatform.instance = before);
      await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
      await t.pumpAndSettle();
      await t.tap(find.text('WireGuard'));
      await t.pumpAndSettle();
      await t.tap(find.textContaining('اختر ملفّ'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(find.byKey(const ValueKey('wg-conf'))).controller!.text, _wgConf);
      expect(server.calls('POST', '/api/v2/conn-vpn/analyze'), isEmpty, reason: 'لا تحليل هنا — الحفظ يتحقّق');
      picker.text = 'x' * (9 * 1024);
      await t.tap(find.textContaining('اختر ملفّ'));
      await t.pumpAndSettle();
      expect(find.descendant(of: find.byKey(const ValueKey('vpn-save-error')), matching: find.textContaining('أكبر من المعقول لإعداد WireGuard')),
          findsOneWidget);
      expect(t.widget<TextField>(find.byKey(const ValueKey('wg-conf'))).controller!.text, _wgConf, reason: 'الكبير لا يحلّ محلّ ما في الحقل');
      await simDrain(t);
    });

    // ٣٢٠ بخطٍّ مكبّر (١٫٣) فاتحاً وداكناً: النموذج مفتوحاً وسطر المحفوظ بعنوانٍ ويوزرٍ طويلين — فيضٌ (RenderFlex) يُسقط الاختبار
    Widget big(BuildContext c) =>
        MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(1.3)), child: const ConnVpnScreen());
    // ١٠ ديسمبر (المالك: «ابحث وين تنقص الشاشات وصلحها»): لا نصّ مقصوصاً بـ«…» ولا سطرٌ زائد يُخفى
    void noCut(WidgetTester t) {
      for (final e in find.byType(RichText).evaluate()) {
        final ro = e.renderObject;
        if (ro is RenderParagraph) expect(ro.didExceedMaxLines, false, reason: 'مقصوص: «${ro.text.toPlainText()}»');
      }
    }
    for (final dark in [false, true]) {
      testWidgets('فورتي @320 ×1.3 ${dark ? 'داكن' : 'فاتح'}: النموذج بلا فيض', (t) async {
        server.reply('GET', '/api/v2/conn-vpn/status', 200, _status());
        await pumpSim(t, SimVariant(320, dark: dark), home: big);
        await t.pumpAndSettle();
        await t.tap(find.text('فورتي (FortiClient)'));
        await t.pumpAndSettle();
        await t.enterText(find.widgetWithText(TextField, 'عنوان الخادم'), 'vpn.horizon-company-iraq-north.net');
        await t.pump();
        expect(find.textContaining('اكتبها كما في FortiClient'), findsOneWidget);
        expect(t.takeException(), isNull);
        await simDrain(t);
      });
      testWidgets('فورتي @320 ×1.3 ${dark ? 'داكن' : 'فاتح'}: سطر المحفوظ بلا فيض', (t) async {
        server.reply('GET', '/api/v2/conn-vpn/status', 200, _status(profile: {
          'saved': true, 'has_auth': true, 'user': 'agent.horizon.north.office', 'kind': 'forti', 'host': 'vpn.horizon-company-iraq-north.net', 'port': 10443,
        }));
        await pumpSim(t, SimVariant(320, dark: dark), home: big);
        await t.pumpAndSettle();
        expect(find.text('فورتي محفوظ مشفّراً'), findsOneWidget);
        expect(find.byTooltip('تعديل إعداد فورتي'), findsOneWidget);
        noCut(t);
        expect(t.takeException(), isNull);
        await simDrain(t);
      });
      testWidgets('ملفّ OpenVPN المحفوظ @320 ×1.3 ${dark ? 'داكن' : 'فاتح'}: «ملفّك محفوظ مشفّراً» واليوزر كاملين — لا «ملفّك محفو…»', (t) async {
        server.reply('GET', '/api/v2/conn-vpn/status', 200,
            _status(kinds: _kinds, profile: {'saved': true, 'has_auth': true, 'user': 'agent.horizon.north.office', 'kind': 'ovpn'}));
        await pumpSim(t, SimVariant(320, dark: dark), home: big);
        await t.pumpAndSettle();
        expect(find.text('ملفّك محفوظ مشفّراً'), findsOneWidget);
        expect(find.byTooltip('استبدال'), findsOneWidget);
        expect(find.byTooltip('تعديل اليوزر وكلمة المرور'), findsOneWidget);
        noCut(t);
        expect(t.takeException(), isNull);
        await simDrain(t);
      });
      testWidgets('WireGuard @320 ×1.3 ${dark ? 'داكن' : 'فاتح'}: الأزرار الثلاثة بلا فيض', (t) async {
        server.reply('GET', '/api/v2/conn-vpn/status', 200, _status(kinds: _kinds));
        await pumpSim(t, SimVariant(320, dark: dark), home: big);
        await t.pumpAndSettle();
        expect(find.text('WireGuard'), findsOneWidget);
        expect(t.takeException(), isNull);
        await simDrain(t);
      });
      testWidgets('WireGuard @320 ×1.3 ${dark ? 'داكن' : 'فاتح'}: المحفوظ بنقطةٍ طويلة و«أو بدلاً منه» ثمّ «استبدال» بنصّه — بلا فيض', (t) async {
        server.reply('GET', '/api/v2/conn-vpn/status', 200, _status(kinds: _kinds, profile: {
          'saved': true, 'kind': 'wg', 'host': 'vpn.horizon-company-iraq-north.net', 'port': 51820, 'address': '10.66.66.2/32',
        }));
        await pumpSim(t, SimVariant(320, dark: dark), home: big);
        await t.pumpAndSettle();
        expect(find.text('WireGuard محفوظ مشفّراً'), findsOneWidget);
        expect(find.text('أو بدلاً منه:'), findsOneWidget);
        noCut(t);
        expect(t.takeException(), isNull);
        await t.tap(find.byTooltip('استبدال إعداد WireGuard'));
        await t.pumpAndSettle();
        await t.enterText(find.byKey(const ValueKey('wg-conf')), _wgConf);
        await t.pump();
        expect(find.textContaining('المحفوظ لا يُعرض'), findsOneWidget);
        expect(t.takeException(), isNull);
        await simDrain(t);
      });
    }

    testWidgets('نفق الشركة: «مربوطة» بلا رفع؛ الاتصال العكسي يُرسل enabled', (t) async {
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _status(company: {'label': 'ايرث لنك', 'healthy': true}));
      server.reply('PUT', '/api/v2/conn-vpn/reverse', 200, {'success': true, 'message': 'فُعّل الاتصال العكسي'});
      await pumpSim(t, _v, home: (_) => const ConnVpnScreen());
      await t.pumpAndSettle();
      expect(find.textContaining('شركتك (ايرث لنك) متاحة'), findsOneWidget);
      expect(find.textContaining('ارفع ملفّ'), findsNothing);
      expect(find.text('الفحص الآن من هاتفك وأنت على شبكتك فقط'), findsOneWidget);
      server.reply('GET', '/api/v2/conn-vpn/status', 200, _status(company: {'label': 'ايرث لنك', 'healthy': true}, reverse: true));
      await t.tap(find.byType(Switch));
      await t.pumpAndSettle();
      expect(server.bodies('PUT', '/api/v2/conn-vpn/reverse').single['enabled'], true);
      expect(find.text('النظام يفحص شبكتك عبر الـVPN وأنت بعيد'), findsOneWidget, reason: 'فعّله ⇒ يفحص الخادم');
      await simDrain(t);
    });
  });
}


/// منتقي ملفّاتٍ وهميّ: «ارفع ملفّ VPN» يعيد ملفّ OpenVPN صغيراً (أو ما يُعطى: ملفّ WireGuard).
class _FakePicker extends FileSelectorPlatform {
  _FakePicker({this.name = 'client.ovpn', this.text = 'client\nremote vpn.co.iq 1194\n'});
  final String name;
  String text;

  @override
  Future<XFile?> openFile({List<XTypeGroup>? acceptedTypeGroups, String? initialDirectory, String? confirmButtonText}) async =>
      XFile.fromData(Uint8List.fromList(utf8.encode(text)), name: name);
}
