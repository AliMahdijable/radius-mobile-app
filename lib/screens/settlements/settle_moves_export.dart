import 'dart:async';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/company_route.dart';
import '../../api/settlements_api.dart';
import '../../api/transfer_pay_api.dart';
import '../../core/util/format.dart';
import '../../core/util/server_time.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../services/auth_storage.dart';
import '../../services/employee_visibility.dart';
import '../../services/merged_mode.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../reports/v2/report_kit.dart';
import '../reports/widgets/report_export.dart';
import 'settle_widgets.dart';
import 'tw_cover_line.dart' show twWithdrawIdOf;
import 'package:rad_mysvcs/core/i18n/tl.dart';

// «سحب حركات التسوية» (٦ ديسمبر 2026 — المالك: «بالتسويات تكدر تضيف سحب الاسماء الي موجودة بالتسوية على شكل جدول PDF نفس مال
// تقارير بالضبط لكن للتسوية … يعني بتسويه الحساب نريد سحب مو بس ملخص حتى الحركات»).
//
// كلّ حركات التسوية (أو الحساب الحاليّ) جدولاً بتصميم التقارير الموحّدة نفسه ([ReportPdf] · [ReportXlsx] عبر
// [ReportExportActions]): الشريط بالعنوان والفترة، الرقائق (الشركة، من نفّذها، الإلغاء، عدد الحركات)، بطاقات الصندوق كما على
// الشاشة ([settleBoxKpis]) ثمّ المتوقَّع والمستلَم والمُرحَّل، ثمّ سطرٌ لكلّ حركة بترتيب أعمدة التقرير الماليّ: الاسم (العربيّ أوّلاً) ·
// اليوزر · المبلغ (الخارج سالبٌ أحمر) · التاريخ · الوصف · النوع · المنفّذ — نصوص السطر من دوالّ الشاشة نفسها ([settleMoveTitle] …).
//
// كاملاً: صفحاتٌ من ٥٠٠ (سقف الخادم) حتى آخرها، بلا تكرار (الحساب الحاليّ حيّ: حركةٌ جديدة تزيح الصفحات)؛ صفحةٌ تعذّرت ⇒ رسالةٌ
// ولا ملفّ (لا ملفّ ناقصٌ بصمت)؛ وفوق [SettleMovesExport.maxRows] ⇒ الأحدث وحده و«ناقص: …» برأسه.

/// صفحةٌ من الحركات ([offset] · [limit]) — [SettlementsApi.movements] بشركة الصندوق، أو خادمٌ وهميّ بالاختبار.
typedef SettleMovesPage = Future<({List<BoxMovement> items, bool hasMore, String? message})> Function(int offset, int limit);

/// كلّ ما جُلب: [error] ⇒ تعذّر (لا يُصدَّر)، و[capped] ⇒ بلغ السقف (الأحدث وحده).
class SettleMovesAll {
  const SettleMovesAll({required this.items, this.error, this.capped = false, this.requests = 0});
  final List<BoxMovement> items;
  final String? error;
  final bool capped;
  final int requests;
}

class SettleMovesExport {
  SettleMovesExport._();

  /// سقف الخادم لكلّ طلب (accountSettlements / earthlinkSettlements: `Math.min(limit, 500)`).
  static const pageSize = 500;

  /// سقف سطور الملفّ — ملفّ PDF بالهاتف (٦٠٠ صفحة أقصى [ReportPdf]) — وما زاد يُسمّى ناقصاً.
  static const maxRows = 10000;

  static Future<SettleMovesAll> loadAll(
    SettleMovesPage page, {
    int pageSize = SettleMovesExport.pageSize,
    int maxRows = SettleMovesExport.maxRows,
    void Function(int got)? onProgress,
  }) async {
    final out = <BoxMovement>[];
    final seen = <String>{};
    var offset = 0;
    var requests = 0;
    while (true) {
      requests++;
      final r = await page(offset, pageSize);
      if (r.message != null) return SettleMovesAll(items: out, error: r.message, requests: requests);
      for (final m in r.items) {
        if (seen.add('${m.source}:${m.id}')) out.add(m);
      }
      onProgress?.call(out.length);
      if (!r.hasMore) return SettleMovesAll(items: out, requests: requests);
      // «في المزيد» بلا سطر: لا تقدّم ⇒ لا حلقة ولا ملفّ ناقص
      if (r.items.isEmpty) return SettleMovesAll(items: out, error: tl('ردّ الخادم ناقص'), requests: requests);
      if (out.length >= maxRows) return SettleMovesAll(items: out.take(maxRows).toList(), capped: true, requests: requests);
      offset += r.items.length;
    }
  }

