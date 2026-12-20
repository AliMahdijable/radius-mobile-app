import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/air_scan.dart';
import '../models/radio_band.dart';
import 'sector_flow_session.dart' show UbntShell;
import 'ubnt_api.dart';

/// «فحص الجوّ» على يوبيكويتي airOS M (سلسلة XM · XW · TI بإصدار 6) عبر SSH — الصيغ والسلوك كما التُقطا حيَّين من PowerBeam
/// M5 للمالك (XW v6.3.11، بثٌّ بلا طرفٍ متّصل، ٢١ ديسمبر؛ كلمته: «اي جرب على PowerBeam»). هو مسار صفحة «Site Survey» في
/// الجهاز نفسه (`survey.json.cgi` = `iwlist $iface scan | scanparser`):
///
/// 1. `iwlist ath0 scan | scanparser` يبدأ الفحص ويردّ فوراً (~1 ث) بما في ذاكرة الجهاز من فحصٍ سابق — **ليس النتيجة**.
/// 2. `iwlist ath0 scan last | scanparser` (لا يبدأ فحصاً) يُسأل كلّ ثانيتين: أوّل عنصرٍ `{"scan_status":"scanning"}`
///    والقائمة تكبر، حتى يصير `"stopped"` — عندها القائمة كاملة. قيس: 237 تردّداً (4920–6100) في 46–50 ثانية، و100 شبكة.
///    ويُسأل مرّةً **قبل** البدء: جهازٌ لا يردّ القائمة بصيغتها لا يُفحص أصلاً.
/// 3. أثناء الفحص يقول `mca-status` إنّ الراديو بعرض 20 ومركزه تردّده (`chanbw=20 centerFreq=5810`) — حالٌ عابرة: بعد
///    انتهائه بثانيتين عاد `chanbw=40 centerFreq=5820` وحده، وإعداد الجهاز (`system.cfg`) لم يتغيّر حرفاً. لذلك يُسأل
///    الحال بعد الفحص أكثر من مرّة قبل الحكم «لم يعد لقناته».
///
/// وهذا القارئ نفسه شُغِّل على الجهاز الحيّ (٢١ ديسمبر، عبر جسرٍ على الخادم يدخل بالاعتماد هناك): 51.8 ثانية، 74 شبكة،
/// والراديو عاد لقناته من أوّل سؤال.
///
/// **airOS لا يقيس نسبة انشغال التردّدات**: الحصيلة الشبكات المرئيّة وحدها ([AirScan.byNetworks])، ومنها تُقترح القنوات
/// الخالية ([AirScan.clearest]).
///
/// ⛔ خمسة أوامر وحدها ([commands])، كلّها قراءةٌ أو فحصٌ ينتهي وحده — لا `iwconfig`/`iwpriv`/`cfgmtd` ولا أيّ كتابة إعداد.
/// ⛔ ما لم يُجرَّب لا يُدّعى: airOS 5، وairOS 8 (AC)، وUISP (Wave · LTU)، وairFiber تُرفض برسالةٍ تسمّي إصدارها.
class UbntAirScan {
  UbntAirScan._();

  /// واجهة الراديو في airOS M.
  static const iface = 'ath0';

  static const cmdStatus = 'mca-status 2>/dev/null';
  static const cmdStations = 'wstalist 2>/dev/null';
  static const cmdChannels = 'cat /proc/sys/net/ath0/chanlist 2>/dev/null';
  static const cmdScan = 'iwlist ath0 scan 2>/dev/null | /bin/scanparser 2>/dev/null';
  static const cmdLast = 'iwlist ath0 scan last 2>/dev/null | /bin/scanparser 2>/dev/null';

  /// كلّ ما يُرسل للجهاز — الاختبار يثبّت أنّ القارئ لا يرسل غيرها.
  @visibleForTesting
  static const commands = [cmdStatus, cmdStations, cmdChannels, cmdScan, cmdLast];

  /// بين سؤالٍ وآخر عن نتيجة الفحص.
  static const pollEvery = Duration(seconds: 2);

  /// مدّة الفحص حين لم تُقرأ قائمة تردّدات الجهاز (القياس الحيّ على القائمة الكاملة).
  static const surveyDefault = Duration(seconds: 50);

  /// هامش فوق المدّة المقدَّرة قبل اعتبار الفحص عالقاً.
  static const _margin = Duration(seconds: 45);

  /// بعد الفحص: كم مرّةً يُسأل الجهاز «هل عدت لقناتك؟» وبين السؤالين. الحال العابرة زالت حيّاً خلال ثانيتين — ثماني
  /// أسئلةٍ (14 ثانية) هامشٌ واسع قبل أن يُقال للوكيل «لم يعد» (إنذارٌ لا يُطلق على حالٍ عابرة).
  static const verifyTries = 8;
  static const verifyEvery = Duration(seconds: 2);

