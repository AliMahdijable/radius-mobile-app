// محرّك «الكاشف» على أجهزةٍ وهميّة: خمس عائلاتٍ مختلفة الدخول تُقرأ ببياناتٍ لا كود، ثمّ ما يحمي الجهاز وصاحبه — القفل، الرفض، ما لم
// يُفهم ردّه، المشغول، الخروج من الجلسة — وما لا يُرسل مهما قالت الوصفة.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/net/cpe_recipe.dart';
import 'package:rad_mysvcs/core/net/cpe_recipe_engine.dart';

import 'support/fake_cpe.dart';

typedef _E = CpeRecipeEngine;

String _md5(String s) => md5.convert(utf8.encode(s)).toString();
String _sha1(String s) => sha1.convert(utf8.encode(s)).toString();
String _sha256(String s) => sha256.convert(utf8.encode(s)).toString();
String _hmac(String k, String s) => Hmac(md5, utf8.encode(k)).convert(utf8.encode(s)).toString().toUpperCase();

Map<String, dynamic> _json(String f) => jsonDecode(File('test/support/cpe_recipes/$f').readAsStringSync()) as Map<String, dynamic>;

/// وصفةٌ من ملفّها — الأمثلة مطفأةٌ بالملفّ، وتُفعَّل هنا كما يفعّلها الخادم.
CpeRecipe _recipe(String f, [void Function(Map<String, dynamic> recipe)? change]) {
  final j = _json(f)..['caps'] = {'enabled': true, 'read': true};
  change?.call(j['recipe'] as Map<String, dynamic>);
  return CpeRecipe.parse(j)!;
}

/// وصفةٌ صغيرة لحالةٍ واحدة: دخولٌ بـ`/login` وقراءة `/st`.
CpeRecipe _mini({Map<String, dynamic>? login, Map<String, dynamic> more = const {}, String id = 'mini.one', String kind = 'router', int prio = 50, Map<String, dynamic>? caps}) =>
    CpeRecipe.parse({
      'id': id, 'rev': 1, 'kind': kind, 'vendor': 'mini', 'caps': caps ?? {'enabled': true, 'read': true}, //
      'recipe': {
        'engine': 2,
        'detect': {'prio': prio, 'all': [{'in': 'body', 're': 'MiniRouter'}]},
        'login': login ?? {'type': 'form', 'post': '/login', 'body': 'pw={p}', 'ok': {'cookie': true}, 'reject': {'in': 'body', 're': 'bad-password'}},
        'read': [{'get': '/st', 'as': 'st'}],
        'extract': {'clients': {'from': 'st', 'path': r'$.n', 'type': 'int'}},
        ...more,
      }
    })!;

