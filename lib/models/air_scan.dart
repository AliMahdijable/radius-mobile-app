import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'radio_band.dart';

/// «فحص الجوّ» — المرحلة الثانية من «تشابك التردّدات» (٢٠ ديسمبر؛ المالك: «فحص أفضل جنل قناه تردد فارغ بالجو للسكاتر»،
/// ثمّ «ابدي بالمرحله الثانيه»): ما يراه راديو الوكيل حوله فعلاً — الشبكات الأخرى، وكم ينشغل كلّ تردّد — لا تردّدات
/// أجهزته وحدها.
///
/// الصيغ هنا كما ردّها جهازٌ حقيقيّ (BaseBox 5 · RouterOS 6.49.19، ٢٠ ديسمبر) لا كما يُظنّ:
/// - `scan`: `address, ssid, channel («5265/20-Ce/an»), sig, nf, snr, radio-name, routeros-version, .section` — والصفوف
///   تتكرّر كلّ قسم (~ثانية) فالشبكة الواحدة تُعرف بعنوانها؛ والفحص الخلفيّ بلا `nf`/`snr`.
/// - `frequency-monitor`: `freq, use («55.7» ٪), nf, .section` لكلّ 5 MHz من قائمة مسح الواجهة؛ القيمة لحظيّة تتبدّل
///   بين الأقسام (5200: 55.7٪ ثمّ 6.6٪) ⇒ متوسّطٌ وذروة.
///
/// ⛔ لا رقم مخترع: ما لم يُقَس لا يُقترح؛ والفحص محدودٌ بقائمة مسح الجهاز — ما خارجها «لم يُفحص» لا «فارغ».

/// شبكةٌ رآها الفحص (نقطة وصولٍ لغير الوكيل أو له).
@immutable
class AirNetwork {
  const AirNetwork({
    required this.bssid,
    this.ssid = '',
    this.channel = '',
    this.band,
    this.signal,
    this.noise,
    this.snr,
    this.routerOs,
    this.seen = 1,
  });

  /// عنوان نقطة الوصول — هويّتها (الصفوف تتكرّر به).
  final String bssid;
  final String ssid;

  /// القناة كما كتبها الجهاز («5265/20-Ce/an») ونطاقها في الجوّ (null لما لا يُقرأ).
  final String channel;
  final RadioBand? band;

  /// أقوى إشارةٍ رُئيت بها dBm — وأرضيّة الضجيج ونسبة الإشارة للضجيج حين قالها الفحص (العاديّ وحده).
  final int? signal;
  final int? noise;
  final int? snr;

  /// إصدار RouterOS حين عرّفت الشبكة نفسها به (ميكروتك) — null لغيرها.
  final String? routerOs;

  /// كم مرّةً ظهرت في الأقسام.
  final int seen;

  @override
  String toString() => 'AirNetwork($channel sig=$signal seen=$seen)';
}

/// انشغال تردّدٍ واحد كما قاسه الراديو (قناة ٢٠ حول [freqMhz]).
@immutable
class AirUse {
  const AirUse({required this.freqMhz, required this.avgPct, required this.peakPct, this.noise, this.samples = 1});

  final int freqMhz;

  /// متوسّط الانشغال ٪ بين الأقسام، وأعلاه.
  final double avgPct;
  final double peakPct;

  /// متوسّط أرضيّة الضجيج dBm.
  final int? noise;
  final int samples;

  @override
  String toString() => '$freqMhz:${avgPct.toStringAsFixed(1)}%↑${peakPct.toStringAsFixed(1)}';
}

/// قناةٌ هادئة يقترحها الفحص.
@immutable
class AirPick {
  const AirPick({
    required this.band,
    required this.usePct,
    required this.peakPct,
    this.noise,
    this.neighbors = 0,
    this.strongest,
    this.usedElsewhere = false,
  });

  final RadioBand band;

  /// أسوأ متوسّط انشغالٍ بين قطع الـ20 التي تشغلها القناة، وأعلى ذروةٍ فيها.
  final double usePct;
  final double peakPct;
  final int? noise;

  /// شبكاتٌ رآها الفحص تتراكب معها، وأقواها إشارةً.
  final int neighbors;
  final int? strongest;

  /// يشغلها جهازٌ للوكيل على برجٍ آخر (فارغةٌ على برجه).
  final bool usedElsewhere;

  @override
  String toString() =>
      '${band.controlMhz}/${band.widthMhz} use=${usePct.toStringAsFixed(1)} n=$neighbors${strongest == null ? '' : '@$strongest'}${usedElsewhere ? ' elsewhere' : ''}';
}

