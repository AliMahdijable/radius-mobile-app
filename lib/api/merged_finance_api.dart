import 'dart:collection';

import '../models/merged_company.dart';
import '../services/merged_mode.dart';
import 'archive_info.dart';
import 'company_route.dart';
import 'merged_dashboard_api.dart';
import 'reports_api.dart';
import 'transfer_pay_api.dart' show CashByViaData, FinanceTwData, TwViaSum;

/// تقرير شركةٍ واحدة في «كل الشركات» — أو سبب خروجها من المجموع.
class MergedFinancePart {
  const MergedFinancePart({required this.company, this.report, this.reason});

  final MergedCompany company;

  /// تقريرها كما وصل (null: تعذّر).
  final FinanceReport? report;

  /// سبب خروجها من المجموع (null: داخله).
  final String? reason;

  bool get included => report != null && reason == null;
}

/// فلاتر شركةٍ واحدة في التقرير الموحّد — null في كلٍّ منها = بلا ذلك الفلتر.
class FinanceCompanyFilter {
  const FinanceCompanyFilter({this.userIds, this.userManager, this.employeeId, this.employeeIds, this.strictTypes, this.strictPackages, this.pay});

  /// «طريقة الدفع» (٢٤ نوفمبر) — شركةٌ لم يطبّقه خادمها تُسمّى خارج الأرقام ([PayKinds.unsupported]).
  final List<String>? pay;

  /// فلتر النوع بالوضع الصارم — كلّ شركةٍ بعلامة ردّها ([FinanceReport.typeFilter]).
  final List<String>? strictTypes;

  /// فلتر الباقة بالوضع الصارم — أسماء باقات هذه الشركة كما يطلبها خادمها.
  final List<String>? strictPackages;

  /// مدراءٌ اختارهم (مع فرعيّيهم حين يُطلب) — بدل «مديرها وحده».
  final List<String>? userIds;

  /// يوزر مدير المشترك (الخادم يسأل بواحد).
  final String? userManager;
  final int? employeeId;

  /// موظّفون اختارهم (اثنان فأكثر ⇒ employee_ids — [employeeFilterHonored]).
  final List<int>? employeeIds;

  bool get isEmpty =>
      (userIds == null || userIds!.isEmpty) && userManager == null && employeeId == null && (employeeIds == null || employeeIds!.isEmpty);
}

/// التقارير ومجموعها.
class MergedFinanceResult {
  const MergedFinanceResult({required this.parts, required this.report, required this.logCompany});

  final List<MergedFinancePart> parts;

  /// التقرير المجموع (أرقامٌ مجموعة + حركات الشركات معاً + أرشيفها) — null: لم تدخل شركةٌ واحدة.
  final FinanceReport? report;

  /// شركة كلّ حركة (بهويّة الحركة نفسها).
  final Map<FinanceLog, String> logCompany;

  List<MergedFinancePart> get included => parts.where((p) => p.included).toList();

  /// «الاسم: السبب» لكلّ شركةٍ خارج المجموع.
  List<String> get excluded => [
        for (final p in parts)
          if (!p.included) '${p.company.name}: ${p.reason ?? 'تعذّر جلب تقريرها'}',
      ];

  /// شركاتٌ داخل المجموع سجلّ حركاتها ناقص (recent_logs) — الأرقام سليمة.
  List<String> get logsPartial => [
        for (final p in parts)
          if (p.included && p.report!.unavailableParts.contains('recent_logs')) p.company.name,
      ];

  /// المجموع خليطٌ من قاعدتين: شركةٌ تُطرح من صافيها كلفة الباقات وأخرى بلاها (سوبرنت).
  bool get mixedProfitRules {
    final inc = included;
    return inc.any((p) => p.report!.kpis.packageCost != null) && inc.any((p) => p.report!.kpis.packageCost == null);
  }

  MergedFinancePart? partOf(String key) {
    for (final p in parts) {
      if (p.company.key == key) return p;
    }
    return null;
  }
}

/// «كل الشركات» — التقرير الماليّ (٢١ أكتوبر، المالك: «حتى التقارير المالية»): تقريرٌ لكلّ شركة من معالجها نفسه
/// (GET /api/reports/finance موجَّهاً، user_ids = مديرها وحده كما يطلبه الوضع العاديّ لشركته — scope_helper)، يُحسب بقاعدة
/// شركته، ثمّ يُجمع كالويب (client-v2 pages/reports/financial-figures.ts sumFigures/financeMoneyGap): الدينار وحده يُجمع؛
/// تقريرٌ تعذّر أو جزءُ مالٍ تعذّر يُسمّى ولا يُجمع صفراً؛ الصافي مجموع صافي كلّ شركةٍ بقاعدتها (سوبرنت بلا كلفة الباقات)؛
/// وربطان للمدير نفسه تقريرٌ واحد (countable).
class MergedFinanceApi {
  MergedFinanceApi._();

