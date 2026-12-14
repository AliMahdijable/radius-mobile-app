import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/extend_sheet.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// المالك ١٤ ديسمبر (الحاسوب والهاتف، نافذة «تمديد المشترك»): «الباقة التمديد كانما ميكدر يختار او النظام ميطلع مختاره بزر الرديو بتن».
///
/// السبب: الصفّ «مختار» حين `_selectedPkg == list[i]` — مقارنةٌ بهويّة الكائن، والقائمة تُبنى بكلّ build بـ`e.cast<String, dynamic>()`
/// (غلافٌ جديدٌ كلّ مرّة) ⇒ لا تصدق أبداً: لا صفّ يظهر مختاراً، لا الأوّل عند الفتح ولا ما ضُغط (الاختيار نفسه يُحفظ والتمديد يذهب به).
/// الآن المقارنة بالرقم. هذا الملفّ يفشل على `9c253abc` (قبل الإصلاح).
const _idx = '231';
const _optsPath = '/api/v2/subscribers/$_idx/extension-options';
const _extendPath = '/api/v2/subscribers/$_idx/extend';

Subscriber _sub() => Subscriber.fromJson({
      'idx': _idx,
      'username': 'user231',
      'firstname': 'كرار',
      'lastname': 'علي',
      'phone': '07701234567',
      'profile_id': 5,
      'profile_name': '20M',
      'expiration': '2026-12-10 18:00:00',
      'remaining_days': -4,
    });

Map<String, dynamic> _opts() => {
      'success': true,
      'data': {
        'idx': _idx,
        'current_profile_id': 5,
        'current_profile_name': '20M',
        'manager_balance': 500000,
        'reward_points_balance': 0,
        'packages': [
          {'id': 9, 'name': 'تمديد يوم', 'price': 1000, 'reward_points_required': 0, 'duration': 1},
          {'id': 10, 'name': 'تمديد أسبوع', 'price': 5000, 'reward_points_required': 0, 'duration': 7},
          {'id': 11, 'name': 'تمديد شهر', 'price': 15000, 'reward_points_required': 0, 'duration': 30},
        ],
      },
    };

void main() {
  late SimServer server;

  setUpAll(simSetUpAll);

  setUp(() async {
    server = await simSetUp(secure: {'auth.admin_id': '1', 'auth.admin_username': 'admin'});
    PermissionsService.debugSet(isEmployee: false);
    ProviderService.debugSet(null);
  });

  tearDown(PermissionsService.debugReset);

  Future<void> open(WidgetTester t, SimVariant v) async {
    await pumpSim(t, v, home: (_) => simLauncher((ctx) => showExtendSheet(ctx, _sub())));
    await simOpen(t);
  }

  Finder row(String id) => find.byKey(ValueKey('extend-pkg-$id'));

  /// زرّ الاختيار كما رُسم في الصفّ: الدائرة الممتلئة بعلامة ✓ = مختار.
  bool shownSelected(String id) =>
      find.descendant(of: row(id), matching: find.byIcon(LucideIcons.circleCheck300)).evaluate().isNotEmpty;

  List<String> selectedRows() => ['9', '10', '11'].where(shownSelected).toList();

  Future<void> tapRow(WidgetTester t, String id) async {
    await t.ensureVisible(row(id));
    await t.tap(row(id));
    await t.pumpAndSettle();
  }

  for (final v in const [SimVariant(390, dark: false), SimVariant(320, dark: true)]) {
    testWidgets('زرّ الاختيار يتبع الباقة @${v.tag}: الأولى عند الفتح، ثمّ ما يُضغط وحده — والتمديد بها', (t) async {
      server.reply('GET', _optsPath, 200, _opts());
      server.reply('POST', _extendPath, 200, {'success': true, 'message': 'تم'});
      await open(t, v);

      expect(row('9'), findsOneWidget);
      expect(selectedRows(), ['9'], reason: 'عند الفتح الأولى مختارة (كان: لا صفّ مختار)');

      await tapRow(t, '10');
      expect(selectedRows(), ['10'], reason: 'المضغوطة وحدها مختارة (كان: لا شيء يتغيّر بالرسم)');

      await tapRow(t, '11');
      expect(selectedRows(), ['11']);

      // إعادة رسمٍ أخرى (ضغطٌ على الصفّ نفسه) لا تُسقط الاختيار
      await tapRow(t, '11');
      expect(selectedRows(), ['11']);

      await tapRow(t, '10');
      expect(selectedRows(), ['10']);

      await t.ensureVisible(find.text('تمديد الآن'));
      await t.tap(find.text('تمديد الآن'));
      await t.pumpAndSettle();
      final b = server.bodies('POST', _extendPath).single;
      expect(b['profile_id'], '10', reason: 'التمديد يذهب بالباقة الظاهرة مختارة');
      await simDrain(t);
    });
  }
}
