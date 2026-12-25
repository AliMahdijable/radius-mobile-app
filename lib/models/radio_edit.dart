import 'package:flutter/foundation.dart';

import 'radio_band.dart';

/// «تعديل إعدادات الراديو» — المرحلة الثالثة من «تشابك التردّدات» (٢٥ ديسمبر؛ المالك: «تبدي بالمرحلة الثالثة وتتوسع اكثر شنو
/// متاحه لتعديل الاجهزه»): «انقل للقناة»، وتغيير التردّد والعرض والباور واسم الشبكة — لميكروتك (حزمة wireless) ويوبيكويتي
/// airOS 6.
///
/// القاعدة التي يقوم عليها كلّ شيء هنا: **لا تغيير بلا تراجعٍ مسلَّحٍ على الجهاز نفسه قبله**. الوكيل يعدّل جهازاً قد يصله عبر
/// الراديو نفسه (طرف وصلة)، فإن قطع التغيير الطريق لا أحد يصل الجهاز ليصلحه — يرجع وحده:
/// - ميكروتك: مهمّةٌ مجدولة (`/system scheduler`) تعيد القيم القديمة ثمّ تحذف نفسها، تُضاف وتُقرأ **قبل** التغيير.
/// - يوبيكويتي: «وضع التجربة» الذي في صفحة الجهاز نفسها (`/var/run/testmode` ثمّ `rc.softrestart test`): الجهاز يطبّق بلا
///   حفظ ويعود وحده بعد المهلة ما لم يُثبَّت.
/// ثمّ «ثبّت» (يُلغى التراجع ويُحفظ) أو «ارجع الآن».
///
/// هذا الملفّ حسابٌ صِرف (بلا اتّصال): ما المفاتيح التي تتغيّر، وبمَ تُستعاد، وما الذي يُرفض قبل أن يُرسل شيء.

/// نوع الجهاز من حيث طريقة الكتابة.
enum RadioEditKind { routerOs, airOs }

/// خطأٌ برسالةٍ عربيّة تُعرض كما هي.
class RadioEditException implements Exception {
  RadioEditException(this.message, {this.code});
  final String message;

  /// `auth` · `perm` (حساب قراءةٍ فقط) · `unsupported` · `refused` (الجهاز رفض القيمة) · `net` · null.
  final String? code;
  @override
  String toString() => message;
}

/// إعداد الراديو كما قُرئ من الجهاز، وما يلزم للحكم على تعديله. كلّ ما لم يُقرأ null — لا صفر.
@immutable
class RadioEditState {
  const RadioEditState({
    required this.kind,
    required this.iface,
    required this.isAp,
    required this.raw,
    this.freqMhz,
    this.widthMhz,
    this.blocksBelow,
    this.txPower,
    this.ssid = '',
    this.scanList = '',
    this.clients,
    this.running = true,
    this.protocol = '',
    this.liveBand,
    this.allowedFreqs = const [],
    this.widths = const [],
    this.txMin,
    this.txMax,
    this.firmware = '',
    this.pending,
  });

  final RadioEditKind kind;

  /// اسم الواجهة (wlan1 · ath0).
  final String iface;
  final bool isAp;

  /// القيم الخام بمفاتيح الجهاز نفسه (خصائص RouterOS، أو مفاتيح `system.cfg`) — منها تُبنى الاستعادة حرفاً.
  final Map<String, String> raw;

  /// قناة التحكّم المضبوطة (0/‏null = تلقائيّ أو لم تُقرأ).
  final int? freqMhz;

  /// العرض الكلّيّ المضبوط.
  final int? widthMhz;

  /// كم قطعة ٢٠ تحت قناة التحكّم (لعرض ≥ 40). null = الجهاز يختار (XX) أو لم يُقرأ.
  final int? blocksBelow;

  /// الباور المضبوط dBm. null = افتراضيّ الجهاز أو لم يُقرأ.
  final int? txPower;
  final String ssid;

  /// قائمة المسح (ميكروتك: نصّ `scan-list`؛ يوبيكويتي المحطّة: تردّداتٌ بفواصل، فارغة = مطفأة).
  final String scanList;

