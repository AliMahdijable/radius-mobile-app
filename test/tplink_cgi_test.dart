// راوتر TP-Link بواجهة CGI وتعمية GDPR (Archer C50 v4 — قِيس حيّاً ١٢ نوفمبر بدخولٍ واحدٍ لكلّ تجربة): RSA بلا حشو (قطعٌ ٦٤ حرفاً)،
// كوكي الجلسة ومسحه بـExpires 1970، وراوترٌ وهميّ محلّيّ بالقواعد المقيسة — أهمّها أنّ **الجهاز يربط الجلسة المعمّاة بالاتّصال**: قراءةٌ
// على اتّصالٍ غير اتّصال الدخول ⇒ 500 ومسح الكوكي (كان هذا سبب كلّ 500 قبل نقل الجلسة كلّها على اتّصالٍ محفوظ). قيمٌ وهميّة.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';
import 'package:rad_mysvcs/core/net/tplink_agile_service.dart' show AgileCrypto;
import 'package:rad_mysvcs/core/net/tplink_cgi_service.dart';

class _Rsa {
  late final String nHex, eHex;
  late final BigInt n, d;
  _Rsa() {
    final rng = SecureRandom('Fortuna')..seed(KeyParameter(Uint8List.fromList(List.generate(32, (i) => (i * 11 + 5) & 0xff))));
    final gen = RSAKeyGenerator()..init(ParametersWithRandom(RSAKeyGeneratorParameters(BigInt.parse('65537'), 512, 64), rng));
    final pair = gen.generateKeyPair();
    final pub = pair.publicKey;
    final prv = pair.privateKey;
    n = pub.modulus!;
    d = prv.privateExponent!;
    nHex = n.toRadixString(16).toUpperCase();
    eHex = '010001';
  }

  /// فكّ RSA بلا حشو: كلّ قطعة ⇒ بايتاتها ⇒ تُسقط الأصفار الذيليّة.
  String decryptNoPad(String hex) {
    final keyLen = (n.bitLength + 7) >> 3;
    final out = StringBuffer();
    for (var i = 0; i + keyLen * 2 <= hex.length; i += keyLen * 2) {
      var m = BigInt.parse(hex.substring(i, i + keyLen * 2), radix: 16).modPow(d, n);
      final bytes = List<int>.filled(keyLen, 0);
      for (var j = keyLen - 1; j >= 0; j--) {
        bytes[j] = (m & BigInt.from(0xff)).toInt();
        m = m >> 8;
      }
      var end = bytes.length;
      while (end > 0 && bytes[end - 1] == 0) {
        end--;
      }
      out.write(utf8.decode(bytes.sublist(0, end)));
    }
    return out.toString();
  }

  /// فكّ RSA بحشوة PKCS#1 v1.5 (النوع ٢): `00 02 <عشوائيّ غير صفريّ> 00 <النصّ>` — غيرها ⇒ null (الجهاز لا يفكّ التوقيع).
  String? decryptPkcs1(String hex) {
    final keyLen = (n.bitLength + 7) >> 3;
    final out = StringBuffer();
    if (hex.isEmpty || hex.length % (keyLen * 2) != 0) return null;
    for (var i = 0; i + keyLen * 2 <= hex.length; i += keyLen * 2) {
      var m = BigInt.parse(hex.substring(i, i + keyLen * 2), radix: 16).modPow(d, n);
      final bytes = List<int>.filled(keyLen, 0);
      for (var j = keyLen - 1; j >= 0; j--) {
        bytes[j] = (m & BigInt.from(0xff)).toInt();
        m = m >> 8;
      }
      if (bytes[0] != 0 || bytes[1] != 2) return null;
      final z = bytes.indexOf(0, 2);
      if (z < 10) return null; // ثمانية بايتات حشوٍ على الأقلّ
      out.write(utf8.decode(bytes.sublist(z + 1)));
    }
    return out.toString();
  }
}

/// راوترٌ وهميّ بقواعد Archer C50 v4 المقيسة.
class _FakeC50 {
  _FakeC50(this.rsa);
  final _Rsa rsa;
  late HttpServer server;
  String user = 'admin';
  String pass = 'admin';
  final seq = 761011988;
  String? session; // الكوكي
  int? sessionPort; // اتّصال الدخول
  String? key, iv;
  int logins = 0, wrong = 0, logouts = 0, reads = 0, rejectedConn = 0;
  final ports = <int>{};

