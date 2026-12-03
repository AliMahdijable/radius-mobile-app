import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/network_devices_api.dart';
import '../../../api/sector_flow_session.dart';
import '../../../api/subscribers_api.dart' show OnlineSessionInfo;
import '../../../core/platform/desktop_layout.dart';
import '../../../core/widgets/app_sheet.dart';
import '../../../core/widgets/design_sheet.dart';
import '../../../core/widgets/permission_locked.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../models/network_device.dart';
import '../../../services/device_read_health.dart';
import '../../../services/permissions_service.dart';
import '../../../services/sector_flow.dart';
import '../../../services/sector_flow_controller.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../subscribers/subscriber_detail_screen.dart';
import '../widgets/_grade.dart';
import '../widgets/device_ip_link.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «وضع التوزيع» — السكتر كنقطة توزيع (٢٩ نوفمبر، المالك: «وضع ثاني غير الوضع الافتراضي يشوف منه الوكيل السكتر كنقطة توزيع
/// والمتصلين كيف يمر الترفك عدهم ومعدل الاستجابه والاشاره وال ccq»).
///
/// أعلاه: تحميل المشتركين ورفعهم الآن ومعدّلات إشارتهم. تحته كلّ متّصل بسطر: تحميله ورفعه ونسبة استخدامه وإشارته
/// (TX أوّلاً: كيف يستقبل المشتركُ السكتر) وCCQ واستجابته. التسميات بمصطلحات الشبكات (المالك ٢٩ نوفمبر: «التحميل الرفع افضل
/// استخدم كلمات شبكات»). النقر يفتح تفاصيله: فتح المشترك، والفصل من السكتر.
///
/// جلسةٌ واحدة معمَّرة على السكتر ([SectorFlowController]) — واللوحة الافتراضيّة لا تُعرض معه فلا جلستان على الجهاز.
class SectorFlowView extends StatefulWidget {
  const SectorFlowView({super.key, required this.device});

  final NetworkDevice device;

  /// للاختبار واللقطات: جلسةٌ ودليلٌ جاهزان بدل الجهاز وقائمة الحساب.
  @visibleForTesting
  static Future<SectorFlowSession> Function(NetworkDevice d)? debugOpen;
  @visibleForTesting
  static Future<FlowDirectory> Function()? debugDirectory;
  @visibleForTesting
  static DateTime Function()? debugClock;

  /// للاختبار: قائمة المتّصلين («IP الجلسة») بدل الخادم.
  @visibleForTesting
  static Future<Map<String, OnlineSessionInfo>?> Function()? debugLoadOnline;

  /// جهازٌ يقرؤه هذا الوضع: راديو مايكروتك أو يوبيكويتي ببيانات دخولٍ وطريق أوامر (لا SNMP).
  static bool supports(NetworkDevice d) {
    if (!d.hasCredentials) return false;
    if (d.brand == 'mikrotik') return d.protocol != 'snmp';
    if (d.brand == 'ubnt') return d.protocol == null || d.protocol == 'api' || d.protocol == 'ssh';
    return false;
  }

  @override
  State<SectorFlowView> createState() => _SectorFlowViewState();
}

class _SectorFlowViewState extends State<SectorFlowView> {
  late final SectorFlowController _c;
  FlowSort _sort = FlowSort.traffic;

  NetworkDevice get _d => widget.device;

  @override
  void initState() {
    super.initState();
    _c = SectorFlowController(
        open: _open,
        loadDirectory: SectorFlowView.debugDirectory,
        loadOnline: SectorFlowView.debugLoadOnline,
        clock: SectorFlowView.debugClock)
      ..addListener(_reportHealth)
      ..start();
  }

  int _reported = 0;

  /// قراءة هذا الوضع تبلّغ «صحّة القراءة» كما تفعل اللوحة الافتراضيّة: نجاحها يمسح «تأكّد من الإعدادات» في رأس الصفحة، وتعثّرها يقوله.
  void _reportHealth() {
    if (_c.attempts == _reported) return;
    _reported = _c.attempts;
    if (_c.lastReadOk) {
      DeviceReadHealth.instance.ok(_d.id);
    } else {
      DeviceReadHealth.instance.failed(_d.id, _c.error ?? tl('تعذّرت قراءة السكتر'));
    }
  }

