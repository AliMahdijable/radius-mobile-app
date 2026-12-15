import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/schedules_summary_api.dart' show schedFromJson;
import 'package:rad_mysvcs/screens/whatsapp/schedules_v2.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';

import 'schedules_v2/sched_server.dart';
import 'visual_perm/visual_perm_harness.dart';

/// «الجدولة الموقوفة» (١٥ ديسمبر ٢٠٢٦ — الخادم server/scheduleHolds.js + scheduleControls): تعديل الجدولة أو تعطيلها أو إيقافها
/// المؤقّت يوقف رسائلها المعلّقة بدل إلغائها، والمدير يقرّر من ورقة الجدولة:
///   • البند held ⇒ سطرٌ ببطاقة الجدولة («N بانتظار قرارك») وصندوقٌ بأعلى ورقتها: العدد والسبب ومتى، ومتى تُلغى وحدها.
///   • «استئناف بالموعد الجديد» (resume_rows next — موعده بالسطر، ومقفلٌ بلا موعد) · «أرسلها الآن» (now) · «إلغاء» (بتأكيد) —
///     كلٌّ بطلبه والنتيجة بالتنبيه، والصندوق يختفي.
///   • خادمٌ أقدم بلا held ⇒ لا صندوق (كما كان). موظّفٌ بلا «الجدولة» ⇒ الأزرار مقفلة ولا طلب.
const _dev = VisualDevice('390', Size(390, 1600), 1);

/// الأعداد والساعات بمسافةٍ لا تنكسر (U+00A0) — المقارنة بمسافةٍ عاديّة.
String _sp(String? s) => (s ?? '').replaceAll('\u00a0', ' ');
Finder _txt(String s) => find.byWidgetPredicate((w) => w is Text && _sp(w.data) == s);
final _now = DateTime(2026, 12, 13, 0, 20);

