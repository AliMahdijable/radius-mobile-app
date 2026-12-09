import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

import '../../../api/portal_office_api.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../subscribers/sheets/location_picker_screen.dart';
import 'office_image.dart';

/// «موقع المكتب» (١٠ ديسمبر ٢٠٢٦ — المالك: «… يحدد نقطه ع كوكل ماب او يكتب احداثيات او شي ثاني … وخلي زر تحديد موقعي يعني ان
/// كان هو داخل شركه وضيف ع الاقل ٣ صور للمكتب … ع ان تنضغط لاقل حجم»): قسمٌ تحت «معلومات الشركة» لمن فُتح له المفتاح portal_office
/// (GET /api/v2/portal/office ⇒ enabled). النقطة: «على الخريطة» (شاشة اختيار الموقع بدبّوسها الثابت + قمرٍ صناعيّ)، أو «موقعي
/// الحالي» (داخل المكتب)، أو لصق رابط/إحداثيات («قراءة» — الخادم يفكّ حتى رابط «مشاركة» القصير بكوكل ماب). الحفظ يرسم صورة الخريطة
/// المصغّرة للمشترك. الصور (حتى ٦) تُضغط وتُرفع فور اختيارها؛ «الغلاف» أوّلها.

typedef OfficeLocator = Future<({LatLng? point, double? accuracy, String? error})> Function();

/// موقع الجهاز الآن (الوكيل داخل مكتبه) — أو سببٌ مفهوم لتعذّره.
Future<({LatLng? point, double? accuracy, String? error})> officeCurrentPosition() async {
  try {
    if (!await Geolocator.isLocationServiceEnabled()) {
      return (point: null, accuracy: null, error: tl('خدمة الموقع مغلقة في الجهاز — شغّلها من الإعدادات.'));
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    if (perm == LocationPermission.denied) {
      return (point: null, accuracy: null, error: tl('لم يُسمح بالوصول للموقع — حدّده على الخريطة بدلها.'));
    }
    if (perm == LocationPermission.deniedForever) {
      return (point: null, accuracy: null, error: tl('الإذن مرفوض دائماً — فعّله من إعدادات الجهاز أو حدّده على الخريطة.'));
    }
    final pos = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)),
    );
    return (point: LatLng(pos.latitude, pos.longitude), accuracy: pos.accuracy, error: null);
  } catch (_) {
    return (point: null, accuracy: null, error: tl('تعذّر تحديد موقعك الآن — حاول مرّةً أخرى أو حدّده على الخريطة.'));
  }
}

