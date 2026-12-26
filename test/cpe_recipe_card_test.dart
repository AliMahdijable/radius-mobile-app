// كرت الجهاز المقروء بوصفةٍ من الخادم («الكاشف»): يُسمّى بشركته لا «راوتر TP-Link»، ولا نبضة ولا جلسة نانو ولا زرّ لا يعمل عليه، وسببُ تعذّر
// قراءته بكلماته لا بكلمات ZTE. في ملفٍّ مستقلّ: testWidgets تحجب HTTP الحقيقيّ عن بقيّة الاختبارات.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/device_config_api.dart';
import 'package:rad_mysvcs/api/device_probe_api.dart';
import 'package:rad_mysvcs/core/net/cpe_recipe.dart';
import 'package:rad_mysvcs/models/device_health.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/network_devices/device_web_logins.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/device_probe_card.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/router_wifi_panel.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_v3.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_traffic_chart.dart';
import 'package:rad_mysvcs/services/cpe_recipes_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'visual_perm/visual_perm_harness.dart';

const _ip = '10.66.12.41';
const _noLive = 'حركة البيانات: هذا الراوتر لا يعطيها لحظيّاً';

UbiquitiStatus _status({String kind = 'router', String brand = 'Tenda', String model = '', String hostname = '', int? signal, String vendor = UbiquitiStatus.recipeVendor}) => UbiquitiStatus(
      hostname: hostname, model: model, firmware: 'V15.03.05.19', uptimeSeconds: 7200, ssid: '', mode: 'router', signalDbm: signal, noiseFloorDbm: null, //
      ccqPercent: null, distanceMeters: null, txRateKbps: null, rxRateKbps: null, lanPorts: const [], peerMac: null, peerCount: 12, baseUrl: 'http://h',
      wanType: 'PPPoE', wanLinkMbps: 100, wanOnlineSeconds: 93784, vendor: vendor, recipeKind: kind, recipeId: 'x.box', brand: brand,
    );

CpeRecipe _recipe({String id = 'x.box', String label = 'Tenda', String vendor = 'tenda', bool login = false}) => CpeRecipe.parse({
      'id': id, 'rev': 1, 'kind': 'router', 'vendor': vendor, 'label': label, //
      'caps': {'enabled': true, 'read': true},
      'recipe': {
        'engine': 2,
        'detect': {'prio': 40, 'all': [{'in': 'header:server', 're': 'Box/'}]},
        'login': login ? {'type': 'form', 'post': '/login', 'body': 'pw={p}', 'ok': {'cookie': true}} : {'type': 'none'},
        'read': [{'get': '/st', 'as': 'st'}],
        'extract': {'clients': {'from': 'st', 'path': r'$.n', 'type': 'int'}},
      }
    })!;

