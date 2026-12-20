import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/network_devices_api.dart';
import '../../../api/olt_profile.dart';
import '../../../api/tower_api.dart';
import '../../../core/i18n/tl.dart';
import '../../../core/util/bidi.dart';
import '../../../core/util/error_text.dart';
import '../../../core/widgets/fit_line.dart';
import '../../../models/device_region.dart';
import '../../../models/network_device.dart';
import '../../../models/radio_band.dart';
import '../../../models/tower_layout.dart';
import '../../../services/deep_probe_scheduler.dart';
import '../../../services/device_stats_cache.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../desktop/desk_widgets.dart';
import '../device_row_metrics.dart';
import '../device_vitals.dart';
import '../tower/tower_logic.dart' show ShapeSource, TowerShapes;
import '../widgets/_grade.dart';
import '../widgets/device_groups_view.dart' show kDeviceRowReadingTtl;
import 'spectrum_chart.dart';
import 'spectrum_logic.dart';
import 'spectrum_text.dart';

/// «تشابك التردّدات» — المرحلة الأولى (٢٠ ديسمبر؛ المالك: «أهمّ شي فحص التشباك الترددي للسكاتر… وفحص أفضل قناة تردد
/// فارغ»، ثمّ «ابدي بالمرحلة الأولى»): تردّدات أجهزة الوكيل اللاسلكيّة على خريطةٍ واحدة — أيّها يتراكب، وأين الفراغ بينها،
/// وإلى أين يُنقل المتشابك.
///
/// قراءةٌ فقط: الأرقام من آخر قراءةٍ لكلّ جهاز ([DeviceStatsCache])، وما لم يُقرأ راديوه يُقرأ هنا بالقراءة الخفيفة نفسها
/// ([DeviceVitals.fetch] ‏radio — أمران صغيران لميكروتك) عبر مجدول القسم. لا أمر يُغيّر جهازاً، ولا فحص للجوّ: «فارغة»
/// تعني فارغةً من أجهزة الوكيل المقروءة (والنصّ يقول ذلك).
class SpectrumScreen extends StatefulWidget {
  const SpectrumScreen({super.key, required this.devices, this.regions = const [], this.onOpenDevice});

  /// أجهزة الصفحة المفتوحة (كـ«عرض البرج»).
  final List<NetworkDevice> devices;
  final List<DeviceRegion> regions;
  final void Function(NetworkDevice device)? onOpenDevice;

  /// مهلة قراءة الجهاز الواحد هنا — دون مهلة المجدول، فلا يبقى «يقرأ…» معلّقاً بعد أن يتركه.
  static const readTimeout = Duration(seconds: 22);

  /// يجلب ترتيب الأبراج (الاتّجاهات المثبّتة وأزواج «الترابط») — يُستبدل في الاختبار.
  @visibleForTesting
  static Future<TowerLayouts> Function() loadLayouts = _loadLayouts;

  static Future<TowerLayouts> _loadLayouts() async => (await TowerApi.load()).layouts;

  /// يقرأ راديوات جهازٍ بالقراءة الخفيفة (كلّ راديوه — [DeviceVitals.fetch] ‏radio) — يُستبدل في الاختبار.
  @visibleForTesting
  static Future<ProbeResult> Function(NetworkDevice device) readDevice = _readDevice;

  static Future<ProbeResult> _readDevice(NetworkDevice d) => DeviceVitals.fetch(d, radio: true);

  /// علاماتٌ لها راديو يُقرأ تردّده.
  static const radioBrands = {'mikrotik', 'ubnt', 'mimosa', 'ruijie'};

