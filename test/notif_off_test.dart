// «إشعارات هاتفه متوقّفة» (٢ ديسمبر ٢٠٢٦ — المالك: «سوي الاقتراح»، الخادم 27fd823): الوكيل يرى أنّ إشعارات تطبيق المشترك متوقّفة
// بدل «وصل» —
//  ١ النماذج: reach.app_off بحالة القنوات، notif_off (ضمن muted) بحالة الحملة، وapp.off بسطر رسالة العمليّة؛ خادمٌ أقدم ⇒ كما كان
//  ٢ «قناة الإرسال»: سطرٌ تحت الشرح حين يمرّ الاختيار بالتطبيق وحده («N من اللي عدهم التطبيق إشعارات هاتفهم متوقّفة…»)
//  ٣ الحملات: «كاتم» و«إشعاراتهم متوقّفة» مفصولان، والمتوقّفون بلون التنبيه
//  ٤ سطر الرسالة تحت الحركة: «التطبيق — إشعارات هاتفه متوقّفة» بلا ✓ وبلون التنبيه، بلا قصٍّ على 320 بخطّ 1.2
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/broadcast_api.dart';
import 'package:rad_mysvcs/screens/broadcast/broadcast_campaigns_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/op_message_line.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:rad_mysvcs/widgets/delivery_channels.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'visual_perm/visual_perm_harness.dart';

const _offLine = 'من اللي عدهم التطبيق إشعارات هاتفهم متوقّفة — يوصلهم بالصندوق بلا إشعار';

class _Api implements HttpClientAdapter {
  _Api(this.campaigns);
  final List<Map<String, dynamic>> campaigns;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    Object data = {'success': true};
    if (o.uri.path.endsWith('/api/whatsapp/broadcasts/5') && o.method == 'GET') data = {'success': true, 'campaigns': campaigns};
    return ResponseBody.fromString(jsonEncode(data), 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _camp(String id, Map<String, dynamic> app, String sample) => {
      'batch_id': id, 'sample': sample, 'total': 0, 'sent': 0, 'pending': 0, 'processing': 0, 'failed': 0, 'cancelled': 0,
      'paused': false, 'telegram': 0, 'created_at': '2026-12-01 21:00:00', 'app_only': true, 'app': app,
    };

Widget _host(Widget child, {double width = 390, double scale = 1}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: Size(width, 800), textScaler: TextScaler.linear(scale)),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: Align(alignment: Alignment.topCenter, child: SizedBox(width: width, child: Padding(padding: const EdgeInsets.all(16), child: child)))),
        ),
      ),
    );

String _plainOf(WidgetTester t, Finder f) => (t.widget<Text>(f).textSpan as TextSpan).toPlainText();