  Future<SectorFlowSession> _open() async {
    final fake = SectorFlowView.debugOpen;
    if (fake != null) return fake(_d);
    final creds = await NetworkDevicesApi.getCredentials(_d.id);
    if (_d.brand == 'mikrotik') {
      return MikrotikFlowSession.open(ip: _d.ip, protocol: _d.protocol, apiPort: _d.apiPort, creds: creds);
    }
    return UbntFlowSession.open(
      ip: _d.ip,
      port: _d.apiPort ?? 22,
      user: (creds['user'] ?? '').toString(),
      pass: (creds['pass'] ?? '').toString(),
    );
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final snap = _c.snapshot;
        if (snap == null) {
          return _c.phase == FlowPhase.failed ? _failed() : _connecting();
        }
        final peers = snap.sorted(_sort);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          _summary(snap),
          if (_c.stale || _c.phase == FlowPhase.failed) ...[const SizedBox(height: Sp.sm), _staleNote()],
          const SizedBox(height: Sp.md),
          if (peers.isEmpty)
            _empty()
          else ...[
            _sortBar(),
            const SizedBox(height: Sp.sm),
            for (final p in peers) _PeerRow(peer: p, ratesReady: snap.ratesReady, kick: _c.kickOf(p.mac), onTap: () => _openPeer(p)),
          ],
        ]);
      },
    );
  }

  // ───────────── الحالات ─────────────

  Widget _box({required Widget child}) => Container(
        padding: const EdgeInsets.all(Sp.lg),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.card),
          border: Border.all(color: AppColors.border),
        )),
        child: child,
      );

  Widget _connecting() => _box(
        child: Row(children: [
          const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Text(tl('يقرأ متّصلي السكتر…'), style: AppType.body(color: AppColors.textMid), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ]),
      );

  Widget _failed() => _box(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(LucideIcons.circleAlert300, size: 18, color: AppColors.error),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Text(_c.error ?? tl('تعذّرت قراءة السكتر'),
                  key: const ValueKey('flow-error'), style: AppType.body(color: AppColors.textHi), maxLines: 4, overflow: TextOverflow.ellipsis),
            ),
          ]),
          const SizedBox(height: Sp.md),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const ValueKey('flow-retry'),
              onPressed: _c.retry,
              icon: const Icon(LucideIcons.refreshCw300, size: 16),
              label: Text(tl('إعادة المحاولة')),
            ),
          ),
        ]),
      );

  Widget _staleNote() => Container(
        key: const ValueKey('flow-stale'),
        padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
        decoration: BoxDecoration(
          color: AppTone.warning.softBg,
          borderRadius: BorderRadius.circular(R.md),
          border: Border.all(color: AppTone.warning.softBorder),
        ),
        child: Row(children: [
          Icon(LucideIcons.triangleAlert300, size: 15, color: AppTone.warning.onSoft),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              _c.phase == FlowPhase.failed ? tl('توقّف التحديث — {0}', [_c.error ?? tl('تعذّرت قراءة السكتر')]) : tl('تعذّر آخر تحديث — المعروض آخر قراءةٍ سليمة'),
              style: AppType.muted(color: AppTone.warning.onSoft),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (_c.phase == FlowPhase.failed) ...[
            const SizedBox(width: Sp.sm),
            InkWell(
              key: const ValueKey('flow-retry'),
              onTap: _c.retry,
              child: Padding(
                padding: const EdgeInsets.all(Sp.xs),
                child: Icon(LucideIcons.refreshCw300, size: 16, color: AppTone.warning.onSoft),
              ),
            ),
          ],
        ]),
      );

  Widget _empty() => _box(
        child: Row(children: [
          Icon(LucideIcons.users300, size: 18, color: AppColors.textLow),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Text(tl('لا متّصلين على هذا السكتر الآن'),
                key: const ValueKey('flow-empty'), style: AppType.body(color: AppColors.textMid), maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
        ]),
      );

  // ───────────── الملخّص: السكتر كنقطة توزيع ─────────────

  Widget _summary(FlowSnapshot s) {
    final pending = !s.ratesReady;
    return Container(
      key: const ValueKey('flow-summary'),
      padding: const EdgeInsets.all(Sp.md),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Container(
            width: H.iconBox,
            height: H.iconBox,
            decoration: BoxDecoration(color: AppColors.brandSoftBg, borderRadius: BorderRadius.circular(R.icon)),
            child: Icon(LucideIcons.radioTower300, size: 20, color: AppColors.brand),
          ),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(tl('نقطة التوزيع'), style: AppType.cardTitleBold(color: AppColors.textHi), maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 2),
              Text(
                tl('المتّصلون: {0}{1}', [s.count, _c.via == null ? '' : tl(' · عبر {0}', [_c.via])]),
                key: const ValueKey('flow-count'),
                style: AppType.muted(color: AppColors.textMid),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ]),
          ),
        ]),
        const SizedBox(height: Sp.md),
        Row(children: [
          Expanded(
            child: _totalTile(tl('التحميل'), FlowText.rate(s.totalDownBps, pending: pending), LucideIcons.arrowDown300, AppTone.success,
                const ValueKey('flow-total-down')),
          ),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: _totalTile(tl('الرفع'), FlowText.rate(s.totalUpBps, pending: pending), LucideIcons.arrowUp300, AppTone.info,
                const ValueKey('flow-total-up')),
          ),
        ]),
        if (s.count > 0) ...[
          const SizedBox(height: Sp.md),
          Wrap(spacing: Sp.x6, runSpacing: Sp.x6, children: [
            if (s.avgSignal != null) _Pill(tl('معدّل الإشارة'), '${s.avgSignal} dBm', Grade.signal(s.avgSignal)),
            if (s.worstSignal != null && s.count > 1) _Pill(tl('أضعف إشارة'), '${s.worstSignal} dBm', Grade.signal(s.worstSignal)),
            if (s.avgCcq != null) _Pill('CCQ', '${s.avgCcq}%', Grade.percentHigherBetter(s.avgCcq)),
            if (s.avgLatencyMs != null) _Pill(tl('الاستجابة'), FlowText.latency(s.avgLatencyMs), _latencyTone(s.avgLatencyMs, false)),
          ]),
        ],
      ]),
    );
  }

  Widget _totalTile(String label, String value, IconData icon, AppTone tone, Key key) => Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
        decoration: BoxDecoration(color: AppColors.surfaceSunken, borderRadius: BorderRadius.circular(R.md)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Icon(icon, size: 13, color: tone.fill),
            const SizedBox(width: Sp.xs),
            Expanded(child: Text(label, style: AppType.micro(color: AppColors.textMid), maxLines: 1, overflow: TextOverflow.ellipsis)),
          ]),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(value, key: key, textDirection: TextDirection.ltr, style: AppType.statValue(color: AppColors.textHi), maxLines: 1),
          ),
        ]),
      );

  // ───────────── الترتيب ─────────────

  Widget _sortBar() => Wrap(spacing: Sp.x6, runSpacing: Sp.x6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text(tl('رتّب حسب'), style: AppType.muted(color: AppColors.textLow)),
        for (final s in FlowSort.values) _sortChip(s),
      ]);

  Widget _sortChip(FlowSort s) {
    final on = _sort == s;
    return InkWell(
      key: ValueKey('flow-sort-${s.name}'),
      borderRadius: BorderRadius.circular(R.pill),
      onTap: () => setState(() => _sort = s),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: Look.decor(BoxDecoration(
          color: on ? AppColors.brand : AppColors.surface,
          borderRadius: BorderRadius.circular(R.pill),
          border: Border.all(color: on ? AppColors.brand : AppColors.controlBorder),
        )),
        child: Text(s.label, style: AppType.pillLabel(color: on ? AppColors.onBrand : AppColors.textMid)),
      ),
    );
  }

  // ───────────── تفاصيل متّصل + الفصل ─────────────

  Future<void> _openPeer(FlowPeer p) async {
    // «IP الجلسة» من قائمة المتّصلين الآن، ثمّ كلّ نصف دقيقة والورقة مفتوحة (فصلٌ أو إعادة اتّصال تغيّر العنوان)
    _c.watchSessions(true);
    try {
      await showAppSheet<void>(
        context: context,
        backgroundColor: Colors.transparent,
        barrierColor: AppColors.scrim,
        isScrollControlled: true,
        builder: (ctx) => AnimatedBuilder(
          animation: _c,
          builder: (ctx, _) {
            // اللقطة تتجدّد والورقة مفتوحة: أرقامه الحيّة لا لقطة لحظة النقر
            final live = _c.snapshot?.peers.where((x) => x.mac == p.mac).firstOrNull;
            return _PeerSheet(
              peer: live ?? p,
              gone: live == null,
              ratesReady: _c.snapshot?.ratesReady ?? false,
              kick: _c.kickOf(p.mac),
              hasSubscriber: _c.subscriberOf(live ?? p) != null,
              session: _c.sessionIpOf(live ?? p),
              canKick: Perms.has('devices.manage'),
              onOpenSubscriber: () => _openSubscriber(ctx, live ?? p),
              onKick: () => _confirmKick(ctx, live ?? p),
            );
          },
        ),
      );
    } finally {
      _c.watchSessions(false);
    }
  }

  Future<void> _openSubscriber(BuildContext sheetCtx, FlowPeer p) async {
    final sub = _c.subscriberOf(p);
    if (sub == null) return;
    final nav = Navigator.of(context);
    Navigator.of(sheetCtx).pop();
    await nav.push(MaterialPageRoute<void>(builder: (_) => SubscriberDetailScreen(sub: sub)));
  }

  Future<void> _confirmKick(BuildContext sheetCtx, FlowPeer p) async {
    if (!Perms.has('devices.manage')) {
      showNoPermission(sheetCtx, action: true);
      return;
    }
    final hint = _c.kickReturnHint;
    final ok = await showDialog<bool>(
      context: sheetCtx,
      builder: (ctx) => AlertDialog(
        icon: Icon(LucideIcons.unplug300, color: AppColors.warning, size: 30),
        title: Text(tl('فصل المتّصل من السكتر')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tl('سيُفصل «{0}» من السكتر الآن{1}.', [p.title, hint.isEmpty ? '' : tl('، و{0}', [hint])])),
          const SizedBox(height: Sp.sm),
          Text(p.mac, textDirection: TextDirection.ltr, style: AppType.muted(color: AppColors.textMid)),
          if (p.userApprox) ...[
            const SizedBox(height: Sp.sm),
            Text(tl('الاسم مطابقةٌ تقريبيّة بالماك — تأكّد من الماك قبل الفصل.'), style: AppType.muted(color: AppTone.warning.onSoft)),
          ],
          const SizedBox(height: Sp.sm),
          Text(tl('الفصل لا يمنع المشترك من إعادة الاتّصال.'), style: AppType.muted(color: AppColors.textMid)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tl('إلغاء'))),
          FilledButton.icon(
            key: const ValueKey('flow-kick-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.warning),
            icon: const Icon(LucideIcons.unplug300, size: 16),
            label: Text(tl('فصل')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    HapticFeedback.mediumImpact();
    final r = await _c.kick(p);
    if (!mounted) return;
    // فوق الورقة المفتوحة (طبقة الجذر) — رسالة الصفحة تحتها لا تُرى
    unawaited(showSheetSnack(
      context,
      r.ok ? tl('أُرسل أمر الفصل{0}', [hint.isEmpty ? '' : ' — $hint']) : tl('لم يُفصل: {0}', [r.message ?? tl('تعذّر تنفيذ الأمر')]),
      isError: !r.ok,
      duration: const Duration(seconds: 5),
      autoExplain: false,
    ));
  }
}

/// «لا يردّ» محايدٌ لا أحمر: راوتر المشترك قد يتجاهل البنغ من جهة الإنترنت وهو سليم — لا نلوّن متّصلاً بالخطر على صمت البنغ وحده
/// (إشارته وCCQ تقولان حاله).
AppTone _latencyTone(int? ms, bool lost) {
  if (lost || ms == null) return AppTone.neutral;
  if (ms <= 30) return AppTone.success;
  if (ms <= 100) return AppTone.warning;
  return AppTone.danger;
}

/// أسوأ حال المتّصل — لون شريطه الجانبيّ.
AppTone _peerTone(FlowPeer p) {
  const rank = {AppTone.neutral: 0, AppTone.success: 1, AppTone.warning: 2, AppTone.danger: 3};
  final tones = [
    Grade.signal(p.read.agentSignal),
    if ((p.read.ccq ?? 0) > 0) Grade.percentHigherBetter(p.read.ccq),
    _latencyTone(p.latencyMs, p.latencyLost),
  ];
  var worst = AppTone.neutral;
  for (final t in tones) {
    if ((rank[t] ?? 0) > (rank[worst] ?? 0)) worst = t;
  }
  return worst;
}

class _Pill extends StatelessWidget {
  const _Pill(this.label, this.value, this.tone);
  final String label;
  final String value;
  final AppTone tone;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: tone.softBg,
          borderRadius: BorderRadius.circular(R.pill),
          border: Border.all(color: tone.softBorder),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: AppType.micro(color: AppColors.textMid)),
          const SizedBox(width: Sp.xs),
          Text(value, textDirection: TextDirection.ltr, style: AppType.microBold(color: tone == AppTone.neutral ? AppColors.textHi : tone.onSoft)),
        ]),
      );
}

