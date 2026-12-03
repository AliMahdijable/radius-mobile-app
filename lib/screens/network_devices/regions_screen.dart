import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/network_devices_api.dart';
import '../../models/device_region.dart';
import '../../core/widgets/design_sheet.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../widgets/skeleton.dart';
import '../../theme/typography.dart';
import '../../core/util/error_text.dart';
import '../../core/util/format.dart';
import '../../core/widgets/app_sheet.dart';
import '../desktop/desk_widgets.dart';
import '../../core/platform/desktop_layout.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// نموذج المنطقة (الاسم واللون) من خارج شاشة المناطق — «برج جديد» في «أبراجي» يفتحه نفسه ([title] عنوانه هناك).
/// يُرجع المنطقة المحفوظة، أو null إن أُغلق.
Future<DeviceRegion?> showRegionForm(BuildContext context, {DeviceRegion? initial, String? title}) => showAppSheet<DeviceRegion>(
      barrierColor: AppColors.scrim,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(R.card)),
      ),
      builder: (_) => _RegionFormSheet(initial: initial, title: title),
    );

/// شاشة إدارة مناطق الأجهزة — قائمة + إضافة + تعديل + حذف.
/// راجع [[project_devices_monitoring_plan]].
class RegionsScreen extends StatefulWidget {
  const RegionsScreen({super.key});

  @override
  State<RegionsScreen> createState() => _RegionsScreenState();
}

class _RegionsScreenState extends State<RegionsScreen> {
  List<DeviceRegion> _regions = [];
  bool _loading = true;
  String? _error;

  /// نتتبّع لو المستخدم غيّر شيئاً — نُرجع bool للـcaller ليعيد تحميل قائمة الأجهزة.
  bool _mutated = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await NetworkDevicesApi.listRegions();
      if (!mounted) return;
      setState(() {
        _regions = r;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = humanError(e);
        _loading = false;
      });
    }
  }

  Future<void> _openForm({DeviceRegion? initial}) async {
    final result = await showRegionForm(context, initial: initial);
    if (result != null && mounted) {
      _mutated = true;
      await _load();
    }
  }

  Future<void> _confirmDelete(DeviceRegion r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(LucideIcons.triangleAlert300, color: AppColors.error, size: 32),
        title: Text(tl('حذف المنطقة')),
        content: Text(
          r.deviceCount > 0
              ? tl('سيتم حذف "{0}" — {1} جهاز سيصبح "بدون منطقة" (لن يُحذف). متابعة؟', [r.name, r.deviceCount])
              : tl('سيتم حذف "{0}". متابعة؟', [r.name]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tl('إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.errorFill),
            child: Text(tl('حذف')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    HapticFeedback.mediumImpact();
    try {
      final unassigned = await NetworkDevicesApi.deleteRegion(r.id);
      if (!mounted) return;
      _mutated = true;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(unassigned > 0
            ? tl('حُذفت "{0}" — {1} جهاز صار بدون منطقة', [r.name, unassigned])
            : tl('حُذفت المنطقة "{0}"', [r.name])),
        backgroundColor: AppColors.success,
        behavior: SnackBarBehavior.floating,
      ));
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tl('فشل الحذف: {0}', [e])),
        backgroundColor: AppColors.errorFill,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        Navigator.pop(context, _mutated);
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: deskPageBar(
          context,
          mobile: AppBar(
            title: Text(tl('مناطق الأجهزة')),
            backgroundColor: AppColors.appBar,
            foregroundColor: AppColors.textHi,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(LucideIcons.arrowRight300, size: 20),
              onPressed: () => Navigator.pop(context, _mutated),
            ),
            actions: [
              Padding(
                padding: const EdgeInsets.only(left: 4, right: 8),
                child: Material(
                  color: AppColors.brand,
                  shape: const CircleBorder(),
                  child: InkWell(
                    onTap: () => _openForm(),
                    customBorder: const CircleBorder(),
                    child: const SizedBox(
                      width: 36,
                      height: 36,
                      child: Icon(LucideIcons.plus300,
                          size: 18, color: AppColors.onBrand),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        body: _loading
            ? ListView.separated(
                padding: EdgeInsets.fromLTRB(
                    Sp.md, Sp.md, Sp.md, Inset.route(context)),
                itemCount: 5,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (_, __) => const SkeletonRegionCard(),
              )
            : _error != null
                ? Center(
                    child: Text(_error!,
                        style: TextStyle(color: AppColors.textMid)))
                : _regions.isEmpty
                    ? _empty()
                    : RefreshIndicator(
                        onRefresh: _load,
                        // الحاسبة: البطاقات في أعمدة (حتّى ثلاثة) بدل قائمةٍ بعرض الشاشة نصفها فارغ.
                        child: DesktopScope.of(context)
                            ? ListView(padding: const EdgeInsets.all(Sp.lg), children: [
                                DeskGrid(
                                  minTileWidth: 340,
                                  children: [for (final r in _regions) _regionCard(r)],
                                ),
                              ])
                            : ListView.separated(
                                padding: EdgeInsets.fromLTRB(
                          Sp.md, Sp.md, Sp.md, Inset.route(context)),
                                itemCount: _regions.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 8),
                                itemBuilder: (_, i) => _regionCard(_regions[i]),
                              ),
                      ),
      ),
    );
  }

  Widget _empty() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(LucideIcons.mapPin300, size: 48, color: AppColors.textLow),
          const SizedBox(height: 12),
          Text(tl('لا توجد مناطق بعد'),
              style: TextStyle(color: AppColors.textMid, fontSize: 14, height: 1.3)),
          const SizedBox(height: 6),
          Text(tl('اضغط + لإضافة أول منطقة'),
              style: AppType.body(color: AppColors.textLow)),
        ],
      ),
    );
  }

  Widget _regionCard(DeviceRegion r) {
    final color = _parseColor(r.color) ?? AppColors.brand;
    return Look.shadowed(radius: R.md, child: Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(Look.radius(R.md)),
      child: InkWell(
        borderRadius: BorderRadius.circular(Look.radius(R.md)),
        onTap: () => _openForm(initial: r),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Look.radius(R.md)),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                  border: Border.all(color: color, width: 2),
                ),
                child: Icon(LucideIcons.mapPin300, color: color, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(r.name,
                        style: AppType.buttonBold()),
                    const SizedBox(height: 2),
                    Text(
                      r.deviceCount == 0
                          ? tl('لا يوجد أجهزة')
                          : r.deviceCount == 1
                              ? tl('جهاز واحد')
                              : arCount(r.deviceCount, one: tl('جهاز'), two: tl('جهازان'), few: tl('أجهزة'), many: tl('جهازاً')),
                      style:
                          AppType.body(color: AppColors.textMid),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(LucideIcons.pencil300,
                    size: 18, color: AppColors.textMid),
                onPressed: () => _openForm(initial: r),
                tooltip: tl('تعديل'),
              ),
              IconButton(
                icon:
                    Icon(LucideIcons.trash2300, size: 18, color: AppColors.error),
                onPressed: () => _confirmDelete(r),
                tooltip: tl('حذف'),
              ),
            ],
          ),
        ),
      ),
    ));
  }
}