  /// هل يدخل الجهاز الخريطة؟ ([last] آخر قراءةٍ له إن وُجدت.)
  ///
  /// - [SpectrumCandidacy.yes]: علامةٌ لاسلكيّة ليست أولتاً، و(قراءته تقول إنّ له راديو، أو نوعه سكتر/لنك، أو **موديله**
  ///   راديو). النوع المكتوب لا يكفي وحده للنفي: الـBaseBox عند المالك مسجَّلة «راوتر» وهي سكاتر — كـ«عرض البرج»
  ///   ([TowerShapes.detect]) الموديل أوّلاً.
  /// - [SpectrumCandidacy.maybe]: راوتر/«أخرى» لا يقول موديله شيئاً ولم يُقرأ بعد ⇒ يُقرأ بهدوء ويدخل إن وُجد له راديو؛ لا
  ///   يُذكر في «خارج الحساب» ما لم يثبت له راديو (راوتر سلكيّ ليس «راديو لم يُقرأ»).
  /// - [SpectrumCandidacy.no]: علامةٌ بلا راديو يُقرأ، أولت، سويج، موديلٌ سلكيّ (CCR · CRS)، أو قُرئ ولا راديو له.
  static SpectrumCandidacy candidacy(NetworkDevice d, DeviceDetail? last) {
    if (!radioBrands.contains(d.brand.toLowerCase()) || OltProfile.fromDevice(d).opensOltPanel) return SpectrumCandidacy.no;
    if (last != null && (last.radios.isNotEmpty || last.glance.hasRadio == true)) return SpectrumCandidacy.yes;
    final type = d.type.toLowerCase();
    if (const {'sector', 'ap', 'link'}.contains(type)) return SpectrumCandidacy.yes;
    final shape = TowerShapes.detect(d);
    if (shape.source == ShapeSource.model) {
      const radio = {TowerShape.sector, TowerShape.dish, TowerShape.panel, TowerShape.omni};
      return radio.contains(shape.shape) ? SpectrumCandidacy.yes : SpectrumCandidacy.no;
    }
    if (type == 'switch' || (last != null && last.glance.hasRadio == false)) return SpectrumCandidacy.no;
    return SpectrumCandidacy.maybe;
  }

  @override
  State<SpectrumScreen> createState() => _SpectrumScreenState();
}

/// هل للجهاز راديو يدخل خريطة التردّدات؟ ([SpectrumScreen.candidacy])
enum SpectrumCandidacy { no, maybe, yes }

class _SpectrumScreenState extends State<SpectrumScreen> {
  /// من قد يدخل الخريطة (قطعاً أو ربّما — [SpectrumScreen.candidacy]) لحظة الفتح.
  late final List<NetworkDevice> _wireless;
  late final Map<int, DeviceRegion> _regionById = {for (final r in widget.regions) r.id: r};

  /// سبب عدم القراءة (غير متّصل، بلا بيانات دخول، خارج شبكتك…) — من [DeviceVitals.skipReason] لحظة الفتح.
  final Map<int, String> _skipped = {};
  final Set<int> _reading = {};
  final Map<int, String> _failed = {};
  final Map<int, Object> _owners = {};
  int _asked = 0;
  SpectrumSiteHints _hints = SpectrumSiteHints.none;
  bool _showMinor = false;

  @override
  void initState() {
    super.initState();
    _wireless = [
      for (final d in widget.devices)
        if (SpectrumScreen.candidacy(d, _detailOf(d)) != SpectrumCandidacy.no) d
    ];
    _loadHints();
    _readMissing(force: false);
  }

  @override
  void dispose() {
    for (final o in _owners.values) {
      DeepProbeScheduler.instance.cancel(o);
    }
    super.dispose();
  }

  DeviceDetail? _detailOf(NetworkDevice d) {
    final r = DeviceStatsCache.instance.listDetailOf(d.id, kDeviceRowReadingTtl);
    final x = r?.detail;
    return x is DeviceDetail ? x : null;
  }

