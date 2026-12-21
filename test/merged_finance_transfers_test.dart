// «كل الشركات» (٢١ ديسمبر — المالك: «كملهن»): «الحوالات» بمجموع التقرير الماليّ — «المال المستلم» = ما بيد كلّ شركة، والحوالة التي
// لم تُسحب خارجه كصفحة الشركة الواحدة. كان MergedFinanceApi.sumKpis يُسقط cash_by_via وtw ⇒ «الإيراد النقدي» والحوالات داخله.
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/api/merged_finance_api.dart';
import 'package:rad_mysvcs/api/reports_api.dart';
import 'package:rad_mysvcs/api/transfer_pay_api.dart';

FinanceKPIs _k(Map<String, Object?> j) => FinanceKPIs.fromJson(j);

/// شركة أ: نقد 500,000 (تفعيل 400,000 + تسديد 100,000) منها حوالات 150,000؛ سُحب 30,000؛ ينتظر 120,000.
final _a = _k({
  'activate_cash_sum': 400000,
  'debt_pay_sum': 100000,
  'expenses_sum': 50000,
  'cash_by_via': {
    'cash': 350000,
    'transfers_sum': 150000,
    'transfers': [
      {'key': 'zaincash', 'via': 'zaincash', 'label': 'زين كاش', 'sum': 100000, 'count': 2},
      {'key': 'master', 'via': 'master', 'label': 'ماستر', 'sum': 50000, 'count': 1},
    ],
  },
  'tw': {
    'withdrawn': 30000,
    'withdrawn_by_via': [
      {'via': 'master', 'label': 'ماستر', 'sum': 30000},
    ],
    'pending_now': 120000,
    'pending_by_via': [
      {'via': 'zaincash', 'label': 'زين كاش', 'sum': 100000},
      {'via': 'master', 'label': 'ماستر', 'sum': 20000},
    ],
  },
});

/// شركة ب: نقد 200,000 بلا حوالةٍ بالفترة (الخادم لا يرسل التقسيم).
final _b = _k({'activate_cash_sum': 200000});

/// شركة ج: نقد 300,000 منها زين كاش 60,000 لم يُسحب.
final _c = _k({
  'activate_cash_sum': 300000,
  'cash_by_via': {
    'cash': 240000,
    'transfers_sum': 60000,
    'transfers': [
      {'key': 'zaincash', 'via': 'zaincash', 'label': 'زين كاش', 'sum': 60000, 'count': 1},
    ],
  },
  'tw': {
    'withdrawn': 0,
    'withdrawn_by_via': [],
    'pending_now': 60000,
    'pending_by_via': [
      {'via': 'zaincash', 'label': 'زين كاش', 'sum': 60000},
    ],
  },
});

/// «بيدك» لشركةٍ وحدها كما تعرضه صفحتها: التقسيم إن وُجد، وإلّا نقدها كلّه.
num _inHandAlone(FinanceKPIs k) => cashInHandOf(k.totalCashRevenue, k.cashByVia, k.tw)?.inHand ?? k.totalCashRevenue;

void main() {
  group('«كل الشركات»: الحوالات بالمجموع', () {
    test('ثلاث شركات: الكاش والمسحوب والرصيد مجموع كلّ شركة، و«بيدك» = جمع «بيدك» كلّ صفحة', () {
      final m = MergedFinanceApi.sumKpis([_a, _b, _c]);
      expect(m.totalCashRevenue, 1000000);
      final via = m.cashByVia!;
      expect(via.transfersSum, 210000);
      expect(via.cash, 790000, reason: '(500,000 − 150,000) + 200,000 + (300,000 − 60,000)');
      expect([for (final t in via.transfers) (t.key, t.sum, t.count)], [('zaincash', 160000, 3), ('master', 50000, 1)]);
      final tw = m.tw!;
      expect([tw.withdrawn, tw.pendingNow], [30000, 180000]);
      expect([for (final x in tw.withdrawnByVia) (x.via, x.sum)], [('master', 30000)]);
      expect([for (final x in tw.pendingByVia) (x.via, x.sum)], [('zaincash', 160000), ('master', 20000)]);
      final h = cashInHandOf(m.totalCashRevenue, m.cashByVia, m.tw)!;
      expect([h.cash, h.withdrawn, h.inHand, h.pending], [790000, 30000, 820000, 180000]);
      expect(h.inHand, _inHandAlone(_a) + _inHandAlone(_b) + _inHandAlone(_c), reason: '380,000 + 200,000 + 240,000');
      // سطور البطاقة والملفّ: الكاش ثمّ الطرق، والمجموع نفسه
      expect(via.exportLine(m.totalCashRevenue, (n) => '$n'), 'منه: كاش 790000 · زين كاش 160000 · ماستر 50000');
      // الربح لا يتغيّر بالحوالات
      expect(m.netCash, MergedFinanceApi.sumKpis([_a, _b, _c], transfers: false).netCash);
    });

    test('لا حوالة بأيّ شركة ⇒ لا تقسيم («الإيراد النقدي» كما كان)', () {
      final m = MergedFinanceApi.sumKpis([_b, _k({'debt_pay_sum': 70000})]);
      expect(m.cashByVia, isNull);
      expect(m.tw, isNull);
      expect(cashInHandOf(m.totalCashRevenue, m.cashByVia, m.tw), isNull);
    });

    test('أرقامٌ من السطور (transfers: false) ⇒ بلا تقسيم ولو أرسلته شركة', () {
      final m = MergedFinanceApi.sumKpis([_a, _c], transfers: false);
      expect(m.cashByVia, isNull);
      expect(m.tw, isNull);
      expect(m.totalCashRevenue, 800000);
    });

    test('سحبٌ بلا حوالةٍ جديدة بالفترة (tw وحده) ⇒ الكاش النقد كلّه + المسحوب', () {
      final only = _k({
        'activate_cash_sum': 100000,
        'tw': {'withdrawn': 25000, 'withdrawn_by_via': [], 'pending_now': 0, 'pending_by_via': []},
      });
      final m = MergedFinanceApi.sumKpis([only, _b]);
      expect(m.cashByVia, isNull);
      final h = cashInHandOf(m.totalCashRevenue, m.cashByVia, m.tw)!;
      expect([h.cash, h.withdrawn, h.inHand, h.pending], [300000, 25000, 325000, 0]);
    });

    test('شركةٌ واحدة (فلتر الشركات) ⇒ تقسيمها هي حرفاً', () {
      final m = MergedFinanceApi.sumKpis([_a]);
      expect(cashInHandOf(m.totalCashRevenue, m.cashByVia, m.tw), cashInHandOf(_a.totalCashRevenue, _a.cashByVia, _a.tw));
    });
  });
}