  /// أعمدة التقرير الماليّ بترتيبها — الأوّل («الاسم أو البند») أقصى اليمين في PDF وExcel كالموقع ([ReportPdf.drawOrder]، ٧ ديسمبر).
  static List<String> get columns => [
        tl('الاسم أو البند'),
        'reports.col_username'.tr(),
        'reports.col_amount'.tr(),
        'reports.col_date'.tr(),
        'reports.col_description'.tr(),
        'reports.col_type'.tr(),
        'reports.col_executor'.tr(),
      ];

  /// أوزان الأعمدة: الاسم والوصف أعرض — والتاريخ «2026-11-28 10:00 صباحاً» بسطرٍ واحد (بأوزان التقرير الماليّ كان «صباحاً» ينزل
  /// سطراً فيتضاعف طول الملفّ)، و«شحن رصيد مدير فرعيّ» و«من حصّة …» بلا كسر.
  static const weights = <double>[2.0, 1.3, 1.1, 1.8, 2.0, 1.5, 1.5];

  static String _flat(String s) => s.replaceAll(RegExp(r'\s*\n\s*'), ' ').trim();

  /// سطر الحركة في الملفّ — نصوص سطرها على الشاشة نفسها، والمبلغ بإشارته (الخارج سالب). [cover]: لسطر «سحب من الحوالات» —
  /// الحوالات التي غطّاها ([coversFor]) ⇒ أصحابها بعمودَي الاسم واليوزر ومداها بالوصف (كسطر «لمن السحب» على الشاشة).
  static List<String> row(BoxMovement m, {TwCover? cover}) {
    final c = cover != null && twWithdrawIdOf(m) != null && (cover.items.isNotEmpty || cover.unmatched > 0.5) ? cover : null;
    final sub = (m.subscriber ?? '').trim();
    // اليوزر: لسطور السجلّ دائماً؛ وللبيع حين عُرف اسمه العربيّ وحده — الخادم يرسل للبيع اليوزر **أو اسم الزبون** (`username ||
    // customer_name`)، فاسم زبونٍ لا يُكتب يوزراً.
    final hasUser = sub.isNotEmpty && (m.source == 'activity' || (m.source == 'sale' && settleMoveNamed(m)));
    final written = (m.expenseDate ?? '').trim();
    final items = settleSaleItems(m);
    final desc = [
      if (c != null) coverWhen(c),
      if ((m.packageName ?? '').trim().isNotEmpty) m.packageName!.trim(),
      if (items.isNotEmpty) items,
      if (m.backdated && written.isNotEmpty)
        'settle.backdated'.tr(namedArgs: {'date': written.length >= 10 ? written.substring(0, 10) : written}),
    ].join(' · ');
    final amount = m.amount.abs().round();
    final title = _flat(settleMoveTitle(m, isolate: false));
    return [
      c == null ? title : coverNames(title, c),
      // «ما يراه الموظّف»: يوزر المشترك مخفيّ ⇒ «مخفي» (كعمود اليوزر بالتقرير الماليّ)
      c != null ? coverUsers(c) : (hasUser ? (Sees.usernames ? sub : kHiddenWord) : ''),
      '${m.isIn ? amount : -amount}',
      m.createdAt == null ? '' : stampAr(m.createdAt!.toLocal()),
      _flat(desc),
      settleMoveKindLabel(m),
      _flat(settleMoveWho(m)),
    ];
  }

  // ═══ «لمن السحب» بالملفّ (١٣ ديسمبر — المالك على سطر «ماستر 105,000» بلا يوزر في «حركات التسوية #27»: «حركات الماستر بالتقارير
  // وبكل مكان يخص شي بي حركه تقرير مجاي يذكر منو الحركه ومنين من يا يوزر دقق بهل شي وحله») — نصوص سطر الشاشة نفسها ([TwCover]). ═══