  /// تقرير شركةٍ واحدة موجَّهاً — طلب الشاشة العاديّة نفسه لشركتها. [filter] (التقرير الموحّد، ٢٢ نوفمبر): مدراؤها المختارون
  /// ومدير المشترك وموظّفها — كلّ شركةٍ بفلاترها هي؛ بلاه مديرها وحده كما كان. [recentLimit] ١ لطلب المقارنة (الأرقام وحدها).
  static Future<({bool ok, FinanceReport? data, String? error})> one(
    MergedCompany c, {
    DateTime? from,
    DateTime? to,
    bool includeArchived = false,
    FinanceCompanyFilter? filter,
    int recentLimit = 2000,
  }) =>
      CompanyRoute.run(
        c.key,
        () => ReportsApi.finance(
          from: from,
          to: to,
          userIds: (filter?.userIds?.isNotEmpty ?? false) ? filter!.userIds : [c.adminId],
          userManager: filter?.userManager,
          employeeId: filter?.employeeId,
          employeeIds: filter?.employeeIds,
          recentLimit: recentLimit,
          includeArchived: includeArchived,
          withPackageCost: isCostBearingAdminId(c.adminId),
          strictTypes: filter?.strictTypes,
          strictPackages: filter?.strictPackages,
          pay: filter?.pay,
        ),
      );

  /// سبب خروج تقريرٍ وصل من المجموع (null: يدخل).
  static String? gapReason(MergedCompany c, FinanceReport r) {
    switch (r.moneyGap) {
      case 'reply':
        return 'تعذّر تقريرها الآن';
      case 'activations':
        return 'تعذّرت قراءة تفعيلاتها';
      case 'expenses':
        return 'تعذّرت قراءة مصاريفها';
      case 'other':
        return 'تعذّرت قراءة جزءٍ من أرقامها';
    }
    if (c.currency != 'IQD') return c.currency ?? 'عملةٌ غير معروفة';
    return null;
  }

  static Future<MergedFinanceResult> load({DateTime? from, DateTime? to, bool includeArchived = false}) async {
    final cs = MergedDashboardApi.countable();
    // «كل الصفحات»: صفحةٌ لا يملك فيها الموظّف reports.financial ⇒ لا يُطلب تقريرها، وتُسمّى خارج المجموع
    bool denied(MergedCompany c) => MergedMode.pagePerm(c.key, 'reports.financial') == false;
    final res = await Future.wait([
      for (final c in cs)
        denied(c)
            ? Future.value((ok: false, data: null, error: MergedMode.noAccess('تقريرها')))
            : one(c, from: from, to: to, includeArchived: includeArchived),
    ]);
    final parts = <MergedFinancePart>[
      for (var i = 0; i < cs.length; i++)
        if (!res[i].ok || res[i].data == null)
          MergedFinancePart(company: cs[i], reason: res[i].error ?? 'تعذّر جلب تقريرها')
        else
          MergedFinancePart(company: cs[i], report: res[i].data, reason: gapReason(cs[i], res[i].data!)),
    ];
    return combine(parts);
  }

  /// المجموع من تقارير الشركات (منفصلةٌ للاختبار).
  static MergedFinanceResult combine(List<MergedFinancePart> parts) {
    final inc = parts.where((p) => p.included).toList();
    final logCompany = LinkedHashMap<FinanceLog, String>.identity();
    final tagged = <({FinanceLog log, int order, int at})>[];
    var order = 0;
    for (final p in parts) {
      // حركات الشركة الخارجة من المجموع لا تُعرض تحته (أرقامها مجهولة)
      if (!p.included) continue;
      for (final l in p.report!.recentLogs) {
        logCompany[l] = p.company.key;
        tagged.add((log: l, order: order++, at: _ms(l.createdAt)));
      }
    }
    // الأحدث أوّلاً — والتعادل بترتيب الشركات ثمّ ترتيب الخادم (فرزٌ ثابت)
    tagged.sort((a, b) => a.at != b.at ? b.at.compareTo(a.at) : a.order.compareTo(b.order));
    final report = inc.isEmpty
        ? null
        : FinanceReport(
            kpis: sumKpis([for (final p in inc) p.report!.kpis]),
            recentLogs: [for (final t in tagged) t.log],
            archive: mergeArchive([for (final p in inc) p.report!.archive]),
            unavailableParts: [
              if (inc.any((p) => p.report!.unavailableParts.contains('recent_logs'))) 'recent_logs',
            ],
          );
    return MergedFinanceResult(parts: parts, report: report, logCompany: logCompany);
  }