Color? _parseColor(String? hex) {
  if (hex == null || hex.isEmpty) return null;
  final s = hex.startsWith('#') ? hex.substring(1) : hex;
  final n = int.tryParse(s, radix: 16);
  if (n == null) return null;
  return Color(0xFF000000 | n);
}

// ─────────────────────────────────────────────────────────────
class _RegionFormSheet extends StatefulWidget {
  const _RegionFormSheet({this.initial, this.title});

  /// عنوانٌ مكان «إضافة منطقة» (من يفتحه من «أبراجي»).
  final String? title;
  final DeviceRegion? initial;

  @override
  State<_RegionFormSheet> createState() => _RegionFormSheetState();
}

class _RegionFormSheetState extends State<_RegionFormSheet> {
  late final TextEditingController _nameCtrl;
  String? _color;
  bool _saving = false;

  static const _presetColors = <String>[
    '#DC2626', // red
    '#EA580C', // orange
    '#CA8A04', // yellow
    '#16A34A', // green
    '#0891B2', // cyan
    '#2563EB', // blue
    '#7C3AED', // violet
    '#DB2777', // pink
  ];

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initial?.name ?? '');
    _color = widget.initial?.color;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tl('اسم المنطقة مطلوب')),
        backgroundColor: AppColors.errorFill,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    setState(() => _saving = true);
    HapticFeedback.selectionClick();
    try {
      final r = widget.initial == null
          ? await NetworkDevicesApi.createRegion(name: name, color: _color)
          : await NetworkDevicesApi.updateRegion(widget.initial!.id,
              name: name, color: _color);
      if (!mounted) return;
      Navigator.pop(context, r);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tl('فشل: {0}', [e])),
        backgroundColor: AppColors.errorFill,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.initial != null;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.mapPin300,
        title: widget.title ?? (isEdit ? tl('تعديل منطقة') : tl('إضافة منطقة')),
        subtitle: '',
        onClose: _saving ? () {} : () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: isEdit ? tl('حفظ التعديلات') : tl('إضافة'),
        icon: LucideIcons.save300,
        busy: _saving,
        onPressed: _save,
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 16),
          TextField(
            controller: _nameCtrl,
            textDirection: TextDirection.rtl,
            textAlign: TextAlign.right,
            autofocus: !isEdit,
            decoration: InputDecoration(
              labelText: tl('اسم المنطقة'),
              hintText: tl('مثال: كرخ، رصافة، الجادرية…'),
              filled: true,
              fillColor: AppColors.surfaceInput,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(R.sm),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(tl('اللون (اختياري)'),
              style: AppType.bodyStrong(color: AppColors.textMid)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _colorSwatch(null),
              for (final c in _presetColors) _colorSwatch(c),
            ],
          ),
        ],
      ),
    );
  }

  Widget _colorSwatch(String? hex) {
    final active = _color == hex;
    final color = _parseColor(hex);
    return GestureDetector(
      onTap: () => setState(() => _color = hex),
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: color ?? AppColors.surfaceInput,
          shape: BoxShape.circle,
          border: Border.all(
            color: active ? AppColors.textHi : AppColors.border,
            width: active ? 3 : 1,
          ),
        ),
        child: color == null
            ? Icon(LucideIcons.slash300, size: 16, color: AppColors.textMid)
            : (active
                ? const Icon(LucideIcons.check300,
                    size: 16, color: AppColors.onBrand)
                : null),
      ),
    );
  }
}
