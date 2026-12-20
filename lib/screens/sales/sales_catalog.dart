part of 'sales_screen.dart';

// ══════════════════════════════════════════════════════════════════════
// «الأفرع» والكود والمسح والملصق في المخزون (١٩ ديسمبر — المالك: «أفرع مخزون بها أفرع» ⇒ قراره «أقسامٌ للموادّ»، و«بحث عن مادة …
// إضافة مادة … بيع مادة … توليد باركود وطباعته»، و«جهاز الباركود ريدر هم دعمه»). عقد الخادم /api/v2/sales/categories و`category_id`
// و`code_auto` بالمادّة؛ الويب pages/Sales.tsx + components/sales/* — السلوك نفسه. لا مال هنا: ترتيبٌ وعرضٌ وكود.
// ══════════════════════════════════════════════════════════════════════

/// شريط مسار الأفرع (كلّ الموادّ › أجهزة › راوترات) و«فرع» جديد هنا، ثمّ أفرع المكان الحاليّ بموادّها وقيمتها مع ذرّيّتها.
class _CategoryNav extends StatelessWidget {
  const _CategoryNav({
    required this.cats,
    required this.current,
    required this.onOpen,
    required this.locked,
    required this.onAdd,
    required this.onEdit,
    this.lockMessage,
  });

  final List<SaleCategory> cats;
  final int? current;
  final ValueChanged<int?> onOpen;
  final bool locked;
  final String? lockMessage;
  final VoidCallback onAdd;
  final ValueChanged<SaleCategory> onEdit;

  Widget _crumb(String text, {required bool last, required VoidCallback onTap, Key? key}) => InkWell(
        key: key,
        borderRadius: BorderRadius.circular(R.sm),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.xs, vertical: 3),
          child: Text(
            iso(text),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.label(color: last ? AppColors.textHi : AppColors.textMid)
                .copyWith(fontSize: 13, fontWeight: last ? FontWeight.w700 : FontWeight.w500),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final path = SaleCategoryTree.pathOf(cats, current);
    final kids = SaleCategoryTree.childrenOf(cats, current);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 2,
                runSpacing: 2,
                children: [
                  _crumb(tl('كلّ الموادّ'),
                      last: path.isEmpty, onTap: () => onOpen(null), key: const ValueKey('sales-cat-crumb-root')),
                  for (var i = 0; i < path.length; i++) ...[
                    Icon(LucideIcons.chevronLeft300, size: 14, color: AppColors.textLow),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 170),
                      child: _crumb(path[i].name, last: i == path.length - 1, onTap: () => onOpen(path[i].id)),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: Sp.xs),
            TextButton.icon(
              key: const ValueKey('sales-cat-add'),
              onPressed: locked ? () => showNoPermission(context, action: true, message: lockMessage) : onAdd,
              style: TextButton.styleFrom(
                foregroundColor: locked ? LockedStyle.glyph : AppColors.brandOnSoft,
                padding: const EdgeInsets.symmetric(horizontal: Sp.sm),
                minimumSize: const Size(0, 36),
              ),
              icon: Icon(locked ? LucideIcons.lock300 : LucideIcons.folderPlus300, size: 16),
              label: Text(tl('فرع'), style: AppType.label().copyWith(fontSize: 13, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
        if (kids.isNotEmpty) ...[
          const SizedBox(height: Sp.x6),
          Container(
            decoration: Look.decor(BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: AppColors.border),
            )),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < kids.length; i++) ...[
                  if (i > 0) Divider(height: 1, thickness: 1, color: AppColors.divider),
                  _CategoryRow(
                    cat: kids[i],
                    totals: SaleCategoryTree.subtreeTotals(cats, kids[i].id),
                    locked: locked,
                    lockMessage: lockMessage,
                    onOpen: () => onOpen(kids[i].id),
                    onEdit: () => onEdit(kids[i]),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    required this.cat,
    required this.totals,
    required this.locked,
    required this.onOpen,
    required this.onEdit,
    this.lockMessage,
  });

  final SaleCategory cat;
  final ({int items, num qty, num stockValue}) totals;
  final bool locked;
  final String? lockMessage;
  final VoidCallback onOpen;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Row(
      children: [
        Expanded(
          child: InkWell(
            key: ValueKey('sales-cat-${cat.id}'),
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(Sp.md, Sp.sm + 2, Sp.xs, Sp.sm + 2),
              child: Row(
                children: [
                  Icon(LucideIcons.folder300, size: 20, color: AppColors.brand),
                  const SizedBox(width: Sp.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          iso(cat.name),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 14, fontWeight: FontWeight.w700),
                        ),
                        Text(
                          totals.items > 0 ? _itemsCount(totals.items) : tl('لا موادّ بعد'),
                          style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                  if (totals.items > 0) ...[
                    const SizedBox(width: Sp.sm),
                    Text(_money(totals.stockValue), style: AppType.label(color: AppColors.textBody).copyWith(fontSize: 12.5)),
                  ],
                  const SizedBox(width: Sp.xs),
                  Icon(LucideIcons.chevronLeft300, size: 16, color: AppColors.textLow),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          key: ValueKey('sales-cat-edit-${cat.id}'),
          tooltip: locked ? null : tl('الاسم · المكان · الحذف'),
          onPressed: locked ? () => showNoPermission(context, action: true, message: lockMessage) : onEdit,
          icon: Icon(locked ? LucideIcons.lock300 : LucideIcons.pencil300,
              size: 16, color: locked ? LockedStyle.glyph : AppColors.textMid),
        ),
      ],
    );
  }
}

/// «3 مادّة» بتمييز العدد: مادّة · مادّتان · 3 موادّ · 11 مادّة.
String _itemsCount(int n) {
  if (n == 1) return tl('مادّة واحدة');
  if (n == 2) return tl('مادّتان');
  if (n >= 3 && n <= 10) return tl('{0} موادّ', [n]);
  return tl('{0} مادّة', [n]);
}

/// اختيار فرعٍ من قائمة (للمادّة، أو مكان فرع): الخيار الأوّل [none] (بلا فرع / أعلى المستويات) ⇒ `(id: null)`؛ الإغلاق ⇒ null.
Future<({int? id})?> _pickCategory(
  BuildContext context, {
  required String title,
  required String none,
  required List<({int id, String label, int depth})> options,
  required int? current,
}) {
  return showAppSheet<({int? id})>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      Widget row(String label, int? id, {Key? key}) {
        final on = id == current;
        return InkWell(
          key: key,
          onTap: () => Navigator.of(ctx).pop((id: id)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.md),
            child: Row(
              children: [
                Icon(on ? LucideIcons.circleCheck300 : LucideIcons.circle300,
                    size: 18, color: on ? AppColors.brand : AppColors.textLow),
                const SizedBox(width: Sp.md),
                Expanded(
                  child: Text(
                    iso(label),
                    style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: on ? FontWeight.w700 : FontWeight.w500),
                  ),
                ),
              ],
            ),
          ),
        );
      }

      return DesignSheet(
        header: SheetHeaderBar(
          icon: LucideIcons.folderTree300,
          title: title,
          subtitle: tl('اختر من الأفرع'),
          onClose: () => Navigator.of(ctx).pop(),
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            row(none, null, key: const ValueKey('sales-cat-pick-none')),
            for (final o in options) row(o.label, o.id, key: ValueKey('sales-cat-pick-${o.id}')),
          ],
        ),
      );
    },
  );
}

