import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// النطاق الذي يشغله راديو في الجوّ — حافّتاه بالـMHz (٢٠ ديسمبر، «تشابك التردّدات»: المالك «أهمّ شي فحص التشباك الترددي
/// للسكاتر إذا أكثر من سكتر متشابكات بالترددات»).
///
/// ⚠️ «التردّد» الذي يكتبه الجهاز ليس مركز النطاق دائماً. في 802.11 (ميكروتك، airOS M) هو **قناة التحكّم** (٢٠ MHz)،
/// والعرض الأوسع يمتدّ منها لأعلى أو لأسفل: «5180 بعرض 40 لأعلى» يشغل 5170–5210، و«لأسفل» 5150–5190. ومن عامله مركزاً
/// حكم بتشابك قناتين متجاورتين نظيفتين وفاتته قناتان متراكبتان فعلاً. من يكتب المركز نفسه (airOS AC، ميموزا، 60 GHz)
/// يُبنى بـ[RadioBand.centered].
///
/// حين يُعرف العرض (٤٠ فأكثر) ولا يُعرف اتّجاه امتداده ⇒ [exact] false: [lowMhz]–[highMhz] أوسع ما يحتمله (الجهتان)،
/// و[coreLow]–[coreHigh] ما يشغله حتماً (قناة التحكّم). الحكم بالتشابك من الحتميّ، وما عداه «محتمل» — لا يُدّعى.
@immutable
class RadioBand {
  const RadioBand._(this.controlMhz, this.widthMhz, this.lowMhz, this.highMhz, this.exact);

  /// نطاقٌ يُعرف مركزه: [centerMhz] ± نصف العرض. [controlMhz] ما يُعرض رقماً للجهاز (المركز إن لم يُعطَ).
  factory RadioBand.centered(num centerMhz, int widthMhz, {int? controlMhz}) =>
      RadioBand._(controlMhz ?? centerMhz.round(), widthMhz, centerMhz - widthMhz / 2, centerMhz + widthMhz / 2, true);

  /// قناة تحكّم 802.11 بعرضٍ كلّيّ [widthMhz]، وتحتها [blocksBelow] قطعةً من ٢٠ MHz (0 = الامتداد كلّه لأعلى).
  /// العرض ٢٠ فما دون ⇒ القناة نفسها. [blocksBelow] null والعرض أوسع ⇒ الاتّجاه مجهول ([exact] false).
  factory RadioBand.control(int controlMhz, int widthMhz, {int? blocksBelow}) {
    if (widthMhz <= 20) return RadioBand.centered(controlMhz, widthMhz);
    if (blocksBelow == null || blocksBelow < 0 || blocksBelow * 20 >= widthMhz) {
      final reach = (widthMhz - 10).toDouble();
      return RadioBand._(controlMhz, widthMhz, controlMhz - reach, controlMhz + reach, false);
    }
    final low = controlMhz - 10.0 - 20 * blocksBelow;
    return RadioBand._(controlMhz, widthMhz, low, low + widthMhz, true);
  }

  /// التردّد كما يكتبه الجهاز (قناة التحكّم، أو المركز عند من يكتب المركز).
  final int controlMhz;

  /// العرض الكلّيّ MHz (5 · 10 · 20 · 40 · 80 · 160 · 2160).
  final int widthMhz;

  /// حافّتا النطاق. مع [exact] false: أوسع ما يحتمله (الامتداد لأيٍّ من الجهتين).
  final double lowMhz, highMhz;

  /// الحافّتان مؤكَّدتان (المركز معروف، أو اتّجاه الامتداد مقروء، أو العرض ٢٠ فما دون).
  final bool exact;

  /// ما يشغله حتماً: النطاق كلّه حين [exact]، وإلّا قناة التحكّم وحدها.
  double get coreLow => exact ? lowMhz : controlMhz - 10.0;
  double get coreHigh => exact ? highMhz : controlMhz + 10.0;

  /// كم MHz يتراكب النطاقان **حتماً** (≤ 0 = لا تراكب مؤكَّد).
  double certainOverlap(RadioBand o) => math.min(coreHigh, o.coreHigh) - math.max(coreLow, o.coreLow);

