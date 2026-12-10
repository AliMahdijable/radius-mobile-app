import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/transfer_pay_api.dart';
import '../../core/util/format.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../services/auth_storage.dart';
import '../../services/employee_visibility.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../reports/v2/report_kit.dart';
import '../reports/widgets/report_export.dart';
import 'transfer_pots.dart' show transferViaIcon;
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «حوالات الطريقة» (٦ ديسمبر — وكيلٌ على بطاقة «رصيد الحوالات» ونقلها المالك: «الحركات ما جا نعرفها … منو اللي يحوّل، لا بالتسوية
/// ولا بالتقارير، بس مجموع كلّي طالع» ثمّ «دقق بهل شي بكل مكان يظهر بي … عرض المشترك وتحميلهم كاكسل و pdf وواتساب»): نافذةٌ واحدة
/// لكلّ رقم حوالات — رصيد الطريقة («لم تُسحب» / «الكلّ» / «سُحبت»)، حوالات فترة التقرير الماليّ، وما غطّاه سحبٌ للصندوق — بالاسم
/// العربيّ ثمّ اليوزر، العمليّة ووقتها، حالها، ومن سجّلها؛ وتصدير ما على الشاشة (الشريحة والبحث) PDF · Excel · واتساب.
/// كالموقع (components/transfers/TransferListSheet.tsx، `8717d429`).
sealed class TwListScope {
  const TwListScope();
}

/// رصيد طريقة بـ«تسوية الحساب» / التقرير الماليّ.
class TwPotScope extends TwListScope {
  const TwPotScope({required this.key, required this.label, required this.via});
  final String key;
  final String label;
  final String via;
}

/// طريقةٌ من «المستلم حسب الطريقة» بالتقرير الماليّ — حوالات الفترة بأنواع التقرير ([kTwFinanceOps]) وأرشيفه.
class TwPeriodScope extends TwListScope {
  const TwPeriodScope({
    required this.key,
    required this.label,
    required this.via,
    required this.from,
    required this.to,
    this.expect,
    this.hideArchived = false,
  });
  final String key;
  final String label;
  final String via;

  /// أيّام بغداد.
  final DateTime from;
  final DateTime to;

  /// رقم التقرير لهذه الطريقة — تُقارن به القائمة (فرقٌ يُقال ولا يُخفى).
  final num? expect;

  /// التقرير بلا «مع الأرشيف» ⇒ ما دخل تسويةً فعّالة خارج رقمه وقائمته.
  final bool hideArchived;
}

/// ما غطّاه سحبٌ للصندوق.
class TwWithdrawalScope extends TwListScope {
  const TwWithdrawalScope(this.wid);
  final int wid;
}

Future<void> showTransferListSheet(BuildContext context, TwListScope scope) => showAppSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      isScrollControlled: true,
      builder: (_) => TransferListSheet(scope: scope),
    );

String _day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String _slash(DateTime d) => _day(d).replaceAll('-', '/');

/// حال الحوالة للعرض والملفّ: «لم تُسحب» · «سُحب X · باقي Y» · «سُحبت 28/11» · «إلغاء — يُنقص الرصيد».
String twStateText(TwListItem it) => switch (it.state) {
      TwItemState.negative => tl('إلغاء — يُنقص الرصيد'),
      TwItemState.partial =>
        tl('سُحب {0} {1} · باقي {0} {2}', [kCurrencyCode, formatIQD(it.withdrawn.round()), formatIQD(it.pending.round())]),
      TwItemState.pending => tl('لم تُسحب'),
      TwItemState.withdrawn => it.lastWdMs == null ? tl('سُحبت للصندوق') : tl('سُحبت {0}', [twDay(it.lastWdMs!)]),
    };

AppTone _stateTone(TwItemState s) => switch (s) {
      TwItemState.negative => AppTone.danger,
      TwItemState.partial => AppTone.info,
      TwItemState.pending => AppTone.warning,
      TwItemState.withdrawn => AppTone.success,
    };

