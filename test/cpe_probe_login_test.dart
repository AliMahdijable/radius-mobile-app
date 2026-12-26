// «الكاشف» بخطّ الفحص، لوصفةٍ لها دخول: ترتيب الاعتمادات، وكم كلمةً خاطئة تصل الجهاز بفحصٍ واحد، وما يفعله «تحديث» الوكيل، والفائز
// بعدها — ثمّ راوترٌ مجهول يحوّل إلى صفحة دخوله: بصمته تصل الخادم منها.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/core/net/cpe_recipe_engine.dart';
import 'package:rad_mysvcs/services/cpe_recipes_store.dart';
import 'package:rad_mysvcs/services/cpe_unknown_reporter.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_cpe.dart';

class _Api implements HttpClientAdapter {
  List<Map<String, dynamic>> recipes = [];
  List<String> passwords = [];
  Map<String, dynamic>? device;
  final noted = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    ResponseBody out(Object d) => ResponseBody.fromString(jsonEncode(d), 200, headers: {
          Headers.contentTypeHeader: ['application/json']
        });
    switch (o.uri.path) {
      case CpeRecipesStore.path:
        return out({'success': true, 'rev': 'r1', 'recipes': recipes});
      case CpeUnknownReporter.path:
        noted.add(Map<String, dynamic>.from((o.data as Map)['fp'] as Map));
        return out({'success': true, 'noted': true});
      case '/api/admin/device-defaults':
        return out({
          'success': true,
          'defaults': {
            'genericUsername': 'admin',
            'genericPassword': passwords.first,
            'genericExtra': [for (final p in passwords.skip(1)) {'username': 'admin', 'password': p}],
          },
          'groups': ['generic']
        });
    }
    return out({'success': true, if (o.uri.path.endsWith('/device')) 'device': device});
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _recipe({int? maxTries, String id = 'mini.login', String mark = 'MiniRouter', bool open = false}) => {
      'id': id, 'rev': 1, 'kind': 'router', 'vendor': 'mini', //
      'caps': {'enabled': true, 'read': true},
      'recipe': {
        'engine': 2,
        'detect': {'prio': 40, 'all': [{'in': 'header:server', 're': mark}]},
        'login': open ? {'type': 'none'} : {
          'type': 'form', 'post': '/login', 'body': 'pw={p}', 'ok': {'cookie': true}, 'reject': {'in': 'body', 're': 'bad-password'}, //
          if (maxTries != null) 'max_tries': maxTries,
        },
        'read': [{'get': '/st', 'as': 'st'}],
        'extract': {'clients': {'from': 'st', 'path': r'$.n', 'type': 'int'}},
      }
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Api api;
  late Directory tmp;

  setUp(() async {
    HttpOverrides.global = null; // الجهاز الوهميّ يُسأل حقيقةً
    FlutterSecureStorage.setMockInitialValues({'auth.token': 'tok', 'auth.admin_id': '2'});
    SharedPreferences.setMockInitialValues({});
    Perms.debugSet(isEmployee: true, permissions: {'devices.monitor': true});
    CpeUnknownReporter.gap = Duration.zero;
    tmp = await Directory.systemTemp.createTemp('cpe_login');
    CpeRecipesStore.dir = () async => tmp;
    api = _Api();
    ApiClient.dio.httpClientAdapter = api; // لا يُعاد الحقيقيّ بعد الاختبار: طلبٌ متأخّر من فحصه كان يصل الخادم الحيّ
    await DeviceProbeApi.clearAllCaches();
    CpeRecipeEngine.baseFor = (h) => 'http://$h';
    CpeRecipesStore.reset();
    CpeUnknownReporter.reset();
  });

  tearDown(() async {
    await DeviceProbeApi.clearAllCaches();
    CpeRecipesStore.reset();
    CpeUnknownReporter.reset();
    CpeRecipeEngine.restoreSeams();
    Perms.debugReset();
    await tmp.delete(recursive: true);
  });

  /// راوترٌ كلمته «good» — ويسجّل ما جُرّب عليه.
  Future<(FakeCpe, List<String>)> router() async {
    final tried = <String>[];
    final d = await FakeCpe((t) {
      switch (t.hit.path) {
        case '/':
          t.html('<title>MiniRouter</title>');
        case '/login':
          tried.add(t.hit.form['pw'] ?? '');
          if (tried.last == 'good') {
            t.cookie('sid=S1; path=/');
            t.html('welcome');
          } else {
            t.html('bad-password');
          }
        case '/st':
          t.hit.cookie.contains('sid=S1') ? t.json({'n': 7}) : t.html('', status: 403);
        default:
          t.html('', status: 404);
      }
      return true;
    }, server: 'MiniRouter/1.0').start();
    addTearDown(d.stop);
    return (d, tried);
  }

  test('نوع الجهاز مثبَّتٌ «Ubiquiti» ⇒ تدخله الوصفة ببيانات «راوترات أخرى» كذلك', () async {
    api
      ..recipes = [_recipe()]
      ..passwords = ['good']
      ..device = {'deviceType': 'ubiquiti'};
    final (d, tried) = await router();
    for (var i = 0; i < 2; i++) {
      expect((await DeviceProbeApi.probe(fallbackIp: d.host, subscriberUsername: 'u1', force: true))?.ubnt?.peerCount, 7);
    }
    expect(tried, ['good', 'good']);
  });

  for (final (tries, turns) in [(null, ['w1 w2', 'good']), (1, ['w1', 'w2', 'good'])]) {
    test('كلمتان خاطئتان قبل الصحيحة، والوصفة تحتمل ${tries ?? 'ما لم تقل: ٢'}', () async {
      api
        ..recipes = [_recipe(maxTries: tries)]
        ..passwords = ['w1', 'w2', 'good'];
      final (d, tried) = await router();
      int? clients;
      Future<String> probe({bool retry = false}) async {
        tried.clear();
        clients = (await DeviceProbeApi.probe(fallbackIp: d.host, force: true, retryLogin: retry))?.ubnt?.peerCount;
        return tried.join(' ');
      }

      expect(await probe(), turns.first, reason: 'فحصٌ واحد لا يتجاوز حدّ الجهاز');
      for (final next in turns.skip(1)) {
        expect([clients, DeviceProbeApi.issueFor(ip: d.host)?.issue], [null, ProbeIssue.loginRejected]);
        expect(await probe(), '', reason: 'الجولات التالية لا تطرقه وهو يستريح');
        expect(await probe(retry: true), next, reason: '«حفظ وفحص»: دور ما لم يُجرَّب');
      }
      expect([clients, DeviceProbeApi.issueFor(ip: d.host)], [7, null]);
      expect([await probe(), clients], ['good', 7], reason: 'الفائز أوّلاً');
    });
  }

  test('العنوان صار لجهازٍ آخر ⇒ يُتعرَّف من جديد، ولا يبقى على وصفة الأوّل', () async {
    api
      ..recipes = [_recipe(), _recipe(id: 'other.open', mark: 'OtherBox', open: true)]
      ..passwords = ['good'];
    var box = 'MiniRouter';
    final d = await FakeCpe((t) {
      t.res.headers.set('server', box);
      switch ((box, t.hit.path)) {
        case (_, '/'):
          t.html('<title>$box</title>');
        case ('MiniRouter', '/login'):
          t.cookie('sid=S1; path=/');
          t.html('welcome');
        case ('MiniRouter', '/st'):
          t.json({'n': 7});
        case ('OtherBox', '/st'):
          t.json({'n': 3});
        default:
          t.html('', status: 404);
      }
      return true;
    }).start();
    addTearDown(d.stop);
    Future<int?> look() async => (await DeviceProbeApi.probe(fallbackIp: d.host, force: true))?.ubnt?.peerCount;
    expect(await look(), 7);
    box = 'OtherBox';
    final first = await look();
    expect(first ?? await look(), 3, reason: 'بالجولة التالية على الأكثر');

    box = 'MiniRouter';
    DeviceProbeApi.invalidateIp(d.host); // «تحديث الكلّ»
    expect(await look(), 7, reason: 'التحديث لا ينتظر جولةً ثانية');
  });

  test('راوترٌ مجهول يحوّل إلى صفحة دخوله ⇒ بصمته تصل الخادم منها، ولا تُنتظر', () async {
    api
      ..recipes = [_recipe()]
      ..passwords = ['w1'];
    final d = await FakeCpe((t) {
      t.hit.path == '/'
          ? t.redirect('/login.html')
          : t.html('<title>Weird AX1</title><form action="/cgi/auth"><input type="password" name="pw"></form>', status: t.hit.path == '/login.html' ? 200 : 404);
      return true;
    }, server: 'weird').start();
    addTearDown(d.stop);
    expect(await DeviceProbeApi.probe(fallbackIp: d.host, force: true), isNull);
    await CpeUnknownReporter.settled;
    expect([for (final f in api.noted) (f['title'], f['location'], (f['marks'] as List).take(3).join(' '))],
        [('Weird AX1', '/login.html', 'go/login.html form/cgi/auth pass/pw')]);
  });
}