  /// المتّصلون على الراديو الآن (نقطة الوصول)؛ null = لم يُعرف.
  final int? clients;
  final bool running;

  /// 802.11 · nstreme · nv2 (ميكروتك)، وفارغٌ لغيره.
  final String protocol;

  /// ما يشغله الراديو فعلاً الآن (من حاله الحيّة) — للتحقّق بعد التغيير.
  final RadioBand? liveBand;

  /// التردّدات التي يقبلها الجهاز (فارغة = لم تُقرأ ⇒ الجهاز يحكم).
  final List<int> allowedFreqs;

  /// العروض التي يقبلها الجهاز (فارغة = لم تُقرأ).
  final List<int> widths;
  final int? txMin, txMax;
  final String firmware;

  /// تغييرٌ سابق مسلَّح التراجع ولم يُثبَّت بعد (وُجد على الجهاز عند القراءة).
  final RadioPending? pending;

  RadioBand? get band {
    final f = freqMhz ?? 0, w = widthMhz ?? 0;
    if (f <= 0 || w <= 0) return liveBand;
    return RadioBand.control(f, w, blocksBelow: w > 20 ? blocksBelow : 0);
  }
}

/// تراجعٌ مسلَّح على الجهاز: متى يرجع وحده، وبمَ يُلغى.
@immutable
class RadioPending {
  const RadioPending({required this.token, required this.deadline, this.undo = const {}});

  /// معرّف المهمّة المجدولة (ميكروتك `.id`)، أو «testmode» ليوبيكويتي.
  final String token;

  /// متى يرجع الجهاز وحده (بساعة الهاتف). null = مسلَّحٌ ولم يُعرف موعده.
  final DateTime? deadline;

  /// القيم التي يعيدها التراجع (للعرض وللرجوع اليدويّ).
  final Map<String, String> undo;

  Duration? remaining(DateTime now) => deadline == null ? null : (deadline!.isBefore(now) ? Duration.zero : deadline!.difference(now));
}

/// ما يطلبه الوكيل. null = «كما هو» — لا يُكتب ولا يدخل التراجع.
@immutable
class RadioTarget {
  const RadioTarget({this.freqMhz, this.widthMhz, this.blocksBelow, this.txPower, this.ssid, this.scanList});
  final int? freqMhz;
  final int? widthMhz;

  /// موضع قناة التحكّم داخل العرض (0 = الامتداد كلّه لأعلى). يلزم مع عرض ≥ 40 على نقطة الوصول.
  final int? blocksBelow;
  final int? txPower;
  final String? ssid;
  final String? scanList;

  bool get isEmpty => freqMhz == null && widthMhz == null && txPower == null && ssid == null && scanList == null;
}

/// بندٌ يُعرض للوكيل قبل التطبيق: «التردّد: 5385 ← 5700».
@immutable
class RadioPlanLine {
  const RadioPlanLine(this.what, this.from, this.to);
  final RadioField what;
  final String from, to;
}

enum RadioField { freq, width, txPower, ssid, scanList }

/// الخطّة: ما يُكتب ([set]) وبمَ يُستعاد ([undo]) — لكلّ مفتاحٍ يُكتب ما يعيده (والباور من «افتراضيّ الجهاز» يعيده وضعُه وحده).
@immutable
class RadioPlan {
  const RadioPlan({required this.kind, required this.iface, required this.set, required this.undo, required this.lines, this.after});
  final RadioEditKind kind;
  final String iface;
  final Map<String, String> set;
  final Map<String, String> undo;
  final List<RadioPlanLine> lines;

  /// النطاق المتوقَّع بعد التغيير (للتحقّق)؛ null حين لا يتغيّر التردّد ولا العرض أو لا يُعرف.
  final RadioBand? after;

  bool get isEmpty => set.isEmpty;
  bool has(RadioField f) => lines.any((l) => l.what == f);

  /// هل يقطع التغيير المتّصلين حتماً؟ (التردّد والعرض والاسم يفعلون؛ الباور قد؛ قائمة المسح لا على نقطة الوصول).
  bool get dropsClients => has(RadioField.freq) || has(RadioField.width) || has(RadioField.ssid);
}

