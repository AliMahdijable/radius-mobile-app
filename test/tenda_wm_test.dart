// راوتر Tenda «Web Master» (نظام Http Server/reasy-ui — غير GoAhead): قارئٌ بقوالب بنية الردود، وراوترٌ وهميّ بالقواعد المقيسة
// (دخول md5(pwd) + كوكي password، ردٌّ رقميّ 0/1/2/3/4، GetRouterStatus، WifiBasicGet/Set، exit)، ثمّ القراءة والواي فاي والريبوت.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/core/net/tenda_wm_service.dart';
import 'package:rad_mysvcs/models/device_health.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _router({String clients = '7', String ver = 'V16.03.09.17_multi', String mode = 'router'}) => {
      'clientNum': clients,
      'workMode': mode,
      'onlineUpgradeInfo': {'curVersion': ver, 'newVersionExist': '0'},
      'wanInfo': [
        {'wanStatus': '1', 'wanIp': '100.66.3.21', 'wanUploadSpeed': '12', 'wanDownloadSpeed': '240', 'wanConnectTime': '98765'}
      ],
      'countryCode': 'IQ',
      'usbNum': '0',
    };

Map<String, dynamic> _wifi() => {
      'wrlEn': '1', 'security': 'wpawpa2psk', 'ssid': 'HomeNet', 'hideSsid': '0', 'wrlPwd': 'secret123', //
      'wrlEn_5g': '1', 'security_5g': 'wpawpa2psk', 'ssid_5g': 'HomeNet_5G', 'hideSsid_5g': '0', 'wrlPwd_5g': 'secret123',
    };

/// راوترٌ وهميّ بقواعد Web Master المقيسة.
class _FakeWm {
  late HttpServer server;
  String pass = 'admin123';
  final sessions = <String>{};
  int logins = 0, wrong = 0, logouts = 0, getStatus = 0;
  int maxWrong = 3; // يقفل بعد ٣ غلط
  bool busy = false; // ردّ ٣: مدخولٌ من مكانٍ آخر
  final paths = <String>[];
  final passwordsSeen = <String>[];
  Map<String, dynamic> wifi = _wifi();
  int _n = 0;

  String get host => '127.0.0.1:${server.port}';
  String get md5pass => md5.convert(utf8.encode(pass)).toString();

  Future<void> start() async {
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((req) async {
      final path = req.uri.path;
      paths.add(path);
      final res = req.response..headers.set('Server', 'Http Server');
      final cookie = RegExp(r'password=([^;]+)').firstMatch(req.headers.value(HttpHeaders.cookieHeader) ?? '')?.group(1);
      final authed = cookie != null && sessions.contains(cookie);
      if (path == '/') {
        res.statusCode = 302;
        res.headers.set(HttpHeaders.locationHeader, 'http://$host/main.html');
      } else if (path == '/login/Auth' && req.method == 'POST') {
        logins++;
        final q = Uri.splitQueryString(await utf8.decoder.bind(req).join());
        passwordsSeen.add(q['password'] ?? '');
        if (busy) {
          res.write('3');
        } else if (wrong >= maxWrong) {
          res.write('4');
        } else if (q['username'] != 'admin') {
          wrong++;
          res.write('2');
        } else if (q['password'] != md5pass) {
          wrong++;
          res.write('1');
        } else {
          final s = 'S${_n++}';
          sessions.add(s);
          res.headers.add(HttpHeaders.setCookieHeader, 'password=$s; path=/');
          res.write('0');
        }
      } else if (path.startsWith('/goform/')) {
        if (path == '/goform/exit') {
          logouts++;
          if (cookie != null) sessions.remove(cookie);
          res.write('{"errCode":0}');
        } else if (!authed) {
          res.statusCode = 302;
          res.headers.set(HttpHeaders.locationHeader, 'http://$host/main.html');
        } else if (path == '/goform/GetRouterStatus') {
          getStatus++;
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode(_router()));
        } else if (path == '/goform/WifiBasicGet') {
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode(wifi));
        } else if (path == '/goform/WifiBasicSet' && req.method == 'POST') {
          final q = Uri.splitQueryString(await utf8.decoder.bind(req).join());
          for (final k in q.keys) {
            wifi[k] = q[k];
          }
          res.headers.contentType = ContentType.json;
          res.write('{"errCode":0}');
        } else if (path == '/goform/SysToolReboot' && req.method == 'POST') {
          await utf8.decoder.bind(req).join();
          res.headers.contentType = ContentType.json;
          res.write('{"errCode":0}');
        } else {
          res.statusCode = 404;
        }
      } else {
        res.statusCode = 404;
      }
      await res.close();
    });
  }

  Future<void> stop() => server.close(force: true);
}

