import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/brand_badge.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_image.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_image_bounds.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_image_huawei_catalog.dart';
import 'package:rad_mysvcs/theme/colors.dart';

/// «صور الأجهزة تملي مربّعها بلا تشويه» + «صور بدالات هواوي» (المالك ١٨ ديسمبر).
void main() {
  const exts = ['.png', '.webp', '.jpg', '.jpeg', '.gif'];
  List<String> onDisk() => [
        for (final f in Directory('assets/devices-images').listSync(recursive: true).whereType<File>())
          if (exts.any((e) => f.path.toLowerCase().endsWith(e)) && !f.uri.pathSegments.last.startsWith('.'))
            f.path.substring('assets/devices-images/'.length),
      ]..sort();

  group('حدود الصور (tool/device_image_bounds.py)', () {
    test('لكلّ صورةٍ على القرص حدودٌ — صورةٌ أُضيفت بلا إعادة المولِّد تظهر بهامشها', () {
      final missing = onDisk().where((f) => !kDeviceImageBounds.containsKey(f)).toList();
      expect(missing, isEmpty, reason: 'أعِد: /usr/bin/python3 tool/device_image_bounds.py');
    });

    test('ولا حدود لصورةٍ ليست على القرص', () {
      final disk = onDisk().toSet();
      expect(kDeviceImageBounds.keys.where((k) => !disk.contains(k)).toList(), isEmpty);
    });

    test('الحدود داخل الصورة وغير فارغة', () {
      final bad = <String>[];
      kDeviceImageBounds.forEach((f, b) {
        final ok = b.length == 6 && b[0] > 0 && b[1] > 0 && 0 <= b[2] && b[2] < b[4] && b[4] <= b[0] && 0 <= b[3] && b[3] < b[5] &&
            b[5] <= b[1];
        if (!ok) bad.add(f);
      });
      expect(bad, isEmpty);
    });
  });

  group('صور بدالات هواوي — مطابقةٌ تامّة وبوّابة المصنّع (كـBDCOM)', () {
    test('لكلّ طرازٍ ملفّه، ولا ملفّ يتيم في huawei/', () {
      for (final f in kHuaweiCatalog.values) {
        expect(File('assets/devices-images/$f').existsSync(), isTrue, reason: f);
      }
      final files = onDisk().where((f) => f.startsWith('huawei/')).toSet();
      expect(files, kHuaweiCatalog.values.toSet());
    });

    test('السجلّ الحيّ (other · MA5608T) والكتابات الشائعة ⇒ صورته', () {
      expect(DeviceImage.assetFor('MA5608T', brand: 'other'), 'huawei/MA5608T.webp');
      expect(DeviceImage.assetFor('SmartAX MA5608T R017', brand: 'huawei'), 'huawei/MA5608T.webp');
      expect(DeviceImage.assetFor('ma5683t', brand: 'huawei'), 'huawei/MA5683T.webp');
      expect(DeviceImage.assetFor('Huawei MA5680T OLT', brand: 'other'), 'huawei/MA5680T.webp');
      for (final m in ['MA5800-X2', 'MA5800 X2', 'MA5800X2', 'ma5800_x2']) {
        expect(DeviceImage.assetFor(m, brand: 'huawei'), 'huawei/MA5800-X2.webp', reason: m);
      }
      expect(DeviceImage.assetFor('MA5800-X17', brand: 'huawei'), 'huawei/MA5800-X17.webp');
    });

    test('لا مطابقة قريبة: اسم العائلة، EA5800، رقم فتحاتٍ آخر، ومن داخل كلمة', () {
      expect(DeviceImage.assetFor('MA5600T', brand: 'huawei'), isNull);
      expect(DeviceImage.assetFor('EA5800-X2', brand: 'huawei'), isNull);
      expect(DeviceImage.assetFor('MA5800-X3', brand: 'huawei'), isNull);
      expect(DeviceImage.assetFor('MA5800', brand: 'huawei'), isNull);
      expect(DeviceImage.huaweiTokens('XMA5608T MA5608TX'), isEmpty);
    });

    test('بوّابة المصنّع: رمز هواوي على سجلٍّ لعلامةٍ أخرى لا يأخذ صورتها', () {
      expect(DeviceImage.assetFor('MA5608T', brand: 'mikrotik'), isNull);
      expect(DeviceImage.assetFor('MA5608T', brand: 'ubnt'), isNull);
      expect(DeviceImage.allAssets, containsAll(kHuaweiCatalog.values));
    });
  });

  group('الرسم: يملأ المربّع بلا تشويه', () {
    Future<void> pump(WidgetTester t, String brand, String? model, {double size = 96}) async {
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: DeviceImage(brand: brand, model: model, size: size)))));
      await t.pump();
    }

    // مستطيل الجهاز المرسوم = موضع Positioned + حدوده × المقياس
    Rect content(WidgetTester t, Positioned p, String file) {
      final b = kDeviceImageBounds[file]!;
      final scale = p.width! / b[0];
      return Rect.fromLTRB(p.left! + b[2] * scale, p.top! + b[3] * scale, p.left! + b[4] * scale, p.top! + b[5] * scale);
    }

    testWidgets('عريض (MA5800-X2): بعرض المربّع كاملاً بلا تمطيط، وخلفه ألوانه ٣×٣ ممدودةً على المربّع (لا تغبيش حيّ)', (t) async {
      await pump(t, 'huawei', 'MA5800-X2');
      expect(find.byType(ImageFiltered), findsNothing);
      final bg = find.byWidgetPredicate((w) => w is Image && w.image is DeviceImageBlur);
      expect(bg, findsOneWidget);
      final bgImage = t.widget<Image>(bg);
      expect(bgImage.image, const DeviceImageBlur('huawei/MA5800-X2.webp'));
      expect(bgImage.fit, BoxFit.fill);
      expect(bgImage.filterQuality, FilterQuality.medium, reason: 'none ⇒ مربّعاتٌ ظاهرة بدل التدرّج');
      expect(t.getSize(bg), const Size(96, 96));
      final ps = t.widgetList<Positioned>(find.descendant(of: find.byType(DeviceImageFill), matching: find.byType(Positioned))).toList();
      final front = ps.last;
      final r = content(t, front, 'huawei/MA5800-X2.webp');
      expect(r.left, closeTo(0, 0.5));
      expect(r.right, closeTo(96, 0.5));
      final b = kDeviceImageBounds['huawei/MA5800-X2.webp']!;
      expect(r.width / r.height, closeTo((b[4] - b[2]) / (b[5] - b[3]), 0.001), reason: 'النسبة كما هي — لا تمطيط');
      expect(r.height, lessThan(96));
      expect(t.takeException(), isNull);
    });

    testWidgets('مربّعٌ تقريباً (MA5680T): يغطّي المربّع كلّه بلا خلفيّةٍ مضبّبة', (t) async {
      await pump(t, 'huawei', 'MA5680T');
      expect(find.byType(ImageFiltered), findsNothing);
      expect(find.byWidgetPredicate((w) => w is Image && w.image is DeviceImageBlur), findsNothing);
      final front = t.widget<Positioned>(find.descendant(of: find.byType(DeviceImageFill), matching: find.byType(Positioned)));
      final r = content(t, front, 'huawei/MA5680T.webp');
      expect(r.left, lessThanOrEqualTo(0.5));
      expect(r.top, lessThanOrEqualTo(0.5));
      expect(r.right, greaterThanOrEqualTo(95.5));
      expect(r.bottom, greaterThanOrEqualTo(95.5));
      expect(t.takeException(), isNull);
    });

    testWidgets('بلا صورة ⇒ شارة العلامة كما كانت', (t) async {
      await pump(t, 'huawei', 'MA5600T');
      expect(find.byType(BrandBadge), findsOneWidget);
      expect(find.byType(DeviceImageFill), findsNothing);
    });

    testWidgets('لون المربّع: رماديٌّ هادئ بالنهاري (الأجهزة البيضاء تبين)، والسطح الغائر بالليليّ، وسيسكو بلا مربّع', (t) async {
      Color? tile(String brand, String model) {
        final c = t.widget<Container>(find.descendant(of: find.byType(DeviceImage), matching: find.byType(Container)).first);
        return (c.decoration as BoxDecoration?)?.color;
      }

      addTearDown(() => AppColors.setDarkMode(false));
      for (final dark in [false, true]) {
        AppColors.setDarkMode(dark);
        await pump(t, 'ubnt', 'NBE-5AC-16');
        expect(tile('ubnt', 'NBE-5AC-16'), dark ? AppColors.surfaceSunken : AppColors.borderSoft);
        expect(DeviceImage.tileColor, dark ? AppColors.surfaceSunken : AppColors.borderSoft);
        await pump(t, 'cisco', 'WS-C3850-48T');
        expect(tile('cisco', 'WS-C3850-48T'), Colors.transparent);
      }
    });

    test('العتبة: 0.8–1.25 مربّعٌ تقريباً', () {
      expect(DeviceImageFill.squareish(1.0), isTrue);
      expect(DeviceImageFill.squareish(1.25), isTrue);
      expect(DeviceImageFill.squareish(1.3), isFalse);
      expect(DeviceImageFill.squareish(0.79), isFalse);
    });
  });

  // d9 (١٨ ديسمبر): `ImageFiltered` خلف كلّ صورةٍ عريضة = طبقةٌ خارج الشاشة + تمريرتا تغبيش لكلّ صورةٍ بكلّ إطار تمرير —
  // بقائمة الأجهزة عشراتٌ منها، وسرعة القسم أولويّة المالك (وسابقة تعليقٍ على PowerVR). البديل ألوانٌ محسوبةٌ بالمولِّد.
  group('خلفيّة الصورة العريضة بلا تغبيشٍ حيّ', () {
    bool squareish(List<int> b) => DeviceImageFill.squareish((b[4] - b[2]) / (b[5] - b[3]));

    test('لكلّ صورةٍ عريضةٍ/طويلةٍ ألوانها ٣×٣، ولا ألوان لمربّعةٍ ولا لملفٍّ غير موجود', () {
      final need = {for (final e in kDeviceImageBounds.entries) if (!squareish(e.value)) e.key};
      expect(need, isNotEmpty);
      expect(kDeviceImageBlur.keys.toSet(), need, reason: 'أعِد: /usr/bin/python3 tool/device_image_bounds.py');
      final bad = [for (final e in kDeviceImageBlur.entries) if (e.value.length != DeviceImageBlur.side * DeviceImageBlur.side) e.key];
      expect(bad, isEmpty);
    });

    test('الألوان مضروبةٌ بالشفافيّة كما يطلبها ImageDescriptor.raw (كلّ قناةٍ ≤ ألفا)', () {
      final bad = <String>[];
      kDeviceImageBlur.forEach((f, v) {
        for (final c in v) {
          final r = c >> 24 & 0xFF, g = c >> 16 & 0xFF, b = c >> 8 & 0xFF, a = c & 0xFF;
          if (c < 0 || c > 0xFFFFFFFF || r > a || g > a || b > a) {
            bad.add(f);
            break;
          }
        }
      });
      expect(bad, isEmpty);
    });

    testWidgets('DeviceImageBlur يعطي صورة ٣×٣ بالبايتات نفسها (R,G,B,A)', (t) async {
      const file = 'huawei/MA5800-X2.webp';
      expect(DeviceImageBlur.pixels('ليس-موجوداً.png'), isNull);
      final got = await t.runAsync(() async {
        final done = Completer<ui.Image>();
        const DeviceImageBlur(file).resolve(ImageConfiguration.empty).addListener(ImageStreamListener(
            (info, _) => done.complete(info.image.clone()),
            onError: (e, s) => done.completeError(e, s)));
        final img = await done.future;
        final bytes = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
        final size = (img.width, img.height);
        img.dispose();
        return (size, bytes!.buffer.asUint8List());
      });
      expect(got!.$1, (3, 3));
      expect(got.$2, DeviceImageBlur.pixels(file));
      final first = kDeviceImageBlur[file]!.first;
      expect(got.$2.sublist(0, 4), [first >> 24 & 0xFF, first >> 16 & 0xFF, first >> 8 & 0xFF, first & 0xFF]);
    });

    testWidgets('قائمةٌ من صور أجهزةٍ عريضةٍ وطويلة (44/76/180): لا طبقة تغبيشٍ ولا مرشّح في شجرة الطبقات', (t) async {
      const models = [
        ('huawei', 'MA5800-X2'),
        ('bdcom', 'P3600-04'),
        ('mikrotik', 'CCR1036-8G-2S+EM'),
        ('mikrotik', 'RBOmniTikPG-5HacD'),
        ('ruijie', 'RG-S2915-24GT4MS-L'),
        ('ubnt', 'nanostation m5'),
        ('cisco', 'WS-C3750E-24TD'),
      ];
      for (final (b, m) in models) {
        final f = DeviceImage.assetFor(m, brand: b);
        expect(f, isNotNull, reason: m);
        expect(squareish(kDeviceImageBounds[f]!), isFalse, reason: '$m يجب أن يكون عريضاً/طويلاً ليختبر الخلفيّة');
      }
      t.view.physicalSize = const Size(1200, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              for (final s in [44.0, 76.0, 180.0])
                for (final (b, m) in models) DeviceImage(brand: b, model: m, size: s),
            ]),
          ),
        ),
      ));
      await t.pump();
      expect(find.byType(DeviceImageFill), findsNWidgets(models.length * 3));
      expect(find.byWidgetPredicate((w) => w is Image && w.image is DeviceImageBlur), findsNWidgets(models.length * 3));
      expect(find.byType(ImageFiltered), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      final kinds = <Type>{};
      void walk(Layer? l) {
        if (l == null) return;
        kinds.add(l.runtimeType);
        if (l is ContainerLayer) {
          for (var c = l.firstChild; c != null; c = c.nextSibling) {
            walk(c);
          }
        }
      }

      walk(t.binding.renderViews.first.debugLayer);
      expect(kinds.intersection({ImageFilterLayer, BackdropFilterLayer, ColorFilterLayer, ShaderMaskLayer}), isEmpty,
          reason: 'كلّ واحدةٍ منها طبقةٌ خارج الشاشة بكلّ إطار');
      expect(t.takeException(), isNull);
    });
  });
}