/// حسابٌ صِرف: الهدف + الحال ⇒ الخطّة، أو [RadioEditException] بسببٍ يُعرض.
class RadioEditPlanner {
  RadioEditPlanner._();

  /// اسم الشبكة المقبول هنا: حروف ASCII المطبوعة (1–32). غيرها يدخل سكربت التراجع بترميزٍ لم يُجرَّب ⇒ يُرفض.
  static final _ssidOk = RegExp(r'^[\x20-\x7E]{1,32}$');

  static void _checkSsid(String now, String? want) {
    if (want == null) return;
    if (!_ssidOk.hasMatch(want)) {
      throw RadioEditException('اسم الشبكة يُقبل هنا بحروفٍ لاتينيّة وأرقامٍ ورموز (حتى 32) — غيّر الأسماء الأخرى من صفحة الجهاز', code: 'unsupported');
    }
    if (now.isNotEmpty && !_ssidOk.hasMatch(now)) {
      throw RadioEditException('اسم الشبكة الحاليّ فيه حروفٌ لا تُستعاد بأمانٍ من هنا — غيّره من صفحة الجهاز', code: 'unsupported');
    }
  }

  static void _checkFreq(RadioEditState s, int? f) {
    if (f == null) return;
    if (f < 2300 || f > 7200) throw RadioEditException('تردّدٌ غير معقول: $f', code: 'refused');
    if (s.allowedFreqs.isNotEmpty && !s.allowedFreqs.contains(f)) {
      throw RadioEditException('التردّد $f خارج ما يقبله هذا الجهاز (بلده ووضع تردّده)', code: 'refused');
    }
  }

  static void _checkPower(RadioEditState s, int? p) {
    if (p == null) return;
    final lo = s.txMin ?? -10, hi = s.txMax ?? 40;
    if (p < lo || p > hi) throw RadioEditException('الباور المقبول على هذا الجهاز من $lo إلى $hi dBm', code: 'refused');
  }

  // ─────────────────────────── ميكروتك ───────────────────────────

  /// نصّ `channel-width` لعرضٍ وموضع تحكّم: 20 ⇒ «20mhz» · 40/0 ⇒ «20/40mhz-Ce» · 40/1 ⇒ «20/40mhz-eC» · 80/2 ⇒ «20/40/80mhz-eeCe».
  @visibleForTesting
  static String? rosChannelWidth(int width, int blocksBelow) {
    switch (width) {
      case 5:
      case 10:
      case 20:
        return '${width}mhz';
      case 40:
      case 80:
        final n = width ~/ 20;
        if (blocksBelow < 0 || blocksBelow >= n) return null;
        final pattern = [for (var i = 0; i < n; i++) i == blocksBelow ? 'C' : 'e'].join();
        return '${width == 40 ? '20/40' : '20/40/80'}mhz-$pattern';
    }
    return null;
  }

  static bool _bandHas(String band, String letter) {
    // «5ghz-a/n/ac» · «5ghz-onlyn» · «2ghz-b/g/n» · «5ghz-onlyac» · «5ghz-n/ac»
    final tail = band.toLowerCase().split('-').skip(1).join('-');
    if (tail.startsWith('only')) return tail.substring(4) == letter || (letter == 'n' && tail.substring(4) == 'ac');
    return tail.split('/').contains(letter);
  }

