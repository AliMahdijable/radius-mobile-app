import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/schedules_summary_api.dart' show schedFromJson;
import 'package:rad_mysvcs/screens/whatsapp/schedules_v2.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'schedules_v2/sched_server.dart';
import 'visual_perm/visual_perm_harness.dart';

/// «الرسائل المجدولة» (١٣ ديسمبر ٢٠٢٦) على ردود الخادم الحقيقيّ لصفحة المالك ٢ (test/schedules_v2/sched_server.dart):
///   • الملخّص يُقرأ كما يكتبه server/scheduleControls (الحالة، المواعيد، آخر تنفيذ، الأسبوع)، والأعداد تملؤه بعده.
///   • الرمز ⇒ ورقة الجدولتين ⇒ ورقة الإدارة: «ألغِ هذه المرّة» (بتاريخ أوّل موعدٍ يخرج فيه شيء)، «أوقف مؤقّتاً» (3 أيام)،
///     «أعد التشغيل»، و«إيقاف» بالتبديل القائم — كلٌّ بطلبه ونتيجته.
///   • الموظّف بلا «الجدولة»: الأزرار مقفلة ولا طلب. خادمٌ أقدم: لا رمز. الساس لا يُجلب: الموعد بلا عدد.
const _dev = VisualDevice('390', Size(390, 1400), 1);
final _now = DateTime(2026, 12, 13, 0, 20); // الأحد — 15 ديسمبر الثلاثاء