  /// الاختبار: غطاء السحوبات بدل الخادم.
  @visibleForTesting
  static Future<Map<int, TwCover>?> Function(List<int> ids)? debugCovers;

  /// غطاء سحوبات [moves] ([TransferPayApi.covers] — FIFO لكلّ طريقة كالشاشة): {} بلا سحب أو لشركةٍ غير المفتوحة ([openCompany]
  /// false — المسار للصفحة المفتوحة وحدها)، null حين تعذّر (يُقال برأس الملفّ).
  static Future<Map<int, TwCover>?> coversFor(List<BoxMovement> moves, {required bool openCompany}) async {
    final ids = [
      for (final m in moves)
        if (twWithdrawIdOf(m) case final id?) id,
    ];
    if (ids.isEmpty || !openCompany) return const {};
    final hook = debugCovers;
    return hook != null ? hook(ids) : TransferPayApi.covers(ids);
  }

  /// عمود «الاسم أو البند» لسحب: «ماستر: علي كاظم 35,000 · قصي صادق جزء 10,000 · …» — الاسم العربيّ (أو اليوزر لمن يراه) وما سُحب
  /// من حوالته، وما زاد عن القائمة «و3 حوالات غيرها».
  static String coverNames(String title, TwCover c) {
    final part = tl('جزء');
    final parts = [
      for (final it in c.items) [it.whoText(usernames: Sees.usernames), if (it.partial) part, formatIQD(it.x.round())].join(' '),
      if (c.more > 0) tl('و{0} غيرها', [twCountText(c.more)]),
    ];
    if (parts.isEmpty) return title;
    return _flat('$title: ${parts.join(' · ')}');
  }

  /// عمود «اليوزر» لسحب: يوزرات أصحاب الحوالات (المشتركون وحدهم، بلا تكرار) — و«مخفي» لمن لا يرى اليوزرات.
  static String coverUsers(TwCover c) {
    final subs = [
      for (final it in c.items)
        if (it.isSubscriberOp && (it.who ?? '').trim().isNotEmpty) it.who!.trim(),
    ];
    if (subs.isEmpty) return '';
    if (!Sees.usernames) return kHiddenWord;
    final seen = <String>{};
    final users = [for (final u in subs) if (seen.add(u.toLowerCase())) u];
    return [...users, if (c.more > 0) '+${c.more}'].join('، ');
  }

  /// الوصف لسحب: كم حوالة ومداها («3 حوالات · من 12/12 إلى 13/12») وما سُحب بلا حوالةٍ تقابله.
  static String coverWhen(TwCover c) {
    final p = c.partsFor(usernames: Sees.usernames);
    final lead = c.count == 1 && c.items.isNotEmpty ? (c.items.first.partial ? tl('جزء من حوالة') : tl('حوالة')) : p.lead;
    return _flat([lead, p.when, p.tail].where((x) => x.isNotEmpty).join(' · '));
  }

  /// رقاقة الرأس حين لم تُعرف أصحاب السحوبات: تعذّر الجلب، أو شركةٌ غير المفتوحة («كل الشركات»).
  static String? coversNote(List<BoxMovement> moves, Map<int, TwCover>? covers, {required bool openCompany}) {
    if (!moves.any((m) => twWithdrawIdOf(m) != null)) return null;
    if (!openCompany) return tl('أصحاب سحوبات الحوالات: من صفحة الشركة نفسها');
    if (covers == null) return tl('تعذّر جلب أصحاب سحوبات الحوالات — السحوبات بلا أسماء');
    return null;
  }

  static String titleFor(SettlementRecord? s) => s == null ? tl('حركات الحساب الحاليّ') : tl('حركات التسوية #{0}', [s.number ?? s.id]);

  static String subtitleFor({SettlementRecord? s, CurrentAccount? cur}) {
    String at(DateTime? d) => d == null ? '—' : stampAr(d.toLocal());
    return s != null ? tl('من {0} إلى {1}', [at(s.periodStartAt), at(s.cutAt)]) : tl('من {0} حتى الآن', [at(cur?.periodStart)]);
  }

