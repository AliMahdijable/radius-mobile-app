import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/cisco_api.dart';
import 'package:rad_mysvcs/api/edgeswitch_api.dart';
import 'package:rad_mysvcs/api/mikrotik_api.dart';
import 'package:rad_mysvcs/api/mimosa_api.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/api/ruijie_api.dart';
import 'package:rad_mysvcs/api/ubnt_api.dart';
import 'package:rad_mysvcs/api/ubnt_udapi.dart';
import 'package:rad_mysvcs/api/vsol_olt_api.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/airfiber60_live_panel.dart';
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
import 'support/ubnt_gen3_fixtures.dart';

/// رأس اللوحة الحيّة على الهاتف لا يفيض ولا يُقصّ (المالك ٢٩ نوفمبر على عرضي: «وصلح السطر»).
///
/// سطر «● مباشر · كل Ns • آخر: HH:MM:SS» كان Row بلا طفلٍ مرن يتقاسم الرأس مع زرَّي التحديث والإيقاف: على 320 بخطّ 120٪ يفيض
/// 15 بكسلاً في مايكروتك والأولت وسسكو والسويتش. والقياس **بخطّ التطبيق الحقيقيّ** (الخطّ الافتراضيّ للاختبار يجعل كلّ حرفٍ
/// مربّعاً فتكذب العروض) كشف ثلاثة صفوفٍ أخرى بالصفحات نفسها: عنوان «حِمل المنافذ» بالسويتش (يفيض عن ثلث 320 حتى بالخطّ
/// العاديّ، وعن ثلث 360 بخطٍّ مكبَّر)، وعنوانا «أعلى منفذ» بسسكو، وقيمة «Uptime» بيوبيكويتي («1h 23m»).
///
/// العلاج واحد: السطر يصغر قليلاً حين يضيق عنه مكانه (FittedBox.scaleDown) — لا التفاف يغيّر ارتفاع الرأس كلّ ثانيةٍ مع
/// أرقام الساعة، ولا «…». والمدى مدى التطبيق: 320–480 بخطّ 100٪ و120٪ (التطبيق يحدّ خطّ النظام عند 120٪).
const _widths = <double>[320, 360, 390, 430, 480];
const _scales = <double>[1.0, 1.2];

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

/// اللوحة بعرضها الفعليّ على الهاتف: هامش صفحة الجهاز الحقيقيّ (Sp.md = 12) وخطّ التطبيق، وقراءةٌ في المخبأ (فيظهر «آخر:»).
Future<void> _pump(WidgetTester t, Widget panel, {required double width, required double scale}) async {
  t.view.physicalSize = Size(width * 2, 4800);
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

Future<void> _unmount(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 12));
}

RenderParagraph _para(WidgetTester t, Finder f) => t.renderObject<RenderParagraph>(f);

/// كم صغّر الـFittedBox ابنه (1 = لم يصغّره).
double _fit(WidgetTester t, Finder fitted) {
  final box = t.renderObject<RenderFittedBox>(fitted);
  final child = box.child!;
  return child.size.width == 0 ? 1 : box.size.width / child.size.width;
}

/// النصّ كاملٌ: بسطرٍ واحد بلا «…»، بعرضه الطبيعيّ، وداخل [inside] (بعد أيّ تصغير).
void _wholeIn(WidgetTester t, Finder f, Rect inside, String why) {
  expect(f, findsOneWidget, reason: why);
  final p = _para(t, f);
  expect(p.didExceedMaxLines, isFalse, reason: '$why: مقصوص');
  expect(p.size.width + 0.5 >= p.getMaxIntrinsicWidth(double.infinity), isTrue, reason: '$why: أضيق من نصّه');
  final r = t.getRect(f);
  expect(r.left >= inside.left - 0.5 && r.right <= inside.right + 0.5, isTrue, reason: '$why: $r خارج $inside');
}

typedef _Build = Widget Function(int id);

