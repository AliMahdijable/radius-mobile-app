import 'dart:math' as math;

import '../../../models/network_device.dart';
import '../../../models/radio_band.dart';

/// «تشابك التردّدات» — المرحلة الأولى (٢٠ ديسمبر؛ المالك: «أهمّ شي فحص التشباك الترددي للسكاتر إذا أكثر من سكتر متشابكات
/// بالترددات، وفحص أفضل قناة تردد فارغ»): من تردّدات أجهزة الوكيل **المقروءة** وحدها — أيّها يتراكب، وأين الفراغ بينها، وإلى
/// أين يُنقل المتشابك. حسابٌ صِرف بلا شاشة ولا شبكة: لا أمر على جهاز، ولا فحص للجوّ (ذاك المرحلة التالية — فراغٌ هنا يعني
/// «فارغ من أجهزتك» لا «فارغ في الجوّ»).
///
/// ⛔ لا رقم مخترع: راديو بلا نطاق ([RadioInfo.band] null) لا يدخل الحساب ويُسمّى «لم يُقرأ»؛ واتّجاه الامتداد المجهول
/// ⇒ تشابكٌ «محتمل» لا مؤكَّد.

/// راديو على الخريطة: جهازه، وراديوه، وموقعه (المنطقة = البرج؛ 0 بلا منطقة).
class SpectrumRadio {
  const SpectrumRadio({required this.device, required this.radio, this.site = 0, this.avgSignal, this.multi = false});

  final NetworkDevice device;
  final RadioInfo radio;

  /// `regionId` الجهاز، و0 لمن لا منطقة له — جهازان بلا منطقة لا يُعرف هل هما متجاوران.
  final int site;

  /// متوسّط إشارة مشتركيه dBm حين قُرئت قائمتهم (لمؤشّر «قناة ملوّثة»: جودةٌ منخفضة مع إشارةٍ جيّدة).
  final int? avgSignal;

  /// للجهاز أكثر من راديو ⇒ يُسمّى باسم واجهته أيضاً.
  final bool multi;

  RadioBand get band => radio.band!;
  int get id => device.id;

  /// «سكتر الشمال» أو «سكتر الشمال · wlan2».
  String get label => multi && radio.name.isNotEmpty ? '${device.name} · ${radio.name}' : device.name;
}

/// نفس القناة تماماً · تراكبٌ جزئيّ · متلاصقتان بلا فاصل (لا تراكب).
enum OverlapKind { same, overlap, adjacent }

/// على البرج نفسه · لا يُعرف (أحدهما بلا منطقة) · برجان مختلفان.
enum SiteRelation { same, unknown, other }

class SpectrumConflict {
  const SpectrumConflict({required this.a, required this.b, required this.kind, required this.mhz, required this.certain, required this.site});

  /// الأدنى تردّداً أوّلاً.
  final SpectrumRadio a, b;
  final OverlapKind kind;

  /// كم MHz يتراكبان: المؤكَّد حين [certain]، وإلّا أوسع الاحتمال. صفر للمتلاصقتين.
  final double mhz;

  /// false = أحدهما عرضه ٤٠ فأكثر واتّجاه امتداده لم يُقرأ — قد يتراكبان وقد لا.
  final bool certain;
  final SiteRelation site;

  bool involves(SpectrumRadio r) => identical(a, r) || identical(b, r);

  @override
  String toString() => '${a.label}~${b.label} ${kind.name} ${_t(mhz)}${certain ? '' : '?'} ${site.name}';
}

/// فراغٌ بين نطاقات الأجهزة المقروءة.
class SpectrumGap {
  const SpectrumGap(this.lowMhz, this.highMhz);
  final double lowMhz, highMhz;
  double get widthMhz => highMhz - lowMhz;

  @override
  String toString() => '${_t(lowMhz)}–${_t(highMhz)}';
}

/// اقتراح: انقل [radio] إلى [to].
class SpectrumMove {
  const SpectrumMove({required this.radio, required this.to, required this.networkFree, required this.clearMhz});
  final SpectrumRadio radio;
  final RadioBand to;

