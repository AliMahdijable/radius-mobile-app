import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/bdcom_epon.dart';
import 'package:rad_mysvcs/api/huawei_cli.dart';
import 'package:rad_mysvcs/api/huawei_cli_reads.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/api/olt_profile.dart';
import 'package:rad_mysvcs/api/vsol_olt_api.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/huawei_ont_details_sheet.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/vsol_live_panel.dart';
import 'package:rad_mysvcs/services/device_stats_cache.dart';
import 'package:rad_mysvcs/theme/typography.dart';

import 'support/app_fonts.dart';

/// النصّ بلا رموز العزل الثنائيّ (FSI…PDI) التي تُحيط بالمقاطع المختلطة.
String _plain(String s) => s.replaceAll(RegExp('[\u2066-\u2069]'), '');
String? _of(Widget w) => switch (w) {
      Text() => _plain(w.data ?? w.textSpan?.toPlainText() ?? ''),
      SelectableText() => _plain(w.data ?? w.textSpan?.toPlainText() ?? ''),
      _ => null,
    };
Finder _txt(String t) => find.byWidgetPredicate((w) => _of(w) == t, description: 'نصّ «$t»');
Finder _has(String t) => find.byWidgetPredicate((w) => _of(w)?.contains(t) ?? false, description: 'نصٌّ فيه «$t»');

