import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/bdcom_epon.dart';
import 'package:rad_mysvcs/api/huawei_cli.dart';
import 'package:rad_mysvcs/api/huawei_cli_reads.dart';
import 'package:rad_mysvcs/api/huawei_ont_rename.dart';
import 'package:rad_mysvcs/api/network_devices_api.dart';
import 'package:rad_mysvcs/api/olt_profile.dart';
import 'package:rad_mysvcs/api/vsol_olt_api.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/huawei_fiber_sheet.dart';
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
  var saves = 0;
  var cliPass = 'x';
  final detailCalls = <String>[];
  setUp(() {
    saves = 0;
    HuaweiOltSave.debugSave = () async {
      saves++;
      return HuaweiSaveResult.saved;
    };
    stateCalls = 0;
    cliPass = 'x';
    detailCalls.clear();
    VsolLivePanel.debugResetCli();
  });
  tearDown(() {
    HuaweiOltReads.debugOltState = null;
    HuaweiOltReads.debugOntDetails = null;
    HuaweiOntCommand.debugRun = null;
    HuaweiOntCommand.debugCommand = null;
    HuaweiOntRename.debugRename = null;
    HuaweiOltSave.debugSave = null;
    HuaweiOntPing.debugPing = null;
    HuaweiOltReads.debugFiberScan = null;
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

  Future<void> pumpPanel(WidgetTester tester, int id,
      {required bool withCli, double width = 390, List<VsolOnu> extraOnus = const [], bool noBoards = false}) async {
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
      chassis: noBoards
          ? const BdcomChassis(cpuPct: 22, ramPct: 35, powerW: 144)
          : const BdcomChassis(cpuPct: 22, ramPct: 35, powerW: 144, boards: [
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
        ...extraOnus,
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
    expect(find.byKey(const ValueKey('olt-fiber')), findsOneWidget, reason: '«جودة الليف» في القسم');
    expect(_txt('افحص الأخطاء في ليف كلّ المشتركين — يكشف الموصلة الوسخة والليف الضعيف قبل الانقطاع'), findsOneWidget);
    double y(String k) => tester.getTopLeft(find.byKey(ValueKey(k))).dy;
    expect(y('olt-alarms'), lessThan(y('olt-fiber')), reason: 'مكانه كما كان: بعد الإنذارات وقبل الأجهزة الجديدة');
    expect(y('olt-fiber'), lessThan(y('olt-autofind')));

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

  testWidgets('بلا «دخول الأوامر»: لا جلسة ولا قسم — و🚨 صفّ «جودة الليف» ظاهرٌ يقول ما ينقص (لا يختفي بصمت)', (tester) async {
    HuaweiOltReads.debugOltState = () async {
      stateCalls++;
      return liveState();
    };
    await pumpPanel(tester, 99202, withCli: false);
    expect(stateCalls, 0);
    expect(find.byKey(const ValueKey('olt-alarms')), findsNothing);
    expect(_txt('المراوح طبيعيّة'), findsNothing);
    expect(find.byKey(const ValueKey('olt-fiber')), findsOneWidget);
    expect(_txt('جودة الليف'), findsOneWidget);
    expect(_txt('يحتاج يوزر وباسورد «دخول الأوامر» — أضفهما من تعديل الجهاز'), findsOneWidget);
    // النقر يقول الشيء نفسه ولا جلسة
    await tester.ensureVisible(find.byKey(const ValueKey('olt-fiber')));
    await tester.tap(find.byKey(const ValueKey('olt-fiber')));
    await tester.pump();
    expect(_has('أضف يوزر وباسورد «دخول الأوامر» من تعديل الجهاز أوّلاً'), findsOneWidget);
    expect(stateCalls, 0);
    await finish(tester);
  });

  testWidgets('بطاقات البدالة لم تُقرأ: صفّ «جودة الليف» ظاهرٌ مع ذلك (هواوي وحدها)', (tester) async {
    await pumpPanel(tester, 99290, withCli: false, noBoards: true);
    expect(find.byKey(const ValueKey('olt-fiber')), findsOneWidget);
    expect(_txt('يحتاج يوزر وباسورد «دخول الأوامر» — أضفهما من تعديل الجهاز'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('أسباب «جودة الليف» لا تُقصّ على ٣٢٠ × ١٫٢ (أطولها: الرفض)', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    HuaweiOltReads.debugOltState = () async => throw const HuaweiCliException('رُفض اسم المستخدم أو كلمة المرور على 10.255.255.1');
    await pumpPanel(tester, 99292, withCli: true, width: 320);
    for (final t in ['جودة الليف', 'رفضت البدالة يوزر أو باسورد «دخول الأوامر» — صحّحهما من تعديل الجهاز']) {
      final p = tester.renderObject<RenderParagraph>(find.descendant(of: find.byKey(const ValueKey('olt-fiber')), matching: _txt(t)));
      expect(p.didExceedMaxLines, isFalse, reason: 'مقصوص: $t');
    }
    await finish(tester);
  });

  testWidgets('🚨 دخول الأوامر يتعذّر (لا رفض — مهلة/انقطاع): الصفّ ظاهرٌ «تعذّر الدخول… تُعاد المحاولة»', (tester) async {
    HuaweiOltReads.debugOltState = () async {
      stateCalls++;
      throw const HuaweiCliException('انقطع الاتّصال بالبدالة');
    };
    await pumpPanel(tester, 99291, withCli: true);
    expect(stateCalls, 1);
    expect(find.byKey(const ValueKey('olt-alarms')), findsNothing);
    expect(find.byKey(const ValueKey('olt-fiber')), findsOneWidget);
    expect(_txt('تعذّر الدخول إلى سطر أوامر البدالة الآن — تُعاد المحاولة تلقائيّاً'), findsOneWidget);
    // إعادة الفتح داخل التوقّف: السبب نفسه (محفوظٌ مع التوقّف) بلا دخولٍ جديد
    await finish(tester);
    await pumpPanel(tester, 99291, withCli: true);
    expect(stateCalls, 1);
    expect(_txt('تعذّر الدخول إلى سطر أوامر البدالة الآن — تُعاد المحاولة تلقائيّاً'), findsOneWidget);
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
    expect(find.byKey(const ValueKey('olt-fiber')), findsOneWidget);
    expect(_txt('رفضت البدالة يوزر أو باسورد «دخول الأوامر» — صحّحهما من تعديل الجهاز'), findsOneWidget);
    // إعادة فتح اللوحة بالباسورد نفسه: التوقّف باقٍ للجهاز (لا دخول خاطئ جديد).
    await finish(tester);
    await pumpPanel(tester, 99203, withCli: true);
    expect(stateCalls, 1, reason: 'التوقّف محفوظٌ للجهاز عبر الفتحات');
    expect(_txt('رفضت البدالة يوزر أو باسورد «دخول الأوامر» — صحّحهما من تعديل الجهاز'), findsOneWidget,
        reason: 'سبب التوقّف محفوظٌ معه — لا «يدخل…» كاذباً');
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
    expect(_txt('رفضت البدالة يوزر أو باسورد «دخول الأوامر» — صحّحهما من تعديل الجهاز'), findsNothing);
    expect(_txt('افحص الأخطاء في ليف كلّ المشتركين — يكشف الموصلة الوسخة والليف الضعيف قبل الانقطاع'), findsOneWidget);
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
    expect(_txt('منفذ 2 · لا جهاز'), findsOneWidget);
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
    // التنبيه نفسه (و«جودة الليف» يقول «دخول الأوامر» في صفّه أيضاً منذ ٢١ ديسمبر — فالبحث داخل التنبيه)
    expect(find.descendant(of: find.byType(SnackBar), matching: _has('دخول الأوامر')), findsOneWidget);
    await finish(tester);
  });

  HuaweiOntDetails fixtureDetails() {
    final f = fx.cast<String, String>();
    final dev = HuaweiCliParse.device(f['info'], f['version']);
    return HuaweiOntDetails(
      runState: dev.runState,
      online: dev.online,
      model: dev.model,
      wans: HuaweiCliParse.wans(f['wan']!),
      lanPorts: HuaweiCliParse.lanPorts(f['ports']!),
      portSwitch: HuaweiCliParse.portSwitches(f['portattr']!),
      macs: HuaweiCliParse.macs(f['macs']!),
      oltMacs: HuaweiCliParse.portMacs(f['portmacs']!, ontId: 3),
      history: HuaweiCliParse.history(f['history']!),
    );
  }

  Future<void> openMenu(WidgetTester tester) async {
    final btn = find.byKey(const ValueKey('ont-actions-GPON0/6:12'));
    await tester.ensureVisible(btn);
    await tester.tap(btn);
    await tester.pumpAndSettle();
  }

  testWidgets('التسمية: الاسم الحاليّ للتعديل، «حفظ» معطّلٌ بلا تغيير، ثمّ يظهر الاسم الجديد فوراً في الصفّ', (tester) async {
    HuaweiOltReads.debugOltState = () async => HuaweiOltCliState(readAt: DateTime.now());
    final renamed = <String>[];
    HuaweiOntRename.debugRename = (slot, port, ont, name) async {
      renamed.add('0/$slot/$port #$ont «$name»');
      return HuaweiRenameVia.snmp;
    };
    await pumpPanel(tester, 99206, withCli: true);
    await openMenu(tester);
    expect(_txt('تسمية المشترك على البدالة'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ont-rename')));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byKey(const ValueKey('ont-rename-field')));
    expect(field.controller!.text, 'مشترك تجريبي');
    FilledButton save() => tester.widget<FilledButton>(find.byKey(const ValueKey('ont-rename-save')));
    expect(save().onPressed, isNull, reason: 'الاسم نفسه');
    await tester.enterText(find.byKey(const ValueKey('ont-rename-field')), 'ع' * 40);
    await tester.pump();
    expect(save().onPressed, isNull, reason: 'أطول من ٦٤ بايتاً');
    expect(_has('أطول ممّا تقبله البدالة'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('ont-rename-field')), '  مشترك   جديد B2-1 ');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('ont-rename-save')));
    await tester.pumpAndSettle();
    expect(renamed, ['0/0/6 #12 «مشترك جديد B2-1»']);
    expect(_has('سُمّي المشترك «مشترك جديد B2-1»'), findsOneWidget);
    expect(_has('مشترك جديد B2-1'), findsWidgets, reason: 'الصفّ بالاسم الجديد بلا انتظار مسحٍ كامل');
    await tester.pump(const Duration(milliseconds: 300));
    expect(saves, 1, reason: 'الاسم يُحفظ في إعداد البدالة');
    await finish(tester);
  });

  testWidgets('إعادة التسجيل: تأكيدٌ ثمّ الأمر للـONT نفسها', (tester) async {
    HuaweiOltReads.debugOltState = () async => HuaweiOltCliState(readAt: DateTime.now());
    final sent = <String>[];
    HuaweiOntCommand.debugRun = (action, slot, port, ont) async => sent.add('$action 0/$slot/$port #$ont');
    await pumpPanel(tester, 99207, withCli: true);
    await openMenu(tester);
    await tester.tap(find.byKey(const ValueKey('ont-reregister')));
    await tester.pumpAndSettle();
    expect(_txt('إعادة تسجيل الـONT؟'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ont-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(sent, ['re-register 0/0/6 #12']);
    expect(_has('أُعيد تسجيل الـONT'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('التفاصيل لمدير الأجهزة: إطفاء منفذٍ ومسح ماكٍ — كلٌّ بتأكيد، ثمّ قراءةٌ جديدة تُبقي السابقة ظاهرة', (tester) async {
    HuaweiOltReads.debugOltState = () async => HuaweiOltCliState(readAt: DateTime.now());
    var reads = 0;
    HuaweiOltReads.debugOntDetails = (slot, port, ont) async {
      reads++;
      return fixtureDetails();
    };
    final cmds = <String>[];
    HuaweiOntCommand.debugCommand = (c) async => cmds.add(c);
    await pumpPanel(tester, 99208, withCli: true);
    await openMenu(tester);
    await tester.tap(find.byKey(const ValueKey('ont-details')));
    await tester.pumpAndSettle();
    expect(reads, 1);
    // منفذ 2 بلا جهاز ⇒ إطفاؤه لا يقطع أحداً — والتأكيد يقول ذلك.
    await tester.tap(find.byKey(const ValueKey('ont-lan-2')));
    await tester.pumpAndSettle();
    expect(_txt('إطفاء المنفذ 2؟'), findsOneWidget);
    expect(_has('لا جهاز عليه الآن'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ont-details-confirm')));
    await tester.pumpAndSettle();
    expect(cmds, ['ont port attribute 6 12 eth 2 operational-state off']);
    expect(saves, 1, reason: 'مفتاح المنفذ يُحفظ');
    expect(_txt('أُطفئ المنفذ 2'), findsOneWidget);
    expect(reads, 2);
    // منفذ 1 عليه جهازٌ يعمل ⇒ التأكيد يحذّر من قطع الإنترنت.
    await tester.tap(find.byKey(const ValueKey('ont-lan-1')));
    await tester.pumpAndSettle();
    expect(_has('عليه جهازٌ يعمل الآن'), findsOneWidget);
    await tester.tap(_txt('إلغاء').last);
    await tester.pumpAndSettle();
    expect(cmds, hasLength(1), reason: 'الإلغاء لا يرسل شيئاً');
    // ماك البدالة لهذه الـONT.
    expect(_txt('الماك على البدالة (1)'), findsOneWidget);
    final clear = find.byKey(const ValueKey('oltmac-clear-a0b1-c2d3-000b'));
    await tester.ensureVisible(clear);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(_txt('مسح الماك من البدالة؟'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ont-details-confirm')));
    await tester.pumpAndSettle();
    expect(cmds.last, 'undo mac-address mac a0b1-c2d3-000b vlan 1');
    expect(saves, 1, reason: 'جدول الماك ليس إعداداً — لا حفظ له');
    expect(_has('مُسح الماك A0:B1:C2:D3:00:0B'), findsOneWidget);
    expect(reads, 3);
    await finish(tester);
  });

  testWidgets('التفاصيل بلا صلاحيّة التعديل: لا مفاتيح للمنافذ ولا «مسح»', (tester) async {
    HuaweiOltReads.debugOntDetails = (slot, port, ont) async => fixtureDetails();
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: AppType.family),
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: HuaweiOntDetailsSheet(
            target: HuaweiCliTarget(host: 'h', user: 'u', pass: 'p'),
            onu: VsolOnu(
                ifIndex: 4194305536 * 256 + 12,
                slot: 0,
                ponPort: 6,
                onuId: 12,
                online: true,
                technology: VsolPonTechnology.gpon,
                name: 'مشترك تجريبي'),
            who: 'مشترك تجريبي',
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ont-lan-2')), findsOneWidget);
    expect(find.ancestor(of: find.byKey(const ValueKey('ont-lan-2')), matching: find.byType(InkWell)), findsNothing);
    expect(find.byKey(const ValueKey('oltmac-clear-a0b1-c2d3-000b')), findsNothing);
    expect(_has('A0:B1:C2:D3:00:0B'), findsOneWidget, reason: 'القراءة ظاهرة');
  });

  test('سبب تعذّر القسم بكلمة الوكيل: أمرٌ لا تعرفه نسخة البدالة ليس «تعذّرت قراءته» بنصّ الخطأ الخامّ', () {
    expect(huaweiSectionFailureText("% Unknown command, the error locates at '^'"), 'نسخة برنامج هذه البدالة لا تعطي هذا القسم');
    expect(huaweiSectionFailureText('Failure: The ONT is not online'), 'الجهاز غير متّصل الآن — لا يُقرأ هذا القسم');
    expect(huaweiSectionFailureText('لم يردّ الأولت في الوقت'), 'تعذّرت قراءته: لم يردّ الأولت في الوقت');
    expect(huaweiSectionFailureText('أغلق الجهاز الجلسة'), 'تعذّرت قراءته: أغلق الجهاز الجلسة');
  });

  test('سبب السقوط بكلمة الوكيل', () {
    expect(HuaweiOntDetailsSheet.causeText('ONT is deactivated'), 'عُطّل من البدالة');
    expect(HuaweiOntDetailsSheet.causeText('ONT Re-register'), 'أُعيد تسجيله من البدالة');
    expect(HuaweiOntDetailsSheet.causeText('ONT reset'), 'أُعيد تشغيله من البدالة');
    expect(HuaweiOntDetailsSheet.causeText('ONT is reset by ONT command'), 'أُعيد تشغيله من جهازه');
    expect(HuaweiOntDetailsSheet.causeText('ONT dying-gasp'), 'انقطعت الكهرباء عنه');
    expect(HuaweiOntDetailsSheet.causeText('ONT LOSi alarm'), 'انقطع الليف');
    expect(HuaweiOntDetailsSheet.causeText('Something new'), 'Something new');
  });

  Future<void> pumpSheet(WidgetTester tester, HuaweiOntDetails details) async {
    HuaweiOltReads.debugOntDetails = (slot, port, ont) async => details;
    // ورقةٌ جديدة لا حالة السابقة (النوع نفسه في المكان نفسه يُبقي State).
    await tester.pumpWidget(const SizedBox());
    tester.view.physicalSize = const Size(390 * 3, 1400 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: AppType.family),
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: HuaweiOntDetailsSheet(
            target: HuaweiCliTarget(host: 'h', user: 'u', pass: 'p'),
            onu: VsolOnu(
                ifIndex: 4194305536 * 256 + 12,
                slot: 0,
                ponPort: 6,
                onuId: 12,
                online: true,
                technology: VsolPonTechnology.gpon,
                name: 'مشترك تجريبي'),
            who: 'مشترك تجريبي',
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  HuaweiOntDetails withGateway() {
    final f = fixtureDetails();
    return HuaweiOntDetails(
      runState: f.runState,
      online: f.online,
      model: f.model,
      lanPorts: f.lanPorts,
      wans: const [
        HuaweiWan(
            name: '1_INTERNET_R_VID_10',
            service: 'Internet',
            status: 'Connected',
            access: 'PPPoE',
            ip: '10.20.30.40',
            gateway: '10.20.0.1'),
        // بوّابةٌ لاتّصالٍ مفصول لا تُعرض هدفاً.
        HuaweiWan(name: '2_TR069_R_VID_20', service: 'TR069', status: 'Disconnected', ip: '10.99.0.5', gateway: '10.99.0.1'),
      ],
    );
  }

  testWidgets('Ping من جهاز المشترك: الإنترنت وبوّابة اتّصاله وعنوانٌ آخر بأرقامٍ عربيّة — والنتيجة بكلمة الوكيل', (tester) async {
    final sent = <String>[];
    HuaweiOntPing.debugPing = (slot, port, ont, ip) async {
      sent.add('0/$slot/$port #$ont → $ip');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      return switch (ip) {
        '8.8.8.8' => HuaweiPingResult(target: ip, sent: 4, received: 4, minMs: 40, maxMs: 44, avgMs: 42),
        '10.20.0.1' => HuaweiPingResult(target: ip, sent: 4, received: 2, minMs: 3, maxMs: 6, avgMs: 4),
        _ => HuaweiPingResult(target: ip, noReply: true),
      };
    };
    await pumpSheet(tester, withGateway());
    expect(_txt('Ping من جهاز المشترك'), findsOneWidget);
    expect(find.byKey(const ValueKey('ont-ping-gw')), findsOneWidget);
    expect(_txt('بوّابة اتّصاله · 10.20.0.1'), findsOneWidget, reason: 'بوّابة الاتّصال القائم وحده');
    await tester.tap(find.byKey(const ValueKey('ont-ping-8.8.8.8')));
    await tester.pump();
    expect(_has('يرسل من جهاز المشترك إلى 8.8.8.8'), findsOneWidget);
    // أثناء الإرسال: لا أمرٌ ثانٍ.
    await tester.tap(find.byKey(const ValueKey('ont-ping-1.1.1.1')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(sent, ['0/0/6 #12 → 8.8.8.8']);
    expect(_txt('وصلت الرسائل كلّها (4 من 4)'), findsOneWidget);
    expect(_txt('الزمن 40–44 ms · المعدّل 42 ms'), findsOneWidget);
    expect(_has('الإنترنت يصل من جهاز المشترك'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ont-ping-gw')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(_txt('وصلت 2 من 4 — فُقد 50%'), findsOneWidget);
    expect(_has('الخطّ متقطّع'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ont-ping-other')));
    await tester.pumpAndSettle();
    FilledButton go() => tester.widget<FilledButton>(find.byKey(const ValueKey('ont-ping-go')));
    expect(go().onPressed, isNull, reason: 'حقلٌ فارغ');
    await tester.enterText(find.byKey(const ValueKey('ont-ping-field')), '127.0.0.1');
    await tester.pump();
    expect(go().onPressed, isNull, reason: 'عنوانٌ لا يصلح هدفاً');
    await tester.enterText(find.byKey(const ValueKey('ont-ping-field')), '١٩٢٫٠٫٢٫١');
    await tester.pump();
    expect(tester.widget<TextField>(find.byKey(const ValueKey('ont-ping-field'))).controller!.text, '192.0.2.1');
    await tester.tap(find.byKey(const ValueKey('ont-ping-go')));
    await tester.pumpAndSettle();
    expect(sent.last, '0/0/6 #12 → 192.0.2.1');
    expect(_txt('لم تصل أيّ رسالة'), findsOneWidget);
    expect(_has('الإنترنت لا يصل'), findsNothing, reason: 'عنوانٌ كتبه الوكيل: لا حكم على الإنترنت');
    expect(_has('إلى 192.0.2.1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ping: الفشل بكلمة البدالة تحت الأزرار، والجهاز غير المتّصل بلا أزرار', (tester) async {
    HuaweiOntPing.debugPing = (slot, port, ont, ip) async => throw const HuaweiCliException('جهاز المشترك غير متّصل الآن');
    await pumpSheet(tester, withGateway());
    await tester.tap(find.byKey(const ValueKey('ont-ping-1.1.1.1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ont-ping-error')), findsOneWidget);
    expect(_txt('جهاز المشترك غير متّصل الآن'), findsOneWidget);
    await pumpSheet(tester, const HuaweiOntDetails(runState: 'offline'));
    expect(_txt('الجهاز غير متّصل الآن — لا يُرسل منه Ping'), findsOneWidget);
    expect(find.byKey(const ValueKey('ont-ping-8.8.8.8')), findsNothing);
    // البوّابة = عنوان الجهاز نفسه (البيانات الوهميّة) ⇒ لا تُعرض.
    await pumpSheet(tester, fixtureDetails());
    expect(find.byKey(const ValueKey('ont-ping-8.8.8.8')), findsOneWidget);
    expect(find.byKey(const ValueKey('ont-ping-gw')), findsNothing);
  });

  testWidgets('التفاصيل: جودة الليف بالحكم والأرقام — السيّئ بنصيحته، والسليم بلا نصيحة', (tester) async {
    await pumpSheet(
        tester,
        const HuaweiOntDetails(
            runState: 'online',
            lineQuality: HuaweiLineQuality(ontId: 12, berExp: -4, bipUp: 1497265, bipDown: 0, lofi: 541)));
    expect(_txt('جودة الليف'), findsOneWidget);
    expect(_txt('أخطاءٌ كثيرة في الليف'), findsOneWidget);
    expect(_has('افحص الموصلات'), findsOneWidget);
    // بكلام الوكيل (٢١ ديسمبر — المالك: «أخطاء الضوء للمشترك ما مفهومة»): لا 1E-4 ولا BIP ولا «الصاعد/النازل».
    expect(_txt('نسبة الأخطاء'), findsOneWidget);
    expect(_txt('خطأ واحد في كلّ عشرة آلاف'), findsOneWidget);
    expect(_has('1E-4'), findsNothing);
    expect(_txt('بياناتٌ وصلت تالفة'), findsOneWidget);
    expect(_txt('من جهازه إلى البدالة 1,497,265 · من البدالة إلى جهازه 0'), findsOneWidget);
    expect(_has('BIP'), findsNothing);
    expect(_txt('انقطاعاتٌ خاطفة'), findsOneWidget);
    expect(_txt('541 مرّة'), findsOneWidget);
    await pumpSheet(
        tester,
        const HuaweiOntDetails(
            runState: 'online', lineQuality: HuaweiLineQuality(ontId: 12, berExp: -9, bipUp: 6, bipDown: 0, lofi: 0)));
    expect(_txt('الليف سليم'), findsOneWidget);
    expect(_has('افحص الموصلات'), findsNothing);
    expect(_txt('انقطاعاتٌ خاطفة'), findsNothing);
    expect(_txt('خطأ واحد في كلّ مليار'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('جودة الليف للبدالة: صفٌّ تحت حالها ⇒ فحصٌ واحد ⇒ السيّئ بالاسم والإشارة ⇒ النقر يفتح تفاصيله، والنتيجة تبقى',
      (tester) async {
    HuaweiOltReads.debugOltState = () async => HuaweiOltCliState(readAt: DateTime.now());
    final scans = <Map<int, Set<int>>>[];
    HuaweiOltReads.debugFiberScan = (ports, onProgress) async {
      scans.add(ports);
      onProgress?.call(1, 1);
      return HuaweiFiberScan(
          byOnt: const {'0/6/12': HuaweiLineQuality(ontId: 12, berExp: -4, lofi: 3, bipUp: 1497265)},
          readAt: DateTime.now());
    };
    HuaweiOltReads.debugOntDetails = (slot, port, ont) async {
      detailCalls.add('0/$slot/$port #$ont');
      return const HuaweiOntDetails(runState: 'online');
    };
    await pumpPanel(tester, 99210, withCli: true);
    final row = find.byKey(const ValueKey('olt-fiber'));
    await tester.ensureVisible(row);
    expect(_txt('جودة الليف'), findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(scans, [
      {
        0: {6}
      }
    ], reason: 'منافذ المشتركين المتّصلين في اللقطة');
    expect(_txt('سيّئ 1'), findsOneWidget);
    expect(_txt('ضعيف 0'), findsOneWidget);
    expect(_txt('سليم 0'), findsOneWidget);
    final ont = find.byKey(const ValueKey('fiber-ont-GPON0/6:12'));
    expect(ont, findsOneWidget);
    expect(_has('مشترك تجريبي'), findsWidgets);
    expect(_has('خطأ واحد في كلّ عشرة آلاف · الضوء -19.1 dBm · انقطاعاتٌ خاطفة 3 مرّات'), findsOneWidget);
    expect(_has('BER'), findsNothing);
    await tester.tap(ont);
    await tester.pumpAndSettle();
    expect(detailCalls, ['0/0/6 #12']);
    Navigator.of(tester.element(find.byType(HuaweiOntDetailsSheet))).pop();
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(HuaweiFiberSheet))).pop();
    await tester.pumpAndSettle();
    expect(_txt('جودة الليف — 1 سيّئ · 0 ضعيف'), findsOneWidget);
    // إعادة الفتح بعد قليل: النتيجة المحفوظة بلا فحصٍ جديد.
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(scans, hasLength(1));
    await tester.tap(find.byKey(const ValueKey('fiber-rescan')));
    await tester.pumpAndSettle();
    expect(scans, hasLength(2), reason: '«افحص من جديد»');
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  VsolOnu powerOnu(int port, int id, String name, {bool online = false, String? cause = 'power', required DateTime at}) =>
      VsolOnu(
        ifIndex: (4194304000 + port * 256) * 256 + id,
        slot: 0,
        ponPort: port,
        onuId: id,
        online: online,
        technology: VsolPonTechnology.gpon,
        name: name,
        downCause: cause,
        lastDownAt: at,
      );

  testWidgets('انقطاع كهرباء منطقة: ثلاثةٌ انطفؤوا معاً ⇒ صفٌّ أحمر أوّل اللوحة ⇒ الورقة بالحدث ومشتركيه ⇒ النقر يفتح المشترك',
      (tester) async {
    HuaweiOltReads.debugOltState = () async => HuaweiOltCliState(readAt: DateTime.now());
    HuaweiOltReads.debugOntDetails = (slot, port, ont) async {
      detailCalls.add('0/$slot/$port #$ont');
      return const HuaweiOntDetails(runState: 'offline');
    };
    final t = DateTime.now().subtract(const Duration(minutes: 20));
    await pumpPanel(tester, 99211, withCli: true, extraOnus: [
      powerOnu(3, 1, 'مشترك أ', at: t),
      powerOnu(3, 2, 'مشترك ب', at: t.add(const Duration(seconds: 20))),
      powerOnu(5, 7, 'مشترك ج', at: t.add(const Duration(seconds: 70))),
      powerOnu(5, 8, 'مشترك د', online: true, at: t.add(const Duration(seconds: 90))),
      // الليف في اللحظة نفسها لا يُعدّ كهرباء.
      powerOnu(4, 9, 'مشترك هـ', cause: 'fiber', at: t.add(const Duration(seconds: 30))),
    ]);
    final row = find.byKey(const ValueKey('olt-power-now'));
    expect(row, findsOneWidget);
    expect(find.byKey(const ValueKey('olt-power-recent')), findsNothing);
    expect(_txt('انقطاع كهرباء الآن — 3 مشتركين بلا كهرباء'), findsOneWidget);
    expect(_has('على منفذين · ليس عطلاً في الشبكة'), findsOneWidget);
    // أوّل اللوحة: قبل إنذارات البدالة وما بعدها.
    expect(tester.getTopLeft(row).dy, lessThan(tester.getTopLeft(find.byKey(const ValueKey('olt-fiber'))).dy));
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(_txt('انقطاع الكهرباء الجماعيّ'), findsOneWidget);
    expect(_has('4 مشتركين · على منفذين'), findsOneWidget);
    expect(_txt('ما زال 3 مشتركين بلا كهرباء'), findsOneWidget);
    expect(_txt('GPON0/3 (2) · GPON0/5 (2)'), findsOneWidget);
    expect(find.byKey(const ValueKey('power-ont-GPON0/5:8')), findsOneWidget, reason: 'العائد في حدثه');
    expect(find.byKey(const ValueKey('power-ont-GPON0/4:9')), findsNothing, reason: 'الليف ليس كهرباء');
    await tester.tap(find.byKey(const ValueKey('power-ont-GPON0/3:1')));
    await tester.pumpAndSettle();
    expect(detailCalls, ['0/0/3 #1']);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('انقطاعٌ جماعيّ عاد قبل نصف ساعة: صفٌّ هادئ «عادوا كلّهم»؛ وما عاد قبل خمس ساعات لا صفّ له', (tester) async {
    HuaweiOltReads.debugOltState = () async => HuaweiOltCliState(readAt: DateTime.now());
    final t = DateTime.now().subtract(const Duration(minutes: 30));
    await pumpPanel(tester, 99212, withCli: true, extraOnus: [
      for (var i = 0; i < 3; i++) powerOnu(2, i, 'مشترك $i', online: true, at: t.add(Duration(seconds: 10 * i))),
    ]);
    expect(find.byKey(const ValueKey('olt-power-now')), findsNothing);
    expect(find.byKey(const ValueKey('olt-power-recent')), findsOneWidget);
    expect(_txt('انقطاع كهرباء جماعيّ — 3 مشتركين'), findsOneWidget);
    expect(_has('على المنفذ GPON0/2 · عادوا كلّهم'), findsOneWidget);
    await finish(tester);
    final old = DateTime.now().subtract(const Duration(hours: 5));
    await pumpPanel(tester, 99213, withCli: true, extraOnus: [
      for (var i = 0; i < 3; i++) powerOnu(2, i, 'مشترك $i', online: true, at: old.add(Duration(seconds: 10 * i))),
    ]);
    expect(find.byKey(const ValueKey('olt-power-recent')), findsNothing);
    await finish(tester);
  });
}
