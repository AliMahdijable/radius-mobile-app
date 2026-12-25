part of 'receipts_archive_screen.dart';

/// «وصولات المدراء» (١٦ ديسمبر ٢٠٢٦ — المالك: «أريد أرشف الوصولات مال المدراء، مثلا واحد ما طبع حين يقدر يطبع هاي الحركة»):
/// تبويب «المدراء» في «أرشيف الوصولات» — كلّ إيداعٍ وسحبٍ ونقاطٍ وتسديدٍ وشحنٍ و«دين آخر» ووصله. ما لم يُطبع يُطبع الآن برقمٍ من
/// عدّاد الصفحة (تسلسل وصولات المشتركين نفسه)، وما طُبع يُعاد «نسخة»، والملغاة لا تُطبع. الشركة المفتوحة وحدها. الشكل كالموقع
/// (`client-v2/src/components/receipts/ManagerReceiptsTab.tsx`): لا نصّ يُقصّ — الاسم والملاحظة يلتفّان والمبلغ لا ينكسر.

List<(int, String)> get _mgrSpans => _mgrSpansTl.value;
final _mgrSpansTl = TlMemo(() => <(int, String)>[
  (7, tl('آخر ٧ أيّام')),
  (30, tl('آخر ٣٠ يوماً')),
  (90, tl('آخر ٩٠ يوماً')),
  (180, tl('آخر ٦ أشهر')),
  (365, tl('آخر سنة')),
]);

List<(ManagerReceiptType?, String)> get _mgrTypes => _mgrTypesTl.value;
final _mgrTypesTl = TlMemo(() => <(ManagerReceiptType?, String)>[
  (null, tl('كلّ الأنواع')),
  (ManagerReceiptType.deposit, tl('إيداع وشحن')),
  (ManagerReceiptType.withdraw, tl('سحب')),
  (ManagerReceiptType.points, tl('نقاط')),
  (ManagerReceiptType.payDebt, tl('تسديد دين')),
  (ManagerReceiptType.otherDebt, tl('ديون أخرى')),
]);

IconData _mgrIcon(String kind) => switch (kind) {
      'withdraw' => LucideIcons.arrowUpFromLine300,
      'points' => LucideIcons.star300,
      'sas_pay_debt' || 'other_debt_pay' => LucideIcons.banknote300,
      'other_debt' => LucideIcons.fileMinus300,
      _ => LucideIcons.arrowDownToLine300,
    };

ListTone _mgrTone(String kind) => switch (kind) {
      'withdraw' => ListTone.danger,
      'points' => ListTone.info,
      'sas_pay_debt' || 'other_debt_pay' => ListTone.success,
      'deposit_loan' || 'el_topup_loan' || 'other_debt' => ListTone.warning,
      _ => ListTone.brand,
    };

/// المبلغ بوحدته: «IQD 250,000» أو «25 نقطة».
String mgrAmountText(ManagerArchiveItem it) => it.points ? tl('{0} نقطة', [formatIQD(it.amount)]) : _iqd(it.amount);

String _mgrNo(int? n) => n == null ? 'No. —' : 'No. ${n.toString().padLeft(5, '0')}';

/// «No. 00012» (وعدد الإعادات) لما طُبع، و«لم يُطبع» لغيره.
List<Widget> mgrReceiptTags(ManagerArchiveItem it) => [
      if (!it.printed)
        _Tag(tl('لم يُطبع'), ListTone.warning)
      else ...[
        _Tag(_mgrNo(it.receiptNo), ListTone.success, ltr: true),
        if (it.reprints > 0) _Tag(tl('أُعيد {0}', [it.reprints]), null),
      ],
    ];

/// سبب منع الطباعة بلغة التطبيق، أو null.
String? _mgrBlocked(ManagerArchiveItem it) {
  if (it.voided) return tl('أُلغيت هذه العمليّة — لا وصل لها');
  if (!it.printable) return tl('لا مبلغ مسجَّلاً لهذه العمليّة');
  return null;
}

class ManagerReceiptsPane extends StatefulWidget {
  const ManagerReceiptsPane({super.key, required this.header});

  /// تبديل «المشتركون · المدراء» أعلى القائمة.
  final Widget header;

  @override
  State<ManagerReceiptsPane> createState() => _ManagerReceiptsPaneState();
}

class _ManagerReceiptsPaneState extends State<ManagerReceiptsPane> {
  final _search = TextEditingController();
  Timer? _debounce;

  ManagerReceiptState _state = ManagerReceiptState.all;
  ManagerReceiptType? _type;
  int _spanDays = 30;

  List<ManagerArchiveItem> _items = const [];
  String? _next;
  bool _available = true;
  bool _ownOnly = false;
  bool _loading = true;
  bool _more = false;
  String? _error;
  String? _busyKey;