void main() {
  final fakes = <FakeCpe>[];
  Future<FakeCpe> fake(FutureOr<bool?> Function(CpeTurn t) on, {String server = '', SecurityContext? tls}) async {
    final d = await FakeCpe(on, server: server).start(tls: tls);
    fakes.add(d);
    return d;
  }

  var now = DateTime(2026, 12, 26, 3);
  setUp(() {
    _E.reset();
    now = DateTime(2026, 12, 26, 3);
  });
  tearDown(() async {
    _E.restoreSeams();
    for (final d in fakes) {
      await d.stop();
    }
    fakes.clear();
  });
  void setClock() => _E.clock = () => now;
  CpeIssue? issue(FakeCpe d) => _E.lastIssue(d.host)?.issue;

  /// الجهاز الصغير: يقبل «good»، وصفحته تعطي ٧.
  Future<FakeCpe> mini({FutureOr<bool?> Function(CpeTurn t)? on}) => fake((t) async {
        final own = on == null ? null : await on(t);
        if (own != null) return own;
        switch (t.hit.path) {
          case '/':
            t.html('<title>MiniRouter</title>');
          case '/login':
            if (t.hit.form['pw'] == 'good') {
              t.cookie('sid=S1; path=/; HttpOnly');
              t.html('welcome');
            } else {
              t.html('bad-password');
            }
          case '/st':
            t.hit.cookie.contains('sid=S1') ? t.json({'n': 7}) : t.redirect('/login.html');
          default:
            t.html('', status: 404);
        }
        return null;
      });

  group('العائلات', () {
    Future<FakeCpe> tenda({required bool getstok, String pass = 'pw-1'}) {
      var issued = '';
      var n = 0;
      return fake((t) {
        final sign = getstok ? _md5(base64.encode(utf8.encode(pass)) + issued) : base64.encode(utf8.encode(pass));
        final name = getstok ? 'password' : 'ecos_pw';
        switch (t.hit.path) {
          case '/':
            t.redirect('/login.html');
          case '/login.html':
            t.html('<title>Tenda | LOGIN</title>${getstok ? '<script src="/js/libs/md5.js"></script>' : ''}<form action="/login/Auth"></form>');
          case '/goform/getstok' when getstok:
            issued = 'r${10000 + n++}';
            t.json({'random': issued});
          case '/login/Auth':
            if (t.hit.form['password'] == sign) {
              t.cookie('$name=tok; path=/');
              t.redirect('/index.html');
            } else {
              t.redirect('/login.html?1');
            }
          case '/goform/getStatus':
            if (!t.hit.cookie.contains('$name=tok')) {
              t.redirect('/login.html');
            } else {
              t.json({
                'deviceStastics': {'statusOnlineNumber': '4'},
                'systemInfo': {'wanType': 'pppoe', 'wanConnectTime': '90061', 'softVersion': 'V15.03'},
                'wanAdvCfg': {'wanSpeedCurrent': '100'}
              });
            }
          case '/goform/loginOut':
            t.html('ok');
          default:
            t.html('', status: 404);
        }
        return null;
      }, server: 'GoAhead-Webs');
    }

    test('تنيدا بجيليها: صفحةٌ ثانية تفصل بينهما بلا دخول، ولكلٍّ دخوله، ثمّ الخروج', () async {
      final both = [_recipe('tenda_goahead.json'), _recipe('examples/tenda_getstok.json')];
      final old = await tenda(getstok: false), fresh = await tenda(getstok: true);
      expect((await _E.detect(old.host, both))?.id, 'tenda.goahead.base');
      expect((await _E.detect(fresh.host, both))?.id, 'tenda.goahead.getstok');
      expect(old.seen, ['GET /', 'GET /goform/getstok', 'GET /login.html'], reason: 'الأعلى أولويّةً أوّلاً، ثمّ صفحته هو');
      expect(fresh.count('/login/Auth') + old.count('/login/Auth'), 0, reason: 'التعرّف بلا دخول');

      final s = (await _E.readOnce(fresh.host, both[1], 'pw-1'))!;
      expect([s.peerCount, s.wanType, s.wanOnlineSeconds, s.wanLinkMbps, s.firmware, s.recipeId, s.brand, s.recipeKind], [4, 'PPPoE', 90061, 100, 'V15.03', both[1].id, both[1].name, 'router']);
      expect(fresh.seen.skip(2).map((x) => x.split('?').first), ['GET /goform/getstok', 'POST /login/Auth', 'GET /goform/getStatus', 'POST /goform/loginOut']);
      expect(fresh.hits.last.body, 'action=loginout');
      expect(fresh.hits.last.cookie, contains('password=tok'), reason: 'الخروج بالجلسة نفسها');

      expect(await _E.readOnce(fresh.host, both[1], 'nope'), isNull);
      expect(issue(fresh), CpeIssue.rejected);
      expect(fresh.count('/goform/loginOut'), 1, reason: 'لا خروج من جلسةٍ لم تُفتح');
      expect((await _E.readOnce(old.host, both[0], 'pw-1'))?.peerCount, 4);
    });

    test('كودي: https وحده، ملحٌ ورمز، وصفحاتٌ بتسمياتها — وصفحةٌ ناقصة لا تُسقط الباقي', () async {
      final tls = await selfSigned();
      if (tls == null) return markTestSkipped('openssl غير متوفّر');
      const salt = 'a1b2c3d4e5f60718', token = '0123456789abcdef0123', csrf = 'feedbeef00112233';
      final right = _sha256(_sha256('home pass+1$salt') + token);
      var lock = false;
      const home = '<html><head><title>WR3000S</title></head><body><p>HW: WR3000S V1.0 | FW: 2.3.15-20260118 | Shenzhen Cudy Technology</p></body></html>';
      final d = await fake((t) {
        final inside = t.hit.cookie.contains('sysauth_https=SX');
        switch (t.hit.path) {
          case '/':
            t.redirect('/cgi-bin/luci');
          case '/cgi-bin/luci/' when t.hit.method == 'POST':
            final f = t.hit.form;
            if (f['luci_password'] == right && f['_csrf'] == csrf && f['timeclock']!.length == 10) {
              t.cookie('sysauth_https=SX; path=/cgi-bin/luci/; secure; HttpOnly');
              t.redirect('/cgi-bin/luci/admin');
            } else {
              t.html('Invalid password', status: 403);
            }
          case '/cgi-bin/luci/' when inside:
            t.html(home);
          case '/cgi-bin/luci/':
            t.html(lock ? 'Too many login failures. Shenzhen Cudy Technology name="salt"' : '$home<form><input type="hidden" name="_csrf" value="$csrf"><input type="hidden" name="token" value="$token"><input type="hidden" name="salt" value="$salt"></form>',
                status: 403);
          case '/cgi-bin/luci/admin/network/wan/status' when inside:
            t.html('<table><tr><td>Protocol</td><td>PPPoE</td></tr><tr><td><div>Connected Time</div><div>Connected Time</div></td><td>71 Day 05:12:32</td></tr></table>');
          case '/cgi-bin/luci/admin/network/devices/status' when inside:
            t.html('<table><thead><tr><th>Devices</th><th>25</th></tr></thead></table>');
          case '/cgi-bin/luci/admin/logout':
            t.redirect('/cgi-bin/luci');
          default:
            t.html('', status: 404);
        }
        return null;
      }, tls: tls);
      _E.baseFor = (h) => 'http://127.0.0.1:1'; // المنفذ 80 يرفض
      _E.doorFor = (h, port, tls) => '${tls && port == 443 ? 'https' : 'none'}://127.0.0.1:${d.port}';
      final r = _recipe('examples/cudy_luci.json');
      expect((await _E.detect('10.0.0.9', [_recipe('tenda_goahead.json'), r]))?.id, 'cudy.luci.salted');
      expect(d.hits.every((h) => h.method == 'GET'), isTrue);
      final s = (await _E.readOnce('10.0.0.9', r, 'home pass+1'))!;
      expect([s.model, s.firmware, s.peerCount, s.wanType, s.wanOnlineSeconds, s.ssid, s.recipeId, s.brand], ['WR3000S', '2.3.15-20260118', 25, 'PPPoE', 6153152, '', r.id, r.name]);
      expect(d.count('/cgi-bin/luci/admin/logout'), 1);
      expect(await _E.readOnce('10.0.0.9', r, 'wrong'), isNull);
      expect(_E.lastIssue('10.0.0.9')?.issue, CpeIssue.rejected);
      final posts = d.hits.where((h) => h.method == 'POST').length;
      lock = true;
      expect(await _E.readOnce('10.0.0.9', r, 'third'), isNull);
      expect([_E.lastIssue('10.0.0.9')?.issue, d.hits.where((h) => h.method == 'POST').length], [CpeIssue.locked, posts], reason: 'مقفول ⇒ لا دخول');
    });

    test('شاومي: التوقيع بمفتاح الصفحة، ورمز الجلسة بالمسار', () async {
      const key = 'a2ffa5c9be07488bbb04a3a47d3c5f6a', dev = 'aa:bb:cc:dd:ee:ff', stok = '0f1e2d3c4b5a69788796a5b4c3d2e1f0';
      final d = await fake((t) {
        switch (t.hit.path) {
          case '/':
            t.html("<script>location.href='/cgi-bin/luci/web'</script>");
          case '/cgi-bin/luci/api/xqsystem/init_info':
            t.json({'code': 0, 'hardware': 'R4AC', 'romversion': '3.0.23'});
          case '/cgi-bin/luci/web':
            t.html("<script>var Encrypt = { key: '$key', iv: '64' }; var deviceId = '$dev';</script>");
          case '/cgi-bin/luci/api/xqsystem/login':
            final f = t.hit.form, n = f['nonce'] ?? '';
            final fine = RegExp('^0_${RegExp.escape(dev)}_\\d{10}_\\d{4}\$').hasMatch(n) && f['password'] == _sha1(n + _sha1('mi-pass$key'));
            t.json(fine ? {'url': '/x', 'token': stok, 'code': 0} : {'code': 401, 'msg': 'not auth'});
          case '/cgi-bin/luci/;stok=$stok/api/misystem/newstatus':
            t.json({'count': 5, 'hardware': {'platform': 'R4AC', 'version': '3.0.23'}, '2g': {'ssid': 'Home'}, 'code': 0});
          case '/cgi-bin/luci/;stok=$stok/api/xqnetwork/wan_info':
            t.json({'info': {'uptime': 86400, 'details': {'wanType': 'pppoe'}}, 'code': 0});
          default:
            t.html('', status: 404);
        }
        return null;
      });
      final r = _recipe('examples/xiaomi_miwifi.json');
      expect((await _E.detect(d.host, [r]))?.id, 'xiaomi.miwifi.sha1');
      final s = (await _E.readOnce(d.host, r, 'mi-pass'))!;
      expect([s.peerCount, s.model, s.firmware, s.ssid, s.wanType, s.wanOnlineSeconds], [5, 'R4AC', '3.0.23', 'Home', 'PPPoE', 86400]);
      expect(d.seen.last, 'GET /cgi-bin/luci/;stok=$stok/web/logout');
      expect(await _E.readOnce(d.host, r, 'bad'), isNull);
      expect(issue(d), CpeIssue.rejected);
    });

    test('طلباتٌ موقّعة (HNAP): تحدٍّ ومفتاحٌ خاصّ يُحسب، وتوقيعٌ بترويسة كلّ قراءة', () async {
      const chal = 'CHALLENGE01', pub = 'PUBKEY02', uid = 'UID03';
      final priv = _hmac('${pub}s3cret', chal);
      var lock = false;
      final d = await fake((t) {
        final h = t.hit;
        if (h.path == '/') t.html('<script src="/js/hnap.js"></script>');
        if (h.path != '/HNAP1/') return null;
        final act = h.headers['soapaction'];
        if (act == '"HNAP1/Login"' && h.body.contains('<Action>request</Action>')) {
          t.text('<R><LoginResult>OK</LoginResult><Challenge>$chal</Challenge><Cookie>$uid</Cookie><PublicKey>$pub</PublicKey></R>', type: 'text/xml');
        } else if (act == '"HNAP1/Login"') {
          final good = h.cookie == 'uid=$uid' && h.body.contains('<LoginPassword>${_hmac(priv, chal)}</LoginPassword>') && h.body.contains('<Username>Admin</Username>');
          t.text('<LoginResult>${lock ? 'REBOOT' : (good ? 'success' : 'FAILED')}</LoginResult>', type: 'text/xml');
        } else {
          final a = (h.headers['hnap_auth'] ?? ' ').split(' ');
          a[0] == _hmac(priv, '${a[1]}"HNAP1/GetClientInfo"') && h.cookie == 'uid=$uid'
              ? t.text('<ModelName>DIR-X</ModelName><ClientInfo><M/></ClientInfo><ClientInfo><M/></ClientInfo>', type: 'text/xml')
              : t.html('', status: 401);
        }
        return null;
      });
      final r = _recipe('examples/hnap_signed.json');
      expect((await _E.detect(d.host, [r]))?.id, 'hnap.signed.example');
      final s = (await _E.readOnce(d.host, r, 's3cret', username: 'Admin'))!;
      expect([s.peerCount, s.model], [2, 'DIR-X']);
      expect(d.hits.last.headers['content-type'], startsWith('text/xml'));
      expect(await _E.readOnce(d.host, r, 'x', username: 'Admin'), isNull);
      expect(issue(d), CpeIssue.rejected);
      lock = true;
      expect(await _E.readOnce(d.host, r, 'y', username: 'Admin'), isNull);
      expect(issue(d), CpeIssue.locked);
      final n = d.hits.length;
      expect(await _E.readOnce(d.host, r, 's3cret', username: 'Admin'), isNull);
      expect([issue(d), d.hits.length], [CpeIssue.locked, n], reason: 'الجهاز قال مقفول: لا طلب بأيّ اعتماد');
    });

    test('دخولٌ بترويسة (basic): 401 = مرفوضٌ يُتذكَّر', () async {
      final auth = 'Basic ${base64.encode(utf8.encode('admin:good'))}';
      final d = await mini(on: (t) {
        if (t.hit.path != '/st') return null;
        t.hit.headers['authorization'] == auth ? t.text('model = "B1";\nclients=3') : t.html('', status: 401);
        return true;
      });
      final r = _mini(login: {'type': 'basic'}, more: {
        'read': [{'get': '/st', 'as': 'st', 'fmt': 'kv'}],
        'extract': {'model': {'items': {'from': 'st', 'key': 'model'}}, 'clients': {'items': {'from': 'st', 'key': 'clients', 'type': 'int'}}}
      });
      final s = (await _E.readOnce(d.host, r, 'good', username: 'admin'))!;
      expect([s.model, s.peerCount], ['B1', 3]);
      expect(await _E.readOnce(d.host, r, 'bad', username: 'admin'), isNull);
      expect(await _E.readOnce(d.host, r, 'bad', username: 'admin'), isNull);
      expect([issue(d), d.count('/st')], [CpeIssue.rejected, 2]);
    });

    test('دخولٌ بكوكي مركّبة: الحكم من أوّل صفحة', () async {
      final right = 'Authorization=Basic ${base64.encode(utf8.encode('admin:${_md5('good')}'))}';
      final d = await mini(on: (t) {
        if (t.hit.path != '/st') return null;
        t.hit.cookie == right ? t.json({'n': 2}) : t.html('<b>bad-password</b>');
        return true;
      });
      final r = _mini(login: {
        'type': 'cookie', 'let': [{'v': 'h', 't': '{p}', 'enc': 'md5'}, {'v': 'a', 't': '{u}:{h}', 'enc': 'base64'}], //
        'cookie': 'Authorization=Basic {a}', 'reject': {'in': 'body', 're': 'bad-password'},
      });
      expect((await _E.readOnce(d.host, r, 'good', username: 'admin'))?.peerCount, 2);
      expect(await _E.readOnce(d.host, r, 'bad', username: 'admin'), isNull);
      expect(await _E.readOnce(d.host, r, 'bad', username: 'admin'), isNull);
      expect([issue(d), d.count('/st')], [CpeIssue.rejected, 2], reason: 'المرفوض لا يُعاد');
    });

    test('دخولٌ بـJSON ورمزٌ بترويسة كلّ قراءة — والنجاح ما التُقط من الردّ', () async {
      final d = await mini(on: (t) {
        final h = t.hit;
        if (h.path == '/api/login') {
          final b = h.headers['content-type']!.startsWith('application/json') ? jsonDecode(h.body) as Map : const {};
          t.json(b['pw'] == _md5('go"od') && b['at'] == '127.0.0.1' ? {'data': {'tok': 'T-1'}} : {'data': <String, String>{}});
          return true;
        }
        if (h.path != '/st') return null;
        h.headers['authorization'] == 'Bearer T-1' ? t.json({'n': 6}) : t.html('', status: 401);
        return true;
      });
      final r = _mini(login: {
        'type': 'form', 'post': '/api/login', 'body': {'pw': '{p:md5}', 'at': '{host}'}, 'vars': {'tok': {'json': r'$.data.tok'}}, //
      }, more: {'read': [{'get': '/st', 'as': 'st', 'h': {'Authorization': 'Bearer {tok}'}}]});
      expect((await _E.readOnce(d.host, r, 'go"od'))?.peerCount, 6);
      expect(await _E.readOnce(d.host, r, 'x'), isNull);
      expect(_E.lastIssue(d.host)?.trace, 'login not ok (tok missing)');
      expect(await _E.readOnce(d.host, r, 'x'), isNull);
      expect(d.count('/api/login'), 2, reason: 'ردٌّ بلا رمزٍ لم يُفهم ⇒ يُمسك');
    });

    test('ما يصل الجهاز: مصدر الصفحة وعلامة الطلب كالمتصفّح، ورموزٌ تقبلها الخطوة، وقيمةٌ احتياطيّة', () async {
      final d = await mini(on: (t) {
        if (t.hit.path == '/first') t.html('nothing here', status: 304);
        if (t.hit.path == '/second') t.json({'n': 1}, status: 206);
        return t.hit.path == '/first' || t.hit.path == '/second' ? true : null;
      });
      final r = _mini(more: {
        'read': [
          {'get': '/first', 'as': 'a', 'fmt': 'text', 'status': [200, 304], 'vars': {'q': {'re': 'q=(\\d)', 'def': '5'}}},
          {'get': '/second?q={q}', 'as': 'st', 'status': 206},
        ]
      });
      expect((await _E.readOnce(d.host, r, 'good'))?.peerCount, 1);
      expect(d.seen, ['POST /login', 'GET /first', 'GET /second?q=5']);
      expect([for (final h in d.hits) h.headers['x-requested-with']], [null, 'XMLHttpRequest', 'XMLHttpRequest']);
      expect(d.hits.map((h) => h.headers['referer']).toSet(), {'http://${d.host}/'});
    });

    test('بلا دخول: لا كلمة سرّ تخرج، ولا خروج', () async {
      final d = await mini(on: (t) {
        if (t.hit.path != '/st') return null;
        t.json({'n': 9});
        return true;
      });
      final r = _mini(login: {'type': 'none'}, more: {'logout': {'get': '/logout'}});
      expect((await _E.readOnce(d.host, r, 'secret'))?.peerCount, 9);
      expect(d.seen, ['GET /st']);
      expect(d.hits.single.headers.values.join(), isNot(contains('secret')));
    });
  });

  group('ما يحمي الجهاز', () {
    test('فحص القفل بشكل الخادم: مقفولٌ أو مشغول ⇒ لا دخول', () async {
      var page = '<title>MiniRouter</title>';
      final d = await mini(on: (t) {
        if (t.hit.path != '/' && t.hit.path != '/state') return null;
        t.html(page);
        return true;
      });
      final r = _mini(more: {
        'preflight': [
          {'meaning': 'locked', 're': 'tooManyErr'},
          {'meaning': 'busy', 're': 'in use', 'in': 'body'},
          {'meaning': 'locked', 're': 'frozen', 'get': '/state'}
        ]
      });
      expect((await _E.readOnce(d.host, r, 'good'))?.peerCount, 7);
      expect(d.seen, ['GET /', 'GET /state', 'POST /login', 'GET /st'], reason: 'الصفحة الواحدة تُقرأ مرّة');
      expect([for (final h in d.hits) h.headers['x-requested-with']], [null, null, null, 'XMLHttpRequest'], reason: 'الصفحة تُفتح صفحةً لا طلبَ سكربت');
      page = 'tooManyErr';
      expect(await _E.readOnce(d.host, r, 'good'), isNull);
      expect(issue(d), CpeIssue.locked);
      page = 'admin in use';
      expect(await _E.readOnce(d.host, r, 'good'), isNull);
      expect(issue(d), CpeIssue.busy);
      page = 'frozen';
      expect(await _E.readOnce(d.host, r, 'good'), isNull);
      expect([issue(d), d.count('/login')], [CpeIssue.locked, 1]);
    });

    group('كم كلمةً خاطئة يحتمل (max_tries)', () {
      CpeRecipe strict(Object n) =>
          _mini(login: {'type': 'form', 'post': '/login', 'body': 'pw={p}', 'ok': {'cookie': true}, 'reject': {'in': 'body', 're': 'bad-password'}, 'max_tries': n});

      /// جولةٌ كما يفعلها التطبيق: الاعتمادات بدورها ما دام الجهاز يرفض ⇒ ما وصله منها.
      Future<String> round(FakeCpe d, CpeRecipe r, List<String> creds) async {
        final from = d.hits.length;
        for (final p in _E.inTurn(d.host, r, creds, (p) => (username: 'u', password: p))) {
          if (await _E.readOnce(d.host, r, p, username: 'u') != null) break;
          expect(issue(d), CpeIssue.rejected, reason: p);
        }
        return [for (final h in d.hits.skip(from)) if (h.path == '/login') h.form['pw']].join(' ');
      }

      test('كلمتان ثمّ يستريح عشر دقائق، ثمّ دور ما لم يُجرَّب', () async {
        setClock();
        final d = await mini(), r = _mini();
        const creds = ['a', 'b', 'c', 'd', 'good'];
        expect(await round(d, r, creds), 'a b');
        now = now.add(const Duration(minutes: 9, seconds: 59));
        expect(await round(d, r, creds), '');
        now = now.add(const Duration(seconds: 2));
        expect(await round(d, r, creds), 'c d');
        now = now.add(const Duration(minutes: 11));
        expect([await round(d, r, creds), d.count('/st')], ['good', 1]);
      });

      test('والوصفة تقول غيرها لجهازٍ أشدّ أو أوسع', () async {
        setClock();
        for (final (n, first) in [(1, 'a'), (3, 'a b c'), (9, 'a b c d good')]) {
          expect(await round(await mini(), strict(n), ['a', 'b', 'c', 'd', 'good']), first, reason: '$n');
        }
      });

      test('التحديث باليد يجرّب دائماً: ما لم يُجرَّب، ثمّ الأقدم رفضاً — وبلا تحديثٍ لا يُعاد مرفوض', () async {
        setClock();
        for (final (r, creds, rounds) in [
          (_mini(), ['a', 'b', 'c', 'd'], ['a b', 'c d', 'a b', 'c d']),
          (_mini(), ['a', 'b', 'c'], ['a b', 'c a', 'b c', 'a b']),
          (strict(1), ['a', 'b'], ['a', 'b', 'a', 'b']),
          (strict(1), ['a'], ['a', 'a', 'a']),
          (_mini(), ['a'], ['a', 'a', 'a']),
        ]) {
          final d = await mini();
          for (final (i, sent) in rounds.indexed) {
            expect(await round(d, r, creds), sent, reason: '$creds ${r.maxTries} #$i');
            now = now.add(Duration(minutes: r.maxTries < creds.length ? 0 : 11));
            expect(await round(d, r, creds), '', reason: 'جولةٌ بلا تحديث');
            _E.forget(d.host);
            _E.forget(d.host); // الحفظ والفحص بعده ينسيان معاً: مرّتان = مرّة
          }
        }
      });

      test('اعتمادٌ جديد قبل ما رُفض، والمقبول قبلهم — وإن رُفض بعدها فآخرهم', () async {
        final d = await mini(), r = _mini();
        List<String> turn(List<String> creds, {CpeRecipe? by, String user = 'u'}) =>
            _E.inTurn(' ${d.host} ', by ?? r, creds, (p) => (username: user, password: p));
        expect(await round(d, r, ['a']), 'a');
        expect(turn(['a', 'b', 'good']), ['b', 'good', 'a']);
        expect(turn(['a', 'b'], user: 'other'), ['a', 'b'], reason: 'يوزرٌ آخر اعتمادٌ آخر');
        expect(turn(['a', 'b'], by: strict(1)), ['b', 'a']);
        expect(turn(['a', 'b'], by: _mini(id: 'mini.two')), ['a', 'b'], reason: 'وصفةٌ أخرى لم ترفض');
        expect(_E.inTurn((await mini()).host, r, ['a', 'b'], (p) => (username: 'u', password: p)), ['a', 'b'], reason: 'جهازٌ آخر');
        expect([await round(d, r, ['a', 'good']), d.count('/st')], ['good', 1]);
        expect(turn(['good', 'a', 'c']), ['good', 'c', 'a']);
        _E.reset();
        expect(turn(['a', 'b']), ['a', 'b']);
      });

      test('كلمةٌ رُفضت ثمّ صارت صحيحة لا تبقى آخر الدور', () async {
        var right = 'good';
        final d = await mini(on: (t) {
          if (t.hit.path != '/login' || t.hit.form['pw'] != right) return null;
          t.cookie('sid=S1; path=/');
          t.html('welcome');
          return true;
        });
        final r = _mini();
        expect(await round(d, r, ['a']), 'a');
        right = 'a';
        _E.forget(d.host);
        expect([await round(d, r, ['a']), d.count('/st')], ['a', 1]);
        expect(_E.inTurn(d.host, r, ['a', 'b'], (p) => (username: 'u', password: p)), ['a', 'b']);
      });

      test('وصفةٌ حدّها ليس عدداً صحيحاً موجباً لا تُنفَّذ', () {
        for (final n in <Object>[0, -1, 1.5, '2', true, [1]]) {
          final j = _json('tenda_goahead.json');
          ((j['recipe'] as Map)['login'] as Map)['max_tries'] = n;
          expect(CpeRecipe.parse(j)?.supported ?? false, isFalse, reason: '$n');
        }
        expect([_mini().maxTries, strict(1).maxTries, strict(4).maxTries], [2, 1, 4]);
        expect([strict(1).supported, strict(4).supported], [true, true]);
      });
    });

    test('ردٌّ لم يُفهم ⇒ يُمسك عشر دقائق ثمّ مرّةٌ واحدة، واعتمادٌ آخر لا يُمسك', () async {
      setClock();
      final d = await mini(on: (t) {
        if (t.hit.path != '/login' || t.hit.form['pw'] == 'good') return null;
        t.html('<h1>captcha?</h1>');
        return true;
      });
      final r = _mini();
      expect(await _E.readOnce(d.host, r, 'odd'), isNull);
      expect(await _E.readOnce(d.host, r, 'odd'), isNull);
      expect([issue(d), d.count('/login')], [CpeIssue.readFailed, 1]);
      expect((await _E.readOnce(d.host, r, 'good'))?.peerCount, 7);
      now = now.add(const Duration(minutes: 9, seconds: 59));
      expect(await _E.readOnce(d.host, r, 'odd'), isNull);
      expect(d.count('/login'), 2);
      now = now.add(const Duration(seconds: 2));
      expect(await _E.readOnce(d.host, r, 'odd'), isNull);
      expect(d.count('/login'), 3);
      _E.forget(d.host);
      expect(await _E.readOnce(d.host, r, 'odd'), isNull);
      expect(d.count('/login'), 4, reason: 'forget يفتحها');
    });

    test('جهازٌ يقطع الاتّصال على الكلمة الخطأ: مرّتان ثمّ يُمسك', () async {
      setClock();
      final d = await mini(on: (t) => t.hit.path == '/login' && t.hit.form['pw'] != 'good' ? false : null);
      final r = _mini();
      for (var i = 0; i < 4; i++) {
        expect(await _E.readOnce(d.host, r, 'bad'), isNull);
        expect(issue(d), CpeIssue.unreachable);
      }
      expect(d.count('/login'), 2);
      now = now.add(_E.holdFor);
      expect(await _E.readOnce(d.host, r, 'bad'), isNull);
      expect(d.count('/login'), 3);
      expect((await _E.readOnce(d.host, r, 'good'))?.peerCount, 7, reason: 'الصحيحة لا تتأثّر');
    });

    test('انقطاعان غير متتاليين ليسا رفضاً', () async {
      var cut = true;
      final d = await mini(on: (t) => t.hit.path == '/login' && cut ? false : null);
      final r = _mini();
      expect(await _E.readOnce(d.host, r, 'good'), isNull);
      cut = false;
      expect((await _E.readOnce(d.host, r, 'good'))?.peerCount, 7);
      cut = true;
      expect(await _E.readOnce(d.host, r, 'good'), isNull);
      cut = false;
      expect((await _E.readOnce(d.host, r, 'good'))?.peerCount, 7);
    });

    test('منفذٌ مقفول ليس محاولة دخول', () async {
      final d = await mini();
      final host = d.host;
      await d.stop();
      for (var i = 0; i < 3; i++) {
        expect(await _E.readOnce(host, _mini(), 'good'), isNull);
        expect(_E.lastIssue(host)?.trace, 'login no-reply', reason: 'لا «held»');
      }
    });

    test('دخولٌ «نجح» وأوّل صفحةٍ تعيدنا إليه ⇒ يُمسك', () async {
      for (final (status, held) in const [(302, true), (401, true), (403, true), (500, false), (404, false)]) {
        _E.reset();
        final d = await mini(on: (t) {
          if (t.hit.path != '/st') return null;
          t.html('', status: status);
          return true;
        });
        for (var i = 0; i < 2; i++) {
          expect(await _E.readOnce(d.host, _mini(), 'good'), isNull);
          expect(issue(d), CpeIssue.readFailed);
        }
        expect(d.count('/login'), held ? 1 : 2, reason: '$status');
      }
    });

    test('صفحةٌ ثانية ترفضنا بعد أن قُرئت الأولى ليست دخولاً فاشلاً', () async {
      final d = await mini(on: (t) {
        if (t.hit.path != '/more') return null;
        t.redirect('/login.html');
        return true;
      });
      final r = _mini(more: {'read': [{'get': '/st', 'as': 'st'}, {'get': '/more', 'as': 'm'}]});
      expect(await _E.readOnce(d.host, r, 'good'), isNull);
      expect(await _E.readOnce(d.host, r, 'good'), isNull);
      expect(d.count('/login'), 2);
    });

    test('انتهت المهلة ⇒ لا طلب بعدها ولو كانت الصفحة اختياريّة', () async {
      setClock();
      final d = await mini(on: (t) {
        if (t.hit.path != '/slow') return null;
        now = now.add(const Duration(seconds: 46));
        t.json({'n': 1});
        return true;
      });
      final r = _mini(more: {'read': [{'get': '/slow', 'as': 's', 'opt': true}, {'get': '/st', 'as': 'st'}]});
      expect(await _E.readOnce(d.host, r, 'good'), isNull);
      expect(d.seen, ['POST /login', 'GET /slow']);
    });

    test('جلسةٌ لا تعطي شيئاً مفهوماً ⇒ لا لقطة ويُمسك؛ وبلا دخولٍ يُعاد', () async {
      final d = await mini(on: (t) {
        if (t.hit.path != '/st') return null;
        t.json({'other': 1});
        return true;
      });
      for (var i = 0; i < 2; i++) {
        expect(await _E.readOnce(d.host, _mini(), 'good'), isNull);
        expect(await _E.readOnce(d.host, _mini(id: 'mini.open', login: {'type': 'none'}), ''), isNull);
      }
      expect([d.count('/login'), d.count('/st')], [1, 3]);
    });

    test('وصفةٌ صُحّحت (مراجعةٌ أعلى) لا ترث رفض سابقتها ولا إمساكها', () async {
      final d = await mini();
      CpeRecipe rev(int n, String body) => CpeRecipe.parse({
            'id': 'mini.one', 'rev': n, 'kind': 'router', 'vendor': 'mini', 'caps': {'enabled': true, 'read': true}, //
            'recipe': {
              'engine': 2,
              'detect': {'all': [{'in': 'body', 're': 'MiniRouter'}]},
              'login': {'type': 'form', 'post': '/login', 'body': body, 'ok': {'cookie': true}, 'reject': {'in': 'body', 're': 'bad-password'}},
              'read': [{'get': '/st', 'as': 'st'}],
              'extract': {'clients': {'from': 'st', 'path': r'$.n', 'type': 'int'}},
            }
          })!;
      expect(await _E.readOnce(d.host, rev(1, 'pw=x{p}'), 'good'), isNull);
      expect(issue(d), CpeIssue.rejected);
      expect(await _E.readOnce(d.host, rev(1, 'pw=x{p}'), 'good'), isNull);
      expect(d.count('/login'), 1);
      expect((await _E.readOnce(d.host, rev(2, 'pw={p}'), 'good'))?.peerCount, 7);
      expect(d.count('/login'), 2);
    });

    test('مشغولٌ ليس مرفوضاً: يُعاد لاحقاً', () async {
      var busy = true;
      final d = await mini(on: (t) {
        if (t.hit.path != '/login' || !busy) return null;
        t.html('another admin');
        return true;
      });
      final r = _mini(login: {'type': 'form', 'post': '/login', 'body': 'pw={p}', 'ok': {'cookie': true}, 'busy': {'in': 'body', 're': 'another admin'}});
      expect(await _E.readOnce(d.host, r, 'good'), isNull);
      expect(issue(d), CpeIssue.busy);
      busy = false;
      expect((await _E.readOnce(d.host, r, 'good'))?.peerCount, 7);
      expect(_E.lastIssue(d.host), isNull, reason: 'النجاح يمحو السبب');
    });

    test('قراءتان معاً بنفس الاعتماد دخولٌ واحد، وبعدهما دخولٌ جديد', () async {
      final d = await mini(on: (t) async {
        if (t.hit.path == '/login') await Future<void>.delayed(const Duration(milliseconds: 80));
        return null;
      });
      final r = _mini();
      final both = await Future.wait([_E.readOnce(d.host, r, 'good'), _E.readOnce(' ${d.host} ', r, 'good')]);
      expect([both[0]?.peerCount, identical(both[0], both[1]), d.count('/login')], [7, true, 1]);
      await _E.readOnce(d.host, r, 'good');
      expect(d.count('/login'), 2);
    });

    test('الخروج يُرسل ولو فشلت القراءة، ولا يُرسل حين لم ندخل', () async {
      final d = await mini(on: (t) {
        if (t.hit.path != '/st') return null;
        t.html('', status: 500);
        return true;
      });
      final r = _mini(more: {'logout': {'get': '/logout.cgi'}});
      expect(await _E.readOnce(d.host, r, 'good'), isNull);
      expect([d.count('/logout.cgi'), d.hits.last.cookie], [1, 'sid=S1']);
      expect(await _E.readOnce(d.host, r, 'bad'), isNull);
      expect(d.count('/logout.cgi'), 1);
    });

    test('الخروج يُرسل ولو انتهت مهلة القراءة كلّها', () async {
      setClock();
      final d = await mini(on: (t) {
        if (t.hit.path == '/st') now = now.add(const Duration(minutes: 5));
        return null;
      });
      expect(await _E.readOnce(d.host, _mini(more: {'logout': {'get': '/logout.cgi'}}), 'good'), isNull);
      expect(d.count('/logout.cgi'), 1);
    });
  });

  group('ما لا يُرسل ولا يُقبل', () {
    test('وصفةٌ فيها ما لا نفهمه أو كتابةٌ أو مطفأة ⇒ لا طلب واحد', () async {
      final d = await mini();
      final off = [
        _mini(more: {'engine': kCpeEngine + 1}),
        _mini(more: {'retry': 3}),
        _mini(more: {'read': [{'post': '/goform/setWifi', 'as': 'st'}]}),
        _mini(more: {'read': [{'get': '/x?p={p}', 'as': 'st'}]}),
        _mini(caps: {'enabled': false, 'read': true}),
      ];
      for (final r in off) {
        expect(await _E.detect(d.host, [r]), isNull);
        expect(await _E.readOnce(d.host, r, 'good'), isNull);
        expect(issue(d), CpeIssue.readFailed);
      }
      expect(await _E.readOnce(d.host, _mini(caps: {'enabled': true, 'read': false}), 'good'), isNull);
      expect(await _E.detect(d.host, const []), isNull);
      expect(d.hits, isEmpty);
      expect((await _E.detect(d.host, [...off, _mini(id: 'mini.ok')]))?.id, 'mini.ok', reason: 'السليمة لا تتأثّر بجاراتها');
    });

    test('ردٌّ أكبر من الحدّ ليس ردّاً، والتقطير بلا نهاية يُقطع', () async {
      final big = await mini(on: (t) {
        if (t.hit.path != '/st') return null;
        t.text('{"n":7,"x":"${'y' * 262200}"}');
        return true;
      });
      expect(await _E.readOnce(big.host, _mini(), 'good'), isNull);
      expect(_E.lastIssue(big.host)?.trace, 'read st no-reply');

      setClock();
      final slow = await mini(on: (t) async {
        if (t.hit.path != '/st') return null;
        for (var i = 0; i < 40; i++) {
          t.res.write('x');
          await t.res.flush();
          now = now.add(const Duration(seconds: 4));
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        return true;
      });
      final sw = Stopwatch()..start();
      expect(await _E.readOnce(slow.host, _mini(), 'good'), isNull);
      expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('قيمةٌ من الجهاز لا تحرّف المسار ولا الترويسة', () async {
      for (final evil in const ['../../reboot', 'a b', 'x/y', 'x?y=1', 'a\r\nX: 1']) {
        _E.reset();
        final d = await mini(on: (t) {
          if (t.hit.path != '/login') return null;
          t.json({'tok': evil});
          return true;
        });
        final r = _mini(login: {'type': 'form', 'post': '/login', 'body': 'pw={p}', 'vars': {'tok': {'json': r'$.tok'}}}, more: {'read': [{'get': '/s/{tok}/st', 'as': 'st'}]});
        expect(await _E.readOnce(d.host, r, 'good'), isNull, reason: evil);
        expect(d.seen, ['POST /login'], reason: evil);
      }
    });

    test('ما يُلتقط قيمةٌ مفردة: كائنٌ أو قائمةٌ مكان الرمز ⇒ لا يُرسل نصّهما، والدخول غير مفهوم', () async {
      for (final odd in const [{'a': 1}, [1, 2]]) {
        _E.reset();
        final d = await mini(on: (t) {
          if (t.hit.path != '/login') return null;
          t.json({'tok': odd});
          return true;
        });
        final r = _mini(login: {'type': 'form', 'post': '/login', 'body': 'pw={p}', 'vars': {'tok': {'json': r'$.tok'}}}, more: {'read': [{'post': '/st', 'body': 't={tok}', 'as': 'st'}]});
        expect(await _E.readOnce(d.host, r, 'good'), isNull, reason: '$odd');
        expect([d.seen, issue(d)], [['POST /login'], CpeIssue.readFailed], reason: '$odd');
      }
    });

    test('الكوكيز: المسمّاة وحدها تُرسل، والممحوّة ليست دخولاً، وكوكي ما قبل الدخول تبقى', () async {
      final d = await mini(on: (t) {
        switch (t.hit.path) {
          case '/door':
            t.cookie('pre=P1');
            t.cookie('track=T');
            t.html('x');
          case '/login':
            t.hit.form['pw'] == 'good' ? t.cookie('sid=S1') : t.cookie('sid=deleted; expires=Thu, 01 Jan 1970 00:00:00 GMT');
            t.html('?');
          default:
            return null;
        }
        return true;
      });
      CpeRecipe r(String? names) => _mini(login: {
            'type': 'form', 'pre': [{'get': '/door'}], 'post': '/login', 'body': 'pw={p}', 'ok': {'cookie': true}, if (names != null) 'cookie_name': names, //
          });
      expect((await _E.readOnce(d.host, r(null), 'good'))?.peerCount, 7);
      expect(d.hits.last.cookie, 'pre=P1; track=T; sid=S1');
      expect((await _E.readOnce(d.host, r('pre, sid'), 'good'))?.peerCount, 7);
      expect(d.hits.last.cookie, 'pre=P1; sid=S1');
      expect(await _E.readOnce(d.host, r(null), 'bad'), isNull);
      expect(_E.lastIssue(d.host)?.trace, startsWith('login not ok'));
    });

    test('أرقام الأجهزة خارج مداها مجهولة لا كاذبة', () async {
      final d = await mini(on: (t) {
        if (t.hit.path != '/st') return null;
        t.json({'n': 99999, 'm': 'R1', 's': 20});
        return true;
      });
      final r = _mini(kind: 'radio', more: {
        'extract': {
          'clients': {'from': 'st', 'path': r'$.n', 'type': 'int'}, 'model': {'from': 'st', 'path': r'$.m'}, 'signalDbm': {'from': 'st', 'path': r'$.s', 'type': 'int'} //
        }
      });
      final s = (await _E.readOnce(d.host, r, 'good'))!;
      expect([s.peerCount, s.model, s.signalDbm], [null, 'R1', null]);
    });
  });

  group('التعرّف', () {
    test('الأعلى أولويّةً يغلب، والتعادل لا يُخمَّن، ولا صفحة ثانية بلا داعٍ', () async {
      final d = await mini();
      final a = _mini(id: 'mini.aaa'), b = _mini(id: 'mini.bbb'), top = _mini(id: 'mini.top', prio: 70);
      expect(await _E.detect(d.host, [a, b]), isNull);
      expect((await _E.detect(d.host, [a, b, top]))?.id, 'mini.top');
      Map<String, dynamic> probe(String page) => {
            'detect': {'prio': 80, 'all': [{'in': 'body', 're': 'MiniRouter'}], 'probe': {'get': page, 'all': [{'in': 'status', 'eq': 200}, {'in': 'body', 're': 'welcome-gen2'}]}}
          };
      final gen2 = _mini(id: 'mini.gen2', more: probe('/gen2'));
      d.hits.clear();
      expect((await _E.detect(d.host, [a, gen2]))?.id, 'mini.aaa', reason: 'الصفحة الثانية لم تطابق ⇒ الأدنى');
      expect(d.seen, ['GET /', 'GET /gen2']);
      d.hits.clear();
      expect((await _E.detect(d.host, [a, top, _mini(id: 'mini.low', prio: 10, more: {...probe('/low'), 'detect': {...probe('/low')['detect'] as Map, 'prio': 10}})]))?.id, 'mini.top');
      expect(d.seen, ['GET /'], reason: 'الأعلى حسم');
      d.hits.clear();
      expect(await _E.detect(d.host, [for (var i = 0; i < 7; i++) _mini(id: 'mini.p$i', more: probe('/p$i')), a]), isNull, reason: 'لم يُفصل بينها ⇒ لا تخمين');
      expect(d.hits.length, 5, reason: 'الجذر وأربع صفحات');
      expect(d.count('/login'), 0);
    });

    test('http يحوّل إلى https ⇒ يُسأل هناك، ولا يُتبع عنوان الجهاز', () async {
      final tls = await selfSigned();
      if (tls == null) return markTestSkipped('openssl غير متوفّر');
      final inner = await mini(), secure = await fake((t) {
        t.html('MiniRouter secure');
        return null;
      }, tls: tls);
      final plain = await fake((t) {
        t.redirect('https://10.9.9.9/evil', status: 307);
        return null;
      });
      _E.baseFor = (h) => 'http://127.0.0.1:${plain.port}';
      _E.doorFor = (h, port, tls) => 'https://127.0.0.1:${tls && port == 8443 ? secure.port : 1}';
      final onTls = _mini(id: 'mini.tls', more: {'base': {'tls': true, 'port': 8443}});
      expect((await _E.detect('10.0.0.1', [_mini(), onTls]))?.id, 'mini.tls');
      expect([plain.seen, secure.seen, inner.hits.length], [['GET /'], ['GET /'], 0]);
      expect(await _E.detect('10.0.0.1', [_mini()]), isNull, reason: 'لا وصفة على https ⇒ لا يُسأل');
      expect(secure.hits.length, 1);
      final byMove = _mini(id: 'mini.move', prio: 10, more: {'detect': {'prio': 10, 'all': [{'in': 'header:location', 're': '/evil'}]}});
      expect((await _E.detect('10.0.0.1', [onTls, byMove]))?.id, 'mini.move', reason: 'عُرف من التحويل نفسه');
      expect(secure.hits.length, 1);
    });

    test('أبوابٌ كثيرة ⇒ بابان لا أكثر', () async {
      final d = await mini();
      _E.baseFor = (h) => 'http://127.0.0.1:1';
      final other = <String, int>{'mini.a': 443, 'mini.b': 8443, 'mini.c': 8080};
      _E.doorFor = (h, port, tls) => port == 8080 ? 'http://127.0.0.1:${d.port}' : 'http://127.0.0.1:${port == 443 ? 1 : 2}';
      final rs = [for (final e in other.entries) _mini(id: e.key, more: {'base': {'port': e.value, 'tls': e.value != 8080}})];
      expect(await _E.detect('h', rs), isNull);
      expect(d.hits, isEmpty);
      expect((await _E.detect('h', [rs[0], rs[2]]))?.id, 'mini.c');
    });

    test('80 يرفض والواجهة على 8080 ⇒ تُعرف هناك وتُقرأ منه؛ و80 حين يردّ يكفي', () async {
      final d = await mini(), other = await fake((t) {
        t.html('another device');
        return null;
      });
      final asked = <String>[];
      _E.doorFor = (h, port, tls) {
        asked.add('$h:$port:$tls');
        return 'http://127.0.0.1:${d.port}';
      };
      final r = _mini(more: {'base': {'port': 8080}});
      _E.baseFor = (h) => 'http://127.0.0.1:${other.port}';
      expect(await _E.detect('h1', [r]), isNull);
      expect([other.hits.length, d.hits.length], [1, 0]);
      _E.baseFor = (h) => 'http://127.0.0.1:1';
      expect((await _E.detect('h1', [_mini(id: 'mini.80'), r]))?.id, 'mini.one');
      expect((await _E.readOnce('h1', r, 'good'))?.peerCount, 7);
      expect(asked.toSet(), {'h1:8080:false'});
      expect(d.seen, ['GET /', 'POST /login', 'GET /st']);
    });

    test('لا بابٌ آخر إلّا لمن رفض 80 أو حوّل إلى https: ردٌّ عاديّ، وتحويلٌ داخليّ، وصمتٌ ⇒ طلبٌ واحد', () async {
      final asked = <String>[];
      _E.doorFor = (h, port, tls) {
        asked.add('$port');
        return 'http://127.0.0.1:1';
      };
      final rs = [_mini(id: 'mini.tls', more: {'base': {'tls': true, 'port': 8443}}), _mini(id: 'mini.alt', more: {'base': {'port': 8080}})];
      final replies = <String, bool? Function(CpeTurn t)>{
        'صفحةٌ أخرى': (t) {
          t.html('another device');
          return null;
        },
        'ترويسة عنوانٍ بلا تحويل': (t) {
          t.res.headers.set(HttpHeaders.locationHeader, 'https://10.0.0.1/');
          t.html('another device');
          return null;
        },
        'تحويلٌ داخليّ': (t) {
          t.redirect('/login.html');
          return null;
        },
        'صمت': (_) => false,
      };
      for (final e in replies.entries) {
        final d = await fake(e.value);
        _E.baseFor = (h) => 'http://${d.host}';
        expect(await _E.detect('h', rs), isNull, reason: e.key);
        expect(d.seen, ['GET /'], reason: e.key);
        // باب الوصفة يُحسب عند القراءة منه وحده
        expect(asked, isEmpty, reason: e.key);
      }
    });

    test('وصفتان بصفحةٍ فاصلةٍ واحدة: تُطلب مرّةً، ولكلٍّ شرطها عليها', () async {
      final d = await mini(on: (t) {
        if (t.hit.path != '/ver') return null;
        t.html('gen-B');
        return true;
      });
      CpeRecipe gen(String g) => _mini(id: 'mini.gen$g', more: {
            'detect': {'prio': 50, 'all': [{'in': 'body', 're': 'MiniRouter'}], 'probe': {'get': '/ver', 'all': [{'in': 'body', 're': 'gen-$g'}]}}
          });
      expect((await _E.detect(d.host, [gen('A'), gen('B')]))?.id, 'mini.genB');
      expect(d.seen, ['GET /', 'GET /ver']);
    });

    test('عنوان الجهاز كما يُبنى حقيقةً', () {
      _E.restoreSeams();
      expect([_E.baseFor('10.0.0.2'), _E.doorFor('10.0.0.2', 443, true), _E.doorFor('10.0.0.2', 8443, true), _E.doorFor('10.0.0.2', 8080, false)],
          ['http://10.0.0.2', 'https://10.0.0.2', 'https://10.0.0.2:8443', 'http://10.0.0.2:8080']);
    });

    group('الصفحة الأولى معه (look)', () {
      test('بلا وصفات: طلبٌ واحد وصفحته كما ردّت — وdetect لا يسأل أصلاً', () async {
        final d = await fake((t) {
          t.html('<title>X1</title>');
          return null;
        }, server: 'Httpd/1.0');
        final s = await _E.look(d.host, const []);
        expect([s.recipe, s.miss, s.page!.status, s.page!.headers['server'], s.page!.body, s.page!.tls], [null, CpeMiss.none, 200, 'Httpd/1.0', '<title>X1</title>', false]);
        expect([s.page!.port, s.page!.host, s.page!.path], [d.port, d.host, '/'], reason: 'منفذٌ حدّده الوكيل هو الباب');
        expect(d.seen, ['GET /']);
        expect(await _E.detect(d.host, const []), isNull);
        expect(d.hits.length, 1);
      });

      test('وصفةٌ تطابق ⇒ هي وصفحته بطلب detect نفسه؛ وتعادلٌ ⇒ tie لا «لا تطابق»', () async {
        final d = await mini();
        final hit = await _E.look(d.host, [_mini()]);
        expect([hit.recipe?.id, hit.miss, hit.page?.body.contains('MiniRouter')], ['mini.one', null, true]);
        expect(d.seen, ['GET /']);
        final tie = await _E.look(d.host, [_mini(), _mini(id: 'mini.two')]);
        expect([tie.recipe, tie.miss, tie.page?.status], [null, CpeMiss.tie, 200]);
      });

      test('جهازٌ يقطع الاتّصال ⇒ silent بلا صفحة ولا بابٍ ثانٍ', () async {
        final d = await fake((t) => false), other = await mini();
        _E.baseFor = (_) => 'http://${d.host}';
        _E.doorFor = (_, __, ___) => 'http://${other.host}';
        expect(await _E.look('10.0.0.7', const []), (recipe: null, page: null, miss: CpeMiss.silent));
        expect([d.hits.length, other.hits.length], [1, 0]);
      });

      test('واجهته على https وحدها ⇒ يُسأل 443 مرّةً للبصمة، ولو لم تكن لوصفةٍ عليه', () async {
        final closed = await mini();
        final base = 'http://${closed.host}';
        await closed.stop();
        final web = await mini();
        final doors = <String>[];
        _E.baseFor = (_) => base;
        _E.doorFor = (h, port, tls) {
          doors.add('$h $port $tls');
          return 'http://${web.host}';
        };
        final s = await _E.look('10.0.0.7', [_mini()]);
        expect([s.recipe, s.miss, s.page?.port, s.page?.tls], [null, CpeMiss.none, 443, true], reason: 'الوصفة لباب 80 لا لهذا');
        expect([doors, web.seen], [['10.0.0.7 443 true'], ['GET /']]);
        expect(await _E.detect('10.0.0.7', [_mini()]), isNull);
        expect(web.hits.length, 1, reason: 'detect لا يطرق باباً ليست لوصفةٍ عليه');
      });

      test('«IP:منفذ» جهازٌ بعينه: لا يُطرق 443 على عنوانه (جهازٌ آخر خلف التوجيه)', () async {
        final closed = await mini(), web = await mini();
        final host = closed.host;
        await closed.stop();
        _E.doorFor = (_, __, ___) => 'http://${web.host}';
        expect((await _E.look(host, const [])).miss, CpeMiss.silent);
        expect(web.hits, isEmpty);
      });

      test('يحوّل إلى https: صفحته هناك — وإن صمتَ هناك فتحويله هو ما نعرفه', () async {
        final d = await fake((t) {
          t.redirect('https://10.0.0.7/login');
          return null;
        }, server: 'Front');
        final web = await mini();
        final door = 'http://${web.host}';
        _E.baseFor = (_) => 'http://${d.host}';
        _E.doorFor = (_, __, ___) => door;
        final there = await _E.look('10.0.0.7', const []);
        expect([there.page?.port, there.page?.tls, there.page?.body.contains('MiniRouter'), there.miss], [443, true, true, CpeMiss.none]);
        await web.stop();
        final only = await _E.look('10.0.0.7', const []);
        expect([only.page?.port, only.page?.tls, only.page?.status, only.page?.headers['location'], only.miss], [80, false, 302, 'https://10.0.0.7/login', CpeMiss.none]);
      });

      test('طابق أوّلُه وصفةً ولم تصل صفحة تأكيدها ⇒ unsure لا «لا تطابق» — ووصفةٌ أدنى تطابقه تُقبل', () async {
        var ver = 'cut';
        final d = await fake((t) {
          if (t.hit.path == '/ver' && ver == 'cut') return false;
          t.html(t.hit.path == '/ver' ? ver : '<title>MiniRouter</title>');
          return null;
        });
        CpeRecipe at(int prio, String id, {bool probe = true}) => _mini(id: id, more: {
              'detect': {
                'prio': prio, 'all': [{'in': 'body', 're': 'MiniRouter'}],
                if (probe) 'probe': {'get': '/ver', 'all': [{'in': 'body', 're': 'gen-A'}]}
              }
            });
        final cut = await _E.look(d.host, [at(50, 'mini.a')]);
        expect([cut.recipe, cut.miss, cut.page?.body], [null, CpeMiss.unsure, '<title>MiniRouter</title>']);
        final low = await _E.look(d.host, [at(50, 'mini.a'), at(10, 'mini.low', probe: false)]);
        expect([low.recipe?.id, low.miss], ['mini.low', null]);
        ver = 'gen-B';
        expect((await _E.look(d.host, [at(50, 'mini.a')])).miss, CpeMiss.none, reason: 'ردّت الصفحة وليست له');
        ver = 'gen-A';
        expect((await _E.look(d.host, [at(50, 'mini.a')])).recipe?.id, 'mini.a');
      });

      test('حوّل إلى https وعليه وصفة: صمتَ هناك ⇒ unsure — وبابٌ مقفول، أو بابٌ للبصمة وحدها ⇒ «لا تطابق»', () async {
        final d = await fake((t) {
          t.redirect('https://10.0.0.7/login');
          return null;
        });
        final web = await fake((t) => false);
        final door = 'http://${web.host}';
        _E.baseFor = (_) => 'http://${d.host}';
        _E.doorFor = (_, __, ___) => door;
        final tls = _mini(more: {'base': {'tls': true}});
        final cut = await _E.look('10.0.0.7', [tls]);
        expect([cut.recipe, cut.miss, cut.page?.status], [null, CpeMiss.unsure, 302]);
        expect((await _E.look('10.0.0.7', [_mini()])).miss, CpeMiss.none);
        await web.stop();
        expect((await _E.look('10.0.0.7', [tls])).miss, CpeMiss.none);
      });

      test('ردّ من باب وصفةٍ ولم تطابقه ⇒ لا بابَ آخر للبصمة', () async {
        final closed = await mini();
        final base = 'http://${closed.host}';
        await closed.stop();
        final alt = await fake((t) {
          t.html('<title>Other</title>');
          return null;
        });
        final asked = <int>[];
        _E.baseFor = (_) => base;
        _E.doorFor = (_, port, __) {
          asked.add(port);
          return 'http://${alt.host}';
        };
        final s = await _E.look('10.0.0.7', [_mini(more: {'base': {'port': 8080}})]);
        expect([s.recipe, s.miss, s.page?.port, s.page?.tls], [null, CpeMiss.none, 8080, false]);
        expect([asked.toSet(), alt.hits.length], [{8080}, 1]);
      });
    });

    test('جهازٌ لا يردّ ⇒ null بلا خطأ', () async {
      final d = await mini(on: (_) => false);
      expect(await _E.detect(d.host, [_mini()]), isNull);
      final gone = d.host;
      await d.stop();
      expect(await _E.detect(gone, [_mini()]), isNull);
    });
  });
}
