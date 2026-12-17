import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/field_team_api.dart';
import '../../core/util/bidi.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'field_check_send.dart' show fieldCheckKindText;
import 'field_check_settings.dart';
import 'field_team_widgets.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «الأنواع والإسناد» (الموقع TypesTab — المالك: «المدير يحدد نوع التذكره والى من تسند حيث تحول تلقائي او يدوي»): كلّ نوع مهمّةٍ
/// يربط أنواعاً من تذاكر المشتركين فتصير كلّ تذكرةٍ منها مهمّة — تُسند فوراً لشخصه (تلقائيّ) أو تنتظر إسنادك (يدويّ). كلّ نوع تذكرةٍ
/// يُربط بنوعٍ واحد: المأخوذ بنوعٍ آخر يظهر مقفلاً باسم صاحبه.
class FieldTypesTab extends StatefulWidget {
  const FieldTypesTab({
    super.key,
    required this.tick,
    required this.onChanged,
    required this.onRefresh,
    this.canAdmin = true,
    this.team,
    this.company,
    this.lockReason,
  });
  final int tick;
  final VoidCallback onChanged;
  final Future<void> Function() onRefresh;

  /// شركة القسم في «كل الشركات» (null ⇒ المفتوحة) — كلّ نداءٍ بها صراحةً.
  final String? company;

  /// سبب قفل الأنواع والإعدادات لشركة القسم («كل الشركات») — يتقدّم على سبب الصفحة؛ null: سببها كما كان.
  final String? lockReason;

  /// إضافة الأنواع وتعديلها وحذفها — مدير الصفحة وحده (٢٦ نوفمبر: الموظّف يراها مقفلةً بمكانها)، وفي صفحةٍ لها فريقها.
  final bool canAdmin;

  /// «فريق واحد لكلّ صفحاتك»: الأنواع والإعدادات من صفحة الفريق هذه ⇒ سطرٌ ظاهر، وسبب القفل اسمها.
  final FieldTeamRef? team;

  @override
  State<FieldTypesTab> createState() => _FieldTypesTabState();
}

class _FieldTypesTabState extends State<FieldTypesTab> {
  /// سبب قفل الإدارة المعروض: شركة القسم أوّلاً، ثمّ فريق الصفحة الأخرى أو «للمدير وحده».
  String get _reason => widget.lockReason ?? fieldAdminReason(widget.team);

