import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/balance_reports_api.dart';
import '../../core/util/format.dart';
import '../../core/widgets/design_sheet.dart';
import '../../services/balance_sub_names.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'balance_period_screen.dart';
import 'balance_reports_screen.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// البحث بكلّ الفترات (٢٨ نوفمبر — وكيلٌ عبر المالك: «ميزة البحث داخل كل الفترات مجتمعة… يكلي هذا اليوزر تابع ليا فترة وفلوسه ارباح ام
/// رصيد»): حركات المشترك (يوزره أو اسمه العربيّ — الخادم يطابق الاثنين) تحت فتراتها، الأحدث أوّلاً — رأس كلّ فترةٍ عنوانها وحالها
/// وعدد حركاتها ويفتحها؛ وكلّ حركةٍ بحالها: «أُضيف إلى «المحصَّل»» أو «بعد الإغلاق — صار ربح» أو دينٌ باقٍ؛ ثمّ ما دخل «خارج حساب
/// الشحن». صفحاتٌ من الخادم بـ«عرض المزيد» كحركات الفترة، والأسماء من [BalanceSubNames] كقائمة الفترة. مطابقٌ للموقع (SearchResults).
class BalanceSearchView extends StatefulWidget {
  const BalanceSearchView({super.key, required this.controller, required this.q, required this.onOpen, this.nowMs});

  final BalanceReportsController controller;
  final String q;

  /// «فتح الفترة» من رأسها — الفترة من ملخّص البحث نفسه.
  final void Function(BalancePeriod p) onOpen;
  final int? nowMs;

  @override
  State<BalanceSearchView> createState() => _BalanceSearchViewState();
}

class _BalanceSearchViewState extends State<BalanceSearchView> {
  List<BalanceSearchHit> _items = const [];
  BalanceSearchPage? _first;
  int _total = 0;
  int _want = BalanceReportsApi.firstShown;
  bool _loading = true;
  bool _busy = false;
  bool _failed = false;
  String? _firstError;

  /// كلّ قراءةٍ بجيلها: ردٌّ يصل بعد بحثٍ أحدث يُهمل.
  int _gen = 0;

  late final BalanceSubNames _names = BalanceSubNames(companyKey: widget.controller.companyKey);

  @override
  void initState() {
    super.initState();
    _fill(fromStart: true);
  }

  /// يملأ النتائج حتى ما يُعرض ([_want]) — من أوّلها ([fromStart]) أو بعد ما حُمل.
  Future<void> _fill({required bool fromStart}) async {
    final gen = ++_gen;
    setState(() {
      _busy = true;
      _failed = false;
    });
    final acc = fromStart ? <BalanceSearchHit>[] : List<BalanceSearchHit>.of(_items);
    final seen = {for (final h in acc) h.move.key};
    var total = fromStart ? 0 : _total;
    var first = fromStart ? null : _first;
    String? error;
    while (true) {
      final r = await BalanceReportsApi.search(widget.q, offset: acc.length, companyKey: widget.controller.companyKey);
      if (!mounted || gen != _gen) return;
      if (!r.ok) {
        error = r.message ?? tl('تعذّر البحث الآن');
        break;
      }
      final page = r.data!;
      if (page.offset == 0 || first == null) first = page;
      total = page.total;
      var added = 0;
      for (final h in page.items) {
        if (seen.add(h.move.key)) {
          acc.add(h);
          added++;
        }
      }
      // صفحةٌ فارغة (أو كلّها مكرّرة) تُنهي القائمة — لا دوران
      if (page.items.isEmpty || added == 0) {
        total = acc.length;
        break;
      }
      if (acc.length >= total || acc.length >= _want) break;
    }
    setState(() {
      _busy = false;
      _loading = false;
      if (error != null && acc.isEmpty) {
        _firstError = error;
        _items = const [];
        _total = 0;
      } else {
        _firstError = null;
        _failed = error != null;
        _items = acc;
        _first = first;
        _total = error != null ? (total > acc.length ? total : acc.length + 1) : total;
      }
    });
    unawaited(_loadNames());
  }

