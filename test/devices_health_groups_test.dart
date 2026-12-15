import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/device_groups.dart';
import 'package:rad_mysvcs/screens/network_devices/device_vitals.dart';
import 'package:rad_mysvcs/screens/network_devices/devices_filters.dart';
import 'package:rad_mysvcs/screens/network_devices/network_devices_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_big_card.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_groups_view.dart';
import 'package:rad_mysvcs/services/ai_assistant_state.dart';
import 'package:rad_mysvcs/services/device_alerts_service.dart';
import 'package:rad_mysvcs/services/device_stats_cache.dart';

import 'sim_el/sim_harness.dart';
import 'support/ai_status_overlay.dart';
import 'support/devices_demo_data.dart';
import 'visual_perm/visual_perm_harness.dart';

/// قائمة الأجهزة بالتصميم الثالث (١٥ ديسمبر — المالك على صور المقترح: «الثاني حلو، اخلط الكارت ويّا صفوف الأوّل» ثمّ «الثالث حلو،
/// ابدي بيه لنسخة 216»): كارت «الشبكة الآن» + مجموعاتٌ بوظيفة الجهاز بترتيب الشبكة (ما فيه مفصولٌ يتقدّم) + صفٌّ بسطرين فيه
/// «الرقم الأهمّ» لنوعه من آخر قراءةٍ معروفة — ولا رقمٌ مخترع.
class _NoLocalNotifications extends FlutterLocalNotificationsPlatform {}

final _now = DateTime.utc(2026, 12, 15, 9, 0);

NetworkDevice _dev(int id, String type, {String brand = 'mikrotik', String status = 'online', Duration? since, int? ms = 9, bool creds = true, int? flaps}) =>
    NetworkDevice(
      id: id,
      adminId: '1',
      name: 'جهاز $id',
      type: type,
      brand: brand,
      ip: '10.0.0.$id',
      port: 8728,
      lastStatus: status,
      statusSince: since == null ? null : _now.subtract(since),
      lastResponseMs: status == 'online' ? ms : null,
      hasCredentials: creds,
      createdAt: DateTime.utc(2026, 9, 1),
      flapsToday: flaps,
    );

DeviceDetail _sector(List<(int, int?)> peers) => DeviceDetail(
      peers: [for (final (i, (rx, tx)) in peers.indexed) PeerLink(name: 'c$i', signal: rx, txSignal: tx)],
      glance: const DeviceGlance(peersKnown: true, isAp: true),
    );

