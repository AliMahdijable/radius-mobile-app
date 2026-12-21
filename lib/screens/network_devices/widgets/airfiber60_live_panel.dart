import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import '../../../core/util/error_text.dart';
import '../../desktop/desk_widgets.dart';
import '../../../core/widgets/copyable.dart';
import '../../../core/platform/desktop_layout.dart';
import '../../../core/util/bidi.dart';
import 'desk_device_kit.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// لوحة مراقبة متخصّصة لـUBNT airFiber 60 (GP/LR) — PtP 60 GHz link view.
/// mca-status عنده مضلّل (signal=-93، wlanTxRate=0). البيانات الحقيقيّة في wstalist.prs_sta.
/// المعروض: SNR + RSSI + Distance + Capacity + Margin + MCS.
class AirFiber60LivePanel extends StatefulWidget {
  final NetworkDevice device;
  const AirFiber60LivePanel({super.key, required this.device});

  @override
  State<AirFiber60LivePanel> createState() => _AirFiber60LivePanelState();
}

class _AirFiber60LivePanelState extends State<AirFiber60LivePanel> {
  UbntStats? _stats;

  /// المعروض القراءةُ الأولى السريعة والكاملة في الطريق — نسبة معالجٍ غائبة الآن «يُقاس…» لا «لم تُقرأ».
  bool _partial = false;
  bool _loading = false;
  String? _error;
  Timer? _timer;
  bool _monitoring = false;
  DateTime? _lastFetch;

  // ethernet rate tracking (delta بين قراءتين)
  final Map<String, _BytesPoint> _lastBytes = {};
  final Map<String, _IfaceRate> _rates = {};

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
    // ⚡ بلا بذرٍ تُدفَع جلسةٌ كاملة في **كلّ** فتحةٍ للجهاز ولو أُغلق
    // قبل ثوانٍ، فيرى المدير دوّارةً على بياناتٍ كانت بين يديه.
    //
    // (طلب المستخدم ٢٠٢٦-١٠-٠١: «أهمّ شي عندي سرعة الاستجابة وعرض
    // البيانات وتحديثها… وهلشي بجميع الأجهزة»)
    _stats = DeviceStatsCache.instance.seedFor<UbntStats>(widget.device.id);
    // وعمرُها معها: رقمٌ قديمٌ تحت شارة «مباشر» كذبة.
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
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final creds = await NetworkDevicesApi.getCredentials(widget.device.id);
      final user = (creds['user'] ?? '').toString();
      final pass = (creds['pass'] ?? '').toString();
      // diagnostic (debug فقط — لا يُطبع في release لتفادي كشف الـuser)
      if (kDebugMode) {
        debugPrint('🔵 airFiber creds user_len=${user.length} '
            'pass_len=${pass.length} port=${widget.device.apiPort ?? 22}');
      }
      if (user.isEmpty || pass.isEmpty) {
        throw UbntException(tl('لم يتم إعداد credentials للجهاز '
            '(user="{0}" pass_len={1})', [user, pass.length]));
      }
      final port = widget.device.apiPort ?? 22;

