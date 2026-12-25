import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/radio_band.dart';
import '../models/radio_edit.dart';
import 'mikrotik_radio_edit.dart' show RadioLinkLost;
import 'sector_flow_session.dart' show UbntShell;
import 'ubnt_air_scan.dart' show UbntAirScan;
import 'ubnt_api.dart';

/// «تعديل إعدادات الراديو» على يوبيكويتي airOS 6 (سلسلة M: XM · XW · TI) عبر SSH — المرحلة الثالثة (٢٥ ديسمبر).
///
/// لا شيء هنا مخترَع: هي **طريقة صفحة الجهاز نفسها**، قُرئت ملفّاتها من PowerBeam M5 للمالك (XW v6.3.11، قراءةٌ فقط):
/// - `apply.cgi?testmode=on` («Test»): يكتب عدد الثواني في `/var/run/testmode` (‏180، ويزيد مع DFS — [RadioEditPlanner.airTestSeconds])
///   ثمّ `chmod 755` ثمّ بالخلفيّة `/usr/etc/rc.d/rc.softrestart test` — يطبّق `/tmp/system.cfg` **بلا حفظٍ في الفلاش**، والجهاز
///   يعدّ ويعود وحده لإعداده المحفوظ ما لم يُثبَّت.
/// - «Apply» بعد التجربة: `rm` القفل، `sort /tmp/running.cfg > /tmp/system.cfg`، ثمّ `cfgmtd -w -p /etc/` (الحفظ).
/// - «Discard»: استعادة `system.cfg` من الفلاش (`cfgmtd -r`) ثمّ `rc.softrestart test`.
/// والمفاتيح التي تُكتب هي ما تكتبه `link.cgi` لكلّ حقل ([RadioEditPlanner.airOs]).
///
/// ⛔ أوامر الكتابة أربعة قوالب وحدها ([editCommand] · [armCommand] · [cmdConfirm] · [cmdRevert]) + تنظيف ملفَّينا المؤقّتَين —
///    لا `iwconfig`/`iwpriv` ولا `reboot` ولا إعداد المصنع. الاختبار يثبّت أنّ ما يُرسل منها وحدها.
/// ⛔ airOS 5 وairOS 8 (AC) وUISP وairFiber تُرفض باسم إصدارها — صفحتها لم تُقرأ.
/// ✅ جُرّب حيّاً (٢٥ ديسمبر، بكلمة المالك، على PowerBeam M5 الفارغ · XW v6.3.11 — هذا الكود نفسه عبر وسيطٍ)، وما ثبت:
/// - القفل المكتوب عبر SSH **يشغّل عدّ الجهاز نفسه**: الجهاز يكتب فيه ما بقي كلّ ثانيتين (180 · 176 · 174…) وصلاحيّته تصير 644.
///   عدّه يبدأ بعد أن يطبّق — فالموعد يؤخذ من القفل ([_state]) لا من لحظة أرسلنا.
/// - ⚠️ **عند انتهاء العدّ يعيد الجهاز تشغيل نفسه** (uptime رجع صفراً، غاب 45 ثانية) ويحمّل إعداده المحفوظ — لا «رجوعٌ هادئ».
///   «ارجع الآن» ([cmdRevert]) يعيد الإعداد خلال ثوانٍ **بلا** إعادة تشغيل، فهو ما يُنصح به قبل انتهاء المهلة.
/// - التردّد واسم الشبكة يُطبَّقان خلال أربع ثوانٍ والجلسة باقية (fast restart)؛ العرض والباور يعيدان تشغيل خدمات الجهاز:
///   SSH يغيب نحو 30 ثانية ثمّ يعود والعدّ قائم ([reconnect]).
/// - «ثبّت» يحفظ في الفلاش خلال ~3 ثوانٍ ([saved]: `save_rc=1` والفلاش على القديم أثناء الحفظ، ثمّ البصمتان واحدة)، وبقي بعده.
/// - اسم شبكةٍ بـ`' " \ $ ; [ ] { } ( ) ? # & | %` بثّه الراديو حرفاً، وحُفظ، وبقي بعد إعادة تشغيل الجهاز.
/// - بعد كلّ التجارب عادت بصمة الإعداد المحفوظ لما كانت قبل أيّ تغيير. الردود الملتقَطة في radio_edit_ubnt_test.
class UbntRadioEdit {
  UbntRadioEdit._(this._ip, this._port, this._user, this._pass, this._shell);

