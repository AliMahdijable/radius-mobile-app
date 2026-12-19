import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/portal_services_api.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../widgets/merged_section.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «خدماتنا» (١٦ نوفمبر ٢٠٢٦): تطبيقات الوكيل وصفحاته لمشتركيه — اسمٌ ورابطٌ وصورةٌ يضغطها التطبيق، يراها المشترك في «وكيلي»
/// بتطبيق MyServices ويفتح الرابط بنقرة. الصفّ كلّه يفتح التعديل (والحذف داخله بتأكيد)، وسهما الترتيب بجانبه، وبطاقة «كما يراها
/// مشتركوك» تحت القائمة. التبويب بـ`settings.edit` (مقفلٌ بمكانه بدونه — portal_settings_screen).
/// روابط متعدّدة (٢٠ ديسمبر): حتى ٥ لكلّ خدمة، كلّ رابطٍ بأيقونة نوعه (سوق بلاي، آب ستور، الموقع…) يُعرف من عنوانه، والمشترك يُفتح
/// له رابط جهازه مباشرةً وإلّا يختار.

/// أيقونة نوع الرابط — lucide بلا شعارات العلامات (كالموقع): إشارةٌ هادئة، والاسم بجانبها يحسم.
IconData serviceLinkIcon(ServiceLinkKind k) => switch (k) {
      ServiceLinkKind.play => LucideIcons.play300,
      ServiceLinkKind.appstore => LucideIcons.apple300,
      ServiceLinkKind.telegram => LucideIcons.send300,
      ServiceLinkKind.whatsapp => LucideIcons.messageCircle300,
      ServiceLinkKind.youtube => LucideIcons.circlePlay300,
      ServiceLinkKind.facebook => LucideIcons.thumbsUp300,
      ServiceLinkKind.instagram => LucideIcons.camera300,
      ServiceLinkKind.tiktok => LucideIcons.music2300,
      ServiceLinkKind.x => LucideIcons.atSign300,
      ServiceLinkKind.web => LucideIcons.globe300,
    };

// ─────────────── ضغط الصورة ───────────────

const serviceIconSide = 256;
const serviceIconMaxBytes = 300 * 1024;

class ServiceImageError implements Exception {
  const ServiceImageError(this.reason);

  /// decode · too-big
  final String reason;
  String get message => reason == 'too-big' ? 'الصورة كبيرة جداً — اختر صورةً أخرى' : 'تعذّر قراءة الصورة — اختر صورةً أخرى';
}

/// الصورة كما اختيرت ⇒ مربّعٌ من وسطها بضلع ≤ 256 بلا EXIF ولا ملفّ ألوان: PNG إن كانت فيها شفافيّة (زوايا الأيقونات)، وإلّا JPEG
/// بجودة 85 (ثمّ 70 ثمّ 55) — تحت 300 ك.ب دائماً. نقيّة (تُشغَّل في معزل).
ServiceImage prepareServiceIcon(Uint8List raw, {int side = serviceIconSide}) {
  final decoded = img.decodeImage(raw);
  if (decoded == null || decoded.width == 0 || decoded.height == 0) throw const ServiceImageError('decode');
  final base = img.bakeOrientation(decoded);
  final s = math.min(base.width, base.height);
  var sq = img.copyCrop(base, x: (base.width - s) ~/ 2, y: (base.height - s) ~/ 2, width: s, height: s);
  if (s > side) sq = img.copyResize(sq, width: side, height: side, interpolation: img.Interpolation.average);
  sq.exif = img.ExifData();
  sq.iccProfile = null;
  if (sq.hasAlpha) {
    final png = img.encodePng(sq, level: 9);
    if (png.length <= serviceIconMaxBytes) return ServiceImage(png, 'image/png');
  }
  final flat = img.Image(width: sq.width, height: sq.height, numChannels: 3);
  img.fill(flat, color: img.ColorRgb8(255, 255, 255));
  img.compositeImage(flat, sq);
  for (final q in const [85, 70, 55]) {
    final jpg = img.encodeJpg(flat, quality: q);
    if (jpg.length <= serviceIconMaxBytes) return ServiceImage(jpg, 'image/jpeg');
  }
  throw const ServiceImageError('too-big');
}

