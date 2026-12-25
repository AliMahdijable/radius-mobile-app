import 'dart:convert';

import 'package:crypto/crypto.dart' show md5;
import 'package:rad_mysvcs/api/sector_flow_session.dart' show UbntShell;
import 'package:rad_mysvcs/api/ubnt_radio_edit.dart';

/// جهاز airOS 6 وهميّ **بإعدادٍ يتغيّر** — ثلاث نسخ الإعداد كما في الجهاز الحقيقيّ (`/tmp/system.cfg` المطلوب، `/tmp/running.cfg`
/// المطبَّق، والفلاش المحفوظ) وقفل وضع التجربة. يفهم **قوالب أوامر الكتابة بحروفها** (كما قُرئت طريقتها من PowerBeam M5 للمالك):
/// أيّ أمرٍ لا يطابق قالباً معروفاً يرمي — فالاختبار يفشل بصوتٍ عالٍ إن أُرسل للجهاز ما لم يُتَّفق عليه.
class FakeAirCfg {
  FakeAirCfg({Map<String, String>? radio}) {
    final base = <String, String>{
      'aaa.status': 'disabled',
      'bridge.1.devname': 'br0',
      'netmode': 'bridge',
      'radio.1.ack.auto': 'enabled',
      'radio.1.chanbw': '40',
      'radio.1.cwm.enable': '0',
      'radio.1.cwm.mode': '2',
      'radio.1.dfs.status': 'enabled',
      'radio.1.forbiasauto': '0',
      'radio.1.freq': '5810',
      'radio.1.ieee_mode': '11naht40plus',
      'radio.1.mode': 'master',
      'radio.1.txpower': '26',
      'radio.countrycode': '511',
      'users.1.name': 'ubnt',
      'wireless.1.scan_list.channels': '',
      'wireless.1.scan_list.status': 'disabled',
      'wireless.1.ssid': 'PB5',
      ...?radio,
    };
    cfg = [for (final e in base.entries) '${e.key}=${e.value}']..sort();
    running = List.of(cfg);
    flash = List.of(cfg);
  }

  String fw = 'XW.ar934x.v6.3.11.33396.230425.1644';
  bool get ap => _of(running, 'radio.1.mode') != 'managed';
  late List<String> cfg, running, flash;
  int? lock;
  String lockMode = '755';
  int stations = 0;
  List<String>? bak;
  bool hasTools = true;

  /// الجلسة تسقط بعد التطبيق (soft restart كامل يوقف sshd) حتى اتّصالٍ جديد.
  bool dropAfterArm = false;
  bool editFails = false;
  bool armFails = false;

  /// ردّ أمر التسليح يضيع (الجلسة سقطت قبل وصوله) — والأمر نُفِّذ.
  bool armReplyLost = false;
  bool flashRestoreFails = false;
  bool saving = false;
  bool unreachable = false;
  String goodUser = 'ubnt';
  final sent = <String>[];
  int connects = 0;
  bool _dead = false;

  static String? _of(List<String> lines, String key) {
    for (final l in lines) {
      if (l.startsWith('$key=')) return l.substring(key.length + 1);
    }
    return null;
  }

  String? value(String key) => _of(cfg, key);
  String? applied(String key) => _of(running, key);
  String? saved(String key) => _of(flash, key);

  static String _md5(List<String> lines) => md5.convert(utf8.encode((List.of(lines)..sort()).join('\n'))).toString();

  /// يوصَّل بـ[UbntRadioEdit.connect].
  Future<UbntShell?> connect({
    required String ip,
    required int port,
    required String user,
    required String pass,
    required void Function(bool reached) onFail,
  }) async {
    connects++;
    if (unreachable) {
      onFail(false);
      return null;
    }
    if (user != goodUser) {
      onFail(true);
      return null;
    }
    _dead = false;
    return (run: _run, close: () {});
  }