  /// رقم الطلب الجاري — ردٌّ أقدم (بحثٌ سبقه آخر) يُهمَل.
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    final r = await ManagerReceiptsApi.page(query: _search.text, type: _type, state: _state, spanDays: _spanDays);
    if (!mounted || seq != _seq) return;
    final p = r.page;
    setState(() {
      _loading = false;
      if (p == null) {
        _error = r.error ?? tl('تعذّر تحميل وصولات المدراء الآن');
        _items = const [];
        _next = null;
      } else {
        _available = p.available;
        _ownOnly = p.ownOnly;
        _items = p.items;
        _next = p.next;
      }
    });
  }

  Future<void> _loadMore() async {
    final cur = _next;
    if (cur == null || _more) return;
    final seq = _seq;
    setState(() => _more = true);
    final r = await ManagerReceiptsApi.page(query: _search.text, type: _type, state: _state, spanDays: _spanDays, cursor: cur);
    if (!mounted || seq != _seq) return;
    final p = r.page;
    setState(() => _more = false);
    if (p == null) {
      showSheetSnack(context, r.error ?? tl('تعذّر تحميل وصولات المدراء الآن'), isError: true);
      return;
    }
    final seen = {for (final it in _items) it.key};
    setState(() {
      _items = [..._items, ...p.items.where((x) => !seen.contains(x.key))];
      _next = p.next;
    });
  }

  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _reload);
  }

  void _set(VoidCallback f) {
    setState(f);
    _reload();
  }

  Future<void> _print(ManagerArchiveItem it) async {
    final blocked = _mgrBlocked(it);
    if (blocked != null) {
      showSheetSnack(context, blocked, isError: true, autoExplain: false);
      return;
    }
    if (_busyKey != null) return;
    setState(() => _busyKey = it.key);
    final rep = it.printed && it.receiptId != null ? await ManagerReceiptsApi.reprint(it.receiptId!) : await ManagerReceiptsApi.issue(it.ref);
    if (!mounted) return;
    final rc = rep.receipt;
    if (rc == null) {
      setState(() => _busyKey = null);
      showSheetSnack(context, rep.message ?? tl('تعذّرت الطباعة — أعد المحاولة'), isError: true);
      return;
    }
    final res = await ManagerReceiptPrint.printAll([rc]);
    if (!mounted) return;
    setState(() => _busyKey = null);
    await showPrintResult(context, res);
    if (!mounted) return;
    if (!rep.existing && rc.receiptNo != null) {
      showSheetSnack(context, tl('صدر الوصل {0} وحُفظ في الأرشيف', [_mgrNo(rc.receiptNo)]));
    }
    unawaited(_reload());
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView(
        key: const ValueKey('mgr-receipts-list'),
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
        children: [
          widget.header,
          const SizedBox(height: Sp.sm),
          ListSearchField(controller: _search, hint: tl('رقم الوصل أو اسم المدير'), onChanged: _onSearch),
          const SizedBox(height: Sp.sm),
          _filters(),
          if (_ownOnly) ...[
            const SizedBox(height: Sp.sm),
            Text(tl('تظهر لك عمليّاتك وحدها.'), style: AppType.micro(color: AppColors.textMid)),
          ],
          const SizedBox(height: Sp.md),
          ..._body(),
        ],
      ),
    );
  }

  Widget _filters() {
    final typeLabel = _mgrTypes.firstWhere((t) => t.$1 == _type).$2;
    final spanLabel = _mgrSpans.firstWhere((s) => s.$1 == _spanDays).$2;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          ListFilterChip(label: tl('الكلّ'), active: _state == ManagerReceiptState.all, onTap: () => _set(() => _state = ManagerReceiptState.all)),
          const SizedBox(width: Sp.xs),
          ListFilterChip(
              label: tl('لم تُطبع'),
              tone: ListTone.warning,
              active: _state == ManagerReceiptState.unprinted,
              onTap: () => _set(() => _state = ManagerReceiptState.unprinted)),
          const SizedBox(width: Sp.xs),
          ListFilterChip(
              label: tl('المطبوعة'),
              tone: ListTone.success,
              active: _state == ManagerReceiptState.printed,
              onTap: () => _set(() => _state = ManagerReceiptState.printed)),
          const SizedBox(width: Sp.sm),
          _MenuChip<ManagerReceiptType?>(
            key: const ValueKey('mgr-archive-type'),
            label: typeLabel,
            active: _type != null,
            options: _mgrTypes,
            onPick: (v) => _set(() => _type = v),
          ),
          const SizedBox(width: Sp.xs),
          _MenuChip<int>(
            key: const ValueKey('mgr-archive-span'),
            label: spanLabel,
            active: false,
            options: _mgrSpans,
            onPick: (v) => _set(() => _spanDays = v),
          ),
        ],
      ),
    );
  }

  List<Widget> _body() {
    if (_loading && _items.isEmpty) {
      return const [Padding(padding: EdgeInsets.only(top: Sp.huge), child: LookLoading(child: Center(child: CircularProgressIndicator())))];
    }
    if (_error != null) {
      return [ListEmptyNote(icon: LucideIcons.wifiOff300, title: _error!, hint: tl('اسحب للأسفل لإعادة المحاولة'))];
    }
    if (!_available) {
      return [ListEmptyNote(icon: LucideIcons.receiptText300, title: tl('«أرشيف الوصولات» غير مفعّل لهذا الحساب بعد'))];
    }
    if (_items.isEmpty) {
      if (_search.text.trim().isNotEmpty) {
        return [ListEmptyNote(icon: LucideIcons.search300, title: tl('لا نتيجة'), hint: tl('جرّب رقم الوصل أو اسم المدير، أو وسّع المدّة'))];
      }
      return [
        _state == ManagerReceiptState.unprinted
            ? ListEmptyNote(icon: LucideIcons.receiptText300, title: tl('كلّ عمليّات هذه المدّة مطبوعة'))
            : ListEmptyNote(
                icon: LucideIcons.receiptText300,
                title: tl('لا عمليّات مدراء في هذه المدّة'),
                hint: tl('كلّ إيداعٍ أو سحبٍ أو تسديدٍ أو دينٍ لمدير يظهر هنا — طُبع وصله أم لا')),
      ];
    }
    return [
      Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          children: [
            for (var i = 0; i < _items.length; i++) ...[
              if (i > 0) Divider(height: 1, thickness: 1, color: AppColors.divider),
              MgrReceiptRowTile(
                item: _items[i],
                busy: _busyKey == _items[i].key,
                onPrint: _busyKey == null ? () => _print(_items[i]) : null,
              ),
            ],
          ],
        ),
      ),
      if (_next != null) ...[
        const SizedBox(height: Sp.md),
        Center(
          child: OutlinedButton(
            onPressed: _more ? null : _loadMore,
            child: Text(_more ? tl('جارٍ التحميل…') : tl('تحميل المزيد')),
          ),
        ),
      ],
    ];
  }
}

