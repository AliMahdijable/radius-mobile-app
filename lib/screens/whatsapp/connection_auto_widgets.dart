import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/connection_auto_api.dart';
import '../../core/util/server_time.dart';
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/permission_locked.dart';
import '../../services/conn_check_now.dart';
import '../../services/permissions_service.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/alerts_pager.dart';
import 'conn_vpn_screen.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/core/util/format.dart' show arMinutes;

/// «تنبيه المشترك» التلقائيّ (٣ نوفمبر): الوضع والضوابط بشاشة الإعدادات، وقائمة «بانتظار موافقتك».
/// النصوص بالعربيّة مباشرةً (كأقسام الوطنيّ) — كلماتٌ يفهمها الوكيل.

Map<String, String> get _kindLabel => _kindLabelTl.value;
final _kindLabelTl = TlMemo(() => <String, String>{
  'cable': tl('الكيبل'),
  'signal': tl('الإشارة'),
  'ccq': 'CCQ',
  'fiber_rx': tl('الضوئيّ'),
  'fiber_temp': tl('الحرارة'),
});

List<(String, String, String)> get _modes => _modesTl.value;
final _modesTl = TlMemo(() => <(String, String, String)>[
  ('manual', tl('يدويّ'), tl('ترسل أنت من بطاقة المشترك كما الآن — لا شيء تلقائيّ')),
  ('approval', tl('بموافقتي'), tl('النظام يكتشف المشكلة ويتأكّد منها، وأنت تضغط «أرسل» قبل أن تصل للمشترك')),
  ('auto', tl('تلقائيّ'), tl('النظام يرسل وحده بعد التأكّد — ضمن ساعات الإرسال والسقف اليوميّ')),
]);

Widget _box({required Widget child, Color? color, Color? border}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
      decoration: Look.decor(BoxDecoration(
        color: color ?? AppColors.surface,
        borderRadius: BorderRadius.circular(R.lg),
        border: Border.all(color: border ?? AppColors.border),
      )),
      child: child,
    );

Widget _dryBanner() => _box(
      color: AppColors.warningSoftBg,
      border: AppColors.warningSoftBorder,
      child: Row(children: [
        Icon(LucideIcons.flaskConical300, size: 16, color: AppColors.warningOnSoft),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Text(tl('وضع المحاكاة: كلّ شيءٍ يعمل كما هو، لكن لا تصل أيّ رسالة للمشترك — «أُرسل» هنا تجربة.'),
              style: AppType.muted(color: AppColors.warningOnSoft)),
        ),
      ]),
    );

/* ═════════════════════════════ بطاقة الإعدادات ═════════════════════════════ */

class ConnAutoCard extends StatefulWidget {
  const ConnAutoCard({super.key, required this.canEdit});
  final bool canEdit;

  @override
  State<ConnAutoCard> createState() => _ConnAutoCardState();
}

class _ConnAutoCardState extends State<ConnAutoCard> {
  ConnAutoStatus _st = ConnectionAutoApi.status.value;
  ConnAutoSettings _s = ConnectionAutoApi.status.value.settings;

