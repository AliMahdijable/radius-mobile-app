import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/main_traffic_api.dart';
import '../../core/util/bidi.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../services/active_company.dart';
import '../../services/main_traffic_installer.dart';
import '../../services/main_traffic_live.dart';
import '../../services/mt_watch_installer.dart' show MtWatchInstaller;
import '../../services/vpn_now.dart';
import '../../theme/colors.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import 'main_server_sheet.dart';
import 'main_traffic_chart.dart';
import 'main_traffic_settings.dart';
import 'main_traffic_store.dart';
import 'main_traffic_text.dart';
import 'main_traffic_visibility.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «حركة المرور» بالرئيسيّة (٢١ ديسمبر — المالك: «اي ابدي بحركة المرور ودخلها بنسخة 221»): ما يدخل من خطّ المزوّد الآن ورسمة اليوم
/// بالأعلى والمتوسّط والأدنى واستهلاك اليوم — من السيرفر الرئيسيّ (مايكروتك «الأجهزة»). قبل الإضافة: بطاقةٌ تطلبه (للمدير ومن يملك
/// «إدارة الأجهزة») و«ليس الآن» يخفيها. غير مفتوحٍ للحساب أو بلا «عرض الأجهزة» ⇒ لا شيء ولا مساحة.
///
/// ٢٥ ديسمبر (المالك: «كارت الترفك ليس لحضي قراءاته وتتاخر كلش… اريد مراقبه لحضيه ان كان ع البرج نفسه وحتى ان كان خارج برج ع vpn»
/// + «والكراف مينرسم اصلا فقط نقطه ثابته»): والبطاقة ظاهرة تُقرأ الأرقام من السيرفر نفسه كلّ ثانية ([MainTrafficLive]) برسمةٍ حيّة؛
/// وحال الخادم (رسمة اليوم والأعلى والأدنى من بلاغ الدقيقة) تبقى كما هي. «مباشر» تُقال للقراءة اللحظيّة وحدها.
///
/// ٢٦ ديسمبر: قسمٌ من «تصميم الرئيسيّة» بترتيبه وظهوره، وإخفاؤها وإرجاعها من [MainTrafficVisibility].
class MainTrafficCard extends StatefulWidget {
  const MainTrafficCard({super.key, this.gapAbove = false});

  /// مسافتها معها — تحتها افتراضاً، وفوقها حين يسبقها قسمٌ بلا فراغٍ بعده؛ فلا مساحة حين لا تُعرض.
  final bool gapAbove;

  /// تُرسم الآن؟ (الميزة مفتوحة للصفحة، غير مخفيّةٍ على الجهاز، وفيها سيرفرٌ مضاف أو يقدر من يراها أن يضيفه)
  static bool draws(MainTrafficStatus? s, bool hidden) => s != null && s.available && !hidden && (s.config != null || s.canEdit);

  /// كلّ كم تُعاد الحال والبطاقة ظاهرة (الراوتر يبلّغ كلّ دقيقة)
  static Duration refreshEvery = const Duration(seconds: 60);

  @override
  State<MainTrafficCard> createState() => _MainTrafficCardState();
}

class _MainTrafficCardState extends State<MainTrafficCard> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    MainTrafficStore.loadHidden();
    _refresh();
    _timer = Timer.periodic(MainTrafficCard.refreshEvery, (_) => _refresh());
    ActiveCompany.listenable.addListener(_onCompany);
  }

  @override
  void dispose() {
    _timer?.cancel();
    ActiveCompany.listenable.removeListener(_onCompany);
    super.dispose();
  }

  void _onCompany() {
    MainTrafficStore.reset();
    MainTrafficStore.loadHidden();
    _refresh();
  }

  Future<void> _refresh() async {
    final s = await MainTrafficStore.load();
    // «من التطبيق»: والبطاقة ظاهرة نقرأ المنفذ ونرسل المعدّل
    if (s != null && s.available && s.config != null && !s.config!.push) {
      await MainTrafficStore.sampleOnce(s);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MainTrafficStatus?>(
      valueListenable: MainTrafficStore.status,
      builder: (context, s, _) => ValueListenableBuilder<bool>(
        valueListenable: MainTrafficStore.hidden,
        builder: (context, hidden, _) {
          if (s == null || !MainTrafficCard.draws(s, hidden)) return const SizedBox.shrink();
          return Padding(
            padding: widget.gapAbove ? const EdgeInsets.only(top: Sp.md) : const EdgeInsets.only(bottom: Sp.md),
            child: s.config == null ? MtAskCard(status: s, onChanged: _refresh) : MtTrafficPanel(status: s, onChanged: _refresh),
          );
        },
      ),
    );
  }
}