  /// فرموير أحدث (قِيس ٢٥ ديسمبر): كلمة المرور وحدها واليوزر ثابت admin (`INCLUDE_FORBIDDEN_OLD_PWD=1` في oid_str.js)
  bool passwordOnly = false;

  /// توقيعٌ بحشوة PKCS#1 (`rsaEncrypt(…,512,1)` في tpEncrypt.js) — غيره لا يُفكّ
  bool pkcs1 = false;

  /// كلمة مرورٍ غلط ⇒ يقطع الاتّصال بلا ردّ ويزيد عدّاده (TL-WR840N/845N بهذا الفرموير)
  bool silentWrong = false;

  /// ملفّا الفرموير لا يُخدمان (الأقدم الذي بُني عليه القارئ يخدمهما؛ هنا 404 = قارئٌ يعمل كما كان)
  bool serveFlags = false;
  int authTimes = 0;
  final sigs = <String>[];

  String get host => '127.0.0.1:${server.port}';
  String get _hash => crypto.md5.convert(utf8.encode('$user$pass')).toString();

  Future<void> start() async {
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((req) async {
      final res = req.response;
      final body = await utf8.decoder.bind(req).join();
      final port = req.connectionInfo!.remotePort;
      String reply = '';
      if (req.method == 'GET' && req.uri.path == '/') {
        reply = '<html><script>var INCLUDE_LOGIN_GDPR_ENCRYPT=1;function PCSubWin(){\$.act(ACT_CGI,"/cgi/getParm");}</script>'
            '<script type="text/javascript"> var authTimes=$authTimes; var forbidTime=0;</script></html>';
      } else if (serveFlags && req.method == 'GET' && req.uri.path == '/js/oid_str.js') {
        reply = 'var INCLUDE_LOGIN_GDPR_ENCRYPT=1;${passwordOnly ? 'var INCLUDE_FORBIDDEN_OLD_PWD=1;' : ''}var INCLUDE_X=0;';
      } else if (serveFlags && req.method == 'GET' && req.uri.path == '/js/tpEncrypt.js') {
        reply = 'RSA.prototype.encrypt=function(plaintText,nn,ee){return rsaEncrypt(plaintText,this.nn||nn,this.ee||ee,512,${pkcs1 ? 1 : 0})};';
      } else if (req.uri.path == '/cgi' && body.contains('/cgi/getParm')) {
        reply = '[cgi]0\nvar ee="${rsa.eHex}";\nvar nn="${rsa.nHex}";\nvar seq="$seq";\n\$.ret=0;\n[error]0';
      } else if (req.uri.path == '/cgi_gdpr') {
        final m = RegExp(r'^sign=([0-9a-fA-F]+)\r\ndata=([^\r\n]+)\r\n$').firstMatch(body);
        if (m == null) {
          res.statusCode = 500;
        } else {
          final sig = (pkcs1 ? rsa.decryptPkcs1(m.group(1)!) : rsa.decryptNoPad(m.group(1)!)) ?? '';
          sigs.add(sig);
          final data = m.group(2)!;
          final sp = sig.contains('=') ? Uri.splitQueryString(sig) : const <String, String>{};
          if (sp.containsKey('key')) {
            // دخول
            logins++;
            final k = sp['key']!, v = sp['iv']!;
            final plain = AgileCrypto.aesDecrypt(data, k, v);
            final ok = sp['h'] == _hash && sp['s'] == '${seq + data.length}' && plain.contains('[/cgi/login#') && plain.contains('username=$user\r\npassword=$pass\r\n');
            if (ok) {
              authTimes = 0;
              key = k;
              iv = v;
              session = 'S${Random().nextInt(1 << 30)}';
              sessionPort = port;
              ports.add(port);
              res.headers.add(HttpHeaders.setCookieHeader, 'JSESSIONID=$session; Path=/; HttpOnly');
              reply = AgileCrypto.aesEncrypt('[cgi]0\n\$.ret=0;\n[error]0', k, v);
            } else {
              wrong++;
              authTimes++;
              if (silentWrong) {
                // كالجهاز: لا ردّ — يُقطع الاتّصال
                final sock = await res.detachSocket(writeHeaders: false);
                sock.destroy();
                return;
              }
              reply = AgileCrypto.aesEncrypt('[cgi]0\n\$.ret=71233;\n[error]71233', k, v);
            }
          } else {
            final cookie = RegExp(r'JSESSIONID=([^;]+)').firstMatch(req.headers.value(HttpHeaders.cookieHeader) ?? '')?.group(1);
            ports.add(port);
            if (session == null || cookie != session || port != sessionPort || sp['h'] != _hash || sp['s'] != '${seq + data.length}') {
              // كالجهاز: الجلسة مربوطةٌ بالاتّصال ⇒ 500 ومسح الكوكي
              rejectedConn++;
              session = null;
              res.statusCode = 500;
              res.headers.add(HttpHeaders.setCookieHeader, 'JSESSIONID=deleted; Expires=Thu, 01 Jan 1970 00:00:01 GMT; Path=/');
              reply = '<html><head><title>500 Internal Server Error</title></head></html>';
            } else {
              final plain = AgileCrypto.aesDecrypt(data, key!, iv!);
              if (plain.contains('/cgi/logout')) {
                logouts++;
                session = null;
                reply = AgileCrypto.aesEncrypt('[cgi]0\n\$.ret=0;\n[error]0', key!, iv!);
              } else {
                reads++;
                reply = AgileCrypto.aesEncrypt(
                    '[0,0,0,0,0,0]0\nmodelName=Archer C50\nhardwareVersion=Archer C50 v4 00000002\nsoftwareVersion=0.9.1 Build 190125\nupTime=2961394\n'
                    '[1,1,1,0,0,0]1\nenable=1\nconnectionStatus=Connected\nuptime=286037\nexternalIPAddress=100.66.1.221\n'
                    '[1,1,2,0,0,0]1\nenable=0\nconnectionStatus=Disconnected\nuptime=0\nexternalIPAddress=0.0.0.0\n'
                    '[1,1,1,0,0,0]2\nenable=1\nconnectionStatus=Connected\nuptime=0\nexternalIPAddress=169.254.1.2\naddressingType=Static\n'
                    '[1,0,0,0,0,0]3\nIPAddress=192.168.0.10\nMACAddress=AA:BB:CC:00:01:01\nhostName=Phone-A\nleaseTimeRemaining=600\n'
                    '[2,0,0,0,0,0]3\nIPAddress=192.168.0.11\nMACAddress=AA:BB:CC:00:01:02\nhostName=Laptop-B\nleaseTimeRemaining=600\n'
                    '[3,0,0,0,0,0]3\nIPAddress=192.168.0.12\nMACAddress=AA:BB:CC:00:01:03\nhostName=Wired-C\nleaseTimeRemaining=600\n'
                    '[1,1,1,0,0,0]4\nassociatedDeviceMACAddress=AA:BB:CC:00:01:01\n'
                    '[1,1,2,0,0,0]4\nassociatedDeviceMACAddress=AA:BB:CC:00:01:02\n'
                    '[error]0',
                    key!,
                    iv!);
              }
            }
          }
        }
      } else {
        res.statusCode = 404;
      }
      final bytes = utf8.encode(reply);
      res.headers.contentLength = bytes.length;
      res.add(bytes);
      await res.close();
    });
  }

