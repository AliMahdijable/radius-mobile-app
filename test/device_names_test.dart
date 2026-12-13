import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/device_identity.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/device_names_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/network_devices_screen.dart';
import 'package:rad_mysvcs/services/ai_assistant_state.dart';
import 'package:rad_mysvcs/services/device_alerts_service.dart';

import 'sim_el/sim_harness.dart';
import 'support/ai_status_overlay.dart';
import 'support/devices_demo_data.dart';
import 'visual_perm/visual_perm_harness.dart';

/// «تحديث الأسماء من الأجهزة» (١٣ ديسمبر ٢٠٢٦ — المالك: «اي سوي زر يحدّث أسماء الأجهزة القديمة»): يُقرأ اسم كلّ جهازٍ ببياناته
/// المحفوظة كلوحته؛ المحدَّد افتراضاً الأسماء التي وضعها البرنامج («جهاز 12»)؛ ما سمّاه الوكيل واسم المصنع لا يُحدَّدان إلّا بيده؛
/// المفصول لا يُسأل؛ الحفظ الاسم وحده في صفٍّ كامل بلا بيانات الدخول؛ و«المزيد» يفتحها للمدير ويقفلها لغيره.
class _NoLocalNotifications extends FlutterLocalNotificationsPlatform {}

NetworkDevice _dev(int id, String name, String brand, String ip,
        {String? protocol = 'api', int? apiPort, int port = 80, bool creds = true, String status = 'online', String? model}) =>
    NetworkDevice.fromJson({
      'id': id,
      'admin_id': '2',
      'name': name,
      'type': brand == 'ubnt' ? 'link' : 'router',
      'brand': brand,
      'model': model,
      'ip': ip,
      'port': port,
      'api_port': apiPort,
      'protocol': protocol,
      'region_id': 3,
      'location': 'سطح البرج',
      'notes': 'ملاحظة',
      'mac': null,
      'has_credentials': creds ? 1 : 0,
      'last_status': status,
      'created_at': '2026-12-01T00:00:00Z',
    });

DeviceIdentity _login(String? name, {String? model}) =>
    DeviceIdentity.fromReported(reported: name, model: model, source: DeviceIdentitySource.login);