  /// القناة المقترحة فارغةٌ من كلّ أجهزة الوكيل المقروءة (لا من أجهزة موقعه وحده).
  final bool networkFree;

  /// الفاصل بينها وبين أقرب نطاقٍ على موقعه MHz.
  final double clearMhz;

  @override
  String toString() => '${radio.label} ⇒ ${to.controlMhz} (${networkFree ? 'net' : 'site'}, +${_t(clearMhz)})';
}

enum PollutionKind {
  /// أرضيّة الضجيج مرتفعة.
  noise,

  /// جودة CCQ منخفضة ومتوسّط إشارة مشتركيه جيّد ⇒ تداخلٌ محتمل.
  quality,
}

class SpectrumFinding {
  const SpectrumFinding({required this.radio, required this.kind, required this.value, required this.severe});
  final SpectrumRadio radio;
  final PollutionKind kind;

  /// الضجيج dBm أو CCQ ٪.
  final int value;
  final bool severe;

  @override
  String toString() => '${radio.label} ${kind.name} $value${severe ? '!' : ''}';
}

class SpectrumReport {
  const SpectrumReport({
    this.radios = const [],
    this.noBand = const [],
    this.conflicts = const [],
    this.gaps = const {},
    this.moves = const [],
    this.findings = const [],
  });

  /// الراديوات المحسوبة (لها نطاق) — من الأدنى تردّداً.
  final List<SpectrumRadio> radios;

  /// راديوات قُرئت بلا نطاق (التردّد أو العرض لم يُعرف) — تُعرض ولا تُحسب.
  final List<SpectrumRadio> noBand;

  /// الأهمّ أوّلاً: البرج نفسه قبل مجهول الموقع قبل البرجين؛ وداخل كلٍّ المؤكَّد قبل المحتمل ثمّ الأكبر تراكباً؛ والمتلاصق آخراً.
  final List<SpectrumConflict> conflicts;
  final Map<RadioFamily, List<SpectrumGap>> gaps;
  final List<SpectrumMove> moves;
  final List<SpectrumFinding> findings;

  /// تشابكٌ يستحقّ التصرّف: تراكبٌ (لا تلاصق) على البرج نفسه أو مع من لا يُعرف موقعه.
  Iterable<SpectrumConflict> get pressing =>
      conflicts.where((c) => c.kind != OverlapKind.adjacent && c.site != SiteRelation.other);

  bool isConflicted(SpectrumRadio r) => pressing.any((c) => c.involves(r));
}

/// مجموعةٌ متشابكة: راديوات يربطها تشابكٌ يستحقّ التصرّف، مباشرةً أو عبر ثالث.
class ConflictCluster {
  const ConflictCluster(this.radios, this.conflicts);

  /// من الأدنى تردّداً.
  final List<SpectrumRadio> radios;
  final List<SpectrumConflict> conflicts;
}

/// يجمع [SpectrumReport.pressing] مجموعاتٍ (لنكٌ فوق سكترين = مجموعةٌ من ثلاثة لا زوجان) — كلّ مجموعةٍ تُرسم مكبَّرةً وحدها.
/// مرتّبةً بأدنى تردّدٍ فيها.
List<ConflictCluster> conflictClusters(SpectrumReport report) {
  final pressing = report.pressing.toList();
  final root = <SpectrumRadio, SpectrumRadio>{};
  SpectrumRadio find(SpectrumRadio x) {
    var r = x;
    while (!identical(root[r] ?? r, r)) {
      r = root[r]!;
    }
    return r;
  }

  for (final c in pressing) {
    final ra = find(c.a);
    final rb = find(c.b);
    if (!identical(ra, rb)) root[rb] = ra;
  }
  final radiosOf = <SpectrumRadio, List<SpectrumRadio>>{};
  final conflictsOf = <SpectrumRadio, List<SpectrumConflict>>{};
  for (final c in pressing) {
    final k = find(c.a);
    conflictsOf.putIfAbsent(k, () => []).add(c);
    final members = radiosOf.putIfAbsent(k, () => []);
    for (final r in [c.a, c.b]) {
      if (!members.any((x) => identical(x, r))) members.add(r);
    }
  }
  return [
    for (final k in radiosOf.keys)
      ConflictCluster(radiosOf[k]!..sort((x, y) => x.band.lowMhz.compareTo(y.band.lowMhz)), conflictsOf[k]!),
  ]..sort((x, y) => x.radios.first.band.lowMhz.compareTo(y.radios.first.band.lowMhz));
}

