import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/company_account_api.dart';
import '../../core/i18n/tl.dart';
import '../../core/util/bidi.dart';
import '../../core/util/format.dart';
import '../../services/active_company.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../reports/v2/report_kit.dart';
import '../reports/v2/report_period.dart';
import '../reports/widgets/report_export.dart';
import 'ca_period_sheet.dart';

/// «حسابي مع الشركة» (١٤ ديسمبر — بتصميم الصور التي وافق عليها المالك: «تمام ابدي بالحارس والتطبيق والموقع ولاتنسى تسوي تصدير هم
/// pdf واوتساب والخ مثل بقية التقارير»).
///
/// فوق: «ديون مستحقة عليك» (الأبرز، كهرمانيّ) و«رصيدك الآن» و«آخر حوالة من الشركة». تحتها تبويبا «الحوالات» و«سجلّ الديون» بتبويبات
/// الرئيسيّة نفسها — يظهر منهما ما تعطيه الشركة وحده (الخادم يقول [CompanyAccountCaps]). الصفوف بتصميم «حركات الموظّف»، مجموعةً
/// بالشهر، و«عرض المزيد» صفحةً صفحة. الملفّ (PDF · Excel · واتساب) بصفوف التبويب المفتوح لفترةٍ يختارها (١٥ ديسمبر) لا بما حُمّل منها.
/// ما لا يُقرأ لا يصير صفراً: «تعذّر» مكان الرقم، وصفوفٌ أسقطها الخادم لمبلغٍ غير مقروء تُذكر بسطر.

