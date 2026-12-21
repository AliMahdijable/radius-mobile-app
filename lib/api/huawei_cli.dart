import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';

import '../core/i18n/tl.dart';
import '../core/net/device_net.dart';

/// قناةٌ نصّيّة مع سطر أوامر الجهاز — SSH في الإنتاج، ووهميّة في الاختبار.
abstract class HuaweiCliLink {
  Stream<List<int>> get output;
  void write(String text);
  Future<void> close();
}

class HuaweiCliException implements Exception {
  const HuaweiCliException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// SSH بقناة shell تفاعليّة (سطر أوامر SmartAX لا يقبل exec).
class _SshLink implements HuaweiCliLink {
  _SshLink(this._client, this._socket, this._session, this._out);

  final SSHClient _client;
  final SSHSocket _socket;
  final SSHSession _session;
  final StreamController<List<int>> _out;

  static Future<HuaweiCliLink> connect({
    required String host,
    required int port,
    required String user,
    required String pass,
    required Duration timeout,
  }) async {
    SSHSocket? socket;
    SSHClient? client;
    try {
      socket = await DeviceNet.ssh(host, port, timeout: timeout);
      // 🐛 (٢١ ديسمبر، حيّاً على MA5608T بنسخة 2013 — بلاغ المالك «الجلسة مغلقة» بكلّ أقسام التفاصيل): مكتبة SSH ترسل «نبضة بقاء»
      // (`keepalive@openssh.com`) كلّ 10 ثوانٍ افتراضاً، وخادم SSH القديم في البدالة يطرد الجلسة عند أوّل نبضة: «Configuration
      // console exit, please retry to log on» بعد 10 ثوانٍ من الدخول **بالضبط** (سجلّ البدالة: دخول 16:11:39 ⇒ خروج 16:11:49) —
      // فتُقرأ الأقسام الثلاثة الأولى ويسقط الباقي. جلساتنا قصيرة وكلّها أوامر وأجوبة: لا نبضة.
      client = SSHClient(socket, username: user, onPasswordRequest: () => pass, keepAliveInterval: null);
      final session =
          await client.shell(pty: const SSHPtyConfig(type: 'vt100', width: 200, height: 24)).timeout(timeout);
      // قناةٌ تحفظ ما يصل حتى يُستمع إليها (لا broadcast): ترحيب الجهاز يصل قبل أن تشترك الجلسة فلا يضيع.
      final out = StreamController<List<int>>();
      session.stdout.listen(out.add, onError: (_) {}, onDone: () => out.close());
      session.stderr.listen(out.add, onError: (_) {});
      return _SshLink(client, socket, session, out);
    } catch (e) {
      try {
        client?.close();
        socket?.close();
      } catch (_) {}
      final s = e.toString();
      if (s.contains('auth') || s.contains('Auth')) {
        throw HuaweiCliException('رُفض اسم المستخدم أو كلمة المرور على $host');
      }
      throw HuaweiCliException('تعذّر فتح SSH على $host:$port');
    }
  }

  @override
  Stream<List<int>> get output => _out.stream;

  @override
  void write(String text) => _session.stdin.add(Uint8List.fromList(utf8.encode(text)));

  @override
  Future<void> close() async {
    try {
      _session.close();
    } catch (_) {}
    try {
      _client.close();
    } catch (_) {}
    try {
      _socket.close();
    } catch (_) {}
  }
}

/// جلسة سطر أوامر أولت هواوي (SmartAX) — **قائمةٌ بيضاء من الأوامر**: لا يُرسَل غيرها ولو طلبه المستدعي.
///
/// مثبتٌ حيّاً ١٨ ديسمبر على MA5608T ‏R017: SSH ‏(DOPRA، مفتاح ssh-rsa)، بعد الدخول المؤشّر `MA5608T>`؛ ‏`enable` ⇒ `#`؛ ‏`undo smart`
/// يلغي أسئلة `{ <cr> }`؛ و**`scroll` بلا رقم** يلغي «---- More» (‏`scroll 512` أبقاها وكسرت السطور)؛ والخروج `quit` ثمّ سؤال
/// «(y/n)» يُجاب `y`. الأخطاء تبدأ «% » (أمرٌ مجهول/وسيطٌ خطأ) أو «Failure:».
class HuaweiCli {
  HuaweiCli._(this._link);