  /// رقائق الرأس: الشركة، من نفّذ التسوية، إلغاؤها، وعدد الحركات — وما نقص.
  static List<String> detailsFor({SettlementRecord? s, String? company, required int count, bool capped = false, String? note}) => [
        if ((company ?? '').trim().isNotEmpty) tl('الشركة: {0}', [company!.trim()]),
        if (s != null && (s.actingEmployeeUsername ?? '').trim().isNotEmpty) '${'settle.done_by'.tr()}: ${s.actingEmployeeUsername!.trim()}',
        if (s != null && s.isVoided)
          tl('ملغاة: {0}', [
            [if (s.voidedAt != null) stampAr(s.voidedAt!.toLocal()), if ((s.voidReason ?? '').trim().isNotEmpty) _flat(s.voidReason!)].join(' — ')
          ]),
        tl('عدد الحركات: {0}', [formatIQD(count)]),
        if (capped) tl('ناقص: أحدث {0} حركة فقط — ما قبلها لم يدخل الملفّ', [formatIQD(maxRows)]),
        if (note != null) note,
      ];

  /// بطاقات الرأس — أرقام الشاشة نفسها: سند التسوية (البنود ثمّ المتوقَّع والمستلَم والمُرحَّل)، أو الحساب الحاليّ («في الصندوق
  /// الآن» ثمّ بطاقات الصندوق).
  static List<PdfStat> summaryFor({SettlementRecord? s, CurrentAccount? cur}) {
    if (s != null) {
      return rpPdfSummary([
        ...settleBoxKpis(
          opening: s.openingBalance,
          openingIsStart: false,
          cash: s.cashActivations,
          payments: s.debtPayments,
          sales: s.salesCash,
          expenses: s.expenses,
          goods: s.goodsPurchases,
          employees: s.employeeMoves,
          transfers: s.transferWithdrawals,
          managers: s.managerMoves,
        ),
        RpKpi(
          id: 'expected',
          label: 'settle.expected'.tr(),
          value: s.expected,
          icon: LucideIcons.wallet300,
          tone: s.expected < 0 ? RpTone.loss : RpTone.neutral,
        ),
        RpKpi(id: 'received', label: 'settle.received'.tr(), value: s.received, icon: LucideIcons.handCoins300, tone: RpTone.money),
        RpKpi(
          id: 'carried',
          label: 'settle.carried'.tr(),
          value: s.carried,
          icon: LucideIcons.history300,
          tone: s.carried != 0 ? RpTone.debt : RpTone.neutral,
        ),
      ]);
    }
    final c = cur!;
    return rpPdfSummary([
      RpKpi(
        id: 'box',
        label: 'settle.in_box_now'.tr(),
        value: c.expected,
        icon: LucideIcons.wallet300,
        tone: c.expected < 0 ? RpTone.loss : RpTone.neutral,
      ),
      ...settleBoxKpis(
        opening: c.openingBalance,
        openingIsStart: c.head == null || c.head!.isOpening,
        cash: c.cashActivations,
        payments: c.debtPayments,
        sales: c.salesCash,
        expenses: c.expenses,
        goods: c.goodsPurchases,
        employees: c.employeeMoves,
        transfers: c.transferWithdrawals,
        managers: c.managerMoves,
      ),
    ]);
  }

  static String fileBaseFor(SettlementRecord? s) => s == null ? 'settlement-current' : 'settlement-${s.number ?? s.id}';