  Future<void> _loadHints() async {
    try {
      final l = await SpectrumScreen.loadLayouts();
      if (!mounted) return;
      setState(() {
        _hints = SpectrumSiteHints(
          fixedAzimuth: {
            for (final p in l.placements.values)
              if (p.fixed && p.azimuth != null) p.deviceId: p.azimuth!,
          },
          linked: {
            for (final k in l.links)
              if (!k.isFiber) SpectrumSiteHints.pairKey(k.aDeviceId, k.bDeviceId),
          },
        );
      });
    } catch (_) {/* بلا ترتيب الأبراج: الحساب بلا استثناءاته */}
  }

  /// يقرأ ما لا راديو مقروءاً له ([force]: الكلّ من جديد). الاعتمادات بطلبٍ واحد ثمّ جهازاً جهازاً بمجدول القسم.
  Future<void> _readMissing({required bool force}) async {
    final todo = <NetworkDevice>[];
    _skipped.clear();
    if (force) _failed.clear();
    for (final d in _wireless) {
      final why = DeviceVitals.skipReason(d);
      if (why != null) {
        _skipped[d.id] = why;
        continue;
      }
      if (_reading.contains(d.id)) continue;
      // مقروءٌ راديوه كاملاً ⇒ لا يُعاد؛ والناقص (قراءة القائمة سألت واجهات البثّ وحدها) يُقرأ كاملاً
      final det = _detailOf(d);
      final complete = det != null && det.radios.isNotEmpty && !det.radiosPartial;
      if (!force && (complete || _failed.containsKey(d.id))) continue;
      todo.add(d);
    }
    if (todo.isEmpty) {
      if (mounted) setState(() {});
      return;
    }
    setState(() {
      _asked = todo.length;
      _reading.addAll(todo.map((d) => d.id));
    });
    try {
      await NetworkDevicesApi.prefetchCredentials(todo.map((d) => d.id));
    } catch (_) {/* كلٌّ يسأل وحده كما كان */}
    if (!mounted) return;
    for (final d in todo) {
      // قراءةٌ ينتظرها المستخدم أمامه ⇒ تتقدّم على تجديدات القائمة خلفها
      DeepProbeScheduler.instance.submit(_owners[d.id] ??= Object(), () => _read(d), first: true);
    }
  }

  Future<void> _read(NetworkDevice d) async {
    try {
      final r = await SpectrumScreen.readDevice(d).timeout(SpectrumScreen.readTimeout);
      if (r.raw != null) DeviceStatsCache.instance.putRaw(d.id, r.raw!, detailed: false);
      DeviceStatsCache.instance.putSample(d.id, r.counters);
      DeviceStatsCache.instance.putLight(d.id, r.detail);
      _failed.remove(d.id);
    } on TimeoutException {
      _failed[d.id] = tl('لم يُجب في المهلة');
    } catch (e) {
      _failed[d.id] = humanError(e, fallback: tl('تعذّرت قراءته'));
    } finally {
      _reading.remove(d.id);
      if (mounted) setState(() {});
    }
  }

  List<SpectrumRadio> _radios() {
    final out = <SpectrumRadio>[];
    for (final d in _wireless) {
      final det = _detailOf(d);
      if (det == null || det.radios.isEmpty) continue;
      final aps = det.radios.where((r) => r.isAp == true).length;
      final sig = aps == 1 ? DeviceRowMetrics.of(det).signal : null;
      for (final r in det.radios) {
        out.add(SpectrumRadio(
          device: d,
          radio: r,
          site: d.regionId ?? 0,
          avgSignal: r.isAp == true ? sig : null,
          multi: det.radios.length > 1,
        ));
      }
    }
    return out;
  }

  String? _regionName(int site) => _regionById[site]?.name;

