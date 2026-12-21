// راوتر Ruijie Reyee عند المشترك (٢١ ديسمبر ٢٠٢٦ — المالك: «اهم شي دقة المعلومات وسرعتها سوي محاكه بشكل دقيق»): التعمية بمتّجهات
// OpenSSL الحقيقيّ، صفحة الدخول بصيغتيها، القارئ على ردود الطُّرز الأربعة الحقيقيّة (بقيمٍ وهميّة)، ثمّ الخدمة والنبضة والفحص الكامل
// على جهازٍ وهميّ بالقواعد المقيسة ([FakeReyee]).
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/device_config_api.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/core/net/reyee_service.dart';
import 'package:rad_mysvcs/core/net/router_ops.dart';
import 'package:rad_mysvcs/core/net/router_types.dart';
import 'package:rad_mysvcs/models/device_health.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_reyee.dart';
import 'support/reyee_fixtures.dart';
import 'support/reyee_wifi_fixtures.dart';

const _salt = [0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77];

UbiquitiStatus _status(ReyeeFixture f) => ReyeeParse.status(f.modules, baseUrl: 'http://h')!;

Map<String, dynamic> _m(Object? v) => Map<String, dynamic>.from(v! as Map);

class _FakeApi implements HttpClientAdapter {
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
  group('التعمية (GibberishAES = OpenSSL enc -aes-256-cbc -md md5)', () {
    test('ثابت صفحة الدخول يُفكّ بـ«eweb» إلى مفتاحه — كما فكّه OpenSSL', () {
      expect(ReyeeCrypto.decrypt(reyeePageConst, 'eweb'), reyeePageKey);
    });

    test('تعمية كلمة السرّ بملحٍ ثابت = ناتج OpenSSL حرفاً (عربيٌّ/لاتينيّ، كتلةٌ كاملة، حرفٌ واحد)، والفكّ يعيدها', () {
      const vectors = {
        'p@ss-Wörd 1': 'U2FsdGVkX18AESIzRFVmd9z/K85g2yj7/ghr3hYf9FI=',
        '0123456789abcdef': 'U2FsdGVkX18AESIzRFVmd/5nLH0G0lTaOG3a0msmwdz9dyhl5Yei9aEHxdCscQ6o',
        'x': 'U2FsdGVkX18AESIzRFVmd749382qZ4SJkuJcvXVGzo4=',
      };
      vectors.forEach((plain, ct) {
        expect(ReyeeCrypto.encrypt(plain, reyeePageKey, salt: _salt), ct, reason: plain);
        expect(ReyeeCrypto.decrypt(ct, reyeePageKey), plain);
      });
      // الملح العشوائيّ: كلّ تعميةٍ تختلف وتُفكّ
      final a = ReyeeCrypto.encrypt('same', reyeePageKey), b = ReyeeCrypto.encrypt('same', reyeePageKey);
      expect(a == b, isFalse);
      expect([ReyeeCrypto.decrypt(a, reyeePageKey), ReyeeCrypto.decrypt(b, reyeePageKey)], ['same', 'same']);
    });

    test('ما ليس بصيغتها ⇒ null لا استثناء', () {
      expect(ReyeeCrypto.decrypt('not-base64!!', 'eweb'), isNull);
      expect(ReyeeCrypto.decrypt(base64.encode(utf8.encode('Salted__12345678')), 'eweb'), isNull);
      expect(ReyeeCrypto.decrypt(base64.encode(List.filled(32, 1)), 'eweb'), isNull);
    });
  });

  group('صفحة الدخول', () {
    test('EW3000GX: بلا يوزر، العدّاد والطراز والمفتاح من الصفحة', () {
      final d = FakeReyee(reyeeEw3000gx)..loginNum = 2;
      final h = ReyeeHello.parse(d.page())!;
      expect([h.key, h.loginNum, h.loginTime, h.username, h.limit, h.model, h.theme],
          [reyeePageKey, 2, 1797800000, null, false, 'EW3000GX', 'eweb-ehr-ax']);
    });

    test('EW1200G-PRO وEW1300G: «username: \'admin\'» مع الدخول', () {
      for (final f in [reyeeEw1200gPro, reyeeEw1300g]) {
        final h = ReyeeHello.parse(FakeReyee(f).page())!;
        expect([h.username, h.model, h.theme], ['admin', f.model, 'eweb-ehr']);
      }
      expect(ReyeeHello.parse(FakeReyee(reyeeEw1200).page())!.username, isNull);
    });

    test('القفل: أكثر من تسع خلال ٦٠٠ث ⇒ الباقي؛ بعدها أو أقلّ ⇒ لا قفل', () {
      final now = DateTime.fromMillisecondsSinceEpoch(1797800100 * 1000);
      ReyeeHello h(int n, int? t) => ReyeeHello(key: 'k', loginNum: n, loginTime: t, at: now);
      expect(h(10, 1797800000).lockLeft(now), 500);
      expect(h(10, 1797799000).lockLeft(now), isNull);
      expect(h(9, 1797800000).lockLeft(now), isNull);
      expect(h(12, null).lockLeft(now), 600);
      expect(h(11, 1797900000).lockLeft(now), 600, reason: 'ساعة الجهاز متقدّمة ⇒ لا أكثر من ٦٠٠');
      expect(h(3, 0).afterFailure(now).loginNum, 4);
    });

    test('ليست صفحة Reyee ⇒ null؛ وبلا ثابتٍ أو عدّاد ⇒ مفتاحٌ فارغ/عدّادٌ سالب (لا يُرسل شيء)', () {
      expect(ReyeeHello.parse('<html><title>Tenda | LOGIN</title><form action="/login/Auth"></form></html>'), isNull);
      final noConst = ReyeeHello.parse((FakeReyee(reyeeEw1200)..pageWithoutConst = true).page())!;
      expect(noConst.key, isEmpty);
      final noNum = ReyeeHello.parse((FakeReyee(reyeeEw1200)..pageWithoutCounter = true).page())!;
      expect(noNum.loginNum, -1);
    });
  });

