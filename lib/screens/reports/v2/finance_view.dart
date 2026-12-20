import 'package:easy_localization/easy_localization.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/reports_api.dart';
import '../../../api/transfer_pay_api.dart' show cashInHandOf;
import '../../../core/util/ar_date.dart';
import '../../../core/util/format.dart';
import '../../../core/util/server_time.dart';
import '../widgets/action_labels.dart';
import '../widgets/finance_logs.dart';
import 'report_kit.dart';
import 'report_period.dart';
import '../../../services/employee_visibility.dart';
import '../../../core/util/bidi.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import '../../../services/credit_fee_note.dart';
import '../../../services/quick_discount.dart';

// التقرير الماليّ على الشكل الموحّد (٢٢ نوفمبر): من أرقام الخادم ([FinanceKPIs] وسطوره) إلى بطاقات الشكل — حسابٌ صرف بلا شاشة.
// القواعد نفسها حرفاً (الصافي، الربح بعد كلفة الباقات، تسديد الديون بلا المقدّم نقداً، الإضافة اليدويّة) — لا رقمٌ جديد هنا.

/// ثوابت البطاقات (حركاتها عند اللمس: [FinanceView.drill]).
class FinanceKpiIds {
  static const hero = 'hero';
  static const cash = 'cash';
  static const activateCash = 'activate_cash';
  static const debtPay = 'debt_pay';
  static const activateNonCash = 'activate_non_cash';
  static const debtAdd = 'debt_add';
  static const expenses = 'expenses';
  static const creditCash = 'credit_cash';
  static const creditComp = 'credit_comp';
  static const goodsRevenue = 'goods_revenue';
  static const goodsProfit = 'goods_profit';
  static const goodsLoss = 'goods_loss';
  static const packageCost = 'package_cost';
  static const salaries = 'salaries';
  static const salariesOwn = 'salaries_own';
  static const expensesOwn = 'expenses_own';
  static const empOutstanding = 'emp_outstanding';
}

class FinanceView {
  FinanceView._();

  /// الكلفة معروفةٌ لهذا المشاهد فيُختار أساس «الصافي» («احسب كلفة الباقات»، ١٨ ديسمبر): صاحب الحساب على ساسٍ بعيد/ايرث لنك.
  /// الموظّف («ما يراه الموظّف»: الكلفة مخفيّة) وسوبرنت (بلا كلفة) ⇒ لا اختيار — «الصافي» النقديّ كما كان.
  static bool costKnown(FinanceKPIs k) => Sees.prices && k.packageCost != null && k.profitAfterCost != null;

  /// البطاقة الكبرى: «صافي الربح بعد كلفة الباقات» حين يعرف الخادم الكلفة (المالك على ساسٍ بعيد/ايرث لنك)، وإلّا «الصافي»
  /// النقديّ — قاعدة الشاشة الحاليّة نفسها. [cash] («احسب كلفة الباقات» مطفأ — اختيار صاحب الحساب، ١٨ ديسمبر): «الصافي
  /// النقدي» ولو عُرفت الكلفة — القاعدة النقديّة نفسها ([FinanceKPIs.netCash]) بلا رقمٍ جديد، وبها تُقارن الفترة السابقة.
  static RpKpi hero(FinanceKPIs k, FinanceKPIs? prev, {bool cash = false}) {
    // «ما يراه الموظّف» (٣٠ نوفمبر): كلفة الباقات مخفيّة عن الموظّف ⇒ «الصافي» النقديّ كمن لا تُعرف كلفته
    final known = costKnown(k);
    final withCost = known && !cash;
    num of(FinanceKPIs x) => withCost ? (x.profitAfterCost ?? x.netCash) : x.netCash;
    final v = of(k);
    return RpKpi(
      id: FinanceKpiIds.hero,
      label: withCost
          ? tl('صافي الربح بعد كلفة الباقات')
          : known
              ? tl('الصافي النقدي')
              : tl('الصافي'),
      value: v,
      icon: v < 0 ? LucideIcons.trendingDown300 : LucideIcons.trendingUp300,
      tone: v < 0 ? RpTone.loss : RpTone.brand,
      delta: prev == null ? null : rpDelta(v, of(prev)),
    );
  }