  final String _ip;
  final int _port;
  final String _user;
  final String _pass;
  UbntShell? _shell;

  static const iface = 'ath0';
  static const cfgFile = '/tmp/system.cfg';
  static const lockFile = '/var/run/testmode';
  static const _bak = '/tmp/.ms_radio.bak';
  static const _new = '/tmp/.ms_radio.new';
  static const _chk = '/tmp/.ms_radio.chk';

  // ─────────────── القراءة (لا تغيّر شيئاً) ───────────────

  static const _cfgGrep = r"grep -E '^(radio\.1\.(freq|chanbw|ieee_mode|cwm\.mode|cwm\.enable|forbiasauto|txpower|mode|dfs\.status)|"
      r"radio\.countrycode|wireless\.1\.(ssid|scan_list\.status|scan_list\.channels))='";

  /// الحال كاملاً بأمرٍ واحد (مصافحةٌ واحدة، وأقسامٌ بعلامة `@@`).
  static const cmdRead = 'echo @@status; mca-status 2>/dev/null; '
      'echo @@sta; wstalist 2>/dev/null; '
      'echo @@cfg; $_cfgGrep $cfgFile 2>/dev/null; '
      r"echo @@board; grep -E '^\$radio1_(txpower_max|txpower_min|chanbw)=' /etc/board.inc 2>/dev/null; "
      'echo @@chan; cat /proc/sys/net/ath0/chanlist 2>/dev/null; '
      "echo @@same; sort $cfgFile | tr -d '\\r' | md5sum; sort /tmp/running.cfg | tr -d '\\r' | md5sum; "
      'echo @@tools; ls /usr/etc/rc.d/rc.softrestart /sbin/cfgmtd 2>&1; '
      'echo @@lock; cat $lockFile 2>/dev/null; echo; ls -l $lockFile 2>/dev/null; echo @@end';

  /// نبضة المتابعة أثناء نافذة التجربة: حال الراديو والمتّصلون والقفل.
  static const cmdProbe = 'echo @@status; mca-status 2>/dev/null; echo @@sta; wstalist 2>/dev/null; '
      'echo @@cfg; $_cfgGrep $cfgFile 2>/dev/null; '
      'echo @@lock; cat $lockFile 2>/dev/null; echo; ls -l $lockFile 2>/dev/null; echo @@end';

  /// هل انتهى حفظ الفلاش؟ (`bgnd -s` يعيد 0 حين لا حفظ جارياً — كما ينتظره `rc.stop` في الجهاز) وهل المحفوظ = المطبَّق؟
  static const cmdSaved = 'bgnd -s cfgmtd >/dev/null 2>&1; echo "save_rc=\$?"; '
      "/sbin/cfgmtd -r -f $_chk >/dev/null 2>&1; sort $_chk 2>/dev/null | tr -d '\\r' | md5sum; "
      "sort $cfgFile | tr -d '\\r' | md5sum; rm -f $_chk";

  // ─────────────── الكتابة (أربعة قوالب) ───────────────

  /// «ثبّت» — فرع `apply.cgi` حين يوجد القفل: يُلغى العدّ ويُحفظ المطبَّق. القفل غائب ⇒ `expired` (الجهاز عاد وحده).
  static const cmdConfirm = 'if [ -e $lockFile ]; then rm -f $lockFile; sort /tmp/running.cfg > $cfgFile; '
      '( bgnd -r cfgmtd -- /sbin/cfgmtd -w -f $cfgFile -p /etc/ >/dev/null 2>&1 & ); rm -f $_bak; echo confirmed; '
      'else echo expired; fi';

