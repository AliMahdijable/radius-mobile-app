import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/main_traffic_api.dart';
import 'package:rad_mysvcs/api/mikrotik_api.dart' show MikrotikException;
import 'package:rad_mysvcs/api/mikrotik_binary_api.dart' show MikrotikBinaryException;
import 'package:rad_mysvcs/api/routeros_channel.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart' show SheetFooterBar;
import 'package:rad_mysvcs/screens/main_traffic/main_server_sheet.dart';
import 'package:rad_mysvcs/screens/main_traffic/main_traffic_card.dart';
import 'package:rad_mysvcs/screens/main_traffic/main_traffic_chart.dart';
import 'package:rad_mysvcs/screens/main_traffic/main_traffic_store.dart';
import 'package:rad_mysvcs/screens/main_traffic/main_traffic_text.dart';
import 'package:rad_mysvcs/services/main_traffic_installer.dart';
import 'package:rad_mysvcs/services/main_traffic_live.dart';
import 'package:rad_mysvcs/services/vpn_now.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// «حركة المرور» — القراءة اللحظيّة (٢٥ ديسمبر). المالك: «كارت الترفك ليس لحضي قراءاته وتتاخر كلش… وكذلك من ينقر الا ينقر اكثر من
/// مره… اريد مراقبه لحضيه ان كان ع البرج نفسه وحتى ان كان خارج برج ع vpn» + «والكراف مينرسم اصلا فقط نقطه ثابته».
/// قناة السيرفر هنا وهميّة تردّ `monitor-traffic` بما يُكتب لها؛ والساعة بيد الاختبار.

/// قناة السيرفر الحيّة: كلّ نبضةٍ معدّلها التالي؛ null ⇒ القناة تنقطع.
class LiveCh implements RouterOsChannel {
  LiveCh(this.rates, {this.via = 'API'});
  final List<(int, int)?> rates;
  @override
  final String via;
  final List<List<String>> log = [];
  int i = 0;
  bool closed = false;

  @override
  Future<void> open() async {}

  @override
  Future<List<Map<String, String>>> query(List<String> words, {bool debugLog = false}) async {
    if (closed) throw const SocketException('closed');
    log.add(words);
    final r = rates[i < rates.length ? i : rates.length - 1];
    i += 1;
    if (r == null) throw const SocketException('Connection reset by peer');
    return [
      {'name': 'sfp-sfpplus1', 'rx-bits-per-second': '${r.$1}', 'tx-bits-per-second': '${r.$2}'}
    ];
  }

  @override
  Future<void> close() async => closed = true;
}

/// قناةٌ تردّ نبضةً واحدة ثمّ تعلق بلا ردّ (سيرفرٌ انطفأ والاتّصال لم يُغلق) حتى [release].
class HangCh implements RouterOsChannel {
  HangCh(this.first);
  final (int, int) first;
  final Completer<void> _hang = Completer<void>();
  int n = 0;
  bool closed = false;

  void release() {
    if (!_hang.isCompleted) _hang.complete();
  }

  @override
  String get via => 'API';

  @override
  Future<void> open() async {}

  @override
  Future<List<Map<String, String>>> query(List<String> words, {bool debugLog = false}) async {
    n += 1;
    if (n > 1) {
      await _hang.future;
      throw const SocketException('closed');
    }
    return [
      {'name': 'sfp-sfpplus1', 'rx-bits-per-second': '${first.$1}', 'tx-bits-per-second': '${first.$2}'}
    ];
  }

  @override
  Future<void> close() async => closed = true;
}

/// سيرفرٌ لورقة الاختيار: مركّز PPPoE (جلسات مشتركين dynamic) — القراءة الأولى تنتظر [gate] إن وُضع.
class ScanCh implements RouterOsChannel {
  ScanCh({this.gate, this.failSecond = false});
  final Completer<void>? gate;

  /// القراءة الثانية (المعدّلات) تنقطع
  final bool failSecond;
  final List<List<String>> log = [];
  int ifaceReads = 0;
  bool closed = false;

  @override
  String get via => 'API';

  @override
  Future<void> open() async {}

  @override
  Future<List<Map<String, String>>> query(List<String> words, {bool debugLog = false}) async {
    log.add(words);
    switch (words.first) {
      case '/system/resource/print':
        return [
          {'version': '7.20.6 (stable)'}
        ];
      case '/interface/print':
        ifaceReads += 1;
        if (ifaceReads == 1 && gate != null) await gate!.future;
        if (ifaceReads == 2 && failSecond) throw const SocketException('Connection reset by peer');
        final k = ifaceReads == 1 ? 0 : 1;
        return [
          {'name': 'combo1', 'type': 'ether', 'running': 'true', 'disabled': 'false', 'dynamic': 'false', 'rx-byte': '${k * 67000000}', 'tx-byte': '${k * 9500000}'},
          {'name': 'bridge-lan', 'type': 'bridge', 'running': 'true', 'disabled': 'false', 'rx-byte': '${k * 9000000}', 'tx-byte': '${k * 66000000}'},
          // قناةٌ لا تعرف الاستعلام (الويب) تعيد جلسات المشتركين أيضاً — تُترك هنا
          {'name': '<pppoe-sub1>', 'type': 'pppoe-in', 'running': 'true', 'disabled': 'false', 'dynamic': 'true', 'rx-byte': '${k * 99000000}', 'tx-byte': '0'},
        ];
      case '/ip/route/print':
        return [
          {'dst-address': '0.0.0.0/0', 'gateway': '100.64.0.1', 'immediate-gw': '100.64.0.1%combo1', 'active': 'true'},
        ];
    }
    return const [];
  }

  @override
  Future<void> close() async => closed = true;
}

const _day = 1797800400000; // منتصف ليل بغداد ٢١ ديسمبر
int _m(int min) => _day + min * 60000;