/// ما يحتاجه الحساب من ترتيب الأبراج (اختياريّ — بلاه يُحسب بلا استثناءاته).
class SpectrumSiteHints {
  const SpectrumSiteHints({this.fixedAzimuth = const {}, this.linked = const {}});

  /// اتّجاه الجهاز الذي **ثبّته** الوكيل (بالبوصلة أو بيده) بالدرجات.
  final Map<int, int> fixedAzimuth;

  /// أزواج أجهزةٍ هي طرفا وصلةٍ واحدة («الترابط») — مفتاحها [pairKey].
  final Set<int> linked;

  static const none = SpectrumSiteHints();

  /// مفتاح زوجٍ لا يهمّ ترتيبه.
  static int pairKey(int a, int b) => a < b ? a * 0x100000000 + b : b * 0x100000000 + a;
}

/// أكبر من هذا بين اتّجاهين ثبّتهما الوكيل ⇒ ظهراً لظهر: إعادة استعمال القناة مقبولة (قاعدة «عرض البرج» نفسها).
const kBackToBackDeg = 120;

/// متلاصقتان: لا تراكب والفاصل دون هذا — على برجٍ واحد يشوّش كلٌّ على جاره بلا فاصل حماية.
const kAdjacentGapMhz = 5.0;

/// الضجيج من هذا فأعلى «مرتفع»، ومن [kNoiseSevereDbm] «عالٍ». الأرضيّة النظيفة قرب −100 (قيس: ميكروتك −100…−110،
/// يوبيكويتي M ‏−96).
const kNoiseHighDbm = -90;
const kNoiseSevereDbm = -85;

/// CCQ دون هذا «منخفض»؛ ويُنسب للتداخل حين متوسّط إشارة المشتركين من [kGoodSignalDbm] فأفضل.
const kLowCcq = 70;
const kSevereCcq = 40;
const kGoodSignalDbm = -70;

/// أصغر فراغٍ يُذكر (قناة ٢٠).
const kMinGapMhz = 20.0;

int _angleGap(int a, int b) {
  final d = (((a - b) % 360) + 360) % 360;
  return d > 180 ? 360 - d : d;
}

String _t(double v) => v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);

SiteRelation _relation(SpectrumRadio a, SpectrumRadio b) {
  if (a.id == b.id) return SiteRelation.same;
  if (a.site == 0 || b.site == 0) return SiteRelation.unknown;
  return a.site == b.site ? SiteRelation.same : SiteRelation.other;
}

/// طرفا وصلةٍ واحدة لا يتشابكان — هما على القناة نفسها بالتعريف: زوجٌ ربطه الوكيل في «الترابط»، أو نقطة وصولٍ ومحطّتها
/// (أو محطّتان) بالـSSID نفسه. نقطتا وصولٍ بالـSSID نفسه سكتران — يتشابكان.
bool _sameLink(SpectrumRadio a, SpectrumRadio b, SpectrumSiteHints h) {
  if (a.id == b.id) return false;
  if (h.linked.contains(SpectrumSiteHints.pairKey(a.id, b.id))) return true;
  // شبكات الراديو كلّها (وواجهاته الافتراضيّة): محطّةٌ على أيٍّ منها طرف وصلةٍ معه
  if (a.radio.ssids.intersection(b.radio.ssids).isEmpty) return false;
  return !(a.radio.isAp == true && b.radio.isAp == true) && (a.radio.isAp != null || b.radio.isAp != null);
}

