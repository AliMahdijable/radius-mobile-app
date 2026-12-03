import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/util/bidi.dart';
import '../../../core/util/geo_coords.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../models/fiber_network.dart';
import '../../subscribers/sheets/location_picker_screen.dart';
import '../../../services/fiber/fiber_band.dart';
import '../../../services/fiber/fiber_onu.dart';
import '../../../services/fiber/fiber_store.dart';
import '../../../services/fiber/fiber_text.dart';
import '../../../services/fiber/fiber_tree.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'fiber_widgets.dart';

Future<T?> _sheet<T>(BuildContext context, WidgetBuilder b) => showAppSheet<T>(
      barrierColor: AppColors.scrim,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(R.card))),
      builder: b,
    );

InputDecoration _field(String label, {String? hint}) => InputDecoration(
      labelText: label,
      hintText: hint,
      filled: true,
      fillColor: AppColors.surfaceInput,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(R.sm), borderSide: BorderSide.none),
    );

// ══════════════════════════════ صندوق / موزّع ══════════════════════════════

/// إنشاء صندوقٍ أو موزّع على منفذ، أو تعديله. يُرجع الصندوق المحفوظ (أو `null` لإلغاء/حذف).
Future<FiberBox?> showFiberBoxSheet(
  BuildContext context, {
  required int oltId,
  required String pon,
  FiberBox? initial,
  int? parentId,
  FiberNodeKind kind = FiberNodeKind.box,
  FiberPonTree? tree,
}) =>
    _sheet(context, (_) => _BoxSheet(oltId: oltId, pon: pon, initial: initial, parentId: parentId, kind: kind, tree: tree));

class _BoxSheet extends StatefulWidget {
  const _BoxSheet({required this.oltId, required this.pon, this.initial, this.parentId, required this.kind, this.tree});
  final int oltId;
  final String pon;
  final FiberBox? initial;
  final int? parentId;
  final FiberNodeKind kind;

  /// شجرة المنفذ الحيّة (أجهزته الآن) — للسعة. بلاها: من التخطيط وحده (فروعه + ما أُسند له).
  final FiberPonTree? tree;

  @override
  State<_BoxSheet> createState() => _BoxSheetState();
}