  final HuaweiCliLink _link;
  final StringBuffer _buf = StringBuffer();
  StreamSubscription<List<int>>? _sub;
  final _changed = StreamController<void>.broadcast();
  bool _closed = false;
  String _mode = '>';
  DateTime _lastData = DateTime.now();

  /// الاختبارات: قناةٌ وهميّة بدل SSH حقيقيّ.
  @visibleForTesting
  static Future<HuaweiCliLink> Function({
    required String host,
    required int port,
    required String user,
    required String pass,
    required Duration timeout,
  })? debugConnect;

  /// الاختبارات والتشخيص: كلّ ما يُكتب (`>`) وما يُقرأ (`<`) — لا يُفعَّل في الإنتاج.
  @visibleForTesting
  static void Function(String dir, String text)? debugTrace;

  static final _ansi = RegExp(r'\x1b\[[0-9;?]*[A-Za-z]');
  static final _prompt = RegExp(r'(?:^|\n)[^\S\n]*([A-Za-z0-9_.\-]+)(\([^)\n]*\))?([>#])[^\S\n]*$');
  static final _yesNo = RegExp(r'\(y/n\)[^\n]*$', caseSensitive: false);

  /// الأوامر المسموحة وحدها (حارسٌ ثانٍ — المستدعي يبنيها من أرقامٍ لا من نصٍّ حرّ).
  static final _allowed = <RegExp>[
    RegExp(r'^(enable|undo smart|scroll|config|quit|return)$'),
    RegExp(r'^interface gpon 0/\d{1,2}$'),
    RegExp(r'^ont (reset|activate|deactivate|re-register) \d{1,2} \d{1,3}$'),
    RegExp(r'^ont port attribute \d{1,2} \d{1,3} eth \d{1,2} operational-state (on|off)$'),
    RegExp(r'^undo mac-address mac [0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4} vlan \d{1,4}$'),
    // الاسم من سطر الأوامر بالإنجليزيّ وحده (يرفض الجهاز ما فوق ASCII بصفّارة) وبلا علامة تنصيص — العربيّ بالـSNMP.
    RegExp(r'^ont modify \d{1,2} \d{1,3} desc "[ !#-~]{1,64}"$'),
    // إدارة الـONT (١٨ ديسمبر، بكلمة المالك): تبديل SN، الإضافة وإعداد منافذها وخدمتها، والحذف (رقمٌ واحد — لا «all» أبداً).
    RegExp(r'^ont modify \d{1,2} \d{1,3} sn [0-9A-F]{16}$'),
    RegExp(r'^ont add \d{1,2} \d{1,3} sn-auth [0-9A-F]{16} omci ont-lineprofile-id \d{1,4} ont-srvprofile-id \d{1,4}'
        r'( desc "[ !#-~]{1,64}")?$'),
    RegExp(r'^ont port native-vlan \d{1,2} \d{1,3} eth \d{1,2} vlan \d{1,4} priority [0-7]$'),
    RegExp(r'^ont delete \d{1,2} \d{1,3}$'),
    RegExp(r'^service-port( \d{1,5})? vlan \d{1,4} gpon 0/\d{1,2}/\d{1,2} ont \d{1,3} gemport \d{1,4} multi-service '
        r'user-vlan \d{1,4} tag-transform translate( inbound traffic-table index \d{1,5} outbound traffic-table index \d{1,5})?$'),
    RegExp(r'^undo service-port \d{1,5}$'),
    // حفظ الإعداد في ذاكرة البدالة الدائمة (بلاه يعود ما تغيّر بعد إعادة تشغيلها) — ١٨ ديسمبر بطلب المالك.
    RegExp(r'^save$'),
    // «Ping من جهاز المشترك» (١٨ ديسمبر، حيّاً): أمرٌ تشغيليّ لا يغيّر إعداداً — بعنوان IPv4 وحده (لا ip-index ولا نصٌّ بعده).
    RegExp(r'^ont remote-ping \d{1,2} \d{1,3} ip-address '
        r'(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)(\.(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}$'),
    RegExp(r'^display [ -~]{1,120}$'),
  ];

  static bool allowed(String cmd) => _allowed.any((r) => r.hasMatch(cmd));

