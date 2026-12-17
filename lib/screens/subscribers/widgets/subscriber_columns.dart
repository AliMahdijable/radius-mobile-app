import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../services/provider_service.dart';
import 'filter_chips_bar.dart' show SubscriberFilter;
import 'sort_sheet.dart';
import '../../../services/employee_visibility.dart';

/// أعمدة جدول المشتركين على الحاسبة. «المشترك» (الاسم واليوزر) والإجراءات ثابتان؛ الباقي يُظهَر
/// ويُخفى ويُرتَّب من زرّ «الأعمدة»، ويُحفظ على هذا الجهاز.
///
/// ٢٩ أكتوبر (المالك على الحاسبة: «ما يظهر اشارات المشتركين… والماك واسم الجهاز اعزله بحقل ثاني»):
/// [SubCol.mac] صار «IP / الإشارة» — IP الجلسة وقراءة جهاز المشترك (النانو/الـONU) — ويبقى اسمه `mac`
/// حتى لا يضيع مكانه وعرضه المحفوظان؛ والماك واسم الجهاز انتقلا إلى [SubCol.device] الجديد.
///
/// ٢٩ نوفمبر (المالك بصورة الجدول: «اضافة حقل اسم السكتر ssd امتصل عليه المتشرك او البون للجهاز الضوئي في وضع الحاسوب»):
/// [SubCol.sector] «السكتر / PON» — ما يُعرض فيه من [SubscriberUplinks].
enum SubCol { phone, package, manager, expiration, remaining, session, mac, device, usage, sector, balance, debtAge }

extension SubColInfo on SubCol {
  String get label => switch (this) {
        SubCol.phone => 'desktop.col_phone'.tr(),
        SubCol.package => 'desktop.col_package'.tr(),
        SubCol.manager => ProviderService.parentIsZone ? 'desktop.col_zone'.tr() : 'desktop.col_manager'.tr(),
        SubCol.expiration => 'desktop.col_expiry'.tr(),
        SubCol.remaining => 'desktop.col_days'.tr(),
        SubCol.session => 'desktop.col_session'.tr(),
        SubCol.mac => 'desktop.col_mac'.tr(),
        SubCol.device => 'desktop.col_device'.tr(),
        SubCol.usage => 'desktop.col_usage'.tr(),
        SubCol.sector => 'desktop.col_sector'.tr(),
        SubCol.balance => 'desktop.col_balance'.tr(),
        // «أيّام الدين» (٣٠ أكتوبر).
        SubCol.debtAge => 'desktop.col_debt_age'.tr(),
      };

  /// العرض الافتراضيّ — والمدير يغيّره بسحب حافّة العمود في الرأس ([SubscriberColumnPrefs.widths]).
  /// (مضبوطةٌ لتتّسع الأعمدة الافتراضيّة على شاشة 1440 بلا تمرير؛ ما زاد عليها يتمرّر.)
  double get defaultWidth => switch (this) {
        SubCol.phone => 176,
        SubCol.package => 130,
        SubCol.manager => 116,
        SubCol.expiration => 104,
        SubCol.remaining => 96,
        SubCol.session => 140,
        SubCol.mac => 144,
        SubCol.device => 150,
        SubCol.usage => 132,
        // اسم السكتر (SSID) أو «PON 3 / ONU 7» — الأطول يُقصّ ويُسحب العمود ليتّسع.
        SubCol.sector => 140,
        SubCol.balance => 112,
        // الشارة الرفيعة «47 يوماً (تفعيل)» ~١٠٠ نقطة — ١٢٠ تكفيها وتُبقي الأعمدة الافتراضيّة بلا تمرير على الشاشة الواسعة.
        SubCol.debtAge => 120,
      };

  /// أضيق ما يُسحب إليه: تسميةٌ قصيرة وقيمةٌ تُقرأ.
  double get minWidth => switch (this) {
        SubCol.phone => 120,
        SubCol.mac || SubCol.device || SubCol.session || SubCol.usage || SubCol.sector || SubCol.debtAge => 96,
        _ => 76,
      };

  static const double maxWidth = 520;

  /// حقل الترتيب حين يُنقر رأس العمود؛ null = لا ترتيب به.
  SortField? get sortField => switch (this) {
        SubCol.phone => SortField.phone,
        SubCol.package => SortField.profileName,
        SubCol.manager => SortField.parentUsername,
        SubCol.expiration => SortField.expiration,
        SubCol.remaining => SortField.remainingDays,
        SubCol.session => SortField.sessionTime,
        SubCol.mac => null,
        SubCol.device => null,
        SubCol.usage => SortField.dailyTraffic,
        SubCol.sector => null,
        SubCol.balance => SortField.notes,
        SubCol.debtAge => SortField.debtAge,
      };

