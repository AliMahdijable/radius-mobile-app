import 'dart:async';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/company_route.dart';
import '../../api/pay_fixes_api.dart';
import '../../api/payment_voids_api.dart';
import '../../api/transfer_pay_api.dart' show TwCover;
import '../../api/settlements_api.dart';
import '../../core/util/ar_date.dart';
import '../../core/util/format.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../reports/v2/report_kit.dart';
import 'settle_widgets.dart';
import 'tw_cover_line.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «البحث بكلّ التسويات» (٢٨ نوفمبر — المالك على «سجلّ التسويات»: «ماكو بحث هنا» ⇒ «ابلش»): الخانة ونتائجها.
///
/// [SettleSearchField]: النصّ يُرسل بعد ٣٥٠ms مقصوصاً، و✕ يمسحه؛ نصّ الإرشاد الكامل حيث يتّسع والقصير حيث يضيق (يُقاس بعرض
/// الحقل وخطّه الفعليّين) — فلا يُقصّ على هاتفٍ ٣٢٠ ولا بخطٍّ مكبَّر.
///
/// [SettleSearchView]: النتائج من الخادم على كلّ الحركات (لا المعروض)، صفحاتٍ من ٣٠ و«عرض المزيد». «الكلّ» (scope `all`): خلاصةٌ ثمّ
/// «الحساب الحاليّ» وكلّ تسويةٍ برأسها (رقمها، عدد ما طابق، تاريخها، ولمسه يفتحها [onOpen])؛ داخل فترةٍ أو تسوية: عددها وحده.
/// والحركات تحت أيّامها كقائمة الفترة، وحال التسديد الملغى بشارته — للعرض وحده: الإلغاء من الفترة نفسها.
class SettleSearchField extends StatefulWidget {
  const SettleSearchField({
    super.key,
    required this.hint,
    required this.shortHint,
    required this.onQuery,
    this.initial = '',
    this.fieldKey,
  });

  final String hint;
  final String shortHint;

  /// النصّ مقصوصاً بعد ٣٥٠ms من آخر حرف (وفوراً حين يُمسح بـ✕).
  final ValueChanged<String> onQuery;
  final String initial;

  /// مفتاح حقل النصّ (للاختبار).
  final Key? fieldKey;

  @override
  State<SettleSearchField> createState() => _SettleSearchFieldState();
}

class _SettleSearchFieldState extends State<SettleSearchField> {
  late final _c = TextEditingController(text: widget.initial);
  Timer? _t;
  late String _sent = widget.initial.trim();

  @override
  void dispose() {
    _t?.cancel();
    _c.dispose();
    super.dispose();
  }

  void _changed(String v) {
    setState(() {});
    _t?.cancel();
    _t = Timer(const Duration(milliseconds: 350), () {
      final q = v.trim();
      if (!mounted || q == _sent) return;
      _sent = q;
      widget.onQuery(q);
    });
  }

  void _clear() {
    _t?.cancel();
    _c.clear();
    setState(() {});
    if (_sent.isNotEmpty) {
      _sent = '';
      widget.onQuery('');
    }
  }

  /// هل يتّسع [s] بخطّ الإرشاد في [width]؟
  bool _fits(BuildContext context, String s, double width) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: AppType.body()),
      textDirection: TextDirection.rtl,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    return tp.width <= width;
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      height: H.search,
      padding: const EdgeInsetsDirectional.only(start: Sp.md, end: Sp.xs),
      decoration: BoxDecoration(
        color: AppColors.surfaceInput,
        borderRadius: BorderRadius.circular(R.icon),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Icon(LucideIcons.search300, size: 17, color: AppColors.textLow),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) => TextField(
                key: widget.fieldKey,
                controller: _c,
                onChanged: _changed,
                textInputAction: TextInputAction.search,
                style: AppType.body(color: AppColors.textHi),
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: _fits(context, widget.hint, c.maxWidth) ? widget.hint : widget.shortHint,
                  hintStyle: AppType.body(color: AppColors.textPlaceholder),
                ),
              ),
            ),
          ),
          if (_c.text.isNotEmpty)
            IconButton(
              key: widget.fieldKey == null ? null : ValueKey('${(widget.fieldKey as ValueKey).value}-clear'),
              tooltip: tl('مسح البحث'),
              visualDensity: VisualDensity.compact,
              onPressed: _clear,
              icon: Icon(LucideIcons.x300, size: 18, color: AppColors.textLow),
            )
          else
            const SizedBox(width: Sp.sm),
        ],
      ),
    );
  }
}