      // 2026-08-18: نُطبّق partial فقط للتحميل الأوّل — refresh لا يستفيد
      // منه لأنّه يفرغ الـstations مؤقّتاً → hero card يختفي → المستخدم
      // يشوف الجهاز "فُصل ورجع". فيه بديل: نحتفظ بالـstations القديمة
      // ونستبدل باقي الحقول من partial.
      final isFirstLoad = _stats == null;
      final s = await UbntApi.fetchStats(
        ip: widget.device.ip,
        port: port,
        user: user,
        pass: pass,
        // ⚡ Tier 1 partial بعد mca-status/af-status (~500ms-1s):
        // device name/CPU/RAM/signal فوراً بدل انتظار wstalist (~1-2s كامل).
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

      _updateInterfaceRates(s);

      if (!mounted) return;
      setState(() {
        _stats = s;
        _partial = false;
        DeviceStatsCache.instance.putRaw(widget.device.id, s);
        _lastFetch = DateTime.now();
        _loading = false;
      });
      DeviceReadHealth.instance.ok(widget.device.id);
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

  void _updateInterfaceRates(UbntStats s) {
    final now = DateTime.now();
    var sampled = false;
    for (final iface in s.interfaces) {
      if (iface.rxBytes == null || iface.txBytes == null) continue;
      final prev = _lastBytes[iface.ifname];
      _lastBytes[iface.ifname] =
          _BytesPoint(iface.rxBytes!, iface.txBytes!, now);
      if (prev != null) {
        final dt = now.difference(prev.at).inMilliseconds / 1000;
        if (dt > 0) {
          _rates[iface.ifname] = _IfaceRate(
            rxBps: ((iface.rxBytes! - prev.rx) * 8 / dt).round(),
            txBps: ((iface.txBytes! - prev.tx) * 8 / dt).round(),
          );
          sampled = true;
        }
      }
    }
    // رسم الحاسبة: أعلى منفذ إيثرنت في كلّ قراءة (الوصلة تحمل ما يمرّ به).
    if (sampled) {
      int rx = 0, tx = 0;
      for (final i in s.interfaces.where((i) => i.ifname.startsWith('eth'))) {
        final r = _rates[i.ifname];
        if (r == null) continue;
        if (r.rxBps > rx) rx = r.rxBps;
        if (r.txBps > tx) tx = r.txBps;
      }
      _history.add((rx: rx, tx: tx));
      if (_history.length > _maxHistory) _history.removeAt(0);
    }
  }

  /// قراءات الرسم على الحاسبة — ~٥ دقائق.
  final List<DeskTrafficSample> _history = [];
  static const int _maxHistory = 30;

  // ══════════════════════════════════════════════════════════════
  // الحاسبة — الوصلة في صفّ أرقامٍ كبيرة والجهاز في صفٍّ ثانٍ، ثمّ رسم الإيثرنت، والمنافذ ومعلومات الجهاز
  // جنباً إلى جنب (المالك ٢٤ أكتوبر: «بشكل حاسبة وليس موبايل»). الهاتف كما هو.
  // ══════════════════════════════════════════════════════════════
  Widget _deskBuild(UbntStats s, UbntStation? peer) {
    final fw = _extractVersion(s.host.fwversion);
    final eths = s.interfaces.where((i) => i.ifname.startsWith('eth')).toList();
    return Column(children: [
      DeskPanelCard(children: [
        _deskHeader(),
        if (_error != null)
          DeskNotice(
              icon: LucideIcons.triangleAlert300,
              text: tl('آخر تحديث فشل — البيانات معروضة من آخر جولة ناجحة'),
              tone: AppTone.danger),
        DeskFactsBanner(facts: [
          (icon: LucideIcons.radioTower300, label: tl('الطراز'), value: s.host.devmodel),
          (icon: LucideIcons.package300, label: tl('البرنامج'), value: fw.isNotEmpty ? fw : s.host.fwversion),
          if (s.host.uptime > 0)
            (icon: LucideIcons.clock300, label: tl('يعمل منذ'), value: deskUptimeAr(Duration(seconds: s.host.uptime))),
          if (peer != null) (icon: LucideIcons.arrowLeftRight300, label: tl('الطرف الآخر'), value: peer.hostname ?? peer.mac),
          if (s.lanSpeed != null) (icon: LucideIcons.cable300, label: tl('الإيثرنت'), value: s.lanSpeed!),
        ]),
        if (peer == null)
          DeskNotice(icon: LucideIcons.unlink300, text: tl('الوصلة غير قائمة — لا طرفٌ آخر متّصل الآن'), tone: AppTone.warning)
        else
          DeskTilesRow(tiles: _deskLinkTiles(peer)),
        DeskTilesRow(tiles: _deskDeviceTiles(s, peer)),
        DeskTrafficCard(
          samples: _history,
          capacity: _maxHistory,
          interval: _refreshInterval,
          subtitle: tl('منفذ الإيثرنت'),
        ),
      ]),
      const SizedBox(height: Sp.md),
      deskSideBySide(
        eths.isEmpty
            ? null
            : ExpandableSection(
                key: PageStorageKey('af60-${widget.device.id}-eth'),
                initiallyExpanded: true,
                header: DeskSectionHeader(icon: LucideIcons.cable300, title: tl('الإيثرنت'), count: eths.length),
                content: _deskEthTable(eths),
              ),
        ExpandableSection(
          key: PageStorageKey('af60-${widget.device.id}-info'),
          initiallyExpanded: true,
          header: DeskSectionHeader(icon: LucideIcons.info300, title: tl('معلومات الجهاز')),
          content: _deskInfoFacts(s, peer),
        ),
      ),
    ]);
  }

  Widget _deskHeader() {
    final fresh = _lastFetch != null ? DateTime.now().difference(_lastFetch!).inSeconds : null;
    return DeskLiveHeader(
      icon: LucideIcons.radioTower300,
      title: tl('مراقبة حيّة · airFiber 60'),
      monitoring: _monitoring,
      loading: _loading,
      status: _monitoring
          ? tl('مباشر · يتحدّث كلّ {0} ثوانٍ{1}', [_refreshInterval.inSeconds, fresh != null ? tl(' · قبل {0} ث', [fresh]) : ''])
          : tl('موقوف'),
      onRefresh: _loading ? null : _fetch,
      onToggle: _monitoring ? _stopMonitoring : _startMonitoring,
    );
  }

  /// الوصلة: الإشارة، الـSNR، الهامش عن المتوقّع، سعتا التحميل والرفع، المسافة.
  List<Widget> _deskLinkTiles(UbntStation peer) {
    final sigTone = Grade.signal(peer.signal);
    final snr = peer.snr;
    final margin = peer.signalMargin;
    final marginTone = margin == null
        ? AppTone.neutral
        : (margin >= -3 ? AppTone.success : (margin >= -8 ? AppTone.warning : AppTone.danger));
    String? mbps(int? kbps) => kbps == null || kbps <= 0 ? null : (kbps / 1000).toStringAsFixed(0);
    final dl = mbps(peer.dlCapacityKbps), ul = mbps(peer.ulCapacityKbps);
    final util = peer.capacityUtilization;
    final ulExpect = peer.ulCapacityExpectKbps ?? 0, ulNow = peer.ulCapacityKbps ?? 0;
    final ulUtil = ulExpect > 0 && ulNow > 0 ? (ulNow / ulExpect * 100).clamp(0, 100) : null;
    return [
      DeskMetricTile(
        icon: LucideIcons.signal300,
        label: tl('الإشارة (RSSI)'),
        color: sigTone.fill,
        value: DeskBigValue('${peer.signal}', 'dBm', color: sigTone.fill),
        footer: deskSub(_signalLabel(peer.signal), color: sigTone.fill),
      ),
      DeskMetricTile(
        icon: LucideIcons.activity300,
        label: 'SNR',
        color: snr != null ? Grade.snr(snr).fill : AppColors.textLow,
        value: DeskBigValue(snr != null ? '$snr' : '—', 'dB', color: snr != null ? Grade.snr(snr).fill : null),
        footer: deskSub(snr != null ? _snrLabel(snr) : tl('لا يقرؤه هذا الجهاز')),
      ),
      DeskMetricTile(
        icon: LucideIcons.gauge300,
        label: tl('هامش الإشارة'),
        color: margin == null ? AppColors.textLow : marginTone.fill,
        value: DeskBigValue(margin == null ? '—' : (margin >= 0 ? '+$margin' : '$margin'), 'dB',
            color: margin == null ? null : marginTone.fill),
        footer: deskSub(peer.dlSignalExpect != null ? tl('المتوقّع {0}', [iso('${peer.dlSignalExpect} dBm')]) : tl('لا قيمة متوقّعة')),
      ),
      DeskMetricTile(
        icon: LucideIcons.arrowDown300,
        label: tl('سعة التحميل'),
        color: AppColors.chartLine,
        value: DeskBigValue(dl ?? '—', 'Mbps', color: AppColors.chartLine),
        footer: deskSub(util != null ? tl('استغلال {0} من المتوقّع', [iso('${util.round()}%')]) : tl('سقف الوصلة')),
      ),
      DeskMetricTile(
        icon: LucideIcons.arrowUp300,
        label: tl('سعة الرفع'),
        color: AppColors.info,
        value: DeskBigValue(ul ?? '—', 'Mbps', color: AppColors.info),
        footer: deskSub(ulUtil != null ? tl('استغلال {0} من المتوقّع', [iso('${ulUtil.round()}%')]) : tl('سقف الوصلة')),
      ),
      DeskMetricTile(
        icon: LucideIcons.mapPin300,
        label: tl('المسافة'),
        color: AppColors.brandAccent,
        value: DeskBigValue(
            peer.distanceMeters != null ? (peer.distanceMeters! / 1000).toStringAsFixed(2) : '—', 'km',
            color: AppColors.brandAccent),
        footer: deskSub(peer.linkUptimeSec != null && peer.linkUptimeSec! > 0
            ? tl('الوصلة قائمةٌ منذ {0}', [deskUptimeAr(Duration(seconds: peer.linkUptimeSec!))])
            : '—'),
      ),
    ];
  }

  /// الجهاز: المعالج، الذاكرة، الحرارة، ترافيك الإيثرنت الآن، وMCS.
  List<Widget> _deskDeviceTiles(UbntStats s, UbntStation? peer) {
    ({String name, int bps})? top({required bool rx}) {
      ({String name, int bps})? best;
      for (final i in s.interfaces.where((i) => i.ifname.startsWith('eth'))) {
        final r = _rates[i.ifname];
        if (r == null) continue;
        final v = rx ? r.rxBps : r.txBps;
        if (best == null || v > best.bps) best = (name: i.ifname, bps: v);
      }
      return best;
    }

    final down = top(rx: true), up = top(rx: false);
    return [
      DeskPercentTile(
          icon: LucideIcons.cpu300, label: tl('المعالج'), percent: s.host.cpuload?.toDouble(), sub: _cpuSub(s.host.cpuload)),
      DeskPercentTile(
        icon: LucideIcons.memoryStick300,
        label: tl('الذاكرة'),
        percent: s.memUsedPercent,
        sub: (s.memUsedMb != null && s.memTotalMb != null) ? tl('{0} من {1}', [iso('${s.memUsedMb} MB'), iso('${s.memTotalMb} MB')]) : null,
      ),
      DeskTempTile(celsius: s.host.temperature),
      DeskRateTile(down: true, bps: down?.bps, source: down?.name, measuring: _rates.isEmpty, label: tl('تحميل الإيثرنت')),
      DeskRateTile(down: false, bps: up?.bps, source: up?.name, measuring: _rates.isEmpty, label: tl('رفع الإيثرنت')),
      DeskMetricTile(
        icon: LucideIcons.layers300,
        label: 'MCS',
        color: AppColors.brand,
        value: DeskBigValue(peer?.rxMcs?.toString() ?? '—', ''),
        footer: deskSub(peer?.txMcs != null ? tl('استقبال · الإرسال {0}', [peer!.txMcs]) : tl('استقبال')),
      ),
    ];
  }

  Widget _deskEthTable(List<UbntInterface> rows) {
    int maxRx = 0, maxTx = 0;
    for (final i in rows) {
      final r = _rates[i.ifname];
      if (r != null) {
        if (r.rxBps > maxRx) maxRx = r.rxBps;
        if (r.txBps > maxTx) maxTx = r.txBps;
      }
    }
    return DeskTable(
      columns: [(tl('المنفذ'), 4), (tl('الربط'), 2), (tl('الماك'), 4), (tl('التحميل ↓'), 3), (tl('الرفع ↑'), 3)],
      rows: [
        for (final i in rows)
          [
            DeskNameCell(
              name: i.ifname,
              sub: i.plugged ? tl('متّصل') : tl('مفصول'),
              tone: i.plugged ? AppTone.success : AppTone.neutral,
              dim: !i.plugged,
            ),
            (i.speed != null && i.speed! > 0)
                ? Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: DeskPill(i.speed! >= 1000 ? '${i.speed! ~/ 1000}G' : '${i.speed}M', Grade.speedMbps(i.speed)))
                : deskDash(),
            i.hwaddr.isNotEmpty ? DeskMonoCell(i.hwaddr, label: tl('الماك')) : deskDash(),
            DeskRateCell(bps: _rates[i.ifname]?.rxBps, down: true, max: maxRx, live: i.plugged),
            DeskRateCell(bps: _rates[i.ifname]?.txBps, down: false, max: maxTx, live: i.plugged),
          ],
      ],
    );
  }

