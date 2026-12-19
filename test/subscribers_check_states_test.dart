import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/models/device_health.dart';
import 'package:rad_mysvcs/models/merged_company.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/subscribers_check_screen.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/subscribers_check.dart';
import 'package:rad_mysvcs/services/vpn_now.dart';

import 'visual_perm/visual_perm_harness.dart';

/// «الفحص العامّ» — حالاته بلا أرقامٍ ولا علاماتٍ كاذبة (مراجعة الإصدار 180، مجموعة الشاشة): القسم الفارغ يقول ما يعنيه
/// وحده، والفحص المنتهي لا يُقال «يُفحص الآن»، وعمر المعروض ظاهرٌ ما لم يقله الشريط.
Subscriber _s(String u, {bool online = true, String? ip}) => Subscriber.fromJson({
      'username': u,
      'firstname': u,
      'lastname': '',
      'online_status': online ? 1 : 0,
      if (ip != null) 'ip': ip,
    });

UbiquitiStatus _nano(int sig, int ccq) => UbiquitiStatus(
    hostname: 'Nano', firmware: 'XC.v8', uptimeSeconds: 1, ssid: 's', mode: 'sta', signalDbm: sig, noiseFloorDbm: -95,
    ccqPercent: ccq, distanceMeters: 1, txRateKbps: 1, rxRateKbps: 1,
    lanPorts: const [LanPort(name: 'eth0', speed: '100Mbps-Full', plugged: true)], peerMac: null, peerCount: 1,
    baseUrl: 'http://x');

typedef _Peek = ({DeviceHealthSnapshot? snap, bool stale, DateTime at});

_Peek _read(DateTime at, {int sig = -50}) =>
    (snap: DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: '1', ubnt: _nano(sig, 95)), stale: false, at: at);

Finder _inSeg(String seg, String text) =>
    find.descendant(of: find.byKey(ValueKey('subs-check-seg-$seg')), matching: find.text(text));

const _phone = VisualDevice('', Size(390, 844), 3);

Future<void> _tapSeg(WidgetTester t, String seg) async {
  await t.tap(find.byKey(ValueKey('subs-check-seg-$seg')));
  await settle(t, seconds: 1);
}

String _barText(WidgetTester t) => t.widget<Text>(find.byKey(const ValueKey('subs-check-progress-text'))).data!;

/// التقرير المنسوخ بزرّه — الحافظة الوهميّة تلتقطه.
Future<String> _copy(WidgetTester t) async {
  String? copied;
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
    return null;
  });
  addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  await t.tap(find.byKey(const ValueKey('subs-check-copy')));
  await settle(t, seconds: 3);
  return copied!;
}

Future<void> _done(WidgetTester t) async {
  expect(t.takeException(), isNull);
  await t.pumpWidget(const SizedBox());
  await visualTearDown();
}

/// ثلاث شركات كاختبار «كل الشركات» في subscribers_check_screen_test.
const _kS = 'c0000000000a1', _kE = 'c0000000000e1';

void _mergedTwo() {
  MergedMode.reset();
  MergedMode.data.value = MergedCompaniesData.from({
    'routing': true,
    'writes': true,
    'companies': [
      {'key': _kS, 'code': 'supernet', 'username': 'u0', 'name': 'سوبرنت', 'status': 'ok', 'admin_id': '12', 'ns': 'a',
        'color_index': 0, 'home': true},
      {'key': _kE, 'code': 'earthlink', 'username': 'u1', 'name': 'ايرث لنك', 'status': 'ok',
        'admin_id': 'earthlink:77', 'ns': 'e', 'color_index': 3},
    ],
  });
}

MergedCompany _co(String k) => MergedMode.companies.firstWhere((c) => c.key == k);