const _months = ['كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];

String _two(int n) => n.toString().padLeft(2, '0');

/// «2026/12/06» — سنة/شهر/يوم كبقيّة التطبيق.
String caDate(DateTime t) => '${t.year}/${_two(t.month)}/${_two(t.day)}';
String caClock(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';
String _monthKey(CaRow r) => r.at == null ? tl('بلا تاريخ') : '${_months[r.at!.month - 1]} ${r.at!.year}';

/// «+500,000» / «−200,000» معزولاً فلا ينقلب بجانب العربيّ.
String caSigned(CaRow r) => iso('${r.kind == CaKind.received || r.kind == CaKind.debt ? '+' : '−'}${formatIQD(r.amount)}');

String caTitle(CaKind k) => switch (k) {
      CaKind.received => tl('إيداع من الشركة'),
      CaKind.taken => tl('سحب الشركة من رصيدك'),
      CaKind.debt => tl('دين جديد عليك'),
      CaKind.paid => tl('سدّدت للشركة'),
    };

/// عنوان الصفّ: اسم الحركة عند الشركة إن قاله الخادم (غير الساس — companyAccountProviders.js)، وإلّا عنوان النوع. عناوين فايبر اكس
/// وايرث لنك مكتوبةٌ هنا حرفاً لتدخل جدول الترجمة؛ وعناوين الوطنيّ أسماء أنواعه نفسها (national_labels.dart).
String caRowTitle(CaRow r) {
  final t = r.title;
  if (t == null) return caTitle(r.kind);
  return switch (t) {
    'إيداع في رصيدك' => tl('إيداع في رصيدك'),
    'خصمٌ من رصيدك' => tl('خصمٌ من رصيدك'),
    'عكس شحن المحفظة' => tl('عكس شحن المحفظة'),
    'تحويل رصيد إليك' => tl('تحويل رصيد إليك'),
    'سحب من المحفظة' => tl('سحب من المحفظة'),
    _ => tl(t),
  };
}

String caCountTransfers(int n) => arCount(n, one: tl('حوالة واحدة'), two: tl('حوالتان'), few: tl('حوالات'), many: tl('حوالة'));
String caCountMoves(int n) => arCount(n, one: tl('حركة واحدة'), two: tl('حركتان'), few: tl('حركات'), many: tl('حركة'));

class _ListState {
  final rows = <CaRow>[];
  int page = 0;
  bool more = true;
  bool loading = false;
  String? error;
  int unreadable = 0;
  bool get loaded => page > 0;
}

class CompanyAccountScreen extends StatefulWidget {
  const CompanyAccountScreen({super.key, this.startOnDebts = false});

  /// من سطر «عليك للشركة» بالرئيسيّة: يفتح على سجلّ الديون.
  final bool startOnDebts;

  /// ساعة ورقة الفترة — للاختبار وحده.
  @visibleForTesting
  static DateTime Function() debugNow = DateTime.now;

  @override
  State<CompanyAccountScreen> createState() => _CompanyAccountScreenState();
}

class _CompanyAccountScreenState extends State<CompanyAccountScreen> {
  static const _pageSize = 30;

  /// غير الساس: أقلّ ما تجمعه النقرة الواحدة (حتى ٤ نوافذ) — ما دونه نافذةٌ تالية بالنقرة نفسها.
  static const _minRows = 10;

  CompanyAccountSummary? _sum;
  bool _sumLoading = true;
  bool _sumFailed = false;
  late bool _debts = widget.startOnDebts;
  final _transfers = _ListState();
  final _journal = _ListState();
  DateTime? _readAt;
  bool _exporting = false;

  _ListState get _cur => _debts ? _journal : _transfers;

  /// غير الساس (ايرث لنك/فايبر اكس/الوطنيّ): «حركات الشحن» مكان «الحوالات»، والصفحة نافذةٌ من سجلّ الشركة.
  bool get _prov => _sum?.isProvider ?? false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool fresh = false}) async {
    setState(() {
      _sumLoading = true;
      _sumFailed = false;
    });
    final s = await CompanyAccountApi.summary(fresh: fresh);
    if (!mounted) return;
    if (s != null) CompanyAccountState.summary.value = s;
    setState(() {
      _sum = s;
      _sumLoading = false;
      _sumFailed = s == null;
      _readAt = DateTime.now();
      if (s != null) {
        if (!s.caps.transfers) _debts = true;
        if (!s.caps.journal && s.caps.transfers) _debts = false;
      }
      for (final l in [_transfers, _journal]) {
        l.rows.clear();
        l.page = 0;
        l.more = true;
        l.error = null;
        l.unreadable = 0;
      }
    });
    if (s != null && s.visible) await _more();
  }

  Future<void> _more() async {
    final l = _cur;
    final wantJournal = _debts;
    if (l.loading || !l.more) return;
    if (wantJournal ? !(_sum?.caps.journal ?? false) : !(_sum?.caps.transfers ?? false)) return;
    setState(() {
      l.loading = true;
      l.error = null;
    });
    // غير الساس: «الصفحة» نافذةٌ من سجلّ الشركة، والشحن فيها قد يقلّ (قيس ١٥ ديسمبر: وكلاء ايرث لنك بـ١–٣ إيداعات في كلّ ٢٠٠ حركة) ⇒
    // التالية بالنقرة نفسها حتى تتجمّع [_minRows] حركات أو ٤ نوافذ — فلا تبقى القائمة فارغةً أو بصفٍّ واحد وما قبلها لا يُرى
    var got = 0;
    for (var hop = 0; hop < (_prov ? 4 : 1); hop++) {
      final next = l.page + 1;
      final r = wantJournal ? await CompanyAccountApi.journal(page: next, count: _pageSize) : await CompanyAccountApi.transfers(page: next, count: _pageSize);
      if (!mounted) return;
      final p = r.page;
      if (p == null) {
        setState(() {
          l.loading = false;
          l.error = r.message;
        });
        return;
      }
      final seen = {for (final x in l.rows) x.id};
      final fresh = p.rows.where((x) => x.id == null || !seen.contains(x.id)).toList();
      setState(() {
        l.rows.addAll(fresh);
        l.page = next;
        l.more = p.more;
        l.unreadable += p.unreadable;
      });
      got += fresh.length;
      if (got >= _minRows || !p.more) break;
    }
    if (mounted) setState(() => l.loading = false);
  }

  void _switch(bool debts) {
    if (debts == _debts) return;
    setState(() => _debts = debts);
    if (!_cur.loaded) _more();
  }

  // ═══════════════ الملفّ: صفوف التبويب المفتوح بفترةٍ يختارها ═══════════════
  // ١٥ ديسمبر — المالك: «هذا رفع الحد مايحتاج حركات قديمه هو بس يتصفح بيهم ومن يصدر نخلي يصدر ع فتره يريدها مو يجلبهن كلهن».
  // الزرّ يفتح ورقة الفترة أوّلاً (الأولى «هذا الشهر»، ثمّ آخر ما اختاره بهذه الفتحة) ثمّ يطلب الخادم حركات الفترة وحدها.

  /// آخر فترةٍ اختارها للملفّ في هذه الفتحة.
  RpRange? _fileRange;

  Future<void> _export(String how) async {
    if (_exporting) return;
    final journal = _debts;
    final prov = _prov;
    final title = journal ? tl('سجلّ ديونك للشركة') : (prov ? tl('حركات شحن رصيدك') : tl('حوالات الشركة لك'));
    final now = CompanyAccountScreen.debugNow();
    final range = await showCaPeriodSheet(
      context,
      initial: _fileRange ?? RpRange.of(RpPreset.thisMonth, now: now),
      now: now,
      subtitle: '$title · ${switch (how) { 'pdf' => 'PDF', 'excel' => 'Excel', _ => tl('واتساب') }}',
      action: switch (how) { 'pdf' => tl('تصدير PDF'), 'excel' => tl('تصدير Excel'), _ => tl('مشاركة الملفّ') },
    );
    if (range == null || !mounted) return;
    _fileRange = range;
    setState(() => _exporting = true);
    try {
      final r = journal
          ? await CompanyAccountApi.journal(all: true, from: range.from, to: range.to)
          : await CompanyAccountApi.transfers(all: true, from: range.from, to: range.to);
      if (!mounted) return;
      final p = r.page;
      if (p == null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.message ?? tl('تعذّر تجهيز الملفّ — حاول بعد قليل'))));
        return;
      }
      if (p.rows.isEmpty) {
        final none = tl('لا حركات في الفترة المختارة ({0})', [range.rangeText]);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(p.unreadable > 0 ? '$none — ${tl('{0} لم تُقرأ مبالغها من الشركة', [caCountMoves(p.unreadable)])}' : none)));
        return;
      }
      final company = ActiveCompany.current?.label.trim();
      final columns = journal
          ? [tl('العمليّة'), tl('المبلغ'), tl('الباقي عليك بعدها'), tl('التاريخ'), tl('الملاحظة')]
          : [tl('العمليّة'), tl('المبلغ'), tl('التاريخ'), tl('بواسطة'), tl('الملاحظة')];
      final rows = [
        for (final x in p.rows)
          journal
              ? [caRowTitle(x), caSigned(x), x.owedAfter == null ? '—' : formatIQD(x.owedAfter!), _when(x), x.note ?? '']
              : [caRowTitle(x), caSigned(x), _when(x), x.by ?? '', x.note ?? ''],
      ];
      final s = _sum;
      final ins = p.rows.where((x) => x.kind == CaKind.received).fold<num>(0, (a, x) => a + x.amount);
      final outs = p.rows.where((x) => x.kind == CaKind.taken).fold<num>(0, (a, x) => a + x.amount);
      final details = [
        if (company != null && company.isNotEmpty) tl('الشركة: {0}', [company]),
        tl('الفترة: {0} ({1})', [range.name, range.rangeText]),
        journal || prov ? tl('عدد الحركات: {0}', [p.rows.length]) : tl('عدد الحوالات: {0}', [p.rows.length]),
        if (p.unreadable > 0) tl('ناقص: {0} لم تُقرأ مبالغها من الشركة', [p.unreadable]),
        if (p.truncated) prov ? tl('ناقص: الملفّ لم يشمل كلّ الفترة — اختر فترةً أقصر') : tl('ناقص: الملفّ وقف عند أوّل 5000 حركة — اختر فترةً أقصر'),
      ];
      final summary = <PdfStat>[
        if (s != null && s.caps.debt && s.owed != null) PdfStat(tl('ديون مستحقة عليك'), formatIQD(s.owed!), tone: s.owed! > 0 ? PdfTone.warn : PdfTone.plain),
        if (!journal) ...[
          PdfStat(prov ? tl('الداخل لرصيدك') : tl('إيداعات الشركة'), formatIQD(ins), tone: PdfTone.good),
          if (outs > 0) PdfStat(prov ? tl('الخارج من رصيدك') : tl('سحب الشركة'), formatIQD(outs)),
        ],
      ];
      final weights = journal ? const [1.6, 1.3, 1.5, 1.4, 2.2] : const [1.7, 1.3, 1.4, 1.2, 2.2];
      final base = '${journal ? 'company_debts' : (prov ? 'company_topups' : 'company_transfers')}_${caDayParam(range.from)}_${caDayParam(range.to)}';
      switch (how) {
        case 'pdf':
          await ReportExportActions.pdf(context,
              title: title, subtitle: company, details: details, columns: columns, rows: rows, columnWeights: weights, fileNameBase: base, summary: summary);
        case 'excel':
          await ReportExportActions.csv(context,
              title: title, subtitle: company, details: details, columns: columns, rows: rows, fileNameBase: base, summary: summary);
        default:
          await ReportExportActions.sharePdf(context,
              title: title, subtitle: company, details: details, columns: columns, rows: rows, columnWeights: weights, fileNameBase: base, summary: summary);
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  String _when(CaRow x) => x.at == null ? (x.atText ?? '—') : '${caDate(x.at!)} ${caClock(x.at!)}';

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final s = _sum;
    final company = ActiveCompany.current?.label.trim() ?? '';
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tl('حسابي مع الشركة'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
            if (company.isNotEmpty)
              Text(company, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5)),
          ],
        ),
      ),
      body: RefreshIndicator(
        onRefresh: () => _load(fresh: true),
        child: ListView(
          key: const ValueKey('company-account-list'),
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.huge),
          children: [
            if (_sumLoading && s == null)
              const Padding(padding: EdgeInsets.symmetric(vertical: Sp.huge), child: Center(child: CircularProgressIndicator()))
            else if (_sumFailed)
              _ErrorBox(message: tl('تعذّرت قراءة حسابك من الشركة الآن — حاول بعد قليل'), onRetry: () => _load(fresh: true))
            else if (s == null || !s.visible)
              _Note(text: tl('شركتك لا تعطي حوالاتها ولا ديونها لحسابك — يظهر القسم حين تتيحها'))
            else ...[
              _Summary(sum: s),
              if (s.caps.bothTabs) ...[
                const SizedBox(height: Sp.md),
                _Tabs(debts: _debts, onSelect: _switch),
              ],
              const SizedBox(height: Sp.md),
              if (_debts ? s.caps.journal : s.caps.transfers) ...[
                // الملفّ بفترةٍ يختارها — لا يتوقّف على ما حُمّل هنا (النافذة الأولى قد تخلو والفترة فيها حركات)
                RpExportBar(
                  onPdf: _exporting ? null : () => _export('pdf'),
                  onExcel: _exporting ? null : () => _export('excel'),
                  onShare: _exporting ? null : () => _export('share'),
                ),
                const SizedBox(height: Sp.md),
                ..._rows(),
              ],
              if (_readAt != null) ...[
                const SizedBox(height: Sp.md),
                _SourceLine(company: company, at: caClock(_readAt!), onRefresh: () => _load(fresh: true)),
              ],
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _rows() {
    final l = _cur;
    if (!l.loaded && l.loading) {
      return const [Padding(padding: EdgeInsets.symmetric(vertical: Sp.xl), child: Center(child: CircularProgressIndicator()))];
    }
    if (!l.loaded && l.error != null) return [_ErrorBox(message: l.error!, onRetry: _more)];
    if (l.loaded && l.rows.isEmpty) {
      final note =
          _Note(text: _debts ? tl('لا حركات دين بينك وبين الشركة') : (_prov ? tl('لا حركات شحن في الفترة المقروءة') : tl('لا حوالات من الشركة لحسابك بعد')));
      // غير الساس: ما قُرئ بلا شحن وقبله سجلّ ⇒ «عرض المزيد» يقرأ الأقدم (والتعذّر بزرّه)
      if (l.error == null && !l.more) return [note];
      return [note, const SizedBox(height: Sp.sm), if (l.error != null) _ErrorBox(message: l.error!, onRetry: _more) else _moreButton(l)];
    }
    final byMonth = <String, List<CaRow>>{};
    for (final r in l.rows) {
      byMonth.putIfAbsent(_monthKey(r), () => []).add(r);
    }
    final out = <Widget>[];
    byMonth.forEach((month, rows) {
      final plus = rows.where((x) => x.kind == CaKind.received || x.kind == CaKind.debt).fold<num>(0, (a, x) => a + x.amount);
      final minus = rows.where((x) => x.kind == CaKind.taken || x.kind == CaKind.paid).fold<num>(0, (a, x) => a + x.amount);
      out.add(_MonthHead(
        title: month,
        trailing: [
          _debts || _prov ? caCountMoves(rows.length) : caCountTransfers(rows.length),
          if (plus > 0) iso('+${formatIQD(plus)}'),
          if (minus > 0) iso('−${formatIQD(minus)}'),
        ].join(' · '),
      ));
      out.add(_ListCard(children: [for (final r in rows) CaMoveRow(row: r)]));
      out.add(const SizedBox(height: Sp.md));
    });
    if (l.unreadable > 0) {
      out.add(_Note(text: tl('{0} لم تُقرأ مبالغها من الشركة — لم تُحسب هنا', [caCountMoves(l.unreadable)])));
      out.add(const SizedBox(height: Sp.sm));
    }
    if (l.error != null) {
      out.add(_ErrorBox(message: l.error!, onRetry: _more));
    } else if (l.more) {
      out.add(_moreButton(l));
    }
    return out;
  }

  Widget _moreButton(_ListState l) => Center(
        child: TextButton.icon(
          key: const ValueKey('company-account-more'),
          onPressed: l.loading ? null : _more,
          icon: l.loading
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(LucideIcons.chevronDown300, size: 18),
          label: Text(tl('عرض المزيد')),
        ),
      );
}

class _Summary extends StatelessWidget {
  const _Summary({required this.sum});
  final CompanyAccountSummary sum;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final s = sum;
    final owes = (s.owed ?? 0) > 0;
    final last = s.lastIn;
    Widget figure(String label, Widget value, {Widget? icon, String? hint}) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              if (icon != null) ...[icon, const SizedBox(width: Sp.sm)],
              Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.textLabel))),
            ]),
            const SizedBox(height: Sp.sm),
            value,
            if (hint != null) ...[
              const SizedBox(height: 2),
              Text(hint, style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5)),
            ],
          ],
        );
    // signed: الرصيد قد يكون سالباً (حدٌّ ائتمانيّ عند الشركة) — formatIQD وحده يُسقط الإشارة
    Widget amount(num? v, TextStyle style, {String? missing, bool signed = false}) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(v == null ? (missing ?? tl('تعذّر')) : (signed && v < 0 ? iso(formatIQDSigned(v)) : formatIQD(v)),
              style: v == null ? AppType.statValue(color: AppColors.textLow) : style.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        );
    return RpCard(
      tint: s.caps.debt && owes ? RpTone.debt.fg : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (s.caps.debt) ...[
                  Expanded(
                    flex: 3,
                    child: figure(
                      tl('ديون مستحقة عليك'),
                      amount(s.owed, AppType.amount(color: owes ? RpTone.debt.fg : AppColors.textMid).copyWith(fontSize: 28)),
                      icon: const RpIconBox(icon: LucideIcons.landmark300, tone: RpTone.debt, size: 26),
                      hint: s.owed == null ? tl('تعذّرت قراءته الآن') : (owes ? null : tl('لا دين عليك للشركة')),
                    ),
                  ),
                  Padding(padding: const EdgeInsets.symmetric(horizontal: Sp.md), child: VerticalDivider(width: 1, color: AppColors.divider)),
                ],
                Expanded(
                  flex: 2,
                  child: figure(tl('رصيدك الآن'), amount(s.balance, AppType.statValue(color: AppColors.brand), signed: true)),
                ),
              ],
            ),
          ),
          if (s.caps.transfers && (last != null || s.lastInUnavailable)) ...[
            const SizedBox(height: Sp.md),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
              child: Row(children: [
                Icon(LucideIcons.arrowDownLeft300, size: 15, color: RpTone.money.fg),
                const SizedBox(width: Sp.sm),
                Expanded(
                  // قطعتان لا تنكسران من وسطهما: الكلام ثمّ «المبلغ · التاريخ»
                  child: Wrap(spacing: Sp.x6, runSpacing: 2, children: [
                    Text(s.isProvider ? tl('آخر شحن لرصيدك:') : tl('آخر حوالة من الشركة:'), softWrap: false, style: AppType.body(color: AppColors.textMid)),
                    Text(
                      last == null ? tl('تعذّرت قراءتها الآن') : '${caSigned(last)} · ${iso(last.at == null ? (last.atText ?? '—') : caDate(last.at!))}',
                      softWrap: false,
                      style: AppType.body(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w600),
                    ),
                  ]),
                ),
              ]),
            ),
          ],
        ],
      ),
    );
  }
}

