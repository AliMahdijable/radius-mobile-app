import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/settlements_api.dart';
import 'package:rad_mysvcs/screens/settlements/settlements_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'employee_ledger/ledger_fixture.dart' show LedgerDiskLoader;

/// «البحث بكلّ التسويات» (٢٨ نوفمبر — المالك على «سجلّ التسويات»: «ماكو بحث هنا» ⇒ «ابلش»).
/// `settlements/server_contract_settle_search.json` **ولّده كود الخادم نفسه** (server/settlementSearch.js بنطاقاته، على عالمٍ بشكل
/// listMovements/list الحقيقيّ، وأسماء سطور الصفحة بـsettlementNames كمسار الخادم) — المولّد `~/kits/settle_search/gen_contract.js`.
/// هنا: النموذج يقرأ كلّ مفتاح (مفتاحٌ جديد بلا قرارٍ يُفشل الاختبار) وأرقامه كما ردّها، ثمّ الشاشة: الخانة فوق «سجلّ التسويات» (مطويّاً)،
/// النتائج تحت تسوياتها و«الحساب الحاليّ» و«عرض المزيد»، الأسماء، حالات البحث بالاسم، فتح التسوية من رأسها مبحوثةً، والبحث داخل
/// الفترة بالخادم — بأضيق هاتف وخطٍّ ×1.2 بلا فيضٍ ولا نصّ إرشادٍ مقصوص.
void main() {
  final c = jsonDecode(File('test/settlements/server_contract_settle_search.json').readAsStringSync()) as Map<String, dynamic>;
  Map<String, dynamic> reply(String k) => (c['search'] as Map)[k] as Map<String, dynamic>;
  Map<String, dynamic> dataOf(Map<String, dynamic> r) => r['data'] as Map<String, dynamic>;

  group('النموذج يقرأ ردّ البحث الحقيقيّ', () {
    test('مفاتيح الردّ والمجموعة والحركة: كلّها بقرارٍ هنا', () {
      final replies = <Map<String, dynamic>>[
        for (final r in (c['search'] as Map).values)
          if ((r as Map)['data'] != null) r as Map<String, dynamic>,
        for (final r in (c['name_states'] as Map).values) r as Map<String, dynamic>,
      ];
      expect(replies.length, greaterThan(15));
      const moveKeys = {
        'source', 'id', 'kind', 'direction', 'amount', 'created_at', 'subscriber', 'subscriber_name', 'package_name', 'description',
        'expense_date', 'backdated', 'employee_id', 'employee_username', 'employee_name', 'payment_activity_id', 'manager', 'settlement_id',
      };
      for (final r in replies) {
        final d = dataOf(r);
        final keys = d.keys.toSet()..remove('name_search');
        expect(keys, {'q', 'scope', 'groups', 'movements'}, reason: 'مفتاحٌ جديد من الخادم بلا قرار');
        expect((d['movements'] as Map).keys.toSet(), {'items', 'total', 'offset', 'has_more'});
        for (final g in d['groups'] as List) {
          final gk = (g as Map).keys.toSet()..remove('truncated');
          expect(gk, {'settlement_id', 'kind', 'number', 'status', 'period_start_at', 'cut_at', 'count'});
        }
        for (final m in (d['movements'] as Map)['items'] as List) {
          final extra = (m as Map).keys.toSet().difference(moveKeys);
          expect(extra, isEmpty, reason: 'مفتاح حركةٍ جديد بلا قرار: $extra');
          expect(m.containsKey('settlement_id'), isTrue);
        }
      }
    });

    test('الأرقام كما ردّها الخادم: المجموعات بترتيبه، والحركات بتسوياتها، والصفحات، والأسماء، والنطاقات', () {
      final p = SettleSearchPage.fromJson(dataOf(reply('all_ali')))!;
      expect([p.q, p.total, p.hits.length, p.hasMore, p.offset], ['ali', 44, 30, true, 0]);
      expect(p.groups.map((g) => [g.settlementId, g.kind, g.number, g.count]).toList(), [
        [null, 'current', null, 41],
        [12, 'settlement', 6, 1],
        [11, 'settlement', 5, 1],
        [10, 'settlement', 4, 1],
      ]);
      expect(p.groups.first.periodStartAt, isNotNull, reason: 'الحساب الحاليّ يبدأ من حدّ آخر سجلّ');
      expect(p.hits.every((h) => h.settlementId == null), isTrue, reason: 'الصفحة الأولى كلّها من الحساب الحاليّ');
      expect(p.hits.first.move.subscriberName, 'علي كاظم');
      expect(settleSearchSummary(p), '44 حركة في الحساب الحاليّ و3 تسويات');
      final p2 = SettleSearchPage.fromJson(dataOf(reply('all_ali_page2')))!;
      expect([p2.offset, p2.hits.length, p2.hasMore], [30, 14, false]);
      expect(p2.hits.map((h) => h.settlementId).toSet(), {null, 12, 11, 10});
      expect(SettleSearchPage.fromJson(dataOf(reply('all_hamza')))!.total, 4, reason: 'احمد ⇒ أحمد (منفّذٌ ومشترك)');
      expect(settleSearchSummary(SettleSearchPage.fromJson(dataOf(reply('all_hamza')))!), '4 حركات في الحساب الحاليّ و3 تسويات');
      final none = SettleSearchPage.fromJson(dataOf(reply('all_none')))!;
      expect([none.total, none.hits, none.groups], [0, isEmpty, isEmpty]);
      final cur = SettleSearchPage.fromJson(dataOf(reply('current_ali')))!;
      expect([cur.groups.single.settlementId, cur.total], [null, 41]);
      final voided = SettleSearchPage.fromJson(dataOf(reply('voided_ali')))!;
      expect([voided.groups.single.settlementId, voided.groups.single.status, voided.hits.single.settlementId], [8, 'voided', 8]);
      final opening = SettleSearchPage.fromJson(dataOf(reply('opening_ali')))!;
      expect([opening.groups.single.kind, opening.groups.single.count], ['opening', 0]);
      expect((reply('missing_scope')['body'] as Map)['code'], 'NOT_FOUND');
      expect((reply('bad_scope')['body'] as Map)['code'], 'BAD_SCOPE');
      for (final e in {'short': SettleNameSearch.short, 'off': SettleNameSearch.off, 'unavailable': SettleNameSearch.unavailable, 'too_many': SettleNameSearch.tooMany}.entries) {
        expect(SettleSearchPage.fromJson(dataOf((c['name_states'] as Map)[e.key] as Map<String, dynamic>))!.nameSearch, e.value, reason: e.key);
      }
      expect(SettleSearchPage.fromJson(dataOf(reply('all_ali')))!.nameSearch, isNull, reason: 'تمّ بالاسم ⇒ لا تنبيه');
      expect(SettleSearchPage.fromJson({'q': 'x'}), isNull, reason: 'ردٌّ بغير شكله لا يُقرأ «لا نتيجة»');
    });
  });

  group('الشاشة', () {
    late _SettleServer server;
    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
      PermissionsService.debugReset();
      PermissionsService.debugSet(isEmployee: false);
      server = _SettleServer(c);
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
    Future<void> type(WidgetTester t, String key, String text) async {
      await t.ensureVisible(k(key));
      await t.enterText(k(key), text);
      await t.pump(const Duration(milliseconds: 400)); // تأخير الخانة ٣٥٠ms
      await settle(t);
    }

    Future<void> end(WidgetTester t) async {
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 4));
    }

    String textOf(WidgetTester t, String key) => t.widget<Text>(k(key)).data ?? '';
    String hintOf(WidgetTester t, String key) => t.widget<TextField>(k(key)).decoration?.hintText ?? '';

    testWidgets('الخانة فوق «سجلّ التسويات» المطويّ ⇒ «ali»: الخلاصة والمجموعات بترتيب الخادم، الأسماء، «عرض المزيد»، و✕', (t) async {
      t.view.physicalSize = const Size(420, 9000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const SettlementsScreen()));
      await settle(t);
      expect(k('settle-gsearch'), findsOneWidget, reason: 'ظاهرةٌ والسجلّ مطويّ');
      await type(t, 'settle-gsearch', 'ali');
      expect(server.searches.last, (q: 'ali', scope: 'all', offset: 0));
      expect(textOf(t, 'settle-search-summary'), '44 حركة في الحساب الحاليّ و3 تسويات');
      expect(k('settle-search-group-current'), findsOneWidget);
      expect(k('settle-search-group-12'), findsNothing, reason: 'الصفحة الأولى من الحساب الحاليّ وحده');
      expect(find.text('علي كاظم'), findsWidgets);
      expect(find.text('عرض المزيد (30 من 44)'), findsOneWidget);
      await t.ensureVisible(k('settle-search-more'));
      await t.tap(k('settle-search-more'));
      await settle(t);
      expect(server.searches.last, (q: 'ali', scope: 'all', offset: 30));
      for (final g in ['current', '12', '11', '10']) {
        expect(k('settle-search-group-$g'), findsOneWidget, reason: g);
      }
      expect(k('settle-search-group-8'), findsNothing, reason: 'الملغاة لا تُكرَّر');
      expect(k('settle-search-open-12'), findsOneWidget);
      expect(k('settle-search-more'), findsNothing);
      final heads = t.widgetList<Text>(k('settle-search-head-title')).map((w) => w.data).toList();
      expect(heads, ['الحساب الحاليّ', 'تسوية #6', 'تسوية #5', 'تسوية #4']);
      final subs = t.widgetList<Text>(k('settle-search-head-sub')).map((w) => w.data ?? '').toList();
      expect(subs.first, startsWith('41 حركة · منذ '));
      expect(subs.skip(1).every((s) => s.startsWith('1 حركة · ')), isTrue, reason: 'العدد بسطر التاريخ لا بجانب العنوان');
      // ✕ ⇒ السجلّ كما كان (مطويّاً)
      await t.tap(k('settle-gsearch-clear'));
      await settle(t);
      expect(k('settle-search-results'), findsNothing);
      expect(t.takeException(), isNull);
      await end(t);
    });

    testWidgets('الاسم العربيّ والهمزة والبند والمدير الفرعيّ و«لا نتيجة»', (t) async {
      t.view.physicalSize = const Size(420, 9000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const SettlementsScreen()));
      await settle(t);
      await type(t, 'settle-gsearch', 'علي');
      expect(textOf(t, 'settle-search-summary'), '46 حركة في الحساب الحاليّ و3 تسويات');
      expect(find.text('حسين علي'), findsWidgets, reason: 'بالاسم من الدليل');
      await type(t, 'settle-gsearch', 'احمد');
      expect(textOf(t, 'settle-search-summary'), '4 حركات في الحساب الحاليّ و3 تسويات');
      expect(find.text('أحمد سالم'), findsWidgets);
      await type(t, 'settle-gsearch', 'tp-link');
      expect(textOf(t, 'settle-search-summary'), '1 حركة في الحساب الحاليّ');
      await type(t, 'settle-gsearch', 'حي الجامعه');
      expect(find.text('مدير حي الجامعة'), findsWidgets);
      await type(t, 'settle-gsearch', 'zzz');
      expect(textOf(t, 'settle-search-empty'), 'لا حركة تطابق «zzz» في أيّ تسوية');
      expect(t.takeException(), isNull);
      await end(t);
    });

    testWidgets('حالات البحث بالاسم فوق النتائج، و«أعد البحث» للتعذّر يسأل من جديد', (t) async {
      t.view.physicalSize = const Size(420, 6000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const SettlementsScreen()));
      await settle(t);
      var i = 0;
      for (final st in SettleNameSearch.values) {
        server.nameMode = st.wire;
        await type(t, 'settle-gsearch', 'q${i++}');
        expect(textOf(t, 'settle-name-notice-text'), st.text, reason: st.wire);
        expect(k('settle-name-retry').evaluate().isNotEmpty, st == SettleNameSearch.unavailable, reason: st.wire);
        if (st == SettleNameSearch.unavailable) {
          final before = server.searches.length;
          await t.tap(k('settle-name-retry'));
          await settle(t);
          expect(server.searches.length, greaterThan(before));
        }
      }
      expect(t.takeException(), isNull);
      await end(t);
    });

    testWidgets('رأس التسوية يفتح سندها وحركاتها مبحوثةٌ بالنصّ نفسه (بنطاقها) — و✕ ⇒ كلّ حركاته', (t) async {
      t.view.physicalSize = const Size(420, 9000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const SettlementsScreen()));
      await settle(t);
      await type(t, 'settle-gsearch', 'ali');
      await t.ensureVisible(k('settle-search-more'));
      await t.tap(k('settle-search-more'));
      await settle(t);
      await t.ensureVisible(k('settle-search-open-11'));
      await t.tap(k('settle-search-open-11'));
      await settle(t);
      expect(k('settle-dsearch'), findsOneWidget);
      expect(t.widget<TextField>(k('settle-dsearch')).controller!.text, 'ali');
      expect(server.searches.last, (q: 'ali', scope: '11', offset: 0));
      expect(server.movesAsked.contains('11'), isFalse, reason: 'النتائج من البحث، لا كلّ الحركات');
      expect(find.text('1 حركة تطابق «ali»'), findsOneWidget);
      await t.tap(k('settle-dsearch-clear'));
      await settle(t);
      expect(server.movesAsked.contains('11'), isTrue, reason: '✕ ⇒ حركات السند');
      expect(find.text('noor.h'), findsWidgets);
      expect(t.takeException(), isNull);
      await end(t);
    });

    testWidgets('«حركات الفترة»: البحث بالخادم على كلّ حركات الحساب الحاليّ، وبلا نتيجة، و✕ ⇒ الحركات', (t) async {
      t.view.physicalSize = const Size(420, 9000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const SettlementsScreen()));
      await settle(t);
      await type(t, 'settle-search', 'ali');
      expect(server.searches.last, (q: 'ali', scope: 'current', offset: 0));
      expect(textOf(t, 'settle-search-summary'), '41 حركة تطابق «ali»');
      expect(find.text('عرض المزيد (30 من 41)'), findsOneWidget);
      expect(find.byKey(const ValueKey('settle-search-head-title')), findsNothing, reason: 'نطاقٌ واحد بلا رأس');
      await type(t, 'settle-search', 'zzz');
      expect(textOf(t, 'settle-search-empty'), 'لا حركة تطابق «zzz»');
      await t.tap(k('settle-search-clear'));
      await settle(t);
      expect(k('settle-search-results'), findsNothing);
      expect(t.takeException(), isNull);
      await end(t);
    });

    testWidgets('تعذّر الخادم ⇒ سطره و«أعد المحاولة» (لا «لا نتيجة» كاذبة)', (t) async {
      t.view.physicalSize = const Size(420, 6000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      server.failSearch = true;
      await t.pumpWidget(app(const SettlementsScreen()));
      await settle(t);
      await type(t, 'settle-gsearch', 'ali');
      expect(k('settle-search-error'), findsOneWidget);
      expect(find.text('تعذّر البحث في التسويات'), findsOneWidget);
      expect(k('settle-search-empty'), findsNothing);
      server.failSearch = false;
      await t.tap(k('settle-search-retry'));
      await settle(t);
      expect(textOf(t, 'settle-search-summary'), '44 حركة في الحساب الحاليّ و3 تسويات');
      expect(t.takeException(), isNull);
      await end(t);
    });

    testWidgets('نصّ الإرشاد الكامل حيث يتّسع (يُقاس بخطّ الحقل الفعليّ — خطّ الاختبار أعرض، فشاشةٌ عريضة)', (t) async {
      t.view.physicalSize = const Size(1400, 4000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const SettlementsScreen()));
      await settle(t);
      expect(hintOf(t, 'settle-gsearch'), settleSearchHint);
      expect(hintOf(t, 'settle-search'), settleScopedHint);
      expect(t.takeException(), isNull);
      await end(t);
    });

    testWidgets('بأضيق هاتف وخطٍّ ×1.2: الإرشاد القصير حيث يضيق، والنتائج ورؤوسها والتنبيه بلا فيض', (t) async {
      for (final width in [320.0, 390.0]) {
        t.view.physicalSize = Size(width, 24000);
        t.view.devicePixelRatio = 1.0;
        addTearDown(t.view.reset);
        server.nameMode = null;
        await t.pumpWidget(app(const SettlementsScreen(), textScale: 1.2));
        await settle(t);
        if (width == 320) {
          expect(hintOf(t, 'settle-gsearch'), settleSearchHintShort, reason: 'الإرشاد القصير @320');
          expect(hintOf(t, 'settle-search'), settleScopedHintShort, reason: 'إرشاد الفترة القصير @320');
        }
        await type(t, 'settle-gsearch', 'ali');
        await t.ensureVisible(k('settle-search-more'));
        await t.tap(k('settle-search-more'));
        await settle(t);
        expect(k('settle-search-group-10'), findsOneWidget, reason: 'الصفحة الثانية @$width');
        expect(t.takeException(), isNull, reason: 'النتائج @$width');
        server.nameMode = 'unavailable';
        await type(t, 'settle-gsearch', 'x-unavailable');
        expect(t.takeException(), isNull, reason: 'التنبيه @$width');
        final text = t.getRect(k('settle-name-notice-text')), box = t.getRect(k('settle-name-notice'));
        expect(t.getRect(k('settle-name-retry')).top, greaterThanOrEqualTo(text.bottom - 0.5), reason: '«أعد البحث» تحت النصّ @$width');
        expect(text.width, greaterThan(box.width - 60), reason: 'النصّ بعرض التنبيه @$width');
        server.nameMode = null;
        await end(t);
      }
    });
  });
}

