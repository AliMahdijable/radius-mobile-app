import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/reports_api.dart';
import 'package:rad_mysvcs/models/subscriber.dart';
import 'package:rad_mysvcs/screens/dashboard/widgets/recent_activities.dart';
import 'package:rad_mysvcs/screens/reports/v2/account_statement_v2_screen.dart';
import 'package:rad_mysvcs/screens/reports/v2/activations_view.dart';
import 'package:rad_mysvcs/screens/reports/v2/activity_log_view.dart';
import 'package:rad_mysvcs/screens/reports/v2/finance_view.dart';
import 'package:rad_mysvcs/screens/subscribers/sheets/movements_sheet.dart';
import 'package:rad_mysvcs/services/credit_fee_note.dart';
import 'package:rad_mysvcs/services/permissions_service.dart';
import 'package:rad_mysvcs/services/provider_service.dart';

import 'sim_el/sim_harness.dart';

/// «زيادة الآجل» بالتقارير والحركات (المالك ٩ ديسمبر 05:31: «لاتنسى ان تنكتب هاي بالتقارير والحركات حتى يفهم الوكيل … الزياده مال شنو»):
/// حيثما يُعرض مبلغ تفعيلٍ فيه زيادة يُسمّيها سطرٌ «منه زيادة آجل X» — والوصف يحملها لكلّ الشركات («(زيادة آجل 5000)» لساس فور،
/// «منه زيادة آجل 5000» للبقيّة). التقرير الماليّ الحيّ (V2) يقول «منها أرباح الآجل». بلا زيادةٍ لا سطر (الشاشات كما كانت).
const _v = SimVariant(390, dark: false);
const _sas4Desc = 'تفعيل غير نقدي (زيادة آجل 5000) - المستخدم: sub.one | السعر: 51,000 د.ع | الدين: 51,000 د.ع';
const _kitDesc = 'تفعيل المشترك sub.one — غير نقدي (سعر 51000 د.ع، منه زيادة آجل 5000)';

