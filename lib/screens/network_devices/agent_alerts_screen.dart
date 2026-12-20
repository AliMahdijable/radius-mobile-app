import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../api/agent_alerts_api.dart';
import '../../core/util/bidi.dart';
import '../../core/util/server_time.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/widgets/design_sheet.dart';
import '../../services/notif_sound_engine.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/alerts_pager.dart';
import '../desktop/desk_widgets.dart';
import '../whatsapp/conn_vpn_screen.dart';
import 'agent_alert_levels_sheet.dart';
import 'device_alerts_screen.dart';
import 'mt_watch_card.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/core/util/format.dart' show arDays;

/// إشعار «تنبيهات الوكيل» (data.type = agent_alert) ⇒ «تنبيهات أجهزتي».
Future<bool> openAgentAlertPush(NavigatorState nav, Map<String, String> data) async {
  if (data['type'] != 'agent_alert') return false;
  await nav.push(MaterialPageRoute(builder: (_) => const AgentAlertsScreen()));
  return true;
}

/// «تنبيهات أجهزتي» (٤ نوفمبر — الخادم server/agentAlerts.js): ما طفى الآن من أجهزة الشبكة، والسجلّ (ما قيل لك: طفى/رجع، البرج،
/// الشبكة كلّها، المتذبذب)، والإعداد (التنبيه + «أخبرني حين يرجع»)، وكيف تُراقَب (موبايلك على شبكتك، والخادم عبر VPN لمن ربطه).
/// الإشعار يصل حتى بساعات الهدوء (المالك: «اي نعم لان هذا شي حساس»). الموظّف بلا «تنبيهات أجهزة الشبكة» يراها مقفلةً لا مخفيّة.
///
/// ١٧ ديسمبر (المالك: «يحتاج يترتب القسم دوخة صاير، والعالم ما جاي تعرف شلون تستخدمه»): سطرٌ واحد أعلاها يقول كيف تُراقَب أجهزتك
/// (٢٤ ساعة من راوترك أو من الخادم، أو فقط والتطبيق مفتوح)، و«لا هاتف يستلم تنبيهاتك» إن صحّ؛ ثمّ ثلاثة تبويبات: «الآن» (ما يحتاج
/// انتباهك) · «السجلّ» · «الإعدادات» (التنبيه، أهمّيّة كلّ جهاز، درجة الحدود، الإنذار الفوريّ). ما لم يُفحص منذ مدّة رماديٌّ لا يُعدّ منقطعاً.
class AgentAlertsScreen extends StatefulWidget {
  const AgentAlertsScreen({super.key, this.initialTab = 0});

  /// 0 الآن · 1 السجلّ · 2 الإعدادات
  final int initialTab;

  /// حال إشعارات هذا الهاتف (الإذن) — بذرةٌ للاختبار
  @visibleForTesting
  static Future<bool?> Function() phoneNotificationsOn = () async => (await NotifSoundEngine.instance.status())?.notificationsOn;

  /// الحال تتحدّث وحدها والشاشة مفتوحة — بإيقاع جولة قسم الأجهزة.
  static const refreshEvery = Duration(seconds: 20);

  @override
  State<AgentAlertsScreen> createState() => _AgentAlertsScreenState();
}

class _AgentAlertsScreenState extends State<AgentAlertsScreen> {
  AgentAlertsStatus? _st;
  AgentVitalsStatus? _vit;
  bool _loading = true;
  bool _failed = false;
  String? _busy; // enabled | notify_up | v_enabled | v_volt | preset
  late int _tab = widget.initialTab.clamp(0, 2);

  /// إشعارات التطبيق على هذا الهاتف: false ⇒ «مطفأة على هذا الهاتف» (null: لا يُعرف — الحاسبة أو تعذّر)
  bool? _phoneOn;

  /// أهمّيّة الأجهزة — تُقرأ حين يُفتح تبويب «الإعدادات»
  List<AgentAlertDeviceLevel>? _levels;
  bool _levelsCanEdit = false;
  bool _levelsFailed = false;

  /// كلّ قائمةٍ هنا عشرةٌ أوّلاً و«تحميل المزيد» (٩ نوفمبر — المالك: «تنبيهات المشتركين والأجهزة — خلّي بيها ١٠ قراءات وتحميل
  /// المزيد»): السجلّ صفحاتٌ من الخادم (كان ٥٠ دفعةً واحدة و«الأقدم»)، والطافية/المتذبذبة/القراءات الحسّاسة/الكهرباء من الحال نفسه.
  final AlertsPager<AgentAlertEvent> _log = AlertsPager<AgentAlertEvent>(
    fetch: ({String? before, required int have, required int size}) => AgentAlertsApi.logPage(before: before, size: size),
    keyOf: (e) => e.id,
  );
  final _downMore = AlertsReveal();
  final _staleMore = AlertsReveal();
  final _quietMore = AlertsReveal();
  final _vitalsMore = AlertsReveal();
  final _powerMore = AlertsReveal();

  /// الكهرباء و«كيف تُراقَب» تنطويان (٦ نوفمبر — المالك: «قسم الكهرباء شوفه هذا يكون توكل»؛ ولا كرت يكبر بلا داعٍ).
  bool _powerOpen = false;
  bool _howOpen = false;
  bool _advOpen = false;
  // «شغّل المراقبة الدائمة» ينزل إلى ما يشغّلها (٢٠ ديسمبر): القائمة وموضعا «الإنذار الفوريّ من راوترك» و«كيف تُراقَب أجهزتك»
  final ScrollController _scroll = ScrollController();
  final GlobalKey _mtKey = GlobalKey();
  final GlobalKey _howKey = GlobalKey();

