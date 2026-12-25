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
  int logins = 0, wrong = 0, status = 0;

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
      } else if (path == '/goform/getStatus') {
        if (!cookie.contains('ecos_pw=$b64')) {
          res.statusCode = 302;
          res.headers.set(HttpHeaders.locationHeader, 'http://$host/login.html');
        } else {
          status++;
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode({
            'deviceStastics': {'statusOnlineNumber': '7', 'statusDownSpeed': '120'},
            'systemInfo': {'wanType': 'pppoe', 'wanConnectTime': '99999'},
            'wanAdvCfg': {'wanSpeedCurrent': '100'},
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
    expect([snap.peerCount, snap.wanType, snap.wanLinkMbps, snap.wanOnlineSeconds], [7, 'pppoe', 100, 99999]);
    expect(d.logins, 1);
    expect(d.status, 1);
  });

  test('كلمة سرٍّ غلط ⇒ rejected ولا يُعاد', () async {
    expect(await CpeRecipeEngine.readOnce(d.host, recipe, 'wrong'), isNull);
    expect(CpeRecipeEngine.lastIssue(d.host)?.issue, CpeIssue.rejected);
    expect(await CpeRecipeEngine.readOnce(d.host, recipe, 'wrong'), isNull);
    expect(d.logins, 1, reason: 'المرفوض لا يُرسل ثانيةً');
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
