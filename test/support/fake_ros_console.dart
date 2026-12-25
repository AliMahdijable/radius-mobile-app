import 'package:rad_mysvcs/api/mikrotik_radio_edit.dart';

/// طرفيّة RouterOS وهميّة لطريق SSH **بحالٍ تتغيّر**: تفهم سكربتات «إعدادات الراديو» بحروفها (أيّ سكربتٍ آخر يرمي — فالاختبار
/// يفشل بصوتٍ عالٍ إن أُرسل للجهاز ما لم يُتَّفق عليه)، وتردّ بصيغة الطرفيّة: أسطر `\r\n`، والخطأ بنصّه بلا علامة نجاح.
class FakeRosConsole {
  Map<String, String> wlan = {
    'name': 'wlan1',
    'mode': 'ap-bridge',
    'disabled': 'false',
    'running': 'false',
    'frequency': '5385',
    'channel-width': '20mhz',
    'band': '5ghz-a/n',
    'scan-list': '5200-5400',
    'tx-power-mode': 'default',
    'wireless-protocol': 'any',
    'ssid': 'Tower-1',
  };
  String wlanId = '*2';
  int clients = 0;
  Map<String, String>? sched;
  int _nextId = 4;

  /// ثواني اليوم على ساعة الراوتر.
  int clock = 6 * 3600 + 5 * 60 + 30;
  bool canWrite = true;
  String? refuseSet;

  /// الجلسة تسقط عند `set` (بعد أن يطبّقه) · الأمر يُنفَّذ ولا يصل مخرجه · لا يُوصَل · يرفض الدخول.
  bool dropOnSet = false;
  bool muteWrites = false;
  bool unreachable = false;
  bool badAuth = false;

  /// القراءة تنقطع قبل سطر النهاية.
  bool cutReads = false;
  bool _dead = false;
  int connects = 0;
  final sent = <String>[];

  List<String> get writes => sent.where((s) => s.startsWith('/interface wireless set') || s.startsWith('/system scheduler add') || s.startsWith('/system scheduler remove')).toList();

  static String _hms(int s) {
    String two(int n) => n.toString().padLeft(2, '0');
    final x = s % 86400;
    return '${two(x ~/ 3600)}:${two((x % 3600) ~/ 60)}:${two(x % 60)}';
  }

  static int _secs(String hms) {
    final p = hms.split(':').map(int.parse).toList();
    return p[0] * 3600 + p[1] * 60 + p[2];
  }

  static String _unq(String quoted) => quoted.replaceAllMapped(RegExp(r'\\(.)'), (m) => m.group(1)!);

  /// يوصَّل بـ[MikrotikRadioEdit.sshConnect].
  Future<RosSshShell?> connect({
    required String ip,
    required int port,
    required String user,
    required String pass,
    required Duration timeout,
    required void Function(bool reached, bool auth) onFail,
  }) async {
    connects++;
    if (unreachable) {
      onFail(false, false);
      return null;
    }
    if (badAuth) {
      onFail(true, true);
      return null;
    }
    _dead = false;
    return (run: _run, close: () async {});
  }

  /// المهمّة تعمل: سكربتها يُنفَّذ كما يقرؤه الراوتر — صيغته تُفسَّر هنا باستقلالٍ عن كود التطبيق.
  void fire() {
    final s = sched;
    if (s == null) return;
    final m = RegExp(r'^/interface wireless set \[find where name="([^"]+)"\] (.*); /system scheduler remove \[find where name="([^"]+)"\]$').firstMatch(s['on-event']!);
    if (m == null) throw StateError('سكربتٌ لا يفهمه الراوتر: ${s['on-event']}');
    if (m.group(1) != wlan['name']) throw StateError('واجهةٌ أخرى');
    for (final kv in RegExp(r'([a-z\-]+)="((?:[^"\\]|\\.)*)"').allMatches(m.group(2)!)) {
      wlan[kv.group(1)!] = _unq(kv.group(2)!);
    }
    if (wlan['tx-power-mode'] == 'default') wlan.remove('tx-power');
    if (m.group(3) == s['name']) sched = null;
  }

