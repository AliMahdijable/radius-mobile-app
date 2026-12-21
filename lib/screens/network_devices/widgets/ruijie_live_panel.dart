import 'dart:async';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/ruijie_api.dart';
import '../../../api/network_devices_api.dart';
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
import '../../../core/platform/desktop_layout.dart';
import '../../../core/util/bidi.dart';
import 'desk_device_kit.dart';
import '../../../core/widgets/copyable.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/core/util/format.dart' show arHours, arMinutes;

/// لوحة مراقبة حيّة لأجهزة Ruijie / Reyee (SNMP v2c فقط).
///
/// MVP: header + CPU/RAM/uptime + قائمة interfaces مع Rx/Tx rates.
/// المتبقّي: temperature، wireless clients، AP count، reboot (Phase 2).
class RuijieLivePanel extends StatefulWidget {
  final NetworkDevice device;
  const RuijieLivePanel({super.key, required this.device});

  @override
  State<RuijieLivePanel> createState() => _RuijieLivePanelState();
}

class _RuijieLivePanelState extends State<RuijieLivePanel> {
  RuijieStats? _stats;
  bool _loading = false;
  String? _error;
  Timer? _timer;
  bool _monitoring = false;
  DateTime? _lastFetch;

  /// آخر عمرِ ارتباطٍ رأيناه، ومتى رأيناه أوّل مرّة.
  ///
  /// ⚠️ فيرموير airMetro يُحدّث جدوله اللاسلكيّ على فتراتٍ متباعدة —
  /// رصدتُه ثابتاً عشر دقائق كاملة بينما `sysUpTime` يتقدّم لحظيّاً.
  /// فلو عرضنا «الإشارة −43 · مباشر» لكذبنا على المشغّل وهو يقرّر
  /// بناءً عليها. نتتبّع التكرار لنقول عمر القياس صراحةً.
  int? _lastActive;
  DateTime? _lastActiveSeenAt;

  /// سلسلة الترفك الكلّيّ للرسم. تُبنى من فروق العدّادات لأنّ IF-MIB
  /// لا يعطي معدّلاً — ولذلك تحتاج قراءتين قبل أن يظهر المنحنى.
  final List<_TrafficPoint> _traffic = [];
  static const _maxTraffic = 30;

  /// اسم المنفذ الذي يرسمه المنحنى — يُعرَض في العنوان حتّى لا يُقرأ
  /// الرسم على أنّه «كلّ شيء».
  String? _uplinkName;

  /// هل عُرف المنفذ بالاسم (‏WAN) أم اختير لأنّه الأثقل؟
  ///
  /// الفرق ليس تفصيلاً: على منفذ صعودٍ حقيقيّ «الوارد» تنزيلٌ من
  /// الإنترنت. وعلى منفذ سويتش لا اتّجاه إنترنت أصلاً — ما يدخل من
  /// منفذٍ يخرج من جاره، فتسميته «تنزيلاً» تُضلّل المشغّل.
  bool _uplinkIsWan = false;

  /// آخر bytes لكل interface — لحساب rate delta
  final Map<int, _BytesPoint> _lastBytes = {};
  final Map<int, _IfaceRate> _rates = {};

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
    _stats = DeviceStatsCache.instance.seedFor<RuijieStats>(widget.device.id);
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
      // نفس نمط Mimosa: community يُحفَظ في creds['community']، مع fallback
      // على 'pass' للتوافق مع أي form قديم.
      final community = NetworkDevicesApi.snmpCommunityOf(creds, widget.device.protocol);
      if (kDebugMode) {
        debugPrint('🔵 Ruijie creds len=${community.length} '
            'port=${widget.device.apiPort ?? 161}');
      }
      if (community.isEmpty) {
        throw RuijieException(
          tl('لم يتم إعداد SNMP community.\n'
          'عدّل الجهاز وأدخل الـcommunity (أنشئه من Reyee web UI: '
          'Advanced → Basics → SNMP، ثمّ أنشئ Read Community).'),
        );
      }

      final stats = await RuijieApi.fetchStats(
        host: widget.device.ip,
        port: widget.device.apiPort ?? 161,
        community: community,
        onPartialReady: _stats == null
            ? (partial) {
                if (!mounted) return;
                setState(() => _stats = partial);
              }
            : null,
      );
      if (!mounted) return;