  /// آخر ما حُفظ بالخادم — «حفظ» يظهر حين يختلف عنه وحده (🐛 ٣ نوفمبر: كان يُقارَن بحالةٍ تُستبدل بقراءةٍ سابقة للحفظ فيبقى ظاهراً)
  ConnAutoSettings _saved = ConnectionAutoApi.status.value.settings;
  bool _loaded = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    ConnectionAutoApi.load(force: true).then((st) {
      if (!mounted) return;
      setState(() {
        _st = st;
        _s = st.settings;
        _saved = st.settings;
        _loaded = true;
      });
    });
  }

  bool get _dirty => _s != _saved;

  Future<void> _save() async {
    setState(() => _saving = true);
    final r = await ConnectionAutoApi.save(_s);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (r.ok) {
        _st = ConnectionAutoApi.status.value;
        _s = _st.settings;
        _saved = _st.settings;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.ok ? tl('تم حفظ الإرسال التلقائيّ') : (r.message ?? tl('تعذّر الحفظ')))));
  }

  Future<void> _openQueue() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ConnAutoQueueScreen()));
    final st = await ConnectionAutoApi.load(force: true);
    if (mounted) setState(() => _st = st);
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded || !_st.available) return const SizedBox.shrink();
    final on = _s.mode != 'manual';
    final edit = widget.canEdit && !_saving;
    return Padding(
      padding: const EdgeInsets.only(top: Sp.lg),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tl('الإرسال التلقائيّ'), style: AppType.bodyStrong(color: AppColors.textHi)),
        const SizedBox(height: Sp.sm),
        if (_st.dryRun) ...[_dryBanner(), const SizedBox(height: Sp.sm)],
        if (!_st.alertsEnabled) ...[
          _box(
            color: AppColors.infoSoftBg,
            border: AppColors.infoSoftBorder,
            child: Text(tl('فعّل «تنبيه المشترك» أعلاه واحفظ أوّلاً — بدونه لا يُقاس ولا يُرسل شيء.'),
                style: AppType.muted(color: AppColors.textBody)),
          ),
          const SizedBox(height: Sp.sm),
        ],
        _box(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: Sp.xs),
            Row(
              children: [
                for (final m in _modes)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(end: Sp.xs),
                      child: _ModeChip(
                        label: m.$2,
                        selected: _s.mode == m.$1,
                        onTap: edit ? () => setState(() => _s = _s.copyWith(mode: m.$1)) : null,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: Sp.sm),
            Text(_modes.firstWhere((m) => m.$1 == _s.mode).$3, style: AppType.muted(color: AppColors.textMid)),
            if (on) ...[
              _div(),
              _Stepper(
                icon: LucideIcons.repeat300,
                label: tl('ذكّر المشترك كلّ'),
                unit: _s.remindDays == 1 ? tl('يوم') : tl('أيّام'),
                value: _s.remindDays,
                min: 1,
                max: 30,
                onChanged: edit ? (v) => setState(() => _s = _s.copyWith(remindDays: v)) : null,
              ),
              _Stepper(
                icon: LucideIcons.listOrdered300,
                label: tl('أقصى رسائل للمشكلة نفسها'),
                unit: tl('رسائل'),
                value: _s.maxSends,
                min: 1,
                max: 10,
                onChanged: edit ? (v) => setState(() => _s = _s.copyWith(maxSends: v)) : null,
              ),
              _Stepper(
                icon: LucideIcons.timer300,
                label: tl('تأكّد من المشكلة بعد'),
                unit: tl('دقيقة'),
                value: _s.confirmMin,
                min: ConnAutoSettings.kConfirmSteps.first,
                max: ConnAutoSettings.kConfirmSteps.last,
                values: ConnAutoSettings.kConfirmSteps,
                onChanged: edit ? (v) => setState(() => _s = _s.copyWith(confirmMin: v)) : null,
              ),
              _Stepper(
                icon: LucideIcons.gauge300,
                label: tl('سقف الرسائل باليوم'),
                unit: tl('رسالة'),
                value: _s.dailyCap,
                min: 1,
                max: 200,
                step: 5,
                onChanged: edit ? (v) => setState(() => _s = _s.copyWith(dailyCap: v)) : null,
              ),
              _Stepper(
                icon: LucideIcons.sunrise300,
                label: tl('يبدأ الإرسال الساعة'),
                unit: '',
                value: _s.hourFrom,
                min: 0,
                max: _s.hourTo - 1,
                format: _hour,
                onChanged: edit ? (v) => setState(() => _s = _s.copyWith(hourFrom: v)) : null,
              ),
              _Stepper(
                icon: LucideIcons.sunset300,
                label: tl('وينتهي الساعة'),
                unit: '',
                value: _s.hourTo,
                min: _s.hourFrom + 1,
                max: 24,
                format: _hour,
                onChanged: edit ? (v) => setState(() => _s = _s.copyWith(hourTo: v)) : null,
              ),
              const SizedBox(height: Sp.sm),
              Text(tl('المشاكل التي يُنبَّه عنها'), style: AppType.label(color: AppColors.textMid)),
              const SizedBox(height: Sp.xs),
              Wrap(spacing: Sp.x6, runSpacing: Sp.x6, children: [
                for (final k in ConnAutoSettings.kAllKinds)
                  FilterChip(
                    label: Text(_kindLabel[k] ?? k),
                    selected: _s.kinds.contains(k),
                    showCheckmark: true,
                    onSelected: edit
                        ? (v) => setState(() {
                              final ks = [..._s.kinds];
                              v ? ks.add(k) : ks.remove(k);
                              _s = _s.copyWith(kinds: ks);
                            })
                        : null,
                  ),
              ]),
              const SizedBox(height: Sp.xs),
            ],
            if (widget.canEdit && _dirty) ...[
              const SizedBox(height: Sp.sm),
              SheetFooterBar(label: tl('حفظ الإرسال التلقائيّ'), icon: LucideIcons.check300, busy: _saving, onPressed: _save),
            ],
          ]),
        ),
        if (on) ...[
          const SizedBox(height: Sp.sm),
          // موظّفٌ بلا مفتاح القسم (conn_alerts.use) أو مقيَّدٌ بمديرٍ فرعيّ: مكانها مقفلةً لا مخفيّة (٤ نوفمبر)
          PermissionLocked(locked: !_st.canUse, label: tl('تنبيهات المشتركين'), child: _QueueTile(st: _st, onTap: _openQueue)),
        ],
        // «ربط VPN» (٣ نوفمبر): لصاحب الحساب، وللموظّف بصلاحيّته «ربط VPN» (٨ نوفمبر) — وبدونها مكانه مقفلاً لا مخفيّاً
        const SizedBox(height: Sp.sm),
        PermissionLocked(
          locked: !PermissionsService.canLinkVpn,
          label: tl('ربط VPN'),
          child: _NavTile(
            icon: LucideIcons.shieldCheck300,
            title: tl('ربط VPN'),
            subtitle: tl('فعّل «الاتصال العكسي» ليقيس النظام وأنت خارج شبكتك — بدونه الفحص من هاتفك على شبكتك فقط'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ConnVpnScreen())),
          ),
        ),
      ]),
    );
  }

  static String _hour(int h) {
    if (h == 0 || h == 24) return tl('١٢ ليلاً');
    if (h == 12) return tl('١٢ ظهراً');
    return h < 12 ? tl('{0} صباحاً', [h]) : '${h - 12} ${h < 17 ? 'ظهراً' : 'مساءً'}';
  }

  Widget _div() => Padding(
        padding: const EdgeInsets.symmetric(vertical: Sp.sm),
        child: Divider(height: 1, color: AppColors.divider),
      );
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({required this.label, required this.selected, this.onTap});
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: selected ? AppColors.brandSoftBg : AppColors.surfaceInput,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(R.md),
          side: BorderSide(color: selected ? AppColors.brand : AppColors.controlBorder),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(R.md),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Sp.sm + 2),
            child: Center(
              child: Text(label,
                  style: (selected ? AppType.bodyStrong(color: AppColors.brand) : AppType.body(color: AppColors.textBody))),
            ),
          ),
        ),
      );
}

