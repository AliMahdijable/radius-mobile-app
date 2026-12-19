import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../api/op_notes_api.dart';
import '../core/widgets/app_sheet.dart';
import '../core/widgets/design_sheet.dart';
import '../theme/colors.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «ملاحظة العمليّة» (١٩ ديسمبر ٢٠٢٦ — المالك: «تمام ابدي»): الخانة بنوافذ العمليّة، والسطر تحت حركة التقرير، ونافذة الملاحظة (عرضٌ
/// وتعديلٌ وسجلّ) — [OpNotesApi]. بمكوّن «سبب إضافة الدين» نفسه ([SheetNoteField])؛ هادئ: سطرٌ صغير تحت الحركة.

/// الخانة بنافذة التفعيل/التمديد/تنفيذ الطلب.
class OpNoteField extends StatelessWidget {
  const OpNoteField({super.key, required this.controller, this.enabled = true});

  final TextEditingController controller;
  final bool enabled;

  @override
  Widget build(BuildContext context) => KeyedSubtree(
        key: const ValueKey('op-note-field'),
        child: SheetNoteField(
          controller: controller,
          hint: tl('ملاحظة على هذه العمليّة (اختياري)'),
          maxLength: OpNotesApi.max,
          maxLines: 3,
          enabled: enabled,
          icon: LucideIcons.stickyNote300,
        ),
      );
}

/// تحت تفاصيل الحركة بالتقرير: الملاحظة (وملاحظة المشترك من طلبه) بسطرٍ صغير، أو «ملاحظة» لمن يضيفها — النقرة تفتح نافذتها.
class OpNoteRowLine extends StatelessWidget {
  const OpNoteRowLine({super.key, required this.note, required this.onTap});

