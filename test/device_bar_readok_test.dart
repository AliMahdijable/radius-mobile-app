import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_reach.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/device_check_text.dart';
import 'package:rad_mysvcs/services/device_read_health.dart';
import 'package:rad_mysvcs/theme/colors.dart';

/// ٢١ ديسمبر ٢٠٢٦ — المالك: «بموضوع البنج حليتها لكل الأجهزة، لأن هي دائما تصير كل الأجهزة» ثمّ «اي ابدي قيسها على كل الاجهزة».
///
/// القياس (من الخادم عبر نفق شركة ايرث لنك — كـ«وضع VPN» — قراءةٌ فقط): ٢٨٣ جهازاً لثلاثة وكلاء، الشريط «الجهاز يردّ على الاتصال
/// (ping) — تأكّد من الإعدادات» على ٥٠ منها؛ ٣٥ (٧٠٪) مايكروتك مسجّلة «API:8728» ومنفذا الـAPI (8728 و8729) مهلةٌ من خارج شبكة الوكيل
/// و22 و80 مفتوحان، وقراءة SSH بالاعتماد المحفوظ نجحت (RouterOS 6.45 و6.48 و7.2) — اللوحة تقرؤها حيّةً (طريقها الرابع) والسطر يقول
/// «تأكّد من الإعدادات» فوق بياناتها. الإصلاح: ① قراءةٌ حيّة ناجحة تُسقط سطر «الخدمة لا تردّ» ② عبر الممرّ مهلة المنفذ المسجّل تُسأل
/// بعدها طرق القراءة الأخرى كالرفض ③ أوّل نجاحٍ يُشعر الشاشة.
NetworkDevice _dev({String brand = 'mikrotik', String? protocol = 'api', int? apiPort = 8728}) => NetworkDevice.fromJson({
      'id': 7,
      'admin_id': '1',
      'name': 'سكتر 1',
      'type': 'sector',
      'brand': brand,
      'model': null,
      'ip': '10.9.8.7',
      'port': 80,
      'api_port': apiPort,
      'protocol': protocol,
      'has_credentials': 1,
      'last_status': 'unknown',
      'created_at': '2026-11-01T00:00:00Z',
    });

const Probe3 _up = (status: 'online', responseMs: 9, packetLoss: 0.0);
const Probe3 _down = (status: 'offline', responseMs: null, packetLoss: 100.0);

