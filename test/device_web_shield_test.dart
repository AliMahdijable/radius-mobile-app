import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/net/device_net.dart';
import 'package:rad_mysvcs/core/net/device_web_relay.dart';
import 'package:rad_mysvcs/core/net/vpn_pipe.dart';
import 'package:rad_mysvcs/core/net/web_proxy.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_ip_link.dart';

import 'visual_perm/visual_perm_harness.dart';

/// صفحة الجهاز عبر «الدرع» (٨ ديسمبر — المالك: «من يدوس الدرع ومن ينقر على الآي بي يفتح الآي بي مالته»، و«ما يحتاج يفتح VPN
/// بتليفونه»): وسيطٌ محلّيّ (SOCKS4/5) يمرّر اتّصالات عنوان الجهاز وحده عبر الممرّ، وقرار الطريق (الدرع + خاصّ + لا يردّ مباشرةً)،
/// وتوجيه المتصفّح ورفعه، والشريط والرسائل. المقابس هنا حقيقيّة على 127.0.0.1؛ والممرّ نفسه مجرَّبٌ بقسم الأجهزة.
class _Engine implements DeviceWebEngine {
  _Engine(this.cb);
  final DeviceWebCallbacks cb;
  final opened = <Uri>[];
  @override
  Widget view(BuildContext context) => const SizedBox.expand(key: ValueKey('fake-web'));
  @override
  Future<void> open(Uri url) async => opened.add(url);
  @override
  Future<void> reload() async {}
  @override
  Future<bool> canGoBack() async => false;
  @override
  Future<void> goBack() async {}
  @override
  Future<Object?> runScript(String js) async => 'none';
}

/// خادم «جهاز» محلّيّ: يقرأ سطر الطلب ويردّ نصّاً يذكر ما وصله.
Future<ServerSocket> _device() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  s.listen((c) {
    final buf = StringBuffer();
    c.listen((d) {
      buf.write(latin1.decode(d));
      if (buf.toString().contains('\r\n\r\n')) {
        final line = buf.toString().split('\r\n').first;
        c.add(latin1.encode('HTTP/1.1 200 OK\r\nContent-Length: ${line.length}\r\nConnection: close\r\n\r\n$line'));
        c.close();
      }
    }, onError: (Object _) {});
  });
  return s;
}

Future<List<int>> _readN(Stream<List<int>> s, int n) async {
  final out = <int>[];
  await for (final d in s) {
    out.addAll(d);
    if (out.length >= n) break;
  }
  return out;
}

/// ممرّ الخادم بلا خادم ([VpnPipeTransport]) — كلّ ممرٍّ مقبسٌ حقيقيّ إلى «الجهاز» المحلّيّ؛ يمرّ به كود [VpnPipe] الحقيقيّ كلّه.
class _Pipes implements VpnPipeTransport {
  _Pipes(this.port);
  final int port;
  final opened = <String>[];
  final _socks = <String, Socket>{};
  final _bufs = <String, BytesBuilder>{};
  final _ended = <String>{};
  final _waiters = <String, Completer<void>>{};
  var _n = 0;

  @override
  Future<({String id, int? ms})> open(String host, int p, Duration timeout) async {
    final id = (++_n).toRadixString(16).padLeft(24, '0');
    final s = await Socket.connect(InternetAddress.loopbackIPv4, port);
    opened.add('$host:$p');
    _socks[id] = s;
    _bufs[id] = BytesBuilder();
    s.listen((d) {
      _bufs[id]!.add(d);
      _waiters.remove(id)?.complete();
    }, onDone: () {
      _ended.add(id);
      _waiters.remove(id)?.complete();
    }, onError: (Object _) {});
    return (id: id, ms: 30);
  }

  @override
  Future<bool> write(String id, Uint8List data) async {
    final s = _socks[id];
    if (s == null) return false;
    s.add(data);
    return true;
  }