/// قراءات سطر أوامر هواوي في اللوحة (١٨ ديسمبر): «حال البدالة» تحت البطاقات (مدخل الكهرباء، الإنذارات بأسماء المشتركين،
/// المراوح، الأجهزة الجديدة) و«التفاصيل من البدالة» في قائمة كلّ مشترك — بنتائج جاهزة بدل جلسةٍ حقيقيّة.
void main() {
  setUpAll(loadAppFonts);

  late Map<String, dynamic> fx;
  setUpAll(() {
    fx = jsonDecode(File('test/fixtures/huawei_cli_reads_r017.json').readAsStringSync()) as Map<String, dynamic>;
  });

  var stateCalls = 0;
  var cliPass = 'x';
  final detailCalls = <String>[];
  setUp(() {
    stateCalls = 0;
    cliPass = 'x';
    detailCalls.clear();
    VsolLivePanel.debugResetCli();
  });
  tearDown(() {
    HuaweiOltReads.debugOltState = null;
    HuaweiOltReads.debugOntDetails = null;
  });

  HuaweiOltCliState liveState() => HuaweiOltCliState(
        alarms: [
          HuaweiAlarm(
              id: 1,
              severity: 'MINOR',
              name: 'The power input of the local shelf fails',
              kind: HuaweiAlarmKind.oltPower,
              at: DateTime.now().subtract(const Duration(days: 98)),
              slot: 4),
          HuaweiAlarm(
              id: 2,
              severity: 'MINOR',
              name: 'The dying-gasp of GPON ONTi (DGi) is generated',
              kind: HuaweiAlarmKind.subscriberPower,
              at: DateTime.now().subtract(const Duration(hours: 2)),
              slot: 0,
              port: 6,
              ontId: 12),
          HuaweiAlarm(
              id: 3,
              severity: 'WARNING',
              name: 'The distribute fiber is broken (LOSi/LOBi)',
              kind: HuaweiAlarmKind.fiber,
              at: DateTime.now().subtract(const Duration(days: 5)),
              slot: 0,
              port: 1,
              ontId: 13),
        ],
        fans: const [HuaweiFan(name: 'H831FCBB', state: 'normal')],
        autofind: [HuaweiAutofind(slot: 0, port: 5, sn: '48575443A1B2C3D4', equipment: '342R', foundAt: DateTime.now())],
        readAt: DateTime.now(),
      );

  Future<void> pumpPanel(WidgetTester tester, int id, {required bool withCli, double width = 390}) async {
    final old = List<Interceptor>.of(ApiClient.dio.interceptors);
    ApiClient.dio.interceptors.clear();
    ApiClient.dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      if (o.path.contains('/credentials')) {
        h.resolve(Response(requestOptions: o, statusCode: 200, data: <String, dynamic>{
          'success': true,
          'credentials': <String, dynamic>{
            'community': 'fixture',
            if (withCli) ...{'cli_user': 'root', 'cli_pass': cliPass},
          },
        }));
      } else {
        h.reject(DioException(requestOptions: o, error: 'offline fixture'));
      }
    }));
    addTearDown(() {
      ApiClient.dio.interceptors.clear(keepImplyContentTypeInterceptor: false);
      ApiClient.dio.interceptors.addAll(old);
    });
    tester.view.physicalSize = Size(width * 3, 1600 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final profile = OltProfile.resolve(OltProfile.fromRecord(brand: 'huawei', model: 'MA5608T'),
        sysObjectId: '1.3.6.1.4.1.2011.2.248', sysDescr: 'Huawei Integrated Access Software');
    const pon = 4194305536; // GPON 0/0/6
    final stats = VsolOltStats(
      sysDescr: 'Huawei Integrated Access Software',
      profile: profile,
      chassis: const BdcomChassis(cpuPct: 22, ramPct: 35, powerW: 144, boards: [
        OltBoard(slot: 4, name: 'H801MPWC', online: true, powerW: 3),
      ]),
      ponPorts: const [
        VsolPonPort(
            index: pon, slot: 0, port: 6, up: true, rxBytes: 0, txBytes: 0, onuTotal: 1, onuOnline: 1,
            technology: VsolPonTechnology.gpon),
      ],
      onus: [
        VsolOnu(
          ifIndex: pon * 256 + 12,
          slot: 0,
          ponPort: 6,
          onuId: 12,
          online: true,
          technology: VsolPonTechnology.gpon,
          name: 'مشترك تجريبي',
          serial: '485754430A1B2C3D',
          reading: const BdcomOnuReading(rxDbm: -19.1),
          readingAt: DateTime.now(),
        ),
      ],
    );
    DeviceStatsCache.instance.putRaw(id, stats);
    VsolOltApi.debugFetch = () async => stats;
    addTearDown(() => VsolOltApi.debugFetch = null);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: AppType.family),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: SingleChildScrollView(
            child: VsolLivePanel(
              device: NetworkDevice(
                id: id,
                adminId: 'fixture',
                name: 'Huawei OLT',
                type: 'other',
                brand: 'huawei',
                model: 'MA5608T',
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
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  }

  testWidgets('حال البدالة: مدخل الكهرباء المفصول، والإنذارات بأصنافها، والمراوح، والأجهزة الجديدة — والإنذار باسم المشترك',
      (tester) async {
    HuaweiOltReads.debugOltState = () async {
      stateCalls++;
      return liveState();
    };
    await pumpPanel(tester, 99201, withCli: true);
    expect(tester.takeException(), isNull);
    expect(stateCalls, 1);
    expect(find.byKey(const ValueKey('olt-power-alarm-1')), findsOneWidget);
    expect(_has('أحد مدخلَي الكهرباء بالبدالة مفصول (البطاقة 4)'), findsOneWidget);
    expect(_has('إن انقطع تطفأ'), findsOneWidget);
    expect(_txt('إنذارات البدالة (3)'), findsOneWidget);
    expect(_has('كهرباء المشتركين 1 · الليف 1 · كهرباء البدالة 1'), findsOneWidget);
    expect(_txt('المراوح طبيعيّة'), findsOneWidget);
    expect(_txt('أجهزة جديدة تنتظر الإضافة (1)'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('olt-alarms')));
    await tester.tap(find.byKey(const ValueKey('olt-alarms')));
    await tester.pumpAndSettle();
    expect(_txt('إنذارات البدالة النشطة (3)'), findsOneWidget);
    // كهرباء البدالة أوّلاً، ثمّ الأحدث — وباسم المشترك من لقطة اللوحة.
    final sub = find.byKey(const ValueKey('olt-alarm-2'));
    expect(find.descendant(of: sub, matching: _txt('انقطعت الكهرباء عن المشترك')), findsOneWidget);
    expect(find.descendant(of: sub, matching: _has('مشترك تجريبي · GPON0/6:12')), findsOneWidget);
    double top(int id) => tester.getTopLeft(find.byKey(ValueKey('olt-alarm-$id'))).dy;
    expect(top(1), lessThan(top(2)), reason: 'مدخل كهرباء البدالة يتصدّر');
    expect(top(2), lessThan(top(3)), reason: 'ثمّ الأحدث: قبل ساعتين ثمّ قبل خمسة أيّام');
    await finish(tester);
  });

  testWidgets('بلا «دخول الأوامر»: لا جلسة ولا قسم', (tester) async {
    HuaweiOltReads.debugOltState = () async {
      stateCalls++;
      return liveState();
    };
    await pumpPanel(tester, 99202, withCli: false);
    expect(stateCalls, 0);
    expect(find.byKey(const ValueKey('olt-alarms')), findsNothing);
    expect(_txt('المراوح طبيعيّة'), findsNothing);
    await finish(tester);
  });

  testWidgets('باسورد مرفوض: محاولةٌ واحدة ثمّ توقّفٌ ساعة (لا محاولات دخولٍ خاطئة متكرّرة)', (tester) async {
    HuaweiOltReads.debugOltState = () async {
      stateCalls++;
      throw const HuaweiCliException('رُفض اسم المستخدم أو كلمة المرور على 10.255.255.1');
    };
    await pumpPanel(tester, 99203, withCli: true);
    expect(stateCalls, 1);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 4));
    }
    expect(stateCalls, 1, reason: 'نبضات اللوحة تتوالى ولا دخول ثانٍ');
    expect(find.byKey(const ValueKey('olt-alarms')), findsNothing);
    // إعادة فتح اللوحة بالباسورد نفسه: التوقّف باقٍ للجهاز (لا دخول خاطئ جديد).
    await finish(tester);
    await pumpPanel(tester, 99203, withCli: true);
    expect(stateCalls, 1, reason: 'التوقّف محفوظٌ للجهاز عبر الفتحات');
    // صُحّح الباسورد من تعديل الجهاز (يمسح المخزّن) ⇒ يُعاد فوراً لا بعد ساعة.
    await finish(tester);
    NetworkDevicesApi.invalidateCredentialsCache(99203);
    cliPass = 'y';
    HuaweiOltReads.debugOltState = () async {
      stateCalls++;
      return liveState();
    };
    await pumpPanel(tester, 99203, withCli: true);
    expect(stateCalls, 2, reason: 'حسابٌ غير الذي رُفض');
    expect(_txt('إنذارات البدالة (3)'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('التفاصيل من البدالة: اتّصاله ومنافذه والأجهزة خلفه وجهازه وسجلّه — بالمخرجات الحيّة المحلّلة', (tester) async {
    HuaweiOltReads.debugOltState = () async => HuaweiOltCliState(readAt: DateTime.now());
    final f = fx.cast<String, String>();
    final dev = HuaweiCliParse.device(f['info'], f['version']);
    HuaweiOltReads.debugOntDetails = (slot, port, ont) async {
      detailCalls.add('0/$slot/$port #$ont');
      return HuaweiOntDetails(
        runState: dev.runState,
        cpuPct: dev.cpuPct,
        memPct: dev.memPct,
        tempC: dev.tempC,
        online: dev.online,
        distanceM: dev.distanceM,
        lastDyingGasp: dev.lastDyingGasp,
        lineProfile: dev.lineProfile,
        serviceProfile: dev.serviceProfile,
        model: dev.model,
        software: dev.software,
        wans: HuaweiCliParse.wans(f['wan']!),
        lanPorts: HuaweiCliParse.lanPorts(f['ports']!),
        macs: HuaweiCliParse.macs(f['macs']!),
        history: HuaweiCliParse.history(f['history']!),
      );
    };
    await pumpPanel(tester, 99204, withCli: true);
    final btn = find.byKey(const ValueKey('ont-actions-GPON0/6:12'));
    await tester.ensureVisible(btn);
    await tester.tap(btn);
    await tester.pumpAndSettle();
    expect(_txt('التفاصيل من البدالة'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ont-details')));
    await tester.pumpAndSettle();
    expect(detailCalls, ['0/0/6 #12']);
    expect(find.byType(HuaweiOntDetailsSheet), findsOneWidget);
    expect(_txt('متّصل منذ ساعة و15 دقيقة'), findsOneWidget);
    expect(_txt('PPPoE · متّصل'), findsOneWidget);
    expect(_has('VLAN 10 · NAT'), findsOneWidget);
    expect(_txt('منفذ 1 · 100M'), findsOneWidget);
    expect(_txt('منفذ 2 · مطفأ'), findsOneWidget);
    expect(_txt('الأجهزة خلفه (1)'), findsOneWidget);
    expect(_txt('A0:B1:C2:D3:00:02'), findsOneWidget);
    expect(_txt('EchoLife HG8342R'), findsOneWidget);
    expect(_txt('CPU 2% · RAM 79%'), findsOneWidget);
    await tester.drag(find.byType(HuaweiOntDetailsSheet), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(_has('عُطّل من البدالة'), findsOneWidget);
    expect(_has('انقطعت الكهرباء عنه'), findsWidgets);
    expect(_txt('ما زال متّصلاً'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('التفاصيل بلا «دخول الأوامر»: تنبيهٌ ولا جلسة', (tester) async {
    HuaweiOltReads.debugOntDetails = (slot, port, ont) async {
      detailCalls.add('x');
      throw StateError('لا يُفترض');
    };
    await pumpPanel(tester, 99205, withCli: false);
    final btn = find.byKey(const ValueKey('ont-actions-GPON0/6:12'));
    await tester.ensureVisible(btn);
    await tester.tap(btn);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ont-details')));
    await tester.pumpAndSettle();
    expect(detailCalls, isEmpty);
    expect(_has('دخول الأوامر'), findsOneWidget);
    await finish(tester);
  });

  test('سبب السقوط بكلمة الوكيل', () {
    expect(HuaweiOntDetailsSheet.causeText('ONT is deactivated'), 'عُطّل من البدالة');
    expect(HuaweiOntDetailsSheet.causeText('ONT reset'), 'أُعيد تشغيله من البدالة');
    expect(HuaweiOntDetailsSheet.causeText('ONT is reset by ONT command'), 'أُعيد تشغيله من جهازه');
    expect(HuaweiOntDetailsSheet.causeText('ONT dying-gasp'), 'انقطعت الكهرباء عنه');
    expect(HuaweiOntDetailsSheet.causeText('ONT LOSi alarm'), 'انقطع الليف');
    expect(HuaweiOntDetailsSheet.causeText('Something new'), 'Something new');
  });
}