  List<FieldType>? _types;
  List<FieldTicketCategory> _cats = const [];
  List<FieldStaff> _staff = const [];
  String? _error;
  bool _loading = true;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant FieldTypesTab old) {
    super.didUpdateWidget(old);
    if (old.tick != widget.tick) unawaited(_load(quiet: true));
  }

  Future<void> _load({bool quiet = false}) async {
    final seq = ++_seq;
    if (!quiet && _types == null) setState(() => _loading = true);
    final (types, staff) = await (FieldTeamApi.types(company: widget.company), FieldTeamApi.staff(company: widget.company)).wait;
    if (!mounted || seq != _seq) return;
    setState(() {
      _loading = false;
      if (types.items != null) {
        _types = types.items;
        _cats = types.categories;
        _error = null;
      } else if (_types == null) {
        _error = types.error;
      }
      if (staff.items != null) _staff = staff.items!;
    });
  }

  String _catLabel(String key) {
    for (final c in _cats) {
      if (c.key == key) return c.label;
    }
    return key;
  }

  FieldStaff? _staffById(int? id) {
    for (final s in _staff) {
      if (s.id == id) return s;
    }
    return null;
  }

  Future<void> _edit(FieldType? t) async {
    final all = _types ?? const <FieldType>[];
    final done = await showFieldSheet<bool>(
      context,
      FieldTypeSheet(edit: t, categories: _cats, staff: _staff, company: widget.company, others: [
        for (final x in all)
          if (t == null || x.id != t.id) x
      ]),
    );
    if (mounted && done == true) widget.onChanged();
  }

  Future<void> _delete(FieldType t) async {
    final ok = await showConfirmSheet(
      context,
      title: tl('حذف النوع «{0}»؟', [t.name]),
      message: tl('المهامّ السابقة تبقى بسجلّها، وتذاكره الجديدة تبقى تذاكر حتى تربطها بنوعٍ آخر. لا يمكن التراجع.'),
      confirmLabel: tl('حذف'),
      icon: LucideIcons.trash2300,
      tone: AppTone.danger,
    );
    if (ok != true || !mounted) return;
    final r = await FieldTeamApi.deleteType(t.id, company: widget.company);
    if (!mounted) return;
    if (!r.ok) {
      showSheetSnack(context, r.error ?? tl('تعذّر الحذف'), isError: true);
      return;
    }
    showSheetSnack(context, tl('حُذف النوع «{0}»', [t.name]));
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final items = _types ?? const <FieldType>[];
    return RefreshIndicator(
      onRefresh: () => Future.wait([widget.onRefresh(), _load(quiet: true)]),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.huge),
        children: [
          if (widget.team != null) ...[
            FieldSharedNote(key: const ValueKey('field-types-shared-note'), team: widget.team!, what: tl('أنواع المهامّ وإعدادات الفحص')),
            const SizedBox(height: Sp.md),
          ],
          FieldCard(
            key: const ValueKey('field-types-flow'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              FieldSectionHead(
                icon: LucideIcons.workflow300,
                tone: AppTone.info,
                title: tl('من التذكرة إلى الفنّي'),
                desc:
                    tl('اربط أنواع تذاكر المشتركين بنوع مهمّة، فتصير كلّ تذكرةٍ منها مهمّةً بنفسها. نوع التذكرة غير المربوط يبقى تذكرةً كما هو.'),
              ),
              const SizedBox(height: Sp.md),
              Wrap(spacing: Sp.x6, runSpacing: Sp.x6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                FieldPill(label: tl('تذكرة من المشترك'), icon: LucideIcons.ticket300),
                Icon(LucideIcons.arrowLeft300, size: 15, color: AppColors.textLow),
                FieldPill(label: tl('نوع المهمّة'), tone: AppTone.brand, icon: LucideIcons.clipboardList300),
                Icon(LucideIcons.arrowLeft300, size: 15, color: AppColors.textLow),
                FieldPill(label: tl('تلقائيّ: لفنّيّك فوراً'), tone: AppTone.success, icon: LucideIcons.zap300),
                Text(tl('أو'), style: AppType.micro(color: AppColors.textMid)),
                FieldPill(label: tl('يدويّ: تختار أنت'), tone: AppTone.warning, icon: LucideIcons.hand300),
              ]),
              const SizedBox(height: Sp.md),
              // «مهامّ الفحص» (٩ ديسمبر): مشاكل الفحص كتذاكر المشترك — مربوطةٌ بنوع، يدويّاً بـ«أرسل للصيانة» أو تلقائيّاً
              Text(
                tl('ومشاكل الفحص (الكيبل، الإشارة، الضوء…) تُربط بنوعٍ كذلك: تُرسل يدويّاً بـ«أرسل للصيانة» من «الفحص العامّ» وصفحة المشترك، أو تلقائيّاً من «مهامّ الفحص التلقائيّة».'),
                key: const ValueKey('field-types-flow-check'),
                style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.55),
              ),
            ]),
          ),
          const SizedBox(height: Sp.md),
          FieldCheckSettingsCard(tick: widget.tick, company: widget.company, lockReason: widget.lockReason),
          const SizedBox(height: Sp.lg),
          Row(children: [
            Expanded(
              child: Text.rich(TextSpan(children: [
                TextSpan(text: tl('الأنواع'), style: AppType.bodyBold(color: AppColors.textHi)),
                if (items.isNotEmpty) TextSpan(text: ' (${items.length})', style: AppType.body(color: AppColors.textMid)),
              ])),
            ),
            if (widget.canAdmin)
              FieldFilledButton(
                key: const ValueKey('field-type-add'),
                icon: LucideIcons.plus300,
                label: tl('نوع جديد'),
                onTap: _types == null ? null : () => unawaited(_edit(null)),
              )
            else
              FieldOutlineButton(
                key: const ValueKey('field-type-add-locked'),
                icon: LucideIcons.lock300,
                label: tl('نوع جديد'),
                onTap: () => fieldLockedTap(context, _reason),
              ),
          ]),
          const SizedBox(height: Sp.md),
          if (_loading && _types == null)
            const Padding(padding: EdgeInsets.only(top: Sp.huge), child: LookLoading(child: Center(child: CircularProgressIndicator())))
          else if (_types == null)
            FieldCenterState(
              key: const ValueKey('field-types-error'),
              icon: LucideIcons.circleX300,
              tone: AppTone.danger,
              title: tl('تعذّر جلب الأنواع'),
              sub: _error ?? tl('اسحب للأسفل لإعادة المحاولة'),
            )
          else if (items.isEmpty)
            FieldCenterState(
              key: ValueKey('field-types-empty'),
              icon: LucideIcons.clipboardList300,
              title: tl('لا أنواع بعد'),
              sub: tl('مثلاً: «صيانة الشبكة» تربط «انقطاع أو بطء» و«الراوتر والجهاز» وتُسند تلقائيّاً لفنّيّك'),
            )
          else
            for (final t in items) ...[
              _TypeCard(
                type: t,
                catLabel: _catLabel,
                person: t.isAuto ? _staffById(t.defaultStaffId) : null,
                canAdmin: widget.canAdmin,
                lockReason: _reason,
                onEdit: () => unawaited(_edit(t)),
                onDelete: () => unawaited(_delete(t)),
              ),
              const SizedBox(height: Sp.sm),
            ],
        ],
      ),
    );
  }
}