  @override
  Widget build(BuildContext context) {
    final busy = _reading.isNotEmpty;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        // الحاسبة ترسم رأسها بالعنوان نفسه وزرّ الإعادة
        title: tl('تشابك التردّدات'),
        mobile: AppBar(
          title: FitTitle(tl('تشابك التردّدات')),
          backgroundColor: AppColors.appBar,
          foregroundColor: AppColors.textHi,
          actions: [
            IconButton(
              key: const ValueKey('spectrum-refresh'),
              tooltip: tl('أعد القراءة'),
              onPressed: busy || _wireless.isEmpty ? null : () => _readMissing(force: true),
              icon: const Icon(LucideIcons.refreshCw300, size: 20),
            ),
          ],
        ),
      ),
      body: ValueListenableBuilder<({int id, int seq})>(
        valueListenable: DeviceStatsCache.instance.updated,
        builder: (context, _, __) => _body(context),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final report = analyzeSpectrum(_radios(), hints: _hints);
    final seen = {
      for (final r in [...report.radios, ...report.noBand]) r.id
    };
    final unread = <({NetworkDevice device, String why, bool reading})>[
      for (final d in _wireless)
        // «ربّما» (راوتر لم يثبت له راديو) لا يُذكر — يدخل الخريطة إن وجدت قراءته راديو
        if (!seen.contains(d.id) && SpectrumScreen.candidacy(d, _detailOf(d)) == SpectrumCandidacy.yes)
          (
            device: d,
            why: _reading.contains(d.id)
                ? tl('يُقرأ الآن…')
                : (_skipped[d.id] ?? _failed[d.id] ?? (_detailOf(d) == null ? tl('لم يُقرأ بعد') : tl('لا راديو مقروء عليه'))),
            reading: _reading.contains(d.id),
          ),
    ];
    if (report.radios.isEmpty && report.noBand.isEmpty && unread.isEmpty && _reading.isEmpty) {
      return _Empty(
        icon: LucideIcons.audioWaveform300,
        title: tl('لا أجهزة لاسلكيّة في قائمتك'),
        detail: tl('تظهر هنا السكترات واللنكات (ميكروتك، يوبيكويتي، ميموزا) بتردّداتها حين تُضاف ببيانات دخولها.'),
      );
    }
    final pressing = report.pressing.toList();
    final minor = [
      for (final c in report.conflicts)
        if (!pressing.contains(c)) c
    ];
    final families = [
      for (final f in RadioFamily.values)
        if (report.radios.any((r) => r.band.family == f)) f
    ];

    // على المساحة العريضة (الحاسبة، اللوحيّ) عمودٌ بعرضٍ مقروء في الوسط — لا بطاقاتٌ ممطوطة بعرض النافذة
    return LayoutBuilder(builder: (context, box) {
      final side = math.max(Sp.md, (box.maxWidth - kSpectrumMaxWidth) / 2);
      return ListView(
        padding: EdgeInsets.fromLTRB(side, Sp.md, side, Inset.route(context)),
        children: [
          _Summary(report: report, unread: unread.length + report.noBand.length, reading: _reading.length, asked: _asked),
          for (final f in families) ...[
            const SizedBox(height: Sp.md),
            _Card(
              title: switch (f) { RadioFamily.g24 => iso('2.4 GHz'), RadioFamily.g5 => iso('5 GHz'), RadioFamily.g60 => iso('60 GHz') },
              trailing: _Legend(report: report, family: f),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SpectrumOverview(
                  key: ValueKey('spectrum-chart-${f.name}'),
                  radios: [
                    for (final r in report.radios)
                      if (r.band.family == f) r
                  ],
                  report: report,
                ),
                if ((report.gaps[f] ?? const []).isNotEmpty) ...[
                  const SizedBox(height: Sp.sm),
                  _Gaps(gaps: report.gaps[f]!),
                ],
              ]),
            ),
          ],
          if (pressing.isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            _Card(
              key: const ValueKey('spectrum-conflicts'),
              title: tl('التشابك'),
              // كلّ مجموعةٍ متشابكة مكبَّرةً: من يغطّي من، ثمّ أزواجها بسببها ومكانها
              child: _Rows([
                for (final g in conflictClusters(report))
                  Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                    SpectrumCloseUp(radios: g.radios, report: report),
                    for (final c in g.conflicts) ...[
                      const SizedBox(height: Sp.sm),
                      _ConflictRow(conflict: c, regionName: _regionName, bands: false),
                    ],
                  ]),
              ]),
            ),
          ],
          if (report.moves.isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            _Card(
              key: const ValueKey('spectrum-moves'),
              title: tl('اقتراح القنوات'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _Rows([for (final m in report.moves) _MoveRow(move: m)]),
                const SizedBox(height: Sp.sm),
                Text(
                  tl('اقتراحٌ من تردّدات أجهزتك المقروءة وحدها — تأكّد أنّ القناة مسموحةٌ على الجهاز وأنّ الجوّ حوله فارغ، '
                      'وانقل خارج وقت الذروة: المشتركون ينقطعون لحظة التبديل.'),
                  style: AppType.muted(),
                ),
              ]),
            ),
          ],
          if (report.findings.isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            _Card(
              key: const ValueKey('spectrum-findings'),
              title: tl('قنواتٌ تستحقّ النظر'),
              child: _Rows([for (final f in report.findings) _FindingRow(finding: f)]),
            ),
          ],
          if (minor.isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            _Card(
              key: const ValueKey('spectrum-minor'),
              title: tl('تلاصقٌ وتشابكٌ بين الأبراج ({0})', [minor.length]),
              onTitleTap: () => setState(() => _showMinor = !_showMinor),
              trailing: Icon(_showMinor ? LucideIcons.chevronUp300 : LucideIcons.chevronDown300, size: 18, color: AppColors.textLow),
              child: _showMinor
                  ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text(
                        tl('قناتان متلاصقتان على برجٍ واحد قد يشوّش كلٌّ على جاره، وتشابكُ برجين مختلفين يضرّ إن كانا متقابلين.'),
                        style: AppType.muted(),
                      ),
                      const SizedBox(height: Sp.sm),
                      _Rows([for (final c in minor) _ConflictRow(conflict: c, regionName: _regionName)]),
                    ])
                  : null,
            ),
          ],
          if (report.radios.isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            _Card(
              key: const ValueKey('spectrum-radios'),
              title: tl('الراديوات بترتيب التردّد'),
              child: _Rows([
                for (final r in report.radios)
                  _RadioRow(
                    radio: r,
                    conflicted: report.isConflicted(r),
                    regionName: _regionName(r.site),
                    onTap: widget.onOpenDevice == null ? null : () => widget.onOpenDevice!(r.device),
                  ),
              ]),
            ),
          ],
          if (unread.isNotEmpty || report.noBand.isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            _Card(
              key: const ValueKey('spectrum-unread'),
              title: tl('خارج الحساب'),
              child: _Rows([
                for (final r in report.noBand)
                  _PlainRow(
                    name: r.label,
                    detail: r.radio.shownFreq == null ? tl('تردّده لم يُقرأ') : tl('{0} — عرض القناة لم يُقرأ', [freqText(r.radio.shownFreq!)]),
                    onTap: widget.onOpenDevice == null ? null : () => widget.onOpenDevice!(r.device),
                  ),
                for (final u in unread)
                  _PlainRow(
                    name: u.device.name,
                    detail: u.why,
                    busy: u.reading,
                    onTap: widget.onOpenDevice == null ? null : () => widget.onOpenDevice!(u.device),
                  ),
              ]),
            ),
          ],
          const SizedBox(height: Sp.md),
          Text(
            tl('الحساب من تردّدات أجهزتك المقروءة وحدها. «فارغة» تعني فارغةً من أجهزتك — لا أنّ الجوّ فارغ.'),
            style: AppType.muted(),
          ),
        ],
      );
    });
  }
}