      final now = DateTime.now();
      // احسب rates من delta
      if (_lastFetch != null) {
        final elapsed = now.difference(_lastFetch!).inMilliseconds / 1000.0;
        if (elapsed > 0) {
          for (final iface in stats.ifaces) {
            final prev = _lastBytes[iface.index];
            if (prev != null) {
              final dRx = iface.rxBytes - prev.rxBytes;
              final dTx = iface.txBytes - prev.txBytes;
              if (dRx >= 0 && dTx >= 0) {
                final rxBps = (dRx * 8 / elapsed).round();
                final txBps = (dTx * 8 / elapsed).round();
                const maxSaneBps = 10000000000; // 10 Gbps sanity
                if (rxBps <= maxSaneBps && txBps <= maxSaneBps) {
                  _rates[iface.index] = _IfaceRate(rxBps: rxBps, txBps: txBps);
                }
              }
            }
            _lastBytes[iface.index] = _BytesPoint(
              rxBytes: iface.rxBytes,
              txBytes: iface.txBytes,
              at: now,
            );
          }
        }
      } else {
        for (final iface in stats.ifaces) {
          _lastBytes[iface.index] = _BytesPoint(
            rxBytes: iface.rxBytes,
            txBytes: iface.txBytes,
            at: now,
          );
        }
      }
        // 🐛 بلاغ المستخدم ٢٠٢٦-٠٩-٢٨: «خابط أعلى أبلود وعلى داونلود».
        //
        // كان المنحنى يجمع معدّلات **كلّ** الواجهات. والبايت الواحد
        // يمرّ على منفذ LAN وعلى WAN وعلى الجسر، فيُعَدّ ثلاث مرّات —
        // رقمٌ مضخَّمٌ واتّجاهٌ بلا معنى: ما هو «صاعد» على LAN هو
        // «نازل» على WAN، فجمعهما يُلغي الدلالة أصلاً.
        //
        // الصواب منفذٌ واحدٌ يُسمّى في العنوان: منفذ الصعود. وعليه
        // «نازل» تعني من الإنترنت و«صاعد» إليه — كما يفهمها المشغّل.
        final up = stats.uplink;
        _uplinkName = up?.name;
        _uplinkIsWan = stats.uplinkIsWan;
        final r = up == null ? null : _rates[up.index];
        if (r != null) {
          _traffic.add(_TrafficPoint(rx: r.rxBps, tx: r.txBps));
          if (_traffic.length > _maxTraffic) {
            _traffic.removeRange(0, _traffic.length - _maxTraffic);
          }
        }

        final a = stats.link?.activeSeconds;
        if (a != null && a != _lastActive) {
          _lastActive = a;
          _lastActiveSeenAt = DateTime.now();
        }

