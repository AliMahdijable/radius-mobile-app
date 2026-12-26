// ربط «الكاشف» بخطّ فحص المشترك: مجموعة «راوترات أخرى» (candidatesFor) والنموذج (generic)، ثمّ طرف-لطرف عبر probe():
// راوترٌ لا يعرفه قارئٌ مدمج ⇒ وصفة الخادم تقرأه؛ ومجهولٌ بلا وصفة ⇒ بصمته تصل الخادم. برهان أنّ الكاشف يعمل بلا تحديث للتطبيق.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/device_config_api.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/core/net/cpe_recipe_engine.dart';
import 'package:rad_mysvcs/models/device_health.dart';
import 'package:rad_mysvcs/services/cpe_recipes_store.dart';
import 'package:rad_mysvcs/services/cpe_unknown_reporter.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_cpe.dart';

/// وصفة راوترٍ صغيرٍ بلا دخول: تتعرّف بترويسة server، وتقرأ /st — لا يعرفه أيّ قارئٍ مدمج.
Map<String, dynamic> _miniRecipe({String id = 'mini.router', int rev = 1, String mark = 'MiniRouter'}) => {
      'id': id,
      'rev': rev,
      'kind': 'router',
      'vendor': 'mini',
      'label': 'Mini',
      'caps': {'enabled': true, 'read': true, 'wifi_show': false, 'wifi_set': false, 'reboot': false},
      'recipe': {
        'engine': 2,
        'detect': {
          'prio': 40,
          'all': [
            {'in': 'header:server', 're': mark}
          ]
        },
        'login': {'type': 'none'},
        'read': [
          {'get': '/st', 'as': 'st', 'fmt': 'json'}
        ],
        'extract': {
          'clients': {'from': 'st', 'path': r'$.n', 'type': 'int'},
          'wanType': {
            'from': 'st',
            'path': r'$.wan',
            'lower': true,
            'map': {'pppoe': 'PPPoE'}
          },
          'wanLinkMbps': {'from': 'st', 'path': r'$.rate', 'type': 'int'},
        },
      }
    };

