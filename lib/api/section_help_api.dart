import 'package:flutter/foundation.dart';

import 'api_client.dart';

/// «شرح الأقسام» (٢٩ نوفمبر — server/sectionHelp.js، `/api/v2/section-help`): لكلّ قسمٍ من أقسام التطبيق السبعة اسمه وعنوان فيديوه
/// وأسئلته الشائعة وفيديو دقيقة. المحتوى من لوحة المالك — يتغيّر بلا تحديثٍ للتطبيق. المفتاح مطفأ للصفحة ⇒ enabled:false فلا «؟».

@immutable
class HelpQa {
  const HelpQa(this.q, this.a);
  final String q;
  final String a;

  static HelpQa? fromJson(Object? v) {
    if (v is! Map) return null;
    final q = '${v['q'] ?? ''}'.trim();
    final a = '${v['a'] ?? ''}'.trim();
    return q.isEmpty || a.isEmpty ? null : HelpQa(q, a);
  }
}

/// فيديو القسم: رابطٌ من الخادم نفسه (`/help-media/<بصمة>.mp4`) وصورته ومدّته وأبعاده.
@immutable
class HelpVideo {
  const HelpVideo({required this.path, this.posterPath, this.seconds, this.width, this.height});
  final String path;
  final String? posterPath;
  final int? seconds;
  final int? width;
  final int? height;

  /// ملفّات الشرح وحدها (لا رابط خارجيّ): `/help-media/` ثمّ اسمٌ بلا مسار.
  static final _media = RegExp(r'^/help-media/[a-z]+-[0-9a-f]{16}\.(mp4|jpg|png|webp)$');

  static bool isMediaPath(String p) => _media.hasMatch(p);

  Uri get uri => mediaUri(path);
  Uri? get posterUri => posterPath == null ? null : mediaUri(posterPath!);

  /// «1:04» — مدّة الفيديو، وفارغٌ إن لم تُعرف.
  String get duration {
    final s = seconds;
    if (s == null || s <= 0) return '';
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  static Uri mediaUri(String p) => Uri.parse(ApiClient.baseUrl).resolve(p);

  static HelpVideo? fromJson(Object? v) {
    if (v is! Map) return null;
    final url = '${v['url'] ?? ''}';
    if (!isMediaPath(url) || !url.endsWith('.mp4')) return null;
    final poster = v['poster'] is String && isMediaPath(v['poster'] as String) && !(v['poster'] as String).endsWith('.mp4')
        ? v['poster'] as String
        : null;
    int? n(Object? x, int max) {
      final i = x is num ? x.round() : int.tryParse('${x ?? ''}');
      return i != null && i > 0 && i <= max ? i : null;
    }

    return HelpVideo(path: url, posterPath: poster, seconds: n(v['seconds'], 3600), width: n(v['w'], 10000), height: n(v['h'], 10000));
  }
}

/// محتوى قسمٍ واحد كما يراه الوكيل.
@immutable
class HelpEntry {
  const HelpEntry({required this.title, required this.videoTitle, required this.faq, this.video});
  final String title;
  final String videoTitle;
  final List<HelpQa> faq;
  final HelpVideo? video;

  static HelpEntry? fromJson(Object? v) {
    if (v is! Map) return null;
    final title = '${v['title'] ?? ''}'.trim();
    final faq = [for (final x in (v['faq'] is List ? v['faq'] as List : const [])) HelpQa.fromJson(x)].whereType<HelpQa>().toList();
    if (title.isEmpty || faq.isEmpty) return null;
    return HelpEntry(
      title: title,
      videoTitle: '${v['videoTitle'] ?? ''}'.trim(),
      faq: List.unmodifiable(faq),
      video: HelpVideo.fromJson(v['video']),
    );
  }
}

/// ردّ الخادم: مفتوحٌ للصفحة؟ والأقسام بمفاتيحها (home · subscribers · devices · comms · reports · employees · settings).
@immutable
class SectionHelpReply {
  const SectionHelpReply({required this.enabled, this.version = '', this.sections = const {}});
  final bool enabled;
  final String version;
  final Map<String, HelpEntry> sections;

  static SectionHelpReply? fromJson(Object? v) {
    if (v is! Map) return null;
    if (v['enabled'] != true) return const SectionHelpReply(enabled: false);
    final out = <String, HelpEntry>{};
    for (final x in (v['sections'] is List ? v['sections'] as List : const [])) {
      if (x is! Map) continue;
      final key = '${x['key'] ?? ''}';
      final e = HelpEntry.fromJson(x);
      if (key.isNotEmpty && e != null) out[key] = e;
    }
    return SectionHelpReply(enabled: true, version: '${v['version'] ?? ''}', sections: Map.unmodifiable(out));
  }
}

class SectionHelpApi {
  SectionHelpApi._();

  static const path = '/api/v2/section-help';

  /// المحتوى الآن، أو null (تعذّر: لا «؟» ولا خطأ يظهر).
  static Future<SectionHelpReply?> fetch() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>(path);
      final body = r.data ?? const {};
      if (body['success'] != true) return null;
      return SectionHelpReply.fromJson(body['data']);
    } catch (e) {
      if (!kReleaseMode) debugPrint('🔴 section-help: $e');
      return null;
    }
  }
}
