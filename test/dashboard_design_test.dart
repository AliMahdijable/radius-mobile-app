// «تصميم الرئيسيّة» (١٧ ديسمبر — المالك: «كل وكيل يصمم داشبورد خاص به … يخفي … الغير متصلين، بدون نت، يضيف … المعطل، المهمل،
// الدائرة غير شكلها … وشلون راح تتعامل ويا موظفين الجوا»، ثمّ «تخليه بالاعدادات هو يسويها … ابدي بيه»). الخادم
// server/dashboardDesign.js (`/api/v2/dashboard-design`).
//   • النموذج: يعتمد الشكل نفسه الذي يعتمده الخادم (المجهول يسقط، المكرّر مرّة، الناقص يُلحق بافتراضه).
//   • البطاقة: الافتراض = اليوم بالبكسل؛ الحالات المختارة بترتيبها؛ «مهمَل/مدينون» بلا عددٍ ⇒ «—»؛ الأشكال الأربعة بلا قصّ.
//   • الرئيسيّة: الأقسام بترتيب التصميم، نصفا الرصيد والديون، فترة الإيرادات؛ خادمٌ أقدم ⇒ كما كانت؛ حفظٌ من الإعدادات يُرسم فوراً.
//   • الإعدادات: المدير (رئيسيّتي/رئيسيّة الموظّفين وخياراتها الثلاثة)، والموظّف (مقفلٌ بسببه، أو لنفسه بإذن مديره).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/dashboard_design_api.dart';
import 'package:rad_mysvcs/models/dashboard.dart';
import 'package:rad_mysvcs/screens/dashboard/dashboard_screen.dart';
import 'package:rad_mysvcs/screens/dashboard/widgets/money_tabs_card.dart';
import 'package:rad_mysvcs/screens/dashboard/widgets/desk_status_bars.dart';
import 'package:rad_mysvcs/screens/dashboard/widgets/pill_tabs.dart';
import 'package:rad_mysvcs/core/platform/app_platform.dart';
import 'package:rad_mysvcs/screens/dashboard/widgets/stats_grid.dart';
import 'package:rad_mysvcs/screens/dashboard/widgets/subscribers_card.dart';
import 'package:rad_mysvcs/screens/dashboard_design_screen.dart';
import 'package:rad_mysvcs/api/dashboard_api.dart' show RevenuePeriod;
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'sim_el/sim_harness.dart';
import 'visual_perm/visual_perm_harness.dart' as vp;

Map<String, dynamic> _state({
  String role = 'manager',
  bool canEdit = true,
  String mode = 'same',
  String source = 'page',
  Map<String, dynamic>? design,
  Map<String, dynamic>? employees,
}) =>
    {
      'success': true,
      'role': role,
      'canEdit': canEdit,
      if (role == 'employee') 'mode': mode,
      'source': source,
      'design': design ?? DashDesign.defaults().toJson(),
      if (role == 'manager') 'employees': employees ?? {'mode': mode, 'design': null},
    };

const _stats = SubscribersStats(
  total: 340, active: 254, online: 258, offline: 66, expired: 86, nearExpiry: 36, onlineNoPlan: 9, disabled: 16, neglected: 12, debtors: 41,
);

List<String> _rowLabels(WidgetTester t) {
  final rows = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_RingStatRow');
  final out = <(double, String)>[];
  for (final e in rows.evaluate()) {
    final texts = find.descendant(of: find.byWidget(e.widget), matching: find.byType(Text)).evaluate().map((x) => (x.widget as Text).data ?? '').toList();
    out.add((t.getTopLeft(find.byWidget(e.widget)).dy, texts.first));
  }
  out.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final r in out) r.$2];
}

