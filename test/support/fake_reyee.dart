// راوتر Ruijie Reyee وهميّ على 127.0.0.1 بالقواعد المقيسة حيّاً (٢١ ديسمبر ٢٠٢٦) وبردود الطُّرز الأربعة نفسها ([ReyeeFixture]):
// صفحة دخولٍ بعدّاد المحاولات وثابت التعمية (وبـ«username: 'admin'» في طرازين)، دخول GibberishAES يُفكّ ويُقارن، رفضٌ يزيد العدّاد،
// ثلاثٌ متتالية ⇒ ردٌّ نصّيّ بمهلة، عشرٌ ⇒ قفل ١٠ دقائق، جلساتٌ متعدّدة لا تطرد إحداها الأخرى، cmdArr بعدّة devSta.get، خروجٌ ⇒ 403.
// والواي فاي (acConfig.get/set وحدة wireless — الحفظ يُقبل إن لم يتغيّر فيه غير كلمة الشبكات الرئيسيّة) وزرّ الإقلاع (api/system reboot).
// ⛔ ما لا يُطلب أبداً يُسجَّل في [forbidden]: `devSta.get wireless/network`، وأيّ method غير devSta.get وacConfig.get/set wireless،
// وأيّ api/system غير reboot، وحفظٌ غيّر حقلاً آخر.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' show md5;
import 'package:rad_mysvcs/core/net/reyee_service.dart';

import 'reyee_fixtures.dart';
import 'reyee_wifi_fixtures.dart';

/// ثابت التعمية كما في صفحات الأجهزة الأربعة، ومفتاحه بعد الفكّ.
const reyeePageConst = 'U2FsdGVkX19ecPYL/ZAlcSG29wb6ivqD9YjEM30k1h8=';
const reyeePageKey = r'RjYkhwzx$2018!';

class FakeReyee {
  FakeReyee(this.fx, {this.password = 'Rj-Test-Pass1'});

  final ReyeeFixture fx;
  String password;
  late HttpServer server;
  String get host => '127.0.0.1:${server.port}';

  /// عدّاد المحاولات الخاطئة (للعملاء كلّهم) وثانية آخر تغيّر، والمتتالية منها.
  int loginNum = 0;
  int loginTime = 1797800000;
  int consecutive = 0;
  int? cooldownLeft;

  /// الصفحة بلا ثابت التعمية أو بلا العدّاد (صيغةٌ جديدة) — لا يجب أن يُرسل شيء.
  bool pageWithoutConst = false;
  bool pageWithoutCounter = false;

  /// الردود نصوصاً (JSON داخل نصّ) كما تقبلها الصفحة أيضاً.
  bool stringItems = false;

  final sessions = <String, String>{};
  int pages = 0;
  int logins = 0;
  int wrong = 0;
  int logouts = 0;
  int cmds = 0;
  int overviewReads = 0;
  final paths = <String>[];
  final asked = <List<String>>[];
  final forbidden = <String>[];
  final passwordsSeen = <String>[];
  final usernamesSeen = <String?>[];
  final loginParams = <Map<String, dynamic>>[];
  final badSign = <String>[];
  final bodies = <String>[];

  /// إعداد الواي فاي المخزَّن (يتغيّر بالحفظ)، وما حُفظ، وما أُرسل من أوامر إقلاع.
  late Map<String, dynamic> wireless = jsonDecode(jsonEncode(reyeeWirelessByModel[fx.model])) as Map<String, dynamic>;
  int wifiReads = 0;
  int wifiSets = 0;
  int reboots = 0;
  final wifiSetBodies = <Map<String, dynamic>>[];

  /// ما غيّره آخر حفظ («wlanId:password» / «wlanId:ssidName»).
  List<String> lastChanges = const [];

  /// الحفظ يُرفض صراحةً · يُقبل ولا يُكتب · يُكتب ولا يظهر إلّا بعد [wifiLagReads] قراءات · الإقلاع يقطع بلا ردّ.
  bool wifiSetRefused = false;
  bool wifiSetIgnored = false;
  int wifiLagReads = 0;
  bool rebootSilent = false;
  Map<String, dynamic>? _pendingWifi;
  final _rnd = Random(7);

  int _nowSec() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  String _hex(int n) => List.generate(n, (_) => _rnd.nextInt(16).toRadixString(16)).join();

  Future<void> start() async {
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen(_handle);
  }

  Future<void> stop() => server.close(force: true);