(ServiceImage?, String?) _prepareInIsolate(Uint8List raw) {
  try {
    return (prepareServiceIcon(raw), null);
  } on ServiceImageError catch (e) {
    return (null, e.reason);
  } catch (_) {
    return (null, 'decode');
  }
}

/// يختار صورةً من المعرض ويجهّزها. null = ألغى. [ServiceImageError] = تعذّرت.
typedef ServiceImagePicker = Future<ServiceImage?> Function();

Future<ServiceImage?> pickServiceImage() async {
  final XFile? f;
  try {
    f = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1024,
      maxHeight: 1024,
      imageQuality: 95,
      requestFullMetadata: false,
    );
  } catch (_) {
    throw const ServiceImageError('decode');
  }
  if (f == null) return null;
  final raw = await f.readAsBytes();
  if (raw.isEmpty) throw const ServiceImageError('decode');
  final (ServiceImage?, String?) r;
  try {
    r = await compute(_prepareInIsolate, raw);
  } catch (_) {
    throw const ServiceImageError('decode');
  }
  if (r.$1 == null) throw ServiceImageError(r.$2 ?? 'decode');
  return r.$1;
}

/// فحص رابطٍ واحد كالخادم ⇒ رسالةٌ عربيّة أو null.
String? validateServiceUrl(String url) {
  final raw = url.trim();
  if (raw.isEmpty) return tl('الصق رابط الخدمة أو التطبيق');
  if (raw.contains(RegExp(r'\s'))) return tl('الرابط فيه مسافات — الصقه كما هو');
  final withScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:').hasMatch(raw) ? raw : 'https://$raw';
  final u = Uri.tryParse(withScheme);
  if (u == null || (u.scheme != 'https' && u.scheme != 'http') || !u.host.contains('.')) {
    return tl('الرابط غير صالح — الصق رابط التطبيق أو الصفحة (يبدأ بـ https://)');
  }
  return null;
}

/// فحص الحقول كالخادم ⇒ (رسالةٌ عربيّة، رقم حقل الرابط المرفوض بين كلّ الحقول) أو null — الخادم يبقى الحَكَم.
/// الحقل الفارغ يُسقط (إلّا إن لم يبقَ رابط).
({String message, int? index})? validateService(String name, List<String> links) {
  final n = name.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (n.isEmpty) return (message: tl('اكتب اسم الخدمة'), index: null);
  if (n.runes.length > PortalServicesApi.nameMax) {
    return (message: tl('الاسم طويل — حتى {0} حرفاً', [PortalServicesApi.nameMax]), index: null);
  }
  final filled = [for (final (i, l) in links.indexed) if (l.trim().isNotEmpty) i];
  if (filled.isEmpty) return (message: tl('الصق رابط الخدمة أو التطبيق'), index: 0);
  if (filled.length > PortalServicesApi.linksMax) {
    return (message: tl('حتى {0} روابط للخدمة الواحدة', [PortalServicesApi.linksMax]), index: null);
  }
  for (final i in filled) {
    final bad = validateServiceUrl(links[i]);
    if (bad != null) return (message: bad, index: i);
  }
  return null;
}

// ─────────────── التبويب ───────────────

class ServicesTab extends StatefulWidget {
  const ServicesTab({super.key, this.picker = pickServiceImage});

  /// اختيار الصورة وضغطها — يُستبدل في الاختبارات.
  final ServiceImagePicker picker;

  @override
  State<ServicesTab> createState() => _ServicesTabState();
}