/// خادمٌ وهميّ بردود **عقد البحث الحقيقيّ** كما هي، والحساب والسجلّ والحركات من العالم نفسه.
class _SettleServer implements HttpClientAdapter {
  _SettleServer(this.c);
  final Map<String, dynamic> c;
  String? nameMode;
  bool failSearch = false;
  final searches = <({String q, String scope, int offset})>[];
  final movesAsked = <String>[];

  static const _zero = {'sum': 0, 'count': 0};

  Map<String, dynamic> get _rows0 => ((c['list'] as Map)['data']['items'] as List).first as Map<String, dynamic>;

  Map<String, dynamic> _record(Map<String, dynamic> r) => {
        ...r,
        'opening_balance': 0, 'cash_activations': {'sum': 70000, 'count': 2}, 'debt_payments': {'sum': 20000, 'count': 1}, 'sales_cash': _zero,
        'cash_in': 90000, 'expenses': {'sum': 15000, 'count': 1}, 'goods_purchases': _zero, 'employee_moves': _zero, 'transfer_withdrawals': _zero,
        'manager_moves': _zero, 'new_debts': _zero, 'expected_amount': 75000, 'received_amount': r['kind'] == 'opening' ? 0 : 75000, 'carried_amount': 0,
        'note': null, 'admin_username': 'admin@test', 'acting_employee_id': null, 'acting_employee_username': null,
        'voided_at': r['status'] == 'voided' ? r['cut_at'] : null, 'voided_by': r['status'] == 'voided' ? 'admin@test' : null,
        'void_reason': r['status'] == 'voided' ? 'خطأ بالمبلغ' : null, 'created_at': r['cut_at'], 'collectors': [],
      };

