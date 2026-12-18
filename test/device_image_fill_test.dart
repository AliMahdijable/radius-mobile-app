import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/brand_badge.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_image.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_image_bounds.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_image_huawei_catalog.dart';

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

    testWidgets('عريض (MA5800-X2): بعرض المربّع كاملاً بلا تمطيط، وخلفه الصورة نفسها مضبّبة', (t) async {
      await pump(t, 'huawei', 'MA5800-X2');
      expect(find.byType(ImageFiltered), findsOneWidget);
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

    test('العتبة: 0.8–1.25 مربّعٌ تقريباً', () {
      expect(DeviceImageFill.squareish(1.0), isTrue);
      expect(DeviceImageFill.squareish(1.25), isTrue);
      expect(DeviceImageFill.squareish(1.3), isFalse);
      expect(DeviceImageFill.squareish(0.79), isFalse);
    });
  });
}