class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.icon,
    required this.label,
    required this.unit,
    required this.value,
    required this.min,
    required this.max,
    this.step = 1,
    this.values,
    this.format,
    this.onChanged,
  });
  final IconData icon;
  final String label;
  final String unit;
  final int value;
  final int min;
  final int max;
  final int step;

  /// خياراتٌ محدّدة (التأكيد ٣/٥/١٠…٣٠) — ‑/+ ينتقلان للسابق/التالي بدل [step].
  final List<int>? values;
  final String Function(int)? format;
  final ValueChanged<int>? onChanged;

  int get _prev {
    final vs = values;
    if (vs == null) return (value - step).clamp(min, max);
    final lower = vs.where((v) => v < value);
    return lower.isEmpty ? value : lower.last;
  }

  int get _next {
    final vs = values;
    if (vs == null) return (value + step).clamp(min, max);
    final higher = vs.where((v) => v > value);
    return higher.isEmpty ? value : higher.first;
  }

  @override
  Widget build(BuildContext context) {
    final txt = format != null ? format!(value) : '$value${unit.isEmpty ? '' : ' $unit'}';
    Widget btn(IconData i, int to, String tip) {
      final ok = onChanged != null && to >= min && to <= max && to != value;
      return IconButton(
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        onPressed: ok ? () => onChanged!(to) : null,
        icon: Icon(i, size: 18, color: ok ? AppColors.brand : AppColors.textHint),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(children: [
        Icon(icon, size: 15, color: AppColors.textMid),
        const SizedBox(width: Sp.x6),
        Expanded(child: Text(label, style: AppType.body(color: AppColors.textHi), maxLines: 2)),
        btn(LucideIcons.minus300, _prev, tl('إنقاص')),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 74),
          child: Text(txt, textAlign: TextAlign.center, style: AppType.bodyStrong(color: AppColors.brand)),
        ),
        btn(LucideIcons.plus300, _next, tl('زيادة')),
      ]),
    );
  }
}

class _QueueTile extends StatelessWidget {
  const _QueueTile({required this.st, required this.onTap});
  final ConnAutoStatus st;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pending = st.count('pending');
    final sub = [
      if (st.count('watching') > 0) tl('تحت المراقبة {0}', [st.count('watching')]),
      if (st.count('queued') > 0) tl('بالطابور {0}', [st.count('queued')]),
      tl('أُرسل اليوم {0} من {1}', [st.count('sent_today'), st.settings.dailyCap]),
    ].join(' · ');
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.lg), side: BorderSide(color: AppColors.border)),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.lg),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(Sp.md),
          child: Row(children: [
            Icon(LucideIcons.inbox300, size: 18, color: AppColors.brand),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(st.settings.mode == 'approval' ? tl('بانتظار موافقتك') : tl('تنبيهات المشتركين'),
                    style: AppType.bodyStrong(color: AppColors.textHi)),
                const SizedBox(height: 2),
                Text(sub, style: AppType.micro(color: AppColors.textMid)),
              ]),
            ),
            if (pending > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: AppColors.brand, borderRadius: BorderRadius.circular(R.sm)),
                child: Text('$pending', style: AppType.labelBold(color: AppColors.onBrand)),
              ),
            const SizedBox(width: Sp.xs),
            Icon(tlChevronFwd, size: 18, color: AppColors.textMid),
          ]),
        ),
      ),
    );
  }
}