  static Future<HuaweiCli> open({
    required String host,
    int port = 22,
    required String user,
    required String pass,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final link = await (debugConnect ?? _SshLink.connect)(
        host: host, port: port, user: user, pass: pass, timeout: timeout);
    final cli = HuaweiCli._(link);
    cli._sub = link.output.listen((d) {
      final s = utf8.decode(d, allowMalformed: true);
      debugTrace?.call('<', s);
      cli._lastData = DateTime.now();
      cli._buf.write(s);
      if (!cli._changed.isClosed) cli._changed.add(null);
    }, onDone: () {
      cli._closed = true;
      if (!cli._changed.isClosed) cli._changed.add(null);
    });
    try {
      final first = await cli._awaitPrompt(timeout, allowQuestion: false);
      cli._mode = first;
      await cli._settle();
      final again = _prompt.firstMatch(clean(cli._buf.toString()).split('\n').last);
      if (again != null) cli._mode = again.group(3)!;
      if (cli._mode == '>') await cli.run('enable', timeout: timeout);
      await cli.run('undo smart', timeout: timeout);
      await cli.run('scroll', timeout: timeout);
      return cli;
    } catch (e) {
      await cli.close();
      rethrow;
    }
  }

  static String clean(String s) => s.replaceAll(_ansi, '').replaceAll('\r', '');

  /// ينتظر المؤشّر في آخر المخرجات (أو سؤال «(y/n)» حين يُسمح) ويُرجع نوعه: `>` · `#` · `?`.
  Future<String> _awaitPrompt(Duration timeout, {required bool allowQuestion, String? after}) async {
    final deadline = DateTime.now().add(timeout);
    while (true) {
      var text = clean(_buf.toString());
      // 🐛 (١٨ ديسمبر، حيّاً): بعد الدخول يطبع الأولت تحذير «default user password» **ومؤشّراً ثانياً متأخّراً** — فكان كلّ أمرٍ
      // يأخذ مؤشّر ما قبله، وسؤال «(y/n)» لإعادة التشغيل وصل وقت `quit` فأُجيب n. فالمؤشّر يُقبل بعد صدى الأمر نفسه وحده.
      if (after != null) {
        final end = echoEnd(text, after);
        text = end < 0 ? '' : text.substring(end);
      }
      final p = _prompt.firstMatch(text);
      if (p != null) return p.group(3)!;
      if (_yesNo.hasMatch(text)) {
        if (allowQuestion) return '?';
        throw HuaweiCliException('سؤالٌ غير متوقّع من الجهاز: ${text.trim().split('\n').last}');
      }
      if (_closed) throw const HuaweiCliException('أغلق الجهاز الجلسة');
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) throw const HuaweiCliException('لم يردّ الأولت في الوقت');
      try {
        await _changed.stream.first.timeout(left);
      } on TimeoutException {
        throw const HuaweiCliException('لم يردّ الأولت في الوقت');
      }
    }
  }

  /// يرسل [cmd] ويُرجع مخرجاته حتى المؤشّر. [confirm]: سؤال «(y/n)» يطابقه يُجاب `y`؛ وأيّ سؤالٍ غيره يُجاب `n` ويُرمى خطأ.
  Future<String> run(String cmd, {RegExp? confirm, Duration timeout = const Duration(seconds: 20)}) async {
    if (!allowed(cmd)) throw HuaweiCliException('أمرٌ غير مسموح: $cmd');
    if (_closed) throw const HuaweiCliException('الجلسة مغلقة');
    await _settle();
    _buf.clear();
    _write('$cmd\r');
    final out = StringBuffer();
    String? after = cmd;
    while (true) {
      final kind = await _awaitPrompt(timeout, allowQuestion: true, after: after);
      after = null;
      final text = clean(_buf.toString());
      if (kind != '?') {
        _mode = kind;
        out.write(text);
        break;
      }
      out.write(text);
      _buf.clear();
      if (confirm != null && confirm.hasMatch(text)) {
        _write('y\r');
      } else {
        _write('n\r');
        await _awaitPrompt(timeout, allowQuestion: false);
        throw HuaweiCliException('سؤالٌ غير متوقّع من الجهاز: ${text.trim().split('\n').last}');
      }
    }
    final body = _strip(out.toString(), cmd);
    final err = errorOf(body);
    if (err != null) throw HuaweiCliException(err);
    return body;
  }