void main() {
  setUpAll(visualSetUpAll);

  late SchedServer srv;
  Future<void> up(WidgetTester t, {Map<String, bool>? employee, void Function(SchedServer)? tweak}) async {
    final vs = await visualSetUp(s1bSasOwner);
    srv = SchedServer(vs, now: _now);
    tweak?.call(srv);
    ApiClient.dio.httpClientAdapter = srv;
    if (employee != null) PermissionsService.debugSet(isEmployee: true, permissions: employee);
    SchedHintState.reset();
    SchedHintState.clock = () => _now;
    await pumpVisual(t, _dev, home: (_) => const Scaffold(body: Center(child: ScheduledChip())));
    await t.runAsync(() => SchedHintState.refresh(fresh: true));
    await settle(t, seconds: 1);
  }

  Future<void> down(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 2));
    await visualTearDown();
    SchedHintState.reset();
  }

  Finder k(String key) => find.byKey(ValueKey(key));
  SchedSummary item(SchedKind kind) => SchedHintState.data.value!.firstWhere((s) => s.kind == kind);

  test('الملخّص يُقرأ كما يكتبه الخادم', () {
    final j = jsonDecode(File('test/fixtures/schedules_summary_contract.json').readAsStringSync()) as Map<String, dynamic>;
    final items = [for (final m in j['items'] as List) schedFromJson(Map<String, dynamic>.from(m as Map))!];
    final exp = items.firstWhere((s) => s.kind == SchedKind.expiry);
    final debt = items.firstWhere((s) => s.kind == SchedKind.debt);
    expect(exp.state, SchedState.on);
    expect((exp.hour, exp.minute, exp.daysBefore), (16, 0, 3));
    expect(exp.upcoming.length, 7);
    expect(exp.upcoming.first.at, DateTime(2026, 12, 13, 16));
    expect(exp.upcoming.every((d) => d.count == null && d.runs), isTrue);
    expect((exp.last!.at, exp.last!.sent, exp.last!.failed), (DateTime(2026, 12, 12, 16), 2, 0));
    expect(exp.weekSent, 16);
    expect(debt.monthly, isTrue);
    expect(debt.monthDays, [15]);
    expect(debt.upcoming.first.at, DateTime(2026, 12, 15, 9));
    expect(debt.last!.sent, 49);
    expect(schedRule(debt), contains('يوم 15 من كلّ شهر'));
    expect(schedWho(exp), 'لمن ينتهي اشتراكه بعد 3 أيام');
  });

  testWidgets('الأعداد تملأ الملخّص: «قرب الانتهاء» يوماً يوماً، و«تذكير الدين» من معاينته', (t) async {
    await up(t);
    final exp = item(SchedKind.expiry);
    expect([for (final d in exp.upcoming) d.count], SchedServer.expiryCounts);
    expect(exp.firstSend!.at, DateTime(2026, 12, 15, 16));
    final debt = item(SchedKind.debt);
    expect(debt.upcoming.first.count, 53);
    expect((debt.debtors, debt.noPhone, debt.debtTotal), (56, 3, 2895000));
    expect(debt.message, contains('{debt_amount}'));
    expect(schedHintLine(exp, _now), allOf(contains('الثلاثاء'), contains('لمشتركَين')));
    expect(schedHintLine(debt, _now), allOf(contains('الثلاثاء'), contains('لـ53 مشتركاً')));
    // الرمز: عدد ما يعمل
    expect(find.descendant(of: k('sched-chip'), matching: find.text('2')), findsOneWidget);
    await down(t);
  });

  testWidgets('خادمٌ أقدم بلا المسار ⇒ لا رمز ولا خطأ', (t) async {
    await up(t, tweak: (s) => s.summaryMissing = true);
    expect(SchedHintState.data.value, isNull);
    expect(k('sched-chip'), findsNothing);
    await down(t);
  });

  testWidgets('الساس لا يُجلب ⇒ الموعد القادم بلا عدد («اليوم 4:00 مساءً»)', (t) async {
    await up(t, tweak: (s) => s.calendarDown = true);
    final exp = item(SchedKind.expiry);
    expect(exp.counted, isFalse);
    expect(exp.firstSend!.at, DateTime(2026, 12, 13, 16));
    expect(schedHintLine(exp, _now), startsWith('اليوم'));
    await down(t);
  });

  testWidgets('الرمز ⇒ الورقة ⇒ «ألغِ هذه المرّة» بتاريخ أوّل موعدٍ ثمّ «أرجِع»', (t) async {
    await up(t);
    await t.tap(k('sched-chip'));
    await settle(t, seconds: 1);
    expect(k('sched-list-sheet'), findsOneWidget);
    await t.tap(k('sched-hint-debt'));
    await settle(t, seconds: 1);
    expect(k('sched-manage'), findsOneWidget);
    expect(find.descendant(of: k('sched-next'), matching: find.text('53')), findsOneWidget);
    await t.ensureVisible(k('sched-skip'));
    await t.tap(k('sched-skip'));
    await settle(t, seconds: 1);
    await t.tap(k('sched-confirm'));
    await settle(t, seconds: 1);
    expect(srv.controls.single, {'adminId': 'supernet:12', 'scheduleType': 'debt_reminder', 'action': 'skip', 'date': '2026-12-15'});
    expect(item(SchedKind.debt).state, SchedState.skipNext);
    // الأعداد بقيت (البند الجديد يحمل عدد موعده)
    expect(item(SchedKind.debt).upcoming.first.count, 53);
    await t.ensureVisible(k('sched-unskip'));
    await t.tap(k('sched-unskip'));
    await settle(t, seconds: 1);
    expect(srv.controls.last['action'], 'unskip');
    expect(item(SchedKind.debt).state, SchedState.on);
    await down(t);
  });

  testWidgets('«أوقف مؤقّتاً» 3 أيام ثمّ «أعد التشغيل الآن»', (t) async {
    await up(t);
    await t.tap(k('sched-chip'));
    await settle(t, seconds: 1);
    await t.tap(k('sched-hint-expiry'));
    await settle(t, seconds: 1);
    await t.ensureVisible(k('sched-pause'));
    await t.tap(k('sched-pause'));
    await settle(t, seconds: 1);
    expect(k('sched-pause-sheet'), findsOneWidget);
    // «3 أيام» يفوّت الثلاثاء لمشتركَين (13 و14 بلا أحد، 15 لاثنين)
    expect(find.textContaining('يفوّت الثلاثاء لمشتركَين'), findsOneWidget);
    await t.tap(k('sched-pause-1'));
    await t.tap(k('sched-pause-go'));
    await settle(t, seconds: 1);
    expect(srv.controls.single, {'adminId': 'supernet:12', 'scheduleType': 'expiry_warning', 'action': 'pause', 'days': 3});
    expect(item(SchedKind.expiry).state, SchedState.paused);
    await t.ensureVisible(k('sched-resume'));
    await t.tap(k('sched-resume'));
    await settle(t, seconds: 1);
    expect(srv.controls.last['action'], 'resume');
    expect(item(SchedKind.expiry).state, SchedState.on);
    await down(t);
  });

  testWidgets('«إيقاف» بالتبديل القائم بعد تأكيد ⇒ الرمز يعدّ واحدة', (t) async {
    await up(t);
    await t.tap(k('sched-chip'));
    await settle(t, seconds: 1);
    await t.tap(k('sched-hint-expiry'));
    await settle(t, seconds: 1);
    await t.ensureVisible(k('sched-stop'));
    await t.tap(k('sched-stop'));
    await settle(t, seconds: 1);
    await t.tap(k('sched-confirm'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(t, seconds: 2);
    expect(srv.toggles.single, {'adminId': 'supernet:12', 'scheduleType': 'expiry_warning', 'isEnabled': false});
    expect(item(SchedKind.expiry).state, SchedState.off);
    expect(srv.controls, isEmpty);
    await down(t);
  });

  testWidgets('موظّفٌ بلا «الجدولة»: يرى القادم والأزرار مقفلة بلا طلب', (t) async {
    await up(t, employee: {'whatsapp.send': true});
    await t.tap(k('sched-chip'));
    await settle(t, seconds: 1);
    await t.tap(k('sched-hint-debt'));
    await settle(t, seconds: 1);
    expect(k('sched-locked-note'), findsOneWidget);
    for (final key in ['sched-skip', 'sched-pause', 'sched-stop']) {
      await t.ensureVisible(k(key));
      await t.tap(k(key));
      await settle(t, seconds: 1);
    }
    expect(find.byType(AlertDialog), findsNothing);
    expect(k('sched-pause-sheet'), findsNothing);
    expect(srv.controls, isEmpty);
    expect(srv.toggles, isEmpty);
    await down(t);
  });

  test('نصّ المثال: المتغيّرات بقيمٍ والانتهاء من الموعد القادم', () {
    final s = SchedSummary(
      kind: SchedKind.expiry,
      state: SchedState.on,
      hour: 16,
      minute: 0,
      daysBefore: 3,
      upcoming: [SchedDay(DateTime(2026, 12, 15, 16), 2)],
    );
    final out = schedSample(s, SchedServer.expTpl);
    expect(out, isNot(contains('{')));
    expect(out, contains('عزيزي أحمد'));
    expect(out, contains('تاريخ الانتهاء: 2026/12/18'));
    expect(out, contains('الأيام المتبقية: 3 يوم'));
  });
}
