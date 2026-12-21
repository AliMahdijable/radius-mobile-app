import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/agent_alerts_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/core/platform/app_platform.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/agent_alerts_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/device_vitals.dart';
import 'package:rad_mysvcs/screens/network_devices/network_devices_screen.dart';
import 'package:rad_mysvcs/services/agent_net_presence.dart';
import 'package:rad_mysvcs/services/desk_device_watch.dart';
import 'package:rad_mysvcs/services/device_sweep_coordinator.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/vitals_reporter.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «تنبيهات أجهزتي» و«المراقبة الدائمة» وقراءات الأجهزة من «كل الشركات» (٢١ ديسمبر — المالك، قاعدةٌ دائمة: «اي ميزه لها قابليه
/// تنضاف بوضع الشركات الكل… ضيفوها وعمموها»؛ الخادم companyRoutingAllow agent-alerts-*/network-probe-results/network-vitals-report).
/// كلّ ما يخصّ شركةً غير المفتوحة يخرج موجَّهاً لها، والمفتوحة كما كانت حرفاً.

const _kA = 'c0000000000aa'; // المفتوحة (supernet:12 في الحاضنة)
const _kB = 'c0000000000bb';
const _kC = 'c0000000000cc';

ResponseBody _json(int status, Object body, {Map<String, List<String>> headers = const {}}) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });

Map<String, Object?> _dev(int id, String admin, String name, String ip) => {
      'id': id,
      'admin_id': admin,
      'name': name,
      'type': 'router',
      'brand': 'mikrotik',
      'ip': ip,
      'port': 8728,
      'protocol': 'api',
      'last_status': 'online',
      'has_credentials': true,
      'created_at': '2026-10-01 10:00:00',
    };

Map<String, Object?> _status({List<int> down = const []}) => {
      'success': true,
      'data': {
        'available': true,
        'dry_run': false,
        'enabled': true,
        'notify_up': true,
        'can_use': true,
        'can_edit': true,
        'remote': null,
        'devices': 2,
        'monitored': 2,
        'down': [
          for (final id in down) {'id': id, 'name': 'جهاز $id', 'type': 'router', 'since_ms': DateTime(2026, 12, 21, 9).millisecondsSinceEpoch},
        ],
        'quiet': const [],
        'network_down': false,
        'last_app_ms': DateTime.now().millisecondsSinceEpoch,
        'last_vpn_ms': null,
      },
    };

