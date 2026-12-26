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
  Completer<void>? hold, holdUnknown;
  final asked = <RequestOptions>[], noted = <Map<String, dynamic>>[];
  int unknown = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    ResponseBody out(Object? d, int code, {Map<String, List<String>> h = const {}}) =>
        ResponseBody.fromString(d == null ? '' : jsonEncode(d), code, headers: {Headers.contentTypeHeader: ['application/json'], ...h});
    if (o.uri.path == _Reporter.path) {
      unknown++;
      final h = holdUnknown;
      if (h != null) await h.future;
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
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 1000 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(done(), isTrue);
  }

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
    ApiClient.dio.httpClientAdapter = server; // لا يُعاد الحقيقيّ بعد الاختبار: طلبٌ متأخّر من فحصه كان يصل الخادم الحيّ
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

    test('القراءة بلا انتظارٍ تجلب بالخلفيّة: فارغةٌ الآن، وتصل وحدها بلا أن يُنتظر الخادم', () async {
      expect([_Store.recipes, _Store.collecting], [isEmpty, false]);
      await _Store.settled;
      expect([[for (final r in _Store.recipes) r.id], server.asked.length], [['mini.one'], 1]);
    });

    test('طلباتٌ معاً = طلبٌ واحد، ولا يُعاد قبل موعده؛ وبعده بالبصمة ⇒ 304 يُبقي القائمة', () async {
      await Future.wait([for (var i = 0; i < 5; i++) _Store.ready()]);
      now = now.add(_Store.freshFor - const Duration(seconds: 1));
      await ids();
      await _Store.settled;
      expect([server.asked.length, server.asked.single.headers['If-None-Match']], [1, null]);
      now = now.add(const Duration(seconds: 1));
      expect(await ids(), ['mini.one@1']);
      await _Store.settled;
      expect([server.asked.length, server.asked.last.headers['If-None-Match']], [2, '"cpe-r1"']);
      expect(await ids(), ['mini.one@1']);
      // مراجعةٌ جديدة تحلّ محلّ القديمة
      server
        ..rev = 'r2'
        ..recipes = [_recipe('mini.one', rev: 2), _recipe('mini.two')];
      now = now.add(_Store.freshFor);
      await ids();
      await _Store.settled;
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
      await _Store.settled;
      expect(DateTime.parse((jsonDecode(await file().readAsString()) as Map)['at'] as String), now);
    });

    test('القرص يُقرأ مرّةً بالجلسة: ما أكّده الخادم فيها لا يتبدّل بما عليه', () async {
      expect(await ids(), ['mini.one@1']);
      await _Store.settled;
      final j = jsonDecode(file().readAsStringSync()) as Map;
      file().writeAsStringSync(jsonEncode({...j, 'recipes': [_recipe('mini.disk')]}));
      server.down = true;
      now = now.add(_Store.freshFor);
      await _Store.ready();
      await _Store.settled;
      expect([await ids(), server.asked.length > 1], [['mini.one@1'], true]);
    });

    test('ملفٌّ معطوبٌ أو من إصدارٍ آخر = لا محفوظ، والخادم يعيده', () async {
      await ids();
      final good = await file().readAsString();
      for (final bad in [
        '{', '[]', good.replaceFirst('"v":1', '"v":2'), good.replaceFirst('"recipes":[', '"recipes":7,"x":['), //
        good.replaceFirst('"etag":', '"etag":5,"x":'),
      ]) {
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
      await _Store.settled;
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
        await _Store.settled;
        expect(server.asked.length, 1);
        now = now.add(const Duration(seconds: 1));
        await ids();
        await _Store.settled;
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
        await _Store.settled;
        expect(server.asked.isNotEmpty, isTrue, reason: label);
        expect([await ids(), _Store.collecting], [['mini.one@1'], true], reason: label);
        server.asked.clear();
        now = now.add(wait - const Duration(seconds: 1));
        await ids();
        await _Store.settled;
        expect(server.asked, isEmpty, reason: label);
        now = now.add(const Duration(seconds: 1));
        await ids();
        await _Store.settled;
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
      _Store.firstWait = const Duration(minutes: 5); // لو انتظر ثانيةً لعلق هنا: الانتظار مرّةٌ واحدة لا لكلّ جهاز
      expect(await ids(), ['mini.one@1']);
      server.hold!.complete();
      await _Store.settled;
      expect(await ids(), ['mini.two@1']);
    });

    test('تبديل الصفحة والطلب جارٍ: التالية تسأل لنفسها فوراً، وجواب السابقة لا يدخل ولا يُحفظ', () async {
      final first = server.hold = Completer<void>();
      final before = _Store.ready();
      await until(() => server.asked.isNotEmpty);
      restart();
      page('9');
      server.hold = null;
      expect(await ids(), ['mini.one@1'], reason: 'لا تنتظر طلب السابقة');
      server.recipes = [_recipe('mini.old')];
      first.complete();
      await before;
      expect([await ids(), server.asked.length], [['mini.one@1'], 2]);
      final saved = jsonDecode(await file().readAsString()) as Map;
      expect([saved['page'], '${saved['recipes']}'.contains('mini.old')], ['9', false]);
    });

    test('تبديل الصفحة والقرص يُقرأ ⇒ السابقة لا تسأل الخادم أصلاً', () async {
      final gate = Completer<void>(), open = _Store.dir;
      _Store.dir = () async {
        await gate.future;
        return dir;
      };
      unawaited(_Store.ready());
      final before = _Store.settled;
      await pumpEventQueue();
      restart();
      _Store.dir = open;
      page('9');
      expect(await ids(), ['mini.one@1']);
      gate.complete();
      await before;
      expect(server.asked.length, 1);
    });

    test('تبديل الصفحة وطلب السابقة انقطع بعده ⇒ التالية تسأل فوراً، لا بعد مهلة السابقة', () async {
      final first = server.hold = Completer<void>();
      unawaited(_Store.ready());
      final before = _Store.settled;
      await until(() => server.asked.isNotEmpty);
      restart();
      page('9');
      server
        ..hold = null
        ..down = true;
      first.complete();
      await before;
      server.down = false;
      expect(await ids(), ['mini.one@1']);
    });

    test('موظّفٌ بلا أيّ صلاحيّةٍ للأجهزة لا يَسأل؛ وبواحدةٍ منها يسأل', () async {
      Perms.debugSet(isEmployee: true, permissions: {'subscribers.view': true});
      expect(await ids(), isEmpty);
      await _Store.settled;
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
    var devices = 0;
    CpeLook seen(String body,
            {int status = 200, Map<String, String> headers = const {}, CpeRecipe? recipe, bool page = true, CpeMiss? miss = CpeMiss.none, Future<CpeHello?> Function(String to)? open}) =>
        (recipe: recipe, page: page ? CpeHello(status: status, headers: headers, body: body, host: '10.0.0.${devices++}', open: open) : null, miss: miss);
    CpeLook form(int i) => seen('<form action="/f$i"></form>'); // جهازٌ آخر كلّ مرّة

    test('مرّةً لكلّ بصمة، للشركة المفتوحة، وباليوم التالي مرّةً أخرى', () async {
      await ids();
      _Reporter.note(form(1));
      _Reporter.note(form(1));
      _Reporter.note(form(2));
      await _Reporter.settled;
      expect([for (final f in server.noted) (f['marks'] as List).single], ['form/f1', 'form/f2']);
      expect(server.noted.first, CpeFingerprint.of([form(1).page!], miss: CpeMiss.none));
      _Reporter.note(form(2));
      await _Reporter.settled;
      expect(server.noted.length, 2);
      now = now.add(const Duration(days: 1));
      _Reporter.note(form(2));
      await _Reporter.settled;
      expect(server.noted.length, 3);
    });

    test('لا تُرسل لمن عُرفت وصفته، ولا لمن لم يردّ، ولا قبل أن تُعرف القائمة', () async {
      _Reporter.note(form(1));
      await _Reporter.settled;
      expect(server.unknown, 0, reason: 'بلا قائمةٍ لا يُقال «مجهول»');
      await ids();
      _Reporter.note(seen('x', recipe: _Store.recipes.single, miss: null));
      _Reporter.note(seen('', page: false, miss: CpeMiss.silent));
      await _Reporter.settled;
      expect(server.unknown, 0);
      _Reporter.note(form(1));
      await _Reporter.settled;
      expect(server.unknown, 1);
    });

    test('لم يكتمل سؤاله (صفحة التأكيد لم تصل) ⇒ ليس مجهولاً، ولا يُحسب أنّه سُئل: يُبلَّغ حين يكتمل', () async {
      await ids();
      final slow = form(1);
      _Reporter.note((recipe: null, page: slow.page, miss: CpeMiss.unsure));
      await _Reporter.settled;
      expect(server.unknown, 0);
      _Reporter.note(slow);
      await _Reporter.settled;
      expect(server.unknown, 1);
    });

    test('جهازٌ له قارئٌ مدمج ولم يُقرأ (كلمة مروره غلط) ليس مجهولاً ⇒ لا يُبلَّغ عنه ولا تُفتح له صفحةٌ أخرى — وما يشبهه يُبلَّغ', () async {
      await ids();
      const login = '<form action="/in"><input type="text" name="username"><input type="password" name="password"></form>';
      const huawei = '<input type="text" id="txt_Username"><input type="password" id="txt_Password">';
      final opened = <String>[];
      void look(String body, {int status = 200, Map<String, String> headers = const {}, String then = ''}) =>
          _Reporter.note(seen(body, status: status, headers: headers, open: (to) async {
            opened.add(to);
            return CpeHello(status: 200, headers: const {}, body: then, path: to);
          }));
      // كما ردّت أجهزةٌ حقيقيّة: airOS ‏5/6 ثمّ 8، هواوي، ZTE، ميكروتك
      look('', status: 302, headers: {'server': 'lighttpd/1.4.39', 'location': '/cookiechecker?uri=/'});
      look('<title>Ubiquiti</title><script src="/main.js"></script>');
      look(huawei);
      look('<title>D401</title>$login', headers: {'server': 'Mini web server 1.0 ZTE corp 2005.'});
      look('<title>RouterOS router configuration page</title>$login');
      await _Reporter.settled;
      expect([server.unknown, opened], [0, isEmpty]);
      look('<script>location="/login.asp"</script>', then: huawei);
      await _Reporter.settled;
      expect([server.unknown, opened], [0, ['/login.asp']], reason: 'عُرف من صفحة دخوله');
      look('<title>Login</title>$login', headers: {'server': 'Boa/0.93.15'});
      look('<title>Cudy</title>$login', headers: {'server': 'lighttpd/1.4.39'});
      await _Reporter.settled;
      expect([for (final f in server.noted) f['title']], ['Login', 'Cudy']);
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
        await _Reporter.settled; // طبقة الشبكة تعيد المنقطع مرّةً أو اثنتين — العدّ على ما بعدها
        final tries = server.unknown;
        expect(tries, inInclusiveRange(1, 3), reason: label);
        off();
        now = now.add(quiet - const Duration(seconds: 1));
        _Reporter.note(form(1));
        await _Reporter.settled;
        expect(server.unknown, tries, reason: '$label: ساكت');
        now = now.add(const Duration(seconds: 2));
        for (var i = 1; i < 5; i++) {
          _Reporter.note(form(i * 11));
        }
        await _Reporter.settled;
        expect([for (final f in server.noted) (f['marks'] as List).single], ['form/f11', 'form/f22', 'form/f33', 'form/f44'], reason: label);
      }
    });

    test('راوترٌ يحوّل: صفحة دخوله تُفتح مرّةً باليوم لكلّ جهاز — ولا تضيع إن رُفضت', () async {
      final d = await FakeCpe((t) {
        t.hit.path == '/' ? t.redirect('/login.html') : t.html('<title>R9</title><form action="/auth"><input type="password" name="p"></form>');
        return null;
      }).start();
      addTearDown(d.stop);
      final look = await CpeRecipeEngine.look(d.host, await _Store.ready());
      Future<int> opened() async {
        _Reporter.note(look);
        await _Reporter.settled;
        return d.count('/login.html');
      }

      server.unknownStatus = 500;
      expect(await opened(), 1);
      server.unknownStatus = 200;
      expect([await opened(), server.noted], [1, isEmpty], reason: 'ساكت');
      now = now.add(_Reporter.quietFor + const Duration(seconds: 1));
      expect([await opened(), server.noted.single['title'], server.noted.single['marks']], [2, 'R9', ['go/login.html', 'form/auth', 'pass/p']]);
      expect(await opened(), 2);
      now = now.add(const Duration(days: 1));
      expect([await opened(), server.noted.length], [3, 2]);
      expect(d.count('/'), 1);
    });

    test('الأجهزة التي تُفتح صفحاتها باليوم معدودة، وما تعطّل منها لا يوقف ما بعده', () async {
      await ids();
      var opened = 0;
      _Reporter.note(seen('<meta http-equiv="refresh" content="0;url=/x">', open: (_) => throw StateError('x')));
      for (var i = 0; i < _Reporter.maxDevices + 5; i++) {
        _Reporter.note(seen('<meta http-equiv="refresh" content="0;url=/login">', open: (to) async {
          opened++;
          return null;
        }));
      }
      await _Reporter.settled;
      expect([opened, server.noted.length], [_Reporter.maxDevices - 1, 1]);
    });

    test('تبديل الصفحة وصفحة الدخول تُفتح ⇒ لا تُرسل، والتالية تُرسل لنفسها', () async {
      await ids();
      final hold = Completer<CpeHello?>(), same = form(3);
      _Reporter.note(same);
      await _Reporter.settled;
      _Reporter.note(seen('<meta http-equiv="refresh" content="0;url=/login">', open: (_) => hold.future));
      final old = _Reporter.settled;
      _Reporter.reset();
      _Reporter.note(same);
      hold.complete(null);
      await old;
      await _Reporter.settled;
      expect([for (final f in server.noted) (f['marks'] as List).single], ['form/f3', 'form/f3']);
    });

    test('تبديل الصفحة وبصمة السابقة بالطريق ثمّ رُفضت ⇒ لا تُسكت التالية', () async {
      await ids();
      final hold = server.holdUnknown = Completer<void>();
      _Reporter.note(form(1));
      await until(() => server.unknown == 1);
      final old = _Reporter.settled;
      _Reporter.reset();
      server.holdUnknown = null;
      _Reporter.note(form(2));
      await _Reporter.settled;
      server.unknownStatus = 403;
      hold.complete();
      await old;
      server.unknownStatus = 200;
      _Reporter.note(form(3));
      await _Reporter.settled;
      expect([for (final f in server.noted) (f['marks'] as List).single], ['form/f2', 'form/f3']);
    });

    test('سقفٌ يوميّ، وتبديل الصفحة يُفرغ الطابور', () async {
      await ids();
      for (var i = 0; i < _Reporter.maxPerDay + 20; i++) {
        _Reporter.note(form(i));
      }
      await _Reporter.settled;
      expect(server.noted.length, _Reporter.maxPerDay);
      _Reporter.reset();
      server.noted.clear();
      _Reporter.gap = const Duration(milliseconds: 400);
      for (var i = 0; i < 5; i++) {
        _Reporter.note(form(i));
      }
      final sending = _Reporter.settled;
      await until(() => server.noted.isNotEmpty);
      _Reporter.reset();
      _Reporter.note(form(7));
      _Reporter.note(form(8));
      await sending;
      await _Reporter.settled;
      expect([for (final f in server.noted) (f['marks'] as List).single], ['form/f0', 'form/f7', 'form/f8'], reason: 'مرسلٌ واحد: لا بقيّة السابقة ولا تكرار');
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
    expect(await CpeRecipeEngine.readOnce(d.host, locked, 'x'), isNull);
    expect(CpeRecipeEngine.lastIssue(d.host)?.issue, CpeIssue.rejected);
    _Reporter.gap = const Duration(seconds: 1);
    for (final p in ['/a', '/b']) {
      _Reporter.note((recipe: null, page: CpeHello(status: 200, headers: const {}, body: '<form action="$p"></form>', host: p), miss: CpeMiss.none));
    }
    final sending = _Reporter.settled;
    await until(() => server.noted.isNotEmpty);
    await SessionManager.clearAllSessionData(unregisterFcm: false);
    expect(CpeRecipeEngine.lastIssue(d.host), isNull);
    expect(_Store.collecting, isFalse);
    await sending;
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
    await _Reporter.settled;
    expect([look.recipe, server.noted.single['title'], server.noted.single['marks']], [null, 'NewBrand R9', ['form/dologin.cgi']]);

    server
      ..rev = 'r2'
      ..recipes = [_recipe('mini.one'), _recipe('newbrand.r9', mark: 'NewBrand R9')];
    now = now.add(_Store.freshFor);
    await _Store.ready();
    await _Store.settled;
    look = await CpeRecipeEngine.look(d.host, _Store.recipes);
    expect(look.recipe?.id, 'newbrand.r9');
    expect((await CpeRecipeEngine.readOnce(d.host, look.recipe!, ''))?.peerCount, 6);
    _Reporter.note(look);
    await _Reporter.settled;
    expect(server.noted.length, 1);
  });
}