  /// ينتظر نصّاً يصل **بعد** مؤشّر أمرٍ انتهى: رسائل الحفظ تأتي متأخّرةً وكلٌّ يتبعها مؤشّر. يُرجع كلّ ما وصل منذ الأمر.
  Future<String> waitFor(RegExp pattern, {required Duration timeout}) async {
    final deadline = DateTime.now().add(timeout);
    while (true) {
      final text = clean(_buf.toString());
      if (pattern.hasMatch(text)) return text;
      if (_closed) throw const HuaweiCliException('أغلق الجهاز الجلسة');
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) throw const HuaweiCliException('لم يردّ الأولت في الوقت');
      try {
        await _changed.stream.first.timeout(left);
      } on TimeoutException {
        throw const HuaweiCliException('لم يردّ الأولت في الوقت');
      }
    }
  }

  /// ينتظر هدوء الجهاز (لا بيانات ٢٥٠ms، وبحدٍّ ثانيتين) — ما يصل متأخّراً من الأمر السابق لا يُحسب للتالي.
  Future<void> _settle() async {
    final until = DateTime.now().add(const Duration(seconds: 2));
    while (DateTime.now().isBefore(until)) {
      final quiet = DateTime.now().difference(_lastData);
      if (quiet >= const Duration(milliseconds: 250)) return;
      await Future<void>.delayed(const Duration(milliseconds: 250) - quiet);
    }
  }

  void _write(String s) {
    debugTrace?.call('>', s);
    _link.write(s);
  }

  /// المخرجات بلا صدى الأمر ولا سطر المؤشّر الأخير.
  static String _strip(String text, String cmd) {
    final end = echoEnd(text, cmd);
    final lines = (end < 0 ? text : text.substring(end)).split('\n');
    if (lines.isNotEmpty && _prompt.hasMatch('\n${lines.last}')) lines.removeLast();
    return lines.join('\n').trim();
  }

  /// 🐛 (١٨ ديسمبر، حيّاً): الجهاز يلفّ **صدى** الأمر الطويل عند العمود ٨٠ (مع المؤشّر) — «ont-linepr ofile-id» — فبحثٌ حرفيّ عن
  /// الأمر لا يجده: الإضافة تمّت («success: 1») والتطبيق انتظر حتى المهلة وقال «لم يردّ». فالصدى يُطابَق حرفاً حرفاً مع أيّ فراغٍ
  /// أو قطعٍ بينها. يُرجع موضع ما بعد الصدى، أو ‎-1.
  @visibleForTesting
  static int echoEnd(String text, String cmd) {
    final chars = cmd.split('').where((c) => c.trim().isNotEmpty).map(RegExp.escape).toList();
    if (chars.isEmpty) return -1;
    final m = RegExp(chars.join(r'[\s\x08]*')).firstMatch(text);
    return m?.end ?? -1;
  }

  /// سطر الخطأ في المخرجات («% Unknown command» · «% Parameter error» · «Failure: …») أو `null`.
  ///
  /// ⚠️ سطر الخطأ قليل الإزاحة (مسافتان). سطرٌ ملتفّ من نصٍّ طويل (شرح إنذارٍ مزاحٌ ١٦ مسافة) قد يبدأ بـ«Error» — ليس خطأً.
  @visibleForTesting
  static String? errorOf(String body) {
    for (final l in body.split('\n')) {
      final t = l.trim();
      if (t.isEmpty || l.length - l.trimLeft().length > 4) continue;
      if (t.startsWith('% ') || t.startsWith('Failure') || t.startsWith('Error')) return t;
    }
    return null;
  }

  /// يُخرج من وضع الإعداد ويُنهي الجلسة (`quit` ثمّ `y`)، ثمّ يُغلق القناة.
  Future<void> close() async {
    try {
      if (!_closed) {
        _buf.clear();
        // من أيّ وضع: `return` يعيد إلى `#`، ثمّ `quit` يخرج (ويسأل «(y/n)»).
        if (_mode == '#') _link.write('return\r');
        await Future<void>.delayed(const Duration(milliseconds: 150));
        _buf.clear();
        _link.write('quit\r');
        try {
          final k = await _awaitPrompt(const Duration(seconds: 3), allowQuestion: true);
          if (k == '?') _link.write('y\r');
        } catch (_) {}
      }
    } catch (_) {
    } finally {
      await _sub?.cancel();
      await _changed.close();
      await _link.close();
    }
  }
}

