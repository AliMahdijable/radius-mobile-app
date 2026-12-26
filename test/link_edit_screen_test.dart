import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_caps.dart';
import 'package:rad_mysvcs/api/device_changes_api.dart';
import 'package:rad_mysvcs/api/link_edit_runner.dart';
import 'package:rad_mysvcs/api/radio_edit_session.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/models/radio_edit.dart';
import 'package:rad_mysvcs/screens/network_devices/link_edit/link_edit_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/link_edit/link_edit_text.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/theme/colors.dart';

import 'sim_el/sim_harness.dart';
import 'support/link_sim.dart';

/// شاشة «الوصلة بطرفيها» (٢٦ ديسمبر) أمام محاكي الوصلة نفسه الذي يُختبر به المشغّل: اختيار الطرف الآخر، قراءة الطرفين والتحقّق،
/// خطّة كلّ طرف، السجلّ قبل لمس أيٍّ منهما، ثمّ المآل كما يُقال.
String _plain(String s) => s.replaceAll(RegExp('[\u2066-\u2069\u2060\u200B]'), '');

NetworkDevice _dev(int id, String name, {String type = 'link', String brand = 'mikrotik', bool creds = true, String protocol = 'api'}) => NetworkDevice(
      id: id,
      adminId: '2',
      name: name,
      type: type,
      brand: brand,
      ip: '10.50.0.$id',
      port: 8728,
      protocol: protocol,
      lastStatus: 'online',
      hasCredentials: creds,
      createdAt: DateTime.utc(2026, 9, 1),
    );