class _NavTile extends StatelessWidget {
  const _NavTile({required this.icon, required this.title, required this.subtitle, required this.onTap});
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.lg), side: BorderSide(color: AppColors.border)),
        child: InkWell(
          borderRadius: BorderRadius.circular(R.lg),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(Sp.md),
            child: Row(children: [
              Icon(icon, size: 18, color: AppColors.brand),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: AppType.bodyStrong(color: AppColors.textHi)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: AppType.micro(color: AppColors.textMid)),
                ]),
              ),
              Icon(tlChevronFwd, size: 18, color: AppColors.textMid),
            ]),
          ),
        ),
      );
}

/* ═════════════════════════════ القائمة ═════════════════════════════ */

/// نقرة تنبيه «بانتظار موافقتك» (`conn_alert_pending`) أو «أُرسل بالواتساب» (`conn_alert_sent` — ٤ نوفمبر) ⇒ «تنبيهات المشتركين»
/// على تبويبه. false = ليس هذا التنبيه.
Future<bool> openConnAlertPush(NavigatorState nav, Map<String, String> data) async {
  final type = data['type'];
  if (type != 'conn_alert_pending' && type != 'conn_alert_sent') return false;
  await nav.push(MaterialPageRoute(
      builder: (_) => ConnAutoQueueScreen(initialTab: type == 'conn_alert_sent' ? 'sent,skipped' : 'pending')));
  return true;
}

class ConnAutoQueueScreen extends StatefulWidget {
  const ConnAutoQueueScreen({super.key, this.initialTab = 'pending'});

  /// التبويب الأوّل: pending · queued · sent,skipped · watching · log
  final String initialTab;

  @override
  State<ConnAutoQueueScreen> createState() => _ConnAutoQueueScreenState();
}

class _ConnAutoQueueScreenState extends State<ConnAutoQueueScreen> {
  @override
  void initState() {
    super.initState();
    // من تنبيهٍ مباشرةً: الحالة (شريط المحاكاة) قد لا تكون محمّلة بعد
    ConnectionAutoApi.load().then((_) {
      if (mounted) setState(() {});
    });
    // نتيجة «افحص الآن» لحسابٍ آخر (قبل تبديل الشركة) لا تظهر هنا
    ConnCheckNow.forgetOtherAccount();
  }

  static List<(String, String)> get _tabs => _tabsTl.value;
  static final _tabsTl = TlMemo(() => <(String, String)>[
    ('pending', tl('بانتظار موافقتك')),
    ('queued', tl('بالطابور')),
    ('sent,skipped', tl('أُرسل')),
    ('watching', tl('تحت المراقبة')),
    ('log', tl('السجلّ')),
  ]);