// ── اللوحات بقراءةٍ جاهزة في المخبأ ────────────────────────────────────────────────────────────────────────────────────
Widget _mikrotik(int dev) {
  const s = MikrotikStats(
    cpuLoad: 5,
    memUsedPercent: 37,
    memTotalBytes: 64 << 20,
    memFreeBytes: 40 << 20,
    uptime: '9w4d3h12m5s',
    version: '6.49.19',
    boardName: 'BaseBox 5',
    architectureName: 'mipsbe',
    cpuCount: 1,
    cpuFrequencyMhz: 600,
    temperature: 38,
    voltage: 22.6,
    interfaces: [MikrotikInterface(name: 'ether1', type: 'ether', running: true, disabled: false, rxBytes: 1, txBytes: 1)],
    pppActiveCount: 0,
    cpuKnown: true,
  );
  DeviceStatsCache.instance.putRaw(dev, s);
  MikrotikApi.debugFetch = () async => s;
  addTearDown(() => MikrotikApi.debugFetch = null);
  NetworkDevicesApi.debugSeedCredentials(dev, {'user': 'admin', 'pass': 'x'}, DateTime.now());
  return MikrotikLivePanel(device: _device(dev, 'mikrotik', protocol: 'api', port: 8728));
}

Widget _olt(int dev) {
  final at = DateTime(2026, 11, 29, 9);
  final s = VsolOltStats(sysName: 'OLT', sysDescr: 'V1600D', rxAt: at, txAt: at, uplinks: const [], ponPorts: const [], onus: const []);
  DeviceStatsCache.instance.putRaw(dev, s);
  VsolOltApi.debugFetch = () async => s;
  addTearDown(() => VsolOltApi.debugFetch = null);
  NetworkDevicesApi.debugSeedCredentials(dev, {'community': 'public'}, DateTime.now());
  return VsolLivePanel(device: _device(dev, 'vsol', model: 'V1600D'));
}

Widget _cisco(int dev) {
  const s = CiscoStats(
    model: 'WS-C2960X-24TS-L',
    hostname: 'SW-CORE',
    cpuPercent: 7,
    ifaces: [CiscoInterface(name: 'GigabitEthernet1/0/1', shortName: 'Gi1/0/1', up: true, speedMbps: 1000)],
  );
  DeviceStatsCache.instance.putRaw(dev, s);
  CiscoApi.debugFetch = () async => s;
  addTearDown(() => CiscoApi.debugFetch = null);
  NetworkDevicesApi.debugSeedCredentials(dev, {'user': 'admin', 'pass': 'x'}, DateTime.now());
  return CiscoLivePanel(device: _device(dev, 'cisco', protocol: 'ssh', port: 22));
}

Widget _edgeSwitch(int dev) {
  const s = EdgeSwitchStats(model: 'ES-24-250W', hostname: 'ES', cpuPercent: 5, ramPercent: 30, ports: [EdgeSwitchPort(id: '0/1', enabled: true, plugged: true)]);
  DeviceStatsCache.instance.putRaw(dev, s);
  EdgeSwitchApi.debugFetch = () async => s;
  addTearDown(() => EdgeSwitchApi.debugFetch = null);
  NetworkDevicesApi.debugSeedCredentials(dev, {'user': 'ubnt', 'pass': 'x'}, DateTime.now());
  return EdgeSwitchLivePanel(device: _device(dev, 'ubnt', model: 'EdgeSwitch 24', protocol: 'ssh', port: 22));
}

Widget _ubnt(int dev) {
  const s = UbntStats(
    host: UbntHost(hostname: 'RM5', devmodel: 'Rocket M5', fwversion: 'XM.v6.3.6', uptime: 5000, cpuload: 7, temperature: 0),
    wireless: UbntWireless(essid: 'Sector-North', mode: 'ap-ptmp', signal: 0, noise: -95, ccq: 0, txRate: 0, rxRate: 0, channel: 0, frequency: 5745, distance: 0, chanbw: 20),
    interfaces: [UbntInterface(ifname: 'eth0', hwaddr: 'F0:9F:C2:9C:36:24', enabled: true, plugged: true, rxBytes: 100, txBytes: 100)],
    memTotalKb: 29616,
    memFreeKb: 10316,
    memBuffersKb: 2400,
  );
  DeviceStatsCache.instance.putRaw(dev, s);
  UbntApi.debugFetch = () async => s;
  addTearDown(() => UbntApi.debugFetch = null);
  NetworkDevicesApi.debugSeedCredentials(dev, {'user': 'u', 'pass': 'p'}, DateTime.now());
  return UbntLivePanel(device: _device(dev, 'ubnt', model: 'Rocket M5', protocol: 'ssh', port: 22));
}

Widget _ruijie(int dev) {
  const s = RuijieStats(sysName: 'EG', cpuPercent: 12, memPercent: 40, ifaces: [RuijieInterface(index: 8, name: 'WAN', operUp: true, speedMbps: 1000, rxBytes: 1, txBytes: 1)]);
  DeviceStatsCache.instance.putRaw(dev, s);
  RuijieApi.debugFetch = () async => s;
  addTearDown(() => RuijieApi.debugFetch = null);
  NetworkDevicesApi.debugSeedCredentials(dev, {'community': 'public'}, DateTime.now());
  return RuijieLivePanel(device: _device(dev, 'ruijie'));
}

