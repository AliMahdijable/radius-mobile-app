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
/// - يوبيكويتي airOS M (PowerBeam M5 · XW v6.3.11، ٢١ ديسمبر — المالك: «اي جرب على PowerBeam»): `iwlist ath0 scan | scanparser`
///   يردّ قائمة JSON، عنصرها `mac, mode («Master»), frequency (GHz نصّاً: «5.305»), channel, quality, signal_level,
///   noise_level, encryption, essid, htcap (0 = 802.11a · 1 = HT20 · 2 = HT40 بلا اتّجاه), airmax_ie, mtik_name, ieee_mode`،
///   وأوّلها أثناء الفحص `{"scan_status":"scanning"}` وبعده `"stopped"`. **لا نسبة انشغال في airOS**: الشبكات وحدها.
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

/// قناةٌ يقترحها الفحص: الأهدأ قياساً ([AirScan.quietest])، أو الخالية من الشبكات المرئيّة حين لا يقيس الجهاز
/// الانشغال ([AirScan.clearest]).
@immutable
class AirPick {
  const AirPick({
    required this.band,
    this.usePct,
    this.peakPct,
    this.noise,
    this.neighbors = 0,
    this.strongest,
    this.usedElsewhere = false,
    this.window,
  });

  final RadioBand band;

  /// أسوأ متوسّط انشغالٍ بين قطع الـ20 التي تشغلها القناة، وأعلى ذروةٍ فيها — null حين لم يقس الفحص انشغالاً (يوبيكويتي):
  /// لا صفر يُظنّ قياساً.
  final double? usePct;
  final double? peakPct;
  final int? noise;

  /// شبكاتٌ رآها الفحص تتراكب معها، وأقواها إشارةً.
  final int neighbors;
  final int? strongest;

  /// يشغلها جهازٌ للوكيل على برجٍ آخر (فارغةٌ على برجه).
  final bool usedElsewhere;

  /// النافذة الخالية التي تقع فيها (اقتراحٌ بالشبكات المرئيّة): كلّ قناةٍ بعرضه داخلها بلا شبكةٍ مرئيّة عليها.
  final ({double low, double high})? window;

  @override
  String toString() =>
      '${band.controlMhz}/${band.widthMhz}${usePct == null ? '' : ' use=${usePct!.toStringAsFixed(1)}'} n=$neighbors${strongest == null ? '' : '@$strongest'}${usedElsewhere ? ' elsewhere' : ''}${window == null ? '' : ' win=${window!.low.round()}–${window!.high.round()}'}';
}

/// طريقة فحص الراديو: RouterOS يقيس انشغال التردّدات ويرى الشبكات؛ airOS يرى الشبكات وحدها.
enum AirRadioKind { routerOs, airOs }

/// خطوات الفحص للتقدّم.
enum AirScanStep { usage, networks, verify }

/// حال راديو قبل فحص الجوّ — ما تعرضه نافذة التأكيد بأرقامٍ طازجة.
@immutable
class AirRadioState {
  const AirRadioState({
    required this.name,
    required this.isAp,
    this.band,
    this.clients,
    this.scanList = '',
    this.protocol = '',
    this.running = true,
    this.kind = AirRadioKind.routerOs,
    this.freqs = const [],
    this.surveyFor,
  });

  final String name;
  final bool isAp;

  /// قناته الآن (من monitor ثمّ الإعداد) — null حين لا تُعرف.
  final RadioBand? band;

  /// المتّصلون عليه الآن (وعلى واجهاته الافتراضيّة) — null حين لم يقل الجهاز عدداً.
  final int? clients;

  /// قائمة المسح كما كتبها الجهاز: الفحص يغطّيها وحدها. في airOS: حدّا قائمة تردّداته («4920-6100»).
  final String scanList;

  /// البروتوكول العامل («802.11» · «nv2» · «nstreme») — RouterOS وحده.
  final String protocol;
  final bool running;
  final AirRadioKind kind;

  /// airOS: تردّدات الجهاز التي يمرّ عليها الفحص (قائمة قنواته) مرتّبةً — فارغةٌ حين لم تُقرأ، ولـRouterOS.
  final List<int> freqs;