BoxDecoration _cardDecor({Color? border}) => BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(R.card),
      border: Border.all(color: border ?? AppColors.border),
    );

/// ناظرٌ للقراءة اللحظيّة: يسجّل نفسه ما دام لصفحته سيرفرٌ يُقرأ، ويقول هل يراه أحدٌ الآن (تبويبه ظاهر، لا صفحة فوقه، التطبيق أمام
/// المستخدم) — فلا تبقى جلسةٌ على السيرفر لبطاقةٍ لا يراها أحد.
mixin _MtLiveOwner<T extends StatefulWidget> on State<T>, WidgetsBindingObserver {
  bool _resumed = true;
  bool _ticker = true;
  ModalRoute<dynamic>? _route;

  bool _liveVisible() => mounted && _resumed && _ticker && (_route?.isCurrent ?? true);

  void syncLive(MainTrafficStatus? s) {
    final cfg = s?.config;
    MtServerCandidate? d;
    if (s != null && cfg != null) {
      for (final c in s.candidates) {
        if (c.id == cfg.deviceId) d = c;
      }
    }
    if (cfg == null || cfg.deviceMissing || cfg.noIface || d == null || !d.hasCreds || d.ip.isEmpty) {
      MainTrafficLive.detach(this);
    } else {
      MainTrafficLive.attach(this, device: d, iface: cfg.iface, visible: _liveVisible);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ticker = TickerMode.valuesOf(context).enabled;
    _route = ModalRoute.of(context);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // inactive: نافذة الحاسبة بلا تركيز ما زالت تُرى
    _resumed = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    MainTrafficLive.detach(this);
    super.dispose();
  }
}

/// قبل الإضافة: «اعرف حركة الإنترنت في شبكتك».
class MtAskCard extends StatelessWidget {
  const MtAskCard({super.key, required this.status, required this.onChanged});
  final MainTrafficStatus status;
  final Future<void> Function() onChanged;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final sug = status.suggested;
    return Container(
      key: const ValueKey('mt-ask'),
      padding: const EdgeInsets.all(Sp.lg),
      decoration: _cardDecor(border: AppColors.brandSoftBorder),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(LucideIcons.activity300, size: 20, color: AppColors.brand),
          const SizedBox(width: Sp.sm),
          Expanded(child: Text(tl('اعرف حركة الإنترنت في شبكتك'), style: AppType.cardTitleBold(color: AppColors.textHi))),
        ]),
        const SizedBox(height: Sp.sm),
        Text(
          tl('أضِف سيرفرك الرئيسيّ — المايكروتك الذي يدخل منه خطّ المزوّد — لنعرض التحميل والرفع لحظةً بلحظة، وأعلى ساعات اليوم وأدناها، واستهلاك اليوم.'),
          style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.65),
        ),
        if (sug != null) ...[
          const SizedBox(height: Sp.md),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm + 2),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(R.lg), border: Border.all(color: AppColors.border)),
            child: Row(children: [
              Icon(LucideIcons.server300, size: 18, color: AppColors.textMid),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tl('في أجهزتك'), style: AppType.micro(color: AppColors.textLow)),
                  Text(sug.name, style: AppType.bodyBold(color: AppColors.textHi), maxLines: 1, overflow: TextOverflow.ellipsis),
                  if ((sug.model ?? '').isNotEmpty)
                    Text(iso(sug.model!), style: AppType.micro(color: AppColors.textMid), maxLines: 1, overflow: TextOverflow.ellipsis),
                ]),
              ),
              const SizedBox(width: Sp.sm),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 1),
                decoration: BoxDecoration(color: AppColors.successSoftBg, borderRadius: BorderRadius.circular(R.pill)),
                child: Text(tl('مقترح'), style: AppType.microBold(color: AppColors.success)),
              ),
            ]),
          ),
        ],
        const SizedBox(height: Sp.md),
        FilledButton.icon(
          key: const ValueKey('mt-add'),
          onPressed: () async {
            final ok = await showMainServerSheet(context, status);
            if (ok == true) await onChanged();
          },
          icon: const Icon(LucideIcons.plus300, size: 18),
          label: Text(tl('أضِف السيرفر الرئيسيّ'), style: AppType.buttonBold(color: AppColors.onBrand)),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.brand,
            foregroundColor: AppColors.onBrand,
            minimumSize: const Size.fromHeight(46),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.lg)),
          ),
        ),
        TextButton(
          key: const ValueKey('mt-later'),
          onPressed: () => hideMainTraffic(context),
          style: TextButton.styleFrom(foregroundColor: AppColors.textMid),
          child: Text(tl('ليس الآن'), style: AppType.bodyBold(color: AppColors.textMid)),
        ),
      ]),
    );
  }
}

