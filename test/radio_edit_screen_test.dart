import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/device_changes_api.dart';
import 'package:rad_mysvcs/api/radio_edit_session.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/models/radio_band.dart';
import 'package:rad_mysvcs/models/radio_edit.dart';
import 'package:rad_mysvcs/screens/network_devices/radio_edit/radio_edit_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/radio_edit/radio_edit_text.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'sim_el/sim_harness.dart';

/// «إعدادات الراديو» — الشاشة: الحال، النموذج وما سيتغيّر، التأكيد بأرقامه، نافذة التجربة (العدّ، هل انتقل الراديو، كم عاد)،
/// «ثبّت» و«أرجِع»، والسجلّ قبل الجهاز. المحرّكان في radio_edit_mikrotik_test و radio_edit_ubnt_test.

NetworkDevice _dev({String brand = 'mikrotik', String status = 'online', String name = 'سكتر الجنوب بالاسم الطويل على البرج'}) => NetworkDevice(
      id: 17013,
      adminId: '2',
      name: name,
      type: 'sector',
      brand: brand,
      model: brand == 'ubnt' ? 'PowerBeam M5 400' : 'BaseBox 5',
      ip: '10.200.187.13',
      port: 8728,
      protocol: brand == 'ubnt' ? 'ssh' : 'api',
      lastStatus: status,
      hasCredentials: true,
      createdAt: DateTime.utc(2026, 9, 1),
    );

/// جلسةٌ وهميّة بحالٍ تتغيّر — الخطّة تحسبها [RadioEditPlanner] الحقيقيّة، والشاشة لا تعرف الفرق.
class FakeSession implements RadioEditSession {
  FakeSession({this.isAp = true, this.clients = 12, this.kind = RadioEditKind.routerOs}) {
    if (kind == RadioEditKind.airOs) {
      // مفاتيح `system.cfg` كما قُرئت من PowerBeam M5 للمالك
      raw = {
        'radio.1.freq': '5810',
        'radio.1.chanbw': '40',
        'radio.1.ieee_mode': '11naht40plus',
        'radio.1.cwm.mode': '2',
        'radio.1.cwm.enable': '0',
        'radio.1.forbiasauto': '0',
        'radio.1.txpower': '26',
        'radio.1.dfs.status': 'enabled',
        'wireless.1.ssid': 'PB5',
        'wireless.1.scan_list.status': 'disabled',
        'wireless.1.scan_list.channels': '',
      };
      undo = const Duration(seconds: 180);
    }
  }

  @override
  final RadioEditKind kind;
  final bool isAp;
  int? clients;
  Map<String, String> raw = {
    '.id': '*5',
    'name': 'wlan1',
    'frequency': '5385',
    'channel-width': '20mhz',
    'band': '5ghz-a/n',
    'scan-list': '5200-5400',
    'tx-power-mode': 'default',
    'ssid': 'Tower-1',
  };
  RadioPending? pending;
  final log = <String>[];
  Object? applyThrows;
  Object? readThrows;
  bool applyLost = false;
  bool dead = false;
  bool? savedAnswer = true;
  Object? confirmThrows;
  Duration undo = const Duration(seconds: 90);
  DateTime Function() clock = DateTime.now;

  RadioEditState _state({required bool full}) {
    if (kind == RadioEditKind.airOs) {
      final f = int.parse(raw['radio.1.freq']!), w = int.parse(raw['radio.1.chanbw']!);
      final below = (raw['radio.1.ieee_mode'] ?? '').endsWith('minus') ? 1 : 0;
      return RadioEditState(
        kind: kind,
        iface: 'ath0',
        isAp: isAp,
        raw: Map.of(raw),
        freqMhz: f,
        widthMhz: w,
        blocksBelow: below,
        txPower: int.tryParse(raw['radio.1.txpower']!),
        ssid: raw['wireless.1.ssid']!,
        clients: isAp ? clients : null,
        liveBand: RadioBand.control(f, w, blocksBelow: w > 20 ? below : 0),
        allowedFreqs: full ? [for (var x = 5180; x <= 5825; x += 5) x] : const [],
        widths: const [5, 8, 10, 20, 30, 40],
        txMin: -4,
        txMax: 26,
        firmware: 'XW.ar934x.v6.3.11',
        pending: pending,
      );
    }
    final freq = int.tryParse(raw['frequency']!);
    final w = raw['channel-width']!;
    final band = RadioBand.fromMikrotikConfig(freq ?? 0, w);
    return RadioEditState(
      kind: kind,
      iface: 'wlan1',
      isAp: isAp,
      raw: Map.of(raw),
      freqMhz: freq,
      widthMhz: RadioBand.mikrotikWidth(w),
      blocksBelow: w.endsWith('eC') ? 1 : 0,
      txPower: raw['tx-power-mode'] == 'default' ? null : int.tryParse(raw['tx-power'] ?? ''),
      ssid: raw['ssid']!,
      scanList: raw['scan-list']!,
      clients: isAp ? clients : null,
      liveBand: band,
      allowedFreqs: full ? [for (var f = 5180; f <= 5825; f += 5) f] : const [],
      widths: const [5, 10, 20, 40, 80],
      pending: pending,
    );
  }

