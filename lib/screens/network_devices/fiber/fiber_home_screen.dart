import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/widgets/brand_glyphs.dart';

import '../../../api/vsol_olt_api.dart';
import '../../../core/platform/desktop_layout.dart';
import '../../../core/util/bidi.dart';
import '../../../models/fiber_network.dart';
import '../../../models/network_device.dart';
import '../../../services/fiber/fiber_band.dart';
import '../../../services/fiber/fiber_monitor.dart';
import '../../../services/fiber/fiber_onu.dart';
import '../../../services/fiber/fiber_outage.dart';
import '../../../services/fiber/fiber_store.dart';
import '../../../services/fiber/fiber_text.dart';
import '../../../services/fiber/fiber_tree.dart';
import '../../../services/permissions_service.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../desktop/desk_widgets.dart';
import '../device_vitals.dart';
import 'fiber_light_screen.dart';
import 'fiber_link_screen.dart';
import 'fiber_map_screen.dart';
import 'fiber_outage_screen.dart';
import 'fiber_pon_screen.dart';
import 'fiber_search_screen.dart';
import 'fiber_settings_sheet.dart';
import 'fiber_tech_screen.dart';
import 'fiber_widgets.dart';
import '../../../core/widgets/fit_line.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «شبكة الألياف» — المالك ٢٧ أكتوبر: «نكدر نضيف تصميم كذلك لاهل ال olt والوضوئي… كلشي عجبني بي… ابنيها ع تطبيق الهاتف
/// والحاسوب بدقة». المصدر: [FiberMonitor] (الأولت مباشرةً) و[FiberStore] (ما رتّبه الوكيل على خادمنا).
class FiberHomeScreen extends StatefulWidget {
  const FiberHomeScreen({super.key, required this.olts, this.initialOltId});

  final List<NetworkDevice> olts;
  final int? initialOltId;

  @override
  State<FiberHomeScreen> createState() => _FiberHomeScreenState();
}

class _FiberHomeScreenState extends State<FiberHomeScreen> {
  late NetworkDevice _olt = widget.olts.firstWhere((d) => d.id == widget.initialOltId, orElse: () => widget.olts.first);
  late FiberMonitor _m = FiberMonitor.of(_olt);

  /// وكيلٌ بأكثر من أولت (المالك ٢٨ أكتوبر: «لو وكيل عنده اكثر من جهاز اولتي كيف رح يكون العرض»): البقيّة تُقرأ بالخلفيّة
  /// (إيقاعٌ هادئ) ما دامت الشاشة مفتوحة — فرقاقة كلّ أولت تقول متّصليه وعطله بلا تبديل.
  final Map<int, FiberMonitor> _others = {};

  @override
  void initState() {
    super.initState();
    bridgeFiberVitals();
    _m
      ..addListener(_changed)
      ..acquire();
    _holdOthers();
    FiberStore.layout.addListener(_changed);
    FiberStore.ensureLoaded().then((_) => _changed());
  }

  @override
  void dispose() {
    _m
      ..removeListener(_changed)
      ..release();
    for (final id in _others.keys.toList()) {
      _releaseOther(id);
    }
    FiberStore.layout.removeListener(_changed);
    super.dispose();
  }

  void _holdOthers() {
    for (final d in widget.olts) {
      if (d.id == _olt.id || _others.containsKey(d.id)) continue;
      _others[d.id] = FiberMonitor.of(d)
        ..addListener(_changed)
        ..acquire(background: true);
    }
  }

