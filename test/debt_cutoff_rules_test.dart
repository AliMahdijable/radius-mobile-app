import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/debt_cutoff_api.dart';
import 'package:rad_mysvcs/api/debt_cutoff_rules_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/screens/reports/debt_cutoff_rules_screen.dart';
import 'package:rad_mysvcs/screens/reports/debt_cutoff_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'debt_cutoff/dc_server.dart';
import 'employee_ledger/ledger_fixture.dart' show LedgerDiskLoader;

/// «الإيقاف المجدول» بالتطبيق (٥ ديسمبر — المالك: «نضيف ميزة إيقاف المديونين المجدولة… كل أسبوع، كل شهر، كل تاريخ من شهر معين،
/// كل يوم من تاريخ شهر، كل يوم من أسبوع… ويختار السكوب مالته… وأكثر من، أقل من»، ثمّ «تمام ابدي»).
/// `debt_cutoff/server_contract_debt_cutoff_rules.json` **ولّده كود الخادم نفسه** (server/debtCutoffCore.js + debtCutoff.js +
/// debtCutoffRoutes.js على MySQL مؤقّت — `~/kits/debt_cutoff/src/e2e/rules_e2e.js` بـDUMP، 53/53): بلا قواعد، المعاينة، وقتٌ أقرب من
/// التحذير، ساعةٌ مرفوضة، قاعدةٌ أُنشئت، بعد تشغيلها، أربع قواعد (يوميّة تسأل · أسبوعيّة تلقائيّة بتحذير · مرّة انتهت · مسائيّة فاتت)،
/// والقائمة بسطورٍ تحمل قاعدتها. هنا: النموذج يقرأ كلّ مفتاح وثوابت التطبيق = ثوابت الخادم، النصوص كما تُعرض، ثمّ الصفحة والشاشة
/// والورقة على خادمٍ وهميّ يقدّم الردود نفسها — وبأضيق هاتف وخطٍّ ×1.2 بلا فيض.
void main() {
  final c = jsonDecode(File('test/debt_cutoff/server_contract_debt_cutoff.json').readAsStringSync()) as Map<String, dynamic>;
  final rc = jsonDecode(File('test/debt_cutoff/server_contract_debt_cutoff_rules.json').readAsStringSync()) as Map<String, dynamic>;
  Map<String, dynamic> data(String k) => (rc[k] as Map)['data'] as Map<String, dynamic>;
  List<Map<String, dynamic>> rulesOf(String k) => [for (final r in data(k)['rules'] as List) (r as Map).cast<String, dynamic>()];

  group('النموذج يقرأ ردّ الخادم الحقيقيّ', () {
    test('المفاتيح كلّها بقرارٍ هنا، وثوابت التطبيق = ثوابت الخادم', () {
      const listKeys = {'rules', 'max', 'hour_from', 'hour_to', 'warn_hours', 'cats'};
      const ruleKeys = {
        'id', 'name', 'enabled', 'mode', 'warn_hours', 'schedule', 'scope', 'next_at', 'warn_at', 'done', 'last_run_at', 'last_result', 'runs',
      };
      const runKeys = {'id', 'rule_id', 'kind', 'planned_at', 'at', 'matched', 'amount', 'disabled', 'failed', 'detail'};
      const lastKeys = {'at', 'kind', 'mode', 'amount', 'failed', 'matched', 'disabled', 'planned_at', 'sent'};
      const scopeKeys = {'cats', 'min', 'max', 'min_age_days'};
      const scheduleKeys = {'kind', 'hour', 'days', 'dates', 'from', 'to', 'date'};
      const previewKeys = {'matched', 'amount', 'excluded', 'sample', 'next_runs', 'warn_at', 'time_problem', 'master_enabled'};
      const hitKeys = {'sub', 'username', 'idx', 'amount', 'oldest', 'cats', 'name'};
      for (final k in ['rules_empty', 'rules_after_run', 'rules_full']) {
        final d = data(k);
        expect(d.keys.toSet(), listKeys, reason: '$k: مفتاحٌ جديد من الخادم بلا قرار');
        expect([d['max'], d['hour_from'], d['hour_to']], [dcRuleMax, dcRuleHourFrom, dcRuleHourTo], reason: k);
        expect(d['warn_hours'], [for (final w in dcRuleWarnChoices) if (w != null) w], reason: '$k: خيارات التحذير');
        expect(d['cats'], [for (final x in DcCat.values) x.name], reason: k);
        for (final r in rulesOf(k)) {
          expect(r.keys.toSet(), ruleKeys, reason: k);
          expect((r['scope'] as Map).keys.toSet(), scopeKeys, reason: k);
          expect((r['schedule'] as Map).keys.toSet().difference(scheduleKeys), isEmpty, reason: k);
          for (final x in r['runs'] as List) {
            expect((x as Map).keys.toSet(), runKeys, reason: k);
          }
          if (r['last_result'] != null) expect((r['last_result'] as Map).keys.toSet().difference(lastKeys), isEmpty, reason: k);
        }
      }
      expect(data('rule_created').keys.toSet(), ruleKeys);
      for (final k in ['preview_act', 'preview_time_problem']) {
        expect(data(k).keys.toSet(), previewKeys, reason: k);
        expect((data(k)['excluded'] as Map).keys.toSet(), {'exempt', 'mismatch', 'disabled', 'postponed'}, reason: k);
        for (final h in data(k)['sample'] as List) {
          expect((h as Map).keys.toSet().difference(hitKeys), isEmpty, reason: k);
        }
      }
      expect((rc['preview_422'] as Map)['code'], 'BAD_RULE');
      for (final k in ['list_rule_due', 'list_rule_all']) {
        for (final it in data(k)['items'] as List) {
          final rule = (it as Map)['rule'];
          if (rule != null) expect((rule as Map).keys.toSet(), {'id', 'name'}, reason: k);
        }
      }
    });

    test('أربع قواعد: الموعد، ومن تشمل، وشلون، والقادم، وآخر نتيجة — كما تُعرض', () {
      final l = DcRules.fromJson(data('rules_full'))!;
      expect(l.rules.map((r) => r.id), [1, 2, 3, 4]);
      final [r1, r2, r3, r4] = l.rules;
      expect([for (final r in l.rules) dcScheduleText(r.schedule)],
          ['كلّ يوم · 10:00', 'كلّ أربعاء · 11:00', 'مرّة واحدة: 2026/12/10 · 12:00', 'كلّ يوم · 19:00']);
      expect(dcScopeText(r1.scope), 'دين تفعيل · من IQD 30,000 فأكثر');
      expect(dcScopeText(r2.scope), 'دين بيع مواد + دين يدويّ · من IQD 10,000 فأكثر');
      expect(dcScopeText(r4.scope), 'دين قديم');
      expect([dcModeText(r1), dcModeText(r2)], ['يسألك أوّلاً', 'يوقف تلقائيّاً · رسالة تحذير للمشترك قبلها بيوم']);
      expect([dcWhen(r1.nextAtMs), dcWhen(r2.nextAtMs), dcWhen(r2.warnAtMs), dcWhen(r4.nextAtMs)],
          ['الجمعة 2026/12/11 · 10:00', 'الأربعاء 2026/12/16 · 11:00', 'الثلاثاء 2026/12/15 · 11:00', 'الجمعة 2026/12/11 · 19:00']);
      expect([r3.done, r3.nextAtMs, dcWhen(r3.lastRunAtMs)], [true, null, 'الخميس 2026/12/10 · 12:05']);
      expect([dcRunText(r1.lastResult!), dcRunText(r2.lastResult!), dcRunText(r3.lastResult!), dcRunText(r4.lastResult!)], [
        'المستحقّون للإيقاف: 2 · IQD 115,000',
        'أُوقف 2 من 2 · IQD 35,000',
        'أُوقف 1 من 2 (تعذّر 1) · IQD 115,000',
        'لم تعمل في موعدها — ستعمل في موعدها القادم',
      ]);
      expect([for (final x in r2.runs) dcRunText(x)], ['أُوقف 2 من 2 · IQD 35,000', 'رسائل التحذير: أُرسلت 2 من 2']);
      expect(r1.runs.map((x) => dcWhen(x.plannedAtMs)), ['الخميس 2026/12/10 · 10:00', 'الأربعاء 2026/12/09 · 10:00', 'الثلاثاء 2026/12/08 · 10:00']);
      expect([l.active, dcWhen(l.nextAtMs)], [3, 'الجمعة 2026/12/11 · 10:00'], reason: 'المنتهية لا تُعدّ، وأقرب موعدٍ بين الشغّالة');
      expect(DcRules.fromJson(data('rules_empty'))!.rules, isEmpty);
      expect([for (final w in dcRuleWarnChoices) dcWarnLabel(w)], ['لا', '3 ساعات', '6 ساعات', '12 ساعة', 'يوم', 'يومان']);
      expect([for (final w in dcRuleWarnChoices) dcWarnBefore(w)], ['', 'بـ3 ساعات', 'بـ6 ساعات', 'بـ12 ساعة', 'بيوم', 'بيومين']);
      expect([for (final h in [10, 19]) dcHourLabel(h)], ['10:00', '19:00']);
    });

    test('المعاينة: كم وبكم، ومن ما تشمل، وأسماء العيّنة، والمواعيد، ووقتٌ أقرب من التحذير', () {
      final p = DcRulePreview.fromJson(data('preview_act'))!;
      expect([p.matched, p.amount, p.exempt, p.mismatch, p.disabled, p.postponed, p.excluded], [4, 185000, 1, 1, 0, 1, 3]);
      expect(p.sample.map((h) => h.who.title), ['حيدر كريم', 'bad', 'علي حسين', 'r2'], reason: 'العربيّ ثمّ اليوزر');
      expect(p.sample.first.amount, 80000);
      expect(p.nextRuns.map(dcWhen), ['الثلاثاء 2026/12/08 · 10:00', 'الأربعاء 2026/12/09 · 10:00', 'الخميس 2026/12/10 · 10:00']);
      expect([p.warnAtMs, p.timeProblem, p.masterEnabled], [null, null, true]);
      final tp = DcRulePreview.fromJson(data('preview_time_problem'))!;
      expect(tp.timeProblem, 'موعد القاعدة أقرب من وقت رسالة التحذير — اختر موعداً أبعد أو تحذيراً أقصر');
      expect(tp.nextRuns, isEmpty);
    });

    test('سطر المشترك يحمل قاعدته', () {
      final due = DcList.fromJson(data('list_rule_due'))!;
      expect(due.items.map((i) => '${i.sub}:${i.status.name}:${i.ruleId}:${i.ruleName}'),
          ['r5:due:1:التفعيل فوق ٣٠ ألف', 'bad:due:1:التفعيل فوق ٣٠ ألف', 'r1:due:1:التفعيل فوق ٣٠ ألف', 'r2:due:1:التفعيل فوق ٣٠ ألف']);
      expect([due.counts.due, due.counts.dueSum], [4, 185000]);
      final all = DcList.fromJson(data('list_rule_all'))!;
      expect(all.items.map((i) => '${i.sub}:${i.status.name}:${i.ruleId}'), ['bad:due:3', 'r4:disabled:2', 'r5:disabled:3']);
      expect(all.items.first.lastError, 'الشركة رفضت');
      expect(DcList.fromJson((jsonDecode(File('test/debt_cutoff/server_contract_debt_cutoff.json').readAsStringSync()) as Map)['list_day10']['data'])!
          .items
          .every((i) => i.ruleId == null), isTrue, reason: 'بلا قاعدة ⇒ لا شارة');
    });

    test('الجسم المرسل: كلّ نوع موعد، والنطاق، والمبالغ بالعربيّة، والناقص', () {
      expect(const DcSchedule(kind: DcRuleKind.daily, hour: 10).toJson(), {'kind': 'daily', 'hour': 10});
      expect(const DcSchedule(kind: DcRuleKind.weekdays, hour: 11, days: [0, 6]).toJson(), {'kind': 'weekdays', 'hour': 11, 'days': [0, 6]});
      expect(const DcSchedule(kind: DcRuleKind.monthdays, hour: 12, dates: [1, 15]).toJson(), {'kind': 'monthdays', 'hour': 12, 'dates': [1, 15]});
      expect(const DcSchedule(kind: DcRuleKind.range, hour: 13, from: 5, to: 10).toJson(), {'kind': 'range', 'hour': 13, 'from': 5, 'to': 10});
      expect(const DcSchedule(kind: DcRuleKind.once, hour: 14, date: '2026-12-31').toJson(), {'kind': 'once', 'hour': 14, 'date': '2026-12-31'});
      expect([
        const DcSchedule(kind: DcRuleKind.weekdays, hour: 10).complete,
        const DcSchedule(kind: DcRuleKind.monthdays, hour: 10).complete,
        const DcSchedule(kind: DcRuleKind.range, hour: 10, from: 10, to: 5).complete,
        const DcSchedule(kind: DcRuleKind.once, hour: 10).complete,
        const DcSchedule(kind: DcRuleKind.range, hour: 10, from: 5, to: 5).complete,
      ], [false, false, false, false, true]);
      expect([
        dcScheduleText(const DcSchedule(kind: DcRuleKind.weekdays, hour: 10, days: [0, 6, 3])),
        dcScheduleText(const DcSchedule(kind: DcRuleKind.weekdays, hour: 10, days: [0, 1, 2, 3, 4, 5, 6])),
        dcScheduleText(const DcSchedule(kind: DcRuleKind.monthdays, hour: 10, dates: [15, 1])),
        dcScheduleText(const DcSchedule(kind: DcRuleKind.range, hour: 18, from: 5, to: 10)),
      ], [
        'كلّ سبت، أحد وأربعاء · 10:00',
        'كلّ يوم · 10:00',
        'يوم 1 و15 من كلّ شهر · 10:00',
        'كلّ يومٍ من 5 إلى 10 من كلّ شهر · 18:00',
      ]);
      expect([dcParseAmount('٣٠٠٠٠'), dcParseAmount('30,000'), dcParseAmount(''), dcParseAmount('abc')], [30000, 30000, null, null]);
      const sc = DcRuleScope(cats: {DcCat.sale, DcCat.activation}, min: 10000, max: 5000, minAgeDays: 30);
      expect(sc.toJson(), {'cats': ['activation', 'sale'], 'min': 10000, 'max': 5000, 'min_age_days': 30}, reason: 'الأنواع بترتيب الخادم');
      expect([sc.rangeOk, const DcRuleScope(cats: {DcCat.old}, min: 5000, max: 5000).rangeOk], [false, true]);
      expect(dcScopeText(const DcRuleScope(cats: {DcCat.activation}, min: 10000, max: 50000, minAgeDays: 30)),
          'دين تفعيل · بين IQD 10,000 وIQD 50,000 · أقدم دين عمره 30 يوماً فأكثر');
      expect(dcScopeText(const DcRuleScope(cats: {DcCat.manual}, max: 50000)), 'دين يدويّ · حتى IQD 50,000');
      for (final r in rulesOf('rules_full')) {
        final x = DcRule.fromJson(r)!;
        final sched = {for (final e in (r['schedule'] as Map).entries) e.key: e.value};
        expect(x.schedule.toJson(), sched, reason: 'قاعدة ${r['id']}: الموعد يرجع كما جاء');
        expect(x.scope.toJson(), r['scope'], reason: 'قاعدة ${r['id']}: النطاق يرجع كما جاء');
      }
    });
  });

  group('الشاشة', () {
    late DcFakeServer server;
    // القائمة بسطورٍ تحمل قاعدتها: ردّا عقد القواعد بجانب ردود عقد الصفحة
    final merged = {...c, 'list_rule_due': rc['list_rule_due'], 'list_rule_all': rc['list_rule_all']};
    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
      PermissionsService.debugReset();
      PermissionsService.debugSet(isEmployee: false);
      DebtCutoffState.reset();
      server = DcFakeServer(merged, rules: rc);
      ApiClient.dio.httpClientAdapter = server;
    });
    tearDown(PermissionsService.debugReset);

    Widget app(Widget child, {double textScale = 1}) => EasyLocalization(
          supportedLocales: const [Locale('ar'), Locale('en')],
          path: 'assets/translations',
          startLocale: const Locale('ar'),
          fallbackLocale: const Locale('ar'),
          saveLocale: false,
          assetLoader: const LedgerDiskLoader(),
          child: Builder(
            builder: (ctx) => MaterialApp(
              locale: ctx.locale,
              supportedLocales: ctx.supportedLocales,
              localizationsDelegates: ctx.localizationDelegates,
              builder: (bc, w) => MediaQuery(data: MediaQuery.of(bc).copyWith(textScaler: TextScaler.linear(textScale)), child: w!),
              home: Directionality(textDirection: TextDirection.rtl, child: child),
            ),
          ),
        );
    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Finder k(String key) => find.byKey(ValueKey(key));
    String textOf(WidgetTester t, String key) {
      final w = t.widget(k(key));
      if (w is Text) return w.data ?? w.textSpan?.toPlainText() ?? '';
      return '';
    }

    Future<void> pumpScreen(WidgetTester t, Widget screen, {double width = 420, double height = 9000, double textScale = 1}) async {
      t.view.physicalSize = Size(width, height);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(screen, textScale: textScale));
      await settle(t);
    }

    Future<void> openRules(WidgetTester t, {bool canManage = true, bool masterEnabled = true, double width = 420, double textScale = 1}) =>
        pumpScreen(t, DebtCutoffRulesScreen(canManage: canManage, masterEnabled: masterEnabled), width: width, textScale: textScale);

    Future<void> tap(WidgetTester t, Finder f) async {
      await t.ensureVisible(f);
      await t.tap(f);
      await settle(t);
    }

    Future<void> confirm(WidgetTester t, String label) async {
      final f = find.descendant(of: find.byType(SheetFooterBar), matching: find.text(label));
      expect(f, findsOneWidget, reason: 'زرّ التأكيد «$label»');
      await t.tap(f);
      await settle(t);
    }

    /// زرّ الحفظ بالورقة: نصّه، وهل يُضغط.
    (String, bool) saveBtn(WidgetTester t) {
      final bar = t.widget<SheetFooterBar>(k('dcr-save'));
      return (bar.label, bar.enabled);
    }

    Future<void> end(WidgetTester t) async {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 5));
    }

    testWidgets('الصفحة: بطاقة «الإيقاف المجدول» بعدد الشغّالة وأقربها وتفتح الشاشة؛ وسطر المشترك يحمل شارة قاعدته', (t) async {
      server.listKey = 'list_rule_due';
      await pumpScreen(t, const DebtCutoffScreen());
      expect(textOf(t, 'dc-rules-line'), 'القواعد العاملة: 3 · أقرب تشغيل: الجمعة 2026/12/11 · 10:00');
      for (final s in ['r5', 'bad', 'r1', 'r2']) {
        expect(find.descendant(of: k('dc-rule-$s'), matching: find.text('بقاعدة «التفعيل فوق ٣٠ ألف»')), findsOneWidget, reason: s);
      }
      final lists = server.lists.length;
      await tap(t, k('dc-rules-open'));
      expect(k('dcr-page'), findsOneWidget);
      for (final id in [1, 2, 3, 4]) {
        expect(k('dcr-rule-$id'), findsOneWidget);
      }
      Navigator.of(t.element(k('dcr-page'))).pop();
      await settle(t);
      expect(server.lists.length, greaterThan(lists), reason: 'الرجوع يعيد قراءة القائمة (قاعدةٌ أُضيفت أو حُذفت)');
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 5));

      server.rulesKey = 'rules_empty';
      await pumpScreen(t, const DebtCutoffScreen());
      expect(textOf(t, 'dc-rules-line'), 'لا توجد قواعد — أضف قاعدةً تحدّد موعدها ومن تشمل');
      expect(k('dc-rule-u1'), findsNothing, reason: 'سطرٌ بلا قاعدة ⇒ بلا شارة');
      await end(t);
    });

    testWidgets('الصفحة: الميزة مطفأة ⇒ البطاقة تبقى (تُجهَّز القواعد)، والشاشة تنبّه أنّها لا تشتغل؛ وخادمٌ بلا قواعد ⇒ سطرٌ عامّ', (t) async {
      server.listKey = 'list_off';
      await pumpScreen(t, const DebtCutoffScreen());
      expect(k('dc-start'), findsOneWidget);
      expect(k('dc-rules-open'), findsOneWidget);
      await tap(t, k('dc-rules-open'));
      expect(k('dcr-master-off'), findsOneWidget);
      await end(t);

      DebtCutoffState.reset();
      server = DcFakeServer(c);
      ApiClient.dio.httpClientAdapter = server;
      await pumpScreen(t, const DebtCutoffScreen());
      expect(textOf(t, 'dc-rules-line'), 'قواعد توقف المدينين في مواعيد تختارها', reason: 'تعذّرت قراءة القواعد ⇒ لا خطأ بالصفحة');
      expect(k('dc-error'), findsNothing);
      await end(t);
    });

    testWidgets('شاشة القواعد: الموعد القادم، المنتهية، الفائتة، النطاق، السجلّ، الإيقاف المؤقّت، والحذف بتأكيد', (t) async {
      await openRules(t);
      expect(textOf(t, 'dcr-title-1'), 'التفعيل فوق ٣٠ ألف');
      expect(textOf(t, 'dcr-status-1'), 'التشغيل القادم: الجمعة 2026/12/11 · 10:00');
      expect(textOf(t, 'dcr-scope-2'), 'تشمل: دين بيع مواد + دين يدويّ · من IQD 10,000 فأكثر');
      expect(find.text('موعد رسالة التحذير: الثلاثاء 2026/12/15 · 11:00'), findsOneWidget);
      expect(textOf(t, 'dcr-warn-line-2'), 'رسالة تحذير للمشترك قبلها بيوم — عبر واتساب وتلغرام والتطبيق');
      expect(k('dcr-warn-line-1'), findsNothing, reason: 'بلا تحذير ⇒ لا سطر');
      expect(textOf(t, 'dcr-status-3'), 'انتهت — عملت يوم الخميس 2026/12/10 · 12:05');
      expect(k('dcr-switch-3'), findsNothing, reason: 'المنتهية بلا مفتاح');
      expect(textOf(t, 'dcr-last-3'), 'آخر تشغيل: أُوقف 1 من 2 (تعذّر 1) · IQD 115,000');
      expect(textOf(t, 'dcr-last-4'), 'آخر تشغيل: لم تعمل في موعدها — ستعمل في موعدها القادم');
      expect(k('dcr-runs-1'), findsNothing);
      await tap(t, k('dcr-log-1'));
      expect(find.descendant(of: k('dcr-runs-1'), matching: find.byType(Text)), findsNWidgets(3));
      expect(find.text('الخميس 2026/12/10 · 10:00 — المستحقّون للإيقاف: 2 · IQD 115,000'), findsOneWidget);
      await tap(t, k('dcr-log-1'));
      expect(k('dcr-runs-1'), findsNothing);

      await tap(t, k('dcr-switch-1'));
      expect(server.ruleActs.single.$1, 'update 1');
      expect(server.ruleActs.single.$2, {'enabled': false});
      expect(find.text('أُوقفت القاعدة مؤقّتاً'), findsOneWidget);

      await tap(t, k('dcr-delete-3'));
      expect(server.ruleActs.length, 1, reason: 'لا حذف قبل التأكيد');
      await confirm(t, 'احذفها');
      expect(server.ruleActs.last.$1, 'delete 3');
      expect(find.text('حُذفت القاعدة'), findsOneWidget);
      await end(t);
    });

    testWidgets('قاعدة جديدة: الناقصة لا تُعاين ولا تُحفظ، المعاينة بأرقام الخادم، المبلغ بالعربيّة، «من» أكبر من «إلى» يقفل، والحفظ بجسمه', (t) async {
      server.rulesKey = 'rules_empty';
      await openRules(t);
      expect(k('dcr-empty'), findsOneWidget);
      await tap(t, k('dcr-add'));
      expect(find.text('قاعدة إيقافٍ مجدولة'), findsOneWidget);
      expect(saveBtn(t), ('أكمل القاعدة', false), reason: 'بلا نوع دين');
      expect(k('dcr-cats-bad'), findsOneWidget);
      expect(server.rulePreviews, isEmpty, reason: 'الناقصة لا تُعاين');

      await tap(t, k('dcr-cat-activation'));
      expect(server.rulePreviews.single, {
        'name': '',
        'schedule': {'kind': 'weekdays', 'hour': 10, 'days': [6]},
        'scope': {'cats': ['activation'], 'min': null, 'max': null, 'min_age_days': null},
        'mode': 'ask',
        'warn_hours': 24,
      }, reason: 'الافتراضي: كلّ سبت 10:00، يسألك أوّل، تحذير قبلها بيوم');
      expect(textOf(t, 'dcr-preview-count'), 'لو عملت الآن، عدد من سيصبحون «مستحقّين للإيقاف»: 4');
      expect(textOf(t, 'dcr-preview-ex'), 'لا تشمل: المستثنَين (1) · «راجع حسابه» (1) · المؤجَّلين (1)');
      expect(textOf(t, 'dcr-warn-note'), startsWith('تُرسَل عبر كلّ القنوات المتاحة للمشترك معاً: واتساب وتلغرام والتطبيق.'));
      expect(textOf(t, 'dcr-preview-first'), 'أوّل تشغيل: الثلاثاء 2026/12/08 · 10:00');
      expect(find.text('• حيدر كريم — IQD 80,000'), findsOneWidget);
      expect(saveBtn(t), ('حفظ القاعدة', true));

      await t.enterText(k('dcr-min'), '٣٠٠٠٠');
      await settle(t);
      expect(t.widget<TextField>(k('dcr-min')).controller!.text, '30000');
      expect((server.rulePreviews.last['scope'] as Map)['min'], 30000);
      final n = server.rulePreviews.length;
      await t.enterText(k('dcr-max'), '1000');
      await settle(t);
      expect(k('dcr-amount-bad'), findsOneWidget);
      expect(saveBtn(t), ('أكمل القاعدة', false));
      expect(server.rulePreviews.length, n, reason: 'الناقصة لا تُعاين');
      await t.enterText(k('dcr-max'), '');
      await settle(t);
      expect(k('dcr-amount-bad'), findsNothing);

      await tap(t, k('dcr-kind-daily'));
      await tap(t, k('dcr-hour-12'));
      await tap(t, find.descendant(of: k('dcr-mode'), matching: find.text('يوقف تلقائيّاً')));
      expect(textOf(t, 'dcr-preview-count'), 'لو عملت الآن، عدد من سيُوقَفون: 4');
      await tap(t, k('dcr-warn-null'));
      await tap(t, k('dcr-age-30'));
      await t.enterText(k('dcr-name'), 'التفعيل فوق 30 ألف');
      await settle(t);
      await confirm(t, 'حفظ القاعدة');
      expect(server.ruleActs.single.$1, 'create');
      expect(server.ruleActs.single.$2, {
        'name': 'التفعيل فوق 30 ألف',
        'schedule': {'kind': 'daily', 'hour': 12},
        'scope': {'cats': ['activation'], 'min': 30000, 'max': null, 'min_age_days': 30},
        'mode': 'auto',
        'warn_hours': null,
      });
      expect(find.text('قاعدة إيقافٍ مجدولة'), findsNothing, reason: 'الورقة تُغلق');
      expect(find.text('حُفظت القاعدة'), findsOneWidget);
      await end(t);
    });

    testWidgets('أنواع الموعد: الأسبوع (السبت أوّلاً)، تواريخ الشهر، من–إلى («من» بعد «إلى» يقفل)، المرّة بتاريخها؛ والوقت الأقرب من التحذير يقفل', (t) async {
      await openRules(t);
      await tap(t, k('dcr-add'));
      await tap(t, k('dcr-cat-sale'));
      Map<String, dynamic> sched() => (server.rulePreviews.last['schedule'] as Map).cast<String, dynamic>();

      final days = t.widgetList<Widget>(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('dcr-day-')));
      expect([for (final w in days) '${(w.key as ValueKey).value}'], [for (final d in [6, 0, 1, 2, 3, 4, 5]) 'dcr-day-$d']);
      await tap(t, k('dcr-day-0'));
      expect(sched(), {'kind': 'weekdays', 'hour': 10, 'days': [0, 6]});
      await tap(t, k('dcr-day-0'));
      await tap(t, k('dcr-day-6'));
      expect(saveBtn(t), ('أكمل القاعدة', false), reason: 'بلا يوم');

      await tap(t, k('dcr-kind-monthdays'));
      await tap(t, k('dcr-date-15'));
      expect(sched(), {'kind': 'monthdays', 'hour': 10, 'dates': [1, 15]});

      await tap(t, k('dcr-kind-range'));
      expect(sched(), {'kind': 'range', 'hour': 10, 'from': 1, 'to': 5});
      await tap(t, k('dcr-from'));
      await t.tap(find.text('10').last);
      await settle(t);
      expect(k('dcr-range-bad'), findsOneWidget);
      expect(saveBtn(t), ('أكمل القاعدة', false));

      await tap(t, k('dcr-kind-once'));
      final tm = DateTime.now().add(const Duration(days: 1));
      final iso = '${tm.year}-${tm.month.toString().padLeft(2, '0')}-${tm.day.toString().padLeft(2, '0')}';
      expect(sched(), {'kind': 'once', 'hour': 10, 'date': iso}, reason: 'المرّة: غداً افتراضاً');
      expect(find.descendant(of: k('dcr-date-pick'), matching: find.text(iso.replaceAll('-', '/'))), findsOneWidget);

      server.rulePreviewKey = 'preview_time_problem';
      await tap(t, k('dcr-hour-11'));
      expect(textOf(t, 'dcr-preview-time'), 'موعد القاعدة أقرب من وقت رسالة التحذير — اختر موعداً أبعد أو تحذيراً أقصر');
      expect(saveBtn(t), ('غيّر الموعد', false));
      await tap(t, k('dcr-save'));
      expect(server.ruleActs, isEmpty);
      await end(t);
    });

    testWidgets('تعديل قاعدة: الورقة بقيمها، معاينتها بجسمها، والحفظ PUT', (t) async {
      await openRules(t);
      await tap(t, k('dcr-edit-2'));
      expect(find.text('تعديل القاعدة'), findsOneWidget);
      expect(t.widget<TextField>(k('dcr-name')).controller!.text, 'البيع والأخرى');
      expect(t.widget<TextField>(k('dcr-min')).controller!.text, '10000');
      final body = {
        'name': 'البيع والأخرى',
        'schedule': {'kind': 'weekdays', 'hour': 11, 'days': [3]},
        'scope': {'cats': ['sale', 'manual'], 'min': 10000, 'max': null, 'min_age_days': null},
        'mode': 'auto',
        'warn_hours': 24,
      };
      expect(server.rulePreviews.single, body, reason: 'تفتح بمعاينة قيمها');
      expect(t.widget<DcDayChip>(k('dcr-day-3')).selected, isTrue);
      expect(t.widget<DcDayChip>(k('dcr-warn-24')).selected, isTrue);
      await confirm(t, 'حفظ القاعدة');
      expect(server.ruleActs.single.$1, 'update 2');
      expect(server.ruleActs.single.$2, body);
      expect(find.text('عُدّلت القاعدة'), findsOneWidget);
      await end(t);
    });

    testWidgets('الخادم يرفض الساعة ⇒ رسالته؛ وتعذّر القائمة ⇒ سطرٌ و«أعد المحاولة»', (t) async {
      final r = await t.runAsync(() => DebtCutoffRulesApi.preview({
            'schedule': {'kind': 'daily', 'hour': 9},
            'scope': {'cats': ['activation']},
            'mode': 'ask',
          }));
      expect([r!.ok, r.message], [false, 'ساعة التشغيل بين 10:00 و19:00']);

      server.failRules = true;
      await openRules(t);
      expect(k('dcr-error'), findsOneWidget);
      expect(k('dcr-empty'), findsNothing, reason: 'لا «لا قواعد» كاذبة');
      server.failRules = false;
      await tap(t, k('dcr-retry'));
      expect(k('dcr-rule-1'), findsOneWidget);
      await end(t);
    });

    testWidgets('بلا «تعديل الإعدادات»: القواعد ونتائجها تُقرأ، والأزرار مقفلةٌ بمكانها ولا نداء', (t) async {
      await openRules(t, canManage: false);
      expect(k('dcr-add'), findsOneWidget, reason: 'مقفلٌ لا مخفيّ');
      await tap(t, k('dcr-add'));
      expect(find.text('قاعدة إيقافٍ مجدولة'), findsNothing);
      await tap(t, k('dcr-switch-1'));
      await tap(t, k('dcr-edit-1'));
      await tap(t, k('dcr-delete-1'));
      expect(find.text('تعديل القاعدة'), findsNothing);
      expect(find.text('حذف القاعدة'), findsNothing);
      expect(server.ruleActs, isEmpty);
      await tap(t, k('dcr-log-1'));
      expect(k('dcr-runs-1'), findsOneWidget, reason: 'السجلّ للقراءة');
      await end(t);
    });

    testWidgets('أضيق هاتف وخطٌّ ×1.2: الصفحة بالبطاقة والشارة، الشاشة بالسجلّ، والورقة بكلّ أنواع الموعد والمعاينة بلا فيض', (t) async {
      for (final w in const [320.0, 390.0]) {
        server = DcFakeServer(merged, rules: rc)..listKey = 'list_rule_due';
        ApiClient.dio.httpClientAdapter = server;
        DebtCutoffState.reset();
        await pumpScreen(t, const DebtCutoffScreen(), width: w, height: 7000, textScale: 1.2);
        expect(t.takeException(), isNull, reason: 'الصفحة @$w');
        await tap(t, k('dc-rules-open'));
        await tap(t, k('dcr-log-1'));
        await tap(t, k('dcr-log-2'));
        expect(t.takeException(), isNull, reason: 'الشاشة بالسجلّ @$w');
        await tap(t, k('dcr-edit-2'));
        await t.enterText(k('dcr-max'), '5000');
        await settle(t);
        expect(t.takeException(), isNull, reason: 'الورقة بخطأ المبلغ @$w');
        await t.enterText(k('dcr-max'), '');
        for (final kind in DcRuleKind.values) {
          await tap(t, k('dcr-kind-${kind.name}'));
          expect(t.takeException(), isNull, reason: '${kind.name} @$w');
        }
        await tap(t, k('dcr-kind-range'));
        await tap(t, k('dcr-from'));
        await t.tap(find.text('10').last);
        await settle(t);
        expect(k('dcr-range-bad'), findsOneWidget);
        expect(t.takeException(), isNull, reason: '«من» بعد «إلى» @$w');
        server.rulePreviewKey = 'preview_time_problem';
        await tap(t, k('dcr-kind-daily'));
        expect(t.takeException(), isNull, reason: 'وقتٌ أقرب من التحذير @$w');
        await end(t);
      }
    });
  });
}