const _dev = MtServerCandidate(id: 1514, name: 'سيرفر التوزيع', ip: '10.0.0.1', type: 'switch', model: 'CCR1009-7G-1C-1S+', protocol: 'api', hasCreds: true);

Map<String, dynamic> statusJson({Map<String, dynamic>? config}) => {
      'available': true,
      'can_edit': true,
      'config': config,
      'candidates': [
        {'id': 1514, 'name': 'سيرفر التوزيع', 'ip': '10.0.0.1', 'type': 'switch', 'model': 'CCR1009-7G-1C-1S+', 'protocol': 'api', 'has_creds': true},
        {'id': 1009, 'name': 'Sector(9)', 'ip': '10.0.0.9', 'type': 'sector', 'model': 'BaseBox 5', 'protocol': 'api', 'has_creds': true},
      ],
      'min_version': '6.43',
    };

Map<String, dynamic> cfgJson({bool fresh = true, bool reading = true, int? lastAt, int? installed}) => {
      'device_id': 1514,
      'device_name': 'سيرفر التوزيع',
      'device_model': 'CCR1009-7G-1C-1S+',
      'device_missing': false,
      'iface': 'sfp-sfpplus1',
      'method': 'push',
      'state': reading ? 'active' : 'pending',
      'installed_ms': installed,
      'last': reading ? {'rx_bps': 268000000, 'tx_bps': 38000000, 'at_ms': lastAt ?? _m(1380)} : null,
      'fresh': fresh,
      'push_ms': null,
      'no_iface': false,
      'version': '7.20.6',
      'today': {
        'from_ms': _day,
        'samples': reading ? 1300 : 0,
        'coverage': reading ? 0.94 : 0,
        'series': reading ? [for (var i = 0; i < 24; i++) {'t_ms': _m(i * 60), 'rx_bps': (100 + (i * 9)) * 1000000, 'tx_bps': (14 + i) * 1000000}] : [],
        'max': reading ? {'bps': 303000000, 'at_ms': _m(21 * 60 + 10)} : null,
        'min': reading ? {'bps': 38000000, 'at_ms': _m(5 * 60 + 40)} : null,
        'avg_bps': reading ? 166000000 : null,
        'rx_bytes': reading ? 1700000000000 : 0,
        'tx_bytes': reading ? 230000000000 : 0,
      },
    };