  /// يجلب كلّ الحركات ثمّ يصدّرها: [how] = `pdf` (طباعة) · `excel` · `share` (PDF للمشاركة — واتساب).
  /// [record] سند تسويةٍ محفوظة، أو [current] الحساب الحاليّ. [companyKey]: شركة الصندوق («كل الشركات»؛ null = المفتوحة).
  static Future<void> run(
    BuildContext context, {
    required String how,
    SettlementRecord? record,
    CurrentAccount? current,
    String? companyKey,
    void Function(int got)? onProgress,
    SettleMovesPage? page,
  }) async {
    assert(record != null || current != null);
    final scope = record == null ? 'current' : '${record.id}';
    final all = await loadAll(
      page ?? ((offset, limit) => CompanyRoute.pin(companyKey, () => SettlementsApi.movements(settlement: scope, limit: limit, offset: offset))),
      onProgress: onProgress,
    );
    if (!context.mounted) return;
    if (all.error != null) {
      // لا يُنتظر الإشعار (٣ث): الأزرار تعود فوراً ليُعاد المحاولة
      unawaited(showSheetSnack(context, tl('تعذّر جلب كلّ الحركات — لم يُصدَّر الملفّ: {0}', [all.error]), isError: true));
      return;
    }
    final company = MergedMode.companyOf(companyKey)?.name ?? await AuthStorage.readDisplayName();
    if (!context.mounted) return;
    // «لمن السحب» (١٣ ديسمبر): أصحاب كلّ «سحب من الحوالات» بسطره — كالشاشة
    final open = companyKey == null;
    final covers = await coversFor(all.items, openCompany: open);
    if (!context.mounted) return;
    final title = titleFor(record);
    final subtitle = subtitleFor(s: record, cur: current);
    // بالتسلسل (١٠ ديسمبر — صورة المالك «حركات التسوية #23» تبدأ بآخر حركة): الخادم يرسلها الأحدث أوّلاً ⇒ الملفّ من الأقدم
    final rows = [
      for (final m in all.items.reversed) row(m, cover: twWithdrawIdOf(m) == null ? null : covers?[twWithdrawIdOf(m)]),
    ];
    final details = detailsFor(
        s: record, company: company, count: rows.length, capped: all.capped, note: coversNote(all.items, covers, openCompany: open));
    final summary = summaryFor(s: record, cur: current);
    final base = fileBaseFor(record);
    switch (how) {
      case 'pdf':
        return ReportExportActions.pdf(context,
            title: title, subtitle: subtitle, details: details, columns: columns, rows: rows, columnWeights: weights, fileNameBase: base, summary: summary);
      case 'excel':
        return ReportExportActions.csv(context,
            title: title, subtitle: subtitle, details: details, columns: columns, rows: rows, fileNameBase: base, summary: summary);
      default:
        return ReportExportActions.sharePdf(context,
            title: title, subtitle: subtitle, details: details, columns: columns, rows: rows, columnWeights: weights, fileNameBase: base, summary: summary);
    }
  }
}

/// أزرار التقارير الموحّدة (PDF · Excel · واتساب — [RpExportBar]) لحركات تسويةٍ أو الحساب الحاليّ، وسطر التقدّم أثناء الجلب.
class SettleMovesExportBar extends StatefulWidget {
  const SettleMovesExportBar({super.key, this.record, this.current, required this.companyKey, this.page});

  final SettlementRecord? record;
  final CurrentAccount? current;
  final String? companyKey;

  /// الاختبار: صفحات الحركات من خادمٍ وهميّ بدل [SettlementsApi.movements].
  final SettleMovesPage? page;

  @override
  State<SettleMovesExportBar> createState() => _SettleMovesExportBarState();
}

class _SettleMovesExportBarState extends State<SettleMovesExportBar> {
  bool _busy = false;
  int _got = 0;

  Future<void> _go(String how) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _got = 0;
    });
    try {
      await SettleMovesExport.run(
        context,
        how: how,
        record: widget.record,
        current: widget.current,
        companyKey: widget.companyKey,
        page: widget.page,
        onProgress: (n) {
          if (mounted) setState(() => _got = n);
        },
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tl('الحركات كاملةً بملفّ — كالتقارير'),
          key: const ValueKey('settle-export-label'),
          style: AppType.micro(color: AppColors.textMid),
          maxLines: 2,
        ),
        const SizedBox(height: Sp.x6),
        RpExportBar(
          onPdf: _busy ? null : () => _go('pdf'),
          onExcel: _busy ? null : () => _go('excel'),
          onShare: _busy ? null : () => _go('share'),
        ),
        if (_busy) ...[
          const SizedBox(height: Sp.sm),
          Row(
            key: const ValueKey('settle-export-busy'),
            children: [
              const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Text(
                  _got == 0 ? tl('جارٍ جلب الحركات…') : tl('جارٍ جلب الحركات… {0}', [formatIQD(_got)]),
                  style: AppType.micro(color: AppColors.textMid),
                  maxLines: 2,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
