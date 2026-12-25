import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/mikrotik_air_scan.dart';
import '../../../api/mikrotik_binary_api.dart';
import '../../../api/network_devices_api.dart';
import '../../../api/ubnt_air_scan.dart';
import '../../../api/ubnt_api.dart' show UbntException;
import '../../../core/i18n/tl.dart';
import '../../../core/util/bidi.dart';
import '../../../core/util/error_text.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/fit_line.dart';
import '../../../models/air_scan.dart';
import '../../../models/network_device.dart';
import '../../../models/radio_band.dart';
import '../../../services/permissions_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../desktop/desk_widgets.dart';
import '../device_vitals.dart';
import '../radio_edit/radio_edit_screen.dart';
import 'air_scan_text.dart';
import 'spectrum_chart.dart' show tickStep;
import 'spectrum_text.dart';
import 'spectrum_widgets.dart';

/// «فحص الجوّ» — المرحلة الثانية من «تشابك التردّدات» (٢٠ ديسمبر؛ المالك: «فحص أفضل جنل قناه تردد فارغ بالجو للسكاتر»،
/// ثمّ «ابدي بالمرحله الثانيه»): راديو الوكيل نفسه يقيس ما حوله — كم ينشغل كلّ تردّد، وأيّ شبكاتٍ يراها — فتُقترح أهدأ
/// قناةٍ بالجوّ فعلاً، لا الفارغة من أجهزته وحدها.
///
/// الفحص الكامل يترك الراديو قناته نحو ٢٠ ثانية (المتّصلون عليه ينقطعون ثمّ يعودون): يُعرض حاله الآن ويُؤكَّد قبل البدء —
/// «المالك يُنبَّه ولا يُمنع». لا يكتب على الجهاز شيئاً ولا يغيّر تردّداً: «انقل للقناة» مرحلةٌ تالية بكلمته.
///
/// ميكروتك عبر الـAPI ([MikrotikAirScan]): يقيس انشغال التردّدات ويرى الشبكات — الصيغ التُقطت حيّةً من سكترَي المالك.
/// يوبيكويتي airOS 6 عبر SSH ([UbntAirScan]، ٢١ ديسمبر بعد تجربةٍ حيّة على PowerBeam له): يرى الشبكات وحدها على تردّدات
/// الجهاز كلّها — لا نسبة انشغال، فالاقتراح قنواتٌ خالية من الشبكات المرئيّة.
class AirScanScreen extends StatefulWidget {
  const AirScanScreen({super.key, required this.device, this.iface, this.avoid = const [], this.elsewhere = const []});

  final NetworkDevice device;

  /// الراديو المطلوب (من صفّه بشاشة التردّدات) — وإلّا أوّل راديو بثّ.
  final String? iface;

  /// نطاقات أجهزة الوكيل القريبة من هذا الجهاز (برجه، أو بلا منطقة): لا تُقترح قناةٌ تتراكب معها.
  final List<RadioBand> avoid;

  /// نطاقات أجهزته على أبراجٍ أخرى: تُقترح أخيراً بعلامتها.
  final List<RadioBand> elsewhere;

  /// هل يُفحص جوّ هذا الجهاز هنا؟ ميكروتك بطريقٍ يصل الـAPI (SNMP قراءةٌ فقط)، ويوبيكويتي بالـSSH — و[firmware] حين عُرف
  /// (من قراءة الجهاز) يستثني ما لم يُجرَّب: يُفحص airOS 6 على سلسلة M وحده ([UbntAirScan.supportedFirmware]).
  static bool supports(NetworkDevice d, {String? firmware}) {
    if (d.protocol == 'snmp' || d.protocol == 'telnet') return false;
    return switch (d.brand.toLowerCase()) {
      'mikrotik' => true,
      'ubnt' => (firmware ?? '').trim().isEmpty || UbntAirScan.supportedFirmware(firmware),
      _ => false,
    };
  }

  static bool _isUbnt(NetworkDevice d) => d.brand.toLowerCase() == 'ubnt';

