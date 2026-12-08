import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/net/ubiquiti_service.dart';
import 'package:rad_mysvcs/models/device_health.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/field_team/field_check_send.dart';
import 'package:rad_mysvcs/services/connection_alerts.dart';
import 'package:rad_mysvcs/services/connection_readings_uploader.dart';
import 'package:rad_mysvcs/services/subscribers_check.dart';

/// «نانو بمنفذين» (٩ ديسمبر — المالك مع صورة كرت مشترك: «اكو نانوات بيها اكثر من منفذ النظام يقراه بس. الاول هاي لازم تصلحها تاكد منها
/// بدقة هذا نموذج افحص عليه»). النموذج كما في الصورة: airOS v6.3.26، «ETH0 · مفصول» و«ETH1 · 100 Mbps»، الإشارة ‎-49، CCQ 94٪، TX/RX
/// 43.3/115.6، مدّة التشغيل 30 يوماً و20 ساعة — NanoStation قدرتها على Main (ETH0 بلا رابط بيانات) وراوتر المشترك على Secondary (ETH1).
///
/// كلّ من يحكم على الكيبل يُسأل هنا بالقراءة نفسها (المُحلِّل الحقيقيّ لـstatus.cgi): الكرت (المنفذ الأساسيّ وحاله)، شريحة القائمة،
/// «تنبيه المشترك» (detect + lanState)، «الفحص العامّ» (SubsReading)، رافع القراءات للخادم، و«أرسل للصيانة» — لا «مفصول» كاذب.
/// والخادم يحكم بالقاعدة نفسها (server/connVpn/prober.js readingOf ‏b8f56bbe — اختبار conn-vpn ٥).
Map<String, dynamic> _status({
  required List<Object> eth0,
  required List<Object> eth1,
  int signal = -49,
  int ccq = 940,
}) =>
    {
      'host': {'hostname': 'Mohammed Jassim (UBNT)', 'fwversion': 'v6.3.26', 'uptime': 30 * 86400 + 20 * 3600},
      'wireless': {
        'mode': 'sta',
        'essid': 'HuThAiFOo 2',
        'signal': signal,
        'noisef': -96,
        'ccq': ccq,
        'txrate': '43.3',
        'rxrate': '115.6',
        'distance': 300,
        'count': 1,
        'sta': [
          {'mac': '24:A4:3C:00:00:01', 'signal': signal},
        ],
      },
      'interfaces': [
        {'ifname': 'lo', 'enabled': true, 'status': {'plugged': 0, 'speed': 0, 'rx_bytes': 100, 'tx_bytes': 100}},
        {
          'ifname': 'eth0',
          'hwaddr': '00:27:22:AA:BB:01',
          'enabled': true,
          'status': {'plugged': eth0[0], 'speed': eth0[1], 'duplex': eth0[1] == 0 ? 255 : 1, 'rx_bytes': 0, 'tx_bytes': 0},
        },
        {
          'ifname': 'eth1',
          'hwaddr': '00:27:22:AA:BB:02',
          'enabled': true,
          'status': {'plugged': eth1[0], 'speed': eth1[1], 'duplex': eth1[1] == 0 ? 255 : 1, 'rx_bytes': 5000, 'tx_bytes': 9000},
        },
        {'ifname': 'wifi0', 'enabled': true, 'status': {'plugged': 0, 'speed': 0}},
        {'ifname': 'ath0', 'enabled': true, 'status': {'plugged': 0, 'speed': 0, 'rx_bytes': 9000, 'tx_bytes': 5000}},
        {'ifname': 'br0', 'enabled': true, 'status': {'plugged': 0, 'speed': 0, 'rx_bytes': 1, 'tx_bytes': 1}},
      ],
    };

DeviceHealthSnapshot _snap(UbiquitiStatus u) => DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: '10.103.117.68', ubnt: u);

Subscriber _sub() => Subscriber.fromJson(
    {'idx': '9001', 'username': 'two.ports', 'firstname': 'مشترك', 'lastname': 'منفذين', 'online_status': 1, 'enabled': 1});

/// الحكم على الكيبل من كلّ مستهلك — بقراءةٍ واحدة.
({String? primary, bool up, String health, String? short, String? alert, bool cableProblem, String? checkLan, Object? uploaded, bool maint})
    _verdicts(UbiquitiStatus u) {
  final snap = _snap(u);
  final problems = ConnectionAlerts.detect(snap, const ConnectionAlertThresholds());
  final reading = SubsReading.ofSnapshot(snap, DateTime(2026, 12, 9));
  final up = ConnectionReadingsUploader.readingFor(_sub(), snap);
  final maint = fieldCheckProblems(problems.map((p) => p.kind), reading);
  return (
    primary: u.primaryLan?.name,
    up: u.lanUp,
    health: u.lanHealth,
    short: u.lanSpeedShort,
    alert: ConnectionAlerts.lanState(u),
    cableProblem: problems.any((p) => p.kind == ConnectionProblemKind.cable),
    checkLan: reading?.lan,
    uploaded: up?['lan'],
    maint: maint.any((p) => p.kind == 'cable'),
  );
}

