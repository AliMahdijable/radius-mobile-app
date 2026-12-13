import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_identity.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/screens/network_devices/bulk_scan_screen.dart';

import 'sim_el/sim_harness.dart';

/// «اكتشاف الأجهزة» — اسم الجهاز من الجهاز (١٣ ديسمبر ٢٠٢٦، المالك: «قسم اضافة الاجهزه بالسكان نحتاج نرتبه اكثر… اريد يجلب اسم
/// الجهاز تلقائي او اختياري بحيث التلقائي ياخذ اسم الجهاز device name»): على الشاشة الحقيقيّة وطلب الإضافة الحقيقيّ — الاسم من
/// الجهاز بلا دخول، وبالدخول لما لم يُرسله، واسم المصنع برقمه، والبادئة، واليدويّ، وبيانات دخولٍ لكلّ صانع، والتوقّف عن كلمة سرٍّ
/// مرفوضة، وتصفية الصانع، وبلا فيضانٍ من ٣٢٠ إلى ٤٨٠ بخطّ ١٫٢ فاتحاً وداكناً.
ScanResult _r(String ip, String brand, String protocol, int port) =>
    ScanResult(ip: ip, openPort: port, responseMs: 4, guessBrand: brand, guessProtocol: protocol, guessApiPort: port);

final _five = [
  _r('10.0.0.2', 'mikrotik', 'api', 8728), // يجيب SNMP: «Sector(1)»
  _r('10.0.0.3', 'mikrotik', 'api', 8728), // صامت ⇒ يُقرأ بالدخول «Tower-B»
  _r('10.0.0.4', 'ubnt', 'ssh', 22), // اكتشاف: اسم المصنع «PowerBeam M5 400»
  _r('10.0.0.5', 'ubnt', 'ssh', 22), // صامت ⇒ بالدخول «Nano West»
  _r('10.0.0.6', 'other', 'api', 80), // SNMP: أولت VSOL «OLT-Main» (صانعٌ يُصحَّح وطريقه SNMP)
];

DeviceIdentity _quick(String ip) => switch (ip) {
      '10.0.0.2' => DeviceIdentity.fromReported(
          reported: 'Sector(1)', model: 'RB912UAG-5HPnD', brand: 'mikrotik', viaSnmp: true, source: DeviceIdentitySource.snmp),
      '10.0.0.4' => DeviceIdentity.fromReported(
          reported: 'PowerBeam M5 400', model: 'PowerBeam M5 400', brand: 'ubnt', mac: '02:00:00:00:00:a1',
          source: DeviceIdentitySource.discovery),
      '10.0.0.6' => DeviceIdentity.fromReported(
          reported: 'OLT-Main', model: 'V1600D', brand: 'vsol', viaSnmp: true, source: DeviceIdentitySource.snmp),
      _ => const DeviceIdentity(source: DeviceIdentitySource.snmp),
    };

