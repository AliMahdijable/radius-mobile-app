import 'dart:async';
import 'dart:ui' as ui;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/platform/app_platform.dart';
import '../../core/platform/desktop_layout.dart';
import '../../api/bulk_activate_api.dart';
import '../../api/device_probe_api.dart';
import '../../models/device_health.dart';
import '../../api/subscribers_api.dart';
import '../../api/big_subscribers_api.dart';
import '../../api/managers_api.dart';
import '../../api/company_route.dart';
import '../../api/telegram_api.dart';
import '../../api/message_exclusions_api.dart';
import '../../api/whatsapp_api.dart';
import '../../core/util/fit_hint.dart';
import '../../core/util/format.dart';
import '../../core/util/phone_search.dart';
import '../../core/widgets/permission_locked.dart';
import '../../core/widgets/sheet_scaffold.dart';
import '../../api/free_users_api.dart';
import '../../models/subscriber.dart';
import '../../models/merged_company.dart';
import '../../services/merged_mode.dart';
import '../../api/app_status_api.dart';
import '../../widgets/app_status.dart';
import '../../widgets/merged_company_strip.dart';
import '../../services/active_company.dart';
import '../../services/auth_storage.dart';
import '../../services/connection_alerts.dart';
import '../../services/connection_readings_uploader.dart';
import '../../services/known_slow_list.dart';
import '../../services/permissions_service.dart';
import '../../services/provider_service.dart';
import '../../services/subscriber_address_index.dart';
import '../../services/subscriber_contacts_index.dart';
import '../../services/phone_filter.dart';
import '../../services/subscriber_events.dart';
import '../../services/subscriber_usage_store.dart';
import '../../services/subscriber_uplink.dart';
import '../../services/fiber/pon_auto_map.dart';
import '../../services/subscribers_check.dart' show SubsWave;
import '../../core/widgets/design_sheet.dart';
import '../../core/widgets/voice_search_button.dart';
import '../../theme/colors.dart';
import '../../theme/look.dart';
import '../../theme/spacing.dart';
import '../../theme/typography.dart';
import '../../widgets/active_company_line.dart';
import '../../services/provider_limits.dart';
import '../setup/section_help.dart';
import '../top_actions.dart';
import 'fiberx_entertainment_view.dart';
import 'sheets/add_subscriber_sheet.dart';
import 'sheets/activate_sheet.dart';
import 'sheets/bulk_activate_sheet.dart';
import 'sheets/bulk_pay_debt_sheet.dart';
import 'sheets/pay_debt_sheet.dart';
import 'connection_alert_flow.dart';
import 'subscriber_detail_screen.dart';
import 'widgets/device_chip_micro.dart';
import 'widgets/fiber_filters.dart';
import 'widgets/pay_offers_strip.dart';
import 'widgets/filter_chips_bar.dart';
import 'widgets/sort_sheet.dart';
import 'widgets/debt_age.dart';
import 'sheets/location_sheets.dart';
import 'widgets/subscriber_card_v3.dart';
import 'widgets/subscriber_card_mode.dart';
import 'widgets/message_exclusion_card.dart';
import 'widgets/phone_filter_head.dart';
import 'widgets/subscriber_table_row.dart';
import 'widgets/detail_pane_observer.dart';
import 'widgets/subscriber_columns.dart';
import 'widgets/subscribers_desktop_header.dart';
import '../../core/widgets/app_sheet.dart';
import '../../core/platform/desk_nav_guard.dart';
import '../desktop/desk_table_scroll.dart';
import '../../services/device_warm_service.dart';
import '../../services/vpn_now.dart';
import '../../widgets/vpn_now_bar.dart';
import '../../widgets/vpn_problems_sheet.dart';
import '../whatsapp/conn_vpn_screen.dart';
import '../whatsapp/connection_alerts_screen.dart';
import '../../services/agent_net_presence.dart';
import 'subscribers_check_screen.dart';
import 'subscriber_order.dart';
import 'subscriber_sort_prefs.dart';
import '../../services/merged_text.dart';
import '../../services/employee_visibility.dart';
import '../../services/subscriber_marks.dart';
import '../../widgets/skeleton.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// Default sort field + direction per filter — mirrors v1's
/// `_defaultSortByFilter`. Without this the 'قارب الانتهاء' chip
/// surfaced subscribers in random order; now it shows least-time-left
/// first, which is what admins actually want when triaging expiries.
const _defaultSortByFilter = <SubscriberFilter, (SortField, SortDirection)>{
  SubscriberFilter.all: (SortField.remainingDays, SortDirection.desc),
  SubscriberFilter.active: (SortField.remainingDays, SortDirection.desc),
  // Online filter: shortest session time first (just-connected → at
  // top). Subscribers without a session_time fall to the bottom via
  // the comparator's null handling.
  SubscriberFilter.online: (SortField.sessionTime, SortDirection.asc),
  SubscriberFilter.offline: (SortField.remainingDays, SortDirection.desc),
  SubscriberFilter.disabled: (SortField.username, SortDirection.asc),
  SubscriberFilter.expired: (SortField.expiration, SortDirection.desc),
  SubscriberFilter.debtors: (SortField.notes, SortDirection.asc),
  SubscriberFilter.nearExpiry: (SortField.remainingDays, SortDirection.asc),
  // "بدون نت" — الأكثر تخطّياً للانتهاء (الأقل remaining) أولاً حتى
  // الإدمن يشوف الأخطر (سحب طويل بدون اشتراك) قبل الحديث الانتهاء.
  SubscriberFilter.onlineNoPlan: (SortField.remainingDays, SortDirection.asc),
  // «مهمَل» — بلا باقة ولا انتهاء، فالفرز الوحيد ذو المعنى هو اليوزر.
  SubscriberFilter.neglected: (SortField.username, SortDirection.asc),
};

/// Subscribers list — v2 port of v1's screen with a modernized look.
/// Phase 1 covers: load, search (debounced), 8 filter chips with counts,
/// sort sheet, pagination, multi-select via long-press, bulk action bar
/// (toggle/delete wired to backend, renew deferred to Phase 5).
/// عددٌ لسطر «N مشترك • M متصل» ورأس الحاسبة: -2 «جارٍ حسابه» (التدريجيّ قبل وصول القائمة الكاملة) ⇒ «…»، وأيّ سالبٍ آخر (غير معروف)
/// ⇒ «—» — كشرائح التصفية (FilterChipsBar). ٨ ديسمبر (المالك بصورة «فايبر لنك كربلاء»): كان يُطبع «-2 مشترك • -2 متصل».
@visibleForTesting
String subscriberCountLabel(int n) => n == -2 ? '…' : n < 0 ? '—' : '$n';

class SubscribersScreen extends StatefulWidget {
  const SubscribersScreen({super.key, this.filterCmd, this.isActive});

  /// شريط العمليّات الجماعيّة (وضع التحديد) — للاختبار.
  static const bulkBarKey = ValueKey<String>('subs-bulk-bar');

  /// هل هذا التبويب مرئيّ الآن؟ (يمرّرها `MainShell`)
  ///
  /// 🐛 تدقيق أداء 2026-08-31: الاستطلاع كان محروساً بـ`_appActive`
  /// وحدها — وهي دورة حياة **التطبيق** لا رؤية التبويب. فبمجرّد فتح
  /// المشتركين مرّة (ونقرة واحدة على أيّ عدّاد في الرئيسيّة تفتحها)
  /// يظلّ يستطلع بقيّة الجلسة مهما كان التبويب المعروض: ثلاثة طلبات
  /// بلا كاش كلّ خمس ثوانٍ = 36 في الدقيقة على شبكة خلويّة، لشاشة
  /// لا يراها أحد.
  final ValueListenable<bool>? isActive;

  /// Filter command from MainShell. When dashboard KPIs are tapped the
  /// ValueNotifier fires with the desired filter and this screen
  /// applies it WITHOUT re-fetching — the list stays cached in memory
  /// so the tab switch feels instant.
  final ValueListenable<SubscriberFilter?>? filterCmd;

  @override
  State<SubscribersScreen> createState() => _SubscribersScreenState();
}

