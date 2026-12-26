import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/network_devices_api.dart';
import '../../../api/olt_profile.dart';
import '../../../api/tower_api.dart';
import '../../../api/vsol_olt_api.dart';
import '../../../core/util/bidi.dart';
import '../../../core/widgets/fit_line.dart';
import '../../../core/widgets/permission_locked.dart';
import '../../../models/network_device.dart';
import '../../../models/tower_layout.dart';
import '../../../services/deep_probe_scheduler.dart';
import '../../../services/device_events.dart';
import '../../../services/device_read_health.dart';
import '../../../services/device_stats_cache.dart';
import '../../../services/device_sweep_coordinator.dart';
import '../../../services/permissions_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../desktop/desk_widgets.dart';
import '../device_vitals.dart';
import '../network_device_details_screen.dart';
import '../widgets/_grade.dart';
import 'tower_builder_screen.dart';
import 'tower_logic.dart';
import 'tower_paint.dart';
import 'tower_place_screen.dart';
import 'tower_reading.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

enum _Mode { side, top, list }

enum _Sort { clients, quality, traffic, signal }

/// عرض البرج — المالك ٢٧ أكتوبر: «نرسم البرج… والوكيل يخلي سكاتره واجهزته وتطلع قراءات: شكد يعبر اللنك،
/// ترفك السكاتر، شكد مشتركين عليه، ومعدل CCQ والإشارات».
///
/// برجٌ لكلّ منطقة أجهزة. القراءات من جلسات قسم الأجهزة نفسها ([DeviceVitals.fetch] + [DeviceStatsCache])،
/// فلا جلسة ثانية ولا انتظار لما قُرئ قبل دقيقتين. المكان من الخادم ([TowerApi])، وما لم يُحفظ يرتّبه
/// [TowerArrange] في الذاكرة — نفس الرسم على كلّ هاتف، ولا يُكتب شيءٌ دون طلب.
class TowerScreen extends StatefulWidget {
  const TowerScreen({
    super.key,
    required this.regionId,
    required this.regionName,
    required this.devices,
    this.switcher,
    this.onAssign,
  });

  /// المنطقة = البرج، و`0` لأجهزةٍ بلا منطقة.
  final int regionId;
  final String regionName;
  final List<NetworkDevice> devices;

  /// شريط التنقّل بين الأبراج و«الترابط» (من «أبراجي» — المالك ١١ نوفمبر: «النظرة ع البرج رح تصير ٤ ابراج القسم ينتقل بينهم»)
  /// تحت العنوان؛ null: برجٌ مفتوحٌ وحده كما كان.
  final PreferredSizeWidget? switcher;

  /// «أجهزة البرج» — إسناد الأجهزة لهذا البرج (المالك: «الوكيل يسند الاجهزه للمنطقة معينه»)؛ null: لا يُعرض («بلا منطقة»).
  final VoidCallback? onAssign;

  @override
  State<TowerScreen> createState() => _TowerScreenState();
}

class _TowerScreenState extends State<TowerScreen> with TickerProviderStateMixin {
  static const _refreshEvery = Duration(seconds: 20);
  static const _startView = 100.0;

  late TowerSettings _settings = TowerSettings(regionId: widget.regionId);
  Map<int, TowerPlacement> _saved = const {};
  final Map<int, TowerReading> _readings = {};

  /// متى بدأ فشل قراءة البرج الجاري لكلّ جهاز — يُمسح بأوّل قراءةٍ ناجحة.
  final Map<int, DateTime> _failedSince = {};

  /// آخر فحص وصولٍ أجراه البرج لكلّ جهاز ([_checkReach]) — «يردّ» مع قراءةٍ تفشل لا يُقال إلّا بحكمٍ بعد بدء الفشل ([TowerLive]).
  final Map<int, TowerReach> _reach = {};
  final Set<int> _reaching = {};
  final Set<int> _inFlight = {};
  Map<int, ArrangedDevice> _arranged = const {};
  List<TowerAlert> _alerts = const [];

  /// أجهزة البرج — لقطةٌ حيّة تُعاد جلبها عند أيّ تغيير (تعديل اسم/منطقة/حذف)،
  /// لا لقطةٌ مجمَّدة من لحظة الفتح. (المالك ٢٧ أكتوبر — «عرض البرج ما يتحدّث».)
  late List<NetworkDevice> _devices = widget.devices;

  _Mode _mode = _Mode.side;
  _Sort _sort = _Sort.clients;
  double _view = _startView;
  int? _sel;
  bool _loadedLayout = false;

  late final AnimationController _flow =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  late final AnimationController _spin =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  Animation<double>? _spinAnim;
  Timer? _timer;
  Timer? _flush;

  bool get _canEdit => Perms.has('devices.manage');

  /// قائمة المشتركين تُطوى بعد هذا العدد (و«عرض الكلّ»).
  static const _peersFold = 6;
  final Set<int> _peersOpen = {};

