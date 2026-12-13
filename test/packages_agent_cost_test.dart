import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/packages_api.dart';
import 'package:rad_mysvcs/screens/packages/packages_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «سعر شرائك» (١٣ ديسمبر ٢٠٢٦ — الخادم 2aca3fdf، server/agentPackageCosts.js). المالك: «اكو وكلاء شركاتهم كاتبه سعر الكارت مثلا
/// ايرث لنك ب ١٧ونص بس هم يبعون على وكلاء بسعر ٢٥ الف… نخلي الوكيل يحدد سعر شراء الكارت عليه؟ اختياري بالتسعير» ثمّ «اي ابدي، من الآن
/// فقط وكل مدير يكتب سعره». الخادم يرسل `agent_cost` (ولو null) لكلّ باقة و`agent_cost_enabled` لصفحة المدير نفسه وحده:
///
/// - الحقل يظهر بجانب «سعر البيع» بقيمته المحفوظة، والفارغ بتلميح «سعر الشركة».
/// - الحفظ يرسل `agent_cost` لكلّ باقة: المعدَّل، والممسوح null، وغير الملموس كما قُرئ؛ والصفر الصريح 0 لا فراغ.
/// - سعر البيع أقلّ من سعر الشراء ⇒ تنبيهٌ على البطاقة، والحفظ ممكن.
/// - خادمٌ بلا الحقل (مطفأ، موظّف، تسعير فرعيّ) ⇒ لا خانة، والحفظ بلا `agent_cost` كما كان حرفاً.
const _v = SimVariant(390, dark: false);
const _priceListPost = '/api/v2/price-list';
const _self = '/api/v2/price-list/6836';

Map<String, Object?> _row(int id, String name, int userPrice, {Object? agent = _absent}) => {
      'id': id,
      'profile_id': id,
      'name': name,
      'profile_name': name,
      'user_price': userPrice,
      'price': userPrice,
      'cost': 0,
      if (!identical(agent, _absent)) 'agent_cost': agent,
    };
