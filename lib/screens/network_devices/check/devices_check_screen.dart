// «الفحص الشامل» — تقريرٌ منفصل لكلّ جهاز (المالك ٦ نوفمبر: «من يكون الجهاز ع شكل سكتر يفحص الجهاز نفسه ويفحص المشتركين الي
// بداخلة ويعطي تقرير منفصل لكل جهاز» · «كذلك السوجات من حيث المتغيرات الحيوية»). من شبكتك مباشرةً أو عبر الـVPN.
// الذوق: كروت بحدّ وأيقونة بمربّعٍ ملوّن، والقوائم الطويلة تنطوي (لا كرت يكبر بلا داعٍ).
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/util/clipboard_helper.dart';
import '../../../models/network_device.dart';
import '../../../services/devices_check.dart';
import '../../../services/devices_check_runner.dart';
import '../../../services/merged_devices_check.dart';
import '../../../widgets/company_tag.dart';
import '../../../services/notification_router.dart';
import '../../subscribers/subscriber_detail_screen.dart';
import '../../../theme/colors.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../device_web_logins.dart';
import '../widgets/device_ip_link.dart';
import '../widgets/_grade.dart';
import '../../../core/widgets/fit_line.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

class DevicesCheckScreen extends StatefulWidget {
  const DevicesCheckScreen({super.key, required this.devices, required this.viaVpn, this.onOpenFull, this.runner});

  final List<NetworkDevice> devices;
  final bool viaVpn;

  /// «كل الشركات»: الفاحص المدموج (MergedDevicesCheckRunner) — أجهزة كلّ شركةٍ بطريقها، وبطاقة «الشركات» بحال كلٍّ منها. الشاشة
  /// تملكه وتتخلّص منه.
  final DevicesCheckRunner? runner;

  /// جهازٌ واحد بوضع VPN (٧ نوفمبر — المالك: «بوضع vpn… من يفوت لكارت الجهاز كلشي ميظهر»): الضغط على الجهاز بالقائمة يفتح تقريره
  /// عبر الـVPN هنا بدل صفحته الحيّة (تتّصل بالجهاز من الهاتف فلا تصله خارج الشبكة) — و«الصفحة الكاملة» لتعديله.
  final VoidCallback? onOpenFull;

  /// «صفحة الجهاز عبر الـVPN» (فُتحت من الجهاز نفسه) — لا الفحص الشامل لحسابٍ له جهازٌ واحد.
  bool get single => onOpenFull != null && devices.length == 1;

  @override
  State<DevicesCheckScreen> createState() => _DevicesCheckScreenState();
}

class _DevicesCheckScreenState extends State<DevicesCheckScreen> {
  late final DevicesCheckRunner _run = widget.runner ?? DevicesCheckRunner(widget.devices, viaVpn: widget.viaVpn);

  /// «كل الشركات» — null خارجها.
  MergedDevicesCheckRunner? get _merged {
    final r = _run;
    return r is MergedDevicesCheckRunner ? r : null;
  }
  /// شريحة العدّ المختارة (حالٌ طازجة، أو «يقرأ»، أو «آخر قراءة») — null الكلّ.
  CheckBucket? _filter;

  /// «كل الشركات»: شركةٌ مختارة من بطاقة «الشركات» ⇒ أجهزتها وحدها وعدّاداتها (٨ نوفمبر — المالك: «خلي امكانيه ان ينقر ع الشركه
  /// ويعرض بس الاجهزه بعد نتيجه الفحص»). الضغط ثانيةً يعيد الكلّ.
  String? _company;

  /// تقارير الشركة المختارة وحدها (أو الكلّ).
  List<DeviceCheckReport> _scoped(List<DeviceCheckReport> rs) {
    final m = _merged;
    final k = _company;
    if (m == null || k == null) return rs;
    return [for (final r in rs) if (m.companyOf[r.device.id] == k) r];
  }

  void _pickCompany(String key) => setState(() {
        _company = _company == key ? null : key;
        _filter = null;
      });

  /// القسم المفتوح بعينه: `<المعرّف>:subs` أو `<المعرّف>:ports` — المالك ٦ نوفمبر: «من انقر توكل ع اي قسم يفتح كل الاقسام».
  final _open = <String>{};

  void _toggle(String key) => setState(() => _open.contains(key) ? _open.remove(key) : _open.add(key));

