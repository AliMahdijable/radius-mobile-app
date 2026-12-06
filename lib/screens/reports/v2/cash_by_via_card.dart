import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/transfer_pay_api.dart';
import '../../../core/util/format.dart';
import '../../../services/permissions_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../settlements/transfer_list_sheet.dart';
import '../../settlements/transfer_pots.dart' show transferViaIcon;
import '../../settlements/tw_cover_line.dart';
import 'report_kit.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «المستلم حسب الطريقة» في التقرير الماليّ (٢٣ نوفمبر — «الحوالات»، كالموقع CashByViaCard): المجموع نفسه (الربح لا
/// يتغيّر)، مقسوماً كاش/زين كاش/ماستر/أخرى — يظهر حين يرسل الخادم `cash_by_via` (حوالةٌ بالفترة)، وتحته ما سُحب للصندوق بالفترة
/// ورصيد الحوالات الآن (٢٦ نوفمبر: من ردّ التقرير نفسه [tw] حين يرسله، وإلّا من «تسوية الحساب»).
/// «لمن السحب» (٢٩ نوفمبر): فترةٌ فيها سحبٌ بلا حوالةٍ جديدة (وصلت قبلها وسُحبت فيها — «اليوم» يوم السحب) ⇒ [byVia] null والبطاقة
/// بسطر «سُحب من الحوالات بالفترة · لمن؟» وحده — وإلّا بقي السحب بلا جواب «مال منو» في التقرير.
class CashByViaCard extends StatefulWidget {
  const CashByViaCard({
    super.key,
    required this.byVia,
    required this.total,
    this.tw,
    this.showPending = true,
    this.from,
    this.to,
    this.drill,
    this.hideArchived = false,
  });

  /// null: لا حوالة وصلت بالفترة — البطاقة لسحوباتها وحدها (لا تقسيم ولا مجموع).
  final CashByViaData? byVia;

  /// false: بطاقة «رصيد الحوالات» بأزرارها تحت هذه (التقرير الماليّ، ٢٦ نوفمبر) ⇒ لا سطر مجموعٍ مكرَّر هنا ولا طلب رصيد.
  final bool showPending;

  /// `kpis.tw` (٢٦ نوفمبر) — null: الخادم لم يرسله (فلتر موظّفٍ/نوع، أو لا سحب ولا رصيد).
  final FinanceTwData? tw;

  /// بطاقة «الإيراد النقدي» نفسها — المجموع لا يتغيّر.
  final num total;

  /// فترة التقرير (أيّامٌ تقويميّة بتوقيت بغداد) — بها يفتح «سُحب من الحوالات بالفترة» سحوباتها وما غطّاه كلٌّ منها («لمن السحب»).
  final DateTime? from;
  final DateTime? to;

  /// «حوالات الطريقة» (٦ ديسمبر): الطريقة تفتح حوالات الفترة — حين يصف رقمُها الصفحةَ كلّها (بلا فلتر موظّفٍ ولا نوعٍ ولا مدير).
  /// false (فلاتر) ⇒ تلميح «امسح الفلاتر»؛ null ⇒ لا شيء.
  final bool? drill;

  /// التقرير بلا «مع الأرشيف» ⇒ قائمته مثله بلا ما دخل تسويةً فعّالة.
  final bool hideArchived;

  @override
  State<CashByViaCard> createState() => _CashByViaCardState();
}

class _CashByViaCardState extends State<CashByViaCard> {
  num? _potsTotal;
  bool _asked = false;

  // «لمن السحب» (٢٩ نوفمبر — المالك: «لا بالتقارير ولا بالتسويه يكول ولا الفتره الزمنيه مال منو»): سطر «سُحب … بالفترة» يفتح
  // سحوبات الفترة (أحدث ٢٠٠ سحب) وتحت كلٍّ الحوالات التي غطّاها — بصلاحيّة «تسوية الحساب» وحدها (السحوبات منها).
  bool _wOpen = false;
  bool _wLoading = false;
  bool _wFailed = false;
  TransferPotsData? _wData;
  Map<int, TwCover> _wCovers = const {};
  int _wGen = 0;

  bool get _canList => widget.from != null && widget.to != null && Perms.has('settlements.view');

  static DateTime _dayOf(DateTime d) => DateTime.utc(d.year, d.month, d.day);