/// حصيلة فحصٍ واحد لراديو واحد.
@immutable
class AirScan {
  const AirScan({
    required this.at,
    required this.iface,
    this.own,
    this.background = false,
    this.networks = const [],
    this.usage = const [],
    this.scanList = '',
    this.took = Duration.zero,
    this.backOnChannel,
    this.clientsBefore,
  });

  final DateTime at;
  final String iface;

  /// قناة الراديو نفسه لحظة الفحص.
  final RadioBand? own;

  /// فحصٌ خلفيّ (بلا ترك القناة — يرى أقلّ، وبلا انشغال التردّدات).
  final bool background;
  final List<AirNetwork> networks;

  /// مرتّبةً بالتردّد. فارغةٌ في الفحص الخلفيّ.
  final List<AirUse> usage;

  /// قائمة مسح الواجهة كما كتبها الجهاز («5200-5400» · «default»).
  final String scanList;
  final Duration took;

  /// هل عاد الراديو لقناته شغّالاً بعد الفحص؟ null = لم يُتحقّق.
  final bool? backOnChannel;

  /// المتّصلون عليه قبل الفحص.
  final int? clientsBefore;

  /// ما غطّاه قياس الانشغال MHz (حافّتا أدنى قناةٍ وأعلاها) — null بلا قياس.
  ({int low, int high})? get covered => usage.isEmpty ? null : (low: usage.first.freqMhz, high: usage.last.freqMhz);

  // ─────────────────────────── القراءة من صفوف الجهاز ───────────────────────────

  static int? _int(String? raw) {
    final m = RegExp(r'-?\d+').firstMatch(raw ?? '');
    return m == null ? null : int.tryParse(m.group(0)!);
  }

  static double? _pct(String? raw) {
    final m = RegExp(r'\d+(\.\d+)?').firstMatch(raw ?? '');
    final v = m == null ? null : double.tryParse(m.group(0)!);
    return v == null || v < 0 || v > 100 ? null : v;
  }

  /// إشارةٌ معقولة (سالبة حتى −120) — غيرها مجهول.
  static int? _dbm(String? raw) {
    final v = _int(raw);
    return v == null || v >= 0 || v < -120 ? null : v;
  }

  /// صفوف `scan` ⇒ الشبكات، كلٌّ مرّةً واحدة بعنوانها: أقوى إشارةٍ رُئيت بضجيجها ونسبتها (أرقام اللحظة نفسها)، وآخر
  /// قناةٍ قيلت. من الأقوى.
  static List<AirNetwork> networksFromRows(List<Map<String, String>> rows) {
    final by = <String, AirNetwork>{};
    for (final r in rows) {
      final addr = (r['address'] ?? '').trim().toUpperCase();
      if (addr.isEmpty) continue;
      final ch = (r['channel'] ?? '').trim();
      final sig = _dbm(r['sig']);
      final prev = by[addr];
      // أرقام هذا الصفّ تغلب حين إشارته الأقوى حتى الآن (أو لا إشارة سابقة)
      final stronger = sig != null && (prev?.signal == null || sig > prev!.signal!);
      final ros = (r['routeros-version'] ?? '').trim();
      by[addr] = AirNetwork(
        bssid: addr,
        ssid: (r['ssid'] ?? prev?.ssid ?? '').trim(),
        channel: ch.isNotEmpty ? ch : (prev?.channel ?? ''),
        band: RadioBand.fromMikrotikChannel(ch) ?? prev?.band,
        signal: stronger ? sig : prev?.signal,
        noise: (stronger ? _dbm(r['nf']) : null) ?? prev?.noise ?? _dbm(r['nf']),
        snr: (stronger ? _int(r['snr']) : null) ?? prev?.snr ?? _int(r['snr']),
        routerOs: ros.isNotEmpty ? ros : prev?.routerOs,
        seen: (prev?.seen ?? 0) + 1,
      );
    }
    return by.values.toList()
      ..sort((a, b) {
        final c = (b.signal ?? -999).compareTo(a.signal ?? -999);
        return c != 0 ? c : a.bssid.compareTo(b.bssid);
      });
  }

