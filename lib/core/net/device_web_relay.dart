import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'device_net.dart';

/// صفحة الجهاز عبر «الدرع» (٨ ديسمبر ٢٠٢٦ — المالك: «الوكيل مجرد إنه ينقر الدرع … من يدوس الدرع ومن ينقر على الآي بي يفتح الآي بي
/// مالته»، و«ما يحتاج يفتح VPN بتليفونه»): وسيطٌ صغير داخل التطبيق (SOCKS4/SOCKS5 على 127.0.0.1 بمنفذٍ عشوائيّ) يوجَّه إليه متصفّح
/// الصفحة ([DeviceWebScreen]) — كلّ اتّصالٍ منه إلى عنوان الجهاز نفسه يمرّ عبر ممرّ الخادم ونفق الوكيل ([DeviceNet.vpn] ⇒
/// [VpnPipe])، كما تمرّ قراءات الأجهزة بالدرع؛ وغيره مباشرةً كما يفعله المتصفّح وحده. لا يُكتب شيء من البايتات ولا يُطبع.
class DeviceWebRelay {
  DeviceWebRelay._(this._server, this._deviceHost);

  final ServerSocket _server;
  String? _deviceHost;

  /// عنوان الجهاز الذي يمرّ عبر الممرّ الآن — null ⇒ كلّ شيءٍ مباشرةً. ويندوز (بيئة WebView2 تُوجَّه مرّةً للعمليّة كلّها) يبقي
  /// وسيطاً واحداً ويبدّل هذا مع كلّ صفحة؛ أندرويد والآيفون والماك وسيطٌ لكلّ صفحة.
  String? get pipeHost => _deviceHost;
  set pipeHost(String? h) => _deviceHost = h == null ? null : _norm(h);
  final _open = <Socket>{};
  bool _closed = false;

  /// المنفذ المحلّيّ الذي يُعطى للمتصفّح.
  int get port => _server.port;

  /// اتّصالاتٌ مرّت عبر الممرّ — للاختبار.
  int piped = 0;

  /// آخر سببٍ تعذّر به الوصول عبر الممرّ (نفق الوكيل لا يردّ…) — يُقال للمدير بدل «الجهاز ما ردّ» المجرّد.
  String? lastError;

  /// للاختبار: كيف يُفتح اتّصال الجهاز (بدل الممرّ) — `(host, port)`.
  @visibleForTesting
  static Future<Socket> Function(String host, int port)? debugPipeConnect;

  /// للاختبار: الاتّصال المباشر بعنوانٍ عامّ.
  @visibleForTesting
  static Future<Socket> Function(String host, int port)? debugDirectConnect;

