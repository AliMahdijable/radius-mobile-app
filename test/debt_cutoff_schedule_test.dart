import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/debt_cutoff_api.dart';
import 'package:rad_mysvcs/api/debt_cutoff_schedule_api.dart';
import 'package:rad_mysvcs/api/employees_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart' show SheetFooterBar;
import 'package:rad_mysvcs/screens/debt_cutoff/dc_postpone_sheet.dart';
import 'package:rad_mysvcs/screens/debt_cutoff/dc_postpones_report_screen.dart';
import 'package:rad_mysvcs/screens/debt_cutoff/dc_schedule_screen.dart';
import 'package:rad_mysvcs/screens/debt_cutoff/dc_texts.dart';
import 'package:rad_mysvcs/screens/employees/sheets/employee_editor_sheet.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';
import 'support/app_fonts.dart';

/// «مواعيد الإيقاف» (١٦ ديسمبر ٢٠٢٦ — الخادم server/debtCutoffPostpones.js): العقد (القائمة الموحّدة، السجلّ، التقرير، /me بمفاتيح القسم)،
/// ونصوصها الفصحى، والشاشة (الأقسام الثلاثة، البحث، الإجراءات وأقفالها، التأجيل بسببه)، وورقة التأجيل (حدود الموظّف، «أخرى» بملاحظتها)،
/// والتقرير، و«ترتيب الصلاحيّات» في المحرّر (المجموعات مطويّةً بعدّاداتها، البحث، «حسّاسة»).

final _now = DateTime.utc(2026, 12, 16, 9); // ١٢:٠٠ بغداد
String _iso(Duration d) => _now.add(d).toIso8601String();

Map<String, dynamic> _upcoming() => {
      'enabled': true,
      'mode': 'ask',
      'counts': {'today': 2, 'upcoming': 2, 'disabled': 1, 'total': 5},
      'reasons': [
        {'code': 'promise', 'label': 'وعد بالتسديد'},
        {'code': 'partial', 'label': 'سدّد جزءاً'},
        {'code': 'special', 'label': 'ظرف خاص'},
        {'code': 'manager', 'label': 'بطلب المدير'},
        {'code': 'other', 'label': 'أخرى'},
      ],
      'limits': {'max_days': 3, 'per_30d': 2},
      'window_days': 30,
      'items': [
        {
          'kind': 'grace', 'status': 'due', 'bucket': 'today', 'sub': 'due1', 'username': 'due1', 'name': 'علي حسين', 'at': _iso(Duration.zero),
          'due_total': 25000, 'balance': -25000, 'postponed_until': null, 'mode': 'ask', 'postpones_30d': 2,
          'last_postpone': {'id': 3, 'sub': 'due1', 'action': 'postpone', 'source': 'grace', 'days': 2, 'reason': 'promise', 'reason_label': 'وعد بالتسديد',
            'note': 'يسدّد الخميس', 'employee_id': 42, 'by': 'ali', 'at': _iso(const Duration(days: -3))},
        },
        {'kind': 'manual', 'status': 'pending', 'bucket': 'today', 'sub': 'm1', 'username': 'm1', 'id': 11, 'at': _iso(const Duration(hours: 2)),
          'due_total': 20000, 'mode': 'disable', 'warn': true, 'postpones_30d': 0},
        {'kind': 'grace', 'status': 'watch', 'bucket': 'upcoming', 'sub': 'soon', 'username': 'soon', 'at': _iso(const Duration(days: 3)),
          'due_total': 0, 'balance': -10000, 'mode': 'ask', 'postpones_30d': 0},
        {'kind': 'due', 'status': 'pending', 'bucket': 'upcoming', 'sub': 'm2', 'username': 'm2', 'id': 12, 'at': _iso(const Duration(days: 6)),
          'due_total': 15000, 'mode': 'disable', 'postpones_30d': 0},
        {'kind': 'grace', 'status': 'disabled', 'bucket': 'disabled', 'sub': 'off', 'username': 'off', 'at': _iso(const Duration(days: -1)),
          'due_total': 9000, 'balance': -9000, 'postpones_30d': 0},
      ],
    };

Widget _host(Widget w, {Size size = const Size(390, 900)}) => MaterialApp(
      home: Directionality(textDirection: TextDirection.rtl, child: w),
    );

Future<void> _size(WidgetTester t, {double w = 390, double h = 900, double scale = 1}) async {
  t.view.physicalSize = Size(w, h);
  t.view.devicePixelRatio = 1.0;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
}

