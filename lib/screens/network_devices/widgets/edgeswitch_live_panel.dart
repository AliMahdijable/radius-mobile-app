import 'dart:async';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/edgeswitch_api.dart';
import '../../../api/network_devices_api.dart';
import '../../../models/network_device.dart';
import '../../../services/device_stats_cache.dart';
import '../../../services/device_read_health.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '_grade.dart';
import 'device_image.dart';
import 'expandable_section.dart';
import '../../desktop/desk_widgets.dart';
import '../../../core/platform/desktop_layout.dart';
import '../../../core/util/bidi.dart';
import '../../../core/util/format.dart';
import 'desk_device_kit.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// لوحة مراقبة حيّة لسويتشات **Ubiquiti EdgeSwitch** — قراءة فقط.
///
/// **بنيتها مطابقة للوحتي Mikrotik وCisco** عمداً: البطاقة الرئيسة
/// (رأس + شريط اللوحة + كروت المقاييس + منحنى الترفك) ثمّ أقسامٌ
/// قابلة للطيّ. المستخدم ينتقل بين جهازٍ وآخر في الشاشة نفسها،
/// فاختلاف اللغة البصريّة بين براندٍ وآخر يُقرأ عطلاً لا تنوّعاً.
///
/// وما يخصّ EdgeSwitch وحده — الحرارة وطاقة PoE — موضوعٌ داخل
/// القوالب نفسها لا بجانبها.
class EdgeSwitchLivePanel extends StatefulWidget {
  const EdgeSwitchLivePanel({super.key, required this.device});
  final NetworkDevice device;

  @override
  State<EdgeSwitchLivePanel> createState() => _EdgeSwitchLivePanelState();
}

