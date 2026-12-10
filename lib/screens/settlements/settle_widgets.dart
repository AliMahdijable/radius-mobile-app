// `hide TextDirection`: الحزمة تصدّر نوع intl الذي يحجب نوع dart:ui
// المستعمَل في `textDirection` عبر الملفّ.
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/pay_fixes_api.dart';
import '../../api/payment_voids_api.dart';
import '../../api/settlements_api.dart';
import '../../api/transfer_pay_api.dart' show TwCover;
import '../../core/util/ar_date.dart';
import '../../core/util/bidi.dart';
import '../../core/util/format.dart';
import '../../core/util/server_time.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/payment_void_bits.dart';
import '../reports/v2/report_kit.dart';
import 'tw_cover_line.dart';
import '../../services/employee_visibility.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// مبلغٌ بإشارته: `formatIQD` يُسقطها عمداً، والصندوق قد يكون سالباً.
String settleMoney(num n) =>
    '$kCurrencyCode ${n < 0 ? '−' : ''}${formatIQD(n)}';

/// سطر «شراء مواد» بالصندوق: ما خرج لشراء المخزون ناقص ما رجّعه المورّد للصندوق عن مادّةٍ عاطلة —
/// صافيه سالبٌ ⇒ داخلٌ «استرجاع من المورّد».
({String label, String value, bool out}) goodsBoxLine(MoneyCount g) {
  final out = g.sum >= 0;
  return (
    label: (out ? 'settle.goods_purchases' : 'settle.supplier_refund').tr(),
    value: '${out ? '−' : '+'}${formatIQD(g.sum.abs())}',
    out: out,
  );
}

/// سطر «الموظفون» بالصندوق («حركات الموظف»، ١٣ نوفمبر): صافيه سالبٌ ⇒ خرج (سلف وقروض وسحوبات)، موجبٌ ⇒ عاد (تسديد
/// واستقطاع رواتب). القيمة بإشارتها كما تُحسب في المتوقَّع.
({String label, String value, bool out}) employeeBoxLine(MoneyCount m) {
  final out = m.sum < 0;
  return (
    label: (out ? 'settle.emp_out' : m.sum > 0 ? 'settle.emp_in' : 'settle.emp_zero').tr(),
    value: '${out ? '−' : '+'}${formatIQD(m.sum.abs())}',
    out: out,
  );
}

/// سطر «سحب من الحوالات» بالصندوق (٢٣ نوفمبر — «الحوالات»): ما سحبه المدير من رصيد زين كاش/ماستر/أخرى داخل؛ صافيه سالبٌ (إلغاءٌ
/// أكبر) ⇒ خارج. القيمة بإشارتها كما تُحسب في المتوقَّع — كالموقع (lib/settlements.ts twBoxLine).
({String label, String value, bool out}) transferBoxLine(MoneyCount m) {
  final out = m.sum < 0;
  return (
    label: out ? tl('إلغاء سحب من الحوالات') : m.sum > 0 ? tl('سحب من الحوالات') : tl('سحب من الحوالات (صافيه صفر)'),
    value: '${out ? '−' : '+'}${formatIQD(m.sum.abs())}',
    out: out,
  );
}

/// سطر «المدراء الفرعيّون» بالصندوق («كاش المدراء يدخل الصندوق»، ٢٣ نوفمبر): صافيه موجبٌ ⇒ دخل (شحنٌ نقديّ وتسديد دين)، سالبٌ ⇒
/// خرج (سحب رصيدٍ أُعيد ثمنه). القيمة بإشارتها كما تُحسب في المتوقَّع.
({String label, String value, bool out}) managerBoxLine(MoneyCount m) {
  final out = m.sum < 0;
  return (
    label: out ? tl('أُعيد للمدراء الفرعيّين') : tl('من المدراء الفرعيّين'),
    value: '${out ? '−' : '+'}${formatIQD(m.sum.abs())}',
    out: out,
  );
}