  /// سطر الحساب تحت البطاقة الكبرى — الصيغة الحاليّة نفسها (مفاتيح الترجمة نفسها). [cash]: الصيغة النقديّة بأرقامها.
  static String heroNote(FinanceKPIs k, {bool mergedRule = false, bool cash = false}) {
    if (cash && costKnown(k)) return cashNote(k);
    final cost = Sees.prices ? k.packageCost : null; // «ما يراه الموظّف»: الكلفة مخفيّة ⇒ صيغة الصافي
    if (cost == null || k.profitAfterCost == null) {
      // «الحوالات» (٢٦ نوفمبر — كالموقع): البطاقة صارت «المال المستلم» (بلا الحوالة لم تُسحب) والصافي كما هو ⇒ يسمّي ما فيه
      // «إضافة الدين» اليدويّة لا تُطرح (قرار المالك ١٨ ديسمبر — كالموقع): ذمّةٌ لا نقدٌ خارج
      return tl('{0} − المصاريف{1}', [k.cashByVia != null ? tl('نقد + حوالات') : tl('الإيراد النقدي'), k.hasGoods ? tl(' − كلفة المواد') : '']) +
          creditFeeLine(k) +
          quickDiscountLine(k);
    }
    // «الخصم السريع»: سطره بكلّ الصيغ (النقد، الكلفة، و«كل الشركات» بمجموعها) — خارج الأرقام أعلاه أصلاً
    if (mergedRule) return 'merged.finance_profit_rule'.tr() + quickDiscountLine(k);
    final base = (!k.hasGoods
            ? 'reports.profit_after_cost_formula'
            : k.goodsLossSum != 0
                ? 'reports.profit_after_cost_formula_goods_loss'
                : 'reports.profit_after_cost_formula_goods')
        .tr(namedArgs: {
      'sales': formatIQD(k.salesSum),
      'expenses': formatIQD(k.expensesSum),
      'cost': formatIQD(cost.sum),
      'goods': '${k.goodsProfitSum < 0 ? '-' : ''}${formatIQD(k.goodsProfitSum)}',
      'loss': '${k.goodsLossSum < 0 ? '-' : ''}${formatIQD(k.goodsLossSum)}',
    });
    return base + (k.creditCompSum > 0 ? tl(' − تعويضات {0}', [formatIQD(k.creditCompSum)]) : '') + creditFeeLine(k) + quickDiscountLine(k);
  }

  /// «احسب كلفة الباقات» مطفأ (١٨ ديسمبر): ما يصنع [FinanceKPIs.netCash] حرفاً بأرقامه — المستلم − المصاريف − كلفة المواد
  /// المباعة − التالف (كلّ حدٍّ صفرٍ لا يُكتب)؛ الكلفة لا تُطرح وبطاقتها تبقى للعلم، و«إضافة الدين» اليدويّة لا تُطرح أصلاً.
  static String cashNote(FinanceKPIs k) {
    String sm(num v) => v < 0 ? iso('-${formatIQD(v)}') : formatIQD(v); // السالب معزولاً داخل الجملة
    final parts = <String>[
      tl('{0} {1}', [k.cashByVia != null ? tl('نقد + حوالات') : tl('المال المستلم'), sm(k.totalCashRevenue)]),
      tl('المصاريف {0}', [sm(k.expensesSum)]),
      if (k.goodsCostSum != 0) tl('كلفة المواد {0}', [sm(k.goodsCostSum)]),
      if (k.goodsLossSum != 0) tl('التالف والمعطّل {0}', [sm(k.goodsLossSum)]),
    ];
    return parts.join(' − ') + creditFeeLine(k) + quickDiscountLine(k);
  }

  /// «الخصم السريع» (٢٠ ديسمبر): خارج المبيعات أصلاً (المسجَّل هو المقبوض) — سطرٌ يسمّيه بصيغة التقرير، لا يُطرح من شيء.
  static String quickDiscountLine(FinanceKPIs k) {
    if (k.quickDiscountSum <= 0 || !Sees.prices) return ''; // «ما يراه الموظّف»: الخصم من السعر المخفيّ
    final n = k.quickDiscountCount;
    return n > 0
        ? tl(' • خصومات سريعة {0} (على {1}، خارج المبيعات)', [
            formatIQD(k.quickDiscountSum),
            switch (n) {
              1 => tl('تفعيلٍ واحد'),
              2 => tl('تفعيلين'),
              <= 10 => tl('{0} تفعيلات', [n]),
              _ => tl('{0} تفعيلاً', [n]),
            },
          ])
        : tl(' • خصومات سريعة {0} (خارج المبيعات)', [formatIQD(k.quickDiscountSum)]);
  }

