// رأس كرت «معلومات الجهاز» (٢٦ ديسمبر — المالك: العنوان ينكسر على سطرين): كان العنوان ووقت القراءة يتقاسمان الفراغ نصفين، فينكسر
// العنوان وبجانب «الآن» مكانٌ فارغ. الآن سطرٌ واحد حين يتّسع، وإلّا فالعنوان وأزراره سطرٌ والحبّة والوقت تحته — والقرار بالقياس.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/models/device_health.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/device_probe_card.dart';
import 'package:rad_mysvcs/theme/app_look.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'visual_perm/visual_perm_harness.dart';

const _ip = '10.66.12.41';
const _title = 'معلومات الجهاز';

UbiquitiStatus _u(String vendor, {String recipeKind = '', String brand = ''}) => UbiquitiStatus(
      hostname: 'roof', model: '', firmware: 'v6.3.11', uptimeSeconds: 7200, ssid: 'net', mode: 'sta', signalDbm: -61, noiseFloorDbm: -95, //
      ccqPercent: 97, distanceMeters: 900, txRateKbps: 130000, rxRateKbps: 130000, lanPorts: const [], peerMac: null, peerCount: 1,
      baseUrl: 'http://h', wanType: '', wanLinkMbps: null, wanOnlineSeconds: null, vendor: vendor, recipeKind: recipeKind, recipeId: 'x', brand: brand,
    );

DeviceHealthSnapshot _ubnt(String vendor, {String recipeKind = ''}) =>
    DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: _ip, ubnt: _u(vendor, recipeKind: recipeKind));

const _ont = DeviceHealthSnapshot(
  kind: DeviceKind.ont, ip: _ip, //
  ont: OntOpticalInfo(txPower: '2.1', rxPower: '-21.4', voltage: '3300', temperature: '44', bias: '12', sendStatus: 'normal'),
);

/// حالةٌ لكلّ حبّة: لقطتها (null = لا قراءة)، والبنگ، وعدد أزرار الرأس.
typedef _Case = ({String chip, DeviceHealthSnapshot? snap, bool? reach, bool scanning, int icons});
final List<_Case> _cases = [
  (chip: 'UBNT', snap: _ubnt('ubnt'), reach: true, scanning: false, icons: 3),
  (chip: 'TP-Link', snap: _ubnt('tplink'), reach: true, scanning: false, icons: 3),
  (chip: 'MikroTik', snap: _ubnt('mikrotik'), reach: true, scanning: false, icons: 3),
  (chip: 'ONT', snap: _ont, reach: true, scanning: false, icons: 3),
  (chip: 'راوتر', snap: _ubnt(UbiquitiStatus.recipeVendor, recipeKind: 'router'), reach: true, scanning: false, icons: 2),
  (chip: 'متصل', snap: _ubnt(UbiquitiStatus.recipeVendor, recipeKind: 'radio'), reach: true, scanning: false, icons: 2),
  (chip: 'لا يستجيب', snap: null, reach: false, scanning: false, icons: 2),
  (chip: 'يستجيب', snap: null, reach: true, scanning: false, icons: 2),
  (chip: 'جارٍ الفحص', snap: null, reach: null, scanning: true, icons: 2),
];