  /// قراءة حال الراديوات وتشغيل الفحص — يُستبدلان في الاختبار.
  @visibleForTesting
  static Future<List<AirRadioState>> Function(NetworkDevice d) loadRadios = _loadRadios;
  @visibleForTesting
  static Future<AirScan> Function(NetworkDevice d, AirRadioState radio, bool background, void Function(AirScanStep, Duration) onStep) runScan =
      _runScan;

  static Future<List<AirRadioState>> _loadRadios(NetworkDevice d) async {
    final creds = await NetworkDevicesApi.getCredentials(d.id);
    if (_isUbnt(d)) return UbntAirScan.radios(ip: d.ip, port: d.apiPort ?? 22, creds: creds);
    return MikrotikAirScan.radios(ip: d.ip, protocol: d.protocol, apiPort: d.apiPort, creds: creds);
  }

  static Future<AirScan> _runScan(
      NetworkDevice d, AirRadioState radio, bool background, void Function(AirScanStep, Duration) onStep) async {
    final creds = await NetworkDevicesApi.getCredentials(d.id);
    if (_isUbnt(d)) return UbntAirScan.run(ip: d.ip, port: d.apiPort ?? 22, creds: creds, radio: radio, onStep: onStep);
    return MikrotikAirScan.run(
        ip: d.ip, protocol: d.protocol, apiPort: d.apiPort, creds: creds, radio: radio, background: background, onStep: onStep);
  }

  @override
  State<AirScanScreen> createState() => _AirScanScreenState();
}

class _AirScanScreenState extends State<AirScanScreen> {
  List<AirRadioState>? _radios;
  String? _loadError;
  String? _picked;

  bool _running = false;
  AirScanStep? _step;
  DateTime? _stepAt;
  Duration _stepLasts = Duration.zero;
  Timer? _tick;
  String? _runError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  AirRadioState? get _radio {
    final all = _radios;
    if (all == null || all.isEmpty) return null;
    return all.where((r) => r.name == _picked).firstOrNull ?? all.where((r) => r.isAp).firstOrNull ?? all.first;
  }

  String _errorText(Object e, String fallback) {
    if (e is MikrotikBinaryException) {
      // رسائل القارئ عربيّة تُعرض كما هي (طبقة lib/api لا تُترجم)؛ ورسالة الجهاز الإنجليزيّة تُنسب له
      return RegExp('[\\u0600-\\u06FF]').hasMatch(e.message) ? e.message : tl('رفض الجهاز الفحص: {0}', [iso(e.message)]);
    }
    if (e is UbntException) return e.message;
    return humanError(e, fallback: fallback);
  }

