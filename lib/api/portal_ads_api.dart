import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'portal_services_api.dart' show ServiceImage;

/// «الإعلانات» ببوّابة المشترك (٩ ديسمبر ٢٠٢٦ — المالك: «اضافة قسم جديد قسم الاعلانات بوابه المشترك يكدر الوكيل يضيف اعلان …
/// يظهر كبوب بالواجهه الصورة تنضغط وتنشر مده الاعلان ثابت محدد بمده» ثمّ «اي دخل الاعلانات بالنسخه»).
///
/// الوكيل ينشر صورةً بزرٍّ اختياريّ ومدّةٍ وجمهور، وتطلع لمشتركيه نافذةً فوق رئيسيّة تطبيق MyServices وموقعه — كتبويب الموقع
/// /v2 «الإعلانات» حرفاً. الخادم server/portalAds.js (53222e95): `GET/POST /api/v2/portal/ads` · `PUT …/:id` ·
/// `POST …/:id/(pause|resume|extend|copy)` · `DELETE …/:id`. القراءة لكلّ مستخدمي الحساب، والكتابة بـ`settings.edit`؛ والمفتاح
/// portal_ads مطفأ ⇒ `enabled:false` (لا تبويب). الصورة يضغطها التطبيق قبل الرفع (ad_image.dart)، والخادم يفحص بايتاتها.

enum AdsLoad { ok, off, unavailable, failed, denied }

/// الحال الآن (من الخادم): شغّال · مجدول · موقوفٌ من الوكيل · أوقفه فريق MyServices · انتهى.
enum AdState { live, scheduled, paused, stopped, ended }

enum AdActionType { none, renew, whatsapp, call, link }

enum AdAudienceType { all, managers, packages, status }

const adSubStatuses = ['active', 'expiring', 'expired'];

T _enumOf<T extends Enum>(List<T> values, Object? raw, T fallback) {
  final s = '$raw';
  for (final v in values) {
    if (v.name == s) return v;
  }
  return fallback;
}

class AdStats {
  const AdStats({this.viewers = 0, this.tappers = 0, this.requests = 0});
  final int viewers;
  final int tappers;
  final int requests;

  static AdStats fromJson(Object? raw) {
    if (raw is! Map) return const AdStats();
    int n(Object? v) => int.tryParse('$v') ?? 0;
    return AdStats(viewers: n(raw['viewers']), tappers: n(raw['tappers']), requests: n(raw['requests']));
  }
}

class PortalAd {
  const PortalAd({
    required this.id,
    required this.name,
    required this.startsAt,
    required this.endsAt,
    this.image,
    this.width,
    this.height,
    this.action = AdActionType.none,
    this.actionValue,
    this.audience = AdAudienceType.all,
    this.audienceValues = const [],
    this.frequency = 'daily',
    this.state = AdState.live,
    this.stats = const AdStats(),
  });

  final int id;
  final String name;

  /// عنوان الصورة المطلق على خادمنا (يحمل بصمتها) أو null.
  final String? image;
  final int? width;
  final int? height;
  final AdActionType action;
  final String? actionValue;
  final AdAudienceType audience;
  final List<String> audienceValues;

  /// daily · once
  final String frequency;
  final DateTime startsAt;
  final DateTime endsAt;
  final AdState state;
  final AdStats stats;

  /// العرض ÷ الارتفاع (4:5 افتراضاً).
  double get aspect => (width ?? 0) > 0 && (height ?? 0) > 0 ? width! / height! : 0.8;

  bool get editable => state != AdState.ended && state != AdState.stopped;

  static PortalAd? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = int.tryParse('${raw['id']}');
    final name = (raw['name'] ?? '').toString().trim();
    final s = int.tryParse('${raw['starts_at']}');
    final e = int.tryParse('${raw['ends_at']}');
    if (id == null || name.isEmpty || s == null || e == null) return null;
    final img = (raw['image'] ?? '').toString().trim();
    final action = raw['action'] is Map ? raw['action'] as Map : const {};
    final aud = raw['audience'] is Map ? raw['audience'] as Map : const {};
    final values = aud['values'] is List ? [for (final v in aud['values'] as List) '$v'] : const <String>[];
    final w = int.tryParse('${raw['w']}');
    final h = int.tryParse('${raw['h']}');
    final av = action['value'];
    return PortalAd(
      id: id,
      name: name,
      image: img.isEmpty ? null : (img.startsWith('/') ? '${ApiClient.baseUrl}$img' : img),
      width: w != null && w > 0 ? w : null,
      height: h != null && h > 0 ? h : null,
      action: _enumOf(AdActionType.values, action['type'], AdActionType.none),
      actionValue: av == null || '$av'.trim().isEmpty ? null : '$av',
      audience: _enumOf(AdAudienceType.values, aud['type'], AdAudienceType.all),
      audienceValues: values,
      frequency: raw['frequency'] == 'once' ? 'once' : 'daily',
      startsAt: DateTime.fromMillisecondsSinceEpoch(s),
      endsAt: DateTime.fromMillisecondsSinceEpoch(e),
      state: _enumOf(AdState.values, raw['state'], AdState.ended),
      stats: AdStats.fromJson(raw['stats']),
    );
  }
}

