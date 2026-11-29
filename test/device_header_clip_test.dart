// رأس صفحة الجهاز بلا نصٍّ مقصوص (٢٩ نوفمبر — المالك: «صلحه»): كان على 320 بخطّ 120٪ يُقصّ اسم الجهاز في شريط العنوان
// («السكتر…»)، والطراز («BaseBo…»)، وعنوانا بلاطتَي البنغ («الأدنى/الأقـ…» و«فقدان الـ…»). القاعدة: لا نصّ يُقصّ 320–480 × 1.2.
// - الاسم: في الشريط بحجمه حين يسعه (كما كان)، وإلّا أصغر قليلاً أو على سطرين، وإلّا رأساً لبطاقة الهويّة كاملاً.
// - النوع والطراز: على سطرٍ حين يسعهما، وإلّا الطراز تحت النوع.
// - عناوين البلاطات: تصغر قليلاً ليسعها سطرها، والبلاطات الثلاث بارتفاعٍ واحد.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/device_reach.dart';
import 'package:rad_mysvcs/api/mikrotik_api.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/core/platform/app_platform.dart';
import 'package:rad_mysvcs/core/platform/desktop_layout.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/network_device_details_screen.dart';
import 'package:rad_mysvcs/services/device_read_health.dart';
import 'package:rad_mysvcs/theme/typography.dart';

import 'visual_perm/visual_perm_harness.dart';

class _Api implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    Object data = {'success': true, 'data': []};
    if (o.uri.path.endsWith('/credentials')) {
      data = {'success': true, 'credentials': {'user': 'admin', 'pass': 'x'}};
    }
    return ResponseBody.fromString(jsonEncode(data), 200, headers: {Headers.contentTypeHeader: ['application/json']});
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _device({
  String name = 'السكتر الاول',
  String type = 'sector',
  String? model = 'BaseBox 5',
  String? location,
}) =>
    {
      'id': 7,
      'admin_id': '2',
      'name': name,
      'type': type,
      'brand': 'mikrotik',
      'model': model,
      'ip': '10.70.241.2',
      'port': 80,
      'api_port': 8728,
      'protocol': 'api',
      'has_credentials': 1,
      'last_status': 'online',
      'last_response_ms': 14,
      'location': location,
      'created_at': '2026-10-01T00:00:00Z',
    };

const _hero = ValueKey('device-hero');
const _tiles = ValueKey('device-ping-stats');
const _nameBar = ValueKey('device-name-bar');
const _nameHero = ValueKey('device-name-hero');
const _model = ValueKey('device-model');