class _TypeCard extends StatelessWidget {
  const _TypeCard({
    required this.type,
    required this.catLabel,
    required this.person,
    required this.onEdit,
    required this.onDelete,
    this.canAdmin = true,
    this.lockReason,
  });
  final bool canAdmin;

  /// سبب قفل «تعديل» (الصفحة تستخدم فريق غيرها، أو «للمدير وحده»).
  final String? lockReason;
  final FieldType type;
  final String Function(String key) catLabel;
  final FieldStaff? person;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final t = type;
    return FieldCard(
      key: ValueKey('field-type-${t.id}'),
      dim: !t.isActive,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          FieldIconBox(icon: LucideIcons.clipboardList300, tone: t.isActive ? AppTone.brand : AppTone.neutral),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(iso(t.name), style: AppType.bodyBold(color: AppColors.textHi)),
              Text(
                t.ticketCategories.isEmpty && t.checkKinds.isEmpty
                    ? tl('بلا تذاكر ولا مشاكل فحصٍ مربوطة — للمهامّ اليدويّة')
                    : [
                        if (t.ticketCategories.isNotEmpty) tl('{0} من أنواع التذاكر', [t.ticketCategories.length]),
                        if (t.checkKinds.isNotEmpty) tl('{0} من مشاكل الفحص', [t.checkKinds.length]),
                      ].join(' · '),
                style: AppType.micro(color: AppColors.textMid),
              ),
            ]),
          ),
          if (!t.isActive) ...[const SizedBox(width: Sp.sm), FieldPill(label: tl('موقوف'))],
        ]),
        if (t.ticketCategories.isNotEmpty) ...[
          const SizedBox(height: Sp.md),
          Wrap(spacing: Sp.x6, runSpacing: Sp.x6, children: [
            for (final k in t.ticketCategories) FieldPill(label: catLabel(k), tone: AppTone.info, icon: LucideIcons.ticket300),
          ]),
        ],
        if (t.checkKinds.isNotEmpty) ...[
          const SizedBox(height: Sp.sm),
          Wrap(key: ValueKey('field-type-kinds-${t.id}'), spacing: Sp.x6, runSpacing: Sp.x6, children: [
            for (final k in t.checkKinds) FieldPill(label: fieldCheckKindText(k), tone: AppTone.warning, icon: LucideIcons.radar300),
          ]),
        ],
        const SizedBox(height: Sp.md),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm + 2),
          decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
          child: t.isAuto
              ? Wrap(spacing: Sp.x6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Icon(LucideIcons.zap300, size: 15, color: AppColors.success),
                  Text(tl('تلقائيّ'), style: AppType.label(color: AppColors.textMid)),
                  Icon(LucideIcons.arrowLeft300, size: 13, color: AppColors.textLow),
                  if (t.isLeast)
                    Text(tl('الأقلّ شغلاً من الفنّيّين'),
                        key: ValueKey('field-type-least-${t.id}'),
                        style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700))
                  else if (person != null) ...[
                    FieldAvatar(name: person!.fullName, size: 22),
                    Text(iso(person!.fullName), style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
                    if (!person!.isActive) Text(tl('(موقوف — تنتظر إسنادك)'), style: AppType.micro(color: AppColors.warningOnSoft)),
                  ] else
                    Text(tl('لم يعد في الفريق — تنتظر إسنادك'),
                        style: AppType.label(color: AppColors.warningOnSoft).copyWith(fontWeight: FontWeight.w700)),
                ])
              : Row(children: [
                  Icon(LucideIcons.hand300, size: 15, color: AppColors.warningOnSoft),
                  const SizedBox(width: Sp.x6),
                  Expanded(child: Text(tl('يدويّ — تظهر في «بانتظار الإسناد»'), style: AppType.label(color: AppColors.textHi))),
                ]),
        ),
        const SizedBox(height: Sp.md),
        Divider(height: 1, color: AppColors.border),
        const SizedBox(height: Sp.md),
        Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
          if (canAdmin) ...[
            FieldOutlineButton(key: ValueKey('field-type-edit-${t.id}'), icon: LucideIcons.pencil300, label: tl('تعديل'), onTap: onEdit),
            FieldOutlineButton(
              key: ValueKey('field-type-del-${t.id}'),
              icon: LucideIcons.trash2300,
              tone: AppTone.danger,
              label: tl('حذف'),
              onTap: onDelete,
            ),
          ] else
            FieldOutlineButton(
              key: ValueKey('field-type-locked-${t.id}'),
              icon: LucideIcons.lock300,
              label: tl('تعديل'),
              onTap: () => fieldLockedTap(context, lockReason ?? kFieldNeedAdmin),
            ),
        ]),
      ]),
    );
  }
}