  @override
  Widget build(BuildContext context) {
    final st = ConnectionAutoApi.status.value;
    // موظّفٌ بلا مفتاح القسم (أو مقيَّدٌ بمديرٍ فرعيّ) — وصل من إشعار «أُرسل» مثلاً (الإشعار مفتاحٌ مستقلّ): القفل لا قائمةٌ فارغة
    if (st.available && !st.canUse) {
      return Scaffold(
        backgroundColor: AppColors.bg,
        appBar: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          iconTheme: IconThemeData(color: AppColors.textHi),
          title: Text(tl('تنبيهات المشتركين'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        ),
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(Sp.xl),
            child: LockedNotice.block(message: tl('ليس لديك صلاحيّة «تنبيهات المشتركين» — اطلبها من مديرك')),
          ),
        ),
      );
    }
    final first = _tabs.indexWhere((t) => t.$1 == widget.initialTab);
    return DefaultTabController(
      length: _tabs.length,
      initialIndex: first < 0 ? 0 : first,
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          iconTheme: IconThemeData(color: AppColors.textHi),
          title: Text(tl('تنبيهات المشتركين'), style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
          actions: const [_CheckNowButton(), SizedBox(width: Sp.sm)],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: AppColors.brand,
            unselectedLabelColor: AppColors.textMid,
            indicatorColor: AppColors.brand,
            tabs: [for (final t in _tabs) Tab(text: t.$2)],
          ),
        ),
        body: Column(children: [
          if (st.dryRun) Padding(padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0), child: _dryBanner()),
          const _CheckNowStatus(),
          Expanded(
            child: TabBarView(children: [
              for (final t in _tabs) t.$1 == 'log' ? const _LogList() : _CaseList(state: t.$1),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// «افحص الآن» (٤ نوفمبر): من شبكة الوكيل يفحص التطبيق بنفسه، وخارجها جولةٌ واحدة عبر VPN الخادم — ويُنتظر حتى تكتمل. معطَّلٌ وهو
/// يفحص، والضغطة الثانية تعود بالفحص نفسه ([ConnCheckNow.run]).
class _CheckNowButton extends StatelessWidget {
  const _CheckNowButton();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: ConnCheckNow.running,
        builder: (_, busy, __) => TextButton.icon(
          onPressed: busy ? null : () => ConnCheckNow.run(),
          style: TextButton.styleFrom(foregroundColor: AppColors.brand, minimumSize: const Size(44, 44)),
          icon: busy
              ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.textMid))
              : const Icon(LucideIcons.refreshCw300, size: 16),
          label: Text(busy ? tl('يفحص…') : tl('افحص الآن'), style: AppType.bodyBold(color: busy ? AppColors.textMid : AppColors.brand)),
        ),
      );
}

/// سطر «افحص الآن»: ما يجري الآن، ثمّ النتيجة (تبقى حتى الفحص التالي). لا شيء قبل أوّل فحص.
class _CheckNowStatus extends StatelessWidget {
  const _CheckNowStatus();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String?>(
        valueListenable: ConnCheckNow.progress,
        builder: (_, prog, __) => ValueListenableBuilder<ConnCheckResult?>(
          valueListenable: ConnCheckNow.last,
          builder: (_, last, __) {
            if (prog == null && last == null) return const SizedBox.shrink();
            final busy = prog != null;
            final ok = !busy && last!.ok;
            return Padding(
              padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
              child: _box(
                color: busy ? AppColors.infoSoftBg : (ok ? AppColors.successSoftBg : AppColors.warningSoftBg),
                border: busy ? AppColors.infoSoftBorder : (ok ? AppColors.successSoftBorder : AppColors.warningSoftBorder),
                child: Row(children: [
                  if (busy)
                    SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.textMid))
                  else
                    Icon(ok ? LucideIcons.circleCheck300 : LucideIcons.circleAlert300, size: 16, color: AppColors.textMid),
                  const SizedBox(width: Sp.sm),
                  Expanded(
                    child: Text(busy ? prog : last!.message,
                        maxLines: 3, overflow: TextOverflow.ellipsis, style: AppType.muted(color: AppColors.textHi)),
                  ),
                ]),
              ),
            );
          },
        ),
      );
}

class _CaseList extends StatefulWidget {
  const _CaseList({required this.state});
  final String state;

  @override
  State<_CaseList> createState() => _CaseListState();
}