/// أوامر الـONT على أولت هواوي — كلٌّ في جلسةٍ قصيرة: الإعداد ⇒ واجهة المنفذ ⇒ الأمر ⇒ خروج.
///
/// الصيغ كلّها ثبتت حيّاً على MA5608T R017 (١٨ ديسمبر) باستعلام «?» ثمّ مسح السطر بـ0x08 قبل «Enter» (لا تنفيذ): ‏`ont re-register P ID`
/// أمرٌ كامل، و`ont port attribute P ID eth N operational-state on|off`، و`undo mac-address mac H-H-H vlan V` (في الإعداد).
class HuaweiOntCommand {
  HuaweiOntCommand._();

  /// الاختبارات: تسجيل الطلب بدل جلسةٍ حقيقيّة.
  @visibleForTesting
  static Future<void> Function(String action, int slot, int port, int ontId)? debugRun;

  /// الاختبارات: ما بعد واجهة المنفذ أو الإعداد كما يُرسل (`ont port attribute …` · `undo mac-address …` · `ont modify …`).
  @visibleForTesting
  static Future<void> Function(String command)? debugCommand;

  static Future<void> reboot(HuaweiCliTarget t, {required int slot, required int port, required int ontId}) =>
      _run(t, 'reset', slot, port, ontId);

  static Future<void> deactivate(HuaweiCliTarget t, {required int slot, required int port, required int ontId}) =>
      _run(t, 'deactivate', slot, port, ontId);

  static Future<void> activate(HuaweiCliTarget t, {required int slot, required int port, required int ontId}) =>
      _run(t, 'activate', slot, port, ontId);

  /// يعيد تسجيل الـONT على المنفذ (انقطاعٌ قصير ثمّ يعود) — دون إعادة تشغيل جهاز المشترك.
  static Future<void> reRegister(HuaweiCliTarget t, {required int slot, required int port, required int ontId}) =>
      _run(t, 're-register', slot, port, ontId);

  static void _check(int slot, int port, int ontId) {
    if (slot < 0 || slot > 99 || port < 0 || port > 99 || ontId < 0 || ontId > 255) {
      throw const HuaweiCliException('رقم المنفذ أو الـONT غير صالح');
    }
  }

  static Future<void> _run(HuaweiCliTarget t, String action, int slot, int port, int ontId) async {
    _check(slot, port, ontId);
    final hook = debugRun;
    if (hook != null) return hook(action, slot, port, ontId);
    final cli = await HuaweiCli.open(host: t.host, port: t.port, user: t.user, pass: t.pass);
    try {
      await cli.run('config');
      await cli.run('interface gpon 0/$slot');
      await cli.run('ont $action $port $ontId', confirm: RegExp(action, caseSensitive: false));
      await cli.run('quit');
    } finally {
      await cli.close();
    }
  }

  /// أمرٌ واحد داخل واجهة المنفذ (`interface gpon 0/S`).
  static Future<void> _inInterface(HuaweiCliTarget t, int slot, String command, {RegExp? confirm}) async {
    final hook = debugCommand;
    if (hook != null) return hook(command);
    final cli = await HuaweiCli.open(host: t.host, port: t.port, user: t.user, pass: t.pass);
    try {
      await cli.run('config');
      await cli.run('interface gpon 0/$slot');
      await cli.run(command, confirm: confirm);
      await cli.run('quit');
    } finally {
      await cli.close();
    }
  }

  /// يطفئ منفذ LAN في جهاز المشترك أو يشغّله (`operational-state off|on`).
  static Future<void> lanPort(HuaweiCliTarget t,
      {required int slot, required int port, required int ontId, required int eth, required bool on}) async {
    _check(slot, port, ontId);
    if (eth < 1 || eth > 24) throw const HuaweiCliException('رقم منفذ الراوتر غير صالح');
    return _inInterface(t, slot, 'ont port attribute $port $ontId eth $eth operational-state ${on ? 'on' : 'off'}',
        confirm: RegExp(r'port|service|interrupt', caseSensitive: false));
  }