  /// airOS: كم يطول فحص الشبكات تقديراً (من طول قائمة التردّدات) — null لـRouterOS.
  final Duration? surveyFor;

  /// هل يقيس فحصه نسبة انشغال التردّدات؟ (RouterOS: نعم · airOS: الشبكات وحدها.)
  bool get measuresUse => kind == AirRadioKind.routerOs;

  /// الفحص الخلفيّ (بلا ترك القناة) يعمل ببروتوكول 802.11 على RouterOS وحده.
  bool get backgroundOk => kind == AirRadioKind.routerOs && protocol.toLowerCase() == '802.11';

  /// حدّا قائمة المسح حين كُتبت مدىً واحداً («5200-5400»)، وإلّا null («default»، قائمة تردّدات، اسم قناة).
  ({int low, int high})? get scanRange {
    final m = RegExp(r'^\s*(\d{4,5})\s*-\s*(\d{4,5})\s*$').firstMatch(scanList);
    if (m == null) return null;
    final a = int.parse(m.group(1)!);
    final b = int.parse(m.group(2)!);
    return a < b ? (low: a, high: b) : null;
  }

  /// RouterOS: كم ثانيةً يُقاس الانشغال — أربع مرّاتٍ على القائمة (الجهاز يقيس ~22 تردّداً بالثانية — قيس حيّاً)، بين 12 و26
  /// ثانية. القراءة الواحدة لحظيّة تتأرجح (في 12 ثانية على 41 تردّداً نال بعضها 3 قراءات وبعضها 11) ⇒ مدّةٌ أقصر أرقامها
  /// أضعف. قائمةٌ لا يُعرف طولها («default» = كلّ ما يسمح به الجهاز) ⇒ 22.
  Duration get monitorFor {
    final r = scanRange;
    if (r == null) return const Duration(seconds: 22);
    final freqs = (r.high - r.low) ~/ 5 + 1;
    final pass = (freqs / 22).ceil();
    return Duration(seconds: (pass * 4 + 4).clamp(12, 26));
  }
}

/// حصيلة فحصٍ واحد لراديو واحد.
@immutable
class AirScan {
  const AirScan({
    required this.at,
    required this.iface,
    this.own,
    this.kind = AirRadioKind.routerOs,
    this.background = false,
    this.networks = const [],
    this.usage = const [],
    this.scanned = const [],
    this.scanList = '',
    this.took = Duration.zero,
    this.backOnChannel,
    this.clientsBefore,
  });

  final DateTime at;
  final String iface;

  /// قناة الراديو نفسه لحظة الفحص.
  final RadioBand? own;

  /// طريقة الفحص: RouterOS (انشغالٌ وشبكات) أو airOS (الشبكات وحدها).
  final AirRadioKind kind;

  /// فحصٌ خلفيّ (بلا ترك القناة — يرى أقلّ، وبلا انشغال التردّدات).
  final bool background;
  final List<AirNetwork> networks;

  /// مرتّبةً بالتردّد. فارغةٌ في الفحص الخلفيّ، وفي فحص يوبيكويتي (لا يقيس الانشغال).
  final List<AirUse> usage;

  /// التردّدات التي مرّ عليها فحص الشبكات مرتّبةً (airOS: قائمة قنوات الجهاز) — فارغةٌ حين لا تُعرف (RouterOS: قائمة مسحه
  /// نصٌّ في [scanList]، وما قيس انشغاله في [usage]).
  final List<int> scanned;

  /// قائمة مسح الواجهة كما كتبها الجهاز («5200-5400» · «default»).
  final String scanList;
  final Duration took;

  /// هل عاد الراديو لقناته شغّالاً بعد الفحص؟ null = لم يُتحقّق.
  final bool? backOnChannel;

  /// المتّصلون عليه قبل الفحص.
  final int? clientsBefore;

  /// ما غطّاه الفحص MHz (أدنى تردّدٍ وأعلاه): قياس الانشغال، وبلاه ما مرّ عليه فحص الشبكات — null حين لا هذا ولا ذاك.
  ({int low, int high})? get covered => usage.isNotEmpty
      ? (low: usage.first.freqMhz, high: usage.last.freqMhz)
      : (scanned.isEmpty ? null : (low: scanned.first, high: scanned.last));