class _ServicesTabState extends State<ServicesTab> {
  List<PortalService> _items = const [];
  int _limit = PortalServicesApi.defaultLimit;
  ServicesLoad _state = ServicesLoad.ok;
  bool _loading = true;
  bool _ordering = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final r = await PortalServicesApi.list();
    if (!mounted) return;
    setState(() {
      _state = r.state;
      _items = r.services;
      _limit = r.limit;
      _loading = false;
    });
  }

  void _snack(String text, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(text),
      backgroundColor: error ? AppColors.errorFill : null,
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<void> _edit(PortalService? s) async {
    final changed = await showAppSheet<bool>(
      barrierColor: AppColors.scrim,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ServiceEditorSheet(service: s, picker: widget.picker),
    );
    if (changed == true && mounted) await _load();
  }

  Future<void> _move(int i, int dir) async {
    final j = i + dir;
    if (_ordering || j < 0 || j >= _items.length) return;
    final was = _items;
    final next = List<PortalService>.of(_items);
    final t = next[i];
    next[i] = next[j];
    next[j] = t;
    setState(() {
      _items = next;
      _ordering = true;
    });
    final r = await PortalServicesApi.order([for (final s in next) s.id]);
    if (!mounted) return;
    setState(() {
      _ordering = false;
      if (r.services != null) {
        _items = r.services!;
      } else {
        _items = was;
      }
    });
    if (r.services == null) _snack(r.message ?? tl('تعذّر حفظ الترتيب — حاول مرّة ثانية'), error: true);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (_loading) return const Center(child: CircularProgressIndicator());
    final viewOnly = MergedSection.viewOnlyOf(context);
    return RefreshIndicator(
      onRefresh: _load,
      color: AppColors.brand,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(Sp.lg),
        children: [
          _Header(
            count: _items.length,
            limit: _limit,
            canAdd: !viewOnly && _state == ServicesLoad.ok && _items.length < _limit,
            showAdd: !viewOnly && _state == ServicesLoad.ok,
            onAdd: () => _edit(null),
          ),
          const SizedBox(height: Sp.md),
          if (_state == ServicesLoad.failed || _state == ServicesLoad.denied)
            _Notice(
              icon: LucideIcons.wifiOff300,
              text: _state == ServicesLoad.denied ? tl('ليس لديك صلاحيّة لعرض الخدمات') : tl('تعذّر جلب الخدمات الآن'),
              onRetry: _state == ServicesLoad.failed ? _load : null,
            )
          else if (_state == ServicesLoad.unavailable)
            _Notice(icon: LucideIcons.clock300, text: tl('الخدمات غير متاحة بعد — حاول لاحقاً'))
          else if (_items.isEmpty)
            _Notice(
              icon: LucideIcons.layoutGrid300,
              title: tl('ما أضفت خدمات بعد'),
              text: tl('أضف تطبيقك أو صفحتك: اسمٌ ورابط وصورة — تنضغط الصورة تلقائيّاً'),
            )
          else ...[
            for (final (i, s) in _items.indexed) ...[
              _ServiceRow(
                service: s,
                onEdit: viewOnly ? null : () => _edit(s),
                onUp: viewOnly || i == 0 || _ordering ? null : () => _move(i, -1),
                onDown: viewOnly || i == _items.length - 1 || _ordering ? null : () => _move(i, 1),
              ),
              const SizedBox(height: Sp.sm),
            ],
            const SizedBox(height: Sp.sm),
            _Preview(items: _items),
          ],
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.count, required this.limit, required this.canAdd, required this.showAdd, required this.onAdd});
  final int count;
  final int limit;
  final bool canAdd;
  final bool showAdd;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.textMid.withValues(alpha: 0.15)),
      )),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: AppColors.brandSoftBg, borderRadius: BorderRadius.circular(R.sm)),
            child: Icon(LucideIcons.layoutGrid300, color: AppColors.brand, size: 20),
          ),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tl('خدماتنا'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 15)),
              const SizedBox(height: 2),
              Text(
                tl('تطبيقاتك وصفحاتك — يراها مشتركوك في «وكيلي» بتطبيق MyServices ويفتحونها بنقرة'),
                style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 11.5),
              ),
            ]),
          ),
        ]),
        if (showAdd) ...[
          const SizedBox(height: Sp.md),
          FilledButton.icon(
            onPressed: canAdd ? onAdd : null,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.brand,
              minimumSize: const Size.fromHeight(44),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.sm)),
            ),
            icon: const Icon(LucideIcons.plus300, size: 18),
            label: Text(
              count >= limit ? tl('وصلت الحدّ ({0} خدمة)', [limit]) : tl('إضافة خدمة  {0}/{1}', [count, limit]),
              style: AppType.button(color: AppColors.onBrand),
            ),
          ),
        ],
      ]),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text, this.title, this.onRetry});
  final IconData icon;
  final String? title;
  final String text;
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.xxl),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.textMid.withValues(alpha: 0.15)),
      )),
      child: Column(children: [
        Icon(icon, size: 40, color: AppColors.textMid.withValues(alpha: 0.5)),
        const SizedBox(height: Sp.md),
        if (title != null) ...[
          Text(title!, textAlign: TextAlign.center, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 15)),
          const SizedBox(height: 4),
        ],
        Text(text, textAlign: TextAlign.center, style: AppType.subtitle(color: AppColors.textMid)),
        if (onRetry != null) ...[
          const SizedBox(height: Sp.sm),
          TextButton(onPressed: onRetry, child: Text(tl('إعادة المحاولة'))),
        ],
      ]),
    );
  }
}

