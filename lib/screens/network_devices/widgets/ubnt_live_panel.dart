import 'dart:async';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/network_devices_api.dart';
import '../../../api/ubnt_api.dart';
import '../../../models/network_device.dart';
import '../../../services/device_stats_cache.dart';
import '../../../services/device_read_health.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import 'expandable_section.dart';
import '_grade.dart';
import '../../../theme/typography.dart';
import '../detected_model.dart';
import '../../../core/util/error_text.dart';
import '../../desktop/desk_widgets.dart';
import '../../../core/widgets/copyable.dart';
import 'device_ip_link.dart';
import '../../../core/platform/desktop_layout.dart';
import '../../../core/util/bidi.dart';
import 'desk_device_kit.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Panel للمراقبة الحيّة لجهاز UBNT airMax/airFiber.
/// التركيز على **wireless quality** (signal/SNR) لأنه المهم في PtP/PtMP.
class UbntLivePanel extends StatefulWidget {
  final NetworkDevice device;

  /// callback يُطلق مرّة واحدة حين نكتشف من الـstats أن الجهاز فعلاً
  /// airFiber 60 (رغم أن الـdevice.model ما مذكور فيه). الـcaller
  /// (details screen) يستخدمها ليبدّل للـAirFiber60LivePanel.
  /// 2026-08-18.
  final VoidCallback? onAirFiber60Detected;

  /// بعد كلّ قراءةٍ ناجحة: عدد المتّصلين عليه إن كان بوضع AP (وإلّا صفر) — صفحة الجهاز تعرف به أنّه سكتر فتعرض «وضع التوزيع».
  final ValueChanged<int>? onApClients;
  const UbntLivePanel(
      {super.key, required this.device, this.onAirFiber60Detected, this.onApClients});

  @override
  State<UbntLivePanel> createState() => _UbntLivePanelState();
}

class _UbntLivePanelState extends State<UbntLivePanel> {
  UbntStats? _stats;

  /// المعروض القراءةُ الأولى السريعة (بعد mca-status) والكاملة في الطريق — نسبة المعالج تُقاس في الكاملة (نافذة /proc/stat)،
  /// فغيابها الآن «يُقاس…» لا «لم تُقرأ».
  bool _partial = false;
  bool _loading = false;
  String? _error;
  Timer? _timer;
  bool _monitoring = false;
  DateTime? _lastFetch;

  // rate tracking للـinterfaces
  final Map<String, _BytesPoint> _lastBytes = {};
  final Map<String, _IfaceRate> _rates = {};

  /// history للـtraffic (أعلى interface بكل جولة) — للـgraph
  /// 30 samples × 15s ≈ 7 دقائق تاريخ. مماثل لـMikrotik.
  final List<_TrafficSample> _history = [];
  static const int _maxHistory = 30;

  /// 2026-08-18: local guard — الـcallback onAirFiber60Detected تُطلق
  /// مرّة واحدة فقط عبر lifecycle الـpanel (بدل كل fetch بعد الاكتشاف).
  bool _af60Notified = false;

  /// 2026-08-20: sticky snapshot لآخر stations معروفة (مثل Mikrotik).
  /// يمنع اختفاء "قسم العملاء" عند refresh عابر يرجع wstalist فارغ
  /// (permission glitch، SSH timeout، firmware ذُبذبة).
  List<UbntStation> _stickyStations = const [];

  /// نبضة الشاشة المفتوحة.
  ///
  /// 🐛 ملاحظة المستخدم ٢٠٢٦-٠٩-٠٢: «فترة التحديث تتأخّر هواي».
  ///
  /// وكانت خمس عشرة ثانية — وهي مناسبةٌ لمسحٍ جماعيّ، لا لشاشةٍ يقف
  /// أمامها المستخدم ينظر إلى **جهازٍ واحد**. الجلسة هنا لا تُزاحم
  /// أحداً: لا سقف ستّ خانات ولا ثمانون جهازاً — جهازٌ واحد وشاشةٌ
  /// مفتوحة.
  ///
  /// ⚠️ ولا نهبط إلى ثمانٍ كميكروتك: جلستُه عبر الـAPI الثنائيّ
  /// بأجزاء الثانية، وجلسة SSH/SNMP هنا أثقل — نبضةٌ أسرع من زمن
  /// الجلسة تُنتج طابوراً لا تحديثاً.
  static const _refreshInterval = Duration(seconds: 10);