/// سطر متّصل: اسمه وترافيكه، شريط حصّته من السكتر، ثمّ إشارته وCCQ واستجابته.
class _PeerRow extends StatelessWidget {
  const _PeerRow({required this.peer, required this.ratesReady, required this.kick, required this.onTap});

  final FlowPeer peer;
  final bool ratesReady;
  final KickMark? kick;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = peer;
    final tone = _peerTone(p);
    final pending = !ratesReady || !p.rateKnown;
    final sig = p.read.agentSignal;
    final rxOnly = (p.read.txSignal ?? 0) != 0 && (p.read.signal ?? 0) != 0 ? p.read.signal : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.x6),
      child: Look.shadowed(radius: R.md, child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(Look.radius(R.md)),
        child: InkWell(
          key: ValueKey('flow-peer-${p.mac}'),
          borderRadius: BorderRadius.circular(Look.radius(R.md)),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(Sp.sm, Sp.sm, Sp.md, Sp.sm),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(Look.radius(R.md)), border: Border.all(color: AppColors.border)),
            child: IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(width: 3, decoration: BoxDecoration(color: tone.fill, borderRadius: BorderRadius.circular(R.pill))),
                const SizedBox(width: Sp.sm),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                    Row(children: [
                      Expanded(
                        // اسم المشترك يُقرأ كاملاً: يلتفّ سطرين حين يضيق العرض بدل «…»
                        child: Text(p.title, style: AppType.bodyBold(color: AppColors.textHi), maxLines: 2, overflow: TextOverflow.ellipsis),
                      ),
                      const SizedBox(width: Sp.sm),
                      Icon(LucideIcons.arrowDown300, size: 11, color: AppTone.success.fill),
                      const SizedBox(width: 2),
                      Text(FlowText.rate(p.downBps, pending: pending),
                          textDirection: TextDirection.ltr, style: AppType.bodyBold(color: AppColors.textHi), maxLines: 1),
                    ]),
                    const SizedBox(height: Sp.xs),
                    Row(children: [
                      Expanded(child: _ShareBar(share: p.share, tone: tone)),
                      const SizedBox(width: Sp.sm),
                      if (p.share != null) ...[
                        Text(FlowText.percent(p.share), textDirection: TextDirection.ltr, style: AppType.microBold(color: AppColors.textMid)),
                        const SizedBox(width: Sp.sm),
                      ],
                      Icon(LucideIcons.arrowUp300, size: 10, color: AppTone.info.fill),
                      const SizedBox(width: 2),
                      Text(FlowText.rate(p.upBps, pending: pending),
                          textDirection: TextDirection.ltr, style: AppType.micro(color: AppColors.textMid), maxLines: 1),
                    ]),
                    const SizedBox(height: Sp.x6),
                    Wrap(spacing: Sp.x6, runSpacing: Sp.xs, children: [
                      if (sig != null) _Pill(tl('الإشارة'), rxOnly == null ? '$sig dBm' : '$sig dBm · RX $rxOnly', Grade.signal(sig)),
                      if ((p.read.ccq ?? 0) > 0) _Pill('CCQ', '${p.read.ccq}%', Grade.percentHigherBetter(p.read.ccq)),
                      if (p.latencyMs != null || p.latencyLost)
                        _Pill(tl('الاستجابة'), FlowText.latency(p.latencyMs, lost: p.latencyLost), _latencyTone(p.latencyMs, p.latencyLost)),
                      if (p.userApprox) _Pill(tl('الاسم'), tl('ماك مشابه'), AppTone.neutral),
                      if (kick != null) _KickBadge(kick!),
                    ]),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      )),
    );
  }
}