  static Future<DeviceWebRelay> start(String? deviceHost) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final r = DeviceWebRelay._(server, deviceHost == null ? null : _norm(deviceHost));
    server.listen(r._accept, onError: (Object _) {});
    return r;
  }

  static String _norm(String h) => h.trim().toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _server.close();
    } catch (_) {}
    for (final s in _open.toList()) {
      s.destroy();
    }
    _open.clear();
  }

  /// ما يُفعل باتّصالٍ إلى [host]: `pipe` (عنوان الجهاز نفسه — عبر الممرّ) · `direct` (غيره كما يفعله المتصفّح وحده: خطوط الصفحة
  /// وصورها من الإنترنت، أو عنوانٌ آخر على شبكة الهاتف نفسها). الممرّ لعنوان الجهاز وحده — لا يصير الوسيط بوّابةً لشبكة الوكيل.
  @visibleForTesting
  static String routeFor(String? deviceHost, String host) =>
      deviceHost != null && _norm(host) == _norm(deviceHost) ? 'pipe' : 'direct';

  Future<void> _accept(Socket client) async {
    if (_closed) {
      client.destroy();
      return;
    }
    _open.add(client);
    final rd = _Reader(client);
    Socket? up;
    try {
      final v = await rd.byte();
      final ({String host, int port, bool socks5}) target;
      if (v == 5) {
        final n = await rd.byte();
        await rd.take(n); // طرق التوثيق — «بلا توثيق» وحده
        client.add([5, 0]);
        final req = await rd.take(4); // VER CMD RSV ATYP
        if (req[1] != 1) {
          client.add([5, 7, 0, 1, 0, 0, 0, 0, 0, 0]); // CONNECT وحده
          throw const _Refused();
        }
        final String host;
        switch (req[3]) {
          case 1:
            host = (await rd.take(4)).join('.');
          case 3:
            host = String.fromCharCodes(await rd.take(await rd.byte()));
          case 4:
            host = InternetAddress.fromRawAddress(Uint8List.fromList(await rd.take(16))).address;
          default:
            client.add([5, 8, 0, 1, 0, 0, 0, 0, 0, 0]);
            throw const _Refused();
        }
        final p = await rd.take(2);
        target = (host: host, port: (p[0] << 8) | p[1], socks5: true);
      } else if (v == 4) {
        final head = await rd.take(7); // CMD PORT(2) IP(4)
        if (head[0] != 1) {
          client.add([0, 0x5B, 0, 0, 0, 0, 0, 0]);
          throw const _Refused();
        }
        await rd.until0(); // USERID
        var host = head.sublist(3, 7).join('.');
        // SOCKS4a: 0.0.0.x ⇒ الاسم بعد المعرّف
        if (head[3] == 0 && head[4] == 0 && head[5] == 0 && head[6] != 0) host = String.fromCharCodes(await rd.until0());
        target = (host: host, port: (head[1] << 8) | head[2], socks5: false);
      } else {
        throw const _Refused();
      }
      final route = routeFor(_deviceHost, target.host);
      try {
        up = route == 'pipe' ? await _pipe(target.host, target.port) : await _direct(target.host, target.port);
      } catch (e) {
        if (route == 'pipe') lastError = '$e';
        _fail(client, target.socks5);
        throw const _Refused();
      }
      if (route == 'pipe') piped++;
      if (_closed) {
        up.destroy();
        throw const _Refused();
      }
      _open.add(up);
      client.add(target.socks5 ? [5, 0, 0, 1, 0, 0, 0, 0, 0, 0] : [0, 0x5A, 0, 0, 0, 0, 0, 0]);
      // ما بقي من الطلب بعد المصافحة (المتصفّح قد يرسله مباشرةً) ⇒ للجهاز، ثمّ الاتّجاهان كما هما
      final rest = rd.rest();
      if (rest.isNotEmpty) up.add(rest);
      final upSock = up;
      rd.forwardTo(upSock);
      upSock.listen(
        client.add,
        onDone: () => _end(client, upSock),
        onError: (Object _) => _end(client, upSock),
        cancelOnError: true,
      );
    } catch (_) {
      _open.remove(client);
      if (up != null) _open.remove(up);
      client.destroy();
      up?.destroy();
    }
  }

  void _end(Socket a, Socket b) {
    _open.remove(a);
    _open.remove(b);
    a.destroy();
    b.destroy();
  }

  static void _fail(Socket client, bool socks5) {
    try {
      client.add(socks5 ? [5, 5, 0, 1, 0, 0, 0, 0, 0, 0] : [0, 0x5B, 0, 0, 0, 0, 0, 0]);
    } catch (_) {}
  }

  Future<Socket> _pipe(String host, int port) {
    final f = debugPipeConnect;
    if (f != null) return f(host, port);
    // عبر الممرّ مهما كان الوضع: الشاشة قرّرت أنّ الجهاز لا يُصل مباشرةً والدرع شغّال
    return DeviceNet.vpn(() => DeviceNet.connect(host, port, timeout: const Duration(seconds: 12)));
  }

  Future<Socket> _direct(String host, int port) {
    final f = debugDirectConnect;
    if (f != null) return f(host, port);
    return Socket.connect(host, port, timeout: const Duration(seconds: 12));
  }
}

class _Refused implements Exception {
  const _Refused();
}

/// قارئ المصافحة: يجمع ما يصل من المتصفّح حتى يكفي، ثمّ يمرّر الباقي كما هو للجهاز.
class _Reader {
  _Reader(Socket s) {
    _sub = s.listen(
      (d) {
        final t = _target;
        if (t != null) {
          t.add(d);
          return;
        }
        _buf.add(d);
        _wake();
      },
      onDone: () {
        _done = true;
        final t = _target;
        if (t != null) t.destroy();
        _wake();
      },
      onError: (Object _) {
        _done = true;
        _target?.destroy();
        _wake();
      },
      cancelOnError: true,
    );
  }

  late final StreamSubscription<Uint8List> _sub;
  final _buf = BytesBuilder(copy: false);
  var _pos = 0;
  Uint8List? _bytes;
  bool _done = false;
  Completer<void>? _waiter;
  Socket? _target;

  void _wake() {
    final w = _waiter;
    _waiter = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  Uint8List get _data {
    if (_buf.length > 0) {
      final old = _bytes == null ? Uint8List(0) : Uint8List.sublistView(_bytes!, _pos);
      final b = BytesBuilder(copy: false)
        ..add(old)
        ..add(_buf.takeBytes());
      _bytes = b.takeBytes();
      _pos = 0;
    }
    return _bytes ?? Uint8List(0);
  }

  Future<List<int>> take(int n) async {
    while (true) {
      final d = _data;
      if (d.length - _pos >= n) {
        final r = d.sublist(_pos, _pos + n);
        _pos += n;
        return r;
      }
      if (_done) throw const _Refused();
      await (_waiter = Completer<void>()).future.timeout(const Duration(seconds: 15));
    }
  }

  Future<int> byte() async => (await take(1))[0];

  Future<List<int>> until0() async {
    final out = <int>[];
    while (true) {
      final b = await byte();
      if (b == 0) return out;
      out.add(b);
      if (out.length > 255) throw const _Refused();
    }
  }

  List<int> rest() {
    final d = _data;
    final r = d.sublist(_pos);
    _pos = d.length;
    return r;
  }

  void forwardTo(Socket s) {
    _target = s;
    if (_done) s.destroy();
    // الاشتراك نفسه يكمل: ما يصل بعد الآن يذهب لـ[s] مباشرةً
    _sub.resume();
  }
}