/// «الخميس 2026/10/01 · 21:40» بتوقيت الجهاز (الأجهزة في العراق). [clock12] = الساعة «9:40 مساءً» كالتقارير الموحّدة (المالك ٢٢
/// نوفمبر: «الأوقات خلّي صباحاً ومساءً») — شاشة الصندوق بها، والسند والطباعة كما كانا.
String settleWhen(DateTime? d, {bool weekday = false, bool clock12 = false}) {
  if (d == null) return '—';
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  // «2026/10/23 · 00:00» — أرقامٌ لا اسم شهر (المالك ١٦ نوفمبر).
  final s = '${iqDateOf(l)} · ${clock12 ? clock12Ar(l) : '${two(l.hour)}:${two(l.minute)}'}';
  return weekday ? '${'settle.wd${l.weekday}'.tr()} $s' : s;
}

String collectorName(SettleCollector c) {
  if (c.isManager) return 'settle.manager'.tr();
  final n = (c.name ?? '').trim();
  if (n.isNotEmpty) return n;
  return c.username ?? '#${c.employeeId}';
}

/// حصّة كلّ منفّذ: الاسم وعدد ما قبض وصرف، والصافي.
class CollectorsList extends StatelessWidget {
  const CollectorsList({super.key, required this.collectors, this.bare = false});
  final List<SettleCollector> collectors;