class _KickBadge extends StatelessWidget {
  const _KickBadge(this.k);
  final KickMark k;

  @override
  Widget build(BuildContext context) {
    final back = k.backAfterSec;
    final tone = back == null ? AppTone.warning : AppTone.success;
    return Container(
      key: const ValueKey('flow-kick-badge'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.pill), border: Border.all(color: tone.softBorder)),
      child: Text(
        back == null ? tl('فُصل — بانتظار إعادة الاتّصال') : (back <= 1 ? tl('أعاد الاتّصال فوراً') : tl('أعاد الاتّصال بعد {0} ث', [back])),
        style: AppType.microBold(color: tone.onSoft),
      ),
    );
  }
}

/// شريط حصّة المتّصل من ترافيك السكتر — فارغٌ حين لا حصّة (سكترٌ ساكن أو معدّلٌ لم يُعرف).
class _ShareBar extends StatelessWidget {
  const _ShareBar({required this.share, required this.tone});
  final double? share;
  final AppTone tone;

  @override
  Widget build(BuildContext context) {
    final v = (share ?? 0).clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(R.pill),
      child: Container(
        height: 6,
        color: AppColors.surfaceSunken,
        alignment: AlignmentDirectional.centerStart,
        child: FractionallySizedBox(
          widthFactor: v == 0 ? 0 : (v < 0.02 ? 0.02 : v),
          child: Container(color: tone == AppTone.neutral ? AppColors.brand : tone.fill),
        ),
      ),
    );
  }
}

