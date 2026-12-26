// بصمة الراوتر المجهول: تكفي لكتابة وصفةٍ له (إلى أين يحوّل، نموذج دخوله، آليّته وشركته)، ثابتةٌ بين أجهزة الموديل، ولا تحمل شيئاً
// يخصّ صاحبه — وكلّ ما فيها يقبله الخادم كما هو. ومن يحوّل زائره تُفتح صفحة دخوله عليه نفسه، بلا دخول.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/net/cpe_fingerprint.dart';
import 'package:rad_mysvcs/core/net/cpe_recipe_engine.dart';

import 'support/fake_cpe.dart';

CpeHello _page(String body, {int status = 200, Map<String, String> headers = const {}, int port = 80, bool tls = false}) =>
    CpeHello(status: status, headers: headers, body: body, port: port, tls: tls);
Map<String, Object> _fp(String body, {int status = 200, Map<String, String> headers = const {}}) =>
    CpeFingerprint.of([_page(body, status: status, headers: headers)])!;
List<Object?> _marks(Map<String, Object> fp) => fp['marks'] as List? ?? const [];

const _login = '''
<!DOCTYPE html><html><head><title>Wireless &amp; Router</title><meta name="generator" content="WebUI 2.1">
<script src="/js/jquery.min.js?v=20260118"></script><script src="js/md5.js"></script></head>
<body><!-- <form action="/old"> --><form name="login" method="post" action="/login/Auth">
<input type="hidden" name="token" value="SECRET-TOKEN-1"><input type="text" name="username" value="ahmed.ali">
<input type="password" id="login-password" name="password"></form>
<p>Call 07701234567</p><script>var modelName = "AC1200 V3"; if (a > 1) { location.href = "/index.html?x=1"; }</script></body></html>''';

