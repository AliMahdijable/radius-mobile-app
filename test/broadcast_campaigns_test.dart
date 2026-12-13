import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/broadcast_api.dart';
import 'package:rad_mysvcs/screens/broadcast/broadcast_campaigns_screen.dart';
import 'package:rad_mysvcs/screens/whatsapp/schedules_v2.dart' show schedWhen;
import 'package:shared_preferences/shared_preferences.dart';

/// حملات البثّ (٢٧ أكتوبر): القائمة تعرض كلّ حملة، والنشطة فيها إيقاف+حذف، والموقوفة فيها استئناف، والنقر يستدعي
/// المسار الصحيح بالمعرّف. خادمٌ وهميّ يرجع حملتين ويسجّل عمليّات التحكّم.
class _Api implements HttpClientAdapter {
  _Api(this.campaigns);
  final List<Map<String, dynamic>> campaigns;
  final List<String> calls = [];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls.add('${o.method} ${o.uri.path}');
    Object data = {'success': true};
    if (o.uri.path.endsWith('/api/whatsapp/broadcasts/5') && o.method == 'GET') {
      data = {'success': true, 'campaigns': campaigns};
    }
    return ResponseBody.fromString(jsonEncode(data), 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _c({
  required String id,
  int pending = 0,
  int sent = 0,
  int processing = 0,
  bool paused = false,
  String sample = 'رسالة تجريبيّة',
  DateTime? nextAt,
  int heldCold = 0,
  int heldRestricted = 0,
  Object? coldCap,
}) =>
    {
      'batch_id': id,
      'sample': sample,
      'total': pending + sent + processing,
      'sent': sent,
      'pending': pending,
      'processing': processing,
      'failed': 0,
      'cancelled': 0,
      'paused': paused,
      'telegram': 0,
      'created_at': '2026-10-27 12:00:00',
      if (nextAt != null) 'next_at': nextAt.toUtc().toIso8601String(),
      if (heldCold > 0) 'held_cold': heldCold,
      if (heldRestricted > 0) 'held_restricted': heldRestricted,
      if (coldCap != null) 'cold_cap': coldCap,
    };

void main() {
  late _Api api;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({'auth.token': 't', 'auth.admin_id': '5'});
    SharedPreferences.setMockInitialValues({});
    api = _Api([
      _c(id: 'bc_live', pending: 8, sent: 2),
      _c(id: 'bc_paused', pending: 5, sent: 5, paused: true),
      _c(id: 'bc_done', sent: 10),
    ]);
    ApiClient.dio.httpClientAdapter = api;
    final interceptors = List<Interceptor>.of(ApiClient.dio.interceptors);
    ApiClient.dio.interceptors.clear();
    addTearDown(() => ApiClient.dio.interceptors
      ..clear(keepImplyContentTypeInterceptor: false)
      ..addAll(interceptors));
  });