bool _backToBack(SpectrumRadio a, SpectrumRadio b, SpectrumSiteHints h) {
  final x = h.fixedAzimuth[a.id];
  final y = h.fixedAzimuth[b.id];
  return a.id != b.id && x != null && y != null && _angleGap(x, y) > kBackToBackDeg;
}

/// التشابك بين نطاقين — null حين لا تراكب ولا تلاصق. مكشوفةٌ ليستعملها «عرض البرج» بالحساب نفسه.
({OverlapKind kind, double mhz, bool certain})? overlapOf(RadioBand a, RadioBand b, {bool adjacent = true}) {
  final sure = a.certainOverlap(b);
  if (sure > 0) {
    final same = a.exact && b.exact && a.lowMhz == b.lowMhz && a.highMhz == b.highMhz;
    return (kind: same ? OverlapKind.same : OverlapKind.overlap, mhz: sure, certain: true);
  }
  final maybe = a.possibleOverlap(b);
  if (maybe > 0) return (kind: OverlapKind.overlap, mhz: maybe, certain: false);
  if (adjacent && a.exact && b.exact && -sure < kAdjacentGapMhz) return (kind: OverlapKind.adjacent, mhz: 0, certain: true);
  return null;
}

/// نطاقات بقيّة راديوات الوكيل بالنسبة لـ[of] — لفحص الجوّ («أهدأ قناة» لا تُقترح فوق جاره): القريبة (برجه، أو مجهولة
/// الموقع — تتشابك معه لو جاورها) والبعيدة (أبراجٌ أخرى). طرفا وصلته ينتقلان معه، والمتعاكس معه بتثبيت الوكيل يُعاد
/// استعمال قناته — ليسا جيراناً.
({List<RadioBand> near, List<RadioBand> far}) neighborBands(SpectrumRadio of, List<SpectrumRadio> all,
    {SpectrumSiteHints hints = SpectrumSiteHints.none}) {
  final near = <RadioBand>[];
  final far = <RadioBand>[];
  for (final o in all) {
    if (identical(o, of) || o.radio.band == null || o.band.family != of.band.family) continue;
    if (_sameLink(of, o, hints) || _backToBack(of, o, hints)) continue;
    (_relation(of, o) == SiteRelation.other ? far : near).add(o.band);
  }
  return (near: near, far: far);
}

int _rank(SpectrumConflict c) =>
    (c.kind == OverlapKind.adjacent ? 100 : 0) + (c.certain ? 0 : 10) + c.site.index * 20 + (c.kind == OverlapKind.same ? 0 : 1);

