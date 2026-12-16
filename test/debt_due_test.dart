import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/debt_cutoff_api.dart' show DcResult;
import 'package:rad_mysvcs/api/debt_cutoff_manual_api.dart';
import 'package:rad_mysvcs/api/debt_due_api.dart';
import 'package:rad_mysvcs/api/receipt_settings_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/activate_sheet.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/debt_due_section.dart';
import 'package:rad_mysvcs/screens/subscribers/widgets/dc_timer_pill.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_fonts.dart';

/// «موعد التسديد» (١٤ ديسمبر ٢٠٢٦ — المالك على الصور: «تمام ابدي باقتراحك»):
///   ١. عقد الخادم الحقيقيّ (ردود E2E ~/kits/debt_due/e2e/contract.json): DueInfo وDcManual بنوعه.
///   ٢. التاريخ والنصوص: أيّامٌ تقويميّة من «اليوم» الذي يقوله الخادم، واسم اليوم، و«بعد أسبوع».
///   ٣. المتحكّم: قراءةٌ واحدة، الاقتراح، القفل («لا يُوقَف» أو بلا صلاحيّة)، والضبط بعد النجاح ونتائجه.
///   ٤. نافذة التجديد الحقيقيّة أمام خادمٍ وهميّ: القسم مع الدين وحده، الاختيار يصل الخادم بعد التفعيل، والنقديّ وصفّ «كل الشركات» بلا طلب.
///   ٥. الشارة: «تذكير فقط» بلونها وجرسها، و«يُوقَف» كما كانت.
void main() {
  final contract = jsonDecode(File('test/fixtures/debt_due_contract.json').readAsStringSync()) as Map<String, dynamic>;
  Map<String, dynamic> body(String k) => Map<String, dynamic>.from((contract[k] as Map)['body'] as Map);

  group('١) عقد الخادم', () {
    test('قراءة النافذة الافتراضيّة', () {
      final i = DueInfo.fromBody(body('sub_default'));
      expect((i.supported, i.exempt, i.mode, i.days, i.maxDays, i.remindTimes, i.remindGapDays, i.today, i.item, i.canSet, i.canDisable),
          (true, false, DcmMode.disable, 7, 90, 3, 3, '2026-12-14', null, true, true));
      expect(i.presets, [3, 7, 14]);
    });
    test('موعدٌ قائم «تذكير فقط» بنوعه ومصدره', () {
      final i = DueInfo.fromBody(body('sub_pending'));
      expect(i.item, isNotNull);
      expect((i.item!.remind, i.item!.fromDue, i.item!.reminds, i.mode), (true, true, 0, DcmMode.remind));
      expect(i.item!.dueAtMs, i.item!.runAtMs);
    });
    test('الضبط: «يُوقَف» و«تذكير فقط»', () {
      final d = DcManual.fromJson(body('post_disable')['item'])!;
      final r = DcManual.fromJson(body('post_remind')['item'])!;
      expect((d.mode, d.fromDue, d.warn), (DcmMode.disable, true, true));
      expect((r.mode, r.fromDue, r.warn, r.debt), (DcmMode.remind, true, false, 32000));
    });
    test('القائمة بـ?with=remind فيها النوعان، والقديمة «يُوقَف» وحده', () {
      final n = DcManualList.fromJson(body('list_new'));
      final o = DcManualList.fromJson(body('list_old'));
      expect(n.items.any((x) => x.remind), isTrue);
      expect(o.items.every((x) => !x.remind), isTrue);
    });
    test('الميزة غير متاحة ⇒ off، وخادمٌ أقدم بلا mode ⇒ «يُوقَف»', () {
      expect(DueInfo.fromBody({'success': true, 'supported': false, 'data': null}).supported, isFalse);
      final m = DcManual.fromJson({'id': 1, 'username': 'u', 'run_at': 1, 'status': 'pending'})!;
      expect((m.mode, m.source, m.reminds), (DcmMode.disable, null, 0));
    });
  });

  group('٢) التاريخ والنصوص', () {
    test('أيّامٌ تقويميّة واسم اليوم', () {
      expect(dueAdd('2026-12-14', 7), '2026-12-21');
      expect(dueAdd('2026-12-29', 3), '2027-01-01');
      expect(dueDaysBetween('2026-12-14', '2026-12-28'), 14);
      expect(dueDayLabel('2026-12-20'), 'الأحد 2026/12/20');
      expect(dueDayLabel('2026-12-21'), 'الاثنين 2026/12/21');
      expect(dueParse('2026-02-30'), isNull);
    });
    test('«بعد أسبوع» و«غداً» وأسماء الأزرار', () {
      expect([dueAfterLabel(1), dueAfterLabel(3), dueAfterLabel(7), dueAfterLabel(14)], ['غداً', 'بعد 3 أيام', 'بعد أسبوع', 'بعد أسبوعين']);
      expect([duePresetLabel(3), duePresetLabel(7), duePresetLabel(14)], ['3 أيام', 'أسبوع', 'أسبوعين']);
    });
    test('سطر الموعد: «يُوقَف» كما كان، و«تذكير فقط» بموعده ثمّ رقم التذكير', () {
      final at = DateTime.utc(2026, 12, 20, 9).millisecondsSinceEpoch;
      final now = DateTime.utc(2026, 12, 13, 9);
      expect(dcmTimerLine(DcManual(id: 1, username: 'u', runAtMs: at, status: DcManualStatus.pending), now: now), 'يُوقَف 2026/12/20 · 12:00 — بعد 7 أيام');
      expect(dcmTimerLine(DcManual(id: 1, username: 'u', runAtMs: at, status: DcManualStatus.pending, mode: DcmMode.remind), now: now),
          'تذكير فقط بالتسديد 2026/12/20 — بعد 7 أيام');
      expect(dcmTimerLine(DcManual(id: 1, username: 'u', runAtMs: at, status: DcManualStatus.pending, mode: DcmMode.remind, reminds: 1)),
          'تذكير فقط — التذكير 2 من 3 يوم 2026/12/20');
      expect(dcmResult(DcManual(id: 1, username: 'u', runAtMs: at, status: DcManualStatus.done, mode: DcmMode.remind)), 'أُرسلت تذكيرات التسديد — بلا إيقاف');
      expect(dcmResult(DcManual(id: 1, username: 'u', runAtMs: at, status: DcManualStatus.paid, mode: DcmMode.remind)), 'سدّد — توقّف التذكير');
    });
  });

  group('٣) المتحكّم', () {
    DueInfo info({bool canDisable = true, bool exempt = false, DcmMode mode = DcmMode.disable, int days = 7}) => DueInfo(
          supported: true, canSet: true, canDisable: canDisable, exempt: exempt, mode: mode, days: days, today: '2026-12-14');
    test('قراءةٌ واحدة ولو تكرّر الطلب — «بلا موعد» افتراضيّاً (اختياريّ)، والنوع من الخادم', () async {
      var n = 0;
      final c = DebtDueController(idx: '7', username: 'u7', fetch: () async {
        n++;
        return DcResult(data: info(days: 3, mode: DcmMode.remind));
      });
      c.ensureLoaded();
      c.ensureLoaded();
      await Future<void>.delayed(Duration.zero);
      expect(n, 1);
      // المالك (١٤ ديسمبر مساءً): «مفترض ان تكون اختياري مو اجبار يحدد موعد التسديد» ⇒ لا يُختار موعدٌ عن الوكيل
      expect((c.usable, c.hasDue, c.preset, c.custom, c.mode, c.ruleDaysOrNull), (true, false, null, null, DcmMode.remind, null));
      c.pickPreset(3);
      expect((c.hasDue, c.dueDate, c.daysAhead, c.ruleDaysOrNull), (true, '2026-12-17', 3, 3));
      c.pickDate('2026-12-20');
      expect((c.hasDue, c.preset, c.dueDate), (true, null, '2026-12-20'));
      c.pickNone();
      expect((c.hasDue, c.preset, c.custom, c.ruleDaysOrNull), (false, null, null, null));
    });
    test('قاعدةٌ قائمة بموعدها (التفعيل التلقائي) ⇒ مختارة؛ و«بلا موعد» يمسحها', () async {
      final c = DebtDueController(idx: '7', username: 'u7', initialDays: 14, fetch: () async => DcResult(data: info()));
      c.ensureLoaded();
      await Future<void>.delayed(Duration.zero);
      expect((c.hasDue, c.preset, c.ruleDaysOrNull), (true, 14, 14));
      c.pickNone();
      expect((c.hasDue, c.ruleDaysOrNull), (false, null));
    });
    test('صفّ شركةٍ أخرى ⇒ لا طلب ولا قسم', () async {
      var n = 0;
      final c = DebtDueController(idx: '7', username: 'u7', enabled: false, fetch: () async {
        n++;
        return DcResult(data: info());
      });
      c.ensureLoaded();
      await Future<void>.delayed(Duration.zero);
      expect((n, c.usable), (0, false));
    });
    test('«يُوقَف» مقفل ⇒ «تذكير فقط» ولا يتغيّر بالاختيار', () async {
      final c = DebtDueController(idx: '7', username: 'u7', fetch: () async => DcResult(data: info(canDisable: false, exempt: true)));
      c.ensureLoaded();
      await Future<void>.delayed(Duration.zero);
      expect((c.mode, c.disableLocked), (DcmMode.remind, true));
      c.pickMode(DcmMode.disable);
      expect(c.mode, DcmMode.remind);
      expect(c.lockReason, contains('لا يُوقَف'));
    });
    test('الضبط: يُرسل التاريخ والنوع، وبلا دين لا يُرسل شيئاً', () async {
      final sent = <Map<String, Object?>>[];
      final c = DebtDueController(
        idx: '7',
        username: 'u7',
        fetch: () async => DcResult(data: info()),
        send: ({String? idx, required String username, required String dueDate, required DcmMode mode, String? name}) async {
          sent.add({'idx': idx, 'username': username, 'due': dueDate, 'mode': mode, 'name': name});
          return DcResult(data: DcManual(id: 9, username: username, runAtMs: 1, status: DcManualStatus.pending, mode: mode));
        },
      );
      c.ensureLoaded();
      await Future<void>.delayed(Duration.zero);
      expect((await c.commit(hasDebt: false)).saved, isFalse);
      expect(sent, isEmpty);
      final none = await c.commit(hasDebt: true, name: 'علي');
      expect((none.saved, none.date, none.follow), (false, null, null));
      expect(sent, isEmpty, reason: '«بلا موعد» (الافتراضيّ) ⇒ لا ضبط ولو بقي دين');
      c.pickPreset(14);
      c.pickMode(DcmMode.remind);
      final r = await c.commit(hasDebt: true, name: 'علي');
      expect((r.saved, r.date, r.mode, r.follow), (true, '2026-12-28', DcmMode.remind, null));
      expect(sent.single, {'idx': '7', 'username': 'u7', 'due': '2026-12-28', 'mode': DcmMode.remind, 'name': 'علي'});
    });
    test('تعذّر الضبط ⇒ سطر متابعة بالسبب؛ «لا دين» عند الخادم ⇒ لا شيء', () async {
      DebtDueController make(String code, String msg) => DebtDueController(
            idx: '7',
            username: 'u7',
            fetch: () async => DcResult(data: info()),
            send: ({String? idx, required String username, required String dueDate, required DcmMode mode, String? name}) async =>
                DcResult<DcManual>(message: msg, code: code),
          );
      final a = make('DUE_EXEMPT', 'هذا المشترك في قائمة «لا يُوقَف»');
      a.ensureLoaded();
      await Future<void>.delayed(Duration.zero);
      a.pickPreset(7);
      final ra = await a.commit(hasDebt: true);
      expect(ra.saved, isFalse);
      expect(ra.follow!.text, 'تجدّد الاشتراك، ولم يُحفظ موعد التسديد: هذا المشترك في قائمة «لا يُوقَف» — حدّده من «إيقاف بتاريخ» بصفحته');
      final b = make('DUE_NO_DEBT', 'لا دين عليه');
      b.ensureLoaded();
      await Future<void>.delayed(Duration.zero);
      b.pickPreset(7);
      final rb = await b.commit(hasDebt: true);
      expect((rb.saved, rb.follow), (false, null));
    });
  });

  group('٤) نافذة التجديد', () {
    late _Server server;
    setUpAll(() async {
      await loadAppFonts();
      WidgetController.hitTestWarningShouldBeFatal = true;
    });
    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({'auth.admin_id': '1', 'auth.admin_username': 'agent1'});
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
      ReceiptSettingsApi.clearCache();
      server = _Server();
      ApiClient.dio.httpClientAdapter = server;
    });

    Subscriber subOf({String? companyKey}) => Subscriber.fromJson({
          'idx': '55',
          'username': 'ali@net',
          'firstname': 'علي',
          'lastname': 'حسن',
          'profile_id': 4,
          'profile_name': 'Family',
        }).withCompany(companyKey);

    Future<ValueNotifier<Object?>> open(WidgetTester t, {Subscriber? sub, double width = 390, double scale = 1.0}) async {
      t.view.physicalSize = Size(width, 900);
      t.view.devicePixelRatio = 1.0;
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      final closedWith = ValueNotifier<Object?>(#open);
      final s = sub ?? subOf();
      await t.pumpWidget(EasyLocalization(
        supportedLocales: const [Locale('ar'), Locale('en')],
        path: 'assets/translations',
        startLocale: const Locale('ar'),
        fallbackLocale: const Locale('ar'),
        saveLocale: false,
        assetLoader: const _DiskLoader(),
        child: Builder(
          builder: (ctx) => MaterialApp(
            locale: ctx.locale,
            supportedLocales: ctx.supportedLocales,
            localizationsDelegates: ctx.localizationDelegates,
            home: Scaffold(
              body: Builder(
                builder: (c) => Center(
                  child: TextButton(onPressed: () async => closedWith.value = await showActivateSheet(c, s), child: const Text('open')),
                ),
              ),
            ),
          ),
        ),
      ));
      await t.pumpAndSettle();
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      return closedWith;
    }

    Future<void> settleWhile(WidgetTester t, bool Function() waiting) async {
      for (var i = 0; i < 100 && waiting(); i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pumpAndSettle();
    }

    Future<void> tapIn(WidgetTester t, Finder f) async {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    Future<void> renew(WidgetTester t, ValueNotifier<Object?> closed) async {
      // تنبيهٌ ظاهر (سبب القفل) يغطّي الزرّ أسفل النافذة ⇒ يُنتظر زواله
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      final go = find.text('تجديد الآن');
      await tapIn(t, go.last);
      await settleWhile(t, () => identical(closed.value, #open));
      await t.pump(const Duration(seconds: 12));
      await t.pumpAndSettle();
    }

    testWidgets('بالدين: القسم «بلا موعد» افتراضيّاً، والاختيار يصل الخادم بعد التفعيل', (t) async {
      final closed = await open(t);
      expect(find.byKey(const ValueKey('debt-due')), findsOneWidget);
      expect(find.byKey(const ValueKey('debt-due-none')), findsOneWidget);
      expect(find.byKey(const ValueKey('debt-due-day')), findsNothing, reason: 'بلا موعد ⇒ لا تاريخ');
      expect(find.byKey(const ValueKey('debt-due-mode')), findsNothing, reason: 'بلا موعد ⇒ لا «إن لم يسدّد بالموعد»');
      await tapIn(t, find.byKey(const ValueKey('debt-due-preset-7')));
      expect(find.text('الاثنين 2026/12/21'), findsOneWidget);
      expect(find.text('بعد أسبوع'), findsOneWidget);
      expect(find.textContaining('يُوقَف يوم 2026/12/21 إن لم يسدّد'), findsOneWidget);
      await tapIn(t, find.byKey(const ValueKey('debt-due-preset-3')));
      expect(find.text('الخميس 2026/12/17'), findsOneWidget);
      await tapIn(t, find.text('تذكير فقط'));
      expect(find.text('لا يُوقَف — يصله تذكيرٌ بالتسديد يوم 2026/12/17 ثمّ كلّ 3 أيام (3 مرّات)'), findsOneWidget);
      expect(server.dueGets, 1);
      await renew(t, closed);
      expect(closed.value, isTrue);
      final activateAt = server.order.indexOf('activate');
      final dueAt = server.order.indexOf('due');
      expect(activateAt >= 0 && dueAt > activateAt, isTrue, reason: 'الموعد بعد نجاح التفعيل وحده: ${server.order}');
      expect(server.dueBodies.single, {'idx': '55', 'username': 'ali@net', 'due_date': '2026-12-17', 'mode': 'remind', 'name': 'علي حسن'});
      expect(t.takeException(), isNull);
    });

    testWidgets('«بلا موعد» (الافتراضيّ): التجديد بالدين لا يضبط موعداً، والعودة إليه تخفي القسم', (t) async {
      final closed = await open(t);
      await tapIn(t, find.byKey(const ValueKey('debt-due-preset-14')));
      expect(find.byKey(const ValueKey('debt-due-mode')), findsOneWidget);
      await tapIn(t, find.byKey(const ValueKey('debt-due-none')));
      expect(find.byKey(const ValueKey('debt-due-mode')), findsNothing);
      expect(find.byKey(const ValueKey('debt-due-day')), findsNothing);
      await renew(t, closed);
      expect(closed.value, isTrue);
      expect(server.dueBodies, isEmpty, reason: 'اختياريّ: بلا موعد ⇒ لا ضبط');
      expect(find.textContaining('ولم يُحفظ موعد التسديد'), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('نقديّ: لا قسم ولا قراءة ولا ضبط', (t) async {
      final closed = await open(t);
      await tapIn(t, find.text('نقدي'));
      expect(find.byKey(const ValueKey('debt-due')), findsNothing);
      await renew(t, closed);
      expect(closed.value, isTrue);
      expect(server.dueBodies, isEmpty);
      expect(t.takeException(), isNull);
    });

    testWidgets('«يُوقَف» مقفل (بقائمة «لا يُوقَف»): قفلٌ بمكانه، وسببه، والضبط «تذكير فقط»', (t) async {
      server.exempt = true;
      final closed = await open(t);
      await tapIn(t, find.byKey(const ValueKey('debt-due-preset-7')));
      expect(find.byKey(const ValueKey('debt-due-lock')), findsOneWidget);
      final tile = find.byKey(const ValueKey('debt-due-mode'));
      expect(find.descendant(of: tile, matching: find.byIcon(LucideIcons.lock300)), findsOneWidget);
      await tapIn(t, find.descendant(of: tile, matching: find.text('يُوقَف')));
      expect(find.textContaining('لا يُوقَف — يصله تذكيرٌ'), findsOneWidget, reason: 'بقي «تذكير فقط»');
      await renew(t, closed);
      expect(server.dueBodies.single['mode'], 'remind');
      expect(t.takeException(), isNull);
    });

    testWidgets('الميزة غير متاحة لصفحته ⇒ لا قسم، والتجديد كما كان', (t) async {
      server.supported = false;
      final closed = await open(t);
      expect(find.byKey(const ValueKey('debt-due')), findsNothing);
      await renew(t, closed);
      expect(closed.value, isTrue);
      expect(server.dueBodies, isEmpty);
    });

    // صفّ شركةٍ يعرفها «كل الشركات» وتعطي الإيقاف: قراءته وضبطه بشركته (dc_merged_rows_test)
    testWidgets('صفّ شركةٍ لا يعرفها «كل الشركات» ⇒ لا قراءة ولا قسم', (t) async {
      await open(t, sub: subOf(companyKey: 'c0000000000a1'));
      expect(server.dueGets, 0);
      expect(find.byKey(const ValueKey('debt-due')), findsNothing);
    });

    testWidgets('تعذّر الضبط ⇒ التجديد تمّ والنافذة تُغلق، وسطر المتابعة يقول السبب', (t) async {
      server.dueFail = true;
      final closed = await open(t);
      await tapIn(t, find.byKey(const ValueKey('debt-due-preset-7')));
      await renew(t, closed);
      expect(closed.value, isTrue);
      expect(find.textContaining('ولم يُحفظ موعد التسديد'), findsOneWidget);
      await t.pump(const Duration(seconds: 12));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });

    testWidgets('320 × 1.2: لا نصّ يُقصّ في القسم', (t) async {
      await open(t, width: 320, scale: 1.2);
      await tapIn(t, find.byKey(const ValueKey('debt-due-preset-7')));
      await tapIn(t, find.text('تذكير فقط'));
      expect(t.takeException(), isNull);
      for (final e in find.descendant(of: find.byKey(const ValueKey('debt-due')), matching: find.byType(RichText)).evaluate()) {
        final p = e.renderObject! as RenderParagraph;
        expect(p.didExceedMaxLines, isFalse, reason: p.text.toPlainText());
      }
    });
  });

  group('٥) الشارة', () {
    Widget host(Widget w) => MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: Center(child: w))));
    final at = DateTime.utc(2026, 12, 20, 9).millisecondsSinceEpoch;
    testWidgets('«تذكير فقط»: جرسٌ و«تذكير 12/20»، و«يُوقَف» بمؤقّته كما كان', (t) async {
      await t.pumpWidget(host(DcmTimerPill(item: DcManual(id: 3, username: 'u', runAtMs: at, status: DcManualStatus.pending, mode: DcmMode.remind), dense: true)));
      expect(find.text('تذكير 12/20'), findsOneWidget);
      expect(find.byIcon(LucideIcons.bellRing300), findsOneWidget);
      await t.pumpWidget(host(DcmTimerPill(item: DcManual(id: 3, username: 'u', runAtMs: at, status: DcManualStatus.pending))));
      expect(find.text('يُوقَف 2026/12/20 · 12:00'), findsOneWidget);
      expect(find.byIcon(LucideIcons.timer300), findsOneWidget);
      expect(DcmTimerPill.textOf(DcManual(id: 3, username: 'u', runAtMs: at, status: DcManualStatus.pending, mode: DcmMode.remind)), 'تذكير فقط · 2026/12/20');
    });
  });
}

class _DiskLoader extends AssetLoader {
  const _DiskLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) => Future.value(
        jsonDecode(File('assets/translations/${locale.languageCode}.json').readAsStringSync()) as Map<String, dynamic>,
      );
}

/// خادمٌ وهميّ: activation-data بدين، والتفعيل ينجح، و«موعد التسديد» بقراءته وضبطه (يسجّل الترتيب والأجسام).
class _Server implements HttpClientAdapter {
  bool supported = true;
  bool exempt = false;
  bool dueFail = false;
  int dueGets = 0;
  final order = <String>[];
  final dueBodies = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final body = options.data is Map ? Map<String, dynamic>.from(options.data as Map) : const <String, dynamic>{};
    final (int, Map<String, dynamic>) reply = switch ((options.method, options.path)) {
      (_, '/api/v2/subscribers/55/activation-data') => (
          200,
          {
            'success': true,
            'data': {
              'user_price': 46000,
              'price_after_discount': 46000,
              'profile_name': 'Family',
              'profile_id': 4,
              'profile_duration': '30',
              'current_balance': 0,
              'manager_balance': 0,
            },
          }
        ),
      ('POST', '/api/v2/subscribers/55/activate') => () {
          order.add('activate');
          return (
            200,
            <String, dynamic>{
              'success': true,
              'data': {
                'new_balance': body['paymentType'] == 'cash' ? 0 : -46000,
                'updated': {'expiration': '2027-01-14 10:00:00', 'remaining_days': 30},
              },
            }
          );
        }(),
      ('GET', '/api/v2/debt-cutoff/due/sub') => () {
          dueGets++;
          return (
            200,
            <String, dynamic>{
              'success': true,
              'supported': supported,
              'data': supported
                  ? {
                      'sub': '55', 'exempt': exempt, 'mode': exempt ? 'remind' : 'disable', 'days': 7, 'presets': [3, 7, 14], 'max_days': 90,
                      'remind_times': 3, 'remind_gap_days': 3, 'due_hour': 12, 'today': '2026-12-14', 'item': null, 'can_set': true,
                      'can_disable': !exempt,
                    }
                  : null,
            }
          );
        }(),
      ('POST', '/api/v2/debt-cutoff/due') => () {
          order.add('due');
          dueBodies.add(body);
          if (dueFail) return (409, <String, dynamic>{'success': false, 'code': 'DUE_EXEMPT', 'message': 'هذا المشترك في قائمة «لا يُوقَف»'});
          return (
            200,
            <String, dynamic>{
              'success': true,
              'item': {
                'id': 9, 'idx': '55', 'username': 'ali@net', 'run_at': DateTime.utc(2026, 12, 17, 9).millisecondsSinceEpoch, 'warn': body['mode'] == 'disable',
                'status': 'pending', 'debt': 46000, 'mode': body['mode'], 'source': 'due', 'due_at': DateTime.utc(2026, 12, 17, 9).millisecondsSinceEpoch,
                'reminds': 0,
              },
              'marked': true,
            }
          );
        }(),
      (_, '/api/v2/receipt-settings') => (200, {'success': true, 'data': {'auto_print': false, 'show_qr': false}}),
      _ => (404, {'success': false}),
    };
    return ResponseBody.fromString(jsonEncode(reply.$2), reply.$1, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}