void main() {
  setUpAll(visualSetUpAll);

  group('١ النماذج', () {
    test('حالة القنوات: reach.app_off عددٌ موجب وحده؛ غائبٌ أو صفر أو غريب ⇒ 0 (خادمٌ أقدم كما كان)', () {
      BroadcastChannelsInfo info(Object? off) => BroadcastChannelsInfo.fromJson({
            'success': true,
            'app': {'enabled': true},
            'reach': {'telegram': 4, 'app': 9, if (off != null) 'app_off': off},
            'locks': {},
          });
      expect(info(3).appOff, 3);
      expect(info('2').appOff, 2);
      for (final v in [null, 0, -4, 'x']) {
        expect(info(v).appOff, 0, reason: '$v');
      }
      expect(info(3).reach[DeliveryChannel.app], 9, reason: 'العدد الأصليّ كما هو');
      expect(BroadcastChannelsInfo.fromJson({'success': true}).appOff, 0);
    });

    test('حالة الحملة: notif_off ضمن muted — «كاتم» = الباقي؛ بلا الحقل كما كان؛ وعدٌّ غريب لا يقلبه سالباً', () {
      AppCampaignStats st(Map<String, dynamic> extra) => AppCampaignStats.fromJson(
          {'total': 9, 'sent': 4, 'opened': 2, 'no_device': 0, 'muted': 5, 'failed': 0, 'pending': 0, 'no_app': 3, ...extra});
      expect([st({'notif_off': 3}).muted, st({'notif_off': 3}).notifOff, st({'notif_off': 3}).quiet], [5, 3, 2]);
      expect([st({}).notifOff, st({}).quiet], [0, 5], reason: 'خادمٌ أقدم');
      expect([st({'notif_off': 9}).notifOff, st({'notif_off': 9}).quiet], [5, 0], reason: 'لا يزيد على muted');
      expect([st({'notif_off': -2}).notifOff, st({'notif_off': -2}).quiet], [0, 5]);
      expect([st({'notif_off': 'x'}).notifOff, st({'muted': 0, 'notif_off': 2}).notifOff], [0, 0]);
    });

    test('رسالة العمليّة: app.off مع muted وحدها ⇒ appOff؛ غيرها (وصلت/قُرئت/كاتم بلا off) كما كان', () {
      OpMessageInfo m(Map<String, dynamic> app) => OpMessageInfo.fromJson({'type': 'payment_confirmation', 'status': 'sent', 'channels': [], 'app': app})!;
      expect(m({'status': 'muted', 'at': '2026-12-01T09:00:05Z', 'read_at': null, 'off': true}).appOff, isTrue);
      expect(m({'status': 'muted', 'at': '2026-12-01T09:00:05Z', 'read_at': null}).appOff, isFalse, reason: 'كاتمٌ من داخل التطبيق / خادمٌ أقدم');
      expect(m({'status': 'muted', 'off': 'true'}).appOff, isFalse, reason: 'صحّ منطقيّة وحدها');
      expect(m({'status': 'sent', 'off': true}).appOff, isFalse);
      expect(m({'status': 'read', 'read_at': '2026-12-01T10:00:00Z', 'off': true}).appOff, isFalse);
      expect(opAppStatusLabel('muted', off: true), 'إشعارات هاتفه متوقّفة');
      expect(opAppStatusLabel('muted'), 'وصلت — كاتم');
      expect(opAppStatusLabel('sent', off: true), 'وصلت');
    });
  });

  group('٢ قناة الإرسال', () {
    Future<void> pump(WidgetTester t, DeliveryChoice v,
        {int off = 2, List<DeliveryChannel> available = DeliveryChannel.values, Map<DeliveryChannel, ChannelLock> locks = const {},
        double width = 390, double scale = 1}) async {
      await t.binding.setSurfaceSize(Size(width, 800));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(_host(
          DeliveryChannelsPicker(value: v, onChanged: (_) {}, reach: const {DeliveryChannel.app: 5}, appOff: off, available: available, locks: locks),
          width: width, scale: scale));
      await t.pump();
    }

    final line = find.byKey(const ValueKey('channel-app-off'));

    testWidgets('«تلقائي» أو اختيارٌ فيه التطبيق ⇒ السطر بنصّه ولون التنبيه؛ واتساب/تلغرام وحدهما ⇒ لا سطر', (t) async {
      await pump(t, const DeliveryChoice.auto());
      expect(t.widget<Text>(line).data, '2 $_offLine');
      expect(t.widget<Text>(line).style!.color, AppColors.warning);
      await pump(t, const DeliveryChoice.only({DeliveryChannel.whatsapp}));
      expect(line, findsNothing);
      await pump(t, const DeliveryChoice.only({DeliveryChannel.whatsapp, DeliveryChannel.telegram}));
      expect(line, findsNothing);
      await pump(t, const DeliveryChoice.only({DeliveryChannel.whatsapp, DeliveryChannel.app}));
      expect(t.widget<Text>(line).data, '2 $_offLine');
      await pump(t, const DeliveryChoice.only({DeliveryChannel.app}), off: 17);
      expect(t.widget<Text>(line).data, '17 $_offLine');
    });

    testWidgets('لا أحد متوقّف، أو التطبيق غير متاحٍ للحساب، أو مقفول (تبليغه جارٍ) ⇒ لا سطر', (t) async {
      await pump(t, const DeliveryChoice.auto(), off: 0);
      expect(line, findsNothing);
      await pump(t, const DeliveryChoice.auto(), available: const [DeliveryChannel.whatsapp, DeliveryChannel.telegram]);
      expect(line, findsNothing);
      await pump(t, const DeliveryChoice.auto(), locks: const {DeliveryChannel.app: ChannelLock(sent: 3, total: 9)});
      expect(line, findsNothing);
      expect(find.byKey(const ValueKey('channel-lock-app')), findsOneWidget);
    });

    for (final (w, s) in [(320.0, 1.2), (320.0, 1.0), (360.0, 1.3), (480.0, 1.2)]) {
      testWidgets('على ${w.toInt()}×$s: السطر كاملاً داخل الشاشة بلا فيض', (t) async {
        await pump(t, const DeliveryChoice.auto(), off: 128, width: w, scale: s);
        expect(t.takeException(), isNull);
        final r = t.renderObject<RenderParagraph>(line);
        expect(r.didExceedMaxLines, isFalse);
        final box = t.getRect(line);
        expect(box.left >= 16 - 0.5 && box.right <= w - 16 + 0.5, isTrue, reason: '$box');
        expect(r.text.toPlainText(), '128 $_offLine');
      });
    }
  });

  group('٣ الحملات', () {
    late _Api api;
    setUp(() {
      FlutterSecureStorage.setMockInitialValues({'auth.token': 't', 'auth.admin_id': '5'});
      SharedPreferences.setMockInitialValues({});
      api = _Api([
        _camp('bc_new', {'total': 9, 'sent': 4, 'opened': 2, 'no_device': 0, 'muted': 5, 'failed': 0, 'pending': 0, 'no_app': 3, 'notif_off': 3},
            'صيانة الليلة'),
        _camp('bc_old', {'total': 9, 'sent': 4, 'opened': 2, 'no_device': 0, 'muted': 5, 'failed': 0, 'pending': 0, 'no_app': 3}, 'عرض الشهر'),
      ]);
      ApiClient.dio.httpClientAdapter = api;
      final interceptors = List<Interceptor>.of(ApiClient.dio.interceptors);
      ApiClient.dio.interceptors.clear();
      addTearDown(() => ApiClient.dio.interceptors
        ..clear(keepImplyContentTypeInterceptor: false)
        ..addAll(interceptors));
    });

    Future<void> pump(WidgetTester t, {double width = 390, double scale = 1}) async {
      await t.binding.setSurfaceSize(Size(width, 1400));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(EasyLocalization(
        supportedLocales: const [Locale('ar')],
        path: 'assets/translations',
        startLocale: const Locale('ar'),
        fallbackLocale: const Locale('ar'),
        saveLocale: false,
        child: MaterialApp(
          locale: const Locale('ar'),
          builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
          home: const Directionality(textDirection: TextDirection.rtl, child: BroadcastCampaignsScreen()),
        ),
      ));
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 40));
      }
    }

    /// أجزاء سطر حالة التطبيق («4 وصل» …) بترتيبها، مع لون عدّها.
    List<(String, Color?)> stats(WidgetTester t) {
      final out = <(String, Color?)>[];
      for (final e in find.byType(RichText).evaluate()) {
        var span = (e.widget as RichText).text;
        // Text.rich يلفّ ما أُعطي بجذرٍ له ابنٌ واحد
        if (span is TextSpan && span.text == null && span.children?.length == 1 && span.children!.single is TextSpan) span = span.children!.single;
        if (span is! TextSpan || span.children == null || span.children!.length != 2) continue;
        final a = span.children![0] as TextSpan;
        final b = span.children![1] as TextSpan;
        if (!RegExp(r'^\d+ $').hasMatch(a.text ?? '')) continue;
        out.add(('${a.text}${b.text}', a.style?.color));
      }
      return out;
    }

    testWidgets('الخادم الجديد: «كاتم 2» و«إشعاراتهم متوقّفة 3» بلون التنبيه (لا «كاتم 5»)؛ والأقدم «كاتم 5» كما كان', (t) async {
      await pump(t);
      final s = stats(t);
      final texts = s.map((x) => x.$1).toList();
      expect(texts, ['4 وصل', '2 انفتح', '3 بلا تطبيق', '2 كاتم', '3 إشعاراتهم متوقّفة', '4 وصل', '2 انفتح', '3 بلا تطبيق', '5 كاتم']);
      expect(s[4].$2, AppColors.warning);
      expect(s[3].$2, AppColors.textLow);
      expect(find.text('9/9'), findsNWidgets(2), reason: 'التقدّم يشملهم (دُفع لهم)');
      expect(t.takeException(), isNull);
    });

    for (final (w, s) in [(320.0, 1.2), (360.0, 1.3)]) {
      testWidgets('على ${w.toInt()}×$s: أجزاء الحالة داخل البطاقة بلا فيض', (t) async {
        await pump(t, width: w, scale: s);
        expect(t.takeException(), isNull);
        var seen = 0;
        for (final e in find.byType(RichText).evaluate()) {
          final span = (e.widget as RichText).text;
          if (!span.toPlainText().contains('إشعاراتهم متوقّفة')) continue;
          seen += 1;
          final box = t.getRect(find.byWidget(e.widget));
          expect(box.left >= 0 && box.right <= w, isTrue, reason: '$box');
          expect((e.renderObject! as RenderParagraph).didExceedMaxLines, isFalse);
          expect(span.toPlainText(), '3 إشعاراتهم متوقّفة');
        }
        expect(seen, 1, reason: 'الجزء معروض');
      });
    }
  });

  group('٤ سطر الرسالة', () {
    final at = DateTime.utc(2026, 12, 1, 9, 0, 5);
    OpMessageInfo info({String status = 'sent', String? reason, bool off = true, String app = 'muted', bool wa = true}) => OpMessageInfo(
          type: 'payment_confirmation',
          status: status,
          reason: reason,
          channels: wa && status == 'sent' ? [(ch: 'whatsapp', at: at)] : const [],
          app: (status: app, at: at, readAt: null),
          appOff: off,
        );
    final text = find.byKey(const ValueKey('op-msg-text'));
    Color? colorOf(WidgetTester t, String part) {
      final root = t.widget<Text>(text).textSpan! as TextSpan;
      for (final c in root.children!) {
        if (c is TextSpan && (c.text ?? '').contains(part)) return c.style?.color;
      }
      return null;
    }

    testWidgets('دُفعت وإشعارات هاتفه متوقّفة ⇒ «التطبيق — إشعارات هاتفه متوقّفة» بلا ✓ وبلون التنبيه؛ والقناة الأخرى كما هي', (t) async {
      await t.pumpWidget(_host(OpMessageLine(info: info())));
      expect(_plainOf(t, text), startsWith('رسالة التسديد: واتساب ✓'));
      expect(_plainOf(t, text), endsWith('  ·  التطبيق — إشعارات هاتفه متوقّفة'));
      expect(colorOf(t, 'إشعارات هاتفه متوقّفة'), AppColors.warning);
      expect(colorOf(t, 'واتساب ✓'), AppColors.success);
      // التطبيق وحده
      await t.pumpWidget(_host(OpMessageLine(info: info(status: 'none'))));
      expect(_plainOf(t, text), 'رسالة التسديد: التطبيق — إشعارات هاتفه متوقّفة');
    });

    testWidgets('كاتمٌ من داخل التطبيق (أو خادمٌ أقدم) ⇒ «التطبيق ✓ وصلت — كاتم» بالأخضر كما كان', (t) async {
      await t.pumpWidget(_host(OpMessageLine(info: info(off: false))));
      expect(_plainOf(t, text), endsWith('  ·  التطبيق ✓ وصلت — كاتم'));
      expect(colorOf(t, 'وصلت — كاتم'), AppColors.success);
      await t.pumpWidget(_host(OpMessageLine(info: info(off: false, app: 'sent'))));
      expect(_plainOf(t, text), endsWith('  ·  التطبيق ✓ وصلت'));
    });

    for (final (w, s) in [(320.0, 1.2), (320.0, 1.0), (360.0, 1.3)]) {
      testWidgets('أطول سطر على ${w.toInt()}×$s (داخل كرت الحركة): كاملاً بلا «…»', (t) async {
        // عرض النصّ داخل كرت الحركة بالسجلّ: الشاشة − حشوة الورقة والكرت والأيقونة ≈ 96
        await t.pumpWidget(_host(
            SizedBox(width: w - 96, child: OpMessageLine(info: info(status: 'failed', reason: 'لا يوجد رقم هاتف للمشترك'))),
            width: w, scale: s));
        expect(t.takeException(), isNull);
        final r = t.renderObject<RenderParagraph>(text);
        expect(r.didExceedMaxLines, isFalse, reason: 'لا قصّ');
        expect(_plainOf(t, text), 'رسالة التسديد: لم تُرسل — لا يوجد رقم هاتف للمشترك  ·  التطبيق — إشعارات هاتفه متوقّفة');
      });
    }
  });
}