  @override
  void initState() {
    super.initState();
    // ── بذرةٌ من المخزن ────────────────────────────────────────────
    //
    // 🐛 بلاغ ٢٠٢٦-٠٩-٠٢: «بكلّ جهاز أنقر عليه لازم يعيد إرسال الطلب،
    // وهذا مزعج. هو كلّهن طلب واحد، مفروض يجلب كلّ المعلومات ويبقى
    // يحافظها — وقت ما أنقر على الكارت تطلع لي».
    //
    // «نظرة عامّة» فتحت جلسةً لهذا الجهاز قبل قليل وحفظت حمولتها.
    // نعرضها فوراً ثمّ نُحدّث في الخلفيّة — فالنقر يُظهر بيانات لا
    // دوّاراً، والجلسة الثانية تصحّح ما شاخ منها.
    //
    // والنوع مفحوص داخل المخزن: جهازٌ غُيّرت علامته يحمل حمولةً من
    // النوع القديم، وبذرُها هنا ترمي.
    _stats = DeviceStatsCache.instance.seedFor<UbntStats>(widget.device.id);
    // ⚠️ وعمرُها الحقيقيّ معها.
    //
    // 🐛 تحذير المستخدم ٢٠٢٦-٠٩-٠٢: «المعلومات الحيّة ما تتغيّر، تبقى
    // ثابتة». والبذرة لقطةٌ قد يبلغ عمرها دقيقتين، وكانت تُعرض تحت
    // شارة «مباشر» كأنّها الآن.
    //
    // فنُورّث لحظتَها لا لحظتنا: الشارة تقول «قبل ٤٥ث» صادقةً، ثمّ
    // تهبط إلى «قبل ٠ث» حين يصل جلبُنا بعد جزءٍ من الثانية.
    // رقمٌ قديمٌ **معلومُ القِدَم** أمانة؛ ومعروضٌ كأنّه الآن كذبة.
    final seedAge = DeviceStatsCache.instance.ageOf(widget.device.id);
    if (_stats != null && seedAge != null) {
      _lastFetch = DateTime.now().subtract(seedAge);
    }
    _startMonitoring();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _startMonitoring() async {
    setState(() => _monitoring = true);
    await _fetch();
    if (!mounted) return; // أُغلقت أثناء أوّل قراءة (بطيئةٌ عبر الـVPN): لا مؤقّت دوريّ يتيم بعدها — ٢١ ديسمبر
    _timer?.cancel();
    _timer = Timer.periodic(_refreshInterval, (_) => _fetch());
  }

  void _stopMonitoring() {
    _timer?.cancel();
    setState(() => _monitoring = false);
  }

  Future<void> _fetch() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final creds = await NetworkDevicesApi.getCredentials(widget.device.id);
      final user = (creds['user'] ?? '').toString();
      final pass = (creds['pass'] ?? '').toString();
      if (user.isEmpty || pass.isEmpty) {
        throw UbntException(tl('لم يتم إعداد credentials للجهاز'));
      }
      // 2026-08-18: partial فقط لأوّل تحميل — refresh لا يستفيد منه لأنّ
      // partial يفرغ stations/interfaces مؤقّتاً → ExpandableSections تختفي
      // → تفقد حالتها (expanded/collapsed) → تُرندَر بالوضع الافتراضي.
      // نفس bug AF60 الي أصلحته سابقاً.
      final isFirstLoad = _stats == null;
      final stats = await UbntApi.fetchStats(
        ip: widget.device.ip,
        port: widget.device.apiPort ?? 22, // SSH default
        user: user,
        pass: pass,
        // ⚡ Tier 1 partial بعد mca-status (~500ms-1s): CPU/RAM/temp/signal
        // بدل انتظار wstalist + ifconfig + link speeds (~2-3s كامل)
        // ⚠️ **لا** نلمس _lastFetch/_lastBytes هنا (نفس bug Mikrotik السابق —
        // rate calc يستعمل elapsed مغلوط).
        onPartialReady: isFirstLoad
            ? (partial) {
                if (!mounted) return;
                setState(() {
                  _stats = partial;
                  _partial = true;
                });
              }
            : null, // ← refresh: تجاهل partial، انتظر البيانات الكاملة
      );
      if (!mounted) return;

      final now = DateTime.now();
      // احسب rates
      if (_lastFetch != null) {
        final elapsed = now.difference(_lastFetch!).inMilliseconds / 1000.0;
        if (elapsed > 0) {
          for (final iface in stats.interfaces) {
            final prev = _lastBytes[iface.ifname];
            if (prev != null &&
                iface.rxBytes != null &&
                iface.txBytes != null) {
              final dRx = iface.rxBytes! - prev.rxBytes;
              final dTx = iface.txBytes! - prev.txBytes;
              if (dRx >= 0 && dTx >= 0) {
                _rates[iface.ifname] = _IfaceRate(
                  rxBps: (dRx * 8 / elapsed).round(),
                  txBps: (dTx * 8 / elapsed).round(),
                );
              }
            }
          }
        }
      }
      for (final iface in stats.interfaces) {
        if (iface.rxBytes != null && iface.txBytes != null) {
          _lastBytes[iface.ifname] = _BytesPoint(
            rxBytes: iface.rxBytes!,
            txBytes: iface.txBytes!,
          );
        }
      }
      // 2026-08-18: أضف sample لـtraffic graph — أعلى interface هذه الجولة
      // (نفس نمط Mikrotik). لا نُضيف قبل _lastFetch لأنّ الـrates لسّه 0.
      if (_lastFetch != null) {
        int maxRx = 0, maxTx = 0;
        for (final iface in _headlinePool(stats.interfaces)) {
          final r = _rates[iface.ifname];
          if (r != null) {
            if (r.rxBps > maxRx) maxRx = r.rxBps;
            if (r.txBps > maxTx) maxTx = r.txBps;
          }
        }
        _history.add(_TrafficSample(at: now, rxBps: maxRx, txBps: maxTx));
        if (_history.length > _maxHistory) _history.removeAt(0);
      }

      // 2026-08-20: sticky stations — keep last known non-empty snapshot
      // إذا wstalist رجع فارغاً عابراً (permission، SSH glitch)، UI يبقى
      // يعرض آخر عملاء بدل ما القسم يختفي. صفّرها فقط لو wireless غاب
      // كلياً (الجهاز ما عاد AP).
      final freshStations = stats.stations;
      final noWireless = stats.wireless == null;
      _stickyStations = noWireless
          ? const <UbntStation>[]
          : (freshStations.isNotEmpty ? freshStations : _stickyStations);

      widget.onApClients?.call(stats.isAp ? stats.stations.length : 0);
      setState(() {
        _stats = stats;
        _partial = false;
        DeviceStatsCache.instance.putRaw(widget.device.id, stats);
        _loading = false;
        _error = null;
        _lastFetch = now;
      });
      DeviceReadHealth.instance.ok(widget.device.id);
      // airOS يُبلّغ الطراز في `devmodel` — أدقّ من «AirMax» التي
      // يكتبها المدير (خطّ منتجات لا موديل).
      DetectedModel.save(widget.device, stats.host.devmodel);
      // 2026-08-18: كشف AF60 من الـstats — مرّة واحدة فقط عبر lifecycle.
      // كنا نطلق الـcallback كل fetch (بين إطلاقها وrebuild+dispose، أي
      // fetch جارٍ سيُطلقها ثانية). local flag يمنع الإطلاق المتكرّر.
      if (!_af60Notified &&
          stats.isAirFiber60 &&
          widget.onAirFiber60Detected != null) {
        _af60Notified = true;
        widget.onAirFiber60Detected!();
      }
    } catch (e) {
      final msg = e is UbntException ? e.message : humanError(e);
      DeviceReadHealth.instance.failed(widget.device.id, msg);
      if (!mounted) return;
      setState(() {
        _error = msg;
        _partial = false;
        _loading = false;
      });
    }
  }

  /// سطر خانة المعالج حين لا نسبة: القراءة الكاملة في الطريق ⇒ «يُقاس…»، وإلّا «لم تُقرأ».
  String? _cpuSub(int? cpu) => cpu != null ? null : (_partial ? tl('يُقاس…') : tl('لم تُقرأ'));

  @override
  Widget build(BuildContext context) {
    if (_stats == null && _error == null) {
      return _connectingBox();
    }
    // 2026-08-18: أُعيد بناء البانل بنمط "كل قسم في كارت منفصل" مطابق
    // لـAirFiber60LivePanel + mode-aware ordering:
    //   - PtP link (Station mode): إشارة كبيرة + التركيز على peer واحد
    //   - PtMP AP mode: mode chip + التركيز على قائمة العملاء
    final s = _stats;
    if (s != null && DesktopScope.of(context)) return _deskBuild(s);
    final isAp = s?.isAp ?? false;
    final isStation = s?.isStation ?? false;
    return Column(children: [
      // Header (control bar — pause/refresh/آخر تحديث)
      _cardWrapper(child: _header()),
      if (_error != null) ...[
        const SizedBox(height: Sp.md),
        _cardWrapper(child: _errorBox()),
      ],
      if (s != null) ...[
        // Board banner (airOS / airFiber badge + uptime + mode indicator)
        const SizedBox(height: Sp.md),
        _cardWrapper(child: _boardBanner()),
        // Mode indicator (PtP link / PtMP access point) — 2026-08-18
        if (isAp || isStation) ...[
          const SizedBox(height: Sp.md),
          _cardWrapper(child: _modeIndicator(isAp: isAp)),
        ],
        // System metrics (Uptime / حرارة / CPU)
        const SizedBox(height: Sp.md),
        _cardWrapper(child: _systemMetrics()),
        // Signal hero — لو فيه wireless. حجم أكبر لـPtP (peer link)،
        // أصغر لـPtMP (فيه clients متعدّدين — القسم مو الأهم)
        if (s.wireless != null) ...[
          const SizedBox(height: Sp.md),
          _cardWrapper(child: _signalHero(s.wireless!, ap: s.isAp ? _stickyStations : null, sectorCcq: s.sectorCcq)),
        ],
        // Traffic graph — widget مستقلّ مع KeepAlive → state ينجو من
        // parent rebuilds (كان يختفي/يعود على كل refresh قبل الإصلاح).
        // ValueKey('ubnt-graph-<id>') يضمن نفس الـState instance عبر builds.
        if (_history.length >= 2) ...[
          const SizedBox(height: Sp.md),
          _TrafficGraphCard(
            key: ValueKey('ubnt-graph-${widget.device.id}'),
            history: List.unmodifiable(_history),
            cardWrapper: _cardWrapper,
          ),
        ],
        // Expandable sections — للـPtMP نُظهر Stations أوّلاً (الأهم)
        ..._buildExpandables(),
      ],
    ]);
  }

  // ══════════════════════════════════════════════════════════════
  // الحاسبة — كصفحة المايكروتك: الحقائق في شريط، والأرقام كبيرةً في صفّ، والرسم بنافذةٍ ثابتة،
  // والعملاء والواجهات جداول (المالك ٢٤ أكتوبر: «بشكل حاسبة وليس موبايل»). الهاتف كما هو.
  // ══════════════════════════════════════════════════════════════
  Widget _deskBuild(UbntStats s) {
    final h = s.host;
    final w = s.wireless;
    return Column(children: [
      DeskPanelCard(children: [
        _header(),
        if (_error != null) _errorBox(),
        DeskFactsBanner(facts: [
          (icon: LucideIcons.radioTower300, label: tl('الطراز'), value: h.devmodel),
          (icon: LucideIcons.package300, label: 'airOS', value: h.fwversion),
          if (h.uptime > 0) (icon: LucideIcons.clock300, label: tl('يعمل منذ'), value: deskUptimeAr(Duration(seconds: h.uptime))),
          if (w != null) (icon: LucideIcons.arrowLeftRight300, label: tl('الوضع'), value: _modeLabel(w.mode)),
          if (w != null && w.frequency > 0)
            (
              icon: LucideIcons.satellite300,
              label: tl('التردّد'),
              value: iso(isoJoin(['${w.frequency} MHz', if (w.chanbw > 0) '${w.chanbw} MHz'], ' · ')),
            ),
        ]),
        DeskTilesRow(tiles: _deskTiles(s)),
        DeskTrafficCard(
          samples: [for (final p in _history) (rx: p.rxBps, tx: p.txBps)],
          capacity: _maxHistory,
          interval: _refreshInterval,
          subtitle: tl('أعلى واجهةٍ في كلّ لحظة'),
        ),
      ]),
      ..._deskExpandables(s),
    ]);
  }

  List<Widget> _deskTiles(UbntStats s) {
    final h = s.host;
    final w = s.wireless;
    final down = _deskTopRate(rx: true), up = _deskTopRate(rx: false);
    return [
      DeskPercentTile(icon: LucideIcons.cpu300, label: tl('المعالج'), percent: h.cpuload?.toDouble(), sub: _cpuSub(h.cpuload)),
      if (s.memUsedPercent case final mem?)
        DeskPercentTile(
          icon: LucideIcons.memoryStick300,
          label: tl('الذاكرة'),
          percent: mem,
          sub: (s.memUsedMb != null && s.memTotalMb != null) ? tl('{0} من {1}', [iso('${s.memUsedMb} MB'), iso('${s.memTotalMb} MB')]) : null,
        ),
      DeskTempTile(celsius: h.temperature),
      // نقطة وصولٍ لعدّة عملاء: عددهم وأضعفهم — إشارتها وحدها متوسّطٌ لا يدلّ على أحد. الوصلة: إشارتها.
      if (s.isAp && _stickyStations.length != 1)
        _deskClientsTile()
      // نقطة وصولٍ بمحطّةٍ واحدة (وصلة PtP): كيف تستقبلنا المحطّة (tx) أوّلاً والـrx بجانبها — لا wireless.signal (٢٦ نوفمبر)
      else if (s.isAp && _stickyStations.single.agentSignal < 0)
        _deskSignalTile(_stickyStations.single.agentSignal,
            rx: _stickyStations.single.txSignal != 0 ? _stickyStations.single.signal : null)
      else if (w != null)
        _deskSignalTile(w.signal, snr: w.snr),
      DeskRateTile(down: true, bps: down?.bps, source: down?.name, measuring: _rates.isEmpty),
      DeskRateTile(down: false, bps: up?.bps, source: up?.name, measuring: _rates.isEmpty),
    ];
  }

  Widget _deskSignalTile(int dbm, {int? rx, int? snr}) => DeskMetricTile(
        icon: LucideIcons.signal300,
        label: tl('الإشارة'),
        color: Grade.signal(dbm).fill,
        value: DeskBigValue('$dbm', 'dBm', color: Grade.signal(dbm).fill),
        footer: deskSub(isoJoin([
          _signalLabel(dbm),
          if (rx != null && rx < 0 && rx != dbm) 'rx $rx',
          if (snr != null) 'SNR $snr dB',
        ], ' · ')),
      );

  Widget _deskClientsTile() {
    final list = _stickyStations;
    final weakest = list.isEmpty ? null : list.map((c) => c.agentSignal).reduce(math.min);
    return DeskMetricTile(
      icon: LucideIcons.users300,
      label: tl('العملاء'),
      color: AppColors.brand,
      value: DeskBigValue('${list.length}', ''),
      footer: weakest == null
          ? deskSub(tl('لا عملاء الآن'))
          : deskSub(tl('أضعفهم {0}', [iso('$weakest dBm')]), color: Grade.signal(weakest).fill),
    );
  }

  /// أعلى واجهةٍ تنزيلاً أو رفعاً الآن — من [_headlinePool] كالرسم.
  ({String name, int bps})? _deskTopRate({required bool rx}) {
    ({String name, int bps})? best;
    for (final i in _headlinePool()) {
      final r = _rates[i.ifname];
      if (r == null) continue;
      final v = rx ? r.rxBps : r.txBps;
      if (best == null || v > best.bps) best = (name: i.ifname, bps: v);
    }
    return best;
  }

  List<Widget> _deskExpandables(UbntStats s) {
    final id = widget.device.id;
    final w = s.wireless;
    final ifaces = s.interfaces.where(_isDataIface).toList();
    final stations = _stickyStations.isEmpty
        ? null
        : ExpandableSection(
            key: PageStorageKey('ubnt-$id-stations'),
            initiallyExpanded: true,
            header: DeskSectionHeader(
              icon: LucideIcons.users300,
              title: s.isAp ? tl('العملاء المتّصلون') : tl('الطرف الآخر'),
              count: s.isAp ? _stickyStations.length : null,
            ),
            content: RepaintBoundary(child: _deskStationsTable(_stickyStations)),
          );
    final ifaceSection = ifaces.isEmpty
        ? null
        : ExpandableSection(
            key: PageStorageKey('ubnt-$id-interfaces'),
            initiallyExpanded: true,
            header: DeskSectionHeader(icon: LucideIcons.network300, title: tl('الواجهات'), count: ifaces.length),
            content: RepaintBoundary(child: _deskInterfacesTable(ifaces)),
          );
    final wifi = w == null
        ? null
        : ExpandableSection(
            key: PageStorageKey('ubnt-$id-wireless'),
            initiallyExpanded: true,
            header: DeskSectionHeader(icon: LucideIcons.wifi300, title: tl('اللاسلكيّ')),
            content: _deskWirelessFacts(w, s.extras, s.isAp),
          );
    // نقطة الوصول: العملاء أوّلاً بعرض الصفحة؛ الوصلة: الطرف الآخر بعد الواجهات واللاسلكيّ.
    return [
      if (s.isAp && stations != null) ...[const SizedBox(height: Sp.md), stations],
      if (ifaceSection != null || wifi != null) ...[
        const SizedBox(height: Sp.md),
        deskSideBySide(ifaceSection, wifi),
      ],
      if (!s.isAp && stations != null) ...[const SizedBox(height: Sp.md), stations],
    ];
  }

  /// [ap]: جهاز بثّ — إشارته وSNR المشتقّ منها ليسا له (rx محطّةٍ أو أرضيّة الضجيج)؛ إشارات مشتركيه في قائمتهم (٢٦ نوفمبر).
  Widget _deskWirelessFacts(UbntWireless w, [List<({String k, String v})> extras = const [], bool ap = false]) {
    return DeskFactsGrid(facts: [
      if (w.essid.isNotEmpty) DeskFact(tl('اسم الشبكة (SSID)'), w.essid, ltr: true, copy: true),
      DeskFact(tl('الوضع'), _modeLabel(w.mode), ltr: true),
      DeskFact(tl('سرعة الوصلة'), '↓${w.rxRate} / ↑${w.txRate} Mbps', ltr: true),
      if (w.frequency > 0) DeskFact(tl('التردّد'), '${w.frequency} MHz', ltr: true),
      if (w.chanbw > 0) DeskFact(tl('عرض القناة'), '${w.chanbw} MHz', ltr: true),
      if (w.channel > 0) DeskFact(tl('القناة'), '${w.channel}', ltr: true),
      if (!ap && w.signal != 0) DeskFact(tl('الإشارة'), '${w.signal} dBm', ltr: true, color: Grade.signal(w.signal).fill),
      if (!ap && w.snr != null) DeskFact('SNR', '${w.snr} dB', ltr: true, color: Grade.snr(w.snr).fill),
      if (!ap && w.hasCcq) DeskFact(tl('جودة الوصلة (CCQ)'), '${w.ccq}%', ltr: true, color: Grade.percentHigherBetter(w.ccq).fill),
      // البثّ: «معدّل CCQ» كما يحسبه الجهاز (١٥ ديسمبر) — AC لا CCQ له فلا سطر (كان «جودة الوصلة» تقديراً من السعة).
      if (ap && w.apCcq > 0)
        DeskFact(tl('معدّل CCQ'), '${w.apCcq}%', ltr: true, color: Grade.percentHigherBetter(w.apCcq).fill),
      if (w.hasNoise) DeskFact(tl('الضوضاء'), '${w.noise} dBm', ltr: true),
      if (w.distance > 0)
        DeskFact(tl('المسافة'), w.distance >= 1000 ? '${(w.distance / 1000).toStringAsFixed(1)} km' : '${w.distance} m',
            ltr: true),
      // airFiber X وWave: تردّد الاستقبال والتعديل والقدرة والراديو الاحتياطيّ… (UbntStats.extras).
      for (final e in extras) DeskFact(e.k, e.v),
    ]);
  }

  /// العملاء جدولاً كـ«Registration Table»: الاسم والـIP والماك تُنسخ، وأعمدة IP وCCQ والمسافة بقدر ما يعطيه الجهاز.
  Widget _deskStationsTable(List<UbntStation> list) {
    const limit = 100;
    final ip = list.any((c) => (c.ip ?? '').isNotEmpty);
    final ccq = list.any((c) => c.ccq > 0);
    final dist = list.any((c) => (c.distanceMeters ?? 0) > 0);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DeskTable(
        columns: [
          (tl('العميل'), 4),
          if (ip) ('IP', 3),
          (tl('الماك'), 3),
          (tl('الإشارة'), 3),
          if (ccq) ('CCQ', 2),
          (tl('السرعة'), 3),
          if (dist) (tl('المسافة'), 2),
          (tl('متّصل منذ'), 2),
        ],
        rows: [
          for (final c in list.take(limit))
            [
              if ((c.hostname ?? '').isNotEmpty)
                Copyable(
                  label: tl('اسم الجهاز'),
                  value: c.hostname!,
                  child: Text(c.hostname!,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.rowValue(color: AppColors.textHi)),
                )
              else
                Text(tl('بلا اسم'), style: AppType.body(color: AppColors.textLow)),
              if (ip) (c.ip ?? '').isNotEmpty ? DeskMonoCell(c.ip!, label: 'IP') : deskDash(),
              DeskMonoCell(c.mac, label: tl('الماك')),
              DeskDotValue(value: c.signalDisplay, unit: 'dBm', color: Grade.signal(c.agentSignal).fill),
              if (ccq)
                c.ccq > 0
                    ? Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: DeskPill('${c.ccq}%', Grade.percentHigherBetter(c.ccq)))
                    : deskDash(),
              DeskRatePair(rx: c.rxRate, tx: c.txRate),
              if (dist)
                (c.distanceMeters ?? 0) > 0
                    ? Text(
                        iso(c.distanceMeters! >= 1000
                            ? '${(c.distanceMeters! / 1000).toStringAsFixed(1)} km'
                            : '${c.distanceMeters} m'),
                        style: AppType.body(color: AppColors.textBody))
                    : deskDash(),
              Text(c.connTime > 0 ? deskDurationAr(c.connTime) : '—',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textBody)),
            ],
        ],
      ),
      if (list.length > limit)
        deskMoreRows(list.length - limit, one: tl('عميلٌ آخر'), two: tl('عميلان آخران'), few: tl('عملاء آخرين'), many: tl('عميلاً آخر')),
    ]);
  }

  Widget _deskInterfacesTable(List<UbntInterface> rows) {
    int maxRx = 0, maxTx = 0;
    for (final i in rows) {
      final r = _rates[i.ifname];
      if (r != null) {
        maxRx = math.max(maxRx, r.rxBps);
        maxTx = math.max(maxTx, r.txBps);
      }
    }
    return DeskTable(
      columns: [(tl('الواجهة'), 4), (tl('الربط'), 2), (tl('الماك'), 4), (tl('التحميل ↓'), 3), (tl('الرفع ↑'), 3)],
      rows: [
        for (final i in rows)
          () {
            final up = i.plugged && i.enabled;
            final r = _rates[i.ifname];
            return <Widget>[
              DeskNameCell(
                name: i.ifname,
                sub: !i.enabled ? tl('معطّلة') : (i.plugged ? tl('تعمل') : tl('مفصولة')),
                tone: up ? AppTone.success : (i.enabled ? AppTone.danger : AppTone.neutral),
                dim: !i.enabled,
              ),
              (i.speed != null && up)
                  ? Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: DeskPill(_speedLabel(i.speed!), Grade.speedMbps(i.speed!)))
                  : deskDash(),
              i.hwaddr.isNotEmpty ? DeskMonoCell(i.hwaddr, label: tl('الماك')) : deskDash(),
              DeskRateCell(bps: r?.rxBps, down: true, max: maxRx, live: up),
              DeskRateCell(bps: r?.txBps, down: false, max: maxTx, live: up),
            ];
          }(),
      ],
    );
  }

  /// شارة تُظهر نمط عمل الجهاز — لينك PtP أم AP PtMP.
  /// 2026-08-18: طلب المستخدم — يريد فرق مرئي واضح بين الاثنين.
  Widget _modeIndicator({required bool isAp}) {
    final color = isAp
        ? AppColors.brandAccent // بنفسجي — AP يخدم عملاء
        : AppColors.info; // فيروزي — لينك PtP
    final icon = isAp ? LucideIcons.radioTower300 : LucideIcons.arrowLeftRight300;
    final title =
        isAp ? tl('نقطة وصول (Access Point)') : tl('لينك نقطة-إلى-نقطة (PtP)');
    final subtitle =
        isAp ? tl('يخدم عدة عملاء — PtMP') : tl('اتصال مباشر مع peer واحد');
    // 2026-08-20: نستعمل _stickyStations لعرض العدد كي ما يتذبذب عند refresh عابر
    final count = isAp && _stickyStations.isNotEmpty
        ? tl('{0} عميل', [_stickyStations.length])
        : null;
    return Row(children: [
      Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          shape: BoxShape.circle,
          border: Border.all(color: color.withValues(alpha: 0.3), width: 1.5),
        ),
        child: Icon(icon, color: color, size: 20),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: AppType.rowLabelBold()),
            const SizedBox(height: 2),
            Text(subtitle,
                style: AppType.muted(color: AppColors.textMid)),
          ],
        ),
      ),
      if (count != null)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(R.sm),
          ),
          child: Text(count,
              style: AppType.pillBold(color: AppColors.onBrand)),
        ),
    ]);
  }

  /// Card wrapper — نفس نمط AirFiber60LivePanel لتوحيد الشكل بين الاثنين.
  /// 2026-08-18.
  Widget _cardWrapper({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      child: child,
    );
  }

  List<Widget> _buildExpandables() {
    final s = _stats!;
    // 2026-08-18: ترتيب حسب نمط الجهاز — PtMP يُظهر Stations أوّلاً
    // (الأهم للـWISP)، PtP يُظهر Wireless details أوّلاً.
    final isAp = s.isAp;
    // 2026-08-18: PageStorageKey — يحفظ حالة expanded عبر rebuilds
    // (وحتى لو موقع القسم في الـColumn تغيّر). أساسي لأنّ refresh قد
    // يُغيّر ترتيب/وجود الأقسام (لكن الحالة تبقى محفوظة).
    final deviceId = widget.device.id;
    final wirelessSection = s.wireless == null
        ? null
        : [
            const SizedBox(height: Sp.md),
            ExpandableSection(
              key: PageStorageKey('ubnt-$deviceId-wireless'),
              initiallyExpanded: !isAp, // AP: مطويّ افتراضياً (المهمّ العملاء)
              header: Row(children: [
                Icon(LucideIcons.wifi300, size: 14, color: AppColors.brandAccent),
                const SizedBox(width: 6),
                Text(tl('تفاصيل Wireless'),
                    style: AppType.bodyBold()),
              ]),
              content: _wirelessDetails(s.wireless!, s.extras),
            ),
          ];
    // 2026-08-20: نستعمل _stickyStations بدل s.stations كي القسم لا يختفي
    // عند refresh عابر يرجع wstalist فارغاً.
    final stationsSection = _stickyStations.isEmpty
        ? null
        : [
            const SizedBox(height: Sp.md),
            ExpandableSection(
              key: PageStorageKey('ubnt-$deviceId-stations'),
              initiallyExpanded: isAp, // AP: مفتوح افتراضياً
              header: Row(children: [
                Icon(LucideIcons.users300, size: 14, color: AppColors.brandAccent),
                const SizedBox(width: 6),
                Text(
                  isAp
                      ? tl('العملاء المتّصلون ({0})', [_stickyStations.length])
                      : tl('الطرف الآخر (peer)'),
                  style: AppType.bodyBold(),
                ),
              ]),
              content: Column(children: [
                DeskRows(children: [for (final st in _stickyStations.take(20)) _stationRow(st)]),
                if (_stickyStations.length > 20)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(tl('+ {0} عميل آخر', [_stickyStations.length - 20]),
                        style: TextStyle(
                            fontSize: 10.5, height: 1.3, color: AppColors.textLow)),
                  ),
              ]),
            ),
          ];
    final ethernetSection = s.interfaces.isEmpty
        ? null
        : [
            const SizedBox(height: Sp.md),
            ExpandableSection(
              key: PageStorageKey('ubnt-$deviceId-interfaces'),
              initiallyExpanded: false, // دائماً مطويّ — معلومات ثانويّة
              header: Row(children: [
                Icon(LucideIcons.network300,
                    size: 14, color: AppColors.brandAccent),
                const SizedBox(width: 6),
                Text('Interfaces (${s.interfaces.where(_isDataIface).length})',
                    style: AppType.bodyBold()),
              ]),
              content: Column(children: [
                for (final iface in s.interfaces.where(_isDataIface))
                  _interfaceRow(iface),
              ]),
            ),
          ];
    // ترتيب mode-aware:
    // - PtMP AP: Stations أوّلاً (العملاء = الأهم) ثمّ Wireless ثمّ Ethernet
    // - PtP link: Wireless (peer info) أوّلاً ثمّ Stations (peer الوحيد) ثمّ Ethernet
    return [
      if (isAp) ...[
        if (stationsSection != null) ...stationsSection,
        if (wirelessSection != null) ...wirelessSection,
      ] else ...[
        if (wirelessSection != null) ...wirelessSection,
        if (stationsSection != null) ...stationsSection,
      ],
      if (ethernetSection != null) ...ethernetSection,
    ];
  }

  Widget _connectingBox() {
    return Container(
      padding: const EdgeInsets.all(Sp.xl),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
                strokeWidth: 2, color: AppColors.brand)),
        const SizedBox(width: 10),
        Text(tl('جارٍ الاتصال بـUBNT…'),
            style: AppType.body(color: AppColors.textMid)),
      ]),
    );
  }

  Widget _header() {
    // 2026-08-18: أُزيل الـPadding — الآن _cardWrapper يهتمّ بالـpadding
    return Row(children: [
      Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: AppColors.brandSoftBg,
          borderRadius: BorderRadius.circular(R.sm),
        ),
        child: Icon(LucideIcons.radioTower300,
            size: 16, color: AppColors.brandAccent),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tl('مراقبة حيّة (UBNT via SSH)'),
              style: AppType.bodyBold()),
          const SizedBox(height: 2),
          Row(children: [
            if (_monitoring) ...[
              // 2026-08-18: opacity pulse بدل استبدال النصّ بـ"جاري التحديث…"
              // — لتفادي ظهور الجهاز كأنّه فُصل ورجع عند كل fetch
              AnimatedOpacity(
                duration: const Duration(milliseconds: 400),
                opacity: _loading ? 0.35 : 1.0,
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                      color: AppColors.success, shape: BoxShape.circle),
                ),
              ),
              const SizedBox(width: 4),
            ],
            Text(
              _monitoring
                  ? tl('مباشر · كل {0}s', [_refreshInterval.inSeconds])
                  : tl('متوقّف'),
              style: TextStyle(fontSize: 10.5, height: 1.3, color: AppColors.textMid),
            ),
          ]),
        ]),
      ),
      IconButton(
        icon: const Icon(LucideIcons.refreshCw300, size: 16),
        onPressed: _loading ? null : _fetch,
        color: AppColors.brandAccent,
        visualDensity: VisualDensity.compact,
      ),
      IconButton(
        icon: Icon(_monitoring ? LucideIcons.pause300 : LucideIcons.play300,
            size: 16, color: _monitoring ? AppColors.error : AppColors.success),
        onPressed: _monitoring ? _stopMonitoring : _startMonitoring,
        visualDensity: VisualDensity.compact,
      ),
    ]);
  }

  Widget _errorBox() {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.dangerSoftBg,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.dangerSoftBorder),
      ),
      child: Row(children: [
        Icon(LucideIcons.triangleAlert300, size: 14, color: AppColors.error),
        const SizedBox(width: 8),
        Expanded(
            child: Text(_error!,
                style: TextStyle(
                    fontSize: 11, color: AppColors.error, height: 1.4))),
      ]),
    );
  }

  Widget _boardBanner() {
    final h = _stats!.host;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.brandSoftBg,
        borderRadius: BorderRadius.circular(R.sm),
      ),
      child: Row(children: [
        Icon(LucideIcons.radioTower300, size: 14, color: AppColors.brandAccent),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            '${h.devmodel} • airOS ${h.fwversion}',
            style: TextStyle(
                fontSize: 11, height: 1.25,
                fontWeight: FontWeight.w600,
                color: AppColors.textHi),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: AppColors.brandSoftBg,
            borderRadius: BorderRadius.circular(R.sm),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(LucideIcons.clock300, size: 9, color: AppColors.brandAccent),
            const SizedBox(width: 3),
            Text(_formatUptime(h.uptime),
                style: AppType.microBold(color: AppColors.brandAccent)),
          ]),
        ),
      ]),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // System metrics — CPU / RAM / Temperature (لو متوفّرة)
  // ══════════════════════════════════════════════════════════════
  Widget _systemMetrics() {
    final h = _stats!.host;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
              child: _percentCard(
            icon: LucideIcons.cpu300,
            label: 'CPU',
            percent: h.cpuload?.toDouble(),
            pending: _partial,
          )),
          const SizedBox(width: 8),
          Expanded(
              child: _valueCard(
            icon: LucideIcons.thermometer300,
            label: tl('حرارة'),
            value: h.temperature > 0 ? '${h.temperature}' : '—',
            unit: h.temperature > 0 ? '°C' : '',
            color: _tempColor(h.temperature),
          )),
          const SizedBox(width: 8),
          Expanded(
              child: _valueCard(
            icon: LucideIcons.clock300,
            label: 'Uptime',
            value: h.uptime > 0 ? _formatUptime(h.uptime) : '—',
            unit: '', // نضم كل النصّ في value بحجم موحّد
            color: AppColors.brandAccent,
          )),
        ],
      ),
    );
  }

  /// [percent] null: لم تُقرأ ⇒ «—» (أو «…» ما دامت القراءة الكاملة في الطريق [pending]) بلا وحدةٍ ولا شريطٍ ملوّن.
  Widget _percentCard({
    required IconData icon,
    required String label,
    required double? percent,
    bool pending = false,
  }) {
    final p = percent;
    final color = p == null ? AppColors.textLow : _percentGradeColor(p);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(label,
              style: AppType.microBold(color: AppColors.textMid)),
        ]),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(p == null ? (pending ? '…' : '—') : '${p.round()}',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: p == null ? AppColors.textLow : AppColors.textHi,
                    height: 1)),
            if (p != null) ...[
              const SizedBox(width: 2),
              Text('%',
                  style: TextStyle(fontSize: 10.5, height: 1.3, color: AppColors.textLow)),
            ],
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(R.pill),
          child: LinearProgressIndicator(
            value: p == null ? 0 : (p / 100).clamp(0.0, 1.0),
            minHeight: 4,
            backgroundColor: AppColors.border,
            valueColor: AlwaysStoppedAnimation(color),
          ),
        ),
      ]),
    );
  }

  Widget _valueCard({
    required IconData icon,
    required String label,
    required String value,
    required String unit,
    required Color color,
  }) {
    // إذا القيمة تحتوي مسافة (مثل "4d 1h") نُصغّرها قليلاً لتتّسع
    final hasSpace = value.contains(' ');
    final valueSize = hasSpace ? 15.0 : 18.0;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(children: [
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
            // العنوان يصغر قليلاً حين تضيق البلاطة بدل أن يفيض عنها.
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(label, maxLines: 1, style: AppType.microBold(color: AppColors.textMid)),
              ),
            ),
          ]),
          // القيمة بوحدتها تصغران معاً حين تضيق البلاطة — «1h 23m» كانت تفيض عن ثلث 320 بخطٍّ مكبَّر.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(value,
                    maxLines: 1,
                    style: TextStyle(
                        fontSize: valueSize,
                        fontWeight: FontWeight.w700,
                        color: value == '—' ? AppColors.textLow : color,
                        height: 1)),
                if (unit.isNotEmpty) ...[
                  const SizedBox(width: 2),
                  Text(unit, style: AppType.muted()),
                ],
              ],
            ),
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  Color _percentGradeColor(double p) => Grade.percentLowerBetter(p).fill;

  Color _tempColor(int t) => Grade.temperature(t).fill;

  // ══════════════════════════════════════════════════════════════
  // Signal Hero — النجم! semi-circular gauge بلوّن حسب جودة الإشارة
  // ══════════════════════════════════════════════════════════════
  /// [ap]: محطّات جهاز البثّ — إشارته عند مشتركيه لا wireless.signal (rx محطّته الوحيدة أو أرضيّة الضجيج −96): متوسّط كيف
  /// يستقبلوننا (tx أوّلاً، [UbntStation.agentSignal]) وتحته أضعفهم — أو الـrx لمحطّةٍ واحدة؛ بلا محطّاتٍ ⇒ «—» (٢٦ نوفمبر، المالك:
  /// «اكو اجهزه بث ubntu هم لازم تصلح هلشي»). المحطّة/الوصلة: إشارتها هي كما كانت.
  /// [sectorCcq]: «معدّل CCQ» لجهاز البثّ ([UbntStats.sectorCcq]) — سطرٌ بدل «CCQ» (كان CCQ أوّل محطّةٍ أو تقديراً من السعة على AC).
  Widget _signalHero(UbntWireless w, {List<UbntStation>? ap, int? sectorCcq}) {
    final apSig = ap == null ? null : [for (final c in ap) if (c.agentSignal < 0) c.agentSignal];
    final int? value =
        apSig == null ? w.signal : (apSig.isEmpty ? null : (apSig.reduce((a, b) => a + b) / apSig.length).round());
    final weakest = apSig != null && apSig.length >= 2 ? apSig.reduce(math.min) : null;
    final one = ap != null && ap.length == 1 ? ap.single : null;
    final rxOne = one != null && one.txSignal != 0 && one.signal < 0 && one.signal != one.txSignal ? one.signal : null;
    final signalColor = value == null ? AppColors.textLow : _signalColor(value);
    final percent =
        ap == null ? w.signalQualityPercent : (value == null ? 0.0 : ((value + 95) / 55 * 100).clamp(0.0, 100.0).toDouble());
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            signalColor.withValues(alpha: 0.08),
            signalColor.withValues(alpha: 0.02),
          ],
        ),
        borderRadius: BorderRadius.circular(R.icon),
        border:
            Border.all(color: signalColor.withValues(alpha: 0.25), width: 1),
      ),
      child: Row(children: [
        // Gauge on the right — RepaintBoundary لعزل الـCustomPaint (rebuild
        // كل fetch كان يُعيد رسم الـpainter → jank بسيط لكن ملحوظ)
        SizedBox(
          width: 120,
          height: 90,
          child: RepaintBoundary(
              child: CustomPaint(
            painter: _SignalGaugePainter(
              percent: percent,
              color: signalColor,
              background: AppColors.border,
            ),
            child: Center(
              child:
                  Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                Text(value == null ? '—' : '$value',
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                        color: signalColor,
                        height: 1)),
                const SizedBox(height: 2),
                Text('dBm',
                    style: AppType.microBold(color: AppColors.textMid)),
              ]),
            ),
          )),
        ),
        const SizedBox(width: 16),
        // Details on the left
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(ap != null && ap.length >= 2 ? tl('متوسّط المشتركين') : tl('جودة الإشارة'),
                style: AppType.microBold(color: AppColors.textMid)),
            const SizedBox(height: 4),
            Text(value != null ? _signalLabel(value) : (ap != null && ap.isEmpty ? tl('لا عملاء الآن') : '—'),
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: signalColor,
                    height: 1.1)),
            const SizedBox(height: 10),
            if (weakest != null)
              _metric(tl('الأضعف'), '$weakest', 'dBm', color: _signalColor(weakest))
            else if (rxOne != null)
              _metric('rx', '$rxOne', 'dBm', color: AppColors.textMid)
            // جهاز البثّ: SNR المشتقّ من «إشارته» (أرضيّة الضجيج) ليس رقماً — إلّا ما يقوله الجهاز صراحةً
            else if (ap == null || w.explicitSnr > 0)
              _metric('SNR', w.snr != null ? '${w.snr}' : '—',
                  w.snr != null ? 'dB' : '',
                  color: w.snr != null ? _snrColor(w.snr!) : AppColors.textLow),
            const SizedBox(height: 4),
            _metric('Noise', w.hasNoise ? '${w.noise}' : '—',
                w.hasNoise ? 'dBm' : '',
                color: w.hasNoise ? AppColors.textMid : AppColors.textLow),
            // جهاز البثّ: «معدّل CCQ» كما يحسبه الجهاز (١٥ ديسمبر) — AC لا CCQ له فلا سطر؛ لا CCQ أوّل محطّةٍ ولا تقدير السعة.
            if (ap != null && sectorCcq != null) ...[
              const SizedBox(height: 4),
              // اسمه بعرضه (أطول من عمود الأسماء) — والصفّ كلّه يصغر قليلاً حين يضيق (320 بخطٍّ مكبَّر): سطرٌ واحد لا يُقصّ.
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: _metric(tl('معدّل CCQ'), '$sectorCcq', '%',
                    color: _percentColor(sectorCcq.toDouble()), labelWidth: null),
              ),
            ],
            if (ap == null) ...[
              const SizedBox(height: 4),
              _metric('CCQ', w.hasCcq ? '${w.ccq}' : '—', w.hasCcq ? '%' : '',
                  color: w.hasCcq
                      ? _percentColor(w.ccq.toDouble())
                      : AppColors.textLow),
            ],
          ]),
        ),
      ]),
    );
  }

  /// [labelWidth]: عمود الأسماء (42)؛ null ⇒ الاسم بعرضه ثمّ فراغٌ صغير («معدّل CCQ»).
  Widget _metric(String label, String value, String unit,
      {required Color color, double? labelWidth = 42}) {
    final name = Text(label, style: TextStyle(fontSize: 10.5, height: 1.3, color: AppColors.textLow));
    return Row(mainAxisSize: labelWidth == null ? MainAxisSize.min : MainAxisSize.max, children: [
      if (labelWidth == null) ...[name, const SizedBox(width: 6)] else SizedBox(width: labelWidth, child: name),
      // LTR: الرقم السالب في سطرٍ عربيّ كان يُرسم «66-» (والضجيج «95-») — الإشارة يسار الرقم كما يقرؤها الفنّي
      Text(value,
          textDirection: TextDirection.ltr,
          style: AppType.bodyBold(color: color)),
      const SizedBox(width: 2),
      Text(unit, style: TextStyle(fontSize: 9.5, height: 1.2, color: AppColors.textLow)),
    ]);
  }

  // ══════════════════════════════════════════════════════════════
  // Wireless details section
  // ══════════════════════════════════════════════════════════════
  Widget _wirelessDetails(UbntWireless w, [List<({String k, String v})> extras = const []]) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Sp.md),
      child: Container(
        padding: const EdgeInsets.all(Sp.md),
        decoration: BoxDecoration(
          color: AppColors.surfaceSunken,
          borderRadius: BorderRadius.circular(R.sm),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(children: [
          _detailRow(
              LucideIcons.wifi300, 'ESSID', w.essid.isEmpty ? '—' : w.essid),
          _detailRow(LucideIcons.radioTower300, tl('الوضع'), _modeLabel(w.mode)),
          Row(children: [
            Expanded(
              child: _detailRow(LucideIcons.arrowDown300, 'RX', '${w.rxRate}',
                  suffix: 'Mbps', color: AppColors.success),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _detailRow(LucideIcons.arrowUp300, 'TX', '${w.txRate}',
                  suffix: 'Mbps', color: AppColors.brandAccent),
            ),
          ]),
          _detailRow(LucideIcons.satellite300, tl('التردد'),
              '${w.frequency} MHz${w.chanbw > 0 ? " (${w.chanbw}MHz)" : ""}${w.channel > 0 ? " • ch ${w.channel}" : ""}'),
          if (w.distance > 0)
            _detailRow(
                LucideIcons.mapPin300,
                tl('المسافة'),
                w.distance >= 1000
                    ? '${(w.distance / 1000).toStringAsFixed(1)}km'
                    : '${w.distance}m'),
          for (final e in extras) _extraRow(e.k, e.v),
        ]),
      ),
    );
  }

  /// حقيقةٌ إضافيّة (UbntStats.extras): القيمة قد تطول وتخلط العربيّة بالأرقام — تلتفّ بدل أن تفيض.
  Widget _extraRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(LucideIcons.info300, size: 12, color: AppColors.textLow),
        const SizedBox(width: 6),
        Text(label, style: AppType.micro(color: AppColors.textMid)),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Text(iso(value), textAlign: TextAlign.end, maxLines: 2, style: AppType.pillBold(color: AppColors.textHi)),
        ),
      ]),
    );
  }

  Widget _detailRow(IconData icon, String label, String value,
      {String? suffix, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Icon(icon, size: 12, color: color ?? AppColors.textLow),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(fontSize: 10.5, height: 1.3, color: AppColors.textMid)),
        const Spacer(),
        Text(value,
            style: AppType.pillBold(color: color ?? AppColors.textHi)),
        if (suffix != null) ...[
          const SizedBox(width: 3),
          Text(suffix,
              style: TextStyle(fontSize: 9.5, height: 1.2, color: AppColors.textLow)),
        ],
      ]),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // Interfaces section
  // ══════════════════════════════════════════════════════════════