/// الحساب كلّه. [radios] بنطاقٍ أو بلاه (من بلا نطاق يُفرز إلى [SpectrumReport.noBand]).
SpectrumReport analyzeSpectrum(List<SpectrumRadio> radios, {SpectrumSiteHints hints = SpectrumSiteHints.none}) {
  final withBand = [for (final r in radios) if (r.radio.band != null) r]
    ..sort((x, y) {
      final c = x.band.lowMhz.compareTo(y.band.lowMhz);
      if (c != 0) return c;
      final n = x.device.name.compareTo(y.device.name);
      return n != 0 ? n : x.radio.name.compareTo(y.radio.name);
    });
  final noBand = [for (final r in radios) if (r.radio.band == null) r]
    ..sort((x, y) => x.device.name.compareTo(y.device.name));

  // ── التشابك ──
  final conflicts = <SpectrumConflict>[];
  for (var i = 0; i < withBand.length; i++) {
    for (var j = i + 1; j < withBand.length; j++) {
      final a = withBand[i];
      final b = withBand[j];
      if (a.band.family != b.band.family) continue;
      final site = _relation(a, b);
      final o = overlapOf(a.band, b.band, adjacent: site != SiteRelation.other);
      if (o == null) continue;
      if (_sameLink(a, b, hints) || _backToBack(a, b, hints)) continue;
      conflicts.add(SpectrumConflict(a: a, b: b, kind: o.kind, mhz: o.mhz, certain: o.certain, site: site));
    }
  }
  final order = {for (var i = 0; i < conflicts.length; i++) conflicts[i]: i};
  conflicts.sort((x, y) {
    final r = _rank(x).compareTo(_rank(y));
    if (r != 0) return r;
    final m = y.mhz.compareTo(x.mhz);
    return m != 0 ? m : order[x]!.compareTo(order[y]!);
  });

  // ── الفراغات (من أوسع ما تحتمله النطاقات — لا يُقترح ما قد يكون مشغولاً) ──
  final gaps = <RadioFamily, List<SpectrumGap>>{};
  for (final f in RadioFamily.values) {
    final fam = [for (final r in withBand) if (r.band.family == f) r.band];
    if (fam.length < 2) continue;
    final g = _gapsBetween(fam);
    if (g.isNotEmpty) gaps[f] = g;
  }

  return SpectrumReport(
    radios: withBand,
    noBand: noBand,
    conflicts: conflicts,
    gaps: gaps,
    moves: _suggest(withBand, hints),
    findings: _findings(withBand),
  );
}

List<SpectrumGap> _gapsBetween(List<RadioBand> bands) {
  final iv = [for (final b in bands) (b.lowMhz, b.highMhz)]..sort((x, y) => x.$1.compareTo(y.$1));
  final out = <SpectrumGap>[];
  var end = iv.first.$2;
  for (final (lo, hi) in iv.skip(1)) {
    if (lo - end >= kMinGapMhz) out.add(SpectrumGap(end, lo));
    end = math.max(end, hi);
  }
  return out;
}

/// حدود البحث عن قناةٍ مقترحة: ما تستعمله شبكة الوكيل أصلاً، ممدوداً لنطاق ٥ GHz الشائع (5170–5835) أو 2.4 (2402–2482).
/// 60 GHz بلا اقتراح (قنواتها أربع ثابتة).
({double low, double high})? _searchRange(RadioFamily f, List<SpectrumRadio> all) {
  final fam = [for (final r in all) if (r.band.family == f) r.band];
  if (fam.isEmpty || f == RadioFamily.g60) return null;
  final lo = fam.map((b) => b.lowMhz).reduce(math.min);
  final hi = fam.map((b) => b.highMhz).reduce(math.max);
  return f == RadioFamily.g24 ? (low: math.min(lo, 2402), high: math.max(hi, 2482)) : (low: math.min(lo, 5170), high: math.max(hi, 5835));
}

