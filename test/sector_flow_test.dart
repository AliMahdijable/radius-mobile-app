// «وضع التوزيع» وفصل المتّصل (٢٩ نوفمبر — المالك: «السكتر كنقطة توزيع والمتصلين كيف يمر الترفك عدهم ومعدل الاستجابه والاشاره وال
// ccq» + «للمستخدم المتصل امر kick فصل من السكتر»). طبقة البيانات كلّها بلا جهاز: العيّنات هنا من أجهزةٍ حقيقيّة قُرئت عبر غرف الـVPN
// (BaseBox 5 بـ6.49.19 · Rocket M5 بـ6.3.26 · LiteAP AC بـ8.7.25) بماكاتٍ وأسماء وهميّة — مفاتيح الحقول وأشكال قيمها كما أرسلها الجهاز.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/mikrotik_api.dart';
import 'package:rad_mysvcs/api/mikrotik_binary_api.dart';
import 'package:rad_mysvcs/api/routeros_channel.dart';
import 'package:rad_mysvcs/api/sector_flow_session.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/services/sector_flow.dart';
import 'package:rad_mysvcs/services/sector_flow_controller.dart';

/// صفّ جدول التسجيل كما أرسله BaseBox 5 (RouterOS 6.49.19، 802.11) — بلا `last-ip` (محطّة جسر).
Map<String, String> rosRow({
  String id = '*1A1',
  String mac = 'AA:BB:CC:00:00:01',
  String bytes = '16813343526,1422574275',
  String uptime = '21h36m16s',
  String sig = '-50@6Mbps',
  String txSig = '-37',
  String? lastIp,
}) =>
    {
      '.id': id,
      'interface': 'wlan1',
      'radio-name': 'cpe-$id',
      'mac-address': mac,
      'ap': 'false',
      'wds': 'false',
      'bridge': 'false',
      'rx-rate': '78Mbps-20MHz/2S',
      'tx-rate': '86.6Mbps-20MHz/2S/SGI',
      'packets': '13930170,7310522',
      'bytes': bytes,
      'frames': '13930171,7310533',
      'frame-bytes': '16729762500,1378711143',
      'hw-frames': '14420093,8055671',
      'hw-frame-bytes': '17360021212,1572047247',
      'tx-frames-timed-out': '0',
      'uptime': uptime,
      'last-activity': '2s680ms',
      'signal-strength': sig,
      'signal-to-noise': '51',
      'signal-strength-ch0': '-52',
      'signal-strength-ch1': '-54',
      'tx-signal-strength': txSig,
      'tx-ccq': '100',
      'rx-ccq': '99',
      'p-throughput': '81067',
      'distance': '1',
      'nstreme': 'false',
      'framing-mode': 'none',
      'routeros-version': '2.9.31',
      '802.1x-port-enabled': 'true',
      'management-protection': 'false',
      if (lastIp != null) 'last-ip': lastIp,
    };

/// محطّة `wstalist` من Rocket M5 (airOS XW v6.3.26).
String wstaM({String mac = 'AA:BB:CC:00:00:11', int tx = 82343583389, int rx = 4518247761, int up = 442099, int lat = 1}) => '''
{"mac":"$mac","name":"sub-cpe","lastip":"10.9.8.7","associd":1,"aprepeater":0,"tx":72.222,"rx":43.333,"signal":-56,"rssi":40,
 "chainrssi":[38,36,0],"rx_chainmask":3,"ccq":99,"idle":0,"tx_latency":$lat,"uptime":$up,"ack":29,"distance":1102,"txpower":27,
 "noisefloor":-101,"tx_ratedata":[0,0,0,0,0,0,0,0,0,0],"airmax":{"priority":2,"quality":91,"beam":0,"signal":-52,"capacity":49},
 "stats":{"rx_data":21324720,"rx_bytes":$rx,"rx_pps":669,"tx_data":66578622,"tx_bytes":$tx,"tx_pps":779},"rates":["MCS0"],"signals":[0],
 "remote":{"version":"XW.v6.3.11","uptime":560618,"hostname":"sub-cpe","platform":"NanoStation M5","signal":-46,"tx_power":20,"rssi":50,
  "tx_latency":1,"noisefloor":-104,"distance":300,"cpuload":28.7,"netrole":"router"}}''';

/// محطّة `wstalist` من LiteAP AC (airOS WA v8.7.25) — بلا ccq، ومعها حصّة الهواء.
String wstaAc({String mac = 'AA:BB:CC:00:00:21', int tx = 138509243914, int rx = 8641562287, int up = 442074}) => '''
{"name":"ac-cpe","associd":1,"aprepeater":false,"tx":144,"rx":43.3,"rx_chainmask":3,"idle":441840,"ack":25,"tx_power":20,"mac":"$mac",
 "lastip":"10.9.8.9","signal":-51,"rssi":45,"noisefloor":-85,"chainrssi":[44,39,0],"tx_idx":8,"rx_idx":3,"tx_nss":2,"rx_nss":2,
 "tx_latency":1,"distance":600,"tx_packets":0,"tx_lretries":0,"tx_sretries":0,"uptime":$up,"dl_signal_expect":-49,"ul_signal_expect":-52,
 "tx_ratedata":[0,0],"stats":{"rx_bytes":$rx,"rx_packets":5,"rx_pps":1,"tx_bytes":$tx,"tx_packets":9,"tx_pps":0},
 "airmax":{"actual_priority":0,"beam":0,"desired_priority":0,"cb_capacity":77349,"dl_capacity":113100,"ul_capacity":41599,"atpc_status":2,
  "rx":{"usage":1,"cinr":3,"evm":[[1],[2]]},"tx":{"usage":7,"cinr":3,"evm":[[1],[2]]}},"last_disc":0,
 "remote":{"age":1,"device_id":"x","hostname":"ac-cpe","platform":"NanoBeam 5AC","version":"WA.v8.7.11","signal":-34,"rssi":62,
  "noisefloor":-102,"tx_power":20,"distance":600,"uptime":868839,"cpuload":13.9}}''';

class FakeChannel implements RouterOsChannel {
  FakeChannel(this.handler, {this.via = 'API'});
  @override
  final String via;
  final Future<List<Map<String, String>>> Function(List<String> words) handler;
  final List<List<String>> asked = [];
  bool closed = false;
  @override
  Future<void> open() async {}
  @override
  Future<List<Map<String, String>>> query(List<String> words, {bool debugLog = false}) {
    asked.add(words);
    return handler(words);
  }

  @override
  Future<void> close() async => closed = true;
}

class FakeSession implements SectorFlowSession {
  FakeSession({this.canPing = false});
  final List<Object> script = []; // List<FlowRead> أو Exception لكلّ نبضة (الأخير يتكرّر)
  int reads = 0;
  final List<String> pinged = [];
  final List<String> kicked = [];
  final List<String?> kickedRefs = [];
  Map<String, PingResult?> pings = {};
  KickResult kickResult = const KickResult.ok();
  bool closed = false;
  Completer<void>? holdKick;
  @override
  final bool canPing;
  @override
  String get via => 'API';
  @override
  Duration get cadence => const Duration(seconds: 3);
  @override
  String get kickReturnHint => 'يعيد الاتّصال تلقائيّاً خلال ثوانٍ';
  @override
  Future<List<FlowRead>> read() async {
    final step = script[reads < script.length ? reads : script.length - 1];
    reads += 1;
    if (step is Exception) throw step;
    return step as List<FlowRead>;
  }

  @override
  Future<KickResult> kick(FlowRead peer) async {
    kicked.add(peer.mac);
    kickedRefs.add(peer.kickRef);
    if (holdKick != null) await holdKick!.future;
    return kickResult;
  }

