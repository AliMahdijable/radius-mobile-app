// «التطبيق من يفقد النت ما يعيد محاولة الاتصال» (المالك ١٦ ديسمبر، فيديو «تعذّر التشغيل»): الطلب لم يغادر الهاتف
// (لا أثر له بالخادم)، والتطبيق انتظر ٢٠ ثانية ثمّ استسلم والنتّ عاد بعد أربع. هنا: ما لم يغادر الهاتف يُعاد وحده أيّاً كان
// نوعه، وما ربّما وصل لا يُعاد أبداً ويصل المستدعي حكمُه هو، والسياسة مطفأة تحت الاختبار ما لم تُشعل.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/net_retry.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/core/net/network_watch.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// خادمٌ وهميّ يجيب كلّ محاولةٍ بما في [plan] بالترتيب (الأخير يتكرّر): استثناءٌ يُرمى، أو ردٌّ (حالة + جسم).
class _Server implements HttpClientAdapter {
  _Server(this.plan);
  final List<Object> plan;
  final List<RequestOptions> seen = [];
  final List<String?> bodies = [];
  final List<Duration?> connectTimeouts = [];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    seen.add(o);
    connectTimeouts.add(o.connectTimeout);
    String? body;
    if (s != null) {
      final bytes = <int>[];
      await for (final chunk in s) {
        bytes.addAll(chunk);
      }
      body = utf8.decode(bytes);
    }
    bodies.add(body);
    final step = plan[seen.length - 1 < plan.length ? seen.length - 1 : plan.length - 1];
    if (step is DioException Function(RequestOptions)) throw step(o);
    final (code, json) = step as (int, Map<String, dynamic>);
    return ResponseBody.fromString(jsonEncode(json), code, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

DioException _connTimeout(RequestOptions o) =>
    DioException.connectionTimeout(requestOptions: o, timeout: const Duration(seconds: 8));
DioException _noRoute(RequestOptions o) => DioException.connectionError(
    requestOptions: o,
    reason: 'Network is unreachable',
    error: const SocketException('Network is unreachable', osError: OSError('Network is unreachable', 101)));
DioException _closedAfterSend(RequestOptions o) => DioException.connectionError(
    requestOptions: o,
    reason: 'Connection closed before full header was received',
    error: const HttpException('Connection closed before full header was received'));
DioException _recvTimeout(RequestOptions o) =>
    DioException.receiveTimeout(requestOptions: o, timeout: const Duration(seconds: 30));

const _ok = (200, {'success': true, 'data': {'enabled': true}});

/// سياسةٌ فوريّة للاختبار: لا انتظار، ومهلٌ صغيرة، وسقفٌ واسع — العدد يحكم.
NetRetryPolicy _instant({int maxRetries = 4, List<Duration> backoff = const [Duration.zero]}) => NetRetryPolicy(
      enabled: true,
      writeBudget: const Duration(minutes: 1),
      readBudget: const Duration(minutes: 1),
      connectTimeouts: const [Duration(seconds: 2), Duration(seconds: 3)],
      backoff: backoff,
      quickRetry: Duration.zero,
      minConnect: const Duration(milliseconds: 1),
      maxRetries: maxRetries,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ما لم يغادر الهاتف — التصنيف', () {
    final o = RequestOptions(path: '/x', method: 'POST');
    test('مهلة الاتّصال، وخطأ مقبسٍ عند فتح الاتّصال ⇒ لم يُرسل', () {
      expect(NetRetry.neverSent(_connTimeout(o)), isTrue);
      expect(NetRetry.neverSent(_noRoute(o)), isTrue);
    });
    test('انقطاعٌ بعد الإرسال، ومهلة الإرسال/الردّ، وما لا نعرفه ⇒ ربّما وصل', () {
      expect(NetRetry.neverSent(_closedAfterSend(o)), isFalse);
      expect(NetRetry.neverSent(_recvTimeout(o)), isFalse);
      expect(NetRetry.neverSent(DioException.sendTimeout(requestOptions: o, timeout: const Duration(seconds: 30))), isFalse);
      expect(
          NetRetry.neverSent(DioException(requestOptions: o, type: DioExceptionType.unknown, error: const SocketException('reset'))),
          isFalse);
      // connectionError بلا سببٍ مقبسيّ (لا يرميه المحوّل الحقيقيّ) ⇒ لا نجزم
      expect(NetRetry.neverSent(DioException(requestOptions: o, type: DioExceptionType.connectionError)), isFalse);
    });
    test('أيّ ردٍّ من الخادم ليس «لم يُرسل»', () {
      final r = Response<dynamic>(requestOptions: o, statusCode: 503, data: const {'success': false});
      expect(NetRetry.neverSent(DioException(requestOptions: o, type: DioExceptionType.connectionTimeout, response: r)), isFalse);
      expect(NetRetry.neverSent(DioException.badResponse(statusCode: 503, requestOptions: o, response: r)), isFalse);
    });
  });