  /// صفوف `frequency-monitor` ⇒ انشغال كلّ تردّد: متوسّطٌ وذروة بين الأقسام، بترتيب التردّد. صفٌّ بلا نسبةٍ تُقرأ يُهمَل.
  static List<AirUse> usageFromRows(List<Map<String, String>> rows) {
    final sum = <int, double>{};
    final peak = <int, double>{};
    final n = <int, int>{};
    final nfSum = <int, int>{};
    final nfN = <int, int>{};
    for (final r in rows) {
      final f = _int(r['freq']);
      final u = _pct(r['use']);
      if (f == null || f <= 0 || u == null) continue;
      sum[f] = (sum[f] ?? 0) + u;
      peak[f] = math.max(peak[f] ?? 0, u);
      n[f] = (n[f] ?? 0) + 1;
      final nf = _dbm(r['nf']);
      if (nf != null) {
        nfSum[f] = (nfSum[f] ?? 0) + nf;
        nfN[f] = (nfN[f] ?? 0) + 1;
      }
    }
    final freqs = sum.keys.toList()..sort();
    return [
      for (final f in freqs)
        AirUse(
          freqMhz: f,
          avgPct: sum[f]! / n[f]!,
          peakPct: peak[f]!,
          noise: nfN[f] == null ? null : (nfSum[f]! / nfN[f]!).round(),
          samples: n[f]!,
        ),
    ];
  }

  // ─────────────────────────── الحساب ───────────────────────────

  /// نصف عرض قطعة الـ20: قياسٌ مركزه ضمن هذا البعد عن مركز القطعة يتراكب نصفه فأكثر معها.
  static const halfBlockMhz = 10.0;

  /// انشغال قطعة 20 حول [centerMhz]: **أعلى** متوسّطٍ بين القياسات التي تتراكب نصفها فأكثر معها (المركز ±10 على شبكة
  /// 5 MHz)، وأعلى ذروة. null حين لم يُقَس مركزها نفسه.
  ///
  /// لماذا لا قراءة المركز وحدها: القياس لحظيّ لكلّ تردّد ويتأرجح — قيس حيّاً (٢١ ديسمبر، سكتر المالك) 5290 = 22٪ وجاره
  /// الملاصق 5295 = 0٪ ثمّ 5300 = 5٪، وقناة 20 حول 5295 تغطّي ثلاثتها. قراءةٌ يتيمة هادئة بجوار مزدحمة لا تُصدَّق.
  ({double avg, double peak, int? noise})? _blockUse(double centerMhz) {
    var measured = false;
    var avg = -1.0;
    var peak = -1.0;
    int? nf;
    for (final u in usage) {
      final d = (u.freqMhz - centerMhz).abs();
      if (d > halfBlockMhz + 0.5) continue;
      if (d < 0.5) measured = true;
      avg = math.max(avg, u.avgPct);
      peak = math.max(peak, u.peakPct);
      if (u.noise != null) nf = nf == null ? u.noise : math.max(nf, u.noise!);
    }
    return measured ? (avg: avg, peak: peak, noise: nf) : null;
  }

  /// مراكز قطع الـ20 التي يشغلها [band] (قناة 20 فما دون: مركزها وحده).
  static List<double> blocksOf(RadioBand band) {
    final span = band.highMhz - band.lowMhz;
    if (span <= 20) return [(band.lowMhz + band.highMhz) / 2];
    return [for (var c = band.lowMhz + 10; c < band.highMhz; c += 20) c];
  }

  /// انشغال قناةٍ بعينها من القياس: أسوأ قطعها ([_blockUse])، وأعلى ذروة. null حين لم يُقَس مركز قطعةٍ منها (خارج قائمة
  /// المسح).
  ({double usePct, double peakPct, int? noise})? useOf(RadioBand band) {
    var worst = -1.0;
    var peak = -1.0;
    int? nf;
    for (final c in blocksOf(band)) {
      final u = _blockUse(c);
      if (u == null) return null;
      worst = math.max(worst, u.avg);
      peak = math.max(peak, u.peak);
      if (u.noise != null) nf = nf == null ? u.noise : math.max(nf, u.noise!);
    }
    return worst < 0 ? null : (usePct: worst, peakPct: peak, noise: nf);
  }

  /// فرق انشغالٍ دون هذا (نقاط مئويّة) لا يُفاضَل به بين قناتين — القياس لحظيّ يتأرجح.
  static const useGradePct = 3.0;

  /// الشبكات التي يتراكب نطاقها مع [band] (بأيّ احتمال).
  List<AirNetwork> over(RadioBand band) =>
      [for (final n in networks) if (n.band != null && n.band!.family == band.family && n.band!.possibleOverlap(band) > 0) n];

