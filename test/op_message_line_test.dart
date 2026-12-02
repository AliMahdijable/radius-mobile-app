import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/movements_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/op_message_line.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «حالات الإرسال بسجلّ الحركات» (٢٩ نوفمبر — المالك: «نبين كيف انرسلت الرساله للمشترك ويا نوع رساله ومن ياقناه»).
///   • النموذج: msg الخادم (server/opMessages.js) ⇒ نوعٌ وحالٌ وقنواتٌ بوقتها ونسخة التطبيق؛ الشكل غير المعروف ⇒ لا سطر.
///   • السطر تحت الحركة: «رسالة التفعيل: واتساب ✓ 22:21 · التطبيق ✓ قُرئت»، و«لم تُرسل — السبب»، و«بالانتظار…».
///   • سجلّ المشترك: سطرٌ لكلّ حركةٍ لها رسالة وحدها، بلا فيضٍ بأضيق هاتفٍ وخطٍّ مكبَّر.
class _MsgServer implements HttpClientAdapter {
  _MsgServer(this.inner);
  final HttpClientAdapter inner;

  final List<Map<String, dynamic>> statement = [
    {
      'id': 951125, 'created_at': '2026-11-28 17:29:10', 'action_type': 'SUBSCRIBER_ACTIVATE',
      'description': 'تفعيل Plus — غير نقدي (سعر 35000)', 'amount': 35000, 'balance_after': -70000, 'admin_name': 'Admin@email12',
      'msg': {
        'type': 'activation_notice', 'status': 'sent',
        'channels': [{'ch': 'whatsapp', 'at': '2026-11-28T17:29:15.000Z'}],
        'app': {'status': 'read', 'at': '2026-11-28T17:29:15.000Z', 'read_at': '2026-11-28T18:14:25.000Z'},
      },
    },
    {
      'id': 951100, 'created_at': '2026-11-28 12:00:00', 'action_type': 'BALANCE_DEDUCT', 'description': 'تسديد دين 10000 د.ع',
      'amount': 10000, 'balance_after': -35000, 'admin_name': 'page2',
      'msg': {'type': 'payment_confirmation', 'status': 'failed', 'reason': 'no_phone', 'channels': []},
    },
    {
      'id': 951090, 'created_at': '2026-11-27 12:00:00', 'action_type': 'SUBSCRIBER_EXTEND', 'description': 'تمديد يومين',
      'amount': 0, 'admin_name': 'page2',
      'msg': {'type': 'extension_notice', 'status': 'skipped', 'reason': 'feature_off:subscriber_excluded', 'channels': []},
    },
    {
      'id': 951080, 'created_at': '2026-11-26 12:00:00', 'action_type': 'BALANCE_ADD', 'description': 'إضافة دين',
      'amount': 35000, 'balance_after': -45000, 'admin_name': 'page2',
    },
    {
      'id': 951070, 'created_at': '2026-11-25 12:00:00', 'action_type': 'BALANCE_DEDUCT', 'description': 'تسديد دين 5000 د.ع',
      'amount': 5000, 'balance_after': -10000, 'admin_name': 'page2',
      'msg': {'type': 'payment_confirmation', 'status': 'sent', 'channels': [{'ch': 'telegram', 'at': '2026-11-25T09:00:04.000Z'}],
        'app': {'status': 'no_device', 'at': null, 'read_at': null}},
    },
  ];