/// صفّ عمليّة مدير: [أيقونة النوع] المدير · النوع والمبلغ · من نفّذها والملاحظة · رقم الوصل والتاريخ … [طباعة].
class MgrReceiptRowTile extends StatelessWidget {
  const MgrReceiptRowTile({super.key, required this.item, required this.onPrint, this.busy = false});
  final ManagerArchiveItem item;

  /// null: طباعةٌ أخرى جارية.
  final VoidCallback? onPrint;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final it = item;
    final blocked = _mgrBlocked(it) != null;
    final name = (it.managerName ?? '').isNotEmpty ? it.managerName! : (it.managerId.isEmpty ? '—' : it.managerId);
    final extra = isoJoin([
      if ((it.by ?? '').isNotEmpty) tl('نفّذها {0}', [it.by]),
      if ((it.note ?? '').isNotEmpty) it.note!,
    ], ' · ');
    return Material(
      key: ValueKey('mgr-row-${it.key}'),
      color: AppColors.surface,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(Sp.md, 10, Sp.xs, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListIconBox(icon: _mgrIcon(it.kind), tone: it.voided ? ListTone.danger : _mgrTone(it.kind)),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // الاسم يلتفّ لا يُقصّ (المالك: لا نصّ يُقصّ)، و«ملغى» بجانبه أو تحته
                  Wrap(
                    spacing: Sp.xs,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(name, key: ValueKey('mgr-name-${it.key}'), style: AppType.cardTitle(color: AppColors.textHi)),
                      if (it.voided) _Tag(tl('ملغى'), ListTone.danger),
                    ],
                  ),
                  const SizedBox(height: 2),
                  // النوع والمبلغ: حين لا يتّسع السطر ينزل المبلغ كاملاً تحته
                  Wrap(
                    spacing: Sp.sm,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(ManagerReceiptPrint.kindLabelOf(it.kind, it.kindLabel), style: AppType.micro(color: AppColors.textMid)),
                      Text(mgrAmountText(it),
                          key: ValueKey('mgr-amount-${it.key}'),
                          softWrap: false,
                          style: AppType.micro(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  if (extra.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(extra, style: AppType.micro(color: AppColors.textMid)),
                  ],
                  const SizedBox(height: Sp.xs),
                  Wrap(
                    spacing: Sp.xs,
                    runSpacing: Sp.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ...mgrReceiptTags(it),
                      if (it.at != null)
                        Text(archiveStamp(it.at!), textDirection: TextDirection.ltr, style: AppType.micro(color: AppColors.textLow)),
                    ],
                  ),
                ],
              ),
            ),
            SizedBox(
              width: 44,
              height: 44,
              child: busy
                  ? const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
                  : IconButton(
                      key: ValueKey('mgr-print-${it.key}'),
                      tooltip: it.printed ? tl('إعادة طباعة الوصل') : tl('طباعة الوصل'),
                      onPressed: blocked ? null : onPrint,
                      icon: Icon(LucideIcons.printer300,
                          size: 20, color: blocked ? AppColors.textHint : (it.printed ? AppColors.textBody : AppColors.brand)),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
