import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/bdcom_epon.dart';
import 'package:rad_mysvcs/api/cisco_api.dart';
import 'package:rad_mysvcs/api/edgeswitch_api.dart';
import 'package:rad_mysvcs/api/mikrotik_api.dart';
import 'package:rad_mysvcs/api/mimosa_api.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/api/ruijie_api.dart';
import 'package:rad_mysvcs/api/ubnt_api.dart';
import 'package:rad_mysvcs/api/vsol_olt_api.dart';
import 'package:rad_mysvcs/core/platform/desktop_layout.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/cisco_live_panel.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/edgeswitch_live_panel.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/mikrotik_live_panel.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/mimosa_live_panel.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/ruijie_live_panel.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/ubnt_live_panel.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/vsol_live_panel.dart';
import 'package:rad_mysvcs/services/device_stats_cache.dart';
import 'package:rad_mysvcs/theme/typography.dart';

import 'support/app_fonts.dart';

/// أرقام بلاطات الملخّص بلوحات الأجهزة كاملةٌ على الهاتف (المالك ٢٩ نوفمبر على عرضي: «اي صلحهن الاثنين»).
///
/// القياس **بخطّ التطبيق الحقيقيّ وبأثقل القيم الواقعيّة** (مئات المشتركين، سرعاتٌ بمئات الميغا، أسماء منافذ BDCOM) على
/// 320–480 بخطّ 100٪ و120٪ وجد أرقاماً لا تُرى كاملة في بلاطات ثلث الشاشة:
///   • مقصوصة بـ«…»: الأولت («1.2 G…» مرور PON، وعدد المشتركين بخطٍّ مكبَّر، و«(جزئيّ)» تقصّ الرقم بكلّ الهواتف)، السويتش
///     («912.5…» حِمل المنافذ، وواط الـPoE)، سسكو (مدّة التشغيل واسم «أعلى منفذ»)، وصلة روجي («-1…»، «125…»، «58…»).
///   • خارجة من بلاطتها (صفٌّ فائض): مايكروتك بلاطة المراوح «4.2K RPM» والـPSU «1/2 FAIL».
///   • منكسرة على سطرين («916.0» ثمّ «M»): رقم «أعلى تحميل/رفع» بمايكروتك و«أعلى منفذ» بسسكو بخطٍّ مكبَّر.
///   • واسم منفذ الصعود بالأولت «TGigaEther…» (يضيع رقم المنفذ).
/// العلاج واحد كرأس اللوحة (live_panel_header_test): الرقم بوحدته يصغران قليلاً معاً حين تضيق البلاطة — سطرٌ واحد كاملٌ
/// داخل بلاطته. وحيث يتّسع لا شيء تغيّر: الحجم نفسه والمكان نفسه.
///
/// ومعه (المالك ٣٠ نوفمبر على العرضين الباقيين: «اي صلحهن الاثنين»):
///   • مدّة «الارتباط» بوصلة روجي كانت تُرسم مقلوبة الأزواج: «45ي 12س» ⇒ «45س12 ي» (تُقرأ 45 ساعة و12 يوماً) — بلاطتها
///     صفٌّ لاتينيّ مفروض (لأجل «-65 dBm») والمدّة نصٌّ عربيّ؛ صارت بفقرةٍ عربيّة داخل الصفّ نفسه.
///   • عنوان رسم «حركة البيانات» بمايكروتك كان «حركة البيا…» على 320 (وعلى 360 بخطٍّ مكبَّر): يتقاسم باقي الصفّ نصفين مع
///     فراغٍ مرن فيُقصّ وبجنبه نصفٌ فارغ؛ صار له الباقي كلّه.
const _widths = <double>[320, 360, 390, 430, 480];
const _scales = <double>[1.0, 1.2];

/// أصغر حجمٍ فعليّ يُقبل لرقمٍ أو اسمٍ بعد التصغير (أصغر نصٍّ بالتطبيق 9.5).
const _minPx = 9.0;

NetworkDevice _device(int id, String brand, {String? model, String protocol = 'snmp', int port = 161}) => NetworkDevice(
      id: id,
      adminId: 'fixture',
      name: 'جهاز',
      type: 'other',
      brand: brand,
      model: model,
      ip: '127.0.0.1',
      port: port,
      apiPort: port,
      protocol: protocol,
      lastStatus: 'online',
      createdAt: DateTime.utc(2026),
    );

void _offline() {
  final old = List<Interceptor>.of(ApiClient.dio.interceptors);
  ApiClient.dio.interceptors.clear();
  ApiClient.dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) => h.reject(DioException(requestOptions: o, error: 'offline fixture'))));
  addTearDown(() {
    ApiClient.dio.interceptors.clear(keepImplyContentTypeInterceptor: false);
    ApiClient.dio.interceptors.addAll(old);
  });
}

/// اللوحة بعرضها الفعليّ على الهاتف: هامش صفحة الجهاز الحقيقيّ (Sp.md = 12) وخطّ التطبيق.
Future<void> _pump(WidgetTester t, Widget panel, {required double width, required double scale}) async {
  t.view.physicalSize = Size(width * 2, 60000);
  t.view.devicePixelRatio = 2;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearAllTestValues);
  await t.pumpWidget(MaterialApp(
    theme: ThemeData(fontFamily: AppType.family),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(12), child: panel))),
    ),
  ));
  await t.pump();
  for (var i = 0; i < 4; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump();
  }
}

/// دورات قراءةٍ حقيقيّة حتى يتحقّق [done] — السرعة فرق قراءتين بساعة اللوحة.
Future<void> _cycles(WidgetTester t, bool Function() done, {int max = 14}) async {
  for (var i = 0; i < max && !done(); i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
    await t.pump(const Duration(seconds: 10));
    await t.pump();
  }
}

Future<void> _unmount(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 12));
}

/// كم صغّر الـFittedBox ابنه (1 = لم يصغّره).
double _fit(RenderFittedBox box) {
  final child = box.child!;
  if (child.size.width == 0) return 1;
  final f = box.size.width / child.size.width;
  return f > 1 ? 1 : f;
}