  @override
  void initState() {
    super.initState();
    // أجهزةُ البرج تتغيّر في مكانٍ آخر (تعديل اسم/منطقة/حذف) — أعِد الجلب فوراً.
    DeviceEvents.changes.addListener(_onDevicesChanged);
    DeviceStatsCache.instance.updated.addListener(_onCacheUpdated);
    _seedFromCache();
    _rearrange();
    _loadLayout();
    _probeAll(first: true);
    _timer = Timer.periodic(_refreshEvery, (_) => _probeAll());
    _spin.addListener(() {
      final a = _spinAnim;
      if (a != null) setState(() => _view = a.value);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still) {
      _flow.stop();
    } else if (!_flow.isAnimating) {
      _flow.repeat();
    }
  }

  /// مالكٌ لكلّ جهاز: المُجدوِل يُبقي مهمّةً منتظرةً واحدة لكلّ مالك. بمالكٍ واحدٍ للشاشة كانت مهامّ الأجهزة
  /// المنتظرة (بعد أوّل ستّة تبدأ فوراً) تُلغي بعضها فلا يُقرأ منها إلّا آخرها.
  final Map<int, Object> _owners = {};
  Object _ownerOf(int id) => _owners[id] ??= Object();

  @override
  void dispose() {
    DeviceEvents.changes.removeListener(_onDevicesChanged);
    DeviceStatsCache.instance.updated.removeListener(_onCacheUpdated);
    for (final o in _owners.values) {
      DeepProbeScheduler.instance.cancel(o);
    }
    _timer?.cancel();
    _flush?.cancel();
    _flow.dispose();
    _spin.dispose();
    super.dispose();
  }

  // ── البيانات ────────────────────────────────────────────────────────────────────────────

  /// الأولت يُرسم من لقطة بنيته ([TowerReading.olt]) — تفصيلٌ بلاها (قراءة شاشات الألياف الخفيفة) يُظهر «—» في كلّ خانة.
  static bool _oltWithoutSnapshot(NetworkDevice d, Object? raw) => OltProfile.fromDevice(d).opensOltPanel && raw is! VsolOltStats;

  void _seedFromCache() {
    for (final d in _devices) {
      final v = DeviceStatsCache.instance.vitalsOf(d.id, DeviceStatsCache.seedTtl);
      final detail = v?.detail;
      if (detail is! DeviceDetail) continue;
      final raw = DeviceStatsCache.instance.seedFor<Object>(d.id);
      if (_oltWithoutSnapshot(d, raw)) continue;
      _readings[d.id] = TowerReading.fromProbe(
        ProbeResult(vitals: const [], detail: detail, counters: const {}, raw: raw),
        at: v!.at,
      );
    }
  }

  /// قرأ قسمُ الأجهزة (الجدار) جهازاً من أجهزة البرج أحدث ممّا عندنا ⇒ نرسمه من المخزن فوراً، فلا يقول البرج رقماً
  /// والجدار رقماً غيره حتى دورتنا القادمة.
  void _onCacheUpdated() {
    if (!mounted) return;
    final id = DeviceStatsCache.instance.updated.value.id;
    final dev = _devices.where((d) => d.id == id).firstOrNull;
    if (dev == null) return;
    final v = DeviceStatsCache.instance.vitalsOf(id, DeviceStatsCache.seedTtl);
    final detail = v?.detail;
    if (v == null || detail is! DeviceDetail) return;
    // بطاقة الجدار المطويّة تقرأ الخانات الثلاث وحدها (بلا منافذ ولا عملاء) — لا تحلّ محلّ قراءتنا الكاملة فيظهر «—».
    if (detail.ports.isEmpty && detail.peers.isEmpty) return;
    final raw = DeviceStatsCache.instance.seedFor<Object>(id);
    if (_oltWithoutSnapshot(dev, raw)) return;
    final cur = _readings[id];
    if (cur != null && !v.at.isAfter(cur.at)) return;
    _readings[id] = TowerReading.fromProbe(
      ProbeResult(vitals: const [], detail: detail, counters: const {}, raw: raw),
      at: v.at,
    );
    _failedSince.remove(id);
    _reached(id);
    _scheduleFlush();
  }

  Future<void> _loadLayout() async {
    final r = await TowerApi.load();
    if (!mounted) return;
    setState(() {
      _loadedLayout = r.ok;
      if (r.ok) {
        _settings = r.layouts.towers[widget.regionId] ?? TowerSettings(regionId: widget.regionId);
        final ids = {for (final d in _devices) d.id};
        _saved = {
          for (final e in r.layouts.placements.entries)
            if (ids.contains(e.key)) e.key: e.value,
        };
      }
      _rearrange();
    });
  }

  void _rearrange() {
    _arranged = TowerArrange.arrange(_devices, readings: _readings, saved: _saved);
    _alerts = TowerAttention.compute(_arranged, _readings);
    if (_sel == null || !_arranged.containsKey(_sel)) {
      final link = _arranged.values.where((a) => a.role == TowerRole.link);
      _sel = link.isNotEmpty ? link.first.device.id : (_arranged.isEmpty ? null : _arranged.keys.first);
    }
  }

  /// تغيّرت الأجهزة في مكانٍ آخر — نافذة البرج ترسمها فوراً.
  void _onDevicesChanged() {
    if (mounted) _reloadTowerDevices();
  }

  /// يُعيد جلب أجهزة هذا البرج (حسب منطقته) ويعيد الترتيب فوراً — فيظهر الاسم
  /// الجديد، وتدخل الأجهزة المنقولة للمنطقة، وتختفي المنقولة منها أو المحذوفة.
  Future<void> _reloadTowerDevices() async {
    try {
      final all = await NetworkDevicesApi.list();
      if (!mounted) return;
      final mine = [
        for (final d in all)
          if (widget.regionId == 0 ? d.regionId == null : d.regionId == widget.regionId) d,
      ];
      // حكم البرج الحديث أصدق من لقطة الخادم — إلّا لجهازٍ تغيّر عنوانه: حكمه وفشله كانا لعنوانٍ آخر.
      final now = DeviceReadHealth.clock();
      final before = {for (final d in _devices) d.id: d};
      final merged = <NetworkDevice>[];
      for (final d in mine) {
        if (before[d.id]?.ip != d.ip) {
          _reach.remove(d.id);
          _failedSince.remove(d.id);
          merged.add(d);
          continue;
        }
        final v = _reach[d.id];
        final fresh = v != null && now.difference(v.at) <= ReachVerdict.validFor;
        merged.add(fresh ? d.copyWith(lastStatus: v.reachable ? 'online' : 'offline') : d);
      }
      setState(() {
        _devices = merged;
        _rearrange();
      });
      _probeAll(); // الأجهزة الجديدة تُقرأ.
    } catch (_) {
      // فشل الجلب لا يُسقط اللقطة الحاليّة.
    }
  }

  void _probeAll({bool first = false, int? only}) {
    // «الفحص الشامل» يجري (صوتيّاً أو فوق القسم على الحاسبة) — لا قراءات ٢٠ث المفصّلة على سكتراته نفسها؛ الجولة التالية بعده
    // (المراجعة الثانية)
    if (DeviceSweep.suspended) return;
    for (final d in _devices) {
      if (only != null && d.id != only) continue;
      // لا يردّ (لقطة السجلّ أو فحص البرج): لا جلسة قراءة — فحص وصولٍ خفيف كلّ ~٣٠ث، ويُقرأ حين يعود.
      if (d.lastStatus == 'offline') {
        _checkReach(d);
        continue;
      }
      if (_inFlight.contains(d.id)) continue;
      if (DeviceVitals.skipReason(d) != null) continue;
      if (DeviceSweep.busy(d.id)) continue;
      _inFlight.add(d.id);
      DeepProbeScheduler.instance.submit(_ownerOf(d.id), first: first && !_readings.containsKey(d.id), () async {
        try {
          // انتظرت دورها والفحص بدأ بعدها — لا جلسة (المراجعة الثانية)
          if (DeviceSweep.suspended || DeviceSweep.busy(d.id)) return;
          final prev = DeviceStatsCache.instance.sampleOf(d.id);
          final r = await DeviceVitals.fetch(
            d,
            prev: prev == null ? null : CounterSample(prev.counters, prev.at),
            detailed: true,
          );
          // المخزن عالميّ: يُكتب حتى لو غادر المستخدم — جلسةٌ دُفع ثمنها لا تُرمى.
          if (r.raw != null) DeviceStatsCache.instance.putRaw(d.id, r.raw!, detailed: true);
          DeviceStatsCache.instance.putVitals(d.id, r.vitals, r.detail);
          DeviceStatsCache.instance.putSample(d.id, r.counters);
          if (!mounted) return;
          // putVitals أعلاه نبّه _onCacheUpdated بالقراءة نفسها — هذا السطر يضمنها لو سبقه.
          _readings[d.id] = TowerReading.fromProbe(r);
          _failedSince.remove(d.id);
          DeviceReadHealth.instance.ok(d.id);
          _scheduleFlush();
        } catch (_) {
          DeviceReadHealth.instance.failed(d.id, tl('تعذّر الاتّصال'));
          if (!mounted) return;
          _failedSince[d.id] ??= DeviceReadHealth.clock();
          // مطفأ أم إعداداته؟ لا يُقال «يردّ» قبل أن يجيب فحص الوصول ([TowerLive]).
          _checkReach(d);
          _scheduleFlush();
        } finally {
          _inFlight.remove(d.id);
        }
      });
    }
  }

  /// حالته على البرج الآن ([TowerLive]).
  TowerLive _live(NetworkDevice d) => TowerLive.of(
        lastStatus: d.lastStatus,
        failedSince: _failedSince[d.id],
        reach: _reach[d.id],
        now: DeviceReadHealth.clock(),
      );

  /// فحص وصولٍ خفيف ([NetworkDevicesApi.probeDevice]: خدمته ثمّ ping واحد، أو منافذ الإدارة حيث لا ping) لجهازٍ قراءته تفشل
  /// أو لا يردّ — مرّةً لكلّ جهاز كلّ ~٣٠ث على الأكثر ([ReachVerdict.due])، وحكمه في [_reach] و`lastStatus`.
  /// [force]: الآن ولو كان الحكم حديثاً (رجع الوكيل من صفحة الجهاز).
  void _checkReach(NetworkDevice d, {bool force = false}) {
    final id = d.id;
    if (_reaching.contains(id)) return;
    if (!force && !ReachVerdict.due(checkedAt: _reach[id]?.at, since: _failedSince[id], now: DeviceReadHealth.clock())) return;
    _reaching.add(id);
    _runReach(d);
  }

  Future<void> _runReach(NetworkDevice d) async {
    try {
      final r = await NetworkDevicesApi.probeDevice(d);
      if (!mounted) return;
      final ok = r.status == 'online';
      _reach[d.id] = (reachable: ok, at: DeviceReadHealth.clock());
      final wasDown = _setStatus(d.id, ok ? 'online' : 'offline', responseMs: r.responseMs);
      _scheduleFlush();
      // عاد يردّ ⇒ يُقرأ الآن لا بعد الجولة القادمة.
      if (ok && wasDown) _probeAll(only: d.id);
    } catch (_) {
      // فحصٌ فشل بلا حكم — يبقى «تعذّر الاتّصال» حتى الفحص التالي.
    } finally {
      _reaching.remove(d.id);
    }
  }

  /// قُرئ الجهاز (هنا أو في قسم الأجهزة) — فهو يردّ الآن.
  void _reached(int id) {
    _reach[id] = (reachable: true, at: DeviceReadHealth.clock());
    _setStatus(id, 'online');
  }

  /// يكتب حالةً جديدة في لقطة البرج — يُرجع: كان «لا يردّ» قبلها؟
  bool _setStatus(int id, String status, {int? responseMs}) {
    final i = _devices.indexWhere((x) => x.id == id);
    if (i < 0) return false;
    final cur = _devices[i];
    final wasDown = cur.lastStatus == 'offline';
    if (cur.lastStatus == status && responseMs == null) return wasDown;
    final now = DateTime.now();
    _devices = [
      for (final x in _devices)
        x.id == id
            ? x.copyWith(
                lastStatus: status,
                lastProbedAt: now,
                lastResponseMs: responseMs,
                statusSince: x.lastStatus == status ? null : now,
              )
            : x,
    ];
    return wasDown;
  }

  // دفعةٌ كلّ ٤٠٠ms بدل إعادة بناءٍ لكلّ جهاز (نفس علاج الجدار).
  void _scheduleFlush() {
    if (_flush?.isActive ?? false) return;
    _flush = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      setState(_rearrange);
    });
  }

  // ── التنقّل ────────────────────────────────────────────────────────────────────────────

  Future<void> _openBuilder() async {
    final res = await Navigator.of(context).push<TowerBuilderResult>(MaterialPageRoute(
      builder: (_) => TowerBuilderScreen(
        regionId: widget.regionId,
        regionName: widget.regionName,
        devices: _devices,
        readings: Map.unmodifiable(_readings),
        saved: _saved,
        settings: _settings,
        canEdit: _canEdit,
        serverReady: _loadedLayout,
      ),
    ));
    if (res == null || !mounted) return;
    setState(() {
      _settings = res.settings;
      _saved = res.saved;
      _rearrange();
    });
    if (res.openTour) _openPlace(null);
  }

  Future<void> _openPlace(int? deviceId) async {
    if (!_canEdit) {
      showNoPermission(context, action: true);
      return;
    }
    final res = await Navigator.of(context).push<Map<int, TowerPlacement>>(MaterialPageRoute(
      builder: (_) => TowerPlaceScreen(
        devices: _devices,
        arranged: _arranged,
        startDeviceId: deviceId,
        settings: _settings,
        serverReady: _loadedLayout,
      ),
    ));
    if (res == null || !mounted) return;
    setState(() {
      _saved = {..._saved, ...res};
      _rearrange();
    });
  }

  Future<void> _openDevice(NetworkDevice d) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => NetworkDeviceDetailsScreen(device: d)));
    // رجع من صفحة الجهاز (رأى أرقامها الحيّة) ⇒ نقرؤه الآن، لا بعد ٢٠ ثانية — وما لا يردّ أو تفشل قراءته يُفحص وصوله الآن،
    // فلا يقول البرج «لا يردّ» عن جهازٍ رآه للتوّ يعمل.
    if (!mounted) return;
    final cur = _devices.where((x) => x.id == d.id).firstOrNull;
    if (cur != null && _live(cur) != TowerLive.ok) _checkReach(cur, force: true);
    _probeAll(only: d.id);
  }

  void _select(int id, {_Mode? mode}) {
    HapticFeedback.selectionClick();
    setState(() {
      _sel = id;
      if (mode != null) _mode = mode;
    });
  }

  void _rotateBy(double deg) {
    final from = _view;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce) {
      setState(() => _view = (from + deg) % 360);
      return;
    }
    _spinAnim = Tween<double>(begin: from, end: from + deg)
        .animate(CurvedAnimation(parent: _spin, curve: Curves.easeOutCubic));
    _spin.forward(from: 0);
  }

  // ── البناء ─────────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    // «يردّ»: قراءته لم تفشل، أو تفشل وفحص البرج بعد الفشل يقول «يردّ» (إعداداته — المالك ١ نوفمبر). قراءةٌ تفشل بلا حكمٍ
    // بعدها خارج العدّ حتى يجيب الفحص ([TowerLive]) — لقطة السجلّ وحدها لا تقول «يردّ».
    final online = _devices.where((d) => _live(d).answers).length;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          title: FitTitle(widget.regionName),
          backgroundColor: AppColors.appBar,
          foregroundColor: AppColors.textHi,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(LucideIcons.arrowRight300, size: 20),
            onPressed: () => Navigator.pop(context),
          ),
          actions: [
            if (widget.onAssign != null)
              IconButton(
                tooltip: tl('أجهزة هذا البرج'),
                icon: Icon(_canEdit ? LucideIcons.listChecks300 : LucideIcons.lock300, size: 20),
                onPressed: widget.onAssign,
              ),
            IconButton(
              tooltip: tl('بناء البرج وترتيب الأجهزة'),
              icon: const Icon(LucideIcons.slidersHorizontal300, size: 20),
              onPressed: _openBuilder,
            ),
            const SizedBox(width: 4),
          ],
          bottom: widget.switcher,
        ),
      ),
      body: _arranged.isEmpty
          ? _empty()
          : ListView(
              padding: EdgeInsets.only(bottom: Inset.route(context)),
              children: [
                _liveLine(online),
                _kpis(online),
                if (_alerts.isNotEmpty) _attention(),
                _modeSwitch(),
                const SizedBox(height: Sp.sm),
                _stage(),
                if (_sel != null && _arranged[_sel] != null) _deviceCard(_arranged[_sel]!),
                if (_cabinet.isNotEmpty) _cabinetSection(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
                  child: Text(
                    tl('القراءات من أجهزتك مباشرةً وتتحدّث كلّ {0} ثانية.', [_refreshEvery.inSeconds]),
                    textAlign: TextAlign.center,
                    style: AppType.muted(color: AppColors.textMid),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _empty() => Center(
        child: Padding(
          padding: const EdgeInsets.all(Sp.xxl),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(LucideIcons.radioTower300, size: 40, color: AppColors.textLow),
            const SizedBox(height: Sp.md),
            Text(widget.onAssign != null ? tl('لا أجهزة على هذا البرج بعد') : tl('لا أجهزة في هذه المنطقة بعد'),
                style: AppType.cardTitle(color: AppColors.textHi)),
            const SizedBox(height: Sp.xs),
            Text(
                widget.onAssign != null
                    ? tl('أسند لهذا البرج أجهزته — من أجهزتك المضافة، وتُنقل له بنقرة.')
                    : tl('أضف أجهزتك من قسم الأجهزة وتظهر على البرج تلقائيّاً.'),
                textAlign: TextAlign.center,
                style: AppType.body(color: AppColors.textMid)),
            if (widget.onAssign != null) ...[
              const SizedBox(height: Sp.lg),
              FilledButton.icon(
                key: const ValueKey('tower-assign-empty'),
                onPressed: widget.onAssign,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.brand,
                  foregroundColor: AppColors.onBrand,
                  minimumSize: const Size(180, 46),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.md)),
                ),
                icon: Icon(_canEdit ? LucideIcons.listChecks300 : LucideIcons.lock300, size: 18),
                label: Text(tl('أسند أجهزة'), style: AppType.buttonBold(color: AppColors.onBrand)),
              ),
            ],
          ]),
        ),
      );

  Widget _liveLine(int online) {
    final total = _devices.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.sm),
      child: Row(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(color: AppTone.success.softBg, borderRadius: BorderRadius.circular(R.pill)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 7, height: 7, decoration: BoxDecoration(color: AppColors.success, shape: BoxShape.circle)),
            const SizedBox(width: 6),
            Text(tl('مباشر'), style: AppType.pillBold(color: AppTone.success.onSoft)),
          ]),
        ),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Text(tl('{0} جهازاً · {1} يردّ', [total, online]),
              style: AppType.body(color: AppColors.textMid), overflow: TextOverflow.ellipsis),
        ),
      ]),
    );
  }

  Widget _kpis(int online) {
    final links = _arranged.values.where((a) => a.role == TowerRole.link).toList();
    final linkDown = links.fold<int?>(null, (s, a) {
      final v = _readings[a.device.id]?.downBps;
      return v == null ? s : (s ?? 0) + v;
    });
    // من يخدم مشتركين: السكاترات ونقاط الوصول، والأولت (مشتركو الفايبر المتّصلون — المالك ٢٩ أكتوبر).
    final serving = _arranged.values
        .where((a) =>
            a.role == TowerRole.sector ||
            a.role == TowerRole.ap ||
            a.shape == TowerShape.olt ||
            _readings[a.device.id]?.olt != null)
        .toList();
    final subs = serving.fold<int?>(null, (s, a) {
      final r = _readings[a.device.id];
      final v = r?.olt?.onusOnline ?? r?.clients;
      return v == null ? s : (s ?? 0) + v;
    });
    final servers = serving.length;
    Widget tile(String label, String value, String foot) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: Look.decor(BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(R.md),
              border: Border.all(color: AppColors.border),
            )),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: AppType.muted(color: AppColors.textMid)),
              const SizedBox(height: 2),
              Text(iso(value), style: AppType.statValue(color: AppColors.textHi), maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(foot, style: AppType.micro(color: AppColors.textMid), maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Sp.lg),
      child: Row(children: [
        tile(tl('يعبر اللنك'), TowerText.bps(linkDown), links.isEmpty ? tl('لا لنك') : tl('{0} لنك', [links.length])),
        const SizedBox(width: Sp.sm),
        tile(tl('المشتركون'), subs == null ? '—' : '$subs', tl('على {0} جهاز', [servers])),
        const SizedBox(width: Sp.sm),
        tile(tl('الأجهزة'), '$online/${_devices.length}', online == _devices.length ? tl('كلّها تردّ') : tl('بعضها لا يردّ')),
      ]),
    );
  }

  Widget _attention() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tl('يحتاج انتباهاً · {0}', [_alerts.length]), style: AppType.bodyStrong(color: AppColors.textHi)),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final a in _alerts.take(8))
            Semantics(
              button: true,
              selected: _sel == a.deviceId,
              child: InkWell(
                onTap: () => _select(a.deviceId, mode: a.otherId != null ? _Mode.top : _Mode.side),
                borderRadius: BorderRadius.circular(R.sm),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 40),
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: Look.decor(BoxDecoration(
                    color: _sel == a.deviceId ? AppColors.brandSoftBg : AppColors.surface,
                    borderRadius: BorderRadius.circular(R.sm),
                    border: Border.all(color: _sel == a.deviceId ? AppColors.brand : AppColors.controlBorder),
                  )),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Container(width: 8, height: 8, decoration: BoxDecoration(color: a.tone.fill, shape: BoxShape.circle)),
                    const SizedBox(width: 7),
                    Flexible(
                        child: Text(iso(a.chip),
                            style: AppType.body(color: AppColors.textHi), maxLines: 2, overflow: TextOverflow.ellipsis)),
                  ]),
                ),
              ),
            ),
        ]),
      ]),
    );
  }

  Widget _modeSwitch() {
    Widget seg(_Mode m, String label) {
      final on = _mode == m;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          child: InkWell(
            onTap: () => setState(() => _mode = m),
            borderRadius: BorderRadius.circular(R.sm),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              height: 40,
              alignment: Alignment.center,
              decoration: Look.decor(BoxDecoration(
                color: on ? AppColors.surface : null,
                borderRadius: BorderRadius.circular(R.sm),
              ), animated: true),
              child: Text(label, style: AppType.bodyStrong(color: on ? AppColors.brand : AppColors.textMid)),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
        child: Row(children: [
          seg(_Mode.side, tl('جانبي')),
          const SizedBox(width: 3),
          seg(_Mode.top, tl('من الأعلى')),
          const SizedBox(width: 3),
          seg(_Mode.list, tl('قائمة')),
        ]),
      ),
    );
  }

  /// صندوق الجهاز على المنظر الجانبيّ: رمزه وشارته تحته — للمباعدة بين المتداخلة ([spreadApart]).
  static const _slotW = 50.0;
  static const _slotH = 64.0;
  static const _badgeDrop = 22.0;

  Widget _stage() {
    // برجٌ مزدحم يأخذ ارتفاعاً أكبر فتتباعد حلقاته (حتى +١٣٠).
    final onTower = _arranged.values.where((a) => a.onTower && a.azimuth != null).length;
    return Container(
      height: 390.0 + (onTower > 8 ? math.min(130.0, (onTower - 8) * 14.0) : 0.0),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.symmetric(horizontal: BorderSide(color: AppColors.border)),
      ),
      child: LayoutBuilder(builder: (context, c) {
        final size = Size(c.maxWidth, c.maxHeight);
        return switch (_mode) {
          _Mode.side => _sideView(size),
          _Mode.top => _topView(size),
          _Mode.list => _listView(),
        };
      }),
    );
  }

  // ── المنظر الجانبيّ ──────────────────────────────────────────────────────────────────────

  Color _healthColor(ArrangedDevice a) {
    final r = _readings[a.device.id];
    switch (_live(a.device)) {
      case TowerLive.down:
      case TowerLive.failing:
        return AppColors.error;
      case TowerLive.settings:
        // يردّ على فحص البرج بعد فشل قراءته: إعداداته لا الجهاز — كهرمانيّ لا أحمر.
        return AppColors.warning;
      case TowerLive.ok:
        break;
    }
    if (r == null) return AppColors.textMid;
    final olt = r.olt;
    if (olt != null) return olt.onlinePct == null ? AppColors.brand : Grade.percentHigherBetter(olt.onlinePct).fill;
    if (a.role == TowerRole.link) return r.signal == null ? AppColors.brand : Grade.signal(r.signal).fill;
    if (r.quality == null) return AppColors.brand;
    return Grade.percentHigherBetter(r.quality).fill;
  }

  String _badge(ArrangedDevice a) {
    final r = _readings[a.device.id];
    if (_live(a.device) == TowerLive.down) return tl('لا يردّ');
    if (r == null) return '…';
    if (a.role == TowerRole.link) return r.downBps == null ? '—' : TowerText.bps(r.downBps).replaceAll(' ', '');
    return r.clients == null ? '—' : '${r.clients}';
  }

  Widget _sideView(Size size) {
    final geo = TowerGeometry(size, _settings);
    final onTower = _arranged.values.where((a) => a.onTower && a.azimuth != null).toList();
    final cabinet = _arranged.values.where((a) => !a.onTower || a.azimuth == null).toList();

    // أجهزة كلّ حلقة — الحلقة تتّسع بعددها ([TowerGeometry.armRadius]) فلا تتكدّس فوق الهيكل وفوق بعضها.
    final crowd = <int, int>{};
    for (final a in onTower) {
      final i = geo.ringOf(a.level);
      crowd[i] = (crowd[i] ?? 0) + 1;
    }
    final ideal = [
      for (final a in onTower) (a: a, p: geo.place(a.level, a.azimuth!, _view, crowd: crowd[geo.ringOf(a.level)] ?? 1)),
    ];
    // وما بقي متداخلاً (اتّجاهان متقاربان) يتباعد — كلّ طبقةٍ وحدها: الأماميّ فوق الخلفيّ عمقٌ لا تزاحم — بعيداً عن
    // الكابينة وعن عناصر المنظر الثابتة (المفتاح يساراً، الواجهة يميناً، أزرار التدوير أسفل اليسار).
    final cab = geo.cabinet(cabinet.length);
    final bounds = Rect.fromLTRB(4, 4, size.width - 4, size.height - 4);
    final obstacles = [
      cab.inflate(6),
      const Rect.fromLTWH(0, 0, 88, 78),
      Rect.fromLTWH(size.width - 160, 0, 160, 80),
      Rect.fromLTWH(0, size.height - 106, 126, 106),
    ];
    final placed = <({ArrangedDevice a, ({double x, double y, double sx, double cz}) p})>[];
    for (final front in const [true, false]) {
      final layer = ideal.where((e) => (e.p.cz > -0.25) == front).toList();
      final spread = spreadApart(
        [for (final e in layer) Offset(e.p.x, e.p.y + _badgeDrop / 2)],
        const Size(_slotW, _slotH),
        bounds,
        obstacles: obstacles,
      );
      for (var i = 0; i < layer.length; i++) {
        final e = layer[i];
        placed.add((a: e.a, p: (x: spread[i].dx, y: spread[i].dy - _badgeDrop / 2, sx: e.p.sx, cz: e.p.cz)));
      }
    }
    placed.sort((x, y) => x.p.cz.compareTo(y.p.cz));
    final armsFront = <({Offset from, Offset to})>[];
    final armsBack = <({Offset from, Offset to})>[];
    for (final e in placed) {
      final arm = (from: geo.armRoot(e.a.level, e.p.sx, e.p.cz), to: Offset(e.p.x, e.p.y));
      (e.p.cz > -0.25 ? armsFront : armsBack).add(arm);
    }

    final sel = _sel == null ? null : _arranged[_sel];
    var beam = <Offset>[];
    var beamFront = true;
    if (sel != null && sel.onTower && sel.azimuth != null && (sel.role == TowerRole.sector || sel.role == TowerRole.ap)) {
      final p = placed.firstWhere((e) => e.a.device.id == sel.device.id).p;
      final half = math.min(sel.beamwidth / 2, 45.0);
      beam = [Offset(p.x, p.y)];
      for (var k = -2; k <= 2; k++) {
        final a = (sel.azimuth! + k * half / 2 - _view) * math.pi / 180;
        beam.add(Offset(p.x + math.sin(a) * 150, p.y + math.cos(a) * 150 * kTowerSquash));
      }
      beamFront = p.cz > -0.25;
    }
    final linksFront = <({Offset from, Offset to})>[];
    final linksBack = <({Offset from, Offset to})>[];
    for (final e in placed.where((e) => e.a.role == TowerRole.link)) {
      final from = Offset(e.p.x, e.p.y);
      final to = Offset(e.p.x + e.p.sx * 340, e.p.y + e.p.cz * 340 * kTowerSquash);
      (e.p.cz > -0.25 ? linksFront : linksBack).add((from: from, to: to));
    }

    Widget overlay({required bool front}) => Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _flow,
              builder: (_, __) => CustomPaint(
                painter: SideOverlayPainter(
                  beam: beamFront == front ? beam : const [],
                  beamColor: sel == null ? AppColors.brand : _healthColor(sel),
                  links: front ? linksFront : linksBack,
                  arms: front ? armsFront : armsBack,
                  phase: _flow.value,
                  front: front,
                ),
              ),
            ),
          ),
        );

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) => _spin.stop(),
      onHorizontalDragUpdate: (d) => setState(() => _view = (_view - d.delta.dx * 0.6) % 360),
      child: Stack(clipBehavior: Clip.hardEdge, children: [
        overlay(front: false),
        for (final e in placed.where((e) => e.p.cz <= -0.25)) _sideDevice(e.a, e.p),
        Positioned.fill(
          child: IgnorePointer(
            child: Semantics(
              label: tl('رسم البرج من الجانب وعليه {0} جهازاً', [onTower.length]),
              child: CustomPaint(painter: SideTowerPainter(geo: geo, cabinetCount: cabinet.length)),
            ),
          ),
        ),
        overlay(front: true),
        for (final e in placed.where((e) => e.p.cz > -0.25)) _sideDevice(e.a, e.p),
        for (var i = 0; i < cabinet.length && i < 4; i++) _cabinetDevice(cabinet[i], cab, i, cabinet.length),
        Positioned(left: 12, top: 10, child: _legend()),
        PositionedDirectional(
          start: 12,
          top: 10,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _pill(tl('الواجهة: {0} {1}°', [TowerText.dir(_view.round()), normDeg(_view)])),
            if (_arranged.values.any((a) => a.onTower && !a.fixed)) ...[
              const SizedBox(height: 6),
              _approxChip(),
            ],
          ]),
        ),
        Positioned(
          left: 12,
          bottom: 12,
          child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            _pill(tl('اسحب البرج لتدويره')),
            const SizedBox(height: 6),
            Row(children: [
              _roundButton(LucideIcons.rotateCcw300, tl('تدوير البرج لليسار'), () => _rotateBy(45)),
              const SizedBox(width: 8),
              _roundButton(LucideIcons.rotateCw300, tl('تدوير البرج لليمين'), () => _rotateBy(-45)),
            ]),
          ]),
        ),
      ]),
    );
  }

  Widget _sideDevice(ArrangedDevice a, ({double x, double y, double sx, double cz}) p) {
    final front = p.cz > -0.25;
    final scale = 0.8 + 0.2 * (p.cz + 1) / 2;
    const base = 40.0;
    final box = DeviceGlyph.boxFor(a.shape, base * scale);
    final selected = a.device.id == _sel;
    // الشارة نصٌّ أبيض فوق لونها ⇒ الأصفر بتعبئته الثابتة؛ و[_healthColor] نفسه يُكتب به الرقم ويُرسم به الجهاز فيفتح بالداكن.
    final health = _healthColor(a);
    final color = health == AppColors.warning ? AppTone.warning.solid : health;
    final flip = switch (a.shape) {
      TowerShape.dish => p.sx < 0,
      TowerShape.sector => p.sx > 0,
      _ => false,
    };
    final alert = _alerts.where((x) => x.deviceId == a.device.id).firstOrNull;
    return Positioned(
      left: p.x - box.width / 2,
      top: p.y - box.height / 2,
      child: Opacity(
        opacity: front ? 1 : 0.5,
        child: Semantics(
          button: true,
          selected: selected,
          label: tl('{0}، {1}، {2}', [a.device.name, TowerText.role(a.role), _badge(a)]),
          child: GestureDetector(
            onTap: () => _select(a.device.id),
            child: Stack(clipBehavior: Clip.none, children: [
              Container(
                decoration: selected
                    ? BoxDecoration(
                        borderRadius: BorderRadius.circular(R.check),
                        border: Border.all(color: AppColors.brand, width: 2),
                      )
                    : null,
                padding: const EdgeInsets.all(2),
                child: DeviceGlyph(shape: a.shape, size: base * scale, flip: flip, dashed: !a.fixed && front),
              ),
              // أعرض من الجهاز: السكتر نحيلٌ (٠٫٦ من ارتفاعه) فكان «18» يُقصّ إلى «1». خلف البرج بلا شارة (إلّا
              // المختار) — كانت شاراتُ الخلف تتراكب على الأماميّة.
              if (front || selected)
                Positioned(
                  top: box.height + 4,
                  left: -28,
                  right: -28,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(R.pill)),
                      child: Text(iso(_badge(a)), style: AppType.microBold(color: AppColors.onBrand), maxLines: 1),
                    ),
                  ),
                ),
              if (alert != null)
                Positioned(
                  top: -6,
                  left: -6,
                  child: Container(
                    width: 15,
                    height: 15,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: alert.tone.solid,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.surface, width: 2),
                    ),
                    child: Text('!', style: AppType.daysWordBold(color: AppColors.onBrand)),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  List<ArrangedDevice> get _cabinet =>
      [for (final a in _arranged.values) if (!a.onTower || a.azimuth == null) a]
        ..sort((x, y) => naturalCompare(x.device.name, y.device.name));

  /// الكابينة قائمةً تحت الرسم — المالك ٢٧ أكتوبر: «اجهزه السويجات ما يظهر بيها شي بعرض البرج». في الرسم رموزٌ
  /// صغيرة بلا أسماء؛ هنا الاسم والحالة وأنشط منفذ والمنافذ والطاقة، والضغط يختاره فتظهر بطاقته.
  Widget _cabinetSection() {
    final list = _cabinet;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
      child: Container(
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.border),
        )),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, Sp.xs),
            child: Row(children: [
              Icon(LucideIcons.server300, size: 16, color: AppColors.brand),
              const SizedBox(width: 6),
              Text(tl('الكابينة · {0}', [list.length]), style: AppType.bodyStrong(color: AppColors.textHi)),
              const Spacer(),
              Text(tl('السويتشات والراوترات'), style: AppType.micro(color: AppColors.textMid)),
            ]),
          ),
          for (final a in list) _cabinetRow(a),
          const SizedBox(height: Sp.xs),
        ]),
      ),
    );
  }

  Widget _cabinetRow(ArrangedDevice a) {
    final r = _readings[a.device.id];
    final selected = a.device.id == _sel;
    final live = _live(a.device);
    final olt = r?.olt;
    final facts = olt != null
        ? <String>[
            tl('المشتركون {0}/{1}', [olt.onusOnline, olt.onusTotal]),
            'PON ${olt.ponUp}/${olt.pons.length}',
            if (r?.cpu != null) tl('المعالج {0}٪', [r!.cpu]),
            if (r?.temperature != null) '${r!.temperature}°',
          ]
        : <String>[
            if (r?.busiestPort != null) '${r!.busiestPort!.name} ${TowerText.bps(r.downBps)}',
            if (r?.portsTotal != null) tl('منافذ {0}/{1}', [r!.portsUp, r.portsTotal]),
            if (r?.poeWatts != null) 'PoE ${r!.poeWatts!.toStringAsFixed(0)} W',
            if (r?.temperature != null) '${r!.temperature}°',
          ];
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: () => _select(a.device.id),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: 9),
          color: selected ? AppColors.brandSoftBg : null,
          child: Row(children: [
            SizedBox(width: 36, child: Center(child: DeviceGlyph(shape: a.shape, size: 26, color: _healthColor(a)))),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                // الاسم وحاله بسطرين حين يضيق (أضيق شاشة ×١٫٢: «لنك الجامعة (ماس…»)
                Text(a.device.name,
                    style: AppType.bodyStrong(color: AppColors.textHi), maxLines: 2, overflow: TextOverflow.ellipsis),
                Text(
                  switch (live) {
                    TowerLive.down => tl('لا يردّ'),
                    TowerLive.failing => tl('تعذّر الاتّصال'),
                    TowerLive.settings => tl('يردّ — تأكّد من إعدادات الجهاز'),
                    TowerLive.ok =>
                      r == null ? tl('يقرأ…') : (facts.isEmpty ? (a.device.model ?? TowerText.shape(a.shape)) : isoJoin(facts, ' · ')),
                  },
                  style: AppType.muted(
                    color: switch (live) {
                      TowerLive.down || TowerLive.failing => AppColors.error,
                      TowerLive.settings => AppColors.warningOnSoft,
                      TowerLive.ok => AppColors.textMid,
                    },
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ]),
            ),
            Container(width: 8, height: 8, decoration: BoxDecoration(color: _healthColor(a), shape: BoxShape.circle)),
          ]),
        ),
      ),
    );
  }

  Widget _cabinetDevice(ArrangedDevice a, Rect cab, int i, int total) {
    final col = i % 2;
    final row = i ~/ 2;
    final selected = a.device.id == _sel;
    final x = cab.left + 10 + col * 26.0;
    final y = cab.top + 8 + row * 20.0;
    return Positioned(
      left: x,
      top: y,
      child: Semantics(
        button: true,
        selected: selected,
        label: tl('{0} في الكابينة', [a.device.name]),
        child: GestureDetector(
          onTap: () => _select(a.device.id),
          child: Container(
            padding: const EdgeInsets.all(1),
            decoration: selected
                ? BoxDecoration(borderRadius: BorderRadius.circular(R.check), border: Border.all(color: AppColors.brand, width: 2))
                : null,
            child: DeviceGlyph(shape: a.shape, size: 22, color: _healthColor(a)),
          ),
        ),
      ),
    );
  }

  Widget _legend() {
    Widget row(AppTone t, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: t.fill, shape: BoxShape.circle)),
          const SizedBox(width: 5),
          Text(label, style: AppType.micro(color: AppColors.textMid)),
        ]);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(color: AppColors.bgSolid, borderRadius: BorderRadius.circular(R.sm)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        row(AppTone.success, tl('ممتاز')),
        const SizedBox(height: 3),
        row(AppTone.warning, tl('متوسّط')),
        const SizedBox(height: 3),
        row(AppTone.danger, tl('ضعيف')),
      ]),
    );
  }

  Widget _pill(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: AppColors.bgSolid, borderRadius: BorderRadius.circular(R.sm)),
        child: Text(iso(text), style: AppType.muted(color: AppColors.textHi)),
      );

  Widget _approxChip() => Semantics(
        button: true,
        child: InkWell(
          onTap: () => _openPlace(null),
          borderRadius: BorderRadius.circular(R.sm),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            decoration: Look.decor(BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(R.sm),
              border: Border.all(color: AppColors.warning),
            )),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(_canEdit ? LucideIcons.compass300 : LucideIcons.lock300, size: 14, color: AppTone.warning.onSoft),
              const SizedBox(width: 5),
              Text(tl('اتّجاهات تقريبيّة · ثبّتها'), style: AppType.pillBold(color: AppTone.warning.onSoft)),
            ]),
          ),
        ),
      );

  Widget _roundButton(IconData icon, String label, VoidCallback onTap) => Semantics(
        button: true,
        label: label,
        child: Material(
          color: AppColors.surface,
          shape: CircleBorder(side: BorderSide(color: AppColors.border)),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(width: 44, height: 44, child: Icon(icon, size: 20, color: AppColors.brand)),
          ),
        ),
      );

  // ── من الأعلى ──────────────────────────────────────────────────────────────────────────

  Widget _topView(Size size) {
    final side = math.min(size.width, size.height);
    final c = Offset(size.width / 2, size.height / 2 - 6);
    final rMax = side / 2 - 26;
    double radiusOf(ArrangedDevice a) => switch (a.level) {
          TowerLevel.upper => rMax * 0.94,
          TowerLevel.lower => rMax * 0.8,
          TowerLevel.mid => rMax * 0.58,
          TowerLevel.top => rMax * 0.94,
          TowerLevel.base => rMax * 0.4,
        };
    final radios = _arranged.values
        .where((a) => a.onTower && a.azimuth != null && a.role != TowerRole.link)
        .toList();
    final links = _arranged.values.where((a) => a.role == TowerRole.link && a.azimuth != null).toList();
    final wedges = [
      for (final a in radios)
        (
          azimuth: a.azimuth!,
          half: a.shape == TowerShape.omni ? 180 : math.min(a.beamwidth ~/ 2, a.role == TowerRole.ap ? 40 : 30),
          radius: radiusOf(a),
          color: _healthColor(a),
          selected: a.device.id == _sel,
          approx: !a.fixed,
        ),
    ];
    final cabinet = _arranged.values.where((a) => !a.onTower || a.azimuth == null).toList();
    // البطاقات الصغيرة على أشعّتها — والمتقاربة الاتّجاه تتباعد (كانت «10» فوق «4»)، بعيداً عن أزرار الكابينة أسفلاً.
    final labels = [...radios, ...links];
    final labelAt = spreadApart(
      [
        for (final a in radios) TopViewPainter.polar(c, radiusOf(a) * 0.64, a.azimuth!),
        for (final l in links) TopViewPainter.polar(c, rMax - 8, l.azimuth!),
      ],
      const Size(42, 38),
      Rect.fromLTWH(0, 0, size.width, size.height),
      obstacles: [if (cabinet.isNotEmpty) Rect.fromLTWH(0, size.height - 52, size.width, 52)],
      gap: 4,
    );
    return Stack(children: [
      Positioned.fill(
        child: Semantics(
          label: tl('اتّجاهات الأجهزة من الأعلى'),
          child: AnimatedBuilder(
            animation: _flow,
            builder: (_, __) => CustomPaint(
              painter: TopViewPainter(
                wedges: wedges,
                links: [for (final l in links) (azimuth: l.azimuth!, selected: l.device.id == _sel)],
                phase: _flow.value,
                textDirection: Directionality.of(context),
              ),
            ),
          ),
        ),
      ),
      for (var i = 0; i < labels.length; i++) _topLabel(labels[i], labelAt[i]),
      if (cabinet.isNotEmpty)
        PositionedDirectional(
          end: 12,
          bottom: 12,
          child: Wrap(spacing: 6, children: [
            for (final a in cabinet.take(3))
              _smallButton(a.device.name, a.device.id == _sel, () => _select(a.device.id)),
          ]),
        ),
    ]);
  }

  Widget _topLabel(ArrangedDevice a, Offset at) {
    final selected = a.device.id == _sel;
    final r = _readings[a.device.id];
    final num = RegExp(r'\d+').allMatches(a.device.name).map((m) => m.group(0)).lastOrNull;
    final title = a.role == TowerRole.link ? tl('لنك') : (num ?? a.device.name.characters.take(4).toString());
    final value = a.role == TowerRole.link ? (r?.downBps == null ? '—' : '${(r!.downBps! / 1e6).round()}') : (r?.clients?.toString() ?? '—');
    final alert = _alerts.where((x) => x.deviceId == a.device.id || x.otherId == a.device.id).firstOrNull;
    return Positioned(
      left: at.dx - 21,
      top: at.dy - 19,
      child: Semantics(
        button: true,
        selected: selected,
        label: tl('{0}، {1}', [a.device.name, _badge(a)]),
        child: GestureDetector(
          onTap: () => _select(a.device.id),
          child: Stack(clipBehavior: Clip.none, children: [
            Container(
              width: 42,
              height: 38,
              alignment: Alignment.center,
              decoration: Look.decor(BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(R.sm),
                border: Border.all(color: selected ? AppColors.brand : AppColors.controlBorder, width: selected ? 2 : 1),
                boxShadow: [BoxShadow(color: AppColors.scrim.withValues(alpha: 0.08), blurRadius: 2, offset: const Offset(0, 1))],
              )),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(iso(title), style: AppType.daysWord(color: AppColors.textMid), maxLines: 1),
                Text(iso(value), style: AppType.pillBold(color: _healthColor(a)), maxLines: 1),
              ]),
            ),
            if (alert != null)
              Positioned(
                top: -4,
                left: -4,
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: alert.tone.fill,
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.surface, width: 2),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _smallButton(String label, bool selected, VoidCallback onTap) => Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(R.sm),
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: Look.decor(BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(R.sm),
              border: Border.all(color: selected ? AppColors.brand : AppColors.controlBorder, width: selected ? 2 : 1),
            )),
            child: Text(iso(label), style: AppType.body(color: AppColors.textHi)),
          ),
        ),
      );

  // ── القائمة ────────────────────────────────────────────────────────────────────────────

  Widget _listView() {
    final rows = _arranged.values.where((a) => a.role != TowerRole.cabinet).toList();
    int key(ArrangedDevice a) {
      final r = _readings[a.device.id];
      return switch (_sort) {
        _Sort.clients => -(r?.clients ?? -1),
        _Sort.quality => r?.quality ?? 999,
        _Sort.traffic => -(r?.downBps ?? -1),
        _Sort.signal => r?.signal ?? 999,
      };
    }

    rows.sort((x, y) {
      final c = key(x).compareTo(key(y));
      return c != 0 ? c : naturalCompare(x.device.name, y.device.name);
    });
    Widget sortChip(_Sort s, String label) {
      final on = _sort == s;
      return Padding(
        padding: const EdgeInsetsDirectional.only(end: 6),
        child: Semantics(
          button: true,
          selected: on,
          child: InkWell(
            onTap: () => setState(() => _sort = s),
            borderRadius: BorderRadius.circular(R.pill),
            child: Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 11),
              alignment: Alignment.center,
              decoration: Look.decor(BoxDecoration(
                color: on ? AppColors.brand : AppColors.surface,
                borderRadius: BorderRadius.circular(R.pill),
                border: Border.all(color: on ? AppColors.brand : AppColors.controlBorder),
              )),
              child: Text(label, style: AppType.pillBold(color: on ? AppColors.onBrand : AppColors.textHi)),
            ),
          ),
        ),
      );
    }

    final head = AppType.micro(color: AppColors.textMid);
    return Column(children: [
      SizedBox(
        height: 48,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          children: [
            Center(child: Text(tl('رتّب حسب  '), style: AppType.muted(color: AppColors.textMid))),
            sortChip(_Sort.clients, tl('المشتركين')),
            sortChip(_Sort.quality, 'CCQ'),
            sortChip(_Sort.traffic, tl('حركة البيانات')),
            sortChip(_Sort.signal, tl('الإشارة')),
          ],
        ),
      ),
      Container(
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.border))),
        child: Row(children: [
          Expanded(child: Text(tl('الجهاز'), style: head)),
          SizedBox(width: 40, child: Text(tl('مشترك'), style: head, textAlign: TextAlign.center)),
          SizedBox(width: 44, child: Text('CCQ', style: head, textAlign: TextAlign.center)),
          SizedBox(width: 62, child: Text(tl('الحركة'), style: head, textAlign: TextAlign.center)),
          SizedBox(width: 46, child: Text(tl('إشارة'), style: head, textAlign: TextAlign.center)),
        ]),
      ),
      Expanded(
        child: ListView.builder(
          itemCount: rows.length,
          itemBuilder: (_, i) {
            final a = rows[i];
            final r = _readings[a.device.id];
            final selected = a.device.id == _sel;
            final q = r?.quality;
            return Semantics(
              button: true,
              selected: selected,
              child: InkWell(
                onTap: () => _select(a.device.id),
                child: Container(
                  height: 40,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: selected ? AppColors.brandSoftBg : null,
                    border: Border(bottom: BorderSide(color: AppColors.divider)),
                  ),
                  child: Row(children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(children: [
                          TextSpan(text: a.device.name, style: AppType.bodyStrong(color: AppColors.textHi)),
                          TextSpan(
                            text: a.azimuth == null ? '' : ' · ${TowerText.dir(a.azimuth!)}',
                            style: AppType.body(color: AppColors.textMid),
                          ),
                        ]),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    SizedBox(
                      width: 40,
                      child: Text(r?.clients?.toString() ?? '—', textAlign: TextAlign.center, style: AppType.body(color: AppColors.textHi)),
                    ),
                    SizedBox(
                      width: 44,
                      child: Text(
                        q == null ? '—' : tl('{0}٪', [q]),
                        textAlign: TextAlign.center,
                        style: AppType.bodyBold(color: q == null ? AppColors.textMid : Grade.percentHigherBetter(q).fill),
                      ),
                    ),
                    SizedBox(
                      width: 62,
                      child: Text(iso(TowerText.bps(r?.downBps)), textAlign: TextAlign.center, style: AppType.body(color: AppColors.textHi)),
                    ),
                    SizedBox(
                      width: 46,
                      child: Text(iso(r?.signal?.toString() ?? '—'), textAlign: TextAlign.center, style: AppType.body(color: AppColors.textMid)),
                    ),
                  ]),
                ),
              ),
            );
          },
        ),
      ),
    ]);
  }

  // ── بطاقة الجهاز المختار ────────────────────────────────────────────────────────────────

  Widget _deviceCard(ArrangedDevice a) {
    final d = a.device;
    final r = _readings[d.id];
    final alert = _alerts.where((x) => x.deviceId == d.id).firstOrNull;
    final live = _live(d);
    final olt = r?.olt;
    final AppTone tone = switch (live) {
      TowerLive.down || TowerLive.failing => AppTone.danger,
      // يردّ على فحص البرج بعد فشل قراءته — إعداداته.
      TowerLive.settings => AppTone.warning,
      TowerLive.ok => olt != null
          ? (olt.onlinePct == null ? AppTone.neutral : Grade.percentHigherBetter(olt.onlinePct))
          : (a.role == TowerRole.link
              ? Grade.signal(r?.signal)
              : (r?.quality == null ? AppTone.neutral : Grade.percentHigherBetter(r!.quality))),
    };
    final healthText = switch (live) {
      TowerLive.down => tl('لا يردّ'),
      // قراءته تفشل ولم يجب فحص الوصول بعد — لا «يردّ» قبل حكمه.
      TowerLive.failing => tl('تعذّر الاتّصال'),
      TowerLive.settings => tl('تحقّق من الإعدادات'),
      TowerLive.ok => switch (tone) {
          AppTone.success => tl('ممتاز'),
          AppTone.warning => tl('متوسّط'),
          AppTone.danger => tl('ضعيف'),
          _ => r == null ? tl('يقرأ…') : tl('طبيعي'),
        },
    };
    final where = a.azimuth == null
        ? TowerText.level(a.level)
        : '${TowerText.level(a.level)} · ${TowerText.dir(a.azimuth!)} ${a.azimuth}° · ${TowerText.source(a.azimuthSource)}';

    final readings = <(String, String)>[];
    final info = <(String, String, Color?)>[];
    switch (a.role) {
      case TowerRole.link:
        readings.addAll([
          (tl('التحميل'), TowerText.bps(r?.downBps)),
          (tl('الرفع'), TowerText.bps(r?.upBps)),
          (tl('الإشارة'), r?.signal == null ? '—' : '${r!.signal} dBm'),
          ('CCQ', r?.quality == null ? '—' : tl('{0}٪', [r!.quality])),
        ]);
      case TowerRole.sector:
      case TowerRole.ap:
        readings.addAll([
          (tl('المشتركون'), r?.clients?.toString() ?? '—'),
          ('CCQ', r?.quality == null ? '—' : tl('{0}٪', [r!.quality])),
          (tl('الإشارة'), r?.signal == null ? '—' : '${r!.signal} dBm'),
          (tl('حركة البيانات'), TowerText.bps(r?.downBps)),
        ]);
      case TowerRole.cabinet when olt != null:
        // الأولت: مشتركو الفايبر ومنافذ PON — من لقطة البنية نفسها التي تملأ بطاقة الجدار.
        readings.addAll([
          (tl('المشتركون'), '${olt.onusOnline}/${olt.onusTotal}'),
          (tl('منافذ PON'), '${olt.ponUp}/${olt.pons.length}'),
          (tl('المعالج'), r?.cpu == null ? '—' : tl('{0}٪', [r!.cpu])),
          (tl('الحرارة'), r?.temperature == null ? '—' : '${r!.temperature}°'),
        ]);
      case TowerRole.cabinet:
        readings.addAll([
          (tl('المعالج'), r?.cpu == null ? '—' : tl('{0}٪', [r!.cpu])),
          (tl('الحرارة'), r?.temperature == null ? '—' : '${r!.temperature}°'),
          (tl('أنشط منفذ'), TowerText.bps(r?.downBps)),
          (tl('يعمل منذ'), TowerText.uptime(r?.uptime)),
        ]);
    }
    if (olt != null) {
      final pct = olt.onlinePct;
      info.addAll([
        (tl('المتّصلون'), pct == null ? '—' : tl('{0}٪', [pct.round()]), pct == null ? null : Grade.percentHigherBetter(pct).fill),
        (tl('منافذ الربط'), olt.uplinksTotal == 0 ? '—' : '${olt.uplinksUp}/${olt.uplinksTotal}', null),
        (tl('الذاكرة'), olt.ramMb == null ? '—' : '${olt.ramMb} MB', null),
        (tl('يعمل منذ'), TowerText.uptime(r?.uptime), null),
      ]);
    } else if (a.role != TowerRole.cabinet) {
      info.addAll([
        (tl('التردّد MHz'), r?.frequency?.toString() ?? '—', null),
        (tl('العرض MHz'), r?.channelWidth?.toString() ?? '—', null),
        (tl('المنفذ'), r?.linkSpeed ?? '—', r?.linkSpeed == null ? null : Grade.linkSpeedText(r!.linkSpeed!).fill),
        (tl('يعمل منذ'), TowerText.uptime(r?.uptime), null),
      ]);
    } else {
      // السويج والراوتر: المنافذ وأنشطها والطاقة (المالك ٢٧ أكتوبر: «السويجات ما يظهر بيها شي»).
      final bp = r?.busiestPort;
      info.addAll([
        (tl('المنافذ العاملة'), r?.portsTotal == null ? '—' : '${r!.portsUp}/${r.portsTotal}', null),
        (tl('المنفذ الأنشط'), bp == null ? '—' : bp.name, null),
        (tl('استهلاك PoE'), r?.poeWatts == null ? '—' : '${r!.poeWatts!.toStringAsFixed(1)} W', null),
        (tl('الفولتيّة'), r?.voltage == null ? '—' : '${r!.voltage!.toStringAsFixed(1)} V',
            r?.voltage == null ? null : Grade.voltage(r!.voltage).fill),
      ]);
    }
    // كلّ المتّصلين — الأضعف إشارةً أوّلاً ومن لا قراءة إشارةٍ له آخراً. كانت «أضعف ٣» وحدها فقال البرج «٥ مشتركين» وعرض ثلاثة
    // (بلاغ المالك ٢٨ أكتوبر).
    final weakest = [...?r?.peers]..sort((x, y) {
        final a = x.agentSignal, b = y.agentSignal;
        if (a == null && b == null) return 0;
        if (a == null) return 1;
        if (b == null) return -1;
        return a.compareTo(b);
      });
    final peersOpen = _peersOpen.contains(d.id);
    final shownPeers = peersOpen || weakest.length <= _peersFold ? weakest : weakest.take(_peersFold).toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
      child: Container(
        padding: const EdgeInsets.all(Sp.md),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.border),
        )),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // الحال بجانب الاسم ما اتّسع، وإلّا تحته — أضيق شاشة ×١٫٢ كانت حبّة «تحقّق من الإعدادات» تأكل العرض فيُقصّ الاسم
          LayoutBuilder(builder: (context, c) {
            final pill = Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(color: tone.solid, borderRadius: BorderRadius.circular(R.pill)),
              child: Text(healthText, style: AppType.pillBold(color: AppColors.onBrand)),
            );
            double w(String text, TextStyle st) {
              final tp = TextPainter(
                text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(st)),
                textDirection: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
                maxLines: 1,
              )..layout();
              final x = tp.width;
              tp.dispose();
              return x;
            }

            final room = c.maxWidth - 44 - 10 - 8 - (w(healthText, AppType.pillBold()) + 18);
            final beside = room >= 90 && room * 2 >= w(d.name, AppType.cardTitleBold()) * 1.15;
            return Row(crossAxisAlignment: beside ? CrossAxisAlignment.center : CrossAxisAlignment.start, children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: AppColors.brandSoftBg, borderRadius: BorderRadius.circular(R.chip)),
                child: DeviceGlyph(shape: a.shape, size: 26, color: AppColors.brand),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  // الاسم والطراز بسطرين حين يضيق (أضيق شاشة ×١٫٢: «لنك الجامعة (ماس…»)
                  Text(d.name, style: AppType.cardTitleBold(color: AppColors.textHi), maxLines: 2, overflow: TextOverflow.ellipsis),
                  Text(iso('${d.model ?? NetworkDeviceLabels.brandLabel(d.brand)} · ${TowerText.shape(a.shape)}'),
                      style: AppType.muted(color: AppColors.textMid), maxLines: 2, overflow: TextOverflow.ellipsis),
                  Text(iso(where), style: AppType.muted(color: AppColors.textMid), maxLines: 3, overflow: TextOverflow.ellipsis),
                  if (!beside) ...[const SizedBox(height: 6), pill],
                ]),
              ),
              if (beside) ...[const SizedBox(width: 8), pill],
            ]);
          }),
          if (alert != null) ...[
            const SizedBox(height: Sp.md),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              decoration: BoxDecoration(color: alert.tone.softBg, borderRadius: BorderRadius.circular(R.sm)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(LucideIcons.triangleAlert300, size: 16, color: alert.tone.onSoft),
                const SizedBox(width: 8),
                Expanded(child: Text(iso(alert.detail), style: AppType.bodyStrong(color: alert.tone.onSoft))),
              ]),
            ),
          ],
          if (a.nameSaysSectorButLink) ...[
            const SizedBox(height: Sp.sm),
            Text(tl('اسمه «سكتر» لكن عليه طرفٌ واحد، فرسمناه لنك. يمكنك تغييره من «مكان الجهاز».'),
                style: AppType.muted(color: AppColors.textMid)),
          ],
          const SizedBox(height: Sp.md),
          _grid([for (final x in readings) _cell(x.$1, x.$2, filled: true)]),
          if (info.isNotEmpty) ...[
            const SizedBox(height: 6),
            _grid([for (final x in info) _cell(x.$1, x.$2, color: x.$3)]),
          ],
          if (olt != null && olt.pons.isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            Text(tl('منافذ PON ({0}) — المتّصلون من المسجَّلين', [olt.pons.length]), style: AppType.bodyStrong(color: AppColors.textHi)),
            const SizedBox(height: 4),
            for (final p in olt.pons) _ponRow(p),
          ],
          if (a.role == TowerRole.sector || a.role == TowerRole.ap) ...[
            const SizedBox(height: Sp.md),
            Text(weakest.isEmpty ? tl('المشتركون المتّصلون') : tl('المشتركون المتّصلون ({0}) — الأضعف إشارةً أوّلاً', [weakest.length]),
                style: AppType.bodyStrong(color: AppColors.textHi)),
            const SizedBox(height: 4),
            if (weakest.isEmpty)
              Text(r == null ? tl('نقرأ الجهاز…') : tl('لا مشتركين متّصلين الآن'), style: AppType.muted(color: AppColors.textMid))
            else ...[
              for (final p in shownPeers) _peerRow(p),
              if (weakest.length > _peersFold)
                TextButton(
                  onPressed: () => setState(() => peersOpen ? _peersOpen.remove(d.id) : _peersOpen.add(d.id)),
                  child: Text(peersOpen ? tl('أقلّ') : tl('عرض الكلّ ({0})', [weakest.length])),
                ),
            ],
          ],
          const SizedBox(height: Sp.md),
          Row(children: [
            Expanded(
              child: _cardButton(
                _canEdit ? tl('عدّل مكانه') : tl('عدّل مكانه'),
                icon: _canEdit ? LucideIcons.compass300 : LucideIcons.lock300,
                onTap: () => _openPlace(d.id),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(child: _cardButton(tl('صفحة الجهاز'), primary: true, onTap: () => _openDevice(d))),
          ]),
        ]),
      ),
    );
  }

  Widget _grid(List<Widget> cells) => Row(children: [
        for (var i = 0; i < cells.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(child: cells[i]),
        ],
      ]);

  Widget _cell(String label, String value, {bool filled = false, Color? color}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
        decoration: BoxDecoration(
          color: filled ? AppColors.bg : null,
          borderRadius: BorderRadius.circular(R.sm),
          border: filled ? null : Border.all(color: AppColors.border),
        ),
        child: Column(children: [
          // التسمية تصغر لتتّسع بالخانة («التردّد MHz» بأضيق شاشة) كالقيمة تحتها
          FitLine(
            alignment: Alignment.center,
            child: Text(label, style: AppType.micro(color: AppColors.textMid), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(iso(value), style: AppType.rowValue(color: color ?? AppColors.textHi), maxLines: 1),
          ),
        ]),
      );

  Widget _peerRow(PeerLink p) {
    final tone = Grade.signal(p.agentSignal);
    // CCQ والسرعتان (المالك ٤ نوفمبر: «المفترض ccq وريت هم») سطراً ثانياً — بجانب الاسم كانت تأكله على الهاتف الضيّق
    final rx = (p.rxRate ?? 0) > 0 ? p.rxRate : null;
    final tx = (p.txRate ?? 0) > 0 ? p.txRate : null;
    final second = [
      if (p.hasCcq) tl('CCQ {0}٪', [p.ccq]),
      if (rx != null || tx != null) '${rx != null ? '↓$rx' : ''}${rx != null && tx != null ? ' ' : ''}${tx != null ? '↑$tx' : ''} Mbps',
    ].join(' · ');
    return Container(
      constraints: const BoxConstraints(minHeight: 32),
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: AppColors.bgSolid, borderRadius: BorderRadius.circular(R.sm)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Expanded(child: Text(iso(p.name), style: AppType.body(color: AppColors.textHi), maxLines: 1, overflow: TextOverflow.ellipsis)),
          // بلا قراءة إشارة ⇒ «—» لا «null dBm» (القائمة صارت تضمّهم آخراً).
          Text(iso(p.signalPair == null ? '—' : '${p.signalPair} dBm'), style: AppType.bodyBold(color: p.agentSignal == null ? AppColors.textLow : tone.fill)),
        ]),
        if (second.isNotEmpty)
          Text(iso(second), style: AppType.muted(color: AppColors.textMid), maxLines: 1, overflow: TextOverflow.ellipsis),
      ]),
    );
  }

  /// منفذ PON: حالته والمتّصلون من المسجَّلين عليه بشريطٍ ملوّن (المطفأ أحمر، وبلا مشتركين «—»).
  Widget _ponRow(({String label, bool up, int online, int total}) p) {
    final pct = p.total == 0 ? null : p.online * 100 / p.total;
    final color = !p.up ? AppColors.error : (pct == null ? AppColors.textLow : Grade.percentHigherBetter(pct).fill);
    return Container(
      height: 34,
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(color: AppColors.bgSolid, borderRadius: BorderRadius.circular(R.sm)),
      child: Row(children: [
        SizedBox(width: 74, child: Text(iso(p.label), style: AppType.bodyBold(color: AppColors.textHi), maxLines: 1)),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(R.pill),
            child: LinearProgressIndicator(
              value: pct == null ? 0 : pct / 100,
              minHeight: 6,
              color: color,
              backgroundColor: AppColors.border,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Text(iso(!p.up ? tl('مطفأ') : (p.total == 0 ? '—' : '${p.online}/${p.total}')), style: AppType.bodyBold(color: color)),
      ]),
    );
  }

  Widget _cardButton(String label, {IconData? icon, bool primary = false, required VoidCallback onTap}) => Semantics(
        button: true,
        child: Material(
          color: primary ? AppColors.brand : AppColors.surface,
          borderRadius: BorderRadius.circular(R.md),
          child: InkWell(
            borderRadius: BorderRadius.circular(R.md),
            onTap: onTap,
            child: Container(
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(R.md),
                border: Border.all(color: primary ? AppColors.brand : AppColors.controlBorder),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[
                  Icon(icon, size: 16, color: primary ? AppColors.onBrand : AppColors.brand),
                  const SizedBox(width: 6),
                ],
                Text(label, style: AppType.bodyBold(color: primary ? AppColors.onBrand : AppColors.brand)),
              ]),
            ),
          ),
        ),
      );
}
