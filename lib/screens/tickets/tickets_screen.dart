import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/field_team_api.dart';
import '../../api/tickets_api.dart';
import '../../core/util/list_orders.dart';
import '../../core/util/order_rules.dart';
import '../../models/merged_company.dart';
import '../../services/merged_mode.dart';
import '../../services/merged_text.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/merged_section.dart';
import '../desktop/desk_widgets.dart';
import '../reports/v2/report_kit.dart';
import 'ticket_thread_screen.dart';
import 'ticket_widgets.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «التذاكر» (المالك ٩ نوفمبر): تذاكر مشتركيك من تطبيقهم — «بانتظارك» (جديدة أو قيد المعالجة) و«تمّ الردّ» و«المنتهية» والكلّ،
/// غير المقروءة أوّلاً، والنقر يفتح المحادثة (الردّ والحالة). الموظّف بلا «التذاكر — العرض» يراها مقفلةً لا مخفيّة.
class TicketsScreen extends StatefulWidget {
  const TicketsScreen({super.key});

  /// «كل الشركات»: القائمة والمحادثة قراءةٌ موجَّهة لكلّ شركة (الخادم companyRoutingAllow). والردّ وتغيير الحالة وإعادة الفتح
  /// و«حوّلها مهمّة» (١١ ديسمبر — الدفعة ب) كتاباتٌ موجَّهة لشركة القائمة حين يعلن الخادم قبولها في ملخّصها الموجَّه (routed_writes
  /// ⇐ مفتاحه tickets_routed) — وإلّا فالشركة غير المفتوحة للعرض بسببها ([_TicketsScreenState._viewOnly]). FTTH القديم وحده بلا
  /// تذاكر (المشروع الوطنيّ مفتوحٌ منذ ٢٢ نوفمبر).
  /// [openCompany] (٩ نوفمبر — «الكلّ» في الجرس وإشعارٌ بلا تذكرة): تذاكر المفتوحة التي يعرضها الجرس، مثبَّتةً لها بلا تبديل الشريط.
  static Widget mergedPage({bool openCompany = false}) => MergedSection(
      prefixes: const [TicketsApi.base],
      serves: (c) => c.provider != MergedProvider.ftth,
      servesNote: tl('التذاكر لا تخدم بوّابة FTTH القديمة'),
      lockTitle: ticketsSectionTitle(),
      openCompany: openCompany,
      child: const TicketsScreen());

  @override
  State<TicketsScreen> createState() => _TicketsScreenState();
}

class _TicketsScreenState extends State<TicketsScreen> {
  TicketsAccess? _access;
  TicketFilter _filter = TicketFilter.open;
  List<Ticket> _items = const [];
  TicketCounts _counts = const TicketCounts();
  bool _hasMore = false;
  int? _nextOffset;
  bool _loading = true;
  bool _more = false;
  bool _failed = false;
  int _seq = 0;

  /// «حوّلها مهمّة»: مهمّة كلّ تذكرةٍ ظاهرة (أوّل ١٠٠) — للمدير والقسم مفعّلٌ لصفحته المفتوحة.
  Map<int, FieldTicketTask> _tasks = const {};

  /// «كل الشركات»: قسم الشركة المعروضة (يُدخَل قبل بناء الشاشة؛ الإطار يُقرأ في build).
  MergedSectionInfo? _section;

  /// شركةٌ معروضة غير المفتوحة ⇒ للعرض ما لم يُعلن الخادم قبول كتابتها الموجَّهة (routed_writes ⇐ tickets_routed — وقبل وصول
  /// ملخّصها كذلك)، أو كانت صفحةً ليست صفحة الموظّف الحاليّة («كل الصفحات»: [MergedOps.writeLockAt]).
  bool get _viewOnly =>
      _section != null &&
      _section!.routed &&
      (_access?.routedWrites != true || MergedOps.writeLockAt(_section!.company?.key) != null);

  /// «الترتيب بالنقر» (المرحلة ٤ — كالموقع): الافتراض كما يصل (غير المقروءة أوّلاً ثمّ الأحدث)؛ والترتيب بحقلٍ يحتاج تذاكر الفلتر
  /// كلّها ⇒ تُجلب صفحاتها تباعاً ثمّ تُرتَّب (وحتى تكتمل تبقى كما وصلت).
  OrderValue? _sort;
  bool _loadingAll = false;

  @override
  void initState() {
    super.initState();
    // من شجرة القسم لا من الوجهة الحاضرة (مراجعة 179): تبقى لشركتها وهي مخفيّةٌ أو مغطّاة
    _section = MergedSection.peek(context);
    _load();
    unawaited(OrderPrefs.loadTri(OrderPrefs.listKey('tickets'), ticketSort).then((v) {
      if (!mounted || v == null) return;
      setState(() => _sort = v);
      unawaited(_loadAllForSort());
    }));
  }