/// النصوص المطابقة التي فوقها FittedBox (نصوص البلاطات) — الاسم نفسه قد يظهر بصفٍّ آخر تحتها.
List<Element> _fitted(Finder f) => [
      for (final e in f.evaluate())
        if (find.ancestor(of: find.byElementPredicate((x) => x == e), matching: find.byType(FittedBox)).evaluate().isNotEmpty) e,
    ];

/// مستطيل نصّ البلاطة (الذي فوقه FittedBox) — الاسم نفسه قد يتكرّر بقائمة المنافذ تحتها.
Rect _rect(WidgetTester t, Finder f) {
  final e = _fitted(f).single; // مرّةً واحدة — داخل الشرط كان يُحسب لكلّ عنصرٍ بالشجرة (١٥ ثانية للّوحة الكبيرة)
  return t.getRect(find.byElementPredicate((x) => x == e));
}

/// صندوق البلاطة: أقرب حاويةٍ مزخرفة فوق النصّ؛ ومحتواها بعد حشوتها (10) وحدّها (1).
Rect _tileContent(WidgetTester t, Element e) {
  final tile = find.ancestor(of: find.byElementPredicate((x) => x == e), matching: find.byWidgetPredicate((w) => w is Container && w.decoration != null)).first;
  return t.getRect(tile).deflate(10.5);
}

/// [text] كاملٌ بسطرٍ واحد داخل محتوى بلاطته: لا «…»، ولا انكسار على سطرين، وبعد التصغير داخل البلاطة وبحجمٍ يُقرأ.
/// يرجّع نسبة التصغير (1 = بحجمه).
double _whole(WidgetTester t, Finder f, String why, {required double sc, required double base, int count = 1, double minPx = _minPx}) {
  final hits = _fitted(f);
  expect(hits, hasLength(count), reason: '$why: وُجد ${hits.length}');
  var worst = 1.0;
  for (final e in hits) {
    final p = e.renderObject! as RenderParagraph;
    expect(p.didExceedMaxLines, isFalse, reason: '$why: مقصوص بـ«…»');
    expect(p.size.width + 0.5 >= p.getMaxIntrinsicWidth(double.infinity), isTrue, reason: '$why: منكسر على أكثر من سطر');
    final one = find.byElementPredicate((x) => x == e);
    final box = t.renderObject<RenderFittedBox>(find.ancestor(of: one, matching: find.byType(FittedBox)).first);
    final fit = _fit(box);
    final r = t.getRect(one), inside = _tileContent(t, e);
    expect(r.left >= inside.left - 0.5 && r.right <= inside.right + 0.5, isTrue, reason: '$why: $r خارج محتوى بلاطته $inside');
    expect(fit * sc * base >= minPx, isTrue, reason: '$why: صغيرٌ لا يُقرأ (${(fit * sc * base).toStringAsFixed(1)} بكسل، التصغير ${(fit * 100).round()}٪)');
    if (fit < worst) worst = fit;
  }
  return worst;
}

/// لا رقم قصير مقصوص أو منكسر في اللوحة كلّها (حارسٌ عامّ فوق القوائم المسمّاة).
void _noBrokenNumber(WidgetTester t, String why) {
  final numberLike = RegExp(r'^[-+−]?\d[\d.,:/]*\s?[A-Za-zء-ي%°]{0,5}(\s\d+[A-Za-zء-ي]{1,2})?$');
  for (final e in find.byType(RichText).evaluate()) {
    final p = e.renderObject;
    if (p is! RenderParagraph) continue;
    final text = p.text.toPlainText();
    if (text.length > 12 || !numberLike.hasMatch(text)) continue;
    expect(p.didExceedMaxLines, isFalse, reason: '$why: «$text» مقصوص');
    expect(p.size.width + 0.5 >= p.getMaxIntrinsicWidth(double.infinity), isTrue, reason: '$why: «$text» منكسر على سطرين');
  }
}

void _clean(WidgetTester t, double w, double sc) => expect(t.takeException(), isNull, reason: 'لا فيضان في اللوحة (${w.toInt()} × $sc)');

/// حروف الفقرة بترتيب رسمها من اليسار إلى اليمين — كما تراها العين لا كما كُتبت.
String _drawn(RenderParagraph p) {
  final text = p.text.toPlainText();
  final at = <(double, String)>[];
  for (var i = 0; i < text.length; i++) {
    final boxes = p.getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + 1));
    if (boxes.isNotEmpty) at.add((boxes.first.left, text[i]));
  }
  at.sort((a, b) => a.$1.compareTo(b.$1));
  return at.map((e) => e.$2).join();
}

/// رسم مدّةٍ عربيّة («45ي 12س») حين تُقرأ صحيحةً من اليمين: مقاطعها (رقم، وحدة، فراغ) بعكس ترتيب كتابتها وأرقام كلّ مقطعٍ
/// كما هي — «س12 ي45» من اليسار، فتقرؤها العين من اليمين «45ي» ثمّ «12س».
String _arabicDrawn(String s) => RegExp(r'\d+|\D').allMatches(s).map((m) => m[0]!).toList().reversed.join();

// ── الأولت: لقطتان بختمَي وقتهما (المعدّل من الختمين) ─────────────────────────────────────────────────────────────────
final _t0 = DateTime(2026, 11, 29, 9);
int _bytes(double mbps) => (mbps * 1e6 / 8 * 10).round(); // عشر ثوانٍ بين اللقطتين

