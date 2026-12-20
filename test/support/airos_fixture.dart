import 'dart:convert';

import 'package:rad_mysvcs/api/ubnt_air_scan.dart';
import 'package:rad_mysvcs/models/air_scan.dart';
import 'package:rad_mysvcs/models/radio_band.dart';

/// صيغ airOS M كما ردّها PowerBeam M5 للمالك (XW v6.3.11، ٢١ ديسمبر) — لاختبارات «فحص الجوّ» على يوبيكويتي: القارئ
/// (ubnt_air_scan_test) والشاشة (air_scan_screen_test).

// ─────────────────────────── صيغ الجهاز ───────────────────────────

String mca({String fw = 'XW.v6.3.11', String opmode = 'ap', int freq = 5810, int center = 5820, int bw = 40, int conns = 0}) =>
    'deviceName=PB-Link,deviceId=0418D6000001,firmwareVersion=$fw,platform=PowerBeam M5 400,deviceIp=10.200.187.5\n'
    'wlanOpmode=$opmode\nessid=Link-1515\nfreq=$freq\ncenterFreq=$center\nchanbw=$bw\nnoise=-97\nsignal=-96\nccq=0\n'
    'wlanConnections=$conns\nwlanPolling=0\nlanSpeed=1000Mbps-Full\n';

/// عنصر شبكةٍ كما يكتبه scanparser: كلّ القيم نصوص، والتردّد GHz.
Map<String, String> ap(String mac, int mhz, int sig, {String htcap = '1', String essid = 'Net', String mode = '802.11n', int nf = -96}) => {
      'mac': mac,
      'mode': 'Master',
      'frequency': (mhz / 1000).toString(),
      'channel': '${(mhz - 5000) ~/ 5}',
      'quality': '${sig + 96}/94',
      'signal_level': '$sig',
      'noise_level': '$nf',
      'encryption': 'wpa2',
      'essid': essid,
      'pairwise_ciphers': 'CCMP',
      'group_cipher': 'CCMP',
      'auth_suites': 'PSK',
      'htcap': htcap,
      'airmax_ie': 'none',
      'mtik_name': '',
      'ieee_mode': mode,
    };

/// مخرج scanparser: القائمة بفراغاتها كما يطبعها الجهاز، وعنصر الحال أوّلاً حين يوجد.
String survey(List<Map<String, String>> aps, {String? status}) =>
    const JsonEncoder.withIndent(' ').convert([if (status != null) {'scan_status': status}, ...aps]);

final allFreqs = [for (var f = 4920; f <= 6100; f += 5) f];
final chanlist = allFreqs.join(' ');

/// جوٌّ على مثال ما رآه PowerBeam المالك: زحامٌ متّصل 4985–5690، وثلاث شبكاتٍ على قناته (5800–5840) أقواها −43، وفراغاتٌ
/// عند 5700 و5840–5895 و5915–5965، وما فوق 5985 وتحت 4985 خالٍ.
List<Map<String, String>> liveLike() => [
      ap('0A:00:00:00:49:95', 4995, -88),
      for (var f = 5000; f <= 5660; f += 20) ap('0A:00:00:00:${f ~/ 100}:${f % 100}', f, -70, mode: '802.11ac'),
      ap('0A:00:00:00:56:80', 5680, -66),
      ap('0A:00:00:00:57:40', 5740, -70),
      ap('0A:00:00:00:57:65', 5765, -75),
      ap('0A:00:00:00:57:90', 5790, -80),
      ap('0A:00:00:00:58:05', 5805, -72),
      ap('0A:00:00:00:58:10', 5810, -60),
      ap('0A:00:00:00:58:30', 5830, -43, essid: 'Sector-5830'),
      ap('0A:00:00:00:59:05', 5905, -84),
      ap('0A:00:00:00:59:75', 5975, -86),
    ];

final own = RadioBand.fromUbnt(freq: 5810, centerFreq: 5820, chanbw: 40)!;

AirScan scanOf(List<Map<String, String>> aps, {List<int>? scanned, RadioBand? like}) => AirScan(
      at: DateTime(2026, 12, 21, 1),
      iface: 'ath0',
      own: like ?? own,
      kind: AirRadioKind.airOs,
      networks: AirScan.networksFromSurvey(aps),
      scanned: scanned ?? allFreqs,
      scanList: '4920-6100',
    );

// ─────────────────────────── جهازٌ وهميّ ───────────────────────────

/// طرفيّة airOS وهميّة: لكلّ أمرٍ أجوبته بالترتيب (الأخير يتكرّر)، و`null` = الأمر لم يردّ (الجلسة سقطت). أمرٌ خارج قائمة
/// القارئ يرمي — لا يُرسل للجهاز غيرها.
class FakeAirOs {
  final asked = <String>[];
  final logins = <String>[];
  final pauses = <Duration>[];
  final script = <String, List<String?>>{};
  final at = <String, int>{};
  Set<String> refused = {};
  bool reachable = true;
  int closes = 0;
  void Function(String cmd)? onAsk;

  int count(String cmd) => asked.where((c) => c == cmd).length;

  String? _answer(String cmd) {
    if (!UbntAirScan.commands.contains(cmd)) throw StateError('أمرٌ خارج قائمة القارئ: $cmd');
    asked.add(cmd);
    onAsk?.call(cmd);
    final list = script[cmd];
    if (list == null || list.isEmpty) return '';
    final i = at[cmd] ?? 0;
    at[cmd] = i + 1;
    return list[i < list.length ? i : list.length - 1];
  }

  void install() {
    UbntAirScan.connect = ({required String ip, required int port, required String user, required String pass, required void Function(bool reached) onFail}) async {
      logins.add(user);
      if (!reachable) {
        onFail(false);
        return null;
      }
      if (refused.contains(user)) {
        onFail(true);
        return null;
      }
      return (run: (String cmd) async => _answer(cmd), close: () => closes++);
    };
    UbntAirScan.pause = (d) async => pauses.add(d);
  }
}
