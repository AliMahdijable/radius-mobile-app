// «حركة المرور»: إخفاؤها من الرئيسيّة وإرجاعها، وقسمها بـ«تصميم الرئيسيّة» (٢٦ ديسمبر — المالك: «من اخفي حركه مرور الترفك منين
// اظهرهن» ثمّ «هاي غلطه لازم تصلحها هسه … ولاتنسى تضمنها بتصميم الصفحه الرئيسي»).
//   • النموذج: القسم بمكانه المعتاد حين يغيب عن تصميمٍ محفوظ، وبمكانه المختار حين يُحفظ.
//   • الظهور: المدير على الخادم مع بقيّة الأقسام؛ الموظّف وخادمٌ أقدم وتعذّر الاتّصال على الجهاز؛ وكلّ إخفاءٍ له ما يرجّعه.
//   • الرئيسيّة: بترتيب التصميم وبلا فراغٍ زائد؛ مطفأةً لا تُبنى؛ وحدها بلا ما يُرسم ⇒ «كلّ الأقسام مخفيّة» لا شاشة بيضاء.
//   • أماكن الإرجاع الأربعة: «تراجع»، صفّ «الإعدادات»، «تصميم الرئيسيّة»، وورقة «الترابط».
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/dashboard_design_api.dart';
import 'package:rad_mysvcs/api/main_traffic_api.dart';
import 'package:rad_mysvcs/api/mikrotik_api.dart' show MikrotikException;
import 'package:rad_mysvcs/core/platform/app_platform.dart';
import 'package:rad_mysvcs/screens/dashboard/dashboard_screen.dart';
import 'package:rad_mysvcs/screens/dashboard/widgets/money_tabs_card.dart';
import 'package:rad_mysvcs/screens/dashboard/widgets/stats_grid.dart';
import 'package:rad_mysvcs/screens/dashboard/widgets/subscribers_card.dart';
import 'package:rad_mysvcs/screens/dashboard_design_screen.dart';
import 'package:rad_mysvcs/screens/main_traffic/main_server_sheet.dart';
import 'package:rad_mysvcs/screens/main_traffic/main_traffic_card.dart';
import 'package:rad_mysvcs/screens/main_traffic/main_traffic_store.dart';
import 'package:rad_mysvcs/screens/main_traffic/main_traffic_visibility.dart';
import 'package:rad_mysvcs/screens/settings_screen.dart';
import 'package:rad_mysvcs/services/main_traffic_live.dart';
import 'package:rad_mysvcs/services/merged_mode.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/theme/spacing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'main_traffic_test.dart' show cfgJson, statusJson;
import 'sim_el/sim_harness.dart';
import 'visual_perm/visual_perm_harness.dart' as vp;

const _design = '/api/v2/dashboard-design';
const _scope = '/api/admin/view-scope';

/// ردّ الخادم: [traffic] false ⇒ خادمٌ لا يعرف القسم (يسقطه من ردّه).
Map<String, dynamic> _state({
  bool employee = false,
  bool canEdit = true,
  String source = 'default',
  bool traffic = true,
  DashDesign? design,
}) {
  final d = (design ?? DashDesign.defaults()).toJson();
  if (!traffic) d['sections'] = [for (final s in d['sections']! as List) if ((s as Map)['k'] != 'traffic') s];
  return {
    'success': true,
    'role': employee ? 'employee' : 'manager',
    'canEdit': canEdit,
    if (employee) 'mode': canEdit ? 'own' : 'same',
    'source': source,
    'design': d,
    if (!employee) 'employees': {'mode': 'same', 'design': null},
  };
}

DashDesign _off([DashDesign? d]) => (d ?? DashDesign.defaults()).withSection('traffic', false);

List<String> _order(DashDesign d) => [for (final s in d.sections) s.$1];

final _on = MainTrafficStatus.fromJson(statusJson(config: cfgJson()));
final _ask = MainTrafficStatus.fromJson(statusJson());

Future<bool> _deviceKey() async => (await SharedPreferences.getInstance()).getBool('main_traffic.hidden.${MainTrafficStore.pageKey()}') ?? false;