void main() {
  setUpAll(visualSetUpAll);

  /// الكرت بلقطةٍ محفوظة، والفحص الحقيقيّ بديله [run] (يعدّ مرّاته).
  Future<List<int>> pumpCard(WidgetTester t, UbiquitiStatus? u, {double width = 390, double scale = 1, Future<DeviceHealthSnapshot?> Function(String ip)? run}) async {
    await visualSetUp(s1bSasOwner);
    final snap = u == null ? null : DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: _ip, ubnt: u);
    SharedPreferences.setMockInitialValues({
      if (snap != null)
        'device_probe.cache.v1': jsonEncode({
          _ip: {'at': DateTime.now().toIso8601String(), 'snap': snap.toJson()}
        }),
    });
    await DeviceProbeApi.clearAllCaches();
    await DeviceProbeApi.hydrateFromPrefs();
    final probes = <int>[];
    DeviceProbeApi.debugRunProbe = (ip) {
      probes.add(probes.length);
      return run?.call(ip) ?? Future.value(snap);
    };
    DeviceProbeApi.debugReach = (_) async => true;
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpVisual(t, VisualDevice('_$width', Size(width, 1100), 3),
        home: (_) => const Scaffold(
              body: SingleChildScrollView(padding: EdgeInsets.fromLTRB(12, 60, 12, 40), child: DeviceProbeCard(username: 'ali.k', ip: _ip)),
            ));
    await settle(t, seconds: 3);
    return probes;
  }

  Future<void> done(WidgetTester t) async {
    expect(t.takeException(), isNull);
    DeviceProbeApi.debugRunProbe = null;
    DeviceProbeApi.debugReach = null;
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
    await DeviceProbeApi.clearAllCaches();
    CpeRecipesStore.reset();
    await visualTearDown();
  }

  SubscriberTrafficChart chart(WidgetTester t) => t.widget(find.byType(SubscriberTrafficChart));

  testWidgets('راوترٌ بوصفة: باسم شركته وقراءاته، وسطرٌ يقول إنّ الترافيك لا يُعطى — لا «تعذّر»، ولا زرّ إعادة تشغيل ولا واي فاي (٣٢٠ ×١٫٢)', (t) async {
    await pumpCard(t, _status(), width: 320, scale: 1.2);
    expect(find.textContaining('راوتر Tenda'), findsOneWidget);
    expect(find.textContaining('TP-Link'), findsNothing);
    expect(find.text('12'), findsOneWidget);
    expect(find.textContaining('100Mbps'), findsOneWidget);
    expect(find.text(_noLive), findsOneWidget);
    expect(chart(t).unavailable, isFalse);
    expect(find.byIcon(LucideIcons.power300), findsNothing);
    expect(find.byType(RouterWifiPanel), findsNothing);
    await done(t);
  });

  testWidgets('اسم الشركة لا يتكرّر حين يبدأ به الطراز، وبلا اسمٍ ولا طراز «راوتر المشترك»', (t) async {
    await pumpCard(t, _status(model: 'Tenda AC6'));
    expect(find.textContaining('راوتر Tenda AC6'), findsOneWidget);
    expect(find.textContaining('Tenda Tenda'), findsNothing);
    await done(t);
    for (final (brand, model) in [('Tenda', 'AC6'), ('TENDA', 'Tenda AC6')]) {
      await pumpCard(t, _status(brand: brand, model: model));
      expect(find.textContaining('راوتر Tenda AC6'), findsOneWidget);
      expect(find.textContaining('TENDA'), findsNothing);
      await done(t);
    }
    await pumpCard(t, _status(brand: ''));
    expect(find.textContaining('راوتر المشترك'), findsOneWidget);
    await done(t);
  });

  testWidgets('Tenda «Web Master» (قارئٌ مدمج بلا طراز) «راوتر Tenda» — لا «راوتر TP-Link»', (t) async {
    await pumpCard(t, _status(vendor: 'tendawm'));
    expect(find.textContaining('راوتر Tenda'), findsOneWidget);
    expect(find.textContaining('TP-Link'), findsNothing);
    await done(t);
  });

  testWidgets('جهازٌ لاسلكيّ بوصفة: ليس يوبيكويتي — لا «UBNT»، ولا نبضة بجلسة SSH النانو، ولا زرّ إعادة تشغيلٍ بها', (t) async {
    await pumpCard(t, _status(kind: 'radio', brand: 'Cambium', model: 'Force 180', hostname: 'ali-roof', signal: -63));
    expect(find.textContaining('ali-roof (Cambium Force 180)'), findsOneWidget);
    expect(find.textContaining('UBNT'), findsNothing);
    expect(find.textContaining('Ubiquiti'), findsNothing);
    expect(find.textContaining('-63'), findsOneWidget);
    expect([chart(t).uncounted, chart(t).unavailable], [true, false]);
    expect(find.byIcon(LucideIcons.power300), findsNothing);
    await t.pump(const Duration(seconds: 7)); // نبضتان لو بدأت
    expect(chart(t).unavailable, isFalse);
    await done(t);
    await pumpCard(t, _status(kind: 'radio', brand: '', hostname: 'ali-roof'));
    expect(find.textContaining('ali-roof (جهاز المشترك)'), findsOneWidget);
    await done(t);
  });

  testWidgets('يُعاد فحصه من نفسه كلّ نصف دقيقة إن كانت وصفته بلا دخول — ومن تدخله بكلمة مرور لا يُعاد: كلّ مرّةٍ دخولٌ جديد', (t) async {
    for (final (login, more) in [(false, 1), (true, 0)]) {
      CpeRecipesStore.debugSet([_recipe(id: 'x.other', login: !login), _recipe(login: login)]);
      final probes = await pumpCard(t, _status());
      final first = probes.length;
      await t.pump(const Duration(seconds: 25));
      expect(probes.length - first, 0, reason: 'login=$login: لا كلّ عشر ثوانٍ');
      await t.pump(const Duration(seconds: 10));
      expect(probes.length - first, more, reason: 'login=$login');
      await done(t);
    }
  });

  testWidgets('سبب تعذّر قراءته بكلماته: اسم شركته، وأين تُكتب بياناته — لا جملة ZTE ولا «الضوء» (٣٢٠ ×١٫٢)', (t) async {
    const where = 'اكتبها بقسم «راوترات أخرى» من «بيانات الدخول» بالإعدادات، أو لهذا المشترك من زرّ الإعدادات هنا';
    for (final (label, vendor, issue, title, hint) in [
      ('Tenda', 'tenda', ProbeIssue.needsCredentials, 'جهاز Tenda يحتاج بيانات دخوله', where),
      ('', 'zyxel', ProbeIssue.needsCredentials, 'جهاز zyxel يحتاج بيانات دخوله', where),
      ('', '', ProbeIssue.needsCredentials, 'الجهاز يحتاج بيانات دخوله', where),
      ('Tenda', 'tenda', ProbeIssue.readFailed, 'دخلنا إلى الجهاز لكن لم تصل قراءاته', 'حدّث بعد لحظات'),
      ('Tenda', 'tenda', ProbeIssue.locked, 'الجهاز أقفل الدخول', 'تمّت عليه محاولاتٌ خاطئة — جرّب بعد انتهاء المهلة'),
      ('Tenda', 'tenda', ProbeIssue.loginRejected, 'الجهاز رفض اليوزر أو كلمة المرور', 'صحّحها من زرّ الإعدادات — لا نعيد المحاولة نفسها كي لا يُقفل الجهاز'),
    ]) {
      final r = _recipe(label: label, vendor: vendor);
      await pumpCard(t, null, width: 320, scale: 1.2, run: (ip) async {
        DeviceProbeApi.debugRecipeIssue(ip, r, issue);
        return null;
      });
      expect(find.text(title), findsOneWidget, reason: '$label/$vendor/${issue.name}');
      expect(find.text(hint), findsOneWidget, reason: '$label/$vendor/${issue.name}');
      await done(t);
    }
  });

  group('اسمه بقائمة المشتركين', () {
    final sub = Subscriber.fromJson({'username': 'u'}).copyWithOnline(online: true, device: 'Shenzhen Four Seas');
    String? name(UbiquitiStatus u) =>
        SubscriberNetworkMetrics.deviceNameOf(sub, DeviceHealthSnapshot(kind: DeviceKind.ubiquiti, ip: _ip, ubnt: u));

    test('اسم الجهاز، ثمّ طرازه، ثمّ شركته، ثمّ مصنّع الشبكة', () {
      expect(name(_status(hostname: 'home', model: 'AC6')), 'home');
      for (final kind in ['router', 'radio', 'ont']) {
        expect(name(_status(kind: kind, model: 'AC6')), 'AC6');
        expect(name(_status(kind: kind)), 'Tenda');
      }
      expect(name(_status(brand: '')), 'Shenzhen Four Seas');
    });
  });

  group('صفحته تُفتح بما دخل به البرنامج', () {
    test('يصلح ما دخل به على هذا الجهاز نفسه أيّاً قالت صفحته؛ وقائمة «راوترات أخرى» لجهاز الوصفة وحده', () {
      const proven = DeviceWebSaved(user: 'a', password: 'b', label: 'x', family: 'generic', proven: true);
      const listed = DeviceWebSaved(user: 'a', password: 'b', label: 'x', family: 'generic');
      expect([for (final page in ['generic', 'tprouter', 'tplink', 'ont']) proven.fits(page)], everyElement(isTrue));
      expect([for (final page in ['generic', 'tprouter', 'tplink', 'ont']) listed.fits(page)], [true, false, false, false]);
      expect(DeviceWebSavedLogins.labelOf('generic'), 'راوترات أخرى');
    });

    test('الترتيب: الفائز، ثمّ بيانات المشترك، ثمّ «راوترات أخرى» قبل بقيّة العائلات — والأوّل منها مؤكَّدٌ بلا فائز', () async {
      const defaults = AdminDeviceDefaults(tplinkUsername: 'tp', tplinkPassword: 't', genericPassword: 'only', genericExtra: [DeviceCred('g2', 'p2')]);
      List<(String, String, String, bool)> order({List<({String family, DeviceCred cred, bool exact})> winners = const []}) => [
            for (final e in DeviceProbeApi.webLoginsOrder(winners: winners, family: 'generic', defaults: defaults)) (e.family, e.user, e.pass, e.sure)
          ];
      expect(order(), [('generic', '', 'only', true), ('generic', 'g2', 'p2', false), ('tplink', 'tp', 't', false)]);
      expect(order(winners: [(family: 'generic', cred: const DeviceCred('w', 'w'), exact: true)]).first, ('generic', 'w', 'w', true));
      expect(DeviceProbeApi.webLoginsOrder(family: 'generic', defaults: const AdminDeviceDefaults(genericExtra: [DeviceCred('g2', 'p2')])).single.sure, isTrue);
    });

    test('عنوانٌ دخله البرنامج بوصفة ⇒ بياناته مؤكَّدةٌ مجرَّبة، ولا تعبر لعنوانٍ آخر', () async {
      await DeviceProbeApi.clearAllCaches();
      DeviceProbeApi.debugSeedWinner(address: _ip, family: 'generic', cred: const DeviceCred('admin', 'pw'));
      final l = await DeviceProbeApi.webLoginsFor(address: _ip, winnersOnly: true);
      expect([for (final e in l) (e.family, e.user, e.sure, e.proven)], [('generic', 'admin', true, true)]);
      expect(await DeviceProbeApi.webLoginsFor(address: '10.66.12.42', winnersOnly: true), isEmpty);
      await DeviceProbeApi.clearAllCaches();
    });
  });
}
