import 'dart:async';
import 'dart:collection';
import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/net/device_net.dart';
import '../../api/agent_alerts_api.dart';
import '../../api/company_route.dart';
import '../../core/widgets/design_sheet.dart';
import '../../services/vitals_reporter.dart';
import '../../api/network_devices_api.dart';
import '../../api/olt_profile.dart';
import '../../models/device_region.dart';
import '../../models/network_device.dart';
import '../../services/device_alerts_service.dart';
import '../../services/device_events.dart';
import '../../services/desk_device_watch.dart';
import '../../services/device_sweep_coordinator.dart';
import '../../services/device_warmup.dart';
import '../../services/permissions_service.dart';
import '../../core/widgets/permission_locked.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../widgets/skeleton.dart';
import 'agent_alerts_screen.dart';
import 'bulk_scan_screen.dart';
import 'device_names_screen.dart';
import 'device_alerts_screen.dart';
import 'device_sort.dart';
import 'spectrum/spectrum_screen.dart';
import 'device_row_metrics.dart';
import 'devices_filters.dart';
import 'device_groups.dart';
import 'widgets/_grade.dart';
import 'widgets/device_groups_view.dart';
import 'widgets/device_big_card.dart' show DeviceRole;
import '../../services/device_stats_cache.dart';
import 'probe_backoff.dart';
import 'device_live_card.dart';
import 'device_vitals.dart';
import 'fiber/fiber_home_screen.dart';
import 'network_device_details_screen.dart';
import 'network_device_form_sheet.dart';
import 'regions_screen.dart';
import 'tower/towers_screen.dart';
import 'widgets/brand_badge.dart';
import 'widgets/device_image.dart';
import 'widgets/devices_filter_bar.dart';
import '../../theme/typography.dart';
import 'detected_model.dart';
import 'model_detector.dart';
import '../../core/util/bidi.dart';
import '../../core/util/error_text.dart';
import '../../core/util/fit_hint.dart';
import '../setup/section_help.dart';
import '../top_actions.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/platform/desktop_layout.dart';
import '../desktop/desk_table_scroll.dart';
import 'device_web_logins.dart';
import 'widgets/device_ip_link.dart';
import '../../services/vpn_now.dart';
import 'check/devices_check_screen.dart';
import '../../widgets/vpn_now_bar.dart';
import '../whatsapp/conn_vpn_screen.dart';
import '../../services/agent_net_presence.dart';
import '../../services/device_warm_service.dart';
import '../../api/merged_devices_api.dart';
import '../../models/merged_company.dart';
import '../../services/merged_mode.dart';
import '../../services/merged_devices_check.dart';
import '../../widgets/company_tag.dart';
import '../../widgets/merged_company_strip.dart';
import '../account/company_switch_sheet.dart';
import '../../services/merged_text.dart';
import '../../widgets/merged_company_pick.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// قائمة أجهزة الشبكة. راجع project_devices_monitoring_plan.
///
/// التصميم (المالك ١ نوفمبر: «٤ حقول فلاتر واضافات وتوزيع اجهزه ومناطق ماخذات هواي من الصفحه»):
/// - سطرٌ مثبَّت: البحث + التنبيهات · نوع العرض · التحديث · المزيد · «+» (قائمة الإضافات كلّها)
/// - شريطٌ رفيع واحد ([DevicesFilterStrip]): «فلاتر» (ورقة الحالة والنوع والمناطق) + التوزيع شرائحَ تُرشِّح بنقرة
///   — بدل بلاطات الإجمالي/المتّصل/المفصول وصفّي الأنواع والمناطق
/// - القائمة: cards بتصميم متسق مع باقي المشروع (AppColors)
/// نوع العرض بقائمة الأجهزة (المالك ٣١ أكتوبر: «نظرة عامه ع الاجهز نلغيها ونستبدل بدالها تغير نوع العرض مثل الي بالحاسوب، نخلي
/// عرض كارتات كبار…»): «قائمة» (البطاقات المعتادة؛ وعلى الحاسبة شبكةٌ منها)، «بطاقات كبيرة» حيّةٌ ملوّنة بدور كلّ جهاز، و«جدول»
/// على الحاسبة وحدها (عرضه أوسع من الهاتف).
enum DevicesView {
  list('list'),
  big('big'),
  table('table');

  const DevicesView(this.key);
  final String key;

  String labelFor({required bool desk}) => switch (this) {
        DevicesView.list => desk ? tl('بطاقات') : tl('قائمة'),
        DevicesView.big => tl('بطاقات كبيرة'),
        DevicesView.table => tl('جدول'),
      };

  IconData iconFor({required bool desk}) => switch (this) {
        DevicesView.list => desk ? LucideIcons.layoutGrid300 : LucideIcons.list300,
        DevicesView.big => LucideIcons.galleryVerticalEnd300,
        DevicesView.table => LucideIcons.table2300,
      };

  static DevicesView? parse(String? raw) {
    for (final v in DevicesView.values) {
      if (v.key == raw) return v;
    }
    return null;
  }
}

class NetworkDevicesScreen extends StatefulWidget {
  const NetworkDevicesScreen({super.key, this.isActive});

  /// هل هذا التبويب مرئيّ الآن؟ (يمرّرها `MainShell`)
  ///
  /// حلقة الفحص تفتح مقبساً TCP لكلّ جهاز على الـLAN كلّ 20 ثانية.
  /// خارج الشبكة يفشل كلّ فحص بعد مهلته كاملة، فتصير الحلقة استنزافاً
  /// صافياً للبطّاريّة والبيانات. الشاشة تُوقف مؤقّتها أصلاً حين يذهب
  /// التطبيق للخلفيّة — وهذه الراية تمدّ المنطق نفسه إلى الاختفاء خلف
  /// تبويب آخر، وهي الحالة الأشيع بفارق كبير.
  ///
  /// `null` = بلا بوّابة (تُستعمل حين تُفتح الشاشة بمسار مستقلّ).
  final ValueListenable<bool>? isActive;

  /// للاختبار: نوع العرض إلى الافتراضيّ — الاختيار static يعيش بين الاختبارات كما يعيش بين الزيارات.
  @visibleForTesting
  static void debugResetView() => _NetworkDevicesScreenState._viewChoice = null;

  @override
  State<NetworkDevicesScreen> createState() => _NetworkDevicesScreenState();
}

