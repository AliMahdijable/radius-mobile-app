import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import '../../../api/portal_services_api.dart' show ServiceImage;

/// «موقع المكتب» (١٠ ديسمبر ٢٠٢٦ — المالك: «ضيف ع الاقل ٣ صور للمكتب … ع ان تنضغط لاقل حجم»): صور المكتب تُضغط هنا قبل الرفع
/// لأصغر حجمٍ يبقى واضحاً — أطول ضلعٍ [officePhotoMaxSide] ثمّ أصغر، JPEG بجودة 72 نزولاً حتى ≤ [officePhotoMaxBytes] (غالباً ٨٠–١٥٠
/// ك.ب)، ومصغّرةٌ [officeThumbSide] ≤ [officeThumbMaxBytes] لشريط الصور عند المشترك؛ بلا EXIF (موقع الكاميرا لا يُرفع). والخادم
/// (server/portalOffice.js) يفحص بايتاتها (≤ ٣٠٠ ك.ب و٤٨ ك.ب). وصورة الخريطة المصغّرة للمشترك تُرسم هنا عند الحفظ من بلاط
/// OpenStreetMap (720×320 بتكبير 17) كالموقع — فالمشترك يحمّل صورةً واحدة صغيرة.

const officePhotoMaxSide = 1280;
const officePhotoMaxBytes = 220 * 1024;
const officePhotoMinSide = 160;
const officeThumbSide = 320;
const officeThumbMaxBytes = 40 * 1024;

class OfficePhotoError implements Exception {
  const OfficePhotoError(this.reason);

  /// decode · too-big · small
  final String reason;

  @override
  String toString() => 'OfficePhotoError($reason)';
}

/// صورة المكتب مضغوطةً ومصغّرتها.
class PreparedOfficePhoto {
  const PreparedOfficePhoto(this.image, this.thumb, this.width, this.height);
  final ServiceImage image;
  final ServiceImage thumb;
  final int width;
  final int height;
  int get bytes => image.bytes.length;
}

img.Image _fit(img.Image im, int side) {
  if (math.max(im.width, im.height) <= side) return im;
  return im.width >= im.height
      ? img.copyResize(im, width: side, interpolation: img.Interpolation.average)
      : img.copyResize(im, height: side, interpolation: img.Interpolation.average);
}

img.Image _flatten(img.Image im) {
  if (!im.hasAlpha) return im;
  final flat = img.Image(width: im.width, height: im.height, numChannels: 3);
  img.fill(flat, color: img.ColorRgb8(255, 255, 255));
  img.compositeImage(flat, im);
  return flat;
}

Uint8List? _smallest(img.Image im, int maxBytes, List<int> qualities) {
  for (final q in qualities) {
    final jpg = img.encodeJpg(im, quality: q);
    if (jpg.length <= maxBytes) return jpg;
  }
  return null;
}

/// صورةٌ كما اختيرت ⇒ الصورة والمصغّرة مضغوطتين. نقيّة (تُشغَّل في معزل). [OfficePhotoError] = تعذّرت.
PreparedOfficePhoto prepareOfficePhoto(Uint8List raw) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(raw);
  } catch (_) {
    decoded = null;
  }
  if (decoded == null || decoded.width == 0 || decoded.height == 0) throw const OfficePhotoError('decode');
  final base = _flatten(img.bakeOrientation(decoded));
  if (math.min(base.width, base.height) < officePhotoMinSide) throw const OfficePhotoError('small');
  base.exif = img.ExifData();
  base.iccProfile = null;
  for (final side in const [officePhotoMaxSide, 1080, 900, 720]) {
    final im = _fit(base, side);
    final jpg = _smallest(im, officePhotoMaxBytes, const [72, 64, 56, 48]);
    if (jpg == null) continue;
    final small = _fit(base, officeThumbSide);
    final thumb = _smallest(small, officeThumbMaxBytes, const [62, 52, 42]);
    if (thumb == null) throw const OfficePhotoError('too-big');
    return PreparedOfficePhoto(ServiceImage(jpg, 'image/jpeg'), ServiceImage(thumb, 'image/jpeg'), im.width, im.height);
  }
  throw const OfficePhotoError('too-big');
}

(PreparedOfficePhoto?, String?) _prepareInIsolate(Uint8List raw) {
  try {
    return (prepareOfficePhoto(raw), null);
  } on OfficePhotoError catch (e) {
    return (null, e.reason);
  } catch (_) {
    return (null, 'decode');
  }
}

/// يختار حتى [max] صور من المعرض ويضغطها. فارغة = ألغى. الصورة التي تعذّرت تُرجع خطأها بمكانها.
typedef OfficePhotoPicker = Future<List<(PreparedOfficePhoto?, String?)>> Function(int max);