/// «نوع جديد» / «تعديل»: الاسم، وتذاكر المشتركين المربوطة (المأخوذ بنوعٍ آخر مقفلٌ باسم صاحبه)، والإسناد تلقائيّاً لشخصٍ أو يدويّاً،
/// وفعّال/موقوف. تُرجع true إن حُفظ.
class FieldTypeSheet extends StatefulWidget {
  const FieldTypeSheet({super.key, this.edit, required this.categories, required this.staff, required this.others, this.company});
  final FieldType? edit;
  final List<FieldTicketCategory> categories;
  final List<FieldStaff> staff;
  final List<FieldType> others;

  /// شركة القسم في «كل الشركات» (null ⇒ المفتوحة) — تُلتقط لحظة فتح الورقة.
  final String? company;

  @override
  State<FieldTypeSheet> createState() => _FieldTypeSheetState();
}

class _FieldTypeSheetState extends State<FieldTypeSheet> {
  late final _name = TextEditingController(text: widget.edit?.name ?? '');
  late final Set<String> _picked = {...?widget.edit?.ticketCategories};
  late String _mode = widget.edit?.assignMode ?? 'manual';
  late int? _staffId = widget.edit?.defaultStaffId;
  late bool _active = widget.edit?.isActive ?? true;
  bool _busy = false;

  /// «مهامّ الفحص» (٩ ديسمبر): مشاكل الفحص المربوطة بالنوع، وتوزيعه التلقائيّ: `fixed` شخصٌ ثابت · `least` الأقلّ شغلاً.
  late final Set<String> _kinds = {...?widget.edit?.checkKinds};
  late String _strategy = widget.edit?.assignStrategy ?? 'fixed';

  /// مشكلة الفحص ⇒ اسم النوع الفعّال الذي أخذها (الخادم يرفض ربطها بنوعين: CHECK_KIND_TAKEN).
  late final Map<String, String> _kindTakenBy = {
    for (final o in widget.others)
      if (o.isActive)
        for (final k in o.checkKinds) k: o.name,
  };

  /// نوع التذكرة ⇒ اسم النوع الذي أخذه.
  late final Map<String, String> _takenBy = {
    for (final o in widget.others)
      for (final k in o.ticketCategories) k: o.name,
  };

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _ok => !_busy && _name.text.trim().isNotEmpty && (_mode == 'manual' || _strategy == 'least' || _staffId != null);

