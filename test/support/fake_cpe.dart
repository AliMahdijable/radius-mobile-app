// جهازٌ وهميّ على المضيف المحلّيّ لاختبار «الكاشف»: صفحةٌ لكلّ مسار، وسجلُّ ما وصله بالضبط (الترتيب والجسم والترويسات).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// ما وصل الجهاز — كما وصله.
class CpeHit {
  CpeHit(this.method, this.path, this.query, this.body, this.headers);
  final String method, path, query, body;
  final Map<String, String> headers;
  String get uri => query.isEmpty ? path : '$path?$query';
  Map<String, String> get form => Uri.splitQueryString(body);
  Map<String, String> get args => Uri.splitQueryString(query);
  String get cookie => headers['cookie'] ?? '';
  @override
  String toString() => '$method $uri';
}

class CpeTurn {
  CpeTurn(this.hit, this.res);
  final CpeHit hit;
  final HttpResponse res;

  void html(String body, {int status = 200}) {
    res
      ..statusCode = status
      ..headers.contentType = ContentType.html
      ..write(body);
  }

  void text(String body, {int status = 200, String type = 'text/plain'}) {
    res
      ..statusCode = status
      ..headers.set(HttpHeaders.contentTypeHeader, type)
      ..write(body);
  }

  void json(Object body, {int status = 200}) {
    res
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
  }

  void redirect(String to, {int status = 302}) {
    res
      ..statusCode = status
      ..headers.set(HttpHeaders.locationHeader, to);
  }

  void cookie(String c) => res.headers.add(HttpHeaders.setCookieHeader, c);
}

class FakeCpe {
  FakeCpe(this.on, {this.server = ''});

  /// صفحات الجهاز. يعيد false ⇒ يُقطع الاتّصال بلا ردّ.
  final FutureOr<bool?> Function(CpeTurn t) on;
  final String server;
  final hits = <CpeHit>[];
  HttpServer? _s;

  int get port => _s!.port;
  String get host => '127.0.0.1:$port';
  List<String> get seen => [for (final h in hits) '$h'];
  int count(String path) => hits.where((h) => h.path == path).length;

  Future<FakeCpe> start({SecurityContext? tls}) async {
    _s = tls == null ? await HttpServer.bind('127.0.0.1', 0) : await HttpServer.bindSecure('127.0.0.1', 0, tls);
    _s!.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      final h = <String, String>{};
      req.headers.forEach((k, v) => h[k.toLowerCase()] = v.join(', '));
      final hit = CpeHit(req.method, req.uri.path, req.uri.query, body, h);
      hits.add(hit);
      final res = req.response;
      if (server.isNotEmpty) res.headers.set(HttpHeaders.serverHeader, server);
      try {
        if (await on(CpeTurn(hit, res)) == false) {
          (await res.detachSocket(writeHeaders: false)).destroy();
          return;
        }
        await res.close();
      } catch (_) {/* قُطع من الطرف الآخر */}
    }, onError: (_) {});
    return this;
  }

  Future<void> stop() async => _s?.close(force: true);
}

/// شهادةٌ موقّعةٌ ذاتيّاً تُولَّد وقت الاختبار (لا مفتاح محفوظاً في المستودع) — null حين لا يوجد openssl.
Future<SecurityContext?> selfSigned() async {
  final dir = await Directory.systemTemp.createTemp('cpe_tls');
  try {
    final r = await Process.run('openssl', [
      'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '2', '-subj', '/CN=cpe.test', //
      '-keyout', '${dir.path}/k.pem', '-out', '${dir.path}/c.pem'
    ]);
    if (r.exitCode != 0) return null;
    return SecurityContext()
      ..useCertificateChain('${dir.path}/c.pem')
      ..usePrivateKey('${dir.path}/k.pem');
  } on ProcessException {
    return null;
  } finally {
    await dir.delete(recursive: true);
  }
}