Widget _interfaceRow(UbntInterface iface) {
    final rate = _rates[iface.ifname];
    final up = iface.plugged && iface.enabled;
    final color = up ? AppColors.success : AppColors.error;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.sm),
      ),
      child: Row(children: [
        Icon(up ? LucideIcons.arrowUp300 : LucideIcons.arrowDown300,
            size: 12, color: color),
        const SizedBox(width: 6),
        Text(iface.ifname,
            style: TextStyle(
                fontSize: 11, height: 1.25,
                fontWeight: FontWeight.w600,
                color: AppColors.textHi)),
        if (iface.speed != null && up) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: _speedColor(iface.speed!).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(R.pill),
            ),
            child: Text(_speedLabel(iface.speed!),
                style: AppType.daysWordBold(color: _speedColor(iface.speed!))),
          ),
        ],
        const Spacer(),
        if (rate != null) ...[
          Icon(LucideIcons.arrowDown300, size: 9, color: AppColors.success),
          const SizedBox(width: 2),
          Text(_formatBps(rate.rxBps),
              style: AppType.microBold(color: AppColors.textHi)),
          const SizedBox(width: 8),
          Icon(LucideIcons.arrowUp300, size: 9, color: AppColors.brandAccent),
          const SizedBox(width: 2),
          Text(_formatBps(rate.txBps),
              style: AppType.microBold(color: AppColors.textHi)),
        ],
      ]),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // Stations section (لو AP mode)
  // ══════════════════════════════════════════════════════════════
