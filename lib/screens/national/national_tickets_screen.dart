import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/national_portal_api.dart';
import '../../core/util/list_orders.dart';
import '../../core/util/order_rules.dart';
import '../reports/v2/report_kit.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/permission_locked.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../desktop/desk_widgets.dart';
import 'national_labels.dart';
import 'national_ticket_write.dart';
import 'national_widgets.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «التذاكر» — المشروع الوطنيّ (watani، ٣١ أكتوبر — المالك: «الطلبات التذاكر هاي مهمه مموجوده… والفلاتر»): تذاكر الدعم في بوّابة
/// الشركة بفلاترها (رقم التذكرة أو اسم المشترك، الحالة، الزون، الفترة)، وورقة التذكرة بتفاصيلها وتعليقاتها. القائمة سريعة (~١ث)
/// وتُكاش بالخادم. الكتابة (المرحلة ٢): «تذكرة جديدة» والتعليق وموعد الزيارة حين يقول الخادم can_write/can
/// (`national_ticket_write.dart`)، والموظّف بلا «تعديل المشترك» يراها مقفلةً بمكانها.
class NationalTicketsScreen extends StatefulWidget {
  const NationalTicketsScreen({super.key, this.openTicketId, this.openDisplayId});

  /// تنبيه «تذكرة جديدة» (national_ticket_push.dart): ورقة هذه التذكرة فوق القائمة بعد أوّل إطار.
  final String? openTicketId;
  final String? openDisplayId;

  @override
  State<NationalTicketsScreen> createState() => _NationalTicketsScreenState();
}

class _NationalTicketsScreenState extends State<NationalTicketsScreen> {
  String _q = '';
  Map<String, String> _f = const {'status': '', 'zone': '', 'period': ''};
  NationalLookups? _lk;

  final List<NationalTicket> _rows = [];
  int _page = 0;
  int? _total;
  int? _pageCount;
  bool _loading = false;
  bool _pending = false;
  String? _error;
  int _gen = 0;
  Timer? _poll;
  int _polls = 0;

  int get _active => _f.values.where((v) => v.isNotEmpty).length;

  /// «رتّب حسب» (٢٤ نوفمبر): البوّابة ترتّب — الافتراضيّ لا يرسل شيئاً، ويُحفظ لهذه الشاشة كالموقع.
  OrderValue _sort = portalSortInitial['tickets']!;

  @override
  void initState() {
    super.initState();
    _reload();
    unawaited(OrderPrefs.load(OrderPrefs.listKey('ftth-tickets'), ftthTicketSort, portalSortInitial['tickets']!).then((v) {
      if (mounted && v != _sort) {
        _sort = v;
        _reload();
      }
    }));
    NationalPortalApi.lookups().then((v) {
      if (mounted && v != null) setState(() => _lk = v);
    });
    final open = widget.openTicketId;
    if (open != null && open.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _openTicket(NationalTicket(
          id: open,
          displayId: widget.openDisplayId ?? '',
          source: 'call_center',
          title: '',
          summary: '',
          status: '',
        ));
      });
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void _reload() {
    _poll?.cancel();
    _polls = 0;
    _gen++;
    setState(() {
      _rows.clear();
      _page = 0;
      _total = null;
      _pageCount = null;
      _error = null;
      _pending = false;
    });
    _load();
  }

  Future<void> _load() async {
    final gen = _gen;
    final page = _page + 1;
    setState(() => _loading = true);
    final period = nationalPeriodRange(_f['period'] ?? '');
    final so = portalSortArgs(_sort, portalSortInitial['tickets']!);
    final r = await NationalPortalApi.tickets(
      page: page,
      q: _q,
      status: _f['status'],
      zone: _f['zone'],
      from: period.from,
      to: period.to,
      sort: so.sort,
      sortDir: so.dir,
    );
    if (!mounted || gen != _gen) return;
    final d = r.data;
    setState(() {
      _loading = false;
      if (!r.ok) {
        _error = r.error;
        return;
      }
      if (d!.pending) {
        _pending = true;
        return;
      }
      _pending = false;
      _rows.addAll(d.items);
      _page = page;
      _total = d.total;
      _pageCount = d.pageCount;
    });
    // الجلب الأوّل جارٍ بالخادم: أعد السؤال بعد ٤ث (حتى دقيقة)
    if (r.ok && d!.pending && _polls < 15) {
      _polls++;
      _poll?.cancel();
      _poll = Timer(const Duration(seconds: 4), () {
        if (mounted && gen == _gen) _load();
      });
    }
  }