/// مُحوّل Dio: وصفات الخادم، اعتمادات الأجهزة (بمجموعة generic)، وبصمة المجهول.
class _Api implements HttpClientAdapter {
  List<Map<String, dynamic>> recipes = [];
  String rev = 'r1';
  final noted = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    ResponseBody out(Object? d, int code) => ResponseBody.fromString(
          d == null ? '' : jsonEncode(d),
          code,
          headers: {
            Headers.contentTypeHeader: ['application/json']
          },
        );
    final p = o.uri.path;
    if (p == CpeRecipesStore.path) return out({'success': true, 'rev': rev, 'recipes': recipes}, 200);
    if (p == CpeUnknownReporter.path) {
      noted.add(Map<String, dynamic>.from((o.data as Map)['fp'] as Map));
      return out({'success': true, 'noted': true}, 200);
    }
    if (p == '/api/admin/device-defaults') {
      return out({
        'success': true,
        'defaults': null,
        'groups': ['generic']
      }, 200);
    }
    return out({'success': true}, 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('candidatesFor: مجموعة «راوترات أخرى» (generic)', () {
    test('اعتماد المشترك (يوزر+باسورد) أوّلاً، ثمّ قسم المدير بلا تكرار', () {
      final c = DeviceProbeApi.candidatesFor(
        const DeviceConfig(username: 'subu', password: 'subp'),
        const AdminDeviceDefaults(
          genericUsername: 'admin',
          genericPassword: 'a1',
          genericExtra: [DeviceCred('u2', 'p2'), DeviceCred('subu', 'subp')],
          genericSupported: true,
        ),
      );
      expect(c.generic, const [DeviceCred('subu', 'subp'), DeviceCred('admin', 'a1'), DeviceCred('u2', 'p2')]);
    });

    test('كلمة سرّ المشترك وحدها ⇒ اعتمادٌ بيوزرٍ فارغ', () {
      final c = DeviceProbeApi.candidatesFor(const DeviceConfig(password: 'only'), const AdminDeviceDefaults());
      expect(c.generic, const [DeviceCred('', 'only')]);
    });

    test('قسم المدير وحده حين لا اعتماد للمشترك', () {
      final c = DeviceProbeApi.candidatesFor(
        null,
        const AdminDeviceDefaults(genericPassword: 'pw', genericExtra: [DeviceCred('x', 'y')]),
      );
      expect(c.generic, const [DeviceCred('', 'pw'), DeviceCred('x', 'y')]);
    });

    test('فارغٌ تماماً ⇒ لا اعتماد', () {
      final c = DeviceProbeApi.candidatesFor(null, const AdminDeviceDefaults());
      expect(c.generic, isEmpty);
    });
  });

  group('AdminDeviceDefaults: المجموعة العامّة', () {
    test('fromJson يقرأ genericUsername/Password/Extra', () {
      final d = AdminDeviceDefaults.fromJson({
        'genericUsername': 'g',
        'genericPassword': 'gp',
        'genericExtra': [
          {'username': 'e', 'password': 'ep'}
        ],
      }, genericSupported: true);
      expect(d.genericUsername, 'g');
      expect(d.genericPassword, 'gp');
      expect(d.genericExtra, const [DeviceCred('e', 'ep')]);
      expect(d.genericSupported, isTrue);
    });

    test('toJson يرسل المفاتيح حين يحفظها الخادم وحده (genericSupported)', () {
      const on = AdminDeviceDefaults(genericUsername: 'g', genericPassword: 'gp', genericSupported: true);
      expect(on.toJson().containsKey('genericUsername'), isTrue);
      const off = AdminDeviceDefaults(genericUsername: 'g', genericPassword: 'gp');
      expect(off.toJson().containsKey('genericUsername'), isFalse);
    });
  });

  group('طرف-لطرف عبر probe()', () {
    late _Api api;
    late HttpClientAdapter saved;
    late Directory tmp;

    setUp(() async {
      HttpOverrides.global = null; // الجهاز الوهميّ يُسأل حقيقةً
      FlutterSecureStorage.setMockInitialValues({'auth.token': 'tok', 'auth.admin_id': '2'});
      SharedPreferences.setMockInitialValues({});
      Perms.debugSet(isEmployee: true, permissions: {'devices.monitor': true});
      CpeUnknownReporter.gap = Duration.zero;
      tmp = await Directory.systemTemp.createTemp('cpe_wire');
      CpeRecipesStore.dir = () async => tmp;
      api = _Api();
      saved = ApiClient.dio.httpClientAdapter;
      ApiClient.dio.httpClientAdapter = api;
      await DeviceProbeApi.clearAllCaches();
      CpeRecipeEngine.baseFor = (h) => 'http://$h';
      CpeRecipesStore.reset();
      CpeUnknownReporter.reset();
    });

    tearDown(() async {
      ApiClient.dio.httpClientAdapter = saved;
      await DeviceProbeApi.clearAllCaches();
      CpeRecipesStore.reset();
      CpeUnknownReporter.reset();
      CpeRecipeEngine.restoreSeams();
      Perms.debugReset();
      HttpOverrides.global = null;
      await tmp.delete(recursive: true);
    });

    test('راوترٌ لا يعرفه قارئٌ مدمج ⇒ وصفة الخادم تقرأه (router + عدد المتّصلين)', () async {
      api.recipes = [_miniRecipe()];
      final dev = await FakeCpe((t) {
        if (t.hit.path == '/st') {
          t.json({'n': 5, 'wan': 'pppoe', 'rate': 100});
        } else {
          t.text('MiniRouter admin');
        }
        return true;
      }, server: 'MiniRouter/1.0').start();
      addTearDown(dev.stop);

      final snap = await DeviceProbeApi.probe(fallbackIp: dev.host, force: true);
      expect(snap, isNotNull);
      expect(snap!.kind, DeviceKind.ubiquiti);
      expect(snap.ubnt?.vendor, 'mini');
      expect(snap.ubnt?.recipeKind, 'router');
      expect(snap.ubnt?.isRouter, isTrue);
      expect(snap.ubnt?.peerCount, 5);
      expect(snap.ubnt?.wanType, 'PPPoE');
      expect(snap.ubnt?.wanLinkMbps, 100);
    });

    test('مجهولٌ بلا وصفةٍ تطابقه ⇒ بصمته تصل الخادم', () async {
      api.recipes = [_miniRecipe()]; // تطلب «MiniRouter»، وهذا «WeirdBox»
      final dev = await FakeCpe((t) {
        t.text('weird admin page');
        return true;
      }, server: 'WeirdBox/9').start();
      addTearDown(dev.stop);

      final snap = await DeviceProbeApi.probe(fallbackIp: dev.host, force: true);
      expect(snap, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 80)); // المبلّغ يرسل بالخلفيّة (gap=0)
      expect(api.noted, isNotEmpty, reason: 'بصمة المجهول تصل /cpe/unknown');
    });
  });
}