Widget _stationRow(UbntStation s) {
    final signalColor = _signalColor(s.agentSignal);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.sm),
      ),
      child: Row(children: [
        Container(
          width: 4,
          height: 30,
          decoration: BoxDecoration(
            color: signalColor,
            borderRadius: BorderRadius.circular(R.pill),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // كلّ قيمةٍ تُنسخ وحدها بالضغط المطوّل (أو الزرّ الأيمن على الحاسبة) — المالك ٢٤ أكتوبر.
            Copyable(
              label: s.hostname != null ? tl('اسم الجهاز') : (s.ip != null ? 'IP' : tl('الماك')),
              value: s.hostname ?? s.ip ?? s.mac,
              child: Text(s.hostname ?? s.ip ?? s.mac,
                  style: AppType.pillBold(color: AppColors.textHi),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ),
            if ((s.ip ?? '').isNotEmpty || s.mac.isNotEmpty)
              Row(children: [
                if ((s.ip ?? '').isNotEmpty)
                  // النقر يفتح صفحة المحطّة بالمتصفح، والزرّ الأيمن/الضغط المطوّل ينسخ (١٨ نوفمبر)
                  DeviceIpLink(s.ip!, style: TextStyle(fontSize: 9.5, height: 1.2, color: AppColors.textLow)),
                if ((s.ip ?? '').isNotEmpty && s.mac.isNotEmpty)
                  Text(' • ', style: TextStyle(fontSize: 9.5, height: 1.2, color: AppColors.textLow)),
                if (s.mac.isNotEmpty)
                  Flexible(
                    child: Copyable(
                      label: tl('الماك'),
                      value: s.mac,
                      child: Text(s.mac,
                          textDirection: TextDirection.ltr,
                          style: TextStyle(fontSize: 9.5, height: 1.2, color: AppColors.textLow),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    ),
                  ),
              ]),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Text('${s.signalDisplay} dBm',
                textDirection: TextDirection.ltr,
                style: AppType.pillBold(color: signalColor)),
            if (s.ccq > 0) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color:
                      _percentColor(s.ccq.toDouble()).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(R.pill),
                ),
                child: Text('${s.ccq}%',
                    textDirection: TextDirection.ltr,
                    style: AppType.pillBold(color: _percentColor(s.ccq.toDouble()))),
              ),
            ],
          ]),
          const SizedBox(height: 2),
          Text('↓${s.rxRate} / ↑${s.txRate} Mbps',
              textDirection: TextDirection.ltr,
              style: TextStyle(fontSize: 9.5, height: 1.2, color: AppColors.textMid)),
        ]),
      ]),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // Helpers
  // ══════════════════════════════════════════════════════════════
  Color _signalColor(int dbm) => Grade.signal(dbm).fill;

  String _signalLabel(int dbm) {
    if (dbm >= -60) return tl('ممتازة');
    if (dbm >= -70) return tl('جيّدة');
    if (dbm >= -80) return tl('مقبولة');
    return tl('ضعيفة');
  }

  Color _snrColor(int snr) => Grade.snr(snr).fill;

  Color _percentColor(double p) => Grade.percentHigherBetter(p).fill;

  Color _speedColor(int mbps) => Grade.speedMbps(mbps).fill;

  String _speedLabel(int mbps) {
    if (mbps >= 1000) return '${mbps ~/ 1000}G';
    return '${mbps}M';
  }

  String _modeLabel(String m) => switch (m) {
        'ap-ptp' => 'Access Point • PtP',
        'sta-ptp' => 'Station • PtP',
        'ap-ptmp' => 'Access Point • PtMP',
        'sta-ptmp' => 'Station • PtMP',
        _ => m.isEmpty ? '—' : m,
      };

  String _formatUptime(int seconds) {
    if (seconds <= 0) return '—';
    final days = seconds ~/ 86400;
    final hours = (seconds % 86400) ~/ 3600;
    final mins = (seconds % 3600) ~/ 60;
    if (days > 7) {
      final weeks = days ~/ 7;
      return '${weeks}w ${days % 7}d';
    }
    if (days > 0) return '${days}d ${hours}h';
    if (hours > 0) return '${hours}h ${mins}m';
    return '${mins}m';
  }

  String _formatBps(int bps) {
    if (bps <= 0) return '0';
    if (bps < 1000) return '${bps}bps';
    if (bps < 1000000) return '${(bps / 1000).toStringAsFixed(1)}K';
    if (bps < 1000000000) return '${(bps / 1000000).toStringAsFixed(1)}M';
    return '${(bps / 1000000000).toStringAsFixed(2)}G';
  }

  /// الواجهات التي يُقرأ منها الرسم و«أعلى تحميل/رفع»: السلكيّة (eth/br/ppp) كالمايكروتك — اللاسلكيّة تحمل
  /// الحركة نفسها بالاتّجاه المعاكس، فخلطُها بها يرسم التنزيل خطّين (تنزيل eth0 = رفع ath0 إلى العملاء).
  /// بلا سلكيّةٍ لها سرعة: كلّ واجهات البيانات (airFiber بـbr0/wlan0 وحدها).
  List<UbntInterface> _headlinePool([List<UbntInterface>? from]) {
    final all = (from ?? _stats?.interfaces ?? const <UbntInterface>[]).where(_isDataIface).toList();
    final wired = [
      for (final i in all)
        if (!i.ifname.startsWith('wlan') && !i.ifname.startsWith('ath') && _rates.containsKey(i.ifname)) i,
    ];
    return wired.isNotEmpty ? wired : all;
  }

  /// 2026-08-18: أي واجهة تحمل بيانات فعليّة (تظهر بالـUI + traffic
  /// يُحسَب لها). كان الفلتر السابق `startsWith('eth')` يستثني br0/wlan0
  /// الي أحياناً تكون الواجهة الوحيدة على airFiber 60 GP → traffic ما يظهر.
  static bool _isDataIface(UbntInterface i) {
    final n = i.ifname;
    if (n.startsWith('eth')) return true;
    if (n.startsWith('br')) return true; // bridge (airFiber 60)
    if (n.startsWith('wlan') || n.startsWith('ath')) return true; // wireless
    if (n == 'ppp0' || n == 'wan') return true;
    return false;
  }
}

