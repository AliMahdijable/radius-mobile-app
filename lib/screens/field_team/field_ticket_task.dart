import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/field_team_api.dart';
import '../../core/util/bidi.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../services/merged_mode.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'field_row_gate.dart';
import 'field_task_screen.dart';
import 'field_team_widgets.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «حوّلها مهمّة» (٢٣ نوفمبر — كالموقع 67f4139): سطرٌ تحت أزرار حالة التذكرة في محادثتها.
///   • للتذكرة مهمّة ⇒ «مهمّة #N · حالتها · الفنّي» و«فتح المهمّة».
///   • لا مهمّة ⇒ «حوّلها مهمّة»: النوع (المربوط بنوع التذكرة افتراضاً) والشخص (شخص النوع التلقائيّ افتراضاً، وإلّا لاحقاً)، والعنوان
///     والمشترك والتفاصيل من التذكرة نفسها.
///   • الموظّف: مقفلٌ بمكانه بلا أيّ طلب (المرحلة الأولى للمدير وحده)، والقسم غير مفعّلٍ للصفحة ⇒ لا شيء.
///   • «كل الشركات» (١١ ديسمبر — الدفعة ب): تذكرة شركةٍ معروضة غير المفتوحة ([companyKey]) ⇒ حال القسم من ملخّص **شركتها**
///     ([FieldRowGate])، ومهمّتها وتحويلها عند فريقها هي بمفتاحها؛ والتحويل مقفلٌ بسببه حين لا يقبله الخادم موجَّهاً لها الآن.
class FieldTicketTaskRow extends StatefulWidget {
  const FieldTicketTaskRow({super.key, required this.ticketId, required this.category, this.companyKey});
  final int ticketId;
  final String category;

  /// شركة المحادثة لحظة فتحها (null = المفتوحة) — كلّ طلبات السطر والورقة لها صراحةً.
  final String? companyKey;

  @override
  State<FieldTicketTaskRow> createState() => _FieldTicketTaskRowState();
}

class _FieldTicketTaskRowState extends State<FieldTicketTaskRow> {
  FieldTicketTask? _task;

  /// قُرئت مهمّة التذكرة (أو تعذّرت) — قبلها لا سطر، فلا يتبدّل «حوّلها» بـ«مهمّة» أمام العين.
  bool _known = false;
  bool _failed = false;
  int _seq = 0;

  String? get _co => widget.companyKey;

  @override
  void initState() {
    super.initState();
    final co = _co;
    if (co == null) {
      FieldTeamState.gate.addListener(_onGate);
      unawaited(FieldTeamState.ensureFresh());
    } else {
      // ملخّص شركة المحادثة بطلبها الموجَّه — ما لم يُقرأ لا يظهر شيء
      FieldTeamCompanies.tick.addListener(_onGate);
      unawaited(FieldTeamCompanies.ensure(co));
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    FieldTeamState.gate.removeListener(_onGate);
    FieldTeamCompanies.tick.removeListener(_onGate);
    super.dispose();
  }

  void _onGate() {
    if (!mounted) return;
    setState(() {});
    if (!_known) unawaited(_load());
  }

  Future<void> _load() async {
    final g = FieldRowGate.of(_co);
    if (!g.visible || !g.canManage) return;
    final seq = ++_seq;
    final r = await FieldTeamApi.ticketTasks([widget.ticketId], company: _co);
    if (!mounted || seq != _seq) return;
    setState(() {
      _known = true;
      _failed = r == null;
      _task = r?[widget.ticketId];
    });
  }

  Future<void> _open(int id) async {
    await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => FieldTaskScreen(taskId: id, companyKey: _co)));
    if (mounted) unawaited(_load());
  }

  Future<void> _convert() async {
    final done = await showFieldSheet<bool>(
        context, FieldConvertSheet(ticketId: widget.ticketId, category: widget.category, companyKey: _co));
    if (mounted && done == true) unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final g = FieldRowGate.of(_co);
    if (!g.visible) return const SizedBox.shrink();
    if (!g.canManage) {
      return Padding(
        key: const ValueKey('ticket-field-locked'),
        padding: const EdgeInsets.only(top: Sp.sm),
        child: Row(children: [
          Icon(LucideIcons.lock300, size: 14, color: AppColors.textMid),
          const SizedBox(width: Sp.x6),
          Expanded(child: Text(tl('«حوّلها مهمّة» لمدير الصفحة وحده الآن'), style: AppType.micro(color: AppColors.textMid))),
        ]),
      );
    }
    if (!_known || _failed) return const SizedBox.shrink();
    final t = _task;
    if (t != null) {
      return Padding(
        padding: const EdgeInsets.only(top: Sp.sm),
        child: Container(
          key: const ValueKey('ticket-field-task'),
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
          decoration: BoxDecoration(
            color: AppColors.brandSoftBg,
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: AppColors.brandSoftBorder),
          ),
          child: Row(children: [
            Icon(LucideIcons.hardHat300, size: 16, color: AppColors.brand),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Wrap(spacing: Sp.sm, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(tl('مهمّة #{0}', [t.id]), style: AppType.label(color: AppColors.textHi).copyWith(fontWeight: FontWeight.w700)),
                FieldStatusPill(status: t.status, label: t.statusLabel),
                Text(iso(t.assignedStaffName ?? tl('بلا إسناد')), style: AppType.micro(color: AppColors.textMid)),
              ]),
            ),
            const SizedBox(width: Sp.x6),
            TextButton(
              key: const ValueKey('ticket-field-open'),
              onPressed: () => unawaited(_open(t.id)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(tl('فتح المهمّة'), style: AppType.label(color: AppColors.brand).copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(width: 2),
                Icon(tlChevronFwd, size: 15, color: AppColors.brand),
              ]),
            ),
          ]),
        ),
      );
    }
    // شركةٌ لا يقبل الخادم كتابة صيانتها الموجَّهة الآن (أو صفحةٌ ليست صفحة الموظّف الحاليّة): الزرّ بمكانه مقفلاً بسببه
    final lock = g.blocked;
    return Padding(
      padding: const EdgeInsets.only(top: Sp.sm),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: lock != null
            ? FieldOutlineButton(
                key: const ValueKey('ticket-field-convert-locked'),
                icon: LucideIcons.lock300,
                label: tl('حوّلها مهمّة'),
                onTap: () => fieldLockedTap(context, lock),
              )
            : FieldOutlineButton(
                key: const ValueKey('ticket-field-convert'),
                icon: LucideIcons.hardHat300,
                label: tl('حوّلها مهمّة'),
                onTap: () => unawaited(_convert()),
              ),
      ),
    );
  }
}