/// حقل اختيار الفرع بالنافذة: اسم الفرع الحاليّ بمساره، ونقرةٌ تفتح القائمة.
class _CategoryField extends StatelessWidget {
  const _CategoryField({required this.text, required this.onTap, this.fieldKey});
  final String text;
  final VoidCallback onTap;
  final Key? fieldKey;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return InkWell(
      key: fieldKey,
      borderRadius: BorderRadius.circular(R.lg),
      onTap: onTap,
      child: SheetBox(
        icon: LucideIcons.folder300,
        child: Row(
          children: [
            Expanded(
              child: Text(iso(text), maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.input()),
            ),
            Icon(LucideIcons.chevronDown300, size: 16, color: AppColors.textLow),
          ],
        ),
      ),
    );
  }
}

/// فرعٌ جديد ([target] null، مكانه [defaultParent]) أو تعديل فرع: الاسم، المكان (لا تحت ذرّيّته ولا أعمق من الحدّ)، الحذف.
class _CategorySheet extends StatefulWidget {
  const _CategorySheet({required this.page, this.target, this.defaultParent, required this.companyKey});
  final SaleCategoriesPage page;
  final SaleCategory? target;
  final int? defaultParent;
  final String? companyKey;

  @override
  State<_CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends State<_CategorySheet> {
  late final _name = TextEditingController(text: widget.target?.name ?? '');
  late int? _parent = widget.target == null ? widget.defaultParent : widget.target!.parentId;
  bool _busy = false;
  bool _confirmDel = false;

  bool get _isNew => widget.target == null;
  List<SaleCategory> get _cats => widget.page.categories;
  String get _trimmed => _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
  bool get _ok => !_busy && _trimmed.isNotEmpty && _trimmed.length <= 60;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickParent() async {
    final r = await _pickCategory(
      context,
      title: tl('مكان الفرع'),
      none: tl('أعلى المستويات'),
      options: SaleCategoryTree.parentChoices(_cats, widget.page.maxDepth, movingId: widget.target?.id),
      current: _parent,
    );
    if (r != null && mounted) setState(() => _parent = r.id);
  }

  Future<void> _submit() async {
    if (!_ok) return;
    final name = _trimmed;
    final t = widget.target;
    setState(() => _busy = true);
    final ({bool ok, String? message}) r;
    if (t == null) {
      r = await SalesApi.createCategory(name: name, parentId: _parent, companyKey: widget.companyKey);
    } else {
      final patch = <String, dynamic>{
        if (name != t.name) 'name': name,
        if (_parent != t.parentId) 'parent_id': _parent,
      };
      if (patch.isEmpty) {
        Navigator.of(context).pop(false);
        return;
      }
      r = await SalesApi.updateCategory(t.id, patch, companyKey: widget.companyKey);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      showSheetSnack(context, t == null ? tl('أُضيف الفرع «{0}»', [name]) : tl('حُفظ الفرع «{0}»', [name]));
      Navigator.of(context).pop(true);
      return;
    }
    showSheetSnack(context, r.message ?? 'sales.not_saved'.tr(), isError: true);
  }

  Future<void> _delete() async {
    final t = widget.target;
    if (t == null) return;
    setState(() => _busy = true);
    final moved = SaleCategoryTree.afterDeleteText(_cats, t, done: true);
    final r = await SalesApi.deleteCategory(t.id, companyKey: widget.companyKey);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      showSheetSnack(context, tl('حُذف الفرع «{0}» — {1}', [t.name, moved]));
      Navigator.of(context).pop(true);
      return;
    }
    showSheetSnack(context, r.message ?? tl('تعذّر الحذف'), isError: true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final t = widget.target;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.folder300,
        title: t == null ? tl('فرعٌ جديد') : tl('الفرع — {0}', [t.name]),
        subtitle: t == null ? tl('رتّب موادّك بأفرع: أجهزة › راوترات › TP-Link') : tl('الاسم والمكان — الموادّ لا تتغيّر'),
        onClose: () {
          if (!_busy) Navigator.of(context).pop();
        },
      ),
      footer: SheetFooterBar(
        key: const ValueKey('sales-cat-save'),
        label: _isNew ? tl('إضافة الفرع') : 'sales.save'.tr(),
        icon: _isNew ? LucideIcons.folderPlus300 : LucideIcons.check300,
        enabled: _ok,
        busy: _busy,
        onPressed: _submit,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetSection(
            label: '${tl('اسم الفرع')} *',
            child: _SheetText(
              controller: _name,
              icon: LucideIcons.folder300,
              hint: tl('مثل: راوترات · كيبلات · ملحقات'),
              maxLength: 60,
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(height: Sp.lg),
          SheetSection(
            label: tl('مكانه'),
            footnote: tl('الأفرع حتى {0} مستويات.', [widget.page.maxDepth]),
            child: _CategoryField(
              fieldKey: const ValueKey('sales-cat-parent'),
              text: _parent == null ? tl('أعلى المستويات') : SaleCategoryTree.label(_cats, _parent),
              onTap: _busy ? () {} : _pickParent,
            ),
          ),
          if (t != null) ...[
            const SizedBox(height: Sp.lg),
            Container(
              padding: const EdgeInsets.all(Sp.md),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(R.lg),
                border: Border.all(color: AppColors.dangerSoftBorder),
              ),
              child: _confirmDel
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          tl('حذف «{0}»: {1} — لا مادّة تُحذف ولا مال يتغيّر.',
                              [t.name, SaleCategoryTree.afterDeleteText(_cats, t)]),
                          style: AppType.label(color: AppColors.textBody).copyWith(fontSize: 13, height: 1.5),
                        ),
                        const SizedBox(height: Sp.sm),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                key: const ValueKey('sales-cat-delete-confirm'),
                                style: FilledButton.styleFrom(backgroundColor: AppColors.errorFill),
                                onPressed: _busy ? null : _delete,
                                icon: const Icon(LucideIcons.trash2300, size: 16),
                                label: Text(tl('احذف الفرع')),
                              ),
                            ),
                            const SizedBox(width: Sp.sm),
                            OutlinedButton(
                              onPressed: _busy ? null : () => setState(() => _confirmDel = false),
                              child: Text(tl('تراجع')),
                            ),
                          ],
                        ),
                      ],
                    )
                  : OutlinedButton.icon(
                      key: const ValueKey('sales-cat-delete'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.error,
                        side: BorderSide(color: AppColors.dangerSoftBorder),
                      ),
                      onPressed: _busy ? null : () => setState(() => _confirmDel = true),
                      icon: const Icon(LucideIcons.trash2300, size: 16),
                      label: Text(tl('حذف الفرع')),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

/// ما يختاره صاحب المسح من نافذة نتيجته — الصفحة تفتح النافذة التالية بعد إغلاقها.
typedef _ScanAction = ({String kind, SaleItem? item, String? code});

/// ما قرأه قارئ الباركود: كودٌ معروف ⇒ المادّة (فرعها، كمّيّتها، سعرها) و«بيع» «إضافة كمّيّة» «تعديل» «ملصق»؛ كودٌ جديد ⇒ «مادّة
/// جديدة بهذا الكود» أو «أسنده لمادّة موجودة» (باركود المصنع على مادّةٍ سُجّلت بلا كود). مسحٌ آخر والنافذة مفتوحة ⇒ كوده (`rescan`).
class _ScanResultSheet extends StatefulWidget {
  const _ScanResultSheet({
    required this.code,
    required this.items,
    required this.cats,
    required this.canSell,
    required this.canItems,
    required this.companyKey,
    this.lockMessage,
  });

  final String code;
  final List<SaleItem> items;

  /// null ⇒ الأفرع غير متاحة (خادمٌ أقدم) — لا سطر فرع.
  final List<SaleCategory>? cats;
  final bool canSell;
  final bool canItems;
  final String? lockMessage;
  final String? companyKey;

  @override
  State<_ScanResultSheet> createState() => _ScanResultSheetState();
}

class _ScanResultSheetState extends State<_ScanResultSheet> {
  SaleItem? _assign;
  bool _busy = false;

  void _done(String kind, {SaleItem? item, String? code}) =>
      Navigator.of(context).pop<_ScanAction>((kind: kind, item: item, code: code));

  Future<void> _pickAssign(List<SaleItem> noCode) async {
    final r = await _pickCategory(
      context,
      title: tl('أسنده لمادّة موجودة'),
      none: tl('بلا اختيار'),
      options: [for (final i in noCode) (id: i.id, label: i.name, depth: 1)],
      current: _assign?.id,
    );
    if (r == null || !mounted) return;
    setState(() => _assign = r.id == null ? null : noCode.firstWhere((i) => i.id == r.id));
  }

  Future<void> _assignCode() async {
    final it = _assign;
    if (it == null) return;
    setState(() => _busy = true);
    final r = await SalesApi.updateItem(it.id, {'code': widget.code}, companyKey: widget.companyKey);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      showSheetSnack(context, tl('صار كود «{0}»: {1}', [it.name, SaleCategoryTree.codeInText(widget.code)]));
      _done('assigned', item: it);
      return;
    }
    showSheetSnack(context, r.message ?? tl('تعذّر الإسناد'), isError: true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final found = SaleCategoryTree.findByCode(widget.items, widget.code);
    final noCode = widget.items.where((i) => i.active && (i.code ?? '').trim().isEmpty).toList();
    final out = found != null && found.outOfStock;
    final sub = found == null
        ? ''
        : [
            if (widget.cats != null) SaleCategoryTree.label(widget.cats!, found.categoryId),
            if (!found.active) 'sales.inactive'.tr(),
          ].join(' · ');
    return BarcodeScanScope(
      enabled: !_busy,
      onScan: (c) => _done('rescan', code: c),
      child: DesignSheet(
        header: SheetHeaderBar(
          icon: LucideIcons.scanBarcode300,
          title: found != null ? tl('وُجدت المادّة') : tl('كودٌ لم يُسجَّل بعد'),
          subtitle: widget.code,
          subtitleLtr: true,
          onClose: () {
            if (!_busy) Navigator.of(context).pop();
          },
        ),
        footer: found == null
            ? null
            : SheetFooterBar(
                key: const ValueKey('sales-scan-sell'),
                label: tl('بيع'),
                icon: widget.canSell ? LucideIcons.shoppingCart300 : LucideIcons.lock300,
                enabled: widget.canSell && !out && found.active,
                onPressed: () => _done('sell', item: found),
              ),
        body: found != null
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    iso(found.name),
                    key: const ValueKey('sales-scan-name'),
                    style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  if (sub.isNotEmpty)
                    Text(iso(sub), style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5)),
                  const SizedBox(height: Sp.md),
                  Row(
                    children: [
                      Expanded(
                        child: _Stat(
                          label: tl('المتوفّر'),
                          value: out ? 'sales.kpi_out'.tr() : saleQtyText(found.qty, found.unit),
                          color: out ? AppColors.error : null,
                        ),
                      ),
                      const SizedBox(width: Sp.x6),
                      Expanded(child: _Stat(label: 'sales.stat_price'.tr(), value: _money(found.salePrice))),
                      const SizedBox(width: Sp.x6),
                      Expanded(
                        child: _Stat(
                          label: 'sales.stat_margin'.tr(),
                          value: _signedMoney(found.margin),
                          color: found.margin < 0 ? AppColors.error : AppColors.success,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: Sp.md),
                  // ثلاثة أزرار بأسمائها: صفٌّ واحد حين يتّسع، وإلّا صفّان (لا «إضافة ك…» على ٣٢٠ ×١٫٢)
                  LayoutBuilder(builder: (context, c) {
                    final stock = _TileButton(
                      icon: LucideIcons.packagePlus300,
                      label: tl('إضافة كمّيّة'),
                      tooltip: 'sales.stock'.tr(),
                      locked: !widget.canItems,
                      lockMessage: widget.lockMessage,
                      onTap: () => _done('stock', item: found),
                    );
                    final edit = _TileButton(
                      icon: LucideIcons.pencil300,
                      label: 'sales.edit'.tr(),
                      tooltip: 'sales.edit'.tr(),
                      locked: !widget.canItems,
                      lockMessage: widget.lockMessage,
                      onTap: () => _done('edit', item: found),
                    );
                    final label = _TileButton(
                      key: const ValueKey('sales-scan-label'),
                      icon: LucideIcons.printer300,
                      label: tl('ملصق'),
                      tooltip: tl('طباعة ملصق بالباركود'),
                      locked: false,
                      onTap: () => _done('label', item: found),
                    );
                    if (c.maxWidth >= 380) {
                      return Row(
                        children: [
                          Expanded(child: stock),
                          const SizedBox(width: Sp.x6),
                          Expanded(child: edit),
                          const SizedBox(width: Sp.x6),
                          Expanded(child: label),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        Row(
                          children: [
                            Expanded(child: stock),
                            const SizedBox(width: Sp.x6),
                            Expanded(child: edit),
                          ],
                        ),
                        const SizedBox(height: Sp.x6),
                        label,
                      ],
                    );
                  }),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    tl('أضفه مادّةً جديدة بكوده، أو أسنده لمادّةٍ سجّلتها بلا كود (باركود المصنع عليها).'),
                    style: AppType.label(color: AppColors.textMid).copyWith(fontSize: 13, height: 1.5),
                  ),
                  const SizedBox(height: Sp.md),
                  FilledButton.icon(
                    key: const ValueKey('sales-scan-new'),
                    style: FilledButton.styleFrom(
                      backgroundColor: widget.canItems ? AppColors.brand : LockedStyle.box,
                      foregroundColor: widget.canItems ? AppColors.onBrand : LockedStyle.glyph,
                      minimumSize: const Size.fromHeight(44),
                    ),
                    onPressed: widget.canItems
                        ? () => _done('new', code: widget.code)
                        : () => showNoPermission(context, action: true, message: widget.lockMessage),
                    icon: Icon(widget.canItems ? LucideIcons.plus300 : LucideIcons.lock300, size: 16),
                    label: Text(tl('مادّة جديدة بهذا الكود')),
                  ),
                  if (noCode.isNotEmpty) ...[
                    const SizedBox(height: Sp.lg),
                    SheetSection(
                      label: tl('أسنده لمادّة موجودة'),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _CategoryField(
                            fieldKey: const ValueKey('sales-scan-assign-pick'),
                            text: _assign?.name ?? tl('اختر مادّةً بلا كود…'),
                            onTap: widget.canItems && !_busy ? () => _pickAssign(noCode) : () {},
                          ),
                          const SizedBox(height: Sp.sm),
                          OutlinedButton.icon(
                            key: const ValueKey('sales-scan-assign'),
                            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(42)),
                            onPressed: widget.canItems && _assign != null && !_busy ? _assignCode : null,
                            icon: Icon(widget.canItems ? LucideIcons.link2300 : LucideIcons.lock300, size: 16),
                            label: Text(tl('إسناد الكود')),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}

/// ورقٌ وشكلٌ مختاران للملصقات — يبقيان للجلسة (المرّة التالية كما اختار).
class _LabelPrefs {
  static LabelPaper paper = LabelPaper.receipt58;
  static LabelCode code = LabelCode.barcode;
  static bool price = true;
}

/// «ملصق المادّة»: المعاينة، و«ولّد كوداً» لمادّةٍ بلا كود، وشكل الكود، والورق، وعدد النسخ (بعدد الكمّيّة افتراضاً)، والسعر.
class _LabelSheet extends StatefulWidget {
  const _LabelSheet({
    required this.item,
    required this.companyKey,
    required this.canItems,
    required this.onCoded,
    this.lockMessage,
  });
  final SaleItem item;
  final String? companyKey;
  final bool canItems;
  final String? lockMessage;

  /// وُلّد للمادّة كود — القائمة تتحدّث (ولو أُغلقت النافذة بالسحب بعدها).
  final VoidCallback onCoded;

  @override
  State<_LabelSheet> createState() => _LabelSheetState();
}

class _LabelSheetState extends State<_LabelSheet> {
  late String _code = (widget.item.code ?? '').trim();
  late final _copies =
      TextEditingController(text: '${widget.item.qty.round().clamp(1, kMaxLabelCopies)}');
  bool _busy = false;
  String? _shop;

  int? get _copiesN {
    final n = int.tryParse(_copies.text.trim());
    return n != null && n >= 1 && n <= kMaxLabelCopies ? n : null;
  }

  @override
  void initState() {
    super.initState();
    unawaited(ReceiptService.identityFor(widget.companyKey).then((id) {
      if (mounted) setState(() => _shop = id.shop.trim().isEmpty ? null : id.shop.trim());
    }).catchError((_) {}));
  }

  @override
  void dispose() {
    _copies.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    setState(() => _busy = true);
    final r = await SalesApi.generateCode(widget.item.id, companyKey: widget.companyKey);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok && r.code != null) {
      setState(() => _code = r.code!);
      widget.onCoded();
      showSheetSnack(context, tl('صار لـ«{0}» كود: {1}', [widget.item.name, SaleCategoryTree.codeInText(r.code!)]));
      return;
    }
    showSheetSnack(context, r.message ?? tl('تعذّر توليد الكود'), isError: true);
  }

  Future<void> _print() async {
    final n = _copiesN;
    if (_code.isEmpty || n == null) return;
    setState(() => _busy = true);
    final r = await LabelPrint.print(
      items: [(name: widget.item.name, code: _code, price: widget.item.salePrice)],
      copies: n,
      paper: _LabelPrefs.paper,
      code: _LabelPrefs.code,
      showPrice: _LabelPrefs.price,
      shop: _shop,
      money: _money,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    await showPrintResult(context, r);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final kind = _code.isEmpty ? _LabelPrefs.code : LabelPrint.kindOf(_code, _LabelPrefs.code);
    final n = _copiesN;
    return DesignSheet(
        header: SheetHeaderBar(
          icon: LucideIcons.printer300,
          title: tl('طباعة ملصق'),
          subtitle: widget.item.name,
          onClose: () {
            if (!_busy) Navigator.of(context).pop();
          },
        ),
        footer: SheetFooterBar(
          key: const ValueKey('sales-label-print'),
          label: n == null ? tl('اطبع') : LabelPrint.printLabel(n),
          icon: LucideIcons.printer300,
          enabled: _code.isNotEmpty && n != null && !_busy,
          busy: _busy,
          onPressed: _print,
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_code.isNotEmpty)
              SaleLabelPreview(
                name: widget.item.name,
                code: _code,
                price: _LabelPrefs.price ? _money(widget.item.salePrice) : null,
                shop: _shop,
                qr: kind == LabelCode.qr,
              )
            else
              Container(
                padding: const EdgeInsets.all(Sp.md),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(R.lg),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  children: [
                    Text(
                      tl('لا كود لهذه المادّة — ولّد لها كوداً داخليّاً يُطبع على ملصقها ويقرؤه القارئ.'),
                      textAlign: TextAlign.center,
                      style: AppType.label(color: AppColors.textBody).copyWith(fontSize: 13, height: 1.5),
                    ),
                    const SizedBox(height: Sp.sm),
                    FilledButton.icon(
                      key: const ValueKey('sales-label-generate'),
                      style: FilledButton.styleFrom(
                        backgroundColor: widget.canItems ? AppColors.brand : LockedStyle.box,
                        foregroundColor: widget.canItems ? AppColors.onBrand : LockedStyle.glyph,
                      ),
                      onPressed: _busy
                          ? null
                          : widget.canItems
                              ? _generate
                              : () => showNoPermission(context, action: true, message: widget.lockMessage),
                      icon: Icon(widget.canItems ? LucideIcons.wand2300 : LucideIcons.lock300, size: 16),
                      label: Text(tl('ولّد كوداً')),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: Sp.lg),
            SheetSection(
              label: tl('شكل الكود'),
              footnote: _code.isNotEmpty && _LabelPrefs.code == LabelCode.barcode && kind == LabelCode.qr
                  ? tl('الكود فيه حروفٌ لا يحملها الباركود — يُطبع QR.')
                  : null,
              child: Wrap(
                spacing: Sp.sm,
                runSpacing: Sp.sm,
                children: [
                  SheetQuickChip(
                    icon: LucideIcons.barcode300,
                    label: tl('باركود — للقارئ'),
                    selected: _LabelPrefs.code == LabelCode.barcode,
                    onTap: () => setState(() => _LabelPrefs.code = LabelCode.barcode),
                  ),
                  SheetQuickChip(
                    icon: LucideIcons.qrCode300,
                    label: tl('QR — للموبايل'),
                    selected: _LabelPrefs.code == LabelCode.qr,
                    onTap: () => setState(() => _LabelPrefs.code = LabelCode.qr),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Sp.lg),
            SheetSection(
              label: tl('الورق'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final p in LabelPaper.values)
                    InkWell(
                      key: ValueKey('sales-label-paper-${p.name}'),
                      borderRadius: BorderRadius.circular(R.md),
                      onTap: () => setState(() => _LabelPrefs.paper = p),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: Sp.sm),
                        child: Row(
                          children: [
                            Icon(_LabelPrefs.paper == p ? LucideIcons.circleCheck300 : LucideIcons.circle300,
                                size: 18, color: _LabelPrefs.paper == p ? AppColors.brand : AppColors.textLow),
                            const SizedBox(width: Sp.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(LabelPrint.titleOf(p),
                                      style: AppType.label(color: AppColors.textHi).copyWith(
                                          fontWeight: _LabelPrefs.paper == p ? FontWeight.w700 : FontWeight.w500)),
                                  Text(LabelPrint.subOf(p),
                                      style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: Sp.md),
            SheetSection(
              label: tl('عدد النسخ'),
              footnote: n == null ? tl('من 1 إلى {0}', [kMaxLabelCopies]) : tl('افتراضاً بعدد الكمّيّة'),
              child: _SheetText(
                controller: _copies,
                icon: LucideIcons.copy300,
                maxLength: 3,
                keyboardType: TextInputType.number,
                ltr: true,
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(height: Sp.sm),
            Row(
              children: [
                Expanded(
                  child: Text(tl('السعر على الملصق'), style: AppType.label(color: AppColors.textHi)),
                ),
                Switch(
                  value: _LabelPrefs.price,
                  activeThumbColor: AppColors.brand,
                  onChanged: (v) => setState(() => _LabelPrefs.price = v),
                ),
              ],
            ),
          ],
        ),
    );
  }
}

/// سطرٌ منقّط حين لا موادّ مباشرةً في الفرع المفتوح (أو كلّها في أفرعها).
class _BranchNote extends StatelessWidget {
  const _BranchNote(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      key: const ValueKey('sales-cat-empty'),
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.lg),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.5),
      ),
    );
  }
}

/// «ولّد كوداً» بجانب خانة الكود (مادّةٌ بلا كود): مفعّلٌ ⇒ يُولَّد عند الحفظ.
class _AutoCodeToggle extends StatelessWidget {
  const _AutoCodeToggle({required this.on, required this.onTap});
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Tooltip(
      message: tl('ولّد كوداً داخليّاً عند الحفظ'),
      child: Material(
        key: const ValueKey('sales-item-code-auto'),
        color: on ? AppColors.brandSoftBg : AppColors.surfaceInput,
        borderRadius: BorderRadius.circular(R.lg),
        child: InkWell(
          borderRadius: BorderRadius.circular(R.lg),
          onTap: onTap,
          child: Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: on ? AppColors.brand : AppColors.controlBorder),
            ),
            child: Icon(LucideIcons.wand2300, size: 18, color: on ? AppColors.brand : AppColors.textMid),
          ),
        ),
      ),
    );
  }
}

// ─────────────── «المخزن المشترك» (٢٠ ديسمبر ٢٠٢٦) ───────────────
// المالك: «مخزون واحد لأكثر من شركة» ثمّ قراره «كلّ المخزون»، والربح والصندوق للبائعة. صفحاتٌ من حساب Pro تبيع من مخزونٍ واحد —
// الموادّ والكمّيّة والكلفة لصاحب المخزن، والبيع وحركته ونقده لكلّ صفحةٍ وحدها. الإدارة بتوكن الحساب (AccountApi.salesPool) لصاحب
// الحساب وحده؛ الخادم يحرس الصفحات والتكرار والجلسة — هنا الاختيار والشرح.

/// سطرٌ فوق الموادّ: المخزون مشتركٌ بين كذا صفحة (موادّه عند …) أو لهذه الصفحة وحدها، وزرّ الإدارة لصاحب الحساب.
class _PoolBanner extends StatelessWidget {
  const _PoolBanner({required this.pool, required this.account, this.onManage});
  final StockPool? pool;
  final SalesPoolAccount? account;
  final VoidCallback? onManage;

  String get _text {
    final p = pool;
    if (p == null) return tl('مخزون هذه الصفحة لها وحدها — تستطيع جعله مشتركاً مع صفحاتك الأخرى');
    final holder = p.isHolder ? tl('هذه الصفحة') : (account?.nameOf(p.holder) ?? tl('صفحةٍ أخرى من حسابك'));
    return tl('المخزون مشترك بين {0} صفحات — الموادّ عند «{1}»، والبيع ونقده لكلّ صفحةٍ وحدها', [p.pages, holder]);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      key: const ValueKey('sales-pool-banner'),
      padding: const EdgeInsets.fromLTRB(Sp.md, Sp.sm, Sp.md, Sp.sm),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(top: 2, end: Sp.sm),
                child: Icon(LucideIcons.boxes300, size: 16, color: AppColors.textMid),
              ),
              Expanded(
                child: Text(
                  _text,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.5),
                ),
              ),
            ],
          ),
          if (onManage != null)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                key: const ValueKey('sales-pool-manage'),
                onPressed: onManage,
                icon: const Icon(LucideIcons.settings2300, size: 15),
                label: Text(pool == null ? tl('مخزنٌ مشترك') : tl('إدارة المخزن المشترك')),
              ),
            ),
        ],
      ),
    );
  }
}

