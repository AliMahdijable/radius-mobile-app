import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/national_map_api.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../models/subscriber.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../subscribers/subscriber_detail_screen.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «خريطة المشتركين» للمشروع الوطنيّ في التطبيق (٢ نوفمبر — نسخة الموقع `pages/ftth/WataniMap.tsx`؛ المالك: «توزيع المشتركين
/// بمخطط جميل على الزونات ثم على الفاتات»، ثمّ «نمط الارضي… نسخ الاحداثيات او ارساله كرابط… البحث… ابحث ع اسمه مشترك او زون او
/// فاته مجاي يظهر»): «المخطّط» (الزونات ← الفاتات ← المشتركون بحالاتهم ومنافذهم) و«الخريطة» (مواقع الزونات والفاتات المستوردة من
/// KML في الموقع، بالخريطة أو القمر الصناعيّ، وبطاقة الموقع: نسخٌ وإرسالٌ وفتح)، وبحثٌ واحدٌ يجد المشترك والزون والفات.

class NationalMapScreen extends StatefulWidget {
  const NationalMapScreen({super.key});

  /// للاختبار: بلا بلاطات الخريطة (لا شبكة في الاختبارات).
  @visibleForTesting
  static bool debugNoTiles = false;

  @override
  State<NationalMapScreen> createState() => _NationalMapScreenState();
}

/// الاسم بلا تشكيلٍ ولا همزاتٍ مختلفة، صغيراً — للبحث (كالموقع fold).
String _fold(String s) => s
    .toLowerCase()
    .replaceAll(RegExp('[ً-ٰٟـ]'), '')
    .replaceAll(RegExp('[أإآ]'), 'ا')
    .replaceAll('ى', 'ي')
    .replaceAll('ة', 'ه')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

class _NationalMapScreenState extends State<NationalMapScreen> {
  bool _loading = true;
  String? _err;
  bool _off = false;
  List<MapRow> _rows = const [];
  Map<String, MapFatInfo>? _items;
  bool _warming = false;
  int _known = 0;
  int _total = 0;
  List<GeoPlace> _gZones = const [];
  List<GeoPlace> _gFats = const [];
  String? _geoErr;
  ({List<MapZone> zones, MapCounts totals, int fatCount})? _tree;
  Timer? _poll;
  int _polls = 0;

  int _tab = 0;
  final _q = TextEditingController();
  String? _openZone;
  bool _sat = false;
  final _map = MapController();
  // ٣ نوفمبر (المالك عن تطبيق ويندوز: «البحث والمعلومات مو واضحة، من تبحث على مشترك يخرج من الخريطة»): البحث في تبويب
  // «الخريطة» يبقى عليها — نتائجه فوقها، والاختيار يحرّك الخريطة إلى المكان ويُبرزه ويفتح بطاقته (لا انتقالٌ لتبويبٍ آخر).
  String? _focusRef;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _poll?.cancel();
    setState(() {
      _loading = true;
      _err = null;
    });
    final res = await Future.wait([NationalMapApi.rows(), NationalMapApi.fatMap(), NationalMapApi.geo()]);
    if (!mounted) return;
    final rows = res[0] as NationalMapResult<List<MapRow>>;
    final fat = res[1] as NationalMapResult<({Map<String, MapFatInfo> items, bool warming, int known, int total})>;
    final geo = res[2] as NationalMapResult<({List<GeoPlace> zones, List<GeoPlace> fats})>;
    setState(() {
      _loading = false;
      if (!rows.ok) {
        _err = rows.error;
        _off = rows.off;
        return;
      }
      if (!fat.ok && fat.off) {
        _err = fat.error;
        _off = true;
        return;
      }
      _rows = rows.data!;
      _items = fat.ok ? fat.data!.items : null;
      _warming = fat.ok && fat.data!.warming;
      _known = fat.ok ? fat.data!.known : 0;
      _total = fat.ok ? fat.data!.total : 0;
      _gZones = geo.ok ? geo.data!.zones : const [];
      _gFats = geo.ok ? geo.data!.fats : const [];
      _geoErr = geo.ok ? null : geo.error;
      _tree = buildNationalMap(_rows, _items);
    });
    _schedule();
  }

  /// الفاتات ما زالت تُجمع بالخادم ⇒ تُسأل وحدها كلّ ٨ث (حتى دقيقتين).
  void _schedule() {
    if (!_warming || _polls >= 15) return;
    _poll = Timer(const Duration(seconds: 8), () async {
      _polls++;
      final fat = await NationalMapApi.fatMap();
      if (!mounted || !fat.ok) return;
      setState(() {
        _items = fat.data!.items;
        _warming = fat.data!.warming;
        _known = fat.data!.known;
        _total = fat.data!.total;
        _tree = buildNationalMap(_rows, _items);
      });
      _schedule();
    });
  }

  /* ───────── المساعدات ───────── */

  static Color _statusColor(String s) => switch (s) {
        'expired' => AppColors.error,
        'suspended' => AppColors.warning,
        _ => AppColors.success,
      };
  static String _statusLabel(String s) => switch (s) {
        'expired' => tl('منتهٍ'),
        'suspended' => tl('موقوف'),
        _ => tl('فعّال'),
      };

  /// مكان الفات على الخريطة (مرجعه «FAT7-FBG2251»).
  GeoPlace? _fatPlace(MapFat f, MapZone z) {
    if (f.kind != MapFatKind.fat) return null;
    final ref = geoFatRef(f.name, f.fdt ?? z.name);
    if (ref == null) return null;
    for (final g in _gFats) {
      if (g.ref.toUpperCase() == ref.toUpperCase() && g.hasPoint) return g;
    }
    return null;
  }

  GeoPlace? _zonePlace(MapZone z) {
    final code = geoZoneCode(z.name) ?? geoZoneCode(z.key);
    if (code == null) return null;
    for (final g in _gZones) {
      if (g.ref.toUpperCase() == code && (g.hasPoint || g.polygon.isNotEmpty)) return g;
    }
    return null;
  }

  LatLng? _center(GeoPlace g) {
    if (g.hasPoint) return LatLng(g.lat!, g.lng!);
    if (g.polygon.isEmpty) return null;
    final lat = g.polygon.map((p) => p[0]).reduce((a, b) => a + b) / g.polygon.length;
    final lng = g.polygon.map((p) => p[1]).reduce((a, b) => a + b) / g.polygon.length;
    return LatLng(lat, lng);
  }

  void _openSub(MapRow r) {
    final sub = Subscriber.fromJson(r.raw);
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SubscriberDetailScreen(sub: sub)));
  }

  void _clearSearch() {
    _q.clear();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  /// تحريك الخريطة بأمان (قد لا تكون مرسومةً — تبويب «المخطّط»).
  void _flyTo(LatLng p, double zoom) {
    try {
      _map.move(p, zoom);
    } catch (_) {}
  }

  void _zoomBy(double d) {
    try {
      final c = _map.camera;
      _map.move(c.center, (c.zoom + d).clamp(3.0, 20.0));
    } catch (_) {}
  }

  void _fitAll(List<LatLng> pts) {
    if (pts.isEmpty) return;
    try {
      if (pts.length == 1) {
        _map.move(pts.first, 16);
      } else {
        _map.fitCamera(CameraFit.bounds(bounds: LatLngBounds.fromPoints(pts), padding: const EdgeInsets.all(48)));
      }
    } catch (_) {}
    setState(() => _focusRef = null);
  }

  /// الفات (ومعه زونه) بمرجع موقعه «FAT7-FBG2251» — لعلامة الخريطة.
  ({MapFat f, MapZone z})? _fatOfRef(String ref) {
    final t = _tree;
    if (t == null) return null;
    final want = ref.toUpperCase();
    for (final z in t.zones) {
      for (final f in z.fats) {
        if (f.kind != MapFatKind.fat) continue;
        final r = geoFatRef(f.name, f.fdt ?? z.name);
        if (r != null && r.toUpperCase() == want) return (f: f, z: z);
      }
    }
    return null;
  }

  MapZone? _zoneOfCode(String code) {
    final t = _tree;
    if (t == null) return null;
    final want = code.toUpperCase();
    for (final z in t.zones) {
      final c = geoZoneCode(z.name) ?? geoZoneCode(z.key);
      if (c != null && c.toUpperCase() == want) return z;
    }
    return null;
  }

  void _pickZone(MapZone z) {
    final g = _zonePlace(z);
    final c = g == null ? null : _center(g);
    _clearSearch();
    setState(() => _focusRef = g?.ref.toUpperCase());
    if (c != null) _flyTo(c, 15);
    _zoneSheet(z, g);
  }

  void _pickFat(MapFat f, MapZone z) {
    final g = _fatPlace(f, z);
    _clearSearch();
    setState(() => _focusRef = g?.ref.toUpperCase());
    if (g != null) _flyTo(LatLng(g.lat!, g.lng!), 18);
    _showFat(f, z);
  }

  void _pickSub(MapRow r, MapFat f, MapZone z) {
    final g = _fatPlace(f, z);
    _clearSearch();
    setState(() => _focusRef = g?.ref.toUpperCase());
    if (g != null) _flyTo(LatLng(g.lat!, g.lng!), 18);
    _subCard(r, f, z, g);
  }

  Widget _infoRow(String label, String value, {Color? color, bool ltr = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          SizedBox(width: 72, child: Text(label, style: AppType.micro(color: AppColors.textMid))),
          Expanded(
            child: Text(value,
                textDirection: ltr ? TextDirection.ltr : null, textAlign: TextAlign.start, style: AppType.body(color: color ?? AppColors.textHi)),
          ),
        ]),
      );

  /// بطاقة المشترك على الخريطة: حالته وزونه وفاته ومنفذه، وموقع فاته، و«تفاصيل المشترك» (لا انتقالٌ بلا قصد).
  Future<void> _subCard(MapRow r, MapFat f, MapZone z, GeoPlace? g) async {
    final port = _items?[r.raw['idx']?.toString() ?? '']?.port;
    final fatLabel = switch (f.kind) {
      MapFatKind.fat => f.name,
      MapFatKind.nofat => tl('بلا FAT في البوّابة'),
      MapFatKind.pending => tl('لم يُعرف بعد'),
    };
    await showAppSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => DesignSheet(
        header: SheetHeaderBar(icon: LucideIcons.user300, title: r.name, subtitle: r.username, onClose: () => Navigator.of(c).pop()),
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _infoRow(tl('الحالة'), _statusLabel(r.status), color: _statusColor(r.status)),
          _infoRow(tl('الاتصال'), r.online ? tl('متّصل الآن') : tl('غير متّصل'), color: r.online ? AppColors.success : AppColors.textMid),
          _infoRow(tl('الزون'), z.name, ltr: true),
          _infoRow(tl('الفات'), fatLabel, ltr: f.kind == MapFatKind.fat),
          if (port != null) _infoRow(tl('المنفذ'), '$port'),
          const SizedBox(height: Sp.md),
          if (g != null) ...[
            _LocationActions(name: '${f.name} — ${r.name}', lat: g.lat!, lng: g.lng!),
            const SizedBox(height: Sp.sm),
          ] else
            Padding(
              padding: const EdgeInsets.only(bottom: Sp.sm),
              child: Text(tl('لا موقع لفاته على الخريطة بعد — استورد مواقع الفاتات (KML) من الموقع.'),
                  textAlign: TextAlign.center, style: AppType.micro(color: AppColors.textMid)),
            ),
          FilledButton.icon(
            onPressed: () {
              Navigator.of(c).pop();
              _openSub(r);
            },
            icon: const Icon(LucideIcons.user300, size: 16),
            label: Text(tl('تفاصيل المشترك')),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
          ),
        ]),
      ),
    );
  }

  /// بطاقة الزون: مجاميعه، وموقعه، وفاتاته (الاختيار يحرّك الخريطة إليه).
  Future<void> _zoneSheet(MapZone z, GeoPlace? g) async {
    final c = g == null ? null : _center(g);
    await showAppSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (s) => DesignSheet(
        header: SheetHeaderBar(
          icon: LucideIcons.mapPin300,
          title: z.name,
          subtitle: [tl('زون'), tl('{0} مشترك', [z.total]), tl('{0} فات', [z.fatCount])].join(' · '),
          onClose: () => Navigator.of(s).pop(),
        ),
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _bar(z),
          const SizedBox(height: 6),
          Text(
            [
              tl('فعّال {0}', [z.active]),
              if (z.suspended > 0) tl('موقوف {0}', [z.suspended]),
              if (z.expired > 0) tl('منتهٍ {0}', [z.expired]),
              if (z.online > 0) tl('متّصل {0}', [z.online]),
            ].join(' · '),
            style: AppType.micro(color: AppColors.textMid),
          ),
          const SizedBox(height: Sp.md),
          if (c != null) ...[_LocationActions(name: z.name, lat: c.latitude, lng: c.longitude), const SizedBox(height: Sp.md)],
          for (final f in z.fats)
            _ResultLine(
              icon: f.kind == MapFatKind.fat ? LucideIcons.network300 : LucideIcons.circleHelp300,
              title: f.name,
              subtitle: tl('{0} مشترك{1}', [f.total, f.kind == MapFatKind.fat && _fatPlace(f, z) == null ? tl(' · بلا موقع') : '']),
              onTap: () {
                Navigator.of(s).pop();
                _pickFat(f, z);
              },
            ),
        ]),
      ),
    );
  }

  Future<void> _showFat(MapFat f, MapZone z) async {
    final place = _fatPlace(f, z);
    await showAppSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => DesignSheet(
        header: SheetHeaderBar(
          icon: LucideIcons.network300,
          title: f.name,
          subtitle: [z.name, if (f.fdt != null) 'FDT ${f.fdt}', tl('{0} مشترك', [f.total])].join(' · '),
          onClose: () => Navigator.of(c).pop(),
        ),
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (place != null) ...[
            _LocationActions(name: f.name, lat: place.lat!, lng: place.lng!),
            const SizedBox(height: Sp.md),
          ],
          for (final r in f.rows)
            _SubLine(
                row: r,
                port: _items?[r.raw['idx']?.toString() ?? '']?.port,
                onTap: () {
                  Navigator.of(c).pop();
                  _openSub(r);
                }),
        ]),
      ),
    );
  }

  /* ───────── البحث ───────── */

  List<Widget> _results() {
    final q = _fold(_q.text);
    final t = _tree;
    if (t == null || q.length < 2) return const [];
    final out = <Widget>[];
    var n = 0;
    for (final z in t.zones) {
      if (_fold(z.name).contains(q) || _fold(z.key).contains(q)) {
        out.add(_ResultLine(
            icon: LucideIcons.mapPin300,
            title: z.name,
            subtitle: tl('زون · {0} مشترك', [z.total]),
            onTap: () => setState(() {
                  _openZone = z.key;
                  _q.clear();
                })));
        n++;
      }
      for (final f in z.fats) {
        if (f.kind == MapFatKind.fat && _fold(f.name).contains(q)) {
          out.add(_ResultLine(icon: LucideIcons.network300, title: f.name, subtitle: tl('فات · {0} · {1} مشترك', [z.name, f.total]), onTap: () => _showFat(f, z)));
          n++;
        }
        for (final r in f.rows) {
          if (n >= 40) break;
          if (_fold(r.name).contains(q) || _fold(r.username).contains(q)) {
            out.add(_ResultLine(
              icon: LucideIcons.user300,
              title: r.name,
              subtitle: [z.name, if (f.kind == MapFatKind.fat) f.name, _statusLabel(r.status)].join(' · '),
              onTap: () => _pickSub(r, f, z),
            ));
            n++;
          }
        }
      }
    }
    if (out.isEmpty) out.add(Padding(padding: const EdgeInsets.all(Sp.lg), child: Text(tl('لا شيء بهذا البحث'), style: AppType.muted())));
    return out;
  }

  /* ───────── العرض ───────── */

  Widget _totals(MapCounts c, int fats) => Container(
        padding: const EdgeInsets.all(Sp.md),
        decoration: Look.decor(BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(R.card), border: Border.all(color: AppColors.border))),
        child: Wrap(spacing: Sp.lg, runSpacing: Sp.sm, children: [
          _stat(tl('المشتركون'), c.total, AppColors.textHi),
          _stat(tl('فعّال'), c.active, AppColors.success),
          _stat(tl('موقوف'), c.suspended, AppColors.warning),
          _stat(tl('منتهٍ'), c.expired, AppColors.error),
          _stat(tl('متّصل'), c.online, AppColors.brand),
          _stat(tl('الفاتات'), fats, AppColors.textMid),
        ]),
      );

  Widget _stat(String l, int v, Color c) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$v', style: AppType.statValue(color: c)),
        Text(l, style: AppType.micro(color: AppColors.textMid)),
      ]);

  Widget _bar(MapCounts c) {
    if (c.total == 0) return const SizedBox(height: 6);
    return ClipRRect(
      borderRadius: BorderRadius.circular(R.sm),
      child: SizedBox(
        height: 6,
        child: Row(children: [
          if (c.active > 0) Expanded(flex: c.active, child: ColoredBox(color: AppColors.success)),
          if (c.suspended > 0) Expanded(flex: c.suspended, child: ColoredBox(color: AppColors.warning)),
          if (c.expired > 0) Expanded(flex: c.expired, child: ColoredBox(color: AppColors.error)),
        ]),
      ),
    );
  }

  Widget _zoneCard(MapZone z) {
    final open = _openZone == z.key;
    return Container(
      margin: const EdgeInsets.only(bottom: Sp.sm),
      decoration: Look.decor(BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(R.card), border: Border.all(color: AppColors.border))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          borderRadius: BorderRadius.circular(R.card),
          onTap: () => setState(() => _openZone = open ? null : z.key),
          child: Padding(
            padding: const EdgeInsets.all(Sp.md),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Icon(LucideIcons.mapPin300, size: 16, color: AppColors.brandAccent),
                const SizedBox(width: Sp.sm),
                Expanded(
                    child: Text(z.name,
                        textDirection: TextDirection.ltr,
                        textAlign: TextAlign.start,
                        style: AppType.cardTitle(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis)),
                if (_zonePlace(z) != null)
                  IconButton(
                    tooltip: tl('موقع الزون'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _placeCard(_zonePlace(z)!, tl('زون'), z.total),
                    icon: Icon(LucideIcons.locateFixed300, size: 16, color: AppColors.brand),
                  ),
                Text(tl('{0} مشترك', [z.total]), style: AppType.label(color: AppColors.textHi)),
                const SizedBox(width: Sp.xs),
                AnimatedRotation(
                    turns: open ? 0.5 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: Icon(LucideIcons.chevronDown300, size: 18, color: AppColors.textLow)),
              ]),
              const SizedBox(height: Sp.sm),
              _bar(z),
              const SizedBox(height: 6),
              Text(
                [
                  tl('فعّال {0}', [z.active]),
                  if (z.suspended > 0) tl('موقوف {0}', [z.suspended]),
                  if (z.expired > 0) tl('منتهٍ {0}', [z.expired]),
                  tl('{0} فات', [z.fatCount]),
                  if (z.pending > 0) tl('{0} لم يُعرف فاتهم بعد', [z.pending]),
                ].join(' · '),
                style: AppType.micro(color: AppColors.textMid),
              ),
            ]),
          ),
        ),
        if (open)
          for (final f in z.fats)
            InkWell(
              onTap: () => _showFat(f, z),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 10),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.border))),
                child: Row(children: [
                  Icon(f.kind == MapFatKind.fat ? LucideIcons.network300 : LucideIcons.circleHelp300, size: 15, color: AppColors.textMid),
                  const SizedBox(width: Sp.sm),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(f.name, textDirection: f.kind == MapFatKind.fat ? TextDirection.ltr : null, style: AppType.body(color: AppColors.textHi)),
                      if (f.ports.isNotEmpty)
                        Text(tl('المنافذ: {0}{1}', [f.ports.take(12).join(tl('، ')), f.ports.length > 12 ? '…' : '']),
                            style: AppType.micro(color: AppColors.textMid)),
                    ]),
                  ),
                  if (_fatPlace(f, z) != null) ...[Icon(LucideIcons.locateFixed300, size: 14, color: AppColors.brand), const SizedBox(width: 6)],
                  Text('${f.total}', style: AppType.labelBold(color: AppColors.textHi)),
                  const SizedBox(width: 4),
                  Icon(tlChevronFwd, size: 16, color: AppColors.textLow),
                ]),
              ),
            ),
      ]),
    );
  }

  Widget _chart() {
    final t = _tree!;
    final q = _q.text.trim();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.xl),
        children: [
          if (q.length >= 2)
            ..._results()
          else ...[
            _totals(t.totals, t.fatCount),
            const SizedBox(height: Sp.md),
            if (t.zones.isEmpty) Text(tl('لا مشتركين بعد'), style: AppType.muted()),
            for (final z in t.zones) _zoneCard(z),
          ],
        ],
      ),
    );
  }

  Widget _mapView() {
    final hasGeo = _gZones.any((g) => g.hasPoint || g.polygon.isNotEmpty) || _gFats.any((g) => g.hasPoint);
    if (!hasGeo) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(Sp.xl),
          child: Text(
            _geoErr ?? tl('لا مواقع للزونات والفاتات بعد — استوردها من الموقع (ملف KML من جوجل إيرث) فتظهر هنا.'),
            textAlign: TextAlign.center,
            style: AppType.muted(),
          ),
        ),
      );
    }
    final pts = <LatLng>[
      for (final g in _gZones)
        if (_center(g) != null) _center(g)!,
      for (final g in _gFats)
        if (g.hasPoint) LatLng(g.lat!, g.lng!),
    ];
    final lat = pts.map((p) => p.latitude).reduce((a, b) => a + b) / pts.length;
    final lng = pts.map((p) => p.longitude).reduce((a, b) => a + b) / pts.length;
    final counts = <String, int>{};
    final t = _tree;
    if (t != null) {
      for (final z in t.zones) {
        final zc = geoZoneCode(z.name) ?? geoZoneCode(z.key);
        if (zc != null) counts[zc] = (counts[zc] ?? 0) + z.total;
        for (final f in z.fats) {
          final ref = f.kind == MapFatKind.fat ? geoFatRef(f.name, f.fdt ?? z.name) : null;
          if (ref != null) counts[ref.toUpperCase()] = (counts[ref.toUpperCase()] ?? 0) + f.total;
        }
      }
    }
    String label(String ref, int? n) => n == null ? ref : '$ref · $n';
    final searching = _q.text.trim().length >= 2;
    return Stack(children: [
      FlutterMap(
        mapController: _map,
        options: MapOptions(
          initialCenter: LatLng(lat, lng),
          initialZoom: 14,
          // كلّ المواقع ظاهرةٌ من أوّل فتح (لا مركزٌ متوسّطٌ قد يُبعد بعضها)
          initialCameraFit: pts.length > 1 ? CameraFit.bounds(bounds: LatLngBounds.fromPoints(pts), padding: const EdgeInsets.all(48)) : null,
          interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
          onTap: (_, __) => FocusManager.instance.primaryFocus?.unfocus(),
        ),
        children: [
          if (!NationalMapScreen.debugNoTiles)
            TileLayer(
              urlTemplate: _sat
                  ? 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
                  : 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.mysvcs.radMysvcs',
              maxNativeZoom: _sat ? 18 : 19,
              maxZoom: 20,
            ),
          if (_sat && !NationalMapScreen.debugNoTiles)
            TileLayer(
              urlTemplate: 'https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}',
              userAgentPackageName: 'com.mysvcs.radMysvcs',
              maxNativeZoom: 18,
              maxZoom: 20,
            ),
          PolygonLayer(polygons: [
            for (final g in _gZones)
              if (g.polygon.length >= 3)
                Polygon(
                  points: [for (final p in g.polygon) LatLng(p[0], p[1])],
                  color: AppColors.brand.withValues(alpha: _focusRef == g.ref.toUpperCase() ? 0.22 : 0.12),
                  borderColor: AppColors.brand,
                  borderStrokeWidth: _focusRef == g.ref.toUpperCase() ? 2.5 : 1.5,
                ),
          ]),
          MarkerLayer(markers: [
            for (final g in _gZones)
              if (_center(g) != null)
                Marker(
                  point: _center(g)!,
                  width: 150,
                  height: 36,
                  child: _Tap(
                    onTap: () {
                      final z = _zoneOfCode(g.ref);
                      z != null ? _pickZone(z) : _placeCard(g, tl('زون'), counts[g.ref.toUpperCase()]);
                    },
                    child: _Pin(label: label(g.ref, counts[g.ref.toUpperCase()]), zone: true, focused: _focusRef == g.ref.toUpperCase()),
                  ),
                ),
            for (final g in _gFats)
              if (g.hasPoint)
                Marker(
                  point: LatLng(g.lat!, g.lng!),
                  width: 120,
                  height: 32,
                  child: _Tap(
                    onTap: () {
                      final hit = _fatOfRef(g.ref);
                      hit != null ? _pickFat(hit.f, hit.z) : _placeCard(g, tl('فات'), counts[g.ref.toUpperCase()]);
                    },
                    child: _Pin(
                      label: label((g.name ?? g.ref).split('-').first, counts[g.ref.toUpperCase()]),
                      zone: false,
                      focused: _focusRef == g.ref.toUpperCase(),
                    ),
                  ),
                ),
          ]),
        ],
      ),
      // نتائج البحث فوق الخريطة نفسها
      if (searching)
        PositionedDirectional(
          top: Sp.sm,
          start: Sp.sm,
          end: Sp.sm,
          child: Look.shadowed(radius: R.card, child: Material(
            color: AppColors.card,
            elevation: 3,
            borderRadius: BorderRadius.circular(Look.radius(R.card)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(Sp.sm), children: _mapResults()),
            ),
          )),
        )
      else
        PositionedDirectional(
          top: Sp.sm,
          end: Sp.sm,
          child: Look.shadowed(radius: R.pill, child: Material(
            color: AppColors.card,
            elevation: 2,
            borderRadius: BorderRadius.circular(Look.radius(R.pill)),
            child: InkWell(
              borderRadius: BorderRadius.circular(Look.radius(R.pill)),
              onTap: () => setState(() => _sat = !_sat),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(_sat ? LucideIcons.map300 : LucideIcons.satellite300, size: 16, color: AppColors.textHi),
                  const SizedBox(width: 6),
                  Text(_sat ? tl('خريطة') : tl('قمر صناعي'), style: AppType.label(color: AppColors.textHi)),
                ]),
              ),
            ),
          )),
        ),
      // تحكّمٌ صريح بالماوس واللمس (ويندوز: التكبير بالعجلة وحده لا يكفي)
      PositionedDirectional(
        bottom: Sp.md,
        end: Sp.sm,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          _MapBtn(icon: LucideIcons.plus300, tip: tl('تكبير'), onTap: () => _zoomBy(1)),
          const SizedBox(height: 6),
          _MapBtn(icon: LucideIcons.minus300, tip: tl('تصغير'), onTap: () => _zoomBy(-1)),
          const SizedBox(height: 6),
          _MapBtn(icon: LucideIcons.scan300, tip: tl('عرض الكلّ'), onTap: () => _fitAll(pts)),
        ]),
      ),
    ]);
  }

  /// البحث في تبويب «الخريطة»: الزون والفات والمشترك — الاختيار يحرّك الخريطة ويفتح البطاقة.
  List<Widget> _mapResults() {
    final q = _fold(_q.text);
    final t = _tree;
    if (t == null || q.length < 2) return const [];
    final out = <Widget>[];
    var n = 0;
    for (final z in t.zones) {
      if (n >= 40) break;
      if (_fold(z.name).contains(q) || _fold(z.key).contains(q)) {
        out.add(_ResultLine(
          icon: LucideIcons.mapPin300,
          title: z.name,
          subtitle: tl('زون · {0} مشترك{1}', [z.total, _zonePlace(z) == null ? tl(' · بلا موقع') : '']),
          onTap: () => _pickZone(z),
        ));
        n++;
      }
      for (final f in z.fats) {
        if (f.kind == MapFatKind.fat && _fold(f.name).contains(q)) {
          out.add(_ResultLine(
            icon: LucideIcons.network300,
            title: f.name,
            subtitle: tl('فات · {0} · {1} مشترك{2}', [z.name, f.total, _fatPlace(f, z) == null ? tl(' · بلا موقع') : '']),
            onTap: () => _pickFat(f, z),
          ));
          n++;
        }
        for (final r in f.rows) {
          if (n >= 40) break;
          if (_fold(r.name).contains(q) || _fold(r.username).contains(q)) {
            out.add(_ResultLine(
              icon: LucideIcons.user300,
              title: r.name,
              subtitle: [z.name, if (f.kind == MapFatKind.fat) f.name, _statusLabel(r.status)].join(' · '),
              onTap: () => _pickSub(r, f, z),
            ));
            n++;
          }
        }
      }
    }
    if (out.isEmpty) out.add(Padding(padding: const EdgeInsets.all(Sp.lg), child: Text(tl('لا شيء بهذا البحث'), style: AppType.muted())));
    return out;
  }

  Future<void> _placeCard(GeoPlace g, String kind, int? subs) async {
    final c = _center(g);
    if (c == null) return;
    await showAppSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (s) => DesignSheet(
        header: SheetHeaderBar(
          icon: tlIs(kind, 'زون') ? LucideIcons.mapPin300 : LucideIcons.network300,
          title: g.name ?? g.ref,
          subtitle: [kind, g.ref, if (subs != null) tl('{0} مشترك', [subs])].join(' · '),
          onClose: () => Navigator.of(s).pop(),
        ),
        body: _LocationActions(name: g.name ?? g.ref, lat: c.latitude, lng: c.longitude),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep
    final Widget body;
    if (_loading && _tree == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_err != null && _tree == null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(Sp.xl),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_err!, textAlign: TextAlign.center, style: AppType.body(color: _off ? AppColors.textMid : AppColors.error)),
            if (!_off) ...[const SizedBox(height: Sp.md), OutlinedButton(onPressed: _load, child: Text(tl('إعادة المحاولة')))],
          ]),
        ),
      );
    } else {
      body = Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, 0),
          child: SheetSearchField(controller: _q, hint: tl('ابحث: اسم مشترك أو زون أو فات'), onChanged: (_) => setState(() {})),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, 0),
          child: SheetSegmented(
            labels: [tl('المخطّط'), tl('الخريطة')],
            icons: const [LucideIcons.chartBarBig300, LucideIcons.map300],
            selectedIndex: _tab,
            onSelect: (i) => setState(() => _tab = i),
          ),
        ),
        if (_warming)
          Padding(
            padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, 0),
            child: Text(tl('جارٍ جمع فاتات المشتركين من البوّابة… ({0} من {1})', [_known, _total]), style: AppType.micro(color: AppColors.textMid)),
          ),
        const SizedBox(height: Sp.sm),
        Expanded(child: _tab == 0 ? _chart() : _mapView()),
      ]);
    }
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.appBar,
        elevation: 0,
        title: Text(tl('خريطة المشتركين'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        iconTheme: IconThemeData(color: AppColors.textHi),
        actions: [
          IconButton(tooltip: tl('تحديث'), onPressed: _loading ? null : _load, icon: Icon(LucideIcons.refreshCw300, size: 18, color: AppColors.textHi)),
        ],
      ),
      body: body,
    );
  }
}

