import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/extend_sheet.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// ١٥ ديسمبر — المالك: «الافتراضي التمديد على نقاط التشجيعية» ثمّ «بحيث تخلي النقاط بالبداية» (بعد اختيار «غيّر الافتراضي للنقاط»):
/// نافذة التمديد تعرض «النقاط» أوّل خيار ومختارةً افتراضاً حين تصلح (الباقة بنقاط ورصيد نقاطك يكفيها)، وإلّا «الرصيد» — لا افتراضٌ
/// يقف بالزرّ معطّلاً. واختيار الوكيل بيده يبقى ولو غيّر الباقة.
const _idx = '77';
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

Map<String, dynamic> _ext({num points = 40, List<Map<String, dynamic>>? packages}) => {
      'success': true,
      'data': {
        'idx': _idx,
        'current_profile_id': 3,
        'current_profile_name': 'Fiber 50',
        'manager_balance': 1505000,
        'reward_points_balance': points,
        'packages': packages ??
            [
              {'id': 4, 'name': 'Fiber 75', 'price': 45000, 'reward_points_required': 30, 'duration': 30},
            ],
      },
    };

String _label(WidgetTester t) =>
    t.widgetList<Text>(find.descendant(of: find.byKey(_row), matching: find.byType(Text))).first.data ?? '';

SheetChoiceTiles _tiles(WidgetTester t) => t.widget<SheetChoiceTiles>(find.byType(SheetChoiceTiles));

void main() {
  late SimServer server;
  setUpAll(simSetUpAll);
  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '1', 'auth.admin_username': 'admin'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
  });
  tearDown(PermissionsService.debugReset);

  Future<void> open(WidgetTester t) async {
    await pumpSim(t, const SimVariant(390, dark: false), home: (_) => simLauncher((ctx) => showExtendSheet(ctx, _sub())));
    await simOpen(t);
  }

  testWidgets('١ النقاط أوّل خيار ومختارة افتراضاً حين تكفي (40 ≥ 30)', (t) async {
    server.reply('GET', _optsPath, 200, _ext());
    await open(t);
    final tiles = _tiles(t);
    expect(tiles.labels.first, startsWith('النقاط'));
    expect(tiles.labels.last, 'الرصيد');
    expect(tiles.selectedIndex, 0);
    expect(_label(t), 'النقاط المتبقية');
    await simDrain(t);
  });

  testWidgets('٢ نقاطك لا تكفي (25 < 30) ⇒ الرصيد افتراضاً، والنقاط تبقى أوّل خيار', (t) async {
    server.reply('GET', _optsPath, 200, _ext(points: 25));
    await open(t);
    expect(_tiles(t).labels.first, startsWith('النقاط'));
    expect(_tiles(t).selectedIndex, 1);
    expect(_label(t), 'المتبقي من رصيدك تقريباً');
    await simDrain(t);
  });

  testWidgets('٣ باقةٌ بلا نقاط ⇒ الرصيد افتراضاً', (t) async {
    server.reply('GET', _optsPath, 200, _ext(packages: [
      {'id': 4, 'name': 'Fiber 75', 'price': 45000, 'reward_points_required': 0, 'duration': 30},
    ]));
    await open(t);
    expect(_tiles(t).selectedIndex, 1);
    expect(_label(t), 'المتبقي من رصيدك تقريباً');
    await simDrain(t);
  });

  testWidgets('٤ تبديل الباقة يتبعه الافتراض، واختيار الوكيل بيده يبقى', (t) async {
    server.reply('GET', _optsPath, 200, _ext(packages: [
      {'id': 4, 'name': 'Fiber 75', 'price': 45000, 'reward_points_required': 30, 'duration': 30},
      {'id': 5, 'name': 'Fiber 100', 'price': 60000, 'reward_points_required': 90, 'duration': 30},
    ]));
    await open(t);
    expect(_tiles(t).selectedIndex, 0, reason: 'Fiber 75: 40 ≥ 30 ⇒ النقاط');
    // باقةٌ لا تكفيها النقاط ⇒ الرصيد تلقائيّاً
    await t.ensureVisible(find.text('Fiber 100'));
    await t.tap(find.text('Fiber 100'));
    await t.pumpAndSettle();
    expect(_tiles(t).selectedIndex, 1);
    // رجوعٌ للتي تكفيها ⇒ النقاط ثانيةً
    await t.ensureVisible(find.text('Fiber 75').first);
    await t.tap(find.text('Fiber 75').first);
    await t.pumpAndSettle();
    expect(_tiles(t).selectedIndex, 0);
    // الوكيل يختار الرصيد بيده ⇒ يبقى ولو غيّر الباقة
    await t.ensureVisible(find.text('الرصيد'));
    await t.tap(find.text('الرصيد'));
    await t.pumpAndSettle();
    expect(_tiles(t).selectedIndex, 1);
    await t.ensureVisible(find.text('Fiber 100'));
    await t.tap(find.text('Fiber 100'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Fiber 75').first);
    await t.tap(find.text('Fiber 75').first);
    await t.pumpAndSettle();
    expect(_tiles(t).selectedIndex, 1, reason: 'اختياره بيده لا يُبدَّل');
    await simDrain(t);
  });
}