void main() {
  test('صفحة دخولٍ كاملة: كلّ ما يلزم الوصفة، بأسمائه', () {
    final fp = _fp(_login, headers: {'server': 'Http Server'});
    expect([fp['status'], fp['port'], fp['tls'], fp['server'], fp['title'], fp['generator'], fp['reason']],
        [200, 80, false, 'Http Server', 'Wireless & Router', 'WebUI 2.1', 'no_match']);
    expect(_marks(fp), ['go/index.html', 'form/login/auth', 'pass/password', 'user/username', 'model/ac1200-v3', 'md5', 'js/jquery.min.js', 'js/md5.js']);
    expect(fp['body_sha'], matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(CpeFingerprint.of([_page(_login)], miss: CpeMiss.tie)!['reason'], 'tie');
    expect([CpeFingerprint.of([_page('', port: 8443, tls: true)])!['port'], CpeFingerprint.of([_page('', tls: true)])!['tls']], [8443, true]);
  });

  test('لا شيء يخصّ صاحبه: لا قيمة حقلٍ ولا نصّ ولا تعليق ولا رمز ولا عنوان', () {
    final fp = _fp(
        '$_login<a href="http://10.20.30.40/x">me</a>',
        headers: {
          'server': 'srv 10.20.30.40 AA:BB:CC:DD:EE:FF a1b2c3d4e5f6 SN12345678 me@mail.com',
          'location': 'http://10.20.30.40:8080/cgi-bin/luci/;stok=a1b2c3d4e5f60718/web?user=ahmed',
          'www-authenticate': 'Digest realm="Router 07701234567", nonce="abcdef0123456789", algorithm=MD5, qop="auth"',
        });
    expect(fp['server'], 'srv ‹ip› ‹mac› ‹hex› SN‹n› ‹email›');
    expect([fp['location'], fp['realm'], fp['www_auth']], ['/cgi-bin/luci/;stok=/web', 'Router ‹n›', 'digest md5']);
    final all = jsonEncode(fp);
    for (final secret in ['ahmed', 'SECRET', '0770', '10.20', 'BB:CC', 'a1b2c3', 'abcdef01', 'Call', '/old', 'mail.com']) {
      expect(all, isNot(contains(secret)));
    }
  });

  test('جهازان من الموديل نفسه بصمةٌ واحدة: الرموز وأرقام البناء والمضيف لا تفرّقهما — وبنيةٌ أخرى تفرّق', () {
    String page(String host, String tok, String build, {String more = ''}) =>
        '<title>R</title><script src="http://$host/lib/app.$tok.js?_=$build"></script><script src="/v/$build/m.js"></script>'
        '<form action="/cgi-bin/luci/;stok=$tok/login"><input type="password" name="p" value="$tok">$more</form><p>$host $build</p>';
    final a = _fp(page('10.0.0.1', '3f2a9c1b77', '20260118')), b = _fp(page('10.9.8.7', '77aa00bb12cc', '20251201'));
    expect(a, b);
    expect(CpeFingerprint.key(a), CpeFingerprint.key(b));
    final c = _fp(page('10.0.0.1', '3f2a9c1b77', '20260118', more: '<input name="captcha">'));
    expect(c['body_sha'], isNot(a['body_sha']));
    expect(CpeFingerprint.key(c), isNot(CpeFingerprint.key(a)));
    // السبب ليس من شكل الجهاز
    expect(CpeFingerprint.key({...a, 'reason': 'tie'}), CpeFingerprint.key(a));
    expect(CpeFingerprint.key({for (final k in a.keys.toList().reversed) k: a[k]!}), CpeFingerprint.key(a));
  });

  test('رقم بناءٍ من ٦ أو ٧ أرقام باسم الملفّ لا يفرّق (صفحات «WEB» الحقيقيّة: color.6636804.less وcolor.560677.less)', () {
    Map<String, Object> of(String n) => _fp('<title>WEB</title><link href="style/color.$n.less"><script src="/browserJudge.js"></script>');
    expect(CpeFingerprint.key(of('6636804')), CpeFingerprint.key(of('560677')));
    expect(CpeFingerprint.stable('color.6636804.less v12345'), 'color.n.less v12345', reason: 'والرقم القصير قد يكون موديلاً ⇒ يبقى');
  });

  test('بصمة البناء باسم الملفّ لا تفرّق (١١ راوتراً حقيقيّاً بصفحة «Opening...» كانت خمس بصمات) — والاسم العاديّ يبقى', () {
    Map<String, Object> of(String f) => _fp('<title>Opening...</title><script type="module" src="./assets/$f"></script>');
    const builds = ['index-d3s4zu95.js', 'index-boc1wlnk.js', 'index-pkq-nbbg.js', 'index-c4fo_-kh.js', 'index-bkgx-_mj.js', 'index-BkgXAbMj.js'];
    expect({for (final f in builds) CpeFingerprint.key(of(f))}, hasLength(1));
    expect(_marks(of(builds.first)), ['js/index-x.js']);
    for (final f in ['jquery-security.js', 'app-settings.css', 'login-Password.js', 'jquery-1.8.3.min.js', 'reasy-ui-1.0.3.js', 'b28n_async.js', 'index.js', 'ac-ax3000-5g']) {
      expect(CpeFingerprint.stable(f), f);
    }
  });

  test('ما يكتبه صاحب الجهاز داخل الوسوم لا يفرّق جهازين: القيمة والتلميح والأمر — وأسماء الحقول تفرّق', () {
    String page(String who, {String field = 'ssid'}) => '<form action="/login"><input type="text" name="$field" value="$who" placeholder="$who" '
        'onclick="go(\'$who\')" data-owner="$who"><input type="password" name="p"></form>';
    expect(_fp(page('Ahmed Home')), _fp(page('مكتب النجف')));
    expect(_fp(page('Ahmed Home', field: 'user'))['body_sha'], isNot(_fp(page('Ahmed Home'))['body_sha']));
  });

  test('العنوان أوّل عنوانٍ بالصفحة، والمولّد من وسمه وحده', () {
    final fp = _fp('<html><head><title>AC10</title><meta name="viewport" content="width=device-width"><meta name="author" content="Someone"></head>'
        '<body><svg><title>Eye icon</title></svg></body></html>');
    expect([fp['title'], fp['generator']], ['AC10', null]);
  });

  test('الموديل من متغيّره — لا من ربط الحقول (`ng-model`‏، `v-model`): ذاك اسم حقلٍ لا موديل', () {
    for (final bind in ['ng-model', 'data-ng-model', 'v-model', 'x-model', 'NG-Model']) {
      expect(_marks(_fp('<input type="password" name="p" $bind="username">')), ['pass/p'], reason: bind);
    }
    for (final (code, mark) in [
      ('var model="AC10"', 'ac10'), ("device_model: 'XC220-G3'", 'xc220-g3'), ('"productModel":"HG8145"', 'hg8145'), ('modelDesc = "TL-WR845N"', 'tl-wr845n'),
    ]) {
      expect(_marks(_fp('<script>$code</script>')), contains('model/$mark'), reason: code);
    }
  });

  test('إلى أين تأخذ الصفحةُ صاحبها: meta وسكربت وإطارات', () {
    expect(_marks(_fp('<html><head><meta http-equiv="Refresh" content="0; URL=/cgi-bin/luci/"></head></html>')), ['go/cgi-bin/luci/', 'cgi-bin/luci']);
    expect(_marks(_fp("<script>window.location.replace('/webpages/login.html');</script>")), ['go/webpages/login.html']);
    expect(_marks(_fp('<script>top.location="login.asp"</script>')), ['go/login.asp']);
    expect(_marks(_fp('<frameset><frame src="/userRpm/Top.htm"><frame src="/userRpm/Menu.htm"><frame src="/userRpm/Third.htm"></frameset>')),
        ['frame/userrpm/top.htm', 'frame/userrpm/menu.htm', 'userrpm']);
  });

  test('صفحةٌ لا وسوم فيها تُسمّى بشكلها — ولا تبقى بصمةٌ بلا إشارة', () {
    expect([for (final b in ['', '  \n', '{"a":1}', '[1]', 'hello 07701234567']) _marks(_fp(b))], [
      ['empty'], ['empty'], ['json'], ['json'], ['text'], //
    ]);
    expect(_fp('hello').containsKey('body_sha'), isFalse);
    expect(CpeFingerprint.of([_page('', status: 99)]), isNull);
    expect(CpeFingerprint.of([_page('', status: 600)]), isNull);
  });

  test('اسم الراوتر الذي سمّاه صاحبه لا يُؤخذ من عنوان LuCI، وعنوانٌ بلا إغلاق ليس عنواناً', () {
    expect(_fp('<title>بيت-أحمد - Overview - LuCI</title>')['title'], 'LuCI');
    expect(_fp('<title>Broken <body>private text')['title'], isNull);
    expect(_fp('<title><script>x</script> A1\n  B2 </title>')['title'], 'x A1 B2');
  });

  test('الدخول بالترويسة: نوعه بلا رقمه، والـrealm بلا اقتباس', () {
    Object? auth(String h, String k) => _fp('', status: 401, headers: {'www-authenticate': h})[k];
    expect([auth('Basic realm="TP-LINK WR840N"', 'www_auth'), auth('Basic realm="TP-LINK WR840N"', 'realm')], ['basic', 'TP-LINK WR840N']);
    expect([auth('Basic realm=GoAhead', 'realm'), auth('Digest qop="auth", nonce="1"', 'www_auth'), auth('Foo x', 'www_auth')], ['GoAhead', 'digest', null]);
    expect(auth('Digest realm="r", algorithm="SHA-256", Basic realm="r"', 'www_auth'), 'digest basic sha-256');
  });

  test('العلامات كما يقبلها الخادم: ≤١٦، بحروفه وطوله، والأنفع أوّلاً', () {
    final many = '<form action="/${'x' * 60}"></form><form action="#"></form><form action="javascript:void(0)"></form><input type="password" name="كلمة السر">'
        '<p>tenda md5 rsa aes base64 captcha nonce csrf huawei zte cudy versa phrases aesthetic attendance</p>'
        '${[for (var i = 0; i < 30; i++) '<script src="/j/f$i.js"></script>'].join()}';
    final m = _marks(_fp(many)).cast<String>();
    expect(m.length, CpeFingerprint.maxMarks);
    expect(m.toSet().length, m.length);
    for (final x in m) {
      expect(x, matches(RegExp(r'^[a-z0-9][a-z0-9._/-]{1,39}$')));
    }
    expect(m.take(9), ['form/${'x' * 35}', 'tenda', 'md5', 'rsa', 'aes', 'base64', 'captcha', 'nonce', 'csrf']);
    expect(m.skip(9), [for (var i = 0; i < 7; i++) 'js/f$i.js'], reason: 'ثماني كلماتٍ بالأكثر، ثمّ الملفّات');
  });

  test('كلمةٌ تتكرّر في الصفحة علامةٌ واحدة — ولا تزاحم ما بعدها', () {
    final again = List.filled(20, 'Tenda').join(' ');
    expect(_marks(_fp('<p>$again</p><script src="/goform/x.js"></script><p>md5</p>')), ['tenda', 'goform', 'md5', 'js/x.js']);
    expect(_marks(_fp('<meta http-equiv="refresh" content="0;url=/a.html"><script>location.href="/a.html"; location.href="/m.html";</script>')),
        ['go/a.html', 'go/m.html']);
  });

  test('كلمةٌ داخل كلمة ليست علامة، ونطاق الشركة علامتها', () {
    expect(_marks(_fp('<p>versa phrases aesthetic attendance rsakey</p>')), isEmpty);
    expect(_marks(_fp('<a>http://tendawifi.com</a><b>tplinkwifi.net</b><i>hex_md5(x)</i>')), ['tenda', 'tplink', 'md5']);
  });

  test('صفحةٌ معطوبة أو ضخمة لا تعلّق الفحص ولا ترمي', () {
    final sw = Stopwatch()..start();
    for (final b in [
      '<' * 200000,
      '<a ' * 60000,
      '<a b="' * 30000,
      '<a ${'x' * 200000}',
      '<script>${'location=' * 20000}',
      '<title>${'model = ' * 20000}',
      '<!--${'-' * 200000}',
      '<input type=password name=${'p' * 5000}>',
    ]) {
      final fp = _fp(b);
      expect(fp['status'], 200);
    }
    expect(sw.elapsedMilliseconds, lessThan(4000));
  });

  group('من الصفحة الأولى إلى صفحة الدخول', () {
    final fakes = <FakeCpe>[];
    tearDown(() async {
      CpeRecipeEngine.restoreSeams();
      for (final d in fakes) {
        await d.stop();
      }
      fakes.clear();
    });

    /// جهازٌ من صفحات — ما بدأ بـ«>» تحويل، والباقي 404. يعيده ومعه مساره وبصمته كما يراها المحرّك حقيقةً.
    Future<({FakeCpe d, List<CpeHello> trail, Map<String, Object> fp})> walk(Map<String, String> pages,
        {FutureOr<bool?> Function(CpeTurn t)? on, String server = ''}) async {
      final d = await FakeCpe((t) async {
        final own = on == null ? null : await on(t);
        if (own != null) return own;
        final p = pages[t.hit.path];
        if (p == null) {
          t.html('<h1>404 Not Found</h1>', status: 404);
        } else if (p.startsWith('>')) {
          t.redirect(p.substring(1));
        } else {
          t.html(p);
        }
        return null;
      }, server: server).start();
      fakes.add(d);
      final trail = await CpeFingerprint.trail((await CpeRecipeEngine.look(d.host, const [])).page!);
      return (d: d, trail: trail, fp: CpeFingerprint.of(trail)!);
    }

    const login = '<html><head><title>AX3000</title><meta name="generator" content="UI 3"><script src="/js/md5.js"></script></head>'
        '<form action="/cgi/auth"><input type="text" name="user"><input type="password" name="pw"></form></html>';

    test('تحويلٌ فارغ ⇒ الحالة والتحويل من الأولى، والعنوان والنموذج والآليّة من صفحة دخوله', () async {
      final r = await walk({'/': '>/login.html', '/login.html': login}, server: 'httpd');
      expect(r.d.seen, ['GET /', 'GET /login.html']);
      expect([r.fp['status'], r.fp['location'], r.fp['server'], r.fp['title'], r.fp['generator'], r.fp['port'], r.fp['tls']],
          [302, '/login.html', 'httpd', 'AX3000', 'UI 3', r.d.port, false]);
      expect(_marks(r.fp), ['go/login.html', 'form/cgi/auth', 'pass/pw', 'user/user', 'md5', 'js/md5.js']);
      expect(r.fp['body_sha'], _fp(login)['body_sha']);
      expect([for (final h in r.d.hits) h.headers['authorization']], [null, null]);
    });

    test('تُفتح كما يفتحها المتصفّح: من يردّ طلب السكربت بلا صفحة (airOS ⇒ 204) يُوصل إلى صفحة دخوله', () async {
      final r = await walk({'/': '>/login.cgi', '/login.cgi': login}, on: (t) {
        if (t.hit.headers['x-requested-with'] == null) return null;
        t.html('', status: 204);
        return true;
      });
      expect([for (final p in r.trail) p.status], [302, 200]);
      expect(_marks(r.fp).first, 'go/login.cgi');
    });

    test('عائلتان خلف التحويل نفسه بصمتان؛ وجهازان من الموديل نفسه بصمةٌ واحدة', () async {
      Future<String> key(String page) async =>
          CpeFingerprint.key({...(await walk({'/': '>/login.html', '/login.html': page}, server: 'httpd')).fp, 'port': 80});
      final a = await key(login);
      expect(await key(login), a);
      expect(await key(login.replaceFirst('/cgi/auth', '/goform/login')), isNot(a));
    });

    test('كيف تقول الصفحةُ «ادخل من هناك»: كلّ الطرق', () async {
      for (final (name, first, at) in [
        ('إنعاشٌ مع 401 (Boa 0.94.13 الحقيقيّ)', '<html><head><title>401 Unauthorized</title><meta http-equiv="refresh" content="0; URL=/login.html"></head></html>', '/login.html'),
        ('إنعاشٌ بأيّ اسم (LuCI)', '<meta http-equiv="Refresh" content="0;url=cgi-bin/luci/">', '/cgi-bin/luci/'),
        ('سكربت', '<html><body><script src="/x.js"></script><script>if (1) top.location.href = "/cgi/Login.asp";</script></body></html>', '/cgi/Login.asp'),
        ('بين قفزاتٍ أخرى', '<script>var a = 1; location.href = "/m.html"; location.replace("sign_in.htm");</script>', '/sign_in.htm'),
        ('أمر الجسم', '<html><body onload="window.location=\'/log-in.asp\'"></body></html>', '/log-in.asp'),
        ('إطار', '<frameset><frame src="/top.htm"><frame src="/loginMain.htm"></frameset>', '/loginMain.htm'),
        ('لا شيء فيها إلّا قفزة', '<html><script>location.href="/main.asp"; location.href="/main.asp"</script></html>', '/main.asp'),
        ('لا شيء فيها إلّا إطار', '<html><iframe src="ui/index.htm"></iframe><iframe></iframe></html>', '/ui/index.htm'),
      ]) {
        final r = await walk({'/': first, at: login});
        expect(r.d.seen, ['GET /', 'GET $at'], reason: name);
        expect([r.fp['title'], _marks(r.fp).first], ['AX3000', 'go${at.toLowerCase()}'], reason: name);
      }
    });

    test('ولا يُفتح ما ليس طريقاً إلى دخوله', () async {
      for (final (name, first) in [
        ('هي صفحة دخوله', '$login<script>location.href="/login2.html"</script>'),
        ('خروج', '<script>location.href="/LogOut.html"</script>'),
        ('خروجٌ باسمٍ فيه login', '<frameset><frame src="/loginout.htm"></frameset>'),
        ('قفزةٌ في صفحةٍ لها سكربتها', '<script src="/app.js"></script><script>if (m) location.href="/mobile.html"</script>'),
        ('قفزةٌ في صفحةٍ لها نموذجها', '<form action="/go"></form><script>location.href="/main.html"</script>'),
        ('قفزتان بلا دخول', '<script>location.href="/a.html"; location.href="/b.html"</script>'),
        ('ما لمن لا سكربت عنده', '<script src="/app.js"></script><noscript><meta http-equiv="refresh" content="0;url=/nojs.html"></noscript>'),
        ('نفسها', '<meta http-equiv="refresh" content="5;url=/">'),
        ('مسارٌ يكتب', '<meta http-equiv="refresh" content="0;url=/goform/setLang">'),
        ('إعادة تشغيل', '<meta http-equiv="refresh" content="0;url=/reboot.asp">'),
        ('ليس طلباً', '<script>location.href="javascript:void(0)"</script>'),
        ('عنوانٌ معطوب', '<meta http-equiv="refresh" content="0;url=http://[/login">'),
      ]) {
        final r = await walk({'/': first});
        expect(r.d.seen, ['GET /'], reason: name);
        expect(r.fp, CpeFingerprint.of([r.trail.first]), reason: name);
      }
    });

    test('خطوتان بالأكثر، وكلّ خطوةٍ علامة — والبنية من آخر صفحةٍ فيها شيء', () async {
      final two = await walk({'/': '>/index.asp', '/index.asp': '<title>Wait</title><script>location="/login.htm"</script>', '/login.htm': login});
      expect(two.d.seen, ['GET /', 'GET /index.asp', 'GET /login.htm']);
      expect([two.fp['location'], two.fp['title']], ['/index.asp', 'AX3000']);
      expect(_marks(two.fp).take(3), ['go/index.asp', 'go/login.htm', 'form/cgi/auth']);
      final more = await walk({'/': '<title>AC Box</title><p>zte</p><meta http-equiv="refresh" content="0;url=/a">', '/a': '>/b', '/b': '>/login.htm', '/login.htm': login});
      expect(more.d.seen, ['GET /', 'GET /a', 'GET /b']);
      expect([more.fp['title'], more.fp['location'], _marks(more.fp)], ['AC Box', null, ['go/a', 'go/b', 'zte']]);
      for (final (body, mark) in [('plain text', 'text'), ('', 'empty'), ('{"a":1}', 'json')]) {
        final bare = await walk({'/': '>/x', '/x': body});
        expect([bare.fp['body_sha'], _marks(bare.fp)], [null, ['go/x', mark]]);
      }
    });

    test('ما لا تقوله صفحة الدخول يُؤخذ ممّا قبلها، والعلامات بحدّها', () async {
      const go = '<meta http-equiv="refresh" content="0;url=/login.htm">';
      final r = await walk({'/': '<title>Box 7</title><meta name="generator" content="G1"><p>zte</p>$go', '/login.htm': '<form action="/a"><input type="password" name="p"></form>'});
      expect([r.fp['title'], r.fp['generator'], _marks(r.fp)], ['Box 7', 'G1', ['go/login.htm', 'form/a', 'pass/p', 'zte']]);
      String files(String n) => [for (var i = 0; i < 20; i++) '<script src="/$n$i.js"></script>'].join();
      final full = _marks((await walk({'/': '$go${files('a')}', '/login.htm': files('b')})).fp);
      expect([full.length, full.first, full.last], [CpeFingerprint.maxMarks, 'go/login.htm', 'js/b14.js']);
    });

    test('تُفتح ولو انتهت مهلة التعرّف: البصمة تنتظر دورها بالخلفيّة', () async {
      var now = DateTime(2026, 12, 26, 5);
      CpeRecipeEngine.clock = () => now;
      final d = await FakeCpe((t) {
        t.hit.path == '/' ? t.redirect('/login.html') : t.html(login);
        return null;
      }).start();
      fakes.add(d);
      final first = (await CpeRecipeEngine.look(d.host, const [])).page!;
      now = now.add(const Duration(minutes: 5));
      expect((await CpeFingerprint.trail(first)).length, 2);
    });

    test('لم يُوصل إليها ⇒ البصمة ما عُرف من الأولى', () async {
      for (final (name, on) in <(String, FutureOr<bool?> Function(CpeTurn))>[
        ('404', (t) => null),
        ('عطلٌ عنده', (t) {
          if (t.hit.path == '/') return null;
          t.html(login, status: 503);
          return true;
        }),
        ('قطع', (t) => t.hit.path == '/' ? null : false),
      ]) {
        final r = await walk({'/': '>/login.html'}, on: on);
        expect(r.d.seen, ['GET /', 'GET /login.html'], reason: name);
        expect([r.trail.length, r.fp['status'], r.fp['location'], _marks(r.fp)], [1, 302, '/login.html', ['empty']], reason: name);
      }
    });

    test('ما يلزم الدخول بالترويسة من حيث طُلب، والخادم من أوّل من سمّاه', () async {
      final r = await walk({'/': '>/main.html'}, on: (t) {
        if (t.hit.path != '/main.html') return null;
        t.res.headers
          ..set('www-authenticate', 'Digest realm="AX", algorithm=MD5, nonce="1f"')
          ..set('server', 'inner');
        t.html('<title>401</title>', status: 401);
        return true;
      });
      expect([r.fp['status'], r.fp['www_auth'], r.fp['realm'], r.fp['server'], r.fp['title']], [302, 'digest md5', 'AX', 'inner', '401']);
      final outer = await walk({'/': '>/main.html', '/main.html': login}, on: (t) {
        if (t.hit.path == '/') t.res.headers.set('server', 'outer');
        return null;
      });
      expect([outer.fp['server'], outer.fp['title']], ['outer', 'AX3000'], reason: 'صفحة دخوله لا تسمّي خادمها');
    });

    test('كوكي الصفحة الأولى تصحبها، والاستعلام يُطلب ولا يخرج في البصمة', () async {
      final r = await walk({'/login.html': login}, on: (t) {
        if (t.hit.path != '/') return null;
        t
          ..cookie('sid=77; path=/')
          ..redirect('/login.html?back=ahmed');
        return true;
      });
      expect([r.d.hits.last.uri, r.d.hits.last.cookie, r.fp['title']], ['/login.html?back=ahmed', 'sid=77', 'AX3000']);
      expect(jsonEncode(r.fp), isNot(contains('ahmed')));
    });

    test('العنوان الذي يذكره التحويل لا يُتبع: مساره على الجهاز نفسه، وبابه إن كان من أبوابنا', () async {
      final other = await FakeCpe((t) {
        t.html('not mine');
        return null;
      }).start();
      fakes.add(other);
      final own = await walk({'/': '>http://${other.host}/login.html', '/login.html': login});
      expect([own.d.seen, other.hits], [['GET /', 'GET /login.html'], isEmpty], reason: '«IP:منفذ»: بابه هذا وحده');

      Future<(Map<String, Object>, List<String>, List<String>)> plain(String to) async {
        final d = await FakeCpe((t) {
          t.hit.path == '/' ? t.redirect(to) : t.html(login);
          return null;
        }).start();
        final web = await FakeCpe((t) {
          t.hit.path == '/' ? t.redirect('in/login.html') : t.html(login);
          return null;
        }).start();
        fakes.addAll([d, web]);
        final doors = <String>[];
        CpeRecipeEngine.baseFor = (_) => 'http://${d.host}';
        CpeRecipeEngine.doorFor = (h, port, tls) {
          doors.add('$h $port $tls');
          return port == 443 ? 'http://127.0.0.1:1' : 'http://${web.host}'; // 443 صامت
        };
        final pages = await CpeFingerprint.trail((await CpeRecipeEngine.look('10.0.0.7', const [])).page!);
        return (CpeFingerprint.of(pages)!, [...d.seen, for (final x in web.seen) 'web $x'], doors);
      }

      final (tls, seen, doors) = await plain('https://tplinkwifi.net:8443/webpages/login.html');
      expect([seen, doors], [['GET /', 'web GET /webpages/login.html'], ['10.0.0.7 443 true', '10.0.0.7 8443 true']]);
      expect([tls['status'], tls['location'], tls['port'], tls['tls'], tls['title']], [302, '/webpages/login.html', 8443, true, 'AX3000']);
      final (root, seenRoot, _) = await plain('https://tplinkwifi.net:8443');
      expect([seenRoot, root['port'], _marks(root).take(2)], [['GET /', 'web GET /', 'web GET /in/login.html'], 8443, ['go/', 'go/in/login.html']], reason: 'وما بعدها على بابها');
      final (lan, seenLan, _) = await plain('http://192.168.1.1/login.html');
      expect([seenLan, lan['port'], lan['title']], [['GET /', 'GET /login.html'], 80, 'AX3000']);
      final (odd, seenOdd, _) = await plain('http://10.0.0.7:7547/login.html');
      expect([seenOdd, odd['port'], _marks(odd)], [['GET /'], 80, ['empty']], reason: 'بابٌ ليس لصفحة');
    });
  });
}
