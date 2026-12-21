import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/account_api.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/company_route.dart';
import 'package:rad_mysvcs/api/device_config_api.dart';
import 'package:rad_mysvcs/models/device_health.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// ٢١ ديسمبر — المالك (صورة من «كل الشركات» ⇒ ايرث لنك): «إعدادات جهاز المشترك» ⇒ «حفظ وفحص الجهاز» ⇒ «تعذّر الحفظ».
/// السجلّ: نافذة المشترك قُرئت مرّةً 15:38 UTC، والحفظ 16:15–16:17 ⇒ ٨ PUT وDELETE اثنان، كلّها 409 COMPANY_REF_EXPIRED —
/// مرجع النافذة يعيش بالخادم ٢٠ دقيقة من آخر قراءةٍ لها (server/companyRouting.js memoTtlMs، وإعادة التشغيل تمحوه)، وكارت الجهاز
/// يقرأ إعداده كلّ ٥ دقائق بلا تجديدٍ له. الخادم المزيّف هنا يحاكي ذاكرة المراجع: سكٌّ على قراءة النافذة، وكتابة «اليوزر» تُرفض كما
/// يرفضها الخادم حرفاً (refRefusal: غائب ⇒ REQUIRED، مجهول ⇒ EXPIRED، يوزرٌ آخر ⇒ MISMATCH).
const _k = 'c0000000000e1';
const _idx = '36638997';

class _Srv implements HttpClientAdapter {
  final asked = <String>[];

  /// ذاكرة الخادم: مرجع ⇒ يوزر نافذته.
  final live = <String, String>{};
  var _seq = 0;

  /// رفضٌ ثابت لكلّ كتابة (MISMATCH، SESSION_EXPIRED…).
  String? forceCode;

  /// يمحو الخادم ذاكرته قبل كلّ كتابة (إعادة تشغيلٍ بعد كلّ قراءة).
  bool forgetBeforeWrite = false;

  /// قراءة النافذة تتعذّر (الشركة لا تجيب).
  bool failReads = false;