  Future<void> _openFilters() async {
    final v = await showNationalFilters(context, sections: [
      NationalFilterSection(
        key: 'status',
        title: tl('الحالة'),
        value: _f['status'] ?? '',
        options: _lk?.ticketStatuses?.map((x) => NationalChoice(x.id, nationalTicketStatus(x.name).label)).toList(),
      ),
      NationalFilterSection(
        key: 'zone',
        title: tl('الزون'),
        value: _f['zone'] ?? '',
        options: _lk?.zones?.map((x) => NationalChoice(x.id, x.name.isEmpty ? x.id : x.name)).toList(),
      ),
      NationalFilterSection(key: 'period', title: tl('الفترة'), value: _f['period'] ?? '', options: nationalPeriods, allLabel: tl('كلّ الأوقات')),
    ]);
    if (v == null || !mounted) return;
    setState(() => _f = v);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep
    final canWrite = _lk?.canWrite == true;
    return Scaffold(
      backgroundColor: AppColors.bg,
      floatingActionButton: canWrite
          ? FloatingActionButton.extended(
              onPressed: _newTicket,
              backgroundColor: nationalWriteLocked ? AppColors.surfaceDisabled : AppColors.brand,
              foregroundColor: nationalWriteLocked ? AppColors.textHint : AppColors.onBrand,
              icon: Icon(nationalWriteLocked ? LucideIcons.lock300 : LucideIcons.plus300, size: 18),
              label: Text(tl('تذكرة جديدة'), style: AppType.label(color: nationalWriteLocked ? AppColors.textHint : AppColors.onBrand)),
            )
          : null,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: Text(tl('التذاكر'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
          iconTheme: IconThemeData(color: AppColors.textHi),
        ),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async => _reload(),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
            children: [
              Row(
                children: [
                  Expanded(
                    child: NationalSearchField(
                      hint: tl('رقم التذكرة أو اسم المشترك'),
                      onChanged: (v) {
                        _q = v;
                        _reload();
                      },
                    ),
                  ),
                  const SizedBox(width: Sp.sm),
                  NationalFilterButton(active: _active, onTap: _openFilters),
                ],
              ),
              const SizedBox(height: Sp.md),
              RpSortChips(
                key: const ValueKey('nat-tickets-sort'),
                fields: ftthTicketSort,
                value: _sort,
                onPick: (k) {
                  setState(() => _sort = pickOrder('ftth-tickets', _sort, ftthTicketSort, k));
                  _reload();
                },
              ),
              const SizedBox(height: Sp.sm),
              ..._body(),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _body() {
    if (_rows.isEmpty) {
      if (_error != null) return [NationalStateBox.error(text: _error!, onRetry: _reload)];
      if (_pending) return const [NationalStateBox.pending()];
      if (_loading || _page == 0) return const [NationalStateBox.loading()];
      return [
        NationalStateBox.empty(
          text: _q.isNotEmpty || _active > 0 ? tl('لا تذاكر تطابق البحث') : tl('لا توجد تذاكر'),
          icon: LucideIcons.headset300,
        ),
      ];
    }
    return [
      for (final t in _rows) ...[
        _TicketCard(t: t, onTap: t.id == null ? null : () => _openTicket(t)),
        const SizedBox(height: Sp.sm),
      ],
      if (_pageCount != null && _page < _pageCount!)
        NationalLoadMore(loading: _loading, onTap: _load, shown: _rows.length, total: _total, unit: tl('تذكرة'))
      else if (_total != null)
        Padding(
          padding: const EdgeInsets.only(top: Sp.sm),
          child: Text(tl('{0} تذكرة', [_total]), textAlign: TextAlign.center, style: AppType.muted()),
        ),
    ];
  }

  Future<void> _newTicket() async {
    final lk = _lk;
    if (lk == null) return;
    if (nationalWriteLocked) {
      showNoPermission(context, action: true);
      return;
    }
    final t = await showNationalNewTicket(context, lk);
    if (!mounted || t == null) return;
    _reload();
    _openTicket(NationalTicket(id: t.id, displayId: t.displayId ?? '', source: 'partner', title: t.title, summary: '', status: t.status));
  }

  void _openTicket(NationalTicket t) => showNationalTicketSheet(context, t);
}

/// ورقة التذكرة (تفاصيلها وتعليقاتها والتعليق والموعد) — من قائمة التذاكر، ومن تذاكر المشترك في صفحته (١ نوفمبر).
Future<void> showNationalTicketSheet(BuildContext context, NationalTicket t) {
  return showAppSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _TicketSheet(row: t),
  );
}

class _TicketCard extends StatelessWidget {
  const _TicketCard({required this.t, this.onTap});
  final NationalTicket t;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep
    final st = nationalTicketStatus(t.status);
    final who = t.infra ? tl('بنية تحتيّة') : (t.customer?.name ?? '—');
    return Look.shadowed(radius: R.lg, child: Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(Look.radius(R.lg)),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Look.radius(R.lg)),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(Look.radius(R.lg)), border: Border.all(color: AppColors.border)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(t.title.isEmpty ? '—' : t.title,
                        maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.cardTitle(color: AppColors.textHi)),
                  ),
                  const SizedBox(width: Sp.sm),
                  ToneChip(label: st.label, tone: st.tone, dense: true),
                ],
              ),
              const SizedBox(height: 4),
              Text(t.displayId, textDirection: TextDirection.ltr, textAlign: TextAlign.end, style: AppType.micro(color: AppColors.textMid)),
              if (t.summary.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(t.summary, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textBody)),
              ],
              const SizedBox(height: Sp.sm),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _meta(t.infra ? LucideIcons.building2300 : LucideIcons.user300, who),
                  if (t.zone?.name.isNotEmpty == true) _meta(LucideIcons.mapPin300, t.zone!.name, ltr: true),
                  if (t.comments > 0) _meta(LucideIcons.messageSquare300, '${t.comments}'),
                  _meta(LucideIcons.clock300, nationalTime(t.createdAt), ltr: true),
                ],
              ),
            ],
          ),
        ),
      ),
    ));
  }

  Widget _meta(IconData i, String text, {bool ltr = false}) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(i, size: 13, color: AppColors.textMid),
          const SizedBox(width: 4),
          Text(text, textDirection: ltr ? TextDirection.ltr : null, style: AppType.micro(color: AppColors.textMid)),
        ],
      );
}

