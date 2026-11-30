import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/reports_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/app_modules.dart';
import 'package:rad_mysvcs/screens/reports/v2/finance_view.dart';
import 'package:rad_mysvcs/screens/reports/widgets/finance_logs.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/extend_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/subscriber_card_v3.dart';
import 'package:rad_mysvcs/services/employee_visibility.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/widgets/package_picker_field.dart';

import 'sim_el/sim_harness.dart';

/// «يرى سعر الباقة وكلفتها» (٣٠ نوفمبر — المالك: «كلفة الباقة والسعر المطلوب تكون من صلاحيه المدير اخفاءاها ع الموظف»):
/// موظّفٌ أطفأ مديره عنه السعر لا يرى المبلغ المطلوب ولا سعر الباقة ولا الخصم ولا كلفة الباقة ولا الأرباح — والتفعيل يعمل كما كان
/// (السعر يرجع مع الطلب أساساً للحساب، فالأرقام بالطلب ولا تُعرض). صاحب الحساب والموظّف الذي يرى: كلّ شيءٍ كما كان حرفاً.
///
/// أسعارٌ مميّزة لا تساوي أيّ شريحةٍ جزئيّة (٥ آلاف…٥٠ ألفاً) فلا يختلط رقمٌ ظاهرٌ بمخفيّ.
const _idx = '77';
const _actPath = '/api/v2/subscribers/$_idx/activation-data';
const _activatePath = '/api/v2/subscribers/$_idx/activate';
const _optsPath = '/api/v2/subscribers/$_idx/extension-options';
const _priceTexts = ['37,000', '33,000', '4,000', '31,000'];

Subscriber _sub() => Subscriber.fromJson({
      'idx': _idx,
      'username': 'ali.price',
      'firstname': 'علي',
      'lastname': 'السعر',
      'profile_id': 7,
      'profile_name': 'Fiber 37',
      'price': 37000,
      'expiration': '2026-12-20 18:00:00',
      'remaining_days': 20,
    });

/// نافذة تفعيل ساس فور: السعر 37,000 وخصمه 4,000 ⇒ 33,000، وكلفة المدير 31,000، والمشترك مديون 6,500.
Map<String, dynamic> _act() => {
      'success': true,
      'data': {
        'username': 'ali.price',
        'units': 1,
        'user_price': 37000,
        'base_price': 37000,
        'discount_amount': 4000,
        'price_after_discount': 33000,
        'price_source': 'normal',
        'manager_cost': 31000,
        'profile_id': 7,
        'profile_name': 'Fiber 37',
        'profile_duration': '30',
        'current_balance': -6500,
        'manager_balance': 900000,
      },
    };

Map<String, dynamic> _opts() => {
      'success': true,
      'data': {
        'idx': _idx,
        'current_profile_id': 7,
        'current_profile_name': 'Fiber 37',
        'manager_balance': 900000,
        'reward_points_balance': 0,
        'packages': [
          {'id': 9, 'name': 'Fiber 37 — شهر', 'price': 37000, 'reward_points_required': 0, 'duration': 30},
        ],
      },
    };