class _NetworkDevicesScreenState extends State<NetworkDevicesScreen>
    with WidgetsBindingObserver {
  List<NetworkDevice> _all = [];

  /// «تنبيهات أجهزتي» من الخادم لهذه الشركة ([_loadAgentAlerts]) — null قبل أوّل قراءة
  AgentAlertsStatus? _agentAlerts;

  /// «كل الشركات» (٢١ ديسمبر — المالك: «اي ميزه لها قابليه تنضاف بوضع الشركات الكل… ضيفوها وعمموها»): حال «تنبيهات أجهزتي» لكلّ
  /// شركةٍ غير المفتوحة لها أجهزةٌ هنا — مفتاحها ⇒ حالها (موجَّهاً). العدّاد يجمعها وزرّ الصفّارة يسأل أيّها تُفتح. فارغٌ خارج الوضع.
  Map<String, AgentAlertsStatus> _agentAlertsBy = const {};
  bool _loading = true;
  bool _probing = false;
  String? _error;
  String? _typeFilter;
  String? _statusFilter;

  /// مُرشِّح المنطقة. `null` = الكلّ، و[_kNoRegion] = «بلا منطقة».
  /// وهذه الأخيرة ليست ترفاً: أجهزةٌ لم تُسنَد إلى منطقة تضيع في
  /// القائمة، ولا سبيل إلى جمعها لتصنيفها إلّا بمُرشِّحٍ لها.
  int? _regionFilter;
  static const int _kNoRegion = DevicesFacets.noRegion;
  String _search = '';
  final _searchCtrl = TextEditingController();
  Timer? _searchDebounce;

  // Selection mode — long-press لتنشيطه، tap يبدّل عنصر، exit بزرّ الـclose. 2026-08-18.
  bool _selectionMode = false;

  /// نوع العرض المختار — يبقى بين الزيارات (static) ويُحفظ على الجهاز. `null` = الافتراضيّ: جدولٌ على الحاسبة (كبرامج مراقبة
  /// الشبكات) وقائمةٌ على الهاتف.
  static DevicesView? _viewChoice;
  static const _kDevView = 'devices.view.v1';

  /// قراءات «البطاقات الكبيرة» لكلّ جهاز — تعيش في الشاشة لا في البطاقة (تُهدم مع التمرير). راجع [DeviceLiveCard].
  final VitalsStore _vitals = VitalsStore();

  /// وسيط زمن الاستجابة في آخر جولة — أساس «بطيء» في شارة البطاقة الكبيرة (نسبيٌّ لا عتبةٌ ثابتة).
  int? _roundMedianMs;

  /// لم يستجب أحدٌ في آخر جولة (وفُحص ثلاثةٌ فأكثر) — لافتة «تأكّد أنّك على شبكة الأجهزة» فوق البطاقات الكبيرة.
  ///
  /// ⚠️ الفحص وحده لا يفرّق بين «لستُ على الشبكة» و«كلّ الأجهزة ساقطة فعلاً» — كلاهما صمت. فالنصّ يصف **ما رأيناه** ويقترح
  /// السبب ولا يجزم. والشرط فشل **الكلّ**: جهازٌ واحد معطّل صدفةً لا يُطلق الإنذار.
  bool _offNetwork = false;

  /// للحساب طريق VPN (ملفّه/نفق شركته/قالبها) ⇒ زرّ VPN بجنب البحث.
  bool _vpnLinked = false;

  /// «ربط VPN» مفتوحٌ لحسابه (الخادم أجاب عن الطريق، مربوطاً أو لا) ⇒ مدخله الثابت في «المزيد».
  bool _vpnAvailable = false;
  bool _vpnAttached = false;

  // ═══════════════ «كل الشركات» (٧ نوفمبر) ═══════════════
  // المالك: «دمج الأجهزة والفحص الشامل وفحص المشتركين والتقارير في كل الشركات، بنفس فكرة عرض المشتركين والاختيار بين الكل
  // وشركة». القسم نفسه بأدواته: شريط الشركات تحت الأدوات، وكلّ جهازٍ بشارة شركته، واختيار شركةٍ يعرض أجهزتها وحدها.
  // أجهزة الشركة المفتوحة تُدار كما هي؛ أجهزة غيرها تُعرض ويُفحص حالها، وصفحتها الحيّة وتعديلها من شركتها — الخادم لا يوجّه
  // كلمات سرّ الأجهزة ولا كتاباتها لغير الشركة المفتوحة (companyRoutingAllow: قائمة الأجهزة وطريق الـVPN وحدهما).

  /// الوضع مفعّلٌ الآن (صاحب الحساب وحده).
  bool get _merged => MergedMode.active.value;

  /// آخر جمعٍ للشركات: شركةٌ ⇒ أجهزتها أو تعذّرها. فارغٌ خارج الوضع.
  List<MergedDevicesPart> _parts = const [];

  /// شركة كلّ جهاز في الوضع: المعرّف ⇒ مفتاحها.
  Map<int, String> _companyOf = const {};

  /// مفتاح الشركة المفتوحة بين شركات الحساب — null: الجلسة المفتوحة ليست منها (صفحة مديرٍ فرعيّ مثلاً).
  String? _openKey;

  /// يُسقط تحميلاً قديماً وصل بعد أحدث منه (دخول الوضع أو الخروج منه أثناء الجلب).
  int _loadGen = 0;

  /// جهازٌ يُدار من هنا: كلّ جهازٍ خارج الوضع، وفيه أجهزة الشركة المفتوحة وحدها.
  bool _isMine(NetworkDevice d) => !_merged || (_openKey != null && _companyOf[d.id] == _openKey);

  /// أجهزة الشركة المفتوحة — لكلّ ما يقرأ بكلمات سرّ الأجهزة أو يكتب: التسخين، البطاقات الحيّة، الطُرُز، البرج، المسح، الحارس.
  List<NetworkDevice> get _mine => _merged ? [for (final d in _all) if (_isMine(d)) d] : _all;

  /// جزء الشركة [c] من آخر جمع — وصفحتان لمديرٍ واحد قائمتهما واحدة (جُلبت للأولى).
  MergedDevicesPart? _partFor(MergedCompany c) {
    for (final p in _parts) {
      if (p.company.key == c.key) return p;
    }
    for (final p in _parts) {
      if (p.company.adminId.trim() == c.adminId.trim()) return p;
    }
    return null;
  }

  /// الشركة المختارة في الشريط (null: الكلّ) — بمفتاح جزئها.
  String? get _focusKey {
    if (!_merged) return null;
    final f = MergedMode.focused;
    if (f == null) return null;
    return _partFor(f)?.company.key ?? f.key;
  }

  /// دخل «كل الشركات» أو خرج ⇒ القائمة من جديد، ولا يُخلط شيءٌ من القديمة (الحالات والتباطؤ والتحديد).
  void _onMergedMode() {
    if (!mounted) return;
    _loadGen++;
    _parts = const [];
    _companyOf = const {};
    _openKey = null;
    _agentAlertsBy = const {};
    VitalsReporter.instance.companyOf = null;
    _lastKnownStatus.clear();
    _consecutiveFailures.clear();
    _selectedIds.clear();
    _selectionMode = false;
    _initialLoad();
  }

  void _onMergedFocus() {
    if (mounted && _merged) setState(() {});
  }

  /// يسأل الخادم عن طريق الـVPN ويحدّث الزرّ ومدخل «المزيد» — عند الفتح وبعد الرجوع من «ربط VPN».
  Future<void> _refreshVpnRoute({bool force = false}) async {
    final r = await VpnNow.route(force: force);
    if (!mounted) return;
    setState(() {
      _vpnAvailable = r != null;
      // «مربوط» لهذا القسم = لأجهزته طريق (صفحةٌ يمرّ مشتركوها من VPN مديرها وحدهم ليست مربوطةً هنا — ١١ نوفمبر)
      _vpnLinked = r?.linked == true && VpnNow.devicesOk;
    });
  }

  /// ٦ نوفمبر (المالك: «ايرثلنك وكل الشركات البقية مجاي الكه بيها مكان اضيف ملف vpn» ثمّ «ابدي بي»): مدخلٌ ثابت لـ«ربط VPN»
  /// في «المزيد» — كان مدخله الوحيد بطاقة «الإرسال التلقائيّ» في إعدادات «تنبيه المشترك»، وشريط «خارج شبكتك».
  Future<void> _openVpnLink() async {
    if (!PermissionsService.canLinkVpn) return showNoPermission(context, action: true);
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ConnVpnScreen()));
    await _refreshVpnRoute(force: true);
  }
  void _onPresence() {
    if (mounted) setState(() {});
  }

  /// خارج شبكة الوكيل: من جولة هذا القسم، أو من قسم المشتركين (الحال المشتركة). بـ«وضع VPN» لا (٧ نوفمبر — المالك: «كانما الوكيل
  /// يفعل vpn خارجي»): كلّ ما يقرؤه القسم يمرّ عبر الـVPN فهو على شبكته.
  bool get _offNet => !VpnNow.devicesMode && (_offNetwork || AgentNetPresence.isOff);

  /// «وضع VPN» شُغّل أو أُطفئ (زرّه، أو الحارس رأى شبكتك) ⇒ جولةٌ فوريّة بطريقه الجديد: عبر الـVPN (كأنّه على شبكته) أو مباشرة.
  void _onVpnMode() {
    if (!mounted) return;
    setState(() {});
    if (_mayProbe && _all.isNotEmpty) _probeAll(force: true);
  }

  /// القسم ظاهر ⇒ «وضع VPN» يحدّث أجهزته؛ مختفٍ ⇒ لا.
  void _syncVpnAttach() {
    final want = mounted && _mayProbe;
    if (want && !_vpnAttached) {
      _vpnAttached = true;
      VpnNow.attach(VpnNowKind.devices);
    } else if (!want && _vpnAttached) {
      _vpnAttached = false;
      VpnNow.detach(VpnNowKind.devices);
    }
  }

  /// حارس «وضع VPN» (المالك: «حارس فحص بداخل التطبيق يفحص متى يكون بنك ناصي»): أجهزتك بعناوينها الخاصّة — حتى ٤ عناوين
  /// مختلفة، ما ردّ قبلاً أوّلاً. (العامّ يردّ من أيّ مكان فلا يدلّ.) يعيد العيّنة بأعدادها: الحكم لـ[VpnNow.guardVerdict] —
  /// عنوانٌ واحد يردّ لا يُطفئ الوضع (١١ نوفمبر: عنوانٌ من نطاق شبكتك قد يردّ من شبكةٍ أخرى).
  Future<NetSample?> _guardDevices() async {
    final seen = <String>{};
    final cand = _mine.where((d) => AgentNetPresence.isPrivate(d.ip)).toList()
      ..sort((a, b) => (b.lastStatus == 'online' ? 1 : 0) - (a.lastStatus == 'online' ? 1 : 0));
    final pick = cand.where((d) => seen.add(d.ip.trim().split(':').first)).take(4).toList();
    if (pick.isEmpty) return null;
    // مباشرٌ دائماً (DeviceNet.direct): ردّ الجهاز عبر ممرّ «وضع VPN» لا يعني أنّك رجعت لشبكتك
    final rs = await DeviceNet.direct(() => Future.wait(pick.map((d) =>
        NetworkDevicesApi.probeDevice(d).then((r) => r.status == 'online').catchError((Object _) => false))));
    final reached = rs.where((x) => x).length;
    AgentNetPresence.report(attempted: pick.length, reached: reached);
    return (attempted: pick.length, reached: reached);
  }

  /// خارج الشبكة بلا «وضع VPN»: الحال «غير معروف» (رماديّ) — لا «غير متّصل» أحمر: الجهاز لم يطفِ، موبايلك هو البعيد (المالك ٥
  /// نوفمبر). بالوضع لا غطاء: الحال من جولة القسم نفسها عبر الـVPN (٧ نوفمبر).
  bool get _overlay => _offNet;

  NetworkDevice _shown(NetworkDevice d) {
    final v = VpnNow.deviceFor(d.id);
    if (v == null) return d.lastStatus == 'unknown' ? d : d.withLive(status: 'unknown');
    return d.withLive(status: v.alive ? 'online' : 'offline', ms: v.alive ? v.ms : null);
  }

  /// ما تعرضه القائمة والبطاقات والجدول وأعداد الشريط — والفحص يبقى على [_all].
  List<NetworkDevice> get _allShown {
    // «كل الشركات»: شركةٌ مختارة في الشريط ⇒ أجهزتها وحدها (كالمشتركين)
    final focus = _focusKey;
    final base = focus == null ? _all : [for (final d in _all) if (_companyOf[d.id] == focus) d];
    if (_overlay) return [for (final d in base) _shown(d)];
    // «وضع VPN» لشبكة الشركة المفتوحة: أجهزة غيرها لا تُفحص فيه ⇒ «غير معروف» لا آخر حالٍ رأيناه قبله
    if (_merged && VpnNow.devicesMode) {
      return [for (final d in base) _isMine(d) || d.lastStatus == 'unknown' ? d : d.withLive(status: 'unknown')];
    }
    return base;
  }
  final Set<int> _selectedIds = <int>{};

  /// مجموعات القائمة المطويّة (التصميم الثالث) — تبقى ما دام التطبيق مفتوحاً.
  static final Set<DeviceRole> _collapsedGroups = <DeviceRole>{};

  /// قائمة الهاتف بالتصميم الثالث: كارت «الشبكة الآن» ومجموعاتٌ بوظيفة الجهاز (البطاقات الكبيرة والحاسبة كما كانت).
  bool get _grouped => _view == DevicesView.list && !DesktopScope.of(context);
  bool _bulkDeleting = false;

  // خريطة id → منطقة لعرض اسم المنطقة على الكارت وفي التفاصيل.
  // تُحدَّث في _initialLoad + _refresh (بعد أي تعديل مناطق).
  Map<int, DeviceRegion> _regionsById = const {};

  /// آخر حالة معروفة لكل جهاز (لرصد transition). key = device.id
  final Map<int, String> _lastKnownStatus = {};

  /// عدد الفشل المتتالي لكل جهاز — للـexponential backoff.
  /// جهاز يفشل باستمرار → نتجاهله في بعض الجولات لتوفير باتري وشبكة.
  final Map<int, int> _consecutiveFailures = {};
  DeviceSortField _sortField = DeviceSortField.ip;
  SortDir _sortDir = SortDir.asc;

  int _probeRoundCount = 0;

  /// طلب فحصٍ شاملٍ وصل وجولةٌ جارية — يُنفَّذ بعدها. راجع [_probeAll].
  bool _forcePending = false;

  Timer? _probeTimer;

  /// كشف الطُرُز جارٍ — يمنع تشغيلين متوازيين.
  bool _detecting = false;
  // Probe أسرع (20s بدل 60s) — المستخدم يشتكي إن التحديث بطيء.
  // 20s = توازن بين responsiveness والـbattery/network.
  static const _probeInterval = Duration(seconds: 20);

  /// سقف المقابس المتزامنة في جولة المسح. ٢٤ يُبقي جولة الثمانين تحت
  /// ثانيتين ولا يُغرق مكدّس الشبكة على الهواتف الضعيفة.
  static const _probeConcurrency = 24;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.isActive?.addListener(_onActiveChanged);
    // «الفحص الشامل» فوقنا يمسك القسم ([DeviceSweep]) — نقف ونعود فور انتهائه (٩ نوفمبر)
    DeviceSweep.holders.addListener(_onSweep);
    // تحديثٌ فوريّ حين يتغيّر أيّ جهازٍ من أيّ شاشة (تعديل/حذف/إضافة/منطقة).
    DeviceEvents.changes.addListener(_onDevicesChanged);
    // ٥ نوفمبر: «خارج شبكتك» مشتركٌ مع المشتركين، ونتائج «فحص عبر VPN» تلوّن حال الأجهزة
    AgentNetPresence.state.addListener(_onPresence);
    VpnNow.version.addListener(_onPresence);
    VpnNow.mode.addListener(_onVpnMode);
    VpnNow.guardSources['devices'] = _guardDevices;
    MergedMode.active.addListener(_onMergedMode);
    MergedMode.focus.addListener(_onMergedFocus);
    unawaited(_refreshVpnRoute());
    _syncVpnAttach();
    // أجهزةٌ بعناوين عامّة أو أقلّ من ثلاثة خاصّة لا تحسم «على شبكتك؟» ⇒ عيّنة المشتركين المشتركة (مخبّأة، ١٫٢ث)
    if (AgentNetPresence.current == NetPresence.unknown) unawaited(DeviceWarmService.onAgentNetwork());
    _initialLoad();
    if (_viewChoice == null) {
      const FlutterSecureStorage().read(key: _kDevView).then((raw) {
        final v = DevicesView.parse(raw);
        if (v != null && mounted && _viewChoice == null) setState(() => _viewChoice = v);
      }).catchError((_) {});
    }
    // نطلب صلاحيّة الإشعارات مرّة واحدة (Android 13+/iOS)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      DeviceAlertsService.instance.requestPermission();
    });
    _startProbeTimer();
  }

  @override
  void dispose() {
    // التسخين خدمةٌ لهذه الشاشة — يتوقّف بخروجها فلا يستنزف الشبكة
    // والمستخدم في مكانٍ آخر.
    DeviceWarmup.instance.stop();
    AgentNetPresence.state.removeListener(_onPresence);
    VpnNow.version.removeListener(_onPresence);
    VpnNow.mode.removeListener(_onVpnMode);
    if (VpnNow.guardSources['devices'] == _guardDevices) VpnNow.guardSources.remove('devices');
    MergedMode.active.removeListener(_onMergedMode);
    MergedMode.focus.removeListener(_onMergedFocus);
    if (_vpnAttached) {
      _vpnAttached = false;
      VpnNow.detach(VpnNowKind.devices);
    }
    WidgetsBinding.instance.removeObserver(this);
    widget.isActive?.removeListener(_onActiveChanged);
    DeviceSweep.holders.removeListener(_onSweep);
    DeviceEvents.changes.removeListener(_onDevicesChanged);
    _probeTimer?.cancel();
    _vitalsTimer?.cancel();
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    _devHScroll.dispose();
    _vitals.dispose();
    super.dispose();
  }

  /// التطبيق ظاهرٌ أمام المستخدم — فحصٌ شامل انتهى والتطبيق بالخلفيّة (إفلاتٌ هناك) لا يعيد حلقة العشرين ثانية بالخلفيّة
  /// (المراجعة الثانية)؛ العودة تعيدها مع جولةٍ فوريّة.
  bool _appVisible = true;

  /// عند background نوقف الـtimer (توفير باتري) — عند resumed نُشغّله + probe فوري
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _appVisible = false;
      _probeTimer?.cancel();
      // ⚠️ والتسخين معه: خدمةٌ صامتة لا معنى لها والتطبيق في الخلفيّة،
      // وتركُها تستنزف الشبكة والبطّاريّة بلا ناظر.
      DeviceWarmup.instance.stop();
    } else if (state == AppLifecycleState.resumed) {
      _appVisible = true;
      // فحصٌ انتهى والتطبيق بالخلفيّة: إفلاته هناك لم يُعِد «وضع VPN» (التطبيق مختفٍ) — العودة تعيده (المراجعة الثالثة)
      _syncVpnAttach();
      _startProbeTimer();
      // probe فوري لتحديث الحالة بعد العودة
      if (_all.isNotEmpty) {
        _probeAll(force: true);
        // يستأنف من حيث وقف — ما سُخِّن لا يُعاد.
        if (_viewChoice != DevicesView.big) DeviceWarmup.instance.start(_mine);
      }
    }
  }

  /// الشاشة حيّة **ومرئيّة** — الشرطان معاً يفتحان حلقة الفحص.
  /// ⚠️ لا نمسح إن كان جدار الأجهزة مفتوحاً فوقنا — راجع [DeviceSweep].
  bool get _mayProbe =>
      _appVisible && (widget.isActive?.value ?? true) && !DeviceSweep.suspended;

  /// الإمساك يُفلَت أحياناً من dispose فاحصٍ يُغلق (والشجرة مقفلة) — الاستئناف بعدها لا داخلها (المراجعة: setState بشجرةٍ مقفلة
  /// في نسخ التطوير كان يترك `_probing` عالقاً).
  void _onSweep() => scheduleMicrotask(() {
        if (mounted) _onActiveChanged();
      });

  void _onActiveChanged() {
    _syncVpnAttach();
    if (_mayProbe) {
      if (AgentNetPresence.current == NetPresence.unknown) unawaited(DeviceWarmService.onAgentNetwork());
      _startProbeTimer();
      // فحص فوري عند العودة — القيم المعروضة قد تكون قديمة بدقائق.
      if (_all.isNotEmpty) _probeAll(force: true);
    } else {
      _probeTimer?.cancel();
    }
  }

  void _startProbeTimer() {
    _probeTimer?.cancel();
    // ⚠️ الحارس هنا لا عند الاستدعاء: `initState` و`didChangeAppLifecycle`
    // و`_onActiveChanged` كلّها تستدعيها، ونسيان الحارس في واحدة يعيد
    // العطل كاملاً.
    if (!_mayProbe) return;
    // ⚠️ المؤقّت وحده بلا `force` — هو صاحب التباطؤ وسببُ وجوده.
    _probeTimer = Timer.periodic(_probeInterval, (_) => _probeAll());
  }

  /// أول تحميل عند فتح الشاشة: قائمة من backend + probe فوري.
  /// الفرق عن _refresh: يظهر spinner كبير في المنتصف (الشاشة فارغة).
  Future<void> _initialLoad() async {
    if (_merged) return _loadMerged(initial: true);
    final gen = ++_loadGen;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // نجلب devices + regions بالتوازي — واحد ما يعطّل الثاني.
      final results = await Future.wait([
        NetworkDevicesApi.list(),
        NetworkDevicesApi.listRegions().catchError((_) => <DeviceRegion>[]),
      ]);
      final rows = results[0] as List<NetworkDevice>;
      final regions = results[1] as List<DeviceRegion>;
      if (!mounted || gen != _loadGen || _merged) return;
      // **مهم**: نعمل reset لـ _lastKnownStatus بلا القيم القديمة من backend.
      // السبب: backend يحمل last_status من ساعات مضت (cache). لو استعملناه
      // كـbaseline، أوّل probe يعطي transitions وهميّة (لو المدير قفل
      // التطبيق ورجع بعد وقت طويل، سيرى spam إشعارات لأشياء قديمة).
      // نمرّرها 'unknown' → checkTransition يتخطّاها → baseline نظيف.
      _lastKnownStatus.clear();
      setState(() {
        _all = rows;
        _regionsById = {for (final r in regions) r.id: r};
        _recomputeRegionCounts();
        _loading = false;
      });
      // 🔥 probe فوري — لا ننتظر 20s للـTimer الأوّل.
      // تسخينٌ صامت في الخلفيّة: يملأ مخزن القراءات ما دام المدير
      // هنا، فيكون فتحُ أيّ جهازٍ فوريّاً. راجع [DeviceWarmup].
      if (_viewChoice != DevicesView.big) DeviceWarmup.instance.start(_all);
      _probeAll(force: true);
      _loadAgentAlerts();
    } catch (e) {
      if (!mounted || gen != _loadGen || _merged) return;
      setState(() {
        _error = humanError(e, fallback: tl('فشل التحميل'));
        _loading = false;
      });
    }
  }

  /// «كل الشركات»: أجهزة شركات الحساب الصالحة (قائمتان معاً، كلٌّ بطلبٍ موجَّه لشركته) ومناطق الشركة المفتوحة. [initial]:
  /// الهيكل مكان القائمة؛ والتحديث يحفظ حال الجهاز المعروف حتى يردّ الفحص. شركةٌ تعذّرت تُسمّى في الشريط ولا تُعدّ «لا أجهزة».
  Future<void> _loadMerged({bool initial = false}) async {
    final gen = ++_loadGen;
    if (initial) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final data = await MergedMode.load();
    // المفتوحة: المالك بمعرّف جلسته كما كان، والموظّف بصفحته الحاليّة («كل الصفحات» — MergedMode.openAdminId)
    final openAdmin = await MergedMode.openAdminId();
    final results = await Future.wait<Object>([
      MergedDevicesApi.load(data.usable, openAdminId: openAdmin),
      NetworkDevicesApi.listRegions().catchError((_) => <DeviceRegion>[]),
    ]);
    if (!mounted || gen != _loadGen || !_merged) return;
    final parts = results[0] as List<MergedDevicesPart>;
    final regions = results[1] as List<DeviceRegion>;
    final oldById = {for (final d in _all) d.id: d};
    final devices = <NetworkDevice>[];
    final companyOf = <int, String>{};
    String? openKey;
    for (final p in parts) {
      if (p.open) openKey = p.company.key;
      for (final d in p.devices ?? const <NetworkDevice>[]) {
        // معرّف الجهاز فريدٌ في قاعدتنا — تكرارٌ بين شركتين لا يُنسب لاثنتين
        if (companyOf.containsKey(d.id)) continue;
        companyOf[d.id] = p.company.key;
        final old = oldById[d.id];
        devices.add(old == null
            ? d
            : d.copyWith(lastStatus: old.lastStatus, lastResponseMs: old.lastResponseMs, lastProbedAt: old.lastProbedAt));
      }
    }
    if (initial) _lastKnownStatus.clear();
    // «القراءات الحسّاسة» لجهاز شركةٍ أخرى تُرفع لخادمها ([VitalsReporter.companyOf])
    VitalsReporter.instance.companyOf = (id) {
      final k = companyOf[id];
      return k == null || k == openKey ? null : k;
    };
    setState(() {
      _parts = parts;
      _companyOf = companyOf;
      _openKey = openKey;
      _all = devices;
      _regionsById = {for (final r in regions) r.id: r};
      _recomputeRegionCounts();
      _loading = false;
      _error = null;
    });
    if (initial) {
      if (_viewChoice != DevicesView.big) DeviceWarmup.instance.start(_mine);
      _loadAgentAlerts();
      unawaited(_probeAll(force: true));
    } else {
      await _probeAll(force: true);
    }
  }

  /// سطر الشريط: ما لم يدخل ولماذا — شركةٌ تعذّرت قائمتها، وشركاتٌ لا تُعرض هنا. شركةٌ مختارة: ما يخصّها وحده.
  String? _mergedNote() {
    final focus = _focusKey;
    if (focus != null) {
      final p = _parts.where((x) => x.company.key == focus).firstOrNull;
      return p != null && p.failed ? (p.error ?? 'merged.failed'.trm(args: [p.company.name])) : null;
    }
    final missing = MergedMode.companies.where((c) => !c.usable).map((c) => c.name).toList();
    final lines = <String>[
      for (final p in _parts)
        if (p.failed) p.error ?? 'merged.failed'.trm(args: [p.company.name]),
      if (missing.isNotEmpty) 'merged.missing'.trm(args: [missing.join(tl('، '))]),
    ];
    return lines.isEmpty ? null : lines.join('\n');
  }

  Widget _mergedStrip() => Padding(
        padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.xs, Sp.lg, 0),
        child: MergedCompanyStrip(
          countOf: (c) => _partFor(c)?.devices?.length,
          total: _all.length,
          problemOf: (c) => _partFor(c)?.failed == true ? 'merged.chip_failed'.trm() : null,
          note: _mergedNote(),
        ),
      );

  /// Refresh يدوي (زر أو pull-to-refresh) + بعد add/delete/region-change.
  ///
  /// 2026-08-18: كان يعمل probe فقط بلا list fetch → أجهزة محذوفة تبقى
  /// ظاهرة، ومُضافة ما تظهر إلا بعد كيل التطبيق. الآن يجلب list جديدة
  /// من backend أوّلاً ثم يعمل probe.
  ///
  /// نحافظ على `lastStatus/lastResponseMs` من الـstate القديم لتفادي
  /// وميض "unknown" أثناء انتظار الـprobe الجديد (~1-2s).
  /// كشف طُرُز الأجهزة التي لا يُطابق طرازها صورةً.
  ///
  /// يُشغَّل بضغطة مطوّلة على زرّ التحديث. مرّةً واحدة تكفي: الطراز
  /// يُكتب في قاعدة البيانات فتظهر الصور بعدها بلا إعادة كشف.
  /// «تحديث الأسماء من الأجهزة»: شاشة مراجعة تقرأ اسم كلّ جهازٍ من الجهاز ([DeviceNamesScreen]) — أجهزة الشركة المفتوحة وحدها
  /// (الكتابة لها)؛ تحديثٌ ⇒ القائمة من الخادم.
  Future<void> _openNames() async {
    if (!Perms.has('devices.manage')) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tl('تحديث الأسماء يحتاج صلاحيّة إدارة الأجهزة')),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => DeviceNamesScreen(devices: List.of(_mine))),
    );
    if (changed == true && mounted) await _refresh();
  }

  Future<void> _detectModels() async {
    if (_detecting) return;
    setState(() => _detecting = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final r = await ModelDetector.run(_mine, isCanceled: () => !mounted);
      if (!mounted) return;
      if (r.updated.isNotEmpty) {
        // نُحدّث القائمة من الخادم: الكشف كتب فيها، والصور تُبنى من
        // الطراز المخزَّن.
        await _refresh();
        if (!mounted) return;
      }
      final parts = <String>[];
      if (r.updated.isNotEmpty) parts.add(tl('كُشف {0} طراز', [r.updated.length]));
      if (r.unmatched.isNotEmpty) {
        // ⚠️ الجزء المهمّ: طراز مكشوف بلا صورة يبقى بشارته، فيظنّ
        // المستخدم أنّ الكشف فشل. نقول له بالضبط أيّ صور ينقصه.
        parts.add(tl('بلا صورة: {0}', [r.unmatched.join(' · ')]));
      }
      messenger.showSnackBar(SnackBar(
        content: Text(parts.isEmpty
            ? tl('لا جديد — كلّ جهاز مكشوف أو غير متّصل')
            : parts.join('  •  ')),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: r.unmatched.isEmpty ? 3 : 8),
      ));
    } finally {
      if (mounted) setState(() => _detecting = false);
    }
  }

  bool _refreshing = false;
  Future<void> _refresh() async {
    if (_refreshing) return; // تكرار الإشارة + الرجوع من التفاصيل لا يُضاعف العمل.
    _refreshing = true;
    if (_merged) {
      _loadAgentAlerts();
      try {
        await _loadMerged();
      } finally {
        _refreshing = false;
      }
      return;
    }
    final gen = _loadGen;
    _loadAgentAlerts();
    try {
      // devices + regions معاً — يضمن ظهور مناطق مُنشأة من شاشة أخرى.
      final results = await Future.wait([
        NetworkDevicesApi.list(),
        NetworkDevicesApi.listRegions().catchError((_) => <DeviceRegion>[]),
      ]);
      final fresh = results[0] as List<NetworkDevice>;
      final regions = results[1] as List<DeviceRegion>;
      if (!mounted || gen != _loadGen || _merged) return;
      // Preserve status حسب id — الأجهزة الموجودة تحتفظ بحالتها القديمة
      // مؤقّتاً، الجديدة تدخل بـstatus من backend (unknown غالباً).
      final oldById = {for (final d in _all) d.id: d};
      final merged = <NetworkDevice>[];
      for (final d in fresh) {
        final old = oldById[d.id];
        if (old != null) {
          merged.add(d.copyWith(
            lastStatus: old.lastStatus,
            lastResponseMs: old.lastResponseMs,
            lastProbedAt: old.lastProbedAt,
          ));
        } else {
          merged.add(d);
        }
      }
      setState(() {
        _all = merged;
        _regionsById = {for (final r in regions) r.id: r};
        _recomputeRegionCounts();
        _error = null;
      });
      await _probeAll(force: true);
    } catch (e) {
      // فشل الـlist fetch لا يوقف الـprobe — الأجهزة القديمة تُفحص كما هي.
      if (_all.isNotEmpty) {
        await _probeAll(force: true);
      } else if (mounted) {
        setState(() => _error = humanError(e, fallback: tl('فشل التحميل')));
      }
    } finally {
      _refreshing = false;
    }
  }

  /// تغيّرت الأجهزة في مكانٍ آخر (تعديل/حذف/إضافة/منطقة) — حدِّث القائمة فوراً.
  void _onDevicesChanged() {
    if (mounted) _refresh();
  }

  /// probe كل الأجهزة بالتوازي (batch) + قارن مع الحالة السابقة + أنشئ alerts.
  ///
  /// **مهم**: نجمع كل الـtransitions أوّلاً، ثمّ نقرّر جماعياً هل نُطلق
  /// alerts أم نتخطّاها. السبب: لو المدير خرج من شبكة الـWiFi (رجع لسيلولار
  /// مثلاً)، **كل** الأجهزة رح تفشل في نفس الجولة — هذا مو "أعطال أجهزة"
  /// بل تغيير شبكة عند الهاتف. نتخطّى الـalerts في هذي الحالة.
  bool _shouldProbeInRound(int deviceId, {required bool force}) =>
      deviceProbeDue(
        force: force,
        consecutiveFailures: _consecutiveFailures[deviceId] ?? 0,
        round: _probeRoundCount,
      );

  /// [force] يتخطّى تباطؤ الفشل ويفحص **كلّ** جهاز.
  ///
  /// 🐛 بلاغ المستخدم ٢٠٢٦-٠٩-٠٤: «الدخول ع الأجهزة يجلب ٣ ويوقف، أخرج
  /// وأرجع للقسم ٣ مرّات حتّى يظهرهم كلّهم».
  ///
  /// والسبب أنّ التباطؤ كان يُطبَّق على **كلّ** استدعاء. وهو مقصودٌ
  /// للمؤقّت وحده (جولة كلّ ٢٠ ثانية بلا ناظر)، بينما دخول التبويب
  /// وسحب التحديث والعودة من الخلفيّة كلّها أفعال **يطلبها المستخدم**
  /// وينتظر جوابها الآن.
  ///
  /// ولماذا كانت ثلاثة بالذات: هاتف المدير غالباً على بيانات الجوّال لا
  /// على شبكة الأجهزة، فتتراكم إخفاقاتها حتّى تبلغ السقف ٦. وشاشة
  /// التبويب داخل `IndexedStack` **لا تُهدَم**، فيبقى `_probeRoundCount`
  /// و`_consecutiveFailures` حيّين طوال عمر التطبيق. فكلّ دخولٍ يفحص من
  /// تقسم دورتُه رقمَ الجولة وحده — أقلّيّةٌ تتبدّل في كلّ مرّة، وثلاث
  /// دخلاتٍ تلزم لتغطية الجميع. وهو بالضبط ما وصفه المستخدم.
  Future<void> _probeAll({bool force = false}) async {
    // «وضع VPN» (٧ نوفمبر): الجولة نفسها — اتّصالاتها وبنكها عبر الـVPN (DeviceNet) كأنّ الموبايل على شبكة الوكيل
    // ⚠️ جولةٌ جارية لا تُسقط طلب المستخدم بل تؤجّله.
    //
    // المؤقّت يطلق كلّ ٢٠ ثانية، فاحتمال أن يدخل المدير التبويب أثناء
    // جولةٍ سارية عالٍ. والحارس القديم كان يبتلع الطلب صامتاً — فيدخل
    // المدير فلا يتحدّث شيء، وهو نصف الشكوى.
    if (_probing) {
      if (force) _forcePending = true;
      return;
    }
    if (_all.isEmpty || !_mayProbe) return;
    // 2026-08-18: setState — الـAppBar refresh icon يعتمد على _probing
    // لتبديل CPI ↔ زرّ. تغيير الـflag بلا setState → الأيقونة تعلق.
    setState(() => _probing = true);
    _probeRoundCount++;
    // الحاسبة: هذه الجولة تفحص وتبلغ بنفسها — مراقبة الخلفيّة ([DeskDeviceWatch]) تسكت بعدها فلا فحصان معاً
    DeskDeviceWatch.screenRound();
    // جولةٌ عبر الـVPN (DeviceNet يمرّرها) — نتائجها لا تقول أين الموبايل
    final vpnRound = VpnNow.devicesMode;
    try {
      // اجمع الـtransitions المُحتملة + التحديثات (بلا setState لكل جهاز).
      // كان: N setState = N × rebuild كامل للـCustomScrollView (dropped frames)
      // الآن: 1 setState بعد كل الـFuture.wait
      final pendingTransitions = <_PendingTransition>[];
      final updates = <int, NetworkDevice>{}; // id → updated device
      // نتائج الجولة تُجمَع هنا وتُرسل **دفعةً واحدة** بعد اكتمالها.
      // كان كلّ جهاز يُرسل طلبه بنفسه = ٢٤٠ طلباً/دقيقة على ٨٠ جهازاً.
      final probed = <({int id, String status, int? responseMs})>[];

      // ── دفقٌ تدريجيّ مخنوق ──────────────────────────────────────
      //
      // 🐛 بلاغ ٢٠٢٦-٠٩-٠٢: «فحص الأجهزة بطيء بالعرض، كأنّه ينتظر
      // جواب جهاز جهاز».
      //
      // والجولة كانت ترسم **مرّةً واحدة بعد اكتمالها كلّها**: ثمانون
      // جهازاً على أربعة وعشرين عاملاً، والمنقطع يستهلك مهلته كاملةً
      // (ثانيتان) — فأربع موجاتٍ = ثماني ثوانٍ من الجمود قبل أن يتحرّك
      // شيء. والحال أنّ أوّل جهازٍ ردّ بعد جزءٍ من الثانية.
      //
      // ⚠️ ولا setState لكلّ جهاز: التعليق أدناه يشرح لماذا (ثمانون
      // إعادة بناء كاملة للقائمة = إطارات ساقطة). الخنق يجمع بينهما —
      // دفعةٌ كلّ ٤٠٠ms، أي رسمتان أو ثلاث في الثانية على الأكثر.
      var pendingFlush = false;
      void flush() {
        if (!mounted || updates.isEmpty) return;
        setState(() {
          for (var i = 0; i < _all.length; i++) {
            final u = updates[_all[i].id];
            if (u != null) _all[i] = u;
          }
        });
      }

      void scheduleFlush() {
        if (pendingFlush) return;
        pendingFlush = true;
        Future.delayed(const Duration(milliseconds: 400), () {
          pendingFlush = false;
          flush();
        });
      }

      // ⚠️ طابور عمّال بسقف، لا `Future.wait` على الكلّ.
      //
      // كان المسح يفتح مقبساً لكلّ جهاز دفعةً — ثمانون معاً على أكبر
      // حساب اليوم. يعمل لأنّ فحص TCP رخيص، لكن لا سقف يمنع حساباً
      // بثلاثمئة جهاز من فتح ثلاثمئة مقبس. السقف نفسه المُختبَر في
      // `bulkScanSubnet`.
      // «كل الشركات»: جهاز شركةٍ أخرى يُفحص مباشرةً من الموبايل — لا عبر ممرّ «وضع VPN» (لشبكة الشركة المفتوحة وحدها، وعنوانٌ
      // خاصٌّ مثله في شبكتها قد يردّ بدله)، وبـ«وضع VPN» لا يُفحص هنا أصلاً (حاله من «الفحص الشامل» لشركته).
      final queue = Queue<NetworkDevice>.from(_all.where(
          (d) => (!vpnRound || _isMine(d)) && _shouldProbeInRound(d.id, force: force)));
      // العناوين الخاصّة وحدها تقرّر «خارج الشبكة» (العامّ يردّ من أيّ مكان) — AgentNetPresence
      var privAttempted = 0;
      var privReached = 0;
      // شركاتٌ أخرى ردّ منها عنوانٌ خاصّ في هذه الجولة (الموبايل على شبكتها)، وعناوينها الخاصّة التي سكتت
      final otherReached = <String>{};
      final otherSilent = <int>{};
      final otherMs = <int>[];
      Future<void> probeWorker() async {
        while (queue.isNotEmpty) {
          final d = queue.removeFirst();
          final mine = _isMine(d);
          final priv = AgentNetPresence.isPrivate(d.ip);
          if (priv && mine) privAttempted++;
          try {
            // الطريقة تتبع البروتوكول: TCP لميكروتك وUBNT، وSNMP على
            // UDP لمنفذ ١٦١، وICMP لمن لا منفذ له. راجع [probeDevice].
            final r = mine
                ? await NetworkDevicesApi.probeDevice(d)
                : await DeviceNet.direct(() => NetworkDevicesApi.probeDevice(d));
            if (!mine) {
              // لا تنبيه محلّيّ ولا حفظ لجهاز شركةٍ أخرى (حاله يحفظه تطبيق شركته، وتنبيهه من خادمها). وصمتُ عنوانٍ خاصّ
              // «غير معروف» ما لم يردّ عنوانٌ خاصٌّ آخر من شركته: صمتها كلّها يعني أنّ الموبايل ليس على شبكتها، لا أنّ
              // أجهزتها طافية (المالك ٥ نوفمبر: الجهاز لم يطفِ، موبايلك هو البعيد).
              final on = r.status == 'online';
              _consecutiveFailures[d.id] = on ? 0 : (_consecutiveFailures[d.id] ?? 0) + 1;
              final key = _companyOf[d.id];
              if (on && priv && key != null) otherReached.add(key);
              if (on && r.responseMs != null) otherMs.add(r.responseMs!);
              final status = !on && priv ? 'unknown' : r.status;
              if (status == 'unknown') otherSilent.add(d.id);
              updates[d.id] = d.withLive(status: status, ms: on ? r.responseMs : null).copyWith(lastProbedAt: DateTime.now());
              scheduleFlush();
              continue;
            }
            final oldStatus = _lastKnownStatus[d.id] ?? 'unknown';
            final newStatus = r.status;
            if (newStatus == 'online' && priv) privReached++;

            if (oldStatus != newStatus && oldStatus != 'unknown') {
              pendingTransitions.add(_PendingTransition(
                device: d,
                oldStatus: oldStatus,
                newStatus: newStatus,
              ));
            }
            _lastKnownStatus[d.id] = newStatus;
            // تحديث backoff counter
            if (newStatus == 'offline') {
              _consecutiveFailures[d.id] = (_consecutiveFailures[d.id] ?? 0) + 1;
            } else {
              _consecutiveFailures[d.id] = 0;
            }

            probed.add((id: d.id, status: newStatus, responseMs: r.responseMs));

            updates[d.id] = d.copyWith(
              lastProbedAt: DateTime.now(),
              lastStatus: newStatus,
              lastResponseMs: r.responseMs,
            );
            scheduleFlush();
          } catch (_) {
            // فشل probe لجهاز واحد ما يوقف الباقي
          }
        }
      }

      await Future.wait(List.generate(
        queue.length < _probeConcurrency ? queue.length : _probeConcurrency,
        (_) => probeWorker(),
      ));

      // طلب واحد لكلّ الجولة. fire-and-forget مقصود: الفحص المحلّيّ
      // انتهى وحالة الشاشة تُحدَّث من `updates` أدناه بلا انتظار الخادم.
      if (probed.isNotEmpty) {
        // على الحاسبة ومصدرها مفتوحٌ بالخادم ([DeskDeviceWatch.deskSource]): الجولة تُبلَّغ بعلامة الحاسبة كمراقبة الخلفيّة — مصدرٌ
        // واحد للجهاز الواحد (لكلّ مصدرٍ ما يصله من مكانه). بـ«وضع VPN» الجولة عبر النفق لا من مكان الحاسبة ⇒ كما كانت. والهاتف كما كان حرفاً.
        final mark = !vpnRound && DeskDeviceWatch.deskSource ? DeskDeviceWatch.clientMark : null;
        unawaited(NetworkDevicesApi.postProbeResults(probed, client: mark)
            .catchError((_) => 0)
            .then((_) => _afterRoundSaved()));
      }

      // شركةٌ أخرى ردّ منها عنوانٌ خاصّ ⇒ الموبايل على شبكتها، فمن سكت من عناوينها «مفصول» فعلاً
      for (final id in otherSilent) {
        final u = updates[id];
        if (u != null && otherReached.contains(_companyOf[id])) updates[id] = u.withLive(status: 'offline').copyWith(lastProbedAt: u.lastProbedAt);
      }

      // «كل الشركات» (٢١ ديسمبر): جولة شركةٍ أخرى ردّ منها عنوانٌ خاصّ (الموبايل على شبكتها) تُبلَّغ خادمها موجَّهةً كجولة المفتوحة
      // (companyRoutingAllow network-probe-results) — فيعرف محرّك تنبيهاتها أنّ تطبيقك يقيس ويقرّر «انقطع/عاد» منها ويحفظ نسبة تشغيل
      // أجهزتها. شركةٌ لم يردّ منها شيء ⇒ لا بلاغ لها (صمتها «غير معروف» لا «طافٍ»)، وجولة «وضع VPN» لا تفحص أجهزتها أصلاً.
      if (_merged && otherReached.isNotEmpty) {
        final byCo = <String, List<({int id, String status, int? responseMs})>>{};
        for (final e in updates.entries) {
          final key = _companyOf[e.key];
          if (key == null || key == _openKey || !otherReached.contains(key)) continue;
          final s = e.value.lastStatus;
          if (s != 'online' && s != 'offline') continue;
          byCo.putIfAbsent(key, () => []).add((id: e.key, status: s, responseMs: s == 'online' ? e.value.lastResponseMs : null));
        }
        for (final e in byCo.entries) {
          final mark = !vpnRound && DeskDeviceWatch.deskSourceFor(e.key) ? DeskDeviceWatch.clientMark : null;
          unawaited(CompanyRoute.run(e.key, () => NetworkDevicesApi.postProbeResults(e.value, client: mark)).catchError((_) => 0));
        }
      }

      // رسمةٌ ختاميّة: تضمن وصول ما جاء بعد آخر خنق.
      flush();

      // وسيط الجولة — «بطيء» نسبيّ (ضعف الوسيط) لا عتبةٌ ثابتة: الجولة تفحص العشرات معاً فيحمل كلّ رقمٍ إزاحة ازدحامٍ مشتركة.
      final lat = [...probed.map((p) => p.responseMs).whereType<int>(), ...otherMs]..sort();
      if (lat.isNotEmpty) _roundMedianMs = lat[lat.length ~/ 2];
      // ٥ نوفمبر: جولةٌ جزئيّة (المؤقّت يخفّف الفاشل) لا تمسح «خارج الشبكة» — كانت تُخفي الهنت بعد ٢٠ث.
      // بـ«وضع VPN» الردود عبر النفق لا تقول أين الموبايل — الحارس وحده (مباشرٌ) يقرّر «رجعت لشبكتك».
      if (!vpnRound) {
        AgentNetPresence.report(attempted: privAttempted, reached: privReached);
        _offNetwork = AgentNetPresence.isOff;
      }

      // كشف تغيير شبكة الهاتف (بدل مشكلة الأجهزة):
      // - "خروج من الشبكة": ≥70% من الأجهزة راحت offline في جولة واحدة → suppress
      // - "عودة للشبكة": ≥70% من الأجهزة رجعت online في جولة واحدة → suppress
      final totalDevices = _mine.length;
      final offlineTransitions =
          pendingTransitions.where((t) => t.newStatus == 'offline').length;
      final onlineTransitions =
          pendingTransitions.where((t) => t.newStatus == 'online').length;
      final threshold = (totalDevices * 0.7).ceil();

      final phoneLeftNetwork =
          offlineTransitions >= threshold && offlineTransitions > 1;
      final phoneRejoinedNetwork =
          onlineTransitions >= threshold && onlineTransitions > 1;

      if (phoneLeftNetwork || phoneRejoinedNetwork) {
        // suppress — تغيير شبكة عند الهاتف، مو أعطال حقيقيّة
        return;
      }

      // «تنبيهات أجهزتي» من الخادم مفعّلة لهذه الشركة ⇒ هو يقول الانطفاء (مؤكَّداً ومجمَّعاً، ولكلّ هواتف الحساب) — لا تنبيهٌ ثانٍ من هنا
      if (!AgentAlertsApi.shouldFireLocalAlerts()) return;
      // أطلق alerts للـtransitions المتبقّية
      for (final t in pendingTransitions) {
        await DeviceAlertsService.instance.checkTransition(
          deviceId: t.device.id,
          deviceName: t.device.name,
          deviceIp: t.device.ip,
          oldStatus: t.oldStatus,
          newStatus: t.newStatus,
        );
      }
    } finally {
      if (mounted) setState(() => _probing = false);
      // طلبٌ وصل أثناء الجولة — يُنفَّذ الآن بدل أن يضيع.
      if (_forcePending && mounted) {
        _forcePending = false;
        unawaited(_probeAll(force: true));
      }
    }
  }

  Future<void> _openForm({NetworkDevice? existing}) async {
    final result = await showAppSheet<NetworkDevice>(
      barrierColor: AppColors.scrim,
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => NetworkDeviceFormSheet(existing: existing),
    );
    // 2026-08-18: نستعمل _refresh (يجلب list + يحافظ على status) بدل
    // _initialLoad الذي يعرض spinner كامل ويمسح القائمة مؤقّتاً — تجربة
    // مزعجة بعد إضافة/تعديل جهاز واحد.
    if (result != null && mounted) {
      // الشيت فحص الجهاز بعد حفظه (١ نوفمبر) — حالته تظهر فوراً ويحفظها `_refresh` بدل انتظار الجولة.
      if (result.lastProbedAt != null) {
        final i = _all.indexWhere((x) => x.id == result.id);
        setState(() {
          if (i >= 0) {
            _all[i] = result;
          } else {
            _all = [..._all, result];
          }
        });
      }
      _refresh();
    }
  }

  Future<void> _openDetails(NetworkDevice d) async {
    if (!_isMine(d)) return _openOtherDevice(d);
    // ٧ نوفمبر (المالك: «بمجرد نقر الوكيل ع وضع vpn كل الفحصوات تمر من vpn»): صفحة الجهاز الحيّة نفسها بكلّ بروتوكولاتها —
    // بـ«وضع VPN» تتّصل به عبر ممرّ الخادم (DeviceNet) كما على شبكته.
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => NetworkDeviceDetailsScreen(device: d)),
    );
    // إذا المستخدم عدّل/حذف الجهاز → إعادة تحميل list + probe
    // وإلا → probe فوري (details شافت حالة جديدة، القائمة لازم تتزامن)
    if (changed == true) {
      _refresh();
    } else {
      // ⚠️ كان هنا `_consecutiveFailures.clear()` — التفافٌ موضعيّ على
      // العطل نفسه الذي بلّغ عنه المستخدم لاحقاً في التبويب كلّه. وهو
      // يعمل لكنّه يمحو تباطؤ **كلّ** الأجهزة، فتُقصَف المنقطعة ستّ
      // جولاتٍ كاملة قبل أن يستقرّ التباطؤ من جديد.
      //
      // و`force` يفعل المقصود بلا هدم: جولةٌ شاملةٌ واحدة، والتباطؤ
      // يبقى محفوظاً لما بعدها.
      _probeAll(force: true);
    }
  }

  /// «كل الشركات»: جهاز شركةٍ غير المفتوحة — ورقةٌ بحاله وعنوانه وشركته. صفحته الحيّة وتعديله من شركته (الخادم لا يوجّه كلمات
  /// سرّ الأجهزة لغيرها)، والتبديل إليها من الورقة نفسها.
  Future<void> _openOtherDevice(NetworkDevice d) async {
    final c = MergedMode.companyOf(_companyOf[d.id]);
    final shown = _overlay ? _shown(d) : d;
    final go = await showAppSheet<bool>(
      context: context,
      barrierColor: AppColors.scrim,
      backgroundColor: AppColors.surface,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.lg, Sp.lg, Sp.md),
          child: Column(
            key: const ValueKey('merged-device-sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                DeviceImage(brand: d.brand, model: d.model, size: 52),
                const SizedBox(width: Sp.md),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.cardTitleBold()),
                    const SizedBox(height: 3),
                    DeviceIpLink(d.ip, title: d.name, logins: DeviceWebSavedLogins.ofDevice(d), style: AppType.muted()),
                  ]),
                ),
                const SizedBox(width: Sp.sm),
                _statusPill(shown),
              ]),
              if (c != null) ...[
                const SizedBox(height: Sp.md),
                CompanyTag(companyKey: c.key, fontSize: 13),
              ],
              const SizedBox(height: Sp.sm),
              Text(
                mergedWord(tl('صفحته الحيّة وتعديله من «{0}» — افتحها لتديره', [c?.name ?? tl('شركته')]),
                    tl('صفحته الحيّة وتعديله من «{0}» — انتقل إليها من «صفحاتي» لتديره', [c?.name ?? tl('صفحته')])),
                style: AppType.body(color: AppColors.textMid).copyWith(fontSize: 12.5, height: 1.5),
              ),
              const SizedBox(height: Sp.md),
              FilledButton.icon(
                key: const ValueKey('merged-device-open-company'),
                onPressed: () => Navigator.pop(ctx, true),
                icon: const Icon(LucideIcons.arrowLeftRight300, size: 18),
                label: Text(mergedWord(tl('فتح «{0}»', [c?.name ?? tl('شركته')]), tl('انتقل إلى «{0}»', [c?.name ?? tl('صفحته')]))),
              ),
            ],
          ),
        ),
      ),
    );
    if (go != true || !mounted) return;
    // الموظّف («كل الصفحات»): «صفحاتي» تنقله إلى صفحة الجهاز بصفّه هناك — المالك كما كان («تبديل الشركة»)
    if (MergedMode.employeeSession && c != null) {
      await switchToMergedCompany(context, c);
    } else {
      await showCompanySwitchSheet(context);
    }
  }

  /// «تنبيهات أجهزتي» من الخادم (server/agentAlerts.js — ٤ نوفمبر): مفتوحةٌ لهذه الشركة ⇒ زرّ التنبيهات يفتحها وعدّاده الطافية الآن،
  /// وتنبيه الموبايل المحلّيّ يسكت ([AgentAlertsApi.shouldFireLocalAlerts]) — الخادم يقول الانطفاء نفسه مؤكَّداً ومجمَّعاً.
  Future<void> _loadAgentAlerts() async {
    final st = await AgentAlertsApi.status();
    if (!mounted) return;
    if (st != null) setState(() => _agentAlerts = st);
    await AgentAlertsApi.vitalsStatus();
    if (mounted) _syncVitalsTimer();
    if (mounted && _merged) unawaited(_loadOtherAlerts());
  }

  /// «كل الشركات»: حال «تنبيهات أجهزتي» و«القراءات الحسّاسة» لكلّ شركةٍ غير المفتوحة لها أجهزةٌ هنا — موجَّهاً لكلٍّ
  /// (companyRoutingAllow agent-alerts-status/network-vitals-settings). تعذّر شركةٍ يُبقي آخر حالٍ عُرف لها.
  Future<void> _loadOtherAlerts() async {
    final keys = <String>{for (final k in _companyOf.values) if (k != _openKey) k};
    final gen = _loadGen;
    final got = <String, AgentAlertsStatus>{};
    await Future.wait([
      for (final k in keys) ...[
        AgentAlertsApi.status(companyKey: k).then((s) {
          if (s != null) got[k] = s;
        }),
        AgentAlertsApi.vitalsStatus(companyKey: k).then((v) {
          if (v != null) VitalsReporter.instance.companyVitals(k, v);
        }),
      ],
    ]);
    if (!mounted || gen != _loadGen || !_merged) return;
    setState(() => _agentAlertsBy = Map.of(_agentAlertsBy)
      ..removeWhere((k, _) => !keys.contains(k))
      ..addAll(got));
  }

  /// كم جهازاً طافياً الآن بالخادم لشركةٍ أخرى (تنبيهاتها مفتوحة) — للعدّاد ولورقة الاختيار.
  int _otherDown(AgentAlertsStatus s) => s.available && s.canUse ? s.down.length : 0;

  /// الجولة وصلت الخادم ⇒ حاله تغيّرت بها، فعدّاد الصفّارة («الطافية الآن») يُحدَّث معها (١١ نوفمبر — المالك: «تنبيهات الاجهزه
  /// كذلك غير دقيقه»: كان يُجلب عند فتح القسم وحده فيبقى على رقمٍ قديم والقائمة كلّها متّصلة). ما دام فيه طافٍ أو ما لم يُفحص: مع
  /// كلّ جولة حتى يُحسم؛ وإلّا كلّ ثالث جولة (دقيقة) ليُرى ما طفى.
  int _roundsSinceAlerts = 0;
  void _afterRoundSaved() {
    final st = _agentAlerts;
    if (!mounted) return;
    final mineOn = st != null && st.available && st.canUse;
    // «كل الشركات»: شركاتٌ أخرى تنبيهاتها من خادمها ⇒ تُحدَّث بالإيقاع نفسه
    final others = _merged && _agentAlertsBy.values.any((s) => s.available && s.canUse);
    if (!mineOn && !others) return;
    _roundsSinceAlerts++;
    final open = (mineOn && (st.down.isNotEmpty || st.downStale.isNotEmpty)) ||
        (others && _agentAlertsBy.values.any((s) => s.down.isNotEmpty || s.downStale.isNotEmpty));
    if (!open && _roundsSinceAlerts < 3) return;
    _roundsSinceAlerts = 0;
    if (mineOn) {
      unawaited(AgentAlertsApi.status().then((v) {
        if (mounted && v != null) setState(() => _agentAlerts = v);
      }));
    }
    if (others) unawaited(_loadOtherAlerts());
  }

  /// «القراءات الحسّاسة» مفتوحةٌ لهذه الشركة ⇒ إعادة قراءة الأجهزة كلّ ١٠ د ما دام القسم ظاهراً ([DeviceWarmup.refresh] — خفيفةٌ واحداً
  /// بعد واحد) فتصل قراءاتها للخادم ([VitalsReporter])؛ وإلّا لا مؤقّت.
  Timer? _vitalsTimer;
  void _syncVitalsTimer() {
    final v = AgentAlertsApi.vitalsCached;
    final on = v != null && v.available && v.settings.enabled;
    if (on && _vitalsTimer == null) {
      _vitalsTimer = Timer.periodic(const Duration(minutes: 10), (_) {
        if (mounted && _mayProbe && _all.isNotEmpty) DeviceWarmup.instance.refresh(_all);
      });
    } else if (!on) {
      _vitalsTimer?.cancel();
      _vitalsTimer = null;
    }
  }

  Future<void> _openAlerts() async {
    // «كل الشركات»: شركاتٌ أخرى تنبيهاتها من خادمها ⇒ ورقةٌ تختار أيّها (المفتوحة أوّلاً) — '' = المفتوحة كما كانت
    if (_merged && _agentAlertsBy.values.any((s) => s.available)) {
      final pick = await _pickAlertsCompany();
      if (!mounted || pick == null) return;
      if (pick.isNotEmpty) {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => AgentAlertsScreen(companyKey: pick)));
        if (mounted) _loadAgentAlerts();
        return;
      }
    }
    if (_agentAlerts?.available == true) {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AgentAlertsScreen()));
      if (mounted) _loadAgentAlerts();
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const DeviceAlertsScreen()),
    );
  }

  /// «تنبيهات أجهزتي» لأيّ شركة (٢١ ديسمبر): المفتوحة أوّلاً ثمّ كلّ شركةٍ تنبيهاتها من خادمها، بلونها واسمها وعدد الطافي الآن.
  /// ⇒ '' للمفتوحة، ومفتاحٌ لغيرها، وnull إن أُغلقت الورقة.
  Future<String?> _pickAlertsCompany() {
    final mine = _agentAlerts;
    final mineCount = mine != null && mine.available && mine.canUse ? mine.down.length : DeviceAlertsService.instance.unreadCount.value;
    final rows = <(String, String?, int)>[
      ('', _openKey, mineCount),
      for (final e in _agentAlertsBy.entries)
        if (e.value.available) (e.key, e.key, _otherDown(e.value)),
    ];
    Widget badge(int n) => Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: 2),
          decoration: BoxDecoration(
            color: n > 0 ? AppColors.dangerSoftBg : AppColors.bg,
            borderRadius: BorderRadius.circular(R.pill),
          ),
          child: Text(iso('$n'), style: AppType.bodyStrong(color: n > 0 ? AppColors.error : AppColors.textMid)),
        );
    return showAppSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (ctx) => DesignSheet(
        header: SheetHeaderBar(
          icon: LucideIcons.siren300,
          title: tl('تنبيهات أجهزتي'),
          subtitle: tl('حسب الشركة'),
          onClose: () => Navigator.of(ctx).pop(),
        ),
        body: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (pick, key, n) in rows)
              Material(
                type: MaterialType.transparency,
                child: ListTile(
                  key: ValueKey('aa-pick-${pick.isEmpty ? 'open' : pick}'),
                  contentPadding: EdgeInsets.zero,
                  title: key != null
                      ? CompanyTag(companyKey: key, fontSize: 14)
                      : Text(_openName().isNotEmpty ? _openName() : mergedWord(tl('شركته'), tl('صفحته')),
                          style: AppType.bodyStrong(color: AppColors.textHi)),
                  trailing: badge(n),
                  onTap: () => Navigator.of(ctx).pop(pick),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// شاشة المناطق — تُرجع bool يشير إن حصلت تعديلات. لو نعم نُعيد
  /// تحميل قائمة الأجهزة (region_id قد تغيّرت على بعضها بسبب delete=null).
  Future<void> _openRegions() async {
    if (!Perms.has('devices.manage')) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tl('إدارة المناطق تحتاج صلاحيّة إدارة الأجهزة')),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const RegionsScreen()),
    );
    if (changed == true && mounted) {
      await _refresh();
    }
  }

  /// شاشة Bulk scan — يرجع bool لو أُضيف أي جهاز.
  /// نمرّر IPs الحاليّة عشان الـscanner يميّز المكرّرات ("مضاف مسبقاً").
  Future<void> _pickSort() async {
    final r = await showDeviceSortSheet(
      context,
      field: _sortField,
      dir: _sortDir,
    );
    if (r == null || !mounted) return;
    setState(() {
      _sortField = r.field;
      _sortDir = r.dir;
    });
  }

  /// «شبكة الألياف»: أولتات الحساب (VSOL/BDCOM) بصناديقها ومشتركيها وأعطالها. بلا أولت ⇒ يقول كيف يبدأ.
  Future<void> _openFiber() async {
    if (!Perms.has('devices.monitor')) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tl('شبكة الألياف تحتاج صلاحيّة مراقبة الأجهزة')),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    final olts = [
      for (final d in _all)
        if (OltProfile.fromDevice(d).opensOltPanel) d,
    ];
    if (olts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tl('شبكة الألياف تعمل على أولت VSOL أو BDCOM — أضفه من «إضافة جهاز» بالـSNMP أوّلاً')),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    await openFiberHome(context, olts);
  }

  /// «عرض البرج» (المالك ٢٧ أكتوبر) — كلّ منطقةٍ برج. ١١ نوفمبر: «النظرة ع البرج رح تصير ٤ ابراج القسم ينتقل بينهم» +
  /// «الترابط» ⇒ يفتح «أبراجي» ([TowersScreen]): شريطٌ يتنقّل بين الأبراج والترابط. المنطقة المصفّاة تُفتح مباشرةً.
  Future<void> _openTower() async {
    if (_mine.isEmpty) return;
    final id = _regionFilter;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => TowersScreen(
        devices: _mine,
        regions: _regionsById.values.toList(),
        openRegionId: id == null ? null : (id == _kNoRegion ? 0 : id),
      ),
    ));
  }

  /// «تشابك التردّدات» (٢٠ ديسمبر، المرحلة الأولى) — كـ«عرض البرج»: أجهزة الصفحة المفتوحة. قراءةٌ فقط؛ الشاشة تقرأ ما
  /// لم يُقرأ راديوه بمجدول القسم نفسه.
  void _openSpectrum() {
    if (_mine.isEmpty) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SpectrumScreen(
        devices: List<NetworkDevice>.of(_mine),
        regions: _regionsById.values.toList(),
        onOpenDevice: _openDetails,
      ),
    ));
  }

  Future<void> _openBulkScan() async {
    final existingIps = _mine.map((d) => d.ip).toSet();
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => BulkScanScreen(existingIps: existingIps),
      ),
    );
    if (added == true && mounted) {
      await _refresh();
    }
  }

  /// اختبار تجريبي — يطلق alert فوري (بدون انتظار probe حقيقي).
  /// يُستدعى بـlong-press على البيل. مفيد لتأكيد إن الإشعارات مسموحة والقناة تعمل.
  /// 2026-08-18: bypassDedup=true — الاختبارات المتكرّرة كانت تُفلتَر بصمت.
  Future<void> _testAlert() async {
    HapticFeedback.mediumImpact();
    final sample = _all.isNotEmpty ? _all.first : null;
    await DeviceAlertsService.instance.checkTransition(
      deviceId: sample?.id ?? 0,
      deviceName: sample?.name ?? tl('جهاز تجريبي'),
      deviceIp: sample?.ip ?? '192.168.1.1',
      oldStatus: 'online',
      newStatus: 'offline',
      bypassDedup: true,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tl('تمّ إطلاق إشعار تجريبي — تحقّق من شريط الإشعارات')),
      duration: const Duration(seconds: 3),
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.brand,
    ));
  }

  /// عنصر قائمةٍ منسدلة بأيقونةٍ ونصّ — شكلٌ واحد لكلّ العناصر.
  /// عنوان مجموعةٍ في «المزيد» — رماديٌّ صغير غير قابلٍ للنقر.
  PopupMenuItem<String> _menuHeader(String label) => PopupMenuItem<String>(
        enabled: false,
        height: 28,
        child: Text(label, style: AppType.label(color: AppColors.textLow)),
      );

  PopupMenuItem<String> _menuItem(String value, IconData icon, String label) {
    return PopupMenuItem<String>(
      value: value,
      child: Row(
        children: [
          Icon(icon, size: 16, color: AppColors.textMid),
          const SizedBox(width: 10),
          // ⚠️ `Expanded` لا نصٌّ عارٍ: «الترتيب · اسم الحقل» قد يطول،
          //    وصفٌّ فيه نصٌّ بلا مرونة يفيض ويُرسم شريطاً أصفر.
          Expanded(
            child: Text(label,
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }

  /// «عرض قائمة» / «عرض بطاقات كبيرة» في «المزيد» — المختار بلون العلامة وعلامة ✓ (كقائمة زرّ «نوع العرض» على الحاسبة).
  PopupMenuItem<String> _viewMenuItem(DevicesView v) {
    final on = v == _view;
    return PopupMenuItem<String>(
      key: ValueKey('devices-view-${v.key}'),
      value: 'view:${v.key}',
      child: Row(
        children: [
          Icon(v.iconFor(desk: false), size: 16, color: on ? AppColors.brand : AppColors.textMid),
          const SizedBox(width: 10),
          Expanded(
            child: Text(tl('عرض {0}', [v.labelFor(desk: false)]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: on ? AppType.bodyBold(color: AppColors.brand) : null),
          ),
          if (on) Icon(LucideIcons.check300, size: 16, color: AppColors.brand),
        ],
      ),
    );
  }

  /// المرشّحات الثلاثة قيمةً واحدة — لشريط التوزيع وورقة «فلاتر». الحقول نفسها باقية كما كانت (عرض البرج ومسح الفلتر
  /// من الحالة الفارغة يقرأانها).
  DevicesFilter get _filter =>
      DevicesFilter(status: _statusFilter, type: _typeFilter, region: _regionFilter);

  void _setFilter(DevicesFilter f) {
    if (!mounted || f == _filter) return;
    setState(() {
      _statusFilter = f.status;
      _typeFilter = f.type;
      _regionFilter = f.region;
    });
  }

  /// ما يُعرض وتوزيعه بمرورٍ واحد على الأجهزة — الأعداد ضمن المرشّحات الأخرى والبحث (راجع [DevicesFacets]). اسم
  /// المنطقة جزءٌ من كومة البحث: المنطقة تُعرَض على كلّ كرت، والبحث الذي لا يجد ما تراه العين يبدو مكسوراً.
  DevicesFacets _facetsFor(DevicesFilter f) => DevicesFacets.compute(
        _allShown,
        f,
        query: _search,
        regionName: (d) => d.regionId == null ? '' : (_regionsById[d.regionId!]?.name ?? ''),
      );

  /// المعروض مرتّباً باختيار المستخدم.
  List<NetworkDevice> _sortedShown(DevicesFacets facets) {
    final result = facets.shown;
    // 2026-08-18: كان ترتيباً ثابتاً بالـIP تصاعديّاً. صار قابلاً
    // للاختيار (٢٠٢٦-٠٩-٠٢) بنفس وحدة «نظرة عامّة» — شاشتان تعرضان
    // الأجهزة نفسها يجب ألّا ترتّباها بمنطقين.
    // ٢٠ ديسمبر: الفرز بقياسات السكتر يحتاج آخر قراءةٍ مخزَّنة لكلّ جهاز.
    final metrics = _sortField.needsMetrics
        ? {for (final d in result) d.id: _rowMetricsOf(d.id)}
        : null;
    result.sort((a, b) =>
        compareDevices(a, b, _sortField, _sortDir, metrics: metrics));
    return result;
  }

  /// قراءات صفّ جهازٍ من الكاش (آخر فحصٍ ضمن مهلة الصفوف) — للفرز.
  DeviceRowMetrics _rowMetricsOf(int id) {
    final r = DeviceStatsCache.instance.listDetailOf(id, kDeviceRowReadingTtl);
    final d = r?.detail;
    return DeviceRowMetrics.of(d is DeviceDetail ? d : null);
  }

  List<NetworkDevice> get _filtered => _sortedShown(_facetsFor(_filter));

  /// عدد الأجهزة لكلّ منطقة (كلّها، بلا مرشّحات) — يُحسَب **مرّةً عند تغيّر البيانات**، لمنتقي «عرض البرج».
  ///
  /// 🐛 كان يُحسَب في كلّ بناء: صفّ المناطق يُعاد بناؤه مع كلّ ضغطة
  /// مفتاح في البحث ومع كلّ نبضة فحص، وكلّ شريحةٍ تمسح قائمة الأجهزة
  /// كاملة. أربعون منطقة × ألفا جهاز = ثمانون ألف فحصٍ في الإطار
  /// الواحد — تلعثمٌ مرئيّ على كلّ حرفٍ يُكتب. (أعداد الشريط والورقة
  /// اليوم من [DevicesFacets]: مرورٌ واحد لكلّ بناء، لا مسحٌ لكلّ شريحة.)
  Map<int?, int> _regionCounts = const {};

  void _recomputeRegionCounts() {
    final m = <int?, int>{};
    for (final d in _mine) {
      m[d.regionId] = (m[d.regionId] ?? 0) + 1;
    }
    _regionCounts = m;
  }

  int _countByRegion(int? regionId) =>
      _regionCounts[regionId == _kNoRegion ? null : regionId] ?? 0;

  Color _statusColor(String status) => switch (status) {
        'online' => AppColors.success,
        'offline' => AppColors.error,
        _ => AppColors.textLow,
      };

  @override
  Widget build(BuildContext context) {
    // ⚡ مرّة واحدة للإطار (تدقيق أداء 2026-08-31).
    //
    // `_filtered` جالبٌ يُرشّح ثمّ **يفرز** القائمة كلّها، ومقارنُه
    // يشقّ العنوانين ويُجري أربع `int.tryParse` لكلّ طرف. وكان
    // يُستدعى داخل `itemBuilder` — أي فرزةٌ كاملة لكلّ صفّ مرسوم،
    // فقائمةٌ من 40 جهازاً تُفرَز 40 مرّة في الإطار الواحد.
    // والتوزيع (أعداد الشريط) من المرور نفسه — لا مسحٌ للقائمة لكلّ شريحة.
    final facets = _facetsFor(_filter);
    final devices = _sortedShown(facets);
    // Selection mode → AppBar تعرض عدد المحدَّد + أزرار bulk actions
    // بدل الـtitle العادي. زرّ الـback (Android) يخرج من selection بدل الخروج من الشاشة.
    if (_selectionMode) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _exitSelection();
        },
        child: _buildSelectionScaffold(facets, devices),
      );
    }
    // ٢٠ أكتوبر (طلب المالك): لا AppBar — رأس التبويب الموحّد كباقي التبويبات:
    // «الأجهزة» يميناً، وأزرار الأعلى المشتركة (المساعد · الجرس · الترس)
    // يساراً بمكانها من كلّ تبويب ([TabHeader]).
    //
    // وأدوات القائمة التي كان الشريط يحملها (تنبيهات الأجهزة · التحديث ·
    // المزيد · الإضافة) نزلت جنب البحث في سطرٍ **مثبَّت** ([_toolsBar]): تبقى
    // ظاهرةً مع التمرير كما كانت، والعنوان وحده يمرّ مع القائمة — فالمساحة
    // الثابتة أعلى الشاشة كما كانت تقريباً (سطرٌ مكان الشريط).
    //
    // ⚠️ والسطر نفسه يظهر أثناء التحميل والخطأ (بلا تمرير): «تحديث» هو طريق
    // إعادة المحاولة الوحيد بعد فشل التحميل، و«+» يضيف أوّل جهاز.
    final header = Padding(
      padding: EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, 0),
      child: TabHeader(title: tl('الأجهزة'), help: HelpSection.devices),
    );
    return Scaffold(
      backgroundColor: AppColors.bg,
      // ٥ نوفمبر (المالك: «… وكذلك الاجهزة»): لا يردّ أيّ جهاز ⇒ «أنت خارج شبكتك — تفحص أجهزتك عبر الـVPN؟» (أو الفحص/نتيجته)
      // — يطفو فوق شريط التنقّل (Stack): لا bottomNavigationBar هنا، فهو يُزيل حشوة الجسم السفلى فتختفي آخر الأجهزة تحت الشريط
      body: Stack(children: [
        Positioned.fill(
          child: SafeArea(
        bottom: false,
        child: _loading || _error != null
            ? Column(
                children: [
                  header,
                  _toolsBar(),
                  Expanded(
                    child: _loading
                        ? const SkeletonDeviceList()
                        : Center(
                            child: Text(_error!,
                                style: TextStyle(color: AppColors.textMid))),
                  ),
                ],
              )
            : RefreshIndicator(
                onRefresh: _refresh,
                child: DeskHScrollInput(
                  scroll: _devHScroll,
                  child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(child: header),
                    // البحث والأدوات — مثبَّتان أعلى القائمة (مكان الشريط).
                    PinnedHeaderSliver(child: _toolsBar()),
                    // «كل الشركات»: الشركات بعدد أجهزة كلٍّ منها — اضغط شركة لعرض أجهزتها وحدها
                    if (_merged && _parts.isNotEmpty) SliverToBoxAdapter(child: _mergedStrip()),
                    // «فلاتر» + التوزيع في شريطٍ رفيعٍ واحد — كانت بلاطات الإجمالي/المتّصل/المفصول وصفّا الأنواع
                    // والمناطق، نحو ثلث شاشة الهاتف قبل أوّل جهاز (المالك ١ نوفمبر). وحسابٌ بلا أجهزة لا شريط له:
                    // «الكلّ ٠ · متّصل ٠ · مفصول ٠» فوق «لا توجد أجهزة» ضجيجٌ لا معلومة.
                    // ١٥ ديسمبر (التصميم الثالث — المالك: «الثالث حلو، ابدي بيه»): يتقدّم القائمة كارت «الشبكة الآن» (فيه مرشّحا
                    // الحالة و«تصفية» والمرشّحات الفعّالة بـ✕) — ثمّ «نعم نطبقهم»: الكارت نفسه في «بطاقات كبيرة» وعلى الحاسبة
                    // (سطران على العريضة). الشريط بقي لوضع التحديد وحده.
                    if (_all.isNotEmpty) SliverToBoxAdapter(child: _healthCard()),
                    if (_offNet && !VpnNow.devicesMode && _view == DevicesView.big)
                      const SliverPadding(
                        padding: EdgeInsets.symmetric(horizontal: Sp.md),
                        sliver: SliverToBoxAdapter(child: _OffNetworkBanner()),
                      ),
                    // List
                    devices.isEmpty && _merged && _all.isEmpty && _parts.isNotEmpty && _parts.every((p) => p.failed)
                        ? SliverFillRemaining(
                            hasScrollBody: false,
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.all(Sp.xl),
                                child: Text('merged.unavailable'.trm(),
                                    textAlign: TextAlign.center, style: TextStyle(color: AppColors.textMid)),
                              ),
                            ),
                          )
                        : devices.isEmpty
                        ? SliverFillRemaining(
                            hasScrollBody: false,
                            child: _EmptyDevices(
                              hasActiveFilter: _all.isNotEmpty &&
                                  (_typeFilter != null ||
                                      _statusFilter != null ||
                                      _regionFilter != null ||
                                      _search.isNotEmpty),
                              onClearFilter: () => setState(() {
                                _typeFilter = null;
                                _statusFilter = null;
                                _regionFilter = null;
                                _search = '';
                                _searchCtrl.clear();
                              }),
                            ),
                          )
                        : SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                                Sp.md, 0, Sp.md, Inset.tabBar(context)),
                            sliver: _deviceList(devices),
                          ),
                  ],
                )),
              ),
      ),
        ),
        if (!_selectionMode)
          Positioned(
            left: 0,
            right: 0,
            bottom: MediaQuery.paddingOf(context).bottom,
            child: VpnNowBar(
              kind: VpnNowKind.devices,
              offNetwork: _offNet,
              onOpenVpn: _openVpnLink,
            ),
          ),
      ]),
    );
  }

  /// Scaffold بديل يظهر في selection mode — AppBar فيها عدد المحدَّد
  /// وأزرار bulk actions. القائمة تبقى نفسها لكن الكارتات تعرض checkbox.
  Widget _buildSelectionScaffold(DevicesFacets facets, List<NetworkDevice> devices) {
    // نفس الرفع كما في build: الفرزة كانت تتكرّر لكلّ صفّ — تصل من build محسوبةً مرّةً واحدة.
    final canManage = Perms.has('devices.manage');
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.brand,
        foregroundColor: AppColors.onBrand,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(LucideIcons.x300, size: 20),
          onPressed: _exitSelection,
          tooltip: tl('إلغاء التحديد'),
        ),
        title: Text(tl('{0} مُحدَّد', [_selectedIds.length]),
            style: const TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w700)),
        actions: [
          IconButton(
            icon: const Icon(LucideIcons.checkCheck300, size: 20),
            onPressed: _selectAllFiltered,
            tooltip: tl('تحديد الكل'),
          ),
          if (canManage)
            _bulkDeleting
                ? const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: AppColors.onBrand),
                    ),
                  )
                : IconButton(
                    icon: const Icon(LucideIcons.trash2300, size: 20),
                    onPressed: _bulkDelete,
                    tooltip: tl('حذف المُحدَّد'),
                  ),
          const SizedBox(width: 4),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(child: _searchBar()),
            // الشريط نفسه — «تحديد الكلّ» يأخذ المعروض، فالترشيح هنا قبل التحديد.
            SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.only(top: Sp.sm), child: _filterStrip(facets))),
            devices.isEmpty
                ? const SliverFillRemaining(
                    hasScrollBody: false,
                    child: _EmptyDevices(),
                  )
                : SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                        Sp.md, 0, Sp.md, Inset.tabBar(context)),
                    sliver: _deviceList(devices),
                  ),
          ],
        ),
      ),
    );
  }

  /// دخول selection mode بأوّل جهاز محدَّد. long-press = الـpattern الأصيل
  /// في Android للـmulti-select. iOS + Android يفهمانه بلا تعلّم.
  void _enterSelection(NetworkDevice d) {
    HapticFeedback.mediumImpact();
    setState(() {
      _selectionMode = true;
      _selectedIds.add(d.id);
    });
  }

  void _toggleSelected(NetworkDevice d) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_selectedIds.contains(d.id)) {
        _selectedIds.remove(d.id);
        // آخر واحد يُلغى تحديده → نخرج من selection mode تلقائياً
        if (_selectedIds.isEmpty) _selectionMode = false;
      } else {
        _selectedIds.add(d.id);
      }
    });
  }

  void _exitSelection() {
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  /// اختيار كل الأجهزة الحاليّة (بعد الفلترة).
  void _selectAllFiltered() {
    HapticFeedback.selectionClick();
    setState(() {
      for (final d in _filtered) {
        if (_isMine(d)) _selectedIds.add(d.id);
      }
    });
  }

  /// حذف كل المُحدَّدة — dialog تأكيد + snackbar للنتيجة.
  Future<void> _bulkDelete() async {
    if (_selectedIds.isEmpty) return;
    final count = _selectedIds.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(LucideIcons.triangleAlert300, color: AppColors.error, size: 32),
        title: Text(tl('حذف {0} جهاز', [count])),
        content: Text(
          tl('سيتم حذف {0} جهاز بشكل نهائي. لا يمكن التراجع. متابعة؟', [count]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tl('إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.errorFill),
            child: Text(tl('حذف {0}', [count])),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _bulkDeleting = true);
    HapticFeedback.mediumImpact();
    // 2026-08-18: طلب واحد بدل N — كان الـloop يُطلق Cloudflare rate-limit
    // (429) على N>~10. bulkDelete backend يستعمل WHERE IN بترانزاكشن واحد.
    final ids = _selectedIds.toList();
    String snackText;
    Color snackColor;
    try {
      final r = await NetworkDevicesApi.bulkDelete(ids);
      snackText = r.deleted == r.requested
          ? tl('حُذف {0} جهاز بنجاح', [r.deleted])
          : tl('حُذف {0} من {1} — الباقي غير موجود', [r.deleted, r.requested]);
      snackColor =
          r.deleted == r.requested ? AppColors.success : AppColors.error;
    } catch (e) {
      snackText = tl('فشل الحذف: {0}', [e.toString().replaceFirst('Exception: ', '')]);
      snackColor = AppColors.error;
    }
    if (!mounted) return;
    setState(() {
      _bulkDeleting = false;
      _selectionMode = false;
      _selectedIds.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(snackText),
      backgroundColor: snackColor,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 3),
    ));
    await _refresh();
  }

  /// الشريط الرفيع: «فلاتر» + التوزيع (راجع [DevicesFilterStrip]) — منذ ١٥ ديسمبر لوضع التحديد وحده («تحديد الكلّ» يأخذ
  /// المعروض، فالترشيح بنقرةٍ قبل التحديد)؛ خارجه كارت «الشبكة الآن» ([_healthCard]). حشوته على حافّة القائمة تحته (‎Sp.md).
  Widget _filterStrip(DevicesFacets facets) {
    final region = _regionFilter;
    final r = region == null || region == _kNoRegion ? null : _regionsById[region];
    return Padding(
      padding: const EdgeInsets.only(top: Sp.xs, bottom: Sp.md),
      child: DevicesFilterStrip(
        filter: _filter,
        facets: facets,
        onChanged: _setFilter,
        onOpenSheet: _openFilters,
        regionName: region == _kNoRegion ? tl('بلا منطقة') : r?.name,
        regionColor: r == null ? AppColors.textLow : (_parseRegionColor(r.color) ?? AppColors.brand),
      ),
    );
  }

  /// ورقة «فلاتر»: الحالة والنوع والمنطقة بأعدادها، تُطبَّق فوراً على القائمة خلفها. «إدارة المناطق» فيها لمن يملك الإدارة
  /// (ومكانها الآخر قائمة «+»).
  Future<void> _openFilters() {
    final regions = _regionsById.values.toList()..sort((a, b) => a.name.compareTo(b.name));
    return showDevicesFilterSheet(
      context,
      initial: _filter,
      regions: regions,
      facetsFor: _facetsFor,
      onChanged: _setFilter,
      hasUnassigned: _countByRegion(_kNoRegion) > 0,
      onManageRegions: Perms.has('devices.manage') ? _openRegions : null,
    );
  }

  /// البحث بعرض الشاشة — لوضع التحديد (رأسه شريط العدد والإجراءات).
  Widget _searchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, 0),
      child: _searchField(),
    );
  }

  /// سطر البحث وأدوات القائمة — كانت الأدوات في الشريط العلويّ حتى ٢٠ أكتوبر،
  /// ثمّ صار رأس التبويب الموحّد ([TabHeader]) فنزلت جنب البحث، والسطر مثبَّتٌ
  /// أعلى القائمة فتبقى ظاهرةً مع التمرير كما كانت.
  ///
  /// ⚠️ كانت سبعة أزرارٍ في الشريط فقُصّ العنوان إلى «الأ…»؛ والبقاء ظاهراً حقٌّ
  /// يُكتسب: الإضافة والتحديث يُستعملان في كلّ زيارة، والتنبيهات تحمل **عدداً**
  /// لا يُرى داخل قائمة مطويّة. وما عداها يُفتح مرّةً كلّ حين فمكانه «المزيد».
  /// والدوّارات لا تدخل القائمة: الفحص والكشف يُريان وهما يعملان، مكان زرّيهما.
  ///
  /// و«+» (١ نوفمبر) قائمة الإضافات كلّها: جهازٌ يدويّاً، واكتشاف أجهزة الشبكة بمسح نطاق، والمناطق — كانت الأخيرتان في
  /// «المزيد». والمرشّحات تحت السطر في كارت «الشبكة الآن» ([_healthCard]) لا في أزراره.
  /// زرّ «وضع VPN»: مطفأ ⇒ درعٌ بإطار؛ شغّال ⇒ ممتلئ بلون العلامة. الضغط يشغّله (ويفحص أجهزتك فوراً) أو يطفئه.
  /// «الفحص الشامل»: عبر الـVPN بوضعه أو وأنت خارج شبكتك ولك طريق؛ وخارجها بلا طريق لا فحص (المحلّيّ سيقول «طافي» كذباً).
  void _openDeepCheck() {
    var viaVpn = VpnNow.devicesMode || (_vpnLinked && !AgentNetPresence.isOn);
    // الموظّف بوجهٍ واحد (٨ نوفمبر): «عبر VPN» وحده ⇒ عبر الـVPN ولو على شبكته؛ وما لا يملكه يُقال
    if (!viaVpn && !PermissionsService.deepCheckNet && PermissionsService.deepCheckVpn && _vpnLinked) viaVpn = true;
    if (viaVpn && !PermissionsService.deepCheckVpn) {
      return showNoPermission(context,
          message: PermissionsService.deepCheckNet
              ? tl('الفحص الشامل عبر VPN غير مفعّل لك — يعمل وأنت على الشبكة')
              : tl('الفحص الشامل غير مفعّل لك — اطلبه من مديرك'));
    }
    if (!viaVpn && !PermissionsService.deepCheckNet) {
      return showNoPermission(context,
          message: PermissionsService.deepCheckVpn
              ? tl('الفحص الشامل على الشبكة غير مفعّل لك — يعمل عبر VPN، اربطه أوّلاً')
              : tl('الفحص الشامل غير مفعّل لك — اطلبه من مديرك'));
    }
    if (_merged) return _openMergedCheck(viaVpn);
    if (!viaVpn && AgentNetPresence.isOff) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tl('خارج شبكتك — اربط VPN حتى تُفحص أجهزتك عن بُعد'))));
      return;
    }
    final devices = _mine;
    if (devices.isEmpty) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => DevicesCheckScreen(devices: List<NetworkDevice>.of(devices), viaVpn: viaVpn),
    ));
  }

  /// «كل الشركات»: «الفحص الشامل» لشركات النطاق (الكلّ، أو المختارة في الشريط) — كلٌّ بطريقها: المفتوحة كالمعتاد (من شبكتك أو
  /// عبر الـVPN؛ وخارج شبكتها بلا طريق يُقال لا يُفحص)، وكلّ شركةٍ أخرى بفحص الخادم عبر VPN شركتها، وبلا طريقٍ تُسمّى.
  void _openMergedCheck(bool viaVpn) {
    final focus = _focusKey;
    final parts = <MergedCheckPart>[
      for (final p in _parts)
        if (!p.failed && (focus == null || p.company.key == focus))
          MergedCheckPart(
            company: p.company,
            open: p.open,
            devices: [for (final d in _all) if (_companyOf[d.id] == p.company.key) d],
          ),
    ]..removeWhere((p) => p.devices.isEmpty);
    if (parts.isEmpty) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => DevicesCheckScreen(
        devices: [for (final p in parts) ...p.devices],
        viaVpn: viaVpn,
        runner: MergedDevicesCheckRunner(parts, openViaVpn: viaVpn, openOffNetwork: !viaVpn && AgentNetPresence.isOff),
      ),
    ));
  }

  Widget _vpnButton() {
    final on = VpnNow.devicesMode;
    return _ToolButton(
      key: const ValueKey('devices-vpn-mode'),
      tooltip: on ? tl('إيقاف الفحص عبر VPN') : tl('الفحص عبر VPN'),
      filled: on,
      onTap: () => on ? VpnNow.exitMode() : VpnNow.enterMode(from: VpnNowKind.devices),
      child: Icon(on ? LucideIcons.shieldCheck300 : LucideIcons.shield300, size: 20, color: on ? AppColors.onBrand : AppColors.textBody),
    );
  }

  Widget _toolsBar() {
    // الأدوات بمقاس أزرار الأعلى وفراغها، وطرفها على حشوة الرأس (‎16) — فكلّ
    // أداةٍ تحت نظيرها فوقها، والبحث على حافّة المحتوى تحته (‎12).
    final gap = TopActionChip.gapOf(context);
    // ٧ نوفمبر (المالك: «القوائم والازرار صارت بتزاحم كبير فكرلي بتصميم عصري ويحافظ ع الدوال والقوائم»): على الهاتف جنب البحث
    // ما يُنظر إليه دائماً — VPN (حين يظهر) · التنبيهات بعددها · المزيد · الإضافة؛ و«فحص شامل» و«تحديث» و«نوع العرض» داخل «المزيد»
    // أعلاه. السحب للتحديث باقٍ، و«المزيد» طريق إعادة المحاولة بعد فشل التحميل. الحاسبة كما كانت (أزرارها ظاهرة).
    final slim = !DesktopScope.of(context);
    // «زجاجي» (V4): مثبّتٌ فوق القائمة ⇒ زجاجٌ مضبَّب شفّاف (LookBar + appBar) بدل اللون المصمت؛ غيره كما كان حرفاً.
    return LookBar(
        child: ColoredBox(
      color: Look.glass ? AppColors.appBar : AppColors.bgSolid,
      child: Padding(
        padding:
            const EdgeInsetsDirectional.fromSTEB(Sp.md, Sp.md, Sp.lg, Sp.xs),
        child: Row(
          children: [
            Expanded(child: _searchField()),
            const SizedBox(width: Sp.sm),
            // ٥ نوفمبر (المالك: «اريد من ينقر ع vpn يتفعل الفحص يتوجه ع vpn»): زرّ «وضع VPN» لمن له طريق VPN. كان يختفي وأنت
            // «على شبكتك»؛ ١١ نوفمبر (المالك: «ينخدع البرنامج… يشوف اي ايبي من ضمن شبكتي حتى لو وهمي يروح الزر… تبقي زر يظهر حتى
            // الوكيل مخير بالنقر ويفحص»): ظاهرٌ دائماً — الوكيل يقرّر، لا تخمين التطبيق.
            if (_vpnLinked && PermissionsService.canDevicesVpn) ...[
              _vpnButton(),
              SizedBox(width: gap),
            ],
            // تنبيهات الأجهزة (فصلٌ/عودة) بعددها — والضغط المطوّل إشعارٌ
            // تجريبيّ. صفّارةٌ لا جرس: جرس الإشعارات في أزرار الأعلى فوقها
            // مباشرةً، وجرسان في شاشةٍ واحدة لا يُعرف أيّهما لأيّ شيء.
            // «تنبيهات أجهزتي» من الخادم مفتوحةٌ لهذه الشركة ⇒ العدّاد = الطافية الآن (لا تنبيهات الموبايل).
            ValueListenableBuilder<int>(
              valueListenable: DeviceAlertsService.instance.unreadCount,
              builder: (context, local, _) {
                final server = _agentAlerts;
                // «كل الشركات»: ومعه الطافي الآن بخادم كلّ شركةٍ أخرى تنبيهاتها مفتوحة
                final others = _merged ? _agentAlertsBy.values.fold<int>(0, (n, s) => n + _otherDown(s)) : 0;
                final count = (server != null && server.available && server.canUse ? server.down.length : local) + others;
                return _ToolButton(
                  tooltip: tl('تنبيهات الأجهزة (اضغط مطوّلاً للاختبار)'),
                  onTap: _openAlerts,
                  onLongPress: _testAlert,
                  badge: count,
                  child: Icon(
                    LucideIcons.siren300,
                    size: 20,
                    color: count > 0 ? AppColors.error : AppColors.textBody,
                  ),
                );
              },
            ),
            SizedBox(width: gap),
            // الحاسبة: نوع العرض — بطاقات · بطاقات كبيرة · جدول. على الهاتف داخل «المزيد».
            // «فحص شامل» (٦ نوفمبر — المالك: «فحص عام… ويخضع لل vpn» · «يفحص الجهاز نفسه ويفحص المشتركين الي بداخلة ويعطي تقرير
            // منفصل لكل جهاز»): مكان «تحديث فوري» — الفحص الشامل يحدّث الحال أيضاً، والتحديث في «المزيد» (والسحب باقٍ).
            // بلا أجهزة (أو فشل التحميل) يبقى «تحديث» ظاهراً — طريق إعادة المحاولة.
            if (!slim) ...[
              _viewButton(),
              SizedBox(width: gap),
              if (_all.isNotEmpty)
                // الموظّف بلا وجهي «الفحص الشامل» (٨ نوفمبر — المالك: «او يخفي الميزة بالكامل»): لا زرّ
                (PermissionsService.deepCheckNet || PermissionsService.deepCheckVpn)
                    ? _ToolButton(
                        key: const ValueKey('devices-deep-check'),
                        tooltip: tl('فحص شامل'),
                        onTap: _openDeepCheck,
                        child: Icon(LucideIcons.radar300, size: 20, color: AppColors.textBody),
                      )
                    : const SizedBox.shrink()
              else
                _ToolButton(
                  tooltip: tl('تحديث فوري'),
                  busy: _probing,
                  onTap: _refresh,
                  child: Icon(LucideIcons.refreshCw300, size: 20, color: AppColors.textBody),
                ),
              SizedBox(width: gap),
            ],
            // ── ما تبقّى في قائمةٍ منسدلة — ودوّارة الكشف مكانها وهو يعمل ──
            _ToolButton(
              busy: _detecting,
              wrap: (content) => PopupMenuButton<String>(
                tooltip: tl('المزيد'),
                borderRadius: BorderRadius.circular(R.icon),
                onSelected: (v) {
                  if (v.startsWith('view:')) {
                    final view = DevicesView.parse(v.substring(5));
                    if (view != null) _setView(view);
                    return;
                  }
                  switch (v) {
                    case 'refresh':
                      _refresh();
                    case 'deep':
                      _openDeepCheck();
                    case 'tower':
                      _openTower();
                    case 'spectrum':
                      _openSpectrum();
                    case 'fiber':
                      _openFiber();
                    case 'regions':
                      _openRegions();
                    case 'vpn':
                      _openVpnLink();
                    case 'sort':
                      _pickSort();
                    case 'detect':
                      _detectModels();
                    case 'names':
                      _openNames();
                  }
                },
                // ١٥ ديسمبر (التصميم الثالث): البنود نفسها بأربع مجموعاتٍ بعناوين — العرض · شبكتي · أدوات · الاتّصال.
                itemBuilder: (_) => [
                  _menuHeader(tl('العرض')),
                  if (slim)
                    for (final v in DevicesView.values)
                      if (v != DevicesView.table) _viewMenuItem(v),
                  // الترتيب الحاليّ في التسمية — القائمة المطويّة تُخفي الأيقونة التي كانت تدلّ عليه.
                  _menuItem('sort', _sortField.icon, tl('الترتيب · {0}', [_sortField.label])),
                  const PopupMenuDivider(),
                  _menuHeader(tl('شبكتي')),
                  if (_mine.isNotEmpty) _menuItem('tower', LucideIcons.radioTower300, tl('عرض البرج')),
                  // ٢٠ ديسمبر (المالك: «أهمّ شي فحص التشباك الترددي للسكاتر»): تردّدات أجهزة الصفحة على خريطةٍ واحدة — قراءةٌ فقط.
                  if (_mine.isNotEmpty) _menuItem('spectrum', LucideIcons.audioWaveform300, tl('تشابك التردّدات')),
                  // «إدارة المناطق» (المالك ١٥ ديسمبر: «ادارة المناطق اختفت بال٣ نقاط») — كانت في «+» حتى التصميم الثالث.
                  // مقفلةٌ لا مخفيّة لمن لا يدير الأجهزة؛ «كل الشركات»: للشركة المفتوحة وحدها، كشرط «+».
                  if (!_merged || (_openKey != null && (_focusKey == null || _focusKey == _openKey)))
                    _menuItem('regions', Perms.has('devices.manage') ? LucideIcons.mapPinPlus300 : LucideIcons.lock300,
                        tl('إدارة المناطق')),
                  _menuItem('fiber', Perms.has('devices.monitor') ? LucideIcons.cable300 : LucideIcons.lock300, tl('شبكة الألياف')),
                  const PopupMenuDivider(),
                  _menuHeader(tl('أدوات')),
                  if (slim && _all.isNotEmpty) _menuItem('deep', LucideIcons.radar300, tl('فحص شامل')),
                  if (slim || _all.isNotEmpty)
                    _menuItem('refresh', LucideIcons.refreshCw300,
                      _probing ? tl('يُحدّث الآن…') : (VpnNow.devicesMode ? tl('تحديث (عبر VPN)') : tl('تحديث فوري'))),
                  // كشف الطُرُز — لا يظهر إلّا حين يوجد جهاز يحتاجه، ولا يُشغَّل تلقائيّاً (جلسة مصادقة على كلّ جهاز — قرار المستخدم).
                  if (_mine.any(DetectedModel.needsDetection))
                    _menuItem('detect', LucideIcons.scanSearch300, tl('كشف طُرُز الأجهزة')),
                  // ١٣ ديسمبر (المالك: «اي سوي زر يحدّث أسماء الأجهزة القديمة»): مقفلٌ لا مخفيّ لمن لا يدير الأجهزة.
                  if (_mine.isNotEmpty)
                    _menuItem('names', Perms.has('devices.manage') ? LucideIcons.tag300 : LucideIcons.lock300,
                        _merged ? tl('تحديث الأسماء من الأجهزة · {0}', [_openName()]) : tl('تحديث الأسماء من الأجهزة')),
                  // «ربط VPN» لصاحب الحساب وحده (أسرار شبكته — الخادم يرفض الموظّف) ولمن فُتح له؛ الدرع بعلامةٍ حين يكون مربوطاً
                  if (_vpnAvailable && !PermissionsService.isEmployee) ...[
                    const PopupMenuDivider(),
                    _menuHeader(tl('الاتّصال')),
                    _menuItem('vpn', _vpnLinked ? LucideIcons.shieldCheck300 : LucideIcons.shieldPlus300, tl('ربط VPN')),
                  ],
                ],
                child: content,
              ),
              child: Icon(LucideIcons.ellipsisVertical300,
                  size: 20, color: AppColors.textBody),
            ),
            // «+» — الإضافات كلّها في قائمة، لمن يملك الإدارة وحده (كما كان زرّ الإضافة). «كل الشركات»: للشركة المفتوحة وحدها
            // (باسمها)، ويختفي وشركةٌ أخرى مختارة — الإضافة لا تُوجَّه لغيرها.
            if (Perms.has('devices.manage') &&
                (!_merged || (_openKey != null && (_focusKey == null || _focusKey == _openKey)))) ...[
              SizedBox(width: gap),
              _ToolButton(
                filled: true,
                wrap: (content) => PopupMenuButton<String>(
                  key: const ValueKey('devices-add'),
                  tooltip: tl('إضافة'),
                  borderRadius: BorderRadius.circular(R.icon),
                  onSelected: (v) {
                    switch (v) {
                      case 'device':
                        _openForm();
                      case 'scan':
                        _openBulkScan();
                    }
                  },
                  itemBuilder: (_) => [
                    _menuItem('device', LucideIcons.circlePlus300, _merged ? tl('إضافة جهاز · {0}', [_openName()]) : tl('إضافة جهاز')),
                    _menuItem('scan', LucideIcons.radar300, tl('اكتشاف أجهزة الشبكة')),
                  ],
                  child: content,
                ),
                child: const Icon(LucideIcons.plus300,
                    size: 18, color: AppColors.onBrand),
              ),
            ],
          ],
        ),
      ),
    ));
  }

  /// اسم الشركة المفتوحة في «كل الشركات».
  String _openName() => MergedMode.companyOf(_openKey)?.name ?? '';

  /// حقل البحث وحده — في سطر الأدوات ([_toolsBar]) وفي وضع التحديد.
  Widget _searchField() {
    final hintStyle = AppType.subtitle(color: AppColors.textLow);
    const fieldStyle = TextStyle(fontSize: 14, height: 1.3);
    return LayoutBuilder(
      builder: (context, c) => TextField(
        controller: _searchCtrl,
        // 2026-08-18: debounce 250ms — للـ500+ جهاز، كل keystroke بدون
        // debounce = filter+sort ثقيل على main thread (jank محسوس).
        onChanged: (v) {
          _searchDebounce?.cancel();
          _searchDebounce = Timer(const Duration(milliseconds: 250), () {
            if (mounted) setState(() => _search = v);
          });
        },
        style: fieldStyle,
        decoration: InputDecoration(
          // الحقل يتشارك سطره مع الأدوات: أطول تلميحٍ يُقرأ كاملاً بدل بترٍ
          // بـ«…». خارج النصّ كما يحسبه `InputDecorator` (M3 بحدٍّ محيط):
          // مربّع أيقونة البحث ‎48 وفراغها ‎4، ثمّ الحشوة الختاميّة ‎14 وفراغ
          // الحدّ ‎4.
          hintText: fittingHint(
            context,
            maxWidth: c.maxWidth - 48 - 4 - 14 - 4,
            style: hintStyle,
            fieldStyle: fieldStyle,
            candidates: [
              tl('ابحث باسم أو IP أو MAC أو موقع…'),
              tl('ابحث باسم أو IP أو MAC…'),
              tl('ابحث باسم أو IP…'),
              tl('اسم أو IP…'),
              // ‎360 (أشيع عرض): «اسم أو IP…» يزيد نقطةً عن مكانه — فبلا النقاط
              // قبل أن ننزل إلى «بحث».
              tl('اسم أو IP'),
              tl('بحث'),
            ],
          ),
          hintStyle: hintStyle,
          prefixIcon:
              Icon(LucideIcons.search300, size: 18, color: AppColors.textMid),
          suffixIcon: _search.isEmpty
              ? null
              : IconButton(
                  icon: Icon(LucideIcons.x300, size: 16, color: AppColors.textMid),
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() => _search = '');
                  },
                ),
          isDense: true,
          filled: true,
          fillColor: AppColors.surface,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(R.icon),
            borderSide: BorderSide(color: AppColors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(R.icon),
            borderSide: BorderSide(color: AppColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(R.icon),
            borderSide: BorderSide(color: AppColors.brand, width: 1.5),
          ),
        ),
      ),
    );
  }