  Map<String, dynamic> get _current => {
        'started': true,
        'head': _record(_rows0),
        'period': {'start_at': _rows0['cut_at'], 'until_at': '2026-11-28T09:00:00.000Z'},
        'cut': {'head_id': _rows0['id'], 'activity_id': 999, 'expense_id': 99, 'sale_id': 0, 'sale_cash_id': 0},
        'totals': {
          'opening_balance': 0, 'cash_activations': {'sum': 70000, 'count': 2}, 'debt_payments': {'sum': 800000, 'count': 40},
          'sales_cash': {'sum': 45000, 'count': 1}, 'cash_in': 1015000, 'expenses': {'sum': 15000, 'count': 1}, 'goods_purchases': _zero,
          'employee_moves': _zero, 'transfer_withdrawals': _zero, 'manager_moves': {'sum': 100000, 'count': 1}, 'new_debts': _zero,
          'expected_amount': 1000000,
        },
        'collectors': [],
        'can_settle': true,
        'can_void': true,
      };

  Map<String, dynamic> _searchReply(String q, String scope, int offset) {
    if (nameMode != null) return (c['name_states'] as Map)[nameMode] as Map<String, dynamic>;
    final key = const {
      'ali|all|0': 'all_ali', 'ali|all|30': 'all_ali_page2', 'علي|all|0': 'all_arabic', 'احمد|all|0': 'all_hamza', 'tp-link|all|0': 'all_item',
      'حي الجامعه|all|0': 'all_manager', 'ali|current|0': 'current_ali', 'زهراء|12|0': 's12_zahra', 'ali|11|0': 's11_ali', 'ali|8|0': 'voided_ali',
      'ali|9|0': 'opening_ali',
    }['$q|$scope|$offset'];
    if (key != null) return (c['search'] as Map)[key] as Map<String, dynamic>;
    final none = jsonDecode(jsonEncode((c['search'] as Map)['all_none'])) as Map<String, dynamic>;
    final d = none['data'] as Map<String, dynamic>;
    d['q'] = q;
    d['scope'] = scope;
    if (scope != 'all') {
      final g = Map<String, dynamic>.from(((((c['search'] as Map)['s11_none'] as Map)['data'] as Map)['groups'] as List).first as Map);
      g['settlement_id'] = scope == 'current' ? null : int.tryParse(scope);
      d['groups'] = [g];
    }
    return none;
  }

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    Object? body;
    var status = 200;
    final qp = o.queryParameters;
    final one = RegExp(r'^/api/v2/settlements/(\d+)$').firstMatch(o.path);
    if (o.path == '/api/v2/settlements/current') {
      body = {'success': true, 'data': _current};
    } else if (o.path == '/api/v2/settlements/search') {
      final q = '${qp['q'] ?? ''}', scope = '${qp['settlement'] ?? 'all'}', off = int.tryParse('${qp['offset'] ?? 0}') ?? 0;
      searches.add((q: q, scope: scope, offset: off));
      if (failSearch) {
        status = 500;
        body = {'success': false, 'message': 'تعذّر البحث في التسويات'};
      } else {
        body = _searchReply(q, scope, off);
      }
    } else if (o.path == '/api/v2/settlements/movements') {
      final s = '${qp['settlement'] ?? 'current'}';
      movesAsked.add(s);
      final all = ((c['movements'] as Map)[s] as List?) ?? const [];
      body = {'success': true, 'data': {'items': all, 'has_more': false, 'limit': 500, 'offset': 0}};
    } else if (o.path == '/api/v2/settlements') {
      body = {'success': true, 'data': {...((c['list'] as Map)['data'] as Map), 'can_settle': true, 'can_void': true}};
    } else if (one != null) {
      final r = ((c['list'] as Map)['data']['items'] as List).cast<Map<String, dynamic>>().where((x) => '${x['id']}' == one.group(1));
      body = r.isEmpty ? null : {'success': true, 'data': _record(r.first)};
    }
    if (body == null) {
      status = 404;
      body = {'success': false, 'message': 'غير موجود'};
    }
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}
