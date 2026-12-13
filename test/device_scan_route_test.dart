import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_identity.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/bulk_scan_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/device_vitals.dart';

import 'sim_el/sim_harness.dart';

/// «اكتشاف الأجهزة» — طريقة الاتّصال (١٣ ديسمبر — المالك: «المايكروتيك يجب ان يضاف api وبالبحث يظهر هم api ميمسوسا snmp جهاز
/// ubnt ssh وهكذا حسب الاجهزه الي متوفره يمنا لازم تفهم كيف تضاف الاجهزه تلقائي»): كلّ جهازٍ يُضاف بطريق قراءة لوحته لا بأوّل منفذٍ
/// فُتح؛ الطريق شارةٌ في صفّه تنبّه حين لم يُجب منفذه، وتُغيَّر قبل الإضافة؛ والعلامة تُعرف بلا دخول (منفذ Winbox، الترويسة، صفحة
/// الويب) — على الشاشة الحقيقيّة وطلب الإضافة الحقيقيّ.
ScanResult _r(String ip, int port, {String? banner}) {
  final g = NetworkDevicesApi.guessDeviceFromPort(port, banner: banner);
  return ScanResult(
    ip: ip,
    openPort: port,
    responseMs: 4,
    guessBrand: g.brand,
    guessProtocol: g.protocol,
    guessApiPort: g.apiPort,
    brandSure: g.sure,
  );
}

class _RealHttp extends HttpOverrides {}

NetworkDevice _device(String brand, String protocol) => NetworkDevice(
      id: 1,
      adminId: '1',
      name: 'd',
      type: 'other',
      brand: brand,
      ip: '10.0.0.1',
      port: 80,
      apiPort: NetworkDeviceLabels.portForBrandProtocol(brand, protocol),
      protocol: protocol,
      hasCredentials: true,
      lastStatus: 'online',
      createdAt: DateTime(2026, 12, 13),
    );