class SettleSearchView extends StatefulWidget {
  const SettleSearchView({super.key, required this.q, required this.scope, this.companyKey, this.onOpen});

  final String q;

  /// `all` · `current` · رقم التسوية.
  final String scope;

  /// شركة الصندوق («كل الشركات») — null = المفتوحة.
  final String? companyKey;

  /// لمس رأس تسويةٍ في «الكلّ» ⇒ تُفتح (برقمها).
  final ValueChanged<int>? onOpen;

  @override
  State<SettleSearchView> createState() => _SettleSearchViewState();
}

class _SettleSearchViewState extends State<SettleSearchView> {
  final _pages = <SettleSearchPage>[];
  bool _loading = true;
  String? _error;
  int _gen = 0;
  PaymentVoidStatus _voids = PaymentVoidStatus.off;
  int _voidsGen = 0;

  /// «تصحيح الدفع» (١٠ ديسمبر): شارة «صُحّح» على تفعيلات النتائج — للشركة المفتوحة وحدها (التصحيح نفسه من القائمة).
  PayFixStatus _fixes = PayFixStatus.off;
  int _fixGen = 0;

  /// «لمن السحب» (٢٩ نوفمبر): الحوالات التي غطّاها كلّ «سحب من الحوالات» بالنتائج — للشركة المفتوحة وحدها.
  Map<int, TwCover> _covers = const {};
  int _coversGen = 0;

