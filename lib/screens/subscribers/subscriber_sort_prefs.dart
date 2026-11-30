import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'widgets/filter_chips_bar.dart' show SubscriberFilter;
import 'widgets/sort_sheet.dart' show SortDirection, SortField, sortFieldSeen;

/// «يرجع على آخر ترتيب» (٣٠ نوفمبر — المالك: «نريد نسوي حفظ كاش يعني بالجهاز، من يفلتر المشتركين ترتيب حسب أعلى وهاي
/// السوالف، يعني مو يجبر على احنا نسويها. إذا [الوكيل] رتب هنا وخرج يرجع على آخر ترتيب هو مرتبه»).
///
/// كان كلّ تنقّلٍ بين تبويبات المشتركين (الكلّ، الفعّال، المنتهي، مديون…) يعيد ترتيب التبويب الافتراضيّ، وكلّ فتحٍ للتطبيق
/// يبدأ منه. الآن آخر ترتيبٍ اختاره الوكيل (ورقة الترتيب، أو رأس العمود والقائمة المنسدلة على الحاسبة) يُحفظ بالجهاز لكلّ
/// تبويب، ويعود حين يرجع لذلك التبويب أو يفتح التطبيق من جديد؛ تبويبٌ لم يرتّبه يبقى على افتراضه.
/// ترتيبٌ بصنفٍ أخفاه المدير عن الموظّف (الدين، اليوزر، الهاتف) لا يُستعاد — يعود الافتراض.
///
/// يعمل بعد [init] (في `main()` قبل أوّل إطار) — قبلها لا ذاكرة ولا حفظ، فالاختبارات التي لا تهيّئه ترى السلوك القديم كما هو.
class SubscriberSortPrefs {
  SubscriberSortPrefs._();

  static const _storage = FlutterSecureStorage(aOptions: AndroidOptions(resetOnError: false));
  static const storageKey = 'subs.sort.v1';

  static bool _ready = false;
  static final Map<SubscriberFilter, (SortField, SortDirection)> _byTab = {};

  /// مرّةً في `main()` — صامتٌ إن تعذّرت الخزنة (تكفي الذاكرة لهذه الجلسة).
  static Future<void> init() async {
    try {
      final raw = await _storage.read(key: storageKey);
      _byTab
        ..clear()
        ..addAll(decode(raw ?? ''));
    } catch (_) {
      // الخزنة تعذّرت: الذاكرة وحدها.
    } finally {
      _ready = true;
    }
  }

  /// آخر ترتيبٍ اختاره الوكيل لهذا التبويب بهذا الجهاز — أو null (افتراض التبويب).
  static (SortField, SortDirection)? of(SubscriberFilter tab) {
    if (!_ready) return null;
    final s = _byTab[tab];
    if (s == null || !sortFieldSeen(s.$1)) return null;
    return s;
  }

  /// يحفظ اختيار الوكيل لهذا التبويب (الذاكرة فوراً، والخزنة بعدها).
  static Future<void> save(SubscriberFilter tab, SortField field, SortDirection dir) async {
    if (!_ready) return;
    _byTab[tab] = (field, dir);
    try {
      await _storage.write(key: storageKey, value: encode(_byTab));
    } catch (_) {
      // تكفي الذاكرة لهذه الجلسة.
    }
  }

  /// «all:username:asc,debtors:notes:desc» — ما لا يُعرف اسمه (نسخةٌ أقدم أو أحدث) يُهمل.
  static String encode(Map<SubscriberFilter, (SortField, SortDirection)> m) =>
      [for (final e in m.entries) '${e.key.name}:${e.value.$1.name}:${e.value.$2.name}'].join(',');

  static Map<SubscriberFilter, (SortField, SortDirection)> decode(String raw) {
    final out = <SubscriberFilter, (SortField, SortDirection)>{};
    for (final part in raw.split(',')) {
      final p = part.trim().split(':');
      if (p.length != 3) continue;
      final tab = SubscriberFilter.values.asNameMap()[p[0]];
      final field = SortField.values.asNameMap()[p[1]];
      final dir = SortDirection.values.asNameMap()[p[2]];
      if (tab == null || field == null || dir == null) continue;
      out[tab] = (field, dir);
    }
    return out;
  }

  @visibleForTesting
  static void debugReset() {
    _byTab.clear();
    _ready = false;
  }
}