  /// ماكٌ بصيغة الجهاز `aabb-ccdd-eeff` من أيّ صيغةٍ شائعة، أو `null`.
  static String? normalizeMac(String mac) {
    final h = mac.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toLowerCase();
    if (h.length != 12) return null;
    return '${h.substring(0, 4)}-${h.substring(4, 8)}-${h.substring(8)}';
  }

  /// يمسح ماكاً من جدول البدالة (يُتعلَّم من جديد مع أوّل حركة) — لماكٍ عالقٍ بعد تبديل راوتر أو نقله.
  static Future<void> clearMac(HuaweiCliTarget t, {required String mac, required int vlan}) async {
    final m = normalizeMac(mac);
    if (m == null) throw const HuaweiCliException('ماكٌ غير صالح');
    if (vlan < 1 || vlan > 4093) throw const HuaweiCliException('VLAN غير صالح');
    final command = 'undo mac-address mac $m vlan $vlan';
    final hook = debugCommand;
    if (hook != null) return hook(command);
    final cli = await HuaweiCli.open(host: t.host, port: t.port, user: t.user, pass: t.pass);
    try {
      await cli.run('config');
      await cli.run(command, confirm: RegExp(r'mac', caseSensitive: false));
    } finally {
      await cli.close();
    }
  }

  /// الاسم من سطر الأوامر — للإنجليزيّ وحده (احتياطٌ حين لا كتابة SNMP في الجهاز؛ انظر [HuaweiOntRename]).
  static Future<void> renameCli(HuaweiCliTarget t,
      {required int slot, required int port, required int ontId, required String desc}) async {
    _check(slot, port, ontId);
    if (!RegExp(r'^[ !#-~]{1,64}$').hasMatch(desc)) {
      throw const HuaweiCliException('سطر أوامر البدالة يقبل الحروف الإنجليزيّة وحدها');
    }
    return _inInterface(t, slot, 'ont modify $port $ontId desc "$desc"');
  }
}

/// نتيجة «Ping من جهاز المشترك»: البدالة تطلب من جهاز المشترك أربع رسائل إلى [target] وتُبلغ بما وصل.
@immutable
class HuaweiPingResult {
  const HuaweiPingResult(
      {required this.target, this.sent, this.received, this.minMs, this.maxMs, this.avgMs, this.errorCode, this.noReply = false});

  final String target;
  final int? sent, received, minMs, maxMs, avgMs;

  /// «Error Code» حين لا يكون «-».
  final String? errorCode;

  /// البدالة قالت «The remote ping … failed»: لا ردّ من الهدف أبداً (حيّاً بعد ~١٤ ثانية).
  final bool noReply;

  /// لا رسالة وصلت.
  bool get none => noReply || (received ?? 0) == 0;

  /// وصل بعضها.
  bool get partial => !none && sent != null && received != null && received! < sent!;

  int? get lostPct {
    final s = sent, r = received;
    if (noReply) return 100;
    if (s == null || r == null || s <= 0) return null;
    return ((s - r) * 100 / s).round();
  }

  static final _block = RegExp(r'ONT remote-ping information', caseSensitive: false);
  static final _failed = RegExp(r'remote[ -]ping[^\n]*fail', caseSensitive: false);

  /// ما وصل بعد الأمر: كتلة «ONT remote-ping information» أو سطر «… failed» — وإلّا `null`.
  ///
  /// حيّاً (١٨ ديسمبر، MA5608T R017): ‏«Transmit packets : 4 · Receive packets : 4 · Min/Max/Average delay(ms) · Error Code : -».
  static HuaweiPingResult? parse(String text, String target) {
    final t = HuaweiCli.clean(text);
    final at = _block.firstMatch(t);
    if (at == null) return _failed.hasMatch(t) ? HuaweiPingResult(target: target, noReply: true) : null;
    final b = t.substring(at.end);
    int? n(String key) =>
        int.tryParse(RegExp('${RegExp.escape(key)}\\s*:\\s*(-?\\d+)', caseSensitive: false).firstMatch(b)?.group(1) ?? '');
    final sent = n('Transmit packets'), got = n('Receive packets');
    if (sent == null || got == null) return null;
    final code = RegExp(r'Error Code\s*:\s*(\S+)', caseSensitive: false).firstMatch(b)?.group(1);
    return HuaweiPingResult(
      target: target,
      sent: sent,
      received: got,
      minMs: got > 0 ? n('Min delay(ms)') : null,
      maxMs: got > 0 ? n('Max delay(ms)') : null,
      avgMs: got > 0 ? n('Average delay(ms)') : null,
      errorCode: code == null || code == '-' ? null : code,
    );
  }
}