class _SubscribersScreenState extends State<SubscribersScreen>
    with WidgetsBindingObserver {
  final _searchCtrl = TextEditingController();
  Timer? _debounce;

  List<Subscriber> _all = [];
  Map<String, Map<String, dynamic>> _lastPayments = {};

  /// 2026-08-26 (tg parity): sas4Idx للمشتركين المربوطين ببوت تلغرام.
  /// نُحمّلها مرّة مع _load ونحدّثها بصمت مع polling الـ5 ثواني. الكارت
  /// يستقبلها كـbool `hasTelegram` لعرض شارة صغيرة بجنب اسم المشترك.
  Set<String> _telegramBoundIdx = const {};
  bool _loading = true;
  bool _refreshing = false;

  /// مطلب المستخدم 2026-07-12: تحديث صامت كل 5 ثواني حتى الحالة
  /// (online/offline/expiration) تبقى fresh بدون تدخّل الأدمن. الـtimer
  /// يوقفه AppLifecycle لما التطبيق يروح للـbackground حتى ما يستهلك
  /// بطارية/data بلا فائدة.
  Timer? _autoRefreshTimer;
  static const _autoRefreshInterval = Duration(seconds: 5);
  bool _appActive = true;

  // Probe wave state — set when a wave is running so the AppBar can
  // surface a small spinner. Bumped each call to invalidate any
  // in-flight wave whose list shape no longer matches.
  int _probeRunId = 0;
  /// موجة فحصٍ جارية — يقرؤها زرّ «فحص الأجهزة» وحده ليعرض دوّارته.
  /// ولا عدّاد معها: المقدار المعروض حُذف، فلا داعي لتتبّعه.
  bool _probing = false;

  /// الموجة لشاشة «الفحص العامّ» (١٠ نوفمبر — المالك: «مفروض العداد يمثل الفحص»): جاريةٌ أم انتهت، وكم فُحص من كم (تقدّمها
  /// هي)، ومن تشمل — شريطها «يفحص… 12 من 30» ثمّ «انتهى الفحص» بوقته، ومن لم يبلغه دوره «لم يُفحص بعد» لا «ما ردّ».
  final ValueNotifier<SubsWave> _waveN = ValueNotifier<SubsWave>(SubsWave.idle);

  /// آخر إيقاظٍ لبطاقات الأجهزة — لخنق تواتره أثناء الموجة.
  DateTime? _lastProbeBump;

  /// الحاسبة: نبضات الاستطلاع منذ آخر موجة — كلّ ٦٠ (٥ دقائق) موجةٌ لما قدُم ([DeviceProbeApi.needsProbe]): نافذتها
  /// تبقى مفتوحة ساعات، والهاتف يُعيد القائمة (فالموجة) كلّما رجع إليها.
  int _probeTick = 0;

  /// نبضات الاستطلاع الصامت منذ آخر طلبٍ للمتصلين — الفرديّة تعيد آخر قائمة (١٤ ديسمبر، [_fetchAndMerge]).
  int _onlineTick = 0;

  /// مطلب 2026-06-11: زر تكويل عام — true يخفي قسم الاتصال على
  /// كل البطاقات المعروضة. الـSubscriberCardV3 يلتقط الـprop عبر
  /// didUpdateWidget فيتزامن الكل لحظياً.

  String _query = '';
  SubscriberFilter _filter = SubscriberFilter.all;
  /// فايبر اكس: تبويب «الخدمة الترفيهية» (المحتوى) مقابل «الانترنت» — كبوّابتهم. افتراضاً الانترنت.
  bool _fxEntMode = false;
  SortField _sortField = SortField.remainingDays;
  SortDirection _sortDir = SortDirection.desc;

  /// «أيّام الدين» (٣٠ أكتوبر، المالك: «مدين أكثر من 30 يوماً»): تحت «مديون» — المدينون بعمرٍ أكبر من N يوماً
  /// (0 = الكلّ). القائمة الكاملة وحدها: الحساب الكبير صفحاتٌ من الخادم فلا يُصفّى محلّيّاً.
  int _debtAgedOver = 0;

  /// كم مشتركاً معروضاً الآن. يكبر بـ`_kPageStep` عند «تحميل المزيد»
  /// بدل التنقّل بين صفحات مرقّمة: القائمة نتيجة بحث لا فهرس كتاب،
  /// والمستخدم يبحث عن مشترك بعينه لا عن «الصفحة الرابعة».
  int _visibleCount = _kPageStep;

  final _scrollCtrl = ScrollController();

  /// هل انزلق الرأس الكامل خارج الشاشة؟ يحكم محتوى الشريط المثبَّت.
  bool _compactHeader = false;

  /// عتبة التبديل — أقلّ قليلاً من ارتفاع الرأس حتى يتمّ التبديل
  /// وقت اختفائه لا بعده. القيمتان المختلفتان (56 نزولاً · 40 صعوداً)
  /// تمنعان الرفرفة حين يستقرّ التمرير عند العتبة تماماً.
  void _onScroll() {
    final o = _scrollCtrl.hasClients ? _scrollCtrl.offset : 0.0;
    final next = _compactHeader ? o > 40 : o > 56;
    if (next != _compactHeader) setState(() => _compactHeader = next);
  }

  /// «^» بالشريط المختصر: الصعود للقمّة. وإن كانت القائمة في أعلاها أصلاً (قائمةٌ قصُرت) فالشرائح ترجع فوراً — كان animateTo(0)
  /// من 0 لا يحرّك شيئاً فلا يُستدعى [_onScroll] ويبقى المختصر.
  void _backToTop() {
    if (!_scrollCtrl.hasClients || _scrollCtrl.offset <= 40) {
      if (_compactHeader) setState(() => _compactHeader = false);
      return;
    }
    _scrollCtrl
        .animateTo(0, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic)
        .whenComplete(() {
      if (mounted) _onScroll();
    });
  }

  bool _selectionMode = false;
  final Set<String> _selected = {};

  static const int _kPageStep = 25;

  // ── الحسابات الكبيرة (BigSubscribersApi، ٢١ أكتوبر) ──
  // ≥ ٥٠٠٠ مشترك: لا قائمة كاملة (٨٩ ألفاً ≈ ٩٦ث كانت تُعاد كلّ ٥ ثوانٍ). الصفحة والتبويب والبحث والترتيب وفلتر المدير
  // من الخادم، والعدّادات من summary.app بتعريفات هذه الشاشة نفسها. «مديون» من notes الساس (سوبرنت)؛ شركةٌ دينها على
  // دفترنا: نصٌّ يقول لماذا (TAB_UNSUPPORTED).
  bool _big = false;

  /// «متوسّط» (BigSubscribersApi.progressiveMin–threshold) قبل وصول القائمة الكاملة: الصفحات بطريقة الكبير بلا ملخّص (لا
  /// يزاحم القائمة على ساسٍ بطيء) والشرائح «…»؛ حين تصل القائمة يعود كلّ شيءٍ كما كان (_big = false).
  bool _progressive = false;
  bool _bigDebtorsUnsupported = false;
  List<ManagerLite>? _bigManagers;
  int? _bigParentId;
  // فلتر الباقة للكبير: المعرّف من كتالوج الباقات (المفتاح = profile_id) — الساس يفلتر به
  Map<String, PackageInfo>? _bigPackages;
  int? _bigProfileId;
  List<Subscriber> _bigRows = const [];

  /// صفوفٌ قُدّمت لأنّ رقمها الثاني يطابق البحث ([_bigWa2Extras]) — تُضاف لمجموع الساس.
  int _bigExtraCount = 0;
  int _bigTotal = 0;
  int _bigLastPage = 1;
  int _bigPageLoaded = 0;
  bool _bigLoadingMore = false;
  String? _bigError;

  /// «نطاق العرض» (٨ ديسمبر — بلاغ فايبر لنك كربلاء): الخادم رفض الصفحة (409 PAGED_SCOPE — حسابٌ يخفي مدراء لا يُرقَّم) والقائمة
  /// الكاملة في الطريق (التدريجيّ) ⇒ «جارٍ التحميل» حتى تصل، لا رسالةٌ صفراء و«0 نتيجة» و«إعادة المحاولة» تعيد الرفض نفسه.
  bool _bigPagedScope = false;
  BigCounts? _bigCounts;
  int _bigGen = 0;
  int _bigTick = 0;

  // ── «رقم الهاتف» للحساب الكبير (٢٥ ديسمبر — المالك: «موافق» على تعريفه) ──
  // القائمة صفحةٌ من الساس فلا تُعدّ هنا: الخادم يعدّ لتبويب الشاشة وبحثها وفلتر مديرها/باقتها (`?phone_tab=`) والصفحة بـ`?phone=`.
  // «بلا رقم» هناك = حقل الهاتف فارغٌ بالشركة ولا رقم ثانٍ عندنا. تبويبٌ لا يرشّحه الساس مباشرةً (قارب الانتهاء، مديون، مهمَل) أو
  // عدٌّ تعذّر ⇒ الخيارات باهتةٌ بسطرٍ يقول السبب، ولا يُرسل الفلتر. خادمٌ أو شركةٌ بلا العدّادات ⇒ لا قسم أصلاً.
  BigPhoneCounts? _bigPhone;

  /// لأيّ تبويبٍ وبحثٍ ومديرٍ وباقةٍ هي [_bigPhone] ([_bigPhoneKeyNow] لحظة طلبها).
  String? _bigPhoneKey;

  /// الخادم (أو شركة الصفحة) بلا هذه العدّادات ⇒ لا قسم للفلتر في هذه الجلسة.
  bool _bigPhoneAbsent = false;

  /// وصل من الخادم جوابٌ بالعدّادات مرّةً (أيّاً كان) ⇒ يعدّ لهذا الحساب، فيُعرض القسم. قبله لا قسم ولا زرّ (لا شيء يظهر ثمّ يختفي).
  bool _bigPhoneSeen = false;

  /// الفلتر الذي أُرسل مع الصفحة الأولى — «تحميل المزيد» يكمل به نفسه.
  String? _bigPhoneSent;

  /// تُعاد ورقة «تصفية القائمة» المفتوحة حين تصل العدّادات.
  final ValueNotifier<int> _bigPhoneTick = ValueNotifier<int>(0);

  String get _bigPhoneKeyNow => '${_bigTab(_filter)}|${_query.trim()}|${_bigParentId ?? ''}|${_bigProfileId ?? ''}';

  /// تُسأل له العدّادات: حسابٌ كبير (لا المتوسّط قبل قائمته، ولا «كل الشركات»)، يرى الهواتف (وعمودها بجدول الحاسبة)، وخادمٌ لم يقل
  /// إنّه بلاها.
  bool get _bigPhoneAsk =>
      _big &&
      !_progressive &&
      !_mergedOn &&
      !_bigPhoneAbsent &&
      PhoneFilters.shownFor(
        big: true,
        bigServer: true,
        table: _tableMode,
        phoneColumn: SubscriberColumnPrefs.layout.value.any((e) => e.$1 == SubCol.phone && e.$2),
      );

  /// يُعرض له الفلتر: تُسأل له، وقد أجاب الخادم بها مرّة.
  bool get _bigPhoneEligible => _bigPhoneAsk && _bigPhoneSeen;

  /// عدّادات الشاشة الحاليّة نفسها (لا تبويبٍ سابق) — null قبل وصولها.
  BigPhoneCounts? get _bigPhoneNow => _bigPhoneKey == _bigPhoneKeyNow ? _bigPhone : null;

  bool get _bigPhoneUsable => _bigPhoneEligible && (_bigPhoneNow?.usable ?? false);

  /// عند فتح الورقة أو قائمة رأس العمود: تُسأل العدّادات إن لم تصل لتبويب الشاشة، أو تعذّر طلبها (محاولةٌ جديدة لا «تعذّر» دائم).
  void _bigPhoneOnOpen() {
    if (_bigPhoneAsk && (_bigPhoneNow == null || _bigPhoneNow!.requestFailed)) unawaited(_loadBigPhone());
  }

  /// عدّادات فلتر الهاتف لتبويب الشاشة وبحثها. ردٌّ وصل بعد تغيير التبويب/البحث لا يُكتب (طلبُ المفتاح الجديد يكتب).
  Future<void> _loadBigPhone() async {
    final key = _bigPhoneKeyNow;
    final c = await BigSubscribersApi.phoneCounts(
        tab: _bigTab(_filter), query: _query, parentId: _bigParentId, profileId: _bigProfileId);
    if (!mounted || key != _bigPhoneKeyNow) return;
    setState(() {
      _bigPhone = c;
      _bigPhoneKey = key;
      if (c == null) {
        _bigPhoneAbsent = true;
      } else if (!c.requestFailed) {
        _bigPhoneSeen = true;
      }
    });
    _bigPhoneTick.value++;
  }

  // ── «كل الشركات» (MergedMode، ٢١ أكتوبر): قوائم شركات الحساب مدموجةً (MergedSubscribers) — كلّ صفٍّ بشركته
  // (Subscriber.companyKey)، والفلاتر والعدّادات والبحث كالوضع العاديّ على الصفوف المدموجة. التحديد الجماعيّ للشركة وحدها.
  MergedListResult? _merged;
  int _mergedTick = 0;
  /// نبضةٌ صامتة جارية — التالية تتخطّى حتى تنتهي (لا تراكم على ساسٍ بطيء).
  bool _silentBusy = false;

  /// تحميلٌ أحدث يغلب ردّ تحميلٍ أقدم (القائمة ثمّ جلساتها ردّان منفصلان).
  int _mergedGen = 0;

  /// «كل الشركات»: آخر الدفعات وارتباطات تلغرام لكلّ شركة — موجَّهةً بمعرّف مديرها، لا من الشركة المفتوحة (يوزرٌ أو idx
  /// يتكرّر بين شركتين فيُلصق بصفٍّ ما ليس له). تُجلب مع القائمة وكلّ ٥ دقائق على الأكثر.
  final Map<String, Map<String, Map<String, dynamic>>> _mergedPayments = {};
  final Map<String, Set<String>> _mergedTelegram = {};
  DateTime? _mergedSideAt;
  bool get _mergedOn => MergedMode.active.value;
  static const int _kBigPageSize = 50;

  String _bigTab(SubscriberFilter f) => switch (f) {
        SubscriberFilter.all => 'all',
        SubscriberFilter.active => 'active_all',
        SubscriberFilter.online => 'online_all',
        SubscriberFilter.offline => 'offline',
        SubscriberFilter.disabled => 'disabled',
        SubscriberFilter.expired => 'expired_all',
        SubscriberFilter.debtors => 'debtors',
        SubscriberFilter.nearExpiry => 'near_expiry',
        SubscriberFilter.onlineNoPlan => 'online_no_plan',
        SubscriberFilter.neglected => 'neglected',
      };

  /// ما يرتّب به الساس: الباقي والانتهاء بالانتهاء (الترتيب نفسه)، واليوزر والاسم كما هما؛ وغيرها ⇒ اليوزر.
  String? get _bigSort => switch (_sortField) {
        SortField.remainingDays || SortField.expiration => 'expiration',
        SortField.username => 'username',
        SortField.firstname => 'firstname',
        _ => null,
      };

  String get _bigDir => _sortDir == SortDirection.asc ? 'asc' : 'desc';

  /// الصفحة الأولى للتبويب الحاليّ + العدّادات. جيلٌ لكلّ طلب: ردٌّ وصل بعد تغيير التبويب/البحث لا يُكتب.
  /// [fresh]: السحب للتحديث وبعد عمليّة — العدّادات بلا ذاكرة الـ٢٠ثانية.
  Future<void> _bigReload({bool fresh = false}) async {
    final gen = ++_bigGen;
    final tab = _bigTab(_filter);
    final countsF = _progressive
        ? Future<BigCounts?>.value(null)
        : BigSubscribersApi.summary(parentId: _bigParentId, profileId: _bigProfileId, fresh: fresh);
    // «رقم الهاتف»: عدّاداته لمفتاحٍ جديد (تبويب/بحث/مدير/باقة) ومع التحديث — وحين الفلتر مختارٌ تُنتظر قبل الصفحة (لا صفحة بلا
    // الفلتر ثمّ تتبدّل)، ويُرسل الفلتر حين قال الخادم إنّ التبويب يدعمه وحده.
    String? phone;
    if (_bigPhoneAsk) {
      if (_bigPhoneKey != _bigPhoneKeyNow || fresh || _phoneFilter != null) {
        final f = _loadBigPhone();
        if (_phoneFilter != null) {
          await f;
          if (!mounted || gen != _bigGen) return;
        } else {
          unawaited(f);
        }
      }
      if (_phoneFilter != null && _bigPhoneUsable) phone = _phoneFilter!.name;
    }
    _bigPhoneSent = phone;
    try {
      final p = await BigSubscribersApi.page(
          page: 1, size: _kBigPageSize, tab: tab, query: _query, sort: _bigSort, dir: _bigDir,
          parentId: _bigParentId, profileId: _bigProfileId, phone: phone);
      // من يطابقه «الرقم الثاني» يُقدَّم بلا فلتر الهاتف وحده (لا صفٌّ من خارج ما رشّحه الخادم)
      final extra = phone == null ? await _bigWa2Extras(p.rows) : const <Subscriber>[];
      final c = await countsF;
      if (!mounted || gen != _bigGen) return;
      setState(() {
        _bigRows = [...extra, ...p.rows];
        _bigExtraCount = extra.length;
        _bigTotal = p.total + extra.length;
        _bigLastPage = p.lastPage;
        _bigPageLoaded = 1;
        _bigLoadingMore = false;
        _bigError = null;
        _bigPagedScope = false;
        _bigDebtorsUnsupported = false;
        _bigCounts = c ?? _bigCounts;
      });
      _bigSoonIfPending(c);
      _runProbeWave();
    } on BigListException catch (e) {
      if (phone != null && (e.code == 'PHONE_FILTER_UNSUPPORTED' || e.code == 'PHONE_FILTER_UNAVAILABLE')) {
        // الخادم رفض الفلتر بعد أن قبلته عدّاداته (تغيّرٌ بينهما): يُرفع ويُقال، وتُعاد القائمة بلاه والعدّادات من جديد
        if (!mounted || gen != _bigGen) return;
        _phoneFilter = null;
        _bigPhoneKey = null;
        showSheetSnack(context, e.message, isError: true);
        return _bigReload();
      }
      final c = await countsF;
      if (!mounted || gen != _bigGen) return;
      // صفوف التبويب السابق لا تبقى تحت رسالة التبويب الجديد
      final unsupported = e.code == 'TAB_UNSUPPORTED';
      // نطاق العرض والقائمة الكاملة في الطريق (التدريجيّ): ليس عطلاً ⇒ لا رسالة (الشاشة «جارٍ التحميل» — _loadProgressively)
      final pagedScope = e.code == 'PAGED_SCOPE' && _progressive;
      setState(() {
        _bigRows = const [];
        _bigExtraCount = 0;
        _bigTotal = 0;
        _bigLastPage = 1;
        _bigPageLoaded = 0;
        _bigLoadingMore = false;
        _bigDebtorsUnsupported = unsupported;
        _bigPagedScope = pagedScope;
        _bigError = unsupported || pagedScope ? null : e.message;
        _bigCounts = c ?? _bigCounts;
      });
    }
  }

  /// الحساب الكبير: بحث الساس لا يعرف «الرقم الثاني» (على خادمنا) ⇒ من يطابقه رقمه الثاني ولم يأتِ به الساس يُجلب بيوزره
  /// ويُقدَّم (١ ديسمبر). تبويب «الكلّ» بلا فلتر مديرٍ أو باقةٍ وحده — غيره لا تُعرف حال الصفّ فيه بلا الساس. ١٠ على الأكثر.
  Future<List<Subscriber>> _bigWa2Extras(List<Subscriber> rows) async {
    final digits = PhoneSearch.digitsOf(_query);
    if (digits.length < PhoneSearch.minDigits ||
        _filter != SubscriberFilter.all ||
        _bigParentId != null ||
        _bigProfileId != null) {
      return const [];
    }
    return SubscriberContactsIndex.bigExtras(digits, rows);
  }

  /// عدد المدينين يُحسب في الخادم أوّل مرّة (قراءة قطعتهم كلّها، دقيقةٌ أو اثنتان لـ٨٩ ألفاً) — نسأل بعد ١٥ثانية لا دقيقة.
  void _bigSoonIfPending(BigCounts? c) {
    if (c != null && c.debtorsPending) _bigTick = 9;
  }

  int? _bigPackageId(String? name) {
    if (name == null) return null;
    for (final e in (_bigPackages ?? const <String, PackageInfo>{}).entries) {
      if (e.value.name == name) return int.tryParse(e.key);
    }
    return null;
  }

  int? _bigManagerId(String? username) {
    if (username == null) return null;
    for (final m in _bigManagers ?? const <ManagerLite>[]) {
      if (m.username == username) return m.id;
    }
    return null;
  }

  /// «تحميل المزيد» = الصفحة التالية من الخادم (بلا تكرار صفٍّ ظهر).
  Future<void> _loadBigMore() async {
    if (_bigLoadingMore || _bigPageLoaded >= _bigLastPage) return;
    final gen = _bigGen;
    setState(() => _bigLoadingMore = true);
    try {
      final p = await BigSubscribersApi.page(
          page: _bigPageLoaded + 1,
          size: _kBigPageSize,
          tab: _bigTab(_filter),
          query: _query,
          sort: _bigSort,
          dir: _bigDir,
          parentId: _bigParentId,
          profileId: _bigProfileId,
          phone: _bigPhoneSent);
      if (!mounted || gen != _bigGen) return;
      final seen = _bigRows.map((s) => s.idx ?? s.username).toSet();
      setState(() {
        _bigRows = [..._bigRows, ...p.rows.where((s) => !seen.contains(s.idx ?? s.username))];
        _bigTotal = p.total + _bigExtraCount;
        _bigLastPage = p.lastPage;
        _bigPageLoaded += 1;
        _bigLoadingMore = false;
      });
    } on BigListException catch (e) {
      if (!mounted || gen != _bigGen) return;
      setState(() {
        _bigLoadingMore = false;
        _bigError = e.message;
      });
    }
  }

  /// عدّادات الشرائح للحساب الكبير — «مديون» غير معروف -1 ⇒ «—» (لا صفر)، وجارٍ حسابه -2 ⇒ «…».
  Map<SubscriberFilter, int> _bigCountsMap() {
    // المتوسّط قبل القائمة: العدّادات منها حين تصل (لا أرقامٌ تتبدّل)
    if (_progressive) return {for (final f in SubscriberFilter.values) f: -2};
    final c = _bigCounts;
    if (c == null) return const {SubscriberFilter.debtors: -1};
    return {
      SubscriberFilter.all: c.all,
      SubscriberFilter.active: c.active,
      SubscriberFilter.online: c.online,
      SubscriberFilter.offline: c.offline,
      SubscriberFilter.disabled: c.disabled,
      SubscriberFilter.expired: c.expired,
      SubscriberFilter.debtors: c.debtors ?? (c.debtorsPending ? -2 : -1),
      SubscriberFilter.nearExpiry: c.nearExpiry,
      SubscriberFilter.onlineNoPlan: c.onlineNoPlan,
      SubscriberFilter.neglected: 0,
    };
  }

  @override
  void initState() {
    super.initState();
    // «حالة تطبيق المشترك» (١٠ ديسمبر): فلترٌ ثانٍ «تطبيق MyServices» — اللقطة المشتركة تعيد البناء حين تصل
    AppStatusStore.current.addListener(_onAppStatus);
    AppStatusStore.companyTick.addListener(_onAppStatus);
    AppStatusStore.load();
    // ٥ نوفمبر: «خارج شبكتك» بعيّنةٍ واحدة بعد لحظة (لا ثلاث جولات) — والحال مشتركةٌ مع قسم الأجهزة
    _netTimer = Timer(const Duration(milliseconds: 1500), _checkNet);
    AgentNetPresence.state.addListener(_onPresence);
    VpnNow.mode.addListener(_onVpnMode);
    VpnNow.route().then((r) {
      if (mounted) setState(() => _vpnLinked = r?.linked == true);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncVpnAttach());
    _scrollCtrl.addListener(_onScroll);
    WidgetsBinding.instance.addObserver(this);
    _filter = widget.filterCmd?.value ?? SubscriberFilter.all;
    _applySortFor(_filter);
    // أعمدة الحاسبة لكلّ تبويب (١٧ ديسمبر) — قبل أن يُرسم شيء، فلا مستمع يُبلَّغ بعد.
    SubscriberColumnPrefs.useCard(_filter);
    widget.filterCmd?.addListener(_onFilterCmd);
    // Re-fetch whenever any operation anywhere in the app mutates a
    // subscriber (activate / extend / disconnect / toggle / delete /
    // bulk action). Mirrors v1's notifier pattern.
    SubscriberEvents.dataChanged.addListener(_onDataChanged);
    MergedMode.active.addListener(_onMergedModeChanged);
    MergedMode.focus.addListener(_onMergedFocus);
    VpnNow.mergedScope = _vpnMergedScope;
    PermissionsService.changes.addListener(_onPermsChanged);
    // «المستثنون من الرسائل» (١٤ نوفمبر): قائمة الصفحة المفتوحة — للجرس المشطوب بجنب الاسم وزرّ الجماعيّ؛ تُرسم حين تصل وحين تتغيّر
    // (تُقرأ مع القائمة في [_load]). «كل الشركات» (١٥ نوفمبر): قائمة كلّ شركةٍ بمفتاحها (تُقرأ مع القائمة المدموجة في [_loadMerged]).
    MessageExclusionsState.changes.addListener(_onMessagesMutedChanged);
    SubscriberColumnPrefs.layout.addListener(_onColumnsChanged);
    SubscriberColumnPrefs.widths.addListener(_onColumnsChanged);
    // قراءةٌ وصلت بعد سقف فحصها تُحفظ ⇒ توقظ البطاقات والجدول كقراءة الموجة.
    DeviceProbeApi.onLateResult = DeviceProbeBus.bump;
    _wasLocked = _locked;
    if (!_locked) _load();
    // حدود «تنبيه المشترك» — شريط المشكلة يعمل بالافتراضيّات حتّى تصل
    // حدود المدير، ثمّ يُعاد رسمه وحده عبر `ConnectionAlertSettings.current`.
    // والمقفل لا يطلبها: لا قائمة يُرسم عليها شريط.
    if (!_locked) ConnectionAlertSettings.ensureLoaded();
    _searchCtrl.addListener(_onSearchChanged);
    widget.isActive?.addListener(_onActiveChanged);
    // «عرض الاستهلاك» (شيت الترتيب) — يُعاد رسم الكارتات بسطرها أو بدونه.
    UsagePrefs.enabled.addListener(_onUsagePref);
    // «عرض المشتركين» (١٥ ديسمبر): الكارت · متوسط · مختصر — يتبدّل فوراً (ولو من ورقة الترتيب فوق القائمة).
    SubscriberCardModePref.mode.addListener(_onUsagePref);
    // «الفري بكل النظام» (١٥ ديسمبر): يوزر الفري يُعرض بـ«مدفوع حتى» وشارة «فري» — يُعاد الرسم حين تصل قائمة الفري أو تتغيّر (بيعٌ أو تعديل)
    if (!_locked) FreeUsersState.gate.addListener(_onUsagePref);
    // «الرقم الثاني» لمشتركي الصفحة: البحث به وخانة الهاتف بالجدول تُعاد حين يصل أو يتغيّر
    SubscriberContactsIndex.version.addListener(_onContactsIndex);
    _startAutoRefresh();
  }

  void _onUsagePref() {
    if (mounted) setState(() {});
  }

  /// «الرقم الثاني» وصل أو تغيّر: القائمة (البحث به) وخانة الهاتف بالجدول تُعاد؛ والكبير يُعاد بحثه إن كان برقم.
  void _onContactsIndex() {
    if (!mounted) return;
    setState(() {});
    if (_big && PhoneSearch.digitsOf(_query).length >= PhoneSearch.minDigits) _bigReload();
  }

  /// بلا `subscribers.view`: التبويب يبقى في مكانه وشاشته إطارٌ مقفل —
  /// **بلا أيّ نداء** (بلاغ ٢٠٢٦-١٠-١٤). كان `_load` يُطلق `v2/subscribers`
  /// فيردّه الخادم 403 وتبقى الشاشة دوّارةً بيضاء أبداً. والمالك لا يُقفل:
  /// `Perms.has` صحيحةٌ له دائماً.
  bool get _locked => !Perms.has('subscribers.view');
  bool _wasLocked = false;

  /// مفتاحٌ مُنح أثناء الجلسة (تحديث `/me`): يبدأ التحميل والاستطلاع الآن.
  void _onMessagesMutedChanged() {
    if (mounted) setState(() {});
  }

  /// «المستثنون من الرسائل»: صفٌّ أوقف الوكيل رسائله في شركته — صفّ «كل الشركات» بقائمة شركته (مفتاحه)، وغيره بالصفحة المفتوحة.
  bool _messagesMuted(Subscriber s) => MessageExclusionsState.ofRow(s.companyKey, s.username) != null;

  void _onPermsChanged() {
    if (!mounted) return;
    final locked = _locked;
    if (locked == _wasLocked) return;
    _wasLocked = locked;
    if (locked) {
      _autoRefreshTimer?.cancel();
      setState(() {});
    } else {
      ConnectionAlertSettings.ensureLoaded();
      _load();
      _startAutoRefresh();
    }
  }

  /// Timer صامت — يفجّر _silentRefresh كل 5 ثواني ما دام التطبيق active.
  /// نلغي ونعيد التشغيل عند resume، ونوقف تماماً في pause/inactive.
  /// الشاشة حيّة **ومرئيّة** معاً.
  bool get _mayRefresh => widget.isActive?.value ?? true;

  // ── «أنت خارج شبكتك» (٥ نوفمبر — المالك: «من يتحسس النظام هو مو ضمن الشبكة… يطلع له فد هنت صغير» ثمّ «فكر باحترافيه اكثر») ──
  // الحال مشتركةٌ مع قسم الأجهزة ([AgentNetPresence]): عيّنةٌ واحدة (عناوين خاصّة: ما ردّ سابقاً + متّصلون الآن) تقرّر فوراً، وتُعاد
  // كلّ دقيقتين والقسم ظاهر. الفحص عبر الـVPN لا يبدأ إلّا بضغطة: «فحص الآن» بالهنت، أو «فحص عبر VPN» من زرّ الرادار.
  Timer? _netTimer;
  bool _vpnLinked = false;
  bool _vpnAttached = false;
  bool get _offNet => AgentNetPresence.isOff;
  void _onPresence() {
    if (mounted) setState(() {});
  }

  /// «وضع VPN» شُغّل أو أُطفئ ⇒ إعادة رسم (الزرّ والقراءات)؛ الرجوع للمباشر ⇒ موجةٌ من الموبايل لمن قدمت قراءته.
  void _onVpnMode() {
    if (!mounted) return;
    setState(() {});
    if (!VpnNow.mode.value && _mayRefresh) _runProbeWave();
  }

  /// القسم ظاهر ⇒ «وضع VPN» يحدّث مشتركيه؛ مختفٍ ⇒ لا.
  void _syncVpnAttach() {
    final want = mounted && _mayRefresh;
    if (want && !_vpnAttached) {
      _vpnAttached = true;
      VpnNow.attach(VpnNowKind.subscribers);
    } else if (!want && _vpnAttached) {
      _vpnAttached = false;
      VpnNow.detach(VpnNowKind.subscribers);
    }
  }

  /// زرّ VPN بالرأس: لمن له طريق VPN — ظاهرٌ دائماً (١١ نوفمبر — المالك: «ينخدع البرنامج اني هسه مو على شبكه بس يشوف اي ايبي
  /// من ضمن شبكتي حتى لو وهمي يروح الزر… تبقي زر يظهر حتى الوكيل مخير بالنقر ويفحص»). كان يختفي و«على شبكتك».
  // مشتركو الوطنيّ/فايبر اكس على شبكة الشركة ⇒ لا زرّ «وضع VPN» بقسمهم (الخادم بـ«الطريق»: subscribers=false — ٦ نوفمبر)
  bool get _vpnButton => _vpnLinked && VpnNow.subscribersOk && PermissionsService.subsCheckVpn;

  void _toggleVpn() => VpnNow.mode.value ? VpnNow.exitMode() : VpnNow.enterMode(from: VpnNowKind.subscribers);

  Future<void> _checkNet() async {
    _netTimer?.cancel();
    if (!mounted) return;
    // يقيس ويبلّغ الحال المشتركة — و«وضع VPN» له حارسه (كلّ ٢٠ث)
    if (_mayRefresh && !VpnNow.mode.value) await DeviceWarmService.onAgentNetwork();
    if (!mounted) return;
    _netTimer = Timer(const Duration(minutes: 2), _checkNet);
  }

  /// الرادار = «الفحص العامّ» (٨ نوفمبر — المالك: «أ»): تقريرٌ فوريّ من قراءات الكارتات، والموجة تعيد القديم وحده (خفيف)؛ عبر
  /// الـVPN من فحص الخادم. على الشبكة أو عبر VPN بصلاحيّة كلٍّ منهما للموظّف (الاثنان مطفآن ⇒ لا زرّ).
  Future<void> _onRadar() async {
    final net = PermissionsService.subsCheckNet;
    final vpn = PermissionsService.subsCheckVpn;
    // «كل الشركات» (٨ نوفمبر — المالك: «مايعرض مثل الاجهزه مشتركين كل شركه ونتيجه فحوصاتهم… ايرث لنك رابطلها vpn والسوبرنت
    // تشتغل لوكل»): كلّ شركةٍ بطريقها كـ«الفحص الشامل» — المفتوحة من شبكتك (إن أُذن لك وكنت عليها)، وغيرها عبر VPN شركتها.
    final merged = _merged;
    if (_mergedOn && merged != null) {
      if (!net && !vpn) return showNoPermission(context, message: tl('الفحص العامّ غير مفعّل لك — اطلبه من مديرك'));
      final focus = MergedMode.focused?.key;
      final companies = [
        for (final p in merged.parts)
          if ((p.rows ?? const <Subscriber>[]).isNotEmpty && (focus == null || p.company.key == focus)) p.company,
      ];
      final openAdmin = await MergedMode.openAdminId();
      if (!mounted) return;
      final open = openAdmin == null || openAdmin.isEmpty
          ? null
          : companies.where((c) => c.adminId.trim() == openAdmin).firstOrNull;
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => SubscribersCheckScreen(
          subscribers: () => _all,
          viaVpn: VpnNow.mode.value || _offNet || !net,
          wave: _waveN,
          // الفتح و«تحديث» والموجة جارية (الرادار يُفتح أثناءها — ١٠ نوفمبر): تبقى هي — موجةٌ جديدة تترك الجارية
          // ([_probeRunId]) فيرجع العدّاد صفراً
          onRefreshStale: () {
            if (!_probing) _runProbeWave();
          },
          onForceAll: () => _runProbeWave(force: true),
          companies: companies,
          openCompany: open?.key,
          vpnAllowed: vpn,
        ),
      ));
      return;
    }
    var viaVpn = VpnNow.mode.value || (_offNet && _vpnLinked);
    // «عبر VPN» وحده ⇒ عبر الـVPN ولو على شبكته
    if (!viaVpn && !net && vpn && _vpnLinked) viaVpn = true;
    if (viaVpn && !vpn) {
      return showNoPermission(context,
          message: net ? tl('الفحص العامّ عبر VPN غير مفعّل لك — يعمل وأنت على الشبكة') : tl('الفحص العامّ غير مفعّل لك — اطلبه من مديرك'));
    }
    if (!viaVpn && !net) {
      return showNoPermission(context,
          message: vpn ? tl('الفحص العامّ على الشبكة غير مفعّل لك — يعمل عبر VPN، اربطه أوّلاً') : tl('الفحص العامّ غير مفعّل لك — اطلبه من مديرك'));
    }
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SubscribersCheckScreen(
        subscribers: () => _big ? _bigRows : _all,
        viaVpn: viaVpn,
        wave: _waveN,
        onRefreshStale: () {
          if (!_probing) _runProbeWave();
        },
        onForceAll: () => _runProbeWave(force: true),
        big: _big,
      ),
    ));
  }

  /// زرّ الفحص العامّ للموظّف: على الشبكة أو عبر VPN (الاثنان مطفآن ⇒ يختفي — المالك ٨ نوفمبر).
  /// «فحص الأجهزة» (الرادار): بمفتاحَي الفحص — ولا يظهر لجلسة المشروع الوطنيّ (لا أجهزة مشتركين تُفحص؛ «كل الشركات» ببقيّة شركاتها كما كان).
  bool get _scanAllowed =>
      (PermissionsService.subsCheckNet || PermissionsService.subsCheckVpn) && !(sessionHasNoSubscriberDevices && !_mergedOn);

  Future<void> _openVpnPage() async {
    if (!PermissionsService.canLinkVpn) return showNoPermission(context, action: true);
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ConnVpnScreen()));
    unawaited(VpnNow.route(force: true));
  }

  void _openConnAlerts() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ConnectionAlertsScreen()));
  }

  /// «المشاكل» من شريط الـVPN: المشتركون بمشاكلهم (لا القسم) — والقسم تحتها.
  void _showVpnProblems() => showVpnProblemsSheet(context, subscribers: _all, onOpen: _openDetail, onSection: _openConnAlerts);

  void _onActiveChanged() {
    _syncVpnAttach();
    if (_locked) return;
    if (_mayRefresh) {
      // ٥ نوفمبر: العودة للقسم والحال مجهولة/قديمة ⇒ عيّنة «على شبكتك؟» الآن (لا انتظار دورة الدقيقتين)
      if (AgentNetPresence.current == NetPresence.unknown) unawaited(_checkNet());
      _startAutoRefresh();
      // تحديث فوري عند العودة: القيم قد تكون قديمة بدقائق. ولو وصل
      // حدث تغيير أثناء الاختفاء نُنفّذ تحديثاً كاملاً لا صامتاً.
      if (!_refreshing && !_loading) {
        if (_dataStale) {
          _refresh();
        } else {
          _silentRefresh();
        }
      }
    } else {
      _autoRefreshTimer?.cancel();
    }
  }

  void _startAutoRefresh() {
    _autoRefreshTimer?.cancel();
    // ⚠️ الحارس هنا لا عند الاستدعاء: ثلاثة مسارات تستدعيها
    // (initState · didChangeAppLifecycleState · _onActiveChanged)،
    // ونسيانه في واحدة يعيد الاستنزاف كاملاً. والمقفل لا يستطلع شيئاً.
    if (!_mayRefresh || _locked) return;
    _autoRefreshTimer = Timer.periodic(_autoRefreshInterval, (_) {
      if (!mounted || !_appActive) return;
      // نتفادى overlap مع pull-to-refresh أو _load الأولي. نستخدم
      // نافذة زمنية بدل قفل صريح — لو حصل sync أثناء poll، الـpoll
      // يتخطّى ويأخذ الدور التالي بعد 5 ثواني.
      if (_refreshing || _loading) return;
      // شبكة الأمان: لو أفلتت كلّ المسارات الأخرى، النبضة تلتقط الفارق
      // خلال خمس ثوانٍ. `_refresh` لا `_silentRefresh` لأنّ الأخيرة
      // تمرّ بكاش الـ45 ثانية فقد تُعيد اللقطة القديمة نفسها.
      if (_dataStale) {
        _refresh();
        return;
      }
      _silentRefresh();
    });
  }

  Future<void> _silentRefresh() async {
    // «كل الشركات»: قوائم الشركات كلّ دقيقة (لا كلّ ٥ ثوانٍ — نداءٌ ثقيل لكلّ شركة)
    if (_mergedOn) {
      if (++_mergedTick % 12 != 0) return;
      await _loadMerged();
      return;
    }
    if (_big) {
      // المتوسّط: القائمة الكاملة في الطريق — هي التحديث
      if (_progressive) return;
      // الكبير: لا قائمة كاملة ولا قائمة متصلين (عشرات الآلاف) كلّ ٥ ثوانٍ — العدّادات وحدها كلّ دقيقة. الصفوف تتحدّث
      // بالسحب أو بعد كلّ عمليّة (SubscriberEvents) — لا قفزة إلى الصفحة الأولى تحت إصبع من مرّر.
      if (++_bigTick % 12 != 0) return;
      final c = await BigSubscribersApi.summary(parentId: _bigParentId, profileId: _bigProfileId);
      if (!mounted || c == null) return;
      setState(() {
        _bigCounts = c;
        // «مديون» بلا بحث: مجموع التبويب = العدّ الدقيق حين يكتمل (الصفحة تعطي حجم القطعة قبله)
        if (_filter == SubscriberFilter.debtors && _query.trim().isEmpty && c.debtors != null) _bigTotal = c.debtors!;
      });
      _bigSoonIfPending(c);
      return;
    }
    // لا نُفعّل _refreshing حتى ما تظهر أي مؤشرات UI — تحديث خفي بالكامل.
    // _fetchAndMerge يستفيد من cache الـ45 ثانية على قائمة المشتركين لكن
    // يجيب online status حديث في كل مرة (loadOnline لا يُخزَّن).
    //
    // لا نبضة فوق نبضة (١٣ نوفمبر — بلاغ «فايبر لنك كربلاء»): على ساسٍ بطيء
    // يأخذ الجلب ٢٠ثانية فأكثر، فكانت كلّ ٥ثوانٍ تبدأ جولةٌ جديدة والسابقة
    // ما زالت تنتظر — طلباتٌ تتراكم على سيرفر الشركة فيزداد بطئاً. النبضة
    // التالية بعد انتهاء الجارية.
    if (_silentBusy) return;
    _silentBusy = true;
    try {
      await _fetchAndMerge(quiet: true);
      // ⚠️ بلا هذا السطر يُدفع ثمن الاستطلاع كاملاً بلا أثر:
      // `_fetchAndMerge` يُسند `_all = merged` بلا `setState`، فالحالة
      // الحيّة (متصل/منتهي) لا تُرسَم حتّى يقع `setState` من سبب آخر.
      // أي أنّ الحلقة كانت تعمل على الفراغ منذ إنشائها.
      if (mounted) setState(() {});
      if (mounted && AppPlatform.isDesktop && ++_probeTick % 60 == 0 && !_probing) _runProbeWave();
    } catch (_) {
      // silent — لا نُشوّش المستخدم بأخطاء polling. الـpull-to-refresh
      // يُعيد المحاولة صريحاً لو الاتصال انقطع.
    } finally {
      _silentBusy = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // على الحاسبة (ويندوز/ماك) النافذة كثيراً «inactive» — ظاهرةٌ لكنّها ليست
    // المركَّز عليها — والمستخدم يراقب القائمة وهو يعمل بنافذةٍ أخرى؛ فنُبقي الاستطلاع
    // حيّاً حتى لا تتجمّد حالة الاتصال/الجلسة بصفحة المشتركين. على الهاتف resumed
    // وحده = مُستعمَل.
    _appActive = state == AppLifecycleState.resumed ||
        (AppPlatform.isDesktop && state == AppLifecycleState.inactive);
    if (_appActive) {
      // عند الرجوع من الـbackground: refresh فوري + إعادة تشغيل timer.
      // Timer.periodic لا يُلغى تلقائياً في pause، بس رح يتخطّى بسبب
      // _appActive check — نُعيد التأكيد بإعادة الإنشاء.
      _startAutoRefresh();
      if (!_refreshing && !_loading && !_locked) _silentRefresh();
    }
    super.didChangeAppLifecycleState(state);
  }

  /// آخر نسخة بيانات رآها هذا الشاشة.
  ///
  /// 🐛 بلاغ 2026-08-31: «الداش بورد يتحدث تلقائي فقط المشتركون الا
  /// رفرش». الرئيسيّة مستمعها بلا بوّابة فتُحدَّث فوراً؛ وهذه بوّبتُها
  /// أمس لمنع `setState` على تبويب مخفيّ، فصار التحديث معلَّقاً على
  /// سلسلة أحداث (تغيّر الراية ← المستمع ← العلم) — وأيّ حلقة تُفلت
  /// تعني بياناتٍ بائتة إلى الأبد.
  ///
  /// الختم يقلب المنطق: بدل «تذكّر أن تُحدّث» صار «قارن ما رأيتَه بما
  /// هو موجود». المقارنة تصحّ من أيّ مسار — عودة التبويب أو نبضة
  /// الاستطلاع — فالتقارب مضمون خلال خمس ثوانٍ على أسوأ تقدير، لا
  /// معلَّقاً على حدثٍ قد لا يقع.
  int _seenDataVersion = SubscriberEvents.dataChanged.value;

  /// هل تغيّرت البيانات منذ آخر تحميل لهذه الشاشة؟
  bool get _dataStale => SubscriberEvents.dataChanged.value != _seenDataVersion;

  void _markDataSeen() => _seenDataVersion = SubscriberEvents.dataChanged.value;

  void _onDataChanged() {
    if (!mounted) return;
    // ⚠️ لا `setState` على تبويب مخفيّ.
    //
    // `SubscriberEvents.dataChanged` مُنبّه على مستوى العمليّة: أيّ
    // عمليّة في **أيّ** شاشة تُطلقه (شحن رصيد مدير مثلاً)، فتُعيد هذه
    // الشاشة البناء وهي غير مرئيّة داخل `IndexedStack`. وذلك يُفرّغ
    // `parentData` للدلالات عبر شجرتها بلا إعادة إسناد — راجع تعليق
    // `lazyTabChildren` في main_shell.
    //
    // ولا تضيع البيانات: العلم يُستهلك في `_onActiveChanged` لحظة
    // العودة، فيُحدَّث ما تراه قبل أن تراه.
    // مخفيّ ⇒ لا نفعل شيئاً ولا نختم. الفارق بين الختمين هو ما
    // يلتقطه أوّل مسارٍ يعود إلى الرؤية.
    if (!_mayRefresh || _locked) return;
    _refresh();
  }

  /// Called when MainShell pushes a new filter via the notifier. Reset
  /// paging + apply v1's default sort for the new filter so the user
  /// sees the relevant rows up top (e.g. tapping the dashboard's
  /// 'قارب الانتهاء' KPI surfaces least-time-left first).
  void _onFilterCmd() {
    final next = widget.filterCmd?.value;
    if (next == null || next == _filter) return;
    setState(() {
      _clearSearchForSectionChange();
      _filter = next;
      _applySortFor(next);
      _visibleCount = _kPageStep;
    });
    SubscriberColumnPrefs.useCard(next);
    if (_big) _bigReload();
  }

  /// ترتيب التبويب: آخر ما اختاره الوكيل له بهذا الجهاز (SubscriberSortPrefs — ٣٠ نوفمبر: «يرجع على آخر ترتيب هو مرتبه»)،
  /// وإلّا افتراضه.
  void _applySortFor(SubscriberFilter f) {
    final d = SubscriberSortPrefs.of(f) ?? _defaultSortByFilter[f];
    if (d == null) return;
    _sortField = d.$1;
    _sortDir = d.$2;
  }

  @override
  void dispose() {
    AppStatusStore.current.removeListener(_onAppStatus);
    AppStatusStore.companyTick.removeListener(_onAppStatus);
    _netTimer?.cancel();
    // «السكتر / PON» التلقائيّ: لا مؤقّتٌ يتيم بعد إغلاق الشاشة.
    PonAutoMap.release(this);
    _waveN.dispose();
    _bigPhoneTick.dispose();
    AgentNetPresence.state.removeListener(_onPresence);
    VpnNow.mode.removeListener(_onVpnMode);
    if (_vpnAttached) {
      _vpnAttached = false;
      VpnNow.detach(VpnNowKind.subscribers);
    }
    _scrollCtrl.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _autoRefreshTimer?.cancel();
    widget.filterCmd?.removeListener(_onFilterCmd);
    SubscriberEvents.dataChanged.removeListener(_onDataChanged);
    MergedMode.active.removeListener(_onMergedModeChanged);
    MergedMode.focus.removeListener(_onMergedFocus);
    if (VpnNow.mergedScope == _vpnMergedScope) VpnNow.mergedScope = null;
    PermissionsService.changes.removeListener(_onPermsChanged);
    MessageExclusionsState.changes.removeListener(_onMessagesMutedChanged);
    SubscriberColumnPrefs.layout.removeListener(_onColumnsChanged);
    SubscriberColumnPrefs.widths.removeListener(_onColumnsChanged);
    _hscroll.dispose();
    widget.isActive?.removeListener(_onActiveChanged);
    UsagePrefs.enabled.removeListener(_onUsagePref);
    SubscriberCardModePref.mode.removeListener(_onUsagePref);
    FreeUsersState.gate.removeListener(_onUsagePref);
    SubscriberContactsIndex.version.removeListener(_onContactsIndex);
    SubscriberUsageStore.cancelSortFetch();
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  /// «كل الشركات»: نطاق فحص المشتركين عبر الـVPN (VpnNow) — الشركة المختارة، أو كلّ شركةٍ صفوفها في القائمة المدموجة (الكبيرة
  /// «افتحها وحدها» والمتعذّرة لا صفوف لها هنا). خارج الوضع null ⇒ الشركة المفتوحة كما كان.
  List<VpnMergedCompany>? _vpnMergedScope() {
    if (!_mergedOn) return null;
    final r = _merged;
    if (r == null) return null;
    final f = MergedMode.focused;
    return [
      for (final p in r.parts)
        if (p.rows != null && (f == null || p.company.key == f.key)) (key: p.company.key, name: p.company.name),
    ];
  }

  /// دخول «كل الشركات» أو الخروج منه: القائمة من جديد (لا يُعرض خليطٌ من الوضعين).
  void _onMergedModeChanged() {
    if (!mounted) return;
    // قراءات «كل الشركات» عبر الـVPN لا تبقى بعد الخروج منه (ولا قبل الدخول) — والفحص الجاري للوضع الآخر يُترك
    VpnNow.clearCompanyReadings();
    if (VpnNow.subscribers.busy) VpnNow.subscribers.cancel();
    setState(() {
      _all = const [];
      _merged = null;
      _mergedPayments.clear();
      _mergedTelegram.clear();
      _mergedSideAt = null;
      _big = false;
      _progressive = false;
      _bigPhone = null;
      _bigPhoneKey = null;
      _bigPhoneAbsent = false;
      _bigPhoneSeen = false;
      _bigPhoneSent = null;
      _selectionMode = false;
      _selected.clear();
    });
    _load();
  }

  /// «كل الشركات»: قوائم الشركات (مخبّأةٌ ٤٥ث لكلّ شركة، و[fresh] يتخطّاها) ثمّ الدمج.
  Future<void> _loadMerged({bool fresh = false}) async {
    final gen = ++_mergedGen;
    final r = await MergedSubscribers.load(fresh: fresh);
    if (!mounted || !_mergedOn || gen != _mergedGen) return;
    _markDataSeen();
    setState(() {
      _big = false;
      _progressive = false;
      _merged = r;
      _all = r.rowsFor(MergedMode.focused?.key);
      _loading = false;
    });
    final at = _mergedSideAt;
    if (fresh || at == null || DateTime.now().difference(at) > const Duration(minutes: 5)) {
      _mergedSideAt = DateTime.now();
      unawaited(_loadMergedSide(r));
    }
    // «المستثنون من الرسائل»: قائمة كلّ شركةٍ ظهرت صفوفها — للجرس المشطوب على صفّها (كلٌّ بمدّته؛ السحب للتحديث يقرؤها الآن)
    unawaited(MessageExclusionsState.ensureCompanies([
      for (final p in r.parts)
        if (p.rows != null) p.company.key,
    ], force: fresh));
    // «الأرقام الثانية» لكلّ شركةٍ ظهرت صفوفها (٢١ ديسمبر — «كملهن»): فلتر «رقم الهاتف» والبحث بالرقم الثاني وخانة الهاتف بصفّ شركته
    unawaited(SubscriberContactsIndex.ensureCompanies([
      for (final p in r.parts)
        if (p.rows != null) p.company.key,
    ], fresh: fresh));
    // «الموقع المكتوب» لكلّ شركةٍ ظهرت صفوفها (٢٦ ديسمبر) — سطره بكرت صفّ شركته
    unawaited(SubscriberAddressIndex.ensureCompanies([
      for (final p in r.parts)
        if (p.rows != null) p.company.key,
    ], fresh: fresh));
    // «حالة تطبيق المشترك» لكلّ شركةٍ ظهرت صفوفها (٢١ ديسمبر) — رمز القائمة وفلترها بلقطة شركة الصفّ
    unawaited(AppStatusStore.loadCompanies([
      for (final p in r.parts)
        if (p.rows != null) p.company.key,
    ], force: fresh));
    // علامات الجدولة والتلقائيّ بجانب الأسماء وشارة «يُوقَف» بشريط الدين (٢١ ديسمبر — المالك: «بالرموز مال مؤقت والمجدولات… لازم
    // تعممها»): لكلّ شركةٍ ظهرت صفوفها بطلبها الموجَّه وبصلاحيّة الموظّف في صفحتها (السحب للتحديث يقرؤها الآن)
    unawaited(SubscriberMarks.warmCompanies([
      for (final p in r.parts)
        if (p.rows != null) p.company,
    ], force: fresh, may: (k, perms) => MergedMode.pagePermAny(k, perms) ?? true));
    // جلسات كلّ شركة بعد القائمة — كـ_fetchAndMerge في الوضع العاديّ: عنوان الجلسة ومدّتها والتحميل. عليها تقوم حالة
    // الاتصال بالكارت (الإشارة، الـONU، النانو): صفٌّ بلا عنوانٍ ولا عنوانٍ مثبَّت لا يُفحص.
    final withSessions = await MergedSubscribers.withSessions(r, fresh: fresh);
    if (!mounted || !_mergedOn || gen != _mergedGen) return;
    if (!identical(withSessions, r)) {
      setState(() {
        _merged = withSessions;
        _all = withSessions.rowsFor(MergedMode.focused?.key);
      });
    }
    // الجديد وحده كلّ دقيقة، وموجةٌ جارية لا تُقطع.
    if (!_probing) _runProbeWave();
  }

  Future<void> _loadMergedSide(MergedListResult r) async {
    final cs = [
      for (final p in r.parts)
        if (p.rows != null) p.company,
    ];
    await Future.wait([
      for (final c in cs) ...[
        CompanyRoute.run(c.key, () => SubscribersApi.loadLastPayments(adminIdOverride: c.adminId))
            .then((m) {
          if (m != null) _mergedPayments[c.key] = m;
        }).catchError((_) {}),
        CompanyRoute.run(c.key, () => TelegramApi.listBindings(c.adminId)).then((b) {
          _mergedTelegram[c.key] = {for (final x in b) x.sas4Idx};
        }).catchError((_) {}),
      ],
    ]);
    if (mounted && _mergedOn) setState(() {});
  }

  /// شركةٌ اختيرت في الشريط (أو «الكل»): صفوفها وحدها كأنّها مفتوحة — من المحفوظ، بلا طلب.
  void _onMergedFocus() {
    final r = _merged;
    if (!mounted || !_mergedOn || r == null) return;
    setState(() {
      _all = r.rowsFor(MergedMode.focused?.key);
      _visibleCount = _kPageStep;
      _selectionMode = false;
      _selected.clear();
    });
    // صفوف الشركة المختارة أوّلاً (المفحوص منها يُتخطّى)
    _runProbeWave();
  }

  /// حال شركةٍ صالحة على الشريط لا تُختار: كبيرة (تُفتح وحدها) أو تعذّرت قائمتها.
  String? _mergedProblem(MergedCompany c) {
    final p = _merged?.partOf(c.key);
    if (p == null) return null;
    if (p.bigTotal != null) return 'merged.chip_big'.trm();
    if (p.rows == null) return p.denied ? 'merged.chip_denied'.trm() : 'merged.chip_failed'.trm();
    return null;
  }

  /// ما لا يظهر في «كل الشركات» ولماذا — سطرٌ واحد يسمّي كلّ شركة (لا أصفارٌ صامتة). شركةٌ مختارة: ما يخصّها وحده.
  String? _mergedNoticeText(MergedListResult r) {
    final f = MergedMode.focused;
    if (f != null) {
      final p = r.partOf(f.key);
      if (p == null) return null;
      if (p.bigTotal != null) return 'merged.big'.trm(args: [f.name, formatIQD(p.bigTotal!)]);
      if (p.rows == null) return p.error ?? 'merged.failed'.trm(args: [f.name]);
      return p.partial ? 'merged.partial'.trm(args: [f.name]) : null;
    }
    final parts = <String>[
      for (final b in r.big) 'merged.big'.trm(args: [b.company.name, formatIQD(b.bigTotal!)]),
      for (final f in r.failed) f.error ?? 'merged.failed'.trm(args: [f.company.name]),
      for (final p in r.partial) 'merged.partial'.trm(args: [p.company.name]),
      if (r.missing.isNotEmpty) 'merged.missing'.trm(args: [r.missing.map((c) => c.name).join(tl('، '))]),
      if (r.folded > 0) 'merged.folded'.trm(args: [formatIQD(r.folded)]),
    ];
    return parts.isEmpty ? null : parts.join('\n');
  }

  /// مهلة القائمة الكاملة للحساب الصغير قبل أن يصير التحميل تدريجيّاً — ساسٌ عاديّ يجيب في أقلّ من ثانية (٠٫٥–١٫٢ث).
  static const _slowFullListAfter = Duration(milliseconds: 1200);

  /// سبب «لم تصل القائمة أصلاً» (١٣ نوفمبر — بلاغ فايبر لنك كربلاء) لحالة القائمة الفارغة، وإلّا null. ⚠️ خارج شجرة البناء عمداً
  /// (١٤ نوفمبر): شرطه `!_mergedOn` داخل قوس قائمة المشتركين كان يُقرأ لفاحص «للشركة وحدها» (route_scan gatedRef) حارساً لنداء
  /// «تذكير الدين» المجاور فيُخفي إزالة حارسه الحقيقيّ (merged_route_proof ٧ أحمر منذ 81997ea4).
  String? get _listNeverArrivedReason =>
      !_big && !_mergedOn && _all.isEmpty ? SubscribersApi.lastListError : null;

  /// التدريجيّ: صفحات الساس بطريقة الكبير بلا ملخّص (العدّادات «…») حتى تصل [fullF]، ثمّ يعود كلّ شيءٍ كما كان. القائمة الكاملة
  /// إن تعذّرت تبقى الصفحات كالحساب الكبير — مع عدّاداتها من الملخّص.
  Future<void> _loadProgressively(Future<List<Subscriber>?> fullF) async {
    _big = true;
    _progressive = true;
    _bigPagedScope = false;
    await _bigReload();
    if (!mounted) return;
    // نطاق العرض (لا صفحات): «جارٍ التحميل» حتى تصل القائمة الكاملة — لا «0 نتيجة» تحت رسالة
    if (!_bigPagedScope) setState(() => _loading = false);
    unawaited(_loadBigSideData());
    final full = await fullF;
    if (!mounted || !_progressive) return;
    if (_bigPagedScope && (full == null || full.isEmpty)) {
      // لا صفحات ولا قائمة: القائمة العاديّة الفارغة — «لم تصل» بسببها (SubscribersApi.lastListError) مكان «لا يوجد مشترك»، و«إعادة
      // المحاولة» تعيد القائمة الكاملة (_refresh)؛ وقائمةٌ وصلت فارغةً = لا مشتركين ظاهرين فعلاً.
      setState(() {
        _big = false;
        _progressive = false;
        _bigPagedScope = false;
        _all = full ?? <Subscriber>[]; // لا قائمةَ سابقة تحت سبب «لم تصل» (⛔ نسخةٌ قديمة)
        _loading = false;
      });
      return;
    }
    if (full == null || full.isEmpty) {
      setState(() => _progressive = false);
      unawaited(_bigReload());
      return;
    }
    setState(() {
      _big = false;
      _progressive = false;
      _bigPagedScope = false;
      _all = full;
    });
    await _fetchAndMerge();
    if (!mounted) return;
    _markDataSeen();
    setState(() => _loading = false);
    _runProbeWave();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    // قائمة المستثنين من الرسائل مع كلّ تحميل: تبديل الشركة يمسحها ([SessionManager]) فتُقرأ هنا لصفحتها الجديدة (وإلّا بمدّتها).
    unawaited(MessageExclusionsState.ensureFresh());
    // «الرقم الثاني» لكلّ مشتركي الصفحة بطلبٍ واحد — للبحث به وعمود الهاتف بالجدول (١ ديسمبر)
    unawaited(SubscriberContactsIndex.ensure());
    // «الموقع المكتوب» (٢٦ ديسمبر) — سطره بالكرت
    unawaited(SubscriberAddressIndex.ensure());

    if (_mergedOn) {
      await _loadMerged();
      return;
    }

    // ── الحساب المعروف ببطء قائمته (١٤ نوفمبر — المالك: «أوّل ٥٠ مشتركاً حيّين خلال ٣–٥ث والباقي وراهم»، ⛔ لا نسخة قديمة) ──
    // لا انتظار «هل الحساب كبير؟» ولا [_slowFullListAfter]: الصفحة الأولى حيّةً من الساس والقائمة الكاملة (بلا فحصٍ قبلها —
    // _SubsListCache) معاً من أوّل لحظة، والكاملة تحلّ محلّها حين تصل كالمتوسّط. KnownSlowList يحفظ عدد المشتركين وحده.
    if (!SubscribersApi.hasFreshList && await KnownSlowList.size() != null) {
      if (!mounted) return;
      await _loadProgressively(SubscribersApi.loadAll());
      return;
    }

    // الحسابات الكبيرة: صفٌّ واحد يحسم قبل القائمة الكاملة — التي لا تُطلب للكبير أصلاً.
    final bigTotal = await BigSubscribersApi.probe();
    if (!mounted) return;
    if (bigTotal > 0) {
      _big = true;
      await _bigReload();
      if (!mounted) return;
      _markDataSeen();
      setState(() => _loading = false);
      // آخر الدفعات وارتباطات تلغرام (قاعدتنا، لا الساس) — مرّةً، بلا انتظار.
      unawaited(_loadBigSideData());
      return;
    }

    // ── المتوسّط (١٬٠٠٠–٥٬٠٠٠): الصفحة الأولى فوراً، والقائمة الكاملة تكمل في الخلفيّة ثمّ يعود كلّ شيءٍ كما كان ──
    // قائمةٌ طازجة في الذاكرة (الرئيسيّة جلبتها للتوّ) تُعرض فوراً بلا مرحلةٍ وسطى.
    if (BigSubscribersApi.knownProgressive && !SubscribersApi.hasFreshList) {
      // تبدأ الآن — مخزَّنة ومشتركة مع الرئيسيّة
      await _loadProgressively(SubscribersApi.loadAll());
      return;
    }
    // ── الصغير على ساسٍ بطيء (٢٥ أكتوبر — وكيلٌ ٧٤٦ مشتركاً قائمته الكاملة ≈٦٫٥ث في ساسه نفسه) ──
    // القائمة الكاملة تبدأ الآن؛ فإن لم تصل خلال [_slowFullListAfter] في أوّل تحميلٍ صار المسار تدريجيّاً كالمتوسّط (الصفحة الأولى
    // من الساس ثمّ القائمة). الساسات السريعة تصل قبل المهلة فلا يتغيّر شيء، وحسابٌ لا يرقّم (ايرث لنك/FTTH: knownSize = 0) كما كان.
    Future<List<Subscriber>?>? fullF;
    if (!SubscribersApi.hasFreshList && BigSubscribersApi.knownSize > 0) {
      fullF = SubscribersApi.loadAll();
      final arrived = await Future.any<bool>([
        fullF.then((_) => true, onError: (_) => true),
        Future<bool>.delayed(_slowFullListAfter, () => false),
      ]);
      if (!mounted) return;
      if (!arrived) {
        await _loadProgressively(fullF);
        return;
      }
    }
    _big = false;
    _progressive = false;

    // ── اعرض القائمة فور وصولها، ولا تنتظر الإثراء ──
    //
    // 🐛 بلاغ 2026-08-31: «شاشة بيضاء 5 إلى 10 ثوانٍ عند دخول
    // المشتركين».
    //
    // `_fetchAndMerge` ينتظر **خمسة** نداءات معاً: القائمة + المتّصلون
    // + آخر الدفعات + الباقات + ارتباطات تلغرام. وكان `_load` يحجب
    // الشاشة كلّها حتّى ينتهي **أبطؤها** — والقائمة وحدها هي ما يلزم
    // للعرض؛ البقيّة إثراء (شارة متّصل، آخر دفعة، اسم الباقة) يظهر
    // بعدها بلا ضرر.
    //
    // ولم يكن هذا محسوساً قبل التبويبات الكسولة (4.0.4): الشاشة كانت
    // تُبنى وتُحمّل عند الإقلاع، فينتهي الانتظار قبل أن يفتحها أحد.
    // أزلتُ الهدر فظهر الانتظار — وهذا يردّه إلى مكانه.
    final quick = await (fullF ?? SubscribersApi.loadAll());
    if (!mounted) return;
    if (quick != null && quick.isNotEmpty) {
      // `loadAll` مُخزَّنة 45 ثانية ومُلغّمة ضدّ التزامن، فاستدعاؤها
      // مرّتين لا يكلّف طلباً ثانياً.
      setState(() {
        _all = quick;
        _loading = false;
      });
    }

    await _fetchAndMerge();
    if (!mounted) return;
    _markDataSeen();
    setState(() => _loading = false);
    _runProbeWave();
  }

  /// مطلب 2026-06-11: مسح batched (25 concurrent) لمعلومات أجهزة
  /// كل المشتركين المتصلين فور تحميل القائمة. النتائج تنزل في cache
  /// الـDeviceProbeApi والـDeviceChipMicro يقرأ منها مباشرة.
  /// كل wave له runId — لو القائمة تغيّرت أو الشاشة ضاعت، الحلقة
  /// تتوقف وما تنادي setState بعد.
  ///
  /// `force=true` يبطل cache الـ5 دقائق فيجبر فحص جديد على كل صف —
  /// يُستعمل من زر "فحص الأجهزة" اليدوي. عند الـboot الأول نخلّيه
  /// false (لو في snapshots حديثة محفوظة في الـin-memory cache من
  /// زيارة سابقة، نريد نقدّمها فوراً).
  void _runProbeWave({bool force = false}) {
    // «وضع VPN»: لا موجة من الموبايل (خارج شبكتك لا تصل شيئاً) — الرادار (force) يحدّث الفحص عبر الـVPN الآن
    if (VpnNow.mode.value) {
      if (force && VpnNow.subscribersOk) unawaited(VpnNow.subscribers.run());
      return;
    }
    _probeRunId += 1;
    final myRun = _probeRunId;
    // مطلب المستخدم 2026-07-12: الـwave يفحص كل مشترك — لأن المدير
    // ممكن يخزّن customIp + username + password في DeviceConfig لجهاز
    // الوصول (ONT/UBNT) حتى مع خط RADIUS مقطوع. الجهاز نفسه online.
    //
    // DeviceProbeApi.probe() داخلياً يستدعي fetchConfig ويستعمل
    // customIp لو موجود؛ لو الاثنين (fallbackIp + customIp) فارغين
    // يرجع null بلا cost شبكي.
    //
    // تكلفة: ~1 GET /api/subscribers/:username/device لكل مشترك ما
    // له IP، يُنفَّذ merci وiplevel cache 5د بعد أول wave.
    // الكبير: الصفوف المحمَّلة وحدها (لا ٨٩ ألف فحص).
    // «كل الشركات»: كلّ صفٍّ بشركته — إعداد جهازه وافتراضاتها من شركته (٢٢ أكتوبر).
    // المشروع الوطنيّ بلا أجهزة مشتركين تُفحص ([subscriberDevicesHidden] — ١٤ نوفمبر): صفوفه لا تدخل الموجة (جلسته ⇒ لا موجة
    // ولا طلب إعداد جهازٍ لكلّ مشترك؛ «كل الشركات» ⇒ بقيّة الشركات كما كانت).
    var targets = (_big ? _bigRows : _all)
        .where((s) => s.username.isNotEmpty && !subscriberDevicesHidden(s))
        .map<ProbeTarget>((s) => (
              username: s.username,
              ip: (s.ipAddress ?? '').trim(),
              company: s.companyKey,
            ))
        .toList();

    // ⚠️ استثنِ ما هو مفحوص وطازج — إلّا حين يطلب المستخدم فحصاً صريحاً.
    //
    // بدون هذا الترشيح كانت الموجة تمرّ على الـ500 كلّهم عند كل دخول
    // للشاشة وتُطلق 500 مستقبَلاً، ولو كانت كلّ النتائج في الكاش:
    // شريط تقدّم يعدّ إلى 500 بلا عمل حقيقي، وإيحاء للمستخدم بأنّ
    // الفحص يُعاد من الصفر في كل مرّة.
    // (المفحوص منذ أكثر من خمس دقائق يُعاد — كان «لا نتيجة أصلاً» فلا يُعاد أبداً.)
    if (!force) {
      targets = targets
          .where((t) => DeviceProbeApi.needsProbe(
              username: t.username, ip: t.ip, company: t.company))
          .toList();
    }

    if (targets.isEmpty) {
      setState(() {
        _probing = false;
      });
      // لا شيء قديم: موجةٌ جارية قطعتها هذه تنتهي الآن، وإلّا يبقى آخر انتهاء
      _waveN.value = _waveN.value.settle(DateTime.now());
      // «تنبيه المشترك» التلقائيّ: الكلّ طازجٌ في الكاش ⇒ قراءاته للخادم (مخنوقةٌ لكلّ مشترك؛ لا شيء إن لم يُفتح للحساب)
      unawaited(ConnectionReadingsUploader.collect(_big ? _bigRows : _all));
      return;
    }
    if (force) {
      // الـadmin يطلب تحديث صريح — نسقط الـcache كاملاً لكل المشتركين
      // المستهدفين بالـwave فالـwarmProbe يصير لهن جلسة probe جديدة.
      for (final t in targets) {
        DeviceProbeApi.invalidateIp(t.ip, company: t.company);
      }
      DeviceProbeBus.bump();
    }
    _lastProbeBump = null;
    setState(() => _probing = true);
    _waveN.value = _waveN.value.start([for (final t in targets) SubsWave.keyOf(t.company, t.username)], DateTime.now());
    // مطلب المستخدم 2026-07-12: أولوية للـviewport-visible subs.
    // الـwave يفحص هؤلاء أوّلاً حتى المستخدم يشوف حالتهم فوراً بدون
    // انتظار الـ500 مشترك يخلصون. الـpage الحالية أفضل تقريب متاح.
    final visible = _visibleForCurrentPage();
    final priorityUsernames = visible.map((s) => s.username).toSet();

    _probeTick = 0;
    DeviceProbeApi.foregroundWaves++; // فحص الخلفيّة يتنحّى (٣ نوفمبر — DeviceWarmService)
    DeviceProbeApi.warmProbe(
      targets,
      force: force,
      priorityUsernames: priorityUsernames.isEmpty ? null : priorityUsernames,
      // ⚠️ **بلا `setState`.** كان يُعيد بناء الشاشة كاملةً مع كلّ دفعة
      //    ليُحدّث رقم العدّاد — والرقم حُذف. و`DeviceProbeBus.bump()`
      //    وحده يوقظ بطاقات الأجهزة المرئيّة لتقرأ الكاش من جديد، وهي
      //    وحدها ما يحتاج التحديث.
      //
      // ⚠️ وبخنقٍ زمنيّ: بعد تحويل الموجة إلى حوض عمّالٍ صار هذا
      //    يُنادى **لكلّ هدف** لا لكلّ دفعة — ١١٢ إيقاظاً بدل خمسة.
      //    وكلّ إيقاظٍ يُعيد بناء كلّ بطاقة جهازٍ مرئيّة. وربع الثانية
      //    أسرع ممّا تلتقطه العين، فالخنق لا يُؤخّر شيئاً يُرى.
      onProgress: (done, total) {
        if (!mounted || _probeRunId != myRun) return;
        final now = DateTime.now();
        if (done >= total ||
            _lastProbeBump == null ||
            now.difference(_lastProbeBump!) >= const Duration(milliseconds: 250)) {
          _lastProbeBump = now;
          // عدّاد «الفحص العامّ» بالخنق نفسه — لا إعادة بناءٍ لكلّ هدف
          _waveN.value = _waveN.value.progress(done, total);
          DeviceProbeBus.bump();
        }
      },
      isCanceled: () => !mounted || _probeRunId != myRun,
    ).whenComplete(() {
      if (DeviceProbeApi.foregroundWaves > 0) DeviceProbeApi.foregroundWaves--;
      if (!mounted || _probeRunId != myRun) return;
      // ⚠️ إيقاظٌ أخير غير مخنوق: آخر نتائج الموجة قد تقع داخل ربع
      //    الثانية الأخيرة فتُبتلع، فتبقى بطاقةٌ أو اثنتان فارغةً حتّى
      //    أوّل تمرير.
      DeviceProbeBus.bump();
      setState(() => _probing = false);
      _waveN.value = _waveN.value.finish(DateTime.now());
      // «تنبيه المشترك» التلقائيّ (٣ نوفمبر): القراءات الخام للخادم — هو يقرّر ويؤكّد ويرسل
      unawaited(ConnectionReadingsUploader.collect(_big ? _bigRows : _all));
    });
  }

  /// snapshot للـsubs المرئيّين على الـpage الحالية. يُستعمل كـpriority
  /// لـwarmProbe. آمن لو الصفحة تغيّرت أثناء الـwave — الأولوية تُطبَّق
  /// على snapshot اللحظة، مو reactive.
  List<Subscriber> _visibleForCurrentPage() {
    if (_big) return _bigRows;
    if (_all.isEmpty) return const [];
    // نستعمل _filteredAll اللي بيه الفلترة/الفرز مُطبّقة أصلاً.
    final visible = _filteredAll;
    if (visible.isEmpty) return const [];
    return visible.take(_visibleCount).toList();
  }

  /// الكبير: آخر الدفعات وارتباطات تلغرام مرّةً (قاعدتنا) — شارتا البطاقة.
  Future<void> _loadBigSideData() async {
    final adminId = await AuthStorage.readAdminId();
    final results = await Future.wait([
      SubscribersApi.loadLastPayments(),
      if (adminId != null) TelegramApi.listBindings(adminId) else Future.value(const <TelegramBinding>[]),
      // فلتر المدير: المدراء من الساس (المعرّف لفلتر الساس parent_id) — لا من القائمة الكاملة
      ManagersApi.lite(),
      // فلتر الباقة: كتالوج الباقات (المعرّف لفلتر الساس profile_id)
      SubscribersApi.loadPackages(),
    ]);
    if (!mounted) return;
    setState(() {
      _lastPayments = (results[0] as Map<String, Map<String, dynamic>>?) ?? _lastPayments;
      _telegramBoundIdx = ((results[1] as List<TelegramBinding>?) ?? const []).map((b) => b.sas4Idx).toSet();
      _bigManagers = results[2] as List<ManagerLite>?;
      _bigPackages = results[3] as Map<String, PackageInfo>?;
    });
  }

  /// [pull]: سحبٌ يدويّ — «كل الشركات» يتخطّى مخبأ كلّ الشركات؛ وبعد عمليّةٍ تُجلب شركتها وحدها (أُسقطت قائمتها بعد الكتابة).
  Future<void> _refresh({bool pull = false}) async {
    // قائمة المستثنين مع القائمة (السحب للتحديث يقرؤها الآن؛ وإلّا بمدّتها)
    unawaited(MessageExclusionsState.ensureFresh(force: pull));
    // علامات الجدولة والتلقائيّ بجانب الأسماء (١٧ ديسمبر) — بمدّتها، والسحب يقرؤها الآن
    unawaited(SubscriberMarks.warm(force: pull));
    unawaited(SubscriberContactsIndex.ensure(fresh: pull));
    unawaited(SubscriberAddressIndex.ensure(fresh: pull));
    if (_mergedOn) {
      setState(() => _refreshing = true);
      await _loadMerged(fresh: pull);
      if (!mounted) return;
      setState(() => _refreshing = false);
      return;
    }
    if (_big) {
      setState(() => _refreshing = true);
      await _bigReload(fresh: true);
      if (!mounted) return;
      _markDataSeen();
      setState(() => _refreshing = false);
      return;
    }
    setState(() => _refreshing = true);
    // Bypass the process-wide cache so pull-to-refresh always returns
    // fresh server data even if the cached entry is still warm.
    await SubscribersApi.refreshAll();
    await _fetchAndMerge();
    if (!mounted) return;
    _markDataSeen();
    setState(() => _refreshing = false);
    // مطلب 2026-06-11: السحب والتحديث ما يفجّر فحص كامل للأجهزة
    // (يأخّر استجابة عرض المشتركين). الـcache الحالي للأجهزة يبقى
    // والـadmin يضغط زر "فحص الأجهزة" يدوياً لتحديث الإشارات/RX.
  }

  /// Pulls the 3 sources in parallel (subscribers + online list + last
  /// payments) then merges: online flag is set per username, payments
  /// land in a separate map keyed by username. Mirrors v1's
  /// loadSubscribers → loadOnlineUsers → loadLastPayments sequence but
  /// runs them concurrently to cut wall time.
  ///
  /// [quiet] = الاستطلاع الصامت كلّ ٥ ثوانٍ: «آخر الدفعات» و«روابط تلغرام» لا تتغيّران إلّا بعمليّة — وكلّ عمليّة تمرّ
  /// بالتحديث الكامل (`_dataStale` ⇒ `_refresh`) — فيأخذهما كلّ ١٢ نبضة (دقيقة) لا كلّ مرّة، كعدّادَي الكبير و«كل الشركات»
  /// (٢٦ أكتوبر: كانتا ~٤٥ ألف طلبٍ يوميّاً من هذه الحلقة وحدها). القائمة كما كانت (مخبأ ٤٥ث)، والمتصلون كلّ نبضتين منذ
  /// ١٤ ديسمبر (الخادم يجدّدهم كلّ ١٠ث — النبضة بينهما تعيد آخر قائمة بلا طلب).
  Future<void> _fetchAndMerge({bool quiet = false}) async {
    final adminId = await AuthStorage.readAdminId();
    final extras = !quiet || ++_extrasTick % 12 == 0;
    if (extras) _extrasTick = 0;
    // المتصلون كلّ نبضتين (١٠ ثوانٍ) لا كلّ نبضة (١٤ ديسمبر): الخادم لا يجدّدهم من ساس الشركة أسرع من ١٠ ثوانٍ، فنبضةٌ بينهما
    // تعيد آخر قائمةٍ (≤ ٩ث — SubscribersApi.onlineReuseMax) بلا طلب. التحديث الكامل (عمليّة، سحب، رجوع) يطلبها دائماً.
    final reuseOnline = quiet && (++_onlineTick).isOdd;
    if (!quiet) _onlineTick = 0;
    // «الرقم الثاني» مع الإضافات (كلّ دقيقة، وخريطته دقيقتان): ما أُضيف من الموقع أو جهازٍ آخر يظهر بالجدول والبحث بلا سحب
    if (extras) unawaited(SubscriberContactsIndex.ensure());
    final results = await Future.wait([
      SubscribersApi.loadAll(),
      SubscribersApi.loadOnline(reuseLast: reuseOnline),
      if (extras) SubscribersApi.loadLastPayments() else Future<Object?>.value(),
      SubscribersApi.loadPackages(),
      if (!extras)
        Future<Object?>.value()
      else if (adminId != null)
        TelegramApi.listBindings(adminId)
      else
        Future.value(const <TelegramBinding>[]),
    ]);
    final list = results[0] as List<Subscriber>?;
    final online = results[1] as Map<String, OnlineSessionInfo>?;
    final payments = results[2] as Map<String, Map<String, dynamic>>?;
    final packages = results[3] as Map<String, PackageInfo>?;
    if (extras) {
      final bindings = results[4] as List<TelegramBinding>? ?? const [];
      _telegramBoundIdx = bindings.map((b) => b.sas4Idx).toSet();
    }

    if (list == null) return;
    final onlineMap = online ?? const <String, OnlineSessionInfo>{};
    final packagesById = packages ?? const <String, PackageInfo>{};
    final merged = list.map((s) {
      // Match v1 (subscribers_provider.dart:455-489) exactly:
      // /api/v2/subscribers IS the source of truth for the online flag —
      // it reads online_status / is_online directly from SAS4. The
      // separate /api/v2/online-users call only EXISTS to enrich the
      // live session row (IP / session time / DL / UL bytes) so the
      // detail screen can show them. We never demote a subscriber to
      // offline based on the online-users map missing them — doing so
      // earlier silently zeroed out 'متصل' for the whole admin tree
      // when the merge ran before /online-users finished.
      var enriched = s.enrichWithPackages(packagesById);
      final session = onlineMap[enriched.username.toLowerCase()];
      if (session != null) {
        enriched = enriched.copyWithOnline(
          online: true,
          ip: session.ip,
          session: session.sessionTime,
          dl: session.downloadBytes,
          ul: session.uploadBytes,
          device: session.device,
          mac: session.mac,
        );
      }
      return enriched;
    }).toList();
    _all = merged;
    if (extras) _lastPayments = payments ?? {};
  }

  /// نبضات الاستطلاع الصامت منذ آخر «آخر الدفعات» و«روابط تلغرام» ([_fetchAndMerge]).
  int _extrasTick = 0;

  void _onSearchChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      setState(() {
        _query = _searchCtrl.text.trim();
        _visibleCount = _kPageStep;
      });
      // البحث برقمٍ: «الرقم الثاني» بمدّته (دقيقتان) — لا يُنتظر
      if (PhoneSearch.digitsOf(_query).isNotEmpty) unawaited(SubscriberContactsIndex.ensure());
      // الكبير: البحث على كلّ المشتركين في الساس (اليوزر/الاسم/الهاتف).
      if (_big) _bigReload();
    });
  }

  /// Manager filter — when set, the list is restricted to subscribers
  /// whose parent_username matches. Drives _managerScoped which is the
  /// pre-filter source for both _filteredAll AND _counts so the chip
  /// counters on the bar reflect the manager subset (e.g. 'متصل (3)'
  /// when looking at one manager, not the whole tenant).
  ///
  /// أكثر من مدير (٢ ديسمبر — المالك: «بفلاتر العرض اريد امكانيه تحديد اكثر من نوع… اكثر من نوع باقة اكثر من مدير»): فارغٌ =
  /// الكلّ، وإلّا مشتركو أيٍّ من المختارين. الحساب الكبير واحدٌ لكلّ قسم ([_applyFilters]).
  Set<String> _managerFilter = const {};

  /// Distinct parent_username values from the loaded list, sorted.
  /// Empty when no subscriber has a parent (single-tenant admins).
  List<String> get _availableManagers {
    // الكبير: مدراء الساس (lite) — الصفوف المحمَّلة صفحةٌ واحدة لا تكفي لمعرفتهم
    if (_big) return [for (final m in _bigManagers ?? const <ManagerLite>[]) m.username];
    final set = <String>{};
    for (final s in _all) {
      final p = s.parentUsername;
      if (p != null && p.isNotEmpty) set.add(p);
    }
    final list = set.toList()..sort();
    return list;
  }

  /// فلتر الباقة (٢١ أكتوبر، كالويب): اسم الباقة — يُرشّح القائمة والعدّادات معاً كفلتر المدير. الكبير: معرّفها للساس.
  /// أكثر من باقة كالمدير (٢ ديسمبر): فارغٌ = الكلّ.
  Set<String> _packageFilter = const {};

  /// ساس الوطني: «المنطقة / FDT / FAT» (١٩ نوفمبر — كالموقع)، للقائمة الكاملة وحدها (الكبير صفحاتٌ من الساس بلا هذه الحقول،
  /// و«كل الشركات» شركاتٌ شتّى) وحين تحمل الصفوف الحقول — وإلّا لا قوائم ولا أثر لاختيارٍ قديم.
  FiberFilter _fiber = FiberFilter.none;
  // «كل الشركات» (٢١ ديسمبر — المالك: «كملهن»): فلاتر الليف (المنطقة/FDT/FAT) من صفوف الشركات المعروضة نفسها — اسمٌ واحد بشركتين
  // يُعدّ معاً (حقول الصفّ، لا طلب). كانت للوحدها.
  bool get _fiberShown => !_big && FiberOptions.available(_all);

  /// أسماء الباقات المتاحة للفلتر: من القائمة المحمَّلة، والكبير من كتالوج الباقات (الصفحة لا تكفي لمعرفتها).
  List<String> get _availablePackages {
    if (_big) {
      final names = [for (final p in (_bigPackages ?? const <String, PackageInfo>{}).values) p.name]..sort();
      return names;
    }
    final set = <String>{};
    for (final s in _all) {
      final p = s.profileName;
      if (p != null && p.isNotEmpty) set.add(p);
    }
    return set.toList()..sort();
  }

  /// Pre-filter source — apply the manager filter first so chip counts
  /// AND the main filter pipeline both work off the same subset.
  List<Subscriber> get _managerScoped {
    final fiber = _fiber.isActive && _fiberShown ? _fiber : null;
    if (_managerFilter.isEmpty && _packageFilter.isEmpty && fiber == null) return _all;
    return _all
        .where((s) =>
            (_managerFilter.isEmpty || _managerFilter.contains(s.parentUsername)) &&
            (_packageFilter.isEmpty || _packageFilter.contains(s.profileName)) &&
            (fiber == null || fiber.matches(s)))
        .toList();
  }

  // «حالة تطبيق المشترك» (١٠ ديسمبر): «تطبيق MyServices: تعمل · متوقّفة · نسخة قديمة · بلا تطبيق» — القائمة الكاملة وحدها
  // (الكبير صفحةٌ من الساس بلا حال التطبيق). «كل الشركات» (٢١ ديسمبر — المالك: «اي ميزه لها قابليه تنضاف بوضع الشركات الكل…
  // ضيفوها وعمموها»): كلّ صفٍّ بلقطة شركته، والفلتر يظهر إن كانت لإحدى شركات الصفوف لقطةٌ مفعّلة؛ صفّ شركةٍ بلا لقطة خارج العدّ والتصفية.
  AppState? _appFilter;
  void _onAppStatus() {
    if (mounted) setState(() {});
  }

  bool get _appFilterShown {
    if (_big) return false;
    if (!(_all.isNotEmpty && _all.first.companyKey != null)) return AppStatusStore.current.value.enabled;
    final keys = <String?>{};
    for (final s in _all) {
      if (keys.add(s.companyKey) && AppStatusStore.knownFor(s)) return true;
    }
    return false;
  }

  // «رقم الهاتف» (١٢ ديسمبر — المالك: «فلتره معرفة اي مشترك لديه رقم وايهم ما لديه ولاتنسنى الرقم الثاني»): لديه رقم · بلا رقم · لديه
  // رقم ثانٍ — رقم الشركة والرقم الثاني عندنا معاً (lib/services/phone_filter.dart). للقائمة الكاملة للصفحة المفتوحة ولمن يرى الهواتف:
  // الكبير صفحةٌ من الساس فعدّه وتصفيته من الخادم ([_bigPhone]، ٢٥ ديسمبر)؛ و«كل الشركات» كلّ صفٍّ بأرقام شركته.
  // الهاتف: قسمٌ بورقة «تصفية القائمة». الحاسبة: زرٌّ برأس عمود «الهاتف» نفسه ⇒ يتبع ظهور العمود (من أخفاه من «الأعمدة» لا فلتر له).
  PhoneFilter? _phoneFilter;

  /// جدول الحاسبة مرسومٌ الآن ([_paneMode] كما قرأه آخر بناء — فلا يُقرأ السياق من خارج البناء).
  bool _tableMode = false;
  bool get _phoneFilterShown => PhoneFilters.shownFor(
        big: _big,
        bigServer: _bigPhoneEligible,
        table: _tableMode,
        phoneColumn: SubscriberColumnPrefs.layout.value.any((e) => e.$1 == SubCol.phone && e.$2),
      );

  /// يُعدّ ويُصفّى به الآن: القائمة الكاملة حين تُعرف الأرقام الثانية ([PhoneFilters.ready])، والكبير حين وصلت عدّادات الخادم لتبويبه.
  bool get _phoneReady => _big ? _bigPhoneUsable : PhoneFilters.ready;

  /// ما تعرضه الورقة ورأس العمود: أعداد القائمة، أو أعداد الخادم للكبير — وسطرها.
  PhoneFilterView _phoneView() =>
      _big ? PhoneFilters.bigView(_bigPhoneNow) : PhoneFilters.viewOf(() => _managerScoped.where((s) => !s.isAbandoned));

  /// الخيار الفعّال: المختار ما دام الفلتر معروضاً وأعداده معروفة ([_phoneReady]) — وإلّا لا تصفية ولا وسم.
  PhoneFilter? get _phoneOn => _phoneFilterShown && _phoneReady ? _phoneFilter : null;

  // ───────── filtering / sorting (matches v1 predicates exactly) ─────────
  /// «الفري بكل النظام» (١٦ ديسمبر — المالك: «سوّي عدّادات الفلاتر بتاريخ الفري»): يوزر الفري يُعدّ ويُرشَّح ويُرتَّب بانتهائه كما تعرضه
  /// كارته («مدفوع حتى» — [FreeUsersState.displayOf]) لا بتاريخ الشركة البعيد؛ وغيره هو نفسه بلا نسخ. للانتهاء وحده: الاتّصال والدين
  /// والتعطيل لا تتغيّر بالنسخة، والعمليّات تبقى بالمشترك الأصليّ (القائمة تُرجع الأصل).
  static Subscriber _shown(Subscriber s) => FreeUsersState.displayOf(s).sub;

  List<Subscriber> get _filteredAll {
    // 2026-10-12: القائمة الافتراضيّة وكلّ الفلاتر تستثني «المهمَل»
    // (حساباتٌ لم تُفعَّل قطّ) — عدا فلتر «مهمَل» نفسه الذي يعرضها وحدها.
    Iterable<Subscriber> it = _managerScoped.where((s) => !s.isAbandoned);
    switch (_filter) {
      case SubscriberFilter.all:
        break;
      case SubscriberFilter.active:
        it = it.where((s) => _shown(s).isActive); // not-expired (disabled included)
      case SubscriberFilter.online:
        // 2026-07-16: "متصل" الآن يستثني المنتهي اشتراكه — عنده فلتر
        // "بدون نت" مخصّص. المستخدم يريد الفصل الدقيق: هنا المتصلون
        // النشطون فقط، والمنتهون المتصلون في onlineNoPlan.
        it = it.where((s) => s.isOnline && !_shown(s).isExpired);
      case SubscriberFilter.offline:
        it = it.where((s) => _shown(s).isOffline); // not-online AND not-expired
      case SubscriberFilter.disabled:
        it = it.where((s) => s.isDisabled);
      case SubscriberFilter.expired:
        it = it.where((s) => _shown(s).isExpired);
      case SubscriberFilter.debtors:
        it = it.where((s) => s.hasDebt);
        if (_debtAgedOver > 0 && !_big) {
          final now = DateTime.now();
          it = it.where((s) => (DebtAge.of(s)?.days(now) ?? -1) > _debtAgedOver);
        }
      case SubscriberFilter.nearExpiry:
        it = it.where((s) => _shown(s).isNearExpiry);
      case SubscriberFilter.onlineNoPlan:
        // "بدون نت" — متصل بالشبكة لكن اشتراكه منتهي.
        it = it.where((s) => s.isOnline && _shown(s).isExpired);
      case SubscriberFilter.neglected:
        // «مهمَل» وحده يعرض غير المفعّلين — فيبدأ من المصدر الكامل
        // (القاعدة أعلاه استثنتهم) ويُبقي المهمَل فقط.
        it = _managerScoped.where((s) => s.isAbandoned);
    }
    final appF = _appFilterShown ? _appFilter : null;
    if (appF != null) {
      // كلّ صفٍّ بلقطة شركته (المفتوحة لصفٍّ بلا مفتاح) — وصفٌّ بلا لقطةٍ مفعّلة لا يُعدّ «بلا تطبيق»
      it = it.where((s) => AppStatusStore.knownFor(s) && AppStatusStore.stateFor(s) == appF);
    }
    final phoneF = _phoneOn;
    if (phoneF != null) it = it.where((s) => PhoneFilters.matches(phoneF, s));
    if (_query.isNotEmpty) {
      final q = _query.toLowerCase();
      // مطابقة الهاتف للـqueries اللي تشبه رقم فقط (أرقام لاتينيّة أو عربيّة + رموز فورمات: + سبيس - قوسين). لو فيها أي حرف
      // Latin/Arabic، ما نستعملها — كان `user2020` يخلي digits="2020" ويطابق كل هاتف فيه "2020" (bug 2026-07-13).
      // ١ ديسمبر (المالك: «نريد البحث باوسطه رقم الهاتف او رقم الهاتف الثاني»): رقمه بالشركة (الهاتف أو الموبايل) ورقمه الثاني
      // من «أرقام تواصل إضافيّة»، بقلب الرقم من الطرفين — 0780… يجد 9647801… (PhoneSearch).
      final digits = PhoneSearch.digitsOf(_query);
      it = it.where((s) {
        if (s.username.toLowerCase().contains(q)) return true;
        if (s.fullName.toLowerCase().contains(q)) return true;
        if (digits.length >= PhoneSearch.minDigits && SubscriberContactsIndex.phoneMatches(s, digits)) return true;
        return false;
      });
    }
    final list = it.toList();
    _applySort(list);
    return list;
  }

  void _applySort(List<Subscriber> list) {
    // «أيّام الدين» (٣٠ أكتوبر): الأيّام تُحسب مرّةً لكلّ مشترك، ومن بلا عمرٍ (غير مدين أو بلا حركةٍ من الخادم) أسفلَ
    // القائمة بالاتّجاهين — كمقاييس الأجهزة أدناه.
    if (_sortField == SortField.debtAge) {
      final asc = _sortDir == SortDirection.asc;
      final now = DateTime.now();
      final keys = <Subscriber, int?>{for (final s in list) s: DebtAge.of(s)?.days(now)};
      list.sort((a, b) {
        final ka = keys[a];
        final kb = keys[b];
        if (ka == null && kb == null) return 0;
        if (ka == null) return 1;
        if (kb == null) return -1;
        return asc ? ka.compareTo(kb) : kb.compareTo(ka);
      });
      return;
    }
    // استهلاك اليوم والشهر (٨ نوفمبر — المالك: «حسب الاستهلاك الشهري واليوم تصاعدي وتنازلي»): مفتاحٌ لكلّ صفٍّ مرّةً، ومن لم
    // يُقرأ استهلاكه (لم يصل بعد أو تعذّر) أسفلَ القائمة بالاتّجاهين — كمقاييس الأجهزة. «كل الشركات»: كلّ صفٍّ بمفتاح شركته.
    if (_sortField == SortField.dailyTraffic || _sortField == SortField.monthlyTraffic) {
      final asc = _sortDir == SortDirection.asc;
      final keys = <Subscriber, int?>{for (final s in list) s: _usageSortKey(_sortField, s)};
      list.sort((a, b) {
        final ka = keys[a];
        final kb = keys[b];
        if (ka == null && kb == null) return 0;
        if (ka == null) return 1;
        if (kb == null) return -1;
        return asc ? ka.compareTo(kb) : kb.compareTo(ka);
      });
      return;
    }
    // مقاييس الأجهزة مسارٌ مستقلّ: قيمتها تأتي من كاش الفحص لا من صفّ
    // المشترك، وغير المفحوص يغوص في الاتّجاهين معاً — وهو ما لا يعبّر
    // عنه مقارنٌ عاديّ.
    if (_deviceFields.contains(_sortField)) {
      final asc = _sortDir == SortDirection.asc;
      // 🐛 كان يقرأ الكاش بالـIP وحده، بينما البطاقة تقرؤه بالـusername
      // أوّلاً. فالمشترك ذو عنوان الجهاز المخصّص (customIp) تظهر قراءته
      // على بطاقته ويغوص في الفرز كأنّه غير مفحوص. والمفتاح يُحسب مرّةً
      // لكلّ مشترك لا مرّتين في كلّ مقارنة.
      final keys = <Subscriber, double?>{
        for (final s in list)
          s: _deviceSortKey(
            _sortField,
            DeviceProbeApi.cachedForUser(s.username, company: s.companyKey) ??
                DeviceProbeApi.cached(s.ipAddress ?? '', company: s.companyKey),
          ),
      };
      list.sort((a, b) {
        final ka = keys[a];
        final kb = keys[b];
        if (ka == null && kb == null) return 0;
        if (ka == null) return 1; // غير المفحوص أسفلَ دائماً
        if (kb == null) return -1;
        return asc ? ka.compareTo(kb) : kb.compareTo(ka);
      });
      return;
    }
    // «الفري بكل النظام» (١٦ ديسمبر): الانتهاء والأيّام الباقية بتاريخ الفري كما يُعرض ([_shown]) — يُرتَّب العرض ويُعاد الأصل بمكانه.
    if (FreeUsersState.on && (_sortField == SortField.expiration || _sortField == SortField.remainingDays)) {
      final orig = Map<Subscriber, Subscriber>.identity();
      for (final s in list) {
        orig[_shown(s)] = s;
      }
      final ordered = orderSubscribers(orig.keys.toList(), _sortField, _sortDir);
      list
        ..clear()
        ..addAll([for (final d in ordered) orig[d]!]);
      return;
    }
    // «الترتيب بالنقر» — المرحلة ٥: بقيّة الحقول بقواعد كلّ القوائم ([orderSubscribers]) — مستقرٌّ، النصّ مطبَّعاً وأرقامه بقيمتها،
    // والفارغ آخراً بالاتّجاهين.
    final ordered = orderSubscribers(list, _sortField, _sortDir);
    list
      ..clear()
      ..addAll(ordered);
  }

  /// صفٌّ يحمل استهلاك اليوم من قائمته (الساس: daily_traffic_details) — غيابه فيه صفرٌ حقيقيّ (كما كان) لا مجهول؛ وايرث لنك
  /// والمُضافة والوطنيّ لا تحمله فيُقرأ من خادمنا.
  bool _rowCarriesDaily(Subscriber s) {
    final key = s.companyKey;
    if (key != null) return MergedMode.companyOf(key)?.provider == MergedProvider.sas4;
    return !(ProviderService.isEarthlink || ProviderService.isKit || ProviderService.isFtth || ProviderService.isFiberx);
  }

  /// مفتاح الترتيب بالاستهلاك (بايت) — null = لم يُقرأ (أسفل القائمة).
  int? _usageSortKey(SortField f, Subscriber s) {
    final idx = s.idx;
    final u = idx == null || idx.isEmpty ? null : SubscriberUsageStore.get(idx, company: s.companyKey)?.v;
    if (f == SortField.monthlyTraffic) return u?.month;
    // اليوم: رقم الصفّ أوّلاً (بلا كلفة)، ثمّ المقروء من خادمنا
    final row = s.dailyTrafficTotal;
    if (row != null) return row;
    if (u?.today != null) return u!.today;
    return _rowCarriesDaily(s) ? 0 : null;
  }

  // الترتيب بالاستهلاك: ما ينقص من القائمة يُجلب (الشهر لكلّ صفّ؛ اليوم لصفوفٍ لا تحمله) — مرّةً لكلّ مجموعة صفوف (التوقيع لا
  // يتأثّر بالترتيب نفسه)، والتقدّم سطرٌ فوق القائمة؛ وكلّ دفعةٍ تُعيد الترتيب.
  int? _usageSortSig;
  ({int done, int total})? _usageSortProgress;

  void _syncUsageSort(List<Subscriber> filtered) {
    final f = _sortField;
    final want = !_big && (f == SortField.monthlyTraffic || f == SortField.dailyTraffic);
    if (!want) {
      if (_usageSortSig != null) {
        _usageSortSig = null;
        _usageSortProgress = null;
        SubscriberUsageStore.cancelSortFetch();
      }
      return;
    }
    final rows = <({String idx, String? company})>[
      for (final s in filtered)
        if ((s.idx ?? '').isNotEmpty &&
            (f == SortField.monthlyTraffic || (s.dailyTrafficTotal == null && !_rowCarriesDaily(s))))
          (idx: s.idx!, company: s.companyKey),
    ];
    final sig = Object.hash(f, rows.length, Object.hashAllUnordered([for (final r in rows) '${r.company}|${r.idx}']));
    if (sig == _usageSortSig) return;
    _usageSortSig = sig;
    _usageSortProgress = null;
    if (rows.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _usageSortSig != sig) return;
      SubscriberUsageStore.ensureFor(rows, onProgress: (done, total) {
        if (!mounted || _usageSortSig != sig) return;
        setState(() => _usageSortProgress = done >= total ? null : (done: done, total: total));
      });
    });
  }

  /// يحوّل مقياس جهاز إلى رقم واحد قابل للمقارنة.
  ///
  /// اصطلاح الإشارة مقصود:
  ///   • RX الضوئي وإشارة اللاسلكي **سالبان** — الأقرب إلى الصفر أقوى.
  ///   • CCQ وسرعة LAN موجبان — الأعلى أفضل.
  ///   • حرارة الـONU موجبة — الأعلى أخطر، فـ«تنازليّ» يُقدّم الأسخن.
  ///   • منفذ LAN مفصول يُرجع -1 فيغوص تحت أيّ وصلة 10Mbps في
  ///     الاتّجاهين — المدير يريدهم آخراً دائماً لا أوّلاً في أحدهما.
  ///
  /// `null` = لا لقطة (الموجة لم تصله أو الفحص فشل) — يغوص أسفل
  /// القائمة بأيّ اتّجاه: سطرٌ غامض فوق سطور مفحوصة أسوأ من غيابه.
  static double? _deviceSortKey(SortField f, DeviceHealthSnapshot? snap) {
    if (snap == null) return null;
    switch (f) {
      case SortField.deviceRx:
        if (snap.kind != DeviceKind.ont || snap.ont == null) return null;
        return double.tryParse(snap.ont!.rxPower);
      case SortField.deviceTemp:
        if (snap.kind != DeviceKind.ont || snap.ont == null) return null;
        return double.tryParse(snap.ont!.temperature.trim());
      case SortField.deviceSignal:
        if (snap.kind != DeviceKind.ubiquiti || snap.ubnt == null) return null;
        return snap.ubnt!.signalDbm?.toDouble();
      case SortField.deviceCcq:
        if (snap.kind != DeviceKind.ubiquiti || snap.ubnt == null) return null;
        return snap.ubnt!.ccqPercent?.toDouble();
      case SortField.deviceLan:
        if (snap.kind != DeviceKind.ubiquiti || snap.ubnt == null) return null;
        final speed = snap.ubnt!.primaryLan?.speed ?? '';
        final m = RegExp(r'^(\d+)Mbps').firstMatch(speed);
        if (m == null) return snap.ubnt!.lanUp ? 0 : -1;
        return double.tryParse(m.group(1)!);
      default:
        return null;
    }
  }

  static const _deviceFields = {
    SortField.deviceRx,
    SortField.deviceTemp,
    SortField.deviceSignal,
    SortField.deviceCcq,
    SortField.deviceLan,
  };


  Map<SubscriberFilter, int> _counts() {
    // Manager-scoped so chip counters reflect the current sub-manager
    // pick: 'متصل (3)' means 3 online subs UNDER that manager, not 3
    // across the whole tenant. Matches v1 behaviour.
    final src = _managerScoped;
    // 2026-10-12: العدّادات العاديّة على القائمة المرئيّة (بلا المهمَل)
    // حتى تطابق ما تعرضه الشاشة؛ و«مهمَل» وحده يعدّ المستثنَين. نُثبِّتها
    // قائمةً حتى لا يُعاد ترشيح `isAbandoned` مع كلّ عدّاد.
    // «الفري بكل النظام» (١٦ ديسمبر): يوزر الفري بانتهائه كما يُعرض ([_shown]) — نسخةٌ مرّةً لكلّ صفّ، ولا نسخ بلا قسم الفري.
    final visible = [
      for (final s in src)
        if (!s.isAbandoned) FreeUsersState.on ? _shown(s) : s,
    ];
    return {
      SubscriberFilter.all: visible.length,
      SubscriberFilter.active: visible.where((s) => s.isActive).length,
      // 2026-07-16: نفس التغيير في العدّ — مطابق لمنطق الفلتر أعلاه.
      SubscriberFilter.online:
          visible.where((s) => s.isOnline && !s.isExpired).length,
      SubscriberFilter.offline: visible.where((s) => s.isOffline).length,
      SubscriberFilter.disabled: visible.where((s) => s.isDisabled).length,
      SubscriberFilter.expired: visible.where((s) => s.isExpired).length,
      SubscriberFilter.debtors: visible.where((s) => s.hasDebt).length,
      SubscriberFilter.nearExpiry: visible.where((s) => s.isNearExpiry).length,
      SubscriberFilter.onlineNoPlan:
          visible.where((s) => s.isOnline && s.isExpired).length,
      SubscriberFilter.neglected: src.where((s) => s.isAbandoned).length,
    };
  }

  // ───────── selection ─────────
  /// مفتاح الصفّ في التحديد: شركته ثمّ رقمه (٩ نوفمبر — التحقّق الثاني من 179) — الرقم وحده يجمع صفّين من شركتين.
  static String _selKey(Subscriber s) => '${s.companyKey ?? ''}|${s.idx}';

  void _toggleSelect(Subscriber s) {
    final id = s.idx;
    if (id == null || _mergedOn) return;
    final k = _selKey(s);
    HapticFeedback.selectionClick();
    final wasSelecting = _selectionMode;
    setState(() {
      if (_selected.contains(k)) {
        _selected.remove(k);
        if (_selected.isEmpty) _selectionMode = false;
      } else {
        _selected.add(k);
        _selectionMode = true;
      }
    });
    if (!wasSelecting && _selectionMode) _warmBulkCapability();
  }

  void _enterSelectionWith(Subscriber s) {
    final id = s.idx;
    // «كل الشركات»: العمليّات الجماعيّة للشركة وحدها (مساراتها لا تُوجَّه)
    if (id == null || _mergedOn) return;
    HapticFeedback.selectionClick();
    final wasSelecting = _selectionMode;
    setState(() {
      _selectionMode = true;
      _selected.add(_selKey(s));
    });
    if (!wasSelecting) _warmBulkCapability();
  }

  /// حكم الخادم على التجديد الجماعيّ لهذا المدير — يُسأل لحظة دخول وضع
  /// التحديد (من الكاش إن كان طازجاً)، فيظهر «تجديد» مقفلاً بسببه قبل أن
  /// يُضغط. ايرث لنك مقفلٌ بلا سؤال، ومن لا يملك التفعيل مقفلٌ بصلاحيّته.
  void _warmBulkCapability() {
    if (ProviderService.isEarthlink ||
        ActiveCompany.current?.sasCode == 'earthlink') {
      return;
    }
    if (!Perms.hasAny(const ['subscribers.activate', 'subscribers.extend'])) {
      return;
    }
    unawaited(BulkActivateApi.capability());
  }

  /// للاختبار (مراجعة 179): تحديدٌ كما لو حُدّد صفّاً صفّاً — «كل الشركات» لا يدخل التحديد من الواجهة، والاختبار يثبت أنّ العمليّات
  /// الجماعيّة ترفض صفوفه ولو وصلت ([_bulkRowsOrRefuse]) ولا يُرسل شيء.
  @visibleForTesting
  void debugSelect(Iterable<Subscriber> rows) => setState(() {
        _selected.addAll(rows.where((s) => s.idx != null).map(_selKey));
        _selectionMode = _selected.isNotEmpty;
      });

  void _exitSelection() {
    setState(() {
      _selectionMode = false;
      _selected.clear();
    });
  }

  /// «تحديد الكلّ» (رأس جدول الحاسبة وشريط التحديد): كالنقر صفّاً صفّاً — في «كل الشركات» لا تحديد (مانع التحقّق الثاني من 179:
  /// كان الرأس يتخطّى الحارس فتذهب العمليّات الجماعيّة للمفتوحة بأرقام صفوف شركاتٍ أخرى).
  void _selectAllOnPage(List<Subscriber> page) {
    if (_mergedOn) return;
    setState(() {
      final selectable = page.where((s) => s.idx != null).toList();
      final allOn = selectable.every((s) => _selected.contains(_selKey(s)));
      if (allOn) {
        for (final s in selectable) {
          _selected.remove(_selKey(s));
        }
        if (_selected.isEmpty) _selectionMode = false;
      } else {
        for (final s in selectable) {
          _selected.add(_selKey(s));
        }
        if (_selected.isNotEmpty) _selectionMode = true;
      }
    });
  }

  /// How many selected rows currently carry debt. Powers the bulk
  /// pay-debt button — hidden when zero so the bar doesn't offer an
  /// action that would open an empty sheet.
  int get _selectedDebtorCount =>
      _filteredSubscribersForBulk().where((s) => s.hasDebt).length;

  /// Per-action counts for the bulk bar. The disable button only
  /// affects rows currently enabled; the enable button only affects
  /// rows currently disabled. Showing the count next to each button
  /// (مطلب 2026-06-07) lets the admin see e.g. "تعطيل (1)" + "تفعيل (2)"
  /// when the selection mixes states, so they pick the right action
  /// without unstacking the selection.
  int get _enabledInSelection =>
      _filteredSubscribersForBulk().where((s) => !s.isDisabled).length;
  int get _disabledInSelection =>
      _filteredSubscribersForBulk().where((s) => s.isDisabled).length;

  /// Rows currently online — the disconnect button affects only
  /// these. Subscribers who aren't connected have no session to
  /// kick, so we skip them in the loop AND hide the count when zero.
  int get _onlineInSelection =>
      _filteredSubscribersForBulk().where((s) => s.isOnline).length;

  /// مطلب 2026-06-11: زر فصل المستخدم الفردي على بطاقة المتصل.
  /// نفس مسار الـbulk-disconnect (SubscribersApi.disconnect + notifyChange
  /// + _refresh) لكن لمشترك واحد. confirm dialog قبل الإجراء لأنه
  /// مؤثّر على المستخدم النهائي.

  /// إرسال تذكير دين من زر الكرت مباشرة. طلب 2026-07-13: يظهر لكل مدين
  /// بغض النظر عن حالة الاتصال. يستعمل نفس مسار زر الديون في شاشة
  /// التفاصيل — WhatsAppApi.sendTemplateForSubscriber → قالب debt_reminder
  /// المعرّف للمدير + إرسال عبر جلسة الواتساب النشطة.
  final Set<String> _debtReminderInFlight = {};
  Future<void> _sendDebtReminderFromList(Subscriber s) async {
    if (_debtReminderInFlight.contains(s.username)) return;
    setState(() => _debtReminderInFlight.add(s.username));
    try {
      final result = await WhatsAppApi.sendTemplateWithPreview(
        context: context,
        sub: s,
        templateType: 'debt_reminder',
      );
      if (!mounted) return;
      if (result.reason == 'cancelled') return;
      final ok = result.ok;
      final okMsg = 'subscribers.wa_debt_reminder_sent'.tr();
      final chArabic = result.channelArabic;
      final msg = ok
          ? (result.message ??
              (chArabic != null ? tl('{0} · عبر {1}', [okMsg, chArabic]) : okMsg))
          : (result.message ?? 'subscribers.wa_message_send_failed'.tr());
      showSheetSnack(context, msg, isError: !ok);
    } finally {
      if (mounted) {
        setState(() => _debtReminderInFlight.remove(s.username));
      }
    }
  }

  /// «تسديد» من شريط الدين في الكارت. يفتح نفس شيت التفاصيل بلا
  /// اختصار (قاعدة: عمليّات المشترك تطابق v1 حرفيّاً).
  ///
  /// ⚠️ لا بثّ هنا: الشيت نفسه يُطلق `SubscriberEvents.notifyChange` عند
  /// النجاح (pay_debt_sheet.dart) فيُسقط الكاش ويتحدّث الصفّ والدين
  /// والرئيسيّة. وكان `dataChanged.value++` هنا بثّاً ثانياً للحدث نفسه —
  /// جلبٌ مكرّرٌ بلا داعٍ (ومرّتان لكارت الإيرادات الذي لا يُهدّئ).
  Future<void> _payDebtFromList(Subscriber s) async {
    await showPayDebtSheet(context, s);
  }

  /// «نقرة شارة الأيّام» (المالك ١٩ ديسمبر: «شاره الايام اي خلي النقر يفتح تفعيل») ⇒ شيت «تجديد الاشتراك» بصفحة المشترك نفسه
  /// وبشروطه: يوزر الفري ⇒ «بيع فري» بصلاحيّته وقفل صفحته (الشيت يحوّله)؛ وغيره ⇒ مزوّدٌ لا يُخفي التفعيل + صلاحيّة التفعيل في
  /// صفحة الصفّ + لا قفل مالٍ لشركته. وضع التحديد بلا اختصار (النقرة تحدّد). ما لا يُسمح ⇒ نقرة الشارة نقرة الكارت كما كانت.
  /// ⚠️ لا بثّ هنا: الشيت يُطلق `SubscriberEvents.notifyChange` عند النجاح (كالتسديد أعلاه).
  bool _canActivateFromList(Subscriber s) {
    if (_selectionMode) return false;
    if (FreeUsersState.itemFor(s) != null) {
      return Perms.has('free.sell') && MergedOps.writeLock(s) == null;
    }
    final hides = s.companyKey == null
        ? providerHidesAction('subscribers.activate')
        : rowProviderHidesAction(s, 'subscribers.activate');
    return !hides &&
        MergedMode.can(s.companyKey, 'subscribers.activate') &&
        MergedOps.moneyLock(s) == null;
  }

  Future<void> _activateFromList(Subscriber s) async {
    await showActivateSheet(context, s);
  }

  Future<void> _openSortSheet() async {
    final r = await showSortSheet(
      context,
      currentField: _sortField,
      currentDirection: _sortDir,
    );
    if (r != null) {
      setState(() {
        _sortField = r.field;
        _sortDir = r.direction;
        _visibleCount = _kPageStep;
      });
      unawaited(SubscriberSortPrefs.save(_filter, r.field, r.direction));
      if (_big) _bigReload();
    }
  }

  String _sortLabel() => sortFieldLabel(_sortField);

  /// الحاسبة: رأس العمود أو القائمة المنسدلة — الحقل نفسه يعكس الاتّجاه، وحقلٌ جديد يبدأ تنازليّاً.
  void _setSort(SortField field, {bool toggle = true}) {
    setState(() {
      if (toggle && field == _sortField) {
        _sortDir = _sortDir == SortDirection.desc ? SortDirection.asc : SortDirection.desc;
      } else {
        _sortField = field;
        _sortDir = SortDirection.desc;
      }
      _visibleCount = _kPageStep;
    });
    unawaited(SubscriberSortPrefs.save(_filter, _sortField, _sortDir));
    if (_big) _bigReload();
  }

  /// الفلاتر الفعّالة بسطر العدد («تطبيق: متوقّفة · بلا رقم ×») — null ⇒ لا وسم.
  String? _resultTag() {
    final parts = [
      if (_appFilterShown && _appFilter != null) tl('تطبيق: {0}', [appStateLabel(_appFilter!)]),
      if (_phoneOn != null) PhoneFilters.label(_phoneOn!),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// شيت «تصفية القائمة» — النسخة الخفيفة من المخطّط: بلا رأس مفصول،
  /// عنوان 16/w700 مع «إعادة تعيين» في الطرف، شرائح، ثمّ زرّ «تطبيق».
  /// يستبدل صفّ `_ManagerFilterBar` المسطّح الذي كان تحت البحث.
  Future<void> _openManagerFilterSheet() async {
    // الكبير: عدّادات الهاتف تُسأل مع فتح الورقة إن لزم (والورقة تُعاد حين تصل — [_bigPhoneTick])
    _bigPhoneOnOpen();
    final picked = await showAppSheet<({Set<String> managers, Set<String> packages, FiberFilter? fiber, AppState? app, PhoneFilter? phone})>(
      barrierColor: AppColors.scrim,
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(R.sheet)),
      ),
      builder: (ctx) => _ManagerFilterSheet(
        current: _managerFilter,
        managers: _availableManagers,
        currentPackages: _packageFilter,
        packages: _availablePackages,
        single: _big,
        fiberRows: _fiberShown ? [for (final s in _all) if (!s.isAbandoned) s] : const [],
        currentFiber: _fiber,
        appCounts: _appFilterShown ? appStateCountsFor(_managerScoped.where((s) => !s.isAbandoned)) : null,
        currentApp: _appFilter,
        phoneView: _phoneFilterShown ? _phoneView : null,
        phoneRefresh: _bigPhoneTick,
        currentPhone: _phoneOn,
      ),
    );
    if (picked == null) return; // أُغلق بلا «تطبيق»
    if (_appFilterShown) _appFilter = picked.app;
    if (_phoneFilterShown && _phoneReady) _phoneFilter = picked.phone;
    _applyFilters(picked.managers, picked.packages, fiber: picked.fiber);
  }

  /// المدراء والباقات — من ورقة التصفية (الهاتف) أو القائمتين المنسدلتين (الحاسبة)؛ أكثر من واحدٍ بكلّ قسم (٢ ديسمبر).
  /// الحساب الكبير واحدٌ لكلّ قسم: صفحاته من الساس بمعرّفٍ واحد (parent_id/profile_id) — الأوّل وحده، ولا فلتر وهميّ لاسمٍ بلا معرّف.
  void _applyFilters(Iterable<Object?> managers, Iterable<Object?> packages, {FiberFilter? fiber}) {
    setState(() {
      _managerFilter = normalizeFilterSet(managers);
      _packageFilter = normalizeFilterSet(packages);
      if (fiber != null) _fiber = fiber;
      _visibleCount = _kPageStep;
      if (_big) {
        final m = _managerFilter.isEmpty ? null : _managerFilter.first;
        _bigParentId = _bigManagerId(m);
        _managerFilter = _bigParentId == null ? const {} : {m!}; // مديرٌ لا معرّف له في الساس: لا فلتر وهميّ
        final p = _packageFilter.isEmpty ? null : _packageFilter.first;
        _bigProfileId = _bigPackageId(p);
        _packageFilter = _bigProfileId == null ? const {} : {p!};
      }
    });
    if (_big) _bigReload();
  }

  Future<void> _openBulkDisconnect() async {
    final rows = _bulkRowsOrRefuse(_filteredSubscribersForBulk());
    if (rows == null) return;
    final online = rows.where((s) => s.isOnline && s.idx != null).toList();
    if (online.isEmpty) return;
    final confirm = await showConfirmSheet(
      context,
      icon: LucideIcons.power300,
      tone: AppTone.danger,
      title: 'subscribers.disconnect_users'.tr(),
      message: 'subscribers.disconnect_users_body'
          .tr(namedArgs: {'count': '${online.length}'}),
      confirmLabel: 'subscribers.disconnect'.tr(),
    );
    if (confirm != true || !mounted) return;

    _showProgress('subscribers.disconnect_users'.tr());
    var ok = 0, fail = 0;
    for (final s in online) {
      final res = await SubscribersApi.disconnect(s.idx!);
      res.ok ? ok++ : fail++;
    }
    if (!mounted) return;
    // الحوار على الـNavigator الجذر (showDialog): الإغلاق بأقرب Navigator كان يُغلق صفحة القسم على الحاسبة ويُبقي الحوار — «يصفن».
    Navigator.of(context, rootNavigator: true).pop(); // close progress
    _exitSelection();
    // Disconnect doesn't change DB state (just kicks the live
    // session), but the online overlay should refresh so the rows
    // stop showing the connected badge. notifyChange triggers the
    // shared dataChanged → screens re-fetch.
    if (ok > 0) SubscriberEvents.notifyChange();
    await _refresh();
    if (!mounted) return;
    showSheetSnack(
      context,
      'subscribers.disconnected_count'.tr(namedArgs: {
        'ok': '$ok',
        'fail': fail > 0
            ? ' — ${'subscribers.failed_count'.tr(namedArgs: {'n': '$fail'})}'
            : '',
      }),
      isError: fail != 0,
    );
  }

  /// Resolve the selected idx set back to the live Subscriber objects
  /// the bulk sheets need (debt, name, balance). The full list comes
  /// from the same _subs we render — we just filter by idx membership.
  List<Subscriber> _filteredSubscribersForBulk() {
    if (_selected.isEmpty) return const [];
    return _all
        .where((s) => s.idx != null && _selected.contains(_selKey(s)))
        .toList();
  }

  /// صفوف العمليّة الجماعيّة — صفٌّ بمفتاح شركة («كل الشركات») ⇒ السبب ولا شيء ([MergedOps.bulkRefusal]): مساراتها للجلسة
  /// المفتوحة وحدها، فلا تُرسل أرقام صفوف شركةٍ أخرى إليها.
  List<Subscriber>? _bulkRowsOrRefuse(List<Subscriber> rows) {
    final refused = MergedOps.bulkRefusal(rows);
    if (refused == null) return rows;
    showSheetSnack(context, refused, isError: true);
    return null;
  }

  /// «المستثنون من الرسائل»: إيقاف رسائل النظام عن المحدَّدين دفعةً (أو السماح بها لمن أُوقفت عنه منهم) — للصفحة المفتوحة وحدها.
  Future<void> _openBulkMessages() async {
    final rows = _bulkRowsOrRefuse(_filteredSubscribersForBulk());
    if (rows == null || rows.isEmpty) return;
    final done = await showBulkMessageExclusionSheet(context, subjects: [for (final s in rows) mxSubjectOf(s)]);
    if (!mounted || done != true) return;
    _exitSelection();
  }

  Future<void> _openBulkPayDebt() async {
    final debtors =
        _filteredSubscribersForBulk().where((s) => s.hasDebt).toList();
    if (debtors.isEmpty) return;
    await showBulkPayDebtSheet(context, subs: debtors);
    if (!mounted) return;
    _exitSelection();
    // The sheet itself fires SubscriberEvents.notifyChange on any
    // success, which triggers _onDataChanged → _refresh. We still
    // exit selection mode here so the bulk bar collapses regardless.
  }

  Future<void> _openBulkActivate() async {
    final selected = _bulkRowsOrRefuse(_filteredSubscribersForBulk());
    if (selected == null || selected.isEmpty) return;
    final keep = await showBulkActivateSheet(context, subs: selected);
    if (!mounted) return;
    // لم تُفتح أصلاً (حكم الخادم بالمنع): التحديد كما هو.
    if (keep == null) return;
    // كالويب: يبقى محدّداً من لم يُفعَّل ويجوز إرساله ثانيةً (رُفض، لم يُنفَّذ،
    // لم تُجلب بياناته، أو خارج حدّ الدفعة) — ليُكمَل بعد معالجة السبب، لا
    // ليُعاد تحديده باليد. ولا أحد ⇒ خروجٌ من التحديد.
    if (keep.isEmpty) {
      _exitSelection();
      return;
    }
    setState(() {
      _selected
        ..clear()
        ..addAll(selected.where((s) => keep.contains(s.idx)).map(_selKey));
      _selectionMode = _selected.isNotEmpty;
    });
  }

  Future<void> _bulk(_BulkAction action) async {
    // For toggle actions filter the selection to rows that actually
    // need the flip — disabling an already-disabled row is a no-op
    // that wastes a network call AND inflates the failure count when
    // the backend rejects it. Delete affects the whole selection.
    final selectedSubs = _bulkRowsOrRefuse(_filteredSubscribersForBulk());
    if (selectedSubs == null) return;
    final eligible = switch (action) {
      _BulkAction.disable => selectedSubs.where((s) => !s.isDisabled).toList(),
      _BulkAction.enable => selectedSubs.where((s) => s.isDisabled).toList(),
      _BulkAction.delete => selectedSubs,
    };
    final ids = eligible.map((s) => s.idx).whereType<String>().toList();
    if (ids.isEmpty) return;
    final confirm = await _confirmBulk(action, ids.length);
    if (!confirm || !mounted) return;

    _showProgress(action.label);
    var ok = 0, fail = 0;
    for (final id in ids) {
      final success = await switch (action) {
        _BulkAction.disable => SubscribersApi.toggle(id, enable: false),
        _BulkAction.enable => SubscribersApi.toggle(id, enable: true),
        // delete now returns a structured result so we map to bool
        // before tallying. The error message is already surfaced via
        // the per-row tracking in the single-delete confirm flow;
        // bulk just counts ok/fail and shows a summary snackbar.
        _BulkAction.delete => SubscribersApi.delete(id).then((r) => r.ok),
      };
      success ? ok++ : fail++;
    }
    if (!mounted) return;
    // الحوار على الـNavigator الجذر (showDialog): الإغلاق بأقرب Navigator كان يُغلق صفحة القسم على الحاسبة ويُبقي الحوار — «يصفن».
    Navigator.of(context, rootNavigator: true).pop(); // close progress
    _exitSelection();
    if (ok > 0) SubscriberEvents.notifyChange();
    await _refresh();
    if (!mounted) return;
    showSheetSnack(
      context,
      'subscribers.done_count'.tr(namedArgs: {
        'ok': '$ok',
        'fail': fail > 0
            ? ' — ${'subscribers.failed_count'.tr(namedArgs: {'n': '$fail'})}'
            : '',
      }),
      isError: fail != 0,
    );
  }

  /// تأكيد إجراء جماعي — بالقوقعة الموحّدة لا `AlertDialog`.
  ///
  /// ⚠️ نفس الإجراء على مشترك واحد يُؤكَّد بشيت، وعلى عشرة كان يُؤكَّد
  /// بحوار Material خام: نمطان لفعل واحد، والأخطر منهما — الجماعي —
  /// كان يبدو أخفّ. (طلب المستخدم 2026-08-30: مودالات الجماعي تُشبه
  /// مودالات كارت المشترك.)
  Future<bool> _confirmBulk(_BulkAction action, int count) async {
    final destructive = action == _BulkAction.delete;
    final res = await showConfirmSheet(
      context,
      icon: switch (action) {
        _BulkAction.delete => LucideIcons.trash2300,
        _BulkAction.disable => LucideIcons.ban300,
        _BulkAction.enable => LucideIcons.circleCheck300,
      },
      tone: destructive ? AppTone.danger : AppTone.brand,
      title: 'subscribers.confirm_bulk_action'
          .tr(namedArgs: {'label': action.label, 'count': '$count'}),
      subtitle: 'subscribers.bulk_selected'.tr(namedArgs: {'count': '$count'}),
      message: destructive
          ? 'subscribers.confirm_bulk_delete'.tr(namedArgs: {'count': '$count'})
          : 'subscribers.confirm_bulk_generic'
              .tr(namedArgs: {'label': action.label, 'count': '$count'}),
      confirmLabel: action.label,
    );
    return res ?? false;
  }

  void _showProgress(String label) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(R.lg),
        ),
        child: Padding(
          padding: const EdgeInsets.all(Sp.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: AppColors.brand),
              const SizedBox(height: Sp.md),
              Text('subscribers.busy_action'.tr(namedArgs: {'label': label}),
                  style: AppType.label(color: AppColors.textHi)),
            ],
          ),
        ),
      ),
    );
  }

  // ───────── build ─────────
  /// شريط تبويب فايبر اكس: «الانترنت» / «الخدمة الترفيهية» — يُعرض لوكيل فايبر اكس وحده.
  Widget _fxTabBar() {
    Widget pill(String label, bool active, VoidCallback onTap) => Expanded(
          child: GestureDetector(
            onTap: onTap,
            child: Container(
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(vertical: Sp.sm + 2),
              decoration: BoxDecoration(
                color: active ? AppColors.brand : AppColors.surfaceInput,
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Text(label,
                  style: AppType.bodyBold(
                      color: active ? AppColors.onBrand : AppColors.textMid)),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, 0),
      child: Row(children: [
        pill(tl('مشتركون الانترنت'), !_fxEntMode, () {
          if (_fxEntMode) setState(() => _fxEntMode = false);
        }),
        const SizedBox(width: Sp.sm),
        pill(tl('الخدمة الترفيهية'), _fxEntMode, () {
          if (!_fxEntMode) setState(() => _fxEntMode = true);
        }),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (_locked) return const _SubscribersLocked();
    // فايبر اكس بوضع «الخدمة الترفيهية»: الشريط نفسه أعلاه ثمّ قائمة المحتوى (قراءةٌ فقط) بدل مشتركي الانترنت.
    if (ProviderService.isFiberx && _fxEntMode) {
      return Scaffold(
        backgroundColor: AppColors.bg,
        body: SafeArea(
          bottom: false,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, 0),
              child: TabHeader(title: 'subscribers.title'.tr(), help: HelpSection.subscribers),
            ),
            _fxTabBar(),
            const SizedBox(height: Sp.sm),
            const Expanded(child: FiberxEntertainmentView()),
          ]),
        ),
      );
    }
    // ⚡ تُحسب مرّةً واحدة للإطار (تدقيق أداء 2026-08-31).
    //
    // كانت `_filteredAll` تُستدعى ثلاثاً و`_counts()` ثلاثاً
    // و`_availableManagers` مرّتين في البناء الواحد — وكلّها جالبات
    // تُعيد الحساب كاملاً في كلّ قراءة. و`_counts()` وحدها ثمانية
    // مرورات على القائمة، فثلاث استدعاءات = 24 مروراً على 384 مشتركاً
    // في كلّ إطار، وكلّ ضغطة مفتاح في البحث تُطلق إطاراً.
    //
    // لا ذاكرة بمفتاح إبطال هنا عمداً: مفتاح خاطئ يعني قائمةً بائتة،
    // وهي عطل أسوأ من الثقل. الحساب مرّة لكلّ إطار يُبقي الصحّة
    // مضمونةً بالبناء.
    // الكبير: الخادم فلتر ورتّب وبحث — الصفوف المحمَّلة كما وصلت، والباقي من مجموع التبويب كلّه.
    _tableMode = _paneMode;
    final filtered = _big ? _bigRows : _filteredAll;
    _syncUsageSort(filtered);
    final counts = _big ? _bigCountsMap() : _counts();
    final managers = _availableManagers;
    final packages = _availablePackages;
    final page = _big ? _bigRows : filtered.take(_visibleCount).toList();
    final remaining = _big
        ? (_bigTotal > _bigRows.length ? _bigTotal - _bigRows.length : 0)
        : filtered.length - page.length;

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: _withDetailPane(SafeArea(
        bottom: false,
        // ٥ نوفمبر: الهنت يطفو فوق شريط التنقّل (الغلاف يمدّ الجسم تحته — extendBody) — لا يُضاف للعمود فيختفي تحته
        child: Stack(children: [
        Column(
          children: [
            if (ProviderService.isFiberx) _fxTabBar(),
            // ⚠️ **عمر البيانات على الشاشة لا في الكود.** حين تُعرض
            // نسخةٌ محفوظة بلا شبكة، يجب أن يعرف المدير أنّها قديمة
            // قبل أن يقول لزبونه «عليك ٢٥ ألفاً». رقمٌ قديمٌ بلا علامة
            // يُتّخذ عليه قرار — وهو أسوأ من لا رقم.
            if (SubscribersApi.offlineSnapshotAt != null)
              _OfflineBanner(at: SubscribersApi.offlineSnapshotAt!),
            // «عرض الشهرين الخاص» (فايبر الجزيرة، ٢ ديسمبر): طلبات المشتركين المعلّقة بموقع الشحن — للشركة المفتوحة، لا في «كل الشركات»
            if (!_mergedOn) const PayOffersStrip(),
            // ⚠️ البنية هنا ليست تجميلاً: كانت أربعة صفوف ثابتة فوق
            // القائمة (بحث · شرائح · فرز · ترقيم) تحجز نحو ثلث الشاشة
            // قبل أن يُرى مشترك واحد. الآن الشرائح وحدها تثبت — وهي
            // التنقّل الأساسي — والبحث وشريط الفرز يمشيان مع التمرير.
            Expanded(
              child: RefreshIndicator(
                color: AppColors.brand,
                onRefresh: () => _refresh(pull: true),
                child: _loading
                    // أوّل تحميل: العنوان وأزرار الأعلى بمكانها فوق الدوّارة —
                    // لا تختفي الإعدادات والإشعارات والمساعد حتّى تصل القائمة.
                    ? Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                                Sp.lg, Sp.sm, Sp.lg, 0),
                            child: TabHeader(title: 'subscribers.title'.tr(), help: HelpSection.subscribers),
                          ),
                          // V4: هيكل القائمة بالزجاجي والمودرن (LookLoading)؛ «أساسي» الدوّارة كما كانت
                          Expanded(
                            child: LookLoading(
                              child: Center(
                                  child: CircularProgressIndicator(
                                      color: AppColors.brand)),
                            ),
                          ),
                        ],
                      )
                    : NotificationListener<ScrollMetricsNotification>(
                        // ١٧ ديسمبر (المالك: «اختفاء الفلترة … الا اطلع وادخل للبرنامج»): قائمةٌ قصُرت بعد النزول (بحثٌ أو فلتر)
                        // يصحّح Flutter موضعها للأعلى بلا إشعار المتحكّم ⇒ كان المختصر يبقى مكان الشرائح. تغيّر المقاييس يعيد الحساب.
                        onNotification: (n) {
                          if (n.depth == 0) _onScroll(); // القائمة نفسها لا شريطٌ أفقيٌّ داخلها
                          return false;
                        },
                        child: CustomScrollView(
                        controller: _scrollCtrl,
                        // بلا هذا لا يعمل السحب للتحديث حين يفرغ الفلتر:
                        // المحتوى يملأ الشاشة تماماً ولا يفيض، فلا
                        // إفراط تمرير تلتقطه `RefreshIndicator`. كان
                        // `_EmptyState` يحمل `ListView` لهذا الغرض —
                        // وهو ما فجّر الشاشة.
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          SliverToBoxAdapter(
                            child: Column(
                              children: [
                                Padding(
                                  // ‎8 تحت الشقّ (لا ‎12): أزرار الأعلى في
                                  // موضعها من الرئيسيّة نفسه حرفيّاً.
                                  padding: _paneMode
                                      ? EdgeInsets.fromLTRB(_hPad, Sp.xl, _hPad, Sp.lg)
                                      : const EdgeInsets.fromLTRB(
                                          Sp.lg, Sp.sm, Sp.lg, Sp.sm),
                                  child: _selectionMode
                                      ? _SelectionHeader(
                                          count: _selected.length,
                                          total: page.length,
                                          onExit: _exitSelection,
                                          onSelectAll: () =>
                                              _selectAllOnPage(page),
                                        )
                                      : _paneMode
                                      ? _desktopHeader(counts, managers, packages)
                                      : _ListHeader(
                                          controller: _searchCtrl,
                                          total:
                                              counts[SubscriberFilter.all] ??
                                                  0,
                                          online: counts[
                                                  SubscriberFilter.online] ??
                                              0,
                                          sortActive: _sortField !=
                                                  SortField.remainingDays ||
                                              _sortDir != SortDirection.desc,
                                          filterActive: _managerFilter.isNotEmpty || _packageFilter.isNotEmpty || (_fiber.isActive && _fiberShown) || (_appFilterShown && _appFilter != null) || _phoneOn != null,
                                          sortLabel: _sortLabel(),
                                          onSort: _openSortSheet,
                                          onFilter: managers.isEmpty && packages.isEmpty && !_fiberShown && !_appFilterShown && !_phoneFilterShown
                                              ? null
                                              : _openManagerFilterSheet,
                                          // 2026-08-29: زرّ فحص الأجهزة انتقل من شريط شرائح
                                          // الفرز إلى هنا بجانب الفرز والتصفية — طلب المستخدم.
                                          probing: _probing,
                                          onScanDevices: _onRadar,
                                          showScan: _scanAllowed,
                                          vpnOn: VpnNow.mode.value,
                                          onVpn: _vpnButton ? _toggleVpn : null,
                                        ),
                                ),
                                // «كل الشركات»: الشركات بعدد كلٍّ منها — اضغط شركة لعرض مشتركيها وحدها
                                if (_mergedOn && !_selectionMode && _merged != null)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(Sp.lg, 0, Sp.lg, Sp.sm),
                                    child: MergedCompanyStrip(
                                      countOf: (c) => _merged?.countOf(c.key),
                                      total: _merged?.total,
                                      problemOf: _mergedProblem,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (_paneMode)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: EdgeInsets.fromLTRB(_hPad, 0, _hPad, Sp.lg),
                                child: FilterChipsBar(
                                  wrap: true,
                                  current: _filter,
                                  counts: counts,
                                  onSelect: _selectFilter,
                                ),
                              ),
                            )
                          else
                          SliverPersistentHeader(
                            pinned: true,
                            delegate: _ChipsBarDelegate(
                              compact: _compactHeader,
                              compactChild: _CompactSearchBar(
                                controller: _searchCtrl,
                                filterActive: _managerFilter.isNotEmpty || _packageFilter.isNotEmpty || (_fiber.isActive && _fiberShown) || (_appFilterShown && _appFilter != null) || _phoneOn != null,
                                onFilter: managers.isEmpty && packages.isEmpty && !_fiberShown && !_appFilterShown && !_phoneFilterShown
                                    ? null
                                    : _openManagerFilterSheet,
                                onBackToTop: _backToTop,
                              ),
                              // bg: «أساسي»/«مودرن» = bgSolid نفسه؛ «زجاجي» شفّاف وزجاجه من [_ChipsBarDelegate] حين يمرّ المحتوى تحته.
                              child: ColoredBox(
                                color: AppColors.bg,
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    FilterChipsBar(
                                      current: _filter,
                                      counts: counts,
                                      onSelect: _selectFilter,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          SliverToBoxAdapter(
                            child: Column(
                              children: [
                                if (!_selectionMode && !_paneMode)
                                  _ResultSortBar(
                                    count: filtered.length,
                                    sortLabel: _sortLabel(),
                                    descending: _sortDir == SortDirection.desc,
                                    onTap: _openSortSheet,
                                    // «حالة تطبيق المشترك» (١١ ديسمبر): الفلتر الفعّال بسطر العدد نفسه — × تشيله (بلا سطرٍ جديد)
                                    tag: _resultTag(),
                                    onClearTag: () {
                                      setState(() {
                                        _appFilter = null;
                                        _phoneFilter = null;
                                        _visibleCount = _kPageStep;
                                      });
                                      // الكبير: الفلتر كان صفحةً من الخادم ⇒ تُعاد بلاه
                                      if (_big) _bigReload();
                                    },
                                  ),
                                // الترتيب بالاستهلاك: التقدّم حتى تكتمل القراءة، ثمّ من بقي بلا قراءة (أسفل القائمة)
                                if (!_selectionMode && !_big &&
                                    (_sortField == SortField.monthlyTraffic || _sortField == SortField.dailyTraffic))
                                  _UsageSortNote(
                                    progress: _usageSortProgress,
                                    label: _sortLabel(),
                                    missing: _usageSortProgress != null
                                        ? 0
                                        : filtered.where((s) => _usageSortKey(_sortField, s) == null).length,
                                  ),
                                // مطلب 2026-07-14: كارت "إجمالي الديون" (نظير v1 —
                                // subscribers_screen.dart:875) — يظهر عند فلتر "المدينون"
                                // ويحترم تلقائياً فلتر المدير الفرعي لأنّه يحسب من
                                // _filteredAll الي بنفسه محكوم بـ_managerScoped.
                                if (_filter == SubscriberFilter.debtors &&
                                    !_selectionMode &&
                                    !_big)
                                  _DebtSummaryCard(
                                    subscribers: filtered,
                                    agedOver: _debtAgedOver,
                                    onAgedOver: (d) => setState(() {
                                      _debtAgedOver = d;
                                      _visibleCount = _kPageStep;
                                    }),
                                  ),
                                // الكبير: مجموع الديون من الخادم (قراءة كلّ المدينين، لا الصفحة المحمَّلة) حين يكتمل
                                if (_big &&
                                    _filter == SubscriberFilter.debtors &&
                                    !_selectionMode &&
                                    !_bigDebtorsUnsupported &&
                                    _query.trim().isEmpty &&
                                    _bigCounts?.debtors != null &&
                                    _bigCounts?.totalDebt != null)
                                  _DebtSummaryCard(
                                      subscribers: const [],
                                      total: _bigCounts!.totalDebt,
                                      count: _bigCounts!.debtors),
                                if (_big &&
                                    _filter == SubscriberFilter.debtors &&
                                    !_bigDebtorsUnsupported &&
                                    (_bigCounts?.debtorsPending ?? false))
                                  _BigNotice(text: 'subscribers.big_debtors_counting'.tr()),
                                // الكبير: ما يختلف — «مديون» لشركةٍ دينها على دفترنا نصٌّ صريح بدل قائمةٍ فارغة، وخطأ الصفحة برسالته.
                                if (_big && _filter == SubscriberFilter.debtors && _bigDebtorsUnsupported)
                                  _BigNotice(text: 'subscribers.big_debtors_unavailable'.tr()),
                                if (_big && _bigError != null)
                                  _BigNotice(text: _bigError!, onRetry: _bigReload),
                                if (_mergedOn && _merged != null && _mergedNoticeText(_merged!) != null)
                                  _BigNotice(text: _mergedNoticeText(_merged!)!, onRetry: _refresh),
                                // 2026-09-14: عدّاد «يفحص الأجهزة n/N» حُذف بطلب صاحب
                                // المشروع — الدوّارة داخل زرّ فحص الأجهزة تكفي للدلالة
                                // على أنّ موجةً تعمل، وصفٌّ إضافيّ فوق القائمة يزاحم
                                // كلّ نتيجة.
                                //
                                // ⚠️ وحذفه **تسريعٌ لا تجميل**: عرضه كان يُلزم
                                // `onProgress` باستدعاء `setState` على الشاشة كلّها
                                // مع كلّ دفعة، والبناء الواحد هنا يُعيد حساب
                                // `_filteredAll` و`_counts()` (ثمانية مرورات على
                                // القائمة). فكان ثمن العدّاد خمس إعادات بناءٍ كاملة
                                // في كلّ موجة.
                                // 2026-08-29: شريط شرائح فرز الأجهزة (RX · إشارة · CCQ ·
                                // LAN) حُذف بطلب المستخدم — شيت «ترتيب القائمة» يغطّي
                                // الحاجة، والشريط كان يزاحم كلّ نتيجة بصفّ إضافي.
                              ],
                            ),
                          ),
                          if (page.isEmpty && _big && ((_filter == SubscriberFilter.debtors && _bigDebtorsUnsupported) || _bigError != null))
                            const SliverToBoxAdapter(child: SizedBox.shrink())
                          else if (page.isEmpty)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: _EmptyState(
                                filter: _filter,
                                query: _query,
                                // لم تصل القائمة أصلاً (لا صفوف ولا نسخة محفوظة): السبب
                                // لا «لا يوجد مشترك» — ١٣ نوفمبر، بلاغ فايبر لنك كربلاء.
                                error: _listNeverArrivedReason,
                                onRetry: () => _refresh(pull: true),
                              ),
                            )
                          else ...[
                            if (_paneMode)
                              SliverPadding(
                                padding: EdgeInsets.symmetric(horizontal: _hPad),
                                sliver: SliverPersistentHeader(
                                  pinned: true,
                                  delegate: _TableHeaderDelegate(
                                    SubscriberTableHeader(
                                      columns: _tableColumns,
                                      scroll: _hscroll,
                                      onResize: _resizeColumn,
                                      onResizeEnd: SubscriberColumnPrefs.saveWidths,
                                      onResetWidth: SubscriberColumnPrefs.resetWidth,
                                      sortField: _sortField,
                                      descending: _sortDir == SortDirection.desc,
                                      onSort: _setSort,
                                      allSelected: page.any((s) => s.idx != null) &&
                                          page
                                              .where((s) => s.idx != null)
                                              .every((s) => _selected.contains(_selKey(s))),
                                      // «كل الشركات»: لا تحديد ولا خانة (العمليّات الجماعيّة للشركة وحدها)
                                      onSelectAll: _mergedOn ? null : () => _selectAllOnPage(page),
                                      // «رقم الهاتف» برأس عمود «الهاتف»: العدّ بين صفوف القائمة (بفلتر المدير) — وبلا عدٍّ حتى تُعرف الأرقام الثانية
                                      phoneFilter: _phoneFilterShown
                                          ? PhoneColumnFilter(
                                              view: _phoneView,
                                              value: _phoneOn,
                                              // الكبير: العدّادات تُطلب إن لم تصل بعد، والتصفية صفحةٌ جديدة من الخادم
                                              onOpened: _bigPhoneOnOpen,
                                              onChanged: (v) {
                                                setState(() {
                                                  _phoneFilter = v;
                                                  _visibleCount = _kPageStep;
                                                });
                                                if (_big) _bigReload();
                                              },
                                            )
                                          : null,
                                    ),
                                  ),
                                ),
                              ),
                            SliverPadding(
                              padding: EdgeInsets.fromLTRB(
                                _hPad,
                                0,
                                _hPad,
                                Sp.huge * 3 +
                                    MediaQuery.paddingOf(context).bottom,
                              ),
                              sliver: _cardModePanel(SliverList.separated(
                                // صفّ إضافي في الذيل لزرّ «تحميل المزيد»:
                                // داخل القائمة لا تحتها، فلا يحجز ارتفاعاً
                                // ثابتاً ولا يظهر إلّا حين يبقى ما يُحمَّل.
                                itemCount:
                                    page.length + (remaining > 0 && !_compactMode ? 1 : 0),
                                // 2026-08-26: 8dp → 6dp بين الكارت والكارت.
                                // مع padding داخلي مخفَّض + borders أخف = تركيز
                                // بصري أعلى، صفوف أكثر مرئيّة.
                                // «مختصر» (مقترح ١٥ ديسمبر): صفوفٌ في لوحةٍ واحدة بخطٍّ شعريّ بعد مربّع الحالة.
                                separatorBuilder: (_, __) => _compactMode
                                    ? Padding(
                                        padding: const EdgeInsetsDirectional.only(start: 14 + 32 + 11),
                                        child: Container(height: 1, color: AppColors.divider),
                                      )
                                    : SizedBox(height: _paneMode ? 0 : 6),
                                itemBuilder: (_, i) {
                                  if (i == page.length) {
                                    return _LoadMoreButton(
                                      remaining: remaining,
                                      onTap: _big
                                          ? _loadBigMore
                                          : () => setState(
                                              () => _visibleCount += _kPageStep),
                                    );
                                  }
                                  final s = page[i];
                                  final isSelected = s.idx != null &&
                                      _selected.contains(_selKey(s));
                                  // يوزر الفري: العرض بـ«مدفوع حتى» (نسخةٌ للعرض وحده — النقر والعمليّات بـs الأصليّ)
                                  final fd = FreeUsersState.displayOf(s);
                                  // الحاسبة: صفّ جدولٍ مضغوط بدل البطاقة — أضعاف الصفوف على الشاشة.
                                  if (_paneMode) {
                                    return SubscriberTableRow(
                                      key: ValueKey('t|${s.companyKey ?? ''}|${s.idx ?? s.username}'),
                                      sub: s,
                                      shown: fd.item == null ? null : fd.sub,
                                      free: fd.item != null,
                                      columns: _tableColumns,
                                      scroll: _hscroll,
                                      open: _paneKey == _rowKey(s),
                                      selected: isSelected,
                                      selectionMode: _selectionMode,
                                      hasTelegram: s.idx != null &&
                                          (s.companyKey == null
                                                  ? _telegramBoundIdx
                                                  : (_mergedTelegram[s.companyKey] ?? const <String>{}))
                                              .contains(s.idx.toString()),
                                      messagesMuted: _messagesMuted(s),
                                      onTap: () => _openDetail(s),
                                      onToggleSelect: _mergedOn ? null : () => _toggleSelect(s),
                                      last: i == page.length - 1 && remaining <= 0,
                                    );
                                  }
                                  return SubscriberCardV3(
                                    // بلا مفتاح ثابت يعيد Flutter استعمال
                                    // الـElement لمشترك آخر بعد كل موجة فحص
                                    // أجهزة فتنتقل حالة الصفّ للجار.
                                    // «كل الشركات»: idx واحد في ساسين ⇒ صفّان؛ الشركة جزء المفتاح.
                                    key: ValueKey('${s.companyKey ?? ''}|${s.idx ?? s.username}'),
                                    sub: fd.sub,
                                    free: fd.item != null,
                                    selected: isSelected,
                                    lastPayment: s.companyKey == null
                                        ? _lastPayments[s.username]
                                        : _mergedPayments[s.companyKey]?[s.username],
                                    hasTelegram: s.idx != null &&
                                        (s.companyKey == null
                                                ? _telegramBoundIdx
                                                : (_mergedTelegram[s.companyKey] ?? const <String>{}))
                                            .contains(s.idx.toString()),
                                    messagesMuted: _messagesMuted(s),
                                    showUsage: UsagePrefs.enabled.value,
                                    onTap: () {
                                      if (_selectionMode) {
                                        _toggleSelect(s);
                                      } else {
                                        _openDetail(s);
                                      }
                                    },
                                    onLongPress: () => _enterSelectionWith(s),
                                    // تذكير دين — لكل مدين بغض النظر عن حالة
                                    // الاتصال. طلب 2026-07-13. مسار
                                    // /api/v2/subscribers/:idx/send-debt-reminder
                                    // الصلاحيّة: مبوّبٌ بـ`subscribers.send_whatsapp`
                                    // كشقيقه onPayDebt أدناه — بدونها كان يظهر
                                    // لمديرٍ مُنِع المراسلة (تدقيق ٢٠٢٦-١٠-٠٨).
                                    // «كل الشركات» (٢١ نوفمبر): بقوالب شركة الصفّ وواتسابها (sendTemplateWithPreview موجَّه) —
                                    // بصلاحيّة الصفّ في صفحته، ولا لصفحة موظّفٍ كتابتها مقفلةٌ من هنا (كشقيقه onPayDebt).
                                    onSendDebtReminder: MergedMode.can(s.companyKey, 'subscribers.send_whatsapp') &&
                                                MergedOps.writeLock(s) == null &&
                                                s.hasDebt &&
                                                !_selectionMode &&
                                                s.idx != null
                                            ? () => _sendDebtReminderFromList(s)
                                            : null,
                                    // «تسديد» داخل شريط الدين — نفس شيت
                                    // التفاصيل بلا اختصار، ومحكوم بنفس
                                    // الصلاحيّة (subscribers.pay_debt).
                                    // «كل الصفحات» للموظّف: مشترك صفحةٍ كتابتها من «صفحاتي» ⇒ لا اختصار تسديدٍ بكارته (كغياب
                                    // الصلاحيّة) — صفحته تقول السبب بزرٍّ مقفل.
                                    onPayDebt: s.hasDebt &&
                                            !_selectionMode &&
                                            MergedMode.can(s.companyKey, 'subscribers.pay_debt') &&
                                            MergedOps.moneyLock(s) == null
                                        ? () => _payDebtFromList(s)
                                        : null,
                                    // «نقرة شارة الأيّام» ⇒ «تفعيل» (المالك ١٩ ديسمبر) — بشروط زرّ صفحة المشترك ([_canActivateFromList])
                                    onActivate: _canActivateFromList(s) ? () => _activateFromList(s) : null,
                                    // الموقع من القائمة مباشرةً — كان
                                    // يتطلّب فتح الكارت ثمّ «إجراءات
                                    // أخرى». الشيت يعرض جوجل وWaze.
                                    onOpenLocation: _selectionMode
                                        ? null
                                        : () =>
                                            showLocationSheet(context, sub: s),
                                    // «تنبيه المشترك» — الشريط نفسه لا يظهر
                                    // إلّا حين يكشف آخر فحصٍ مشكلة. والإرسال
                                    // محكومٌ بصلاحيّة «إرسال رسالة لمشترك»
                                    // التي يفحصها الخادم على send-message.
                                    // «كل الشركات» (٢١ نوفمبر): بحدود شركة الصفّ وقوالبها وواتسابها (موجَّه) — بصلاحيّة الصفّ في
                                    // صفحته، ولا لصفحة موظّفٍ كتابتها مقفلةٌ من هنا (لا شريط ينتهي برفض).
                                    onAlertConnection: !_selectionMode &&
                                            MergedMode.can(s.companyKey, 'whatsapp.send') &&
                                            MergedOps.writeLock(s) == null &&
                                            s.displayPhone.isNotEmpty
                                        ? () => showConnectionAlertFlow(
                                            context, s)
                                        : null,
                                    mode: SubscriberCardModePref.mode.value,
                                  );
                                },
                              ), loadMore: remaining > 0
                                  ? _LoadMoreButton(
                                      remaining: remaining,
                                      onTap: _big
                                          ? _loadBigMore
                                          : () => setState(
                                              () => _visibleCount += _kPageStep),
                                    )
                                  : null),
                            ),
                          ],
                        ],
                      ),
                    ),
              ),
            ),
            if (_refreshing)
              LinearProgressIndicator(
                color: AppColors.brand,
                backgroundColor: Colors.transparent,
                minHeight: 2,
              ),
          ],
        ),
          // ٥ نوفمبر: «أنت خارج شبكتك — تفحص عبر الـVPN؟» (أو الفحص الجاري/نتيجته) — فوق شريط التنقّل
          if (!_selectionMode)
            Positioned(
              left: 0,
              right: 0,
              bottom: MediaQuery.paddingOf(context).bottom,
              child: VpnNowBar(
                kind: VpnNowKind.subscribers,
                offNetwork: _offNet,
                onOpenVpn: _openVpnPage,
                onShowProblems: _showVpnProblems,
              ),
            ),
        ]),
      )),
      // Selection bottom action bar
      // حكم الخادم على التجديد الجماعيّ يصل بعد دخول التحديد — الشريط يُعاد
      // رسمه به (يُقفل «تجديد» بسببه إن مُنع) بلا إعادة بناء الشاشة كلّها.
      bottomNavigationBar: _selectionMode
          ? ValueListenableBuilder<BulkActivateCapability?>(
              valueListenable: BulkActivateApi.listenable,
              builder: (_, __, ___) => _BulkActionBar(
                key: SubscribersScreen.bulkBarKey,
                selectedCount: _selected.length,
                debtorCount: _selectedDebtorCount,
                enabledCount: _enabledInSelection,
                disabledCount: _disabledInSelection,
                onlineCount: _onlineInSelection,
                onRenew: _openBulkActivate,
                onPayDebt: _selectedDebtorCount > 0 ? _openBulkPayDebt : null,
                onDisconnect:
                    _onlineInSelection > 0 ? _openBulkDisconnect : null,
                onDisable: () => _bulk(_BulkAction.disable),
                onEnable: () => _bulk(_BulkAction.enable),
                onDelete: () => _bulk(_BulkAction.delete),
                onMessages: _mergedOn ? null : _openBulkMessages,
              ),
            )
          : null,
    );
  }

  /// الحاسبة (داخل الغلاف): جدولٌ كالموقع، وتفاصيل المشترك في لوحةٍ بجانبه بدل صفحةٍ تغطّيه —
  /// والتنقّل بين المشتركين نقرةٌ واحدة.
  bool get _paneMode => DesktopScope.of(context) && MediaQuery.sizeOf(context).width >= 700;

  /// «عرض المشتركين» = «مختصر» على الهاتف (الحاسبة لها جدولها).
  bool get _compactMode => !_paneMode && SubscriberCardModePref.mode.value == SubscriberCardMode.compact;

  /// «مختصر»: القائمة كلّها لوحةٌ واحدة بزخرفة الكرت (تتبع «نمط التصميم») — الصفوف بلا صناديق داخلها.
  /// زرّ «تحميل المزيد» تحت اللوحة لا داخلها (في الكارت والمتوسط هو آخر صفٍّ بالقائمة كما كان).
  Widget _cardModePanel(Widget list, {Widget? loadMore}) {
    if (!_compactMode) return list;
    return SliverMainAxisGroup(
      slivers: [
        DecoratedSliver(
          decoration: Look.decor(BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(R.card),
            border: Border.all(color: AppColors.controlBorder, width: BW.normal),
          )),
          sliver: list,
        ),
        if (loadMore != null)
          SliverPadding(
            padding: const EdgeInsets.only(top: 6),
            sliver: SliverToBoxAdapter(child: loadMore),
          ),
      ],
    );
  }
  final GlobalKey<NavigatorState> _paneNav = GlobalKey<NavigatorState>();
  static const double _paneWidth = 440;

  Widget _withDetailPane(Widget list) {
    if (!_paneMode) return list;
    // أعمدة الجدول المحفوظة على هذا الجهاز — مرّةً، والجدول يُرسم بالافتراضيّ حتى تصل.
    SubscriberColumnPrefs.ensureLoaded();
    final mq = MediaQuery.of(context);
    final open = _paneKey != null;
    // اللوحة تظهر حين يُفتح مشترك وتُطوى حين يُغلق — الجدول بعرضه كاملاً بينهما. الـNavigator باقٍ
    // مبنيّاً وهي مطويّة (مقصوصٌ بعرض صفر) فلا يضيع مكدّسها.
    final cols = _tableColumns;
    return Row(
      children: [
        Expanded(
          // Shift + العجلة والعجلة الأفقيّة ولوحة اللمس تمرّر الجدول كلّه، والشريط تحت الجدول بعرضه.
          child: DeskHScrollInput(
            scroll: _hscroll,
            child: Stack(
              children: [
                Positioned.fill(child: list),
                if (cols.scrolls && !_loading)
                  PositionedDirectional(
                    start: _hPad + 1,
                    width: cols.viewport,
                    bottom: Sp.sm,
                    child: DeskHScrollbar(scroll: _hscroll),
                  ),
              ],
            ),
          ),
        ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          width: open ? _paneWidth : 0,
          decoration: BoxDecoration(
            color: AppColors.bgSolid,
            border: open
                ? BorderDirectional(start: BorderSide(color: AppColors.border))
                : null,
          ),
          child: ClipRect(
            child: OverflowBox(
              alignment: AlignmentDirectional.centerStart,
              minWidth: _paneWidth,
              maxWidth: _paneWidth,
              // شاشة التفاصيل تقيس MediaQuery: عرض اللوحة لا النافذة.
              child: MediaQuery(
                data: mq.copyWith(size: Size(_paneWidth, mq.size.height)),
                // اللوحة بعرض هاتف: ما يُفتح فيها بشكله المضغوط لا برأس صفحةٍ عريض.
                child: DesktopScope(
                  active: false,
                  child: Navigator(
                    key: _paneNav,
                    observers: [_paneObserver, _paneGuard],
                    onGenerateRoute: (_) =>
                        MaterialPageRoute(builder: (_) => const _DetailPanePlaceholder()),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// النقرة المزدوجة لا تفتح التفاصيل مرّتين داخل اللوحة ([DeskNavGuard]).
  late final NavigatorObserver _paneGuard = DeskNavGuard.observer();

  /// رجوعٌ من التفاصيل إلى أوّل اللوحة (زرّ الرجوع، Esc، حذف المشترك…) ⇒ تُطوى اللوحة.
  late final DetailPaneObserver _paneObserver = DetailPaneObserver(() {
    if (mounted && _paneKey != null) setState(() => _paneKey = null);
  });

  /// أعمدة الجدول تغيّرت (إظهار/إخفاء/ترتيب) — يُعاد رسم الجدول ورأسه.
  void _onColumnsChanged() {
    if (mounted) setState(() {});
  }

  /// حشوة الجانبين (الغلاف يزيد عليها على الحاسبة).
  double get _hPad => Sp.lg;

  /// التنقّل بين الأقسام (المتصلون · المدينون · …) يصفّر البحث — طلب المالك ٢٩ أكتوبر: «من يتنقّل بين المتصلين
  /// وبقيّة الأقسام مفروض البحث يصفّر». فلا يبقى نصّ بحثٍ من قسمٍ سابق يُخفي صفوف القسم الجديد. إزالة المستمع حول
  /// `clear()` تمنع تحديثاً مؤجّلاً ثانياً (البحث الكبير يُعيد التحميل مرّةً واحدة أسفله).
  void _clearSearchForSectionChange() {
    _debounce?.cancel();
    if (_searchCtrl.text.isEmpty && _query.isEmpty) return;
    _searchCtrl.removeListener(_onSearchChanged);
    _searchCtrl.clear();
    _searchCtrl.addListener(_onSearchChanged);
    _query = '';
  }

  void _selectFilter(SubscriberFilter f) {
    setState(() {
      _clearSearchForSectionChange();
      _filter = f;
      _applySortFor(f);
      _visibleCount = _kPageStep;
    });
    // أعمدة الحاسبة: لكلّ تبويبٍ أعمدته المحفوظة أو افتراضه (١٧ ديسمبر — المالك: «يظهر العمود المهم حسب الكارت»).
    SubscriberColumnPrefs.useCard(f);
    if (_big) _bigReload();
  }

  /// رأس الحاسبة: العنوان والعدد، «مشترك جديد» والتحديث، ثمّ البحث والقوائم المنسدلة.
  Widget _desktopHeader(
      Map<SubscriberFilter, int> counts, List<String> managers, List<String> packages) {
    final total = counts[SubscriberFilter.all] ?? 0;
    final online = counts[SubscriberFilter.online] ?? 0;
    // ٧ نوفمبر (المالك بصورة ويندوز: «مايظهر اضافة مشترك» بـ«كل الشركات»): كان مخفيّاً بالوضع المدموج — والهاتف يضيف فيه للشركة
    // المفتوحة («+»). الآن كالهاتف: يبقى، ويُضاف للشركة المفتوحة (أعلى يمين الشاشة) واسمها على الزرّ فلا يُظنّ لغيرها.
    final sessionName = ActiveCompany.current?.label.trim() ?? '';
    final addLabel = _mergedOn && sessionName.isNotEmpty ? tl('مشترك جديد · {0}', [sessionName]) : null;
    return SubscribersDesktopHeader(
      title: 'subscribers.title'.tr(),
      // «ما يراه الموظّف»: أعداد المشتركين مخفيّة ⇒ لا سطر «N مشترك، وM متّصل الآن» (الموظّف لا يدخل «كل الشركات»)
      subtitle: !Sees.counts ? null : ValueListenableBuilder<bool>(
        valueListenable: MergedMode.active,
        builder: (context, merged, _) => Text(
          merged
              ? (MergedMode.focused == null
                  ? tl('{0} · {1} • {2} مشترك', ['merged.header'.trm(), 'merged.header_sub'.trm(args: ['${MergedMode.usable.length}']), subscriberCountLabel(total)])
                  : tl('«{0}» • {1} مشترك', [MergedMode.focused!.name, subscriberCountLabel(total)]))
              : 'desktop.subs_count'.tr(args: [subscriberCountLabel(total), subscriberCountLabel(online)]),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppType.body(color: AppColors.textMid).copyWith(fontSize: 14),
        ),
      ),
      searchController: _searchCtrl,
      managers: managers,
      manager: _managerFilter,
      onManager: (m) => _applyFilters(m, _packageFilter),
      packages: packages,
      package: _packageFilter,
      onPackage: (p) => _applyFilters(_managerFilter, p),
      single: _big,
      fiber: _fiberShown
          ? DesktopFiberFilters(
              options: FiberOptions.of([for (final s in _all) if (!s.isAbandoned) s], _fiber),
              value: _fiber,
              onChanged: (f) => _applyFilters(_managerFilter, _packageFilter, fiber: f),
            )
          : null,
      app: _appFilterShown
          ? DesktopAppFilter(
              counts: appStateCountsFor(_managerScoped.where((s) => !s.isAbandoned)),
              value: _appFilter,
              onChanged: (v) => setState(() {
                _appFilter = v;
                _visibleCount = _kPageStep;
              }),
            )
          : null,
      sortField: _sortField,
      descending: _sortDir == SortDirection.desc,
      onSortField: (f) => _setSort(f, toggle: false),
      onToggleDirection: () => _setSort(_sortField),
      refreshing: _refreshing,
      onRefresh: () => _refresh(pull: true),
      probing: _probing,
      onScanDevices: _scanAllowed ? _onRadar : null,
      // ما لا يخدمه مزوّد الجلسة (شركةٌ مُضافة محوّلها لا ينشئ) لا يظهر — كبند «+» بالهاتف ([providerHidesAction])
      onAdd: providerHidesAction('subscribers.add')
          ? null
          : () async {
              final added = await showAddSubscriberSheet(context);
              if (added == true && mounted) _refresh();
            },
      addLocked: !Perms.hasAny(const ['subscribers.add']),
      addLabel: addLabel,
    );
  }

  /// صفّ المشترك المفتوح في اللوحة (يُبرز في الجدول).
  String? _paneKey;
  static String _rowKey(Subscriber s) => '${s.companyKey ?? ''}|${s.idx ?? s.username}';

  /// أعمدة الجدول بعرض الجدول نفسه (بلا لوحة التفاصيل حين تُفتح وبلا الحشوة) — ومقاسات التمرير الأفقيّ معها.
  SubscriberTableColumns get _tableColumns {
    final cols = SubscriberTableColumns.forWidth(
        MediaQuery.sizeOf(context).width - (_paneKey != null ? _paneWidth : 0) - 2 * _hPad);
    _hscroll.setMetrics(viewport: cols.viewport, content: cols.content);
    SubscriberUsageStore.columnShown = cols.has(SubCol.usage);
    // «السكتر / PON»: ربط «شبكة الألياف» يُحمَّل مرّةً بالجلسة حين يظهر العمود (السكتر من لقطات الفحص نفسها)، والمطابقة
    // التلقائيّة من الأولت تعمل ما دامت هذه الشاشة قائمة (تُحرَّر في dispose).
    if (cols.has(SubCol.sector)) {
      unawaited(SubscriberUplinks.ensureLoaded());
      PonAutoMap.hold(this);
    }
    return cols;
  }

  /// التمرير الأفقيّ لأعمدة الجدول — يشترك فيه الرأس والصفوف والشريط تحت الجدول.
  final DeskHScroll _hscroll = DeskHScroll();

  void _resizeColumn(String key, double delta) => resizeSubscriberColumn(_tableColumns, key, delta);

  void _openDetail(Subscriber s) {
    final pane = _paneMode ? _paneNav.currentState : null;
    if (pane != null) {
      setState(() => _paneKey = _rowKey(s));
      // ما يُغلق التفاصيل (رجوع، حذف…) يعود للوحة الفارغة لا يغلق القسم.
      pane.pushAndRemoveUntil(
        PageRouteBuilder<void>(
          pageBuilder: (_, __, ___) => SubscriberDetailScreen(sub: s),
          transitionDuration: const Duration(milliseconds: 160),
          reverseTransitionDuration: const Duration(milliseconds: 120),
          transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
        ),
        (r) => r.isFirst,
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        // صفحةٌ من الجانب لا fullscreenDialog: فيها «السحب للرجوع» (٣٠ نوفمبر — core/widgets/swipe_back.dart).
        builder: (_) => SubscriberDetailScreen(sub: s),
      ),
    );
  }
}

enum _BulkAction {
  disable('subscribers.disable'),
  enable('subscribers.enable'),
  delete('subscribers.bulk_delete');

  const _BulkAction(this._key);
  final String _key;
  // نُترجم عند الاستدعاء — الـenum ما يستطيع استدعاء tr() في constructor.
  String get label => _key.tr();
}

class _ListHeader extends StatelessWidget {
  const _ListHeader({
    required this.controller,
    required this.total,
    required this.online,
    required this.sortActive,
    required this.filterActive,
    required this.sortLabel,
    required this.onSort,
    required this.onFilter,
    required this.probing,
    required this.onScanDevices,
    this.vpnOn = false,
    this.onVpn,
    this.showScan = true,
  });

  final TextEditingController controller;
  final int total;
  final int online;
  final bool sortActive;
  final bool filterActive;
  final String sortLabel;
  final VoidCallback onSort;

  /// null = لا مدراء فرعيّون في هذا الحساب ⇒ الزرّ يختفي بدل أن يفتح
  /// شيتاً فارغاً.
  final VoidCallback? onFilter;

  /// موجة فحص الأجهزة جارية — الزرّ يعرض دوّارة ويرفض النقر حتى لا
  /// تُطلق موجة فوق موجة.
  final bool probing;

  /// null أثناء الفحص فقط. الزرّ يبقى ظاهراً دائماً (بخلاف زرّ التصفية)
  /// لأنّه لا يعتمد على وجود مدراء فرعيّين.
  final VoidCallback? onScanDevices;

  /// زرّ «الفحص العامّ» — يختفي لموظّفٍ بلا وجهيه (٨ نوفمبر).
  final bool showScan;

  /// «وضع VPN» (٥ نوفمبر — المالك: «المشتركين مابي زر فحص ع vpn»): null ⇒ لا زرّ (لا طريق VPN، أو على شبكتك والوضع مطفأ).
  final VoidCallback? onVpn;
  final bool vpnOn;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final hintStyle =
        AppType.subtitle(color: AppColors.textLow).copyWith(fontSize: 14);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ٢٠ أكتوبر: رأس التبويب الموحّد — العنوان وسطر الشركة والعدد يميناً،
        // وأزرار الأعلى المشتركة (المساعد · الجرس · الترس) يساراً بمكانها في
        // كلّ تبويب ([TabHeader]). أزرار القائمة (الرادار · الفرز · التصفية)
        // نزلت سطراً جنب البحث — كشريط البحث المطويّ تحت الشرائح.
        TabHeader(
          title: 'subscribers.title'.tr(),
          help: HelpSection.subscribers,
          // ٢٠٢٦-١٠-١٢: الشركة المفتوحة أوّل سطر العدد — هنا يفعّل
          // المدير ويمدّد، فمالك عدّة شركات يرى أيّها قبل أن يضغط.
          // سطرٌ واحد: إن ضاق يُبتر آخره (المتّصلون، وعددهم في شريحتهم
          // تحته) لا اسم الشركة. وبلا شركة يبقى السطر كما كان حرفيّاً.
          subtitle: ValueListenableBuilder<bool>(
            valueListenable: MergedMode.active,
            builder: (context, merged, child) => merged
                ? Text(
                    MergedMode.focused == null
                        ? tl('{0} · {1} • {2} مشترك', ['merged.header'.trm(), 'merged.header_sub'.trm(args: ['${MergedMode.usable.length}']), subscriberCountLabel(total)])
                        : tl('«{0}» • {1} مشترك', [MergedMode.focused!.name, subscriberCountLabel(total)]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.body(color: AppColors.brand).copyWith(fontSize: 12.5, fontWeight: FontWeight.w600),
                  )
                : child!,
            child: ValueListenableBuilder<ActiveCompanyInfo?>(
            valueListenable: ActiveCompany.listenable,
            builder: (context, company, _) {
              // «متصل» لا «متصل الآن» (٧ نوفمبر): السطر صار زرّ التبديل بسهم ⌄ — «الآن» كانت تُبتر («4 متصل ا…»)، وشريحة «متصل» تحته.
              // «ما يراه الموظّف»: أعداد المشتركين مخفيّةٌ عنه ⇒ لا عدد بسطر الشركة
              final counts = Sees.counts ? tl('{0} مشترك • {1} متصل', [subscriberCountLabel(total), subscriberCountLabel(online)]) : null;
              if (company == null) {
                return Text(
                  counts ?? '',
                  style: AppType.body(color: AppColors.textMid)
                      .copyWith(fontSize: 12.5),
                );
              }
              return ActiveCompanyLine(
                info: company,
                showWho: false,
                trailing: counts,
                fontSize: 12.5,
              );
            },
          ),
          ),
        ),
        const SizedBox(height: Sp.lg),
        Row(
          children: [
            // حقل البحث — 46 ارتفاعاً، r16، حدّ خفيف. المخطّط يرسمه نصّاً
            // ساكناً بلا زرّ مسح؛ أبقينا زرّ المسح لأنّه سلوك قائم.
            Expanded(
              child: Container(
                height: H.search,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: Look.decor(BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(R.lg),
                  border: Border.all(color: AppColors.borderSoft),
                )),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded,
                        size: 20, color: AppColors.textLow),
                    const SizedBox(width: 10),
                    Expanded(
                      // الحقل يتشارك سطره مع الأزرار: أطول تلميحٍ يُقرأ كاملاً
                      // (بالهاتف ← بالاسم واليوزر ← «بحث») بدل بترٍ بـ«…».
                      child: LayoutBuilder(
                        builder: (context, c) => TextField(
                          controller: controller,
                          style: AppType.input(),
                          decoration: InputDecoration(
                            hintText: fittingHint(
                              context,
                              maxWidth: c.maxWidth,
                              style: hintStyle,
                              fieldStyle: AppType.input(),
                              candidates: [
                                'subscribers.search_hint_full'.tr(),
                                'subscribers.search_hint'.tr(),
                                'common.search'.tr(),
                              ],
                            ),
                            hintStyle: hintStyle,
                            border: InputBorder.none,
                            isCollapsed: true,
                          ),
                        ),
                      ),
                    ),
                    if (controller.text.isNotEmpty)
                      InkResponse(
                        radius: 18,
                        onTap: controller.clear,
                        child: Icon(Icons.close_rounded,
                            size: 18, color: AppColors.textLow),
                      )
                    else
                      // الإملاء الصوتي في مكان زرّ المسح: أحدهما فقط ذو معنى
                      // في كل لحظة — الحقل فارغ فيُملى، أو فيه نصّ فيُمسح.
                      VoiceSearchButton(controller: controller),
                  ],
                ),
              ),
            ),
            const SizedBox(width: Sp.sm),
            // الأزرار بمقاس أزرار الأعلى وفراغها: كلّ زرٍّ تحت نظيره فوقه.
            // رادار لا «تحديث»: الزرّ يفحص أجهزة المشتركين
            // (RX/إشارة/CCQ/LAN) ولا يعيد تحميل القائمة — كان يُقرأ
            // كـreload. طلب المستخدم 2026-08-29.
            if (onVpn != null) ...[
              _HeaderIconButton(
                key: const ValueKey('subs-vpn-mode'),
                icon: vpnOn ? LucideIcons.shieldCheck300 : LucideIcons.shield300,
                active: vpnOn,
                onTap: onVpn!,
                tooltip: vpnOn ? tl('إيقاف الفحص عبر VPN') : tl('الفحص عبر VPN'),
                size: TopActionChip.sizeOf(context),
              ),
              SizedBox(width: TopActionChip.gapOf(context)),
            ],
            if (showScan) ...[
              _HeaderIconButton(
                key: const ValueKey('subs-general-check'),
                icon: Icons.radar_rounded,
                active: false,
                busy: probing,
                // ١٠ نوفمبر (المالك: «الافضل سوي»): يُفتح والصفحة تفحص — فيعرض «يفحص… n من N» للموجة نفسها
                tapWhileBusy: true,
                onTap: onScanDevices ?? () {},
                tooltip: tl('الفحص العامّ للمشتركين'),
                size: TopActionChip.sizeOf(context),
              ),
              SizedBox(width: TopActionChip.gapOf(context)),
            ],
            _HeaderIconButton(
              icon: Icons.swap_vert_rounded,
              active: sortActive,
              onTap: onSort,
              size: TopActionChip.sizeOf(context),
            ),
            if (onFilter != null) ...[
              SizedBox(width: TopActionChip.gapOf(context)),
              _HeaderIconButton(
                icon: Icons.tune_rounded,
                active: filterActive,
                onTap: onFilter!,
                size: TopActionChip.sizeOf(context),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

/// زرّ أيقوني 38×38 r14 في الهيدر. الحالة النشطة خضراء ناعمة مع نقطة
/// 9×9 في الزاوية الخارجيّة محاطة بحدّ بلون الخلفيّة ليبدو مقطوعاً.
class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
    super.key,
    required this.icon,
    required this.active,
    required this.onTap,
    this.busy = false,
    this.tapWhileBusy = false,
    this.tooltip,
    this.size = H.iconBtn,
  });
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  /// يستبدل الأيقونة بدوّارة ويقفل النقر — زرّ فحص الأجهزة أثناء الموجة.
  final bool busy;

  /// الدوّارة لا تقفل النقر ([busy]) — الرادار يفتح «الفحص العامّ» والموجة جارية.
  final bool tapWhileBusy;
  final String? tooltip;

  /// الضلع — ‎38 افتراضاً، وفي سطر البحث بمقاس أزرار الأعلى فوقه
  /// ([TopActionChip.sizeOf]) فتصطفّ الأعمدة.
  final double size;

  @override
  Widget build(BuildContext context) {
    final body = _build(context);
    return tooltip == null ? body : Tooltip(message: tooltip!, child: body);
  }

  Widget _build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Material(
          color: active ? AppColors.brandSoftBg : AppColors.surface,
          borderRadius: BorderRadius.circular(R.icon),
          child: InkWell(
            onTap: busy && !tapWhileBusy ? null : onTap,
            borderRadius: BorderRadius.circular(R.icon),
            child: Container(
              width: size,
              height: size,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(R.icon),
                border: Border.all(
                  color:
                      active ? AppColors.brandSoftBorder : AppColors.borderSoft,
                ),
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
                  : Icon(
                      icon,
                      size: 20,
                      color: active ? AppColors.brand : AppColors.textBody,
                    ),
            ),
          ),
        ),
        if (active)
          Positioned(
            top: -3,
            left: -3,
            child: Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                color: AppColors.brand,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.bgSolid, width: 2),
              ),
            ),
          ),
      ],
    );
  }
}

/// شريط «{n} نتيجة» ← «{حقل الفرز}» بسهم الاتجاه. الضغط على الطرف
/// الأيسر يفتح شيت الفرز (نفس سلوك المخطّط).
/// سطر الترتيب بالاستهلاك: «يُقرأ استهلاك الشهر للترتيب — ١٢٠ من ٣٤٠» أثناء الجلب، ثمّ «N بلا قراءة استهلاك — في آخر القائمة»
/// إن بقي أحد؛ وإلّا لا شيء.
class _UsageSortNote extends StatelessWidget {
  const _UsageSortNote({required this.progress, required this.label, required this.missing});
  final ({int done, int total})? progress;
  final String label;
  final int missing;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final p = progress;
    if (p == null && missing == 0) return const SizedBox.shrink();
    final text = p != null
        ? 'sort.usage_progress'.tr(args: [label, '${p.done}', '${p.total}'])
        : 'sort.usage_missing'.tr(args: ['$missing']);
    return Padding(
      key: const ValueKey('usage-sort-note'),
      padding: const EdgeInsets.fromLTRB(22, 0, 22, Sp.sm),
      child: Row(
        children: [
          if (p != null) ...[
            SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6, color: AppColors.brandAccent)),
            const SizedBox(width: Sp.sm),
          ] else ...[
            Icon(LucideIcons.info300, size: 13, color: AppColors.textLow),
            const SizedBox(width: Sp.sm),
          ],
          Expanded(
            child: Text(text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppType.muted(color: AppColors.textLow).copyWith(fontSize: 11.5)),
          ),
        ],
      ),
    );
  }
}