class _EdgeSwitchLivePanelState extends State<EdgeSwitchLivePanel>
    with WidgetsBindingObserver {
  EdgeSwitchStats? _stats;
  DateTime? _lastFetch;
  String? _error;
  Timer? _timer;
  bool _loading = false;
  bool _monitoring = true;
  bool _foreground = true;
  bool _connectedOnly = false;
  String _query = '';
  int _generation = 0;

  final List<_TrafficSample> _history = [];

  /// أسرع من سسكو (١٥ث) لأنّ هذه أربعة نداءات REST متوازية لا جلسة
  /// طرفيّة — ردّها أجزاء ثانية. وأبطأ من مايكروتك لأنّ الجهاز يحدّ
  /// الجلسات المتزامنة، ونبضةٌ أسرع من زمن الجلسة تُنتج طابوراً.
  static const _refreshInterval = Duration(seconds: 8);
  static const _maxHistory = 30;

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
    _stats = DeviceStatsCache.instance.seedFor<EdgeSwitchStats>(widget.device.id);
    // وعمرُها معها: رقمٌ قديمٌ تحت شارة «مباشر» كذبة.
    final seedAge = DeviceStatsCache.instance.ageOf(widget.device.id);
    if (_stats != null && seedAge != null) {
      _lastFetch = DateTime.now().subtract(seedAge);
    }
    WidgetsBinding.instance.addObserver(this);
    _fetch();
    _arm();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _generation++; // يُبطل أيّ ردٍّ في الطريق
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    if (fg == _foreground) return;
    _foreground = fg;
    // لا نستجوب الجهاز والتطبيق في الخلفيّة — استنزافٌ بلا قارئ.
    if (fg) {
      _fetch();
      _arm();
    } else {
      _timer?.cancel();
    }
  }

  void _arm() {
    _timer?.cancel();
    if (!_monitoring || !_foreground) return;
    _timer = Timer.periodic(_refreshInterval, (_) => _fetch());
  }

  Future<void> _fetch({bool manual = false}) async {
    if (_loading) return;
    final d = widget.device;
    final gen = ++_generation;
    if (mounted) setState(() => _loading = true);

    // الاعتماد لا يُحمَل مع الموديل — يُجلب عند الحاجة من التخزين
    // الآمن، كما في لوحة سسكو. النموذج يحمل `hasCredentials` فقط.
    final creds = await NetworkDevicesApi.getCredentials(d.id);
    if (!mounted || gen != _generation) return;
    final user = (creds['user'] ?? '').toString();
    final pass = (creds['pass'] ?? '').toString();
    if (d.ip.isEmpty || user.isEmpty) {
      setState(() {
        _loading = false;
        _error = tl('أدخل اسم مستخدم السويتش من إعدادات الجهاز');
      });
      DeviceReadHealth.instance.failed(widget.device.id, _error!);
      return;
    }

    final s = await EdgeSwitchApi.fetchStats(
      host: d.ip,
      user: user,
      pass: pass,
      port: _restPort(d.apiPort),
    );

    // الردّ الذي تجاوزه الزمن يُهمَل — وإلّا رسمنا لقطةً أقدم فوق أحدث.
    if (!mounted || gen != _generation) return;
    if (s == null) {
      DeviceReadHealth.instance.failed(widget.device.id, tl('تعذّر الاتّصال — تحقّق من العنوان وبيانات الدخول'));
    } else {
      DeviceReadHealth.instance.ok(widget.device.id);
    }
    setState(() {
      _loading = false;
      if (s == null) {
        _error = tl('تعذّر الاتّصال — تحقّق من العنوان وبيانات الدخول');
      } else {
        _error = null;
        _stats = s;
        DeviceStatsCache.instance.putRaw(widget.device.id, s);
        _lastFetch = DateTime.now();
        _pushSample(s);
      }
    });
  }

  /// منفذ REST — لا منفذ الجهاز كما سُجِّل حرفيّاً.
  ///
  /// نموذج إضافة الجهاز يقترح **٢٢** لكلّ UBNT ويكتب تحته «‏UBNT يستعمل
  /// SSH (port 22)» — وهو صحيحٌ لراديوات airOS. لكنّ EdgeSwitch يُدار
  /// بـREST على 443، و٢٢ عنده منفذ طرفيّةٍ لا واجهة. فمن يسجّل سويتشه
  /// متّبعاً إرشاد النموذج كان يحصل على لوحةٍ فارغةٍ بلا سببٍ ظاهر.
  /// ٢٢ ليس منفذ REST في أيّ حالة، فتحويله إلى الافتراضيّ لا يُضيّع خياراً.
  static int _restPort(int? p) =>
      (p == null || p == 22) ? EdgeSwitchApi.defaultPort : p;

  /// المعدّلات تأتي جاهزةً من الجهاز (بت/ث) فلا نشتقّها من فروق
  /// العدّادات كما في سسكو — ولا نحتاج خزن العدّادات السابقة أصلاً.
  void _pushSample(EdgeSwitchStats s) {
    _history.add(_TrafficSample(
      at: DateTime.now(),
      tx: s.txRateTotal,
      rx: s.rxRateTotal,
    ));
    if (_history.length > _maxHistory) {
      _history.removeRange(0, _history.length - _maxHistory);
    }
  }

  // ══════════════════════════════════════════════════════════════
  // البناء
  // ══════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    final stats = _stats;
    if (stats == null && _error == null) {
      return Container(
        padding: const EdgeInsets.all(Sp.md),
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
                strokeWidth: 2, color: AppColors.brand),
          ),
          const SizedBox(width: 10),
          Text(tl('جارٍ الاتصال بـEdgeSwitch…'),
              style: AppType.body(color: AppColors.textMid)),
        ]),
      );
    }

    if (stats != null && DesktopScope.of(context)) return _deskBuild(stats);

    return Column(children: [
      Container(
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.border),
        )),
        child: Column(children: [
          _header(),
          if (_error != null) _errorBox(),
          if (stats != null) ...[
            RepaintBoundary(child: _boardBanner(stats)),
            RepaintBoundary(child: _metricsRow(stats)),
            if (_history.length >= 2) ...[
              const SizedBox(height: 4),
              _trafficGraph(),
            ],
            const SizedBox(height: Sp.md),
          ],
        ]),
      ),
      if (stats != null) ..._buildExpandables(stats),
    ]);
  }

  Widget _header({EdgeInsetsGeometry padding = const EdgeInsets.all(Sp.md)}) {
    return Padding(
      padding: padding,
      child: Row(children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: AppColors.brandSoftBg,
            borderRadius: BorderRadius.circular(R.sm),
          ),
          child: Icon(LucideIcons.activity300, size: 16, color: AppColors.brand),
        ),
        const SizedBox(width: 10),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tl('مراقبة حيّة (EdgeSwitch)'), style: AppType.bodyBold()),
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
                _monitoring
                    ? tl('مباشر · كل {0}s', [_refreshInterval.inSeconds])
                    : tl('متوقّف'),
                style: TextStyle(
                    fontSize: 10.5, height: 1.3, color: AppColors.textMid),
              ),
              if (_lastFetch != null) ...[
                Text(' • ',
                    style: TextStyle(
                        fontSize: 10.5, height: 1.3, color: AppColors.textLow)),
                Text(tl('آخر: {0}', [_clock(_lastFetch!)]),
                    style: TextStyle(
                        fontSize: 10.5, height: 1.3, color: AppColors.textLow)),
              ],
            ]),
            ),
          ]),
        ),
        IconButton(
          icon: const Icon(LucideIcons.refreshCw300, size: 16),
          onPressed: _loading ? null : () => _fetch(manual: true),
          tooltip: tl('تحديث الآن'),
          color: AppColors.brand,
          visualDensity: VisualDensity.compact,
        ),
        IconButton(
          icon: Icon(_monitoring ? LucideIcons.pause300 : LucideIcons.play300,
              size: 16),
          onPressed: () {
            setState(() => _monitoring = !_monitoring);
            _arm();
            if (_monitoring) _fetch();
          },
          tooltip: _monitoring ? tl('إيقاف المراقبة') : tl('استئناف'),
          color: AppColors.textMid,
          visualDensity: VisualDensity.compact,
        ),
      ]),
    );
  }

  Widget _pulseDot() => Container(
        width: 6,
        height: 6,
        decoration:
            BoxDecoration(color: AppColors.success, shape: BoxShape.circle),
      );

  Widget _errorBox({EdgeInsetsGeometry margin = const EdgeInsets.fromLTRB(Sp.md, 0, Sp.md, Sp.md)}) {
    return Container(
      margin: margin,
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
              style: AppType.micro(color: AppColors.error)),
        ),
      ]),
    );
  }

  Widget _boardBanner(EdgeSwitchStats s) {
    final model = s.model ?? widget.device.model;
    return Container(
      margin: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.brandSoftBg,
        borderRadius: BorderRadius.circular(R.sm),
      ),
      child: Row(children: [
        DeviceImage(brand: 'ubnt', model: model, size: 28),
        const SizedBox(width: 8),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              s.hostname?.isNotEmpty == true ? s.hostname! : widget.device.name,
              style: TextStyle(
                  fontSize: 11,
                  height: 1.25,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textHi),
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              [
                if (model != null && model.isNotEmpty) model,
                if (s.firmware != null) 'v${s.firmware}',
              ].join(' • '),
              style: AppType.micro(color: AppColors.textMid),
              overflow: TextOverflow.ellipsis,
            ),
          ]),
        ),
        if (s.uptimeText != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: AppColors.brandSoftBg,
              borderRadius: BorderRadius.circular(R.sm),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(LucideIcons.clock300, size: 9, color: AppColors.brand),
              const SizedBox(width: 3),
              Text(s.uptimeText!,
                  style: AppType.microBold(color: AppColors.brand)),
            ]),
          ),
      ]),
    );
  }

  Widget _metricsRow(EdgeSwitchStats s) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Sp.md),
      child: Column(children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                  child: _percentCard(
                icon: LucideIcons.cpu300,
                label: 'CPU',
                percent: s.cpuPercent?.toDouble(),
              )),
              const SizedBox(width: 8),
              Expanded(
                  child: _percentCard(
                icon: LucideIcons.memoryStick300,
                label: 'RAM',
                percent: s.ramPercent?.toDouble(),
              )),
              const SizedBox(width: 8),
              Expanded(
                  child: _valueCard(
                icon: LucideIcons.ethernetPort300,
                label: tl('منافذ'),
                value: '${s.portsUp}',
                unit: '/${s.portsTotal}',
                color:
                    s.portsUp > 0 ? AppColors.success : AppColors.textLow,
              )),
            ],
          ),
        ),
        const SizedBox(height: 8),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                  child: _valueCard(
                icon: LucideIcons.thermometer300,
                label: tl('حرارة'),
                value: s.temperatureC == null
                    ? '—'
                    : s.temperatureC!.toStringAsFixed(0),
                unit: s.temperatureC == null ? '' : '°',
                color: _tempColor(s.temperatureC),
              )),
              const SizedBox(width: 8),
              Expanded(
                  child: _valueCard(
                icon: LucideIcons.zap300,
                label: 'PoE',
                // صفر واط ليس «لا يوجد»: السويتش قد يكون يغذّي ولا
                // يبلّغ. نفرّق بالعدد لا بالطاقة وحدها.
                value: s.poePorts == 0
                    ? '—'
                    : s.poeTotalWatts.toStringAsFixed(1),
                unit: s.poePorts == 0 ? '' : 'W',
                color: s.poePorts > 0 ? AppColors.warning : AppColors.textLow,
              )),
              const SizedBox(width: 8),
              Expanded(
                  child: _valueCard(
                icon: LucideIcons.arrowUpDown300,
                label: tl('حِمل المنافذ'),
                value: _fmtRate(s.txRateTotal + s.rxRateTotal),
                unit: '',
                color: AppColors.brand,
              )),
            ],
          ),
        ),
      ]),
    );
  }

  Color _tempColor(num? t) {
    if (t == null) return AppColors.textLow;
    if (t >= 70) return AppColors.error;
    if (t >= 55) return AppColors.warning;
    return AppColors.success;
  }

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
            // العنوان يصغر قليلاً حين تضيق البلاطة بدل أن يفيض عنها — «حِمل المنافذ» كان يفيض عن ثلث 320 حتى بالخطّ العاديّ.
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(label, maxLines: 1, style: AppType.microBold(color: AppColors.textMid)),
              ),
            ),
          ]),
          // الرقم بوحدته يصغران معاً حين تضيق البلاطة ولا يُقصّ الرقم بـ«…»: «912.5Mb» كانت «912.5…» على 320.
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

  /// نسبةٌ قد تكون غير متاحة — و«غير متاح» ليست صفراً: شريطٌ فارغ عند
  /// `null` يوحي بمعالجٍ خاملٍ بينما الجهاز لم يُعطِ الرقم أصلاً.
  Widget _percentCard({
    required IconData icon,
    required String label,
    required double? percent,
  }) {
    final has = percent != null;
    final color =
        has ? Grade.percentLowerBetter(percent).fill : AppColors.textLow;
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
          Text(label, style: AppType.microBold(color: AppColors.textMid)),
        ]),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(has ? '${percent.round()}' : '—',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: has ? AppColors.textHi : AppColors.textLow,
                    height: 1)),
            if (has) ...[
              const SizedBox(width: 2),
              Text('%',
                  style: TextStyle(
                      fontSize: 10.5, height: 1.3, color: AppColors.textLow)),
            ],
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(R.pill),
          child: LinearProgressIndicator(
            value: has ? (percent / 100).clamp(0.0, 1.0) : 0,
            minHeight: 4,
            backgroundColor: AppColors.border,
            valueColor: AlwaysStoppedAnimation(color),
          ),
        ),
      ]),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // الحاسبة — كصفحة المايكروتك: الحقائق في شريط، والأرقام كبيرةً في صفّ، وحِمل المنافذ برسمٍ بنافذةٍ ثابتة،
  // وخريطة المنافذ ثمّ جدولها (المالك ٢٤ أكتوبر: «بشكل حاسبة وليس موبايل»). الهاتف كما هو.
  // ══════════════════════════════════════════════════════════════
  Widget _deskBuild(EdgeSwitchStats s) {
    final model = s.model ?? widget.device.model;
    final all = s.ports;
    final shown = all.where(_matchesFilter).toList();
    final ramUsed = (s.ramTotalBytes != null && s.ramFreeBytes != null && s.ramTotalBytes! > 0)
        ? s.ramTotalBytes! - s.ramFreeBytes!
        : null;
    final (loadV, loadU) = deskBpsParts(s.rxRateTotal + s.txRateTotal);
    return Column(children: [
      DeskPanelCard(children: [
        _header(padding: EdgeInsets.zero),
        if (_error != null) _errorBox(margin: EdgeInsets.zero),
        DeskFactsBanner(facts: [
          if (model != null && model.isNotEmpty) (icon: LucideIcons.server300, label: tl('الطراز'), value: model),
          if (s.hostname?.isNotEmpty == true) (icon: LucideIcons.tag300, label: tl('الاسم'), value: s.hostname!),
          if (s.firmware != null) (icon: LucideIcons.package300, label: tl('البرنامج'), value: 'v${s.firmware}'),
          if ((s.uptimeSeconds ?? 0) > 0)
            (icon: LucideIcons.clock300, label: tl('يعمل منذ'), value: deskUptimeAr(Duration(seconds: s.uptimeSeconds!))),
          if (s.mac?.isNotEmpty == true) (icon: LucideIcons.fingerprint300, label: tl('الماك'), value: s.mac!),
        ]),
        DeskTilesRow(tiles: [
          DeskPercentTile(icon: LucideIcons.cpu300, label: tl('المعالج'), percent: s.cpuPercent?.toDouble()),
          DeskPercentTile(
            icon: LucideIcons.memoryStick300,
            label: tl('الذاكرة'),
            percent: s.ramPercent?.toDouble(),
            sub: ramUsed == null ? null : tl('{0} من {1}', [iso(deskBytesShort(ramUsed)), iso(deskBytesShort(s.ramTotalBytes!))]),
          ),
          DeskTempTile(celsius: s.temperatureC),
          DeskMetricTile(
            icon: LucideIcons.ethernetPort300,
            label: tl('المنافذ'),
            color: s.portsUp > 0 ? AppColors.success : AppColors.textLow,
            value: DeskBigValue('${s.portsUp}/${s.portsTotal}', '', color: s.portsUp > 0 ? AppColors.success : null),
            footer: deskSub(s.portsUp == 0
                ? tl('لا منفذ يعمل')
                : tl('تعمل {0}', [arCount(s.portsUp, one: tl('منفذٌ واحد'), two: tl('منفذان'), few: tl('منافذ'), many: tl('منفذاً'))])),
          ),
          DeskMetricTile(
            icon: LucideIcons.zap300,
            label: tl('طاقة PoE'),
            color: s.poePorts > 0 ? AppColors.warningFill : AppColors.textLow,
            // صفر واط ليس «لا يوجد»: السويتش قد يغذّي ولا يبلّغ — نفرّق بالعدد لا بالطاقة وحدها.
            value: DeskBigValue(s.poePorts == 0 ? '—' : s.poeTotalWatts.toStringAsFixed(1), 'W',
                color: AppColors.warningFill),
            footer: deskSub(s.poePorts == 0
                ? tl('لا منفذ يغذّي')
                : tl('على {0}', [arCount(s.poePorts, one: tl('منفذٍ واحد'), two: tl('منفذين'), few: tl('منافذ'), many: tl('منفذاً'))])),
          ),
          DeskMetricTile(
            icon: LucideIcons.arrowUpDown300,
            label: tl('حِمل المنافذ'),
            color: AppColors.brand,
            value: DeskBigValue(loadV, loadU, color: AppColors.brand),
            footer: deskSub(tl('وارد {0} · صادر {1}', [iso(deskBpsFull(s.rxRateTotal)), iso(deskBpsFull(s.txRateTotal))])),
          ),
        ]),
        DeskTrafficCard(
          samples: [for (final h in _history) (rx: h.rx, tx: h.tx)],
          capacity: _maxHistory,
          interval: _refreshInterval,
          title: tl('حِمل المنافذ'),
          subtitle: tl('مجموع المنافذ'),
          rxLabel: tl('وارد'),
          txLabel: tl('صادر'),
        ),
      ]),
      if (all.isNotEmpty) ...[
        const SizedBox(height: Sp.md),
        ExpandableSection(
          key: PageStorageKey('es-${widget.device.id}-map'),
          initiallyExpanded: true,
          header: DeskSectionHeader(
              icon: LucideIcons.layoutGrid300, title: tl('خريطة المنافذ'), count: all.length, hint: tl('تعمل {0}', [s.portsUp])),
          content: RepaintBoundary(child: _portMap(all)),
        ),
      ],
      const SizedBox(height: Sp.md),
      ExpandableSection(
        key: PageStorageKey('es-${widget.device.id}-ports'),
        initiallyExpanded: true,
        header: DeskSectionHeader(icon: LucideIcons.network300, title: tl('المنافذ'), count: shown.length),
        content: RepaintBoundary(child: _deskPortsContent(shown)),
      ),
    ]);
  }

  Widget _deskPortsContent(List<EdgeSwitchPort> shown) {
    int maxRx = 0, maxTx = 0;
    for (final p in shown) {
      maxRx = math.max(maxRx, p.rxRate ?? 0);
      maxTx = math.max(maxTx, p.txRate ?? 0);
    }
    final poe = shown.any((p) => p.poeActive);
    final errs = shown.any((p) => (p.errors ?? 0) > 0);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DeskPortFilterBar(
        hint: tl('ابحث برقم المنفذ أو وصفه…'),
        connectedOnly: _connectedOnly,
        onQuery: (v) => setState(() => _query = v),
        onConnectedOnly: (v) => setState(() => _connectedOnly = v),
      ),
      const SizedBox(height: Sp.md),
      if (shown.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(tl('لا منافذ مطابقة'), style: AppType.body(color: AppColors.textLow)),
        )
      else
        DeskTable(
          columns: [
            (tl('المنفذ'), 4),
            (tl('السرعة'), 2),
            if (poe) ('PoE', 2),
            (tl('وارد'), 3),
            (tl('صادر'), 3),
            (tl('المنقول'), 3),
            if (errs) (tl('الأخطاء'), 2),
          ],
          rows: [
            for (final p in shown)
              [
                DeskNameCell(
                  name: p.name?.isNotEmpty == true ? '${p.shortLabel} · ${p.name}' : 'المنفذ ${p.shortLabel}',
                  sub: !p.enabled ? tl('مُعطَّل') : (p.plugged ? (p.description ?? tl('موصول')) : tl('غير موصول')),
                  tone: !p.enabled ? AppTone.danger : (p.plugged ? AppTone.success : AppTone.neutral),
                  dim: !p.up,
                ),
                (p.up && p.speed != null)
                    ? Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: DeskPill(_fmtSpeed(p.speed!), Grade.speedMbps(p.speed)))
                    : deskDash(),
                if (poe)
                  p.poeActive
                      ? Text(iso('${p.poeWatts!.toStringAsFixed(1)} W'),
                          style: AppType.rowValue(color: AppColors.warningFill))
                      : deskDash(),
                DeskRateCell(bps: p.up ? p.rxRate : null, down: true, max: maxRx, live: p.up),
                DeskRateCell(bps: p.up ? p.txRate : null, down: false, max: maxTx, live: p.up),
                ((p.txBytes ?? 0) > 0 || (p.rxBytes ?? 0) > 0)
                    ? Text(iso('↓${_fmtBytes(p.rxBytes)}  ↑${_fmtBytes(p.txBytes)}'),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textBody))
                    : deskDash(),
                if (errs)
                  (p.errors ?? 0) > 0
                      ? Align(
                          alignment: AlignmentDirectional.centerStart, child: DeskPill('${p.errors}', AppTone.danger))
                      : deskDash(),
              ],
          ],
        ),
    ]);
  }

  // ══════════════════════════════════════════════════════════════
  // منحنى الترفك
  // ══════════════════════════════════════════════════════════════

  Widget _trafficGraph() {
    final tx = <FlSpot>[];
    final rx = <FlSpot>[];
    for (var i = 0; i < _history.length; i++) {
      tx.add(FlSpot(i.toDouble(), _history[i].tx.toDouble()));
      rx.add(FlSpot(i.toDouble(), _history[i].rx.toDouble()));
    }
    final peak = math.max(
      _history.fold<int>(0, (m, s) => math.max(m, s.tx)),
      _history.fold<int>(0, (m, s) => math.max(m, s.rx)),
    );
    final last = _history.last;

    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.md, 8, Sp.md, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // ⚠️ هذا **مجموع المنافذ** لا ترفك وصلةٍ واحدة.
        //
        // البايت يدخل منفذاً ويخرج من آخر، فيُعَدّ مرّتين في المجموع.
        // وتسميته «تنزيلاً» و«رفعاً» كذبٌ على سويتش: ما هو صادرٌ على
        // منفذٍ هو واردٌ على جاره. فنُسمّيه بما هو — حِملَ لوحةٍ لا
        // اتّجاهَ إنترنت. (بلاغ المستخدم ٢٠٢٦-٠٩-٢٨ على لوحة روجي،
        // والعلّة هنا نفسها.)
        Row(children: [
          Text(tl('حِمل المنافذ (المجموع)'), style: AppType.microBold()),
          const Spacer(),
          _legendChip(tl('صادر'), _fmtRate(last.tx), AppColors.brand),
          const SizedBox(width: 6),
          _legendChip(tl('وارد'), _fmtRate(last.rx), AppColors.success),
        ]),
        const SizedBox(height: 6),
        SizedBox(
          height: 64,
          child: LineChart(
            LineChartData(
              minY: 0,
              // سقفٌ أعلى بقليل من الذروة — وإلّا لامس المنحنى الحافّة
              // فبدا مشبعاً دائماً.
              maxY: peak == 0 ? 1 : peak * 1.15,
              gridData: const FlGridData(show: false),
              titlesData: const FlTitlesData(show: false),
              borderData: FlBorderData(show: false),
              lineTouchData: const LineTouchData(enabled: false),
              lineBarsData: [
                _line(tx, AppColors.brand),
                _line(rx, AppColors.success),
              ],
            ),
          ),
        ),
      ]),
    );
  }

  LineChartBarData _line(List<FlSpot> spots, Color color) {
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
      child: Text('$arrow $value', style: AppType.microBold(color: color)),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // الأقسام القابلة للطيّ
  // ══════════════════════════════════════════════════════════════

  List<Widget> _buildExpandables(EdgeSwitchStats s) {
    final all = s.ports;
    final shown = all.where(_matchesFilter).toList();
    return [
      if (all.isNotEmpty) ...[
        const SizedBox(height: Sp.md),
        ExpandableSection(
          key: PageStorageKey('es-${widget.device.id}-map'),
          initiallyExpanded: true,
          header: Row(children: [
            Icon(LucideIcons.layoutGrid300, size: 14, color: AppColors.brand),
            const SizedBox(width: 6),
            Text(tl('خريطة المنافذ ({0}/{1})', [s.portsUp, all.length]),
                style: AppType.bodyBold()),
          ]),
          content: RepaintBoundary(child: _portMap(all)),
        ),
      ],
      const SizedBox(height: Sp.md),
      ExpandableSection(
        key: PageStorageKey('es-${widget.device.id}-ports'),
        initiallyExpanded: true,
        header: Row(children: [
          Icon(LucideIcons.network300, size: 14, color: AppColors.brand),
          const SizedBox(width: 6),
          Text(tl('تفاصيل المنافذ ({0})', [shown.length]), style: AppType.bodyBold()),
        ]),
        content: RepaintBoundary(child: _portsContent(all, shown)),
      ),
    ];
  }

  bool _matchesFilter(EdgeSwitchPort p) {
    if (_connectedOnly && !p.up) return false;
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return '${p.id} ${p.name ?? ''} ${p.description ?? ''}'
        .toLowerCase()
        .contains(q);
  }

  /// صفّ المنافذ كما تراه العين على اللوحة — مربّعٌ لكلّ منفذ بلونه.
  Widget _portMap(List<EdgeSwitchPort> ports) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final p in ports) _portTile(p),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        _mapLegend(AppColors.success, tl('يعمل')),
        const SizedBox(width: 10),
        _mapLegend(AppColors.textLow, tl('فارغ')),
        const SizedBox(width: 10),
        _mapLegend(AppColors.error, tl('مُعطَّل')),
        const SizedBox(width: 10),
        _mapLegend(AppColors.warning, 'PoE'),
      ]),
    ]);
  }

  Widget _portTile(EdgeSwitchPort p) {
    // ثلاث حالاتٍ لا اثنتان: «مُعطَّل إداريّاً» ليس «فارغاً». خلطهما
    // يجعل المشغّل يبحث عن كابلٍ مقطوعٍ بينما المنفذ مُغلَقٌ بأمر.
    final Color c;
    if (!p.enabled) {
      c = AppColors.error;
    } else if (!p.plugged) {
      c = AppColors.textLow;
    } else {
      c = p.poeActive ? AppColors.warning : AppColors.success;
    }
    return Container(
      width: 30,
      height: 26,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: c.withValues(alpha: 0.45)),
      ),
      child: Text(p.shortLabel, style: AppType.microBold(color: c)),
    );
  }

  Widget _mapLegend(Color c, String label) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: c.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(R.sm),
              border: Border.all(color: c),
            ),
          ),
          const SizedBox(width: 4),
          Text(label, style: AppType.micro(color: AppColors.textMid)),
        ],
      );

  Widget _portsContent(
      List<EdgeSwitchPort> all, List<EdgeSwitchPort> shown) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(
          child: SizedBox(
            height: 34,
            child: TextField(
              style: AppType.micro(),
              decoration: InputDecoration(
                isDense: true,
                hintText: tl('ابحث برقم المنفذ أو وصفه…'),
                hintStyle: AppType.micro(color: AppColors.textLow),
                prefixIcon:
                    Icon(LucideIcons.search300, size: 14, color: AppColors.textLow),
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(R.sm),
                  borderSide: BorderSide(color: AppColors.border),
                ),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
        ),
        const SizedBox(width: 8),
        FilterChip(
          label: Text(tl('الموصولة فقط'), style: AppType.micro()),
          selected: _connectedOnly,
          onSelected: (v) => setState(() => _connectedOnly = v),
          visualDensity: VisualDensity.compact,
        ),
      ]),
      const SizedBox(height: 8),
      if (shown.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(tl('لا منافذ مطابقة'),
              style: AppType.micro(color: AppColors.textLow)),
        )
      else
        DeskRows(children: [for (final p in shown) _portRow(p)]),
    ]);
  }

  Widget _portRow(EdgeSwitchPort p) {
    final on = p.up;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(children: [
        Container(
          width: 26,
          alignment: Alignment.center,
          child: Text(p.shortLabel,
              style: AppType.microBold(
                  color: on ? AppColors.success : AppColors.textLow)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              p.name?.isNotEmpty == true
                  ? p.name!
                  : (p.description ?? (on ? tl('موصول') : tl('غير موصول'))),
              style: AppType.micro(color: AppColors.textHi),
              overflow: TextOverflow.ellipsis,
            ),
            if (p.txBytes != null || p.rxBytes != null)
              Text(
                '▲ ${_fmtBytes(p.txBytes)}  ▼ ${_fmtBytes(p.rxBytes)}',
                style: AppType.micro(color: AppColors.textLow),
              ),
          ]),
        ),
        if (p.poeActive) ...[
          Icon(LucideIcons.zap300, size: 11, color: AppColors.warning),
          const SizedBox(width: 2),
          Text('${p.poeWatts!.toStringAsFixed(1)}W',
              style: AppType.microBold(color: AppColors.warning)),
          const SizedBox(width: 8),
        ],
        if ((p.errors ?? 0) > 0) ...[
          Icon(LucideIcons.triangleAlert300, size: 11, color: AppColors.error),
          const SizedBox(width: 2),
          Text('${p.errors}',
              style: AppType.microBold(color: AppColors.error)),
          const SizedBox(width: 8),
        ],
        // السرعة إلى اليسار كبقيّة الحقول — طلب المستخدم ٢٠٢٦-٠٩.
        Text(
          !p.enabled ? tl('مُعطَّل') : (p.speed == null ? '—' : _fmtSpeed(p.speed!)),
          style: AppType.microBold(
              color: !p.enabled
                  ? AppColors.error
                  : (on ? AppColors.textMid : AppColors.textLow)),
        ),
      ]),
    );
  }

  // ══════════════════════════════════════════════════════════════
  // تنسيق
  // ══════════════════════════════════════════════════════════════

  static String _fmtSpeed(int mbps) =>
      mbps >= 1000 ? '${(mbps / 1000).toStringAsFixed(0)}G' : '${mbps}M';

  static String _fmtRate(int bps) {
    if (bps <= 0) return '0';
    if (bps >= 1000000000) return '${(bps / 1e9).toStringAsFixed(1)}Gb';
    if (bps >= 1000000) return '${(bps / 1e6).toStringAsFixed(1)}Mb';
    if (bps >= 1000) return '${(bps / 1e3).toStringAsFixed(0)}Kb';
    return '$bps';
  }

  static String _fmtBytes(int? b) {
    if (b == null || b <= 0) return '0';
    const u = ['B', 'KB', 'MB', 'GB', 'TB'];
    var v = b.toDouble();
    var i = 0;
    while (v >= 1024 && i < u.length - 1) {
      v /= 1024;
      i++;
    }
    return '${v.toStringAsFixed(v >= 100 || i == 0 ? 0 : 1)}${u[i]}';
  }

  static String _clock(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
}

class _TrafficSample {
  const _TrafficSample({required this.at, required this.tx, required this.rx});
  final DateTime at;
  final int tx;
  final int rx;
}
