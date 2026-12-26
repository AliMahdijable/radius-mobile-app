// وصفات «الكاشف» من الخادم وبصمات المجهول إليه، أمام خادمٍ وهميّ بطبقة الشبكة الحقيقيّة: من يُسأل ومتى، ما يبقى حين ينقطع،
// وما يزول حين يُطفئه المالك — ثمّ الدورة كاملةً: راوترٌ مجهول ⇒ بصمته ⇒ وصفته ⇒ يُقرأ، بلا تحديثٍ للتطبيق.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/core/net/cpe_fingerprint.dart';
import 'package:rad_mysvcs/core/net/cpe_recipe.dart';
import 'package:rad_mysvcs/core/net/cpe_recipe_engine.dart';
import 'package:rad_mysvcs/services/cpe_recipes_store.dart';
import 'package:rad_mysvcs/services/cpe_unknown_reporter.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/session_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_cpe.dart';

typedef _Store = CpeRecipesStore;
typedef _Reporter = CpeUnknownReporter;

/// غلاف وصفةٍ كما يرسله الخادم.
Map<String, dynamic> _recipe(String id, {int rev = 1, bool enabled = true, bool read = true, int engine = 2, String mark = 'MiniRouter'}) => {
      'id': id, 'rev': rev, 'kind': 'router', 'vendor': 'mini', 'label': 'Mini', //
      'caps': {'enabled': enabled, 'read': read, 'wifi_show': false, 'wifi_set': false, 'reboot': false},
      'recipe': {
        'engine': engine,
        'detect': {'all': [{'in': 'body', 're': mark}]},
        'login': {'type': 'none'},
        'read': [{'get': '/st', 'as': 'st'}],
        'extract': {'clients': {'from': 'st', 'path': r'$.n', 'type': 'int'}},
      }
    };

