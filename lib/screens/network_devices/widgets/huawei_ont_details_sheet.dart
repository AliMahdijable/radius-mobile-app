import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/huawei_cli.dart';
import '../../../api/huawei_cli_reads.dart';
import '../../../api/huawei_ont_rename.dart';
import '../../../api/vsol_olt_api.dart';
import '../../../core/util/bidi.dart';
import '../../../core/util/ip_input.dart';
import '../../../models/network_device.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'desk_device_kit.dart' show deskUptimeAr;
import 'huawei_fiber_sheet.dart' show HuaweiFiberView;

/// «التفاصيل من البدالة» لمشتركٍ على أولت هواوي (١٨ ديسمبر): اتّصاله بالإنترنت، منافذ راوتره، الأجهزة خلفه، ماكاته على البدالة،
/// جهازه، وسجلّ اتّصاله — بجلسة أوامر عرضٍ واحدة، والأقسام تظهر أوّلاً بأوّل. ولمن له «إدارة الأجهزة» ([canControl]): إطفاء
/// منفذٍ وتشغيله، ومسح ماكٍ من جدول البدالة — كلٌّ بتأكيد، ثمّ تُعاد القراءة.
class HuaweiOntDetailsSheet extends StatefulWidget {
  const HuaweiOntDetailsSheet(
      {super.key,
      required this.target,
      required this.onu,
      required this.who,
      this.canControl = false,
      this.onConfigChanged,
      this.scroll});

  final HuaweiCliTarget target;
  final VsolOnu onu;
  final String who;
  final bool canControl;

  /// بعد تغييرٍ يُكتب في إعداد البدالة (مفتاح منفذ) — اللوحة تحفظه.
  final VoidCallback? onConfigChanged;
  final ScrollController? scroll;

