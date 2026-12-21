import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/agent_alerts_api.dart';
import '../../api/company_route.dart';
import '../../api/conn_vpn_api.dart';
import '../../core/util/server_time.dart';
import '../../services/desk_device_watch.dart';
import '../../services/permissions_service.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/company_tag.dart';
import '../../widgets/skeleton.dart';
import '../desktop/desk_widgets.dart';
import '../whatsapp/conn_vpn_screen.dart';
import 'mt_watch_card.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «المراقبة الدائمة» (٢٠ ديسمبر — المالك: «الوكيل اريد يكون واضح يعرف شلون يفعل التنبيهات التلقائية حتى اذا هو… خارج الشبكة…
/// هسه كله مبهم» ثمّ «اي كمل الحاسبة وخطوات الربط»): شاشةٌ واحدة تجيب «كيف تبقى أجهزتي مراقَبةً والتطبيق مغلق؟» — أوّلها من
/// يراقبها الآن، ثمّ الطرق الثلاثة، كلٌّ بحاله وبخطوته التالية وحدها:
///   • الخادم يفحصها (عبر اتّصال شركته: مفتاحٌ واحد؛ أو عبر VPN شبكته: أضفه ← افحص الاتصال ← شغّل الفحص)،
///   • راوتره المايكروتك ([MtWatchCard] كما هي: تختار الراوتر الرئيسيّ وتتأكّد أنّه يصل الإنترنت قبل التركيب)،
///   • برنامج الحاسبة ([DeskDeviceWatch]: يفحص ما دام مفتوحاً — مفتاحه على الحاسبة نفسها، والهاتف يرى حاله من الخادم).
/// كانت هذه مبعثرةً آخر «الإعدادات» (مفتاح الخادم، بطاقة الراوتر، وطيّة «كيف تُراقَب أجهزتك» بزرّ «ربط VPN») وزرّ «شغّل المراقبة
/// الدائمة» ينزل إليها. يكفي طريقٌ واحد، والطرق لا تُرقَّم (بدائل لا تسلسل) — الخطوات داخل الطريق وحدها مرقَّمة.
class AlwaysWatchScreen extends StatefulWidget {
  const AlwaysWatchScreen({super.key, this.initial, this.companyKey});

  /// حال الشاشة التي فتحتها — تُرسم فوراً ثمّ تُحدَّث.
  final AgentAlertsStatus? initial;

  /// «كل الشركات» (٢١ ديسمبر): شركةٌ غير المفتوحة ⇒ حالها وتشغيل فحص الخادم لها ([CompanyRoute.run])؛ و«ربط VPN» وإنذار الراوتر
  /// (أسرار الشبكة وكلمة مرور الراوتر) من صفحتها وحدها — يُقال ذلك بمكانهما. null ⇒ المفتوحة كما كانت حرفاً.
  final String? companyKey;

  static const refreshEvery = Duration(seconds: 20);

  @visibleForTesting
  static Future<AgentAlertsStatus?> Function() loadStatus = AgentAlertsApi.status;
  @visibleForTesting
  static Future<ConnVpnStatus?> Function() loadVpn = ConnVpnApi.status;
  @visibleForTesting
  static Future<({bool ok, bool unsupported, String? message})> Function(bool on) setWatch = AgentAlertsApi.setWatch;

  @override
  State<AlwaysWatchScreen> createState() => _AlwaysWatchScreenState();
}