/// تبويبا الصفحة بشكل «الإيرادات · توزيع الباقات» في الرئيسيّة: مسارٌ مدوّر، والمختار حبّةٌ بلون العلامة.
class _Tabs extends StatelessWidget {
  const _Tabs({required this.debts, required this.onSelect});
  final bool debts;
  final ValueChanged<bool> onSelect;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    Widget tab(bool v, String label, Key key) {
      final on = v == debts;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          child: GestureDetector(
            key: key,
            behavior: HitTestBehavior.opaque,
            onTap: () => onSelect(v),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(vertical: 9, horizontal: Sp.sm),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: on ? AppColors.brand : Colors.transparent, borderRadius: BorderRadius.circular(R.pill)),
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.label(color: on ? AppColors.onBrand : AppColors.textMid)
                      .copyWith(fontSize: 13, fontWeight: on ? FontWeight.w700 : FontWeight.w600)),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: AppColors.surfaceInput, borderRadius: BorderRadius.circular(R.pill)),
      child: Row(children: [
        tab(false, tl('الحوالات'), const ValueKey('company-account-tab-transfers')),
        const SizedBox(width: 4),
        tab(true, tl('سجلّ الديون'), const ValueKey('company-account-tab-debts')),
      ]),
    );
  }
}

class _MonthHead extends StatelessWidget {
  const _MonthHead({required this.title, required this.trailing});
  final String title, trailing;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(Sp.xs, 0, Sp.xs, Sp.sm),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: Sp.md,
        runSpacing: 2,
        children: [
          Text(title, style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
          Text(trailing, style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, fontFeatures: const [FontFeature.tabularFigures()])),
        ],
      ),
    );
  }
}

