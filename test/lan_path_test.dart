import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_reach.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/core/net/device_net.dart';
import 'package:rad_mysvcs/core/net/lan_path.dart';
import 'package:rad_mysvcs/core/net/tcp_reachability.dart';

/// «البنك الوهمي» على بيانات الجوّال (١٦ ديسمبر ٢٠٢٦ — المالك: «هذا الوكيل خبلني يكلي مكنك 4g وبدون اي اتّصال عكسي يظهر ايبي بي
/// بنك»): آيفونٌ على 4G عرض أجهزة شبكة الوكيل الخاصّة (10.10.14.x) «متّصلة · 14–27ms» — شبكة المشغّل تردّ عن العناوين الخاصّة.
/// على بيانات الجوّال وحدها لا طريق إليها بلا «وضع VPN»، فلا يُسأل عنها أصلاً.
void main() {
  setUp(() {
    LanPath.resetForTest();
    DeviceReach.resetForTest();
    DeviceNet.vpnOn = () => false;
  });
  tearDown(() {
    LanPath.resetForTest();
    DeviceReach.resetForTest();
  });

  void cellular() {
    LanPath.debugMobile = true;
    LanPath.debugIos = true;
    LanPath.debugInterfaces = () async => ['pdp_ip0'];
  }

  group('الحكم من أسماء الواجهات', () {
    test('آيفون على 4G وحده (pdp_ip) ⇒ بيانات جوّال وحدها', () {
      expect(LanPath.cellularOnlyFrom(['pdp_ip0'], ios: true), isTrue);
      expect(LanPath.cellularOnlyFrom(['pdp_ip0', 'pdp_ip1'], ios: true), isTrue);
    });
    test('آيفون على واي فاي أو بـVPN على الهاتف ⇒ يصل', () {
      expect(LanPath.cellularOnlyFrom(['en0', 'pdp_ip0'], ios: true), isFalse);
      expect(LanPath.cellularOnlyFrom(['pdp_ip0', 'utun4'], ios: true), isFalse);
      expect(LanPath.cellularOnlyFrom(['pdp_ip0', 'ipsec0'], ios: true), isFalse);
    });
    test('نقطة الاتّصال الشخصيّة على الآيفون (bridge100) ليست طريقاً لشبكة الوكيل', () {
      expect(LanPath.cellularOnlyFrom(['pdp_ip0', 'bridge100'], ios: true), isTrue);
    });
    test('أندرويد: واجهات الجوّال بأسمائها الشائعة ⇒ بيانات جوّال وحدها', () {
      for (final n in ['rmnet_data0', 'rmnet0', 'r_rmnet_data0', 'rev_rmnet0', 'v4-rmnet_data2', 'ccmni0', 'seth_lte0', 'sipa_eth0', 'wwan0', 'clat4']) {
        expect(LanPath.cellularOnlyFrom([n], ios: false), isTrue, reason: n);
      }
    });
    test('أندرويد على واي فاي أو إيثرنت أو VPN ⇒ يصل', () {
      expect(LanPath.cellularOnlyFrom(['wlan0', 'rmnet_data1'], ios: false), isFalse);
      expect(LanPath.cellularOnlyFrom(['tun0', 'rmnet0'], ios: false), isFalse);
      expect(LanPath.cellularOnlyFrom(['eth0'], ios: false), isFalse);
    });
    test('الشكّ يُبقي السلوك كما كان: لا واجهات، أو اسمٌ غير معروف ⇒ يصل', () {
      expect(LanPath.cellularOnlyFrom(const [], ios: true), isFalse);
      expect(LanPath.cellularOnlyFrom(['xyz0', 'pdp_ip0'], ios: true), isFalse);
      // bridge على أندرويد اسمٌ غير معروف ⇒ يصل
      expect(LanPath.cellularOnlyFrom(['bridge0', 'rmnet0'], ios: false), isFalse);
    });
  });

  group('الحكم الحيّ (محفوظٌ قصيراً)', () {
    test('الحاسوب لا يُسأل أبداً', () async {
      LanPath.debugMobile = false;
      var asked = 0;
      LanPath.debugInterfaces = () async {
        asked++;
        return ['pdp_ip0'];
      };
      expect(await LanPath.cellularOnly(), isFalse);
      expect(asked, 0);
    });
    test('يُحفظ ttl ثمّ يُعاد — الهاتف ينتقل بين الواي فاي و4G', () async {
      var t = DateTime(2026, 12, 16, 10);
      LanPath.now = () => t;
      LanPath.debugMobile = true;
      LanPath.debugIos = true;
      var names = ['pdp_ip0'];
      var asked = 0;
      LanPath.debugInterfaces = () async {
        asked++;
        return names;
      };
      expect(await LanPath.cellularOnly(), isTrue);
      names = ['en0', 'pdp_ip0'];
      expect(await LanPath.cellularOnly(), isTrue, reason: 'داخل النافذة: الحكم المحفوظ');
      expect(asked, 1);
      t = t.add(LanPath.ttl + const Duration(seconds: 1));
      expect(await LanPath.cellularOnly(), isFalse, reason: 'رجع للواي فاي');
      expect(asked, 2);
    });
    test('تعذّر قراءة الواجهات ⇒ يصل (كما كان)', () async {
      LanPath.debugMobile = true;
      LanPath.debugInterfaces = () async => throw const SocketException('boom');
      expect(await LanPath.cellularOnly(), isFalse);
    });
  });

  group('البلاغ — 4G بلا VPN: لا ردّ يُصدَّق من عنوانٍ خاصّ', () {
    test('اتّصالٌ بعنوانٍ خاصّ ⇒ «لا طريق» فوراً، لا رفض (لا يُعدّ ردّاً)', () async {
      cellular();
      final sw = Stopwatch()..start();
      Object? err;
      try {
        await DeviceNet.connect('10.10.14.14', 8728, timeout: const Duration(seconds: 3));
      } catch (e) {
        err = e;
      }
      expect(err, isA<SocketException>());
      expect(DeviceReach.isRefused(err!), isFalse);
      expect(sw.elapsedMilliseconds, lessThan(500));
    });

    test('فحص المنافذ (جولة القائمة على الآيفون) ⇒ لا ردّ', () async {
      cellular();
      final hit = await DeviceReach.sweep('10.10.14.19', const [8728, 8291, 80, 443]);
      expect(hit, isNull);
    });

    test('ping (أندرويد/الماك) لعنوانٍ خاصّ ⇒ مفصول بلا إرسال', () async {
      cellular();
      final sw = Stopwatch()..start();
      final r = await NetworkDevicesApi.icmpProbe('10.15.108.4', 1);
      expect(r.status, 'offline');
      expect(r.responseMs, isNull);
      expect(sw.elapsedMilliseconds, lessThan(500), reason: 'لا ping يُنتظر');
    });

    test('جهاز المشترك (فحص من موبايلي) ⇒ لا يستجيب، بلا انتظار المهلة', () async {
      cellular();
      final sw = Stopwatch()..start();
      expect(await TcpReachability.isReachable('10.20.30.40'), isFalse);
      expect(await DeviceNet.cpeConnect('192.168.1.1', 80).then((_) => true, onError: (Object _) => false), isFalse);
      expect(sw.elapsedMilliseconds, lessThan(500));
    });

    test('العنوان العامّ لا يُمسّ على 4G (راوترٌ ظاهر على الإنترنت)', () async {
      cellular();
      expect(await DeviceNet.noLanRoute('8.8.8.8'), isFalse);
      expect(await DeviceNet.noLanRoute('127.0.0.1'), isFalse);
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((s) => s.destroy());
      final s = await DeviceNet.connect('127.0.0.1', server.port, timeout: const Duration(seconds: 2));
      s.destroy();
    });

    test('على الواي فاي أو بـVPN على الهاتف: العنوان الخاصّ يُسأل كما كان', () async {
      LanPath.debugMobile = true;
      LanPath.debugIos = true;
      LanPath.debugInterfaces = () async => ['en0', 'pdp_ip0'];
      expect(await DeviceNet.noLanRoute('10.10.14.14'), isFalse);
      LanPath.resetForTest();
      LanPath.debugMobile = true;
      LanPath.debugIos = true;
      LanPath.debugInterfaces = () async => ['pdp_ip0', 'utun4'];
      expect(await DeviceNet.noLanRoute('10.10.14.14'), isFalse);
    });

    test('«وضع VPN» (ممرّ الخادم): العنوان الخاصّ يمرّ عبر الممرّ ولا يُحجب', () async {
      cellular();
      DeviceNet.vpnOn = () => true;
      expect(DeviceNet.viaPipe('10.10.14.14'), isTrue, reason: 'connect يأخذ فرع الممرّ قبل أيّ حكم');
      // الحكم نفسه صحيح (4G)، لكنّ connect/ping لا يسألانه بالوضع — فرع الممرّ يسبقه.
      expect(await DeviceNet.noLanRoute('10.10.14.14'), isTrue);
    });
  });
}