  bool get _all => widget.scope == 'all';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant SettleSearchView old) {
    super.didUpdateWidget(old);
    if (old.q != widget.q || old.scope != widget.scope || old.companyKey != widget.companyKey) {
      _pages.clear();
      _load();
    }
  }

  List<SettleSearchHit> get _hits => [for (final p in _pages) ...p.hits];

  Future<void> _load({bool more = false}) async {
    final gen = ++_gen;
    setState(() {
      _loading = true;
      _error = null;
    });
    final offset = more ? _hits.length : 0;
    final r = await CompanyRoute.pin(widget.companyKey, () => SettlementsApi.search(widget.q, scope: widget.scope, offset: offset));
    if (!mounted || gen != _gen) return;
    setState(() {
      _loading = false;
      if (r.data == null) {
        _error = r.message ?? tl('تعذّر البحث في التسويات');
      } else {
        if (!more) _pages.clear();
        _pages.add(r.data!);
      }
    });
    if (r.data != null) {
      _loadVoids();
      _loadCovers();
      _loadFixes();
    }
  }

  Future<void> _loadCovers() async {
    final gen = ++_coversGen;
    final c = await loadTwCovers([for (final h in _hits) h.move], openCompany: widget.companyKey == null);
    if (!mounted || gen != _coversGen) return;
    setState(() => _covers = c);
  }

  Future<void> _loadFixes() async {
    final gen = ++_fixGen;
    final st = await loadSettleFixes([for (final h in _hits) h.move], openCompany: widget.companyKey == null);
    if (!mounted || gen != _fixGen) return;
    setState(() => _fixes = st);
  }

  Future<void> _loadVoids() async {
    final gen = ++_voidsGen;
    final ids = widget.companyKey != null
        ? const <int>[]
        : [
            for (final h in _hits)
              if (h.move.paymentActivityId != null) h.move.paymentActivityId!,
          ];
    final st = ids.isEmpty ? PaymentVoidStatus.off : await PaymentVoidsApi.status(ids);
    if (!mounted || gen != _voidsGen) return;
    setState(() => _voids = st);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final first = _pages.isEmpty ? null : _pages.first;
    if (first == null) {
      if (_error != null) {
        return Padding(
          key: const ValueKey('settle-search-error'),
          padding: const EdgeInsets.symmetric(vertical: Sp.lg),
          child: Column(
            children: [
              Text(_error!, textAlign: TextAlign.center, style: AppType.body(color: AppTone.danger.fill)),
              const SizedBox(height: Sp.sm),
              OutlinedButton.icon(
                key: const ValueKey('settle-search-retry'),
                onPressed: _load,
                icon: const Icon(LucideIcons.refreshCw300, size: 16),
                label: Text(tl('أعد المحاولة')),
              ),
            ],
          ),
        );
      }
      return Padding(
        key: const ValueKey('settle-search-loading'),
        padding: const EdgeInsets.symmetric(vertical: Sp.lg),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: Sp.sm),
            Text(tl('يبحث…'), style: AppType.muted()),
          ],
        ),
      );
    }
    final hits = _hits;
    final total = _pages.last.total;
    final notice = first.nameSearch;
    final children = <Widget>[
      if (notice != null) _NameNotice(state: notice, onRetry: _load),
    ];
    if (hits.isEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: Sp.lg),
        child: Text(
          _all ? tl('لا حركة تطابق «{0}» في أيّ تسوية', [widget.q]) : tl('لا حركة تطابق «{0}»', [widget.q]),
          key: const ValueKey('settle-search-empty'),
          textAlign: TextAlign.center,
          style: AppType.muted(),
        ),
      ));
      return Column(key: const ValueKey('settle-search-results'), crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
    }
    children.add(Text(
      _all ? settleSearchSummary(_pages.last) : tl('{0} تطابق «{1}»', [settleMovesLabel(total), widget.q]),
      key: const ValueKey('settle-search-summary'),
      style: AppType.microBold(color: AppColors.textMid),
    ));
    // الحركات تحت تسوياتها بترتيب الخادم (الحساب الحاليّ ثمّ الأحدث) — ما حُمل منها؛ ثمّ تحت أيّامها
    final groupOf = {for (final g in first.groups) g.settlementId: g};
    final blocks = <({int? sid, List<SettleSearchHit> rows})>[];
    for (final h in hits) {
      if (blocks.isNotEmpty && blocks.last.sid == h.settlementId) {
        blocks.last.rows.add(h);
      } else {
        blocks.add((sid: h.settlementId, rows: [h]));
      }
    }
    for (final b in blocks) {
      final g = groupOf[b.sid];
      final days = <({String day, List<BoxMovement> rows})>[];
      for (final h in b.rows) {
        final at = h.move.createdAt?.toLocal();
        final day = at == null ? '—' : iqDateOf(at);
        if (days.isEmpty || days.last.day != day) {
          days.add((day: day, rows: [h.move]));
        } else {
          days.last.rows.add(h.move);
        }
      }
      children.add(Column(
        key: ValueKey('settle-search-group-${b.sid ?? 'current'}'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: Sp.sm),
          if (_all) _GroupHead(group: g, sid: b.sid, shown: b.rows.length, onOpen: widget.onOpen),
          for (final d in days) ...[
            const SizedBox(height: Sp.sm),
            RpDayHead(day: RpDay(date: d.day, count: d.rows.length, sum: null, rows: const [])),
            for (var i = 0; i < d.rows.length; i++) ...[
              if (i > 0) Divider(height: 1, thickness: 1, color: AppColors.divider),
              MovementTile(
                m: d.rows[i],
                grouped: true,
                voided: widget.companyKey == null ? _voids.of(d.rows[i].paymentActivityId) : null,
                cover: widget.companyKey == null ? twCoverFor(_covers, d.rows[i]) : null,
                fixed: widget.companyKey == null ? _fixes.of(settleFixActIdOf(d.rows[i])) : null,
              ),
            ],
          ],
        ],
      ));
    }
    if (first.groups.any((g) => g.truncated)) {
      children.add(Padding(
        padding: const EdgeInsets.only(top: Sp.sm),
        child: Text(tl('بعض التسويات حركاتها كثيرة جدّاً — البحث في أحدث ٢٠ ألف حركةٍ منها'), style: AppType.micro(color: AppColors.textMid)),
      ));
    }
    if (_pages.last.hasMore || (_error != null && hits.isNotEmpty)) {
      children.add(Padding(
        padding: const EdgeInsets.only(top: Sp.sm),
        child: Center(
          child: TextButton(
            key: const ValueKey('settle-search-more'),
            onPressed: _loading ? null : () => _load(more: true),
            child: Text(_error != null ? tl('أعد المحاولة') : tl('عرض المزيد ({0} من {1})', [formatIQD(hits.length), formatIQD(total)])),
          ),
        ),
      ));
    }
    return Column(key: const ValueKey('settle-search-results'), crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }
}