      setState(() {
        _stats = stats;
        DeviceStatsCache.instance.putRaw(widget.device.id, stats);
        _loading = false;
        _error = null;
        _lastFetch = now;
      });
      DeviceReadHealth.instance.ok(widget.device.id);
    } catch (e) {
      final msg = e is RuijieException ? e.message : humanError(e);
      DeviceReadHealth.instance.failed(widget.device.id, msg);
      if (!mounted) return;
      setState(() {
        _error = msg;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_stats == null && _error != null) return _errorCard();
    if (_stats == null) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.border),
        )),
        child: const Center(child: CircularProgressIndicator()),
      );
    }
    final s = _stats!;
    if (DesktopScope.of(context)) return _deskBuild(s);
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(children: [
        if (_error != null && _stats != null) _staleBanner(),
        _header(s),
        const SizedBox(height: Sp.md),
        _monitorControls(),
        const SizedBox(height: Sp.md),
        _systemStats(s),
        if (_traffic.length >= 2) ...[
          const SizedBox(height: 4),
          _trafficGraph(),
        ],
        if (s.isBridge) ...[
          const SizedBox(height: Sp.md),
          ExpandableSection(
            key: PageStorageKey('ruijie-${widget.device.id}-bridge'),
            initiallyExpanded: true,
            header: Row(children: [
              Icon(LucideIcons.radioTower300, size: 14, color: AppColors.brand),
              const SizedBox(width: 6),
              Text(tl('الوصلة اللاسلكيّة'), style: AppType.bodyBold()),
              if (s.bridgeRole != null) ...[
                const SizedBox(width: 6),
                Text('(${s.bridgeRole})',
                    style: AppType.micro(color: AppColors.textLow)),
              ],
            ]),
            content: RepaintBoundary(child: _bridgeContent(s)),
          ),
        ],
        if (s.ifaces.isNotEmpty) ...[
          const SizedBox(height: Sp.md),
          ExpandableSection(
            key: PageStorageKey('ruijie-${widget.device.id}-ifaces'),
            initiallyExpanded: true,
            header: Row(children: [
              Icon(LucideIcons.network300, size: 14, color: AppColors.brand),
              const SizedBox(width: 6),
              Text('Interfaces (${s.ifaces.length})',
                  style: AppType.bodyBold()),
            ]),
            content: DeskRows(children: [
              for (final iface in s.ifaces) _interfaceRow(iface),
            ]),
          ),
        ],
      ]),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // الحاسبة — كصفحة المايكروتك: الحقائق في شريط، والأرقام كبيرةً في صفّ، والترفك برسمٍ بنافذةٍ ثابتة،
  // والمنافذ جدولاً بجانب الوصلة اللاسلكيّة (المالك ٢٤ أكتوبر: «بشكل حاسبة وليس موبايل»). الهاتف كما هو.
  // ══════════════════════════════════════════════════════════════
  Widget _deskBuild(RuijieStats s) {
    final up = s.uplink;
    final wan = _uplinkIsWan;
    final r = up == null ? null : _rates[up.index];
    final l = s.link;
    final portsUp = s.ifaces.where((i) => i.operUp).length;
    return Column(children: [
      DeskPanelCard(children: [
        DeskLiveHeader(
          icon: LucideIcons.router300,
          title: tl('مراقبة حيّة · Ruijie (SNMP)'),
          monitoring: _monitoring,
          loading: _loading,
          status: _monitoring ? tl('مباشر · يتحدّث كلّ {0} ثوانٍ', [_refreshInterval.inSeconds]) : tl('المراقبة متوقّفة'),
          onRefresh: _loading ? null : _fetch,
          onToggle: _monitoring ? _stopMonitoring : _startMonitoring,
        ),
        if (_error != null)
          DeskNotice(
              icon: LucideIcons.triangleAlert300,
              text: tl('آخر تحديث فشل — البيانات من آخر جولة ناجحة'),
              tone: AppTone.danger),
        DeskFactsBanner(facts: [
          (icon: LucideIcons.router300, label: tl('الاسم'), value: s.sysName?.isNotEmpty == true ? s.sysName! : widget.device.name),
          if (s.sysDescr?.isNotEmpty == true) (icon: LucideIcons.tag300, label: tl('الطراز'), value: s.sysDescr!.split('\n').first),
          if (s.uptime != null) (icon: LucideIcons.clock300, label: tl('يعمل منذ'), value: deskUptimeAr(s.uptime!)),
          if (s.isBridge && s.bridgeRole != null) (icon: LucideIcons.radioTower300, label: tl('الدور'), value: s.bridgeRole!),
          if (up != null) (icon: LucideIcons.cable300, label: wan ? tl('منفذ الصعود') : tl('أنشط منفذ'), value: up.name),
        ]),
        DeskTilesRow(tiles: [
          DeskPercentTile(icon: LucideIcons.cpu300, label: tl('المعالج'), percent: s.cpuPercent),
          DeskPercentTile(icon: LucideIcons.memoryStick300, label: tl('الذاكرة'), percent: s.memPercent),
          if (s.isBridge && l != null) ...[
            DeskMetricTile(
              icon: LucideIcons.signal300,
              label: tl('الإشارة'),
              color: l.signalDbm == null ? AppColors.textLow : _signalColor(l.signalDbm),
              value: DeskBigValue(l.signalDbm?.toString() ?? '—', 'dBm', color: _signalColor(l.signalDbm)),
              footer: deskSub(l.snrDb != null ? iso('SNR ${l.snrDb} dB') : '—',
                  color: l.snrDb != null ? _snrColor(l.snrDb) : null),
            ),
            DeskMetricTile(
              icon: LucideIcons.ruler300,
              label: tl('المسافة'),
              color: AppColors.brand,
              value: DeskBigValue(l.distanceM?.toString() ?? '—', 'm', color: AppColors.brand),
              footer: deskSub(l.freqMhz != null ? tl('التردّد {0}', [iso('${l.freqMhz} MHz')]) : '—'),
            ),
          ] else
            DeskMetricTile(
              icon: LucideIcons.ethernetPort300,
              label: tl('المنافذ'),
              color: portsUp > 0 ? AppColors.success : AppColors.textLow,
              value: DeskBigValue('$portsUp/${s.ifaces.length}', '', color: portsUp > 0 ? AppColors.success : null),
              footer: deskSub(tl('تعمل')),
            ),
          DeskRateTile(
            down: true,
            bps: r?.rxBps,
            source: up?.name,
            measuring: _traffic.isEmpty,
            label: wan ? tl('التحميل') : tl('الوارد'),
          ),
          DeskRateTile(
            down: false,
            bps: r?.txBps,
            source: up?.name,
            measuring: _traffic.isEmpty,
            label: wan ? tl('الرفع') : tl('الصادر'),
          ),
        ]),
        // على منفذ صعودٍ حقيقيّ: تنزيلٌ ورفع. وعلى غيره «وارد/صادر» — اتّجاه الإنترنت لا معنى له هناك.
        DeskTrafficCard(
          samples: [for (final t in _traffic) (rx: t.rx, tx: t.tx)],
          capacity: _maxTraffic,
          interval: _refreshInterval,
          title: wan ? tl('حركة البيانات') : tl('حِمل المنفذ'),
          subtitle: up == null ? null : (wan ? tl('منفذ {0}', [up.name]) : tl('أنشط منفذ · {0}', [up.name])),
          rxLabel: wan ? tl('التحميل') : tl('وارد'),
          txLabel: wan ? tl('الرفع') : tl('صادر'),
        ),
      ]),
      const SizedBox(height: Sp.md),
      deskSideBySide(
        s.ifaces.isEmpty
            ? null
            : ExpandableSection(
                key: PageStorageKey('ruijie-${widget.device.id}-ifaces'),
                initiallyExpanded: true,
                header: DeskSectionHeader(icon: LucideIcons.network300, title: tl('المنافذ'), count: s.ifaces.length),
                content: RepaintBoundary(child: _deskIfaceTable(s.ifaces)),
              ),
        !s.isBridge
            ? null
            : ExpandableSection(
                key: PageStorageKey('ruijie-${widget.device.id}-bridge'),
                initiallyExpanded: true,
                header: DeskSectionHeader(
                    icon: LucideIcons.radioTower300, title: tl('الوصلة اللاسلكيّة'), hint: s.bridgeRole),
                content: _deskBridgeFacts(s),
              ),
      ),
    ]);
  }

  Widget _deskIfaceTable(List<RuijieInterface> rows) {
    int maxRx = 0, maxTx = 0;
    for (final i in rows) {
      final r = _rates[i.index];
      if (r != null) {
        maxRx = math.max(maxRx, r.rxBps);
        maxTx = math.max(maxTx, r.txBps);
      }
    }
    return DeskTable(
      columns: [(tl('المنفذ'), 4), (tl('السرعة'), 2), (tl('وارد ↓'), 3), (tl('صادر ↑'), 3)],
      rows: [
        for (final i in rows)
          [
            DeskNameCell(
              name: i.name,
              sub: i.operUp ? tl('يعمل') : tl('متوقّف'),
              tone: i.operUp ? AppTone.success : AppTone.neutral,
              dim: !i.operUp,
            ),
            (i.operUp && i.speedMbps > 0)
                ? Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: DeskPill(i.speedMbps >= 1000 ? '${i.speedMbps ~/ 1000}G' : '${i.speedMbps}M',
                        Grade.speedMbps(i.speedMbps)))
                : deskDash(),
            DeskRateCell(bps: i.operUp ? _rates[i.index]?.rxBps : null, down: true, max: maxRx, live: i.operUp),
            DeskRateCell(bps: i.operUp ? _rates[i.index]?.txBps : null, down: false, max: maxTx, live: i.operUp),
          ],
      ],
    );
  }

  Widget _deskBridgeFacts(RuijieStats s) {
    final l = s.link!;
    final age = _measurementAge();
    final p = s.peer;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (age != null) ...[
        DeskNotice(
          icon: LucideIcons.history300,
          text: age.inMinutes >= 5
              ? tl('الجهاز لم يُحدّث قياساته منذ {0} — الأرقام قديمة', [_fmtAge(age)])
              : tl('عمر القياس {0}', [_fmtAge(age)]),
          tone: age.inMinutes >= 5 ? AppTone.warning : AppTone.neutral,
        ),
        const SizedBox(height: Sp.md),
      ],
      DeskFactsGrid(maxColumns: 2, facts: [
        if (l.ssid != null) DeskFact(tl('اسم الشبكة (SSID)'), l.ssid!, ltr: true, copy: true),
        if (l.band != null) DeskFact(tl('النطاق'), l.band!, ltr: true),
        if (l.signalDbm != null) DeskFact(tl('الإشارة'), '${l.signalDbm} dBm', ltr: true, color: _signalColor(l.signalDbm)),
        if (l.noiseDbm != null) DeskFact(tl('الضجيج'), '${l.noiseDbm} dBm', ltr: true),
        if (l.snrDb != null) DeskFact('SNR', '${l.snrDb} dB', ltr: true, color: _snrColor(l.snrDb)),
        if (l.freqMhz != null)
          DeskFact(l.channel == null ? tl('التردّد') : tl('التردّد (القناة {0})', [l.channel]), '${l.freqMhz} MHz', ltr: true),
        if (l.distanceM != null) DeskFact(tl('المسافة'), '${l.distanceM} m', ltr: true),
        if ((l.activeSeconds ?? 0) > 0)
          DeskFact(tl('الارتباط قائمٌ منذ'), deskUptimeAr(Duration(seconds: l.activeSeconds!))),
        if (p != null && !p.isEmpty) ...[
          if (p.model != null) DeskFact(tl('طراز الطرف المقابل'), p.model!, ltr: true, copy: true),
          if (p.ip != null) DeskFact(tl('عنوان الطرف المقابل'), p.ip!, ltr: true, link: true),
          if (p.serial != null) DeskFact(tl('تسلسليّ الطرف المقابل'), p.serial!, ltr: true, copy: true),
        ],
      ]),
    ]);
  }

  Widget _header(RuijieStats s) {
    final name =
        s.sysName?.isNotEmpty == true ? s.sysName! : (widget.device.name);
    return Row(children: [
      Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: AppColors.brandSoftBg,
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.brandSoftBorder, width: 1.5),
        ),
        child: Icon(LucideIcons.router300, color: AppColors.brandAccent, size: 20),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name,
                overflow: TextOverflow.ellipsis,
                style: AppType.rowLabelBold()),
            const SizedBox(height: 2),
            Text(s.sysDescr?.split('\n').first ?? 'Ruijie / Reyee',
                overflow: TextOverflow.ellipsis,
                style: AppType.muted(color: AppColors.textMid)),
          ],
        ),
      ),
      if (s.uptime != null)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: AppColors.surfaceSunken,
            borderRadius: BorderRadius.circular(R.sm),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(LucideIcons.clock300, size: 10, color: AppColors.textMid),
            const SizedBox(width: 4),
            Text(_formatUptime(s.uptime!),
                style: TextStyle(fontSize: 10.5, height: 1.3, color: AppColors.textMid)),
          ]),
        ),
    ]);
  }

  Widget _monitorControls() {
    return Row(children: [
      IconButton(
        onPressed: _monitoring ? _stopMonitoring : _startMonitoring,
        icon:
            Icon(_monitoring ? LucideIcons.pause300 : LucideIcons.play300, size: 16),
        tooltip: _monitoring ? tl('إيقاف') : tl('تشغيل'),
      ),
      IconButton(
        onPressed: _loading ? null : _fetch,
        icon: _loading
            ? const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(LucideIcons.refreshCw300, size: 16),
        tooltip: tl('تحديث'),
      ),
      const SizedBox(width: 4),
      Expanded(
        child: Text(
          _monitoring
              ? tl('مراقبة حيّة (SNMP) • تحديث كل {0}s', [_refreshInterval.inSeconds])
              : tl('المراقبة متوقّفة'),
          style: TextStyle(fontSize: 10.5, height: 1.3, color: AppColors.textLow),
        ),
      ),
    ]);
  }

  Widget _systemStats(RuijieStats s) {
    return Row(children: [
      Expanded(
          child: _metricCard(
        label: 'CPU',
        value: s.cpuPercent,
        unit: '%',
        color: _percentColor(s.cpuPercent),
        icon: LucideIcons.cpu300,
      )),
      const SizedBox(width: Sp.sm),
      Expanded(
          child: _metricCard(
        label: 'RAM',
        value: s.memPercent,
        unit: '%',
        color: _percentColor(s.memPercent),
        icon: LucideIcons.memoryStick300,
      )),
    ]);
  }

  Widget _metricCard({
    required String label,
    required double? value,
    required String unit,
    required Color color,
    required IconData icon,
  }) {
    final display = value != null ? '${value.toStringAsFixed(0)}$unit' : '—';
    final percent = (value ?? 0).clamp(0.0, 100.0) / 100.0;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(icon, size: 12, color: AppColors.textMid),
            const SizedBox(width: 4),
            Text(label,
                style: TextStyle(
                    fontSize: 10.5, height: 1.3,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textMid)),
            const Spacer(),
            Text(display,
                style: AppType.rowLabelBold(color: color)),
          ]),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(R.pill),
            child: LinearProgressIndicator(
              value: value == null ? null : percent,
              minHeight: 4,
              backgroundColor: AppColors.border,
              valueColor: AlwaysStoppedAnimation(color),
            ),
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════════
  // منحنى الترفك
  // ══════════════════════════════════════════════════════════

  /// مجموع معدّلات المنافذ عبر الزمن.
  ///
  /// يحتاج قراءتين قبل أن يظهر لأنّه فروق عدّادات لا قيمةً جاهزة —
  /// ولذلك يُخفى عند أوّل فتح بدل أن يُرسَم خطّاً مسطّحاً على الصفر
  /// يوهم بأنّ الوصلة خامدة.
  Widget _trafficGraph() {
    final rx = <FlSpot>[], tx = <FlSpot>[];
    for (var i = 0; i < _traffic.length; i++) {
      rx.add(FlSpot(i.toDouble(), _traffic[i].rx.toDouble()));
      tx.add(FlSpot(i.toDouble(), _traffic[i].tx.toDouble()));
    }
    var peak = 0;
    for (final t in _traffic) {
      peak = math.max(peak, math.max(t.rx, t.tx));
    }
    final last = _traffic.last;

    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.md, 8, Sp.md, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // العنوان في طرفٍ والرقاقتان في الطرف الآخر، وحين لا يسعهما سطرٌ (اسم منفذٍ طويل، أو شاشة 320 بخطٍّ مكبَّر)
        // تنزل الرقاقتان سطراً — كان Row بـSpacer يفيض هناك.
        SizedBox(
          width: double.infinity,
          child: Wrap(
            key: const ValueKey('ruijie-traffic-head'),
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            runSpacing: 4,
            children: [
              Text(
                _uplinkName == null
                    ? tl('حركة البيانات')
                    : (_uplinkIsWan
                        ? tl('حركة {0}', [_uplinkName!])
                        : tl('أنشط منفذ · {0}', [_uplinkName!])),
                style: AppType.microBold(),
              ),
              Row(mainAxisSize: MainAxisSize.min, children: [
                // على منفذ صعودٍ حقيقيّ: تحميلٌ ورفع. وعلى غيره — منفذ
                // سويتشٍ مثلاً — «وارد» و«صادر» لأنّ اتّجاه الإنترنت لا
                // معنى له هناك.
                _chip(_uplinkIsWan ? tl('▼ تحميل') : tl('▼ وارد'), _fmtBps(last.rx),
                    AppColors.success),
                const SizedBox(width: 6),
                _chip(_uplinkIsWan ? tl('▲ رفع') : tl('▲ صادر'), _fmtBps(last.tx),
                    AppColors.brand),
              ]),
            ],
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 64,
          child: LineChart(
            LineChartData(
              minY: 0,
              // سقفٌ أعلى بقليل من الذروة وإلّا لامس المنحنى الحافّة
              // فبدا مشبعاً دائماً.
              maxY: peak == 0 ? 1 : peak * 1.15,
              gridData: const FlGridData(show: false),
              titlesData: const FlTitlesData(show: false),
              borderData: FlBorderData(show: false),
              lineTouchData: const LineTouchData(enabled: false),
              lineBarsData: [
                _line(rx, AppColors.success),
                _line(tx, AppColors.brand),
              ],
            ),
          ),
        ),
      ]),
    );
  }

  LineChartBarData _line(List<FlSpot> spots, Color c) => LineChartBarData(
        spots: spots,
        isCurved: true,
        curveSmoothness: 0.28,
        color: c,
        barWidth: 2.5,
        isStrokeCapRound: true,
        dotData: const FlDotData(show: false),
        belowBarData: BarAreaData(
          show: true,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [c.withValues(alpha: 0.25), c.withValues(alpha: 0.02)],
          ),
        ),
      );

  Widget _chip(String arrow, String v, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: c.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(R.sm),
        ),
        child: Text('$arrow $v', style: AppType.microBold(color: c)),
      );

  static String _fmtBps(int bps) {
    if (bps <= 0) return '0';
    if (bps >= 1000000000) return '${(bps / 1e9).toStringAsFixed(1)}Gb';
    if (bps >= 1000000) return '${(bps / 1e6).toStringAsFixed(1)}Mb';
    if (bps >= 1000) return '${(bps / 1e3).toStringAsFixed(0)}Kb';
    return '$bps';
  }

  // ══════════════════════════════════════════════════════════
  // الوصلة اللاسلكيّة — جسور airMetro
  // ══════════════════════════════════════════════════════════

  Widget _bridgeContent(RuijieStats s) {
    final l = s.link!;
    final age = _measurementAge();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (age != null) _ageNotice(age),
      if (l.ssid != null) _ssidRow(l),
      const SizedBox(height: 8),
      IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
              child: _tile(tl('الإشارة'), l.signalDbm?.toString(), 'dBm',
                  _signalColor(l.signalDbm), LucideIcons.signal300)),
          const SizedBox(width: 8),
          Expanded(
              child: _tile(tl('الضجيج'), l.noiseDbm?.toString(), 'dBm',
                  AppColors.textMid, LucideIcons.activity300)),
          const SizedBox(width: 8),
          Expanded(
              child: _tile('SNR', l.snrDb?.toString(), 'dB',
                  _snrColor(l.snrDb), LucideIcons.chartNoAxesColumn300)),
        ]),
      ),
      const SizedBox(height: 8),
      IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // التردّد أوّلاً لا رقم القناة — بلاغ المستخدم ٢٠٢٦-٠٩-٢٨:
          // «٥٨٢٠ أوضح من ١٦٤». والمشغّل الميدانيّ يوائم الهوائيات
          // بالتردّد، ورقم القناة ترجمةٌ له تهمّ الإعداد لا التشخيص.
          Expanded(
              child: _tile(
                  l.channel == null ? tl('التردّد') : tl('التردّد (ق {0})', [l.channel]),
                  l.freqMhz?.toString(),
                  'MHz',
                  AppColors.brand,
                  LucideIcons.radio300)),
          const SizedBox(width: 8),
          Expanded(
              child: _tile(tl('المسافة'), l.distanceM?.toString(), tl('م'),
                  AppColors.brand, LucideIcons.ruler300)),
          const SizedBox(width: 8),
          Expanded(
              child: _tile(tl('الارتباط'), _linkAge(l.activeSeconds), '',
                  AppColors.textMid, LucideIcons.clock300,
                  arabicValue: true)),
        ]),
      ),
      if (s.peer != null && !s.peer!.isEmpty) ...[
        const SizedBox(height: 10),
        _peerRow(s.peer!),
      ],
    ]);
  }

  /// ختمٌ صريحٌ لعمر القياس.
  ///
  /// نعرضه **فقط** حين يتجاوز العمر نصف دقيقة، لأنّ الطبيعيّ ألّا
  /// يُذكَر. وحين يظهر فهو يقول للمشغّل: ما تراه ليس الآن.
  Widget _ageNotice(Duration age) {
    final bad = age.inMinutes >= 5;
    final c = bad ? AppColors.warning : AppColors.textMid;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: bad ? AppColors.warningSoftBg : AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.sm),
      ),
      child: Row(children: [
        Icon(LucideIcons.history300, size: 12, color: c),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            bad
                ? tl('الجهاز لم يُحدّث قياساته منذ {0} — الأرقام أدناه قديمة', [_fmtAge(age)])
                : tl('عمر القياس {0}', [_fmtAge(age)]),
            style: AppType.micro(color: c),
          ),
        ),
      ]),
    );
  }

  Duration? _measurementAge() {
    final at = _lastActiveSeenAt;
    if (at == null) return null;
    final d = DateTime.now().difference(at);
    return d.inSeconds < 30 ? null : d;
  }

  static String _fmtAge(Duration d) => d.inMinutes < 1
      ? tl('{0} ثانية', [d.inSeconds])
      : (d.inMinutes < 60 ? arMinutes(d.inMinutes) : arHours(d.inHours));

  static String? _linkAge(int? sec) {
    if (sec == null || sec <= 0) return null;
    final d = sec ~/ 86400, h = (sec % 86400) ~/ 3600;
    if (d > 0) return tl('{0}ي {1}س', [d, h]);
    final m = (sec % 3600) ~/ 60;
    return h > 0 ? tl('{0}س {1}د', [h, m]) : tl('{0}د', [m]);
  }

  Widget _ssidRow(RuijieWirelessLink l) => Row(children: [
        Icon(LucideIcons.wifi300, size: 13, color: AppColors.brand),
        const SizedBox(width: 6),
        Expanded(
          child: Text(l.ssid!,
              style: AppType.bodyBold(), overflow: TextOverflow.ellipsis),
        ),
        if (l.band != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: AppColors.brandSoftBg,
              borderRadius: BorderRadius.circular(R.sm),
            ),
            child:
                Text(l.band!, style: AppType.microBold(color: AppColors.brand)),
          ),
      ]);

  /// الطرف المقابل — صفٌّ لكلّ حقيقة.
  ///
  /// كان الثلاثة مكدّسين في سطرٍ واحدٍ فيُقصّ العنوان («10.162.167.»)
  /// ويلتصق الرقم التسلسليّ بالطراز. وهذه بياناتُ تشخيصٍ تُقرأ رقماً
  /// رقماً حين تتعطّل وصلة، لا عنواناً عابراً.
  Widget _peerRow(RuijiePeer p) {
    Widget line(IconData ic, String label, String? value) {
      if (value == null || value.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(ic, size: 11, color: AppColors.textLow),
          const SizedBox(width: 5),
          SizedBox(
            width: 62,
            child: Text(label, style: AppType.micro(color: AppColors.textMid)),
          ),
          Expanded(
            child: Copyable(
              label: label,
              value: value,
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  value,
                  textAlign: TextAlign.left,
                  style: AppType.rowLabelBold(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ]),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(LucideIcons.arrowLeftRight300, size: 13, color: AppColors.brand),
          const SizedBox(width: 6),
          Text(tl('الطرف المقابل'), style: AppType.bodyBold()),
          if (p.vendor != null) ...[
            const Spacer(),
            Text(p.vendor!, style: AppType.micro(color: AppColors.textLow)),
          ],
        ]),
        line(LucideIcons.cpu300, tl('الطراز'), p.model),
        line(LucideIcons.globe300, tl('العنوان'), p.ip),
        line(LucideIcons.hash300, tl('التسلسليّ'), p.serial),
      ]),
    );
  }

  /// بطاقةٌ لقيمةٍ مفردة — «—» حين تغيب، ولا صفرٌ يوهم بقياسٍ حقيقيّ.
  ///
  /// [arabicValue]: القيمة نصٌّ بحروفٍ عربيّة (مدّة الارتباط «45ي 12س») فتُرسم بترتيب العربيّة داخل الصفّ اللاتينيّ.
  Widget _tile(String label, String? value, String unit, Color color,
      IconData icon, {bool arabicValue = false}) {
    final has = value != null && value.isNotEmpty;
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
            Icon(icon, size: 12, color: has ? color : AppColors.textLow),
            const SizedBox(width: 4),
            // العنوان يصغر قليلاً حين تضيق البلاطة بدل «…»؛ وما بين قوسين («(ق 164)» بعد «التردّد») ينزل لسطرٍ تحته كاملاً
            // حين لا يتّسع — كان العنوان يُقصّ «التردّد (…» حتى على 430.
            Flexible(child: _tileTitle(label)),
          ]),
          const SizedBox(height: 6),
          // ⚠️ اتّجاهٌ لاتينيٌّ مفروض. الصفحة عربيّةٌ من اليمين، فكانت
          // «−43 dBm» تُرسَم «dBm43−»: الوحدة قبل الرقم والإشارة
          // السالبة في آخره. والقراءة الخاطئة لقيمةٍ سالبةٍ ليست
          // تجميلاً — المشغّل يقرأ الإشارة ليقرّر.
          // والرقم بوحدته يصغران معاً حين تضيق البلاطة ولا يُقصّ الرقم بـ«…»: «-102» كانت «-1…» و«12500» «125…» على 320.
          // بعرض البلاطة كلّه وبمحاذاة اليسار — مكانه كما كان حين يتّسع.
          Directionality(
            textDirection: TextDirection.ltr,
            child: SizedBox(
              width: double.infinity,
              child: FittedBox(
                key: ValueKey('ruijie-tile-value:$label'),
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart, // داخل الاتّجاه اللاتينيّ المفروض: البداية يسار
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(has ? value : '—',
                        maxLines: 1,
                        // ⚠️ المدّة «45ي 12س» في فقرةٍ لاتينيّة كانت تُرسم «45س12 ي»: الخوارزميّة تُبقي أوّل رقمٍ بمكانه
                        // وتقلب ما بعده، فيلتصق كلّ رقمٍ بوحدة غيره ويُقرأ «45 ساعة و12 يوماً». بفقرةٍ عربيّة يبقى كلّ
                        // رقمٍ مع وحدته وبترتيبهما: الأيّام ثمّ الساعات. مكان النصّ بالبلاطة لا يتغيّر (الصفّ ما زال لاتينيّاً).
                        textDirection: arabicValue ? TextDirection.rtl : null,
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            height: 1,
                            color: has ? color : AppColors.textLow)),
                    if (has && unit.isNotEmpty) ...[
                      const SizedBox(width: 2),
                      Text(unit, style: AppType.muted()),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// عنوان البلاطة كاملاً بلا «…»: يصغر قليلاً حين تضيق عنه البلاطة، وما بين قوسين بعده («(ق 164)») ينزل لسطرٍ تحته حين لا
  /// يتّسع بجانبه. حين يتّسع: سطرٌ واحد بحجمه كما كان.
  Widget _tileTitle(String label) {
    final style = AppType.microBold(color: AppColors.textMid);
    Widget fit(String s) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(s, maxLines: 1, style: style),
        );
    final cut = label.indexOf(' (');
    if (cut < 0) return fit(label);
    return Wrap(spacing: 3, children: [fit(label.substring(0, cut)), fit(label.substring(cut + 1))]);
  }

  /// عتبات الإشارة كما يقرؤها مشغّلٌ ميدانيّ لا كما يقرؤها جدول.
  static Color _signalColor(int? dbm) {
    if (dbm == null) return AppColors.textLow;
    if (dbm >= -55) return AppColors.success;
    if (dbm >= -70) return AppColors.warning;
    return AppColors.error;
  }

  /// SNR هو الحَكم الحقيقيّ: تحت ١٥ الوصلة تتهاوى مهما بدت الإشارة قويّة.
  static Color _snrColor(int? db) {
    if (db == null) return AppColors.textLow;
    if (db >= 25) return AppColors.success;
    if (db >= 15) return AppColors.warning;
    return AppColors.error;
  }

  Widget _interfaceRow(RuijieInterface iface) {
    final rate = _rates[iface.index];
    final rxBps = rate?.rxBps ?? 0;
    final txBps = rate?.txBps ?? 0;
    final speedText = iface.speedMbps > 0
        ? (iface.speedMbps >= 1000
            ? '${iface.speedMbps ~/ 1000}G'
            : '${iface.speedMbps}M')
        : '—';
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
            color: iface.operUp ? AppColors.success : AppColors.textLow,
            borderRadius: BorderRadius.circular(R.pill),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(iface.name,
                style: AppType.pillBold(color: AppColors.textHi),
                overflow: TextOverflow.ellipsis),
            Text(iface.operUp ? 'up' : 'down',
                style: TextStyle(
                    fontSize: 9.5, height: 1.2,
                    color:
                        iface.operUp ? AppColors.success : AppColors.textLow)),
          ]),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: Look.decor(BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(R.pill),
          )),
          child: Text(speedText,
              style: AppType.microBold(color: AppColors.textMid)),
        ),
        const SizedBox(width: 8),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('↓${_bpsShort(rxBps)}',
              textDirection: TextDirection.ltr,
              style: AppType.microBold(color: AppColors.success)),
          Text('↑${_bpsShort(txBps)}',
              textDirection: TextDirection.ltr,
              style: AppType.microBold(color: AppColors.brandAccent)),
        ]),
      ]),
    );
  }

  Widget _staleBanner() {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: AppColors.dangerSoftBg,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.dangerSoftBorder),
      ),
      child: Row(children: [
        Icon(LucideIcons.triangleAlert300, size: 14, color: AppColors.error),
        const SizedBox(width: 6),
        Expanded(
          child: Text(tl('آخر تحديث فشل — البيانات من آخر جولة ناجحة'),
              style: AppType.muted(color: AppColors.error)),
        ),
      ]),
    );
  }

  Widget _errorCard() {
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.dangerSoftBorder),
      )),
      child: Column(children: [
        Icon(LucideIcons.triangleAlert300, color: AppColors.error, size: 32),
        const SizedBox(height: 8),
        Text(tl('تعذّرت مراقبة الجهاز'),
            style: AppType.rowLabelBold()),
        const SizedBox(height: 4),
        Text(_error ?? '',
            textAlign: TextAlign.center,
            style: AppType.muted(color: AppColors.textMid)),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _fetch,
          icon: const Icon(LucideIcons.refreshCw300, size: 14),
          label: Text(tl('إعادة المحاولة')),
        ),
      ]),
    );
  }

  // ── Helpers ──
  /// حمل المعالج والذاكرة: الأعلى أسوأ — كان `percentHigherBetter` يلوّن معالجاً على ٩٠٪ بالأخضر.
  Color _percentColor(double? v) => Grade.percentLowerBetter(v).fill;

  String _bpsShort(int bps) {
    if (bps <= 0) return '0';
    if (bps >= 1e9) return '${(bps / 1e9).toStringAsFixed(1)}G';
    if (bps >= 1e6) return '${(bps / 1e6).toStringAsFixed(1)}M';
    if (bps >= 1e3) return '${(bps / 1e3).toStringAsFixed(1)}K';
    return '$bps';
  }

  String _formatUptime(Duration d) {
    final days = d.inDays;
    final hours = d.inHours % 24;
    final mins = d.inMinutes % 60;
    if (days > 0) return '${days}d ${hours}h';
    if (hours > 0) return '${hours}h ${mins}m';
    return '${mins}m';
  }
}

class _BytesPoint {
  final int rxBytes, txBytes;
  final DateTime at;
  _BytesPoint({required this.rxBytes, required this.txBytes, required this.at});
}

class _TrafficPoint {
  const _TrafficPoint({required this.rx, required this.tx});
  final int rx, tx;
}

class _IfaceRate {
  final int rxBps, txBps;
  _IfaceRate({required this.rxBps, required this.txBps});
}

// _math unused shim (keeps analyzer quiet if math ref is trimmed later)
// ignore: unused_element
void _keepMathImportAlive() {
  math.max(0, 0);
}