  /// «زيادة الآجل» (٩ ديسمبر): داخل المبيعات (والديون الجديدة حتى تُحصَّل) أصلاً — سطرٌ يسمّيها بصيغة التقرير، لا يُضاف لشيء.
  static String creditFeeLine(FinanceKPIs k) {
    if (k.creditFeeSum <= 0 || !Sees.prices) return ''; // «ما يراه الموظّف»: الأرباح من السعر المخفيّ
    final n = k.creditFeeCount;
    return n > 0
        ? tl(' • منها أرباح الآجل {0} (زيادة الآجل على {1})', [
            formatIQD(k.creditFeeSum),
            switch (n) {
              1 => tl('تفعيلٍ واحد'),
              2 => tl('تفعيلين'),
              <= 10 => tl('{0} تفعيلات', [n]),
              _ => tl('{0} تفعيلاً', [n]),
            },
          ])
        : tl(' • منها أرباح الآجل {0}', [formatIQD(k.creditFeeSum)]);
  }

  /// تنبيهات الكلفة (ناقصة، تقديريّة، أو لا تُحسب تحت فلتر النوع) — كالشاشة الحاليّة. [cash]: الكلفة لا تُطرح ⇒ لا تنبيه لها.
  static List<String> heroNotes(FinanceKPIs k, {bool costNeedsAllTypes = false, bool cash = false}) {
    final cost = k.packageCost;
    if (!Sees.prices) return const []; // «ما يراه الموظّف»: تنبيهات كلفةٍ مخفيّة
    if (cash && costKnown(k)) return const [];
    return [
      if (cost != null && cost.missingRows > 0)
        'reports.package_cost_missing'.tr(namedArgs: {'missing': '${cost.missingRows}', 'rows': '${cost.rows}'}),
      if (cost != null && cost.hasEstimates)
        cost.estimatedRows > 0
            ? 'reports.package_cost_estimated'.tr(namedArgs: {'count': '${cost.estimatedRows}'})
            : 'reports.package_cost_estimated_some'.tr(),
      if (cost == null && costNeedsAllTypes) 'reports.package_cost_needs_all_types'.tr(),
    ];
  }

