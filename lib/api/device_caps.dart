import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';

/// «قدرات» تعديل الأجهزة المفتوحة لهذا الحساب (٢٦ ديسمبر — المالك: «لا كلها ب ٢٢٢ ماريد شي ل ٢٢٣»، وقاعدته «الدقّة أوّلاً»).
///
/// القدرة = «النوع:المحرّك» (`radio:routeros` · `backup:routeros` · `link:airos6` · `wifi_key:routeros` …). ما جُرّب على جهازٍ
/// حقيقيّ مفتوحٌ للجميع، وغيره **مغلقٌ بالخادم ومخفيٌّ هنا** حتى تنجح تجربته فيُفتح من الخادم بلا بناء تطبيق:
///   GET /api/v2/admin/devices/config-changes/caps ⇒ {data: {enabled, caps: [...]}}
/// والخادم يفرضها مرّةً ثانية عند فتح سطر السجلّ (لا سطر ⇒ لا تعديل) — فهذه القائمة للعرض وحده: ما يُعرض وما يُخفى.
///
/// ما لم يُعرف (لم تُجلب بعد، تعذّر الجلب، أو خادمٌ قبل القدرات يردّ 404) ⇒ [shipped] وحدها: ما نُشر مفتوحاً منذ أوّل نسخة.
class DeviceCaps {
  DeviceCaps._();

  static const radioRouterOs = 'radio:routeros';
  static const radioAirOs6 = 'radio:airos6';
  static const backupRouterOs = 'backup:routeros';

  /// المنشور مفتوحاً منذ أوّل نسخة (جُرّب حيّاً ٢٥ ديسمبر).
  static const shipped = <String>{radioRouterOs, radioAirOs6};

  /// كم تُعدّ القائمة طازجة.
  static const ttl = Duration(minutes: 5);

  static Set<String>? _caps;
  static bool _enabled = true;
  static DateTime? _at;
  static Future<void>? _inflight;
  static int _gen = 0;

  /// يتغيّر كلّما وصلت قائمةٌ أو مُسحت — الشاشات تعيد بناء ما يتوقّف عليها.
  static final ValueNotifier<int> version = ValueNotifier<int>(0);

  /// الجلب نفسه — null لخادمٍ قبل القدرات (404). يُستبدل في الاختبار.
  @visibleForTesting
  static Future<({bool enabled, List<String> caps})?> Function() fetch = _fetch;

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @visibleForTesting
  static void resetForTest() {
    fetch = _fetch;
    clock = DateTime.now;
    reset();
  }

  /// هل وصلت قائمة الخادم؟ (وإلّا فالجواب من [shipped]).
  static bool get known => _caps != null;

  /// هل هذه القدرة مفتوحةٌ للحساب؟ الموقوف كلّه ⇒ لا شيء.
  static bool has(String cap) => _enabled && (_caps ?? shipped).contains(cap);

  /// يجلب القائمة إن لم تكن طازجة. لا يرمي: تعذّر الجلب يُبقي آخر ما عُرف ويُعاد عند الطلب التالي.
  static Future<void> ensure({bool force = false}) {
    final at = _at;
    if (!force && at != null && clock().difference(at) < ttl) return Future<void>.value();
    final running = _inflight;
    if (running != null) return running;
    final f = _load();
    _inflight = f;
    f.whenComplete(() {
      if (identical(_inflight, f)) _inflight = null;
    });
    return f;
  }

  static Future<void> _load() async {
    final gen = _gen;
    try {
      final r = await fetch();
      if (gen != _gen) return; // تبدّل الحساب أثناء الجلب: قائمة ذاك لا تُكتب لهذا
      if (r == null) {
        _caps = null;
        _enabled = true;
      } else {
        _caps = {...r.caps};
        _enabled = r.enabled;
      }
      _at = clock();
      version.value++;
    } catch (_) {/* يبقى آخر ما عُرف */}
  }

  static Future<({bool enabled, List<String> caps})?> _fetch() async {
    try {
      final r = await ApiClient.dio.get<Map<String, dynamic>>('/api/v2/admin/devices/config-changes/caps');
      final data = r.data?['data'];
      if (r.data?['success'] != true || data is! Map || data['caps'] is! List) throw Exception('ردٌّ غير مفهوم');
      return (enabled: data['enabled'] != false, caps: [for (final c in data['caps'] as List) if (c is String) c]);
    } on DioException catch (e) {
      // خادمٌ قبل القدرات: المسار غير موجود ⇒ المنشور وحده
      if (e.response?.statusCode == 404) return null;
      rethrow;
    }
  }

  /// تبديل الحساب أو الخروج: قائمة حسابٍ لا تعبر لغيره.
  static void reset() {
    _gen++;
    _caps = null;
    _enabled = true;
    _at = null;
    _inflight = null;
    version.value++;
  }
}