/// من سجّلها: اسم الموظّف (أو يوزره) — وإلّا المدير نفسه.
String twByText(TwListItem it) => it.empName ?? it.emp ?? tl('المدير');

/// المبلغ بإشارته ورمز العملة: «IQD 35,000» · «IQD −10,000» — للملفّ والنصوص.
String _money(num v) => '$kCurrencyCode ${formatIQDSigned(v.round())}';

/// كـ[_money] للعرض: معزولٌ اتّجاهه فلا يقفز الناقص يمين الرقم.
String _moneyUi(num v) => '\u2066${_money(v)}\u2069';

/// الملفّ (PDF/Excel) بتصميم التقارير الموحّدة (كالموقع twListExport): العربيّ ثمّ اليوزر (قاعدة المالك لكلّ التقارير). [usernames]
/// false («ما يراه الموظّف») ⇒ لا عمود يوزر، والاسم أو «بلا اسم».
({List<String> columns, List<List<String>> rows, List<double> weights, List<PdfStat> summary}) twListExportTable(
  List<TwListItem> items, {
  required bool usernames,
  required bool withX,
}) {
  final s = twListSums(items);
  final columns = [
    tl('المشترك'),
    if (usernames) tl('اليوزر'),
    tl('العمليّة'),
    tl('المبلغ'),
    if (withX) tl('سُحب بهذا السحب'),
    tl('سُحب منها'),
    tl('الباقي'),
    tl('الحال'),
    tl('الوقت'),
    tl('سجّلها'),
  ];
  final weights = <double>[2.2, if (usernames) 1.6, 1.1, 1.1, if (withX) 1.2, 1, 1, 1.6, 1.5, 1.3];
  final rows = [
    for (final it in items)
      [
        it.nameFor(usernames: usernames),
        if (usernames) it.hasUser ? (it.who ?? '') : '',
        tl(twCoverOpLabel(it.op)),
        formatIQDSigned(it.amount.round()),
        if (withX) formatIQD((it.x ?? 0).round()),
        formatIQD(it.withdrawn.round()),
        formatIQD(it.pending.round()),
        twStateText(it),
        twStamp(it.atMs),
        twByText(it),
      ],
  ];
  final summary = [
    PdfStat(tl('عدد الحوالات'), '${s.count}'),
    PdfStat(tl('المبلغ'), _money(s.amount)),
    if (withX) PdfStat(tl('سُحب بهذا السحب'), _money(s.x), tone: PdfTone.good),
    PdfStat(tl('سُحب للصندوق'), _money(s.withdrawn), tone: PdfTone.good),
    PdfStat(tl('لم يُسحب'), _money(s.pending), tone: s.pending > 0.5 ? PdfTone.warn : PdfTone.plain),
  ];
  return (columns: columns, rows: rows, weights: weights, summary: summary);
}

class TransferListSheet extends StatefulWidget {
  const TransferListSheet({super.key, required this.scope});
  final TwListScope scope;

  @override
  State<TransferListSheet> createState() => _TransferListSheetState();
}

class _TransferListSheetState extends State<TransferListSheet> {
  TwListData? _data;
  bool _loading = true;
  bool _failed = false;
  bool _busy = false;
  late TwListTab _tab = widget.scope is TwPotScope ? TwListTab.pending : TwListTab.all;
  final _q = TextEditingController();