  /// البطاقات بعمودين — ما يُعرض اليوم نفسه بالترتيب، والمشروطة حين يوجد ما تعرضه.
  static List<RpKpi> kpis(FinanceKPIs k, FinanceKPIs? prev, {bool cash = false}) {
    double? d(num Function(FinanceKPIs) f) => prev == null ? null : rpDelta(f(k), f(prev));
    RpKpi m(String id, String label, num Function(FinanceKPIs) f, dynamic icon, RpTone tone, {bool upIsGood = true, String? hint}) =>
        RpKpi(id: id, label: label, value: f(k), icon: icon, tone: tone, delta: d(f), upIsGood: upIsGood, hint: hint);
    final cost = k.packageCost;
    final inHand = cashInHandOf(k.totalCashRevenue, k.cashByVia, k.tw);
    String sm(num v) => v < 0 ? iso('-${formatIQD(v)}') : formatIQD(v); // السالب معزولاً: الناقص يسار الرقم داخل الجملة
    return [
      if (inHand != null)
        // «الحوالات» (٢٦ نوفمبر — المالك: «… ماينحسبن بالمال المستلم … الى ان يسحبهن … يلا ينزلن»؛ كالموقع): ما بيدك = الكاش + ما
        // سحبته للصندوق بالفترة؛ الحوالة لم تُسحب بسطرٍ تحته لا داخله. بلا فرقٍ عن السابقة (تلك بلا السحب).
        RpKpi(
          id: FinanceKpiIds.cash,
          label: tl('المال المستلم'),
          value: inHand.inHand,
          icon: LucideIcons.wallet300,
          tone: RpTone.money,
          hint: [
            tl('كاش {0}', [sm(inHand.cash)]),
            if (inHand.withdrawn != 0) tl('سُحب من الحوالات {0}', [sm(inHand.withdrawn)]),
            if (inHand.pending != 0) tl('بالحوالات لم تُسحب {0}', [sm(inHand.pending)]),
          ].join(' • '),
        )
      else
        m(FinanceKpiIds.cash, tl('الإيراد النقدي'), (x) => x.totalCashRevenue, LucideIcons.wallet300, RpTone.money),
      m(FinanceKpiIds.activateCash, tl('تفعيل نقدي'), (x) => x.activateCashSum, LucideIcons.zap300, RpTone.money),
      // المقدّم نقداً داخلٌ في «تسديد الديون» عند الخادم — يُفصل عنه بسطره (١٧ نوفمبر).
      m(FinanceKpiIds.debtPay, tl('تسديد الديون'), (x) => x.totalDebtPayments - x.creditCashSum, LucideIcons.banknote300, RpTone.money),
      // «ما يراه الموظّف» (٢٣ نوفمبر): الديون الجديدة مخفيّةٌ عن الموظّف — «تسديد الديون» يبقى (نقدٌ مستلَم، بكلمة المالك)
      if (Sees.debts) ...[
        m(FinanceKpiIds.activateNonCash, tl('تفعيل بالدين'), (x) => x.activateNonCashSum, LucideIcons.creditCard300, RpTone.debt,
            upIsGood: false),
        // اليدويّة وحدها — البيع على الدين ثمن مادّة لا منحة ([FinanceKPIs.manualDebtAddSum]).
        m(FinanceKpiIds.debtAdd, tl('إضافة دين'), (x) => x.manualDebtAddSum, LucideIcons.plus300, RpTone.debt, upIsGood: false),
      ],
      m(FinanceKpiIds.expenses, tl('المصاريف'), (x) => x.expensesSum, LucideIcons.receipt300, RpTone.loss, upIsGood: false),
      if (k.creditCashSum > 0) m(FinanceKpiIds.creditCash, tl('رصيد مقدّم (نقداً)'), (x) => x.creditCashSum, LucideIcons.coins300, RpTone.money),
      if (k.creditCompSum > 0)
        m(FinanceKpiIds.creditComp, tl('تعويضات بلا نقد'), (x) => x.creditCompSum, LucideIcons.gift300, RpTone.neutral, upIsGood: false),
      if (k.hasGoods) ...[
        m(FinanceKpiIds.goodsRevenue, 'reports.goods_revenue'.tr(), (x) => x.goodsRevenueSum, LucideIcons.shoppingCart300, RpTone.money),
        m(FinanceKpiIds.goodsProfit, 'reports.goods_profit'.tr(), (x) => x.goodsProfitSum, LucideIcons.trendingUp300,
            k.goodsProfitSum < 0 ? RpTone.loss : RpTone.money),
        if (k.goodsLossCount > 0)
          m(FinanceKpiIds.goodsLoss, 'reports.goods_loss'.tr(), (x) => x.goodsLossSum.abs(), LucideIcons.packageX300, RpTone.loss,
              upIsGood: false),
      ],
      if (cost != null && Sees.prices) // «ما يراه الموظّف»: كلفة الباقات مخفيّة
        m(FinanceKpiIds.packageCost, 'reports.package_cost'.tr(), (x) => x.packageCost?.sum ?? 0, LucideIcons.package300, RpTone.loss,
            upIsGood: false,
            // «احسب كلفة الباقات» مطفأ: البطاقة للعلم وحده
            hint: cash && costKnown(k) ? tl('لا تُطرح من الصافي') : null),
      // «حركات الموظف» (١٣ نوفمبر) — للعرض: رواتبهم داخلةٌ أصلاً في المصاريف، والسلف ليست مصروفاً.
      if (k.hasEmployeeMoves && k.empSalariesSum > 0)
        m(FinanceKpiIds.salaries, tl('منها رواتب ومكافآت'), (x) => x.empSalariesSum, LucideIcons.users300, RpTone.loss, upIsGood: false),
      // «رواتب من مالك الخاص» (١٣ ديسمبر — المالك: «الرواتب من جيبي تطلع من التقرير وتبين بسطر»): صافي كشوفٍ دفعها المدير من ماله —
      // خارج المصاريف والصافي (الخادم أخرجها) — بطاقةٌ للعلم حين يوجد منها شيءٌ بالفترة وحده، ولو بلا قسم الموظّفين؛ بلا فرقٍ عن السابقة
      // ولا حركاتٍ تُفتح (ليست من أرقام الصفحة — [FinanceView.tappable]).
      if (k.ownSalariesSum > 0)
        RpKpi(
          id: FinanceKpiIds.salariesOwn,
          label: tl('رواتب من مالك الخاص'),
          value: k.ownSalariesSum,
          icon: LucideIcons.wallet300,
          tone: RpTone.neutral,
          hint: tl('خارج المصاريف والصافي'),
        ),
      // «مصاريف من مالك الخاص» (١٩ ديسمبر — «من وين انسحبت الفلوس؟»): صرفيّاتٌ دفعها المدير من ماله — خارج المصاريف والصافي
      // كالرواتب أعلاه، للعلم وحده (لا تُفتح — [FinanceView.tappable]).
      if (k.ownExpensesSum > 0)
        RpKpi(
          id: FinanceKpiIds.expensesOwn,
          label: tl('مصاريف من مالك الخاص'),
          value: k.ownExpensesSum,
          icon: LucideIcons.wallet300,
          tone: RpTone.neutral,
          hint: tl('خارج المصاريف والصافي'),
        ),
      if (k.showEmployeeReceivable)
        m(FinanceKpiIds.empOutstanding, tl('سلف وقروض الموظفين'), (x) => x.empOutstanding, LucideIcons.handCoins300, RpTone.debt,
            upIsGood: false),
    ];
  }