  Future<void> stop() => server.close(force: true);
}

void main() {
  late _Rsa rsa;
  setUpAll(() => rsa = _Rsa());

  test('RSA بلا حشو كصفحة الجهاز: قطعٌ ٦٤ حرفاً، كلّ قطعةٍ هكسٌ بطول المفتاح، والفكّ يعيد النصّ', () {
    final text = 'key=1794444076123456&iv=1794444076654321&h=${'a' * 32}&s=761012140';
    final hex = TplinkCgiService.rsaNoPad(text, rsa.nHex, rsa.eHex);
    expect(hex.length, 2 * 128, reason: 'قطعتان (٩٠ حرفاً) × ١٢٨ هكس');
    expect(rsa.decryptNoPad(hex), text);
  });

  test('جرّة الكوكي: Set-Cookie منتهٍ (1970) يمسح الجلسة، وغيره يضعها ويستبدل القديم', () {
    expect(TplinkCgiService.mergeCookies('', ['JSESSIONID=abc; Path=/; HttpOnly']), 'JSESSIONID=abc');
    expect(TplinkCgiService.mergeCookies('JSESSIONID=abc', ['JSESSIONID=deleted; Expires=Thu, 01 Jan 1970 00:00:01 GMT; Path=/']), '');
    expect(TplinkCgiService.mergeCookies('JSESSIONID=abc; x=1', ['JSESSIONID=new']), 'JSESSIONID=new; x=1');
  });

  test('القراءة: PPP المتّصل يُفضَّل على اتّصال IP المحلّيّ، والمتّصلون من الوايرلس مُثرَون بـDHCP، والطراز بلا ذيله', () {
    final o = CgiParse.objects('[0,0,0,0,0,0]0\nmodelName=Archer C50\nhardwareVersion=Archer C50 v4 00000002\nupTime=5\n'
        '[1,1,1,0,0,0]1\nconnectionStatus=Connected\nuptime=99\n[1,0,0,0,0,0]3\nIPAddress=1.2.3.4\nMACAddress=aa:bb:cc:00:00:01\nhostName=X\n'
        '[1,1,1,0,0,0]4\nassociatedDeviceMACAddress=AA:BB:CC:00:00:01\n[error]0');
    final s = CgiParse.status(o, baseUrl: 'http://h')!;
    expect([s.vendor, s.model, s.wanOnlineSeconds, s.wanType, s.peerCount, s.dhcpCount, s.uptimeSeconds], ['tpcgi', 'Archer C50 v4', 99, 'PPPoE', 1, 1, 5]);
    expect(s.clients.single.name, 'X');
    expect(CgiParse.errorCode('[cgi]0\n[error]71233'), 71233);
    expect(CgiParse.vars('var nn="AB";\nvar seq="12";'), {'nn': 'AB', 'seq': '12'});
  });

  group('الراوتر الوهميّ (الجلسة مربوطةٌ بالاتّصال)', () {
    late _FakeC50 d;
    setUp(() async {
      TplinkCgiService.reset();
      d = _FakeC50(rsa);
      await d.start();
    });
    tearDown(() => d.stop());

    test('قراءةٌ كاملة على اتّصالٍ واحد: الدخول ثمّ القراءة ثمّ الخروج — والجهاز لا يردّ أيّاً بـ500', () async {
      expect(await TplinkCgiService.detect(d.host), isTrue);
      final u = await TplinkCgiService.readOnce(d.host, 'admin', 'admin');
      expect([u?.vendor, u?.model, u?.peerCount, u?.dhcpCount, u?.wanOnlineSeconds, u?.wanType], ['tpcgi', 'Archer C50 v4', 2, 3, 286037, 'PPPoE']);
      expect(u!.clients.map((c) => c.name).toList(), ['Phone-A', 'Laptop-B']);
      expect([d.logins, d.reads, d.logouts, d.rejectedConn], [1, 1, 1, 0]);
      expect(d.ports.length, 1, reason: 'كلّ طلبات الجلسة على اتّصالٍ واحد — اتّصالٌ جديدٌ لكلّ طلب ⇒ 500');
      expect(d.session, isNull, reason: 'الخروج دائماً');
    });

    test('كلمة سرٍّ غلط ⇒ رفضٌ يُحفظ (لا يُعاد)، و«نسيان» يعيده مرّة', () async {
      expect(await TplinkCgiService.readOnce(d.host, 'admin', 'wrong'), isNull);
      expect(TplinkCgiService.lastIssue(d.host)?.issue, CgiIssue.rejected);
      expect(await TplinkCgiService.readOnce(d.host, 'admin', 'wrong'), isNull);
      expect(d.wrong, 1, reason: 'عشرٌ غلط تقفل الصفحة ساعتين');
      TplinkCgiService.forget(d.host);
      expect(await TplinkCgiService.readOnce(d.host, 'admin', 'wrong'), isNull);
      expect(d.wrong, 2);
    });

    test('لا يجاوب ⇒ «غير واصل»', () async {
      final host = d.host;
      await d.stop();
      expect(await TplinkCgiService.readOnce(host, 'admin', 'admin'), isNull);
      expect(TplinkCgiService.lastIssue(host)?.issue, CgiIssue.unreachable);
    });
  });

  // ٢٥ ديسمبر — ٣٨ راوتراً من هذه العائلة عند ١١ وكيلاً (أغلبها Archer C20): ٢٥ منها بكلمة المرور وحدها، ونصفها بتوقيع PKCS#1. قيمٌ وهميّة.
  test('RSA بحشوة PKCS#1 كصفحة الجهاز الأحدث: قطعٌ ٥٣ حرفاً، كلٌّ هكسٌ بطول المفتاح، والفكّ يعيد النصّ — وبلا حشوٍ لا يُفكّ', () {
    final text = 'key=1794444076123456&iv=1794444076654321&h=${'a' * 32}&s=761012140';
    final hex = TplinkCgiService.rsaPkcs1(text, rsa.nHex, rsa.eHex);
    expect(hex.length, 2 * 128, reason: 'قطعتان (٥٣ + ٣٧) × ١٢٨ هكس');
    expect(rsa.decryptPkcs1(hex), text);
    expect(TplinkCgiService.rsaPkcs1(text, rsa.nHex, rsa.eHex), isNot(hex), reason: 'الحشو عشوائيّ');
    expect(rsa.decryptPkcs1(TplinkCgiService.rsaNoPad(text, rsa.nHex, rsa.eHex)), isNull);
    final one = TplinkCgiService.rsaPkcs1('h=${'b' * 32}&s=761012140', rsa.nHex, rsa.eHex);
    expect(one.length, 128, reason: 'توقيع القراءة قطعةٌ واحدة');
  });

  test('علامات الفرموير من ملفَّيه العامَّين', () {
    const oid = 'var INCLUDE_LOGIN_GDPR_ENCRYPT=1;var INCLUDE_FORBIDDEN_OLD_PWD=1;';
    const encNew = 'RSA.prototype.encrypt=function(plaintText,nn,ee){return rsaEncrypt(plaintText,this.nn||nn,this.ee||ee,512,1)};';
    const encOld = 'RSA.prototype.encrypt=function(plaintText,nn,ee){return rsaEncrypt(plaintText,this.nn||nn,this.ee||ee,512,0)};';
    final a = CgiFirmware.parse(oidJs: oid, encryptJs: encNew);
    expect([a.passwordOnly, a.rsaPkcs1], [true, true]);
    final b = CgiFirmware.parse(oidJs: 'var INCLUDE_LOGIN_GDPR_ENCRYPT=1;var INCLUDE_FORBIDDEN_OLD_PWD=10;', encryptJs: encOld);
    expect([b.passwordOnly, b.rsaPkcs1], [false, false]);
    final c = CgiFirmware.parse();
    expect([c.passwordOnly, c.rsaPkcs1], [false, false], reason: 'ملفٌّ لم يصل ⇒ كالأقدم');
    expect(TplinkCgiService.authTimesOf('<script> var authTimes=3; var forbidTime=0;</script>'), 3);
    expect(TplinkCgiService.authTimesOf('<html></html>'), isNull);
  });

  group('فرموير أحدث (كلمة المرور وحدها · توقيع PKCS#1 · رفضٌ بلا ردّ)', () {
    late _FakeC50 d;
    setUp(() async {
      TplinkCgiService.reset();
      d = _FakeC50(rsa)
        ..serveFlags = true
        ..pass = 'router-pass';
      await d.start();
    });
    tearDown(() => d.stop());

    test('كلمة المرور وحدها: اليوزر ثابت admin مهما كان يوزر المرشَّح (فارغاً من قائمة «باسورد فقط» أو يوزر الوكيل)', () async {
      d.passwordOnly = true;
      final u = await TplinkCgiService.readOnce(d.host, '', 'router-pass');
      expect(u?.model, 'Archer C50 v4');
      expect(TplinkCgiService.firmwareOf(d.host)?.passwordOnly, isTrue);
      expect([d.logins, d.wrong, d.reads, d.logouts], [1, 0, 1, 1]);
      expect(Uri.splitQueryString(d.sigs.first)['h'], crypto.md5.convert(utf8.encode('adminrouter-pass')).toString());
      // ويوزرٌ آخر محفوظ عند الوكيل لا يدخل الحساب
      expect(await TplinkCgiService.readOnce(d.host, 'agent-user', 'router-pass'), isNotNull);
      expect(d.wrong, 0);
    });

    test('كلمة المرور وحدها وكلمةٌ رُفضت: لا تُعاد بيوزرٍ آخر (محاولةٌ غلط واحدة على الجهاز)', () async {
      d.passwordOnly = true;
      expect(await TplinkCgiService.readOnce(d.host, '', 'bad'), isNull);
      expect(TplinkCgiService.lastIssue(d.host)?.issue, CgiIssue.rejected);
      expect(await TplinkCgiService.readOnce(d.host, 'agent-user', 'bad'), isNull);
      expect(TplinkCgiService.lastIssue(d.host)?.trace, 'remembered');
      expect(d.wrong, 1);
    });

    test('توقيع PKCS#1: يدخل ويقرأ — والتوقيع بلا حشوٍ (القارئ قبل الإصلاح) لا يفكّه هذا الفرموير', () async {
      d.pkcs1 = true;
      final u = await TplinkCgiService.readOnce(d.host, 'admin', 'router-pass');
      expect(u?.model, 'Archer C50 v4');
      expect(TplinkCgiService.firmwareOf(d.host)?.rsaPkcs1, isTrue);
      expect([d.logins, d.reads, d.logouts, d.rejectedConn], [1, 1, 1, 0]);
      // الملفّان لا يصلان ⇒ يُرسل بلا حشو كما كان ⇒ الجهاز لا يفهم
      TplinkCgiService.reset();
      d.serveFlags = false;
      expect(await TplinkCgiService.readOnce(d.host, 'admin', 'router-pass'), isNull);
      expect(TplinkCgiService.firmwareOf(d.host), isNull, reason: 'قراءةٌ ناقصة لا تُحفظ');
    });

    test('صفحةٌ تسأل يوزراً وكلمة مرور ومرشَّحٌ بلا يوزر ⇒ لا يُرسَل شيء (needsUser) والتالي يُجرَّب', () async {
      expect(await TplinkCgiService.readOnce(d.host, '', 'router-pass'), isNull);
      expect(TplinkCgiService.lastIssue(d.host)?.issue, CgiIssue.needsUser);
      expect([d.logins, d.wrong], [0, 0]);
      expect(await TplinkCgiService.readOnce(d.host, 'admin', 'router-pass'), isNotNull);
    });

    test('كلمة مرورٍ غلط والجهاز يقطع بلا ردّ: عدّاده زاد ⇒ «مرفوض» يُحفظ (فيُجرَّب التالي) لا «تعذّرت القراءة»', () async {
      d
        ..passwordOnly = true
        ..silentWrong = true;
      expect(await TplinkCgiService.detect(d.host), isTrue);
      expect(await TplinkCgiService.readOnce(d.host, '', 'first-wrong'), isNull);
      final why = TplinkCgiService.lastIssue(d.host);
      expect(why?.issue, CgiIssue.rejected);
      expect(why?.trace, 'login no-reply authTimes 0>1');
      // الكلمة التالية من قائمة الوكيل تدخل، والجهاز يصفّر عدّاده
      final u = await TplinkCgiService.readOnce(d.host, '', 'router-pass');
      expect(u, isNotNull);
      expect([d.wrong, d.authTimes], [1, 0]);
      // والمرفوضة لا تُعاد
      expect(await TplinkCgiService.readOnce(d.host, '', 'first-wrong'), isNull);
      expect(d.wrong, 1);
    });

    test('ردٌّ غير مفهوم والعدّاد لم يزد ⇒ «تعذّرت القراءة» كما كان (لا رفض مخترع)', () async {
      d.pkcs1 = true; // الجهاز لا يفكّ توقيعنا إن أرسلناه بلا حشو — نُجبره بإخفاء ملفّ التعمية
      d.serveFlags = false;
      expect(await TplinkCgiService.detect(d.host), isTrue);
      expect(await TplinkCgiService.readOnce(d.host, 'admin', 'router-pass'), isNull);
      expect(TplinkCgiService.lastIssue(d.host)?.issue, CgiIssue.readFailed);
    });
  });
}