  /// متاحٌ لهذا المزوّد؟ (استهلاك المشروع الوطنيّ في لوحته لا هنا).
  /// و«ما يراه الموظّف» (٢٣ نوفمبر): الهاتف والرصيد وأيّام الدين لا تُعرض لموظّفٍ أخفاها المدير (الخادم يرسلها فارغة) — كالموقع.
  /// و«السكتر / PON» (٢٩ نوفمبر) لا يُعرض للوطنيّ ولا لفايبر اكس: شبكتهما للشركة لا للوكيل (لا ليف ولا برج لهما). الوطنيّ =
  /// [ProviderService.parentIsZone] (`ftth` القديم **و`watani`** الحاليّ — مراجعة d9: `isFtth` وحده كان يُظهره لصفحات `watani`).
  bool get available => switch (this) {
        SubCol.usage => !ProviderService.isFtth,
        SubCol.sector => !ProviderService.parentIsZone && !ProviderService.isFiberx,
        SubCol.phone => Sees.phones,
        SubCol.balance || SubCol.debtAge => Sees.debts,
        _ => true,
      };
}

/// ترتيب الأعمدة وظهورها — لكلّ تبويبٍ ([SubscriberFilter]) على هذا الجهاز وحده (كالموقع: v2_subs_hidden_cols).
///
/// ١٧ ديسمبر (المالك: «عند النقر على كارت كل حاله … يظهر العمود المهم حسب الكارت والبقيه يخفيهن … من يعدل ع قسم معين مفروض
/// بقية الاقسام ماتتاثر … يحفظ حسب تعديلهم»، ثمّ «اهم شي المدينيون الدين ( الرصيد)»): لكلّ تبويبٍ أعمدته الافتراضيّة
/// ([defaultsFor]) وحفظه وحده. «الكل» يبقى كلّ الأعمدة بمفتاحه القديم نفسه (ما حفظه الوكيل قبل اليوم يبقى له). [layout] =
/// أعمدة التبويب المفتوح ([card])؛ وعروض الأعمدة بالسحب ([widths]) مشتركةٌ بين التبويبات.
class SubscriberColumnPrefs {
  SubscriberColumnPrefs._();

  static const _storage = FlutterSecureStorage();
  // v2 (٢٤ أكتوبر): كلّ الأعمدة ظاهرة افتراضيّاً والجدول يتمرّر — المالك: «يعرض كل الاعمده». v1 المحفوظ (يُخفي
  // بعضها) يُترك فيبدأ الجميع بالجدول كاملاً، والإخفاء من زرّ «الأعمدة» كما كان. وهو مفتاح «الكل» منذ ١٧ ديسمبر.
  static const _kLayout = 'desk.subs.columns.v2';
  static const _kWidths = 'desk.subs.colwidths.v1';

  /// مفتاح حفظ أعمدة التبويب: «الكل» بمفتاحه القديم، وكلّ تبويبٍ غيره بمفتاحه.
  @visibleForTesting
  static String storageKeyFor(SubscriberFilter f) =>
      f == SubscriberFilter.all ? _kLayout : 'desk.subs.columns.card.${f.name}.v1';

  /// ما يظهر افتراضيّاً في كلّ تبويبٍ بترتيبه (المقترح الذي وافق عليه المالك ١٧ ديسمبر) — والباقي مخفيٌّ بعده بترتيبه
  /// الافتراضيّ، يُضاف من «الأعمدة». «الكل» ليس هنا: أعمدته [defaults] كلّها.
  static const Map<SubscriberFilter, List<SubCol>> cardShown = {
    SubscriberFilter.active: [
      SubCol.package, SubCol.expiration, SubCol.remaining, SubCol.phone, SubCol.manager, SubCol.usage, //
    ],
    SubscriberFilter.online: [
      SubCol.session, SubCol.mac, SubCol.device, SubCol.sector, SubCol.usage, SubCol.package, SubCol.remaining, //
    ],
    SubscriberFilter.offline: [
      SubCol.session, SubCol.phone, SubCol.device, SubCol.sector, SubCol.expiration, SubCol.remaining, //
    ],
    SubscriberFilter.onlineNoPlan: [
      SubCol.session, SubCol.mac, SubCol.expiration, SubCol.remaining, SubCol.phone, SubCol.balance, //
    ],
    // «المدينون»: الدين (الرصيد) أوّلاً — كلمة المالك.
    SubscriberFilter.debtors: [
      SubCol.balance, SubCol.debtAge, SubCol.phone, SubCol.manager, SubCol.expiration, SubCol.package, //
    ],
    SubscriberFilter.nearExpiry: [
      SubCol.expiration, SubCol.remaining, SubCol.phone, SubCol.package, SubCol.manager, SubCol.balance, //
    ],
    SubscriberFilter.expired: [
      SubCol.expiration, SubCol.remaining, SubCol.phone, SubCol.balance, SubCol.manager, SubCol.package, //
    ],
    SubscriberFilter.disabled: [
      SubCol.phone, SubCol.manager, SubCol.balance, SubCol.debtAge, SubCol.expiration, //
    ],
    SubscriberFilter.neglected: [
      SubCol.expiration, SubCol.remaining, SubCol.phone, SubCol.balance, SubCol.manager, //
    ],
  };

