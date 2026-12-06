import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/extend_sheet.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';
import 'package:rad_mysvcs/theme/colors.dart';

import 'sim_el/sim_harness.dart';

/// «المتبقي من رصيدك» (٦ ديسمبر — المالك: «اي سويه بالتطبيق هم… حتى نضيفها للتحديث الجاي»، كالموقع 8c8a328e): سطرٌ محايد تحت «بعد
/// التفعيل/التمديد» = رصيدك أنت بعد العمليّة (لا رصيد المشترك). ساس فور: رصيد المدير − المبلغ المطلوب (manager_cost) بالرصيد لا بالكارت؛
/// موقع الشحن: المحفظة − مبلغه؛ ايرث لنك بالإيداع: الإيداع − كلفة المختارة؛ فايبر اكس: المحفظة − الكلفة؛ المُضافة بلا سطر؛ التمديد
/// «تقريباً» (سعر القائمة) أو «النقاط المتبقية». لمن يرى الرصيد والسعر وحده.
const _idx = '77';
const _actPath = '/api/v2/subscribers/$_idx/activation-data';
const _optsPath = '/api/v2/subscribers/$_idx/extension-options';
const _row = ValueKey('wallet-after');

Subscriber _sub() => Subscriber.fromJson({
      'idx': _idx,
      'username': 'ali77',
      'firstname': 'علي',
      'lastname': 'حسن',
      'phone': '07701234567',
      'profile_id': 3,
      'profile_name': 'Fiber 50',
      'expiration': '2026-12-01 18:00:00',
      'remaining_days': -5,
    });

Map<String, dynamic> _sas({num balance = 1505000, Object? cost = 18000, Map<String, dynamic> extra = const {}}) => {
      'success': true,
      'data': {
        'idx': _idx,
        'username': 'ali77',
        'profile_id': 3,
        'profile_name': 'Fiber 50',
        'user_price': 35000,
        'price_after_discount': 35000,
        'base_price': 35000,
        'current_balance': -45000,
        'manager_balance': balance,
        'manager_cost': cost,
        'reward_points': 2,
        ...extra,
      },
    };

Map<String, dynamic> _plugin(String provider, {num balance = 120000, Map<String, dynamic> extra = const {}}) => {
      'success': true,
      'data': {
        'idx': _idx,
        'username': 'ali77',
        'provider': provider,
        if (provider != 'fiberx' && provider != 'earthlink') 'provider_label': 'نبض',
        'profile_id': 7,
        'profile_name': 'Fiber 40',
        'user_price': 40000,
        'price_after_discount': 40000,
        'base_price': 40000,
        'current_balance': -45000,
        'manager_balance': balance,
        'expiration': '2026-12-01 18:00:00',
        'package_change_allowed': true,
        'packages': [
          {'id': 7, 'name': 'Fiber 40', 'price': 40000, 'cost': 32000},
          {'id': 8, 'name': 'Fiber 60', 'price': 60000, 'cost': 48000},
        ],
        ...extra,
      },
    };

Map<String, dynamic> _ext({num balance = 1505000, num points = 25, num price = 45000, num need = 30, String? provider, String? mode}) => {
      'success': true,
      'data': {
        'idx': _idx,
        if (provider != null) 'provider': provider,
        if (mode != null) 'mode': mode,
        'current_profile_id': 3,
        'current_profile_name': 'Fiber 50',
        'manager_balance': balance,
        'reward_points_balance': points,
        'packages': [
          {'id': 4, 'name': 'Fiber 75', 'price': price, 'reward_points_required': need, 'duration': 30},
        ],
      },
    };

void _employee(Set<String> hidden) => PermissionsService.debugSet(
      isEmployee: true,
      permissions: const {
        'subscribers.view': true,
        'subscribers.activate': true,
        'subscribers.extend': true,
        'packages.view': true,
      },
      hidden: hidden,
    );

/// نصوص السطر (العنوان والقيمة) ولون قيمته.
({String label, String value, Color? color}) _read(WidgetTester t) {
  final texts = t.widgetList<Text>(find.descendant(of: find.byKey(_row), matching: find.byType(Text))).toList();
  return (label: texts.first.data ?? '', value: texts.last.data ?? '', color: texts.last.style?.color);
}