void main() {
  setUpAll(visualSetUpAll);

  Future<void> setUpNet(WidgetTester t) async {
    await visualSetUp(s1bSasOwner);
    ApiClient.dio.httpClientAdapter = _Api();
    NetworkDevicesApi.invalidateCredentialsCache();
    DeviceReadHealth.instance.debugReset();
    DeviceReach.resetForTest();
    NetworkDevicesApi.debugIcmpUsable = false;
    NetworkDevicesApi.debugService = (_) async => (status: 'online', responseMs: 14, packetLoss: 0.0);
    DeviceReach.debugConnect = (host, port, timeout) async => (port: port, reply: PortReply.open, ms: 6);
    MikrotikApi.debugFetch = () async => throw MikrotikException('اسم المستخدم أو كلمة المرور خاطئة', code: 'auth');
    addTearDown(() async {
      MikrotikApi.debugFetch = null;
      NetworkDevicesApi.debugIcmpUsable = null;
      NetworkDevicesApi.debugService = null;
      DeviceReach.resetForTest();
      DeviceReadHealth.instance.debugReset();
      await visualTearDown();
    });
  }

  Future<void> pumpScreen(WidgetTester t, Map<String, Object?> json, {double w = 390, double scale = 1.0, bool dark = false}) async {
    t.view.physicalSize = Size(w, 1600) * 2;
    t.view.devicePixelRatio = 2;
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: AppType.family, brightness: dark ? Brightness.dark : Brightness.light),
      home: Directionality(textDirection: TextDirection.rtl, child: NetworkDeviceDetailsScreen(device: NetworkDevice.fromJson(json))),
    ));
    // نبضة «متّصل» حركةٌ دائمة — لا pumpAndSettle
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> finishScreen(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
  }

  /// النصوص المقصوصة (بـ«…» أو بسطرٍ زائد) تحت [scope].
  List<String> clipped(Finder scope) => [
        for (final e in find.descendant(of: scope, matching: find.byType(RichText)).evaluate())
          if (e.renderObject case final RenderParagraph p when p.didExceedMaxLines) p.text.toPlainText(),
      ];

  /// نصٌّ داخل FittedBox: كم صغُر (1 = بحجمه).
  double fittedScale(WidgetTester t, Finder text) {
    final box = find.ancestor(of: text, matching: find.byType(FittedBox)).first;
    final natural = t.getSize(text).width;
    final drawn = t.getSize(box).width;
    return natural <= drawn ? 1.0 : drawn / natural;
  }

  group('اسم الجهاز في شريط العنوان', () {
    const style = TextStyle(fontSize: 22, height: 1.27);

    ({double scale, int lines})? fit(String name, double width, {double ambient = 1.0, double height = 56}) =>
        NetworkDeviceDetailsScreen.fitTitle(name,
            style: style, ambient: ambient, direction: TextDirection.rtl, maxWidth: width, maxHeight: height);

    test('أوّل عرضٍ يسعه: سطرٌ بحجمه، ثمّ أصغر، ثمّ سطران — وإلّا null (يُعرض ببطاقة الهويّة)', () {
      final tp = TextPainter(text: const TextSpan(text: 'السكتر الاول', style: style), textDirection: TextDirection.rtl)..layout();
      final natural = tp.width;
      tp.dispose();
      expect(fit('السكتر الاول', natural + 1), (scale: 1.0, lines: 1));
      expect(fit('السكتر الاول', natural * 0.95), (scale: 0.92, lines: 1), reason: 'أصغر قليلاً على سطره');
      expect(fit('السكتر الاول', natural * 0.78), (scale: 0.76, lines: 1), reason: 'سطرٌ واحد حتى ثلاثة أرباع الحجم');
      expect(fit('السكتر الاول', natural * 0.6), (scale: 0.84, lines: 2), reason: 'ثمّ سطران');
      expect(fit('السكتر الاول', natural * 0.2), isNull, reason: 'لا يسعه الشريط بحجمٍ مقروء');
      expect(fit('السكتر الاول', 0), isNull);
      // الخطّ المكبَّر يدخل الحساب: ما يسعه سطرُه بـ1.0 يصغر ليسعه بـ1.2
      expect(fit('السكتر الاول', natural + 1, ambient: 1.2), (scale: 0.76, lines: 1));
      // سطران أطول من ارتفاع الشريط لا يُقبلان: يُجرَّب الأصغر
      expect(fit('السكتر الاول', natural * 0.6, ambient: 1.2, height: 54), (scale: 0.76, lines: 2));
      expect(fit('السكتر الاول', natural * 0.6, ambient: 1.2, height: 40), isNull, reason: 'ولا سطران في شريطٍ قصير');
    });

    testWidgets('يسعه الشريط ⇒ فيه بحجمه كما كان، ولا يتكرّر في البطاقة', (t) async {
      await setUpNet(t);
      await pumpScreen(t, _device());
      expect(t.takeException(), isNull);
      final bar = t.widget<Text>(find.byKey(_nameBar));
      expect(bar.data, 'السكتر الاول');
      expect(bar.maxLines, 1);
      expect(bar.textScaler, const TextScaler.linear(1.0), reason: 'بحجمه — لا تصغير حين يتّسع');
      expect(find.byKey(_nameHero), findsNothing);
      expect(clipped(find.byType(AppBar)), isEmpty);
      await finishScreen(t);
    });

    testWidgets('اسمٌ طويل على شاشةٍ ضيّقة بخطٍّ مكبَّر ⇒ كاملاً رأساً لبطاقة الهويّة، والشريط بلا «…»', (t) async {
      await setUpNet(t);
      const long = 'سكتر برج الحسينيّة الشماليّ 120 درجة — الواجهة الغربيّة';
      await pumpScreen(t, _device(name: long), w: 320, scale: 1.2);
      expect(t.takeException(), isNull);
      expect(find.byKey(_nameBar), findsNothing, reason: 'لا يسعه الشريط');
      expect(t.widget<Text>(find.byKey(_nameHero)).data, long);
      expect(clipped(find.byType(AppBar)), isEmpty);
      expect(clipped(find.byKey(_hero)), isEmpty);
      // الأزرار باقيةٌ بمكانها
      expect(find.byTooltip('إعادة تشغيل الجهاز'), findsOneWidget);
      await finishScreen(t);
      // والاسم نفسه على شاشةٍ واسعة يرجع للشريط
      await pumpScreen(t, _device(name: 'سكتر برج الحسينيّة'), w: 480);
      expect(find.byKey(_nameBar), findsOneWidget);
      expect(find.byKey(_nameHero), findsNothing);
      await finishScreen(t);
    });
  });

  testWidgets('الحاسبة: رأس الصفحة باسم الجهاز كما كان (لا شريط الموبايل)', (t) async {
    await setUpNet(t);
    AppPlatform.debugIsDesktop = true;
    addTearDown(() => AppPlatform.debugIsDesktop = null);
    t.view.physicalSize = const Size(1260, 860) * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: AppType.family),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: DesktopScope(child: NetworkDeviceDetailsScreen(device: NetworkDevice.fromJson(_device(name: 'سكتر الحاسبة')))),
      ),
    ));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(t.takeException(), isNull);
    expect(find.byType(AppBar), findsNothing, reason: 'رأس الحاسبة لا شريط الموبايل');
    expect(find.byKey(_nameBar), findsNothing);
    expect(find.byKey(_nameHero), findsNothing);
    expect(find.textContaining('سكتر الحاسبة'), findsWidgets, reason: 'العنوان في رأس الحاسبة');
    await finishScreen(t);
  });

  testWidgets('🚨 لا نصّ يُقصّ برأس الصفحة: 320–480 × خطّ 1.0 و1.2 × فاتح وداكن — أسماء وطُرُز ومواقع قصيرة وطويلة', (t) async {
    await setUpNet(t);
    final devices = <(String, Map<String, Object?>)>[
      ('قصير', _device()),
      ('اسم طويل', _device(name: 'سكتر برج الشهداء الجنوبيّ الجديد')),
      ('طراز طويل', _device(name: 'Rocket-North-120', model: 'Rocket Prism 5AC Gen2 (RP-5AC-Gen2)', location: 'برج الحيّ العسكريّ — سطح بناية البلديّة، الطابق الرابع، قرب خزّان الماء')),
      ('بلا طراز', _device(model: null, type: 'link')),
    ];
    for (final w in [320.0, 360.0, 390.0, 430.0, 480.0]) {
      for (final scale in [1.0, 1.2]) {
        for (final (tag, json) in devices) {
          final dark = w == 360.0 || w == 430.0;
          final where = '$tag @$w ×$scale${dark ? ' داكن' : ''}';
          await pumpScreen(t, json, w: w, scale: scale, dark: dark);
          expect(t.takeException(), isNull, reason: where);
          expect(clipped(find.byType(AppBar)), isEmpty, reason: 'الشريط — $where');
          expect(clipped(find.byKey(_hero)), isEmpty, reason: 'بطاقة الهويّة — $where');
          expect(clipped(find.byKey(_tiles)), isEmpty, reason: 'بلاطات البنغ — $where');
          // الاسم ظاهرٌ كاملاً مرّةً واحدة: في الشريط أو رأس البطاقة
          final name = json['name']! as String;
          final inBar = find.byKey(_nameBar).evaluate().length;
          final inHero = find.byKey(_nameHero).evaluate().length;
          expect(inBar + inHero, 1, reason: 'الاسم — $where');
          expect(t.widget<Text>(find.byKey(inBar == 1 ? _nameBar : _nameHero)).data, name, reason: where);
          // كلّ نصوص الرأس داخل حدود الشاشة
          for (final scope in [find.byKey(_hero), find.byKey(_tiles)]) {
            for (final e in find.descendant(of: scope, matching: find.byType(RichText)).evaluate()) {
              final r = t.getRect(find.byWidget(e.widget));
              expect(r.left >= -0.5 && r.right <= w + 0.5, isTrue, reason: '«${(e.widget as RichText).text.toPlainText()}» خارج الشاشة — $where');
            }
          }
          await finishScreen(t);
        }
      }
    }
  });

  testWidgets('بلاطات البنغ على 320 بخطّ 120٪: العناوين الثلاثة كاملة وتبقى مقروءة، والبلاطات بارتفاعٍ واحد', (t) async {
    await setUpNet(t);
    await pumpScreen(t, _device(), w: 320, scale: 1.2);
    final tiles = find.byKey(_tiles);
    for (final label in ['المتوسّط', 'الأدنى/الأقصى', 'فقدان الحزم']) {
      final f = find.descendant(of: tiles, matching: find.text(label));
      expect(f, findsOneWidget, reason: label);
      expect(fittedScale(t, f), greaterThanOrEqualTo(0.7), reason: '«$label» لا يصغر لحدٍّ لا يُقرأ');
    }
    // سطر العنوان بارتفاعٍ واحد في الثلاث (العنوان المصغَّر لا يقصّر سطره)، والبلاطات متساوية — عدا أقلّ من بكسل قديم من
    // سطر الوحدة («ms» تحت خطّ الرقم) في البلاطة التي لها وحدة.
    final labelRows = <double>{};
    final cards = <double>[];
    for (final label in ['المتوسّط', 'الأدنى/الأقصى', 'فقدان الحزم']) {
      final f = find.descendant(of: tiles, matching: find.text(label));
      labelRows.add(t.getSize(find.ancestor(of: f, matching: find.byType(Row)).first).height);
      cards.add(t.getSize(find.ancestor(of: f, matching: find.byType(Container)).first).height);
    }
    expect(labelRows.length, 1, reason: 'سطر العنوان: $labelRows');
    expect(cards.reduce((a, b) => a > b ? a : b) - cards.reduce((a, b) => a < b ? a : b), lessThan(1.0), reason: 'البلاطات: $cards');
    await finishScreen(t);
    // وعلى العرض العاديّ بحجمها كاملاً
    await pumpScreen(t, _device());
    for (final label in ['المتوسّط', 'الأدنى/الأقصى', 'فقدان الحزم']) {
      expect(fittedScale(t, find.descendant(of: find.byKey(_tiles), matching: find.text(label))), 1.0, reason: label);
    }
    await finishScreen(t);
  });

  testWidgets('النوع والطراز: على سطرٍ حين يسعهما، وإلّا الطراز تحت النوع — بلا «…»', (t) async {
    await setUpNet(t);
    await pumpScreen(t, _device());
    var type = t.getRect(find.descendant(of: find.byKey(_hero), matching: find.text('سكترات')));
    var model = t.getRect(find.byKey(_model));
    expect((model.center.dy - type.center.dy).abs() < 4, isTrue, reason: 'سطرٌ واحد على العرض العاديّ');
    expect(find.descendant(of: find.byKey(_hero), matching: find.text(' • ')), findsOneWidget);
    await finishScreen(t);

    await pumpScreen(t, _device(model: 'Rocket Prism 5AC Gen2 (RP-5AC-Gen2)'), w: 320, scale: 1.2);
    expect(t.takeException(), isNull);
    type = t.getRect(find.descendant(of: find.byKey(_hero), matching: find.text('سكترات')));
    model = t.getRect(find.byKey(_model));
    expect(model.top >= type.bottom - 1, isTrue, reason: 'الطراز تحت النوع');
    expect(find.descendant(of: find.byKey(_hero), matching: find.text(' • ')), findsNothing, reason: 'لا نقطة معلّقة بآخر السطر');
    expect(t.widget<Text>(find.byKey(_model)).data, 'Rocket Prism 5AC Gen2 (RP-5AC-Gen2)');
    expect(clipped(find.byKey(_hero)), isEmpty);
    await finishScreen(t);
  });
}