  /// أيّ البطاقات تُفتح بحركاتها — «رواتب من مالك الخاص» للعلم وحده (حركاتها خارج التقرير).
  static bool tappable(RpKpi k) => k.id != FinanceKpiIds.salariesOwn && k.id != FinanceKpiIds.expensesOwn;

  /// الأعداد بصفٍّ واحد.
  static List<RpKpi> counts(FinanceKPIs k) => [
        RpKpi(label: tl('تفعيل'), value: k.activationsCount, icon: LucideIcons.zap300, tone: RpTone.brand, isCount: true),
        RpKpi(label: tl('تمديد'), value: k.extendCount, icon: LucideIcons.repeat300, tone: RpTone.info, isCount: true),
        RpKpi(label: tl('صرفيّة'), value: k.expensesCount, icon: LucideIcons.receipt300, tone: RpTone.loss, isCount: true),
      ];

  /// حركات بطاقةٍ لُمست — ما يصنع رقمها من السطور المعروضة.
  static bool Function(FinanceLog) drill(String id) {
    bool t(FinanceLog l, String type) => FinanceLogs.matchesType(l, type);
    String at(FinanceLog l) => l.actionType.toUpperCase().trim();
    switch (id) {
      case FinanceKpiIds.cash:
        return (l) => FinanceLogs.cashOf(l) != 0;
      case FinanceKpiIds.activateCash:
        return (l) => t(l, 'SUBSCRIBER_ACTIVATE_CASH');
      case FinanceKpiIds.debtPay:
        return (l) => const {'DEBT_PAY', 'BALANCE_DEDUCT', 'PAYMENT_ADD'}.contains(at(l));
      case FinanceKpiIds.activateNonCash:
        return (l) => t(l, 'SUBSCRIBER_ACTIVATE_NON_CASH');
      case FinanceKpiIds.debtAdd:
        return (l) => at(l) == 'BALANCE_ADD' && !l.isCredit && !l.isSaleDebtLine;
      case FinanceKpiIds.expenses:
      case FinanceKpiIds.salaries:
        return (l) => t(l, 'ADMIN_EXPENSE');
      // «رواتب من مالك الخاص» (١٣ ديسمبر): خارج التقرير — لا سطور لها فيه (والبطاقة لا تُفتح أصلاً: [FinanceView.tappable])
      case FinanceKpiIds.salariesOwn:
      case FinanceKpiIds.expensesOwn:
        return (l) => false;
      case FinanceKpiIds.creditCash:
        return (l) => at(l) == 'BALANCE_ADD' && l.isCredit && l.creditKind == 'cash';
      case FinanceKpiIds.creditComp:
        return (l) => at(l) == 'BALANCE_ADD' && l.isCredit && l.creditKind == 'comp';
      case FinanceKpiIds.goodsRevenue:
      case FinanceKpiIds.goodsProfit:
      case FinanceKpiIds.goodsLoss:
        return (l) => l.isSale || l.isSaleDebtLine;
      case FinanceKpiIds.packageCost:
        return (l) => l.packageCost != null || l.packageCostUnknown;
      default:
        return (_) => true;
    }
  }