  Future<void> pump(WidgetTester t) async {
    await t.pumpWidget(EasyLocalization(
      supportedLocales: const [Locale('ar')],
      path: 'assets/translations',
      startLocale: const Locale('ar'),
      fallbackLocale: const Locale('ar'),
      saveLocale: false,
      child: const MaterialApp(
        locale: Locale('ar'),
        home: Directionality(textDirection: TextDirection.rtl, child: BroadcastCampaignsScreen()),
      ),
    ));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 40));
    }
  }

  testWidgets('النشطة فيها «إيقاف»+«حذف»، والموقوفة «استئناف»، والمنتهية بلا أزرار', (t) async {
    await EasyLocalization.ensureInitialized();
    await pump(t);
    expect(find.text('إيقاف'), findsOneWidget, reason: 'bc_live نشطة');
    expect(find.text('استئناف'), findsOneWidget, reason: 'bc_paused موقوفة');
    expect(find.text('حذف'), findsNWidgets(2), reason: 'النشطة والموقوفة لهما حذف، المنتهية لا');
    expect(find.text('موقوفة'), findsOneWidget);
    expect(find.text('انتهت'), findsOneWidget);
  });

  testWidgets('زرّ الإيقاف يستدعي المسار بالمعرّف الصحيح', (t) async {
    await EasyLocalization.ensureInitialized();
    await pump(t);
    await t.tap(find.text('إيقاف'));
    await t.pump(const Duration(milliseconds: 60));
    expect(api.calls.any((c) => c == 'POST /api/whatsapp/broadcast/bc_live/pause'), isTrue);
  });

  test('نموذج الحملة: active حين فيها معلّقٌ أو قيد معالجة فقط', () {
    expect(BroadcastCampaign.fromJson(_c(id: 'a', pending: 1))!.active, isTrue);
    expect(BroadcastCampaign.fromJson(_c(id: 'b', processing: 1))!.active, isTrue);
    expect(BroadcastCampaign.fromJson(_c(id: 'c', sent: 5))!.active, isFalse);
    expect(BroadcastCampaign.fromJson({'sample': 'x'}), isNull, reason: 'بلا معرّف لا حملة');
  });

  // ١٣ ديسمبر (المالك: «سوي نص «تكمل باجر» ببطاقة الحملة»): وكيلٌ ظنّ حملته متوقّفة وحدّ الأرقام الجديدة أجّل باقيها للغد.
  test('«تكمل غداً»: الموعد يُعرض حين أجّل الحدُّ أو قيدُ واتساب باقيها ولا شيء يُرسَل الآن — وغير ذلك لا', () {
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1, 16, 36);
    BroadcastCampaign c0(Map<String, dynamic> j) => BroadcastCampaign.fromJson(j)!;
    final held = c0(_c(id: 'h', pending: 80, sent: 7, nextAt: tomorrow, heldCold: 80, coldCap: {'cap': 10, 'why': 'cool'}));
    expect(held.heldUntil(now), tomorrow);
    expect(held.coldCap, 10);
    expect(held.coldWhy, 'cool');
    expect(c0(_c(id: 'r', pending: 5, nextAt: tomorrow, heldRestricted: 5)).heldUntil(now), tomorrow, reason: 'قيد واتساب');
    expect(c0(_c(id: 'p', pending: 80, nextAt: tomorrow, heldCold: 80, paused: true)).heldUntil(now), isNull, reason: 'الموقوفة «موقوفة»');
    expect(c0(_c(id: 'x', pending: 80, processing: 1, nextAt: tomorrow, heldCold: 79)).heldUntil(now), isNull, reason: 'تُرسَل الآن');
    expect(c0(_c(id: 'd', pending: 3, nextAt: now.subtract(const Duration(minutes: 2)), heldCold: 3)).heldUntil(now), isNull, reason: 'حان موعدها');
    expect(c0(_c(id: 'n', pending: 3, nextAt: tomorrow)).heldUntil(now), isNull, reason: 'مؤجَّلةٌ لسببٍ آخر (موعدها)');
    expect(c0(_c(id: 'o', pending: 3, heldCold: 3)).heldUntil(now), isNull, reason: 'خادمٌ أقدم بلا next_at');
    expect(c0(_c(id: 'z', pending: 3, nextAt: tomorrow, heldCold: 3, coldCap: {'cap': 0, 'why': 'base'})).coldCap, isNull);
    expect(c0(_c(id: 'z2', pending: 3, nextAt: tomorrow, heldCold: 3, coldCap: 'x')).coldCap, isNull);
  });

  testWidgets('بطاقة الحملة المؤجَّلة: «تكمل غداً …» بدل «ترسل الآن» + سببها بالفصحى؛ والدفعات (رفعٌ مؤقّت) وقيد واتساب', (t) async {
    await EasyLocalization.ensureInitialized();
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1, 16, 36);
    final soon = now.add(const Duration(minutes: 20));
    api = _Api([
      _c(id: 'bc_cool', pending: 80, sent: 7, nextAt: tomorrow, heldCold: 80, coldCap: {'cap': 10, 'why': 'cool'}),
      _c(id: 'bc_lift', pending: 60, sent: 27, nextAt: soon, heldCold: 60, coldCap: {'cap': 100, 'why': 'lift'}),
      _c(id: 'bc_meta', pending: 5, sent: 1, nextAt: tomorrow, heldRestricted: 5),
      _c(id: 'bc_live', pending: 8, sent: 2),
    ]);
    ApiClient.dio.httpClientAdapter = api;
    t.view.physicalSize = const Size(1080, 3600);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await pump(t);
    expect(find.text('تكمل ${schedWhen(tomorrow, DateTime.now())}'), findsNWidgets(2), reason: 'الحدّ وقيد واتساب');
    expect(find.text('تكمل ${schedWhen(soon, DateTime.now())}'), findsOneWidget, reason: 'الدفعة التالية');
    expect(find.text('ترسل الآن'), findsOneWidget, reason: 'bc_live وحدها');
    final why = t.widgetList<Text>(find.byKey(const ValueKey('campaign-held-why'))).map((w) => w.data).toList();
    expect(why, [
      'حمايةً لرقمك من الحظر بعد إعادة ربط واتسابك، الحدّ اليوميّ للأرقام الجديدة 10. يخرج الباقي في موعده تلقائيّاً.',
      'تُرسَل على دفعاتٍ حمايةً لرقمك من الحظر، وتخرج الدفعة التالية في موعدها تلقائيّاً.',
      'قيّد واتساب رقمك مؤقّتاً عن مراسلة أرقامٍ جديدة. يخرج الباقي بعد انتهاء القيد تلقائيّاً.',
    ]);
    expect(find.text('إيقاف'), findsNWidgets(4), reason: 'المؤجَّلة ما زالت نشطة: إيقافها وحذفها كما كانا');
  });
}