void _quietTraffic(MainTrafficStatus? s) {
  MainTrafficStore.reset();
  MainTrafficVisibility.debugReset();
  MainTrafficStore.fetch = () async => s;
  MainTrafficLive.debugReset();
  MainTrafficLive.credsOf = (id) async => const {'user': 'u', 'pass': 'p'};
  MainTrafficLive.openChannel = ({required ip, protocol, apiPort, required creds}) async => throw MikrotikException('لا طريق');
  MainTrafficLive.vpnOffer = () async => false;
}

void main() {
  tearDown(() {
    DashDesignStore.reset();
    MainTrafficStore.reset();
    MainTrafficStore.fetch = MainTrafficApi.status;
    MainTrafficVisibility.debugReset();
    PermissionsService.debugReset();
  });

  // ───────────────────────── النموذج ─────────────────────────
  group('النموذج', () {
    test('تصميمٌ محفوظٌ قبل القسم: بمكانه المعتاد بعد المشتركين أينما نُقلوا، وظاهرٌ — لا آخر الصفحة', () {
      List<String> read(List<String> saved) =>
          _order(DashDesign.fromJson({'sections': [for (final k in saved) {'k': k, 'on': true}]})!);
      expect(_order(DashDesign.defaults()), ['subscribers', 'traffic', 'wallet', 'revenue', 'packages', 'activities', 'wa_banner']);
      expect(read(['subscribers', 'wallet', 'revenue', 'packages', 'activities', 'wa_banner']), _order(DashDesign.defaults()));
      expect(read(['wallet', 'revenue', 'subscribers', 'packages', 'activities', 'wa_banner']),
          ['wallet', 'revenue', 'subscribers', 'traffic', 'packages', 'activities', 'wa_banner']);
      expect(DashDesign.fromJson({'sections': const []})!.sectionOn('traffic'), isTrue);
    });

    test('المكان والظهور المحفوظان يعودان كما هما، و«withSection» لا ينقله', () {
      final d = DashDesign.defaults().copyWith(sections: [
        ('wallet', true), ('subscribers', true), ('revenue', true), ('traffic', false), ('packages', true), ('activities', true), ('wa_banner', true),
      ]);
      expect(DashDesign.fromJson(d.toJson()), d);
      final back = d.withSection('traffic', true);
      expect(_order(back), _order(d));
      expect(back.sectionOn('traffic'), isTrue);
      expect(back == d, isFalse);
    });

    test('الخادم يعرف القسم؟ من ردّه الخام لا من الشكل المعتمد', () {
      expect(DashDesignState.fromJson(_state())!.trafficOnServer, isTrue);
      final old = DashDesignState.fromJson(_state(traffic: false))!;
      expect((old.trafficOnServer, old.design.sectionOn('traffic')), (false, true));
      final kept = DashDesignState.fromJson(_state(source: 'page'))!.withDesign(_off());
      expect((kept.trafficOnServer, kept.source, kept.canEdit, kept.design.sectionOn('traffic')), (true, 'page', true, false));
    });
  });

  // ───────────────────────── الظهور ─────────────────────────
  group('الظهور', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late SimServer server;
    setUp(() async {
      server = await simSetUp();
      _quietTraffic(_on);
      server.reply('PUT', _scope, 200, {'success': true, 'sections': const []});
    });
    void have(Map<String, dynamic> st) => DashDesignStore.set(DashDesignState.fromJson(st)!);

    test('المدير: الإخفاء على الخادم مع بقيّة الأقسام بلا حفظ تصميم، والإظهار يرجّعه — ولا مفتاح على الجهاز', () async {
      have(_state());
      await MainTrafficVisibility.hide();
      expect(server.bodies('PUT', _scope).single, {'sectionKey': 'traffic', 'hidden': true});
      expect(server.calls('PUT', _scope).single.queryParameters, {'sv': '2', 'tr': '1'});
      expect((MainTrafficVisibility.shown, MainTrafficVisibility.onInDesign, MainTrafficStore.hidden.value), (false, false, false));
      expect(await _deviceKey(), isFalse);
      expect(DashDesignStore.state.value!.source, 'default', reason: 'إخفاء قسمٍ لا يصنع تصميماً محفوظاً (الحاسبة والموقع يتبعان المحفوظ)');
      expect(await MainTrafficVisibility.show(), isTrue);
      expect(server.bodies('PUT', _scope).last, {'sectionKey': 'traffic', 'hidden': false});
      expect(MainTrafficVisibility.shown, isTrue);
      expect(server.calls('PUT', _design), isEmpty);
    });

    test('خادمٌ لا يعرف القسم، أو بلا «تصميم الرئيسيّة» أصلاً: على الجهاز وحده وبلا طلب، ويعود منه', () async {
      for (final st in [_state(traffic: false), null]) {
        DashDesignStore.reset();
        if (st != null) have(st);
        await MainTrafficVisibility.hide();
        expect((MainTrafficVisibility.shown, await _deviceKey()), (false, true));
        expect(await MainTrafficVisibility.show(), isTrue);
        expect((MainTrafficVisibility.shown, await _deviceKey()), (true, false));
      }
      expect(server.requests, isEmpty);
    });

    test('تعذّر حفظ الإخفاء: تبقى مخفيّةً على الجهاز؛ وتعذّر الإظهار يُقال ولا تظهر', () async {
      have(_state());
      server.reply('PUT', _scope, 503, {'success': false});
      await MainTrafficVisibility.hide();
      expect((MainTrafficVisibility.shown, MainTrafficVisibility.onInDesign, await _deviceKey()), (false, true, true));
      have(_state(design: _off()));
      expect(await MainTrafficVisibility.show(), isFalse);
      expect(MainTrafficVisibility.shown, isFalse);
    });

    test('الموظّف: على جهازه؛ يصمّم لنفسه ⇒ يُرجع ما أطفأه بتصميمه؛ وأخفاها مديره ⇒ لا يرجّعها', () async {
      have(_state(employee: true, canEdit: false));
      await MainTrafficVisibility.hide();
      expect((MainTrafficVisibility.shown, await _deviceKey(), MainTrafficVisibility.lockedByManager), (false, true, false));
      expect(await MainTrafficVisibility.show(), isTrue);
      expect(server.requests, isEmpty);

      have(_state(employee: true, source: 'own', design: _off()));
      server.reply('PUT', _design, 200, _state(employee: true, source: 'own'));
      expect(await MainTrafficVisibility.show(), isTrue);
      expect(DashDesign.fromJson(server.bodies('PUT', _design).single['design'])!.sectionOn('traffic'), isTrue);
      expect(MainTrafficVisibility.shown, isTrue);

      have(_state(employee: true, canEdit: false, design: _off()));
      expect(MainTrafficVisibility.lockedByManager, isTrue);
      expect(await MainTrafficVisibility.show(), isFalse);
      expect(server.requests.length, 1, reason: 'لا طلب يرفضه الخادم');
    });

    test('«تراجع» قبل وصول حفظ الإخفاء: يُرسل بعده لا قبله، فآخر ما عند الخادم «ظاهرة»', () async {
      have(_state());
      server.hold('PUT', _scope);
      final hiding = MainTrafficVisibility.hide();
      final showing = MainTrafficVisibility.show();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(server.calls('PUT', _scope).length, 1);
      server.release('PUT', _scope);
      await hiding;
      expect(await showing, isTrue);
      expect([for (final b in server.bodies('PUT', _scope)) b['hidden']], [true, false]);
      expect(MainTrafficVisibility.shown, isTrue);
    });

    test('متوفّرة؟ سيرفرٌ مضاف أو من يقدر يضيفه؛ والحال لم تصل ⇒ حين تكون مخفيّة وحدها', () {
      MainTrafficStatus st({bool cfg = false, bool canEdit = true, bool available = true}) =>
          MainTrafficStatus.fromJson(statusJson(config: cfg ? cfgJson() : null, canEdit: canEdit, available: available));
      for (final (s, want) in [
        (st(cfg: true, canEdit: false), true), (st(), true), (st(canEdit: false), false), (st(cfg: true, available: false), false), (null, false),
      ]) {
        MainTrafficStore.status.value = s;
        expect(MainTrafficVisibility.available, want);
      }
      MainTrafficStore.hidden.value = true;
      expect(MainTrafficVisibility.available, isTrue);
    });
  });

  // ───────────────────────── الرئيسيّة ─────────────────────────
  group('الرئيسيّة', () {
    setUpAll(vp.visualSetUpAll);

    Future<vp.VisualServer> open(WidgetTester t, Map<String, dynamic>? design, MainTrafficStatus? status, {vp.VisualDevice? on}) async {
      final server = await vp.visualSetUp(vp.s1bSasOwner);
      _quietTraffic(status);
      vp.VisualServer.dashDesign = design;
      await vp.pumpVisual(t, on ?? vp.phone, home: (_) => const DashboardScreen());
      await vp.settle(t);
      return server;
    }

    Future<void> drain(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 8));
      await vp.visualTearDown();
    }

    double top(WidgetTester t, Finder f) => t.getTopLeft(f.first).dy;
    double bottom(WidgetTester t, Finder f) => t.getBottomLeft(f.first).dy;
    final panel = find.byKey(const ValueKey('mt-panel'));

    testWidgets('بلا تصميم: بعد المشتركين وقبل الرصيد، والمسافات سواء — وحين لا تُعرض لا فراغ مكانها', (t) async {
      for (final st in [_state(), null]) {
        await open(t, st, _on);
        expect(top(t, panel) - bottom(t, find.byType(SubscribersCard)), Sp.md);
        expect(top(t, find.byType(StatsGrid)) - bottom(t, panel), Sp.md);
        expect(t.takeException(), isNull);
        await drain(t);
        await open(t, st, MainTrafficStatus.off);
        expect(panel, findsNothing);
        expect(top(t, find.byType(StatsGrid)) - bottom(t, find.byType(SubscribersCard)), Sp.md, reason: 'كانت ضعفين منذ ٢٢١');
        await drain(t);
      }
    });

    testWidgets('مكانها بالتصميم: أوّل الصفحة، وبعد الإيرادات (قسمٌ بلا فراغٍ بعده) — والمسافة نفسها، وبلا بطاقة لا شيء', (t) async {
      DashDesign at(List<String> order) => DashDesign.defaults().copyWith(sections: [for (final k in order) (k, true)]);
      final first = at(['traffic', 'subscribers', 'wallet', 'revenue', 'packages', 'activities', 'wa_banner']);
      await open(t, _state(source: 'page', design: first), _on);
      expect(top(t, find.byType(SubscribersCard)) - bottom(t, panel), Sp.md);
      final y = top(t, panel);
      await drain(t);
      await open(t, _state(source: 'page', design: first), MainTrafficStatus.off);
      expect(top(t, find.byType(SubscribersCard)), y, reason: 'المشتركون يبدؤون من مكانها');
      await drain(t);

      final late_ = at(['wallet', 'revenue', 'packages', 'traffic', 'subscribers', 'activities', 'wa_banner']);
      await open(t, _state(source: 'page', design: late_), _on);
      expect(top(t, panel) - bottom(t, find.byType(MoneyTabsCard)), Sp.md);
      expect(top(t, find.byType(SubscribersCard)) - bottom(t, panel), Sp.md);
      await drain(t);
      await open(t, _state(source: 'page', design: late_), MainTrafficStatus.off);
      expect(top(t, find.byType(SubscribersCard)) - bottom(t, find.byType(MoneyTabsCard)), Sp.md);
      expect(t.takeException(), isNull);
      await drain(t);
    });

    testWidgets('مطفأةٌ بالتصميم: لا تُبنى أصلاً (لا قراءة للسيرفر) — بالهاتف والحاسبة، وتُرسم حين تُرجَع', (t) async {
      var reads = 0;
      await vp.visualSetUp(vp.s1bSasOwner);
      _quietTraffic(_on);
      MainTrafficStore.fetch = () async {
        reads += 1;
        return _on;
      };
      vp.VisualServer.dashDesign = _state(design: _off());
      // قبل وصول التفضيلات كلّ شيءٍ ظاهر (كبقيّة الأقسام) — تُعدّ القراءات بعد وصولها
      await vp.pumpVisual(t, vp.phone, home: (_) => const DashboardScreen());
      await vp.settle(t);
      expect(find.byType(MainTrafficCard), findsNothing);
      final before = reads;
      await t.pump(const Duration(minutes: 2));
      expect(reads, before);
      unawaited(MainTrafficVisibility.show()); // بلا انتظار: الردّ يصل مع الضخّ
      await vp.settle(t, seconds: 2);
      expect(panel, findsOneWidget);
      await drain(t);

      AppPlatform.debugIsDesktop = true;
      addTearDown(() => AppPlatform.debugIsDesktop = null);
      const desk = vp.VisualDevice('_desk', Size(1280, 860), 1);
      await open(t, _state(design: _off()), _on, on: desk);
      expect(find.byType(MainTrafficCard), findsNothing);
      await drain(t);
      await open(t, _state(), _on, on: desk);
      expect(panel, findsOneWidget);
      await drain(t);
      AppPlatform.debugIsDesktop = null;
    });

    testWidgets('كلّ الأقسام مخفيّةٌ إلّا هي: تُرسم وحدها؛ وبلا ما يُرسم ⇒ «كلّ الأقسام مخفيّة» لا شاشة بيضاء', (t) async {
      final only = DashDesign.defaults().copyWith(sections: [for (final k in DashDesign.sectionKeys) (k, k == 'traffic')]);
      final note = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_AllHidden');
      await open(t, _state(source: 'page', design: only), _on);
      expect((panel.evaluate().length, note.evaluate().length), (1, 0));
      await drain(t);
      await open(t, _state(source: 'page', design: only), MainTrafficStatus.off);
      expect((panel.evaluate().length, note.evaluate().length), (0, 1));
      await drain(t);
      await open(t, _state(source: 'page', design: _off(only)), _on);
      expect((panel.evaluate().length, note.evaluate().length), (0, 1));
      await drain(t);
    });

    testWidgets('⋮ › «إخفاء من الرئيسيّة»: تختفي الآن، والشريط يقول من أين تعود، و«تراجع» يرجّعها', (t) async {
      final server = await open(t, _state(), _on);
      await t.ensureVisible(find.byKey(const ValueKey('mt-menu')));
      await vp.settle(t, seconds: 1);
      await t.tap(find.byKey(const ValueKey('mt-menu')));
      await vp.settle(t, seconds: 1);
      expect(find.byKey(const ValueKey('mt-menu-show')), findsNothing, reason: 'ظاهرةٌ أصلاً');
      await t.tap(find.byKey(const ValueKey('mt-menu-hide')));
      await vp.settle(t, seconds: 1);
      expect(panel, findsNothing);
      expect(find.text('أُخفيت «حركة المرور» — تعيدها من «الإعدادات»'), findsOneWidget);
      expect(server.log.where((l) => l.startsWith('PUT $_scope')).length, 1);
      await t.tap(find.text('تراجع'));
      await vp.settle(t, seconds: 2);
      expect(panel, findsOneWidget);
      expect(server.log.where((l) => l.startsWith('PUT $_scope')).length, 2);
      await drain(t);
    });

    testWidgets('«ليس الآن» على الدعوة: الشريط نفسه و«تراجع» يعيدها', (t) async {
      await open(t, null, _ask);
      final later = find.byKey(const ValueKey('mt-later'));
      await t.ensureVisible(later);
      await vp.settle(t, seconds: 1);
      await t.tap(later);
      await vp.settle(t, seconds: 1);
      expect(later, findsNothing);
      expect(await _deviceKey(), isTrue, reason: 'خادمٌ بلا «تصميم الرئيسيّة»: على الجهاز');
      await t.tap(find.text('تراجع'));
      await vp.settle(t, seconds: 1);
      expect(later, findsOneWidget);
      await drain(t);
    });
  });

  // ───────────────────────── الإعدادات ─────────────────────────
  group('الإعدادات', () {
    setUpAll(vp.visualSetUpAll);
    final row = find.byKey(const ValueKey('settings-main-traffic'));

    Future<vp.VisualServer> open(WidgetTester t, Map<String, dynamic> st, {MainTrafficStatus? status, bool onDevice = false, vp.VisualDevice on = vp.phone}) async {
      final server = await vp.visualSetUp(vp.s1bSasOwner);
      _quietTraffic(status ?? _on);
      if (onDevice) await MainTrafficStore.setHidden(true);
      MainTrafficStore.hidden.value = false; // كما يبدأ التطبيق: يُقرأ من الجهاز
      DashDesignStore.set(DashDesignState.fromJson(st)!);
      await vp.pumpVisual(t, on, home: (_) => const SettingsScreen());
      await vp.settle(t, seconds: 2);
      return server;
    }

    Future<void> drain(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 8));
      await vp.visualTearDown();
    }

    Future<void> tapRow(WidgetTester t) async {
      await t.ensureVisible(row);
      await vp.settle(t, seconds: 1);
      await t.tap(row);
      await vp.settle(t, seconds: 1);
    }

    testWidgets('مخفيّةٌ بالتصميم وبطاقتها لا تُبنى: صفّها «مخفيّة»، والمفتاح يرجّعها ويخفيها على الخادم', (t) async {
      final server = await open(t, _state(design: _off()));
      expect(find.descendant(of: row, matching: find.text('مخفيّة')), findsOneWidget);
      await tapRow(t);
      expect(find.byKey(const ValueKey('traffic-settings')), findsOneWidget);
      expect(t.widget<Switch>(find.byType(Switch)).value, isFalse);
      await t.tap(find.byType(Switch));
      await vp.settle(t, seconds: 1);
      expect(t.widget<Switch>(find.byType(Switch)).value, isTrue);
      expect((MainTrafficVisibility.shown, server.log.where((l) => l.startsWith('PUT $_scope')).length), (true, 1));
      await t.tap(find.byType(Switch));
      await vp.settle(t, seconds: 1);
      expect((MainTrafficVisibility.shown, server.log.where((l) => l.startsWith('PUT $_scope')).length), (false, 2));
      expect(t.takeException(), isNull);
      await drain(t);
    });

    testWidgets('ما أُخفي بنسخة ٢٢١/٢٢٢ (مفتاح الجهاز): صفّه «مخفيّة» ويعود بنقرة', (t) async {
      await open(t, _state(), onDevice: true);
      expect(find.descendant(of: row, matching: find.text('مخفيّة')), findsOneWidget);
      await tapRow(t);
      await t.tap(find.byType(Switch));
      await vp.settle(t, seconds: 1);
      expect((MainTrafficVisibility.shown, await _deviceKey()), (true, false));
      await t.tap(find.byIcon(Icons.close_rounded).evaluate().isEmpty ? find.byType(IconButton).last : find.byIcon(Icons.close_rounded));
      await vp.settle(t, seconds: 1);
      expect(find.descendant(of: row, matching: find.text('ظاهرة')), findsOneWidget);
      await drain(t);
    });

    testWidgets('أخفاها المدير عن موظّفه: المفتاح مقفلٌ بسببه؛ والميزة غير متوفّرة ⇒ لا صفّ', (t) async {
      await open(t, _state(employee: true, canEdit: false, design: _off()));
      await tapRow(t);
      expect(t.widget<Switch>(find.byType(Switch)).onChanged, isNull);
      expect(find.text('أخفاها مديرك من «تصميم الرئيسيّة».'), findsOneWidget);
      await drain(t);
      await open(t, _state(), status: MainTrafficStatus.off);
      expect(row, findsNothing);
      await drain(t);
    });

    testWidgets('«كل الشركات» لا ترسم البطاقة ⇒ لا صفّ لها', (t) async {
      MergedMode.active.value = true;
      addTearDown(() => MergedMode.active.value = false);
      await open(t, _state(design: _off()));
      expect(row, findsNothing);
      await drain(t);
      MergedMode.active.value = false;
    });

    testWidgets('٣٢٠ بخطٍّ ×١٫٢: الصفّ والورقة بلا قصّ', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 1.2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await open(t, _state(design: _off()), on: const vp.VisualDevice('_w320', Size(320, 700), 2));
      await tapRow(t);
      expect(t.takeException(), isNull);
      await drain(t);
    });
  });

  // ───────────────────────── «تصميم الرئيسيّة» ─────────────────────────
  group('«تصميم الرئيسيّة»', () {
    setUpAll(simSetUpAll);
    final check = find.byKey(const ValueKey('dash-sec-traffic-check'));
    final save = find.byKey(const ValueKey('dash-design-save'));

    Future<SimServer> open(WidgetTester t, Map<String, dynamic> st, {bool onDevice = false}) async {
      final server = await simSetUp();
      _quietTraffic(_on);
      if (onDevice) await MainTrafficStore.setHidden(true);
      MainTrafficStore.hidden.value = false;
      server.reply('GET', _design, 200, st);
      await pumpSim(t, const SimVariant(390, dark: false), home: (_) => const DashboardDesignScreen());
      await t.pumpAndSettle();
      await t.ensureVisible(check);
      await t.pumpAndSettle();
      return server;
    }

    bool on(WidgetTester t) => t.widget<Checkbox>(check).value!;
    bool canSave(WidgetTester t) => t.widget<TextButton>(save).onPressed != null;

    testWidgets('قسمٌ باسمه بين الأقسام؛ يُطفأ ويُنقل ويُحفظ مع البقيّة', (t) async {
      final server = await open(t, _state());
      expect(find.descendant(of: find.byKey(const ValueKey('dash-sec-traffic')), matching: find.text('حركة المرور')), findsOneWidget);
      expect((on(t), canSave(t)), (true, false));
      await t.tap(check);
      await t.pumpAndSettle();
      t.widget<ReorderableListView>(find.byType(ReorderableListView).first).onReorderItem!(1, 4);
      await t.pumpAndSettle();
      final want = DashDesign.defaults().copyWith(sections: [
        ('subscribers', true), ('wallet', true), ('revenue', true), ('packages', true), ('traffic', false), ('activities', true), ('wa_banner', true),
      ]);
      server.reply('PUT', _design, 200, _state(source: 'page', design: want));
      await t.tap(save);
      await t.pumpAndSettle();
      expect(DashDesign.fromJson(server.bodies('PUT', _design).single['design']), want);
      expect((on(t), canSave(t), MainTrafficVisibility.shown), (false, false, false));
    });

    testWidgets('المخفيّة على الجهاز تظهر مطفأةً بلا تغييرٍ معلَّق؛ وتأشيرها وحفظها يرجّعانها ويرفعان المفتاح', (t) async {
      final server = await open(t, _state(), onDevice: true);
      expect((on(t), canSave(t)), (false, false));
      await t.tap(check);
      await t.pumpAndSettle();
      expect(canSave(t), isTrue);
      server.reply('PUT', _design, 200, _state(source: 'page'));
      await t.tap(save);
      await t.pumpAndSettle();
      expect((on(t), MainTrafficVisibility.shown, await _deviceKey()), (true, true, false));
    });

    testWidgets('خادمٌ لا يعرف القسم بعد: ما اختاره يبقى على الجهاز ولا يرتدّ', (t) async {
      final server = await open(t, _state(traffic: false));
      await t.tap(check);
      await t.pumpAndSettle();
      server.reply('PUT', _design, 200, _state(source: 'page', traffic: false));
      await t.tap(save);
      await t.pumpAndSettle();
      expect((on(t), canSave(t), MainTrafficVisibility.shown, await _deviceKey()), (false, false, false, true));
      // و«إرجاع الرئيسيّة كما كانت» يرجّعها معها (بعد زوال شريط «حُفظ»)
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      final reset = find.byKey(const ValueKey('dash-reset'));
      await t.ensureVisible(reset);
      await t.pumpAndSettle();
      await t.tap(reset);
      await t.pumpAndSettle();
      server.reply('PUT', _design, 200, _state(traffic: false));
      await t.tap(save);
      await t.pumpAndSettle();
      expect((MainTrafficVisibility.shown, await _deviceKey()), (true, false));
    });

    testWidgets('حفظ «رئيسيّة الموظّفين» لا يمسّ مفتاح جهاز المدير', (t) async {
      final server = await open(t, _state(), onDevice: true);
      final emps = find.byKey(const ValueKey('dash-seg-رئيسيّة الموظّفين'));
      await t.drag(find.byType(ListView).first, const Offset(0, 3000));
      await t.pumpAndSettle();
      await t.tap(emps);
      await t.pumpAndSettle();
      final own = find.byKey(const ValueKey('dash-mode-own'));
      await t.ensureVisible(own);
      await t.pumpAndSettle();
      await t.tap(own);
      await t.pumpAndSettle();
      server.reply('PUT', '$_design/employees', 200, _state());
      await t.tap(save);
      await t.pumpAndSettle();
      expect(server.calls('PUT', '$_design/employees').length, 1);
      expect(await _deviceKey(), isTrue);
    });
  });

  // ───────────────────────── «الترابط» ─────────────────────────
  group('«الترابط»', () {
    setUpAll(simSetUpAll);

    Future<SimServer> open(WidgetTester t, MainTrafficStatus st, Map<String, dynamic> design) async {
      final server = await simSetUp();
      _quietTraffic(st);
      server.reply('PUT', _scope, 200, {'success': true, 'sections': const []});
      DashDesignStore.set(DashDesignState.fromJson(design)!);
      await pumpSim(t, const SimVariant(390, dark: false),
          home: (_) => const Scaffold(body: SingleChildScrollView(child: MainTrafficEntry())), settle: false);
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      return server;
    }

    Future<void> beat(WidgetTester t) async {
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> drain(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 8));
    }

    testWidgets('مخفيّةٌ من الرئيسيّة: المدخل باقٍ، ومن ورقته «إظهار في الرئيسيّة» يرجّعها ويغلق الورقة ويقول ذلك', (t) async {
      final server = await open(t, _on, _state(design: _off()));
      await t.tap(find.text('الإنترنت ← سيرفر التوزيع'));
      await beat(t);
      await t.tap(find.byKey(const ValueKey('mt-menu')));
      await beat(t);
      expect(find.byKey(const ValueKey('mt-menu-hide')), findsNothing);
      await t.tap(find.byKey(const ValueKey('mt-menu-show')));
      await beat(t);
      expect(server.bodies('PUT', _scope).single, {'sectionKey': 'traffic', 'hidden': false});
      expect(MainTrafficVisibility.shown, isTrue);
      expect(find.byKey(const ValueKey('mt-panel')), findsNothing);
      expect(find.text('عادت «حركة المرور» إلى الرئيسيّة'), findsOneWidget);
      await drain(t);
    });

    testWidgets('أضاف السيرفر من هنا بعد «ليس الآن» ⇒ تظهر بالرئيسيّة؛ وأغلق الورقة بلا إضافة ⇒ تبقى مخفيّة', (t) async {
      final creds = MainServerSheet.credsOf;
      addTearDown(() => MainServerSheet.credsOf = creds);
      MainServerSheet.credsOf = (id) async => throw Exception('لا اتّصال بالاختبار');
      for (final (added, shown) in [(null, false), (true, true)]) {
        await open(t, _ask, _state(traffic: false));
        await MainTrafficStore.setHidden(true);
        await t.tap(find.byKey(const ValueKey('mt-entry-add')));
        await beat(t);
        Navigator.of(t.element(find.byType(MainServerSheet))).pop(added);
        await beat(t);
        expect(MainTrafficVisibility.shown, shown);
        await drain(t);
      }
    });

    testWidgets('ظاهرةٌ أصلاً ⇒ لا «إظهار»؛ ومن لا يغيّر السيرفر لا تُفتح له قائمةٌ فارغة', (t) async {
      await open(t, _on, _state());
      await t.tap(find.text('الإنترنت ← سيرفر التوزيع'));
      await beat(t);
      await t.tap(find.byKey(const ValueKey('mt-menu')));
      await beat(t);
      expect(find.byKey(const ValueKey('mt-menu-show')), findsNothing);
      expect(find.byKey(const ValueKey('mt-menu-change')), findsOneWidget);
      await drain(t);

      final viewer = MainTrafficStatus.fromJson(statusJson(config: cfgJson(), canEdit: false));
      await open(t, viewer, _state(employee: true, canEdit: false));
      await t.tap(find.text('الإنترنت ← سيرفر التوزيع'));
      await beat(t);
      expect(find.byKey(const ValueKey('mt-panel')), findsOneWidget);
      expect(find.byKey(const ValueKey('mt-menu')), findsNothing);
      await drain(t);
    });
  });
}