  /// السحب (لا سطر الإلغاء) بيومٍ من الفترة — يوم بغداد.
  bool _inPeriod(TransferWithdrawalData w) {
    final at = w.createdAt;
    final f = widget.from;
    final t = widget.to;
    if (at == null || f == null || t == null || w.isVoidRow) return false;
    final b = at.toUtc().add(const Duration(hours: 3));
    final day = DateTime.utc(b.year, b.month, b.day);
    return !day.isBefore(_dayOf(f)) && !day.isAfter(_dayOf(t));
  }

  Future<void> _toggleW() async {
    setState(() => _wOpen = !_wOpen);
    if (!_wOpen || _wData != null || _wLoading) return;
    final gen = ++_wGen;
    setState(() {
      _wLoading = true;
      _wFailed = false;
    });
    final d = await TransferPayApi.pots(limit: 200);
    if (!mounted || gen != _wGen) return;
    if (d == null) {
      setState(() {
        _wLoading = false;
        _wFailed = true;
      });
      return;
    }
    final ids = [
      for (final w in d.withdrawals)
        if (_inPeriod(w) && !w.voided) w.id,
    ];
    final c = ids.isEmpty ? const <int, TwCover>{} : (await TransferPayApi.covers(ids) ?? const <int, TwCover>{});
    if (!mounted || gen != _wGen) return;
    setState(() {
      _wData = d;
      _wCovers = c;
      _wLoading = false;
    });
  }

  @override
  void initState() {
    super.initState();
    _askPots();
  }

  @override
  void didUpdateWidget(CashByViaCard old) {
    super.didUpdateWidget(old);
    _askPots();
    // فترةٌ أخرى ⇒ سحوباتها من جديد حين تُفتح
    if (old.from != widget.from || old.to != widget.to || old.tw?.withdrawn != widget.tw?.withdrawn) {
      _wGen++;
      _wOpen = false;
      _wLoading = false;
      _wFailed = false;
      _wData = null;
      _wCovers = const {};
    }
  }

  /// رصيد الحوالات الآن (صلاحيّة «تسوية الحساب») حين لا يحمله ردّ التقرير — تعذّر/لا صلاحيّة ⇒ لا سطر. مرّةً للبطاقة.
  void _askPots() {
    if (!widget.showPending || widget.tw != null || _asked) return;
    _asked = true;
    TransferPayApi.pots().then((p) {
      if (mounted && p != null) setState(() => _potsTotal = p.total);
    });
  }