// ══════════════════════════════════════════════════════════════
// Signal Gauge Painter — semi-circular arc مع لون متدرّج
// ══════════════════════════════════════════════════════════════
class _SignalGaugePainter extends CustomPainter {
  final double percent; // 0..100
  final Color color;
  final Color background;
  _SignalGaugePainter(
      {required this.percent, required this.color, required this.background});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.88);
    final radius = math.min(size.width / 2 - 6, size.height * 0.85);
    const startAngle = math.pi;
    const sweepAngle = math.pi;

    // background arc
    final bgPaint = Paint()
      ..color = background.withValues(alpha: 0.5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      sweepAngle,
      false,
      bgPaint,
    );

    // foreground arc based on percent
    final fgPaint = Paint()
      ..shader = SweepGradient(
        startAngle: startAngle,
        endAngle: startAngle + sweepAngle,
        colors: [color.withValues(alpha: 0.4), color],
      ).createShader(Rect.fromCircle(center: center, radius: radius))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8
      ..strokeCap = StrokeCap.round;
    final sweep = (percent / 100).clamp(0.0, 1.0) * sweepAngle;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      sweep,
      false,
      fgPaint,
    );

    // scale ticks
    final tickPaint = Paint()
      ..color = background.withValues(alpha: 0.8)
      ..strokeWidth = 1;
    for (int i = 0; i <= 4; i++) {
      final angle = startAngle + (sweepAngle * i / 4);
      final outer = Offset(
        center.dx + math.cos(angle) * (radius + 4),
        center.dy + math.sin(angle) * (radius + 4),
      );
      final inner = Offset(
        center.dx + math.cos(angle) * (radius - 4),
        center.dy + math.sin(angle) * (radius - 4),
      );
      canvas.drawLine(outer, inner, tickPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SignalGaugePainter old) =>
      old.percent != percent || old.color != color;
}