  @override
  Duration undoAfter(RadioEditState now, RadioPlan plan) => undo;

  @override
  Future<RadioEditState> read({bool full = true}) async {
    log.add(full ? 'read' : 'probe');
    if (readThrows != null) throw readThrows!;
    if (dead) throw RadioEditException('انقطعت الجلسة مع الجهاز', code: 'net');
    return _state(full: full);
  }

  @override
  Future<RadioPending> apply(RadioPlan plan, RadioEditState now, {Duration? undoAfter}) async {
    log.add('apply ${plan.set}');
    if (applyThrows != null) throw applyThrows!;
    raw = {...raw, ...plan.set};
    pending = RadioPending(token: '*1F', deadline: clock().add(undo), undo: Map.of(plan.undo));
    if (applyLost) {
      dead = true;
      throw RadioLinkLost(pending!);
    }
    return pending!;
  }

  /// المهلة انتهت: الجهاز يعيد إعداده وحده. [reboot]: يوبيكويتي يفعلها بإعادة تشغيل نفسه — لا يُوصَل حتى [dead] = false.
  void expire({bool reboot = false}) {
    final p = pending;
    if (p == null) return;
    raw = {...raw, ...p.undo};
    pending = null;
    if (reboot) dead = true;
  }

  @override
  Future<void> confirm(RadioPending p) async {
    log.add('confirm');
    if (confirmThrows != null) throw confirmThrows!;
    if (pending == null) throw RadioEditException('انتهت المهلة قبل التثبيت — رجع الجهاز لإعداده السابق', code: 'expired');
    pending = null;
  }

  @override
  Future<void> revert(RadioPending p) async {
    log.add('revert');
    raw = {...raw, ...p.undo};
    pending = null;
  }

  @override
  Future<bool?> saved() async => savedAnswer;

  @override
  Future<bool> reconnect() async {
    log.add('reconnect');
    return !dead;
  }

  @override
  Future<void> close() async => log.add('close');
}

String _plain(String s) => s.replaceAll(RegExp('[\u2066-\u2069\u2060]'), '');