class _ResultSortBar extends StatelessWidget {
  const _ResultSortBar({
    required this.count,
    required this.sortLabel,
    required this.descending,
    required this.onTap,
    this.tag,
    this.onClearTag,
  });
  final int count;
  final String sortLabel;
  final bool descending;
  final VoidCallback onTap;

  /// فلترٌ فعّال يُعرض بجانب العدد («تطبيق: متوقّفة ×») — null ⇒ لا شيء.
  final String? tag;
  final VoidCallback? onClearTag;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, Sp.lg, 22, Sp.sm),
      child: Row(
        children: [
          Text(
            // «ما يراه الموظّف»: عدد النتائج عددٌ للمشتركين ⇒ يُخفى معها (الفرز يبقى)
            Sees.counts ? tl('{0} نتيجة', [count]) : '',
            style: AppType.muted(color: AppColors.textLow)
                .copyWith(fontSize: 11.5),
          ),
          if (tag != null) ...[
            const SizedBox(width: 6),
            // الوسم يأخذ كلّ ما بين العدد والترتيب (كان يقاسم الفراغَ نصفه فيُقصّ «لديه رقم ثانٍ» على شاشةٍ ضيّقة وبجانبه فراغ)
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: InkWell(
                  key: const ValueKey('result-filter-tag'),
                  onTap: onClearTag,
                  borderRadius: BorderRadius.circular(R.sm),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Flexible(
                        child: Text(
                          tag!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.muted(color: AppColors.brandAccent).copyWith(fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 3),
                      Icon(Icons.close_rounded, size: 13, color: AppColors.brandAccent, semanticLabel: tl('إلغاء الفلتر')),
                    ]),
                  ),
                ),
              ),
            ),
          ] else
            const Spacer(),
          InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(R.sm),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    descending
                        ? Icons.arrow_downward_rounded
                        : Icons.arrow_upward_rounded,
                    size: 14,
                    color: AppColors.brandAccent,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    sortLabel,
                    style: AppType.muted(color: AppColors.brandAccent)
                        .copyWith(fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// يُطبّع خرج `_ManagerFilterSheet` إلى ثنائيّة واحدة: مديرٌ مختار،
/// أو `null` = «الكل».
///
/// 🐛 بلاغ 2026-08-31: اختيار مدير فرعي ثمّ العودة إلى «الكل» كان
/// يُفرّغ القائمة تماماً (0 مشترك، 0 نتيجة) حتّى إغلاق التطبيق وفتحه.
///
/// السبب أنّ الشيت يُرجع `_picked ?? ''` — فـ«الكل» تصل سلسلةً فارغة
/// لا `null` — بينما المستقبِل كان يقول `picked is String ? picked :
/// null`. والفارغة **سلسلة**، فيصير الفلتر `''` ويبحث `_managerScoped`
/// عمّن `parentUsername == ''` ولا أحد كذلك. ولأنّ الحقل يُبنى `null`
/// عند إنشاء الحالة، كان الخروج من التطبيق يبدو «إصلاحاً».
///
/// الثابتة التي تحرسها هذه الدالّة: `_managerFilter` إمّا `null` أو
/// نصّ غير فارغ — أبداً بينهما. عليها يعتمد `filterActive` أيضاً.
String? normalizeManagerFilter(Object? picked) {
  if (picked is! String) return null;
  final trimmed = picked.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// أكثر من مديرٍ أو باقة (٢ ديسمبر): كلّ عنصرٍ يُطبَّع كـ[normalizeManagerFilter] (لا نصّ فارغ ولا مسافاتٍ طرفيّة ولا غير نصّ)،
/// بترتيب الاختيار وبلا تكرار — فارغٌ = الكلّ، و`null` = لا شيء.
Set<String> normalizeFilterSet(Iterable<Object?>? picked) {
  final out = <String>{};
  for (final p in picked ?? const <Object?>[]) {
    final v = normalizeManagerFilter(p);
    if (v != null) out.add(v);
  }
  return out;
}

/// شيت تصفية القائمة — النسخة الخفيفة (بلا رأس مفصول، عنوان + إعادة تعيين، شرائح، زرّ تطبيق). أكثر من مديرٍ وأكثر من باقة
/// (٢ ديسمبر — «اكثر من نوع باقة اكثر من مدير»): كلّ شريحةٍ تُختار وتُلغى بلمسة، و«الكل» تمسح قسمها؛ والحساب الكبير ([single])
/// واحدٌ لكلّ قسم كما كان. يرجع `({managers, packages, fiber})` — الفارغ = الكلّ — أو `null` إن أُغلق بلا «تطبيق».
class _ManagerFilterSheet extends StatefulWidget {
  const _ManagerFilterSheet({
    required this.current,
    required this.managers,
    this.currentPackages = const {},
    this.packages = const [],
    this.single = false,
    this.fiberRows = const [],
    this.currentFiber = FiberFilter.none,
    this.appCounts,
    this.currentApp,
    this.phoneView,
    this.phoneRefresh,
    this.currentPhone,
  });
  final Set<String> current;
  final List<String> managers;

  /// فلتر الباقة (٢١ أكتوبر، كالويب) — يرجع مع المدراء.
  final Set<String> currentPackages;
  final List<String> packages;

  /// الحساب الكبير: صفحاته من الساس بمعرّف مديرٍ واحد وباقةٍ واحدة — الشريحة تستبدل ما قبلها لا تُضاف إليه.
  final bool single;

  /// ساس الوطني: صفوف القائمة (بلا المهمَلين) لخيارات «المنطقة / FDT / FAT» المتسلسلة — فارغةٌ لغيره (لا أقسام).
  final List<Subscriber> fiberRows;
  final FiberFilter currentFiber;

  /// «حالة تطبيق المشترك» (١١ ديسمبر — كان شريطاً فوق القائمة): عدد كلّ حال بين صفوف القائمة؛ null ⇒ لا قسم (مطفأ، الكبير، «كل الشركات»).
  final Map<AppState, int>? appCounts;
  final AppState? currentApp;

  /// «رقم الهاتف» (١٢ ديسمبر): أعداد الخيارات وسطرها ([PhoneFilterView]) — دالّةٌ تُعاد حين تصل الأرقام الثانية (أو عدّادات الحساب
  /// الكبير — [phoneRefresh]) والورقة مفتوحة؛ null ⇒ لا قسم (من لا يرى الهواتف، وكبيرٌ خادمه بلا العدّادات).
  final PhoneFilterView Function()? phoneView;
  final Listenable? phoneRefresh;
  final PhoneFilter? currentPhone;

  @override
  State<_ManagerFilterSheet> createState() => _ManagerFilterSheetState();
}

class _ManagerFilterSheetState extends State<_ManagerFilterSheet> {
  late final Set<String> _picked = {...widget.current};
  late final Set<String> _pickedPkg = {...widget.currentPackages};
  late FiberFilter _fiber = widget.currentFiber;
  late AppState? _app = widget.currentApp;
  late PhoneFilter? _phone = widget.currentPhone;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final multi = !widget.single && (widget.managers.isNotEmpty || widget.packages.isNotEmpty);
    return DesignSheet(
      header: SheetHeaderBar(
        icon: Icons.tune_rounded,
        title: tl('تصفية القائمة'),
        subtitle: multi ? tl('اختر واحداً أو أكثر من كلّ قسم') : '',
        onClose: () => Navigator.of(context).pop(),
      ),
      footer: SheetFooterBar(
        label: tl('تطبيق'),
        icon: Icons.check_rounded,
        onPressed: () => Navigator.pop(context, (managers: {..._picked}, packages: {..._pickedPkg}, fiber: _fiber, app: _app, phone: _phone)),
        leading: _ResetFilterButton(
          onTap: () => setState(() {
            _picked.clear();
            _pickedPkg.clear();
            _fiber = FiberFilter.none;
            _app = null;
            _phone = null;
          }),
        ),
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.managers.isNotEmpty)
            ..._group(ProviderService.parentIsZone ? tl('الزون') : tl('المدير الفرعي'), widget.managers, _picked),
          if (widget.packages.isNotEmpty) ..._group(tl('الباقة'), widget.packages, _pickedPkg),
          if (widget.fiberRows.isNotEmpty) ..._fiberGroups(),
          if (widget.phoneView != null) ..._phoneGroup(widget.phoneView!),
          if (widget.appCounts != null) ..._appGroup(widget.appCounts!),
        ],
      ),
    );
  }

  /// قسمٌ بشرائحه: «الكل» ثمّ خياراته — وعدد المختار بجانب العنوان حين يكون أكثر من واحد.
  List<Widget> _group(String title, List<String> items, Set<String> sel) => [
        const SizedBox(height: Sp.lg),
        Text(sel.length > 1 ? '$title (${sel.length})' : title, style: AppType.pillLabel()),
        const SizedBox(height: Sp.sm),
        Wrap(
          spacing: Sp.sm,
          runSpacing: Sp.sm,
          children: [
            _chip(label: tl('الكل'), value: null, sel: sel),
            for (final v in items) _chip(label: v, value: v, sel: sel),
          ],
        ),
      ];

  /// «رقم الهاتف»: «الكل» ثمّ «لديه رقم» · «بلا رقم» · «لديه رقم ثانٍ» بعدد كلٍّ — واحدةٌ أو لا شيء؛ وسطرٌ يقول ما «الرقم».
  /// قبل أن تُعرف الأرقام الثانية ([PhoneFilters.ready]): الخيارات باهتةٌ بلا عدّ ولا تُختار، والسطر يقول السبب — ولا يُعدّ صاحب الرقم
  /// الثاني «بلا رقم». يُعاد حين تصل (والورقة مفتوحة).
  List<Widget> _phoneGroup(PhoneFilterView Function() viewOf) => [
        const SizedBox(height: Sp.lg),
        ListenableBuilder(
          listenable: Listenable.merge([SubscriberContactsIndex.version, if (widget.phoneRefresh != null) widget.phoneRefresh!]),
          builder: (context, child) {
            final view = viewOf();
            final ready = view.ready;
            final chips = Wrap(
              spacing: Sp.sm,
              runSpacing: Sp.sm,
              children: [
                _fiberChip(label: tl('الكل'), on: _phone == null || !ready, onTap: () => setState(() => _phone = null)),
                for (final f in PhoneFilter.values)
                  _fiberChip(
                    key: ValueKey('phone-sheet-${f.name}'),
                    label: view.labelOf(f),
                    on: ready && _phone == f,
                    onTap: () => setState(() => _phone = _phone == f ? null : f),
                  ),
              ],
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // العنوان وسطر «ما الرقم» بسطرٍ واحد حين يتّسعان؛ وإلّا ينزل السطر تحته كاملاً (لا «…» على شاشةٍ ضيّقة بخطٍّ كبير)
                Wrap(
                  spacing: 8,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(LucideIcons.phone300, size: 15, color: AppColors.textMid),
                      const SizedBox(width: 5),
                      Text(tl('رقم الهاتف'), style: AppType.pillLabel()),
                    ]),
                    Text(
                      view.note,
                      key: const ValueKey('phone-sheet-note'),
                      style: AppType.muted(color: AppColors.textLow).copyWith(fontSize: 11.5),
                    ),
                  ],
                ),
                const SizedBox(height: Sp.sm),
                ready ? chips : IgnorePointer(child: Opacity(opacity: 0.45, child: chips)),
              ],
            );
          },
        ),
      ];

  /// «تطبيق MyServices»: «الكل» ثمّ الحالات الأربع بعددها ونقطة لونها (لون رمز الكرت نفسه) — واحدةٌ أو لا شيء.
  List<Widget> _appGroup(Map<AppState, int> counts) => [
        const SizedBox(height: Sp.lg),
        Row(children: [
          Icon(LucideIcons.smartphone300, size: 15, color: AppColors.textMid),
          const SizedBox(width: 5),
          Text(tl('تطبيق MyServices'), style: AppType.pillLabel()),
        ]),
        const SizedBox(height: Sp.sm),
        Wrap(
          spacing: Sp.sm,
          runSpacing: Sp.sm,
          children: [
            _fiberChip(label: tl('الكل'), on: _app == null, onTap: () => setState(() => _app = null)),
            for (final s in AppState.values)
              _fiberChip(
                key: ValueKey('app-sheet-${s.name}'),
                label: '${appStateLabel(s)} (${counts[s] ?? 0})',
                dot: s == AppState.none ? null : (s == AppState.old ? AppColors.textLow : appStateColor(s)),
                on: _app == s,
                onTap: () => setState(() => _app = _app == s ? null : s),
              ),
          ],
        ),
      ];

  /// «المنطقة» ثمّ «FDT» ثمّ «FAT» — كلٌّ بخياراته تحت ما اختير فوقه، وبعدد مشتركيه.
  List<Widget> _fiberGroups() {
    final o = FiberOptions.of(widget.fiberRows, _fiber);
    final f = _fiber;
    List<Widget> group(String title, List<(String, int)> items, String? current, FiberFilter Function(String?) pick) => [
          const SizedBox(height: Sp.lg),
          Text(title, style: AppType.pillLabel()),
          const SizedBox(height: Sp.sm),
          Wrap(
            spacing: Sp.sm,
            runSpacing: Sp.sm,
            children: [
              _fiberChip(label: tl('الكل'), on: current == null, onTap: () => setState(() => _fiber = pick(null))),
              for (final (v, n) in items)
                _fiberChip(label: '$v ($n)', ltr: true, on: current == v, onTap: () => setState(() => _fiber = pick(v))),
            ],
          ),
        ];
    return [
      ...group(tl('المنطقة'), o.zones, f.zone, f.withZone),
      if (o.fdts.isNotEmpty) ...group('FDT', o.fdts, f.fdt, f.withFdt),
      if (o.fats.isNotEmpty) ...group('FAT', o.fats, f.fat, f.withFat),
    ];
  }

  Widget _fiberChip({Key? key, required String label, required bool on, required VoidCallback onTap, bool ltr = false, Color? dot}) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(R.chip),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: Look.decor(BoxDecoration(
          color: on ? AppColors.brand : AppColors.surface,
          borderRadius: BorderRadius.circular(R.chip),
          border: Border.all(
            color: on ? AppColors.brand : AppColors.controlBorder,
            width: on ? BW.selected : BW.normal,
          ),
        )),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (dot != null) ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: dot,
                shape: BoxShape.circle,
                border: on ? Border.all(color: AppColors.onBrand, width: 1) : null,
              ),
            ),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            textDirection: ltr ? ui.TextDirection.ltr : null,
            style: AppType.bodyStrong(
              color: on ? AppColors.onBrand : AppColors.textBody,
            ),
          ),
        ]),
      ),
    );
  }

  /// «الكل» تمسح قسمها؛ غيرها يُختار ويُلغى بلمسة — والحساب الكبير ([single]) يستبدل كما كان.
  Widget _chip({required String label, required String? value, required Set<String> sel}) {
    final on = value == null ? sel.isEmpty : sel.contains(value);
    return InkWell(
      onTap: () => setState(() {
        if (value == null) {
          sel.clear();
        } else if (widget.single) {
          sel
            ..clear()
            ..add(value);
        } else if (!sel.remove(value)) {
          sel.add(value);
        }
      }),
      borderRadius: BorderRadius.circular(R.chip),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: Look.decor(BoxDecoration(
          color: on ? AppColors.brand : AppColors.surface,
          borderRadius: BorderRadius.circular(R.chip),
          border: Border.all(
            color: on ? AppColors.brand : AppColors.controlBorder,
            width: on ? BW.selected : BW.normal,
          ),
        )),
        child: Text(
          label,
          textDirection: value == null ? null : ui.TextDirection.ltr,
          style: AppType.bodyStrong(
            color: on ? AppColors.onBrand : AppColors.textBody,
          ),
        ),
      ),
    );
  }
}

