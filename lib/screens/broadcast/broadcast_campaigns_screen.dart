import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:rad_mysvcs/widgets/brand_glyphs.dart';

import '../../api/broadcast_api.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/skeleton.dart';
import '../whatsapp/schedules_v2.dart' show schedWhen;
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// حملات البثّ اليدويّ (٢٧ أكتوبر، المالك: «الوكيل من يرسل جدوله يدوي ماعنده صلاحيه يوقف او يستأنف او يحذف»).
///
/// كلّ بثٍّ أرسله الوكيل = حملة (صفوف طابورٍ تحمل نفس المعرّف). تُعرض بأعدادها (أُرسل/معلّق/فشل) ونصّها ووقتها، ومع التحكّم:
/// إيقافٌ مؤقّت (يمنع إرسال المتبقّي)، استئناف، وحذف (إلغاء المعلّق). المُرسَل لا يتأثّر.
class BroadcastCampaignsScreen extends StatefulWidget {
  const BroadcastCampaignsScreen({super.key, this.readOnly = false});

  /// «كل الشركات»: حملات شركةٍ غير المفتوحة للعرض — بلا إيقافٍ ولا استئنافٍ ولا حذف (من صفحتها).
  final bool readOnly;

  @override
  State<BroadcastCampaignsScreen> createState() => _BroadcastCampaignsScreenState();
}

