// الجهاز المقروء بوصفةٍ من الخادم يبقى جهاز وصفته: اسم شركته نصٌّ حرّ قد يطابق اسم قارئٍ مدمج («tenda») ⇒ لا يذهب إليه فحصه الثاني ولا كلمات
// مروره ولا أوامره، ولا يُنسى نوعه بعد إعادة فتح التطبيق. كُشف على راوترات حقيقيّة (٢٦ ديسمبر): قرأته الوصفة، ثمّ طلب فحصه الثاني كلمة سرّ.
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
import 'package:rad_mysvcs/core/net/router_ops.dart';
import 'package:rad_mysvcs/models/device_health.dart';
import 'package:rad_mysvcs/services/cpe_recipes_store.dart';
import 'package:rad_mysvcs/services/cpe_unknown_reporter.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_cpe.dart';

/// أسماء القرّاء المدمجين كلّها — ومعها ما قد تُسمّى به وصفة.
const _builtIn = ['ubnt', 'tplink', 'tpclassic', 'tpagile', 'tenda', 'tendawm', 'tpcgi', 'tpmer', 'tp845', 'mikrotik', 'mtrouter', 'reyee', 'zte', 'huawei'];

Map<String, dynamic> _recipe(String vendor, {String? label, bool login = false, String kind = 'router'}) => {
      'id': 'x.$vendor', 'rev': 1, 'kind': kind, 'vendor': vendor, 'label': label ?? 'L-$vendor', //
      'caps': {'enabled': true, 'read': true},
      'recipe': {
        'engine': 2,
        'detect': {'prio': 40, 'all': [{'in': 'header:server', 're': 'Box-$vendor/'}]},
        'login': login ? {'type': 'form', 'post': '/login', 'body': 'pw={p}', 'ok': {'cookie': true}} : {'type': 'none'},
        'read': [{'get': '/st', 'as': 'st'}],
        'extract': {'clients': {'from': 'st', 'path': r'$.n', 'type': 'int'}},
      }
    };

/// لقطةٌ من قارئٍ مدمج.
UbiquitiStatus _read(String vendor) => UbiquitiStatus(
      hostname: '', firmware: '', uptimeSeconds: 5, ssid: '', mode: 'router', signalDbm: null, noiseFloorDbm: null, ccqPercent: null, //
      distanceMeters: null, txRateKbps: null, rxRateKbps: null, lanPorts: const [], peerMac: null, peerCount: 1, baseUrl: 'http://h', vendor: vendor,
    );