void main() {
  group('المنطق (بلا شاشة)', () {
    test('الترتيب: ما فيه مفصولٌ يتقدّم، والباقي بترتيب الشبكة؛ داخل المجموعة المفصول الأحدث ثمّ المتقطّع ثمّ ترتيب المستخدم', () {
      final list = [
        _dev(1, 'router'),
        _dev(2, 'link'),
        _dev(3, 'sector'),
        _dev(4, 'sector', status: 'offline', since: const Duration(hours: 3)),
        _dev(5, 'switch'),
        _dev(6, 'sector', flaps: 4),
        _dev(7, 'sector', status: 'offline', since: const Duration(minutes: 25)),
        _dev(8, 'link'),
      ];
      final g = groupDevices(list);
      expect(g.map((x) => x.role), [DeviceRole.sector, DeviceRole.router, DeviceRole.link, DeviceRole.switchRole]);
      expect(g.first.devices.map((d) => d.id), [7, 4, 6, 3], reason: 'المفصول الأحدث (25 د) قبل الأقدم (3 س)، ثمّ المتقطّع');
      expect(g.first.down, 2);
      expect(g.first.flapping, 1);
      expect(g[2].devices.map((d) => d.id), [2, 8], reason: 'ترتيب المستخدم باقٍ');
    });

    test('«متقطّع» من الخادم بثلاث انقطاعاتٍ فأكثر اليوم — والمفصول مفصولٌ ولو تقطّع', () {
      expect(attentionOf(_dev(1, 'link', flaps: 2)), DeviceAttention.ok);
      expect(attentionOf(_dev(1, 'link', flaps: kFlapThreshold)), DeviceAttention.flapping);
      expect(attentionOf(_dev(1, 'link', status: 'offline', flaps: 9)), DeviceAttention.down);
      expect(attentionOf(_dev(1, 'link')), DeviceAttention.ok, reason: 'خادمٌ قديم بلا flaps_today');
    });

    test('الانقطاع الجماعيّ: ٣ فأكثر في الدقيقة نفسها — الأكبر، ولا شيء دون ثلاثة', () {
      final same = [
        for (var i = 1; i <= 6; i++) _dev(i, 'sector', status: 'offline', since: const Duration(hours: 16, minutes: 17)),
        _dev(7, 'link', status: 'offline', since: const Duration(minutes: 5)),
        _dev(8, 'link'),
      ];
      final m = massOutageOf(same)!;
      expect(m.count, 6);
      expect(_now.difference(m.since).inMinutes, 16 * 60 + 17);
      expect(massOutageOf([_dev(1, 'sector', status: 'offline', since: const Duration(hours: 1)), _dev(2, 'sector', status: 'offline', since: const Duration(hours: 1))]), isNull);
    });

    test('الرقم الأهمّ لكلّ نوع — من القراءة، وبلاها زمن الردّ لا رقمٌ مخترع', () {
      String k(NetworkDevice d, DeviceDetail? det) => deviceKeyOf(d, det, now: _now).toString().replaceAll(RegExp('[\u2066-\u2069]'), '');
      // سكتر: المتّصلون وأضعفهم بإشارة الإرسال (tx أوّلاً كبطاقته الكبيرة)
      expect(k(_dev(1, 'sector'), _sector([(-60, -79), (-55, null), (-50, -52)])), '3 متّصل | أضعفهم −79 | normal');
      // لنك: الإشارة والسرعة
      expect(
          k(_dev(2, 'link'), const DeviceDetail(glance: DeviceGlance(signal: -52, rxRateMbps: 520))), '−52 dBm | 520 Mbps | normal');
      // ٦٠ GHz: النسبة
      expect(k(_dev(2, 'link'), const DeviceDetail(glance: DeviceGlance(signalPct: 87, txRateMbps: 1540))), 'الإشارة 87% | 1,540 Mbps | normal');
      // راوتر: المعالج والجلسات
      expect(k(_dev(3, 'router'), const DeviceDetail(glance: DeviceGlance(cpu: 38, ppp: 1284))), 'المعالج 38% | 1,284 جلسة | normal');
      // سويتش: منافذ الكيبل وحدها
      expect(
          k(
              _dev(4, 'switch'),
              const DeviceDetail(ports: [
                PortTraffic(name: 'ether1', up: true),
                PortTraffic(name: 'ether2', up: false),
                PortTraffic(name: 'wlan1', up: true, physical: false),
              ], glance: DeviceGlance(poeWatts: 47.3))),
          '1/2 منفذ | PoE 47 W | normal');
      // أولت
      expect(k(_dev(5, 'other', brand: 'bdcom'), const DeviceDetail(glance: DeviceGlance(onusOnline: 231, onusTotal: 248))),
          '231/248 | مشترك متّصل | normal');
      // بلا قراءة: زمن الردّ
      expect(k(_dev(6, 'router', ms: 4), null), '4 ms | زمن الردّ | normal');
      // بلا بيانات دخول
      expect(k(_dev(7, 'switch', creds: false, ms: 6), null), '6 ms | بلا بيانات دخول | dim');
      // مفصول ومتقطّع ولم يُفحص
      expect(k(_dev(8, 'sector', status: 'offline', since: const Duration(hours: 3)), null), 'مفصول | منذ 3 ساعات | down');
      expect(k(_dev(9, 'sector', flaps: 6), null), 'متقطّع | انقطع 6 مرّات اليوم | flapping');
      expect(k(_dev(10, 'sector', status: 'unknown'), null), '— | لم يُفحص بعد | dim');
    });

    test('ملخّص المجموعة من صفوفها وحدها — والمفصول خارج الحساب', () {
      final a = _dev(1, 'sector'), b = _dev(2, 'sector'), c = _dev(3, 'sector', status: 'offline', since: const Duration(hours: 1));
      final det = {1: _sector([(-60, -79), (-58, -70)]), 2: _sector([(-55, -61)]), 3: _sector([(-90, -95)])};
      String? s(DeviceRole r, List<NetworkDevice> l) =>
          groupSummaryOf(r, l, (d) => det[d.id])?.replaceAll(RegExp('[\u2066-\u2069]'), '');
      expect(s(DeviceRole.sector, [a, b, c]), '3 متّصل · أضعفهم −79');
      final l1 = _dev(4, 'link'), l2 = _dev(5, 'link');
      det[4] = const DeviceDetail(glance: DeviceGlance(signal: -48));
      det[5] = const DeviceDetail(glance: DeviceGlance(signal: -61));
      expect(s(DeviceRole.link, [l1, l2]), 'أضعف إشارة −61 dBm');
      expect(s(DeviceRole.router, [_dev(6, 'router')]), isNull, reason: 'بلا قراءة لا ملخّص');
    });

    test('مرشّح «متقطّع» في التوزيع كالمفصول', () {
      final list = [_dev(1, 'sector', flaps: 5), _dev(2, 'sector'), _dev(3, 'link', status: 'offline', since: const Duration(hours: 1))];
      final f = DevicesFacets.compute(list, const DevicesFilter(status: 'flapping'));
      expect(f.shown.map((d) => d.id), [1]);
      expect(DevicesFacets.compute(list, DevicesFilter.none).status('flapping'), 1);
    });

    test('القراءة الخفيفة للقائمة وحدها: لا تبذر البطاقة الكبيرة (vitalsOf)، والمفصّلة تغلبها ما لم تكن أقدم بدقيقتين', () {
      final cache = DeviceStatsCache.instance;
      var t0 = DateTime.utc(2026, 12, 15, 9);
      final orig = DeviceStatsCache.clock;
      DeviceStatsCache.clock = () => t0;
      addTearDown(() {
        DeviceStatsCache.clock = orig;
        cache.clear();
      });
      const light = DeviceDetail(glance: DeviceGlance(cpu: 10));
      cache.putLight(42, light);
      expect(cache.vitalsOf(42, const Duration(hours: 1)), isNull, reason: 'البطاقة الكبيرة لا تُسكت قراءتها المفصّلة بخفيفة');
      expect(cache.listDetailOf(42, const Duration(minutes: 30))!.detail, same(light));
      const full = DeviceDetail(glance: DeviceGlance(cpu: 20));
      cache.putVitals(42, const [], full);
      expect(cache.listDetailOf(42, const Duration(minutes: 30))!.detail, same(full), reason: 'المفصّلة أحدث');
      t0 = t0.add(const Duration(minutes: 1));
      cache.putLight(42, light);
      expect(cache.listDetailOf(42, const Duration(minutes: 30))!.detail, same(full), reason: 'خفيفةٌ بعد دقيقة لا تمحو المفصّلة');
      t0 = t0.add(const Duration(minutes: 5));
      cache.putLight(42, light);
      expect(cache.listDetailOf(42, const Duration(minutes: 30))!.detail, same(light), reason: 'المفصّلة صارت أقدم بكثير');
      t0 = t0.add(const Duration(hours: 1));
      expect(cache.listDetailOf(42, const Duration(minutes: 30)), isNull, reason: 'لا رقم قديم');
    });
  });

  group('الشاشة (قائمة الهاتف)', () {
    setUpAll(() async {
      await simSetUpAll();
      FlutterLocalNotificationsPlatform.instance = _NoLocalNotifications();
    });

    final names = {for (final j in DevicesDemoData.devices()) j['id'] as int: NetworkDevice.fromJson(j).name};
    Finder device(int id) => find.text(names[id]!);
    Finder key(String k) => find.byKey(ValueKey(k));

    Future<void> settle(WidgetTester t, {int ms = 1500}) async {
      for (var i = 0; i < ms ~/ 100; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> open(WidgetTester t, {double width = 390}) async {
      NetworkDevicesScreen.debugResetView();
      final inner = await visualSetUp(s1bSasOwner);
      ApiClient.dio.httpClientAdapter = AiStatusOverlay(inner, status: aiStatusOff, routes: DevicesDemoData.routes());
      AiAssistantState.reset();
      await pumpSim(t, SimVariant(width, dark: false), settle: false, home: (_) => NetworkDevicesScreen(isActive: ValueNotifier<bool>(false)));
      await settle(t);
      expect(t.takeException(), isNull);
    }

    Future<void> finish(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 25));
      await visualTearDown();
      AiAssistantState.reset();
      DeviceAlertsService.instance.unreadCount.value = 0;
      t.platformDispatcher.clearTextScaleFactorTestValue();
    }

    testWidgets('كارت «الشبكة الآن» مكان الشريط: كم تعمل من كم، والمفصولة، والمجموعات بترتيبها — والسكترات (فيها مفصول) أوّلاً', (t) async {
      await open(t);
      expect(key('devices-health-card'), findsOneWidget);
      expect(key('devices-strip'), findsNothing, reason: 'الشريط في «بطاقات كبيرة» والحاسبة');
      final count = t.widget<Text>(key('devices-health-count')).textSpan!.toPlainText();
      expect(count, startsWith('11 '), reason: 'المتّصلة فعلاً — راوتر الطوارئ لم يُفحص فليس «يعمل»');
      expect(count, contains('من 14 تعمل'));
      expect(find.descendant(of: key('devices-health-offline'), matching: find.text('2 مفصولة')), findsOneWidget);
      expect(key('devices-health-flapping'), findsNothing, reason: 'لا متقطّع ⇒ لا حبّة صفر');
      expect(find.text('كلّ الأجهزة تعمل'), findsNothing, reason: 'فيها مفصولٌ ولم يُفحص');
      // أوّل مجموعة: السكترات (فيها السكتر المفصول)، والمفصول أوّل صفوفها
      final first = key('devices-group-head-sector');
      expect(first, findsOneWidget);
      expect(t.getTopLeft(first).dy, lessThan(t.getTopLeft(device(1)).dy));
      expect(t.getTopLeft(device(3)).dy, lessThan(t.getTopLeft(device(1)).dy), reason: 'السكتر المفصول أوّل مجموعته');
      // الصفّ: الرقم الأهمّ — أجهزة البيانات التجريبيّة بلا بيانات دخول ⇒ زمن الردّ وسببه (لا رقمٌ مخترع)
      expect(find.text('بلا بيانات دخول'), findsWidgets);
      expect(find.text('برج الشهداء'), findsWidgets, reason: 'المنطقة على الصفّ (نقطة لونها واسمها)');
      expect(find.text('مفصول'), findsWidgets);
      await finish(t);
    });

    testWidgets('«2 مفصولة» تصفّي بضغطة وتلغي بالثانية؛ والمجموعة تُطوى برأسها', (t) async {
      await open(t);
      await t.tap(key('devices-health-offline'));
      await settle(t, ms: 500);
      expect(device(3), findsOneWidget);
      expect(device(13), findsOneWidget);
      expect(device(1), findsNothing, reason: 'المتّصل خارج المرشّح');
      await t.tap(key('devices-health-offline'));
      await settle(t, ms: 500);
      expect(device(1), findsOneWidget);
      // الطيّ
      await t.tap(key('devices-group-head-sector'));
      await settle(t, ms: 500);
      expect(device(1), findsNothing);
      expect(key('devices-group-head-sector'), findsOneWidget, reason: 'الرأس باقٍ بعدده وملخّصه');
      await t.tap(key('devices-group-head-sector'));
      await settle(t, ms: 500);
      expect(device(1), findsOneWidget);
      await finish(t);
    });

    testWidgets('٣٢٠ × ١٫٢: الكارت والرؤوس والصفوف بلا فيضانٍ ولا نصٍّ مقطوع', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 1.2;
      await open(t, width: 320);
      expect(t.takeException(), isNull);
      final cut = <String>[];
      for (final scope in [key('devices-health-card'), find.byType(DeviceRowTile), find.byKey(const ValueKey('devices-group-head-sector'))]) {
        for (final e in scope.evaluate()) {
          void walk(RenderObject r) {
            if (r is RenderParagraph && r.didExceedMaxLines) cut.add(r.text.toPlainText());
            r.visitChildren(walk);
          }

          walk(e.renderObject!);
        }
      }
      expect(cut, isEmpty, reason: 'مقطوع: ${cut.join(' | ')}');
      await finish(t);
    });
  });
}