  Future<void> _load() async {
    final seq = ++_seq;
    final a = await TicketsApi.summary();
    TicketsPage? p;
    if (a != null && a.on) p = await TicketsApi.list(filter: _filter);
    if (!mounted || seq != _seq) return;
    setState(() {
      _access = a;
      _failed = a == null || (a.on && p == null);
      if (p != null) {
        _items = p.items;
        _counts = p.counts;
        _hasMore = p.hasMore;
        _nextOffset = p.nextOffset;
      }
      _loading = false;
    });
    // الشارة تتبع ما رأيته هنا — للمفتوحة وحدها (شركةٌ أخرى معروضة هنا لا تكتب عدّادها فوق شارة المفتوحة)
    if (p != null && !(MergedSection.of(context)?.routed ?? false)) unawaited(TicketsState.ensureFresh(force: true));
    if (p != null) unawaited(_loadTasks());
    if (p != null) unawaited(_loadAllForSort());
  }

  /// صفحات الفلتر الباقية تباعاً حين الترتيب بحقل — حتى آخرها أو [sortAllCap]؛ يقف عند خطأٍ أو فلترٍ جديد.
  Future<void> _loadAllForSort() async {
    if (_loadingAll || _sort == null || !_hasMore || _items.length >= sortAllCap) return;
    setState(() => _loadingAll = true);
    try {
      while (mounted && _sort != null && _hasMore && _items.length < sortAllCap) {
        final before = _nextOffset;
        await _loadMore();
        if (!mounted || _nextOffset == before) break;
      }
    } finally {
      if (mounted) setState(() => _loadingAll = false);
    }
    if (mounted) unawaited(_loadTasks());
  }

  void _pickSort(String k) {
    setState(() => _sort = pickTri('tickets', _sort, ticketSort, k));
    unawaited(_loadAllForSort());
  }

  /// شارة «مهمّة · حالتها» على التذاكر الظاهرة — للمدير وحده، والقسم مفعّلٌ لصفحته. شركةٌ معروضة غير المفتوحة (١١ ديسمبر —
  /// الدفعة ب): بملخّص قسمها الموجَّه ومهامّ تذاكرها عند فريقها هي (بمفتاحها).
  Future<void> _loadTasks() async {
    final key = MergedSection.routeKeyOf(context);
    if (key != null) {
      final s = await FieldTeamCompanies.ensure(key);
      if (!mounted || s == null || !s.available || !s.canManage) return;
      final seq = _seq;
      final r = await FieldTeamApi.ticketTasks(_items.map((t) => t.id), company: key);
      if (!mounted || seq != _seq || r == null) return;
      setState(() => _tasks = r);
      return;
    }
    await FieldTeamState.ensureFresh();
    if (!mounted || !FieldTeamState.visible || !FieldTeamState.canManage) return;
    final seq = _seq;
    final r = await FieldTeamApi.ticketTasks(_items.map((t) => t.id));
    if (!mounted || seq != _seq || r == null) return;
    setState(() => _tasks = r);
  }

  Future<void> _loadMore() async {
    final from = _nextOffset;
    if (_more || from == null) return;
    setState(() => _more = true);
    final seq = _seq;
    final p = await TicketsApi.list(filter: _filter, offset: from);
    if (!mounted || seq != _seq) return;
    setState(() {
      _more = false;
      if (p != null) {
        final seen = {for (final t in _items) t.id};
        _items = [..._items, ...p.items.where((t) => !seen.contains(t.id))];
        _counts = p.counts;
        _hasMore = p.hasMore;
        _nextOffset = p.nextOffset;
      }
    });
  }

  void _setFilter(TicketFilter f) {
    if (f == _filter) return;
    setState(() {
      _filter = f;
      _loading = true;
      _items = const [];
    });
    _load();
  }