/// أولت BDCOM بـ16 منفذ PON و130 مشتركاً (118 متّصلاً) ومرورٍ مجموعه 1.2 Gbps؛ [partial]: عدّاد منفذٍ رجع للوراء ⇒ «جزئيّ».
VsolOltStats _oltStats({required bool second, bool partial = false}) {
  final k = second ? 1 : 0;
  return VsolOltStats(
    sysName: 'OLT-NORTH',
    sysDescr: 'BDCOM P3616-2TE',
    rxAt: _t0.add(Duration(seconds: 10 * k)),
    txAt: _t0.add(Duration(seconds: 10 * k)),
    chassis: const BdcomChassis(cpuPct: 12, boxTempC: 47, ramBytes: 512 * 1024 * 1024),
    uplinks: [
      VsolUplink(index: 33, name: 'TGigaEthernet0/1', up: true, speedMbps: 10000, rxBytes: 9000000 + k * _bytes(912.5), txBytes: 2000000 + k * _bytes(131.4)),
      VsolUplink(index: 34, name: 'GigaEthernet0/2', up: true, speedMbps: 1000, rxBytes: 9000000 + k * _bytes(480), txBytes: 2000000 + k * _bytes(31)),
      const VsolUplink(index: 35, name: 'GigaEthernet0/3', up: false, speedMbps: 0, rxBytes: 0, txBytes: 0),
    ],
    ponPorts: [
      for (var p = 1; p <= 16; p++)
        VsolPonPort(
          index: 40 + p,
          slot: 0,
          port: p,
          up: p != 16,
          rxBytes: (partial && p == 2) ? 9000000 - k * 5000 : 1000000 + k * _bytes(9.7),
          txBytes: 5000000 + k * _bytes(68.3),
          onuTotal: 64,
          onuOnline: 61,
        ),
    ],
    onus: [
      for (var i = 0; i < 130; i++)
        VsolOnu(
          ifIndex: 97 + i,
          slot: 0,
          ponPort: 1 + i % 16,
          onuId: 1 + i ~/ 16,
          online: i % 11 != 0,
          mac: '02:00:00:00:00:${i.toRadixString(16).padLeft(2, '0')}',
          speedMbps: 1000,
          rxBytes: 500000 + k * _bytes(9.4),
          txBytes: 700000 + k * _bytes(87.5),
        ),
    ],
  );
}

Future<void> _oltPanel(WidgetTester t, int id, {required double width, required double scale, bool partial = false}) async {
  _offline();
  NetworkDevicesApi.debugSeedCredentials(id, {'community': 'public'}, DateTime.now());
  DeviceStatsCache.instance.putRaw(id, _oltStats(second: false, partial: partial));
  VsolOltApi.debugFetch = () async => _oltStats(second: true, partial: partial);
  addTearDown(() => VsolOltApi.debugFetch = null);
  await _pump(t, VsolLivePanel(device: _device(id, 'bdcom', model: 'P3616-2TE')), width: width, scale: scale);
  for (var i = 0; i < 40 && find.textContaining('87.5 Mbps').evaluate().isEmpty; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await t.pump();
  }
}