  group('القارئ على ردود الطُّرز الأربعة الحقيقيّة', () {
    test('EW3000GX: الطراز، البرنامج، المتّصلون من overview، تشغيله ومدّة الإنترنت = runtime − uptime، PPPoE، منفذ WAN 100، DHCP', () {
      final s = _status(reyeeEw3000gx);
      expect([s.vendor, s.isReyee, s.isRouter, s.model, s.firmware, s.peerCount, s.uptimeSeconds, s.wanOnlineSeconds, s.wanType, s.wanLinkMbps, s.dhcpCount],
          ['reyee', true, true, 'EW3000GX', 'ReyeeOS 1.317.1324', 5, 659180, 659180 - 87, 'PPPoE', 100, 6]);
      expect(s.clients.map((c) => [c.mac, c.ip, c.name, c.wired, c.signalDbm, c.band]).toList(), [
        ['02:5E:01:00:00:02', '192.168.110.101', null, true, null, null],
        ['02:5E:01:00:00:03', '192.168.110.102', null, false, -81, '2.4G'],
        ['02:5E:01:00:00:04', '192.168.110.103', 'Galaxy-A12', false, -87, '2.4G'],
        ['02:5E:01:00:00:05', '192.168.110.104', 'iPhone', false, -80, '2.4G'],
        ['02:5E:01:00:00:06', '192.168.110.105', null, false, -82, '2.4G'],
      ]);
      expect(s.lanHealth, 'unknown', reason: 'راوترٌ بلا منافذ ⇒ لا أحمر كاذب');
      expect(s.lanPorts, isEmpty);
    });

    test('الثلاثة القديمة: overview «\'\'» ⇒ لا تشغيل ولا مدّة إنترنت (null لا صفر)، والمتّصلون من قائمتهم', () {
      final a = _status(reyeeEw1200gPro), b = _status(reyeeEw1200), c = _status(reyeeEw1300g);
      expect([a.model, a.firmware, a.peerCount, a.uptimeSeconds, a.wanOnlineSeconds, a.wanLinkMbps, a.dhcpCount],
          ['EW1200G-PRO', 'ReyeeOS 1.219.1821', 6, null, null, 1000, 8]);
      expect([b.model, b.peerCount, b.wanLinkMbps, b.dhcpCount, b.clients.first.wired, b.clients.first.name, b.clients.first.signalDbm],
          ['EW1200', 5, 100, 8, true, 'Galaxy-A12', null]);
      expect([c.model, c.peerCount, c.wanLinkMbps, c.dhcpCount, c.clients.first.name, c.clients[1].signalDbm, c.clients[1].band],
          ['EW1300G', 4, 1000, 5, null, -86, '5G']);
    });

    test('الترافيك: overview بت/ثانية؛ معدّلات الأجهزة حيث يعطيها الطراز (ومجموعها ≈ overview)، ولا صفرٌ كاذب حيث لا يعطيها', () {
      expect(ReyeeParse.rates(_m(reyeeEw3000gx.modules['overview'])), (down: 4826522, up: 205309));
      final users = {for (final f in [reyeeEw3000gx, reyeeEw1200gPro, reyeeEw1200, reyeeEw1300g]) f.model: _m(f.modules['user_list'])};
      expect(users.map((k, v) => MapEntry(k, ReyeeParse.flowsSupported(v))),
          {'EW3000GX': true, 'EW1200G-PRO': false, 'EW1200': false, 'EW1300G': true});
      expect(ReyeeParse.flowRates(users['EW1300G']), (down: 84 + 936 + 85513 + 30152, up: 5600 + 4721));
      final sum = ReyeeParse.flowRates(users['EW3000GX'])!;
      expect((sum.down - 4826522).abs() / 4826522 < 0.01, isTrue, reason: 'المعايرة الحيّة: المجموع = overview تقريباً');
      expect(ReyeeParse.flowRates(users['EW1200']), isNull);
      expect(ReyeeParse.flowRates(users['EW1200G-PRO']), isNull);
      expect(ReyeeParse.flowsSupported({'list': <Object>[]}), isNull);
      expect(ReyeeParse.rates({'down_rate': '', 'up_rate': 5}), isNull);
    });

    test('مدّة الإنترنت: غير متّصل ⇒ 0، وقيمٌ غير منطقيّة ⇒ null', () {
      expect(ReyeeParse.wanOnline({'status': 'unconnected', 'runtime': 100, 'uptime': 0}), 0);
      expect(ReyeeParse.wanOnline({'status': 'connected', 'runtime': '100', 'uptime': '40'}), 60);
      expect(ReyeeParse.wanOnline({'status': 'connected', 'runtime': 10, 'uptime': 40}), isNull);
      expect(ReyeeParse.wanOnline(null), isNull);
    });

    test('منفذ WAN مفصول أو بلا سرعة ⇒ null (لا «0Mbps»)؛ الردّ نصّاً (JSON داخل نصّ) يُقرأ كالكائن', () {
      expect(ReyeeParse.wanLinkMbps({'List': [{'name': 'WAN', 'panel_name': 'WAN', 'status': 'off', 'speed': '0'}]}), isNull);
      expect(ReyeeParse.wanLinkMbps({'List': [{'name': 'WAN', 'status': 'on', 'speed': '1000'}]}), 1000);
      final asText = {for (final e in reyeeEw1300g.modules.entries) e.key: e.value is Map ? jsonEncode(e.value) : e.value};
      expect(ReyeeParse.status(asText, baseUrl: 'h')!.peerCount, 4);
    });

    test('الحفظ والاسترجاع: إشارة كلّ جهاز ونطاقه تبقى (s/b)، وغير Reyee بلا مفاتيح جديدة', () {
      final s = _status(reyeeEw3000gx);
      final back = UbiquitiStatus.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
      expect([back.vendor, back.isReyee, back.peerCount, back.wanOnlineSeconds, back.clients[2].signalDbm, back.clients[2].band],
          ['reyee', true, 5, 659093, -87, '2.4G']);
      expect(const RouterClient(mac: 'AA', ip: '1.1.1.1').toJson(), {'m': 'AA', 'i': '1.1.1.1'});
    });
  });

