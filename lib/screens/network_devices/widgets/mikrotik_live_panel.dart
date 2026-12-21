import 'dart:async';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/mikrotik_api.dart';
import '../../../api/network_devices_api.dart';
import '../../../models/network_device.dart';
import '../../../services/device_stats_cache.dart';
import '../../../services/device_read_health.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import 'desk_device_kit.dart';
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
import '../../../core/util/format.dart';
import '../../../core/widgets/fit_line.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Panel للمراقبة الحيّة لجهاز Mikrotik.
/// - Auto-start عند فتح الصفحة (لا يحتاج المستخدم يضغط "بدء")
/// - CPU / RAM / أعلى interface throughput
/// - رسم بياني للـtraffic الإجمالي (RX + TX) آخر ~15 دقيقة
/// - قسم البريدجات (إن وُجدت): ترافيك كلّ بريدج ومنافذه، الأعلى أوّلاً
/// - قائمة interfaces من نوع ether/sfp (بدون pppoe/vlan)، وكلّ منفذٍ عضوٍ يحمل اسم بريدجه
/// - كل ether يظهر مع سرعة RX/TX حاليّة
/// - «الأعلى» (البطاقتان والرسم) من البريدجات والإيثر معاً — البريدج يجمع منافذه فيتصدّر غالباً
class MikrotikLivePanel extends StatefulWidget {
  final NetworkDevice device;

  /// بعد كلّ قراءةٍ ناجحة: عدد المتّصلين اللاسلكيّين عليه — صفحة الجهاز تعرف به أنّه سكتر (ولو سُجِّل «راوتر») فتعرض «وضع
  /// التوزيع» (٢٩ نوفمبر).
  final ValueChanged<int>? onApClients;
  const MikrotikLivePanel({super.key, required this.device, this.onApClients});

  @override
  State<MikrotikLivePanel> createState() => _MikrotikLivePanelState();
}

class _MikrotikLivePanelState extends State<MikrotikLivePanel> {
  MikrotikStats? _stats;
  bool _loading = false;
  String? _error;
  Timer? _timer;
  Timer? _bootstrapT1, _bootstrapT2; // fast-bootstrap timers — لازم dispose
  bool _monitoring = false;
  DateTime? _lastFetch;

  /// آخر قيمة bytes لكل interface (لحساب rate من delta)
  final Map<String, _BytesPoint> _lastBytes = {};

  /// السرعات الحاليّة (bps) لكل interface — تُحسب بعد الـfetch الثاني
  final Map<String, _IfaceRate> _rates = {};

  /// history للـtraffic الإجمالي — للرسم البياني
  final List<_TrafficSample> _history = [];
  static const int _maxHistory = 30; // 30 × 8s ≈ 4 دقائق history

