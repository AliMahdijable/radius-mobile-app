import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/bdcom_epon.dart';
import 'package:rad_mysvcs/api/huawei_cli.dart';
import 'package:rad_mysvcs/api/huawei_cli_reads.dart';
import 'package:rad_mysvcs/api/huawei_ont_admin.dart';
import 'package:rad_mysvcs/api/huawei_ont_rename.dart';
import 'package:rad_mysvcs/api/olt_profile.dart';
import 'package:rad_mysvcs/api/vsol_olt_api.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/huawei_ont_admin_ui.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/vsol_live_panel.dart';
import 'package:rad_mysvcs/services/device_stats_cache.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/theme/typography.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_fonts.dart';

String _plain(String s) => s.replaceAll(RegExp('[\u2066-\u2069]'), '');
String? _of(Widget w) => switch (w) {
      Text() => _plain(w.data ?? w.textSpan?.toPlainText() ?? ''),
      _ => null,
    };
Finder _txt(String t) => find.byWidgetPredicate((w) => _of(w) == t, description: 'نصّ «$t»');
Finder _has(String t) => find.byWidgetPredicate((w) => _of(w)?.contains(t) ?? false, description: 'نصٌّ فيه «$t»');

/// بدالةٌ في الذاكرة لعدّة ONT: تطبّق أوامر الإضافة والمنافذ والخدمة والحذف وتطبع الإعداد كما يطبعه الجهاز.
class _Olt {
  final onts = <(int, int), HuaweiOntConfig>{};
  final sent = <List<String>>[];
  int _next = 300;

  void put(HuaweiOntConfig c) => onts[(c.port, c.ontId)] = c;

  Future<void> send(List<String> cmds) async {
    sent.add(cmds);
    for (final c in cmds) {
      final add = RegExp(r'^ont add (\d+) (\d+) sn-auth (\S+) omci ont-lineprofile-id (\d+) ont-srvprofile-id (\d+)').firstMatch(c);
      if (add != null) {
        final k = (int.parse(add.group(1)!), int.parse(add.group(2)!));
        onts[k] = HuaweiOntConfig(
            slot: 0, port: k.$1, ontId: k.$2, sn: add.group(3)!, lineProfileId: 100, srvProfileId: 100);
        continue;
      }
      final nv = RegExp(r'^ont port native-vlan (\d+) (\d+) eth (\d+) vlan (\d+) priority (\d+)$').firstMatch(c);
      if (nv != null) {
        final k = (int.parse(nv.group(1)!), int.parse(nv.group(2)!));
        final o = onts[k]!;
        onts[k] = _with(o, natives: [
          ...o.nativeVlans,
          HuaweiNativeVlan(eth: int.parse(nv.group(3)!), vlan: int.parse(nv.group(4)!), priority: int.parse(nv.group(5)!)),
        ]);
        continue;
      }
      final sp = RegExp(r'^service-port(?: (\d+))? vlan (\d+) gpon 0/(\d+)/(\d+) ont (\d+) gemport (\d+) multi-service user-vlan (\d+) '
              r'tag-transform translate inbound traffic-table index (\d+) outbound traffic-table index (\d+)$')
          .firstMatch(c);
      if (sp != null) {
        final k = (int.parse(sp.group(4)!), int.parse(sp.group(5)!));
        final o = onts[k]!;
        onts[k] = _with(o, services: [
          ...o.servicePorts,
          HuaweiServicePort(
              index: sp.group(1) != null ? int.parse(sp.group(1)!) : _next++,
              vlan: int.parse(sp.group(2)!),
              slot: 0,
              port: k.$1,
              ontId: k.$2,
              gem: int.parse(sp.group(6)!),
              userVlan: int.parse(sp.group(7)!),
              inTable: int.parse(sp.group(8)!),
              outTable: int.parse(sp.group(9)!)),
        ]);
        continue;
      }
      final undo = RegExp(r'^undo service-port (\d+)$').firstMatch(c);
      if (undo != null) {
        final i = int.parse(undo.group(1)!);
        for (final k in onts.keys.toList()) {
          final o = onts[k]!;
          onts[k] = _with(o, services: [for (final s in o.servicePorts) if (s.index != i) s]);
        }
        continue;
      }
      final del = RegExp(r'^ont delete (\d+) (\d+)$').firstMatch(c);
      if (del != null) onts.remove((int.parse(del.group(1)!), int.parse(del.group(2)!)));
      final swap = RegExp(r'^ont modify (\d+) (\d+) sn (\S+)$').firstMatch(c);
      if (swap != null) {
        final k = (int.parse(swap.group(1)!), int.parse(swap.group(2)!));
        final o = onts[k]!;
        onts[k] = HuaweiOntConfig(
            slot: 0,
            port: o.port,
            ontId: o.ontId,
            sn: swap.group(3)!,
            lineProfileId: o.lineProfileId,
            srvProfileId: o.srvProfileId,
            nativeVlans: o.nativeVlans,
            servicePorts: o.servicePorts);
      }
    }
  }