  group('الخدمة على الجهاز الوهميّ', () {
    late FakeReyee d;
    setUp(() {
      ReyeeService.reset();
      ReyeeService.linger = Duration.zero;
    });
    tearDown(() async {
      ReyeeService.linger = const Duration(seconds: 12);
      await d.stop();
    });

    Future<FakeReyee> start(ReyeeFixture f) async {
      d = FakeReyee(f);
      await d.start();
      return d;
    }

    test('التعرّف: صفحة الدخول وحدها — لا دخول', () async {
      await start(reyeeEw3000gx);
      expect(await ReyeeService.detect(d.host), isTrue);
      expect([d.pages, d.logins, d.paths], [1, 0, ['/cgi-bin/luci/']]);
    });

    for (final f in [reyeeEw3000gx, reyeeEw1200gPro, reyeeEw1200, reyeeEw1300g]) {
      test('${f.model}: صفحة ⇒ دخولٌ واحد ⇒ طلبٌ واحد بالوحدات الستّ ⇒ خروج — ولا وحدة إعداد ولا كتابة', () async {
        await start(f);
        final u = await ReyeeService.readOnce(d.host, d.password);
        expect([u?.vendor, u?.model, u?.peerCount], ['reyee', f.model, _status(f).peerCount]);
        expect([d.pages, d.logins, d.wrong, d.cmds, d.logouts, d.sessions.length], [1, 1, 0, 1, 1, 0]);
        expect(d.asked.single, ReyeeService.readModules);
        expect(d.forbidden, isEmpty);
        expect(d.badSign, isEmpty, reason: 'ترويستا التوقيع كالصفحة');
        expect(d.passwordsSeen, [d.password]);
        expect(d.usernamesSeen, [if (f.sendsUsername) 'admin' else null]);
        expect(ReyeeService.lastIssue(d.host), isNull);
      });
    }

    test('كلمة سرٍّ غلط ⇒ رفضٌ يُحفظ (لا يُعاد)، و«حفظ وفحص» يعيدها مرّة', () async {
      await start(reyeeEw1200);
      expect(await ReyeeService.readOnce(d.host, 'wrong'), isNull);
      expect(ReyeeService.lastIssue(d.host)?.issue, ReyeeIssue.rejected);
      expect(ReyeeService.lastHello(d.host)?.loginNum, 1, reason: 'العدّاد كما صار بعد محاولتنا — بلا قراءةٍ ثانية');
      expect(await ReyeeService.readOnce(d.host, 'wrong'), isNull);
      expect([d.wrong, d.loginNum], [1, 1]);
      ReyeeService.forget(d.host, manual: true);
      expect(await ReyeeService.readOnce(d.host, 'wrong'), isNull);
      expect(d.wrong, 2);
      expect(await ReyeeService.readOnce(d.host, d.password), isNotNull, reason: 'الصحيحة تعمل وتصفّر العدّاد');
      expect(d.loginNum, 0);
    });

    test('٥ محاولاتٍ خاطئة على الجهاز ⇒ لا دخول تلقائيّاً؛ «حفظ وفحص» يسمح حتى ٨', () async {
      await start(reyeeEw3000gx);
      d.loginNum = 5;
      expect(await ReyeeService.readOnce(d.host, d.password), isNull);
      expect([ReyeeService.lastIssue(d.host)?.issue, d.logins], [ReyeeIssue.tooManyFails, 0]);
      ReyeeService.forget(d.host, manual: true);
      expect(await ReyeeService.readOnce(d.host, d.password), isNotNull);
      d.loginNum = 8;
      ReyeeService.forget(d.host, manual: true);
      expect(await ReyeeService.readOnce(d.host, d.password), isNull);
      expect([ReyeeService.lastIssue(d.host)?.issue, d.logins], [ReyeeIssue.tooManyFails, 1]);
    });

    test('مقفلٌ (عشرٌ خلال ١٠ دقائق) ⇒ لا شيء يُرسل والباقي بالثواني', () async {
      await start(reyeeEw3000gx);
      d.loginNum = 10;
      d.loginTime = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 100;
      expect(await ReyeeService.readOnce(d.host, d.password), isNull);
      final why = ReyeeService.lastIssue(d.host)!;
      expect([why.issue, d.logins, d.paths.contains('/cgi-bin/luci/api/auth')], [ReyeeIssue.locked, 0, false]);
      expect(why.lockLeft, inInclusiveRange(495, 500));
    });

    test('ثلاثٌ متتالية ⇒ ردٌّ نصّيّ بمهلته: «مقفل» بالثواني، والكلمة لا تُحفظ مرفوضة', () async {
      await start(reyeeEw1300g);
      d.cooldownLeft = 45;
      expect(await ReyeeService.readOnce(d.host, d.password), isNull);
      expect([ReyeeService.lastIssue(d.host)?.issue, ReyeeService.lastIssue(d.host)?.lockLeft], [ReyeeIssue.locked, 45]);
      d.cooldownLeft = null;
      expect(await ReyeeService.readOnce(d.host, d.password), isNotNull, reason: 'لم تُحفظ مرفوضة');
    });

    test('صفحةٌ بلا ثابت التعمية أو بلا العدّاد ⇒ «صفحة جديدة» ولا كلمة سرّ تُرسل', () async {
      await start(reyeeEw1200);
      d.pageWithoutConst = true;
      expect(await ReyeeService.readOnce(d.host, d.password), isNull);
      d.pageWithoutConst = false;
      d.pageWithoutCounter = true;
      expect(await ReyeeService.readOnce(d.host, d.password), isNull);
      expect([ReyeeService.lastIssue(d.host)?.issue, d.logins], [ReyeeIssue.unknownLogin, 0]);
    });

    test('الردود نصوصاً (JSON داخل نصّ) تُقرأ كالكائنات', () async {
      await start(reyeeEw3000gx);
      d.stringItems = true;
      final u = await ReyeeService.readOnce(d.host, d.password);
      expect([u?.peerCount, u?.wanOnlineSeconds, u?.clients.length], [5, 659181 - 87, 5], reason: 'overview من نبضة الجهاز الأولى');
    });

    test('لا يجاوب ⇒ «لا يستجيب» بلا استثناء', () async {
      await start(reyeeEw1200);
      final dead = '127.0.0.1:${d.server.port}';
      await d.stop();
      expect(await ReyeeService.readOnce(dead, 'x'), isNull);
      expect(ReyeeService.lastIssue(dead)?.issue, ReyeeIssue.unreachable);
      d = FakeReyee(reyeeEw1200);
      await d.start();
    });
  });

