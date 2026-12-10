import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/util/bidi.dart';
import '../../../core/widgets/fit_line.dart';
import '../../../services/fiber/fiber_band.dart';
import '../../../services/fiber/fiber_light.dart';
import '../../../services/fiber/fiber_monitor.dart';
import '../../../services/fiber/fiber_onu.dart';
import '../../../services/fiber/fiber_store.dart';
import '../../../services/fiber/fiber_text.dart';
import '../../../services/fiber/fiber_tree.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../desktop/desk_widgets.dart';
import 'fiber_pon_screen.dart';
import 'fiber_sheets.dart';
import 'fiber_tech_screen.dart';
import 'fiber_widgets.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «صحّة الضوء»: توزيع القراءات، وصندوقٌ نزل كلّه سوا (خلل الصندوق)، وجهازٌ نزل فجأة وحده (وصلته)، وضعيفٌ ثابت (المسافة).
class FiberLightScreen extends StatefulWidget {
  const FiberLightScreen({super.key, required this.monitor});

  final FiberMonitor monitor;

  @override
  State<FiberLightScreen> createState() => _FiberLightScreenState();
}

class _FiberLightScreenState extends State<FiberLightScreen> {
  FiberMonitor get _m => widget.monitor;
  String? _pon;
  bool _bookReady = false;

  @override
  void initState() {
    super.initState();
    _m
      ..addListener(_changed)
      ..acquire();
    FiberStore.layout.addListener(_changed);
    FiberStore.loadBook(_m.oltId).then((_) {
      if (mounted) setState(() => _bookReady = true);
    });
  }