  /// أهدأ القنوات لراديو نطاقه [like] (يُحفظ عرضه وموضع قناة التحكّم فيه): كلّ موضعٍ قيست قطعه كلّها ولا يتراكب مع قناته
  /// الحاليّة (تلك مرجعٌ يُعرض وحده — إزاحة 5 MHz ليست «قناةً أخرى»). الترتيب: الأقلّ انشغالاً (بدرجاتٍ من ثلاث نقاط — فرقٌ
  /// دونها ضجيج قياس)، ثمّ داخل الدرجة الفارغ من أجهزته كلّها، ثمّ ما لا شبكة قويّة مرئيّة عليه، ثمّ الأقلّ ذروةً، ثمّ الأقرب
  /// لقناته. ما يتراكب مع [avoid] (أجهزة الوكيل القريبة) لا يُقترح؛ وما يتراكب مع [elsewhere] (أجهزته على أبراجٍ أخرى)
  /// يُقترح بعلامته — القياس هو الحكم: برجه الآخر إن سُمع هنا ظهر انشغالاً، وإن لم يُسمع فإعادة استعمال قناته سليمة.
  /// المقترحات لا تتراكب فيما بينها. فارغةٌ بلا قياس انشغال.
  List<AirPick> quietest(
    RadioBand like, {
    List<RadioBand> avoid = const [],
    List<RadioBand> elsewhere = const [],
    int max = 3,
  }) {
    if (usage.isEmpty) return const [];
    final cands = <AirPick>[];
    final shifts = <AirPick, double>{};
    for (final u in usage) {
      // أدنى قطعةٍ من القناة تتمركز على تردّدٍ مقيس
      final first = blocksOf(like).first - like.lowMhz;
      final cand = like.movedTo(u.freqMhz - first);
      if (cand.possibleOverlap(like) > 0) continue; // قناته الحاليّة وما يتراكب معها مرجعٌ لا اقتراح
      final use = useOf(cand);
      if (use == null) continue;
      if (avoid.any((b) => b.family == cand.family && b.possibleOverlap(cand) > 0)) continue;
      final hit = over(cand);
      final sig = [for (final n in hit) if (n.signal != null) n.signal!];
      final pick = AirPick(
        band: cand,
        usePct: use.usePct,
        peakPct: use.peakPct,
        noise: use.noise,
        neighbors: hit.length,
        strongest: sig.isEmpty ? null : sig.reduce(math.max),
        usedElsewhere: elsewhere.any((b) => b.family == cand.family && b.possibleOverlap(cand) > 0),
      );
      cands.add(pick);
      shifts[pick] = (cand.lowMhz - like.lowMhz).abs();
    }
    // شبكةٌ قويّة مرئيّة على القناة قد تكون صامتةً لحظة القياس: 0 لا شبكة · 1 ضعيفة · 2 من −75 · 3 من −65
    int loud(AirPick p) => p.strongest == null ? (p.neighbors == 0 ? 0 : 1) : (p.strongest! >= -65 ? 3 : (p.strongest! >= -75 ? 2 : 1));
    cands.sort((a, b) {
      final g = (a.usePct / useGradePct).floor().compareTo((b.usePct / useGradePct).floor());
      if (g != 0) return g;
      final e = (a.usedElsewhere ? 1 : 0).compareTo(b.usedElsewhere ? 1 : 0);
      if (e != 0) return e;
      final l = loud(a).compareTo(loud(b));
      if (l != 0) return l;
      final c = a.usePct.compareTo(b.usePct);
      if (c != 0) return c;
      final p = a.peakPct.compareTo(b.peakPct);
      return p != 0 ? p : shifts[a]!.compareTo(shifts[b]!);
    });
    final out = <AirPick>[];
    for (final c in cands) {
      if (out.any((o) => o.band.possibleOverlap(c.band) > 0)) continue;
      out.add(c);
      if (out.length >= max) break;
    }
    return out;
  }
}

/// آخر فحصٍ لكلّ راديو (بالذاكرة وحدها — الجوّ يتبدّل، وفحصٌ قديم لا يُعرض كأنّه الآن).
class AirScanStore {
  AirScanStore._();
  static final instance = AirScanStore._();

  /// بعدها الفحص «قديم»: يُعرض بعمره ولا يُبنى عليه اقتراح.
  static const fresh = Duration(minutes: 30);

  final _byRadio = <String, AirScan>{};

  /// يتبدّل مع كلّ فحصٍ جديد — الشاشات تسمعه.
  final changed = ValueNotifier<int>(0);

  static String _key(int deviceId, String iface) => '$deviceId|$iface';

  void put(int deviceId, AirScan scan) {
    _byRadio[_key(deviceId, scan.iface)] = scan;
    changed.value++;
  }

  AirScan? of(int deviceId, String iface) => _byRadio[_key(deviceId, iface)];

  /// آخر فحوص الجهاز (كلّ راديوه) — الأحدث أوّلاً.
  List<AirScan> ofDevice(int deviceId) => [
        for (final e in _byRadio.entries)
          if (e.key.startsWith('$deviceId|')) e.value,
      ]..sort((a, b) => b.at.compareTo(a.at));

  @visibleForTesting
  void clear() {
    _byRadio.clear();
    changed.value++;
  }
}