  bool get _isW => widget.scope is TwWithdrawalScope;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    final s = widget.scope;
    final d = switch (s) {
      TwPotScope() => await twListFetch(key: s.key),
      TwPeriodScope() => await twListFetch(key: s.key, from: _day(s.from), to: _day(s.to), ops: kTwFinanceOps, hideArchived: s.hideArchived),
      TwWithdrawalScope() => await twListFetch(wid: s.wid),
    };
    if (!mounted) return;
    setState(() {
      _loading = false;
      _data = d;
      _failed = d == null;
    });
  }

  List<TwListItem> get _all => _data?.items ?? const [];

  /// ما على الشاشة: الشريحة ثمّ البحث، الأحدث أوّلاً.
  List<TwListItem> get _shown {
    final tabbed = _isW ? [..._all] : twListPick(_all, _tab);
    return twListSearch(tabbed, _q.text, usernames: Sees.usernames).reversed.toList();
  }

  String get _label => switch (widget.scope) {
        TwPotScope(:final label) => label,
        TwPeriodScope(:final label) => label,
        TwWithdrawalScope() => _all.isEmpty ? tl('الحوالات') : _all.first.label,
      };

  String get _title => switch (widget.scope) {
        TwPotScope() => tl('حوالات {0}', [_label]),
        TwPeriodScope() => tl('حوالات {0} بالفترة', [_label]),
        TwWithdrawalScope() => tl('ما غطّاه السحب'),
      };

  String get _subtitle => switch (widget.scope) {
        TwPotScope() => tl('من حوّل — وما بقي منها برصيدك'),
        TwPeriodScope(:final from, :final to) => _day(from) == _day(to) ? _slash(from) : tl('من {0} إلى {1}', [_slash(from), _slash(to)]),
        TwWithdrawalScope() => tl('سحب {0} من {1}', [_money(twListSums(_all).x), _label]),
      };

  String get _tabLabel => switch (_tab) {
        TwListTab.pending => tl('لم تُسحب'),
        TwListTab.all => tl('الكلّ'),
        TwListTab.withdrawn => tl('سُحبت'),
      };

  /// مطابقة الرقم الذي فُتحت منه: رصيد الطريقة الآن أو رقم التقرير — فرقٌ (لا يُتوقَّع) يُقال ولا يُخفى.
  String? get _mismatch {
    final d = _data;
    if (d == null) return null;
    final all = twListSums(_all);
    final s = widget.scope;
    if (s is TwPotScope) {
      final pot = d.pots.where((p) => p.key == s.key).firstOrNull;
      if (pot != null && (all.pending - pot.balance).abs() > 0.5) {
        return tl('مجموع ما لم يُسحب بالقائمة {0} ورصيد الطريقة {1} — أبلغ الدعم بالفرق.', [_moneyUi(all.pending), _moneyUi(pot.balance)]);
      }
    }
    if (s is TwPeriodScope && s.expect != null && (all.amount - s.expect!).abs() > 0.5) {
      return tl('مجموع القائمة {0} ورقم التقرير {1} — أبلغ الدعم بالفرق.', [_moneyUi(all.amount), _moneyUi(s.expect!)]);
    }
    return null;
  }

  Future<void> _export(String how) async {
    // بالتسلسل (١٠ ديسمبر): الشاشة الأحدث أوّلاً، والملفّ من الأقدم
    final shown = _shown.reversed.toList();
    if (_busy || shown.isEmpty) return;
    setState(() => _busy = true);
    try {
      final usernames = Sees.usernames;
      final t = twListExportTable(shown, usernames: usernames, withX: _isW);
      final sums = twListSums(shown);
      final company = await AuthStorage.readDisplayName();
      if (!mounted) return;
      final details = [
        if ((company ?? '').trim().isNotEmpty) tl('الشركة: {0}', [company!.trim()]),
        if (!_isW) tl('الحال: {0}', [_tabLabel]),
        if (widget.scope case TwPeriodScope(hideArchived: true)) tl('بلا الحركات المسوّاة (كالتقرير)'),
        if (_q.text.trim().isNotEmpty) tl('بحث: {0}', [_q.text.trim()]),
        tl('المجموع: {0} · {1}', [_money(_isW ? sums.x : sums.amount), tl(twCountText(sums.count))]),
      ];
      final title = _isW ? '$_title — $_subtitle' : _title;
      final subtitle = _isW ? null : _subtitle;
      final base = switch (widget.scope) {
        TwWithdrawalScope(:final wid) => 'transfers-w$wid',
        TwPotScope(:final via) || TwPeriodScope(:final via) => 'transfers-$via',
      };
      switch (how) {
        case 'pdf':
          await ReportExportActions.pdf(context,
              title: title, subtitle: subtitle, details: details, columns: t.columns, rows: t.rows, columnWeights: t.weights, fileNameBase: base, summary: t.summary);
        case 'excel':
          await ReportExportActions.csv(context,
              title: title, subtitle: subtitle, details: details, columns: t.columns, rows: t.rows, fileNameBase: base, summary: t.summary);
        default:
          await ReportExportActions.sharePdf(context,
              title: title, subtitle: subtitle, details: details, columns: t.columns, rows: t.rows, columnWeights: t.weights, fileNameBase: base, summary: t.summary);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final viaIcon = switch (widget.scope) {
      TwPotScope(:final via) || TwPeriodScope(:final via) => transferViaIcon(via),
      TwWithdrawalScope() => LucideIcons.arrowDownToLine300,
    };
    final shown = _shown;
    final ready = !_loading && !_failed && _data != null && (!_isW || _data!.found);
    return DesignSheet(
      key: const ValueKey('tw-list-sheet'),
      header: SheetHeaderBar(
        icon: viaIcon,
        title: _title,
        subtitle: _subtitle,
        onClose: () => Navigator.of(context).pop(),
      ),
      body: _body(shown),
      footer: ready && shown.isNotEmpty
          ? Padding(
              key: const ValueKey('tw-list-export'),
              padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.lg),
              child: RpExportBar(
                onPdf: _busy ? null : () => _export('pdf'),
                onExcel: _busy ? null : () => _export('excel'),
                onShare: _busy ? null : () => _export('share'),
              ),
            )
          : null,
    );
  }

  Widget _body(List<TwListItem> shown) {
    if (_loading) {
      return Padding(
        key: const ValueKey('tw-list-loading'),
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.textMid)),
          const SizedBox(width: Sp.sm),
          Text(tl('يقرأ الحوالات…'), style: AppType.body(color: AppColors.textMid)),
        ]),
      );
    }
    if (_failed || _data == null) {
      return Padding(
        key: const ValueKey('tw-list-error'),
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Column(children: [
          Text(tl('تعذّرت قراءة الحوالات — لم يُعرض شيء ناقص.'), textAlign: TextAlign.center, style: AppType.body(color: AppColors.error)),
          const SizedBox(height: Sp.md),
          OutlinedButton.icon(
            key: const ValueKey('tw-list-retry'),
            onPressed: _load,
            icon: const Icon(LucideIcons.rotateCw300, size: 16),
            label: Text(tl('أعد المحاولة')),
          ),
        ]),
      );
    }
    final d = _data!;
    if (_isW && !d.found) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Text(tl('هذا السحب أُلغي — لا حوالات تقابله.'), textAlign: TextAlign.center, style: AppType.body(color: AppColors.textMid)),
      );
    }
    final all = twListSums(_all);
    final sums = twListSums(shown);
    final mismatch = _mismatch;
    final counts = {for (final t in TwListTab.values) t: twListPick(_all, t).length};
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Totals(isW: _isW, isPot: widget.scope is TwPotScope, all: all),
      if (!_isW) ...[
        const SizedBox(height: Sp.md),
        SheetSegmented(
          key: const ValueKey('tw-list-tabs'),
          labels: [
            tl('لم تُسحب ({0})', [counts[TwListTab.pending]]),
            tl('الكلّ ({0})', [counts[TwListTab.all]]),
            tl('سُحبت ({0})', [counts[TwListTab.withdrawn]]),
          ],
          selectedIndex: TwListTab.values.indexOf(_tab),
          onSelect: (i) => setState(() => _tab = TwListTab.values[i]),
        ),
      ],
      if (_all.length > 6) ...[
        const SizedBox(height: Sp.md),
        SheetSearchField(
          key: const ValueKey('tw-list-search'),
          controller: _q,
          hint: Sees.usernames ? tl('بحث بالاسم أو اليوزر أو الموظّف') : tl('بحث بالاسم أو الموظّف'),
          onChanged: (_) => setState(() {}),
        ),
      ],
      if (mismatch != null) ...[
        const SizedBox(height: Sp.sm),
        Container(
          key: const ValueKey('tw-list-mismatch'),
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
          decoration: BoxDecoration(color: AppColors.warningSoftBg, borderRadius: BorderRadius.circular(R.sm)),
          child: Text(mismatch, style: AppType.micro(color: AppColors.warningOnSoft)),
        ),
      ],
      if (!d.namesOk) ...[
        const SizedBox(height: Sp.sm),
        Text(tl('تعذّر جلب بعض الأسماء الآن — يظهر اليوزر بدلها.'),
            key: const ValueKey('tw-list-names'), style: AppType.micro(color: AppColors.textMid)),
      ],
      const SizedBox(height: Sp.md),
      if (shown.isEmpty)
        Padding(
          key: const ValueKey('tw-list-empty'),
          padding: const EdgeInsets.symmetric(vertical: 28),
          child: Text(
            _q.text.trim().isNotEmpty
                ? tl('لا حوالة تطابق «{0}»', [_q.text.trim()])
                : switch (_tab) {
                    TwListTab.pending => tl('لا شيء برصيد هذه الطريقة — كلّ ما وصل سُحب للصندوق.'),
                    TwListTab.withdrawn => tl('لم يُسحب شيءٌ من هذه الحوالات بعد.'),
                    TwListTab.all => tl('لا حوالات.'),
                  },
            textAlign: TextAlign.center,
            style: AppType.body(color: AppColors.textMid),
          ),
        )
      else
        Container(
          key: const ValueKey('tw-list'),
          padding: const EdgeInsets.symmetric(horizontal: Sp.md),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < shown.length; i++) ...[
              if (i > 0) Divider(height: 1, thickness: 0.5, color: AppColors.divider),
              _Row(it: shown[i], usernames: Sees.usernames, withX: _isW),
            ],
          ]),
        ),
      if (_isW && d.unmatched > 0.5) ...[
        const SizedBox(height: Sp.sm),
        Text(tl('و{0} سُحب بلا حوالةٍ مسجّلة تقابله.', [_moneyUi(d.unmatched)]), style: AppType.micro(color: AppColors.textMid)),
      ],
      if (shown.isNotEmpty) ...[
        const SizedBox(height: Sp.md),
        Container(
          key: const ValueKey('tw-list-sum'),
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
          decoration: BoxDecoration(color: AppColors.brandSoftBg, borderRadius: BorderRadius.circular(R.md)),
          child: Row(children: [
            Expanded(
              child: Text(
                '${tl(twCountText(sums.count))}${_q.text.trim().isEmpty ? '' : tl(' (بالبحث)')}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppType.body(color: AppColors.textMid),
              ),
            ),
            Text(_moneyUi(_isW ? sums.x : (_tab == TwListTab.pending ? sums.pending : sums.amount)),
                style: AppType.bodyBold(color: AppColors.textHi)),
          ]),
        ),
      ],
    ]);
  }
}