  group('السياسة', () {
    test('الإنتاج مشتعلة وتحت الاختبار مطفأة ما لم تُشعل؛ المحاولة الأولى ٨ث لا ٢٠', () {
      expect(NetRetry.policyFor(underTest: false).enabled, isTrue);
      expect(NetRetry.policyFor(underTest: true).enabled, isFalse);
      NetRetry.debugPolicy = null;
      expect(NetRetry.policy.enabled, isFalse, reason: 'flutter test ⇒ الاختبارات القديمة كما كانت');
      expect(NetRetry.firstConnectTimeout, const Duration(seconds: 8));
      expect(ApiClient.dio.options.connectTimeout, const Duration(seconds: 8));
    });

    test('مهلةٌ بعد مهلة (طريقٌ ميّت): إعاداتٌ بمهلٍ تكبر ولا تتجاوز ٤٥ث للكتابة', () {
      const p = NetRetryPolicy.production;
      var elapsed = NetRetry.firstConnectTimeout; // الأولى استنفدت مهلتها
      final connects = <int>[];
      for (var k = 0;; k++) {
        final s = p.next(k, elapsed, lastFast: false, budget: p.writeBudget);
        if (s == null) break;
        connects.add(s.connect.inMilliseconds);
        elapsed += s.wait + s.connect;
      }
      expect(connects.take(3), [8000, 8000, 10000]);
      expect(elapsed, lessThanOrEqualTo(const Duration(seconds: 45)));
      expect(connects.length, greaterThanOrEqualTo(3));
    });

    test('لا شبكة أصلاً (فشلٌ فوريّ): انتظارٌ يكبر حتى ٥ث، والكلّ داخل السقف', () {
      const p = NetRetryPolicy.production;
      var elapsed = Duration.zero;
      final waits = <int>[];
      for (var k = 0;; k++) {
        final s = p.next(k, elapsed, lastFast: true, budget: p.writeBudget);
        if (s == null) break;
        waits.add(s.wait.inMilliseconds);
        elapsed += s.wait; // المحاولة نفسها تفشل فوراً
      }
      expect(waits.take(6), [500, 1000, 2000, 3000, 4000, 5000]);
      expect(waits.skip(6), everyElement(5000));
      expect(elapsed, lessThan(const Duration(seconds: 45)));
      expect(waits.length, greaterThanOrEqualTo(8), reason: 'تبقى تحاول قرابة الأربعين ثانية');
    });

    test('القراءة سقفها ٢٠ث، والكتابة ٤٥ث', () {
      const p = NetRetryPolicy.production;
      expect(p.budgetFor('GET'), const Duration(seconds: 20));
      expect(p.budgetFor('post'), const Duration(seconds: 45));
      expect(p.next(0, const Duration(seconds: 19), lastFast: false, budget: p.readBudget), isNull);
    });
  });