  Future<void> _load() async {
    final skip = DeviceVitals.skipReason(widget.device);
    if (skip != null) {
      setState(() {
        _radios = null;
        _loadError = skip;
      });
      return;
    }
    setState(() {
      _radios = null;
      _loadError = null;
    });
    try {
      final r = await AirScanScreen.loadRadios(widget.device);
      if (!mounted) return;
      setState(() {
        _radios = r;
        _picked ??= r.where((x) => x.name == widget.iface).firstOrNull?.name;
        if (r.isEmpty) _loadError = tl('لا راديو مفعّل على هذا الجهاز');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadError = _errorText(e, tl('تعذّرت قراءة حال الراديو')));
    }
  }

  /// يفتح «إعدادات الراديو» والتردّد المقترح مملوءٌ فيها؛ وبعد العودة يُقرأ حال الراديو من جديد (قد تكون قناته تغيّرت).
  Future<void> _openEdit(AirRadioState radio, int freq) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => RadioEditScreen(device: widget.device, iface: radio.name, suggestFreq: freq),
    ));
    if (mounted) unawaited(_load());
  }

  Future<void> _start({required bool background}) async {
    final radio = _radio;
    if (radio == null || _running) return;
    if (!Perms.has('devices.manage')) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tl('فحص الجوّ يحتاج صلاحيّة إدارة الأجهزة')),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    if (!background) {
      final ok = await showConfirmSheet(
        context,
        title: tl('فحص الجوّ'),
        subtitle: widget.device.name,
        message: airConfirmText(radio, link: widget.device.type == 'link'),
        confirmLabel: tl('افحص الآن'),
        icon: LucideIcons.radar300,
        tone: (radio.clients ?? 1) > 0 ? AppTone.warning : AppTone.brand,
      );
      if (ok != true || !mounted) return;
    }
    setState(() {
      _running = true;
      _runError = null;
      _step = null;
    });
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted && _running) setState(() {});
    });
    try {
      final scan = await AirScanScreen.runScan(widget.device, radio, background, (step, lasts) {
        if (!mounted) return;
        setState(() {
          _step = step;
          _stepAt = DateTime.now();
          _stepLasts = lasts;
        });
      });
      AirScanStore.instance.put(widget.device.id, scan);
    } catch (e) {
      _runError = _errorText(e, tl('تعذّر فحص الجوّ'));
    } finally {
      _tick?.cancel();
      _tick = null;
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        title: tl('فحص الجوّ'),
        subtitle: widget.device.name,
        mobile: AppBar(
          title: FitTitle(tl('فحص الجوّ')),
          backgroundColor: AppColors.appBar,
          foregroundColor: AppColors.textHi,
        ),
      ),
      body: ValueListenableBuilder<int>(
        valueListenable: AirScanStore.instance.changed,
        builder: (context, _, __) => _body(context),
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_loadError != null) {
      return SpectrumEmpty(
        icon: LucideIcons.radar300,
        title: widget.device.name,
        detail: _loadError!,
        action: OutlinedButton.icon(
          key: const ValueKey('air-retry'),
          onPressed: _load,
          icon: const Icon(LucideIcons.refreshCw300, size: 18),
          label: Text(tl('أعد المحاولة')),
        ),
      );
    }
    final radios = _radios;
    if (radios == null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: AppColors.brand)),
          const SizedBox(height: Sp.md),
          Text(tl('يقرأ حال الراديو…'), key: const ValueKey('air-loading'), style: AppType.body(color: AppColors.textMid)),
        ]),
      );
    }
    final radio = _radio!;
    final scan = AirScanStore.instance.of(widget.device.id, radio.name);
    return LayoutBuilder(builder: (context, box) {
      final side = math.max(Sp.md, (box.maxWidth - kSpectrumMaxWidth) / 2);
      return ListView(
        padding: EdgeInsets.fromLTRB(side, Sp.md, side, Inset.route(context)),
        children: [
          _RadioCard(
            device: widget.device,
            radios: radios,
            radio: radio,
            onPick: _running ? null : (name) => setState(() => _picked = name),
          ),
          const SizedBox(height: Sp.md),
          if (_running)
            _Progress(step: _step, since: _stepAt, lasts: _stepLasts)
          else
            _Actions(
              radio: radio,
              canManage: Perms.has('devices.manage'),
              error: _runError,
              onFull: () => _start(background: false),
              onLight: () => _start(background: true),
            ),
          if (scan != null) ...[
            const SizedBox(height: Sp.md),
            _Result(
              scan: scan,
              avoid: widget.avoid,
              elsewhere: widget.elsewhere,
              // «انقل للقناة» (المرحلة الثالثة): لراديو البثّ على جهازٍ يُعدَّل من هنا
              onMove: radio.isAp && RadioEditScreen.supports(widget.device) && !_running ? (p) => _openEdit(radio, p.band.controlMhz) : null,
            ),
          ],
          const SizedBox(height: Sp.md),
          Text(
            tl('النتيجة لحظة الفحص ومن مكان هذا الراديو — الجوّ يتبدّل، وما لا يغطّيه الفحص «لم يُفحص» لا «فارغ». الفحص لا يغيّر شيئاً في الجهاز.'),
            style: AppType.muted(),
          ),
        ],
      );
    });
  }
}

// ═══════════════════════════════ الراديو والأزرار ═══════════════════════════════

class _RadioCard extends StatelessWidget {
  const _RadioCard({required this.device, required this.radios, required this.radio, this.onPick});
  final NetworkDevice device;
  final List<AirRadioState> radios;
  final AirRadioState radio;
  final void Function(String name)? onPick;