  void _releaseOther(int id) {
    final m = _others.remove(id);
    if (m == null) return;
    m
      ..removeListener(_changed)
      ..release(background: true);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _switch(NetworkDevice d) {
    if (d.id == _olt.id) return;
    // السابق يبقى مقروءاً بالخلفيّة (رقاقته حيّة)، والجديد بإيقاع الشاشة — الإمساك قبل الإفلات فلا يتوقّف أحدهما ويعود.
    final old = _olt;
    _others[old.id] = FiberMonitor.of(old)
      ..addListener(_changed)
      ..acquire(background: true);
    _m
      ..removeListener(_changed)
      ..release();
    setState(() {
      _olt = d;
      _m = FiberMonitor.of(d)
        ..addListener(_changed)
        ..acquire();
    });
    _releaseOther(d.id);
  }

  Future<T?> _push<T>(Widget w) => Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => w));

  @override
  Widget build(BuildContext context) {
    final layout = FiberStore.layout.value;
    final onus = _m.onus;
    final online = onus.where((o) => o.online).length;
    final pons = (_m.stats?.ponPorts ?? const <VsolPonPort>[]).toList()..sort((a, b) => a.label.compareTo(b.label));
    final trees = {
      for (final p in pons) p.label: FiberPonTree.build(oltId: _olt.id, pon: p.label, layout: layout, onus: onus),
    };
    final attention = onus.where((o) => FiberBands.needsAttention(o.rx)).toList();
    final weak = attention.where((o) => FiberBands.of(o.rx) == FiberBand.weak).length;
    final inOutage = {for (final e in _m.outages) ...e.onuKeys};
    final powerOff = onus.where((o) => !o.online && o.reason == FiberDropReason.power && !inOutage.contains(o.key)).toList();
    final lightLost = onus.where((o) => !o.online && o.reason == FiberDropReason.fiber && !inOutage.contains(o.key)).toList();
    final unlinked = onus.where((o) => layout.recordFor(_olt.id, o.key, o.ident)?.username == null).length;
    final freePorts = trees.values.fold<int>(0, (a, t) => a + t.freeBoxPorts);
    final caps = FiberStore.caps.value[_olt.id] ?? _m.caps?.toJson();
    final noOptics = caps != null && _m.caps != null && !_m.caps!.hasOptics;

    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        subtitle: '${_olt.name} · ${_m.profile.label}',
        mobile: AppBar(
          title: FitTitle(tl('شبكة الألياف')),
          backgroundColor: AppColors.appBar,
          foregroundColor: AppColors.textHi,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(LucideIcons.arrowRight300, size: 20),
            onPressed: () => Navigator.pop(context),
          ),
          actions: [
            IconButton(
              tooltip: tl('تحديث الآن'),
              icon: _m.busy
                  ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.brand))
                  : const Icon(LucideIcons.refreshCw300, size: 20),
              onPressed: _m.busy ? null : _m.refreshNow,
            ),
            IconButton(
              tooltip: tl('إعدادات الألياف'),
              icon: const Icon(LucideIcons.settings2300, size: 20),
              onPressed: () => showFiberSettingsSheet(context, oltId: _olt.id, oltName: _olt.name),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
      body: FiberPage(
        onRefresh: _m.refreshNow,
        children: [
          _oltLine(),
          FiberStaleNotice(monitor: _m),
          if (_m.error != null) FiberNotice(text: _m.error!, tone: AppTone.danger, onRetry: _m.refreshNow, icon: LucideIcons.wifiOff300),
          if (!FiberStore.serverReady)
            FiberNotice(text: tl('الحفظ على هذا الجهاز فقط الآن — يتزامن مع الخادم حين يتوفّر.'), icon: LucideIcons.cloudOff300),
          if (_m.stats == null && _m.error == null) _loading(),
          if (_m.stats != null) ...[
            _search(),
            _kpis(onus.length, online, attention.length, weak),
            for (final e in _m.outages) _outageCard(e, layout, trees[e.pon]),
            if (powerOff.isNotEmpty)
              _noteCard(
                icon: LucideIcons.plug300,
                tone: AppTone.warning,
                title: tl('{0} مطفأة من كهرباء البيت', [FiberText.devices(powerOff.length)]),
                body: tl('أرسلت إشارة انطفاء{0}، لا تحتاج فنّياً.', [_ponsOf(powerOff)]),
              ),
            if (lightLost.isNotEmpty)
              _noteCard(
                icon: LucideIcons.unplug300,
                tone: AppTone.danger,
                title: tl('{0} انقطع عنها الضوء', [FiberText.devices(lightLost.length)]),
                body: tl('كلّ واحدٍ بمكانه{0} — سلك البيت أو وصلة الصندوق.', [_ponsOf(lightLost)]),
                onTap: () => _push(FiberPonScreen(monitor: _m, pon: lightLost.first.pon)),
              ),
            if (noOptics)
              FiberNotice(
                text: tl('هذا الأولت لا يعطي قراءة الضوء عبر SNMP — الحالة والأعطال تعمل، وشاشات الضوء تحتاج أولتاً يعطيها.'),
                tone: AppTone.info,
              ),
            FiberSection(tl('منافذ الـPON'), trailing: _trafficLine(pons)),
            _ponGrid(pons, trees),
            FiberSection(tl('أدوات')),
            _tools(attention.length, unlinked, freePorts),
            _footer(),
          ],
        ],
      ),
    );
  }

  String _ponsOf(List<FiberOnuLive> l) {
    final pons = {for (final o in l) fiberPonDisplay(o.pon)}.toList()..sort();
    return pons.isEmpty ? '' : tl(' على {0}', [pons.join(tl('، '))]);
  }

  Widget _oltLine() {
    final live = _m.error == null && _m.lastOkAt != null && !_m.stale;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.xs),
      child: Wrap(spacing: Sp.sm, runSpacing: Sp.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (widget.olts.length > 1)
          for (final d in widget.olts)
            ChoiceChip(
              avatar: _oltCut(d) ? Icon(LucideIcons.circleAlert300, size: 15, color: AppColors.error) : null,
              label: Text(iso(_oltChip(d)), maxLines: 1, overflow: TextOverflow.ellipsis),
              selected: d.id == _olt.id,
              onSelected: (_) => _switch(d),
              labelStyle: AppType.bodyStrong(color: d.id == _olt.id ? AppColors.brandOnSoft : AppColors.textBody),
              selectedColor: AppColors.brandSoftBg,
              backgroundColor: AppColors.surface,
              side: BorderSide(color: d.id == _olt.id ? AppColors.brandSoftBorder : AppColors.border),
              showCheckmark: false,
            )
        else
          // الحاسبة: اسم الأولت في رأس الصفحة أصلاً — هنا الطراز وحده.
          Text(DesktopScope.of(context) ? (_m.profile.model ?? _m.profile.label) : '${_olt.name} · ${_m.profile.model ?? _m.profile.label}',
              style: AppType.body(color: AppColors.textMid), maxLines: 1, overflow: TextOverflow.ellipsis),
        FiberPill(live ? tl('مباشر') : (_m.stale ? tl('محفوظة') : (_m.busy ? tl('يقرأ…') : tl('متوقّف'))),
            tone: live ? AppTone.success : (_m.stale ? AppTone.info : AppTone.neutral), dot: live),
      ]),
    );
  }

  FiberMonitor? _monOf(NetworkDevice d) => d.id == _olt.id ? _m : _others[d.id];

  /// «اسم · متّصل/الكلّ» — من قراءة الأولت نفسه (الخلفيّة للبقيّة)، و«…» قبل أوّل قراءة.
  String _oltChip(NetworkDevice d) {
    final m = _monOf(d);
    if (m == null || m.stats == null) return '${d.name} · …';
    final on = m.onus.where((o) => o.online).length;
    return '${d.name} · $on/${m.onus.length}';
  }

  bool _oltCut(NetworkDevice d) => (_monOf(d)?.outages ?? const []).any((e) => e.kind != FiberEventKind.power);

  Widget _loading() => Padding(
        padding: const EdgeInsets.all(Sp.xxl),
        child: Column(children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: AppColors.brand)),
          const SizedBox(height: Sp.md),
          Text(tl('يقرأ الأولت…'), style: AppType.body(color: AppColors.textMid)),
        ]),
      );

  Widget _search() => Padding(
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, 0),
        child: Look.shadowed(radius: R.md, child: Material(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(Look.radius(R.md)),
          child: InkWell(
            borderRadius: BorderRadius.circular(Look.radius(R.md)),
            onTap: () => _push(FiberSearchScreen(monitor: _m)),
            child: Container(
              height: H.search,
              padding: const EdgeInsets.symmetric(horizontal: Sp.md),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(Look.radius(R.md)), border: Border.all(color: AppColors.borderSoft)),
              child: Row(children: [
                Icon(LucideIcons.search300, size: 18, color: AppColors.textHint),
                const SizedBox(width: Sp.sm),
                Expanded(
                  child: FitLine(child: Text(tl('ابحث بالاسم أو الماك أو رقم الجهاز'),
                      style: AppType.input(color: AppColors.textMid), maxLines: 1, overflow: TextOverflow.ellipsis)),
                ),
              ]),
            ),
          ),
        )),
      );

  Widget _kpis(int total, int online, int attention, int weak) {
    final outage = _m.outages.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
      child: Row(children: [
        Expanded(
          child: FiberStat(
            label: tl('المتّصلون'),
            value: '$online/$total',
            foot: total - online == 0 ? tl('كلّها متّصلة') : tl('{0} مفصول', [total - online]),
          ),
        ),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: FiberStat(
            label: tl('ضوء يحتاج انتباهاً'),
            value: '$attention',
            foot: weak > 0 ? tl('{0} ضعيفة', [weak]) : (attention > 0 ? tl('كلّها حدّيّة') : tl('الكلّ جيّد')),
            valueColor: attention > 0 ? AppTone.warning.fill : null,
            onTap: () => _push(FiberLightScreen(monitor: _m)),
          ),
        ),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: FiberStat(
            label: tl('أعطال الآن'),
            value: '$outage',
            foot: outage == 0 ? tl('لا عطل جماعيّ') : FiberText.devices(_m.outages.fold(0, (a, e) => a + e.count)),
            valueColor: outage > 0 ? AppColors.error : null,
            onTap: outage == 0 ? null : () => _push(FiberOutageScreen(monitor: _m, scopeKey: _m.outages.first.scopeKey)),
          ),
        ),
      ]),
    );
  }

  Widget _outageCard(FiberOutage e, FiberLayout layout, FiberPonTree? tree) {
    final power = e.kind == FiberEventKind.power;
    final tone = power ? AppTone.warning : AppTone.danger;
    final title = FiberText.outageTitle(scope: e.scope, pon: e.pon, count: e.count, boxId: e.boxId, layout: layout);
    final since = e.startedAt;
    final sub = [
      fiberPonDisplay(e.pon),
      if (since != null) tl('من {0}', [FiberText.clock(since)]),
      if (since != null) tl('صار له {0}', [FiberText.duration(DateTime.now().difference(since))]),
      if (since == null) tl('منذ وقتٍ غير معروف'),
    ].join(' · ');
    final spread = e.spread;
    final body = [
      e.timed && spread != null
          ? '${FiberText.devices(e.count)} انقطعت معاً خلال ${FiberText.duration(spread)}'
          : '${FiberText.devices(e.count)} مفصولة معاً الآن',
      switch (e.kind) {
        FiberEventKind.cut => tl('والأولت يقول «فقدان ضوء»، أي أنّه على الأغلب قطعٌ في الليف لا انقطاع كهرباء.'),
        FiberEventKind.power => tl('وأرسلت إشارة انطفاء، أي انقطاع كهرباء في المنطقة، فلا يحتاج فنّياً.'),
        FiberEventKind.mixed => tl('بعضها «فقدان ضوء» وبعضها انطفاء كهرباء.'),
        FiberEventKind.unknown => tl('والأولت لا يذكر السبب — افتح العطل لترى مكانه.'),
      },
    ].join(tl('، '));
    void open() => _push(FiberOutageScreen(monitor: _m, scopeKey: e.scopeKey));
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
      child: FiberCard(
        tone: tone,
        onTap: open,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FiberIconBox(power ? LucideIcons.plug300 : LucideIcons.scissors300, tone: tone, size: 40),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(iso(power ? title.replaceFirst('عطل', 'انطفاء') : title),
                    style: AppType.cardTitleBold(color: AppColors.textHi), maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(iso(sub), style: AppType.muted(color: AppColors.textMid), maxLines: 2, overflow: TextOverflow.ellipsis),
              ]),
            ),
          ]),
          const SizedBox(height: Sp.sm),
          Text(body, style: AppType.body(color: AppColors.textBody), maxLines: 4, overflow: TextOverflow.ellipsis),
          if (!power) ...[
            const SizedBox(height: Sp.md),
            // الزرّان جنباً لجنب حين يتّسعان، وإلّا واحدٌ فوق الآخر (أضيق شاشة ×١٫٢: «بلّغهم بالواتسا…»)
            LayoutBuilder(builder: (context, c) {
              final see = FilledButton(
                onPressed: open,
                style: FilledButton.styleFrom(backgroundColor: AppColors.brand, minimumSize: const Size.fromHeight(44)),
                child: Text(tl('انظر العطل'), style: AppType.bodyStrong(color: AppColors.onBrand)),
              );
              final notify = OutlinedButton.icon(
                onPressed: () => _push(FiberOutageScreen(monitor: _m, scopeKey: e.scopeKey, focusNotify: true)),
                icon: Icon(ChannelIcons.whatsapp, size: 16, color: AppColors.brandLight),
                label: Text(tl('بلّغهم بالواتساب'), style: AppType.bodyStrong(color: AppColors.brandLight), maxLines: 1, overflow: TextOverflow.ellipsis),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44), side: BorderSide(color: AppColors.brandSoftBorder)),
              );
              final half = (c.maxWidth - Sp.sm) / 2;
              final fits = fiberTextWidth(context, tl('انظر العطل'), AppType.bodyStrong()) + 2 * 24 + 4 <= half &&
                  fiberTextWidth(context, tl('بلّغهم بالواتساب'), AppType.bodyStrong()) + 16 + 8 + 2 * 24 + 4 <= half;
              if (fits) return Row(children: [Expanded(child: see), const SizedBox(width: Sp.sm), Expanded(child: notify)]);
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [see, const SizedBox(height: Sp.sm), notify]);
            }),
          ],
        ]),
      ),
    );
  }

  Widget _noteCard({required IconData icon, required AppTone tone, required String title, required String body, VoidCallback? onTap}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
        child: FiberCard(
          onTap: onTap,
          child: Row(children: [
            FiberIconBox(icon, tone: tone),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(iso(title), style: AppType.bodyStrong(color: AppColors.textHi), maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(iso(body), style: AppType.muted(color: AppColors.textMid), maxLines: 3, overflow: TextOverflow.ellipsis),
              ]),
            ),
            if (onTap != null) Icon(tlChevronFwd, size: 18, color: AppColors.textLow),
          ]),
        ),
      );

  String? _trafficLine(List<VsolPonPort> pons) {
    double? down;
    for (final p in pons) {
      final v = _m.ponRates[p.label]?.txBps;
      if (v != null) down = (down ?? 0) + v;
    }
    return down == null ? null : tl('حركة البيانات الآن ↓ {0}', [_mbps(down)]);
  }

  static String _mbps(double bps) {
    final m = bps / 1e6;
    if (m >= 1000) return '${(m / 1000).toStringAsFixed(2)} Gbps';
    if (m >= 100) return '${m.round()} Mbps';
    return '${m.toStringAsFixed(1)} Mbps';
  }

  Widget _ponGrid(List<VsolPonPort> pons, Map<String, FiberPonTree> trees) {
    if (pons.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.lg),
        child: Text(tl('الأولت ما أعطى منافذ PON بعد.'), style: AppType.body(color: AppColors.textMid)),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Sp.lg),
      child: LayoutBuilder(builder: (context, c) {
        // عمودان على الهاتف — إلّا حين لا يتّسع نصّ بطاقةٍ في نصف العرض (أضيق شاشة بخطٍّ مكبّر) ⇒ عمودٌ واحد بلا قصّ
        var cols = fiberWide(context) ? 4 : 2;
        if (cols == 2 && pons.any((p) => _ponCardNeed(p, trees[p.label]!) > (c.maxWidth - Sp.sm) / 2)) cols = 1;
        final w = (c.maxWidth - Sp.sm * (cols - 1)) / cols;
        return Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
          for (final p in pons) SizedBox(width: w, child: _ponCard(p, trees[p.label]!)),
        ]);
      }),
    );
  }

  /// حالة المنفذ ونغمتها — بطاقته وقياس عرضها.
  (String, AppTone) _ponState(VsolPonPort p, FiberPonTree t) {
    final outage = _m.outages.where((e) => e.pon == p.label && e.kind != FiberEventKind.power).isNotEmpty;
    final weak = t.all.where((o) => FiberBands.needsAttention(o.rx)).length;
    return !p.up
        ? (tl('مطفأ'), AppTone.neutral)
        : outage
            ? (tl('عطل'), AppTone.danger)
            : weak > 0
                ? (tl('{0} ضعيفة', [weak]), AppTone.warning)
                : (tl('سليم'), AppTone.success);
  }

  String _ponBoxes(FiberPonTree t) =>
      t.boxCount == 0 ? tl('بلا صناديق بعد — رتّبها') : '${FiberText.boxes(t.boxCount)} · ${FiberText.freePorts(t.freeBoxPorts)}';

  /// العرض الذي تحتاجه بطاقة المنفذ ليُقرأ كلّ سطرٍ فيها كاملاً.
  double _ponCardNeed(VsolPonPort p, FiberPonTree t) {
    double w(String s, TextStyle st) => fiberTextWidth(context, s, st);
    final (state, _) = _ponState(p, t);
    final lines = [
      w(iso(fiberPonDisplay(p.label)), AppType.cardTitleBold()) + Sp.sm + w(iso(state), AppType.pillBold()) + 2 * Sp.sm + 11,
      w(iso('${t.onlineCount}/${t.all.length}'), AppType.amount()) + 6 + w(tl('متّصل'), AppType.muted()),
      w(tl('متوسّط الضوء'), AppType.muted()) + w('-00.0', AppType.pillBold()) + 6,
      w(_ponBoxes(t), AppType.muted()),
      w(tl('حركة البيانات'), AppType.muted()) + w('↓ 000.0 Mbps', AppType.pillBold()) + 6,
    ];
    return lines.reduce((a, b) => a > b ? a : b) + 2 * Sp.md + 2;
  }

  Widget _ponCard(VsolPonPort p, FiberPonTree t) {
    final total = t.all.length;
    final online = t.onlineCount;
    final outage = _m.outages.where((e) => e.pon == p.label && e.kind != FiberEventKind.power).isNotEmpty;
    final weak = t.all.where((o) => FiberBands.needsAttention(o.rx)).length;
    final rxs = [for (final o in t.all) if (o.rx != null) o.rx!];
    final avg = rxs.isEmpty ? null : rxs.reduce((a, b) => a + b) / rxs.length;
    final (String state, AppTone tone) = !p.up
        ? (tl('مطفأ'), AppTone.neutral)
        : outage
            ? (tl('عطل'), AppTone.danger)
            : weak > 0
                ? (tl('{0} ضعيفة', [weak]), AppTone.warning)
                : (tl('سليم'), AppTone.success);
    final pct = total == 0 ? 0.0 : online / total;
    final down = _m.ponRates[p.label]?.txBps;
    return FiberCard(
      tone: outage ? AppTone.danger : null,
      onTap: () => _push(FiberPonScreen(monitor: _m, pon: p.label)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(iso(fiberPonDisplay(p.label)),
                style: AppType.cardTitleBold(color: AppColors.textHi), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          FiberPill(state, tone: tone, dot: outage),
        ]),
        const SizedBox(height: Sp.sm),
        Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Text(iso('$online/$total'), style: AppType.amount(color: AppColors.textHi), maxLines: 1),
          const SizedBox(width: 6),
          Flexible(child: Text(tl('متّصل'), style: AppType.muted(color: AppColors.textMid), maxLines: 1, overflow: TextOverflow.ellipsis)),
        ]),
        const SizedBox(height: Sp.sm),
        ClipRRect(
          borderRadius: BorderRadius.circular(R.pill),
          child: LinearProgressIndicator(
            value: pct,
            minHeight: 6,
            backgroundColor: AppColors.surfaceSunken,
            color: outage ? AppColors.errorFill : AppColors.successFill,
          ),
        ),
        const SizedBox(height: Sp.sm),
        _factLine(tl('متوسّط الضوء'), avg == null ? '—' : avg.toStringAsFixed(1)),
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            _ponBoxes(t),
            style: AppType.muted(color: AppColors.textMid),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        _factLine(tl('حركة البيانات'), down == null ? '—' : '↓ ${_mbps(down)}'),
      ]),
    );
  }

  Widget _factLine(String label, String value) => Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Row(children: [
          Expanded(child: Text(label, style: AppType.muted(color: AppColors.textMid), maxLines: 1, overflow: TextOverflow.ellipsis)),
          Text(iso(value), style: AppType.pillBold(color: AppColors.textHi), maxLines: 1),
        ]),
      );

  Widget _tools(int attention, int unlinked, int freePorts) {
    Widget tool(IconData icon, String title, String foot, VoidCallback onTap) => FiberCard(
          onTap: onTap,
          child: Row(children: [
            FiberIconBox(icon),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: AppType.bodyStrong(color: AppColors.textHi), maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(iso(foot), style: AppType.muted(color: AppColors.textMid), maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
          ]),
        );
    final firstPon = _m.stats?.ponPorts.isNotEmpty == true ? _m.stats!.ponPorts.first.label : null;
    // كلّ أداةٍ: [عنوانها، سطرها] — لقياس عرضها
    final texts = <(String, String)>[];
    Widget toolOf(IconData icon, String title, String foot, VoidCallback onTap) {
      texts.add((title, foot));
      return tool(icon, title, foot, onTap);
    }

    final items = [
      toolOf(LucideIcons.sun300, tl('صحّة الضوء'), attention == 0 ? tl('الكلّ جيّد') : tl('{0} تحتاج انتباهاً', [FiberText.devices(attention)]),
          () => _push(FiberLightScreen(monitor: _m))),
      toolOf(LucideIcons.wrench300, tl('وضع الفنّي'), tl('ضوءٌ حيّ بالموقع'), () => _push(FiberTechScreen(monitor: _m))),
      toolOf(LucideIcons.link300, tl('ربط المشتركين'), unlinked == 0 ? tl('كلّها مربوطة') : tl('{0} بلا ربط', [FiberText.devices(unlinked)]),
          () => _push(FiberLinkScreen(monitor: _m))),
      toolOf(LucideIcons.package300, tl('الصناديق'), tl('{0} فارغة', [FiberText.ports(freePorts)]),
          firstPon == null ? () {} : () => _push(FiberPonScreen(monitor: _m, pon: firstPon))),
      // المالك ٢٨ أكتوبر: «رسم خريطة بمسارات الضوئي ٢d… يوضح سيرفر الترفك والربط».
      toolOf(LucideIcons.gitFork300, tl('مخطّط الشبكة'), widget.olts.length > 1 ? tl('كلّ الأولتات بخريطةٍ واحدة') : tl('الخادم ⇐ المنافذ ⇐ الصناديق'),
          () => _push(FiberMapScreen(olts: widget.olts, initialOltId: widget.olts.length > 1 ? null : _olt.id))),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Sp.lg),
      child: LayoutBuilder(builder: (context, c) {
        // عمودان على الهاتف — إلّا حين لا يتّسع عنوان أداةٍ أو سطرها في نصف العرض (أضيق شاشة بخطٍّ مكبّر: «ربط المش…») ⇒ عمودٌ واحد
        var cols = fiberWide(context) ? 4 : 2;
        if (cols == 2) {
          final need = texts
                  .map((x) => [fiberTextWidth(context, x.$1, AppType.bodyStrong()), fiberTextWidth(context, iso(x.$2), AppType.muted())]
                      .reduce((a, b) => a > b ? a : b))
                  .reduce((a, b) => a > b ? a : b) +
              36 + Sp.sm + 2 * Sp.md + 2;
          if (need > (c.maxWidth - Sp.sm) / 2) cols = 1;
        }
        final w = (c.maxWidth - Sp.sm * (cols - 1)) / cols;
        return Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [for (final i in items) SizedBox(width: w, child: i)]);
      }),
    );
  }

  Widget _footer() {
    final at = _m.lastOkAt;
    final every = _m.background ? 30 : 15;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.lg, Sp.lg, 0),
      child: Text(
        at == null
            ? tl('تتحدّث كلّ {0} ثانية', [every])
            : _m.stale
                ? tl('قراءة محفوظة من {0} · نقرأ الأولت الآن', [FiberText.when(at)])
                : tl('آخر قراءة {0} · تتحدّث كلّ {1} ثانية', [FiberText.clock(at, seconds: true), every]),
        textAlign: TextAlign.center,
        style: AppType.muted(color: AppColors.textMid),
      ),
    );
  }
}

/// يفتح شبكة الألياف لأولتات الحساب (من قسم الأجهزة).
Future<void> openFiberHome(BuildContext context, List<NetworkDevice> olts, {int? oltId}) async {
  if (olts.isEmpty) return;
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => FiberHomeScreen(olts: olts, initialOltId: oltId)));
}

/// الوكيل يرتّب الصناديق ويربط المشتركين بصلاحيّة «إدارة الأجهزة»؛ القراءة بصلاحيّة العرض.
bool fiberCanEdit() => Perms.has('devices.manage');