  /// «ارجع الآن» — طريقة `discard.cgi`: الإعداد المحفوظ من الفلاش (ونسختنا إن تعذّر — لا إعداد المصنع أبداً) ثمّ يُطبَّق بلا حفظ.
  /// (الملفّ يُحذف أوّلاً كما تفعل الصفحة: استعادةٌ فشلت لا تترك التعديل في مكانه ليُطبَّق من جديد بلا قفل.)
  static const cmdRevert = 'rm -f $lockFile $cfgFile; /sbin/cfgmtd -p /etc/ -r -f $cfgFile >/dev/null 2>&1; '
      '[ -s $cfgFile ] || cp $_bak $cfgFile; '
      'if [ -s $cfgFile ]; then ( ( sleep 1; /usr/etc/rc.d/rc.softrestart test ) >/dev/null 2>&1 & ); rm -f $_bak; echo reverted; '
      'else cp /tmp/running.cfg $cfgFile; echo nocfg; fi';

  /// التعديل لم يُطبَّق (فشل التسليح): يُعاد `system.cfg` كما كان ولا يبقى أثر.
  static const cmdUndoEdit = '[ -s $_bak ] && cp $_bak $cfgFile; rm -f $lockFile $_bak $_new; echo "rc=\$?"';

  static String _shq(String s) => "'${s.replaceAll("'", r"'\''")}'";

  static final _valueShape = <String, RegExp>{
    RadioEditPlanner.airFreq: RegExp(r'^\d{1,5}$'),
    RadioEditPlanner.airChanbw: RegExp(r'^\d{1,3}$'),
    RadioEditPlanner.airIeee: RegExp(r'^[a-z0-9]{1,20}$'),
    RadioEditPlanner.airCwmMode: RegExp(r'^[0-2]$'),
    RadioEditPlanner.airCwmEnable: RegExp(r'^[01]$'),
    RadioEditPlanner.airForbias: RegExp(r'^[01]$'),
    RadioEditPlanner.airTxPower: RegExp(r'^-?\d{1,2}$'),
    RadioEditPlanner.airSsid: RegExp(r'^[\x20-\x7E]{1,32}$'),
    RadioEditPlanner.airScanStatus: RegExp(r'^(enabled|disabled)$'),
    RadioEditPlanner.airScanChannels: RegExp(r'^(\d{4}(,\d{4})*)?$'),
  };

  /// يبدّل مفاتيح [set] في `system.cfg`: الأسطر الأخرى كما هي، ونسخةٌ من الأصل تُحفظ، ولا يُستبدل الملفّ إلّا إن تساوى عدد
  /// أسطره قبلُ وبعد (مفتاحٌ مكرّر أو قرصٌ ممتلئ ⇒ لا تغيير). null لمفتاحٍ أو قيمةٍ خارج المقبول.
  @visibleForTesting
  static String? editCommand(Map<String, String> set) {
    if (set.isEmpty) return null;
    for (final e in set.entries) {
      final shape = _valueShape[e.key];
      if (shape == null || !shape.hasMatch(e.value)) return null;
    }
    final keys = set.keys.map((k) => k.replaceAll('.', r'\.')).join('|');
    final lines = set.entries.map((e) => _shq('${e.key}=${e.value}')).join(' ');
    return "grep -v -E '^($keys)=' $cfgFile > $_new && printf '%s\\n' $lines >> $_new && "
        '[ "\$(grep -c . $_new)" = "\$(grep -c . $cfgFile)" ] && cp $cfgFile $_bak && mv $_new $cfgFile; echo "rc=\$?"';
  }

  /// «Test» — كما يفعل `apply.cgi?testmode=on` حرفاً: القفل بعدد الثواني وصلاحيّته 755 ثمّ التطبيق بالخلفيّة بعد ثانية.
  @visibleForTesting
  static String armCommand(int seconds) => "printf '%s' $seconds > $lockFile && chmod 755 $lockFile && "
      '( ( sleep 1; /usr/etc/rc.d/rc.softrestart test ) >/dev/null 2>&1 & ); echo "rc=\$?"';

  /// هل هذا النصّ ممّا يُكتب به على الجهاز؟ (للاختبار: كلّ أمرٍ مُرسَل إمّا قراءةٌ ثابتة أو أحد القوالب).
  @visibleForTesting
  static bool isWrite(String cmd) => !const [cmdRead, cmdProbe, cmdSaved].contains(cmd);

  // ─────────────── الجلسة ───────────────

  @visibleForTesting
  static Future<UbntShell?> Function({
    required String ip,
    required int port,
    required String user,
    required String pass,
    required void Function(bool reached) onFail,
  }) connect = _connect;