class _SelectionHeader extends StatelessWidget {
  const _SelectionHeader({
    required this.count,
    required this.total,
    required this.onExit,
    required this.onSelectAll,
  });

  final int count;
  final int total;
  final VoidCallback onExit;
  final VoidCallback onSelectAll;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      height: 42,
      decoration: BoxDecoration(
        color: AppColors.brandSoftBg,
        borderRadius: BorderRadius.circular(R.pill),
        border: Border.all(color: AppColors.brandSoftBorder),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(LucideIcons.x300, size: 18),
            color: AppColors.brand,
            visualDensity: VisualDensity.compact,
            onPressed: onExit,
          ),
          const SizedBox(width: 4),
          Text(
            tl('{0} محدد', [count]),
            style: AppType.label(color: AppColors.brand)
                .copyWith(fontSize: 13, fontWeight: FontWeight.w700),
          ),
          const Spacer(),
          TextButton(
            onPressed: onSelectAll,
            child: Text(
              '${'subscribers.select_all'.tr()} ($total)',
              style: AppType.label(color: AppColors.brand)
                  .copyWith(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

/// Sub-manager (parent) filter strip — horizontal chip row matching
/// the FilterChipsBar visual language. Leading shield icon + 'كل
/// المدراء' chip + one chip per parent_username found in the loaded
/// list. Tap a chip to scope the whole screen to that sub-manager;
/// tap الكل to clear. Mirrors v1's "كل المدراء" dropdown but the
/// chip row reads at a glance instead of hiding the choices behind
/// a tap (مطلب 2026-06-09).
class _BulkActionBar extends StatelessWidget {
  const _BulkActionBar({
    super.key,
    required this.selectedCount,
    required this.debtorCount,
    required this.enabledCount,
    required this.disabledCount,
    required this.onlineCount,
    required this.onRenew,
    required this.onPayDebt,
    required this.onDisconnect,
    required this.onDisable,
    required this.onEnable,
    required this.onDelete,
    this.onMessages,
  });
  final int selectedCount;
  final int debtorCount;

  /// Selected rows currently enabled — these are the ones a tap on
  /// 'تعطيل' will actually affect. Shown as '(N)' next to the label
  /// so the admin sees how many will flip even when the selection
  /// mixes states (مطلب 2026-06-07).
  final int enabledCount;
  final int disabledCount;

  /// Rows currently online — the disconnect button only affects
  /// these. Hidden when zero so the bar doesn't show an empty action.
  final int onlineCount;
  final VoidCallback onRenew;

  /// null = no debtors in selection → button disabled. Non-null →
  /// opens the bulk pay-debt sheet against the debtor subset.
  final VoidCallback? onPayDebt;

  /// null = no online rows in selection → button hidden entirely
  /// (no greyed-out state — disconnect is a hot action and the row
  /// is otherwise reserved for the toggle/delete trio).
  final VoidCallback? onDisconnect;
  final VoidCallback onDisable;
  final VoidCallback onEnable;
  final VoidCallback onDelete;

  /// «المستثنون من الرسائل» (١٤ نوفمبر): إيقاف رسائل النظام عن المحدَّدين. null («كل الشركات») أو الميزة مطفأةٌ للحساب ⇒ لا زرّ.
  /// زرٌّ بأيقونته وحدها في آخر الصفّ الثاني (لا يضيق به الشريط على ٣٢٠)؛ من لا يُدير (موظّفٌ بلا صلاحيّتها) يراه مقفلاً.
  final VoidCallback? onMessages;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    // مطلب 2026-06-12: كل زر في الـbulk bar مربوط بصلاحية.
    //
    // بلاغ ٢٠٢٦-١٠-١٤ (صاحب المشروع): «القوائم تبقى بس تظهر ما عنده
    // صلاحيّة». فالزرّ الذي ينقصه مفتاحه **يبقى مقفلاً** في مكانه (قفلٌ
    // مكان الأيقونة، ونقرته رسالةٌ لا عمليّة) بدل أن يختفي — والبار نفسه
    // يظهر دائماً في وضع التحديد. ويبقى مخفيّاً ما لا يُمنح لهذا الدور
    // أصلاً (`permShown`: الحذف عند موظّف ايرث لنك)، وما تحجبه الحالة
    // (تسديد بلا مدينين، فصل بلا متّصلين).
    const renewKeys = ['subscribers.activate', 'subscribers.extend'];
    final canRenew = Perms.hasAny(renewKeys);
    // ايرث لنك (طريقة التفعيل لكلّ مشترك)، أو حكم الخادم أنّ حساب الساس لا
    // يجدّد دفعةً من الرصيد (كارت فقط، بلا صلاحيّة التفعيل): الزرّ بمكانه
    // مقفلٌ بالسبب، فوق أيّ صلاحيّة ([bulkActivateUnavailableReason]).
    final renewUnavailable = bulkActivateUnavailableReason();
    final canPayDebt = Perms.has('subscribers.pay_debt');
    final canToggle = Perms.has('subscribers.toggle');
    final canDelete = Perms.has('subscribers.delete');
    final showRenew = permShown(renewKeys);
    // فايبر اكس لا يعطّل ولا يفصل ولا يحذف ([providerHidesAction]) — لا يظهر أصلاً، كصفحة المشترك والموقع. «كل الشركات»
    // صفوفها شركاتٌ أخرى (فايبر اكس خارجها) فلا تمسّها قيود الجلسة المفتوحة.
    bool hides(String key) => !MergedMode.active.value && providerHidesAction(key);
    // المشروع الوطنيّ: لا تعليق/تشغيل جماعيّ ولا «فصل» (ميزانيّة البوّابة، ولا فصل للمقاول) — فرديّاً من صفحة المشترك وحدها.
    final sessionOnly = !MergedMode.active.value;
    final showToggle = !hides('subscribers.toggle') &&
        !(sessionOnly && bulkToggleHidden()) &&
        permShown(const ['subscribers.toggle']);
    // ايرث لنك لا تسمح بحذف المشترك (قرار المالك ١٩ أكتوبر): لا «حذف» جماعيّ
    // لمشتركيها أصلاً ([subscriberDeleteHidden]) — لا مقفلاً ولا بالصلاحيّة.
    final showDelete = !subscriberDeleteHidden() &&
        !hides('subscribers.delete') &&
        permShown(const ['subscribers.delete']);
    // مطلب المستخدم 2026-07-12: تصميم مضغوط — صفّان بدل 4:
    //   Row1 (primary): Renew | Pay debt | Disconnect (كل ما يظهر يتقاسم العرض)
    //   Row2 (secondary): Disable | Enable | Delete
    // ارتفاع أقل بـ~40% من التصميم القديم؛ زر Renew يبقى أول+مهيمن.
    final showPay =
        debtorCount > 0 && permShown(const ['subscribers.pay_debt']);
    final showDisconnect = onlineCount > 0 && showToggle && !(sessionOnly && subscriberDisconnectHidden());
    final showMessages = onMessages != null && sessionOnly && MessageExclusionsState.enabled;
    final canMessages = MessageExclusionsState.canManage;
    // لا زرّ يُعرض أصلاً (لا مفتاح يُمنح لهذا الدور) — عمليّاً لا يقع.
    if (!showRenew && !showPay && !showDisconnect && !showToggle &&
        !showDelete && !showMessages) {
      return const SizedBox.shrink();
    }
    final primaryChildren = <Widget>[];
    if (showRenew) {
      primaryChildren.add(Expanded(
        flex: 2,
        child: _PrimaryPill(
          icon: LucideIcons.calendarPlus300,
          label: '${'subscribers.bulk_renew'.tr()} ($selectedCount)',
          color: AppColors.brand,
          locked: !canRenew,
          unavailable: renewUnavailable,
          // قفلٌ بحكم الخادم قد يكون أقدم من منح الصلاحيّة في الساس: الضغط
          // يعيد السؤال في الخلفيّة فينفتح الزرّ به (ايرث لنك لا تسأل).
          onUnavailableTap: BulkActivateApi.recheckIfLocked,
          onTap: onRenew,
        ),
      ));
    }
    if (showPay) {
      if (primaryChildren.isNotEmpty) {
        primaryChildren.add(const SizedBox(width: 6));
      }
      primaryChildren.add(Expanded(
        child: _PrimaryPill(
          icon: LucideIcons.banknote300,
          label: '${'subscribers.pay_debt'.tr()} ($debtorCount)',
          color: AppColors.success,
          locked: !canPayDebt,
          onTap: onPayDebt!,
        ),
      ));
    }
    if (showDisconnect) {
      if (primaryChildren.isNotEmpty) {
        primaryChildren.add(const SizedBox(width: 6));
      }
      primaryChildren.add(Expanded(
        child: _PrimaryPill(
          icon: LucideIcons.power300,
          label: '${'subscribers.disconnect_online'.tr()} ($onlineCount)',
          color: AppColors.error,
          locked: !canToggle,
          onTap: onDisconnect!,
        ),
      ));
    }

    return SafeArea(
      top: false,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border(
            top: BorderSide(color: AppColors.border),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(Sp.md, Sp.sm, Sp.md, Sp.sm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (primaryChildren.isNotEmpty) Row(children: primaryChildren),
            if (primaryChildren.isNotEmpty && (showToggle || showDelete || showMessages))
              const SizedBox(height: 6),
            // Secondary row: Disable / Enable / Delete (+ «إيقاف الرسائل» بأيقونته)
            if (showToggle || showDelete || showMessages)
              Row(
                children: [
                  if (showToggle) ...[
                    Expanded(
                      child: _SecondaryBtn(
                        icon: LucideIcons.ban300,
                        label: enabledCount > 0
                            ? '${'subscribers.disable'.tr()} ($enabledCount)'
                            : 'subscribers.disable'.tr(),
                        color: AppColors.warning,
                        enabled: enabledCount > 0,
                        locked: !canToggle,
                        onTap: onDisable,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: _SecondaryBtn(
                        icon: LucideIcons.circleCheck300,
                        label: disabledCount > 0
                            ? '${'subscribers.enable'.tr()} ($disabledCount)'
                            : 'subscribers.enable'.tr(),
                        color: AppColors.brand,
                        enabled: disabledCount > 0,
                        locked: !canToggle,
                        onTap: onEnable,
                      ),
                    ),
                    if (showDelete) const SizedBox(width: 6),
                  ],
                  if (showDelete)
                    Expanded(
                      child: _SecondaryBtn(
                        icon: LucideIcons.trash2300,
                        label: 'subscribers.bulk_delete'.tr(),
                        color: AppColors.error,
                        locked: !canDelete,
                        onTap: onDelete,
                      ),
                    ),
                  if (showMessages) ...[
                    if (showToggle || showDelete) const SizedBox(width: 6) else const Spacer(),
                    _SecondaryIconBtn(
                      key: const ValueKey('subs-bulk-messages'),
                      icon: LucideIcons.bellOff300,
                      label: tl('إيقاف الرسائل'),
                      color: AppColors.textLabel,
                      locked: !canMessages,
                      onTap: onMessages!,
                    ),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// زر أساسي مضغوط للـbulk bar. يحل محل FilledButton.icon الطويل الذي
/// كان يأخذ ~48px بالارتفاع؛ هذا يعطي ~36px + خط 12.5 + أيقونة 14.
class _PrimaryPill extends StatelessWidget {
  const _PrimaryPill({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.locked = false,
    this.unavailable,
    this.onUnavailableTap,
  });
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  /// لا صلاحيّة: يبقى بمقاسه ومكانه، بلا تعبئة (سطحٌ غاطس ونصٌّ خافت)
  /// وقفلٌ مكان الأيقونة، ونقرته رسالة القفل — [onTap] لا يُستدعى.
  final bool locked;

  /// عمليّةٌ لا يدعمها المزوّد (لا صلاحيّةٌ ناقصة): الشكل المقفل نفسه،
  /// ونقرته هذا السبب مكان «اطلبها من مديرك». يتقدّم على [locked].
  final String? unavailable;

  /// يُستدعى بعد عرض سبب [unavailable] — لإعادة سؤال حكمٍ قد يكون قديماً.
  final VoidCallback? onUnavailableTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final locked = this.locked || unavailable != null;
    final pill = SizedBox(
      height: 36,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: locked ? AppColors.surfaceSunken : color,
          foregroundColor: locked ? LockedStyle.glyph : null,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minimumSize: const Size(0, 36),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(R.sm),
          ),
        ),
        onPressed: locked
            ? () {
                showNoPermission(context, action: true, message: unavailable);
                if (unavailable != null) onUnavailableTap?.call();
              }
            : onTap,
        icon: Icon(locked ? LucideIcons.lock300 : icon, size: 14),
        label: Text(
          label,
          overflow: TextOverflow.ellipsis,
          maxLines: 1,
          style: const TextStyle(
              fontWeight: FontWeight.w700, fontSize: 12.5, height: 1.4),
        ),
      ),
    );
    if (!locked) return pill;
    return Semantics(
      button: true,
      label: unavailable == null
          ? 'locked.a11y'.tr(args: [label])
          : '$label — $unavailable',
      excludeSemantics: true,
      child: pill,
    );
  }
}

class _SecondaryBtn extends StatelessWidget {
  const _SecondaryBtn({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.enabled = true,
    this.locked = false,
  });
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  /// لا صلاحيّة — يغلب [enabled]: الزرّ يبقى قابلاً للنقر لكنّ نقرته
  /// رسالة القفل لا العمليّة، بسطحٍ غاطس وحدٍّ محايد وقفلٍ مكان الأيقونة.
  /// (حذف مشترك ايرث لنك لا يُعرض أصلاً — `subscriberDeleteHidden`.)
  final bool locked;

  /// When false the button greys out — used by the bulk bar to signal
  /// that no rows in the current selection are eligible for this
  /// action (e.g. all rows already disabled → 'تعطيل' has nothing
  /// to do).
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (locked) {
      return Semantics(
        button: true,
        label: 'locked.a11y'.tr(args: [label]),
        excludeSemantics: true,
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: LockedStyle.glyph,
            backgroundColor: AppColors.surfaceSunken,
            side: BorderSide(color: AppColors.border),
            padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
            minimumSize: const Size(0, 34),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(R.sm),
            ),
          ),
          onPressed: () => showNoPermission(context, action: true),
          icon: const Icon(LucideIcons.lock300, size: 13),
          label: Text(label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontWeight: FontWeight.w700, fontSize: 11.5, height: 1.35)),
        ),
      );
    }
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: color,
        side: BorderSide(color: color.withValues(alpha: 0.4)),
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
        minimumSize: const Size(0, 34),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(R.sm),
        ),
      ),
      onPressed: enabled ? onTap : null,
      icon: Icon(icon, size: 13),
      label: Text(label,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
              fontWeight: FontWeight.w700, fontSize: 11.5, height: 1.35)),
    );
  }
}