  static Future<void> show(BuildContext context,
          {required HuaweiCliTarget target,
          required VsolOnu onu,
          required String who,
          bool canControl = false,
          VoidCallback? onConfigChanged}) =>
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
          builder: (ctx, sc) => HuaweiOntDetailsSheet(
              target: target, onu: onu, who: who, canControl: canControl, onConfigChanged: onConfigChanged, scroll: sc),
        ),
      );

  /// سبب سقوطٍ كما يكتبه الجهاز ⇒ كلمة الوكيل؛ وما لا نعرفه يبقى كما هو.
  @visibleForTesting
  static String causeText(String cause) {
    final c = cause.toLowerCase();
    if (c.contains('deactivated')) return tl('عُطّل من البدالة');
    if (c.contains('re-register') || c.contains('reregister')) return tl('أُعيد تسجيله من البدالة');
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

/// سبب تعذّر قسمٍ بكلمة الوكيل. أمرٌ لا تعرفه نسخة البدالة («% Unknown command» — حيّاً ٢١ ديسمبر: `display mac-address ont` غائبٌ
/// عن MA5608T بنسخة 2013، قائمة «display mac-address ?» بلا ont) ليس عطلاً يُعاد: يُقال إنّ النسخة لا تعطيه، لا نصّ الخطأ الخامّ.
String huaweiSectionFailureText(String m) {
  final low = m.toLowerCase();
  if (low.contains('not online')) return tl('الجهاز غير متّصل الآن — لا يُقرأ هذا القسم');
  if (low.contains('unknown command')) return tl('نسخة برنامج هذه البدالة لا تعطي هذا القسم');
  return tl('تعذّرت قراءته: {0}', [m]);
}

class _HuaweiOntDetailsSheetState extends State<HuaweiOntDetailsSheet> {
  HuaweiOntDetails? _d;
  String? _error;
  bool _done = false;
  int _gen = 0;

  /// الأمر الجاري (`port-2` · `mac-…`) — لا أمرين معاً.
  String? _busy;

  /// نتيجة آخر أمر تحت سطر الحالة (رسائل الشريط السفليّ تختفي خلف الورقة).
  String? _note;
  bool _noteBad = false;

  /// «Ping من جهاز المشترك»: الهدف الجاري، وآخر نتيجة أو سبب فشلها، ووقتها.
  String? _pingTarget;
  HuaweiPingResult? _ping;
  String? _pingError;
  DateTime? _pingAt;

  /// الأهداف الثابتة: نقيس بها «الإنترنت يصل من جهاز المشترك؟».
  static const _internetTargets = ['8.8.8.8', '1.1.1.1'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// [keep]: تبقى القراءة السابقة ظاهرةً حتى تصل الجديدة (بعد أمر) بدل ورقةٍ فارغة ١٣ ثانية.
  Future<void> _load({bool keep = false}) async {
    final g = ++_gen;
    setState(() {
      if (!keep) _d = null;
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
        if (_note != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_note!,
                key: const ValueKey('ont-details-note'),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: AppType.microBold(color: _noteBad ? AppColors.error : AppColors.success)),
          ),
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
            key: const ValueKey('ont-details-ping'),
            icon: LucideIcons.radar300,
            title: tl('Ping من جهاز المشترك'),
            failure: null,
            loading: d.runState == null,
            child: d.runState == null ? null : _pingBox(d),
          ),
          _section(
            key: const ValueKey('ont-details-fiber'),
            icon: LucideIcons.cable300,
            title: tl('جودة الليف'),
            failure: d.failures['fiber'],
            loading: d.lineQuality == null,
            child: d.lineQuality == null ? null : HuaweiFiberView(q: d.lineQuality!),
          ),
          _section(
            key: const ValueKey('ont-details-ports'),
            icon: LucideIcons.ethernetPort300,
            title: tl('منافذ الراوتر'),
            failure: d.failures['ports'],
            loading: d.lanPorts == null,
            child: d.lanPorts == null ? null : _ports(d.lanPorts!, d.portSwitch),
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
            key: const ValueKey('ont-details-oltmacs'),
            icon: LucideIcons.listTree300,
            title: d.oltMacs == null ? tl('الماك على البدالة') : tl('الماك على البدالة ({0})', [d.oltMacs!.length]),
            failure: d.failures['oltMacs'],
            loading: d.oltMacs == null,
            child: d.oltMacs == null ? null : _oltMacs(d.oltMacs!),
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

  static String _failureText(String m) => huaweiSectionFailureText(m);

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

  /// بوّابة اتّصال الإنترنت القائم (PPPoE/DHCP) — هدفٌ يفرّق «خطّه لا يصل» عن «الإنترنت بعده».
  static String? _gatewayOf(List<HuaweiWan>? wans) {
    if (wans == null) return null;
    // بوّابةٌ = عنوان الجهاز نفسه (رأيناها في نسخٍ تعرض PPPoE هكذا) لا تقيس شيئاً.
    final up = [
      for (final w in wans)
        if (w.connected && w.gateway != null && w.gateway != w.ip && HuaweiOntPing.targetProblem(w.gateway!) == null) w
    ];
    if (up.isEmpty) return null;
    final internet = up.where((w) => (w.service ?? '').toUpperCase().contains('INTERNET'));
    return (internet.isNotEmpty ? internet.first : up.first).gateway;
  }

  Widget _pingBox(HuaweiOntDetails d) {
    if (!d.isOnline) {
      return Text(tl('الجهاز غير متّصل الآن — لا يُرسل منه Ping'), style: AppType.micro(color: AppColors.textMid));
    }
    final gw = _gatewayOf(d.wans);
    final running = _busy == 'ping';
    final free = _busy == null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(tl('يرسل جهاز المشترك أربع رسائل إلى العنوان ويُبلغ بما وصل — يفرّق بين عطلٍ قبل البيت وعطلٍ داخله.'),
          style: AppType.micro(color: AppColors.textMid)),
      const SizedBox(height: 8),
      Wrap(spacing: 6, runSpacing: 6, children: [
        _pill(const ValueKey('ont-ping-8.8.8.8'), isoJoin([tl('الإنترنت'), '8.8.8.8'], ' · '),
            free ? () => _runPing('8.8.8.8') : null),
        _pill(const ValueKey('ont-ping-1.1.1.1'), iso('1.1.1.1'), free ? () => _runPing('1.1.1.1') : null),
        if (gw != null)
          _pill(const ValueKey('ont-ping-gw'), isoJoin([tl('بوّابة اتّصاله'), gw], ' · '), free ? () => _runPing(gw) : null),
        _pill(const ValueKey('ont-ping-other'), tl('عنوانٌ آخر…'), free ? _askPingTarget : null),
      ]),
      if (running) ...[
        const SizedBox(height: 8),
        Row(children: [
          const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.5)),
          const SizedBox(width: 6),
          Expanded(
            child: Text(tl('يرسل من جهاز المشترك إلى {0}… حتى 20 ثانية', [iso(_pingTarget ?? '')]),
                maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid)),
          ),
        ]),
      ] else if (_pingError != null) ...[
        const SizedBox(height: 8),
        Text(_pingError!,
            key: const ValueKey('ont-ping-error'),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: AppType.microBold(color: AppColors.error)),
      ] else if (_ping != null)
        _pingResult(_ping!, gateway: gw),
    ]);
  }

  Widget _pill(Key key, String label, VoidCallback? onTap) => Material(
        color: Colors.transparent,
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(R.sm),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(R.sm),
              border: Border.all(color: onTap == null ? AppColors.border : AppColors.borderStrong),
            ),
            child: Text(label, style: AppType.microBold(color: onTap == null ? AppColors.textLow : AppColors.textHi)),
          ),
        ),
      );

  /// النتيجة بكلمة الوكيل: ما وصل، وزمنه، وماذا يعني.
  Widget _pingResult(HuaweiPingResult r, {String? gateway}) {
    final internet = _internetTargets.contains(r.target);
    final isGw = !internet && r.target == gateway;
    final (bg, border, fg, icon) = r.none
        ? (AppColors.dangerSoftBg, AppColors.dangerSoftBorder, AppColors.error, LucideIcons.circleX300)
        : r.partial
            ? (AppColors.warningSoftBg, AppColors.warningSoftBorder, AppColors.warning, LucideIcons.triangleAlert300)
            : (AppColors.successSoftBg, AppColors.successSoftBorder, AppColors.success, LucideIcons.circleCheck300);
    final head = r.none
        ? tl('لم تصل أيّ رسالة')
        : r.partial
            ? tl('وصلت {0} من {1} — فُقد {2}', [r.received!, r.sent!, iso('${r.lostPct}%')])
            : tl('وصلت الرسائل كلّها ({0} من {1})', [r.received!, r.sent!]);
    final advice = switch ((internet, isGw)) {
      (true, _) when r.none =>
        tl('الإنترنت لا يصل من جهاز المشترك — افحص اتّصاله بالإنترنت أعلاه، ثمّ الشبكة بعد البدالة.'),
      (true, _) when r.partial => tl('الخطّ متقطّع — افحص قوّة الإشارة وجودة الليف.'),
      (true, _) => tl('الإنترنت يصل من جهاز المشترك — إن اشتكى فالمشكلة داخل البيت غالباً (الواي فاي أو أجهزته).'),
      (_, true) when r.none => tl('بوّابة اتّصاله لا تردّ — العطل بين جهاز المشترك والشبكة.'),
      (_, true) when r.partial => tl('الخطّ متقطّع — افحص قوّة الإشارة وجودة الليف.'),
      (_, true) => tl('بوّابة اتّصاله تردّ — خطّه حتى الشبكة سليم.'),
      _ => null,
    };
    return Container(
      key: const ValueKey('ont-ping-result'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(R.sm),
        border: Border.all(color: border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 16, color: fg),
          const SizedBox(width: 6),
          Expanded(child: Text(head, style: AppType.microBold(color: fg))),
        ]),
        if (!r.none && r.minMs != null && r.maxMs != null && r.avgMs != null) ...[
          const SizedBox(height: 3),
          Text(tl('الزمن {0} · المعدّل {1}', [iso('${r.minMs}–${r.maxMs} ms'), iso('${r.avgMs} ms')]),
              style: AppType.micro(color: AppColors.textHi)),
        ],
        if (r.none && r.errorCode != null) ...[
          const SizedBox(height: 3),
          Text(tl('رمز البدالة: {0}', [iso(r.errorCode!)]), style: AppType.micro(color: AppColors.textMid)),
        ],
        if (advice != null) ...[
          const SizedBox(height: 3),
          Text(advice, style: AppType.micro(color: AppColors.textMid)),
        ],
        const SizedBox(height: 3),
        Text(
          isoJoin([tl('إلى {0}', [iso(r.target)]), if (_pingAt != null) HuaweiOntDetailsSheet.when(_pingAt!)], ' · '),
          style: AppType.micro(color: AppColors.textLow),
        ),
      ]),
    );
  }

  Future<void> _runPing(String ip) async {
    if (_busy != null) return;
    final o = widget.onu;
    setState(() {
      _busy = 'ping';
      _pingTarget = ip;
      _ping = null;
      _pingError = null;
    });
    try {
      final r = await HuaweiOntPing.ping(widget.target, slot: o.slot, port: o.ponPort, ontId: o.onuId, ip: ip);
      if (!mounted) return;
      setState(() {
        _ping = r;
        _pingAt = DateTime.now();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pingError = e is HuaweiCliException ? e.message : tl('تعذّر الـPing: {0}', [e]);
        _pingAt = DateTime.now();
      });
    } finally {
      if (mounted && _busy == 'ping') setState(() => _busy = null);
    }
  }

  Future<void> _askPingTarget() async {
    final ip = await showDialog<String>(context: context, builder: (_) => const HuaweiPingTargetDialog());
    if (ip == null || !mounted) return;
    await _runPing(ip);
  }

  Widget _ports(List<HuaweiLanPort> ports, Map<int, bool>? switches) {
    if (ports.isEmpty) return Text('—', style: AppType.micro(color: AppColors.textLow));
    final live = widget.canControl && _done && _busy == null;
    return Wrap(spacing: 6, runSpacing: 6, children: [
      for (final p in ports)
        () {
          final on = switches?[p.id] ?? true;
          final (bg, border, fg) = !on
              ? (AppColors.dangerSoftBg, AppColors.dangerSoftBorder, AppColors.error)
              : p.up
                  ? (AppColors.successSoftBg, AppColors.successSoftBorder, AppColors.success)
                  : (AppColors.surface, AppColors.border, AppColors.textMid);
          final label = !on
              ? tl('منفذ {0} · أُطفئ من البدالة', [p.id])
              : p.up
                  ? tl('منفذ {0} · {1}', [p.id, p.speedMbps != null ? '${p.speedMbps}M' : tl('يعمل')])
                  : tl('منفذ {0} · لا جهاز', [p.id]);
          final chip = Container(
            key: ValueKey('ont-lan-${p.id}'),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(R.sm),
              border: Border.all(color: border),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (_busy == 'port-${p.id}') ...[
                const SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.5)),
                const SizedBox(width: 4),
              ] else if (widget.canControl) ...[
                Icon(on ? LucideIcons.power300 : LucideIcons.powerOff300, size: 12, color: fg),
                const SizedBox(width: 4),
              ],
              Text(label, style: AppType.microBold(color: fg)),
            ]),
          );
          if (!widget.canControl) return chip;
          return Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(R.sm),
              onTap: live ? () => _togglePort(p, on) : null,
              child: chip,
            ),
          );
        }(),
    ]);
  }

  Widget _oltMacs(List<HuaweiOltMac> macs) {
    if (macs.isEmpty) {
      return Text(tl('لا ماك لهذا المشترك في جدول البدالة الآن'), style: AppType.micro(color: AppColors.textMid));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final m in macs)
        Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Row(children: [
            Expanded(
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: SelectableText(m.colon,
                    textAlign: TextAlign.right, style: AppType.microBold(color: AppColors.textHi)),
              ),
            ),
            const SizedBox(width: 8),
            Text(isoJoin(['VLAN ${m.vlan}', if (m.type != null) m.type!], ' · '),
                style: AppType.micro(color: AppColors.textMid)),
            if (widget.canControl) ...[
              const SizedBox(width: 4),
              if (_busy == 'mac-${m.mac}')
                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              else
                TextButton(
                  key: ValueKey('oltmac-clear-${m.mac}'),
                  onPressed: _done && _busy == null ? () => _clearMac(m) : null,
                  child: Text(tl('مسح')),
                ),
            ],
          ]),
        ),
    ]);
  }

  Future<bool> _confirm(String title, String body, String label, Color color) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tl('إلغاء'))),
            FilledButton(
              key: const ValueKey('ont-details-confirm'),
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(backgroundColor: color),
              child: Text(label),
            ),
          ],
        ),
      ) ==
      true;

  /// أمرٌ ⇒ نتيجته تحت سطر الحالة ⇒ قراءةٌ جديدة تُبقي السابقة ظاهرة.
  Future<void> _act(String key, Future<void> Function() run, String ok) async {
    if (_busy != null) return;
    setState(() {
      _busy = key;
      _note = null;
    });
    try {
      await run();
      if (!mounted) return;
      setState(() {
        _note = ok;
        _noteBad = false;
        _busy = null;
      });
      await _load(keep: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _note = e is HuaweiCliException ? e.message : tl('تعذّر تنفيذ الأمر: {0}', [e]);
        _noteBad = true;
      });
    } finally {
      if (mounted && _busy == key) setState(() => _busy = null);
    }
  }

  Future<void> _togglePort(HuaweiLanPort p, bool switchedOn) async {
    final o = widget.onu;
    final off = switchedOn;
    final ok = await _confirm(
      off ? tl('إطفاء المنفذ {0}؟', [p.id]) : tl('تشغيل المنفذ {0}؟', [p.id]),
      off
          ? (p.up
              ? tl('عليه جهازٌ يعمل الآن — ينقطع ما عليه حتى تشغّله من هنا.')
              : tl('لا جهاز عليه الآن — لن يعمل ما يُوصَل به حتى تشغّله من هنا.'))
          : tl('يعود المنفذ للعمل.'),
      off ? tl('إطفاء') : tl('تشغيل'),
      off ? AppColors.error : AppColors.success,
    );
    if (!ok || !mounted) return;
    await _act(
      'port-${p.id}',
      () async {
        await HuaweiOntCommand.lanPort(widget.target, slot: o.slot, port: o.ponPort, ontId: o.onuId, eth: p.id, on: !off);
        widget.onConfigChanged?.call();
      },
      off ? tl('أُطفئ المنفذ {0}', [p.id]) : tl('شُغّل المنفذ {0}', [p.id]),
    );
  }

  Future<void> _clearMac(HuaweiOltMac m) async {
    final ok = await _confirm(
      tl('مسح الماك من البدالة؟'),
      tl('يُمسح من جدول البدالة ويُتعلَّم من جديد مع أوّل حركة — يفيد بعد تبديل الراوتر أو نقله.'),
      tl('مسح'),
      AppColors.warning,
    );
    if (!ok || !mounted) return;
    await _act('mac-${m.mac}', () => HuaweiOntCommand.clearMac(widget.target, mac: m.mac, vlan: m.vlan),
        tl('مُسح الماك {0}', [iso(m.colon)]));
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

/// نافذة «عنوانٌ آخر» لـPing من جهاز المشترك: عنوان IPv4 بلوحة الأرقام (النقطة والأرقام العربيّة تُطبَّع). تُرجع العنوان المعياريّ.
class HuaweiPingTargetDialog extends StatefulWidget {
  const HuaweiPingTargetDialog({super.key});

  @override
  State<HuaweiPingTargetDialog> createState() => _HuaweiPingTargetDialogState();
}

class _HuaweiPingTargetDialogState extends State<HuaweiPingTargetDialog> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final why = HuaweiOntPing.targetProblem(_c.text);
    return AlertDialog(
      title: Text(tl('Ping إلى عنوانٍ آخر')),
      content: Directionality(
        textDirection: TextDirection.ltr,
        child: TextField(
          key: const ValueKey('ont-ping-field'),
          controller: _c,
          autofocus: true,
          keyboardType: ipKeyboard,
          inputFormatters: const [IpInputFormatter()],
          textAlign: TextAlign.left,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(hintText: '8.8.4.4', errorText: _c.text.isEmpty ? null : why),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tl('إلغاء'))),
        FilledButton(
          key: const ValueKey('ont-ping-go'),
          onPressed: why != null ? null : () => Navigator.pop(context, HuaweiOntPing.normalizeIp(_c.text)),
          child: Text(tl('إرسال')),
        ),
      ],
    );
  }
}