  @override
  Widget build(BuildContext context) {
    final mode = radio.isAp ? tl('بثّ') : tl('محطّة');
    return SpectrumCard(
      key: const ValueKey('air-radio'),
      title: device.name,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (radios.length > 1) ...[
          Wrap(spacing: Sp.x6, runSpacing: Sp.x6, children: [
            for (final r in radios)
              ChoiceChip(
                key: ValueKey('air-radio-${r.name}'),
                label: Text(iso(r.name)),
                selected: r.name == radio.name,
                onSelected: onPick == null ? null : (_) => onPick!(r.name),
              ),
          ]),
          const SizedBox(height: Sp.sm),
        ],
        Text('${airBandText(radio)} · $mode',
            key: const ValueKey('air-radio-band'),
            style: AppType.rowValue(color: AppColors.textHi).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        if (radio.isAp) ...[
          const SizedBox(height: 3),
          Text(airClientsText(radio),
              key: const ValueKey('air-radio-clients'),
              style: AppType.body(color: (radio.clients ?? 0) > 0 ? AppTone.warning.onSoft : AppColors.textMid)),
        ],
        const SizedBox(height: 3),
        Text(airRadioCoverageText(radio), key: const ValueKey('air-radio-coverage'), style: AppType.body(color: AppColors.textMid)),
      ]),
    );
  }
}

class _Actions extends StatelessWidget {
  const _Actions({required this.radio, required this.canManage, required this.onFull, required this.onLight, this.error});
  final AirRadioState radio;
  final bool canManage;
  final VoidCallback onFull, onLight;
  final String? error;

  @override
  Widget build(BuildContext context) {
    if (!radio.isAp) {
      // محطّةٌ تفحص = وصلتها تنقطع، وقد يكون الوصول للجهاز عبرها
      return Text(tl('هذا الراديو محطّة: فحصه يقطع وصلته — افحص من راديو البثّ.'),
          key: const ValueKey('air-station'), style: AppType.body(color: AppColors.textMid));
    }
    final lock = canManage ? null : LucideIcons.lock300;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      if (error != null) ...[
        Text(error!, key: const ValueKey('air-error'), style: AppType.body(color: AppTone.danger.onSoft)),
        const SizedBox(height: Sp.sm),
      ],
      FilledButton.icon(
        key: const ValueKey('air-full'),
        onPressed: onFull,
        icon: Icon(lock ?? LucideIcons.radar300, size: 18),
        label: Text(tl('افحص الجوّ')),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
      ),
      const SizedBox(height: Sp.xs),
      Text(airFullHintText(radio), key: const ValueKey('air-full-hint'), style: AppType.micro(color: AppColors.textMid)),
      if (radio.backgroundOk) ...[
        const SizedBox(height: Sp.md),
        OutlinedButton.icon(
          key: const ValueKey('air-light'),
          onPressed: onLight,
          icon: Icon(lock ?? LucideIcons.scanSearch300, size: 18),
          label: Text(tl('فحص خفيف بلا ترك القناة')),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
        ),
        const SizedBox(height: Sp.xs),
        Text(tl('يرى الشبكات وحدها وأقلّ من الكامل، ولا يقيس الانشغال — فلا يقترح قناة.'),
            style: AppType.micro(color: AppColors.textMid)),
      ],
      if (!canManage) ...[
        const SizedBox(height: Sp.sm),
        Text(tl('فحص الجوّ يحتاج صلاحيّة إدارة الأجهزة'), key: const ValueKey('air-locked'), style: AppType.micro(color: AppColors.textMid)),
      ],
    ]);
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.step, required this.since, required this.lasts});
  final AirScanStep? step;
  final DateTime? since;
  final Duration lasts;

  @override
  Widget build(BuildContext context) {
    final total = math.max(1, lasts.inSeconds);
    final done = since == null ? 0 : DateTime.now().difference(since!).inSeconds.clamp(0, total);
    return SpectrumCard(
      key: const ValueKey('air-progress'),
      title: tl('يفحص الجوّ'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(R.pill),
          child: LinearProgressIndicator(
            value: step == null || step == AirScanStep.verify ? null : done / total,
            minHeight: 4,
            backgroundColor: AppColors.surfaceSunken,
            color: AppColors.brand,
          ),
        ),
        const SizedBox(height: Sp.x6),
        Text(step == null ? tl('يتّصل بالجهاز…') : airStepText(step!, done, total),
            key: const ValueKey('air-step'), style: AppType.body(color: AppColors.textMid)),
        const SizedBox(height: 2),
        Text(tl('أبقِ الشاشة مفتوحة حتى ينتهي.'), style: AppType.micro(color: AppColors.textLow)),
      ]),
    );
  }
}