class _CaseListState extends State<_CaseList> with AutomaticKeepAliveClientMixin {
  /// عشرةٌ ثمّ «تحميل المزيد» يجلب العشرة التالية وحدها (٩ نوفمبر — المالك: «تنبيهات المشتركين والأجهزة — خلّي بيها ١٠ قراءات وتحميل
  /// المزيد»؛ كانت كلّ ضغطةٍ تعيد جلب كلّ ما عُرض، وتقف عند سقف الخادم ٥٠٠ كأنّه لا مزيد).
  late final AlertsPager<ConnAlertCase> _pager = AlertsPager<ConnAlertCase>(
    fetch: ({String? before, required int have, required int size}) =>
        ConnectionAutoApi.queuePage(widget.state, before: before, have: have, size: size),
    keyOf: (c) => c.key,
    pageSize: ConnectionAutoApi.pageSize,
  );
  final Set<String> _busy = {};

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _pager.reload();
    _pager.addListener(_onPager);
    ConnectionAutoApi.changes.addListener(_onChanges);
  }

  @override
  void dispose() {
    ConnectionAutoApi.changes.removeListener(_onChanges);
    _pager.removeListener(_onPager);
    _pager.dispose();
    super.dispose();
  }

  void _onPager() {
    if (mounted) setState(() {});
  }

  /// إجراءٌ بأيّ تبويب ⇒ هذا التبويب يُعاد بعمق ما عُرض (لا يرجع للعشرة الأولى بعد إجراء).
  void _onChanges() => _pager.reload(keepDepth: true);

  /// «أرسل للكلّ (N)»: N من الخادم (كلّ من بهذه الحالة ولا «لا ترسل له») لا عدد الصفحة المعروضة. خادمٌ أقدم بلا عدد ⇒ عدّاد الحال
  /// والقائمة لم تُحمَّل كلّها، وإلّا المعروض.
  int _sendAllCount(List<ConnAlertCase> items) {
    final s = _pager.sendable;
    if (s != null) return s;
    final shown = items.where((e) => !e.muted).length;
    final c = ConnectionAutoApi.status.value.count(widget.state);
    return _pager.hasMore && c > shown ? c : shown;
  }

  Future<void> _act(String action, List<String> keys, {bool all = false}) async {
    if (action == 'send_now') {
      setState(() => _busy.addAll(keys));
      final r = await ConnectionAutoApi.sendNow(keys.single);
      if (!mounted) return;
      _busy.clear();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(!r.ok ? (r.message ?? tl('تعذّر الإرسال الآن')) : r.dry ? tl('أُرسل (محاكاة — لم يصل للمشترك)') : tl('أُرسل التنبيه للمشترك'))));
      if (!r.ok) await _pager.reload(keepDepth: true); // الناجح يعيد تحميل كلّ التبويبات (changes)
      return;
    }
    setState(() => _busy.addAll(all ? _pager.items.map((e) => e.key) : keys));
    final r = await ConnectionAutoApi.act(action, keys, all: all, from: all && widget.state == 'watching' ? 'watching' : null);
    if (!mounted) return;
    _busy.clear();
    final msg = !r.ok
        ? (r.message ?? tl('تعذّر الآن'))
        : switch (action) {
            'approve' => r.done > 1 ? tl('سيُرسل لـ{0} مشتركاً تدريجيّاً ضمن ساعات الإرسال', [r.done]) : tl('سيُرسل ضمن ساعات الإرسال'),
            'skip' => tl('تُجوهل — يرجع بعد مدّة التذكير إن بقيت المشكلة'),
            'mute' => tl('لن يُرسل لهذا المشترك'),
            'unmute' => tl('سُمح بالإرسال له'),
            _ => tl('تم'),
          };
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    if (!r.ok) await _pager.reload(keepDepth: true); // الناجح يعيد تحميل كلّ التبويبات (changes)
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final p = _pager;
    if (!p.loaded && !p.failed) return const Center(child: CircularProgressIndicator());
    final items = p.items;
    final sendAll = _sendAllCount(items);
    return RefreshIndicator(
      onRefresh: p.reload,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
        children: [
          if (p.failed) Text(tl('تعذّر التحميل — اسحب للتحديث'), style: AppType.muted(color: AppColors.error)),
          // «أرسل للكلّ» في «بانتظار موافقتك»، و«تحت المراقبة» كذلك (٦ نوفمبر — المالك: «نسوي ميزه ارسال الكل بنفس القسم»): يتأكّدون الآن
          // ويُرسل لهم تدريجيّاً ضمن ساعات الإرسال؛ المكتوم لا.
          if ((widget.state == 'pending' || widget.state == 'watching') && sendAll > 0) ...[
            FilledButton.icon(
              key: ValueKey('ca-send-all-${widget.state}'),
              style: FilledButton.styleFrom(backgroundColor: AppColors.brand, foregroundColor: AppColors.onBrand, minimumSize: const Size.fromHeight(46)),
              onPressed: _busy.isEmpty ? () => _act('approve', const [], all: true) : null,
              icon: const Icon(LucideIcons.sendHorizontal300, size: 18),
              // العدد من الخادم (كلّ ما ينتظر) لا من الصفحة المعروضة وحدها
              label: Text(tl('أرسل للكلّ ({0})', [sendAll])),
            ),
            const SizedBox(height: Sp.md),
          ],
          if (p.loaded && items.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Sp.huge),
              child: Column(children: [
                Icon(LucideIcons.circleCheck300, size: 36, color: AppColors.successDot),
                const SizedBox(height: Sp.sm),
                Text(_emptyText, textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
              ]),
            ),
          for (final c in items) ...[
            _CaseCard(c: c, busy: _busy.contains(c.key), onAct: (a) => _act(a, [c.key])),
            const SizedBox(height: Sp.sm),
          ],
          if (p.hasMore)
            AlertsMoreButton(
                key: ValueKey('ca-more-${widget.state}'), busy: p.loadingMore, failed: p.moreFailed, onTap: p.loadMore),
        ],
      ),
    );
  }

  String get _emptyText => switch (widget.state) {
        'pending' => tl('لا شيء بانتظار موافقتك'),
        'queued' => tl('الطابور فارغ'),
        'watching' => tl('لا مشتركين تحت المراقبة — المشكلة تُراقَب حتى تتأكّد بقراءةٍ ثانية'),
        _ => tl('لا رسائل بعد'),
      };
}

/// «تحت المراقبة»: هذه أوّل قراءة — متى تتأكّد، وأنّ «أرسل الآن» يرسل له وحده الآن (٣ نوفمبر — المالك).
String _watchNote(ConnAlertCase c) {
  final mins = ConnectionAutoApi.status.value.settings.confirmMin;
  final due = c.firstBadAt?.add(Duration(minutes: mins));
  final left = due?.difference(DateTime.now());
  final when = left == null
      ? tl('بعد {0} من أوّل قراءة', [arMinutes(mins)])
      : left.inMinutes >= 1
          ? tl('بعد {0} تقريباً', [arMinutes(left.inMinutes)])
          : tl('بأوّل قراءةٍ قادمة');
  return tl('هذه أوّل قراءةٍ سيّئة — تتأكّد بقراءةٍ ثانية {0} ثمّ تنتقل لـ«بانتظار موافقتك». '
      'يمكنك إرسال التنبيه له الآن مباشرةً بـ«أرسل الآن».', [when]);
}