  /// عدّ الجهاز انتهى بلا تثبيت: **يعيد تشغيل نفسه** ويحمّل إعداده المحفوظ — كما فعل PowerBeam M5 للمالك حيّاً (٢٥ ديسمبر:
  /// uptime رجع صفراً وغاب ٤٥ ثانية): الجلسة تسقط و`/tmp` يُمسح (نسختنا الاحتياطيّة معه). [boot] false = ما زال يقلع (لا يُوصَل)
  /// حتى [booted].
  void expire({bool boot = true}) {
    if (lock == null) return;
    lock = null;
    cfg = List.of(flash);
    running = List.of(flash);
    bak = null;
    reboots++;
    _dead = true;
    unreachable = !boot;
  }

  void booted() => unreachable = false;
  int reboots = 0;

  /// عدّ الجهاز ينقص: القفل يحمل **ما بقي** (الجهاز يكتبه كلّ ثانيتين — التُقط حيّاً: 180 ثمّ 176 ثمّ 174…).
  void tick(int seconds) {
    final l = lock;
    if (l != null) lock = l - seconds < 0 ? 0 : l - seconds;
  }

  String _status() {
    int n(String k) => int.tryParse(_of(running, k) ?? '') ?? 0;
    final freq = n('radio.1.freq'), bw = n('radio.1.chanbw');
    final ieee = _of(running, 'radio.1.ieee_mode') ?? '';
    final center = bw == 40 ? (ieee.endsWith('minus') ? freq - 10 : freq + 10) : freq;
    return 'deviceName=PB-test,deviceId=AA:BB:CC:00:11:22,firmwareVersion=$fw,platform=PowerBeam M5,deviceIp=10.0.0.5\n'
        'wlanOpmode=${ap ? 'ap' : 'sta'}\nwlanConnections=$stations\nfreq=$freq\ncenterFreq=$center\ntxPower=${n('radio.1.txpower')}\n'
        'chanbw=$bw\nnoise=-100\n';
  }

  static final _radioKey = RegExp(r'^(radio\.1\.(freq|chanbw|ieee_mode|cwm\.mode|cwm\.enable|forbiasauto|txpower|mode|dfs\.status)|'
      r'radio\.countrycode|wireless\.1\.(ssid|scan_list\.status|scan_list\.channels))=');

  String _lockText() => lock == null ? '\n' : '$lock\n-rw${lockMode == '755' ? 'xr-xr-x' : '-r--r--'}    1 ubnt     admin    3 Jun 29 13:11 ${UbntRadioEdit.lockFile}\n';

  String _read({required bool full}) {
    final b = StringBuffer()
      ..writeln('@@status')
      ..write(_status())
      ..writeln('@@sta')
      ..writeln(jsonEncode([for (var i = 0; i < stations; i++) {'mac': 'AA:00:00:00:00:${i.toRadixString(16).padLeft(2, '0')}'}]))
      ..writeln('@@cfg')
      ..writeln(cfg.where(_radioKey.hasMatch).join('\n'));
    if (full) {
      b
        ..writeln('@@board')
        ..writeln(r'$radio1_txpower_max=26;')
        ..writeln(r'$radio1_txpower_min=-4;')
        ..writeln(r'$radio1_chanbw="5,8,10,20,30,40";')
        ..writeln('@@chan')
        ..writeln([for (var f = 4920; f <= 6100; f += 5) f].join(' '))
        ..writeln('@@same')
        ..writeln('${_md5(cfg)}  -')
        ..writeln('${_md5(running)}  -')
        ..writeln('@@tools')
        ..writeln(hasTools ? '/sbin/cfgmtd\n/usr/etc/rc.d/rc.softrestart' : 'ls: /usr/etc/rc.d/rc.softrestart: No such file or directory\n/sbin/cfgmtd');
    }
    b
      ..writeln('@@lock')
      ..write(_lockText())
      ..writeln('@@end');
    return b.toString();
  }