/// أعرض ما يمتدّ إليه عمود الشاشة.
const kSpectrumMaxWidth = 760.0;

// ═══════════════════════════════ القطع ═══════════════════════════════

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.title, required this.detail});
  final IconData icon;
  final String title, detail;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(Sp.xxl),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 36, color: AppColors.textLow),
            const SizedBox(height: Sp.md),
            Text(title, textAlign: TextAlign.center, style: AppType.cardTitle()),
            const SizedBox(height: Sp.x6),
            Text(detail, textAlign: TextAlign.center, style: AppType.body(color: AppColors.textMid)),
          ]),
        ),
      );
}

class _Card extends StatelessWidget {
  const _Card({super.key, required this.title, this.child, this.trailing, this.onTitleTap});
  final String title;
  final Widget? child;
  final Widget? trailing;
  final VoidCallback? onTitleTap;

  @override
  Widget build(BuildContext context) {
    final head = Row(children: [
      Expanded(child: Text(title, style: AppType.labelBold(color: AppColors.textMid))),
      if (trailing != null) ...[const SizedBox(width: Sp.sm), trailing!],
    ]);
    return Container(
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      padding: const EdgeInsets.all(Sp.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (onTitleTap == null)
          head
        else
          InkWell(onTap: onTitleTap, borderRadius: BorderRadius.circular(R.sm), child: Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: head)),
        if (child != null) ...[const SizedBox(height: Sp.md), child!],
      ]),
    );
  }
}