  static int _ms(String v) {
    final t = v.trim();
    if (t.isEmpty) return 0;
    return (DateTime.tryParse(t) ?? DateTime.tryParse(t.replaceFirst(' ', 'T')))?.millisecondsSinceEpoch ?? 0;
  }

  /// مجموع أرقام عدّة شركات: كلّ رقمٍ يُجمع كما هو؛ الكلفة كلفة من تُطرح عنده وحده؛ والصافي بعد الكلفة مجموع صافي كلّ
  /// شركةٍ بقاعدتها — من بلا كلفة صافيه النقديّ (الشاشة نفسها لشركته وحدها). قائمةٌ فارغة ⇒ أصفار.
  ///
  /// «الحوالات» ([transfers]، ٢١ ديسمبر — المالك: «كملهن»): «المستلم حسب الطريقة» وما سُحب ورصيد الطرق يُجمعان بقاعدة كلّ شركة
  /// ([mergeCashByVia]، [mergeTw]) — فـ«المال المستلم» = مجموع ما بيد كلّ شركة، والحوالة التي لم تُسحب خارجه كصفحة الشركة. كانا
  /// يسقطان ⇒ «الإيراد النقدي» والحوالات داخله. false: أرقامٌ حُسبت من السطور (فلتر النوع بلا الخادم الصارم) — لا تقسيم فيها، كالشركة الواحدة.
  static FinanceKPIs sumKpis(List<FinanceKPIs> ks, {bool transfers = true}) {
    num n(num Function(FinanceKPIs k) f) => ks.fold<num>(0, (a, k) => a + f(k));
    int i(int Function(FinanceKPIs k) f) => ks.fold<int>(0, (a, k) => a + f(k));
    final costs = [
      for (final k in ks)
        if (k.packageCost != null) k.packageCost!,
    ];
    final cost = costs.isEmpty
        ? null
        : PackageCostKpis(
            sum: costs.fold<num>(0, (a, c) => a + c.sum),
            rows: costs.fold<int>(0, (a, c) => a + c.rows),
            knownRows: costs.fold<int>(0, (a, c) => a + c.knownRows),
            estimatedRows: costs.fold<int>(0, (a, c) => a + c.estimatedRows),
            hasEstimates: costs.any((c) => c.hasEstimates),
          );
    return FinanceKPIs(
      paymentsSum: n((k) => k.paymentsSum),
      debtPaySum: n((k) => k.debtPaySum),
      balanceDeductSum: n((k) => k.balanceDeductSum),
      activateCashSum: n((k) => k.activateCashSum),
      balanceAddSum: n((k) => k.balanceAddSum),
      activateNonCashSum: n((k) => k.activateNonCashSum),
      expensesSum: n((k) => k.expensesSum),
      expensesCount: i((k) => k.expensesCount),
      managerDebtsOutstanding: n((k) => k.managerDebtsOutstanding),
      activationsCount: i((k) => k.activationsCount),
      extendCount: i((k) => k.extendCount),
      packageCost: cost,
      partialUnpaidFromLogs: n((k) => k.partialUnpaidFromLogs),
      profitAfterCostOverride: cost == null ? null : n((k) => k.profitAfterCost ?? k.netCash),
      // الصافي النقديّ مجموع صافي كلّ شركة (لا قصٌّ على المجموع) — يطابق صفّ «حسب الشركة» والموقع
      netCashOverride: n((k) => k.netCash),
      goodsCashSum: n((k) => k.goodsCashSum),
      goodsRevenueSum: n((k) => k.goodsRevenueSum),
      goodsCostSum: n((k) => k.goodsCostSum),
      goodsProfitSum: n((k) => k.goodsProfitSum),
      goodsDebtSum: n((k) => k.goodsDebtSum),
      goodsCount: i((k) => k.goodsCount),
      goodsLossSum: n((k) => k.goodsLossSum),
      goodsLossCount: i((k) => k.goodsLossCount),
      // «حركات الموظف»: للعرض — تُجمع كما هي (شركةٌ بلا القسم أصفار)
      hasEmployeeMoves: ks.any((k) => k.hasEmployeeMoves),
      empSalariesSum: n((k) => k.empSalariesSum),
      ownSalariesSum: n((k) => k.ownSalariesSum),
      ownSalariesCount: n((k) => k.ownSalariesCount).toInt(),
      ownExpensesSum: n((k) => k.ownExpensesSum),
      ownExpensesCount: n((k) => k.ownExpensesCount).toInt(),
      empGivenSum: n((k) => k.empGivenSum),
      empBackSum: n((k) => k.empBackSum),
      empOutstanding: n((k) => k.empOutstanding),
      // «إضافة رصيد» (١٧ نوفمبر): تُجمع كما هي (شركةٌ بلا رصيد أصفار)
      creditCashSum: n((k) => k.creditCashSum),
      creditCompSum: n((k) => k.creditCompSum),
      // «زيادة الآجل»: للعرض — تُجمع كما هي (شركةٌ بلا زيادة أو بخادمٍ أقدم أصفار)
      creditFeeSum: n((k) => k.creditFeeSum),
      creditFeeCount: i((k) => k.creditFeeCount),
      // «الخصم السريع»: للعرض — يُجمع كما هو (شركةٌ بلا خصمٍ أو بخادمٍ أقدم أصفار)
      quickDiscountSum: n((k) => k.quickDiscountSum),
      quickDiscountCount: i((k) => k.quickDiscountCount),
      // شركةٌ بلا الحقل (خادمٌ أقدم) ⇒ ديْن مبيعاتها المكتملة مكانه — كقاعدة الشركة الواحدة.
      balanceAddSalesSum: ks.any((k) => k.balanceAddSalesSum != null)
          ? n((k) => k.balanceAddSalesSum ?? k.goodsDebtSum)
          : null,
      cashByVia: transfers ? mergeCashByVia(ks) : null,
      tw: transfers ? mergeTw(ks) : null,
    );
  }