void main() {
  test('النموذج: ETH0 مفصول وETH1 ‏100 ⇒ المنفذان كما بالكرت، والكيبل سليمٌ عند الكلّ', () {
    final u = UbiquitiService.debugParseStatus(_status(eth0: [0, 0], eth1: [1, 100]));
    // كما بالصورة
    expect([for (final p in u.lanPorts) '${p.label}:${p.plugged ? p.displaySpeed : 'unplugged'}'], ['ETH0:unplugged', 'ETH1:100 Mbps']);
    expect((u.signalDbm, u.ccqPercent, u.firmware, u.ssid, u.txRateKbps, u.rxRateKbps), (-49, 94, 'v6.3.26', 'HuThAiFOo 2', 43300, 115600));
    expect(u.uptimeSeconds, 30 * 86400 + 20 * 3600);
    final v = _verdicts(u);
    expect(v.primary, 'eth1', reason: 'كيبل المشترك هو الموصول');
    expect((v.up, v.health, v.short), (true, 'good', '100 Mbps'), reason: 'شريحة القائمة: 100 بالأخضر');
    expect(v.alert, isNull, reason: '«تنبيه المشترك»: لا «غير مربوط»');
    expect(v.cableProblem, isFalse);
    expect(v.checkLan, '100', reason: '«الفحص العامّ»');
    expect(v.uploaded, 'ok', reason: 'ما يُرفع للخادم (التنبيه التلقائيّ ومهامّ الفحص)');
    expect(v.maint, isFalse, reason: '«أرسل للصيانة»: لا مشكلة كيبل');
    expect(ConnectionAlerts.detect(_snap(u), const ConnectionAlertThresholds()), isEmpty, reason: 'الإشارة ‎-49 وCCQ 94 سليمتان');
  });

  test('العكس: ETH0 ‏100 وETH1 مفصول ⇒ ETH0', () {
    final v = _verdicts(UbiquitiService.debugParseStatus(_status(eth0: [1, 100], eth1: [0, 0])));
    expect((v.primary, v.health, v.alert, v.checkLan, v.uploaded), ('eth0', 'good', null, '100', 'ok'));
  });

  test('الموصول بـ10 ميكا يبقى مشكلة «يقرأ 10 ميغا» ولو كان المنفذ الثاني', () {
    final v = _verdicts(UbiquitiService.debugParseStatus(_status(eth0: [0, 0], eth1: [1, 10])));
    expect((v.primary, v.health, v.checkLan, v.uploaded, v.cableProblem), ('eth1', 'bad', '10', '10', true));
    expect(v.alert, ConnectionAlerts.lan10);
  });

  test('موصولٌ بسرعة صفر (بلا رابط) لا يغلب منفذاً برابطٍ حقيقيّ — قاعدة الخادم نفسها', () {
    final u = UbiquitiService.debugParseStatus(_status(eth0: [1, 0], eth1: [1, 100]));
    expect(u.lanPorts.first.speedUnknown, isTrue, reason: 'المُحلِّل: سرعة صفر ⇒ مجهولة');
    final v = _verdicts(u);
    expect((v.primary, v.health, v.short, v.checkLan, v.uploaded), ('eth1', 'good', '100 Mbps', '100', 'ok'));
  });

  test('كلاهما بلا رابط ⇒ «غير مربوط» عند الكلّ (المشكلة الحقيقيّة لا تختفي)', () {
    final v = _verdicts(UbiquitiService.debugParseStatus(_status(eth0: [0, 0], eth1: [0, 0])));
    expect((v.primary, v.up, v.health, v.checkLan, v.uploaded, v.cableProblem, v.maint), ('eth0', false, 'bad', 'unplugged', 'unplugged', true, true));
    expect(v.alert, ConnectionAlerts.lanUnplugged);
  });

  test('كلاهما موصولٌ برابط ⇒ الأوّل كما كان', () {
    final v = _verdicts(UbiquitiService.debugParseStatus(_status(eth0: [1, 1000], eth1: [1, 100])));
    expect((v.primary, v.health, v.short), ('eth0', 'good', '1 Gbps'));
  });

  test('منفذٌ واحد (airOS 5 بلا سرعة) كما كان: موصولٌ بسرعةٍ مجهولة ليس عطلاً', () {
    const u = UbiquitiStatus(
      hostname: 'Nano',
      firmware: 'XM.v5.6',
      uptimeSeconds: 1,
      ssid: 's',
      mode: 'sta',
      signalDbm: -55,
      noiseFloorDbm: -95,
      ccqPercent: 90,
      distanceMeters: 1,
      txRateKbps: 1,
      rxRateKbps: 1,
      lanPorts: [LanPort(name: 'LAN', speed: null, plugged: true)],
      peerMac: null,
      peerCount: 1,
      baseUrl: 'http://x',
    );
    expect((u.primaryLan?.name, u.lanHealth, ConnectionAlerts.lanState(u)), ('LAN', 'unknown', null));
  });
}