  group('النبضة الحيّة', () {
    late FakeReyee d;
    setUp(() {
      ReyeeService.reset();
      ReyeeService.linger = Duration.zero;
    });
    tearDown(() async {
      ReyeeService.linger = const Duration(seconds: 12);
      await d.stop();
    });

    test('EW3000GX: overview كلّ نبضة (المعدّل جاهزٌ منه) وقائمة الأجهزة كلّ رابعة؛ الإغلاق خروج', () async {
      d = FakeReyee(reyeeEw3000gx);
      await d.start();
      final live = (await ReyeeService.openLive(d.host, d.password))!;
      final got = <RouterSample>[];
      for (var i = 0; i < 5; i++) {
        got.add((await live.sample())!);
      }
      expect(got.map((x) => (x.downBps, x.upBps)).toList(), [
        (4826522, 205309),
        (12487, 108135),
        (3584646, 161708),
        (4826522, 205309),
        (12487, 108135),
      ]);
      expect(got.map((x) => x.clients?.length).toList(), [5, null, null, null, 5]);
      expect(got.map((x) => x.online).toSet(), {5});
      expect(got.first.wanOnlineSeconds, 659181 - 87);
      expect(got.any((x) => x.rateless), isFalse);
      expect(d.asked, [
        ['overview', 'user_list'],
        ['overview'],
        ['overview'],
        ['overview'],
        ['overview', 'user_list'],
      ]);
      expect([d.logins, d.pages], [1, 1]);
      await live.close();
      expect([d.logouts, d.sessions.length], [1, 0]);
    });

    test('EW1300G: بلا overview ⇒ قائمة الأجهزة كلّ نبضة ومعدّلها مجموع معدّلاتهم (يتحرّك)', () async {
      d = FakeReyee(reyeeEw1300g);
      await d.start();
      final live = (await ReyeeService.openLive(d.host, d.password))!;
      final a = (await live.sample())!, b = (await live.sample())!, c = (await live.sample())!;
      expect((a.downBps, a.upBps), (116685, 10321));
      expect(b.downBps! > a.downBps! && c.downBps! > b.downBps!, isTrue, reason: 'المعدّلات تتحرّك مع الجهاز');
      expect([a.rateless, b.clients?.length, c.online], [false, 4, null]);
      expect(d.asked, [
        ['overview', 'user_list'],
        ['user_list'],
        ['user_list'],
      ]);
      await live.close();
    });

    test('EW1200 / EW1200G-PRO: لا معدّل أصلاً ⇒ «لا يعطيها لحظيّاً» والقائمة كلّ خامسة وحدها (بلا طلبٍ بينها)', () async {
      for (final f in [reyeeEw1200, reyeeEw1200gPro]) {
        d = FakeReyee(f);
        await d.start();
        final live = (await ReyeeService.openLive(d.host, d.password))!;
        final xs = [for (var i = 0; i < 6; i++) (await live.sample())!];
        expect(xs.every((x) => x.rateless && x.downBps == null), isTrue, reason: f.model);
        expect(xs.map((x) => x.clients?.length).toList(), [_status(f).peerCount, null, null, null, null, _status(f).peerCount]);
        expect(d.cmds, 2, reason: 'نبضتان فقط طرقتا الجهاز من ست');
        await live.close();
        await d.stop();
      }
      d = FakeReyee(reyeeEw1200);
      await d.start();
    });

    test('الجلسة انتهت من جهة الجهاز ⇒ null و«ضاعت» (الكرت يغلقها ويفتح غيرها بمهلة)', () async {
      d = FakeReyee(reyeeEw3000gx);
      await d.start();
      final live = (await ReyeeService.openLive(d.host, d.password))!;
      expect(await live.sample(), isNotNull);
      d.expireAll();
      expect(await live.sample(), isNull);
      expect(live.lost, isTrue);
      await live.close();
      expect(d.logouts, 0, reason: 'جلسةٌ ضائعة لا يُطرق خروجها');
    });

    test('عبر RouterOps: Reyee له نبضةٌ حيّة وواي فاي وإقلاع', () async {
      d = FakeReyee(reyeeEw3000gx);
      await d.start();
      expect([RouterOps.hasLive('reyee'), RouterOps.canWifi('reyee'), RouterOps.canReboot('reyee')], [true, true, true]);
      final live = await RouterOps.openLive('reyee', d.host, '', d.password);
      expect(live, isA<ReyeeLive>());
      await live!.close();
    });
  });

  group('سرعة فتح الكرت: جلسة الفحص تتبنّاها النبضة', () {
    late FakeReyee d;
    setUp(() async {
      ReyeeService.reset();
      d = FakeReyee(reyeeEw3000gx);
      await d.start();
    });
    tearDown(() async {
      ReyeeService.reset();
      ReyeeService.linger = const Duration(seconds: 12);
      await d.stop();
    });

    test('الفحص يركن جلسته لحظات ⇒ النبضة تأخذها بلا صفحةٍ ولا دخولٍ ثانٍ', () async {
      ReyeeService.linger = const Duration(seconds: 5);
      expect(await ReyeeService.readOnce(d.host, d.password), isNotNull);
      expect([d.logins, d.logouts, ReyeeService.parkedCount], [1, 0, 1]);
      final live = (await ReyeeService.openLive(d.host, d.password))!;
      expect(await live.sample(), isNotNull);
      expect([d.pages, d.logins, ReyeeService.parkedCount], [1, 1, 0]);
      // وفحصٌ جديد والكرت مفتوح ⇒ بجلسة النبضة نفسها (طلبٌ واحد)
      final before = d.cmds;
      expect(await ReyeeService.readOnce(d.host, d.password), isNotNull);
      expect([d.pages, d.logins, d.cmds - before], [1, 1, 1]);
      // الكرت يُغلق النبضة (قبل عمليّةٍ أو عند الخروج) ⇒ تُركن لتتبنّاها العمليّة، ثمّ تُغلق
      await live.close();
      expect([d.logouts, ReyeeService.parkedCount], [0, 1]);
      ReyeeService.reset();
      await d.settle();
      expect([d.logouts, d.sessions.length], [1, 0]);
    });

    test('لا نبضة تأخذها ⇒ تُغلق بعد مهلة الركن (لا جلسة معلّقة)', () async {
      ReyeeService.linger = const Duration(milliseconds: 150);
      expect(await ReyeeService.readOnce(d.host, d.password), isNotNull);
      expect(d.logouts, 0);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await d.settle();
      expect([d.logouts, d.sessions.length, ReyeeService.parkedCount], [1, 0, 0]);
    });

    test('جلسةٌ مركونة بكلمة سرٍّ أخرى لا تُتبنّى', () async {
      ReyeeService.linger = const Duration(seconds: 5);
      expect(await ReyeeService.readOnce(d.host, d.password), isNotNull);
      d.password = 'changed-pass';
      expect(await ReyeeService.openLive(d.host, 'changed-pass'), isNotNull);
      expect(d.logins, 2);
    });
  });