/// زرٌّ ثانويّ بأيقونته وحدها (اسمه للقارئ الآليّ والتلميح) — لإجراءٍ جماعيّ خامس لا يتّسع له نصٌّ على هاتفٍ ضيّق.
class _SecondaryIconBtn extends StatelessWidget {
  const _SecondaryIconBtn({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.locked = false,
  });
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  /// لا صلاحيّة — يبقى بمكانه بقفل، ونقرته رسالة القفل لا العمليّة.
  final bool locked;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Semantics(
      button: true,
      label: locked ? 'locked.a11y'.tr(args: [label]) : label,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: locked ? LockedStyle.glyph : color,
            backgroundColor: locked ? AppColors.surfaceSunken : null,
            side: BorderSide(color: locked ? AppColors.border : color.withValues(alpha: 0.4)),
            padding: EdgeInsets.zero,
            minimumSize: const Size(44, 34),
            maximumSize: const Size(44, 34),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(R.sm),
            ),
          ),
          onPressed: locked ? () => showNoPermission(context, action: true) : onTap,
          child: Icon(locked ? LucideIcons.lock300 : icon, size: 15),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.filter, required this.query, this.error, this.onRetry});
  final SubscriberFilter filter;
  final String query;

  /// لم تصل القائمة (نصّ الخادم أو المهلة — SubscribersApi.lastListError):
  /// يُعرض السبب وزرّ «أعد المحاولة» بدل «لا يوجد مشترك في هذا الفلتر».
  final String? error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    if (error != null && query.isEmpty) return _failed(error!);
    final msg = query.isNotEmpty
        ? 'subscribers.no_search_results'.tr(namedArgs: {'q': query})
        : 'subscribers.empty_filter'.tr();
    // 🐛 ⚠️ لا `ListView` هنا — ولا أيّ شيء قابل للتمرير. أبداً.
    //
    // بلاغ 2026-08-31 (شاشة بيضاء + فيض لا ينقطع): كان هذا `ListView`،
    // وهو موضوع داخل `SliverFillRemaining(hasScrollBody: false)`. وتلك
    // تسأل طفلها عن ارتفاعه الذاتيّ — و`RenderViewport` لا يملك ارتفاعاً
    // ذاتيّاً بحكم تعريفه (حسابه يوجب إنشاء كلّ الأبناء، وهو نقيض
    // الكسل الذي وُجد له). فيرمي:
    //   «RenderViewport does not support returning intrinsic dimensions»
    //
    // ثمّ يتسلسل: `geometry` تبقى null → `layoutChildSequence` يرمي على
    // `child.geometry!` → `visitChildrenForSemantics` يرمي على
    // `sliver.geometry!` في كلّ إطار. فالثلاثة التي رآها المستخدم
    // (parentDataDirty · Null check · deactivated ancestor) عرَضٌ واحد
    // لهذا السطر.
    //
    // ويقع حصراً حين **يفرغ** الفلتر — ولهذا ظهر في قسم «غير مفعّل».
    //
    // والسحب للتحديث لم يضع: `CustomScrollView` أعلاه صارت
    // `AlwaysScrollableScrollPhysics`، فالإيماءة تعمل من الخارج وهو
    // موضعها الصحيح أصلاً.
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // V4: علامةٌ بهويّة النمط ([LookEmptyMark])؛ «أساسي» كما كان.
          if (Look.styled) const LookEmptyMark(icon: LucideIcons.inbox300) else Icon(LucideIcons.inbox300, size: 40, color: AppColors.textLow),
          SizedBox(height: Look.styled ? Sp.md : Sp.sm),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Sp.xl),
            child: Text(
              msg,
              textAlign: TextAlign.center,
              style: AppType.label(color: AppColors.textMid)
                  .copyWith(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  /// القائمة لم تصل: السبب (نصّ الخادم/المهلة) وزرّ «أعد المحاولة» — بلا أيّ عنصرٍ قابلٍ
  /// للتمرير (انظر التحذير أعلاه)، والسحب للتحديث يعمل من الخارج كما هو.
  Widget _failed(String text) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.serverOff300, size: 40, color: AppColors.warning),
            const SizedBox(height: Sp.sm),
            Text(
              tl('تعذّر جلب المشتركين من خادم الشركة'),
              textAlign: TextAlign.center,
              style: AppType.label(color: AppColors.textBody)
                  .copyWith(fontSize: 14, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: Sp.xs),
            Text(
              text,
              textAlign: TextAlign.center,
              style: AppType.muted(color: AppColors.textMid).copyWith(height: 1.5),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: Sp.sm),
              TextButton(
                onPressed: onRetry,
                child: Text('common.retry'.tr(), style: AppType.button(color: AppColors.brand)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// مطلب 2026-06-11 (تحديث ثالث): زر التكويل انتقل إلى _SearchHeader
// بجانب زر الفرز فما عاد الـ_CollapseAllChip هنا له داعي.

/// كارت "إجمالي الديون" — نظير v1 (subscribers_screen.dart:875). يظهر
/// عند فلتر "المدينون" ويعرض الإجمالي + العدد. لأنّه يأخذ [subscribers]
/// من `_filteredAll`، هو تلقائياً محكوم بفلتر المدير الفرعي وأي بحث
/// نصّي حالي — بلا حاجة لـproviders أو حسابات خارجيّة.
class _DebtSummaryCard extends StatelessWidget {
  const _DebtSummaryCard({required this.subscribers, this.total, this.count, this.agedOver = 0, this.onAgedOver});
  final List<Subscriber> subscribers;

  /// الحساب الكبير: المجموع والعدد من الخادم (كلّ المدينين) بدل الصفوف المحمَّلة.
  final double? total;
  final int? count;

  /// «أيّام الدين»: عتبة الفلتر المختارة (0 = كل المدينين) ومغيّرها — null ⇒ بلا زرّ (الحساب الكبير).
  final int agedOver;
  final ValueChanged<int>? onAgedOver;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final given = this.total;
    // فلترٌ عمريّ مختار بلا نتائج: البطاقة تبقى (زرّها هو طريق الرجوع).
    if (subscribers.isEmpty && given == null && agedOver == 0) return const SizedBox.shrink();
    var total = given ?? 0.0;
    if (given == null) {
      for (final s in subscribers) {
        total += s.debtAbs;
      }
    }
    final count = this.count ?? subscribers.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.lg, 4, Sp.lg, 0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AppColors.warningSoftBg,
          borderRadius: BorderRadius.circular(R.sm),
          border: Border.all(
            color: AppColors.warningSoftBorder,
          ),
        ),
        child: Row(
          children: [
            Icon(
              LucideIcons.wallet300,
              size: 13,
              color: AppColors.warning,
            ),
            const SizedBox(width: 6),
            Text(
              tl('إجمالي الديون:'),
              style: AppType.muted().copyWith(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  tl('{0} {1}  •  {2} مشترك', [kCurrencyCode, formatIQD(total), count]),
                  style: AppType.bodyBold(color: AppColors.warning),
                ),
              ),
            ),
            if (onAgedOver != null) ...[
              const SizedBox(width: 6),
              _DebtAgeFilterButton(value: agedOver, onChanged: onAgedOver!),
            ],
          ],
        ),
      ),
    );
  }
}

