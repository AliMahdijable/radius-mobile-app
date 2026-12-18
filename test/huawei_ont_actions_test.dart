import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/bdcom_epon.dart';
import 'package:rad_mysvcs/api/huawei_cli.dart';
import 'package:rad_mysvcs/api/huawei_cli_reads.dart';
import 'package:rad_mysvcs/api/olt_profile.dart';
import 'package:rad_mysvcs/api/vsol_olt_api.dart';
import 'package:rad_mysvcs/models/network_device.dart';
import 'package:rad_mysvcs/screens/network_devices/widgets/vsol_live_panel.dart';
import 'package:rad_mysvcs/services/device_stats_cache.dart';
import 'package:rad_mysvcs/theme/typography.dart';

import 'support/app_fonts.dart';

/// أوامر الـONT من لوحة أولت هواوي (١٨ ديسمبر): زرٌّ في صفّ كلّ ONT ⇒ ورقةٌ بالأوامر الثلاثة ⇒ تأكيد ⇒ الأمر نفسه للـONT نفسها
/// (لوحة/منفذ/رقم من المفتاح). بلا «دخول الأوامر» في بيانات الجهاز ⇒ تنبيهٌ ولا أمر. الإلغاء لا يرسل شيئاً.
void main() {
  setUpAll(loadAppFonts);

  final sent = <String>[];
  var saves = 0;
  setUp(() {
    sent.clear();
    HuaweiOntCommand.debugRun = (action, slot, port, ont) async => sent.add('$action 0/$slot/$port #$ont');
    // حال البدالة (سطر الأوامر) تُقرأ مع فتح اللوحة — هنا بلا جلسةٍ حقيقيّة.
    VsolLivePanel.debugResetCli();
    HuaweiOltReads.debugOltState = () async => HuaweiOltCliState(readAt: DateTime.now());
    saves = 0;
    HuaweiOltSave.debugSave = () async {
      saves++;
      return HuaweiSaveResult.saved;
    };
  });
  tearDown(() {
    HuaweiOntCommand.debugRun = null;
    HuaweiOltReads.debugOltState = null;
    HuaweiOltSave.debugSave = null;
  });

  Future<void> pumpPanel(WidgetTester tester, int id,
      {required bool withCli, Size size = const Size(390, 1400), double textScale = 1}) async {
    final old = List<Interceptor>.of(ApiClient.dio.interceptors);
    ApiClient.dio.interceptors.clear();
    ApiClient.dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      if (o.path.contains('/credentials')) {
        h.resolve(Response(requestOptions: o, statusCode: 200, data: <String, dynamic>{
          'success': true,
          'credentials': <String, dynamic>{
            'community': 'fixture',
            if (withCli) ...{'cli_user': 'root', 'cli_pass': 'x'},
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
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final profile = OltProfile.resolve(OltProfile.fromRecord(brand: 'huawei', model: 'MA5608T'),
        sysObjectId: '1.3.6.1.4.1.2011.2.248', sysDescr: 'Huawei Integrated Access Software');
    const pon = 4194305536; // GPON 0/0/6
    final stats = VsolOltStats(
      sysDescr: 'Huawei Integrated Access Software',
      profile: profile,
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
    await tester.pump(const Duration(milliseconds: 200));
  }

  Future<void> choose(WidgetTester tester, String key) async {
    final btn = find.byKey(const ValueKey('ont-actions-GPON0/6:12'));
    await tester.ensureVisible(btn);
    await tester.tap(btn);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  }

  testWidgets('إعادة التشغيل: ورقة ⇒ تأكيد ⇒ الأمر للـONT نفسها ⇒ رسالة', (tester) async {
    await pumpPanel(tester, 99101, withCli: true);
    expect(tester.takeException(), isNull);
    await choose(tester, 'ont-reboot');
    expect(find.text('إعادة تشغيل الـONT؟'), findsOneWidget);
    expect(find.textContaining('مشترك تجريبي'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('ont-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(sent, ['reset 0/0/6 #12']);
    expect(find.textContaining('أُرسل أمر إعادة التشغيل'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('التعطيل ثمّ التشغيل: كلٌّ بأمره', (tester) async {
    await pumpPanel(tester, 99102, withCli: true);
    await choose(tester, 'ont-deactivate');
    expect(find.text('تعطيل الـONT؟'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ont-confirm')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(sent, ['deactivate 0/0/6 #12']);
    await tester.pump(const Duration(seconds: 5));
    await choose(tester, 'ont-activate');
    await tester.tap(find.byKey(const ValueKey('ont-confirm')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(sent, ['deactivate 0/0/6 #12', 'activate 0/0/6 #12']);
    await tester.pump(const Duration(milliseconds: 300));
    expect(saves, greaterThanOrEqualTo(1), reason: 'التعطيل والتشغيل يُكتبان في الإعداد ⇒ يُحفظان');
    await finish(tester);
  });

  testWidgets('بلا «دخول الأوامر» ⇒ تنبيهٌ ولا أمر؛ والإلغاء لا يرسل شيئاً', (tester) async {
    await pumpPanel(tester, 99103, withCli: false);
    await choose(tester, 'ont-reboot');
    await tester.tap(find.byKey(const ValueKey('ont-confirm')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(sent, isEmpty);
    expect(find.textContaining('دخول الأوامر'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await choose(tester, 'ont-deactivate');
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    await finish(tester);
  });

  // ١٨ ديسمبر (وجدتها جلسة صور النشر): الورقة كانت عموداً بلا تمرير، وحدّها 9/16 من الشاشة ⇒ فاضت 206 بكسل على آيفون
  // 430×932 وانقطعت «التعطيل/التشغيل/الحذف». الاختبارات أعلاه بشاشةٍ طولها 1400 فلم يظهر.
  for (final (w, h, scale) in const [
    (430.0, 932.0, 1.0),
    (390.0, 844.0, 1.0),
    (375.0, 667.0, 1.0),
    (390.0, 844.0, 1.2)
  ]) {
    testWidgets('ورقة الأوامر على ${w.toInt()}×${h.toInt()} بخطّ ×$scale: بلا فيض، وآخر أمرٍ يُوصَل إليه ويعمل',
        (tester) async {
      await pumpPanel(tester, 99104 + w.toInt() + (scale * 10).toInt(),
          withCli: true, size: Size(w, h), textScale: scale);
      final btn = find.byKey(const ValueKey('ont-actions-GPON0/6:12'));
      await tester.ensureVisible(btn);
      await tester.pumpAndSettle();
      await tester.tap(btn);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'لا فيض في الورقة');
      expect(find.byKey(const ValueKey('ont-details')).hitTestable(), findsOneWidget, reason: 'أوّل أمرٍ ظاهر');
      final last = find.byKey(const ValueKey('ont-delete'));
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(last.hitTestable(), findsOneWidget, reason: 'آخر أمرٍ يُنقر');
      final r = tester.getRect(last);
      expect(r.bottom, lessThanOrEqualTo(h));
      final act = find.byKey(const ValueKey('ont-activate'));
      await tester.ensureVisible(act);
      await tester.pumpAndSettle();
      await tester.tap(act);
      await tester.pumpAndSettle();
      expect(find.text('تشغيل الـONT؟'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ont-confirm')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(sent, ['activate 0/0/6 #12']);
      await finish(tester);
    });
  }
}