  /// انتظار سكون الطلبات (خروجٌ لم يُنتظر، طلبات تعرّف العائلات الأخرى).
  Future<void> settle() async {
    final sw = Stopwatch()..start();
    var seen = paths.length;
    var quietSince = sw.elapsedMilliseconds;
    while (sw.elapsedMilliseconds < 5000) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (paths.length != seen) {
        seen = paths.length;
        quietSince = sw.elapsedMilliseconds;
      } else if (sw.elapsedMilliseconds - quietSince >= 250) {
        return;
      }
    }
  }

  /// تنتهي جلسةٌ من جهة الجهاز (مهلة) — قراءتها بعدها 403.
  void expireAll() => sessions.clear();

  String page() {
    final user = fx.sendsUsername;
    final model = fx.model;
    final appUrl = user
        ? 'appUrl = `\${appDomain}?s=\${"TESTSN0000001"}&d=\${"$model"}&m=\${_mac.replace(/\\s*[:|\\.]\\s*/g, "")}&l=90`'
        : "appUrl = appDomain + '?s=' + \"TESTSN0000001\" + '&d=' + \"$model\"+ '&m=' + _mac.replace(/\\s*[:|\\.]\\s*/g, \"\")";
    return '''<!DOCTYPE html>
<html>
<head>
  <meta charset="utf-8">
  <title>${user ? 'Ruijie' : ''}</title>
  <link rel="shortcut icon" href="/luci-static/${fx.theme}/favicon.ico">
</head>
<body>
  <script src="/luci-static/${fx.theme}/static/aes.js"></script>
  <script type="text/javascript">
    var INITPATH = '';
    var url = "/cgi-bin/luci/api/auth";
    var title = 'Eweb';
    ${pageWithoutConst ? 'var k = window.k' : "var k = GibberishAES.dec('$reyeePageConst', 'eweb').replace(/\\s+/g, '')"}
    var errtimes = 0
    var appUrl = ''
    ${pageWithoutCounter ? '' : 'var loginNum = +("$loginNum")'}
    var loginTime = +("$loginTime")
    var _mac = "C0:FF:EE:00:00:01"
    $appUrl
    var app = {
      onLogin: function (autoLogin) {
        ${user ? "var username = 'admin';" : "var u_name = '';"}
        let curTime = new Date().getTime() / 1000
        let isInit = false
        if(loginNum > 9){
          isInit = curTime - loginTime > 600
        }
        this.onPost({
          data: {
            method: "login",
            params: {
              password: !autoLogin ? GibberishAES.enc(passwordEl.value, k).replace(/\\s+/g, '') : passwordEl
                .value,
              ${user ? 'username: username,' : ''}
              time: curTime.toFixed(0),
              encry: true,
              limit: '' === 'true',
              setInit: isInit
            }
          },
          url: url,
        })
      }
    }
  </script>
</body>
</html>''';
  }

  Object _item(Object v) => stringItems && v is Map ? jsonEncode(v) : v;

  /// ردّ وحدة: من ردود الطراز، وoverview من نبضاته الثلاث بالدور (أرقامٌ تتغيّر كالجهاز)، وflowDown في EW1300G يتحرّك مع النبضات.
  Object _module(String m) {
    if (m == 'overview') {
      final ov = fx.modules['overview'];
      if (ov is! Map) return '';
      final p = fx.overviewPulses[overviewReads++ % fx.overviewPulses.length];
      return _item(p);
    }
    if (m == 'user_list') {
      final u = fx.modules['user_list'];
      if (u is Map && cmds > 1) {
        // معدّلات الأجهزة تتحرّك (نصوصٌ كالجهاز) حين يعطيها الطراز
        final shift = cmds;
        final list = [
          for (final c in (u['list'] as List).cast<Map>())
            {
              ...c.cast<String, Object?>(),
              if ('${c['flowDown']}'.isNotEmpty) 'flowDown': '${int.parse('${c['flowDown']}') + shift * 1000}',
              if ('${c['flowUp']}'.isNotEmpty) 'flowUp': '${int.parse('${c['flowUp']}') + shift * 100}',
            },
        ];
        return _item({...u.cast<String, Object?>(), 'list': list});
      }
      return _item(u ?? '');
    }
    return _item(fx.modules[m] ?? '');
  }

  bool _signOk(HttpRequest req, String body) {
    const salt = r'Web@Rj$2020!';
    final a = req.headers.value('Content-Accept');
    final b = req.headers.value('Contents-Accept');
    return a == md5.convert(utf8.encode('$salt${utf8.encode(body).length}')).toString() &&
        b == md5.convert(utf8.encode('$salt$body')).toString();
  }

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    paths.add(path);
    final res = req.response;
    final body = await utf8.decoder.bind(req).join();
    bodies.add(body);
    try {
      if (req.method == 'GET' && path == '/') {
        res.headers.contentType = ContentType.html;
        res.write('<html><script>window.location.href = "./cgi-bin/luci/?stamp=" + time;</script></html>');
      } else if (req.method == 'GET' && path == '/cgi-bin/luci/') {
        pages++;
        res.headers.contentType = ContentType('text', 'html', charset: 'utf-8');
        res.write(page());
      } else if (req.method == 'POST' && path == '/cgi-bin/luci/api/auth') {
        _auth(res, body);
      } else if (req.method == 'POST' && path == '/cgi-bin/luci/api/system') {
        final sid = req.uri.queryParameters['auth'] ?? '';
        final cookie = req.headers.value(HttpHeaders.cookieHeader) ?? '';
        final want = sessions[sid];
        if (want == null || !cookie.contains(want)) {
          res.statusCode = 403;
        } else {
          if (!_signOk(req, body)) badSign.add(path);
          final j = jsonDecode(body) as Map<String, dynamic>;
          if (j['method'] != 'reboot' || j.containsKey('params') && j['params'] != null) {
            forbidden.add('system:${j['method']}');
            res.write('{"code":1,"data":null}');
          } else {
            reboots++;
            sessions.clear();
            if (rebootSilent) {
              await res.detachSocket().then((s) => s.destroy());
              return;
            }
            res.write('{"code":0,"id":null,"error":null,"data":{}}');
          }
        }
      } else if (req.method == 'POST' && (path == '/cgi-bin/luci/api/cmd' || path == '/cgi-bin/luci/api/common')) {
        final sid = req.uri.queryParameters['auth'] ?? '';
        final cookie = req.headers.value(HttpHeaders.cookieHeader) ?? '';
        final want = sessions[sid];
        if (want == null || !cookie.contains(want)) {
          res.statusCode = 403;
        } else {
          if (!_signOk(req, body)) badSign.add(path);
          final j = jsonDecode(body) as Map<String, dynamic>;
          if (path.endsWith('/common')) {
            if (j['method'] == 'logout') {
              logouts++;
              sessions.remove(sid);
              res.write('{"code":0,"id":null,"error":null,"data":{}}');
            } else {
              forbidden.add('common:${j['method']}');
              res.write('{"code":1,"data":null}');
            }
          } else {
            cmds++;
            final params = (j['params'] as Map)['params'] as List;
            if ((j['params'] as Map)['device'] != 'pc' || j['method'] != 'cmdArr') forbidden.add('cmd shape');
            final mods = <String>[];
            final out = <Object>[];
            for (final it in params.cast<Map>()) {
              final m = '${(it['params'] as Map)['module']}';
              mods.add(m);
              if (it['method'] == 'acConfig.get' && m == 'wireless') {
                out.add(_item(_wifiRead()));
              } else if (it['method'] == 'acConfig.set' && m == 'wireless') {
                out.add(_wifiSet((it['params'] as Map)['data']));
              } else if (it['method'] != 'devSta.get') {
                forbidden.add('${it['method']}:$m');
                out.add('');
              } else if (m == 'wireless' || m == 'network') {
                forbidden.add('config:$m');
                out.add('');
              } else {
                if (m == 'user_list') {
                  final d = (it['params'] as Map)['data'];
                  if (d is! Map || d['devType'] != 'all' || d['dataType'] != 'timely') forbidden.add('user_list without timely');
                }
                out.add(_module(m));
              }
            }
            asked.add(mods);
            res.headers.contentType = ContentType.json;
            res.write(jsonEncode({'code': 0, 'id': null, 'error': null, 'data': out}));
          }
        }
      } else {
        res.statusCode = 404;
      }
    } catch (e) {
      res.statusCode = 500;
    }
    await res.close();
  }

  Map<String, dynamic> _wifiRead() {
    wifiReads++;
    if (_pendingWifi != null) {
      if (wifiLagReads > 0) {
        wifiLagReads--;
      } else {
        wireless = _pendingWifi!;
        _pendingWifi = null;
      }
    }
    final now = '${_nowSec()}';
    return {...jsonDecode(jsonEncode(wireless)) as Map<String, dynamic>, 'configTime': now, 'currentTime': now, 'configId': now};
  }

  static bool _isMain(Map e) => (e['wlanId'] == '1' || e['wlanId'] == '2') && e['guest'] != 'true';

  /// الحفظ كما يقبله الجهاز — ولكنّ أيّ تغييرٍ غير كلمة الشبكات الرئيسيّة غير المفتوحة يُسجَّل محظوراً (الاختبار يفشل).
  Object _wifiSet(Object? data) {
    wifiSets++;
    if (data is! Map) {
      forbidden.add('wireless set without data');
      return {'code': 1};
    }
    final d = jsonDecode(jsonEncode(data)) as Map<String, dynamic>;
    wifiSetBodies.add(d);
    for (final k in ['configId', 'configTime', 'currentTime']) {
      if (d.containsKey(k)) forbidden.add('wireless set carries $k');
    }
    // ما يقرؤه الجهاز يحمل configId/configTime/currentTime، والصفحة تحذفها قبل الحفظ ⇒ لا تُقارن
    final keys = wireless.keys.toSet()..removeAll(const ['configId', 'configTime', 'currentTime']);
    final sent = d.keys.toSet();
    if (keys.difference(sent).isNotEmpty || sent.difference(keys).isNotEmpty) forbidden.add('wireless set keys changed');
    for (final k in keys.intersection(sent)) {
      if (k == 'ssidList') continue;
      if (jsonEncode(wireless[k]) != jsonEncode(d[k])) forbidden.add('wireless set changed $k');
    }
    final a = (wireless['ssidList'] as List).cast<Map>(), b = ((d['ssidList'] as List?) ?? const []).cast<Map>();
    if (a.length != b.length) forbidden.add('wireless set ssid count changed');
    final changes = <String>[];
    final newPw = <String>{};
    for (var i = 0; i < a.length && i < b.length; i++) {
      final x = Map<String, dynamic>.from(a[i]), y = Map<String, dynamic>.from(b[i]);
      final main = _isMain(x);
      for (final f in const ['password', 'ssidName']) {
        if ('${y[f]}' == '${x[f]}') continue;
        final allowed = main && (f == 'ssidName' || x['encryptionMode'] != 'open');
        if (allowed) {
          changes.add('${x['wlanId']}:$f');
          if (f == 'password') newPw.add('${y[f]}');
        } else {
          forbidden.add('wireless set changed $f of ${x['wlanId']}');
        }
      }
      x
        ..remove('password')
        ..remove('ssidName');
      y
        ..remove('password')
        ..remove('ssidName');
      if (jsonEncode(x) != jsonEncode(y)) forbidden.add('wireless set changed ssid ${x['wlanId']}');
    }
    if (newPw.length > 1) forbidden.add('main passwords differ');
    final names = [for (final e in b) '${e['ssidName']}'];
    if (names.toSet().length != names.length) forbidden.add('duplicate ssid names (the device would merge them)');
    lastChanges = changes;
    if (wifiSetRefused) return {'code': 2, 'result': 'fail'};
    if (!wifiSetIgnored) _pendingWifi = d;
    if (wifiLagReads == 0 && !wifiSetIgnored) {
      wireless = d;
      _pendingWifi = null;
    }
    return '';
  }

  void _auth(HttpResponse res, String body) {
    final j = jsonDecode(body) as Map<String, dynamic>;
    final p = (j['params'] as Map).cast<String, dynamic>();
    loginParams.add(p);
    res.headers.contentType = ContentType.json;
    if (j['method'] != 'login' || p['encry'] != true || p['setInit'] != false || p['limit'] != false || !RegExp(r'^\d{9,11}$').hasMatch('${p['time']}')) {
      forbidden.add('login shape');
      res.write('{"code":1,"data":null}');
      return;
    }
    final left = cooldownLeft;
    if (left != null) {
      res.write(jsonEncode({'code': 0, 'id': null, 'error': null, 'data': 'Failed 3 times. Wait $left seconds.'}));
      return;
    }
    if (loginNum > 9 && _nowSec() - loginTime <= 600) {
      res.write('{"code":0,"id":null,"error":null,"data":{"result":"fail"}}');
      return;
    }
    logins++;
    final pw = ReyeeCrypto.decrypt('${p['password']}', reyeePageKey);
    passwordsSeen.add(pw ?? '<undecryptable>');
    usernamesSeen.add(p['username'] as String?);
    final userOk = fx.sendsUsername ? p['username'] == 'admin' : !p.containsKey('username');
    if (pw != password || !userOk) {
      wrong++;
      loginNum++;
      consecutive++;
      loginTime = _nowSec();
      if (consecutive >= 3) cooldownLeft = 45;
      res.write('{"code":0,"id":null,"error":null,"data":{"result":"fail"}}');
      return;
    }
    loginNum = 0;
    consecutive = 0;
    final sid = _hex(32);
    final ck = _hex(32);
    sessions[sid] = ck;
    res.headers.add(HttpHeaders.setCookieHeader, 'TESTSN0000001=$ck; HttpOnly; path=/cgi-bin/luci');
    res.write(jsonEncode({
      'code': 0,
      'id': null,
      'error': null,
      'data': {'token': _hex(32), 'sid': sid, 'sn': 'TESTSN0000001'},
    }));
  }
}