String officeCoord(double v) {
  final s = ((v * 1e6).round() / 1e6).toStringAsFixed(6);
  return s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

class OfficeSection extends StatefulWidget {
  const OfficeSection({
    super.key,
    this.photoPicker = pickOfficePhotos,
    this.mapRenderer = renderOfficeMapImage,
    this.locator = officeCurrentPosition,
    this.liveMap = true,
  });

  final OfficePhotoPicker photoPicker;
  final OfficeMapRenderer mapRenderer;
  final OfficeLocator locator;

  /// خريطةٌ حيّة للنقطة قبل حفظها (الاختبارات بلا شبكة ⇒ false).
  final bool liveMap;

  @override
  State<OfficeSection> createState() => _OfficeSectionState();
}

class _OfficeSectionState extends State<OfficeSection> {
  bool _loading = true;
  OfficeLoad _state = OfficeLoad.failed;
  Office _office = Office.empty;
  OfficeLimits _limits = const OfficeLimits();
  LatLng? _point;
  bool _dirty = false;
  bool _saving = false;
  bool _locating = false;
  bool _reading = false;
  String? _readNote;
  double? _accuracy;
  int _uploading = 0;
  int? _busyPhoto;
  final _address = TextEditingController();
  final _paste = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _address.dispose();
    _paste.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final r = await PortalOfficeApi.load();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _state = r.state;
      _limits = r.limits;
      _apply(r.office);
    });
  }

  void _apply(Office o) {
    _office = o;
    _point = o.hasLocation ? LatLng(o.lat!, o.lng!) : null;
    _address.text = o.address ?? '';
    _dirty = false;
    _accuracy = null;
  }

  void _snack(String text, {bool ok = true}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(text),
      backgroundColor: ok ? AppColors.brand : AppColors.error,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 4),
    ));
  }

  void _setPoint(LatLng p, {double? accuracy}) => setState(() {
        _point = p;
        _dirty = true;
        _accuracy = accuracy;
      });

  Future<void> _pickOnMap() async {
    final picked = await showLocationPickerScreen(
      context,
      initial: _point,
      title: tl('موقع المكتب'),
      hint: tl('حرّك الخريطة حتى يقع الدبّوس على باب مكتبك'),
      satellite: true,
    );
    if (picked != null && mounted) _setPoint(picked);
  }

  Future<void> _locate() async {
    if (_locating) return;
    setState(() => _locating = true);
    final r = await widget.locator();
    if (!mounted) return;
    setState(() => _locating = false);
    if (r.point != null) {
      _setPoint(r.point!, accuracy: r.accuracy);
    } else {
      _snack(r.error ?? tl('تعذّر تحديد موقعك الآن — حاول مرّةً أخرى أو حدّده على الخريطة.'), ok: false);
    }
  }

  Future<void> _read() async {
    final text = _paste.text.trim();
    if (text.isEmpty || _reading) return;
    setState(() {
      _reading = true;
      _readNote = null;
    });
    final r = await PortalOfficeApi.resolve(text);
    if (!mounted) return;
    setState(() {
      _reading = false;
      if (r.found) {
        _point = LatLng(r.lat!, r.lng!);
        _dirty = true;
        _accuracy = null;
        _paste.clear();
        _readNote = r.source == 'search' ? tl('وجدنا المكان باسمه — تأكّد أنّ الدبّوس على مكتبك') : null;
      } else {
        _readNote = r.message ?? tl('تعذّرت قراءة الرابط — تحقّق من الاتّصال وحاول مرّةً أخرى');
      }
    });
  }

  Future<void> _save() async {
    final p = _point;
    if (p == null || _saving) return;
    setState(() => _saving = true);
    final map = await widget.mapRenderer(p.latitude, p.longitude);
    final r = await PortalOfficeApi.save(lat: p.latitude, lng: p.longitude, address: _address.text, mapImage: map);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (r.ok && r.office != null) _apply(r.office!);
    });
    if (r.ok) {
      _snack(map == null ? tl('تمّ حفظ الموقع (بدون صورة الخريطة — احفظ مرّةً ثانية لاحقاً)') : tl('تمّ حفظ موقع المكتب'));
    } else {
      _snack(r.message ?? tl('تعذّر الحفظ — حاول مرّةً أخرى'), ok: false);
    }
  }

  Future<bool> _confirm(String title, String body, String yes) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 15)),
        content: Text(body, style: AppType.subtitle(color: AppColors.textMid)),
        actions: [
          TextButton(onPressed: () => Navigator.of(c).pop(false), child: Text(tl('إلغاء'))),
          TextButton(
            onPressed: () => Navigator.of(c).pop(true),
            child: Text(yes, style: TextStyle(color: AppColors.error, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _clear() async {
    if (!await _confirm(tl('حذف موقع المكتب؟'), tl('النقطة ووصف المكان يُحذفان — صور المكتب تبقى.'), tl('حذف'))) return;
    setState(() => _saving = true);
    final r = await PortalOfficeApi.clear();
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (r.ok && r.office != null) _apply(r.office!);
    });
    _snack(r.ok ? tl('حُذف موقع المكتب') : (r.message ?? tl('تعذّر الحذف')), ok: r.ok);
  }

  int get _room => (_limits.photosMax - _office.photos.length).clamp(0, _limits.photosMax);

  Future<void> _addPhotos() async {
    final room = _room - _uploading;
    if (room <= 0) return;
    final picked = await widget.photoPicker(room);
    if (!mounted || picked.isEmpty) return;
    var done = 0;
    for (final (photo, err) in picked) {
      if (photo == null) {
        _snack(err == 'small' ? tl('الصورة صغيرة جدّاً — اختر صورةً أوضح') : tl('تعذّرت قراءة الصورة — اختر صورةً أخرى'), ok: false);
        continue;
      }
      setState(() => _uploading++);
      final r = await PortalOfficeApi.addPhoto(photo.image, photo.thumb);
      if (!mounted) return;
      setState(() {
        _uploading--;
        if (r.ok && r.office != null) {
          _office = Office(
              lat: _office.lat, lng: _office.lng, address: _office.address, mapUrl: _office.mapUrl, photos: r.office!.photos);
        }
      });
      if (r.ok) {
        done++;
      } else {
        _snack(r.message ?? tl('تعذّر رفع الصورة'), ok: false);
        break;
      }
    }
    if (done > 0) _snack(done == 1 ? tl('أُضيفت الصورة') : tl('أُضيفت {0} صور', ['$done']));
  }

  void _photosFrom(OfficeWrite r, String fail) {
    if (r.ok && r.office != null) {
      setState(() => _office = Office(
          lat: _office.lat, lng: _office.lng, address: _office.address, mapUrl: _office.mapUrl, photos: r.office!.photos));
    } else {
      _snack(r.message ?? fail, ok: false);
    }
  }

  Future<void> _removePhoto(int id) async {
    if (!await _confirm(tl('حذف الصورة؟'), tl('تنحذف من صور المكتب عند مشتركيك.'), tl('حذف'))) return;
    setState(() => _busyPhoto = id);
    final r = await PortalOfficeApi.removePhoto(id);
    if (!mounted) return;
    setState(() => _busyPhoto = null);
    _photosFrom(r, tl('تعذّر الحذف'));
  }

  Future<void> _makeFirst(int id) async {
    setState(() => _busyPhoto = id);
    final r = await PortalOfficeApi.order([id, for (final p in _office.photos) if (p.id != id) p.id]);
    if (!mounted) return;
    setState(() => _busyPhoto = null);
    _photosFrom(r, tl('تعذّر تغيير الترتيب'));
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (_loading || _state == OfficeLoad.off || _state == OfficeLoad.denied) return const SizedBox.shrink();
    if (_state != OfficeLoad.ok) {
      return Padding(
        padding: const EdgeInsets.only(top: Sp.lg),
        child: Row(children: [
          Icon(LucideIcons.mapPinOff300, size: 15, color: AppColors.textMid),
          const SizedBox(width: Sp.xs),
          Expanded(
            child: Text(
              _state == OfficeLoad.unavailable ? tl('موقع المكتب غير جاهز بعد — حاول لاحقاً') : tl('تعذّر جلب موقع المكتب'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 12.5),
            ),
          ),
          if (_state == OfficeLoad.failed)
            TextButton(
              onPressed: () {
                setState(() => _loading = true);
                _load();
              },
              child: Text(tl('إعادة المحاولة')),
            ),
        ]),
      );
    }
    final saved = _office.hasLocation;
    return Column(
      key: const ValueKey('office-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: Sp.lg),
        Row(children: [
          Icon(LucideIcons.mapPin300, size: 14, color: AppColors.brand),
          const SizedBox(width: Sp.xs),
          Text(tl('موقع المكتب'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 12.5)),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              saved ? tl('يظهر لمشتركيك مع كوكل ماب وويز') : tl('لم يُحدَّد بعد'),
              textAlign: TextAlign.end,
              maxLines: 2,
              style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 10.5, height: 1.4),
            ),
          ),
        ]),
        const SizedBox(height: Sp.sm),
        Container(
          padding: const EdgeInsets.all(Sp.md),
          decoration: Look.decor(BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: AppColors.border),
          )),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _preview(),
              if (_point != null) ...[
                const SizedBox(height: Sp.sm),
                Row(children: [
                  Expanded(
                    child: Text(
                      _accuracy != null && _dirty ? tl('النقطة · دقّة موقعك ± {0} م', ['${_accuracy!.round()}']) : tl('النقطة'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 11),
                    ),
                  ),
                  Text(
                    '${officeCoord(_point!.latitude)}, ${officeCoord(_point!.longitude)}',
                    textDirection: TextDirection.ltr,
                    style: AppType.subtitle(color: AppColors.textHi).copyWith(fontSize: 11.5, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ]),
              ],
              const SizedBox(height: Sp.md),
              Row(children: [
                Expanded(
                  child: _outline(
                    key: const ValueKey('office-map'),
                    icon: LucideIcons.map300,
                    label: tl('على الخريطة'),
                    onTap: _pickOnMap,
                  ),
                ),
                const SizedBox(width: Sp.sm),
                Expanded(
                  child: _outline(
                    key: const ValueKey('office-locate'),
                    icon: LucideIcons.locateFixed300,
                    label: tl('موقعي الحالي'),
                    busy: _locating,
                    onTap: _locate,
                  ),
                ),
              ]),
              const SizedBox(height: Sp.xs),
              Text(
                tl('إذا كنت داخل المكتب اضغط «موقعي الحالي» — أو حدّده على الخريطة'),
                style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 10.5, height: 1.5),
              ),
              const SizedBox(height: Sp.md),
              Text(tl('الصق رابط الموقع أو اكتب الإحداثيات'),
                  style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 11)),
              const SizedBox(height: 4),
              Row(children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('office-paste'),
                    controller: _paste,
                    textDirection: TextDirection.ltr,
                    maxLength: 600,
                    style: AppType.subtitle(color: AppColors.textHi).copyWith(fontSize: 12.5),
                    onSubmitted: (_) => _read(),
                    onChanged: (_) {
                      if (_readNote != null) setState(() => _readNote = null);
                    },
                    decoration: _input('maps.app.goo.gl/…'),
                  ),
                ),
                const SizedBox(width: Sp.sm),
                _outline(
                  key: const ValueKey('office-read'),
                  icon: LucideIcons.clipboardPaste300,
                  label: tl('قراءة'),
                  busy: _reading,
                  onTap: _read,
                  compact: true,
                ),
              ]),
              const SizedBox(height: 4),
              Text(
                _readNote ?? tl('من كوكل ماب: «مشاركة» ثمّ «نسخ الرابط» والصقه هنا'),
                key: const ValueKey('office-read-note'),
                style: AppType.subtitle(color: _readNote != null ? AppColors.error : AppColors.textMid)
                    .copyWith(fontSize: 10.5, height: 1.5),
              ),
              const SizedBox(height: Sp.md),
              Text(tl('وصف المكان (اختياري)'), style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 11)),
              const SizedBox(height: 4),
              TextField(
                key: const ValueKey('office-address'),
                controller: _address,
                maxLength: _limits.addressMax,
                style: AppType.subtitle(color: AppColors.textHi),
                onChanged: (_) {
                  if (!_dirty) setState(() => _dirty = true);
                },
                decoration: _input(tl('مثلاً: قرب جامع الرحمن — مقابل المدرسة')),
              ),
              const SizedBox(height: Sp.md),
              Row(children: [
                Expanded(
                  child: SizedBox(
                    height: 46,
                    child: FilledButton.icon(
                      key: const ValueKey('office-save'),
                      onPressed: _point != null && _dirty && !_saving ? _save : null,
                      icon: _saving
                          ? const SizedBox(
                              width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onBrand))
                          : const Icon(LucideIcons.check300, size: 16),
                      label: FittedBox(fit: BoxFit.scaleDown, child: Text(tl('حفظ الموقع'))),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.brand,
                        foregroundColor: AppColors.onBrand,
                        textStyle: AppType.button(),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md)),
                      ),
                    ),
                  ),
                ),
                if (saved) ...[
                  const SizedBox(width: Sp.sm),
                  TextButton.icon(
                    key: const ValueKey('office-clear'),
                    onPressed: _saving ? null : _clear,
                    icon: Icon(LucideIcons.trash2300, size: 15, color: AppColors.error),
                    label: Text(tl('حذف الموقع'), style: AppType.button(color: AppColors.error)),
                  ),
                ],
              ]),
              const SizedBox(height: Sp.lg),
              Divider(height: 1, color: AppColors.border),
              const SizedBox(height: Sp.md),
              _photos(),
            ],
          ),
        ),
      ],
    );
  }

  InputDecoration _input(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: AppType.subtitle(color: AppColors.textMid.withValues(alpha: 0.5)).copyWith(fontSize: 12.5),
        filled: true,
        fillColor: AppColors.surfaceInput,
        isDense: true,
        counterText: '',
        contentPadding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.md),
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

  Widget _outline({Key? key, required IconData icon, required String label, required VoidCallback onTap, bool busy = false, bool compact = false}) {
    return SizedBox(
      height: 44,
      child: OutlinedButton(
        key: key,
        onPressed: busy ? null : onTap,
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.textHi,
          side: BorderSide(color: AppColors.border),
          padding: EdgeInsets.symmetric(horizontal: compact ? Sp.md : Sp.sm),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.sm)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          busy
              ? SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.brand))
              : Icon(icon, size: 15, color: AppColors.brand),
          const SizedBox(width: 6),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(label, maxLines: 1, style: AppType.button(color: AppColors.textHi).copyWith(fontSize: 12.5)),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _preview() {
    final p = _point;
    final savedHere = p != null && _office.hasLocation && !_dirty && _office.mapUrl != null;
    Widget body;
    if (p == null) {
      body = Container(
        color: AppColors.surfaceInput,
        alignment: Alignment.center,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(LucideIcons.mapPinPlus300, size: 26, color: AppColors.textMid),
          const SizedBox(height: Sp.xs),
          Text(tl('اضغط لتحديد موقع مكتبك'), style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 12.5)),
        ]),
      );
    } else if (savedHere) {
      body = Image.network(_office.mapUrl!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(color: AppColors.surfaceInput));
    } else if (widget.liveMap) {
      body = IgnorePointer(
        child: FlutterMap(
          key: ValueKey('office-live-${p.latitude}-${p.longitude}'),
          options: MapOptions(
            initialCenter: p,
            initialZoom: 16.5,
            interactionOptions: const InteractionOptions(flags: InteractiveFlag.none),
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.mysvcs.radMysvcs',
              maxZoom: 19,
            ),
          ],
        ),
      );
    } else {
      body = Container(color: AppColors.surfaceInput);
    }
    return Semantics(
      button: true,
      label: tl('حدّد موقع المكتب على الخريطة'),
      child: GestureDetector(
        key: const ValueKey('office-preview'),
        onTap: _pickOnMap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(R.sm),
          child: AspectRatio(
            aspectRatio: 9 / 4,
            child: Stack(fit: StackFit.expand, children: [
              body,
              if (p != null)
                const IgnorePointer(
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.only(bottom: 30),
                      child: _OfficePin(),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _photos() {
    final photos = _office.photos;
    final max = _limits.photosMax;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Text(tl('صور المكتب'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 12.5)),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Text(
            tl('{0} من {1} · تُضغط تلقائيّاً · الأولى غلاف', ['${photos.length}', '$max']),
            textAlign: TextAlign.end,
            maxLines: 2,
            style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 10.5, height: 1.4),
          ),
        ),
      ]),
      const SizedBox(height: Sp.sm),
      LayoutBuilder(builder: (context, c) {
        const gap = Sp.sm;
        final side = ((c.maxWidth - gap * 2) / 3).floorToDouble();
        final tiles = <Widget>[
          for (var i = 0; i < photos.length; i++) _photoTile(photos[i], i == 0, side),
          for (var i = 0; i < _uploading && photos.length + i < max; i++)
            SizedBox(
              width: side,
              height: side,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.surfaceInput,
                  borderRadius: BorderRadius.circular(R.sm),
                ),
                child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.brand))),
              ),
            ),
          if (photos.length + _uploading < max)
            SizedBox(
              width: side,
              height: side,
              child: Material(
                color: AppColors.surfaceInput,
                borderRadius: BorderRadius.circular(R.sm),
                child: InkWell(
                  key: const ValueKey('office-add-photo'),
                  borderRadius: BorderRadius.circular(R.sm),
                  onTap: _addPhotos,
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(LucideIcons.imagePlus300, size: 22, color: AppColors.textMid),
                    const SizedBox(height: 4),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(tl('إضافة صورة'), style: AppType.subtitle(color: AppColors.textMid).copyWith(fontSize: 11.5)),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
        ];
        return Wrap(spacing: gap, runSpacing: gap, children: tiles);
      }),
    ]);
  }

  Widget _photoTile(OfficePhoto p, bool cover, double side) {
    final busy = _busyPhoto == p.id;
    Widget chip({required Widget child, VoidCallback? onTap, String? tooltip, Key? key}) => Material(
          color: AppColors.surface.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(R.sm),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(R.sm),
            onTap: _busyPhoto == null ? onTap : null,
            child: Tooltip(
              message: tooltip ?? '',
              child: Padding(padding: const EdgeInsets.all(6), child: child),
            ),
          ),
        );
    return SizedBox(
      key: ValueKey('office-photo-${p.id}'),
      width: side,
      height: side,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(R.sm),
        child: Stack(fit: StackFit.expand, children: [
          Image.network(p.thumb, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(color: AppColors.surfaceInput)),
          PositionedDirectional(
            top: 4,
            start: 4,
            child: cover
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.surface.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(R.sm),
                    ),
                    child: Text(tl('الغلاف'), style: AppType.subtitle(color: AppColors.textHi).copyWith(fontSize: 10.5)),
                  )
                : chip(
                    key: ValueKey('office-first-${p.id}'),
                    tooltip: tl('اجعلها الأولى'),
                    onTap: () => _makeFirst(p.id),
                    child: Icon(LucideIcons.star300, size: 14, color: AppColors.textHi),
                  ),
          ),
          PositionedDirectional(
            top: 4,
            end: 4,
            child: chip(
              key: ValueKey('office-remove-${p.id}'),
              tooltip: tl('حذف الصورة'),
              onTap: () => _removePhoto(p.id),
              child: busy
                  ? SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.error))
                  : Icon(LucideIcons.x300, size: 14, color: AppColors.error),
            ),
          ),
        ]),
      ),
    );
  }
}

class _OfficePin extends StatelessWidget {
  const _OfficePin();
  @override
  Widget build(BuildContext context) => Icon(LucideIcons.mapPin300, size: 34, color: AppColors.brand);
}