  @override
  void dispose() {
    _m
      ..removeListener(_changed)
      ..release();
    FiberStore.layout.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final layout = FiberStore.layout.value;
    final pons = {for (final o in _m.onus) o.pon}.toList()..sort();
    final onus = _pon == null ? _m.onus : _m.onus.where((o) => o.pon == _pon).toList();
    final trees = [
      for (final p in (_pon == null ? pons : [_pon!])) FiberPonTree.build(oltId: _m.oltId, pon: p, layout: layout, onus: _m.onus),
    ];
    final book = FiberStore.bookOf(_m.oltId);
    final r = FiberLightAnalysis.analyze(onus: onus, book: book, now: DateTime.now(), trees: trees);
    final byKey = {for (final o in _m.onus) o.key: o};
    final readings = r.good + r.marginal + r.weak + r.strong;
    final wide = fiberWide(context);
    final caps = _m.caps;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        subtitle: tl('{0} · {1} قراءة', [FiberText.devices(_m.onus.length), readings]),
        mobile: AppBar(
          title: FitTitle(tl('صحّة الضوء')),
          backgroundColor: AppColors.appBar,
          foregroundColor: AppColors.textHi,
          elevation: 0,
          leading: IconButton(icon: const Icon(LucideIcons.arrowRight300, size: 20), onPressed: () => Navigator.pop(context)),
        ),
      ),
      body: FiberPage(
        onRefresh: _m.refreshNow,
        children: [
          FiberStaleNotice(monitor: _m),
          Padding(
            padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
            child: Text(
              iso(tl('{0} قراءة من {1}{2}', [readings, FiberText.devices(_m.onus.length), _m.lastOkAt == null ? '' : ' · ${FiberText.clock(_m.lastOkAt!)}'])),
              style: AppType.body(color: AppColors.textMid),
            ),
          ),
          if (caps != null && !caps.hasOptics)
            FiberNotice(
              text: tl('هذا الأولت لا يعطي قراءة الضوء عبر SNMP، فلا توزيع ولا تاريخ له. الحالة والأعطال تعمل.'),
              tone: AppTone.info,
            ),
          if (pons.length > 1) _filter(pons),
          _bands(r),
          if (readings > 0) _histogram(r),
          if (wide)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Column(children: [for (final b in r.boxDrops) _boxDrop(b, byKey, layout)])),
              Expanded(child: Column(children: [_sudden(r, byKey), _stable(r, byKey)])),
            ])
          else ...[
            for (final b in r.boxDrops) _boxDrop(b, byKey, layout),
            _sudden(r, byKey),
            _stable(r, byKey),
          ],
          if (_bookReady && r.historyDays < 3)
            FiberNotice(
              text: tl('تاريخ الضوء يتجمّع من الآن — «نزل فجأة» و«ضعيف لكن ثابت» يحتاجان أيّاماً من القراءات.'),
              tone: AppTone.info,
              icon: LucideIcons.history300,
            ),
          _weakList(onus),
        ],
      ),
    );
  }

  Widget _filter(List<String> pons) => SizedBox(
        height: 52,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, 0),
          children: [
            for (final p in <String?>[null, ...pons])
              Padding(
                padding: const EdgeInsetsDirectional.only(end: Sp.sm),
                child: ChoiceChip(
                  label: Text(p == null ? tl('الكلّ') : iso(fiberPonDisplay(p))),
                  selected: _pon == p,
                  onSelected: (_) => setState(() => _pon = p),
                  showCheckmark: false,
                  selectedColor: AppColors.brand,
                  backgroundColor: AppColors.surface,
                  side: BorderSide(color: _pon == p ? AppColors.brand : AppColors.controlBorder),
                  labelStyle: AppType.bodyStrong(color: _pon == p ? AppColors.onBrand : AppColors.textBody),
                ),
              ),
          ],
        ),
      );

  Widget _bands(FiberLightReport r) => Padding(
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
        child: Row(children: [
          Expanded(child: FiberStat(label: tl('جيّد'), value: '${r.good}', foot: tl('أعلى من {0}', [iso('-25')]), accent: AppColors.chartLine)),
          const SizedBox(width: 6),
          Expanded(
            child: FiberStat(label: tl('حدّي'), value: '${r.marginal}', foot: tl('{0} إلى {1}', [iso('-25'), iso('-27')]), accent: AppTone.warning.fill, valueColor: r.marginal > 0 ? AppTone.warning.fill : null),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: FiberStat(label: tl('ضعيف'), value: '${r.weak}', foot: tl('{0} وأقلّ', [iso('-27')]), accent: AppColors.errorFill, valueColor: r.weak > 0 ? AppColors.error : null),
          ),
          const SizedBox(width: 6),
          Expanded(child: FiberStat(label: tl('بلا قراءة'), value: '${r.noReading}', foot: tl('مفصولة'), accent: AppColors.borderStrong)),
        ]),
      );

  Widget _histogram(FiberLightReport r) {
    final bins = r.histogram.keys.toList()..sort();
    final lo = bins.isEmpty ? -29 : (bins.first < -29 ? bins.first : -29);
    final hi = bins.isEmpty ? -15 : (bins.last > -15 ? bins.last : -15);
    final all = [for (var k = lo; k <= hi; k++) k];
    final max = r.histogram.values.fold<int>(1, (a, b) => b > a ? b : a);
    Color colorOf(int k) => switch (FiberBands.bandOfBin(k)) {
          FiberBand.good => AppColors.chartLine,
          FiberBand.marginal || FiberBand.strong => AppTone.warning.fill,
          FiberBand.weak => AppColors.errorFill,
        };
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
      child: FiberCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(tl('توزيع الضوء'), style: AppType.cardTitleBold(color: AppColors.textHi), maxLines: 2, overflow: TextOverflow.ellipsis)),
            Flexible(
              child: FitLine(
                alignment: AlignmentDirectional.centerEnd,
                child: Text(iso(tl('عدد الأجهزة بكلّ قراءة · dBm')), style: AppType.muted(color: AppColors.textMid), maxLines: 1),
              ),
            ),
          ]),
          const SizedBox(height: Sp.md),
          Semantics(
            label: tl('توزيع الضوء: {0} جيّد، {1} حدّي، {2} ضعيف', [r.good, r.marginal, r.weak]),
            excludeSemantics: true,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Column(children: [
                SizedBox(
                  height: 120,
                  child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    for (final k in all)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 1.5),
                          child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                            // العدد والقراءة يصغران ليتّسعا بخانةٍ ضيّقة (أضيق شاشة ×١٫٢: «-2» بدل «-29»)
                            if ((r.histogram[k] ?? 0) > 0)
                              FitLine(
                                alignment: Alignment.center,
                                child: Text('${r.histogram[k]}', style: AppType.micro(color: AppColors.textMid), maxLines: 1),
                              ),
                            const SizedBox(height: 2),
                            Container(
                              height: (r.histogram[k] ?? 0) == 0 ? 2 : 96.0 * (r.histogram[k]!) / max,
                              decoration: BoxDecoration(
                                color: (r.histogram[k] ?? 0) == 0 ? AppColors.border : colorOf(k),
                                borderRadius: const BorderRadius.vertical(top: Radius.circular(R.check - 3)),
                              ),
                            ),
                          ]),
                        ),
                      ),
                  ]),
                ),
                Container(height: 1, color: AppColors.borderStrong),
                const SizedBox(height: 4),
                Row(children: [
                  for (final k in all)
                    Expanded(
                      child: FitLine(
                        alignment: Alignment.center,
                        child: Text(k % 2 != 0 ? '$k' : '', textAlign: TextAlign.center, style: AppType.micro(color: AppColors.textMid), maxLines: 1),
                      ),
                    ),
                ]),
              ]),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _boxDrop(RxBoxDrop b, Map<String, FiberOnuLive> byKey, layout) {
    final box = FiberStore.layout.value.boxes[b.boxId];
    if (box == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
      child: FiberCard(
        tone: AppTone.warning,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const FiberIconBox(LucideIcons.package300, tone: AppTone.warning),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Text(iso(tl('{0}: {1} نزلت سوا', [box.name, b.drops.length == b.boxOnusWithData ? tl('أجهزته كلّها') : FiberText.devices(b.drops.length)])),
                  style: AppType.cardTitleBold(color: AppColors.textHi), maxLines: 2, overflow: TextOverflow.ellipsis),
            ),
          ]),
          const SizedBox(height: Sp.sm),
          Text(
            iso(tl('نزل ضوءها {0} dB عن أيّامها السابقة، أي أنّ المشكلة في الصندوق نفسه — رطوبة أو وصلة الدخول — لا في البيوت.', [b.avgDrop.toStringAsFixed(1)])),
            style: AppType.body(color: AppColors.textBody),
          ),
          const SizedBox(height: Sp.sm),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final d in b.drops.take(6))
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.sm), border: Border.all(color: AppColors.border)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(iso(byKey[d.key] == null ? fiberOnuKeyDisplay(d.key) : fiberOnuTitle(FiberStore.layout.value, _m.oltId, byKey[d.key]!)),
                      style: AppType.body(color: AppColors.textHi), maxLines: 1),
                  const SizedBox(width: 5),
                  FiberRx(d.current, style: AppType.bodyBold()),
                ]),
              ),
            if (b.drops.length > 6) Text(tl('و{0} غيرها', [b.drops.length - 6]), style: AppType.muted(color: AppColors.textMid)),
          ]),
          const SizedBox(height: Sp.md),
          OutlinedButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => FiberPonScreen(monitor: _m, pon: box.pon))),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
            child: Text(tl('افتح الصندوق')),
          ),
        ]),
      ),
    );
  }

  Widget _dropRow(RxDrop d, Map<String, FiberOnuLive> byKey, {String? foot}) {
    final o = byKey[d.key];
    final title = o == null ? fiberOnuKeyDisplay(d.key) : fiberOnuTitle(FiberStore.layout.value, _m.oltId, o);
    final sub = o == null ? '' : tl('{0} · كان {1}', [fiberPonDisplay(o.pon), d.baseline.toStringAsFixed(1)]);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(iso(title), style: AppType.bodyStrong(color: AppColors.textHi), maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(iso(foot ?? sub), style: AppType.muted(color: AppColors.textMid), maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        ),
        FiberSpark(days: d.series, semantics: tl('نازل من {0} إلى {1}', [d.baseline.toStringAsFixed(1), d.current.toStringAsFixed(1)])),
        const SizedBox(width: Sp.sm),
        SizedBox(
          width: 58,
          child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            FiberRx(d.current, style: AppType.cardTitleBold()),
            Text(iso(tl('نزل {0}', [d.drop.toStringAsFixed(1)])), style: AppType.micro(color: AppTone.danger.onSoft), maxLines: 1),
          ]),
        ),
        if (o != null)
          IconButton(
            tooltip: tl('افحصه بوضع الفنّي'),
            icon: Icon(LucideIcons.wrench300, size: 17, color: AppColors.brandLight),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => FiberTechScreen(monitor: _m, onuKey: o.key))),
          ),
      ]),
    );
  }

  Widget _sudden(FiberLightReport r, Map<String, FiberOnuLive> byKey) {
    if (r.suddenDrops.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
      child: FiberCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tl('نزل فجأة · آخر 7 أيّام'), style: AppType.cardTitleBold(color: AppColors.textHi)),
          for (final d in r.suddenDrops.take(12)) _dropRow(d, byKey),
          Text(tl('نزولٌ فجائيّ لجهازٍ واحد غالباً وصلةٌ متّسخة أو سلكٌ منثني عنده — يُصلَح قبل أن يشتكي المشترك.'),
              style: AppType.muted(color: AppColors.textMid)),
        ]),
      ),
    );
  }

  Widget _stable(FiberLightReport r, Map<String, FiberOnuLive> byKey) {
    if (r.stableWeak.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
      child: FiberCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tl('ضعيف لكن ثابت'), style: AppType.cardTitleBold(color: AppColors.textHi)),
          for (final s in r.stableWeak.take(12))
            _dropRow(
              RxDrop(key: s.key, current: s.current, baseline: s.current, series: s.series),
              byKey,
              foot: tl('{0}ثابت {1} أيّام', [byKey[s.key] == null ? '' : '${fiberPonDisplay(byKey[s.key]!.pon)} · ', s.days]),
            ),
          Text(tl('ضعفه من المسافة أو تصميم الخطّ، لا من خللٍ جديد. إذا تكرّر انقطاعه فكّر بموزّعٍ أقرب له.'),
              style: AppType.muted(color: AppColors.textMid)),
        ]),
      ),
    );
  }

  Widget _weakList(List<FiberOnuLive> onus) {
    final weak = onus.where((o) => FiberBands.needsAttention(o.rx)).toList()..sort((a, b) => a.rx!.compareTo(b.rx!));
    if (weak.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
      child: FiberCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tl('تحتاج انتباهاً الآن · {0}', [weak.length]), style: AppType.cardTitleBold(color: AppColors.textHi)),
          for (final o in weak.take(40))
            FiberOnuRow(
              oltId: _m.oltId,
              onu: o,
              sub: fiberOnuSub(FiberStore.layout.value, _m.oltId, o, [fiberPonDisplay(o.pon), FiberBands.label(FiberBands.of(o.rx)!)]),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => FiberTechScreen(monitor: _m, onuKey: o.key))),
            ),
        ]),
      ),
    );
  }
}
