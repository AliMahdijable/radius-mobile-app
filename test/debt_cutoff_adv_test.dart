import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/debt_cutoff_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/reports/debt_cutoff_exempt_sheet.dart';
import 'package:rad_mysvcs/screens/reports/debt_cutoff_screen.dart';
import 'package:rad_mysvcs/screens/subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'debt_cutoff/dc_server.dart';
import 'employee_ledger/ledger_fixture.dart' show LedgerDiskLoader;
import 'sim_el/sim_harness.dart';

/// «إيقاف المدينين» — الإعدادات المتقدّمة بالتطبيق (٩ ديسمبر — المالك: «يستثني فئة معينة … استثناء من الإطفاء» ثمّ «تمام … ابدي بيها هاي
/// الترتيب»): «لا يطفى» بسببٍ ومدّة ولمجموعة ومن صفحة المشترك، «الحدّ الأدنى للدين»، «أيّامٌ بلا إطفاء».
/// `debt_cutoff/server_contract_debt_cutoff_adv.json` **ولّده كود الخادم نفسه** (0c4dcb83 — `~/kits/debt_cutoff/src/e2e/adv_e2e.js` بـDUMP على
/// MySQL مؤقّت): القائمة بعد الاستثناءات (a4 حتى ١٣ ديسمبر، a5 موقوفٌ ومستثنىً حتى ١٢، a2 دون الحدّ)، قائمة «لا يطفى»، حال مشترك، الإعدادات
/// بأيّامٍ بلا إطفاء، معاينة قاعدةٍ بيومٍ بلا إطفاء. النموذج يقرأ كلّ مفتاح (مفتاحٌ جديد بلا قرارٍ يُفشل الاختبار)، ثمّ الشاشة على الخادم الوهميّ
/// بالردود نفسها، وورقة «لا يطفى»، وزرّ صفحة المشترك.
void main() {
  final adv = jsonDecode(File('test/debt_cutoff/server_contract_debt_cutoff_adv.json').readAsStringSync()) as Map<String, dynamic>;
  final main = jsonDecode(File('test/debt_cutoff/server_contract_debt_cutoff.json').readAsStringSync()) as Map<String, dynamic>;
  Map<String, dynamic> data(String k) => (adv[k] as Map)['data'] as Map<String, dynamic>;
  int bag(int y, int mo, int d, [int h = 0]) => DateTime.utc(y, mo, d, h).subtract(const Duration(hours: 3)).millisecondsSinceEpoch;

  group('النموذج يقرأ ردّ الخادم الحقيقيّ', () {
    test('المفاتيح الجديدة كلّها بقرارٍ هنا', () {
      final l = data('list_exempt');
      expect((l['settings'] as Map).keys.toSet(), {
        'enabled', 'mode', 'kinds', 'reenable', 'warn', 'channels', 'scope', 'applies_from', 'min_amount', 'quiet', 'quiet_now',
        'skip_packages', 'managers',
      });
      expect((l['counts'] as Map).keys.toSet(),
          {'indebt', 'watch', 'warn', 'due', 'disabled', 'exempt', 'mismatch', 'small', 'skip_package', 'skip_manager', 'pending', 'due_sum'});
      for (final it in (l['items'] as List).cast<Map>()) {
        expect(it.keys.toSet(), {
          'sub', 'username', 'name', 'idx', 'status', 'due_total', 'balance', 'due', 'next_at', 'exempt', 'exempt_until', 'small', 'skip',
          'postponed_until', 'disabled_at', 'disabled_by', 'last_error', 'rule',
        }.difference(it.containsKey('name') ? {} : {'name'}), reason: '${it['sub']}');
      }
      expect((data('settings_quiet')['quiet'] as Map).keys.toSet(), {'days', 'dates', 'until'});
      expect(data('exempt_list').keys.toSet(), {'items', 'total', 'max_days', 'reason_max'});
      for (final it in (data('exempt_list')['items'] as List).cast<Map>()) {
        expect(it.keys.toSet().difference({'name'}), {'sub', 'username', 'idx', 'reason', 'until', 'by', 'at', 'debt'});
      }
      expect(data('exempt_sub').keys.toSet(), {'sub', 'exempt', 'until', 'reason', 'by', 'at', 'enabled', 'max_days', 'reason_max'});
    });

    test('القائمة: «حتى…» و«دون الحدّ الأدنى» وعدّه', () {
      final l = DcList.fromJson(data('list_exempt'))!;
      final by = {for (final it in l.items) it.sub: it};
      expect(by['a4']!.exempt, isTrue);
      expect(by['a4']!.exemptUntilMs, bag(2026, 12, 13, 12));
      expect(dcExemptBadge(by['a4']!.exemptUntilMs), 'لا يطفى حتى 2026/12/13');
      expect(by['a5']!.status, DcStatus.disabled);
      expect(dcExemptBadge(by['a5']!.exemptUntilMs), 'لا يطفى حتى 2026/12/12');
      expect(by['a2']!.small, isTrue);
      expect(by['a1']!.small, isFalse);
      expect(l.counts.small, 1);
      expect(dcExemptBadge(null), 'لا يطفى أبداً');
    });

    test('الإعدادات: الحدّ الأدنى وأيّامٌ بلا إطفاء وسطرها، وجسم الحفظ', () {
      final s = DcSettings.fromJson(data('settings_quiet'));
      expect(s.minAmount, 10000);
      expect(s.quiet.days, [4]);
      expect(s.quiet.dates, ['2026-12-25']);
      expect(s.quiet.untilMs, isNull);
      expect(s.quietNow, isTrue);
      expect(dcSettingsLine(s), 'تفعيل: أسبوع · يطفي تلقائيّاً · لا يطفى من دينه أقلّ من IQD 10,000 · بلا إطفاء: الخميس · 2026/12/25');
      expect(s.toPreviewBody()['min_amount'], 10000);
      expect(s.toPreviewBody().containsKey('quiet'), isFalse, reason: '«أيّام بلا إطفاء» لا تغيّر العدّ');
      expect(s.toBody()['quiet'], {'days': [4], 'dates': ['2026-12-25'], 'until': null});
      // «حتى» مختارٌ يوماً يُرسل يوماً؛ والمحفوظ (نهاية اليوم) يُرسل يومه لا غده
      final picked = s.copyWith(quiet: s.quiet.copyWith(untilDay: '2026-12-20'));
      expect(picked.toBody()['quiet'], {'days': [4], 'dates': ['2026-12-25'], 'until': '2026-12-20'});
      final saved = DcSettings.fromJson({...data('settings_quiet'), 'quiet': {'days': [5, 6], 'dates': [], 'until': '2026-12-20T21:00:00.000Z'}});
      expect(saved.quiet.untilYmd, '2026-12-20');
      expect(dcQuietLine(saved.quiet), 'بلا إطفاء: السبت، الجمعة · حتى 2026/12/20', reason: 'السبت أوّلاً (ترتيب العراق)');
      expect(saved.quiet.copyWith(clearUntil: true).toJson()['until'], isNull);
      expect(s.copyWith(minAmount: 0).toPreviewBody()['min_amount'], isNull, reason: '٠ = بلا حدّ');
      // خادمٌ قبل الإعدادات المتقدّمة ⇒ بلا حدٍّ ولا أيّام
      final old = DcSettings.fromJson(const {'enabled': true});
      expect([old.minAmount, old.quiet.isEmpty, old.quietNow], [0, isTrue, isFalse]);
    });

    test('خانة الحدّ الأدنى: العربيّة تُحوَّل، والفارغ بلا حدّ، وفوق ١٠٠ مليون مرفوض', () {
      expect(dcParseMinAmount('٢٠٠٠٠'), (value: 20000, bad: false));
      expect(dcParseMinAmount(''), (value: null, bad: false));
      expect(dcParseMinAmount('10,000'), (value: 10000, bad: false));
      expect(dcParseMinAmount('999999999'), (value: null, bad: true));
      expect(dcMinAmountInputText('١٢a٣'), '123');
    });

    test('قائمة «لا يطفى» وحال المشترك', () {
      final items = [for (final x in data('exempt_list')['items'] as List) DcExemptItem.fromJson(x)].whereType<DcExemptItem>().toList();
      expect(items.map((x) => x.sub).toList(), ['a4', 'a5', 'a6', 'old_exempt']);
      expect([items[0].name, items[0].reason, items[0].by, items[0].debt], ['زينب كاظم', 'مسافر — يسدّد بعد رجوعه', 'owner', 35000]);
      expect(items[2].untilMs, isNull);
      final one = DcExemptOne.fromJson(data('exempt_sub'))!;
      expect([one.sub, one.exempt, one.enabled, dcUntilDay(one.untilMs)], ['a5', true, true, '2026/12/12']);
    });

    test('«استثناء بالباقة/بالمدير»: الإعدادات وسطرها وجسمها، و«معلَّق» القائمة وعدّه', () {
      final s = DcSettings.fromJson(data('settings_skip'));
      expect(s.skipPackages, [const DcSkipPackage(id: '9', name: 'VIP')]);
      expect([s.managers.mode, s.managers.list], ['except', ['m2']]);
      expect(dcSkipLines(s), ['باقاتٌ مستثناة: VIP', 'إلّا مشتركي: m2']);
      expect(s.toPreviewBody()['skip_packages'], [{'id': '9', 'name': 'VIP'}], reason: 'يغيّران العدّ ⇒ بالمعاينة');
      expect(s.toPreviewBody()['managers'], {'mode': 'except', 'list': ['m2']});
      expect(const DcManagersRule(mode: 'only').toJson(), {'mode': 'off', 'list': []}, reason: '«وحدهم» بلا مدير ⇒ مطفأ');
      expect(DcManagersRule.fromJson(const {'mode': 'only', 'list': []}).off, isTrue);
      final l = DcList.fromJson(data('list_skip'))!;
      expect([for (final it in l.items) (it.sub, it.status, it.skip)], [('b3', DcStatus.watch, 'unknown')]);
      expect([l.counts.skipPackage, l.counts.skipManager, l.counts.pending], [1, 1, 1]);
      final old = DcSettings.fromJson(const {'enabled': true});
      expect([old.skipPackages, old.managers.off], [isEmpty, isTrue], reason: 'خادمٌ قبلها ⇒ بلا استثناء');
    });

    test('جسم «لا يطفى»: سطرٌ، مجموعة، صفحة المشترك', () {
      expect(const DcExemptTarget.sub('a1').toJson(), {'sub': 'a1'});
      expect(const DcExemptTarget.many(['a2', 'a3']).toJson(), {'subs': ['a2', 'a3']});
      expect(const DcExemptTarget.subscriber(idx: '9', username: 'ali').toJson(), {'idx': '9', 'username': 'ali'});
    });
  });

  group('الشاشة', () {
    late DcFakeServer server;
    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
      PermissionsService.debugReset();
      PermissionsService.debugSet(isEmployee: false);
      DebtCutoffState.reset();
      // القائمة بعد الاستثناءات بإعدادات «أيّام بلا إطفاء» (الخميس + ٢٥ ديسمبر، اليوم بلا إطفاء) — كفحص الموقع
      final l = jsonDecode(jsonEncode(adv['list_exempt'])) as Map<String, dynamic>;
      (l['data'] as Map)['settings'] = data('settings_quiet');
      server = DcFakeServer({...main, ...adv, 'list_exempt': l})..listKey = 'list_exempt';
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
    String textOf(WidgetTester t, Finder f) {
      final texts = t.widgetList<Text>(find.descendant(of: f, matching: find.byType(Text), matchRoot: true));
      return texts.map((w) => w.data ?? w.textSpan?.toPlainText() ?? '').join(' ');
    }

    Future<void> open(WidgetTester t, {double width = 420, double height = 9000, double textScale = 1}) async {
      t.view.physicalSize = Size(width, height);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const DebtCutoffScreen(), textScale: textScale));
      await settle(t);
    }

    Future<void> tap(WidgetTester t, Finder f) async {
      await t.ensureVisible(f);
      await t.tap(f);
      await settle(t);
    }

    Future<void> end(WidgetTester t) async {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 5));
    }

    Future<void> save(WidgetTester t) => tap(t, find.descendant(of: k('dc-exempt-save'), matching: find.text('حفظ')));

    testWidgets('سطر الإعدادات و«اليوم بلا إطفاء»، والشارات، وبطاقة «لا يطفى» ورجوع أحدهم', (t) async {
      await open(t);
      expect(find.textContaining('لا يطفى من دينه أقلّ من IQD 10,000 · بلا إطفاء: الخميس · 2026/12/25'), findsOneWidget);
      expect(k('dc-quiet-now'), findsOneWidget);
      await tap(t, k('dc-filter-all'));
      expect(textOf(t, k('dc-exempt-tag-a4')), 'لا يطفى حتى 2026/12/13');
      expect(textOf(t, k('dc-exempt-tag-a5')), 'لا يطفى حتى 2026/12/12');
      expect(k('dc-small-a2'), findsOneWidget);
      expect(k('dc-status-a2'), findsNothing, reason: '«دون الحدّ الأدنى» بدل «ضمن المهلة» (مهلته انتهت)');
      expect(k('dc-status-a4'), findsOneWidget);
      expect(find.descendant(of: k('dc-exempt-a4'), matching: find.text('رجّعه ضمن الإيقاف')), findsOneWidget);
      expect(find.descendant(of: k('dc-exempt-a2'), matching: find.text('لا يطفى…')), findsOneWidget);
      // بطاقة «لا يطفى»: مطويّةٌ بعددها، ثمّ سطورها
      expect(server.exemptGets, greaterThan(0));
      expect(textOf(t, k('dc-exempt-count')), '4');
      expect(k('dc-exempt-item-a4'), findsNothing);
      await tap(t, k('dc-exempt-toggle'));
      final a4 = textOf(t, k('dc-exempt-item-a4'));
      for (final x in ['زينب كاظم', 'لا يطفى حتى 2026/12/13', 'IQD 35,000', 'السبب: مسافر — يسدّد بعد رجوعه', 'بواسطة owner · منذ 2026/12/09']) {
        expect(a4, contains(x));
      }
      expect(textOf(t, k('dc-exempt-item-old_exempt')), contains('لا يطفى أبداً'));
      expect(textOf(t, k('dc-exempt-item-old_exempt')), isNot(contains('IQD')), reason: 'بلا دين ⇒ بلا مبلغ');
      await tap(t, k('dc-exempt-remove-a6'));
      expect(server.acts.last.$1, 'exempt');
      expect(server.acts.last.$2, {'sub': 'a6', 'on': false});
      expect(find.text('رجع ضمن الإيقاف'), findsOneWidget);
      await end(t);
    });

    testWidgets('«لا يطفى…»: الورقة ⇒ «شهر» وسبب ⇒ {sub, on, days, reason} ونصّ «حتى…»؛ و«حتى تاريخ» ⇒ until', (t) async {
      await open(t);
      await tap(t, k('dc-exempt-a1'));
      expect(k('dc-exempt-sheet'), findsOneWidget);
      expect(find.text('علي حسين'), findsWidgets);
      for (final c in ['never', '7', '30', '90', 'date']) {
        expect(k('dc-exempt-choice-$c'), findsOneWidget, reason: c);
      }
      expect(find.text('لا يطفى بسبب الدين حتى ترجّعه بيدك.'), findsOneWidget, reason: '«أبداً» افتراضاً');
      await tap(t, k('dc-exempt-choice-30'));
      expect(find.textContaining('وتصله رسالة التحذير قبل نهايتها بيوم'), findsOneWidget);
      await t.enterText(k('dc-exempt-reason'), 'يسدّد آخر الشهر');
      await save(t);
      expect(server.acts.last.$2, {'sub': 'a1', 'on': true, 'reason': 'يسدّد آخر الشهر', 'days': 30});
      expect(find.textContaining('لا يطفى حتى '), findsWidgets);
      expect(k('dc-exempt-sheet'), findsNothing);
      // «حتى تاريخ» ⇒ منتقي التاريخ ⇒ until يوماً (بلا days)
      await tap(t, k('dc-exempt-a1'));
      await tap(t, k('dc-exempt-choice-date'));
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await tap(t, find.text('تأكيد'));
      final line = textOf(t, k('dc-exempt-date-line'));
      expect(line, startsWith('حتى نهاية يوم '));
      await save(t);
      final b = server.acts.last.$2;
      expect([b['sub'], b['on'], b.containsKey('days'), RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch('${b['until']}')], ['a1', true, false, true], reason: '$b');
      await end(t);
    });

    testWidgets('التحديد: مربّعاتٌ بلا أزرار السطور ⇒ «لا يطفى للمحدَّدين» ⇒ {subs} ثمّ يخرج التحديد', (t) async {
      await open(t);
      await tap(t, k('dc-filter-all'));
      await tap(t, k('dc-select'));
      expect(k('dc-pick-a2'), findsOneWidget);
      expect(k('dc-exempt-a2'), findsNothing, reason: 'أزرار السطور مخفيّةٌ بالتحديد');
      expect(k('dc-enable-a5'), findsNothing);
      final off = t.widget<ButtonStyleButton>(k('dc-select-exempt'));
      expect(off.onPressed, isNull, reason: 'بلا تحديد ⇒ مقفل');
      await tap(t, k('dc-pick-a2'));
      await tap(t, k('dc-pick-a3'));
      expect(find.text('لا يطفى للمحدَّدين (2)'), findsOneWidget);
      await tap(t, k('dc-select-exempt'));
      expect(find.text('2 مشترك'), findsWidgets);
      await save(t);
      expect(server.acts.last.$2, {'subs': ['a2', 'a3'], 'on': true});
      expect(k('dc-pick-a2'), findsNothing, reason: 'بعد الحفظ يخرج التحديد');
      await tap(t, k('dc-select'));
      await tap(t, k('dc-select-all'));
      expect(find.text('لا يطفى للمحدَّدين (7)'), findsOneWidget);
      await end(t);
    });

    testWidgets('الإعدادات المتقدّمة: المحفوظ، الحدّ ومعاينته، اليوم السابع مقفل، والحفظ بها', (t) async {
      await open(t, height: 2600);
      await tap(t, k('dc-settings-open'));
      await t.ensureVisible(k('dc-advanced'));
      expect(t.widget<TextField>(k('dc-min')).controller!.text, '10000');
      expect(find.descendant(of: k('dc-quiet-dates'), matching: find.text('2026/12/25')), findsOneWidget);
      await t.ensureVisible(k('dc-min'));
      await t.enterText(k('dc-min'), '٢٠٠٠٠');
      await t.pump(const Duration(milliseconds: 500));
      await settle(t);
      expect(server.previews.last['min_amount'], 20000, reason: 'المعاينة بالحدّ الجديد');
      await tap(t, k('dc-quiet-day-5'));
      // ستّة أيّام ⇒ السابع مقفل
      for (final d in [6, 0, 1, 2]) {
        await tap(t, k('dc-quiet-day-$d'));
      }
      // الأربعاء (3) مقفلٌ بعد ستّة ⇒ لا يُضاف؛ ثمّ الثلاثاء (2) يُزال
      await t.ensureVisible(k('dc-quiet-day-3'));
      await t.tap(k('dc-quiet-day-3'), warnIfMissed: false);
      await settle(t);
      await tap(t, k('dc-quiet-day-2'));
      await tap(t, find.descendant(of: k('dc-save'), matching: find.text('حفظ')));
      final b = server.saves.last;
      expect(b['min_amount'], 20000);
      expect(b['quiet'], {'days': [0, 1, 4, 5, 6], 'dates': ['2026-12-25'], 'until': null}, reason: 'السابع المقفل لم يُضَف');
      await end(t);
    });

    testWidgets('«استثناء بالباقة/بالمدير»: «تُقرأ باقته» بالقائمة، والمحفوظ، و«وحدهم» بمديرٍ مضاف ⇒ الحفظ بهما، وبلا مدير ⇒ مقفل', (t) async {
      server.listKey = 'list_skip';
      await open(t, height: 3200);
      expect(find.textContaining('باقاتٌ مستثناة: VIP · إلّا مشتركي: m2'), findsOneWidget);
      await tap(t, k('dc-filter-all'));
      expect(textOf(t, k('dc-pending-b3')), 'تُقرأ باقته ومديره');
      expect(k('dc-status-b3'), findsNothing);
      await tap(t, k('dc-settings-open'));
      await t.ensureVisible(k('dc-skip-packages'));
      expect(k('dc-skip-package-9'), findsOneWidget);
      expect(k('dc-manager-m2'), findsOneWidget);
      await tap(t, k('dc-managers-mode-only'));
      await tap(t, k('dc-manager-add'));
      await tap(t, k('dc-pick-item-m1'));
      expect(k('dc-manager-m1'), findsOneWidget);
      expect(server.previews.last['managers'], {'mode': 'only', 'list': ['m2', 'm1']}, reason: 'المعاينة بهما');
      await tap(t, find.descendant(of: k('dc-save'), matching: find.text('حفظ')));
      expect(server.saves.last['managers'], {'mode': 'only', 'list': ['m2', 'm1']});
      expect(server.saves.last['skip_packages'], [{'id': '9', 'name': 'VIP'}]);
      // بلا مدير ⇒ «اختر مديراً» والحفظ مقفل
      await tap(t, k('dc-settings-open'));
      await t.ensureVisible(k('dc-managers'));
      for (final u in ['m2']) {
        await tap(t, find.descendant(of: k('dc-manager-$u'), matching: find.byTooltip('احذف')));
      }
      expect(textOf(t, k('dc-managers-note')), 'اختر مديراً واحداً على الأقلّ');
      expect(find.descendant(of: k('dc-save'), matching: find.text('اختر مديراً')), findsOneWidget);
      await end(t);
    });

    testWidgets('الحدّ فوق ١٠٠ مليون ⇒ الحفظ مقفلٌ بتنبيهه', (t) async {
      await open(t, height: 2600);
      await tap(t, k('dc-settings-open'));
      await t.ensureVisible(k('dc-min'));
      await t.enterText(k('dc-min'), '999999999');
      await settle(t);
      expect(find.text('أكبر من المسموح'), findsOneWidget);
      expect(find.descendant(of: k('dc-save'), matching: find.text('صحّح الحدّ الأدنى')), findsOneWidget);
      await tap(t, find.descendant(of: k('dc-save'), matching: find.text('صحّح الحدّ الأدنى')));
      expect(server.saves, isEmpty);
      await end(t);
    });

    for (final w in [320.0, 390.0]) {
      testWidgets('$w بخطّ ١٢٠٪: الصفحة والورقة والإعدادات المتقدّمة بلا فيض', (t) async {
        await open(t, width: w, textScale: 1.2);
        await tap(t, k('dc-filter-all'));
        await tap(t, k('dc-select'));
        await tap(t, k('dc-select'));
        await tap(t, k('dc-exempt-toggle'));
        expect(t.takeException(), isNull);
        await tap(t, k('dc-exempt-a2'));
        await tap(t, k('dc-exempt-choice-30'));
        expect(t.takeException(), isNull);
        Navigator.of(t.element(k('dc-exempt-sheet'))).pop();
        await settle(t);
        await end(t);
        await open(t, width: w, height: 3200, textScale: 1.2);
        await tap(t, k('dc-settings-open'));
        await t.ensureVisible(k('dc-advanced'));
        await settle(t);
        expect(t.takeException(), isNull);
        await end(t);
      });
    }
  });

  group('ورقة «لا يطفى» وحدها', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
    });

    Future<void> pump(WidgetTester t, Widget sheet) async {
      t.view.physicalSize = const Size(420, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: sheet))));
      await t.pump();
    }

    testWidgets('مستثنىً: حاله وسببه، و«رجّعه ضمن الإيقاف» ⇒ on:false بلا مدّة', (t) async {
      final calls = <(bool, String?, int?, String?)>[];
      await pump(
        t,
        DcExemptSheet(
          target: const DcExemptTarget.subscriber(idx: '9', username: 'ali'),
          title: 'علي حسين',
          current: (untilMs: DateTime.utc(2026, 12, 20, 21).millisecondsSinceEpoch, reason: 'مسافر'),
          send: (target, on, {reason, days, until}) async {
            calls.add((on, reason, days, until));
            expect(target.toJson(), {'idx': '9', 'username': 'ali'});
            return const DcResult(data: (exempt: false, untilMs: null));
          },
        ),
      );
      expect(find.text('مستثنىً حتى 2026/12/20'), findsOneWidget);
      expect(find.text('السبب: مسافر'), findsOneWidget);
      expect(find.text('غيّر المدّة'), findsOneWidget);
      await t.tap(find.text('رجّعه ضمن الإيقاف'));
      await t.pump();
      expect(calls, [(false, null, null, null)]);
    });

    testWidgets('خطأ الخادم يبقى داخل الورقة بنصّه', (t) async {
      await pump(
        t,
        DcExemptSheet(
          target: const DcExemptTarget.sub('a1'),
          title: 'a1',
          send: (target, on, {reason, days, until}) async => const DcResult(message: 'تاريخ نهاية الاستثناء مضى — اختر تاريخاً قادماً'),
        ),
      );
      await t.tap(find.byKey(const ValueKey('dc-exempt-choice-7')));
      await t.pump();
      await t.tap(find.descendant(of: find.byKey(const ValueKey('dc-exempt-save')), matching: find.text('حفظ')));
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('dc-exempt-error')), findsOneWidget);
      expect(find.text('تاريخ نهاية الاستثناء مضى — اختر تاريخاً قادماً'), findsOneWidget);
    });
  });

  group('صفحة المشترك', () {
    late SimServer server;
    setUpAll(simSetUpAll);
    setUp(() async {
      server = await simSetUp();
      DebtCutoffState.reset();
      PermissionsService.debugReset();
    });
    tearDown(() {
      PermissionsService.debugReset();
      DebtCutoffState.reset();
    });

    const v = SimVariant(430, dark: false);
    Subscriber row() => Subscriber.fromJson({
          'idx': '9', 'username': 'ali9', 'firstname': 'علي', 'lastname': 'حسن', 'phone': '07701000001', 'profile_name': 'Economy',
          'profile_id': 7, 'expiration': '2026-10-15 10:00:00', 'remaining_days': 1, 'online_status': 0, 'enabled': 1, 'notes': '-35000',
        });

    void dc({required bool feature, Map<String, dynamic>? one}) {
      server.reply('GET', '/api/v2/debt-cutoff/me', 200, {
        'success': true,
        'data': {'feature_enabled': feature, 'can_manage': true, 'can_toggle': true},
      });
      server.reply('GET', '/api/v2/debt-cutoff/exempt/sub', 200, {'success': true, 'data': one ?? data('exempt_sub')});
      server.on('POST', '/api/v2/debt-cutoff/exempt', (o) => SimReply(200, {
            'success': true,
            'data': {'sub': 'ali9', 'exempt': (o.data as Map)['on'] != false, 'until': null},
          }));
    }

    Future<void> openDetail(WidgetTester t) async {
      await pumpSim(t, v, home: (_) => SubscriberDetailScreen(sub: row()), settle: false);
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
    }

    Future<void> openMoreToEnd(WidgetTester t) async {
      await t.tap(find.text('المزيد'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
    }

    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 3));
    }

    Finder dcAction() => find.byKey(const ValueKey('sub-dc-exempt'));

    testWidgets('مستثنىً حتى…: الزرّ بحاله ⇒ الورقة بحاله ⇒ «رجّعه» ⇒ /exempt {idx, username, on:false}', (t) async {
      dc(feature: true);
      await openDetail(t);
      expect(server.calls('GET', '/api/v2/debt-cutoff/exempt/sub').single.queryParameters, {'idx': '9', 'username': 'ali9'});
      await openMoreToEnd(t);
      await t.scrollUntilVisible(dcAction(), 200, scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
      expect(find.descendant(of: dcAction(), matching: find.text('لا يطفى')), findsOneWidget);
      expect(find.descendant(of: dcAction(), matching: find.text('حتى 2026/12/12')), findsOneWidget);
      await t.tap(dcAction());
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.text('مستثنىً حتى 2026/12/12'), findsOneWidget);
      await t.tap(find.text('رجّعه ضمن الإيقاف'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(server.bodies('POST', '/api/v2/debt-cutoff/exempt'), [
        {'idx': '9', 'username': 'ali9', 'on': false},
      ]);
      await close(t);
    });

    testWidgets('الميزة مطفأةٌ للصفحة ⇒ لا زرّ ولا طلب حال؛ وغير مشغّلةٍ ولا هو مستثنى ⇒ لا زرّ', (t) async {
      dc(feature: false);
      await openDetail(t);
      expect(server.calls('GET', '/api/v2/debt-cutoff/exempt/sub'), isEmpty);
      await openMoreToEnd(t);
      expect(dcAction(), findsNothing);
      await close(t);
      DebtCutoffState.reset();
      dc(feature: true, one: {...data('exempt_sub'), 'exempt': false, 'until': null, 'enabled': false});
      await openDetail(t);
      await openMoreToEnd(t);
      expect(dcAction(), findsNothing);
      await close(t);
    });

    testWidgets('مديرٌ بلا «إيقاف الحساب» ⇒ كزرّ «تعطيل الحساب» نفسه', (t) async {
      dc(feature: true, one: {...data('exempt_sub'), 'exempt': false, 'until': null});
      PermissionsService.debugSet(isEmployee: true, permissions: const {'subscribers.view': true, 'subscribers.toggle': false});
      await openDetail(t);
      await openMoreToEnd(t);
      await t.scrollUntilVisible(dcAction(), 200, scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
      await t.tap(dcAction());
      await t.pump();
      expect(find.byKey(const ValueKey('dc-exempt-sheet')), findsNothing, reason: 'مقفلٌ بمكانه — لا ورقة');
      expect(server.calls('POST', '/api/v2/debt-cutoff/exempt'), isEmpty);
      await close(t);
    });
  });
}