  /// سحوبات الفترة — كلٌّ بتاريخه ومبلغه وتحته الحوالات التي غطّاها.
  Widget _withdrawalsBox(String cur) {
    Widget note(String t, {bool error = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: Sp.sm),
          child: Text(t, style: AppType.micro(color: error ? AppColors.error : AppColors.textMid)),
        );
    final d = _wData;
    final list = d == null ? const <TransferWithdrawalData>[] : [for (final w in d.withdrawals) if (_inPeriod(w)) w];
    // ٢٠٠ سحبٍ ولم نبلغ أوّل الفترة ⇒ قد يكون قبلها ما لم يُعرض
    final cut = d != null && d.withdrawals.length >= 200 && d.withdrawals.every((w) => w.createdAt == null || !_inPeriodBefore(w));
    return Container(
      key: const ValueKey('finance-tw-withdrawn-list'),
      margin: const EdgeInsets.only(top: Sp.xxs),
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.xxs),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(R.md),
      )),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_wLoading)
          note(tl('يقرأ السحوبات…'))
        else if (_wFailed)
          note(tl('تعذّرت قراءة السحوبات — افتح «تسوية الحساب».'), error: true)
        else if (list.isEmpty)
          note(tl('لا سحب بهذه الفترة في آخر السحوبات — افتح «تسوية الحساب».'))
        else
          for (var i = 0; i < list.length; i++) ...[
            if (i > 0) Divider(height: 1, color: AppColors.divider),
            _PeriodWithdrawal(w: list[i], cover: list[i].voided ? null : _wCovers[list[i].id], cur: cur),
          ],
        if (cut) note(tl('يُعرض أحدث ٢٠٠ سحب — الأقدم في «تسوية الحساب».')),
      ]),
    );
  }

  /// سحبٌ قبل أوّل يومٍ في الفترة (لمعرفة هل بلغت القائمة أوّلها).
  bool _inPeriodBefore(TransferWithdrawalData w) {
    final at = w.createdAt;
    final f = widget.from;
    if (at == null || f == null) return false;
    final b = at.toUtc().add(const Duration(hours: 3));
    return DateTime.utc(b.year, b.month, b.day).isBefore(_dayOf(f));
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    const cur = kCurrencyCode;
    final byVia = widget.byVia;
    final rows = byVia == null ? const <({String key, String via, String label, num sum, int? count})>[] : byVia.rows(widget.total);
    final canDrill = widget.drill == true && widget.from != null && widget.to != null && Perms.has('settlements.view');
    final tw = widget.tw;
    final potsTotal = tw != null ? tw.pendingNow : _potsTotal;
    String sm(num v) => '${v < 0 ? '-' : ''}${formatIQD(v.round())}';
    Widget line(IconData icon, String label, String value, {bool strong = false, String? hint}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: Sp.x6),
          child: Row(children: [
            Icon(icon, size: 18, color: AppColors.textMid),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Text.rich(
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                TextSpan(children: [
                  TextSpan(text: label, style: strong ? AppType.bodyBold(color: AppColors.textHi) : AppType.body(color: AppColors.textHi)),
                  if (hint != null) TextSpan(text: '  $hint', style: AppType.micro(color: AppColors.textLow)),
                ]),
              ),
            ),
            const SizedBox(width: Sp.sm),
            Text(value, style: strong ? AppType.bodyBold(color: AppColors.textHi) : AppType.bodyStrong(color: AppColors.textHi)),
          ]),
        );
    return RpCard(
      key: const ValueKey('finance-cash-by-via'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RpTitle(icon: LucideIcons.wallet300, title: byVia == null ? tl('السحب من الحوالات') : tl('المستلم حسب الطريقة'), tone: RpTone.money),
          const SizedBox(height: Sp.sm),
          for (final r in rows)
            if (canDrill && r.via != 'cash')
              // «حوالات الطريقة» (٦ ديسمبر): الحوالة تفتح أسماء من حوّلها بالفترة (الكاش كما هو)
              InkWell(
                key: ValueKey('finance-via-open-${r.key}'),
                onTap: () => showTransferListSheet(
                  context,
                  TwPeriodScope(
                    key: r.key,
                    label: r.label,
                    via: r.via,
                    from: widget.from!,
                    to: widget.to!,
                    expect: r.sum,
                    hideArchived: widget.hideArchived,
                  ),
                ),
                borderRadius: BorderRadius.circular(R.sm),
                child: Row(children: [
                  Expanded(
                    child: line(transferViaIcon(r.via), r.label, '$cur ${formatIQD(r.sum.round())}', hint: r.count == null ? null : '(${r.count})'),
                  ),
                  const SizedBox(width: Sp.xxs),
                  Icon(tlChevronFwd, size: 15, color: AppColors.textLow),
                ]),
              )
            else
              line(r.via == 'cash' ? LucideIcons.banknote300 : transferViaIcon(r.via), r.label, '$cur ${formatIQD(r.sum.round())}',
                  hint: r.count == null ? null : '(${r.count})'),
          if (byVia != null && byVia.transfers.isNotEmpty && (canDrill || widget.drill == false))
            Padding(
              key: const ValueKey('finance-via-hint'),
              padding: const EdgeInsets.only(top: Sp.xxs),
              child: Text(
                canDrill ? tl('اضغط الطريقة لترى من حوّل — وتصدّرها PDF أو Excel أو واتساب.') : tl('أسماء الحوالات تظهر بلا فلاتر — امسح الفلاتر لعرضها.'),
                style: AppType.micro(color: AppColors.textMid),
              ),
            ),
          if (byVia != null) ...[
            Divider(height: Sp.lg, color: AppColors.border),
            line(LucideIcons.sigma300, tl('المجموع (نفسه — الربح لا يتغيّر)'), '$cur ${formatIQD(widget.total.round())}', strong: true),
          ],
          // «الحوالات» (٢٦ نوفمبر): ما سحبته للصندوق بالفترة — داخلٌ في «المال المستلم» (البطاقة فوق)
          if (tw != null && tw.withdrawn != 0)
            KeyedSubtree(
              key: const ValueKey('finance-tw-withdrawn'),
              child: !_canList
                  ? line(LucideIcons.banknote300, tl('سُحب من الحوالات للصندوق بالفترة — داخلٌ في «المال المستلم»'), '$cur ${sm(tw.withdrawn)}')
                  : InkWell(
                      key: const ValueKey('finance-tw-withdrawn-toggle'),
                      onTap: _toggleW,
                      borderRadius: BorderRadius.circular(R.sm),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: Sp.x6),
                        child: Row(children: [
                          Icon(LucideIcons.banknote300, size: 18, color: AppColors.textMid),
                          const SizedBox(width: Sp.sm),
                          Expanded(
                            child: Text.rich(TextSpan(children: [
                              TextSpan(text: tl('سُحب من الحوالات للصندوق بالفترة — داخلٌ في «المال المستلم»'), style: AppType.body(color: AppColors.textHi)),
                              TextSpan(text: tl(' · لمن؟'), style: AppType.label(color: AppColors.info)),
                            ])),
                          ),
                          const SizedBox(width: Sp.sm),
                          Text('$cur ${sm(tw.withdrawn)}', style: AppType.bodyStrong(color: AppColors.textHi)),
                          const SizedBox(width: Sp.xxs),
                          Icon(_wOpen ? LucideIcons.chevronUp300 : LucideIcons.chevronDown300, size: 16, color: AppColors.textLow),
                        ]),
                      ),
                    ),
            ),
          if (tw != null && tw.withdrawn != 0 && _canList && _wOpen) _withdrawalsBox(cur),
          if (widget.showPending && (potsTotal ?? 0) != 0) ...[
            const SizedBox(height: Sp.sm),
            Container(
              key: const ValueKey('finance-transfer-pots-now'),
              padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
              decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
              child: Row(children: [
                Icon(LucideIcons.arrowLeftRight300, size: 18, color: AppColors.textMid),
                const SizedBox(width: Sp.sm),
                Expanded(
                  child: Text(tl('بالحوالات — لم تُسحب (الآن)، خارج «المال المستلم» حتى تسحبها'),
                      maxLines: 3, overflow: TextOverflow.ellipsis, style: AppType.muted(color: AppColors.textMid)),
                ),
                const SizedBox(width: Sp.sm),
                Text('$cur ${sm(potsTotal!)}', style: AppType.bodyBold(color: AppColors.brand)),
              ]),
            ),
          ],
        ],
      ),
    );
  }
}