  /// أعمدة التبويب الافتراضيّة: الظاهرة بترتيبها ثمّ الباقي مخفيّاً بترتيب [defaults].
  static List<(SubCol, bool)> defaultsFor(SubscriberFilter f) {
    final shown = cardShown[f];
    if (shown == null) return defaults;
    return List<(SubCol, bool)>.unmodifiable([
      for (final c in shown) (c, true),
      for (final d in defaults)
        if (!shown.contains(d.$1)) (d.$1, false),
    ]);
  }

  static const List<(SubCol, bool)> defaults = [
    (SubCol.phone, true),
    (SubCol.package, true),
    (SubCol.manager, true),
    (SubCol.expiration, true),
    (SubCol.remaining, true),
    (SubCol.session, true),
    (SubCol.mac, true),
    // جديد ٢٩ أكتوبر — يُلحق تلقائيّاً بمكانه عند من حفظ تخطيطاً قديماً ([decode]).
    (SubCol.device, true),
    (SubCol.usage, true),
    // جديد ٢٩ نوفمبر — بعد «الاستهلاك» (حيث أشار المالك بصورته)، ويُلحق بمكانه عند من حفظ تخطيطاً قديماً.
    (SubCol.sector, true),
    (SubCol.balance, true),
    (SubCol.debtAge, true),
  ];

  /// التبويب المفتوح — أعمدته في [layout]، وزرّ «الأعمدة» يعدّلها وحدها.
  static final ValueNotifier<SubscriberFilter> card = ValueNotifier<SubscriberFilter>(SubscriberFilter.all);

  /// أعمدة التبويب المفتوح ([card]) بترتيبها وظهورها — يقرؤها الجدول ورأسه.
  static final ValueNotifier<List<(SubCol, bool)>> layout = ValueNotifier<List<(SubCol, bool)>>(defaults);

  /// ما حفظه الوكيل لكلّ تبويب؛ الغائب على افتراضه ([defaultsFor]).
  static final Map<SubscriberFilter, List<(SubCol, bool)>> _saved = {};

  /// تبويباتٌ عدّلها الوكيل (أو أرجعها للافتراضيّ) قبل أن تصل القراءة من الخزنة — تعديله أحدث منها فلا تُكتب فوقه.
  static final Set<SubscriberFilter> _touched = {};

  static List<(SubCol, bool)> layoutFor(SubscriberFilter f) => _saved[f] ?? defaultsFor(f);

  /// فُتح تبويبٌ (أو فُتحت القائمة عليه): أعمدته هو. لا يُبلَّغ أحدٌ إن لم يتغيّر شيء.
  static void useCard(SubscriberFilter f) {
    if (card.value != f) card.value = f;
    final next = layoutFor(f);
    if (!listEquals(layout.value, next)) layout.value = next;
  }

  static bool _loaded = false;
  static Future<void>? _loading;

  /// مرّةً عند أوّل جدول — صامتٌ إن تعذّرت الخزنة (الافتراضيّ يبقى). يقرأ أعمدة كلّ التبويبات ثمّ يعرض أعمدة المفتوح منها.
  static Future<void> ensureLoaded() {
    if (_loaded) return _loading ?? Future<void>.value();
    _loaded = true;
    return _loading = _load();
  }

  /// المفتوح أوّلاً فيُعرض بأعمدته بعد قراءةٍ واحدة كما كان، ثمّ العروض، ثمّ بقيّة التبويبات.
  static Future<void> _load() async {
    final first = card.value;
    await _read(first);
    useCard(card.value);
    try {
      final raw = await _storage.read(key: _kWidths);
      if (raw != null && raw.isNotEmpty) widths.value = decodeWidths(raw);
    } catch (_) {}
    for (final f in SubscriberFilter.values) {
      if (f != first) await _read(f);
    }
    useCard(card.value);
  }

  static Future<void> _read(SubscriberFilter f) async {
    try {
      final raw = await _storage.read(key: storageKeyFor(f));
      if (raw != null && raw.isNotEmpty && !_touched.contains(f)) {
        _saved[f] = List<(SubCol, bool)>.unmodifiable(decode(raw, defaultsFor(f)));
      }
    } catch (_) {}
  }

  /// للاختبارات: كأنّ التطبيق فُتح الآن (لا شيء مقروء ولا محفوظ بالذاكرة).
  @visibleForTesting
  static void debugReset() {
    _loaded = false;
    _loading = null;
    _saved.clear();
    _touched.clear();
    card.value = SubscriberFilter.all;
    layout.value = defaults;
    widths.value = const {};
  }