class _Api implements HttpClientAdapter {
  List<Map<String, dynamic>> recipes = [];
  String rev = 'r1';
  Map<String, dynamic>? defaults, device;
  final noted = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (o.uri.path == CpeUnknownReporter.path) noted.add(Map<String, dynamic>.from((o.data as Map)['fp'] as Map));
    final d = switch (o.uri.path) {
      CpeRecipesStore.path => {'success': true, 'rev': rev, 'recipes': recipes},
      '/api/admin/device-defaults' => {'success': true, 'defaults': defaults, 'groups': ['generic']},
      final p when p.endsWith('/device') => {'success': true, 'config': device, 'device': device},
      _ => {'success': true},
    };
    return ResponseBody.fromString(jsonEncode(d), 200, headers: {
      Headers.contentTypeHeader: ['application/json']
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Api api;
  late Directory tmp;

  setUp(() async {
    HttpOverrides.global = null; // الجهاز الوهميّ يُسأل حقيقةً
    FlutterSecureStorage.setMockInitialValues({'auth.token': 'tok', 'auth.admin_id': '2'});
    SharedPreferences.setMockInitialValues({});
    Perms.debugSet(isEmployee: true, permissions: {'devices.monitor': true});
    tmp = await Directory.systemTemp.createTemp('cpe_identity');
    CpeRecipesStore.dir = () async => tmp;
    api = _Api();
    ApiClient.dio.httpClientAdapter = api; // لا يُعاد الحقيقيّ بعد الاختبار: طلبٌ متأخّر من فحصه كان يصل الخادم الحيّ
    await DeviceProbeApi.clearAllCaches();
    CpeRecipeEngine.baseFor = (h) => 'http://$h';
    CpeRecipesStore.reset();
    CpeUnknownReporter.reset();
    CpeUnknownReporter.gap = Duration.zero;
  });

  tearDown(() async {
    await DeviceProbeApi.clearAllCaches();
    CpeRecipesStore.reset();
    CpeUnknownReporter.reset();
    CpeRecipeEngine.restoreSeams();
    Perms.debugReset();
    await tmp.delete(recursive: true);
  });

  Future<FakeCpe> box(String vendor) async {
    final d = await FakeCpe((t) {
      t.hit.path == '/st' ? t.json({'n': 7}) : t.html(t.hit.path == '/' ? '<title>$vendor</title>' : '', status: t.hit.path == '/' ? 200 : 404);
      return true;
    }, server: 'Box-$vendor/1').start();
    addTearDown(d.stop);
    return d;
  }

  Future<UbiquitiStatus?> read(FakeCpe d, {String? user}) async =>
      (await DeviceProbeApi.probe(fallbackIp: d.host, subscriberUsername: user, force: true))?.ubnt;

  /// أوّل ما تُملأ به صفحة الجهاز من قوائم الوكيل: لكلّ عائلةٍ بياناتها، وعائلة الجهاز المعروفة أوّلاً.
  Future<String> firstLogin(FakeCpe d) async {
    DeviceProbeApi.invalidateAdminDefaults();
    api.defaults = {'tplinkUsername': 'tp', 'tplinkPassword': 't', 'tprouterPassword': 'r', 'genericUsername': 'g', 'genericPassword': 'g'};
    final l = await DeviceProbeApi.webLoginsFor(address: d.host);
    api.defaults = null;
    DeviceProbeApi.invalidateAdminDefaults();
    return l.first.family;
  }

  /// السباق الأوّل يُحسم والقرّاء الآخرون يُكملون طرقهم — يُنتظر هدوء الجهاز، ثمّ يُصفَّر سجلّه.
  Future<void> settle(List<FakeCpe> all) async {
    for (var n = -1, quiet = 0; quiet < 4;) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final now = all.fold(0, (a, d) => a + d.hits.length);
      quiet = now == n ? quiet + 1 : 0;
      n = now;
    }
    for (final d in all) {
      d.hits.clear();
    }
  }

  test('شركة الوصفة باسم قارئٍ مدمج ⇒ الفحص الثاني بالوصفة نفسها، ولا يُطرق بغير قراءتها', () async {
    api.recipes = [for (final v in _builtIn) _recipe(v)];
    final boxes = [for (final v in _builtIn) await box(v)];
    Future<List<int?>> round() async => [for (final u in await Future.wait(boxes.map(read))) u?.peerCount];
    expect(await round(), everyElement(7));
    await settle(boxes);
    expect(await round(), everyElement(7));
    expect({for (final (i, b) in boxes.indexed) _builtIn[i]: b.hits.join(' ')}, {for (final v in _builtIn) v: 'GET /st'});
  });

  test('بعد إعادة فتح التطبيق: يبقى راوتراً باسمه، وفحصه الأوّل بوصفته مباشرةً — ومن أُطفئت وصفته يُتعرَّف من جديد', () async {
    api.recipes = [_recipe('tenda', label: 'Tenda'), _recipe('mini')];
    final (kept, off, pinned, wm) = (await box('tenda'), await box('mini'), await box('tenda'), await box('wm'));
    final disk = {
      for (final d in [kept, off, pinned, wm])
        d.host: {
          'at': DateTime.now().toIso8601String(),
          'snap': (d == wm ? DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: d.host, ubnt: _read('tendawm')) : await DeviceProbeApi.probe(fallbackIp: d.host, force: true))!.toJson(),
        }
    };
    await settle([kept, off, pinned, wm]);
    await DeviceProbeApi.clearAllCaches();
    CpeRecipesStore.reset();
    api.recipes = [_recipe('tenda', label: 'Tenda')];
    SharedPreferences.setMockInitialValues({'device_probe.cache.v1': jsonEncode(disk)});
    await DeviceProbeApi.hydrateFromPrefs(); // مرّةً بالعمليّة ⇒ الأجهزة كلّها معاً

    final shown = DeviceProbeApi.peek(ip: kept.host)!.snap!.ubnt!;
    expect([shown.isRouter, shown.isRecipe, shown.brand, shown.peerCount, shown.lanHealth], [true, true, 'Tenda', 7, 'unknown']);
    expect([(await read(kept))?.peerCount, kept.hits.join(' ')], [7, 'GET /st']);
    expect(await firstLogin(off), 'generic');
    expect(await read(off), isNull, reason: 'لا قارئ له بلا وصفته');
    expect(off.hits.map((h) => h.uri), allOf(contains('/'), isNot(contains('/st'))), reason: 'سُئل عن صفحته من جديد، لا قُرئ كيوبيكويتي');
    expect(await firstLogin(off), 'tplink', reason: 'لم يعد جهاز وصفة');
    // و«باسورد فقط» لتندا «Web Master» المعروف من اللقطة: لصفحته، ولما يُطلب منه — لا بيانات TP-Link
    expect(await firstLogin(wm), 'tprouter');
    api.defaults = {'tplinkUsername': 'admin', 'tplinkPassword': 'tp-secret', 'tprouterPassword': 'router-secret'};
    expect((await DeviceProbeApi.resolveTplinkCreds(fallbackIp: wm.host))?.pass, 'router-secret');
    api.defaults = null;
    DeviceProbeApi.invalidateAdminDefaults();
    // والنوع المثبَّت مثلها: يُذهب إلى قارئه المعروف مباشرةً، بلا تعرّفٍ يطرق الجهاز
    api.device = {'deviceType': 'ubiquiti'};
    expect([(await read(pinned, user: 'u1'))?.peerCount, pinned.hits.join(' ')], [7, 'GET /st']);
    expect([await read(wm, user: 'u1'), wm.hits.join(' ')], [null, ''], reason: 'لا كلمة سرّ لتندا «Web Master» ⇒ لا يُطرق');
  });