  /// جلسة SSH (مصافحةٌ واحدة لعمر الفحص) — تُستبدل في الاختبار.
  @visibleForTesting
  static Future<UbntShell?> Function({
    required String ip,
    required int port,
    required String user,
    required String pass,
    required void Function(bool reached) onFail,
  }) connect = _connect;

  /// الانتظار بين الأسئلة — يُستبدل في الاختبار.
  @visibleForTesting
  static Future<void> Function(Duration d) pause = _sleep;

  @visibleForTesting
  static void resetForTest() {
    connect = _connect;
    pause = _sleep;
  }

  static Future<void> _sleep(Duration d) => Future<void>.delayed(d);

  static Future<UbntShell?> _connect({
    required String ip,
    required int port,
    required String user,
    required String pass,
    required void Function(bool reached) onFail,
  }) async {
    final s = await UbntTrafficSession.open(ip: ip, port: port, user: user, pass: pass, onFail: onFail);
    return s == null ? null : (run: s.runCommand, close: s.close);
  }

  // ─────────────────────────── تحليل المخرجات ───────────────────────────

  /// `mca-status`: أسطر `مفتاح=قيمة`، وأوّلها مضغوطٌ بفواصل (`deviceName=…,firmwareVersion=…,platform=…`). الأوّل يغلب.
  @visibleForTesting
  static Map<String, String> parseStatus(String? out) {
    final map = <String, String>{};
    for (final part in (out ?? '').split(RegExp(r'[,\r\n]+'))) {
      final eq = part.indexOf('=');
      if (eq <= 0) continue;
      final key = part.substring(0, eq).trim();
      if (key.isNotEmpty) map.putIfAbsent(key, () => part.substring(eq + 1).trim());
    }
    return map;
  }

  /// `wstalist` (قائمة JSON) ⇒ عدد المحطّات، أو null لمخرجٍ ليس قائمة.
  @visibleForTesting
  static int? stationCount(String? out) {
    try {
      final j = jsonDecode((out ?? '').trim());
      return j is List ? j.length : null;
    } catch (_) {
      return null;
    }
  }

  /// `/proc/sys/net/ath0/chanlist`: تردّداتٌ بالـMHz تفصلها مسافات ⇒ مرتّبةً بلا تكرار. ما ليس تردّداً معقولاً يُهمَل.
  @visibleForTesting
  static List<int> parseChannels(String? out) {
    final set = <int>{};
    for (final m in RegExp(r'(?<!\d)\d{4}(?!\d)').allMatches(out ?? '')) {
      final f = int.parse(m.group(0)!);
      if (f >= 2000 && f <= 7200) set.add(f);
    }
    return set.toList()..sort();
  }

  /// مخرج `scanparser` ⇒ القائمة، أو null لما ليس قائمة JSON (جهازٌ بلا scanparser، أو مخرجٌ مقطوع).
  @visibleForTesting
  static List<dynamic>? decodeSurvey(String? out) {
    final s = out ?? '';
    final a = s.indexOf('[');
    final b = s.lastIndexOf(']');
    if (a < 0 || b <= a) return null;
    try {
      final j = jsonDecode(s.substring(a, b + 1));
      return j is List ? j : null;
    } catch (_) {
      return null;
    }
  }

  /// حال الفحص من القائمة: «scanning» · «stopped» — null حين لا عنصر حال (ردّ أمر البدء نفسه).
  @visibleForTesting
  static String? statusOf(List<dynamic> items) {
    for (final e in items) {
      if (e is Map && e['scan_status'] != null) return '${e['scan_status']}'.trim().toLowerCase();
    }
    return null;
  }

  /// airOS 6 على سلسلة M وحدها: «XW.v6.3.11» · «XM.v6.1.7» · «XW.ar934x.v6.3.11.33396.230425.1742».
  static bool supportedFirmware(String? firmware) => RegExp(r'^(XM|XW|TI)\.(?:[A-Za-z0-9]+\.)?v6\.\d').hasMatch((firmware ?? '').trim());

  /// مدّة الفحص تقديراً من طول قائمة التردّدات: قيس 237 تردّداً في 46–50 ثانية (~0.2 ث للتردّد) — مقرَّبةً لخمس ثوانٍ
  /// (تقديرٌ يُقال «نحو»، لا رقمٌ دقيق)، بين 10 و150.
  @visibleForTesting
  static Duration surveyTime(int freqs) {
    if (freqs <= 0) return surveyDefault;
    final secs = freqs * 0.2 + 2;
    return Duration(seconds: ((secs / 5).ceil() * 5).clamp(10, 150));
  }

  static int _n(String? v) => int.tryParse((v ?? '').trim()) ?? 0;