  /// الحال تتحدّث وحدها والشاشة مفتوحة (١١ نوفمبر — المالك: «تنبيهات الاجهزه كذلك غير دقيقه»): جولة قسم الأجهزة تجري تحتها كلّ
  /// ٢٠ث وتغيّر الحال بالخادم، وكانت الشاشة تبقى على ما جلبته أوّل مرّة حتى يسحبها الوكيل.
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    _log.addListener(_onLog);
    _load();
    _refresh = Timer.periodic(AgentAlertsScreen.refreshEvery, (_) {
      if (mounted && !_loading && _busy == null) unawaited(_reloadStatus());
    });
  }

  @override
  void dispose() {
    _refresh?.cancel();
    _log.removeListener(_onLog);
    _log.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// الحال وحدها (بلا السجلّ ولا القراءات الحسّاسة — خفيفة)؛ فشلها لا يمسح المعروض.
  Future<void> _reloadStatus() async {
    final st = await AgentAlertsApi.status();
    if (!mounted || st == null || _busy != null) return;
    final before = _st;
    setState(() => _st = st);
    // تغيّر ما طفى ⇒ السجلّ فيه سطرٌ جديد
    if (before != null && st.available && st.canUse && before.down.length != st.down.length) {
      unawaited(_log.reload(keepDepth: true));
    }
  }

  void _onLog() {
    if (mounted) setState(() {});
  }

  /// الحال، والسجلّ (العشرة الأحدث — أو بعمق ما عُرض بعد حفظٍ: [keepLog]) والقراءات الحسّاسة معاً.
  Future<void> _load({bool keepLog = false}) async {
    final st = await AgentAlertsApi.status();
    AgentVitalsStatus? vit;
    if (st != null && st.available && st.canUse) {
      final r = await Future.wait<Object?>([_log.reload(keepDepth: keepLog), AgentAlertsApi.vitalsStatus()]);
      vit = r[1] as AgentVitalsStatus?;
    }
    bool? phoneOn;
    try {
      phoneOn = await AgentAlertsScreen.phoneNotificationsOn();
    } catch (_) {
      phoneOn = null;
    }
    if (!mounted) return;
    setState(() {
      _st = st;
      _vit = vit;
      _phoneOn = phoneOn;
      _failed = st == null;
      _loading = false;
    });
    if (_tab == 2 && st != null && st.available && st.canUse) unawaited(_loadLevels());
  }

  Future<void> _loadLevels() async {
    final r = await AgentAlertsApi.devices();
    if (!mounted) return;
    setState(() {
      _levels = r?.items;
      _levelsCanEdit = r?.canEdit ?? false;
      _levelsFailed = r == null;
    });
  }

  void _selectTab(int i) {
    setState(() => _tab = i);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (i == 2 && _levels == null) unawaited(_loadLevels());
  }

  /// «شغّل المراقبة الدائمة» (٢٠ ديسمبر — المالك: «انقره كلشي مجاي يسوي»): كان يختار تبويب «الإعدادات» وحده، وهو مفتوحٌ أصلاً أو
  /// يُفتح من أعلاه فلا يظهر ما يشغّلها. الآن ينزل إلى آخره: «الإنذار الفوريّ من راوترك» إن كان مفتوحاً للحساب، وإلّا «كيف تُراقَب
  /// أجهزتك» (بزرّ «ربط VPN»)، ويضعه أعلى الشاشة. «أهمّيّة الأجهزة» فوقهما يتغيّر طولها حين تصل الأجهزة ⇒ تُنتظر قليلاً قبل النزول.
  Future<void> _goAlways() async {
    setState(() => _tab = 2);
    if (_levels == null && !_levelsFailed) {
      await _loadLevels().timeout(const Duration(seconds: 4), onTimeout: () {});
    }
    if (!mounted) return;
    await WidgetsBinding.instance.endOfFrame;
    // طول القائمة يُقدَّر لما لم يُبنَ بعد ويثبت بعد بنائه ⇒ النزول للنهاية حتى يثبت (ثلاث خطواتٍ على الأكثر)
    for (var i = 0; i < 3; i++) {
      if (!mounted || !_scroll.hasClients) return;
      final p = _scroll.position;
      if (p.maxScrollExtent - p.pixels <= 1) break;
      await p.animateTo(p.maxScrollExtent, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
    }
    if (!mounted) return;
    final mt = _mtKey.currentContext;
    final target = mt != null && mt.mounted && (mt.size?.height ?? 0) > 8 ? mt : _howKey.currentContext;
    if (target != null && target.mounted) {
      await Scrollable.ensureVisible(target, alignment: 0.0, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
    }
  }

  Future<void> _setPreset(String preset) async {
    setState(() => _busy = 'preset');
    final r = await AgentAlertsApi.saveVitalsPreset(preset);
    if (!mounted) return;
    if (!r.ok) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.message ?? tl('تعذّر الحفظ'))));
    await _load(keepLog: true);
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _editLevels() async {
    final list = _levels;
    if (list == null) return;
    final saved = await showAppSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (_) => AgentAlertLevelsSheet(devices: list, canEdit: _levelsCanEdit),
    );
    if (saved == true && mounted) await _loadLevels();
  }

  /// مفتاحا «القراءات الحسّاسة» والكهرباء على الشاشة نفسها (كانا داخل «الحدود» وحدها).
  Future<void> _setVitals(AgentVitalSettings next, String key) async {
    setState(() => _busy = key);
    final r = await AgentAlertsApi.saveVitals(next);
    if (!mounted) return;
    if (!r.ok) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.message ?? tl('تعذّر الحفظ'))));
    await _load(keepLog: true);
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _set({bool? enabled, bool? notifyUp}) async {
    setState(() => _busy = enabled != null ? 'enabled' : 'notify_up');
    final r = await AgentAlertsApi.save(enabled: enabled, notifyUp: notifyUp);
    if (!mounted) return;
    if (!r.ok) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.message ?? tl('تعذّر الحفظ'))));
    await _load(keepLog: true);
    if (mounted) setState(() => _busy = null);
  }

  /// «تحميل المزيد» لقائمةٍ من الحال (تكشف عشرةً أخرى).
  Widget _revealMore(String key, AlertsReveal r) => Padding(
        padding: const EdgeInsets.only(top: Sp.xs, bottom: Sp.xs),
        child: AlertsMoreButton(key: ValueKey(key), onTap: () => setState(r.more)),
      );

  @override
  Widget build(BuildContext context) {
    // شاشةٌ واحدة (٢٠ ديسمبر — المالك: «القسم مخربط كلش يحتاج ثورة»): الرئيسيّة هي الحال وما يحتاج انتباهك؛ «السجلّ» و«الإعدادات»
    // عرضان يُفتحان من الرأس ويُرجع منهما إليها (زرّ الرجوع ورجوع النظام) — لا تبويبات.
    final sub = _tab != 0;
    final title = switch (_tab) { 1 => tl('سجلّ التنبيهات'), 2 => tl('إعدادات التنبيه'), _ => tl('تنبيهات أجهزتي') };
    final st = _st;
    final ready = !_loading && !_failed && st != null && st.available && st.canUse;
    return PopScope(
      canPop: !sub,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _selectTab(0);
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: deskPageBar(
          context,
          mobile: AppBar(
            backgroundColor: AppColors.appBar,
            elevation: 0,
            scrolledUnderElevation: 0,
            iconTheme: IconThemeData(color: AppColors.textHi),
            leading: sub
                ? IconButton(
                    key: const ValueKey('aa-tab-0'),
                    tooltip: tl('تنبيهات أجهزتي'),
                    icon: const BackButtonIcon(),
                    onPressed: () => _selectTab(0),
                  )
                : null,
            title: Text(title, style: AppType.title(color: AppColors.textHi).copyWith(fontSize: 16)),
            actions: ready
                ? [
                    if (_tab != 1)
                      IconButton(
                        key: const ValueKey('aa-tab-1'),
                        tooltip: tl('سجلّ التنبيهات'),
                        icon: const Icon(LucideIcons.history300),
                        onPressed: () => _selectTab(1),
                      ),
                    if (_tab != 2)
                      IconButton(
                        key: const ValueKey('aa-tab-2'),
                        tooltip: tl('إعدادات التنبيه'),
                        icon: const Icon(LucideIcons.settings300),
                        onPressed: () => _selectTab(2),
                      ),
                  ]
                : null,
          ),
          title: title,
        ),
        body: _loading
            ? const LookLoading(child: Center(child: CircularProgressIndicator()))
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, Sp.huge),
                  children: _body(),
                ),
              ),
      ),
    );
  }

  List<Widget> _body() {
    final st = _st;
    if (_failed || st == null) {
      return [
        _center(LucideIcons.wifiOff300, tl('تعذّر جلب الحال الآن'), tl('اسحب للأسفل لإعادة المحاولة')),
      ];
    }
    if (!st.available) {
      return [
        _center(LucideIcons.bellOff300, tl('تنبيهات الأجهزة من الخادم غير مفعّلة لحسابك بعد'),
            tl('تنبيهات هاتفك (وقسم الأجهزة مفتوح) تبقى كما هي')),
        const SizedBox(height: Sp.md),
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DeviceAlertsScreen())),
          icon: const Icon(LucideIcons.siren300, size: 18),
          label: Text(tl('تنبيهات هاتفك')),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        ),
      ];
    }
    if (!st.canUse) {
      return [
        _center(LucideIcons.lock300, tl('لا صلاحيّة'), tl('يفتحها لك المدير من صلاحيّاتك: «تنبيهات أجهزة الشبكة — القسم»')),
      ];
    }
    return [
      if (st.dryRun) ...[
        _box(
          color: AppColors.warningSoftBg,
          border: AppColors.warningSoftBorder,
          child: Row(children: [
            Icon(LucideIcons.flaskConical300, size: 18, color: AppColors.warningOnSoft),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Text(tl('تجربة: يُسجَّل ما كان سيُقال لك هنا، ولا يصلك إشعارٌ بعد'),
                  style: AppType.body(color: AppColors.warningOnSoft)),
            ),
          ]),
        ),
        const SizedBox(height: Sp.sm),
      ],
      if (_tab == 0) ...[
        _watchLine(st),
        ..._phoneLines(st),
        const SizedBox(height: Sp.md),
        ..._nowTab(st),
        ..._recentEvents(),
      ] else if (_tab == 1)
        ..._logTab()
      else
        ..._settingsTab(st),
    ];
  }

  /// بطاقة المراقبة (٢٠ ديسمبر — المالك: «الوكيل اريد يكون واضح يعرف شلون يفعل التنبيهات التلقائية… هسه كله مبهم»): هل يراقب أجهزتَك
  /// أحدٌ الآن ولو كان التطبيق مغلقاً؟ بكلمةٍ صريحة وبآخر فحص، وزرٌّ واحد يشغّلها حين يملك الخادم طريقاً إلى شبكتك، و«جرّب التنبيه».
  Widget _watchLine(AgentAlertsStatus st) {
    final mode = st.watchMode ?? (st.lastMtMs != null && st.alwaysWatched ? 'router' : (st.remote?.on ?? false) ? 'server' : 'app');
    final ok = st.watchMode != null ? st.watchOk : (mode == 'server' ? (st.remote?.healthy ?? false) : mode == 'router');
    final r = st.remote;
    final last = st.lastSeenMs;
    final fresh = last != null && DateTime.now().millisecondsSinceEpoch - last < const Duration(minutes: 3).inMilliseconds;
    final total = st.reachTotal;
    final reached = st.reachReached;
    final partial = total != null && reached != null && reached < total;
    final (IconData icon, Color fg, Color bg, Color border, String head, String sub) = switch ((mode, ok)) {
      ('router', _) => (LucideIcons.shieldCheck300, AppColors.success, AppColors.successSoftBg, AppColors.successSoftBorder,
          tl('مراقَبة على مدار الساعة'), tl('راوترك يفحصها كلّ 10 ثوانٍ ولو كان التطبيق مغلقاً')),
      ('server', true) => (LucideIcons.shieldCheck300, AppColors.success, AppColors.successSoftBg, AppColors.successSoftBorder,
          tl('مراقَبة على مدار الساعة'),
          partial
              ? tl('الخادم يفحصها كلّ دقيقة ويصل {0} من {1}', [reached, countDevices(total)])
              : tl('الخادم يفحصها كلّ دقيقة ولو كان التطبيق مغلقاً')),
      ('server', false) => (LucideIcons.cloudOff300, AppColors.warningOnSoft, AppColors.warningSoftBg, AppColors.warningSoftBorder,
          st.watchWhy == 'no_reach' ? tl('الخادم لا يصل أجهزتك') : tl('الخادم لا يصل شبكتك الآن'),
          st.watchWhy == 'no_reach'
              ? tl('طريقه لا يبلغ شبكة أجهزتك — تُفحص من تطبيقك وأنت على شبكتك')
              : tl('يعيد الاتّصال وحده — وتُفحص من تطبيقك وأنت على شبكتك')),
      _ => (LucideIcons.smartphone300, AppColors.warningOnSoft, AppColors.warningSoftBg, AppColors.warningSoftBorder,
          fresh ? tl('تُراقَب الآن من تطبيقك فقط') : tl('أجهزتك لا يراقبها أحد الآن'),
          fresh ? tl('تتوقّف المراقبة حين تغلق قسم الأجهزة أو تغادر شبكتك') : tl('تُفحص فقط حين يكون التطبيق مفتوحاً على شبكتك')),
    };
    final oneTap = st.canEdit && (r?.canEnable ?? false);
    final phones = st.phones;
    final phonesText = switch (phones) {
      null => tl('الإشعار يصل إلى هواتف حسابك'),
      0 => tl('لا هاتف يستلم الإشعار'),
      1 => tl('الإشعار يصل إلى هاتفٍ واحد'),
      2 => tl('الإشعار يصل إلى هاتفين'),
      final n when n <= 10 => tl('الإشعار يصل إلى {0} هواتف', [n]),
      final n => tl('الإشعار يصل إلى {0} هاتفاً', [n]),
    };
    return _box(
      key: const ValueKey('aa-watch-line'),
      color: bg,
      border: border,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 20, color: fg)),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(head, key: const ValueKey('aa-watch-head'), style: AppType.bodyStrong(color: fg)),
              const SizedBox(height: 2),
              Text(sub, style: AppType.micro(color: fg)),
              Text(
                last != null ? tl('آخر فحص {0}', [timeAgoAr(DateTime.fromMillisecondsSinceEpoch(last))]) : tl('لم تُفحص بعد'),
                key: const ValueKey('aa-watch-last'),
                style: AppType.micro(color: fg),
              ),
              if (mode == 'server' && ok && st.unreached.isNotEmpty)
                Text(
                  tl('لا يصلها الخادم: {0}', [st.unreached.take(3).map((n) => '«$n»').join('، ')]),
                  key: const ValueKey('aa-watch-unreached'),
                  style: AppType.micro(color: AppColors.textMid),
                ),
            ]),
          ),
        ]),
        if (mode == 'app') ...[
          const SizedBox(height: Sp.sm),
          FilledButton.icon(
            key: const ValueKey('aa-watch-always'),
            onPressed: _busy == 'watch' ? null : (oneTap ? _enableAlways : _goAlways),
            icon: const Icon(LucideIcons.shieldCheck300, size: 18),
            label: Text(tl('شغّل المراقبة الدائمة')),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
          ),
          if (oneTap)
            Padding(
              padding: const EdgeInsets.only(top: Sp.xs),
              child: Text(
                (r?.viaOwnUser ?? false)
                    ? tl('يتّصل الخادم بيوزر الـVPN الخاصّ بك — اجعل لنظامنا يوزراً مستقلّاً حتى لا ينقطع اتّصالك أنت')
                    : tl('نقرةٌ واحدة: الخادم يفحص أجهزتك كلّ دقيقة ولو كان التطبيق مغلقاً'),
                key: const ValueKey('aa-watch-hint'),
                textAlign: TextAlign.center,
                style: AppType.micro(color: fg),
              ),
            ),
        ],
        if (st.enabled) ...[
          Divider(height: Sp.lg, color: border),
          Row(children: [
            Icon(phones == 0 ? LucideIcons.bellOff300 : LucideIcons.bell300, size: 18, color: AppColors.textMid),
            const SizedBox(width: Sp.sm),
            Expanded(
                child: Text(phonesText,
                    key: const ValueKey('aa-watch-phones'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.micro(color: AppColors.textMid))),
            TextButton(
              key: const ValueKey('aa-test'),
              onPressed: _busy == 'test' ? null : _testAlert,
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              child: Text(tl('جرّب التنبيه')),
            ),
          ]),
        ],
      ]),
    );
  }

  /// «شغّل المراقبة الدائمة» بنقرة: الخادم يملك طريقاً إلى شبكتك ⇒ يشغّلها الآن؛ خادمٌ أقدم لا يعرف المسار ⇒ كما كان (ينزل للإعدادات).
  Future<void> _enableAlways() async {
    setState(() => _busy = 'watch');
    final res = await AgentAlertsApi.setWatch(true);
    if (!mounted) return;
    setState(() => _busy = null);
    if (res.unsupported) return _goAlways();
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.message ?? (res.ok ? tl('شُغّلت المراقبة الدائمة — يبدأ أوّل فحصٍ خلال دقيقة') : tl('تعذّر الآن — حاول بعد قليل')))));
    if (res.ok) await _load(keepLog: true);
  }

  Future<void> _testAlert() async {
    setState(() => _busy = 'test');
    final res = await AgentAlertsApi.testAlert();
    if (!mounted) return;
    setState(() => _busy = null);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.message ?? tl('تعذّر الآن — حاول بعد قليل'))));
    if (res.ok) unawaited(_log.reload(keepDepth: true));
  }

  Future<void> _unquiet(AgentAlertDevice d) async {
    final res = await AgentAlertsApi.unquiet(d.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.message ?? tl('تعذّر الآن — حاول بعد قليل'))));
    if (res.ok) await _load(keepLog: true);
  }

  /// «لا هاتف يستلم تنبيهاتك» (الخادم يعدّ الهواتف) و«الإشعارات مطفأة على هذا الهاتف» (إذن الهاتف نفسه).
  List<Widget> _phoneLines(AgentAlertsStatus st) {
    Widget warn(String key, String text, {VoidCallback? fix}) => Padding(
          padding: const EdgeInsets.only(top: Sp.sm),
          child: _box(
            key: ValueKey(key),
            color: AppColors.dangerSoftBg,
            border: AppColors.dangerSoftBorder,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Icon(LucideIcons.bellOff300, size: 18, color: AppColors.dangerOnSoft),
                const SizedBox(width: Sp.sm),
                Expanded(child: Text(text, style: AppType.body(color: AppColors.dangerOnSoft))),
              ]),
              if (fix != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(key: ValueKey('$key-fix'), onPressed: fix, child: Text(tl('افتح الإعدادات'))),
                ),
            ]),
          ),
        );
    return [
      if (st.enabled && st.phones == 0)
        warn('aa-no-phone', tl('لا هاتف يستلم تنبيهاتك — افتح التطبيق على هاتفك بحسابك واسمح بالإشعارات')),
      if (st.enabled && _phoneOn == false)
        warn('aa-phone-off', tl('إشعارات التطبيق مطفأة على هذا الهاتف — لن تظهر التنبيهات عليه'),
            fix: () => unawaited(NotifSoundEngine.instance.openPhoneSettings())),
    ];
  }

  /// «الآن»: ما يحتاج انتباهك — المنقطع الآن، وما لم يُفحص منذ مدّة (رماديّاً، لا يُعدّ منقطعاً)، والمتقطّع، والقراءات الحسّاسة.
  List<Widget> _nowTab(AgentAlertsStatus st) => [
        _stateCard(st),
        if (st.down.isNotEmpty) ...[
          const SizedBox(height: Sp.lg),
          _section(tl('منقطعة الآن')),
          for (final d in _downMore.take(st.down)) _deviceRow(d, quiet: false),
          if (_downMore.hasMore(st.down)) _revealMore('aa-more-down', _downMore),
        ],
        if (st.suspects.isNotEmpty) ...[
          const SizedBox(height: Sp.lg),
          _section(tl('لا تستجيب — نتأكّد منها')),
          for (final d in st.suspects.take(10)) _suspectRow(d),
        ],
        if (st.quiet.isNotEmpty) ...[
          const SizedBox(height: Sp.lg),
          _section(tl('تنقطع وتعود — لا تنبيه عنها حتى تستقرّ')),
          for (final d in _quietMore.take(st.quiet)) _deviceRow(d, quiet: true, onUnquiet: st.canEdit ? () => _unquiet(d) : null),
          if (_quietMore.hasMore(st.quiet)) _revealMore('aa-more-quiet', _quietMore),
        ],
        if (_vit != null && _vit!.available && _vit!.canUse) ...[
          const SizedBox(height: Sp.lg),
          _vitalsSection(_vit!),
        ],
        // لم يقسها أحدٌ منذ مدّة: ليست «الآن» ولا تُعدّ منقطعة — تُقال بوقت آخر فحصها، وتُحسم أوّل ما تُفحص
        if (st.downStale.isNotEmpty) ...[
          const SizedBox(height: Sp.lg),
          _section(tl('لم تُفحص منذ مدّة')),
          Padding(
            padding: const EdgeInsets.only(bottom: Sp.xs),
            child: Text(
                st.alwaysWatched
                    ? tl('لا يصلها الفحص الآن — آخر ما عُرف عنها أنّها كانت منقطعة')
                    : tl('افتح قسم الأجهزة وأنت على شبكتك لتُعرف حالها الآن'),
                style: AppType.micro(color: AppColors.textMid)),
          ),
          for (final d in _staleMore.take(st.downStale)) _deviceRow(d, quiet: false, stale: true),
          if (_staleMore.hasMore(st.downStale)) _revealMore('aa-more-stale', _staleMore),
        ],
      ];

  List<Widget> _logTab() => [
        if (_log.items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Sp.md),
            child: _log.failed
                ? Text(tl('تعذّر تحميل السجلّ — اسحب للأسفل لإعادة المحاولة'), style: AppType.muted(color: AppColors.error))
                : Text(tl('لا شيء بعد — يظهر هنا كلّ ما انقطع أو عاد'), style: AppType.muted(color: AppColors.textMid)),
          )
        else ...[
          for (final e in _log.items) _eventRow(e),
          if (_log.hasMore)
            Padding(
              padding: const EdgeInsets.only(top: Sp.sm),
              child: AlertsMoreButton(
                  key: const ValueKey('aa-more-log'), busy: _log.loadingMore, failed: _log.moreFailed, onTap: _log.loadMore),
            ),
        ],
      ];

  /// «آخر الأحداث» على الرئيسيّة (٢٠ ديسمبر): أحدث ثلاثةٍ من السجلّ و«السجلّ كلّه» — ما جرى قريباً بلا فتح عرضٍ آخر.
  List<Widget> _recentEvents() => [
        if (_log.items.isNotEmpty) ...[
          const SizedBox(height: Sp.lg),
          _section(tl('آخر الأحداث')),
          for (final e in _log.items.take(3)) _eventRow(e),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(key: const ValueKey('aa-log-all'), onPressed: () => _selectTab(1), child: Text(tl('السجلّ كلّه'))),
          ),
        ],
      ];

  /// «الإعدادات» (٢٠ ديسمبر — أبسط): متى ننبّهك (أربعة مفاتيح)، أجهزةٌ بلا تنبيه، حدود القراءات مطويّةً، ثمّ المراقبة الدائمة
  /// (الخادم، وراوترك، وكيف تُراقَب) وكيف يعمل التنبيه.
  List<Widget> _settingsTab(AgentAlertsStatus st) {
    final server = _serverWatch(st);
    return [
      _section(tl('متى ننبّهك')),
      _settings(st),
      const SizedBox(height: Sp.lg),
      _levelsCard(),
      if (_vit != null && _vit!.available && _vit!.canUse) ...[
        const SizedBox(height: Sp.lg),
        _advancedFold(_vit!),
      ],
      const SizedBox(height: Sp.lg),
      _section(tl('المراقبة الدائمة')),
      if (server != null) server,
      // «الإنذار الفوريّ من راوترك» (١٢ ديسمبر) — تختفي وحدها حين لا تكون مفتوحةً للحساب (المسافة داخلها)
      KeyedSubtree(key: _mtKey, child: MtWatchCard(gapBefore: server != null ? Sp.sm : 0, onChanged: () => _load(keepLog: true))),
      const SizedBox(height: Sp.sm),
      KeyedSubtree(key: _howKey, child: _howCard(st)),
      const SizedBox(height: Sp.lg),
      _rulesCard(),
    ];
  }

  /// «الخادم يفحص أجهزتي» — تُشغَّل وتُطفأ هنا لمن للخادم طريقٌ إلى شبكته (نفق شركته، أو ملفّه/قالب شركته).
  Widget? _serverWatch(AgentAlertsStatus st) {
    final r = st.remote;
    if (r == null || !(r.on || r.canEnable)) return null;
    final String sub;
    if (r.on) {
      sub = r.backup
          ? tl('اتّصال شركتك متوقّف الآن — يفحصها بملفّك الخاصّ احتياطاً')
          : r.auto
              ? tl('شُغّلت تلقائيّاً: اتّصال شركتك يصل شبكتك — تُطفئها من هنا')
              : tl('كلّ دقيقة ولو كان التطبيق مغلقاً');
    } else {
      sub = r.viaOwnUser
          ? tl('يتّصل بيوزر الـVPN الخاصّ بك — اجعل لنظامنا يوزراً مستقلّاً حتى لا ينقطع اتّصالك أنت')
          : tl('مطفأة — شغّلها ليفحص الخادم أجهزتك وأنت بعيد عن شبكتك');
    }
    return _box(
      key: const ValueKey('aa-server-watch'),
      child: Row(children: [
        Icon(LucideIcons.shieldCheck300, size: 18, color: r.on ? AppColors.success : AppColors.textMid),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tl('الخادم يفحص أجهزتي'), style: AppType.body(color: AppColors.textHi)),
            const SizedBox(height: 2),
            Text(sub, style: AppType.micro(color: AppColors.textMid)),
          ]),
        ),
        const SizedBox(width: Sp.sm),
        _busy == 'watch'
            ? const SizedBox(width: 40, height: 24, child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))))
            : Switch(
                key: const ValueKey('aa-switch-watch'),
                value: r.on,
                onChanged: st.canEdit && _busy == null ? (v) => _setWatch(v) : null,
              ),
      ]),
    );
  }

  Future<void> _setWatch(bool on) async {
    setState(() => _busy = 'watch');
    final res = await AgentAlertsApi.setWatch(on);
    if (!mounted) return;
    setState(() => _busy = null);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.message ?? tl('تعذّر الآن — حاول بعد قليل'))));
    if (res.ok) await _load(keepLog: true);
  }

  /// حدود القراءات مطويّةٌ (٢٠ ديسمبر): درجاتها وأرقامها لمن يريدها — لا تزاحم المفاتيح الأربعة.
  Widget _advancedFold(AgentVitalsStatus v) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _box(
          child: _foldHead(
            key: 'aa-adv-head',
            icon: LucideIcons.gauge300,
            title: tl('حدود القراءات'),
            sub: tl('متى تُعدّ الحرارة والمعالج والإشارة سيّئة — الآن: {0}', [_presetName(v.preset ?? 'custom')]),
            open: _advOpen,
            onTap: () => setState(() => _advOpen = !_advOpen),
          ),
        ),
        if (_advOpen) ...[
          const SizedBox(height: Sp.sm),
          _presetCard(v),
        ],
      ]);

  /// «كيف يعمل التنبيه» بكلامٍ بسيط — ثلاث قواعد (لا «٣ فشلٍ متتالية»).
  Widget _rulesCard() => _box(
        key: const ValueKey('aa-rules'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tl('كيف يعمل التنبيه'), style: AppType.body(color: AppColors.textHi)),
          const SizedBox(height: Sp.xs),
          _line(LucideIcons.wifiOff300, tl('«انقطع»: لم يستجب الجهاز دقيقةً كاملة')),
          _line(LucideIcons.activity300, tl('«ينقطع ويعود»: 3 مرّاتٍ في ساعتين — إشعارٌ واحد ثمّ لا تنبيه عنه حتى يستقرّ ساعة')),
          _line(LucideIcons.radioTower300, tl('البرج كلّه انقطع: إشعارٌ واحد للبرج لا لكلّ جهاز')),
          _line(LucideIcons.circleCheck300, tl('«عاد»: استجاب مرّتين متتاليتين')),
        ]),
      );

  /// «أجهزة بلا تنبيه» (٢٠ ديسمبر — مكان «أهمّيّة الأجهزة»: «مهمّ/عاديّ» حيّرا الوكلاء): لكلّ جهازٍ حالتان — يصلك تنبيهه أو لا؛ والخادم
  /// يقرّر وحده أنّ الراوتر والسويج يُقال انقطاعهما أسرع.
  Widget _levelsCard() {
    final list = _levels;
    final muted = (list ?? const <AgentAlertDeviceLevel>[]).where((d) => d.level == 'mute').length;
    final sub = list == null
        ? (_levelsFailed ? tl('تعذّر جلب الأجهزة الآن') : tl('يحمّل…'))
        : list.isEmpty
            ? tl('لا أجهزة بعد — أضفها في قسم الأجهزة')
            : muted == 0
                ? tl('كلّ أجهزتك يصلك تنبيهها ({0})', [list.length])
                : tl('{0} من {1} بلا تنبيه — تُفحص وتُسجَّل ولا يصلك عنها إشعار', [muted, list.length]);
    return _box(
      key: const ValueKey('aa-levels-card'),
      child: Row(children: [
        Icon(LucideIcons.bellOff300, size: 18, color: AppColors.textMid),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tl('أجهزة بلا تنبيه'), style: AppType.body(color: AppColors.textHi)),
            Text(sub, key: const ValueKey('aa-levels-sub'), style: AppType.micro(color: AppColors.textMid)),
          ]),
        ),
        TextButton(
          key: const ValueKey('aa-levels-edit'),
          onPressed: list != null && list.isNotEmpty ? _editLevels : (_levelsFailed ? _loadLevels : null),
          child: Text(_levelsFailed && list == null ? tl('أعد المحاولة') : (_levelsCanEdit ? tl('تعديل') : tl('عرض'))),
        ),
      ]),
    );
  }

  static const _presetOrder = ['quiet', 'medium', 'sensitive'];
  static String _presetName(String p) => switch (p) {
        'quiet' => tl('هادئ'),
        'medium' => tl('متوسّط'),
        'sensitive' => tl('حسّاس'),
        _ => tl('مخصّص'),
      };

  /// حبّةٌ هادئة (لا لون مشبع — «هادئ لا مشبع»): المختارة بحدّ العلامة وخلفيّتها الخفيفة وعلامة ✓.
  Widget _presetPill(String p, bool selected, VoidCallback? onTap) => Semantics(
        button: true,
        selected: selected,
        child: GestureDetector(
          key: ValueKey('aa-preset-$p'),
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.x6),
            decoration: BoxDecoration(
              color: selected ? AppColors.brandSoftBg : AppColors.surface,
              borderRadius: BorderRadius.circular(R.pill),
              border: Border.all(color: selected ? AppColors.brand : AppColors.border),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (selected) ...[
                Icon(LucideIcons.check300, key: ValueKey('aa-preset-check-$p'), size: 14, color: AppColors.brand),
                const SizedBox(width: Sp.xs),
              ],
              Text(_presetName(p),
                  style: AppType.body(color: selected ? AppColors.brand : (onTap == null ? AppColors.textLow : AppColors.textMid))
                      .copyWith(fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
            ]),
          ),
        ),
      );

  /// حدود القراءات الحسّاسة بدرجة (١٧ ديسمبر): هادئ · متوسّط · حسّاس — وما يعنيه كلٌّ بكلماتٍ مفهومة؛ «مخصّص» للحدود رقماً رقماً.
  Widget _presetCard(AgentVitalsStatus v) {
    final cur = v.preset ?? 'custom';
    final s = v.settings;
    final busy = _busy == 'preset';
    return _box(
      key: const ValueKey('aa-preset-card'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(LucideIcons.gauge300, size: 18, color: AppColors.brand),
          const SizedBox(width: Sp.sm),
          Expanded(child: Text(tl('متى ننبّهك بالقراءات الحسّاسة'), style: AppType.body(color: AppColors.textHi))),
          if (busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
        const SizedBox(height: Sp.sm),
        if (v.presets.isNotEmpty)
          Wrap(spacing: Sp.sm, runSpacing: Sp.xs, children: [
            for (final p in [..._presetOrder, 'custom'])
              _presetPill(
                p,
                cur == p,
                !v.canEdit || _busy != null
                    ? null
                    : () => p == 'custom' ? _editVitals(v.settings) : (p != cur ? _setPreset(p) : null),
              ),
          ]),
        const SizedBox(height: Sp.xs),
        Text(
          // الإشارة بوحدتها ومعزولةً (bidi.iso): «-80» وحدها كانت تظهر «80-» داخل الجملة العربيّة
          tl('المعالج فوق {0}٪ لعشر دقائق · الحرارة {1}° · الإشارة دون {2} · جودة الوصلة دون {3}٪',
              [s.cpuMax, s.tempMax, iso(vitalValueText('signal', s.signalMin.toDouble())), s.ccqMin]),
          key: const ValueKey('aa-preset-desc'),
          style: AppType.micro(color: AppColors.textMid),
        ),
        Text(
          switch (cur) {
            'quiet' => tl('هادئ: أقلّ الإشعارات — للأعطال الواضحة وحدها'),
            'sensitive' => tl('حسّاس: ينبّهك مبكّراً بأيّ ضعفٍ في الوصلات — إشعاراتٌ أكثر'),
            'medium' => tl('متوسّط: يناسب أغلب الشبكات'),
            _ => tl('مخصّص: حدودٌ اخترتها بنفسك'),
          },
          style: AppType.micro(color: AppColors.textMid),
        ),
        if (!v.canEdit) ...[
          const SizedBox(height: Sp.xs),
          Text(tl('التعديل للمدير أو لمن يملك «إدارة الأجهزة»'), style: AppType.micro(color: AppColors.textMid)),
        ],
      ]),
    );
  }

  Widget _stateCard(AgentAlertsStatus st) {
    final bad = st.networkDown || st.down.isNotEmpty;
    // لم يفحصها أحدٌ منذ ربع ساعة ⇒ «كلّها تعمل» ليست دعوى عن الآن (٢٠ ديسمبر: كانت خضراء وآخر فحصٍ قبل ساعات)
    final seenAt = st.lastSeenMs;
    final unseen = seenAt == null || DateTime.now().millisecondsSinceEpoch - seenAt > const Duration(minutes: 15).inMilliseconds;
    final String head;
    if (!st.enabled) {
      head = tl('التنبيه مطفأ — لا يُقال لك شيء');
    } else if (st.networkDown) {
      head = tl('شبكتك لا تستجيب');
    } else if (st.down.isNotEmpty) {
      head = switch (st.down.length) {
        1 => tl('جهازٌ واحد منقطع الآن'),
        2 => tl('جهازان منقطعان الآن'),
        final n when n <= 10 => tl('{0} أجهزة منقطعة الآن', [n]),
        final n => tl('{0} جهازاً منقطعاً الآن', [n]),
      };
    } else if (st.monitored == 0) {
      head = tl('لم تُرَ أجهزتك بعد — افتح قسم الأجهزة وأنت على شبكتك');
    } else if (st.downStale.isNotEmpty) {
      // لا «كلّ أجهزتك تعمل» وبعضها لم يُعرف حاله منذ آخر فحص
      head = tl('لا شيء منقطع الآن ممّا فُحص — {0} لم {1} منذ مدّة', [countDevices(st.downStale.length), st.downStale.length == 1 ? tl('يُفحص') : tl('تُفحص')]);
    } else if (unseen) {
      head = tl('كانت كلّها تعمل عند آخر فحص');
    } else {
      head = tl('كلّ أجهزتك تعمل');
    }
    final calm = !bad && unseen && st.enabled && st.monitored > 0;
    final seen = <String>[
      if (st.lastAppMs != null) tl('من هاتفك {0}', [timeAgoAr(DateTime.fromMillisecondsSinceEpoch(st.lastAppMs!))]),
      if (st.lastVpnMs != null) tl('من الخادم {0}', [timeAgoAr(DateTime.fromMillisecondsSinceEpoch(st.lastVpnMs!))]),
      if (st.lastMtMs != null) tl('من راوترك {0}', [timeAgoAr(DateTime.fromMillisecondsSinceEpoch(st.lastMtMs!))]),
    ];
    return _box(
      color: !st.enabled || calm ? null : (bad ? AppColors.dangerSoftBg : AppColors.successSoftBg),
      border: !st.enabled || calm ? null : (bad ? AppColors.dangerSoftBorder : AppColors.successSoftBorder),
      child: Row(children: [
        Icon(
          !st.enabled ? LucideIcons.bellOff300 : (bad ? LucideIcons.triangleAlert300 : (calm ? LucideIcons.clock300 : LucideIcons.shieldCheck300)),
          size: 22,
          color: !st.enabled || calm ? AppColors.textMid : (bad ? AppColors.dangerOnSoft : AppColors.success),
        ),
        const SizedBox(width: Sp.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(head, style: AppType.bodyStrong(color: AppColors.textHi)),
            const SizedBox(height: 2),
            Text(
              [
                if (st.monitored > 0) tl('{0} تحت المراقبة', [countDevices(st.monitored)]),
                if (seen.isNotEmpty) tl('آخر فحص {0}', [seen.join(' · ')]),
              ].join(' · ').ifEmpty(tl('يُراقَب كلّ جهازٍ رُئي يعمل من هاتفك أو من الخادم')),
              style: AppType.micro(color: AppColors.textMid),
            ),
          ]),
        ),
      ]),
    );
  }

  /// «لا يستجيب — نتأكّد منه»: فشل فحصه ولم تمضِ الدقيقة التي تحسم «انقطع» — يُقال كم بقي حتى الحسم.
  Widget _suspectRow(AgentAlertDevice d) {
    final left = d.confirmMs != null ? ((d.confirmMs! - DateTime.now().millisecondsSinceEpoch) / 1000).ceil() : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.xs),
      child: _box(
        key: ValueKey('aa-suspect-${d.id}'),
        child: Row(children: [
          Icon(LucideIcons.circleHelp300, size: 18, color: AppColors.warning),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textHi)),
              if (d.place != null)
                Text(d.place!, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid)),
            ]),
          ),
          const SizedBox(width: Sp.sm),
          Text(left != null && left > 0 ? tl('يُحسم بعد {0} ث', [left]) : tl('يُحسم الآن'), style: AppType.micro(color: AppColors.textMid)),
        ]),
      ),
    );
  }

  Widget _deviceRow(AgentAlertDevice d, {required bool quiet, bool stale = false, VoidCallback? onUnquiet}) {
    final when = quiet
        ? (d.untilMs != null ? tl('حتى {0}', [_clock(d.untilMs!)]) : null)
        : stale
            ? (d.checkedMs != null
                ? tl('آخر فحص {0}', [timeAgoAr(DateTime.fromMillisecondsSinceEpoch(d.checkedMs!))])
                : (d.sinceMs != null ? tl('انقطع {0}', [timeAgoAr(DateTime.fromMillisecondsSinceEpoch(d.sinceMs!))]) : null))
            : (d.sinceMs != null ? tl('منذ {0}', [_dur(DateTime.now().millisecondsSinceEpoch - d.sinceMs!)]) : null);
    final row = Row(children: [
          Icon(quiet ? LucideIcons.activity300 : (stale ? LucideIcons.circleHelp300 : LucideIcons.wifiOff300),
              size: 18, color: quiet ? AppColors.warning : (stale ? AppColors.textMid : AppColors.error)),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textHi)),
              if (d.place != null)
                Text(d.place!, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid)),
            ]),
          ),
          if (when != null) ...[
            const SizedBox(width: Sp.sm),
            Text(when, style: AppType.micro(color: AppColors.textMid)),
          ],
        ]);
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.xs),
      child: _box(
        child: onUnquiet == null
            ? row
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                row,
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    key: ValueKey('aa-unquiet-${d.id}'),
                    onPressed: onUnquiet,
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                    child: Text(tl('أعد التنبيه')),
                  ),
                ),
              ]),
      ),
    );
  }

  Widget _settings(AgentAlertsStatus st) {
    final vit = _vit != null && _vit!.available ? _vit! : null;
    Widget row({required String title, required String sub, required bool value, required String key, required ValueChanged<bool> onChanged,
        bool? canEdit}) {
      final busy = _busy == key;
      return Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: AppType.body(color: AppColors.textHi)),
            const SizedBox(height: 2),
            Text(sub, style: AppType.micro(color: AppColors.textMid)),
          ]),
        ),
        const SizedBox(width: Sp.sm),
        busy
            ? const SizedBox(width: 40, height: 24, child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))))
            : Switch(
                key: ValueKey('aa-switch-$key'), value: value, onChanged: (canEdit ?? st.canEdit) && _busy == null ? onChanged : null),
      ]);
    }

    return _box(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        row(
          title: tl('نبّهني حين ينقطع جهاز'),
          sub: tl('بعد دقيقةٍ كاملة بلا استجابة — يصلك حتى بساعات الهدوء، وللبرج كلّه إشعارٌ واحد'),
          value: st.enabled,
          key: 'enabled',
          onChanged: (v) => _set(enabled: v),
        ),
        if (st.enabled) ...[
          Divider(height: Sp.xl, color: AppColors.divider),
          row(
            title: tl('أخبرني حين يرجع'),
            sub: tl('إشعارٌ واحد حين يعود كلّ ما انقطع، ومعه مدّة الانقطاع'),
            value: st.notifyUp,
            key: 'notify_up',
            onChanged: (v) => _set(notifyUp: v),
          ),
        ],
        // ٦ نوفمبر (المالك: «والداخلي الفحص وقسم الكهرباء… يكون توكل»): مفتاحان ظاهران لا داخل «الحدود» وحدها
        if (vit != null) ...[
          Divider(height: Sp.xl, color: AppColors.divider),
          row(
            title: tl('نبّهني حين تسوء قراءة جهاز'),
            sub: tl('حرارة عالية، معالج مضغوط، إشارة ضعيفة أو وصلة رديئة'),
            value: vit.settings.enabled,
            key: 'v_enabled',
            canEdit: vit.canEdit,
            onChanged: (v) => _setVitals(vit.settings.copyWith(enabled: v), 'v_enabled'),
          ),
          if (vit.settings.enabled) ...[
            Divider(height: Sp.xl, color: AppColors.divider),
            row(
              title: tl('نبّهني حين تنزل الكهرباء'),
              sub: tl('فولتيّة الجهاز أقلّ من طبيعيّها، ورجوعها — يصلك حتى بساعات الهدوء'),
              value: vit.settings.voltOn,
              key: 'v_volt',
              canEdit: vit.canEdit,
              onChanged: (v) => _setVitals(vit.settings.copyWith(voltOn: v), 'v_volt'),
            ),
          ],
        ],
        if (!st.canEdit) ...[
          const SizedBox(height: Sp.sm),
          Text(tl('التعديل للمدير أو لمن يملك «إدارة الأجهزة»'), style: AppType.micro(color: AppColors.textMid)),
        ],
      ]),
    );
  }

  Widget _howCard(AgentAlertsStatus st) {
    final r = st.remote;
    return _box(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _foldHead(
          key: 'aa-how-head',
          icon: LucideIcons.info300,
          title: tl('كيف تُراقَب أجهزتك'),
          sub: r != null && r.on ? tl('من هاتفك على شبكتك، والخادم عبر VPN وأنت بعيد') : tl('من هاتفك وأنت على شبكتك'),
          open: _howOpen,
          onTap: () => setState(() => _howOpen = !_howOpen),
        ),
        if (_howOpen) ...[
          const SizedBox(height: Sp.xs),
          _line(LucideIcons.smartphone300, tl('من هاتفك وأنت على شبكتك وقسم الأجهزة مفتوح (كلّ 20 ثانية)')),
          if (st.lastMtMs != null)
            _line(LucideIcons.zap300, tl('من راوترك كلّ 10 ثوانٍ — الإنذار الفوريّ، ولو كان التطبيق مغلقاً'), color: AppColors.success),
          _line(
            r != null && r.on ? LucideIcons.shieldCheck300 : LucideIcons.cloudOff300,
            r?.text ?? tl('الفحص عن بُعد غير مفتوح لحسابك بعد — تُراقَب من هاتفك وأنت على شبكتك'),
            color: r != null && r.on ? AppColors.success : null,
          ),
        ],
        if (r != null && r.fixableInVpn)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () async {
                await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ConnVpnScreen()));
                if (mounted) _load(keepLog: true);
              },
              icon: const Icon(LucideIcons.shieldPlus300, size: 16),
              label: Text(tl('ربط VPN')),
            ),
          ),
        if (_howOpen) ...[
          const SizedBox(height: Sp.xs),
          Text(tl('الجهاز الذي لم يُرَ يعمل قطّ لا يُنبَّه عنه — يبدأ تنبيهه بعد أوّل مرّةٍ يستجيب فيها'),
              style: AppType.micro(color: AppColors.textMid)),
        ],
      ]),
    );
  }

  /// رأسٌ ينطوي: أيقونة + عنوان + سطرٌ مختصر + سهم.
  Widget _foldHead({required String key, required IconData icon, required String title, required String sub, required bool open,
      required VoidCallback onTap, Color? subColor}) {
    return InkWell(
      key: ValueKey(key),
      borderRadius: BorderRadius.circular(R.sm),
      onTap: onTap,
      child: Row(children: [
        Icon(icon, size: 16, color: AppColors.textMid),
        const SizedBox(width: Sp.sm),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: AppType.bodyStrong(color: AppColors.textHi)),
            const SizedBox(height: 2),
            Text(sub, style: AppType.micro(color: subColor ?? AppColors.textMid)),
          ]),
        ),
        Icon(open ? LucideIcons.chevronUp300 : LucideIcons.chevronDown300, size: 18, color: AppColors.textMid),
      ]),
    );
  }

  Widget _eventRow(AgentAlertEvent e) {
    final (IconData icon, Color color) = switch (e.kind) {
      'network_down' => (LucideIcons.globe300, AppColors.error),
      'network_up' => (LucideIcons.globe300, AppColors.success),
      'tower_down' => (LucideIcons.radioTower300, AppColors.error),
      'tower_up' => (LucideIcons.radioTower300, AppColors.success),
      'flap' => (LucideIcons.activity300, AppColors.warning),
      'blip' => (LucideIcons.zap300, AppColors.textMid),
      'up' => (LucideIcons.wifi300, AppColors.success),
      'vital_power' => (LucideIcons.batteryWarning300, AppColors.error),
      'vital_power_ok' => (LucideIcons.plugZap300, AppColors.success),
      'vital_temp' => (LucideIcons.thermometer300, AppColors.warning),
      'vital_cpu' => (LucideIcons.cpu300, AppColors.warning),
      'vital_signal' || 'vital_ccq' => (LucideIcons.signalLow300, AppColors.warning),
      'vital_ok' => (LucideIcons.circleCheck300, AppColors.success),
      'vital_rebase' => (LucideIcons.refreshCw300, AppColors.textMid),
      'router_down' => (LucideIcons.router300, AppColors.error),
      'router_up' => (LucideIcons.router300, AppColors.success),
      'router_flap' => (LucideIcons.router300, AppColors.warning),
      'router_blip' => (LucideIcons.router300, AppColors.textMid),
      // «مراقبة أولت هواوي» من الخادم (١٨ ديسمبر): انقطاع كهرباء منطقة · عودتها · جهازٌ جديد ينتظر الإضافة
      'olt_power' => (LucideIcons.plugZap300, AppColors.error),
      'olt_power_ok' => (LucideIcons.plugZap300, AppColors.success),
      'olt_new' => (LucideIcons.scanSearch300, AppColors.brand),
      _ => (LucideIcons.wifiOff300, AppColors.error),
    };
    final tag = switch (e.push) {
      'dry' => tl('تجربة'),
      'off' => tl('بلا إشعار'),
      'failed' => tl('لم يصل'),
      _ => null,
    };
    // العنوان كما وصلك بلا رمزه الملوّن (الأيقونة تحمله)
    // (بالبدائل لا [..]: الرمز زوجٌ بديل في UTF-16 — فئةٌ تقطعه نصفين فيُرمى النصّ)
    final title = (e.title ?? '').replaceFirst(RegExp(r'^(🔴|🟢|🟠|🔋|🔌|🌡️|⚠️|📉|✅)\s*'), '');
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.xs),
      child: _box(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 18, color: color)),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title.isEmpty ? '—' : title, style: AppType.body(color: AppColors.textHi)),
              if ((e.detail ?? '').isNotEmpty) Text(e.detail!, style: AppType.micro(color: AppColors.textMid)),
              const SizedBox(height: 2),
              Row(children: [
                if (e.atMs != null)
                  Text(timeAgoAr(DateTime.fromMillisecondsSinceEpoch(e.atMs!)), style: AppType.micro(color: AppColors.textLow)),
                if (tag != null) ...[
                  const SizedBox(width: Sp.sm),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: Sp.x6, vertical: 1),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceSunken,
                      borderRadius: BorderRadius.circular(R.pill),
                    ),
                    child: Text(tag, style: AppType.micro(color: AppColors.textMid)),
                  ),
                ],
              ]),
            ]),
          ),
        ]),
      ),
    );
  }

  // ── «القراءات الحسّاسة» (المرحلة ٢) ─────────────────────────────

  static final _vitalLabel = {'volt': tl('الكهرباء'), 'temp': tl('الحرارة'), 'cpu': tl('المعالج'), 'signal': tl('الإشارة'), 'ccq': tl('جودة الوصلة')};

  Widget _vitalsSection(AgentVitalsStatus v) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: _section(tl('القراءات الحسّاسة'))),
        if (v.dryRun)
          Padding(
            padding: const EdgeInsetsDirectional.only(end: Sp.xs, bottom: Sp.sm),
            child: Text(tl('تجربة'), style: AppType.micro(color: AppColors.warningOnSoft)),
          ),
        if (v.canEdit)
          Padding(
            padding: const EdgeInsets.only(bottom: Sp.sm),
            child: TextButton.icon(
              onPressed: () => _editVitals(v.settings),
              icon: const Icon(LucideIcons.slidersHorizontal300, size: 16),
              label: Text(tl('الحدود')),
            ),
          ),
      ]),
      if (!v.settings.enabled)
        _box(child: Text(tl('القراءات الحسّاسة مطفأة — لا يُقال لك شيءٌ عنها'), style: AppType.body(color: AppColors.textMid)))
      else if (v.alerts.isEmpty)
        _box(
          child: Row(children: [
            Icon(LucideIcons.gauge300, size: 18, color: AppColors.success),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(v.watched > 0 ? tl('كلّها طبيعيّة') : tl('لم تصل قراءات بعد'), style: AppType.body(color: AppColors.textHi)),
                Text(
                  v.watched > 0
                      ? tl('المعالج والحرارة والكهرباء والإشارة — تُقرأ مع قسم الأجهزة')
                      : tl('تصل حين تفتح قسم الأجهزة وأنت على شبكتك (كلّ 10 دقائق)'),
                  style: AppType.micro(color: AppColors.textMid),
                ),
              ]),
            ),
          ]),
        )
      else ...[
        for (final a in _vitalsMore.take(v.alerts)) _vitalRow(a),
        if (_vitalsMore.hasMore(v.alerts)) _revealMore('aa-more-vitals', _vitalsMore),
      ],
      if (v.settings.enabled && (v.power.isNotEmpty || v.powerLearning > 0)) ...[
        const SizedBox(height: Sp.sm),
        _powerBox(v),
      ],
    ]);
  }

  /// الكهرباء بالفولت (المالك ٤ نوفمبر: «مافهمت ليش مسوي نسبة… مفروض توضح كم يعني للنسبه»): لكلّ جهازٍ فولتيّته الطبيعيّة وحدّ تنبيهه.
  Widget _powerBox(AgentVitalsStatus v) {
    final low = v.power.where((p) => p.alert).length;
    final sub = !v.settings.voltOn
        ? tl('إشعارها مطفأ — القراءة مستمرّة')
        : v.power.isEmpty
            ? tl('تتعلّم فولتيّة أجهزتك الطبيعيّة')
            : tl('{0} جهاز · {1} · التنبيه إذا نزلت {2}٪', [v.power.length, low > 0 ? tl('{0} تحت حدّه', [low]) : tl('كلّها طبيعيّة'), v.settings.voltDropPct]);
    return _box(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _foldHead(
          key: 'aa-power-head',
          icon: LucideIcons.plugZap300,
          title: tl('الكهرباء'),
          sub: sub,
          subColor: low > 0 && v.settings.voltOn ? AppColors.error : null,
          open: _powerOpen,
          onTap: () => setState(() => _powerOpen = !_powerOpen),
        ),
        if (_powerOpen)
        for (final p in _powerMore.take(v.power))
          Padding(
            padding: const EdgeInsets.only(top: Sp.xs),
            child: Row(children: [
              Expanded(
                child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: AppType.body(color: p.alert ? AppColors.error : AppColors.textBody)),
              ),
              const SizedBox(width: Sp.sm),
              Text(tl('طبيعيّه '), style: AppType.micro(color: AppColors.textMid)),
              Directionality(textDirection: TextDirection.ltr, child: Text(vitalValueText('volt', p.base), style: AppType.micro(color: AppColors.textHi))),
              Text(tl(' · التنبيه تحت '), style: AppType.micro(color: AppColors.textMid)),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Text(vitalValueText('volt', p.alertBelow), style: AppType.microBold(color: AppColors.textHi)),
              ),
            ]),
          ),
        if (_powerOpen && _powerMore.hasMore(v.power))
          Padding(
            padding: const EdgeInsets.only(top: Sp.sm),
            child: AlertsMoreButton(key: const ValueKey('aa-more-power'), onTap: () => setState(_powerMore.more)),
          ),
        if (_powerOpen && v.powerLearning > 0)
          Padding(
            padding: const EdgeInsets.only(top: Sp.xs),
            child: Text(
              v.powerLearning == 1
                  ? tl('جهازٌ واحد يتعلّم فولتيّته الطبيعيّة (ساعتان من القراءات)')
                  : tl('{0} أجهزة تتعلّم فولتيّتها الطبيعيّة (ساعتان من القراءات)', [v.powerLearning]),
              style: AppType.micro(color: AppColors.textMid),
            ),
          ),
      ]),
    );
  }

  Widget _vitalRow(AgentVitalAlert a) {
    final icon = switch (a.metric) {
      'volt' => LucideIcons.batteryWarning300,
      'temp' => LucideIcons.thermometer300,
      'cpu' => LucideIcons.cpu300,
      _ => LucideIcons.signalLow300,
    };
    // ١٧ ديسمبر: بلا قراءةٍ منذ ٣٠ د ⇒ رماديّ «لم يُقرأ منذ…» — ليس دعوى عن الآن
    final color = a.stale ? AppColors.textMid : (a.metric == 'volt' ? AppColors.error : AppColors.warning);
    // القيمة الآن وتحتها طبيعيّ الجهاز — لا سهم: «24.0V ← 19.9V» كان يُقرأ صعوداً من 19.9 إلى 24.0 (٤ نوفمبر)
    final ref = a.base == null
        ? null
        : switch (a.metric) {
            'volt' => tl('طبيعيّه \u2066{0}\u2069', [vitalValueText('volt', a.base)]),
            'signal' => tl('معدّلها \u2066{0}\u2069', [vitalValueText('signal', a.base)]),
            _ => null,
          };
    final since = a.stale
        ? (a.lastMs != null
            ? tl('لم يُقرأ منذ {0}', [_dur(DateTime.now().millisecondsSinceEpoch - a.lastMs!)])
            : tl('لم يُقرأ منذ مدّة'))
        : a.sinceMs != null
            ? tl('منذ {0}', [_dur(DateTime.now().millisecondsSinceEpoch - a.sinceMs!)])
            : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.xs),
      child: _box(
        child: Row(children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${_vitalLabel[a.metric] ?? a.metric} · ${a.name}', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: AppType.body(color: AppColors.textHi)),
              Text([if (a.place != null) a.place!, if (since != null) since].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: AppType.micro(color: AppColors.textMid)),
            ]),
          ),
          const SizedBox(width: Sp.sm),
          Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(vitalValueText(a.metric, a.value), style: AppType.bodyStrong(color: color)),
            ),
            if (ref != null) Text(ref, style: AppType.micro(color: AppColors.textMid)),
          ]),
        ]),
      ),
    );
  }

  Future<void> _editVitals(AgentVitalSettings cur) async {
    // (الأجهزة بفولتيّتها — مثالٌ حيّ بالفولت تحت «الكهرباء» في الحدود)
    final saved = await showAppSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (_) => VitalsLimitsSheet(initial: cur, power: _vit?.power ?? const []),
    );
    if (saved == true && mounted) _load(keepLog: true);
  }

  Widget _line(IconData icon, String text, {Color? color}) => Padding(
        padding: const EdgeInsets.only(top: Sp.xs),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 16, color: color ?? AppColors.textMid)),
          const SizedBox(width: Sp.sm),
          Expanded(child: Text(text, style: AppType.body(color: AppColors.textBody))),
        ]),
      );

  Widget _section(String text) => Padding(
        padding: const EdgeInsets.only(bottom: Sp.sm),
        child: Text(text, style: AppType.bodyStrong(color: AppColors.textHi)),
      );

  Widget _center(IconData icon, String title, String sub) => Padding(
        padding: const EdgeInsets.only(top: Sp.mega),
        child: Column(children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(color: AppColors.brandSoftBg, shape: BoxShape.circle),
            child: Icon(icon, size: 30, color: AppColors.brand),
          ),
          const SizedBox(height: Sp.md),
          Text(title, textAlign: TextAlign.center, style: AppType.bodyStrong(color: AppColors.textHi)),
          const SizedBox(height: Sp.xs),
          Text(sub, textAlign: TextAlign.center, style: AppType.muted(color: AppColors.textMid)),
        ]),
      );

  Widget _box({required Widget child, Color? color, Color? border, Key? key}) => Container(
        key: key,
        padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
        decoration: Look.decor(BoxDecoration(
          color: color ?? AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: border ?? AppColors.border),
        )),
        child: child,
      );

  static String _dur(int ms) {
    final m = (ms / 60000).round().clamp(1, 1 << 30);
    if (m < 60) return tl('{0} د', [m]);
    final h = m ~/ 60;
    final r = m % 60;
    if (h < 24) return r > 0 ? tl('{0} س {1} د', [h, r]) : tl('{0} س', [h]);
    final d = h ~/ 24;
    final rh = h % 24;
    return rh > 0 ? tl('{0} {1} س', [arDays(d), rh]) : arDays(d);
  }

  static String _clock(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }
}