/// بلا محارف العزل (LRI/PDI) — للمقارنة.
String _plain(String s) => s.replaceAll(RegExp('[\u2066-\u2069]'), '');

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '1', 'auth.admin_username': 'admin'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
  });

  tearDown(PermissionsService.debugReset);

  Future<void> openAct(WidgetTester t, {SimVariant v = const SimVariant(390, dark: false)}) async {
    await pumpSim(t, v, home: (_) => simLauncher((ctx) => showActivateSheet(ctx, _sub())));
    await simOpen(t);
  }

  Future<void> openExt(WidgetTester t, {SimVariant v = const SimVariant(390, dark: false)}) async {
    await pumpSim(t, v, home: (_) => simLauncher((ctx) => showExtendSheet(ctx, _sub())));
    await simOpen(t);
  }

  group('التفعيل', () {
    for (final v in const [SimVariant(390, dark: false), SimVariant(320, dark: true)]) {
      testWidgets('ساس فور @${v.tag}: «المتبقي من رصيدك» = الرصيد − سعر الشراء، بلون محايد', (t) async {
        server.reply('GET', _actPath, 200, _sas());
        await openAct(t, v: v);
        expect(find.byKey(_row), findsOneWidget);
        final r = _read(t);
        expect(r.label, 'المتبقي من رصيدك');
        expect(_plain(r.value), 'IQD 1,487,000', reason: '1,505,000 − 18,000');
        expect(find.byType(SheetResultBanner), findsNWidgets(2), reason: '«الدين بعد التفعيل» كما كان + سطر رصيدك');
        await simDrain(t);
      });
    }

    testWidgets('رصيدٌ بالسالب (أدمن رئيسيّ/آجل): الناقص قبل الرقم وبالأحمر', (t) async {
      server.reply('GET', _actPath, 200, _sas(balance: -110378803));
      await openAct(t);
      final r = _read(t);
      expect(_plain(r.value), 'IQD −110,396,803');
      expect(r.color, AppTone.danger.fill);
      await simDrain(t);
    });

    testWidgets('بلا سعر شراء من الخادم (لا نعرف ما يُخصم) ⇒ لا سطر', (t) async {
      server.reply('GET', _actPath, 200, _sas(cost: null));
      await openAct(t);
      expect(find.byKey(_row), findsNothing);
      await simDrain(t);
    });

    testWidgets('الكارت: رصيدك لا ينقص ⇒ يختفي السطر، ويعود مع «رصيد»', (t) async {
      server.reply('GET', _actPath, 200, _sas(extra: {
        'activation_methods': {'credit': true, 'card': true},
        'cards': {'enabled': true, 'profile_id': 3, 'profile_name': 'Fiber 50', 'available': 3},
      }));
      await openAct(t);
      expect(find.byKey(_row), findsOneWidget);
      await t.ensureVisible(find.text('كارت (3)'));
      await t.tap(find.text('كارت (3)'));
      await t.pumpAndSettle();
      expect(find.byKey(_row), findsNothing);
      await t.ensureVisible(find.text('رصيد'));
      await t.tap(find.text('رصيد'));
      await t.pumpAndSettle();
      expect(find.byKey(_row), findsOneWidget);
      await simDrain(t);
    });

    for (final hidden in const [
      {'balance'},
      {'prices'},
    ]) {
      testWidgets('موظّفٌ أُخفي عنه ${hidden.first} ⇒ لا سطر', (t) async {
        _employee(hidden);
        server.reply('GET', _actPath, 200, _sas());
        await openAct(t);
        expect(find.byKey(_row), findsNothing);
        await simDrain(t);
      });
    }

    testWidgets('موظّفٌ يرى الرصيد والسعر ⇒ السطر كالمالك', (t) async {
      _employee(const {});
      server.reply('GET', _actPath, 200, _sas());
      await openAct(t);
      expect(_plain(_read(t).value), 'IQD 1,487,000');
      await simDrain(t);
    });

    testWidgets('موقع الشحن (الجزيرة): «المتبقي من محفظتك» = رصيد الموقع − مبلغه', (t) async {
      server.reply('GET', _actPath, 200, _sas(balance: 400000, cost: 30000, extra: {
        'pay_rail': {
          'on': true, 'ok': true, 'balance': 400000, 'amount': 30000,
          'option': {'id': 'p1', 'name': 'Fiber 50'},
          'options': [{'id': 'p1', 'name': 'Fiber 50'}],
          'own_cards': 2, 'requires_otp': false, 'loan_available': false, 'external_card': true,
        },
        'activation_methods': {'credit': true, 'card': true},
        'cards': {'enabled': true, 'profile_id': 3, 'profile_name': 'Fiber 50', 'available': 2},
      }));
      await openAct(t);
      final r = _read(t);
      expect(r.label, 'المتبقي من محفظتك');
      expect(_plain(r.value), 'IQD 370,000');
      await simDrain(t);
    });

    testWidgets('ايرث لنك بالإيداع: الإيداع − كلفة المختارة؛ بالكارت لا سطر', (t) async {
      final d = _plugin('earthlink', balance: 250000);
      server.reply('GET', _actPath, 200, d);
      await openAct(t);
      final r = _read(t);
      expect(r.label, 'المتبقي من رصيدك');
      expect(_plain(r.value), 'IQD 218,000', reason: '250,000 − 32,000 (كلفة Fiber 40)');
      await t.ensureVisible(find.text('كارت'));
      await t.tap(find.text('كارت'));
      await t.pumpAndSettle();
      expect(find.byKey(_row), findsNothing);
      await simDrain(t);
    });

    testWidgets('فايبر اكس: «المتبقي من محفظتك» = المحفظة − الكلفة (ما تُخصم به فعلاً)', (t) async {
      server.reply('GET', _actPath, 200, _plugin('fiberx'));
      await openAct(t);
      final r = _read(t);
      expect(r.label, 'المتبقي من محفظتك');
      expect(_plain(r.value), 'IQD 88,000', reason: '120,000 − 32,000');
      await simDrain(t);
    });

    testWidgets('الشركات المُضافة: لا نعرف ما يُخصم بدقّة ⇒ لا سطر', (t) async {
      // ولو أرسل الخادم كلفةً وسعر شراء — ما تخصمه الشركة المُضافة من «رصيدك فيها» لا نعرفه بدقّة (حدّ المحفظة بالوطني مثلاً)
      server.reply('GET', _actPath, 200, _plugin('nabd', extra: {'manager_cost': 20000}));
      await openAct(t);
      expect(find.byKey(_row), findsNothing);
      await simDrain(t);
    });
  });

  group('التمديد', () {
    for (final v in const [SimVariant(390, dark: false), SimVariant(320, dark: true)]) {
      testWidgets('بالرصيد @${v.tag}: «المتبقي من رصيدك تقريباً» = الرصيد − سعر الباقة', (t) async {
        server.reply('GET', _optsPath, 200, _ext());
        await openExt(t, v: v);
        final r = _read(t);
        expect(r.label, 'المتبقي من رصيدك تقريباً');
        expect(_plain(r.value), 'IQD 1,460,000');
        await simDrain(t);
      });
    }

    testWidgets('بالنقاط: «النقاط المتبقية» بإشارتها (25 − 30) وبالأحمر', (t) async {
      server.reply('GET', _optsPath, 200, _ext());
      await openExt(t);
      await t.ensureVisible(find.text('النقاط (30)'));
      await t.tap(find.text('النقاط (30)'));
      await t.pumpAndSettle();
      final r = _read(t);
      expect(r.label, 'النقاط المتبقية');
      expect(_plain(r.value), '−5 نقطة');
      expect(r.color, AppTone.danger.fill);
      await simDrain(t);
    });

    testWidgets('ايرث لنك (نقطةٌ لكلّ ٢٤ ساعة): «النقاط المتبقية» = 5 − 1', (t) async {
      server.reply('GET', _optsPath, 200, _ext(provider: 'earthlink', balance: 0, points: 5, price: 0, need: 1));
      await openExt(t);
      final r = _read(t);
      expect(r.label, 'النقاط المتبقية');
      expect(_plain(r.value), '4 نقطة');
      await simDrain(t);
    });

    testWidgets('المدّة بلا كلفة (الشركات المُضافة) ⇒ لا سطر', (t) async {
      // ولو جاءت الباقة بسعرٍ ونقاط (خادمٌ أقدم/أحدث) — المدّة بلا كلفة لا رصيد يُخصم منه
      server.reply('GET', _optsPath, 200, _ext(mode: 'days', balance: 50000, points: 10, price: 1000, need: 1));
      await openExt(t);
      expect(find.byKey(_row), findsNothing);
      await simDrain(t);
    });

    testWidgets('موظّفٌ أُخفي عنه الرصيد ⇒ لا سطر', (t) async {
      _employee(const {'balance'});
      server.reply('GET', _optsPath, 200, _ext());
      await openExt(t);
      expect(find.byKey(_row), findsNothing);
      await simDrain(t);
    });
  });
}