// ═══════════════════════════════ النتيجة ═══════════════════════════════

class _Result extends StatelessWidget {
  const _Result({required this.scan, required this.avoid, required this.elsewhere, this.onMove});
  final AirScan scan;
  final List<RadioBand> avoid, elsewhere;

  /// «انقل للقناة» لاقتراحٍ — null حين لا يُعدَّل الجهاز من هنا.
  final void Function(AirPick pick)? onMove;

  @override
  Widget build(BuildContext context) {
    final own = scan.own;
    // يوبيكويتي: لا نسبة انشغال — حال القناة واقتراحها بالشبكات المرئيّة وحدها
    final nets = scan.byNetworks;
    final now = own == null ? null : scan.useOf(own);
    final onOwn = own == null ? const <AirNetwork>[] : scan.over(own);
    // بلا نسبةٍ تفاضل بين القنوات: نافذةٌ خالية رابعة تُعرض (البعيدة عن قناته والقريبة معاً)
    final picks = own == null ? const <AirPick>[] : scan.picksFor(own, avoid: avoid, elsewhere: elsewhere, max: nets ? 4 : 3);
    final ownSig = [for (final n in onOwn) if (n.signal != null) n.signal!];
    final ownStrongest = ownSig.isEmpty ? null : ownSig.reduce(math.max);
    const tab = [FontFeature.tabularFigures()];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      SpectrumCard(
        key: const ValueKey('air-now'),
        title: tl('قناتك الآن'),
        trailing: Text(airWhenText(scan, DateTime.now()), key: const ValueKey('air-when'), style: AppType.micro(color: AppColors.textLow)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          if (scan.backOnChannel == false) ...[
            Text(tl('الراديو لم يعد لقناته بعد الفحص — افتح الجهاز وتحقّق منه.'),
                key: const ValueKey('air-not-back'), style: AppType.bodyStrong(color: AppTone.danger.onSoft)),
            const SizedBox(height: Sp.sm),
          ],
          if (own == null)
            Text(tl('قناة الراديو لم تُقرأ — تُعرض الشبكات وحدها.'), style: AppType.body(color: AppColors.textMid))
          else ...[
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  if (nets) ...[
                    Text(airNeighborsText(onOwn.length, ownStrongest),
                        key: const ValueKey('air-now-use'),
                        style: AppType.bodyStrong(color: airNetTone(onOwn.length, ownStrongest).onSoft)),
                    const SizedBox(height: 2),
                    Text(tl('يوبيكويتي لا يقيس نسبة الانشغال — الحكم بالشبكات المرئيّة وحدها.'),
                        key: const ValueKey('air-now-basis'), style: AppType.body(color: AppColors.textMid)),
                  ] else ...[
                    Text(
                      now == null
                          ? (scan.background ? tl('الفحص الخفيف لا يقيس الانشغال') : tl('خارج ما غطّاه الفحص — انشغالها لم يُقَس'))
                          : airUseText(now.usePct, now.peakPct),
                      key: const ValueKey('air-now-use'),
                      style: AppType.bodyStrong(color: now == null ? AppColors.textMid : airTone(now.usePct).onSoft),
                    ),
                    const SizedBox(height: 2),
                    Text(airNeighborsText(onOwn.length, ownStrongest),
                        key: const ValueKey('air-now-neighbors'), style: AppType.body(color: AppColors.textMid)),
                  ],
                ]),
              ),
              const SizedBox(width: Sp.sm),
              Text(iso('${own.controlMhz} / ${own.widthMhz}'), style: AppType.rowValue(color: AppColors.textHi).copyWith(fontFeatures: tab)),
            ]),
          ],
        ]),
      ),
      if (own != null && !scan.background) ...[
        const SizedBox(height: Sp.md),
        SpectrumCard(
          key: const ValueKey('air-picks'),
          title: tl('أهدأ القنوات'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            if (picks.isEmpty)
              Text(
                nets
                    ? (scan.scanned.isEmpty
                        ? tl('قائمة تردّدات الجهاز لم تُقرأ — لا اقتراح قناة.')
                        : tl('لا قناة أخرى خالية من الشبكات المرئيّة ضمن تردّدات الجهاز وخارج أجهزتك القريبة.'))
                    : tl('لا قناة أخرى قيست كاملةً خارج أجهزتك القريبة — وسّع قائمة مسح الجهاز ليغطّي الفحص أكثر.'),
                key: const ValueKey('air-picks-none'),
                style: AppType.body(color: AppColors.textMid),
              )
            else
              SpectrumRows([
                for (final p in picks)
                  _PickRow(
                    pick: p,
                    better: p.usePct == null
                        ? airBetterByNetworks(p, onOwn.length, ownStrongest)
                        : (now == null ? null : p.usePct! < now.usePct),
                    onMove: onMove == null ? null : () => onMove!(p),
                  ),
              ]),
            if (nets) ...[
              const SizedBox(height: Sp.sm),
              Text(tl('الترتيب بالشبكات المرئيّة وحدها: ما لا يسمعه الراديو (قنوات العرض 5 و10، وغير الواي فاي) لا يظهر له.'),
                  key: const ValueKey('air-picks-basis'), style: AppType.micro(color: AppColors.textLow)),
            ],
          ]),
        ),
      ],
      if (scan.usage.isNotEmpty) ...[
        const SizedBox(height: Sp.md),
        SpectrumCard(
          key: const ValueKey('air-usage'),
          title: tl('انشغال التردّدات'),
          child: AirUsageChart(key: const ValueKey('air-usage-chart'), scan: scan, picks: picks),
        ),
      ],
      const SizedBox(height: Sp.md),
      _Networks(scan: scan),
    ]);
  }
}

