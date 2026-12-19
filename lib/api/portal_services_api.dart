import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «خدماتنا» (١٦ نوفمبر ٢٠٢٦ — المالك: «اضف ميزه ثانيه بالتطبيق والويب وهي خدماتنا او تطبيقاتنا حقل اسم وحقل رابط التطبيق
/// وحقل صورة التطبيق النظام يضغطها قدر الامكان بحيث بالعرض تطلع صور التطبيق واسمه بالنقر ع التطبيق يوديهم للرابط»).
///
/// تطبيقات الوكيل وصفحاته — يراها مشتركوه في «وكيلي» بتطبيق MyServices ويفتحون الرابط بنقرة. الخادم server/portalServices.js
/// (1c052aa): `GET/POST /api/v2/portal/services` · `PUT …/order` · `PUT/DELETE …/:id`. القراءة لكلّ مستخدمي الحساب، والكتابة
/// بـ`settings.edit`. الصورة يضغطها التطبيق قبل الرفع ([prepareServiceIcon] — مربّعٌ 256 بكسل)، والخادم يفحص بايتاتها (≤ 300 ك.ب).
///
/// روابط متعدّدة (٢٠ ديسمبر — المالك: «خلي إمكانية إضافة أكثر من رابط… رابط سوق بلاي، رابط اب ستور، رابط ويب»، واختار «روابط ذكيّة
/// حتى ٥»): [PortalService.links] بترتيب الوكيل، والنوع يُستنتج من مضيف الرابط ([linkKindOf] — قواعد الخادم نفسها، والخادم الحَكَم).
/// [PortalService.url] = الرابط الأساسيّ للنسخ التي تقرأ رابطاً واحداً؛ خادمٌ أقدم بلا links ⇒ الروابط [url].

/// نوع رابط الخدمة — قواعد server/portalServices.js (KIND_HOSTS) حرفاً؛ غير المعروف [web].
enum ServiceLinkKind { play, appstore, telegram, whatsapp, youtube, facebook, instagram, tiktok, x, web }

extension ServiceLinkKindLabel on ServiceLinkKind {
  /// اسم النوع كما يراه الوكيل والمشترك.
  String get label => switch (this) {
        ServiceLinkKind.play => tl('سوق بلاي'),
        ServiceLinkKind.appstore => tl('آب ستور'),
        ServiceLinkKind.telegram => tl('تلغرام'),
        ServiceLinkKind.whatsapp => tl('واتساب'),
        ServiceLinkKind.youtube => tl('يوتيوب'),
        ServiceLinkKind.facebook => tl('فيسبوك'),
        ServiceLinkKind.instagram => tl('إنستغرام'),
        ServiceLinkKind.tiktok => tl('تيك توك'),
        ServiceLinkKind.x => tl('إكس'),
        ServiceLinkKind.web => tl('الموقع'),
      };
}

final _kindHosts = <(ServiceLinkKind, RegExp)>[
  (ServiceLinkKind.play, RegExp(r'^(?:play\.google\.com|market\.android\.com)$')),
  (ServiceLinkKind.appstore, RegExp(r'^(?:apps\.apple\.com|itunes\.apple\.com)$')),
  (ServiceLinkKind.telegram, RegExp(r'^(?:t\.me|telegram\.me|telegram\.dog)$')),
  (ServiceLinkKind.whatsapp, RegExp(r'^(?:wa\.me|api\.whatsapp\.com|chat\.whatsapp\.com|(?:www\.)?whatsapp\.com)$')),
  (ServiceLinkKind.youtube, RegExp(r'^(?:(?:www|m|music)\.)?youtube\.com$|^youtu\.be$')),
  (ServiceLinkKind.facebook, RegExp(r'^(?:(?:www|m|web|business)\.)?facebook\.com$|^fb\.(?:com|watch|me)$')),
  (ServiceLinkKind.instagram, RegExp(r'^(?:www\.)?instagram\.com$|^instagr\.am$')),
  (ServiceLinkKind.tiktok, RegExp(r'^(?:(?:www|vm|vt|m)\.)?tiktok\.com$')),
  (ServiceLinkKind.x, RegExp(r'^(?:(?:www|mobile)\.)?(?:x|twitter)\.com$')),
];

/// نوع الرابط من مضيفه (بلا بروتوكولٍ ⇒ https) — [ServiceLinkKind.web] لغير المعروف وللنصّ غير الصالح.
ServiceLinkKind linkKindOf(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return ServiceLinkKind.web;
  final u = Uri.tryParse(RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:').hasMatch(t) ? t : 'https://$t');
  final h = (u?.host ?? '').toLowerCase().replaceFirst(RegExp(r'\.$'), '');
  if (h.isEmpty) return ServiceLinkKind.web;
  for (final (k, re) in _kindHosts) {
    if (re.hasMatch(h)) return k;
  }
  return ServiceLinkKind.web;
}

class ServiceLink {
  const ServiceLink(this.kind, this.url);
  final ServiceLinkKind kind;
  final String url;

  String get host {
    final h = Uri.tryParse(url)?.host ?? '';
    return h.isEmpty ? url : h.replaceFirst(RegExp(r'^www\.'), '');
  }

  /// ما يُكتب بجانب أيقونته: اسم النوع، أو المضيف للموقع (أوضح من «الموقع»).
  String get label => kind == ServiceLinkKind.web ? host : kind.label;
}

class PortalService {
  const PortalService({required this.id, required this.name, required this.url, this.links = const [], this.image});

  final int id;
  final String name;

  /// الرابط الأساسيّ (الويب إن وُجد وإلّا الأوّل) — للنسخ التي تقرأ رابطاً واحداً.
  final String url;

  /// روابط الخدمة بأنواعها (حتى ٥) — [url] وحده من خادمٍ أقدم.
  final List<ServiceLink> links;

  /// عنوان الصورة المطلق على خادمنا (يحمل بصمتها) أو null.
  final String? image;

  String get initial {
    final s = name.trim();
    return s.isEmpty ? '•' : String.fromCharCode(s.runes.first).toUpperCase();
  }

  /// المضيف وحده بلا www — للقائمة.
  String get host {
    final h = Uri.tryParse(url)?.host ?? '';
    return h.isEmpty ? url : h.replaceFirst(RegExp(r'^www\.'), '');
  }

  static PortalService? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = int.tryParse('${raw['id']}');
    final name = (raw['name'] ?? '').toString().trim();
    final url = (raw['url'] ?? '').toString().trim();
    if (id == null || name.isEmpty || url.isEmpty) return null;
    final img = (raw['image'] ?? '').toString().trim();
    final links = <ServiceLink>[];
    final rl = raw['links'];
    if (rl is List) {
      for (final x in rl) {
        final u = x is Map ? (x['url'] ?? '').toString().trim() : '';
        if (u.isEmpty || links.any((l) => l.url == u)) continue;
        final k = ServiceLinkKind.values.where((v) => v.name == '${x['kind']}').firstOrNull ?? linkKindOf(u);
        links.add(ServiceLink(k, u));
        if (links.length >= PortalServicesApi.linksMax) break;
      }
    }
    if (links.isEmpty) links.add(ServiceLink(linkKindOf(url), url));
    return PortalService(
      id: id,
      name: name,
      url: url,
      links: List.unmodifiable(links),
      image: img.isEmpty ? null : (img.startsWith('/') ? '${ApiClient.baseUrl}$img' : img),
    );
  }
}

enum ServicesLoad { ok, unavailable, failed, denied }

/// صورةٌ جاهزة للرفع: بايتاتها ونوعها.
class ServiceImage {
  const ServiceImage(this.bytes, this.mime);
  final Uint8List bytes;
  final String mime;
  String get dataUrl => 'data:$mime;base64,${base64Encode(bytes)}';
}

/// [index]: رقم الرابط المرفوض بين المرسَلة (ردّ الخادم) — يلوّن التطبيق حقله.
typedef ServiceWrite = ({bool ok, PortalService? service, bool denied, String? message, int? index});

class PortalServicesApi {
  PortalServicesApi._();

  static const path = '/api/v2/portal/services';

  /// حدّ الخادم (يرسله مع القائمة؛ هذا لما قبل وصولها).
  static const defaultLimit = 12;
  static const nameMax = 40;

  /// حدّ الروابط للخدمة الواحدة (الخادم: LIMITS.linksMax).
  static const linksMax = 5;

  static Future<({ServicesLoad state, List<PortalService> services, int limit})> list() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(path);
      final b = r.data;
      if (r.statusCode == 403) return (state: ServicesLoad.denied, services: const <PortalService>[], limit: defaultLimit);
      if (r.statusCode != 200 || b?['success'] != true) {
        return (state: ServicesLoad.failed, services: const <PortalService>[], limit: defaultLimit);
      }
      final limit = int.tryParse('${b?['limit']}') ?? defaultLimit;
      if (b?['available'] == false) return (state: ServicesLoad.unavailable, services: const <PortalService>[], limit: limit);
      return (state: ServicesLoad.ok, services: _servicesOf(b?['services']), limit: limit);
    } catch (e) {
      _log('list', e);
      return (state: ServicesLoad.failed, services: const <PortalService>[], limit: defaultLimit);
    }
  }

  /// [links]: الروابط بترتيب الوكيل (الفارغ أُسقط) — النوع يحسبه الخادم.
  static Future<ServiceWrite> create({required String name, required List<String> links, ServiceImage? image}) =>
      _write(() => ApiClient.dio.post<Map<String, dynamic>>(path, data: {
            'name': name,
            'links': links,
            if (image != null) 'image': image.dataUrl,
          }));

  /// [links]: null = كما هي. [image]: null = كما هي · [ServiceImage] = جديدة · [removeImage] = حذفها.
  static Future<ServiceWrite> update(int id, {String? name, List<String>? links, ServiceImage? image, bool removeImage = false}) =>
      _write(() => ApiClient.dio.put<Map<String, dynamic>>('$path/$id', data: {
            if (name != null) 'name': name,
            if (links != null) 'links': links,
            if (image != null) 'image': image.dataUrl else if (removeImage) 'image': null,
          }));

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

  static Future<({List<PortalService>? services, bool denied, String? message})> order(List<int> ids) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('$path/order', data: {'ids': ids});
      if (r.statusCode == 200 && r.data?['success'] == true) {
        return (services: _servicesOf(r.data?['services']), denied: false, message: null);
      }
      return (services: null, denied: r.statusCode == 403, message: _refusal(r));
    } catch (e) {
      _log('order', e);
      return (services: null, denied: false, message: null);
    }
  }

  static Future<ServiceWrite> _write(Future<Response<Map<String, dynamic>>> Function() send) async {
    try {
      final r = await send();
      final b = r.data;
      if ((r.statusCode == 200 || r.statusCode == 201) && b?['success'] == true) {
        return (ok: true, service: PortalService.fromJson(b?['service']), denied: false, message: null, index: null);
      }
      final idx = b?['index'];
      return (ok: false, service: null, denied: r.statusCode == 403, message: _refusal(r), index: idx is int ? idx : null);
    } catch (e) {
      _log('write', e);
      return (ok: false, service: null, denied: false, message: null, index: null);
    }
  }

  static List<PortalService> _servicesOf(Object? raw) {
    if (raw is! List) return const [];
    return [for (final x in raw) if (PortalService.fromJson(x) case final s?) s];
  }
}

String? _refusal(Response<Map<String, dynamic>> r) {
  final m = r.data?['message'];
  if (m is! String) return null;
  final t = m.trim();
  return t.isNotEmpty && RegExp(r'[؀-ۿ]').hasMatch(t) ? t : null;
}

void _log(String tag, Object e) {
  if (kDebugMode) debugPrint('[PortalServicesApi] $tag: $e');
}
