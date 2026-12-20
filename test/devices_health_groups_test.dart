import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/device_groups.dart';
import 'package:rad_mysvcs/screens/network_devices/device_vitals.dart';
import 'package:rad_mysvcs/screens/network_devices/devices_filters.dart';
import 'package:rad_mysvcs/screens/network_devices/network_devices_screen.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/_grade.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_big_card.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/device_groups_view.dart';
import 'package:rad_mysvcs/services/ai_assistant_state.dart';
import 'package:rad_mysvcs/services/device_alerts_service.dart';
import 'package:rad_mysvcs/services/device_stats_cache.dart';
import 'package:rad_mysvcs/theme/colors.dart';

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

    test('ستاك السكتر (٢٠ ديسمبر): زمن الردّ · المتّصلون · متوسّط الإشارة · معدّل CCQ — ما عُرف وحده، بلا صفرٍ ولا «…»', () {
      String? k(NetworkDevice d, DeviceDetail? det) => sectorStackOf(d, det)?.toString().replaceAll(RegExp('[\u2066-\u2069]'), '');
      DeviceDetail full(List<(int, int?)> peers, {int? ccq}) => DeviceDetail(
            peers: [for (final (i, (rx, tx)) in peers.indexed) PeerLink(name: 'c$i', signal: rx, txSignal: tx)],
            glance: DeviceGlance(peersKnown: true, isAp: true, sectorCcq: ccq),
          );
      // القائمة مقروءة (يوبيكويتي، أو المفصّلة): العدد منها، والمتوسّط كما يستقبلوننا (tx أوّلاً): (−79 −55 −52) ÷ 3 = −62
      expect(k(_dev(1, 'sector'), full([(-60, -79), (-55, null), (-50, -52)], ccq: 93)), '9 ms | 3 | −62 | 93%');
      // قراءة ميكروتك الخفيفة: العدد والمعدّل بلا قائمة ⇒ لا متوسّط إشارة (لا رقم مخترع)
      expect(k(_dev(2, 'sector'), const DeviceDetail(glance: DeviceGlance(sectorClients: 5, sectorCcq: 88))), '9 ms | 5 |  | CCQ 88%');
      expect(k(_dev(2, 'sector'), const DeviceDetail(glance: DeviceGlance(sectorCcq: 74))), '9 ms |  |  | CCQ 74%');
      // صفرٌ قاله الجهاز صفر — لا «مجهول»
      expect(k(_dev(2, 'sector'), const DeviceDetail(glance: DeviceGlance(sectorClients: 0))), '9 ms | 0 |  | ');
      expect(k(_dev(2, 'sector'), full(const [])), '9 ms | 0 |  | ');
      expect(k(_dev(2, 'sector', ms: null), const DeviceDetail(glance: DeviceGlance(sectorClients: 1284))), ' | 1,284 |  | ');
      // سجلّه «راوتر» وهو يبثّ لمشتركين ⇒ سكترٌ بدوره الحيّ
      expect(k(_dev(3, 'router'), full([(-61, null), (-67, null)])), '9 ms | 2 | −64 | ');
      // يبقى على «الرقم الأهمّ» كما كان: بلا قراءة، بلا قياس، غير السكتر، وغير السليم
      expect(k(_dev(4, 'sector'), null), isNull);
      expect(k(_dev(4, 'sector'), const DeviceDetail(glance: DeviceGlance(cpu: 12))), isNull);
      expect(k(_dev(5, 'link'), const DeviceDetail(glance: DeviceGlance(signal: -52, ccq: 91, rxRateMbps: 520))), isNull);
      expect(k(_dev(6, 'other', brand: 'bdcom'), const DeviceDetail(glance: DeviceGlance(onusOnline: 231, onusTotal: 248))), isNull);
      const light = DeviceDetail(glance: DeviceGlance(sectorClients: 5, sectorCcq: 88));
      expect(k(_dev(7, 'sector', status: 'offline', since: const Duration(hours: 3)), light), isNull);
      expect(k(_dev(8, 'sector', flaps: 6), light), isNull);
      expect(k(_dev(9, 'sector', status: 'unknown'), light), isNull);
      expect(k(_dev(10, 'sector', creds: false), light), isNull);
    });

    test('ملخّص مجموعة السكترات يعدّ القراءة الخفيفة أيضاً — كأرقام صفوفها؛ و«أضعفهم» من القوائم وحدها', () {
      final a = _dev(1, 'sector'), b = _dev(2, 'sector'), c = _dev(3, 'sector');
      final det = <int, DeviceDetail>{
        1: _sector([(-60, -79), (-58, -70)]),
        2: const DeviceDetail(glance: DeviceGlance(sectorClients: 5, sectorCcq: 88)),
      };
      String? s(List<NetworkDevice> l) =>
          groupSummaryOf(DeviceRole.sector, l, (d) => det[d.id])?.replaceAll(RegExp('[\u2066-\u2069]'), '');
      expect(s([a, b, c]), '7 متّصل · أضعفهم −79');
      expect(s([b]), '5 متّصل');
      det[3] = const DeviceDetail(glance: DeviceGlance(sectorCcq: 61));
      expect(s([c]), isNull, reason: 'لا عدد ولا CCQ وصلة: كما كان (معدّل السكتر ليس «أضعف CCQ»)');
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

  group('صفّ السكتر — ستاك القياسات (الرسم)', () {
    setUpAll(simSetUpAll);
    tearDown(() => DeviceStatsCache.instance.clear());

    String plain(RenderParagraph p) => p.text.toPlainText().replaceAll(RegExp('[\u2066-\u2069]'), '');
    Finder row(int id) => find.byKey(ValueKey(('row', id)));
    List<RenderParagraph> paragraphs(WidgetTester t, Finder scope) {
      final out = <RenderParagraph>[];
      void walk(RenderObject r) {
        if (r is RenderParagraph) out.add(r);
        r.visitChildren(walk);
      }

      for (final e in scope.evaluate()) {
        walk(e.renderObject!);
      }
      return out;
    }

    RenderParagraph para(WidgetTester t, int id, String text) =>
        paragraphs(t, row(id)).firstWhere((p) => plain(p) == text, orElse: () => fail('لا «$text» في صفّ $id: ${paragraphs(t, row(id)).map(plain).toList()}'));
    bool has(WidgetTester t, int id, String text) => paragraphs(t, row(id)).any((p) => plain(p) == text);
    double top(RenderParagraph p) => p.localToGlobal(Offset.zero).dy;
    Color? spanColor(RenderParagraph p, String part) {
      Color? found;
      p.text.visitChildren((sp) {
        if (sp is TextSpan && sp.text != null && sp.text!.replaceAll(RegExp('[\u2066-\u2069]'), '') == part) found = sp.style?.color;
        return true;
      });
      return found;
    }

    DeviceDetail full(List<(int, int?)> peers, {int? ccq}) => DeviceDetail(
          peers: [for (final (i, (rx, tx)) in peers.indexed) PeerLink(name: 'c$i', signal: rx, txSignal: tx)],
          glance: DeviceGlance(peersKnown: true, isAp: true, sectorCcq: ccq),
        );

    /// سكترٌ قويّ بقائمته (١)، سكتر ميكروتك بقراءته الخفيفة (٢)، سكترٌ ضعيف (٣)، سكترٌ لم يُقرأ (٤)، لنك (٥)، سكترٌ مفصول (٦).
    List<NetworkDevice> seed() {
      final cache = DeviceStatsCache.instance;
      cache.putVitals(1, const [], full([(-60, -79), (-55, null), (-50, -52)], ccq: 93));
      cache.putLight(2, const DeviceDetail(glance: DeviceGlance(sectorClients: 5, sectorCcq: 88)));
      cache.putVitals(3, const [], full([(-84, -88), (-80, -86)], ccq: 35));
      cache.putLight(5, const DeviceDetail(glance: DeviceGlance(signal: -52, rxRateMbps: 520)));
      cache.putLight(6, const DeviceDetail(glance: DeviceGlance(sectorClients: 4, sectorCcq: 90)));
      return [
        _dev(1, 'sector', brand: 'ubnt'),
        _dev(2, 'sector', ms: 12),
        _dev(3, 'sector', ms: 45),
        _dev(4, 'sector', ms: 28),
        _dev(5, 'link', ms: 7),
        _dev(6, 'sector', status: 'offline', since: const Duration(hours: 3)),
      ];
    }

    Future<void> pumpRows(WidgetTester t, List<NetworkDevice> devices, {double width = 390, bool dark = false}) async {
      await pumpSim(t, SimVariant(width, dark: dark),
          settle: false,
          home: (_) => Scaffold(
                body: SingleChildScrollView(
                  child: Column(children: [
                    for (final d in devices)
                      DeviceRowTile(
                          key: ValueKey(('row', d.id)), device: d, regionName: 'برج الشهداء', regionColor: AppColors.brand, onTap: () {}),
                  ]),
                ),
              ));
      await t.pump(const Duration(milliseconds: 300));
    }

    testWidgets('بالطرف: زمن الردّ فوق، شارة المتّصلين تحته، ثمّ الإشارة · CCQ بلون درجتهما — وما سواه كما كان', (t) async {
      await pumpRows(t, seed());
      expect(t.takeException(), isNull);
      // (١) القائمة مقروءة: الثلاثة، مرتّبةً من فوق لتحت
      final ms = para(t, 1, '9 ms'), n = para(t, 1, '3'), line = para(t, 1, '−62 · 93%');
      expect(top(ms), lessThan(top(n)));
      expect(top(n), lessThan(top(line)));
      expect(find.descendant(of: row(1), matching: find.byIcon(LucideIcons.users300)), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('3.? متّصل')), findsOneWidget);
      expect(has(t, 1, '3 متّصل') || paragraphs(t, row(1)).any((p) => plain(p).contains('أضعفهم')), isFalse,
          reason: 'الستاك مكان سطرَي «الرقم الأهمّ» لا فوقهما');
      expect(spanColor(line, '−62'), Grade.signal(-62).fill);
      expect(spanColor(line, '93%'), Grade.percentHigherBetter(93).fill);
      // (٢) قراءة ميكروتك الخفيفة: العدد والمعدّل — ولا إشارة مخترعة
      expect(has(t, 2, '12 ms'), isTrue);
      expect(has(t, 2, '5'), isTrue);
      expect(has(t, 2, 'CCQ 88%'), isTrue, reason: 'المعدّل وحده يُسمّى (نسبةٌ عارية تلتبس) — سطره كلّه هذا، بلا فاصلة');
      // (٣) الضعيف يُرى ضعيفاً
      final weak = para(t, 3, '−87 · 35%');
      expect(spanColor(weak, '−87'), AppTone.danger.fill);
      expect(spanColor(weak, '35%'), AppTone.danger.fill);
      // (٤) لم يُقرأ: زمن الردّ وسببه كما كان — لا شارة ولا «…»
      expect(has(t, 4, '28 ms') && has(t, 4, 'زمن الردّ'), isTrue);
      expect(find.descendant(of: row(4), matching: find.byIcon(LucideIcons.users300)), findsNothing);
      // (٥) اللنك برقمه الأهمّ كما كان
      expect(has(t, 5, '−52 dBm') && has(t, 5, '520 Mbps'), isTrue);
      // (٦) المفصول بمدّته — قراءته المحفوظة لا تُعرض
      expect(has(t, 6, 'مفصول'), isTrue);
      expect(find.descendant(of: row(6), matching: find.byIcon(LucideIcons.users300)), findsNothing);
    });

    testWidgets('«ما عليه أحد»: صفرٌ قاله الجهاز يُعرض شارةً رماديّة لا خضراء', (t) async {
      DeviceStatsCache.instance.putLight(7, const DeviceDetail(glance: DeviceGlance(sectorClients: 0)));
      DeviceStatsCache.instance.putLight(8, const DeviceDetail(glance: DeviceGlance(sectorClients: 4)));
      await pumpRows(t, [_dev(7, 'sector'), _dev(8, 'sector')]);
      Color bg(int id) => (t
              .widget<Container>(find.descendant(of: row(id), matching: find.ancestor(of: find.byIcon(LucideIcons.users300), matching: find.byType(Container))).first)
              .decoration! as BoxDecoration)
          .color!;
      expect(has(t, 7, '0'), isTrue);
      expect(bg(7), AppTone.neutral.softBg);
      expect(bg(8), AppTone.brand.softBg);
    });

    testWidgets('القراءة تصل والصفّ مرسوم ⇒ الستاك يظهر بلا إعادة فتح (DeviceStatsCache.updated)', (t) async {
      await pumpRows(t, [_dev(4, 'sector', ms: 28)]);
      expect(has(t, 4, 'زمن الردّ'), isTrue);
      DeviceStatsCache.instance.putLight(4, const DeviceDetail(glance: DeviceGlance(sectorClients: 7, sectorCcq: 81)));
      await t.pump();
      expect(has(t, 4, '7') && has(t, 4, 'CCQ 81%') && has(t, 4, '28 ms'), isTrue);
      expect(has(t, 4, 'زمن الردّ'), isFalse);
    });

    for (final dark in [false, true]) {
      testWidgets('٣٢٠ × ١٫٢ (${dark ? 'ليلاً' : 'نهاراً'}): الستاك ينزل تحت الوصف في سطرٍ يلتفّ — بلا فيضانٍ ولا نصٍّ مقطوع', (t) async {
        t.platformDispatcher.textScaleFactorTestValue = 1.2;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        final devices = seed();
        DeviceStatsCache.instance.putLight(2, const DeviceDetail(glance: DeviceGlance(sectorClients: 1284, sectorCcq: 100)));
        await pumpRows(t, devices, width: 320, dark: dark);
        expect(t.takeException(), isNull);
        expect(paragraphs(t, find.byType(DeviceRowTile)).where((p) => p.didExceedMaxLines).map(plain), isEmpty);
        // تحت الوصف (النوع · العنوان · المنطقة) لا بجانبه
        final meta = paragraphs(t, row(1)).firstWhere((p) => plain(p) == 'برج الشهداء');
        expect(top(para(t, 1, '3')), greaterThan(top(meta)));
        expect(top(para(t, 1, '−62 · 93%')), greaterThan(top(meta)));
        expect(has(t, 2, '1,284') && has(t, 2, 'CCQ 100%'), isTrue);
        for (final e in find.byType(DeviceRowTile).evaluate()) {
          expect(t.getSize(find.byWidget(e.widget)).width, lessThanOrEqualTo(320));
        }
      });
    }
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
      expect(key('devices-strip'), findsNothing, reason: 'الشريط لوضع التحديد وحده');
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