Map<String, Object?> _companies({bool withC = false}) => {
      'routing': true,
      'writes': true,
      'companies': [
        {'key': _kA, 'code': 'supernet', 'username': 'mahdi', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': 'supernet:12', 'ns': 'nA', 'currency': 'IQD', 'color_index': 0},
        {'key': _kB, 'code': 'jt', 'username': 'admin@b', 'name': 'الجزيرة', 'status': 'ok', 'admin_id': 'jt:22', 'ns': 'nB', 'currency': 'IQD', 'color_index': 1},
        if (withC) {'key': _kC, 'code': 'nbtel', 'username': 'admin@c', 'name': 'نور البداية', 'status': 'ok', 'admin_id': 'nbtel:33', 'ns': 'nC', 'currency': 'IQD', 'color_index': 2},
      ],
    };

/// خادمٌ وهميّ: المفتوحة بلا مفتاح، والجزيرة بمفتاحها (كما يردّ الموجِّه بعد كِت 1222awmerged)، ويسجّل كلّ طلب.
class _Srv implements HttpClientAdapter {
  _Srv(this.inner);
  final HttpClientAdapter inner;
  final log = <({String method, String path, String? key, Object? data})>[];
  List<int> openDown = const [];
  List<int> bDown = const [];

  /// شركةٌ ثالثة (نور البداية) بجهازٍ عامّ العنوان وآخر خاصّ — العامّ يُفحص من أيّ مكانٍ ولا يقول إنّ الموبايل على شبكتها
  bool withC = false;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final key = o.headers['x-company-key'] as String?;
    final path = o.uri.path;
    log.add((method: o.method, path: path, key: key, data: o.data));
    if (key == null) {
      if (path == '/api/v2/admin/devices') {
        return _json(200, {'success': true, 'data': [_dev(101, 'supernet:12', 'راوتر المركز', '10.10.1.1')]});
      }
      if (path == '/api/v2/admin/devices/regions') return _json(200, {'success': true, 'data': []});
      if (path == '/api/v2/admin/devices/probe-results') return _json(200, {'success': true});
      if (path == '/api/v2/agent-alerts/status') return _json(200, _status(down: openDown));
      return inner.fetch(o, rs, cf);
    }
    final h = {'x-company-key': [key]};
    if (key != _kB && !(withC && key == _kC)) return _json(409, {'success': false, 'code': 'COMPANY_ROUTE_NOT_ALLOWED'}, headers: h);
    if (key == _kB && o.method == 'GET' && path == '/api/v2/admin/devices') {
      return _json(200, {
        'success': true,
        'data': [
          _dev(201, 'jt:22', 'راوتر الجزيرة', '192.168.88.1'),
          _dev(202, 'jt:22', 'سكتر الجزيرة', '192.168.88.20'),
        ]
      }, headers: h);
    }
    if (withC && key == _kC && o.method == 'GET' && path == '/api/v2/admin/devices') {
      return _json(200, {
        'success': true,
        'data': [_dev(301, 'nbtel:33', 'برج نور العامّ', '5.1.80.7'), _dev(302, 'nbtel:33', 'سكتر نور', '172.20.4.2')]
      }, headers: {'x-company-key': [key]});
    }
    if (path == '/api/v2/agent-alerts/status') return _json(200, _status(down: bDown), headers: h);
    if (path == '/api/v2/agent-alerts/log') return _json(200, {'success': true, 'data': {'available': true, 'items': []}}, headers: h);
    if (path == '/api/v2/agent-alerts/vitals') {
      return _json(200, {'success': true, 'data': {'available': false}}, headers: h);
    }
    if (path == '/api/v2/agent-alerts/test') {
      return _json(200, {'success': true, 'message': 'وصل التنبيه التجريبيّ', 'data': {'sent': 1}}, headers: h);
    }
    if (path == '/api/v2/admin/devices/probe-results') return _json(200, {'success': true}, headers: h);
    return _json(409, {'success': false, 'code': 'COMPANY_ROUTE_NOT_ALLOWED'}, headers: h);
  }

  @override
  void close({bool force = false}) {}
}

NetworkDevice _nd(int id, String ip) => NetworkDevice.fromJson({'id': id, 'admin_id': '2', 'name': 'd$id', 'type': 'router', 'brand': 'mikrotik', 'ip': ip});

