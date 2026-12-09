import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'portal_services_api.dart' show ServiceImage;

/// «موقع المكتب» ببوّابة المشترك (١٠ ديسمبر ٢٠٢٦ — المالك: «… نضيف لوكيشن المكتب يحدد نقطه ع كوكل ماب او يكتب احداثيات او شي
/// ثاني وبتطبيق المشترك يطلعله موقع المكتب ويكدر يفتحه برامج كوكل ماب او ويز او يشارك الموقع» ثمّ «… وخلي زر تحديد موقعي …
/// وضيف ع الاقل ٣ صور للمكتب … ع ان تنضغط لاقل حجم»). عقد server/portalOffice.js (9b85b805):
///
///   GET    /api/v2/portal/office → {success, enabled, available, office:{lat,lng,address,map:{url,w,h},photos:[{id,url,thumb,w,h}],
///          links}, limits:{photosMax, addressMax}}
///   PUT    /api/v2/portal/office {lat, lng, address, map_image?} · DELETE /api/v2/portal/office (النقطة والوصف والخريطة؛ الصور تبقى)
///   POST   /api/v2/portal/office/resolve {text} → {success, found, lat, lng, source} | {success, found:false, code, message}
///   POST   /api/v2/portal/office/photos {image, thumb} · DELETE …/photos/:id · PUT …/photos/order {ids}
/// كلّ كتابةٍ تردّ office كما صار. الصور مسارٌ نسبيّ (/api/portal/office-img/…) يُكمَّل بعنوان الخادم.

enum OfficeLoad { ok, off, unavailable, denied, failed }

class OfficePhoto {
  const OfficePhoto({required this.id, required this.url, required this.thumb, this.width = 0, this.height = 0});
  final int id;
  final String url;
  final String thumb;
  final int width;
  final int height;

  static OfficePhoto? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final url = _abs(raw['url']);
    if (id is! int || id <= 0 || url == null) return null;
    return OfficePhoto(
      id: id,
      url: url,
      thumb: _abs(raw['thumb']) ?? url,
      width: raw['w'] is int ? raw['w'] as int : 0,
      height: raw['h'] is int ? raw['h'] as int : 0,
    );
  }
}

class Office {
  const Office({this.lat, this.lng, this.address, this.mapUrl, this.photos = const []});
  final double? lat;
  final double? lng;
  final String? address;

  /// صورة الخريطة المصغّرة كما يراها المشترك (null = لم تُرسم).
  final String? mapUrl;
  final List<OfficePhoto> photos;

  bool get hasLocation => lat != null && lng != null;

  static const empty = Office();

  static Office fromJson(Object? raw) {
    if (raw is! Map) return empty;
    double? n(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
    final lat = n(raw['lat']);
    final lng = n(raw['lng']);
    final ok = lat != null && lng != null && lat.abs() <= 90 && lng.abs() <= 180;
    final map = raw['map'];
    final address = raw['address'];
    return Office(
      lat: ok ? lat : null,
      lng: ok ? lng : null,
      address: address is String && address.trim().isNotEmpty ? address.trim() : null,
      mapUrl: ok && map is Map ? _abs(map['url']) : null,
      photos: [
        if (raw['photos'] is List)
          for (final p in raw['photos'] as List)
            if (OfficePhoto.fromJson(p) case final x?) x,
      ],
    );
  }
}

class OfficeLimits {
  const OfficeLimits({this.photosMax = 6, this.addressMax = 200});
  final int photosMax;
  final int addressMax;

  static OfficeLimits fromJson(Object? raw) {
    if (raw is! Map) return const OfficeLimits();
    final p = raw['photosMax'];
    final a = raw['addressMax'];
    return OfficeLimits(
      photosMax: p is int && p > 0 && p <= 20 ? p : 6,
      addressMax: a is int && a > 0 && a <= 1000 ? a : 200,
    );
  }
}

/// نتيجة «قراءة» نصٍّ ملصوق: نقطةٌ (ومصدرها: coords · dms · link · page · search) أو رسالة الخادم.
class OfficeResolve {
  const OfficeResolve({this.lat, this.lng, this.source, this.message});
  final double? lat;
  final double? lng;
  final String? source;
  final String? message;
  bool get found => lat != null && lng != null;
}

typedef OfficeWrite = ({bool ok, Office? office, bool denied, String? message});

class PortalOfficeApi {
  PortalOfficeApi._();