class _ServiceIcon extends StatelessWidget {
  const _ServiceIcon({required this.name, required this.initial, this.url, this.bytes, this.size = 44});
  final String name;
  final String initial;
  final String? url;
  final Uint8List? bytes;
  final double size;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(size >= 56 ? 16 : R.sm);
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: AppColors.brandSoftBg, borderRadius: r),
      child: Text(initial, style: AppType.title(color: AppColors.brand).copyWith(fontSize: size * 0.4)),
    );
    if (bytes == null && url == null) return fallback;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(borderRadius: r, border: Border.all(color: AppColors.textMid.withValues(alpha: 0.15))),
      clipBehavior: Clip.antiAlias,
      child: bytes != null
          ? Image.memory(bytes!, fit: BoxFit.cover, width: size, height: size, excludeFromSemantics: true)
          : Image.network(url!, fit: BoxFit.cover, width: size, height: size, excludeFromSemantics: true,
              errorBuilder: (_, __, ___) => fallback),
    );
  }
}

class _ServiceRow extends StatelessWidget {
  const _ServiceRow({required this.service, required this.onEdit, required this.onUp, required this.onDown});
  final PortalService service;
  final VoidCallback? onEdit;
  final VoidCallback? onUp;
  final VoidCallback? onDown;

  @override
  Widget build(BuildContext context) {
    final s = service;
    return Look.shadowed(radius: R.md, child: Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(Look.radius(R.md)),
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.textMid.withValues(alpha: 0.15)),
          borderRadius: BorderRadius.circular(Look.radius(R.md)),
        ),
        child: Row(children: [
          // الصفّ كلّه يفتح التعديل — الاسم والمضيف كاملان (ينزلان لسطرٍ ثانٍ ولا يُقصّان)
          Expanded(
            child: InkWell(
              onTap: onEdit,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(Sp.md, Sp.md, Sp.sm, Sp.md),
                child: Row(children: [
                  _ServiceIcon(name: s.name, initial: s.initial, url: s.image),
                  const SizedBox(width: Sp.md),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(s.name, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 14)),
                      const SizedBox(height: 2),
                      _LinkKinds(links: s.links),
                    ]),
                  ),
                  if (onEdit != null) Icon(LucideIcons.pencil300, size: 16, color: AppColors.textMid),
                ]),
              ),
            ),
          ),
          if (onUp != null || onDown != null)
            Column(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                tooltip: tl('تحريك للأعلى'),
                visualDensity: VisualDensity.compact,
                icon: const Icon(LucideIcons.arrowUp300, size: 18),
                onPressed: onUp,
              ),
              IconButton(
                tooltip: tl('تحريك للأسفل'),
                visualDensity: VisualDensity.compact,
                icon: const Icon(LucideIcons.arrowDown300, size: 18),
                onPressed: onDown,
              ),
            ]),
        ]),
      ),
    ));
  }
}

/// سطر الروابط تحت اسم الخدمة: أيقونة كلّ رابطٍ واسم نوعه (والمضيف للموقع) — ينزل لسطرٍ ثانٍ ولا يُقصّ.
class _LinkKinds extends StatelessWidget {
  const _LinkKinds({required this.links});
  final List<ServiceLink> links;