  static ResponseBody _json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      });

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final p = o.path;
    if (o.method == 'GET' && p == '/api/reports/account-statement') {
      return _json(200, {'success': true, 'data': {'subscriber': {'username': 'yahya'}, 'transactions': statement}});
    }
    if (o.method == 'GET' && p == '/api/v2/payment-voids/status') {
      return _json(200, {'success': true, 'enabled': false, 'can_void': false, 'can_link': false, 'own_only': false, 'items': []});
    }
    if (o.method == 'GET' && p == '/api/v2/op-voids/status') {
      return _json(200, {'success': true, 'enabled': false, 'items': []});
    }
    return inner.fetch(o, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

final _sub = Subscriber(idx: '132076', username: 'yahya', firstname: 'يحي', lastname: 'منذر');

String _plain(WidgetTester t, Finder f) => (t.widget<Text>(f).textSpan as TextSpan).toPlainText();

void main() {
  setUpAll(visualSetUpAll);

  group('النموذج والنصوص', () {
    test('msg ⇒ نوعٌ وحالٌ وقنواتٌ ونسخة تطبيق؛ الشكل غير المعروف أو «none» بلا تطبيق ⇒ null', () {
      final m = OpMessageInfo.fromJson({
        'type': 'activation_notice', 'status': 'sent', 'channels': [{'ch': 'whatsapp2', 'at': '2026-11-28T17:29:15Z'}, {'bad': 1}],
        'app': {'status': 'sent', 'at': '2026-11-28T17:29:15Z', 'read_at': null},
      })!;
      expect([m.type, m.status, m.channels.single.ch, m.app!.status], ['activation_notice', 'sent', 'whatsapp2', 'sent']);
      expect(m.channels.single.at, isNotNull);
      expect(OpMessageInfo.fromJson(null), isNull);
      expect(OpMessageInfo.fromJson('x'), isNull);
      expect(OpMessageInfo.fromJson({'status': 'weird'}), isNull);
      expect(OpMessageInfo.fromJson({'status': 'none'}), isNull, reason: 'لا شيء يُقال');
      expect(OpMessageInfo.fromJson({'status': 'none', 'app': {'status': 'read'}})!.app!.status, 'read');
      expect(OpMessageInfo.fromJson({'status': 'failed', 'reason': '  '})!.reason, isNull);
    });

    test('الأسماء: النوع والقناة وحال التطبيق، والسبب بجملته (المختار من المدير بجملته، والتقنيّ جملةٌ عامّة)', () {
      expect(opMessageTypeLabel('payment_confirmation'), 'رسالة التسديد');
      expect(opMessageTypeLabel(null), 'الرسالة');
      expect(opChannelLabel('tg_account'), 'تلغرام');
      expect(opChannelLabel('whatsapp2'), 'واتساب (الرقم الثاني)');
      expect(opAppStatusLabel('read'), 'قُرئت');
      expect(opMessageReasonText('feature_off:subscriber_excluded'), 'المشترك مستثنى من الرسائل');
      expect(opMessageReasonText('feature_off:sendOnExtension'), 'إشعار هذه العمليّة مطفأ');
      expect(opMessageReasonText('notifications_disabled'), 'الإشعارات مطفأة');
      expect(opMessageReasonText('رقم المشترك ليس على واتساب'), 'رقم المشترك ليس على واتساب', reason: 'نصّ الخادم العربيّ كما هو');
      expect(opMessageReasonText(null), 'تعذّر الإرسال');
    });
  });

  group('سجل حركات المشترك', () {
    tearDown(visualTearDown);

    Future<_MsgServer> open(WidgetTester t, VisualDevice d, {double? font, List<Map<String, dynamic>>? rows}) async {
      final server = _MsgServer(await visualSetUp(s1bSasOwner));
      if (rows != null) {
        server.statement
          ..clear()
          ..addAll(rows);
      }
      ApiClient.dio.httpClientAdapter = server;
      await pumpVisual(t, d,
          // خطّ النظام المكبَّر (font) فوق الـNavigator كما يفعل الهاتف
          wrap: font == null
              ? null
              : (child) => Builder(
                  builder: (c) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(font)), child: child)),
          home: (_) => Builder(
              builder: (c) => Scaffold(
                  body: Center(child: TextButton(onPressed: () => showMovementsSheet(c, _sub), child: const Text('افتح'))))));
      await settle(t, seconds: 1);
      await t.tap(find.text('افتح'));
      await settle(t, seconds: 2);
      return server;
    }

    testWidgets('سطرٌ لكلّ حركةٍ لها رسالة: القناة ووقتها ونسخة التطبيق، أو لماذا لم تُرسل — ولا سطر لحركةٍ بلا رسالة', (t) async {
      final server = await open(t, phoneTall);
      final lines = find.byKey(const ValueKey('op-msg-text'));
      expect(lines, findsNWidgets(4), reason: 'إضافة الدين اليدويّة بلا رسالة');
      final texts = [for (final e in lines.evaluate()) ((e.widget as Text).textSpan as TextSpan).toPlainText()];
      expect(texts[0], startsWith('رسالة التفعيل: واتساب ✓'));
      expect(texts[0], contains('التطبيق ✓ قُرئت'));
      expect(texts[1], 'رسالة التسديد: لم تُرسل — ${'sheets.wa_reason_no_phone'.tr()}');
      expect(texts[2], 'رسالة التمديد: لم تُرسل — المشترك مستثنى من الرسائل');
      expect(texts[3], startsWith('رسالة التسديد: تلغرام ✓'));
      expect(texts[3], isNot(contains('التطبيق')), reason: '«لا جهاز» لا يُقال — الرسالة وصلت بتلغرام');
      expect(t.takeException(), isNull);
      await shoot(t, s1bSasOwner, 'op_msg_movements', phoneTall, server.inner as VisualServer);
    });

    // «إشعارات هاتفه متوقّفة» (٢ ديسمبر — الخادم 27fd823: app.off مع الحالة muted)
    final offRows = <Map<String, dynamic>>[
      {
        'id': 951201, 'created_at': '2026-12-01 12:00:00', 'action_type': 'BALANCE_DEDUCT', 'description': 'تسديد دين 10000 د.ع',
        'amount': 10000, 'balance_after': -25000, 'admin_name': 'page2',
        'msg': {
          'type': 'payment_confirmation', 'status': 'sent', 'channels': [{'ch': 'whatsapp', 'at': '2026-12-01T09:00:05.000Z'}],
          'app': {'status': 'muted', 'at': '2026-12-01T09:00:05.000Z', 'read_at': null, 'off': true},
        },
      },
      {
        'id': 951202, 'created_at': '2026-11-30 12:00:00', 'action_type': 'BALANCE_DEDUCT', 'description': 'تسديد دين 5000 د.ع',
        'amount': 5000, 'balance_after': -35000, 'admin_name': 'page2',
        'msg': {
          'type': 'payment_confirmation', 'status': 'failed', 'reason': 'no_phone', 'channels': [],
          'app': {'status': 'muted', 'at': '2026-11-30T09:00:05.000Z', 'read_at': null, 'off': true},
        },
      },
      {
        'id': 951204, 'created_at': '2026-11-28 12:00:00', 'action_type': 'SUBSCRIBER_EXTEND', 'description': 'تمديد يومين',
        'amount': 0, 'admin_name': 'page2',
        'msg': {
          'type': 'extension_notice', 'status': 'sent', 'channels': [{'ch': 'telegram', 'at': '2026-11-28T09:00:04.000Z'}],
          'app': {'status': 'muted', 'at': '2026-11-28T09:00:04.000Z', 'read_at': null},
        },
      },
    ];

    testWidgets('«إشعارات هاتفه متوقّفة»: نسخة التطبيق بلا ✓ («التطبيق — إشعارات هاتفه متوقّفة»)، وكاتم التطبيق «وصلت — كاتم» كما كان', (t) async {
      final server = await open(t, phoneTall, rows: offRows);
      final lines = find.byKey(const ValueKey('op-msg-text'));
      expect(lines, findsNWidgets(3));
      final texts = [for (final e in lines.evaluate()) ((e.widget as Text).textSpan as TextSpan).toPlainText()];
      expect(texts[0], startsWith('رسالة التسديد: واتساب ✓'));
      expect(texts[0], endsWith('  ·  التطبيق — إشعارات هاتفه متوقّفة'));
      expect(texts[1], 'رسالة التسديد: لم تُرسل — ${'sheets.wa_reason_no_phone'.tr()}  ·  التطبيق — إشعارات هاتفه متوقّفة');
      expect(texts[2], endsWith('  ·  التطبيق ✓ وصلت — كاتم'));
      expect(t.takeException(), isNull);
      await shoot(t, s1bSasOwner, 'op_msg_notif_off', phoneTall, server.inner as VisualServer);
    });

    for (final font in [1.0, 1.2]) {
      testWidgets('«إشعارات هاتفه متوقّفة» على 320 بخطّ $font وغامق: السطر كاملاً بلا «…» وداخل الكرت', (t) async {
        const d = VisualDevice('_320_dark', Size(320, 1600), 2, dark: true);
        final server = await open(t, d, font: font, rows: offRows);
        expect(t.takeException(), isNull);
        final lines = find.byKey(const ValueKey('op-msg-text'));
        expect(lines, findsNWidgets(3));
        for (final e in lines.evaluate()) {
          final r = e.renderObject! as RenderParagraph;
          expect(r.didExceedMaxLines, isFalse, reason: r.text.toPlainText());
          final box = t.getRect(find.byWidget(e.widget));
          expect(box.left >= 0 && box.right <= 320, isTrue, reason: '$box');
        }
        await shoot(t, s1bSasOwner, 'op_msg_notif_off${font == 1.0 ? '' : '_font12'}', d, server.inner as VisualServer);
      });
    }

    testWidgets('أضيق هاتفٍ وغامق: السطر يلتفّ داخل الكرت بلا فيض', (t) async {
      final server = await open(t, const VisualDevice('_320_dark', Size(320, 1600), 2, dark: true));
      expect(t.takeException(), isNull);
      final card = t.getRect(find.byKey(const ValueKey('op-msg-line')).first);
      expect(card.right, lessThanOrEqualTo(320));
      expect(_plain(t, find.byKey(const ValueKey('op-msg-text')).first), startsWith('رسالة التفعيل'));
      await shoot(t, s1bSasOwner, 'op_msg_movements', const VisualDevice('_320_dark', Size(320, 1600), 2, dark: true),
          server.inner as VisualServer);
    });
  });
}