  static bool _isAp(Map<String, String> mca) => (mca['wlanOpmode'] ?? '').toLowerCase().startsWith('ap');

  /// قناة الراديو من `mca-status`: `freq` قناة التحكّم، و`centerFreq` مركز العرض، و`chanbw` العرض.
  @visibleForTesting
  static RadioBand? bandOf(Map<String, String> mca) =>
      RadioBand.fromUbnt(freq: _n(mca['freq']), centerFreq: _n(mca['centerFreq']), chanbw: _n(mca['chanbw']));

  /// هل الراديو الآن على ما كان عليه قبل الفحص (التردّد والعرض والمركز، وما زال بثّاً)؟ null حين لا ما يُقارَن.
  @visibleForTesting
  static bool? backOn(Map<String, String> before, Map<String, String> now) {
    const keys = ['freq', 'chanbw', 'centerFreq'];
    if (now.isEmpty || keys.every((k) => (before[k] ?? '').isEmpty)) return null;
    for (final k in keys) {
      if ((before[k] ?? '').isNotEmpty && before[k] != now[k]) return false;
    }
    return _isAp(now);
  }

  // ─────────────────────────── الجلسة ───────────────────────────

  static ({String user, String pass}) _creds(Map<String, dynamic> creds) {
    final user = (creds['user'] ?? '').toString();
    final pass = (creds['pass'] ?? '').toString();
    if (user.isEmpty || pass.isEmpty) throw UbntException('لم يتم إعداد بيانات الدخول للجهاز');
    return (user: user, pass: pass);
  }

  /// يفتح الجلسة بالاسم المحفوظ ثمّ الاحتياطيّات (مرّةً عند الفتح، كقراءة اللوحة) — ويعيد الاسم الذي دخل به.
  static Future<({UbntShell shell, String user})> _open(String ip, int port, ({String user, String pass}) c) async {
    for (final u in UbntApi.userCandidates(c.user)) {
      var reached = true;
      final s = await connect(ip: ip, port: port, user: u, pass: c.pass, onFail: (r) => reached = r);
      if (s != null) return (shell: s, user: u);
      // المنفذ لم يُفتح أصلاً ⇒ اسمٌ آخر لن يغيّر شيئاً
      if (!reached) throw UbntException('تعذّر الوصول إلى الجهاز عبر SSH — تأكّد أنّ SSH مفعّل وأنّك على شبكة الجهاز');
    }
    throw UbntException('تعذّر الدخول إلى الجهاز عبر SSH — تأكّد من بيانات الدخول');
  }

  static void _close(UbntShell? s) {
    try {
      s?.close();
    } catch (_) {}
  }

  /// حال راديو الجهاز الآن — قراءةٌ فقط: `mca-status` ثمّ `wstalist` ثمّ قائمة تردّداته. جهازٌ ليس airOS 6 (M) يُرفض هنا
  /// قبل أيّ فحص.
  static Future<List<AirRadioState>> radios({
    required String ip,
    int port = 22,
    required Map<String, dynamic> creds,
  }) async {
    final o = await _open(ip, port, _creds(creds));
    try {
      final raw = await o.shell.run(cmdStatus);
      if (raw == null) throw UbntException('تعذّرت قراءة حال الراديو — أعد المحاولة');
      final mca = parseStatus(raw);
      final fw = mca['firmwareVersion'] ?? '';
      if (!supportedFirmware(fw)) {
        throw UbntException(fw.isEmpty
            ? 'فحص الجوّ مجرَّب على airOS 6 (سلسلة M) وحده — هذا الجهاز لم يُعرّف إصداره'
            : 'فحص الجوّ مجرَّب على airOS 6 (سلسلة M) وحده — هذا الجهاز على $fw');
      }
      final isAp = _isAp(mca);
      final stations = stationCount(await o.shell.run(cmdStations)) ?? int.tryParse((mca['wlanConnections'] ?? '').trim());
      final freqs = parseChannels(await o.shell.run(cmdChannels));
      return [
        AirRadioState(
          name: iface,
          isAp: isAp,
          band: bandOf(mca),
          clients: isAp ? stations : null,
          scanList: freqs.isEmpty ? '' : '${freqs.first}-${freqs.last}',
          kind: AirRadioKind.airOs,
          freqs: freqs,
          surveyFor: surveyTime(freqs.length),
        ),
      ];
    } finally {
      _close(o.shell);
    }
  }