  @override
  Widget build(BuildContext context) {
    final style = AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 11.5);
    return Wrap(spacing: Sp.md, runSpacing: 2, children: [
      for (final l in links)
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(serviceLinkIcon(l.kind), size: 13, color: AppColors.textMid),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              l.label,
              textDirection: l.kind == ServiceLinkKind.web ? TextDirection.ltr : null,
              style: style,
            ),
          ),
        ]),
    ]);
  }
}

class _Preview extends StatelessWidget {
  const _Preview({required this.items});
  final List<PortalService> items;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(Sp.sm, Sp.md, Sp.sm, Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.textMid.withValues(alpha: 0.15)),
      )),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sp.sm),
          child: Text(tl('كما يراها مشتركوك'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 14)),
        ),
        const SizedBox(height: Sp.md),
        LayoutBuilder(builder: (context, c) {
          final cols = (c.maxWidth / 84).floor().clamp(3, 6);
          final w = c.maxWidth / cols;
          return Wrap(runSpacing: Sp.md, children: [
            for (final s in items)
              SizedBox(
                width: w,
                child: Column(children: [
                  _ServiceIcon(name: s.name, initial: s.initial, url: s.image, size: 56),
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      s.name,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: AppType.subtitle(color: AppColors.textHi).copyWith(fontSize: 11.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (s.links.length > 1) ...[
                    const SizedBox(height: 4),
                    ExcludeSemantics(
                      child: Wrap(spacing: 4, runSpacing: 2, alignment: WrapAlignment.center, children: [
                        for (final l in s.links) Icon(serviceLinkIcon(l.kind), size: 12, color: AppColors.textMid),
                      ]),
                    ),
                  ],
                ]),
              ),
          ]);
        }),
      ]),
    );
  }
}

// ─────────────── الإضافة والتعديل ───────────────

class ServiceEditorSheet extends StatefulWidget {
  const ServiceEditorSheet({super.key, this.service, this.picker = pickServiceImage});

  /// null = خدمة جديدة.
  final PortalService? service;
  final ServiceImagePicker picker;

  @override
  State<ServiceEditorSheet> createState() => _ServiceEditorSheetState();
}

class _ServiceEditorSheetState extends State<ServiceEditorSheet> {
  late final _name = TextEditingController(text: widget.service?.name ?? '');
  // روابط الخدمة بترتيب الوكيل (الفارغ يُسقط عند الحفظ) — خدمةٌ جديدة تبدأ بحقلٍ واحد
  late final List<String> _prevLinks = [for (final l in widget.service?.links ?? const <ServiceLink>[]) l.url];
  late final List<TextEditingController> _links = [
    for (final u in (_prevLinks.isEmpty ? const [''] : _prevLinks)) TextEditingController(text: u),
  ];
  int? _errIndex;
  ServiceImage? _image;
  bool _removeImage = false;
  bool _busy = false;
  bool _picking = false;
  String? _err;

  bool get _isNew => widget.service == null;

  @override
  void dispose() {
    _name.dispose();
    for (final c in _links) {
      c.dispose();
    }
    super.dispose();
  }

  List<String> get _filled => [for (final c in _links) if (c.text.trim().isNotEmpty) c.text.trim()];

  void _addLink() {
    if (_links.length >= PortalServicesApi.linksMax) return;
    setState(() => _links.add(TextEditingController()));
  }

  void _removeLink(int i) {
    setState(() {
      if (_links.length > 1) {
        _links.removeAt(i).dispose();
      } else {
        _links.first.clear();
      }
      _errIndex = null;
    });
  }