class _BoxSheetState extends State<_BoxSheet> {
  late final _name = TextEditingController(text: widget.initial?.name ?? '');
  late final _location = TextEditingController(text: widget.initial?.location ?? '');
  late final _note = TextEditingController(text: widget.initial?.note ?? '');
  late FiberNodeKind _kind = widget.initial?.kind ?? widget.kind;
  late int _ratio = widget.initial?.ratio ?? (widget.kind == FiberNodeKind.splitter ? 4 : 8);
  late int? _parent = widget.initial?.parentId ?? widget.parentId;
  late double? _lat = widget.initial?.lat;
  late double? _lng = widget.initial?.lng;
  // إدخال الإحداثيّات يدويّاً: لصق رابط Google Maps أو «lat,lng» (كتعديل موقع المشترك).
  late final _coords = TextEditingController(
      text: (widget.initial?.lat != null && widget.initial?.lng != null)
          ? '${widget.initial!.lat!.toStringAsFixed(6)},${widget.initial!.lng!.toStringAsFixed(6)}'
          : '');
  String? _coordsError;
  bool _busy = false;
  bool _locating = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _location.dispose();
    _coords.dispose();
    _note.dispose();
    super.dispose();
  }

  List<FiberBox> get _parents => [
        for (final b in FiberStore.layout.value.boxesOf(widget.oltId, pon: widget.pon))
          if (b.kind == FiberNodeKind.splitter && b.id != widget.initial?.id) b,
      ];

  /// المستعمل من مخارج [id]: الحيّ من الشجرة، وإلّا من التخطيط (فروعه + الأجهزة المسندة له).
  int _used(int id) {
    final t = widget.tree;
    if (t != null && t.nodes.containsKey(id)) return t.usedPorts(id);
    final l = FiberStore.layout.value;
    final kids = l.boxesOf(widget.oltId, pon: widget.pon).where((b) => b.parentId == id).length;
    final onus = l.onus.values.where((r) => r.oltId == widget.oltId && r.boxId == id).length;
    return kids + onus;
  }

  /// يتّسع الموزّع [p] لهذا الصندوق؟ (إن كان تحته أصلاً فلا يأخذ منفذاً جديداً.)
  bool _parentFits(FiberBox p) => widget.initial?.parentId == p.id || _used(p.id) < p.ratio;

  Future<void> _locate() async {
    setState(() => _locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) throw 'خدمة الموقع مطفأة';
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) throw 'لا إذن للموقع';
      final pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high));
      if (!mounted) return;
      _setCoords(double.parse(pos.latitude.toStringAsFixed(6)),
          double.parse(pos.longitude.toStringAsFixed(6)));
    } catch (e) {
      if (mounted) showSheetSnack(context, 'تعذّر جلب الموقع: $e', isError: true);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// يثبّت الإحداثيّات ويعكسها في حقل النصّ (من «موقعي الآن» أو من الخريطة).
  void _setCoords(double lat, double lng) {
    setState(() {
      _lat = lat;
      _lng = lng;
      _coordsError = null;
      _coords.text = '${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}';
    });
  }

  void _clearCoords() {
    setState(() {
      _lat = _lng = null;
      _coordsError = null;
      _coords.clear();
    });
  }

  /// لصقٌ أو كتابةٌ حيّة: يستخرج lat/lng من رابط Google Maps أو «lat,lng».
  void _onCoords(String v) {
    final (lat, lng, err) = parseLatLng(v);
    setState(() {
      _lat = lat;
      _lng = lng;
      _coordsError = err;
    });
  }

  Future<void> _pasteCoords() async {
    final data = await Clipboard.getData('text/plain');
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) return;
    _coords.text = text;
    _onCoords(text);
  }

  /// يفتح خريطة الاختيار (نفس شاشة موقع المشترك): دبّوسٌ في المركز + «موقعي الحالي».
  Future<void> _pickOnMap() async {
    final initial = (_lat != null && _lng != null) ? LatLng(_lat!, _lng!) : null;
    final picked = await showLocationPickerScreen(context, initial: initial);
    if (picked == null || !mounted) return;
    _setCoords(double.parse(picked.latitude.toStringAsFixed(6)),
        double.parse(picked.longitude.toStringAsFixed(6)));
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'اكتب اسماً للصندوق');
      return;
    }
    // إحداثيّاتٌ مكتوبة لم تُقرأ: لا نحفظ موقعاً فارغاً صامتاً — نقول السبب.
    if (_coords.text.trim().isNotEmpty && (_lat == null || _lng == null)) {
      setState(() => _error = _coordsError ?? 'إحداثيّات غير صالحة');
      return;
    }
    final used = widget.initial == null ? 0 : _used(widget.initial!.id);
    // صندوقٌ فاض قبل هذا الحدّ يبقى يُعدَّل باسمه ونسبته كما هي — الممنوع تصغيرها تحت المستعمل.
    if (_ratio < used && _ratio != widget.initial?.ratio) {
      setState(() => _error = 'مستعمل منه $used — النسبة لا تقلّ عن ${iso('1:$used')}');
      return;
    }
    final parent = _parents.where((p) => p.id == _parent).firstOrNull;
    if (parent != null && !_parentFits(parent)) {
      setState(() => _error = '${parent.name} ممتلئ (${iso('${_used(parent.id)}/${parent.ratio}')}) — كبّر نسبته أو اختر غيره');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final b = FiberBox(
      id: widget.initial?.id ?? 0,
      oltId: widget.oltId,
      pon: widget.pon,
      name: name,
      kind: _kind,
      ratio: _ratio,
      parentId: _parent,
      location: _location.text.trim().isEmpty ? null : _location.text.trim(),
      lat: _lat,
      lng: _lng,
      note: _note.text.trim().isEmpty ? null : _note.text.trim(),
    );
    final r = await FiberStore.saveBox(b);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      setState(() => _error = r.message ?? 'تعذّر الحفظ');
      return;
    }
    Navigator.of(context).pop(r.box);
  }

  Future<void> _delete() async {
    final b = widget.initial;
    if (b == null) return;
    final ok = await showConfirmSheet(
      context,
      title: 'حذف ${b.name}؟',
      message: 'أجهزته تصير بلا صندوق، وما تحته يرتفع لما فوقه. المشتركون المربوطون يبقون مربوطين.',
      confirmLabel: 'حذف',
      icon: LucideIcons.trash2300,
      tone: AppTone.danger,
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final r = await FiberStore.deleteBox(b.id);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      setState(() => _error = r.message ?? 'تعذّر الحذف');
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final edit = widget.initial != null;
    final splitter = _kind == FiberNodeKind.splitter;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: splitter ? LucideIcons.network300 : LucideIcons.package300,
        title: edit ? 'تعديل ${widget.initial!.name}' : (splitter ? 'إضافة موزّع' : 'إضافة صندوق'),
        subtitle: '${fiberPonDisplay(widget.pon)} — الأولت لا يعرف الصناديق، ترتيبها منك',
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: edit ? 'حفظ' : 'إضافة',
        icon: LucideIcons.check300,
        busy: _busy,
        onPressed: _save,
        leading: edit
            ? IconButton(
                tooltip: 'حذف',
                onPressed: _busy ? null : _delete,
                icon: Icon(LucideIcons.trash2300, color: AppColors.error),
              )
            : null,
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        SegmentedButton<FiberNodeKind>(
          segments: const [
            ButtonSegment(value: FiberNodeKind.box, label: Text('صندوق'), icon: Icon(LucideIcons.package300, size: 16)),
            ButtonSegment(value: FiberNodeKind.splitter, label: Text('موزّع'), icon: Icon(LucideIcons.network300, size: 16)),
          ],
          selected: {_kind},
          onSelectionChanged: (s) => setState(() => _kind = s.first),
        ),
        const SizedBox(height: Sp.md),
        TextField(
          controller: _name,
          autofocus: !edit,
          decoration: _field(splitter ? 'اسم الموزّع' : 'اسم الصندوق', hint: splitter ? 'مثال: موزّع رئيسي · عمود الساحة' : 'مثال: صندوق 3-أ'),
        ),
        const SizedBox(height: Sp.md),
        Text('النسبة (عدد المخارج)', style: AppType.label(color: AppColors.textMid)),
        const SizedBox(height: Sp.xs),
        Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
          for (final r in FiberBox.ratios)
            ChoiceChip(
              label: Text(iso('1:$r')),
              selected: _ratio == r,
              // أقلّ من المستعمل لا يُختار: صندوق ١:٨ فيه ٦ لا يصير ١:٤ (ونسبته الحاليّة تبقى وإن فاض قبل الحدّ).
              onSelected: edit && r < _used(widget.initial!.id) && r != widget.initial!.ratio
                  ? null
                  : (_) => setState(() => _ratio = r),
              showCheckmark: false,
              selectedColor: AppColors.brandSoftBg,
              backgroundColor: AppColors.surface,
              side: BorderSide(color: _ratio == r ? AppColors.brandSoftBorder : AppColors.border),
              labelStyle: AppType.bodyStrong(color: _ratio == r ? AppColors.brandOnSoft : AppColors.textBody),
            ),
        ]),
        if (edit && _used(widget.initial!.id) > 0) ...[
          const SizedBox(height: Sp.xs),
          Text(
              iso(_used(widget.initial!.id) > widget.initial!.ratio
                  ? 'مستعمل منه ${_used(widget.initial!.id)} وهو 1:${widget.initial!.ratio} — أكثر من نسبته، كبّرها أو انقل منه'
                  : 'مستعمل منه ${_used(widget.initial!.id)} من ${widget.initial!.ratio} — النسبة لا تقلّ عن المستعمل'),
              style: AppType.muted(
                  color: _used(widget.initial!.id) > widget.initial!.ratio ? AppColors.warning : AppColors.textMid)),
        ],
        const SizedBox(height: Sp.md),
        DropdownButtonFormField<int?>(
          initialValue: _parents.any((p) => p.id == _parent) ? _parent : null,
          decoration: _field('يتّصل بـ'),
          items: [
            DropdownMenuItem<int?>(value: null, child: Text('المنفذ مباشرةً (${fiberPonDisplay(widget.pon)})')),
            for (final p in _parents)
              DropdownMenuItem<int?>(
                value: p.id,
                // الموزّع الممتلئ يبقى ظاهراً معطّلاً بسببه — لا يُخفى.
                enabled: _parentFits(p),
                child: Text(
                  iso('${p.name} · ${_used(p.id)}/${p.ratio}${_parentFits(p) ? '' : ' · ممتلئ'}'),
                  overflow: TextOverflow.ellipsis,
                  style: _parentFits(p) ? null : AppType.body(color: AppColors.textLow),
                ),
              ),
          ],
          onChanged: (v) => setState(() => _parent = v),
        ),
        const SizedBox(height: Sp.md),
        TextField(controller: _location, decoration: _field('المكان', hint: 'مثال: شارع المدارس · قرب الجامع')),
        const SizedBox(height: Sp.sm),
        // الموقع على الخريطة — ثلاث طرق (كتعديل موقع المشترك): كتابة/لصق إحداثيّات، اختيار من الخريطة، أو موقعي الآن.
        Row(children: [
          Icon(LucideIcons.mapPin300, size: 16, color: _lat == null ? AppColors.textLow : AppColors.brandLight),
          const SizedBox(width: Sp.xs),
          Expanded(
            child: Text(
              _lat == null ? 'بلا موقعٍ على الخريطة' : iso('${_lat!.toStringAsFixed(5)}, ${_lng!.toStringAsFixed(5)}'),
              style: AppType.muted(color: _lat == null ? AppColors.textMid : AppColors.brandLight),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (_lat != null || _coords.text.isNotEmpty)
            TextButton(onPressed: _clearCoords, child: const Text('مسح')),
        ]),
        const SizedBox(height: Sp.xs),
        TextField(
          controller: _coords,
          onChanged: _onCoords,
          textDirection: TextDirection.ltr,
          style: AppType.body(color: AppColors.textHi),
          decoration: _field('الصق رابط Google Maps أو "lat,lng"').copyWith(
            errorText: _coordsError,
            suffixIcon: IconButton(
              onPressed: _pasteCoords,
              icon: const Icon(LucideIcons.clipboardPaste300, size: 18),
              tooltip: 'لصق',
            ),
          ),
        ),
        const SizedBox(height: Sp.sm),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _pickOnMap,
              icon: const Icon(LucideIcons.map300, size: 16),
              label: const Text('اختر من الخريطة'),
            ),
          ),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _locating ? null : _locate,
              icon: _locating
                  ? SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.brand))
                  : const Icon(LucideIcons.locateFixed300, size: 16),
              label: const Text('موقعي الآن'),
            ),
          ),
        ]),
        const SizedBox(height: Sp.sm),
        TextField(controller: _note, maxLines: 2, decoration: _field('ملاحظة (اختياريّ)')),
        if (_error != null) ...[
          const SizedBox(height: Sp.md),
          Text(_error!, style: AppType.body(color: AppColors.error)),
        ],
      ]),
    );
  }
}