void main() {
  setUpAll(simSetUpAll);

  late FakeSession dev;
  late List<String> journal;
  late DateTime now;

  setUp(() async {
    await simSetUp();
    PermissionsService.debugSet(isEmployee: false);
    now = DateTime(2026, 12, 25, 16, 40);
    dev = FakeSession()..clock = () => now;
    journal = [];
    RadioEditSessions.opener = (d, iface) async => dev;
    RadioEditScreen.clock = () => now;
    DeviceChangesApi.startCall = (id, body) async {
      journal.add('start $id ${body['after']} undo=${body['undo_seconds']} lines=${(body['lines'] as List).length}');
      return 77;
    };
    DeviceChangesApi.finishCall = (id, body) async => journal.add('finish $id ${body['outcome']}');
  });

  tearDown(() {
    RadioEditSessions.resetForTest();
    RadioEditScreen.resetForTest();
    DeviceChangesApi.resetForTest();
    PermissionsService.debugReset();
  });

  Future<void> open(WidgetTester t, {NetworkDevice? d, double width = 390, bool dark = true, double scale = 1, int? suggest}) async {
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpSim(t, SimVariant(width, dark: dark), settle: false, home: (_) => RadioEditScreen(device: d ?? _dev(), suggestFreq: suggest));
    t.view.physicalSize = Size(width, 3200);
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  }

  String textOf(WidgetTester t, String key) => _plain(t.widget<Text>(find.byKey(ValueKey(key))).data!);
  bool has(String key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty;
  FilledButton filled(WidgetTester t, String key) => t.widget<FilledButton>(find.byKey(ValueKey(key)));

  /// يطبّق التغيير المملوء: الزرّ ثمّ «طبّق» في التأكيد.
  Future<void> apply(WidgetTester t) async {
    await t.tap(find.byKey(const ValueKey('radio-apply')));
    await t.pumpAndSettle();
    await t.tap(find.text('طبّق'));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
  }

  /// نبضة متابعة واحدة (الساعة تتقدّم معها).
  Future<void> beat(WidgetTester t, {int seconds = 3}) async {
    now = now.add(Duration(seconds: seconds));
    await t.pump(Duration(seconds: seconds));
    await t.pump(const Duration(milliseconds: 50));
  }

  group('النصوص', () {
    test('المهلة والعدّ وعرض القناة', () {
      expect(radioUndoText(const Duration(seconds: 90)), 'دقيقة ونصف');
      expect(radioUndoText(const Duration(seconds: 180)), '3 دقائق');
      expect(_plain(radioUndoText(const Duration(seconds: 780))), '13 دقيقة');
      expect(radioUndoText(const Duration(seconds: 120)), 'دقيقتين');
      expect(_plain(radioCountdownText(const Duration(seconds: 72))), '1:12');
      expect(_plain(radioCountdownText(const Duration(seconds: -5))), '0:00');
      // باسمه في واجهة الجهاز: ميكروتك C/e كـWinbox، ويوبيكويتي Upper/Lower (المالك ٢٦ ديسمبر).
      const ros = RadioEditKind.routerOs, air = RadioEditKind.airOs;
      expect(_plain(radioWidthLabel(20, 0, ros)), '20');
      expect(_plain(radioWidthLabel(40, 0, ros)), '40 Ce');
      expect(_plain(radioWidthLabel(40, 1, ros)), '40 eC');
      expect(_plain(radioWidthLabel(40, null, ros)), '40');
      expect(_plain(radioWidthLabel(80, 0, ros)), '80 Ceee');
      expect(_plain(radioWidthLabel(80, 2, ros)), '80 eeCe');
      expect(_plain(radioWidthLabel(80, 3, ros)), '80 eeeC');
      expect(_plain(radioWidthLabel(40, 0, air)), '40 Upper');
      expect(_plain(radioWidthLabel(40, 1, air)), '40 Lower');
      expect(_plain(radioWidthLabel(40, null, air)), '40');
      expect(_plain(radioWidthLabel(30, 0, air)), '30', reason: '30 ليست مضاعفاً للعشرين — لا «الموضع 1 من 1»');
      expect(_plain(radioWidthLabel(80, 7, ros)), '80', reason: 'موضعٌ خارج العرض لا يُخترع');
    });
    test('هل انتقل الراديو، وكم عاد من المتّصلين', () {
      final want = RadioBand.control(5700, 20);
      expect(radioOnBandText(want, RadioBand.control(5700, 20)).ok, isTrue);
      expect(_plain(radioOnBandText(want, RadioBand.control(5385, 20)).text), 'الراديو لم ينتقل بعد — ما زال على 5385 / 20');
      expect(radioOnBandText(want, null).ok, isFalse);
      expect(radioReturnedText(0, 0), isNull);
      expect(radioReturnedText(null, 3), isNull);
      expect(_plain(radioReturnedText(12, 9)!.text), 'عاد 9 من 12');
      expect(_plain(radioReturnedText(12, 0)!.text), 'لم يعد أحدٌ بعد من 12');
      expect(radioReturnedText(12, 13)!.ok, isTrue);
      expect(radioReturnedText(12, null)!.ok, isFalse);
    });
  });

  group('النموذج', () {
    for (final (name, width, dark, scale) in [
      ('390 ليل', 390.0, true, 1.0),
      ('390 فاتح', 390.0, false, 1.0),
      ('320 × خطّ 1.2 ليل', 320.0, true, 1.2),
      ('320 × خطّ 1.2 فاتح', 320.0, false, 1.2),
    ]) {
      testWidgets('$name: الحال والحقول وما سيتغيّر بلا فيضان', (t) async {
        await open(t, width: width, dark: dark, scale: scale, suggest: 5700);
        await t.tap(find.byKey(const ValueKey('radio-more')));
        await t.pump(const Duration(milliseconds: 200));
        expect(t.takeException(), isNull);
        expect(textOf(t, 'radio-now-band'), '5385 / 20 · بثّ');
        expect(textOf(t, 'radio-now-clients'), '12 متّصلاً الآن');
        expect(textOf(t, 'radio-now-power'), 'افتراضيّ الجهاز');
        for (final k in ['radio-freq', 'radio-power', 'radio-ssid', 'radio-scan', 'radio-width-20-0', 'radio-width-40-0', 'radio-width-40-1', 'radio-apply']) {
          expect(has(k), isTrue, reason: k);
        }
        expect(has('radio-width-80-0'), isFalse, reason: 'band بلا ac');
        await close(t);
      });
    }

    testWidgets('«انقل للقناة»: التردّد المقترح مملوءٌ، وما سيتغيّر يقوله — وبلا اقتراحٍ «لا تغيير بعد» والزرّ معطّل', (t) async {
      await open(t, suggest: 5700);
      expect(t.widget<TextField>(find.byKey(const ValueKey('radio-freq'))).controller!.text, '5700');
      expect(textOf(t, 'radio-line-التردّد'), 'التردّد: 5385 ← 5700');
      expect(filled(t, 'radio-apply').onPressed, isNotNull);
      await close(t);

      await open(t);
      expect(t.widget<TextField>(find.byKey(const ValueKey('radio-freq'))).controller!.text, '5385');
      expect(has('radio-no-change'), isTrue);
      expect(filled(t, 'radio-apply').onPressed, isNull);
      await close(t);
    });

    testWidgets('العرض والباور والاسم: كلّ حقلٍ ببنده — والقيمة المرفوضة تُقال بسببها والزرّ معطّل', (t) async {
      await open(t);
      await t.tap(find.byKey(const ValueKey('radio-width-40-1')));
      await t.enterText(find.byKey(const ValueKey('radio-power')), '١٨');
      await t.tap(find.byKey(const ValueKey('radio-more')));
      await t.pump(const Duration(milliseconds: 200));
      await t.enterText(find.byKey(const ValueKey('radio-ssid')), 'Tower-2');
      await t.pump(const Duration(milliseconds: 100));
      expect(textOf(t, 'radio-line-عرض القناة'), 'عرض القناة: 20 ← 40 eC');
      expect(textOf(t, 'radio-line-قدرة الإرسال'), 'قدرة الإرسال: افتراضيّ الجهاز ← 18 dBm');
      expect(textOf(t, 'radio-line-اسم الشبكة'), 'اسم الشبكة: Tower-1 ← Tower-2');

      await t.enterText(find.byKey(const ValueKey('radio-freq')), '5999');
      await t.pump(const Duration(milliseconds: 100));
      expect(textOf(t, 'radio-plan-error'), 'التردّد 5999 خارج ما يقبله هذا الجهاز (بلده ووضع تردّده)');
      expect(filled(t, 'radio-apply').onPressed, isNull);
      await close(t);
    });

    testWidgets('محطّة: لا حقل تردّد — وبسببه', (t) async {
      dev = FakeSession(isAp: false)..clock = () => now;
      await open(t);
      expect(has('radio-freq'), isFalse);
      expect(textOf(t, 'radio-station'), 'هذا الراديو محطّة: تردّده يتبع نقطة الوصول — يُغيَّر من جهاز البثّ.');
      expect(textOf(t, 'radio-now-band'), '5385 / 20 · محطّة');
      await close(t);
    });

    testWidgets('موظّفٌ بلا «تعديل الأجهزة»: الزرّ مقفلٌ بسببه لا مخفيّ — ولا سجلّ ولا جهاز', (t) async {
      PermissionsService.debugSet(isEmployee: true, permissions: {'devices.view': true, 'devices.manage': true});
      await open(t, suggest: 5700);
      expect(textOf(t, 'radio-locked'), 'تعديل إعدادات الأجهزة يحتاج صلاحيّة «تعديل الأجهزة»');
      expect(find.descendant(of: find.byKey(const ValueKey('radio-apply')), matching: find.byIcon(LucideIcons.lock300)), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('radio-apply')));
      await t.pump(const Duration(milliseconds: 300));
      expect(journal, isEmpty);
      expect(dev.log.where((l) => l.startsWith('apply')), isEmpty);
      await close(t);

      PermissionsService.debugSet(isEmployee: true, permissions: {'devices.view': true, RadioEditScreen.permission: true});
      await open(t, suggest: 5700);
      expect(has('radio-apply-hint'), isTrue);
      await close(t);
    });

    testWidgets('تعذّرت القراءة: السبب وزرّ إعادة؛ وجهازٌ غير متّصل لا يُقرأ أصلاً', (t) async {
      dev.readThrows = RadioEditException('التعديل يحتاج منفذ الـAPI (8728) مفتوحاً على الجهاز (IP ← Services ← api)', code: 'net');
      await open(t);
      expect(find.text('التعديل يحتاج منفذ الـAPI (8728) مفتوحاً على الجهاز (IP ← Services ← api)'), findsOneWidget);
      dev.readThrows = null;
      await t.tap(find.byKey(const ValueKey('radio-retry')));
      await t.pump(const Duration(milliseconds: 200));
      await t.pump(const Duration(milliseconds: 200));
      expect(has('radio-form'), isTrue);
      await close(t);

      dev.log.clear();
      await open(t, d: _dev(status: 'offline'));
      expect(has('radio-form'), isFalse);
      expect(dev.log, isEmpty);
      await close(t);
    });
  });

  group('التطبيق ونافذة التجربة', () {
    testWidgets('🚨 التأكيد بأرقامه أوّلاً، والإلغاء لا يسجّل ولا يلمس الجهاز', (t) async {
      await open(t, suggest: 5700);
      await t.tap(find.byKey(const ValueKey('radio-apply')));
      await t.pumpAndSettle();
      final msg = _plain(t.widgetList<Text>(find.byType(Text)).map((x) => x.data ?? '').firstWhere((x) => x.contains('إن لم تثبّته خلال')));
      expect(msg, contains('التردّد: 5385 ← 5700'));
      expect(msg, contains('المتّصلون على هذا الراديو ينقطعون ثمّ يعودون على الإعداد الجديد'));
      expect(msg, contains('إن لم تثبّته خلال دقيقة ونصف يعود الجهاز وحده لإعداده الحاليّ.'));
      await t.tap(find.text('إلغاء'));
      await t.pumpAndSettle();
      expect(journal, isEmpty);
      expect(dev.log.where((l) => l.startsWith('apply')), isEmpty);
      await close(t);
    });

    testWidgets('السجلّ قبل الجهاز؛ ثمّ العدّ وحال الراديو والعائدون — و«ثبّت» يُنهيها', (t) async {
      await open(t, suggest: 5700);
      await apply(t);
      expect(journal, ['start 17013 {frequency: 5700} undo=90 lines=1']);
      expect(dev.log.last, 'apply {frequency: 5700}');
      expect(has('radio-armed'), isTrue);
      expect(has('radio-form'), isFalse, reason: 'لا تعديل ثانٍ فوق تجربةٍ قائمة');
      expect(textOf(t, 'radio-countdown'), 'يعود الجهاز وحده بعد 1:30 ما لم تثبّته.');
      expect(has('radio-waiting'), isTrue);
      expect(filled(t, 'radio-confirm').onPressed, isNull, reason: 'لا تثبيت قبل أن يُقرأ الجهاز بعد التغيير');

      dev.clients = 9;
      await beat(t);
      expect(textOf(t, 'radio-countdown'), 'يعود الجهاز وحده بعد 1:27 ما لم تثبّته.');
      expect(textOf(t, 'radio-band'), 'الراديو انتقل إلى 5700 / 20');
      expect(textOf(t, 'radio-returned'), 'عاد 9 من 12');
      expect(textOf(t, 'radio-now-band'), '5700 / 20 · بثّ');
      dev.clients = 12;
      await beat(t);
      expect(textOf(t, 'radio-returned'), 'عاد المتّصلون كلّهم (12)');

      await t.tap(find.byKey(const ValueKey('radio-confirm')));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      expect(textOf(t, 'radio-outcome-title'), 'تمّ تثبيت التغيير');
      expect(textOf(t, 'radio-outcome-detail'), 'الإعداد الجديد محفوظٌ على الجهاز.');
      expect(journal.last, 'finish 77 confirmed');
      expect(dev.pending, isNull);
      expect(has('radio-armed'), isFalse);
      await close(t);
      expect(journal.where((j) => j.contains('left')), isEmpty);
    });

    testWidgets('«أرجِع الإعداد السابق الآن»: الجهاز على قديمه والسجلّ يقول ذلك', (t) async {
      await open(t, suggest: 5700);
      await apply(t);
      await beat(t);
      await t.tap(find.byKey(const ValueKey('radio-revert')));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      expect(textOf(t, 'radio-outcome-title'), 'أُعيد الإعداد السابق');
      expect(textOf(t, 'radio-now-band'), '5385 / 20 · بثّ');
      expect((dev.raw['frequency'], journal.last), ('5385', 'finish 77 reverted'));
      await close(t);
    });

    testWidgets('لم يُثبَّت: الجهاز عاد وحده ⇒ النتيجة تقول ذلك والسجلّ «auto_reverted»', (t) async {
      await open(t, suggest: 5700);
      await apply(t);
      await beat(t);
      dev.expire();
      await beat(t);
      expect(textOf(t, 'radio-outcome-title'), 'انتهت المهلة — عاد الجهاز لإعداده السابق');
      expect(textOf(t, 'radio-now-band'), '5385 / 20 · بثّ');
      expect(journal.last, 'finish 77 auto_reverted');
      await close(t);
    });

    testWidgets('«ثبّت» بعد فوات المهلة: يقول انتهت — لا «ثُبّت»', (t) async {
      await open(t, suggest: 5700);
      await apply(t);
      await beat(t);
      dev.pending = null; // انتهت بين النبضة والضغط
      await t.tap(find.byKey(const ValueKey('radio-confirm')));
      await t.pump(const Duration(milliseconds: 300));
      expect(textOf(t, 'radio-outcome-title'), 'انتهت المهلة قبل التثبيت');
      expect(journal.last, 'finish 77 auto_reverted');
      await close(t);
    });

    testWidgets('ثُبّت والحفظ لم يتأكّد (يوبيكويتي): يُقال بلا ادّعاء', (t) async {
      dev.savedAnswer = false;
      await open(t, suggest: 5700);
      await apply(t);
      await beat(t);
      await t.tap(find.byKey(const ValueKey('radio-confirm')));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      expect(textOf(t, 'radio-outcome-title'), 'تمّ تثبيت التغيير');
      expect(textOf(t, 'radio-outcome-detail'), contains('لم يتأكّد بعد'));
      await close(t);
    });

    testWidgets('الخادم رفض التسجيل (صلاحيّة / موقوفة): لا يُلمس الجهاز والسبب يُعرض', (t) async {
      DeviceChangesApi.startCall = (id, body) async => throw DeviceChangeRefused('تعديل إعدادات الأجهزة موقوفٌ الآن', code: 'DEVICE_CONFIG_OFF');
      await open(t, suggest: 5700);
      await apply(t);
      expect(textOf(t, 'radio-error'), 'تعديل إعدادات الأجهزة موقوفٌ الآن');
      expect(dev.log.where((l) => l.startsWith('apply')), isEmpty);
      expect(has('radio-form'), isTrue);
      await close(t);
    });

    testWidgets('الجهاز رفض (حساب قراءةٍ فقط): يُعرض سببه، والسجلّ «failed»، والنموذج باقٍ', (t) async {
      dev.applyThrows = RadioEditException('حساب الجهاز المحفوظ للقراءة فقط — التعديل يحتاج حساباً له صلاحيّة الكتابة (write) على الراوتر', code: 'perm');
      await open(t, suggest: 5700);
      await apply(t);
      expect(textOf(t, 'radio-error'), contains('للقراءة فقط'));
      expect(journal.last, 'finish 77 failed');
      expect(has('radio-armed'), isFalse);
      await close(t);
    });

    testWidgets('انقطع الاتّصال بعد التسليح: العدّ ظاهرٌ والتثبيت معطّل — ثمّ يعود الاتّصال فيُقرأ الحال', (t) async {
      dev.applyLost = true;
      await open(t, suggest: 5700);
      await apply(t);
      expect(has('radio-armed'), isTrue);
      expect(textOf(t, 'radio-link-down'), 'انقطع الاتّصال بالجهاز — يُعاد الاتّصال…');
      expect(filled(t, 'radio-confirm').onPressed, isNull);
      await beat(t);
      expect(dev.log, contains('reconnect'));
      dev.dead = false;
      await beat(t);
      expect(has('radio-link-down'), isFalse);
      expect(textOf(t, 'radio-band'), 'الراديو انتقل إلى 5700 / 20');
      expect(filled(t, 'radio-confirm').onPressed, isNotNull);
      await close(t);
      expect(journal.last, 'finish 77 left', reason: 'أُغلقت والتراجع مسلَّح');
    });

    testWidgets('انقطاعٌ يتجاوز المهلة وهامشها: المآل «لم يُعرف» — لا «ثُبّت» ولا «رجع»', (t) async {
      dev.applyLost = true;
      await open(t, suggest: 5700);
      await apply(t);
      await beat(t, seconds: 90);
      expect(textOf(t, 'radio-countdown'), 'انتهت المهلة — الجهاز يعود الآن لإعداده السابق.');
      expect(has('radio-outcome'), isFalse, reason: 'ما زال داخل الهامش');
      await beat(t, seconds: 78);
      await beat(t);
      expect(textOf(t, 'radio-outcome-title'), 'انقطع الاتّصال بالجهاز ولم يُعرف مآل التغيير');
      expect(journal.last, 'finish 77 lost');
      await close(t);
    });

    testWidgets('تغييرٌ معلّق وُجد عند الفتح: يُعرض ليُحسم — بلا نموذج', (t) async {
      dev.raw['frequency'] = '5700';
      dev.pending = RadioPending(token: '*1F', deadline: now.add(const Duration(seconds: 40)), undo: const {'frequency': '5385'});
      await open(t);
      expect(find.text('تغييرٌ لم يُثبَّت على هذا الجهاز'), findsOneWidget);
      expect(textOf(t, 'radio-countdown'), 'يعود الجهاز وحده بعد 0:40 ما لم تثبّته.');
      expect(has('radio-form'), isFalse);
      await t.tap(find.byKey(const ValueKey('radio-revert')));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      expect(textOf(t, 'radio-outcome-title'), 'أُعيد الإعداد السابق');
      expect(dev.raw['frequency'], '5385');
      await close(t);
    });

    testWidgets('الخروج والتجربة قائمة: يُسأل أوّلاً — و«ابقَ» يُبقي', (t) async {
      await open(t, suggest: 5700);
      await apply(t);
      await beat(t);
      final nav = t.state<NavigatorState>(find.byType(Navigator).first);
      await nav.maybePop();
      await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
      expect(find.text('إن خرجت الآن يعود الجهاز وحده لإعداده السابق عند انتهاء المهلة.'), findsOneWidget);
      await t.tap(find.text('ابقَ'));
      await t.pump(const Duration(milliseconds: 400));
      await t.pump(const Duration(milliseconds: 400));
      expect(has('radio-armed'), isTrue);
      await close(t);
    });
  });

  group('يوبيكويتي: الرجوع وحده بإعادة تشغيل الجهاز (قيس حيّاً ٢٥ ديسمبر)', () {
    setUp(() {
      dev = FakeSession(kind: RadioEditKind.airOs)..clock = () => now;
    });

    testWidgets('🚨 يُقال قبل التطبيق وأثناء العدّ وعند الخروج: «يعيد الجهاز تشغيل نفسه»', (t) async {
      await open(t, d: _dev(brand: 'ubnt'), suggest: 5790);
      expect(textOf(t, 'radio-apply-hint'), 'يُطبَّق التغيير تجربةً، وإن لم تثبّته يعيد الجهاز تشغيل نفسه ويعود لإعداده الحاليّ.');
      await t.tap(find.byKey(const ValueKey('radio-apply')));
      await t.pumpAndSettle();
      final msg = _plain(t.widgetList<Text>(find.byType(Text)).map((x) => x.data ?? '').firstWhere((x) => x.contains('إن لم تثبّته خلال')));
      expect(msg, contains('التردّد: 5810 ← 5790'));
      expect(msg, contains('إن لم تثبّته خلال 3 دقائق يعيد الجهاز تشغيل نفسه ويعود لإعداده الحاليّ.'));
      expect(msg, contains('وزرّ «أرجِع الإعداد السابق الآن» يعيده قبل انتهاء المهلة بلا إعادة تشغيل.'));
      await t.tap(find.text('طبّق'));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      expect(journal, ['start 17013 {radio.1.freq: 5790} undo=180 lines=1']);
      expect(textOf(t, 'radio-countdown'), 'يعيد الجهاز تشغيل نفسه بعد 3:00 ما لم تثبّته.');
      expect(find.textContaining('يعيد الجهاز تشغيل نفسه عند انتهاء المهلة ويعود لإعداده السابق'), findsOneWidget);
      final nav = t.state<NavigatorState>(find.byType(Navigator).first);
      await nav.maybePop();
      await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
      expect(find.text('إن خرجت الآن يعيد الجهاز تشغيل نفسه عند انتهاء المهلة ويعود لإعداده السابق.'), findsOneWidget);
      await t.tap(find.text('ابقَ'));
      await t.pump(const Duration(milliseconds: 400));
      await t.pump(const Duration(milliseconds: 400));
      await close(t);
    });

    testWidgets('تغيير العرض يعيد تشغيل خدمات الجهاز: الانقطاع يُسمّى باسمه، ثمّ العدّ يتبع عدّ الجهاز نفسه', (t) async {
      await open(t, d: _dev(brand: 'ubnt'));
      await t.tap(find.byKey(const ValueKey('radio-width-20-0')));
      await t.pump(const Duration(milliseconds: 200));
      await apply(t);
      expect(has('radio-armed'), isTrue);
      dev.dead = true; // SSH سقط: الجهاز يعيد تشغيل خدماته
      await beat(t);
      expect(textOf(t, 'radio-link-down'), 'الجهاز يطبّق الإعداد ويعيد تشغيل خدماته — يعود خلال نحو نصف دقيقة…');
      expect(filled(t, 'radio-confirm').onPressed, isNull);
      await beat(t, seconds: 30);
      // عاد، وعدّه بدأ بعد أن طبّق: في قفله 175 ونحن عند الثانية 36
      dev.dead = false;
      dev.pending = RadioPending(token: 'testmode', deadline: now.add(const Duration(seconds: 3 + 175)), undo: dev.pending!.undo);
      await beat(t);
      expect(has('radio-link-down'), isFalse);
      expect(textOf(t, 'radio-countdown'), 'يعيد الجهاز تشغيل نفسه بعد 2:55 ما لم تثبّته.', reason: 'عدّ الجهاز لا عدّنا (كان سيقول 2:24)');
      expect(textOf(t, 'radio-band'), 'الراديو انتقل إلى 5810 / 20');
      expect(filled(t, 'radio-confirm').onPressed, isNotNull);
      // انقطاعٌ بعد الدقيقة الأولى ليس إعادة تشغيل خدمات
      await beat(t, seconds: 40);
      dev.dead = true;
      await beat(t);
      expect(textOf(t, 'radio-link-down'), 'انقطع الاتّصال بالجهاز — يُعاد الاتّصال…');
      dev.dead = false;
      await beat(t);
      await close(t);
    });

    testWidgets('🚨 لم يُثبَّت: الجهاز يعيد تشغيل نفسه (يغيب بعد المهلة) — لا «لم يُعرف المآل» قبل أن يقوم، ثمّ «عاد لإعداده»', (t) async {
      await open(t, d: _dev(brand: 'ubnt'), suggest: 5790);
      await apply(t);
      await beat(t);
      await beat(t, seconds: 177);
      expect(textOf(t, 'radio-countdown'), 'انتهت المهلة — الجهاز يعيد تشغيل نفسه الآن ويعود لإعداده السابق.');
      dev.expire(reboot: true);
      await beat(t);
      await beat(t, seconds: 80);
      expect(has('radio-outcome'), isFalse, reason: 'جهازٌ يقلع بعد المهلة ليس مآلاً مجهولاً (هامش ميكروتك 75 ث كان سيُنهيها هنا)');
      dev.dead = false; // قام الجهاز
      await beat(t);
      await beat(t);
      expect(textOf(t, 'radio-outcome-title'), 'انتهت المهلة — عاد الجهاز لإعداده السابق');
      expect(textOf(t, 'radio-outcome-detail'), 'لم يُثبَّت التغيير في وقته فأعاد الجهاز تشغيل نفسه وعاد لإعداده المحفوظ.');
      expect(textOf(t, 'radio-now-band'), '5810 / 40 · بثّ');
      expect(journal.last, 'finish 77 auto_reverted');
      await close(t);
    });

    testWidgets('جهازٌ لم يقم بعد المهلة وهامش إعادة التشغيل: المآل «لم يُعرف»', (t) async {
      await open(t, d: _dev(brand: 'ubnt'), suggest: 5790);
      await apply(t);
      await beat(t);
      dev.expire(reboot: true);
      await beat(t, seconds: 180);
      await beat(t, seconds: 155);
      await beat(t);
      expect(textOf(t, 'radio-outcome-title'), 'انقطع الاتّصال بالجهاز ولم يُعرف مآل التغيير');
      expect(journal.last, 'finish 77 lost');
      await close(t);
    });
  });
}