/// «حوّلها مهمّة»: النوع والشخص فقط — عنوانها وتفاصيلها والمشترك من التذكرة نفسها، ويغيّر الفنّي حالها فيصل المشترك تحديثها.
/// تُرجع true إن أُنشئت (أو وُجدت لها مهمّةٌ أصلاً).
class FieldConvertSheet extends StatefulWidget {
  const FieldConvertSheet({super.key, required this.ticketId, required this.category, this.companyKey});
  final int ticketId;
  final String category;

  /// شركة التذكرة (null = المفتوحة) — الأنواع والفريق والإنشاء لها صراحةً، واسمها برأس الورقة.
  final String? companyKey;

  @override
  State<FieldConvertSheet> createState() => _FieldConvertSheetState();
}

class _FieldConvertSheetState extends State<FieldConvertSheet> {
  List<FieldType>? _types;
  List<FieldStaff>? _staff;
  List<FieldTicketCategory> _cats = const [];

  /// اختيار المدير (null = الافتراض) — `(value: null)` = «بلا نوع» / «لاحقاً» صريحاً.
  ({int? value})? _typePick;
  ({int? value})? _staffPick;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadLists());
  }

  Future<void> _loadLists() async {
    final (types, staff) = await (FieldTeamApi.types(company: widget.companyKey), FieldTeamApi.staff(company: widget.companyKey)).wait;
    if (!mounted) return;
    setState(() {
      _types = (types.items ?? const <FieldType>[]).where((t) => t.isActive).toList();
      _cats = types.categories;
      _staff = (staff.items ?? const <FieldStaff>[]).where((s) => s.isActive).toList();
    });
  }

  /// النوع المربوط بنوع التذكرة (أوّل نوعٍ فعّال يحمله).
  FieldType? get _mapped {
    for (final t in _types ?? const <FieldType>[]) {
      if (t.ticketCategories.contains(widget.category)) return t;
    }
    return null;
  }

  int? get _typeId => _typePick != null ? _typePick!.value : _mapped?.id;

  FieldType? get _chosen {
    for (final t in _types ?? const <FieldType>[]) {
      if (t.id == _typeId) return t;
    }
    return null;
  }

  /// شخص النوع التلقائيّ إن كان فعّالاً، وإلّا لاحقاً.
  int? get _autoStaff {
    final c = _chosen;
    if (c == null || !c.isAuto) return null;
    for (final s in _staff ?? const <FieldStaff>[]) {
      if (s.id == c.defaultStaffId) return s.id;
    }
    return null;
  }

  int? get _staffId => _staffPick != null ? _staffPick!.value : _autoStaff;

  bool get _ready => !_busy && _types != null && _staff != null;

  Future<void> _submit() async {
    if (!_ready) return;
    setState(() => _busy = true);
    final staffId = _staffId;
    final r = await FieldTeamApi.createFromTicket(
        ticketId: widget.ticketId, typeId: _typeId, staffId: staffId, company: widget.companyKey);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.error != null) {
      showSheetSnack(context, r.error!, isError: true);
      if (r.linked) Navigator.of(context).pop(true);
      return;
    }
    final id = r.task?.id;
    final n = id == null ? '' : ' #$id';
    showSheetSnack(context, staffId != null ? tl('أُنشئت المهمّة{0} وأُسندت — وصل الفنّي إشعارها', [n]) : tl('أُنشئت المهمّة{0} — بانتظار إسنادك', [n]));
    Navigator.of(context).pop(true);
  }

  Future<void> _pickType() async {
    final r = await showFieldPickSheet<int>(
      context,
      title: tl('النوع'),
      subtitle: tl('أنواع المهامّ ومن تُسند له تلقائيّاً'),
      icon: LucideIcons.clipboardList300,
      selected: _typeId,
      options: [
        FieldPickOption<int>(value: null, label: tl('بلا نوع'), icon: LucideIcons.minus300),
        for (final t in _types ?? const <FieldType>[]) FieldPickOption<int>(value: t.id, label: t.name, icon: LucideIcons.clipboardList300),
      ],
    );
    // نوعٌ آخر ⇒ شخصه التلقائيّ يعود افتراضاً (ما لم يختر المدير شخصاً بنفسه)
    if (r != null && mounted) setState(() => _typePick = r);
  }

  Future<void> _pickStaff() async {
    final r = await showFieldPickSheet<int>(
      context,
      title: tl('إسناد إلى'),
      subtitle: tl('يصل الفنّي إشعارها فوراً — أو اتركها بانتظار إسنادك'),
      icon: LucideIcons.userCheck300,
      selected: _staffId,
      options: [
        FieldPickOption<int>(value: null, label: tl('لاحقاً (بانتظار الإسناد)'), icon: LucideIcons.hourglass300),
        for (final s in _staff ?? const <FieldStaff>[])
          FieldPickOption<int>(value: s.id, label: s.fullName, sub: s.roleLabel, icon: LucideIcons.hardHat300),
      ],
    );
    if (r != null && mounted) setState(() => _staffPick = r);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    String catLabel = '';
    for (final c in _cats) {
      if (c.key == widget.category) catLabel = c.label;
    }
    final mapped = _mapped;
    final typeNote = mapped != null
        ? tl('مربوطٌ بنوع التذكرة{0}', [catLabel.isNotEmpty ? ' «$catLabel»' : ''])
        : catLabel.isNotEmpty
            ? tl('«{0}» غير مربوطٍ بنوع — اربطه من «الأنواع» فتصير تذاكره مهامّاً تلقائيّاً', [catLabel])
            : null;
    String? staffName;
    for (final s in _staff ?? const <FieldStaff>[]) {
      if (s.id == _staffId) staffName = s.fullName;
    }
    final loading = _types == null || _staff == null;
    final coName = widget.companyKey == null ? null : MergedMode.rowCompanyName(widget.companyKey);
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.hardHat300,
        title: tl('حوّلها مهمّة'),
        // «كل الشركات»: المهمّة عند فريق شركة التذكرة — اسمها هو السطر كلّه (اسمٌ طويل يلتفّ ولا يُقصّ خلف شرحٍ عامّ)
        subtitle: coName == null
            ? tl('عنوانها وتفاصيلها والمشترك من التذكرة نفسها، ويغيّر الفنّي حالها فيصل المشترك تحديثها')
            : tl('عند فريق «{0}» — عنوانها والمشترك من التذكرة نفسها', [coName]),
        subtitleMaxLines: 3,
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        key: const ValueKey('ticket-convert-submit'),
        label: tl('إنشاء المهمّة'),
        icon: LucideIcons.plus300,
        busy: _busy,
        enabled: _ready,
        onPressed: _ready ? _submit : null,
      ),
      body: loading
          ? const Padding(padding: EdgeInsets.symmetric(vertical: Sp.huge), child: Center(child: CircularProgressIndicator()))
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SheetSection(
                label: tl('النوع'),
                footnote: typeNote,
                child: FieldPickerBox(
                  key: const ValueKey('ticket-convert-type'),
                  icon: LucideIcons.tag300,
                  text: _chosen?.name,
                  placeholder: tl('بلا نوع'),
                  onTap: _busy ? null : _pickType,
                ),
              ),
              const SizedBox(height: Sp.md),
              SheetSection(
                label: tl('إسناد إلى'),
                footnote: _staffPick == null && _autoStaff != null ? tl('إسناد النوع التلقائيّ') : null,
                child: FieldPickerBox(
                  key: const ValueKey('ticket-convert-staff'),
                  icon: LucideIcons.userCheck300,
                  text: staffName,
                  placeholder: tl('لاحقاً (بانتظار الإسناد)'),
                  onTap: _busy ? null : _pickStaff,
                ),
              ),
            ]),
    );
  }
}

/// إشعار `field_task` (كلّ حدثٍ من الفنّي منذ ١١ ديسمبر: في الطريق، بدأ العمل، أنجز، تعذّر، علّق، ملاحظة) ⇒ المهمّة نفسها.
Future<bool> openFieldTaskPush(NavigatorState nav, Map<String, String> data) async {
  if (data['type'] != 'field_task') return false;
  final id = int.tryParse(data['task_id'] ?? '');
  if (id == null || id <= 0) return false;
  await nav.push(MaterialPageRoute(builder: (_) => FieldTaskScreen(taskId: id)));
  return true;
}