  group('فحص جهاز المشترك (Reyee)', () {
    late FakeReyee d;
    late _FakeApi api;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await DeviceProbeApi.clearAllCaches();
      ReyeeService.linger = Duration.zero;
      d = FakeReyee(reyeeEw3000gx);
      await d.start();
      api = _FakeApi();
      final adapter = ApiClient.dio.httpClientAdapter;
      final interceptors = List<Interceptor>.of(ApiClient.dio.interceptors);
      ApiClient.dio.httpClientAdapter = api;
      ApiClient.dio.interceptors.clear();
      addTearDown(() {
        ApiClient.dio.httpClientAdapter = adapter;
        ApiClient.dio.interceptors
          ..clear(keepImplyContentTypeInterceptor: false)
          ..addAll(interceptors);
      });
      DeviceProbeApi.invalidateAdminDefaults();
    });

    tearDown(() async {
      DeviceProbeApi.debugOnHuaweiProbe = null;
      ReyeeService.linger = const Duration(seconds: 12);
      await d.stop();
    });

    test('أوّل فحص: السباق يعرّفه بصفحته ⇒ فرعه بقائمة «باسورد فقط» بلا قراءة صفحةٍ ثانية — ولا دخول هواوي ولا airOS عليه', () async {
      var huawei = 0;
      DeviceProbeApi.debugOnHuaweiProbe = (_) => huawei++;
      api.defaults = {'tprouterPassword': d.password, 'ubntUsername': 'ub', 'ubntPassword': 'ub-p', 'ontUsername': 'o', 'ontPassword': 'o-p'};
      final snap = await DeviceProbeApi.probe(fallbackIp: d.host, force: true);
      expect([snap?.kind, snap?.ubnt?.vendor, snap?.ubnt?.model, snap?.ubnt?.peerCount, snap?.ubnt?.wanLinkMbps],
          [DeviceKind.ubiquiti, 'reyee', 'EW3000GX', 5, 100]);
      await d.settle();
      expect([d.pages, d.logins, d.logouts, huawei], [1, 1, 1, 0]);
      expect(d.paths.where((p) => p == '/api/auth' || p.contains('login.cgi') || p.startsWith('/asp/')), isEmpty);
      expect(d.bodies.where((b) => b.contains('ub-p') || b.contains('o-p')), isEmpty, reason: 'لا اعتماد غيره يُرسل');
      final creds = await DeviceProbeApi.resolveTplinkCreds(fallbackIp: d.host);
      expect(creds?.pass, d.password);
    });

    test('الفحص التالي يعرف المورّد ⇒ فرعه وحده (صفحة ودخول وقراءة)، بلا تعرّف العائلات الأخرى', () async {
      api.defaults = {'tprouterPassword': d.password};
      expect(await DeviceProbeApi.probe(fallbackIp: d.host, force: true), isNotNull);
      await d.settle();
      final n = d.paths.length;
      expect(await DeviceProbeApi.probe(fallbackIp: d.host, force: true), isNotNull);
      await d.settle();
      expect(d.paths.sublist(n), ['/cgi-bin/luci/', '/cgi-bin/luci/api/auth', '/cgi-bin/luci/api/cmd', '/cgi-bin/luci/api/common']);
    });

    test('بلا كلمة سرّ ⇒ لا تخمين، والسبب باسم Ruijie', () async {
      api.defaults = {'ubntUsername': 'ub', 'ubntPassword': 'ub-p'};
      expect(await DeviceProbeApi.probe(fallbackIp: d.host, force: true), isNull);
      await d.settle();
      expect(d.logins, 0);
      final why = DeviceProbeApi.issueFor(ip: d.host);
      expect([why?.issue, why?.vendor], [ProbeIssue.needsCredentials, 'reyee']);
    });

    test('الأولى مرفوضة ⇒ الثانية بعدّاد الصفحة كما صار (لا قراءة صفحةٍ ثانية)، والفائزة للنبضة', () async {
      api.defaults = {'tprouterPassword': 'old-pass', 'tprouterExtra': [d.password]};
      final snap = await DeviceProbeApi.probe(fallbackIp: d.host, force: true);
      expect(snap?.ubnt?.vendor, 'reyee');
      await d.settle();
      expect([d.pages, d.logins, d.wrong], [1, 2, 1]);
      expect((await DeviceProbeApi.resolveTplinkCreds(fallbackIp: d.host))?.pass, d.password);
    });

    test('محاولاتٌ خاطئة كثيرة على الجهاز ⇒ لا دخول، والسبب «كثيرة» باسم Ruijie', () async {
      d.loginNum = 6;
      api.defaults = {'tprouterPassword': d.password};
      expect(await DeviceProbeApi.probe(fallbackIp: d.host, force: true), isNull);
      await d.settle();
      expect(d.logins, 0);
      final why = DeviceProbeApi.issueFor(ip: d.host);
      expect([why?.issue, why?.vendor], [ProbeIssue.tooManyFails, 'reyee']);
    });

    test('قسم «Ruijie» (٢١ ديسمبر): كلماته أوّلاً — لا تُجرَّب كلمة قسم الراوتر عليه، والفائزة للنبضة', () async {
      api.defaults = {'ruijiePassword': d.password, 'tprouterPassword': 'router-pass-not-ruijie'};
      final snap = await DeviceProbeApi.probe(fallbackIp: d.host, force: true);
      expect(snap?.ubnt?.vendor, 'reyee');
      await d.settle();
      expect([d.logins, d.wrong], [1, 0], reason: 'كلمة قسم الراوتر لم تُرسل');
      expect((await DeviceProbeApi.resolveTplinkCreds(fallbackIp: d.host))?.pass, d.password);
    });

    test('قسم «Ruijie» فارغ ⇒ قائمة «راوتر — كلمة مرور فقط» كما كانت قبله (لا تنكسر حسابات كتبت كلمته هناك)', () async {
      api.defaults = {'tprouterPassword': d.password};
      expect(await DeviceProbeApi.probe(fallbackIp: d.host, force: true), isNotNull);
      await d.settle();
      expect([d.logins, d.wrong], [1, 0]);
    });

