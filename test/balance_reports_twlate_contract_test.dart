import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/balance_reports_api.dart';
import 'package:rad_mysvcs/screens/reports/balance_period_screen.dart';
import 'package:rad_mysvcs/screens/reports/balance_reports_screen.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/theme/colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'balance_reports/contract_server.dart';
import 'employee_ledger/ledger_fixture.dart' show LedgerDiskLoader;

/// «تقارير الأرصدة» — حوالةٌ استُلمت قبل إغلاق الفترة وسُحبت للصندوق بعده تظهر على سطرها «صار ربح» (١٧ ديسمبر — فيديو المالك:
/// «انا اغلقت الفترة يوم ٨ … سحبته لصندوق يوم ١٣ … مرجّعها على المحصّل وهذا غلط … ينزلها بالارباح بالاخضر»). الأرقام كانت صحيحة
/// منذ ٢٦ نوفمبر (المبلغ داخل «دخل بعد الإغلاق»)؛ الناقص كان السطر وحده، فالخادم صار يرسل `tw_late` على حركة التفعيل.
/// `balance_reports/server_contract_twlate.json` **ولّده كود الخادم نفسه** (server/balanceReports.js بحزمة 1217twlate ومساراته كما
/// هي، `~/kits/balance_reports/gen_twlate_contract.js <شجرة الخادم>`) — لا يُكتب باليد.
/// السيناريو (٢٣–٢٥ تشرين الثاني): الفترة ١ (100,000) أُغلقت 05:00: كاش 100، ماستر 35 سُحب كلّه يوم ٢٤ (ربح)، وجزئيّ نقده 25 بزين
/// كاش سُحب منه 10 قبل الإغلاق و15 بعده. الفترة ٢ (50,000 — الجارية): كاش 30.
void main() {
  final c = jsonDecode(File('test/balance_reports/server_contract_twlate.json').readAsStringSync()) as Map<String, dynamic>;
  final base = jsonDecode(File('test/balance_reports/server_contract.json').readAsStringSync()) as Map<String, dynamic>;
  final overviewJson = (c['overview'] as Map)['data'] as Map<String, dynamic>;
  Map<String, dynamic> detailJson(int id) => ((c['details'] as Map)['$id'] as Map)['data'] as Map<String, dynamic>;
  final nowMs = c['now_ms'] as int;

  group('النموذج يقرأ tw_late من ردّ الخادم الحقيقيّ', () {
    test('الفترة المغلقة بأرقام الخادم: الحوالة المسحوبة بعد الإغلاق في «دخل بعد الإغلاق» لا «المحصَّل»', () {
      final o = BalanceOverview.fromJson(overviewJson)!;
      expect(o.periods.map((p) => p.state).toList(), [BalanceState.running, BalanceState.closed]);
      final p1 = o.periods.last;
      // نقد التفعيلات قبل الإغلاق: كاش 100 + ما سُحب قبله من الجزئيّ 10 = 110؛ وبعده: ماستر 35 + زين كاش 15 = 50 ربحاً
      expect([p1.amount, p1.cashNow, p1.collected, p1.lateProfit, p1.net], [100000, 110000, 110000, 50000, 60000]);
    });

    test('الحركات: tw_late بقارئها، وكلّ مفتاح تفعيلٍ معروف — والتفعيل نفسه قبل الإغلاق', () {
      const actKnown = {
        'key', 'kind', 'at_ms', 'sub', 'username', 'package', 'price', 'pay', 'cash', 'debt', 'remaining', 'debt_state', 'turned', //
        'paid_in', 'paid_late', 'written_off', 'untracked', 'excess', 'last_paid_at_ms', 'after_close', 'by', 'via', 'via_name', //
        'tw_pending', 'tw_at_ms', 'paid_tw_pending', 'tw_late',
      };
      final dj = detailJson(1);
      final page = BalancePeriodPage.fromJson(dj)!;
      final items = ((dj['movements'] as Map)['items'] as List).cast<Map<String, dynamic>>();
      expect(page.items.length, items.length);
      var late = 0;
      for (var i = 0; i < items.length; i++) {
        final j = items[i];
        final m = page.items[i] as BalanceActMove;
        expect(j.keys.toSet().difference(actKnown), isEmpty, reason: 'مفتاح تفعيلٍ جديد من الخادم بلا قرار');
        expect(m.twLate, (j['tw_late'] as num? ?? 0).toDouble(), reason: '${j['key']}');
        expect(m.afterClose, isFalse, reason: 'كلّها قبل الإغلاق');
        if (m.twLate > 0) late++;
      }
      expect(late, 2);
      BalanceActMove act(String key) => page.items.firstWhere((m) => m.key == key) as BalanceActMove;
      expect([act('a1002').twLate, act('a1002').twLateAll, act('a1002').cash], [35000, isTrue, 35000]);
      expect([act('a1003').twLate, act('a1003').twLateAll, act('a1003').cash], [15000, isFalse, 25000]);
      expect([act('a1001').twLate, act('a1001').twLateAll], [0, isFalse]);
      // خادمٌ أقدم بلا المفتاح ⇒ 0 كما كان
      final old = BalanceMove.fromJson({...items.firstWhere((x) => x['key'] == 'a1002')}..remove('tw_late')) as BalanceActMove;
      expect([old.twLate, old.twLateAll], [0, isFalse]);
    });
  });

  group('سطر الحركة يقول «صار ربح» بالأخضر', () {
    final server = {...base, 'overview': c['overview'], 'details': c['details']};
    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
      PermissionsService.debugReset();
      PermissionsService.debugSet(isEmployee: false);
      BalanceReportsState.reset();
      ApiClient.dio.httpClientAdapter = BalanceContractServer(server);
    });
    tearDown(PermissionsService.debugReset);

    Widget app(Widget child) => EasyLocalization(
          supportedLocales: const [Locale('ar'), Locale('en')],
          path: 'assets/translations',
          startLocale: const Locale('ar'),
          fallbackLocale: const Locale('ar'),
          saveLocale: false,
          assetLoader: const LedgerDiskLoader(),
          child: Builder(
            builder: (cx) => MaterialApp(
              locale: cx.locale,
              supportedLocales: cx.supportedLocales,
              localizationsDelegates: cx.localizationDelegates,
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

    for (final width in [400.0, 320.0]) {
      testWidgets('تفاصيل الفترة المغلقة ($width): الماستر «سُحبت بعد الإغلاق — صار ربح»، والجزئيّ «منها 15,000 بعد الإغلاق» بدينه الباقي', (t) async {
        t.view.physicalSize = Size(width, 4200);
        t.view.devicePixelRatio = 1.0;
        addTearDown(t.view.reset);
        await t.pumpWidget(app(const BalanceReportsScreen()));
        await settle(t);
        final card = find.descendant(of: k('bal-period-1'), matching: find.byType(InkWell)).first;
        await t.ensureVisible(card);
        await t.pump();
        await t.tap(card);
        await settle(t);
        expect(t.takeException(), isNull);
        expect(find.byType(BalanceMoveRow), findsNWidgets(3));
        final statuses = t.widgetList<BalanceMoveStatus>(k('bal-move-status')).toList();
        final late = statuses.where((s) => s.text == 'سُحبت بعد الإغلاق — صار ربح').toList();
        expect(late.length, 1, reason: 'الماستر وحده (الجزئيّ حاله دينه)');
        expect(late.single.tone, AppTone.brand, reason: 'بالأخضر كالتسديد بعد الإغلاق');
        expect(statuses.map((s) => s.text), contains('دين باقي 35,000'));
        final day = balanceDay((detailItem(detailJson(1), 'a1002')['tw_at_ms'] as int), nowMs: nowMs);
        expect(find.textContaining('سُحبت للصندوق $day — بعد الإغلاق'), findsOneWidget);
        final day3 = balanceDay((detailItem(detailJson(1), 'a1003')['tw_at_ms'] as int), nowMs: nowMs);
        expect(find.textContaining('سُحبت للصندوق $day3 — منها 15,000 بعد الإغلاق'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox.shrink());
        await t.pump(const Duration(seconds: 4));
      });
    }

    testWidgets('حركةٌ سُحب بعضها بعد الإغلاق بلا دين ⇒ «منها N سُحب بعد الإغلاق — صار ربح»', (t) async {
      final dj = detailJson(1);
      final items = ((dj['movements'] as Map)['items'] as List).cast<Map<String, dynamic>>();
      final mixed = {...items.firstWhere((x) => x['key'] == 'a1002'), 'tw_late': 20000};
      final m = BalanceMove.fromJson(mixed) as BalanceActMove;
      t.view.physicalSize = const Size(320, 600);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(Material(child: BalanceMoveRow(move: m, nowMs: nowMs))));
      await settle(t);
      expect(t.takeException(), isNull);
      final s = t.widget<BalanceMoveStatus>(k('bal-move-status'));
      expect([s.text, s.tone], ['منها 20,000 سُحب بعد الإغلاق — صار ربح', AppTone.brand]);
      expect(find.textContaining('— منها 20,000 بعد الإغلاق'), findsOneWidget);
    });
  });
}

Map<String, dynamic> detailItem(Map<String, dynamic> detail, String key) =>
    Map<String, dynamic>.from((((detail['movements'] as Map)['items'] as List).cast<Map>()).firstWhere((m) => m['key'] == key));