class _Pin extends StatelessWidget {
  const _Pin({required this.label, required this.zone, this.focused = false});
  final String label;
  final bool zone;
  final bool focused;

  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: Look.decor(BoxDecoration(
            color: focused ? AppColors.warningFill : (zone ? AppColors.brand : AppColors.surface),
            borderRadius: BorderRadius.circular(R.pill),
            border: Border.all(color: focused ? AppColors.warningFill : AppColors.brand, width: focused ? 2 : 1.2),
            boxShadow: Sh.menu,
          )),
          child: Text(label,
              textDirection: TextDirection.ltr,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.micro(color: focused || zone ? AppColors.onBrand : AppColors.brand).copyWith(fontWeight: FontWeight.w700)),
        ),
      );
}

/// علامةٌ قابلة للنقر بمؤشّر اليد على سطح المكتب.
class _Tap extends StatelessWidget {
  const _Tap({required this.onTap, required this.child});
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: child),
      );
}

/// زرّ تحكّمٍ دائريّ فوق الخريطة (تكبير/تصغير/عرض الكلّ).
class _MapBtn extends StatelessWidget {
  const _MapBtn({required this.icon, required this.tip, required this.onTap});
  final IconData icon;
  final String tip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tip,
        child: Material(
          color: AppColors.surface,
          elevation: 2,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(width: 42, height: 42, child: Icon(icon, size: 18, color: AppColors.textHi)),
          ),
        ),
      );
}