  Widget _deskInfoFacts(UbntStats s, UbntStation? peer) {
    final lat = s.hasLocation ? s.latitude!.toStringAsFixed(6) : null;
    final lng = s.hasLocation ? s.longitude!.toStringAsFixed(6) : null;
    return DeskFactsGrid(maxColumns: 2, facts: [
      DeskFact(tl('المنصّة'), s.host.devmodel, ltr: true, copy: true),
      DeskFact(tl('البرنامج'), s.host.fwversion, ltr: true, copy: true),
      if ((s.wireless?.essid ?? '').isNotEmpty) DeskFact(tl('اسم الوصلة (ESSID)'), s.wireless!.essid, ltr: true, copy: true),
      if (peer != null && peer.mac.isNotEmpty) DeskFact(tl('ماك الطرف الآخر'), peer.mac, ltr: true, copy: true),
      if (peer != null && peer.rxSector != null && peer.txSector != null)
        DeskFact(tl('القطاع (Sector)'), '${peer.rxSector}/${peer.txSector}', ltr: true),
      if (lat != null) DeskFact(tl('الإحداثيّات'), '$lat, $lng', ltr: true, copy: true),
      // Wave: الراديو الاحتياطيّ والسعة والتعديل والقدرة… (UbntStats.extras).
      for (final e in s.extras) DeskFact(e.k, e.v),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    if (_stats == null && _loading) {
      return const Center(
          child: Padding(
        padding: EdgeInsets.all(24),
        child: CircularProgressIndicator(),
      ));
    }
    if (_error != null && _stats == null) {
      return _errorCard();
    }
    if (_stats == null) return const SizedBox.shrink();

    final s = _stats!;
    final peer = s.stations.isNotEmpty ? s.stations.first : null;
    if (DesktopScope.of(context)) return _deskBuild(s, peer);

    return Column(children: [
      // Header controls
      _controlBar(),
      const SizedBox(height: Sp.md),
      // 2026-08-18: عرض banner خطأ فوق البيانات القديمة إن كان الفشل الأخير
      // ما زال قائماً — سابقاً كان صامتاً تماماً (المستخدم يظنّ الجهاز يعمل).
      if (_error != null) ...[
        Container(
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
                child: Text(
              tl('آخر تحديث فشل — البيانات معروضة من آخر جولة ناجحة'),
              style:
                  TextStyle(fontSize: 11, color: AppColors.error, height: 1.4),
            )),
          ]),
        ),
        const SizedBox(height: Sp.md),
      ],
      // 🎯 Hero: peer + signal + SNR + MCS
      if (peer != null) _heroCard(peer),
      if (peer != null) const SizedBox(height: Sp.md),
      // ⚖️ Signal margin + Capacity utilization
      if (peer != null && peer.dlSignalExpect != null) _marginCard(peer),
      if (peer != null && peer.dlSignalExpect != null)
        const SizedBox(height: Sp.md),
      // 📊 Link performance
      if (peer != null) _linkPerformanceCard(peer),
      if (peer != null) const SizedBox(height: Sp.md),
      // 🌡️ System (CPU/RAM/Uptime)
      _systemCard(s),
      const SizedBox(height: Sp.md),
      // 🔌 Ethernet
      if (s.interfaces.isNotEmpty) _ethernetCard(s),
      if (s.interfaces.isNotEmpty) const SizedBox(height: Sp.md),
      // 📍 Location
      if (s.hasLocation) _locationCard(s),
      if (s.hasLocation) const SizedBox(height: Sp.md),
      // ℹ️ Info (firmware + sector)
      _infoCard(s, peer),
    ]);
  }

  // ═══════════════════════════════════════════════════════
  // Header controls
  // ═══════════════════════════════════════════════════════
  Widget _controlBar() {
    final freshMs = _lastFetch != null
        ? DateTime.now().difference(_lastFetch!).inSeconds
        : null;
    return Row(children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: _monitoring ? AppColors.successSoftBg : AppColors.borderSoft,
          borderRadius: BorderRadius.circular(R.card),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          // 2026-08-18: النقطة الخضراء تبقى دائماً — التبديل السابق
          // بـCircularProgressIndicator كان يبدو كأنّ الجهاز فُصل ورجع.
          // الآن: opacity pulse خفيف فقط عند _loading (يوحي التحديث
          // بدون كسر استمرارية "الحيّة").
          AnimatedOpacity(
            duration: const Duration(milliseconds: 400),
            opacity: _loading ? 0.35 : 1.0,
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _monitoring ? AppColors.success : AppColors.textLow,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
              _monitoring
                  ? (freshMs != null ? tl('مباشر · قبل {0}ث', [freshMs]) : tl('مباشر'))
                  : tl('موقوف'),
              style: AppType.microBold(
                  color: _monitoring ? AppColors.success : AppColors.textMid)),
        ]),
      ),
      const Spacer(),
      IconButton(
        onPressed: _loading ? null : _fetch,
        icon: Icon(LucideIcons.refreshCw300, size: 16, color: AppColors.textMid),
        tooltip: tl('تحديث الآن'),
      ),
      IconButton(
        onPressed: _monitoring ? _stopMonitoring : _startMonitoring,
        icon: Icon(_monitoring ? LucideIcons.pause300 : LucideIcons.play300,
            size: 16, color: AppColors.textMid),
        tooltip: _monitoring ? tl('إيقاف المراقبة') : tl('بدء المراقبة'),
      ),
    ]);
  }

  // ═══════════════════════════════════════════════════════
  // 🎯 Hero — peer name + signal + SNR + MCS
  // ═══════════════════════════════════════════════════════
  Widget _heroCard(UbntStation peer) {
    final signalColor = _signalColor(peer.signal);
    final peerName = peer.hostname ?? peer.mac;
    final snr = peer.snr;

    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            signalColor.withValues(alpha: 0.10),
            signalColor.withValues(alpha: 0.02),
          ],
        ),
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: signalColor.withValues(alpha: 0.35)),
      ),
      child: Column(children: [
        // Peer name + link status
        Row(children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: peer.isLinked60 ? AppColors.success : AppColors.error,
              boxShadow: peer.isLinked60
                  ? [
                      BoxShadow(
                          color: AppColors.successSoftBorder, blurRadius: 6),
                    ]
                  : null,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              peerName,
              style: TextStyle(
                  fontSize: 16,
                  height: 1.3,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textHi),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: AppColors.brandSoftBg,
              borderRadius: BorderRadius.circular(R.pill),
            ),
            child: Text('60 GHz',
                style: AppType.daysWordBold(color: AppColors.brandAccent)),
          ),
        ]),
        const SizedBox(height: 12),
        // 4 metrics: RSSI | SNR | MCS RX | MCS TX
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                  child: _heroMetric(
                icon: LucideIcons.signal300,
                label: 'RSSI',
                value: '${peer.signal}',
                unit: 'dBm',
                color: signalColor,
              )),
              _heroDivider(),
              Expanded(
                  child: _heroMetric(
                icon: LucideIcons.activity300,
                label: 'SNR',
                value: snr != null ? '$snr' : '—',
                unit: snr != null ? 'dB' : '',
                color: snr != null ? _snrColor(snr) : AppColors.textLow,
              )),
              _heroDivider(),
              Expanded(
                  child: _heroMetric(
                icon: LucideIcons.arrowDown300,
                label: 'RX MCS',
                value: peer.rxMcs?.toString() ?? '—',
                unit: '',
                color: AppColors.success,
              )),
              _heroDivider(),
              Expanded(
                  child: _heroMetric(
                icon: LucideIcons.arrowUp300,
                label: 'TX MCS',
                value: peer.txMcs?.toString() ?? '—',
                unit: '',
                color: AppColors.brandAccent,
              )),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // شرائط قوّة الإشارة والـSNR (بصريّة، تصعد وتنزل مع القيم)
        _qualityBar(
          label: tl('قوّة الإشارة'),
          percent: _signalPercent(peer.signal),
          badge: _signalLabel(peer.signal),
          color: signalColor,
        ),
        const SizedBox(height: 8),
        _qualityBar(
          label: 'SNR',
          percent: snr != null ? _snrPercent(snr) : 0,
          badge: snr != null ? _snrLabel(snr) : '—',
          color: snr != null ? _snrColor(snr) : AppColors.textLow,
        ),
        const SizedBox(height: 10),
        // MAC
        Align(
          // اتّجاهيّ: العنوان يلتصق ببداية السطر — يميناً عربيّاً ويساراً
          // إنجليزيّاً. `centerRight` كان يثبّته يميناً في الحالتين.
          alignment: AlignmentDirectional.centerStart,
          child: Copyable(
            label: tl('الماك'),
            value: peer.mac,
            child: Text(peer.mac,
                textDirection: TextDirection.ltr,
                style: TextStyle(
                    fontSize: 10.5, height: 1.3, color: AppColors.textLow)),
          ),
        ),
      ]),
    );
  }

  /// شريط جودة بصري — يشتغل مثل CPU%: يرتفع/ينخفض مع القيم.
  /// يعرض label + badge (تسمية) على اليمين + progress bar ملوّن.
  Widget _qualityBar({
    required String label,
    required double percent,
    required String badge,
    required Color color,
  }) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Text(label, style: AppType.microBold(color: AppColors.textMid)),
        const Spacer(),
        Text(badge, style: AppType.microBold(color: color)),
        const SizedBox(width: 6),
        Text('${percent.round()}%',
            textDirection: TextDirection.ltr,
            style: AppType.microBold(color: color)),
      ]),
      const SizedBox(height: 4),
      LayoutBuilder(builder: (context, constraints) {
        final fillWidth =
            constraints.maxWidth * (percent / 100).clamp(0.0, 1.0);
        return Stack(children: [
          Container(
            height: 8,
            decoration: BoxDecoration(
              color: AppColors.borderSoft,
              borderRadius: BorderRadius.circular(R.sm),
            ),
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 500),
            curve: Curves.easeOutCubic,
            height: 8,
            width: fillWidth,
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [
                color.withValues(alpha: 0.6),
                color,
              ]),
              borderRadius: BorderRadius.circular(R.sm),
              boxShadow: [
                BoxShadow(
                    color: color.withValues(alpha: 0.4),
                    blurRadius: 4,
                    offset: const Offset(0, 1)),
              ],
            ),
          ),
        ]);
      }),
    ]);
  }

  Widget _heroDivider() => Container(
        width: 1,
        margin: const EdgeInsets.symmetric(horizontal: 4),
        color: AppColors.borderSoft,
      );

  Widget _heroMetric({
    required IconData icon,
    required String label,
    required String value,
    required String unit,
    required Color color,
  }) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 12, color: color),
      const SizedBox(height: 2),
      Text(label, style: AppType.daysWordBold(color: AppColors.textMid)),
      const SizedBox(height: 2),
      Text(value,
          textDirection: TextDirection.ltr,
          style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: color,
              height: 1)),
      if (unit.isNotEmpty)
        Text(unit, style: AppType.daysWord(color: AppColors.textLow)),
    ]);
  }

  // ═══════════════════════════════════════════════════════
  // ⚖️ Signal margin card
  // ═══════════════════════════════════════════════════════
  Widget _marginCard(UbntStation peer) {
    final actual = peer.signal;
    final expected = peer.dlSignalExpect!;
    final margin = peer.signalMargin!;
    final utilization = peer.capacityUtilization;

    final marginColor = margin >= -3
        ? AppColors.success
        : margin >= -8
            ? AppColors.warning
            : AppColors.error;

    final utilColor = utilization == null
        ? AppColors.textLow
        : utilization >= 90
            ? AppColors.success
            : utilization >= 60
                ? AppColors.warning
                : AppColors.error;

    return _cardWrapper(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(LucideIcons.gauge300, size: 16, color: AppColors.brand),
          const SizedBox(width: 6),
          Text(tl('هامش الإشارة والسعة'), style: AppType.bodyBold()),
        ]),
        const SizedBox(height: 12),
        // Signal margin
        IntrinsicHeight(
          child: Row(children: [
            Expanded(
                child: _marginTile(
              label: tl('الفعلي'),
              value: '$actual',
              unit: 'dBm',
              color: AppColors.textHi,
            )),
            const _MarginArrow(),
            Expanded(
                child: _marginTile(
              label: tl('المتوقّع'),
              value: '$expected',
              unit: 'dBm',
              color: AppColors.textMid,
            )),
            _heroDivider(),
            Expanded(
                child: _marginTile(
              label: tl('الهامش'),
              value: margin >= 0 ? '+$margin' : '$margin',
              unit: 'dB',
              color: marginColor,
            )),
          ]),
        ),
        const SizedBox(height: 12),
        // Capacity utilization
        if (utilization != null) ...[
          Row(children: [
            Text(tl('استغلال السعة'),
                style: AppType.microBold(color: AppColors.textMid)),
            const Spacer(),
            Text('${utilization.round()}%',
                textDirection: TextDirection.ltr,
                style: AppType.bodyBold(color: utilColor)),
          ]),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(R.pill),
            child: LinearProgressIndicator(
              value: (utilization / 100).clamp(0.0, 1.0),
              minHeight: 6,
              backgroundColor: AppColors.border,
              valueColor: AlwaysStoppedAnimation(utilColor),
            ),
          ),
        ],
      ]),
    );
  }

  Widget _marginTile({
    required String label,
    required String value,
    required String unit,
    required Color color,
  }) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: AppType.daysWordBold(color: AppColors.textMid)),
      const SizedBox(height: 2),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(value,
              textDirection: TextDirection.ltr,
              style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: color,
                  height: 1)),
          const SizedBox(width: 2),
          Text(unit,
              style: TextStyle(
                  fontSize: 9.5, height: 1.2, color: AppColors.textLow)),
        ],
      ),
    ]);
  }

  // ═══════════════════════════════════════════════════════
  // 📊 Link performance — distance, capacity, uptime, sector
  // ═══════════════════════════════════════════════════════
  Widget _linkPerformanceCard(UbntStation peer) {
    final distanceKm = peer.distanceMeters != null
        ? (peer.distanceMeters! / 1000).toStringAsFixed(2)
        : null;
    final dlMbps = peer.dlCapacityKbps != null
        ? (peer.dlCapacityKbps! / 1000).toStringAsFixed(0)
        : null;
    final ulMbps = peer.ulCapacityKbps != null
        ? (peer.ulCapacityKbps! / 1000).toStringAsFixed(0)
        : null;
    final linkUptime =
        peer.linkUptimeSec != null ? _formatUptime(peer.linkUptimeSec!) : null;

    return _cardWrapper(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(LucideIcons.radioTower300, size: 16, color: AppColors.brand),
          const SizedBox(width: 6),
          Text(tl('أداء اللنك'), style: AppType.bodyBold()),
        ]),
        const SizedBox(height: 12),
        // Row 1: سعة التحميل | سعة الرفع
        IntrinsicHeight(
          child: Row(children: [
            Expanded(
                child: _valueCard(
              icon: LucideIcons.arrowDown300,
              label: tl('سعة التحميل'),
              value: dlMbps ?? '—',
              unit: 'Mbps',
              color: AppColors.success,
            )),
            const SizedBox(width: 8),
            Expanded(
                child: _valueCard(
              icon: LucideIcons.arrowUp300,
              label: tl('سعة الرفع'),
              value: ulMbps ?? '—',
              unit: 'Mbps',
              color: AppColors.brandAccent,
            )),
          ]),
        ),
        const SizedBox(height: 8),
        // Row 2: Distance | Link uptime | Sector
        IntrinsicHeight(
          child: Row(children: [
            Expanded(
                child: _valueCard(
              icon: LucideIcons.mapPin300,
              label: tl('المسافة'),
              value: distanceKm ?? '—',
              unit: 'km',
              color: AppColors.brandAccent,
            )),
            const SizedBox(width: 8),
            Expanded(
                child: _valueCard(
              icon: LucideIcons.clock300,
              label: tl('مدّة اللنك'),
              value: linkUptime ?? '—',
              unit: '',
              color: AppColors.textHi,
            )),
            const SizedBox(width: 8),
            Expanded(
                child: _valueCard(
              icon: LucideIcons.compass300,
              label: 'Sector',
              value: peer.rxSector != null && peer.txSector != null
                  ? '${peer.rxSector}/${peer.txSector}'
                  : '—',
              unit: '',
              color: AppColors.warning,
            )),
          ]),
        ),
      ]),
    );
  }

  // ═══════════════════════════════════════════════════════
  // 🌡️ System card — CPU/RAM/Uptime
  // ═══════════════════════════════════════════════════════
  Widget _systemCard(UbntStats s) {
    final cpuPercent = s.host.cpuload?.toDouble();
    final memPercent = s.memUsedPercent ?? 0;

    return _cardWrapper(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(LucideIcons.cpu300, size: 16, color: AppColors.brand),
          const SizedBox(width: 6),
          Text(tl('النظام'), style: AppType.bodyBold()),
          const Spacer(),
          if (s.host.temperature != 0)
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(LucideIcons.thermometer300,
                  size: 12, color: _tempColor(s.host.temperature)),
              const SizedBox(width: 2),
              Text('${s.host.temperature}°C',
                  textDirection: TextDirection.ltr,
                  style:
                      AppType.pillBold(color: _tempColor(s.host.temperature))),
            ]),
        ]),
        const SizedBox(height: 12),
        // CPU
        _percentRow(
          icon: LucideIcons.cpu300,
          label: 'CPU',
          percent: cpuPercent,
          // لم تُقرأ ⇒ «—» (أو «يُقاس…» حتى تصل القراءة الكاملة) — لا «0%».
          detail: cpuPercent == null ? (_partial ? tl('يُقاس…') : '—') : '${cpuPercent.round()}%',
        ),
        const SizedBox(height: 8),
        // RAM
        if (s.memTotalMb != null && s.memUsedMb != null)
          _percentRow(
            icon: LucideIcons.memoryStick300,
            label: 'RAM',
            percent: memPercent,
            detail: '${s.memUsedMb} / ${s.memTotalMb} MB',
          ),
        const SizedBox(height: 8),
        // Uptime
        Row(children: [
          Icon(LucideIcons.timer300, size: 14, color: AppColors.textMid),
          const SizedBox(width: 6),
          Text('Uptime', style: AppType.pillBold(color: AppColors.textMid)),
          const Spacer(),
          Text(_formatUptime(s.host.uptime),
              textDirection: TextDirection.ltr, style: AppType.bodyBold()),
        ]),
      ]),
    );
  }

  /// [percent] null: لم تُقرأ ⇒ شريطٌ فارغ ولونٌ خافت، والنصّ في [detail].
  Widget _percentRow({
    required IconData icon,
    required String label,
    required double? percent,
    required String detail,
  }) {
    final p = percent;
    final color = p == null ? AppColors.textLow : _percentColor(p);
    return Row(children: [
      Icon(icon, size: 14, color: AppColors.textMid),
      const SizedBox(width: 6),
      SizedBox(
        width: 32,
        child: Text(label, style: AppType.pillBold(color: AppColors.textMid)),
      ),
      Expanded(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(R.pill),
          child: LinearProgressIndicator(
            value: p == null ? 0 : (p / 100).clamp(0.0, 1.0),
            minHeight: 6,
            backgroundColor: AppColors.border,
            valueColor: AlwaysStoppedAnimation(color),
          ),
        ),
      ),
      const SizedBox(width: 8),
      SizedBox(
        width: 110,
        child: Text(detail,
            textAlign: TextAlign.end,
            textDirection: TextDirection.ltr,
            style: AppType.pillBold(color: color)),
      ),
    ]);
  }

  // ═══════════════════════════════════════════════════════
  // 🔌 Ethernet — lanSpeed + real-time RX/TX
  // ═══════════════════════════════════════════════════════
  Widget _ethernetCard(UbntStats s) {
    final eths = s.interfaces.where((i) => i.ifname.startsWith('eth')).toList();
    if (eths.isEmpty) return const SizedBox.shrink();

    return _cardWrapper(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(LucideIcons.cable300, size: 16, color: AppColors.brand),
          const SizedBox(width: 6),
          Text('Ethernet', style: AppType.bodyBold()),
          const Spacer(),
          if (s.lanSpeed != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.successSoftBg,
                borderRadius: BorderRadius.circular(R.pill),
              ),
              child: Text(s.lanSpeed!,
                  textDirection: TextDirection.ltr,
                  style: AppType.daysWordBold(color: AppColors.success)),
            ),
        ]),
        const SizedBox(height: 8),
        DeskRows(children: [for (final iface in eths) _ethRow(iface)]),
      ]),
    );
  }

  Widget _ethRow(UbntInterface iface) {
    final rate = _rates[iface.ifname];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: iface.plugged ? AppColors.success : AppColors.textLow,
          ),
        ),
        const SizedBox(width: 6),
        Text(iface.ifname, style: AppType.pillBold(color: AppColors.textHi)),
        if (iface.speed != null && iface.speed! > 0) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: AppColors.brandSoftBg,
              borderRadius: BorderRadius.circular(R.pill),
            ),
            child: Text('${iface.speed}M',
                style: AppType.daysWordBold(color: AppColors.brand)),
          ),
        ],
        const Spacer(),
        if (rate != null)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(LucideIcons.arrowDown300, size: 10, color: AppColors.success),
            Text(' ${_formatBps(rate.rxBps)}',
                textDirection: TextDirection.ltr,
                style: AppType.microBold(color: AppColors.textHi)),
            const SizedBox(width: 8),
            Icon(LucideIcons.arrowUp300, size: 10, color: AppColors.brandAccent),
            Text(' ${_formatBps(rate.txBps)}',
                textDirection: TextDirection.ltr,
                style: AppType.microBold(color: AppColors.textHi)),
          ]),
      ]),
    );
  }

  // ═══════════════════════════════════════════════════════
  // 📍 Location
  // ═══════════════════════════════════════════════════════
  Widget _locationCard(UbntStats s) {
    final lat = s.latitude!.toStringAsFixed(6);
    final lng = s.longitude!.toStringAsFixed(6);
    final mapsUrl = 'https://www.google.com/maps/search/?api=1&query=$lat,$lng';

    return _cardWrapper(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(LucideIcons.mapPin300, size: 16, color: AppColors.brand),
          const SizedBox(width: 6),
          Text(tl('الموقع'), style: AppType.bodyBold()),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text('$lat, $lng',
                    textDirection: TextDirection.ltr,
                    style: AppType.pillBold(color: AppColors.textHi)),
                const SizedBox(height: 2),
                Text(tl('اضغط لنسخ الإحداثيّات'),
                    style: TextStyle(
                        fontSize: 9.5, height: 1.2, color: AppColors.textLow)),
              ])),
          IconButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: '$lat,$lng'));
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(tl('نُسخت الإحداثيّات')),
                    duration: Duration(seconds: 2),
                    behavior: SnackBarBehavior.floating));
              }
            },
            icon: Icon(LucideIcons.copy300, size: 16, color: AppColors.textMid),
            tooltip: tl('نسخ'),
          ),
          IconButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: mapsUrl));
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(tl('نُسخ رابط Google Maps')),
                    duration: Duration(seconds: 2),
                    behavior: SnackBarBehavior.floating));
              }
            },
            icon: Icon(LucideIcons.externalLink300,
                size: 16, color: AppColors.brand),
            tooltip: tl('نسخ رابط Google Maps'),
          ),
        ]),
      ]),
    );
  }

  // ═══════════════════════════════════════════════════════
  // ℹ️ Info
  // ═══════════════════════════════════════════════════════
  Widget _infoCard(UbntStats s, UbntStation? peer) {
    final essid = s.wireless?.essid ?? '—';
    // firmware مثل GP.ipq806x.v2.6.8.48409 → نُبرز v2.6.8
    final fw = s.host.fwversion;
    final fwShort = _extractVersion(fw);

    return ExpandableSection(
      key: PageStorageKey('af60-${widget.device.id}-info'),
      initiallyExpanded: true,
      header: Row(children: [
        Icon(LucideIcons.info300, size: 16, color: AppColors.brand),
        const SizedBox(width: 6),
        Text(tl('معلومات الجهاز'), style: AppType.bodyBold()),
      ]),
      content: Column(children: [
        _infoRow('Platform', s.host.devmodel),
        _infoRow('Firmware', fwShort.isNotEmpty ? fwShort : fw),
        _infoRow('ESSID', essid),
        if (peer != null && peer.mac.isNotEmpty) _infoRow('Peer MAC', peer.mac),
        for (final e in s.extras) _extraRow(e.k, e.v),
      ]),
    );
  }

  /// حقيقةٌ إضافيّة (UbntStats.extras) — عربيّةٌ بأرقام، فلا اتّجاه LTR مفروض، وتلتفّ بدل أن تفيض.
  Widget _extraRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: AppType.pillBold(color: AppColors.textMid)),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Text(iso(value), textAlign: TextAlign.end, maxLines: 2, style: AppType.pillBold(color: AppColors.textHi)),
        ),
      ]),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Text(label, style: AppType.pillBold(color: AppColors.textMid)),
        const SizedBox(width: Sp.sm),
        // ⚠️ `Expanded` لا `Spacer()+Flexible`: لكليهما flex=1 فيتقاسمان
        // الفراغ، و`Flexible` بالملاءمة الرخوة تأخذ مقاسها الطبيعي فقط
        // فيضيع نصيبها بلا إعادة توزيع — وتبقى القيمة بعيدةً عن النهاية
        // بفجوة. `Expanded` يبتلع الفراغ كلّه و`textAlign: end` يلصقها.
        Expanded(
            child: Copyable(
          label: label,
          value: value,
          child: Text(value,
              textDirection: TextDirection.ltr,
              style: AppType.pillBold(color: AppColors.textHi),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end),
        )),
      ]),
    );
  }

  // ═══════════════════════════════════════════════════════
  // Helpers
  // ═══════════════════════════════════════════════════════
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

  Widget _valueCard({
    required IconData icon,
    required String label,
    required String value,
    required String unit,
    required Color color,
  }) {
    final hasSpace = value.contains(' ');
    final valueSize = hasSpace ? 15.0 : 18.0;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: color.withValues(alpha: 0.20)),
      ),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(children: [
              Icon(icon, size: 12, color: color),
              const SizedBox(width: 4),
              Text(label,
                  style: AppType.daysWordBold(color: AppColors.textMid)),
            ]),
            const SizedBox(height: 8),
            Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(value,
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                          fontSize: valueSize,
                          fontWeight: FontWeight.w700,
                          color: color,
                          height: 1)),
                  if (unit.isNotEmpty) ...[
                    const SizedBox(width: 2),
                    Text(unit,
                        style: AppType.daysWord(color: AppColors.textLow)),
                  ],
                ]),
          ]),
    );
  }

  Widget _errorCard() {
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.dangerSoftBg,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.dangerSoftBorder),
      ),
      child: Row(children: [
        Icon(LucideIcons.circleAlert300, size: 20, color: AppColors.error),
        const SizedBox(width: 8),
        Expanded(
            child: Text(_error ?? tl('خطأ'),
                style: AppType.bodyStrong(color: AppColors.error))),
        TextButton(onPressed: _fetch, child: Text(tl('إعادة'))),
      ]),
    );
  }

  // ── color/label helpers ─────────────────────────────
  Color _signalColor(int dbm) => Grade.signal(dbm).fill;

  String _signalLabel(int dbm) {
    if (dbm >= -60) return tl('ممتازة');
    if (dbm >= -70) return tl('جيّدة');
    if (dbm >= -80) return tl('مقبولة');
    return tl('ضعيفة');
  }

  /// dBm → % — mapping خطّي بين -95 (0%) و -40 (100%).
  /// airFiber 60 عادةً بين -70 و -40 = 45%..100%.
  double _signalPercent(int dbm) {
    if (dbm >= -40) return 100.0;
    if (dbm <= -95) return 0.0;
    return ((dbm + 95) / 55 * 100).clamp(0.0, 100.0);
  }

  Color _snrColor(int snr) => Grade.snr(snr).fill;

  /// SNR → % — mapping خطّي بين 0 (0%) و 40 (100%).
  double _snrPercent(int snr) {
    if (snr >= 40) return 100.0;
    if (snr <= 0) return 0.0;
    return (snr / 40 * 100).clamp(0.0, 100.0);
  }

  String _snrLabel(int snr) {
    if (snr >= 25) return tl('ممتاز');
    if (snr >= 15) return tl('جيّد');
    if (snr >= 10) return tl('مقبول');
    return tl('ضعيف');
  }

  Color _tempColor(int t) => Grade.temperature(t).fill;

  Color _percentColor(double p) => Grade.percentHigherBetter(p).fill;

  String _formatUptime(int seconds) {
    if (seconds <= 0) return '—';
    final d = seconds ~/ 86400;
    final h = (seconds % 86400) ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    if (d > 0) return '${d}d ${h}h';
    if (h > 0) return '${h}h ${m}m';
    return '${m}m';
  }

  String _formatBps(int bps) {
    if (bps < 1000) return '${bps}b';
    if (bps < 1000000) return '${(bps / 1000).toStringAsFixed(1)}K';
    if (bps < 1000000000) return '${(bps / 1000000).toStringAsFixed(1)}M';
    return '${(bps / 1000000000).toStringAsFixed(2)}G';
  }

  String _extractVersion(String fw) {
    // "GP.ipq806x.v2.6.8.48409.251217.1118" → "v2.6.8"
    final m = RegExp(r'v(\d+\.\d+\.\d+)').firstMatch(fw);
    return m != null ? 'v${m.group(1)}' : '';
  }
}

// Small arrow used between margin tiles
class _MarginArrow extends StatelessWidget {
  const _MarginArrow();
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Icon(LucideIcons.arrowRight300, size: 12, color: AppColors.textLow),
    );
  }
}

class _BytesPoint {
  final int rx, tx;
  final DateTime at;
  const _BytesPoint(this.rx, this.tx, this.at);
}

class _IfaceRate {
  final int rxBps, txBps;
  const _IfaceRate({required this.rxBps, required this.txBps});
}