/// حال البحث بالاسم فوق النتائج — يلتفّ، و«أعد البحث» تحته للتعذّر وحده (لا بجانبه: حارس flex_text_guard).
class _NameNotice extends StatelessWidget {
  const _NameNotice({required this.state, required this.onRetry});
  final SettleNameSearch state;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    const t = AppTone.warning;
    return Container(
      key: const ValueKey('settle-name-notice'),
      margin: const EdgeInsets.only(bottom: Sp.sm),
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.x6),
      decoration: BoxDecoration(color: t.softBg, borderRadius: BorderRadius.circular(R.sm), border: Border.all(color: t.softBorder)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.triangleAlert300, size: 14, color: t.onSoft)),
          const SizedBox(width: Sp.x6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(state.text, key: const ValueKey('settle-name-notice-text'), style: AppType.micro(color: t.onSoft)),
                if (state == SettleNameSearch.unavailable)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: InkWell(
                      key: const ValueKey('settle-name-retry'),
                      onTap: onRetry,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(tl('أعد البحث'), style: AppType.microBold(color: t.onSoft).copyWith(decoration: TextDecoration.underline)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// رأس مجموعةٍ في «الكلّ»: «الحساب الحاليّ» (منذ متى)، أو التسوية برقمها — والعدد والتاريخ بسطرٍ تحت العنوان (لا بجانبه: «تسوية #6»
/// ثمّ «1 حركة» كانا يُقرآن «#61» بالموقع). لمس التسوية يفتحها. يلتفّ ولا يُقصّ.
class _GroupHead extends StatelessWidget {
  const _GroupHead({required this.group, required this.sid, required this.shown, this.onOpen});
  final SettleSearchGroup? group;
  final int? sid;
  final int shown;
  final ValueChanged<int>? onOpen;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final g = group;
    final count = g?.count ?? shown;
    final isCur = sid == null;
    final title = isCur
        ? tl('الحساب الحاليّ')
        : g?.kind == 'opening'
            ? 'settle.opening_title'.tr()
            : 'settle.settlement_n'.tr(namedArgs: {'n': '${g?.number ?? ''}'});
    final when = isCur
        ? (g?.periodStartAt != null ? tl('منذ {0}', [settleWhen(g!.periodStartAt, weekday: true, clock12: true)]) : '')
        : (g?.cutAt != null ? settleWhen(g!.cutAt, weekday: true, clock12: true) : '');
    final tone = isCur ? AppTone.neutral : AppTone.brand;
    final body = Row(
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.sm)),
          child: Center(
            child: isCur
                ? Icon(LucideIcons.wallet300, size: 15, color: tone.fill)
                : g?.kind == 'opening'
                    ? Icon(LucideIcons.play300, size: 15, color: tone.fill)
                    : Text('#${g?.number ?? ''}', textDirection: TextDirection.ltr, style: AppType.microBold(color: tone.onSoft)),
          ),
        ),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, key: const ValueKey('settle-search-head-title'), style: AppType.bodyStrong(color: AppColors.textHi)),
              Text(
                '${settleMovesLabel(count)}${when.isEmpty ? '' : ' · $when'}',
                key: const ValueKey('settle-search-head-sub'),
                style: AppType.micro(color: AppColors.textMid),
              ),
            ],
          ),
        ),
        if (!isCur && onOpen != null) ...[
          const SizedBox(width: Sp.xs),
          Text(tl('فتح'), style: AppType.microBold(color: AppColors.brand)),
          Icon(tlChevronFwd, size: 14, color: AppColors.brand),
        ],
      ],
    );
    final box = Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.x6),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.border),
      )),
      child: body,
    );
    if (isCur || onOpen == null) return KeyedSubtree(key: const ValueKey('settle-search-head'), child: box);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('settle-search-open-$sid'),
        borderRadius: BorderRadius.circular(R.sm),
        onTap: () => onOpen!(sid!),
        child: box,
      ),
    );
  }
}