  Future<void> _open(Ticket t) async {
    // شركة القائمة لحظة الفتح — المحادثة (وقراءتها الدوريّة) لها صراحةً (مراجعة 179)
    final key = MergedSection.routeKeyOf(context);
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => TicketThreadScreen(ticketId: t.id, initial: t, viewOnly: _viewOnly, companyKey: key),
    ));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    _section = MergedSection.of(context);
    // «تذاكر المشتركين» بصفحة الوطنيّ، و«التذاكر» لغيرها — اسم بطاقتها نفسه ([ticketsSectionTitle]).
    final title = ticketsSectionTitle();
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          iconTheme: IconThemeData(color: AppColors.textHi),
          title: Text(title, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        ),
        title: title,
      ),
      body: MergedSectionBody(
        // شركةٌ لم يفتح الخادم كتابة تذاكرها من هنا: سطر القسم يقولها بسببها (كالصرفيات والتسوية)
        lockedText: _viewOnly && !_loading ? 'merged.section_locked'.trm(args: [_section?.company?.name ?? '—']) : null,
        child: _loading
            ? const LookLoading(child: Center(child: CircularProgressIndicator()))
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
                  children: _body(),
                ),
              ),
      ),
    );
  }

  List<Widget> _body() {
    final a = _access;
    if (a == null) return [_center(LucideIcons.wifiOff300, tl('تعذّر جلب التذاكر الآن'), tl('اسحب للأسفل لإعادة المحاولة'))];
    if (!a.available) return [_center(LucideIcons.ticket300, tl('قسم {0} غير متاحٍ لهذا الحساب', [ticketsSectionTitle()]), '')];
    if (!a.canView) {
      return [
        _center(
          LucideIcons.lock300,
          tl('لا صلاحيّة'),
          a.scoped
              ? tl('التذاكر من كلّ مشتركي الحساب — لا تُفتح لموظّفٍ مقيَّد بمديرٍ فرعيّ')
              : tl('يفتحها لك المدير من صلاحيّاتك: «التذاكر من تطبيق المشترك — عرضها وإشعاراتها»'),
          key: const ValueKey('tickets-locked'),
        ),
      ];
    }
    return [
      if (_viewOnly) ...[
        _note(LucideIcons.eye300, tl('للعرض هنا — الردّ وتغيير الحالة من صفحة الشركة نفسها')),
        const SizedBox(height: Sp.md),
      ],
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final f in TicketFilter.values) ...[
            ChoiceChip(
              key: ValueKey('tickets-filter-${f.name}'),
              label: Text(_chipText(f)),
              selected: _filter == f,
              showCheckmark: false,
              onSelected: (_) => _setFilter(f),
            ),
            const SizedBox(width: Sp.sm),
          ],
        ]),
      ),
      const SizedBox(height: Sp.md),
      if (_failed)
        _center(LucideIcons.wifiOff300, tl('تعذّر جلب التذاكر الآن'), tl('اسحب للأسفل لإعادة المحاولة'))
      else if (_items.isEmpty)
        _center(LucideIcons.ticket300, _emptyTitle(), tl('حين يكتب مشتركٌ تذكرةً من تطبيقه تظهر هنا ويصلك إشعار'))
      else ...[
        if (_items.length > 1) ...[
          RpSortChips(key: const ValueKey('tickets-sort'), fields: ticketSort, value: _sort, onPick: _pickSort),
          const SizedBox(height: Sp.sm),
        ],
        if (_loadingAll) ...[
          Text(tl('جارٍ جلب كلّ التذاكر للترتيب… ({0})', [_items.length]),
              key: const ValueKey('tickets-sort-loading'), style: AppType.micro(color: AppColors.textMid)),
          const SizedBox(height: Sp.sm),
        ] else if (_sort != null && _hasMore && _items.length >= sortAllCap) ...[
          Text(tl('رُتّبت أوّل {0} تذكرة', [sortAllCap]), style: AppType.micro(color: AppColors.textMid)),
          const SizedBox(height: Sp.sm),
        ],
        for (final t in _loadingAll
            ? _items
            : sortOrKeep<Ticket>(_items, _sort, ticketSort,
                (t, k) => ticketSortValue(k, lastActivityAt: t.lastActivityAt, createdAt: t.createdAt, name: t.subscriber.name, username: t.subscriber.username))) ...[
          TicketTile(ticket: t, task: _tasks[t.id], onTap: () => _open(t)),
          const SizedBox(height: Sp.sm),
        ],
        if (_hasMore && !_loadingAll)
          Center(
            child: TextButton(
              key: const ValueKey('tickets-more'),
              onPressed: _more ? null : _loadMore,
              child: _more
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(tl('عرض المزيد')),
            ),
          ),
      ],
    ];
  }

  /// العدد لما ينتظر عملاً («بانتظارك» و«تمّ الردّ») — المنتهية والكلّ بلا رقمٍ يكبر بلا معنى.
  String _chipText(TicketFilter f) {
    final n = _counts.of(f);
    return (f == TicketFilter.open || f == TicketFilter.answered) && n > 0 ? '${filterLabel(f)} ($n)' : filterLabel(f);
  }

  String _emptyTitle() => switch (_filter) {
        TicketFilter.open => tl('لا تذاكر بانتظارك الآن'),
        TicketFilter.answered => tl('لا تذاكر بانتظار ردّ المشترك'),
        TicketFilter.closed => tl('لا تذاكر منتهية'),
        TicketFilter.all => tl('لا تذاكر بعد'),
      };

  Widget _note(IconData icon, String text) => Container(
        padding: const EdgeInsets.all(Sp.md),
        decoration: BoxDecoration(
          color: AppColors.infoSoftBg,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.infoSoftBorder),
        ),
        child: Row(children: [
          Icon(icon, size: 18, color: AppColors.info),
          const SizedBox(width: Sp.sm),
          Expanded(child: Text(text, style: AppType.label(color: AppColors.textBody).copyWith(height: 1.5))),
        ]),
      );

  Widget _center(IconData icon, String title, String sub, {Key? key}) => Padding(
        key: key,
        padding: const EdgeInsets.only(top: Sp.mega),
        child: Column(children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(color: AppColors.brandSoftBg, shape: BoxShape.circle),
            child: Icon(icon, size: 30, color: AppColors.brand),
          ),
          const SizedBox(height: Sp.md),
          Text(title, textAlign: TextAlign.center, style: AppType.bodyStrong(color: AppColors.textHi)),
          if (sub.isNotEmpty) ...[
            const SizedBox(height: Sp.xs),
            Text(sub, textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
          ],
        ]),
      );
}
