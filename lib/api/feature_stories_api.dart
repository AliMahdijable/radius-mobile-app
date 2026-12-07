import 'package:flutter/foundation.dart';

import '../services/provider_service.dart';
import 'api_client.dart';

/// «قصص الميزات» (٧ ديسمبر — server/featureStories.js، `/api/v2/feature-stories`): قصصٌ قصيرة يكتبها المالك من لوحته ويجدولها
/// ويبدّلها بلا تحديثٍ للتطبيق — كلّ قصّة تعرّف الوكيل بميزة: اسمٌ تحت الدائرة، عنوان، جملة، صورة، «جرّبها» و«شوف الشرح».
/// والوكيل يخفي قصّةً أو القصص كلّها ويرجّعها من «الإعدادات» (المالك: «لازم نخلي حريه يكدر يخفيهن»).
///
///   GET  /api/v2/feature-stories?provider=   { enabled, hidden, hiddenCount, stories:[…] } — النسخة من ترويسة x-app-build
///   POST /api/v2/feature-stories/:id/event   { event: seen|try|explain }
///   PUT  /api/v2/feature-stories/prefs       { hidden:bool } | { hide:id } | { unhide:id } | { unhideAll:true } ⇒ مثل GET

@immutable
class StoryHelp {
  const StoryHelp(this.section, this.index);

  /// قسم «شرح الأقسام» (home · subscribers · devices · comms · reports · employees · settings).
  final String section;

  /// السؤال المفتوح، أو null = القسم/فيديوه.
  final int? index;
}

@immutable
class FeatureStory {
  const FeatureStory({
    required this.id,
    required this.label,
    required this.title,
    this.body = '',
    this.feature,
    this.icon = 'sparkles',
    this.image,
    this.tryTarget,
    this.help,
    this.seen = false,
  });

  final int id;

  /// الاسم تحت الدائرة.
  final String label;
  final String title;
  final String body;
  final String? feature;
  final String icon;

  /// مسار الصورة على خادمنا (`/story-media/story-<بصمة>.jpg`) أو null.
  final String? image;

  /// شاشة «جرّبها» (مفتاحٌ يعرفه التطبيق) أو null = بلا زرّ.
  final String? tryTarget;
  final StoryHelp? help;

  /// شاهدها هذا المستخدم ⇒ حلقةٌ رماديّة.
  final bool seen;

  /// صور القصص وحدها: `/story-media/story-<16 hex>.(jpg|png|webp)` — لا رابط خارجيّ.
  static final _media = RegExp(r'^/story-media/story-[0-9a-f]{16}\.(jpg|png|webp)$');
  static final _key = RegExp(r'^[a-z_]{1,40}$');

  static bool isMediaPath(String p) => _media.hasMatch(p);

  Uri? get imageUri => image == null ? null : Uri.parse(ApiClient.baseUrl).resolve(image!);

  FeatureStory copyWith({bool? seen}) => FeatureStory(
        id: id,
        label: label,
        title: title,
        body: body,
        feature: feature,
        icon: icon,
        image: image,
        tryTarget: tryTarget,
        help: help,
        seen: seen ?? this.seen,
      );

  static FeatureStory? fromJson(Object? v) {
    if (v is! Map) return null;
    final id = v['id'] is num ? (v['id'] as num).toInt() : int.tryParse('${v['id'] ?? ''}');
    final label = '${v['label'] ?? ''}'.trim();
    final title = '${v['title'] ?? ''}'.trim();
    if (id == null || id <= 0 || label.isEmpty || title.isEmpty) return null;
    String? key(Object? x) {
      final s = x is String ? x.trim() : '';
      return _key.hasMatch(s) ? s : null;
    }

    final img = v['image'] is String && isMediaPath(v['image'] as String) ? v['image'] as String : null;
    StoryHelp? help;
    final h = v['help'];
    if (h is Map) {
      final sec = key(h['section']);
      final i = h['index'] is num ? (h['index'] as num).toInt() : null;
      if (sec != null) help = StoryHelp(sec, i != null && i >= 0 && i <= 7 ? i : null);
    }
    return FeatureStory(
      id: id,
      label: label,
      title: title,
      body: '${v['body'] ?? ''}'.trim(),
      feature: key(v['feature']),
      icon: key(v['icon']) ?? 'sparkles',
      image: img,
      tryTarget: key(v['tryTarget']),
      help: help,
      seen: v['seen'] == true,
    );
  }
}

