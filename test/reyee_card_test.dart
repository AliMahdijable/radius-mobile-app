// كرت راوتر Ruijie Reyee (٢١ ديسمبر ٢٠٢٦): التسمية بالطراز، المتّصلون بإشارة كلّ جهاز ونطاقه، لا رقم مختلق للطُّرز القديمة، وسطر
// «لا يعطيها لحظيّاً» — بلقطات الطُّرز الحقيقيّة (بقيمٍ وهميّة). في ملفٍّ مستقلّ: testWidgets تحجب HTTP الحقيقيّ عن بقيّة الاختبارات.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/core/net/reyee_service.dart';
import 'package:rad_mysvcs/models/device_health.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/device_probe_card.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/router_wifi_panel.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_traffic_chart.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/reyee_fixtures.dart';
import 'support/reyee_wifi_fixtures.dart';
import 'visual_perm/visual_perm_harness.dart';

UbiquitiStatus _status(ReyeeFixture f) => ReyeeParse.status(f.modules, baseUrl: 'http://h')!;

void main() {
  group('الكرت', () {
    setUpAll(visualSetUpAll);

    Future<void> pumpCard(WidgetTester t, UbiquitiStatus u, VisualDevice dev, {double scale = 1.0}) async {
      await visualSetUp(s1bSasOwner);
      final snap = DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: '10.66.12.41', ubnt: u);
      SharedPreferences.setMockInitialValues({
        'device_probe.cache.v1': jsonEncode({
          '10.66.12.41': {'at': DateTime.now().toIso8601String(), 'snap': snap.toJson()},
        }),
      });
      await DeviceProbeApi.clearAllCaches();
      await DeviceProbeApi.hydrateFromPrefs();
      DeviceProbeApi.debugRunProbe = (_) async => snap;
      DeviceProbeApi.debugReach = (_) async => true;
      if (scale != 1.0) {
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      }
      await pumpVisual(t, dev,
          home: (_) => const Scaffold(
                body: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(12, 60, 12, 40),
                  child: DeviceProbeCard(username: 'ali.k', ip: '10.66.12.41'),
                ),
              ));
      await settle(t, seconds: 3);
    }

    Future<void> done(WidgetTester t) async {
      DeviceProbeApi.debugRunProbe = null;
      DeviceProbeApi.debugReach = null;
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      await DeviceProbeApi.clearAllCaches();
      await visualTearDown();
    }

    testWidgets('«راوتر Ruijie EW3000GX» والمتّصلون بإشارة كلّ جهاز ونطاقه — ٣٢٠ بخطٍّ ×١٫٢ بلا فيض', (t) async {
      await pumpCard(t, _status(reyeeEw3000gx), const VisualDevice('_320', Size(320, 1100), 3), scale: 1.2);
      expect(find.textContaining('راوتر Ruijie EW3000GX'), findsOneWidget);
      await t.tap(find.text('المتّصلون الآن'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('-81 dBm · 2.4G'), findsOneWidget);
      expect(find.textContaining('-87 dBm · 2.4G'), findsOneWidget);
      expect(find.text('Galaxy-A12'), findsOneWidget);
      expect(t.takeException(), isNull);
      await done(t);
    });

    testWidgets('الطراز القديم: لا «مدّة الاتصال» ولا «مدّة التشغيل» (لا رقمٌ مختلق)، ومنفذ الإنترنت 1000', (t) async {
      await pumpCard(t, _status(reyeeEw1200gPro), const VisualDevice('_390', Size(390, 1000), 3));
      expect(find.textContaining('راوتر Ruijie EW1200G-PRO'), findsOneWidget);
      expect(find.text('مدّة الاتصال'), findsNothing);
      expect(find.textContaining('1000Mbps'), findsOneWidget);
      expect(t.takeException(), isNull);
      await done(t);
    });

    testWidgets('سطر «لا يعطيها لحظيّاً» بدل مربّع الترافيك', (t) async {
      await t.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: SubscriberTrafficChart(
            samples: [],
            downBps: null,
            upBps: null,
            uncounted: true,
            uncountedText: 'حركة البيانات: هذا الراوتر لا يعطيها لحظيّاً',
          ),
        ),
      ));
      expect(find.text('حركة البيانات: هذا الراوتر لا يعطيها لحظيّاً'), findsOneWidget);
      expect(find.text('حركة البيانات: الجهاز لا يعدّ التحميل'), findsNothing);
    });
  });

  group('حوار «تغيير اسم الشبكة»', () {
    Future<Map<String, String>?> Function() open0(WidgetTester t, String model) {
      Map<String, String>? got;
      var done = false;
      final nets = ReyeeWifi.parse(Map<String, dynamic>.from(reyeeWirelessByModel[model]!));
      return () async {
        await t.pumpWidget(MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async {
                    got = await showDialog<Map<String, String>>(context: ctx, builder: (_) => RenameWifiDialog(networks: nets));
                    done = true;
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ));
        await t.tap(find.text('open'));
        await t.pumpAndSettle();
        return done ? got : null;
      };
    }

    testWidgets('شبكتان: حقلٌ لكلّ نطاق باسمه؛ يعيد ما تغيّر وحده', (t) async {
      Map<String, String>? got;
      final nets = ReyeeWifi.parse(Map<String, dynamic>.from(reyeeWirelessByModel['EW3000GX']!));
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async =>
                    got = await showDialog<Map<String, String>>(context: ctx, builder: (_) => RenameWifiDialog(networks: nets)),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.text('Home-WiFi'), findsOneWidget);
      expect(find.text('Home-WiFi-5G'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('wifi-rename-save')));
      await t.pump();
      expect(find.text('لم يتغيّر الاسم'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('wifi-name-2')), 'Home-WiFi');
      await t.tap(find.byKey(const ValueKey('wifi-rename-save')));
      await t.pump();
      expect(find.text('اسمٌ مكرّر — لكلّ نطاقٍ اسمه'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('wifi-name-2')), '');
      await t.tap(find.byKey(const ValueKey('wifi-rename-save')));
      await t.pump();
      expect(find.text('اكتب اسم الشبكة'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('wifi-name-1')), 'بيت علي');
      await t.enterText(find.byKey(const ValueKey('wifi-name-2')), 'Home-WiFi-5G');
      await t.tap(find.byKey(const ValueKey('wifi-rename-save')));
      await t.pumpAndSettle();
      expect(got, {'1': 'بيت علي'});
      expect(t.takeException(), isNull);
    });

    testWidgets('٣٢٠ بخطٍّ ×١٫٢: الحوار بلا فيض', (t) async {
      t.view.physicalSize = const Size(320 * 3, 640 * 3);
      t.view.devicePixelRatio = 3;
      t.platformDispatcher.textScaleFactorTestValue = 1.2;
      addTearDown(() {
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
        t.platformDispatcher.clearTextScaleFactorTestValue();
      });
      final opener = open0(t, 'EW1200');
      await opener();
      expect(find.byType(RenameWifiDialog), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('wifi-name-1')), '');
      await t.tap(find.byKey(const ValueKey('wifi-rename-save')));
      await t.pump();
      expect(t.takeException(), isNull);
    });
  });
}
