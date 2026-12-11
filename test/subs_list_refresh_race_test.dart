// ١١ ديسمبر ٢٠٢٦ (المالك: «من يخفي ع نطاق المشتركين يتاخر يلا يحدث الداش بورد يبقى بس يحمل»): ذاكرة قائمة المشتركين
// (_SubsListCache) كانت تُعيد لـ`refreshAll` الجلبَ الجاري الذي بدأ **قبل** التغيير (حفظ «نطاق العرض»، إخفاءان متتاليان، أو
// المشتركون ثمّ الديون) فتحفظ قائمة ما قبل التغيير ٤٥ ثانية والرئيسيّة لا تتحدّث. الآن: الإسقاط يزيد جيلاً — جلبٌ أقدم لا يُنضمّ
// إليه ولا تُكتب نتيجته، والمتزامنون بعد الإسقاط يتشاركون الجلب الجديد.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/big_subscribers_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';

import 'visual_perm/visual_perm_harness.dart';

Map<String, Object?> _row(int idx, String user) => {
      'idx': '$idx',
      'username': user,
      'firstname': 'م',
      'lastname': '$idx',
      'profile_name': 'Economy',
      'profile_id': 7,
      'expiration': '2027-01-01 10:00:00',
      'remaining_days': 20,
      'enabled': 1,
    };

final _before = [for (var i = 1; i <= 5; i++) _row(i, 'before$i')]; // قبل الإخفاء
final _after = [for (var i = 1; i <= 3; i++) _row(i, 'after$i')]; // بعده (مديرٌ مخفيّ)

/// خادمٌ يُمسك طلبات القائمة الكاملة حتى يكملها الاختبار بالترتيب الذي يريده؛ وسؤال «الحساب كبير؟» يُجاب فوراً «لا يرقّم».
class _Ctl implements HttpClientAdapter {
  _Ctl(this.inner);
  final HttpClientAdapter inner;
  final pending = <Completer<ResponseBody>>[];
  int listCalls = 0;

  static ResponseBody _json(Object body) => ResponseBody.fromString(jsonEncode(body), 200, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) {
    if (o.method.toUpperCase() == 'GET' && o.uri.path == '/api/v2/subscribers') {
      if (o.uri.queryParameters.containsKey('page')) {
        return Future.value(_json({'success': true, 'paged': false, 'data': const []}));
      }
      listCalls++;
      final done = Completer<ResponseBody>();
      pending.add(done);
      return done.future;
    }
    return inner.fetch(o, s, c);
  }

  void complete(int i, List<Map<String, Object?>> rows) =>
      pending[i].complete(_json({'success': true, 'data': rows, 'total': rows.length}));

  Future<void> waitFor(int n) async {
    for (var i = 0; i < 400 && listCalls < n; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(listCalls, greaterThanOrEqualTo(n), reason: 'لم يصل الطلب رقم $n');
  }

  @override
  void close({bool force = false}) {}
}

List<String> _names(List<dynamic>? l) => [for (final s in l ?? const []) s is Map ? s['username'] as String : (s as dynamic).username as String];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Ctl ctl;

  setUp(() async {
    final inner = await visualSetUp(s1Owner);
    BigSubscribersApi.reset();
    SubscribersApi.clearAllCaches();
    ctl = _Ctl(inner);
    ApiClient.dio.httpClientAdapter = ctl;
  });
  tearDown(visualTearDown);

  test('refreshAll والجلب السابق جارٍ ⇒ طلبٌ جديد؛ والقديم المتأخّر لا يُكتب فوق الأحدث', () async {
    final first = SubscribersApi.loadAll();
    await ctl.waitFor(1);
    final second = SubscribersApi.refreshAll(); // حفظ «نطاق العرض» ⇒ SubscriberEvents.notifyChange
    await ctl.waitFor(2);
    expect(ctl.listCalls, 2, reason: 'كان ينضمّ للقديم (طلبٌ واحد)');
    ctl.complete(1, _after); // الأحدث أوّلاً
    expect(_names(await second), _names(_after));
    ctl.complete(0, _before); // القديم بعده
    expect(_names(await first), _names(_before), reason: 'من طلب القديم يأخذ ما طلبه');
    expect(_names(await SubscribersApi.loadAll()), _names(_after), reason: 'الذاكرة = الأحدث');
    expect(ctl.listCalls, 2, reason: 'من الذاكرة بلا طلب');
  });

  test('القديم ينتهي أوّلاً ثمّ الجديد ⇒ الذاكرة = الجديد، ولا يُمسح «الجاري» بانتهاء القديم', () async {
    final first = SubscribersApi.loadAll();
    await ctl.waitFor(1);
    final second = SubscribersApi.refreshAll();
    await ctl.waitFor(2);
    ctl.complete(0, _before);
    await first;
    // الجديد ما زال جارياً: نداءٌ ثالث ينضمّ إليه (لا طلب ثالث، ولا القديم)
    final third = SubscribersApi.loadAll();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(ctl.listCalls, 2, reason: 'انضمّ للجاري الجديد');
    ctl.complete(1, _after);
    expect(_names(await second), _names(_after));
    expect(_names(await third), _names(_after));
    expect(_names(await SubscribersApi.loadAll()), _names(_after));
  });

  test('بعد الإسقاط: المتزامنون يتشاركون الجلب الجديد (طلبٌ واحد)؛ وبلا إسقاط كما كان', () async {
    final a = SubscribersApi.loadAll();
    final b = SubscribersApi.loadAll();
    await ctl.waitFor(1);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(ctl.listCalls, 1, reason: 'بلا إسقاط: نداءان = طلبٌ واحد كما كان');
    SubscribersApi.invalidateListCache();
    final c = SubscribersApi.loadAll();
    final d = SubscribersApi.loadAll();
    await ctl.waitFor(2);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(ctl.listCalls, 2, reason: 'بعد الإسقاط: طلبٌ جديد واحد للمتزامنين');
    ctl.complete(0, _before);
    ctl.complete(1, _after);
    expect(_names(await a), _names(_before));
    expect(_names(await b), _names(_before));
    expect(_names(await c), _names(_after));
    expect(_names(await d), _names(_after));
    expect(_names(await SubscribersApi.loadAll()), _names(_after));
  });

  test('تسجيل الخروج (clearAllCaches) أثناء جلبٍ جارٍ ⇒ نتيجته لا تُحفظ للحساب التالي', () async {
    final first = SubscribersApi.loadAll();
    await ctl.waitFor(1);
    SubscribersApi.clearAllCaches();
    ctl.complete(0, _before);
    await first;
    final next = SubscribersApi.loadAll();
    await ctl.waitFor(2);
    expect(ctl.listCalls, 2, reason: 'لا ذاكرة من جلبٍ بدأ قبل الخروج');
    ctl.complete(1, _after);
    expect(_names(await next), _names(_after));
  });
}