class _PickRow extends StatelessWidget {
  const _PickRow({required this.pick, this.better, this.onMove});
  final AirPick pick;
  final VoidCallback? onMove;

  /// أهدأ من قناته الحاليّة؟ null حين لم تُقَس قناته.
  final bool? better;

  @override
  Widget build(BuildContext context) {
    // مقيسة الانشغال: النسبة عنواناً والشبكات ملاحظة؛ وبلا قياس (يوبيكويتي): الشبكات المرئيّة هي العنوان
    final use = pick.usePct;
    final tone = use == null ? airNetTone(pick.neighbors, pick.strongest) : airTone(use);
    final notes = <String>[
      if (use != null) airNeighborsText(pick.neighbors, pick.strongest),
      if (pick.window != null) airWindowText(pick.window!),
      pick.usedElsewhere ? tl('مستعملة ببرجٍ آخر عندك') : tl('فارغة من أجهزتك'),
      if (better == false) tl('ليست أهدأ من قناتك'),
    ];
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Container(width: 8, height: 8, decoration: BoxDecoration(color: tone.fill, shape: BoxShape.circle)),
      ),
      const SizedBox(width: Sp.sm),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(use == null ? airNeighborsText(pick.neighbors, pick.strongest) : airUseText(use, pick.peakPct ?? use),
              style: AppType.bodyStrong(color: tone.onSoft)),
          const SizedBox(height: 2),
          // كلّ ملاحظةٍ قطعة: على الشاشة الضيّقة تنزل كاملةً لسطرٍ تالٍ، لا تنكسر وسط جملتها
          Wrap(spacing: Sp.md, runSpacing: 2, children: [for (final n in notes) Text(n, style: AppType.body(color: AppColors.textMid))]),
          if (onMove != null)
            InkWell(
              key: ValueKey('air-move-${pick.band.controlMhz}'),
              onTap: onMove,
              borderRadius: BorderRadius.circular(R.sm),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Sp.x6),
                child: Wrap(spacing: Sp.x6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Icon(LucideIcons.moveHorizontal300, size: 15, color: AppColors.brand),
                  Text(tl('انقل للقناة'), style: AppType.microBold(color: AppColors.brand)),
                ]),
              ),
            ),
        ]),
      ),
      const SizedBox(width: Sp.sm),
      Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
        Text(iso('${pick.band.controlMhz} / ${pick.band.widthMhz}'),
            style: AppType.rowValue(color: AppColors.textHi).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        Text(rangeText(pick.band), style: AppType.micro(color: AppColors.textLow).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
      ]),
    ]);
  }
}