void main() {
  setUpAll(visualSetUpAll);

  // ───────────── F4 + F13: «جهازه ما ردّ» فارغاً لا يدّعي أنّ كلّ متّصلٍ قُرئ ─────────────

  group('F4/F13 — القسم الفارغ يقول ما يعنيه وحده', () {
    testWidgets('🚨 فحص VPN تعذّر بلا قراءات: «جهازه ما ردّ 0» ⇒ لا ✓ «كلّ المتّصلين قُرئت أجهزتهم» — بل كم لم يُفحص',
        (t) async {
      await visualSetUp(s1bSasOwner);
      final subs = [_s('a.u'), _s('b.u'), _s('off.u', online: false)];
      final job = VpnNow.subscribers;
      addTearDown(() {
        job.reset();
        VpnNow.reset();
      });
      // الفتح بلا قراءات يبدأ فحص الخادم — والخادم الوهميّ لا يعطي رقم فحص ⇒ يتعذّر (كنفقٍ لم يتّصل)
      await pumpVisual(t, _phone, home: (_) => SubscribersCheckScreen(subscribers: () => subs, viaVpn: true));
      await settle(t, seconds: 1);
      expect(job.phase, VpnBarPhase.failed);
      expect(_inSeg('noReply', '0'), findsOneWidget);
      expect(_inSeg('unchecked', '2'), findsOneWidget);

      await _tapSeg(t, 'noReply');
      expect(find.textContaining('قُرئت أجهزتهم'), findsNothing, reason: 'لم يُقرأ أحد');
      expect(find.textContaining('✓'), findsNothing);
      expect(find.text('لا أحد لم يُقرأ جهازه\nمتّصلون بلا قراءة: «لم يُفحص» 2'), findsOneWidget);
      await _done(t);
    });

    testWidgets('«كل الشركات»: شركةٌ تحتاج VPN ⇒ «جهازه ما ردّ» فارغٌ بلا ✓، ومن شبكتك والكلّ مقروء ⇒ ✓ صادقة',
        (t) async {
      await visualSetUp(s1bSasOwner);
      _mergedTwo();
      final subs = [_s('s.ok').withCompany(_kS), _s('e.one').withCompany(_kE), _s('e.two').withCompany(_kE)];
      final now = DateTime.now();
      SubscribersCheck.debugPeek = (s) => s.username == 's.ok' ? _read(now) : null;
      VpnNow.debugNote(_kE, '«ايرث لنك» تحتاج VPN');
      VpnNow.subscribers.phase = VpnBarPhase.running; // الفتح لا يبدأ فحصاً (لا شبكة)
      addTearDown(() {
        SubscribersCheck.debugPeek = null;
        VpnNow.debugNote(_kE, null);
        VpnNow.subscribers.reset();
        VpnNow.clearCompanyReadings();
        MergedMode.reset();
      });
      await pumpVisual(t, const VisualDevice('', Size(390, 1200), 3),
          home: (_) => SubscribersCheckScreen(
              subscribers: () => subs, viaVpn: false, companies: [_co(_kS), _co(_kE)], openCompany: _kS));
      await settle(t, seconds: 1);
      VpnNow.subscribers.reset();
      await settle(t, seconds: 1);

      await t.tap(find.byKey(const ValueKey('subs-check-company-$_kE')));
      await settle(t, seconds: 1);
      await _tapSeg(t, 'noReply');
      expect(find.textContaining('✓'), findsNothing, reason: 'مشتركو ايرث لنك لم يُفحصوا — شركتهم تحتاج VPN');
      expect(find.text('لا أحد لم يُقرأ جهازه\nمتّصلون بلا قراءة: «لم يُفحص» 2'), findsOneWidget);

      // سوبرنت: كلّ متّصليها قُرئوا ⇒ ✓ صادقة
      await t.tap(find.byKey(const ValueKey('subs-check-company-$_kS')));
      await settle(t, seconds: 1);
      expect(find.text('كلّ المتّصلين قُرئت أجهزتهم ✓'), findsOneWidget);
      await _done(t);
    });

    testWidgets('من الهاتف: بلا مقاييس وبلا عنوان ⇒ يُعدّان؛ وغير متّصلٍ بقراءةٍ سابقة ⇒ لا «الكلّ متّصل الآن ✓»',
        (t) async {
      await visualSetUp(s1bSasOwner);
      _mergedTwo();
      final at = DateTime.now().subtract(const Duration(minutes: 2));
      final subs = [
        _s('s.ok', ip: '1').withCompany(_kS),
        _s('s.router', ip: '2').withCompany(_kS),
        _s('s.noip').withCompany(_kS),
        _s('s.off', online: false).withCompany(_kS),
        _s('e.ok', ip: '3').withCompany(_kE),
        _s('e.off.read', online: false, ip: '4').withCompany(_kE),
      ];
      final peeks = <String, _Peek>{
        's.ok': _read(at),
        's.router': (snap: const DeviceHealthSnapshot(kind: DeviceKind.other, ip: '2'), stale: false, at: at),
        'e.ok': _read(at),
        // انطفأ بعد أن قُرئ جهازه — قراءته السابقة تُعدّ بقسمها
        'e.off.read': _read(at),
      };
      SubscribersCheck.debugPeek = (s) => peeks[s.username];
      final wave = ValueNotifier(SubsWave(endedAt: at));
      VpnNow.subscribers.phase = VpnBarPhase.running;
      addTearDown(() {
        SubscribersCheck.debugPeek = null;
        wave.dispose();
        VpnNow.subscribers.reset();
        VpnNow.clearCompanyReadings();
        MergedMode.reset();
      });
      await pumpVisual(t, const VisualDevice('', Size(390, 1200), 3),
          home: (_) => SubscribersCheckScreen(
              subscribers: () => subs,
              viaVpn: false,
              wave: wave,
              vpnAllowed: false,
              companies: [_co(_kS), _co(_kE)],
              openCompany: _kS));
      await settle(t, seconds: 1);
      VpnNow.subscribers.reset();
      await settle(t, seconds: 1);

      await t.tap(find.byKey(const ValueKey('subs-check-company-$_kS')));
      await settle(t, seconds: 1);
      await _tapSeg(t, 'noReply');
      expect(find.textContaining('قُرئت أجهزتهم'), findsNothing, reason: 's.router بلا مقاييس وs.noip بلا عنوان');
      expect(find.text('لا أحد لم يُقرأ جهازه\nمتّصلون بلا قراءة: «لم يُفحص» 1 · «بلا مقاييس» 1'), findsOneWidget);

      // غير متّصل الآن: s.off (بلا قراءة) — ثمّ ايرث لنك وحدها: e.off.read غير متّصل وقراءته السابقة في «سليم»
      await _tapSeg(t, 'offline');
      expect(find.byKey(const ValueKey('subs-check-miss-$_kS|s.off')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('subs-check-company-$_kE')));
      await settle(t, seconds: 1);
      expect(find.text('الكلّ متّصل الآن ✓'), findsNothing, reason: 'e.off.read غير متّصل');
      // قسمه بقراءته السابقة «سليم» (أو «غير متّصل الآن» إن صُنّف فيه) — والفراغ لا يقول «الكلّ متّصل»
      if (find.byKey(const ValueKey('subs-check-miss-$_kE|e.off.read')).evaluate().isEmpty) {
        expect(find.text('لا أحد هنا — 1 غير متّصل الآن بقراءةٍ سابقة في «سليم» أو «بمشكلة»'), findsOneWidget);
      }
      await _done(t);
    });
  });

  // ───────────── F6: فحصٌ انتهى بلا قراءات لا يُقال «يُفحص الآن» ─────────────

  group('F6 — انتهى بلا قراءات: ما حدث بأعداده، لا «يُفحص الآن»', () {
    String title(WidgetTester t) {
      final summary = find.byKey(const ValueKey('subs-check-summary'));
      return t.widgetList<Text>(find.descendant(of: summary, matching: find.byType(Text))).first.data!;
    }

    String bar(WidgetTester t) => t.widget<Text>(find.byKey(const ValueKey('subs-check-progress-text'))).data!;

    testWidgets('من الهاتف (وحدات ضوئيّة لا يصلها الموبايل): الموجة انتهت و«جهازه ما ردّ» الكلّ', (t) async {
      await visualSetUp(s1bSasOwner);
      final at = DateTime.now().subtract(const Duration(minutes: 1));
      final subs = [_s('f1.u', ip: '1'), _s('f2.u', ip: '2'), _s('off.u', online: false)];
      SubscribersCheck.debugPeek = (s) => s.isOnline ? (snap: null, stale: false, at: at) : null;
      final wave = ValueNotifier(SubsWave.idle.start([for (final s in subs) SubsWave.keyOf(null, s.username)], at)
          .progress(3, 3)
          .finish(at));
      addTearDown(() {
        SubscribersCheck.debugPeek = null;
        wave.dispose();
      });
      await pumpVisual(t, _phone,
          home: (_) => SubscribersCheckScreen(subscribers: () => subs, viaVpn: false, wave: wave, onForceAll: () {}));
      await settle(t, seconds: 1);
      expect(find.textContaining('يُفحص المشتركون الآن'), findsNothing, reason: 'الموجة انتهت');
      expect(find.text('انتهى الفحص بلا قراءات\nجهازه لم يُقرأ 2 · غير متّصل الآن 1'), findsOneWidget);
      expect(bar(t), 'انتهى الفحص — 3 مشترك');
      expect(title(t), 'لا قراءات');
      await _done(t);
    });

    testWidgets('قائمةٌ فُتحت من جديد وقراءاتها طازجة (لا موجة): الشريط بآخر سؤال — لا «لم يُفحص بعد» لأجهزةٍ سُئلت',
        (t) async {
      await visualSetUp(s1bSasOwner);
      final at = DateTime.now().subtract(const Duration(minutes: 3));
      final subs = [_s('f1.u', ip: '1'), _s('f2.u', ip: '2')];
      SubscribersCheck.debugPeek = (s) => (snap: null, stale: false, at: at);
      final wave = ValueNotifier(SubsWave.idle);
      addTearDown(() {
        SubscribersCheck.debugPeek = null;
        wave.dispose();
      });
      await pumpVisual(t, _phone,
          home: (_) => SubscribersCheckScreen(subscribers: () => subs, viaVpn: false, wave: wave));
      await settle(t, seconds: 1);
      expect(bar(t), 'انتهى الفحص — 2 مشترك');
      expect(find.descendant(of: find.byKey(const ValueKey('subs-check-progress')), matching: find.text('منذ 3 دقائق')),
          findsOneWidget);
      expect(find.textContaining('يُفحص المشتركون الآن'), findsNothing);
      expect(find.text('انتهى الفحص بلا قراءات\nجهازه لم يُقرأ 2'), findsOneWidget);
      await _done(t);
    });

    testWidgets('عبر الـVPN (٩ نوفمبر: يردّون بلا مقاييس): الخادم انتهى ⇒ لا «اضغط تحديث ليفحص الخادم»', (t) async {
      await visualSetUp(s1bSasOwner);
      final subs = [_s('p1.u'), _s('p2.u'), _s('off.u', online: false)];
      addTearDown(() {
        VpnNow.subscribers.reset();
        VpnNow.reset();
      });
      VpnNow.debugApply(VpnNowKind.subscribers, const VpnNowResult(ok: true, message: 'تم', readings: {
        'p1.u': VpnSubReading(src: 'ping', ms: 12),
        'p2.u': VpnSubReading(src: 'ping', ms: 9, err: 'login_failed'),
      }));
      await pumpVisual(t, _phone, home: (_) => SubscribersCheckScreen(subscribers: () => subs, viaVpn: true));
      await settle(t, seconds: 1);
      expect(find.textContaining('ليفحص الخادم'), findsNothing, reason: 'الخادم فحص للتوّ');
      expect(find.text('انتهى الفحص بلا قراءات\nجهازه لم يُقرأ 2 · غير متّصل الآن 1'), findsOneWidget);
      expect(bar(t), 'انتهى الفحص — 3 مشترك');
      expect(title(t), 'لا قراءات');
      await _done(t);
    });

    testWidgets('عبر الـVPN: الفحص تعذّر بلا قراءات ⇒ «لم يكتمل الفحص» بأعداده — لا «لا قراءات بعد»', (t) async {
      await visualSetUp(s1bSasOwner);
      final subs = [_s('a.u'), _s('b.u'), _s('off.u', online: false)];
      addTearDown(() {
        VpnNow.subscribers.reset();
        VpnNow.reset();
      });
      await pumpVisual(t, _phone, home: (_) => SubscribersCheckScreen(subscribers: () => subs, viaVpn: true));
      await settle(t, seconds: 1);
      expect(VpnNow.subscribers.phase, VpnBarPhase.failed);
      expect(find.textContaining('ليفحص الخادم'), findsNothing, reason: 'حاول الخادم وتعذّر — السبب على الشريط');
      expect(find.text('لم يكتمل الفحص\nلم يُفحص 2 · غير متّصل الآن 1'), findsOneWidget);
      expect(title(t), 'لا قراءات');
      await _done(t);
    });
  });

  // ───────────── F5: عبر الـVPN — عمر المعروض ظاهرٌ والفحص يُعاد أو تعذّر ─────────────

  group('F5 — عمر قراءات الخادم المعروضة لا يختفي', () {
    for (final width in [390.0, 320.0]) {
      testWidgets('فحصٌ يُعاد ثمّ يتعذّر: «قراءات منذ 15 دقيقة» على الشاشة وفي التقرير — عرض $width', (t) async {
        await visualSetUp(s1bSasOwner);
        final subs = [_s('a.u'), _s('b.u')];
        final job = VpnNow.subscribers;
        addTearDown(() {
          job.reset();
          VpnNow.reset();
        });
        VpnNow.debugApply(VpnNowKind.subscribers, const VpnNowResult(ok: true, message: 'تم', readings: {
          'a.u': VpnSubReading(src: 'cpe', sig: -52, ccq: 96, lan: '100'),
          'b.u': VpnSubReading(src: 'cpe', sig: -80, ccq: 90, lan: '100'),
        }));
        VpnNow.debugBackdateReadings(const Duration(minutes: 15));
        // «وضع VPN» يعيد الفحص والشاشة مفتوحة — المعروض من الفحص السابق
        job
          ..phase = VpnBarPhase.running
          ..done = 40
          ..total = 310;
        await pumpVisual(t, VisualDevice('', Size(width, 844), 3),
            home: (_) => SubscribersCheckScreen(subscribers: () => subs, viaVpn: true));
        await settle(t, seconds: 1);
        const aged = 'عبر VPN · قراءات منذ 15 دقيقة';
        expect(_barText(t), 'يفحص… 40 من 310');
        expect(find.text(aged), findsOneWidget, reason: 'سليم 1 · بمشكلة 1 من فحصٍ عمره 15 دقيقة');
        expect(t.renderObject<RenderParagraph>(find.text(aged)).didExceedMaxLines, isFalse, reason: 'يُقرأ كاملاً');
        final lines = (await _copy(t)).split('\n');
        expect(lines[0], 'الفحص العامّ للمشتركين — $aged');
        expect(lines[1], 'يفحص… 40 من 310 — لم يكتمل');

        job
          ..phase = VpnBarPhase.failed
          ..line = 'الـVPN ما اتّصل الآن — حاول بعد قليل';
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        job.notifyListeners();
        await settle(t, seconds: 1);
        expect(_barText(t), 'الـVPN ما اتّصل الآن — حاول بعد قليل');
        expect(find.text(aged), findsOneWidget);
        expect((await _copy(t)).split('\n')[0], 'الفحص العامّ للمشتركين — $aged');

        // انتهى: العمر على الشريط — والمصدر كما هو
        job.reset();
        await settle(t, seconds: 1);
        expect(_barText(t), 'انتهى الفحص — 2 مشترك');
        expect(find.text('منذ 15 دقيقة'), findsOneWidget);
        expect(find.text('عبر VPN'), findsOneWidget);
        await _done(t);
      });
    }
  });

  // ───────────── F14/F22: «وضع VPN» انطفأ وفحص الخادم جارٍ تحت «الفحص العامّ» المفتوح ─────────────

  group('F14/F22 — فحص الخادم المتروك يُقال، لا «انتهى» فحصٍ أقدم', () {
    for (final earlier in [true, false]) {
      testWidgets('رجعت لشبكتك و«يفحص… 50 من 113» — ${earlier ? 'وقراءاتٌ سابقة' : 'بلا قراءاتٍ سابقة'}', (t) async {
        await visualSetUp(s1bSasOwner);
        final subs = [_s('a.u'), _s('b.u')];
        final job = VpnNow.subscribers;
        addTearDown(() {
          job.reset();
          VpnNow.reset();
        });
        if (earlier) {
          VpnNow.debugApply(VpnNowKind.subscribers, const VpnNowResult(ok: true, message: 'تم', readings: {
            'a.u': VpnSubReading(src: 'cpe', sig: -52, ccq: 96, lan: '100'),
            'b.u': VpnSubReading(src: 'cpe', sig: -80, ccq: 90, lan: '100'),
          }));
        }
        VpnNow.mode.value = true;
        job
          ..phase = VpnBarPhase.running
          ..done = 50
          ..total = 113;
        await pumpVisual(t, _phone, home: (_) => SubscribersCheckScreen(subscribers: () => subs, viaVpn: true));
        await settle(t, seconds: 1);
        expect(_barText(t), 'يفحص… 50 من 113');

        // الحارس رأى شبكة الوكيل ⇒ الوضع ينطفي ويُترك فحص الخادم
        VpnNow.exitMode(auto: true);
        await settle(t, seconds: 1);
        expect(job.phase, VpnBarPhase.idle);
        expect(_barText(t), 'توقّف الفحص — رجعت لشبكتك');
        expect(find.textContaining('انتهى الفحص'), findsNothing, reason: 'لا «✓ انتهى» فحصٍ أقدم');
        expect(find.text('لم يُفحص بعد'), findsNothing);
        expect(find.byKey(const ValueKey('subs-check-progress-bar')), findsNothing);
        expect((await _copy(t)).split('\n')[1], 'توقّف الفحص — رجعت لشبكتك');
        await t.pump(const Duration(seconds: 9)); // سطر «رجعت لشبكتك» يختفي بعد ٨ ث
        await _done(t);
      });
    }
  });

  // ───────────── F15: «كل الشركات» — لا يُختم المعروض بوقت أحدث الطرق ─────────────

  group('F15 — «كل الشركات»: كلّ شركةٍ بعمر قراءاتها', () {
    testWidgets('ايرث لنك عبر VPN قبل 23 دقيقة وموجة الهاتف قبل دقيقة: المختارة بوقتها، والتقرير بسطر كلّ شركة',
        (t) async {
      await visualSetUp(s1bSasOwner);
      _mergedTwo();
      final minuteAgo = DateTime.now().subtract(const Duration(minutes: 1));
      final subs = [_s('s.ok', ip: '1').withCompany(_kS), _s('e.ok').withCompany(_kE), _s('e.bad').withCompany(_kE)];
      SubscribersCheck.debugPeek = (s) => s.username == 's.ok' ? _read(minuteAgo) : null;
      final wave = ValueNotifier(SubsWave(endedAt: minuteAgo));
      VpnNow.debugApplyCompany(_kE, const VpnNowResult(ok: true, message: 'تم', readings: {
        'e.ok': VpnSubReading(src: 'cpe', sig: -52, ccq: 96, lan: '100'),
        'e.bad': VpnSubReading(src: 'cpe', sig: -80, ccq: 90, lan: '100'),
      }));
      VpnNow.debugBackdateReadings(const Duration(minutes: 23), company: _kE);
      VpnNow.subscribers.phase = VpnBarPhase.running; // الفتح لا يبدأ فحصاً (لا شبكة)
      addTearDown(() {
        SubscribersCheck.debugPeek = null;
        wave.dispose();
        VpnNow.subscribers.reset();
        VpnNow.clearCompanyReadings();
        MergedMode.reset();
      });
      await pumpVisual(t, const VisualDevice('', Size(390, 1200), 3),
          home: (_) => SubscribersCheckScreen(
              subscribers: () => subs, viaVpn: false, wave: wave, companies: [_co(_kS), _co(_kE)], openCompany: _kS));
      await settle(t, seconds: 1);
      VpnNow.subscribers.reset();
      await settle(t, seconds: 1);
      Finder side() => find.byKey(const ValueKey('subs-check-progress-side'));
      Finder line(String k, String text) =>
          find.descendant(of: find.byKey(ValueKey('subs-check-company-$k')), matching: find.text(text));

      expect(_barText(t), 'انتهى الفحص — 3 مشترك');
      expect(t.widget<Text>(side()).data, 'منذ دقيقة', reason: 'آخر ما انتهى — والبطاقة تقول عمر كلّ شركة');

      // ايرث لنك وحدها: قراءاتها عمرها 23 دقيقة — لا «منذ دقيقة» موجة الهاتف
      await t.tap(find.byKey(const ValueKey('subs-check-company-$_kE')));
      await settle(t, seconds: 1);
      expect(_barText(t), 'انتهى الفحص — 2 مشترك');
      expect(t.widget<Text>(side()).data, 'منذ 23 دقيقة');
      final one = (await _copy(t)).split('\n');
      expect(one[1], 'انتهى الفحص — 2 مشترك · منذ 23 دقيقة');
      expect(one.where((l) => l.startsWith('• سوبرنت')), isEmpty, reason: 'التقرير لشركةٍ واحدة');
      expect(one, contains('• ايرث لنك — عبر VPN الشركة · منذ 23 دقيقة · قُرئ 2 من 2'));

      // الكلّ: سطر كلّ شركةٍ بعمره — في البطاقة والتقرير المنسوخ
      await t.tap(find.byKey(const ValueKey('subs-check-company-$_kE')));
      await settle(t, seconds: 1);
      expect(line(_kS, 'من شبكتك · منذ دقيقة · قُرئ 1 من 1'), findsOneWidget);
      expect(line(_kE, 'عبر VPN الشركة · منذ 23 دقيقة · قُرئ 2 من 2'), findsOneWidget);
      final all = await _copy(t);
      expect(all, contains('\n\nالشركات:\n• سوبرنت — من شبكتك · منذ دقيقة · قُرئ 1 من 1\n'
          '• ايرث لنك — عبر VPN الشركة · منذ 23 دقيقة · قُرئ 2 من 2'));
      await _done(t);
    });
  });

  // ───────────── R2-subui-1: «توقّف الفحص» يخصّ الفحص الذي رأته الشاشة ─────────────

  group('R2-subui-1 — تركٌ قبل الفتح ليس فحص الشاشة: آخر فحصٍ اكتمل بعمره، والترك والشاشة مفتوحة يُقال', () {
    Finder side() => find.byKey(const ValueKey('subs-check-progress-side'));
    const why = 'توقّف الفحص — رجعت لشبكتك';

    /// «وضع VPN» أعاد الفحص والحارس رأى شبكة الوكيل فأطفأه — و«الفحص العامّ» مغلق.
    void stopRun(VpnNowJob job) {
      VpnNow.mode.value = true;
      job.phase = VpnBarPhase.running;
      VpnNow.exitMode(auto: true);
    }

    Future<void> stopWhileOpen(WidgetTester t, VpnNowJob job) async {
      VpnNow.mode.value = true;
      job.phase = VpnBarPhase.running;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      job.notifyListeners();
      await settle(t, seconds: 1);
      VpnNow.exitMode(auto: true);
      await settle(t, seconds: 1);
      expect(_barText(t), why, reason: 'تُرك والشاشة مفتوحة — يُقال كما كان');
      await t.pump(const Duration(seconds: 9)); // سطر «رجعت لشبكتك» يختفي بعد ٨ ث
    }

    testWidgets('شركةٌ واحدة: قراءاتٌ قبل 6 دقائق ثمّ فحصٌ تُرك ⇒ الفتح بعدها «انتهى الفحص» بعمره لا «توقّف» بلا وقت',
        (t) async {
      await visualSetUp(s1bSasOwner);
      final subs = [_s('a.u'), _s('b.u')];
      final job = VpnNow.subscribers;
      addTearDown(() {
        job.reset();
        VpnNow.reset();
      });
      VpnNow.debugApply(VpnNowKind.subscribers, const VpnNowResult(ok: true, message: 'تم', readings: {
        'a.u': VpnSubReading(src: 'cpe', sig: -52, ccq: 96, lan: '100'),
        'b.u': VpnSubReading(src: 'cpe', sig: -55, ccq: 95, lan: '100'),
      }));
      VpnNow.debugBackdateReadings(const Duration(minutes: 6));
      stopRun(job);
      expect(job.stopped, why);

      // خارج شبكته ثانيةً فتح «الفحص العامّ» عبر الـVPN — قراءاته دون ١٠ دقائق فلا فحص جديد
      await pumpVisual(t, _phone, home: (_) => SubscribersCheckScreen(subscribers: () => subs, viaVpn: true));
      await settle(t, seconds: 1);
      expect(job.phase, VpnBarPhase.idle, reason: 'لا فحص جديد');
      expect(_barText(t), 'انتهى الفحص — 2 مشترك');
      expect(t.widget<Text>(side()).data, 'منذ 6 دقائق');
      expect((await _copy(t)).split('\n')[1], 'انتهى الفحص — 2 مشترك · منذ 6 دقائق');

      await stopWhileOpen(t, job);
      await _done(t);
    });

    testWidgets('«كل الشركات» عبر الـVPN: الشيء نفسه', (t) async {
      await visualSetUp(s1bSasOwner);
      _mergedTwo();
      final subs = [_s('s.a').withCompany(_kS), _s('e.a').withCompany(_kE)];
      final job = VpnNow.subscribers;
      addTearDown(() {
        job.reset();
        VpnNow.reset();
        MergedMode.reset();
      });
      VpnNow.debugApplyCompany(_kS, const VpnNowResult(ok: true, message: 'تم', readings: {
        's.a': VpnSubReading(src: 'cpe', sig: -52, ccq: 96, lan: '100'),
      }));
      VpnNow.debugApplyCompany(_kE, const VpnNowResult(ok: true, message: 'تم', readings: {
        'e.a': VpnSubReading(src: 'cpe', sig: -55, ccq: 95, lan: '100'),
      }));
      VpnNow.debugBackdateReadings(const Duration(minutes: 6), company: _kS);
      VpnNow.debugBackdateReadings(const Duration(minutes: 6), company: _kE);
      job
        ..queue = const [_kS, _kE]
        ..current = _kE;
      stopRun(job);
      expect(job.stopped, why);

      await pumpVisual(t, const VisualDevice('', Size(390, 1200), 3),
          home: (_) => SubscribersCheckScreen(
              subscribers: () => subs, viaVpn: true, companies: [_co(_kS), _co(_kE)], openCompany: _kS));
      await settle(t, seconds: 1);
      expect(job.phase, VpnBarPhase.idle, reason: 'لا فحص جديد');
      expect(_barText(t), 'انتهى الفحص — 2 مشترك');
      expect(t.widget<Text>(side()).data, 'منذ 6 دقائق');

      await stopWhileOpen(t, job);
      await _done(t);
    });
  });

  // ───────────── R2-subui-2: شركةٌ طريقها VPN ولم تُفحص عبره ─────────────

  group('R2-subui-2 — «كل الشركات»: سؤال الهاتف ليس فحص شركةٍ طريقها VPN', () {
    for (final withNote in [true, false]) {
      testWidgets('ايرث لنك ${withNote ? 'تحتاج VPN' : 'لم تُفحص بعد عبر VPN'} والهاتف سأل أجهزتها قبل دقيقة بلا ردّ ⇒ '
          'لا «انتهى الفحص»', (t) async {
        await visualSetUp(s1bSasOwner);
        _mergedTwo();
        final minuteAgo = DateTime.now().subtract(const Duration(minutes: 1));
        final subs = [
          _s('s.ok', ip: '1').withCompany(_kS),
          _s('e.one', ip: '5').withCompany(_kE),
          _s('e.two', ip: '6').withCompany(_kE),
        ];
        // الموجة سألت كلّ الصفوف — أجهزة ايرث لنك لا يصلها موبايلك
        SubscribersCheck.debugPeek =
            (s) => s.username == 's.ok' ? _read(minuteAgo) : (snap: null, stale: false, at: minuteAgo);
        final wave = ValueNotifier(SubsWave(endedAt: minuteAgo));
        if (withNote) VpnNow.debugNote(_kE, '«ايرث لنك» تحتاج VPN');
        VpnNow.subscribers.phase = VpnBarPhase.running; // الفتح لا يبدأ فحصاً (لا شبكة)
        addTearDown(() {
          SubscribersCheck.debugPeek = null;
          VpnNow.debugNote(_kE, null);
          wave.dispose();
          VpnNow.subscribers.reset();
          VpnNow.clearCompanyReadings();
          MergedMode.reset();
        });
        await pumpVisual(t, const VisualDevice('', Size(390, 1200), 3),
            home: (_) => SubscribersCheckScreen(
                subscribers: () => subs, viaVpn: false, wave: wave, companies: [_co(_kS), _co(_kE)], openCompany: _kS));
        await settle(t, seconds: 1);
        VpnNow.subscribers.reset();
        await settle(t, seconds: 1);
        Finder side() => find.byKey(const ValueKey('subs-check-progress-side'));

        await t.tap(find.byKey(const ValueKey('subs-check-company-$_kE')));
        await settle(t, seconds: 1);
        final bar = withNote ? '«ايرث لنك» تحتاج VPN' : 'لم يُفحص بعد';
        expect(_barText(t), bar, reason: 'سطرها في بطاقة الشركات بلا وقت — ومشتركوها «لم يُفحص»');
        expect(side(), findsNothing, reason: 'لا وقت فحصٍ لها');
        expect(find.byKey(const ValueKey('subs-check-progress-bar')), findsNothing, reason: 'لا شريط ممتلئ أخضر');
        expect((await _copy(t)).split('\n')[1], bar);

        // المفتوحة من شبكتك: «انتهى الفحص» بوقت موجتها كما كان
        await t.tap(find.byKey(const ValueKey('subs-check-company-$_kS')));
        await settle(t, seconds: 1);
        expect(_barText(t), 'انتهى الفحص — 1 مشترك');
        expect(t.widget<Text>(side()).data, 'منذ دقيقة');
        await _done(t);
      });
    }
  });

  // ───────────── R2-subui-3: يُعاد فحصها أو بانتظار دورها — عمر المعروض بسطرها ─────────────

  group('R2-subui-3 — «كل الشركات»: قراءات شركةٍ يُعاد فحصها بعمرها', () {
    Finder line(String k, String text) =>
        find.descendant(of: find.byKey(ValueKey('subs-check-company-$k')), matching: find.text(text));

    testWidgets('عبر الـVPN: «بانتظار دورها… · قراءات منذ 20 دقيقة» ثمّ «يُفحص…» بالعمر نفسه — كاملةً على ٣٢٠',
        (t) async {
      await visualSetUp(s1bSasOwner);
      _mergedTwo();
      final subs = [_s('s.ok').withCompany(_kS), _s('e.ok').withCompany(_kE), _s('e.bad').withCompany(_kE)];
      VpnNow.debugApplyCompany(_kS, const VpnNowResult(ok: true, message: 'تم', readings: {
        's.ok': VpnSubReading(src: 'cpe', sig: -50, ccq: 95, lan: '100'),
      }));
      VpnNow.debugApplyCompany(_kE, const VpnNowResult(ok: true, message: 'تم', readings: {
        'e.ok': VpnSubReading(src: 'cpe', sig: -52, ccq: 96, lan: '100'),
        'e.bad': VpnSubReading(src: 'cpe', sig: -80, ccq: 90, lan: '100'),
      }));
      VpnNow.debugBackdateReadings(const Duration(minutes: 2), company: _kS);
      VpnNow.debugBackdateReadings(const Duration(minutes: 20), company: _kE);
      final job = VpnNow.subscribers;
      // «وضع VPN» يعيد الفحص والشاشة مفتوحة: سوبرنت الآن وايرث لنك بعدها
      job
        ..phase = VpnBarPhase.running
        ..queue = const [_kS, _kE]
        ..current = _kS
        ..done = 5
        ..total = 22;
      addTearDown(() {
        job.reset();
        VpnNow.clearCompanyReadings();
        MergedMode.reset();
      });
      await pumpVisual(t, const VisualDevice('', Size(320, 1200), 3),
          home: (_) => SubscribersCheckScreen(
              subscribers: () => subs, viaVpn: true, companies: [_co(_kS), _co(_kE)], openCompany: _kS));
      await settle(t, seconds: 1);
      expect(_barText(t), 'يفحص… 5 من 22 · «سوبرنت» عبر VPN');
      const waits = 'بانتظار دورها عبر VPN · قراءات منذ 20 دقيقة · قُرئ 2 من 2';
      expect(line(_kS, 'يُفحص عبر VPN الشركة… · قراءات منذ دقيقتين · قُرئ 1 من 1'), findsOneWidget);
      expect(line(_kE, waits), findsOneWidget, reason: '«1 بمشكلة · 1 سليم» من فحصٍ عمره 20 دقيقة');
      expect(t.renderObject<RenderParagraph>(line(_kE, waits)).didExceedMaxLines, isFalse, reason: 'تُقرأ كاملةً');
      expect(await _copy(t), contains('• ايرث لنك — $waits'));

      job.current = _kE;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      job.notifyListeners();
      await settle(t, seconds: 1);
      const here = 'يُفحص عبر VPN الشركة… · قراءات منذ 20 دقيقة · قُرئ 2 من 2';
      expect(line(_kE, here), findsOneWidget);
      expect(t.renderObject<RenderParagraph>(line(_kE, here)).didExceedMaxLines, isFalse);
      expect(line(_kS, 'عبر VPN الشركة · منذ دقيقتين · قُرئ 1 من 1'), findsOneWidget, reason: 'فُحصت قبلها');
      await _done(t);
    });

    testWidgets('مقروؤها كلّه من شبكتك (أحدث من فحص VPN) وهي بانتظار دورها ⇒ لا عمر VPN على قراءات الهاتف', (t) async {
      await visualSetUp(s1bSasOwner);
      _mergedTwo();
      final minuteAgo = DateTime.now().subtract(const Duration(minutes: 1));
      final subs = [_s('s.ok', ip: '1').withCompany(_kS), _s('e.ok', ip: '2').withCompany(_kE)];
      SubscribersCheck.debugPeek = (s) => _read(minuteAgo);
      final wave = ValueNotifier(SubsWave(endedAt: minuteAgo));
      VpnNow.debugApplyCompany(_kE, const VpnNowResult(ok: true, message: 'تم', readings: {
        'e.ok': VpnSubReading(src: 'cpe', sig: -52, ccq: 96, lan: '100'),
      }));
      VpnNow.debugBackdateReadings(const Duration(minutes: 20), company: _kE);
      final job = VpnNow.subscribers
        ..phase = VpnBarPhase.running
        ..queue = const [_kE];
      addTearDown(() {
        SubscribersCheck.debugPeek = null;
        wave.dispose();
        job.reset();
        VpnNow.clearCompanyReadings();
        MergedMode.reset();
      });
      await pumpVisual(t, const VisualDevice('', Size(390, 1200), 3),
          home: (_) => SubscribersCheckScreen(
              subscribers: () => subs, viaVpn: false, wave: wave, companies: [_co(_kS), _co(_kE)], openCompany: _kS));
      await settle(t, seconds: 1);
      expect(line(_kE, 'بانتظار دورها عبر VPN · قُرئ 1 من 1'), findsOneWidget);
      await _done(t);
    });
  });

  // ───────────── R2-sublogic-4: «قُرئ R من N متّصل» من المتّصلين وحدهم ─────────────

  group('R2-sublogic-4 — سطر الشركة: غير المتّصل خارج «قُرئ» وإن قُرئ سابقاً', () {
    testWidgets('متّصلان مقروءان + غير متّصلٍ بقراءةٍ سابقة + غير متّصلٍ بلا قراءة ⇒ «قُرئ 2 من 2 متّصل» لا «3 من 3»',
        (t) async {
      await visualSetUp(s1bSasOwner);
      _mergedTwo();
      final minuteAgo = DateTime.now().subtract(const Duration(minutes: 1));
      final subs = [
        _s('s.on1', ip: '1').withCompany(_kS),
        _s('s.on2', ip: '2').withCompany(_kS),
        _s('s.off.read', online: false, ip: '3').withCompany(_kS),
        _s('s.off', online: false).withCompany(_kS),
        _s('e.on').withCompany(_kE),
        _s('e.off.read', online: false).withCompany(_kE),
      ];
      final peeks = {'s.on1': _read(minuteAgo), 's.on2': _read(minuteAgo), 's.off.read': _read(minuteAgo)};
      SubscribersCheck.debugPeek = (s) => peeks[s.username];
      final wave = ValueNotifier(SubsWave(endedAt: minuteAgo));
      VpnNow.debugApplyCompany(_kE, const VpnNowResult(ok: true, message: 'تم', readings: {
        'e.on': VpnSubReading(src: 'cpe', sig: -52, ccq: 96, lan: '100'),
        'e.off.read': VpnSubReading(src: 'cpe', sig: -55, ccq: 95, lan: '100'),
      }));
      VpnNow.debugBackdateReadings(const Duration(minutes: 3), company: _kE);
      VpnNow.subscribers.phase = VpnBarPhase.running; // الفتح لا يبدأ فحصاً (لا شبكة)
      addTearDown(() {
        SubscribersCheck.debugPeek = null;
        wave.dispose();
        VpnNow.subscribers.reset();
        VpnNow.clearCompanyReadings();
        MergedMode.reset();
      });
      await pumpVisual(t, const VisualDevice('', Size(390, 1200), 3),
          home: (_) => SubscribersCheckScreen(
              subscribers: () => subs, viaVpn: false, wave: wave, companies: [_co(_kS), _co(_kE)], openCompany: _kS));
      await settle(t, seconds: 1);
      VpnNow.subscribers.reset();
      await settle(t, seconds: 1);
      Finder line(String k, String text) =>
          find.descendant(of: find.byKey(ValueKey('subs-check-company-$k')), matching: find.text(text));
      const sLine = 'من شبكتك · منذ دقيقة · قُرئ 2 من 2 متّصل';
      const eLine = 'عبر VPN الشركة · منذ 3 دقائق · قُرئ 1 من 1 متّصل';
      expect(line(_kS, sLine), findsOneWidget, reason: 'المتّصلون 2 — s.off.read غير متّصل وإن قُرئ سابقاً');
      expect(line(_kE, eLine), findsOneWidget);
      expect(await _copy(t), contains('• سوبرنت — $sLine\n• ايرث لنك — $eLine'));
      await _done(t);
    });
  });

  // ───────────── R3-subui-1: شركةٌ مختارة قُرئ بعضها من الهاتف ⇒ «انتهى الفحص» بوقت الهاتف ─────────────

  group('R3-subui-1 — «كل الشركات»: المختارة وقد قُرئ بعضها من الهاتف ⇒ «انتهى الفحص» بوقته لا «لم يُفحص بعد»', () {
    for (final (viaVpn, withNote) in const [(false, false), (false, true), (true, true)]) {
      testWidgets('${viaVpn ? 'عبر الـVPN' : 'من شبكتك'} — ايرث لنك ${withNote ? 'تحتاج VPN' : 'بلا فحص VPN'} '
          'والهاتف قرأ e.one ${viaVpn ? 'قبل ساعتين' : 'قبل دقيقة'}', (t) async {
        await visualSetUp(s1bSasOwner);
        _mergedTwo();
        final at = DateTime.now().subtract(viaVpn ? const Duration(hours: 2) : const Duration(minutes: 1));
        final subs = [
          _s('s.ok', ip: '1').withCompany(_kS),
          _s('e.one', ip: '5').withCompany(_kE),
          _s('e.two', ip: '6').withCompany(_kE),
        ];
        // جهاز e.one يصله موبايلك فقُرئ، وe.two سُئل بلا ردّ (من شبكتك) أو لم يُسأل (عبر الـVPN)
        SubscribersCheck.debugPeek = (s) => switch (s.username) {
              'e.one' => _read(at),
              'e.two' => viaVpn ? null : (snap: null, stale: false, at: at),
              _ => viaVpn ? null : _read(at),
            };
        final wave = ValueNotifier(SubsWave(endedAt: at));
        if (viaVpn) {
          VpnNow.debugApplyCompany(_kS, const VpnNowResult(ok: true, message: 'تم', readings: {
            's.ok': VpnSubReading(src: 'cpe', sig: -50, ccq: 95, lan: '100'),
          }));
          VpnNow.debugBackdateReadings(const Duration(minutes: 2), company: _kS);
        }
        if (withNote) VpnNow.debugNote(_kE, '«ايرث لنك» تحتاج VPN');
        VpnNow.subscribers.phase = VpnBarPhase.running; // الفتح لا يبدأ فحصاً (لا شبكة)
        addTearDown(() {
          SubscribersCheck.debugPeek = null;
          VpnNow.debugNote(_kE, null);
          wave.dispose();
          VpnNow.subscribers.reset();
          VpnNow.clearCompanyReadings();
          MergedMode.reset();
        });
        await pumpVisual(t, const VisualDevice('', Size(390, 1200), 3),
            home: (_) => SubscribersCheckScreen(
                subscribers: () => subs,
                viaVpn: viaVpn,
                wave: viaVpn ? null : wave,
                companies: [_co(_kS), _co(_kE)],
                openCompany: _kS));
        await settle(t, seconds: 1);
        VpnNow.subscribers.reset();
        await settle(t, seconds: 1);
        final row = 'من شبكتك · قُرئ 1 من 2${withNote ? ' · بلا VPN للباقي' : ''}';
        expect(find.descendant(of: find.byKey(const ValueKey('subs-check-company-$_kE')), matching: find.text(row)),
            findsOneWidget);

        await t.tap(find.byKey(const ValueKey('subs-check-company-$_kE')));
        await settle(t, seconds: 1);
        final age = viaVpn ? 'منذ ساعتين' : 'منذ دقيقة';
        expect(_barText(t), 'انتهى الفحص — 2 مشترك', reason: 'سطرها «قُرئ 1 من 2» من شبكتك — لا «لم يُفحص بعد»');
        expect(t.widget<Text>(find.byKey(const ValueKey('subs-check-progress-side'))).data, age);
        final copy = await _copy(t);
        expect(copy.split('\n')[1], 'انتهى الفحص — 2 مشترك · $age');
        expect(copy, contains('• ايرث لنك — $row'));
        await _done(t);
      });
    }
  });

  // ───────────── R3-subui-2: «كل الشركات» عبر الـVPN — قراءة الهاتف بعمرها في صفّها ─────────────

  group('R3-subui-2 — «كل الشركات» عبر الـVPN: قراءة الهاتف المعروضة بعمرها', () {
    testWidgets('ايرث لنك بانتظار دورها ومقروؤها من الهاتف قبل ساعتين ⇒ صفّه «منذ ساعتين»؛ '
        'قراءة الخادم بعمر سطر شركتها', (t) async {
      await visualSetUp(s1bSasOwner);
      _mergedTwo();
      final twoHours = DateTime.now().subtract(const Duration(hours: 2));
      final subs = [_s('s.ok').withCompany(_kS), _s('e.ok', ip: '2').withCompany(_kE)];
      SubscribersCheck.debugPeek = (s) => s.username == 'e.ok' ? _read(twoHours) : null;
      VpnNow.debugApplyCompany(_kS, const VpnNowResult(ok: true, message: 'تم', readings: {
        's.ok': VpnSubReading(src: 'cpe', sig: -50, ccq: 95, lan: '100'),
      }));
      // فحص ايرث لنك قبل 20 دقيقة لم يقرأ e.ok ⇒ تُعرض قراءة الهاتف (ذاكرة الفحص بأيّ عمر)
      VpnNow.debugApplyCompany(_kE, const VpnNowResult(ok: true, message: 'تم', readings: {}));
      VpnNow.debugBackdateReadings(const Duration(minutes: 2), company: _kS);
      VpnNow.debugBackdateReadings(const Duration(minutes: 20), company: _kE);
      final job = VpnNow.subscribers
        ..phase = VpnBarPhase.running
        ..queue = const [_kS, _kE]
        ..current = _kS
        ..done = 5
        ..total = 22;
      addTearDown(() {
        SubscribersCheck.debugPeek = null;
        job.reset();
        VpnNow.clearCompanyReadings();
        MergedMode.reset();
      });
      await pumpVisual(t, const VisualDevice('', Size(390, 1200), 3),
          home: (_) => SubscribersCheckScreen(
              subscribers: () => subs, viaVpn: true, companies: [_co(_kS), _co(_kE)], openCompany: _kS));
      await settle(t, seconds: 1);
      Finder line(String k, String text) =>
          find.descendant(of: find.byKey(ValueKey('subs-check-company-$k')), matching: find.text(text));
      List<String> texts(String k, String u) => [
            for (final x in t.widgetList<Text>(
                find.descendant(of: find.byKey(ValueKey('subs-check-row-$k|$u')), matching: find.byType(Text))))
              if (x.data != null) x.data!,
          ];
      expect(line(_kS, 'يُفحص عبر VPN الشركة… · قراءات منذ دقيقتين · قُرئ 1 من 1'), findsOneWidget);
      expect(line(_kE, 'بانتظار دورها عبر VPN · قُرئ 1 من 1'), findsOneWidget,
          reason: 'قراءتها من الهاتف — عمرها بصفّها');
      await _tapSeg(t, 'healthy');
      expect(texts(_kE, 'e.ok').where((x) => x.endsWith(' · منذ ساعتين')), hasLength(1),
          reason: 'قراءة الهاتف قبل ساعتين لا تُعرض بلا عمر');
      final vpnRow = texts(_kS, 's.ok');
      expect(vpnRow, isNotEmpty);
      expect(vpnRow.where((x) => x.contains('منذ')), isEmpty, reason: 'قراءة الخادم عمرها بسطر شركتها');

      job.reset();
      await settle(t, seconds: 1);
      expect(texts(_kE, 'e.ok').where((x) => x.endsWith(' · منذ ساعتين')), hasLength(1), reason: 'وبعد انتهاء الفحص');
      await _done(t);
    });
  });
}
