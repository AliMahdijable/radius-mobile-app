import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/broadcast_api.dart';
import 'package:rad_mysvcs/api/whatsapp_api.dart';

import 'support/lib_source.dart';

/// «أرفق QR المشترك» و«رابط دخول التطبيق» {app_login} بالحملات، و{unpaid_amount} «الباقي من سعر الاشتراك» بإشعار التفعيل (١٤ ديسمبر
/// ٢٠٢٦ — المالك: «بالحملات مال تبليغات نريد انضيف امكانيه اضافة qr المشترك… اي سوي الاثنين» و«اضف متغير بالقوالب ايضا… كم دفع جزئي كم
/// متبقي…»). الخادم (1214qrvars) يولّد رمز كلّ مشترك لحظة إرسال رسالته ويحسب الباقي من تغيّر رصيده؛ التطبيق يطلب ويعرض.
class _Capture implements HttpClientAdapter {
  final bodies = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final d = o.data;
    bodies.add(d is Map ? Map<String, dynamic>.from(d) : Map<String, dynamic>.from(jsonDecode(d as String) as Map));
    return ResponseBody.fromString(jsonEncode({'success': true, 'queued': 3}), 200, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late HttpClientAdapter savedAdapter;
  late List<Interceptor> savedInterceptors;
  late _Capture cap;

  setUp(() {
    savedAdapter = ApiClient.dio.httpClientAdapter;
    savedInterceptors = ApiClient.dio.interceptors.toList();
    ApiClient.dio.interceptors.clear(keepImplyContentTypeInterceptor: false);
    cap = _Capture();
    ApiClient.dio.httpClientAdapter = cap;
  });
  tearDown(() {
    ApiClient.dio.httpClientAdapter = savedAdapter;
    ApiClient.dio.interceptors
      ..clear(keepImplyContentTypeInterceptor: false)
      ..addAll(savedInterceptors);
  });

  final jpeg = Uint8List.fromList(List<int>.filled(64, 7));

  test('«أرفق QR المشترك»: attachQr للخادم ولا تُرفع الصورة معه (QR كلّ مشترك بدلها)', () async {
    final r = await BroadcastApi.broadcast(intent: MessageIntent.general, message: 'نزّل التطبيق وادخل:\n{app_login}', imageBytes: jpeg, attachQr: true);
    expect(r.ok, isTrue);
    final b = cap.bodies.single;
    expect(b['attachQr'], isTrue);
    expect(b.containsKey('imageBase64'), isFalse);
    expect(b.containsKey('imageMime'), isFalse);
    expect(b['message'], contains('{app_login}'), reason: 'المتغيّر يذهب كما هو — الرابط يولّده الخادم لكلّ مشترك');
  });

  test('بلا الخيار: الصورة كما كانت، ولا attachQr', () async {
    await BroadcastApi.broadcast(intent: MessageIntent.general, message: 'تبليغ', imageBytes: jpeg);
    final b = cap.bodies.single;
    expect(b.containsKey('attachQr'), isFalse);
    expect(b['imageBase64'], base64Encode(jpeg));
    expect(b['imageMime'], 'image/jpeg');
  });

  test('شريحة «رابط دخول التطبيق» بمحرّر الحملة بجانب كلمة المرور', () {
    final i = BroadcastVariables.all.indexWhere((v) => v.token == '{app_login}');
    expect(i, greaterThan(0));
    expect(BroadcastVariables.all[i].label, 'رابط دخول التطبيق');
    expect(BroadcastVariables.all[i - 1].token, '{password}');
  });

  test('الإرسال من الكارت بعد العمليّة: سطر «الباقي من سعر الاشتراك» يُحذف كسطور العمليّة الأخرى', () {
    expect(WhatsAppApi.dropOpLines('تم تفعيل اشتراكك\nالباقي: {unpaid_amount}\nالدين الكلّي: {debt_amount}'),
        'تم تفعيل اشتراكك\nالدين الكلّي: {debt_amount}');
  });

  test('الشاشة: المفتاح يرسل attachQr في المسارات الثلاثة ويُصفَّر بعدها، ويخفي خانة الصورة؛ ومحرّر القوالب يعرض المتغيّر', () {
    final s = libSource('lib/screens/broadcast/broadcast_screen.dart');
    expect(RegExp(r"imageFilename: _imageName \?\? 'broadcast\.jpg',\s*attachQr: _attachQr,").allMatches(s).length, 3);
    expect(RegExp(r'_imageName = null;\s*_attachQr = false;').allMatches(s).length, 3);
    expect(s.contains("Text('أرفق QR المشترك'"), isTrue);
    expect(RegExp(r'_buildQrToggle\(\),\s*if \(!_attachQr\) \.\.\.\[\s*const SizedBox\(height: 8\),\s*_buildImageAttachment\(\),').hasMatch(s), isTrue);
    final t = libSource('lib/screens/whatsapp/whatsapp_templates_screen.dart');
    expect(t.contains("'{unpaid_amount}': 'الباقي من سعر الاشتراك'"), isTrue);
    expect(t.contains("'{debt_before}': 'الدين السابق (قبل التسديد أو التفعيل)'"), isTrue);
    expect(RegExp(r"'\{debt_before\}',\s*'\{unpaid_amount\}',").hasMatch(t), isTrue);
  });
}