void main() {
  late LinkWorld w;
  late List<String> journal;
  Object? startFailsFor;
  final apDev = _dev(11, 'برج الشمال — بثّ'), staDev = _dev(12, 'برج الجنوب — محطّة');

  setUpAll(simSetUpAll);

  setUp(() async {
    await simSetUp();
    PermissionsService.debugSet(isEmployee: false);
    DeviceCaps.resetForTest();
    DeviceCaps.fetch = () async => (enabled: true, caps: ['link:routeros', 'radio:routeros']);
    await DeviceCaps.ensure();
    w = rosLink();
    journal = [];
    startFailsFor = null;
    LinkEditRunner.clock = () => w.now;
    LinkEditRunner.pause = (d) async => w.tick(d);
    RadioEditSessions.opener = (d, iface) async => d.id == apDev.id ? w.ap : w.sta;
    LinkEditScreen.devices = () async => [
          apDev,
          staDev,
          _dev(13, 'سكتر السوق', type: 'sector'),
          _dev(14, 'لنك بلا دخول', creds: false),
          _dev(15, 'ميموزا', brand: 'mimosa'),
          _dev(16, 'نانو يوبيكويتي', brand: 'ubnt'), // قدرته link:airos6 مغلقة
          _dev(17, 'أولتي', type: 'other', brand: 'vsol', protocol: 'snmp'),
        ];
    DeviceChangesApi.startCall = (id, body) async {
      if (startFailsFor == id) throw DeviceChangeRefused('هذه العمليّة لم تُفتح لحسابك بعد — نفّذها من صفحة الجهاز', code: 'DEVICE_CONFIG_CLOSED');
      final lines = [for (final l in body['lines'] as List) '${(l as Map)['what']} ${l['from']}→${l['to']}'].join(' | ');
      journal.add('start $id ${body['kind']}:${body['engine']} ${body['iface']} [$lines] undo=${body['undo_seconds']}');
      w.log.add('journal $id');
      return 900 + id;
    };
    DeviceChangesApi.finishCall = (id, body) async => journal.add('finish $id ${body['outcome']}');
  });

  tearDown(() {
    LinkEditRunner.resetForTest();
    RadioEditSessions.resetForTest();
    LinkEditScreen.resetForTest();
    DeviceChangesApi.resetForTest();
    DeviceCaps.resetForTest();
    PermissionsService.debugReset();
  });

  Future<void> open(WidgetTester t, {NetworkDevice? device, double width = 390, bool dark = true, double scale = 1}) async {
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpSim(t, SimVariant(width, dark: dark), settle: false, home: (_) => LinkEditScreen(device: device ?? apDev));
    t.view.physicalSize = Size(width, 3200);
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 120));
    }
  }

  Future<void> leave(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(milliseconds: 50));
  }

  bool has(String key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty;
  String textOf(WidgetTester t, String key) => _plain(t.widget<Text>(find.byKey(ValueKey(key))).data!);
  String noteOf(WidgetTester t, String key) =>
      _plain(t.widget<Text>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Text)).first).data!);
  List<String> textsIn(WidgetTester t, String key) =>
      [for (final e in find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Text)).evaluate()) _plain((e.widget as Text).data ?? '')];

  Future<void> pick(WidgetTester t, NetworkDevice d) async {
    await t.tap(find.byKey(ValueKey('link-peer-${d.id}')));
    await settle(t);
  }

  Future<void> applyAndConfirm(WidgetTester t) async {
    await t.tap(find.byKey(const ValueKey('link-apply')));
    await settle(t);
    await t.tap(find.text('طبّق'));
    await settle(t);
  }

  testWidgets('تفتح: الطرف الآخر يُختار ممّا يصلح وحده — غير هذا الجهاز، ببيانات دخول، يُعدَّل راديوه، وقدرة محرّكه مفتوحة', (t) async {
    await open(t);
    expect([has('link-peer-12'), has('link-peer-13')], [true, true], reason: 'اللنك، وسكترٌ قد يكون الطرف الآخر');
    expect([has('link-peer-11'), has('link-peer-14'), has('link-peer-15'), has('link-peer-16'), has('link-peer-17')], [false, false, false, false, false]);
    // اللنكات أوّلاً
    final ys = [for (final id in [12, 13]) t.getTopLeft(find.byKey(ValueKey('link-peer-$id'))).dy];
    expect(ys[0] < ys[1], isTrue);
    expect([has('link-ends'), has('link-form')], [false, false]);
    expect(w.log, isEmpty);
    expect(t.takeException(), isNull);
    await leave(t);
  });

  testWidgets('اختيار الطرف الآخر: يُقرأ الطرفان، وتُعرض أدوارهما وحالهما — والمحطّة هي البعيدة افتراضاً', (t) async {
    await open(t);
    await pick(t, staDev);
    expect(has('link-ends'), isTrue);
    final ends = textsIn(t, 'link-ends').join('\n');
    expect(ends, contains('برج الشمال — بثّ'));
    expect(ends, contains('· جهاز البثّ'));
    expect(ends, contains('· المحطّة · يُغيَّر أوّلاً'));
    expect(ends, contains('5500 / 20'));
    expect(ends, contains('link-1'));
    expect(ends, contains('5400-5600'));
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('link-apply'))).onPressed, isNull, reason: 'لا تغيير بعد');
    expect([has('link-plan-error'), has('link-plan')], [false, false], reason: 'النموذج كما هو ليس «تغييراً مرفوضاً»');
    expect(journal, isEmpty);
    await leave(t);
  });

  testWidgets('فُتحت من صفحة المحطّة: الأدوار تُعرف من الجهازين لا من أيّهما فُتحت الشاشة', (t) async {
    await open(t, device: staDev);
    await pick(t, apDev);
    final ends = textsIn(t, 'link-ends').join('\n');
    expect(ends, contains('برج الجنوب — محطّة'));
    expect(ends, contains('· المحطّة · يُغيَّر أوّلاً'));
    await leave(t);
  });

  testWidgets('⛔ ليسا وصلةً واحدة (اسما الشبكة مختلفان): يُقال السبب ولا يُعرض تغيير', (t) async {
    w.sta.cfg['ssid'] = 'other-link';
    w.recompute();
    w.sta.viaLink = false;
    await open(t);
    await pick(t, staDev);
    expect(noteOf(t, 'link-read-error'), contains('اسم الشبكة على الطرفين مختلف'));
    expect([has('link-form'), has('link-ends')], [false, false]);
    expect(has('link-peer-12'), isTrue, reason: 'يُختار غيره');
    await leave(t);
  });

  testWidgets('الخطّة تُعرض قبل التطبيق لكلّ طرف؛ وتردّدٌ تتبعه المحطّة وحدها يُقال أنّه ليس تغييراً بطرفين', (t) async {
    await open(t);
    await pick(t, staDev);
    await t.enterText(find.byKey(const ValueKey('link-ssid')), 'link-2');
    await settle(t);
    final plan = textsIn(t, 'link-plan');
    expect(plan, ['برج الجنوب — محطّة (يُغيَّر أوّلاً)', 'اسم الشبكة: link-1 ← link-2', 'برج الشمال — بثّ', 'اسم الشبكة: link-1 ← link-2']);
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('link-apply'))).onPressed, isNotNull);
    // تردّدٌ داخل قائمة مسح المحطّة: هي تتبعه وحدها
    await t.enterText(find.byKey(const ValueKey('link-ssid')), 'link-1');
    await t.enterText(find.byKey(const ValueKey('link-freq')), '5560');
    await settle(t);
    expect(noteOf(t, 'link-plan-error'), contains('تتبع جهاز البثّ وحدها'));
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('link-apply'))).onPressed, isNull);
    // وخارجها: تُوسَّع قائمة المحطّة
    await t.enterText(find.byKey(const ValueKey('link-freq')), '5700');
    await settle(t);
    expect(textsIn(t, 'link-plan'), ['برج الجنوب — محطّة (يُغيَّر أوّلاً)', 'قائمة المسح: 5400-5600 ← 5400-5600,5700', 'برج الشمال — بثّ', 'التردّد: 5500 ← 5700']);
    // وعرضٌ جديد على الطرفين
    await t.enterText(find.byKey(const ValueKey('link-freq')), '5500');
    await t.tap(find.byKey(const ValueKey('link-width-40-0')));
    await settle(t);
    expect(textsIn(t, 'link-plan').where((l) => l.startsWith('عرض القناة')).length, 2);
    await leave(t);
  });

  testWidgets('🚨 «طبّق على الطرفين»: التأكيد يقول الترتيب والمهلة؛ سطرا السجلّ قبل لمس أيّ طرف؛ ثمّ البعيد فالقريب؛ والمآل «confirmed» للاثنين', (t) async {
    await open(t);
    await pick(t, staDev);
    await t.enterText(find.byKey(const ValueKey('link-ssid')), 'link-2');
    await settle(t);
    await t.tap(find.byKey(const ValueKey('link-apply')));
    await settle(t);
    final sheet = [for (final e in find.byType(Text).evaluate()) _plain((e.widget as Text).data ?? '')].firstWhere((x) => x.contains('يُغيَّر أوّلاً):'));
    expect(sheet, contains('برج الجنوب — محطّة (يُغيَّر أوّلاً):'));
    expect(sheet, contains('إن لم تعد خلال 4 دقائق يرجع الطرفان وحدهما'));
    expect(w.log, isEmpty, reason: 'قبل التأكيد لا شيء');
    await t.tap(find.text('طبّق'));
    await settle(t);
    expect(w.log, ['journal 12', 'journal 11', 'sta apply', 'ap apply', 'sta confirm', 'ap confirm']);
    expect(journal, [
      'start 12 link:routeros wlan1 [ssid link-1→link-2] undo=240',
      'start 11 link:routeros wlan1 [ssid link-1→link-2] undo=360',
      'finish 912 confirmed',
      'finish 911 confirmed',
    ]);
    expect(textOf(t, 'link-outcome-title'), 'ثُبّت التغيير على الطرفين');
    expect([w.ap.cfg['ssid'], w.sta.cfg['ssid'], w.linkUp], ['link-2', 'link-2', true]);
    // 🚨 بعد التنفيذ يُعرض حال الطرفين كما هو على الجهازين الآن — لا ما قُرئ قبل التغيير
    final after = textsIn(t, 'link-ends').join('\n');
    expect(after, contains('link-2'));
    expect(after.contains('link-1'), isFalse);
    expect(has('link-far-peer'), isFalse, reason: 'اختيار البعيد لما قبل التنفيذ');
    // «اقرأ الطرفين من جديد» يعيد النموذج على الحال الجديدة
    await t.tap(find.byKey(const ValueKey('link-again')));
    await settle(t);
    expect(textsIn(t, 'link-ends').join('\n'), contains('link-2'));
    expect([has('link-outcome'), has('link-form')], [false, true]);
    await leave(t);
  });

  testWidgets('🚨 لكلّ طرفٍ خطّته هو: تردّدٌ جديد ⇒ المحطّة تُوسَّع قائمة مسحها وجهاز البثّ ينتقل — لا العكس', (t) async {
    await open(t);
    await pick(t, staDev);
    await t.enterText(find.byKey(const ValueKey('link-freq')), '5700');
    await settle(t);
    await applyAndConfirm(t);
    expect(journal.take(2), [
      'start 12 link:routeros wlan1 [scan_list 5400-5600→5400-5600,5700] undo=240',
      'start 11 link:routeros wlan1 [freq 5500→5700] undo=360',
    ]);
    expect(textOf(t, 'link-outcome-title'), 'ثُبّت التغيير على الطرفين');
    expect([w.ap.cfg['frequency'], w.sta.cfg['frequency'], w.sta.cfg['scan-list'], w.ap.cfg['scan-list']], ['5700', '5500', '5400-5600,5700', 'default']);
    await leave(t);
  });

  testWidgets('«إلغاء» في التأكيد لا يسجّل ولا يلمس طرفاً', (t) async {
    await open(t);
    await pick(t, staDev);
    await t.enterText(find.byKey(const ValueKey('link-ssid')), 'link-2');
    await settle(t);
    await t.tap(find.byKey(const ValueKey('link-apply')));
    await settle(t);
    await t.tap(find.text('إلغاء'));
    await settle(t);
    expect(w.log, isEmpty);
    expect(journal, isEmpty);
    expect(has('link-form'), isTrue);
    await leave(t);
  });

  testWidgets('الطرف البعيد يختاره الوكيل: «هذا الجهاز هو البعيد» يقلب الترتيب', (t) async {
    w.ap.viaLink = true;
    w.sta.viaLink = false;
    await open(t);
    await pick(t, staDev);
    await t.tap(find.byKey(const ValueKey('link-far-mine')));
    await t.enterText(find.byKey(const ValueKey('link-ssid')), 'link-2');
    await settle(t);
    expect(textsIn(t, 'link-plan').first, 'برج الشمال — بثّ (يُغيَّر أوّلاً)');
    await applyAndConfirm(t);
    expect(w.log, ['journal 11', 'journal 12', 'ap apply', 'sta apply', 'ap confirm', 'sta confirm']);
    expect(textOf(t, 'link-outcome-title'), 'ثُبّت التغيير على الطرفين');
    await leave(t);
  });

  testWidgets('🚨 الخادم رفض تسجيل أحد الطرفين ⇒ لا يُلمس أيّ طرف: رفضُ الثاني يُغلق سطر الأوّل «failed»', (t) async {
    await open(t);
    await pick(t, staDev);
    await t.enterText(find.byKey(const ValueKey('link-ssid')), 'link-2');
    await settle(t);
    startFailsFor = 11; // القريب
    await applyAndConfirm(t);
    expect(w.log, ['journal 12']);
    expect(journal, ['start 12 link:routeros wlan1 [ssid link-1→link-2] undo=240', 'finish 912 failed']);
    expect(noteOf(t, 'link-error'), contains('لم تُفتح'));
    expect(has('link-form'), isTrue);
    // ورفضُ الأوّل: لا سطر أصلاً
    journal.clear();
    w.log.clear();
    startFailsFor = 12;
    await applyAndConfirm(t);
    expect([w.log, journal], [isEmpty, isEmpty]);
    expect([w.ap.cfg['ssid'], w.sta.cfg['ssid']], ['link-1', 'link-1']);
    await leave(t);
  });

  testWidgets('🚨 لم تعد الوصلة بالإعداد الجديد: يُقال أنّ الطرفين عادا، والسجلّ بمآل كلٍّ (البعيد وحده، والقريب أُرجع)', (t) async {
    await open(t);
    await pick(t, staDev);
    await t.enterText(find.byKey(const ValueKey('link-ssid')), 'link-2');
    await settle(t);
    w.blocked = (a, s) => a['ssid'] == 'link-2';
    await applyAndConfirm(t);
    expect(textOf(t, 'link-outcome-title'), 'لم تعد الوصلة بالإعداد الجديد — عاد الطرفان لإعدادهما السابق');
    expect(journal.sublist(2), ['finish 912 auto_reverted', 'finish 911 reverted']);
    expect([w.ap.cfg['ssid'], w.sta.cfg['ssid']], ['link-1', 'link-1']);
    await leave(t);
  });

  testWidgets('رفض الطرف البعيد: «لم يُغيَّر شيء» بنصّ الجهاز، والسطران «failed»', (t) async {
    await open(t);
    await pick(t, staDev);
    await t.enterText(find.byKey(const ValueKey('link-ssid')), 'link-2');
    await settle(t);
    w.sta.applyFails = RadioEditException('رفض الجهاز التعديل — لم يُغيَّر شيء: bad value', code: 'refused');
    await applyAndConfirm(t);
    expect(textOf(t, 'link-outcome-title'), 'لم يُغيَّر شيء');
    expect(textOf(t, 'link-outcome-detail'), contains('bad value'));
    expect(journal.sublist(2), ['finish 912 failed', 'finish 911 failed']);
    await leave(t);
  });

  testWidgets('🚨 بعد التنفيذ وقبل أن يُقرأ الطرفان من جديد: «يُقرأ…» — لا قيمٌ قُرئت قبل التغيير ولو لحظة', (t) async {
    await open(t);
    await pick(t, staDev);
    await t.enterText(find.byKey(const ValueKey('link-ssid')), 'link-2');
    await settle(t);
    final gate = Completer<void>();
    DeviceChangesApi.finishCall = (id, body) async {
      // انتهى التنفيذ: القراءة التالية (حال الطرفين بعده) بطيئة
      w.ap.readGate = gate.future;
      w.sta.readGate = gate.future;
    };
    await applyAndConfirm(t);
    expect(textOf(t, 'link-outcome-title'), 'ثُبّت التغيير على الطرفين');
    final during = textsIn(t, 'link-ends').join('\n');
    expect('يُقرأ من جديد…'.allMatches(during).length, 2);
    expect([during.contains('link-1'), during.contains('5500')], [false, false]);
    gate.complete();
    await settle(t);
    expect(textsIn(t, 'link-ends').join('\n'), contains('link-2'));
    await leave(t);
  });

  testWidgets('🚨 بعد التنفيذ طرفٌ لم يُقرأ: يُقال «لم يُقرأ» — لا تُعرض قيمه القديمة كأنّها حاله', (t) async {
    await open(t);
    await pick(t, staDev);
    await t.enterText(find.byKey(const ValueKey('link-ssid')), 'link-2');
    await settle(t);
    w.sta.onConfirm = () => w.sta.down = true; // «ثبّت» البعيد ينقطع ويبقى مقطوعاً
    await applyAndConfirm(t);
    expect(textOf(t, 'link-outcome-title'), 'لم يُعرف مآل برج الجنوب — محطّة');
    expect(journal.sublist(2), ['finish 912 lost', 'finish 911 reverted']);
    final ends = textsIn(t, 'link-ends').join('\n');
    expect(ends, contains('لم يُقرأ بعد التغيير'));
    expect(ends, contains('link-1'), reason: 'القريب مقروءٌ على إعداده السابق');
    expect('لم يُقرأ بعد التغيير'.allMatches(ends).length, 1);
    await leave(t);
  });

  testWidgets('موظّفٌ بلا «تعديل الأجهزة»: يرى الطرفين والخطّة، والتطبيق مقفلٌ بسببه — لا تأكيد ولا سجلّ ولا جهاز', (t) async {
    PermissionsService.debugSet(isEmployee: true, permissions: {'devices.view': true});
    await open(t);
    await pick(t, staDev);
    await t.enterText(find.byKey(const ValueKey('link-ssid')), 'link-2');
    await settle(t);
    await t.tap(find.byKey(const ValueKey('link-apply')));
    await settle(t);
    expect(find.textContaining('تعديل الأجهزة'), findsWidgets);
    expect(find.text('تطبيق التغيير على الطرفين'), findsNothing);
    expect([w.log, journal], [isEmpty, isEmpty]);
    await leave(t);
  });

  testWidgets('🚨 والعمليّة جارية لا يُخرج من الشاشة — ويُقال لماذا', (t) async {
    await open(t);
    await pick(t, staDev);
    await t.enterText(find.byKey(const ValueKey('link-ssid')), 'link-2');
    await settle(t);
    final gate = Completer<void>();
    LinkEditRunner.pause = (d) async {
      await gate.future;
      w.tick(d);
    };
    await applyAndConfirm(t);
    expect(has('link-running'), isTrue);
    expect(textsIn(t, 'link-running').join('\n'), contains('انتظار عودة الوصلة بالإعداد الجديد'));
    await t.binding.handlePopRoute();
    await settle(t);
    expect(has('link-running'), isTrue, reason: 'ما زالت الشاشة');
    expect(find.textContaining('العمليّة جارية'), findsOneWidget);
    gate.complete();
    await settle(t);
    expect(textOf(t, 'link-outcome-title'), 'ثُبّت التغيير على الطرفين');
    await leave(t);
  });

  testWidgets('تعذّرت قراءة أحد الطرفين: السبب يُعرض ويُختار من جديد', (t) async {
    RadioEditSessions.opener = (d, iface) async => d.id == apDev.id ? w.ap : throw RadioEditException('تعذّر الوصول إلى الجهاز', code: 'net');
    await open(t);
    await pick(t, staDev);
    expect(noteOf(t, 'link-read-error'), contains('تعذّر الوصول'));
    expect(has('link-peer-12'), isTrue);
    await leave(t);
  });

  for (final v in <({double width, bool dark, double scale})>[(width: 320, dark: false, scale: 1.2), (width: 480, dark: true, scale: 1)]) {
    testWidgets('لا فيضان ولا قصّ: ${v.width.toInt()} × خطّ ${v.scale} ${v.dark ? 'داكن' : 'فاتح'} — بأسماء طويلة، قبل التطبيق وبعده', (t) async {
      final a = _dev(11, 'وصلة المقرّ الرئيسيّ إلى برج المنطقة الصناعيّة — طرف البثّ الشماليّ'), b = _dev(12, 'وصلة المقرّ الرئيسيّ إلى برج المنطقة الصناعيّة — المحطّة');
      LinkEditScreen.devices = () async => [a, b];
      w.sta.cfg['scan-list'] = '5180,5200,5220,5240,5260,5280,5300,5320,5500,5520,5540,5560,5580,5600';
      await open(t, device: a, width: v.width, dark: v.dark, scale: v.scale);
      expect(t.takeException(), isNull);
      await pick(t, b);
      await t.enterText(find.byKey(const ValueKey('link-ssid')), 'a-rather-long-network-name-32chr');
      await t.enterText(find.byKey(const ValueKey('link-freq')), '5700');
      await settle(t);
      expect(t.takeException(), isNull);
      await applyAndConfirm(t);
      expect(has('link-outcome'), isTrue);
      expect(t.takeException(), isNull);
      await leave(t);
    });
  }

  group('النصوص والمدخل', () {
    test('المآل يُقال بحاله: ما ثُبّت، ما عاد، وما يفعله الوكيل حين تبقى الوصلة مقطوعة', () {
      ({String title, String detail, AppTone tone}) o(LinkEnding e, {String far = 'auto_reverted', String near = 'reverted', String note = ''}) =>
          linkOutcomeText(LinkOutcome(e, far: far, near: near, note: note), far: 'F', near: 'N');
      expect(o(LinkEnding.confirmed).tone, AppTone.success);
      expect(o(LinkEnding.nothingChanged, note: 'no').detail, 'no');
      expect(o(LinkEnding.nearRefused, note: 'no').detail, 'no\nF عاد لإعداده السابق.');
      expect([o(LinkEnding.nearRefused, far: 'lost').detail, o(LinkEnding.nearRefused, far: 'lost').tone], [contains('لم يُقرأ بعد موعد رجوعه'), AppTone.danger]);
      expect(o(LinkEnding.farNotConfirmed).title, 'لم يُثبَّت F في مهلته — عاد الطرفان لإعدادهما السابق');
      final m = o(LinkEnding.mismatch, far: 'confirmed', near: 'auto_reverted');
      expect([m.title, m.detail, m.tone], ['F ثُبّت على الإعداد الجديد وN على إعداده السابق — الوصلة مقطوعة', 'طبّق الإعداد نفسه على N من «إعدادات الراديو» لتعود الوصلة.', AppTone.danger]);
      final u = o(LinkEnding.unknown, far: 'lost');
      expect([u.title, u.tone], ['لم يُعرف مآل F', AppTone.danger]);
      expect(u.detail, contains('طبّقه على N'));
      for (final s in LinkStage.values) {
        expect(linkStageText(s, far: 'F', near: 'N'), isNotEmpty);
      }
    });

    test('المدخل: جهازٌ سُجّل «لنك» ببيانات دخول ويُعدَّل راديوه — وقدرة محرّكه مفتوحة', () async {
      DeviceCaps.resetForTest();
      expect([LinkEditScreen.capOf(apDev), LinkEditScreen.capOf(_dev(1, 'x', brand: 'ubnt')), LinkEditScreen.capOf(_dev(1, 'x', brand: 'cisco'))], ['link:routeros', 'link:airos6', null]);
      expect(LinkEditScreen.supports(apDev), isTrue);
      expect(LinkEditScreen.supports(_dev(1, 'x', type: 'sector')), isFalse);
      expect(LinkEditScreen.supports(_dev(1, 'x', creds: false)), isFalse);
      expect(LinkEditScreen.supports(_dev(1, 'x', protocol: 'snmp')), isFalse);
      expect(LinkEditScreen.available(apDev), isFalse, reason: 'مغلقةٌ حتى تُجرَّب');
      DeviceCaps.fetch = () async => (enabled: true, caps: ['radio:routeros', 'link:airos6']);
      await DeviceCaps.ensure();
      expect([LinkEditScreen.available(apDev), LinkEditScreen.available(_dev(1, 'x', brand: 'ubnt'))], [false, true]);
      DeviceCaps.fetch = () async => (enabled: true, caps: ['link:routeros']);
      await DeviceCaps.ensure(force: true);
      expect(LinkEditScreen.available(apDev), isTrue);
      expect(File('lib/screens/network_devices/network_device_details_screen.dart').readAsStringSync().contains('LinkEditScreen.available(_d)'), isTrue);
    });
  });
}
