import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/huawei_cli.dart';
import '../../../api/huawei_cli_reads.dart';
import '../../../api/vsol_olt_api.dart';
import '../../../core/util/bidi.dart';
import '../../../models/network_device.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'desk_device_kit.dart' show deskUptimeAr;

/// «التفاصيل من البدالة» لمشتركٍ على أولت هواوي (١٨ ديسمبر): اتّصاله بالإنترنت، منافذ راوتره، الأجهزة خلفه، جهازه، وسجلّ
/// اتّصاله — بجلسة أوامر عرضٍ واحدة (`display` وحدها، لا تعديل)، والأقسام تظهر أوّلاً بأوّل.
class HuaweiOntDetailsSheet extends StatefulWidget {
  const HuaweiOntDetailsSheet({super.key, required this.target, required this.onu, required this.who, this.scroll});

  final HuaweiCliTarget target;
  final VsolOnu onu;
  final String who;
  final ScrollController? scroll;

  static Future<void> show(BuildContext context,
          {required HuaweiCliTarget target, required VsolOnu onu, required String who}) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        barrierColor: AppColors.scrim,
        builder: (ctx) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.85,
          minChildSize: 0.4,
          maxChildSize: 0.95,
          builder: (ctx, sc) => HuaweiOntDetailsSheet(target: target, onu: onu, who: who, scroll: sc),
        ),
      );

  /// سبب سقوطٍ كما يكتبه الجهاز ⇒ كلمة الوكيل؛ وما لا نعرفه يبقى كما هو.
  @visibleForTesting
  static String causeText(String cause) {
    final c = cause.toLowerCase();
    if (c.contains('deactivated')) return tl('عُطّل من البدالة');
    if (c.contains('reset by ont command')) return tl('أُعيد تشغيله من جهازه');
    if (c.contains('reset')) return tl('أُعيد تشغيله من البدالة');
    if (c.contains('dying-gasp') || c.contains('dying gasp')) return tl('انقطعت الكهرباء عنه');
    if (c.contains('los') || c.contains('lob') || c.contains('lof') || c.contains('fiber')) return tl('انقطع الليف');
    if (c.contains('deleted')) return tl('حُذف من البدالة');
    return cause;
  }

  /// «18/12 15:00» بتوقيت الهاتف.
  static String when(DateTime t) {
    final l = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${l.day}/${l.month} ${two(l.hour)}:${two(l.minute)}';
  }

  @override
  State<HuaweiOntDetailsSheet> createState() => _HuaweiOntDetailsSheetState();
}