  /// داخل بطاقةٍ من التقارير الموحّدة: السطور بلا حدٍّ ولا حاشيةٍ جانبيّة (البطاقة حدّها).
  final bool bare;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      decoration: bare
          ? null
          : BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: AppColors.border),
            ),
      child: Column(
        children: [
          for (var i = 0; i < collectors.length; i++) ...[
            if (i > 0) Divider(height: 1, color: AppColors.divider),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: bare ? 0 : 14, vertical: 11),
              child: Row(
                children: [
                  if (bare) ...[
                    RpIconBox(icon: collectors[i].isManager ? LucideIcons.userCog300 : LucideIcons.user300, tone: collectors[i].net < 0 ? RpTone.loss : RpTone.info, size: 32),
                    const SizedBox(width: Sp.md),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          collectorName(collectors[i]),
                          style: AppType.bodyStrong(color: AppColors.textHi),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: Sp.xxs),
                        Text(
                          (collectors[i].outCount > 0
                                  ? 'settle.collector_counts_spent'.tr(namedArgs: {
                                      'in': '${collectors[i].inCount}',
                                      'out': '${collectors[i].outCount}',
                                    })
                                  : 'settle.collector_counts'.tr(
                                      namedArgs: {'in': '${collectors[i].inCount}'})) +
                              // حركات الموظفين التي مرّ نقدها بيده (سلفة دفعها، تسديدٌ استلمه…) — داخلةٌ في صافيه
                              (collectors[i].employeeMoves.count > 0
                                  ? ' · ${'settle.collector_emp'.tr(namedArgs: {'n': '${collectors[i].employeeMoves.count}'})}'
                                  : '') +
                              // «سحب من الحوالات» إلى الصندوق (المدير وحده يسحب) — داخلٌ في صافيه
                              (collectors[i].transferWithdrawals.count > 0
                                  ? tl(' · سحب من الحوالات {0}', [collectors[i].transferWithdrawals.count])
                                  : '') +
                              // نقد المدراء الفرعيّين الذي مرّ بيده (شحنٌ نقديّ، تسديد دين، سحب رصيد) — داخلٌ في صافيه
                              (collectors[i].managerMoves.count > 0 ? tl(' · حركات مدراء {0}', [collectors[i].managerMoves.count]) : ''),
                          style: AppType.muted(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: Sp.sm),
                  Text(
                    settleMoney(collectors[i].net),
                    textDirection: TextDirection.ltr,
                    style: AppType.bodyBold(
                      color: collectors[i].net < 0
                          ? AppColors.error
                          : AppColors.textHi,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ── نصوص سطر الحركة — للشاشة ([MovementTile]) ولملفّ الحركات (PDF/Excel — settle_moves_export.dart) معاً، فلا يفترقان ──

/// نوع الحركة بالعربيّ.
String settleKindLabel(String kind) => switch (kind) {
      'cash_activation' => 'settle.kind_cash_activation'.tr(),
      'expense' => 'settle.kind_expense'.tr(),
      'sale' => 'settle.kind_sale'.tr(),
      'sale_void' => 'settle.kind_sale_void'.tr(),
      'purchase' => 'settle.kind_purchase'.tr(),
      'purchase_void' => 'settle.kind_purchase_void'.tr(),
      'supplier_refund' => 'settle.kind_supplier_refund'.tr(),
      'supplier_refund_void' => 'settle.kind_supplier_refund_void'.tr(),
      'debt_payment_void' => 'settle.kind_debt_payment_void'.tr(),
      // «إضافة رصيد» مقدّماً نقداً (١٧ نوفمبر): نقدٌ داخلٌ بيد من استلمه — بلا زرّ إلغاء (الخادم لا يرسل رقم سطر تسديد).
      'credit_cash' => 'settle.kind_credit_cash'.tr(),
      // «إلغاء إضافة رصيد» نقداً (١٧ نوفمبر — server/opVoids.js): خارجٌ من حصّة من استلم الأصل.
      'credit_cash_void' => 'settle.kind_credit_cash_void'.tr(),
      'emp_advance' => 'settle.kind_emp_advance'.tr(),
      'emp_withdraw' => 'settle.kind_emp_withdraw'.tr(),
      'emp_loan' => 'settle.kind_emp_loan'.tr(),
      'emp_repayment' => 'settle.kind_emp_repayment'.tr(),
      'emp_advance_void' => 'settle.kind_emp_advance_void'.tr(),
      'emp_withdraw_void' => 'settle.kind_emp_withdraw_void'.tr(),
      'emp_loan_void' => 'settle.kind_emp_loan_void'.tr(),
      'emp_repayment_void' => 'settle.kind_emp_repayment_void'.tr(),
      'emp_payslip_recover' => 'settle.kind_emp_payslip_recover'.tr(),
      'transfer_withdraw' => tl('سحب من الحوالات'),
      'transfer_withdraw_void' => tl('إلغاء سحب من الحوالات'),
      // «كاش المدراء يدخل الصندوق» (٢٣ نوفمبر): نقد المدير الفرعيّ — العنوان اسمه
      'manager_deposit' => tl('شحن رصيد مدير فرعيّ'),
      'manager_debt_pay' => tl('تسديد دين مدير فرعيّ'),
      'manager_withdraw' => tl('سحب رصيد مدير فرعيّ'),
      _ => 'settle.kind_debt_payment'.tr(),
    };

/// نوع الحركة كما يُعرض ويُصدَّر — «تصحيح الدفع» لحركته (خارجةٌ بنوع «إلغاء تسديد» يعلّمها الخادم `pay_fix`)، وإلّا [settleKindLabel].
String settleMoveKindLabel(BoxMovement m) => m.payFix ? tl('تصحيح الدفع') : settleKindLabel(m.kind);

/// «تصحيح الدفع» (١٠ ديسمبر): رقم سطر التفعيل النقديّ في الصندوق (لزرّه وشارته) — null لغيره.
int? settleFixActIdOf(BoxMovement m) => m.source == 'activity' && m.kind == 'cash_activation' && m.id > 0 ? m.id : null;

/// حال التفعيلات النقديّة في [moves] — للشركة المفتوحة وحدها ([openCompany])؛ غيرها، أو بلا تفعيلٍ نقديّ ⇒ مطفأة بلا نداء.
Future<PayFixStatus> loadSettleFixes(Iterable<BoxMovement> moves, {required bool openCompany}) async {
  if (!openCompany) return PayFixStatus.off;
  final ids = [
    for (final m in moves)
      if (settleFixActIdOf(m) case final id?) id,
  ];
  return ids.isEmpty ? PayFixStatus.off : PayFixesApi.status(ids);
}

/// «العربي ومن ثم اليوزر» (المالك ٢٣ نوفمبر): للتفعيل والتسديد وإضافة الرصيد وبيع المواد ليوزر — الاسم العربيّ عنواناً واليوزر بعده؛
/// بلا اسمٍ معروف (خادمٌ أقدم، أو لم يصل خلال مهلته) اليوزر عنوانٌ كما كان.
bool settleMoveNamed(BoxMovement m) =>
    (m.subscriberName ?? '').trim().isNotEmpty &&
    (m.subscriber ?? '').trim().isNotEmpty &&
    (m.source == 'activity' || m.source == 'sale');

/// عنوان سطر الحركة. [isolate]: ما يخلط العربيّ باللاتينيّ معزولٌ للشاشة — وملفّ PDF/Excel بلا عزل (خليّته باتّجاه نصّها).
String settleMoveTitle(BoxMovement m, {bool isolate = true}) {
  String i(String s) => isolate ? iso(s) : s;
  final kindLabel = settleMoveKindLabel(m);
  // بيع المواد: العنوان الزبون (أو «زبون»)، وما بيع يُقرأ من الوصف بسطر التفاصيل.
  // شراء المخزون من الصندوق: العنوان المادّة وكمّيّتها (الوصف بلا بادئته).
  final isSale = m.source == 'sale';
  final isPurchase = m.source == 'purchase';
  final buyTitle = isPurchase
      ? (m.description ?? '').replaceFirst(RegExp(r'^(?:إلغاء شراء|شراء مواد|استرجاع من المورّد|إلغاء استرجاع):\s*'), '').trim()
      : '';
  // حركة موظف: العنوان الموظّف وما قيل فيها (الوصف بلا بادئة نوعه — النوع بسطر التفاصيل).
  final isEmployee = m.source == 'employee';
  final empTitle = isEmployee ? (m.description ?? '').replaceFirst(RegExp(r'^[^:]{1,60}:\s*'), '').trim() : '';
  // «سحب للصندوق» من رصيد الحوالات: العنوان الطريقة وملاحظتها («زين كاش — …») والنوع بسطر التفاصيل — لا مشترك له (كالموقع).
  final isTransfer = m.source == 'transfer';
  final transferTitle = isTransfer
      ? (m.description ?? '').replaceFirst(RegExp(r'^(?:إلغاء )?سحب من '), '').replaceFirst(RegExp(r' للصندوق(?= — |$)'), '').trim()
      : '';
  return m.kind == 'expense'
      ? (m.description ?? 'settle.kind_expense'.tr())
      : isEmployee
          ? (empTitle.isEmpty ? kindLabel : i(empTitle))
          : isTransfer
              ? (transferTitle.isEmpty ? kindLabel : i(transferTitle))
              : isPurchase
                  ? (buyTitle.isEmpty ? kindLabel : i(buyTitle))
                  : settleMoveNamed(m)
                      ? (m.subscriberName ?? '').trim()
                      : isSale
                          ? (m.subscriber == null ? 'sales.walkin'.tr() : (Sees.usernames ? m.subscriber! : kNoNameWord))
                          : m.source == 'manager'
                              ? (m.manager ?? kindLabel)
                              // «ما يراه الموظّف»: يوزر المشترك مخفيّ ⇒ «بلا اسم»
                              : (Sees.usernames ? (m.subscriber ?? '—') : kNoNameWord);
}

/// المنفّذ كما بسطر التفاصيل: سطر الإلغاء منسوبٌ لمن استلم التسديد (من حصّته يخرج المبلغ) — «من حصّة فلان» فلا يُقرأ «فلان ألغى».
String settleMoveWho(BoxMovement m) {
  final who = m.employeeId == null ? 'settle.manager'.tr() : (m.employeeName ?? m.employeeUsername ?? 'settle.employee'.tr());
  return m.kind == 'debt_payment_void' || m.kind == 'credit_cash_void' ? 'settle.pay_void_from_share'.tr(namedArgs: {'who': who}) : who;
}

/// ما بيع (وصف البيع بلا بادئة «بيع:»/«إلغاء بيع:») — أو فارغ.
String settleSaleItems(BoxMovement m) =>
    m.source == 'sale' && (m.description ?? '').isNotEmpty ? m.description!.replaceFirst(RegExp(r'^(?:إلغاء بيع|بيع):\s*'), '') : '';

/// تفصيل الصندوق ببطاقات التقارير الموحّدة — كلّ بندٍ بلونه (الداخل أخضر والخارج أحمر) وعدده تحته؛ يُعرض البند حين يوجد في الفترة
/// (المبيعات وشراء المواد وحركات الموظفين والحوالات والمدراء). شاشة الصندوق ورأس ملفّ الحركات معاً. [openingIsStart]: الرصيد رصيدٌ
/// افتتاحيّ (لا مدوَّرٌ من تسوية).
List<RpKpi> settleBoxKpis({
  required num opening,
  required bool openingIsStart,
  required MoneyCount cash,
  required MoneyCount payments,
  required MoneyCount sales,
  required MoneyCount expenses,
  required MoneyCount goods,
  required MoneyCount employees,
  required MoneyCount transfers,
  required MoneyCount managers,
}) {
  String n(int c) => tl('{0} حركة', [formatIQD(c)]);
  final goodsL = goodsBoxLine(goods);
  final emp = employeeBoxLine(employees);
  final tw = transferBoxLine(transfers);
  final mgr = managerBoxLine(managers);
  return [
    if (opening != 0)
      RpKpi(
        id: 'opening',
        label: openingIsStart ? 'settle.opening_balance'.tr() : 'settle.carried_balance'.tr(),
        value: opening,
        icon: LucideIcons.history300,
        tone: RpTone.neutral,
      ),
    RpKpi(id: 'cash', label: 'settle.cash_activations'.tr(), value: cash.sum, icon: LucideIcons.zap300, tone: RpTone.money, hint: n(cash.count)),
    RpKpi(id: 'payments', label: 'settle.debt_payments'.tr(), value: payments.sum, icon: LucideIcons.handCoins300, tone: RpTone.money, hint: n(payments.count)),
    // بيع المواد نقداً (قسم «المبيعات») — حين يوجد بالفترة؛ صافيه سالبٌ (إلغاءاتٌ أكثر) ⇒ أحمر بإشارته
    if (sales.count > 0)
      RpKpi(
        id: 'sales',
        label: 'settle.sales_cash'.tr(),
        value: sales.sum,
        icon: LucideIcons.shoppingCart300,
        tone: sales.sum < 0 ? RpTone.loss : RpTone.money,
        hint: n(sales.count),
      ),
    RpKpi(id: 'expenses', label: 'settle.expenses'.tr(), value: expenses.sum, icon: LucideIcons.receipt300, tone: RpTone.loss, hint: n(expenses.count)),
    // شراء المخزون «من الصندوق» خارجٌ كالمصاريف، وما رجّعه المورّد داخل
    if (goods.count > 0)
      RpKpi(
        id: 'goods',
        label: goodsL.label,
        value: goods.sum.abs(),
        icon: LucideIcons.packagePlus300,
        tone: goodsL.out ? RpTone.loss : RpTone.money,
        hint: n(goods.count),
      ),
    // «حركات الموظف» (١٣ نوفمبر): سلفٌ وقروضٌ خرجت ناقص ما عاد
    if (employees.count > 0)
      RpKpi(
        id: 'employees',
        label: emp.label,
        value: employees.sum.abs(),
        icon: LucideIcons.users300,
        tone: emp.out ? RpTone.loss : RpTone.money,
        hint: n(employees.count),
      ),
    // «سحب من الحوالات» (٢٣ نوفمبر): ما سحبه المدير من رصيد زين كاش/ماستر/أخرى إلى الصندوق
    if (transfers.count > 0)
      RpKpi(
        id: 'transfers',
        label: tw.label,
        value: transfers.sum.abs(),
        icon: LucideIcons.arrowLeftRight300,
        tone: tw.out ? RpTone.loss : RpTone.money,
        hint: n(transfers.count),
      ),
    // «كاش المدراء يدخل الصندوق» (٢٣ نوفمبر): شحنٌ نقديّ وتسديد دين المدراء الفرعيّين ناقص ما أُعيد لهم
    if (managers.count > 0)
      RpKpi(
        id: 'managers',
        label: mgr.label,
        value: managers.sum.abs(),
        icon: LucideIcons.userCog300,
        tone: mgr.out ? RpTone.loss : RpTone.money,
        hint: n(managers.count),
      ),
  ];
}

/// حركةٌ في الصندوق: نقدٌ داخل أخضر، وصرفيةٌ خارجة حمراء.
///
/// «إلغاء تسديد» (١١ نوفمبر): حركة التسديد تحمل زرّ إلغائها ([voidAction] · [onVoid]) وشارة حالها ([voided] — «ملغى» بمبلغٍ
/// مشطوب)، وحركة الإلغاء نفسها (`debt_payment_void`) خارجةٌ بمبلغها. بلا المعاملات الثلاثة السطر كما كان حرفاً.
class MovementTile extends StatelessWidget {
  const MovementTile({
    super.key,
    required this.m,
    this.voided,
    this.voidAction = PaymentVoidAction.none,
    this.onVoid,
    this.grouped = false,
    this.cover,
    this.fixed,
    this.fixAction = PaymentVoidAction.none,
    this.onFix,
  });
  final BoxMovement m;

  /// «تصحيح الدفع» (١٠ ديسمبر): لحركة التفعيل النقديّ — حالها في قيد التصحيح، وزرّها، ونداؤه (بدل زرّ الإلغاء: التفعيل ليس تسديداً).
  final PayFixItem? fixed;
  final PaymentVoidAction fixAction;
  final VoidCallback? onFix;

  /// «لمن السحب» (٢٩ نوفمبر): لسطر «سحب من الحوالات» — الحوالات التي غطّاها ([TwCoverLine]) — أو null.
  final TwCover? cover;

  /// تحت رأس يومها في بطاقة «حركات الفترة» الموحّدة (٢٢ نوفمبر): سطرٌ بشكل التقارير الموحّدة — مربّع أيقونةٍ ٣٦، والوقت «7:34
  /// مساءً» تحت المبلغ بدل التاريخ في التفاصيل (اليوم في رأسه)، بلا حدٍّ ولا حاشيةٍ جانبيّة. سند التسوية يبقى كما كان.
  final bool grouped;

  /// حال هذا التسديد في قيد الإلغاء — أو null.
  final PaymentVoidItem? voided;
  final PaymentVoidAction voidAction;
  final VoidCallback? onVoid;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final tone = m.isIn ? AppTone.success : AppTone.danger;
    final icon = m.payFix ? LucideIcons.pencilLine300 : switch (m.kind) {
      'cash_activation' => LucideIcons.zap300,
      'expense' => LucideIcons.receipt300,
      'sale' => LucideIcons.shoppingCart300,
      'sale_void' => LucideIcons.undo2300,
      'purchase' => LucideIcons.packagePlus300,
      'purchase_void' => LucideIcons.undo2300,
      'supplier_refund_void' => LucideIcons.undo2300,
      'debt_payment_void' => LucideIcons.undo2300,
      'credit_cash' => LucideIcons.coins300,
      'credit_cash_void' => LucideIcons.undo2300,
      'emp_advance' || 'emp_withdraw' || 'emp_loan' || 'emp_repayment' || 'emp_payslip_recover' => LucideIcons.users300,
      'emp_advance_void' || 'emp_withdraw_void' || 'emp_loan_void' || 'emp_repayment_void' => LucideIcons.undo2300,
      // «سحب للصندوق» من رصيد الحوالات (٢٣ نوفمبر): داخل، وإلغاؤه خارج
      'transfer_withdraw' => LucideIcons.arrowLeftRight300,
      'transfer_withdraw_void' => LucideIcons.undo2300,
      'manager_deposit' || 'manager_debt_pay' || 'manager_withdraw' => LucideIcons.userCog300,
      _ => LucideIcons.handCoins300,
    };
    final kindLabel = settleMoveKindLabel(m);
    final isSale = m.source == 'sale';
    // «العربي ومن ثم اليوزر» (المالك ٢٣ نوفمبر): العنوان والنوع والمنفّذ من الدوالّ المشتركة مع ملفّ الحركات ([settleMoveTitle]).
    final named = settleMoveNamed(m);
    final title = settleMoveTitle(m);
    final written = m.expenseDate ?? '';
    // «تصحيح الدفع»: حركة التفعيل النقديّ لها زرّها وشارتها بدل الإلغاء — ومبلغها كما هو (التفعيل تمّ فعلاً)
    final isFix = fixAction != PaymentVoidAction.none || fixed != null;
    final v = isFix ? null : voided;
    final fx = isFix ? fixed : null;
    final voidedDone = v != null && v.isDone;
    final Widget? badge = fx != null ? PayFixBadge(item: fx) : (v != null ? PaymentVoidBadge(item: v) : null);
    final details = Text(
      isoJoin([
        kindLabel,
        if (named && Sees.usernames) m.subscriber!.trim(),
        if ((m.packageName ?? '').isNotEmpty) m.packageName!,
        // ما بيع (الوصف بلا بادئة «بيع:»/«إلغاء بيع:»).
        if (isSale && (m.description ?? '').isNotEmpty) settleSaleItems(m),
        // سطر الإلغاء منسوبٌ لمن استلم التسديد (من حصّته يخرج المبلغ) — «من حصّة فلان» فلا يُقرأ «فلان ألغى»
        settleMoveWho(m),
        if (!grouped) settleWhen(m.createdAt),
      ], ' · '),
      style: grouped ? AppType.micro(color: AppColors.textMid) : AppType.muted(),
      // الشكل الموحّد يلتفّ كاملاً ولا يُقصّ (كالموقع): اليوزر بعد النوع (٢٣ نوفمبر) جعل «النوع · اليوزر · الباقة · المنفّذ» ثلاثة أسطر
      // على 320 ×1.2 فكان المنفّذ يُقصّ
      // ١٠ ديسمبر: والسند كذلك سطران لا سطر («سحب من الحوالات · المدير · التاريخ» كان يُقصّ على ٣٢٠ وعلى ٣٩٠ بجانب المبلغ)
      maxLines: grouped ? null : 2,
      overflow: grouped ? null : TextOverflow.ellipsis,
    );
    // زرّ الفتح بلا معالجٍ لا يُعرض؛ والمقفل («لا صلاحيّة») لا يحتاج معالجاً.
    final rawAction = isFix ? fixAction : voidAction;
    final press = isFix ? onFix : onVoid;
    final action = rawAction == PaymentVoidAction.open && press == null ? PaymentVoidAction.none : rawAction;
    Widget rowButton() => PaymentVoidRowButton(
          action: action,
          resume: isFix ? fx != null : v != null,
          onOpen: press ?? () {},
          icon: isFix ? LucideIcons.pencilLine300 : null,
          tipOpen: isFix ? tl('تصحيح الدفع') : null,
          tipLocked: isFix ? tl('تصحيح الدفع — لا صلاحيّة') : null,
          tipResume: isFix ? tl('إكمال تصحيح الدفع') : null,
        );
    if (grouped) {
      final at = m.createdAt?.toLocal();
      final amountStyle = voidedDone
          ? AppType.bodyStrong(color: AppColors.textLow).copyWith(decoration: TextDecoration.lineThrough, decorationColor: AppColors.textLow)
          : AppType.bodyStrong(color: tone.fill);
      Widget row(Widget? coverToggle) => Row(
        children: [
          RpIconBox(icon: icon, tone: m.isIn ? RpTone.money : RpTone.loss, size: 36),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppType.bodyBold(color: AppColors.textHi), maxLines: 3, overflow: TextOverflow.ellipsis),
                Row(
                  children: [
                    if (badge != null) ...[
                      badge,
                      const SizedBox(width: Sp.x6),
                    ],
                    Expanded(child: details),
                  ],
                ),
                if (coverToggle != null) coverToggle,
                if (m.backdated && written.isNotEmpty) ...[
                  const SizedBox(height: Sp.xs),
                  ToneChip(
                    label: 'settle.backdated'.tr(namedArgs: {
                      'date': written.length >= 10 ? written.substring(0, 10) : written,
                    }),
                    tone: AppTone.warning,
                    dense: true,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: Sp.sm),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('${m.isIn ? '+' : '−'}${formatIQD(m.amount)}', textDirection: TextDirection.ltr, style: amountStyle, maxLines: 1),
              // «7:34 مساءً» بسطرٍ RTL (الرقم ثمّ الكلمة)
              if (at != null) Text(clock12Ar(at), style: AppType.micro(color: AppColors.textLow), maxLines: 1),
            ],
          ),
          if (action != PaymentVoidAction.none) ...[
            const SizedBox(width: Sp.xxs),
            rowButton(),
          ],
        ],
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Sp.sm),
        // «لمن السحب»: السطر بعمود النصّ، والقائمة تحت الصفّ كلّه بعرضه
        child: cover == null ? row(null) : TwCoverHost(cover: cover!, builder: row, wid: twWithdrawIdOf(m)),
      );
    }
    Widget row(Widget? coverToggle) => Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: tone.softBg,
            borderRadius: BorderRadius.circular(R.sm),
          ),
          child: Icon(icon, size: 16, color: tone.fill),
        ),
        const SizedBox(width: Sp.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: AppType.bodyStrong(color: AppColors.textHi),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: Sp.xxs),
              // شارة الإلغاء أوّل سطر التفاصيل — لا سطر جديد ولا كرت يكبر، والاسم فوقها يبقى كاملاً بأضيق هاتف
              // (التفاصيل هي التي تُختصر).
              Row(
                children: [
                  if (badge != null) ...[
                    badge,
                    const SizedBox(width: Sp.x6),
                  ],
                  Expanded(child: details),
                ],
              ),
              if (coverToggle != null) coverToggle,
              if (m.backdated && written.isNotEmpty) ...[
                const SizedBox(height: Sp.xs),
                ToneChip(
                  label: 'settle.backdated'.tr(namedArgs: {
                    'date': written.length >= 10 ? written.substring(0, 10) : written,
                  }),
                  tone: AppTone.warning,
                  dense: true,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: Sp.sm),
        Text(
          '${m.isIn ? '+' : '−'}${formatIQD(m.amount)}',
          textDirection: TextDirection.ltr,
          // الملغى: مبلغه مشطوبٌ خافت — لم يعد في الصندوق (سطر إلغائه يُخرجه)
          style: voidedDone
              ? AppType.bodyBold(color: AppColors.textLow).copyWith(
                  decoration: TextDecoration.lineThrough,
                  decorationColor: AppColors.textLow,
                )
              : AppType.bodyBold(color: tone.fill),
        ),
        if (action != PaymentVoidAction.none) ...[
          const SizedBox(width: Sp.xxs),
          rowButton(),
        ],
      ],
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.divider, width: 0.5)),
      ),
      // «لمن السحب»: السطر بعمود النصّ، والقائمة تحت الصفّ كلّه بعرضه
      child: cover == null ? row(null) : TwCoverHost(cover: cover!, builder: row, wid: twWithdrawIdOf(m)),
    );
  }
}

/// صفّ «المُرحَّل» في آخر قائمة الحركات — نقطة بداية الفترة.
class OpeningTile extends StatelessWidget {
  const OpeningTile({super.key, required this.label, required this.amount});
  final String label;
  final num amount;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      color: AppColors.surfaceSunken,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: AppTone.neutral.softBg,
              borderRadius: BorderRadius.circular(R.sm),
            ),
            child: Icon(LucideIcons.history300, size: 16, color: AppTone.neutral.fill),
          ),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Text(
              label,
              style: AppType.body(color: AppColors.textMid),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: Sp.sm),
          Text(
            settleMoney(amount),
            textDirection: TextDirection.ltr,
            style: AppType.bodyBold(color: AppColors.textHi),
          ),
        ],
      ),
    );
  }
}
