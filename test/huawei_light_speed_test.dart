import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/bdcom_epon.dart';
import 'package:rad_mysvcs/api/huawei_cli_reads.dart';
import 'package:rad_mysvcs/api/olt_profile.dart';
import 'package:rad_mysvcs/api/snmp_client.dart';
import 'package:rad_mysvcs/api/vsol_olt_api.dart';
import 'package:rad_mysvcs/core/platform/desktop_layout.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/huawei_fiber_sheet.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/vsol_live_panel.dart';
import 'package:rad_mysvcs/screens/reports/v2/report_kit.dart' show RpSortChips;
import 'package:rad_mysvcs/services/device_stats_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_snmp_agent.dart';
import 'support/snmp_wire.dart';

/// بدالة هواوي الكبيرة (٢١ ديسمبر — المالك: «حقل الضوء بالمتصل انحذف … زر ترتيب تصاعدي تنازلي وترفك مجاي يظهر … سوي
/// اوبتمايزيشن لعرض البيانات بسرعه»). الأسماء والأرقام اصطناعيّة.

/// وكيل SNMP على UDP المحلّيّ كجهازٍ حقيقيّ: يجيب بعد [delay] ويسجّل أوّل OID لكلّ طلبٍ بترتيب الوصول.
class _Agent {
  _Agent(this.data, {this.delay = const Duration(milliseconds: 20)});
  final FakeSnmpAgent data;
  final Duration delay;
  late RawDatagramSocket _sock;
  int inFlight = 0, maxInFlight = 0;
  final List<String> order = [];

  int get port => _sock.port;

  Future<void> start() async {
    _sock = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    _sock.listen((e) async {
      if (e != RawSocketEvent.read) return;
      final dg = _sock.receive();
      if (dg == null) return;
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

  void close() => _sock.close();
}

const _run = '1.3.6.1.4.1.2011.6.128.1.1.2.46.1.15';
const _upTime = '1.3.6.1.2.1.1.3.0';
const _descr = '1.3.6.1.2.1.1.1.0';
const _pon = 4194304000; // GPON 0/0/0

Map<String, Varbind> _column(int n) => {
      for (var i = 0; i < n; i++) '$_run.$_pon.$i': snmpInt('', 1),
      '1.3.6.1.4.1.2011.6.128.1.1.2.46.1.16.$_pon.0': snmpInt('', 0),
      '1.3.6.1.9.9.9.0': snmpInt('', 0),
      _upTime: snmpTicks('', 5),
      _descr: snmpTicks('', 6),
    };

final _huawei = OltProfile.resolve(OltProfile.fromRecord(brand: 'huawei', model: 'MA5608T'),
    sysObjectId: '1.3.6.1.4.1.2011.2.248', sysDescr: 'Huawei Integrated Access Software');

int _idx(int n) => _pon * 256 + n;

/// [n] وحدةً متّصلة على GPON 0/0/0 بأسماء «مشترك 01…» — بلا ضوء ([withLight] يضعه: ‎-15 ناقص الرقم).
VsolOltStats _stats(int n, {bool withLight = false}) => VsolOltStats(
      profile: _huawei,
      ponPorts: [
        VsolPonPort(
            index: _pon,
            slot: 0,
            port: 0,
            up: true,
            rxBytes: 1,
            txBytes: 1,
            onuTotal: n,
            onuOnline: n,
            technology: VsolPonTechnology.gpon),
      ],
      onus: [
        for (var i = 1; i <= n; i++)
          VsolOnu(
            ifIndex: _idx(i),
            slot: 0,
            ponPort: 0,
            onuId: i,
            online: true,
            technology: VsolPonTechnology.gpon,
            name: 'مشترك ${i.toString().padLeft(2, '0')}',
            serial: '48575443${i.toRadixString(16).padLeft(8, '0').toUpperCase()}',
            reading: withLight ? BdcomOnuReading(rxDbm: _rx(i)) : null,
          ),
      ],
    );

/// ضوء الوحدة [i] في البيانات الوهميّة: متفاوتٌ لا متصاعد (فالترتيب به غير ترتيب الأرقام).
double _rx(int i) => -14.0 - ((i * 7) % 13);

Future<void> _pumpPanel(WidgetTester tester, int id, VsolOltStats stats, {bool desk = false}) async {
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
  if (desk) {
    tester.view.physicalSize = const Size(1260, 1600);
    tester.view.devicePixelRatio = 1;
  } else {
    tester.view.physicalSize = const Size(390 * 3, 1400 * 3);
    tester.view.devicePixelRatio = 3;
  }
  addTearDown(tester.view.reset);
  final panel = VsolLivePanel(
    device: NetworkDevice(
      id: id,
      adminId: 'fixture',
      name: 'OLT',
      type: 'other',
      brand: 'huawei',
      ip: '10.255.255.1',
      port: 161,
      apiPort: 161,
      protocol: 'snmp',
      lastStatus: 'online',
      createdAt: DateTime.utc(2026),
    ),
  );
  await tester.pumpWidget(MaterialApp(
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: desk
          ? DesktopScope(child: Scaffold(body: SingleChildScrollView(child: panel)))
          : Scaffold(body: SingleChildScrollView(child: panel)),
    ),
  ));
}

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 10));
}