  group('العميل الحقيقيّ (ApiClient.dio) بخادمٍ وهميّ', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({'auth.token': 'tok-1', 'auth.admin_id': '2'});
      ApiClient.debugResetSessionEnd();
    });
    tearDown(() {
      NetRetry.debugPolicy = null;
      NetRetry.clearOutage();
    });

    test('حالة الفيديو: «تشغيل» لم يغادر الهاتف ⇒ يُعاد وحده بالجسم والتوكن نفسيهما وينجح', () async {
      NetRetry.debugPolicy = _instant();
      ApiClient.debugResetNet();
      final resets0 = ApiClient.debugResetCalls;
      final s = _Server([_connTimeout, _ok]);
      ApiClient.dio.httpClientAdapter = s;
      final r = await SubscribersApi.toggleResult('1520', enable: true);
      expect(r.ok, isTrue);
      expect(ApiClient.debugResetCalls, resets0 + 1, reason: 'مقابس جديدة قبل الإعادة');
      expect(s.seen, hasLength(2));
      expect(s.bodies[0], s.bodies[1]);
      expect(jsonDecode(s.bodies[1]!), {'enabled': true});
      expect(s.seen[1].headers['Authorization'], 'Bearer tok-1');
      expect(s.seen[1].extra[NetRetryInterceptor.triesKey], 1);
      expect(s.connectTimeouts[1], const Duration(seconds: 2), reason: 'مهلة الإعادة من السياسة لا ٢٠ث');
    });

    test('إعادةٌ وصلت ولم يأتِ ردّها ⇒ لا إعادة بعدها، والمستدعي يرى «ربّما وصل» لا «لم يُرسل»', () async {
      NetRetry.debugPolicy = _instant();
      final s = _Server([_connTimeout, _recvTimeout, _ok]);
      ApiClient.dio.httpClientAdapter = s;
      Object? caught;
      try {
        await ApiClient.dio.post<dynamic>('/api/v2/subscribers/1520/toggle-enabled', data: {'enabled': true});
      } catch (e) {
        caught = e;
      }
      expect(s.seen, hasLength(2), reason: 'المحاولة الثالثة كانت ستكرّر ما ربّما نُفّذ');
      expect(caught, isA<DioException>().having((e) => e.type, 'type', DioExceptionType.receiveTimeout));
      // وأداة التشغيل لا تقول «لا يوجد اتصال — لم يُنفَّذ شيء» عن طلبٍ ربّما نُفّذ
      final s2 = _Server([_connTimeout, _recvTimeout]);
      ApiClient.dio.httpClientAdapter = s2;
      final r = await SubscribersApi.toggleResult('1520', enable: true);
      expect(r.ok, isFalse);
      expect(r.code, isNot('NOT_SENT'));
      expect(r.message, isNot(NetRetry.notSentText));
    });

    test('انقطاعٌ بعد الإرسال (مقبسٌ قديم) لا يُعاد للكتابة', () async {
      NetRetry.debugPolicy = _instant();
      final s = _Server([_closedAfterSend, _ok]);
      ApiClient.dio.httpClientAdapter = s;
      final r = await SubscribersApi.toggleResult('1520', enable: true);
      expect(r.ok, isFalse);
      expect(s.seen, hasLength(1));
    });

    test('النتّ مقطوعٌ أطول من السقف ⇒ كلّ الإعادات ثمّ «لا يوجد اتصال — لم يُنفَّذ شيء»', () async {
      NetRetry.debugPolicy = _instant(maxRetries: 3);
      final s = _Server([_noRoute]);
      ApiClient.dio.httpClientAdapter = s;
      final r = await SubscribersApi.toggleResult('1520', enable: true);
      expect(s.seen, hasLength(4), reason: 'الأولى + ٣ إعادات');
      expect(r.ok, isFalse);
      expect(r.code, 'NOT_SENT');
      expect(r.message, NetRetry.notSentText);
    });

    test('ردّ الخادم بعد إعادة (٥٠٣) يُقرأ ولا يُعاد عليه', () async {
      NetRetry.debugPolicy = _instant();
      final s = _Server([
        _noRoute,
        (503, {'success': false, 'code': 'SAS_UNREACHABLE', 'message': 'ساس الشركة لم يُجب'}),
        _ok,
      ]);
      ApiClient.dio.httpClientAdapter = s;
      final r = await SubscribersApi.toggleResult('1520', enable: true);
      expect(s.seen, hasLength(2));
      expect(r.ok, isFalse);
      expect(r.message, 'ساس الشركة لم يُجب');
    });

    test('السياسة مطفأة ⇒ كما كان حرفاً: الكتابة لا تُعاد، والقراءة مرّةً واحدة', () async {
      NetRetry.debugPolicy = NetRetryPolicy.off;
      final w = _Server([_noRoute, _ok]);
      ApiClient.dio.httpClientAdapter = w;
      final r = await SubscribersApi.toggleResult('1520', enable: true);
      expect(w.seen, hasLength(1));
      expect(r.ok, isFalse);
      final g = _Server([_noRoute, _noRoute, _ok]);
      ApiClient.dio.httpClientAdapter = g;
      Object? caught;
      try {
        await ApiClient.dio.get<dynamic>('/api/v2/whatever');
      } catch (e) {
        caught = e;
      }
      expect(g.seen, hasLength(2), reason: 'إعادة القراءة القديمة الواحدة');
      expect(caught, isA<DioException>());
    });

    test('القراءة: حلقة الإعادة وحدها — لا تتراكب فوقها إعادة القراءة القديمة', () async {
      NetRetry.debugPolicy = _instant(maxRetries: 2);
      final g = _Server([_noRoute]);
      ApiClient.dio.httpClientAdapter = g;
      await expectLater(ApiClient.dio.get<dynamic>('/api/v2/whatever'), throwsA(isA<DioException>()));
      expect(g.seen, hasLength(3), reason: 'الأولى + إعادتان، لا ٦');
      final ok = _Server([_connTimeout, (200, {'success': true})]);
      ApiClient.dio.httpClientAdapter = ok;
      final res = await ApiClient.dio.get<dynamic>('/api/v2/whatever');
      expect(res.statusCode, 200);
      expect(ok.seen, hasLength(2));
    });

    test('جسمُ نموذج ملفّات لا يُعاد إرساله ⇒ لا إعادة', () async {
      NetRetry.debugPolicy = _instant();
      final s = _Server([_noRoute, _ok]);
      ApiClient.dio.httpClientAdapter = s;
      await expectLater(
        ApiClient.dio.post<dynamic>('/api/upload', data: FormData.fromMap({'a': '1'})),
        throwsA(isA<DioException>().having((e) => e.type, 'type', DioExceptionType.connectionError)),
      );
      expect(s.seen, hasLength(1));
    });

    test('فشلٌ فوريّ (لا شبكة) ⇒ تنتظر قبل الإعادة — لا دوّامة طلبات', () async {
      NetRetry.debugPolicy = _instant(backoff: const [Duration(milliseconds: 400)]);
      final s = _Server([_noRoute, _ok]);
      ApiClient.dio.httpClientAdapter = s;
      final sw = Stopwatch()..start();
      final r = await SubscribersApi.toggleResult('1520', enable: true);
      expect(r.ok, isTrue);
      expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(350));
      expect(s.seen, hasLength(2));
    });

    test('انقطاعٌ طويل: الطلب الذي بعده يحاول قليلاً، وأوّل ردٍّ أو تبدّل شبكةٍ يعيد الإعادة الكاملة', () async {
      NetRetry.debugPolicy = const NetRetryPolicy(
        enabled: true,
        writeBudget: Duration(minutes: 1),
        readBudget: Duration(minutes: 1),
        connectTimeouts: [Duration(seconds: 2)],
        backoff: [Duration.zero],
        quickRetry: Duration.zero,
        minConnect: Duration(milliseconds: 1),
        maxRetries: 4,
        outageRetries: 1,
        outageBudget: Duration(minutes: 1),
      );
      NetRetry.clearOutage();
      final down = _Server([_noRoute]);
      ApiClient.dio.httpClientAdapter = down;
      await SubscribersApi.toggleResult('1', enable: true);
      expect(down.seen, hasLength(5), reason: 'الأوّل: الإعادة الكاملة');
      expect(NetRetry.inOutage, isTrue);
      final down2 = _Server([_noRoute]);
      ApiClient.dio.httpClientAdapter = down2;
      await SubscribersApi.toggleResult('2', enable: true);
      expect(down2.seen, hasLength(2), reason: 'الثاني أثناء الانقطاع: إعادةٌ واحدة لا أربع');
      // ردٌّ من الخادم (ولو رفضاً) ⇒ الطريق يعمل ⇒ لا انقطاع
      ApiClient.dio.httpClientAdapter = _Server([(409, {'success': false, 'message': 'x'})]);
      await SubscribersApi.toggleResult('3', enable: true);
      expect(NetRetry.inOutage, isFalse);
      // وتبدّل الشبكة يزيله كذلك
      NetRetry.noteOutage();
      ApiClient.onNetworkChanged();
      expect(NetRetry.inOutage, isFalse);
      final back = _Server([_noRoute]);
      ApiClient.dio.httpClientAdapter = back;
      await SubscribersApi.toggleResult('4', enable: true);
      expect(back.seen, hasLength(5), reason: 'بعد زوال الانقطاع: الكاملة من جديد');
    });

    test('عودة الشبكة توقظ الإعادة فوراً لا بعد انتظارها', () async {
      NetRetry.debugPolicy = _instant(backoff: const [Duration(seconds: 30)]);
      final s = _Server([_noRoute, _ok]);
      ApiClient.dio.httpClientAdapter = s;
      final w = NetworkWatch.instance;
      w.debugReset();
      w.observe('rmnet0|10.0.0.5');
      final sw = Stopwatch()..start();
      final f = SubscribersApi.toggleResult('1520', enable: true);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      w.observe('rmnet0|10.0.0.9'); // عنوانٌ جديد = الشبكة رجعت
      final r = await f.timeout(const Duration(seconds: 5));
      expect(r.ok, isTrue);
      expect(sw.elapsed, lessThan(const Duration(seconds: 5)), reason: 'لم ينتظر الثلاثين');
      expect(s.seen, hasLength(2));
      w.debugReset();
    });
  });

  group('المحوّل الحقيقيّ (مقابس محلّيّة، بلا خادمٍ وهميّ)', () {
    // الربط الاختباريّ يستبدل HttpClient بوهميٍّ يردّ 400 لكلّ طلب (flutter_test: setupHttpOverrides) — هنا الحقيقيّ.
    Future<T> real<T>(Future<T> Function() body) => HttpOverrides.runWithHttpOverrides(body, _RealHttp());

    Future<int> freePort() async {
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      return port;
    }

    Dio client(int port) {
      final d = Dio(BaseOptions(
        baseUrl: 'http://127.0.0.1:$port',
        connectTimeout: const Duration(seconds: 2),
        receiveTimeout: const Duration(seconds: 3),
        validateStatus: (s) => s != null && s < 500,
      ));
      d.interceptors.add(NetRetryInterceptor(d));
      return d;
    }

    tearDown(() {
      NetRetry.debugPolicy = null;
      NetRetry.clearOutage();
    });

    test('«رُفض الاتّصال» = لم يُرسل، والكتابة تنجح وحدها حين يبدأ الخادم بالاستماع', () => real(() async {
          NetRetry.debugPolicy = const NetRetryPolicy(
            enabled: true,
            writeBudget: Duration(seconds: 10),
            readBudget: Duration(seconds: 10),
            connectTimeouts: [Duration(seconds: 2)],
            backoff: [Duration(milliseconds: 250)],
            quickRetry: Duration.zero,
            minConnect: Duration(milliseconds: 100),
            maxRetries: 20,
          );
          final port = await freePort();
          final d = client(port);
          // تصنيف المحوّل الحقيقيّ نفسه
          NetRetry.debugPolicy = NetRetryPolicy.off;
          try {
            await d.post<dynamic>('/api/x', data: {'a': 1});
            fail('لا خادم');
          } on DioException catch (e) {
            expect(e.type, DioExceptionType.connectionError);
            expect(e.error, isA<SocketException>());
            expect(NetRetry.neverSent(e), isTrue);
          }
          NetRetry.debugPolicy = const NetRetryPolicy(
            enabled: true,
            writeBudget: Duration(seconds: 10),
            readBudget: Duration(seconds: 10),
            connectTimeouts: [Duration(seconds: 2)],
            backoff: [Duration(milliseconds: 250)],
            quickRetry: Duration.zero,
            minConnect: Duration(milliseconds: 100),
            maxRetries: 20,
          );
          HttpServer? server;
          final bodies = <String>[];
          final up = Timer(const Duration(milliseconds: 700), () async {
            server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
            server!.listen((r) async {
              bodies.add(await utf8.decoder.bind(r).join());
              r.response
                ..statusCode = 200
                ..headers.contentType = ContentType.json
                ..write('{"success":true}');
              await r.response.close();
            });
          });
          final res = await d.post<dynamic>('/api/x', data: {'a': 1});
          up.cancel();
          expect(res.statusCode, 200);
          expect(bodies, ['{"a":1}'], reason: 'وصل مرّةً واحدة');
          expect(res.requestOptions.extra[NetRetryInterceptor.triesKey], greaterThanOrEqualTo(1));
          await server?.close(force: true);
          d.close(force: true);
        }));

    test('انقطاعٌ بعد الإرسال (الخادم قرأ الطلب وأغلق بلا ردّ) ⇒ ليس «لم يُرسل» ولا يُعاد للكتابة', () => real(() async {
          NetRetry.debugPolicy = NetRetryPolicy.production;
          final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
          var connections = 0;
          srv.listen((sock) {
            connections++;
            sock.listen((_) => sock.destroy(), onError: (_) {});
          });
          final d = client(srv.port);
          try {
            await d.post<dynamic>('/api/pay', data: {'amount': 5000});
            fail('أغلق بلا ردّ');
          } on DioException catch (e) {
            expect(NetRetry.neverSent(e), isFalse, reason: 'ربّما نُفّذ — لا يُقال «لم يُرسل»');
          }
          await Future<void>.delayed(const Duration(milliseconds: 300));
          expect(connections, 1, reason: 'لا إعادة لكتابةٍ ربّما وصلت');
          await srv.close();
          d.close(force: true);
        }));
  });

  group('مقابس جديدة', () {
    setUp(ApiClient.debugResetNet);

    test('محوّلٌ بناه العميل يُستبدل، ومحوّل الاختبار لا يُمسّ، ومرّةً كلّ ثانيتين', () {
      final fake = _Server([_ok]);
      ApiClient.dio.httpClientAdapter = fake;
      final pipe = ApiClient.pipe;
      expect(ApiClient.debugOwnsAdapter(pipe), isTrue);
      final before = pipe.httpClientAdapter;
      ApiClient.resetConnections();
      expect(identical(ApiClient.dio.httpClientAdapter, fake), isTrue);
      final after = pipe.httpClientAdapter;
      expect(identical(after, before), isFalse);
      expect(ApiClient.debugOwnsAdapter(pipe), isTrue);
      ApiClient.resetConnections(); // خلال ثانيتين ⇒ لا تبديل
      expect(identical(pipe.httpClientAdapter, after), isTrue);
    });
  });

  group('مراقب الشبكة', () {
    tearDown(() => NetworkWatch.instance.debugReset());

    test('بصمة واجهات هذا الجهاز ثابتةٌ بين قراءتين (الترتيب لا يصنع تبدّلاً)', () async {
      final a = NetworkWatch.signatureOf(await NetworkInterface.list(includeLoopback: false, includeLinkLocal: false));
      final b = NetworkWatch.signatureOf(await NetworkInterface.list(includeLoopback: false, includeLinkLocal: false));
      expect(a, b);
    });

    test('الأولى بلا حكم، والمختلفة تبدّلٌ يوقظ المنتظرين ويستدعي التجديد', () async {
      final w = NetworkWatch.instance..debugReset();
      var resets = 0;
      w.debugArm(onChange: () => resets++);
      final c0 = w.changes.value;
      w.observe('a|1,b|2');
      expect(w.changes.value, c0);
      w.observe('a|1,b|2');
      expect(w.changes.value, c0);
      final waiting = NetworkWatch.waitForChange(const Duration(seconds: 30));
      w.observe('a|1,b|3');
      await waiting.timeout(const Duration(seconds: 1));
      expect(w.changes.value, c0 + 1);
      expect(resets, 1);
    });

    test('بلا تبدّل: الانتظار يكتمل بمهلته', () async {
      final sw = Stopwatch()..start();
      await NetworkWatch.waitForChange(const Duration(milliseconds: 120));
      expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(100));
      await NetworkWatch.waitForChange(Duration.zero);
    });
  });
}

class _RealHttp extends HttpOverrides {}