class _BytesPoint {
  final int rxBytes;
  final int txBytes;
  const _BytesPoint({required this.rxBytes, required this.txBytes});
}

class _IfaceRate {
  final int rxBps;
  final int txBps;
  const _IfaceRate({required this.rxBps, required this.txBps});
}

/// عيّنة traffic لحظة واحدة — أعلى interface بها. 2026-08-18.
class _TrafficSample {
  final DateTime at;
  final int rxBps;
  final int txBps;
  const _TrafficSample(
      {required this.at, required this.rxBps, required this.txBps});
}

/// كارت traffic graph مستقلّ — StatefulWidget مع KeepAlive لضمان أن
/// الـchart ينجو من parent rebuilds ولا يختفي/يتومض على كل refresh.
/// يستقبل history + cardWrapper من الـparent كـcallbacks.
/// 2026-08-18.
class _TrafficGraphCard extends StatefulWidget {
  final List<_TrafficSample> history;
  final Widget Function({required Widget child}) cardWrapper;

  const _TrafficGraphCard({
    super.key,
    required this.history,
    required this.cardWrapper,
  });

  @override
  State<_TrafficGraphCard> createState() => _TrafficGraphCardState();
}

class _TrafficGraphCardState extends State<_TrafficGraphCard>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true; // ينجو من ListView/Column rebuilds

  @override
  Widget build(BuildContext context) {
    super.build(context); // مطلوب لـAutomaticKeepAlive
    final history = widget.history;
    final rxSpots = <FlSpot>[];
    final txSpots = <FlSpot>[];
    for (int i = 0; i < history.length; i++) {
      final x = i.toDouble();
      rxSpots.add(FlSpot(x, history[i].rxBps.toDouble()));
      txSpots.add(FlSpot(x, history[i].txBps.toDouble()));
    }
    final maxRx = history.map((s) => s.rxBps).fold<int>(0, math.max);
    final maxTx = history.map((s) => s.txBps).fold<int>(0, math.max);
    final peak = math.max(maxRx, maxTx);
    final maxY = (peak * 1.25).clamp(1000, double.infinity).toDouble();

    final lastRx = history.isNotEmpty ? history.last.rxBps : 0;
    final lastTx = history.isNotEmpty ? history.last.txBps : 0;

    final rxColor = AppColors.success;
    final txColor = AppColors.brandAccent;

    return widget.cardWrapper(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(LucideIcons.chartLine300, size: 14, color: AppColors.brandAccent),
          const SizedBox(width: 6),
          // ⚠️ مرنٌ لأنّ الصفّ بلا مرنٍ يفيض ولا يُقصّ: النصّ غير المرن
          // يُقاس بلا حدٍّ أعلى، فـ`maxLines` و`ellipsis` عليه لا تعملان
          // أبداً — يأخذ مقاسه كاملاً ويدفع الصفّ إلى الخطوط الصفراء.
          Flexible(
            child: Text(tl('أعلى interface (حركة البيانات)'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.pillBold(color: AppColors.textHi)),
          ),
          const Spacer(),
          _legendChip('↓', _formatBps(lastRx), rxColor),
          const SizedBox(width: 6),
          _legendChip('↑', _formatBps(lastTx), txColor),
        ]),
        const SizedBox(height: 12),
        SizedBox(
          height: 120,
          child: RepaintBoundary(
              child: LineChart(
            duration: Duration.zero, // لا animation → لا وميض
            LineChartData(
              gridData: FlGridData(
                show: true,
                drawVerticalLine: false,
                horizontalInterval: maxY / 4,
                getDrawingHorizontalLine: (_) => FlLine(
                  color: AppColors.borderSoft,
                  strokeWidth: 0.5,
                ),
              ),
              titlesData: FlTitlesData(
                show: true,
                topTitles:
                    const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                rightTitles:
                    const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                bottomTitles:
                    const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 44,
                    interval: maxY / 3,
                    getTitlesWidget: (value, _) => Text(
                      _formatBpsShort(value.toInt()),
                      style: TextStyle(fontSize: 9.5, height: 1.2, color: AppColors.textLow),
                    ),
                  ),
                ),
              ),
              borderData: FlBorderData(show: false),
              minY: 0,
              maxY: maxY,
              minX: 0,
              maxX: (history.length - 1).toDouble(),
              lineBarsData: [
                _lineBarData(txSpots, txColor),
                _lineBarData(rxSpots, rxColor),
              ],
              lineTouchData: LineTouchData(
                enabled: true,
                touchTooltipData: LineTouchTooltipData(
                  getTooltipColor: (_) =>
                      AppColors.textHi.withValues(alpha: 0.9),
                  getTooltipItems: (spots) => spots.map((s) {
                    final isTx = s.barIndex == 0;
                    return LineTooltipItem(
                      '${isTx ? "↑" : "↓"} ${_formatBps(s.y.toInt())}',
                      AppType.microBold(color: isTx ? txColor : rxColor),
                    );
                  }).toList(),
                ),
              ),
            ),
          )),
        ),
      ]),
    );
  }

  LineChartBarData _lineBarData(List<FlSpot> spots, Color color) {
    return LineChartBarData(
      spots: spots,
      isCurved: true,
      curveSmoothness: 0.28,
      color: color,
      barWidth: 2.5,
      isStrokeCapRound: true,
      dotData: const FlDotData(show: false),
      belowBarData: BarAreaData(
        show: true,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: 0.25),
            color.withValues(alpha: 0.02),
          ],
        ),
      ),
    );
  }

  Widget _legendChip(String arrow, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(R.sm),
      ),
      child: Text('$arrow $value',
          style: AppType.microBold(color: color)),
    );
  }

  String _formatBps(int bps) {
    if (bps <= 0) return '0';
    if (bps < 1000) return '${bps}bps';
    if (bps < 1000000) return '${(bps / 1000).toStringAsFixed(1)}K';
    if (bps < 1000000000) return '${(bps / 1000000).toStringAsFixed(1)}M';
    return '${(bps / 1000000000).toStringAsFixed(2)}G';
  }

  String _formatBpsShort(int bps) {
    // دون العشرة بمنزلةٍ عشريّة («2.5M»، «1.2M») وما فوقها مقرَّب («48M») — كان 2.5M يُكتب «3M» و1.2M «1M».
    String t(double v) {
      if (v >= 10) return '${v.round()}';
      final s = v.toStringAsFixed(1);
      return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
    }
    if (bps <= 0) return '0';
    if (bps < 1000) return '$bps';
    if (bps < 1000000) return '${t(bps / 1000)}K';
    if (bps < 1000000000) return '${t(bps / 1000000)}M';
    return '${t(bps / 1000000000)}G';
  }
}