/// «جهازٌ واحد» · «جهازان» · «3 أجهزة» · «12 جهازاً»
@visibleForTesting
String countDevices(int n) => switch (n) {
      1 => tl('جهازٌ واحد'),
      2 => tl('جهازان'),
      final n when n >= 3 && n <= 10 => tl('{0} أجهزة', [n]),
      _ => tl('{0} جهازاً', [n]),
    };

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// قيمة مقياسٍ بوحدته: 19.9V · 82° · -70 dBm · 95%
String vitalValueText(String metric, double? v) {
  if (v == null) return '—';
  return switch (metric) {
    'volt' => '${v.toStringAsFixed(1)}V',
    'temp' => '${v.round()}°',
    'signal' => '${v.round()} dBm',
    _ => '${v.round()}%',
  };
}

/// النسبة بالفولت (المالك ٤ نوفمبر: «مفروض توضح كم يعني للنسبه»): مثالٌ واحد بأوّل جهازٍ عُرفت فولتيّته، وإلّا بجهاز 24V —
/// سطرٌ ثانٍ قصير (كان مثالين باسمين طويلين: خمسة أسطر بعرض 320).
String voltDropHint(int pct, List<AgentVitalPower> power) {
  String v(double x) => '\u2066${vitalValueText('volt', x)}\u2069'; // عزلٌ: رقمٌ لاتينيّ داخل جملةٍ عربيّة
  final p = power.isEmpty ? null : power.first;
  final base = p?.base ?? 24.0;
  final who = p == null ? tl('جهازٌ') : '«${_shortName(p.name)}»';
  const nb = '\u00A0'; // «طبيعيّه 24.0V» و«التنبيه تحت 20.4V» لا يُكسران بين سطرين
  return tl('نزولها عن طبيعيّ الجهاز\nمثلاً: {0} طبيعيّه{1}{2}، التنبيه{3}تحت{4}{5}', [who, nb, v(base), nb, nb, v(base * (1 - pct / 100))]);
}