Map<String, dynamic> _held({int count = 5, String reason = 'edit', String? resumeAt = '2026-12-15 09:00'}) => {
      'count': count,
      'reason': reason,
      'since': '2026-12-12 21:40',
      'until': '2026-12-19 21:40',
      'resume_at': resumeAt,
    };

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

  Future<void> openDebt(WidgetTester t) async {
    await t.tap(k('sched-chip'));
    await settle(t, seconds: 1);
    await t.tap(k('sched-hint-debt'));
    await settle(t, seconds: 1);
    expect(k('sched-manage'), findsOneWidget);
  }

  test('البند يُقرأ كما يكتبه الخادم: العدد والسبب والأوقات بتوقيت الهاتف؛ بلا held أو بعددٍ صفر ⇒ null', () {
    final base = {'type': 'debt_reminder', 'state': 'on', 'time': '09:00', 'mode': 'monthly', 'month_days': [15]};
    final s = schedFromJson({...base, 'held': _held(count: 3, reason: 'stop')})!;
    expect((s.held!.count, s.held!.reason), (3, 'stop'));
    expect(s.held!.since, DateTime(2026, 12, 12, 21, 40));
    expect(s.held!.until, DateTime(2026, 12, 19, 21, 40));
    expect(s.held!.resumeAt, DateTime(2026, 12, 15, 9));
    expect(schedFromJson({...base, 'held': _held(resumeAt: null)})!.held!.resumeAt, isNull);
    expect(schedFromJson(base)!.held, isNull);
    expect(schedFromJson({...base, 'held': {'count': 0}})!.held, isNull);
    // البند بعد إجراء يحمل held الجديد (لا القديم)
    final after = schedFromJson(base)!.carryFrom(s);
    expect(after.held, isNull);
  });

  test('نصوص السبب والنتيجة (الفعل قبل العدد)', () {
    expect(schedHeldWhy('edit'), 'أُوقفت حين عدّلت الجدولة');
    expect(schedHeldWhy('stop'), 'أُوقفت حين عطّلت الجدولة');
    expect(schedHeldWhy('pause'), 'أُوقفت مع الإيقاف المؤقّت');
    expect(_sp(schedHeldDone((released: 5, expired: 0, duplicate: 0, cancelled: 0), cancel: false)), 'عادت 5 رسائل إلى الطابور');
    expect(_sp(schedHeldDone((released: 2, expired: 1, duplicate: 1, cancelled: 0), cancel: false)),
        'عادت رسالتان إلى الطابور، وسقطت رسالتان: فات موعدها أو للمشترك أحدث منها');
    expect(_sp(schedHeldDone((released: 0, expired: 3, duplicate: 0, cancelled: 0), cancel: false)), 'سقطت 3 رسائل: فات موعدها أو للمشترك أحدث منها');
    expect(_sp(schedHeldDone((released: 0, expired: 0, duplicate: 0, cancelled: 11), cancel: true)), 'أُلغيت 11 رسالة');
  });

  testWidgets('خادمٌ بلا held ⇒ لا سطر ببطاقة ولا صندوق بالورقة', (t) async {
    await up(t);
    expect(item(SchedKind.debt).held, isNull);
    await openDebt(t);
    expect(k('sched-held'), findsNothing);
    await down(t);
  });

  testWidgets('الصندوق بأعلى الورقة: العدد والسبب ومتى، ومتى تُلغى وحدها، والأزرار الثلاثة', (t) async {
    await up(t, tweak: (s) => s.held['debt_reminder'] = _held());
    expect(item(SchedKind.debt).held!.count, 5);
    await openDebt(t);
    expect(k('sched-held'), findsOneWidget);
    expect(find.text('رسائل موقوفة'), findsOneWidget);
    final line = _sp(t.widget<Text>(k('sched-held-line')).data);
    expect(line, allOf(startsWith('5 رسائل'), contains('أُوقفت حين عدّلت الجدولة'), contains('أمس')));
    expect(find.textContaining('إن لم تستأنفها تُلغى وحدها'), findsOneWidget);
    expect(find.textContaining('وما فات موعد انتهاء اشتراكه'), findsNothing); // للانتهاء وحده
    expect(_txt('تخرج الثلاثاء 9:00 صباحاً'), findsOneWidget);
    for (final key in ['sched-held-next', 'sched-held-now', 'sched-held-cancel']) {
      expect(k(key), findsOneWidget);
    }
    // الصندوق قبل «القادم»
    expect(t.getTopLeft(k('sched-held')).dy, lessThan(t.getTopLeft(k('sched-next')).dy));
    await down(t);
  });

  testWidgets('«أرسلها الآن» ⇒ resume_rows now، والتنبيه بالنتيجة، والصندوق يختفي', (t) async {
    await up(t, tweak: (s) {
      s.held['debt_reminder'] = _held();
      s.resumeRows = {'released': 4, 'expired': 0, 'duplicate': 1, 'at': '2026-12-13 00:20'};
    });
    await openDebt(t);
    await t.ensureVisible(k('sched-held-now'));
    await t.tap(k('sched-held-now'));
    await settle(t, seconds: 1);
    expect(srv.controls.single, {'adminId': 'supernet:12', 'scheduleType': 'debt_reminder', 'action': 'resume_rows', 'when': 'now'});
    expect(_txt('عادت 4 رسائل إلى الطابور، وسقطت رسالة: فات موعدها أو للمشترك أحدث منها'), findsOneWidget);
    expect(k('sched-held'), findsNothing);
    expect(item(SchedKind.debt).held, isNull);
    await down(t);
  });

  testWidgets('«استئناف بالموعد الجديد» ⇒ resume_rows next؛ وبلا موعدٍ قادم مقفلٌ بسببه', (t) async {
    await up(t, tweak: (s) => s.held['debt_reminder'] = _held(count: 2));
    await openDebt(t);
    await t.ensureVisible(k('sched-held-next'));
    await t.tap(k('sched-held-next'));
    await settle(t, seconds: 1);
    expect(srv.controls.single['when'], 'next');
    expect(_txt('عادت رسالتان إلى الطابور'), findsOneWidget);
    await down(t);

    await up(t, tweak: (s) => s.held['debt_reminder'] = _held(resumeAt: null, reason: 'stop'));
    await openDebt(t);
    expect(find.text('لا موعد قادم — شغّل الجدولة أو أرسلها الآن'), findsOneWidget);
    await t.ensureVisible(k('sched-held-next'));
    await t.tap(k('sched-held-next'));
    await settle(t, seconds: 1);
    expect(srv.controls, isEmpty);
    expect(t.widget<Text>(k('sched-held-line')).data, contains('أُوقفت حين عطّلت الجدولة'));
    await down(t);
  });

  testWidgets('«إلغاء الموقوفة» بتأكيد ⇒ cancel_rows؛ «تراجع» لا يطلب شيئاً', (t) async {
    await up(t, tweak: (s) => s.held['debt_reminder'] = _held(count: 11));
    await openDebt(t);
    await t.ensureVisible(k('sched-held-cancel'));
    await t.tap(k('sched-held-cancel'));
    await settle(t, seconds: 1);
    expect(find.text('إلغاء الرسائل الموقوفة؟'), findsOneWidget);
    await t.tap(find.text('تراجع'));
    await settle(t, seconds: 1);
    expect(srv.controls, isEmpty);
    await t.tap(k('sched-held-cancel'));
    await settle(t, seconds: 1);
    await t.tap(k('sched-confirm'));
    await settle(t, seconds: 1);
    expect(srv.controls.single, {'adminId': 'supernet:12', 'scheduleType': 'debt_reminder', 'action': 'cancel_rows'});
    expect(_txt('أُلغيت 11 رسالة'), findsOneWidget);
    expect(k('sched-held'), findsNothing);
    await down(t);
  });

  testWidgets('رفض الخادم (لا موقوف الآن) ⇒ رسالته كما هي ويبقى الصندوق', (t) async {
    await up(t, tweak: (s) => s.held['debt_reminder'] = _held());
    await openDebt(t);
    srv.held.clear(); // أُلغيت من جهازٍ آخر
    await t.ensureVisible(k('sched-held-now'));
    await t.tap(k('sched-held-now'));
    await settle(t, seconds: 1);
    expect(find.text('لا رسائل موقوفة لهذه الجدولة'), findsOneWidget);
    await down(t);
  });

  testWidgets('«قرب الانتهاء»: سطر «ما فات موعده يسقط قبل ذلك»، وسطر البطاقة', (t) async {
    await up(t, tweak: (s) => s.held['expiry_warning'] = _held(count: 1, reason: 'pause'));
    expect(item(SchedKind.expiry).held!.reason, 'pause');
    await t.tap(k('sched-chip'));
    await settle(t, seconds: 1);
    await t.tap(k('sched-hint-expiry'));
    await settle(t, seconds: 1);
    expect(find.text('وما فات موعد انتهاء اشتراكه منها يسقط قبل ذلك'), findsOneWidget);
    expect(_sp(t.widget<Text>(k('sched-held-line')).data), startsWith('رسالة · أُوقفت مع الإيقاف المؤقّت'));
    await down(t);
  });

  testWidgets('بطاقة الجدولة: سطر «موقوفة: N بانتظار قرارك»', (t) async {
    final s = schedFromJson({
      'type': 'debt_reminder', 'state': 'on', 'time': '09:00', 'mode': 'monthly', 'month_days': [15], 'held': _held(count: 7),
    })!;
    await pumpVisual(t, _dev, home: (_) => Scaffold(body: SchedCard(s: s, now: _now)));
    await settle(t, seconds: 1);
    expect(k('sched-card-held'), findsOneWidget);
    expect(_txt('7 رسائل بانتظار قرارك'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('موظّفٌ بلا «الجدولة»: الأزرار مقفلة ولا طلب', (t) async {
    await up(t, employee: {'whatsapp.view': true}, tweak: (s) => s.held['debt_reminder'] = _held());
    await openDebt(t);
    await t.ensureVisible(k('sched-held-now'));
    await t.tap(k('sched-held-now'));
    await t.tap(k('sched-held-cancel'));
    await settle(t, seconds: 1);
    expect(srv.controls, isEmpty);
    await down(t);
  });
}