class AdsLimits {
  const AdsLimits({this.maxLive = 3, this.durations = const [1, 3, 7, 14, 30], this.maxAheadDays = 60});
  final int maxLive;
  final List<int> durations;
  final int maxAheadDays;

  static AdsLimits fromJson(Object? raw) {
    if (raw is! Map) return const AdsLimits();
    final d = raw['durations'] is List
        ? [for (final x in raw['durations'] as List) if (int.tryParse('$x') case final v? when v > 0) v]
        : const <int>[];
    return AdsLimits(
      maxLive: int.tryParse('${raw['maxLive']}') ?? 3,
      durations: d.isEmpty ? const [1, 3, 7, 14, 30] : d,
      maxAheadDays: int.tryParse('${raw['maxAheadDays']}') ?? 60,
    );
  }
}

/// ما يُرسل للخادم عند الإنشاء والتعديل (كـadBody بالموقع).
class AdDraft {
  const AdDraft({
    required this.name,
    this.action = AdActionType.none,
    this.actionValue,
    this.audience = AdAudienceType.all,
    this.audienceValues = const [],
    this.frequency = 'daily',
  });

  final String name;
  final AdActionType action;
  final String? actionValue;
  final AdAudienceType audience;
  final List<String> audienceValues;
  final String frequency;

  Map<String, dynamic> toJson() => {
        'name': name.replaceAll(RegExp(r'\s+'), ' ').trim(),
        'action_type': action.name,
        'action_value': action == AdActionType.none ? null : actionValue,
        'audience_type': audience.name,
        'audience_values': audience == AdAudienceType.all ? const <String>[] : audienceValues,
        'frequency': frequency,
      };
}

typedef AdWrite = ({bool ok, PortalAd? ad, bool denied, String? message});

class PortalAdsApi {
  PortalAdsApi._();

  static const path = '/api/v2/portal/ads';
  static const nameMax = 40;