/// سطر سحبٍ في سحوبات الفترة: «سحب من ماستر» · تاريخه · مبلغه (والملغى مشطوبٌ بـ«أُلغي») — وتحته «لمن السحب».
class _PeriodWithdrawal extends StatelessWidget {
  const _PeriodWithdrawal({required this.w, required this.cover, required this.cur});
  final TransferWithdrawalData w;
  final TwCover? cover;
  final String cur;

  @override
  Widget build(BuildContext context) {
    final at = w.createdAt?.toUtc().add(const Duration(hours: 3));
    final when = at == null
        ? ''
        : '${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')} '
            '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    return Padding(
      key: ValueKey('finance-tw-withdrawal-${w.id}'),
      padding: const EdgeInsets.symmetric(vertical: Sp.sm),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tl('سحب من {0}{1}', [w.label, w.voided ? tl(' · أُلغي') : '']), style: AppType.body(color: AppColors.textHi)),
              if (when.isNotEmpty || w.note != null)
                Text([if (when.isNotEmpty) '\u2066$when\u2069', if (w.note != null) w.note!].join(' · '),
                    style: AppType.micro(color: AppColors.textLow)),
            ]),
          ),
          const SizedBox(width: Sp.sm),
          Text('$cur ${formatIQD(w.amount.abs().round())}',
              style: AppType.bodyStrong(color: w.voided ? AppColors.textLow : AppColors.success).copyWith(
                decoration: w.voided ? TextDecoration.lineThrough : null,
                decorationColor: AppColors.textLow,
              )),
        ]),
        if (cover != null) TwCoverLine(cover: cover!, wid: w.id),
      ]),
    );
  }
}
