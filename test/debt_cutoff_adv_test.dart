import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/debt_cutoff_api.dart';
import 'package:rad_mysvcs/api/subscribers_api.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart' show SheetFooterBar;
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
/// الترتيب»): «لا يُوقَف» بسببٍ ومدّة ولمجموعة ومن صفحة المشترك، «الحدّ الأدنى للدين»، «أيّامٌ بلا إطفاء».
/// `debt_cutoff/server_contract_debt_cutoff_adv.json` **ولّده كود الخادم نفسه** (0c4dcb83 — `~/kits/debt_cutoff/src/e2e/adv_e2e.js` بـDUMP على
/// MySQL مؤقّت): القائمة بعد الاستثناءات (a4 حتى ١٣ ديسمبر، a5 موقوفٌ ومستثنىً حتى ١٢، a2 دون الحدّ)، قائمة «لا يُوقَف»، حال مشترك، الإعدادات
/// بأيّامٍ بلا إطفاء، معاينة قاعدةٍ بيومٍ بلا إطفاء. النموذج يقرأ كلّ مفتاح (مفتاحٌ جديد بلا قرارٍ يُفشل الاختبار)، ثمّ الشاشة على الخادم الوهميّ
/// بالردود نفسها، وورقة «لا يُوقَف»، وزرّ صفحة المشترك.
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
        'skip_packages', 'managers', 'good_payers',
      });
      expect((l['counts'] as Map).keys.toSet(), {
        'indebt', 'watch', 'warn', 'due', 'disabled', 'exempt', 'mismatch', 'small', 'skip_package', 'skip_manager', 'pending', 'ceiling',
        'good_payer', 'due_sum',
      });
      for (final it in [...(l['items'] as List), ...(data('list_ceiling')['items'] as List)].cast<Map>()) {
        expect(it.keys.toSet(), {
          'sub', 'username', 'name', 'idx', 'status', 'due_total', 'balance', 'due', 'next_at', 'exempt', 'exempt_until', 'small', 'skip',
          'ceiling', 'postponed_until', 'disabled_at', 'disabled_by', 'last_error', 'rule',
        }.difference(it.containsKey('name') ? {} : {'name'}), reason: '${it['sub']}');
      }
      expect((data('settings_quiet')['quiet'] as Map).keys.toSet(), {'days', 'dates', 'until'});
      expect(data('exempt_list').keys.toSet(), {'items', 'total', 'max_days', 'reason_max'});
      for (final it in (data('exempt_list')['items'] as List).cast<Map>()) {
        expect(it.keys.toSet().difference({'name'}), {'sub', 'username', 'idx', 'reason', 'until', 'by', 'at', 'debt', 'max_debt'});
      }
      expect(data('exempt_sub').keys.toSet(), {'sub', 'exempt', 'until', 'reason', 'by', 'at', 'max_debt', 'enabled', 'max_days', 'reason_max'});
      expect(data('exempt_ceiling').keys.toSet(), {'sub', 'exempt', 'until', 'reason', 'max_debt'});
    });

    test('القائمة: «حتى…» و«دون الحدّ الأدنى» وعدّه', () {
      final l = DcList.fromJson(data('list_exempt'))!;
      final by = {for (final it in l.items) it.sub: it};
      expect(by['a4']!.exempt, isTrue);
      expect(by['a4']!.exemptUntilMs, bag(2026, 12, 13, 12));
      expect(dcExemptBadge(by['a4']!.exemptUntilMs), 'لا يُوقَف حتى 2026/12/13');
      expect(by['a5']!.status, DcStatus.disabled);
      expect(dcExemptBadge(by['a5']!.exemptUntilMs), 'لا يُوقَف حتى 2026/12/12');
      expect(by['a2']!.small, isTrue);
      expect(by['a1']!.small, isFalse);
      expect(l.counts.small, 1);
      expect(dcExemptBadge(null), 'لا يُوقَف أبداً');
    });

    test('الإعدادات: الحدّ الأدنى وأيّامٌ بلا إطفاء وسطرها، وجسم الحفظ', () {
      final s = DcSettings.fromJson(data('settings_quiet'));
      expect(s.minAmount, 10000);
      expect(s.quiet.days, [4]);
      expect(s.quiet.dates, ['2026-12-25']);
      expect(s.quiet.untilMs, isNull);
      expect(s.quietNow, isTrue);
      expect(dcSettingsLine(s), 'تفعيل: أسبوع · يوقف تلقائيّاً · لا يُوقَف من دينه أقلّ من IQD 10,000 · بلا إطفاء: الخميس · 2026/12/25');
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

    test('قائمة «لا يُوقَف» وحال المشترك', () {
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

    test('(البندان ٥ و٦) «سقف الدين» و«الملتزمون بالدفع»: القائمة وعدّها والإعدادات وسطرها وجسمها، وشارة السقف', () {
      final l = DcList.fromJson(data('list_ceiling'))!;
      final by = {for (final it in l.items) it.sub: it};
      // c1 ضمن سقفه (٣٠٬٠٠٠ ≤ ٥٠٬٠٠٠) · c3 يساويه (لا يُوقَف) · c2 تجاوزه (٣٠٬٠٠٠ > ٢٠٬٠٠٠) ⇒ مستحقّ · g2 بلا سقف
      expect([for (final x in ['c1', 'c3', 'c2', 'g2']) (by[x]!.status, by[x]!.small, by[x]!.ceiling)], [
        (DcStatus.watch, true, 50000),
        (DcStatus.watch, true, 30000),
        (DcStatus.due, false, 20000),
        (DcStatus.due, false, null),
      ]);
      expect([l.counts.ceiling, l.counts.goodPayer], [2, 1]);
      expect(l.settings.goodPayers, 3);
      expect(dcSettingsLine(l.settings), endsWith(' · الملتزمون بالدفع: آخر 3 أشهر'));
      expect(l.settings.toPreviewBody()['good_payers'], 3, reason: 'يغيّر العدّ ⇒ بالمعاينة');
      expect(l.settings.copyWith(goodPayers: 6).toBody()['good_payers'], 6);
      expect(DcSettings.fromJson(const {'enabled': true}).goodPayers, 0, reason: 'خادمٌ قبلها ⇒ مطفأ');
      expect(DcSettings.fromJson(const {'enabled': true, 'good_payers': 5}).goodPayers, 0, reason: 'غير 3 و6 ⇒ مطفأ');
      expect(dcSettingsLine(l.settings.copyWith(goodPayers: 0)), isNot(contains('الملتزمون')));
      expect(DcList.fromJson(data('list_exempt'))!.items.every((it) => it.ceiling == null), isTrue);
      // الشارة: «يُوقَف فوق …» (وحتى يومه) للسقف؛ بلا سقفٍ أو صفرٍ ⇒ «لا يُوقَف…»
      expect(dcExemptBadgeOf(maxDebt: 50000), 'يُوقَف فوق IQD 50,000');
      expect(dcExemptBadgeOf(maxDebt: 50000, untilMs: bag(2026, 12, 21)), 'يُوقَف فوق IQD 50,000 حتى 2026/12/20');
      expect(dcExemptBadgeOf(maxDebt: 0, untilMs: bag(2026, 12, 21)), 'لا يُوقَف حتى 2026/12/20');
      expect(dcExemptBadgeOf(), 'لا يُوقَف أبداً');
      final one = DcExemptOne.fromJson({...data('exempt_sub'), ...data('exempt_ceiling'), 'enabled': true})!;
      expect([one.exempt, one.maxDebt, one.reason], [true, 50000, 'زبونٌ قديم']);
      expect(DcExemptOne.fromJson(data('exempt_sub'))!.maxDebt, isNull);
      final items = [for (final x in data('exempt_list')['items'] as List) DcExemptItem.fromJson(x)].whereType<DcExemptItem>();
      expect(items.every((x) => x.maxDebt == null), isTrue);
      expect(DcExemptItem.fromJson({...(data('exempt_list')['items'] as List).first as Map, 'max_debt': 40000})!.maxDebt, 40000);
    });

    test('جسم «لا يُوقَف»: سطرٌ، مجموعة، صفحة المشترك', () {
      expect(const DcExemptTarget.sub('a1').toJson(), {'sub': 'a1'});
      expect(const DcExemptTarget.many(['a2', 'a3']).toJson(), {'subs': ['a2', 'a3']});
      expect(const DcExemptTarget.subscriber(idx: '9', username: 'ali').toJson(), {'idx': '9', 'username': 'ali'});
      // مشتركون بالبحث دفعةً واحدة (٩ ديسمبر)
      expect(const DcExemptTarget.targets([(idx: '9', username: 'ali'), (idx: null, username: 'sara')]).toJson(), {
        'targets': [
          {'idx': '9', 'username': 'ali'},
          {'idx': null, 'username': 'sara'},
        ],
      });
    });

    test('بحثٌ محلّيّ في قائمةٍ كاملة (حسابٌ لا يُرقَّم): اليوزر أو الاسم بلا حالة أحرف، وأوّل العشرين', () {
      final rows = [
        (idx: '1', username: 'Ali.One', name: 'علي كريم'),
        (idx: '2', username: 'sara', name: 'سارة علي'),
        (idx: null, username: 'zed', name: ''),
      ];
      expect(dcMatchSubscribers(rows, 'ali').map((r) => r.username).toList(), ['Ali.One']);
      expect(dcMatchSubscribers(rows, 'علي').map((r) => r.username).toList(), ['Ali.One', 'sara']);
      expect(dcMatchSubscribers(rows, ' ZED ').single.idx, isNull);
      expect(dcMatchSubscribers(rows, 'nope'), isEmpty);
      final many = [for (var i = 0; i < 45; i++) (idx: '$i', username: 'u$i', name: '')];
      expect(dcMatchSubscribers(many, 'u').length, 20);
      expect(dcMatchSubscribers(many, 'u', limit: 5).last.username, 'u4');
    });

    test('بحثٌ داخل قائمة «لا يُوقَف»: بالاسم واليوزر والسبب بلا حالة أحرف، والفارغ = الكلّ', () {
      final items = [for (final x in data('exempt_list')['items'] as List) DcExemptItem.fromJson(x)].whereType<DcExemptItem>().toList();
      expect(dcFilterExempt(items, '').length, items.length);
      expect(dcFilterExempt(items, '  ').length, items.length);
      expect(dcFilterExempt(items, 'زينب').map((x) => x.sub).toList(), ['a4']);
      expect(dcFilterExempt(items, 'مسافر').map((x) => x.sub).toList(), ['a4']);
      expect(dcFilterExempt(items, 'OLD_EX').map((x) => x.sub).toList(), ['old_exempt']);
      expect(dcFilterExempt(items, 'لا أحد'), isEmpty);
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

    testWidgets('سطر الإعدادات و«اليوم بلا إطفاء»، والشارات، وبطاقة «لا يُوقَف» ورجوع أحدهم', (t) async {
      await open(t);
      expect(find.textContaining('لا يُوقَف من دينه أقلّ من IQD 10,000 · بلا إطفاء: الخميس · 2026/12/25'), findsOneWidget);
      expect(k('dc-quiet-now'), findsOneWidget);
      await tap(t, k('dc-filter-all'));
      expect(textOf(t, k('dc-exempt-tag-a4')), 'لا يُوقَف حتى 2026/12/13');
      expect(textOf(t, k('dc-exempt-tag-a5')), 'لا يُوقَف حتى 2026/12/12');
      expect(k('dc-small-a2'), findsOneWidget);
      expect(k('dc-status-a2'), findsNothing, reason: '«دون الحدّ الأدنى» بدل «ضمن المهلة» (مهلته انتهت)');
      expect(k('dc-status-a4'), findsOneWidget);
      expect(find.descendant(of: k('dc-exempt-a4'), matching: find.text('أعِده ضمن الإيقاف')), findsOneWidget);
      expect(find.descendant(of: k('dc-exempt-a2'), matching: find.text('لا يُوقَف…')), findsOneWidget);
      // بطاقة «لا يُوقَف»: مطويّةٌ بعددها، ثمّ سطورها
      expect(server.exemptGets, greaterThan(0));
      expect(textOf(t, k('dc-exempt-count')), '4');
      expect(k('dc-exempt-item-a4'), findsNothing);
      await tap(t, k('dc-exempt-toggle'));
      expect(k('dc-exempt-filter'), findsNothing, reason: 'قائمةٌ قصيرة (≤ ٦) ⇒ بلا خانة بحث');
      final a4 = textOf(t, k('dc-exempt-item-a4'));
      for (final x in ['زينب كاظم', 'لا يُوقَف حتى 2026/12/13', 'IQD 35,000', 'السبب: مسافر — يسدّد بعد رجوعه', 'بواسطة owner · منذ 2026/12/09']) {
        expect(a4, contains(x));
      }
      expect(textOf(t, k('dc-exempt-item-old_exempt')), contains('لا يُوقَف أبداً'));
      expect(textOf(t, k('dc-exempt-item-old_exempt')), isNot(contains('IQD')), reason: 'بلا دين ⇒ بلا مبلغ');
      await tap(t, k('dc-exempt-remove-a6'));
      expect(server.acts.last.$1, 'exempt');
      expect(server.acts.last.$2, {'sub': 'a6', 'on': false});
      expect(find.text('رجع ضمن الإيقاف'), findsOneWidget);
      await end(t);
    });

    testWidgets('«لا يُوقَف…»: الورقة ⇒ «شهر» وسبب ⇒ {sub, on, days, reason} ونصّ «حتى…»؛ و«حتى تاريخ» ⇒ until', (t) async {
      await open(t);
      await tap(t, k('dc-exempt-a1'));
      expect(k('dc-exempt-sheet'), findsOneWidget);
      expect(find.text('علي حسين'), findsWidgets);
      for (final c in ['never', '7', '30', '90', 'date']) {
        expect(k('dc-exempt-choice-$c'), findsOneWidget, reason: c);
      }
      expect(find.text('لا يُوقَف بسبب الدين حتى تعيده يدويّاً.'), findsOneWidget, reason: '«أبداً» افتراضاً');
      await tap(t, k('dc-exempt-choice-30'));
      expect(find.textContaining('وتصله رسالة التحذير قبل نهايتها بيوم'), findsOneWidget);
      await t.enterText(k('dc-exempt-reason'), 'يسدّد آخر الشهر');
      await save(t);
      expect(server.acts.last.$2, {'sub': 'a1', 'on': true, 'reason': 'يسدّد آخر الشهر', 'days': 30});
      expect(find.textContaining('لا يُوقَف حتى '), findsWidgets);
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

    testWidgets('التحديد: مربّعاتٌ بلا أزرار السطور ⇒ «لا يُوقَف للمحدَّدين» ⇒ {subs} ثمّ يخرج التحديد', (t) async {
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
      expect(find.text('لا يُوقَف للمحدَّدين (2)'), findsOneWidget);
      await tap(t, k('dc-select-exempt'));
      expect(find.text('2 مشترك'), findsWidgets);
      await save(t);
      expect(server.acts.last.$2, {'subs': ['a2', 'a3'], 'on': true});
      expect(k('dc-pick-a2'), findsNothing, reason: 'بعد الحفظ يخرج التحديد');
      await tap(t, k('dc-select'));
      await tap(t, k('dc-select-all'));
      expect(find.text('لا يُوقَف للمحدَّدين (7)'), findsOneWidget);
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

    testWidgets('(البندان ٥ و٦) «ضمن سقفه» و«يُوقَف فوق…» بالقائمة، وسطر الإعدادات، و«الملتزمون» بالمعاينة والحفظ', (t) async {
      server
        ..listKey = 'list_ceiling'
        ..previewCountsKey = 'list_ceiling';
      await open(t, height: 3200);
      expect(find.textContaining('الملتزمون بالدفع: آخر 3 أشهر'), findsOneWidget);
      await tap(t, k('dc-filter-all'));
      expect(textOf(t, k('dc-ceiling-c1')), 'ضمن سقفه (IQD 50,000)');
      expect(textOf(t, k('dc-ceiling-c3')), 'ضمن سقفه (IQD 30,000)', reason: 'يساوي سقفه ⇒ لا يُوقَف');
      expect(k('dc-status-c1'), findsNothing, reason: '«ضمن سقفه» بدل «ضمن المهلة» (مهلته انتهت)');
      expect(k('dc-small-c1'), findsNothing);
      expect(k('dc-ceiling-over-c1'), findsNothing);
      expect(textOf(t, k('dc-ceiling-over-c2')), 'يُوقَف فوق IQD 20,000');
      expect(textOf(t, k('dc-status-c2')), isNotEmpty, reason: 'تجاوز سقفه ⇒ حاله كغيره');
      expect(k('dc-ceiling-g2'), findsNothing);
      expect(k('dc-ceiling-over-g2'), findsNothing);
      await tap(t, k('dc-settings-open'));
      await t.ensureVisible(k('dc-good-payers'));
      expect([for (final m in [0, 3, 6]) t.widget<DcDayChip>(k('dc-good-payers-$m')).selected], [false, true, false]);
      expect(textOf(t, k('dc-preview-skip')), 'ملتزم 1 · ضمن سقفه 2');
      await tap(t, k('dc-good-payers-6'));
      await t.pump(const Duration(milliseconds: 500));
      await settle(t);
      expect(server.previews.last['good_payers'], 6, reason: 'المعاينة بالمدّة الجديدة');
      await tap(t, find.descendant(of: k('dc-save'), matching: find.text('حفظ')));
      expect(server.saves.last['good_payers'], 6);
      await end(t);
    });

    testWidgets('«أضف مشتركاً بالبحث»: حرفان ⇒ بحث الشركة ⇒ نقرة ⇒ ورقة «لا يُوقَف» له ⇒ «يُوقَف فوق مبلغ» ⇒ {idx, username, on, max_debt}', (t) async {
      await open(t, height: 3200);
      await tap(t, k('dc-exempt-toggle'));
      await tap(t, k('dc-exempt-add'));
      expect(k('dc-add-sheet'), findsOneWidget);
      expect(k('dc-add-hint'), findsOneWidget);
      await t.enterText(k('dc-add-search'), 'a');
      await t.pump(const Duration(milliseconds: 600));
      await settle(t);
      expect(server.searches, isEmpty, reason: 'حرفٌ واحد ⇒ لا بحث');
      expect(k('dc-add-hint'), findsOneWidget);
      await t.enterText(k('dc-add-search'), 'al');
      await t.pump(const Duration(milliseconds: 100));
      await t.enterText(k('dc-add-search'), 'ali');
      await t.pump(const Duration(milliseconds: 600));
      await settle(t);
      expect(server.searches.map((q) => q['q']).toList(), ['ali'], reason: 'كتابةٌ متتابعة ⇒ بحثٌ واحد بآخرها');
      expect(server.searches.single, {'page': 1, 'size': 20, 'tab': 'all', 'q': 'ali'});
      expect(textOf(t, k('dc-add-hit-ali.new')), 'علي جديد ali.new', reason: 'العربي ومن ثمّ اليوزر');
      expect(textOf(t, k('dc-add-hit-ali.two')), 'ali.two', reason: 'بلا اسمٍ ⇒ اليوزر وحده');
      expect(k('dc-add-hit-zainab'), findsNothing);
      expect(t.widget<SheetFooterBar>(k('dc-add-next')).enabled, isFalse, reason: 'بلا تحديد ⇒ «التالي» مقفل');
      expect(find.descendant(of: k('dc-add-next'), matching: find.text('حدّد مشتركاً واحداً على الأقلّ')), findsOneWidget);
      await tap(t, k('dc-add-hit-ali.new'));
      expect(k('dc-add-sheet'), findsOneWidget, reason: 'النقرة تحدّد ولا تغلق');
      expect(k('dc-add-chip-ali.new'), findsOneWidget);
      expect(find.descendant(of: k('dc-add-next'), matching: find.text('التالي: المدّة والسبب (1)')), findsOneWidget);
      await tap(t, find.descendant(of: k('dc-add-next'), matching: find.text('التالي: المدّة والسبب (1)')));
      expect(k('dc-add-sheet'), findsNothing);
      expect(k('dc-exempt-sheet'), findsOneWidget);
      expect(find.descendant(of: k('dc-exempt-sheet'), matching: find.text('علي جديد')), findsOneWidget);
      expect(k('dc-exempt-ceiling'), findsNothing, reason: '«لا يُوقَف» افتراضاً');
      await tap(t, k('dc-exempt-kind-ceiling'));
      expect(t.widget<SheetFooterBar>(k('dc-exempt-save')).enabled, isFalse, reason: 'بلا مبلغ ⇒ الحفظ مقفل');
      expect(find.text('لا يُوقَف ما دام مستحقّه لا يتجاوز المبلغ — وحين يتجاوزه يُعامل كغيره.'), findsOneWidget);
      await t.enterText(k('dc-exempt-ceiling'), '٤٠٠٠٠');
      await settle(t);
      expect(t.widget<TextField>(k('dc-exempt-ceiling')).controller!.text, '40000', reason: 'العربيّة تُحوَّل');
      await save(t);
      expect(server.acts.last.$1, 'exempt');
      expect(server.acts.last.$2, {'idx': '71', 'username': 'ali.new', 'on': true, 'max_debt': 40000});
      expect(find.text('يُوقَف فوق IQD 40,000'), findsOneWidget);
      // بلا نتيجة، ثمّ تعذّر البحث بنصّ الخادم
      await tap(t, k('dc-exempt-add'));
      await t.enterText(k('dc-add-search'), 'zz');
      await t.pump(const Duration(milliseconds: 600));
      await settle(t);
      expect(k('dc-add-none'), findsOneWidget);
      server.failSearch = true;
      await t.enterText(k('dc-add-search'), 'zzz');
      await t.pump(const Duration(milliseconds: 600));
      await settle(t);
      expect(textOf(t, k('dc-add-error')), 'تعذّر جلب المشتركين — أعد المحاولة');
      await end(t);
    });

    testWidgets('عدّة مشتركين بالبحث دفعةً واحدة: شرائحُ تبقى، والمستثنى الآن موسوم، و«التالي» ⇒ ورقةٌ لـ«2 مشترك» ⇒ {targets} بطلبٍ واحد', (t) async {
      // ali.two مستثنىً الآن ⇒ يوسَم بالنتائج
      final ex = jsonDecode(jsonEncode(adv['exempt_list'])) as Map<String, dynamic>;
      ((ex['data'] as Map)['items'] as List).add({'sub': 'ali.two', 'username': 'ali.two', 'idx': '72', 'reason': null, 'until': null, 'by': 'owner', 'at': '2026-12-09T09:00:00.000Z', 'debt': 0, 'max_debt': null});
      server = DcFakeServer({...main, ...adv, 'exempt_list': ex})..listKey = 'list_exempt';
      ApiClient.dio.httpClientAdapter = server;
      await open(t, height: 3200);
      await tap(t, k('dc-exempt-toggle'));
      await tap(t, k('dc-exempt-add'));
      await t.enterText(k('dc-add-search'), 'ali');
      await t.pump(const Duration(milliseconds: 600));
      await settle(t);
      expect([k('dc-add-already-ali.new').evaluate().length, k('dc-add-already-ali.two').evaluate().length], [0, 1], reason: 'المستثنى الآن موسوم');
      await tap(t, k('dc-add-hit-ali.new'));
      await tap(t, k('dc-add-hit-ali.two'));
      expect([k('dc-add-chip-ali.new'), k('dc-add-chip-ali.two')].map((f) => f.evaluate().length).toList(), [1, 1]);
      // الشريحة تُزال بزرّها، والنقر على النتيجة يعيدها (فتصير آخر المحدَّدين)
      await tap(t, find.descendant(of: k('dc-add-chip-ali.new'), matching: find.byTooltip('احذف')));
      expect(k('dc-add-chip-ali.new'), findsNothing);
      expect(find.descendant(of: k('dc-add-next'), matching: find.text('التالي: المدّة والسبب (1)')), findsOneWidget);
      await tap(t, k('dc-add-hit-ali.new'));
      // بحثٌ آخر لا يُسقط المحدَّدين
      await t.enterText(k('dc-add-search'), 'zain');
      await t.pump(const Duration(milliseconds: 600));
      await settle(t);
      expect(k('dc-add-hit-zainab'), findsOneWidget);
      expect([k('dc-add-chip-ali.new'), k('dc-add-chip-ali.two')].map((f) => f.evaluate().length).toList(), [1, 1], reason: 'الشرائح باقية');
      await tap(t, find.descendant(of: k('dc-add-next'), matching: find.text('التالي: المدّة والسبب (2)')));
      expect(k('dc-add-sheet'), findsNothing);
      expect(find.descendant(of: k('dc-exempt-sheet'), matching: find.text('2 مشترك')), findsOneWidget);
      await tap(t, k('dc-exempt-choice-30'));
      server.skipTargets = 1;
      final n0 = server.acts.length;
      await save(t);
      expect(server.acts.length, n0 + 1, reason: 'طلبٌ واحد للمجموعة');
      expect(server.acts.last.$1, 'exempt');
      expect(server.acts.last.$2, {
        'targets': [
          {'idx': '72', 'username': 'ali.two'},
          {'idx': '71', 'username': 'ali.new'},
        ],
        'on': true,
        'days': 30,
      });
      expect(find.textContaining('— 1 لم يُحفظ (مشتركٌ غير معروف)'), findsOneWidget, reason: 'من لم يُحفظ لا يُسكت عنه');
      await end(t);
    });

    testWidgets('بطاقة «لا يُوقَف»: بحثٌ داخلها حين تطول، وصفوفٌ بأعمدةٍ على الشاشة العريضة لا صفٌّ ممدود', (t) async {
      final ex = jsonDecode(jsonEncode(adv['exempt_list'])) as Map<String, dynamic>;
      for (var i = 1; i <= 4; i++) {
        ((ex['data'] as Map)['items'] as List).add({
          'sub': 'm$i', 'username': 'm$i', 'idx': null, if (i == 3) 'name': 'منى سالم', 'reason': i == 2 ? 'مسافر' : null, 'until': null, 'by': 'owner',
          'at': '2026-12-09T09:00:00.000Z', 'debt': 0, 'max_debt': null,
        });
      }
      server = DcFakeServer({...main, ...adv, 'exempt_list': ex})..listKey = 'list_exempt';
      ApiClient.dio.httpClientAdapter = server;
      await open(t, width: 1200, height: 3200);
      await tap(t, k('dc-exempt-toggle'));
      expect(textOf(t, k('dc-exempt-count')), '8');
      expect(k('dc-exempt-filter'), findsOneWidget, reason: 'أكثر من ٦ ⇒ خانة البحث');
      // أعمدة: أوّل صفّين على السطر نفسه، وكلٌّ أقلّ من نصف عرض الشبكة
      final grid = t.getSize(k('dc-exempt-grid'));
      final a = t.getRect(k('dc-exempt-item-a4'));
      final b = t.getRect(k('dc-exempt-item-a5'));
      expect(a.top, b.top, reason: 'على السطر نفسه');
      expect(a.width, lessThanOrEqualTo(grid.width / 2));
      // البحث بالسبب وبالاسم، ولا نتائج
      await t.enterText(k('dc-exempt-filter'), 'مسافر');
      await settle(t);
      expect([for (final x in ['a4', 'm2', 'a5', 'm3']) k('dc-exempt-item-$x').evaluate().length], [1, 1, 0, 0]);
      await t.enterText(k('dc-exempt-filter'), 'منى');
      await settle(t);
      expect([for (final x in ['m3', 'a4']) k('dc-exempt-item-$x').evaluate().length], [1, 0]);
      await t.enterText(k('dc-exempt-filter'), 'zzzz');
      await settle(t);
      expect(k('dc-exempt-nomatch'), findsOneWidget);
      await end(t);
      // الهاتف: عمودٌ واحد، و«أعِده» زرٌّ صغير بتلميحه الكامل
      await open(t, width: 390, height: 3200);
      await tap(t, k('dc-exempt-toggle'));
      expect(t.getRect(k('dc-exempt-item-a5')).top, greaterThan(t.getRect(k('dc-exempt-item-a4')).top), reason: 'عمودٌ واحد');
      expect(find.descendant(of: k('dc-exempt-item-a4'), matching: find.text('أعِده')), findsOneWidget);
      expect(find.descendant(of: k('dc-exempt-item-a4'), matching: find.byTooltip('أعِده ضمن الإيقاف')), findsOneWidget);
      await end(t);
    });

    testWidgets('«نطاق العرض» (الخادم يرفض الصفحة 409 PAGED_SCOPE): البحث في القائمة الكاملة لا رسالة الرفض، وتُجلب مرّةً لا مع كلّ حرف', (t) async {
      // بلاغ المالك (٩ ديسمبر، بصورة): «نطاق العرض مفعّلٌ لهذا الحساب — تُعرض القائمة الكاملة» مكان النتائج
      FlutterSecureStorage.setMockInitialValues({'auth.token': 'tok'});
      SubscribersApi.clearAllCaches();
      addTearDown(SubscribersApi.clearAllCaches);
      server.pagedScope = true;
      await open(t, height: 3200);
      await tap(t, k('dc-exempt-toggle'));
      await tap(t, k('dc-exempt-add'));
      await t.enterText(k('dc-add-search'), 'ali');
      await t.pump(const Duration(milliseconds: 600));
      await settle(t);
      await settle(t);
      expect(k('dc-add-error'), findsNothing, reason: 'لا رسالة الرفض');
      expect(find.textContaining('نطاق العرض مفعّل'), findsNothing);
      expect([for (final u in ['ali.new', 'ali.two', 'zainab']) k('dc-add-hit-$u').evaluate().length], [1, 1, 0]);
      expect(textOf(t, k('dc-add-hit-ali.new')), 'علي جديد ali.new');
      // بالاسم العربيّ من القائمة نفسها — بلا جلبٍ ثانٍ
      await t.enterText(k('dc-add-search'), 'زينب');
      await t.pump(const Duration(milliseconds: 600));
      await settle(t);
      expect([for (final u in ['ali.new', 'zainab']) k('dc-add-hit-$u').evaluate().length], [0, 1]);
      expect(server.fullLists, 1, reason: 'القائمة الكاملة مرّةً واحدة (ذاكرتها)');
      // والمختار منها يُحفظ برقمه ويوزره
      await tap(t, k('dc-add-hit-zainab'));
      await tap(t, find.descendant(of: k('dc-add-next'), matching: find.text('التالي: المدّة والسبب (1)')));
      await save(t);
      expect(server.acts.last.$2, {'idx': '73', 'username': 'zainab', 'on': true});
      await end(t);
    });

    testWidgets('«نطاق العرض» والقائمة الكاملة تتعذّر: السبب يُقال (لا «لا نتائج» كأنّ المشترك غير موجود)', (t) async {
      FlutterSecureStorage.setMockInitialValues({'auth.token': 'tok'});
      SubscribersApi.clearAllCaches();
      addTearDown(SubscribersApi.clearAllCaches);
      server
        ..pagedScope = true
        ..failFullList = true;
      await open(t, height: 3200);
      await tap(t, k('dc-exempt-toggle'));
      await tap(t, k('dc-exempt-add'));
      await t.enterText(k('dc-add-search'), 'ali');
      await t.pump(const Duration(milliseconds: 600));
      await settle(t);
      await settle(t);
      expect(k('dc-add-none'), findsNothing);
      expect(k('dc-add-error'), findsOneWidget);
      expect(textOf(t, k('dc-add-error')), isNotEmpty);
      await end(t);
    });

    testWidgets('شركةٌ تردّ قائمتها كاملةً بلا ترقيم: البحث يُصفّى هنا (لا تُعرض القائمة كلّها)', (t) async {
      server.unpaged = true;
      await open(t, height: 3200);
      await tap(t, k('dc-exempt-toggle'));
      await tap(t, k('dc-exempt-add'));
      await t.enterText(k('dc-add-search'), 'ALI.T');
      await t.pump(const Duration(milliseconds: 600));
      await settle(t);
      expect([for (final u in ['ali.new', 'ali.two', 'zainab']) k('dc-add-hit-$u').evaluate().length], [0, 1, 0], reason: 'بلا حالة أحرف');
      await end(t);
    });

    testWidgets('لا أحد مستثنىً: البطاقة تبقى لمن يملك «إيقاف الحساب» بـ«أضف مشتركاً بالبحث»، وتغيب بلا صلاحيّة', (t) async {
      final empty = {'success': true, 'data': {'items': [], 'total': 0, 'max_days': 365, 'reason_max': 200}};
      server = DcFakeServer({...main, ...adv, 'exempt_list': empty})..listKey = 'list_exempt';
      ApiClient.dio.httpClientAdapter = server;
      await open(t);
      expect(textOf(t, k('dc-exempt-count')), '0');
      expect(k('dc-exempt-add'), findsNothing, reason: 'مطويّة');
      await tap(t, k('dc-exempt-toggle'));
      expect(k('dc-exempt-empty'), findsOneWidget);
      expect(k('dc-exempt-add'), findsOneWidget);
      await end(t);
      server.me = {'success': true, 'data': {'feature_enabled': true, 'can_manage': true, 'can_toggle': false}};
      DebtCutoffState.reset();
      await open(t);
      expect(k('dc-exempt-card'), findsNothing);
      await end(t);
      // مستثنون وبلا صلاحيّة ⇒ البطاقة بسطورها بلا «أضف»
      server = DcFakeServer({...main, ...adv})
        ..listKey = 'list_exempt'
        ..me = {'success': true, 'data': {'feature_enabled': true, 'can_manage': true, 'can_toggle': false}};
      ApiClient.dio.httpClientAdapter = server;
      DebtCutoffState.reset();
      await open(t);
      await tap(t, k('dc-exempt-toggle'));
      expect(k('dc-exempt-item-a4'), findsOneWidget);
      expect(k('dc-exempt-add'), findsNothing, reason: 'بلا «إيقاف الحساب» ⇒ لا إضافة');
      await end(t);
    });

    testWidgets('بطاقة «لا يُوقَف»: من له سقفٌ شارته «يُوقَف فوق …»، والباقون «لا يُوقَف…»', (t) async {
      final ex = jsonDecode(jsonEncode(adv['exempt_list'])) as Map<String, dynamic>;
      (((ex['data'] as Map)['items'] as List)[2] as Map)['max_debt'] = 40000; // a6
      server = DcFakeServer({...main, ...adv, 'exempt_list': ex})..listKey = 'list_exempt';
      ApiClient.dio.httpClientAdapter = server;
      await open(t);
      await tap(t, k('dc-exempt-toggle'));
      expect(textOf(t, k('dc-exempt-badge-a6')), 'يُوقَف فوق IQD 40,000');
      expect(textOf(t, k('dc-exempt-badge-a4')), 'لا يُوقَف حتى 2026/12/13');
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
        await tap(t, k('dc-exempt-kind-ceiling'));
        await t.enterText(k('dc-exempt-ceiling'), '150000000');
        await settle(t);
        expect(t.takeException(), isNull);
        Navigator.of(t.element(k('dc-exempt-sheet'))).pop();
        await settle(t);
        await tap(t, k('dc-exempt-add'));
        await t.enterText(k('dc-add-search'), 'ali');
        await t.pump(const Duration(milliseconds: 600));
        await settle(t);
        expect(k('dc-add-hit-ali.new'), findsOneWidget);
        // محدَّدان بشريحتين و«التالي» بعدده — بلا فيض
        await tap(t, k('dc-add-hit-ali.new'));
        await tap(t, k('dc-add-hit-ali.two'));
        expect(k('dc-add-chip-ali.two'), findsOneWidget);
        expect(t.takeException(), isNull);
        Navigator.of(t.element(k('dc-add-sheet'))).pop();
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

  group('ورقة «لا يُوقَف» وحدها', () {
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

    testWidgets('مستثنىً: حاله وسببه، و«أعِده ضمن الإيقاف» ⇒ on:false بلا مدّة', (t) async {
      final calls = <(bool, String?, int?, String?)>[];
      await pump(
        t,
        DcExemptSheet(
          target: const DcExemptTarget.subscriber(idx: '9', username: 'ali'),
          title: 'علي حسين',
          current: (untilMs: DateTime.utc(2026, 12, 20, 21).millisecondsSinceEpoch, reason: 'مسافر', maxDebt: null),
          send: (target, on, {reason, days, until, maxDebt}) async {
            calls.add((on, reason, days, until));
            expect(target.toJson(), {'idx': '9', 'username': 'ali'});
            expect(maxDebt, isNull);
            return const DcResult(data: (exempt: false, untilMs: null, maxDebt: null, skipped: 0));
          },
        ),
      );
      expect(find.text('مستثنىً حتى 2026/12/20'), findsOneWidget);
      expect(find.text('السبب: مسافر'), findsOneWidget);
      expect(find.text('غيّر المدّة'), findsOneWidget);
      await t.tap(find.text('أعِده ضمن الإيقاف'));
      await t.pump();
      expect(calls, [(false, null, null, null)]);
    });

    testWidgets('(البند ٥) «يُوقَف فوق مبلغ»: المحفوظ يُعرض ومختارٌ بمبلغه، والحفظ ⇒ maxDebt؛ و«لا يُوقَف» ⇒ بلا سقف', (t) async {
      final calls = <(bool, int?, int?)>[];
      await pump(
        t,
        DcExemptSheet(
          target: const DcExemptTarget.sub('c1'),
          title: 'c1',
          current: (untilMs: null, reason: 'زبونٌ قديم', maxDebt: 50000),
          send: (target, on, {reason, days, until, maxDebt}) async {
            calls.add((on, days, maxDebt));
            return DcResult(data: (exempt: on, untilMs: null, maxDebt: maxDebt, skipped: 0));
          },
        ),
      );
      expect(find.text('سقفه IQD 50,000'), findsOneWidget);
      expect(t.widget<DcDayChip>(find.byKey(const ValueKey('dc-exempt-kind-ceiling'))).selected, isTrue);
      expect(t.widget<TextField>(find.byKey(const ValueKey('dc-exempt-ceiling'))).controller!.text, '50000');
      await t.enterText(find.byKey(const ValueKey('dc-exempt-ceiling')), '75000');
      await t.pump();
      await t.tap(find.descendant(of: find.byKey(const ValueKey('dc-exempt-save')), matching: find.text('حفظ')));
      await t.pump();
      expect(calls.last, (true, null, 75000));
      // «لا يُوقَف» ⇒ يُحفظ بلا سقف ولو بقي المبلغ مكتوباً (شجرةٌ جديدة: الحفظ أغلق صفحة الورقة الأولى)
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      await pump(
        t,
        DcExemptSheet(
          key: const ValueKey('second'),
          target: const DcExemptTarget.sub('c1'),
          title: 'c1',
          current: (untilMs: null, reason: null, maxDebt: 50000),
          send: (target, on, {reason, days, until, maxDebt}) async {
            calls.add((on, days, maxDebt));
            return DcResult(data: (exempt: on, untilMs: null, maxDebt: maxDebt, skipped: 0));
          },
        ),
      );
      await t.tap(find.byKey(const ValueKey('dc-exempt-kind-full')));
      await t.pump();
      expect(find.byKey(const ValueKey('dc-exempt-ceiling')), findsNothing);
      await t.tap(find.descendant(of: find.byKey(const ValueKey('dc-exempt-save')), matching: find.text('حفظ')));
      await t.pump();
      expect(calls.last, (true, null, null));
    });

    test('نصّ ما حُفظ', () {
      expect(dcExemptSavedText((exempt: true, untilMs: null, maxDebt: 40000, skipped: 0)), 'يُوقَف فوق IQD 40,000');
      expect(dcExemptSavedText((exempt: true, untilMs: DateTime.utc(2026, 12, 20, 21).millisecondsSinceEpoch, maxDebt: 40000, skipped: 0)),
          'يُوقَف فوق IQD 40,000 حتى 2026/12/20');
      expect(dcExemptSavedText((exempt: true, untilMs: DateTime.utc(2026, 12, 20, 21).millisecondsSinceEpoch, maxDebt: null, skipped: 0)), 'لا يُوقَف حتى 2026/12/20');
      expect(dcExemptSavedText((exempt: true, untilMs: null, maxDebt: 0, skipped: 0)), 'أصبح «لا يُوقَف أبداً»');
      expect(dcExemptSavedText((exempt: false, untilMs: null, maxDebt: null, skipped: 0)), 'رجع ضمن الإيقاف');
      // مجموعةٌ بالبحث: من لم يُعرف مفتاحه يُقال عدده
      expect(dcExemptSavedText((exempt: true, untilMs: null, maxDebt: null, skipped: 2)), 'أصبح «لا يُوقَف أبداً» — 2 لم يُحفظ (مشتركٌ غير معروف)');
    });

    testWidgets('«أضف مشتركين بالبحث» وحدها: النقرة تحدّد و«التالي» يعيد المحدَّدين، والإغلاق ⇒ null', (t) async {
      final asked = <String>[];
      List<DcSubHit>? got;
      var closed = false;
      t.view.physicalSize = const Size(420, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () async {
                  got = await showDcAddExemptSheet(ctx, search: (q) async {
                    asked.add(q);
                    return const DcResult(data: [(idx: '5', username: 'ali5', name: 'علي')]);
                  });
                  closed = true;
                },
                child: const Text('افتح'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('افتح'));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('dc-add-search')), '  ali  ');
      await t.pump(const Duration(milliseconds: 450));
      await t.pumpAndSettle();
      expect(asked, ['ali'], reason: 'بلا فراغات');
      await t.tap(find.byKey(const ValueKey('dc-add-hit-ali5')));
      await t.pumpAndSettle();
      expect(closed, isFalse, reason: 'النقرة تحدّد ولا تغلق');
      // نقرةٌ ثانية تزيله، وثالثة تعيده
      await t.tap(find.byKey(const ValueKey('dc-add-hit-ali5')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('dc-add-chip-ali5')), findsNothing);
      await t.tap(find.byKey(const ValueKey('dc-add-hit-ali5')));
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byKey(const ValueKey('dc-add-next')), matching: find.text('التالي: المدّة والسبب (1)')));
      await t.pumpAndSettle();
      expect([closed, got?.length, got?.single.idx, got?.single.username, got?.single.name], [true, 1, '5', 'ali5', 'علي']);
      closed = false;
      await t.tap(find.text('افتح'));
      await t.pumpAndSettle();
      Navigator.of(t.element(find.byKey(const ValueKey('dc-add-sheet')))).pop();
      await t.pumpAndSettle();
      expect([closed, got], [true, isNull]);
    });

    testWidgets('«أضف مشتركين بالبحث»: حدّ الدفعة — الممتلئة تقفل غير المحدَّدين وتقول الحدّ، وإزالة واحدٍ تفتح', (t) async {
      t.view.physicalSize = const Size(420, 5200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final many = [for (var i = 1; i <= dcAddMax + 1; i++) (idx: '$i', username: 'u$i', name: '')];
      List<DcSubHit>? got;
      await t.pumpWidget(MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () async => got = await showDcAddExemptSheet(ctx, search: (q) async => DcResult(data: many)),
                child: const Text('افتح'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('افتح'));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('dc-add-search')), 'uu');
      await t.pump(const Duration(milliseconds: 450));
      await t.pumpAndSettle();
      Finder hit(int i) => find.byKey(ValueKey('dc-add-hit-u$i'));
      for (var i = 1; i <= dcAddMax; i++) {
        await t.ensureVisible(hit(i));
        await t.tap(hit(i));
        await t.pump();
      }
      expect(find.byKey(const ValueKey('dc-add-full')), findsOneWidget);
      expect(find.text('$dcAddMax مشتركاً بالدفعة الواحدة على الأكثر'), findsOneWidget);
      // الحادي والخمسون لا يُضاف
      await t.ensureVisible(hit(dcAddMax + 1));
      await t.tap(hit(dcAddMax + 1), warnIfMissed: false);
      await t.pump();
      expect(find.byKey(const ValueKey('dc-add-chip-u${dcAddMax + 1}')), findsNothing);
      // إزالة محدَّدٍ تفتح الباب
      await t.ensureVisible(hit(1));
      await t.tap(hit(1));
      await t.pump();
      expect(find.byKey(const ValueKey('dc-add-full')), findsNothing);
      await t.ensureVisible(hit(dcAddMax + 1));
      await t.tap(hit(dcAddMax + 1));
      await t.pump();
      expect(find.byKey(const ValueKey('dc-add-chip-u${dcAddMax + 1}')), findsOneWidget);
      final next = find.descendant(of: find.byKey(const ValueKey('dc-add-next')), matching: find.text('التالي: المدّة والسبب ($dcAddMax)'));
      await t.ensureVisible(next);
      await t.tap(next);
      await t.pumpAndSettle();
      expect(got?.length, dcAddMax);
      expect([got!.first.username, got!.last.username], ['u2', 'u${dcAddMax + 1}'], reason: 'بترتيب التحديد');
    });

    testWidgets('«أضف مشتركاً بالبحث»: ردٌّ قديمٌ يصل بعد الأحدث لا يغلبه', (t) async {
      final pending = <String, Completer<DcResult<List<DcSubHit>>>>{};
      t.view.physicalSize = const Size(420, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: DcAddExemptSheet(search: (q) => (pending[q] = Completer<DcResult<List<DcSubHit>>>()).future)),
        ),
      ));
      await t.enterText(find.byKey(const ValueKey('dc-add-search')), 'al');
      await t.pump(const Duration(milliseconds: 450));
      await t.enterText(find.byKey(const ValueKey('dc-add-search')), 'ali');
      await t.pump(const Duration(milliseconds: 450));
      expect(pending.keys, ['al', 'ali']);
      pending['ali']!.complete(const DcResult(data: [(idx: '1', username: 'ali.new', name: '')]));
      await t.pump();
      pending['al']!.complete(const DcResult(data: [(idx: '2', username: 'al.old', name: '')]));
      await t.pump();
      expect(find.byKey(const ValueKey('dc-add-hit-ali.new')), findsOneWidget);
      expect(find.byKey(const ValueKey('dc-add-hit-al.old')), findsNothing, reason: 'الأقدم لا يغلب الأحدث');
    });

    testWidgets('خطأ الخادم يبقى داخل الورقة بنصّه', (t) async {
      await pump(
        t,
        DcExemptSheet(
          target: const DcExemptTarget.sub('a1'),
          title: 'a1',
          send: (target, on, {reason, days, until, maxDebt}) async => const DcResult(message: 'تاريخ نهاية الاستثناء مضى — اختر تاريخاً قادماً'),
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

    testWidgets('مستثنىً حتى…: الزرّ بحاله ⇒ الورقة بحاله ⇒ «أعِده» ⇒ /exempt {idx, username, on:false}', (t) async {
      dc(feature: true);
      await openDetail(t);
      expect(server.calls('GET', '/api/v2/debt-cutoff/exempt/sub').single.queryParameters, {'idx': '9', 'username': 'ali9'});
      await openMoreToEnd(t);
      await t.scrollUntilVisible(dcAction(), 200, scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
      expect(find.descendant(of: dcAction(), matching: find.text('لا يُوقَف')), findsOneWidget);
      expect(find.descendant(of: dcAction(), matching: find.text('حتى 2026/12/12')), findsOneWidget);
      await t.tap(dcAction());
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.text('مستثنىً حتى 2026/12/12'), findsOneWidget);
      await t.tap(find.text('أعِده ضمن الإيقاف'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(server.bodies('POST', '/api/v2/debt-cutoff/exempt'), [
        {'idx': '9', 'username': 'ali9', 'on': false},
      ]);
      await close(t);
    });

    testWidgets('(البند ٥) بسقف: «سقفه IQD 50,000» تحت الزرّ وبالورقة، و«يُوقَف فوق مبلغ» مختارٌ بمبلغه', (t) async {
      dc(feature: true, one: {...data('exempt_sub'), 'until': null, 'reason': 'زبونٌ قديم', 'max_debt': 50000});
      await openDetail(t);
      await openMoreToEnd(t);
      await t.scrollUntilVisible(dcAction(), 200, scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first);
      expect(find.descendant(of: dcAction(), matching: find.text('سقفه IQD 50,000')), findsOneWidget);
      await t.tap(dcAction());
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.text('سقفه IQD 50,000'), findsWidgets);
      expect(t.widget<TextField>(find.byKey(const ValueKey('dc-exempt-ceiling'))).controller!.text, '50000');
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