class _Server implements HttpClientAdapter {
  List<Map<String, dynamic>> recipes = [];
  String rev = 'r1';
  int status = 200, unknownStatus = 200;
  Object? raw; // جسمٌ بدل القائمة
  bool down = false;
  Completer<void>? hold;
  final asked = <RequestOptions>[], noted = <Map<String, dynamic>>[];
  int unknown = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    ResponseBody out(Object? d, int code, {Map<String, List<String>> h = const {}}) =>
        ResponseBody.fromString(d == null ? '' : jsonEncode(d), code, headers: {Headers.contentTypeHeader: ['application/json'], ...h});
    if (o.uri.path == _Reporter.path) {
      unknown++;
      if (down) throw const SocketException('down');
      if (unknownStatus == 200) noted.add(Map<String, dynamic>.from((o.data as Map)['fp'] as Map));
      return out({'success': unknownStatus == 200, 'noted': true}, unknownStatus);
    }
    expect(o.uri.path, _Store.path);
    asked.add(o);
    final h = hold;
    if (h != null) await h.future;
    if (down) throw const SocketException('down');
    if (status != 200) return out({'success': false}, status);
    if (raw != null) return out(raw, 200);
    final tag = '"cpe-$rev"';
    if (o.headers['If-None-Match'] == tag) return out(null, 304, h: {'etag': [tag]});
    return out({'success': true, 'rev': rev, 'recipes': recipes}, 200, h: {'etag': [tag]});
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _Server server;
  late Directory dir;
  var now = DateTime(2026, 12, 26, 4);
  void page(String id) => FlutterSecureStorage.setMockInitialValues({'auth.token': 'tok', 'auth.admin_id': id});
  File file() => File('${dir.path}/cpe_recipes_v1.json');
  Future<List<String>> ids() async => [for (final r in await _Store.ready()) '${r.id}@${r.rev}'];
  /// جلسةٌ جديدة (إعادة تشغيل التطبيق): لا يبقى إلّا القرص.
  void restart() {
    _Store.reset();
    _Reporter.reset();
  }

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null; // الراوتر الوهميّ يُسأل حقيقةً
  });
  setUp(() async {
    page('2251');
    SharedPreferences.setMockInitialValues({});
    now = DateTime(2026, 12, 26, 4);
    server = _Server()..recipes = [_recipe('mini.one')];
    final adapter = ApiClient.dio.httpClientAdapter;
    ApiClient.dio.httpClientAdapter = server;
    addTearDown(() => ApiClient.dio.httpClientAdapter = adapter);
    dir = await Directory.systemTemp.createTemp('cpe_store');
    final oldDir = _Store.dir, oldWait = _Store.firstWait, oldGap = _Reporter.gap;
    _Store.dir = () async => dir;
    _Store.clock = _Reporter.clock = () => now;
    _Reporter.gap = Duration.zero;
    restart();
    addTearDown(() async {
      restart();
      _Store.dir = oldDir;
      _Store.firstWait = oldWait;
      _Store.clock = _Reporter.clock = DateTime.now;
      _Reporter.gap = oldGap;
      Perms.debugReset();
      await dir.delete(recursive: true);
    });
  });

  group('المخزن', () {
    test('ما يُشغَّل وحده: المفعّلة للقراءة، المفهومة كاملةً، وأعلى مراجعةٍ لكلّ معرّف', () async {
      server.recipes = [
        _recipe('mini.one', rev: 2), _recipe('mini.one', rev: 5), _recipe('mini.one', rev: 3), //
        _recipe('mini.off', enabled: false), _recipe('mini.blind', read: false), _recipe('mini.future', engine: 99),
        {'id': 'broken'},
      ];
      expect(_Store.recipes, isEmpty, reason: 'الآن بلا انتظار');
      expect([await ids(), _Store.recipes.length, _Store.collecting], [['mini.one@5'], 1, true]);
      expect(server.asked.length, 1);
    });

    test('طلباتٌ معاً = طلبٌ واحد، ولا يُعاد قبل موعده؛ وبعده بالبصمة ⇒ 304 يُبقي القائمة', () async {
      await Future.wait([for (var i = 0; i < 5; i++) _Store.ready()]);
      now = now.add(_Store.freshFor - const Duration(seconds: 1));
      await ids();
      expect([server.asked.length, server.asked.single.headers['If-None-Match']], [1, null]);
      now = now.add(const Duration(seconds: 1));
      expect(await ids(), ['mini.one@1']);
      await pumpEventQueue();
      expect([server.asked.length, server.asked.last.headers['If-None-Match']], [2, '"cpe-r1"']);
      expect(await ids(), ['mini.one@1']);
      // مراجعةٌ جديدة تحلّ محلّ القديمة
      server
        ..rev = 'r2'
        ..recipes = [_recipe('mini.one', rev: 2), _recipe('mini.two')];
      now = now.add(_Store.freshFor);
      await ids();
      await pumpEventQueue();
      expect(await ids(), ['mini.one@2', 'mini.two@1']);
    });

    test('بلا شبكة بعد إعادة التشغيل: المحفوظ يخدم — لصفحته وحدها، ولأسبوعٍ من آخر تأكيد', () async {
      await ids();
      server.down = true;
      restart();
      expect(await ids(), ['mini.one@1']);
      expect(_Store.collecting, isTrue);
      restart();
      page('9');
      expect([await ids(), _Store.collecting], [isEmpty, false], reason: 'صفحةٌ أخرى');
      page('2251');
      now = now.add(_Store.keepFor);
      restart();
      expect(await ids(), ['mini.one@1']);
      now = now.add(const Duration(minutes: 1));
      restart();
      expect(await ids(), isEmpty, reason: 'أقدم من أسبوع');
      now = DateTime(2026, 12, 25);
      restart();
      expect(await ids(), isEmpty, reason: 'ساعة الهاتف رجعت: عمرٌ غير معروف');
    });

    test('304 بجلسةٍ جديدة: القائمة من القرص، ويتجدّد عمرها', () async {
      await ids();
      now = now.add(const Duration(days: 6));
      restart();
      expect(await ids(), ['mini.one@1']);
      expect(server.asked.last.headers['If-None-Match'], '"cpe-r1"');
      await pumpEventQueue();
      expect(DateTime.parse((jsonDecode(await file().readAsString()) as Map)['at'] as String), now);
    });

    test('ملفٌّ معطوبٌ أو من إصدارٍ آخر = لا محفوظ، والخادم يعيده', () async {
      await ids();
      final good = await file().readAsString();
      for (final bad in ['{', '[]', good.replaceFirst('"v":1', '"v":2'), good.replaceFirst('"recipes":[', '"recipes":7,"x":[')]) {
        await file().writeAsString(bad);
        server.down = true;
        restart();
        expect(await ids(), isEmpty, reason: bad.substring(0, 1));
        server.down = false;
        restart();
        expect(await ids(), ['mini.one@1']);
      }
    });

    test('المالك أطفأ الميزة ⇒ لا وصفة ولا بصمات، ولو أُعيد التشغيل بلا شبكة', () async {
      await ids();
      server
        ..rev = 'off'
        ..recipes = [];
      now = now.add(_Store.freshFor);
      await ids();
      await pumpEventQueue();
      expect([await ids(), _Store.collecting], [isEmpty, false]);
      server.down = true;
      restart();
      expect([await ids(), _Store.collecting], [isEmpty, false]);
    });

    test('رفضٌ صريح (403 أو خادمٌ بلا الميزة) ⇒ لا وصفة ولا محفوظ، ولا يُسأل ساعة', () async {
      for (final code in [403, 404]) {
        server.status = 200;
        restart();
        await ids();
        expect(file().existsSync(), isTrue);
        server
          ..status = code
          ..asked.clear();
        restart();
        expect([await ids(), _Store.collecting, file().existsSync()], [isEmpty, false, false], reason: '$code');
        now = now.add(_Store.refusedFor - const Duration(seconds: 1));
        await ids();
        expect(server.asked.length, 1);
        now = now.add(const Duration(seconds: 1));
        await ids();
        await pumpEventQueue();
        expect(server.asked.length, 2);
      }
    });

    test('عطل خادمٍ أو انقطاعٌ أو جسمٌ ليس قائمة ⇒ تبقى القائمة ويُعاد بعد عشر دقائق؛ و409 بعد ساعة', () async {
      await ids();
      for (final (label, wait, break_) in <(String, Duration, void Function())>[
        ('500', _Store.freshFor, () => server.status = 500),
        ('409', _Store.refusedFor, () => server.status = 409),
        ('صفحة تسجيل شبكة', _Store.freshFor, () => server.raw = '<html>'),
        ('success false', _Store.freshFor, () => server.raw = {'success': false, 'recipes': <Object>[]}),
        ('بلا قائمة', _Store.freshFor, () => server.raw = {'success': true}),
      ]) {
        server
          ..status = 200
          ..raw = null;
        restart();
        expect(await ids(), ['mini.one@1']);
        break_();
        now = now.add(_Store.freshFor);
        server.asked.clear();
        await ids();
        await pumpEventQueue();
        expect(server.asked.isNotEmpty, isTrue, reason: label);
        expect([await ids(), _Store.collecting], [['mini.one@1'], true], reason: label);
        server.asked.clear();
        now = now.add(wait - const Duration(seconds: 1));
        await ids();
        expect(server.asked, isEmpty, reason: label);
        now = now.add(const Duration(seconds: 1));
        await ids();
        await pumpEventQueue();
        expect(server.asked, isNotEmpty, reason: label);
      }
    });

    test('خادمٌ بطيء: أوّل قراءةٍ تنتظره قليلاً ثمّ تُخدم بالمحفوظ، وما بعدها لا ينتظر، وجوابه المتأخّر يصل', () async {
      await ids();
      restart();
      _Store.firstWait = const Duration(milliseconds: 80);
      server
        ..hold = Completer<void>()
        ..rev = 'r2'
        ..recipes = [_recipe('mini.two')];
      final sw = Stopwatch()..start();
      expect(await ids(), ['mini.one@1']);
      expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(75));
      now = now.add(const Duration(milliseconds: 80));
      sw.reset();
      expect(await ids(), ['mini.one@1']);
      expect(sw.elapsedMilliseconds, lessThan(60), reason: 'الانتظار مرّةٌ واحدة لا لكلّ جهاز');
      server.hold!.complete();
      await pumpEventQueue();
      expect(await ids(), ['mini.two@1']);
    });

    test('تبديل الصفحة والطلب جارٍ: جواب السابقة لا يدخل ولا يُحفظ', () async {
      server.hold = Completer<void>();
      final late_ = _Store.ready();
      await pumpEventQueue();
      expect(server.asked.length, 1);
      restart();
      page('9');
      server.hold!.complete();
      expect(await late_, isEmpty);
      await pumpEventQueue();
      expect(file().existsSync(), isFalse);
      server.hold = null;
      expect(await ids(), ['mini.one@1']);
      expect([server.asked.length, (jsonDecode(await file().readAsString()) as Map)['page']], [2, '9']);
    });

    test('موظّفٌ بلا أيّ صلاحيّةٍ للأجهزة لا يَسأل؛ وبواحدةٍ منها يسأل', () async {
      Perms.debugSet(isEmployee: true, permissions: {'subscribers.view': true});
      expect(await ids(), isEmpty);
      expect(server.asked, isEmpty);
      Perms.debugSet(isEmployee: true, permissions: {'devices.monitor': true});
      expect(await ids(), ['mini.one@1']);
    });

    test('«كل الشركات»: يُسأل للشركة المفتوحة صراحةً ولو كان الفحص بنطاق شركةٍ أخرى', () async {
      await CompanyRoute.run('c0123456789ab', () async => ids());
      expect([server.asked.single.extra['companyOpen'], server.asked.single.headers['x-company-key']], [true, null]);
    });
  });

  group('بصمة المجهول', () {
    CpeLook seen(String body, {CpeRecipe? recipe, bool page = true, CpeMiss? miss = CpeMiss.none}) =>
        (recipe: recipe, page: page ? CpeHello(status: 200, headers: const {}, body: body) : null, miss: miss);
    CpeLook form(int i) => seen('<form action="/f$i"></form>');
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await pumpEventQueue();
      }
    }

    test('مرّةً لكلّ بصمة، للشركة المفتوحة، وباليوم التالي مرّةً أخرى', () async {
      await ids();
      _Reporter.note(form(1));
      _Reporter.note(form(1));
      _Reporter.note(form(2));
      await settle();
      expect([for (final f in server.noted) (f['marks'] as List).single], ['form/f1', 'form/f2']);
      expect(server.noted.first, CpeFingerprint.of(form(1).page!, miss: CpeMiss.none));
      _Reporter.note(form(2));
      await settle();
      expect(server.noted.length, 2);
      now = now.add(const Duration(days: 1));
      _Reporter.note(form(2));
      await settle();
      expect(server.noted.length, 3);
    });

    test('لا تُرسل لمن عُرفت وصفته، ولا لمن لم يردّ، ولا قبل أن تُعرف القائمة', () async {
      _Reporter.note(form(1));
      await settle();
      expect(server.unknown, 0, reason: 'بلا قائمةٍ لا يُقال «مجهول»');
      await ids();
      _Reporter.note(seen('x', recipe: _Store.recipes.single, miss: null));
      _Reporter.note(seen('', page: false, miss: CpeMiss.silent));
      await settle();
      expect(server.unknown, 0);
      _Reporter.note(form(1));
      await settle();
      expect(server.unknown, 1);
    });

    test('رفض الخادم ⇒ ساعةٌ بلا محاولة؛ وعطله أو الانقطاع ⇒ عشر دقائق — وما في الطابور يعود بفحصٍ لاحق', () async {
      await ids();
      for (final (label, quiet, on, off) in <(String, Duration, void Function(), void Function())>[
        ('403', _Reporter.refusedFor, () => server.unknownStatus = 403, () => server.unknownStatus = 200),
        ('500', _Reporter.quietFor, () => server.unknownStatus = 500, () => server.unknownStatus = 200),
        ('انقطاع', _Reporter.quietFor, () => server.down = true, () => server.down = false),
      ]) {
        _Reporter.reset();
        server
          ..unknown = 0
          ..noted.clear();
        on();
        for (var i = 0; i < 4; i++) {
          _Reporter.note(form(i));
        }
        // طبقة الشبكة تعيد المنقطع مرّةً أو اثنتين — العدّ على ما بعدها
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        await settle();
        final tries = server.unknown;
        expect(tries, inInclusiveRange(1, 3), reason: label);
        off();
        _Reporter.note(form(1));
        await settle();
        expect(server.unknown, tries, reason: '$label: ساكت');
        now = now.add(quiet + const Duration(seconds: 1));
        for (var i = 0; i < 4; i++) {
          _Reporter.note(form(i));
        }
        await settle();
        expect(server.noted.length, 4, reason: label);
      }
    });

    test('سقفٌ يوميّ، وتبديل الصفحة يُفرغ الطابور', () async {
      await ids();
      for (var i = 0; i < _Reporter.maxPerDay + 20; i++) {
        _Reporter.note(form(i));
      }
      for (var i = 0; i < 30; i++) {
        await settle();
      }
      expect(server.noted.length, _Reporter.maxPerDay);
      _Reporter.reset();
      server.noted.clear();
      _Reporter.gap = const Duration(milliseconds: 60);
      for (var i = 0; i < 5; i++) {
        _Reporter.note(form(i));
      }
      await settle();
      _Reporter.reset();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(server.noted.length, 1);
    });
  });

  test('الخروج أو تبديل الصفحة: لا وصفة ولا رفضُ جهازٍ ولا بصمةٌ منتظرة تعبر لمن بعدها', () async {
    final d = await FakeCpe((t) {
      t.hit.path == '/login' ? t.html('bad') : t.html('MiniRouter');
      return null;
    }).start();
    addTearDown(d.stop);
    final locked = CpeRecipe.parse(_recipe('mini.one')
      ..['recipe']['login'] = {'type': 'form', 'post': '/login', 'body': 'p={p}', 'ok': {'cookie': true}, 'reject': {'in': 'body', 're': 'bad'}})!;
    await ids();
    _Reporter.gap = const Duration(milliseconds: 80);
    for (final p in ['/a', '/b']) {
      _Reporter.note((recipe: null, page: CpeHello(status: 200, headers: const {}, body: '<form action="$p"></form>'), miss: CpeMiss.none));
    }
    expect(await CpeRecipeEngine.readOnce(d.host, locked, 'x'), isNull);
    expect(CpeRecipeEngine.lastIssue(d.host)?.issue, CpeIssue.rejected);
    await SessionManager.clearAllSessionData(unregisterFcm: false);
    expect(CpeRecipeEngine.lastIssue(d.host), isNull);
    expect(_Store.collecting, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(server.noted.length, 1, reason: 'الثانية كانت تنتظر دورها');
  });

  test('الدورة كاملة: راوترٌ مجهول ⇒ بصمته تصل ⇒ وصفته تُنشر ⇒ يُقرأ، بلا تحديثٍ للتطبيق', () async {
    final d = await FakeCpe((t) {
      t.hit.path == '/st' ? t.json({'n': 6}) : t.html('<title>NewBrand R9</title><form action="/doLogin.cgi"></form>');
      return null;
    }).start();
    addTearDown(() async {
      CpeRecipeEngine.reset();
      await d.stop();
    });
    var look = await CpeRecipeEngine.look(d.host, await _Store.ready());
    _Reporter.note(look);
    await pumpEventQueue();
    await pumpEventQueue();
    expect([look.recipe, server.noted.single['title'], server.noted.single['marks']], [null, 'NewBrand R9', ['form/dologin.cgi']]);

    server
      ..rev = 'r2'
      ..recipes = [_recipe('mini.one'), _recipe('newbrand.r9', mark: 'NewBrand R9')];
    now = now.add(_Store.freshFor);
    await _Store.ready();
    await pumpEventQueue();
    look = await CpeRecipeEngine.look(d.host, _Store.recipes);
    expect(look.recipe?.id, 'newbrand.r9');
    expect((await CpeRecipeEngine.readOnce(d.host, look.recipe!, ''))?.peerCount, 6);
    _Reporter.note(look);
    await pumpEventQueue();
    expect(server.noted.length, 1);
  });
}