  /// ٩ نوفمبر (التحقيق R3): قسم الأجهزة تحت الفحص يتوقّف **ما دام الفحص يجري** — جولة الحال وتجديد البطاقات (١٥ث) والتسخين
  /// كانت تقرأ الأجهزة نفسها بالوقت نفسه (حتى ستّ جلسات بطاقات + ستّ للفحص على جهازٍ ضعيف) فيبطؤ ويُقال «لم يُقرأ»؛ ويعود
  /// يتحدّث فور انتهائه ولو بقي التقرير مفتوحاً (المراجعة).
  late final CheckSectionHold _hold;

  @override
  void initState() {
    super.initState();
    // جهازٌ واحد: أقسامه مفتوحة (لا قائمة أجهزةٍ يُختصر لها)
    if (widget.single) _open.addAll(['${widget.devices.first.id}:subs', '${widget.devices.first.id}:ports']);
    _run.run();
    _hold = CheckSectionHold(_run);
  }

  @override
  void dispose() {
    _hold.dispose();
    _run.dispose();
    super.dispose();
  }

  static AppTone _stateTone(CheckState s) => switch (s) {
        CheckState.down => AppTone.danger,
        CheckState.warn => AppTone.warning,
        CheckState.unread => AppTone.neutral,
        CheckState.ok => AppTone.success,
        CheckState.statusOnly => AppTone.neutral,
      };

  static AppTone _levelTone(CheckLevel l) => switch (l) {
        CheckLevel.bad => AppTone.danger,
        CheckLevel.warn => AppTone.warning,
        CheckLevel.info => AppTone.info,
      };

  static IconData _roleIcon(CheckRole r) => switch (r) {
        CheckRole.router => LucideIcons.router300,
        CheckRole.switcher => LucideIcons.network300,
        CheckRole.sector => LucideIcons.radioTower300,
        CheckRole.link => LucideIcons.radio300,
        CheckRole.olt => LucideIcons.splitSquareVertical300,
        CheckRole.other => LucideIcons.server300,
      };

  List<DeviceCheckReport> get _reports => DevicesCheck.sorted(_run.reports.values);