  // ───────── عروض الأعمدة (السحب من حافّة رأس العمود) ─────────

  /// مفتاح عمود «المشترك» في [widths] — بلا قيمةٍ يملأ ما يبقى من عرض الجدول.
  static const String nameKey = 'name';

  /// ما غيّره المدير بالسحب: اسم العمود ⇐ عرضه. الغائب على عرضه الافتراضيّ.
  static final ValueNotifier<Map<String, double>> widths = ValueNotifier<Map<String, double>>(const {});

  static double widthOf(SubCol c) =>
      (widths.value[c.name] ?? c.defaultWidth).clamp(c.minWidth, SubColInfo.maxWidth).toDouble();

  /// عرض «المشترك» إن ثبّته المدير؛ null = يملأ الباقي.
  static double? get nameWidth => widths.value[nameKey];

  /// أثناء السحب: يُحدَّث الجدول فوراً ولا يُكتب للخزنة إلّا عند الإفلات ([saveWidths]).
  static void setWidthsLive(Map<String, double> next) => widths.value = Map.unmodifiable(next);

  static Future<void> saveWidths() async {
    try {
      await _storage.write(key: _kWidths, value: encodeWidths(widths.value));
    } catch (_) {}
  }

  /// النقر المزدوج على حافّة عمود: يعود لعرضه الافتراضيّ («المشترك» يعود يملأ الباقي).
  static Future<void> resetWidth(String key) async {
    if (!widths.value.containsKey(key)) return;
    setWidthsLive({...widths.value}..remove(key));
    await saveWidths();
  }

  static Future<void> resetWidths() async {
    setWidthsLive(const {});
    await saveWidths();
  }

  @visibleForTesting
  static String encodeWidths(Map<String, double> w) => w.entries.map((e) => '${e.key}:${e.value.round()}').join(',');

  @visibleForTesting
  static Map<String, double> decodeWidths(String raw) {
    final out = <String, double>{};
    for (final part in raw.split(',')) {
      final kv = part.split(':');
      if (kv.length != 2) continue;
      final v = double.tryParse(kv[1]);
      final known = kv[0] == nameKey || SubCol.values.any((c) => c.name == kv[0]);
      if (v == null || !known || v <= 0) continue;
      out[kv[0]] = v;
    }
    return out;
  }

  /// أعمدة التبويب المفتوح وحده — تُعرض فوراً وتُحفظ له.
  static Future<void> set(List<(SubCol, bool)> next) async {
    final f = card.value;
    final v = List<(SubCol, bool)>.unmodifiable(next);
    _saved[f] = v;
    _touched.add(f);
    layout.value = v;
    try {
      await _storage.write(key: storageKeyFor(f), value: encode(v));
    } catch (_) {}
  }

  /// «الافتراضيّ»: أعمدة التبويب المفتوح وحده وترتيبها — وبقيّة التبويبات كما حفظها الوكيل. وفي «الكل» العروض معها كما كانت
  /// قبل ١٧ ديسمبر (العروض مشتركة بين التبويبات، وفي غيره تُرجَع بالنقر المزدوج على حافّة العمود).
  static Future<void> reset() async {
    final f = card.value;
    _saved.remove(f);
    _touched.add(f);
    layout.value = defaultsFor(f);
    try {
      await _storage.delete(key: storageKeyFor(f));
    } catch (_) {}
    if (f == SubscriberFilter.all) await resetWidths();
  }

  /// التبويب المفتوح على افتراضه؟ («الكل»: والعروض معها.)
  static bool get isDefault {
    final f = card.value;
    return listEquals(layout.value, defaultsFor(f)) && (f != SubscriberFilter.all || widths.value.isEmpty);
  }

  /// «phone:1,package:1,…» — عمودٌ جديد (لم يكن يوم الحفظ) يُلحق بمكانه وظهوره في [base] (افتراض التبويب).
  @visibleForTesting
  static String encode(List<(SubCol, bool)> l) => l.map((e) => '${e.$1.name}:${e.$2 ? 1 : 0}').join(',');

  @visibleForTesting
  static List<(SubCol, bool)> decode(String raw, [List<(SubCol, bool)> base = defaults]) {
    final out = <(SubCol, bool)>[];
    for (final part in raw.split(',')) {
      final kv = part.split(':');
      if (kv.length != 2) continue;
      final col = SubCol.values.where((c) => c.name == kv[0]).firstOrNull;
      if (col == null || out.any((e) => e.$1 == col)) continue;
      out.add((col, kv[1] == '1'));
    }
    for (var i = 0; i < base.length; i++) {
      final d = base[i];
      if (!out.any((e) => e.$1 == d.$1)) out.insert(i.clamp(0, out.length), d);
    }
    return out;
  }
}