  String _mint() => 'r_${'${++_seq}'.padLeft(22, 'x')}';

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? rs, Future<void>? cf) async {
    final key = o.headers['x-company-key'] as String?;
    final m = o.method.toUpperCase();
    final path = o.uri.path;
    final ref = o.headers['x-company-ref'] as String?;
    asked.add('$m $path ${key ?? '-'}${m == 'GET' ? '' : ' ref=${ref ?? '-'}'}');
    final h = <String, List<String>>{
      Headers.contentTypeHeader: [Headers.jsonContentType],
      if (key != null) 'x-company-key': [key],
    };
    ResponseBody j(Object b, [int s = 200, Map<String, List<String>> extra = const {}]) =>
        ResponseBody.fromString(jsonEncode(b), s, headers: {...h, ...extra});
    ResponseBody refuse(String code) => j({
          'success': false,
          'error': code,
          'code': code,
          'message': 'تغيّرت بيانات النافذة أو انتهت — أغلقها وافتحها من جديد',
        }, 409);
    String? why(String user) {
      if (forgetBeforeWrite) live.clear();
      if (forceCode != null) return forceCode;
      if (ref == null || ref.isEmpty) return 'COMPANY_REF_REQUIRED';
      if (!live.containsKey(ref)) return 'COMPANY_REF_EXPIRED';
      if (live[ref] != user) return 'COMPANY_REF_MISMATCH';
      return null;
    }

    final id = RegExp(r'^/api/v2/subscribers/(\d+)$').firstMatch(path);
    if (m == 'GET' && id != null) {
      if (failReads) return refuse('COMPANY_UPSTREAM_UNAVAILABLE');
      final idx = id.group(1)!;
      final u = idx == _idx ? 'ipcca2' : 'sub$idx';
      final r = _mint();
      live[r] = u;
      return j({'success': true, 'data': {'idx': idx, 'username': u}}, 200, {'x-company-ref': [r]});
    }
    final dev = RegExp(r'^/api/subscribers/([^/]+)/device$').firstMatch(path);
    if (dev != null && (m == 'PUT' || m == 'DELETE')) {
      final w = key == null ? null : why(Uri.decodeComponent(dev.group(1)!));
      return w == null ? j({'success': true}) : refuse(w);
    }
    final pay = RegExp(r'^/api/v2/subscribers/(\d+)/pay-debt$').firstMatch(path);
    if (m == 'POST' && pay != null) {
      final w = key == null ? null : why(pay.group(1) == _idx ? 'ipcca2' : 'sub${pay.group(1)}');
      return w == null ? j({'success': true}) : refuse(w);
    }
    return j({'success': false, 'message': 'غير معروف'}, 404);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Srv srv;
  const cfg = DeviceConfig(deviceType: DeviceKind.other, username: 'ubnt', password: 'p', customIp: ':80');

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({'auth.token': 'tok', 'auth.admin_id': 'supernet:12'});
    SharedPreferences.setMockInitialValues({});
    srv = _Srv();
    ApiClient.dio.httpClientAdapter = srv;
    AccountApi.tokenSource = ({bool force = false}) async => 'acct';
    CompanyRefs.reset();
  });

  /// صفحة المشترك فُتحت (قُرئت نافذته) ثمّ مضت مهلة المرجع: الخادم نسيه، والتطبيق ما زال يحمله.
  Future<String> openThenExpire() async {
    await CompanyRoute.run(_k, () => ApiClient.dio.get<dynamic>('/api/v2/subscribers/$_idx'));
    final old = CompanyRefs.lookupUser(_k, 'ipcca2')!;
    srv.live.clear();
    srv.asked.clear();
    return old;
  }

  test('حالة المالك: صفحةٌ مفتوحة أكثر من مهلة المرجع ⇒ الحفظ يقرأ النافذة من جديد ويُعاد مرّةً فينجح', () async {
    final old = await openThenExpire();
    expect(await DeviceConfigApi.saveConfig('ipcca2', cfg, company: _k, idx: _idx), isTrue);
    final fresh = CompanyRefs.lookupUser(_k, 'ipcca2');
    expect(fresh, isNotNull);
    expect(fresh, isNot(old));
    expect(srv.asked, [
      'PUT /api/subscribers/ipcca2/device $_k ref=$old',
      'GET /api/v2/subscribers/$_idx $_k',
      'PUT /api/subscribers/ipcca2/device $_k ref=$fresh',
    ]);
    expect(CompanyRefs.lookup(_k, _idx, CompanyRefKind.subject), fresh, reason: 'خانة الرقم وخانة اليوزر من القراءة نفسها');
  });

  test('الحذف (سلّة الورقة) كذلك — وإعادة تشغيل الخادم بين الفتح والحذف حالُها حالُ انتهاء المهلة', () async {
    final old = await openThenExpire();
    expect(await DeviceConfigApi.resetConfig('ipcca2', company: _k, idx: _idx), isTrue);
    final fresh = CompanyRefs.lookupUser(_k, 'ipcca2');
    expect(srv.asked, [
      'DELETE /api/subscribers/ipcca2/device $_k ref=$old',
      'GET /api/v2/subscribers/$_idx $_k',
      'DELETE /api/subscribers/ipcca2/device $_k ref=$fresh',
    ]);
  });

  test('بلا خانة يوزر (REQUIRED — نافذةٌ قُرئت بلا يوزر) ⇒ تُقرأ من جديد ويُعاد', () async {
    CompanyRefs.capture(_k, 'GET', '/api/v2/subscribers/$_idx', Headers.fromMap({'x-company-ref': ['r_${'z' * 22}']}),
        {'success': true, 'data': {'idx': _idx}});
    expect(CompanyRefs.lookupUser(_k, 'ipcca2'), isNull);
    expect(await DeviceConfigApi.saveConfig('ipcca2', cfg, company: _k, idx: _idx), isTrue);
    expect(srv.asked.map((a) => a.split(' ref=').first), [
      'PUT /api/subscribers/ipcca2/device $_k',
      'GET /api/v2/subscribers/$_idx $_k',
      'PUT /api/subscribers/ipcca2/device $_k',
    ]);
    expect(srv.asked.first, endsWith('ref=-'));
  });

  test('مرّةً واحدة فقط: رفضٌ ثانٍ بعد التجديد ⇒ «تعذّر» بلا حلقة', () async {
    await openThenExpire();
    srv.forgetBeforeWrite = true;
    expect(await DeviceConfigApi.saveConfig('ipcca2', cfg, company: _k, idx: _idx), isFalse);
    expect(srv.asked.where((a) => a.startsWith('PUT ')).length, 2);
    expect(srv.asked.where((a) => a.startsWith('GET ')).length, 1);
  });

  test('يوزرٌ غير يوزر النافذة (MISMATCH) وأيّ رفضٍ آخر ⇒ لا تجديد ولا إعادة', () async {
    await CompanyRoute.run(_k, () => ApiClient.dio.get<dynamic>('/api/v2/subscribers/$_idx'));
    for (final code in ['COMPANY_REF_MISMATCH', 'COMPANY_SESSION_EXPIRED', 'COMPANY_ROUTE_WRITES_PAUSED']) {
      srv.asked.clear();
      srv.forceCode = code;
      expect(await DeviceConfigApi.saveConfig('ipcca2', cfg, company: _k, idx: _idx), isFalse, reason: code);
      expect(srv.asked.length, 1, reason: '$code: ${srv.asked}');
    }
  });

  test('الوضع العاديّ (بلا مفتاح شركة) كما كان حرفاً: طلبٌ واحد بلا نافذةٍ ولا مرجع', () async {
    expect(await DeviceConfigApi.saveConfig('ipcca2', cfg), isTrue);
    expect(await DeviceConfigApi.resetConfig('ipcca2'), isTrue);
    expect(srv.asked, ['PUT /api/subscribers/ipcca2/device - ref=-', 'DELETE /api/subscribers/ipcca2/device - ref=-']);
  });

  test('كتابات المال لا تتجدّد وحدها: writeAt كما هو — رفضٌ واحد يصل برسالة الخادم («أغلقها وافتحها»)', () async {
    await openThenExpire();
    final r = await MergedOps.writeAt(_k, _idx,
        () => ApiClient.dio.post<Map<String, dynamic>>('/api/v2/subscribers/$_idx/pay-debt', data: {'amount': 1000}));
    expect(r.statusCode, 409);
    expect(r.data?['code'], CompanyRouteCodes.refExpired);
    expect(srv.asked.length, 1, reason: '${srv.asked}');
  });

  test('forgetSubject: ينسى خانات تلك النافذة وحدها — لا نافذةً أخرى ولا عرض سعر ولا شركةً أخرى', () {
    Headers ref(String c) => Headers.fromMap({'x-company-ref': ['r_${c * 22}']});
    Map<String, Object> win(String idx, String u) => {'success': true, 'data': {'idx': idx, 'username': u}};
    CompanyRefs.capture(_k, 'GET', '/api/v2/subscribers/9', ref('a'), win('9', 'ali@net'));
    CompanyRefs.capture(_k, 'GET', '/api/v2/subscribers/10', ref('b'), win('10', 'baqir'));
    CompanyRefs.capture(_k, 'GET', '/api/v2/subscribers/9/activation-data', ref('c'));
    CompanyRefs.capture('c0000000000a1', 'GET', '/api/v2/subscribers/9', ref('d'), win('9', 'ali@net'));
    CompanyRefs.forgetSubject(_k, '9');
    expect(CompanyRefs.lookup(_k, '9', CompanyRefKind.subject), isNull);
    expect(CompanyRefs.lookupUser(_k, 'ali@net'), isNull);
    expect(CompanyRefs.lookup(_k, '10', CompanyRefKind.subject), 'r_${'b' * 22}');
    expect(CompanyRefs.lookupUser(_k, 'baqir'), 'r_${'b' * 22}');
    expect(CompanyRefs.lookup(_k, '9', CompanyRefKind.activate), 'r_${'c' * 22}');
    expect(CompanyRefs.lookupUser('c0000000000a1', 'ali@net'), 'r_${'d' * 22}');
    CompanyRefs.forgetSubject(_k, '404');
    expect(CompanyRefs.lookupUser(_k, 'baqir'), 'r_${'b' * 22}', reason: 'نافذةٌ لم تُحفظ ⇒ لا شيء يُنسى');
  });

  Subscriber row({String? key = _k}) =>
      Subscriber(idx: _idx, username: 'ipcca2', firstname: 'محمد', lastname: 'رزاق', phone: '07700000000', companyKey: key);
  Future<Response<Map<String, dynamic>>> pay() => MergedOps.writeAt(_k, _idx,
      () => ApiClient.dio.post<Map<String, dynamic>>('/api/v2/subscribers/$_idx/pay-debt', data: {'amount': 1000}));

  test('فتح صفحة المشترك (refreshSubject) يقرأ النافذة ولو كان مرجعها محفوظاً — فتنفع «أغلقها وافتحها» للتسديد أيضاً', () async {
    final old = await openThenExpire();
    final r1 = await pay();
    expect(r1.data?['code'], CompanyRouteCodes.refExpired, reason: 'الكتابة نفسها لا تُعاد وحدها');
    expect(srv.asked.length, 1);
    await MergedOps.refreshSubject(row());
    final fresh = CompanyRefs.lookup(_k, _idx, CompanyRefKind.subject);
    expect(fresh, isNotNull);
    expect(fresh, isNot(old));
    expect(CompanyRefs.lookupUser(_k, 'ipcca2'), fresh, reason: 'وخانة اليوزر لإعداد الجهاز');
    srv.asked.clear();
    final r2 = await pay();
    expect(r2.statusCode, 200);
    expect(srv.asked, ['POST /api/v2/subscribers/$_idx/pay-debt $_k ref=$fresh']);
  });

  test('refreshSubject: صفٌّ بلا مفتاح لا طلب، وتعذّر القراءة يُبقي المحفوظ', () async {
    await MergedOps.refreshSubject(row(key: null));
    expect(srv.asked, isEmpty);
    await CompanyRoute.run(_k, () => ApiClient.dio.get<dynamic>('/api/v2/subscribers/$_idx'));
    final kept = CompanyRefs.lookup(_k, _idx, CompanyRefKind.subject);
    expect(kept, isNotNull);
    srv.failReads = true;
    await MergedOps.refreshSubject(row());
    expect(CompanyRefs.lookup(_k, _idx, CompanyRefKind.subject), kept);
  });

  test('مراجعة المال (١): تجديد صفّ شركةٍ لا يمسّ مرجع مشتركٍ بالرقم نفسه في شركةٍ أخرى — ولا يُكتب له به', () async {
    const kOther = 'c0000000000f9';
    await CompanyRoute.run(kOther, () => ApiClient.dio.get<dynamic>('/api/v2/subscribers/$_idx'));
    final otherRef = CompanyRefs.lookup(kOther, _idx, CompanyRefKind.subject);
    expect(otherRef, isNotNull);
    await MergedOps.refreshSubject(row());
    final mine = CompanyRefs.lookup(_k, _idx, CompanyRefKind.subject);
    expect(mine, isNotNull);
    expect(mine, isNot(otherRef));
    expect(CompanyRefs.lookup(kOther, _idx, CompanyRefKind.subject), otherRef, reason: 'مرجع الشركة الأخرى كما هو');
    // كتابةٌ لصفّ شركتي تحمل مرجع شركتي وحدها
    srv.asked.clear();
    await pay();
    expect(srv.asked.single, 'POST /api/v2/subscribers/$_idx/pay-debt $_k ref=$mine');
  });

  test('صفحة المشترك تجدّد المرجع بكلّ فتحةٍ وبالسحب للتحديث (ربطٌ ثابت)', () {
    final src = File('lib/screens/subscribers/subscriber_detail_screen.dart').readAsStringSync();
    expect(src, contains('if (sub.companyKey != null) unawaited(MergedOps.refreshSubject(sub));'));
    expect(src, contains('if (force && sub.companyKey != null) unawaited(MergedOps.refreshSubject(sub));'));
    expect(src, isNot(contains('MergedOps.ensureSubject(sub)')), reason: 'الفتح لا يتخطّى القراءة بعد');
  });
}