double _contrast(Color a, Color b) {
  double ch(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  double lum(Color c) => 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
  final x = lum(a), y = lum(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void main() {
  setUpAll(visualSetUpAll);

  Widget card({int slot = 1, bool fold = true, VoidCallback? onFold}) => Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 60, 16, 40),
          child: DeviceProbeCard(username: 'ali.k', ip: _ip, slot: slot, onFold: onFold ?? (fold ? () {} : null)),
        ),
      );

  Future<void> pumpCard(WidgetTester t, _Case c, {double width = 390, double scale = 1, Duration age = Duration.zero, bool fold = true, int slot = 1, bool dark = false, VoidCallback? onFold}) async {
    await visualSetUp(s1bSasOwner);
    SharedPreferences.setMockInitialValues({});
    await DeviceProbeApi.clearAllCaches();
    DeviceProbeApi.debugRunProbe = (_) => c.scanning ? Completer<DeviceHealthSnapshot?>().future : Future.value(c.snap);
    DeviceProbeApi.debugReach = (_) => c.reach == null ? Completer<bool?>().future : Future.value(c.reach);
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final device = VisualDevice('_$width', Size(width, 900), 3, dark: dark);
    await pumpVisual(t, device, home: (_) => card(slot: slot, fold: fold, onFold: onFold));
    await settle(t, seconds: 3);
    if (age == Duration.zero) return;
    // قراءةٌ أقدم: تُعمَّر المحفوظة ويُعاد فتح الكرت وفحصه الجديد لا ينتهي ⇒ يبقى وقتها معروضاً
    await t.pumpWidget(const SizedBox());
    DeviceProbeApi.debugBackdate(username: 'ali.k', ip: _ip, by: age);
    DeviceProbeApi.debugRunProbe = (_) => Completer<DeviceHealthSnapshot?>().future;
    await pumpVisual(t, device, home: (_) => card(slot: slot, fold: fold, onFold: onFold));
    await t.pump(const Duration(seconds: 1));
  }

  Future<void> done(WidgetTester t) async {
    DeviceProbeApi.debugRunProbe = null;
    DeviceProbeApi.debugReach = null;
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 20));
    await DeviceProbeApi.clearAllCaches();
    await visualTearDown();
  }

  RenderParagraph par(WidgetTester t, Finder f) => t.renderObject<RenderParagraph>(find.descendant(of: f, matching: find.byType(RichText)).first);

  /// سطرٌ واحد غير مقصوص: ارتفاعه ارتفاع سطرٍ واحد، وعرضه ما يحتاجه النصّ.
  void oneLine(WidgetTester t, Finder f, String what) {
    final p = par(t, f);
    expect(p.didExceedMaxLines, isFalse, reason: '$what: مقصوص');
    expect(p.size.width, greaterThanOrEqualTo(p.getMaxIntrinsicWidth(double.infinity) - 0.01), reason: '$what: انكسر على سطرين');
  }

  Finder title(String s) => find.text(s);
  double midY(WidgetTester t, Finder f) => t.getRect(f).center.dy;

  /// الشكل: true = سطرٌ واحد (الحبّة بمستوى العنوان).
  bool single(WidgetTester t, String chip, {String of = _title}) => (midY(t, find.text(chip).first) - midY(t, title(of))).abs() < 6;

  for (final scale in const [1.0, 1.2]) {
    testWidgets('العنوان على سطرٍ واحد والوقت كامل بكلّ حبّةٍ وعرض (الخطّ ×$scale)، والأزرار بحافّة الكرت', (t) async {
      final forms = StringBuffer();
      for (final c in _cases) {
        final row = <String>[];
        for (final w in const [320.0, 360.0, 375.0, 390.0, 412.0, 430.0, 480.0]) {
          await pumpCard(t, c, width: w, scale: scale);
          expect(t.takeException(), isNull, reason: '${c.chip} @$w ×$scale');
          expect(find.text(c.chip), findsWidgets, reason: '@$w');
          oneLine(t, title(_title), '${c.chip} @$w ×$scale — العنوان');
          oneLine(t, find.text(c.chip).first, '${c.chip} @$w ×$scale — الحبّة');
          if (c.snap != null) oneLine(t, find.text('الآن'), '${c.chip} @$w ×$scale — الوقت');
          // الأزرار: عددها، وبمستوى العنوان، وآخرها على حافّة الكرت (العربيّ: اليسار)
          final icons = [LucideIcons.power300, LucideIcons.settings300, LucideIcons.refreshCw300];
          final refresh = find.byIcon(LucideIcons.refreshCw300);
          final last = refresh.evaluate().isEmpty ? find.byIcon(LucideIcons.settings300) : refresh;
          if (!c.scanning) {
            expect(icons.where((i) => find.byIcon(i).evaluate().isNotEmpty).length, c.icons, reason: '${c.chip} @$w');
            expect(t.getRect(last.first).left, closeTo(16 + 1 + 16 + 4, 1.5), reason: '${c.chip} @$w — حافّة الكرت');
          }
          expect((midY(t, find.byIcon(LucideIcons.settings300).first) - midY(t, title(_title))).abs(), lessThan(6), reason: '${c.chip} @$w');
          row.add('${w.toInt()}:${single(t, c.chip) ? '١' : '٢'}');
          await done(t);
        }
        forms.writeln('×$scale ${c.chip.padRight(12)} ${row.join('  ')}');
      }
      if (Platform.environment['SHOW_FORMS'] == '1') debugPrint(forms.toString());
    });
  }

  testWidgets('حيث يتّسع السطر يبقى واحداً: كلّ الحبّات على ٤٣٠، والراوتر وغير المستجيب (زرّان) من ٣٦٠', (t) async {
    for (final c in _cases) {
      await pumpCard(t, c, width: c.icons == 2 ? 360 : 430);
      expect(single(t, c.chip), isTrue, reason: c.chip);
      await done(t);
    }
  });

  testWidgets('مرور الدقائق لا يقلب الرأس من سطرٍ إلى سطرين: «الآن» و«قبل 59 د» بالشكل نفسه بكلّ عرض', (t) async {
    for (final c in [_cases[0], _cases[1], _cases[4]]) {
      for (final w in const [320.0, 340.0, 350.0, 360.0, 368.0, 375.0, 382.0, 390.0, 400.0]) {
        final seen = <String, bool>{};
        for (final (txt, age) in const [('الآن', Duration.zero), ('قبل 7 د', Duration(minutes: 7, seconds: 5)), ('قبل 59 د', Duration(minutes: 59, seconds: 5))]) {
          await pumpCard(t, c, width: w, age: age);
          oneLine(t, find.text(txt), '$txt @$w');
          oneLine(t, title(_title), '$txt @$w — العنوان');
          seen[txt] = single(t, c.chip);
          await done(t);
        }
        expect(seen.values.toSet().length, 1, reason: '${c.chip} @$w: $seen');
      }
    }
  });

  testWidgets('«الجهاز الثاني»، والكرت الذي لا ينطوي، والأيّام الطويلة، والداكن', (t) async {
    await pumpCard(t, _cases.first, slot: 2, width: 360);
    oneLine(t, title('الجهاز الثاني'), 'الثاني');
    await done(t);
    await pumpCard(t, _cases.first, fold: false, width: 320);
    expect(find.byIcon(LucideIcons.chevronUp300), findsNothing);
    oneLine(t, title(_title), 'لا ينطوي');
    await done(t);
    await pumpCard(t, _cases[1], age: const Duration(days: 11), width: 320, scale: 1.2, dark: true);
    expect(t.takeException(), isNull);
    oneLine(t, title(_title), 'أيّام');
    oneLine(t, find.textContaining('قبل 11'), 'أيّام — الوقت');
    await done(t);
  });

  testWidgets('العنوان يطوي بالشكلين، وأزرار الشكل المخفيّ لا تُعدّ ولا تُلمس', (t) async {
    for (final w in const [320.0, 430.0]) {
      var folded = 0;
      await pumpCard(t, _cases[1], width: w, onFold: () => folded++);
      expect(find.byKey(const ValueKey('fold-close')), findsOneWidget, reason: '@$w');
      expect(find.byIcon(LucideIcons.settings300), findsOneWidget, reason: '@$w');
      await t.tap(find.byKey(const ValueKey('fold-close')));
      expect(folded, 1, reason: '@$w');
      await done(t);
    }
  });

  testWidgets('كلّ حبّةٍ تُقرأ بالأنماط الثلاثة فاتحاً وداكناً — «يستجيب» كانت بالداكن ٢٫٥ من ٤٫٥', (t) async {
    addTearDown(() {
      AppColors.setStyle(AppStyle.classic);
      AppLookPref.style.value = AppStyle.classic;
      AppColors.setDarkMode(false);
    });
    for (final st in AppStyle.values) {
      AppColors.setStyle(st);
      AppLookPref.style.value = st;
      for (final dark in [false, true]) {
        for (final c in _cases) {
          await pumpCard(t, c, dark: dark);
          final why = '${c.chip} — ${st.name} ${dark ? 'داكن' : 'فاتح'}';
          expect(AppColors.isDark, dark, reason: why);
          final label = find.text(c.chip).first;
          final box = t.widget<Container>(find.ancestor(of: label, matching: find.byType(Container)).first).decoration! as BoxDecoration;
          final bg = Color.alphaBlend(box.color!, Color.alphaBlend(AppColors.surface, AppColors.bgSolid));
          expect(_contrast(t.widget<Text>(label).style!.color!, bg), greaterThanOrEqualTo(4.5), reason: why);
          await done(t);
        }
      }
    }
  });

  final out = Platform.environment['SHOTS_OUT'];
  if (out != null) {
    testWidgets('صور', (t) async {
      for (final dark in [false, true]) {
        for (final c in _cases) {
          for (final w in const [320.0, 360.0, 390.0, 430.0]) {
            await pumpCard(t, c, width: w, dark: dark, age: c.snap == null ? Duration.zero : const Duration(minutes: 7, seconds: 5));
            await t.runAsync(() async {
              final b = t.renderObject<RenderRepaintBoundary>(find.byKey(visualRootKey));
              final im = await b.toImage(pixelRatio: 2);
              final d = await im.toByteData(format: ui.ImageByteFormat.png);
              File('$out/${_cases.indexOf(c)}_${w.toInt()}_${dark ? 'dark' : 'light'}.png')
                ..parent.createSync(recursive: true)
                ..writeAsBytesSync(d!.buffer.asUint8List());
            });
            await done(t);
          }
        }
      }
    });
  }
}