  static final _setShape = RegExp(r'^/interface wireless set (\*[0-9A-Fa-f]+) (.+); :put "START\|ok=1"$');
  static final _armShape = RegExp(r'^/system scheduler add name="ms-radio-undo" interval=(\d{2}:\d{2}:\d{2}) on-event="((?:[^"\\]|\\.)*)" policy=read,write comment="((?:[^"\\]|\\.)*)"; '
      r':put \("START\|ret=" \. \[/system scheduler find name="ms-radio-undo"\]\)$');
  static final _disarmShape = RegExp(r'^/system scheduler remove (\*[0-9A-Fa-f]+); :put "START\|ok=1"$');
  static final _monShape = RegExp(r'^/interface wireless monitor "([A-Za-z0-9_.\-]+)" once$');

  Future<String> _run(String script) async {
    if (_dead) throw StateError('ssh channel closed');
    sent.add(script);
    if (script == MikrotikRadioEdit.sshWlanScript) {
      String v(String k) => wlan[k] ?? '';
      final line = 'START|.id=$wlanId|name=${v('name')}|mode=${v('mode')}|disabled=${v('disabled')}|running=${v('running')}|frequency=${v('frequency')}'
          '|channel-width=${v('channel-width')}|band=${v('band')}|scan-list=${v('scan-list').replaceAll(',', ';')}|tx-power=${v('tx-power')}'
          '|tx-power-mode=${v('tx-power-mode')}|wireless-protocol=${v('wireless-protocol')}|master-interface=|ssid=${v('ssid')}';
      return cutReads ? '$line\r\n' : '$line\r\nEND|wlan\r\n';
    }
    if (script == MikrotikRadioEdit.sshSchedScript) {
      final s = sched;
      final line = s == null
          ? ''
          : 'START|.id=${s['.id']}|name=${s['name']}|next-run=${s['next-run'] ?? ''}|interval=${s['interval']}|disabled=false|run-count=${s['run-count']}|on-event=${s['on-event']}\r\n';
      return cutReads ? line : '${line}END|sched\r\n';
    }
    if (script == MikrotikRadioEdit.sshClockScript) return 'START|time=${_hms(clock)}\r\nEND|clock\r\n';
    final mon = _monShape.firstMatch(script);
    if (mon != null) {
      if (mon.group(1) != wlan['name']) return 'no such item\r\n';
      final w = wlan['channel-width']!;
      final ch = w.contains('/') ? '${wlan['frequency']}/20-${w.split('-').last}/an' : '${wlan['frequency']}/${w.replaceAll('mhz', '')}/an';
      return '                 status: running-ap\r\n                channel: $ch\r\n      wireless-protocol: 802.11\r\n            noise-floor: -100\r\n'
          '     registered-clients: $clients\r\n  authenticated-clients: $clients\r\n\r\n';
    }
    final arm = _armShape.firstMatch(script);
    if (arm != null) {
      if (!canWrite) return 'not enough permissions (9)\r\n';
      if (sched != null) return 'failure: item with such name already exists\r\n';
      final id = '*${(_nextId++).toRadixString(16).toUpperCase()}';
      sched = {
        '.id': id,
        'name': 'ms-radio-undo',
        'interval': arm.group(1)!,
        'next-run': _hms(clock + _secs(arm.group(1)!)),
        'on-event': _unq(arm.group(2)!),
        'run-count': '0',
      };
      return muteWrites ? '' : 'START|ret=$id\r\n';
    }
    final dis = _disarmShape.firstMatch(script);
    if (dis != null) {
      if (sched == null || sched!['.id'] != dis.group(1)) return 'no such item\r\n';
      sched = null;
      return 'START|ok=1\r\n';
    }
    final set = _setShape.firstMatch(script);
    if (set != null) {
      if (!canWrite) return 'not enough permissions (9)\r\n';
      if (set.group(1) != wlanId) return 'no such item\r\n';
      if (refuseSet != null) return '$refuseSet\r\n';
      for (final kv in RegExp(r'([a-z\-]+)="((?:[^"\\]|\\.)*)"').allMatches(set.group(2)!)) {
        wlan[kv.group(1)!] = _unq(kv.group(2)!);
      }
      if (wlan['tx-power-mode'] == 'default') wlan.remove('tx-power');
      if (dropOnSet) {
        _dead = true;
        throw StateError('ssh channel closed');
      }
      return muteWrites ? '' : 'START|ok=1\r\n';
    }
    throw StateError('سكربتٌ لا تعرفه الطرفيّة الوهميّة (ليس من سكربتات الميزة): $script');
  }
}
