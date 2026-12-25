import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/mikrotik_binary_api.dart';
import 'package:rad_mysvcs/api/mikrotik_radio_edit.dart';
import 'package:rad_mysvcs/models/radio_edit.dart';

import 'support/fake_ros_console.dart';

/// «تعديل إعدادات الراديو» على ميكروتك **عبر SSH** (أجهزةٌ أقفلت الـAPI) — المحرّك نفسه، والطريق سكربتات RouterOS بحروفها أمام
/// طرفيّةٍ وهميّة بحالٍ تتغيّر. الترتيب الذي يُثبَت هو نفسه: التراجع يُسلَّح ويُقرأ قبل أيّ تغيير، وما لم يتأكّد ⇒ لا تغيير.
void main() {
  late FakeRosConsole dev;
  final t0 = DateTime(2026, 12, 25, 16, 40);

  setUp(() {
    dev = FakeRosConsole();
    MikrotikRadioEdit.sshConnect = dev.connect;
    MikrotikRadioEdit.clock = () => t0;
    // منفذ الـAPI مقفل: أيّ محاولةٍ عليه تفشل فوراً
    MikrotikRadioEdit.clientFactory = (ip, port, user, pass, timeout) => MikrotikBinaryClient(host: '127.0.0.1', port: 1, user: user, pass: pass, timeout: const Duration(seconds: 1));
  });
  tearDown(MikrotikRadioEdit.resetForTest);

  Future<MikrotikRadioEdit> open({String protocol = 'ssh'}) => MikrotikRadioEdit.open(ip: '10.0.0.9', protocol: protocol, creds: {'user': 'admin', 'pass': 'x'});
  Matcher fails(String part, {String? code}) => throwsA(isA<RadioEditException>()
      .having((e) => e.message, 'message', contains(part))
      .having((e) => e.code, 'code', code ?? anything));

  group('السكربتات بحروفها', () {
    test('القراءات الثلاث ثابتة، واسم الشبكة ونصّ السكربت آخر السطر', () {
      expect(MikrotikRadioEdit.sshWlanScript, endsWith(r'"|ssid=" . ($r->"ssid"))}; :put "END|wlan"'));
      expect(MikrotikRadioEdit.sshWlanScript, startsWith(r':foreach i in=[/interface wireless find] do={:local r [/interface wireless get $i]; :put ("START|.id=" . $i . "|name="'));
      expect(MikrotikRadioEdit.sshSchedScript, startsWith(r':foreach i in=[/system scheduler find name="ms-radio-undo"] do={'));
      expect(MikrotikRadioEdit.sshSchedScript, endsWith(r'"|on-event=" . ($r->"on-event"))}; :put "END|sched"'));
      expect(MikrotikRadioEdit.sshClockScript, ':put ("START|time=" . [/system clock get time]); :put "END|clock"');
      expect(MikrotikRadioEdit.sshMonitorScript('wlan1'), '/interface wireless monitor "wlan1" once');
      expect(MikrotikRadioEdit.sshMonitorScript('wlan1"; /system reboot; "'), isNull);
    });
    test('الكتابة: `set` بالمعرّف الداخليّ وقيمٌ داخل التنصيص، ثمّ علامة النجاح', () {
      expect(MikrotikRadioEdit.sshSetScript('*2', {'frequency': '5440', 'channel-width': '20/40mhz-Ce'}),
          '/interface wireless set *2 frequency="5440" channel-width="20/40mhz-Ce"; :put "START|ok=1"');
      expect(MikrotikRadioEdit.sshSetScript('*2', {'ssid': r'a"b\c$d'}), r'/interface wireless set *2 ssid="a\"b\\c\$d"; :put "START|ok=1"');
      expect(MikrotikRadioEdit.sshSetScript('wlan1', {'frequency': '5440'}), isNull, reason: 'المعرّف الداخليّ وحده');
      expect(MikrotikRadioEdit.sshSetScript('*2', {'frequency': 'ي'}), isNull);
      expect(MikrotikRadioEdit.sshSetScript('*2', {'Frequency;x': '1'}), isNull);
      expect(MikrotikRadioEdit.sshDisarmScript('*4'), '/system scheduler remove *4; :put "START|ok=1"');
      expect(MikrotikRadioEdit.sshDisarmScript('*4; /system reboot'), isNull);
    });
    test('التسليح: سكربت التراجع يُنصَّص مرّةً ثانية داخل أمر الطرفيّة', () {
      final undo = MikrotikRadioEdit.undoScript('wlan1', {'ssid': r'a"b'})!;
      expect(undo, r'/interface wireless set [find where name="wlan1"] ssid="a\"b"; /system scheduler remove [find where name="ms-radio-undo"]');
      expect(
          MikrotikRadioEdit.sshArmScript(interval: '00:01:30', script: undo, comment: 'c'),
          r'/system scheduler add name="ms-radio-undo" interval=00:01:30 on-event="/interface wireless set [find where name=\"wlan1\"] ssid=\"a\\\"b\"; '
          r'/system scheduler remove [find where name=\"ms-radio-undo\"]" policy=read,write comment="c"; :put ("START|ret=" . [/system scheduler find name="ms-radio-undo"])');
      expect(MikrotikRadioEdit.sshArmScript(interval: '90', script: undo, comment: 'c'), isNull);
    });
  });

  group('القراءة', () {
    test('جهازٌ مسجَّل SSH: الحال كاملاً عبر السكربتات — ولا كتابة', () async {
      final s = await open();
      expect(s.via, 'SSH');
      final st = await s.read();
      expect((st.iface, st.isAp, st.freqMhz, st.widthMhz, st.txPower, st.ssid, st.scanList, st.clients, st.running, st.protocol),
          ('wlan1', true, 5385, 20, null, 'Tower-1', '5200-5400', 0, true, '802.11'));
      expect('${st.liveBand}', '5385/20 [5375–5395]');
      expect(st.allowedFreqs, isEmpty, reason: 'قائمة المسموح لا تُقرأ بالسكربت — الجهاز يحكم عند الكتابة');
      expect((st.raw['.id'], st.raw.containsKey('tx-power'), st.raw.containsKey('master-interface')), ('*2', false, false));
      expect(st.pending, isNull);
      expect(dev.writes, isEmpty);
      await s.close();
    });
    test('قائمة مسحٍ بأكثر من مدى تُقرأ بفاصلتها (السكربت يكتبها «;»)، واسم شبكةٍ فيه «|» و«=» يبقى حرفاً', () async {
      dev.wlan['scan-list'] = '5200-5300,5500-5600';
      dev.wlan['ssid'] = 'a|b=c|.id=*9';
      final s = await open();
      final st = await s.read();
      expect((st.scanList, st.ssid, st.raw['.id']), ('5200-5300,5500-5600', 'a|b=c|.id=*9', '*2'));
      await s.close();
    });
    test('مخرجٌ انقطع قبل سطر النهاية: لا يُعدّ «لا صفوف»', () async {
      final s = await open();
      dev.cutReads = true;
      await expectLater(s.read(), throwsA(isA<MikrotikBinaryException>().having((e) => e.message, 'm', contains('لم يكتمل'))));
      await s.close();
    });
  });

  group('التطبيق', () {
    test('🚨 التسليح أوّلاً ويُقرأ، ثمّ `set` — والموعد من ساعة الراوتر', () async {
      final s = await open();
      final st = await s.read();
      final p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)));
      expect(dev.writes.length, 2);
      expect(dev.writes.first, startsWith('/system scheduler add name="ms-radio-undo" interval=00:01:30 on-event="/interface wireless set [find where name='));
      expect(dev.writes.last, '/interface wireless set *2 frequency="5700"; :put "START|ok=1"');
      expect((p.token, p.deadline), ('*4', t0.add(const Duration(seconds: 90))));
      expect(p.undo, {'frequency': '5385'});
      expect((dev.wlan['frequency'], dev.sched!['on-event']),
          ('5700', '/interface wireless set [find where name="wlan1"] frequency="5385"; /system scheduler remove [find where name="ms-radio-undo"]'));
      // لم يُثبَّت: المهمّة تعمل وتحذف نفسها
      dev.fire();
      final after = await s.read(full: false);
      expect((after.freqMhz, after.pending), (5385, null));
      await s.close();
    });
    test('تغييرٌ مجمّع باسم شبكةٍ بحروفٍ خاصّة: يُكتب حرفاً، والتراجع يعيد القديم حرفاً', () async {
      const nasty = r"""T st'x"y\z$w;[a]{b}(c)?#&|%""";
      dev.wlan['ssid'] = nasty;
      final s = await open();
      final st = await s.read();
      expect(st.ssid, nasty);
      await s.apply(RadioEditPlanner.plan(st, const RadioTarget(ssid: 'MS-Test 2', widthMhz: 10, txPower: 15, scanList: '5200-5500')));
      expect((dev.wlan['ssid'], dev.wlan['channel-width'], dev.wlan['tx-power-mode'], dev.wlan['tx-power'], dev.wlan['scan-list']),
          ('MS-Test 2', '10mhz', 'all-rates-fixed', '15', '5200-5500'));
      dev.fire();
      expect((dev.wlan['ssid'], dev.wlan['channel-width'], dev.wlan['tx-power-mode'], dev.wlan.containsKey('tx-power'), dev.wlan['scan-list']),
          (nasty, '20mhz', 'default', false, '5200-5400'));
      await s.close();
    });
    test('«ثبّت» يحذف المهمّة، و«ارجع الآن» يعيد القديم ويحذفها — وبعد فوات المهلة «ثبّت» يقول انتهت', () async {
      final s = await open();
      var st = await s.read();
      var p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)));
      await s.confirm(p);
      expect((dev.sched, dev.wlan['frequency']), (null, '5700'));
      st = await s.read();
      p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5600)));
      await s.revert(p);
      expect((dev.sched, dev.wlan['frequency']), (null, '5700'));
      st = await s.read();
      p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5600)));
      dev.fire();
      await expectLater(s.confirm(p), fails('انتهت المهلة', code: 'expired'));
      await s.close();
    });
    test('الجهاز يرفض القيمة: نصّه يُعرض، التسليح يُلغى، ولا تغيير', () async {
      dev.refuseSet = 'invalid value for argument frequency';
      final s = await open();
      final st = await s.read();
      await expectLater(s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700))), fails('invalid value for argument frequency', code: 'refused'));
      expect((dev.sched, dev.wlan['frequency']), (null, '5385'));
      await s.close();
    });
    test('حساب قراءةٍ فقط: يُقال بسببه ولا يُغيَّر شيء', () async {
      dev.canWrite = false;
      final s = await open();
      final st = await s.read();
      await expectLater(s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700))), fails('للقراءة فقط', code: 'perm'));
      expect(dev.wlan['frequency'], '5385');
      await s.close();
    });
    test('🚨 الجلسة سقطت عند `set`: المآل مجهول — التراجع مسلَّح والجهاز يرجع وحده', () async {
      dev.dropOnSet = true;
      final s = await open();
      final st = await s.read();
      await expectLater(s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700))), throwsA(isA<RadioLinkLost>()));
      expect(dev.sched, isNotNull, reason: 'التراجع باقٍ على الجهاز');
      dev.fire();
      expect(dev.wlan['frequency'], '5385');
      await s.close();
    });
    test('🚨 `set` بلا أيّ مخرج (لا علامة ولا خطأ): مآلٌ مجهول لا «نجح» ولا «رُفض»', () async {
      final s = await open();
      final st = await s.read();
      dev.muteWrites = true;
      // التسليح نفسه بلا مخرج ⇒ يُقرأ من الجهاز: موجودٌ ⇒ يمضي؛ ثمّ `set` بلا مخرج ⇒ مجهول
      await expectLater(s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700))), throwsA(anyOf(isA<RadioLinkLost>(), isA<RadioEditException>())));
      // أيّاً كان: إمّا لم يُرسل `set` (والتسليح أُلغي أو باقٍ يعيد القديم)، أو أُرسل والتراجع مسلَّح
      if (dev.wlan['frequency'] == '5700') expect(dev.sched, isNotNull, reason: 'تغييرٌ بلا تراجعٍ مسلَّح ممنوع');
      await s.close();
    });
  });

  group('الطريق', () {
    test('جهازٌ مسجَّل API ومنفذه مقفل: يُجرَّب SSH بالحساب نفسه', () async {
      final s = await open(protocol: 'api');
      expect(s.via, 'SSH');
      expect((await s.read()).freqMhz, 5385);
      await s.close();
    });
    test('رفض الدخول عبر SSH: يُقال ولا يُجرَّب طريقٌ آخر', () async {
      dev.badAuth = true;
      await expectLater(open(), fails('اسم المستخدم أو كلمة المرور خاطئة', code: 'auth'));
    });
    test('لا API ولا SSH: رسالةٌ بالطريقين', () async {
      dev.unreachable = true;
      await expectLater(open(), fails('الـAPI', code: 'net'));
      expect(dev.connects, 1);
    });
  });

  group('ردود طرفيّةٍ حقيقيّة — BaseBox 5 · RouterOS 6.49.19 عبر SSH (التُقطت بالتجربة الحيّة ٢٥ ديسمبر؛ اسم الشبكة وحده مبدَّل)', () {
    // كلّ مخرجٍ هنا كما طبعته طرفيّة سكتر المالك الفارغ حرفاً (أسطر \r\n)
    const wlan = 'START|.id=*2|name=wlan1|mode=ap-bridge|disabled=false|running=false|frequency=5420|channel-width=20mhz|band=5ghz-a/n|scan-list=5200-5300|tx-power=|'
        'tx-power-mode=default|wireless-protocol=any|master-interface=|ssid=Sector-N\r\nEND|wlan\r\n';
    const wlanBusy = 'START|.id=*2|name=wlan1|mode=ap-bridge|disabled=false|running=false|frequency=5460|channel-width=10mhz|band=5ghz-a/n|scan-list=5200-5300;5500-5600|tx-power=15|'
        'tx-power-mode=all-rates-fixed|wireless-protocol=any|master-interface=|ssid=Sector-N\r\nEND|wlan\r\n';
    const monitor = '                 status: running-ap\r\n                channel: 5420/20/an\r\n      wireless-protocol: 802.11\r\n            noise-floor: -100dBm\r\n'
        '     registered-clients: 0\r\n  authenticated-clients: 0\r\n            wmm-enabled: yes\r\n      current-tx-powers: 6Mbps:27(27/30),9Mbps:27(27/30),12Mbps:27(27/30),\r\n'
        '                         18Mbps:27(27/30),24Mbps:27(27/30),36Mbps:27(27/30),\r\n                         HT20-7:23(23/26)\r\n    notify-external-fdb: no\r\n\r\n';
    const undo = '/interface wireless set [find where name="wlan1"] frequency="5420"; /system scheduler remove [find where name="ms-radio-undo"]';
    const armed = 'START|.id=*0|name=ms-radio-undo|next-run=07:35:53|interval=00:01:30|disabled=false|run-count=0|on-event=$undo\r\nEND|sched\r\n';
    late Map<String, String> said;
    late List<String> ran;

    setUp(() {
      ran = [];
      said = {
        MikrotikRadioEdit.sshWlanScript: wlan,
        MikrotikRadioEdit.sshMonitorScript('wlan1')!: monitor,
        MikrotikRadioEdit.sshSchedScript: 'END|sched\r\n',
        MikrotikRadioEdit.sshClockScript: 'START|time=07:34:24\r\nEND|clock\r\n',
      };
      MikrotikRadioEdit.sshConnect = ({required ip, required port, required user, required pass, required timeout, required onFail}) async => (
            run: (String script) async {
              ran.add(script);
              return said[script] ?? (throw StateError('سكربتٌ لم يُتوقَّع: $script'));
            },
            close: () async {},
          );
    });

    test('القراءة: الصفّ والحال كما طبعتهما الطرفيّة — وسطور الباور المتتابعة لا تُحسب مفاتيح', () async {
      final s = await open();
      final st = await s.read();
      expect((st.iface, st.isAp, st.freqMhz, st.widthMhz, st.txPower, st.ssid, st.scanList, st.clients, st.running, st.protocol),
          ('wlan1', true, 5420, 20, null, 'Sector-N', '5200-5300', 0, true, '802.11'));
      expect('${st.liveBand}', '5420/20 [5410–5430]');
      expect(st.pending, isNull);
      // وباورٌ ثابت وقائمة مسحٍ بمديين («;» في الطرفيّة)
      said[MikrotikRadioEdit.sshWlanScript] = wlanBusy;
      final b = await s.read(full: false);
      expect((b.freqMhz, b.widthMhz, b.txPower, b.scanList), (5460, 10, 15, '5200-5300,5500-5600'));
      await s.close();
    });

    test('التسليح: «START|ret=*0» ثمّ المهمّة بـ«next-run=07:35:53» وساعة الراوتر 07:34:24 ⇒ الموعد بعد 89 ثانية، ثمّ «START|ok=1»', () async {
      final s = await open();
      final st = await s.read();
      final plan = RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5440));
      final arm = MikrotikRadioEdit.sshArmScript(interval: '00:01:30', script: undo, comment: 'MyServices: radio change auto-undo')!;
      final set = MikrotikRadioEdit.sshSetScript('*2', {'frequency': '5440'})!;
      said[arm] = 'START|ret=*0\r\n';
      said[set] = 'START|ok=1\r\n';
      // بعد الإضافة تطبع الطرفيّة صفّ المهمّة
      var added = false;
      MikrotikRadioEdit.sshConnect = ({required ip, required port, required user, required pass, required timeout, required onFail}) async => (
            run: (String script) async {
              ran.add(script);
              if (script == arm) added = true;
              if (script == MikrotikRadioEdit.sshSchedScript) return added ? armed : 'END|sched\r\n';
              return said[script] ?? (throw StateError('سكربتٌ لم يُتوقَّع: $script'));
            },
            close: () async {},
          );
      final s2 = await open();
      await s2.read();
      final p = await s2.apply(plan);
      expect((p.token, p.deadline), ('*0', t0.add(const Duration(seconds: 89))));
      expect(ran.where((x) => x == set).length, 1);
      expect(ran.indexOf(arm) < ran.indexOf(set), isTrue, reason: 'التسليح قبل التغيير');
      await s.close();
      await s2.close();
    });
  });
}