/// «Ping من جهاز المشترك» (`ont remote-ping P ID ip-address X`) — أمرٌ تشغيليّ لا يغيّر إعداداً.
///
/// حيّاً (١٨ ديسمبر، MA5608T R017، مشترك 0/0/1 #3): المؤشّر يعود فوراً والنتيجة **بعده**: ‏8.8.8.8 ⇒ ٤ من ٤ (٤٠–٤٤ms) بعد ~٤ث؛
/// عنوانٌ لا يردّ (192.0.2.1) ⇒ «Failure: The remote ping on the port 0/0/1 ONT 3 failed» بعد ~١٤ث؛ جهازٌ غير متّصل ⇒ «Failure: The ONT
/// is not online» فوراً؛ رقمٌ غير موجود ⇒ «Failure: The ONT does not exist» فوراً.
class HuaweiOntPing {
  HuaweiOntPing._();

  /// الاختبارات: نتيجةٌ جاهزة بدل الجهاز.
  @visibleForTesting
  static Future<HuaweiPingResult> Function(int slot, int port, int ontId, String ip)? debugPing;

  /// العنوان بصيغته المعياريّة (`8.8.8.8`) أو `null`.
  static String? normalizeIp(String s) {
    final m = RegExp(r'^\s*(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\s*$').firstMatch(s);
    if (m == null) return null;
    final parts = [for (var i = 1; i <= 4; i++) int.parse(m.group(i)!)];
    if (parts.any((p) => p > 255)) return null;
    return parts.join('.');
  }

  /// سبب رفض العنوان بكلمة الوكيل، أو `null` إن صلح هدفاً.
  static String? targetProblem(String s) {
    final ip = normalizeIp(s);
    if (ip == null) return tl('اكتب عنوان IPv4 مثل 8.8.8.8');
    final first = int.parse(ip.split('.').first);
    if (first == 0 || first == 127 || first >= 224) return tl('هذا العنوان لا يصلح هدفاً');
    return null;
  }

  static final _done = RegExp(r'Error Code[^\n]*\n[^\S\n]*-{5,}|remote[ -]ping[^\n]*fail', caseSensitive: false);

  static Future<HuaweiPingResult> ping(HuaweiCliTarget t,
      {required int slot,
      required int port,
      required int ontId,
      required String ip,
      Duration wait = const Duration(seconds: 30)}) async {
    HuaweiOntCommand._check(slot, port, ontId);
    final problem = targetProblem(ip);
    if (problem != null) throw HuaweiCliException(problem);
    final target = normalizeIp(ip)!;
    final hook = debugPing;
    if (hook != null) return hook(slot, port, ontId, target);
    final cli = await HuaweiCli.open(host: t.host, port: t.port, user: t.user, pass: t.pass);
    try {
      await cli.run('config');
      await cli.run('interface gpon 0/$slot');
      try {
        await cli.run('ont remote-ping $port $ontId ip-address $target');
      } on HuaweiCliException catch (e) {
        final m = e.message.toLowerCase();
        if (m.contains('not online')) throw HuaweiCliException(tl('جهاز المشترك غير متّصل الآن'));
        if (m.contains('does not exist')) throw HuaweiCliException(tl('لا جهاز بهذا الرقم على المنفذ'));
        rethrow;
      }
      final text = await cli.waitFor(_done, timeout: wait);
      final r = HuaweiPingResult.parse(text, target);
      if (r == null) throw HuaweiCliException(tl('ردٌّ غير مفهوم من البدالة'));
      return r;
    } finally {
      await cli.close();
    }
  }
}

/// نتيجة الحفظ: الإعداد والبيانات، أو الإعداد وحده والبيانات تُكمل في البدالة (تكمل ولو أُغلقت الجلسة — ثبت حيّاً).
enum HuaweiSaveResult { saved, configSaved }