const Object _absent = Object();

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': 'jt:6836', 'auth.admin_username': 'admin@jt'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
    server.reply('GET', '/api/v2/managers', 200, {'success': true, 'data': []});
    server.on('POST', _priceListPost, (_) => const SimReply(200, {'success': true, 'data': {'count': 2}}));
  });

  tearDown(() {
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  Future<void> open(WidgetTester t) async {
    await pumpSim(t, _v, home: (_) => const PackagesScreen());
    expect(t.takeException(), isNull);
  }

  Finder fields() => find.byType(TextField);

  Future<void> type(WidgetTester t, int index, String value) async {
    await t.enterText(fields().at(index), value);
    await t.pumpAndSettle();
  }

  Future<List<Map>> save(WidgetTester t) async {
    await t.tap(find.byIcon(LucideIcons.save300));
    await t.pumpAndSettle();
    return (server.bodies('POST', _priceListPost).last['priceList'] as List).cast<Map>();
  }

  test('Package.fromJson: الحقل الغائب ⇒ لا خانة، وnull ⇒ خانةٌ فارغة', () {
    final off = Package.fromJson(Map<String, dynamic>.from(_row(1, 'A', 1)))!;
    expect((off.agentCostOn, off.agentCost), (false, null));
    final empty = Package.fromJson(Map<String, dynamic>.from(_row(1, 'A', 1, agent: null)))!;
    expect((empty.agentCostOn, empty.agentCost), (true, null));
    final set = Package.fromJson(Map<String, dynamic>.from(_row(1, 'A', 1, agent: 25000)))!;
    expect((set.agentCostOn, set.agentCost), (true, 25000));
  });

  testWidgets('مفعّل: «سعر شرائك» بجانب سعر البيع، والحفظ يرسل المعدَّل والممسوح (null) وغير الملموس كما قُرئ', (t) async {
    server.reply('GET', _self, 200, {
      'success': true,
      'agent_cost_enabled': true,
      'data': [
        _row(101, 'Economy', 30000, agent: 25000),
        _row(102, 'Family', 45000, agent: null),
        _row(103, 'Gold', 60000, agent: 40000),
      ],
    });
    await open(t);
    expect(find.text('سعر شرائك'), findsNWidgets(3));
    expect(fields(), findsNWidgets(6), reason: 'سعر البيع + سعر الشراء لكلّ باقة');
    String textOf(int i) => t.widget<TextField>(fields().at(i)).controller!.text;
    expect([textOf(1), textOf(3), textOf(5)], ['25,000', '', '40,000'], reason: 'المحفوظ بقيمته والفارغ فارغ');
    expect(t.widget<TextField>(fields().at(3)).decoration!.hintText, 'سعر الشركة', reason: 'الفارغ بتلميح سعر الشركة');
    expect(find.text('سعر البيع أقلّ من سعر شرائك'), findsNothing);

    await type(t, 1, '26000'); // Economy
    await type(t, 3, '20000'); // Family: سعرٌ جديد
    await type(t, 5, ''); // Gold: مسح ⇒ سعر الشركة
    final items = await save(t);
    expect({for (final i in items) i['profile_id']: i['agent_cost']}, {101: 26000, 102: 20000, 103: null});
    expect(items.every((i) => i.containsKey('agent_cost')), isTrue);
    expect({for (final i in items) i['profile_id']: i['user_price']}, {101: 30000, 102: 45000, 103: 60000},
        reason: 'سعر البيع كما هو');
    await simDrain(t);
  });

  testWidgets('سعر البيع أقلّ من سعر الشراء ⇒ تنبيهٌ على البطاقة والحفظ ممكن؛ الصفر الصريح يُرسل 0', (t) async {
    server.reply('GET', _self, 200, {
      'success': true,
      'agent_cost_enabled': true,
      'data': [
        _row(101, 'Economy', 20000, agent: 25000),
        _row(102, 'Family', 45000, agent: null),
      ],
    });
    await open(t);
    expect(find.byKey(const ValueKey('below-agent-101')), findsOneWidget);
    expect(find.byKey(const ValueKey('below-agent-102')), findsNothing);
    // يرفع سعر البيع ⇒ يزول التنبيه
    await type(t, 0, '26000');
    expect(find.byKey(const ValueKey('below-agent-101')), findsNothing);
    // يكتب سعر شراءٍ أعلى من سعر البيع ⇒ يظهر
    await type(t, 3, '50000');
    expect(find.byKey(const ValueKey('below-agent-102')), findsOneWidget);
    await type(t, 3, '0');
    expect(t.widget<TextField>(fields().at(3)).controller!.text, '0', reason: 'الصفر يبقى صفراً لا فراغاً');
    final items = await save(t);
    expect({for (final i in items) i['profile_id']: i['agent_cost']}, {101: 25000, 102: 0});
    expect(find.text('تمّ حفظ الأسعار'), findsOneWidget);
    await simDrain(t);
  });

  testWidgets('خادمٌ بلا الحقل (مطفأ/موظّف/فرعيّ): لا خانة، والحفظ بلا agent_cost كما كان حرفاً', (t) async {
    server.reply('GET', _self, 200, {
      'success': true,
      'data': [_row(101, 'Economy', 30000), _row(102, 'Family', 45000)],
    });
    await open(t);
    expect(find.text('سعر شرائك'), findsNothing);
    expect(fields(), findsNWidgets(2));
    await type(t, 0, '31000');
    final items = await save(t);
    expect(items.any((i) => i.containsKey('agent_cost')), isFalse);
    expect({for (final i in items) i['profile_id']: i['user_price']}, {101: 31000, 102: 45000});
    await simDrain(t);
  });

  testWidgets('شاشة ضيّقة 320: الحقلان بلا قصٍّ ولا فيض', (t) async {
    server.reply('GET', _self, 200, {
      'success': true,
      'agent_cost_enabled': true,
      'data': [_row(101, 'Economy Plus Unlimited', 1500000, agent: 1250000)],
    });
    await pumpSim(t, const SimVariant(320, dark: true), home: (_) => const PackagesScreen());
    expect(t.takeException(), isNull);
    expect(find.text('سعر شرائك'), findsOneWidget);
    expect(t.widget<TextField>(fields().at(1)).controller!.text, '1,250,000');
    await simDrain(t);
  });
}