  /// خطّة ميكروتك (حزمة wireless). خصائص [RadioEditState.raw]: frequency · channel-width · band · scan-list · tx-power-mode ·
  /// tx-power · ssid.
  static RadioPlan routerOs(RadioEditState s, RadioTarget t) {
    final raw = s.raw;
    final set = <String, String>{}, undo = <String, String>{};
    final lines = <RadioPlanLine>[];
    void put(String key, String value, {String? was}) {
      final old = was ?? (raw[key] ?? '');
      if (old == value) return;
      set[key] = value;
      undo[key] = old;
    }

    _checkSsid(s.ssid, t.ssid);
    _checkFreq(s, t.freqMhz);
    _checkPower(s, t.txPower);

    if (t.freqMhz != null && t.freqMhz != s.freqMhz) {
      // المحطّة تبحث عن نقطة وصولها في قائمة مسحها — `frequency` عندها لا يحكم شيئاً
      if (!s.isAp) throw RadioEditException('المحطّة تتبع تردّد نقطة الوصول — غيّره من جهاز البثّ (ووسّع قائمة مسح المحطّة إن لزم)', code: 'refused');
      final old = (raw['frequency'] ?? '').trim();
      if (int.tryParse(old) == null) {
        // «auto» وما شابه: القيمة القديمة ليست رقماً يُعاد كما هو بثقة
        throw RadioEditException('تردّد هذا الراديو مضبوطٌ «${old.isEmpty ? '—' : old}» لا رقماً — غيّره من صفحة الجهاز أوّلاً', code: 'unsupported');
      }
      put('frequency', '${t.freqMhz}');
      lines.add(RadioPlanLine(RadioField.freq, old, '${t.freqMhz}'));
    }

    if (t.widthMhz != null) {
      final w = t.widthMhz!;
      final below = w >= 40 ? t.blocksBelow : 0;
      if (below == null) throw RadioEditException('اختر جهة امتداد القناة (أعلى أو أسفل) لعرض $w', code: 'refused');
      final text = rosChannelWidth(w, below);
      if (text == null) throw RadioEditException('عرض القناة $w غير مدعومٍ هنا', code: 'unsupported');
      final band = raw['band'] ?? '';
      if (w == 40 && !_bandHas(band, 'n') && !_bandHas(band, 'ac')) {
        throw RadioEditException('العرض 40 يحتاج نمط n على الجهاز (band الحاليّ «$band»)', code: 'refused');
      }
      if (w == 80 && !_bandHas(band, 'ac')) {
        throw RadioEditException('العرض 80 يحتاج نمط ac على الجهاز (band الحاليّ «$band»)', code: 'refused');
      }
      final old = (raw['channel-width'] ?? '').trim();
      if (old.isEmpty) throw RadioEditException('لم يُقرأ عرض القناة الحاليّ — لا يُغيَّر ما لا يُستعاد', code: 'unsupported');
      if (old.toLowerCase() != text.toLowerCase()) {
        put('channel-width', text);
        lines.add(RadioPlanLine(RadioField.width, old, text));
      }
    }

    if (t.txPower != null && t.txPower != s.txPower) {
      final mode = (raw['tx-power-mode'] ?? 'default').trim();
      if (mode == 'manual-table') {
        throw RadioEditException('باور هذا الراديو مضبوطٌ بجدولٍ يدويّ على الجهاز — غيّره من هناك', code: 'unsupported');
      }
      // القديم يُستعاد بوضعه: «default» بلا قيمة، وغيره بقيمته
      if (mode == 'default' || mode.isEmpty) {
        set['tx-power-mode'] = 'all-rates-fixed';
        undo['tx-power-mode'] = 'default';
        set['tx-power'] = '${t.txPower}';
      } else {
        final oldP = (raw['tx-power'] ?? '').trim();
        if (int.tryParse(oldP) == null) throw RadioEditException('لم يُقرأ الباور الحاليّ — لا يُغيَّر ما لا يُستعاد', code: 'unsupported');
        put('tx-power', '${t.txPower}');
      }
      lines.add(RadioPlanLine(RadioField.txPower, s.txPower == null ? '' : '${s.txPower}', '${t.txPower}'));
    }

    if (t.ssid != null && t.ssid != s.ssid) {
      put('ssid', t.ssid!);
      lines.add(RadioPlanLine(RadioField.ssid, s.ssid, t.ssid!));
    }

    if (t.scanList != null && t.scanList!.trim() != s.scanList.trim()) {
      final v = t.scanList!.trim();
      // «default» أو مدى/قائمة أرقام: 5180-5825 · 5200,5300-5400 — لا اسم قناةٍ ولا نصّ آخر
      if (!RegExp(r'^(default|\d{4}(-\d{4})?(,\d{4}(-\d{4})?)*)$').hasMatch(v)) {
        throw RadioEditException('قائمة المسح تُكتب «default» أو أرقاماً ومدياتٍ بفواصل: 5180-5825', code: 'refused');
      }
      put('scan-list', v);
      lines.add(RadioPlanLine(RadioField.scanList, s.scanList, v));
    }

    return RadioPlan(kind: RadioEditKind.routerOs, iface: s.iface, set: set, undo: undo, lines: lines, after: _after(s, t));
  }

