import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/api_client.dart';
import 'package:rad_mysvcs/api/balance_reports_api.dart';
import 'package:rad_mysvcs/core/util/order_rules.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/reports/balance_reports_screen.dart';
import 'package:rad_mysvcs/screens/reports/v2/report_kit.dart';
import 'package:rad_mysvcs/services/balance_sub_names.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'balance_reports/balance_fixture.dart';
import 'employee_ledger/ledger_fixture.dart' show LedgerDiskLoader;

/// «رتّب حسب» فوق «الفترات السابقة» (١٦ ديسمبر — المالك: «تصاعدي أو تنازلي، أعلى فترة أقل فترة، أقرب وأبعد فترة… أما بالتطبيق لا
/// [أفقي/عمودي]، يبقى نفس الترتيب»): الحقول وقيمها كما يعرضها الكرت، كلّ حقلٍ بالاتّجاهين والفارغ آخراً، الحفظ على الجهاز، ولا سطر
/// ترتيبٍ حين القسم مطويّ أو فيه فترةٌ واحدة — والأرقام نفسها التي يفحصها الموقع (~/kits/checks_examples/balsort_1216).
void main() {
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    PermissionsService.debugReset();
    BalanceReportsState.reset();
    BalanceSubNames.probe = () async => 0;
    BalanceSubNames.loadAll = () async => null;
    BalanceSubNames.lookup = (_) async => const <Subscriber>[];
  });
  tearDown(() {
    PermissionsService.debugReset();
    BalanceReportsState.reset();
    BalanceSubNames.debugReset();
  });

  /// الجارية (10) ثمّ ستّ سابقة — 9 بانتظار الإغلاق (صافيها لم يُحسم)، والبقيّة مغلقة. المحصَّل = نقد + 100,000 تسديد.
  BalanceServer six() {
    final s = BalanceServer();
    Map<String, dynamic> p(int id, int daysAgo, num amount, num collected, num open, {bool closed = true, num late = 0}) => balancePeriodJson(
          id: id,
          start: balanceStart(daysAgo),
          closed: closed ? balanceStart(daysAgo - 1, 12) : null,
          amount: amount,
          cash: collected - 100000,
          paidIn: 100000,
          debts: open + 50000,
          open: open,
          late: late,
        );
    s.periods.addAll([
      p(10, 2, 2000000, 900000, 400000, closed: false),
      p(9, 6, 2000000, 1800000, 300000, closed: false),
      p(8, 9, 2500000, 2630000, 845000),
      p(7, 12, 1500000, 2200000, 345000),
      p(6, 14, 1000000, 2475000, 260000),
      p(5, 16, 3000000, 3005000, 515000),
      p(4, 19, 2000000, 1950000, 0, late: 100000),
    ]);
    return s;
  }

  const expected = {
    'date': {'desc': '9,8,7,6,5,4', 'asc': '4,5,6,7,8,9'},
    'amount': {'desc': '5,8,9,4,7,6', 'asc': '6,7,9,4,8,5'},
    'collected': {'desc': '5,8,6,7,4,9', 'asc': '9,4,7,6,8,5'},
    'debts': {'desc': '8,5,7,9,6,4', 'asc': '4,6,9,7,5,8'},
    'net': {'desc': '6,7,8,4,5,9', 'asc': '5,4,8,7,6,9'},
  };

  group('القيم والترتيب (نقيّة)', () {
    List<BalancePeriod> older() {
      final o = BalanceOverview.fromJson(six().overview());
      return o!.periods.skip(1).toList();
    }

    String ids(List<BalancePeriod> l) => l.map((p) => p.id).join(',');

    test('الحقول كالموقع: خمسة بأسمائها ومفاتيحها، والتاريخ طبيعيٌّ «الأحدث أوّلاً»', () {
      expect(balancePeriodOrderFields.map((f) => f.key).toList(), ['date', 'amount', 'collected', 'debts', 'net']);
      expect(balancePeriodOrderFields.map((f) => f.label).toList(), ['التاريخ', 'مبلغ الشحن', 'المحصَّل', 'ديون باقية', 'صافي الربح']);
      expect(balancePeriodOrderFields.first.natural, OrderDir.desc);
      expect(balancePeriodDefaultOrder, const OrderValue('date', OrderDir.desc));
      expect(balancePeriodOrderKey, 'report.v2.balances.periods.sort');
    });

    test('القيمة كما يعرضها الكرت: صافي الربح للمغلقة وحدها، و«بلا مبلغ» فارغ', () {
      final l = older();
      final waiting = l.firstWhere((p) => p.id == 9);
      final closed = l.firstWhere((p) => p.id == 4);
      expect(waiting.isClosed, isFalse);
      expect(balancePeriodSortValue(waiting, 'net'), isNull);
      expect(balancePeriodSortValue(closed, 'net'), 50000);
      expect(balancePeriodSortValue(closed, 'debts'), 0);
      expect(balancePeriodSortValue(closed, 'collected'), 1950000);
      expect(balancePeriodSortValue(closed, 'amount'), 2000000);
      final pending = BalanceOverview.fromJson(BalanceServer.closedWithPending().overview())!.periods.firstWhere((p) => p.amountPending);
      expect(balancePeriodSortValue(pending, 'amount'), isNull);
      expect(balancePeriodSortValue(pending, 'zzz'), isNull);
    });

    test('كلّ حقلٍ بالاتّجاهين — التعادل بترتيب الخادم والفارغ آخراً — والأصل لا يُمسّ', () {
      final l = older();
      final before = ids(l);
      for (final e in expected.entries) {
        for (final d in OrderDir.values) {
          expect(ids(balanceSortPeriods(l, OrderValue(e.key, d))), e.value[d.name], reason: '${e.key} ${d.name}');
        }
      }
      expect(ids(l), before);
    });
  });

  group('الشاشة', () {
    Widget app(Widget child, {double textScale = 1}) => EasyLocalization(
          supportedLocales: const [Locale('ar'), Locale('en')],
          path: 'assets/translations',
          startLocale: const Locale('ar'),
          fallbackLocale: const Locale('ar'),
          saveLocale: false,
          assetLoader: const LedgerDiskLoader(),
          child: Builder(
            builder: (c) => MaterialApp(
              locale: c.locale,
              supportedLocales: c.supportedLocales,
              localizationsDelegates: c.localizationDelegates,
              builder: (ctx, w) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(textScale)), child: w!),
              home: Directionality(textDirection: TextDirection.rtl, child: child),
            ),
          ),
        );

    Future<void> settle(WidgetTester t, {int frames = 20}) async {
      for (var i = 0; i < frames; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> open(WidgetTester t, BalanceServer s, {double width = 400, double textScale = 1}) async {
      t.view.physicalSize = Size(width, 4200);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      ApiClient.dio.httpClientAdapter = s;
      await t.pumpWidget(app(const BalanceReportsScreen(), textScale: textScale));
      await settle(t);
    }

    Future<void> done(WidgetTester t) async {
      await t.pump(const Duration(seconds: 4));
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 1));
    }

    Finder k(String key) => find.byKey(ValueKey(key));

    /// أرقام الفترات السابقة بترتيب ظهورها من الأعلى.
    String shown(WidgetTester t) {
      final cards = <({int id, double y})>[];
      for (final id in [9, 8, 7, 6, 5, 4]) {
        final f = k('bal-period-$id');
        if (f.evaluate().isEmpty) continue;
        cards.add((id: id, y: t.getTopLeft(f).dy));
      }
      cards.sort((a, b) => a.y.compareTo(b.y));
      return cards.map((c) => c.id).join(',');
    }

    Future<void> pick(WidgetTester t, String key) async {
      final f = find.byKey(RpSortChips.chipKey(key));
      await t.ensureVisible(f);
      await t.pump();
      await t.tap(f);
      await settle(t, frames: 5);
    }

    testWidgets('سطر «رتّب حسب» بخمس رقائق؛ كلّ حقلٍ: الأولى «الأنفع» والثانية تقلب — بلا طلبٍ جديد للخادم', (t) async {
      final s = six();
      await open(t, s);
      expect(k('bal-older-sort'), findsOneWidget);
      for (final key in ['date', 'amount', 'collected', 'debts', 'net']) {
        expect(find.byKey(RpSortChips.chipKey(key)), findsOneWidget);
      }
      expect(shown(t), expected['date']!['desc']);
      final reads = s.listReads;
      const first = {'date': 'asc', 'amount': 'desc', 'collected': 'desc', 'debts': 'desc', 'net': 'desc'};
      for (final key in ['date', 'amount', 'collected', 'debts', 'net']) {
        await pick(t, key);
        final d1 = first[key]!;
        expect(shown(t), expected[key]![d1], reason: '$key $d1');
        await pick(t, key);
        final d2 = d1 == 'asc' ? 'desc' : 'asc';
        expect(shown(t), expected[key]![d2], reason: '$key $d2');
      }
      expect(s.listReads, reads);
      await done(t);
    });

    testWidgets('آخر ترتيبٍ يُحفظ على الجهاز ويرجع بفتحٍ جديد؛ ومحفوظٌ بحقلٍ غير معروف ⇒ الأحدث أوّلاً', (t) async {
      await open(t, six());
      await pick(t, 'net');
      expect(shown(t), expected['net']!['desc']);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('report.v2.balances.periods.sort'), '{"k":"net","d":"desc"}');
      await t.pumpWidget(const SizedBox.shrink());
      BalanceReportsState.reset();
      await open(t, six());
      expect(shown(t), expected['net']!['desc']);
      await prefs.setString('report.v2.balances.periods.sort', '{"k":"zzz","d":"asc"}');
      await t.pumpWidget(const SizedBox.shrink());
      BalanceReportsState.reset();
      await open(t, six());
      expect(shown(t), expected['date']!['desc']);
      await done(t);
    });

    testWidgets('لا سطر ترتيب: فترةٌ سابقة واحدة، أو القسم مطويّ (ويرجع حين يُفتح)', (t) async {
      await open(t, BalanceServer.three()..periods.removeLast());
      expect(k('bal-period-2'), findsOneWidget);
      expect(k('bal-older-sort'), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
      BalanceReportsState.reset();
      await open(t, six());
      final title = find.descendant(of: k('bal-previous'), matching: find.text('الفترات السابقة'));
      await t.tap(title);
      await settle(t, frames: 5);
      expect(k('bal-older-sort'), findsNothing);
      expect(k('bal-period-9'), findsNothing);
      await t.tap(title);
      await settle(t, frames: 5);
      expect(k('bal-older-sort'), findsOneWidget);
      expect(shown(t), expected['date']!['desc']);
      await done(t);
    });

    testWidgets('أضيق هاتف (320) وخطٌّ ×1.2: الرقائق تلتفّ داخل الكرت ولا تفيض', (t) async {
      await open(t, six(), width: 320, textScale: 1.2);
      expect(t.takeException(), isNull);
      final card = t.getRect(k('bal-previous'));
      for (final key in ['date', 'amount', 'collected', 'debts', 'net']) {
        final r = t.getRect(find.byKey(RpSortChips.chipKey(key)));
        expect(r.left >= card.left - 0.5 && r.right <= card.right + 0.5, isTrue, reason: '$key $r خارج $card');
      }
      await pick(t, 'collected');
      expect(shown(t), expected['collected']!['desc']);
      expect(t.takeException(), isNull);
      await done(t);
    });
  });
}