  /// «المستلم حسب الطريقة» لعدّة شركات: حوالات كلّ طريقةٍ بمفتاحها مجموعةً (العدد كذلك)، ومجموعها مجموع حوالات كلّ شركة؛ والكاش
  /// = مجموع كاش كلّ شركة — شركةٌ بلا حوالةٍ بالفترة (الخادم لا يرسل التقسيم) نقدُها كلّه كاش. لا حوالة بأيّ شركة ⇒ null (البطاقة
  /// «الإيراد النقدي» كما كانت).
  static CashByViaData? mergeCashByVia(List<FinanceKPIs> ks) {
    if (!ks.any((k) => k.cashByVia != null)) return null;
    final byKey = <String, ({String key, String via, String label, num sum, int count})>{};
    for (final k in ks) {
      for (final t in k.cashByVia?.transfers ?? const <({String key, String via, String label, num sum, int count})>[]) {
        final o = byKey[t.key];
        byKey[t.key] = o == null ? t : (key: o.key, via: o.via, label: o.label, sum: o.sum + t.sum, count: o.count + t.count);
      }
    }
    num tsum(FinanceKPIs k) => k.cashByVia?.transfersSum ?? 0;
    return CashByViaData(
      cash: ks.fold<num>(0, (a, k) => a + k.totalCashRevenue - tsum(k)),
      transfersSum: ks.fold<num>(0, (a, k) => a + tsum(k)),
      transfers: byKey.values.toList(),
    );
  }

  /// ما سُحب للصندوق بالفترة ورصيد كلّ طريقةٍ الآن لعدّة شركات — مجموع كلّ شركةٍ أرسله خادمها (الطريقة بنوعها واسمها). لا شيء ⇒ null.
  static FinanceTwData? mergeTw(List<FinanceKPIs> ks) {
    final tws = [
      for (final k in ks)
        if (k.tw != null) k.tw!,
    ];
    if (tws.isEmpty) return null;
    List<TwViaSum> byVia(List<TwViaSum> Function(FinanceTwData t) of) {
      final m = <String, TwViaSum>{};
      for (final t in tws) {
        for (final x in of(t)) {
          final id = '${x.via}|${x.name ?? ''}';
          final o = m[id];
          m[id] = o == null ? x : (via: o.via, name: o.name, label: o.label, sum: o.sum + x.sum);
        }
      }
      return m.values.toList();
    }

    return FinanceTwData(
      withdrawn: tws.fold<num>(0, (a, t) => a + t.withdrawn),
      withdrawnByVia: byVia((t) => t.withdrawnByVia),
      pendingNow: tws.fold<num>(0, (a, t) => a + t.pendingNow),
      pendingByVia: byVia((t) => t.pendingByVia),
    );
  }

  /// شريط الأرشيف لعدّة شركات — قاعدة الويب (mergeArchiveMeta): مجموع التسويات، ورقم أحدثها قطعاً.
  static ArchiveInfo? mergeArchive(List<ArchiveInfo?> metas) {
    final list = metas.whereType<ArchiveInfo>().toList();
    if (list.isEmpty) return null;
    var settlements = 0;
    DateTime? lastCut;
    int? lastNumber;
    for (final m in list) {
      settlements += m.settlements;
      final cut = m.lastCutAt;
      if (cut != null && (lastCut == null || cut.isAfter(lastCut))) {
        lastCut = cut;
        lastNumber = m.lastNumber;
      }
    }
    return ArchiveInfo(
      hidden: list.any((m) => m.hidden),
      included: list.any((m) => m.included),
      settlements: settlements,
      lastNumber: lastNumber,
      lastCutAt: lastCut,
    );
  }
}
