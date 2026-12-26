// طرف-لطرف: جهاز GoAhead (تنيدا) وهميّ + وصفة tenda.goahead ⇒ المحرّك ينفّذها ويقرأ — برهان أنّ «وصفة بيانات» تقرأ جهازاً حقيقيّ الشكل.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/net/cpe_recipe.dart';
import 'package:rad_mysvcs/core/net/cpe_recipe_engine.dart';

class _FakeGoAhead {
  late HttpServer server;
  String pass = 'sub-pass';
  bool busy = false;
  int logins = 0, wrong = 0, status = 0, logouts = 0;
  bool md5Page = false; // جيل getstok: صفحة الدخول نفسها ومعها md5.js
  bool noCounter = false; // فيرموير بلا عدّاد متّصلين ⇒ يُعدّون من القائمة

  String get host => '127.0.0.1:${server.port}';
  String get b64 => base64.encode(utf8.encode(pass));

  Future<void> start() async {
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((req) async {
      final res = req.response..headers.set('Server', 'GoAhead-Webs');
      final path = req.uri.path;
      final cookie = req.headers.value(HttpHeaders.cookieHeader) ?? '';
      if (path == '/') {
        res.statusCode = 302;
        res.headers.set(HttpHeaders.locationHeader, 'http://$host/login.html');
      } else if (path == '/login.html') {
        res.headers.contentType = ContentType.html;
        res.write('<html><head><title>Tenda | LOGIN</title>${md5Page ? '<script src="/js/libs/md5.js"></script>' : ''}</head>'
            '<body><form method="post" action="/login/Auth"><input type="hidden" name="password"></form></body></html>');
      } else if (path == '/login/Auth') {
        logins++;
        final body = await utf8.decoder.bind(req).join();
        final sent = Uri.splitQueryString(body)['password'];
        if (busy) {
          res.statusCode = 302;
          res.headers.set(HttpHeaders.locationHeader, 'http://$host/login.html?2');
        } else if (sent == b64) {
          res.headers.add(HttpHeaders.setCookieHeader, 'ecos_pw=$b64; path=/');
          res.statusCode = 302;
          res.headers.set(HttpHeaders.locationHeader, 'http://$host/index.html');
        } else {
          wrong++;
          res.statusCode = 302;
          res.headers.set(HttpHeaders.locationHeader, 'http://$host/login.html?1');
        }
      } else if (path.startsWith('/goform/')) {
        if (!cookie.contains('ecos_pw=$b64')) {
          res.statusCode = 302;
          res.headers.set(HttpHeaders.locationHeader, 'http://$host/login.html');
        } else if (path == '/goform/loginOut') {
          await utf8.decoder.bind(req).join();
          logouts++;
          res.write('{"errCode":"0"}');
        } else {
          // كالجهاز الحقيقيّ: ما طُلب باسمه وحده — والوحدة تُطلب deviceStatistics وتُردّ deviceStastics (خطأ الشركة الإملائيّ)
          final asked = (req.uri.queryParameters['modules'] ?? '').split(',').toSet();
          if (path == '/goform/getStatus') status++;
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode(path == '/goform/getStatus'
              ? {
                  if (asked.contains('deviceStatistics'))
                    'deviceStastics': {if (!noCounter) 'statusOnlineNumber': '7', 'statusDownSpeed': '120'},
                  if (asked.contains('systemInfo')) 'systemInfo': {'wanType': 'pppoe', 'wanConnectTime': '99999', 'softVersion': 'V12.01.01.42_multi'},
                  if (asked.contains('wanAdvCfg')) 'wanAdvCfg': {'wanType': 'pppoe', 'wanSpeedCurrent': '100'},
                }
              : {
                  if (asked.contains('onlineList')) 'onlineList': [for (var i = 0; i < 3; i++) {'qosListMac': 'aa:bb:cc:00:00:0$i'}],
                }));
        }
      } else {
        res.statusCode = 404;
      }
      await res.close();
    });
  }

  Future<void> stop() => server.close(force: true);
}