  /// كم MHz قد يتراكبان على أوسع الاحتمال (≤ 0 = لا تراكب بأيّ حال).
  double possibleOverlap(RadioBand o) => math.min(highMhz, o.highMhz) - math.max(lowMhz, o.lowMhz);

  /// الفراغ بين الحافّتين المؤكَّدتين MHz (سالبٌ حين يتراكبان).
  double gapTo(RadioBand o) => -certainOverlap(o);

  /// النطاق نفسه منقولاً ليبدأ من [newLow] — يحفظ موضع قناة التحكّم داخله (اقتراح القناة).
  RadioBand movedTo(double newLow) {
    final shift = newLow - lowMhz;
    return RadioBand._((controlMhz + shift).round(), widthMhz, newLow, newLow + (highMhz - lowMhz), exact);
  }

  /// 2.4 · 5 (4.9–7.2 GHz، ومنها 6) · 60 — لكلٍّ شريطه في الخريطة.
  RadioFamily get family {
    if (controlMhz < 3000) return RadioFamily.g24;
    if (controlMhz < 10000) return RadioFamily.g5;
    return RadioFamily.g60;
  }

  // ─────────────── القراءة من صيغ الأجهزة ───────────────

  /// عرض القناة الكلّيّ من نصّ إعداد RouterOS: «20mhz» ⇒ 20 · «20/40mhz-Ce» ⇒ 40 · «20/40/80mhz-eeCe» ⇒ 80 · «10mhz» ⇒ 10 ·
  /// «40mhz-turbo» ⇒ 40. null لما لا يُقرأ.
  ///
  /// 🐛 كان القارئ يحذف غير الأرقام فيصير «20/40mhz-Ce» = 2040 MHz: «عرض القناة 2040» على الشاشة، وكلّ سكترين بهذا
  /// العرض على برجٍ واحد «تردّد متداخل» مهما تباعدا.
  static int? mikrotikWidth(String? channelWidth) => _rosWidth(channelWidth)?.width;

  /// من إعداد RouterOS: `frequency` (قناة التحكّم) + `channel-width`.
  static RadioBand? fromMikrotikConfig(int frequency, String? channelWidth) {
    if (frequency <= 0) return null;
    final w = _rosWidth(channelWidth);
    if (w == null) return null;
    if (w.centered) return RadioBand.centered(frequency, w.width);
    return RadioBand.control(frequency, w.width, blocksBelow: w.blocksBelow);
  }

  /// من القناة الفعليّة كما يكتبها `monitor` (وعمود «band» بالـSNMP): «5180/20-Ce/an(27dBm)» · «5660/20/an» · «2437/20-eC/gn»
  /// · «5180/10/a». null لما ليس بهذا الشكل («5ghz-a/n» اسم نطاقٍ لا قناة).
  static RadioBand? fromMikrotikChannel(String? raw) {
    final m = RegExp(r'^\s*(\d{4,5})/(\d{1,3})(?:-([A-Za-z]+))?(?=[/(\s]|$)').firstMatch(raw ?? '');
    if (m == null) return null;
    final f = int.parse(m.group(1)!);
    final base = int.parse(m.group(2)!);
    if (f <= 0 || base <= 0) return null;
    final ext = m.group(3);
    if (ext == null) return RadioBand.centered(f, base);
    final p = _extPattern(ext);
    if (p == null) return RadioBand.centered(f, base); // «turbo» وما لا نعرفه: العرض المكتوب حول التردّد
    return RadioBand.control(f, base * p.blocks, blocksBelow: p.blocksBelow);
  }

  /// يوبيكويتي: `freq` (قناة التحكّم في M، وقد يساوي المركز) و`centerFreq` إن أعطاه الجهاز و`chanbw`.
  /// المركز المعقول (داخل نصف العرض من التردّد) يحسم الحافّتين؛ وبلاه العرض ٢٠ فما دون مؤكَّد، والأوسع اتّجاهه مجهول.
  static RadioBand? fromUbnt({required int freq, int centerFreq = 0, required int chanbw}) {
    if (freq <= 0 || chanbw <= 0) return null;
    if (centerFreq > 0 && (centerFreq - freq).abs() <= chanbw / 2) {
      return RadioBand.centered(centerFreq, chanbw, controlMhz: freq);
    }
    return RadioBand.control(freq, chanbw);
  }