void main() {
  group('طريق كلّ علامة', () {
    test('كما تقرأ اللوحات: مايكروتك API ولو فُتح غيره، يوبيكويتي SSH، ميموسا وروجي والأولتات SNMP، سيسكو SSH/Telnet', () {
      for (final p in [8728, 8291, 22, 23, 443, 80]) {
        expect(NetworkDeviceLabels.autoRoute('mikrotik', openPort: p), (protocol: 'api', port: 8728), reason: '$p');
        expect(NetworkDeviceLabels.autoRoute('ubnt', openPort: p), (protocol: 'ssh', port: 22), reason: '$p');
      }
      for (final b in ['mimosa', 'ruijie', 'vsol', 'bdcom', 'hsgq', 'cdata']) {
        expect(NetworkDeviceLabels.autoRoute(b, openPort: 443), (protocol: 'snmp', port: 161), reason: b);
      }
      expect(NetworkDeviceLabels.autoRoute('cisco', openPort: 22), (protocol: 'ssh', port: 22));
      expect(NetworkDeviceLabels.autoRoute('cisco', openPort: 23), (protocol: 'telnet', port: 23));
      expect(NetworkDeviceLabels.autoRoute('cisco', openPort: 80), (protocol: 'ssh', port: 22));
      expect(NetworkDeviceLabels.autoRoute('other', openPort: 22), (protocol: 'ssh', port: 22));
      expect(NetworkDeviceLabels.autoRoute('other', openPort: 23), (protocol: 'telnet', port: 23));
      expect(NetworkDeviceLabels.autoRoute('other', openPort: 443), (protocol: 'api', port: 443));
      expect(NetworkDeviceLabels.autoRoute('other', openPort: 80), (protocol: 'api', port: 80));
    });

    test('طرق كلّ علامة أوّلها التلقائيّ، وكلّها تقبلها لوحتها (لا «اختر SNMP» بعد الإضافة)', () {
      for (final b in NetworkDeviceLabels.brands.keys) {
        final list = NetworkDeviceLabels.protocolsFor(b);
        expect(list.first, NetworkDeviceLabels.autoRoute(b).protocol, reason: b);
        for (final p in list) {
          final why = DeviceVitals.skipReason(_device(b, p));
          expect(why == null || !why.startsWith('اختر'), isTrue, reason: '$b/$p ⇒ $why');
        }
      }
      expect(NetworkDeviceLabels.protocolsFor('mikrotik'), isNot(contains('telnet')), reason: 'Telnet وحده لا يُقرأ');
      expect(['api', 'ssh', 'snmp', 'telnet'].map(NetworkDeviceLabels.protocolShort), ['API', 'SSH', 'SNMP', 'Telnet']);
    });
  });

  group('الفحص', () {
    test('Winbox (8291) منفذ مايكروتك؛ 161 خارج المسح (SNMP منفذ UDP)', () {
      const ports = NetworkDevicesApi.scanPorts;
      expect(ports.take(2), [8728, 8291]);
      expect(ports, isNot(contains(161)));
      final w = NetworkDevicesApi.guessDeviceFromPort(8291);
      expect((w.brand, w.protocol, w.apiPort, w.sure), ('mikrotik', 'api', 8728, true));
    });

    test('ترويسة RouterOS على 22 ⇒ مايكروتك بالـAPI لا SSH؛ dropbear لا يحسم', () {
      final m = NetworkDevicesApi.guessDeviceFromPort(22, banner: 'SSH-2.0-ROSSSH');
      expect((m.brand, m.protocol, m.apiPort, m.sure), ('mikrotik', 'api', 8728, true));
      final d = NetworkDevicesApi.guessDeviceFromPort(22, banner: 'SSH-2.0-dropbear_2019.78');
      expect((d.brand, d.protocol, d.sure), ('ubnt', 'ssh', false));
      final h = NetworkDevicesApi.guessDeviceFromPort(443);
      expect((h.brand, h.protocol, h.apiPort, h.sure), ('mimosa', 'snmp', 161, false));
      final c = NetworkDevicesApi.guessDeviceFromPort(23, banner: 'User Access Verification\r\nUsername: ');
      expect((c.brand, c.protocol, c.apiPort, c.sure), ('cisco', 'telnet', 23, true));
    });
  });

  group('صفحة الويب', () {
    WebPage page(String body, {int status = 200, Map<String, String> headers = const {}}) =>
        WebPage(status: status, headers: headers, body: body);

    test('airOS من صفحاتٍ حقيقيّة (‏4.0.4 مُلتقطة ٨ ديسمبر): التحويل لفحص الكوكي، وكوكي AIROS_، ومجلّد البرمجيّة', () {
      expect(WebFingerprint.brandOf([page('', status: 302, headers: {'location': '/nocookies.html', 'server': 'lighttpd/1.4.28'})]), 'ubnt');
      expect(WebFingerprint.brandOf([page('', status: 302, headers: {'location': '/cookiechecker?uri=/'})]), 'ubnt');
      expect(WebFingerprint.brandOf([page('<html>', headers: {'set-cookie': 'AIROS_SESSIONID=8014; Path=/; Version=1'})]), 'ubnt');
      expect(
          WebFingerprint.brandOf([
            page('<title>Login</title>\n<link rel="shortcut icon" href="XS5.ar2313.v4.0.4.5074.150724.1344/favicon.ico" >')
          ]),
          'ubnt');
      expect(WebFingerprint.brandOf([page('<link href="WA.ar934x.v8.7.11.46972.220614.0420/x.css">')]), 'ubnt');
    });

    test('العلامات الصريحة لكلّ صانع', () {
      expect(WebFingerprint.brandOf([page('<title>RouterOS router configuration page</title>')]), 'mikrotik');
      expect(WebFingerprint.brandOf([page('<a href="/webfig/">Webfig</a>')]), 'mikrotik');
      expect(WebFingerprint.brandOf([page('<title>Mimosa B5c</title>')]), 'mimosa');
      expect(WebFingerprint.brandOf([page('', status: 401, headers: {'www-authenticate': 'Basic realm="level_15_access"'})]), 'cisco');
      expect(WebFingerprint.brandOf([page('', status: 401, headers: {'server': 'cisco-IOS'})]), 'cisco');
      expect(WebFingerprint.brandOf([page('<title>Reyee</title>')]), 'ruijie');
      expect(WebFingerprint.brandOf([page('<title>EdgeSwitch 24</title>')]), 'ubnt');
      expect(WebFingerprint.brandOf([page('<div>V-SOL OLT</div>')]), 'vsol');
      expect(WebFingerprint.brandOf([page('<title>BDCOM P3600</title>')]), 'bdcom');
      expect(WebFingerprint.brandOf([page('<img alt="HSGQ">')]), 'hsgq');
      expect(WebFingerprint.brandOf([page('<p>C-Data EPON</p>')]), 'cdata');
    });

    test('صفحةٌ لا تقول صانعها أو تذكر صانعَين ⇒ لا تخمين', () {
      expect(WebFingerprint.brandOf([page('<title>Welcome to nginx!</title>')]), isNull);
      expect(WebFingerprint.brandOf([page('<title>TP-LINK</title>')]), isNull);
      expect(WebFingerprint.brandOf([page('<title>HG8245H</title>')]), isNull);
      expect(WebFingerprint.brandOf([page('<p>MikroTik</p><p>Mimosa</p>')]), isNull);
      expect(WebFingerprint.brandOf(const []), isNull);
    });

    test('يجرّب 80 ثمّ 443 (أو 443 أوّلاً إن فُتح في الفحص)، وأوّل صفحةٍ تقول صانعها تكفي', () async {
      final asked = <int>[];
      DeviceIdentityProbe.debugWeb = (ip, port) async {
        asked.add(port);
        return port == 443 ? [page('<title>Mimosa</title>')] : [page('<title>Login</title>')];
      };
      addTearDown(() => DeviceIdentityProbe.debugWeb = null);
      final a = await DeviceIdentityProbe.web('10.0.0.5');
      expect((a?.brand, a?.source), ('mimosa', DeviceIdentitySource.web));
      expect(asked, [80, 443]);
      asked.clear();
      await DeviceIdentityProbe.web('10.0.0.5', openPort: 443);
      expect(asked, [443]);
      DeviceIdentityProbe.debugWeb = (ip, port) async => throw const SocketException('refused');
      expect(await DeviceIdentityProbe.web('10.0.0.5'), isNull);
    });

    test('خادمٌ حقيقيّ: يتبع التحويل داخل الجهاز (كـairOS) ويقرأ الترويسات والصفحة — ولا يتبع تحويلاً لعنوانٍ آخر', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        final res = req.response;
        switch (req.uri.path) {
          case '/':
            res.statusCode = 302;
            res.headers.set('location', '/cookiechecker?uri=/');
          case '/cookiechecker':
            res.statusCode = 302;
            res.headers.set('set-cookie', 'AIROS_SESSIONID=1; Path=/');
            res.headers.set('location', '/login.cgi?uri=/');
          case '/login.cgi':
            res.headers.contentType = ContentType.html;
            res.write('<title>Login</title><link href="XM.ar7240.v6.1.7.32555.180523.1754/login.css">${'x' * 100000}');
          case '/away':
            res.statusCode = 302;
            res.headers.set('location', 'http://10.255.255.1/');
        }
        await res.close();
      });
      // flutter_test يبدّل HttpClient بوهميٍّ يردّ 400 — هنا الشبكة الحقيقيّة إلى خادمٍ محلّيّ
      final pages = await HttpOverrides.runWithHttpOverrides(
          () => DeviceIdentityProbe.webPages('127.0.0.1', server.port, const Duration(seconds: 3)), _RealHttp());
      expect(pages.map((p) => p.status), [302, 302, 200]);
      expect(pages[1].headers['set-cookie'], contains('AIROS_SESSIONID'));
      expect(pages.last.body.length, lessThanOrEqualTo(64 * 1024), reason: 'أوّل ٦٤ ك.ب وحدها');
      expect(WebFingerprint.brandOf(pages), 'ubnt');

      // تحويلٌ لعنوانٍ آخر: يقف عنده ولا يتّصل بغير الجهاز
      final away = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => away.close(force: true));
      away.listen((req) async {
        req.response.statusCode = 302;
        req.response.headers.set('location', 'http://10.255.255.1/');
        await req.response.close();
      });
      final sw = Stopwatch()..start();
      final one = await HttpOverrides.runWithHttpOverrides(
          () => DeviceIdentityProbe.webPages('127.0.0.1', away.port, const Duration(seconds: 3)), _RealHttp());
      expect(one.map((p) => p.status), [302]);
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });

  group('الشاشة', () {
    late SimServer server;
    setUpAll(simSetUpAll);
    final results = [
      _r('10.0.0.2', 8728), // مايكروتك والـAPI مفتوح
      _r('10.0.0.3', 8291), // مايكروتك أُغلق فيه الـAPI (Winbox وحده)
      _r('10.0.0.4', 22, banner: 'SSH-2.0-dropbear_2019.78'), // يوبيكويتي تخميناً — يؤكّده الاكتشاف
      _r('10.0.0.5', 443), // صفحته تقول «Mimosa»
      _r('10.0.0.6', 80), // صفحته airOS ولم يُفتح SSH
      _r('10.0.0.7', 23, banner: 'User Access Verification\r\nUsername: '), // سيسكو بتلنت
      _r('10.0.0.8', 80), // لا يُعرف صانعه
      _r('10.0.0.9', 443), // ٤٤٣ ولا شيء يؤكّد ⇒ «Mimosa؟»
    ];

    DeviceIdentity? quick(String ip) => switch (ip) {
          '10.0.0.4' => DeviceIdentity.fromReported(
              reported: 'PowerBeam M5 400', model: 'PowerBeam M5 400', brand: 'ubnt', source: DeviceIdentitySource.discovery),
          '10.0.0.5' => const DeviceIdentity(brand: 'mimosa', source: DeviceIdentitySource.web),
          '10.0.0.6' => const DeviceIdentity(brand: 'ubnt', source: DeviceIdentitySource.web),
          _ => null,
        };

    setUp(() async {
      server = await simSetUp();
      server.reply('GET', '/api/v2/admin/devices/regions', 200, {'success': true, 'data': []});
      server.on('POST', '/api/v2/admin/devices/bulk-create', (req) {
        final list = ((req.data as Map)['devices'] as List).cast<Map>();
        return SimReply(200, {
          'success': true,
          'created': [for (var i = 0; i < list.length; i++) {...list[i], 'id': 900 + i}],
          'count': list.length,
        });
      });
      NetworkDevicesApi.debugScan = (ips) async => results;
      DeviceIdentityProbe.debugQuick = (ip, brand) async => quick(ip);
      DeviceIdentityProbe.debugLogin = (t) async => null;
    });
    tearDown(() {
      NetworkDevicesApi.debugScan = null;
      DeviceIdentityProbe.debugQuick = null;
      DeviceIdentityProbe.debugLogin = null;
    });

    Future<void> open(WidgetTester t, double w, {double scale = 1.0, bool dark = false}) async {
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpSim(t, SimVariant(w, dark: dark), home: (_) => const BulkScanScreen());
      await t.tap(find.byKey(const ValueKey('bulk-scan-start')));
      await t.pumpAndSettle();
    }

    String chip(WidgetTester t, String ip) {
      final f = find.descendant(of: find.byKey(ValueKey('bulk-scan-route-$ip')), matching: find.byType(Text));
      return t.widgetList<Text>(f).map((x) => x.data).join();
    }

    Future<void> show(WidgetTester t, String ip) async {
      final list = find.descendant(of: find.byKey(const ValueKey('bulk-scan-results')), matching: find.byType(Scrollable)).first;
      // أعلى القائمة أوّلاً (الصفّ قد يكون فوق ما ظهر) ثمّ نزولاً حتى يُبنى
      await t.drag(list, const Offset(0, 4000));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.byKey(ValueKey('bulk-scan-row-$ip')), 120, scrollable: list);
      await t.pump();
    }

    Future<Map<String, Map<String, dynamic>>> addAll(WidgetTester t) async {
      await t.tap(find.byKey(const ValueKey('bulk-scan-select-all')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('bulk-scan-add')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      final btn = find.descendant(of: find.byKey(const ValueKey('bulk-add-confirm')), matching: find.byType(InkWell));
      await t.ensureVisible(btn);
      await t.tap(btn);
      await t.pumpAndSettle();
      final body = server.bodies('POST', '/api/v2/admin/devices/bulk-create').single;
      return {for (final d in (body['devices'] as List).cast<Map>()) d['ip'] as String: Map<String, dynamic>.from(d)};
    }

    testWidgets('كلّ صفٍّ يقول طريقه، وينبّه حين لم يُجب منفذه — وطلب الإضافة بالطريق نفسه', (t) async {
      await open(t, 390);
      final want = {
        '10.0.0.2': ('API', false),
        '10.0.0.3': ('API', true),
        '10.0.0.4': ('SSH', false),
        '10.0.0.5': ('SNMP', false),
        '10.0.0.6': ('SSH', true),
        '10.0.0.7': ('Telnet', false),
        '10.0.0.8': ('API 80', false),
        '10.0.0.9': ('SNMP', false),
      };
      for (final e in want.entries) {
        await show(t, e.key);
        expect(chip(t, e.key), e.value.$1, reason: e.key);
        expect(find.byKey(ValueKey('bulk-scan-route-closed-${e.key}')), e.value.$2 ? findsOneWidget : findsNothing, reason: e.key);
      }
      await show(t, '10.0.0.3');
      expect(find.text('منفذ API مغلق — فعّل خدمة api بالجهاز'), findsOneWidget);
      await show(t, '10.0.0.6');
      expect(find.text('منفذ SSH لم يُجب'), findsOneWidget);
      await show(t, '10.0.0.9');
      expect(find.textContaining('Mimosa؟'), findsOneWidget, reason: 'تخمين المنفذ وحده يظهر بـ«؟»');
      await show(t, '10.0.0.5');
      expect(find.textContaining('Mimosa؟'), findsOneWidget, reason: 'التي قالت صفحتها «Mimosa» بلا «؟»');

      final sent = await addAll(t);
      Object? f(String ip, String k) => sent[ip]![k];
      expect([for (final ip in want.keys) (f(ip, 'brand'), f(ip, 'protocol'), f(ip, 'api_port'))], [
        ('mikrotik', 'api', 8728),
        ('mikrotik', 'api', 8728),
        ('ubnt', 'ssh', 22),
        ('mimosa', 'snmp', 161),
        ('ubnt', 'ssh', 22),
        ('cisco', 'telnet', 23),
        ('other', 'api', 80),
        ('mimosa', 'snmp', 161),
      ]);
      expect(f('10.0.0.3', 'port'), 8291, reason: 'المنفذ الذي أجاب يبقى لفحص «متّصل»');
    });

    testWidgets('النقر على الطريق يغيّر النوع والطريق قبل الإضافة، و«كما عرفه الفحص» يعيده', (t) async {
      await open(t, 390);
      Future<void> sheet(String ip) async {
        await show(t, ip);
        await t.tap(find.byKey(ValueKey('bulk-scan-route-$ip')));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('bulk-scan-route-sheet')), findsOneWidget);
      }

      Future<void> pick(String key) async {
        final f = find.byKey(ValueKey(key));
        await t.ensureVisible(f);
        await t.tap(f);
        await t.pumpAndSettle();
      }

      Future<void> save() async {
        final btn = find.descendant(of: find.byKey(const ValueKey('bulk-scan-route-save')), matching: find.byType(InkWell));
        await t.ensureVisible(btn);
        await t.tap(btn);
        await t.pumpAndSettle();
      }

      // مجهولٌ ⇒ روجي: الطريق SNMP وحده
      await sheet('10.0.0.8');
      await pick('bulk-scan-route-brand-ruijie');
      expect(find.byKey(const ValueKey('bulk-scan-route-proto-snmp')), findsOneWidget);
      expect(find.byKey(const ValueKey('bulk-scan-route-proto-api')), findsNothing);
      await save();
      expect(chip(t, '10.0.0.8'), 'SNMP');
      // مايكروتك ⇒ SSH بيده
      await sheet('10.0.0.2');
      await pick('bulk-scan-route-proto-ssh');
      await save();
      expect(chip(t, '10.0.0.2'), 'SSH');
      // «كما عرفه الفحص» على الأوّل
      await sheet('10.0.0.8');
      await pick('bulk-scan-route-auto');
      expect(chip(t, '10.0.0.8'), 'API 80');
      await sheet('10.0.0.8');
      await pick('bulk-scan-route-brand-vsol');
      await save();

      final sent = await addAll(t);
      expect((sent['10.0.0.2']!['brand'], sent['10.0.0.2']!['protocol'], sent['10.0.0.2']!['api_port']), ('mikrotik', 'ssh', 22));
      expect((sent['10.0.0.8']!['brand'], sent['10.0.0.8']!['protocol'], sent['10.0.0.8']!['api_port']), ('vsol', 'snmp', 161));
    });

    for (final dark in [false, true]) {
      testWidgets('الشارة والتنبيه بلا فيضانٍ ولا قصّ من ٣٢٠ إلى ٤٨٠ بخطّ ١٫٢${dark ? ' — داكن' : ''}', (t) async {
        for (final w in [320.0, 390.0, 480.0]) {
          await open(t, w, scale: 1.2, dark: dark);
          for (final ip in ['10.0.0.3', '10.0.0.6', '10.0.0.8']) {
            await show(t, ip);
            expect(t.takeException(), isNull, reason: '$w $ip');
            final chipBox = t.getRect(find.byKey(ValueKey('bulk-scan-route-$ip')));
            final row = t.getRect(find.byKey(ValueKey('bulk-scan-row-$ip')));
            expect(chipBox.left >= row.left && chipBox.right <= row.right, isTrue, reason: '$w $ip');
          }
          await show(t, '10.0.0.3');
          final warn = t.renderObject<RenderParagraph>(find.descendant(
              of: find.byKey(const ValueKey('bulk-scan-route-closed-10.0.0.3')), matching: find.byType(RichText)));
          expect(warn.didExceedMaxLines, isFalse, reason: '$w');
        }
      });
    }
  });
}