void main() {
  group('١ DeviceReadHealth — «الجهاز يُقرأ الآن»', () {
    late DateTime now;
    setUp(() {
      DeviceReadHealth.instance.debugReset();
      now = DateTime(2026, 12, 21, 9);
      DeviceReadHealth.clock = () => now;
    });
    tearDown(DeviceReadHealth.instance.debugReset);

    Future<int> notified(void Function() act) async {
      final before = DeviceReadHealth.instance.changes.value;
      act();
      await Future<void>.delayed(Duration.zero); // الإشعار بعد العمل الجاري (microtask)
      return DeviceReadHealth.instance.changes.value - before;
    }

    test('لا قراءة ⇒ لا؛ نجحت ⇒ نعم؛ فشلت بعدها ⇒ لا؛ قدُم النجاح (أكثر من دقيقتين) ⇒ لا', () {
      final h = DeviceReadHealth.instance;
      expect(h.okRecently(7), isFalse);
      h.ok(7);
      expect(h.okRecently(7), isTrue);
      h.failed(7, 'تعذّر الاتّصال');
      expect(h.okRecently(7), isFalse);
      h.ok(7);
      now = now.add(DeviceReadHealth.freshFor + const Duration(seconds: 1));
      expect(h.okRecently(7), isFalse);
      expect(h.okRecently(8), isFalse, reason: 'لكلّ جهازٍ حاله');
    });

    test('🚨 أوّل نجاح يُشعر (الشاشة تُسقط السطر فوراً)، والنبضات الناجحة التالية لا، والنجاح بعد فشلٍ أو بعد أن قدُم يُشعر', () async {
      final h = DeviceReadHealth.instance;
      expect(await notified(() => h.ok(7)), 1, reason: 'أوّل نجاح — كان بلا إشعار فبقي السطر حتى فحصٍ جديد');
      expect(await notified(() => h.ok(7)), 0);
      now = now.add(const Duration(seconds: 5));
      expect(await notified(() => h.ok(7)), 0, reason: 'نبضة اللوحة كلّ بضع ثوانٍ لا تعيد رسم الشاشة');
      expect(await notified(() => h.failed(7, 'x')), 1);
      expect(await notified(() => h.ok(7)), 1, reason: 'نجاحٌ بعد فشل كما كان');
      now = now.add(DeviceReadHealth.freshFor + const Duration(seconds: 1));
      expect(await notified(() => h.ok(7)), 1, reason: 'نجاحٌ بعد أن قدُم آخره');
    });
  });

  group('٢ DeviceCheckText.note — قراءةٌ ناجحة أقوى من منفذٍ مسجّلٍ لا يردّ', () {
    test('🚨 يردّ (ping) وخدمته المسجّلة لا تردّ واللوحة تقرؤه الآن ⇒ لا سطر', () {
      final c = DeviceReach.decide(icmp: _up, service: _down);
      expect(c.reachable, isTrue);
      expect(c.serviceOk, isFalse);
      expect(DeviceCheckText.note(_dev(), c), isNotNull, reason: 'بلا قراءةٍ ناجحة: السطر كما كان (إعداداتٌ تُراجَع)');
      expect(DeviceCheckText.note(_dev(), c, readOk: true), isNull);
    });

    test('ثبت الوصول بمنفذٍ شائع لا بـping (iOS) والخدمة لا تردّ واللوحة تقرؤه ⇒ لا سطر', () {
      final c = DeviceReach.decide(service: _down, hit: (port: 22, ms: 4, reply: PortReply.open));
      expect(DeviceCheckText.note(_dev(), c, readOk: true), isNull);
    });

    test('فشل القراءة يغلب: «نجحت» قديمة وفشلٌ أحدث ⇒ السطر يبقى (تأكّد من الإعدادات)', () {
      final c = DeviceReach.decide(icmp: _up, service: _down);
      final n = DeviceCheckText.note(_dev(), c, readError: 'اسم المستخدم أو كلمة المرور خاطئة', readOk: true)!;
      expect(n.tone, AppTone.warning);
      expect(n.detail, startsWith('تأكّد من إعدادات الجهاز'));
    });

    test('لا يردّ شيء ⇒ «لا يردّ» يبقى ولو نجحت قراءةٌ قبلها (الشريط المقصود وحده سطر الإعدادات)', () {
      final c = DeviceReach.decide(icmp: _down, service: _down);
      final n = DeviceCheckText.note(_dev(), c, readOk: true)!;
      expect(n.tone, AppTone.danger);
    });

    test('بياناتٌ ناقصة (أولت أجاب وقراءته انقطعت) كما كانت', () {
      final c = DeviceReach.decide(icmp: _up, service: _up);
      final n = DeviceCheckText.note(_dev(brand: 'vsol', protocol: 'snmp', apiPort: 161), c, readError: 'قراءةٌ ناقصة: x', readOk: true)!;
      expect(n.detail, DeviceCheckText.dataErrorHint);
    });
  });

  group('٤ الحرّاس النصّيّة', () {
    test('اللوحات الخمس: «ما زالت معروضة؟» بعد أوّل قراءة وقبل المؤقّت الدوريّ', () {
      for (final name in ['airfiber60', 'mikrotik', 'mimosa', 'ruijie', 'ubnt']) {
        final src = File('lib/screens/network_devices/widgets/${name}_live_panel.dart').readAsStringSync();
        final start = src.indexOf('Future<void> _startMonitoring() async {');
        expect(start, greaterThan(0), reason: name);
        final body = src.substring(start, src.indexOf('\n  }\n', start));
        final fetch = body.indexOf('await _fetch();');
        final guard = body.indexOf('if (!mounted) return;');
        final timer = body.indexOf('Timer.periodic(');
        expect([fetch > 0, guard > fetch, timer > guard], [true, true, true], reason: '$name: الحارس بين أوّل قراءة والمؤقّت');
      }
    });

    test('قائمة الهاتف: سطر الفحص عنصرٌ واحد ثابت — لا يُضاف ويُحذف قبل اللوحات', () {
      final src = File('lib/screens/network_devices/network_device_details_screen.dart').readAsStringSync();
      final phone = src.indexOf('_statsRow(),\n            _checkNoteSlot(),');
      expect(phone, greaterThan(0));
      expect('if (_checkNote() case final note?)'.allMatches(src).length, 1, reason: 'الحاسبة وحدها (داخل بطاقة الرأس)');
    });
  });

  group('٣ فحص خدمة مايكروتك — عبر ممرّ «وضع VPN» المهلة كالرفض', () {
    late ServerSocket ssh;
    late List<int> knocked;
    setUp(() async {
      NetworkDevicesApi.resetAltReachForTest();
      ssh = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      ssh.listen((s) => s.destroy());
      knocked = [];
      // الجهاز: 8728 و8729 مهلة (جدار)، 443 مرفوض، 22 مفتوح — كما قيس على ٢٧ مايكروتك لوكيلٍ واحد.
      NetworkDevicesApi.debugTcpConnect = (ip, port, timeout) {
        knocked.add(port);
        if (port == 22) return Socket.connect(InternetAddress.loopbackIPv4, ssh.port);
        if (port == 443) return Future<Socket>.error(const SocketException('Connection refused', osError: OSError('Connection refused', 111)));
        return Future<Socket>.error(const SocketException('Connection timed out'));
      };
    });
    tearDown(() async {
      NetworkDevicesApi.debugTcpConnect = null;
      NetworkDevicesApi.resetAltReachForTest();
      await ssh.close();
    });

    test('🚨 عبر الممرّ: 8728 مهلة و22 مفتوح ⇒ الخدمة تردّ، وطرق 22 مرّةً كلّ ٥ دقائق لا مع كلّ فحص', () async {
      var r = await NetworkDevicesApi.mikrotikProbe('10.9.8.7', 8728, const [443, 22], piped: true);
      expect([r.status, r.packetLoss], ['online', 0.0]);
      expect(knocked.where((p) => p == 22).length, 1);
      for (var i = 0; i < 3; i++) {
        r = await NetworkDevicesApi.mikrotikProbe('10.9.8.7', 8728, const [443, 22], piped: true);
        expect(r.status, 'online');
      }
      expect(knocked.where((p) => p == 22).length, 1, reason: 'قواعد «حماية التخمين» تحظر عنوان المدير — الحكم محفوظ');
    });

    test('خارج الممرّ: المهلة = مفصول بلا بدائل كما كانت (وسيط الموبايل قد يختلق اتّصالاً على 22)', () async {
      final r = await NetworkDevicesApi.mikrotikProbe('10.9.8.7', 8728, const [443, 22], piped: false);
      expect(r.status, 'offline');
      expect(knocked, [8728], reason: 'لا طرق للبدائل');
    });

    test('عبر الممرّ وكلّ طرقه صامتة (مطفأٌ فعلاً) ⇒ مفصول، والحكم محفوظ فلا تُطرق البدائل ثانيةً', () async {
      NetworkDevicesApi.debugTcpConnect = (ip, port, timeout) {
        knocked.add(port);
        return Future<Socket>.error(const SocketException('Connection timed out'));
      };
      var r = await NetworkDevicesApi.mikrotikProbe('10.9.8.7', 8728, const [443, 22], piped: true);
      expect(r.status, 'offline');
      r = await NetworkDevicesApi.mikrotikProbe('10.9.8.7', 8728, const [443, 22], piped: true);
      expect(r.status, 'offline');
      expect(knocked.where((p) => p == 22).length, 1);
    });

    test('المنفذ المسجّل يردّ ⇒ حيّ بلا طرق البدائل (كما كان)', () async {
      final r = await NetworkDevicesApi.mikrotikProbe('10.9.8.7', 22, const [443, 8728], piped: true);
      expect(r.status, 'online');
      expect(knocked, [22]);
    });
  });
}