  @override
  Future<PingResult?> ping(String ip) async {
    pinged.add(ip);
    return pings[ip];
  }

  @override
  Future<void> close() async => closed = true;
}

FlowRead rd(String mac, {int? tx, int? rx, int? up, int? sig, int? txSig, int? ccq, int? lat, String? ip, String? name}) => FlowRead(
    mac: mac, txBytes: tx, rxBytes: rx, uptimeSec: up, signal: sig, txSignal: txSig, ccq: ccq, latencyMs: lat, ip: ip, name: name, kickRef: '*1', table: MikrotikFlowSession.tables.first);

void main() {
  final t0 = DateTime(2026, 11, 29, 5, 0, 0);

  group('العدّاد: من بايتاتٍ تراكميّة لترافيكٍ لحظيّ', () {
    test('العيّنة الأولى بلا ترافيك (مجهول لا صفر)، والثانية تحسبه بالاتّجاهين', () {
      final m = SectorFlowMeter();
      final a = m.apply([rd('AA:BB:CC:00:00:01', tx: 1000000, rx: 500000, up: 100)], t0);
      expect(a.ratesReady, isFalse);
      expect(a.peers.single.downBps, isNull);
      expect(a.peers.single.rateKnown, isFalse);
      // بعد ٣ ث: ‎3,750,000 بايت للمتّصل ⇒ 10 Mbps نازل؛ ‎375,000 منه ⇒ 1 Mbps صاعد
      final b = m.apply([rd('AA:BB:CC:00:00:01', tx: 1000000 + 3750000, rx: 500000 + 375000, up: 103)], t0.add(const Duration(seconds: 3)));
      expect(b.ratesReady, isTrue);
      expect(b.peers.single.downBps, 10000000);
      expect(b.peers.single.upBps, 1000000);
      expect(b.totalDownBps, 10000000);
      expect(b.peers.single.share, 1.0);
    });

    test('متّصلٌ أعاد الربط (مدّته نقصت) أو عدّاده رجع ⇒ مجهولٌ هذه النبضة ثمّ يُحسب من جديد', () {
      final m = SectorFlowMeter();
      m.apply([rd('AA:BB:CC:00:00:01', tx: 9000000, rx: 9000000, up: 5000)], t0);
      final b = m.apply([rd('AA:BB:CC:00:00:01', tx: 1200, rx: 800, up: 2)], t0.add(const Duration(seconds: 3)));
      expect(b.peers.single.downBps, isNull, reason: 'عدّادٌ جديد لا فرقٌ سالب');
      final c = m.apply([rd('AA:BB:CC:00:00:01', tx: 1200 + 375000, rx: 800, up: 5)], t0.add(const Duration(seconds: 6)));
      expect(c.peers.single.downBps, 1000000);
      expect(c.peers.single.upBps, 0);
      // عدّادٌ قفز للخلف ومدّة الاتّصال مجهولة
      final m2 = SectorFlowMeter();
      m2.apply([rd('AA:BB:CC:00:00:02', tx: 500, rx: 500)], t0);
      expect(m2.apply([rd('AA:BB:CC:00:00:02', tx: 100, rx: 900)], t0.add(const Duration(seconds: 3))).peers.single.downBps, isNull);
    });

    test('قراءتان متلاصقتان لا تضخّمان الفرق؛ وقفزةٌ فوق المعقول تُهمل', () {
      final m = SectorFlowMeter();
      m.apply([rd('AA:BB:CC:00:00:01', tx: 0, rx: 0, up: 10)], t0);
      final b = m.apply([rd('AA:BB:CC:00:00:01', tx: 375000, rx: 0, up: 13)], t0.add(const Duration(seconds: 3)));
      expect(b.peers.single.downBps, 1000000);
      final c = m.apply([rd('AA:BB:CC:00:00:01', tx: 375000 + 9999999, rx: 0, up: 13)], t0.add(const Duration(milliseconds: 3200)));
      expect(c.peers.single.downBps, 1000000, reason: 'فاصل ٢٠٠ مللي ⇒ المعدّل السابق');
      final d = m.apply([rd('AA:BB:CC:00:00:01', tx: 375000 + 4000000000, rx: 0, up: 16)], t0.add(const Duration(seconds: 6)));
      expect(d.peers.single.downBps, isNull, reason: 'أكثر من 2.5 Gbps لمتّصلٍ واحد = خلل عدّاد');
    });

    test('الحصص: من مجموع السكتر، ولا حصص لسكترٍ ساكن؛ ومن غاب يُنسى', () {
      final m = SectorFlowMeter();
      m.apply([rd('AA:BB:CC:00:00:01', tx: 0, rx: 0, up: 10), rd('AA:BB:CC:00:00:02', tx: 0, rx: 0, up: 10)], t0);
      final b = m.apply(
          [rd('AA:BB:CC:00:00:01', tx: 1125000, rx: 0, up: 13), rd('AA:BB:CC:00:00:02', tx: 375000, rx: 0, up: 13)],
          t0.add(const Duration(seconds: 3)));
      expect(b.peers[0].share, closeTo(0.75, 1e-9));
      expect(b.peers[1].share, closeTo(0.25, 1e-9));
      final c = m.apply(
          [rd('AA:BB:CC:00:00:01', tx: 1125000 + 3000, rx: 0, up: 16), rd('AA:BB:CC:00:00:02', tx: 375000 + 1000, rx: 0, up: 16)],
          t0.add(const Duration(seconds: 6)));
      expect(c.peers[0].share, isNull, reason: 'دون ٦٤ كيلوبت للسكتر كلّه');
      expect(c.peers[0].downBps, 8000);
      // الثاني غاب ثمّ رجع: بدايةٌ جديدة لا فرقٌ عن قراءةٍ قديمة
      m.apply([rd('AA:BB:CC:00:00:01', tx: 1128000, rx: 0, up: 19)], t0.add(const Duration(seconds: 9)));
      final e = m.apply([rd('AA:BB:CC:00:00:01', tx: 1128000, rx: 0, up: 22), rd('AA:BB:CC:00:00:02', tx: 99999999, rx: 0, up: 40)],
          t0.add(const Duration(seconds: 12)));
      expect(e.peers[1].downBps, isNull);
    });

    test('معدّلٌ جاهز من الجهاز (حزمة wifi) يُؤخذ كما هو من أوّل نبضة', () {
      final m = SectorFlowMeter();
      final a = m.apply([const FlowRead(mac: 'AA:BB:CC:00:00:01', downBpsNow: 2500000, upBpsNow: 100000)], t0);
      expect(a.peers.single.downBps, 2500000);
      expect(a.ratesReady, isTrue);
    });
  });

  group('الترتيب والمعدّلات والنصوص', () {
    final snap = FlowSnapshot(at: t0, ratesReady: true, peers: [
      FlowPeer(read: rd('AA:BB:CC:00:00:01', sig: -60, txSig: -50, ccq: 90), downBps: 100, upBps: 0, latencyMs: 3),
      FlowPeer(read: rd('AA:BB:CC:00:00:02', sig: -70, ccq: 40), downBps: 9000, upBps: 0, latencyMs: 40),
      FlowPeer(read: rd('AA:BB:CC:00:00:03', sig: -45, txSig: -82), downBps: 500, upBps: 0, latencyLost: true),
      FlowPeer(read: rd('AA:BB:CC:00:00:04')),
    ]);
    List<String> order(FlowSort s) => [for (final p in snap.sorted(s)) p.mac.substring(15)];

    test('الأعلى استخداماً · الأضعف إشارة (TX أوّلاً) · الأقل CCQ · الأبطأ استجابة — والمجهول آخراً', () {
      expect(order(FlowSort.traffic), ['02', '03', '01', '04']);
      expect(order(FlowSort.signal), ['03', '02', '01', '04'], reason: '-82 (tx) ثمّ -70 (rx وحده) ثمّ -50');
      expect(order(FlowSort.ccq), ['02', '01', '03', '04']);
      expect(order(FlowSort.latency), ['03', '02', '01', '04'], reason: 'من لا يردّ أوّلاً ثمّ الأبطأ');
    });

    test('معدّل الإشارة من إشارة كلّ مشترك عند الوكيل، وأضعفهم، والمعدّلات بلا المجهول', () {
      expect(snap.avgSignal, ((-50 - 70 - 82) / 3).round());
      expect(snap.worstSignal, -82);
      expect(snap.avgCcq, 65);
      expect(snap.avgLatencyMs, ((3 + 40) / 2).round());
      expect(snap.totalDownBps, 9600);
      expect(FlowSnapshot(peers: const [], at: t0).totalDownBps, isNull);
    });

    test('النصوص: السرعة والاستجابة والحصّة والمدّة', () {
      expect(FlowText.rate(null, pending: true), '…');
      expect(FlowText.rate(null), '—');
      expect(FlowText.rate(0), '0 kbps');
      expect(FlowText.rate(540000), '540 kbps');
      expect(FlowText.rate(1250000), '1.25 Mbps');
      expect(FlowText.rate(18329000), '18.3 Mbps');
      expect(FlowText.rate(1500000000), '1.50 Gbps');
      expect(FlowText.latency(0), '<1 ms');
      expect(FlowText.latency(12), '12 ms');
      expect(FlowText.latency(null), '—');
      expect(FlowText.latency(null, lost: true), 'لا يردّ');
      expect(FlowText.percent(0.004), '<1%');
      expect(FlowText.percent(0.756), '76%');
      expect(FlowText.percent(null), '');
      expect(FlowText.uptime(77776), '21س 36د');
      expect(FlowText.uptime(2 * 86400 + 3 * 3600), '2ي 3س');
      expect(FlowText.uptime(25), '25ث');
      expect(parseRouterOsRtt('0ms'), 0);
      expect(parseRouterOsRtt('1ms500us'), 2);
      expect(parseRouterOsRtt('12ms'), 12);
      expect(parseRouterOsRtt('1s20ms'), 1020);
      expect(parseRouterOsRtt(''), isNull);
      expect(parseRouterOsRtt('timeout'), isNull);
    });
  });

  group('مايكروتك: جدول التسجيل والفصل والبنغ', () {
    test('صفّ الجهاز الحقيقيّ: البايتات tx,rx، معرّف الصفّ، ولا عنوان لمحطّة الجسر', () {
      final c = MikrotikWirelessClient.fromApiMap(rosRow());
      expect(c.regId, '*1A1');
      expect(c.txBytes, 16813343526);
      expect(c.rxBytes, 1422574275);
      expect(c.lastIp, isNull);
      expect(c.txBps, isNull);
      expect(c.uptime, 21 * 3600 + 36 * 60 + 16);
      expect(c.agentSignal, -37);
      expect(MikrotikWirelessClient.fromApiMap(rosRow(lastIp: '10.5.5.9')).lastIp, '10.5.5.9');
      expect(MikrotikWirelessClient.fromApiMap(rosRow(lastIp: '0.0.0.0')).lastIp, isNull);
      expect(MikrotikWirelessClient.fromApiMap(rosRow(bytes: '12')).txBytes, isNull);
    });

    test('القراءة: الجدول الذي لا يعرفه الجهاز لا يُسأل ثانيةً، والقراءات بالاتّجاه الصحيح', () async {
      final ch = FakeChannel((w) async {
        if (w.first == '/interface/wireless/registration-table/print') return [rosRow(), rosRow(id: '*1A2', mac: 'aa:bb:cc:00:00:02')];
        throw MikrotikBinaryException('no such command');
      });
      final s = MikrotikFlowSession(ch);
      final a = await s.read();
      expect(a.length, 2);
      expect(a.first.mac, 'AA:BB:CC:00:00:01');
      expect(a[1].mac, 'AA:BB:CC:00:00:02', reason: 'الماك بحروفٍ كبيرة');
      expect(a.first.txBytes, 16813343526);
      expect(a.first.signal, -50);
      expect(a.first.txSignal, -37);
      expect(a.first.ccq, 100);
      expect(a.first.txRateMbps, 86);
      expect(a.first.kickRef, '*1A1');
      expect(a.first.table, '/interface/wireless/registration-table');
      expect(ch.asked.length, 4, reason: 'أوّل نبضة تسأل الجداول الأربعة');
      await s.read();
      expect(ch.asked.length, 5, reason: 'الثانية تسأل ما يعرفه الجهاز وحده');
      expect(s.cadence, const Duration(seconds: 3));
      expect(s.canPing, isTrue);
    });

    test('أعمدة الوضع وحدها: الجدول اللاسلكيّ القديم بقائمته المُجرَّبة، وغيره كاملاً', () {
      const t = '/interface/wireless/registration-table';
      const props = '.id,mac-address,ap,radio-name,comment,signal-strength,tx-signal-strength,tx-ccq,rx-ccq,tx-rate,rx-rate,uptime,bytes,last-ip';
      expect(MikrotikFlowSession.printWords(t), ['$t/print', '=.proplist=$props']);
      for (final other in MikrotikFlowSession.tables.skip(1)) {
        expect(MikrotikFlowSession.printWords(other), ['$other/print'], reason: 'مفاتيحه لم تُجرَّب على جهاز — لا نحصرها');
      }
      // الويب: القائمة نفسها بالاستعلام
      final r = RestRouterOsChannel.requestFor(MikrotikFlowSession.printWords(t));
      expect((r.method, r.path), ('GET', '/rest$t'));
      expect(r.query, {'.proplist': props});
      // SSH: السكربت المختصر كما جُرِّب على BaseBox 5 (6.49.19) حرفاً — `get` واحد للصفّ ثمّ الأعمدة المطلوبة
      const m = '/interface wireless registration-table';
      expect(
        SshRouterOsChannel.scriptFor(MikrotikFlowSession.printWords(t)),
        ':do {:foreach i in=[$m find] do={:local r [$m get \$i]; :put ("START" . "|.id=" . (\$r->".id") . "|mac-address=" . (\$r->"mac-address") . '
        '"|ap=" . (\$r->"ap") . "|radio-name=" . (\$r->"radio-name") . "|comment=" . (\$r->"comment") . '
        '"|signal-strength=" . (\$r->"signal-strength") . "|tx-signal-strength=" . (\$r->"tx-signal-strength") . '
        '"|tx-ccq=" . (\$r->"tx-ccq") . "|rx-ccq=" . (\$r->"rx-ccq") . "|tx-rate=" . (\$r->"tx-rate") . "|rx-rate=" . (\$r->"rx-rate") . '
        '"|uptime=" . (\$r->"uptime") . "|bytes=" . (\$r->"bytes") . "|last-ip=" . (\$r->"last-ip"))}} on-error={:put "ERR|no such command"}',
      );
      // قائمة أعمدةٍ أخرى (قراءات اللوحة وجهاز المشترك) تبقى على المسح العامّ كما كانت
      final generic = SshRouterOsChannel.scriptFor(['$t/print', '=.proplist=interface,mac-address,signal-strength,tx-ccq,rx-ccq,last-ip'])!;
      expect(generic, contains(':foreach k,v in=\$1'));
      expect(SshRouterOsChannel.scriptFor(['$t/print'])!, contains(':foreach k,v in=\$1'));
    });

    test('SSH: سطر السكربت المختصر كما طبعه الجهاز ⇒ القراءة نفسها (المدّة «12w6d12:53:07»، والفارغ مجهول)', () async {
      final ch = FakeChannel(
        (w) async {
          if (w.first != '/interface/wireless/registration-table/print') throw MikrotikBinaryException('no such command');
          return SshRouterOsChannel.parseRows('START|.id=*61|mac-address=aa:bb:cc:00:00:01|ap=false|radio-name=cpe-1|comment=|'
              'signal-strength=-61dBm@6Mbps|tx-signal-strength=-55|tx-ccq=100|rx-ccq=98|tx-rate=78Mbps-20MHz/2S|rx-rate=52Mbps-20MHz/2S|'
              'uptime=12w6d12:53:07|bytes=584594626571,40680300634|last-ip=\n');
        },
        via: 'SSH',
      );
      final s = MikrotikFlowSession(ch);
      final p = (await s.read()).single;
      expect((p.mac, p.signal, p.txSignal, p.agentSignal, p.ccq), ('AA:BB:CC:00:00:01', -61, -55, -55, 100));
      expect((p.txRateMbps, p.rxRateMbps), (78, 52));
      expect(p.uptimeSec, 90 * 86400 + 12 * 3600 + 53 * 60 + 7);
      expect((p.txBytes, p.rxBytes), (584594626571, 40680300634));
      expect((p.name, p.kickRef), ('cpe-1', '*61'));
      expect(p.ip, isNull);
      expect(s.cadence, const Duration(seconds: 6));
      expect(s.canPing, isFalse);
      expect(MikrotikFlowSession.kickWords(p, via: 'SSH'), ['/interface/wireless/registration-table/remove', '=mac-address=AA:BB:CC:00:00:01']);
    });

    test('الجدول الفارغ (CAPsMAN بلا عملاء على سكترٍ عاديّ) لا يُسأل كلّ نبضة — يُزار كلّ ${MikrotikFlowSession.sweepEvery} نبضة', () async {
      var capsClients = <Map<String, String>>[];
      var wirelessFails = false;
      final ch = FakeChannel((w) async {
        if (w.first == '/interface/wireless/registration-table/print') {
          if (wirelessFails) throw TimeoutException('x');
          return [rosRow()];
        }
        if (w.first == '/caps-man/registration-table/print') return capsClients;
        throw MikrotikBinaryException('no such command');
      });
      final s = MikrotikFlowSession(ch);
      await s.read();
      expect(ch.asked.length, 4, reason: 'أوّل نبضة تكتشف الأربعة');
      for (var i = 0; i < MikrotikFlowSession.sweepEvery; i++) {
        await s.read();
      }
      expect(ch.asked.length, 4 + MikrotikFlowSession.sweepEvery, reason: 'نبضات الوسط تسأل الجدول الحيّ وحده');
      expect(ch.asked.skip(4).every((w) => w.first.startsWith('/interface/wireless/')), isTrue);
      // تعثّر الجدول الحيّ مرّة لا يُسقطه: يُسأل ثانيةً بالنبضة التالية
      wirelessFails = true;
      await expectLater(s.read(), throwsA(isA<FlowException>()));
      wirelessFails = false;
      final before = ch.asked.length;
      // موعد الزيارة: المعروفان معاً (اللاسلكيّ وCAPsMAN) — وقد ظهر عميلٌ على CAPsMAN
      capsClients = [
        {'.id': '*9', 'mac-address': 'AA:BB:CC:00:00:09', 'interface': 'cap1', 'rx-signal': '-60', 'uptime': '5m', 'bytes': '10,20'},
      ];
      final swept = await s.read();
      expect(ch.asked.skip(before).map((w) => w.first).toList(),
          ['/interface/wireless/registration-table/print', '/caps-man/registration-table/print']);
      expect(swept.map((p) => p.mac).toList(), ['AA:BB:CC:00:00:01', 'AA:BB:CC:00:00:09']);
      // صار حيّاً ⇒ يُسأل كلّ نبضة
      final n = ch.asked.length;
      await s.read();
      expect(ch.asked.length, n + 2);
    });

    test('سكتر بلا متّصلين: كلّ نبضة تزور كلّ ما يعرفه (أوّل من يربط يظهر بلا انتظار)', () async {
      var rows = <Map<String, String>>[];
      final ch = FakeChannel((w) async {
        if (w.first == '/interface/wireless/registration-table/print') return rows;
        if (w.first == '/caps-man/registration-table/print') return [];
        throw MikrotikBinaryException('no such command');
      });
      final s = MikrotikFlowSession(ch);
      expect(await s.read(), isEmpty);
      expect(await s.read(), isEmpty);
      expect(ch.asked.length, 4 + 2);
      rows = [rosRow()];
      expect((await s.read()).single.mac, 'AA:BB:CC:00:00:01');
      expect(ch.asked.length, 4 + 2 + 2);
      await s.read();
      expect(ch.asked.length, 4 + 2 + 2 + 1, reason: 'بعد ظهور متّصل: الحيّ وحده');
    });

    test('جهازٌ بلا أيّ جدول متّصلين ⇒ رسالةٌ واضحة؛ وجدولٌ يعرفه وتعذّر ⇒ خطؤه لا «لا متّصلين»', () async {
      final none = MikrotikFlowSession(FakeChannel((w) async => throw MikrotikBinaryException('no such command')));
      await expectLater(none.read(), throwsA(isA<FlowException>().having((e) => e.message, 'message', contains('لا يحمل جدول'))));
      final slow = MikrotikFlowSession(FakeChannel((w) async {
        if (w.first.startsWith('/interface/wireless/')) throw TimeoutException('x');
        throw MikrotikBinaryException('no such command');
      }));
      await expectLater(slow.read(), throwsA(isA<FlowException>().having((e) => e.message, 'message', contains('مهلة'))));
      // جدولٌ فارغ فعلاً ⇒ قائمةٌ فارغة لا خطأ
      final empty = MikrotikFlowSession(FakeChannel((w) async {
        if (w.first.startsWith('/interface/wireless/')) return [];
        throw MikrotikBinaryException('no such command');
      }));
      expect(await empty.read(), isEmpty);
    });

    test('كلمات الفصل: الـAPI والويب بمعرّف الصفّ، وSSH بالماك؛ وما لا يُعرف لا يُرسل', () {
      final p = rd('AA:BB:CC:00:00:01');
      const t = '/interface/wireless/registration-table';
      expect(MikrotikFlowSession.kickWords(FlowRead(mac: p.mac, kickRef: '*1A1', table: t), via: 'API'), ['$t/remove', '=.id=*1A1']);
      expect(MikrotikFlowSession.kickWords(FlowRead(mac: p.mac, kickRef: '*1A1', table: t), via: 'الويب'), ['$t/remove', '=.id=*1A1']);
      expect(MikrotikFlowSession.kickWords(const FlowRead(mac: 'aa:bb:cc:00:00:01', table: t), via: 'SSH'), ['$t/remove', '=mac-address=AA:BB:CC:00:00:01']);
      expect(MikrotikFlowSession.kickWords(FlowRead(mac: p.mac, table: t), via: 'API'), isNull, reason: 'بلا معرّف');
      expect(MikrotikFlowSession.kickWords(FlowRead(mac: p.mac, kickRef: '1A1; /system reset', table: t), via: 'API'), isNull);
      expect(MikrotikFlowSession.kickWords(FlowRead(mac: p.mac, kickRef: '*1A1', table: '/system'), via: 'API'), isNull);
      expect(MikrotikFlowSession.kickWords(const FlowRead(mac: 'not-a-mac', kickRef: '*1', table: t), via: 'SSH'), isNull);
    });

    test('الطلب على كلّ طريق: REST ⇒ POST بمعرّف الصفّ، وSSH ⇒ سكربت يحذف بالماك ويقول هل وجده', () {
      const t = '/interface/wireless/registration-table';
      final r = RestRouterOsChannel.requestFor(['$t/remove', '=.id=*1A1']);
      expect(r.method, 'POST');
      expect(r.path, '/rest$t/remove');
      expect(r.body, {'.id': '*1A1'});
      final s = SshRouterOsChannel.scriptFor(['$t/remove', '=mac-address=aa:bb:cc:00:00:01'])!;
      expect(s, contains('/interface wireless registration-table find mac-address="AA:BB:CC:00:00:01"'));
      expect(s, contains('/interface wireless registration-table remove \$f'));
      expect(s, contains('START|kicked=1'));
      expect(s, contains('START|kicked=0'));
      expect(SshRouterOsChannel.scriptFor(['$t/remove', '=mac-address=x"; /system reset-configuration; :put "']), isNull);
      expect(SshRouterOsChannel.scriptFor(['$t/remove', '=.id=*1A1']), isNull, reason: 'بلا ماك لا سكربت');
      expect(SshRouterOsChannel.parseRows('START|kicked=0\n').single['kicked'], '0');
    });

    test('الفصل: نجاحٌ، ومتّصلٌ لم يعد بالجدول، وحسابٌ بلا صلاحيّة', () async {
      final asked = <List<String>>[];
      final ok = MikrotikFlowSession(FakeChannel((w) async {
        asked.add(w);
        return [];
      }));
      final peer = FlowRead(mac: 'AA:BB:CC:00:00:01', kickRef: '*1A1', table: MikrotikFlowSession.tables.first);
      expect((await ok.kick(peer)).ok, isTrue);
      expect(asked.single, ['/interface/wireless/registration-table/remove', '=.id=*1A1']);
      final gone = MikrotikFlowSession(FakeChannel((w) async => throw MikrotikBinaryException('no such item')));
      expect((await gone.kick(peer)).message, contains('لم يعد'));
      final ssh = MikrotikFlowSession(FakeChannel((w) async => [{'kicked': '0'}], via: 'SSH'));
      expect((await ssh.kick(peer)).message, contains('لم يعد'));
      expect(ssh.cadence, const Duration(seconds: 6));
      expect(ssh.canPing, isFalse);
      // ⛔ عبر SSH لا نجاح إلّا بتأكيد الجهاز: مخرجٌ فارغ (جلسة تعثّرت، أمرٌ لم يُنفَّذ) ليس «تمّ الفصل»
      final sshOk = MikrotikFlowSession(FakeChannel((w) async => [{'kicked': '1'}], via: 'SSH'));
      expect((await sshOk.kick(peer)).ok, isTrue);
      final sshSilent = MikrotikFlowSession(FakeChannel((w) async => [], via: 'SSH'));
      final silent = await sshSilent.kick(peer);
      expect(silent.ok, isFalse);
      expect(silent.message, contains('لم يؤكّد'));
      final sshOdd = MikrotikFlowSession(FakeChannel((w) async => [{'other': 'x'}], via: 'SSH'));
      expect((await sshOdd.kick(peer)).ok, isFalse);
      final perm = MikrotikFlowSession(FakeChannel((w) async => throw MikrotikBinaryException('not enough permissions (9)')));
      expect((await perm.kick(peer)).message, contains('صلاحيّة'));
      expect((await ok.kick(const FlowRead(mac: 'AA:BB:CC:00:00:01'))).ok, isFalse, reason: 'بلا جدول ولا معرّف');
    });

    test('البنغ من السكتر: صفوف الجهاز الحقيقيّ ⇒ المعدّل؛ بلا ردّ ⇒ «لا يردّ»', () async {
      Map<String, String> row(int seq, {String? time, String sent = '3', String recv = '3', String avg = '0ms'}) => {
            'seq': '$seq', 'host': '10.200.222.6', 'size': '56', 'ttl': '64', if (time != null) 'time': time,
            'sent': sent, 'received': recv, 'packet-loss': '0', 'min-rtt': '0ms', 'avg-rtt': avg, 'max-rtt': '0ms',
          };
      expect(MikrotikFlowSession.pingFromRows([row(0, time: '0ms'), row(1, time: '0ms'), row(2, time: '0ms')])!.avgMs, 0);
      expect(MikrotikFlowSession.pingFromRows([row(0, time: '4ms', avg: '4ms'), row(1, time: '7ms', avg: '5ms500us')])!.avgMs, 6);
      final lost = MikrotikFlowSession.pingFromRows([
        {'seq': '0', 'host': '10.1.1.1', 'status': 'timeout', 'sent': '3', 'received': '0', 'packet-loss': '100'},
      ])!;
      expect(lost.lost, isTrue);
      expect(lost.avgMs, isNull);
      expect(MikrotikFlowSession.pingFromRows([]), isNull);
      final asked = <List<String>>[];
      final s = MikrotikFlowSession(FakeChannel((w) async {
        asked.add(w);
        return [row(2, time: '2ms', avg: '2ms')];
      }));
      expect((await s.ping('10.1.2.3'))!.avgMs, 2);
      expect(asked.single, ['/ping', '=address=10.1.2.3', '=count=3', '=interval=0.2']);
      expect(await s.ping('10.1.2.3; /system reboot'), isNull);
      expect(asked.length, 1, reason: 'عنوانٌ ليس IPv4 لا يُرسل');
    });
  });

  group('يوبيكويتي: wstalist والفصل', () {
    test('M (airOS 6): الإشارتان وCCQ والاستجابة والبايتات — tx من السكتر للمتّصل', () {
      final list = UbntFlowSession.parseWstalist('[${wstaM()}]')!;
      final r = list.single;
      expect(r.mac, 'AA:BB:CC:00:00:11');
      expect(r.name, 'sub-cpe');
      expect(r.signal, -56);
      expect(r.txSignal, -46, reason: 'كيف يستقبلنا: remote.signal');
      expect(r.agentSignal, -46);
      expect(r.ccq, 99);
      expect(r.latencyMs, 1);
      expect(r.txBytes, 82343583389);
      expect(r.rxBytes, 4518247761);
      expect(r.txRateMbps, 72);
      expect(r.rxRateMbps, 43);
      expect(r.uptimeSec, 442099);
      expect(r.distanceM, 1102);
      expect(r.ip, '10.9.8.7');
      expect(r.airtimePct, isNull);
    });

    test('AC (airOS 8): بلا CCQ (لا صفر)، ومعه حصّة الهواء', () {
      final r = UbntFlowSession.parseWstalist('[${wstaAc()}]')!.single;
      expect(r.ccq, isNull);
      expect(r.airtimePct, 7);
      expect(r.signal, -51);
      expect(r.txSignal, -34);
      expect(r.latencyMs, 1);
      expect(r.txBytes, 138509243914);
      expect(r.txRateMbps, 144);
    });

    test('مخرجٌ ليس قائمة (وضع محطّة، نصّ خطأ، JSON مقطوع) ⇒ null؛ ومحطّةٌ بماكٍ تالف تُهمل', () {
      expect(UbntFlowSession.parseWstalist('Unsupported platform'), isNull);
      expect(UbntFlowSession.parseWstalist('[{"mac":"AA:BB'), isNull);
      expect(UbntFlowSession.parseWstalist('{"a":1}'), isNull);
      expect(UbntFlowSession.parseWstalist('[]'), isEmpty);
      expect(UbntFlowSession.parseWstalist('[{"mac":"zz"},${wstaM()}]')!.length, 1);
    });

    test('أمر الفصل كما في صفحة الجهاز نفسها (iwpriv ath0 kickmac) — وماكٌ بشكله وحده', () {
      expect(UbntFlowSession.kickCommand('aa:bb:cc:00:00:11'), 'iwpriv ath0 kickmac AA:BB:CC:00:00:11; echo "rc=\$?"');
      expect(UbntFlowSession.kickCommand('AA:BB:CC:00:00:11; reboot'), isNull);
      expect(UbntFlowSession.kickCommand(r'$(reboot)'), isNull);
      expect(UbntFlowSession.kickCommand(''), isNull);
    });

    test('الجلسة: القراءة والفصل برمز الخروج', () async {
      final cmds = <String>[];
      var out = <String, String?>{'wstalist 2>/dev/null': '[${wstaM()}]'};
      final s = UbntFlowSession((c) async {
        cmds.add(c);
        return out.containsKey(c) ? out[c] : 'rc=0\n';
      }, () {});
      final reads = await s.read();
      expect((await s.kick(reads.single)).ok, isTrue);
      expect(cmds.last, 'iwpriv ath0 kickmac AA:BB:CC:00:00:11; echo "rc=\$?"');
      final bad = UbntFlowSession((c) async => 'rc=1\n', () {});
      expect((await bad.kick(reads.single)).ok, isFalse);
      final dead = UbntFlowSession((c) async => null, () {});
      expect((await dead.kick(reads.single)).ok, isFalse);
      await expectLater(dead.read(), throwsA(isA<FlowException>()));
      out = {'wstalist 2>/dev/null': 'Unsupported'};
      await expectLater(s.read(), throwsA(isA<FlowException>().having((e) => e.message, 'message', contains('AP'))));
      expect(s.canPing, isFalse);
      expect(s.kickReturnHint, contains('دقيقة'));
    });
  });

  group('المتحكّم', () {
    late DateTime now;
    setUp(() => now = t0);
    SectorFlowController make(FakeSession s, {FlowDirectory dir = FlowDirectory.empty, Future<SectorFlowSession> Function()? open}) =>
        SectorFlowController(open: open ?? () async => s, loadDirectory: () async => dir, clock: () => now);

    test('نبضتان ⇒ ترافيك؛ والاسم العربيّ للمشترك المطابق بماك جلسته', () async {
      final s = FakeSession()
        ..script.addAll([
          [rd('AA:BB:CC:00:00:01', tx: 0, rx: 0, up: 100, name: 'cpe-1'), rd('AA:BB:CC:00:00:02', tx: 0, rx: 0, up: 100)],
          [rd('AA:BB:CC:00:00:01', tx: 3750000, rx: 0, up: 103, name: 'cpe-1'), rd('AA:BB:CC:00:00:02', tx: 0, rx: 0, up: 103)],
        ]);
      final sub = Subscriber(username: 'ali@net', firstname: 'علي', lastname: 'حسن', lastMac: 'aa-bb-cc-00-00-01');
      final c = make(s, dir: FlowDirectory(macUsers: const {'aabbcc000001': 'ali@net'}, subs: {'ali@net': sub}));
      c.start();
      await pumpEventQueue();
      expect(c.phase, FlowPhase.live);
      expect(c.via, 'API');
      expect(c.snapshot!.ratesReady, isFalse);
      now = now.add(const Duration(seconds: 3));
      await c.pulse();
      final p = c.snapshot!.peers.first;
      expect(p.downBps, 10000000);
      expect(p.title, 'علي حسن');
      expect(p.user, 'ali@net');
      expect(c.subscriberOf(p), same(sub));
      expect(c.snapshot!.peers[1].title, 'AA:BB:CC:00:00:02', reason: 'ماكٌ مجاور لا يأخذ اسم مشتركٍ مطابقٍ تماماً لغيره');
      expect(c.snapshot!.peers[1].user, isNull);
      c.dispose();
      await pumpEventQueue();
      expect(s.closed, isTrue);
    });

    test('الماك المشابه: يُقبل لمتّصلٍ واحد وحده — لا لمتّصلَين معاً، ولا لمن له مطابقٌ تامّ عند غيره', () {
      const idx = {'aabbcc000010': 'u-exact', 'aabbcc000050': 'u-near', 'aabbcc000090': 'u-two'};
      final m = SectorFlowController.matchPeers(
          ['AA:BB:CC:00:00:10', 'AA:BB:CC:00:00:12', 'AA:BB:CC:00:00:53', 'AA:BB:CC:00:00:8E', 'AA:BB:CC:00:00:92', 'DD:EE:FF:00:00:01'], idx);
      expect(m['AA:BB:CC:00:00:10'], (user: 'u-exact', approx: false));
      expect(m.containsKey('AA:BB:CC:00:00:12'), isFalse, reason: 'u-exact مطابقٌ تماماً للأوّل');
      expect(m['AA:BB:CC:00:00:53'], (user: 'u-near', approx: true));
      expect(m.containsKey('AA:BB:CC:00:00:8E'), isFalse, reason: 'متّصلان يشبهان u-two ⇒ لا أحد');
      expect(m.containsKey('AA:BB:CC:00:00:92'), isFalse);
      expect(m.containsKey('DD:EE:FF:00:00:01'), isFalse);
    });

    test('الاستجابة: من الجهاز إن أعطاها، وإلّا بنغٌ واحد لكلّ نبضة بالتناوب ولا يُعاد قبل أوانه', () async {
      final reads = [
        rd('AA:BB:CC:00:00:01', tx: 0, rx: 0, up: 100, ip: '10.0.0.1'),
        rd('AA:BB:CC:00:00:02', tx: 0, rx: 0, up: 100, ip: '10.0.0.2'),
        rd('AA:BB:CC:00:00:03', tx: 0, rx: 0, up: 100, lat: 4, ip: '10.0.0.3'),
        rd('AA:BB:CC:00:00:04', tx: 0, rx: 0, up: 100),
      ];
      final s = FakeSession(canPing: true)
        ..script.add(reads)
        ..pings = {'10.0.0.1': const PingResult(avgMs: 7), '10.0.0.2': const PingResult(lost: true)};
      final c = make(s);
      await c.pulse();
      expect(s.pinged, ['10.0.0.1']);
      now = now.add(const Duration(seconds: 3));
      await c.pulse();
      expect(s.pinged, ['10.0.0.1', '10.0.0.2']);
      now = now.add(const Duration(seconds: 3));
      await c.pulse();
      expect(s.pinged.length, 2, reason: 'الثالث استجابته من جهازه، والرابع بلا عنوان، والأوّلان لم يحن أوانهما');
      final by = {for (final p in c.snapshot!.peers) p.mac.substring(15): p};
      expect(by['01']!.latencyMs, 7);
      expect(by['02']!.latencyLost, isTrue);
      expect(by['03']!.latencyMs, 4);
      expect(by['04']!.latencyMs, isNull);
      now = now.add(SectorFlowController.pingEvery);
      await c.pulse();
      expect(s.pinged.length, 3, reason: 'بعد المدّة يُعاد القياس');
      c.dispose();
    });

    test('عنوان البنغ من جلسة المشترك المطابق حين لا يعطيه السكتر (محطّة جسر)', () async {
      final s = FakeSession(canPing: true)
        ..script.add([rd('AA:BB:CC:00:00:01', tx: 0, rx: 0, up: 100)])
        ..pings = {'172.16.5.9': const PingResult(avgMs: 11)};
      final sub = Subscriber(username: 'u1', firstname: '', lastname: '', lastMac: 'AA:BB:CC:00:00:01', ipAddress: '172.16.5.9');
      final c = make(s, dir: FlowDirectory(macUsers: const {'aabbcc000001': 'u1'}, subs: {'u1': sub}));
      c.start();
      await pumpEventQueue();
      now = now.add(const Duration(seconds: 3));
      await c.pulse();
      expect(s.pinged, contains('172.16.5.9'));
      expect(c.snapshot!.peers.single.latencyMs, 11);
      expect(c.snapshot!.peers.single.title, 'u1');
      c.dispose();
    });

    test('الفصل: يُتابَع المفصول حتى يغيب ثمّ يرجع — ويُقال بعد كم ثانية', () async {
      final s = FakeSession()
        ..script.addAll([
          [rd('AA:BB:CC:00:00:01', tx: 0, rx: 0, up: 5000)],
          <FlowRead>[],
          [rd('AA:BB:CC:00:00:01', tx: 0, rx: 0, up: 4)],
        ]);
      final c = make(s);
      await c.pulse();
      final r = await c.kick(c.snapshot!.peers.single);
      expect(r.ok, isTrue);
      expect(s.kicked, ['AA:BB:CC:00:00:01']);
      expect(c.kickOf('aa:bb:cc:00:00:01')!.waiting, isTrue);
      now = now.add(const Duration(seconds: 3));
      await c.pulse();
      expect(c.kickOf('AA:BB:CC:00:00:01')!.gone, isTrue);
      now = now.add(const Duration(seconds: 97));
      await c.pulse();
      final k = c.kickOf('AA:BB:CC:00:00:01')!;
      expect(k.waiting, isFalse);
      expect(k.backAfterSec, 96, reason: 'مئة ثانية منذ الفصل ناقص ٤ ثوانٍ مدّة اتّصاله الجديد');
      now = now.add(const Duration(seconds: 60));
      await c.pulse();
      expect(c.kickOf('AA:BB:CC:00:00:01'), isNull, reason: 'الشارة تزول بعد مدّتها');
      c.dispose();
    });

    test('فصل مايكروتك: رجع قبل النبضة التالية (لم يُرَ غائباً) — يُعرف من مدّة اتّصاله الجديدة', () async {
      final s = FakeSession()
        ..script.addAll([
          [rd('AA:BB:CC:00:00:01', tx: 0, rx: 0, up: 77776)],
          [rd('AA:BB:CC:00:00:01', tx: 0, rx: 0, up: 2)],
        ]);
      final c = make(s);
      await c.pulse();
      await c.kick(c.snapshot!.peers.single);
      now = now.add(const Duration(seconds: 3));
      await c.pulse();
      expect(c.kickOf('AA:BB:CC:00:00:01')!.backAfterSec, 1);
      c.dispose();
    });

    test('الفصل بصفّ المتّصل كما هو الآن: معرّفه الجديد بعد ربطٍ جديد، ومن غادر الجدول لا يُرسل له أمر', () async {
      FlowRead row(String ref, int up) => FlowRead(
          mac: 'AA:BB:CC:00:00:01', txBytes: 0, rxBytes: 0, uptimeSec: up, kickRef: ref, table: MikrotikFlowSession.tables.first);
      final s = FakeSession()
        ..script.addAll([
          [row('*61', 9000)],
          [row('*1A3', 2)], // ربط من جديد والورقة مفتوحة على صفّه القديم
          <FlowRead>[],
        ]);
      final c = make(s);
      await c.pulse();
      final opened = c.snapshot!.peers.single; // ما تحمله الورقة
      now = now.add(const Duration(seconds: 3));
      await c.pulse();
      expect((await c.kick(opened)).ok, isTrue);
      expect(s.kickedRefs, ['*1A3'], reason: 'المعرّف من آخر لقطة لا من لحظة فتح الورقة');
      expect(c.kickOf('AA:BB:CC:00:00:01')!.uptimeBefore, 2);
      now = now.add(const Duration(seconds: 3));
      await c.pulse();
      final gone = await c.kick(opened);
      expect(gone.ok, isFalse);
      expect(gone.message, contains('لم يعد'));
      expect(s.kicked.length, 1, reason: 'لا أمر يُرسل لمتّصلٍ غادر الجدول');
      c.dispose();
    });

    test('مفصولٌ لم يرجع: تُنسى متابعته بعد ${SectorFlowController.kickWatchFor.inMinutes} دقائق (لا شارة أبديّة)', () async {
      final s = FakeSession()
        ..script.addAll([
          [rd('AA:BB:CC:00:00:01', tx: 0, rx: 0, up: 5000), rd('AA:BB:CC:00:00:02', tx: 0, rx: 0)],
          [rd('AA:BB:CC:00:00:02', tx: 0, rx: 0)],
        ]);
      final c = make(s);
      await c.pulse();
      // متّصلٌ بلا مدّة اتّصال معروفة وبقي ظاهراً ⇒ لا يُعرف أنّه ربط من جديد؛ وآخر غاب ولم يرجع
      await c.kick(c.snapshot!.peers.firstWhere((p) => p.mac.endsWith('02')));
      await c.kick(c.snapshot!.peers.firstWhere((p) => p.mac.endsWith('01')));
      now = now.add(const Duration(minutes: 9));
      await c.pulse();
      expect(c.kickOf('AA:BB:CC:00:00:01')!.gone, isTrue);
      expect(c.kickOf('AA:BB:CC:00:00:02')!.waiting, isTrue);
      now = now.add(const Duration(minutes: 2));
      await c.pulse();
      expect(c.kickOf('AA:BB:CC:00:00:01'), isNull);
      expect(c.kickOf('AA:BB:CC:00:00:02'), isNull);
      c.dispose();
    });

    test('فصلٌ فاشل لا يترك شارة؛ والفصل والنبضة لا يتداخلان على الاتّصال', () async {
      final s = FakeSession()
        ..script.add([rd('AA:BB:CC:00:00:01', tx: 0, rx: 0, up: 10)])
        ..kickResult = const KickResult.fail('رفض');
      final c = make(s);
      await c.pulse();
      expect((await c.kick(c.snapshot!.peers.single)).ok, isFalse);
      expect(c.kickOf('AA:BB:CC:00:00:01'), isNull);
      s.kickResult = const KickResult.ok();
      s.holdKick = Completer<void>();
      final k = c.kick(c.snapshot!.peers.single);
      await pumpEventQueue();
      final before = s.reads;
      final p = c.pulse();
      await pumpEventQueue();
      expect(s.reads, before, reason: 'النبضة تنتظر انتهاء أمر الفصل');
      s.holdKick!.complete();
      await k;
      await p;
      expect(s.reads, before + 1);
      c.dispose();
    });

    test('قراءةٌ تتعثّر: اللقطة الأخيرة تبقى (قديمة)، والجلسة تُعاد، وأربعٌ متتالية ⇒ توقّفٌ يُقال', () async {
      var opened = 0;
      final s = FakeSession()
        ..script.addAll([
          [rd('AA:BB:CC:00:00:01', tx: 0, rx: 0, up: 10)],
          FlowException('تعذّرت قراءة السكتر'),
        ]);
      final c = make(s, open: () async {
        opened += 1;
        return s;
      });
      await c.pulse();
      expect(c.stale, isFalse);
      await c.pulse();
      expect(c.stale, isTrue);
      expect(c.snapshot!.count, 1, reason: 'لا فراغ');
      expect(c.phase, FlowPhase.live);
      expect(c.error, 'تعذّرت قراءة السكتر');
      await c.pulse();
      expect(opened, 1);
      await c.pulse();
      expect(opened, 2, reason: 'بعد تعثّرين تُفتح جلسةٌ جديدة');
      await c.pulse();
      expect(c.phase, FlowPhase.failed);
      // إعادة المحاولة تبدأ من جديد وتنجح حين يعود السكتر
      s.script.add([rd('AA:BB:CC:00:00:01', tx: 5, rx: 5, up: 30)]);
      s.reads = s.script.length - 1;
      c.retry();
      await pumpEventQueue();
      expect(c.phase, FlowPhase.live);
      expect(c.stale, isFalse);
      c.dispose();
    });

    test('أوّل قراءة تعذّرت ⇒ توقّفٌ يُقال والاتّصال يُغلق (لا جلسة معلّقة على السكتر خلف «تعذّر»)', () async {
      final s = FakeSession()..script.add(FlowException('هذا الجهاز لا يحمل جدول متّصلين لاسلكيّين'));
      final c = make(s);
      await c.pulse();
      expect(c.phase, FlowPhase.failed);
      expect(c.error, contains('لا يحمل جدول'));
      expect(s.closed, isTrue);
      c.dispose();
    });

    test('تعذّر الفتح من أوّله ⇒ فشلٌ برسالته، بلا لقطة', () async {
      final c = make(FakeSession(), open: () async => throw FlowException('تعذّر الدخول إلى السكتر عبر SSH'));
      await c.pulse();
      expect(c.phase, FlowPhase.failed);
      expect(c.error, contains('SSH'));
      expect(c.snapshot, isNull);
      c.dispose();
    });
  });

  group('⛔ لا يُفصل سكتر الجهاز الصاعد', () {
    test('يوبيكويتي: «وضع التوزيع» لوضع AP وحده (mca-status wlanOpmode)', () {
      expect(UbntFlowSession.isApMode('deviceName=x,platform=Rocket M5,deviceIp=10.1.1.1\nwlanOpmode=ap\nfreq=5700\n'), isTrue);
      expect(UbntFlowSession.isApMode('firmwareVersion=WA.v8.7.25\nwlanOpmode=ap-ptmp-mixed\n'), isTrue);
      expect(UbntFlowSession.isApMode('wlanOpmode=sta\n'), isFalse);
      expect(UbntFlowSession.isApMode('firmwareVersion=x,wlanOpmode=sta-ptmp\n'), isFalse);
      expect(UbntFlowSession.isApMode('ash: mca-status: not found'), isFalse);
      expect(UbntFlowSession.isApMode(null), isFalse);
    });

    group('يوبيكويتي: فتح الجلسة', () {
      tearDown(UbntFlowSession.resetConnectForTest);

      /// جلسةٌ وهميّة: [mca] مخرج `mca-status`، و[accept] الأسماء التي يقبلها الجهاز، و[reachable] هل يفتح المنفذ.
      ({List<String> users, List<String> cmds, List<String> closed}) fake({String? mca, Set<String> accept = const {'ubnt'}, bool reachable = true}) {
        final users = <String>[];
        final cmds = <String>[];
        final closed = <String>[];
        UbntFlowSession.connect = ({required ip, required port, required user, required pass, required onFail}) async {
          users.add(user);
          if (!reachable) {
            onFail(false);
            return null;
          }
          if (!accept.contains(user)) {
            onFail(true);
            return null;
          }
          return (
            run: (String c) async {
              cmds.add(c);
              return c.startsWith('mca-status') ? mca : '[]';
            },
            close: () => closed.add(user),
          );
        };
        return (users: users, cmds: cmds, closed: closed);
      }

      test('وضع AP ⇒ جلسةٌ بالاسم المحفوظ، ومصافحةٌ واحدة', () async {
        final f = fake(mca: 'deviceName=x\nwlanOpmode=ap\n', accept: {'admin'});
        final s = await UbntFlowSession.open(ip: '10.0.0.2', user: 'admin', pass: 'p');
        expect(f.users, ['admin']);
        expect(f.cmds, ['mca-status 2>/dev/null']);
        expect(await s.read(), isEmpty);
        expect(f.closed, isEmpty);
        await s.close();
        expect(f.closed, ['admin']);
      });

      test('الاسم المحفوظ مرفوض ⇒ الأسماء الاحتياطيّة بالترتيب ثمّ يقف عند أوّل قبول', () async {
        final f = fake(mca: 'wlanOpmode=ap-ptmp-mixed\n', accept: {'ubnt'});
        await UbntFlowSession.open(ip: '10.0.0.2', user: 'tech', pass: 'p');
        expect(f.users, ['tech', 'ubnt']);
      });

      test('كلّ الأسماء مرفوضة ⇒ رسالة بيانات الدخول، بلا تكرار', () async {
        final f = fake(mca: 'wlanOpmode=ap\n', accept: {});
        await expectLater(UbntFlowSession.open(ip: '10.0.0.2', user: 'tech', pass: 'p'),
            throwsA(isA<FlowException>().having((e) => e.message, 'message', contains('بيانات الدخول'))));
        expect(f.users, ['tech', 'ubnt', 'admin', 'root']);
      });

      test('الجهاز مقطوع ⇒ محاولةٌ واحدة وحدها (لا مهلة لكلّ اسم)', () async {
        final f = fake(reachable: false);
        await expectLater(UbntFlowSession.open(ip: '10.0.0.2', user: 'tech', pass: 'p'),
            throwsA(isA<FlowException>().having((e) => e.message, 'message', contains('تعذّر الوصول'))));
        expect(f.users, ['tech']);
      });

      test('⛔ وضع المحطّة ⇒ تُغلق الجلسة ويُرفض (قائمته سكتره الصاعد)', () async {
        final f = fake(mca: 'firmwareVersion=x\nwlanOpmode=sta\n');
        await expectLater(UbntFlowSession.open(ip: '10.0.0.2', user: 'ubnt', pass: 'p'),
            throwsA(isA<FlowException>().having((e) => e.message, 'message', contains('ليس بوضع AP'))));
        expect(f.closed, ['ubnt']);
        expect(f.cmds, ['mca-status 2>/dev/null'], reason: 'لا wstalist ولا أيّ أمرٍ بعد الرفض');
      });

      test('⛔ mca-status لم يُجب ⇒ يُرفض (لا يُفترض AP)', () async {
        final f = fake(mca: null);
        await expectLater(UbntFlowSession.open(ip: '10.0.0.2', user: 'ubnt', pass: 'p'), throwsA(isA<FlowException>()));
        expect(f.closed, ['ubnt']);
      });
    });

    test('مايكروتك بوضع المحطّة: صفّ سكتره (ap=true) ليس متّصلاً عليه — لا يُعرض ولا يُفصل', () async {
      final uplink = rosRow(id: '*5', mac: 'AA:BB:CC:00:00:99')..['ap'] = 'true';
      final s = MikrotikFlowSession(FakeChannel((w) async {
        if (w.first == '/interface/wireless/registration-table/print') return [uplink];
        throw MikrotikBinaryException('no such command');
      }));
      expect(await s.read(), isEmpty);
      final mixed = MikrotikFlowSession(FakeChannel((w) async {
        if (w.first == '/interface/wireless/registration-table/print') return [uplink, rosRow()];
        throw MikrotikBinaryException('no such command');
      }));
      expect((await mixed.read()).single.mac, 'AA:BB:CC:00:00:01');
    });
  });
}