  Future<void> _loadNames() async {
    if (_items.isEmpty) return;
    if (await _names.fill(BalanceSubNames.usersOf(_items.map((h) => h.move))) && mounted) setState(() {});
  }

  String? _nameOf(BalanceMove m) => switch (m) {
        BalanceActMove() => _names.of(m.username),
        BalancePayMove() => _names.of(m.username),
        _ => null,
      };

  void _more() {
    final next = (_want < _items.length ? _want : _items.length) + BalanceReportsApi.showStep;
    setState(() => _want = next);
    if (_items.length < next && _items.length < _total) _fill(fromStart: false);
  }

  Widget _box(Widget child) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.xl),
        child: Center(child: child),
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (_firstError != null) {
      return _box(
        Column(
          key: const ValueKey('bal-gsearch-error'),
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_firstError!, textAlign: TextAlign.center, style: AppType.body(color: AppColors.textMid)),
            const SizedBox(height: Sp.sm),
            TextButton.icon(
              key: const ValueKey('bal-gsearch-retry'),
              onPressed: () {
                setState(() => _loading = true);
                _fill(fromStart: true);
              },
              icon: const Icon(LucideIcons.refreshCw300, size: 16),
              label: Text(tl('أعد المحاولة')),
            ),
          ],
        ),
      );
    }
    if (_loading && _items.isEmpty) {
      return _box(const SizedBox(key: ValueKey('bal-gsearch-loading'), width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4)));
    }
    final first = _first;
    final notice = first?.nameSearch == null
        ? null
        : BalanceNameNotice(
            key: const ValueKey('bal-name-notice'),
            state: first!.nameSearch!,
            onRetry: () {
              setState(() => _loading = true);
              _fill(fromStart: true);
            },
          );
    if (_items.isEmpty) {
      return Column(
        key: const ValueKey('bal-gsearch-results'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (notice != null) notice,
          _box(Text(tl('لا حركة بهذا الاسم أو اليوزر في أيّ فترة'),
              key: const ValueKey('bal-gsearch-empty'), textAlign: TextAlign.center, style: AppType.body(color: AppColors.textMid))),
        ],
      );
    }
    final shown = _want < _items.length ? _want : _items.length;
    final hasMore = shown < _items.length || _items.length < _total;
    Widget? footer;
    if (_busy) {
      footer = _foot(key: const ValueKey('bal-gsearch-busy'), child: const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2)));
    } else if (_failed) {
      footer = _foot(
        key: const ValueKey('bal-gsearch-more-retry'),
        onTap: () => _fill(fromStart: false),
        icon: LucideIcons.refreshCw300,
        label: tl('تعذّر تحميل المزيد — أعد المحاولة'),
        color: AppTone.danger.onSoft,
      );
    } else if (hasMore) {
      footer = _foot(
          key: const ValueKey('bal-gsearch-more'),
          onTap: _more,
          icon: LucideIcons.chevronDown300,
          label: tl('عرض المزيد ({0} من {1})', [shown, _total]),
          color: AppColors.brand);
    } else if (shown > BalanceReportsApi.firstShown) {
      footer = _foot(
        key: const ValueKey('bal-gsearch-less'),
        onTap: () => setState(() => _want = BalanceReportsApi.firstShown),
        icon: LucideIcons.chevronUp300,
        label: tl('عرض أقلّ'),
        color: AppColors.textMid,
      );
    }
    // الحركات تحت مجموعاتها بترتيب الخادم (فترةً فترة، ثمّ «خارج حساب الشحن») — ما حُمل منها
    final groups = <({int? id, List<BalanceMove> rows})>[];
    for (final h in _items.take(shown)) {
      if (groups.isEmpty || groups.last.id != h.periodId) {
        groups.add((id: h.periodId, rows: [h.move]));
      } else {
        groups.last.rows.add(h.move);
      }
    }
    return Column(
      key: const ValueKey('bal-gsearch-results'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (notice != null) ...[notice, const SizedBox(height: Sp.sm)],
        if (first != null)
          Text(balanceSearchSummary(first.groups), key: const ValueKey('bal-gsearch-summary'), style: AppType.microBold(color: AppColors.textMid)),
        if (first != null && first.subscribers.isNotEmpty) ...[
          const SizedBox(height: Sp.sm),
          _subscriberTotals(first),
        ],
        for (final g in groups) ...[
          const SizedBox(height: Sp.sm),
          _head(g.id, first),
          for (var i = 0; i < g.rows.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: AppColors.divider),
            BalanceMoveRow(
                key: ValueKey('bal-move-${g.rows[i].key}'), move: g.rows[i], name: _nameOf(g.rows[i]), nowMs: widget.nowMs, explain: true, showDay: true),
          ],
        ],
        if (footer != null) ...[
          const SizedBox(height: Sp.xs),
          Divider(height: 1, thickness: 1, color: AppColors.divider),
          footer,
        ],
      ],
    );
  }

  /// مجموع كلّ مشترك بكلّ الفترات (٢٨ نوفمبر — المالك: «نعم هم سوي» على «كم دخل بالمحصَّل، وكم صار ربح، وكم باقي دين»): بطاقةٌ لكلّ
  /// مشترك (حتى [balanceSubsShown]) — الاسم العربيّ ثمّ اليوزر، والأرقام الثلاثة دائماً، وما سواها حين يوجد. الأرقام من الخادم.
  Widget _subscriberTotals(BalanceSearchPage first) {
    final shown = first.subscribers.take(balanceSubsShown).toList();
    final total = first.subscribersTotal > shown.length ? first.subscribersTotal : first.subscribers.length;
    final more = total - shown.length;
    Widget cell(String label, double value, AppTone tone, String key) => Container(
          key: ValueKey(key),
          padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.x6),
          decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.sm)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: AppType.micro(color: tone.onSoft)),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(balanceIqd(value), maxLines: 1, style: AppType.bodyBold(color: tone.onSoft).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
              ),
            ],
          ),
        );
    return Container(
      key: const ValueKey('bal-gsearch-subs'),
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(R.sm), border: Border.all(color: AppColors.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(LucideIcons.users300, size: 15, color: AppColors.textLow),
              const SizedBox(width: Sp.x6),
              Expanded(
                child: Text(shown.length == 1 ? tl('مجموع المشترك بكلّ الفترات') : tl('مجموع كلّ مشترك بكلّ الفترات'),
                    key: const ValueKey('bal-gsearch-subs-title'), style: AppType.bodyBold(color: AppColors.textHi)),
              ),
            ],
          ),
          for (var i = 0; i < shown.length; i++) ...[
            if (i > 0) Divider(height: Sp.lg, thickness: 1, color: AppColors.divider) else const SizedBox(height: Sp.sm),
            Builder(builder: (context) {
              final s = shown[i];
              final name = s.username == null ? null : _names.of(s.username!);
              return Column(
                key: ValueKey('bal-gsearch-sub-${s.sub}'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: Sp.x6,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (name != null) Text(name, key: const ValueKey('bal-sub-name'), style: AppType.bodyBold(color: AppColors.textHi)),
                      Text(s.username ?? '—',
                          textDirection: TextDirection.ltr,
                          style: name != null ? AppType.body(color: AppColors.textMid).copyWith(fontWeight: FontWeight.w600) : AppType.bodyBold(color: AppColors.textHi)),
                    ],
                  ),
                  const SizedBox(height: Sp.x6),
                  // الأرقام الثلاثة: صفٌّ واحد، وتنزل تحت بعضها حين يضيق العرض أو يكبر الخطّ — لا قصّ
                  LayoutBuilder(
                    builder: (context, box) {
                      final cells = [
                        cell(tl('دخل بالمحصَّل'), s.collected, AppTone.success, 'bal-sub-collected'),
                        cell(tl('صار ربح'), s.profit, AppTone.brand, 'bal-sub-profit'),
                        cell(tl('باقي دين'), s.debtOpen, s.debtOpen > 0 ? AppTone.danger : AppTone.neutral, 'bal-sub-debt'),
                      ];
                      final cols = box.maxWidth >= 330 ? 3 : (box.maxWidth >= 220 ? 2 : 1);
                      final w = (box.maxWidth - Sp.x6 * (cols - 1)) / cols;
                      return Wrap(spacing: Sp.x6, runSpacing: Sp.x6, children: [for (final c in cells) SizedBox(width: w, child: c)]);
                    },
                  ),
                  if (s.outside > 0 || s.twPending > 0 || s.oldOpen > 0) ...[
                    const SizedBox(height: Sp.x6),
                    Column(
                      key: const ValueKey('bal-sub-extra'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (s.outside > 0) Text(tl('خارج حساب الشحن: {0}', [balanceIqd(s.outside)]), style: AppType.micro(color: AppColors.textMid)),
                        if (s.twPending > 0) Text(tl('بالحوالات — لم تُسحب بعد: {0}', [balanceIqd(s.twPending)]), style: AppType.micro(color: AppColors.textMid)),
                        if (s.oldOpen > 0) Text(tl('دين باقٍ من خارج حساب الشحن: {0}', [balanceIqd(s.oldOpen)]), style: AppType.micro(color: AppColors.textMid)),
                      ],
                    ),
                  ],
                ],
              );
            }),
          ],
          if (more > 0) ...[
            const SizedBox(height: Sp.sm),
            Text(tl('و{0} مشتركاً آخر — اكتب الاسم أدقّ لمجموعٍ واحد', [formatIQD(more)]),
                key: const ValueKey('bal-gsearch-subs-more'), style: AppType.micro(color: AppColors.textMid)),
          ],
        ],
      ),
    );
  }

  /// رأس المجموعة: الفترة (عنوانها، حالها، عدد حركاتها، «فتح الفترة») — أو «خارج حساب الشحن» وشرحه. يلتفّ ولا يُقصّ.
  Widget _head(int? id, BalanceSearchPage? first) {
    final p = first?.periodOf(id);
    final count = first?.countOf(id) ?? 0;
    final box = BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.sm));
    if (p == null) {
      return Container(
        key: const ValueKey('bal-gsearch-outside'),
        padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.x6),
        decoration: box,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: Sp.sm,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(LucideIcons.arrowLeftRight300, size: 14, color: AppColors.textLow),
                Text(tl('خارج حساب الشحن'), style: AppType.bodyBold(color: AppColors.textHi)),
                Text(tl('{0} حركة', [formatIQD(count)]), style: AppType.micro(color: AppColors.textMid)),
              ],
            ),
            const SizedBox(height: 2),
            Text(balanceOutsideHint, style: AppType.micro(color: AppColors.textMid)),
          ],
        ),
      );
    }
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('bal-gsearch-open-${p.id}'),
        borderRadius: BorderRadius.circular(R.sm),
        onTap: () => widget.onOpen(p),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.x6),
          decoration: box,
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: Sp.sm,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(LucideIcons.wallet300, size: 14, color: AppColors.textLow),
                    Text(balancePeriodTitle(p, nowMs: widget.nowMs), style: AppType.bodyBold(color: AppColors.textHi)),
                    ToneChip(label: p.state.label, tone: balanceStateTone(p.state), dense: true),
                    Text(tl('{0} حركة', [formatIQD(count)]), style: AppType.micro(color: AppColors.textMid)),
                  ],
                ),
              ),
              const SizedBox(width: Sp.x6),
              Text(tl('فتح الفترة'), style: AppType.microBold(color: AppColors.brand)),
              Icon(tlChevronFwd, size: 15, color: AppColors.brand),
            ],
          ),
        ),
      ),
    );
  }

  Widget _foot({Key? key, VoidCallback? onTap, IconData? icon, String? label, Color? color, Widget? child}) {
    return InkWell(
      key: key,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
          child: Center(
            child: child ??
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                        child: Text(label!, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: AppType.bodyBold(color: color))),
                    const SizedBox(width: Sp.x6),
                    Icon(icon, size: 16, color: color),
                  ],
                ),
          ),
        ),
      ),
    );
  }
}