void main() {
  group('الدالّة', () {
    test('من الوصف بالصيغتين (والفواصل)، وبلا زيادةٍ أو بنصٍّ تالفٍ 0', () {
      expect(creditFeeOfDesc(_sas4Desc), 5000);
      expect(creditFeeOfDesc(_kitDesc), 5000);
      expect(creditFeeOfDesc('… (زيادة آجل 12,500)'), 12500);
      for (final d in [null, '', 'تفعيل نقدي - المستخدم: x', 'زيادة آجل x', 'زيادة آجل 0']) {
        expect(creditFeeOfDesc(d), 0, reason: '$d');
      }
      expect(creditFeeNote(5000), 'منه زيادة آجل 5,000');
      expect(creditFeeNote(0), isNull);
      expect(joinNotes([null, 'كلفة 30,000', '', 'منه زيادة آجل 5,000']), 'كلفة 30,000 · منه زيادة آجل 5,000');
      expect(joinNotes([null, '']), isNull);
    });

    test('ActivityRow.creditFee: action_data أوّلاً، وإلّا الوصف (سطورٌ بلا action_data)', () {
      ActivityRow row(Object? data, String desc) => ActivityRow.fromJson({
            'id': 1, 'action_type': 'SUBSCRIBER_ACTIVATE', 'created_at': '2026-12-09 10:00:00', 'money_amount': 51000,
            'action_description': desc, if (data != null) 'action_data': data,
          })!;
      expect(row({'credit_fee': 7000}, _sas4Desc).creditFee, 7000, reason: 'action_data يفوز');
      expect(row(null, _sas4Desc).creditFee, 5000);
      expect(row(null, _kitDesc).creditFee, 5000);
      expect(row({'user_price': 46000}, 'تفعيل غير نقدي - المستخدم: x').creditFee, 0);
    });
  });

  group('التقارير الحيّة (V2)', () {
    test('سجلّ النشاط: «منه زيادة آجل 5,000» تحت المبلغ — ومع عمولة الموظّف؛ وبلاها لا سطر', () {
      ActivityRow row(String desc) => ActivityRow.fromJson({
            'id': 1, 'action_type': 'SUBSCRIBER_ACTIVATE', 'created_at': '2026-12-09 10:00:00', 'money_amount': 51000, 'action_description': desc,
          })!;
      expect(ActivityLogView.row(row(_sas4Desc)).cost, 'منه زيادة آجل 5,000');
      expect(ActivityLogView.row(row(_sas4Desc), commission: 1000).cost, allOf(contains('منه زيادة آجل 5,000'), contains('1,000')));
      expect(ActivityLogView.row(row('تفعيل غير نقدي - المستخدم: x')).cost, isNull);
    });

    test('التقرير الماليّ: سطر الحركة «منه زيادة آجل»، وسطر الحساب «منها أرباح الآجل» بالصيغتين (بالكلفة وبالنقد)', () {
      final log = FinanceLog.fromJson({
        'id': 9, 'action_type': 'SUBSCRIBER_ACTIVATE', 'created_at': '2026-12-09 10:00:00', 'amount': 51000, 'action_description': _sas4Desc,
      })!;
      expect(FinanceView.row(log).cost, 'منه زيادة آجل 5,000');
      final plain = FinanceLog.fromJson({
        'id': 10, 'action_type': 'SUBSCRIBER_ACTIVATE', 'created_at': '2026-12-09 10:00:00', 'amount': 46000, 'action_description': 'تفعيل نقدي - المستخدم: x',
      })!;
      expect(FinanceView.row(plain).cost, isNull);
      final k = FinanceKPIs.fromJson({'credit_fee_sum': 15000, 'credit_fee_count': 3});
      expect(FinanceView.heroNote(k), contains('منها أرباح الآجل 15,000 (زيادة الآجل على 3 تفعيلات)'), reason: 'صيغة النقد (بلا كلفة)');
      // صيغة الربح بعد كلفة الباقات (الخادم أرسل الكلفة)
      final withCost = FinanceKPIs.fromJson(
          {'credit_fee_sum': 15000, 'credit_fee_count': 3, 'package_cost_sum': 30000, 'cost_rows': 3, 'cost_known_rows': 3, 'activate_cash_sum': 46000},
          includePackageCost: true);
      expect(withCost.packageCost, isNotNull);
      expect(withCost.profitAfterCost, isNotNull);
      expect(FinanceView.heroNote(withCost), contains('منها أرباح الآجل 15,000'), reason: 'صيغة الكلفة');
      expect(FinanceView.creditFeeLine(FinanceKPIs.fromJson({'credit_fee_sum': 5000, 'credit_fee_count': 1})), contains('على تفعيلٍ واحد'));
      expect(FinanceView.heroNote(FinanceKPIs.fromJson(const {})), isNot(contains('أرباح الآجل')));
    });
  });

  group('«ما يراه الموظّف» — السعر مخفيّ', () {
    tearDown(PermissionsService.debugReset);
    test('لا «منه زيادة آجل» ولا «منها أرباح الآجل» لمن أُخفي عنه السعر (كنافذة التفعيل: «مخفي»)، ويعودان لصاحب الحساب', () {
      final r = ActivityRow.fromJson({
        'id': 1, 'action_type': 'SUBSCRIBER_ACTIVATE', 'created_at': '2026-12-09 10:00:00', 'money_amount': 51000, 'action_description': _sas4Desc,
      })!;
      final k = FinanceKPIs.fromJson({'credit_fee_sum': 15000, 'credit_fee_count': 3});
      PermissionsService.debugSet(isEmployee: true, permissions: const {'reports.activity_log': true}, hidden: {'prices'});
      expect(creditFeeNote(5000), isNull);
      expect(ActivityLogView.row(r).cost, isNull);
      expect(ActivationsView.row(r).cost, isNull, reason: 'تقرير التفعيلات');
      final log = FinanceLog.fromJson({
        'id': 9, 'action_type': 'SUBSCRIBER_ACTIVATE', 'created_at': '2026-12-09 10:00:00', 'amount': 51000, 'action_description': _sas4Desc,
      })!;
      expect(FinanceView.row(log).cost, isNull, reason: 'سطر الحركة بالماليّ');
      expect(FinanceView.creditFeeLine(k), '');
      expect(FinanceView.heroNote(k), isNot(contains('أرباح الآجل')));
      PermissionsService.debugSet(isEmployee: true, permissions: const {'reports.activity_log': true});
      expect(creditFeeNote(5000), 'منه زيادة آجل 5,000', reason: 'موظّفٌ يرى السعر');
      PermissionsService.debugSet(isEmployee: false, hidden: {'prices'});
      expect(ActivityLogView.row(r).cost, 'منه زيادة آجل 5,000', reason: 'صاحب الحساب يرى دائماً');
    });
  });

  group('الشاشات', () {
    late SimServer server;
    setUpAll(simSetUpAll);
    setUp(() async {
      server = await simSetUp(secure: {'auth.admin_id': '2', 'auth.admin_username': 'owner'});
      PermissionsService.debugSet(isEmployee: false);
      ProviderService.debugSet(null);
    });
    tearDown(() {
      PermissionsService.debugReset();
      ProviderService.debugSet(null);
    });

    Map<String, dynamic> statement(List<Map<String, dynamic>> tx) => {
          'success': true,
          'data': {
            'subscriber': {'username': 'sub.one', 'firstname': 'احمد', 'lastname': 'علي'},
            'transactions': tx,
            'summary': {'totalTransactions': tx.length, 'totalDebt': 51000, 'totalPayments': 0, 'totalActivations': 1},
          },
        };
    final now = DateTime.now();
    final at = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} 09:00:00';
    Map<String, dynamic> act(String desc, num amount) => {
          'id': 1, 'created_at': at, 'action_type': 'SUBSCRIBER_ACTIVATE', 'description': desc, 'amount': amount, 'balance_after': -amount,
          'admin_name': 'owner',
        };

    testWidgets('حركات المشترك: سطر «منه زيادة آجل 5,000» تحت وصف التفعيل، وبلا زيادةٍ لا سطر', (t) async {
      server.reply('GET', '/api/reports/account-statement', 200, statement([act(_sas4Desc, 51000), {...act('تفعيل نقدي - المستخدم: sub.one', 46000), 'id': 2}]));
      final sub = Subscriber(idx: '746', username: 'sub.one', firstname: 'احمد', lastname: 'علي');
      await pumpSim(t, _v, home: (_) => Scaffold(
            body: Builder(builder: (c) => Center(child: TextButton(onPressed: () => showMovementsSheet(c, sub), child: const Text('open')))),
          ));
      await t.tap(find.text('open'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      final f = find.byKey(const ValueKey('movement-credit-fee'));
      expect(f, findsOneWidget, reason: 'سطرٌ للتفعيل الذي فيه زيادة وحده');
      expect(t.widget<Text>(f).data, 'منه زيادة آجل 5,000');
      await simDrain(t);
    });

    testWidgets('كشف الحساب: «منه زيادة آجل 5,000» تحت مبلغ التفعيل', (t) async {
      server.reply('GET', '/api/reports/account-statement', 200, statement([act(_kitDesc, 51000)]));
      await pumpSim(t, _v, home: (_) => const AccountStatementV2Screen(username: 'sub.one', companyKey: null, displayName: 'احمد علي'));
      for (var i = 0; i < 10; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.textContaining('منه زيادة آجل 5,000'), findsWidgets);
      await simDrain(t);
    });

    testWidgets('«آخر العمليّات» بالرئيسيّة: المبلغ ومعه «منه زيادة آجل 5,000»؛ وبلاها كما كان', (t) async {
      await pumpSim(t, _v, home: (_) => const Scaffold(
            body: SizedBox(
              height: 400,
              child: RecentActivities(items: [
                {'action_type': 'SUBSCRIBER_ACTIVATE', 'action_description': _sas4Desc, 'target_name': 'sub.one', 'admin_username': 'owner', 'created_at': '2026-12-09T09:00:00Z'},
                {'action_type': 'SUBSCRIBER_ACTIVATE', 'action_description': 'تفعيل نقدي - المستخدم: sub.two | السعر: 46,000 د.ع', 'target_name': 'sub.two', 'admin_username': 'owner', 'created_at': '2026-12-09T08:00:00Z'},
              ]),
            ),
          ));
      await t.pumpAndSettle();
      expect(find.textContaining('منه زيادة آجل 5,000'), findsOneWidget);
      await simDrain(t);
    });
  });
}