/// ورقة المتّصل: أرقامه كاملةً، وفتح المشترك، والفصل.
class _PeerSheet extends StatelessWidget {
  const _PeerSheet({
    required this.peer,
    required this.gone,
    required this.ratesReady,
    required this.kick,
    required this.hasSubscriber,
    required this.session,
    required this.canKick,
    required this.onOpenSubscriber,
    required this.onKick,
  });

  final FlowPeer peer;
  final bool gone;
  final bool ratesReady;
  final KickMark? kick;
  final bool hasSubscriber;

  /// «IP الجلسة» ([SectorFlowController.sessionIpOf]).
  final ({String? ip, bool pending, bool failed}) session;
  final bool canKick;
  final VoidCallback onOpenSubscriber;
  final VoidCallback onKick;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final p = peer;
    final r = p.read;
    final pending = !ratesReady || !p.rateKnown;
    // السطر الثاني للرأس: يوزر المشترك المطابق (والتقريبيّ يُقال)، وإلّا اسم الطرف عند السكتر إن لم يكن هو العنوان
    final String sub2 = p.user != null
        ? (p.userApprox ? tl('ماك مشابه · {0}', [p.user]) : p.user!)
        : ((r.name ?? '').trim().isNotEmpty && r.name!.trim() != p.title ? r.name!.trim() : '');
    final rows = <(String, String, bool)>[
      (tl('الماك'), p.mac, true),
      (tl('التحميل'), FlowText.rate(p.downBps, pending: pending), true),
      (tl('الرفع'), FlowText.rate(p.upBps, pending: pending), true),
      if (p.share != null) (tl('نسبة الاستخدام'), FlowText.percent(p.share), true),
      if ((r.txSignal ?? 0) != 0) (tl('إشارة الإرسال (TX)'), '${r.txSignal} dBm', true),
      if ((r.signal ?? 0) != 0) (tl('إشارة الاستقبال (RX)'), '${r.signal} dBm', true),
      if ((r.ccq ?? 0) > 0) ('CCQ', '${r.ccq}%', true),
      if (p.latencyMs != null || p.latencyLost) (tl('الاستجابة'), FlowText.latency(p.latencyMs, lost: p.latencyLost), !p.latencyLost),
      if (r.txRateMbps != null || r.rxRateMbps != null) (tl('سرعة الربط'), '↓ ${r.txRateMbps ?? '—'} · ↑ ${r.rxRateMbps ?? '—'} Mbps', true),
      if (r.airtimePct != null) (tl('زمن البثّ (Airtime)'), '${r.airtimePct}%', true),
      if (r.uptimeSec != null) (tl('متّصل منذ'), FlowText.uptime(r.uptimeSec), false),
      if (r.distanceM != null) (tl('المسافة'), r.distanceM! >= 1000 ? '${(r.distanceM! / 1000).toStringAsFixed(1)} km' : '${r.distanceM} m', true),
    ];
    final s = session;
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.wifi300,
        title: p.title,
        titleMaxLines: 2,
        subtitle: sub2,
        subtitleLtr: p.user != null && !p.userApprox,
        onClose: () => Navigator.of(context).pop(),
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (gone)
          Padding(
            padding: const EdgeInsets.only(bottom: Sp.md),
            child: Text(tl('غير متّصل بالسكتر الآن'), key: const ValueKey('flow-sheet-gone'), style: AppType.body(color: AppTone.warning.onSoft)),
          ),
        if (kick != null) Padding(padding: const EdgeInsets.only(bottom: Sp.md), child: Align(alignment: AlignmentDirectional.centerStart, child: _KickBadge(kick!))),
        for (final (label, value, ltr) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Sp.x6),
            child: Row(children: [
              // التسمية بعرضها (حتى نصف السطر)، والقيمة تأخذ الباقي: رقمٌ أو ماك لا يُكسر على سطرين — يصغر قليلاً إن ضاق
              // (320 بخطّ 120٪: الماك كان ينكسر «…00:0 / 0:01»)، والنصّ العربيّ يلتفّ سطرين.
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.5),
                child: Text(label, style: AppType.body(color: AppColors.textMid), maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: ltr
                      ? FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerEnd,
                          child: Text(value, textDirection: TextDirection.ltr, style: AppType.rowValue(color: AppColors.textHi), maxLines: 1),
                        )
                      : Text(value,
                          textAlign: TextAlign.end, style: AppType.rowValue(color: AppColors.textHi), maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
              ),
              if (tlIs(label, 'الماك')) ...[
                const SizedBox(width: Sp.xs),
                InkWell(
                  key: const ValueKey('flow-copy-mac'),
                  borderRadius: BorderRadius.circular(R.sm),
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: p.mac));
                    if (context.mounted) await showSheetSnack(context, tl('نُسخ الماك'));
                  },
                  child: Padding(padding: const EdgeInsets.all(Sp.xs), child: Icon(LucideIcons.copy300, size: 15, color: AppColors.textMid)),
                ),
              ],
            ]),
          ),
        // «IP النانو» كما يراه السكتر (الفولباك أو عنوان الإدارة) و«IP الجلسة» من الساس الآن — كلٌّ بنسخه، والنانو بفتحه بالمتصفح
        _IpRow(id: 'nano', label: tl('IP النانو'), ip: r.ip, missing: tl('لا يعرفه السكتر'), openable: true),
        _IpRow(
          id: 'session',
          label: tl('IP الجلسة'),
          ip: s.ip,
          missing: s.pending ? tl('يقرأ…') : (s.failed ? tl('تعذّرت قراءة الجلسة') : tl('لا جلسة')),
        ),
      ]),
      footer: Padding(
        padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.md),
        child: Row(children: [
          if (hasSubscriber) ...[
            Expanded(
              child: FilledButton.icon(
                key: const ValueKey('flow-open-subscriber'),
                onPressed: onOpenSubscriber,
                icon: const Icon(LucideIcons.user300, size: 16),
                label: FittedBox(fit: BoxFit.scaleDown, child: Text(tl('افتح المشترك'), maxLines: 1)),
              ),
            ),
            const SizedBox(width: Sp.sm),
          ],
          Expanded(
            child: OutlinedButton.icon(
              key: const ValueKey('flow-kick'),
              // المتّصل الغائب لا يُفصل؛ وبلا صلاحيّة الزرّ بمكانه مقفلاً (النقر يقول السبب)
              onPressed: gone || (kick?.waiting ?? false) ? null : onKick,
              style: OutlinedButton.styleFrom(foregroundColor: canKick ? AppColors.error : AppColors.textLow),
              icon: Icon(canKick ? LucideIcons.unplug300 : LucideIcons.lock300, size: 16),
              label: FittedBox(fit: BoxFit.scaleDown, child: Text(tl('فصل من السكتر'), maxLines: 1)),
            ),
          ),
        ]),
      ),
    );
  }
}