void main() {
  late int clock;

  /// الساعة والمؤقّتات معاً
  Future<void> tick(WidgetTester t, Duration d) async {
    clock += d.inMilliseconds;
    await t.pump(d);
  }

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    clock = _m(1381);
    MainTrafficStore.reset();
    MainTrafficLive.debugReset();
    MainTrafficLive.nowMs = () => clock;
    MtTrafficPanel.nowMs = () => clock;
    MainTrafficLive.credsOf = (id) async => const {'user': 'u', 'pass': 'p'};
    MainTrafficLive.vpnOffer = () async => false;
    MainTrafficLive.pipedNow = (_) => false;
  });

  tearDown(() {
    MainTrafficLive.debugReset();
    if (VpnNow.mode.value) VpnNow.mode.value = false;
  });

  group('القراءة اللحظيّة', () {
    testWidgets('قناةٌ واحدة ونبضةٌ كلّ ثانية: monitor-traffic للمنفذ وحده، والعيّنات تتراكم؛ آخر ناظر يغادر ⇒ تُغلق', (t) async {
      final ch = LiveCh([(268000000, 38000000), (270000000, 39000000), (300000000, 41000000)]);
      var opens = 0;
      final asked = <Object?>[];
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async {
        opens += 1;
        asked.addAll([ip, protocol, creds['user']]);
        return ch;
      };
      final owner = Object();
      MainTrafficLive.attach(owner, device: _dev, iface: 'sfp-sfpplus1');
      // النداء نفسه لا يبلّغ أحداً (يُنادى من initState)
      expect(MainTrafficLive.state.value.phase, MtLivePhase.idle);
      await tick(t, Duration.zero);
      expect(MainTrafficLive.state.value.phase, MtLivePhase.live);
      expect(MainTrafficLive.state.value.samples.length, 1);
      await tick(t, const Duration(seconds: 1));
      await tick(t, const Duration(seconds: 1));
      final s = MainTrafficLive.state.value;
      expect(s.samples.map((x) => x.rx), [268000000, 270000000, 300000000]);
      expect(s.samples.map((x) => x.tx), [38000000, 39000000, 41000000]);
      expect(s.samples.last.atMs, clock);
      expect(s.liveAt(clock), isTrue);
      expect(s.viaVpn, isFalse);
      expect(opens, 1, reason: 'دخولٌ واحد لكلّ النبضات');
      expect(asked, ['10.0.0.1', 'api', 'u'], reason: 'جهاز «الأجهزة» باعتماداته');
      expect(ch.log.length, 3);
      expect(ch.log.every((w) => w.join(' ') == '/interface/monitor-traffic =interface=sfp-sfpplus1 =once='), isTrue);
      MainTrafficLive.detach(owner);
      await tick(t, Duration.zero);
      expect(ch.closed, isTrue);
      expect(MainTrafficLive.state.value.phase, MtLivePhase.idle);
      expect(MainTrafficLive.state.value.samples, isEmpty);
      await tick(t, const Duration(seconds: 5));
      expect(ch.log.length, 3, reason: 'لا نبضة بعد المغادرة');
    });

    testWidgets('عبر ممرّ الـVPN: نبضةٌ كلّ ثانيتين والحال تقول الطريق', (t) async {
      final ch = LiveCh([(10, 1), (20, 2), (30, 3)]);
      MainTrafficLive.pipedNow = (ip) => ip == '10.0.0.1';
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async => ch;
      final owner = Object();
      MainTrafficLive.attach(owner, device: _dev, iface: 'sfp-sfpplus1');
      await tick(t, Duration.zero);
      expect(MainTrafficLive.state.value.viaVpn, isTrue);
      await tick(t, const Duration(seconds: 1));
      expect(MainTrafficLive.state.value.samples.length, 1);
      await tick(t, const Duration(seconds: 1));
      expect(MainTrafficLive.state.value.samples.length, 2);
      MainTrafficLive.detach(owner);
      await tick(t, Duration.zero);
    });

    testWidgets('انقطعت قناةٌ كانت تقرأ (عاد التطبيق من الخلفيّة): فتحٌ فوريّ واحد — عادت ⇒ «مباشر» لم تسقط ولا تلميح «لا يصل»', (t) async {
      final a = LiveCh([(100, 10), null]);
      final b = LiveCh([(500, 50)]);
      final chans = [a, b];
      var opens = 0;
      final phases = <MtLivePhase>[];
      final lives = <bool>[];
      void seen() {
        phases.add(MainTrafficLive.state.value.phase);
        lives.add(MainTrafficLive.state.value.liveAt(clock));
      }

      MainTrafficLive.state.addListener(seen);
      addTearDown(() => MainTrafficLive.state.removeListener(seen));
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async => chans[opens++];
      final owner = Object();
      MainTrafficLive.attach(owner, device: _dev, iface: 'sfp-sfpplus1');
      await tick(t, Duration.zero);
      expect(MainTrafficLive.state.value.liveAt(clock), isTrue);
      await tick(t, const Duration(seconds: 1));
      // النبضة انقطعت: القناة القديمة أُغلقت، والعيّنة الطازجة ما زالت «مباشر» ريثما يُعاد الفتح
      expect(a.closed, isTrue);
      expect(MainTrafficLive.state.value.liveAt(clock), isTrue);
      await tick(t, Duration.zero);
      expect(opens, 2, reason: 'فتحٌ فوريّ — لا انتظار ثلاث ثوانٍ');
      expect(MainTrafficLive.state.value.phase, MtLivePhase.live);
      expect(MainTrafficLive.state.value.last!.rx, 500);
      expect(phases, isNot(contains(MtLivePhase.unreachable)), reason: 'لم يُقل «لا يصل» لانقطاعٍ عاد من فوره');
      // وفي كلّ حالٍ بُلّغت بعد أوّل عيّنة (ومنها connecting أثناء إعادة الفتح) القراءة «مباشر» — البطاقة لا تتقلّب لمعدّل الدقيقة لحظةً
      expect(phases.where((p) => p == MtLivePhase.connecting).length, greaterThanOrEqualTo(2));
      expect(lives.skipWhile((x) => !x), everyElement(isTrue));
      MainTrafficLive.detach(owner);
      await tick(t, Duration.zero);
      expect(b.closed, isTrue);
    });

    testWidgets('انقطعت والفتح الفوريّ فشل ⇒ لا «مباشر»، ثمّ قناةٌ جديدة بعد المهلة وتعود', (t) async {
      final a = LiveCh([(100, 10), null]);
      final c = LiveCh([(500, 50)]);
      var opens = 0;
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async {
        opens += 1;
        if (opens == 1) return a;
        if (opens == 2) throw MikrotikException('انتهت المهلة');
        return c;
      };
      final owner = Object();
      MainTrafficLive.attach(owner, device: _dev, iface: 'sfp-sfpplus1');
      await tick(t, Duration.zero);
      await tick(t, const Duration(seconds: 1));
      await tick(t, Duration.zero);
      expect(opens, 2);
      expect(MainTrafficLive.state.value.phase, MtLivePhase.unreachable);
      expect(MainTrafficLive.state.value.liveAt(clock), isFalse);
      await tick(t, const Duration(seconds: 2));
      expect(opens, 2, reason: 'الإعادة بعد ثلاث ثوانٍ لا قبلها');
      await tick(t, const Duration(seconds: 1));
      expect(opens, 3);
      expect(MainTrafficLive.state.value.phase, MtLivePhase.live);
      expect(MainTrafficLive.state.value.last!.rx, 500);
      // وانقطاعٌ ثانٍ بعد العودة له فتحه الفوريّ من جديد (العدّاد يُصفَّر بكلّ عيّنةٍ تصل)
      MainTrafficLive.detach(owner);
      await tick(t, Duration.zero);
      expect(c.closed, isTrue);
    });

    testWidgets('قناةٌ علقت بلا ردّ: العيّنة القديمة لا تُعرض «مباشر»', (t) async {
      final ch = LiveCh([(100, 10)]);
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async => ch;
      final owner = Object();
      MainTrafficLive.attach(owner, device: _dev, iface: 'sfp-sfpplus1');
      await tick(t, Duration.zero);
      final s = MainTrafficLive.state.value;
      expect(s.liveAt(clock + 6000), isTrue);
      expect(s.liveAt(clock + 6001), isFalse);
      MainTrafficLive.detach(owner);
      await tick(t, Duration.zero);
    });

    testWidgets('السيرفر رفض بيانات الدخول ⇒ denied بلا إعادة (لا محاولاتٌ خاطئة تتراكم)', (t) async {
      var opens = 0;
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async {
        opens += 1;
        throw MikrotikBinaryException('اسم المستخدم أو كلمة المرور خاطئة', code: 'auth');
      };
      final owner = Object();
      MainTrafficLive.attach(owner, device: _dev, iface: 'sfp-sfpplus1');
      await tick(t, Duration.zero);
      expect(MainTrafficLive.state.value.phase, MtLivePhase.denied);
      await tick(t, const Duration(minutes: 2));
      expect(opens, 1);
      MainTrafficLive.detach(owner);
      await tick(t, Duration.zero);
    });

    testWidgets('SSH وحده أو SNMP ⇒ unsupported بلا إعادة (monitor-traffic يحتاج API أو الويب)', (t) async {
      final ssh = LiveCh([(1, 1)], via: 'SSH');
      var opens = 0;
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async {
        opens += 1;
        return ssh;
      };
      final owner = Object();
      MainTrafficLive.attach(owner, device: _dev, iface: 'sfp-sfpplus1');
      await tick(t, Duration.zero);
      expect(MainTrafficLive.state.value.phase, MtLivePhase.unsupported);
      expect(ssh.closed, isTrue);
      expect(ssh.log, isEmpty);
      await tick(t, const Duration(minutes: 1));
      expect(opens, 1);
      MainTrafficLive.detach(owner);
      await tick(t, Duration.zero);
      // SNMP: لا تُفتح قناةٌ أصلاً
      const snmp = MtServerCandidate(id: 9, name: 's', ip: '10.0.0.9', protocol: 'snmp', hasCreds: true);
      MainTrafficLive.attach(owner, device: snmp, iface: 'ether1');
      await tick(t, Duration.zero);
      expect(MainTrafficLive.state.value.phase, MtLivePhase.unsupported);
      expect(opens, 1);
      MainTrafficLive.detach(owner);
      await tick(t, Duration.zero);
    });

    testWidgets('لا أحد يرى البطاقة: لا نبضات، والقناة تُغلق بعد عشر ثوانٍ؛ عاد ⇒ تُفتح من جديد', (t) async {
      final a = LiveCh([(100, 10)]);
      final b = LiveCh([(200, 20)]);
      final chans = [a, b];
      var opens = 0;
      var visible = true;
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async => chans[opens++];
      final owner = Object();
      MainTrafficLive.attach(owner, device: _dev, iface: 'sfp-sfpplus1', visible: () => visible);
      await tick(t, Duration.zero);
      expect(a.log.length, 1);
      visible = false;
      for (var i = 0; i < 5; i++) {
        await tick(t, const Duration(seconds: 1));
      }
      expect(a.log.length, 1, reason: 'لا نبضة والبطاقة لا تُرى');
      expect(a.closed, isFalse, reason: 'غيابٌ قصير (تبويبٌ ورجوع) لا يعيد الدخول');
      for (var i = 0; i < 7; i++) {
        await tick(t, const Duration(seconds: 1));
      }
      expect(a.closed, isTrue);
      expect(MainTrafficLive.state.value.phase, MtLivePhase.idle);
      visible = true;
      await tick(t, const Duration(seconds: 1));
      expect(opens, 2);
      expect(MainTrafficLive.state.value.phase, MtLivePhase.live);
      expect(MainTrafficLive.state.value.last!.rx, 200);
      MainTrafficLive.detach(owner);
      await tick(t, Duration.zero);
    });

    testWidgets('ناظران لمنفذٍ واحد ⇒ قناةٌ واحدة تبقى حتى يغادر الأخير', (t) async {
      final ch = LiveCh([(100, 10)]);
      var opens = 0;
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async {
        opens += 1;
        return ch;
      };
      final o1 = Object();
      final o2 = Object();
      MainTrafficLive.attach(o1, device: _dev, iface: 'sfp-sfpplus1');
      MainTrafficLive.attach(o2, device: _dev, iface: 'sfp-sfpplus1');
      await tick(t, Duration.zero);
      MainTrafficLive.detach(o1);
      await tick(t, const Duration(seconds: 1));
      expect(ch.closed, isFalse);
      expect(MainTrafficLive.state.value.samples.length, 2);
      expect(opens, 1);
      MainTrafficLive.detach(o2);
      await tick(t, Duration.zero);
      expect(ch.closed, isTrue);
    });

    testWidgets('تبدّل «وضع VPN» ⇒ قناةٌ جديدة على الطريق الجديد فوراً', (t) async {
      final a = LiveCh([(100, 10)]);
      final b = LiveCh([(300, 30)]);
      final chans = [a, b];
      var opens = 0;
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async => chans[opens++];
      MainTrafficLive.pipedNow = (_) => VpnNow.mode.value;
      final owner = Object();
      MainTrafficLive.attach(owner, device: _dev, iface: 'sfp-sfpplus1');
      await tick(t, Duration.zero);
      expect(MainTrafficLive.state.value.viaVpn, isFalse);
      VpnNow.mode.value = true;
      await tick(t, Duration.zero);
      expect(a.closed, isTrue);
      expect(opens, 2);
      expect(MainTrafficLive.state.value.viaVpn, isTrue);
      expect(MainTrafficLive.state.value.last!.rx, 300);
      MainTrafficLive.detach(owner);
      await tick(t, Duration.zero);
    });

    testWidgets('التطبيق لا يصل السيرفر ولصفحته طريق VPN ⇒ الحال تعرض «اقرأ عبر VPN»', (t) async {
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async => throw MikrotikException('انتهت المهلة');
      MainTrafficLive.vpnOffer = () async => true;
      final owner = Object();
      MainTrafficLive.attach(owner, device: _dev, iface: 'sfp-sfpplus1');
      await tick(t, Duration.zero);
      expect(MainTrafficLive.state.value.phase, MtLivePhase.unreachable);
      expect(MainTrafficLive.state.value.canVpn, isTrue);
      MainTrafficLive.detach(owner);
      await tick(t, Duration.zero);
    });
  });

  group('الرسمة', () {
    MtToday day(List<int> mins) => MtToday(fromMs: _day, samples: mins.length, series: [for (final m in mins) MtPoint(tMs: _m(m), rx: 1, tx: 1)]);

    test('محور اليوم: من منتصف الليل — إلّا إن بدأت القراءات بعده بأكثر من ساعة فمن ساعتها (بلاغ المالك: «نقطه ثابته»)', () {
      // سيرفرٌ أُضيف 16:05 (خانات ٥ دقائق): المحور من 16:00
      final late = day([965, 970, 975]);
      expect(MtChartPainter.axisStart(late), _m(960));
      expect(MtChartPainter.axisStart(day([0, 5, 10])), _day);
      expect(MtChartPainter.axisStart(day([55])), _day, reason: 'ضمن الساعة الأولى يبقى اليوم كاملاً');
      expect(MtChartPainter.axisStart(day([61])), _m(60));
      expect(MtChartPainter.axisStart(const MtToday(fromMs: _day)), _day);
      // عشر دقائق عند 16:15 على عرض 330: المحور القديم (من منتصف الليل) ~٣ بكسل = نقطة؛ الجديد ثلث العرض
      const w = 330.0;
      final now = _m(975);
      expect((_m(975) - _m(965)) / (now - _day) * w, lessThan(4));
      final (start, span) = MtChartPainter.axisRange(late, now);
      expect(span, MtChartPainter.minSpanMs, reason: 'نصف ساعةٍ على الأقلّ');
      expect(start + span, now, reason: 'المحور ينتهي بالآن: آخر نقطةٍ عند «الآن» لا وسط الرسمة');
      expect((_m(975) - _m(965)) / span * w, closeTo(110, 0.5));
      // بعد ساعةٍ وربع: من 16:00 (لا مدّ إلى الوراء) إلى الآن
      final (s2, n2) = MtChartPainter.axisRange(day([965, 1040]), _m(1040));
      expect(s2, _m(960));
      expect(s2 + n2, _m(1040));
      // واليوم الكامل كما كان: من منتصف الليل
      final (s3, n3) = MtChartPainter.axisRange(day([0, 600, 1380]), _m(1381));
      expect(s3, _day);
      expect(n3, _m(1381) - _day);
      // سيرفرٌ قديم (أوّل قراءةٍ له قبل اليوم) انقطع حتى 09:00: المحور من منتصف الليل والانقطاع فراغٌ يُرى — لا يُخفى بتقصير المحور
      final outage = day([540, 545, 700]);
      expect(MtChartPainter.axisStart(outage, firstEverMs: _day - 86400000), _day);
      expect(MtChartPainter.axisStart(outage, firstEverMs: _m(540)), _m(540), reason: 'أُضيف اليوم 09:00');
      expect(MtChartPainter.axisStart(outage), _m(540), reason: 'خادمٌ لا يرسل first_ms: كالمضاف اليوم');
      final (s4, n4) = MtChartPainter.axisRange(outage, _m(700), firstEverMs: _day - 86400000);
      expect([s4, s4 + n4], [_day, _m(700)]);
    });

    test('علامات وقت رسمة اليوم: ربع ساعة لنصف الساعة الأولى ثمّ تتباعد — واليوم الكامل كلّ ستّ ساعات', () {
      int step(int minutes) => MtChartPainter.labelStepMin(minutes * 60000);
      expect([step(30), step(45), step(46), step(120), step(121), step(240), step(241), step(480), step(481), step(720), step(721), step(1440)],
          [15, 15, 30, 30, 60, 60, 120, 120, 180, 180, 360, 360]);
    });

    test('الرسمة الحيّة: النافذة عشرون ثانيةً أوّلاً وتطول مع القراءة حتى دقيقتين ثمّ تنزلق (لا نقطة عند الحافّة تنتظر دقيقتين)', () {
      const win = 120000;
      List<MtLiveSample> since(int firstAgoMs, int now) => [MtLiveSample(atMs: now - firstAgoMs, rx: 1, tx: 1), MtLiveSample(atMs: now, rx: 1, tx: 1)];
      const now = 10000000;
      expect(MtLiveChart.spanFor(since(3000, now), now, win), 20000, reason: 'ثلاث ثوانٍ من القراءة = سُبع العرض لا 2٪');
      expect(MtLiveChart.spanFor(since(20000, now), now, win), 20000);
      expect(MtLiveChart.spanFor(since(47000, now), now, win), 47000, reason: 'بعدها الخطّ يملأ العرض والنافذة تطول');
      expect(MtLiveChart.spanFor(since(120000, now), now, win), win);
      // عيّنةٌ أقدم من النافذة لا تُحسب: الأقدم ضمنها هو البداية
      expect(
          MtLiveChart.spanFor(const [MtLiveSample(atMs: now - 125000, rx: 1, tx: 1), MtLiveSample(atMs: now - 90000, rx: 1, tx: 1)], now, win), 90000);
      expect(MtLiveChart.spanFor(const [], now, win), 20000);
      expect(MtLiveChart.agoWord(20000), 'قبل 20 ثانية');
      expect(MtLiveChart.agoWord(30000), 'قبل 30 ثانية');
      expect(MtLiveChart.agoWord(47000), 'قبل 45 ثانية');
      expect(MtLiveChart.agoWord(58000), 'قبل دقيقة');
      expect(MtLiveChart.agoWord(75000), 'قبل دقيقة');
      expect(MtLiveChart.agoWord(120000), 'قبل دقيقتين');
    });

    test('السطر الصادق: سيرفرٌ أُضيف اليوم ⇒ «القراءة منذ 16:05» لا «قُرئ 1٪ من اليوم» — وما فات بعدها بنسبته', () {
      MtToday t(List<int> mins, int samples, {double coverage = 0.01}) =>
          MtToday(fromMs: _day, samples: samples, coverage: coverage, series: [for (final m in mins) MtPoint(tMs: _m(m), rx: 1, tx: 1)]);
      // أُضيف 16:05 والآن 16:15: عشر دقائق مقروءة من إحدى عشرة
      expect(MtText.coverage(t([965, 970, 975], 10), _m(975)), 'القراءة منذ 16:05');
      // بعد ثلاث ساعات وقد فاتت ساعة
      expect(MtText.coverage(t([965, 1145], 120), _m(1145)), 'قُرئ 66٪ منذ 16:05');
      // يومٌ من منتصف الليل: النسبة من اليوم كما كانت، والكامل لا يقول شيئاً
      expect(MtText.coverage(t([0, 600], 480, coverage: 0.8), _m(600)), 'قُرئ 80٪ من اليوم');
      expect(MtText.coverage(t([0, 600], 600, coverage: 0.99), _m(600)), isNull);
      // ضمن الساعة الأولى يبقى «من اليوم»
      expect(MtText.coverage(t([40, 100], 30, coverage: 0.3), _m(100)), 'قُرئ 30٪ من اليوم');
      expect(MtText.coverage(const MtToday(fromMs: _day, coverage: 0), _m(100)), 'قُرئ 0٪ من اليوم');
      // سيرفرٌ قديم انقطع صباحاً: نسبته من اليوم (انقطاعٌ يُقال) لا «القراءة منذ»
      expect(MtText.coverage(t([540, 700], 160, coverage: 0.23), _m(700), firstEverMs: _day - 86400000), 'قُرئ 23٪ من اليوم');
      expect(MtText.coverage(t([540, 700], 160, coverage: 0.23), _m(700), firstEverMs: _m(540)), 'القراءة منذ 09:00');
    });

    test('الرسمة الحيّة: فجوةٌ أطول من ثلاث نبضات (وخمس ثوانٍ على الأقلّ) تقطع الخطّ', () {
      List<MtLiveSample> every(int ms, int n) => [for (var i = 0; i < n; i++) MtLiveSample(atMs: i * ms, rx: 1, tx: 1)];
      expect(MtLiveChartPainter.gapMs(every(1000, 30)), 5000);
      expect(MtLiveChartPainter.gapMs(every(2000, 30)), 6000);
      expect(MtLiveChartPainter.gapMs(every(1000, 2)), 5000);
    });
  });

  group('البطاقة', () {
    Future<void> pumpCard(WidgetTester t, MainTrafficStatus s, {double width = 400, double scale = 1.0, Widget? child}) async {
      MainTrafficStore.fetch = () async => s;
      if (child != null) MainTrafficStore.status.value = s;
      t.view.physicalSize = Size(width, 1800);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: Size(width, 1800), textScaler: TextScaler.linear(scale)),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(16), child: child ?? const MainTrafficCard()))),
          ),
        ),
      ));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      await t.pump();
    }

    Future<void> done(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(Duration.zero);
    }

    testWidgets('لحظيّة: «مباشر»، والأرقام من السيرفر نفسه تتبدّل كلّ ثانية، ورسمة «الآن» — و«اليوم» بنقرة، وإغلاق البطاقة يغلق القناة', (t) async {
      final ch = LiveCh([(512000000, 44000000), (498000000, 47500000), (530000000, 45000000)]);
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async => ch;
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson(config: cfgJson())));
      expect(find.text('مباشر'), findsOneWidget);
      expect(find.text('512'), findsOneWidget);
      expect(find.text('44.0'), findsOneWidget);
      expect(find.text('268'), findsNothing, reason: 'معدّل الدقيقة لا يُعرض والقراءة اللحظيّة تصل');
      expect(find.byKey(const ValueKey('mt-live-chart')), findsOneWidget);
      expect(find.byType(MtChart), findsNothing);
      expect(find.byKey(const ValueKey('mt-live-hint')), findsNothing);
      await tick(t, const Duration(seconds: 1));
      expect(find.text('498'), findsOneWidget);
      expect(find.text('47.5'), findsOneWidget);
      await tick(t, const Duration(seconds: 1));
      expect(find.text('530'), findsOneWidget);
      // خلاصة اليوم من بلاغ الدقيقة كما هي
      expect(find.byKey(const ValueKey('mt-max')), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-volume')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('mt-tab-day')));
      await t.pump();
      expect(find.byType(MtChart), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-live-chart')), findsNothing);
      await t.tap(find.byKey(const ValueKey('mt-tab-live')));
      await t.pump();
      expect(find.byKey(const ValueKey('mt-live-chart')), findsOneWidget);
      expect(t.takeException(), isNull);
      await done(t);
      expect(ch.closed, isTrue);
    });

    testWidgets('قناةٌ علقت بلا ردّ: «مباشر» تسقط بعد ستّ ثوانٍ والبطاقة تعرض معدّل الدقيقة — لا تنتظر مهلة القناة ولا تحديث الدقيقة', (t) async {
      final ch = HangCh((512000000, 44000000));
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async => ch;
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson(config: cfgJson())));
      expect(find.text('مباشر'), findsOneWidget);
      expect(find.text('512'), findsOneWidget);
      // النبضة الثانية بلا ردّ
      for (var i = 0; i < 6; i++) {
        await tick(t, const Duration(seconds: 1));
      }
      expect(find.text('مباشر'), findsOneWidget, reason: 'ضمن ستّ ثوانٍ العيّنة طازجة');
      await tick(t, const Duration(seconds: 1));
      await tick(t, const Duration(milliseconds: 400));
      expect(find.text('مباشر'), findsNothing, reason: 'رقمٌ عمره سبع ثوانٍ ليس «مباشر»');
      expect(find.text('512'), findsNothing);
      expect(find.text('268'), findsOneWidget, reason: 'معدّل آخر دقيقة من الخادم');
      ch.release();
      await done(t);
    });

    testWidgets('عبر VPN: سطر السيرفر يقول الطريق', (t) async {
      MainTrafficLive.pipedNow = (_) => true;
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async => LiveCh([(512000000, 44000000)]);
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson(config: cfgJson())));
      expect(find.text('مباشر'), findsOneWidget);
      expect(find.textContaining('عبر VPN'), findsOneWidget);
      await done(t);
    });

    testWidgets('أُضيف للتوّ ولم يصل بلاغ الدقيقة: الأرقام اللحظيّة تظهر فوراً (لا انتظار دقيقتين) ورسمة «الآن» وحدها', (t) async {
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async => LiveCh([(274000000, 19500000)]);
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson(config: cfgJson(reading: false, fresh: false, installed: _m(1380)))));
      expect(find.text('مباشر'), findsOneWidget);
      expect(find.text('274'), findsOneWidget);
      expect(find.text('ننتظر أوّل قراءة'), findsNothing);
      expect(find.text('رسمة اليوم لم تبدأ بعد'), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-live-chart')), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-tab-day')), findsNothing);
      await done(t);
    });

    testWidgets('لحظيّة تصل وبلاغ الدقيقة ساكت ⇒ «بلاغ الدقيقة متوقّف» و«افحص الربط»', (t) async {
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async => LiveCh([(274000000, 19500000)]);
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson(config: cfgJson(fresh: false, lastAt: _m(1371)))));
      expect(find.text('مباشر'), findsOneWidget);
      expect(find.text('بلاغ الدقيقة متوقّف'), findsOneWidget);
      expect(find.text('السيرفر لا يرسل الآن'), findsNothing);
      expect(find.byKey(const ValueKey('mt-reach')), findsOneWidget);
      await done(t);
    });

    testWidgets('التطبيق خارج شبكة السيرفر ولصفحته طريق VPN ⇒ معدّل الدقيقة + «اقرأ لحظيّاً عبر VPN» بنقرة', (t) async {
      var entered = 0;
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async => throw MikrotikException('انتهت المهلة');
      MainTrafficLive.vpnOffer = () async => true;
      MainTrafficLive.enterVpn = () async => entered += 1;
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson(config: cfgJson())));
      expect(find.text('مباشر'), findsNothing);
      expect(find.text('268'), findsOneWidget);
      expect(find.textContaining('التطبيق لا يصل السيرفر الآن'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('mt-live-vpn')));
      await t.pump();
      expect(entered, 1);
      await done(t);
    });

    testWidgets('٣٢٠ بخطٍّ ١٫٢ والقراءة اللحظيّة تصل ⇒ بلا قصٍّ ولا فيض (الشريحتان والرسمة الحيّة)', (t) async {
      MainTrafficLive.pipedNow = (_) => true;
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async => LiveCh([(1250000000, 987000000), (1260000000, 990000000)]);
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson(config: cfgJson())), width: 320, scale: 1.2);
      await tick(t, const Duration(seconds: 2));
      expect(find.text('مباشر'), findsOneWidget);
      expect(t.takeException(), isNull);
      await done(t);
      // والتلميح بزرّ VPN على أضيق عرض
      MainTrafficLive.debugReset();
      MainTrafficLive.nowMs = () => clock;
      MainTrafficLive.credsOf = (id) async => const {'user': 'u', 'pass': 'p'};
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async => throw MikrotikException('x');
      MainTrafficLive.vpnOffer = () async => true;
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson(config: cfgJson())), width: 320, scale: 1.2);
      expect(find.byKey(const ValueKey('mt-live-vpn')), findsOneWidget);
      expect(t.takeException(), isNull);
      await done(t);
    });

    testWidgets('«الترابط»: مدخل الإنترنت بالمعدّلين اللحظيّين و«مباشر»', (t) async {
      final ch = LiveCh([(512000000, 44000000)]);
      MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async => ch;
      await pumpCard(t, MainTrafficStatus.fromJson(statusJson(config: cfgJson())), child: const MainTrafficEntry());
      expect(find.text('الإنترنت ← سيرفر التوزيع'), findsOneWidget);
      expect(find.text('512 Mbps'), findsOneWidget);
      expect(find.text('مباشر'), findsOneWidget);
      await done(t);
      expect(ch.closed, isTrue);
    });
  });

  group('ورقة السيرفر', () {
    setUp(() {
      MainServerSheet.credsOf = (id) async => const {'user': 'u', 'pass': 'p'};
      MainTrafficInstaller.sampleGap = const Duration(seconds: 2);
    });

    Future<void> openSheet(WidgetTester t, MainTrafficStatus s) async {
      t.view.physicalSize = const Size(400, 1000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Builder(
              builder: (c) => Center(child: TextButton(key: const ValueKey('open'), onPressed: () => showMainServerSheet(c, s), child: const Text('open'))),
            ),
          ),
        ),
      ));
      await t.tap(find.byKey(const ValueKey('open')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
    }

    SheetFooterBar footer(WidgetTester t) => t.widget<SheetFooterBar>(find.byType(SheetFooterBar));

    testWidgets('السيرفر المقترح يُقرأ وحده؛ نقرةٌ ثانية عليه لا تعيد القراءة، والزرّ يقول «يقرأ منافذ السيرفر…» — ثمّ المنافذ تظهر والتفعيل يُفتح قبل القراءة الثانية', (t) async {
      final gate = Completer<void>();
      final ch = ScanCh(gate: gate);
      var opens = 0;
      MainTrafficInstaller.openChannel = ({required ip, protocol, apiPort, required creds}) async {
        opens += 1;
        return ch;
      };
      await openSheet(t, MainTrafficStatus.fromJson(statusJson()));
      expect(opens, 1);
      expect(footer(t).label, 'يقرأ منافذ السيرفر…');
      expect(footer(t).enabled, isFalse);
      expect(footer(t).busy, isTrue);
      // بلاغ المالك: «من ينقر الا ينقر اكثر من مره رغم الزر موشر السيرفر» — النقرات على المختار كانت تعيد القراءة من الصفر
      await t.tap(find.byKey(const ValueKey('mt-dev-1514')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('mt-dev-1514')));
      await t.pump();
      expect(opens, 1, reason: 'لا قراءة جديدة لنقرةٍ على السيرفر المختار وهو يُقرأ');
      gate.complete();
      await t.pump(const Duration(milliseconds: 20));
      // القراءة الأولى وصلت: المنافذ والمقترح والتفعيل — والقراءة الثانية (المعدّلات) لم تأتِ بعد
      expect(ch.ifaceReads, 1);
      expect(find.byKey(const ValueKey('mt-if-combo1')), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-if-<pppoe-sub1>')), findsNothing, reason: 'جلسات المشتركين ليست خطّ مزوّد');
      expect(footer(t).label, 'فعّل حركة المرور');
      expect(footer(t).enabled, isTrue);
      await t.pump(const Duration(seconds: 2));
      await t.pump();
      expect(ch.ifaceReads, 2);
      expect(ch.closed, isTrue);
      expect(footer(t).enabled, isTrue);
      // بعد القراءة: نقرةٌ على المختار لا تمسح المنافذ
      await t.tap(find.byKey(const ValueKey('mt-dev-1514')));
      await t.pump();
      expect(opens, 1);
      expect(find.byKey(const ValueKey('mt-if-combo1')), findsOneWidget);
      // جهازٌ آخر ⇒ قراءةٌ له
      await t.tap(find.byKey(const ValueKey('mt-dev-1009')));
      await t.pump(const Duration(milliseconds: 20));
      expect(opens, 2);
      await t.pump(const Duration(seconds: 3));
      expect(t.takeException(), isNull);
    });

    testWidgets('القراءة الأولى وصلت ثمّ انقطعت الثانية ⇒ القائمة والمنفذ المختار يبقيان والتفعيل مفتوح (لا خطأ يمسحها)', (t) async {
      final ch = ScanCh(failSecond: true);
      MainTrafficInstaller.openChannel = ({required ip, protocol, apiPort, required creds}) async => ch;
      await openSheet(t, MainTrafficStatus.fromJson(statusJson()));
      await t.pump(const Duration(milliseconds: 20));
      expect(find.byKey(const ValueKey('mt-if-combo1')), findsOneWidget);
      await t.pump(const Duration(seconds: 2));
      await t.pump();
      expect(ch.ifaceReads, 2);
      expect(ch.closed, isTrue);
      expect(find.text('تعذّر قراءة السيرفر'), findsNothing);
      expect(find.byKey(const ValueKey('mt-if-combo1')), findsOneWidget);
      expect(footer(t).label, 'فعّل حركة المرور');
      expect(footer(t).enabled, isTrue);
      expect(footer(t).busy, isFalse);
      await t.pump(const Duration(seconds: 3));
      expect(t.takeException(), isNull);
    });

    testWidgets('تعذّرت القراءة والتطبيق خارج شبكة السيرفر ⇒ «اقرأ عبر VPN» يشغّل الوضع ويعيد القراءة', (t) async {
      var opens = 0;
      var entered = 0;
      final ch = ScanCh();
      MainTrafficInstaller.openChannel = ({required ip, protocol, apiPort, required creds}) async {
        opens += 1;
        if (entered == 0) throw MikrotikException('انتهت مهلة الاتّصال');
        return ch;
      };
      MainTrafficLive.vpnOffer = () async => entered == 0;
      MainTrafficLive.enterVpn = () async => entered += 1;
      await openSheet(t, MainTrafficStatus.fromJson(statusJson()));
      await t.pump(const Duration(milliseconds: 20));
      expect(find.text('تعذّر قراءة السيرفر'), findsOneWidget);
      expect(find.text('اقرأ عبر VPN'), findsOneWidget);
      expect(footer(t).label, 'فعّل حركة المرور');
      expect(footer(t).enabled, isFalse);
      await t.tap(find.text('اقرأ عبر VPN'));
      await t.pump(const Duration(milliseconds: 20));
      expect(entered, 1);
      expect(opens, 2);
      expect(find.byKey(const ValueKey('mt-if-combo1')), findsOneWidget);
      expect(footer(t).enabled, isTrue);
      await t.pump(const Duration(seconds: 3));
      expect(t.takeException(), isNull);
    });
  });

  group('المنصِّب', () {
    test('القراءة: غير الديناميكيّ والمسار الافتراضيّ وحدهما بالاستعلام، والقائمة الأولى قبل القراءة الثانية، وجلسات المشتركين لا تُعرض', () async {
      final ch = ScanCh();
      MainTrafficInstaller.openChannel = ({required ip, protocol, apiPort, required creds}) async => ch;
      MainTrafficInstaller.sampleGap = const Duration(milliseconds: 20);
      MtIfaceScan? first;
      var readsAtFirst = -1;
      final r = await MainTrafficInstaller.scan(
          ip: '10.0.0.1',
          creds: const {},
          onFirst: (f) {
            first = f;
            readsAtFirst = ch.ifaceReads;
          });
      expect(readsAtFirst, 1);
      expect(first!.suggested, 'combo1');
      expect(first!.ifaces.map((i) => i.name), ['combo1', 'bridge-lan']);
      expect(first!.ifaces.every((i) => i.rxBps == null), isTrue, reason: 'لا معدّل من قراءةٍ واحدة');
      expect(r.suggested, 'combo1');
      expect(r.ifaces.map((i) => i.name), ['combo1', 'bridge-lan']);
      expect(r.ifaces.first.rxBps, isNotNull);
      expect(ch.log.where((w) => w.first == '/interface/print').every((w) => w.contains('?dynamic=true') && w.last == '?#!'), isTrue);
      expect(ch.log.firstWhere((w) => w.first == '/ip/route/print').last, '?dst-address=0.0.0.0/0');
      expect(ch.closed, isTrue);
    });

    test('عدّادا «من التطبيق»: المنفذ وحده بالاستعلام', () async {
      final ch = ScanCh();
      MainTrafficInstaller.openChannel = ({required ip, protocol, apiPort, required creds}) async => ch;
      final c = await MainTrafficInstaller.counters(ip: 'x', creds: const {}, iface: 'combo1');
      expect(c, isNotNull);
      expect(ch.log.single, ['/interface/print', '=.proplist=name,rx-byte,tx-byte', '?name=combo1']);
    });
  });
}