  /// 2026-08-20: sticky snapshot لآخر مجموعة عملاء غير فارغة. عند refresh
  /// إذا reg-table returned empty (glitch، permission، timeout عابر)،
  /// نعرض آخر لقطة معروفة بدل ما نُخفي القسم كلياً — يمنع "الوميض" الذي
  /// كان يجعل المستخدم يشوف الأجهزة تختفي وترجع كل refresh cycle.
  List<MikrotikWirelessClient> _stickyClients = const [];
  // 8s cadence (بدل 15s) — user requested أسرع تحديث. Progressive rendering
  // يعطي partial في 500ms، لكن refresh cycle نفسه صار أسرع.
  static const _refreshInterval = Duration(seconds: 8);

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
    _stats = DeviceStatsCache.instance.seedFor<MikrotikStats>(widget.device.id);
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
    _bootstrapT1?.cancel();
    _bootstrapT2?.cancel();
    super.dispose();
  }

  Future<void> _startMonitoring() async {
    setState(() => _monitoring = true);
    // fetch أوّل — baseline (bytes counters بلا rates)
    await _fetch();
    if (!mounted) return; // أُغلقت أثناء أوّل قراءة (بطيئةٌ عبر الـVPN): لا مؤقّت دوريّ يتيم بعدها — ٢١ ديسمبر
    // Fast bootstrap: fetch سريع بعد 2s ثمّ آخر بعد 5s — يعطي:
    //   t=0:  baseline
    //   t=2:  أوّل rate → history 1 sample
    //   t=5:  ثاني rate → history 2 samples → **الرسم البياني يظهر**
    //   t=15: عادي (تلقائياً من _timer)
    // بدون هذا: الرسم ينتظر 15s + 15s = 30s قبل ما يبان.
    _bootstrapT1?.cancel();
    _bootstrapT2?.cancel();
    _bootstrapT1 = Timer(const Duration(seconds: 2), () {
      if (mounted && _monitoring) _fetch();
    });
    _bootstrapT2 = Timer(const Duration(seconds: 5), () {
      if (mounted && _monitoring) _fetch();
    });
    _timer?.cancel();
    _timer = Timer.periodic(_refreshInterval, (_) => _fetch());
  }

  void _stopMonitoring() {
    _timer?.cancel();
    setState(() {
      _monitoring = false;
    });
  }

  Future<void> _fetch() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final creds = await NetworkDevicesApi.getCredentials(widget.device.id);
      // 2026-08-18: partial فقط لأوّل تحميل — refresh لا يستفيد منه
      // (partial بلا interfaces/wireless مؤقّتاً → ExpandableSections تختفي
      // → تفقد state (expanded/collapsed)). نفس bug UBNT + AF60 المُصلَح.
      final isFirstLoad = _stats == null;
      // الطريق بحسب بروتوكول الجهاز: API ثمّ الويب ثمّ SSH تلقائيّاً، أو SNMP (٢٧ أكتوبر — «اكو اجهزه هواي مقفول عليها»).
      final stats = await MikrotikApi.fetchStatsFor(
        ip: widget.device.ip,
        protocol: widget.device.protocol,
        apiPort: widget.device.apiPort,
        creds: creds,
        // ⚡ عرض جزئي فوري — CPU/RAM/interfaces تظهر بعد ~500ms
        // بدل انتظار كل شيء (~2-3s)
        //
        // ⚠️ مهم جداً: **لا** نلمس _lastFetch أو _lastBytes هنا!
        // (bug 2026-08-13: كنّا نضبط _lastFetch في callback → rate calc
        // للـfetch النهائي كان يستعمل elapsed = 500ms بدل 15s الحقيقيّة
        // → 30× overestimate → ether1 يظهر 4.10Gbps بدل 130Mbps!)
        //
        // Rate calculation يبقى فقط في المكان الي بعد الـawait (النهائي)
        // — يستعمل _lastFetch الصحيح من fetch السابق.
        onPartialReady: isFirstLoad
            ? (partial) {
                if (!mounted) return;
                setState(() {
                  _stats = partial;
                });
              }
            : null,
      );
      if (!mounted) return;

      final now = DateTime.now();
      // احسب السرعات من الفارق مع الـfetch السابق
      if (_lastFetch != null) {
        final elapsed = now.difference(_lastFetch!).inMilliseconds / 1000.0;
        if (elapsed > 0) {
          for (final iface in stats.interfaces) {
            final prev = _lastBytes[iface.name];
            if (prev != null &&
                iface.rxBytes != null &&
                iface.txBytes != null) {
              final dRx = iface.rxBytes! - prev.rxBytes;
              final dTx = iface.txBytes! - prev.txBytes;
              if (dRx >= 0 && dTx >= 0) {
                final rxBps = (dRx * 8 / elapsed).round();
                final txBps = (dTx * 8 / elapsed).round();
                // Safety cap: أي رقم > 10Gbps = خطأ (لا يوجد راوتر Mikrotik
                // يتجاوز 10G على واجهة واحدة). نتجاهله بدل عرض قراءة مضلّلة.
                const maxSaneBps = 10000000000; // 10 Gbps
                if (rxBps <= maxSaneBps && txBps <= maxSaneBps) {
                  _rates[iface.name] = _IfaceRate(rxBps: rxBps, txBps: txBps);
                }
              }
            }
            if (iface.rxBytes != null && iface.txBytes != null) {
              _lastBytes[iface.name] = _BytesPoint(
                rxBytes: iface.rxBytes!,
                txBytes: iface.txBytes!,
                at: now,
              );
            }
          }
        }
      } else {
        // أوّل fetch — نحفظ البيانات فقط للفارق التالي
        for (final iface in stats.interfaces) {
          if (iface.rxBytes != null && iface.txBytes != null) {
            _lastBytes[iface.name] = _BytesPoint(
              rxBytes: iface.rxBytes!,
              txBytes: iface.txBytes!,
              at: now,
            );
          }
        }
      }

      // نحسب **أعلى interface** بدل المجموع — عشان الكراف يُطابق كروت
      // "أعلى iface ↓" و "أعلى iface ↑" اللي فوق (طلب المستخدم 2026-08-14).
      // كل سامبل يحمل max rx + max tx عند تلك اللحظة (من أي ether/sfp أو بريدج).
      int maxRxSampleBps = 0, maxTxSampleBps = 0;
      var measured = false;
      for (final iface in stats.interfaces) {
        if (!_isHeadline(iface)) continue;
        final rate = _rates[iface.name];
        if (rate != null) {
          measured = true;
          if (rate.rxBps > maxRxSampleBps) maxRxSampleBps = rate.rxBps;
          if (rate.txBps > maxTxSampleBps) maxTxSampleBps = rate.txBps;
        }
      }
      // لا منفذ قِيس ⇒ لا نقطة: كان الرسم يخطّ «0 bps» لجهازٍ لم تصل عدّاداته (SwOS عبر SNMP قبل إصلاحه).
      if (_lastFetch != null && measured) {
        _history.add(_TrafficSample(
            at: now, rxBps: maxRxSampleBps, txBps: maxTxSampleBps));
        if (_history.length > _maxHistory) _history.removeAt(0);
      }

      // 2026-08-20: حدّث sticky snapshot فقط لو رجعت clients فعلاً. لو
      // reg-table فارغ (glitch عابر)، الـUI يبقى يعرض آخر لقطة معروفة
      // بدل ما القسم يختفي. الحالة الوحيدة الي نصفّر فيها: interfaces
      // نفسها اختفت (الجهاز ما عاد AP).
      final freshClients = stats.wirelessClients;
      final noWirelessIfaces = stats.wirelessInterfaces.isEmpty;
      final nextSticky = noWirelessIfaces
          ? const <MikrotikWirelessClient>[]
          : (freshClients.isNotEmpty ? freshClients : _stickyClients);

      widget.onApClients?.call(stats.wirelessClients.length);
      setState(() {
        _stats = stats;
        DeviceStatsCache.instance.putRaw(widget.device.id, stats);
        _stickyClients = nextSticky;
        _loading = false;
        _error = null;
        _lastFetch = now;
      });
      DeviceReadHealth.instance.ok(widget.device.id);
      // الموديل من الجهاز نفسه — `board-name` أدقّ ممّا يُكتب يدويّاً،
      // وعليه تُطابَق صورة الجهاز في القائمة.
      DetectedModel.save(widget.device, stats.boardName);
    } catch (e) {
      // قراءةٌ فاشلة تُسجَّل ولو غادر المستخدم — شاشة الجهاز تجمعها مع الفحص («يردّ — تأكّد من الإعدادات»).
      final msg = e is MikrotikException ? e.message : humanError(e);
      DeviceReadHealth.instance.failed(widget.device.id, msg);
      if (!mounted) return;
      setState(() {
        _error = msg;
        _loading = false;
      });
    }
  }

  bool _isEther(MikrotikInterface i) => i.type == 'ether' || i.type == 'sfp';

  bool _isBridge(MikrotikInterface i) => i.type == 'bridge' && !i.disabled;

  /// مصدر «الأعلى» (البطاقتان والرسم): البريدجات ثمّ الإيثر. البريدج مجموعة منافذ فترافيكه الأعلى
  /// غالباً — وعند التساوي يتقدّم (طلب المستخدم ١٨ أكتوبر: «الترافيك الأعلى أولويّة إن وُجد بريدج»).
  bool _isHeadline(MikrotikInterface i) => _isBridge(i) || _isEther(i);

  List<MikrotikInterface> _headlinePool() => [
        ...(_stats?.interfaces ?? []).where(_isBridge),
        ...(_stats?.interfaces ?? []).where(_isEther),
      ];

  int _trafficOf(MikrotikInterface i) {
    final r = _rates[i.name];
    return r == null ? 0 : r.rxBps + r.txBps;
  }

  /// أعلى interface بالـRX (download) — منفصل عن الـTX
  ({String name, int bps})? _maxRxIface() {
    ({String name, int bps})? best;
    for (final i in _headlinePool()) {
      final r = _rates[i.name];
      if (r == null) continue;
      if (best == null || r.rxBps > best.bps) {
        best = (name: i.name, bps: r.rxBps);
      }
    }
    return best;
  }

  /// أعلى interface بالـTX (upload) — منفصل عن الـRX
  ({String name, int bps})? _maxTxIface() {
    ({String name, int bps})? best;
    for (final i in _headlinePool()) {
      final r = _rates[i.name];
      if (r == null) continue;
      if (best == null || r.txBps > best.bps) {
        best = (name: i.name, bps: r.txBps);
      }
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    if (_stats == null && _error == null) {
      return Container(
        padding: const EdgeInsets.all(Sp.xl),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.border),
        )),
        child: Column(children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: AppColors.brand)),
            const SizedBox(width: 10),
            Text(tl('جارٍ الاتصال بـMikrotik…'),
                style: AppType.body(color: AppColors.textMid)),
          ]),
        ]),
      );
    }

    return Column(children: [
      // Main card: header + metrics + graph (دائماً ظاهر)
      Container(
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.border),
        )),
        child: Column(children: [
          _header(),
          if (_error != null) _errorBox(),
          if (_stats != null) ...[
            // RepaintBoundary لكل section — كل قسم يُرسم مستقلاً بلا rebuild
            // للـchart (الأثقل بصرياً) عند تحديث القيم فقط
            RepaintBoundary(child: _desk ? _deskBoardBanner() : _boardBanner()),
            RepaintBoundary(child: _metricsRow()),
            // الحاسبة: مكان الرسم محجوزٌ من البداية (رسالة «تُجمع القراءات») فلا تقفز الصفحة حين يظهر.
            if (_desk || _history.length >= 2) ...[
              const SizedBox(height: 4),
              _trafficGraph(), // فيه RepaintBoundary داخلياً
            ],
            const SizedBox(height: Sp.md),
          ],
        ]),
      ),
      // Expandable sections (تُطوى/تُفتح)
      if (_stats != null) ..._buildExpandables(),
    ]);
  }

  List<Widget> _buildExpandables() {
    if (_desk) return _deskExpandables();
    final s = _stats!;
    final ethers = s.interfaces.where(_isEther).toList();
    // البريدجات: الأعلى ترافيكاً أوّلاً (طلب المستخدم ١٨ أكتوبر).
    final bridges = s.interfaces.where(_isBridge).toList()
      ..sort((a, b) => _trafficOf(b).compareTo(_trafficOf(a)));
    return [
      if (bridges.isNotEmpty) ...[
        const SizedBox(height: Sp.md),
        ExpandableSection(
          key: PageStorageKey('mikrotik-${widget.device.id}-bridge'),
          initiallyExpanded: true,
          header: Row(children: [
            Icon(LucideIcons.layers300, size: 14, color: AppColors.brand),
            const SizedBox(width: 6),
            Text('Bridges (${bridges.length})', style: AppType.bodyBold()),
          ]),
          content: RepaintBoundary(child: _bridgesContent(bridges, s)),
        ),
      ],
      // 2026-08-18: PageStorageKey يحفظ expanded عبر rebuilds
      if (ethers.isNotEmpty) ...[
        const SizedBox(height: Sp.md),
        ExpandableSection(
          key: PageStorageKey('mikrotik-${widget.device.id}-eth'),
          initiallyExpanded: true,
          header: Row(children: [
            Icon(LucideIcons.network300, size: 14, color: AppColors.brand),
            const SizedBox(width: 6),
            Text('Ethernet Interfaces (${ethers.length})',
                style: AppType.bodyBold()),
          ]),
          // RepaintBoundary → عزل الـinterface list عن باقي rebuilds
          content: RepaintBoundary(child: _interfacesContent(ethers)),
        ),
      ],
      if (s.hasWireless) ...[
        const SizedBox(height: Sp.md),
        ExpandableSection(
          key: PageStorageKey('mikrotik-${widget.device.id}-wifi'),
          initiallyExpanded: true,
          header: Row(children: [
            Icon(LucideIcons.wifi300, size: 14, color: AppColors.brand),
            const SizedBox(width: 6),
            Text('Wireless (${s.wirelessInterfaces.length})',
                style: AppType.bodyBold()),
          ]),
          content: DeskRows(children: [
            for (final w in s.wirelessInterfaces)
              _wirelessCard(w, s.w60gLinkOf(w.name), avgCcq: MikrotikStats.sectorCcq(w, _stickyClients)),
          ]),
        ),
      ],
      // 2026-08-20: القسم يظهر دائماً لأي جهاز AP (حتى لو صفر عملاء).
      // كان يختفي كلياً عند empty → المستخدم يظنّ "الاستعلام مكسور" —
      // بينما الحقيقة قد تكون AP بدون عملاء أو الاستعلام رجع فارغ.
      // نُميّز بينهما بنص واضح داخل القسم.
      if (s.isAccessPoint) ...[
        const SizedBox(height: Sp.md),
        ExpandableSection(
          key: PageStorageKey('mikrotik-${widget.device.id}-clients'),
          initiallyExpanded: true,
          header: Row(children: [
            Icon(LucideIcons.users300, size: 14, color: AppColors.brand),
            const SizedBox(width: 6),
            Text(tl('العملاء المتّصلون ({0})', [_stickyClients.length]),
                style: AppType.bodyBold()),
          ]),
          content: RepaintBoundary(
            child: _stickyClients.isEmpty
                ? _emptyClientsHint()
                : _clientsContent(_stickyClients),
          ),
        ),
      ],
    ];
  }

  Widget _interfacesContent(List<MikrotikInterface> ethers) {
    int maxRate = 0;
    for (final iface in ethers) {
      final r = _rates[iface.name];
      if (r != null) maxRate = math.max(maxRate, math.max(r.rxBps, r.txBps));
    }
    final s = _stats;
    return DeskRows(children: [
      for (final iface in ethers)
        _interfaceRow(iface, maxRate, bridgeTag: s?.bridgeOf(iface.name)),
    ]);
  }

  /// كلّ بريدج: ترافيكه + منافذه (ملوّنةً بحالتها). الشريط نسبيّ لأعلى بريدج.
  Widget _bridgesContent(List<MikrotikInterface> bridges, MikrotikStats s) {
    int maxRate = 0;
    for (final b in bridges) {
      final r = _rates[b.name];
      if (r != null) maxRate = math.max(maxRate, math.max(r.rxBps, r.txBps));
    }
    final byName = {for (final i in s.interfaces) i.name: i};
    return DeskRows(children: [
      for (final b in bridges)
        _interfaceRow(b, maxRate,
            members: [
              for (final p in s.bridgePorts[b.name] ?? const <String>[])
                (name: p, iface: byName[p]),
            ]),
    ]);
  }

  Widget _memberChips(List<({String name, MikrotikInterface? iface})> members) {
    return Wrap(spacing: 4, runSpacing: 4, children: [
      for (final m in members)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: Look.decor(BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(R.pill),
            border: Border.all(color: AppColors.borderSoft),
          )),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: m.iface == null || m.iface!.disabled
                    ? AppColors.textLow
                    : (m.iface!.running ? AppColors.success : AppColors.error),
              ),
            ),
            const SizedBox(width: 4),
            Text(m.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.micro(color: AppColors.textMid)),
          ]),
        ),
    ]);
  }

  /// 2026-08-20: state فارغ للـclients section — يميّز بين "AP بلا عملاء"
  /// و"استعلام فشل". الأخير سيظهر أيضاً في banner الأحمر بأعلى الصفحة.
  Widget _emptyClientsHint() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
      child: Column(
        children: [
          Icon(LucideIcons.userX300,
              size: 22, color: AppColors.textLow.withValues(alpha: 0.6)),
          const SizedBox(height: 6),
          Text(tl('لا يوجد عملاء متصلون حالياً'),
              style: AppType.bodyStrong(color: AppColors.textMid)),
          const SizedBox(height: 2),
          Text(tl('registration-table فارغ — قد يكون الـSSID بلا عملاء الآن'),
              style: TextStyle(fontSize: 10.5, height: 1.3, color: AppColors.textLow),
              textAlign: TextAlign.center),
        ],
      ),
    );
  }

  Widget _clientsContent(List<MikrotikWirelessClient> cs) {
    return Column(children: [
      DeskRows(children: [for (final c in cs.take(30)) _clientRow(c)]),
      if (cs.length > 30)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(tl('+ {0} عميل آخر', [cs.length - 30]),
              style: TextStyle(fontSize: 10.5, height: 1.3, color: AppColors.textLow)),
        ),
    ]);
  }

  // ══════════════════════════════════════════════════════════════
  // Header
  // ══════════════════════════════════════════════════════════════
  Widget _header() {
    final desk = _desk;
    final meta = desk
        ? TextStyle(fontSize: 11.5, height: 1.3, color: AppColors.textMid)
        : TextStyle(fontSize: 10.5, height: 1.3, color: AppColors.textMid);
    final metaLow = meta.copyWith(color: AppColors.textLow);
    return Padding(
      padding: const EdgeInsets.all(Sp.md),
      child: Row(children: [
        Container(
          width: desk ? 40 : 32,
          height: desk ? 40 : 32,
          decoration: BoxDecoration(
            color: AppColors.brandSoftBg,
            borderRadius: BorderRadius.circular(R.sm),
          ),
          child: Icon(LucideIcons.activity300, size: desk ? 20 : 16, color: AppColors.brand),
        ),
        const SizedBox(width: 10),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // «(Mikrotik API)» وحدةٌ واحدة معزولة لا تنكسر بين سطرين (V4 — أضيق شاشة: كانت «Mikrotik) مراقبة حيّة» ثمّ «(API»)
            Text(desk ? tl('مراقبة حيّة · MikroTik {0}', [_viaLabel()]) : tl('مراقبة حيّة {0}', [iso('(Mikrotik ${_viaLabel()})'.replaceAll(' ', '\u00A0'))]),
                style: desk ? AppType.cardTitleBold() : AppType.bodyBold()),
            const SizedBox(height: 2),
            // سطر الحال يصغر قليلاً حين يضيق عنه الرأس (هاتف 320 بخطٍّ مكبَّر — يتقاسم العرض مع زرَّي التحديث والإيقاف) بدل أن يفيض.
            FittedBox(
              key: const ValueKey('live-status-line'),
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (_monitoring) ...[
                _pulseDot(),
                const SizedBox(width: 4),
              ],
              Text(
                // 2026-08-18: النصّ ثابت — التغيّر السابق كان يُوحي "فُصل ورجع".
                // الـ_pulseDot يعطي المؤشّر البصري كافياً.
                _monitoring
                    ? (desk
                        ? tl('مباشر · يتحدّث كلّ {0}', [arCount(_refreshInterval.inSeconds, one: tl('ثانية'), two: tl('ثانيتين'), few: tl('ثوانٍ'), many: tl('ثانية'))])
                        : tl('مباشر · كل {0}s', [_refreshInterval.inSeconds]))
                    : tl('متوقّف'),
                style: meta,
              ),
              if (_lastFetch != null) ...[
                Text(' • ', style: metaLow),
                Text(
                  '${desk ? 'آخر تحديث' : 'آخر:'} ${_lastFetch!.hour.toString().padLeft(2, '0')}:${_lastFetch!.minute.toString().padLeft(2, '0')}:${_lastFetch!.second.toString().padLeft(2, '0')}',
                  style: metaLow,
                ),
              ],
            ]),
            ),
          ]),
        ),
        IconButton(
          icon: const Icon(LucideIcons.refreshCw300, size: 16),
          onPressed: _loading ? null : _fetch,
          tooltip: tl('تحديث الآن'),
          color: AppColors.brand,
          visualDensity: VisualDensity.compact,
        ),
        IconButton(
          icon: Icon(
            _monitoring ? LucideIcons.pause300 : LucideIcons.play300,
            size: 16,
            color: _monitoring ? AppColors.error : AppColors.success,
          ),
          onPressed: _monitoring ? _stopMonitoring : _startMonitoring,
          tooltip: _monitoring ? tl('إيقاف') : tl('استئناف'),
          visualDensity: VisualDensity.compact,
        ),
      ]),
    );
  }

  /// «API» أو «عبر الويب/SSH/SNMP» — الطريق الذي قُرئ منه الجهاز فعلاً (يتّضح بعد أوّل قراءة).
  String _viaLabel() {
    final via = _stats?.via ?? (widget.device.protocol == 'snmp' ? 'SNMP' : 'API');
    return via == 'API' ? 'API' : tl('عبر {0}', [via]);
  }

  Widget _pulseDot() => Container(
        width: 6,
        height: 6,
        decoration:
            BoxDecoration(color: AppColors.success, shape: BoxShape.circle),
      );

  Widget _errorBox() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: Sp.md),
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

  // ══════════════════════════════════════════════════════════════
  // Board banner (moved from stats — since uptime moved to metric card)
  // ══════════════════════════════════════════════════════════════
  Widget _boardBanner() {
    final s = _stats!;
    return Container(
      margin: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.brandSoftBg,
        borderRadius: BorderRadius.circular(R.sm),
      ),
      child: Row(children: [
        Icon(LucideIcons.router300, size: 14, color: AppColors.brand),
        const SizedBox(width: 6),
        // الطراز والنسخة كاملين — يصغران ليتّسعا بأضيق شاشة («RB921GS-5HPacD • 6.4…») بدل البتر
        Expanded(
          child: FitLine(
            child: Text(
              '${s.boardName} • ${s.version.split(' ').first}',
              style: TextStyle(
                  fontSize: 11, height: 1.25,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textHi),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        // Uptime badge
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: AppColors.brandSoftBg,
            borderRadius: BorderRadius.circular(R.sm),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(LucideIcons.clock300, size: 9, color: AppColors.brand),
            const SizedBox(width: 3),
            Text(_formatUptime(s.uptime),
                style: AppType.microBold(color: AppColors.brand)),
          ]),
        ),
        if (s.pppActiveCount > 0) ...[
          const SizedBox(width: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: AppColors.successSoftBg,
              borderRadius: BorderRadius.circular(R.sm),
            ),
            child: Text('PPP: ${s.pppActiveCount}',
                style: AppType.microBold(color: AppColors.success)),
          ),
        ],
      ]),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // 3 metric cards: CPU / RAM / أعلى interface
  // ══════════════════════════════════════════════════════════════
  Widget _metricsRow() {
    if (_desk) return _deskMetricsRow();
    final s = _stats!;
    final maxRx = _maxRxIface();
    final maxTx = _maxTxIface();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Sp.md),
      child: Column(children: [
        // Row 1: CPU | RAM | Temperature — كل الكارتات بنفس الارتفاع
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // SNMP على SwOS لا يحمل المعالج والذاكرة ⇒ «—» لا «0٪».
              Expanded(
                  child: s.cpuKnown
                      ? _percentCard(icon: LucideIcons.cpu300, label: 'CPU', percent: s.cpuLoad.toDouble())
                      : _valueCard(icon: LucideIcons.cpu300, label: 'CPU', value: '—', unit: '', color: AppColors.textLow)),
              const SizedBox(width: 8),
              Expanded(
                  child: s.memKnown
                      ? _percentCard(icon: LucideIcons.memoryStick300, label: 'RAM', percent: s.memUsedPercent.toDouble())
                      : _valueCard(icon: LucideIcons.memoryStick300, label: 'RAM', value: '—', unit: '', color: AppColors.textLow)),
              const SizedBox(width: 8),
              Expanded(
                  child: _valueCard(
                icon: LucideIcons.thermometer300,
                label: tl('حرارة'),
                value: s.temperature != null ? '${s.temperature}' : '—',
                unit: s.temperature != null ? '°C' : '',
                color: _tempColor(s.temperature),
              )),
            ],
          ),
        ),
        const SizedBox(height: 8),
        // Row 2: Voltage | أعلى تحميل ↓ | أعلى رفع ↑
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Polymorphic status card:
              //   priority: voltage → PSU → fans → dash
              //   CCR1009 يعطي voltage. CCR2116 يعطي PSU + fans (بلا voltage).
              //   جهاز صغير قد لا يعطي أي شيء (—).
              Expanded(child: _powerStatusCard(s)),
              const SizedBox(width: 8),
              Expanded(
                  child: _topRateCard(
                down: true, // أعلى واجهةٍ بالاستقبال
                iface: maxRx,
                color: AppColors.success,
              )),
              const SizedBox(width: 8),
              Expanded(
                  child: _topRateCard(
                down: false,
                iface: maxTx,
                color: AppColors.info,
              )),
            ],
          ),
        ),
      ]),
    );
  }

  /// Power status card — يعرض أفضل مؤشّر متوفّر:
  ///   1. Voltage (لو الجهاز يعطيه — CCR1009 مثلاً)
  ///   2. PSU status (dual PSU — CCR2116)
  ///   3. Fan status (لو الجهاز به مراوح — enterprise routers)
  ///   4. "—" لو لا شيء متوفّر (RB بسيط)
  Widget _powerStatusCard(MikrotikStats s) {
    // #1 Voltage
    if (s.voltage != null) {
      return _valueCard(
        icon: LucideIcons.plug300,
        label: tl('فولتيّة'),
        value: s.voltage!.toStringAsFixed(1),
        unit: 'V',
        color: _voltageColor(s.voltage),
      );
    }
    // #2 PSU status
    if (s.psus.isNotEmpty) {
      final okCount = s.psus.where((p) => p.isOk == true).length;
      final total = s.psus.length;
      final allOk = okCount == total;
      final anyOk = okCount > 0;
      final color = allOk
          ? AppColors.success
          : anyOk
              ? AppColors.warning
              : AppColors.error;
      return _valueCard(
        icon: LucideIcons.batteryCharging300,
        label: 'PSU',
        value: '$okCount/$total',
        unit: allOk ? 'OK' : 'FAIL',
        color: color,
      );
    }
    // #3 Fans
    if (s.fans.isNotEmpty) {
      final avgRpm =
          s.fans.map((f) => f.intValue ?? 0).fold<int>(0, (a, b) => a + b) ~/
              s.fans.length;
      return _valueCard(
        icon: LucideIcons.fan300,
        label: tl('{0} مروحة', [s.fans.length]),
        value: '${(avgRpm / 100).round() / 10}K', // 4185 → 4.2K
        unit: 'RPM',
        color: AppColors.info,
      );
    }
    // #4 غير متوفّر
    return _valueCard(
      icon: LucideIcons.plug300,
      label: tl('فولتيّة'),
      value: '—',
      unit: '',
      color: AppColors.textLow,
    );
  }

  /// كارت قيمة عامّة (بدون progress bar) — للحرارة والفولتيّة.
  /// mainAxisAlignment: spaceBetween يوزّع العناصر عند stretch (نفس ارتفاع _percentCard).
  Widget _valueCard({
    required IconData icon,
    required String label,
    required String value,
    required String unit,
    required Color color,
  }) {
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
            Text(label,
                style: AppType.microBold(color: AppColors.textMid)),
          ]),
          // الرقم بوحدته يصغران معاً حين تضيق البلاطة ولا يخرجان منها: «4.2K RPM» و«1/2 FAIL» كانتا تفيضان عن ثلث 320.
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
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: value == '—' ? AppColors.textLow : color,
                        height: 1)),
                if (unit.isNotEmpty) ...[
                  const SizedBox(width: 2),
                  // يساراً إلى يمين: «°C» كانت تظهر «C°» (صورة المالك ٢٥ أكتوبر)
                  Text(unit,
                      textDirection: TextDirection.ltr,
                      style: AppType.muted()),
                ],
              ],
            ),
          ),
          // مُسافة صغيرة أسفل لمحاذاة تقريبيّة مع progress bar في _percentCard
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  Color _tempColor(int? t) => Grade.temperature(t).fill;

  Color _voltageColor(double? v) => Grade.voltage(v).fill;

  Widget _percentCard({
    required IconData icon,
    required String label,
    required double percent,
  }) {
    final color = _colorForPercent(percent);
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
            Text('${percent.round()}',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textHi,
                    height: 1)),
            const SizedBox(width: 2),
            Text('%',
                style: TextStyle(fontSize: 10.5, height: 1.3, color: AppColors.textLow)),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(R.pill),
          child: LinearProgressIndicator(
            value: (percent / 100).clamp(0.0, 1.0),
            minHeight: 4,
            backgroundColor: AppColors.border,
            valueColor: AlwaysStoppedAnimation(color),
          ),
        ),
      ]),
    );
  }

  Widget _topRateCard({
    required bool down,
    required ({String name, int bps})? iface,
    required Color color,
  }) {
    final hasData = iface != null && iface.bps > 0;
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
          // Header row 1: icon + "أعلى" فقط (بدون اسم — يأخذ سطره الخاصّ)
          // العنوان يصغر قليلاً حين تضيق البلاطة (ثلث 320، أو خطٌّ مكبَّر) بدل أن يفيض عنها.
          Row(children: [
            Icon(down ? LucideIcons.arrowDown300 : LucideIcons.arrowUp300, size: 12, color: color),
            const SizedBox(width: 4),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(down ? tl('أعلى تحميل') : tl('أعلى رفع'),
                    maxLines: 1, style: AppType.microBold(color: AppColors.textMid)),
              ),
            ),
          ]),
          // Row 2: اسم الـiface بحجم مقروء بلا تقطيع (لأنّه في سطره الخاصّ)
          if (hasData)
            Text(iface.name,
                style: AppType.bodyBold()),
          // Row 3: value (big number) — «يُحسب…» حتى القراءة الثانية (السرعة فرقُ قراءتين)، لا «—» كأنّه معطّل
          // الرقم يصغر قليلاً حين تضيق البلاطة ولا ينكسر على سطرين («916.0» ثمّ «M» على 320 بخطٍّ مكبَّر).
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(hasData ? _formatBps(iface.bps) : (_rates.isEmpty ? tl('يُحسب…') : '—'),
                maxLines: 1,
                style: TextStyle(
                    fontSize: hasData ? 17 : 12.5,
                    fontWeight: FontWeight.w700,
                    color: hasData ? color : AppColors.textLow,
                    height: 1)),
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // Traffic graph — RX + TX gradient area chart
  // ══════════════════════════════════════════════════════════════
  Widget _trafficGraph() {
    final desk = _desk;
    // نافذةٌ ثابتة بآخر [_maxHistory] قراءة (~٤ دقائق) تمتلئ من طرف «الآن»: القراءتان الأوليان قطعةٌ قصيرة
    // عنده لا خطٌّ ممدودٌ بعرض الرسم كأنّه اتّجاه أربع دقائق (صورة المالك ٢٥ أكتوبر: خطٌّ مستقيم من نقطتين).
    final n = _history.length;
    final first = _maxHistory - n;
    final lastX = (_maxHistory - 1).toDouble();
    // كلا الخطّين من الأسفل (baseline=0)، بألوان مختلفة وتعبئة شفّافة
    // → التداخل يظهر بلون مختلط، الاختلاف واضح بصرياً.
    final rxSpots = <FlSpot>[];
    final txSpots = <FlSpot>[];
    for (int i = 0; i < n; i++) {
      final x = (first + i).toDouble();
      rxSpots.add(FlSpot(x, _history[i].rxBps.toDouble()));
      txSpots.add(FlSpot(x, _history[i].txBps.toDouble()));
    }
    final peak = _history.fold<int>(0, (m, s) => math.max(m, math.max(s.rxBps, s.txBps)));
    final maxY = _niceCeil(peak * 1.15);

    final lastRx = _history.isNotEmpty ? _history.last.rxBps : 0;
    final lastTx = _history.isNotEmpty ? _history.last.txBps : 0;

    // التنزيل أخضر الرسوم والرفع أزرق اللوحة الوحيد — كانا أخضرين متقاربين لا يُفرَّقان.
    final rxColor = AppColors.chartLine;
    final txColor = AppColors.info;
    final windowMin = (_maxHistory * _refreshInterval.inSeconds / 60).round();

    final Widget chart = n < 2
        ? Center(
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.brand)),
              const SizedBox(width: 8),
              Text(tl('تُجمع القراءات — يظهر الرسم بعد ثوانٍ'),
                  style: AppType.body(color: AppColors.textMid)),
            ]),
          )
        // RepaintBoundary + duration:0 → يمنع rebuild الكامل عند كل setState
        // الـchart كان أكبر مصدر للـjank (animation 150ms افتراضي × كل fetch)
        : RepaintBoundary(
            child: LineChart(
            duration: Duration.zero, // ألغي الـanimation بين updates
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
                // الحاسبة: محور الوقت (قبل ٤ دقائق … الآن) — النافذة ثابتة فالتسميات صادقة.
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: desk,
                    reservedSize: 24,
                    interval: lastX / 2,
                    getTitlesWidget: (value, meta) => SideTitleWidget(
                      meta: meta,
                      fitInside: SideTitleFitInsideData.fromTitleMeta(meta),
                      child: Text(
                        value >= lastX
                            ? tl('الآن')
                            : tl('قبل {0}', [arMinutes(value <= 0 ? windowMin : (windowMin / 2).round())]),
                        style: AppType.micro(color: AppColors.textLow),
                      ),
                    ),
                  ),
                ),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: desk ? 52 : 44,
                    interval: maxY / 4,
                    getTitlesWidget: (value, _) => Text(
                      _formatBpsShort(value.toInt()),
                      style: desk
                          ? AppType.micro(color: AppColors.textLow)
                          : TextStyle(fontSize: 9.5, height: 1.2, color: AppColors.textLow),
                    ),
                  ),
                ),
              ),
              borderData: FlBorderData(show: false),
              minY: 0,
              maxY: maxY,
              minX: 0,
              maxX: lastX,
              // الأزرق (TX) أوّلاً — يُرسم تحت (bottom layer)
              // الأخضر (RX) ثاني — فوق (top layer) لكن بتعبئة شفّافة
              // → مناطق التداخل تظهر بلون مختلط
              lineBarsData: [
                _lineBarData(txSpots, txColor, lastX), // أزرق تحت
                _lineBarData(rxSpots, rxColor, lastX), // أخضر فوق
              ],
              lineTouchData: LineTouchData(
                enabled: true,
                touchTooltipData: LineTouchTooltipData(
                  getTooltipColor: (_) =>
                      AppColors.textHi.withValues(alpha: 0.9),
                  getTooltipItems: (spots) => spots.map((s) {
                    final isTx = s.barIndex == 0; // الأوّل في lineBarsData
                    return LineTooltipItem(
                      '${isTx ? "↑" : "↓"} ${deskBpsFull(s.y.toInt())}',
                      AppType.microBold(color: isTx ? txColor : rxColor),
                    );
                  }).toList(),
                ),
              ),
            ),
          ));

    return Container(
      margin: const EdgeInsets.all(Sp.md),
      padding: EdgeInsets.all(desk ? Sp.lg : Sp.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(LucideIcons.chartLine300, size: desk ? 16 : 14, color: AppColors.brand),
          const SizedBox(width: 6),
          // الكراف يعرض trajectory أعلى interface (يتطابق مع كروت «أعلى تحميل / رفع» اللي فوق)
          // ⚠️ مرنٌ لأنّ الصفّ بلا مرنٍ يفيض ولا يُقصّ: النصّ غير المرن
          // يُقاس بلا حدٍّ أعلى، فـ`maxLines` و`ellipsis` عليه لا تعملان
          // أبداً — يأخذ مقاسه كاملاً ويدفع الصفّ إلى الخطوط الصفراء.
          // وله ما بقي من الصفّ **كلّه** (Expanded): كان Flexible مع Spacer يتقاسمان الباقي نصفين، فيُقصّ العنوان
          // «حركة البيا…» على 320 وله نصفٌ فارغ بجنبه. الرقاقتان بطرف الصفّ كما كانتا.
          Expanded(
            child: desk
                ? Text.rich(
                    TextSpan(children: [
                      TextSpan(text: tl('حركة البيانات'), style: AppType.cardTitleBold(color: AppColors.textHi)),
                      TextSpan(
                          text: tl('   أعلى واجهةٍ في كلّ لحظة · آخر {0}', [arMinutes(windowMin)]),
                          style: AppType.muted(color: AppColors.textLow)),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  )
                // الهاتف: العنوان كاملٌ دائماً — وحين يضيق عنه حتى الباقي كلّه (سرعتان بمئات الميغا على 320 بخطٍّ مكبَّر:
                // ينقصه أقلّ من بكسل) يصغر بقدره ولا يُقصّ بـ«…».
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(tl('حركة البيانات'),
                        maxLines: 1,
                        style: AppType.pillBold(color: AppColors.textHi)),
                  ),
          ),
          if (n >= 2) ...[
            const SizedBox(width: 6), // العنوان حين يملأ مكانه لا يلاصق الرقاقة
            _legendChip(down: true, value: lastRx, color: rxColor),
            const SizedBox(width: 6),
            _legendChip(down: false, value: lastTx, color: txColor),
          ],
        ]),
        SizedBox(height: desk ? Sp.lg : 12),
        SizedBox(height: desk ? 210 : 120, child: chart),
      ]),
    );
  }

  /// خطّ + تعبئة شفّافة من الأسفل (كل خطّ من baseline=0).
  /// التعبئة شفّافة عشان لمّا الاثنين يتداخلون، اللون المخلوط يبيّن التداخل.
  /// ونقطةٌ عند آخر قراءة وحدها — «الآن» ظاهرةٌ ولو كانت القراءات قليلة.
  LineChartBarData _lineBarData(List<FlSpot> spots, Color color, double lastX) {
    return LineChartBarData(
      spots: spots,
      isCurved: true,
      curveSmoothness: 0.28,
      preventCurveOverShooting: true,
      color: color,
      barWidth: 2.5,
      isStrokeCapRound: true,
      dotData: FlDotData(
        show: true,
        checkToShowDot: (spot, _) => spot.x == lastX,
        getDotPainter: (_, __, ___, ____) => FlDotCirclePainter(
          radius: 3.5,
          color: color,
          strokeWidth: 2,
          strokeColor: AppColors.surfaceSunken,
        ),
      ),
      belowBarData: BarAreaData(
        show: true,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: 0.25), // شفّاف عشان التداخل يبان
            color.withValues(alpha: 0.02),
          ],
        ),
      ),
    );
  }

  /// مفتاح الخطّ بقيمته الآن. الحاسبة: نقطةٌ بلون الخطّ + «التحميل/الرفع» + القيمة بوحدتها.
  Widget _legendChip({required bool down, required int value, required Color color}) {
    if (!_desk) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(R.sm),
        ),
        child: Text('${down ? '↓' : '↑'} ${_formatBps(value)}',
            style: AppType.microBold(color: color)),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.pill),
        border: Border.all(color: AppColors.border),
      )),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(down ? tl('التحميل') : tl('الرفع'), style: AppType.label(color: AppColors.textMid)),
        const SizedBox(width: 6),
        Text(deskBpsFull(value),
            textDirection: TextDirection.ltr,
            style: AppType.rowValue(color: AppColors.textHi)),
      ]),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // الحاسبة — صفّ أرقامٍ واحد، وجدول الواجهات وبطاقة الوايرلس جنباً إلى جنب، وجدول العملاء.
  // المالك ٢٥ أكتوبر بصور «سكتر 1»: صفوفٌ بعرض الشاشة أرقامها بطرفها أو وسطها، ونصٌّ صغير،
  // و«أعلى iface» بـ«—». الهاتف كما هو.
  // ══════════════════════════════════════════════════════════════
  bool get _desk => DesktopScope.of(context);

  Widget _deskBoardBanner() {
    final s = _stats!;
    return DeskFactsBanner(
      margin: const EdgeInsets.fromLTRB(Sp.md, 0, Sp.md, Sp.md),
      facts: [
        (icon: LucideIcons.router300, label: tl('الطراز'), value: s.boardName),
        (icon: LucideIcons.package300, label: 'RouterOS', value: s.version.split(' ').first),
        (icon: LucideIcons.clock300, label: tl('يعمل منذ'), value: _uptimeAr(s.uptime)),
        if (s.pppActiveCount > 0) (icon: LucideIcons.users300, label: tl('جلسات PPP'), value: '${s.pppActiveCount}'),
      ],
    );
  }

  /// ستّ بطاقاتٍ في صفٍّ واحد (ثلاثٌ في صفّين إن ضاق): المعالج، الذاكرة، الحرارة، الطاقة، أعلى تحميل، أعلى رفع.
  Widget _deskMetricsRow() {
    final s = _stats!;
    final down = _maxRxIface(), up = _maxTxIface();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Sp.md),
      child: DeskTilesRow(tiles: [
        DeskPercentTile(
          icon: LucideIcons.cpu300,
          label: tl('المعالج'),
          percent: s.cpuKnown ? s.cpuLoad.toDouble() : null,
          sub: s.cpuFrequencyMhz > 0
              ? isoJoin([
                  '${s.cpuFrequencyMhz} MHz',
                  if (s.cpuCount > 1) arCount(s.cpuCount, one: tl('نواة'), two: tl('نواتان'), few: tl('أنوية'), many: tl('نواة')),
                ], ' · ')
              : null,
        ),
        DeskPercentTile(
          icon: LucideIcons.memoryStick300,
          label: tl('الذاكرة'),
          percent: s.memKnown ? s.memUsedPercent.toDouble() : null,
          sub: s.memTotalBytes > 0
              ? tl('{0} من {1}', [iso(deskBytesShort(s.memUsedBytes)), iso(deskBytesShort(s.memTotalBytes))])
              : null,
        ),
        DeskTempTile(celsius: s.temperature),
        _deskPowerTile(s),
        DeskRateTile(down: true, bps: down?.bps, source: down?.name, measuring: _rates.isEmpty),
        DeskRateTile(down: false, bps: up?.bps, source: up?.name, measuring: _rates.isEmpty),
      ]),
    );
  }

  /// كـ[_powerStatusCard]: الفولتيّة ثمّ مزوّدات الطاقة ثمّ المراوح.
  Widget _deskPowerTile(MikrotikStats s) {
    if (s.voltage != null) {
      final tone = Grade.voltage(s.voltage);
      // ما تسحبه أجهزة الـPoE وتيّار المزوّد — netPower وCRS الـPoE تقرؤهما (٢٧ أكتوبر).
      final load = [
        if (s.powerWatts != null) 'PoE ${s.powerWatts!.toStringAsFixed(1)} W',
        if (s.currentAmps != null) '${s.currentAmps!.toStringAsFixed(1)} A',
      ];
      final word = deskGradeWord(tone, ok: tl('طبيعيّة'), warn: tl('خارج المعتاد'), bad: tl('غير طبيعيّة'));
      return DeskMetricTile(
        icon: LucideIcons.plug300,
        label: tl('الفولتيّة'),
        color: tone.fill,
        value: DeskBigValue(s.voltage!.toStringAsFixed(1), 'V', color: tone.fill),
        footer: deskSub(load.isEmpty ? word : '$word · ${isoJoin(load, ' · ')}'),
      );
    }
    if (s.psus.isNotEmpty) {
      final ok = s.psus.where((p) => p.isOk == true).length;
      final total = s.psus.length;
      final tone = ok == total ? AppTone.success : (ok > 0 ? AppTone.warning : AppTone.danger);
      return DeskMetricTile(
        icon: LucideIcons.batteryCharging300,
        label: tl('مزوّدات الطاقة'),
        color: tone.fill,
        value: DeskBigValue('$ok/$total', '', color: tone.fill),
        footer: deskSub(ok == total ? tl('كلّها تعمل') : tl('مزوّدٌ متوقّف'), color: ok == total ? null : tone.fill),
      );
    }
    if (s.fans.isNotEmpty) {
      final avg = s.fans.map((f) => f.intValue ?? 0).fold<int>(0, (a, b) => a + b) ~/ s.fans.length;
      return DeskMetricTile(
        icon: LucideIcons.fan300,
        label: tl('المراوح'),
        color: AppColors.info,
        value: DeskBigValue('$avg', 'RPM'),
        footer: deskSub(arCount(s.fans.length, one: tl('مروحة واحدة'), two: tl('مروحتان'), few: tl('مراوح'), many: tl('مروحة'))),
      );
    }
    return DeskMetricTile(
      icon: LucideIcons.plug300,
      label: tl('الفولتيّة'),
      color: AppColors.textLow,
      value: const DeskBigValue('—', ''),
      footer: deskSub(tl('لا يقرؤها هذا الجهاز')),
    );
  }

  List<Widget> _deskExpandables() {
    final s = _stats!;
    final ethers = s.interfaces.where(_isEther).toList();
    // البريدجات: الأعلى ترافيكاً أوّلاً (طلب المستخدم ١٨ أكتوبر).
    final bridges = s.interfaces.where(_isBridge).toList()
      ..sort((a, b) => _trafficOf(b).compareTo(_trafficOf(a)));
    final ifaces = bridges.isEmpty && ethers.isEmpty
        ? null
        : ExpandableSection(
            key: PageStorageKey('mikrotik-${widget.device.id}-ifaces'),
            initiallyExpanded: true,
            header: DeskSectionHeader(
                icon: LucideIcons.network300,
                title: tl('الواجهات'),
                count: bridges.length + ethers.length,
                hint: bridges.isEmpty ? null : tl('البريدجات أوّلاً — الأعلى حركةً')),
            content: RepaintBoundary(child: _deskIfaceTable([...bridges, ...ethers], s)),
          );
    final wifi = !s.hasWireless
        ? null
        : ExpandableSection(
            key: PageStorageKey('mikrotik-${widget.device.id}-wifi'),
            initiallyExpanded: true,
            header: DeskSectionHeader(icon: LucideIcons.wifi300, title: tl('اللاسلكيّ'), count: s.wirelessInterfaces.length),
            content: Column(children: [
              for (final (k, w) in s.wirelessInterfaces.indexed) ...[
                if (k > 0) const SizedBox(height: Sp.sm),
                _deskWirelessCard(w, s.w60gLinkOf(w.name)),
              ],
            ]),
          );
    return [
      if (ifaces != null || wifi != null) ...[
        const SizedBox(height: Sp.md),
        // الواجهات والوايرلس جنباً إلى جنب (الوايرلس أضيق) بدل قسمين بعرض الصفحة.
        if (ifaces != null && wifi != null)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: 3, child: ifaces),
            const SizedBox(width: Sp.md),
            Expanded(flex: 2, child: wifi),
          ])
        else
          ifaces ?? wifi!,
      ],
      // 2026-08-20: القسم يظهر دائماً لأي جهاز AP حتى بصفر عملاء — كالهاتف.
      if (s.isAccessPoint) ...[
        const SizedBox(height: Sp.md),
        ExpandableSection(
          key: PageStorageKey('mikrotik-${widget.device.id}-clients'),
          initiallyExpanded: true,
          header: DeskSectionHeader(icon: LucideIcons.users300, title: tl('العملاء المتّصلون'), count: _stickyClients.length),
          content: RepaintBoundary(
            child: _stickyClients.isEmpty ? _emptyClientsHint() : _deskClientsTable(_stickyClients),
          ),
        ),
      ],
    ];
  }

  /// الواجهات جدولاً كقائمة Winbox: البريدجات ثمّ الإيثر، وتحت كلّ سرعةٍ شريطٌ نسبةً لأعلاها في الجدول.
  Widget _deskIfaceTable(List<MikrotikInterface> rows, MikrotikStats s) {
    int maxRx = 0, maxTx = 0;
    for (final i in rows) {
      final r = _rates[i.name];
      if (r != null) {
        maxRx = math.max(maxRx, r.rxBps);
        maxTx = math.max(maxTx, r.txBps);
      }
    }
    final byName = {for (final i in s.interfaces) i.name: i};
    return DeskTable(
      columns: [(tl('الواجهة'), 4), (tl('الربط'), 2), (tl('البريدج / المنافذ'), 4), (tl('التحميل ↓'), 3), (tl('الرفع ↑'), 3)],
      rows: [
        for (final i in rows)
          [
            _ifaceNameCell(i),
            _linkCell(i),
            if (_isBridge(i))
              _portsCell([
                for (final p in s.bridgePorts[i.name] ?? const <String>[]) (name: p, iface: byName[p]),
              ])
            else if (s.bridgeOf(i.name) case final b?)
              Align(alignment: AlignmentDirectional.centerStart, child: DeskPill(b, AppTone.brand))
            else
              deskDash(),
            _rateCell(i, down: true, max: maxRx),
            _rateCell(i, down: false, max: maxTx),
          ],
      ],
    );
  }

  Widget _ifaceNameCell(MikrotikInterface i) {
    final tone = i.disabled ? AppTone.neutral : (i.running ? AppTone.success : AppTone.danger);
    final type = switch (i.type) { 'bridge' => tl('بريدج'), 'ether' => tl('إيثرنت'), 'sfp' => 'SFP', _ => i.type };
    final state = i.disabled ? tl('معطّل') : (i.running ? tl('يعمل') : tl('مفصول'));
    return DeskNameCell(name: i.name, sub: '$type · $state', tone: tone, dim: i.disabled);
  }

  Widget _linkCell(MikrotikInterface i) {
    final ls = i.linkSpeed;
    if (ls == null || ls.isEmpty || !i.running) return deskDash();
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: DeskPill(_shortLinkSpeed(ls), Grade.linkSpeedText(ls)),
    );
  }

  Widget _portsCell(List<({String name, MikrotikInterface? iface})> members) {
    if (members.isEmpty) return deskDash();
    return Wrap(spacing: 6, runSpacing: 6, children: [
      for (final m in members)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: Look.decor(BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(R.pill),
            border: Border.all(color: AppColors.border),
          )),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: m.iface == null || m.iface!.disabled
                    ? AppColors.textLow
                    : (m.iface!.running ? AppColors.success : AppColors.error),
              ),
            ),
            const SizedBox(width: 5),
            Text(m.name, style: AppType.pillLabel(color: AppColors.textBody)),
          ]),
        ),
    ]);
  }

  Widget _rateCell(MikrotikInterface i, {required bool down, required int max}) {
    final r = _rates[i.name];
    return DeskRateCell(
      bps: r == null ? null : (down ? r.rxBps : r.txBps),
      down: down,
      max: max,
      live: i.running && !i.disabled,
    );
  }

  Widget _deskWirelessCard(MikrotikWireless w, MikrotikW60gLink? link) {
    final active = w.running && !w.disabled;
    final tone = active ? AppTone.success : (w.disabled ? AppTone.neutral : AppTone.danger);
    final clients = _stickyClients.where((c) => c.iface == w.name).length;
    final facts = <Widget>[
      if (w.band.isNotEmpty) DeskFact(tl('النطاق'), w.band, ltr: true),
      if (w.frequency > 0) DeskFact(tl('التردّد'), '${w.frequency} MHz', ltr: true),
      if (w.channelWidth > 0) DeskFact(tl('عرض القناة'), '${w.channelWidth} MHz', ltr: true),
      if (w.txPower > 0) DeskFact(tl('قدرة الإرسال'), '${w.txPower} dBm', ltr: true),
      if (w.isAp && !w.is60g) DeskFact(tl('العملاء'), '$clients'),
      if (MikrotikStats.sectorCcq(w, _stickyClients) case final v?)
        DeskFact(tl('معدّل CCQ'), '$v%', ltr: true, color: Grade.percentHigherBetter(v).fill),
      if (link != null) ...[
        DeskFact(tl('الوصلة'), link.connected ? tl('متّصلة') : tl('غير متّصلة'),
            color: (link.connected ? AppTone.success : AppTone.danger).fill),
        if (link.rssi case final v?) DeskFact(tl('الإشارة'), '$v dBm', ltr: true, color: Grade.signal(v).fill),
        if (link.signalPercent case final v?)
          DeskFact(tl('جودة الإشارة'), '$v%', ltr: true, color: Grade.percentHigherBetter(v).fill),
        if (link.phyRateMbps case final v?) DeskFact(tl('سرعة الربط'), MikrotikW60gLink.rateText(v), ltr: true),
        if (link.mcs case final v?) DeskFact('MCS', '$v', ltr: true),
        if (link.distanceMeters case final v?) DeskFact(tl('المسافة'), MikrotikW60gLink.distanceText(v), ltr: true),
        if (link.sectorText case final v?) DeskFact(tl('القطاع'), v, ltr: true),
        if (link.packetErrorRate case final v?)
          DeskFact(tl('أخطاء الإرسال'), '$v%', ltr: true, color: Grade.errorRate(v).fill),
        if (link.remoteMac case final v?) DeskFact(tl('الطرف الآخر'), v, ltr: true, copy: true),
        if (link.stations > 0) DeskFact(tl('المحطّات المتّصلة'), '${link.stations}'),
      ],
    ];
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(w.isAp ? LucideIcons.radioTower300 : LucideIcons.satellite300, size: 18, color: tone.fill),
          const SizedBox(width: 8),
          Text(w.name, style: AppType.cardTitleBold()),
          const SizedBox(width: 8),
          Flexible(child: DeskPill(_modeLabel(w.mode), AppTone.brand)),
          const Spacer(),
          DeskPill(active ? tl('يعمل') : (w.disabled ? tl('معطّل') : tl('متوقّف')), tone),
        ]),
        if (w.ssid.isNotEmpty) ...[
          const SizedBox(height: Sp.md),
          DeskFact(tl('اسم الشبكة (SSID)'), w.ssid, ltr: true, copy: true),
        ],
        if (facts.isNotEmpty) ...[
          const SizedBox(height: Sp.md),
          DeskFactsGrid(facts: facts),
        ],
      ]),
    );
  }

  /// العملاء جدولاً كـ«Registration Table» في Winbox — الاسم والـIP والماك تُنسخ بضغطٍ مطوّل أو زرٍّ أيمن.
  Widget _deskClientsTable(List<MikrotikWirelessClient> cs) {
    const limit = 100;
    // عمودا IP وCCQ بقدر ما يعطيه الجهاز: السكتر بوضع الجسر لا يعرف IP عملائه، وwifi في RouterOS 7 بلا CCQ —
    // عمودٌ كلّه «—» مساحةٌ ضائعة.
    final ip = cs.any((c) => c.ip != null);
    final ccq = cs.any((c) => c.txCcq > 0 || c.rxCcq > 0);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DeskTable(
        columns: [
          (tl('العميل'), 4),
          if (ip) ('IP', 3),
          (tl('الماك'), 3),
          (tl('الإشارة'), 3),
          if (ccq) ('CCQ', 2),
          (tl('السرعة'), 3),
          (tl('متّصل منذ'), 2),
        ],
        rows: [for (final c in cs.take(limit)) _clientCells(c, ip: ip, ccq: ccq)],
      ),
      if (cs.length > limit)
        deskMoreRows(cs.length - limit, one: tl('عميلٌ آخر'), two: tl('عميلان آخران'), few: tl('عملاء آخرين'), many: tl('عميلاً آخر')),
    ]);
  }

  List<Widget> _clientCells(MikrotikWirelessClient c, {required bool ip, required bool ccq}) {
    final name = c.hostname ?? c.comment;
    final sig = _signalColorFor(c.agentSignal);
    final q = c.txCcq > 0 ? c.txCcq : c.rxCcq;
    final mono = AppType.body(color: AppColors.textMid).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return [
      if (name != null)
        Copyable(
          label: tl('اسم العميل'),
          value: name,
          child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.rowValue(color: AppColors.textHi)),
        )
      else
        Text(tl('بلا اسم'), style: AppType.body(color: AppColors.textLow)),
      if (ip)
        if (c.ip case final v?)
          Copyable(label: 'IP', value: v, child: Text(iso(v), maxLines: 1, overflow: TextOverflow.ellipsis, style: mono))
        else
          deskDash(),
      Copyable(
        label: tl('الماك'),
        value: c.mac,
        child: Text(iso(c.mac), maxLines: 1, overflow: TextOverflow.ellipsis, style: mono),
      ),
      Row(children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: sig, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Flexible(
          child: Text(iso(c.signalDisplay),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.rowValue(color: sig)),
        ),
        const SizedBox(width: 3),
        Text('dBm', style: AppType.muted(color: AppColors.textLow)),
      ]),
      if (ccq)
        if (q > 0)
          Align(alignment: AlignmentDirectional.centerStart, child: DeskPill('$q%', Grade.percentHigherBetter(q)))
        else
          deskDash(),
      Row(children: [
        Icon(LucideIcons.arrowDown300, size: 12, color: AppColors.chartLine),
        const SizedBox(width: 2),
        Text('${c.rxRate}', style: AppType.rowValue(color: AppColors.textHi)),
        const SizedBox(width: 8),
        Icon(LucideIcons.arrowUp300, size: 12, color: AppColors.info),
        const SizedBox(width: 2),
        Text('${c.txRate}', style: AppType.rowValue(color: AppColors.textHi)),
        const SizedBox(width: 4),
        Text('Mbps', style: AppType.muted(color: AppColors.textLow)),
      ]),
      Text(c.uptime > 0 ? deskDurationAr(c.uptime) : '—',
          maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textBody)),
    ];
  }

  // ══════════════════════════════════════════════════════════════
  // Interfaces section — فقط ether + sfp، مع RX/TX rates
  // ══════════════════════════════════════════════════════════════
