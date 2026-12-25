import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/models/radio_edit.dart';

/// «تعديل إعدادات الراديو» — الحساب الصِرف: ما يُكتب، وبمَ يُستعاد، وما يُرفض قبل أن يُرسل شيء (٢٥ ديسمبر، المرحلة الثالثة).
void main() {
  RadioEditState ros({
    String freq = '5385',
    String width = '20mhz',
    String band = '5ghz-a/n',
    String scan = '5200-5400',
    String mode = 'default',
    String? power,
    String ssid = 'Tower-1',
    bool isAp = true,
    List<int> allowed = const [],
  }) {
    final raw = {
      '.id': '*5',
      'name': 'wlan1',
      'frequency': freq,
      'channel-width': width,
      'band': band,
      'scan-list': scan,
      'tx-power-mode': mode,
      if (power != null) 'tx-power': power,
      'ssid': ssid,
    };
    return RadioEditState(
      kind: RadioEditKind.routerOs,
      iface: 'wlan1',
      isAp: isAp,
      raw: raw,
      freqMhz: int.tryParse(freq),
      widthMhz: width == '20mhz' ? 20 : 40,
      blocksBelow: width.endsWith('eC') ? 1 : 0,
      txPower: mode == 'default' ? null : int.tryParse(power ?? ''),
      ssid: ssid,
      scanList: scan,
      allowedFreqs: allowed,
    );
  }

  RadioEditState air({
    String freq = '5810',
    String chanbw = '40',
    String ieee = '11naht40plus',
    String cwm = '2',
    String power = '26',
    String ssid = 'PB5',
    bool isAp = true,
    String dfs = 'enabled',
    String scanStatus = 'disabled',
    String scanChannels = '',
    List<int> widths = const [5, 8, 10, 20, 30, 40],
    Map<String, String> drop = const {},
  }) {
    final raw = {
      'radio.1.freq': freq,
      'radio.1.chanbw': chanbw,
      'radio.1.ieee_mode': ieee,
      'radio.1.cwm.mode': cwm,
      'radio.1.cwm.enable': '0',
      'radio.1.forbiasauto': '0',
      'radio.1.txpower': power,
      'radio.1.dfs.status': dfs,
      'wireless.1.ssid': ssid,
      'wireless.1.scan_list.status': scanStatus,
      'wireless.1.scan_list.channels': scanChannels,
    }..removeWhere((k, _) => drop.containsKey(k));
    return RadioEditState(
      kind: RadioEditKind.airOs,
      iface: 'ath0',
      isAp: isAp,
      raw: raw,
      freqMhz: int.tryParse(freq),
      widthMhz: int.tryParse(chanbw),
      blocksBelow: ieee.endsWith('minus') ? 1 : 0,
      txPower: int.tryParse(power),
      ssid: ssid,
      scanList: scanStatus == 'enabled' ? scanChannels : '',
      widths: widths,
      txMin: -4,
      txMax: 26,
    );
  }

  Matcher refuses(String part, {String? code}) => throwsA(isA<RadioEditException>()
      .having((e) => e.message, 'message', contains(part))
      .having((e) => e.code, 'code', code ?? anything));

  group('ميكروتك — نصّ عرض القناة', () {
    test('20 و10 و5 بلا امتداد؛ 40 و80 بموضع قناة التحكّم', () {
      expect(RadioEditPlanner.rosChannelWidth(20, 0), '20mhz');
      expect(RadioEditPlanner.rosChannelWidth(10, 0), '10mhz');
      expect(RadioEditPlanner.rosChannelWidth(5, 0), '5mhz');
      expect(RadioEditPlanner.rosChannelWidth(40, 0), '20/40mhz-Ce');
      expect(RadioEditPlanner.rosChannelWidth(40, 1), '20/40mhz-eC');
      expect(RadioEditPlanner.rosChannelWidth(80, 0), '20/40/80mhz-Ceee');
      expect(RadioEditPlanner.rosChannelWidth(80, 2), '20/40/80mhz-eeCe');
      expect(RadioEditPlanner.rosChannelWidth(80, 3), '20/40/80mhz-eeeC');
    });
    test('موضعٌ خارج العرض، وعرضٌ لا نعرفه ⇒ null', () {
      expect(RadioEditPlanner.rosChannelWidth(40, 2), isNull);
      expect(RadioEditPlanner.rosChannelWidth(80, 4), isNull);
      expect(RadioEditPlanner.rosChannelWidth(160, 0), isNull);
      expect(RadioEditPlanner.rosChannelWidth(30, 0), isNull);
    });
  });

  group('ميكروتك — الخطّة', () {
    test('التردّد وحده: يُكتب وحده ويُستعاد وحده', () {
      final p = RadioEditPlanner.plan(ros(), const RadioTarget(freqMhz: 5700));
      expect(p.set, {'frequency': '5700'});
      expect(p.undo, {'frequency': '5385'});
      expect([for (final l in p.lines) (l.what, l.from, l.to)], [(RadioField.freq, '5385', '5700')]);
      expect('${p.after}', '5700/20 [5690–5710]');
      expect(p.dropsClients, isTrue);
    });
    test('لا شيء تغيّر ⇒ خطّةٌ فارغة (لا يُكتب ما هو قائم)', () {
      final p = RadioEditPlanner.plan(ros(), const RadioTarget(freqMhz: 5385, widthMhz: 20, ssid: 'Tower-1', scanList: '5200-5400'));
      expect(p.isEmpty, isTrue);
      expect(p.lines, isEmpty);
    });
    test('العرض 40 لأعلى ولأسفل، ويُستعاد نصّه القديم حرفاً', () {
      final up = RadioEditPlanner.plan(ros(), const RadioTarget(widthMhz: 40, blocksBelow: 0));
      expect(up.set, {'channel-width': '20/40mhz-Ce'});
      expect(up.undo, {'channel-width': '20mhz'});
      expect('${up.after}', '5385/40 [5375–5415]');
      final down = RadioEditPlanner.plan(ros(width: '20/40mhz-Ce'), const RadioTarget(widthMhz: 40, blocksBelow: 1));
      expect(down.set, {'channel-width': '20/40mhz-eC'});
      expect(down.undo, {'channel-width': '20/40mhz-Ce'});
      expect('${down.after}', '5385/40 [5355–5395]');
    });
    test('«XX» (الجهاز يختار) يبقى كما هو حين لا يُطلب عرض — نقل التردّد لا يمسّه', () {
      final p = RadioEditPlanner.plan(ros(width: '20/40mhz-XX'), const RadioTarget(freqMhz: 5500));
      expect(p.set, {'frequency': '5500'});
    });
    test('عرض 40 بلا جهة امتداد، أو على band بلا n، و80 بلا ac ⇒ يُرفض بسببه', () {
      expect(() => RadioEditPlanner.plan(ros(), const RadioTarget(widthMhz: 40)), refuses('جهة امتداد'));
      expect(() => RadioEditPlanner.plan(ros(band: '5ghz-a'), const RadioTarget(widthMhz: 40, blocksBelow: 0)), refuses('نمط n'));
      expect(() => RadioEditPlanner.plan(ros(), const RadioTarget(widthMhz: 80, blocksBelow: 0)), refuses('نمط ac'));
      final ac = RadioEditPlanner.plan(ros(band: '5ghz-a/n/ac'), const RadioTarget(widthMhz: 80, blocksBelow: 1));
      expect(ac.set, {'channel-width': '20/40/80mhz-eCee'});
      expect(RadioEditPlanner.plan(ros(band: '5ghz-onlyac'), const RadioTarget(widthMhz: 40, blocksBelow: 0)).set, {'channel-width': '20/40mhz-Ce'});
      expect(RadioEditPlanner.plan(ros(band: '5ghz-onlyn'), const RadioTarget(widthMhz: 40, blocksBelow: 0)).set, {'channel-width': '20/40mhz-Ce'});
    });
    test('الباور من «افتراضيّ الجهاز»: يصير ثابتاً بقيمته، والتراجع يعيد الوضع الافتراضيّ', () {
      final p = RadioEditPlanner.plan(ros(), const RadioTarget(txPower: 20));
      expect(p.set, {'tx-power-mode': 'all-rates-fixed', 'tx-power': '20'});
      expect(p.undo, {'tx-power-mode': 'default'});
    });
    test('الباور من قيمةٍ ثابتة: القيمة وحدها تتغيّر وتُستعاد', () {
      final p = RadioEditPlanner.plan(ros(mode: 'all-rates-fixed', power: '23'), const RadioTarget(txPower: 17));
      expect(p.set, {'tx-power': '17'});
      expect(p.undo, {'tx-power': '23'});
    });
    test('جدول الباور اليدويّ لا يُمسّ', () {
      expect(() => RadioEditPlanner.plan(ros(mode: 'manual-table', power: '20'), const RadioTarget(txPower: 17)), refuses('جدولٍ يدويّ'));
    });
    test('تردّدٌ خارج ما يقبله الجهاز يُرفض قبل الإرسال؛ وبلا قائمةٍ يحكم الجهاز', () {
      expect(() => RadioEditPlanner.plan(ros(allowed: [5180, 5200]), const RadioTarget(freqMhz: 5700)), refuses('خارج ما يقبله', code: 'refused'));
      expect(RadioEditPlanner.plan(ros(), const RadioTarget(freqMhz: 5700)).set, {'frequency': '5700'});
      expect(() => RadioEditPlanner.plan(ros(), const RadioTarget(freqMhz: 99)), refuses('غير معقول'));
    });
    test('محطّة ميكروتك: التردّد يتبع نقطة الوصول (يُرفض)، وقائمة مسحها وعرضها يُعدَّلان', () {
      expect(() => RadioEditPlanner.plan(ros(isAp: false), const RadioTarget(freqMhz: 5700)), refuses('تتبع تردّد نقطة الوصول', code: 'refused'));
      expect(RadioEditPlanner.plan(ros(isAp: false), const RadioTarget(scanList: '5180-5825')).set, {'scan-list': '5180-5825'});
      expect(RadioEditPlanner.plan(ros(isAp: false), const RadioTarget(widthMhz: 40, blocksBelow: 0)).set, {'channel-width': '20/40mhz-Ce'});
    });
    test('تردّدٌ مضبوط «auto» لا يُغيَّر من هنا (القديم لا يُستعاد رقماً)', () {
      final s = RadioEditState(kind: RadioEditKind.routerOs, iface: 'wlan1', isAp: true, raw: const {'frequency': 'auto', 'channel-width': '20mhz'});
      expect(() => RadioEditPlanner.plan(s, const RadioTarget(freqMhz: 5700)), refuses('لا رقماً'));
    });
    test('اسم الشبكة: ASCII حتى 32، والحاليّ غير اللاتينيّ لا يُغيَّر من هنا', () {
      expect(RadioEditPlanner.plan(ros(), const RadioTarget(ssid: 'Tower-2')).set, {'ssid': 'Tower-2'});
      expect(() => RadioEditPlanner.plan(ros(), const RadioTarget(ssid: 'برج')), refuses('لاتينيّة'));
      expect(() => RadioEditPlanner.plan(ros(), RadioTarget(ssid: 'x' * 33)), refuses('حتى 32'));
      expect(() => RadioEditPlanner.plan(ros(ssid: 'برج ١'), const RadioTarget(ssid: 'T2')), refuses('الحاليّ'));
      // والحاليّ غير اللاتينيّ لا يمنع تغيير غير الاسم
      expect(RadioEditPlanner.plan(ros(ssid: 'برج ١'), const RadioTarget(freqMhz: 5700)).set, {'frequency': '5700'});
    });
    test('قائمة المسح: «default» أو مدياتٌ وأرقام — لا نصّ آخر', () {
      expect(RadioEditPlanner.plan(ros(), const RadioTarget(scanList: '5180-5825')).set, {'scan-list': '5180-5825'});
      expect(RadioEditPlanner.plan(ros(), const RadioTarget(scanList: 'default')).set, {'scan-list': 'default'});
      expect(RadioEditPlanner.plan(ros(), const RadioTarget(scanList: '5200,5300-5400')).undo, {'scan-list': '5200-5400'});
      expect(() => RadioEditPlanner.plan(ros(), const RadioTarget(scanList: 'default; /system reboot')), refuses('قائمة المسح'));
      expect(RadioEditPlanner.plan(ros(), const RadioTarget(scanList: '5180-5825')).dropsClients, isFalse);
    });
    test('أكثر من حقلٍ معاً: كلٌّ بمفتاحه في الكتابة والاستعادة', () {
      final p = RadioEditPlanner.plan(ros(), const RadioTarget(freqMhz: 5700, widthMhz: 40, blocksBelow: 0, scanList: '5180-5825'));
      expect(p.set, {'frequency': '5700', 'channel-width': '20/40mhz-Ce', 'scan-list': '5180-5825'});
      expect(p.undo, {'frequency': '5385', 'channel-width': '20mhz', 'scan-list': '5200-5400'});
      expect('${p.after}', '5700/40 [5690–5730]');
    });
  });

  group('يوبيكويتي airOS 6 — نمط الراديو كما تحسبه صفحة الجهاز', () {
    test('غير 40 ⇒ «20»؛ 40 لنقطة الوصول plus/minus؛ 40 للمحطّة بلا جهة', () {
      expect(RadioEditPlanner.airIeeeMode('11naht40plus', 20, 0, isAp: true), '11naht20');
      expect(RadioEditPlanner.airIeeeMode('11naht20', 10, 0, isAp: true), '11naht20');
      expect(RadioEditPlanner.airIeeeMode('11naht20', 40, 0, isAp: true), '11naht40plus');
      expect(RadioEditPlanner.airIeeeMode('11naht20', 40, 1, isAp: true), '11naht40minus');
      expect(RadioEditPlanner.airIeeeMode('11naht20', 40, 0, isAp: false), '11naht40');
      expect(RadioEditPlanner.airIeeeMode('11nght20', 40, 1, isAp: true), '11nght40minus');
    });
    test('نمطٌ قديم (a · b · ast) ⇒ null: لم يُجرَّب', () {
      expect(RadioEditPlanner.airIeeeMode('a', 20, 0, isAp: true), isNull);
      expect(RadioEditPlanner.airIeeeMode('ast', 40, 0, isAp: true), isNull);
      expect(RadioEditPlanner.airIeeeMode('', 20, 0, isAp: true), isNull);
    });
  });

  group('يوبيكويتي airOS 6 — الخطّة', () {
    test('التردّد وحده', () {
      final p = RadioEditPlanner.plan(air(), const RadioTarget(freqMhz: 5700));
      expect(p.set, {'radio.1.freq': '5700'});
      expect(p.undo, {'radio.1.freq': '5810'});
      expect('${p.after}', '5700/40 [5690–5730]');
    });
    test('40 ⇒ 20: العرض والنمط ووضع cwm كما تكتبها الصفحة — وما لم يتغيّر لا يُكتب', () {
      final p = RadioEditPlanner.plan(air(), const RadioTarget(widthMhz: 20));
      expect(p.set, {'radio.1.chanbw': '20', 'radio.1.ieee_mode': '11naht20', 'radio.1.cwm.mode': '0'});
      expect(p.undo, {'radio.1.chanbw': '40', 'radio.1.ieee_mode': '11naht40plus', 'radio.1.cwm.mode': '2'});
      expect(p.lines.single.what, RadioField.width);
    });
    test('20 ⇒ 40 لأسفل على نقطة الوصول، وعلى المحطّة بلا جهةٍ وcwm=1', () {
      final ap = RadioEditPlanner.plan(air(chanbw: '20', ieee: '11naht20', cwm: '0'), const RadioTarget(widthMhz: 40, blocksBelow: 1));
      expect(ap.set, {'radio.1.chanbw': '40', 'radio.1.ieee_mode': '11naht40minus', 'radio.1.cwm.mode': '2'});
      final sta = RadioEditPlanner.plan(air(chanbw: '20', ieee: '11naht20', cwm: '0', isAp: false), const RadioTarget(widthMhz: 40));
      expect(sta.set, {'radio.1.chanbw': '40', 'radio.1.ieee_mode': '11naht40', 'radio.1.cwm.mode': '1'});
    });
    test('قلب جهة الامتداد وحدها (40 plus ⇒ minus): النمط وحده يتغيّر', () {
      final p = RadioEditPlanner.plan(air(), const RadioTarget(widthMhz: 40, blocksBelow: 1));
      expect(p.set, {'radio.1.ieee_mode': '11naht40minus'});
      expect('${p.after}', '5810/40 [5780–5820]');
    });
    test('عرضٌ ليس في قائمة الجهاز، و40 بلا جهة، ونمطٌ قديم ⇒ يُرفض', () {
      expect(() => RadioEditPlanner.plan(air(), const RadioTarget(widthMhz: 25)), refuses('يقبل العروض'));
      expect(() => RadioEditPlanner.plan(air(chanbw: '20', ieee: '11naht20', cwm: '0'), const RadioTarget(widthMhz: 40)), refuses('جهة امتداد'));
      expect(() => RadioEditPlanner.plan(air(ieee: 'a', chanbw: '20'), const RadioTarget(widthMhz: 10)), refuses('لم يُجرَّب', code: 'unsupported'));
    });
    test('الباور ضمن حدود اللوحة، واسم الشبكة', () {
      expect(RadioEditPlanner.plan(air(), const RadioTarget(txPower: 20)).set, {'radio.1.txpower': '20'});
      expect(() => RadioEditPlanner.plan(air(), const RadioTarget(txPower: 27)), refuses('من -4 إلى 26'));
      expect(() => RadioEditPlanner.plan(air(), const RadioTarget(txPower: -5)), refuses('من -4 إلى 26'));
      expect(RadioEditPlanner.plan(air(), const RadioTarget(ssid: 'PB5-new')).undo, {'wireless.1.ssid': 'PB5'});
    });
    test('المحطّة: التردّد يتبع نقطة الوصول (يُرفض)، وقائمة التردّدات لها وحدها', () {
      expect(() => RadioEditPlanner.plan(air(isAp: false), const RadioTarget(freqMhz: 5700)), refuses('تتبع تردّد نقطة الوصول'));
      final p = RadioEditPlanner.plan(air(isAp: false), const RadioTarget(scanList: '5700, 5720'));
      expect(p.set, {'wireless.1.scan_list.status': 'enabled', 'wireless.1.scan_list.channels': '5700,5720'});
      expect(p.undo, {'wireless.1.scan_list.status': 'disabled', 'wireless.1.scan_list.channels': ''});
      final off = RadioEditPlanner.plan(air(isAp: false, scanStatus: 'enabled', scanChannels: '5700,5720'), const RadioTarget(scanList: ''));
      expect(off.set, {'wireless.1.scan_list.status': 'disabled', 'wireless.1.scan_list.channels': ''});
      expect(() => RadioEditPlanner.plan(air(), const RadioTarget(scanList: '5700')), refuses('للمحطّة'));
      expect(() => RadioEditPlanner.plan(air(isAp: false), const RadioTarget(scanList: '5700;reboot')), refuses('أرقامٌ بفواصل'));
    });
    test('مفتاحٌ ليس في إعداد الجهاز لا يُضاف من عندنا', () {
      final s = air(drop: const {'radio.1.cwm.mode': ''});
      expect(() => RadioEditPlanner.plan(s, const RadioTarget(widthMhz: 20)), refuses('radio.1.cwm.mode', code: 'unsupported'));
    });
  });

  group('يوبيكويتي — ثواني وضع التجربة كما تحسبها apply.cgi', () {
    Map<String, String> cfg({String dfs = 'enabled', String freq = '5810', String status = 'disabled', String list = ''}) => {
          'radio.1.dfs.status': dfs,
          'radio.1.freq': freq,
          'wireless.1.scan_list.status': status,
          'wireless.1.scan_list.channels': list,
        };
    test('بلا DFS: 180', () {
      expect(RadioEditPlanner.airTestSeconds(cfg(dfs: 'disabled', freq: '5620')), 180);
      expect(RadioEditPlanner.airTestSeconds(const {}), 180);
    });
    test('DFS والتردّد 5600–5650: +600؛ خارجه بلا قائمة: 180', () {
      expect(RadioEditPlanner.airTestSeconds(cfg(freq: '5600')), 780);
      expect(RadioEditPlanner.airTestSeconds(cfg(freq: '5650')), 780);
      expect(RadioEditPlanner.airTestSeconds(cfg(freq: '5500')), 180);
      expect(RadioEditPlanner.airTestSeconds(cfg(freq: '5810')), 180);
    });
    test('DFS وقائمة مسحٍ مفعّلة: أوّل تردّدٍ يحسم (5600–5650 ⇒ +600، 5250–5725 ⇒ +60)', () {
      expect(RadioEditPlanner.airTestSeconds(cfg(status: 'enabled', list: '5180,5500,5620')), 240);
      expect(RadioEditPlanner.airTestSeconds(cfg(status: 'enabled', list: '5180,5620,5500')), 780);
      expect(RadioEditPlanner.airTestSeconds(cfg(status: 'enabled', list: '5180,5200')), 180);
      expect(RadioEditPlanner.airTestSeconds(cfg(status: 'disabled', list: '5620')), 180);
    });
  });

  test('RadioPending: ما بقي من المهلة لا ينزل تحت الصفر، ومجهول الموعد null', () {
    final t0 = DateTime(2026, 12, 25, 16);
    final p = RadioPending(token: '*1', deadline: t0.add(const Duration(seconds: 90)));
    expect(p.remaining(t0), const Duration(seconds: 90));
    expect(p.remaining(t0.add(const Duration(seconds: 100))), Duration.zero);
    expect(const RadioPending(token: '*1', deadline: null).remaining(t0), isNull);
  });
}
