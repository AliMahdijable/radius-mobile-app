import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// ١٤ ديسمبر (المالك: «اي سويه بنسخة 213» بعد «بس مو رح تقل دقه القراءه؟»): اعتمادات الجهاز مخبّأة ١٠ دقائق بدل دقيقة — لا تتغيّر
/// إلّا بتعديل. التعديل من مكانٍ آخر يُرى بفتح صفحة الجهاز وبالرجوع للتطبيق ([NetworkDevicesApi.expireCredentials])، والمحفوظ يبقى
/// احتياطاً لتعثّرٍ عابر ٣٠ دقيقة. هذا الملفّ يثبت الأعمار الثلاثة والإنهاء.
class _Server implements HttpClientAdapter {
  int calls = 0;
  int status = 200;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (RegExp(r'^/api/v2/admin/devices/\d+/credentials$').hasMatch(o.uri.path)) calls++;
    final body = status == 200 ? {'success': true, 'credentials': {'user': 'fresh', 'pass': 'new'}} : {'success': false};
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Server server;
  const id = 41;
  const old = {'user': 'cached', 'pass': 'old'};

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    server = _Server();
    ApiClient.dio.httpClientAdapter = server;
    NetworkDevicesApi.invalidateCredentialsCache();
  });

  test('عمرها ٥ دقائق ⇒ من المخبأ بلا طلب (كانت تُطلب بعد دقيقة)', () async {
    NetworkDevicesApi.debugSeedCredentials(id, Map.of(old), DateTime.now().subtract(const Duration(minutes: 5)));
    final c = await NetworkDevicesApi.getCredentials(id);
    expect(c['user'], 'cached');
    expect(server.calls, 0);
  });

  test('عمرها ١١ دقيقة ⇒ طلبٌ جديد', () async {
    NetworkDevicesApi.debugSeedCredentials(id, Map.of(old), DateTime.now().subtract(const Duration(minutes: 11)));
    final c = await NetworkDevicesApi.getCredentials(id);
    expect(c['user'], 'fresh');
    expect(server.calls, 1);
  });

  test('expireCredentials(id) — فتح صفحة الجهاز ⇒ أوّل قراءةٍ من الخادم ولو كانت حديثة', () async {
    NetworkDevicesApi.debugSeedCredentials(id, Map.of(old), DateTime.now());
    NetworkDevicesApi.expireCredentials(id);
    final c = await NetworkDevicesApi.getCredentials(id);
    expect(c['user'], 'fresh');
    expect(server.calls, 1);
    final again = await NetworkDevicesApi.getCredentials(id);
    expect(again['user'], 'fresh');
    expect(server.calls, 1, reason: 'بعدها من المخبأ');
  });

  test('expireCredentials() — الرجوع للتطبيق ⇒ كلّ الأجهزة، وجهازٌ آخر لا يتأثّر بإنهاء جهاز', () async {
    NetworkDevicesApi.debugSeedCredentials(id, Map.of(old), DateTime.now());
    NetworkDevicesApi.debugSeedCredentials(id + 1, Map.of(old), DateTime.now());
    NetworkDevicesApi.expireCredentials(id);
    expect((await NetworkDevicesApi.getCredentials(id + 1))['user'], 'cached');
    expect(server.calls, 0);
    NetworkDevicesApi.expireCredentials();
    expect((await NetworkDevicesApi.getCredentials(id + 1))['user'], 'fresh');
    expect(server.calls, 1);
  });

  test('بعد الإنهاء وتعثّرٍ عابر (٥٠٣) ⇒ المحفوظ احتياطاً (عمره ≤ ٣٠ د) ويُعلَّم', () async {
    NetworkDevicesApi.debugSeedCredentials(id, Map.of(old), DateTime.now());
    NetworkDevicesApi.expireCredentials(id);
    server.status = 503;
    final c = await NetworkDevicesApi.getCredentials(id);
    expect(c['user'], 'cached');
    expect(NetworkDevicesApi.servedStaleCredentials(id), isTrue);
  });

  test('أقدم من ٣٠ دقيقة وتعثّرٌ عابر ⇒ لا احتياط (يُرمى)', () async {
    NetworkDevicesApi.debugSeedCredentials(id, Map.of(old), DateTime.now().subtract(const Duration(minutes: 31)));
    server.status = 503;
    await expectLater(NetworkDevicesApi.getCredentials(id), throwsA(anything));
  });
}