void main() {
  setUpAll(loadAppFonts);
  var id = 99009000;

  group('الأولت', () {
    for (final w in _widths) {
      for (final sc in _scales) {
        testWidgets('أرقام البلاطات الثلاث وعناوينها كاملة — ${w.toInt()} × $sc', (t) async {
          await _oltPanel(t, ++id, width: w, scale: sc);
          _clean(t, w, sc);
          _noBrokenNumber(t, 'الأولت');
          final fits = [
            _whole(t, find.text('118'), 'المتّصلون', sc: sc, base: 17),
            _whole(t, find.text('/130'), 'عدد المشتركين', sc: sc, base: 11),
            _whole(t, find.text('15'), 'منافذ PON العاملة', sc: sc, base: 17),
            _whole(t, find.text('/16'), 'عدد منافذ PON', sc: sc, base: 11),
            // كانت «1.2 G…» على 320، وعلى 360–390 بخطٍّ مكبَّر
            _whole(t, find.text('1.2 Gbps'), 'مرور PON', sc: sc, base: 17),
            for (final title in ['المشتركون', 'منافذ PON', 'مرور PON']) _whole(t, find.text(title), 'عنوان «$title»', sc: sc, base: 10.5),
          ];
          // الرقم ووحدته بسطرٍ واحد
          expect(t.getRect(find.text('/130')).overlaps(t.getRect(find.text('118'))), isFalse);
          expect((t.getCenter(find.text('/130')).dy - t.getCenter(find.text('118')).dy).abs(), lessThan(6), reason: 'الوحدة بسطر رقمها');
          if (w >= 430 && sc == 1.0) {
            // حيث يتّسع لا شيء تغيّر: بلا تصغير، والرقم عند يسار البلاطة (اتّجاهٌ لاتينيٌّ مفروض) كما كان
            expect(fits.every((f) => f > 0.999), isTrue, reason: 'لا تصغير حين يتّسع: $fits');
            final e = _fitted(find.text('118')).single;
            expect(t.getRect(find.text('118')).left, moreOrLessEquals(_tileContent(t, e).left - 0.5, epsilon: 1.5), reason: 'الرقم عند يسار البلاطة');
          }
          if (w == 320) expect(fits[4], lessThan(0.999), reason: 'على 320 «1.2 Gbps» أعرض من البلاطة — الفحص على حالةٍ تضيق فعلاً');
          await _unmount(t);
        });

        testWidgets('«جزئيّ» بحجم الوحدة بجانب الرقم — الرقم كاملٌ ومقروء — ${w.toInt()} × $sc', (t) async {
          await _oltPanel(t, ++id, width: w, scale: sc, partial: true);
          _clean(t, w, sc);
          // كان الرقم يُقصّ «1.2 G…» بكلّ الهواتف حتى 480 لأنّ «(جزئيّ)» بحجمه
          final fit = _whole(t, find.text('1.2 Gbps'), 'مرور PON الجزئيّ', sc: sc, base: 17);
          final note = find.text(' (جزئيّ)');
          expect(_fitted(note), hasLength(1), reason: '«(جزئيّ)» نصٌّ بجانب الرقم لا جزءٌ منه');
          final np = t.renderObject<RenderParagraph>(note);
          expect(np.didExceedMaxLines, isFalse);
          expect(np.text.style!.fontSize, AppType.muted().fontSize, reason: 'بحجم الوحدة');
          final n = t.getRect(note), v = t.getRect(find.text('1.2 Gbps'));
          expect(n.left >= v.right - 0.5, isTrue, reason: '«(جزئيّ)» بعد الرقم: $v ثمّ $n');
          expect(n.right <= _tileContent(t, _fitted(note).single).right + 0.5, isTrue, reason: '«(جزئيّ)» داخل البلاطة');
          if (w == 480 && sc == 1.0) expect(fit, greaterThan(0.999), reason: 'على 480 يتّسع الرقم و«(جزئيّ)» بلا تصغير');
          await _unmount(t);
        });

        testWidgets('اسم منفذ الصعود كاملٌ برقمه — ${w.toInt()} × $sc', (t) async {
          await _oltPanel(t, ++id, width: w, scale: sc);
          _clean(t, w, sc);
          // كان «TGigaEther…» على 320 (و360 بخطٍّ مكبَّر) و«GigaEthern…» على 320 بخطٍّ مكبَّر — يضيع رقم المنفذ
          final fits = [
            for (final name in ['TGigaEthernet0/1', 'GigaEthernet0/2', 'GigaEthernet0/3']) _whole(t, find.text(name), 'منفذ الصعود $name', sc: sc, base: 13),
          ];
          // الاسم يمين ترافيكه وبينهما فاصل — حين يملأ مكانه (مصغَّراً) كان يلاصقه
          final name = t.getRect(find.text('TGigaEthernet0/1'));
          final row = find.ancestor(of: find.text('TGigaEthernet0/1'), matching: find.byType(Row)).first;
          for (final s in ['▼ وارد', '▲ صادر', '10000M']) {
            final r = t.getRect(find.descendant(of: row, matching: find.text(s)));
            expect(r.right <= name.left - 3.5, isTrue, reason: 'فاصلٌ بين الاسم $name و«$s» $r');
          }
          if (w >= 390 && sc == 1.0) expect(fits.every((f) => f > 0.999), isTrue, reason: 'لا تصغير حين يتّسع: $fits');
          if (w == 320) expect(fits.first, lessThan(0.999), reason: 'على 320 الاسم أعرض من مكانه');
          await _unmount(t);
        });
      }
    }
  });

  group('السويتش (EdgeSwitch)', () {
    Future<void> panel(WidgetTester t, {required double width, required double scale}) async {
      _offline();
      final dev = ++id;
      final s = EdgeSwitchStats(
        model: 'ES-48-750W',
        hostname: 'ES-CORE',
        firmware: '1.9.3',
        cpuPercent: 100,
        ramPercent: 100,
        temperatureC: 68,
        ports: [
          for (var i = 1; i <= 52; i++)
            EdgeSwitchPort(
              id: '0/$i',
              enabled: true,
              plugged: i <= 48,
              speed: 1000,
              poe: i <= 24 ? 'active' : 'off',
              poeWatts: i <= 24 ? 15.4 : 0,
              rxRate: i == 1 ? 600000000 : 0,
              txRate: i == 1 ? 312500000 : 0,
            ),
        ],
      );
      DeviceStatsCache.instance.putRaw(dev, s);
      EdgeSwitchApi.debugFetch = () async => s;
      addTearDown(() => EdgeSwitchApi.debugFetch = null);
      NetworkDevicesApi.debugSeedCredentials(dev, {'user': 'ubnt', 'pass': 'x'}, DateTime.now());
      await _pump(t, EdgeSwitchLivePanel(device: _device(dev, 'ubnt', model: 'EdgeSwitch 48', protocol: 'ssh', port: 22)), width: width, scale: scale);
    }

    for (final w in _widths) {
      for (final sc in _scales) {
        testWidgets('«حِمل المنافذ» وواط الـPoE وعدد المنافذ والحرارة كاملة — ${w.toInt()} × $sc', (t) async {
          await panel(t, width: w, scale: sc);
          _clean(t, w, sc);
          _noBrokenNumber(t, 'السويتش');
          final fits = [
            // كانت «912.5…» على 320، وعلى 360–390 بخطٍّ مكبَّر
            _whole(t, find.text('912.5Mb'), 'حِمل المنافذ', sc: sc, base: 17),
            // كانت «369…» على 320 بخطٍّ مكبَّر
            _whole(t, find.text('369.6'), 'واط الـPoE', sc: sc, base: 17),
            _whole(t, find.text('W'), 'وحدة الـPoE', sc: sc, base: 11),
            _whole(t, find.text('48'), 'المنافذ العاملة', sc: sc, base: 17),
            _whole(t, find.text('/52'), 'عدد المنافذ', sc: sc, base: 11),
            _whole(t, find.text('68'), 'الحرارة', sc: sc, base: 17),
          ];
          expect((t.getCenter(find.text('W')).dy - t.getCenter(find.text('369.6')).dy).abs(), lessThan(6), reason: 'الوحدة بسطر رقمها');
          if (w >= 430 && sc == 1.0) {
            expect(fits.every((f) => f > 0.999), isTrue, reason: 'لا تصغير حين يتّسع: $fits');
            // الرقم عند بداية البلاطة (يمينها) كما كان
            final e = _fitted(find.text('912.5Mb')).single;
            expect(t.getRect(find.text('912.5Mb')).right, moreOrLessEquals(_tileContent(t, e).right + 0.5, epsilon: 1.5), reason: 'الرقم عند يمين البلاطة');
          }
          if (w == 320) expect(fits.first, lessThan(0.999), reason: 'على 320 «912.5Mb» أعرض من البلاطة');
          await _unmount(t);
        });
      }
    }
  });

  group('سسكو', () {
    Future<void> panel(WidgetTester t, {required double width, required double scale}) async {
      _offline();
      final dev = ++id;
      final s = CiscoStats(
        model: 'WS-C2960X-48TS-L',
        hostname: 'SW-CORE',
        cpuPercent: 100,
        uptime: const Duration(days: 6, hours: 23, minutes: 59),
        memory: const CiscoMemory(totalBytes: 1000, usedBytes: 1000, freeBytes: 0),
        ifaces: [
          for (var i = 1; i <= 48; i++)
            CiscoInterface(
              name: 'GigabitEthernet1/0/$i',
              shortName: 'Gi1/0/$i',
              up: i <= 44,
              speedMbps: 1000,
              rxBps: i == 44 ? 912500000 : 1000,
              txBps: i == 43 ? 640200000 : 1000,
            ),
        ],
      );
      DeviceStatsCache.instance.putRaw(dev, s);
      CiscoApi.debugFetch = () async => s;
      addTearDown(() => CiscoApi.debugFetch = null);
      NetworkDevicesApi.debugSeedCredentials(dev, {'user': 'admin', 'pass': 'x'}, DateTime.now());
      await _pump(t, CiscoLivePanel(device: _device(dev, 'cisco', protocol: 'ssh', port: 22)), width: width, scale: scale);
    }

    for (final w in _widths) {
      for (final sc in _scales) {
        testWidgets('مدّة التشغيل و«أعلى منفذ» باسمه ورقمه كاملة — ${w.toInt()} × $sc', (t) async {
          await panel(t, width: w, scale: sc);
          _clean(t, w, sc);
          _noBrokenNumber(t, 'سسكو');
          final fits = [
            // كانت «6d 2…» على 320 بخطٍّ مكبَّر
            _whole(t, find.text('6d 23h'), 'مدّة التشغيل', sc: sc, base: 17),
            // كان الرقم ينكسر على سطرين («640.2» ثمّ «M») على 320 بخطٍّ مكبَّر
            _whole(t, find.text('912.5M'), 'أعلى منفذٍ وارداً', sc: sc, base: 17),
            _whole(t, find.text('640.2M'), 'أعلى منفذٍ صادراً', sc: sc, base: 17),
            // كان الاسم «Gi1/0/…» على 320 بخطٍّ مكبَّر
            _whole(t, find.text('Gi1/0/44'), 'اسم أعلى منفذٍ وارداً', sc: sc, base: 12.5),
            _whole(t, find.text('Gi1/0/43'), 'اسم أعلى منفذٍ صادراً', sc: sc, base: 12.5),
            _whole(t, find.text('44'), 'المنافذ العاملة', sc: sc, base: 17),
            _whole(t, find.text('/48'), 'عدد المنافذ', sc: sc, base: 11),
          ];
          // الاسم فوق رقمه لا عليه
          expect(_rect(t, find.text('Gi1/0/43')).bottom <= _rect(t, find.text('640.2M')).top + 1.5, isTrue, reason: 'اسم المنفذ فوق رقمه');
          if (w >= 430 && sc == 1.0) expect(fits.every((f) => f > 0.999), isTrue, reason: 'لا تصغير حين يتّسع: $fits');
          if (w == 320 && sc == 1.2) expect(fits[2], lessThan(0.999), reason: 'على 320 بخطٍّ مكبَّر الرقم أعرض من البلاطة');
          await _unmount(t);
        });
      }
    }
  });

  group('مايكروتك', () {
    /// عدّادات تكبر مع الوقت الحقيقيّ بمعدّلٍ ثابت — اللوحة تحسب السرعة من ساعتها فتخرج قريبةً منه (تسعمئة ونيّف ميغا).
    Future<void> panel(
      WidgetTester t,
      String power, {
      required double width,
      required double scale,
      double rx = 912.5,
      double tx = 950.4,
      bool desk = false,
      bool Function()? ready,
    }) async {
      _offline();
      final dev = ++id;
      final sw = Stopwatch()..start();
      int at(double mbps) => 1000000 + (sw.elapsedMicroseconds * mbps / 8).round();
      MikrotikStats mk() => MikrotikStats(
            cpuLoad: 100,
            memUsedPercent: 100,
            memTotalBytes: 64 << 20,
            memFreeBytes: 0,
            uptime: '9w4d3h12m5s',
            version: '7.16.1',
            boardName: 'CCR2116',
            architectureName: 'arm64',
            cpuCount: 16,
            cpuFrequencyMhz: 2000,
            temperature: 68,
            voltage: power == 'voltage' ? 24.6 : null,
            psus: power == 'psu'
                ? const [MikrotikHealthItem(name: 'psu1', valueStr: 'ok', isOk: true), MikrotikHealthItem(name: 'psu2', valueStr: 'fail', isOk: false)]
                : const [],
            fans: power == 'fans'
                ? const [MikrotikHealthItem(name: 'fan1', valueStr: '8540 RPM', intValue: 8540), MikrotikHealthItem(name: 'fan2', valueStr: '8540 RPM', intValue: 8540)]
                : const [],
            interfaces: [
              MikrotikInterface(name: 'sfp1', type: 'ether', running: true, disabled: false, rxBytes: at(rx), txBytes: at(131.4)),
              MikrotikInterface(name: 'ether1', type: 'ether', running: true, disabled: false, rxBytes: at(80.1), txBytes: at(tx)),
            ],
            pppActiveCount: 0,
            cpuKnown: true,
          );
      DeviceStatsCache.instance.putRaw(dev, mk());
      MikrotikApi.debugFetch = () async => mk();
      addTearDown(() => MikrotikApi.debugFetch = null);
      NetworkDevicesApi.debugSeedCredentials(dev, {'user': 'admin', 'pass': 'x'}, DateTime.now());
      final Widget live = MikrotikLivePanel(device: _device(dev, 'mikrotik', protocol: 'api', port: 8728));
      await _pump(t, desk ? DesktopScope(child: live) : live, width: width, scale: scale);
      await _cycles(t, ready ?? () => find.text('يُحسب…').evaluate().isEmpty && _fitted(find.textContaining(_rate)).length == 2);
    }

    /// رقاقتا الرسم على الهاتف بأعرض شكلٍ ممكن: مئات الميغا («↓ 480.4M») — وما فوق 10G تتجاهله اللوحة قراءةً خاطئة.
    final chip = RegExp(r'^[↓↑] \d{3}\.\dM$');
    List<Element> chips() => find.textContaining(chip).evaluate().toList();
    Rect chipBox(WidgetTester t, Element e) => t.getRect(find.ancestor(of: find.byElementPredicate((x) => x == e), matching: find.byType(Container)).first);

    for (final w in _widths) {
      for (final sc in _scales) {
        testWidgets('بلاطة الطاقة بأشكالها الثلاثة داخل بلاطتها — ${w.toInt()} × $sc', (t) async {
          // فولتيّة (CCR1009…)
          await panel(t, 'voltage', width: w, scale: sc);
          _clean(t, w, sc);
          _noBrokenNumber(t, 'مايكروتك');
          final fits = [
            _whole(t, find.text('24.6'), 'الفولتيّة', sc: sc, base: 17),
            _whole(t, find.text('V'), 'وحدة الفولتيّة', sc: sc, base: 11),
            _whole(t, find.text('68'), 'الحرارة', sc: sc, base: 17),
            _whole(t, find.text('°C'), 'وحدة الحرارة', sc: sc, base: 11),
          ];
          if (w >= 430 && sc == 1.0) {
            expect(fits.every((f) => f > 0.999), isTrue, reason: 'لا تصغير حين يتّسع: $fits');
            final e = _fitted(find.text('24.6')).single;
            expect(t.getRect(find.text('24.6')).right, moreOrLessEquals(_tileContent(t, e).right + 0.5, epsilon: 1.5), reason: 'الرقم عند يمين البلاطة');
          }
          await _unmount(t);
          // مزوّدا طاقةٍ أحدهما معطّل (CCR2116) — «1/2 FAIL» كانت تخرج من البلاطة على 320 بخطٍّ مكبَّر
          await panel(t, 'psu', width: w, scale: sc);
          _clean(t, w, sc);
          _whole(t, find.text('1/2'), 'الـPSU', sc: sc, base: 17);
          _whole(t, find.text('FAIL'), 'حال الـPSU', sc: sc, base: 11);
          await _unmount(t);
          // مراوح — «8.5K RPM» كانت تخرج من البلاطة على 320 (وعلى 360 بخطٍّ مكبَّر)
          await panel(t, 'fans', width: w, scale: sc);
          _clean(t, w, sc);
          final fan = _whole(t, find.text('8.5K'), 'سرعة المراوح', sc: sc, base: 17);
          _whole(t, find.text('RPM'), 'وحدة المراوح', sc: sc, base: 11);
          expect((t.getCenter(find.text('RPM')).dy - t.getCenter(find.text('8.5K')).dy).abs(), lessThan(6), reason: 'الوحدة بسطر رقمها');
          if (w == 320 && sc == 1.2) expect(fan, lessThan(0.999), reason: 'على 320 بخطٍّ مكبَّر «8.5K RPM» أعرض من البلاطة');
          await _unmount(t);
        });

        testWidgets('رقما «أعلى تحميل» و«أعلى رفع» بسطرٍ واحد — ${w.toInt()} × $sc', (t) async {
          await panel(t, 'voltage', width: w, scale: sc);
          _clean(t, w, sc);
          // كانا ينكسران على سطرين («916.0» ثمّ «M») على 320 بخطٍّ مكبَّر
          final fit = _whole(t, find.textContaining(_rate), 'أعلى تحميل / رفع', sc: sc, base: 17, count: 2);
          if (w >= 390 && sc == 1.0) expect(fit, greaterThan(0.999), reason: 'لا تصغير حين يتّسع');
          if (w == 320 && sc == 1.2) expect(fit, lessThan(0.999), reason: 'على 320 بخطٍّ مكبَّر الرقم أعرض من البلاطة');
          await _unmount(t);
        });

        // كان «حركة البيا…» على 320 (وعلى 360 بخطٍّ مكبَّر): Flexible مع Spacer يتقاسمان باقي الصفّ نصفين
        testWidgets('عنوان رسم «حركة البيانات» كاملٌ بجنب رقاقتَيه — ${w.toInt()} × $sc', (t) async {
          await panel(t, 'voltage', width: w, scale: sc, rx: 400, tx: 300, ready: () => chips().length == 2);
          _clean(t, w, sc);
          expect(chips(), hasLength(2), reason: 'الرقاقتان بأعرض شكلهما (مئات الميغا)');
          final title = find.text('حركة البيانات');
          expect(title, findsOneWidget);
          final p = t.renderObject<RenderParagraph>(title);
          expect(p.didExceedMaxLines, isFalse, reason: 'العنوان مقصوص بـ«…»');
          expect(p.size.width + 0.5 >= p.getMaxIntrinsicWidth(double.infinity), isTrue, reason: 'العنوان منكسر على سطرين');
          final boxes = find.ancestor(of: title, matching: find.byType(FittedBox)).evaluate();
          final fit = boxes.isEmpty ? 1.0 : _fit(boxes.first.renderObject! as RenderFittedBox);
          expect(fit * sc * 11 >= _minPx, isTrue, reason: 'العنوان صغيرٌ لا يُقرأ (${(fit * sc * 11).toStringAsFixed(1)} بكسل)');
          if (w == 320 && sc == 1.2) {
            // أضيق شاشة بخطٍّ مكبَّر وبأعرض رقاقتين: ينقص العنوانَ أقلّ من بكسل فيصغر بقدره
            expect(fit, greaterThan(0.95), reason: 'يصغر بقدر ما ينقصه لا أكثر (${(fit * 100).toStringAsFixed(1)}٪)');
          } else {
            expect(fit, greaterThan(0.999), reason: 'لا تصغير حين يتّسع — وله الآن باقي الصفّ كلّه (${(fit * 100).toStringAsFixed(1)}٪)');
          }
          // المكان كما كان: العنوان بعد الأيقونة (14 + 6) من أوّل الصفّ، والرقاقتان بآخره، وكلّها بسطرٍ واحد
          final row = t.getRect(find.ancestor(of: title, matching: find.byType(Row)).first), at = t.getRect(title);
          final cb = [for (final e in chips()) chipBox(t, e)];
          final chipsLeft = cb.fold<double>(double.infinity, (m, r) => r.left < m ? r.left : m);
          final chipsRight = cb.fold<double>(double.negativeInfinity, (m, r) => r.right > m ? r.right : m);
          expect(row.right - at.right, moreOrLessEquals(20, epsilon: 1), reason: 'العنوان بعد أيقونته مباشرةً: $at في $row');
          expect(chipsLeft, moreOrLessEquals(row.left, epsilon: 0.6), reason: 'الرقاقتان بآخر الصفّ: $cb في $row');
          expect(at.left - chipsRight >= 5.9, isTrue, reason: 'العنوان لا يلاصق الرقاقة ولا يدخل تحتها: $at والرقاقة تنتهي عند $chipsRight');
          for (final r in cb) {
            expect((r.center.dy - at.center.dy).abs(), lessThan(4), reason: 'الرقاقة بسطر العنوان');
          }
          await _unmount(t);
        });
      }
    }

    // الحاسبة بالصفّ نفسه: العنوان وشرحه («أعلى واجهةٍ في كلّ لحظة · آخر …») بما بقي من الصفّ كلّه — على لوحةٍ ضيّقة (نافذة
    // 900–1100 بشريطها الجانبيّ) كان الشرح يُقصّ وبجنبه نصف الصفّ فارغاً؛ وعلى الواسعة لا شيء تغيّر.
    for (final w in const <double>[820, 1280]) {
      testWidgets('على الحاسبة عنوان الرسم وشرحه كاملان بمكانهما — ${w.toInt()}', (t) async {
        await panel(t, 'voltage', width: w, scale: 1.0, rx: 400, tx: 300, desk: true, ready: () => find.text('التحميل').evaluate().isNotEmpty && find.textContaining('تُجمع القراءات').evaluate().isEmpty);
        _clean(t, w, 1.0);
        final head = find.byWidgetPredicate((x) => x is RichText && x.text.toPlainText().startsWith('حركة البيانات'));
        expect(head, findsOneWidget);
        final p = t.renderObject<RenderParagraph>(head);
        expect(p.text.toPlainText(), contains('أعلى واجهةٍ في كلّ لحظة'));
        expect(p.didExceedMaxLines, isFalse, reason: 'الشرح مقصوص بـ«…» وبجنبه فراغ');
        // النصّ يبدأ من يمين مكانه (بعد الأيقونة 16 + 6)، ومكانه ينتهي قبل رقاقة «التحميل» بفاصلها
        final row = t.getRect(find.ancestor(of: head, matching: find.byType(Row)).first), at = t.getRect(head);
        expect(row.right - at.right, moreOrLessEquals(22, epsilon: 1), reason: 'العنوان بعد أيقونته: $at في $row');
        expect(p.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 1)).first.right, moreOrLessEquals(p.size.width, epsilon: 1), reason: 'أوّل العنوان عند يمين مكانه');
        final pill = t.getRect(find.ancestor(of: find.text('التحميل'), matching: find.byType(Container)).first);
        expect(at.left - pill.right, moreOrLessEquals(6, epsilon: 0.6), reason: 'مكان العنوان يمتدّ حتى الرقاقة: $at والرقاقة $pill');
        expect((pill.center.dy - at.center.dy).abs(), lessThan(6), reason: 'الرقاقة بسطر العنوان');
        await _unmount(t);
      });
    }
  });

  group('وصلة روجي اللاسلكيّة', () {
    Future<void> panel(WidgetTester t, {required double width, required double scale, int activeSeconds = 86400 * 45 + 3600 * 12}) async {
      _offline();
      final dev = ++id;
      final s = RuijieStats(
        sysName: 'EST',
        cpuPercent: 100,
        memPercent: 100,
        ifaces: const [RuijieInterface(index: 1, name: 'LAN0', operUp: true, speedMbps: 1000, rxBytes: 1, txBytes: 1)],
        link: RuijieWirelessLink(ssid: '@Ruijie-s1234', band: '5G', signalDbm: -65, noiseDbm: -102, activeSeconds: activeSeconds, rxRateMbps: 866, channel: 164, freqMhz: 5820, txRateMbps: 866, distanceM: 12500),
        bridgeRole: 'cpe',
      );
      DeviceStatsCache.instance.putRaw(dev, s);
      RuijieApi.debugFetch = () async => s;
      addTearDown(() => RuijieApi.debugFetch = null);
      NetworkDevicesApi.debugSeedCredentials(dev, {'community': 'public'}, DateTime.now());
      await _pump(t, RuijieLivePanel(device: _device(dev, 'ruijie', model: 'RG-EST350')), width: width, scale: scale);
    }

    for (final w in _widths) {
      for (final sc in _scales) {
        testWidgets('الإشارة والضجيج والتردّد والمسافة ومدّة الارتباط كاملة — ${w.toInt()} × $sc', (t) async {
          await panel(t, width: w, scale: sc);
          _clean(t, w, sc);
          _noBrokenNumber(t, 'روجي');
          final fits = [
            // كانت «-1…» و«125…» و«58…» و«45ي…» على 320 (وبعضها حتى 390 بخطٍّ مكبَّر)
            _whole(t, find.text('-65'), 'الإشارة', sc: sc, base: 16),
            _whole(t, find.text('-102'), 'الضجيج', sc: sc, base: 16),
            _whole(t, find.text('5820'), 'التردّد', sc: sc, base: 16),
            _whole(t, find.text('12500'), 'المسافة', sc: sc, base: 16),
            _whole(t, find.text('45ي 12س'), 'مدّة الارتباط', sc: sc, base: 16),
            _whole(t, find.text('dBm'), 'وحدة الإشارة والضجيج', sc: sc, base: 11, count: 2, minPx: 7.5),
            _whole(t, find.text('MHz'), 'وحدة التردّد', sc: sc, base: 11, minPx: 7.5),
          ];
          expect((t.getCenter(find.text('MHz')).dy - t.getCenter(find.text('5820')).dy).abs(), lessThan(6), reason: 'الوحدة بسطر رقمها');
          // الإشارة السالبة يسار رقمها والوحدة بعده (اتّجاهٌ لاتينيّ) كما كان
          expect(t.getRect(find.text('MHz')).left >= t.getRect(find.text('5820')).right - 0.5, isTrue);
          // العناوين: الكلمة تصغر قليلاً، وما بين قوسين ينزل تحتها حين لا يتّسع — كان «التردّد (…» حتى على 430
          for (final title in ['الإشارة', 'الضجيج', 'SNR', 'التردّد', '(ق 164)', 'المسافة', 'الارتباط']) {
            _whole(t, find.text(title), 'عنوان «$title»', sc: sc, base: 10.5, minPx: 8.5);
          }
          final head = t.getRect(find.text('التردّد')), tail = t.getRect(find.text('(ق 164)'));
          expect(head.overlaps(tail), isFalse, reason: 'العنوان $head وقوسه $tail');
          if (w == 480 && sc == 1.0) {
            expect(fits.every((f) => f > 0.999), isTrue, reason: 'لا تصغير حين يتّسع: $fits');
            expect((head.center.dy - tail.center.dy).abs(), lessThan(1), reason: 'حين يتّسع: العنوان وقوسه بسطرٍ واحد');
            expect(tail.right <= head.left, isTrue, reason: 'القوس بعد الكلمة (يسارها)');
            final e = _fitted(find.text('-102')).single;
            expect(t.getRect(find.text('-102')).left, moreOrLessEquals(_tileContent(t, e).left - 0.5, epsilon: 1.5), reason: 'الرقم عند يسار البلاطة');
          }
          if (w == 320) {
            expect(tail.top >= head.bottom - 0.5, isTrue, reason: 'على 320 القوس تحت الكلمة');
            expect(fits[1], lessThan(0.999), reason: 'على 320 «-102 dBm» أعرض من البلاطة');
          }
          await _unmount(t);
        });
      }
    }

    // كانت «45ي 12س» تُرسم «45س12 ي»: الفقرة اللاتينيّة تُبقي أوّل رقمٍ بمكانه وتقلب ما بعده، فيلتصق كلّ رقمٍ بوحدة غيره
    // ويُقرأ «45 ساعة و12 يوماً» — والمشغّل يقرأ المدّة ليعرف متى انقطعت الوصلة آخر مرّة.
    for (final w in const <double>[320, 480]) {
      for (final sc in _scales) {
        testWidgets('مدّة الارتباط تُقرأ بترتيبها: الأكبر ثمّ الأصغر وكلّ رقمٍ مع وحدته — ${w.toInt()} × $sc', (t) async {
          for (final (secs, text) in const [(86400 * 45 + 3600 * 12, '45ي 12س'), (3600 * 3 + 60 * 20, '3س 20د'), (60 * 15, '15د')]) {
            await panel(t, width: w, scale: sc, activeSeconds: secs);
            _clean(t, w, sc);
            final value = _fitted(find.text(text)).single;
            final drawn = _drawn(value.renderObject! as RenderParagraph);
            expect(drawn, _arabicDrawn(text), reason: '«$text» تُرسم من اليسار «$drawn»');
            // مكانها بالبلاطة كما كان: عند يسارها كأخواتها (الصفّ ما زال لاتينيّاً)
            final at = t.getRect(find.byElementPredicate((x) => x == value));
            expect(at.left, moreOrLessEquals(_tileContent(t, value).left - 0.5, epsilon: 1.5), reason: 'المدّة عند يسار بلاطتها كبقيّة القيم');
            // وبقيّة القيم لاتينيّة كما هي: الإشارة السالبة يسار رقمها (علّة فرض الاتّجاه اللاتينيّ)
            expect(_drawn(_fitted(find.text('-65')).single.renderObject! as RenderParagraph), '-65');
            expect(_drawn(_fitted(find.text('-102')).single.renderObject! as RenderParagraph), '-102');
            await _unmount(t);
          }
        });
      }
    }
  });

  group('بقيّة اللوحات بأثقل قيمها', () {
    for (final w in _widths) {
      for (final sc in _scales) {
        testWidgets('يوبيكويتي وميموزا: لا فيضان ولا رقم مقصوص — ${w.toInt()} × $sc', (t) async {
          _offline();
          var dev = ++id;
          const u = UbntStats(
            host: UbntHost(hostname: 'RM5', devmodel: 'Rocket M5', fwversion: 'XM.v6.3.6', uptime: 86400 * 6 + 3600 * 23, cpuload: 100, temperature: 72),
            wireless: UbntWireless(essid: 'Sector-North', mode: 'ap-ptmp', signal: -65, noise: -95, ccq: 100, txRate: 300, rxRate: 300, channel: 149, frequency: 5745, distance: 12500, chanbw: 40),
            interfaces: [UbntInterface(ifname: 'eth0', hwaddr: 'F0:9F:C2:9C:36:24', enabled: true, plugged: true, rxBytes: 100, txBytes: 100)],
            memTotalKb: 29616,
            memFreeKb: 10316,
            memBuffersKb: 2400,
          );
          DeviceStatsCache.instance.putRaw(dev, u);
          UbntApi.debugFetch = () async => u;
          addTearDown(() => UbntApi.debugFetch = null);
          NetworkDevicesApi.debugSeedCredentials(dev, {'user': 'u', 'pass': 'p'}, DateTime.now());
          await _pump(t, UbntLivePanel(device: _device(dev, 'ubnt', model: 'Rocket M5', protocol: 'ssh', port: 22)), width: w, scale: sc);
          _clean(t, w, sc);
          _noBrokenNumber(t, 'يوبيكويتي');
          _whole(t, find.text('6d 23h'), 'Uptime', sc: sc, base: 15);
          _whole(t, find.text('72'), 'الحرارة', sc: sc, base: 18);
          await _unmount(t);

          dev = ++id;
          const m = MimosaStats(
            sysName: 'B5',
            deviceName: 'B5c-North',
            sysUptimeSec: 86400 * 45,
            linkUptimeSec: 86400 * 6,
            temperatureC: 52.5,
            phyRxRateMbps: 1560,
            phyTxRateMbps: 1300,
            perRxRatePct: 100,
            perTxRatePct: 12.3,
            totalRxPowerDbm: -54.2,
            targetRxPowerDbm: -50,
          );
          DeviceStatsCache.instance.putRaw(dev, m);
          MimosaApi.debugFetch = () async => m;
          addTearDown(() => MimosaApi.debugFetch = null);
          NetworkDevicesApi.debugSeedCredentials(dev, {'community': 'public'}, DateTime.now());
          await _pump(t, MimosaLivePanel(device: _device(dev, 'mimosa', model: 'B5c')), width: w, scale: sc);
          _clean(t, w, sc);
          _noBrokenNumber(t, 'ميموزا');
          expect(find.text('1560'), findsOneWidget);
          expect(find.text('100.0'), findsOneWidget);
          await _unmount(t);
        });
      }
    }
  });
}

/// سرعةٌ بمئات الميغا كما تكتبها بلاطة مايكروتك («912.5M») — أعرض شكلٍ معتاد.
final _rate = RegExp(r'^9\d\d\.\dM$');