void main() {
  group('«الحاسبة تراقب» بـ«كل الشركات» — مسارٌ لكلّ شركة', () {
    late DateTime t;
    late Map<int, String> live;
    late List<List<DeskProbeRow>> openPosts;
    late List<String> lanePosts; // «مفتاح:الأجهزة»
    late List<int> probed;
    late Map<String, bool?> laneCap;
    late Map<String, int> laneCode;
    late List<NetworkDevice> bList;
    final shell = Object();

    Future<void> round([int seconds = 20]) async {
      t = t.add(Duration(seconds: seconds));
      await DeskDeviceWatch.tick();
    }

    setUp(() {
      DeskDeviceWatch.debugReset();
      PermissionsService.debugReset();
      DeviceSweep.holders.value = 0;
      DeviceSweep.resetBusyForTest();
      AgentNetPresence.reset();
      AppPlatform.debugIsDesktop = true;
      t = DateTime(2026, 12, 21, 20);
      live = {1: 'online', 2: 'online', 201: 'online', 202: 'online'};
      openPosts = [];
      lanePosts = [];
      probed = [];
      laneCap = {_kB: true};
      laneCode = {_kB: 200};
      bList = [_nd(201, '192.168.88.1'), _nd(202, '192.168.88.20')];
      AgentNetPresence.now = () => t;
      DeskDeviceWatch.now = () => t;
      DeskDeviceWatch.debugAutoStart = true;
      DeskDeviceWatch.debugTimers = false;
      DeskDeviceWatch.devices = () async => [_nd(1, '10.0.0.1'), _nd(2, '10.0.0.2')];
      DeskDeviceWatch.probe = (d) async {
        probed.add(d.id);
        return (status: live[d.id] ?? 'offline', responseMs: 7, packetLoss: null, serviceOk: true);
      };
      DeskDeviceWatch.post = (rows) async {
        openPosts.add(List.of(rows));
        return 200;
      };
      DeskDeviceWatch.capability = () async => true;
      DeskDeviceWatch.readPref = () async => null;
      DeskDeviceWatch.writePref = (v) async {};
      DeskDeviceWatch.otherKeys = () async => [_kB];
      DeskDeviceWatch.devicesOf = (k) async => List.of(bList);
      DeskDeviceWatch.capabilityOf = (k) async => laneCap[k];
      DeskDeviceWatch.postOf = (k, rows) async {
        lanePosts.add('$k:${([for (final r in rows) r.id]..sort()).join(',')}');
        return laneCode[k] ?? 200;
      };
    });

    tearDown(() {
      DeskDeviceWatch.debugReset();
      PermissionsService.debugReset();
      AppPlatform.debugIsDesktop = null;
      AgentNetPresence.now = DateTime.now;
      AgentNetPresence.reset();
    });

    test('جولةٌ واحدة: المفتوحة كما كانت، والجزيرة تُفحص وتُبلَّغ لخادمها بمفتاحها', () async {
      DeskDeviceWatch.start(shell);
      await DeskDeviceWatch.tick();
      expect(openPosts.single.map((r) => r.id).toList()..sort(), [1, 2]);
      expect(lanePosts, ['$_kB:201,202']);
      expect(DeskDeviceWatch.deskSourceFor(_kB), isTrue, reason: 'علامة الحاسبة لجولة الشاشة لها');
      expect(DeskDeviceWatch.state.value.devices, 4);
      expect(DeskDeviceWatch.state.value.phase, DeskWatchPhase.watching);
    });

    test('خارج الوضع (لا شركاتٍ أخرى): لا مسار ولا بلاغ لغير المفتوحة', () async {
      DeskDeviceWatch.otherKeys = () async => const [];
      DeskDeviceWatch.start(shell);
      await DeskDeviceWatch.tick();
      expect(openPosts, hasLength(1));
      expect(lanePosts, isEmpty);
      expect(probed.toSet(), {1, 2});
      expect(DeskDeviceWatch.deskSourceFor(_kB), isFalse);
    });

    test('خادم الجزيرة لا يعدّ الحاسبة مصدراً ⇒ لا فحص لأجهزتها ولا بلاغ، والمفتوحة كما هي', () async {
      laneCap[_kB] = false;
      DeskDeviceWatch.start(shell);
      await DeskDeviceWatch.tick();
      expect(probed.toSet(), {1, 2});
      expect(lanePosts, isEmpty);
      expect(openPosts, hasLength(1));
      expect(DeskDeviceWatch.deskSourceFor(_kB), isFalse);
    });

    test('الجهاز في الشركتين يُفحص ويُبلَّغ للأولى وحدها', () async {
      bList = [_nd(2, '10.0.0.2'), _nd(201, '192.168.88.1')];
      DeskDeviceWatch.start(shell);
      await DeskDeviceWatch.tick();
      expect(probed.where((id) => id == 2), hasLength(1));
      expect(lanePosts, ['$_kB:201']);
    });

    test('شبكة الجزيرة لا تُرى من الحاسبة ⇒ لا بلاغ لها («غير معروف» لا «طافٍ»)، وتُجرَّب كلّ دقيقة لا كلّ جولة، والمفتوحة تُبلَّغ', () async {
      DeskDeviceWatch.start(shell);
      await DeskDeviceWatch.tick();
      expect(lanePosts, ['$_kB:201,202'], reason: 'رأتها تعمل');
      // الحاسبة خرجت من شبكة الجزيرة: لا يردّ منها عنوانٌ خاصّ
      live[201] = 'offline';
      live[202] = 'offline';
      lanePosts.clear();
      await round();
      expect(lanePosts, isEmpty, reason: 'لا «انقطع» كاذب من حاسبةٍ ليست على شبكتها');
      probed.clear();
      await round();
      expect(probed.where((id) => id >= 200), isEmpty, reason: 'لا تُطرق كلّ ٢٠ث وهي لا تُرى');
      expect(probed.where((id) => id < 200), isNotEmpty, reason: 'المفتوحة تكمل جولاتها');
      await round(40);
      expect(probed.where((id) => id >= 200), isNotEmpty, reason: 'بعد دقيقة تُجرَّب من جديد');
      expect(lanePosts, isEmpty);
    });

    test('خادم الجزيرة يرفض (409) ⇒ تتوقّف هي وحدها ١٠ دقائق، والمفتوحة تكمل', () async {
      laneCode[_kB] = 409;
      DeskDeviceWatch.start(shell);
      await DeskDeviceWatch.tick();
      expect(lanePosts, hasLength(1));
      live[201] = 'offline';
      for (var i = 0; i < 5; i++) {
        await round();
      }
      expect(lanePosts, hasLength(1), reason: 'مقفلةٌ لا تطرق كلّ جولة');
      expect(openPosts.length, greaterThanOrEqualTo(2), reason: 'المفتوحة تبلغ جولتها الكاملة كما كانت');
      await round(600);
      expect(lanePosts.length, greaterThan(1), reason: 'بعد عشر دقائق تُجرَّب من جديد');
    });
  });

  group('«القراءات الحسّاسة» بـ«كل الشركات» — دفعةٌ لكلّ شركة', () {
    late List<String> uploads; // «مفتاح أو open:الأجهزة»
    late bool? bActive;
    const g = DeviceGlance(cpu: 41);
    const on = AgentVitalsStatus(available: true, settings: AgentVitalSettings(enabled: true));

    setUp(() {
      uploads = [];
      bActive = true;
      VitalsReporter.instance.reset();
      AgentAlertsApi.vitalsCached = on;
      VitalsReporter.upload = (readings, {String? companyKey}) async {
        uploads.add('${companyKey ?? 'open'}:${([for (final r in readings) r['id'] as int]..sort()).join(',')}');
        return companyKey == null ? true : bActive;
      };
    });

    tearDown(() {
      VitalsReporter.instance.reset();
      AgentAlertsApi.vitalsCached = null;
      VitalsReporter.upload = AgentAlertsApi.uploadVitals;
    });

    test('جهاز الجزيرة يُرفع لخادمها بمفتاحها، وجهاز المفتوحة كما كان بلا مفتاح', () async {
      final r = VitalsReporter.instance;
      r.companyOf = (id) => id >= 200 ? _kB : null;
      r.companyVitals(_kB, on);
      r.record(_nd(101, '10.10.1.1'), g);
      r.record(_nd(201, '192.168.88.1'), g);
      await r.flush();
      expect(uploads, containsAll(['open:101', '$_kB:201']));
      expect(uploads, hasLength(2));
    });

    test('الميزة مطفأةٌ للجزيرة (أو لم تُقرأ) ⇒ لا تُجمع قراءاتها', () async {
      final r = VitalsReporter.instance;
      r.companyOf = (id) => id >= 200 ? _kB : null;
      r.record(_nd(201, '192.168.88.1'), g);
      expect(r.pendingBy, isEmpty);
      await r.flush();
      expect(uploads, isEmpty);
    });

    test('«active:false» من الجزيرة يوقفها وحدها، والمفتوحة تُرفع', () async {
      final r = VitalsReporter.instance;
      r.companyOf = (id) => id >= 200 ? _kB : null;
      r.companyVitals(_kB, on);
      bActive = false;
      r.record(_nd(201, '192.168.88.1'), g);
      await r.flush();
      r.record(_nd(202, '192.168.88.20'), g);
      r.record(_nd(101, '10.10.1.1'), g);
      await r.flush();
      expect(uploads.where((u) => u.startsWith('$_kB:')), hasLength(1), reason: 'متوقّفةٌ بعد ردّها');
      expect(uploads.where((u) => u.startsWith('open:')), hasLength(1));
    });
  });

  group('الشاشات والإشعار بـ«كل الشركات»', () {
    setUpAll(visualSetUpAll);
    late _Srv srv;

    Future<void> enter(WidgetTester t, {bool withC = false}) async {
      NetworkDevicesScreen.debugResetView();
      AgentAlertsApi.forget();
      AgentAlertsScreen.phoneNotificationsOn = () async => true;
      final inner = await visualSetUp(s1bSasOwner);
      srv = _Srv(inner)..withC = withC;
      ApiClient.dio.httpClientAdapter = srv;
      AccountApi.tokenSource = ({bool force = false}) async => 'acct';
      MergedMode.reset();
      MergedMode.fetchRaw = () async => Map<String, dynamic>.from(_companies(withC: withC));
      SubscribersApi.clearAllCaches();
      NetworkDevicesApi.debugService = (d) async => (status: 'online', responseMs: 5, packetLoss: 0.0);
      await t.runAsync(() => MergedMode.enter());
    }

    Future<void> leave(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 25));
      NetworkDevicesApi.debugService = null;
      MergedMode.reset();
      AgentAlertsApi.forget();
      await visualTearDown();
    }

    testWidgets('«تنبيهات أجهزتي» لشركةٍ أخرى: كلّ قراءةٍ وكتابةٍ لها بمفتاحها، واسمها أعلى الشاشة، وحال المفتوحة لا يُمسّ', (t) async {
      await enter(t);
      srv.bDown = const [201];
      await pumpVisual(t, const VisualDevice('', Size(390, 1600), 1), home: (_) => const AgentAlertsScreen(companyKey: _kB));
      await settle(t, seconds: 2);
      final aa = srv.log.where((r) => r.path.startsWith('/api/v2/agent-alerts/')).toList();
      expect(aa, isNotEmpty);
      expect(aa.every((r) => r.key == _kB), isTrue, reason: aa.map((r) => '${r.path}:${r.key}').join(' · '));
      expect(find.byKey(const ValueKey('aa-company')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('aa-company')), matching: find.text('الجزيرة')), findsOneWidget);
      expect(AgentAlertsApi.cached, isNull, reason: 'حال الجزيرة لا يصير حال المفتوحة (يُسكت تنبيه الهاتف المحلّيّ)');
      final test = find.byKey(const ValueKey('aa-test'));
      if (test.evaluate().isNotEmpty) {
        await t.ensureVisible(test);
        await t.tap(test);
        await settle(t, seconds: 1);
        final posts = srv.log.where((r) => r.method == 'POST' && r.path == '/api/v2/agent-alerts/test').toList();
        expect(posts.single.key, _kB);
      }
      await leave(t);
    });

    testWidgets('إشعار تنبيهات الجزيرة ⇒ شاشتها بمكانها بلا تبديل؛ إشعار المفتوحة ⇒ المسار المعتاد', (t) async {
      await enter(t);
      await pumpVisual(t, const VisualDevice('', Size(390, 1200), 1), home: (_) => const Scaffold(body: SizedBox(key: ValueKey('home'))));
      await settle(t, seconds: 1);
      final nav = Navigator.of(t.element(find.byKey(const ValueKey('home'))));
      expect(await openAgentAlertPushMerged(nav, {'type': 'agent_alert', 'company_admin_id': 'supernet:12'}), isFalse);
      expect(await openAgentAlertPushMerged(nav, {'type': 'conn_alert', 'company_admin_id': 'jt:22'}), isFalse);
      late bool handled;
      await t.runAsync(() async {
        final f = openAgentAlertPushMerged(nav, {'type': 'agent_alert', 'company_admin_id': 'jt:22'});
        await Future<void>.delayed(const Duration(milliseconds: 50));
        handled = true;
        unawaited(f);
      });
      await settle(t, seconds: 2);
      expect(handled, isTrue);
      final screen = t.widget<AgentAlertsScreen>(find.byType(AgentAlertsScreen));
      expect(screen.companyKey, _kB);
      await leave(t);
    });

    testWidgets('شركةٌ لم يصل الموبايل عنوانها الخاصّ ⇒ لا بلاغ لها ولو سكت جهازها العامّ («غير معروف» لا «طافٍ»)، وجارتها تُبلَّغ', (t) async {
      await enter(t, withC: true);
      // الموبايل على شبكتي المفتوحة والجزيرة، لا نور البداية: جهازاها لا يردّان (الخاصّ والعامّ) — والبنك الاحتياطيّ لا يُطلق ping حقيقيّاً
      NetworkDevicesApi.debugIcmpUsable = false;
      addTearDown(() => NetworkDevicesApi.debugIcmpUsable = null);
      NetworkDevicesApi.debugService = (d) async =>
          d.id >= 300 ? (status: 'offline', responseMs: null, packetLoss: 1.0) : (status: 'online', responseMs: 5, packetLoss: 0.0);
      await pumpVisual(t, const VisualDevice('', Size(390, 1600), 1),
          home: (_) => NetworkDevicesScreen(isActive: ValueNotifier<bool>(true)));
      await settle(t, seconds: 3);
      final saves = srv.log.where((r) => r.path == '/api/v2/admin/devices/probe-results').toList();
      expect(saves.where((s) => s.key == null), isNotEmpty, reason: 'المفتوحة تُبلَّغ كما كانت');
      expect(saves.where((s) => s.key == _kB), isNotEmpty, reason: 'الجزيرة يصلها الموبايل ⇒ تُبلَّغ');
      expect(saves.where((s) => s.key == _kC), isEmpty, reason: 'لا «انقطع» كاذب لنور البداية من موبايلٍ ليس على شبكتها');
      await leave(t);
    });

    testWidgets('قسم الأجهزة: الصفّارة تجمع الطافي بالشركتين، وتسأل أيّهما تُفتح، والجولة تُبلَّغ لكلٍّ باسمها', (t) async {
      await enter(t);
      srv.openDown = const [101];
      srv.bDown = const [201, 202];
      await pumpVisual(t, const VisualDevice('', Size(390, 1600), 1),
          home: (_) => NetworkDevicesScreen(isActive: ValueNotifier<bool>(true)));
      await settle(t, seconds: 3);
      const tip = 'تنبيهات الأجهزة (اضغط مطوّلاً للاختبار)';
      final siren = find.byTooltip(tip);
      expect(siren, findsOneWidget);
      final stack = find.ancestor(of: siren, matching: find.byType(Stack)).first;
      expect(find.descendant(of: stack, matching: find.text('3')), findsOneWidget, reason: '١ بالمفتوحة + ٢ بالجزيرة');
      // الجولة: المفتوحة بطلبها العاديّ، والجزيرة (الموبايل يصل عناوينها الخاصّة) موجَّهةً لها
      final saves = srv.log.where((r) => r.path == '/api/v2/admin/devices/probe-results').toList();
      Set<int> idsOf(Object? data) {
        final d = data is String ? jsonDecode(data) : data;
        return {for (final r in ((d as Map)['results'] as List)) ((r as Map)['id']) as int};
      }

      expect(saves.where((s) => s.key == null).map((s) => idsOf(s.data)).expand((x) => x).toSet(), {101});
      expect(saves.where((s) => s.key == _kB).map((s) => idsOf(s.data)).expand((x) => x).toSet(), {201, 202});
      await t.tap(siren);
      await settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('aa-pick-open')), findsOneWidget);
      expect(find.byKey(const ValueKey('aa-pick-$_kB')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('aa-pick-$_kB')));
      await settle(t, seconds: 2);
      expect(t.widget<AgentAlertsScreen>(find.byType(AgentAlertsScreen)).companyKey, _kB);
      await leave(t);
    });
  });
}
