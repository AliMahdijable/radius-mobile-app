// بصمة الراوتر المجهول: تكفي لكتابة وصفةٍ له (إلى أين يحوّل، نموذج دخوله، آليّته وشركته)، ثابتةٌ بين أجهزة الموديل، ولا تحمل شيئاً
// يخصّ صاحبه — وكلّ ما فيها يقبله الخادم كما هو.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/net/cpe_fingerprint.dart';
import 'package:rad_mysvcs/core/net/cpe_recipe_engine.dart';

CpeHello _page(String body, {int status = 200, Map<String, String> headers = const {}, int port = 80, bool tls = false}) =>
    CpeHello(status: status, headers: headers, body: body, port: port, tls: tls);
Map<String, Object> _fp(String body, {int status = 200, Map<String, String> headers = const {}}) =>
    CpeFingerprint.of(_page(body, status: status, headers: headers))!;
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
    expect(CpeFingerprint.of(_page(_login), miss: CpeMiss.tie)!['reason'], 'tie');
    expect([CpeFingerprint.of(_page('', port: 8443, tls: true))!['port'], CpeFingerprint.of(_page('', tls: true))!['tls']], [8443, true]);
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
    expect(CpeFingerprint.of(_page('', status: 99)), isNull);
    expect(CpeFingerprint.of(_page('', status: 600)), isNull);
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
}