class _CaseCard extends StatelessWidget {
  const _CaseCard({required this.c, required this.busy, required this.onAct});
  final ConnAlertCase c;
  final bool busy;
  final ValueChanged<String> onAct;

  @override
  Widget build(BuildContext context) {
    final when = <String>[
      if (c.state == 'watching' && c.firstBadAt != null) tl('أوّل قراءة سيّئة {0}', [timeAgoAr(c.firstBadAt)]),
      if (c.confirmedAt != null && c.state != 'watching') tl('تأكّدت {0}', [timeAgoAr(c.confirmedAt)]),
      if (c.sends > 0) tl('أُرسل {0} {1}{2}', [c.sends, c.sends == 1 ? tl('مرّة') : tl('مرّات'), c.lastSentAt != null ? tl('، آخرها {0}', [timeAgoAr(c.lastSentAt)]) : '']),
      if (c.lastReadingAt != null) tl('آخر قراءة {0}', [timeAgoAr(c.lastReadingAt)]),
    ].join(' · ');
    Widget act(String a, String label, IconData i, {bool primary = false, Color? color}) => Padding(
          padding: const EdgeInsetsDirectional.only(end: Sp.x6),
          child: primary
              ? FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: AppColors.brand, foregroundColor: AppColors.onBrand, visualDensity: VisualDensity.compact),
                  onPressed: busy ? null : () => onAct(a),
                  icon: Icon(i, size: 16),
                  label: Text(label),
                )
              : OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: color ?? AppColors.textBody, visualDensity: VisualDensity.compact),
                  onPressed: busy ? null : () => onAct(a),
                  icon: Icon(i, size: 16),
                  label: Text(label),
                ),
        );
    return _box(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: Sp.xs),
        Row(children: [
          Expanded(child: Text(c.title, style: AppType.bodyStrong(color: AppColors.textHi), maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (c.muted)
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(LucideIcons.bellOff300, size: 14, color: AppColors.textMid),
              const SizedBox(width: 4),
              Text(tl('لا يُرسل له'), style: AppType.micro(color: AppColors.textMid)),
            ]),
        ]),
        if ((c.username ?? '').isNotEmpty && c.username != c.title)
          Text(c.username!, style: AppType.micro(color: AppColors.textMid)),
        const SizedBox(height: Sp.x6),
        Wrap(spacing: Sp.x6, runSpacing: Sp.x6, children: [
          for (final p in c.problems)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.warningSoftBg,
                borderRadius: BorderRadius.circular(R.sm),
                border: Border.all(color: AppColors.warningSoftBorder),
              ),
              child: Text('${p.label}: ${p.text}', style: AppType.micro(color: AppColors.warningOnSoft)),
            ),
        ]),
        if (when.isNotEmpty) ...[
          const SizedBox(height: Sp.x6),
          Text(when, style: AppType.micro(color: AppColors.textMid)),
        ],
        if (c.state == 'watching') ...[
          const SizedBox(height: Sp.x6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.x6),
            decoration: BoxDecoration(color: AppColors.infoSoftBg, borderRadius: BorderRadius.circular(R.sm), border: Border.all(color: AppColors.infoSoftBorder)),
            child: Text(_watchNote(c), style: AppType.micro(color: AppColors.textBody)),
          ),
        ],
        if (c.lastError != null) ...[
          const SizedBox(height: 2),
          Text(c.lastError == 'no_phone' ? tl('لا رقم هاتف لهذا المشترك') : tl('لم يُرسل: {0}', [c.lastError]),
              style: AppType.micro(color: AppColors.error)),
        ],
        const SizedBox(height: Sp.sm),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            if (c.state == 'pending' && !c.muted) ...[
              act('approve', tl('أرسل'), LucideIcons.send300, primary: true),
              act('skip', tl('تجاهل'), LucideIcons.clock300),
            ],
            if (c.state == 'watching' && !c.muted) act('send_now', tl('أرسل الآن'), LucideIcons.send300, primary: true),
            if (['sent', 'skipped'].contains(c.state) && !c.muted) act('requeue', tl('ذكّره الآن'), LucideIcons.repeat300),
            if (!c.muted && c.state != 'watching') act('mute', tl('لا ترسل له'), LucideIcons.bellOff300, color: AppColors.error),
            if (c.muted) act('unmute', tl('اسمح بالإرسال له'), LucideIcons.bell300),
            if (c.state == 'queued') Text(tl('يُرسل ضمن ساعات الإرسال'), style: AppType.micro(color: AppColors.textMid)),

          ]),
        ),
        const SizedBox(height: Sp.xs),
      ]),
    );
  }
}