  // ─────────────────────────── يوبيكويتي airOS 6 ───────────────────────────

  static const airFreq = 'radio.1.freq';
  static const airChanbw = 'radio.1.chanbw';
  static const airIeee = 'radio.1.ieee_mode';
  static const airCwmMode = 'radio.1.cwm.mode';
  static const airCwmEnable = 'radio.1.cwm.enable';
  static const airForbias = 'radio.1.forbiasauto';
  static const airTxPower = 'radio.1.txpower';
  static const airSsid = 'wireless.1.ssid';
  static const airScanStatus = 'wireless.1.scan_list.status';
  static const airScanChannels = 'wireless.1.scan_list.channels';

  /// المفاتيح التي قد تُكتب — لا يُمسّ غيرها في `system.cfg`.
  static const airKeys = [
    airFreq, airChanbw, airIeee, airCwmMode, airCwmEnable, airForbias, airTxPower, airSsid, airScanStatus, airScanChannels, //
  ];

  /// نمط الراديو كما تحسبه صفحة الجهاز (`link.cgi`): الأساس (11naht · 11nght) + «20» لكلّ عرضٍ غير 40، و«40plus/40minus»
  /// لنقطة الوصول، و«40» للمحطّة.
  @visibleForTesting
  static String? airIeeeMode(String current, int width, int blocksBelow, {required bool isAp}) {
    final m = RegExp(r'^(11n[ag]ht)').firstMatch(current.trim());
    if (m == null) return null;
    final base = m.group(1)!;
    if (width != 40) return '${base}20';
    if (!isAp) return '${base}40';
    return '${base}40${blocksBelow == 0 ? 'plus' : 'minus'}';
  }