  static const path = '/api/v2/portal/office';

  static Future<({OfficeLoad state, Office office, OfficeLimits limits})> load() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(path);
      final b = r.data;
      if (r.statusCode == 403) return (state: OfficeLoad.denied, office: Office.empty, limits: const OfficeLimits());
      if (r.statusCode != 200 || b?['success'] != true) {
        return (state: OfficeLoad.failed, office: Office.empty, limits: const OfficeLimits());
      }
      final limits = OfficeLimits.fromJson(b?['limits']);
      if (b?['enabled'] != true) return (state: OfficeLoad.off, office: Office.empty, limits: limits);
      if (b?['available'] == false) return (state: OfficeLoad.unavailable, office: Office.empty, limits: limits);
      return (state: OfficeLoad.ok, office: Office.fromJson(b?['office']), limits: limits);
    } catch (e) {
      _log('load', e);
      return (state: OfficeLoad.failed, office: Office.empty, limits: const OfficeLimits());
    }
  }

  /// [mapImage]: صورة الخريطة المصغّرة للمشترك (null ⇒ تُحفظ النقطة بلاها؛ وإن تحرّكت النقطة تسقط القديمة).
  static Future<OfficeWrite> save({required double lat, required double lng, String? address, ServiceImage? mapImage}) =>
      _write(() => ApiClient.dio.put<Map<String, dynamic>>(path, data: {
            'lat': lat,
            'lng': lng,
            'address': (address ?? '').trim().isEmpty ? null : address!.trim(),
            if (mapImage != null) 'map_image': mapImage.dataUrl,
          }));

  static Future<OfficeWrite> clear() => _write(() => ApiClient.dio.delete<Map<String, dynamic>>(path));

  static Future<OfficeWrite> addPhoto(ServiceImage image, ServiceImage thumb) =>
      _write(() => ApiClient.dio.post<Map<String, dynamic>>('$path/photos', data: {'image': image.dataUrl, 'thumb': thumb.dataUrl}));

  static Future<OfficeWrite> removePhoto(int id) => _write(() => ApiClient.dio.delete<Map<String, dynamic>>('$path/photos/$id'));

  static Future<OfficeWrite> order(List<int> ids) =>
      _write(() => ApiClient.dio.put<Map<String, dynamic>>('$path/photos/order', data: {'ids': ids}));

  static Future<OfficeResolve> resolve(String text) async {
    try {
      final r = await ApiClient.dio.post<Map<String, dynamic>>('$path/resolve', data: {'text': text});
      final b = r.data;
      final lat = b?['lat'];
      final lng = b?['lng'];
      if (r.statusCode == 200 && b?['success'] == true && b?['found'] == true && lat is num && lng is num) {
        final s = b?['source'];
        return OfficeResolve(lat: lat.toDouble(), lng: lng.toDouble(), source: s is String ? s : null);
      }
      return OfficeResolve(message: _refusal(r));
    } catch (e) {
      _log('resolve', e);
      return const OfficeResolve();
    }
  }

  static Future<OfficeWrite> _write(Future<Response<Map<String, dynamic>>> Function() send) async {
    try {
      final r = await send();
      final b = r.data;
      if (r.statusCode == 200 && b?['success'] == true) {
        return (ok: true, office: Office.fromJson(b?['office']), denied: false, message: null);
      }
      return (ok: false, office: null, denied: r.statusCode == 403, message: _refusal(r));
    } catch (e) {
      _log('write', e);
      return (ok: false, office: null, denied: false, message: null);
    }
  }
}

String? _abs(Object? v) {
  if (v is! String) return null;
  final s = v.trim();
  if (RegExp(r'^/api/portal/office-img/[1-9][0-9]{0,9}-[0-9a-f]{12}\.(?:webp|png|jpg)$').hasMatch(s)) return '${ApiClient.baseUrl}$s';
  return null;
}

String? _refusal(Response<Map<String, dynamic>> r) {
  final m = r.data?['message'];
  if (m is! String) return null;
  final t = m.trim();
  return t.isNotEmpty && RegExp(r'[؀-ۿ]').hasMatch(t) ? t : null;
}

void _log(String tag, Object e) {
  if (kDebugMode) debugPrint('[PortalOfficeApi] $tag: $e');
}
