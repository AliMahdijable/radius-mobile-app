import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/message_exclusions_api.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../models/subscriber.dart';
import '../../../services/merged_mode.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «المستثنون من الرسائل» في صفحة المشترك (المالك ١٤ نوفمبر: «ذولا ما تروح لهم رسائل… التفعيل، التنبيهات، التذكير، التبليغات»).
/// الكرت للمشترك الموقوفة رسائله وحده («لا تصله: …» بمن أوقفها ومتى، و«تعديل»)؛ «إيقاف الرسائل» في «المزيد» — كالملاحظة
/// وأرقام التواصل. الحال في [MessageExclusionsState] (تتشاركه القائمة). «كل الشركات» (١٥ نوفمبر — المالك: «نعم هم سويها»): صفّ
/// كلّ شركةٍ بقائمتها هي ([MessageExclusionsState.snapshotFor] بمفتاح شركته)، والحفظ بالمسار ذي الرقم بغلاف شركة الصفّ.

/// المشترك كما يُحفظ معه الاستثناء.
MxSubject mxSubjectOf(Subscriber sub) => MxSubject(
      username: sub.username,
      idx: sub.idx,
      name: sub.fullName.trim().isEmpty ? null : sub.fullName.trim(),
      phone: sub.phone,
    );

String _when(DateTime d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

class MessageExclusionCard extends StatelessWidget {
  const MessageExclusionCard({super.key, required this.sub, required this.onEdit, this.pageLocked = false});
  final Subscriber sub;
  final VoidCallback onEdit;

  /// الصفحة موقوفة التنفيذ الآن («كل الشركات» وما شابه) ⇒ «تعديل» مقفل. ومن لا يُدير (موظّفٌ بلا صلاحيّتها — يقوله الخادم)
  /// يراه بمكانه مقفلاً كذلك.
  final bool pageLocked;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep
    return ListenableBuilder(
      listenable: MessageExclusionsState.changes,
      builder: (context, _) {
        // قائمة شركة الصفّ: بمفتاحه في «كل الشركات»، وبلا مفتاح ⇒ الصفحة المفتوحة
        final snap = MessageExclusionsState.snapshotFor(sub.companyKey);
        final e = snap?.of(sub.username);
        if (snap == null || !snap.enabled || e == null) return const SizedBox.shrink();
        final canEdit = snap.canManage && !pageLocked;
        final meta = [
          if (e.by != null) e.by!,
          if (e.at != null) _when(e.at!),
        ].join(' · ');
        return Padding(
          padding: const EdgeInsets.only(top: Sp.sm),
          child: Container(
            key: const ValueKey('mx-card'),
            decoration: Look.decor(BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(R.lg),
              border: Border.all(color: AppColors.border),
            )),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Icon(LucideIcons.bellOff300, size: 16, color: AppColors.warningOnSoft),
                      ),
                      const SizedBox(width: Sp.sm),
                      Expanded(
                        child: Text.rich(
                          TextSpan(children: [
                            TextSpan(text: tl('لا تصله: '), style: AppType.body(color: AppColors.textHi)),
                            TextSpan(
                              text: e.label,
                              style: AppType.body(color: AppColors.warningOnSoft).copyWith(fontWeight: FontWeight.w700),
                            ),
                          ]),
                        ),
                      ),
                    ],
                  ),
                ),
                if (e.note != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(38, 0, 14, 4),
                    child: Text(e.note!, style: AppType.muted()),
                  ),
                const SizedBox(height: 4),
                Divider(height: 1, color: AppColors.border),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 2, 6, 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.micro(color: AppColors.textMid),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: canEdit ? onEdit : null,
                        icon: Icon(canEdit ? LucideIcons.pencil300 : LucideIcons.lock300, size: 15),
                        label: Text(tl('تعديل')),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// ورقة «إيقاف الرسائل» لمشتركٍ واحد — ما يُحفظ يرسم القائمة والكرت فوراً ([MessageExclusionsState]). ⇒ true إن تغيّر شيء.
/// [companyKey]: شركة الصفّ في «كل الشركات» (تُلتقط لحظة الفتح — لا يغيّرها شريطٌ يتبدّل تحت الورقة)؛ null ⇒ الصفحة المفتوحة.
Future<bool?> showMessageExclusionSheet(BuildContext context, {required MxSubject subject, String? title, String? companyKey}) {
  final snap = MessageExclusionsState.snapshotFor(companyKey);
  if (snap == null || !snap.enabled) return Future<bool?>.value(null);
  final name = title ?? ((subject.name ?? '').trim().isNotEmpty ? subject.name!.trim() : subject.username);
  return showAppSheet<bool>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ExclusionSheet(
      subjects: [subject],
      current: snap.of(subject.username),
      groups: snap.groups,
      companyKey: companyKey,
      // «كل الشركات»: اسم الشركة مع المشترك — ما يُوقف يُوقف في شركةٍ يراها الوكيل قبل الحفظ (خارج الوضع: الاسم وحده)
      subtitle: MergedOps.withCompany(name, companyKey),
    ),
  );
}