  static ({int width, bool centered, int? blocksBelow})? _rosWidth(String? raw) {
    final m = RegExp(r'^\s*([\d/]+)\s*mhz(?:-([A-Za-z]+))?\s*$', caseSensitive: false).firstMatch(raw ?? '');
    if (m == null) return null;
    final nums = [for (final x in m.group(1)!.split('/')) int.tryParse(x) ?? 0];
    final max = nums.fold<int>(0, math.max);
    if (max <= 0) return null;
    final ext = m.group(2);
    if (ext == null) return (width: max, centered: true, blocksBelow: null);
    final p = _extPattern(ext);
    if (p != null) return (width: 20 * p.blocks, centered: false, blocksBelow: p.blocksBelow);
    // «XX»/«XXXX»: الجهاز يختار الاتّجاه ⇒ مجهول؛ «turbo»: العرض حول التردّد
    if (RegExp(r'^[Xx]+$').hasMatch(ext)) return (width: max, centered: false, blocksBelow: null);
    return (width: max, centered: true, blocksBelow: null);
  }

  /// «Ce» ⇒ قطعتان والتحكّم أولاهما · «eeCe» ⇒ أربع والتحكّم ثالثتها. null لغير هذا الشكل.
  static ({int blocks, int blocksBelow})? _extPattern(String ext) {
    if (!RegExp(r'^[Ce]+$').hasMatch(ext) || 'C'.allMatches(ext).length != 1) return null;
    return (blocks: ext.length, blocksBelow: ext.indexOf('C'));
  }

  @override
  bool operator ==(Object other) =>
      other is RadioBand &&
      other.controlMhz == controlMhz &&
      other.widthMhz == widthMhz &&
      other.lowMhz == lowMhz &&
      other.highMhz == highMhz &&
      other.exact == exact;

  @override
  int get hashCode => Object.hash(controlMhz, widthMhz, lowMhz, highMhz, exact);

  @override
  String toString() => '$controlMhz/$widthMhz [${_t(lowMhz)}–${_t(highMhz)}]${exact ? '' : '?'}';

  static String _t(double v) => v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);
}

enum RadioFamily { g24, g5, g60 }

/// راديو واحد على جهاز كما قُرئ: نطاقه ووضعه وما يدلّ على نظافة قناته. كلّ ما لم يُقرأ null — لا صفر.
@immutable
class RadioInfo {
  const RadioInfo({
    this.name = '',
    this.band,
    this.freqMhz,
    this.isAp,
    this.ssid,
    this.extraSsids = const [],
    this.noise,
    this.clients,
    this.ccq,
  });

  /// اسم الواجهة على الجهاز (wlan1 · ath0…) — فارغٌ حين للجهاز راديو واحد بلا اسمٍ مقروء.
  final String name;

  /// null = التردّد أو العرض لم يُقرأ.
  final RadioBand? band;

  /// التردّد وحده حين قُرئ ولم يُعرف العرض ([band] null) — يُعرض، ولا يدخل حساب التشابك.
  final int? freqMhz;

  /// التردّد كما يُعرض: من النطاق، وإلّا المقروء وحده.
  int? get shownFreq => band?.controlMhz ?? ((freqMhz ?? 0) > 0 ? freqMhz : null);

  /// نقطة وصول (true) · محطّة/طرف وصلة (false) · لم يُعرف (null).
  final bool? isAp;
  final String? ssid;

  /// شبكات واجهاته الافتراضيّة — تبثّ على الراديو نفسه، ومحطّةٌ على إحداها طرف وصلةٍ معه لا جارٌ يتشابك.
  final List<String> extraSsids;

  /// كلّ ما يبثّه (أو يتّصل به) هذا الراديو من شبكات — بلا الفارغ.
  Set<String> get ssids => {
        for (final s in [ssid, ...extraSsids])
          if ((s ?? '').trim().isNotEmpty) s!.trim(),
      };

  /// أرضيّة الضجيج dBm.
  final int? noise;

  /// المتّصلون على هذا الراديو (لنقطة الوصول) حين عُرف عددهم.
  final int? clients;

  /// معدّل CCQ ٪ (السكتر) أو CCQ الوصلة.
  final int? ccq;

  @override
  String toString() => 'RadioInfo($name ${band ?? '—'} ap=$isAp noise=$noise clients=$clients ccq=$ccq)';
}