class _WmFakeApi implements HttpClientAdapter {
  Map<String, Object?> defaults = {};

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    final Object data = o.uri.path == '/api/admin/device-defaults' ? {'success': true, 'defaults': defaults} : {'success': true};
    return ResponseBody.fromString(jsonEncode(data), 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('قراءة ردود Web Master (صرفة)', () {
    test('GetRouterStatus ⇒ العدّ والإصدار والوضع، والمورّد tendawm راوتر', () {
      final s = TendaWmParse.status(router: _router(), baseUrl: 'http://h')!;
      expect([s.vendor, s.isRouter, s.peerCount, s.firmware, s.mode], ['tendawm', true, 7, 'V16.03.09.17_multi', 'router']);
      final round = UbiquitiStatus.fromJson(s.toJson());
      expect([round.vendor, round.peerCount, round.isRouter], ['tendawm', 7, true]);
    });

    test('WifiBasicGet ⇒ الشبكتان باسميهما وكلمتيهما', () {
      final list = TendaWmWifi.parse(_wifi());
      expect(list.map((e) => [e.band, e.ssid, e.password, e.ref]).toList(), [
        ['2.4G', 'HomeNet', 'secret123', '24'],
        ['5G', 'HomeNet_5G', 'secret123', '5'],
      ]);
    });

    test('أمن none ⇒ لا كلمة سرّ تُعرض، وبنطاقٍ واحد', () {
      final list = TendaWmWifi.parse({'ssid': 'Open', 'security': 'none', 'wrlPwd': ''});
      expect([list.single.band, list.single.password, list.single.security], ['', null, 'مفتوحة']);
    });
  });

  group('الراوتر الوهميّ', () {
    late _FakeWm d;
    setUp(() async {
      TendaWmService.reset();
      d = _FakeWm();
      await d.start();
    });
    tearDown(() => d.stop());

    test('التعرّف: Server Http Server + تحويلٌ إلى main.html (بلا دخول)', () async {
      expect(await TendaWmService.detect(d.host), isTrue);
      expect(d.logins, 0);
    });

    test('قراءةٌ كاملة: دخول md5(pwd) + كوكي password ⇒ GetRouterStatus ⇒ خروجٌ دائماً', () async {
      final u = await TendaWmService.readOnce(d.host, 'admin123');
      expect([u?.vendor, u?.peerCount, u?.firmware], ['tendawm', 7, 'V16.03.09.17_multi']);
      expect([d.logins, d.logouts, d.sessions.length], [1, 1, 0]);
      expect(d.passwordsSeen.single, d.md5pass);
      expect(d.passwordsSeen.single.length, 32);
      expect(TendaWmService.lastIssue(d.host), isNull);
    });

    test('عرض الواي فاي', () async {
      final r = await TendaWmService.readWifi(d.host, 'admin123');
      expect(r.ok, isTrue);
      expect(r.value!.map((e) => [e.ssid, e.password]).toList(), [
        ['HomeNet', 'secret123'],
        ['HomeNet_5G', 'secret123'],
      ]);
    });

    test('تغيير كلمة الواي فاي ⇒ WifiBasicSet ثمّ قراءةٌ تؤكّد (النطاقان)', () async {
      final r = await TendaWmService.setWifiPassword(d.host, 'admin123', 'newpass456');
      expect(r.ok, isTrue);
      expect([d.wifi['wrlPwd'], d.wifi['wrlPwd_5g']], ['newpass456', 'newpass456']);
      expect(r.value!.every((e) => e.password == 'newpass456'), isTrue);
    });

    test('تغيير اسم الشبكة (2.4G وحده لا يمسّ 5G)', () async {
      final r = await TendaWmService.setWifiNames(d.host, 'admin123', {'24': 'NewName'});
      expect(r.ok, isTrue);
      expect([d.wifi['ssid'], d.wifi['ssid_5g']], ['NewName', 'HomeNet_5G']);
    });

    test('إعادة التشغيل ⇒ مؤكَّدة (errCode 0)', () async {
      final r = await TendaWmService.reboot(d.host, 'admin123');
      expect(r.ok && r.value!.confirmed, isTrue);
    });

    test('كلمة سرٍّ غلط ⇒ رفضٌ يُحفظ (لا يُعاد)، و«نسيان» يعيده', () async {
      expect(await TendaWmService.readOnce(d.host, 'wrong'), isNull);
      expect(TendaWmService.lastIssue(d.host)?.issue, TendaWmIssue.rejected);
      expect(await TendaWmService.readOnce(d.host, 'wrong'), isNull);
      expect(d.wrong, 1, reason: 'المرفوض لا يُرسل ثانيةً');
      TendaWmService.forget(d.host);
      expect(await TendaWmService.readOnce(d.host, 'wrong'), isNull);
      expect(d.wrong, 2);
    });

    test('القفل (ردّ 4) ⇒ لا محاولات بعده حتى «نسيان»', () async {
      d.wrong = 3; // الجهاز مقفول
      expect(await TendaWmService.readOnce(d.host, 'admin123'), isNull);
      expect(TendaWmService.lastIssue(d.host)?.issue, TendaWmIssue.locked);
      final before = d.logins;
      expect(await TendaWmService.readOnce(d.host, 'admin123'), isNull);
      expect(d.logins, before, reason: 'المقفول لا يُحاوَل (القفل خطير)');
    });

    test('مدخولٌ من مكانٍ آخر (ردّ 3) ⇒ مشغول', () async {
      d.busy = true;
      expect(await TendaWmService.readOnce(d.host, 'admin123'), isNull);
      expect(TendaWmService.lastIssue(d.host)?.issue, TendaWmIssue.busy);
    });
  });

  group('فحص جهاز المشترك عبر خطّ الفحص (Tenda Web Master)', () {
    late _FakeWm d;
    late _WmFakeApi api;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await DeviceProbeApi.clearAllCaches();
      TendaWmService.baseFor = (h) => 'http://$h';
      d = _FakeWm();
      await d.start();
      api = _WmFakeApi();
      final adapter = ApiClient.dio.httpClientAdapter;
      final interceptors = List<Interceptor>.of(ApiClient.dio.interceptors);
      ApiClient.dio.httpClientAdapter = api;
      ApiClient.dio.interceptors.clear();
      addTearDown(() {
        TendaWmService.baseFor = (h) => 'https://$h';
        ApiClient.dio.httpClientAdapter = adapter;
        ApiClient.dio.interceptors
          ..clear(keepImplyContentTypeInterceptor: false)
          ..addAll(interceptors);
      });
      DeviceProbeApi.invalidateAdminDefaults();
    });

    tearDown(() => d.stop());

    test('راوتر Web Master ⇒ لقطته من قائمة «باسورد فقط»، المورّد tendawm راوتر، ولا دخول يوبيكويتي عليه', () async {
      api.defaults = {'tprouterPassword': 'admin123', 'ubntUsername': 'ub', 'ubntPassword': 'ub-p'};
      final snap = await DeviceProbeApi.probe(fallbackIp: d.host, force: true);
      expect([snap?.kind, snap?.ubnt?.vendor, snap?.ubnt?.isRouter], [DeviceKind.ubiquiti, 'tendawm', true]);
      expect(snap?.ubnt?.peerCount, isNotNull, reason: 'عدد المتّصلين من GetRouterStatus');
      expect(d.logins, 1);
      expect(d.logouts, 1, reason: 'خروجٌ دائماً');
      expect(d.paths.where((p) => p.contains('login.cgi') || p.contains('/api/auth')), isEmpty, reason: 'لا دخول يوبيكويتي');
    });

    test('بلا كلمة سرّ ⇒ لا تخمين، والسبب يُعامَل كتندا (needsCredentials)', () async {
      api.defaults = {'ubntUsername': 'ub', 'ubntPassword': 'ub-p'};
      expect(await DeviceProbeApi.probe(fallbackIp: d.host, force: true), isNull);
      expect(d.logins, 0);
      final why = DeviceProbeApi.issueFor(ip: d.host);
      expect([why?.issue, why?.vendor], [ProbeIssue.needsCredentials, 'tenda'], reason: 'الكرت يعامله كتندا بالرسالة (البادئة نفسها)');
    });

    test('كلمة سرٍّ غلط ⇒ rejected ولا يُعاد؛ الاعتماد التالي الصحيح يُقرأ', () async {
      api.defaults = {'tprouterPassword': 'wrong', 'tprouterExtra': ['admin123']};
      final snap = await DeviceProbeApi.probe(fallbackIp: d.host, force: true);
      expect([snap?.ubnt?.vendor], ['tendawm'], reason: 'الثاني الصحيح نجح');
      expect(d.wrong, 1, reason: 'غلطةٌ واحدة ثمّ الصحيح');
    });

    test('سباق أوّل مرّة لا يرسل إليه بيانات دخول جهازٍ آخر: لا يوبيكويتي ولا هواوي', () async {
      api.defaults = {'ubntUsername': 'ub', 'ubntPassword': 'ub-p', 'ontUsername': 'ont', 'ontPassword': 'ont-p'};
      final huawei = <String>[];
      DeviceProbeApi.debugOnHuaweiProbe = huawei.add;
      addTearDown(() => DeviceProbeApi.debugOnHuaweiProbe = null);
      expect(await DeviceProbeApi.probe(fallbackIp: d.host, force: true), isNull);
      for (var n = -1; n != d.paths.length;) {
        n = d.paths.length;
        await Future<void>.delayed(const Duration(milliseconds: 600)); // القرّاء الآخرون يُكملون بعد حسم السباق
      }
      expect([huawei, d.paths.where((p) => p == '/login.cgi' || p.startsWith('/api/auth')).toList()], [isEmpty, isEmpty]);
    });
  });

}