void main() {
  late CpeRecipe recipe;
  late _FakeGoAhead d;
  setUpAll(() {
    final j = jsonDecode(File('test/support/cpe_recipes/tenda_goahead.json').readAsStringSync()) as Map<String, dynamic>;
    recipe = CpeRecipe.parse(j)!;
  });
  setUp(() async {
    CpeRecipeEngine.reset();
    CpeRecipeEngine.baseFor = (h) => 'http://$h';
    d = _FakeGoAhead();
    await d.start();
  });
  tearDown(() async {
    CpeRecipeEngine.baseFor = (h) => 'http://$h';
    await d.stop();
  });

  test('التعرّف: GoAhead + تحويل ⇒ الوصفة تُطابق (بلا دخول)', () async {
    final m = await CpeRecipeEngine.detect(d.host, [recipe]);
    expect(m?.id, 'tenda.goahead.base');
    expect(d.logins, 0, reason: 'التعرّف بلا دخول');
  });

  test('قراءةٌ طرف-لطرف: دخول base64 ⇒ getStatus ⇒ لقطةٌ بالحقول المعروفة والنوع يقود العرض', () async {
    final snap = await CpeRecipeEngine.readOnce(d.host, recipe, 'sub-pass');
    expect(snap, isNotNull, reason: '${CpeRecipeEngine.lastIssue(d.host)}');
    expect([snap!.vendor, snap.recipeKind, snap.isRouter, snap.isRecipe], ['tenda', 'router', true, true]);
    expect([snap.peerCount, snap.wanType, snap.wanLinkMbps, snap.wanOnlineSeconds], [7, 'PPPoE', 100, 99999]);
    expect(snap.firmware, 'V12.01.01.42_multi');
    expect([d.logins, d.status, d.logouts], [1, 1, 1], reason: 'دخولٌ وقراءةٌ وخروج — لا جلسة تبقى على الراوتر');
  });

  test('فيرموير بلا عدّاد ⇒ يُعدّ المتّصلون من قائمتهم', () async {
    d.noCounter = true;
    expect((await CpeRecipeEngine.readOnce(d.host, recipe, 'sub-pass'))?.peerCount, 3);
  });

  test('الجيل الثاني (صفحته بـmd5.js) ليس لهذه الوصفة ⇒ لا كلمة سرٍّ تُرسل إليه', () async {
    d.md5Page = true;
    expect(await CpeRecipeEngine.detect(d.host, [recipe]), isNull);
    expect(d.logins, 0);
  });

  test('كلمة سرٍّ غلط ⇒ rejected ولا يُعاد، ووصفته لا تحتمل ثانيةً (max_tries 1) ⇒ غيرها بعد الراحة أو التحديث', () async {
    expect(await CpeRecipeEngine.readOnce(d.host, recipe, 'wrong'), isNull);
    expect(CpeRecipeEngine.lastIssue(d.host)?.issue, CpeIssue.rejected);
    expect(await CpeRecipeEngine.readOnce(d.host, recipe, 'wrong'), isNull);
    expect(d.logins, 1, reason: 'المرفوض لا يُرسل ثانيةً');
    expect(await CpeRecipeEngine.readOnce(d.host, recipe, 'sub-pass'), isNull);
    expect([CpeRecipeEngine.lastIssue(d.host)?.issue, d.logins], [CpeIssue.rejected, 1]);
    CpeRecipeEngine.forget(d.host);
    final ok = await CpeRecipeEngine.readOnce(d.host, recipe, 'sub-pass');
    expect(ok, isNotNull, reason: 'اعتمادٌ آخر يُجرَّب');
  });

  test('مشغول ⇒ busy بلا لقطة', () async {
    d.busy = true;
    expect(await CpeRecipeEngine.readOnce(d.host, recipe, 'sub-pass'), isNull);
    expect(CpeRecipeEngine.lastIssue(d.host)?.issue, CpeIssue.busy);
  });

  test('جهازٌ لا يجاوب ⇒ unreachable', () async {
    final host = d.host;
    await d.stop();
    expect(await CpeRecipeEngine.readOnce(host, recipe, 'sub-pass'), isNull);
    expect(CpeRecipeEngine.lastIssue(host)?.issue, anyOf(CpeIssue.unreachable, CpeIssue.readFailed));
    d = _FakeGoAhead();
    await d.start();
  });
}