/// صفوفٌ يفصلها خطّ.
class _Rows extends StatelessWidget {
  const _Rows(this.rows);
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) Divider(height: Sp.md * 2 - 1, thickness: 1, color: AppColors.divider),
          rows[i],
        ],
      ]);
}

class _Summary extends StatelessWidget {
  const _Summary({required this.report, required this.unread, required this.reading, required this.asked});
  final SpectrumReport report;
  final int unread, reading, asked;

  @override
  Widget build(BuildContext context) {
    final n = conflictedDevices(report);
    final sure = report.pressing.any((c) => c.certain);
    final tone = report.radios.isEmpty ? AppTone.neutral : (n == 0 ? AppTone.success : (sure ? AppTone.danger : AppTone.warning));
    final icon = report.radios.isEmpty ? LucideIcons.audioWaveform300 : (n == 0 ? LucideIcons.circleCheck300 : LucideIcons.triangleAlert300);
    return Container(
      key: const ValueKey('spectrum-summary'),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: AppColors.border),
      )),
      padding: const EdgeInsets.all(Sp.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 20, color: tone.fill)),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(spectrumHeadline(report), key: const ValueKey('spectrum-headline'), style: AppType.cardTitle(color: AppColors.textHi)),
              const SizedBox(height: 3),
              Text(spectrumSubline(report, unread: unread), style: AppType.body(color: AppColors.textMid)),
            ]),
          ),
        ]),
        if (reading > 0) ...[
          const SizedBox(height: Sp.md),
          ClipRRect(
            borderRadius: BorderRadius.circular(R.pill),
            child: LinearProgressIndicator(
              value: asked <= 0 ? null : ((asked - reading) / asked).clamp(0.0, 1.0),
              minHeight: 4,
              backgroundColor: AppColors.surfaceSunken,
              color: AppColors.brand,
            ),
          ),
          const SizedBox(height: Sp.x6),
          Text(tl('يقرأ التردّدات… {0} من {1}', [asked - reading, asked]), key: const ValueKey('spectrum-progress'), style: AppType.muted()),
        ],
      ]),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.report, required this.family});
  final SpectrumReport report;
  final RadioFamily family;

  @override
  Widget build(BuildContext context) {
    final fam = [
      for (final r in report.radios)
        if (r.band.family == family) r
    ];
    final conflict = fam.any(report.isConflicted);
    final touch = report.conflicts.any((c) => c.kind == OverlapKind.adjacent && c.a.band.family == family);
    Widget item(Color fill, Color edge, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: fill, shape: BoxShape.circle, border: Border.all(color: edge)),
          ),
          const SizedBox(width: 4),
          Text(label, style: AppType.micro(color: AppColors.textMid)),
        ]);
    if (!conflict && !touch) return const SizedBox.shrink();
    return Wrap(spacing: Sp.sm, runSpacing: 2, children: [
      if (conflict) item(AppTone.danger.softBg, AppTone.danger.fill, tl('متشابك')),
      if (touch) item(AppTone.warning.softBg, AppTone.warning.fill, tl('متلاصق')),
    ]);
  }
}

