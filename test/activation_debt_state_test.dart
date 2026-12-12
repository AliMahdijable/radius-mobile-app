import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/activation_debt_state_api.dart';
import 'package:rad_mysvcs/api/reports_api.dart';
import 'package:rad_mysvcs/screens/reports/v2/activations_view.dart';
import 'package:rad_mysvcs/theme/colors.dart';

// «(سُدِّد)» بتقرير التفعيلات (١٢ ديسمبر — المالك: «اذا مشترك سدد دين بحركه التفعيلات نخلي بين قوسين بعدها ان سدد» ثمّ «نزلها
// بالاخير وخلي تاريخ الحركه مال تسديد» ثمّ «والتطبيق كملته»): النصوص كالموقع (client-v2 lib/activation-debt-state.ts) حرفاً.

void main() {
  final at = DateTime.utc(2026, 12, 12, 7, 47).millisecondsSinceEpoch; // ١٠:٤٧ صباحاً ببغداد
  ActivationDebtState st(String s, {num debt = 35000, num paid = 0, num off = 0, num rem = 0, int? when}) =>
      ActivationDebtState(state: s, debt: debt, paid: paid, writtenOff: off, remaining: rem, paidAtMs: when);

  ActivityRow row(int id, String desc, Map<String, Object?> data) => ActivityRow.fromJson({
        'id': id,
        'action_type': 'SUBSCRIBER_ACTIVATE',
        'action_description': desc,
        'created_at': '2026-12-11 10:00:00',
        'money_amount': '35000.00',
        'action_data': data,
        'balance_after': '-35000.00',
      })!;

  group('ActivationDebtState.fromJson', () {
    test('الشكل المعروف وحده؛ الأرقام نصّاً أو عدداً؛ السالب صفر؛ التاريخ الصفريّ غائب', () {
      final s = ActivationDebtState.fromJson(
          {'state': 'partly', 'debt': 35000, 'paid': '20000', 'written_off': 0, 'remaining': 15000, 'last_paid_at_ms': at})!;
      expect([s.state, s.debt, s.paid, s.writtenOff, s.remaining, s.paidAtMs], ['partly', 35000, 20000, 0, 15000, at]);
      expect(ActivationDebtState.fromJson({'state': 'untracked'}), isNull);
      expect(ActivationDebtState.fromJson('paid'), isNull);
      expect(ActivationDebtState.fromJson({'state': 'paid', 'last_paid_at_ms': 0})!.paidAtMs, isNull);
      expect(ActivationDebtState.fromJson({'state': 'open', 'paid': -5})!.paid, 0);
    });
  });

  group('debtMark — كالموقع حرفاً', () {
    test('التاريخ بتوقيت بغداد', () {
      expect(ActivationsView.paidAtText(at), '2026/12/12 · 10:47 صباحاً');
      expect(ActivationsView.paidAtText(DateTime.utc(2026, 12, 12, 19, 5).millisecondsSinceEpoch), '2026/12/12 · 10:05 مساءً');
      expect(ActivationsView.paidAtText(null), isNull);
    });
    test('الحالات ونبراتها', () {
      final paid = ActivationsView.debtMark(st('paid', paid: 35000, when: at))!;
      expect(paid.text, '(سُدِّد 2026/12/12 · 10:47 صباحاً)');
      expect(paid.color, AppColors.success);
      expect(ActivationsView.debtMark(st('paid', paid: 30000, off: 5000, when: at))!.text, '(سُدِّد بخصم 2026/12/12 · 10:47 صباحاً)');
      final part = ActivationsView.debtMark(st('partly', paid: 20000, rem: 15000, when: at))!;
      expect(part.text, '(سُدِّد 20,000 — الباقي 15,000 · 2026/12/12 · 10:47 صباحاً)');
      expect(part.color, AppColors.warning);
      final gone = ActivationsView.debtMark(st('written_off', off: 35000))!;
      expect(gone.text, '(أُغلق دون تسديد)');
      expect(gone.color, AppColors.textMid);
      expect(ActivationsView.debtMark(st('open', rem: 35000)), isNull);
      expect(ActivationsView.debtMark(null), isNull);
    });
    test('خادمٌ أقدم بلا تاريخ ⇒ النصّ بلا تاريخ', () {
      expect(ActivationsView.debtMark(st('paid', paid: 35000))!.text, '(سُدِّد)');
      expect(ActivationsView.debtMark(st('paid', paid: 30000, off: 5000))!.text, '(سُدِّد بخصم)');
      expect(ActivationsView.debtMark(st('partly', paid: 20000, rem: 15000))!.text, '(سُدِّد 20,000 — الباقي 15,000)');
    });
  });

  group('السطر والملفّ', () {
    final credit = row(1, 'تفعيل غير نقدي — Plus', {'payment_type': 'غير نقدي', 'user_price': 35000, 'package_name': 'Plus'});
    final partial = row(2, 'تفعيل نقدي جزئي — Plus',
        {'payment_type': 'نقدي جزئي', 'user_price': 35000, 'partial_cash_amount': 20000, 'package_name': 'Plus'});
    final cash = row(3, 'تفعيل نقدي — Plus', {'payment_type': 'نقدي', 'user_price': 35000, 'package_name': 'Plus'});
    final s = st('paid', paid: 35000, when: at);

    test('hasDebt: الآجل والجزئيّ وحدهما', () {
      expect([ActivationsView.hasDebt(credit), ActivationsView.hasDebt(partial), ActivationsView.hasDebt(cash)], [true, true, false]);
    });
    test('kindWithVia: بلا حالٍ كما كان، وبحاله يُلحق بالنوع (عمود الملفّ)', () {
      expect(ActivationsView.kindWithVia(credit, ActKind.debt), 'تفعيل بالدين');
      expect(ActivationsView.kindWithVia(credit, ActKind.debt, debt: s), 'تفعيل بالدين (سُدِّد 2026/12/12 · 10:47 صباحاً)');
      expect(ActivationsView.kindWithVia(credit, ActKind.debt, debt: st('open', rem: 35000)), 'تفعيل بالدين');
    });
    test('row: سطرٌ أخير لسطر الدين وحده، والتفاصيل بلا قوسين', () {
      final r1 = ActivationsView.row(credit, debt: s);
      expect(r1.extra, isNotNull);
      expect(r1.detail.contains('سُدِّد'), isFalse);
      expect(r1.detail.startsWith('تفعيل بالدين'), isTrue);
      expect(ActivationsView.row(partial, debt: s).extra, isNotNull);
      expect(ActivationsView.row(cash, debt: s).extra, isNull, reason: 'النقديّ لا دين له');
      expect(ActivationsView.row(credit).extra, isNull, reason: 'بلا حال ⇒ كما كان');
      expect(ActivationsView.row(credit, debt: st('open', rem: 35000)).extra, isNull);
    });
    test('days: debtOf يصل كلّ سطر', () {
      final d = ActivationsView.days([credit, cash], debtOf: (r) => r.id == 1 ? s : null);
      final rows = [for (final x in d) ...x.rows];
      expect(rows.where((r) => r.extra != null), hasLength(1));
    });
  });
}