/// نافذة «تسمية المشترك على البدالة»: الاسم الحاليّ للتعديل، و«حفظ» معطّلٌ بلا تغيير أو لاسمٍ لا تقبله البدالة. تُرجع الاسم المطبَّع.
class HuaweiRenameDialog extends StatefulWidget {
  const HuaweiRenameDialog({super.key, required this.current, required this.subtitle});
  final String current;
  final String subtitle;

  @override
  State<HuaweiRenameDialog> createState() => _HuaweiRenameDialogState();
}

class _HuaweiRenameDialogState extends State<HuaweiRenameDialog> {
  late final TextEditingController _c = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final why = HuaweiOntRename.problem(_c.text);
    final same = HuaweiOntRename.normalize(_c.text) == HuaweiOntRename.normalize(widget.current);
    return AlertDialog(
      title: Text(tl('تسمية المشترك على البدالة')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Directionality(
          textDirection: TextDirection.ltr,
          child: Text(widget.subtitle, textAlign: TextAlign.right, style: AppType.micro(color: AppColors.textMid)),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('ont-rename-field'),
          controller: _c,
          autofocus: true,
          maxLines: 1,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: tl('الاسم'), errorText: _c.text.isEmpty ? null : why),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tl('إلغاء'))),
        FilledButton(
          key: const ValueKey('ont-rename-save'),
          onPressed: why != null || same ? null : () => Navigator.pop(context, HuaweiOntRename.normalize(_c.text)),
          child: Text(tl('حفظ')),
        ),
      ],
    );
  }
}