void main() {
  late SimServer server;
  final logins = <LoginTarget>[];
  late Future<DeviceIdentity?> Function(LoginTarget t) login;
  setUpAll(simSetUpAll);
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
    logins.clear();
    NetworkDevicesApi.debugScan = (ips) async => _five;
    DeviceIdentityProbe.debugQuick = (ip, brand) async {
      final id = _quick(ip);
      return id.reported == null && id.model == null ? null : id;
    };
    login = (t) async => switch (t.ip) {
          '10.0.0.3' => DeviceIdentity.fromReported(
              reported: 'Tower-B', model: 'RB912UAG-5HPnD', brand: 'mikrotik', source: DeviceIdentitySource.login),
          '10.0.0.5' => DeviceIdentity.fromReported(
              reported: 'Nano West', model: 'NanoStation M5', brand: 'ubnt', source: DeviceIdentitySource.login),
          _ => null,
        };
    DeviceIdentityProbe.debugLogin = (t) {
      logins.add(t);
      return login(t);
    };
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
  }

  Future<void> scan(WidgetTester t) async {
    await t.tap(find.byKey(const ValueKey('bulk-scan-start')));
    await t.pumpAndSettle();
  }

  Future<void> openSheet(WidgetTester t) async {
    await t.tap(find.byKey(const ValueKey('bulk-scan-add')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Future<void> confirm(WidgetTester t) async {
    final btn = find.descendant(of: find.byKey(const ValueKey('bulk-add-confirm')), matching: find.byType(InkWell));
    await t.ensureVisible(btn);
    await t.tap(btn);
    await t.pumpAndSettle();
  }

  Future<void> type(WidgetTester t, String key, String text) async {
    final f = find.byKey(ValueKey(key));
    await t.ensureVisible(f);
    await t.enterText(f, text);
    await t.pump();
  }

  Map<String, Map<String, dynamic>> sent() {
    final body = server.bodies('POST', '/api/v2/admin/devices/bulk-create').single;
    return {
      for (final d in (body['devices'] as List).cast<Map>()) d['ip'] as String: Map<String, dynamic>.from(d),
    };
  }

  testWidgets('«من الجهاز»: الاسم بلا دخول، وبالدخول لما لم يُرسله، واسم المصنع برقمه — وبيانات كلّ صانعٍ لأجهزته', (t) async {
    await open(t, 390);
    await scan(t);
    // الأسماء التي أرسلتها الأجهزة في صفوفها، والطراز تحتها؛ وجهاز المصنع يبقى بعنوانه.
    expect(find.byKey(const ValueKey('bulk-scan-name-10.0.0.2')), findsOneWidget);
    expect(find.text('Sector(1)'), findsOneWidget);
    expect(find.text('OLT-Main'), findsOneWidget);
    expect(find.text('Mikrotik RB912UAG-5HPnD'), findsOneWidget);
    expect(find.byKey(const ValueKey('bulk-scan-name-10.0.0.4')), findsNothing, reason: 'اسم المصنع ليس اسماً');
    expect(find.text('10.0.0.4'), findsOneWidget);
    // الصانع الذي حسمه الجهاز (أولت VSOL بدل «آخر») في شرائح التصفية.
    expect(find.byKey(const ValueKey('bulk-scan-filter-vsol')), findsOneWidget);
    expect(find.byKey(const ValueKey('bulk-scan-filter-other')), findsNothing);

    await t.tap(find.byKey(const ValueKey('bulk-scan-select-all')));
    await t.pump();
    await openSheet(t);
    // النافذة تقول ما سيحدث بأرقامه.
    final note = find.byKey(const ValueKey('bulk-add-names-note'));
    expect(find.descendant(of: note, matching: find.textContaining('2 من 5 أرسلت أسماءها')), findsOneWidget);
    expect(find.descendant(of: note, matching: find.textContaining('باسم المصنع وحده')), findsOneWidget);
    expect(find.descendant(of: note, matching: find.textContaining('جهازين بلا اسمٍ بعد')), findsOneWidget);
    // بيانات لكلّ صانعٍ حاضر: مايكروتك، يوبيكويتي، SNMP (الأولت) — ولا «أخرى».
    expect(find.byKey(const ValueKey('bulk-add-group-mikrotik')), findsOneWidget);
    expect(find.byKey(const ValueKey('bulk-add-group-ubnt')), findsOneWidget);
    expect(find.byKey(const ValueKey('bulk-add-group-snmp')), findsOneWidget);
    expect(find.byKey(const ValueKey('bulk-add-group-other')), findsNothing);
    await type(t, 'bulk-add-user-mikrotik', 'admin');
    await type(t, 'bulk-add-pass-mikrotik', 'mt-pass');
    await type(t, 'bulk-add-user-ubnt', 'ubnt');
    await type(t, 'bulk-add-pass-ubnt', 'ub-pass');
    await confirm(t);

    // الدخول للصامتين وحدهما، كلٌّ ببيانات صانعه وطريقه.
    expect(logins.map((l) => (l.ip, l.brand, l.protocol, l.port, l.user, l.pass)).toSet(), {
      ('10.0.0.3', 'mikrotik', 'api', 8728, 'admin', 'mt-pass'),
      ('10.0.0.5', 'ubnt', 'ssh', 22, 'ubnt', 'ub-pass'),
    });
    final d = sent();
    expect({for (final e in d.entries) e.key: e.value['name']}, {
      '10.0.0.2': 'Sector(1)',
      '10.0.0.3': 'Tower-B',
      '10.0.0.4': 'PowerBeam M5 400 4',
      '10.0.0.5': 'Nano West',
      '10.0.0.6': 'OLT-Main',
    });
    // الطراز والماك كما قالهما الجهاز.
    expect(d['10.0.0.3']!['model'], 'RB912UAG-5HPnD');
    expect(d['10.0.0.4']!['mac'], '02:00:00:00:00:a1');
    // الأولت: صانعه وطريقه SNMP بالـcommunity — لا API على ٨٠ ولا كلمة سرّ مايكروتك.
    expect((d['10.0.0.6']!['brand'], d['10.0.0.6']!['protocol'], d['10.0.0.6']!['api_port']), ('vsol', 'snmp', 161));
    expect(d['10.0.0.6']!['credentials'], {'community': 'public', 'version': 'v2c'});
    expect(d['10.0.0.2']!['credentials'], {'user': 'admin', 'pass': 'mt-pass'});
    expect(d['10.0.0.4']!['credentials'], {'user': 'ubnt', 'pass': 'ub-pass'});
    expect(d['10.0.0.2']!['protocol'], 'api', reason: 'مايكروتك يبقى بطريق الفحص');
    expect(find.textContaining('4 بأسمائها من الأجهزة'), findsOneWidget);
    expect(find.textContaining('أُضيف 5 أجهزة'), findsOneWidget);
    await simDrain(t);
  });

  testWidgets('«بادئة + رقم» لا دخول فيها — والاسم اليدويّ يتقدّم ويحدّد جهازه', (t) async {
    await open(t, 390);
    await scan(t);
    await t.tap(find.byKey(const ValueKey('bulk-scan-rename-10.0.0.3')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('bulk-scan-rename-field')), '  سكتر الجسر  ');
    await t.tap(find.byKey(const ValueKey('bulk-scan-rename-save')));
    await t.pumpAndSettle();
    expect(find.text('سكتر الجسر'), findsOneWidget);
    expect(find.text('محدَّد: 1'), findsOneWidget, reason: 'اسمٌ كُتب لجهاز = نيّة إضافته');

    await t.tap(find.byKey(const ValueKey('bulk-scan-select-all')));
    await t.pump();
    await openSheet(t);
    await t.tap(find.text('بادئة + رقم'));
    await t.pump();
    await type(t, 'bulk-add-prefix', 'برج');
    expect(find.textContaining('مثل «برج 12»'), findsOneWidget);
    await type(t, 'bulk-add-user-mikrotik', 'admin');
    await confirm(t);
    expect(logins, isEmpty, reason: '«بادئة + رقم» لا تقرأ أسماء');
    expect({for (final e in sent().entries) e.key: e.value['name']}, {
      '10.0.0.2': 'برج 2',
      '10.0.0.3': 'سكتر الجسر',
      '10.0.0.4': 'برج 4',
      '10.0.0.5': 'برج 5',
      '10.0.0.6': 'برج 6',
    });
    await simDrain(t);
  });

  testWidgets('كلمة سرٍّ مرفوضة: تُجرَّب على جهازين فقط ثمّ يتوقّف الصانع، وأجهزته بالبادئة، والرسالة تقول ذلك', (t) async {
    NetworkDevicesApi.debugScan = (ips) async => [for (var i = 11; i <= 18; i++) _r('10.0.0.$i', 'mikrotik', 'api', 8728)];
    login = (t) async => throw const DeviceAuthException();
    await open(t, 390);
    await scan(t);
    await t.tap(find.byKey(const ValueKey('bulk-scan-select-all')));
    await t.pump();
    await openSheet(t);
    await type(t, 'bulk-add-user-mikrotik', 'admin');
    await type(t, 'bulk-add-pass-mikrotik', 'wrong');
    await confirm(t);
    expect(logins, hasLength(2), reason: 'لا تُرسل كلمة سرٍّ خاطئة لكلّ أجهزة الوكيل');
    expect(sent().values.map((d) => d['name']).toSet(), {for (var i = 11; i <= 18; i++) 'جهاز $i'});
    expect(find.textContaining('لم تُقبل بيانات دخول Mikrotik'), findsOneWidget);
    await simDrain(t);
  });

  testWidgets('رفضٌ ثمّ قبول: البيانات صحيحة لأغلب الأجهزة ⇒ يكمل الباقي', (t) async {
    NetworkDevicesApi.debugScan = (ips) async => [for (var i = 11; i <= 16; i++) _r('10.0.0.$i', 'mikrotik', 'api', 8728)];
    login = (t) async => t.ip == '10.0.0.11'
        ? throw const DeviceAuthException()
        : DeviceIdentity.fromReported(reported: 'S${t.ip.split('.').last}', source: DeviceIdentitySource.login);
    await open(t, 390);
    await scan(t);
    await t.tap(find.byKey(const ValueKey('bulk-scan-select-all')));
    await t.pump();
    await openSheet(t);
    await type(t, 'bulk-add-user-mikrotik', 'admin');
    await confirm(t);
    expect(logins, hasLength(6));
    expect(sent()['10.0.0.11']!['name'], 'جهاز 11');
    expect(sent()['10.0.0.16']!['name'], 'S16');
    expect(find.textContaining('لم تُقبل'), findsNothing);
    await simDrain(t);
  });

  testWidgets('شريحة الصانع تصفّي، و«تحديد الكل» يحدّد الظاهر وحده', (t) async {
    await open(t, 390);
    await scan(t);
    await t.tap(find.byKey(const ValueKey('bulk-scan-filter-ubnt')));
    await t.pump();
    expect(find.byKey(const ValueKey('bulk-scan-row-10.0.0.2')), findsNothing);
    expect(find.byKey(const ValueKey('bulk-scan-row-10.0.0.4')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('bulk-scan-select-all')));
    await t.pump();
    expect(find.text('محدَّد: 2'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('bulk-scan-filter-all')));
    await t.pump();
    expect(find.byKey(const ValueKey('bulk-scan-row-10.0.0.2')), findsOneWidget);
    expect(find.text('محدَّد: 2'), findsOneWidget, reason: 'التصفية لا تمسح التحديد');
    await simDrain(t);
  });

  // ── لا فيضان ولا قصّ: أطول اسمٍ وطراز، والنافذة ──
  for (final w in [320.0, 360.0, 390.0, 480.0]) {
    for (final scale in [1.0, 1.2]) {
      for (final dark in [false, true]) {
        testWidgets('بلا فيضان ${w.toInt()} × $scale ${dark ? 'داكن' : 'فاتح'} — الصفوف والنافذة', (t) async {
          final long = DeviceIdentity.fromReported(
              reported: 'سكتر الحيّ الصناعيّ الشماليّ — البرج الرئيسيّ رقم 12 للطرف الغربيّ',
              model: 'RB921GS-5HPacD-19S',
              brand: 'mikrotik',
              source: DeviceIdentitySource.snmp);
          DeviceIdentityProbe.debugQuick = (ip, b) async => ip == '10.0.0.3' ? null : (ip == '10.0.0.2' ? long : _quick(ip));
          NetworkDevicesApi.debugScan = (ips) async => [
                ..._five,
                const ScanResult(
                    ip: '172.16.255.254', openPort: 65535, responseMs: 1999, guessBrand: 'other', guessProtocol: 'api', guessApiPort: 65535),
              ];
          await open(t, w, scale: scale, dark: dark);
          await scan(t);
          expect(t.takeException(), isNull);
          // العنوان رقمٌ لا يُقصّ: كلّ نصّ عنوانٍ ظاهرٌ كاملاً.
          final list = find.descendant(of: find.byKey(const ValueKey('bulk-scan-results')), matching: find.byType(Scrollable));
          for (final ip in ['10.0.0.2', '10.0.0.4', '172.16.255.254']) {
            await t.scrollUntilVisible(find.text(ip), 80, scrollable: list);
            await t.pump();
            expect(t.takeException(), isNull);
            final p = t.renderObject<RenderParagraph>(find.text(ip).first);
            expect(p.didExceedMaxLines, isFalse, reason: ip);
            expect(p.size.width, greaterThanOrEqualTo(p.getMaxIntrinsicWidth(double.infinity) - 0.5), reason: '$ip كاملاً');
          }
          await t.tap(find.byKey(const ValueKey('bulk-scan-select-all')));
          await t.pump();
          await openSheet(t);
          expect(t.takeException(), isNull);
          await t.tap(find.text('بادئة + رقم'));
          await t.pump();
          expect(t.takeException(), isNull);
          await t.tap(find.text('من الجهاز'));
          await t.pump();
          await t.ensureVisible(find.byKey(const ValueKey('bulk-add-community')));
          await t.pump();
          expect(t.takeException(), isNull);
          await simDrain(t);
        });
      }
    }
  }
}