Widget _af60(int dev) {
  final s = UbntUdapi.parse(
    device: json.decode(waveDeviceJson),
    system: json.decode(waveSystemJson),
    statistics: json.decode(waveStatisticsJson),
    interfaces: json.decode(waveInterfacesJson),
  );
  DeviceStatsCache.instance.putRaw(dev, s);
  UbntApi.debugFetch = () async => s;
  addTearDown(() => UbntApi.debugFetch = null);
  NetworkDevicesApi.debugSeedCredentials(dev, {'user': 'ubnt', 'pass': 'x'}, DateTime.now());
  return AirFiber60LivePanel(device: _device(dev, 'ubnt', model: 'Wave Long-Range', protocol: 'ssh', port: 22));
}

Widget _mimosa(int dev) {
  const s = MimosaStats(sysName: 'B5', deviceName: 'B5c-North');
  DeviceStatsCache.instance.putRaw(dev, s);
  MimosaApi.debugFetch = () async => s;
  addTearDown(() => MimosaApi.debugFetch = null);
  NetworkDevicesApi.debugSeedCredentials(dev, {'community': 'public'}, DateTime.now());
  return MimosaLivePanel(device: _device(dev, 'mimosa', model: 'B5c'));
}

void main() {
  setUpAll(loadAppFonts);
  var id = 99007000;

  // اللوحات التي في رأسها «مباشر · كل Ns • آخر: HH:MM:SS»
  const withLast = <String, _Build>{'مايكروتك': _mikrotik, 'الأولت': _olt, 'سسكو': _cisco, 'السويتش': _edgeSwitch};

  group('سطر الحال برأس اللوحة', () {
    for (final e in withLast.entries) {
      for (final w in _widths) {
        for (final sc in _scales) {
          testWidgets('${e.key}: «مباشر · كل Ns • آخر:» كاملٌ بسطره بجنب الزرّين — ${w.toInt()} × $sc', (t) async {
            _offline();
            await _pump(t, e.value(++id), width: w, scale: sc);
            expect(t.takeException(), isNull, reason: 'لا فيضان في اللوحة');

            final line = find.byKey(const ValueKey('live-status-line'));
            expect(line, findsOneWidget);
            final status = find.descendant(of: line, matching: find.textContaining('مباشر · كل'));
            final sep = find.descendant(of: line, matching: find.text(' • '));
            final last = find.descendant(of: line, matching: find.textContaining('آخر:'));
            expect(sep, findsOneWidget, reason: 'الفاصل بين الحال وآخر قراءة');
            expect(_para(t, last).text.toPlainText(), matches(RegExp(r'^آخر: \d\d:\d\d:\d\d$')));

            // مكان السطر: عمود الرأس بين الأيقونة والزرّين — لا يدخل تحت زرّ
            final head = find.ancestor(of: line, matching: find.byType(Row)).first;
            final buttons = find.descendant(of: head, matching: find.byType(IconButton));
            expect(buttons, findsNWidgets(2), reason: 'التحديث والإيقاف');
            final column = t.getRect(find.ancestor(of: line, matching: find.byType(Column)).first);
            final box = t.getRect(line);
            expect(box.left >= column.left - 0.5 && box.right <= column.right + 0.5, isTrue, reason: 'السطر داخل عموده: $box ⊂ $column');
            for (final b in buttons.evaluate()) {
              final r = t.getRect(find.byWidget(b.widget));
              expect(box.overlaps(r), isFalse, reason: 'السطر لا يدخل تحت زرّ: $box ∩ $r');
            }

            // الحال ثمّ الفاصل ثمّ «آخر:» على سطرٍ واحد، يميناً ⇐ يساراً، وكلٌّ كاملٌ بلا «…»
            _wholeIn(t, status, column, 'الحال');
            _wholeIn(t, last, column, 'آخر قراءة');
            final rs = t.getRect(status), rb = t.getRect(sep), rl = t.getRect(last);
            expect((rs.center.dy - rl.center.dy).abs() < 1.5, isTrue, reason: 'سطرٌ واحد: $rs / $rl');
            expect(rs.left >= rb.right - 0.5 && rb.left >= rl.right - 0.5, isTrue, reason: 'الترتيب: الحال ثمّ • ثمّ آخر');

            // يصغر عند الضيق وحده، ولا ينزل أبداً تحت حجمه بالخطّ العاديّ (تكبير الخطّ لا يصغّر السطر)
            final fit = _fit(t, line);
            if (w >= 360 || sc == 1.0) {
              expect(fit, greaterThan(0.999), reason: 'يسعه السطر بلا تصغير (${(fit * 100).round()}٪)');
            } else {
              expect(fit, lessThan(0.999), reason: 'على 320 بخطّ 120٪ يضيق عنه مكانه ⇒ يصغر');
            }
            expect(fit * sc, greaterThan(0.999), reason: 'لا أصغر من حجمه بالخطّ العاديّ (${(fit * sc * 100).round()}٪)');
            await _unmount(t);
          });
        }
      }
    }
  });

  group('عناوين البلاطات تحت الرأس', () {
    /// العنوان (وقيمته إن طُلبت) داخل بلاطته، كاملاً، ومقروءاً بعد أيّ تصغير. [count]: كم بلاطةً تحمل هذا النصّ — النصّ نفسه قد
    /// يظهر في مكانٍ آخر من اللوحة (شريط الرأس)، والمقصود هنا ما يصغر مع بلاطته.
    void tile(WidgetTester t, String label, {String? value, int count = 1}) {
      for (final text in [label, if (value != null) value]) {
        final inTiles = [
          for (final el in find.text(text).evaluate())
            if (find.ancestor(of: find.byElementPredicate((x) => x == el), matching: find.byType(FittedBox)).evaluate().isNotEmpty) el,
        ];
        expect(inTiles, hasLength(count), reason: '«$text» في بلاطةٍ تصغّره عند الضيق (كلّ ظهوره: ${find.text(text).evaluate().length})');
        for (final el in inTiles) {
          final one = find.byElementPredicate((x) => x == el);
          // داخل **محتوى** البلاطة (عمودها) لا إطارها — نصٌّ يدخل حاشيتها خرج من مكانه
          final content = t.getRect(find.ancestor(of: one, matching: find.byType(Column)).first);
          _wholeIn(t, one, content, '«$text» في بلاطته');
          final fit = _fit(t, find.ancestor(of: one, matching: find.byType(FittedBox)).first);
          expect(fit, greaterThan(0.7), reason: '«$text» مقروء (${(fit * 100).round()}٪ من حجمه)');
        }
      }
    }

    for (final w in _widths) {
      for (final sc in _scales) {
        testWidgets('السويتش: «حِمل المنافذ» و«حرارة» و«PoE» داخل بلاطاتها — ${w.toInt()} × $sc', (t) async {
          _offline();
          await _pump(t, _edgeSwitch(++id), width: w, scale: sc);
          expect(t.takeException(), isNull, reason: 'لا فيضان في اللوحة');
          for (final label in ['حِمل المنافذ', 'حرارة', 'PoE']) {
            tile(t, label);
          }
          await _unmount(t);
        });

        testWidgets('سسكو: عنوانا «أعلى منفذ» داخل بلاطتَيهما — ${w.toInt()} × $sc', (t) async {
          _offline();
          await _pump(t, _cisco(++id), width: w, scale: sc);
          expect(t.takeException(), isNull, reason: 'لا فيضان في اللوحة');
          tile(t, 'أعلى منفذ', count: 2);
          await _unmount(t);
        });

        testWidgets('يوبيكويتي: «Uptime» وقيمته «1h 23m» داخل بلاطتها — ${w.toInt()} × $sc', (t) async {
          _offline();
          await _pump(t, _ubnt(++id), width: w, scale: sc);
          expect(t.takeException(), isNull, reason: 'لا فيضان في اللوحة');
          tile(t, 'Uptime', value: '1h 23m');
          await _unmount(t);
        });
      }
    }
  });

  group('بقيّة اللوحات', () {
    // رؤوسها بشكلٍ آخر (روجي يلتفّ، واللنكات بشارة «مباشر») — تُثبَّت نظيفةً على المدى نفسه
    const others = <String, _Build>{'روجي': _ruijie, 'لنك 60': _af60, 'ميموزا': _mimosa};
    for (final e in others.entries) {
      testWidgets('${e.key}: لا فيضان على 320–480 بخطّ 100٪ و120٪', (t) async {
        for (final w in _widths) {
          for (final sc in _scales) {
            _offline();
            await _pump(t, e.value(++id), width: w, scale: sc);
            expect(t.takeException(), isNull, reason: '${e.key} ${w.toInt()} × $sc');
            await _unmount(t);
          }
        }
      });
    }
  });
}
