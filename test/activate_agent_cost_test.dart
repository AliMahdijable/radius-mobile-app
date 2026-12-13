import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «سعر شرائك» في نافذة التفعيل (١٣ ديسمبر ٢٠٢٦ — الخادم 2aca3fdf): `agent_cost` في activation-data (ساس فور) أو للباقة المختارة
/// في `packages` (ايرث لنك والشركات المُضافة) — حين كتبه المدير وحده.
///
/// - غيابه ⇒ النافذة كما كانت حرفاً («سعر الشراء» = كلفة الشركة، بلا تنبيه).
/// - وجوده ⇒ «سعر شرائك» مكان كلفة الشركة.
/// - السعر أقلّ منه ⇒ تنبيهٌ بلا منع: التفعيل يُرسَل كما هو، بلا أيّ حقلٍ جديد في الطلب.
const _v = SimVariant(390, dark: false);
const _idx = '55';

Map<String, dynamic> _sas({Object? agent, num price = 46000}) => {
      'success': true,
      'data': {
        'user_price': price,
        'price_after_discount': price,
        'base_price': price,
        'profile_name': 'Family',
        'profile_id': 4,
        'profile_duration': '30',
        'current_balance': 0,
        'manager_balance': 0,
        'manager_cost': 17500,
        if (agent != null) 'agent_cost': agent,
      },
    };

Map<String, dynamic> _el({Object? agent}) => {
      'success': true,
      'data': {
        'provider': 'earthlink',
        'user_price': 30000,
        'price_after_discount': 30000,
        'base_price': 30000,
        'profile_name': 'Economy',
        'profile_id': 12,
        'current_balance': 0,
        'manager_balance': 100000,
        'manager_cost': 17500,
        'activation_methods': {'credit': true, 'deposit': true, 'card': true},
        'packages': [
          {'id': 12, 'name': 'Economy', 'price': 30000, 'cost': 17500, if (agent != null) 'agent_cost': agent},
          {'id': 13, 'name': 'Plus', 'price': 40000, 'cost': 22000},
        ],
      },
    };

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': 'jt:6836', 'auth.admin_username': 'admin@jt'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
  });

  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  Future<void> open(WidgetTester t) async {
    final sub = Subscriber.fromJson({'idx': _idx, 'username': 'ali@net', 'firstname': 'علي', 'profile_id': 4, 'profile_name': 'Family'});
    await pumpSim(t, _v, home: (_) => Scaffold(
          body: Builder(builder: (c) => Center(child: TextButton(onPressed: () => showActivateSheet(c, sub), child: const Text('open')))),
        ));
    await t.tap(find.text('open'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Future<void> submit(WidgetTester t) async {
    final f = find.text('تجديد الآن');
    await t.ensureVisible(f.last);
    await t.pumpAndSettle();
    await t.tap(f.last);
    await t.pumpAndSettle();
  }

  List<Map<String, dynamic>> activations() => server.bodies('POST', '/api/v2/subscribers/$_idx/activate');

  testWidgets('ساس فور بلا agent_cost: كما كانت — كلفة الشركة 17,500 ولا «سعر شرائك» ولا تنبيه', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _sas());
    await open(t);
    expect(find.text('سعر شرائك'), findsNothing);
    expect(find.text('IQD 17,500'), findsOneWidget);
    expect(find.byKey(const ValueKey('below-agent-cost')), findsNothing);
    await simDrain(t);
  });

  testWidgets('ساس فور بسعر شرائك 25,000 (أقلّ من السعر): يظهر مكان كلفة الشركة، بلا تنبيه', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _sas(agent: 25000));
    await open(t);
    expect(find.text('سعر شرائك'), findsOneWidget);
    expect(find.text('IQD 25,000'), findsOneWidget);
    expect(find.text('IQD 17,500'), findsNothing, reason: 'سعره الحقيقيّ لا سعر الشركة');
    expect(find.byKey(const ValueKey('below-agent-cost')), findsNothing);
    await simDrain(t);
  });

  testWidgets('ساس فور: السعر 46,000 أقلّ من سعر شرائك 50,000 ⇒ تنبيهٌ، والتفعيل يُرسل كما كان', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _sas(agent: 50000));
    server.reply('POST', '/api/v2/subscribers/$_idx/activate', 200, {'success': true, 'data': {'new_balance': -46000}});
    await open(t);
    expect(find.byKey(const ValueKey('below-agent-cost')), findsOneWidget);
    expect(find.textContaining('أقلّ من سعر شرائك'), findsOneWidget);
    await submit(t);
    final b = activations().single;
    expect(b.keys.where((k) => k.toString().contains('agent')), isEmpty, reason: 'لا حقل جديد في طلب المال');
    await simDrain(t);
  });

  testWidgets('ايرث لنك: «سعر شرائك» للباقة المختارة من packages، والتنبيه حين السعر أقلّ منه', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _el(agent: 35000));
    await open(t);
    expect(find.text('سعر شرائك'), findsOneWidget);
    expect(find.text('IQD 35,000'), findsOneWidget);
    expect(find.byKey(const ValueKey('below-agent-cost')), findsOneWidget, reason: '30,000 < 35,000');
    await simDrain(t);
  });

  testWidgets('ايرث لنك بلا agent_cost: «كلفة الباقة المختارة» كما كانت', (t) async {
    server.reply('GET', '/api/v2/subscribers/$_idx/activation-data', 200, _el());
    await open(t);
    expect(find.text('سعر شرائك'), findsNothing);
    expect(find.byKey(const ValueKey('below-agent-cost')), findsNothing);
    await simDrain(t);
  });
}