/// «أيّام الدين» داخل بطاقة «إجمالي الديون» (لا شريط جديد): «كل المدينين» أو «+N يوماً» — قائمةٌ منسدلة بالعتبات.
class _DebtAgeFilterButton extends StatelessWidget {
  const _DebtAgeFilterButton({required this.value, required this.onChanged});
  final int value;
  final ValueChanged<int> onChanged;

  String _label(int d) => d == 0 ? tl('كل المدينين') : tl('أكثر من {0}', [arDays(d)]);

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final on = value > 0;
    return PopupMenuButton<int>(
      tooltip: tl('عمر الدين'),
      initialValue: value,
      onSelected: onChanged,
      position: PopupMenuPosition.under,
      itemBuilder: (_) => [
        for (final d in [0, ...debtAgeThresholds])
          PopupMenuItem<int>(value: d, child: Text(_label(d), style: AppType.body())),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 28),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: Look.decor(BoxDecoration(
          color: on ? AppColors.warning : AppColors.surface,
          borderRadius: BorderRadius.circular(R.pill),
          border: Border.all(color: on ? AppColors.warning : AppColors.warningSoftBorder),
        )),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.clock3300, size: 12, color: on ? AppColors.onBrand : AppColors.warningOnSoft),
            const SizedBox(width: 4),
            Text(on ? tl('+{0}', [arDays(value)]) : tl('عمر الدين'),
                style: AppType.pillBold(color: on ? AppColors.onBrand : AppColors.warningOnSoft)),
            Icon(LucideIcons.chevronDown300, size: 12, color: on ? AppColors.onBrand : AppColors.warningOnSoft),
          ],
        ),
      ),
    );
  }
}