/// سطر عنوانٍ في ورقة المتّصل (٢٩ نوفمبر — المالك: «نكدر نضمن ايبي النانو falback ip و ايبي الجلسه» ثمّ «سويها ويا زر افتح
/// بالمتصفح»): التسمية، والعنوان أو سبب غيابه، ونسخه، و«افتح بالمتصفح» لـ[openable] ([DeviceIpLink.open] — `http://IP` كعنوان
/// الجهاز بقسم الأجهزة). على الحاسبة والعرض الواسع الزرّ بنصّه، وعلى الهاتف أيقونته وحدها (والنصّ بتلميحها) فلا يضيق السطر.
class _IpRow extends StatelessWidget {
  const _IpRow({required this.id, required this.label, required this.ip, required this.missing, this.openable = false});

  final String id;
  final String label;
  final String? ip;

  /// ما يُكتب حين لا عنوان: «لا يعرفه السكتر» · «يقرأ…» · «لا جلسة» · «تعذّرت قراءة الجلسة».
  final String missing;
  final bool openable;

  @override
  Widget build(BuildContext context) {
    final v = ip;
    final wide = DesktopScope.of(context) || MediaQuery.sizeOf(context).width >= 520;
    Widget icon(String key, IconData glyph, String tip, VoidCallback onTap) => Tooltip(
          message: tip,
          child: InkWell(
            key: ValueKey(key),
            borderRadius: BorderRadius.circular(R.sm),
            onTap: onTap,
            child: Padding(padding: const EdgeInsets.all(Sp.xs), child: Icon(glyph, size: 15, color: AppColors.textMid)),
          ),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Sp.x6),
      child: Row(children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.5),
          child: Text(label, style: AppType.body(color: AppColors.textMid), maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        const SizedBox(width: Sp.md),
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: v == null
                ? Text(missing,
                    key: ValueKey('flow-$id-ip'),
                    textAlign: TextAlign.end,
                    style: AppType.body(color: AppColors.textLow),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis)
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerEnd,
                    child: Text(v,
                        key: ValueKey('flow-$id-ip'),
                        textDirection: TextDirection.ltr,
                        style: AppType.rowValue(color: AppColors.textHi),
                        maxLines: 1),
                  ),
          ),
        ),
        if (v != null) ...[
          const SizedBox(width: Sp.xs),
          icon('flow-copy-$id-ip', LucideIcons.copy300, tl('نسخ'), () async {
            await Clipboard.setData(ClipboardData(text: v));
            if (context.mounted) await showSheetSnack(context, tl('نُسخ {0}', [label]));
          }),
          if (openable)
            wide
                ? Padding(
                    padding: const EdgeInsetsDirectional.only(start: Sp.xxs),
                    child: TextButton.icon(
                      key: ValueKey('flow-open-$id-ip'),
                      onPressed: () => DeviceIpLink.open(context, v),
                      icon: const Icon(LucideIcons.externalLink300, size: 15),
                      label: Text(tl('افتح بالمتصفح')),
                    ),
                  )
                : icon('flow-open-$id-ip', LucideIcons.externalLink300, tl('افتح بالمتصفح'), () => DeviceIpLink.open(context, v)),
        ],
      ]),
    );
  }
}
