import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/field_team_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/core/widgets/permission_locked.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/field_team/field_check_send.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «مهامّ الفحص» بصفحة المشترك (٩ ديسمبر — المالك: «او هو يسندها يدوي من يسوي فحص»):
///   • عنده مهمّة صيانةٍ مفتوحة ⇒ شارة «بالصيانة #N · حالها» تحت الأزرار.
///   • «المزيد ← الصيانة ← أرسل للصيانة» (ومعه رقم المفتوحة) ⇒ نافذة الإرسال بسطر المفتوحة.
///   • الموظّف بلا «الصيانة والمبيعات»: الصفّ مقفلٌ بمكانه ولا يفتح شيئاً؛ القسم مطفأٌ للصفحة ⇒ لا مجموعة.
Map<String, Object?> _row() => {
      'idx': '4411',
      'username': 'ali.k@sn',
      'firstname': 'علي',
      'lastname': 'كريم',
      'phone': '07801112233',
      'profile_name': 'Economy',
      'profile_id': 7,
      'expiration': '2026-12-30 10:00:00',
      'remaining_days': 20,
      'online_status': 1,
      'enabled': 1,
      'notes': '0',
    };

void main() {
  late SimServer server;
  setUpAll(simSetUpAll);
  setUp(() async {
    server = await simSetUp();
    SubscribersApi.clearAllCaches();
  });
  tearDown(() {
    FieldTeamState.debugSet(null);
    FieldOpenTasks.debugSet(null);
    PermissionsService.debugReset();
    ProviderService.debugSet(null);
  });

  const v = SimVariant(320, dark: false);
  Finder row() => find.byKey(const ValueKey('sub-send-maintenance'));

  Future<void> openDetail(WidgetTester t) async {
    final sub = Subscriber.fromJson(Map<String, dynamic>.from(_row()));
    await pumpSim(t, v, home: (_) => SubscriberDetailScreen(sub: sub), settle: false);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
  }

  Future<void> openMoreAt(WidgetTester t, Finder target) async {
    await t.tap(find.text('المزيد'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final sheet = find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first;
    await t.scrollUntilVisible(target, 160, scrollable: sheet);
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 4));
  }

  void noClipped(WidgetTester t, Finder scope, String where) {
    for (final e in find.descendant(of: scope, matching: find.byType(RichText)).evaluate()) {
      final ro = e.renderObject;
      if (ro is RenderParagraph && ro.didExceedMaxLines) fail('«${ro.text.toPlainText()}» مقصوص $where');
    }
  }

  testWidgets('المدير: شارة «بالصيانة» تحت الأزرار، و«أرسل للصيانة» برقم المفتوحة ⇒ النافذة بسطرها', (t) async {
    FieldTeamState.debugSet(const FieldSummary(available: true, canManage: true));
    FieldOpenTasks.debugSet({
      'i:4411': const FieldOpenTask(id: 102, status: 'on_way', statusLabel: 'في الطريق', source: 'check', staffName: 'أحمد علي'),
    });
    await openDetail(t);
    expect(find.byKey(const ValueKey('sub-field-open')), findsOneWidget);
    expect(find.text('بالصيانة #102 · في الطريق'), findsOneWidget);
    noClipped(t, find.byKey(const ValueKey('sub-field-open')), 'الشارة');

    await openMoreAt(t, row());
    expect(find.text('الصيانة'), findsOneWidget, reason: 'مجموعتها');
    expect(find.descendant(of: row(), matching: find.text('أرسل للصيانة')), findsOneWidget);
    expect(find.descendant(of: row(), matching: find.text('بالصيانة #102')), findsOneWidget);
    expect(find.descendant(of: row(), matching: find.byType(PermLockIcon)), findsNothing);
    noClipped(t, row(), 'صفّ الصيانة');
    await t.tap(row());
    await t.pump();
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(FieldCheckSendSheet), findsOneWidget);
    expect(find.text('عنده مهمّة مفتوحة #102'), findsOneWidget);
    expect(server.unhandled.where((k) => k.contains('/api/v2/field/tasks/from-check')), isEmpty, reason: 'لا إرسال قبل ضغطته');
    await close(t);
  });

  testWidgets('الموظّف بلا «الصيانة والمبيعات»: الصفّ مقفلٌ بمكانه بلا نافذة · القسم مطفأ ⇒ لا مجموعة ولا شارة', (t) async {
    FieldTeamState.debugSet(const FieldSummary(available: true, canManage: false));
    await openDetail(t);
    expect(find.byKey(const ValueKey('sub-field-open')), findsNothing);
    await openMoreAt(t, row());
    expect(find.descendant(of: row(), matching: find.byType(PermLockIcon)), findsOneWidget);
    await t.tap(row(), warnIfMissed: false);
    await t.pump(const Duration(seconds: 3));
    expect(find.byType(FieldCheckSendSheet), findsNothing);
    await close(t);

    FieldTeamState.debugSet(const FieldSummary(available: false, canManage: false));
    await openDetail(t);
    await t.tap(find.text('المزيد'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final sheet = find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first;
    // إلى آخر الشيت (القائمة كسولة): لا «أرسل للصيانة» في أيّ موضع
    for (var i = 0; i < 12; i++) {
      expect(row(), findsNothing);
      await t.drag(sheet, const Offset(0, -300));
      await t.pump(const Duration(milliseconds: 200));
    }
    expect(row(), findsNothing);
    expect(find.text('الصيانة'), findsNothing);
    await close(t);
  });
}
