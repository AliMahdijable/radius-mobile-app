import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/screens/message_logs/message_logs_parts.dart';
import 'package:rad_mysvcs/screens/message_logs/message_logs_screen.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «حالة الرسائل» بتصميمها الجديد (١٢ ديسمبر ٢٠٢٦ — المالك: «تمام التصميم بس لون الحركات ايقونتهن وابدي»):
///   • تفتح على آخر 7 أيام (dateFrom) بلا حالة، والأعداد من ردّ الخادم.
///   • خانة «فشلت» تصفّي القائمة (status=failed) وتبقى الأعداد بطلبٍ بسطرٍ واحد بلا حالة؛ والضغطة الثانية تزيل التصفية.
///   • «الكلّ» بلا dateFrom، والنوع بورقته (type=payment)، والبحث بعد ٤٠٠مث (search=…).
///   • القائمة مجمّعة باليوم، وسبب الفشل بالكلام لا برمز الخادم، والسطر يفتح ورقة الرسالة.
/// الخادم وهميّ يسجّل استعلام كلّ طلب.
class _Srv implements HttpClientAdapter {
  _Srv(this.inner);
  final HttpClientAdapter inner;
  final asks = <Map<String, dynamic>>[];

  static final rows = <Map<String, dynamic>>[
    {
      'id': 1, 'status': 'sent', 'created_at': '2026-12-12T12:00:00Z', 'recipient_phone': '9647700000001', 'recipient_username': 'ali@x',
      'recipient_firstname': 'علي', 'recipient_lastname': 'حسن', 'message_type': 'activation_notice', 'message_preview': 'تمّ تفعيل اشتراكك يا علي',
      'source': 'send_logs', 'channel': 'whatsapp',
    },
    {
      'id': 2, 'status': 'sent', 'created_at': '2026-12-11T12:00:00Z', 'recipient_phone': '9647700000002', 'recipient_username': 'zain@x',
      'recipient_firstname': 'زين', 'recipient_lastname': null, 'message_type': 'payment_confirmation', 'message_preview': 'تأكيد تسديد',
      'source': 'send_logs', 'channel': 'telegram',
    },
    {
      'id': 3, 'status': 'sent', 'created_at': '2026-12-09T12:00:00Z', 'recipient_phone': '9647700000003', 'recipient_username': 'sara@x',
      'recipient_firstname': 'سارة', 'recipient_lastname': 'كاظم', 'message_type': 'expiry_warning', 'message_preview': 'تنبيه قرب انتهاء',
      'source': 'queue', 'channel': 'whatsapp',
    },
  ];
  static final failedRows = <Map<String, dynamic>>[
    {
      'id': 9, 'status': 'failed', 'created_at': '2026-12-01T12:00:00Z', 'recipient_phone': '9647700000009', 'recipient_username': 'hamid@x',
      'recipient_firstname': 'حميد', 'recipient_lastname': 'ابو علي', 'message_type': 'activation_notice', 'error_message': 'dead_recipient:no_lid_found',
      'message_preview': 'تمّ تفعيل اشتراكك', 'source': 'send_logs', 'channel': 'whatsapp',
    },
  ];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (o.method.toUpperCase() == 'GET' && o.path.startsWith('/api/whatsapp/message-logs/')) {
      final q = Map<String, dynamic>.from(o.queryParameters);
      asks.add(q);
      final status = q['status']?.toString();
      final list = status == 'failed' ? failedRows : (status == null ? [...rows] : <Map<String, dynamic>>[]);
      // أعداد الخادم تتبع التصفية (كالاستعلام الحقيقيّ): بلا حالة = الكلّ
      final stats = status == 'failed'
          ? {'total': 1, 'sent': 0, 'pending': 0, 'failed': 1, 'cancelled': 0, 'processing': 0}
          : {'total': 4, 'sent': 3, 'pending': 0, 'failed': 1, 'cancelled': 0, 'processing': 0};
      final limit = int.tryParse('${q['limit'] ?? 50}') ?? 50;
      return ResponseBody.fromString(
        jsonEncode({'success': true, 'messages': list.take(limit).toList(), 'stats': stats, 'total': stats['total']}),
        200,
        headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
      );
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

void main() {
  setUpAll(visualSetUpAll);

  group('النصوص', () {
    test('سبب الفشل بالكلام', () {
      expect(mlReasonText('dead_recipient:no_lid_found'), 'الرقم ليس على واتساب');
      expect(mlReasonText('لم يُرسَل — الرقم غير مسجّل على واتساب.'), 'الرقم ليس على واتساب');
      expect(mlReasonText('server_403'), 'المشترك لا يستقبل رسائل هذا الرقم');
      expect(mlReasonText('لم يُرسَل — واتساب الصفحة غير متّصل.'), 'واتساب الصفحة غير متّصل.');
      expect(mlReasonText('ECONNRESET'), 'تعذّر الإرسال');
      expect(mlReasonText(null), 'تعذّر الإرسال');
    });

    test('المدّة ⇒ dateFrom', () {
      final now = DateTime(2026, 12, 12, 23, 40);
      expect(mlDateFrom(MlPeriod.today, now), '2026-12-12');
      expect(mlDateFrom(MlPeriod.week, now), '2026-12-06');
      expect(mlDateFrom(MlPeriod.all, now), isNull);
    });

    test('عنوان اليوم والعدد', () {
      final now = DateTime(2026, 12, 12, 23, 40);
      expect(mlDayTitle(DateTime(2026, 12, 12), now), 'اليوم');
      expect(mlDayTitle(DateTime(2026, 12, 11), now), 'أمس');
      expect(mlDayTitle(DateTime(2026, 12, 9), now), 'الأربعاء');
      expect(mlDayTitle(DateTime(2026, 11, 28), now), '2026/11/28');
      expect(mlCountMsgs(1), 'رسالة');
      expect(mlCountMsgs(2), 'رسالتان');
      expect(mlCountMsgs(8), '8 رسائل');
      expect(mlCountMsgs(12), '12 رسالة');
    });

    test('أنواع الخادم كلّها لها اسمٌ ولون (لا اسم خامّ يظهر)', () {
      for (final t in ['activation_notice', 'extension_notice', 'renewal', 'payment_confirmation', 'debt_reminder', 'expiry_warning', 'service_end', 'manual']) {
        expect(mlTypeLabel(t), isNot(contains('_')), reason: t);
        expect(mlTypeLabel(t), isNot('رسالة'), reason: t);
      }
      expect(mlTypeLabel('extension_notice'), 'تمديد');
    });
  });

  group('الشاشة', () {
    late _Srv srv;
    Future<void> up(WidgetTester t) async {
      mlNow = () => DateTime(2026, 12, 12, 23, 40);
      final vs = await visualSetUp(s1bSasOwner);
      srv = _Srv(vs);
      ApiClient.dio.httpClientAdapter = srv;
      await pumpVisual(t, const VisualDevice('390', Size(390, 1400), 1), home: (_) => const MessageLogsScreen());
      await settle(t, seconds: 2);
    }

    Future<void> down(WidgetTester t) async {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 16));
      await visualTearDown();
      mlNow = DateTime.now;
    }

    Finder k(String key) => find.byKey(ValueKey(key));

    testWidgets('تفتح على آخر 7 أيام، مجمّعةً باليوم، والأعداد من الخادم', (t) async {
      await up(t);
      expect(srv.asks.first['dateFrom'], '2026-12-06');
      expect(srv.asks.first.containsKey('status'), isFalse);
      expect(find.text('اليوم'), findsWidgets);
      expect(find.text('أمس'), findsOneWidget);
      expect(find.text('الأربعاء'), findsOneWidget);
      expect(find.text('علي حسن'), findsOneWidget);
      // الأعداد: 3 وصلت، 1 فشلت ⇒ تنبيه الفاشلة
      expect(find.descendant(of: k('ml-st-sent'), matching: find.text('3')), findsOneWidget);
      expect(k('ml-fail-notice'), findsOneWidget);
      await down(t);
    });

    testWidgets('«فشلت» تصفّي وتبقى الأعداد، والسبب بالكلام، والضغطة الثانية تزيل التصفية', (t) async {
      await up(t);
      srv.asks.clear();
      await t.tap(k('ml-st-failed'));
      await settle(t, seconds: 2);
      expect(srv.asks.map((q) => q['status']).toList(), ['failed', null]);
      expect(srv.asks.last['limit'], '1');
      expect(find.text('حميد ابو علي'), findsOneWidget);
      expect(find.textContaining('الرقم ليس على واتساب'), findsOneWidget);
      expect(find.textContaining('no_lid_found'), findsNothing);
      // الخانات بأعداد «الكلّ» لا أعداد التصفية
      expect(find.descendant(of: k('ml-st-sent'), matching: find.text('3')), findsOneWidget);
      expect(k('ml-fail-notice'), findsNothing);
      srv.asks.clear();
      await t.tap(k('ml-st-failed'));
      await settle(t, seconds: 2);
      expect(srv.asks.single.containsKey('status'), isFalse);
      expect(find.text('علي حسن'), findsOneWidget);
      await down(t);
    });

    testWidgets('«الكلّ» بلا تاريخ، والنوع بورقته', (t) async {
      await up(t);
      srv.asks.clear();
      await t.tap(k('ml-period-all'));
      await settle(t, seconds: 2);
      expect(srv.asks.last.containsKey('dateFrom'), isFalse);
      await t.tap(k('ml-type'));
      await settle(t, seconds: 2);
      expect(k('ml-type-sheet'), findsOneWidget);
      srv.asks.clear();
      await t.tap(k('ml-type-payment'));
      await settle(t, seconds: 2);
      expect(srv.asks.last['type'], 'payment');
      expect(find.descendant(of: k('ml-type'), matching: find.text('تسديد')), findsOneWidget);
      await down(t);
    });

    testWidgets('البحث برمزه بعد ٤٠٠مث، وإغلاقه يعيد القائمة', (t) async {
      await up(t);
      await t.tap(k('ml-search'));
      await settle(t, seconds: 1);
      srv.asks.clear();
      await t.enterText(k('ml-search-field'), 'زين');
      await t.pump(const Duration(milliseconds: 450));
      await settle(t, seconds: 1);
      expect(srv.asks.last['search'], 'زين');
      srv.asks.clear();
      await t.tap(k('ml-search'));
      await settle(t, seconds: 1);
      expect(srv.asks.last.containsKey('search'), isFalse);
      await down(t);
    });

    testWidgets('السطر يفتح ورقة الرسالة كاملة', (t) async {
      await up(t);
      await t.tap(find.text('علي حسن'));
      await settle(t, seconds: 2);
      expect(find.textContaining('تمّ تفعيل اشتراكك يا علي'), findsOneWidget);
      await down(t);
    });
  });
}