Widget _interfaceRow(
    MikrotikInterface iface,
    int maxRate, {
    String? bridgeTag,
    List<({String name, MikrotikInterface? iface})>? members,
  }) {
    final rate = _rates[iface.name];
    final color = iface.disabled
        ? AppColors.textLow
        : (iface.running ? AppColors.success : AppColors.error);
    final statusIcon = iface.disabled
        ? LucideIcons.circleOff300
        : (iface.running ? LucideIcons.arrowUp300 : LucideIcons.arrowDown300);

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.sm),
      ),
      child: Column(children: [
        Row(children: [
          Icon(statusIcon, size: 12, color: color),
          const SizedBox(width: 6),
          Text(
            iface.name,
            style: TextStyle(
              fontSize: 11, height: 1.25,
              fontWeight: FontWeight.w600,
              color: iface.disabled ? AppColors.textLow : AppColors.textHi,
            ),
          ),
          if (iface.linkSpeed != null &&
              iface.linkSpeed!.isNotEmpty &&
              iface.running) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color:
                    _linkSpeedColor(iface.linkSpeed!).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(R.pill),
              ),
              child: Text(
                _shortLinkSpeed(iface.linkSpeed!),
                style: AppType.daysWordBold(color: _linkSpeedColor(iface.linkSpeed!)),
              ),
            ),
          ],
          // الشارة تأخذ ما بقي وتصطفّ من البداية، فالسرعتان بطرف الصفّ دائماً. كانت `Flexible` بجانب `Spacer`
          // يتقاسمان الفراغ نصفين فتقع السرعتان وسط الصفّ (صورة المالك ٢٥ أكتوبر).
          if (bridgeTag != null) ...[
            const SizedBox(width: 6),
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: AppColors.brandSoftBg,
                    borderRadius: BorderRadius.circular(R.pill),
                  ),
                  // اسم الجسر كاملاً يصغر ليتّسع («…bridg» بأضيق شاشة)
                  child: FitLine(
                    child: Text(
                      bridgeTag,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.daysWordBold(color: AppColors.brand),
                    ),
                  ),
                ),
              ),
            ),
          ] else
            const Spacer(),
          if (rate != null) ...[
            Icon(LucideIcons.arrowDown300, size: 9, color: AppColors.success),
            const SizedBox(width: 2),
            Text(_formatBps(rate.rxBps),
                style: AppType.microBold(color: AppColors.textHi)),
            const SizedBox(width: 8),
            Icon(LucideIcons.arrowUp300, size: 9, color: AppColors.info),
            const SizedBox(width: 2),
            Text(_formatBps(rate.txBps),
                style: AppType.microBold(color: AppColors.textHi)),
          ] else if (iface.running) ...[
            Text('—',
                style: TextStyle(fontSize: 10.5, height: 1.3, color: AppColors.textLow)),
          ],
        ]),
        // شريط نسبي حسب أعلى traffic بين كل الـethers
        if (rate != null && maxRate > 0 && (rate.rxBps + rate.txBps) > 0) ...[
          const SizedBox(height: 4),
          Row(children: [
            Expanded(
                child: _miniBar((rate.rxBps + rate.txBps) / maxRate, color)),
          ]),
        ],
        // منافذ البريدج (إن عُرفت)
        if (members != null && members.isNotEmpty) ...[
          const SizedBox(height: 6),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _memberChips(members),
          ),
        ],
      ]),
    );
  }

  Widget _miniBar(double ratio, Color color) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(R.pill),
      child: LinearProgressIndicator(
        value: ratio.clamp(0.0, 1.0),
        minHeight: 2,
        backgroundColor: AppColors.borderSoft,
        valueColor: AlwaysStoppedAnimation(color.withValues(alpha: 0.6)),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // Helpers
  // ══════════════════════════════════════════════════════════════
  // ══════════════════════════════════════════════════════════════
  // Wireless section — للـMikrotik links/sectors/APs
  // ══════════════════════════════════════════════════════════════
/// [avgCcq]: «معدّل CCQ» للسكتر ([MikrotikStats.sectorCcq]) — null ⇒ لا سطر.
Widget _wirelessCard(MikrotikWireless w, MikrotikW60gLink? link, {int? avgCcq}) {
    final active = w.running && !w.disabled;
    final color = active ? AppColors.success : AppColors.error;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.sm),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(w.isAp ? LucideIcons.radioTower300 : LucideIcons.satellite300,
              size: 14, color: color),
          const SizedBox(width: 6),
          Text(w.name,
              style: AppType.pillBold(color: AppColors.textHi)),
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(R.pill),
            ),
            child: Text(_modeLabel(w.mode),
                style: AppType.daysWordBold(color: color)),
          ),
        ]),
        const SizedBox(height: 6),
        if (w.ssid.isNotEmpty) _wlRow(LucideIcons.wifi300, 'SSID', w.ssid),
        if (w.band.isNotEmpty) _wlRow(LucideIcons.radio300, 'Band', w.band),
        // كلّ مقطعٍ معزول: كان يظهر «MHz • 20MHz 5535» و«dBm 24» (صورة المالك ٢٥ أكتوبر).
        if (w.frequency > 0)
          _wlRow(LucideIcons.satellite300, tl('التردد'),
              isoJoin(['${w.frequency} MHz', if (w.channelWidth > 0) '${w.channelWidth} MHz'], ' • ')),
        if (w.txPower > 0)
          _wlRow(LucideIcons.zap300, 'TX Power', iso('${w.txPower} dBm')),
        if (avgCcq != null)
          _wlRow(LucideIcons.gauge300, tl('معدّل CCQ'), iso('$avgCcq%'), color: Grade.percentHigherBetter(avgCcq).fill),
        if (link != null) ...[
          _wlRow(LucideIcons.link300, tl('الوصلة'), link.connected ? tl('متّصلة') : tl('غير متّصلة'),
              color: (link.connected ? AppTone.success : AppTone.danger).fill),
          if (link.rssi case final v?)
            _wlRow(LucideIcons.signal300, tl('الإشارة'), iso('$v dBm'), color: Grade.signal(v).fill),
          if (link.signalPercent case final v?)
            _wlRow(LucideIcons.gauge300, tl('جودة الإشارة'), iso('$v%'), color: Grade.percentHigherBetter(v).fill),
          if (link.phyRateMbps case final v?) _wlRow(LucideIcons.activity300, tl('سرعة الربط'), iso(MikrotikW60gLink.rateText(v))),
          if (link.mcs case final v?) _wlRow(LucideIcons.layers300, 'MCS', iso('$v')),
          if (link.distanceMeters case final v?) _wlRow(LucideIcons.ruler300, tl('المسافة'), iso(MikrotikW60gLink.distanceText(v))),
          if (link.sectorText case final v?) _wlRow(LucideIcons.compass300, tl('القطاع'), iso(v)),
          if (link.packetErrorRate case final v?)
            _wlRow(LucideIcons.triangleAlert300, tl('أخطاء الإرسال'), iso('$v%'), color: Grade.errorRate(v).fill),
          if (link.remoteMac case final v?) _wlRow(LucideIcons.link2300, tl('الطرف الآخر'), iso(v)),
          if (link.stations > 0) _wlRow(LucideIcons.users300, tl('المحطّات المتّصلة'), '${link.stations}'),
        ],
      ]),
    );
  }

  Widget _wlRow(IconData icon, String label, String value, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(children: [
        Icon(icon, size: 10, color: AppColors.textLow),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 10.5, height: 1.3, color: AppColors.textMid)),
        const Spacer(),
        Text(value,
            style: AppType.microBold(color: color ?? AppColors.textHi)),
      ]),
    );
  }

  String _modeLabel(String m) => switch (m) {
        'ap-bridge' => 'AP Bridge',
        'bridge' => 'Bridge',
        'station' => 'Station',
        'station-bridge' => 'Station Bridge',
        'station-wds' => 'Station WDS',
        'wds-slave' => 'WDS Slave',
        _ => m,
      };

  // ══════════════════════════════════════════════════════════════
  // Wireless clients (registration table)
  // ══════════════════════════════════════════════════════════════