class _HuaweiOntDetailsSheetState extends State<HuaweiOntDetailsSheet> {
  HuaweiOntDetails? _d;
  String? _error;
  bool _done = false;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final g = ++_gen;
    setState(() {
      _d = null;
      _error = null;
      _done = false;
    });
    final o = widget.onu;
    try {
      final d = await HuaweiOltReads.ontDetails(widget.target, slot: o.slot, port: o.ponPort, ontId: o.onuId,
          onPartial: (p) {
        if (mounted && g == _gen) setState(() => _d = p);
      });
      if (!mounted || g != _gen) return;
      setState(() {
        _d = d;
        _done = true;
      });
    } catch (e) {
      if (!mounted || g != _gen) return;
      setState(() {
        _error = e is HuaweiCliException ? e.message : tl('تعذّرت القراءة: {0}', [e]);
        _done = true;
      });
    }
  }

  @override
  void dispose() {
    _gen++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.onu;
    final d = _d;
    return ListView(
      controller: widget.scroll,
      padding: const EdgeInsets.fromLTRB(Sp.md, 0, Sp.md, Sp.lg),
      children: [
        Text(widget.who, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.sheetTitle()),
        const SizedBox(height: 2),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Text('${o.label}${o.serial != null ? ' · SN ${o.serial}' : ''}',
              textAlign: TextAlign.right, style: AppType.micro(color: AppColors.textMid)),
        ),
        const SizedBox(height: 10),
        _statusLine(d),
        if (_error != null) ...[
          const SizedBox(height: 10),
          _errorCard(_error!),
        ],
        if (d != null) ...[
          _section(
            key: const ValueKey('ont-details-wan'),
            icon: LucideIcons.globe300,
            title: tl('الاتّصال بالإنترنت'),
            failure: d.failures['wan'],
            loading: d.wans == null,
            child: d.wans == null ? null : _wans(d.wans!),
          ),
          _section(
            key: const ValueKey('ont-details-ports'),
            icon: LucideIcons.ethernetPort300,
            title: tl('منافذ الراوتر'),
            failure: d.failures['ports'],
            loading: d.lanPorts == null,
            child: d.lanPorts == null ? null : _ports(d.lanPorts!),
          ),
          _section(
            key: const ValueKey('ont-details-macs'),
            icon: LucideIcons.monitorSmartphone300,
            title: d.macs == null ? tl('الأجهزة خلفه') : tl('الأجهزة خلفه ({0})', [d.macs!.length]),
            failure: d.failures['macs'],
            loading: d.macs == null,
            child: d.macs == null ? null : _macs(d.macs!),
          ),
          _section(
            key: const ValueKey('ont-details-device'),
            icon: LucideIcons.router300,
            title: tl('جهاز المشترك'),
            failure: d.failures['info'],
            loading: false,
            child: _device(d),
          ),
          _section(
            key: const ValueKey('ont-details-history'),
            icon: LucideIcons.history300,
            title: tl('سجلّ الاتّصال'),
            failure: d.failures['history'],
            loading: d.history == null,
            child: d.history == null ? null : _history(d.history!),
          ),
        ],
      ],
    );
  }

  Widget _statusLine(HuaweiOntDetails? d) {
    if (d == null && !_done) {
      return Row(children: [
        const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
        const SizedBox(width: 8),
        Expanded(child: Text(tl('يقرأ من البدالة…'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.muted())),
      ]);
    }
    if (d == null) return const SizedBox.shrink();
    final on = d.isOnline;
    final text = on
        ? (d.online != null ? tl('متّصل منذ {0}', [deskUptimeAr(d.online!)]) : tl('متّصل'))
        : tl('غير متّصل');
    return Row(children: [
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: on ? AppColors.success : AppColors.textLow, shape: BoxShape.circle),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.bodyBold(color: on ? AppColors.success : AppColors.textMid)),
      ),
      if (!_done) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
      if (_done)
        IconButton(
          key: const ValueKey('ont-details-refresh'),
          tooltip: tl('تحديث'),
          icon: Icon(LucideIcons.refreshCw300, size: 18, color: AppColors.textMid),
          onPressed: _load,
        ),
    ]);
  }

  Widget _errorCard(String message) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.dangerSoftBg,
          borderRadius: BorderRadius.circular(R.sm),
          border: Border.all(color: AppColors.dangerSoftBorder),
        ),
        child: Row(children: [
          Expanded(
            child: Text(message,
                maxLines: 4, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.dangerOnSoft)),
          ),
          TextButton(onPressed: _load, child: Text(tl('إعادة المحاولة'))),
        ]),
      );

  Widget _section({
    required Key key,
    required IconData icon,
    required String title,
    required String? failure,
    required bool loading,
    required Widget? child,
  }) =>
      Container(
        key: key,
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
        decoration: BoxDecoration(
          color: AppColors.surfaceSunken,
          borderRadius: BorderRadius.circular(R.sm),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(icon, size: 16, color: AppColors.textMid),
            const SizedBox(width: 6),
            Expanded(
              child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.labelBold()),
            ),
          ]),
          const SizedBox(height: 6),
          if (failure != null)
            Text(_failureText(failure), style: AppType.micro(color: AppColors.textMid))
          else if (child != null)
            child
          else if (loading && !_done)
            Text(tl('يقرأ…'), style: AppType.micro(color: AppColors.textLow))
          else
            Text('—', style: AppType.micro(color: AppColors.textLow)),
        ]),
      );

  static String _failureText(String m) {
    if (m.toLowerCase().contains('not online')) return tl('الجهاز غير متّصل الآن — لا يُقرأ هذا القسم');
    return tl('تعذّرت قراءته: {0}', [m]);
  }

  Widget _ltr(String text, {TextStyle? style, int maxLines = 2}) => Directionality(
        textDirection: TextDirection.ltr,
        child: Text(text, maxLines: maxLines, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: style),
      );

  static String _statusAr(HuaweiWan w) => switch (w.status?.toLowerCase()) {
        'connected' => tl('متّصل'),
        'disconnected' => tl('غير متّصل'),
        'connecting' => tl('يتّصل…'),
        null => '—',
        _ => w.status!,
      };

  Widget _wans(List<HuaweiWan> wans) {
    if (wans.isEmpty) return Text(tl('لا اتّصال مُعدّ على الجهاز'), style: AppType.micro(color: AppColors.textMid));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final w in wans)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: w.connected ? AppColors.success : AppColors.error,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  [w.access ?? w.connection ?? w.name, _statusAr(w)].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.microBold(color: w.connected ? AppColors.success : AppColors.error),
                ),
              ),
            ]),
            const SizedBox(height: 2),
            _ltr(
              [
                if (w.ip != null) 'IP ${w.ip}',
                if (w.gateway != null) 'GW ${w.gateway}',
                if (w.vlan != null) 'VLAN ${w.vlan}',
                if (w.nat == true) 'NAT',
              ].join(' · '),
              style: AppType.micro(color: AppColors.textHi),
            ),
            _ltr('${w.name}${w.mac != null ? ' · ${w.mac}' : ''}', style: AppType.micro(color: AppColors.textMid)),
          ]),
        ),
    ]);
  }

  Widget _ports(List<HuaweiLanPort> ports) {
    if (ports.isEmpty) return Text('—', style: AppType.micro(color: AppColors.textLow));
    return Wrap(spacing: 6, runSpacing: 6, children: [
      for (final p in ports)
        Container(
          key: ValueKey('ont-lan-${p.id}'),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: p.up ? AppColors.successSoftBg : AppColors.surface,
            borderRadius: BorderRadius.circular(R.sm),
            border: Border.all(color: p.up ? AppColors.successSoftBorder : AppColors.border),
          ),
          child: Text(
            p.up
                ? tl('منفذ {0} · {1}', [p.id, p.speedMbps != null ? '${p.speedMbps}M' : tl('يعمل')])
                : tl('منفذ {0} · مطفأ', [p.id]),
            style: AppType.microBold(color: p.up ? AppColors.success : AppColors.textMid),
          ),
        ),
    ]);
  }

  Widget _macs(List<HuaweiMacEntry> macs) {
    if (macs.isEmpty) return Text(tl('لا جهاز ظاهر خلفه الآن'), style: AppType.micro(color: AppColors.textMid));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final m in macs)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(children: [
            Expanded(
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: SelectableText(m.colon, textAlign: TextAlign.right, style: AppType.microBold(color: AppColors.textHi)),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              isoJoin([
                if (m.portId != null) tl('منفذ {0}', [m.portId!]) else m.portType,
                if (m.vlan != null) 'VLAN ${m.vlan}',
              ], ' · '),
              style: AppType.micro(color: AppColors.textMid),
            ),
          ]),
        ),
    ]);
  }

  Widget _device(HuaweiOntDetails d) {
    // ⚠️ القيم المختلطة (عربيّ + أرقام) بعزلٍ لكلّ مقطع لا بصندوقٍ يساريّ: «496 م» و«منذ 20 يوماً · 27/11 19:52» كانت تنقلب.
    final rows = <(String, String)>[
      if (d.model != null || d.equipmentId != null) (tl('الطراز'), iso(d.model ?? d.equipmentId!)),
      if (d.software != null) (tl('النسخة'), iso(d.software!)),
      if (d.cpuPct != null || d.memPct != null)
        (
          tl('المعالج والذاكرة'),
          isoJoin([if (d.cpuPct != null) 'CPU ${d.cpuPct}%', if (d.memPct != null) 'RAM ${d.memPct}%'], ' · '),
        ),
      if (d.tempC != null) (tl('الحرارة'), iso('${d.tempC}°C')),
      if (d.distanceM != null) (tl('المسافة'), tl('{0} م', [d.distanceM!])),
      if (d.lastDyingGasp != null)
        (
          tl('آخر انقطاع كهرباء'),
          isoJoin([NetworkDeviceLabels.since(d.lastDyingGasp) ?? '', HuaweiOntDetailsSheet.when(d.lastDyingGasp!)], ' · '),
        ),
      if (d.lineProfile != null || d.serviceProfile != null)
        (tl('الملفّ'), isoJoin([d.lineProfile ?? '', d.serviceProfile ?? ''], ' · ')),
    ];
    if (rows.isEmpty) {
      return Text(_done ? '—' : tl('يقرأ…'), style: AppType.micro(color: AppColors.textLow));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (label, value) in rows)
        Padding(
          padding: const EdgeInsets.only(bottom: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 110, child: Text(label, style: AppType.micro(color: AppColors.textMid))),
            Expanded(
              child: Text(value, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.microBold(color: AppColors.textHi)),
            ),
          ]),
        ),
    ]);
  }

  Widget _history(List<HuaweiRegisterEntry> h) {
    if (h.isEmpty) return Text('—', style: AppType.micro(color: AppColors.textLow));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final e in h.take(8))
        Padding(
          padding: const EdgeInsets.only(bottom: 5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (e.up != null)
              Text(tl('اتّصل {0}', [iso(HuaweiOntDetailsSheet.when(e.up!))]),
                  style: AppType.microBold(color: AppColors.textHi)),
            if (e.down != null)
              Text(
                e.cause != null
                    ? tl('انقطع {0} · {1}',
                        [iso(HuaweiOntDetailsSheet.when(e.down!)), iso(HuaweiOntDetailsSheet.causeText(e.cause!))])
                    : tl('انقطع {0}', [iso(HuaweiOntDetailsSheet.when(e.down!))]),
                style: AppType.micro(color: AppColors.textMid),
              )
            else if (e.up != null)
              Text(tl('ما زال متّصلاً'), style: AppType.micro(color: AppColors.success)),
          ]),
        ),
    ]);
  }
}