class _Networks extends StatefulWidget {
  const _Networks({required this.scan});
  final AirScan scan;

  @override
  State<_Networks> createState() => _NetworksState();
}

class _NetworksState extends State<_Networks> {
  /// الأقوى أوّلاً — وما بعد هذا العدد خلف «اعرض الكلّ».
  static const _first = 8;
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final nets = widget.scan.networks;
    final shown = _all ? nets : nets.take(_first).toList();
    const tab = [FontFeature.tabularFigures()];
    return SpectrumCard(
      key: const ValueKey('air-networks'),
      title: tl('الشبكات المرئيّة ({0})', [nets.length]),
      child: nets.isEmpty
          ? Text(tl('لم يرَ الراديو شبكةً ضمن ما غطّاه الفحص.'), style: AppType.body(color: AppColors.textMid))
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              SpectrumRows([
                for (final n in shown)
                  Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                        Text(airSsidText(n), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyStrong(color: AppColors.textHi)),
                        const SizedBox(height: 2),
                        Text(
                          n.band == null ? (n.channel.isEmpty ? tl('قناتها لم تُقرأ') : iso(n.channel)) : iso('${n.band!.controlMhz} / ${n.band!.widthMhz}'),
                          style: AppType.micro(color: AppColors.textMid).copyWith(fontFeatures: tab),
                        ),
                      ]),
                    ),
                    const SizedBox(width: Sp.sm),
                    Text(n.signal == null ? '—' : iso(signedText(n.signal!)),
                        style: AppType.rowValue(color: n.signal == null ? AppColors.textLow : _signalTone(n.signal!)).copyWith(fontFeatures: tab)),
                  ]),
              ]),
              if (nets.length > _first) ...[
                const SizedBox(height: Sp.sm),
                TextButton(
                  key: const ValueKey('air-networks-more'),
                  onPressed: () => setState(() => _all = !_all),
                  child: Text(_all ? tl('اعرض الأقوى وحدها') : tl('اعرض الكلّ ({0})', [nets.length])),
                ),
              ],
            ]),
    );
  }

  /// شبكةٌ قويّة قربك أخطر: من −65 فأقوى أحمر، ومن −75 كهرمانيّ.
  static Color _signalTone(int dbm) => dbm >= -65 ? AppTone.danger.onSoft : (dbm >= -75 ? AppTone.warning.onSoft : AppColors.textMid);
}

// ═══════════════════════════════ رسم الانشغال ═══════════════════════════════

/// عمودٌ لكلّ تردّدٍ قيس: ارتفاعه متوسّط الانشغال ولونه درجته، وخطٌّ فوقه للذروة؛ وتحت المحور قناة الراديو الآن والمقترحة.
/// المحور من اليسار (الأدنى تردّداً) كشريط الطيف — لا يقلبه اتّجاه الواجهة.
class AirUsageChart extends StatelessWidget {
  const AirUsageChart({super.key, required this.scan, this.picks = const []});
  final AirScan scan;
  final List<AirPick> picks;