class _ListCard extends StatelessWidget {
  const _ListCard({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return RpCard(
      padding: EdgeInsets.zero,
      child: Column(children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) Divider(height: 1, thickness: 1, indent: Sp.md, endIndent: Sp.md, color: AppColors.divider),
          children[i],
        ],
      ]),
    );
  }
}

/// صفّ حركة بتصميم «حركات الموظّف»: مربّع أيقونة بلون النوع، العنوان والمبلغ بسطر، والتاريخ وما يليه والملاحظة تحته.
class CaMoveRow extends StatelessWidget {
  const CaMoveRow({super.key, required this.row});
  final CaRow row;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final m = row;
    final (icon, tone, color) = switch (m.kind) {
      CaKind.received => (LucideIcons.arrowDownLeft300, AppTone.success, AppColors.success),
      CaKind.taken => (LucideIcons.arrowUpRight300, AppTone.neutral, AppColors.textHi),
      CaKind.debt => (LucideIcons.landmark300, AppTone.warning, AppTone.warning.onSoft),
      CaKind.paid => (LucideIcons.handCoins300, AppTone.success, AppColors.success),
    };
    final info = [
      iso(m.at == null ? (m.atText ?? '—') : '${caDate(m.at!)} · ${caClock(m.at!)}'),
      if (m.kind.isTransfer && m.by != null) tl('بواسطة {0}', [iso(m.by!)]),
      if (!m.kind.isTransfer && m.owedAfter != null) tl('الباقي عليك {0}', [iso(formatIQD(m.owedAfter!))]),
    ].join(' · ');
    const pad = Sp.sm + 2;
    return Padding(
      key: ValueKey('company-account-row-${m.kind.name}-${m.id}'),
      padding: const EdgeInsetsDirectional.only(start: Sp.md, end: Sp.md, top: pad, bottom: pad),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            margin: const EdgeInsets.only(top: 1),
            decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.sm)),
            child: Icon(icon, size: 17, color: tone.fill),
          ),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (context, box) => Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(caRowTitle(m),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.rowValue(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
                      ),
                      const SizedBox(width: Sp.sm),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: box.maxWidth * 0.66),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerEnd,
                          child: Text(caSigned(m),
                              maxLines: 1,
                              style: AppType.rowValue(color: color).copyWith(fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()])),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                Text(info, maxLines: 3, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textMid)),
                if ((m.note ?? '').isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(m.note!, maxLines: 3, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textBody)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return RpCard(
      child: Row(children: [
        Icon(LucideIcons.circleAlert300, size: 18, color: AppColors.error),
        const SizedBox(width: Sp.sm),
        Expanded(child: Text(message, maxLines: 3, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textBody))),
        TextButton(key: const ValueKey('company-account-retry'), onPressed: onRetry, child: Text(tl('إعادة المحاولة'))),
      ]),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.md),
      decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
      child: Text(text, style: AppType.body(color: AppColors.textMid)),
    );
  }
}

class _SourceLine extends StatelessWidget {
  const _SourceLine({required this.company, required this.at, required this.onRefresh});
  final String company, at;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Row(
      children: [
        Icon(LucideIcons.info300, size: 14, color: AppColors.textLow),
        const SizedBox(width: Sp.xs + 2),
        Expanded(
          child: Text(
            company.isEmpty ? tl('من حساب شركتك نفسها · آخر تحديث {0}', [at]) : tl('من حساب {0} نفسها · آخر تحديث {1}', [company, at]),
            style: AppType.muted(color: AppColors.textLow).copyWith(fontSize: 12.5),
          ),
        ),
        IconButton(
          tooltip: tl('تحديث'),
          onPressed: onRefresh,
          icon: Icon(LucideIcons.refreshCw300, size: 16, color: AppColors.textMid),
        ),
      ],
    );
  }
}