/// اسمٌ طويل ⇒ أوّل ١٥ حرفاً مقطوعةً عند آخر كلمةٍ كاملة («سويج البرج…» لا «سويج البرج الرئ…»).
String _shortName(String name) {
  final c = name.trim().characters;
  if (c.length <= 16) return c.toString();
  final head = c.take(15).toString();
  final cut = head.lastIndexOf(' ');
  return '${cut >= 6 ? head.substring(0, cut) : head}…';
}

/// حدود «القراءات الحسّاسة» — أزرار ± بخطوات الخادم وحدوده (server/agentVitals.js LIMITS).
class VitalsLimitsSheet extends StatefulWidget {
  const VitalsLimitsSheet({super.key, required this.initial, this.power = const []});
  final AgentVitalSettings initial;

  /// أجهزة الوكيل بفولتيّتها الطبيعيّة — مثالٌ حيّ بالفولت تحت «الكهرباء»
  final List<AgentVitalPower> power;

  @override
  State<VitalsLimitsSheet> createState() => _VitalsLimitsSheetState();
}

class _VitalsLimitsSheetState extends State<VitalsLimitsSheet> {
  late AgentVitalSettings _s = widget.initial;
  bool _busy = false;

  Future<void> _save() async {
    setState(() => _busy = true);
    final r = await AgentAlertsApi.saveVitals(_s);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      Navigator.of(context).pop(true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.message ?? tl('تعذّر الحفظ'))));
    }
  }

  Widget _stepper({required String title, required String hint, required int value, required String unit, required int min,
      required int max, required int step, required ValueChanged<int> onChanged}) {
    Widget btn(IconData icon, int next, String tip) => IconButton(
          tooltip: tip,
          onPressed: !_busy && next >= min && next <= max ? () => setState(() => onChanged(next)) : null,
          icon: Icon(icon, size: 18),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.sm),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: AppType.body(color: AppColors.textHi)),
            Text(hint, style: AppType.micro(color: AppColors.textMid)),
          ]),
        ),
        btn(LucideIcons.minus300, value - step, tl('أقلّ')),
        SizedBox(
          width: 64,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Text('$value$unit', textAlign: TextAlign.center, style: AppType.bodyStrong(color: AppColors.textHi)),
          ),
        ),
        btn(LucideIcons.plus300, value + step, tl('أكثر')),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return DesignSheet(
      header: SheetHeaderBar(
        icon: LucideIcons.slidersHorizontal300,
        title: tl('حدود القراءات الحسّاسة'),
        subtitle: tl('متى نخبرك بكلّ قراءة'),
        onClose: () => Navigator.of(context).pop(false),
      ),
      footer: SheetFooterBar(label: tl('حفظ'), icon: LucideIcons.check300, busy: _busy, onPressed: _save),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(tl('نبّهني بالقراءات الحسّاسة'), style: AppType.body(color: AppColors.textHi))),
          Switch(value: _s.enabled, onChanged: _busy ? null : (v) => setState(() => _s = _s.copyWith(enabled: v))),
        ]),
        const SizedBox(height: Sp.sm),
        _stepper(title: tl('المعالج'), hint: tl('إذا بقي فوق هذا الحدّ'), value: _s.cpuMax, unit: '%', min: 50, max: 100, step: 5,
            onChanged: (v) => _s = _s.copyWith(cpuMax: v)),
        _stepper(title: tl('الحرارة'), hint: tl('إذا بلغها الجهاز'), value: _s.tempMax, unit: '°', min: 50, max: 110, step: 5,
            onChanged: (v) => _s = _s.copyWith(tempMax: v)),
        _stepper(title: tl('الكهرباء'), hint: voltDropHint(_s.voltDropPct, widget.power), value: _s.voltDropPct,
            unit: '%', min: 5, max: 50, step: 5, onChanged: (v) => _s = _s.copyWith(voltDropPct: v)),
        _stepper(title: tl('الإشارة'), hint: tl('أسوأ من معدّلها بهذا القدر'), value: _s.signalDropDb, unit: ' dB', min: 3, max: 30, step: 1,
            onChanged: (v) => _s = _s.copyWith(signalDropDb: v)),
        _stepper(title: tl('أضعف إشارة'), hint: tl('دونها تنبيهٌ ولو بلا معدّل'), value: _s.signalMin, unit: '', min: -95, max: -40, step: 5,
            onChanged: (v) => _s = _s.copyWith(signalMin: v)),
        _stepper(title: tl('جودة الوصلة (CCQ)'), hint: tl('إذا نزلت دونها'), value: _s.ccqMin, unit: '%', min: 10, max: 95, step: 5,
            onChanged: (v) => _s = _s.copyWith(ccqMin: v)),
        const SizedBox(height: Sp.xs),
        Text(tl('الكهرباء تصلك حتى بساعات الهدوء (انقطاع)؛ الباقي يحترمها.'), style: AppType.micro(color: AppColors.textMid)),
      ]),
    );
  }
}