  static const _plotH = 84.0;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final axisH = scaler.scale(14) + 8;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      LayoutBuilder(
        builder: (context, c) => Semantics(
          label: tl('انشغال التردّدات'),
          child: CustomPaint(
            size: Size(c.maxWidth, _plotH + 10 + axisH),
            painter: _UsagePainter(scan: scan, picks: picks, plotH: _plotH, scaler: scaler),
          ),
        ),
      ),
      const SizedBox(height: Sp.xs),
      Wrap(spacing: Sp.md, runSpacing: 2, children: [
        _legend(AppColors.textHi, tl('قناتك')),
        if (picks.isNotEmpty) _legend(AppTone.success.fill, tl('المقترحة')),
        Text(tl('العمود متوسّط الانشغال، والخطّ فوقه ذروته'), style: AppType.micro(color: AppColors.textLow)),
      ]),
    ]);
  }

  static Widget _legend(Color color, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 12, height: 4, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(R.pill))),
        const SizedBox(width: 4),
        Text(label, style: AppType.micro(color: AppColors.textMid)),
      ]);
}

class _UsagePainter extends CustomPainter {
  _UsagePainter({required this.scan, required this.picks, required this.plotH, required this.scaler});
  final AirScan scan;
  final List<AirPick> picks;
  final double plotH;
  final TextScaler scaler;

  @override
  void paint(Canvas canvas, Size size) {
    final usage = scan.usage;
    if (usage.isEmpty || size.width <= 0) return;
    final lo = usage.first.freqMhz - 10.0;
    final hi = usage.last.freqMhz + 10.0;
    final scale = size.width / (hi - lo);
    double x(double mhz) => ((mhz - lo) * scale).clamp(0, size.width).toDouble();
    final axisY = plotH + 1;
    final line = Paint()
      ..color = AppColors.border
      ..strokeWidth = 1;
    // خطّا 50٪ و100٪ خافتان — مرجعٌ للعين
    for (final pct in const [50, 100]) {
      final y = plotH - plotH * pct / 100;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), Paint()..color = AppColors.divider);
    }
    canvas.drawLine(Offset(0, axisY), Offset(size.width, axisY), line);
    final step = usage.length > 1 ? (usage[1].freqMhz - usage.first.freqMhz).abs().clamp(1, 40).toDouble() : 5.0;
    final barW = math.max(2.0, step * scale - 1);
    for (final u in usage) {
      final tone = airTone(u.avgPct);
      final cx = x(u.freqMhz.toDouble());
      final h = math.max(1.5, plotH * u.avgPct / 100);
      canvas.drawRect(Rect.fromLTWH(cx - barW / 2, plotH - h, barW, h), Paint()..color = tone.fill);
      if (u.peakPct > u.avgPct + 1) {
        final py = plotH - plotH * u.peakPct / 100;
        canvas.drawLine(Offset(cx - barW / 2, py), Offset(cx + barW / 2, py), Paint()
          ..color = tone.softBorder
          ..strokeWidth = 1.5);
      }
    }
    // تحت المحور: قناة الراديو الآن (بلون النصّ) والمقترحة (أخضر) — لونان لا يلتبسان
    void mark(RadioBand b, Color color, double dy) {
      final r = RRect.fromLTRBR(x(b.lowMhz), axisY + dy, math.max(x(b.highMhz), x(b.lowMhz) + 3), axisY + dy + 4, const Radius.circular(2));
      canvas.drawRRect(r, Paint()..color = color);
    }

    final own = scan.own;
    if (own != null) mark(own, AppColors.textHi, 3);
    for (final p in picks) {
      mark(p.band, AppTone.success.fill, 3);
    }
    final style = AppType.micro(color: AppColors.textLow).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    final tick = tickStep(scale);
    var last = double.negativeInfinity;
    for (var f = (lo / tick).ceil() * tick; f <= hi; f += tick) {
      final t = TextPainter(text: TextSpan(text: '${f.round()}', style: style), textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 1)
        ..layout();
      final left = (x(f) - t.width / 2).clamp(0, math.max(0, size.width - t.width)).toDouble();
      if (left < last + 8) continue;
      t.paint(canvas, Offset(left, axisY + 9));
      last = left + t.width;
    }
  }

  @override
  bool shouldRepaint(_UsagePainter old) => true;
}