/// بعد الإضافة: الآن · الرسمة · الأعلى والمتوسّط والأدنى · الاستهلاك — أو ما ينقص (لم تصل قراءة، السيرفر ساكت، المنفذ غاب).
class MtTrafficPanel extends StatefulWidget {
  const MtTrafficPanel({super.key, required this.status, required this.onChanged, this.inSheet = false});
  final MainTrafficStatus status;
  final Future<void> Function() onChanged;
  final bool inSheet;

  /// يُبدَّل بالاختبار: الساعة.
  static int Function() nowMs = () => DateTime.now().millisecondsSinceEpoch;

  @override
  State<MtTrafficPanel> createState() => _MtTrafficPanelState();
}

class _MtTrafficPanelState extends State<MtTrafficPanel> with WidgetsBindingObserver, _MtLiveOwner<MtTrafficPanel> {
  bool _checking = false;
  String? _reach;

  /// null = تلقائيّ: «الآن» ما دامت القراءة اللحظيّة تصل
  bool? _showLive;

  @override
  void initState() {
    super.initState();
    syncLive(widget.status);
  }

  @override
  void didUpdateWidget(MtTrafficPanel old) {
    super.didUpdateWidget(old);
    syncLive(widget.status);
  }

  MtServerCandidate? get _dev {
    final cfg = widget.status.config;
    for (final c in widget.status.candidates) {
      if (cfg != null && c.id == cfg.deviceId) return c;
    }
    return null;
  }