/// ورقة الجماعيّ (شريط تحديد المشتركين): إيقاف الرسائل عن المحدَّدين، أو السماح بها لمن أُوقفت عنه منهم. ⇒ true إن نُفّذ.
Future<bool?> showBulkMessageExclusionSheet(BuildContext context, {required List<MxSubject> subjects}) {
  final snap = MessageExclusionsState.snapshot.value;
  if (snap == null || !snap.enabled || subjects.isEmpty) return Future<bool?>.value(null);
  final already = subjects.where((s) => snap.of(s.username) != null).length;
  return showAppSheet<bool>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ExclusionSheet(
      subjects: subjects,
      current: null,
      groups: snap.groups,
      alreadyExcluded: already,
      subtitle: already > 0 ? tl('{0} مشترك — {1} منهم موقوفةٌ عنه من قبل', [subjects.length, already]) : tl('{0} مشترك محدَّد', [subjects.length]),
    ),
  );
}

class _ExclusionSheet extends StatefulWidget {
  const _ExclusionSheet({
    required this.subjects,
    required this.current,
    required this.groups,
    required this.subtitle,
    this.alreadyExcluded = 0,
    this.companyKey,
  });

  /// شركة الصفّ في «كل الشركات» (المشترك الواحد وحده — الجماعيّ للصفحة المفتوحة)؛ null ⇒ الصفحة المفتوحة.
  final String? companyKey;

  /// واحدٌ (صفحة المشترك أو القائمة) أو عدّة (الجماعيّ).
  final List<MxSubject> subjects;
  final MxEntry? current;
  final List<MxGroup> groups;
  final String subtitle;
  final int alreadyExcluded;

  @override
  State<_ExclusionSheet> createState() => _ExclusionSheetState();
}

class _ExclusionSheetState extends State<_ExclusionSheet> {
  late bool _all = widget.current == null || widget.current!.all;
  late final Set<String> _picked = {
    if (widget.current != null && !widget.current!.all) ...widget.current!.groups,
  };
  late final TextEditingController _note = TextEditingController(text: widget.current?.note ?? '');
  bool _busy = false;

  bool get _bulk => widget.subjects.length > 1;
  List<MxGroup> get _parts => [for (final g in widget.groups) if (!g.isAll) g];
  MxGroup? get _allDef {
    for (final g in widget.groups) {
      if (g.isAll) return g;
    }
    return null;
  }

  List<String> get _chosen => _all ? const [MxGroup.allKey] : [for (final g in _parts) if (_picked.contains(g.key)) g.key];
  bool get _valid => _all || _picked.isNotEmpty;