  Future<void> _save() async {
    if (!_ok) return;
    setState(() => _busy = true);
    final r = await FieldTeamApi.saveType(
      id: widget.edit?.id,
      name: _name.text.trim(),
      ticketCategories: [
        for (final c in widget.categories)
          if (_picked.contains(c.key)) c.key
      ],
      assignMode: _mode,
      defaultStaffId: _staffId,
      isActive: _active,
      checkKinds: [
        for (final k in kFieldCheckKindKeys)
          if (_kinds.contains(k)) k
      ],
      assignStrategy: _strategy,
      company: widget.company,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      showSheetSnack(context, r.error ?? tl('تعذّر حفظ النوع'), isError: true);
      return;
    }
    showSheetSnack(context, tl('حُفظ النوع'));
    Navigator.of(context).pop(true);
  }

  Future<void> _pickStaff() async {
    final r = await showFieldPickSheet<int>(
      context,
      title: tl('لمن تُسند تلقائيّاً'),
      subtitle: tl('يصله إشعار كلّ مهمّةٍ من هذا النوع فوراً'),
      icon: LucideIcons.zap300,
      selected: _staffId,
      empty: tl('لا أحد في الفريق بعد — أضفه من «الفريق»'),
      options: [
        for (final s in widget.staff.where((s) => s.isActive))
          FieldPickOption<int>(value: s.id, label: s.fullName, sub: s.roleLabel, icon: LucideIcons.hardHat300),
      ],
    );
    if (r?.value != null && mounted) setState(() => _staffId = r!.value);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final e = widget.edit;
    String? staffName;
    for (final s in widget.staff) {
      if (s.id == _staffId) staffName = s.fullName;
    }
    return DesignSheet(
      header: SheetHeaderBar(
        icon: e == null ? LucideIcons.plus300 : LucideIcons.pencil300,
        title: e == null ? tl('نوع جديد') : tl('تعديل: {0}', [e.name]),
        subtitle: tl('تذاكر المشتركين ومشاكل الفحص المربوطة، ومن تُسند له'),
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('field-type-save'),
        label: tl('حفظ'),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: _ok,
        onPressed: _ok ? _save : null,
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SheetSection(
          label: tl('الاسم'),
          child: FieldTextBox(
            key: const ValueKey('field-type-name'),
            controller: _name,
            icon: LucideIcons.clipboardList300,
            hint: tl('مثلاً: صيانة الشبكة'),
            maxLength: 80,
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(height: Sp.lg),
        SheetSection(
          label: tl('تذاكر المشتركين المربوطة'),
          footnote: tl('كلّ نوع تذكرةٍ يُربط بنوعٍ واحد{0}', [_takenBy.isNotEmpty ? tl(' — المقفل مربوطٌ بنوعٍ آخر') : '']),
          child: Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
            for (final c in widget.categories)
              _CategoryChip(
                key: ValueKey('field-type-cat-${c.key}'),
                label: c.label,
                on: _picked.contains(c.key),
                owner: _picked.contains(c.key) ? null : _takenBy[c.key],
                onTap: () => setState(() => _picked.contains(c.key) ? _picked.remove(c.key) : _picked.add(c.key)),
              ),
          ]),
        ),
        const SizedBox(height: Sp.lg),
        SheetSection(
          label: tl('مشاكل الفحص المربوطة'),
          footnote: tl('«أرسل للصيانة» والمهامّ التلقائيّة تصل لهذا النوع — كلّ مشكلةٍ بنوعٍ واحد{0}',
              [_kindTakenBy.isNotEmpty ? tl(' — المقفل مربوطٌ بنوعٍ آخر') : '']),
          child: Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
            for (final k in kFieldCheckKindKeys)
              FieldToggleChip(
                key: ValueKey('field-type-kind-$k'),
                label: fieldCheckKindText(k),
                on: _kinds.contains(k),
                owner: _kinds.contains(k) ? null : _kindTakenBy[k],
                onTap: () => setState(() => _kinds.contains(k) ? _kinds.remove(k) : _kinds.add(k)),
              ),
          ]),
        ),
        const SizedBox(height: Sp.lg),
        SheetSection(
          label: tl('الإسناد'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _ModeCard(
              key: const ValueKey('field-type-auto'),
              on: _mode == 'auto',
              icon: LucideIcons.zap300,
              tone: AppTone.success,
              title: tl('تلقائيّ'),
              desc: tl('تُسند فوراً لمن تختاره ويصله إشعارها'),
              onTap: () => setState(() => _mode = 'auto'),
            ),
            const SizedBox(height: Sp.sm),
            _ModeCard(
              key: const ValueKey('field-type-manual'),
              on: _mode == 'manual',
              icon: LucideIcons.hand300,
              tone: AppTone.warning,
              title: tl('يدويّ'),
              desc: tl('تنتظر في «بانتظار الإسناد» لتختار أنت'),
              onTap: () => setState(() => _mode = 'manual'),
            ),
            if (_mode == 'auto') ...[
              const SizedBox(height: Sp.md),
              SheetSegmented(
                key: const ValueKey('field-type-strategy'),
                labels: [tl('شخصٌ ثابت'), tl('الأقلّ شغلاً')],
                selectedIndex: _strategy == 'least' ? 1 : 0,
                onSelect: (i) => setState(() => _strategy = i == 1 ? 'least' : 'fixed'),
              ),
              const SizedBox(height: Sp.sm),
              if (_strategy == 'least')
                FieldNote(
                  key: const ValueKey('field-type-least-note'),
                  icon: LucideIcons.users300,
                  text: tl('تُسند لأقلّ الفنّيّين مهامّاً جارية — المتّصلون الآن أوّلاً، ومن بلغ سقفه يُتخطّى (السقف من «مهامّ الفحص التلقائيّة»).'),
                )
              else
                FieldPickerBox(
                  key: const ValueKey('field-type-staff'),
                  icon: LucideIcons.userCheck300,
                  text: staffName,
                  placeholder: tl('لمن تُسند تلقائيّاً'),
                  onTap: _busy ? null : _pickStaff,
                ),
            ],
          ]),
        ),
        const SizedBox(height: Sp.lg),
        SheetSwitchRow(
          key: const ValueKey('field-type-active'),
          label: tl('النوع فعّال'),
          value: _active,
          onChanged: (v) => setState(() => _active = v),
        ),
      ]),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({super.key, required this.label, required this.on, required this.onTap, this.owner});
  final String label;
  final bool on;

  /// مأخوذٌ بنوعٍ آخر ⇒ مقفلٌ باسمه.
  final String? owner;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final taken = owner != null;
    final fg = on ? AppColors.brand : (taken ? AppColors.textLow : AppColors.textMid);
    return Material(
      color: on ? AppColors.brandSoftBg : AppColors.surface,
      borderRadius: BorderRadius.circular(R.pill),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.pill),
        onTap: taken ? null : onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.x6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.pill),
            border: Border.all(color: on ? AppColors.brand : AppColors.controlBorder, width: on ? BW.selected : BW.normal),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (on) ...[Icon(LucideIcons.check300, size: 14, color: fg), const SizedBox(width: 4)],
            if (taken) ...[Icon(LucideIcons.lock300, size: 13, color: fg), const SizedBox(width: 4)],
            Flexible(
              child: Text(
                taken ? '$label · $owner' : label,
                maxLines: 2,
                style: AppType.label(color: fg).copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({
    super.key,
    required this.on,
    required this.icon,
    required this.tone,
    required this.title,
    required this.desc,
    required this.onTap,
  });
  final bool on;
  final IconData icon;
  final AppTone tone;
  final String title;
  final String desc;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Semantics(
      selected: on,
      button: true,
      child: Material(
        color: on ? AppColors.brandSoftBg : AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        child: InkWell(
          borderRadius: BorderRadius.circular(R.lg),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(Sp.md),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: on ? AppColors.brand : AppColors.controlBorder, width: on ? BW.selected : BW.normal),
            ),
            child: Row(children: [
              FieldIconBox(icon: icon, tone: tone, size: 36),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: AppType.bodyStrong(color: AppColors.textHi)),
                  Text(desc, style: AppType.micro(color: AppColors.textMid).copyWith(height: 1.5)),
                ]),
              ),
              Icon(on ? LucideIcons.circleCheck300 : LucideIcons.circle300, size: 20, color: on ? AppColors.brand : AppColors.textLow),
            ]),
          ),
        ),
      ),
    );
  }
}