  final OpNote note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final has = note.has;
    if (!has && !note.canEdit) return const SizedBox.shrink();
    final color = has ? AppColors.textMid : AppColors.textHint;
    final parts = <String>[
      if ((note.note ?? '').trim().isNotEmpty) note.note!.trim(),
      if ((note.sub ?? '').trim().isNotEmpty) '${tl('ملاحظة المشترك')}: ${note.sub!.trim()}',
    ];
    return Semantics(
      button: true,
      label: has ? tl('ملاحظة العمليّة') : tl('أضف ملاحظة لهذه العمليّة'),
      child: InkWell(
        key: ValueKey(has ? 'op-note-line' : 'op-note-add'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(R.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(LucideIcons.stickyNote300, size: 12, color: color),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  has ? parts.join(' · ') : tl('ملاحظة'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.micro(color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// يفتح نافذة ملاحظة الحركة ⇒ الملاحظة الجديدة بعد حفظها، أو null (أُغلقت بلا حفظ).
Future<OpNote?> showOpNoteSheet(
  BuildContext context, {
  required String id,
  String? companyKey,
  required String title,
  required String subtitle,
  OpNote? note,
}) {
  return showAppSheet<OpNote>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (_) => OpNoteSheet(id: id, companyKey: companyKey, title: title, subtitle: subtitle, note: note),
  );
}

class OpNoteSheet extends StatefulWidget {
  const OpNoteSheet({
    super.key,
    required this.id,
    this.companyKey,
    required this.title,
    required this.subtitle,
    this.note,
  });

  final String id;
  final String? companyKey;
  final String title;
  final String subtitle;
  final OpNote? note;

  @override
  State<OpNoteSheet> createState() => _OpNoteSheetState();
}

class _OpNoteSheetState extends State<OpNoteSheet> {
  late final TextEditingController _ctrl = TextEditingController(text: widget.note?.note ?? '');
  bool _busy = false;
  String? _err;
  bool _histOpen = false;
  bool _histLoading = false;
  OpNoteHistory? _hist;
  bool _histFailed = false;

  bool get _can => widget.note?.canEdit == true;
  bool get _changed => _ctrl.text.trim() != (widget.note?.note ?? '').trim();

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onText);
  }

  void _onText() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onText);
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _save(String text) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final r = await OpNotesApi.save(widget.id, text, key: widget.companyKey);
    if (!mounted) return;
    if (r.note != null) {
      Navigator.of(context).pop(r.note);
      return;
    }
    setState(() {
      _busy = false;
      _err = r.message;
    });
  }

  Future<void> _toggleHist() async {
    setState(() => _histOpen = !_histOpen);
    if (!_histOpen || _hist != null || _histLoading) return;
    setState(() {
      _histLoading = true;
      _histFailed = false;
    });
    final h = await OpNotesApi.history(widget.id, key: widget.companyKey);
    if (!mounted) return;
    setState(() {
      _histLoading = false;
      _hist = h;
      _histFailed = h == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.note;
    final at = OpNotesApi.atText(n?.at);
    final hasNote = (n?.note ?? '').trim().isNotEmpty;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.stickyNote300,
        title: tl('ملاحظة العمليّة'),
        subtitle: [widget.title, widget.subtitle].where((x) => x.trim().isNotEmpty).join(' · '),
        onClose: () => Navigator.of(context).maybePop(),
      ),
      body: Column(
        key: const ValueKey('op-note-sheet'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if ((n?.sub ?? '').trim().isNotEmpty) ...[
            SheetBox(
              key: const ValueKey('op-note-sub'),
              icon: LucideIcons.messageSquareText300,
              alignTop: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(tl('ملاحظة المشترك (من طلبه)'), style: AppType.micro(color: AppColors.textLow)),
                  const SizedBox(height: 4),
                  Text(n!.sub!, style: AppType.body()),
                ],
              ),
            ),
            const SizedBox(height: Sp.md),
          ],
          if (_can)
            KeyedSubtree(
              key: const ValueKey('op-note-text'),
              child: SheetNoteField(
                controller: _ctrl,
                hint: tl('اكتب ملاحظةً على هذه العمليّة'),
                maxLength: OpNotesApi.max,
                minLines: 2,
                maxLines: 5,
                enabled: !_busy,
                icon: LucideIcons.stickyNote300,
              ),
            )
          else ...[
            SheetBox(
              alignTop: true,
              child: Text(hasNote ? n!.note! : tl('لا ملاحظة'), style: AppType.body(color: hasNote ? null : AppColors.textLow)),
            ),
            const SizedBox(height: Sp.sm),
            Row(
              children: [
                Icon(LucideIcons.lock300, size: 14, color: AppColors.textLow),
                const SizedBox(width: 6),
                Expanded(child: Text(tl('تعديل ملاحظة عمليّةٍ لغيرك للمدير وحده'), style: AppType.micro(color: AppColors.textLow))),
              ],
            ),
          ],
          if (hasNote && (n?.by ?? '').isNotEmpty) ...[
            const SizedBox(height: Sp.sm),
            Text(
              '${n!.edited ? tl('آخر تعديل') : tl('كتبها')}: ${n.by}${at != null ? ' · $at' : ''}',
              key: const ValueKey('op-note-by'),
              style: AppType.micro(color: AppColors.textLow),
            ),
          ],
          if (_err != null) ...[
            const SizedBox(height: Sp.sm),
            Text(_err!, style: AppType.micro(color: AppColors.error)),
          ],
          if (n?.edited == true) ...[
            const SizedBox(height: Sp.md),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('op-note-history-toggle'),
                onPressed: _toggleHist,
                icon: const Icon(LucideIcons.history300, size: 14),
                label: Text(tl('سجلّ التعديلات')),
              ),
            ),
            if (_histOpen)
              _histLoading
                  ? Padding(padding: const EdgeInsets.all(Sp.sm), child: Text(tl('جارٍ التحميل…'), style: AppType.micro()))
                  : _histFailed || _hist == null
                      ? Padding(padding: const EdgeInsets.all(Sp.sm), child: Text(tl('تعذّرت قراءة السجلّ الآن'), style: AppType.micro()))
                      : Column(
                          key: const ValueKey('op-note-history'),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _HistRow(text: _hist!.original, by: _hist!.originalBy, at: null, first: true),
                            for (final e in _hist!.edits) _HistRow(text: e.note, by: e.by, at: e.at),
                          ],
                        ),
          ],
          if (_can && hasNote) ...[
            const SizedBox(height: Sp.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const ValueKey('op-note-clear'),
                onPressed: _busy ? null : () => _save(''),
                child: Text(tl('حذف الملاحظة'), style: AppType.label(color: AppColors.error)),
              ),
            ),
          ],
        ],
      ),
      footer: _can
          ? SheetFooterBar(
              label: tl('حفظ الملاحظة'),
              icon: LucideIcons.check300,
              busy: _busy,
              enabled: _changed && !_busy,
              onPressed: () => _save(_ctrl.text),
            )
          : null,
    );
  }
}

class _HistRow extends StatelessWidget {
  const _HistRow({required this.text, required this.by, required this.at, this.first = false});

  final String? text;
  final String? by;
  final String? at;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final when = OpNotesApi.atText(at);
    final has = (text ?? '').trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.xs),
      child: SheetBox(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(has ? text! : (first ? tl('بلا ملاحظة مع العمليّة') : tl('حُذفت')),
                style: AppType.body(color: has ? null : AppColors.textLow)),
            const SizedBox(height: 2),
            Text(
              [first ? tl('مع العمليّة') : tl('تعديل'), if ((by ?? '').isNotEmpty) by!, if (when != null) when].join(' · '),
              style: AppType.micro(color: AppColors.textLow),
            ),
          ],
        ),
      ),
    );
  }
}
