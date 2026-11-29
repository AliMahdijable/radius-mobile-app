import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/mikrotik_api.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/api/ruijie_api.dart';
import 'package:rad_mysvcs/api/ubnt_api.dart';
import 'package:rad_mysvcs/api/ubnt_udapi.dart';
import 'package:rad_mysvcs/api/vsol_olt_api.dart';
import 'package:rad_mysvcs/core/platform/desktop_layout.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/airfiber60_live_panel.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/mikrotik_live_panel.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/ruijie_live_panel.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/vsol_live_panel.dart';
import 'package:rad_mysvcs/services/device_stats_cache.dart';
import 'package:rad_mysvcs/theme/typography.dart';

import 'support/app_fonts.dart';
import 'support/ubnt_gen3_fixtures.dart';

/// «وحدها كلها التحميل والرفع» (المالك ٢٩ نوفمبر): تسمية الترافيك واحدةٌ بكلّ التطبيق — «التحميل» / «الرفع»، وبعد كلمةٍ
/// أخرى «أعلى تحميل»، «سعة التحميل»… لا «تنزيل» ولا «ينزل/يصعد» ولا «DL/UL Capacity».
///
/// والاسم أطول من القديم ببضعة بكسلات، فالصفوف الضيّقة على الهاتف تُفحص هنا **بخطّ التطبيق الحقيقيّ** على 320–480 بخطّ 100٪
/// و120٪ (قاعدة المالك: لا نصّ يخرج ولا يُقصّ): صفّ الـONU بلوحة الأولت (كان ماكه يُقصّ على 320 حين يظهر الترافيك)، وشريط
/// رسم روجي (كان يفيض على 320 بخطٍّ مكبَّر)، وبلاطات مايكروتك و«أداء اللنك» لـAF60، ورؤوس جداول الحاسبة.
/// ومعه خطأٌ وُجد في الطريق: منفذ الصعود على الهاتف كان يكتب «تنزيل» على ما يصدره و«رفع» على ما يرده — صار «وارد/صادر».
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

Future<void> _pump(WidgetTester t, Widget panel, {required double width, required double scale, bool desk = false, double height = 2400}) async {
  t.view.physicalSize = Size(width * 2, height * 2);
  t.view.devicePixelRatio = 2;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearAllTestValues);
  // هامش صفحة الجهاز الحقيقيّ (Sp.md = 12) — اللوحة بعرضها الفعليّ على الهاتف
  final body = Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(12), child: panel)));
  await t.pumpWidget(MaterialApp(
    theme: ThemeData(fontFamily: AppType.family),
    home: Directionality(textDirection: TextDirection.rtl, child: desk ? DesktopScope(child: body) : body),
  ));
  await t.pump();
}

Future<void> _unmount(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 12));
}

RenderParagraph _para(WidgetTester t, Finder f) => t.renderObject<RenderParagraph>(f);

/// لا صفّ ولا عمود فائض داخل [scope] (RenderFlex يكتب OVERFLOWING في وصفه حين يفيض).
void _noOverflowIn(WidgetTester t, Finder scope, String why) {
  expect(scope, findsOneWidget, reason: why);
  final all = [...scope.evaluate(), ...find.descendant(of: scope, matching: find.byWidgetPredicate((w) => w is Flex)).evaluate()];
  for (final e in all) {
    final ro = e.renderObject;
    if (ro is RenderFlex) expect(ro.toStringShort(), isNot(contains('OVERFLOWING')), reason: '$why: ${e.widget.runtimeType} فائض (${ro.size})');
  }
}

/// سطر «مباشر · كل Ns • آخر: HH:MM:SS» برأس لوحات الأجهزة يفيض على 320 بخطّ 120٪ — قديمٌ قبل هذا التغيير وخارجه (معروضٌ
/// على المالك). فعلى ذاك المقاس وحده لا يُشترط «لا استثناء» للّوحة كلّها، بل للصفوف التي يفحصها هذا الملفّ.
bool _oldHeadOverflow(double w, double sc) => w <= 320 && sc > 1.0;

void _clean(WidgetTester t, double w, double sc) {
  final ex = t.takeException();
  if (_oldHeadOverflow(w, sc)) {
    if (ex != null) expect(ex.toString(), contains('overflowed'), reason: 'غير فيضان رأس اللوحة المعروف: $ex');
  } else {
    expect(ex, isNull, reason: 'لا فيضان في اللوحة');
  }
}