// ══════════════════════════════ إسناد أجهزة لصندوق ══════════════════════════════

/// يختار أجهزةً من المنفذ ويُسندها لصندوق — يبدأ بما لا صندوق له.
Future<bool?> showFiberAssignSheet(
  BuildContext context, {
  required int oltId,
  required String pon,
  required List<FiberOnuLive> onus,
  int? boxId,
  Set<String> preselect = const {},
}) =>
    _sheet(context, (_) => _AssignSheet(oltId: oltId, pon: pon, onus: onus, boxId: boxId, preselect: preselect));

class _AssignSheet extends StatefulWidget {
  const _AssignSheet({required this.oltId, required this.pon, required this.onus, this.boxId, required this.preselect});
  final int oltId;
  final String pon;
  final List<FiberOnuLive> onus;
  final int? boxId;
  final Set<String> preselect;

  @override
  State<_AssignSheet> createState() => _AssignSheetState();
}

class _AssignSheetState extends State<_AssignSheet> {
  late int? _box = widget.boxId;
  late final Set<String> _picked = {...widget.preselect};
  bool _busy = false;
  String? _error;

  @override
  Widget build(BuildContext context) {
    final layout = FiberStore.layout.value;
    final boxes = [
      for (final b in layout.boxesOf(widget.oltId, pon: widget.pon))
        if (b.kind == FiberNodeKind.box) b,
    ];
    int? boxOf(FiberOnuLive o) => layout.recordFor(widget.oltId, o.key, o.ident)?.boxId;
    // السعة (المالك ٢٨ أكتوبر: «من احدد بوكس ١:٨ مفروض ميتقبل اكثر من هلشي»): المستعمل = أجهزته الحيّة + فروعه.
    final tree = FiberPonTree.build(oltId: widget.oltId, pon: widget.pon, layout: layout, onus: widget.onus);
    // المختار عند الفتح أوّلاً (ثابتٌ لا يقفز مع كلّ اختيار) ⇒ ما زاد عن السعة يُرى ويُشال، ثمّ ما بلا صندوق.
    int rank(FiberOnuLive o) => widget.preselect.contains(o.key) ? 0 : (boxOf(o) == null ? 1 : 2);
    final list = [...widget.onus]..sort((a, b) {
        final r = rank(a).compareTo(rank(b));
        if (r != 0) return r;
        return a.onu.onuId.compareTo(b.onu.onuId);
      });
    final target = boxes.where((b) => b.id == _box).firstOrNull;
    final fit = target == null ? null : tree.fit(target.id, _picked);
    final over = fit != null && !fit.ok;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.packagePlus300,
        title: target == null ? 'إسناد أجهزة لصندوق' : 'أجهزة ${target.name}',
        subtitle: '${fiberPonDisplay(widget.pon)} · ${FiberText.devices(_picked.length)} مختارة',
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: _box == null ? 'اختر صندوقاً' : (over ? 'الصندوق ما يتّسع' : 'إسناد ${FiberText.devices(_picked.length)}'),
        icon: LucideIcons.check300,
        busy: _busy,
        enabled: _box != null && _picked.isNotEmpty && !over,
        onPressed: () async {
          final t = boxes.where((b) => b.id == _box).firstOrNull;
          if (t == null || !tree.fit(t.id, _picked).ok) return;
          setState(() => _busy = true);
          final r = await FiberStore.assign(widget.oltId, list.where((o) => _picked.contains(o.key)), _box);
          if (!context.mounted) return;
          setState(() => _busy = false);
          if (!r.ok) {
            setState(() => _error = r.message ?? 'تعذّر الحفظ');
            return;
          }
          Navigator.of(context).pop(true);
        },
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (boxes.isEmpty)
          Text('أضف صندوقاً أوّلاً من شاشة المنفذ.', style: AppType.body(color: AppColors.textMid))
        else
          DropdownButtonFormField<int?>(
            initialValue: _box,
            decoration: _field('الصندوق'),
            items: [
              for (final b in boxes)
                DropdownMenuItem<int?>(
                  value: b.id,
                  child: Text(
                    iso('${b.name} · ${tree.usedPorts(b.id)}/${b.ratio}${tree.freePorts(b.id) == 0 ? ' · ممتلئ' : ''}'),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (v) => setState(() => _box = v),
          ),
        if (target != null && fit != null) ...[
          const SizedBox(height: Sp.xs),
          Text(
            iso(over
                ? 'الصندوق 1:${target.ratio} — يتّسع لـ${FiberText.devices(fit.free)} بعد، ومختار ${FiberText.devices(fit.needed)} جديدة. أزِل ${fit.needed - fit.free} أو كبّر نسبته.'
                : 'فيه ${FiberText.ports(target.ratio)} — مستعمل ${tree.usedPorts(target.id)}، يبقى ${fit.free} · مختار ${fit.needed} جديد'),
            style: AppType.muted(color: over ? AppColors.error : AppColors.textMid),
          ),
        ],
        const SizedBox(height: Sp.md),
        for (final o in list)
          Material(
            type: MaterialType.transparency,
            child: CheckboxListTile(
              value: _picked.contains(o.key),
              onChanged: (v) => setState(() => v == true ? _picked.add(o.key) : _picked.remove(o.key)),
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(iso(_onuTitle(layout, widget.oltId, o)), style: AppType.bodyStrong(color: AppColors.textHi), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                iso([
                  o.display,
                  if (o.rx != null) o.rx!.toStringAsFixed(1) else (o.online ? 'متّصل' : 'مفصول'),
                  if (boxOf(o) != null) 'الآن: ${layout.boxes[boxOf(o)]?.name ?? '—'}' else 'بلا صندوق',
                ].join(' · ')),
                style: AppType.muted(color: AppColors.textMid),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        if (_error != null) Text(_error!, style: AppType.body(color: AppColors.error)),
      ]),
    );
  }
}

/// اسم الجهاز للعرض: يوزر المشترك المربوط، ثمّ اسمه على الأولت، ثمّ رقمه.
String fiberOnuTitle(FiberLayout layout, int oltId, FiberOnuLive o) => _onuTitle(layout, oltId, o);

/// سطر الجهاز تحت اسمه: رقمه (إن لم يكن هو الاسم) ثمّ [rest].
String fiberOnuSub(FiberLayout layout, int oltId, FiberOnuLive o, Iterable<String> rest) =>
    [if (_onuTitle(layout, oltId, o) != o.display) o.display, ...rest].join(' · ');

String _onuTitle(FiberLayout layout, int oltId, FiberOnuLive o) {
  final u = layout.recordFor(oltId, o.key, o.ident)?.username;
  if (u != null) return u;
  final n = o.onu.name?.trim();
  if (n != null && n.isNotEmpty) return n;
  return o.display;
}

// ══════════════════════════════ جهازٌ واحد ══════════════════════════════

enum FiberOnuAction { diagnose, tech, move, link }

/// إجراءات جهازٍ واحد من شجرة المنفذ.
Future<FiberOnuAction?> showFiberOnuSheet(BuildContext context, {required int oltId, required FiberOnuLive onu, required bool canEdit}) =>
    _sheet(context, (ctx) {
      final layout = FiberStore.layout.value;
      final rec = layout.recordFor(oltId, onu.key, onu.ident);
      final box = rec?.boxId == null ? null : layout.boxes[rec!.boxId];
      final facts = <(String, String)>[
        ('الحالة', onu.online ? 'متّصل' : 'مفصول${onu.reason == null ? '' : ' · ${fiberReasonLabel(onu.reason!)}'}'),
        if (onu.changedAt != null) (onu.online ? 'متّصل منذ' : 'انقطع', FiberText.clock(onu.changedAt!, seconds: true)),
        ('الضوء', onu.rx == null ? '—' : '${onu.rx!.toStringAsFixed(1)} dBm · ${FiberBands.label(FiberBands.of(onu.rx)!)}'),
        ('الصندوق', box?.name ?? 'بلا صندوق'),
        ('المشترك', rec?.username ?? 'غير مربوط'),
        if (onu.onu.serial != null) ('SN', onu.onu.serial!),
        if (onu.onu.mac != null) ('ماك الـONU', onu.onu.mac!),
      ];
      Widget action(FiberOnuAction a, IconData icon, String label, {bool locked = false}) => Material(
            type: MaterialType.transparency,
            child: ListTile(
              leading: Icon(icon, color: locked ? AppColors.textLow : AppColors.brandLight),
              title: Text(label, style: AppType.bodyStrong(color: locked ? AppColors.textLow : AppColors.textHi)),
              trailing: locked ? Icon(LucideIcons.lock300, size: 16, color: AppColors.textLow) : null,
              onTap: locked ? null : () => Navigator.of(ctx).pop(a),
            ),
          );
      return DesignSheet(
        header: SheetHeaderBar(
          icon: LucideIcons.router300,
          title: _onuTitle(layout, oltId, onu),
          subtitle: '${onu.display} · ${fiberPonDisplay(onu.pon)}',
          onClose: () => Navigator.of(ctx).pop(),
        ),
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          for (final f in facts)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(children: [
                Expanded(child: Text(f.$1, style: AppType.muted(color: AppColors.textMid), maxLines: 1)),
                Flexible(
                  flex: 2,
                  child: Text(iso(f.$2), style: AppType.rowValue(color: AppColors.textHi), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.end),
                ),
              ]),
            ),
          const SizedBox(height: Sp.sm),
          action(FiberOnuAction.diagnose, LucideIcons.stethoscope300, 'تشخيص'),
          action(FiberOnuAction.tech, LucideIcons.wrench300, 'وضع الفنّي — ضوءٌ حيّ'),
          action(FiberOnuAction.move, LucideIcons.packagePlus300, box == null ? 'أسنده لصندوق' : 'انقله لصندوقٍ آخر', locked: !canEdit),
          action(FiberOnuAction.link, LucideIcons.link300, rec?.username == null ? 'اربطه بمشترك' : 'غيّر المشترك المربوط', locked: !canEdit),
        ]),
      );
    });