/// أكواد الموادّ داخل رسالة الخادم («MS-00012»، «TP-Link») معزولةً بالاتّجاه — لا تنكسر عند الشرطة داخل سطرٍ عربيّ (كالويب isolateCodes).
String _isolateCodes(String m) =>
    m.replaceAllMapped(RegExp(r'[A-Za-z0-9]+(?:[-._/][A-Za-z0-9]+)+'), (x) => SaleCategoryTree.codeInText(x[0]!));

/// نافذة «المخزن المشترك»: صفحات الحساب بخانات الاختيار، وصاحب المخزن، وحفظٌ/فكّ — يرجع true حين تغيّر شيء.
class _SalesPoolSheet extends StatefulWidget {
  const _SalesPoolSheet({required this.account, required this.pageId});
  final SalesPoolAccount account;

  /// الصفحة المفتوحة — تُختار افتراضاً.
  final String pageId;

  @override
  State<_SalesPoolSheet> createState() => _SalesPoolSheetState();
}

class _SalesPoolSheetState extends State<_SalesPoolSheet> {
  SalesPoolAccount get _a => widget.account;
  bool get _hasPool => _a.holder != null;
  late String _holder = _a.holder ??
      (_a.pages.any((p) => p.adminId == widget.pageId) ? widget.pageId : (_a.pages.isEmpty ? '' : _a.pages.first.adminId));
  late final Set<String> _picked = {..._a.members, _holder};
  bool _busy = false;
  bool _confirmDissolve = false;
  String? _error;