  Future<void> _pick() async {
    setState(() {
      _picking = true;
      _err = null;
    });
    try {
      final im = await widget.picker();
      if (!mounted) return;
      if (im != null) {
        setState(() {
          _image = im;
          _removeImage = false;
        });
      }
    } on ServiceImageError catch (e) {
      if (mounted) setState(() => _err = e.message);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _save() async {
    final bad = validateService(_name.text, [for (final c in _links) c.text]);
    if (bad != null) {
      return setState(() {
        _err = bad.message;
        _errIndex = bad.index;
      });
    }
    setState(() {
      _busy = true;
      _err = null;
      _errIndex = null;
    });
    final s = widget.service;
    final sent = _filled;
    // رقم كلّ رابطٍ مرسَل ⇒ حقله (الفارغ لا يُرسل) — لتلوين ما رفضه الخادم
    final fieldOf = [for (final (i, c) in _links.indexed) if (c.text.trim().isNotEmpty) i];
    final ServiceWrite r;
    if (s == null) {
      r = await PortalServicesApi.create(name: _name.text, links: sent, image: _image);
    } else {
      final name = _name.text.trim() != s.name ? _name.text : null;
      final links = sent.join('\n') != _prevLinks.join('\n') ? sent : null;
      if (name == null && links == null && _image == null && !_removeImage) {
        if (mounted) Navigator.of(context).pop(false);
        return;
      }
      r = await PortalServicesApi.update(s.id, name: name, links: links, image: _image, removeImage: _removeImage);
    }
    if (!mounted) return;
    if (r.ok) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      final idx = r.index;
      _errIndex = idx != null && idx >= 0 && idx < fieldOf.length ? fieldOf[idx] : null;
      _err = r.denied
          ? tl('ليس لديك صلاحيّة لتغيير هذا الإعداد — اطلب صلاحيّة «تعديل إعدادات النظام» من مديرك')
          : (r.message ?? tl('تعذّر الحفظ — حاول مرّة ثانية'));
    });
  }