Future<List<(PreparedOfficePhoto?, String?)>> pickOfficePhotos(int max) async {
  if (max <= 0) return const [];
  List<XFile> files;
  try {
    files = await ImagePicker().pickMultiImage(
      maxWidth: 2400,
      maxHeight: 2400,
      imageQuality: 95,
      requestFullMetadata: false,
      limit: max >= 2 ? max : null,
    );
  } catch (_) {
    return const [(null, 'decode')];
  }
  final out = <(PreparedOfficePhoto?, String?)>[];
  for (final f in files.take(max)) {
    final raw = await f.readAsBytes();
    if (raw.isEmpty) {
      out.add((null, 'decode'));
      continue;
    }
    try {
      out.add(await compute(_prepareInIsolate, raw));
    } catch (_) {
      out.add((null, 'decode'));
    }
  }
  return out;
}

// ───────────── صورة الخريطة المصغّرة ─────────────

const officeMapZoom = 17;
const officeMapWidth = 720;
const officeMapHeight = 320;

/// موضع النقطة بالبكسل على عالم البلاط بتكبيرٍ [z] (Web Mercator).
(double, double) officeWorldPx(double lat, double lng, int z) {
  final n = math.pow(2, z) * 256.0;
  final s = math.min(math.max(math.sin(lat * math.pi / 180), -0.9999), 0.9999);
  return ((lng + 180) / 360 * n, (0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)) * n);
}

/// البلاطات التي تغطّي الإطار ومركزه النقطة: (x, y, dx, dy) — dx/dy موضعها على اللوحة.
List<(int, int, int, int)> officeMapTiles(double lat, double lng,
    {int z = officeMapZoom, int w = officeMapWidth, int h = officeMapHeight}) {
  final (cx, cy) = officeWorldPx(lat, lng, z);
  final left = cx - w / 2;
  final top = cy - h / 2;
  final n = 1 << z;
  final out = <(int, int, int, int)>[];
  for (var ty = (top / 256).floor(); ty <= ((top + h - 1) / 256).floor(); ty++) {
    if (ty < 0 || ty >= n) continue;
    for (var tx = (left / 256).floor(); tx <= ((left + w - 1) / 256).floor(); tx++) {
      out.add((((tx % n) + n) % n, ty, (tx * 256 - left).round(), (ty * 256 - top).round()));
    }
  }
  return out;
}

/// البلاط (بايتات PNG بترتيب [officeMapTiles]) ⇒ صورة الخريطة JPEG مع إسناد OpenStreetMap. نقيّة. null = تعذّر.
Uint8List? composeOfficeMap(List<(Uint8List, int, int)> tiles) {
  final canvas = img.Image(width: officeMapWidth, height: officeMapHeight, numChannels: 3);
  img.fill(canvas, color: img.ColorRgb8(238, 240, 236));
  for (final (bytes, dx, dy) in tiles) {
    img.Image? t;
    try {
      t = img.decodeImage(bytes);
    } catch (_) {
      t = null; // بايتاتٌ ليست صورة (فاحص PSD يرمي على المبتور)
    }
    if (t == null) return null;
    img.compositeImage(canvas, t, dstX: dx, dstY: dy);
  }
  img.fillRect(canvas, x1: 0, y1: officeMapHeight - 22, x2: 150, y2: officeMapHeight - 1, color: img.ColorRgb8(255, 255, 255));
  img.drawString(canvas, '(c) OpenStreetMap', font: img.arial14, x: 6, y: officeMapHeight - 19, color: img.ColorRgb8(51, 65, 85));
  for (final q in const [78, 70, 60]) {
    final jpg = img.encodeJpg(canvas, quality: q);
    if (jpg.length <= 120 * 1024) return jpg;
  }
  return null;
}

Uint8List? _composeInIsolate(List<(Uint8List, int, int)> tiles) {
  try {
    return composeOfficeMap(tiles);
  } catch (_) {
    return null;
  }
}

/// يرسم صورة الخريطة المصغّرة للمشترك. null = تعذّر البلاط (الحفظ يمضي بلا صورة).
typedef OfficeMapRenderer = Future<ServiceImage?> Function(double lat, double lng);

final Dio _tiles = Dio(BaseOptions(
  connectTimeout: const Duration(seconds: 8),
  receiveTimeout: const Duration(seconds: 10),
  responseType: ResponseType.bytes,
  // شرط استعمال OpenStreetMap: التعريف بالتطبيق — كشاشة اختيار الموقع.
  headers: {'User-Agent': 'com.mysvcs.radMysvcs'},
));

Future<ServiceImage?> renderOfficeMapImage(double lat, double lng) async {
  try {
    final plan = officeMapTiles(lat, lng);
    final got = await Future.wait(plan.map((t) async {
      final r = await _tiles.get<List<int>>('https://tile.openstreetmap.org/$officeMapZoom/${t.$1}/${t.$2}.png');
      final data = r.data;
      if (r.statusCode != 200 || data == null || data.isEmpty) throw StateError('tile');
      return (Uint8List.fromList(data), t.$3, t.$4);
    }));
    final jpg = await compute(_composeInIsolate, got);
    return jpg == null ? null : ServiceImage(jpg, 'image/jpeg');
  } catch (e) {
    if (kDebugMode) debugPrint('[office-map] $e');
    return null;
  }
}