  bool get _changed {
    final cur = widget.current;
    if (cur == null) return true;
    final now = _chosen;
    return now.length != cur.groups.length || !now.every(cur.groups.contains) || _note.text.trim() != (cur.note ?? '');
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_valid) return;
    setState(() => _busy = true);
    if (_bulk) {
      final r = await MessageExclusionsState.bulk(add: true, items: widget.subjects, groups: _chosen, note: _note.text);
      if (!mounted) return;
      setState(() => _busy = false);
      if (!r.ok) {
        showSheetSnack(context, r.message ?? tl('تعذّر الحفظ'), isError: true);
        return;
      }
      showSheetSnack(context, tl('أُوقفت الرسائل عن {0} مشترك', [r.done]));
      Navigator.of(context).pop(true);
      return;
    }
    final r = await _saveOne(widget.subjects.single);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      showSheetSnack(context, r.message ?? tl('تعذّر الحفظ'), isError: true);
      return;
    }
    showSheetSnack(context, r.entry == null ? tl('عادت تصله الرسائل') : tl('أُوقفت عنه: {0}', [r.entry!.label]));
    Navigator.of(context).pop(true);
  }

  /// حفظ المشترك الواحد: الصفحة المفتوحة كما كانت (المسار بلا رقم)؛ وصفّ شركةٍ في «كل الشركات» بالمسار ذي الرقم بغلاف شركته
  /// (مرجع نافذته أوّلاً — الخادم يرفض قبل معالجه إن لم يكن الرقم ما فُتح في تلك الشركة).
  Future<({bool ok, MxEntry? entry, String? message})> _saveOne(MxSubject s) async {
    final key = widget.companyKey;
    if (key == null) return MessageExclusionsState.save(s, groups: _chosen, note: _note.text);
    final idx = MessageExclusionsApi.routedIdx(s.idx);
    if (idx == null) return (ok: false, entry: null, message: MessageExclusionsApi.noRoutedIdx);
    final r = await MergedOps.writeAt(widget.companyKey, idx, () => MessageExclusionsApi.saveAt(idx, s, groups: _chosen, note: _note.text));
    if (r.ok) MessageExclusionsState.applySavedFor(key, s.username, r.entry);
    return r;
  }

  /// السماح للمشترك الواحد — كـ[_saveOne]: المفتوحة بلا رقم، وصفّ الشركة بالمسار ذي الرقم بغلاف شركته.
  Future<({bool ok, String? message})> _allowOne(MxSubject s) async {
    final key = widget.companyKey;
    if (key == null) return MessageExclusionsState.remove(s.username);
    final idx = MessageExclusionsApi.routedIdx(s.idx);
    if (idx == null) return (ok: false, message: MessageExclusionsApi.noRoutedIdx);
    final r = await MergedOps.writeAt(widget.companyKey, idx, () => MessageExclusionsApi.removeAt(idx, s.username));
    if (r.ok) MessageExclusionsState.applySavedFor(key, s.username, null);
    return r;
  }

  /// «السماح بالرسائل»: إزالة الاستثناء (واحدٌ أو المحدَّدون).
  Future<void> _allow() async {
    if (_busy) return;
    setState(() => _busy = true);
    if (_bulk) {
      final r = await MessageExclusionsState.bulk(add: false, items: widget.subjects);
      if (!mounted) return;
      setState(() => _busy = false);
      if (!r.ok) {
        showSheetSnack(context, r.message ?? tl('تعذّر الحفظ'), isError: true);
        return;
      }
      showSheetSnack(context, tl('عادت الرسائل لـ{0} مشترك', [r.done]));
      Navigator.of(context).pop(true);
      return;
    }
    final r = await _allowOne(widget.subjects.single);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      showSheetSnack(context, r.message ?? tl('تعذّر الحفظ'), isError: true);
      return;
    }
    showSheetSnack(context, tl('عادت تصله الرسائل'));
    Navigator.of(context).pop(true);
  }

  Widget _tile({
    required Key key,
    required String title,
    required String hint,
    required bool on,
    required VoidCallback onTap,
    required Widget control,
  }) =>
      Material(
        color: on ? AppColors.brandSoftBg : AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(R.md),
          onTap: _busy ? null : onTap,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(R.md),
              border: Border.all(color: on ? AppColors.brand.withValues(alpha: 0.45) : AppColors.border),
            ),
            padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 6, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(title, style: AppType.label(color: AppColors.textHi)),
                      if (hint.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(hint, style: AppType.micro(color: AppColors.textMid)),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: Sp.sm),
                IgnorePointer(child: control),
              ],
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep
    final existing = widget.current != null;
    final allDef = _allDef;
    final canAllow = existing || widget.alreadyExcluded > 0;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.bellOff300,
        title: existing ? tl('الرسائل الموقوفة') : tl('إيقاف الرسائل'),
        subtitle: widget.subtitle,
        tint: AppColors.warningOnSoft,
        tintBg: AppColors.warningSoftBg,
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tl('ما تُوقفه هنا لا يُرسَل له من النظام — على خادمنا لا المزوّد، ولا يُبلَّغ المشترك.'), style: AppType.muted()),
          const SizedBox(height: Sp.md),
          _tile(
            key: const ValueKey('mx-all'),
            title: allDef?.label ?? tl('كلّ الرسائل'),
            hint: allDef?.hint ?? tl('لا تصله أيّ رسالة من النظام — ولا اليدويّة'),
            on: _all,
            onTap: () => setState(() => _all = !_all),
            control: Switch(value: _all, onChanged: (_) {}),
          ),
          if (!_all) ...[
            const SizedBox(height: Sp.md),
            Text(tl('أو أنواعٌ بعينها:'), style: AppType.micro(color: AppColors.textMid)),
            const SizedBox(height: 6),
            for (final g in _parts) ...[
              _tile(
                key: ValueKey('mx-group-${g.key}'),
                title: g.label,
                hint: g.hint,
                on: _picked.contains(g.key),
                onTap: () => setState(() => _picked.contains(g.key) ? _picked.remove(g.key) : _picked.add(g.key)),
                // مربّع الاختيار بمقاس مربّعات التطبيق الأخرى (كـ«اطبع وصلاً») — الصفّ كلّه هو الزرّ
                control: Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: Checkbox(
                      value: _picked.contains(g.key),
                      onChanged: (_) {},
                      activeColor: AppColors.brand,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
            ],
            if (!_valid) Text(tl('اختر نوعاً واحداً على الأقلّ، أو فعّل «كلّ الرسائل».'), style: AppType.micro(color: AppColors.error)),
          ],
          const SizedBox(height: Sp.md),
          TextField(
            key: const ValueKey('mx-note'),
            controller: _note,
            maxLength: 200,
            maxLines: 1,
            onChanged: (_) => setState(() {}),
            style: AppType.input(color: AppColors.textHi),
            decoration: InputDecoration(
              hintText: tl('ملاحظة (اختياريّ) — مثلاً: طلب عدم الإزعاج'),
              hintStyle: AppType.input(color: AppColors.textPlaceholder),
              counterText: '',
              filled: true,
              fillColor: AppColors.surfaceInput,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: AppColors.border)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: AppColors.border)),
              focusedBorder:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(R.md), borderSide: BorderSide(color: AppColors.brand, width: 1.5)),
            ),
          ),
          if (canAllow) ...[
            const SizedBox(height: Sp.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('mx-allow'),
                onPressed: _busy ? null : _allow,
                style: TextButton.styleFrom(foregroundColor: AppColors.success),
                icon: const Icon(LucideIcons.bellRing300, size: 16),
                label: Text(_bulk ? tl('السماح بالرسائل لمن أُوقفت عنه منهم') : tl('السماح بالرسائل — تعود تصله')),
              ),
            ),
          ],
        ],
      ),
      footer: SheetFooterBar(
        label: existing ? tl('حفظ') : (_bulk ? tl('إيقاف الرسائل عنهم') : tl('إيقاف الرسائل')),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: _valid && _changed,
        onPressed: _save,
      ),
    );
  }
}