class _Gaps extends StatelessWidget {
  const _Gaps({required this.gaps});
  final List<SpectrumGap> gaps;

  @override
  Widget build(BuildContext context) {
    // الأوسع أوّلاً، وحتى خمسة — الباقي فراغاتٌ ضيّقة لا تسع قناة
    final shown = ([...gaps]..sort((a, b) => b.widthMhz.compareTo(a.widthMhz))).take(5).toList()..sort((a, b) => a.lowMhz.compareTo(b.lowMhz));
    return Wrap(
      key: const ValueKey('spectrum-gaps'),
      spacing: Sp.x6,
      runSpacing: Sp.x6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(tl('فارغة من أجهزتك:'), style: AppType.micro(color: AppColors.textMid)),
        for (final g in shown)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.pill)),
            child: Text(iso('${g.lowMhz.round()}–${g.highMhz.round()}'),
                style: AppType.microBold(color: AppColors.textBody).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
          ),
      ],
    );
  }
}

/// «5810 / 40» — التردّد كما يكتبه الجهاز وعرض قناته (بلا عزل: من يضمّه يعزله).
String _bandShort(RadioBand b) => '${b.controlMhz} / ${b.widthMhz}';

class _ConflictRow extends StatelessWidget {
  const _ConflictRow({required this.conflict, required this.regionName, this.bands = true});
  final SpectrumConflict conflict;
  final String? Function(int site) regionName;

  /// سطر التردّدين — يُترك حين يعلوه التكبير (النطاقان مرسومان بأرقامهما).
  final bool bands;

  @override
  Widget build(BuildContext context) {
    final c = conflict;
    final tone = c.kind == OverlapKind.adjacent || c.site == SiteRelation.other
        ? AppTone.neutral
        : (c.certain && c.site == SiteRelation.same ? AppTone.danger : AppTone.warning);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Container(width: 8, height: 8, decoration: BoxDecoration(color: tone.fill, shape: BoxShape.circle)),
      ),
      const SizedBox(width: Sp.sm),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(isoJoin([c.a.label, c.b.label], ' ↔ '), style: AppType.bodyStrong(color: AppColors.textHi)),
          if (bands) ...[
            const SizedBox(height: 2),
            Text(isoJoin([_bandShort(c.a.band), _bandShort(c.b.band)], '  ·  '),
                style: AppType.body(color: AppColors.textMid).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
          ],
          const SizedBox(height: 2),
          Text('${conflictText(c)} · ${conflictSite(c, regionName)}', style: AppType.body(color: tone == AppTone.neutral ? AppColors.textMid : tone.onSoft)),
        ]),
      ),
    ]);
  }
}

class _MoveRow extends StatelessWidget {
  const _MoveRow({required this.move});
  final SpectrumMove move;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.moveHorizontal300, size: 18, color: AppColors.brand)),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(moveTitle(move), style: AppType.bodyStrong(color: AppColors.textHi)),
            const SizedBox(height: 2),
            Text(moveDetail(move), style: AppType.body(color: AppColors.textMid)),
          ]),
        ),
      ]);
}

class _FindingRow extends StatelessWidget {
  const _FindingRow({required this.finding});
  final SpectrumFinding finding;