  /// يفحص الجوّ حول راديو الجهاز: يبدأ الفحص، ويسأل عن نتيجته حتى ينتهي، ثمّ يتأكّد أنّه عاد لقناته. الراديو يترك قناته
  /// مدّة الفحص كلّها (المتّصلون عليه ينقطعون ثمّ يعودون). [onStep] للتقدّم: الخطوة ومدّتها المقدَّرة.
  ///
  /// الجلسة قد تسقط أثناء الفحص (وصولٌ للجهاز عبر وصلته نفسها): الفحص يجري على الجهاز ولا يحتاجنا — تُفتح جلسةٌ جديدة
  /// ويُكمَل السؤال. وأمر البدء **لا يُعاد أبداً**: إن لم يُعرف أوصل أم لا، لا تُقبل نتيجةٌ إلّا إذا رُئي الفحص جارياً
  /// (وإلّا فهي ذاكرة فحصٍ قديم).
  static Future<AirScan> run({
    required String ip,
    int port = 22,
    required Map<String, dynamic> creds,
    required AirRadioState radio,
    void Function(AirScanStep step, Duration lasts)? onStep,
  }) async {
    final c = _creds(creds);
    final started = DateTime.now();
    final o = await _open(ip, port, c);
    UbntShell? shell = o.shell;

    Future<String?> ask(String cmd) async {
      shell ??= await connect(ip: ip, port: port, user: o.user, pass: c.pass, onFail: (_) {});
      final s = shell;
      if (s == null) return null;
      final out = await s.run(cmd);
      if (out == null) {
        _close(s);
        shell = null;
      }
      return out;
    }

    try {
      // حال الراديو لحظة البدء — المرجع الذي يُقارَن به بعد الفحص
      final before = parseStatus(await ask(cmdStatus));
      if (before.isEmpty) throw UbntException('تعذّرت قراءة حال الراديو — أعد المحاولة');
      if (!_isAp(before)) throw UbntException('هذا الراديو ليس بثّاً الآن — فحص الجوّ من راديو البثّ وحده');

      // قبل ترك القناة: هل يعطي الجهاز القائمة بصيغتها؟ (`scan last` لا يبدأ فحصاً.) جهازٌ بلا scanparser يُرفض هنا —
      // وإلّا لترك راديوه قناته دقيقةً بلا نتيجةٍ تُقرأ.
      final ready = decodeSurvey(await ask(cmdLast));
      if (ready == null) throw UbntException('هذا الجهاز لا يعطي نتيجة الفحص بالصيغة المعروفة — لم يُفحص');

      final lasts = radio.surveyFor ?? surveyDefault;
      onStep?.call(AirScanStep.networks, lasts);
      // فحصٌ جارٍ أصلاً (من صفحة الجهاز نفسها) لا يُبدأ فوقه آخر: يُنتظر هو. وإلّا يُبدأ — وردُّ البدء بصيغته يعني أنّ
      // الفحص فحصنا؛ ردٌّ لم يصل ⇒ لا تُقبل «انتهى» إلّا بعد أن يُرى «جارٍ».
      var ours = statusOf(ready) == 'scanning';
      if (!ours) ours = decodeSurvey(await ask(cmdScan)) != null;
      final limit = lasts + _margin;
      final polls = (limit.inMilliseconds / pollEvery.inMilliseconds).ceil();
      List<dynamic>? done;
      var answered = false;
      for (var i = 0; i < polls && done == null; i++) {
        await pause(pollEvery);
        final list = decodeSurvey(await ask(cmdLast));
        if (list == null) continue;
        answered = true;
        final status = statusOf(list);
        if (status == 'scanning') ours = true;
        if (status == 'stopped' && ours) done = list;
        if (status == 'stopped' && !ours) break;
      }
      if (done == null) {
        throw UbntException(!answered
            ? 'انقطع الاتّصال بالجهاز أثناء الفحص ولم يعد — انتظر دقيقةً ثمّ افتحه وتحقّق من قناته'
            : (ours
                ? 'الجهاز لم يُنهِ الفحص في مدّته — افتحه وتحقّق من قناته'
                : 'لم يتأكّد أنّ الفحص بدأ — أعد المحاولة'));
      }

      // هل عاد لقناته وعرضه؟ الحال العابرة (عرض 20) تزول خلال ثوانٍ ⇒ أكثر من سؤال قبل الحكم
      onStep?.call(AirScanStep.verify, verifyEvery * (verifyTries - 1));
      bool? back;
      for (var i = 0; i < verifyTries && back != true; i++) {
        if (i > 0) await pause(verifyEvery);
        back = backOn(before, parseStatus(await ask(cmdStatus))) ?? back;
      }

      return AirScan(
        at: DateTime.now(),
        iface: radio.name,
        own: bandOf(before) ?? radio.band,
        kind: AirRadioKind.airOs,
        networks: AirScan.networksFromSurvey(done),
        scanned: radio.freqs,
        scanList: radio.scanList,
        took: DateTime.now().difference(started),
        backOnChannel: back,
        clientsBefore: radio.clients,
      );
    } finally {
      _close(shell);
    }
  }
}
