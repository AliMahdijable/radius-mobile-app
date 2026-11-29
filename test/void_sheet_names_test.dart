import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/op_voids_api.dart' show OpKind;
import 'package:rad_mysvcs/screens/subscribers/sheets/op_void_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/payment_void_sheet.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'sim_el/sim_harness.dart';

/// «ما يراه الموظّف» بنافذتي «إلغاء تسديد» و«إلغاء إضافة دين/رصيد» (٢٩ نوفمبر — المالك «اي صلحه» على اليوزر الظاهر لموظّفٍ أُخفي
/// عنه): العنوان الفرعيّ لمن يرى اليوزرات كما كان حرفاً (اليوزر)، ولموظّفٍ أُخفي عنه اليوزر الاسم العربيّ — ومن لا اسم له، أو اسمه هو
/// يوزره (Subscriber.fullName يرجع اليوزر لمن لا اسم له) — «بلا اسم». الطلب يرسل اليوزر كما كان (expectSubscriber لم يُمسّ).
void main() {
  setUpAll(simSetUpAll);

  setUp(() async {
    final server = await simSetUp(secure: {'auth.admin_id': '2251', 'auth.admin_username': 'admin@test'});
    server.reply('GET', '/api/v2/payment-voids/preview/101', 404, {'success': false, 'message': 'غير موجود'});
    server.reply('GET', '/api/v2/op-voids/preview/901', 404, {'success': false, 'message': 'غير موجود'});
  });

  tearDown(PermissionsService.debugReset);

  void owner() => PermissionsService.debugSet(isEmployee: false);
  void restricted() => PermissionsService.debugSet(isEmployee: true, permissions: const {'settlements.view': true}, hidden: const {'usernames'});

  Future<void> open(WidgetTester t, void Function(BuildContext c) show) async {
    await pumpSim(t, const SimVariant(390, dark: false), home: (_) => simLauncher(show), settle: false);
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.tap(find.text(simOpenLabel));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  }

  for (final (who, setPerms, name, user, want, not) in <(String, void Function(), String?, String, String, String?)>[
    ('صاحب الحساب', owner, 'علي حسن', 'maj.x', 'maj.x', 'علي حسن'),
    ('موظّفٌ مقيَّد', restricted, 'علي حسن', 'maj.x', 'علي حسن', 'maj.x'),
    ('موظّفٌ مقيَّد بلا اسم', restricted, null, 'maj.x', 'بلا اسم', 'maj.x'),
    ('موظّفٌ مقيَّد اسمه يوزره', restricted, 'maj.x', 'maj.x', 'بلا اسم', 'maj.x'),
  ]) {
    testWidgets('«إلغاء تسديد» — $who: «$want»', (t) async {
      setPerms();
      await open(t, (c) => showPaymentVoidSheet(c, paymentId: 101, amount: 25000, subscriber: user, name: name));
      expect(find.textContaining(want), findsWidgets, reason: who);
      if (not != null) expect(find.textContaining(not), findsNothing, reason: '$who: لا «$not»');
      expect(t.takeException(), isNull);
      await close(t);
    });

    testWidgets('«إلغاء إضافة دين» — $who: «$want»', (t) async {
      setPerms();
      await open(t, (c) => showOpVoidSheet(c, opId: 901, kind: OpKind.addDebt, amount: 20000, subscriber: user, name: name));
      expect(find.textContaining(want), findsWidgets, reason: who);
      if (not != null) expect(find.textContaining(not), findsNothing, reason: '$who: لا «$not»');
      expect(t.takeException(), isNull);
      await close(t);
    });
  }
}
