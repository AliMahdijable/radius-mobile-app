import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import '../../../api/portal_services_api.dart' show ServiceImage;

/// صورة الإعلان (٩ ديسمبر ٢٠٢٦ — «الإعلانات» ببوّابة المشترك): تُضغط هنا قبل الرفع كصورة الباقة، وبشكل النافذة:
/// الأطول من 4:5 يُقصّ من وسطه 4:5، والأعرض من 1.91:1 يُقصّ 1.91:1؛ أطول ضلعٍ [adImageMaxSide] ثمّ أصغر، JPEG بجودة 82 ثمّ 72
/// ثمّ 62 على خلفيّةٍ بيضاء، بلا EXIF — تحت [adImageMaxBytes] دائماً. الخادم (server/portalAds.js) يفحص بايتاتها (≤ 400 ك.ب،
/// 1600 بكسل، الشكل بين 0.75 و2، وأصغر ضلعٍ 240).

const adImageMaxSide = 1350;
const adImageMaxBytes = 300 * 1024;
const adImageMinSide = 240;

class AdImageError implements Exception {
  const AdImageError(this.reason);

  /// decode · too-big · small
  final String reason;

  @override
  String toString() => 'AdImageError($reason)';
}

/// الصورة بعد الضغط وأبعادها (لسطر «انضغطت» تحت المعاينة).
class PreparedAdImage {
  const PreparedAdImage(this.image, this.width, this.height, {this.cropped = false, this.sourceBytes = 0});
  final ServiceImage image;
  final int width;
  final int height;

  /// قُصّت لأنّها أطول من 4:5 أو أعرض من 1.91:1.
  final bool cropped;
  final int sourceBytes;
  int get bytes => image.bytes.length;
}

/// القصّ للمدى المسموح (x, y, w, h, cropped).
(int, int, int, int, bool) adCropBox(int w, int h) {
  final r = w / h;
  if (r < 0.8) {
    final ch = (w / 0.8).round();
    return (0, ((h - ch) / 2).round(), w, ch, true);
  }
  if (r > 1.91) {
    final cw = (h * 1.91).round();
    return (((w - cw) / 2).round(), 0, cw, h, true);
  }
  return (0, 0, w, h, false);
}

/// صورةٌ كما اختيرت ⇒ مضغوطةٌ جاهزةٌ للرفع. نقيّة (تُشغَّل في معزل). [AdImageError] = تعذّرت.
PreparedAdImage prepareAdImage(Uint8List raw, {int maxSide = adImageMaxSide, int maxBytes = adImageMaxBytes}) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(raw);
  } catch (_) {
    decoded = null; // بايتاتٌ ليست صورة (قد يرمي فكّ PSD/TIFF على ملفٍّ مقطوع)
  }
  if (decoded == null || decoded.width == 0 || decoded.height == 0) throw const AdImageError('decode');
  final base = img.bakeOrientation(decoded);
  final (x, y, cw, ch, cropped) = adCropBox(base.width, base.height);
  if (math.min(cw, ch) < adImageMinSide) throw const AdImageError('small');
  final box = cropped ? img.copyCrop(base, x: x, y: y, width: cw, height: ch) : base;
  final sides = <int>{maxSide, for (final s in const [1080, 900, 720]) if (s < maxSide) s};
  for (final side in sides) {
    var im = box;
    if (math.max(im.width, im.height) > side) {
      im = im.width >= im.height
          ? img.copyResize(im, width: side, interpolation: img.Interpolation.average)
          : img.copyResize(im, height: side, interpolation: img.Interpolation.average);
    }
    im.exif = img.ExifData();
    im.iccProfile = null;
    final flat = im.hasAlpha ? _flatten(im) : im;
    for (final q in const [82, 72, 62]) {
      final jpg = img.encodeJpg(flat, quality: q);
      if (jpg.length <= maxBytes) {
        return PreparedAdImage(ServiceImage(jpg, 'image/jpeg'), flat.width, flat.height,
            cropped: cropped, sourceBytes: raw.length);
      }
    }
  }
  throw const AdImageError('too-big');
}

/// على خلفيّةٍ بيضاء (JPEG بلا شفافيّة — لا سواد مكانها).
img.Image _flatten(img.Image im) {
  final flat = img.Image(width: im.width, height: im.height, numChannels: 3);
  img.fill(flat, color: img.ColorRgb8(255, 255, 255));
  img.compositeImage(flat, im);
  return flat;
}

(PreparedAdImage?, String?) _prepareInIsolate(Uint8List raw) {
  try {
    return (prepareAdImage(raw), null);
  } on AdImageError catch (e) {
    return (null, e.reason);
  } catch (_) {
    return (null, 'decode');
  }
}

/// يختار صورةً من المعرض ويضغطها. null = ألغى. [AdImageError] = تعذّرت.
typedef AdImagePicker = Future<PreparedAdImage?> Function();

Future<PreparedAdImage?> pickAdImage() async {
  final XFile? f;
  try {
    f = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 2400,
      maxHeight: 2400,
      imageQuality: 95,
      requestFullMetadata: false,
    );
  } catch (_) {
    throw const AdImageError('decode');
  }
  if (f == null) return null;
  final raw = await f.readAsBytes();
  if (raw.isEmpty) throw const AdImageError('decode');
  final (PreparedAdImage?, String?) r;
  try {
    r = await compute(_prepareInIsolate, raw);
  } catch (_) {
    throw const AdImageError('decode');
  }
  if (r.$1 == null) throw AdImageError(r.$2 ?? 'decode');
  return r.$1;
}
