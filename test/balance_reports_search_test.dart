import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/balance_reports_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/reports/balance_period_screen.dart';
import 'package:rad_mysvcs/screens/reports/balance_reports_screen.dart';
import 'package:rad_mysvcs/services/balance_sub_names.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'employee_ledger/ledger_fixture.dart' show LedgerDiskLoader;

/// «تقارير الأرصدة» — البحث (٢٨ نوفمبر — وكيلٌ عبر المالك: «داخل الفترة البحث يشتغل فقط عل يوزر وليس اسم المشترك الصريح»، و«ميزة
/// البحث داخل كل الفترات مجتمعة… يكلي هذا اليوزر تابع ليا فترة وفلوسه ارباح ام رصيد»).
/// `balance_reports/server_contract_search.json` **ولّده كود الخادم الحيّ نفسه** (server/balanceReports.js a6b3f65 بمساراته، على حركات
/// gen_contract.js ومعها دينٌ خارجيّ ورصيدٌ مقدَّم، بدليل أسماءٍ وهميّ) — المولّد `~/kits/balance_reports/gen_search_contract.js`. هنا: النموذج
/// يقرأ كلّ مفتاح (مفتاحٌ جديد بلا قرارٍ يُفشل الاختبار)، ثمّ الشاشة: الخانة الرئيسيّة، النتائج تحت فتراتها بحال مالها («المحصَّل» / «صار
/// ربح» / دين)، «خارج حساب الشحن»، تنبيه البحث بالاسم بحالاته، الصفحات، وبحث الفترة بنصّه الجديد — بأضيق هاتف وخطٍّ ×1.2 بلا فيض.
void main() {
  final c = jsonDecode(File('test/balance_reports/server_contract_search.json').readAsStringSync()) as Map<String, dynamic>;
  Map<String, dynamic> dataOf(Object? reply) => (reply as Map)['data'] as Map<String, dynamic>;
  Map<String, dynamic> search(String u) => dataOf((c['search'] as Map)[u]);

  group('النموذج يقرأ ردّ البحث الحقيقيّ', () {
    test('مفاتيح الردّ والحركة: كلّها بقرارٍ هنا', () {
      final replies = <Map<String, dynamic>>[
        for (final u in (c['search'] as Map).keys) search(u as String),
        dataOf(c['search_name']),
        dataOf(c['search_user_all']),
        dataOf(c['search_page2']),
        for (final s in (c['search_name_states'] as Map).values) dataOf(s),
      ];
      for (final d in replies) {
        final keys = d.keys.toSet()..remove('name_search');
        expect(keys, {'feature_enabled', 'q', 'periods', 'groups', 'subscribers', 'subscribers_total', 'movements'}, reason: 'مفتاحٌ جديد من الخادم بلا قرار');
        for (final x in d['subscribers'] as List) {
          expect((x as Map).keys.toSet(), {'sub', 'username', 'collected', 'profit', 'debt_open', 'tw_pending', 'outside', 'old_open'}, reason: 'مجموع المشترك');
        }
        expect((d['movements'] as Map).keys.toSet(), {'items', 'total', 'offset'});
        for (final g in d['groups'] as List) {
          expect((g as Map).keys.toSet(), {'period_id', 'count'});
        }
        // مفاتيح الحركة: ما يقرؤه قارئ الفترة نفسه (BalanceMove.fromJson) + period_id، وللتسديد outside
        const actKeys = {
          'key', 'kind', 'at_ms', 'sub', 'username', 'package', 'price', 'pay', 'cash', 'debt', 'remaining', 'debt_state', 'turned', 'paid_in',
          'paid_late', 'written_off', 'untracked', 'excess', 'last_paid_at_ms', 'after_close', 'by', 'via', 'via_name', 'tw_pending', 'tw_at_ms', 'paid_tw_pending',
        };
        const payKeys = {'key', 'kind', 'at_ms', 'sub', 'username', 'amount', 'after_close', 'advance', 'by', 'via', 'via_name', 'tw_pending', 'tw_at_ms', 'outside'};
        for (final x in (d['movements'] as Map)['items'] as List) {
          final m = x as Map;
          final ks = m.keys.toSet()..remove('period_id');
          expect(m.containsKey('period_id'), isTrue);
          if (m['kind'] == 'activate') expect(ks.difference(actKeys), isEmpty, reason: 'تفعيل: ${ks.difference(actKeys)}');
          if (m['kind'] == 'payment') expect(ks.difference(payKeys), isEmpty, reason: 'تسديد: ${ks.difference(payKeys)}');
        }
      }
    });

    test('user3: فترةٌ مغلقة (تفعيلٌ آجل تسدّد بعد الإغلاق وتسديده ونقديّ) ثمّ «خارج حساب الشحن» (خارجيّ ومقدَّم)', () {
      final p = BalanceSearchPage.fromJson(search('user3'))!;
      expect(p.q, 'user3');
      expect(p.nameSearch, isNull);
      expect([for (final g in p.groups) (g.periodId, g.count)], [(p.periods.single.id, 3), (null, 2)]);
      expect(p.periods.single.state, BalanceState.closed);
      expect(p.total, 5);
      expect(p.items.map((h) => h.periodId).toList(), [p.periods.single.id, p.periods.single.id, p.periods.single.id, null, null]);
      final late = p.items[0].move as BalancePayMove;
      expect([late.afterClose, late.outside], [true, null]);
      final act = p.items[1].move as BalanceActMove;
      expect([act.debtState, act.turnedProfit], [BalanceDebtState.paid, true]);
      final cash = p.items[2].move as BalanceActMove;
      expect([cash.pay, cash.debtState, cash.afterClose], [BalancePay.cash, BalanceDebtState.none, false]);
      final ext = p.items[3].move as BalancePayMove;
      final adv = p.items[4].move as BalancePayMove;
      expect([ext.outside, ext.amount, adv.outside, adv.amount, adv.advance], [BalanceOutside.ext, 7000, BalanceOutside.advance, 5000, true]);
      expect(balanceSearchSummary(p.groups), '3 حركة في فترة واحدة · 2 خارج حساب الشحن');
      // مجموع كلّ مشترك (٢٨ نوفمبر): user3 تسدّد دينه بعد الإغلاق ⇒ ربح 45,000؛ user30 نقده 20,000 وخارج الحساب 12,000 (خارجيّ + مقدَّم)
      final wire = (search('user3')['subscribers'] as List).cast<Map>();
      expect([p.subscribersTotal, p.subscribers.length], [2, 2]);
      for (var i = 0; i < wire.length; i++) {
        final m = p.subscribers[i];
        expect([m.sub, m.username, m.collected, m.profit, m.debtOpen, m.twPending, m.outside, m.oldOpen],
            [wire[i]['sub'], wire[i]['username'], for (final k in ['collected', 'profit', 'debt_open', 'tw_pending', 'outside', 'old_open']) (wire[i][k] as num).toDouble()]);
      }
      expect([p.subscribers[0].username, p.subscribers[0].profit, p.subscribers[1].username, p.subscribers[1].collected, p.subscribers[1].outside], ['user3', 45000, 'user30', 20000, 12000]);
      expect(p.countOf(null), 2);
      expect(p.periodOf(null), isNull);
    });

    test('الدينان القديم واليدويّ خارج حساب الشحن، والاسم العربيّ «علي» في فترتين، وحالات name_search الأربع', () {
      final u1 = BalanceSearchPage.fromJson(search('user1'))!;
      expect(u1.items.where((h) => h.periodId == null).map((h) => (h.move as BalancePayMove).outside).toList(), [BalanceOutside.old]);
      final u6 = BalanceSearchPage.fromJson(search('user6'))!;
      expect([u6.items.single.periodId, (u6.items.single.move as BalancePayMove).outside], [null, BalanceOutside.manual]);
      final name = BalanceSearchPage.fromJson(dataOf(c['search_name']))!;
      expect(name.groups.length, 2);
      expect(balanceSearchSummary(name.groups), '4 حركة في فترتين');
      expect(name.items.map((h) => (h.move as dynamic).username as String).toSet(), {'user4', 'user12'});
      final states = c['search_name_states'] as Map;
      expect([for (final k in ['short', 'off', 'unavailable', 'too_many']) BalanceSearchPage.fromJson(dataOf(states[k]))!.nameSearch],
          [BalanceNameSearch.short, BalanceNameSearch.off, BalanceNameSearch.unavailable, BalanceNameSearch.tooMany]);
      expect(BalanceSearchPage.fromJson(dataOf(c['search_employee_no_subscribers']))!.nameSearch, BalanceNameSearch.off, reason: 'الموظّف بلا «عرض المشتركين»');
      final none = BalanceSearchPage.fromJson(dataOf(c['search_none']))!;
      expect([none.items, none.groups, none.periods, none.total], [isEmpty, isEmpty, isEmpty, 0]);
      expect(BalancePeriodPage.fromJson(dataOf(c['detail_name_unavailable']))!.nameSearch, BalanceNameSearch.unavailable);
      expect(BalancePeriodPage.fromJson(dataOf(c['detail_name_p1']))!.nameSearch, isNull, reason: 'تمّ بالاسم');
      expect(BalanceSearchPage.fromJson({'q': 'x'}), isNull, reason: 'ردٌّ بغير شكله لا يُقرأ «لا نتائج»');
    });
  });

  group('الشاشة', () {
    late _SearchServer server;
    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
      PermissionsService.debugReset();
      PermissionsService.debugSet(isEmployee: false);
      BalanceReportsState.reset();
      server = _SearchServer(c);
      ApiClient.dio.httpClientAdapter = server;
      Subscriber sub(String u, String first, String last) => Subscriber.fromJson({'username': u, 'firstname': first, 'lastname': last});
      BalanceSubNames.probe = () async => 0;
      BalanceSubNames.loadAll = () async => [
            sub('user3', 'كرار', 'عباس'),
            sub('user4', 'علي', 'حسن'),
            sub('user12', 'علي', 'جاسم'),
            sub('user30', 'عبد الرحمن عبد الكريم عبد الأمير', 'الحسيني الموسوي البغدادي'),
          ];
    });
    tearDown(() {
      PermissionsService.debugReset();
      BalanceSubNames.debugReset();
    });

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
    Future<void> type(WidgetTester t, String text) async {
      await t.enterText(find.descendant(of: k('bal-gsearch'), matching: find.byType(TextField)), text);
      await t.pump(const Duration(milliseconds: 400)); // تأخير الخانة ٣٥٠ms
      await settle(t);
    }

    Future<void> end(WidgetTester t) async {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 4));
    }

    String statusOf(WidgetTester t, String key) {
      final f = find.descendant(of: k('bal-move-$key'), matching: k('bal-move-status'));
      return (t.widget<BalanceMoveStatus>(f)).text;
    }

    testWidgets('الخانة الرئيسيّة ⇒ نتائج user3 تحت فترتها بحال مالها، ثمّ «خارج حساب الشحن»، و✕ يرجع الفترات', (t) async {
      t.view.physicalSize = const Size(420, 3600);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const BalanceReportsScreen()));
      await settle(t);
      expect(find.descendant(of: k('bal-gsearch'), matching: find.text('ابحث بكلّ الفترات — اسم المشترك أو يوزره')), findsOneWidget);
      expect(k('bal-hero'), findsOneWidget);
      await type(t, 'user3');
      expect(server.searches.map((s) => (s.q, s.offset)).toList(), [('user3', 0)]);
      expect(k('bal-hero'), findsNothing, reason: 'النتائج مكان الفترات');
      expect(t.widget<Text>(k('bal-gsearch-summary')).data, '3 حركة في فترة واحدة · 2 خارج حساب الشحن');
      final d = search('user3');
      final items = ((d['movements'] as Map)['items'] as List).cast<Map>();
      final pid = (d['groups'] as List).first['period_id'] as int;
      expect(k('bal-gsearch-open-$pid'), findsOneWidget);
      expect(find.descendant(of: k('bal-gsearch-open-$pid'), matching: find.text('مغلقة')), findsOneWidget);
      expect(find.descendant(of: k('bal-gsearch-open-$pid'), matching: find.text('3 حركة')), findsOneWidget);
      expect(k('bal-gsearch-outside'), findsOneWidget);
      String keyOf(bool Function(Map m) f) => items.firstWhere(f)['key'] as String;
      expect(statusOf(t, keyOf((m) => m['kind'] == 'payment' && m['after_close'] == true)), 'بعد الإغلاق — صار ربح');
      expect(statusOf(t, keyOf((m) => m['kind'] == 'activate' && m['turned'] == 'profit')), startsWith('كان دين وتسدّد بعد الإغلاق — صار ربح'));
      expect(statusOf(t, keyOf((m) => m['kind'] == 'activate' && m['debt_state'] == 'none')), 'نقده أُضيف إلى «المحصَّل»');
      expect(statusOf(t, keyOf((m) => m['outside'] == 'ext')), 'دين عُدّل من خارج النظام — خارج حساب الشحن');
      expect(statusOf(t, keyOf((m) => m['outside'] == 'advance')), 'دفعة مقدَّمة لم تُستعمل بعد — خارج حساب الشحن');
      // مجموع كلّ مشترك فوق النتائج: الأرقام الثلاثة كما ردّها الخادم، و«خارج حساب الشحن» حين يوجد
      expect(t.widget<Text>(k('bal-gsearch-subs-title')).data, 'مجموع كلّ مشترك بكلّ الفترات');
      for (final sb in (d['subscribers'] as List).cast<Map>()) {
        final card = k('bal-gsearch-sub-${sb['sub']}');
        expect(find.descendant(of: find.descendant(of: card, matching: k('bal-sub-collected')), matching: find.text(balanceIqd(sb['collected'] as num))), findsOneWidget);
        expect(find.descendant(of: find.descendant(of: card, matching: k('bal-sub-profit')), matching: find.text(balanceIqd(sb['profit'] as num))), findsOneWidget);
        expect(find.descendant(of: find.descendant(of: card, matching: k('bal-sub-debt')), matching: find.text(balanceIqd(sb['debt_open'] as num))), findsOneWidget);
        expect(find.descendant(of: card, matching: find.text('خارج حساب الشحن: ${balanceIqd(sb['outside'] as num)}')).evaluate().length, (sb['outside'] as num) > 0 ? 1 : 0);
      }
      expect(find.descendant(of: k('bal-gsearch-sub-3'), matching: k('bal-sub-name')), findsOneWidget, reason: 'الاسم العربيّ ثمّ اليوزر');
      // الاسم العربيّ عنواناً، والتاريخ فوق الوقت (لا رأس يوم)
      final actKey = keyOf((m) => m['kind'] == 'activate' && m['turned'] == 'profit');
      expect(find.descendant(of: k('bal-move-$actKey'), matching: find.text('كرار عباس')), findsOneWidget);
      expect(find.descendant(of: k('bal-move-$actKey'), matching: k('bal-move-day')), findsOneWidget);
      expect(t.takeException(), isNull);
      // «فتح الفترة» من رأسها ⇒ تفاصيلها، وبحثها بنصّه الجديد
      await t.tap(k('bal-gsearch-open-$pid'));
      await settle(t);
      expect(find.descendant(of: k('bal-search'), matching: find.text('ابحث باسم المشترك أو يوزره')), findsOneWidget);
      t.state<NavigatorState>(find.byType(Navigator).first).pop();
      await settle(t);
      // ✕ يرجع الفترات
      await t.tap(k('bal-gsearch-clear'));
      await settle(t);
      expect([k('bal-gsearch-results').evaluate().isEmpty, k('bal-hero').evaluate().isNotEmpty], [true, true]);
      expect(find.descendant(of: k('bal-gsearch'), matching: find.byType(TextField)).evaluate().isNotEmpty, isTrue);
      expect(t.widget<TextField>(find.descendant(of: k('bal-gsearch'), matching: find.byType(TextField))).controller!.text, '');
      await end(t);
    });

    testWidgets('الاسم العربيّ «علي» ⇒ مشتركان في فترتين بأسمائهما؛ وحالات name_search فوق النتائج و«أعد البحث» للتعذّر', (t) async {
      t.view.physicalSize = const Size(420, 3600);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const BalanceReportsScreen()));
      await settle(t);
      await type(t, 'علي');
      expect(t.widget<Text>(k('bal-gsearch-summary')).data, '4 حركة في فترتين');
      expect(find.text('علي حسن'), findsWidgets);
      expect(find.text('علي جاسم'), findsWidgets);
      expect(k('bal-name-notice'), findsNothing);
      const want = {
        'unavailable': 'تعذّر البحث بأسماء المشتركين الآن — النتائج باليوزر وحده. أعد البحث بعد قليل',
        'too_many': 'الاسم يطابق مشتركين كثيرين — اكتبه أطول (الاسم الأوّل والأخير). النتائج الآن باليوزر وحده',
        'short': 'اكتب حرفين أو أكثر للبحث باسم المشترك — النتائج الآن باليوزر وحده',
        'off': 'البحث باسم المشترك غير متاح هنا — ابحث بيوزره',
      };
      for (final e in want.entries) {
        server.nameMode = e.key;
        await type(t, 'x-${e.key}');
        expect(find.descendant(of: k('bal-name-notice'), matching: find.text(e.value)), findsOneWidget, reason: e.key);
        expect(k('bal-name-retry').evaluate().isNotEmpty, e.key == 'unavailable');
        if (e.key == 'unavailable') {
          final before = server.searches.length;
          await t.tap(k('bal-name-retry'));
          await settle(t);
          expect(server.searches.length, greaterThan(before), reason: '«أعد البحث» يسأل من جديد');
        }
      }
      expect(t.takeException(), isNull);
      await end(t);
    });

    testWidgets('لا مطابقة ⇒ سطرٌ يقولها؛ والكثير عشرةٌ ثمّ «عرض المزيد» بصفحات الخادم', (t) async {
      t.view.physicalSize = const Size(420, 5200);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const BalanceReportsScreen()));
      await settle(t);
      await type(t, 'nobody');
      expect(t.widget<Text>(k('bal-gsearch-empty')).data, 'لا حركة بهذا الاسم أو اليوزر في أيّ فترة');
      await type(t, 'user');
      final total = ((c['search_user_all'] as Map)['data']['movements'] as Map)['total'] as int;
      expect(find.byKey(const ValueKey('bal-move-status')).evaluate().length, lessThanOrEqualTo(10));
      expect(find.descendant(of: k('bal-gsearch-more'), matching: find.text('عرض المزيد (10 من $total)')), findsOneWidget);
      final subsTotal = ((c['search_user_all'] as Map)['data'] as Map)['subscribers_total'] as int;
      expect(find.byKey(const ValueKey('bal-sub-collected')).evaluate().length, 5, reason: 'خمسة مشتركين');
      expect(t.widget<Text>(k('bal-gsearch-subs-more')).data, 'و${subsTotal - 5} مشتركاً آخر — اكتب الاسم أدقّ لمجموعٍ واحد');
      await t.ensureVisible(k('bal-gsearch-more'));
      await t.tap(k('bal-gsearch-more'));
      await settle(t);
      expect(server.searches.where((s) => s.q == 'user').map((s) => s.offset).toList(), [0, 20]);
      expect(t.takeException(), isNull);
      await end(t);
    });

    testWidgets('بحث الفترة: الخادم لم يتمّ بالاسم ⇒ التنبيه فوق حركاتها', (t) async {
      t.view.physicalSize = const Size(420, 3000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      server.detailUnavailable = true;
      await t.pumpWidget(app(const BalanceReportsScreen()));
      await settle(t);
      await t.tap(k('bal-detail-${(dataOf(c['overview'])['periods'] as List).first['id']}'));
      await settle(t);
      await t.enterText(find.descendant(of: k('bal-search'), matching: find.byType(TextField)), 'user4');
      await t.pump(const Duration(milliseconds: 400));
      await settle(t);
      expect(find.descendant(of: k('bal-name-notice'), matching: find.text(BalanceNameSearch.unavailable.text)), findsOneWidget);
      expect(t.takeException(), isNull);
      await end(t);
    });

    testWidgets('بأضيق هاتف وخطٍّ ×1.2: النتائج ورؤوسها والتنبيه بلا فيض', (t) async {
      for (final width in [320.0, 390.0]) {
        t.view.physicalSize = Size(width, 5200);
        t.view.devicePixelRatio = 1.0;
        addTearDown(t.view.reset);
        server.nameMode = null;
        await t.pumpWidget(app(const BalanceReportsScreen(), textScale: 1.2));
        await settle(t);
        await type(t, 'user3');
        expect(t.takeException(), isNull, reason: 'النتائج @$width');
        server.nameMode = 'too_many';
        await type(t, 'x-many');
        expect(t.takeException(), isNull, reason: 'التنبيه @$width');
        // «أعد البحث» **تحت** نصّ التنبيه لا بجانبه — النصّ يأخذ عرض التنبيه كلّه (حارس flex_text_guard: بجانبه كان يأكل ~٧٠ نقطة)
        server.nameMode = 'unavailable';
        await type(t, 'x-unavailable');
        expect(t.takeException(), isNull, reason: 'التنبيه مع «أعد البحث» @$width');
        final text = t.getRect(k('bal-name-notice-text')), box = t.getRect(k('bal-name-notice'));
        expect(t.getRect(k('bal-name-retry')).top, greaterThanOrEqualTo(text.bottom - 0.5), reason: '«أعد البحث» تحت النصّ @$width');
        expect(text.width, greaterThan(box.width - 60), reason: 'النصّ بعرض التنبيه @$width');
        await end(t);
      }
    });
  });
}