  bool _isPage(String id) => _a.pages.any((p) => p.adminId == id);
  List<String> get _chosen => [_holder, ..._picked.where((id) => id != _holder)].where(_isPage).toList();

  /// صفحةٌ بمخزنٍ مشتركٍ غير هذا — لا تُختار (تخرج منه أوّلاً).
  bool _elsewhere(SalesPoolPage p) => p.poolHolder != null && p.poolHolder != (_a.holder ?? _holder);

  bool get _changed {
    final c = _chosen;
    if (!_hasPool) return c.length >= 2;
    return _a.holder != _holder || c.length != _a.members.length || c.any((id) => !_a.members.contains(id));
  }

  void _toggle(SalesPoolPage p) {
    if (p.adminId == _holder || _busy) return;
    setState(() {
      if (!_picked.remove(p.adminId)) _picked.add(p.adminId);
      _error = null;
    });
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await AccountApi.setSalesPool(holder: _holder, members: _chosen);
    if (!mounted) return;
    if (r.ok) {
      showSheetSnack(context, _hasPool ? tl('تمّ تعديل المخزن المشترك') : tl('صار المخزون مشتركاً بين الصفحات المختارة'));
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = (r.message == null ? null : _isolateCodes(r.message!)) ??
          (r.unsure
              ? tl('تعذّر التأكّد من النتيجة — أعد فتح «المخزن المشترك» لترى حاله الآن قبل أيّ إعادة')
              : tl('تعذّرت العمليّة — حاول بعد قليل'));
    });
  }

  Future<void> _dissolve() async {
    final h = _a.holder;
    if (h == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await AccountApi.dissolveSalesPool(h);
    if (!mounted) return;
    if (r.ok) {
      showSheetSnack(context, tl('فُكّ المخزن — كلّ صفحةٍ استردّت موادّها'));
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _confirmDissolve = false;
      _error = (r.message == null ? null : _isolateCodes(r.message!)) ??
          (r.unsure
              ? tl('تعذّر التأكّد من النتيجة — أعد فتح «المخزن المشترك» لترى حاله الآن قبل أيّ إعادة')
              : tl('تعذّرت العمليّة — حاول بعد قليل'));
    });
  }

  Widget _pageRow(SalesPoolPage p) {
    final isHolder = p.adminId == _holder;
    final on = isHolder || _picked.contains(p.adminId);
    final other = _elsewhere(p);
    final full = !on && _chosen.length >= _a.maxPages;
    final off = other || full;
    final note = other
        ? tl('بمخزنٍ مشتركٍ آخر')
        : !p.salesEnabled
            ? tl('المبيعات غير مفعّلة لها')
            : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.xs),
      child: Material(
        color: on ? AppColors.brandSoftBg : AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        child: InkWell(
          key: ValueKey('pool-page-${p.adminId}'),
          borderRadius: BorderRadius.circular(R.md),
          onTap: isHolder || off || _busy ? null : () => _toggle(p),
          child: Opacity(
            opacity: off ? 0.55 : 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.xs),
              child: Row(
                children: [
                  Checkbox(value: on, onChanged: isHolder || off || _busy ? null : (_) => _toggle(p)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label(color: AppColors.textHi)),
                        if (p.company != null || note != null)
                          Text(
                            [if (p.company != null) p.company!, if (note != null) note].join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5),
                          ),
                      ],
                    ),
                  ),
                  if (isHolder)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(start: Sp.xs),
                      child: _Chip(tl('صاحب المخزن'), AppTone.brand),
                    )
                  else if (on && !_hasPool && !off)
                    TextButton(
                      key: ValueKey('pool-holder-${p.adminId}'),
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _picked.add(p.adminId);
                                _holder = p.adminId;
                                _error = null;
                              }),
                      child: Text(tl('اجعلها صاحبته')),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final pages = _a.pages;
    final n = _chosen.length;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.boxes300,
        title: tl('المخزن المشترك'),
        subtitle: tl('صفحاتٌ تبيع من مخزونٍ واحد — والبيع ونقده لكلّ صفحةٍ وحدها'),
        onClose: () {
          if (!_busy) Navigator.of(context).pop();
        },
      ),
      footer: pages.length < 2
          ? null
          : SheetFooterBar(
              key: const ValueKey('pool-save'),
              label: _hasPool ? tl('حفظ التعديل') : tl('اجعل المخزون مشتركاً ({0})', [n]),
              icon: LucideIcons.boxes300,
              enabled: !_busy && _changed && n >= 2,
              busy: _busy,
              onPressed: _save,
            ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tl('الصفحات المختارة تبيع وتشتري من مخزونٍ واحد. البيع وربحه ونقده وصندوقه لكلّ صفحةٍ وحدها كما الآن. الصفحة التي تخرج تستردّ موادّها بكمّيّتها ساعتها.'),
            style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.6),
          ),
          const SizedBox(height: Sp.md),
          if (pages.length < 2)
            _BranchNote(tl('تحتاج صفحتين على الأقلّ في «شركاتي» تدعمان المبيعات'))
          else ...[
            for (final p in pages) _pageRow(p),
            const SizedBox(height: Sp.xs),
            Text(
              tl('صاحب المخزن «{0}» تبقى عنده موادّه دائماً. مادّتان بالاسم نفسه أو بالكود نفسه بين صفحتين تمنع الانضمام حتى تغيّر أحدهما. الأفرع بالاسم نفسه تصير فرعاً واحداً.',
                  [_a.nameOf(_holder)]),
              style: AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.6),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: Sp.md),
            Container(
              key: const ValueKey('pool-error'),
              padding: const EdgeInsets.all(Sp.md),
              decoration: BoxDecoration(color: AppColors.dangerSoftBg, borderRadius: BorderRadius.circular(R.md)),
              child: Text(_error!, style: AppType.body(color: AppColors.error).copyWith(fontSize: 12.5, height: 1.6)),
            ),
          ],
          if (_hasPool) ...[
            const SizedBox(height: Sp.md),
            if (!_confirmDissolve)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const ValueKey('pool-dissolve'),
                  onPressed: _busy ? null : () => setState(() => _confirmDissolve = true),
                  icon: Icon(LucideIcons.unlink300, size: 16, color: AppColors.error),
                  label: Text(tl('فكّ المخزن'), style: AppType.label(color: AppColors.error)),
                ),
              )
            else
              Container(
                padding: const EdgeInsets.all(Sp.md),
                decoration: BoxDecoration(color: AppColors.warningSoftBg, borderRadius: BorderRadius.circular(R.md)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      tl('كلّ صفحةٍ تستردّ الموادّ التي أدخلتها بكمّيّتها الآن، و«{0}» تبقى بموادّها. البيوع والحركات السابقة لا تتغيّر.',
                          [_a.nameOf(_a.holder!)]),
                      style: AppType.body(color: AppColors.textHi).copyWith(fontSize: 12.5, height: 1.6),
                    ),
                    const SizedBox(height: Sp.sm),
                    Wrap(
                      spacing: Sp.sm,
                      runSpacing: Sp.xs,
                      children: [
                        FilledButton.icon(
                          key: const ValueKey('pool-dissolve-confirm'),
                          style: FilledButton.styleFrom(backgroundColor: AppColors.error),
                          onPressed: _busy ? null : _dissolve,
                          icon: const Icon(LucideIcons.unlink300, size: 16),
                          label: Text(tl('نعم، فكّ المخزن')),
                        ),
                        TextButton(
                          onPressed: _busy ? null : () => setState(() => _confirmDissolve = false),
                          child: Text(tl('تراجع')),
                        ),
                      ],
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