  /// كلمات shell بين علامتَي تنصيصٍ مفردتين (و`'\''` للعلامة نفسها) ⇒ نصوصها.
  static List<String> _words(String s) {
    final out = <String>[];
    var i = 0;
    while (i < s.length) {
      if (s[i] == ' ') {
        i++;
        continue;
      }
      final buf = StringBuffer();
      while (i < s.length && s[i] != ' ') {
        if (s[i] == "'") {
          final end = s.indexOf("'", i + 1);
          if (end < 0) throw StateError('تنصيصٌ لم يُغلق: $s');
          buf.write(s.substring(i + 1, end));
          i = end + 1;
        } else if (s[i] == r'\' && i + 1 < s.length) {
          buf.write(s[i + 1]);
          i += 2;
        } else {
          throw StateError('حرفٌ خارج التنصيص في أمر الكتابة: «${s[i]}» في $s');
        }
      }
      out.add(buf.toString());
    }
    return out;
  }

  static final _editShape = RegExp(r"^grep -v -E '\^\((.+)\)=' /tmp/system\.cfg > /tmp/\.ms_radio\.new && printf '%s\\n' (.+) >> /tmp/\.ms_radio\.new && "
      r'\[ "\$\(grep -c \. /tmp/\.ms_radio\.new\)" = "\$\(grep -c \. /tmp/system\.cfg\)" \] && cp /tmp/system\.cfg /tmp/\.ms_radio\.bak && '
      r'mv /tmp/\.ms_radio\.new /tmp/system\.cfg; echo "rc=\$\?"$');
  static final _armShape = RegExp(r"^printf '%s' (\d+) > /var/run/testmode && chmod 755 /var/run/testmode && "
      r'\( \( sleep 1; /usr/etc/rc\.d/rc\.softrestart test \) >/dev/null 2>&1 & \); echo "rc=\$\?"$');

  Future<String?> _run(String cmd) async {
    if (_dead) return null;
    sent.add(cmd);
    if (cmd == UbntRadioEdit.cmdRead) return _read(full: true);
    if (cmd == UbntRadioEdit.cmdProbe) return _read(full: false);
    if (cmd == UbntRadioEdit.cmdSaved) return 'save_rc=${saving ? 1 : 0}\n${_md5(flash)}  -\n${_md5(cfg)}  -\n';
    if (cmd == UbntRadioEdit.cmdConfirm) {
      if (lock == null) return 'expired\n';
      lock = null;
      cfg = List.of(running)..sort();
      flash = List.of(cfg);
      bak = null;
      return 'confirmed\n';
    }
    if (cmd == UbntRadioEdit.cmdRevert) {
      lock = null;
      var restored = flashRestoreFails ? <String>[] : List.of(flash);
      if (restored.isEmpty && bak != null) restored = List.of(bak!);
      if (restored.isEmpty) {
        cfg = List.of(running);
        return 'nocfg\n';
      }
      cfg = restored;
      running = List.of(cfg);
      bak = null;
      return 'reverted\n';
    }
    if (cmd == UbntRadioEdit.cmdUndoEdit) {
      if (bak != null) cfg = List.of(bak!);
      lock = null;
      bak = null;
      return 'rc=0\n';
    }
    final edit = _editShape.firstMatch(cmd);
    if (edit != null) {
      if (editFails) return 'rc=1\n';
      final keys = RegExp('^(${edit.group(1)})=');
      final next = [...cfg.where((l) => !keys.hasMatch(l)), ..._words(edit.group(2)!)];
      if (next.where((l) => l.isNotEmpty).length != cfg.where((l) => l.isNotEmpty).length) return 'rc=1\n';
      bak = List.of(cfg);
      cfg = next;
      return 'rc=0\n';
    }
    final arm = _armShape.firstMatch(cmd);
    if (arm != null) {
      if (armFails) return 'rc=1\n';
      lock = int.parse(arm.group(1)!);
      lockMode = '644'; // rc.softrestart يبدّلها بعد أن يعالج القفل
      running = List.of(cfg);
      if (dropAfterArm || armReplyLost) _dead = true;
      return armReplyLost ? null : 'rc=0\n';
    }
    throw StateError('أمرٌ لا يعرفه الجهاز الوهميّ (ليس من القوالب المتّفق عليها): $cmd');
  }
}
