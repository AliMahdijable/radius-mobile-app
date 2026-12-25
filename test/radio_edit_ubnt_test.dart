import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/mikrotik_radio_edit.dart' show RadioLinkLost;
import 'package:rad_mysvcs/api/ubnt_radio_edit.dart';
import 'package:rad_mysvcs/models/radio_edit.dart';

import 'support/airos_cfg_fake.dart';

/// «تعديل إعدادات الراديو» على يوبيكويتي airOS 6 — الجلسة الحقيقيّة أمام جهازٍ وهميّ بنسخ الإعداد الثلاث وقفل وضع التجربة
/// ([FakeAirCfg]): التعديل يُكتب في المطلوب وحده، يُطبَّق بلا حفظ، ويرجع وحده ما لم يُثبَّت.
void main() {
  late FakeAirCfg dev;
  final t0 = DateTime(2026, 12, 25, 16, 40);
  final creds = {'user': 'ubnt', 'pass': 'x'};

  setUp(() {
    dev = FakeAirCfg();
    UbntRadioEdit.connect = dev.connect;
    UbntRadioEdit.clock = () => t0;
    UbntRadioEdit.pause = (_) async {};
  });
  tearDown(UbntRadioEdit.resetForTest);

  Future<UbntRadioEdit> open() => UbntRadioEdit.open(ip: '10.0.0.5', creds: creds);
  Matcher fails(String part, {String? code}) => throwsA(isA<RadioEditException>()
      .having((e) => e.message, 'message', contains(part))
      .having((e) => e.code, 'code', code ?? anything));
  List<String> writes() => dev.sent.where(UbntRadioEdit.isWrite).toList();

  group('القراءة', () {
    test('إعداد الراديو وحدود الجهاز بأمرٍ واحد — ولا كتابة', () async {
      dev.stations = 3;
      final s = await open();
      final st = await s.read();
      expect((st.kind, st.iface, st.isAp, st.freqMhz, st.widthMhz, st.blocksBelow, st.txPower, st.ssid, st.clients),
          (RadioEditKind.airOs, 'ath0', true, 5810, 40, 0, 26, 'PB5', 3));
      expect('${st.band}', '5810/40 [5800–5840]');
      expect('${st.liveBand}', '5810/40 [5800–5840]');
      expect((st.allowedFreqs.first, st.allowedFreqs.last, st.allowedFreqs.length), (4920, 6100, 237));
      expect(st.widths, [5, 8, 10, 20, 30, 40]);
      expect((st.txMin, st.txMax), (-4, 26));
      expect(st.pending, isNull);
      expect(dev.sent, [UbntRadioEdit.cmdRead]);
      s.close();
    });
    test('عرض 40 لأسفل، والمحطّة بقائمة تردّداتها', () async {
      dev = FakeAirCfg(radio: {
        'radio.1.ieee_mode': '11naht40',
        'radio.1.cwm.mode': '1',
        'radio.1.mode': 'managed',
        'wireless.1.scan_list.status': 'enabled',
        'wireless.1.scan_list.channels': '5700,5720',
      });
      UbntRadioEdit.connect = dev.connect;
      final s = await open();
      final st = await s.read();
      expect((st.isAp, st.blocksBelow, st.scanList, st.clients), (false, null, '5700,5720', null));
      s.close();
    });
    test('airOS 8 و5 ومخرجٌ ليس mca-status: يُرفض باسم إصداره', () async {
      for (final fw in ['WA.ar934x.v8.7.11.46972.220614.0420', 'XM.v5.6.15', '']) {
        dev.fw = fw;
        final s = await open();
        await expectLater(s.read(), fails('airOS 6', code: 'unsupported'));
        s.close();
      }
      expect(writes(), isEmpty);
    });
    test('أسماء الدخول الاحتياطيّة عند الفتح وحده؛ وجهازٌ لا يُوصل لا يجرّب اسماً ثانياً', () async {
      dev.goodUser = 'admin';
      final s = await UbntRadioEdit.open(ip: '10.0.0.5', creds: {'user': 'mahdi', 'pass': 'x'});
      expect(dev.connects, 3); // mahdi · ubnt · admin
      s.close();
      dev.connects = 0;
      dev.unreachable = true;
      await expectLater(open(), fails('SSH', code: 'net'));
      expect(dev.connects, 1);
      dev.unreachable = false;
      dev.goodUser = 'nobody';
      await expectLater(open(), fails('كلمة المرور', code: 'auth'));
      await expectLater(UbntRadioEdit.open(ip: '10.0.0.5', creds: const {}), fails('بيانات الدخول', code: 'auth'));
    });
  });

  group('التطبيق بوضع التجربة', () {
    test('التردّد: يُكتب في المطلوب وحده، قفل 180، يُطبَّق بلا حفظ — والفلاش كما هو', () async {
      final s = await open();
      final st = await s.read();
      final plan = RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700));
      final lines = dev.cfg.length;
      final p = await s.apply(plan, now: st);
      expect(writes(), [UbntRadioEdit.editCommand({'radio.1.freq': '5700'}), UbntRadioEdit.armCommand(180)]);
      expect((dev.value('radio.1.freq'), dev.applied('radio.1.freq'), dev.saved('radio.1.freq')), ('5700', '5700', '5810'));
      expect(dev.cfg.length, lines, reason: 'لا سطر زاد ولا نقص');
      expect(dev.value('users.1.name'), 'ubnt', reason: 'ما عدا مفاتيحنا لم يُمسّ');
      expect((dev.lock, dev.bak != null), (180, true));
      expect((p.token, p.deadline), ('testmode', t0.add(const Duration(seconds: 180))));
      expect(p.undo, {'radio.1.freq': '5810'});
      final after = await s.read(full: false);
      expect((after.freqMhz, after.liveBand!.controlMhz, after.pending!.deadline), (5700, 5700, t0.add(const Duration(seconds: 180))));
      s.close();
    });
    test('DFS والتردّد 5620: مهلة الجهاز 780 ثانية كما تحسبها صفحته', () async {
      final s = await open();
      final st = await s.read();
      final p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5620)), now: st);
      expect(writes().last, UbntRadioEdit.armCommand(780));
      expect(p.deadline, t0.add(const Duration(seconds: 780)));
      s.close();
    });
    test('40 ⇒ 20 مع باورٍ واسم: كلّ مفتاحٍ بقيمته، والبقيّة كما هي', () async {
      final s = await open();
      final st = await s.read();
      await s.apply(RadioEditPlanner.plan(st, const RadioTarget(widthMhz: 20, txPower: 18, ssid: "PB'5 x")), now: st);
      expect(
          (dev.value('radio.1.chanbw'), dev.value('radio.1.ieee_mode'), dev.value('radio.1.cwm.mode'), dev.value('radio.1.txpower'), dev.value('wireless.1.ssid')),
          ('20', '11naht20', '0', '18', "PB'5 x"));
      expect(dev.value('radio.1.freq'), '5810');
      s.close();
    });
    test('«ثبّت»: يُلغى القفل ويُحفظ المطبَّق في الفلاش، وتُمحى نسختنا', () async {
      final s = await open();
      final st = await s.read();
      final p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)), now: st);
      await s.confirm(p);
      expect((dev.lock, dev.saved('radio.1.freq'), dev.bak), (null, '5700', null));
      expect(await s.saved(), isTrue);
      expect((await s.read(full: false)).pending, isNull);
      s.close();
    });
    test('الحفظ جارٍ ⇒ saved() لا يدّعي (null)، ومحفوظٌ غير المطبَّق ⇒ false', () async {
      final s = await open();
      dev.saving = true;
      expect(await s.saved(), isNull);
      dev.saving = false;
      dev.flash = [...dev.flash.where((l) => !l.startsWith('radio.1.freq=')), 'radio.1.freq=5999'];
      expect(await s.saved(), isFalse);
      s.close();
    });
    test('«ارجع الآن»: المحفوظ يعود مطلوباً ومطبَّقاً، والقفل يُمحى', () async {
      final s = await open();
      final st = await s.read();
      final p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700, widthMhz: 20)), now: st);
      await s.revert(p);
      expect((dev.value('radio.1.freq'), dev.applied('radio.1.freq'), dev.applied('radio.1.chanbw'), dev.lock, dev.bak), ('5810', '5810', '40', null, null));
      s.close();
    });
    test('الرجوع والفلاش لا يُقرأ: نسختنا قبل التعديل — لا إعداد المصنع', () async {
      final s = await open();
      final st = await s.read();
      final p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)), now: st);
      dev.flashRestoreFails = true;
      await s.revert(p);
      expect((dev.value('radio.1.freq'), dev.applied('radio.1.freq')), ('5810', '5810'));
      expect(UbntRadioEdit.cmdRevert.contains('default.cfg'), isFalse);
      s.close();
    });
    test('لم يُثبَّت: الجهاز يعيد تشغيل نفسه ويعود لإعداده المحفوظ — الجلسة تسقط، وبعد قيامه «ثبّت» يقول انتهت المهلة', () async {
      final s = await open();
      final st = await s.read();
      final p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)), now: st);
      dev.expire(boot: false);
      expect((dev.applied('radio.1.freq'), dev.saved('radio.1.freq'), dev.bak, dev.reboots), ('5810', '5810', null, 1));
      await expectLater(s.read(full: false), fails('انقطعت الجلسة', code: 'net'));
      await expectLater(s.confirm(p), fails('انقطعت الجلسة قبل التثبيت', code: 'net'));
      expect(await s.reconnect(), isFalse, reason: 'ما زال يقلع');
      dev.booted();
      expect(await s.reconnect(), isTrue);
      await expectLater(s.confirm(p), fails('انتهت المهلة', code: 'expired'));
      final after = await s.read();
      expect((after.pending, after.freqMhz, after.liveBand!.controlMhz), (null, 5810, 5810));
      // والجهاز جاهزٌ لتغييرٍ جديد: لا أثر باقٍ يمنعه
      final again = await s.apply(RadioEditPlanner.plan(after, const RadioTarget(freqMhz: 5700)), now: after);
      expect((again.token, dev.lock), ('testmode', 180));
      s.close();
    });
    test('الموعد من عدّ الجهاز نفسه: القفل يحمل ما بقي، وعدّه يبدأ بعد أن يطبّق لا لحظة أرسلنا', () async {
      final s = await open();
      final st = await s.read();
      final p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(widthMhz: 20, txPower: 20)), now: st);
      expect(p.deadline, t0.add(const Duration(seconds: 180)));
      // طبّق بإعادة تشغيل خدماته (~٣٠ ث) ثمّ بدأ عدّه: بعد ٣٥ ث من إرسالنا في قفله 175 (كما التُقط حيّاً)
      UbntRadioEdit.clock = () => t0.add(const Duration(seconds: 35));
      dev.tick(5);
      final after = await s.read(full: false);
      expect(after.pending!.deadline, t0.add(const Duration(seconds: 35 + 175)));
      expect(after.pending!.undo, p.undo, reason: 'ما يعيده التراجع يبقى معروفاً');
      // قفلٌ لا يُقرأ رقمه: يبقى موعدنا
      dev.lock = null;
      expect((await s.read(full: false)).pending, isNull);
      s.close();
    });
    test('الجلسة سقطت بعد التطبيق (soft restart): reconnect ثمّ القراءة ترى الجديد والقفل', () async {
      dev.dropAfterArm = true;
      final s = await open();
      final st = await s.read();
      final p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)), now: st);
      await expectLater(s.read(full: false), fails('انقطعت الجلسة', code: 'net'));
      expect(await s.reconnect(), isTrue);
      final after = await s.read(full: false);
      expect((after.freqMhz, after.pending!.deadline), (5700, p.deadline));
      await s.confirm(p);
      expect(dev.saved('radio.1.freq'), '5700');
      s.close();
    });
  });

  group('ما لم يتأكّد ⇒ لا تغيير', () {
    test('على الجهاز تعديلاتٌ من صفحته لم تُطبَّق: لا نكتب فوقها', () async {
      dev.cfg = [...dev.cfg.where((l) => !l.startsWith('radio.1.txpower=')), 'radio.1.txpower=10'];
      final s = await open();
      final st = await s.read();
      await expectLater(s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)), now: st), fails('لم تُطبَّق أو لم تُحفظ', code: 'refused'));
      expect(writes(), isEmpty);
      s.close();
    });
    test('الجهاز في وضع تجربةٍ أصلاً (من صفحته): يُعرض معلّقاً ولا نبدأ فوقه', () async {
      dev.lock = 120;
      dev.lockMode = '644';
      final s = await open();
      final st = await s.read();
      expect(st.pending!.deadline, t0.add(const Duration(seconds: 120)));
      await expectLater(s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)), now: st), fails('وضع تجربةٍ', code: 'refused'));
      expect(writes(), isEmpty);
      s.close();
    });
    test('إصدارٌ بلا أدوات التطبيق: يُرفض قبل الكتابة', () async {
      dev.hasTools = false;
      final s = await open();
      final st = await s.read();
      await expectLater(s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)), now: st), fails('أدوات التطبيق', code: 'unsupported'));
      expect(writes(), isEmpty);
      s.close();
    });
    test('التعديل لم يُكتب (قرصٌ ممتلئ / مفتاحٌ مكرّر): يُعاد الملفّ ولا قفل ولا تطبيق', () async {
      dev.editFails = true;
      final s = await open();
      final st = await s.read();
      await expectLater(s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)), now: st), fails('لم يُكتب التعديل', code: 'refused'));
      expect(writes().last, UbntRadioEdit.cmdUndoEdit);
      expect(writes().any((c) => c.contains('rc.softrestart')), isFalse);
      expect((dev.value('radio.1.freq'), dev.lock), ('5810', null));
      s.close();
    });
    test('مفتاحٌ مكرّر في إعداد الجهاز: عدد الأسطر يختلف ⇒ الجهاز لا يستبدل الملفّ', () async {
      dev.cfg = [...dev.cfg, 'radio.1.freq=5810'];
      dev.running = List.of(dev.cfg);
      dev.flash = List.of(dev.cfg);
      final s = await open();
      final st = await s.read();
      await expectLater(s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)), now: st), fails('لم يُكتب التعديل'));
      expect(dev.cfg.where((l) => l.startsWith('radio.1.freq=')).toSet(), {'radio.1.freq=5810'});
      s.close();
    });
    test('الجهاز رفض بدء وضع التجربة: التعديل يُسحب من الملفّ', () async {
      dev.armFails = true;
      final s = await open();
      final st = await s.read();
      await expectLater(s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)), now: st), fails('وضع التجربة', code: 'refused'));
      expect((dev.value('radio.1.freq'), dev.applied('radio.1.freq'), dev.lock, dev.bak), ('5810', '5810', null, null));
      s.close();
    });
    test('ردّ التسليح ضاع: RadioLinkLost بموعد الرجوع — لا يُعاد الأمر ولا يُسحب التعديل (قد يكون بدأ)', () async {
      dev.armReplyLost = true;
      final s = await open();
      final st = await s.read();
      RadioLinkLost? lost;
      try {
        await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700)), now: st);
      } on RadioLinkLost catch (e) {
        lost = e;
      }
      expect(lost!.pending.deadline, t0.add(const Duration(seconds: 180)));
      expect(writes().where((c) => c.contains('rc.softrestart')).length, 1);
      expect(dev.lock, 180, reason: 'الجهاز مسلَّح ويرجع وحده');
      // جلسةٌ جديدة ترى الحال وتحسم
      expect(await s.reconnect(), isTrue);
      final after = await s.read(full: false);
      expect((after.freqMhz, after.pending != null), (5700, true));
      await s.revert(after.pending!);
      expect(dev.applied('radio.1.freq'), '5810');
      s.close();
    });
  });

  group('الحراسة', () {
    test('قالب التعديل: قيمٌ بشكلها وحده — وما عداه null فلا يُرسل', () {
      expect(UbntRadioEdit.editCommand(const {}), isNull);
      expect(UbntRadioEdit.editCommand({'radio.1.freq': '5700; reboot'}), isNull);
      expect(UbntRadioEdit.editCommand({'radio.1.ieee_mode': '11naht40plus\nx'}), isNull);
      expect(UbntRadioEdit.editCommand({'wireless.1.ssid': 'a\nb'}), isNull);
      expect(UbntRadioEdit.editCommand({'users.1.password': 'x'}), isNull, reason: 'مفتاحٌ ليس من مفاتيح الراديو');
      expect(UbntRadioEdit.editCommand({'wireless.1.scan_list.channels': '5700,57'}), isNull);
    });
    test('اسم شبكةٍ فيه علامة تنصيصٍ وفاصلةٌ منقوطة يبقى داخل التنصيص (لا أمر يتسرّب)', () async {
      final cmd = UbntRadioEdit.editCommand({'wireless.1.ssid': "a'b; reboot"})!;
      expect(cmd, contains(r"'wireless.1.ssid=a'\''b; reboot'"));
      final s = await open();
      final st = await s.read();
      await s.apply(RadioEditPlanner.plan(st, const RadioTarget(ssid: "a'b; reboot")), now: st);
      expect(dev.value('wireless.1.ssid'), "a'b; reboot");
      s.close();
    });
    test('كلّ ما أُرسل للجهاز: القراءات الثلاث الثابتة أو قوالب الكتابة — لا iwconfig ولا reboot ولا إعداد المصنع', () async {
      final s = await open();
      var st = await s.read();
      var p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5700, widthMhz: 20, txPower: 20, ssid: 'X')), now: st);
      await s.read(full: false);
      await s.revert(p);
      st = await s.read();
      p = await s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5600)), now: st);
      await s.confirm(p);
      await s.saved();
      s.close();
      for (final c in dev.sent) {
        expect(RegExp(r'iwconfig|iwpriv|\breboot\b|default\.cfg|fwupdate|passwd|users\.').hasMatch(c), isFalse, reason: c);
      }
      final w = writes();
      expect(w.every((c) => c == UbntRadioEdit.cmdConfirm || c == UbntRadioEdit.cmdRevert || c.startsWith('grep -v -E') || c.startsWith("printf '%s' ")), isTrue);
      expect(dev.sent.where((c) => !UbntRadioEdit.isWrite(c)).toSet(), {UbntRadioEdit.cmdRead, UbntRadioEdit.cmdProbe, UbntRadioEdit.cmdSaved});
    });
    test('خطّة ميكروتك وخطّةٌ فارغة لا تُطبَّقان', () async {
      final s = await open();
      final st = await s.read();
      await expectLater(s.apply(RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5810)), now: st), fails('لا تغيير'));
      const other = RadioPlan(kind: RadioEditKind.routerOs, iface: 'wlan1', set: {'frequency': '5700'}, undo: {'frequency': '5385'}, lines: []);
      await expectLater(s.apply(other, now: st), fails('لا تغيير'));
      expect(writes(), isEmpty);
      s.close();
    });
    test('sections: أقسام المخرج بعلاماتها', () {
      expect(UbntRadioEdit.sections('@@a\nx\ny\n@@b\n\n@@end\n'), {'a': 'x\ny\n', 'b': '\n'});
      expect(UbntRadioEdit.sections('noise\n@@a\n1\n'), {'a': '1\n\n'});
    });
  });

  group('ردود جهازٍ حقيقيّ — PowerBeam M5 · XW v6.3.11 (التُقطت بالتجربة الحيّة ٢٥ ديسمبر، الأسماء والعناوين مقنَّعة)', () {
    String fx(String name) => File('test/fixtures/radio_edit/$name').readAsStringSync();
    late Map<String, String> said;

    setUp(() {
      said = {UbntRadioEdit.cmdRead: fx('airos6_xw_read.txt')};
      UbntRadioEdit.connect = ({required ip, required port, required user, required pass, required onFail}) async =>
          (run: (String cmd) async => said[cmd] ?? (throw StateError('أمرٌ لم يُتوقَّع: $cmd')), close: () {});
    });

    test('القراءة الكاملة: كلّ حقلٍ كما هو على الجهاز، وحدوده من لوحته', () async {
      final s = await open();
      final st = await s.read();
      expect((st.kind, st.isAp, st.freqMhz, st.widthMhz, st.blocksBelow, st.txPower, st.scanList), (RadioEditKind.airOs, true, 5810, 40, 0, 26, ''));
      expect((st.clients, st.running, st.pending, st.firmware), (0, true, null, 'XW.ar934x.v6.3.11.33396.230425.1644'));
      expect('${st.liveBand}', '5810/40 [5800–5840]');
      expect(st.widths, [5, 8, 10, 20, 30, 40]);
      expect((st.txMin, st.txMax), (-4, 26));
      expect((st.allowedFreqs.length, st.allowedFreqs.first, st.allowedFreqs.last), (237, 4920, 6100));
      expect((st.raw['radio.1.dfs.status'], st.raw['radio.1.ieee_mode'], st.raw['radio.1.cwm.mode']), ('enabled', '11naht40plus', '2'));
      // والخطّة عليه كما طُبّقت حيّاً: التردّد وحده، ومهلة الجهاز 180 (DFS مفعّل والتردّد خارج 5600–5650)
      final plan = RadioEditPlanner.plan(st, const RadioTarget(freqMhz: 5790));
      expect(plan.set, {'radio.1.freq': '5790'});
      expect(plan.undo, {'radio.1.freq': '5810'});
      expect(RadioEditPlanner.airTestSeconds({...st.raw, ...plan.set}), 180);
      // وتغيير العرض والباور كما كتبته التجربة (وأعاد الجهاز خدماته ثمّ ثُبّت)
      final wide = RadioEditPlanner.plan(st, const RadioTarget(widthMhz: 20, txPower: 20));
      expect(wide.set, {'radio.1.chanbw': '20', 'radio.1.ieee_mode': '11naht20', 'radio.1.cwm.mode': '0', 'radio.1.txpower': '20'});
      s.close();
    });

    test('نبضةٌ أثناء وضع التجربة: الراديو على الجديد، القفل 644 ويعدّ — الموعد ممّا بقي فيه (176)', () async {
      said[UbntRadioEdit.cmdProbe] = fx('airos6_xw_probe_armed.txt');
      final s = await open();
      await s.read();
      final st = await s.read(full: false);
      expect((st.freqMhz, '${st.liveBand}', st.clients), (5790, '5790/40 [5780–5820]', 0));
      expect((st.pending!.token, st.pending!.deadline), ('testmode', t0.add(const Duration(seconds: 176))));
      s.close();
    });

    test('«هل حُفظ؟»: الحفظ جارٍ (save_rc=1 والفلاش على القديم) ⇒ لم يُعرف؛ انتهى والبصمتان واحدة ⇒ نعم', () async {
      final s = await open();
      said[UbntRadioEdit.cmdSaved] = fx('airos6_xw_saved_busy.txt');
      expect(await s.saved(), isNull);
      said[UbntRadioEdit.cmdSaved] = fx('airos6_xw_saved_done.txt');
      expect(await s.saved(), isTrue);
      s.close();
    });
  });
}