/// اقتراح النقل: يُنقل الأكثر تشابكاً أوّلاً (نقلةٌ تحلّ أكثر من تشابك)، ونقطة الوصول وحدها تُنقل — ومحطّتها المسجَّلة (طرف
/// وصلتها) تنتقل معها، فيُحسب تشابك الطرفين معاً. الهدف: قناةٌ بلا أيّ تراكبٍ محتمل على موقعَي الطرفين، يُفضَّل الفارغ من
/// الشبكة كلّها، ثمّ الأبعد عن جيرانه، ثمّ الأقرب لقناته الحاليّة.
List<SpectrumMove> _suggest(List<SpectrumRadio> all, SpectrumSiteHints hints) {
  final current = {for (final r in all) r: r.band};
  final moves = <SpectrumMove>[];
  bool near(SpectrumRadio a, SpectrumRadio b) =>
      !identical(a, b) && _relation(a, b) != SiteRelation.other && !_sameLink(a, b, hints) && !_backToBack(a, b, hints);
  bool clash(SpectrumRadio a, SpectrumRadio b) =>
      current[a]!.family == current[b]!.family && near(a, b) && current[a]!.possibleOverlap(current[b]!) > 0;
  int degree(SpectrumRadio r) => all.where((o) => clash(r, o)).length;
  // نقطة الوصول ومحطّاتها المسجَّلة وحدةٌ واحدة على قناةٍ واحدة
  List<SpectrumRadio> unitOf(SpectrumRadio r) => [r, for (final o in all) if (!identical(o, r) && _sameLink(r, o, hints)) o];
  int unitDegree(SpectrumRadio r) => unitOf(r).fold(0, (n, u) => n + degree(u));

  final moved = <SpectrumRadio>{};
  for (var guard = 0; guard < all.length; guard++) {
    final candidates = [for (final r in all) if (!moved.contains(r) && r.radio.isAp != false && unitDegree(r) > 0) r];
    if (candidates.isEmpty) break;
    candidates.sort((x, y) {
      final d = unitDegree(y).compareTo(unitDegree(x));
      if (d != 0) return d;
      // الأقلّ مشتركين أوّلاً (نقله أخفّ)؛ المجهول عدده كالمشغول
      final c = (x.radio.clients ?? 1 << 20).compareTo(y.radio.clients ?? 1 << 20);
      if (c != 0) return c;
      final w = y.band.widthMhz.compareTo(x.band.widthMhz);
      return w != 0 ? w : all.indexOf(x).compareTo(all.indexOf(y));
    });
    final r = candidates.first;
    final unit = unitOf(r);
    moved.addAll(unit);
    final range = _searchRange(r.band.family, all);
    if (range == null) continue;
    final here = current[r]!;
    final span = here.highMhz - here.lowMhz;
    RadioBand? best;
    var bestFree = false;
    var bestClear = -1.0;
    var bestShift = double.infinity;
    // شبكة ٥ MHz انطلاقاً من موضعه الحاليّ ⇒ قناة التحكّم تبقى على مضاعفات ما كانت عليه
    final firstK = ((range.low - here.lowMhz) / 5).ceil();
    final lastK = ((range.high - span - here.lowMhz) / 5).floor();
    for (var k = firstK; k <= lastK; k++) {
      if (k == 0) continue;
      final cand = here.movedTo(here.lowMhz + 5.0 * k);
      var ok = true;
      var free = true;
      var clear = double.infinity;
      for (final o in all) {
        if (unit.contains(o) || current[o]!.family != cand.family) continue;
        final over = cand.possibleOverlap(current[o]!);
        if (unit.any((u) => near(u, o))) {
          if (over > 0) {
            ok = false;
            break;
          }
          clear = math.min(clear, -over);
        } else if (over > 0) {
          free = false;
        }
      }
      if (!ok) continue;
      final c = math.min(clear, 40.0);
      final shift = (5.0 * k).abs();
      final better = best == null || (free != bestFree ? free : (c != bestClear ? c > bestClear : shift < bestShift));
      if (better) {
        best = cand;
        bestFree = free;
        bestClear = c;
        bestShift = shift;
      }
    }
    if (best == null) continue;
    for (final u in unit) {
      current[u] = best;
    }
    moves.add(SpectrumMove(radio: r, to: best, networkFree: bestFree, clearMhz: bestClear));
  }
  return moves;
}

List<SpectrumFinding> _findings(List<SpectrumRadio> all) {
  final out = <SpectrumFinding>[];
  for (final r in all) {
    final n = r.radio.noise;
    if (n != null && n >= kNoiseHighDbm) {
      out.add(SpectrumFinding(radio: r, kind: PollutionKind.noise, value: n, severe: n >= kNoiseSevereDbm));
    }
    final q = r.radio.ccq;
    final sig = r.avgSignal;
    if (r.radio.isAp == true && q != null && q < kLowCcq && sig != null && sig >= kGoodSignalDbm && (r.radio.clients ?? 1) > 0) {
      out.add(SpectrumFinding(radio: r, kind: PollutionKind.quality, value: q, severe: q < kSevereCcq));
    }
  }
  out.sort((x, y) => (y.severe ? 1 : 0).compareTo(x.severe ? 1 : 0));
  return out;
}