  @override
  Future<PipeRead?> read(String id, Duration wait) async {
    if (!_socks.containsKey(id)) return null;
    if (_bufs[id]!.isEmpty && !_ended.contains(id)) {
      final c = _waiters[id] = Completer<void>();
      await c.future.timeout(const Duration(milliseconds: 200), onTimeout: () {});
    }
    final data = _bufs[id]!.takeBytes();
    final end = _ended.contains(id);
    if (end) _socks.remove(id)?.destroy();
    return PipeRead(data, end);
  }

  @override
  Future<void> close(String id) async => _socks.remove(id)?.destroy();

  @override
  Future<({Uint8List data, int? ms})> udp(String host, int port, Uint8List data, Duration timeout) async =>
      throw TimeoutException('-');

  @override
  Future<List<int>> ping(String host, int count, Duration timeout) async => const [];

  @override
  Future<PipeRoute> route() async => const PipeRoute.ok('company');

  @override
  Future<void> release() async {}
}

void main() {
  tearDown(() {
    DeviceWebRelay.debugPipeConnect = null;
    DeviceWebRelay.debugDirectConnect = null;
    DeviceWebScreen.debugNeedsPipe = null;
    DeviceWebScreen.debugDirectConnect = null;
    DeviceWebScreen.debugOnRelay = null;
    DeviceWebScreen.debugSupported = null;
    DeviceWebScreen.debugEngineFactory = null;
    WebProxy.debugSet = null;
    WebProxy.debugClear = null;
    DeviceNet.vpnOn = () => false;
  });

  group('الوسيط', () {
    test('الطريق: عنوان الجهاز وحده عبر الممرّ، وغيره مباشرةً', () {
      expect(DeviceWebRelay.routeFor('10.70.241.2', '10.70.241.2'), 'pipe');
      expect(DeviceWebRelay.routeFor('10.70.241.2', ' 10.70.241.2 '), 'pipe');
      expect(DeviceWebRelay.routeFor('10.70.241.2', '10.70.241.3'), 'direct', reason: 'لا يصير بوّابةً لشبكة الوكيل');
      expect(DeviceWebRelay.routeFor('10.70.241.2', 'fonts.googleapis.com'), 'direct');
      expect(DeviceWebRelay.routeFor('[FE80::1]', 'fe80::1'), 'pipe');
    });

    test('SOCKS5: المصافحة ثمّ الطلب للجهاز عبر الممرّ والردّ للمتصفّح — والطلب الملتصق بالمصافحة لا يضيع', () async {
      final dev = await _device();
      final asked = <String>[];
      DeviceWebRelay.debugPipeConnect = (h, p) {
        asked.add('$h:$p');
        return Socket.connect(InternetAddress.loopbackIPv4, dev.port);
      };
      final relay = await DeviceWebRelay.start('10.70.241.2');
      final c = await Socket.connect(InternetAddress.loopbackIPv4, relay.port);
      final rx = c.asBroadcastStream();
      c.add([5, 1, 0]);
      expect(await _readN(rx, 2), [5, 0]);
      // CONNECT 10.70.241.2:80 والطلب نفسه في الكتابة نفسها
      c.add([5, 1, 0, 1, 10, 70, 241, 2, 0, 80, ...latin1.encode('GET /webfig/ HTTP/1.1\r\nHost: 10.70.241.2\r\n\r\n')]);
      final reply = await _readN(rx, 10);
      expect(reply.sublist(0, 2), [5, 0]);
      final body = latin1.decode(await rx.fold<List<int>>(reply.sublist(10), (a, b) => a..addAll(b)));
      expect(body, contains('GET /webfig/ HTTP/1.1'));
      expect(asked, ['10.70.241.2:80']);
      expect(relay.piped, 1);
      c.destroy();
      await relay.close();
      await dev.close();
    });

    test('SOCKS4 (أندرويد «socks://»): العنوان بأربع بايتات والمنفذ', () async {
      final dev = await _device();
      DeviceWebRelay.debugPipeConnect = (h, p) => Socket.connect(InternetAddress.loopbackIPv4, dev.port);
      final relay = await DeviceWebRelay.start('192.168.88.1');
      final c = await Socket.connect(InternetAddress.loopbackIPv4, relay.port);
      final rx = c.asBroadcastStream();
      c.add([4, 1, 0x1F, 0x90, 192, 168, 88, 1, ...latin1.encode('agent'), 0]);
      final reply = await _readN(rx, 8);
      expect(reply.sublist(0, 2), [0, 0x5A]);
      c.add(latin1.encode('GET / HTTP/1.1\r\nHost: 192.168.88.1:8080\r\n\r\n'));
      final body = latin1.decode(await rx.fold<List<int>>(reply.sublist(8), (a, b) => a..addAll(b)));
      expect(body, contains('GET / HTTP/1.1'));
      expect(relay.piped, 1);
      c.destroy();
      await relay.close();
      await dev.close();
    });

    test('الطريق الحقيقيّ للتطبيق: الوسيط ⇒ DeviceNet ⇒ VpnPipe (كود الممرّ كلّه) ⇒ الجهاز — كما تقرأ لوحات الأجهزة بالدرع', () async {
      final dev = await _device();
      final pipes = _Pipes(dev.port);
      VpnPipe.transport = pipes;
      VpnPipe.wait = const Duration(milliseconds: 200);
      DeviceNet.vpnOn = () => false; // الوسيط يمرّ بالممرّ مهما كان الوضع (الشاشة قرّرت)
      final relay = await DeviceWebRelay.start('10.70.241.2');
      final c = await Socket.connect(InternetAddress.loopbackIPv4, relay.port);
      final rx = c.asBroadcastStream();
      c.add([5, 1, 0]);
      await _readN(rx, 2);
      c.add([5, 1, 0, 1, 10, 70, 241, 2, 0, 80]);
      final reply = await _readN(rx, 10);
      expect(reply.sublist(0, 2), [5, 0]);
      c.add(latin1.encode('GET /webfig/ HTTP/1.1\r\nHost: 10.70.241.2\r\n\r\n'));
      final body = latin1.decode(await rx.fold<List<int>>(reply.sublist(10), (a, b) => a..addAll(b)).timeout(const Duration(seconds: 10)));
      expect(body, contains('GET /webfig/ HTTP/1.1'));
      expect(pipes.opened, ['10.70.241.2:80']);
      expect(relay.piped, 1);
      c.destroy();
      await relay.close();
      await dev.close();
    });

    test('غير الجهاز ⇒ مباشرةً لا عبر الممرّ', () async {
      final dev = await _device();
      var piped = 0, direct = 0;
      DeviceWebRelay.debugPipeConnect = (h, p) {
        piped++;
        return Socket.connect(InternetAddress.loopbackIPv4, dev.port);
      };
      DeviceWebRelay.debugDirectConnect = (h, p) {
        direct++;
        return Socket.connect(InternetAddress.loopbackIPv4, dev.port);
      };
      final relay = await DeviceWebRelay.start('10.70.241.2');
      final c = await Socket.connect(InternetAddress.loopbackIPv4, relay.port);
      final rx = c.asBroadcastStream();
      c.add([5, 1, 0]);
      await _readN(rx, 2);
      final name = latin1.encode('fonts.example.com');
      c.add([5, 1, 0, 3, name.length, ...name, 1, 187]);
      expect((await _readN(rx, 10)).sublist(0, 2), [5, 0]);
      expect([piped, direct], [0, 1]);
      c.destroy();
      await relay.close();
      await dev.close();
    });

    test('النفق لا يصل ⇒ ردّ «رُفض» للمتصفّح وسببه محفوظ — لا تعليق', () async {
      DeviceWebRelay.debugPipeConnect = (h, p) async => throw const SocketException('TUNNEL_FAILED');
      final relay = await DeviceWebRelay.start('10.70.241.2');
      final c = await Socket.connect(InternetAddress.loopbackIPv4, relay.port);
      final rx = c.asBroadcastStream();
      c.add([5, 1, 0]);
      await _readN(rx, 2);
      c.add([5, 1, 0, 1, 10, 70, 241, 2, 0, 80]);
      final reply = await _readN(rx, 2);
      expect(reply.sublist(0, 2), [5, 5]);
      expect(relay.lastError, contains('TUNNEL_FAILED'));
      c.destroy();
      await relay.close();
    });

    test('الإغلاق يقطع الاتّصالات المفتوحة ولا يقبل جديداً', () async {
      final relay = await DeviceWebRelay.start('10.70.241.2');
      final port = relay.port;
      final c = await Socket.connect(InternetAddress.loopbackIPv4, port);
      final done = c.drain<void>().timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await relay.close();
      await done;
      await expectLater(Socket.connect(InternetAddress.loopbackIPv4, port), throwsA(isA<SocketException>()));
    });
  });

  group('قرار الطريق', () {
    final url = Uri.parse('http://10.70.241.2');
    test('الدرع مطفأ ⇒ مباشرةً بلا سؤال الشبكة', () async {
      var asked = 0;
      DeviceWebScreen.debugDirectConnect = (h, p) async => throw StateError('${asked++}');
      DeviceNet.vpnOn = () => false;
      expect(await DeviceWebScreen.needsPipe(url), isFalse);
      expect(asked, 0);
    });

    test('الدرع شغّال: عنوانٌ عامّ ⇒ مباشرةً؛ الجهاز يردّ أو يرفض المنفذ (هنا) ⇒ مباشرةً؛ لا يردّ ⇒ عبر الدرع', () async {
      DeviceNet.vpnOn = () => true;
      expect(await DeviceWebScreen.needsPipe(Uri.parse('http://185.10.10.10')), isFalse);
      final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      srv.listen((c) => c.destroy());
      DeviceWebScreen.debugDirectConnect = (h, p) => Socket.connect(InternetAddress.loopbackIPv4, srv.port);
      expect(await DeviceWebScreen.needsPipe(url), isFalse, reason: 'على شبكته');
      DeviceWebScreen.debugDirectConnect =
          (h, p) async => throw const SocketException('refused', osError: OSError('Connection refused', 61));
      expect(await DeviceWebScreen.needsPipe(url), isFalse, reason: 'الرفض يعني أنّ الجهاز هنا');
      DeviceWebScreen.debugDirectConnect = (h, p) async => throw const SocketException('timed out');
      expect(await DeviceWebScreen.needsPipe(url), isTrue);
      DeviceWebScreen.debugDirectConnect =
          (h, p) async => throw const SocketException('no route', osError: OSError('No route to host', 65));
      expect(await DeviceWebScreen.needsPipe(url), isTrue);
      await srv.close();
    });
  });

  group('الصفحة عبر الدرع', () {
    setUpAll(visualSetUpAll);
    _Engine? engine;
    var sets = <int>[], clears = 0;
    DeviceWebRelay? relay;

    setUp(() {
      engine = null;
      sets = [];
      clears = 0;
      relay = null;
      DeviceIpLink.launcher = (u) async => true;
      DeviceWebScreen.debugSupported = true;
      DeviceWebScreen.debugEngineFactory = (cb) => engine = _Engine(cb);
      DeviceWebScreen.debugOnRelay = (r) => relay = r;
      WebProxy.debugSet = (p) async {
        sets.add(p);
        return true;
      };
      WebProxy.debugClear = () async => clears++;
    });

    Future<void> open(WidgetTester t, {VisualDevice d = phone}) async {
      await pumpVisual(t, d, home: (_) => const Scaffold(body: Center(child: DeviceIpLink('10.70.241.2', title: 'برج الشمال'))));
      await settle(t, seconds: 1);
      await t.runAsync(() async {
        await t.tap(find.text('10.70.241.2'));
        await t.pump();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.byType(DeviceWebScreen), findsOneWidget);
    }

    testWidgets('الجهاز ليس هنا والدرع شغّال ⇒ الوسيط ثمّ توجيه المتصفّح إليه قبل إنشائه، و«عبر الدرع» بلا «افتح بالمتصفح»', (t) async {
      DeviceWebScreen.debugNeedsPipe = (_) async => true;
      await open(t);
      expect(relay, isNotNull);
      expect(sets, [relay!.port]);
      expect(engine!.opened.single.toString(), 'http://10.70.241.2');
      expect(find.byKey(const ValueKey('device-web-shield')), findsOneWidget);
      expect(find.byKey(const ValueKey('device-web-browser')), findsNothing);
      engine!.cb.onFailed(DeviceWebFailure.unreachable);
      await t.pump();
      expect(find.text('الجهاز ما ردّ عبر VPN'), findsOneWidget);
      expect(find.byKey(const ValueKey('device-web-failed-browser')), findsNothing);
      // الإغلاق يرفع التوجيه ويغلق الوسيط
      final port = relay!.port;
      await t.runAsync(() async {
        await t.tap(find.byKey(const ValueKey('device-web-close')));
        await t.pump();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await t.pump(const Duration(milliseconds: 800));
      expect(clears, 1);
      await t.runAsync(() async {
        await expectLater(Socket.connect(InternetAddress.loopbackIPv4, port), throwsA(isA<SocketException>()));
      });
    });

    testWidgets('على شبكة الجهاز (أو الدرع مطفأ) ⇒ كما كانت: لا وسيط ولا توجيه', (t) async {
      DeviceWebScreen.debugNeedsPipe = (_) async => false;
      await open(t);
      expect(relay, isNull);
      expect(sets, isEmpty);
      expect(find.byKey(const ValueKey('device-web-shield')), findsNothing);
      expect(find.byKey(const ValueKey('device-web-browser')), findsOneWidget);
    });

    testWidgets('النظام لا يوجّه الصفحة (آيفون قبل 17) ⇒ مباشرةً، وإن لم تفتح يقال السبب', (t) async {
      DeviceWebScreen.debugNeedsPipe = (_) async => true;
      WebProxy.debugSet = (p) async => false;
      await open(t);
      expect(find.byKey(const ValueKey('device-web-shield')), findsNothing);
      engine!.cb.onFailed(DeviceWebFailure.unreachable);
      await t.pump();
      expect(find.textContaining('«وضع VPN» لا يشمل صفحة الجهاز على هذا الإصدار من النظام'), findsOneWidget);
    });

    for (final d in [
      const VisualDevice('_320', Size(320, 760), 3),
      const VisualDevice('_320_dark', Size(320, 760), 3, dark: true),
    ]) {
      testWidgets('الشكل ٣٢٠ × ١٢٠٪ ${d.dark ? 'داكن' : 'فاتح'}: «عبر الدرع» و«شهادة غير موثّقة» معاً والمضيف لا يُقصّ', (t) async {
        t.platformDispatcher.textScaleFactorTestValue = 1.2;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        DeviceWebScreen.debugNeedsPipe = (_) async => true;
        await open(t, d: d);
        engine!.cb.onStarted('https://10.70.241.2:8443/webfig/');
        expect(await engine!.cb.onCertificate(), isTrue);
        await t.pump();
        final host = t.renderObject<RenderParagraph>(find.byKey(const ValueKey('device-web-host')));
        expect(host.didExceedMaxLines, isFalse);
        for (final k in ['device-web-shield', 'device-web-untrusted', 'device-web-host', 'device-web-copy']) {
          final r = t.getRect(find.byKey(ValueKey(k)));
          expect(r.left >= -0.5 && r.right <= d.size.width + 0.5, isTrue, reason: '$k خارج الشاشة');
        }
        engine!.cb.onFailed(DeviceWebFailure.unreachable);
        await t.pump();
        expect(t.takeException(), isNull);
        await t.runAsync(() async {
          await t.tap(find.byKey(const ValueKey('device-web-close')));
          await t.pump();
          await Future<void>.delayed(const Duration(milliseconds: 200));
        });
        await t.pump(const Duration(milliseconds: 800));
      });
    }
  });
}
