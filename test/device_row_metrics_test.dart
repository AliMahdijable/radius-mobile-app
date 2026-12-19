import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/device_row_metrics.dart';
import 'package:rad_mysvcs/screens/network_devices/device_sort.dart';
import 'package:rad_mysvcs/screens/network_devices/device_vitals.dart';

/// قياسات صفّ الأجهزة (٢٠ ديسمبر): المستخرِج النقيّ والفرز بـ«المجهول آخراً».
NetworkDevice _dev(int id, String name) => NetworkDevice(
      id: id,
      adminId: '1',
      name: name,
      type: 'sector',
      brand: 'mikrotik',
      ip: '10.0.0.$id',
      port: 80,
      lastStatus: 'online',
      createdAt: DateTime(2026),
    );

DeviceDetail _sector({
  required int peers,
  int? ccq,
  List<int> sig = const [],
}) =>
    DeviceDetail(
      peers: [
        for (var i = 0; i < peers; i++)
          PeerLink(name: 'p$i', txSignal: i < sig.length ? sig[i] : null),
      ],
      glance: DeviceGlance(isAp: true, peersKnown: true, sectorCcq: ccq),
    );

void main() {
  group('DeviceRowMetrics.of', () {
    test('سكتر: المتّصلون=العملاء، الإشارة=متوسّط agentSignal، CCQ=sectorCcq',
        () {
      final m = DeviceRowMetrics.of(_sector(peers: 2, ccq: 71, sig: [-60, -70]));
      expect(m.connected, 2);
      expect(m.signal, -65);
      expect(m.ccq, 71);
      expect(m.hasAny, isTrue);
    });

    test('peersKnown=false ⇒ المتّصلون null (لا صفرٌ كاذب)', () {
      final m = DeviceRowMetrics.of(DeviceDetail(
        peers: [const PeerLink(name: 'a', txSignal: -60)],
        glance: const DeviceGlance(isAp: true, peersKnown: false),
      ));
      expect(m.connected, isNull);
    });

    test('أولت: المتّصلون = onusOnline', () {
      final m = DeviceRowMetrics.of(const DeviceDetail(
        glance: DeviceGlance(onusOnline: 30, onusTotal: 40, peersKnown: false),
      ));
      expect(m.connected, 30);
    });

    test('وصلة: الإشارة=إشارة الوصلة، المتّصلون null، CCQ الوصلة', () {
      final m = DeviceRowMetrics.of(const DeviceDetail(
        glance:
            DeviceGlance(isAp: false, signal: -58, ccq: 80, peersKnown: false),
      ));
      expect(m.signal, -58);
      expect(m.connected, isNull);
      expect(m.ccq, 80);
    });

    test('بلا تفصيل ⇒ empty (كلّه null)', () {
      final m = DeviceRowMetrics.of(null);
      expect(m.hasAny, isFalse);
      expect(m.connected, isNull);
      expect(m.signal, isNull);
      expect(m.ccq, isNull);
    });

    test('سكتر بلا إشاراتٍ مقروءة ⇒ الإشارة null (لا متوسّط من فراغ)', () {
      final m = DeviceRowMetrics.of(_sector(peers: 2, ccq: 60));
      expect(m.signal, isNull);
      expect(m.connected, 2);
    });

    test('CCQ صفرٌ للوصلة ⇒ null (غير متوفّر عند بعض الطُرُز)', () {
      final m = DeviceRowMetrics.of(const DeviceDetail(
        glance: DeviceGlance(isAp: false, ccq: 0, peersKnown: false),
      ));
      expect(m.ccq, isNull);
    });
  });

  group('compareDevices — القياسات والمجهول للذيل', () {
    final a = _dev(1, 'A');
    final b = _dev(2, 'B');
    final c = _dev(3, 'C'); // مجهول — غائبٌ عن الخريطة
    final metrics = {
      1: const DeviceRowMetrics(connected: 5, signal: -55, ccq: 90),
      2: const DeviceRowMetrics(connected: 20, signal: -80, ccq: 60),
    };

    List<String> sorted(DeviceSortField f, SortDir d) {
      final l = [c, b, a];
      l.sort((x, y) => compareDevices(x, y, f, d, metrics: metrics));
      return l.map((e) => e.name).toList();
    }

    test('needsMetrics', () {
      expect(DeviceSortField.connected.needsMetrics, isTrue);
      expect(DeviceSortField.signal.needsMetrics, isTrue);
      expect(DeviceSortField.ccq.needsMetrics, isTrue);
      expect(DeviceSortField.ip.needsMetrics, isFalse);
      expect(DeviceSortField.name.needsMetrics, isFalse);
      expect(DeviceSortField.health.needsMetrics, isFalse);
    });

    test('المتّصلون تصاعديّاً: الأقلّ أوّلاً، المجهول آخراً', () {
      expect(sorted(DeviceSortField.connected, SortDir.asc), ['A', 'B', 'C']);
    });

    test('المتّصلون تنازليّاً: الأكثر أوّلاً، والمجهول يبقى آخراً (لا يُقلب)',
        () {
      expect(sorted(DeviceSortField.connected, SortDir.desc), ['B', 'A', 'C']);
    });

    test('الإشارة تصاعديّاً: الأضعف (الأكثر سالبيّة) أوّلاً، المجهول آخراً', () {
      expect(sorted(DeviceSortField.signal, SortDir.asc), ['B', 'A', 'C']);
    });

    test('الإشارة تنازليّاً: الأقوى أوّلاً، المجهول آخراً', () {
      expect(sorted(DeviceSortField.signal, SortDir.desc), ['A', 'B', 'C']);
    });

    test('CCQ تنازليّاً: الأعلى أوّلاً، المجهول آخراً', () {
      expect(sorted(DeviceSortField.ccq, SortDir.desc), ['A', 'B', 'C']);
    });

    test('تعادل ⇒ فاصلٌ بالاسم (ترتيبٌ مستقرّ لا يقفز)', () {
      final x = _dev(10, 'Zeta');
      final y = _dev(11, 'Alpha');
      const mm = {
        10: DeviceRowMetrics(connected: 7),
        11: DeviceRowMetrics(connected: 7),
      };
      final l = [x, y]
        ..sort((p, q) =>
            compareDevices(p, q, DeviceSortField.connected, SortDir.asc,
                metrics: mm));
      expect(l.map((d) => d.name), ['Alpha', 'Zeta']);
    });

    test('كلّها مجهولة ⇒ ترتيبٌ بالاسم (بلا رمي)', () {
      final l = [_dev(50, 'C'), _dev(51, 'A'), _dev(52, 'B')]
        ..sort((p, q) => compareDevices(
            p, q, DeviceSortField.ccq, SortDir.asc,
            metrics: const {}));
      expect(l.map((d) => d.name), ['A', 'B', 'C']);
    });
  });
}