void main() {
  group('isGeneratedName — ما وضعه البرنامج لا صاحبه', () {
    test('البادئة + الرقم الأخير من العنوان، والفارغ، واسم المصنع', () {
      bool g(String n, String ip, {String? model}) => DeviceNamesScreen.isGeneratedName(n, ip, model: model);
      expect(g('جهاز 12', '10.0.0.12'), isTrue);
      expect(g('Mikrotik 12', '10.0.0.12'), isTrue);
      expect(g('سكتر 12', '10.0.0.12'), isTrue, reason: 'بادئةٌ اختارها في الفحص القديم');
      expect(g('', '10.0.0.12'), isTrue);
      expect(g('MikroTik', '10.0.0.12'), isTrue);
      expect(g('PowerBeam M5 400', '10.0.0.4', model: 'PowerBeam M5 400'), isTrue);
      expect(g('جهاز 13', '10.0.0.12'), isFalse, reason: 'رقمٌ لا يطابق العنوان = اسمٌ كتبه هو');
      expect(g('سكتر بهاء 4', '10.0.0.21'), isFalse);
      expect(g('Sector(1)', '10.0.0.2'), isFalse);
    });
  });

  group('الشاشة', () {
    late List<LoginTarget> logins;
    late List<String> quick;
    late List<(int, Map<String, dynamic>)> puts;
    late Set<int> failPut;
    setUpAll(simSetUpAll);
    setUp(() async {
      await simSetUp();
      logins = [];
      quick = [];
      puts = [];
      failPut = {};
      NetworkDevicesApi.invalidateCredentialsCache();
      DeviceIdentityProbe.debugLogin = (t) async {
        logins.add(t);
        return switch (t.ip) {
          '10.0.0.2' => _login('Sector(1)', model: 'BaseBox 5'),
          '10.0.0.3' => _login('Sector-B'),
          '10.0.0.4' => _login('PowerBeam M5 400', model: 'PowerBeam M5 400'),
          '10.0.0.5' => throw const DeviceAuthException(),
          '10.0.0.7' => _login('OLT-Main'),
          _ => null,
        };
      };
      DeviceIdentityProbe.debugQuick = (ip, brand) async {
        quick.add(ip);
        return ip == '10.0.0.8' ? DeviceIdentity.fromReported(reported: 'Tower-8', source: DeviceIdentitySource.discovery) : null;
      };
      DeviceNamesScreen.debugUpdate = (id, body) async {
        if (failPut.contains(id)) throw Exception('500');
        puts.add((id, body));
        return NetworkDevice.fromJson({...body, 'id': id, 'admin_id': '2', 'created_at': '2026-12-01T00:00:00Z'});
      };
    });
    tearDown(() {
      DeviceIdentityProbe.debugLogin = null;
      DeviceIdentityProbe.debugQuick = null;
      DeviceNamesScreen.debugUpdate = null;
      NetworkDevicesApi.invalidateCredentialsCache();
    });

    List<NetworkDevice> fleet() {
      final ds = [
        _dev(1, 'جهاز 2', 'mikrotik', '10.0.0.2', apiPort: 8728), // ⇒ Sector(1) — محدَّد
        _dev(2, 'سكتر بهاء', 'mikrotik', '10.0.0.3', protocol: 'ssh', port: 22), // ⇒ Sector-B — مقترح غير محدَّد (سمّاه هو)
        _dev(3, 'جهاز 4', 'ubnt', '10.0.0.4', protocol: 'ssh', port: 2222), // ⇒ اسم المصنع — غير محدَّد
        _dev(4, 'جهاز 5', 'ubnt', '10.0.0.5', apiPort: 22), // ⇒ مرفوض
        _dev(5, 'جهاز 6', 'mikrotik', '10.0.0.6', status: 'offline'), // ⇒ لا يُسأل
        _dev(6, 'OLT-Main', 'vsol', '10.0.0.7', protocol: 'snmp', apiPort: 161), // ⇒ الاسم نفسه
        _dev(7, 'جهاز 8', 'mikrotik', '10.0.0.8', creds: false), // ⇒ بلا دخول: Tower-8 — محدَّد
      ];
      final creds = <int, Map<String, dynamic>>{
        1: {'user': 'admin', 'pass': 'mt'},
        2: {'user': 'admin', 'pass': 'mt2'},
        3: {'user': 'ubnt', 'pass': 'ub'},
        4: {'user': 'ubnt', 'pass': 'bad'},
        5: {'user': 'admin', 'pass': 'x'},
        6: {'community': 'secret-c', 'version': 'v2c'},
      };
      for (final e in creds.entries) {
        NetworkDevicesApi.debugSeedCredentials(e.key, e.value, DateTime.now());
      }
      return ds;
    }

    Future<void> open(WidgetTester t, {double w = 390, double scale = 1.0, bool dark = false}) async {
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      final ds = fleet();
      // من صفحةٍ تحتها كقسم الأجهزة: الرجوع بعد الحفظ يترك إشعاره عليها.
      await pumpSim(t, SimVariant(w, dark: dark),
          home: (_) => Scaffold(
                body: Builder(
                  builder: (ctx) => Center(
                    child: TextButton(
                      onPressed: () => Navigator.of(ctx).push(MaterialPageRoute<bool>(builder: (_) => DeviceNamesScreen(devices: ds))),
                      child: const Text('الأجهزة'),
                    ),
                  ),
                ),
              ));
      await t.tap(find.text('الأجهزة'));
      await t.pumpAndSettle();
    }

    String state(WidgetTester t, int id) => t.widget<Text>(find.byKey(ValueKey('device-names-state-$id'))).data!;

    Future<void> showRow(WidgetTester t, int id) async {
      await t.scrollUntilVisible(find.byKey(ValueKey('device-names-row-$id')), 80,
          scrollable: find.descendant(of: find.byKey(const ValueKey('device-names-list')), matching: find.byType(Scrollable)));
      await t.pump();
    }

    testWidgets('يُقرأ كلٌّ ببياناته المحفوظة وطريق لوحته — والمفصول لا يُسأل', (t) async {
      await open(t);
      expect({for (final l in logins) l.ip: (l.brand, l.protocol, l.port, l.user, l.pass, l.community)}, {
        '10.0.0.2': ('mikrotik', 'api', 8728, 'admin', 'mt', null),
        '10.0.0.3': ('mikrotik', 'ssh', 22, 'admin', 'mt2', null),
        '10.0.0.4': ('ubnt', 'ssh', 2222, 'ubnt', 'ub', null),
        '10.0.0.5': ('ubnt', 'ssh', 22, 'ubnt', 'bad', null),
        '10.0.0.7': ('vsol', 'snmp', 161, null, null, 'secret-c'),
      });
      expect(quick, isNot(contains('10.0.0.6')), reason: 'المفصول لا يُسأل');
      expect(quick, contains('10.0.0.8'), reason: 'بلا بيانات ⇒ بلا دخول');
      expect(quick, isNot(contains('10.0.0.2')), reason: 'أعطى اسمه بالدخول ⇒ لا سؤال آخر');
      expect(find.text('قُرئت 7 أجهزة'), findsOneWidget);
      expect(state(t, 1), 'من الجهاز: Sector(1)');
      expect(state(t, 3), 'من الجهاز: PowerBeam M5 400 4 (اسم المصنع)');
      await showRow(t, 4);
      expect(state(t, 4), 'بيانات الدخول المحفوظة مرفوضة');
      await showRow(t, 6);
      expect(state(t, 5), 'مفصول — لم يُسأل');
      expect(state(t, 6), 'اسمه في الجهاز هو نفسه');
      await showRow(t, 7);
      expect(state(t, 7), 'من الجهاز: Tower-8');
      expect(find.text('محدَّد: 2'), findsOneWidget, reason: 'جهاز 2 وجهاز 8 وحدهما: اسمان من البرنامج والجهاز يحمل اسماً حقيقيّاً');
      await simDrain(t);
    });

    testWidgets('«حدّث 2» ⇒ الاسم وحده في صفٍّ كامل بلا بيانات الدخول، ثمّ الرجوع بتغيير', (t) async {
      await open(t);
      await t.tap(find.byKey(const ValueKey('device-names-save')));
      await t.pumpAndSettle();
      expect(puts.map((p) => p.$1).toSet(), {1, 7});
      final body = puts.firstWhere((p) => p.$1 == 1).$2;
      expect(body['name'], 'Sector(1)');
      expect(body.containsKey('credentials'), isFalse, reason: 'الخادم يُبقي البيانات حين يغيب المفتاح');
      expect((body['type'], body['brand'], body['ip'], body['port'], body['api_port'], body['protocol']),
          ('router', 'mikrotik', '10.0.0.2', 80, 8728, 'api'));
      expect((body['region_id'], body['location'], body['notes'], body['model']), (3, 'سطح البرج', 'ملاحظة', null),
          reason: 'لا يُمسّ غير الاسم');
      expect(puts.firstWhere((p) => p.$1 == 7).$2['name'], 'Tower-8');
      expect(find.byType(DeviceNamesScreen), findsNothing, reason: 'رجع للقائمة');
      expect(find.text('حُدّث اسم جهازين'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('ما سمّاه هو واسم المصنع يُحدَّدان بيده — والمحفوظ ما حُدّد', (t) async {
      await open(t);
      await t.tap(find.byKey(const ValueKey('device-names-row-2')));
      await t.tap(find.byKey(const ValueKey('device-names-row-3')));
      await t.tap(find.byKey(const ValueKey('device-names-row-1'))); // إلغاء المحدَّد افتراضاً
      await t.pump();
      expect(find.text('محدَّد: 3'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('device-names-save')));
      await t.pumpAndSettle();
      expect({for (final p in puts) p.$1: p.$2['name']}, {2: 'Sector-B', 3: 'PowerBeam M5 400 4', 7: 'Tower-8'});
      await simDrain(t);
    });

    testWidgets('فشل حفظ واحد ⇒ تبقى الشاشة، والناجح «حُدّث»، والفاشل محدَّدٌ للمحاولة', (t) async {
      failPut = {7};
      await open(t);
      await t.tap(find.byKey(const ValueKey('device-names-save')));
      await t.pumpAndSettle();
      expect(find.byType(DeviceNamesScreen), findsOneWidget);
      expect(find.textContaining('وتعذّر حفظ جهاز'), findsOneWidget);
      expect(state(t, 1), 'حُدّث');
      expect(find.text('محدَّد: 1'), findsOneWidget);
      await simDrain(t);
    });

    testWidgets('التصفية: «مقترحة» و«لم تُقرأ»', (t) async {
      await open(t);
      await t.tap(find.byKey(const ValueKey('device-names-filter-unread')));
      await t.pump();
      expect(find.byKey(const ValueKey('device-names-row-4')), findsOneWidget);
      expect(find.byKey(const ValueKey('device-names-row-5')), findsOneWidget);
      expect(find.byKey(const ValueKey('device-names-row-1')), findsNothing);
      await t.tap(find.byKey(const ValueKey('device-names-filter-proposed')));
      await t.pump();
      expect(find.byKey(const ValueKey('device-names-row-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('device-names-row-6')), findsNothing, reason: 'الاسم نفسه ليس مقترحاً');
      await simDrain(t);
    });

    for (final w in [320.0, 480.0]) {
      for (final dark in [false, true]) {
        testWidgets('بلا فيضان ${w.toInt()} × 1.2 ${dark ? 'داكن' : 'فاتح'}', (t) async {
          await open(t, w: w, scale: 1.2, dark: dark);
          expect(t.takeException(), isNull);
          for (final id in [1, 3, 4, 7]) {
            await showRow(t, id);
            expect(t.takeException(), isNull);
            final p = t.renderObject<RenderParagraph>(find.text(<int, String>{1: '10.0.0.2', 3: '10.0.0.4', 4: '10.0.0.5', 7: '10.0.0.8'}[id]!));
            expect(p.didExceedMaxLines, isFalse);
          }
          await simDrain(t);
        });
      }
    }
  });

  group('«المزيد» في قسم الأجهزة', () {
    setUpAll(() async {
      await simSetUpAll();
      FlutterLocalNotificationsPlatform.instance = _NoLocalNotifications();
    });
    final more = find.byIcon(LucideIcons.ellipsisVertical300);

    Future<void> open(WidgetTester t, Scenario s) async {
      NetworkDevicesScreen.debugResetView();
      final inner = await visualSetUp(s);
      ApiClient.dio.httpClientAdapter = AiStatusOverlay(inner, status: aiStatusOff, routes: DevicesDemoData.routes());
      AiAssistantState.reset();
      DeviceIdentityProbe.debugQuick = (ip, b) async => null;
      DeviceIdentityProbe.debugLogin = (tg) async => null;
      await pumpSim(t, const SimVariant(390, dark: false),
          settle: false, home: (_) => NetworkDevicesScreen(isActive: ValueNotifier<bool>(false)));
      for (var i = 0; i < 15; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> finish(WidgetTester t) async {
      DeviceIdentityProbe.debugQuick = null;
      DeviceIdentityProbe.debugLogin = null;
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 25));
      await visualTearDown();
      AiAssistantState.reset();
      DeviceAlertsService.instance.unreadCount.value = 0;
    }

    testWidgets('المدير: «تحديث الأسماء من الأجهزة» يفتح المراجعة بأجهزته', (t) async {
      await open(t, s1bSasOwner);
      await t.tap(more);
      await t.pumpAndSettle();
      await t.tap(find.text('تحديث الأسماء من الأجهزة'));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(DeviceNamesScreen), findsOneWidget);
      expect(t.widget<DeviceNamesScreen>(find.byType(DeviceNamesScreen)).devices, hasLength(14));
      await finish(t);
    });

    testWidgets('موظّفٌ بلا إدارة: البند مقفلٌ لا مخفيّ، وضغطه يقول السبب', (t) async {
      const viewer = Scenario(
        id: 'T_dev_names_viewer',
        title: 'موظّف — عرض الأجهزة',
        actor: Actor.elEmployee,
        provider: null,
        keys: {'devices.view': true},
      );
      await open(t, viewer);
      await t.tap(more);
      await t.pumpAndSettle();
      final item = find.ancestor(of: find.text('تحديث الأسماء من الأجهزة'), matching: find.byType(PopupMenuItem<String>));
      expect(find.descendant(of: item, matching: find.byIcon(LucideIcons.lock300)), findsOneWidget);
      await t.tap(find.text('تحديث الأسماء من الأجهزة'));
      await t.pumpAndSettle();
      expect(find.byType(DeviceNamesScreen), findsNothing);
      expect(find.text('تحديث الأسماء يحتاج صلاحيّة إدارة الأجهزة'), findsOneWidget);
      await finish(t);
    });
  });
}