class _SubLine extends StatelessWidget {
  const _SubLine({required this.row, this.port, required this.onTap});
  final MapRow row;
  final int? port;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final st = row.status;
    final color = _NationalMapScreenState._statusColor(st);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(R.md),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        child: Row(children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(row.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textHi)),
              Text(row.username, textDirection: TextDirection.ltr, maxLines: 1, style: AppType.micro(color: AppColors.textMid)),
            ]),
          ),
          if (row.online) ...[Icon(LucideIcons.wifi300, size: 14, color: AppColors.success), const SizedBox(width: 6)],
          Text(_NationalMapScreenState._statusLabel(st), style: AppType.micro(color: color)),
          if (port != null) ...[const SizedBox(width: Sp.sm), Text(tl('منفذ {0}', [port]), style: AppType.micro(color: AppColors.textMid))],
        ]),
      ),
    );
  }
}

class _ResultLine extends StatelessWidget {
  const _ResultLine({required this.icon, required this.title, required this.subtitle, required this.onTap});
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(R.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          child: Row(children: [
            Icon(icon, size: 16, color: AppColors.textMid),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textHi)),
                Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid)),
              ]),
            ),
            Icon(tlChevronFwd, size: 16, color: AppColors.textLow),
          ]),
        ),
      );
}

/// نسخ الإحداثيّات، وإرسال الموقع رابطاً، وفتحه بالخرائط (المالك ٢ نوفمبر).
class _LocationActions extends StatelessWidget {
  const _LocationActions({required this.name, required this.lat, required this.lng});
  final String name;
  final double lat;
  final double lng;