/// ثلاثة أرقام فوق القائمة — من القائمة كلّها (لا الشريحة): ما وصل، وما سُحب، وما بقي؛ وللسحب ما غطّاه وعدده.
class _Totals extends StatelessWidget {
  const _Totals({required this.isW, required this.isPot, required this.all});
  final bool isW;
  final bool isPot;
  final TwListSums all;

  @override
  Widget build(BuildContext context) {
    final cells = isW
        ? [
            (tl('سُحب بهذا السحب'), _moneyUi(all.x), AppColors.success),
            (tl('عدد الحوالات'), '${all.count}', AppColors.textHi),
          ]
        : [
            (isPot ? tl('وصل') : tl('وصل بالفترة'), _moneyUi(all.amount), AppColors.textHi),
            (tl('سُحب للصندوق'), _moneyUi(all.withdrawn), AppColors.success),
            (tl('لم يُسحب'), _moneyUi(all.pending), all.pending > 0.5 ? AppColors.warning : AppColors.textHi),
          ];
    return Row(key: const ValueKey('tw-list-totals'), children: [
      for (var i = 0; i < cells.length; i++) ...[
        if (i > 0) const SizedBox(width: Sp.x6),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: Sp.xs, vertical: Sp.sm),
            decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
            child: Column(children: [
              Text(cells[i].$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid)),
              const SizedBox(height: 2),
              // الرقم كاملاً بسطرٍ واحد: يصغر بالخانة الضيّقة (٣٢٠ وخطٌّ كبير) ولا يُقصّ
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(cells[i].$2, maxLines: 1, style: AppType.bodyBold(color: cells[i].$3)),
              ),
            ]),
          ),
        ),
      ],
    ]);
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.it, required this.usernames, required this.withX});
  final TwListItem it;
  final bool usernames;
  final bool withX;

  @override
  Widget build(BuildContext context) {
    final name = it.nameFor(usernames: usernames);
    final user = it.userFor(usernames: usernames);
    final amount = withX && it.x != null ? it.x! : it.amount;
    return Padding(
      key: ValueKey('tw-list-item-${it.id ?? 's${it.saleId}'}'),
      padding: const EdgeInsets.symmetric(vertical: Sp.md),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(LucideIcons.users300, size: 16, color: AppColors.textMid),
        ),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // الاسم العربيّ ثمّ اليوزر (المالك: «العربي ومن ثم اليوزر») — اليوزر معزولٌ و«· اليوزر» لا ينكسر عن نقطته
            Text.rich(TextSpan(children: [
              TextSpan(text: name, style: AppType.bodyStrong(color: AppColors.textHi)),
              if (user != null) TextSpan(text: ' ·\u00A0\u2066$user\u2069', style: AppType.body(color: AppColors.textMid)),
            ])),
            const SizedBox(height: 2),
            Text(
              '${tl(twCoverOpLabel(it.op))} · \u2066${twDayTime(it.atMs)}\u2069 ·\u00A0${tl('بيد {0}', [twByText(it)]).replaceAll(' ', '\u00A0')}',
              style: AppType.micro(color: AppColors.textMid),
            ),
            const SizedBox(height: Sp.x6),
            _StatePill(label: twStateText(it), tone: _stateTone(it.state)),
          ]),
        ),
        const SizedBox(width: Sp.sm),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(_moneyUi(amount),
              maxLines: 1,
              style: AppType.bodyBold(color: amount < 0 ? AppColors.error : AppColors.textHi)),
          if (withX && it.partialX)
            Text(tl('من {0}', [_moneyUi(it.amount)]), maxLines: 1, style: AppType.micro(color: AppColors.textMid)),
        ]),
      ]),
    );
  }
}

/// حال الحوالة حبّةً بلون حالها — كـ[ToneChip] لكنّها تنكسر سطرين ولا تُختصر («سُحب … · باقي …» على ٣٢٠ وخطٍّ كبير).
class _StatePill extends StatelessWidget {
  const _StatePill({required this.label, required this.tone});
  final String label;
  final AppTone tone;

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('tw-list-state'),
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 3),
        decoration: BoxDecoration(
          color: tone.softBg,
          borderRadius: BorderRadius.circular(R.md),
          border: Border.all(color: tone.softBorder),
        ),
        child: Text(label, style: AppType.pillLabel(color: tone.onSoft).copyWith(letterSpacing: 0)),
      );
}