class _LogList extends StatefulWidget {
  const _LogList();

  @override
  State<_LogList> createState() => _LogListState();
}

class _LogListState extends State<_LogList> with AutomaticKeepAliveClientMixin {
  /// عشرةٌ ثمّ «تحميل المزيد» (٩ نوفمبر)؛ فشل التحميل لا يُقال «السجلّ فارغ» (كان يمسح ما عُرض).
  late final AlertsPager<ConnAlertLogEntry> _pager = AlertsPager<ConnAlertLogEntry>(
    fetch: ({String? before, required int have, required int size}) =>
        ConnectionAutoApi.logPage(before: before, have: have, size: size),
    // رقم السطر من الخادم؛ الخادم الأقدم بلا رقم ⇒ كلّ سطرٍ بنفسه (صفحاته بالعدد فلا تكرار)
    keyOf: (e) => e.id ?? e,
    pageSize: ConnectionAutoApi.pageSize,
  );

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _pager.reload();
    _pager.addListener(_onPager);
    ConnectionAutoApi.changes.addListener(_onChanges);
  }

  @override
  void dispose() {
    ConnectionAutoApi.changes.removeListener(_onChanges);
    _pager.removeListener(_onPager);
    _pager.dispose();
    super.dispose();
  }

  void _onPager() {
    if (mounted) setState(() {});
  }

  void _onChanges() => _pager.reload(keepDepth: true);

  static Map<String, String> get _action => _actionTl.value;
  static final _actionTl = TlMemo(() => <String, String>{
    'confirmed': tl('تأكّدت مشكلة'),
    'approved': tl('وافقتَ على الإرسال'),
    'sent': tl('أُرسلت رسالة'),
    'sim_sent': tl('أُرسلت (محاكاة — لم تصل)'),
    'failed': tl('تعذّر الإرسال'),
    'resolved': tl('حُلّت المشكلة'),
    'reminder': tl('حان التذكير'),
    'skip': tl('تجاهلتَه'),
    'mute': tl('منعتَ الإرسال له'),
    'unmute': tl('سمحتَ بالإرسال له'),
    'requeue': tl('طلبتَ تذكيره الآن'),
  });

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final p = _pager;
    if (!p.loaded && !p.failed) return const Center(child: CircularProgressIndicator());
    final items = p.items;
    // تحديثٌ تعذّر والسطور باقية ⇒ سطر الخطأ أعلاها
    final head = p.failed && items.isNotEmpty ? 1 : 0;
    Widget failedLine({double top = 0}) => Padding(
          padding: EdgeInsets.only(top: top, bottom: Sp.sm),
          child: Text(tl('تعذّر التحميل — اسحب للتحديث'), textAlign: TextAlign.center, style: AppType.muted(color: AppColors.error)),
        );
    return RefreshIndicator(
      onRefresh: p.reload,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
        itemCount: items.isEmpty ? 1 : head + items.length + (p.hasMore ? 1 : 0),
        separatorBuilder: (_, __) => Divider(height: 1, color: AppColors.divider),
        itemBuilder: (_, i) {
          if (items.isEmpty) {
            return p.failed
                ? failedLine(top: Sp.huge)
                : Padding(
                    padding: const EdgeInsets.only(top: Sp.huge),
                    child: Text(tl('السجلّ فارغ'), textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
                  );
          }
          if (i < head) return failedLine();
          final j = i - head;
          if (j == items.length) {
            return Padding(
              padding: const EdgeInsets.only(top: Sp.sm),
              child: AlertsMoreButton(key: const ValueKey('ca-more-log'), busy: p.loadingMore, failed: p.moreFailed, onTap: p.loadMore),
            );
          }
          final e = items[j];
          final kinds = e.kinds.map((k) => _kindLabel[k] ?? k).join(tl('، '));
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: Sp.sm),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${_action[e.action] ?? e.action}${e.name != null ? ' — ${e.name}' : ''}',
                      style: AppType.body(color: e.action == 'failed' ? AppColors.error : AppColors.textHi)),
                  if (kinds.isNotEmpty || (e.detail ?? '').isNotEmpty)
                    Text([if (kinds.isNotEmpty) kinds, if ((e.detail ?? '').isNotEmpty && e.action == 'failed') e.detail!].join(' · '),
                        style: AppType.micro(color: AppColors.textMid)),
                ]),
              ),
              Text(timeAgoAr(e.at), style: AppType.micro(color: AppColors.textMid)),
            ]),
          );
        },
      ),
    );
  }
}