/// حفظ إعداد البدالة في ذاكرتها الدائمة (`save`) — بلاه يعود ما تغيّر (إضافة، حذف، تبديل، اسم، منفذ) بعد إعادة تشغيلها.
///
/// حيّاً (١٨ ديسمبر، MA5608T R017): `save` يُرجع المؤشّر فوراً ثمّ تأتي رسائله متأخّرة: «It will take several minutes to save
/// configuration file» ⇒ «Configuration file had been saved successfully» (~١٠ث) ⇒ «The data is being saved» ⇒ تكتمل البيانات في
/// الخلفيّة («System data has been saved completely, no need to save again» إن لم يتغيّر شيء). والحفظ التلقائيّ لأولت المالك مرّةً يوميّاً.
class HuaweiOltSave {
  HuaweiOltSave._();

  /// الاختبارات: نتيجةٌ جاهزة بدل الجهاز.
  @visibleForTesting
  static Future<HuaweiSaveResult> Function()? debugSave;

  static final _cfgDone = RegExp(r'configuration file (had|has) been saved|configuration[^\n]*saved (successfully|completely)',
      caseSensitive: false);
  static final _dataDone =
      RegExp(r'data[^\n]*(saved completely|saved successfully)|no need to save', caseSensitive: false);
  static final _failed = RegExp(r'^\s*(failure|error)[^\n]*$|save[^\n]*fail', caseSensitive: false, multiLine: true);

  static Future<HuaweiSaveResult> save(HuaweiCliTarget t,
      {Duration configTimeout = const Duration(minutes: 3), Duration dataTimeout = const Duration(minutes: 3)}) async {
    final hook = debugSave;
    if (hook != null) return hook();
    final cli = await HuaweiCli.open(host: t.host, port: t.port, user: t.user, pass: t.pass);
    try {
      await cli.run('save');
      final any = RegExp('${_cfgDone.pattern}|${_failed.pattern}', caseSensitive: false, multiLine: true);
      final text = await cli.waitFor(any, timeout: configTimeout);
      final fail = _failed.firstMatch(text);
      if (fail != null && !_cfgDone.hasMatch(text)) {
        throw HuaweiCliException('لم يُحفظ إعداد البدالة: ${fail.group(0)!.trim()}');
      }
      try {
        await cli.waitFor(_dataDone, timeout: dataTimeout);
        return HuaweiSaveResult.saved;
      } on HuaweiCliException {
        return HuaweiSaveResult.configSaved;
      }
    } finally {
      await cli.close();
    }
  }
}

/// أين وبأيّ حساب تُرسل الأوامر.
@immutable
class HuaweiCliTarget {
  const HuaweiCliTarget({required this.host, this.port = 22, required this.user, required this.pass});
  final String host;
  final int port;
  final String user;
  final String pass;

  /// من بيانات الجهاز المحفوظة (`cli_user` · `cli_pass` · `cli_port`) — `null` حين لا دخول أوامر.
  /// ٢٠ ديسمبر: بدّالةٌ مسجّلة ببروتوكول SSH (لا SNMP) يوزرها وباسوردها هما دخول سطر الأوامر نفسه — كانت أوامر الـONT لا تظهر
  /// لها (بدّالة المالك MA5608T) لأنّ خانتَي «دخول الأوامر» لا تظهران إلّا مع SNMP. منفذها منفذ البروتوكول ([sshPort]) وإلّا 22.
  static HuaweiCliTarget? fromCredentials(String host, Map<String, dynamic> creds, {String? protocol, int? sshPort}) {
    final u = (creds['cli_user'] ?? '').toString().trim();
    final p = (creds['cli_pass'] ?? '').toString();
    if (u.isNotEmpty && p.isNotEmpty) {
      final port = int.tryParse('${creds['cli_port'] ?? ''}') ?? 22;
      return HuaweiCliTarget(host: host, port: port, user: u, pass: p);
    }
    if ((protocol ?? '').toLowerCase() != 'ssh') return null;
    final su = (creds['user'] ?? '').toString().trim();
    final sp = (creds['pass'] ?? '').toString();
    if (su.isEmpty || sp.isEmpty) return null;
    final port = sshPort != null && sshPort > 0 && sshPort < 65536 ? sshPort : 22;
    return HuaweiCliTarget(host: host, port: port, user: su, pass: sp);
  }
}