/// النصّ كاملٌ على سطره: لم يُقصّ بـ«…»، وأخذ عرضه الطبيعيّ، وداخل الشاشة.
void _whole(WidgetTester t, Finder f, String why, {required double screen}) {
  expect(f, findsOneWidget, reason: why);
  final p = _para(t, f);
  expect(p.didExceedMaxLines, isFalse, reason: '$why: مقصوص');
  expect(p.size.width + 0.5 >= p.getMaxIntrinsicWidth(double.infinity), isTrue, reason: '$why: أضيق من نصّه (${p.size.width})');
  final r = t.getRect(f);
  expect(r.left >= -0.5 && r.right <= screen + 0.5, isTrue, reason: '$why: خارج الشاشة $r');
}

void _offline() {
  final old = List<Interceptor>.of(ApiClient.dio.interceptors);
  ApiClient.dio.interceptors.clear();
  ApiClient.dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) => h.reject(DioException(requestOptions: o, error: 'offline fixture'))));
  addTearDown(() {
    ApiClient.dio.interceptors.clear(keepImplyContentTypeInterceptor: false);
    ApiClient.dio.interceptors.addAll(old);
  });
}

// ── الأولت: لقطتان بختمَي وقتهما (المعدّل من الختمين — لا من ساعة الاختبار) ──────────────────────────────────────────
final _t0 = DateTime(2026, 11, 29, 9);

int _bytes(double mbps) => (mbps * 1e6 / 8 * 10).round(); // عشر ثوانٍ بين اللقطتين

VsolOltStats _olt({required bool second, String uplink = 'GigaEthernet0/1', String? onuName}) {
  final k = second ? 1 : 0;
  return VsolOltStats(
    sysName: 'OLT',
    sysDescr: 'V1600D',
    rxAt: _t0.add(Duration(seconds: 10 * k)),
    txAt: _t0.add(Duration(seconds: 10 * k)),
    uplinks: [VsolUplink(index: 33, name: uplink, up: true, speedMbps: 1000, rxBytes: 9000000 + k * _bytes(480), txBytes: 2000000 + k * _bytes(31))],
    ponPorts: [
      VsolPonPort(index: 41, slot: 0, port: 1, up: true, rxBytes: 1000000 + k * _bytes(3.1), txBytes: 5000000 + k * _bytes(45), onuTotal: 2, onuOnline: 1),
    ],
    onus: [
      VsolOnu(
        ifIndex: 97,
        slot: 0,
        ponPort: 1,
        onuId: 1,
        online: true,
        name: onuName,
        mac: '02:00:00:00:01:01',
        speedMbps: 1000,
        rxBytes: 500000 + k * _bytes(9.4),
        txBytes: 700000 + k * _bytes(87.5),
      ),
      const VsolOnu(ifIndex: 103, slot: 0, ponPort: 1, onuId: 7, online: false, mac: '02:00:00:00:01:07'),
    ],
  );
}

Future<void> _oltPanel(WidgetTester t, int id, {required double width, required double scale, bool desk = false, String? onuName}) async {
  _offline();
  NetworkDevicesApi.debugSeedCredentials(id, {'community': 'public'}, DateTime.now());
  DeviceStatsCache.instance.putRaw(id, _olt(second: false, onuName: onuName));
  VsolOltApi.debugFetch = () async => _olt(second: true, onuName: onuName);
  addTearDown(() => VsolOltApi.debugFetch = null);
  await _pump(t, VsolLivePanel(device: _device(id, 'vsol', model: 'V1600D')), width: width, scale: scale, desk: desk);
  // القراءة تمرّ بانتظارٍ حقيقيّ (المخبأ) — والوقت الوهميّ لا يتقدّم، فلا تبدأ دورةٌ ثانية تمسح المعدّل
  for (var i = 0; i < 40 && find.textContaining('87.5 Mbps').evaluate().isEmpty; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await t.pump();
  }
}