  /// فحصٌ يحكم بالشبكات المرئيّة وحدها (يوبيكويتي): الراديو ترك قناته ومرّ على تردّدات جهازه، ولا نسبة انشغال.
  bool get byNetworks => kind == AirRadioKind.airOs;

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

  /// قائمة `scanparser` في airOS M ⇒ الشبكات، كلٌّ مرّةً واحدة بعنوانها (أقوى ما رُئيت به)، من الأقوى. العنصر بلا `mac`
  /// (عنصر الحال `scan_status`) يُهمَل، ومثله ما لا يُقرأ تردّده. `htcap` 2 = قناة 40 لا يُعرف اتّجاه امتدادها
  /// ([RadioBand.exact] false) — وغيره 20. القيم نصوصٌ أو أرقام: تُقرأ الاثنتان.
  static List<AirNetwork> networksFromSurvey(List<dynamic> items) {
    final by = <String, AirNetwork>{};
    for (final it in items) {
      if (it is! Map) continue;
      final mac = (it['mac'] ?? '').toString().trim().toUpperCase();
      if (mac.isEmpty) continue;
      final mhz = surveyMhz(it['frequency']);
      if (mhz == null) continue;
      final wide = '${it['htcap'] ?? ''}'.trim() == '2';
      final sig = _dbm('${it['signal_level'] ?? ''}');
      final prev = by[mac];
      if (prev != null && !(sig != null && (prev.signal == null || sig > prev.signal!))) {
        by[mac] = AirNetwork(
          bssid: mac,
          ssid: prev.ssid,
          channel: prev.channel,
          band: prev.band,
          signal: prev.signal,
          noise: prev.noise,
          snr: prev.snr,
          seen: prev.seen + 1,
        );
        continue;
      }
      final nf = _dbm('${it['noise_level'] ?? ''}');
      by[mac] = AirNetwork(
        bssid: mac,
        ssid: (it['essid'] ?? '').toString().trim(),
        channel: '$mhz',
        band: wide ? RadioBand.control(mhz, 40) : RadioBand.centered(mhz, 20),
        signal: sig,
        noise: nf,
        snr: sig != null && nf != null ? sig - nf : null,
        seen: (prev?.seen ?? 0) + 1,
      );
    }
    return by.values.toList()
      ..sort((a, b) {
        final c = (b.signal ?? -999).compareTo(a.signal ?? -999);
        return c != 0 ? c : a.bssid.compareTo(b.bssid);
      });
  }