  static DateTime? timeOf(FinanceLog l) => parseServerUtc(l.createdAt);
  static bool _dateOnly(String s) => RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s.trim());

  /// سطر حركةٍ بلون عائلته وأيقونتها.
  static RpRow row(FinanceLog l, {RpCompany? company, bool showCost = false}) {
    final at = l.actionType.toUpperCase().trim();
    final desc = (l.actionDescription ?? '').trim();
    final isNonCash = desc.contains('غير نقدي');
    late final dynamic icon;
    late final RpTone tone;
    var negative = false;
    if (at == 'SUBSCRIBER_ACTIVATE' || (at == 'SUBSCRIBER_ADD' && desc.contains('تفعيل'))) {
      icon = isNonCash ? LucideIcons.creditCard300 : LucideIcons.zap300;
      tone = isNonCash ? RpTone.debt : RpTone.money;
    } else if (at == 'SUBSCRIBER_EXTEND') {
      icon = LucideIcons.repeat300;
      tone = isNonCash ? RpTone.debt : RpTone.brand;
    } else if (at == 'DEBT_PAY' || at == 'BALANCE_DEDUCT' || at == 'PAYMENT_ADD') {
      icon = LucideIcons.banknote300;
      tone = RpTone.money;
    } else if (at == 'BALANCE_ADD' && l.isCredit) {
      icon = l.creditKind == 'comp' ? LucideIcons.gift300 : LucideIcons.coins300;
      tone = l.creditKind == 'cash' ? RpTone.money : RpTone.neutral;
    } else if (at == 'BALANCE_ADD') {
      icon = LucideIcons.plus300;
      tone = RpTone.debt;
    } else if (at == 'ADMIN_EXPENSE' || at == 'EXPENSE_ADD') {
      icon = LucideIcons.receipt300;
      tone = RpTone.loss;
      negative = true;
    } else if (l.isSale) {
      icon = LucideIcons.shoppingCart300;
      tone = RpTone.money;
    } else {
      icon = LucideIcons.activity300;
      tone = RpTone.neutral;
    }
    final label = arabicActionLabel(l.actionType, desc);
    final actor = (l.actingEmployeeFullName ?? '').trim().isNotEmpty ? l.actingEmployeeFullName!.trim() : (l.adminUsername ?? '').trim();
    // «ما يراه الموظّف»: اليوزر مخفيّ ⇒ الاسم وحده (والوصف بلا اليوزر)
    final name = Sees.usernames
        ? [l.userFullName, l.targetName, l.userUsername].firstWhere((s) => (s ?? '').trim().isNotEmpty, orElse: () => null)
        : ((l.userFullName ?? '').trim().isEmpty ? null : l.userFullName!.trim());
    final head = rpHideUser(desc.isNotEmpty ? desc : label, l.userUsername ?? l.targetName);
    // «العربي ومن ثم اليوزر» (٢٣ نوفمبر): اليوزر بعد الاسم ما لم يحمله الوصف أصلاً
    final user = rpUserAfterName(title: name ?? label, username: l.userUsername ?? l.targetName, detail: head);
    final detail = [
      head,
      if (user != null) user,
      if (actor.isNotEmpty) actor,
    ].join(' · ');
    final t = timeOf(l);
    return RpRow(
      icon: icon,
      tone: tone,
      title: name ?? label,
      detail: detail,
      amount: l.amount.abs(),
      negative: negative && l.amount != 0,
      time: t == null || _dateOnly(l.createdAt) ? '' : clock12Ar(t),
      company: company,
      // «ما يراه الموظّف»: الكلفة مخفيّة — و«زيادة الآجل» سطرها تحت المبلغ (يشملها)
      cost: joinNotes([
        showCost && Sees.prices ? FinanceLogs.costLine(l) : null,
        creditFeeNote(creditFeeOfDesc(desc)),
        QuickDiscount.note(QuickDiscount.ofDesc(desc)), // «الخصم السريع»: سطره تحت المبلغ (المبلغ بعده)
      ]),
      balanceAfter: l.balanceAfter,
    );
  }

  /// الحركات مجمّعةً باليوم (بتوقيت الجهاز = بغداد)، الأحدث أوّلاً، و[limit] سطراً أوّلاً — ومجموع كلّ يوم = ما دخل نقداً.
  static List<RpDay> days(List<FinanceLog> logs, {RpCompany? Function(FinanceLog)? companyOf, bool showCost = false, int? limit}) {
    final byDay = <String, List<FinanceLog>>{};
    final order = <String>[];
    for (final l in logs) {
      final t = timeOf(l);
      final key = t == null ? '' : iqDateOf(t);
      if (!byDay.containsKey(key)) order.add(key);
      (byDay[key] ??= []).add(l);
    }
    final out = <RpDay>[];
    var left = limit ?? 1 << 30;
    for (final k in order) {
      if (left <= 0) break;
      final all = byDay[k]!;
      final shown = all.take(left).toList();
      left -= shown.length;
      out.add(RpDay(
        date: k.isEmpty ? tl('بلا تاريخ') : k,
        count: all.length,
        sum: all.fold<num>(0, (a, l) => a + FinanceLogs.cashOf(l)),
        rows: [for (final l in shown) row(l, company: companyOf?.call(l), showCost: showCost)],
      ));
    }
    return out;
  }

  /// بحث السطور: اسم المشترك أو يوزره أو الهدف أو الوصف (الأرقام بأيّ صيغة).
  static List<FinanceLog> search(List<FinanceLog> logs, String q) {
    final needle = (normalizeDigits(q) ?? '').trim().toLowerCase();
    if (needle.isEmpty) return logs;
    bool hit(String? s) => (normalizeDigits(s) ?? '').toLowerCase().contains(needle);
    return logs
        .where((l) => hit(l.userFullName) || hit(l.userUsername) || hit(l.targetName) || hit(l.actionDescription))
        .toList();
  }

  /// السطور مقطوعة عند سقف الخادم (1000) أو قال إنّ السجلّ ناقص — ما يُحسب منها لا يمثّل الفترة كلّها.
  static bool truncated(FinanceReport r) =>
      r.unavailableParts.contains('recent_logs') || r.recentLogs.length >= PackageCostKpis.recentLogsServerCap;

  /// «يوماً بيوم» من سلسلة الخادم: أيّامٌ متّصلة (اليوم بلا حركة صفر)، وما زاد عن شهرين يُجمع شهراً شهراً.
  static List<RpTrendPoint> trend(List<FinanceDayRow> series, RpRange range) {
    if (range.days < 2) return const [];
    final byDay = {for (final r in series) iqDateOf(r.day): r};
    if (range.days <= 62) {
      final out = <RpTrendPoint>[];
      for (var i = 0; i < range.days; i++) {
        final d = DateTime(range.from.year, range.from.month, range.from.day + i);
        final r = byDay[iqDateOf(d)];
        out.add(RpTrendPoint(d.day, r?.revenue ?? 0, r?.debt ?? 0));
      }
      return out;
    }
    final byMonth = <int, (num, num)>{};
    for (final r in series) {
      final k = r.day.year * 12 + r.day.month;
      final p = byMonth[k] ?? (0, 0);
      byMonth[k] = (p.$1 + r.revenue, p.$2 + (r.debt ?? 0));
    }
    final out = <RpTrendPoint>[];
    for (var k = range.from.year * 12 + range.from.month; k <= range.to.year * 12 + range.to.month; k++) {
      final m = (k - 1) % 12 + 1;
      final p = byMonth[k] ?? (0, 0);
      out.add(RpTrendPoint(m, p.$1, p.$2));
    }
    return out;
  }
}