void main() {
  setUpAll(loadAppFonts);

  group('الحارس — التسمية الموحّدة', () {
    final literal = RegExp('\'[^\'\\n]*\'|"[^"\\n]*"');
    const allowed = {'فشل تنزيل القالب'}; // تنزيل ملفّ، لا تسمية ترافيك
    const banned = ['تنزيل', 'DL Capacity', 'UL Capacity', 'ينزل للفرعي', 'يصعد للرئيسي', 'ينزل للمشتركين', 'يصعد منهم'];

    test('لا «تنزيل» ولا «ينزل/يصعد» ولا «DL/UL Capacity» في نصٍّ يظهر بالواجهة', () {
      final hits = <String>[];
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        final lines = f.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (line.trimLeft().startsWith('//')) continue;
          for (final m in literal.allMatches(line)) {
            final s = m.group(0)!;
            final text = s.substring(1, s.length - 1);
            if (allowed.contains(text)) continue;
            if (banned.any(text.contains)) hits.add('${f.path}:${i + 1}: $s');
          }
        }
      }
      expect(hits, isEmpty, reason: 'التسمية الموحّدة «التحميل» / «الرفع» (المالك ٢٩ نوفمبر):\n${hits.join('\n')}');
    });

    test('ملفّ الترجمة: «التحميل» و«الرفع»', () {
      final ar = jsonDecode(File('assets/translations/ar.json').readAsStringSync()) as Map<String, dynamic>;
      final subs = ar['subscribers'] as Map<String, dynamic>;
      expect(subs['label_download'], 'التحميل');
      expect(subs['label_upload'], 'الرفع');
      expect(File('assets/translations/ar.json').readAsStringSync(), isNot(contains('تنزيل')));
    });
  });

  group('لوحة الأولت على الهاتف', () {
    var id = 99006100;

    for (final w in _widths) {
      for (final sc in _scales) {
        testWidgets('صفّ الـONU بترافيكه: الماك كاملٌ والتسمية «التحميل/الرفع» — ${w.toInt()} × $sc', (t) async {
          await _oltPanel(t, ++id, width: w, scale: sc);
          _clean(t, w, sc);
          final row = find.byKey(const ValueKey('EPON0/1:1'));
          _noOverflowIn(t, row, 'صفّ الـONU');
          Finder inRow(String s) => find.descendant(of: row, matching: find.text(s));
          // الترافيك مقروءٌ فعلاً (لا «…») — وإلّا فالفحص على صفٍّ أعرض من الحقيقيّ
          _whole(t, inRow('87.5 Mbps'), 'تحميل الـONU', screen: w);
          _whole(t, inRow('9.4 Mbps'), 'رفع الـONU', screen: w);
          _whole(t, inRow('▼ تحميل'), 'تسمية التحميل', screen: w);
          _whole(t, inRow('▲ رفع'), 'تسمية الرفع', screen: w);
          expect(t.getCenter(inRow('▼ تحميل')).dy, moreOrLessEquals(t.getCenter(inRow('87.5 Mbps')).dy, epsilon: 2), reason: 'التسمية ورقمها بسطرٍ واحد');
          // كان آخر الماك يُقصّ بـ«…» على 320 (وعلى 360–390 بخطٍّ مكبَّر) لأنّ عمود الترافيك يأكل من سطره
          _whole(t, inRow('02:00:00:00:01:01'), 'ماك الـONU', screen: w);
          _whole(t, inRow('ماك الـONU'), 'عنوان الماك', screen: w);
          _whole(t, inRow('EPON0/1:1'), 'رقم الـONU', screen: w);
          expect(_para(t, inRow('EPON0/1:1')).size.height, lessThan(AppType.rowLabelBold().fontSize! * sc * 2.2), reason: 'الرقم على سطرٍ واحد');
          // المفصولة بلا سطر ترافيك
          final off = find.byKey(const ValueKey('EPON0/1:7'));
          _noOverflowIn(t, off, 'صفّ المفصولة');
          expect(find.descendant(of: off, matching: find.text('▼ تحميل')), findsNothing);
          _whole(t, find.descendant(of: off, matching: find.text('02:00:00:00:01:07')), 'ماك المفصولة', screen: w);
          await _unmount(t);
        });
      }
    }

    testWidgets('اسمٌ طويل للـONU يلتفّ بجنب الترافيك — لا يُقصّ ولا يدفعه خارج الصفّ (320 × 1.2)', (t) async {
      const name = 'بيت الحاج عبد الكريم الموسوي الطابق الثاني';
      await _oltPanel(t, ++id, width: 320, scale: 1.2, onuName: name);
      _clean(t, 320, 1.2);
      final row = find.byKey(const ValueKey('EPON0/1:1'));
      _noOverflowIn(t, row, 'صفّ الـONU');
      final nameText = find.descendant(of: row, matching: find.text(name));
      expect(nameText, findsOneWidget);
      expect(_para(t, nameText).didExceedMaxLines, isFalse);
      final box = t.getRect(row);
      for (final s in [name, '▼ تحميل', '87.5 Mbps', '02:00:00:00:01:01']) {
        final r = t.getRect(find.descendant(of: row, matching: find.text(s)));
        expect(r.left >= box.left - 0.5 && r.right <= box.right + 0.5, isTrue, reason: '$s داخل الصفّ: $r ⊂ $box');
      }
      // الاسم والترافيك لا يتراكبان
      final n = t.getRect(nameText), f = t.getRect(find.descendant(of: row, matching: find.text('▼ تحميل')));
      expect(n.overlaps(f), isFalse, reason: 'الاسم $n والترافيك $f');
      await _unmount(t);
    });

    testWidgets('🚨 منفذ الصعود: «وارد» ما يرد من الشبكة و«صادر» ما يصدر إليها — لا «التحميل» على الصادر', (t) async {
      await _oltPanel(t, ++id, width: 390, scale: 1.0);
      expect(t.takeException(), isNull);
      final name = find.text('GigaEthernet0/1');
      expect(name, findsOneWidget);
      final row = find.ancestor(of: name, matching: find.byType(Row)).first;
      Finder inRow(String s) => find.descendant(of: row, matching: find.text(s));
      expect(inRow('▼ وارد'), findsOneWidget);
      expect(inRow('▲ صادر'), findsOneWidget);
      expect(inRow('▼ تحميل'), findsNothing, reason: 'منفذ صعود لا مشترك');
      expect(inRow('▲ رفع'), findsNothing);
      // الوارد 480 ميغا (ما يحمّله المشتركون) والصادر 31 — كلٌّ على سطر تسميته، كجدول الحاسبة
      expect(t.getCenter(inRow('480 Mbps')).dy, moreOrLessEquals(t.getCenter(inRow('▼ وارد')).dy, epsilon: 2));
      expect(t.getCenter(inRow('31.0 Mbps')).dy, moreOrLessEquals(t.getCenter(inRow('▲ صادر')).dy, epsilon: 2));
      // ومنفذ PON كما كان: التحميل ما يرسله الأولت للمشتركين (45) والرفع ما يستقبله (3.1)
      final pon = find.ancestor(of: find.text('1/2 مشترك'), matching: find.byType(Row)).first;
      Finder inPon(String s) => find.descendant(of: pon, matching: find.text(s));
      expect(t.getCenter(inPon('45.0 Mbps')).dy, moreOrLessEquals(t.getCenter(inPon('▼ تحميل')).dy, epsilon: 2));
      expect(t.getCenter(inPon('3.1 Mbps')).dy, moreOrLessEquals(t.getCenter(inPon('▲ رفع')).dy, epsilon: 2));
      await _unmount(t);
    });

    testWidgets('الحاسبة بأضيق عرضها: رؤوس «التحميل ↓ / الرفع ↑» كاملة، والصعود «وارد/صادر»', (t) async {
      // أضيق نافذةٍ بتخطيط الحاسبة 900 ومنها الشريط الجانبيّ ⇒ اللوحة ~620
      await _oltPanel(t, ++id, width: 620, scale: 1.2, desk: true);
      expect(t.takeException(), isNull);
      for (final e in find.text('التحميل ↓').evaluate()) {
        expect((e.renderObject! as RenderParagraph).didExceedMaxLines, isFalse, reason: 'رأس «التحميل ↓»');
      }
      for (final e in find.text('الرفع ↑').evaluate()) {
        expect((e.renderObject! as RenderParagraph).didExceedMaxLines, isFalse, reason: 'رأس «الرفع ↑»');
      }
      expect(find.text('التحميل ↓'), findsNWidgets(2), reason: 'جدول المنافذ وجدول المشتركين');
      expect(find.text('الرفع ↑'), findsNWidgets(2));
      expect(find.text('تحميل المشتركين'), findsOneWidget);
      expect(find.text('رفع المشتركين'), findsOneWidget);
      expect(find.text('وارد'), findsOneWidget);
      expect(find.text('صادر'), findsOneWidget);
      await _unmount(t);
    });
  });

  group('لوحة روجي على الهاتف', () {
    var id = 99006300;

    /// عدّادات تكبر مع الوقت الحقيقيّ بمعدّلٍ ثابت — اللوحة تحسب المعدّل من ساعتها فيخرج قريباً منه.
    Future<void> ruijie(WidgetTester t, {required double width, required double scale, required String wan}) async {
      _offline();
      final dev = ++id;
      NetworkDevicesApi.debugSeedCredentials(dev, {'community': 'public'}, DateTime.now());
      final sw = Stopwatch()..start();
      int at(double mbps) => 1000000 + (sw.elapsedMicroseconds * mbps / 8).round();
      RuijieApi.debugFetch = () async => RuijieStats(
            sysName: 'EG',
            cpuPercent: 12,
            memPercent: 40,
            ifaces: [
              RuijieInterface(index: 1, name: 'LAN0', operUp: true, speedMbps: 1000, rxBytes: at(20), txBytes: at(300)),
              RuijieInterface(index: 8, name: wan, operUp: true, speedMbps: 1000, rxBytes: at(480), txBytes: at(150)),
            ],
          );
      addTearDown(() => RuijieApi.debugFetch = null);
      await _pump(t, RuijieLivePanel(device: _device(dev, 'ruijie')), width: width, scale: scale);
      // ثلاث قراءات ⇒ نقطتان ⇒ يظهر الرسم وشريطه
      for (var i = 0; i < 12 && find.byKey(const ValueKey('ruijie-traffic-head')).evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
        await t.pump(const Duration(seconds: 10));
        await t.pump();
      }
    }

    for (final w in _widths) {
      for (final sc in _scales) {
        testWidgets('شريط الرسم: «▼ تحميل / ▲ رفع» بلا فيضان — ${w.toInt()} × $sc', (t) async {
          await ruijie(t, width: w, scale: sc, wan: 'WAN');
          _clean(t, w, sc);
          final head = find.byKey(const ValueKey('ruijie-traffic-head'));
          expect(head, findsOneWidget, reason: 'الرسم ظهر');
          _noOverflowIn(t, find.ancestor(of: head, matching: find.byType(Column)).first, 'رسم الترافيك');
          final box = t.getRect(head);
          final down = find.descendant(of: head, matching: find.textContaining('▼ تحميل'));
          final up = find.descendant(of: head, matching: find.textContaining('▲ رفع'));
          _whole(t, down, 'رقاقة التحميل', screen: w);
          _whole(t, up, 'رقاقة الرفع', screen: w);
          _whole(t, find.descendant(of: head, matching: find.text('حركة WAN')), 'العنوان', screen: w);
          for (final f in [down, up]) {
            final r = t.getRect(f);
            expect(r.left >= box.left - 0.5 && r.right <= box.right + 0.5, isTrue, reason: 'الرقاقة داخل الشريط: $r ⊂ $box');
          }
          // الرقمان بمئات الميغا (أعرض شكلٍ معتاد) — وإلّا فالفحص على رقاقةٍ أضيق من الحقيقيّة
          expect(_para(t, down).text.toPlainText(), matches(RegExp(r'^▼ تحميل \d{3}\.\dMb$')));
          expect(_para(t, up).text.toPlainText(), matches(RegExp(r'^▲ رفع \d{3}\.\dMb$')));
          await _unmount(t);
        });
      }
    }

    testWidgets('منفذٌ ليس WAN باسمٍ طويل: «وارد/صادر» كما كان، والعنوان بسطرٍ والرقاقتان تحته — لا فيضان ولا قصّ (320 × 1.2)', (t) async {
      await ruijie(t, width: 320, scale: 1.2, wan: 'TenGigabitEthernet 0/25');
      _clean(t, 320, 1.2);
      final head = find.byKey(const ValueKey('ruijie-traffic-head'));
      expect(head, findsOneWidget);
      _noOverflowIn(t, find.ancestor(of: head, matching: find.byType(Column)).first, 'رسم الترافيك');
      final title = find.descendant(of: head, matching: find.textContaining('TenGigabitEthernet'));
      final down = find.descendant(of: head, matching: find.textContaining('▼ وارد'));
      final up = find.descendant(of: head, matching: find.textContaining('▲ صادر'));
      expect(find.descendant(of: head, matching: find.textContaining('تحميل')), findsNothing, reason: 'منفذ سويتش لا اتّجاه إنترنت له');
      _whole(t, title, 'العنوان', screen: 320);
      _whole(t, down, 'رقاقة الوارد', screen: 320);
      _whole(t, up, 'رقاقة الصادر', screen: 320);
      expect(t.getRect(down).top >= t.getRect(title).bottom - 0.5, isTrue, reason: 'الرقاقتان تحت العنوان');
      final box = t.getRect(head);
      for (final f in [title, down, up]) {
        final r = t.getRect(f);
        expect(r.left >= box.left - 0.5 && r.right <= box.right + 0.5, isTrue, reason: '$r ⊂ $box');
      }
      await _unmount(t);
    });
  });

  group('مايكروتك وAF60 على الهاتف', () {
    var id = 99006500;

    MikrotikStats mtk() => const MikrotikStats(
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
          interfaces: [
            MikrotikInterface(name: 'ether1', type: 'ether', running: true, disabled: false, rxBytes: 1, txBytes: 1),
            MikrotikInterface(name: 'wlan1', type: 'wlan', running: true, disabled: false, rxBytes: 1, txBytes: 1),
          ],
          pppActiveCount: 0,
          cpuKnown: true,
        );

    for (final w in _widths) {
      for (final sc in _scales) {
        testWidgets('مايكروتك: «أعلى تحميل» و«أعلى رفع» كاملتان — ${w.toInt()} × $sc', (t) async {
          _offline();
          final dev = ++id;
          DeviceStatsCache.instance.putRaw(dev, mtk());
          MikrotikApi.debugFetch = () async => mtk();
          addTearDown(() => MikrotikApi.debugFetch = null);
          NetworkDevicesApi.debugSeedCredentials(dev, {'user': 'admin', 'pass': 'x'}, DateTime.now());
          await _pump(t, MikrotikLivePanel(device: _device(dev, 'mikrotik', protocol: 'api', port: 8728)), width: w, scale: sc);
          _clean(t, w, sc);
          // العنوان كاملٌ داخل بلاطته (يصغر قليلاً حين تضيق — لا يفيض ولا يُقصّ)
          for (final label in ['أعلى تحميل', 'أعلى رفع']) {
            final f = find.text(label);
            expect(f, findsOneWidget, reason: label);
            expect(_para(t, f).didExceedMaxLines, isFalse, reason: '$label: مقصوص');
            final card = find.ancestor(of: f, matching: find.byType(Container)).first;
            _noOverflowIn(t, find.ancestor(of: f, matching: find.byType(Row)).first, 'بلاطة $label');
            final r = t.getRect(f), box = t.getRect(card);
            expect(r.left >= box.left - 0.5 && r.right <= box.right + 0.5, isTrue, reason: '$label داخل بلاطته: $r ⊂ $box');
            final scaleDown = t.getSize(find.ancestor(of: f, matching: find.byType(FittedBox)).first).width / _para(t, f).size.width;
            expect(scaleDown, greaterThan(0.72), reason: '$label مقروء (${(scaleDown * 100).round()}٪ من حجمه)');
          }
          expect(find.textContaining('تنزيل'), findsNothing);
          await _unmount(t);
        });

        testWidgets('AF60: «سعة التحميل» و«سعة الرفع» بدل DL/UL Capacity — ${w.toInt()} × $sc', (t) async {
          _offline();
          final dev = ++id;
          final s = UbntUdapi.parse(
            device: json.decode(waveDeviceJson),
            system: json.decode(waveSystemJson),
            statistics: json.decode(waveStatisticsJson),
            interfaces: json.decode(waveInterfacesJson),
          );
          expect(s.isAirFiber60, isTrue);
          DeviceStatsCache.instance.putRaw(dev, s);
          NetworkDevicesApi.debugSeedCredentials(dev, {'user': 'ubnt', 'pass': 'x'}, DateTime.now());
          UbntApi.debugFetch = () async => s;
          addTearDown(() => UbntApi.debugFetch = null);
          await _pump(t, AirFiber60LivePanel(device: _device(dev, 'ubnt', model: 'Wave Long-Range', protocol: 'ssh', port: 22)), width: w, scale: sc);
          _clean(t, w, sc);
          _whole(t, find.text('سعة التحميل'), 'سعة التحميل', screen: w);
          _whole(t, find.text('سعة الرفع'), 'سعة الرفع', screen: w);
          expect(find.textContaining('Capacity'), findsNothing);
          await _unmount(t);
        });
      }
    }
  });
}