  test('بيانات صفحته: قائمة «راوترات أخرى» أوّلاً — ومن قرأه قارئٌ مدمج بعدها فليس جهاز وصفة', () async {
    api.recipes = [_recipe('mini')];
    final d = await box('mini');
    expect(await firstLogin(d), 'tplink', reason: 'لم يُفحص بعد');
    expect((await read(d))?.peerCount, 7);
    expect(await firstLogin(d), 'generic');
    DeviceProbeApi.debugRunProbe = (ip) async => DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: ip, ubnt: _read('tplink'));
    addTearDown(() => DeviceProbeApi.debugRunProbe = null);
    await read(d);
    expect(await firstLogin(d), 'tplink');
  });

  test('نوع الجهاز مثبَّتٌ «Ubiquiti» (وهو لكلّ جهازٍ غير الضوئيّ) ⇒ الوصفة تقرؤه أيضاً، والثانية بها وحدها', () async {
    api
      ..recipes = [_recipe('tenda')]
      ..device = {'deviceType': 'ubiquiti'};
    final d = await box('tenda');
    expect((await DeviceConfigApi.fetchConfig('u1'))?.deviceType, DeviceKind.ubiquiti);
    expect((await read(d, user: 'u1'))?.peerCount, 7);
    await settle([d]);
    expect([(await read(d, user: 'u1'))?.peerCount, d.hits.join(' ')], [7, 'GET /st']);
  });

  test('نوعٌ مثبَّت وجهازٌ لا يعرفه قارئٌ ولا وصفة ⇒ تُبلَّغ بصمته كغيره — والنانو الذي رُفض دخوله ليس مجهولاً', () async {
    api
      ..recipes = [_recipe('tenda')]
      ..device = {'deviceType': 'ubiquiti'};
    final odd = await box('mini');
    final nano = await FakeCpe((t) {
      t.hit.path == '/' ? t.redirect('/cookiechecker?uri=/') : t.html('', status: 403);
      return true;
    }, server: 'lighttpd/1.4.39').start();
    addTearDown(nano.stop);
    expect([await read(nano, user: 'u1'), await read(odd, user: 'u1')], [null, null]);
    await CpeUnknownReporter.settled;
    expect([for (final f in api.noted) f['title']], ['mini']);
  });

  test('تأخّرت صفحة تأكيده (شبكةٌ بطيئة) ⇒ لا يُبلَّغ مجهولاً، والفحص التالي مباشرةً يقرؤه بوصفته', () async {
    final r = _recipe('tenda');
    ((r['recipe'] as Map)['detect'] as Map)['probe'] = {
      'get': '/ver',
      'all': [{'in': 'body', 're': 'gen-1'}]
    };
    for (final device in [null, {'deviceType': 'ubiquiti'}]) {
      api
        ..recipes = [r]
        ..device = device;
      CpeRecipesStore.reset();
      var slow = true;
      final d = await FakeCpe((t) {
        if (t.hit.path == '/ver' && slow) return false;
        t.hit.path == '/st' ? t.json({'n': 7}) : t.html(switch (t.hit.path) { '/' => '<title>tenda</title>', '/ver' => 'gen-1', _ => '' });
        return true;
      }, server: 'Box-tenda/1').start();
      addTearDown(d.stop);
      final user = 'u-${device == null}';
      expect(await read(d, user: user), isNull);
      slow = false;
      expect((await read(d, user: user))?.peerCount, 7, reason: 'مثبَّت: ${device != null}');
      await CpeUnknownReporter.settled;
      expect(api.noted, isEmpty);
    }
  });

  test('نوعٌ مثبَّت وراوتر Tenda «Web Master» ⇒ قارئه يعرفه كما بلا تثبيت، والفحص الثاني إليه وحده', () async {
    api.device = {'deviceType': 'ubiquiti'};
    final d = await FakeCpe((t) {
      t.redirect('http://${t.hit.headers['host']}/main.html');
      return true;
    }, server: 'Http Server').start();
    addTearDown(d.stop);
    for (final round in [1, 2]) {
      expect(await read(d, user: 'u1'), isNull);
      final why = DeviceProbeApi.issueFor(ip: d.host);
      expect([why?.issue, why?.vendor], [ProbeIssue.needsCredentials, 'tenda'], reason: 'الفحص $round');
      await settle([d]);
    }
    await read(d, user: 'u1');
    expect(d.hits, isEmpty, reason: 'معروفٌ ولا كلمة سرّ له ⇒ لا يُطرق');
  });

  test('أطفأ المالك «الكاشف» ⇒ لا سؤال زائد للجهاز: يُفحص كما قبله', () async {
    Future<List<String>> asked(String rev, Map<String, dynamic>? device) async {
      api
        ..rev = rev
        ..device = device;
      CpeRecipesStore.reset();
      final d = await box('none');
      expect(await read(d, user: 'u-$rev'), isNull);
      for (var n = -1; n != d.hits.length;) {
        n = d.hits.length;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      return [for (final h in d.hits) '${h.method} ${h.path}']..sort();
    }

    for (final device in [null, {'deviceType': 'ubiquiti'}]) {
      final on = await asked('r1', device), off = await asked('off', device);
      expect(on, isNot(off));
      expect(on..remove('GET /'), off, reason: 'سؤال الكاشف وحده هو الفرق');
    }
  });

  test('تحتاج دخولاً ولا اعتماد ⇒ السبب باسم شركتها لا باسم القارئ المدمج', () async {
    api.recipes = [_recipe('tenda', label: 'Tenda AC', login: true)];
    final d = await box('tenda');
    expect(await read(d), isNull);
    final why = DeviceProbeApi.issueFor(ip: d.host);
    expect([why?.issue, why?.vendor, why?.brand], [ProbeIssue.needsCredentials, UbiquitiStatus.recipeVendor, 'Tenda AC']);
    // بلا اسمٍ في الوصفة ⇒ اسم شركتها
    api.recipes = [_recipe('mini', label: '', login: true)];
    CpeRecipesStore.reset();
    final m = await box('mini');
    expect(await read(m), isNull);
    expect(DeviceProbeApi.issueFor(ip: m.host)?.brand, 'mini');
  });

  test('كلمات مرور راوترات TP-Link لا تُعطى لجلسةٍ على جهاز وصفة', () async {
    api
      ..recipes = [_recipe('tenda')]
      ..defaults = {'tplinkUsername': 'admin', 'tplinkPassword': 'tp-secret', 'tprouterPassword': 'router-secret'};
    final d = await box('tenda');
    expect((await read(d))?.peerCount, 7);
    expect(await DeviceProbeApi.resolveTplinkCreds(fallbackIp: d.host), isNull);
  });

  group('النموذج', () {
    UbiquitiStatus status({String kind = 'router'}) => UbiquitiStatus(
          hostname: '', firmware: 'V1', uptimeSeconds: 5, ssid: '', mode: 'router', signalDbm: null, noiseFloorDbm: null, ccqPercent: null, //
          distanceMeters: null, txRateKbps: null, rxRateKbps: null, lanPorts: const [], peerMac: null, peerCount: 3, baseUrl: 'http://h',
          vendor: UbiquitiStatus.recipeVendor, recipeKind: kind, recipeId: 'x.y', brand: 'Tenda',
        );

    test('ليس لأيّ قارئٍ مدمج، ولا أمر ولا نبضة له', () {
      final u = status();
      expect([u.isTplink, u.isTpClassic, u.isTpAgile, u.isTenda, u.isTendaWm, u.isTpCgi, u.isTpMer, u.isTpCgiPlain, u.isMikrotik, u.isMtRouter, u.isReyee],
          everyElement(isFalse));
      expect([RouterOps.canReboot(u.vendor), RouterOps.canWifi(u.vendor), RouterOps.canRename(u.vendor), RouterOps.hasLive(u.vendor)], everyElement(isFalse));
      expect(_builtIn, isNot(contains(UbiquitiStatus.recipeVendor)));
    });

    test('هويّته تبقى في كلّ نسخةٍ منه: الحفظ، والقراءة الحيّة، والسكتر', () {
      for (final kind in ['router', 'radio']) {
        final u = status(kind: kind);
        for (final c in [UbiquitiStatus.fromJson(Map<String, dynamic>.from(jsonDecode(jsonEncode(u.toJson())) as Map)), u.withLive(peerCount: 9), u.withSector(apIp: '1.1.1.1')]) {
          expect([c.isRecipe, c.isRouter, c.recipeKind, c.recipeId, c.brand, c.vendor], [true, kind == 'router', kind, 'x.y', 'Tenda', UbiquitiStatus.recipeVendor]);
        }
        expect(u.lanHealth, 'unknown', reason: 'لا منافذ في الوصفة ⇒ مجهول، لا «مفصول»');
      }
    });
  });
}