@immutable
class FeatureStoriesReply {
  const FeatureStoriesReply({required this.enabled, this.hidden = false, this.hiddenCount = 0, this.stories = const []});

  /// المفتاح مطفأ للصفحة ⇒ لا دوائر ولا سطر بالإعدادات.
  final bool enabled;

  /// أخفى المستخدم القصص كلّها (يرجّعها من «الإعدادات»).
  final bool hidden;

  /// كم قصّةً أخفاها بعينها.
  final int hiddenCount;
  final List<FeatureStory> stories;

  static const off = FeatureStoriesReply(enabled: false);

  FeatureStoriesReply copyWith({bool? hidden, int? hiddenCount, List<FeatureStory>? stories}) => FeatureStoriesReply(
        enabled: enabled,
        hidden: hidden ?? this.hidden,
        hiddenCount: hiddenCount ?? this.hiddenCount,
        stories: stories ?? this.stories,
      );

  static FeatureStoriesReply? fromJson(Object? v) {
    if (v is! Map) return null;
    if (v['enabled'] != true) return off;
    final list = v['stories'] is List ? v['stories'] as List : const [];
    final n = v['hiddenCount'];
    return FeatureStoriesReply(
      enabled: true,
      hidden: v['hidden'] == true,
      hiddenCount: n is num && n > 0 ? n.toInt() : 0,
      stories: List.unmodifiable([for (final x in list) FeatureStory.fromJson(x)].whereType<FeatureStory>().take(5)),
    );
  }
}

class FeatureStoriesApi {
  FeatureStoriesApi._();

  static const path = '/api/v2/feature-stories';

  /// نوع الشركة للمالك (قصّةٌ لشركاتٍ بعينها): ساس · ايرث لنك · الوطني (FTTH) · فايبر اكس · الباقي (providerKit).
  static String providerKind() {
    if (ProviderService.isEarthlink) return 'earthlink';
    if (ProviderService.isFtth) return 'ftth';
    if (ProviderService.isFiberx) return 'fiberx';
    if (ProviderService.isKit) return 'other';
    return 'sas';
  }

  static FeatureStoriesReply? _parse(Map<String, dynamic>? body) {
    if (body == null || body['success'] != true) return null;
    return FeatureStoriesReply.fromJson(body['data']);
  }

  /// القصص الآن، أو null (تعذّر: لا دوائر ولا خطأ يظهر).
  static Future<FeatureStoriesReply?> fetch() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(path, queryParameters: {'provider': providerKind()});
      return _parse(r.data);
    } catch (e) {
      if (!kReleaseMode) debugPrint('🔴 feature-stories: $e');
      return null;
    }
  }

  /// شاهدها · جرّبها · فتح الشرح — للإحصاء والحلقة؛ فشلها لا يُرى (مرّةً لكلّ مستخدم بالخادم).
  static Future<void> event(int id, String event) async {
    try {
      await ApiClient.dio.post<Map<String, dynamic>>('$path/$id/event', data: {'event': event});
    } catch (e) {
      if (!kReleaseMode) debugPrint('🔴 feature-stories event: $e');
    }
  }

  /// الإخفاء/الإرجاع ⇒ ما يراه بعدها، أو null (تعذّر — الواجهة ترجع كما كانت).
  static Future<FeatureStoriesReply?> prefs(Map<String, Object> body) async {
    try {
      final r = await ApiClient.dio.put<Map<String, dynamic>>('$path/prefs', queryParameters: {'provider': providerKind()}, data: body);
      return _parse(r.data);
    } catch (e) {
      if (!kReleaseMode) debugPrint('🔴 feature-stories prefs: $e');
      return null;
    }
  }
}
