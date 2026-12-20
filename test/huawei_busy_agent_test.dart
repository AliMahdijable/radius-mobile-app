import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/olt_profile.dart';
import 'package:rad_mysvcs/api/snmp_client.dart';
import 'package:rad_mysvcs/api/vsol_olt_api.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/core/i18n/tl_en.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/device_check_text.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/vsol_live_panel.dart';
import 'package:rad_mysvcs/services/device_stats_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_snmp_agent.dart';
import 'support/snmp_wire.dart';

/// وكيل SNMP على UDP المحلّيّ كجهازٍ حقيقيّ: يجيب بعد [delay]، ويعدّ ما وصله ولم يُجب عنه بعد (طابوره)، ويُسقط ما يُطلب إسقاطه
/// (الطلب رقم n بترتيب الوصول — بمهلةٍ دون ثانيتين لا إعادة إرسال، فالمُسقَط مهلةٌ كاملة كجهازٍ تعثّر).
class _Agent {
  _Agent(this.data, {this.delay = const Duration(milliseconds: 60)});
  final FakeSnmpAgent data;
  final Duration delay;
  late RawDatagramSocket _sock;
  int inFlight = 0, maxInFlight = 0, received = 0;
  final Set<int> drop = {};
  final List<String> order = [];

  int get port => _sock.port;

  Future<void> start() async {
    _sock = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    _sock.listen((e) async {
      if (e != RawSocketEvent.read) return;
      final dg = _sock.receive();
      if (dg == null) return;
      final n = ++received;
      if (drop.contains(n)) return;
      final q = SnmpWireRequest.parse(dg.data);
      order.add(q.oids.first);
      inFlight++;
      if (inFlight > maxInFlight) maxInFlight = inFlight;
      await Future<void>.delayed(delay);
      final vbs = q.bulk ? await data.getBulkColumns(q.oids, maxRepetitions: q.maxRepetitions) : data.getSync(q.oids);
      inFlight--;
      _sock.send(q.reply(vbs), dg.address, dg.port);
    });
  }

  void reset() {
    inFlight = 0;
    maxInFlight = 0;
    received = 0;
    drop.clear();
    order.clear();
  }

  void close() => _sock.close();
}

const _run = '1.3.6.1.4.1.2011.6.128.1.1.2.46.1.15';
const _pon = 4194304000; // GPON 0/0/0

/// عمود حالة ONT من [n] صفّاً + حارسٌ بعده (فينتهي المسح عند حدّ عموده كجهازٍ حقيقيّ).
Map<String, Varbind> _column(int n) => {
      for (var i = 0; i < n; i++) '$_run.$_pon.$i': snmpInt('', i.isEven ? 1 : 2),
      '1.3.6.1.4.1.2011.6.128.1.1.2.46.1.16.$_pon.0': snmpInt('', 0),
      '1.3.6.1.9.9.9.0': snmpInt('', 0),
    };