  Future<void> _checkReach() async {
    final d = _dev;
    if (d == null) return;
    setState(() {
      _checking = true;
      _reach = null;
    });
    try {
      final creds = await MainServerSheet.credsOf(d.id);
      final r = await MtWatchInstaller.checkReach(ip: d.ip, protocol: d.protocol, apiPort: d.apiPort, creds: creds);
      if (mounted) setState(() => _reach = r.ok ? tl('السيرفر يصل خادمنا الآن — القراءة تعود خلال دقيقة.') : r.reason);
    } catch (e) {
      if (mounted) setState(() => _reach = MainTrafficInstaller.why(e));
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _menu() async {
    final s = widget.status;
    final pick = await showAppSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (ctx) => DesignSheet(
        header: SheetHeaderBar(
          icon: LucideIcons.activity300,
          title: tl('حركة المرور'),
          subtitle: tl('السيرفر الرئيسيّ: {0}', [MtText.device(s.config!)]),
          onClose: () => Navigator.of(ctx).pop(),
        ),
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (s.canEdit) _menuRow(ctx, 'change', LucideIcons.repeat300, tl('تغيير السيرفر أو المنفذ')),
          if (_canReturn) _menuRow(ctx, 'show', LucideIcons.eye300, tl('إظهار في الرئيسيّة')),
          if (s.canEdit) _menuRow(ctx, 'remove', LucideIcons.trash2300, tl('إزالة السيرفر الرئيسيّ'), danger: true),
          if (!widget.inSheet) _menuRow(ctx, 'hide', LucideIcons.eyeOff300, tl('إخفاء من الرئيسيّة')),
        ]),
      ),
    );
    if (!mounted || pick == null) return;
    switch (pick) {
      case 'change':
        final ok = await showMainServerSheet(context, s);
        if (ok == true) await widget.onChanged();
      case 'remove':
        final yes = await showConfirmSheet(
          context,
          title: tl('إزالة السيرفر الرئيسيّ؟'),
          message: tl('تتوقّف «حركة المرور» ويُحذف سكربتها من السيرفر إن وصلناه. تستطيع إضافته من جديد متى شئت.'),
          confirmLabel: tl('إزالة'),
          icon: LucideIcons.trash2300,
          tone: AppTone.danger,
        );
        if (yes != true || !mounted) return;
        final d = _dev;
        String? routerErr;
        try {
          final creds = d == null ? <String, dynamic>{} : await MainServerSheet.credsOf(d.id);
          final r = await MainTrafficInstaller.uninstall(
              ip: d?.ip ?? '', protocol: d?.protocol, apiPort: d?.apiPort, creds: creds, touchRouter: d != null && d.hasCreds && s.config!.push);
          routerErr = r.routerError;
        } catch (e) {
          routerErr = MainTrafficInstaller.why(e);
        }
        if (!mounted) return;
        final msg = routerErr == null
            ? tl('أُزيل السيرفر الرئيسيّ')
            : tl('أُزيل عندنا — وتعذّر الحذف من السيرفر: {0}', [routerErr]);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(msg, style: AppType.body(color: AppColors.onBrand))));
        await widget.onChanged();
      case 'show':
        final m = ScaffoldMessenger.maybeOf(context);
        final ok = await MainTrafficVisibility.show();
        // الشريط تحت الورقة لا يُرى ⇒ تُغلق قبله
        if (mounted && (_route?.isCurrent ?? false)) Navigator.of(context).pop();
        tellMainTrafficShown(m, ok);
      case 'hide':
        await hideMainTraffic(context);
    }
  }

  /// من ورقة «الترابط» وهي مخفيّةٌ من الرئيسيّة: تُرجَع من هنا أيضاً.
  bool get _canReturn => widget.inSheet && !MainTrafficVisibility.shown && !MainTrafficVisibility.lockedByManager;

  Widget _menuRow(BuildContext ctx, String id, IconData icon, String label, {bool danger = false}) => InkWell(
        key: ValueKey('mt-menu-$id'),
        onTap: () => Navigator.of(ctx).pop(id),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Sp.md),
          child: Row(children: [
            Icon(icon, size: 19, color: danger ? AppColors.error : AppColors.textMid),
            const SizedBox(width: Sp.md),
            Expanded(child: Text(label, style: AppType.bodyBold(color: danger ? AppColors.error : AppColors.textHi))),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ValueListenableBuilder<MtLiveState>(
      valueListenable: MainTrafficLive.state,
      builder: (context, live, _) => _panel(context, live),
    );
  }

  Widget _panel(BuildContext context, MtLiveState live) {
    final s = widget.status;
    final cfg = s.config!;
    final now = MtTrafficPanel.nowMs();
    final today = cfg.today;
    // القراءة اللحظيّة تصل الآن من السيرفر نفسه — وإلّا فالمعروض آخر ما بلّغه لخادمنا (معدّل دقيقة)
    final liveOn = !cfg.deviceMissing && !cfg.noIface && live.liveAt(now);

    final Widget state;
    if (cfg.deviceMissing) {
      state = _warn(tl('السيرفر حُذف من «الأجهزة» — أضِفه من جديد'), null, null);
    } else if (cfg.noIface) {
      state = _warn(tl('المنفذ {0} لم يعد موجوداً على السيرفر — اختره من جديد', [iso(cfg.iface)]), tl('اختر المنفذ'), () async {
        final ok = await showMainServerSheet(context, s);
        if (ok == true) await widget.onChanged();
      });
    } else if (!liveOn && !cfg.hasReading) {
      final hint = _liveHint(live, false);
      state = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _info(
          _noWord(cfg, now) ? tl('لم يصلنا شيءٌ من السيرفر بعد') : tl('ننتظر أوّل قراءة'),
          cfg.push ? tl('يصلنا بلاغٌ كلّ دقيقة، وأوّل رقمٍ بعد بلاغين.') : tl('الأرقام تُقرأ والتطبيق مفتوح.'),
        ),
        if (_noWord(cfg, now)) _reachRow(),
        if (hint != null) ...[const SizedBox(height: Sp.sm), hint],
      ]);
    } else {
      state = _reading(cfg, today, now, live, liveOn);
    }

    final freshWord = liveOn ? tl('مباشر') : (cfg.lastMs != null ? MtText.ago(cfg.lastMs!, now) : tl('ننتظر'));
    return Container(
      key: const ValueKey('mt-panel'),
      padding: EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, widget.inSheet ? Sp.md : Sp.lg),
      decoration: widget.inSheet ? null : _cardDecor(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(LucideIcons.activity300, size: 20, color: AppColors.brand),
          const SizedBox(width: Sp.sm),
          Expanded(child: Text(tl('حركة المرور'), style: AppType.cardTitleBold(color: AppColors.textHi), maxLines: 1)),
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(shape: BoxShape.circle, color: liveOn ? AppColors.success : AppColors.borderStrong),
          ),
          const SizedBox(width: Sp.xs + 2),
          Text(freshWord, key: const ValueKey('mt-fresh'), style: AppType.microBold(color: liveOn ? AppColors.success : AppColors.textMid)),
          // بورقة «الترابط» لمن لا يغيّر السيرفر ولا شيء يرجّعه: لا قائمةٌ فارغة
          if (!widget.inSheet || widget.status.canEdit || _canReturn)
            SizedBox(
              width: 34,
              height: 34,
              child: IconButton(
                key: const ValueKey('mt-menu'),
                padding: EdgeInsets.zero,
                onPressed: _menu,
                icon: Icon(LucideIcons.ellipsisVertical300, size: 18, color: AppColors.textMid),
              ),
            )
          else
            const SizedBox(height: 34),
        ]),
        Text(
          liveOn && live.viaVpn ? tl('السيرفر الرئيسيّ: {0} — عبر VPN', [MtText.device(cfg)]) : tl('السيرفر الرئيسيّ: {0}', [MtText.device(cfg)]),
          style: AppType.muted(color: AppColors.textMid),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: Sp.sm + 2),
        state,
      ]),
    );
  }

  /// سكربت الإرسال ثُبّت ولم يصلنا منه بلاغٌ واحد منذ ثلاث دقائق.
  bool _noWord(MtConfig cfg, int now) {
    final silentSince = cfg.installedMs ?? cfg.firstMs;
    return cfg.push && cfg.pushMs == null && silentSince != null && now - silentSince > 3 * 60 * 1000;
  }

  Widget _reading(MtConfig cfg, MtToday? today, int now, MtLiveState live, bool liveOn) {
    final (dv, du) = MtText.rate(liveOn ? live.last!.rx : cfg.rxBps);
    final (uv, uu) = MtText.rate(liveOn ? live.last!.tx : cfg.txBps);
    Widget big(String label, IconData icon, String v, String u, Color c) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, size: 14, color: AppColors.textMid),
            const SizedBox(width: 3),
            Text(label, style: AppType.muted(color: AppColors.textMid)),
          ]),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                Text(v, style: AppType.amount(color: c)),
                const SizedBox(width: 4),
                Text(u, style: AppType.muted(color: AppColors.textMid)),
              ]),
            ),
          ),
        ]);
    final hasDay = today != null && !today.empty;
    final covered = hasDay ? MtText.coverage(today, now, firstEverMs: cfg.firstMs) : null;
    final showLive = liveOn && ((_showLive ?? true) || !hasDay);
    final hint = liveOn ? null : _liveHint(live, cfg.hasReading);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: big(tl('تحميل'), LucideIcons.arrowDown300, dv, du, AppColors.brand)),
          VerticalDivider(width: Sp.lg, thickness: 1, color: AppColors.borderSoft),
          Expanded(child: big(tl('رفع'), LucideIcons.arrowUp300, uv, uu, AppColors.textBody)),
        ]),
      ),
      // بلاغ الدقيقة لخادمنا (رسمة اليوم): ساكتٌ أو لم يبدأ — يُقال حتى والقراءة اللحظيّة تصل
      if (cfg.hasReading && !cfg.fresh) ...[
        const SizedBox(height: Sp.sm),
        liveOn
            ? _info(tl('بلاغ الدقيقة متوقّف'), tl('رسمة اليوم لا تكتمل — آخر بلاغ {0}.', [MtText.ago(cfg.lastMs!, now)]))
            : _info(tl('السيرفر لا يرسل الآن'), tl('آخر قراءة {0}.', [MtText.ago(cfg.lastMs!, now)])),
        if (cfg.push) _reachRow(),
      ] else if (!cfg.hasReading) ...[
        const SizedBox(height: Sp.sm),
        _info(
          tl('رسمة اليوم لم تبدأ بعد'),
          cfg.push ? tl('تبدأ بعد أوّل بلاغين من السيرفر (دقيقتان).') : tl('تُبنى من قراءة التطبيق وهو مفتوح.'),
        ),
        if (_noWord(cfg, now)) _reachRow(),
      ],
      if (hint != null) ...[const SizedBox(height: Sp.sm), hint],
      if (liveOn || hasDay) ...[
        const SizedBox(height: Sp.sm),
        if (liveOn && hasDay) ...[_tabs(showLive), const SizedBox(height: Sp.xs)],
        if (showLive)
          MtLiveChart(key: const ValueKey('mt-live-chart'), samples: live.samples, nowMs: now, windowMs: MainTrafficLive.window.inMilliseconds)
        else
          MtChart(today: today!, nowMs: now, firstEverMs: cfg.firstMs),
        const SizedBox(height: Sp.xs),
        Row(children: [
          _legend(AppColors.brand, tl('تحميل')),
          const SizedBox(width: Sp.md),
          _legend(AppColors.textLow, tl('رفع')),
        ]),
      ],
      if (hasDay) ...[
        const SizedBox(height: Sp.sm + 2),
        _stats(today),
        const SizedBox(height: Sp.sm + 2),
        Wrap(alignment: WrapAlignment.spaceBetween, spacing: Sp.md, runSpacing: 2, children: [
          Text(tl('استهلاك اليوم {0}', [iso(MtText.bytes(today.rxBytes + today.txBytes))]),
              key: const ValueKey('mt-volume'), style: AppType.muted(color: AppColors.textMid)),
          if (covered != null) Text(covered, key: const ValueKey('mt-coverage'), style: AppType.muted(color: AppColors.textLow)),
        ]),
      ],
    ]);
  }

  /// «الآن» (الرسمة الحيّة) · «اليوم» (من بلاغ الدقيقة).
  Widget _tabs(bool showLive) {
    Widget tab(String key, String label, bool on, VoidCallback onTap) => InkWell(
          key: ValueKey(key),
          borderRadius: BorderRadius.circular(R.pill),
          onTap: on ? null : onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 30),
            padding: const EdgeInsets.symmetric(horizontal: Sp.md),
            decoration: BoxDecoration(
              color: on ? AppColors.brandSoftBg : null,
              borderRadius: BorderRadius.circular(R.pill),
              border: Border.all(color: on ? AppColors.brandSoftBorder : AppColors.border),
            ),
            child: Center(
              widthFactor: 1,
              child: Text(label, style: AppType.microBold(color: on ? AppColors.brand : AppColors.textMid)),
            ),
          ),
        );
    return Row(children: [
      tab('mt-tab-live', tl('الآن'), showLive, () => setState(() => _showLive = true)),
      const SizedBox(width: Sp.xs + 2),
      tab('mt-tab-day', tl('اليوم'), !showLive, () => setState(() => _showLive = false)),
    ]);
  }

  /// لماذا لا قراءة لحظيّة الآن — وما يعيدها. null: تصل، أو تُفتح، أو لا تُطلب. [minute]: تحتها أرقام بلاغ الدقيقة فيُقال ذلك.
  Widget? _liveHint(MtLiveState live, bool minute) {
    final String why;
    var vpn = false;
    switch (live.phase) {
      case MtLivePhase.unsupported:
        why = tl('القراءة اللحظيّة تحتاج خدمة API أو الويب على السيرفر.');
      case MtLivePhase.denied:
        why = tl('السيرفر رفض بيانات الدخول — صحّحها من «الأجهزة» لتعود القراءة اللحظيّة.');
      case MtLivePhase.unreachable:
        if (live.canVpn) {
          vpn = true;
          why = tl('التطبيق لا يصل السيرفر الآن، فلا قراءة لحظيّة.');
        } else if (VpnNow.isOn) {
          why = tl('تعذّر الوصول إلى السيرفر عبر VPN، فلا قراءة لحظيّة.');
        } else {
          why = tl('القراءة اللحظيّة تعمل حين يصل التطبيق شبكة السيرفر.');
        }
      case MtLivePhase.idle:
      case MtLivePhase.connecting:
      case MtLivePhase.live:
        return null;
    }
    // خارج الاستيفاء: مفتاح ترجمةٍ داخل `'${tl(…)}'` لا يلتقطه جامع المفاتيح
    final minuteNote = tl('المعروض معدّل آخر دقيقة.');
    final text = minute ? '$why $minuteNote' : why;
    return Column(key: const ValueKey('mt-live-hint'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Icon(LucideIcons.wifiOff300, size: 14, color: AppColors.textLow),
        ),
        const SizedBox(width: Sp.xs + 2),
        Expanded(child: Text(text, style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5))),
      ]),
      if (vpn)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey('mt-live-vpn'),
            onPressed: () => MainTrafficLive.enterVpn(),
            icon: const Icon(LucideIcons.shieldCheck300, size: 16),
            label: Text(tl('اقرأ لحظيّاً عبر VPN'), style: AppType.bodyBold(color: AppColors.brand)),
            style: TextButton.styleFrom(foregroundColor: AppColors.brand),
          ),
        ),
    ]);
  }

  Widget _legend(Color c, String s) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 14, height: 2, color: c),
        const SizedBox(width: 6),
        Text(s, style: AppType.micro(color: AppColors.textMid)),
      ]);

  Widget _stats(MtToday t) {
    Widget cell(String label, int? bps, String foot, String key) => Expanded(
          child: Padding(
            key: ValueKey(key),
            padding: const EdgeInsets.symmetric(vertical: Sp.sm, horizontal: Sp.xs),
            child: Column(children: [
              Text(label, style: AppType.micro(color: AppColors.textMid)),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(iso(MtText.rateLine(bps)), style: AppType.statValue(color: AppColors.textHi), maxLines: 1),
              ),
              Text(foot, style: AppType.micro(color: AppColors.textLow), maxLines: 1),
            ]),
          ),
        );
    return Container(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(R.lg), border: Border.all(color: AppColors.border)),
      child: IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          cell(tl('الأعلى'), t.max?.bps, t.max == null ? '—' : MtText.hhmm(t.max!.atMs), 'mt-max'),
          VerticalDivider(width: 1, thickness: 1, color: AppColors.border),
          cell(tl('المتوسّط'), t.avgBps, tl('اليوم'), 'mt-avg'),
          VerticalDivider(width: 1, thickness: 1, color: AppColors.border),
          cell(tl('الأدنى'), t.min?.bps, t.min == null ? '—' : MtText.hhmm(t.min!.atMs), 'mt-min'),
        ]),
      ),
    );
  }

  Widget _info(String title, String body) => Container(
        padding: const EdgeInsets.all(Sp.md),
        decoration: BoxDecoration(color: AppColors.surfaceInput, borderRadius: BorderRadius.circular(R.lg)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: AppType.bodyBold(color: AppColors.textHi)),
          const SizedBox(height: 2),
          Text(body, style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5)),
        ]),
      );

  Widget _warn(String title, String? action, VoidCallback? onAction) => Container(
        padding: const EdgeInsets.all(Sp.md),
        decoration: BoxDecoration(color: AppColors.warningSoftBg, borderRadius: BorderRadius.circular(R.lg)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(LucideIcons.triangleAlert300, size: 18, color: AppColors.warning),
            const SizedBox(width: Sp.sm),
            Expanded(child: Text(title, style: AppType.bodyBold(color: AppColors.warningOnSoft))),
          ]),
          if (action != null && onAction != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(44, 32), foregroundColor: AppColors.brand),
              child: Text(action, style: AppType.bodyBold(color: AppColors.brand)),
            ),
        ]),
      );

  Widget _reachRow() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey('mt-reach'),
            onPressed: _checking || _dev == null ? null : _checkReach,
            icon: _checking
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(LucideIcons.radar300, size: 16),
            label: Text(tl('افحص الربط'), style: AppType.bodyBold(color: AppColors.brand)),
            style: TextButton.styleFrom(foregroundColor: AppColors.brand),
          ),
        ),
        if (_reach != null) Text(_reach!, style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5)),
      ]);
}