class _TicketSheet extends StatefulWidget {
  const _TicketSheet({required this.row});
  final NationalTicket row;

  @override
  State<_TicketSheet> createState() => _TicketSheetState();
}

class _TicketSheetState extends State<_TicketSheet> {
  NationalTicketDetails? _d;
  String? _error;
  Timer? _poll;
  int _polls = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final r = await NationalPortalApi.ticket(widget.row.id!);
    if (!mounted) return;
    if (!r.ok) {
      setState(() => _error = r.error);
      return;
    }
    if (r.data == null) {
      if (_polls++ < 15) _poll = Timer(const Duration(seconds: 4), _load);
      return;
    }
    setState(() {
      _d = r.data;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep
    final d = _d;
    final st = nationalTicketStatus(d?.status ?? widget.row.status);
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.headset300,
        title: d?.title.isNotEmpty == true ? d!.title : (widget.row.title.isEmpty ? tl('تذكرة') : widget.row.title),
        subtitle: widget.row.displayId,
        subtitleLtr: true,
        onClose: () => Navigator.of(context).pop(),
      ),
      body: _error != null
          ? NationalStateBox.error(text: _error!, onRetry: () {
              setState(() => _error = null);
              _load();
            })
          : d == null
              ? const NationalStateBox.loading()
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(alignment: AlignmentDirectional.centerStart, child: ToneChip(label: st.label, tone: st.tone)),
                    const SizedBox(height: Sp.md),
                    NationalInfoGroup(children: [
                      NationalInfoRow(icon: LucideIcons.user300, label: tl('المشترك'), value: d.infra ? 'بنية تحتيّة' : (d.customer?.name ?? '—')),
                      if (d.zone?.name.isNotEmpty == true) NationalInfoRow(icon: LucideIcons.mapPin300, label: tl('الزون'), value: d.zone!.name, ltr: true),
                      if ((d.category ?? d.issue) != null)
                        NationalInfoRow(
                          icon: LucideIcons.tag300,
                          label: tl('التصنيف'),
                          value: [if (d.category != null) nationalTicketCategory(d.category!), d.issue].whereType<String>().join(' · '),
                        ),
                      NationalInfoRow(icon: LucideIcons.calendarClock300, label: tl('فُتحت'), value: nationalTime(d.createdAt), ltr: true),
                      if (d.closedAt != null) NationalInfoRow(icon: LucideIcons.calendarCheck300, label: tl('أُغلقت'), value: nationalTime(d.closedAt), ltr: true),
                      if (d.scheduleDate != null)
                        NationalInfoRow(icon: LucideIcons.calendarClock300, label: tl('موعد الزيارة'), value: nationalTime(d.scheduleDate), ltr: true),
                    ]),
                    if (d.canSchedule) ...[
                      const SizedBox(height: Sp.sm),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final saved = await showNationalSchedule(context, ticketId: widget.row.id!, current: d.scheduleDate);
                            if (saved == true && mounted) _load();
                          },
                          icon: Icon(nationalWriteLocked ? LucideIcons.lock300 : LucideIcons.calendarClock300, size: 16),
                          label: Text(d.scheduleDate == null ? tl('تحديد موعد الزيارة') : tl('تغيير موعد الزيارة')),
                        ),
                      ),
                    ],
                    if (d.details.isNotEmpty) ...[
                      const SizedBox(height: Sp.lg),
                      Text(tl('التفاصيل'), style: AppType.label(color: AppColors.textLabel)),
                      const SizedBox(height: Sp.sm),
                      SelectableText(d.details, style: AppType.body(color: AppColors.textBody)),
                    ],
                    if (d.attachments.isNotEmpty) ...[
                      const SizedBox(height: Sp.lg),
                      Text(tl('المرفقات ({0}) — تُفتح من بوّابة المشروع الوطني', [d.attachments.length]), style: AppType.muted()),
                    ],
                    const SizedBox(height: Sp.lg),
                    Text(tl('التعليقات'), style: AppType.label(color: AppColors.textLabel)),
                    const SizedBox(height: Sp.sm),
                    if (d.comments == null)
                      Text(tl('تعذّر جلب التعليقات الآن.'), style: AppType.muted())
                    else if (d.comments!.isEmpty)
                      Text(tl('لا توجد تعليقات.'), style: AppType.muted())
                    else
                      for (final c in d.comments!) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceSunken,
                            borderRadius: BorderRadius.circular(R.md),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(c.by.isEmpty ? '—' : c.by,
                                        maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.textHi)),
                                  ),
                                  Text(nationalTime(c.at), textDirection: TextDirection.ltr, style: AppType.micro(color: AppColors.textMid)),
                                ],
                              ),
                              const SizedBox(height: 4),
                              SelectableText(c.text.isEmpty ? '—' : c.text, style: AppType.body(color: AppColors.textBody)),
                            ],
                          ),
                        ),
                        const SizedBox(height: Sp.sm),
                      ],
                    if (d.canComment) ...[
                      const SizedBox(height: Sp.sm),
                      NationalCommentBox(ticketId: widget.row.id!, onSent: _load),
                    ],
                  ],
                ),
    );
  }
}