  /// تردّد عنصر القائمة MHz: airOS يكتبه GHz («5.18» · «5.305» · «2.437») — ومن كتبه MHz يُقبل كما هو. null لما لا يُقرأ
  /// أو خارج 2–7 GHz.
  @visibleForTesting
  static int? surveyMhz(Object? raw) {
    final v = raw is num ? raw.toDouble() : double.tryParse('${raw ?? ''}'.trim());
    if (v == null || v <= 0) return null;
    final mhz = v < 100 ? (v * 1000).round() : v.round();
    return mhz < 2000 || mhz > 7200 ? null : mhz;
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
      final g = (a.usePct! / useGradePct).floor().compareTo((b.usePct! / useGradePct).floor());
      if (g != 0) return g;
      final e = (a.usedElsewhere ? 1 : 0).compareTo(b.usedElsewhere ? 1 : 0);
      if (e != 0) return e;
      final l = loud(a).compareTo(loud(b));
      if (l != 0) return l;
      final c = a.usePct!.compareTo(b.usePct!);
      if (c != 0) return c;
      final p = a.peakPct!.compareTo(b.peakPct!);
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

  // ─────────────────────────── الحكم بالشبكات المرئيّة (بلا قياس انشغال) ───────────────────────────

  /// شبكةٌ من هذه الإشارة فأقوى «قويّة»: قناةٌ عليها مثلها لا تُقترح بلا قياس انشغالٍ يبرّئها.
  static const strongDbm = -75;

  /// بُعدٌ عن أقرب شبكةٍ مرئيّة لا يزيد ما فوقه القناة أماناً (MHz).
  static const guardEnoughMhz = 20.0;

  /// هل مرّ فحص الشبكات على كلّ ما يتراكب مع [band]؟ تردّدات [scanned] المتتالية (بفارق 20 فما دون) مدىً واحد يسمع من
  /// أدناه −10 إلى أعلاه +10؛ والنطاق كلّه داخل مدىً واحد ⇒ نعم. فجوةٌ في قائمة الجهاز لم يُمرّ عليها ⇒ لا.
  bool sweeps(RadioBand band) {
    if (scanned.isEmpty) return false;
    var start = scanned.first;
    var prev = start;
    bool inside(int a, int b) => band.lowMhz >= a - 10.0 - 0.5 && band.highMhz <= b + 10.0 + 0.5;
    for (final f in scanned.skip(1)) {
      if (f - prev > 20) {
        if (inside(start, prev)) return true;
        start = f;
      }
      prev = f;
    }
    return inside(start, prev);
  }

  /// القنوات الخالية من الشبكات المرئيّة لراديو نطاقه [like] — لفحصٍ لا يقيس الانشغال ([byNetworks])، وإلّا فارغة.
  ///
  /// كلّ تردّدٍ في قائمة الجهاز قناةُ تحكّمٍ مرشّحة بعرضه نفسه (وموضع قناة التحكّم فيه)، إن مرّ الفحص على نطاقها كلّه
  /// ([sweeps]) ولم تتراكب مع [avoid] (أجهزة الوكيل القريبة). المتتالية الخالية **نافذةٌ** واحدة يُقترح منها موضعٌ واحد:
  /// الأبعد عن أقرب شبكةٍ مرئيّة وعن أجهزته القريبة (حتى [guardEnoughMhz])، ثمّ الأقرب لقناته. النافذة التي فيها قناته
  /// نفسها لا تُقترح (قناته خاليةٌ أصلاً — إزاحتها بضعة MHz ليست «قناةً أخرى»). ترتيب النوافذ: الفارغة من أجهزته على
  /// الأبراج الأخرى ([elsewhere])، ثمّ الأوسع هامشاً (بدرجاتٍ من 10 MHz)، ثمّ الأقرب لقناته. وإن بقي مكان: قنواتٌ كلّ ما
  /// عليها شبكاتٌ ضعيفة (دون [strongDbm]) ولا تتراكب مع قناته، من الأضعف. قناةٌ عليها شبكةٌ قويّة لا تُقترح: بلا قياس
  /// انشغالٍ لا يُعرف أصامتةٌ هي أم لا.
  ///
  /// ⚠️ «خالية» = لم يسمع الراديو بثَّ شبكةٍ عليها لحظة الفحص. ما لا يسمعه (عرض 5 و10، وغير الواي فاي) لا يظهر له.
  List<AirPick> clearest(
    RadioBand like, {
    List<RadioBand> avoid = const [],
    List<RadioBand> elsewhere = const [],
    int max = 3,
  }) {
    if (!byNetworks) return const [];
    bool same(RadioBand b) => b.family == like.family;
    final near = [for (final b in avoid) if (same(b)) b];
    final nets = [for (final n in networks) if (n.band != null && same(n.band!)) n];

    // بُعد المرشّح عن أقرب باثٍّ لا يتراكب معه (شبكةٌ مرئيّة أو جهازٌ قريب للوكيل) — null حين لا باثّ. قناته الحاليّة ليست
    // باثّاً هنا: تُخلى حين ينتقل.
    double? guardOf(RadioBand c) {
      double? g;
      void see(RadioBand e) {
        final d = math.max(e.lowMhz - c.highMhz, c.lowMhz - e.highMhz);
        if (d >= 0 && (g == null || d < g!)) g = d;
      }

      for (final b in near) {
        see(b);
      }
      for (final n in nets) {
        see(n.band!);
      }
      return g;
    }

    final free = <({int f, RadioBand band, double guard, double shift})>[];
    final weak = <({AirPick pick, double shift})>[];
    for (final f in scanned) {
      final cand = like.movedTo(like.lowMhz + (f - like.controlMhz));
      if (!sweeps(cand)) continue;
      if (near.any((b) => b.possibleOverlap(cand) > 0)) continue;
      final hit = over(cand);
      final shift = (cand.lowMhz - like.lowMhz).abs();
      if (hit.isEmpty) {
        free.add((f: f, band: cand, guard: math.min(guardOf(cand) ?? guardEnoughMhz, guardEnoughMhz), shift: shift));
        continue;
      }
      if (cand.possibleOverlap(like) > 0) continue; // عليها شبكات وتتراكب مع قناته: ليست «قناةً أخرى»
      // شبكةٌ بلا إشارةٍ مقروءة لا تُعدّ ضعيفة — مجهولها لا يبرّئ القناة
      if (hit.any((n) => n.signal == null || n.signal! >= strongDbm)) continue;
      weak.add((
        pick: AirPick(
          band: cand,
          neighbors: hit.length,
          strongest: hit.map((n) => n.signal!).reduce(math.max),
          usedElsewhere: elsewhere.any((b) => same(b) && b.possibleOverlap(cand) > 0),
        ),
        shift: shift,
      ));
    }

    // النوافذ: مرشّحون خالون متتالون في قائمة الجهاز
    final step = math.max(5, [for (var i = 1; i < scanned.length; i++) scanned[i] - scanned[i - 1]].fold<int>(20, math.min));
    final picks = <({AirPick pick, double guard, double shift})>[];
    for (var i = 0; i < free.length;) {
      var j = i;
      while (j + 1 < free.length && free[j + 1].f - free[j].f <= step) {
        j++;
      }
      final window = free.sublist(i, j + 1);
      i = j + 1;
      if (window.any((c) => c.shift == 0)) continue; // نافذة قناته نفسها
      var best = window.first;
      for (final c in window.skip(1)) {
        final g = (c.guard / 5).floor().compareTo((best.guard / 5).floor());
        if (g > 0 || (g == 0 && c.shift < best.shift)) best = c;
      }
      picks.add((
        pick: AirPick(
          band: best.band,
          usedElsewhere: elsewhere.any((b) => same(b) && b.possibleOverlap(best.band) > 0),
          window: (low: window.first.band.lowMhz, high: window.last.band.highMhz),
        ),
        guard: best.guard,
        shift: best.shift,
      ));
    }
    picks.sort((a, b) {
      final e = (a.pick.usedElsewhere ? 1 : 0).compareTo(b.pick.usedElsewhere ? 1 : 0);
      if (e != 0) return e;
      final g = (b.guard / 10).floor().compareTo((a.guard / 10).floor());
      return g != 0 ? g : a.shift.compareTo(b.shift);
    });
    weak.sort((a, b) {
      final g = (a.pick.strongest! / 3).floor().compareTo((b.pick.strongest! / 3).floor());
      if (g != 0) return g;
      final e = (a.pick.usedElsewhere ? 1 : 0).compareTo(b.pick.usedElsewhere ? 1 : 0);
      if (e != 0) return e;
      final n = a.pick.neighbors.compareTo(b.pick.neighbors);
      return n != 0 ? n : a.shift.compareTo(b.shift);
    });
    final out = <AirPick>[];
    for (final c in [for (final p in picks) p.pick, for (final w in weak) w.pick]) {
      if (out.length >= max) break;
      if (out.any((o) => o.band.possibleOverlap(c.band) > 0)) continue;
      out.add(c);
    }
    return out;
  }

  /// أهدأ القنوات بما يملكه هذا الفحص: قياس الانشغال ([quietest])، وبلاه الشبكات المرئيّة ([clearest]).
  List<AirPick> picksFor(
    RadioBand like, {
    List<RadioBand> avoid = const [],
    List<RadioBand> elsewhere = const [],
    int max = 3,
  }) =>
      byNetworks
          ? clearest(like, avoid: avoid, elsewhere: elsewhere, max: max)
          : quietest(like, avoid: avoid, elsewhere: elsewhere, max: max);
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