void _employee({bool hidePrices = true, Set<String> also = const {}}) => PermissionsService.debugSet(
      isEmployee: true,
      permissions: const {
        'subscribers.view': true,
        'subscribers.activate': true,
        'subscribers.extend': true,
        'packages.view': true,
        'discounts.view': true,
        'discounts.manage': true,
        'subscriber_prices.view': true,
        'subscriber_prices.manage': true,
        'reports.financial': true,
      },
      hidden: {if (hidePrices) 'prices', ...also},
    );

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'owner'});
    ProviderService.debugSet(null);
  });

  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  // ─────────────────────────── الصنف نفسه ───────────────────────────
  test('hiddenFrom يعرف «prices» السادس، وSees.prices للموظّف وحده، وSees.price يكتب «مخفي»', () {
    expect(kSeeCategories, {'debts', 'usernames', 'phones', 'counts', 'balance', 'prices'});
    expect(hiddenFrom(['prices', 'x']), {'prices'});
    _employee();
    expect(Sees.prices, isFalse);
    expect([Sees.debts, Sees.usernames, Sees.phones, Sees.counts, Sees.balance], everyElement(isTrue), reason: 'الباقي كما هو');
    expect(Sees.price('37,000 د.ع'), kHiddenWord);
    _employee(hidePrices: false);
    expect(Sees.prices, isTrue);
    expect(Sees.price('37,000 د.ع'), '37,000 د.ع');
    PermissionsService.debugSet(isEmployee: false, hidden: {'prices'});
    expect(Sees.prices, isTrue, reason: 'صاحب الحساب يرى دائماً');
  });

  // ─────────────────────────── نافذة التفعيل ───────────────────────────
  Future<void> openActivate(WidgetTester t, {SimVariant v = const SimVariant(390, dark: false)}) async {
    await pumpSim(t, v, home: (_) => simLauncher((ctx) => showActivateSheet(ctx, _sub())));
    await simOpen(t);
  }

  testWidgets('التفعيل: «المبلغ المطلوب» مخفي، ولا سعر الشراء ولا الخصم ولا «الدين بعد» — والطلب يحمل السعر كما كان', (t) async {
    _employee();
    server.reply('GET', _actPath, 200, _act());
    server.reply('POST', _activatePath, 200, {'success': true, 'message': 'تم'});
    await openActivate(t);
    expect(find.text(kHiddenWord), findsWidgets, reason: 'بمكان المبلغ المطلوب');
    for (final p in _priceTexts) {
      expect(find.textContaining(p), findsNothing, reason: '$p رقم سعرٍ أو كلفة');
    }
    expect(find.text('سعر الشراء'), findsNothing);
    expect(find.textContaining('الخصم'), findsNothing);
    expect(find.textContaining('بعد التفعيل'), findsNothing, reason: '«الدين بعد» = قبله ± السعر');
    expect(find.textContaining('6,500'), findsWidgets, reason: 'الدين الحاليّ ليس سعراً — يبقى (صنف الديون منفصل)');
    expect(find.textContaining('900,000'), findsWidgets, reason: 'رصيد الصفحة صنفٌ آخر — يبقى');
    // الجزئيّ: السلّم كاملاً — القصّ عند السعر يكشف حدّه (33,000 ⇒ كان يقف عند 30,000)
    await t.tap(find.text('جزئي'));
    await t.pumpAndSettle();
    expect(find.text('40,000'), findsOneWidget);
    expect(find.text('50,000'), findsOneWidget);
    await t.tap(find.text('40,000'));
    await t.pumpAndSettle();
    await t.tap(find.text('تجديد الآن'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    final body = server.bodies('POST', _activatePath).single;
    expect(body['paymentType'], 'partial-cash');
    expect(body['partialAmount'], 40000);
    final ad = body['activationData'] as Map;
    expect([ad['user_price'], ad['base_price']], [37000, 37000], reason: 'السعر يرجع مع الطلب أساساً للحساب — لم يُمسّ');
    await simDrain(t);
  });

  for (final who in ['owner', 'employee']) {
    testWidgets('التفعيل لـ$who الذي يرى: الأرقام كلّها كما كانت (السعر والأصليّ المشطوب والكلفة والخصم)', (t) async {
      if (who == 'owner') {
        PermissionsService.debugSet(isEmployee: false, hidden: {'prices'});
      } else {
        _employee(hidePrices: false);
      }
      server.reply('GET', _actPath, 200, _act());
      await openActivate(t);
      expect(find.textContaining('33,000'), findsWidgets, reason: '$who: المبلغ المطلوب');
      expect(find.textContaining('37,000'), findsWidgets, reason: '$who: الأصليّ مشطوباً');
      expect(find.textContaining('31,000'), findsWidgets, reason: '$who: سعر الشراء');
      expect(find.textContaining('4,000'), findsWidgets, reason: '$who: الخصم');
      expect(find.text(kHiddenWord), findsNothing, reason: who);
      await simDrain(t);
    });
  }

  for (final (v, scale) in const [
    (SimVariant(320, dark: true), 1.0),
    (SimVariant(320, dark: false), 1.2),
    (SimVariant(360, dark: true), 1.2)
  ]) {
    testWidgets('التفعيل بالسعر المخفيّ @${v.tag}×$scale: لا فيضان ولا استثناء', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      _employee();
      server.reply('GET', _actPath, 200, _act());
      await openActivate(t, v: v);
      expect(t.takeException(), isNull);
      expect(find.text(kHiddenWord), findsWidgets);
      await t.tap(find.text('جزئي'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await simDrain(t);
    });
  }

  // ─────────────────────────── التمديد ───────────────────────────
  for (final hide in [true, false]) {
    testWidgets('التمديد hide=$hide: المبلغ المطلوب «مخفي» ولا سعر بجانب الخيار — ولمن يرى 37,000', (t) async {
      _employee(hidePrices: hide);
      server.reply('GET', _optsPath, 200, _opts());
      await pumpSim(t, const SimVariant(390, dark: false), home: (_) => simLauncher((ctx) => showExtendSheet(ctx, _sub())));
      await simOpen(t);
      expect(find.textContaining('37,000'), hide ? findsNothing : findsWidgets);
      expect(find.text(kHiddenWord), hide ? findsWidgets : findsNothing);
      await simDrain(t);
    });
  }

  // ─────────────────────────── الكرت وقائمة الباقات ───────────────────────────
  testWidgets('كرت المشترك: اسم الباقة بلا سعرها للموظّف المخفيّ عنه — وبسعرها لغيره', (t) async {
    for (final hide in [true, false]) {
      _employee(hidePrices: hide);
      await pumpSim(t, const SimVariant(390, dark: false),
          home: (_) => Scaffold(
              body: ListView(children: [SubscriberCardV3(sub: _sub(), selected: false, onTap: () {}, onLongPress: () {})])));
      await t.pumpAndSettle();
      expect(find.text('Fiber 37'), findsOneWidget);
      expect(find.textContaining('37,000'), hide ? findsNothing : findsOneWidget, reason: 'hide=$hide');
    }
  });

  for (final hide in [true, false]) {
    testWidgets('قائمة اختيار الباقة hide=$hide: لا سعر بجانب أيّ باقة حين يُخفى', (t) async {
      _employee(hidePrices: hide);
      await pumpSim(t, const SimVariant(390, dark: false),
          home: (_) => Scaffold(
                body: Center(
                  child: PackagePickerField(
                    options: const [
                      PackageOption(id: '7', name: 'Fiber 37', price: 37000),
                      PackageOption(id: '8', name: 'Fiber 45', price: 45500),
                    ],
                    selectedId: '7',
                    onSelected: (_) {},
                  ),
                ),
              ));
      await t.pumpAndSettle();
      expect(find.textContaining('37,000'), hide ? findsNothing : findsWidgets, reason: 'الحقل hide=$hide');
      await t.tap(find.byType(PackagePickerField));
      await t.pumpAndSettle();
      expect(find.textContaining('45,500'), hide ? findsNothing : findsWidgets, reason: 'الورقة hide=$hide');
      expect(find.textContaining('Fiber 45'), findsWidgets);
    });
  }

  // ─────────────────────────── الأقسام ───────────────────────────
  testWidgets('الأقسام: الباقات والخصومات وأسعار المشتركين مقفلةٌ بمكانها حين يُخفى السعر — ومفتوحةٌ لمن يرى', (t) async {
    await pumpSim(t, const SimVariant(390, dark: false), home: (_) => const SizedBox());
    Map<String, AppModule> byId() => {for (final m in buildAppModules()) m.id: m};
    _employee();
    var m = byId();
    for (final id in ['packages', 'discounts', 'subscriber_prices']) {
      expect(m[id], isNotNull, reason: '$id بمكانه');
      expect(m[id]!.isLocked, isTrue, reason: '$id مقفل');
    }
    _employee(hidePrices: false);
    m = byId();
    for (final id in ['packages', 'discounts', 'subscriber_prices']) {
      expect(m[id]!.isLocked, isFalse, reason: '$id مفتوح لمن يرى');
    }
  });

  // ─────────────────────────── التقرير الماليّ ───────────────────────────
  test('التقرير الماليّ: «الصافي» لا «صافي الربح بعد كلفة الباقات»، ولا بطاقة الكلفة ولا سطرها — ولمن يرى كما كان', () {
    const withCost =
        FinanceKPIs(activateCashSum: 1000, activateNonCashSum: 400, expensesSum: 200, packageCost: PackageCostKpis(sum: 300));
    const log =
        FinanceLog(id: 1, actionType: 'SUBSCRIBER_ACTIVATE', amount: 37000, createdAt: '2026-11-30 10:00:00', packageCost: 31000);
    _employee();
    expect(FinanceView.hero(withCost, null).label, 'الصافي');
    expect(FinanceView.heroNote(withCost), isNot(contains('300')), reason: 'صيغة الصافي بلا الكلفة');
    expect(FinanceView.heroNotes(withCost), isEmpty);
    expect(FinanceView.kpis(withCost, null).map((k) => k.id), isNot(contains(FinanceKpiIds.packageCost)));
    expect(FinanceLogs.costLine(log), isNull);
    _employee(hidePrices: false);
    expect(FinanceView.hero(withCost, null).label, 'صافي الربح بعد كلفة الباقات');
    expect(FinanceView.kpis(withCost, null).map((k) => k.id), contains(FinanceKpiIds.packageCost));
    expect(FinanceLogs.costLine(log), contains('31,000'));
  });
}