  static Future<({AdsLoad state, List<PortalAd> ads, AdsLimits limits})> list() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(path);
      final b = r.data;
      if (r.statusCode == 403) return (state: AdsLoad.denied, ads: const <PortalAd>[], limits: const AdsLimits());
      if (r.statusCode != 200 || b?['success'] != true) {
        return (state: AdsLoad.failed, ads: const <PortalAd>[], limits: const AdsLimits());
      }
      final limits = AdsLimits.fromJson(b?['limits']);
      if (b?['enabled'] != true) return (state: AdsLoad.off, ads: const <PortalAd>[], limits: limits);
      if (b?['available'] == false) return (state: AdsLoad.unavailable, ads: const <PortalAd>[], limits: limits);
      return (state: AdsLoad.ok, ads: _adsOf(b?['ads']), limits: limits);
    } catch (e) {
      _log('list', e);
      return (state: AdsLoad.failed, ads: const <PortalAd>[], limits: const AdsLimits());
    }
  }

  /// [start]: null = الآن.
  static Future<AdWrite> create(AdDraft d, {required ServiceImage image, required int days, DateTime? start}) =>
      _write(() => ApiClient.dio.post<Map<String, dynamic>>(path, data: {
            ...d.toJson(),
            'image': image.dataUrl,
            'days': days,
            'start': start == null ? 'now' : start.millisecondsSinceEpoch,
          }));

  /// [days]/[start] للمجدول وحده (الخادم يرفضهما بعد البداية).
  static Future<AdWrite> update(int id, AdDraft d, {ServiceImage? image, int? days, DateTime? start, bool timing = false}) =>
      _write(() => ApiClient.dio.put<Map<String, dynamic>>('$path/$id', data: {
            ...d.toJson(),
            if (image != null) 'image': image.dataUrl,
            if (timing && days != null) 'days': days,
            if (timing) 'start': start == null ? 'now' : start.millisecondsSinceEpoch,
          }));

  static Future<AdWrite> pause(int id) => _write(() => ApiClient.dio.post<Map<String, dynamic>>('$path/$id/pause', data: const {}));

  static Future<AdWrite> resume(int id) => _write(() => ApiClient.dio.post<Map<String, dynamic>>('$path/$id/resume', data: const {}));

  static Future<AdWrite> extend(int id, int days) =>
      _write(() => ApiClient.dio.post<Map<String, dynamic>>('$path/$id/extend', data: {'days': days}));

  /// نسخةٌ جديدة من إعلانٍ (المنتهي غالباً) بنفس الصورة والزرّ والجمهور، تبدأ الآن.
  static Future<AdWrite> copy(int id, int days) =>
      _write(() => ApiClient.dio.post<Map<String, dynamic>>('$path/$id/copy', data: {'days': days, 'start': 'now'}));

  static Future<({bool ok, bool denied, String? message})> remove(int id) async {
    try {
      final r = await ApiClient.dio.delete<Map<String, dynamic>>('$path/$id');
      if (r.statusCode == 200 && r.data?['success'] == true) return (ok: true, denied: false, message: null);
      return (ok: false, denied: r.statusCode == 403, message: _refusal(r));
    } catch (e) {
      _log('remove', e);
      return (ok: false, denied: false, message: null);
    }
  }

  static Future<AdWrite> _write(Future<Response<Map<String, dynamic>>> Function() send) async {
    try {
      final r = await send();
      final b = r.data;
      if ((r.statusCode == 200 || r.statusCode == 201) && b?['success'] == true) {
        return (ok: true, ad: PortalAd.fromJson(b?['ad']), denied: false, message: null);
      }
      return (ok: false, ad: null, denied: r.statusCode == 403, message: _refusal(r));
    } catch (e) {
      _log('write', e);
      return (ok: false, ad: null, denied: false, message: null);
    }
  }

  static List<PortalAd> _adsOf(Object? raw) {
    if (raw is! List) return const [];
    return [for (final x in raw) if (PortalAd.fromJson(x) case final a?) a];
  }
}

/// رقم واتساب/اتصال ⇒ أرقامٌ دوليّة (964…) أو null — كـcleanPhone بالخادم.
String? normalizeAdPhone(String v) {
  var d = v
      .replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x660}')
      .replaceAllMapped(RegExp('[۰-۹]'), (m) => '${m[0]!.codeUnitAt(0) - 0x6f0}')
      .replaceAll(RegExp(r'[\s\-().]'), '');
  if (d.startsWith('+')) {
    d = d.substring(1);
  } else if (d.startsWith('00')) {
    d = d.substring(2);
  }
  if (!RegExp(r'^[0-9]+$').hasMatch(d)) return null;
  if (RegExp(r'^07[0-9]{9}$').hasMatch(d)) {
    d = '964${d.substring(1)}';
  } else if (RegExp(r'^7[0-9]{9}$').hasMatch(d)) {
    d = '964$d';
  }
  return RegExp(r'^[1-9][0-9]{9,14}$').hasMatch(d) ? d : null;
}

/// رابطٌ http(s) أو null — كـcleanUrl بالخادم (بلا بروتوكولٍ ⇒ https).
String? normalizeAdLink(String v) {
  final raw = v.trim();
  if (raw.isEmpty || RegExp(r'\s').hasMatch(raw)) return null;
  final s = RegExp(r'^[a-z][a-z0-9+.-]*:', caseSensitive: false).hasMatch(raw) ? raw : 'https://$raw';
  final u = Uri.tryParse(s);
  if (u == null || (u.scheme != 'https' && u.scheme != 'http') || !u.host.contains('.') || u.userInfo.isNotEmpty) return null;
  return u.toString();
}

String? _refusal(Response<Map<String, dynamic>> r) {
  final m = r.data?['message'];
  if (m is! String) return null;
  final t = m.trim();
  return t.isNotEmpty && RegExp(r'[؀-ۿ]').hasMatch(t) ? t : null;
}

void _log(String tag, Object e) {
  if (kDebugMode) debugPrint('[PortalAdsApi] $tag: $e');
}