void main() {
  // ───────────────────────── النموذج ─────────────────────────
  group('النموذج', () {
    test('الافتراض = اليوم: كلّ الأقسام (إلّا المخفيّ بنطاق العرض)، الحالات الستّ، حلقة الاشتراك', () {
      final d = DashDesign.defaults(hidden: const {'revenue'});
      expect([for (final s in d.sections) s.$1], DashDesign.sectionKeys);
      expect(d.sectionOn('revenue'), isFalse);
      expect(d.sectionOn('wallet'), isTrue);
      expect(d.shownStatuses, ['active', 'online', 'offline', 'expired', 'near', 'nonet']);
      expect(d.shape, DashShape.subRing);
      expect((d.walletBalance, d.walletDebts, d.revenuePeriod), (true, true, DashPeriod.day));
    });

    test('fromJson كالخادم: المجهول يسقط، المكرّر مرّة، الناقص يُلحق بآخره بافتراضه، والغريب إلى الافتراض', () {
      final d = DashDesign.fromJson({
        'sections': [
          {'k': 'activities', 'on': true},
          {'k': 'evil', 'on': true},
          {'k': 'activities', 'on': false},
          'x',
        ],
        'statuses': [
          {'k': 'debtors', 'on': true},
          {'k': 'online', 'on': 1},
        ],
        'shape': 'pie',
        'wallet': {'debts': false},
        'revenuePeriod': 'year',
      })!;
      expect([for (final s in d.sections) s.$1], ['activities', 'subscribers', 'traffic', 'wallet', 'revenue', 'packages', 'wa_banner']);
      expect(d.sections.first, ('activities', true));
      expect(d.statuses.take(2).toList(), [('debtors', true), ('online', false)]);
      expect(d.statuses.length, DashDesign.statusKeys.length);
      expect(d.shape, DashShape.subRing);
      expect((d.walletBalance, d.walletDebts), (true, false));
      expect(d.revenuePeriod, DashPeriod.day);
      for (final bad in [null, 'x', 7, <Object>[]]) {
        expect(DashDesign.fromJson(bad), isNull, reason: '$bad');
      }
    });

    test('toJson ثمّ fromJson = نفسه، والمساواة بالقيمة', () {
      final d = DashDesign.defaults().copyWith(shape: DashShape.nums, walletBalance: false, revenuePeriod: DashPeriod.month);
      expect(DashDesign.fromJson(d.toJson()), d);
      expect(DashDesign.fromJson(d.toJson()).hashCode, d.hashCode);
      expect(d == DashDesign.defaults(), isFalse);
    });

    test('حال الخادم: المدير بخياره، والموظّف بخيار مديره؛ ردٌّ بلا تصميم ⇒ null', () {
      final m = DashDesignState.fromJson(_state(employees: {'mode': 'custom', 'design': DashDesign.defaults().copyWith(shape: DashShape.bar).toJson()}))!;
      expect(m.isEmployee, isFalse);
      expect(m.employeesMode, DashEmpMode.custom);
      expect(m.employeesDesign!.shape, DashShape.bar);
      final e = DashDesignState.fromJson(_state(role: 'employee', canEdit: false, mode: 'own', source: 'own'))!;
      expect((e.isEmployee, e.canEdit, e.mode, e.source), (true, false, DashEmpMode.own, 'own'));
      expect(DashDesignState.fromJson({'success': true}), isNull);
      expect(DashDesignState.fromJson({'success': false, 'design': {}}), isNull);
    });
  });

  // ───────────────────────── البطاقة ─────────────────────────
  group('البطاقة', () {
    setUpAll(simSetUpAll);
    tearDown(PermissionsService.debugReset);

    Future<void> pumpCard(WidgetTester t, Widget card, {double width = 390, double scale = 1.0}) async {
      await simSetUp();
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpSim(t, SimVariant(width, dark: false), home: (_) => Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [card])));
    }

    testWidgets('الافتراض = صفوف اليوم الستّ بترتيبها والحلقة', (t) async {
      await pumpCard(t, const SubscribersCard(stats: _stats));
      expect(_rowLabels(t), ['فعّال', 'متصل الآن', 'غير متصل', 'منتهي', 'قاربوا الانتهاء', 'بدون نت']);
      expect(find.byWidgetPredicate((w) => w.runtimeType.toString() == '_Ring'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('الحالات المختارة بترتيبها — معطّل ومهمَل ومدينون — والمجهول «—»', (t) async {
      const unknown = SubscribersStats(total: 340, active: 254, online: 258, offline: 66, expired: 86, nearExpiry: 36, onlineNoPlan: 9, disabled: 16);
      await pumpCard(t, const SubscribersCard(stats: unknown, statuses: ['disabled', 'neglected', 'debtors', 'active']));
      expect(_rowLabels(t), ['معطّل', 'مهمَل', 'المدينون', 'فعّال']);
      expect(find.text('—'), findsNWidgets(2), reason: 'مهمَل ومدينون بلا عددٍ معروف');
      expect(find.text('16'), findsOneWidget);
    });

    testWidgets('موظّفٌ أُخفيت عنه الديون: لا صفّ «مدينون» ولو اختاره', (t) async {
      PermissionsService.debugSet(isEmployee: true, hidden: {'debts'});
      await pumpCard(t, const SubscribersCard(stats: _stats, statuses: ['debtors', 'online']));
      expect(_rowLabels(t), ['متصل الآن']);
    });

    for (final shape in DashShape.values) {
      for (final (w, sc) in [(320.0, 1.2), (390.0, 1.0)]) {
        testWidgets('الشكل ${shape.name} بعرض ${w.toInt()} وخطّ ×$sc: بلا قصٍّ ولا فيض', (t) async {
          await pumpCard(
            t,
            SubscribersCard(stats: _stats, shape: shape, statuses: const ['active', 'online', 'offline', 'expired', 'near', 'nonet', 'disabled', 'neglected', 'debtors']),
            width: w,
            scale: sc,
          );
          expect(t.takeException(), isNull);
          if (shape == DashShape.nums) {
            expect(find.text('340'), findsOneWidget, reason: 'الكلّ أوّل خانة');
            expect(find.byWidgetPredicate((x) => x.runtimeType.toString() == '_RingStatRow'), findsNothing);
          } else {
            expect(_rowLabels(t).length, 9);
          }
          if (shape == DashShape.connRing) expect(find.byWidgetPredicate((x) => x.runtimeType.toString() == '_SegRing'), findsOneWidget);
          if (shape == DashShape.bar) expect(find.textContaining('٪'), findsNWidgets(2));
        });
      }
    }
  });

  // ───────────────────────── الرئيسيّة ─────────────────────────
  group('الرئيسيّة', () {
    setUpAll(vp.visualSetUpAll);

    Future<void> open(WidgetTester t, Map<String, dynamic>? design) async {
      await vp.visualSetUp(vp.s1bSasOwner);
      vp.VisualServer.dashDesign = design;
      await vp.pumpVisual(t, vp.phone, home: (_) => const DashboardScreen());
      await vp.settle(t);
    }

    Future<void> drain(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      await vp.visualTearDown();
    }

    double top(WidgetTester t, Finder f) => t.getTopLeft(f.first).dy;

    testWidgets('خادمٌ أقدم (٤٠٤): الرئيسيّة كما كانت — المشتركون ثمّ الرصيد ثمّ الإيرادات والباقات', (t) async {
      await open(t, null);
      expect(find.byType(SubscribersCard), findsOneWidget);
      expect(top(t, find.byType(SubscribersCard)) < top(t, find.byType(StatsGrid)), isTrue);
      expect(top(t, find.byType(StatsGrid)) < top(t, find.byType(MoneyTabsCard)), isTrue);
      expect(t.widget<SubscribersCard>(find.byType(SubscribersCard)).statuses, SubscribersCard.defaultStatuses);
      await drain(t);
    });

    testWidgets('التصميم: الترتيب والحالات والشكل والنصف والفترة', (t) async {
      final d = DashDesign.defaults().copyWith(
        sections: [('revenue', true), ('subscribers', true), ('wallet', true), ('packages', true), ('activities', true), ('wa_banner', true)],
        statuses: [('disabled', true), ('neglected', true), ('online', true), for (final k in DashDesign.statusKeys) if (!['disabled', 'neglected', 'online'].contains(k)) (k, false)],
        shape: DashShape.connRing,
        walletDebts: false,
        revenuePeriod: DashPeriod.month,
      );
      await open(t, _state(design: d.toJson()));
      expect(top(t, find.byType(MoneyTabsCard)) < top(t, find.byType(SubscribersCard)), isTrue, reason: 'الإيرادات أوّلاً');
      expect(top(t, find.byType(SubscribersCard)) < top(t, find.byType(StatsGrid)), isTrue);
      final card = t.widget<SubscribersCard>(find.byType(SubscribersCard));
      expect(card.statuses, ['disabled', 'neglected', 'online']);
      expect(card.shape, DashShape.connRing);
      expect(t.widget<StatsGrid>(find.byType(StatsGrid)).debtHidden, isTrue);
      expect(t.widget<StatsGrid>(find.byType(StatsGrid)).balanceHidden, isFalse);
      expect(t.widget<MoneyTabsCard>(find.byType(MoneyTabsCard)).revenuePeriod, RevenuePeriod.month);
      // الفترة المفتوحة فعلاً (لا الخاصّيّة وحدها): زرّ «شهري» هو المختار
      final tabs = find.byWidgetPredicate((w) => w is PillTabs<RevenuePeriod>);
      expect(tabs, findsWidgets);
      expect(t.widget<PillTabs<RevenuePeriod>>(tabs.first).current, RevenuePeriod.month);
      expect(t.takeException(), isNull);
      await drain(t);
    });

    testWidgets('الحاسبة: بلا تصميمٍ محفوظ أشرطة الحالات كما كانت، وبتصميمٍ محفوظ حالاته بترتيبها', (t) async {
      AppPlatform.debugIsDesktop = true;
      addTearDown(() => AppPlatform.debugIsDesktop = null);
      Future<DeskStatusBars> bars(Map<String, dynamic> state) async {
        await vp.visualSetUp(vp.s1bSasOwner);
        vp.VisualServer.dashDesign = state;
        await vp.pumpVisual(t, const vp.VisualDevice('_desk', Size(1280, 860), 1), home: (_) => const DashboardScreen());
        await vp.settle(t);
        return t.widget<DeskStatusBars>(find.byType(DeskStatusBars));
      }

      expect((await bars(_state(source: 'default'))).statuses, isNull, reason: 'الافتراض = أشرطة الحاسبة اليوم');
      await drain(t);
      final d = DashDesign.defaults().copyWith(statuses: [
        ('disabled', true),
        ('online', true),
        for (final k in DashDesign.statusKeys)
          if (!['disabled', 'online'].contains(k)) (k, false),
      ]);
      expect((await bars(_state(design: d.toJson()))).statuses, ['disabled', 'online']);
      expect(t.takeException(), isNull);
      await drain(t);
    });

    testWidgets('قسمٌ مطفأ بالتصميم لا يُرسم ولا يُجلب', (t) async {
      final d = DashDesign.defaults().copyWith(sections: [for (final k in DashDesign.sectionKeys) (k, k != 'subscribers')]);
      await open(t, _state(design: d.toJson()));
      expect(find.byType(SubscribersCard), findsNothing);
      expect(find.byType(StatsGrid), findsOneWidget);
      await drain(t);
    });

    testWidgets('حفظٌ من الإعدادات (المخزن) يُرسم الآن بلا إعادة فتح', (t) async {
      await open(t, _state());
      expect(t.widget<SubscribersCard>(find.byType(SubscribersCard)).shape, DashShape.subRing);
      DashDesignStore.set(DashDesignState.fromJson(_state(design: DashDesign.defaults().copyWith(shape: DashShape.nums).toJson()))!);
      await vp.settle(t, seconds: 2);
      expect(t.widget<SubscribersCard>(find.byType(SubscribersCard)).shape, DashShape.nums);
      await drain(t);
    });
  });

  // ───────────────────────── الإعدادات ─────────────────────────
  group('الإعدادات', () {
    setUpAll(simSetUpAll);
    tearDown(() {
      DashDesignStore.reset();
      PermissionsService.debugReset();
    });

    Future<SimServer> open(WidgetTester t, Map<String, dynamic>? state, {double width = 390, double scale = 1.0}) async {
      final server = await simSetUp();
      if (state != null) server.reply('GET', '/api/v2/dashboard-design', 200, state);
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpSim(t, SimVariant(width, dark: false), home: (_) => const DashboardDesignScreen());
      await t.pumpAndSettle();
      return server;
    }

    Finder save() => find.byKey(const ValueKey('dash-design-save'));
    bool saveEnabled(WidgetTester t) => t.widget<TextButton>(save()).onPressed != null;

    Future<void> tapKey(WidgetTester t, String k) async {
      await t.ensureVisible(find.byKey(ValueKey(k)));
      await t.pumpAndSettle();
      await t.tap(find.byKey(ValueKey(k)));
      await t.pumpAndSettle();
    }

    testWidgets('المدير: «معطّل» يُضاف، والحفظ يرسل التصميم ويحدّث الرئيسيّة', (t) async {
      final server = await open(t, _state());
      expect(saveEnabled(t), isFalse, reason: 'لا تغيير بعد');
      await tapKey(t, 'dash-st-disabled-check');
      expect(saveEnabled(t), isTrue);
      final saved = DashDesign.defaults().copyWith(statuses: [
        for (final s in DashDesign.defaults().statuses) s.$1 == 'disabled' ? ('disabled', true) : s,
      ]);
      server.reply('PUT', '/api/v2/dashboard-design', 200, _state(design: saved.toJson()));
      await t.tap(save());
      await t.pumpAndSettle();
      final body = server.bodies('PUT', '/api/v2/dashboard-design').single;
      final sent = DashDesign.fromJson(body['design'])!;
      expect(sent.shownStatuses, ['active', 'online', 'offline', 'expired', 'near', 'nonet', 'disabled']);
      expect(DashDesignStore.state.value!.design, saved);
      expect(find.text('حُفظ — الرئيسيّة تغيّرت'), findsOneWidget);
      expect(saveEnabled(t), isFalse);
    });

    testWidgets('الشكل والترتيب والنصف والفترة والجاهز تصل الطلبَ نفسه', (t) async {
      final server = await open(t, _state());
      await tapKey(t, 'dash-shape-nums');
      await tapKey(t, 'dash-wallet-debts');
      await tapKey(t, 'dash-seg-الشهر');
      // الترتيب: «الإيرادات» إلى أعلى الأقسام (المقبض يستدعي هذا نفسه)
      final secList = find.descendant(of: find.byKey(const ValueKey('dash-design-mine')), matching: find.byType(ReorderableListView)).first;
      t.widget<ReorderableListView>(secList).onReorderItem!(3, 0);
      await t.pumpAndSettle();
      server.reply('PUT', '/api/v2/dashboard-design', 200, _state());
      await t.tap(save());
      await t.pumpAndSettle();
      final d = DashDesign.fromJson(server.bodies('PUT', '/api/v2/dashboard-design').single['design'])!;
      expect(d.shape, DashShape.nums);
      expect(d.walletDebts, isFalse);
      expect(d.revenuePeriod, DashPeriod.month);
      expect([for (final s in d.sections) s.$1].take(4).toList(), ['revenue', 'subscribers', 'traffic', 'wallet']);
      expect(d.sections.last.$1, 'wa_banner', reason: 'الواتساب خارج القائمة ويبقى بآخرها');
    });

    testWidgets('«التحصيل» الجاهز ثمّ «إرجاع الرئيسيّة كما كانت» ⇒ يُرسل null', (t) async {
      final server = await open(t, _state(design: DashDesign.defaults().copyWith(shape: DashShape.bar).toJson()));
      await tapKey(t, 'dash-preset-collect');
      final card = t.widget<SubscribersCard>(find.byType(SubscribersCard).first);
      expect(card.statuses, ['debtors', 'expired', 'disabled', 'neglected']);
      expect(card.shape, DashShape.nums);
      await tapKey(t, 'dash-reset');
      server.reply('PUT', '/api/v2/dashboard-design', 200, _state(source: 'default'));
      await t.tap(save());
      await t.pumpAndSettle();
      expect(server.bodies('PUT', '/api/v2/dashboard-design').single, {'design': null});
    });

    testWidgets('رئيسيّة الموظّفين: «تصميمٌ خاصٌّ بهم» يفتح محرّرهم ويُرسل الخيار والتصميم', (t) async {
      final server = await open(t, _state());
      await tapKey(t, 'dash-seg-رئيسيّة الموظّفين');
      expect(find.byKey(const ValueKey('dash-design-emps')), findsNothing);
      await tapKey(t, 'dash-mode-custom');
      expect(find.byKey(const ValueKey('dash-design-emps')), findsOneWidget);
      await tapKey(t, 'dash-shape-bar');
      server.reply('PUT', '/api/v2/dashboard-design/employees', 200,
          _state(employees: {'mode': 'custom', 'design': DashDesign.defaults().copyWith(shape: DashShape.bar).toJson()}));
      await t.tap(save());
      await t.pumpAndSettle();
      final b = server.bodies('PUT', '/api/v2/dashboard-design/employees').single;
      expect(b['mode'], 'custom');
      expect(DashDesign.fromJson(b['design'])!.shape, DashShape.bar);
      expect(server.calls('PUT', '/api/v2/dashboard-design'), isEmpty, reason: 'رئيسيّة المدير لم تُمسّ');
    });

    testWidgets('«كلّ موظّفٍ يصمّم لنفسه»: الخيار وحده بلا تصميم', (t) async {
      final server = await open(t, _state());
      await tapKey(t, 'dash-seg-رئيسيّة الموظّفين');
      await tapKey(t, 'dash-mode-own');
      server.reply('PUT', '/api/v2/dashboard-design/employees', 200, _state(employees: {'mode': 'own', 'design': null}));
      await t.tap(save());
      await t.pumpAndSettle();
      expect(server.bodies('PUT', '/api/v2/dashboard-design/employees').single, {'mode': 'own'});
    });

    testWidgets('الموظّف بلا إذن مديره: مقفلٌ بسببه، بلا حفظٍ ولا طلب', (t) async {
      final server = await open(t, _state(role: 'employee', canEdit: false, mode: 'same'));
      expect(find.text('تصميم الرئيسيّة يحدّده مديرك'), findsOneWidget);
      expect(save(), findsNothing);
      expect(find.byKey(const ValueKey('dash-design-mine')), findsNothing);
      expect(find.byType(SubscribersCard), findsOneWidget, reason: 'رئيسيّته كما يراها');
      expect(server.calls('PUT', '/api/v2/dashboard-design'), isEmpty);
    });

    testWidgets('الموظّف بإذن مديره: لنفسه وحده، بلا تبويب الموظّفين', (t) async {
      final server = await open(t, _state(role: 'employee', canEdit: true, mode: 'own', source: 'page'));
      expect(find.byKey(const ValueKey('dash-seg-رئيسيّة الموظّفين')), findsNothing);
      await tapKey(t, 'dash-shape-connRing');
      server.reply('PUT', '/api/v2/dashboard-design', 200,
          _state(role: 'employee', canEdit: true, mode: 'own', source: 'own', design: DashDesign.defaults().copyWith(shape: DashShape.connRing).toJson()));
      await t.tap(save());
      await t.pumpAndSettle();
      expect(DashDesign.fromJson(server.bodies('PUT', '/api/v2/dashboard-design').single['design'])!.shape, DashShape.connRing);
      expect(DashDesignStore.state.value!.source, 'own');
    });

    testWidgets('رفض الخادم: رسالته، والمخزن كما كان', (t) async {
      final server = await open(t, _state());
      await tapKey(t, 'dash-shape-bar');
      server.reply('PUT', '/api/v2/dashboard-design', 403, {'success': false, 'code': 'DESIGN_LOCKED', 'message': 'تصميم الرئيسيّة يحدّده مديرك'});
      await t.tap(save());
      await t.pumpAndSettle();
      expect(find.text('تصميم الرئيسيّة يحدّده مديرك'), findsOneWidget);
      expect(DashDesignStore.state.value, isNull);
      expect(saveEnabled(t), isTrue, reason: 'التعديل باقٍ ليعيد المحاولة');
    });

    testWidgets('خادمٌ أقدم أو تعذّر: سطرٌ يقول ذلك بلا حفظ', (t) async {
      await open(t, null);
      expect(find.text('تعذّر جلب التصميم — اسحب للتحديث'), findsOneWidget);
      expect(save(), findsNothing);
    });

    for (final tab in [0, 1]) {
      testWidgets('٣٢٠ بخطٍّ ×١٫٢ (${tab == 0 ? 'رئيسيّتي' : 'الموظّفون'}): بلا فيض', (t) async {
        await open(t, _state(), width: 320, scale: 1.2);
        if (tab == 1) {
          await tapKey(t, 'dash-seg-رئيسيّة الموظّفين');
          await tapKey(t, 'dash-mode-custom');
        }
        expect(t.takeException(), isNull);
      });
    }
  });
}