/// صفّ الوحدة [i] في قائمة الهاتف.
Finder _row(int i) => find.byKey(ValueKey('GPON0/0:$i'));

Finder _inRow(int i, String text) => find.descendant(of: _row(i), matching: find.textContaining(text));

void main() {
  tearDown(() {
    SnmpV2c.debugResetSerial();
    VsolLivePanel.debugReadings = null;
    VsolLivePanel.debugIdentities = null;
    VsolLivePanel.debugChassis = null;
    VsolLivePanel.debugTimeShift = Duration.zero;
  });

  group('طابور البدالة بالأولويّة: نبضة اللوحة أوّلاً، والضوء في الفراغ', () {
    Future<_Agent> agent() async {
      final a = _Agent(FakeSnmpAgent(_column(200)));
      await a.start();
      addTearDown(a.close);
      SnmpV2c.markSerial('127.0.0.1', a.port);
      return a;
    }

    SnmpV2c client(_Agent a, {bool background = false}) =>
        SnmpV2c(host: '127.0.0.1', port: a.port, timeout: const Duration(seconds: 2), background: background);

    /// قارئ ضوءٍ يسأل [n] مرّةً بالتتابع، ومسحُ لوحةٍ يبدأ وهو في الطريق ⇒ ترتيب الطلبات عند الجهاز («W» مسح، «L» ضوء).
    Future<String> race(_Agent a, {required bool lightInBackground}) async {
      final light = client(a, background: lightInBackground);
      final panel = client(a);
      var lightDone = 0;
      final loop = () async {
        for (var i = 0; i < 12; i++) {
          await light.get([_upTime]);
          lightDone++;
        }
      }();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final rows = await panel.walk(_run, chunkSize: 20, maxIterations: 50);
      await loop;
      expect(rows.length, 200, reason: 'المسح كامل');
      expect(lightDone, 12, reason: 'والضوء يكمل بعده — لا يُحبس');
      expect(a.maxInFlight, 1, reason: 'طلبٌ واحد في الطريق دائماً');
      return [for (final o in a.order) o.startsWith(_run) ? 'W' : 'L'].join();
    }

    test('الضوء في الخلفيّة: دفعات المسح متتالية بلا ضوءٍ بينها', () async {
      final seq = await race(await agent(), lightInBackground: true);
      expect(RegExp(r'^L*W+L*$').hasMatch(seq), isTrue, reason: seq);
    });

    test('شاهد: لو كان الضوء أماميّاً (كما كان) لتناوب مع المسح طلباً بطلب', () async {
      final seq = await race(await agent(), lightInBackground: false);
      expect(RegExp(r'^L*W+L*$').hasMatch(seq), isFalse, reason: seq);
      expect(seq, contains('WL'));
    });

    test('بالترتيب داخل كلّ طابور: الأماميّة كلّها بترتيب طلبها ثمّ الخلفيّة بترتيب طلبها', () async {
      final a = await agent();
      final fg = client(a), bg = client(a, background: true);
      await Future.wait([
        fg.get(['1.3.6.1.2.1.1.3.0']),
        bg.get(['1.3.6.1.2.1.1.1.0']),
        bg.get(['1.3.6.1.2.1.1.2.0']),
        fg.get(['1.3.6.1.2.1.1.4.0']),
        fg.get(['1.3.6.1.2.1.1.5.0']),
        bg.get(['1.3.6.1.2.1.1.6.0']),
      ]);
      expect(a.order, [
        '1.3.6.1.2.1.1.3.0', // الأوّل وجد الطريق فارغاً
        '1.3.6.1.2.1.1.4.0',
        '1.3.6.1.2.1.1.5.0',
        '1.3.6.1.2.1.1.1.0',
        '1.3.6.1.2.1.1.2.0',
        '1.3.6.1.2.1.1.6.0',
      ]);
      expect(a.maxInFlight, 1);
    });

    test('لا يجوع الضوء: بعد ${SnmpV2c.frontRunMax} دوراً أماميّاً متتالياً يأخذ دوراً', () async {
      final a = await agent();
      final fg = client(a), bg = client(a, background: true);
      final loop = () async {
        for (var i = 0; i < 120; i++) {
          await fg.get([_upTime]);
        }
      }();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final askedAt = a.order.length;
      await bg.get([_descr]);
      final servedAt = a.order.indexOf(_descr);
      await loop;
      expect(servedAt - askedAt, lessThanOrEqualTo(42), reason: 'خدم بعد ${servedAt - askedAt} دوراً');
      expect(a.order.length, 121);
    });

    test('عنوانٌ ليس «بالدور»: الخلفيّ لا ينتظر شيئاً (كما كان)', () async {
      final a = _Agent(FakeSnmpAgent(_column(10)));
      await a.start();
      addTearDown(a.close);
      final bg = client(a, background: true);
      await Future.wait([for (var i = 0; i < 6; i++) bg.get([_upTime])]);
      expect(a.maxInFlight, greaterThan(1));
    });
  });

  group('لوحة هواوي: الضوء شرائح، أوّلها بثوانٍ', () {
    testWidgets('أوّل الصفوف يظهر ضوؤها بعد الشريحة الأولى، والباقي «يُقرأ…» — ثمّ كلّها؛ والصانع بعد الضوء', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final events = <String>[];
      final slices = <List<int>>[];
      VsolLivePanel.debugChassis = () async {
        events.add('C');
        return const BdcomChassis();
      };
      VsolLivePanel.debugIdentities = (idx) async {
        events.add('I');
        return const {};
      };
      VsolLivePanel.debugReadings = (slice) async {
        slices.add(slice);
        events.add('R${slice.length}');
        await Future<void>.delayed(const Duration(seconds: 2));
        return {for (final i in slice) if (i != _idx(5)) i: BdcomOnuReading(rxDbm: _rx(i - _pon * 256))};
      };
      await _pumpPanel(tester, 99301, _stats(30));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      // قبل وصول الشريحة الأولى: الحقل حاضرٌ بـ«يُقرأ…» لا غائب.
      expect(_inRow(1, 'الضوء: يُقرأ…'), findsOneWidget);
      expect(_inRow(1, 'RX'), findsNothing);

      await tester.pump(const Duration(seconds: 2));
      expect(slices.first.length, VsolLivePanel.lightFirstSlice);
      expect(slices.first, [for (var i = 1; i <= 6; i++) _idx(i)], reason: 'أعلى القائمة أوّلاً');
      expect(_inRow(1, 'RX ${_rx(1).toStringAsFixed(1)} dBm'), findsOneWidget, reason: 'ظهر قبل أن تنتهي الجولة');
      expect(_inRow(2, 'RX'), findsOneWidget);
      expect(_inRow(5, 'الضوء: يُقرأ…'), findsOneWidget, reason: 'لم يُجب في شريحته — والجولة لم تنتهِ');
      expect(events.contains('I'), isFalse, reason: 'الصانع ينتظر أوّل ضوء');

      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect([for (final s in slices) s.length], [6, 15, 9]);
      expect(_inRow(5, 'الضوء: لم تُجب الوحدة'), findsOneWidget, reason: 'انتهت الجولة بلا جوابه — لا «يُقرأ» إلى الأبد');
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 4));
      }
      final firstI = events.indexOf('I');
      expect(firstI, greaterThan(0), reason: 'الصانع بعد الضوء: $events');
      expect(events.sublist(0, firstI).where((e) => e.startsWith('R')).length, 3, reason: '$events');
      expect(tester.takeException(), isNull);
      await _finish(tester);
    });

    testWidgets('«رتّب حسب» المحفوظ يقرّر أيّ الضوء أوّلاً: الاسم تنازليّاً ⇒ «مشترك 30» وما يليه', (tester) async {
      SharedPreferences.setMockInitialValues({'list.v2.olt-onus.sort': '{"k":"name","d":"desc"}'});
      final slices = <List<int>>[];
      VsolLivePanel.debugChassis = () async => const BdcomChassis();
      VsolLivePanel.debugIdentities = (idx) async => const {};
      VsolLivePanel.debugReadings = (slice) async {
        slices.add(slice);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return {for (final i in slice) i: BdcomOnuReading(rxDbm: _rx(i - _pon * 256))};
      };
      await _pumpPanel(tester, 99302, _stats(30));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(slices.first, [for (var i = 30; i > 24; i--) _idx(i)]);
      await _finish(tester);
    });

    testWidgets('وحدةٌ بلا صانع لا تُعاد كلّ ٤٥ث — والجديدة حقّاً تُسأل', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final asked = <List<int>>[];
      VsolLivePanel.debugChassis = () async => const BdcomChassis();
      VsolLivePanel.debugIdentities = (idx) async {
        asked.add(idx);
        return {for (final i in idx) if (i != _idx(3)) i: const BdcomOnuReading(vendor: 'HWTC')};
      };
      VsolLivePanel.debugReadings = (slice) async => {for (final i in slice) i: BdcomOnuReading(rxDbm: _rx(i - _pon * 256))};
      await _pumpPanel(tester, 99303, _stats(8));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 4));
      }
      expect(asked, hasLength(1), reason: 'بعد أوّل ضوء');
      // مرّت ٥٠ ثانية: الثالثة ما زالت بلا صانع — لا تُعاد الجولة كلّها لأجلها.
      VsolLivePanel.debugTimeShift = const Duration(seconds: 50);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 4));
      }
      expect(asked, hasLength(1));
      // وحدةٌ جديدة ظهرت ⇒ تُسأل.
      final grown = _stats(9);
      VsolOltApi.debugFetch = () async => grown;
      VsolLivePanel.debugTimeShift = const Duration(seconds: 100);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(seconds: 4));
      }
      expect(asked.length, greaterThan(1), reason: 'الجديدة لم تُسأل');
      expect(asked.last, contains(_idx(9)));
      await _finish(tester);
    });
  });

  group('لوحة هواوي: متانة جولة الضوء', () {
    testWidgets('المعالج والبطاقات لم تُقرأ ⇒ الضوء يُقرأ في الدورة نفسها (لا تسقط الدورة كلّها)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final slices = <List<int>>[];
      VsolLivePanel.debugChassis = () async => throw const SocketException('chassis timeout');
      VsolLivePanel.debugIdentities = (idx) async => const {};
      VsolLivePanel.debugReadings = (slice) async {
        slices.add(slice);
        return {for (final i in slice) i: BdcomOnuReading(rxDbm: _rx(i - _pon * 256))};
      };
      await _pumpPanel(tester, 99306, _stats(4));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(slices, isNotEmpty);
      expect(_inRow(1, 'RX'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('غابت البدالة (التطبيق بالخلفيّة) وسط الجولة ⇒ ما قُرئ يبقى، والجولة تُعاد كاملةً عند الرجوع', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final slices = <List<int>>[];
      VsolLivePanel.debugChassis = () async => const BdcomChassis();
      VsolLivePanel.debugIdentities = (idx) async => const {};
      VsolLivePanel.debugReadings = (slice) async {
        slices.add(slice);
        await Future<void>.delayed(const Duration(seconds: 2));
        return {for (final i in slice) i: BdcomOnuReading(rxDbm: _rx(i - _pon * 256))};
      };
      await _pumpPanel(tester, 99307, _stats(30));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(seconds: 2));
      expect(slices, hasLength(2), reason: 'الأولى انتهت والثانية في الطريق');
      expect(_inRow(1, 'RX'), findsOneWidget);
      for (final st in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(st);
      }
      await tester.pump(const Duration(seconds: 3));
      expect(slices, hasLength(2), reason: 'لا شريحة بعد الغياب');
      for (final st in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(st);
      }
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(slices.length, greaterThan(2));
      expect(slices[2], slices[0], reason: 'جولةٌ جديدة من أوّلها — لا «قُرئ الضوء» على نصف جولة');
      expect(_inRow(1, 'RX'), findsOneWidget, reason: 'ما قُرئ قبل الغياب باقٍ');
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await _finish(tester);
    });

    testWidgets('جولةٌ جديدة: ما لم يصله الدور يبقى بضوئه السابق — لا يومض «…» حتى تصله (الحاسبة)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final slices = <List<int>>[];
      VsolLivePanel.debugChassis = () async => const BdcomChassis();
      VsolLivePanel.debugIdentities = (idx) async => const {};
      VsolLivePanel.debugReadings = (slice) async {
        slices.add(slice);
        await Future<void>.delayed(const Duration(seconds: 2));
        return {for (final i in slice) i: BdcomOnuReading(rxDbm: _rx(i - _pon * 256))};
      };
      // ٢٠ وحدة: الثامنة وحدها ضوؤها ‎-18.0 (في الشريحة الثانية).
      await _pumpPanel(tester, 99308, _stats(20), desk: true);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 2100));
      expect(slices, hasLength(2), reason: 'الأولى انتهت والثانية في الطريق');
      for (final st in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(st);
      }
      await tester.pump(const Duration(seconds: 3));
      final row8 = find.textContaining(_rx(8).toStringAsFixed(1));
      expect(row8, findsOneWidget, reason: 'قُرئت قبل أن تقف الجولة');
      for (final st in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(st);
      }
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 2500));
      expect(slices, hasLength(4), reason: 'الجولة الجديدة: شريحتها الأولى انتهت والثانية في الطريق');
      expect(row8, findsOneWidget, reason: 'الثامنة لم يصلها الدور بعد — تبقى بضوئها');
      await tester.pump(const Duration(seconds: 3));
      await _finish(tester);
    });

    testWidgets('الجولة الثانية بعد جولةٍ كاملة: ما لم يصله الدور يبقى بضوئه — لا «—» حتى تصله (الحاسبة)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final slices = <List<int>>[];
      VsolLivePanel.debugChassis = () async => const BdcomChassis();
      VsolLivePanel.debugIdentities = (idx) async => const {};
      VsolLivePanel.debugReadings = (slice) async {
        slices.add(slice);
        await Future<void>.delayed(const Duration(seconds: 2));
        return {for (final i in slice) i: BdcomOnuReading(rxDbm: _rx(i - _pon * 256))};
      };
      await _pumpPanel(tester, 99309, _stats(20), desk: true);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(slices, hasLength(2), reason: 'الجولة الأولى كاملة');
      final row8 = find.textContaining(_rx(8).toStringAsFixed(1));
      expect(row8, findsOneWidget);
      VsolLivePanel.debugTimeShift = const Duration(minutes: 2);
      var guard = 0;
      while (slices.length < 3 && guard++ < 30) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(slices, hasLength(3), reason: 'بدأت الجولة الثانية');
      await tester.pump(const Duration(milliseconds: 2500));
      expect(slices, hasLength(4), reason: 'شريحتها الأولى انتهت والثانية في الطريق');
      expect(row8, findsOneWidget, reason: 'الثامنة لم يصلها الدور بعد — تبقى بضوئها');
      await tester.pump(const Duration(seconds: 3));
      await _finish(tester);
    });

    test('قارئ الضوء والصانع في اللوحة «خلفيّ» على طابور البدالة', () {
      final src = File('lib/screens/network_devices/widgets/vsol_live_panel.dart').readAsStringSync();
      final start = src.indexOf('Future<void> _refreshEponDetails(');
      final end = src.indexOf('void _refreshManually()', start);
      expect(start, greaterThan(0));
      final body = src.substring(start, end);
      expect(RegExp(r'SnmpV2c\([^)]*background: true').hasMatch(body), isTrue);
    });
  });

  group('«رتّب حسب» لقائمة مشتركي البدالة', () {
    testWidgets('الضوء: الأضعف أوّلاً ⇒ الأقوى أوّلاً ⇒ كما كانت — والرقم بجانب الصفّ موضعه الأصليّ، والترتيب يُحفظ', (tester) async {
      SharedPreferences.setMockInitialValues({});
      VsolLivePanel.debugChassis = () async => const BdcomChassis();
      VsolLivePanel.debugIdentities = (idx) async => const {};
      VsolLivePanel.debugReadings = (slice) async => {for (final i in slice) i: BdcomOnuReading(rxDbm: _rx(i - _pon * 256))};
      await _pumpPanel(tester, 99304, _stats(12, withLight: true));
      await tester.pump(const Duration(seconds: 2));
      for (final k in ['num', 'name', 'rx', 'down', 'up']) {
        expect(find.byKey(RpSortChips.chipKey(k)), findsOneWidget, reason: k);
      }

      double top(int i) => tester.getTopLeft(_row(i)).dy;
      int firstRow() {
        final shown = [for (var i = 1; i <= 12; i++) if (_row(i).evaluate().isNotEmpty) i];
        shown.sort((a, b) => top(a).compareTo(top(b)));
        return shown.first;
      }

      final weakest = [for (var i = 1; i <= 12; i++) i]..sort((a, b) => _rx(a).compareTo(_rx(b)));
      await tester.tap(find.byKey(RpSortChips.chipKey('rx')));
      await tester.pump();
      expect(firstRow(), weakest.first, reason: 'الأضعف أوّلاً');
      expect(find.descendant(of: _row(weakest.first), matching: find.text('${weakest.first}')), findsOneWidget,
          reason: 'رقمه الأصليّ');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('list.v2.olt-onus.sort'), contains('"k":"rx"'));

      await tester.tap(find.byKey(RpSortChips.chipKey('rx')));
      await tester.pump();
      expect(firstRow(), weakest.last, reason: 'الأقوى أوّلاً');

      await tester.tap(find.byKey(RpSortChips.chipKey('rx')));
      await tester.pump();
      expect(firstRow(), 1, reason: 'النقرة الثالثة: كما كانت');
      expect(prefs.getString('list.v2.olt-onus.sort'), isNull);
      expect(tester.takeException(), isNull);
      await _finish(tester);
    });

    testWidgets('الحاسبة: عمود الضوء حاضرٌ قبل أوّل قراءة («…») وأزرار الترتيب فوق الجدول', (tester) async {
      SharedPreferences.setMockInitialValues({});
      VsolLivePanel.debugChassis = () async => const BdcomChassis();
      VsolLivePanel.debugIdentities = (idx) async => const {};
      VsolLivePanel.debugReadings = (slice) async {
        await Future<void>.delayed(const Duration(seconds: 30));
        return const {};
      };
      await _pumpPanel(tester, 99305, _stats(6), desk: true);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('ماك الـONU / الرقم'), findsOneWidget, reason: 'جدول المشتركين معروض');
      expect(find.text('الضوء'), findsWidgets, reason: 'عمود الضوء لا ينتظر أوّل قراءة');
      expect(find.text('…'), findsWidgets);
      expect(find.byKey(RpSortChips.chipKey('rx')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 31));
      await _finish(tester);
    });
  });

  group('جودة الليف بكلام الوكيل', () {
    test('نسبة الخطأ بالكلمات لا بالأُسّ', () {
      String? w(int? e, {bool zero = false}) => HuaweiFiberText.berWords(HuaweiLineQuality(ontId: 1, berExp: e, berZero: zero));
      expect(w(null), isNull);
      expect(w(null, zero: true), 'لا أخطاء');
      expect(w(-2), 'أخطاءٌ كثيرة جدّاً');
      expect(w(-3), 'خطأ واحد في كلّ ألف');
      expect(w(-4), 'خطأ واحد في كلّ عشرة آلاف');
      expect(w(-5), 'خطأ واحد في كلّ مئة ألف');
      expect(w(-6), 'خطأ واحد في كلّ مليون');
      expect(w(-7), 'خطأ واحد في كلّ عشرة ملايين');
      expect(w(-8), 'خطأ واحد في كلّ مئة مليون');
      expect(w(-9), 'خطأ واحد في كلّ مليار');
      expect(w(-10), 'خطأ واحد في كلّ عشرة مليارات');
      expect(w(-12), 'أقلّ من خطأ في كلّ عشرة مليارات');
    });
  });
}