  @visibleForTesting
  static Future<void> Function(Duration d) pause = _sleep;

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @visibleForTesting
  static void resetForTest() {
    connect = _connect;
    pause = _sleep;
    clock = DateTime.now;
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

  /// يفتح جلسة SSH (أسماء الدخول الاحتياطيّة مرّةً عند الفتح وحده).
  static Future<UbntRadioEdit> open({required String ip, int port = 22, required Map<String, dynamic> creds}) async {
    final user = (creds['user'] ?? '').toString();
    final pass = (creds['pass'] ?? '').toString();
    if (user.isEmpty) throw RadioEditException('لم يتم إعداد بيانات الدخول للجهاز', code: 'auth');
    for (final u in UbntApi.userCandidates(user)) {
      var reached = true;
      final s = await connect(ip: ip, port: port, user: u, pass: pass, onFail: (r) => reached = r);
      if (s != null) return UbntRadioEdit._(ip, port, u, pass, s);
      if (!reached) {
        throw RadioEditException('تعذّر الوصول إلى الجهاز عبر SSH — تأكّد أنّ SSH مفعّل وأنّك على شبكته', code: 'net');
      }
    }
    throw RadioEditException('اسم المستخدم أو كلمة المرور خاطئة', code: 'auth');
  }

  void close() {
    _shell?.close();
    _shell = null;
  }

  /// يعيد فتح الجلسة بالاسم الذي نجح (بعد soft restart يُسقط SSH). false = لم يصل بعد.
  Future<bool> reconnect() async {
    _shell?.close();
    _shell = await connect(ip: _ip, port: _port, user: _user, pass: _pass, onFail: (_) {});
    return _shell != null;
  }

  Future<String?> _run(String cmd) async => _shell == null ? null : await _shell!.run(cmd);

  // ─────────────── التحليل ───────────────

  @visibleForTesting
  static Map<String, String> sections(String out) {
    final map = <String, String>{};
    String? cur;
    final buf = StringBuffer();
    for (final line in out.split(RegExp(r'\r?\n'))) {
      if (line.startsWith('@@')) {
        if (cur != null) map[cur] = buf.toString();
        cur = line.substring(2).trim();
        buf.clear();
      } else if (cur != null) {
        buf.writeln(line);
      }
    }
    if (cur != null && cur != 'end') map[cur] = buf.toString();
    return map;
  }

  static Map<String, String> _kv(String? text, {bool commas = false}) {
    final map = <String, String>{};
    for (final part in (text ?? '').split(commas ? RegExp(r'[,\r\n]+') : RegExp(r'\r?\n'))) {
      final eq = part.indexOf('=');
      if (eq <= 0) continue;
      final k = part.substring(0, eq).trim();
      if (k.isNotEmpty) map.putIfAbsent(k, () => part.substring(eq + 1).replaceAll('\r', ''));
    }
    return map;
  }

  static int? _stations(String? text) {
    try {
      final j = jsonDecode((text ?? '').trim());
      return j is List ? j.length : null;
    } catch (_) {
      return null;
    }
  }

  /// قسم القفل: أوّل سطرٍ الثواني (إن وُجد الملفّ)، ثمّ سطر `ls -l`. null = لا قفل.
  static ({int? seconds, bool applied})? _lock(String? text) {
    final t = (text ?? '');
    if (!t.contains(lockFile)) return null;
    final first = t.split(RegExp(r'\r?\n')).first.trim();
    // 755 قبل أن يعالجه التطبيق، 644 بعده (rc.softrestart يبدّلها)
    final applied = RegExp(r'^-rw-r--r--').hasMatch(t.split(RegExp(r'\r?\n')).firstWhere((l) => l.contains(lockFile), orElse: () => ''));
    return (seconds: int.tryParse(first), applied: applied);
  }

  RadioEditState _state(Map<String, String> sec, {required bool full, RadioPending? keep}) {
    final mca = _kv(sec['status'], commas: true);
    if (mca.isEmpty) throw RadioEditException('لم يردّ الجهاز بحال الراديو (mca-status)', code: 'unsupported');
    final fw = mca['firmwareVersion'] ?? '';
    if (!UbntAirScan.supportedFirmware(fw)) {
      throw RadioEditException('التعديل من هنا يعمل على airOS 6 (سلسلة M) — هذا الجهاز «${fw.isEmpty ? '—' : fw}»', code: 'unsupported');
    }
    final cfg = _kv(sec['cfg']);
    final isAp = (mca['wlanOpmode'] ?? '').toLowerCase().startsWith('ap');
    int n(String? v) => int.tryParse((v ?? '').trim()) ?? 0;
    final freq = n(cfg[RadioEditPlanner.airFreq]);
    final width = n(cfg[RadioEditPlanner.airChanbw]);
    final ieee = cfg[RadioEditPlanner.airIeee] ?? '';
    final below = width == 40 ? (ieee.endsWith('plus') ? 0 : (ieee.endsWith('minus') ? 1 : null)) : 0;
    final board = _kv((sec['board'] ?? '').replaceAll(r'$', '').replaceAll(';', '').replaceAll('"', ''));
    final lock = _lock(sec['lock']);
    final scanOn = (cfg[RadioEditPlanner.airScanStatus] ?? 'disabled') == 'enabled';
    final allowed = <int>{
      for (final t in (sec['chan'] ?? '').split(RegExp(r'\s+')))
        if ((int.tryParse(t) ?? 0) > 2000 && (int.tryParse(t) ?? 0) < 8000) int.parse(t),
    }.toList()
      ..sort();
    // القفل يحمل **ما بقي** من عدّ الجهاز نفسه (يُنقصه كلّ ثانيتين — قيس حيّاً ٢٥ ديسمبر: 180 ثمّ 176 ثمّ 174…): الموعد منه
    // أصدق من ساعتنا (عدّه يبدأ بعد أن يطبّق، لا لحظة أرسلنا)، ولقفلٍ لم نضعه في هذه الجلسة (تجربةٌ من صفحة الجهاز) هو كلّ ما نعرف.
    RadioPending? pending;
    if (lock != null) {
      final left = lock.seconds;
      pending = RadioPending(
        token: 'testmode',
        deadline: left != null && left >= 0 ? clock().add(Duration(seconds: left)) : keep?.deadline,
        undo: keep?.undo ?? const {},
      );
    }
    return RadioEditState(
      kind: RadioEditKind.airOs,
      iface: iface,
      isAp: isAp,
      raw: Map.unmodifiable(cfg),
      freqMhz: freq > 0 ? freq : null,
      widthMhz: width > 0 ? width : null,
      blocksBelow: below,
      txPower: int.tryParse((cfg[RadioEditPlanner.airTxPower] ?? '').trim()),
      ssid: cfg[RadioEditPlanner.airSsid] ?? '',
      scanList: scanOn ? (cfg[RadioEditPlanner.airScanChannels] ?? '') : '',
      clients: isAp ? _stations(sec['sta']) : null,
      running: n(mca['freq']) > 0,
      liveBand: RadioBand.fromUbnt(freq: n(mca['freq']), centerFreq: n(mca['centerFreq']), chanbw: n(mca['chanbw'])),
      allowedFreqs: full ? allowed : const [],
      widths: full ? [for (final w in (board['radio1_chanbw'] ?? '').split(',')) if ((int.tryParse(w.trim()) ?? 0) > 0) int.parse(w.trim())] : const [],
      txMin: int.tryParse((board['radio1_txpower_min'] ?? '').trim()),
      txMax: int.tryParse((board['radio1_txpower_max'] ?? '').trim()),
      firmware: fw,
      pending: pending,
    );
  }

  RadioPending? _armed;
  bool _dirty = false;
  bool _toolsOk = false;

  /// يقرأ إعداد الراديو وحاله. [full] للقراءة الأولى (حدود الجهاز وفحوص ما قبل الكتابة)؛ بلاه نبضة المتابعة.
  Future<RadioEditState> read({bool full = true}) async {
    final out = await _run(full ? cmdRead : cmdProbe);
    if (out == null) throw RadioEditException('انقطعت الجلسة مع الجهاز', code: 'net');
    final sec = sections(out);
    if (full) {
      final md5s = RegExp(r'\b[0-9a-f]{32}\b').allMatches(sec['same'] ?? '').map((m) => m.group(0)!).toList();
      _dirty = md5s.length != 2 || md5s[0] != md5s[1];
      final tools = sec['tools'] ?? '';
      _toolsOk = tools.contains('/usr/etc/rc.d/rc.softrestart') && tools.contains('/sbin/cfgmtd') && !tools.contains('No such file');
    }
    return _state(sec, full: full, keep: _armed);
  }

  /// يطبّق [plan] بوضع التجربة: الجهاز يرجع وحده عند [RadioPending.deadline] ما لم يُثبَّت. بعد التطبيق قد تسقط جلسة SSH
  /// (soft restart) — [reconnect] ثمّ [read].
  Future<RadioPending> apply(RadioPlan plan, {required RadioEditState now}) async {
    if (plan.kind != RadioEditKind.airOs || plan.isEmpty) throw RadioEditException('لا تغيير يُطبَّق');
    if (!_toolsOk) throw RadioEditException('لم يُعثر على أدوات التطبيق في هذا الإصدار — عدّل من صفحة الجهاز', code: 'unsupported');
    if (_dirty) {
      throw RadioEditException('على الجهاز تعديلاتٌ لم تُطبَّق أو لم تُحفظ من صفحته — طبّقها أو ألغها هناك أوّلاً', code: 'refused');
    }
    if (now.pending != null) throw RadioEditException('الجهاز في وضع تجربةٍ لتغييرٍ سابق — ثبّته أو أرجعه أوّلاً', code: 'refused');
    final edit = editCommand(plan.set);
    if (edit == null) throw RadioEditException('قيمةٌ في التعديل خارج ما يُكتب بأمان — عدّل من صفحة الجهاز', code: 'unsupported');
    final seconds = RadioEditPlanner.airTestSeconds({...now.raw, ...plan.set});

    final e = await _run(edit);
    if (e == null || !e.contains('rc=0')) {
      await _run(cmdUndoEdit);
      throw RadioEditException('لم يُكتب التعديل في إعداد الجهاز — لم يُغيَّر شيء', code: 'refused');
    }
    final pending = RadioPending(token: 'testmode', deadline: clock().add(Duration(seconds: seconds)), undo: Map.unmodifiable(plan.undo));
    final a = await _run(armCommand(seconds));
    if (a == null) {
      // الردّ ضاع: قد يكون القفل والتطبيق بدآ — التراجع (إن بدأ) على الجهاز، والمتابعة تحسم
      _armed = pending;
      throw RadioLinkLost(pending);
    }
    if (!a.contains('rc=0')) {
      await _run(cmdUndoEdit);
      throw RadioEditException('رفض الجهاز بدء وضع التجربة — لم يُغيَّر شيء', code: 'refused');
    }
    _armed = pending;
    return pending;
  }

  /// «ثبّت». يرمي بـ`expired` حين سبقته المهلة.
  Future<void> confirm(RadioPending p) async {
    final out = await _run(cmdConfirm);
    if (out == null) throw RadioEditException('انقطعت الجلسة قبل التثبيت — أعد المحاولة', code: 'net');
    if (out.contains('expired')) {
      _armed = null;
      throw RadioEditException('انتهت المهلة قبل التثبيت — رجع الجهاز لإعداده السابق', code: 'expired');
    }
    if (!out.contains('confirmed')) throw RadioEditException('لم يؤكّد الجهاز التثبيت — أعد «ثبّت»');
    _armed = null;
  }

  /// هل انتهى حفظ الفلاش والمحفوظ = المطبَّق؟ null = لم يُعرف بعد (الحفظ جارٍ أو الجلسة انقطعت).
  Future<bool?> saved() async {
    final out = await _run(cmdSaved);
    if (out == null || !out.contains('save_rc=0')) return null;
    final md5s = RegExp(r'\b[0-9a-f]{32}\b').allMatches(out).map((m) => m.group(0)!).toList();
    if (md5s.length != 2) return null;
    return md5s[0] == md5s[1];
  }

  /// «ارجع الآن».
  Future<void> revert(RadioPending p) async {
    final out = await _run(cmdRevert);
    if (out == null) throw RadioEditException('انقطعت الجلسة — الجهاز يرجع وحده عند انتهاء المهلة', code: 'net');
    if (!out.contains('reverted')) throw RadioEditException('تعذّر الرجوع الآن — الجهاز يرجع وحده عند انتهاء المهلة');
    _armed = null;
  }
}