  @override
  Widget build(BuildContext context) {
    final tone = finding.severe ? AppTone.danger : AppTone.warning;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Container(width: 8, height: 8, decoration: BoxDecoration(color: tone.fill, shape: BoxShape.circle)),
      ),
      const SizedBox(width: Sp.sm),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('${iso(finding.radio.label)} · ${freqText(finding.radio.band.controlMhz)}', style: AppType.bodyStrong(color: AppColors.textHi)),
          const SizedBox(height: 2),
          Text(findingText(finding), style: AppType.body(color: tone.onSoft)),
        ]),
      ),
    ]);
  }
}

class _RadioRow extends StatelessWidget {
  const _RadioRow({required this.radio, required this.conflicted, this.regionName, this.onTap});
  final SpectrumRadio radio;
  final bool conflicted;
  final String? regionName;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final r = radio.radio;
    final b = radio.band;
    final mode = modeText(r);
    const tab = [FontFeature.tabularFigures()];
    // كلّ رقمٍ قطعةٌ لا تنكسر: على الشاشة الضيّقة ينزل الرقم كلّه لسطرٍ تالٍ، لا «4» بسطر و«متّصل» بآخر
    final facts = <Widget>[];
    void fact(String text, Color color) => facts.add(Text(text, style: AppType.micro(color: color).copyWith(fontFeatures: tab)));

    if (r.noise != null) {
      fact(tl('ضجيج {0}', [iso(signedText(r.noise!))]),
          r.noise! >= kNoiseSevereDbm ? AppTone.danger.onSoft : (r.noise! >= kNoiseHighDbm ? AppTone.warning.onSoft : AppColors.textMid));
    }
    if (r.ccq != null) fact(iso('CCQ ${r.ccq}%'), Grade.percentHigherBetter(r.ccq).fill);
    if (r.clients != null) fact(tl('{0} متّصل', [r.clients!]), AppColors.textMid);
    final row = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(radio.label, style: AppType.bodyStrong(color: AppColors.textHi)),
          const SizedBox(height: 2),
          Text([if (mode != null) mode, if (regionName != null) regionName!].join(' · '), style: AppType.body(color: AppColors.textMid)),
          if (facts.isNotEmpty) ...[const SizedBox(height: 3), Wrap(spacing: Sp.md, runSpacing: 2, children: facts)],
        ]),
      ),
      const SizedBox(width: Sp.sm),
      // عمود الأرقام بعرضٍ محدود: سطرٌ أطول (الاتّجاه المجهول) يلتفّ داخله ولا يسحق الاسم
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 136),
        child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
          Text(iso('${b.controlMhz}'), style: AppType.rowValue(color: conflicted ? AppTone.danger.onSoft : AppColors.textHi).copyWith(fontFeatures: tab)),
          const SizedBox(height: 2),
          Text(widthText(b), textAlign: TextAlign.end, style: AppType.micro(color: AppColors.textMid).copyWith(fontFeatures: tab)),
          if (!b.exact) Text(tl('اتّجاه الامتداد لم يُقرأ'), textAlign: TextAlign.end, style: AppType.micro(color: AppTone.warning.onSoft)),
          Text(spanText(b), textAlign: TextAlign.end, style: AppType.micro(color: AppColors.textLow).copyWith(fontFeatures: tab)),
        ]),
      ),
    ]);
    return onTap == null ? row : InkWell(onTap: onTap, borderRadius: BorderRadius.circular(R.sm), child: row);
  }
}

class _PlainRow extends StatelessWidget {
  const _PlainRow({required this.name, required this.detail, this.busy = false, this.onTap});
  final String name, detail;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Row(children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(name, style: AppType.bodyStrong(color: AppColors.textHi)),
          const SizedBox(height: 2),
          Text(detail, style: AppType.body(color: AppColors.textMid)),
        ]),
      ),
      if (busy) ...[
        const SizedBox(width: Sp.sm),
        SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.textLow)),
      ],
    ]);
    return onTap == null ? row : InkWell(onTap: onTap, borderRadius: BorderRadius.circular(R.sm), child: row);
  }
}
