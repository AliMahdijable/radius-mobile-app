import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

/// خلفيّات صور الأجهزة (١٨ ديسمبر، المالك «اي ويها» لإزالة الأبيض): لا صورة بخلفيّةٍ معتمةٍ على حافّتها — بيضاء/فاتحة
/// (مربّعٌ أبيض بالوضع الداكن) أو بلونٍ واحد (٣٦٢ صورة يوبيكويتي فقدت شفافيّتها في تصغير الحجم ٤ أكتوبر `aa0010b5` فصارت
/// مربّعاً فيروزيّاً 4C6971 بالوضعين حتى ١٨ ديسمبر). القياس نفسه في `tool/device_image_cutout.py --check`.
///
/// صورةٌ جديدة تُسقطه ⇒ `/usr/bin/python3 tool/device_image_cutout.py <المسار>` (أو `--composite` لصورةٍ تسويقيّة) ثمّ
/// راجعها بالعين على خلفيّةٍ داكنة. ⚠️ القياس لا يرى خلفيّةً مشبعة اللون (وهجٌ أزرق): `olt/FD1601GS.jpg` و`olt/FD1801TS.jpg`
/// («عصا» فضّيّة على وهجٍ أزرق) باقيتان كما هما عمداً — صورةٌ كهذه تُراجع بالعين.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // مقصودةٌ بالاسم — وكلّ اسمٍ هنا يجب أن يُسقط القياس فعلاً (لا تبقى استثناءاتٌ ميتة).
  const allowed = <String, String>{
    'Catalyst 2960-S.webp': 'الجهاز يملأ الصورة: سطحه الرماديّ الفاتح هو ما على الحافّة، وخلفيّتها شُفّفت',
    'olt/FD1608Y.jpg': 'مشهدٌ (سماءٌ وبيوتٌ وزرع) لا خلفيّة',
  };

  const exts = ['.png', '.webp', '.jpg', '.jpeg', '.gif'];

  Future<(double, double)> ringStats(File f) async {
    final codec = await ui.instantiateImageCodec(f.readAsBytesSync());
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    final w = image.width, h = image.height;
    final px = (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!.buffer.asUint8List();
    image.dispose();
    final ring = <int>[];
    void at(int x, int y) => ring.add((y * w + x) * 4);
    for (var x = 0; x < w; x++) {
      at(x, 0);
      at(x, h - 1);
    }
    for (var y = 0; y < h; y++) {
      at(0, y);
      at(w - 1, y);
    }
    var light = 0;
    final opaque = <int>[];
    for (final i in ring) {
      final r = px[i], g = px[i + 1], b = px[i + 2], a = px[i + 3];
      if (a < 200) continue;
      opaque.add(i);
      final lo = [r, g, b].reduce((p, q) => p < q ? p : q), hi = [r, g, b].reduce((p, q) => p > q ? p : q);
      if (lo >= 200 && hi - lo <= 60) light++;
    }
    var uniform = 0;
    if (opaque.isNotEmpty) {
      final counts = <int, int>{};
      int key(int i) => (px[i] >> 3) << 16 | (px[i + 1] >> 3) << 8 | (px[i + 2] >> 3);
      for (final i in opaque) {
        counts.update(key(i), (v) => v + 1, ifAbsent: () => 1);
      }
      final m = counts.entries.reduce((p, q) => q.value > p.value ? q : p).key;
      final mr = m >> 16, mg = m >> 8 & 0xFF, mb = m & 0xFF;
      for (final i in opaque) {
        if (((px[i] >> 3) - mr).abs() <= 1 && ((px[i + 1] >> 3) - mg).abs() <= 1 && ((px[i + 2] >> 3) - mb).abs() <= 1) {
          uniform++;
        }
      }
    }
    return (light / ring.length, uniform / ring.length);
  }

  test('لا صورة جهازٍ بخلفيّةٍ معتمةٍ فاتحةٍ أو بلونٍ واحد على حافّتها (عدا المقصود بالاسم)', () async {
    final flagged = <String, String>{};
    var n = 0;
    for (final f in Directory('assets/devices-images').listSync(recursive: true).whereType<File>()) {
      final name = f.uri.pathSegments.last;
      if (name.startsWith('.') || !exts.any((e) => name.toLowerCase().endsWith(e))) continue;
      n++;
      final (light, uniform) = await ringStats(f);
      if (light >= 0.5 || uniform >= 0.9) {
        flagged[f.path.substring('assets/devices-images/'.length)] =
            'فاتحة ${(light * 100).round()}٪ · لونٌ واحد ${(uniform * 100).round()}٪';
      }
    }
    expect(n, greaterThan(700));
    expect(flagged.keys.toSet().difference(allowed.keys.toSet()), isEmpty,
        reason: 'شفّف خلفيّتها: /usr/bin/python3 tool/device_image_cutout.py <المسار> — $flagged');
    expect(allowed.keys.toSet().difference(flagged.keys.toSet()), isEmpty, reason: 'استثناءٌ لم يعد لازماً — احذفه');
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('صور يوبيكويتي شفّافةٌ كما كانت قبل ٤ أكتوبر (لا مربّعٌ فيروزيّ)', () async {
    final dir = Directory('assets/devices-images/ubnt');
    final files = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.png')).toList();
    expect(files.length, greaterThan(300));
    var transparentCorners = 0;
    for (final f in files) {
      final codec = await ui.instantiateImageCodec(f.readAsBytesSync());
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      final px = (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!.buffer.asUint8List();
      image.dispose();
      if (Uint8List.sublistView(px, 0, 4)[3] == 0) transparentCorners++;
    }
    expect(transparentCorners, files.length, reason: 'زاوية كلّ صورة شفّافة');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