class _AlwaysWatchScreenState extends State<AlwaysWatchScreen> {
  AgentAlertsStatus? _st;
  ConnVpnStatus? _vpn;
  bool _loading = true;
  bool _busy = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _st = widget.initial;
    _loading = widget.initial == null;
    _load();
    _timer = Timer.periodic(AlwaysWatchScreen.refreshEvery, (_) {
      if (mounted && !_busy) _load();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// نداءٌ لشركة الشاشة: شركةٌ أخرى ⇒ داخل نطاقها ([CompanyRoute.run]: كلّ طلبٍ فيه لها)، وإلّا كما كان.
  Future<T> _co<T>(Future<T> Function() f) => widget.companyKey == null ? f() : CompanyRoute.run(widget.companyKey, f);

  /// «ربط VPN» لصفحة الجلسة وحدها: شركةٌ أخرى بـ«كل الشركات» ⇒ من صفحتها (أسرار شبكتها لا تُوجَّه).
  bool get _vpnHere => widget.companyKey == null;

  Future<void> _load() async {
    // «ربط VPN» لصاحب الحساب وحده (أسرار شبكته) — الموظّف لا يُسأل عنه أصلاً، ولا شركةٌ أخرى بـ«كل الشركات»
    final (st, vpn) = await (
      _co(() => AlwaysWatchScreen.loadStatus()),
      Perms.isEmployee || !_vpnHere ? Future<ConnVpnStatus?>.value(null) : AlwaysWatchScreen.loadVpn(),
    ).wait;
    if (!mounted) return;
    setState(() {
      if (st != null) _st = st;
      if (vpn != null || Perms.isEmployee || !_vpnHere) _vpn = vpn;
      _loading = false;
    });
  }

  void _snack(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _setWatch(bool on) async {
    setState(() => _busy = true);
    final res = await _co(() => AlwaysWatchScreen.setWatch(on));
    if (!mounted) return;
    setState(() => _busy = false);
    _snack(res.message ??
        (res.ok
            ? (on ? tl('شُغّل فحص الخادم — يبدأ أوّل فحصٍ خلال دقيقة') : tl('أُطفئ فحص الخادم'))
            : tl('تعذّر الآن — حاول بعد قليل')));
    if (res.ok) await _load();
  }

  Future<void> _openVpn() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ConnVpnScreen()));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final title = tl('المراقبة الدائمة');
    final st = _st;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: deskPageBar(
        context,
        mobile: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          scrolledUnderElevation: 0,
          iconTheme: IconThemeData(color: AppColors.textHi),
          title: Text(title, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
        ),
        title: title,
      ),
      body: _loading
          ? const LookLoading(child: Center(child: CircularProgressIndicator()))
          : RefreshIndicator(
              onRefresh: _load,
              child: ValueListenableBuilder<DeskWatchState>(
                valueListenable: DeskDeviceWatch.state,
                builder: (context, desk, _) => ListView(
                  padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
                  children: [
                    if (widget.companyKey != null)
                      Padding(
                        key: const ValueKey('aw-company'),
                        padding: const EdgeInsets.only(bottom: Sp.sm),
                        child: Align(alignment: AlignmentDirectional.centerStart, child: CompanyTag(companyKey: widget.companyKey!, fontSize: 13)),
                      ),
                    if (st == null)
                      _notice(LucideIcons.wifiOff300, tl('تعذّر جلب الحال الآن — اسحب للأسفل لإعادة المحاولة'))
                    else ...[
                      _stateStrip(st, desk),
                      const SizedBox(height: Sp.lg),
                      Padding(
                        padding: const EdgeInsets.only(bottom: Sp.sm),
                        child: Text(tl('طرق المراقبة والتطبيق مغلق'), style: AppType.bodyStrong(color: AppColors.textHi)),
                      ),
                      ..._serverCard(st),
                      // تختفي وحدها حين لا تكون مفتوحةً للحساب (المسافة داخلها). شركةٌ أخرى بـ«كل الشركات»: التركيب يحتاج كلمة مرور
                      // راوترها (لا تُوجَّه) ⇒ سطرٌ يقول من أين — وحالها إن كان مركَّباً في شريط «من يراقبها الآن» أعلاها.
                      if (_vpnHere)
                        MtWatchCard(gapBefore: Sp.sm, onChanged: _load)
                      else ...[
                        const SizedBox(height: Sp.sm),
                        _card(
                          key: const ValueKey('aw-mt-elsewhere'),
                          icon: LucideIcons.router300,
                          title: tl('الإنذار الفوريّ من راوترك'),
                          desc: tl('من صفحتها الآن — افتحها وحدها من «شركاتي»'),
                        ),
                      ],
                      const SizedBox(height: Sp.sm),
                      _deskCard(st, desk),
                      const SizedBox(height: Sp.md),
                      Text(
                        tl('يكفيك طريقٌ واحد. وإن عمل أكثر من طريق فالإشعار واحدٌ لكلّ انقطاع، من أسرعها.'),
                        key: const ValueKey('aw-foot'),
                        style: AppType.micro(color: AppColors.textMid),
                      ),
                      if (!st.canEdit) ...[
                        const SizedBox(height: Sp.xs),
                        Text(tl('التشغيل والإطفاء للمدير أو لمن يملك «إدارة الأجهزة»'),
                            key: const ValueKey('aw-readonly'), style: AppType.micro(color: AppColors.textMid)),
                      ],
                    ],
                  ],
                ),
              ),
            ),
    );
  }

  // ── من يراقبها الآن ──

  Widget _stateStrip(AgentAlertsStatus st, DeskWatchState desk) {
    final now = DateTime.now();
    final mode = st.watchMode ?? (st.alwaysWatched ? (st.remote?.on ?? false ? 'server' : 'router') : 'app');
    final ok = st.watchMode != null ? st.watchOk : true;
    final deskNow = desk.watchingAt(now) || st.deskFreshAt(now);
    final (IconData icon, Color fg, Color bg, Color border, String head, String sub) = switch ((mode, ok)) {
      ('router', _) => (LucideIcons.shieldCheck300, AppColors.success, AppColors.successSoftBg, AppColors.successSoftBorder,
          tl('تعمل الآن'), tl('راوترك يفحص أجهزتك كلّ 10 ثوانٍ ولو كان التطبيق مغلقاً')),
      ('server', true) => (LucideIcons.shieldCheck300, AppColors.success, AppColors.successSoftBg, AppColors.successSoftBorder,
          tl('تعمل الآن'), tl('الخادم يفحص أجهزتك كلّ دقيقة ولو كان التطبيق مغلقاً')),
      ('server', false) => (LucideIcons.cloudOff300, AppColors.warningOnSoft, AppColors.warningSoftBg, AppColors.warningSoftBorder,
          st.watchWhy == 'no_reach' ? tl('الخادم لا يصل أجهزتك') : tl('الخادم لا يصل شبكتك الآن'),
          st.watchWhy == 'no_reach'
              ? tl('طريقه لا يبلغ شبكة أجهزتك — أضف طريقاً آخر ممّا يأتي')
              : tl('يعيد الاتّصال وحده — وطريقٌ ثانٍ ممّا يأتي يغطّي انقطاعه')),
      _ when deskNow => (LucideIcons.monitor300, AppColors.info, AppColors.infoSoftBg, AppColors.infoSoftBorder,
          tl('حاسبتك تراقبها الآن'), tl('تبقى مراقَبةً ما دام برنامج الحاسبة مفتوحاً — وطريقٌ دائم ممّا يأتي يغطّي إطفاءها')),
      _ => (LucideIcons.shieldOff300, AppColors.warningOnSoft, AppColors.warningSoftBg, AppColors.warningSoftBorder,
          tl('لا مراقبة دائمة بعد'), tl('أجهزتك تُفحص فقط والتطبيق مفتوحٌ على شبكتك — شغّل طريقاً واحداً ممّا يأتي')),
    };
    return Container(
      key: const ValueKey('aw-state'),
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
      decoration: Look.decor(BoxDecoration(color: bg, borderRadius: BorderRadius.circular(R.lg), border: Border.all(color: border))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 20, color: fg)),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(head, key: const ValueKey('aw-state-head'), style: AppType.bodyStrong(color: fg)),
            const SizedBox(height: 2),
            Text(sub, style: AppType.micro(color: fg)),
          ]),
        ),
      ]),
    );
  }

  // ── الخادم ──

  List<Widget> _serverCard(AgentAlertsStatus st) {
    final r = st.remote;
    if (r == null) return const [];
    final v = _vpn;
    final company = r.via == 'company' || (r.via == null && (v?.covered ?? false));
    final canEdit = st.canEdit && !_busy;

    // مفتاحٌ واحد: تعمل، أو للخادم طريقٌ قائم عبر اتّصال الشركة
    if (r.on || (r.canEnable && company)) {
      final String sub;
      if (!r.on) {
        sub = tl('خادمنا يصل شبكتك من اتّصال شركتك — شغّله ليفحص أجهزتك كلّ دقيقة');
      } else if (r.backup) {
        sub = tl('اتّصال شركتك متوقّف الآن — يفحصها عبر VPN شبكتك احتياطاً');
      } else if (r.auto) {
        sub = tl('شُغّل تلقائيّاً: اتّصال شركتك يصل شبكتك — كلّ دقيقة');
      } else if (r.viaOwnUser) {
        sub = tl('عبر VPN شبكتك — كلّ دقيقة ولو كان التطبيق مغلقاً');
      } else {
        sub = tl('عبر اتّصال شركتك بشبكتك — كلّ دقيقة ولو كان التطبيق مغلقاً');
      }
      return [
        _card(
          key: const ValueKey('aw-server'),
          icon: LucideIcons.shieldCheck300,
          title: tl('الخادم يفحص أجهزتك'),
          pill: r.on ? (r.healthy ? _Pill.ok(tl('يعمل')) : _Pill.warn(tl('يعيد الاتّصال'))) : _Pill.idle(tl('جاهز')),
          desc: sub,
          trailing: _busy
              ? const SizedBox(width: 40, height: 24, child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))))
              : Switch(key: const ValueKey('aa-switch-watch'), value: r.on, onChanged: canEdit ? _setWatch : null),
        ),
      ];
    }

    // عبر VPN شبكته: ثلاث خطوات — الخطوة التالية وحدها بزرّها
    final vpnRoute = r.canEnable || r.fixableInVpn;
    if (vpnRoute) {
      final linked = r.canEnable || (v != null && (v.profileSaved || v.autoLinked || v.viaMain));
      // فحصٌ نجح، أو الخادم نفسه يقول إنّ له طريقاً ولم نقرأ حال الربط (لا نحجز الخطوة الثالثة على ما لا نعرفه)
      final tested = linked && ((v?.lastTest?.connected ?? false) || (v == null && r.canEnable));
      final owner = !Perms.isEmployee && _vpnHere;
      return [
        _card(
          key: const ValueKey('aw-server'),
          icon: LucideIcons.shieldCheck300,
          title: tl('الخادم يفحص أجهزتك'),
          pill: linked && tested ? _Pill.idle(tl('جاهز')) : _Pill.idle(tl('يحتاج إعداداً')),
          desc: tl('خادمنا يتّصل بشبكتك عبر VPN ويفحص أجهزتك كلّ دقيقة ولو كان التطبيق مغلقاً'),
          children: [
            _step(1,
                done: linked,
                current: !linked,
                text: tl('أضف VPN شبكتك'),
                hint: linked ? null : tl('ملفّ ‎.ovpn أو فورتي أو WireGuard — من شركتك أو من راوترك'),
                action: linked
                    ? null
                    : _stepButton('aw-vpn-add', tl('أضف VPN'), LucideIcons.shieldPlus300, owner && !_busy ? _openVpn : null)),
            _step(2,
                done: tested,
                current: linked && !tested,
                text: tl('افحص الاتصال'),
                hint: linked && !tested ? (v?.lastTest != null ? tl('آخر فحصٍ لم يتّصل — صحّح اليوزر أو الملفّ ثمّ افحص من جديد') : tl('نتأكّد أنّ خادمنا يدخل شبكتك')) : null,
                action: linked && !tested
                    ? _stepButton('aw-vpn-test', tl('افحص الاتصال'), LucideIcons.stethoscope300, owner && !_busy ? _openVpn : null)
                    : null),
            _step(3,
                done: false,
                current: tested,
                text: tl('شغّل فحص الخادم'),
                hint: tested && r.viaOwnUser
                    ? tl('يتّصل بيوزر الـVPN نفسه — اجعل لنظامنا يوزراً مستقلّاً حتى لا ينقطع اتّصالك أنت')
                    : null,
                action: tested
                    ? _stepButton('aw-watch-on', tl('شغّل فحص الخادم'), LucideIcons.shieldCheck300, canEdit ? () => _setWatch(true) : null,
                        filled: true)
                    : null),
            if (!owner && !tested) ...[
              const SizedBox(height: Sp.xs),
              Text(_vpnHere ? tl('ربط VPN لصاحب الحساب وحده') : tl('من صفحتها الآن — افتحها وحدها من «شركاتي»'),
                  key: const ValueKey('aw-vpn-owner'), style: AppType.micro(color: AppColors.textMid)),
            ],
          ],
        ),
      ];
    }

    // لا طريق يُفتح من هنا (الفحص عن بُعد غير مفتوحٍ للحساب…): سطرٌ يقول ذلك
    return [
      _card(
        key: const ValueKey('aw-server'),
        icon: LucideIcons.cloudOff300,
        title: tl('الخادم يفحص أجهزتك'),
        pill: _Pill.idle(tl('غير متاح')),
        desc: tl('فحص الخادم عن بُعد غير مفتوحٍ لحسابك بعد'),
      ),
    ];
  }

  // ── الحاسبة ──

  Widget _deskCard(AgentAlertsStatus st, DeskWatchState desk) {
    final now = DateTime.now();
    if (!desk.supported) {
      // الهاتف: حالها من الخادم (آخر بلاغٍ من حاسبة الوكيل)
      final last = st.lastDeskMs;
      final fresh = st.deskFreshAt(now);
      return _card(
        key: const ValueKey('aw-desk'),
        icon: LucideIcons.monitor300,
        title: tl('برنامج الحاسبة يراقب'),
        pill: fresh ? _Pill.ok(tl('يعمل')) : null,
        desc: tl('افتح برنامج الحاسبة على حاسبةٍ في شبكتك واتركه مفتوحاً — يفحص أجهزتك كلّ 20 ثانية'),
        children: [
          if (last != null)
            _fact(
              fresh
                  ? tl('حاسبتك تفحصها الآن — آخر فحص {0}', [timeAgoAr(DateTime.fromMillisecondsSinceEpoch(last))])
                  : tl('آخر فحصٍ من حاسبتك {0}', [timeAgoAr(DateTime.fromMillisecondsSinceEpoch(last))]),
              key: const ValueKey('aw-desk-line'),
              color: fresh ? AppColors.success : AppColors.textMid,
            ),
          _fact(tl('تتوقّف إن أُغلق البرنامج أو أُطفئت الحاسبة'), key: const ValueKey('aw-desk-limit')),
        ],
      );
    }
    final (String line, Color color, _Pill? pill) = switch (desk.phase) {
      DeskWatchPhase.off => (tl('مطفأة على هذه الحاسبة'), AppColors.textMid, null),
      DeskWatchPhase.starting => (tl('تبدأ خلال لحظات'), AppColors.textMid, null),
      DeskWatchPhase.noDevices => (tl('لا أجهزة في قسم الأجهزة بعد'), AppColors.textMid, null),
      DeskWatchPhase.locked => (tl('متوقّفة الآن — تعيد المحاولة وحدها'), AppColors.warningOnSoft, _Pill.warn(tl('متوقّفة'))),
      DeskWatchPhase.offNet => (tl('هذه الحاسبة لا تصل أيّ جهازٍ من أجهزتك الآن — ليست على شبكتها'), AppColors.warningOnSoft,
          _Pill.warn(tl('لا تصل'))),
      DeskWatchPhase.watching => (
          desk.lastRoundAt == null
              ? tl('تفحص {0}', [_countAcc(desk.devices)])
              : tl('تفحص {0} · ردّ {1} · آخر فحص {2}', [_countAcc(desk.devices), desk.reached, timeAgoAr(desk.lastRoundAt!)]),
          AppColors.success,
          desk.watchingAt(now) ? _Pill.ok(tl('يعمل')) : null,
        ),
    };
    return _card(
      key: const ValueKey('aw-desk'),
      icon: LucideIcons.monitor300,
      title: tl('برنامج الحاسبة يراقب'),
      pill: pill,
      desc: tl('هذه الحاسبة تفحص أجهزتك كلّ 20 ثانية ما دام البرنامج مفتوحاً، في أيّ قسمٍ كنت'),
      trailing: Switch(
        key: const ValueKey('aw-switch-desk'),
        value: desk.enabled,
        onChanged: (v) => DeskDeviceWatch.setEnabled(v),
      ),
      children: [
        _fact(line, key: const ValueKey('aw-desk-line'), color: color),
        _fact(tl('تتوقّف إن أُغلق البرنامج أو أُطفئت الحاسبة'), key: const ValueKey('aw-desk-limit')),
      ],
    );
  }

  /// «جهازاً واحداً» · «جهازين» · «3 أجهزة» · «12 جهازاً» (مفعولٌ به)
  static String _countAcc(int n) => switch (n) {
        1 => tl('جهازاً واحداً'),
        2 => tl('جهازين'),
        final n when n >= 3 && n <= 10 => tl('{0} أجهزة', [n]),
        _ => tl('{0} جهازاً', [n]),
      };

  // ── قطع الرسم ──

  Widget _notice(IconData icon, String text) => Padding(
        padding: const EdgeInsets.only(top: Sp.mega),
        child: Column(children: [
          Icon(icon, size: 28, color: AppColors.textMid),
          const SizedBox(height: Sp.sm),
          Text(text, textAlign: TextAlign.center, style: AppType.body(color: AppColors.textMid)),
        ]),
      );

  Widget _card({
    required Key key,
    required IconData icon,
    required String title,
    required String desc,
    _Pill? pill,
    Widget? trailing,
    List<Widget> children = const [],
  }) =>
      Container(
        key: key,
        padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.border),
        )),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(icon, size: 20, color: AppColors.textMid),
            const SizedBox(width: Sp.sm),
            Expanded(child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.bodyStrong(color: AppColors.textHi))),
            if (pill != null) ...[const SizedBox(width: Sp.sm), pill.build()],
          ]),
          const SizedBox(height: 4),
          if (trailing == null)
            Text(desc, style: AppType.micro(color: AppColors.textMid))
          else
            Row(children: [
              Expanded(child: Text(desc, maxLines: 4, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid))),
              const SizedBox(width: Sp.sm),
              trailing,
            ]),
          if (children.isNotEmpty) const SizedBox(height: Sp.xs),
          ...children,
        ]),
      );

  /// خطوةٌ مرقَّمة: المنجزة بعلامة، والتالية برقمها البارز وزرّها، وما بعدها رماديّ.
  Widget _step(int n, {required bool done, required bool current, required String text, String? hint, Widget? action}) {
    final Widget mark = done
        ? Icon(LucideIcons.circleCheck300, key: ValueKey('aw-step-done-$n'), size: 20, color: AppColors.success)
        : Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: current ? AppColors.brand : null,
              border: current ? null : Border.all(color: AppColors.border),
            ),
            child: Text('$n', style: AppType.microBold(color: current ? AppColors.onBrand : AppColors.textMid)),
          );
    return Padding(
      key: ValueKey('aw-step-$n'),
      padding: const EdgeInsets.only(top: Sp.sm),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        mark,
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(text, style: current ? AppType.bodyStrong(color: AppColors.textHi) : AppType.body(color: done ? AppColors.textBody : AppColors.textMid)),
            if (hint != null) ...[
              const SizedBox(height: 2),
              Text(hint, style: AppType.micro(color: AppColors.textMid)),
            ],
            if (action != null) ...[const SizedBox(height: Sp.xs), action],
          ]),
        ),
      ]),
    );
  }

  Widget _stepButton(String key, String label, IconData icon, VoidCallback? onPressed, {bool filled = false}) => filled
      ? FilledButton.icon(
          key: ValueKey(key),
          onPressed: onPressed,
          icon: Icon(icon, size: 18),
          label: Text(label),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
        )
      : OutlinedButton.icon(
          key: ValueKey(key),
          onPressed: onPressed,
          icon: Icon(icon, size: 18),
          label: Text(label),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
        );

  Widget _fact(String text, {Key? key, Color? color}) => Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(text, key: key, style: AppType.micro(color: color ?? AppColors.textMid)),
      );
}

/// شارة حال الطريق: لونٌ باهت ونصٌّ من درجته — داخل رأس البطاقة وحده.
class _Pill {
  const _Pill._(this.text, this.kind);
  factory _Pill.ok(String text) => _Pill._(text, 0);
  factory _Pill.warn(String text) => _Pill._(text, 1);
  factory _Pill.idle(String text) => _Pill._(text, 2);
  final String text;
  final int kind;

  Widget build() {
    final (Color bg, Color fg) = switch (kind) {
      0 => (AppColors.successSoftBg, AppColors.success),
      1 => (AppColors.warningSoftBg, AppColors.warningOnSoft),
      _ => (AppColors.bg, AppColors.textMid),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(R.pill)),
      child: Text(text, style: AppType.micro(color: fg)),
    );
  }
}