void main() {
  tearDown(SnmpV2c.debugResetSerial);

  group('أولت هواوي المشغول (٢٠ ديسمبر: «قراءةٌ ناقصة: لم يُجب الأولت بحالة الـONT»)', () {
    test('عنوانٌ «بالدور»: طلبٌ واحد في الطريق من كلّ القرّاء، بترتيب طلبها — وبلاه يتزاحمون كما كانوا', () async {
      final agent = _Agent(FakeSnmpAgent({'1.3.6.1.2.1.1.3.0': snmpTicks('', 7)}));
      await agent.start();
      addTearDown(agent.close);
      SnmpV2c reader() => SnmpV2c(host: '127.0.0.1', port: agent.port, timeout: const Duration(seconds: 2));
      final panel = reader(), optics = reader();
      Future<void> burst() => Future.wait([
            for (var i = 0; i < 4; i++) ...[panel.get(['1.3.6.1.2.1.1.3.0']), optics.get(['1.3.6.1.2.1.1.3.0'])],
          ]);

      await burst();
      expect(agent.maxInFlight, greaterThan(1), reason: 'بلا «بالدور» يسأل القارئان معاً — طابورٌ عند الوكيل');

      agent.reset();
      SnmpV2c.markSerial('127.0.0.1', agent.port);
      expect(SnmpV2c.isSerial('127.0.0.1', agent.port), isTrue);
      final sw = Stopwatch()..start();
      final got = await Future.wait([
        for (var i = 0; i < 8; i++) (i.isEven ? panel : optics).get(['1.3.6.1.2.1.1.3.0']),
      ]);
      expect(agent.maxInFlight, 1, reason: 'طلبٌ واحد في الطريق');
      expect(agent.received, 8);
      expect(got.every((v) => v.single.asInt == 7), isTrue, reason: 'كلّها أُجيبت');
      expect(sw.elapsed, greaterThanOrEqualTo(const Duration(milliseconds: 8 * 60)), reason: 'واحداً بعد واحد');

      // الترتيب = ترتيب الطلب (لا يجوع قارئٌ خلف آخر).
      agent.reset();
      await Future.wait([for (var i = 0; i < 5; i++) panel.get(['1.3.6.1.2.1.1.$i.0'])]);
      expect(agent.order, [for (var i = 0; i < 5; i++) '1.3.6.1.2.1.1.$i.0']);
    });

    test('«بالدور» لعنوانه وحده: جهازٌ آخر (منفذٌ آخر) يُسأل كما كان', () async {
      final a = _Agent(FakeSnmpAgent({'1.3.6.1.2.1.1.3.0': snmpTicks('', 1)}));
      final b = _Agent(FakeSnmpAgent({'1.3.6.1.2.1.1.3.0': snmpTicks('', 2)}));
      await a.start();
      await b.start();
      addTearDown(a.close);
      addTearDown(b.close);
      SnmpV2c.markSerial('127.0.0.1', a.port);
      final s = SnmpV2c(host: '127.0.0.1', port: b.port, timeout: const Duration(seconds: 2));
      await Future.wait([for (var i = 0; i < 6; i++) s.get(['1.3.6.1.2.1.1.3.0'])]);
      expect(b.maxInFlight, greaterThan(1));
      expect(SnmpV2c.isSerial('127.0.0.1', b.port), isFalse);
    });

    test('طلبٌ لم يُجب لا يحبس الدور: ينتهي بمهلته ثمّ يمضي الذي بعده', () async {
      final agent = _Agent(FakeSnmpAgent({'1.3.6.1.2.1.1.3.0': snmpTicks('', 9)}));
      await agent.start();
      addTearDown(agent.close);
      SnmpV2c.markSerial('127.0.0.1', agent.port);
      agent.drop.add(1);
      final s = SnmpV2c(host: '127.0.0.1', port: agent.port, timeout: const Duration(milliseconds: 300));
      final lost = s.get(['1.3.6.1.2.1.1.3.0']);
      final next = s.get(['1.3.6.1.2.1.1.3.0']);
      await expectLater(lost, throwsA(isA<SnmpTimeoutException>()));
      expect((await next).single.asInt, 9);
      expect(agent.maxInFlight, 1);
    });

    test('مسحٌ يعيد الدفعة الضائعة من حيث وقف — و«walk» العاديّ كما كان يسقط', () async {
      final agent = _Agent(FakeSnmpAgent(_column(100)), delay: Duration.zero);
      await agent.start();
      addTearDown(agent.close);
      final s = SnmpV2c(host: '127.0.0.1', port: agent.port, timeout: const Duration(milliseconds: 300));
      final whole = await s.walk(_run, chunkSize: 40, maxIterations: 50);
      expect(whole.length, 100);

      agent.reset();
      agent.drop.add(2); // الدفعة الثانية من ثلاث
      await expectLater(s.walk(_run, chunkSize: 40, maxIterations: 50), throwsA(isA<SnmpTimeoutException>()),
          reason: '«walk» بلا إعادة — كما كان');

      agent.reset();
      agent.drop.add(2);
      final again = await s.walkRetrying(_run, chunkSize: 40, maxIterations: 50, pause: const Duration(milliseconds: 20));
      expect([for (final v in again) v.oid], [for (final v in whole) v.oid], reason: 'الصفوف كلّها بترتيبها — لا ناقص ولا مكرّر');
      expect(agent.received, 4, reason: 'ثلاث دفعات + إعادةٌ واحدة للضائعة (لا من البداية)');

      agent.reset();
      agent.drop.addAll({2, 3, 4});
      await expectLater(
          s.walkRetrying(_run, chunkSize: 40, maxIterations: 50, retries: 2, pause: const Duration(milliseconds: 20)),
          throwsA(isA<SnmpTimeoutException>()),
          reason: 'لم تُجب بعد إعادتين ⇒ يرمي كما كان');
      expect(agent.received, 4);
    });

    test('القراءة تعرف هواوي بهويّته الحيّة فتجعل عنوانه «بالدور» — وVSOL يبقى كما كان', () async {
      Future<_Agent> olt(String objectId, String descr) async {
        final a = _Agent(
            FakeSnmpAgent({
              '1.3.6.1.2.1.1.1.0': snmpText('', descr),
              '1.3.6.1.2.1.1.2.0': snmpBytes('', const []),
              '1.3.6.1.2.1.1.5.0': snmpText('', 'olt'),
              '1.3.6.1.9.9.9.0': snmpInt('', 0),
            }),
            delay: Duration.zero);
        await a.start();
        addTearDown(a.close);
        a.data.put('1.3.6.1.2.1.1.2.0', _oidVarbind(objectId));
        return a;
      }

      final hw = await olt('1.3.6.1.4.1.2011.2.248', 'Huawei Integrated Access Software');
      try {
        await VsolOltApi.fetchStats(host: '127.0.0.1', port: hw.port, community: 'public', timeout: const Duration(milliseconds: 300));
      } on VsolException catch (_) {/* جداول فارغة — المهمّ العنوان */}
      expect(SnmpV2c.isSerial('127.0.0.1', hw.port), isTrue);

      final vsol = await olt('1.3.6.1.4.1.37950.1.1.5.10.1', 'V1600D');
      try {
        await VsolOltApi.fetchStats(host: '127.0.0.1', port: vsol.port, community: 'public', timeout: const Duration(milliseconds: 300));
      } catch (_) {}
      expect(SnmpV2c.isSerial('127.0.0.1', vsol.port), isFalse);
    });

    test('فاصل الضوء: دقيقة، وعلى هواوي ضعفا قراءةٍ طالت', () {
      const m = Duration(seconds: 60);
      expect(VsolLivePanel.readingsGap(huawei: true, lastCost: const Duration(seconds: 125), every: m),
          const Duration(seconds: 250));
      expect(VsolLivePanel.readingsGap(huawei: true, lastCost: const Duration(seconds: 20), every: m), m);
      expect(VsolLivePanel.readingsGap(huawei: true, lastCost: null, every: m), m);
      expect(VsolLivePanel.readingsGap(huawei: false, lastCost: const Duration(seconds: 125), every: m), m,
          reason: 'غير هواوي كما كان');
    });
  });

  test('سطر «فحص البنك» بلغة التطبيق الآن — لا بلغة أوّل عرضٍ في التشغيلة', () {
    addTearDown(() => AppLang.code = 'ar');
    const data = 'إعدادات الاتصال سليمة — بياناته لم تُقرأ كاملة';
    const net = 'تأكّد من العنوان والشبكة';
    AppLang.code = 'ar';
    expect(DeviceCheckText.dataErrorHint, data);
    expect(DeviceCheckText.unreachableHint, net);
    AppLang.code = 'en';
    expect(DeviceCheckText.dataErrorHint, kTlEn[data]);
    expect(DeviceCheckText.unreachableHint, kTlEn[net]);
    AppLang.code = 'ar';
    expect(DeviceCheckText.dataErrorHint, data, reason: 'عاد عربيّاً — لا «Connection settings are fine» وسط سطرٍ عربيّ');
    expect(DeviceCheckText.unreachableHint, net);
  });

  group('لوحة الأولت: أيّ طبقةٍ تُقرأ كلّ نبضة', () {
    Future<List<String>> run(WidgetTester tester, VsolOltStats stats, int id) async {
      // مخزن الأسماء بلا قناة المنصّة (وإلّا تنتظر أوّل جلبةٍ للأبد فلا تنبض اللوحة).
      SharedPreferences.setMockInitialValues({});
      final layers = <String>[];
      VsolLivePanel.debugOnFetch = layers.add;
      addTearDown(() => VsolLivePanel.debugOnFetch = null);
      final old = List<Interceptor>.of(ApiClient.dio.interceptors);
      ApiClient.dio.interceptors.clear();
      ApiClient.dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
        if (o.path.contains('/credentials')) {
          h.resolve(Response(requestOptions: o, statusCode: 200, data: <String, dynamic>{
            'success': true,
            'credentials': <String, dynamic>{'community': 'fixture'},
          }));
        } else {
          h.reject(DioException(requestOptions: o, error: 'offline fixture'));
        }
      }));
      addTearDown(() {
        ApiClient.dio.interceptors.clear(keepImplyContentTypeInterceptor: false);
        ApiClient.dio.interceptors.addAll(old);
      });
      DeviceStatsCache.instance.putRaw(id, stats);
      VsolOltApi.debugFetch = () async => stats;
      addTearDown(() => VsolOltApi.debugFetch = null);
      VsolLivePanel.debugResetCli();
      await tester.pumpWidget(MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SingleChildScrollView(
              child: VsolLivePanel(
                device: NetworkDevice(
                  id: id,
                  adminId: 'fixture',
                  name: 'OLT',
                  type: 'other',
                  brand: stats.profile.readsHuaweiTables ? 'huawei' : 'vsol',
                  ip: '10.255.255.1',
                  port: 161,
                  apiPort: 161,
                  protocol: 'snmp',
                  lastStatus: 'online',
                  createdAt: DateTime.utc(2026),
                ),
              ),
            ),
          ),
        ),
      ));
      for (var i = 0; i < 14; i++) {
        await tester.pump(const Duration(seconds: 4));
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
      return layers;
    }

    VsolOltStats stats(OltProfile profile) => VsolOltStats(
          profile: profile,
          ponPorts: const [
            VsolPonPort(
                index: _pon, slot: 0, port: 0, up: true, rxBytes: 1, txBytes: 1, onuTotal: 1, onuOnline: 1,
                technology: VsolPonTechnology.gpon),
          ],
          onus: const [
            VsolOnu(
                ifIndex: _pon * 256 + 1,
                slot: 0,
                ponPort: 0,
                onuId: 1,
                online: true,
                technology: VsolPonTechnology.gpon,
                name: 'مشترك',
                serial: '485754430A1B2C3D'),
          ],
        );

    testWidgets('هواوي: مسحةٌ كاملةٌ واحدة ثمّ نبضاتٌ خفيفة — لا «مسحة تفاصيل» تعيدها بعد أربع نبضات', (tester) async {
      final huawei = OltProfile.resolve(OltProfile.fromRecord(brand: 'huawei', model: 'MA5608T'),
          sysObjectId: '1.3.6.1.4.1.2011.2.248', sysDescr: 'Huawei Integrated Access Software');
      expect(huawei.readsHuaweiTables, isTrue);
      final layers = await run(tester, stats(huawei), 990001);
      expect(layers.length, greaterThan(8), reason: 'اللوحة نبضت');
      expect(layers.first, 'full');
      expect(layers.where((l) => l == 'full').length, 1, reason: 'أوّل مسحةٍ كاملةٌ أصلاً — ~٦٥ث لا تُعاد بعد نبضات');
    });

    testWidgets('VSOL كما كان: مسحة البنية ثمّ مسحة التفاصيل بعد أربع نبضات', (tester) async {
      final layers = await run(tester, stats(OltProfile.vsolDefault), 990002);
      final fulls = [for (var i = 0; i < layers.length; i++) if (layers[i] == 'full') i];
      expect(fulls.length, 2, reason: 'البنية أوّلاً (بلا عناوين) ثمّ العناوين — لم يتغيّر');
      expect(fulls.first, 0);
    });
  });
}

/// sysObjectID كقيمة OID (‏0x06) كما يردّ الجهاز.
Varbind _oidVarbind(String oid) {
  final parts = oid.split('.').map(int.parse).toList();
  final out = <int>[parts[0] * 40 + parts[1]];
  for (final p in parts.skip(2)) {
    final chunk = <int>[p & 0x7f];
    var v = p >> 7;
    while (v > 0) {
      chunk.insert(0, (v & 0x7f) | 0x80);
      v >>= 7;
    }
    out.addAll(chunk);
  }
  return Varbind(oid: '', rawTag: 0x06, rawBytes: Uint8List.fromList(out));
}