// _list() القديمة أُزيلت — استعملنا CustomScrollView + Slivers مباشرة في build.

  /// نوع العرض الفعليّ: المختار، وإلّا الافتراضيّ (جدولٌ على الحاسبة، قائمةٌ على الهاتف). والجدول لا يُعرض على الهاتف.
  DevicesView get _view {
    final desk = DesktopScope.of(context);
    final v = _viewChoice ?? (desk ? DevicesView.table : DevicesView.list);
    return (v == DevicesView.table && !desk) ? DevicesView.list : v;
  }

  void _setView(DevicesView v) {
    setState(() => _viewChoice = v);
    const FlutterSecureStorage().write(key: _kDevView, value: v.key).catchError((_) {});
    // البطاقات الكبيرة تقرأ أجهزتها المرئيّة بنفسها — التسخين لا يضيف إلّا مزاحمةً على الخانات الستّ (قاعدة «النظرة العامّة»).
    if (v == DevicesView.big) {
      DeviceWarmup.instance.stop();
    } else if (_all.isNotEmpty) {
      DeviceWarmup.instance.start(_all);
    }
  }

  /// زرّ «نوع العرض» — قائمةٌ منسدلة بالأنواع وعلامةٌ على المختار (كعرض المجلّدات على الحاسبة).
  Widget _viewButton() {
    final desk = DesktopScope.of(context);
    final cur = _view;
    return _ToolButton(
      wrap: (content) => PopupMenuButton<DevicesView>(
        tooltip: tl('نوع العرض · {0}', [cur.labelFor(desk: desk)]),
        borderRadius: BorderRadius.circular(R.icon),
        onSelected: _setView,
        itemBuilder: (_) => [
          for (final v in DevicesView.values)
            if (v != DevicesView.table || desk)
              PopupMenuItem<DevicesView>(
                value: v,
                child: Row(
                  children: [
                    Icon(v.iconFor(desk: desk), size: 16, color: v == cur ? AppColors.brand : AppColors.textMid),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(v.labelFor(desk: desk),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: v == cur ? AppType.bodyBold(color: AppColors.brand) : null),
                    ),
                    if (v == cur) Icon(LucideIcons.check300, size: 16, color: AppColors.brand),
                  ],
                ),
              ),
        ],
        child: content,
      ),
      child: Icon(cur.iconFor(desk: desk), size: 20, color: AppColors.textBody),
    );
  }

  /// «بطاقات كبيرة»: بطاقةٌ حيّة لكلّ جهاز بعرضٍ أقصى ~٥٢٠ — عمودٌ على الهاتف، وأعمدةٌ على الحاسبة/اللوحيّ صفّاً صفّاً بارتفاع
  /// أطولها (لا ارتفاعٌ ثابت يقصّ سكتراً بعملائه أو يترك فراغاً تحت معطّل). تُبنى عند ظهورها وحدها، وكلّ بطاقةٍ تقرأ جهازها
  /// بنفسها عبر المجدول (ستّ خانات) — ما خرج من الشاشة يُسحب من الطابور.
  Widget _bigCards(List<NetworkDevice> devices) {
    return SliverLayoutBuilder(builder: (context, c) {
      const maxW = 520.0;
      const gap = Sp.md;
      final w = c.crossAxisExtent;
      final cols = w < 2 * 360 + gap ? 1 : ((w + gap) / (maxW + gap)).ceil().clamp(1, 4);
      final rows = (devices.length / cols).ceil();
      return SliverList.separated(
        itemCount: rows,
        separatorBuilder: (_, __) => const SizedBox(height: gap),
        itemBuilder: (_, r) {
          if (cols == 1) return _liveCard(devices[r]);
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < cols; i++) ...[
                  if (i > 0) const SizedBox(width: gap),
                  Expanded(
                    child: r * cols + i < devices.length ? _liveCard(devices[r * cols + i]) : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          );
        },
      );
    });
  }

  Widget _liveCard(NetworkDevice d) => DeviceLiveCard(
        // ⚠️ مفتاحٌ بمعرّف الجهاز: بلا مفتاح يُعيد Flutter استعمال حالة البطاقة لجهازٍ آخر عند تغيّر الترتيب، فتظهر مقاييس برجٍ
        // فوق اسم برجٍ غيره. والقراءة نفسها في [_vitals] لا في البطاقة.
        key: ValueKey(('big', d.id)),
        device: d,
        // «كل الشركات»: جهاز شركةٍ أخرى بلا قراءةٍ حيّة (كلمات سرّه عند شركته) — شارتها مكان الأرقام
        blocked: _isMine(d)
            ? null
            : tl('قراءته الحيّة من «{0}»', [MergedMode.companyOf(_companyOf[d.id])?.name ?? mergedWord(tl('شركته'), tl('صفحته'))]),
        companyKey: _merged ? _companyOf[d.id] : null,
        vitals: _vitals.of(d.id),
        onVitals: (v) => _vitals.set(d.id, v),
        medianMs: _roundMedianMs,
        prevSample: () => _vitals.sampleOf(d.id),
        onSample: (c) => _vitals.saveSample(d.id, c),
        onOpen: () => _openDetails(d),
        rows: DesktopScope.of(context) ? 5 : 4,
      );

  /// القائمة: على الحاسبة شبكة بطاقاتٍ بأعمدة (بعرضٍ أقصى وارتفاعٍ ثابت) بدل بطاقاتٍ ممدودة بعرض
  /// الشاشة — والبطاقة نفسها في الحالتين، تُبنى عند ظهورها وحدها.
  /// «الشبكة الآن»: الأعداد من أجهزة النطاق كلّها (لا تتأثّر بالبحث ولا بالمرشّحات) — الكارت يصف الشبكة، والحبّات تصفّي.
  Widget _healthCard() {
    final scope = _allShown;
    var up = 0, down = 0, flapping = 0;
    for (final d in scope) {
      if (d.lastStatus == 'online') up++;
      switch (attentionOf(d)) {
        case DeviceAttention.down:
          down++;
        case DeviceAttention.flapping:
          flapping++;
        case DeviceAttention.ok:
          break;
      }
    }
    // المرشّحات الفعّالة غير الحبّتين — شرائح بـ✕ في الكارت، وعددها على «تصفية».
    final type = _typeFilter;
    final region = _regionFilter;
    final r = region == null || region == _kNoRegion ? null : _regionsById[region];
    final active = <DevicesActiveFilter>[
      if (region != null)
        DevicesActiveFilter(
          id: 'region',
          label: region == _kNoRegion ? tl('بلا منطقة') : (r?.name ?? tl('منطقة')),
          dot: r == null ? AppColors.textLow : (_parseRegionColor(r.color) ?? AppColors.brand),
          onRemove: () => _setFilter(_filter.withRegion(null)),
        ),
      if (type != null)
        DevicesActiveFilter(
          id: 'type',
          label: NetworkDeviceLabels.types[type] ?? type,
          icon: TypeIcon.iconFor(type),
          onRemove: () => _setFilter(_filter.withType(null)),
        ),
      if (_statusFilter == 'online')
        DevicesActiveFilter(
          id: 'status',
          label: tl('متّصل'),
          dot: AppColors.success,
          onRemove: () => _setFilter(_filter.withStatus(null)),
        ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.md, Sp.xs, Sp.md, Sp.md),
      child: DevicesHealthCard(
        total: scope.length,
        up: up,
        down: down,
        flapping: flapping,
        mass: massOutageOf(scope),
        probedAgo: probedAgoOf(scope),
        offlineSelected: _statusFilter == 'offline',
        flappingSelected: _statusFilter == 'flapping',
        filterCount: active.length,
        active: active,
        refreshing: _probing || _refreshing,
        onOffline: () => setState(() => _statusFilter = _statusFilter == 'offline' ? null : 'offline'),
        onFlapping: () => setState(() => _statusFilter = _statusFilter == 'flapping' ? null : 'flapping'),
        onFilter: _openFilters,
        onRefresh: _refresh,
      ),
    );
  }

  /// المجموعات بترتيب الشبكة (ما فيه مفصولٌ يتقدّم) — صفوفها كسولة (SliverList) فلا تُبنى الشبكة الكبيرة دفعةً واحدة.
  Widget _groupedList(List<NetworkDevice> devices) {
    final groups = groupDevices(devices);
    return SliverMainAxisGroup(slivers: [
      for (final g in groups)
        SliverPadding(
          key: ValueKey(('devices-group', g.role.key)),
          padding: const EdgeInsets.only(bottom: Sp.md),
          sliver: DecoratedSliver(
            decoration: deviceGroupDecoration(),
            sliver: SliverMainAxisGroup(slivers: [
              SliverToBoxAdapter(
                child: ValueListenableBuilder<({int id, int seq})>(
                  valueListenable: DeviceStatsCache.instance.updated,
                  builder: (_, __, ___) => DeviceGroupHeader(
                    key: ValueKey('devices-group-head-${g.role.key}'),
                    group: g,
                    summary: deviceGroupSummary(g),
                    collapsed: _collapsedGroups.contains(g.role),
                    onToggle: () => setState(() {
                      if (!_collapsedGroups.remove(g.role)) _collapsedGroups.add(g.role);
                    }),
                  ),
                ),
              ),
              if (!_collapsedGroups.contains(g.role)) ...[
                SliverToBoxAdapter(child: Divider(height: 1, thickness: 1, color: AppColors.divider)),
                SliverList.separated(
                  itemCount: g.devices.length,
                  itemBuilder: (_, i) => _deviceRow(g.devices[i]),
                  separatorBuilder: (_, __) => Divider(height: 1, thickness: 1, indent: 44 + Sp.md * 2, color: AppColors.divider),
                ),
              ],
            ]),
          ),
        ),
    ]);
  }

  Widget _deviceRow(NetworkDevice d) {
    final region = d.regionId == null ? null : _regionsById[d.regionId!];
    final canManage = Perms.has('devices.manage') && _isMine(d);
    return DeviceRowTile(
      key: ValueKey(('devices-row', d.id)),
      device: d,
      regionName: region?.name,
      regionColor: region == null ? null : (_parseRegionColor(region.color) ?? AppColors.brand),
      companyKey: _merged ? _companyOf[d.id] : null,
      selectionMode: _selectionMode,
      selected: _selectionMode && _selectedIds.contains(d.id),
      onTap: _selectionMode ? () => _toggleSelected(d) : () => _openDetails(d),
      onLongPress: canManage && !_selectionMode ? () => _enterSelection(d) : null,
    );
  }

  Widget _deviceList(List<NetworkDevice> devices) {
    final view = _view;
    // التحديد (حذفٌ جماعيّ) على بطاقات القائمة — للكبيرة صفحتها بالنقر.
    if (view == DevicesView.big && !_selectionMode) return _bigCards(devices);
    if (_grouped) return _groupedList(devices);
    if (DesktopScope.of(context)) {
      if (view == DevicesView.table) return _deskTable(devices);
      return SliverGrid.builder(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 420,
          // 176 لا 168: بعرض ~٣٠٨ (ثلاثة أعمدة على شاشة اللابتوب مع تكبير القسم) كان المحتوى يفيض ٤ بكسل فيُقصّ السطر الأخير.
          mainAxisExtent: 176,
          crossAxisSpacing: Sp.md,
          mainAxisSpacing: Sp.md,
        ),
        itemCount: devices.length,
        itemBuilder: (_, i) => _deskDeviceCard(devices[i]),
      );
    }
    return SliverList.separated(
      itemCount: devices.length,
      itemBuilder: (_, i) => _deviceCard(devices[i]),
      separatorBuilder: (_, __) => const SizedBox(height: 8),
    );
  }

  // ═══════════════ الحاسبة: جدول الأجهزة وبطاقاتها الكبيرة ═══════════════
  // المالك (٢٣ أكتوبر): «الأجهزة معلوماتها زغيرة… لا موبايل ولا PC» — برامج الإدارة ومراقبة الأجهزة على
  // الحاسبة جداول بأعمدةٍ واضحة وحالةٍ مقروءة من بعيد. الهاتف لا يتغيّر (DesktopScope وحده).

  static String _statusLabel(String s) => switch (s) {
        'online' => tl('متصل'),
        'offline' => tl('مفصول'),
        _ => tl('غير معروف'),
      };

  /// «منذ ٤ دقائق» من `status_since` (يتحرّك عند التحوّل وحده) — null لغيابه أو لوقتٍ قادم.
  static String? _since(DateTime? since) => NetworkDeviceLabels.since(since);

  static String _clockOf(DateTime? t) => t == null
      ? '—'
      : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Widget _statusPill(NetworkDevice d, {bool big = false}) {
    final col = _statusColor(d.lastStatus);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: big ? 10 : 8, vertical: big ? 5 : 3),
      decoration: BoxDecoration(
        color: col.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(R.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: col, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(
            _statusLabel(d.lastStatus),
            style: AppType.label(color: col).copyWith(fontSize: big ? 13.5 : 12.5, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  Widget? _deskRegion(NetworkDevice d) {
    final region = d.regionId == null ? null : _regionsById[d.regionId!];
    if (region == null) return null;
    final color = _parseRegionColor(region.color) ?? AppColors.brand;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(R.pill),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(region.name, style: AppType.daysWordBold(color: color)),
    );
  }

  /// أعمدة الجدول: المفتاح، التسمية، حصّة العرض الافتراضيّة، وأضيق ما يُسحب إليه.
  static List<(String, String, int, double)> get _deskCols => _deskColsTl.value;
  static final _deskColsTl = TlMemo(() => <(String, String, int, double)>[
    ('status', tl('الحالة'), 15, 96),
    ('device', tl('الجهاز'), 30, 180),
    ('model', tl('الطراز'), 18, 96),
    ('ip', tl('العنوان'), 15, 110),
    ('location', tl('الموقع'), 16, 90),
    ('response', tl('الاستجابة'), 10, 76),
    // ١٥ ديسمبر (المالك: «ضيفه بالبطاقات الكبيرة وجدول الحاسبة»): للسكتر وحده، من آخر قراءةٍ (خفيفةٍ أو كاملة)
    ('ccq', tl('معدّل CCQ'), 9, 84),
    ('probed', tl('آخر فحص'), 9, 76),
  ]);

  // ── عروض الأعمدة (المالك ٢٤ أكتوبر: «الجدول بيه صلاحيّة يلگص ويزيد حجم الأعمدة» و«يمرر ويسحب») ──
  // افتراضيّاً كما كانت: الأعمدة تملأ العرض بحصصها. أوّل سحبٍ لحافّة عمودٍ يثبّت العروض كلّها على ما تظهر
  // به ثمّ يغيّر العمود؛ وما لا يتّسع يتمرّر به **الجدول كلّه** يميناً ويساراً قطعةً واحدة (لا جزءٌ ثابت — «بدون ما
  // يظهر الصفحة مقسومة»). النقر المزدوج على الحافّة يعيد العمود لحصّته، وتُحفظ على هذا الجهاز.
  static const _kDevWidths = 'desk.devices.colwidths.v1';
  static Map<String, double> _devWidths = const {};
  static bool _devWidthsLoaded = false;
  final DeskHScroll _devHScroll = DeskHScroll();

  /// مرّةً لكلّ تشغيل — صامتٌ إن تعذّرت الخزنة (الحصص الافتراضيّة تبقى).
  void _loadDevWidths() {
    if (_devWidthsLoaded) return;
    _devWidthsLoaded = true;
    const FlutterSecureStorage().read(key: _kDevWidths).then((raw) {
      final out = <String, double>{};
      for (final part in (raw ?? '').split(',')) {
        final kv = part.split(':');
        final v = kv.length == 2 ? double.tryParse(kv[1]) : null;
        if (v != null && v > 0 && _deskCols.any((c) => c.$1 == kv[0])) out[kv[0]] = v;
      }
      if (out.isNotEmpty && mounted) setState(() => _devWidths = Map.unmodifiable(out));
    }).catchError((_) {});
  }

  void _saveDevWidths() {
    final raw = _devWidths.entries.map((e) => '${e.key}:${e.value.round()}').join(',');
    const FlutterSecureStorage().write(key: _kDevWidths, value: raw).catchError((_) {});
  }

  /// ما يأخذه الصفّ غير الأعمدة: الحشوتان والسهم وحدّا الجدول (ومربّع التحديد في وضعه).
  double get _devFixed => 2 * Sp.lg + 20 + 2 + (_selectionMode ? 32 : 0);

  /// عروض الأعمدة لجدولٍ بعرض [tableWidth]، وعرضه الظاهر (داخل حدّيه) وعرض محتوى الصفّ كلّه.
  ({Map<String, double> w, double viewport, double content}) _devLayout(double tableWidth) {
    final avail = tableWidth - _devFixed > 0 ? tableWidth - _devFixed : 0.0;
    final flexSum = _deskCols.fold<int>(0, (s, c) => s + c.$3);
    final w = <String, double>{};
    for (final c in _deskCols) {
      final share = avail * c.$3 / flexSum;
      w[c.$1] = _devWidths.isEmpty ? share : (_devWidths[c.$1] ?? share).clamp(c.$4, 900).toDouble();
    }
    final viewport = tableWidth - 2 > 0 ? tableWidth - 2 : 0.0;
    final total = _devFixed - 2 + w.values.fold<double>(0, (s, x) => s + x);
    return (w: w, viewport: viewport, content: total > viewport ? total : viewport);
  }

  void _resizeDevCol(Map<String, double> shown, String key, double delta) {
    final live = _devWidths.isEmpty ? Map<String, double>.from(shown) : Map<String, double>.from(_devWidths);
    final c = _deskCols.firstWhere((c) => c.$1 == key);
    live[key] = ((live[key] ?? shown[key]!) + delta).clamp(c.$4, 900).toDouble();
    setState(() => _devWidths = Map.unmodifiable(live));
  }

  void _resetDevCol(String key) {
    if (!_devWidths.containsKey(key)) return;
    setState(() => _devWidths = Map.unmodifiable({..._devWidths}..remove(key)));
    _saveDevWidths();
  }

  /// السحب الأفقيّ بالفأرة على الرأس أو صفٍّ يمرّر الأعمدة حين يكون هناك ما يتمرّر.
  Widget _devDrag(bool scrolls, Widget child) {
    if (!scrolls) return child;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return GestureDetector(
      onHorizontalDragUpdate: (d) => _devHScroll.scrollBy(rtl ? d.delta.dx : -d.delta.dx),
      child: child,
    );
  }

  Widget _deskTable(List<NetworkDevice> devices) {
    _loadDevWidths();
    return SliverLayoutBuilder(builder: (context, constraints) {
      final lay = _devLayout(constraints.crossAxisExtent);
      _devHScroll.setMetrics(viewport: lay.viewport, content: lay.content);
      final scrolls = lay.content - lay.viewport > 0.5;
      final label = AppType.label(color: AppColors.textMid).copyWith(fontSize: 12.5, fontWeight: FontWeight.w700);
      Widget headCell((String, String, int, double) c) => SizedBox(
            width: lay.w[c.$1],
            child: Stack(
              children: [
                Positioned.fill(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(c.$2, maxLines: 1, overflow: TextOverflow.ellipsis, style: label),
                  ),
                ),
                PositionedDirectional(
                  end: 0,
                  top: 0,
                  bottom: 0,
                  child: DeskColResizeHandle(
                    tooltip: tl('اسحب لتغيير العرض — نقرتان تعيدانه'),
                    onDrag: (d) => _resizeDevCol(lay.w, c.$1, d),
                    onEnd: _saveDevWidths,
                    onReset: () => _resetDevCol(c.$1),
                  ),
                ),
              ],
            ),
          );
      // الرأس كلّه يتمرّر مع الصفوف قطعةً واحدة، وشريط التمرير تحته بعرض الجدول.
      final head = _devDrag(
        scrolls,
        Container(
          decoration: BoxDecoration(
            color: AppColors.surfaceSunken,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(R.lg)),
            border: Border(bottom: BorderSide(color: AppColors.border)),
          ),
          child: Column(
            children: [
              SizedBox(
                height: 48,
                child: DeskHViewport(
                  scroll: _devHScroll,
                  contentWidth: lay.content,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Sp.lg),
                    child: Row(
                      children: [
                        if (_selectionMode) const SizedBox(width: 32),
                        for (final c in _deskCols) headCell(c),
                        const Spacer(),
                        const SizedBox(width: 20),
                      ],
                    ),
                  ),
                ),
              ),
              if (scrolls)
                Padding(
                  padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.sm),
                  child: DeskHScrollbar(scroll: _devHScroll),
                ),
            ],
          ),
        ),
      );
      return DecoratedSliver(
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.border),
        )),
        sliver: SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(child: head),
            SliverList.separated(
              itemCount: devices.length,
              itemBuilder: (_, i) => _devDrag(scrolls, _deskRow(devices[i], lay.w, lay.content, last: i == devices.length - 1)),
              separatorBuilder: (_, __) => Divider(height: 1, thickness: 1, color: AppColors.border),
            ),
          ],
        ),
      );
    });
  }

  Widget _deskRow(NetworkDevice d, Map<String, double> w, double content, {required bool last}) {
    final selected = _selectionMode && _selectedIds.contains(d.id);
    final canManage = Perms.has('devices.manage') && _isMine(d);
    final company = _merged ? _companyOf[d.id] : null;
    final online = d.lastStatus == 'online';
    final since = _since(d.statusSince);
    final region = _deskRegion(d);
    final cell = AppType.label(color: AppColors.textHi).copyWith(fontSize: 13.5);
    final sub = AppType.muted(color: AppColors.textMid).copyWith(fontSize: 11.5);
    Widget col(String key, Widget child) => SizedBox(
          width: w[key],
          child: Padding(
            padding: const EdgeInsetsDirectional.only(end: Sp.sm),
            child: Align(alignment: AlignmentDirectional.centerStart, child: child),
          ),
        );
    return Material(
      color: selected ? AppColors.brandSoftBg : Colors.transparent,
      borderRadius: last ? const BorderRadius.vertical(bottom: Radius.circular(R.lg)) : null,
      child: InkWell(
        onTap: _selectionMode ? () => _toggleSelected(d) : () => _openDetails(d),
        onLongPress: canManage && !_selectionMode ? () => _enterSelection(d) : null,
        borderRadius: last ? const BorderRadius.vertical(bottom: Radius.circular(R.lg)) : null,
        // الصفّ كلّه يتمرّر مع الرأس قطعةً واحدة.
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: SizedBox(
            height: 46,
            child: DeskHViewport(
              scroll: _devHScroll,
              contentWidth: content,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Sp.lg),
                child: Row(
                  children: [
                    if (_selectionMode)
                      SizedBox(
                        width: 32,
                        child: Icon(selected ? LucideIcons.checkSquare300 : LucideIcons.square300,
                            size: 18, color: selected ? AppColors.brand : AppColors.textLow),
                      ),
                    col(
                      'status',
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _statusPill(d),
                          if (since != null) ...[
                            const SizedBox(height: 3),
                            Text(since, maxLines: 1, overflow: TextOverflow.ellipsis, style: sub),
                          ],
                        ],
                      ),
                    ),
                    col(
                      'device',
                      Row(
                        children: [
                          DeviceImage(brand: d.brand, model: d.model, size: 44),
                          const SizedBox(width: Sp.sm),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(d.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: cell.copyWith(fontSize: 14, fontWeight: FontWeight.w700)),
                                if (company != null)
                                  CompanyTag(companyKey: company)
                                else
                                  Text(NetworkDeviceLabels.typeLabel(d.type),
                                      maxLines: 1, overflow: TextOverflow.ellipsis, style: sub),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    col(
                      'model',
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(NetworkDeviceLabels.brandLabel(d.brand),
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: cell),
                          if ((d.model ?? '').isNotEmpty)
                            Text(d.model!, maxLines: 1, overflow: TextOverflow.ellipsis, style: sub),
                        ],
                      ),
                    ),
                    col(
                      'ip',
                      // النقر يفتح صفحة الجهاز داخل التطبيق (ويندوز: المتصفح)، والمطوّل ينسخ (المالك ٣٠ أكتوبر، ٧ ديسمبر).
                      DeviceIpLink(d.ip, title: d.name, logins: DeviceWebSavedLogins.ofDevice(d), style: cell.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                    ),
                    col(
                      'location',
                      region ??
                          Text((d.location ?? '').isEmpty ? '—' : d.location!,
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: cell.copyWith(color: AppColors.textMid)),
                    ),
                    col(
                      'response',
                      Text(
                        online && d.lastResponseMs != null ? '${d.lastResponseMs} ms' : '—',
                        textDirection: TextDirection.ltr,
                        style: cell.copyWith(
                          fontWeight: FontWeight.w700,
                          color: online ? _statusColor(d.lastStatus) : AppColors.textLow,
                        ),
                      ),
                    ),
                    col(
                      'ccq',
                      // من آخر قراءة ([DeviceStatsCache.listDetailOf] — كصفوف القائمة)؛ يتجدّد مع كلّ قراءةٍ تُكتب.
                      ValueListenableBuilder<({int id, int seq})>(
                        valueListenable: DeviceStatsCache.instance.updated,
                        builder: (_, __, ___) {
                          final r = DeviceStatsCache.instance.listDetailOf(d.id, kDeviceRowReadingTtl);
                          final v = r?.detail is DeviceDetail ? (r!.detail as DeviceDetail).glance.sectorCcq : null;
                          return Text(
                            v == null ? '—' : '$v%',
                            key: ValueKey(('devices-desk-ccq', d.id)),
                            textDirection: TextDirection.ltr,
                            style: cell.copyWith(
                              fontWeight: FontWeight.w700,
                              color: v == null ? AppColors.textLow : Grade.percentHigherBetter(v).fill,
                            ),
                          );
                        },
                      ),
                    ),
                    col(
                      'probed',
                      Text(_clockOf(d.lastProbedAt),
                          textDirection: TextDirection.ltr, style: cell.copyWith(color: AppColors.textMid)),
                    ),
                    const Spacer(),
                    Icon(tlChevronFwd, size: 16, color: AppColors.textLow),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _deskDeviceCard(NetworkDevice d) {
    final selected = _selectionMode && _selectedIds.contains(d.id);
    final canManage = Perms.has('devices.manage') && _isMine(d);
    final company = _merged ? _companyOf[d.id] : null;
    final online = d.lastStatus == 'online';
    final statusCol = _statusColor(d.lastStatus);
    final since = _since(d.statusSince);
    final region = _deskRegion(d);
    final sub = AppType.muted(color: AppColors.textMid).copyWith(fontSize: 12.5);
    Widget metric(String label, String value, {Color? color}) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.micro()),
              Text(value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.label(color: color ?? AppColors.textHi).copyWith(fontSize: 14, fontWeight: FontWeight.w700)),
            ],
          ),
        );
    return Material(
      color: selected ? AppColors.brandSoftBg : AppColors.surface,
      borderRadius: BorderRadius.circular(R.lg),
      child: InkWell(
        onTap: _selectionMode ? () => _toggleSelected(d) : () => _openDetails(d),
        onLongPress: canManage && !_selectionMode ? () => _enterSelection(d) : null,
        borderRadius: BorderRadius.circular(R.lg),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.lg),
            border: Border.all(color: selected ? AppColors.brand : AppColors.controlBorder, width: selected ? 1.5 : 1),
          ),
          padding: const EdgeInsets.all(Sp.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (_selectionMode) ...[
                    Icon(selected ? LucideIcons.checkSquare300 : LucideIcons.square300,
                        size: 20, color: selected ? AppColors.brand : AppColors.textLow),
                    const SizedBox(width: Sp.sm),
                  ],
                  DeviceImage(brand: d.brand, model: d.model, size: 76),
                  const SizedBox(width: Sp.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(d.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.label(color: AppColors.textHi).copyWith(fontSize: 15, fontWeight: FontWeight.w700)),
                        Text(
                          [
                            NetworkDeviceLabels.brandLabel(d.brand),
                            if ((d.model ?? '').isNotEmpty) d.model!,
                            NetworkDeviceLabels.typeLabel(d.type),
                          ].join(' · '),
                          // سطران: بسطرٍ واحد كان النوع (عربيّ، آخر السطر) يُقصّ دائماً — «…Mikrotik · BaseBox 5».
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: sub,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: Sp.sm),
                  _statusPill(d, big: true),
                ],
              ),
              const SizedBox(height: Sp.sm),
              Row(
                children: [
                  Icon(LucideIcons.globe300, size: 13, color: AppColors.textLow),
                  const SizedBox(width: 4),
                  DeviceIpLink(d.ip, title: d.name, logins: DeviceWebSavedLogins.ofDevice(d), style: sub),
                  const SizedBox(width: Sp.md),
                  // «كل الشركات»: شركة الجهاز مكان منطقته (المناطق للشركة المفتوحة) — الارتفاع ثابتٌ بالشبكة
                  if (company != null)
                    Flexible(child: CompanyTag(companyKey: company, fontSize: 12.5))
                  else if (region != null)
                    Flexible(child: region)
                  else if ((d.location ?? '').isNotEmpty) ...[
                    Icon(LucideIcons.building2300, size: 13, color: AppColors.textLow),
                    const SizedBox(width: 4),
                    Expanded(child: Text(d.location!, maxLines: 1, overflow: TextOverflow.ellipsis, style: sub)),
                  ],
                ],
              ),
              const Spacer(),
              Divider(height: Sp.md, thickness: 1, color: AppColors.border),
              Row(
                children: [
                  // معزولٌ: «179 ms» كان يظهر «ms 179» في الفقرة العربيّة (صورة المالك ٢٥ أكتوبر).
                  metric(tl('الاستجابة'), online && d.lastResponseMs != null ? iso('${d.lastResponseMs} ms') : '—',
                      color: online ? statusCol : AppColors.textLow),
                  metric(online ? tl('متصل') : tl('الحالة'), since ?? '—'),
                  metric(tl('آخر فحص'), _clockOf(d.lastProbedAt)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }


  Widget _deviceCard(NetworkDevice d) {
    final statusCol = _statusColor(d.lastStatus);
    final selected = _selectionMode && _selectedIds.contains(d.id);
    final canManage = Perms.has('devices.manage') && _isMine(d);
    final company = _merged ? _companyOf[d.id] : null;
    return Material(
      color: selected ? AppColors.brandSoftBg : AppColors.surface,
      borderRadius: BorderRadius.circular(R.md),
      elevation: 0,
      child: InkWell(
        // في selection mode: tap = toggle. عادي: tap = يفتح التفاصيل.
        onTap:
            _selectionMode ? () => _toggleSelected(d) : () => _openDetails(d),
        // long-press = يدخل selection mode ويضيف هذا الجهاز.
        // مطلوب devices.manage — الـview-only ما يحتاج bulk delete.
        onLongPress:
            canManage && !_selectionMode ? () => _enterSelection(d) : null,
        borderRadius: BorderRadius.circular(R.md),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(R.md),
            border: Border.all(
              color: selected ? AppColors.brand : AppColors.controlBorder,
              width: selected ? 1.5 : 1,
            ),
          ),
          padding: const EdgeInsets.all(Sp.md),
          // الحاسبة: البطاقة بارتفاع خليّة الشبكة — المحتوى في وسطها لا أعلاها.
          alignment: AlignmentDirectional.centerStart,
          child: Row(
            children: [
              // في selection mode: checkbox قبل الأيقونة
              if (_selectionMode) ...[
                Icon(
                  selected ? LucideIcons.checkSquare300 : LucideIcons.square300,
                  size: 20,
                  color: selected ? AppColors.brand : AppColors.textLow,
                ),
                const SizedBox(width: Sp.sm),
              ],
              Stack(children: [
                DeviceImage(brand: d.brand, model: d.model, size: 44),
                // Type icon صغير في الزاوية العلوى (لتمييز router عن switch عن link)
                Positioned(
                  top: -3,
                  right: -3,
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.border, width: 1),
                    ),
                    child: TypeIcon(
                        type: d.type, size: 10, color: AppColors.textMid),
                  ),
                ),
                // Status dot سفلى يمين
                Positioned(
                  bottom: 0,
                  right: 0,
                  child: Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: statusCol,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.surface, width: 2),
                    ),
                  ),
                ),
              ]),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // الاسم بسطرين (V4 — أضيق شاشة ×١٫٢: «لنك الحيدريّة ⇄ ال…»)
                    Text(
                      d.name,
                      style: AppType.cardTitleBold(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
                    // ⚠️ العنوان لا يُقصّ ولا يفيض: عنوانٌ من ١٥ محرفاً («192.168.100.200») + شاراتُ الطراز والبروتوكول تتجاوز الصفّ عند
                    // ٣٢٠ — كان مرناً يتنازل فيُبتر «10.70.2…» (رقمٌ مقصوص)؛ الآن الشارتان تنزلان لسطرٍ ثانٍ حين لا يتّسع الصفّ، وبالعرض
                    // المعتاد سطرٌ واحد كما كان.
                    Wrap(crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 3, children: [
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(LucideIcons.globe300,
                            size: 11, color: AppColors.textLow),
                        const SizedBox(width: 3),
                        Flexible(
                          child: DeviceIpLink(d.ip, title: d.name, logins: DeviceWebSavedLogins.ofDevice(d), style: AppType.muted()),
                        ),
                        const SizedBox(width: 8),
                      ]),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceInput,
                          borderRadius: BorderRadius.circular(R.pill),
                        ),
                        child: Text(
                          NetworkDeviceLabels.brandLabel(d.brand),
                          style: AppType.daysWord(color: AppColors.textMid),
                        ),
                      ),
                      if (d.protocol != null) ...[
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color: AppColors.brandSoftBg,
                            borderRadius: BorderRadius.circular(R.pill),
                          ),
                          child: Text(
                            // ⚠️ UBNT تُعرض SSH لا API: الاتّصال بها
                            // SSH على 22 فعليّاً، و«api» تسمية داخليّة.
                            // الشارة كانت تقول للمستخدم شيئاً غير صحيح.
                            (d.brand == 'ubnt' && d.protocol == 'api')
                                ? 'SSH'
                                : d.protocol!.toUpperCase(),
                            style: AppType.daysWordBold(color: AppColors.brand),
                          ),
                        ),
                      ],
                    ]),
                    // Region badge — يظهر إن كان الجهاز مسند لمنطقة (2026-08-18)
                    if (d.regionId != null &&
                        _regionsById[d.regionId!] != null) ...[
                      const SizedBox(height: 3),
                      Builder(builder: (_) {
                        final region = _regionsById[d.regionId!]!;
                        final color =
                            _parseRegionColor(region.color) ?? AppColors.brand;
                        return Row(children: [
                          Icon(LucideIcons.mapPin300, size: 10, color: color),
                          const SizedBox(width: 3),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(R.pill),
                              border: Border.all(
                                  color: color.withValues(alpha: 0.3)),
                            ),
                            child: Text(
                              region.name,
                              style: AppType.daysWordBold(color: color),
                            ),
                          ),
                        ]);
                      }),
                    ],
                    if (d.location != null && d.location!.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Row(children: [
                        Icon(LucideIcons.building2300,
                            size: 10, color: AppColors.textLow),
                        const SizedBox(width: 3),
                        Expanded(
                          child: Text(
                            d.location!,
                            style: TextStyle(
                                fontSize: 10.5, height: 1.3, color: AppColors.textLow),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ]),
                    ],
                    // «كل الشركات»: شركة الجهاز (منها يُدار)
                    if (company != null) ...[
                      const SizedBox(height: 4),
                      CompanyTag(companyKey: company),
                    ],
                    // ٥ نوفمبر: آخر «فحص الآن» عبر الـVPN (خارج شبكتك) — «واصل · 41 ms» أو «لا يستجيب»
                    VpnDevicePill(id: d.id),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (d.lastResponseMs != null && d.lastStatus == 'online')
                    Text(
                      iso('${d.lastResponseMs} ms'),
                      style: AppType.microBold(color: statusCol),
                    ),
                  const SizedBox(height: 4),
                  Icon(tlChevronFwd,
                      size: 16, color: AppColors.textLow),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Transition مؤقّت داخل probe round — قبل قرار suppress/fire.
class _PendingTransition {
  final NetworkDevice device;
  final String oldStatus;
  final String newStatus;
  _PendingTransition({
    required this.device,
    required this.oldStatus,
    required this.newStatus,
  });
}

/// زرّ أداةٍ جنب البحث — شكل أزرار رأس المشتركين نفسه (سطحٌ بحدٍّ خفيف ونصف
/// قطر 14)، بمقاس أزرار الأعلى فوقه ([TopActionChip.sizeOf]: ‎42، و‎38 على
/// الشاشات الضيّقة). و[filled] بتعبئة البراند (الإضافة).
class _ToolButton extends StatelessWidget {
  const _ToolButton({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.tooltip,
    this.badge = 0,
    this.busy = false,
    this.filled = false,
    this.wrap,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? tooltip;

  /// عددٌ أحمر على الركن — يُخفى عند الصفر.
  final int badge;

  /// دوّارةٌ مكان الأيقونة والنقر مقفل (فحصٌ أو كشفٌ جارٍ).
  final bool busy;
  final bool filled;

  /// يلفّ المحتوى بلاقط نقرٍ غير `InkWell` (قائمة «المزيد» المنسدلة).
  final Widget Function(Widget content)? wrap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final radius = BorderRadius.circular(R.icon);
    final side = TopActionChip.sizeOf(context);
    final content = Container(
      width: side,
      height: side,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: radius,
        border: filled ? null : Border.all(color: AppColors.borderSoft),
      ),
      child: busy
          ? SizedBox(
              width: 17,
              height: 17,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.brandAccent,
              ),
            )
          : child,
    );
    Widget button = Material(
      color: filled ? AppColors.brand : AppColors.surface,
      borderRadius: radius,
      child: wrap != null && !busy
          ? wrap!(content)
          : InkWell(
              borderRadius: radius,
              onTap: busy ? null : onTap,
              onLongPress: busy ? null : onLongPress,
              child: content,
            ),
    );
    if (tooltip != null) button = Tooltip(message: tooltip!, child: button);
    if (badge <= 0) return button;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        button,
        Positioned(
          top: -4,
          left: -4,
          child: IgnorePointer(
            child: Container(
              constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
              padding: const EdgeInsets.symmetric(horizontal: 5),
              decoration: BoxDecoration(
                color: AppColors.errorFill,
                borderRadius: BorderRadius.circular(R.pill),
                border: Border.all(color: AppColors.bgSolid, width: 2),
              ),
              alignment: Alignment.center,
              child: Text(
                badge > 99 ? '99+' : '$badge',
                style: AppType.muted(color: AppColors.onBrand)
                    .copyWith(fontSize: 10.5, height: 1),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Empty state — يظهر لو ما في أجهزة أصلاً أو ما في نتائج للفلتر.
/// لم يستجب أيّ جهاز في آخر جولة — سطرٌ يصف ما رأيناه (لا يجزم بالسبب). من «النظرة العامّة» حرفاً.
class _OffNetworkBanner extends StatelessWidget {
  const _OffNetworkBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: Sp.md),
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppTone.warning.softBg,
        borderRadius: BorderRadius.circular(R.md),
        border: Border.all(color: AppTone.warning.softBorder),
      ),
      child: Row(
        children: [
          Icon(LucideIcons.wifiOff300, size: 18, color: AppTone.warning.fill),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              tl('لم يستجب أيّ جهاز — تأكّد أنّك على شبكة الأجهزة. '
              'القيم أدناه آخر ما سجّله الخادم.'),
              style: AppType.muted(color: AppTone.warning.fill),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyDevices extends StatelessWidget {
  const _EmptyDevices({this.hasActiveFilter = false, this.onClearFilter});
  final bool hasActiveFilter;
  final VoidCallback? onClearFilter;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Sp.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // V4: علامةٌ بهويّة النمط ([LookEmptyMark])؛ «أساسي» كما كان.
            if (Look.styled)
              LookEmptyMark(icon: hasActiveFilter ? LucideIcons.filterX300 : LucideIcons.router300)
            else
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  color: AppColors.brandSoftBg,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                    hasActiveFilter ? LucideIcons.filterX300 : LucideIcons.router300,
                    size: 40,
                    color: AppColors.brand),
              ),
            const SizedBox(height: Sp.lg),
            Text(hasActiveFilter ? tl('لا نتائج بهذه التصفية') : tl('لا توجد أجهزة'),
                style: TextStyle(
                    fontSize: 16, height: 1.3,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textHi)),
            const SizedBox(height: 4),
            Text(
              hasActiveFilter
                  ? tl('قد تكون كل الأجهزة مخفيّة — امسح التصفية لرؤيتها')
                  : tl('أضف أول جهاز شبكة من زرّ + أعلى الصفحة'),
              style: AppType.body(color: AppColors.textMid),
              textAlign: TextAlign.center,
            ),
            if (hasActiveFilter && onClearFilter != null) ...[
              const SizedBox(height: Sp.md),
              TextButton.icon(
                onPressed: onClearFilter,
                icon: Icon(LucideIcons.x300, size: 14, color: AppColors.brand),
                label: Text(tl('مسح التصفية'),
                    style: TextStyle(color: AppColors.brand)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// يحوّل hex ("#RRGGBB" أو "RRGGBB") إلى Color، null لو غير صالح.
Color? _parseRegionColor(String? hex) {
  if (hex == null || hex.isEmpty) return null;
  final s = hex.startsWith('#') ? hex.substring(1) : hex;
  final n = int.tryParse(s, radix: 16);
  if (n == null) return null;
  return Color(0xFF000000 | n);
}