Widget _clientRow(MikrotikWirelessClient c) {
    final signalColor = _signalColorFor(c.agentSignal);
    final hasName = c.hostname != null || c.comment != null;
    // Use best CCQ (tx-ccq usually higher)
    final ccq = c.txCcq > 0 ? c.txCcq : c.rxCcq;
    final ccqColor = _ccqColor(ccq);
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.sm),
      ),
      child: Row(children: [
        Container(
            width: 3,
            height: 30,
            decoration: BoxDecoration(
              color: signalColor,
              borderRadius: BorderRadius.circular(R.pill),
            )),
        const SizedBox(width: 8),
        // Name + secondary
        // primary: hostname/comment لو موجود، وإلا نعرض IP لو موجود، وإلا MAC
        // secondary: MAC (لو الـprimary مو MAC) + IP (لو الـprimary مو IP)
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            () {
              // اختر الـprimary display — hostname → IP → MAC
              // Cairo دائماً (feedback_font_cairo_always)
              final String primary =
                  hasName ? (c.hostname ?? c.comment!) : (c.ip ?? c.mac);
              // ضغطٌ مطوّل (أو زرٌّ أيمن على الحاسبة) ينسخ — المالك ٢٤ أكتوبر.
              return Copyable(
                label: hasName ? tl('اسم العميل') : (c.ip != null ? 'IP' : tl('الماك')),
                value: primary,
                child: Text(primary,
                    style: AppType.pillBold(color: AppColors.textHi),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              );
            }(),
            const SizedBox(height: 2),
            // secondary line: IP (لو الـprimary اسم) + MAC دائماً بعده
            Row(children: [
              if (hasName && c.ip != null) ...[
                // النقر يفتح صفحة العميل بالمتصفح، والزرّ الأيمن/الضغط المطوّل ينسخ (١٨ نوفمبر)
                DeviceIpLink(c.ip!, style: TextStyle(fontSize: 9.5, height: 1.2, color: AppColors.textMid)),
                const SizedBox(width: 6),
              ],
              // MAC يظهر فقط لو الـprimary مو نفس MAC
              if (hasName || c.ip != null)
                Flexible(
                  child: Copyable(
                    label: tl('الماك'),
                    value: c.mac,
                    // الماك كاملاً يصغر ليتّسع («…AA:BB:CC:00:00:» بأضيق شاشة) — رقمٌ لا يُقصّ
                    child: FitLine(
                      child: Text(c.mac,
                          style: TextStyle(fontSize: 9.5, height: 1.2, color: AppColors.textLow),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ),
            ]),
          ]),
        ),
        const SizedBox(width: 6),
        // Signal + CCQ + rates
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Text(c.signalDisplay,
                textDirection: TextDirection.ltr,
                style: AppType.bodyBold(color: signalColor)),
            const SizedBox(width: 2),
            Text('dBm',
                style: TextStyle(fontSize: 9.5, height: 1.2, color: AppColors.textLow)),
            if (ccq > 0) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: ccqColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(R.pill),
                ),
                child: Text('$ccq%',
                    textDirection: TextDirection.ltr,
                    style: AppType.bodyBold(color: ccqColor)),
              ),
            ],
          ]),
          const SizedBox(height: 2),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(LucideIcons.arrowDown300, size: 8, color: AppColors.success),
            Text(' ${c.rxRate}',
                style: AppType.daysWordBold(color: AppColors.textHi)),
            const SizedBox(width: 6),
            Icon(LucideIcons.arrowUp300, size: 8, color: AppColors.info),
            Text(' ${c.txRate}',
                style: AppType.daysWordBold(color: AppColors.textHi)),
            Text(' Mbps',
                style: TextStyle(fontSize: 9.5, height: 1.2, color: AppColors.textLow)),
          ]),
        ]),
      ]),
    );
  }

  Color _ccqColor(int ccq) => Grade.percentHigherBetter(ccq).fill;

  Color _signalColorFor(int dbm) {
    if (dbm >= -60) return AppColors.success;
    if (dbm >= -70) return AppColors.info;
    if (dbm >= -80) return AppColors.warning;
    return AppColors.error;
  }

  Color _colorForPercent(double p) {
    if (p >= 85) return AppColors.error;
    if (p >= 65) return AppColors.warning;
    return AppColors.success;
  }

  /// اختصار الـlink speed: "1Gbps" → "1G", "100Mbps" → "100M", "10Mbps" → "10M"
  String _shortLinkSpeed(String raw) {
    final r = raw.toLowerCase().replaceAll('bps', '').trim();
    if (r.endsWith('g')) return '${r.substring(0, r.length - 1).trim()}G';
    if (r.endsWith('m')) return '${r.substring(0, r.length - 1).trim()}M';
    return raw;
  }

  /// اللون حسب سرعة الـport — 1G أخضر، 100M أزرق، 10M أصفر، أقلّ أحمر
  Color _linkSpeedColor(String raw) => Grade.linkSpeedText(raw).fill;

  /// اختصار uptime: "3w2d15h4m5s" → "3أ 2ي" (أسبوع/يوم) أو "17س 4د"
  String _formatUptime(String raw) {
    if (raw.isEmpty) return '—';
    final weeks = RegExp(r'(\d+)w').firstMatch(raw)?.group(1);
    final days = RegExp(r'(\d+)d').firstMatch(raw)?.group(1);
    final hours = RegExp(r'(\d+)h').firstMatch(raw)?.group(1);
    final mins = RegExp(r'(\d+)m(?!s)').firstMatch(raw)?.group(1);
    if (weeks != null) return '${weeks}w ${days ?? "0"}d';
    if (days != null) return '${days}d ${hours ?? "0"}h';
    if (hours != null) return '${hours}h ${mins ?? "0"}m';
    if (mins != null) return '${mins}m';
    return raw;
  }

  String _formatBps(int bps) {
    if (bps <= 0) return '0';
    if (bps < 1000) return '${bps}bps';
    if (bps < 1000000) return '${(bps / 1000).toStringAsFixed(1)}K';
    if (bps < 1000000000) return '${(bps / 1000000).toStringAsFixed(1)}M';
    return '${(bps / 1000000000).toStringAsFixed(2)}G';
  }


  /// أعلى المحور بقيمةٍ أرباعُها مستديرة (1، 1.2، 1.6، 2، 3، 4، 6، 8، 10 × 10ⁿ) — 3M، 6M، 9M، 12M لا 3M و7M و10M.
  double _niceCeil(double v) {
    if (v <= 1000) return 1000;
    final p = math.pow(10, (math.log(v) / math.ln10).floor()).toDouble();
    for (final m in const [1.0, 1.2, 1.6, 2.0, 3.0, 4.0, 6.0, 8.0, 10.0]) {
      if (m * p >= v) return m * p;
    }
    return 10 * p;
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

  /// «9w4d» → «9 أسابيع و4 أيام» (بدل اختصار RouterOS على الحاسبة).
  String _uptimeAr(String raw) {
    int g(String unit) => int.tryParse(RegExp('(\\d+)$unit').firstMatch(raw)?.group(1) ?? '') ?? 0;
    final w = g('w'), d = g('d'), h = g('h'), m = g('m(?!s)');
    String and(String a, int n, String Function(int) f) => n > 0 ? tl('{0} و{1}', [a, f(n)]) : a;
    if (w > 0) return and(arWeeks(w), d, arDays);
    if (d > 0) return and(arDays(d), h, arHours);
    if (h > 0) return and(arHours(h), m, arMinutes);
    if (m > 0) return arMinutes(m);
    return raw.isEmpty ? '—' : raw;
  }
}

class _BytesPoint {
  final int rxBytes;
  final int txBytes;
  final DateTime at;
  const _BytesPoint(
      {required this.rxBytes, required this.txBytes, required this.at});
}

class _IfaceRate {
  final int rxBps;
  final int txBps;
  const _IfaceRate({required this.rxBps, required this.txBps});
}

class _TrafficSample {
  final DateTime at;
  final int rxBps;
  final int txBps;
  const _TrafficSample(
      {required this.at, required this.rxBps, required this.txBps});
}