  Future<void> _copyAll() async {
    final rs = _reports;
    if (rs.isEmpty) return;
    final m = _merged;
    if (m == null) {
      await copyToClipboard(
          context,
          DevicesCheck.reportText(rs,
              viaVpn: widget.viaVpn, progress: _run.running ? (done: _run.done, total: _run.total) : null),
          label: tl('تقرير الفحص'));
      return;
    }
    // «كل الشركات»: تقرير كلّ شركةٍ تحت اسمها، وسطر من لم تُفحص ولماذا — والمختارة وحدها إن اختيرت
    final parts = <String>[];
    for (final s in m.states.values) {
      if (_company != null && s.part.company.key != _company) continue;
      final mine = [for (final r in rs) if (m.companyOf[r.device.id] == s.part.company.key) r];
      final head = '— ${s.part.company.name} —';
      if (mine.isEmpty) {
        if (s.message != null) parts.add('$head\n${s.message}');
        continue;
      }
      parts.add('$head\n${DevicesCheck.reportText(mine, viaVpn: s.viaVpn)}');
    }
    if (!mounted) return;
    // أثناء الفحص: ما لم يكتمل يُقال أوّلاً (من لم يبدأ لا يغيب بصمت)
    if (_run.running) parts.insert(0, tl('لم يكتمل الفحص: {0} من {1}', [_run.done, _run.total]));
    await copyToClipboard(context, parts.join('\n\n'), label: tl('تقرير الفحص'));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        // العنوان يصغر ليتّسع بجانب الأزرار (أضيق شاشة ×١٫٢: «الفحص الشا…»)
        title: FitLine(child: Text(widget.single ? widget.devices.first.name : tl('الفحص الشامل'), maxLines: 1, overflow: TextOverflow.ellipsis)),
        actions: [
          if (widget.onOpenFull != null)
            IconButton(
              key: const ValueKey('check-open-full'),
              tooltip: tl('الصفحة الكاملة (التعديل)'),
              onPressed: widget.onOpenFull,
              icon: const Icon(LucideIcons.settings2300, size: 20),
            ),
          ListenableBuilder(
            listenable: _run,
            builder: (_, __) => Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                key: const ValueKey('check-copy'),
                tooltip: tl('نسخ التقرير'),
                // ٩ نوفمبر: يُنسخ ما اكتمل ولو بقي جهازٌ بطيء يُقرأ
                onPressed: _run.reports.isEmpty ? null : _copyAll,
                icon: const Icon(LucideIcons.copy300, size: 20),
              ),
              IconButton(
                key: const ValueKey('check-again'),
                tooltip: tl('أعد الفحص'),
                onPressed: _run.running ? null : _run.run,
                icon: const Icon(LucideIcons.refreshCw300, size: 20),
              ),
            ]),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: _run,
        builder: (context, _) {
          final rs = _reports;
          final scoped = _scoped(rs);
          final shown = _filter == null ? scoped : scoped.where((r) => r.bucket == _filter).toList();
          return ListView(
            padding: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, Sp.xxl),
            children: [
              _head(rs),
              if (_merged != null) ...[const SizedBox(height: Sp.sm), _companies(_merged!, rs)],
              if (_run.error != null && !_run.running) ...[const SizedBox(height: Sp.sm), _errorBox()],
              if (rs.isNotEmpty && !widget.single) ...[const SizedBox(height: Sp.md), _counts(scoped)],
              for (final r in shown) ...[const SizedBox(height: Sp.sm), _card(r)],
              // يردّ عبر الـVPN ولا معلومات: السبب بكلمة (لا صفحةٌ فارغة بلا تفسير)
              if (widget.single && widget.viaVpn && !_run.running && rs.length == 1 && rs.first.vitals.isEmpty &&
                  rs.first.state != CheckState.down) ...[
                const SizedBox(height: Sp.sm),
                Text(
                  tl('عبر الـVPN وصلنا إلى الجهاز وهو يردّ، لكنّ معلوماته الحيّة لم تُقرأ — للمايكروتك تحتاج خدمة API مفعّلة بالراوتر، ولليوبيكويتي '
                  'يوزر وكلمة مرور الويب الصحيحين (من «الصفحة الكاملة» ⇐ التعديل).'),
                  key: const ValueKey('check-no-vitals'),
                  style: AppType.muted(color: AppColors.textMid),
                ),
              ],
              if (!_run.running && rs.isEmpty && _run.error == null)
                Padding(
                  padding: const EdgeInsets.all(Sp.xl),
                  child: Text(tl('لا أجهزة للفحص'), textAlign: TextAlign.center, style: AppType.body(color: AppColors.textMid)),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _iconBox(IconData icon, AppTone tone, {double size = 40}) => Container(
        width: size,
        height: size,
        decoration:
            BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.icon), border: Border.all(color: tone.softBorder)),
        child: Icon(icon, size: size * 0.5, color: tone.fill),
      );

  BoxDecoration _cardDeco({Color? border}) => BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: border ?? AppColors.border),
        boxShadow: [BoxShadow(color: AppColors.scrim.withValues(alpha: 0.06), blurRadius: 10, offset: const Offset(0, 3))],
      );

  Widget _head(List<DeviceCheckReport> rs) {
    final merged = _merged != null;
    final vpn = widget.viaVpn && !merged;
    final running = _run.running;
    final total = _run.total;
    final title = running
        ? (widget.single ? tl('يقرأ الجهاز…') : tl('يفحص أجهزتك…'))
        : _run.error != null
            ? tl('ما اكتمل الفحص')
            : widget.single
                ? tl('قُرئ الجهاز')
                : tl('فُحصت {0} {1}', [rs.length, rs.length == 1 ? tl('جهاز') : tl('أجهزة')]);
    return Container(
      key: const ValueKey('check-head'),
      padding: const EdgeInsets.all(Sp.md),
      decoration: _cardDeco(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          _iconBox(merged ? LucideIcons.layers300 : (vpn ? LucideIcons.shieldCheck300 : LucideIcons.wifi300),
              vpn || merged ? AppTone.brand : AppTone.success),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: AppType.bodyStrong(color: AppColors.textHi)),
              const SizedBox(height: 2),
              Text(
                merged
                    ? tl('كل الشركات — كلّ شركةٍ بطريقها')
                    : vpn
                        ? (widget.single ? tl('عبر الـVPN — الخادم يقرؤه وأنت بعيد') : tl('عبر الـVPN — الخادم يفحصها وأنت بعيد'))
                        : tl('من شبكتك — الجهاز نفسه، ومشتركو السكترات، ومنافذ السويتشات'),
                style: AppType.micro(color: AppColors.textMid),
              ),
            ]),
          ),
        ]),
        if (running) ...[
          const SizedBox(height: Sp.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(R.pill),
            child: LinearProgressIndicator(
              minHeight: 6,
              // عبر ممرّ الـVPN الفحص نفسه جهازاً جهازاً (٧ نوفمبر) ⇒ عدّادٌ حقيقيّ؛ ويتّصل بالـVPN أوّلاً بلا عدّ
              value: (vpn && !merged && _run.line != null) || total == 0 ? null : _run.done / total,
              backgroundColor: AppColors.surfaceInput,
              color: AppColors.brand,
            ),
          ),
          const SizedBox(height: Sp.xs),
          Text(
              merged || vpn ? (_run.line ?? _progress()) : _progress(),
              key: const ValueKey('check-progress'),
              style: AppType.micro(color: AppColors.textMid)),
        ],
        // ٩ نوفمبر: ما لم يُقرأ وحده — بلا فحصٍ كامل من جديد («كل الشركات» لا: أجهزة غيرها بفحص الخادم)
        if (!running && !merged && _run.error == null && _run.unreadCount > 0) ...[
          const SizedBox(height: Sp.xs),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const ValueKey('check-rerun-unread'),
              onPressed: _run.rerunUnread,
              icon: const Icon(LucideIcons.refreshCw300, size: 16),
              label: Text(tl('أعد قراءة غير المقروء ({0})', [_run.unreadCount])),
            ),
          ),
        ],
      ]),
    );
  }

  /// سطر التقدّم: «يفحص n من N…» — وحين لا يبقى إلّا البطيء «بانتظار n أجهزة بطيئة…» (٩ نوفمبر: البطيء لا يُقطع عند ٢٥ث).
  String _progress() {
    final slow = _run.slowPending.length;
    final left = _run.total - _run.done;
    if (slow > 0 && left <= slow) return tl('بانتظار {0} {1}…', [slow, slow == 1 ? tl('جهاز بطيء') : tl('أجهزة بطيئة')]);
    return tl('يفحص {0} من {1}…{2}', [_run.done, _run.total, slow > 0 ? tl(' · بطيء {0}', [slow]) : '']);
  }

  /// «كل الشركات»: سطرٌ لكلّ شركة — طريقها وعدد أجهزتها، أو لماذا لم تُفحص (بلا VPN تُسمّى، لا «طافية»). شركةٌ لها نتائج تُضغط
  /// فتُعرض أجهزتها وحدها.
  Widget _companies(MergedDevicesCheckRunner m, List<DeviceCheckReport> rs) {
    final withResults = <String>{for (final r in rs) if (m.companyOf[r.device.id] != null) m.companyOf[r.device.id]!};
    final picked = _company == null ? null : m.states[_company]?.part.company;
    final hint = picked != null
        ? tl('«{0}» وحدها — اضغطها ثانيةً لعرض الكلّ', [picked.name])
        : (withResults.length > 1 ? tl('اضغط شركةً لعرض أجهزتها وحدها') : null);
    return Container(
      key: const ValueKey('check-companies'),
      padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.sm),
      decoration: _cardDeco(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final s in m.states.values) _companyRow(s, tappable: withResults.contains(s.part.company.key)),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Sp.sm, Sp.xs, Sp.sm, 0),
            child: Row(children: [
              Icon(picked != null ? LucideIcons.filter300 : LucideIcons.mousePointerClick300, size: 13, color: AppColors.textLow),
              const SizedBox(width: Sp.x6),
              Expanded(
                child: Text(hint,
                    key: const ValueKey('check-companies-hint'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.micro(color: AppColors.textMid)),
              ),
            ]),
          ),
      ]),
    );
  }

  Widget _companyRow(MergedCheckCompanyState s, {bool tappable = false}) {
    final c = s.part.company;
    final on = _company == c.key;
    final n = s.part.devices.length;
    final count = '$n ${n == 1 ? 'جهاز' : 'أجهزة'}';
    final (IconData icon, AppTone tone, String text) = switch (s.status) {
      MergedCheckStatus.waiting => (LucideIcons.hourglass300, AppTone.neutral, tl('بانتظار دورها · {0}', [count])),
      MergedCheckStatus.running => (LucideIcons.loader300, AppTone.brand, '${s.viaVpn ? 'تُفحص عبر VPN الشركة' : 'تُفحص من شبكتك'}… · $count'),
      MergedCheckStatus.done => (
          LucideIcons.circleCheck300,
          AppTone.success,
          '${s.viaVpn ? 'عبر VPN الشركة' : 'من شبكتك'} · $count${s.defaultLimits ? ' · بالحدود الافتراضيّة (تعذّرت قراءة إعداداتها)' : ''}'
        ),
      MergedCheckStatus.noVpn => (LucideIcons.shieldOff300, AppTone.warning, s.message ?? tl('تحتاج VPN للفحص الشامل')),
      MergedCheckStatus.failed => (LucideIcons.triangleAlert300, AppTone.danger, s.message ?? tl('تعذّر الفحص')),
    };
    return Material(
      key: ValueKey('check-company-${c.key}'),
      color: on ? AppTone.brand.softBg : Colors.transparent,
      borderRadius: BorderRadius.circular(R.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.md),
        onTap: tappable || on ? () => _pickCompany(c.key) : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.xs + 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: on ? AppTone.brand.softBorder : Colors.transparent),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Container(
                  width: 8, height: 8, decoration: BoxDecoration(color: AppColors.company(c.colorIndex), shape: BoxShape.circle)),
            ),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.name, style: AppType.bodyStrong(color: AppColors.textHi)),
                const SizedBox(height: 2),
                Text(text, style: AppType.micro(color: s.status == MergedCheckStatus.done ? AppColors.textMid : tone.onSoft)),
              ]),
            ),
            const SizedBox(width: Sp.sm),
            if (on) ...[
              _pill(tl('معروضة'), AppTone.brand),
              const SizedBox(width: Sp.x6),
            ],
            Icon(icon, size: 18, color: s.status == MergedCheckStatus.waiting ? AppColors.textLow : tone.fill),
          ]),
        ),
      ),
    );
  }

  Widget _errorBox() {
    const tone = AppTone.danger;
    return Container(
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.md), border: Border.all(color: tone.softBorder)),
      child: Row(children: [
        Icon(LucideIcons.triangleAlert300, size: 18, color: tone.fill),
        const SizedBox(width: Sp.sm),
        Expanded(child: Text(_run.error!, maxLines: 3, overflow: TextOverflow.ellipsis, style: AppType.body(color: tone.onSoft))),
        TextButton(onPressed: _run.run, child: Text(tl('أعد المحاولة'))),
      ]),
    );
  }

  Widget _counts(List<DeviceCheckReport> rs) {
    Widget chip(CheckBucket s) {
      final n = rs.where((r) => r.bucket == s).length;
      final tone = switch (s) {
        CheckBucket.pending || CheckBucket.stale => AppTone.neutral,
        _ => _stateTone(CheckState.values.byName(s.name)),
      };
      final on = _filter == s;
      final label = DevicesCheck.bucketName(s);
      return InkWell(
        key: ValueKey('check-count-${s.name}'),
        borderRadius: BorderRadius.circular(R.pill),
        onTap: n == 0 && !on ? null : () => setState(() => _filter = on ? null : s),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.xs + 2),
          decoration: BoxDecoration(
            color: on ? tone.solid : tone.softBg,
            borderRadius: BorderRadius.circular(R.pill),
            border: Border.all(color: on ? tone.solid : tone.softBorder),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text('$n', style: AppType.bodyStrong(color: on ? AppColors.onBrand : tone.onSoft)),
            const SizedBox(width: Sp.xs),
            Text(label, style: AppType.label(color: on ? AppColors.onBrand : tone.onSoft)),
          ]),
        ),
      );
    }

    // «الحال فقط» (٩ نوفمبر) قسمٌ وحده حين يوجد — لا يُعدّ «لم يُقرأ» (لا يُقرأ أصلاً بإعداده). والمؤقّت «يقرأ» وما عُرض من آخر
    // قراءةٍ «آخر قراءة» شريحتان وحدهما حين توجدان — لا يُعدّان بحالهما «سليماً» الآن (المراجعة)
    const always = {CheckBucket.down, CheckBucket.warn, CheckBucket.unread, CheckBucket.ok};
    return Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
      for (final s in CheckBucket.values)
        if (always.contains(s) || rs.any((r) => r.bucket == s)) chip(s),
    ]);
  }

  Widget _pill(String text, AppTone tone) => Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 3),
        decoration:
            BoxDecoration(color: tone.softBg, borderRadius: BorderRadius.circular(R.pill), border: Border.all(color: tone.softBorder)),
        child: Text(text, style: AppType.label(color: tone.onSoft)),
      );

  /// «الدور · العنوان · طريق القراءة» (٩ نوفمبر: طريق القراءة وزمنها على السطر «SSH · 18ث» — السبب في الميدان يُرى). العنوان
  /// رابطٌ يفتح صفحة الجهاز بالمتصفح، والزرّ الأيمن/الضغط المطوّل ينسخه (١٨ نوفمبر — المالك: «يفتح صفحة الويب مثل كارت المشترك…
  /// وأقسام الفحص الشامل»).
  Widget _subLine(DeviceCheckReport r) {
    final style = AppType.micro(color: AppColors.textMid);
    final ip = r.device.ip.trim();
    final role = r.roleLabel;
    final read = r.readLine ?? '';
    if (ip.isEmpty) {
      return Text([role, read].where((x) => x.isNotEmpty).join(' · '),
          maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    }
    // العنوان (IP) لا يُقصّ: ما بعده ينزل لسطرٍ ثانٍ حين لا يتّسع الصفّ (أضيق شاشة ×١٫٢: «10.9.0…»)؛ بالعرض المعتاد سطرٌ واحد
    return Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (role.isNotEmpty) Text('$role · ', style: style),
      DeviceIpLink(ip, title: r.device.name, logins: DeviceWebSavedLogins.ofDevice(r.device), style: style),
      if (read.isNotEmpty) Text(' · $read', maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
    ]);
  }

  Widget _card(DeviceCheckReport r) {
    // القراءة جارية ⇒ لونٌ محايد لا لون حالها المؤقّت (المراجعة)
    final tone = r.pending ? AppTone.neutral : _stateTone(r.state);
    return Container(
      key: ValueKey('check-card-${r.device.id}'),
      decoration: _cardDeco(border: r.state == CheckState.ok ? null : tone.softBorder),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          // الضغط المطوّل ينسخ تقرير الجهاز؛ والفتح لكلّ قسمٍ بزرّه وحده
          onLongPress: () => copyToClipboard(context, r.toText(), label: tl('تقرير {0}', [r.device.name])),
          child: Padding(
            padding: const EdgeInsets.all(Sp.md),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                _iconBox(_roleIcon(r.role), tone),
                const SizedBox(width: Sp.sm),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(r.device.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.bodyStrong(color: AppColors.textHi)),
                    const SizedBox(height: 2),
                    _subLine(r),
                    // «كل الشركات»: شركة الجهاز
                    if (_merged?.companyOf[r.device.id] case final key?) ...[
                      const SizedBox(height: 3),
                      CompanyTag(companyKey: key),
                    ],
                  ]),
                ),
                const SizedBox(width: Sp.xs),
                // «يقرأ…» للجاري، والعمر لما عُرض من آخر قراءة دائماً — لا يُقدَّم طازجاً (٩ نوفمبر)
                _pill(r.stateLabel, tone),
              ]),
              if (r.vitals.isNotEmpty) ...[
                const SizedBox(height: Sp.sm),
                Wrap(spacing: Sp.xs, runSpacing: Sp.xs, children: [for (final v in r.vitals) _vital(v.k, v.v)]),
              ],
              if (r.findings.isNotEmpty) ...[
                const SizedBox(height: Sp.sm),
                for (final f in r.findings) _finding(f),
              ],
              if ((r.role == CheckRole.sector || r.role == CheckRole.olt) && r.subs.isNotEmpty) _subs(r),
              if (r.ports.isNotEmpty) _ports(r),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _vital(String k, String v) => Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 4),
        decoration: BoxDecoration(color: AppColors.surfaceInput, borderRadius: BorderRadius.circular(R.sm)),
        child: Text.rich(TextSpan(children: [
          TextSpan(text: '$k ', style: AppType.micro(color: AppColors.textMid)),
          TextSpan(text: v, style: AppType.label(color: AppColors.textHi)),
        ])),
      );

  Widget _finding(CheckFinding f) {
    final tone = _levelTone(f.level);
    return Padding(
      padding: const EdgeInsets.only(top: Sp.xs),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Container(width: 8, height: 8, decoration: BoxDecoration(color: tone.fill, shape: BoxShape.circle)),
        ),
        const SizedBox(width: Sp.sm),
        Expanded(child: Text(f.text, maxLines: 3, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textBody))),
      ]),
    );
  }

  Widget _sectionHead(IconData icon, String text) => Padding(
        padding: const EdgeInsets.only(top: Sp.md, bottom: Sp.xs),
        child: Row(children: [
          Icon(icon, size: 15, color: AppColors.textMid),
          const SizedBox(width: Sp.xs),
          Expanded(child: Text(text, style: AppType.label(color: AppColors.textMid))),
        ]),
      );

  Widget _more(String key, bool open, int hidden, String what) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          key: ValueKey('check-more-$key'),
          onPressed: () => _toggle(key),
          icon: Icon(open ? LucideIcons.chevronUp300 : LucideIcons.chevronDown300, size: 16),
          label: Text(open ? tl('إخفاء') : tl('عرض {0} ({1})', [what, hidden])),
        ),
      );

  Widget _subs(DeviceCheckReport r) {
    final key = '${r.device.id}:subs';
    final open = _open.contains(key);
    final bad = r.subs.where((s) => s.bad).toList();
    final shown = open ? r.subs : bad.take(3).toList();
    final olt = r.role == CheckRole.olt;
    // ٩ نوفمبر: ضوءٌ جزئيّ ⇒ «الضوء n من N» — «كلّه جيّد» للمقروء وحده لا يُقال عن الكلّ
    final partial = olt && (r.lightsWanted ?? 0) > r.subs.length;
    final head = olt
        ? '${partial ? 'الضوء ${r.subs.length} من ${r.lightsWanted}' : 'المشتركون (ONU) ${r.subs.length}'}'
            '${r.subsBad > 0 ? ' — ${r.subsBad} ضوءهم ضعيف' : (partial ? ' — المقروء جيّد' : ' — ضوءهم كلّه جيّد')}'
        : tl('المشتركون {0}{1}', [r.subs.length, r.subsBad > 0 ? tl(' — {0} فيهم مشكلة', [r.subsBad]) : tl(' — كلّهم بخير')]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _sectionHead(LucideIcons.users300, head),
      for (final s in shown) _subRow(s, r.device.id),
      if (r.subs.length > shown.length || open) _more(key, open, r.subs.length - shown.length, tl('كلّ المشتركين')),
    ]);
  }

  /// النقر: صفحة المشترك المطابق بماك جلسته، وإلّا نسخ الماك؛ والضغط المطوّل ينسخ الماك دائماً — المالك ٦ نوفمبر: «لازم تفعل
  /// امكانيه نسخ الماك حتى يعرف وين يحدد او النقر عليه يفتحله اليوزر المشابه ونفس الشي للسكاتر».
  Future<void> _tapSub(CheckSub s, int deviceId) async {
    final user = s.user;
    if (user == null) return _copyMac(s);
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    // «كل الشركات»: مشترك جهاز شركةٍ أخرى من قائمة شركته (موجَّهاً لها) — لا بحث في المفتوحة: اليوزر نفسه قد يكون فيها لغيره
    final sub = _run.subscriberOn(deviceId, user) ??
        (_run.isRemote(deviceId) ? null : await NotificationRouter.findSubscriber(user));
    if (sub == null) {
      messenger?.showSnackBar(SnackBar(content: Text(tl('تعذّر فتح «{0}» الآن — ابحث عنه من «المشتركين»', [user]))));
      return;
    }
    await nav.push(MaterialPageRoute<void>(builder: (_) => SubscriberDetailScreen(sub: sub)));
  }

  Future<void> _copyMac(CheckSub s) async {
    final m = s.mac;
    await copyToClipboard(context, m == null ? s.title : DevicesCheck.fmtMac(m), label: m == null ? tl('الاسم') : tl('الماك'));
  }

  Widget _subRow(CheckSub s, int deviceId) {
    final sigTone = s.weak ? AppTone.warning : (s.light != null ? AppTone.success : Grade.signal(s.signal));
    final mac = s.mac == null ? null : DevicesCheck.fmtMac(s.mac!);
    final showMac = mac != null && mac.toLowerCase() != s.title.toLowerCase();
    return Container(
      margin: const EdgeInsets.only(bottom: Sp.xs),
      decoration: BoxDecoration(
        color: s.bad ? AppTone.warning.softBg : AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.sm),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('check-sub-${s.mac ?? s.name}'),
          onTap: () => _tapSub(s, deviceId),
          onLongPress: () => _copyMac(s),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.xs + 2),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Row(children: [
                    if (s.user != null) ...[
                      Icon(LucideIcons.userCheck300, size: 13, color: s.approx ? AppColors.warning : AppColors.success),
                      const SizedBox(width: 3),
                    ],
                    // اسم المشترك كاملاً يصغر ليتّسع (أضيق شاشة بخطٍّ عريض: «omar.w…»)
                    Flexible(
                      child: FitLine(child: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textHi))),
                    ),
                  ]),
                  if (showMac)
                    Text(
                      '\u2066$mac\u2069${s.approx ? ' · ماكٌ مشابه' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.micro(color: AppColors.textMid),
                    ),
                ]),
              ),
              if (s.light != null) ...[
                const SizedBox(width: Sp.xs),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text('${s.light!.toStringAsFixed(1)} dBm', style: AppType.label(color: sigTone.fill)),
                ),
              ],
              if (s.signal != null) ...[
                const SizedBox(width: Sp.xs),
                // إشارته من جهتنا (عليها الحكم) وتحتها ما نستقبله منه (rx) — المالك: «او تظهرهن الاثنين»
                Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                  // ٨ نوفمبر: الرقم باسمه — tx إشارة المشترك من جهتنا، أو rx حين لا يعطيها الطراز («يطلع rx وليس الاشاره tx»)
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text('${s.rxOnly ? 'rx' : 'tx'} ${s.signal} dBm', style: AppType.label(color: sigTone.fill)),
                  ),
                  if (s.rxSignal != null && s.rxSignal != s.signal)
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text('rx ${s.rxSignal}', style: AppType.micro(color: AppColors.textMid)),
                    ),
                ]),
              ],
              if (s.ccq != null) ...[
                const SizedBox(width: Sp.xs),
                _pill(tl('CCQ {0}٪', [s.ccq]), s.lowCcq ? AppTone.warning : AppTone.success),
              ],
              if (s.rxRate != null || s.txRate != null) ...[
                const SizedBox(width: Sp.xs),
                // كبطاقة الجهاز الكبيرة: ↓الاستقبال ↑الإرسال ثمّ Mbps (المالك ٦ نوفمبر: «مابيها Mbps بس ارقام») — يصغر على الضيّق
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerEnd,
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (s.rxRate != null) ...[
                          Icon(LucideIcons.arrowDown300, size: 10, color: AppColors.chartLine),
                          Text('${s.rxRate}', style: AppType.microBold(color: AppColors.textHi)),
                        ],
                        if (s.rxRate != null && s.txRate != null) const SizedBox(width: 4),
                        if (s.txRate != null) ...[
                          Icon(LucideIcons.arrowUp300, size: 10, color: AppColors.info),
                          Text('${s.txRate}', style: AppType.microBold(color: AppColors.textHi)),
                        ],
                        Text(' Mbps', style: AppType.micro(color: AppColors.textLow)),
                      ]),
                    ),
                  ),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  Widget _ports(DeviceCheckReport r) {
    final key = '${r.device.id}:ports';
    final open = _open.contains(key);
    final flagged = r.ports.where((p) => p.flagged).toList();
    final shown = open ? r.ports : flagged.take(4).toList();
    final head = tl('المنافذ {0}/{1} تعمل'
        '{2}', [r.portsUp ?? 0, r.portsTotal ?? r.ports.length, flagged.isEmpty ? '' : tl(' — {0} فيها ملاحظات', [flagged.length])]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _sectionHead(LucideIcons.cable300, head),
      for (final p in shown) _portRow(p),
      if (r.ports.length > shown.length || open) _more(key, open, r.ports.length - shown.length, tl('كلّ المنافذ')),
    ]);
  }

  Widget _portRow(CheckPort p) {
    final tone = p.level == null ? (p.up ? AppTone.success : AppTone.neutral) : _levelTone(p.level!);
    return Container(
      margin: const EdgeInsets.only(bottom: Sp.xs),
      padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.xs + 2),
      decoration: BoxDecoration(
        color: p.flagged ? tone.softBg : AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.sm),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
              width: 8, height: 8, decoration: BoxDecoration(color: p.up ? AppColors.success : AppColors.textLow, shape: BoxShape.circle)),
          const SizedBox(width: Sp.sm),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Text(p.name, style: AppType.label(color: AppColors.textHi)),
          ),
          const Spacer(),
          Text(p.up ? (p.speed ?? tl('يعمل')) : tl('متوقّف'), style: AppType.micro(color: AppColors.textMid)),
        ]),
        for (final n in p.notes)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: Sp.md + 4, top: 2),
            child: Text(n, style: AppType.micro(color: tone.onSoft)),
          ),
      ]),
    );
  }
}