  Future<void> _delete() async {
    final s = widget.service;
    if (s == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tl('حذف الخدمة؟')),
        content: Text(tl('«{0}» تُحذف عند كلّ مشتركيك.', [s.name])),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(tl('تراجع'))),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tl('حذف نهائياً'), style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final r = await PortalServicesApi.remove(s.id);
    if (!mounted) return;
    if (r.ok) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _err = r.message ?? tl('تعذّر الحذف — حاول مرّة ثانية');
    });
  }

  InputDecoration _dec(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: AppType.subtitle(color: AppColors.textMid.withValues(alpha: 0.5)),
        filled: true,
        fillColor: AppColors.surfaceInput,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.sm),
          borderSide: BorderSide(color: AppColors.textMid.withValues(alpha: 0.2)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.sm),
          borderSide: BorderSide(color: AppColors.textMid.withValues(alpha: 0.2)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.sm),
          borderSide: BorderSide(color: AppColors.brand),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = widget.service;
    final showUrl = !_removeImage && _image == null ? s?.image : null;
    final hasImage = _image != null || showUrl != null;
    final label = Text(tl('اسم الخدمة'), style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 11));
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.layoutGrid300,
        title: _isNew ? tl('خدمة جديدة') : tl('تعديل الخدمة'),
        subtitle: tl('تظهر لمشتركيك بصورتها واسمها، وتفتح لكلّ مشتركٍ رابط جهازه بنقرة'),
        onClose: _busy ? () {} : () => Navigator.of(context).pop(false),
      ),
      footer: SheetFooterBar(
        label: _isNew ? tl('إضافة') : tl('حفظ'),
        icon: _isNew ? LucideIcons.plus300 : LucideIcons.save300,
        busy: _busy,
        onPressed: _picking ? null : _save,
        leading: _isNew
            ? null
            : SheetFooterIconButton(icon: LucideIcons.trash2300, color: AppColors.error, onTap: _busy ? null : _delete),
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: Sp.lg),
          Flexible(
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  hasImage
                      ? _ServiceIcon(
                          name: _name.text,
                          initial: '',
                          url: showUrl,
                          bytes: _image?.bytes,
                          size: 64,
                        )
                      : Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(R.lg),
                            border: Border.all(color: AppColors.textMid.withValues(alpha: 0.35)),
                          ),
                          child: Icon(LucideIcons.imagePlus300, color: AppColors.textMid),
                        ),
                  const SizedBox(width: Sp.md),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Wrap(spacing: Sp.sm, runSpacing: Sp.xs, children: [
                        OutlinedButton.icon(
                          onPressed: _busy || _picking ? null : _pick,
                          icon: _picking
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(LucideIcons.imagePlus300, size: 16),
                          label: Text(hasImage ? tl('تغيير الصورة') : tl('اختيار صورة')),
                        ),
                        if (hasImage)
                          TextButton.icon(
                            onPressed: _busy
                                ? null
                                : () => setState(() {
                                      _image = null;
                                      _removeImage = true;
                                    }),
                            icon: const Icon(LucideIcons.x300, size: 16),
                            label: Text(tl('إزالة')),
                          ),
                      ]),
                      const SizedBox(height: 4),
                      Text(
                        _image != null
                            ? tl('بعد الضغط: {0} ك.ب — مربّع {1} بكسل', [(_image!.bytes.length / 1024).ceil(), serviceIconSide])
                            : tl('تنضغط تلقائيّاً لمربّعٍ صغير (اختياريّة)'),
                        style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 11.5),
                      ),
                    ]),
                  ),
                ]),
                const SizedBox(height: Sp.lg),
                label,
                const SizedBox(height: 4),
                TextField(
                  controller: _name,
                  maxLength: PortalServicesApi.nameMax + 10,
                  style: AppType.subtitle(color: AppColors.textHi),
                  decoration: _dec(tl('مثلاً: تطبيق الأفلام')).copyWith(counterText: ''),
                ),
                const SizedBox(height: Sp.md),
                Text(tl('الروابط'), style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 11)),
                const SizedBox(height: 4),
                for (final (i, c) in _links.indexed) ...[
                  Row(children: [
                    // أيقونة النوع تتبع ما يُكتب
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: c,
                      builder: (_, v, __) {
                        final kind = linkKindOf(v.text);
                        return Tooltip(
                          message: v.text.trim().isEmpty ? '' : kind.label,
                          child: Container(
                            key: ValueKey('svc-link-kind-$i'),
                            width: 40,
                            height: 40,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: AppColors.surfaceInput, borderRadius: BorderRadius.circular(R.sm)),
                            child: Icon(serviceLinkIcon(kind), size: 18, color: AppColors.textMid),
                          ),
                        );
                      },
                    ),
                    const SizedBox(width: Sp.sm),
                    Expanded(
                      child: TextField(
                        key: ValueKey('svc-link-$i'),
                        controller: c,
                        keyboardType: TextInputType.url,
                        textDirection: TextDirection.ltr,
                        autocorrect: false,
                        enableSuggestions: false,
                        style: AppType.subtitle(color: AppColors.textHi),
                        onChanged: (_) {
                          if (_errIndex == i) setState(() => _errIndex = null);
                        },
                        decoration: _dec(i == 0 ? 'https://play.google.com/store/apps/details?id=…' : 'https://apps.apple.com/…').copyWith(
                          enabledBorder: _errIndex == i
                              ? OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(R.sm),
                                  borderSide: BorderSide(color: AppColors.error),
                                )
                              : null,
                        ),
                      ),
                    ),
                    if (_links.length > 1 || c.text.trim().isNotEmpty)
                      IconButton(
                        key: ValueKey('svc-link-remove-$i'),
                        tooltip: tl('حذف الرابط'),
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(LucideIcons.x300, size: 18),
                        onPressed: _busy ? null : () => _removeLink(i),
                      ),
                  ]),
                  const SizedBox(height: Sp.sm),
                ],
                if (_links.length < PortalServicesApi.linksMax)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      key: const ValueKey('svc-link-add'),
                      onPressed: _busy ? null : _addLink,
                      icon: const Icon(LucideIcons.plus300, size: 16),
                      label: Text(tl('إضافة رابط  {0}/{1}', [_links.length, PortalServicesApi.linksMax])),
                    ),
                  ),
                Text(
                  tl('الصق رابط سوق بلاي، وآب ستور، والموقع (أو قناةً وصفحة) — يُعرف نوع كلّ رابطٍ تلقائيّاً، ويُفتح للمشترك رابط جهازه بنقرة'),
                  style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 11.5),
                ),
                if (_err != null) ...[
                  const SizedBox(height: Sp.md),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(Sp.sm),
                    decoration: BoxDecoration(
                      color: AppColors.dangerSoftBg,
                      borderRadius: BorderRadius.circular(R.sm),
                    ),
                    child: Text(_err!, style: AppType.subtitle(color: AppColors.error)),
                  ),
                ],
                const SizedBox(height: Sp.md),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}