  String get _coords => '${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}';
  String get _link => 'https://www.google.com/maps?q=${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}';

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(_coords, textDirection: TextDirection.ltr, textAlign: TextAlign.center, style: AppType.labelBold(color: AppColors.textHi)),
      const SizedBox(height: Sp.sm),
      Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: _coords));
              if (context.mounted) showSheetSnack(context, tl('نُسخت الإحداثيّات'));
            },
            icon: const Icon(LucideIcons.copy300, size: 16),
            label: Text(tl('نسخ الإحداثيّات')),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
          ),
        ),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Builder(
            builder: (btn) => OutlinedButton.icon(
              onPressed: () async {
                final box = btn.findRenderObject() as RenderBox?;
                final origin = box == null ? const Rect.fromLTWH(0, 0, 1, 1) : box.localToGlobal(Offset.zero) & box.size;
                try {
                  // ignore: deprecated_member_use
                  await Share.share('موقع $name\n$_link', sharePositionOrigin: origin);
                } catch (_) {
                  await Clipboard.setData(ClipboardData(text: _link));
                  if (btn.mounted) showSheetSnack(btn, tl('نُسخ رابط الموقع'));
                }
              },
              icon: const Icon(LucideIcons.share2300, size: 16),
              label: Text(tl('إرسال الموقع')),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
            ),
          ),
        ),
      ]),
      const SizedBox(height: Sp.sm),
      OutlinedButton.icon(
        onPressed: () => launchUrl(Uri.parse(_link), mode: LaunchMode.externalApplication),
        icon: const Icon(LucideIcons.navigation300, size: 16),
        label: Text(tl('افتح على الخريطة')),
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
      ),
    ]);
  }
}