  HuaweiOntConfig _with(HuaweiOntConfig o, {List<HuaweiNativeVlan>? natives, List<HuaweiServicePort>? services}) =>
      HuaweiOntConfig(
          slot: o.slot,
          port: o.port,
          ontId: o.ontId,
          sn: o.sn,
          lineProfileId: o.lineProfileId,
          srvProfileId: o.srvProfileId,
          desc: o.desc,
          nativeVlans: natives ?? o.nativeVlans,
          servicePorts: services ?? o.servicePorts);

  Future<String> dump(int slot, int port, int ontId) async {
    final o = onts[(port, ontId)];
    if (o == null) return '#\nreturn';
    return [
      '#',
      ' interface gpon 0/$slot',
      ' ont add $port $ontId sn-auth "${o.sn}" omci ont-lineprofile-id ${o.lineProfileId} ont-srvprofile-id ${o.srvProfileId}'
          '${o.desc != null ? ' desc "${o.desc}"' : ''}',
      for (final n in o.nativeVlans) ' ont port native-vlan $port $ontId eth ${n.eth} vlan ${n.vlan} priority ${n.priority}',
      '#',
      for (final s in o.servicePorts) ' ${s.command()}',
      '#',
      'return',
    ].join('\n');
  }
}

void main() {
  setUpAll(loadAppFonts);
  late HuaweiOntConfig template;
  setUpAll(() {
    final fx = jsonDecode(File('test/fixtures/huawei_cli_reads_r017.json').readAsStringSync()) as Map<String, dynamic>;
    template = HuaweiOntConfig.parse(fx['ontconfig'] as String, slot: 0, port: 2, ontId: 2)!;
  });

  late _Olt olt;
  final renamed = <String>[];
  var saves = 0;
  final setBytes = <(int, List<int>)>[];
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    VsolLivePanel.debugResetCli();
    olt = _Olt();
    renamed.clear();
    setBytes.clear();
    HuaweiOntAdmin.debugDump = olt.dump;
    HuaweiOntAdmin.debugSend = olt.send;
    HuaweiOntAdmin.debugDescHex = (key) async => utf8.encode(' مشترك متروك B1-3').map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    HuaweiOntAdmin.retryPause = Duration.zero;
    HuaweiOntRename.debugRename = (slot, port, ont, name) async {
      renamed.add('0/$slot/$port #$ont «$name»');
      return HuaweiRenameVia.snmp;
    };
    HuaweiOntRename.debugSetBytes = (key, bytes) async => setBytes.add((key, bytes));
    saves = 0;
    HuaweiOltSave.debugSave = () async {
      saves++;
      return HuaweiSaveResult.saved;
    };
  });
  tearDown(() {
    HuaweiOltReads.debugOltState = null;
    HuaweiOltReads.debugMacScan = null;
    HuaweiMacCache.debugReset();
    HuaweiOntAdmin.debugDump = null;
    HuaweiOntAdmin.debugSend = null;
    HuaweiOntAdmin.debugDescHex = null;
    HuaweiOntAdmin.retryPause = const Duration(seconds: 3);
    HuaweiOntRename.debugRename = null;
    HuaweiOntRename.debugSetBytes = null;
    HuaweiOltSave.debugSave = null;
  });

  const pon = 4194305536; // GPON 0/0/6
  VsolOnu onu(int id, {required bool online, String? name, DateTime? down, String? cause}) => VsolOnu(
        ifIndex: pon * 256 + id,
        slot: 0,
        ponPort: 6,
        onuId: id,
        online: online,
        technology: VsolPonTechnology.gpon,
        name: name,
        serial: '48575443000000${id.toString().padLeft(2, '0')}',
        reading: online ? const BdcomOnuReading(rxDbm: -19.1) : null,
        readingAt: DateTime.now(),
        lastDownAt: down,
        downCause: cause,
      );

  Future<void> settle(WidgetTester tester, [int frames = 12]) async {
    for (var i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpPanel(WidgetTester tester, int id,
      {HuaweiOltCliState? cli,
      bool cliCreds = true,
      Future<HuaweiOltCliState> Function()? state,
      List<VsolOnu> extra = const []}) async {
    HuaweiOltReads.debugOltState = state ?? () async => cli ?? HuaweiOltCliState(readAt: DateTime.now());
    final old = List<Interceptor>.of(ApiClient.dio.interceptors);
    ApiClient.dio.interceptors.clear();
    ApiClient.dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      if (o.path.contains('/credentials')) {
        h.resolve(Response(requestOptions: o, statusCode: 200, data: <String, dynamic>{
          'success': true,
          'credentials': <String, dynamic>{'community': 'fixture', if (cliCreds) 'cli_user': 'root', if (cliCreds) 'cli_pass': 'x'},
        }));
      } else {
        h.reject(DioException(requestOptions: o, error: 'offline fixture'));
      }
    }));
    addTearDown(() {
      ApiClient.dio.interceptors.clear(keepImplyContentTypeInterceptor: false);
      ApiClient.dio.interceptors.addAll(old);
    });
    tester.view.physicalSize = const Size(390 * 3, 1800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final profile = OltProfile.resolve(OltProfile.fromRecord(brand: 'huawei', model: 'MA5608T'),
        sysObjectId: '1.3.6.1.4.1.2011.2.248', sysDescr: 'Huawei Integrated Access Software');
    final stats = VsolOltStats(
      sysDescr: 'Huawei Integrated Access Software',
      profile: profile,
      uptime: const Duration(days: 98),
      chassis: const BdcomChassis(cpuPct: 22, ramPct: 35, powerW: 144, boards: [
        OltBoard(slot: 4, name: 'H801MPWC', online: true, powerW: 3),
      ]),
      ponPorts: const [
        VsolPonPort(
            index: pon, slot: 0, port: 6, up: true, rxBytes: 0, txBytes: 0, onuTotal: 3, onuOnline: 1,
            technology: VsolPonTechnology.gpon),
      ],
      onus: [
        onu(12, online: true, name: 'مشترك تجريبي'),
        onu(13, online: false, name: 'مشترك متروك', down: DateTime.now().subtract(const Duration(days: 40)), cause: 'power'),
        onu(14, online: false, name: 'لم يُركَّب'),
        ...extra,
      ],
    );
    DeviceStatsCache.instance.putRaw(id, stats);
    // عدّاداتٌ تتحرّك كالجهاز: بلا معدّلٍ تعيد اللوحة القراءة فوراً (فاصل صفر) — وفي ساعة الفحص الوهميّة حلقةٌ لا تنتهي.
    var n = 0;
    VsolOltApi.debugFetch = () async {
      n++;
      final now = DateTime.now();
      return stats.copyWith(
        rxAt: now,
        txAt: now,
        ponPorts: [for (final p in stats.ponPorts) p.withBytes(1000 * n, 2000 * n)],
      );
    };
    addTearDown(() => VsolOltApi.debugFetch = null);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: AppType.family),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: SingleChildScrollView(
            child: VsolLivePanel(
              device: NetworkDevice(
                  id: id, adminId: 'fixture', name: 'Huawei OLT', type: 'other', brand: 'huawei', model: 'MA5608T',
                  ip: '10.255.255.1', port: 161, apiPort: 161, protocol: 'snmp', lastStatus: 'online',
                  createdAt: DateTime.utc(2026)),
            ),
          ),
        ),
      ),
    ));
    await settle(tester, 6);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final f = find.byKey(ValueKey(key));
    await tester.ensureVisible(f);
    await tester.tap(f);
    await settle(tester);
  }

  testWidgets('المتروكة: المفصول منذ ٤٠ يوماً والذي لم يتّصل قطّ — ثمّ الحذف بتأكيدين، فنسخةٌ في «المحذوفة مؤخّراً»، فالإرجاع كما كان',
      (tester) async {
    olt.put(template.retarget(slot: 0, port: 6, ontId: 13, sn: '4857544300000013'));
    final withIndex = olt.onts[(6, 13)]!;
    olt.put(HuaweiOntConfig(
        slot: 0, port: 6, ontId: 13, sn: withIndex.sn, lineProfileId: 100, srvProfileId: 100,
        nativeVlans: withIndex.nativeVlans,
        servicePorts: [for (final s in withIndex.servicePorts) s.retarget(slot: 0, port: 6, ontId: 13, index: 77)]));
    await pumpPanel(tester, 99301);
    expect(_txt('أجهزة متروكة (2)'), findsOneWidget);
    await tapKey(tester, 'olt-abandoned');
    expect(_has('لم يتّصل منذ تشغيل البدالة (98 يوماً)'), findsOneWidget);
    expect(_has('مفصولٌ منذ 40 يوماً'), findsOneWidget);
    double top(String l) => tester.getTopLeft(find.byKey(ValueKey('abandoned-$l'))).dy;
    expect(top('GPON0/6:14'), lessThan(top('GPON0/6:13')), reason: 'الأقدم أوّلاً: لم يتّصل قطّ');

    await tester.tap(find.byKey(const ValueKey('abandoned-delete-GPON0/6:13')));
    await settle(tester);
    expect(_has('حذف «مشترك متروك» من البدالة؟'), findsOneWidget);
    expect(_has('تُحفظ نسخةٌ كاملة'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ont-delete-next')));
    await settle(tester);
    expect(_txt('تأكيدٌ أخير'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ont-delete-confirm')));
    await settle(tester, 20);
    expect(olt.sent.last, ['config', 'undo service-port 77', 'interface gpon 0/0', 'ont delete 6 13', 'quit']);
    expect(olt.onts.containsKey((6, 13)), isFalse);
    expect(_has('حُذف «مشترك متروك» — نسخته محفوظة'), findsOneWidget);
    expect(saves, 1, reason: 'الحذف يُحفظ في البدالة');
    expect(_txt('المحذوفة مؤخّراً (1)'), findsOneWidget);
    expect((await HuaweiOntBackups.list(99301)).single.config.servicePorts.single.index, 77);

    await tapKey(tester, 'olt-deleted');
    await tester.tap(find.byKey(const ValueKey('deleted-restore-GPON0/6:13')));
    await settle(tester, 20);
    final back = olt.onts[(6, 13)]!;
    expect(back.sn, '4857544300000013');
    expect(back.servicePorts.single.index, 77, reason: 'الخدمة برقمها');
    expect(back.nativeVlans, hasLength(7));
    expect(setBytes.single.$2, utf8.encode(' مشترك متروك B1-3'), reason: 'الاسم ببايتاته كما كان (مسافة البداية)');
    expect(await HuaweiOntBackups.list(99301), isEmpty);
    expect(saves, 2, reason: 'والإرجاع كذلك');
    await finish(tester);
  });

  testWidgets('تبديل الجهاز: SN غير صالح يعطّل «تبديل»، وجهازٌ ظاهرٌ على المنفذ يُختار بلمسة، ثمّ الأمر للـONT نفسها', (tester) async {
    olt.put(template.retarget(slot: 0, port: 6, ontId: 12, sn: '4857544300000012'));
    await pumpPanel(tester, 99302,
        cli: HuaweiOltCliState(
            autofind: [HuaweiAutofind(slot: 0, port: 6, sn: '48575443A1B2C3D4', equipment: '342R', foundAt: DateTime.now())],
            readAt: DateTime.now()));
    await tapKey(tester, 'ont-actions-GPON0/6:12');
    await tester.tap(find.byKey(const ValueKey('ont-swap-sn')));
    await settle(tester);
    FilledButton save() => tester.widget<FilledButton>(find.byKey(const ValueKey('sn-save')));
    await tester.enterText(find.byKey(const ValueKey('sn-field')), 'nope');
    await tester.pump();
    expect(save().onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('sn-found-48575443A1B2C3D4')));
    await tester.pump();
    expect(save().onPressed, isNotNull);
    await tester.tap(find.byKey(const ValueKey('sn-save')));
    await settle(tester, 20);
    expect(olt.sent.single, ['config', 'interface gpon 0/0', 'ont modify 6 12 sn 48575443A1B2C3D4', 'quit']);
    expect(saves, 1);
    await finish(tester);
  });

  testWidgets('الإضافة من «الأجهزة الجديدة»: أوّل رقمٍ حرّ وقالب جارٍ متّصل، والاسم العربيّ بالـSNMP بعدها', (tester) async {
    olt.put(template.retarget(slot: 0, port: 6, ontId: 12, sn: '4857544300000012'));
    final withIndex = olt.onts[(6, 12)]!;
    olt.put(HuaweiOntConfig(
        slot: 0, port: 6, ontId: 12, sn: withIndex.sn, lineProfileId: 100, srvProfileId: 100,
        nativeVlans: withIndex.nativeVlans,
        servicePorts: [for (final s in withIndex.servicePorts) s.retarget(slot: 0, port: 6, ontId: 12, index: 46)]));
    await pumpPanel(tester, 99303,
        cli: HuaweiOltCliState(
            autofind: [HuaweiAutofind(slot: 0, port: 6, sn: '48575443A1B2C3D4', equipment: '342R', foundAt: DateTime.now())],
            readAt: DateTime.now()));
    await tapKey(tester, 'olt-autofind');
    await tester.tap(find.byKey(const ValueKey('autofind-add-48575443A1B2C3D4')));
    await settle(tester, 20);
    expect(_txt('إضافة جهاز جديد'), findsOneWidget);
    expect(_has('على المنفذ GPON0/6 برقم 0'), findsOneWidget, reason: 'أوّل رقمٍ حرّ على المنفذ (12 و13 و14 مشغولة)');
    // بكلام الوكيل: من أيّ جارٍ يأخذ إعداده — والأرقام للفنّي في سطرٍ خافت.
    expect(_has('يأخذ إعداد جاره «مشترك تجريبي» على المنفذ نفسه'), findsOneWidget);
    expect(_has('للفنّي: GPON0/6:12 · الملفّان 100/100 · VLAN 10'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('add-name-field')), 'مشترك جديد B9-9');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('add-save')));
    await settle(tester, 25);
    final added = olt.onts[(6, 0)]!;
    expect(added.sn, '48575443A1B2C3D4');
    expect(added.nativeVlans, hasLength(7));
    expect(added.servicePorts.single.userVlan, 10);
    expect(olt.sent.last.where((c) => c.startsWith('ont add')).single,
        'ont add 6 0 sn-auth 48575443A1B2C3D4 omci ont-lineprofile-id 100 ont-srvprofile-id 100',
        reason: 'العربيّ لا يدخل سطر الأوامر');
    expect(renamed, ['0/0/6 #0 «مشترك جديد B9-9»']);
    expect(saves, 1);
    await finish(tester);
  });

  testWidgets('الأجهزة خلف كلّ ONT من سطر الأوامر (٢١ ديسمبر — المالك: «الأجهزة خلف التحويلة… ممكن»): منافذ المتّصلين وحدها، والقائمة تحت الصفّ',
      (tester) async {
    final asked = <Map<int, Set<int>>>[];
    HuaweiOltReads.debugMacScan = (ports) async {
      asked.add(ports);
      return HuaweiMacScan(
          byOnt: const {'0/6/12': ['AA:BB:CC:00:00:01', 'AA:BB:CC:00:00:02']}, readAt: DateTime.now(), ports: ports);
    };
    // جهازٌ مفصول على منفذٍ آخر (GPON 0/0/7) ⇒ منفذه لا يُسأل
    await pumpPanel(tester, 99320, extra: [
      const VsolOnu(
          ifIndex: (4194304000 + 7 * 256) * 256 + 1,
          slot: 0,
          ponPort: 7,
          onuId: 1,
          online: false,
          technology: VsolPonTechnology.gpon),
    ]);
    await settle(tester, 10);
    expect(asked, [
      {
        0: {6}
      }
    ], reason: 'منفذ المتّصل وحده، بجلسةٍ واحدة');
    expect(_txt('أجهزة خلف الـONU\u200F (2)'), findsOneWidget, reason: 'قائمة المشترك 12 بعددها');
    expect(_has('جارٍ قراءة أجهزة خلف الـONU'), findsNothing);
    await finish(tester);
  });

  testWidgets('سطر الأوامر مرفوض (يوزر خاطئ) ⇒ لا جلسة لماكات الأجهزة أيضاً', (tester) async {
    final asked = <Map<int, Set<int>>>[];
    HuaweiOltReads.debugMacScan = (ports) async {
      asked.add(ports);
      return HuaweiMacScan(byOnt: const {}, readAt: DateTime.now(), ports: ports);
    };
    await pumpPanel(tester, 99322, state: () async => throw const HuaweiCliException('رُفض الدخول: يوزر أو باسورد خاطئ'));
    await settle(tester, 20);
    expect(asked, isEmpty);
    await finish(tester);
  });

  group('«إضافة جهاز جديد» (٢١ ديسمبر — المالك: «طريقة الاضافة كيف … يعني ont جديد»)', () {
    void neighbour() {
      olt.put(template.retarget(slot: 0, port: 6, ontId: 12, sn: '4857544300000012'));
      final withIndex = olt.onts[(6, 12)]!;
      olt.put(HuaweiOntConfig(
          slot: 0, port: 6, ontId: 12, sn: withIndex.sn, lineProfileId: 100, srvProfileId: 100,
          nativeVlans: withIndex.nativeVlans,
          servicePorts: [for (final s in withIndex.servicePorts) s.retarget(slot: 0, port: 6, ontId: 12, index: 46)]));
    }

    testWidgets('ظاهرٌ دائماً: يبحث في البدالة الآن ويُضيف ما وجد — لا ينتظر دورة الخمس دقائق', (tester) async {
      neighbour();
      await pumpPanel(tester, 99310);
      expect(_txt('إضافة جهاز جديد'), findsOneWidget, reason: 'لا جهاز ينتظر — والطريق ظاهر');
      var searches = 0;
      HuaweiOltReads.debugOltState = () async {
        searches++;
        return HuaweiOltCliState(
            autofind: [HuaweiAutofind(slot: 0, port: 6, sn: '48575443A1B2C3D4', equipment: '342R', foundAt: DateTime.now())],
            readAt: DateTime.now());
      };
      await tapKey(tester, 'olt-autofind');
      expect(searches, 1, reason: 'فُتحت فارغةً ⇒ بحثٌ الآن');
      await tester.tap(find.byKey(const ValueKey('autofind-add-48575443A1B2C3D4')));
      await settle(tester, 20);
      expect(_has('يأخذ إعداد جاره «مشترك تجريبي» على المنفذ نفسه'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('add-save')));
      await settle(tester, 25);
      expect(olt.onts[(6, 0)]?.sn, '48575443A1B2C3D4');
      await finish(tester);
    });

    testWidgets('لم يظهر جهاز ⇒ يقول ما يفعله الوكيل، و«ابحث من جديد» يجده — وصفّ البدالة يتحدّث', (tester) async {
      await pumpPanel(tester, 99311);
      var found = false;
      HuaweiOltReads.debugOltState = () async => HuaweiOltCliState(
          autofind: found
              ? [HuaweiAutofind(slot: 0, port: 6, sn: '48575443A1B2C3D5', equipment: '120C', foundAt: DateTime.now())]
              : const [],
          readAt: DateTime.now());
      await tapKey(tester, 'olt-autofind');
      expect(find.byKey(const ValueKey('autofind-none')), findsOneWidget);
      expect(find.byKey(const ValueKey('autofind-add-48575443A1B2C3D5')), findsNothing);
      found = true;
      await tester.tap(find.byKey(const ValueKey('autofind-search')));
      await settle(tester);
      expect(find.byKey(const ValueKey('autofind-none')), findsNothing);
      expect(find.byKey(const ValueKey('autofind-add-48575443A1B2C3D5')), findsOneWidget);
      Navigator.of(tester.element(find.byKey(const ValueKey('autofind-search')))).pop();
      await settle(tester);
      expect(_txt('أجهزة جديدة تنتظر الإضافة (1)'), findsOneWidget, reason: 'البحث حدّث حال البدالة المعروض');
      await finish(tester);
    });

    testWidgets('بلا يوزر «دخول الأوامر»: الطريق ظاهر، والبحث يقول ما ينقص', (tester) async {
      await pumpPanel(tester, 99312, cliCreds: false);
      await tapKey(tester, 'olt-autofind');
      expect(find.byKey(const ValueKey('autofind-error')), findsOneWidget);
      expect(_has('يحتاج يوزر وباسورد «دخول الأوامر»'), findsWidgets);
      await finish(tester);
    });

    testWidgets('موظّفٌ بلا «إدارة الأجهزة»: لا «إضافة جهاز جديد»', (tester) async {
      PermissionsService.debugSet(isEmployee: true, permissions: const {'devices.view': true});
      addTearDown(PermissionsService.debugReset);
      await pumpPanel(tester, 99313);
      expect(find.byKey(const ValueKey('olt-autofind')), findsNothing);
      await finish(tester);
    });
  });

  testWidgets('«حفظ إعداد البدالة»: يدويّاً من حال البدالة، ورسالة النتيجة', (tester) async {
    await pumpPanel(tester, 99304);
    expect(_txt('حفظ إعداد البدالة'), findsOneWidget);
    await tapKey(tester, 'olt-save');
    expect(saves, 1);
    expect(_has('حُفظ إعداد البدالة — يبقى بعد إعادة تشغيلها'), findsOneWidget);
    await finish(tester);
  });

  test('المتروكة: العتبة والترتيب، والمتّصل والمفصول حديثاً خارجها', () {
    final now = DateTime(2026, 12, 18);
    VsolOnu o(int id, {required bool online, DateTime? down, String? cause}) => VsolOnu(
        ifIndex: id, slot: 0, ponPort: 6, onuId: id, online: online, technology: VsolPonTechnology.gpon,
        lastDownAt: down, downCause: cause);
    final items = [
      o(1, online: false, down: now.subtract(const Duration(days: 45)), cause: 'power'),
      o(2, online: false, down: now.subtract(const Duration(days: 3)), cause: 'fiber'),
      o(3, online: false),
      o(4, online: true),
    ];
    final got = HuaweiAdminUi.abandoned(items, oltUptime: const Duration(days: 98), now: now);
    expect(got.map((a) => (a.onu.label, a.days)).toList(), [('GPON0/6:3', null), ('GPON0/6:1', 45)]);
    expect(HuaweiAdminUi.abandoned(items, oltUptime: const Duration(days: 10), now: now).map((a) => a.onu.label),
        ['GPON0/6:1'], reason: 'بدالةٌ شُغّلت قبل ١٠ أيّام: «لم يتّصل» لا يعني متروكاً');
  });
}