class _BroadcastCampaignsScreenState extends State<BroadcastCampaignsScreen> {
  List<BroadcastCampaign> _campaigns = const [];
  bool _loading = true;
  String? _error;
  final Set<String> _busy = {}; // حملاتٌ عمليّتها جارية (منع النقر المزدوج)

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await BroadcastApi.listCampaigns();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _campaigns = r.campaigns;
      _error = r.ok ? null : (r.message ?? tl('تعذّر جلب الحملات'));
    });
  }

  Future<void> _act(BroadcastCampaign c, String action, String verb) async {
    if (_busy.contains(c.batchId)) return;
    if (action == 'delete') {
      final ok = await _confirmDelete(c);
      if (ok != true) return;
    }
    setState(() => _busy.add(c.batchId));
    final r = await BroadcastApi.campaignAction(c.batchId, action);
    if (!mounted) return;
    setState(() => _busy.remove(c.batchId));
    _toast(r.ok ? (r.message ?? tl('تمّ {0}', [verb])) : (r.message ?? tl('تعذّر {0}', [verb])), isError: !r.ok);
    if (r.ok) await _load();
  }

  Future<bool?> _confirmDelete(BroadcastCampaign c) => showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tl('حذف الحملة')),
          content: Text(tl('يُلغى إرسال {0} رسالة معلّقة من هذه الحملة. المُرسَل سابقاً لا يتأثّر.', [c.pending])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tl('تراجع'))),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(backgroundColor: AppColors.error),
              child: Text(tl('حذف')),
            ),
          ],
        ),
      );

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: isError ? AppColors.error : AppColors.brand,
      behavior: SnackBarBehavior.floating,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(title: Text(tl('حملات التبليغ'))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const LookLoading(child: Center(child: CircularProgressIndicator()))
            : _campaigns.isEmpty
                ? _empty()
                : ListView.separated(
                    padding: const EdgeInsets.all(Sp.lg),
                    itemCount: _campaigns.length,
                    separatorBuilder: (_, __) => const SizedBox(height: Sp.sm),
                    itemBuilder: (_, i) => _card(_campaigns[i]),
                  ),
      ),
    );
  }

  Widget _empty() => ListView(
        children: [
          const SizedBox(height: 120),
          Icon(LucideIcons.megaphone300, size: 40, color: AppColors.textLow),
          const SizedBox(height: Sp.md),
          Center(
            child: Text(
              _error ?? tl('لا حملات تبليغٍ حديثة'),
              style: AppType.body(color: AppColors.textMid),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      );

  Widget _card(BroadcastCampaign c) {
    final busy = _busy.contains(c.batchId);
    final done = c.sent + c.failed + c.cancelled;
    final now = DateTime.now();
    // ١٣ ديسمبر (المالك: «سوي نص «تكمل باجر» ببطاقة الحملة»): أجّل الحدُّ أو قيدُ واتساب باقيها ⇒ موعد دفعتها القادمة لا «ترسل الآن»
    final heldAt = c.appActive ? null : c.heldUntil(now);
    final (String pill, AppTone tone) = c.paused
        ? (tl('موقوفة'), AppTone.warning)
        : heldAt != null
            ? (tl('تكمل {0}', [schedWhen(heldAt, now)]), AppTone.warning)
            : (c.active || c.appActive)
                ? (tl('ترسل الآن'), AppTone.brand)
                : (tl('انتهت'), AppTone.neutral);
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(c.appOnly ? LucideIcons.bellRing300 : (c.telegram > 0 && c.telegram >= c.total ? ChannelIcons.telegram : ChannelIcons.whatsapp),
              size: 16, color: AppColors.brandAccent),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              c.createdAt == null ? tl('حملة') : _when(c.createdAt!),
              style: AppType.muted(color: AppColors.textMid),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          _Pill(pill, tone: tone),
        ]),
        const SizedBox(height: Sp.sm),
        if (c.sample.isNotEmpty)
          Text(c.sample, style: AppType.body(color: AppColors.textHi), maxLines: 2, overflow: TextOverflow.ellipsis),
        const SizedBox(height: Sp.sm),
        if (!c.appOnly) ...[
        // أُرسل من الكلّي
        Row(children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(R.pill),
              child: LinearProgressIndicator(
                value: c.total == 0 ? 0 : done / c.total,
                minHeight: 6,
                backgroundColor: AppColors.surfaceSunken,
                valueColor: AlwaysStoppedAnimation(AppColors.brand),
              ),
            ),
          ),
          const SizedBox(width: Sp.sm),
          Text('$done/${c.total}', style: AppType.muted(color: AppColors.textMid)),
        ]),
        const SizedBox(height: Sp.sm),
        Wrap(spacing: Sp.sm, runSpacing: 4, children: [
          _stat(tl('أُرسل'), c.sent, AppColors.success),
          _stat(tl('معلّق'), c.pending, AppColors.brand),
          if (c.failed > 0) _stat(tl('فشل'), c.failed, AppColors.error),
          if (c.cancelled > 0) _stat(tl('أُلغي'), c.cancelled, AppColors.textLow),
        ]),
        if (heldAt != null) ...[
          const SizedBox(height: Sp.sm),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(LucideIcons.shieldCheck300, size: 14, color: AppColors.textMid),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(_heldWhy(c), key: const ValueKey('campaign-held-why'), style: AppType.muted(color: AppColors.textMid)),
            ),
          ]),
        ],
        ],
        // قناة «التطبيق» (١٨ نوفمبر): حالة الإرسال بالتطبيق لهذه الحملة
        if (c.app != null) ..._appSection(c.app!, topGap: !c.appOnly),
        if (!widget.readOnly && (c.active || c.pending > 0)) ...[
          const SizedBox(height: Sp.md),
          Row(children: [
            if (c.paused)
              Expanded(child: _btn(tl('استئناف'), LucideIcons.play300, AppColors.brand, busy, () => _act(c, 'resume', tl('الاستئناف'))))
            else
              Expanded(child: _btn(tl('إيقاف'), LucideIcons.pause300, AppColors.warning, busy, () => _act(c, 'pause', tl('الإيقاف')))),
            const SizedBox(width: Sp.sm),
            Expanded(child: _btn(tl('حذف'), LucideIcons.trash2300, AppColors.error, busy, () => _act(c, 'delete', tl('الحذف')))),
          ]),
        ],
      ]),
    );
  }

  /// «التطبيق»: وصل للجهاز · انفتح · ينتظر · بلا تطبيق · كاتم (حُفظ بصندوقه بلا إشعار) · إشعاراتهم متوقّفة (دُفع لهم لكنّ هاتفهم
  /// لا يعرض إشعارات التطبيق — ليس «وصل») · فشل.
  List<Widget> _appSection(AppCampaignStats a, {required bool topGap}) {
    final done = a.sent + a.noDevice + a.muted + a.failed;
    return [
      SizedBox(height: topGap ? Sp.md : 0),
      Row(children: [
        const Icon(LucideIcons.smartphone300, size: 14, color: AppColors.channelApp),
        const SizedBox(width: 6),
        Text(tl('التطبيق'), key: const ValueKey('campaign-app'), style: AppType.labelBold(color: AppColors.textHi)),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(R.pill),
            child: LinearProgressIndicator(
              value: a.total == 0 ? 0 : done / a.total,
              minHeight: 6,
              backgroundColor: AppColors.surfaceSunken,
              valueColor: const AlwaysStoppedAnimation(AppColors.channelApp),
            ),
          ),
        ),
        const SizedBox(width: Sp.sm),
        Text('$done/${a.total}', style: AppType.muted(color: AppColors.textMid)),
      ]),
      const SizedBox(height: Sp.sm),
      Wrap(spacing: Sp.sm, runSpacing: 4, children: [
        _stat(tl('وصل'), a.sent, AppColors.success),
        _stat(tl('انفتح'), a.opened, AppColors.channelApp),
        if (a.pending > 0) _stat(tl('ينتظر'), a.pending, AppColors.brand),
        if (a.noApp > 0) _stat(tl('بلا تطبيق'), a.noApp, AppColors.textLow),
        if (a.quiet > 0) _stat(tl('كاتم'), a.quiet, AppColors.textLow),
        if (a.notifOff > 0) _stat(tl('إشعاراتهم متوقّفة'), a.notifOff, AppColors.warning),
        if (a.noDevice > 0) _stat(tl('بلا جهاز'), a.noDevice, AppColors.textLow),
        if (a.failed > 0) _stat(tl('فشل'), a.failed, AppColors.error),
      ]),
    ];
  }

  /// لماذا تنتظر الحملة — بلغة الوكيل (فصحى)، من سبب الخادم نفسه.
  String _heldWhy(BroadcastCampaign c) {
    if (c.heldCold <= 0) return tl('قيّد واتساب رقمك مؤقّتاً عن مراسلة أرقامٍ جديدة. يخرج الباقي بعد انتهاء القيد تلقائيّاً.');
    final cap = c.coldCap;
    if (c.coldWhy == 'lift') return tl('تُرسَل على دفعاتٍ حمايةً لرقمك من الحظر، وتخرج الدفعة التالية في موعدها تلقائيّاً.');
    if (cap == null) return tl('حمايةً لرقمك من الحظر بحدٍّ يوميّ للأرقام الجديدة. يخرج الباقي في موعده تلقائيّاً.');
    if (c.coldWhy == 'cool') {
      return tl('حمايةً لرقمك من الحظر بعد إعادة ربط واتسابك، الحدّ اليوميّ للأرقام الجديدة {0}. يخرج الباقي في موعده تلقائيّاً.', ['$cap']);
    }
    return tl('حمايةً لرقمك من الحظر، الحدّ اليوميّ للأرقام الجديدة {0}. يخرج الباقي في موعده تلقائيّاً.', ['$cap']);
  }

  Widget _stat(String label, int n, Color color) => Text.rich(TextSpan(children: [
        TextSpan(text: '$n ', style: AppType.rowValue(color: color)),
        TextSpan(text: label, style: AppType.muted(color: AppColors.textMid)),
      ]));

  Widget _btn(String label, IconData icon, Color color, bool busy, VoidCallback onTap) => OutlinedButton.icon(
        onPressed: busy ? null : onTap,
        icon: busy
            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
            : Icon(icon, size: 15, color: color),
        label: Text(label, style: TextStyle(color: color)),
        style: OutlinedButton.styleFrom(
          side: BorderSide(color: color.withValues(alpha: 0.5)),
          minimumSize: const Size.fromHeight(40),
        ),
      );

  String _two(int n) => n.toString().padLeft(2, '0');
  String _when(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)} ${_two(d.hour)}:${_two(d.minute)}';
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, {required this.tone});
  final String text;
  final AppTone tone;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 3),
        decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.pill)),
        child: Text(text, style: AppType.pillBold(color: tone.onSoft)),
      );
}