    test('مقفل ⇒ السبب «مقفل» بالباقي', () async {
      d.loginNum = 11;
      d.loginTime = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 30;
      api.defaults = {'tprouterPassword': d.password};
      expect(await DeviceProbeApi.probe(fallbackIp: d.host, force: true), isNull);
      final why = DeviceProbeApi.issueFor(ip: d.host);
      expect([why?.issue, why?.vendor, d.logins], [ProbeIssue.locked, 'reyee', 0]);
      expect(why?.lockLeft, inInclusiveRange(560, 570));
    });
  });

  test('مرشّحو Ruijie: كلمة المشترك ثمّ قسم Ruijie وحده؛ والقسم فارغ ⇒ قائمة الراوتر (ثمّ TP-Link) كما كانت', () {
    final withSection = DeviceProbeApi.candidatesFor(
      const DeviceConfig(password: 'sub-pass'),
      const AdminDeviceDefaults(ruijiePassword: 'rj-1', ruijieExtra: ['rj-2'], tprouterPassword: 'router-1', tplinkPassword: 'tp-1'),
    );
    expect(withSection.ruijie.map((e) => e.password).toList(), ['sub-pass', 'rj-1', 'rj-2']);
    expect(withSection.ruijie.every((e) => e.username.isEmpty), isTrue);
    final empty = DeviceProbeApi.candidatesFor(
      null,
      const AdminDeviceDefaults(tprouterPassword: 'router-1', tprouterExtra: ['router-2'], tplinkUsername: 'admin', tplinkPassword: 'tp-1'),
    );
    expect(empty.ruijie.map((e) => e.password).toList(), ['router-1', 'router-2', 'tp-1']);
    // جهاز المشترك مثبّتٌ ONT ⇒ كلمته ليست للراوتر
    final ont = DeviceProbeApi.candidatesFor(
      const DeviceConfig(deviceType: DeviceKind.ont, username: 'u', password: 'ont-pass'),
      const AdminDeviceDefaults(ruijiePassword: 'rj-1'),
    );
    expect(ont.ruijie.map((e) => e.password).toList(), ['rj-1']);
  });

  test('«بيانات الدخول»: مفتاحا Ruijie يُرسلان حين يعلنهما الخادم وحده، ويُقرآن من الردّ', () {
    final j = AdminDeviceDefaults.fromJson({'ruijiePassword': 'a', 'ruijieExtra': ['b', '', 'c', 'd']}, ruijieSupported: true);
    expect([j.ruijiePassword, j.ruijieExtra, j.ruijieSupported], ['a', ['b', 'c'], true]);
    expect(j.toJson()['ruijieExtra'], ['b', 'c']);
    final old = AdminDeviceDefaults.fromJson({'ruijiePassword': 'a'});
    expect(old.toJson().containsKey('ruijiePassword'), isFalse, reason: 'خادمٌ لا يعلنها ⇒ لا مفتاح');
  });

  group('الواي فاي — القارئ والباني (صرفان)', () {
    test('القارئ: الشبكات الرئيسيّة وحدها (لا الذكيّة ولا الألعاب)، النطاق من relatedRadio، والتشفير بكلماته', () {
      List<List<Object?>> rows(String model) => ReyeeWifi.parse(Map<String, dynamic>.from(reyeeWirelessByModel[model]!))
          .map((w) => [w.ref, w.band, w.ssid, w.enabled, w.security, w.password])
          .toList();
      expect(rows('EW3000GX'), [
        ['1', '2.4G', 'Home-WiFi', true, 'WPA/WPA2', 'Fake-WiFi-Pass1'],
        ['2', '5G', 'Home-WiFi-5G', true, 'WPA/WPA2', 'Fake-WiFi-Pass1'],
      ]);
      expect(rows('EW1200G-PRO'), [
        ['1', '2.4G/5G', 'Home-WiFi', true, 'WPA/WPA2', 'Fake-WiFi-Pass1'],
      ]);
      expect(rows('EW1300G').single.sublist(0, 3), ['1', '2.4G/5G', 'Home-WiFi']);
      expect(rows('EW1200').map((r) => r[1]).toList(), ['2.4G', '5G']);
      expect(
          ['wpa_wpa2-psk', 'wpa2-psk', 'wpa-psk', 'wpa3-sae', 'wpa2-psk_wpa3-sae', 'open']
              .map(ReyeeWifi.security)
              .toList(),
          ['WPA/WPA2', 'WPA2', 'WPA', 'WPA3', 'WPA2/WPA3', 'مفتوحة']);
    });

    test('جسم الحفظ: الإعداد كلّه كما قُرئ بلا configId/configTime/currentTime، والكلمة في الرئيسيّة غير المفتوحة وحدها', () {
      final w = Map<String, dynamic>.from(jsonDecode(jsonEncode(reyeeWirelessByModel['EW3000GX'])) as Map)
        ..['configId'] = '1'
        ..['configTime'] = '2'
        ..['currentTime'] = '3';
      final body = ReyeeWifi.submit(w, 'New-Pass-123')!;
      expect(body.containsKey('configId') || body.containsKey('configTime') || body.containsKey('currentTime'), isFalse);
      final list = (body['ssidList'] as List).cast<Map>();
      expect(list.map((e) => [e['wlanId'], e['password']]).toList(), [
        ['1', 'New-Pass-123'],
        ['2', 'New-Pass-123'],
        ['3', 'Fake-WiFi-Pass1'],
        ['4', 'Fake-WiFi-Pass1'],
        ['5', ''],
      ]);
      expect(jsonEncode(body['radioList']), jsonEncode(w['radioList']));
      expect(w['ssidList'][0]['password'], 'Fake-WiFi-Pass1', reason: 'المقروء لا يتغيّر');
      final open = Map<String, dynamic>.from(jsonDecode(jsonEncode(reyeeWirelessByModel['EW1300G'])) as Map);
      for (final e in (open['ssidList'] as List).cast<Map>()) {
        if (e['wlanId'] == '1') e['encryptionMode'] = 'open';
      }
      expect(ReyeeWifi.submit(open, 'New-Pass-123'), isNull, reason: 'الرئيسيّة مفتوحة ⇒ لا شيء يُغيَّر');
    });
  });

  group('الواي فاي وإعادة التشغيل على الجهاز الوهميّ', () {
    late FakeReyee d;
    setUp(() {
      ReyeeService.reset();
      ReyeeService.linger = Duration.zero;
      ReyeeService.verifyDelay = const Duration(milliseconds: 20);
    });
    tearDown(() async {
      ReyeeService.reset();
      ReyeeService.linger = const Duration(seconds: 12);
      ReyeeService.verifyDelay = const Duration(milliseconds: 1500);
      await d.stop();
    });

    for (final f in [reyeeEw3000gx, reyeeEw1200gPro, reyeeEw1200, reyeeEw1300g]) {
      test('${f.model}: عرض الكلمة = دخولٌ واحد وقراءة وحدة الواي فاي وحدها ثمّ خروج', () async {
        d = FakeReyee(f);
        await d.start();
        final r = await RouterOps.readWifi('reyee', d.host, '', d.password);
        expect(r.ok, isTrue, reason: '${r.fail} ${r.detail}');
        expect(r.value!.every((w) => w.password == 'Fake-WiFi-Pass1'), isTrue);
        expect([d.logins, d.wifiReads, d.wifiSets, d.logouts], [1, 1, 0, 1]);
        expect(d.forbidden, isEmpty);
      });

      test('${f.model}: التغيير = قراءة ⇒ حفظ الإعداد كلّه بالكلمة وحدها ⇒ قراءةٌ تؤكّد', () async {
        d = FakeReyee(f);
        await d.start();
        final r = await RouterOps.setWifiPassword('reyee', d.host, '', d.password, 'Brand-New-77');
        expect(r.ok, isTrue, reason: '${r.fail} ${r.detail}');
        expect(r.value!.every((w) => w.password == 'Brand-New-77'), isTrue);
        expect([d.logins, d.wifiSets, d.wifiReads, d.logouts], [1, 1, 2, 1]);
        expect(d.forbidden, isEmpty, reason: 'لا حقل غير الكلمة تغيّر');
        expect(d.badSign, isEmpty);
        expect(ReyeeWifi.saved(d.wireless, 'Brand-New-77'), isTrue);
      });
    }

    test('كلمةٌ مرفوضة عندنا (قصيرة/عربيّة) ⇒ لا شيء يُرسل للجهاز', () async {
      d = FakeReyee(reyeeEw3000gx);
      await d.start();
      for (final bad in ['short', 'كلمة-عربية-طويلة']) {
        final r = await ReyeeService.setWifiPassword(d.host, d.password, bad);
        expect(r.ok, isFalse);
      }
      expect([d.pages, d.logins, d.wifiSets], [0, 0, 0]);
    });

    test('الجهاز رفض الحفظ ⇒ «ما قبل الأمر»؛ قبِل ولم يكتب ⇒ «لم تُحفظ» بعد قراءتين؛ كتب متأخّراً ⇒ القراءة الثانية تؤكّد', () async {
      d = FakeReyee(reyeeEw1200);
      await d.start();
      d.wifiSetRefused = true;
      var r = await ReyeeService.setWifiPassword(d.host, d.password, 'Brand-New-77');
      expect([r.fail, r.detail], [RouterFail.failed, 'wireless set refused']);
      d.wifiSetRefused = false;
      d.wifiSetIgnored = true;
      r = await ReyeeService.setWifiPassword(d.host, d.password, 'Brand-New-77');
      expect([r.fail, r.detail], [RouterFail.failed, 'not saved']);
      d.wifiSetIgnored = false;
      d.wifiLagReads = 1;
      final reads = d.wifiReads;
      r = await ReyeeService.setWifiPassword(d.host, d.password, 'Brand-New-77');
      expect(r.ok, isTrue);
      expect(d.wifiReads - reads, 3, reason: 'قراءة + تأكيدٌ أوّل لم يظهر فيه + تأكيدٌ ثانٍ');
    });

    test('كلمة سرّ الراوتر مرفوضة ⇒ «رفض» ولا قراءة واي فاي', () async {
      d = FakeReyee(reyeeEw3000gx);
      await d.start();
      final r = await ReyeeService.readWifi(d.host, 'wrong-pass');
      expect([r.fail, d.wifiReads], [RouterFail.rejected, 0]);
    });

    test('عمليّة الواي فاي تتبنّى جلسة النبضة التي أغلقها الكرت قبلها — لا صفحةٌ ولا دخولٌ ثانٍ', () async {
      ReyeeService.linger = const Duration(seconds: 5);
      d = FakeReyee(reyeeEw3000gx);
      await d.start();
      final live = (await ReyeeService.openLive(d.host, d.password))!;
      expect(await live.sample(), isNotNull);
      await live.close(); // _routerOpBusy(true)
      final r = await ReyeeService.setWifiPassword(d.host, d.password, 'Brand-New-77');
      expect(r.ok, isTrue);
      final back = await ReyeeService.openLive(d.host, d.password); // النبضة تعود
      expect(back, isNotNull);
      expect([d.pages, d.logins], [1, 1]);
      await back!.close();
    });

    test('إعادة التشغيل: زرّ الصفحة (system reboot) ⇒ مؤكَّد، والجلسات تنتهي معه ولا تُتبنّى', () async {
      ReyeeService.linger = const Duration(seconds: 5);
      d = FakeReyee(reyeeEw1300g);
      await d.start();
      expect(await ReyeeService.readOnce(d.host, d.password), isNotNull);
      expect(ReyeeService.parkedCount, 1);
      final r = await RouterOps.reboot('reyee', d.host, '', d.password);
      expect([r.ok, r.value?.confirmed, d.reboots, d.logins, ReyeeService.parkedCount], [true, true, 1, 1, 0]);
      expect(d.forbidden, isEmpty);
      expect(d.paths.where((p) => p.endsWith('/api/system')).length, 1);
    });

    test('أُرسل الإقلاع وانقطع بلا ردّ ⇒ «يقلع غالباً» (غير مؤكَّد)', () async {
      d = FakeReyee(reyeeEw3000gx);
      await d.start();
      d.rebootSilent = true;
      final r = await ReyeeService.reboot(d.host, d.password);
      expect([r.ok, r.value?.confirmed, d.reboots], [true, false, 1]);
    });

    test('بلا جلسة (كلمة مرفوضة) ⇒ لا أمر إقلاع', () async {
      d = FakeReyee(reyeeEw3000gx);
      await d.start();
      final r = await ReyeeService.reboot(d.host, 'wrong-pass');
      expect([r.ok, r.fail, d.reboots], [false, RouterFail.rejected, 0]);
    });
  });

  group('تغيير اسم الشبكة — القاعدة والباني (صرفان)', () {
    test('قاعدة الاسم: غير فارغ، بلا مسافةٍ طرفيّة، ٣٢ بايتاً (٣٠ بمسافة) — الحرف العربيّ بايتان', () {
      expect(wifiNameProblem(''), isNotNull);
      expect(wifiNameProblem('   '), isNotNull);
      expect(wifiNameProblem(' Home'), isNotNull);
      expect(wifiNameProblem('Home '), isNotNull);
      expect(wifiNameProblem('Ho\tme'), isNotNull);
      expect(wifiNameProblem('A' * 32), isNull);
      expect(wifiNameProblem('A' * 33), isNotNull);
      expect(wifiNameProblem('${'A' * 15} ${'B' * 14}'), isNull, reason: '٣٠ بمسافة');
      expect(wifiNameProblem('${'A' * 15} ${'B' * 15}'), isNotNull);
      expect(wifiNameProblem('بيت علي'), isNull);
      expect(wifiNameProblem('ب' * 16), isNull, reason: '٣٢ بايتاً');
      expect(wifiNameProblem('ب' * 17), isNotNull, reason: '٣٤ بايتاً — يُقصّ على الهواء');
    });

    test('جسم التغيير: الاسم وحده في الرئيسيّة، والكلمات والحقول كما قُرئت؛ اسمٌ مأخوذ أو متطابق ⇒ لا جسم', () {
      final w = Map<String, dynamic>.from(jsonDecode(jsonEncode(reyeeWirelessByModel['EW3000GX'])) as Map)..['configId'] = '9';
      final b = ReyeeWifi.rename(w, {'1': 'Bait-Ali', '2': 'Bait-Ali-5G'});
      expect(b.why, isNull);
      final list = (b.body!['ssidList'] as List).cast<Map>();
      expect(list.map((e) => [e['wlanId'], e['ssidName'], e['password']]).toList(), [
        ['1', 'Bait-Ali', 'Fake-WiFi-Pass1'],
        ['2', 'Bait-Ali-5G', 'Fake-WiFi-Pass1'],
        ['3', 'Smart-2G', 'Fake-WiFi-Pass1'],
        ['4', 'Smart-5G', 'Fake-WiFi-Pass1'],
        ['5', 'Game-5G', ''],
      ]);
      expect(b.body!.containsKey('configId'), isFalse);
      expect(ReyeeWifi.rename(w, {'1': 'Smart-2G'}).why, 'taken', reason: 'اسم شبكةٍ معطّلة موجودة');
      expect(ReyeeWifi.rename(w, {'1': 'Home-WiFi-5G'}).why, 'taken', reason: 'اسم 5G ⇒ الصفحة تدمجهما');
      expect(ReyeeWifi.rename(w, {'3': 'X'}).why, 'none', reason: 'الذكيّة ليست رئيسيّة');
      expect(ReyeeWifi.named(w, {'1': 'Home-WiFi', '2': 'Home-WiFi-5G'}), isTrue);
      expect(ReyeeWifi.named(w, {'1': 'Other'}), isFalse);
    });
  });

  group('تغيير اسم الشبكة على الجهاز الوهميّ', () {
    late FakeReyee d;
    setUp(() {
      ReyeeService.reset();
      ReyeeService.linger = Duration.zero;
      ReyeeService.verifyDelay = const Duration(milliseconds: 20);
    });
    tearDown(() async {
      ReyeeService.reset();
      ReyeeService.linger = const Duration(seconds: 12);
      ReyeeService.verifyDelay = const Duration(milliseconds: 1500);
      await d.stop();
    });

    for (final f in [reyeeEw3000gx, reyeeEw1200gPro, reyeeEw1200, reyeeEw1300g]) {
      test('${f.model}: تغيير الاسم = قراءة ⇒ حفظ الإعداد كلّه بالاسم وحده ⇒ قراءةٌ تؤكّد', () async {
        d = FakeReyee(f);
        await d.start();
        final two = (d.wireless['ssidList'] as List).cast<Map>().any((e) => e['wlanId'] == '2');
        final names = {'1': 'Bait-Ali', if (two) '2': 'Bait-Ali-5G'};
        expect(RouterOps.canRename('reyee'), isTrue);
        final r = await RouterOps.setWifiNames('reyee', d.host, '', d.password, names);
        expect(r.ok, isTrue, reason: '${r.fail} ${r.detail}');
        expect(r.value!.map((w) => w.ssid).toList(), names.values.toList());
        expect(r.value!.every((w) => w.password == 'Fake-WiFi-Pass1'), isTrue, reason: 'الكلمة لم تتغيّر');
        expect(d.lastChanges, [for (final k in names.keys) '$k:ssidName']);
        expect(d.forbidden, isEmpty);
        expect([d.logins, d.wifiSets, d.logouts], [1, 1, 1]);
      });
    }

    test('اسمٌ عربيّ يُحفظ ويُقرأ كما هو', () async {
      d = FakeReyee(reyeeEw1300g);
      await d.start();
      final r = await ReyeeService.setWifiNames(d.host, d.password, {'1': 'بيت علي'});
      expect([r.ok, r.value?.single.ssid, r.value?.single.band], [true, 'بيت علي', '2.4G/5G']);
      expect(d.forbidden, isEmpty);
    });

    test('اسمٌ مأخوذ في الراوتر ⇒ «مستعمل» بلا حفظ؛ اسمان متطابقان أو فارغ ⇒ لا شيء يُرسل أصلاً', () async {
      d = FakeReyee(reyeeEw3000gx);
      await d.start();
      var r = await ReyeeService.setWifiNames(d.host, d.password, {'1': 'Smart-2G'});
      expect([r.fail, d.wifiSets, d.logins], [RouterFail.nameTaken, 0, 1]);
      r = await ReyeeService.setWifiNames(d.host, d.password, {'1': 'Same', '2': 'Same'});
      expect([r.fail, d.logins], [RouterFail.nameTaken, 1]);
      r = await RouterOps.setWifiNames('reyee', d.host, '', d.password, {'1': ''});
      expect([r.ok, d.logins, d.wifiSets], [false, 1, 0]);
      expect((await RouterOps.setWifiNames('tenda', d.host, '', d.password, {'1': 'X'})).fail, RouterFail.unsupported);
    });
  });
}