/// «الترابط» بالأبراج: مدخل الإنترنت من السيرفر الرئيسيّ أعلى الشاشة — الآن ↓/↑، ونقرةٌ تفتح البطاقة كاملةً. بلا سيرفرٍ مضاف: سطرٌ
/// يدعو لإضافته (لمن يملك الإضافة). غير مفتوحٍ ⇒ لا شيء.
class MainTrafficEntry extends StatefulWidget {
  const MainTrafficEntry({super.key});

  @override
  State<MainTrafficEntry> createState() => _MainTrafficEntryState();
}

class _MainTrafficEntryState extends State<MainTrafficEntry> with WidgetsBindingObserver, _MtLiveOwner<MainTrafficEntry> {
  @override
  void initState() {
    super.initState();
    MainTrafficVisibility.prime();
    MainTrafficStore.status.addListener(_onStatus);
    _onStatus();
  }

  void _onStatus() => syncLive(MainTrafficStore.status.value);

  @override
  void dispose() {
    MainTrafficStore.status.removeListener(_onStatus);
    super.dispose();
  }

  Future<void> _open(MainTrafficStatus s) => showAppSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: AppColors.scrim,
        builder: (ctx) => ValueListenableBuilder<MainTrafficStatus?>(
          valueListenable: MainTrafficStore.status,
          builder: (ctx, cur, _) {
            final st = cur ?? s;
            return DesignSheet(
              header: SheetHeaderBar(
                icon: LucideIcons.globe300,
                title: tl('الإنترنت من المزوّد'),
                subtitle: tl('السيرفر الرئيسيّ: {0}', [MtText.device(st.config!)]),
                onClose: () => Navigator.of(ctx).pop(),
              ),
              bodyPadding: EdgeInsets.zero,
              body: st.config == null
                  ? const SizedBox.shrink()
                  : MtTrafficPanel(status: st, onChanged: () async => MainTrafficStore.load(), inSheet: true),
            );
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return ValueListenableBuilder<MainTrafficStatus?>(
      valueListenable: MainTrafficStore.status,
      builder: (context, s, _) {
        if (s == null || !s.available) return const SizedBox.shrink();
        final cfg = s.config;
        if (cfg == null) {
          if (!s.canEdit) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.sm),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('mt-entry-add'),
                onPressed: () async {
                  final ok = await showMainServerSheet(context, s);
                  if (ok != true) return;
                  // أضافه بنفسه بعد «ليس الآن» ⇒ يراه بالرئيسيّة أيضاً
                  if (!MainTrafficVisibility.shown) await MainTrafficVisibility.show();
                  await MainTrafficStore.load();
                },
                icon: const Icon(LucideIcons.globe300, size: 16),
                label: Text(tl('أضِف السيرفر الرئيسيّ لترى ما يدخل من المزوّد'), style: AppType.bodyBold(color: AppColors.brand)),
                style: TextButton.styleFrom(foregroundColor: AppColors.brand),
              ),
            ),
          );
        }
        return ValueListenableBuilder<MtLiveState>(
          valueListenable: MainTrafficLive.state,
          builder: (context, live, _) => _row(s, cfg, live),
        );
      },
    );
  }

  Widget _row(MainTrafficStatus s, MtConfig cfg, MtLiveState live) {
    final now = MtTrafficPanel.nowMs();
    final liveOn = !cfg.deviceMissing && !cfg.noIface && live.liveAt(now);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.sm),
      child: InkWell(
        key: const ValueKey('mt-entry'),
        borderRadius: BorderRadius.circular(R.md),
        onTap: () => _open(s),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm + 1),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(color: AppColors.brandSoftBorder),
          ),
          // العنوان بسطره كاملاً، وتحته المعدّلان ثمّ الحال — وما ضاق عنه السطر ينزل (كان العنوان يُقصّ والحال تنكسر على 320 بخطٍّ كبير)
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(LucideIcons.globe300, size: 18, color: AppColors.brand),
            ),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tl('الإنترنت ← {0}', [cfg.deviceName ?? '#${cfg.deviceId}']),
                    style: AppType.bodyBold(color: AppColors.textHi), maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: Sp.sm,
                    runSpacing: 2,
                    children: [
                      // التحميل يمين (يُقرأ أوّلاً) والرفع يساره؛ كلٌّ رقمٌ لاتينيّ معزول بسهمه
                      if (liveOn || cfg.hasReading)
                        Row(mainAxisSize: MainAxisSize.min, children: [
                          mtRateChip(LucideIcons.arrowDown300, liveOn ? live.last!.rx : cfg.rxBps, AppColors.brand),
                          const SizedBox(width: Sp.sm),
                          mtRateChip(LucideIcons.arrowUp300, liveOn ? live.last!.tx : cfg.txBps, AppColors.textBody),
                        ]),
                      Text(liveOn ? tl('مباشر') : (cfg.lastMs != null ? MtText.ago(cfg.lastMs!, now) : tl('ننتظر أوّل قراءة')),
                          key: const ValueKey('mt-entry-fresh'), style: AppType.micro(color: liveOn ? AppColors.success : AppColors.textMid)),
                    ],
                  ),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// رقم معدّلٍ لاتينيّ بسهمه («↓ 268 Mbps») معزولاً — يُصفّ بصفٍّ عربيّ فيأتي الأوّل يميناً.
Widget mtRateChip(IconData icon, int? bps, Color color, {bool small = false}) => Directionality(
      textDirection: TextDirection.ltr,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: small ? 13 : 14, color: AppColors.textMid),
        Text(small ? MtText.rate(bps).$1 : MtText.rateLine(bps),
            style: small ? AppType.microBold(color: AppColors.textHi) : AppType.bodyBold(color: color)),
      ]),
    );