/// زرّ «إعادة تعيين» في شريط شيت التصفية — كان رابطاً نصّيّاً في الرأس،
/// وهو إجراء لا عنوان فمكانه مع أزرار التنفيذ.
class _ResetFilterButton extends StatelessWidget {
  const _ResetFilterButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return SizedBox(
      height: H.button,
      child: Look.shadowed(radius: R.button, child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(Look.radius(R.button)),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(Look.radius(R.button)),
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Look.radius(R.button)),
              border: Border.all(color: AppColors.borderSoft),
            ),
            padding: const EdgeInsets.symmetric(horizontal: Sp.lg),
            child: Center(
              child: Text(tl('إعادة تعيين'),
                  style: AppType.button(color: AppColors.textBody)),
            ),
          ),
        ),
      )),
    );
  }
}

/// ذيل القائمة: «تحميل المزيد» بدل شريط ترقيم الصفحات.
///
/// الترقيم يفترض أنّ المستخدم يتنقّل في فهرس مرتّب، وهو ليس كذلك هنا:
/// القائمة نتيجة بحث وفرز يتغيّران باستمرار، و«الصفحة الرابعة» لا
/// تعني شيئاً بعد تغيير الفرز. والزرّ داخل القائمة لا تحتها، فلا يحجز
/// ارتفاعاً ثابتاً حين لا يبقى ما يُحمَّل.
class _LoadMoreButton extends StatelessWidget {
  const _LoadMoreButton({required this.remaining, required this.onTap});