/// خادمٌ وهميّ بردود **عقد البحث الحقيقيّ** كما هي: «من أنا»، اللوحة، /search بالنصّ (مقسَّماً بـoffset/limit)، وتفاصيل فترةٍ فارغة —
/// أو ردّ «تعذّر بالاسم» لبحث الفترة.
class _SearchServer implements HttpClientAdapter {
  _SearchServer(this.c);
  final Map<String, dynamic> c;
  String? nameMode;
  bool detailUnavailable = false;
  final searches = <({String q, int offset})>[];

  Map<String, dynamic> _reply(String q) {
    final states = c['search_name_states'] as Map;
    if (nameMode != null && states[nameMode] != null) return states[nameMode] as Map<String, dynamic>;
    final s = c['search'] as Map;
    if (s[q] != null) return s[q] as Map<String, dynamic>;
    if (q == 'علي') return c['search_name'] as Map<String, dynamic>;
    if (q == 'user') return c['search_user_all'] as Map<String, dynamic>;
    final none = Map<String, dynamic>.from((c['search_none'] as Map)['data'] as Map)..['q'] = q;
    return {'success': true, 'data': none};
  }

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    Object? body;
    final qp = o.queryParameters;
    final period = RegExp(r'^/api/v2/balance-reports/periods/(\d+)$').firstMatch(o.path);
    if (o.path == '/api/v2/admin-widgets') {
      body = {'success': true, 'points': 0, 'balance': 120000};
    } else if (o.path == '/api/v2/balance-reports/me') {
      body = {'success': true, 'data': {'feature_enabled': true, 'can_manage': true, 'is_employee': false, 'can_view': true}};
    } else if (o.path == '/api/v2/balance-reports' && o.method == 'GET') {
      body = c['overview'];
    } else if (o.path == '/api/v2/balance-reports/search' && o.method == 'GET') {
      final q = '${qp['q'] ?? ''}';
      final off = int.tryParse('${qp['offset'] ?? 0}') ?? 0;
      final lim = int.tryParse('${qp['limit'] ?? 20}') ?? 20;
      searches.add((q: q, offset: off));
      final d = Map<String, dynamic>.from((_reply(q))['data'] as Map);
      final all = ((d['movements'] as Map)['items'] as List);
      d['movements'] = {'items': all.skip(off).take(lim).toList(), 'total': all.length, 'offset': off};
      body = {'success': true, 'data': d};
    } else if (period != null && o.method == 'GET') {
      if (detailUnavailable && '${qp['q'] ?? ''}'.isNotEmpty) {
        body = c['detail_name_unavailable'];
      } else {
        final per = ((c['overview'] as Map)['data']['periods'] as List).cast<Map>().firstWhere((p) => '${p['id']}' == period.group(1));
        body = {
          'success': true,
          'data': {
            'feature_enabled': true, 'period': per, 'filter': qp['filter'] ?? 'all', 'q': qp['q'] ?? '',
            'counts': {'all': 0, 'cash': 0, 'credit': 0, 'partial': 0, 'open': 0, 'paid': 0, 'payments': 0},
            'movements': {'items': [], 'total': 0, 'offset': 0},
          },
        };
      }
    }
    final status = body == null ? 404 : 200;
    body ??= {'success': false, 'message': 'غير موجود'};
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}