  /// خطّة airOS 6: مفاتيح `system.cfg` كما تكتبها صفحة الجهاز نفسها.
  static RadioPlan airOs(RadioEditState s, RadioTarget t) {
    final raw = s.raw;
    final set = <String, String>{}, undo = <String, String>{};
    final lines = <RadioPlanLine>[];
    void put(String key, String value) {
      if (!raw.containsKey(key)) {
        // مفتاحٌ ليس في إعداد الجهاز: لا يُضاف من عندنا (صيغته على هذا الإصدار لم تُرَ)
        throw RadioEditException('إعداد هذا الجهاز بلا المفتاح «$key» — غيّره من صفحة الجهاز', code: 'unsupported');
      }
      if (raw[key] == value) return;
      set[key] = value;
      undo[key] = raw[key]!;
    }

    _checkSsid(s.ssid, t.ssid);
    _checkFreq(s, t.freqMhz);
    _checkPower(s, t.txPower);

    if (t.freqMhz != null && t.freqMhz != s.freqMhz) {
      if (!s.isAp) throw RadioEditException('المحطّة تتبع تردّد نقطة الوصول — غيّره من جهاز البثّ', code: 'refused');
      final old = raw[airFreq] ?? '';
      put(airFreq, '${t.freqMhz}');
      lines.add(RadioPlanLine(RadioField.freq, old == '0' ? '' : old, '${t.freqMhz}'));
    }

    if (t.widthMhz != null) {
      final w = t.widthMhz!;
      if (s.widths.isNotEmpty && !s.widths.contains(w)) {
        throw RadioEditException('هذا الجهاز يقبل العروض: ${s.widths.join(' · ')}', code: 'refused');
      }
      final below = w == 40 && s.isAp ? t.blocksBelow : 0;
      if (below == null) throw RadioEditException('اختر جهة امتداد القناة (أعلى أو أسفل) لعرض 40', code: 'refused');
      final ieee = airIeeeMode(raw[airIeee] ?? '', w, below, isAp: s.isAp);
      if (ieee == null) {
        throw RadioEditException('نمط راديو هذا الجهاز «${raw[airIeee] ?? '—'}» — تغيير العرض من هنا لم يُجرَّب عليه', code: 'unsupported');
      }
      final oldW = raw[airChanbw] ?? '', oldIeee = raw[airIeee] ?? '';
      put(airChanbw, '$w');
      put(airIeee, ieee);
      put(airCwmMode, w == 40 ? (s.isAp ? '2' : '1') : '0');
      put(airCwmEnable, '0');
      put(airForbias, ieee.startsWith('11ng') ? '1' : '0');
      if (set.containsKey(airChanbw) || set.containsKey(airIeee)) {
        lines.add(RadioPlanLine(RadioField.width, '$oldW ($oldIeee)', '$w ($ieee)'));
      }
    }

    if (t.txPower != null && t.txPower != s.txPower) {
      final old = raw[airTxPower] ?? '';
      put(airTxPower, '${t.txPower}');
      lines.add(RadioPlanLine(RadioField.txPower, old, '${t.txPower}'));
    }

    if (t.ssid != null && t.ssid != s.ssid) {
      put(airSsid, t.ssid!);
      lines.add(RadioPlanLine(RadioField.ssid, s.ssid, t.ssid!));
    }

    if (t.scanList != null && t.scanList!.trim() != s.scanList.trim()) {
      if (s.isAp) throw RadioEditException('قائمة التردّدات للمحطّة — نقطة الوصول تبثّ على تردّدٍ واحد', code: 'refused');
      final v = t.scanList!.replaceAll(' ', '');
      if (v.isNotEmpty && !RegExp(r'^\d{4}(,\d{4})*$').hasMatch(v)) {
        throw RadioEditException('قائمة التردّدات أرقامٌ بفواصل: 5180,5200,5220 — أو فارغة لكلّ التردّدات', code: 'refused');
      }
      put(airScanStatus, v.isEmpty ? 'disabled' : 'enabled');
      put(airScanChannels, v);
      lines.add(RadioPlanLine(RadioField.scanList, s.scanList, v));
    }

    return RadioPlan(kind: RadioEditKind.airOs, iface: s.iface, set: set, undo: undo, lines: lines, after: _after(s, t));
  }

  static RadioPlan plan(RadioEditState s, RadioTarget t) => switch (s.kind) {
        RadioEditKind.routerOs => routerOs(s, t),
        RadioEditKind.airOs => airOs(s, t),
      };

  /// النطاق المتوقَّع بعد التغيير — حين يتغيّر التردّد أو العرض ويُعرف الاثنان.
  static RadioBand? _after(RadioEditState s, RadioTarget t) {
    if (t.freqMhz == null && t.widthMhz == null) return null;
    final f = t.freqMhz ?? s.freqMhz ?? 0;
    final w = t.widthMhz ?? s.widthMhz ?? 0;
    if (f <= 0 || w <= 0) return null;
    final below = t.widthMhz != null ? t.blocksBelow : s.blocksBelow;
    return RadioBand.control(f, w, blocksBelow: w > 20 ? below : 0);
  }

  /// ثواني «وضع التجربة» كما تحسبها صفحة airOS (`apply.cgi`): 180، + 600 حين DFS مفعّل والتردّد 5600–5650، وإلّا + 60 لقائمة
  /// مسحٍ مفعّلة فيها تردّدٌ بين 5250 و5725.
  static int airTestSeconds(Map<String, String> cfg, {int base = 180}) {
    if ((cfg['radio.1.dfs.status'] ?? 'disabled') != 'enabled') return base;
    final f = int.tryParse(cfg[airFreq] ?? '') ?? 0;
    if (f >= 5600 && f <= 5650) return base + 600;
    if ((cfg[airScanStatus] ?? 'disabled') == 'enabled') {
      final list = cfg[airScanChannels] ?? '';
      if (list.length > 3) {
        for (final tok in list.split(',')) {
          final x = int.tryParse(tok.trim()) ?? 0;
          if (x >= 5600 && x <= 5650) return base + 600;
          if (x >= 5250 && x <= 5725) return base + 60;
        }
      }
    }
    return base;
  }
}