  final int remaining;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, Sp.md, 0, Sp.sm),
      child: Look.shadowed(radius: R.card, child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(Look.radius(R.card)),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(Look.radius(R.card)),
          child: Container(
            height: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Look.radius(R.card)),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(LucideIcons.chevronDown300,
                    size: 15, color: AppColors.brandAccent),
                const SizedBox(width: 7),
                Text(
                  tl('تحميل المزيد'),
                  style: AppType.button(color: AppColors.brandAccent),
                ),
                const SizedBox(width: 6),
                Text(
                  '($remaining)',
                  style: AppType.muted(color: AppColors.textLow),
                ),
              ],
            ),
          ),
        ),
      )),
    );
  }
}

/// مفوِّض شريط شرائح الفلتر المثبَّت.
///
/// الشرائح وحدها تثبت من بين صفوف الرأس الأربعة السابقة: هي التنقّل
/// الأساسي في الشاشة، والبحث وشريط الفرز يُستعملان مرّة ثمّ يُنسيان
/// فيمشيان مع التمرير.
///
/// ⚠️ `ColoredBox` بلون الخلفيّة داخل الطفل ضروريّ لا تجميليّ:
/// الشريط المثبَّت يطفو فوق البطاقات وهي تمرّ تحته، وبلا خلفيّة
/// معتمة تظهر البطاقات من خلاله.
class _ChipsBarDelegate extends SliverPersistentHeaderDelegate {
  _ChipsBarDelegate({
    required this.child,
    required this.compactChild,
    required this.compact,
  }) : isDark = AppColors.isDark;

  /// المحتوى وقت الاستقرار في الأعلى — شرائح الفلتر.
  final Widget child;

  /// المحتوى بعد انزلاق الرأس — شريط بحث نحيف.
  final Widget compactChild;
  final bool compact;

  /// لقطة من راية الوضع الليلي وقت الإنشاء. `shouldRebuild` تقارنها
  /// حتى يُعاد رسم الشريط عند تبديل الثيم — بدونها يبقى بلوحته
  /// القديمة بينما تنقلب بقيّة الشاشة (نفس فخّ ترويسة الداشبورد).
  final bool isDark;

  /// ارتفاع الشريحة + تنفّس فوقها وتحتها. ثابت في الحالتين: تغيّره مع
  /// التبديل يُقفز المحتوى تحته.
  static const double _height = H.chipSm + 12;

  @override
  double get minExtent => _height;
  @override
  double get maxExtent => _height;

  /// ⚠️ بلا `AnimatedSwitcher` — وإزالتها إصلاح عطل لا تبسيط.
  ///
  /// بلاغ 2026-08-31: فيضٌ لا ينقطع في قسم «غير مفعّل» وغيره —
  ///   Failed assertion: '!semantics.parentDataDirty': is not true.
  ///   Null check operator used on a null value
  /// مئات المرّات في الثانية، بلا توقّف.
  ///
  /// السبب أُثبت بالعزل (اختبار بنفس البنية: مع المبدّل 4 أخطاء، بلاه
  /// صفر): المبدّل يُبقي الطفل الخارج حيّاً 180ms أثناء التلاشي. وعتبة
  /// الانضغاط هنا 56/40 بكسل — تمريرة سريعة تعبرها ذهاباً وإياباً داخل
  /// تلك النافذة، فيعود **نفس** المفتاح (`ValueKey('chips')`) بينما
  /// القديم ما زال خارجاً. فيقع «Duplicate keys found»، وتنكسر شجرة
  /// العناصر، ثمّ يفيض محرّك الدلالات على الشجرة المكسورة إلى الأبد.
  ///
  /// و`AnimatedCrossFade` ليست بديلاً: تُبقي الطفلين مركَّبَين دائماً،
  /// فيصير `_searchCtrl` مربوطاً بحقلَي نصّ وزرَّي إملاء معاً.
  ///
  /// الثمن: التبديل صار فوريّاً بلا تلاشٍ 180ms. والارتفاع ثابت في
  /// الحالتين أصلاً، فلا قفزة.
  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) =>
      SizedBox(
        height: _height,
        // «زجاجي» (V4): «حافّة التمرير» — بلا شريطٍ ساكناً، وزجاجٌ مضبَّب حين تمرّ القائمة تحت الشرائح ([LookScrollEdge]).
        child: compact
            ? compactChild
            : Look.glass
                ? Stack(children: [Positioned.fill(child: LookScrollEdge(visible: overlaps)), child])
                : child,
      );

  @override
  bool shouldRebuild(_ChipsBarDelegate old) =>
      old.child != child ||
      old.compactChild != compactChild ||
      old.compact != compact ||
      old.isDark != isDark;
}

/// الشريط النحيف الذي يحلّ محلّ شرائح الفلتر بعد انزلاق الرأس.
///
/// اختير هذا على «إخفاء الرأس كلّه» لأنّ حبّة البحث العائمة رُفعت من
/// هذه الشاشة (2026-08-30): لو ذهب الرأس بالكامل لصار البحث في قائمة
/// من مئات الصفوف يتطلّب رجوعاً إلى القمّة أوّلاً. هنا البحث يبقى على
/// بُعد لمسة، بالارتفاع نفسه الذي كانت تشغله الشرائح — بلا كلفة.
class _CompactSearchBar extends StatelessWidget {
  const _CompactSearchBar({
    required this.controller,
    required this.filterActive,
    required this.onFilter,
    required this.onBackToTop,
  });

  final TextEditingController controller;
  final bool filterActive;
  final VoidCallback? onFilter;
  final VoidCallback onBackToTop;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    // «زجاجي» (V4): زجاجٌ مضبَّب فوق القائمة (LookBar)؛ غيره معتمٌ كما كان.
    return LookBar(
        child: ColoredBox(
      color: Look.glass ? AppColors.bgSolid.withValues(alpha: 0.62) : AppColors.bgSolid,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Sp.lg, 4, Sp.lg, 4),
        child: Row(
          children: [
            // العودة للقمّة: تكشف الرأس الكامل بشرائحه وأزراره. سهم
            // لأعلى لا أيقونة فلتر — الوجهة أصدق من الوظيفة هنا.
            InkResponse(
              radius: 18,
              onTap: onBackToTop,
              child: Icon(Icons.keyboard_arrow_up_rounded,
                  size: 20, color: AppColors.textLow),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Container(
                height: H.chipSm,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: Look.decor(BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(R.pill),
                  border: Border.all(color: AppColors.borderSoft),
                )),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded,
                        size: 16, color: AppColors.textLow),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: controller,
                        style: AppType.body(color: AppColors.textHi),
                        decoration: InputDecoration(
                          hintText: 'subscribers.search_hint'.tr(),
                          hintStyle: AppType.body(color: AppColors.textLow),
                          border: InputBorder.none,
                          isCollapsed: true,
                        ),
                      ),
                    ),
                    if (controller.text.isNotEmpty)
                      InkResponse(
                        radius: 16,
                        onTap: controller.clear,
                        child: Icon(Icons.close_rounded,
                            size: 16, color: AppColors.textLow),
                      )
                    else
                      VoiceSearchButton(controller: controller, size: 17),
                  ],
                ),
              ),
            ),
            if (onFilter != null) ...[
              const SizedBox(width: 8),
              _HeaderIconButton(
                icon: LucideIcons.slidersHorizontal300,
                active: filterActive,
                onTap: onFilter!,
              ),
            ],
          ],
        ),
      ),
    ));
  }
}

/// شريط «نسخة محفوظة» — يُعرض فقط حين تكون القائمة من القرص.
///
/// ⚠️ يقول **عمرها** لا مجرّد «بلا اتصال»: الفرق بين نسخةٍ عمرها
/// خمس دقائق ونسخةٍ عمرها يومان هو الفرق بين رقمٍ يُعتمد عليه ورقمٍ
/// يُضلّل. و«بلا اتصال» وحدها لا تقول أيّهما.
class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner({required this.at});
  final DateTime at;

  String get _age {
    final d = DateTime.now().difference(at);
    if (d.inMinutes < 1) return tl('الآن');
    if (d.inMinutes < 60) return tl('قبل {0}', [arMinutes(d.inMinutes)]);
    if (d.inHours < 24) return tl('قبل {0}', [arHours(d.inHours)]);
    return tl('قبل {0}', [arDays(d.inDays)]);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.sm),
      color: AppTone.warning.softBg,
      child: Row(
        children: [
          Icon(LucideIcons.history300, size: 14, color: AppTone.warning.fill),
          const SizedBox(width: Sp.sm),
          Expanded(
            child: Text(
              tl('نسخة محفوظة · آخر تحديث {0} — الأرقام قد تكون تغيّرت', [_age]),
              style: AppType.muted(color: AppTone.warning.onSoft),
            ),
          ),
        ],
      ),
    );
  }
}

/// تبويب «المشتركون» لمن لا يملك `subscribers.view`: العنوان في مكانه
/// وتحته إطارٌ مقفل — لا بحث ولا شرائح ولا دوّارة لقائمةٍ لن تصل.
class _SubscribersLocked extends StatelessWidget {
  const _SubscribersLocked();

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        bottom: false,
        child: Padding(
          padding:
              EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Inset.tabBar(context)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // أزرار الأعلى بمكانها ولو قُفلت القائمة — الإعدادات والإشعارات
              // ليست من صلاحيّة المشتركين.
              TabHeader(title: 'nav.subscribers'.tr(), help: HelpSection.subscribers),
              const SizedBox(height: Sp.lg),
              LockedCard(
                title: 'nav.subscribers'.tr(),
                icon: LucideIcons.users300,
                block: true,
                radius: R.card,
                padding: const EdgeInsets.all(Sp.xl),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// سطرٌ في رأس القائمة للحساب الكبير: «مديون» غير متاح، أو خطأ صفحةٍ بزرّ إعادة.
class _BigNotice extends StatelessWidget {
  const _BigNotice({required this.text, this.onRetry});
  final String text;
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      margin: const EdgeInsets.fromLTRB(Sp.lg, Sp.sm, Sp.lg, Sp.sm),
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: AppColors.warningSoftBg,
        borderRadius: BorderRadius.circular(R.md),
      ),
      // النصّ يلتفّ — والزرّ في سطرٍ مستقلّ تحته فلا يزاحمه (حارس flex_text_guard).
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline_rounded, size: 18, color: AppColors.warning),
              const SizedBox(width: Sp.sm),
              Expanded(
                child: Text(text,
                    style: AppType.body(color: AppColors.textBody).copyWith(height: 1.5)),
              ),
            ],
          ),
          if (onRetry != null)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: () => onRetry!(),
                child: Text('common.retry'.tr(), style: AppType.button(color: AppColors.brand)),
              ),
            ),
        ],
      ),
    );
  }
}

/// لوحة التفاصيل على الحاسبة قبل اختيار مشترك.
class _DetailPanePlaceholder extends StatelessWidget {
  const _DetailPanePlaceholder();

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(Sp.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: AppColors.surfaceSunken,
                  borderRadius: BorderRadius.circular(R.lg),
                ),
                child: Icon(LucideIcons.userSearch300, size: 26, color: AppColors.textLow),
              ),
              const SizedBox(height: Sp.md),
              Text(
                'desktop.pick_subscriber'.tr(),
                textAlign: TextAlign.center,
                style: AppType.label(color: AppColors.textMid),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// رأس جدول الحاسبة ثابتٌ أعلى القائمة أثناء التمرير.
class _TableHeaderDelegate extends SliverPersistentHeaderDelegate {
  _TableHeaderDelegate(this.child);

  final Widget child;

  @override
  double get minExtent => 48;

  @override
  double get maxExtent => 48;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) =>
      ColoredBox(color: AppColors.bgSolid, child: child);

  @override
  bool shouldRebuild(_TableHeaderDelegate old) => true;
}