/// عنصر قائمةٍ لجهاز (شجرة المنفذ، العطل، البحث).
class FiberOnuRow extends StatelessWidget {
  const FiberOnuRow({super.key, required this.oltId, required this.onu, this.trailing, this.onTap, this.sub, this.title, this.name});

  final int oltId;
  final FiberOnuLive onu;
  final Widget? trailing;
  final VoidCallback? onTap;
  final String? sub;

  /// اسمٌ أدقّ من اليوزر حين يُعرف (اسم المشترك من الساس).
  final String? title;

  /// اسم المشترك العربيّ (دليل الحساب) — يُعرض عنواناً واليوزر ينزل للسطر الثاني (طلب المالك ٢٩ أكتوبر).
  final String? name;

  @override
  Widget build(BuildContext context) {
    final layout = FiberStore.layout.value;
    final linkedUser = layout.recordFor(oltId, onu.key, onu.ident)?.username;
    final title = name ?? this.title ?? _onuTitle(layout, oltId, onu);
    final line = sub ??
        [
          // الاسم العربيّ عنواناً ⇒ اليوزر ينزل للسطر الثاني؛ وإلّا معرّف الجهاز حين يختلف عن العنوان.
          if (name != null && linkedUser != null && linkedUser != title)
            linkedUser
          else if (title != onu.display)
            onu.display,
          if (onu.online) 'متّصل' else (onu.reason == null ? 'مفصول' : fiberReasonLabel(onu.reason!)),
          if (!onu.online && onu.changedAt != null) 'من ${FiberText.clock(onu.changedAt!)}',
        ].join(' · ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: fiberOnuDot(onu), shape: BoxShape.circle)),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(iso(title), style: AppType.bodyStrong(color: AppColors.textHi), maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(iso(line), style: AppType.muted(color: AppColors.textMid), maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
          const SizedBox(width: Sp.sm),
          trailing ??
              (onu.online || onu.rx != null
                  ? FiberRx(onu.rx, style: AppType.rowValue())
                  : Icon(onu.reason == FiberDropReason.power ? LucideIcons.plugZap300 : LucideIcons.unplug300,
                      size: 16, color: fiberOnuDot(onu))),
        ]),
      ),
    );
  }
}
