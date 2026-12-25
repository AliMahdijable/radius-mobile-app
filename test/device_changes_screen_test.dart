import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_changes_api.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/radio_edit/device_changes_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/radio_edit/radio_edit_text.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'sim_el/sim_harness.dart';

/// «سجلّ التعديلات» — من غيّر إعداد جهاز، وماذا، ومتى، وكيف انتهى. قراءةٌ وحدها من سجلّ الخادم.

NetworkDevice _dev() => NetworkDevice(
      id: 17013,
      adminId: '2',
      name: 'سكتر الجنوب بالاسم الطويل على البرج',
      type: 'sector',
      brand: 'mikrotik',
      ip: '10.200.187.13',
      port: 8728,
      protocol: 'api',
      lastStatus: 'online',
      hasCredentials: true,
      createdAt: DateTime.utc(2026, 9, 1),
    );

String _plain(String s) => s.replaceAll(RegExp('[\u2066-\u2069\u2060]'), '');

void main() {
  setUpAll(simSetUpAll);

  final now = DateTime(2026, 12, 25, 18, 0);
  late List<DeviceChange> rows;
  late List<String> asked;
  Object? fails;

  DeviceChange change(int id, String outcome, {int minutesAgo = 5, String device = 'سكتر الشمال', String actor = 'admin@poox', bool employee = false, String? note, List<({String what, String from, String to})>? lines}) =>
      DeviceChange(
        id: id,
        deviceId: 1000 + id,
        deviceName: device,
        iface: 'wlan1',
        lines: lines ?? const [(what: 'freq', from: '5420', to: '5440')],
        outcome: outcome,
        actor: actor,
        byEmployee: employee,
        at: now.subtract(Duration(minutes: minutesAgo)),
        note: note,
      );

  setUp(() async {
    await simSetUp();
    PermissionsService.debugSet(isEmployee: false);
    rows = [];
    asked = [];
    fails = null;
    DeviceChangesScreen.clock = () => now;
    DeviceChangesApi.listCall = ({int? deviceId, required int limit}) async {
      asked.add('device=$deviceId limit=$limit');
      if (fails != null) throw fails!;
      return rows;
    };
  });

  tearDown(() {
    DeviceChangesScreen.resetForTest();
    DeviceChangesApi.resetForTest();
    PermissionsService.debugReset();
  });

  Future<void> open(WidgetTester t, {NetworkDevice? d, double width = 390, bool dark = true, double scale = 1}) async {
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpSim(t, SimVariant(width, dark: dark), settle: false, home: (_) => DeviceChangesScreen(device: d));
    t.view.physicalSize = Size(width, 3200);
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
  }

  String textOf(WidgetTester t, String key) => _plain(t.widget<Text>(find.byKey(ValueKey(key))).data!);
  bool has(String key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty;

  group('النصوص', () {
    test('المآل بكلّ حالاته — والمفتوح «قيد التجربة»', () {
      expect(radioOutcomeLabel('confirmed'), 'ثُبّت');
      expect(radioOutcomeLabel('reverted'), 'أُرجع الإعداد السابق');
      expect(radioOutcomeLabel('auto_reverted'), 'لم يُثبَّت — عاد الجهاز وحده');
      expect(radioOutcomeLabel('left'), 'أُغلقت الشاشة قبل التثبيت');
      expect(radioOutcomeLabel('failed'), 'لم يُغيَّر شيء');
      expect(radioOutcomeLabel('lost'), 'لم يُعرف المآل');
      expect(radioOutcomeLabel('unknown'), 'لم يُعرف المآل');
      expect(radioOutcomeLabel(''), 'قيد التجربة');
    });

    test('البنود: الحقل بعنوانه، والفارغ بما يعنيه (باور افتراضيّ، كلّ التردّدات)', () {
      final l = radioJournalLines(const [
        (what: 'freq', from: '5420', to: '5440'),
        (what: 'width', from: '20mhz', to: '20/40mhz-Ce'),
        (what: 'tx_power', from: '', to: '15'),
        (what: 'scan_list', from: '', to: '5180,5200'),
        (what: 'ssid', from: 'Tower-1', to: 'Tower-2'),
        (what: 'poe', from: '', to: 'on'),
      ]);
      expect([for (final x in l) _plain('${x.label}: ${x.from} ← ${x.to}')], [
        'التردّد: 5420 ← 5440',
        'عرض القناة: 20mhz ← 20/40mhz-Ce',
        'قدرة الإرسال: افتراضيّ الجهاز ← 15 dBm',
        'قائمة المسح: كلّ التردّدات ← 5180,5200',
        'اسم الشبكة: Tower-1 ← Tower-2',
        'poe: — ← on',
      ]);
    });

    test('متى: «قبل…» لما دون أسبوع، وبعده التاريخ والساعة', () {
      expect(radioChangeWhen(now.subtract(const Duration(seconds: 20)), now), 'الآن');
      expect(_plain(radioChangeWhen(now.subtract(const Duration(minutes: 3)), now)), 'قبل 3 د');
      expect(_plain(radioChangeWhen(now.subtract(const Duration(hours: 5)), now)), 'قبل 5 س');
      expect(_plain(radioChangeWhen(now.subtract(const Duration(days: 2)), now)), 'قبل يومين');
      expect(_plain(radioChangeWhen(DateTime(2026, 12, 9, 7, 5), now)), '2026-12-09 07:05');
      expect(radioChangeWhen(now.add(const Duration(minutes: 2)), now), 'الآن', reason: 'ساعة الهاتف متأخّرة عن الخادم: لا «قبل -2»');
    });

    test('من: صاحب الحساب باسمه، والموظّف يُسمّى موظّفاً، والواجهة بعده', () {
      expect(_plain(radioChangeBy(actor: 'admin@poox', byEmployee: false, iface: 'wlan1')), 'بواسطة admin@poox · wlan1');
      expect(_plain(radioChangeBy(actor: 'أحمد علي', byEmployee: true, iface: 'ath0')), 'بواسطة أحمد علي (موظّف) · ath0');
      expect(_plain(radioChangeBy(actor: '', byEmployee: false, iface: '')), 'بواسطة صاحب الحساب');
      expect(_plain(radioChangeBy(actor: ' ', byEmployee: true, iface: '')), 'بواسطة موظّف');
    });
  });

  group('الشاشة', () {
    testWidgets('كلّ الأجهزة: الجهاز، وما تغيّر، والمآل، ومن، ومتى — الأحدث أوّلاً كما جاء', (t) async {
      rows = [
        change(9, 'confirmed', minutesAgo: 3, lines: const [(what: 'freq', from: '5420', to: '5440'), (what: 'width', from: '20mhz', to: '20/40mhz-Ce')]),
        change(8, 'auto_reverted', minutesAgo: 70, device: 'بور بيم المخزن', actor: 'أحمد علي', employee: true),
        change(7, 'failed', minutesAgo: 60 * 30, note: 'رفض الجهاز التعديل — لم يُغيَّر شيء: invalid value for argument frequency'),
        change(6, '', minutesAgo: 1),
      ];
      await open(t);
      expect(asked, ['device=null limit=100']);
      expect(textOf(t, 'change-outcome-9'), 'ثُبّت');
      expect(textOf(t, 'change-when-9'), 'قبل 3 د');
      expect(textOf(t, 'change-device-9'), 'سكتر الشمال');
      expect(find.text('التردّد: 5420 ← 5440').evaluate().isNotEmpty || find.textContaining('5420').evaluate().isNotEmpty, isTrue);
      expect(find.textContaining('20/40mhz-Ce'), findsOneWidget);
      expect(textOf(t, 'change-by-9'), 'بواسطة admin@poox · wlan1');
      expect(textOf(t, 'change-outcome-8'), 'لم يُثبَّت — عاد الجهاز وحده');
      expect(textOf(t, 'change-by-8'), 'بواسطة أحمد علي (موظّف) · wlan1');
      expect(textOf(t, 'change-when-8'), 'قبل 1 س');
      expect(textOf(t, 'change-outcome-7'), 'لم يُغيَّر شيء');
      expect(textOf(t, 'change-note-7'), contains('invalid value for argument frequency'));
      expect(textOf(t, 'change-when-7'), 'قبل يوم');
      expect(textOf(t, 'change-outcome-6'), 'قيد التجربة');
      final ys = [for (final id in [9, 8, 7, 6]) t.getTopLeft(find.byKey(ValueKey('change-$id'))).dy];
      expect(ys, orderedEquals([...ys]..sort()), reason: 'الترتيب كما أعاده الخادم');
    });

    testWidgets('جهازٌ بعينه: يُسأل الخادم عنه وحده، ولا يتكرّر اسمه في كلّ سطر', (t) async {
      rows = [change(3, 'reverted', device: _dev().name)];
      await open(t, d: _dev());
      expect(asked, ['device=17013 limit=100']);
      expect(has('change-device-3'), isFalse);
      expect(textOf(t, 'change-outcome-3'), 'أُرجع الإعداد السابق');
    });

    testWidgets('لا تعديلات: يُشرح ما يُسجَّل هنا', (t) async {
      await open(t, d: _dev());
      expect(has('changes-empty'), isTrue);
      expect(find.text('لا تعديلات على هذا الجهاز بعد'), findsOneWidget);
      expect(find.textContaining('من غيّره، وماذا تغيّر، ومتى، وكيف انتهى'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await open(t);
      expect(find.text('لا تعديلات بعد'), findsOneWidget);
    });

    testWidgets('تعذّر الجلب: يُقال، و«أعد المحاولة» تجلب', (t) async {
      fails = Exception('boom');
      await open(t);
      expect(find.text('تعذّر جلب سجلّ التعديلات'), findsOneWidget);
      expect(has('changes-list'), isFalse);
      fails = null;
      rows = [change(1, 'confirmed')];
      await t.tap(find.byKey(const ValueKey('changes-retry')));
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(asked.length, 2);
      expect(textOf(t, 'change-outcome-1'), 'ثُبّت');
    });

    for (final v in const [(320.0, 1.2, true), (320.0, 1.0, false), (480.0, 1.2, true)]) {
      testWidgets('لا نصّ يُقصّ ولا فائض: ${v.$1.toInt()} × ${v.$2} ${v.$3 ? 'داكن' : 'فاتح'}', (t) async {
        rows = [
          change(5, 'left', device: 'سكتر الجنوب بالاسم الطويل جدّاً على البرج الثالث قرب المحطّة', actor: 'مهندس الصيانة الليليّة للأبراج الشرقيّة', employee: true, lines: const [
            (what: 'ssid', from: 'A-very-long-network-name-0123456', to: 'Another-very-long-name-98765432'),
            (what: 'scan_list', from: '5180-5825', to: '5180,5200,5220,5240,5260,5280,5300,5320,5500,5520,5540,5560'),
          ], note: 'انقطع الاتّصال بالجهاز بعد تسليح التراجع — الجهاز يعود وحده عند انتهاء المهلة'),
          change(4, 'unknown', minutesAgo: 60 * 24 * 12),
        ];
        await open(t, width: v.$1, scale: v.$2, dark: v.$3);
        expect(textOf(t, 'change-outcome-5'), 'أُغلقت الشاشة قبل التثبيت');
        expect(textOf(t, 'change-when-4'), '2026-12-13 18:00');
        expect(t.takeException(), isNull);
      });
    }
  });

  group('أنواع العمليّات (٢٦ ديسمبر — «كلّها بـ222»)', () {
    String line(String what, String from, String to) => _plain(journalLineText((what: what, from: from, to: to)));

    test('المآل «تمّ» لعمليّةٍ تتمّ مرّة', () {
      expect(radioOutcomeLabel('done'), 'تمّ');
    });

    test('سطر السجلّ لكلّ نوع عمليّة — وما لا يُعرف اسمه يُعرض باسمه الخامّ', () {
      expect(line('freq', '5420', '5440'), 'التردّد: 5420 ← 5440');
      expect(line('tx_power', '', '15'), 'قدرة الإرسال: افتراضيّ الجهاز ← 15 dBm');
      expect(line('wifi_key', '•••', '•••'), 'كلمة سرّ الشبكة: غُيّرت');
      expect(line('backup', '', 'ms-20261226-0300'), 'نسخة احتياطيّة على الجهاز: ms-20261226-0300');
      expect(line('backup_delete', 'ms-20261225-0100', ''), 'حذف نسخة احتياطيّة: ms-20261225-0100');
      expect(line('port_poe', 'on', 'restart'), 'تغذية المنفذ (PoE): أُعيد تشغيلها');
      expect(line('port_state', 'enabled', 'disabled'), 'المنفذ: مفعّل ← معطّل');
      expect(line('port_state', 'disabled', 'enabled'), 'المنفذ: معطّل ← مفعّل');
      expect(line('ppp_disconnect', 'user77', ''), 'فصل جلسة: user77');
      expect(line('onu_restart', '', ''), 'إعادة تشغيل الـONU');
      expect(line('onu_name', 'old', 'new'), 'اسم الـONU: old ← new');
      expect(line('future_thing', 'a', 'b'), 'future_thing: a ← b');
    });

    test('قائمةٌ طويلة: تنكسر بين عناصرها لا وسط الرقم، والمقصوصة بالخادم تُعلَّم بـ«…»', () {
      final chans = [for (var i = 0; i < 40; i++) '${5180 + i * 5}'].join(',');
      final cut = chans.substring(0, journalValueCap); // ما يخزّنه الخادم من 199 حرفاً
      final shown = journalLineText((what: 'scan_list', from: '', to: cut));
      expect(shown.contains('5290,\u200B5295,'), isTrue, reason: 'فاصل كسرٍ بعد كلّ فاصلة');
      expect(_plain(shown).replaceAll('\u200B', ''), 'قائمة المسح: كلّ التردّدات ← $cut…');
      // القصيرة كما هي حرفاً
      expect(line('scan_list', 'default', '5200-5300,5500-5600'), 'قائمة المسح: default ← 5200-5300,5500-5600');
      expect(softBreakList('5180,5200'), '5180,5200');
      expect(softBreakList(chans).split('\u200B').length, 40);
      expect(softBreakList('5200-5300;5500-5600;5700-5800;5900-6000;6100-6200').split('\u200B').length, 5);
      expect(journalValue('x' * 119), 'x' * 119);
      expect(journalValue('x' * 120), '${'x' * 120}…');
    });

    testWidgets('الشاشة: النسخة الاحتياطيّة وفصل الجلسة وكلمة السرّ بصيغها، ومآل «تمّ» بلونه', (t) async {
      rows = [
        change(31, 'done', lines: const [(what: 'backup', from: '', to: 'ms-20261226-0300')]),
        change(30, 'done', lines: const [(what: 'ppp_disconnect', from: 'user77', to: '')]),
        change(29, 'confirmed', lines: const [(what: 'wifi_key', from: '•••', to: '•••')]),
        change(28, 'failed', lines: const [(what: 'port_poe', from: 'on', to: 'restart')], note: 'no such item'),
      ];
      await open(t);
      expect(textOf(t, 'change-outcome-31'), 'تمّ');
      expect(textOf(t, 'change-outcome-30'), 'تمّ');
      expect(find.textContaining('نسخة احتياطيّة على الجهاز'), findsOneWidget);
      expect(find.textContaining('فصل جلسة'), findsOneWidget);
      expect(find.text('كلمة سرّ الشبكة: غُيّرت'), findsOneWidget);
      expect(find.text('تغذية المنفذ (PoE): أُعيد تشغيلها'), findsOneWidget);
      expect(find.textContaining('•••'), findsNothing, reason: 'القناع نفسه لا يُعرض قيمةً');
      expect(t.takeException(), isNull);
    });

    testWidgets('قائمة مسحٍ طويلة لا تتجاوز العرض عند 320 وخطٍّ ×1.2', (t) async {
      final chans = [for (var i = 0; i < 24; i++) '${5180 + i * 5}'].join(',');
      rows = [
        change(41, 'confirmed', lines: [(what: 'scan_list', from: '', to: '$chans,')]),
        change(40, 'confirmed', lines: [(what: 'scan_list', from: '$chans,', to: '')]),
      ];
      await open(t, width: 320, dark: false, scale: 1.2);
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('change-41')), findsOneWidget);
    });
  });
}