void _noClipped(WidgetTester t) {
  for (final e in find.byType(RichText).evaluate()) {
    final p = e.renderObject! as RenderParagraph;
    expect(p.didExceedMaxLines, isFalse, reason: p.text.toPlainText());
  }
}

void main() {
  setUpAll(() async {
    await loadAppFonts();
  });

  group('١) العقد والنصوص', () {
    test('القائمة الموحّدة: الأقسام والأنواع وآخر تأجيلٍ بسببه ومن فعله', () {
      final s = DcSchedule.fromJson(_upcoming())!;
      expect([s.count(DcBucket.today), s.count(DcBucket.upcoming), s.count(DcBucket.disabled)], [2, 2, 1]);
      expect(s.limits!.maxDays, 3);
      final d = s.items.first;
      expect((d.kind, d.overdue, d.display, d.debt, d.postpones30d), ('grace', true, 'علي حسين', 25000, 2));
      expect(dcWhyText(d.lastPostpone!), 'وعد بالتسديد — يسدّد الخميس');
      expect(dcByText(d.lastPostpone!), 'ali');
      final m = s.items[1];
      expect((m.isManual, m.id, m.kind), (true, 11, 'manual'));
      expect(s.items[2].debt, 10000, reason: 'بلا مستحقٍّ بعد ⇒ رصيده المدين');
      expect(DcSchedule.fromJson({'items': []})!.reasons.map((r) => r.code), ['promise', 'partial', 'special', 'manager', 'other'], reason: 'خادمٌ بلا أسباب ⇒ نسختها');
    });

    test('/me: الخادم الأقدم بلا مفاتيح القسم ⇒ معناها القديم؛ والجديد بها', () {
      final old = DcMe.fromJson({'feature_enabled': true, 'can_manage': false, 'can_toggle': true})!;
      expect((old.canView, old.canPostpone, old.canCancel), (true, true, true));
      final old2 = DcMe.fromJson({'feature_enabled': true, 'can_manage': false, 'can_toggle': false})!;
      expect((old2.canView, old2.canPostpone, old2.canCancel), (true, false, false));
      final n = DcMe.fromJson({'feature_enabled': true, 'can_toggle': true, 'can_view': true, 'can_postpone': false, 'can_cancel': true})!;
      expect((n.canView, n.canPostpone, n.canCancel), (true, false, true));
    });

    test('الأعداد بتمييزها (فصحى)', () {
      expect([dcTimesText(1), dcTimesText(2), dcTimesText(3), dcTimesText(11)], ['مرّةً واحدة', 'مرّتين', '3 مرّات', '11 مرّة']);
      expect([dcDaysText(1), dcDaysText(2), dcDaysText(5), dcDaysText(14)], ['يومٌ واحد', 'يومان', '5 أيّام', '14 يوماً']);
      expect([dcSubsText(1), dcSubsText(2), dcSubsText(4), dcSubsText(20)], ['مشتركٌ واحد', 'مشتركان', '4 مشتركين', '20 مشتركاً']);
    });

    test('سطر الموعد: انتهت مهلته (يسألك/تلقائي)، القادم بموعده، الموعد اليدويّ بساعته، والموقوف', () {
      final s = DcSchedule.fromJson(_upcoming())!;
      final now = _now;
      expect(dcWhenText(s.items[0], now: now), 'انتهت مهلته — بانتظار قرارك');
      expect(dcWhenText(s.items[1], now: now), 'يُوقَف 2026/12/16 الساعة 14:00 (اليوم)');
      expect(dcWhenText(s.items[2], now: now), 'يُوقَف 2026/12/19 (بعد 3 أيّام)');
      expect(dcWhenText(s.items[4], now: now), 'موقوفٌ للدين منذ 2026/12/15');
    });

    test('التقرير والسجلّ', () {
      final r = DcPostponeReport.fromJson({
        'from': '2026-11-16T21:00:00Z', 'to': '2026-12-16T21:00:00Z',
        'summary': {'postpones': 5, 'subs': 3, 'days': 14, 'repeaters': 1, 'truncated': false},
        'subs': [{'sub': 'a', 'username': 'a', 'count': 3, 'days': 6, 'last': {'id': 3, 'sub': 'a', 'action': 'postpone', 'reason': null, 'employee_id': 2, 'by': 'e2'}}],
        'employees': [{'employee_id': 1, 'by': 'e1', 'count': 2, 'subs': 1}, {'employee_id': null, 'by': 'boss', 'count': 1, 'subs': 1}],
        'reasons': [{'reason': 'promise', 'label': 'وعد بالتسديد', 'count': 2}, {'reason': null, 'label': null, 'count': 1}],
      })!;
      expect((r.postpones, r.subsCount, r.repeaters, r.subs.single.count, r.employees.length, r.reasons.length), (5, 3, 1, 3, 2, 2));
      expect(dcWhyText(r.subs.single.last!), 'بلا سبب');
      expect(dcByText(DcPostponeRow.fromJson({'id': 1, 'sub': 'x', 'employee_id': null, 'by': 'boss'})!), 'المدير');
    });
  });

  group('٢) الشاشة', () {
    Future<List<String>> pumpScreen(WidgetTester t, {DcMe? me, double w = 390, double scale = 1}) async {
      await _size(t, w: w, scale: scale);
      final calls = <String>[];
      await t.pumpWidget(_host(DcScheduleScreen(
        me: me ?? const DcMe(featureEnabled: true, canManage: true, canToggle: true),
        load: () async => DcResult(data: DcSchedule.fromJson(_upcoming())),
        postpone: (subs, days, {required reason, note}) async {
          calls.add('postpone ${subs.join(',')} $days $reason ${note ?? ''}');
          return DcResult(data: DcPostponeOutcome(postponed: subs.length, untilMs: _now.add(Duration(days: days)).millisecondsSinceEpoch));
        },
        postponeManual: (id, days, {required reason, note}) async {
          calls.add('manual $id $days $reason');
          return DcResult(data: _now.add(Duration(days: days)).millisecondsSinceEpoch);
        },
        cancelManual: (id, {required reason, note}) async {
          calls.add('cancel $id $reason');
          return const DcResult(data: true);
        },
        history: (sub) async => DcResult(data: DcPostponeHistory(items: [DcPostponeRow.fromJson({'id': 1, 'sub': sub, 'action': 'postpone', 'days': 2, 'reason': 'promise', 'by': 'ali', 'employee_id': 4})!], postpones30d: 1)),
      )));
      await t.pumpAndSettle();
      return calls;
    }

    testWidgets('الأقسام الثلاثة بعدّاداتها، والبحث يصفّي', (t) async {
      await pumpScreen(t);
      expect(find.byKey(const ValueKey('dcs-row-grace-due1')), findsOneWidget);
      expect(find.byKey(const ValueKey('dcs-row-manual-11')), findsOneWidget);
      expect(find.byKey(const ValueKey('dcs-row-grace-soon')), findsNothing, reason: 'القادمون بقسمهم');
      expect(find.text('أُجّل مرّتين خلال 30 يوماً — آخرها: وعد بالتسديد — يسدّد الخميس (ali)'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('dcs-tab-upcoming')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('dcs-row-grace-soon')), findsOneWidget);
      expect(find.byKey(const ValueKey('dcs-row-due-12')), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('dcs-search')), 'm2');
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('dcs-row-grace-soon')), findsNothing);
      expect(find.byKey(const ValueKey('dcs-row-due-12')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('dcs-tab-disabled')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('dcs-search')), '');
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('dcs-row-grace-off')), findsOneWidget);
    });

    testWidgets('التأجيل: الإجراء ⇒ الورقة (المدّة والسبب) ⇒ يُرسل بسببه', (t) async {
      final calls = await pumpScreen(t);
      await t.tap(find.byKey(const ValueKey('dcs-row-grace-due1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('dcs-act-postpone')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('dc-decision-sheet')), findsOneWidget);
      expect(find.byKey(const ValueKey('dc-decision-repeat')), findsOneWidget, reason: 'أُجّل مرّتين ⇒ تنبيه');
      await t.tap(find.byKey(const ValueKey('dc-decision-day-2')));
      await t.tap(find.byKey(const ValueKey('dc-decision-reason-partial')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('dc-decision-save')));
      await t.pumpAndSettle();
      expect(calls, ['postpone due1 2 partial ']);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
    });

    testWidgets('موعدٌ يدويّ: التأجيل والإلغاء بمساريهما (رقم الموعد)', (t) async {
      final calls = await pumpScreen(t);
      await t.tap(find.byKey(const ValueKey('dcs-row-manual-11')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('dcs-act-exempt')), findsNothing, reason: '«لا يُوقَف» لمهلة الدين');
      await t.tap(find.byKey(const ValueKey('dcs-act-cancel')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('dc-decision-days')), findsNothing, reason: 'الإلغاء بلا مدّة');
      await t.tap(find.byKey(const ValueKey('dc-decision-reason-manager')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('dc-decision-save')));
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('dcs-row-manual-11')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('dcs-act-postpone')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('dc-decision-day-1')));
      await t.tap(find.byKey(const ValueKey('dc-decision-reason-promise')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('dc-decision-save')));
      await t.pumpAndSettle();
      expect(calls, ['cancel 11 manager', 'manual 11 1 promise']);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
    });

    testWidgets('الموظّف بلا التأجيل والإلغاء: الإجراءان مقفلان بمكانهما (لا يختفيان)', (t) async {
      await pumpScreen(t, me: const DcMe(featureEnabled: true, canManage: false, canToggle: false, canView: true, canPostpone: false, canCancel: false));
      await t.tap(find.byKey(const ValueKey('dcs-row-grace-due1')));
      await t.pumpAndSettle();
      for (final k in ['postpone', 'exempt', 'disable']) {
        final tile = t.widget<ListTile>(find.byKey(ValueKey('dcs-act-$k')));
        expect(tile.onTap, isNull, reason: k);
      }
      expect(t.widget<ListTile>(find.byKey(const ValueKey('dcs-act-history'))).onTap, isNotNull);
      expect(find.text('لا تملك هذه الصلاحيّة'), findsNWidgets(3));
    });

    testWidgets('التحديد: أكثر من مشترك ⇒ «أجّل المحدَّدين»', (t) async {
      final calls = await pumpScreen(t);
      await t.tap(find.byKey(const ValueKey('dcs-tab-upcoming')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('dcs-select')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('dcs-row-grace-soon')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('dcs-bulk-postpone')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('dc-decision-reason-special')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('dc-decision-save')));
      await t.pumpAndSettle();
      expect(calls, ['postpone soon 1 special ']);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
    });

    testWidgets('320 × 1.3: لا نصّ يُقصّ ولا فيضان', (t) async {
      await pumpScreen(t, w: 320, scale: 1.3);
      expect(t.takeException(), isNull);
      _noClipped(t);
      await t.tap(find.byKey(const ValueKey('dcs-tab-upcoming')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      _noClipped(t);
    });
  });

  group('٣) ورقة التأجيل', () {
    Future<DcDecision?> open(WidgetTester t, {DcLimits? limits, bool cancel = false}) async {
      await _size(t);
      DcDecision? got;
      var done = false;
      await t.pumpWidget(_host(Builder(
        builder: (c) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                got = await showDcDecisionSheet(c, title: 'علي', limits: limits, cancel: cancel, baseMs: _now.add(const Duration(days: 1)).millisecondsSinceEpoch);
                done = true;
              },
              child: const Text('افتح'),
            ),
          ),
        ),
      )));
      await t.tap(find.text('افتح'));
      await t.pumpAndSettle();
      return done ? got : null;
    }

    testWidgets('حدود الموظّف: فوق حدّه مقفل ونصّ الحدّ ظاهر؛ و«أخرى» بلا ملاحظة لا تُحفظ', (t) async {
      await open(t, limits: const DcLimits(maxDays: 3, per30d: 2));
      expect(find.byKey(const ValueKey('dc-decision-limits')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('dc-decision-day-7')));
      await t.tap(find.byKey(const ValueKey('dc-decision-reason-other')));
      await t.pumpAndSettle();
      final save = t.widget<SheetFooterBar>(find.byKey(const ValueKey('dc-decision-save')));
      expect(save.enabled, isFalse, reason: '«أخرى» بلا ملاحظة');
      await t.enterText(find.byKey(const ValueKey('dc-decision-note')), 'مسافر');
      await t.pumpAndSettle();
      expect(t.widget<SheetFooterBar>(find.byKey(const ValueKey('dc-decision-save'))).enabled, isTrue, reason: 'المدّة بقيت يوماً (٧ مقفلة)');
      expect(find.byKey(const ValueKey('dc-decision-after')), findsOneWidget);
    });
  });

  group('٤) التقرير', () {
    testWidgets('الفترة تُرسل بيوم بغداد، والأكثر تأجيلاً ومن أجّل والأسباب', (t) async {
      await _size(t);
      final asked = <String>[];
      await t.pumpWidget(_host(DcPostponesReportScreen(
        now: _now,
        load: ({String? from, String? to, String? reason}) async {
          asked.add('$from $to ${reason ?? ''}');
          return DcResult(data: DcPostponeReport.fromJson({
            'from': '2026-11-16T21:00:00Z', 'to': '2026-12-16T21:00:00Z',
            'summary': {'postpones': 4, 'subs': 2, 'days': 9, 'repeaters': 1},
            'subs': [
              {'sub': 'a', 'username': 'a', 'name': 'أحمد', 'count': 3, 'days': 6, 'last': {'id': 3, 'sub': 'a', 'reason': 'promise', 'employee_id': 4, 'by': 'ali', 'at': '2026-12-15T09:00:00Z'}},
              {'sub': 'b', 'username': 'b', 'count': 1, 'days': 3},
            ],
            'employees': [{'employee_id': 4, 'by': 'ali', 'count': 3, 'subs': 1}, {'employee_id': null, 'by': 'boss', 'count': 1, 'subs': 1}],
            'reasons': [{'reason': 'promise', 'label': 'وعد بالتسديد', 'count': 3}, {'reason': null, 'count': 1}],
          }));
        },
      )));
      await t.pumpAndSettle();
      expect(asked, ['2026-11-17 2026-12-16 ']);
      expect(find.text('أُجّل 3 مرّات'), findsOneWidget);
      expect(find.text('مجموع التأجيل: 6 أيّام — آخرها 2026/12/15: وعد بالتسديد (ali)'), findsOneWidget);
      expect(find.byKey(const ValueKey('dcr-emp-manager')), findsOneWidget);
      expect(find.byKey(const ValueKey('dcr-why-none')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('dcr-period-7')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('dcr-reason-promise')));
      await t.pumpAndSettle();
      expect(asked.skip(1), ['2026-12-10 2026-12-16 ', '2026-12-10 2026-12-16 promise']);
    });
  });

  group('٥) «ترتيب الصلاحيّات» بالمحرّر', () {
    PermissionsCatalog catalog({bool withGroups = true}) => PermissionsCatalog.fromJson({
          'permissions': {
            'subscribers.view': {'category': 'subscribers', 'label': 'عرض المشتركين', 'default': true},
            'subscribers.delete': {'category': 'subscribers', 'label': 'حذف مشترك', 'default': false},
            'debt_cutoff.view': {'category': 'debt_cutoff', 'label': 'مواعيد الإيقاف — عرض القسم والسجلّ والتقرير', 'default': true},
            'debt_cutoff.postpone': {'category': 'debt_cutoff', 'label': 'مواعيد الإيقاف — تأجيل الإيقاف (بسببٍ وبحدودك)', 'default': false},
            'reports.financial': {'category': 'reports', 'label': 'تقرير مالي', 'default': false},
            'settings.edit': {'category': 'settings', 'label': 'تعديل إعدادات النظام', 'default': false},
            'x.y': {'category': 'mystery', 'label': 'صلاحيّةٌ بفئةٍ بلا مجموعة', 'default': false},
          },
          'categories': {
            'subscribers': {'label': 'المشتركون'}, 'debt_cutoff': {'label': 'مواعيد الإيقاف'}, 'reports': {'label': 'التقارير'},
            'settings': {'label': 'الإعدادات'}, 'mystery': {'label': 'أخرى'},
          },
          'defaults': {'subscribers.view': true, 'debt_cutoff.view': true},
          'presets': {},
          if (withGroups) ...{
            'groups': [
              {'key': 'ops', 'label': 'المشتركون والعمليّات', 'icon': 'Users', 'categories': ['subscribers', 'debt_cutoff']},
              {'key': 'money', 'label': 'المال والتقارير', 'icon': 'BarChart3', 'categories': ['reports']},
              {'key': 'admin', 'label': 'الإدارة', 'icon': 'Settings', 'categories': ['settings']},
            ],
            'sensitive': ['subscribers.delete', 'settings.edit'],
          },
        });

    late SimServer server;
    setUpAll(simSetUpAll);
    tearDown(() {
      PermissionsService.debugReset();
      ProviderService.debugSet(null);
      debugPermGroupsStartOpen = true;
    });

    Future<void> openEditor(WidgetTester t, PermissionsCatalog c) async {
      server = await simSetUp(secure: {'auth.admin_id': '2251', 'auth.admin_username': 'mgr'});
      server.reply('GET', '/api/v2/managers', 200, {'success': true, 'data': []});
      ProviderService.debugSet(null);
      PermissionsService.debugSet(isEmployee: false);
      debugPermGroupsStartOpen = false; // الإنتاج: مطويّة (الإعداد المشترك يفتحها لغير هذا الاختبار)
      await pumpSim(t, const SimVariant(390, dark: false), home: (_) => simLauncher((ctx) => showEmployeeEditorSheet(ctx, catalog: c)));
      await simOpen(t);
      await t.tap(find.textContaining('الصلاحيات ('));
      await t.pumpAndSettle();
    }

    testWidgets('المجموعات مطويّةٌ بعدّاداتها؛ النقر يفتحها؛ الفئة بلا مجموعة في الأخيرة؛ و«حسّاسة»', (t) async {
      final prev = FlutterError.onError;
      FlutterError.onError = (d) {
        if (d.exceptionAsString().contains('ListTile background color')) return;
        prev?.call(d);
      };
      addTearDown(() => FlutterError.onError = prev);
      await openEditor(t, catalog());
      expect(find.byKey(const ValueKey('emp-perm-group-ops')), findsOneWidget);
      expect(find.text('عرض المشتركين'), findsNothing, reason: 'مطويّة');
      expect(find.text('2 مفعّلة من 4'), findsOneWidget, reason: 'عرض المشتركين + مواعيد الإيقاف — عرض');
      await t.tap(find.byKey(const ValueKey('emp-perm-group-ops')));
      await t.pumpAndSettle();
      expect(find.text('عرض المشتركين'), findsOneWidget);
      expect(find.byKey(const ValueKey('emp-perm-sensitive-subscribers.delete')), findsOneWidget);
      expect(find.text('مواعيد الإيقاف'), findsOneWidget, reason: 'فئة القسم الجديدة داخل المجموعة');
      // القائمة كسولة: يُمرَّر إليها حتى يُبنى الرأس
      // المرجع للقائمة نفسها (لا لحقل البحث — يُطوى خارجها بالتمرير فيختفي)
      final list = find.byKey(const ValueKey('emp-perms-list'));
      await t.dragUntilVisible(find.byKey(const ValueKey('emp-perm-group-admin')), list, const Offset(0, -200));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('emp-perm-group-admin')));
      await t.pumpAndSettle();
      await t.dragUntilVisible(find.text('صلاحيّةٌ بفئةٍ بلا مجموعة'), list, const Offset(0, -200));
      expect(find.text('صلاحيّةٌ بفئةٍ بلا مجموعة'), findsOneWidget, reason: 'لا تضيع صلاحيّة');
      expect(find.byKey(const ValueKey('emp-perm-sensitive-settings.edit')), findsOneWidget);
      // البحث يفتح ما يطابق وحده
      t.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable)).first).position.jumpTo(0);
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('emp-perm-search')), 'تاجيل');
      await t.pumpAndSettle();
      expect(find.text('مواعيد الإيقاف — تأجيل الإيقاف (بسببٍ وبحدودك)'), findsOneWidget, reason: 'بلا همزة ولا شدّة');
      expect(find.text('تقرير مالي'), findsNothing);
      await t.enterText(find.byKey(const ValueKey('emp-perm-search')), 'لا يوجد شيء كهذا');
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('emp-perm-search-none')), findsOneWidget);
      await simDrain(t);
    });

    test('كتالوج خادمٍ أقدم بلا مجموعات ⇒ نسختها، و«حسّاسة» نسختها', () {
      final c = catalog(withGroups: false);
      expect(c.groups.map((g) => g.key), ['ops', 'money', 'messages', 'network', 'admin']);
      expect(c.sensitive.contains('subscribers.delete'), isTrue);
      final w = c.without({'x.y'});
      expect((w.groups.length, w.sensitive.length), (c.groups.length, c.sensitive.length));
    });

    test('مفاتيح القسم لموظّفي ايرث لنك والشركات المُضافة، خارج الأدوار الجاهزة — وفايبر اكس بلاها', () {
      for (final k in ElEmployeePerms.debtCutoffKeys) {
        expect(ElEmployeePerms.earthlinkKeys.contains(k), isTrue, reason: k);
        expect(ElEmployeePerms.kitKeys.contains(k), isTrue, reason: k);
        expect(ElEmployeePerms.fiberxKeys.contains(k), isFalse, reason: k);
        expect(ElEmployeePerms.roleFreeKeys.contains(k), isTrue, reason: k);
      }
    });
  });
}

