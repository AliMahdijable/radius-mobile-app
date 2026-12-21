import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/bdcom_epon.dart';
import '../../../api/bridge_fdb.dart';
import '../../../api/hsgq_web.dart';
import '../../../api/huawei_cli.dart';
import '../../../api/huawei_cli_reads.dart';
import '../../../api/huawei_olt.dart';
import '../../../api/huawei_ont_admin.dart';
import '../../../api/huawei_ont_rename.dart';
import '../../../api/olt_get_tables.dart';
import '../../../api/network_devices_api.dart';
import '../../../api/olt_power_events.dart';
import '../../../api/olt_profile.dart';
import '../../../api/vsol_olt_api.dart';
import '../../../api/snmp_client.dart';
import '../../../api/vsol_gpon_details.dart';
import '../../../models/network_device.dart';
import '../../../services/permissions_service.dart';
import '../../../services/device_stats_cache.dart';
import '../../../services/device_read_health.dart';
import '../../../services/fiber/fiber_monitor.dart';
import '../../../services/olt_name_cache.dart';
import '../../../services/fiber/fiber_band.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import 'expandable_section.dart';
import '../../desktop/desk_widgets.dart';
import '../../../core/util/bidi.dart';
import '_grade.dart';
import 'desk_device_kit.dart';
import 'huawei_ont_admin_ui.dart';
import 'huawei_fiber_sheet.dart';
import 'huawei_ont_details_sheet.dart';
import 'olt_power_sheet.dart';
import '../../../core/platform/desktop_layout.dart';
import '../../../core/widgets/copyable.dart';
import '../../../core/util/list_orders.dart' show pickTri;
import '../../../core/util/order_rules.dart';
import '../../reports/v2/report_kit.dart' show RpSortChips;
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/core/util/format.dart' show arDays, arMinutes;

/// لوحة مراقبة حيّة لـ**OLT** ‏(VSOL وBDCOM EPON) عبر SNMP.
///
/// المصنّع من [OltProfile]: السجلّ أوّلاً ثمّ الهويّة الحيّة. ولكلٍّ جداوله:
/// VSOL GPON جدول ماكاته (`37950`)، وBDCOM ماك الـONU وقراءات الضوء والمعالج
/// من جداوله، وأجهزة المشترك خلف الـONU من جدول الجسر — كلّها في الخلفيّة
/// على إيقاعٍ بطيء، لا في كلّ نبضة.
///
/// بنيتها من بنية اللوحات الأخرى: رأسٌ حيّ، ثمّ شريط الجهاز، ثمّ كروت
/// المقاييس، ثمّ أقسامٌ قابلة للطيّ. المستخدم ينتقل بين جهازٍ وآخر في
/// الشاشة نفسها، فاختلاف اللغة البصريّة يُقرأ عطلاً لا تنوّعاً.
///
/// وما يخصّ الـOLT وحده — منافذ PON والمشتركون — داخل القوالب نفسها.
class VsolLivePanel extends StatefulWidget {
  /// «انقطعت الكهرباء عنده · منذ 3 ساعات» — سبب آخر سقوطٍ ولحظته كما يُبلّغهما الأولت (هواوي)؛ `null` بلا أيٍّ منهما.
  @visibleForTesting
  static String? downText(VsolOnu o) {
    final cause = switch (o.downCause) {
      'power' => tl('انقطعت الكهرباء عنده'),
      'fiber' => tl('انقطع الليف'),
      'reset' => tl('أُعيد تشغيله من الأولت'),
      'self_reset' => tl('أُعيد تشغيله من جهازه'),
      'deactivated' => tl('عُطّل من الأولت'),
      'reregister' => tl('أُعيد تسجيله من الأولت'),
      _ => null,
    };
    final since = NetworkDeviceLabels.since(o.lastDownAt);
    if (cause == null && since == null) return null;
    if (cause == null) return tl('انقطع {0}', [since!]);
    return since == null ? cause : '$cause · $since';
  }

  /// الاختبارات: تنسى حال البدالة المحفوظة (سطر الأوامر) ومُهَل المحاولة.
  @visibleForTesting
  static void debugResetCli() => _VsolLivePanelState._resetCli();

  /// الاختبارات: الطبقة التي تقرؤها كلّ نبضة — `full` (البنية)، `all` (عدّادات المشتركين)، `hot` (المنافذ وحدها).
  @visibleForTesting
  static void Function(String layer)? debugOnFetch;

  /// بين قراءتَي الضوء: [every] — وعلى هواوي ضعفا آخر قراءة ([lastCost]) إن طالت. ضوء ٥٣٨ وحدةً يُسأل من الوحدات نفسها (~دقيقتان
  /// عبر VPN، ٢٠ ديسمبر)، فلا يبقى وكيلٌ يعالج طلباً واحداً في المرّة مشغولاً بالضوء أكثر من ثلث وقته، ويبقى الباقي لنبضة اللوحة.
  static Duration readingsGap({required bool huawei, Duration? lastCost, required Duration every}) =>
      huawei && lastCost != null && lastCost * 2 > every ? lastCost * 2 : every;

  /// الاختبارات: ضوء شريحةٍ من وحدات هواوي بدل SNMP — يُستدعى لكلّ شريحةٍ بترتيب قراءتها.
  @visibleForTesting
  static Future<Map<int, BdcomOnuReading>> Function(List<int> slice)? debugReadings;

  /// الاختبارات: صانع وحدات هواوي وطرازها بدل SNMP.
  @visibleForTesting
  static Future<Map<int, BdcomOnuReading>> Function(List<int> idx)? debugIdentities;

  /// الاختبارات: المعالج والحرارة والبطاقات بدل SNMP.
  @visibleForTesting
  static Future<BdcomChassis> Function()? debugChassis;

  /// الاختبارات: كم تقدّمت ساعة مواعيد القرّاء الخلفيّة (الضوء والصانع والمعالج) — تعمل بساعة الجهاز لا بوقت الاختبار.
  @visibleForTesting
  static Duration debugTimeShift = Duration.zero;

  /// ضوء هواوي شرائح (٢١ ديسمبر — المالك: «حقل الضوء بالمتصل انحذف»): كان يُعرض بعد أن يُقرأ ضوء كلّ المتّصلين (٥٣٨ وحدة ≈
  /// ثلاث دقائق عبر VPN، وبعد صانع الوحدات كلّها) فتُفتح البدالة بلا ضوء. الآن الشريحة الأولى صغيرة فتظهر أوّل الصفوف بثوانٍ،
  /// وكلّ شريحةٍ تُعرض فور قراءتها.
  static const lightFirstSlice = 6;
  static const lightSlice = 15;

  /// «رتّب حسب» لقائمة المشتركين (المالك ٢١ ديسمبر: «زر ترتيب تصاعدي تنازلي»): الرقم ترتيبها الأصليّ، والضوء أوّل نقرةٍ
  /// الأضعف أوّلاً، والتحميل والرفع الأكبر أوّلاً. ما لا يقرؤه الجهاز لا يُعرض.
  static List<OrderField> onuSortFields({required bool light, required bool traffic}) => [
        OrderField('num', tl('الرقم'), OrderKind.number, natural: OrderDir.asc),
        OrderField('name', tl('الاسم'), OrderKind.text),
        if (light) OrderField('rx', tl('الضوء'), OrderKind.number, first: OrderDir.asc),
        if (traffic) ...[
          OrderField('down', tl('التحميل'), OrderKind.number),
          OrderField('up', tl('الرفع'), OrderKind.number),
        ],
      ];

  /// مفتاح حفظ «رتّب حسب» — واحدٌ لكلّ الأولتات.
  static const onuSortList = 'olt-onus';

  const VsolLivePanel({super.key, required this.device});
  final NetworkDevice device;

  @override
  State<VsolLivePanel> createState() => _VsolLivePanelState();
}

class _VsolLivePanelState extends State<VsolLivePanel>
    with WidgetsBindingObserver {
  VsolOltStats? _stats;
  String? _error;
  DateTime? _lastFetch;
  Timer? _timer;
  bool _loading = false;
  bool _monitoring = true;
  bool _foreground = true;
  int _gen = 0;

  VsolGponSnapshot? _gponDetails;
  DateTime? _gponDetailsAt;
  bool _gponDetailsLoading = false;

  /// المصنّع: من السجلّ قبل أيّ قراءة، ثمّ من هويّة الجهاز الحيّة.
  late OltProfile _profile = OltProfile.fromDevice(widget.device);

  /// تفاصيل EPON البطيئة (ماك الـONU والضوء والمعالج لـBDCOM، وأجهزة
  /// المشترك من جدول الجسر) — تُدمج فوق كلّ لقطةٍ جديدة.
  OltEponDetails _epon = const OltEponDetails();
  bool _eponLoading = false;

  bool _onlineOnly = false;
  String _query = '';

  /// «رتّب حسب» — null = ترتيبها الأصليّ (المنفذ ثمّ الرقم).
  OrderValue? _onuSort;
  final _onuScroll = ScrollController();

  /// اللقطة السابقة ولحظتُها — منهما يُحسب المعدّل.
  ///
  /// 🐛 بلاغ المستخدم ٢٠٢٦-١٠-٠١: «قيم الترفك مبالغ بيها ٣٧ كيكا».
  /// كانت البطاقة تعرض **المجموع التراكميّ** باسم «ترفك». وعلى هذا
  /// الجهاز عدّاداته ٣٢ بت تلتفّ عند ٤٫٢٩ جيجا، فالمجموع لم يكن
  /// مبالغاً فيه بل بلا معنى: موضعُ كلّ عدّادٍ في لفّته الحاليّة.
  /// والمعدّل من الفرق بين لقطتين يَسلم من ذلك — وهو المطلوب أصلاً.
  /// لقطتان سابقتان لا واحدة — واحدةٌ لكلّ إيقاع.
  ///
  /// ⚠️ الطبقة السريعة تنقل عدّادات المشتركين كما هي ولا تُجدّدها.
  /// فمقارنتها بلقطةٍ سريعةٍ أخرى تُعطي فرقاً صفريّاً لكلّ مشترك، ثمّ
  /// قفزةً حين تصل الطبقة الكاملة. فكلّ طبقةٍ تُقارَن بمثيلتها.
  VsolOltStats? _prevHot, _prevAll;
  DateTime? _prevHotAt, _prevAllAt;
  Map<String, VsolTraffic> _rates = const {};

  /// كم مسحةً خفيفةً مرّت منذ آخر مسحةٍ كاملة.
  ///
  /// الخفيفة تجلب العدّادين وحدهما (~١٠ث) والكاملة ستّة أعمدة (~٣١ث).
  /// فالترفك يتجدّد سريعاً، والبنية — حالة المشترك وظهور مشتركٍ جديد —
  /// تتجدّد كلّ خمس دورات.
  /// كلفة آخر دورةٍ خفيفة — أساس الإيقاع.
  Duration _lightCost = _minInterval;

  /// هل قرأنا البنية بأنفسنا في هذه الجلسة؟
  ///
  /// 🐛 بلاغ المستخدم ٢٠٢٦-١٠-٠١: «منافذ ومرور ما ظهر شي… أكو شي جاي
  /// يضرب على شي». كان الشرط `base == null` — والبذرة من المخزن تجعله
  /// غير فارغ، فلا تُطلَب مسحةٌ كاملة أصلاً. وبذرةٌ ناقصة (محفوظةٌ من
  /// لقطةٍ جزئيّة في تشغيلٍ سابق) تنتقل عبر الطبقة السريعة كما هي، ثمّ
  /// تُحفَظ في المخزن ثانيةً — حلقةٌ تُطعم نفسها ولا تُشفى إلّا بعد
  /// أربعٍ وعشرين دورة.
  ///
  /// **البذرة للعرض لا للبنية.** فأوّل جلبةٍ كاملةٌ دائماً.
  bool _haveStructure = false;

  /// وهل جلبنا الزينة — عناوين MAC والسرعات؟
  ///
  /// 🐛 بلاغ المستخدم ٢٠٢٦-١٠-٠١: «المشتركين مجاي يظهر الماك مالتهم».
  /// مسحة البنية تتخطّى عمود العناوين كي تصل في عشر ثوانٍ بدل أربعٍ
  /// وثلاثين، وكانت المسحة الكاملة تتأخّر أربعاً وعشرين دورة — فيبقى
  /// المشترك بلا عنوانٍ دقيقةً وأكثر.
  ///
  /// فترتيب الأولويّات: بنيةٌ ثمّ ترفك ثمّ عناوين. والعناوين تلحق بعد
  /// نبضتين لا بعد دورةٍ كاملة.
  bool _haveDetails = false;

  /// ترتيب الأولويّات بعد البنية: ترفك المنافذ، ثمّ ترفك المشتركين،
  /// ثمّ العناوين. فالتفاصيل تنتظر أربع نبضاتٍ لا نبضتين.
  static const _detailsAfter = 4;

  int _sinceFull = 0;
  int _sinceAll = 0;

  /// كلّ كم نبضةٍ نُجدّد عدّادات المشتركين، وكلّ كم نُعيد قراءة البنية.
  ///
  /// بنبضةٍ من ثلاث ثوانٍ: المشتركون كلّ ~٩ث، والبنية كلّ ~٧٢ث.
  static const _allEvery = 2;

  /// ⚠️ مسحة التفاصيل تُجمّد اللوحة ~١٩ ثانية، والعناوين والسرعات لا
  /// تتغيّر إلّا نادراً. فتُعاد كلّ خمس دقائق لا كلّ دقيقة.
  static const _fullEvery = 100;

  /// المسحة الكاملة تستغرق ~٢٫٢ ثانية على أولت فيه ٣٨ واجهة. فنبضةٌ
  /// أسرع من ذلك تُنتج طابوراً لا تحديثاً.
  static const _minInterval = Duration(seconds: 3);

  /// ⚠️ **الفاصل يتكيّف مع حجم الجهاز لا يُفرَض عليه.**
  ///
  /// 🐛 ٢٠٢٦-١٠-٠١ — أولتٌ ثانٍ فيه ٣٢٧ واجهة تستغرق مسحته ~٢٠ ثانية،
  /// فنبضةُ الاثنتي عشرة تَجِد الجلب السابق جارياً فتُلغى (`_loading`).
  /// النتيجة جلبٌ متّصل بلا انقطاع: شبكةٌ مشغولة دائماً، وبطّاريّةٌ
  /// تذوب، ولا تحديث أسرع — لأنّ الحدّ هو الجهاز لا المؤقّت.
  ///
  /// فنقيس ونُهلة: مرّةً ونصفاً من آخر مسحةٍ ناجحة، فيبقى للجهاز متنفَّس.
  Duration _interval = _minInterval;

  @override
  void initState() {
    super.initState();
    // ── بذرةٌ من المخزن ────────────────────────────────────────────
    //
    // ⚡ المسحة الكاملة على هذا الأولت ثلاثٌ وأربعون ثانية. وبلا بذرٍ
    // تُدفَع كاملةً في **كلّ** فتحةٍ للجهاز ولو أُغلق قبل ثوانٍ.
    //
    // (طلب المستخدم ٢٠٢٦-١٠-٠١: «أهمّ شي عندي سرعة الاستجابة وعرض
    // البيانات وتحديثها… وهلشي بجميع الأجهزة»)
    _stats = DeviceStatsCache.instance.seedFor<VsolOltStats>(widget.device.id);
    // ⚡ أو من «شبكة الألياف» إن قرأت هذا الأولت قبل لحظات (البنية والحالة، بلا عدّادات) — لا فتحةٌ فارغة بعد الرجوع منها.
    Duration? fiberAge;
    if (_stats == null) {
      final m = FiberMonitor.existing(widget.device.id);
      final at = m?.statsAt;
      if (m != null && !m.stale && m.stats != null && !m.stats!.isEmpty && at != null) {
        final age = DateTime.now().difference(at);
        if (age <= DeviceStatsCache.seedTtl) {
          _stats = m.stats;
          fiberAge = age;
        }
      }
    }
    // والمصنّع من البذرة إن عرفته هويّةٌ حيّة سابقة — فلا تنتظر جداوله القراءة الأولى.
    if (_stats?.profile.identified ?? false) _profile = _stats!.profile;
    // وعمرُها معها: رقمٌ عمره دقيقةٌ تحت شارة «مباشر» كذبة.
    final age = DeviceStatsCache.instance.ageOf(widget.device.id) ?? fiberAge;
    if (_stats != null && age != null) {
      _lastFetch = DateTime.now().subtract(age);
      // ⚡ والبذرة **لقطةٌ أولى** لا مجرّد صورةٍ تُعرَض: فأوّل دورةٍ
      // خفيفة (٧ث) تُنتج معدّلاً، بدل انتظار دورتين كاملتين.
      _prevHot = _prevAll = _stats;
      _prevHotAt = _prevAllAt = _lastFetch;
    }
    WidgetsBinding.instance.addObserver(this);
    _fetch();
    _arm();
    unawaited(_loadBackups());
    unawaited(OrderPrefs.loadTri(OrderPrefs.listKey(VsolLivePanel.onuSortList),
            VsolLivePanel.onuSortFields(light: true, traffic: true))
        .then((v) {
      if (mounted && v != null && _onuSort == null) setState(() => _onuSort = v);
    }));
  }

  @override
  void didUpdateWidget(VsolLivePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // عُدّل الجهاز (براند/طراز/سجلّ OLT) من شاشة التعديل — أعِد حساب الملف
    // فورَ ما يُعيد الأب البناء، فلا يبقى الطراز/المصنّع على القيمة القديمة
    // حتى إعادة فتح الصفحة. الاسم يُقرأ من widget.device مباشرةً فيتحدّث وحده.
    if (oldWidget.device.brand != widget.device.brand ||
        oldWidget.device.model != widget.device.model) {
      final p = OltProfile.fromDevice(widget.device);
      // لا تدُس هويّةً حيّةً مؤكّدة من SNMP بتخمينٍ من السجلّ.
      if (!(_profile.identified) || p.identified) {
        setState(() => _profile = p);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _onuScroll.dispose();
    _gen++;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    if (fg == _foreground) return;
    _foreground = fg;
    if (fg) {
      _fetch();
      _arm();
    } else {
      _timer?.cancel();
    }
  }

  void _arm() {
    _timer?.cancel();
    if (!_monitoring || !_foreground) return;
    // ⚡ ما دمنا بلا معدّلٍ بعد، فالنبضة التالية **فوريّة**: المعدّل
    // يحتاج قراءةً ثانية، وكلّ انتظارٍ هنا يُضاف إلى زمن ظهور أوّل
    // رقم. والقراءة السريعة ثانيةٌ واحدة.
    // ⚠️ إلّا على أولتٍ يُحدّث عدّاداته دوريّاً (HSGQ كلّ ~٣١ث): القراءة الثانية الفوريّة تُرجع القيمة نفسها، فـ«فوريّة»
    // حتى يظهر معدّلٌ كانت تُصبح سيلاً متّصلاً من الطلبات نصف دقيقة.
    final gap = _rates.isEmpty && _stats != null && !_loading && _error == null && _profile.countersRefresh == null
        ? Duration.zero
        : _interval;
    // Await the read before rearming, including while the first rate is pending.
    _timer = Timer(gap, () async {
      await _fetch();
      if (mounted) _arm();
    });
  }

  Future<void> _fetch() async {
    if (_loading) return;
    final d = widget.device;
    final gen = ++_gen;
    final clock = Stopwatch()..start();
    if (mounted) setState(() => _loading = true);
    // حال البدالة من سطر الأوامر لا تنتظر SNMP: إنذار الكهرباء يفيد ولو تعطّلت القراءة (يحدّ نفسه بخمس دقائق).
    unawaited(_refreshHuaweiCli());

    try {
      final creds = await NetworkDevicesApi.getCredentials(d.id);
      if (!mounted || gen != _gen) return;
      // HSGQ ببرمجيّةٍ قديمة: قائمة الـONU من صفحته بحسابها المحفوظ (web_user/web_pass) — [HsgqWeb].
      HsgqWeb.registerFrom(d.ip, creds);
      // الـcommunity تُحفَظ تحت `community`، ويُقبل `pass` لجهاز snmp أدخلها في حقل كلمة المرور قبل الحقل المخصّص —
      // لا كلمة سرّ SSH (NetworkDevicesApi.snmpCommunityOf).
      final community = NetworkDevicesApi.snmpCommunityOf(creds, d.protocol);
      if (community.isEmpty) {
        setState(() {
          _loading = false;
          _error = tl('أدخل الـcommunity من إعدادات الجهاز');
        });
        DeviceReadHealth.instance.failed(widget.device.id, _error!);
        return;
      }

      // ── ثلاث طبقاتٍ بحسب ما يُنظَر إليه ───────────────────────
      //
      // ⚡ الوكيل يعالج ~١٠٠ قيمةً في الثانية، فالتحديث الكامل لكلّ
      // الـ٣٢٥ واجهةً يكلّف ستّ ثوانٍ مهما فعلنا. والبطاقة ومنافذ PON
      // أربعٌ وعشرون واجهةً فقط — ثانيةٌ واحدة.
      //
      //   سريعة (كلّ نبضة)  : منافذ PON والصعود    ~١٫١ث
      //   كاملة العدّادات    : + الثلاثمئة مشترك    ~٦ث
      //   بنية (نادرة)      : أسماء وحالة وعناوين  ~٢١ث
      //
      // (بلاغ المستخدم ٢٠٢٦-١٠-٠١: «الترفك ما يتحدّث، يعني مو لحظي»)
      final base = _stats;
      final wantFull = base == null ||
          !_haveStructure ||
          (!_haveDetails && _sinceFull >= _detailsAfter) ||
          _sinceFull >= _fullEvery;
      final structureOnly = !_haveStructure;
      final wantAll = wantFull || _sinceAll >= _allEvery;
      VsolLivePanel.debugOnFetch?.call(wantFull ? 'full' : (wantAll ? 'all' : 'hot'));
      // ⚡ أوّل مسحةٍ **بنيةٌ فقط** (‏٦ث): أسماءٌ وحالة، بلا عدّادات
      // ولا عناوين. العدّادات تأتي من الطبقة السريعة بعدها بثانية،
      // والعناوين والسرعات في المسحة الكاملة الدوريّة.
      // ⚡ أسماء الواجهات المحفوظة ⇒ المسحة تقرأ الحالة (والعدّادات) بلا عمود الأسماء — نصف مسحة البنية على أولتٍ كبير.
      final knownNames = wantFull ? await OltNameCache.get(d.id) : null;
      if (!mounted || gen != _gen) return;
      var s = wantFull
          ? await VsolOltApi.fetchStats(
              host: d.ip,
              port: d.apiPort ?? 161,
              community: community,
              structureOnly: structureOnly,
              knownNames: knownNames,
              // العدّادات من الطبقتين الخفيفتين — أرخص وأحدث.
              withCounters: structureOnly,
              withGponDetails: false,
              profile: _profile,
              onPartialReady: (partial) {
                if (!mounted || gen != _gen) return;
                // ⚡ المسحة تبعث لقطتين: الهويّة (اسمٌ ورفع، صفر واجهات)
                // بعد ثانية، ثمّ الأسماء والحالة (‏٨ منافذ و٣٠١ مشترك)
                // بعد عشر. والعدّادات تأخذ إحدى عشرة أخرى.
                //
                // 🐛 بلاغ المستخدم ٢٠٢٦-١٠-٠١: «هيج صافن». كان الشرط
                // `_stats == null` فتملؤه لقطة الهويّة الفارغة، ثمّ
                // تُرفَض الغنيّة بعدها — فتبقى اللوحة «٠/٠» إحدى
                // وعشرين ثانيةً كاملة بلا سبب.
                //
                // والقاعدة الصحيحة: **لا نُفقر المعروض**. نقبل الأغنى
                // أيّاً كان ترتيبها — وهذا أيضاً يمنع لقطة الهويّة في
                // مسحةٍ دوريّةٍ لاحقة من محو لوحةٍ مكتملة.
                if (partial.profile.identified) _profile = partial.profile;
                if (!VsolOltStats.richer(_stats, partial)) return;
                setState(() => _stats = _withDetails(partial));
                // ⚠️ ولا نتّخذها عيّنةً أولى للمعدّل.
                //
                // 🐛 جرّبتُ ذلك فأعطى `0.0 Mbps`: اللقطة والنتيجة
                // الكاملة تحملان **القراءة نفسها** (العمودان يُمسحان
                // مرّةً ثمّ يُبَثّان مرّتين)، فالفرق بينهما صفرٌ
                // بالضرورة. العيّنة الثانية لا بدّ أن تكون قراءةً
                // جديدة.
              },
            )
          : wantAll
              ? await VsolOltApi.refreshCounters(
                  host: d.ip,
                  port: d.apiPort ?? 161,
                  community: community,
                  previous: base,
                )
              : await VsolOltApi.refreshHotCounters(
                  host: d.ip,
                  port: d.apiPort ?? 161,
                  community: community,
                  previous: base,
                );
      if (!mounted || gen != _gen) return;
      if (s.profile.identified) _profile = s.profile;
      s = _withDetails(s);
      final cost = clock.elapsed;
      final at = DateTime.now();
      // كلّ طبقةٍ تُقارَن بلقطتها، والنتيجة تُدمَج فوق السابقة: فصفوف
      // المشتركين تُبقي آخر معدّلٍ معروفٍ لها بدل أن تُصفَّر كلّ نبضة.
      // ⚠️ لقطةٌ بلا عدّادات ليست عيّنة. مسحة البنية تُرجع أصفاراً،
      // والطرح منها يُنتج العدّاد كلّه منذ الإقلاع — قفزةٌ كاذبة.
      final ref = wantAll ? _prevAll : _prevHot;
      final refAt = wantAll ? _prevAllAt : _prevHotAt;
      final rates = Map<String, VsolTraffic>.from(_rates);
      // عدّاداتٌ لم يُحدّثها الجهاز بعد (HSGQ: كلّ ~٣١ث) ⇒ لا معدّل ولا تتقدّم المرجعيّة: يبقى آخر معدّلٍ صحيح، ويُحسب
      // التالي بين القيمتين المختلفتين بختميهما — لا صفرٌ ثمّ قفزةٌ بعشرة أضعاف.
      final frozen = ref != null && refAt != null && ref.hasCounters && s.hasCounters &&
          VsolTraffic.frozenBetween(_profile, ref, s, at.difference(refAt));
      if (ref != null && refAt != null && ref.hasCounters && s.hasCounters && !frozen) {
        final fresh = VsolTraffic.between(ref, s, at.difference(refAt));
        if (wantAll) {
          rates.addAll(fresh);
        } else {
          // 🐛 بلاغ المستخدم ٢٠٢٦-١٠-٠١: «المشتركون يظهر ترفك ويصير
          // صفر بسرعة، أمّا البونات طبيعي».
          //
          // ⚠️ الطبقة السريعة تنقل عدّادات المشتركين **كما هي**، فالفرق
          // عليها صفرٌ بالضرورة. وكنتُ أدمج ما تُرجعه كلَّه، فتمحو
          // أصفارُ المشتركين معدّلاتِهم الصحيحة كلّ ثلاث ثوانٍ — ثمّ
          // تعود مع الطبقة الكاملة، فتومض.
          //
          // فلا نكتب إلّا مفاتيح ما جُدّد فعلاً.
          for (final p in s.ponPorts) {
            final v = fresh[p.label];
            if (v != null) rates[p.label] = v;
          }
          for (final u in s.uplinks) {
            final v = fresh[u.name];
            if (v != null) rates[u.name] = v;
          }
        }
        _samplePon(s, fresh, at);
      }
      setState(() {
        _loading = false;
        _error = null;
        // لقطةٌ فارغة لا تُعرَض ولا تُحفَظ: تُبقى القراءة السابقة.
        if (!s.isEmpty || _stats == null) _stats = s;
        // ⚠️ لا نحفظ لقطةً ناقصة: بذرةٌ بلا واجهات تُعرَض «٠/٠» في
        // الفتحة التالية، وهي أسوأ من غياب البذرة.
        if (!s.isEmpty) {
          DeviceStatsCache.instance.putRaw(widget.device.id, s);
        }
        if (wantFull && s.ifNames.isNotEmpty) unawaited(OltNameCache.put(widget.device.id, s.ifNames));
        // ولا نحفظها عيّنةً للمرّة القادمة كذلك.
        if (s.hasCounters && !frozen) {
          _prevHot = s;
          _prevHotAt = at;
          if (wantAll) {
            _prevAll = s;
            _prevAllAt = at;
          }
        }
        _rates = rates;
        // ولا نُعلن «عندنا بنية» على نتيجةٍ فارغة.
        if (wantFull && !s.isEmpty) {
          _haveStructure = true;
          // هواوي: قارئه لا يعرف «البنية وحدها» — أوّل مسحةٍ تحمل الأرقام التسلسليّة والأسماء وأسباب السقوط كاملة. وكانت «مسحة
          // التفاصيل» بعد أربع نبضات تعيدها كلّها (~٦٥ث على ٨٩٤ مشتركاً عبر VPN) فوق قارئ الضوء — ٢٠ ديسمبر «قراءةٌ ناقصة».
          if (!structureOnly || _profile.readsHuaweiTables) _haveDetails = true;
        }
        _sinceFull = wantFull ? 0 : _sinceFull + 1;
        _sinceAll = wantAll ? 0 : _sinceAll + 1;
        _lastFetch = at;
        // ⚠️ **الإيقاع من الدورة الخفيفة لا من الكاملة.**
        //
        // 🐛 بلاغ المستخدم ٢٠٢٦-١٠-٠١: «الترفك ما يتحدّث، يعني مو
        // لحظي». والسبب أنّي كنتُ أُسعّر الفاصل بكلفة **آخر** دورة؛
        // فبعد كلّ مسحةٍ كاملة (٤٣ث) يصير الفاصل ٦٤ ثانيةً فيتجمّد
        // العرض دقيقةً كاملة.
        //
        // والكاملة حدثٌ دوريّ نادر لا يصحّ أن يُملي إيقاع الشاشة،
        // فنُسعّر بالخفيفة وحدها — وهي التي تجلب الترفك أصلاً.
        // الإيقاع من الطبقة السريعة وحدها — وهي النبضة الفعليّة.
        if (!wantFull && !wantAll) _lightCost = cost;
        final paced = _lightCost * 1.5;
        _interval = paced > _minInterval ? paced : _minInterval;
      });
      // لقطةٌ فارغة ليست قراءةً ناجحة (أولتٌ ردّ بلا واجهات).
      if (!s.isEmpty) DeviceReadHealth.instance.ok(widget.device.id);
      unawaited(_refreshGponDetails(community));
      unawaited(_refreshEponDetails(community));
      unawaited(_refreshHuaweiCli());
    } on VsolException catch (e) {
      if (!mounted || gen != _gen) return;
      DeviceReadHealth.instance.failed(widget.device.id, e.message);
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted || gen != _gen) return;
      DeviceReadHealth.instance.failed(widget.device.id, tl('تعذّرت القراءة: {0}', [e]));
      setState(() {
        _loading = false;
        _error = tl('تعذّرت القراءة: {0}', [e]);
      });
    }
  }

  /// رسم الحاسبة: مجموع منافذ PON العاملة في كلّ قراءة — والتنزيل ما يُرسله الأولت (انظر [_flow]).
  /// منفذٌ واحدٌ مجهول المعدّل ⇒ لا عيّنة: جمعُ بعضها يرسم هبوطاً لم يحدث.
  final List<({DateTime at, int down, int up})> _history = [];
  static const int _maxHistory = 60;

  void _samplePon(VsolOltStats s, Map<String, VsolTraffic> fresh, DateTime at) {
    var down = 0.0, up = 0.0, any = false;
    for (final p in s.ponPorts) {
      if (!p.up) continue;
      final t = fresh[p.label];
      if (t == null || !t.known) return;
      down += t.txBps!;
      up += t.rxBps!;
      any = true;
    }
    if (!any) return;
    _history.add((at: at, down: down.round(), up: up.round()));
    if (_history.length > _maxHistory) _history.removeAt(0);
  }

  VsolOltStats _withDetails(VsolOltStats stats) {
    final details = _gponDetails;
    final at = _gponDetailsAt;
    final g = details == null || at == null
        ? stats
        : stats.withGponDetails(details, at);
    return g.withEponDetails(_epon);
  }

  Future<void> _refreshGponDetails(String community) async {
    // ⚠️ جدول VSOL ‏(`37950`) لـVSOL وحدها — لا يُسأل عنه BDCOM GPON.
    if (_gponDetailsLoading ||
        !_foreground ||
        !_profile.readsVsolTables ||
        !(_stats?.onus.any((o) => o.technology == VsolPonTechnology.gpon) ??
            false)) {
      return;
    }
    final age = _gponDetailsAt;
    final interval = _gponDetails?.macsComplete == true
        ? const Duration(minutes: 5)
        : const Duration(seconds: 30);
    if (age != null && DateTime.now().difference(age) < interval) return;
    setState(() => _gponDetailsLoading = true);
    final d = widget.device;
    try {
      final details = await VsolGponDetails.fetch(
        SnmpV2c(host: d.ip, port: d.apiPort ?? 161, community: community),
        isCancelled: () => !mounted || !_foreground,
      );
      if (!mounted) return;
      setState(() {
        _gponDetails = details;
        _gponDetailsAt = DateTime.now();
        // Counter polling may have finished while the MAC table was loading.
        // Enrich the latest sample, never restore the one we started with.
        if (_stats != null) {
          _stats = _withDetails(_stats!);
          DeviceStatsCache.instance.putRaw(d.id, _stats!);
        }
      });
    } finally {
      if (mounted) setState(() => _gponDetailsLoading = false);
    }
  }

  // ── EPON: كلّ قارئٍ على إيقاعه ────────────────────────────────────
  //
  // ⚡ لا شيء منها في النبضة: ماك الـONU لا يتغيّر إلّا باستبدال الوحدة
  // (كلّ ٥ دقائق أو حين تظهر ONU جديدة)، والضوء كلّ دقيقة للمتّصلين،
  // والمعالج كلّ ٣٠ث، وجدول الجسر كلّ ٥ دقائق (دقيقةٌ إن جاء ناقصاً).
  static const _macsEvery = Duration(minutes: 5);
  static const _readingsEvery = Duration(seconds: 60);
  static const _chassisEvery = Duration(seconds: 30);
  static const _fdbEvery = Duration(minutes: 5);
  static const _fdbRetry = Duration(seconds: 60);

  /// جهازٌ لا يكشف جدول الجسر: لا نُعيد السؤال قبل نصف ساعة.
  static const _fdbUnsupportedRetry = Duration(minutes: 30);

  bool _due(DateTime? at, Duration every) =>
      at == null || DateTime.now().add(VsolLivePanel.debugTimeShift).difference(at) >= every;

  /// كم استغرقت آخر قراءةٍ للضوء.
  Duration? _readingsCost;

  /// هواوي: الأجهزة خلف كلّ ONT من سطر الأوامر تُقرأ الآن.
  bool _macsLoading = false;
  static const _macsCliEvery = Duration(minutes: 5);

  /// الأجهزة خلف كلّ ONT من سطر الأوامر (هواوي، ٢١ ديسمبر — المالك: «الأجهزة خلف التحويلة… ممكن»): كلّ ٥ دقائق واللوحة مفتوحة، ما دام
  /// سطر الأوامر يعمل، بجلسةٍ واحدة لمنافذ المتّصلين — يتشاركها «شبكة الألياف» ([HuaweiMacCache]).
  Future<void> _refreshHuaweiMacs() async {
    if (!_profile.readsHuaweiTables || _macsLoading || !_foreground) return;
    final st = _stats;
    if (st == null || !_due(_epon.fdbAt, _macsCliEvery)) return;
    final id = widget.device.id;
    final hold = _cliHold[id];
    if (hold != null && DateTime.now().isBefore(hold.until)) return;
    final ports = <int, Set<int>>{};
    for (final o in st.onus) {
      if (o.online) ports.putIfAbsent(o.slot, () => <int>{}).add(o.ponPort);
    }
    if (ports.isEmpty) return;
    _macsLoading = true;
    try {
      final creds = await NetworkDevicesApi.getCredentials(id);
      final target = HuaweiCliTarget.fromCredentials(widget.device.ip, creds,
          protocol: widget.device.protocol, sshPort: widget.device.apiPort);
      if (target == null || !mounted) return;
      if (mounted) setState(() {});
      final scan = await HuaweiMacCache.get(id, target, ports: ports, maxAge: _macsCliEvery);
      if (!mounted) return;
      setState(() {
        _epon = _epon.copyWith(fdb: scan.fdb, fdbAt: scan.readAt);
        if (_stats != null) _stats = _withDetails(_stats!);
      });
    } catch (_) {
      // اختياريّ — يُعاد بالدورة التالية.
    } finally {
      _macsLoading = false;
      if (mounted) setState(() {});
    }
  }

  /// وحدات هواوي سُئل صانعها في آخر جولة: ما لم يُجب منها لا يُعاد سؤاله كلّ ٤٥ث (كان سؤال صانع ٨٩٤ وحدة — ١١٢ طلباً — يسبق
  /// الضوء في دورته كلّما بقيت وحدةٌ بلا صانع). الجديدة حقّاً تُسأل، والكلّ يُعاد كلّ [_macsEvery].
  Set<int> _identityAsked = const {};

  Duration get _readingsGap =>
      VsolLivePanel.readingsGap(huawei: _profile.readsHuaweiTables, lastCost: _readingsCost, every: _readingsEvery);

  /// المتّصلة بترتيب العرض: ما يطابق البحث بترتيب «رتّب حسب» أوّلاً ثمّ البقيّة — فأعلى القائمة يُقرأ ضوؤه أوّلاً.
  List<int> _lightOrder(List<VsolOnu> onus) {
    final first = [
      for (final (_, o) in _sorted([for (final (i, o) in onus.indexed) if (_match(o)) (i, o)]))
        if (o.online) o.ifIndex,
    ];
    final seen = first.toSet();
    return [...first, for (final o in onus) if (o.online && !seen.contains(o.ifIndex)) o.ifIndex];
  }

  /// ضوء [online] شرائح ([VsolLivePanel.lightFirstSlice] ثمّ [VsolLivePanel.lightSlice]) و[onSlice] بما قُرئ حتى الآن بعد كلّ
  /// شريحة. يقف بين الشرائح حين [cancelled].
  Future<Map<int, BdcomOnuReading>> _readingsInSlices(OltGetTables getTables, SnmpV2c snmp, List<int> online,
      bool Function() cancelled, void Function(Map<int, BdcomOnuReading> soFar) onSlice) async {
    final out = <int, BdcomOnuReading>{};
    final fake = VsolLivePanel.debugReadings;
    var start = 0;
    while (start < online.length && !cancelled()) {
      final size = start == 0 ? VsolLivePanel.lightFirstSlice : VsolLivePanel.lightSlice;
      final slice = online.sublist(start, math.min(start + size, online.length));
      start += slice.length;
      out.addAll(fake != null ? await fake(slice) : await getTables.readings(snmp.get, slice, isCancelled: cancelled));
      onSlice(out);
    }
    return out;
  }

  /// هل يقرأ الجهاز ضوء هذه الوحدة: جداول GET (هواوي · HSGQ · C-Data · NSCRTV) لكلّها، وBDCOM لـEPON وحدها.
  bool _lightFor(VsolOnu o) =>
      OltGetTables.of(_profile) != null || (_profile.readsBdcomEponTables && o.technology == VsolPonTechnology.epon);

  List<OrderField> get _onuSortFields => VsolLivePanel.onuSortFields(
      light: _stats?.onus.any((o) => o.reading?.rxDbm != null || _lightFor(o)) ?? false,
      traffic: _profile.hasOnuCounters);

  /// القائمة بـ«رتّب حسب» — أو كما هي. الرقم بجانب الصفّ موضعه الأصليّ دائماً.
  List<(int, VsolOnu)> _sorted(List<(int, VsolOnu)> shown) {
    final v = _onuSort;
    if (v == null) return shown;
    return sortList<(int, VsolOnu)>(shown, v, _onuSortFields, (e, key) => _onuSortValue(e.$1, e.$2, key));
  }

  /// قيمة الصفّ للترتيب — المفصول بلا ضوءٍ ولا ترفك (آخراً بالاتّجاهين)، والاسم الفارغ آخراً.
  Object? _onuSortValue(int position, VsolOnu o, String key) => switch (key) {
        'num' => position,
        'name' => (o.name?.trim().isEmpty ?? true) ? null : o.name,
        'rx' => o.online ? o.reading?.rxDbm : null,
        'down' => o.online ? _rates[o.label]?.txBps : null,
        'up' => o.online ? _rates[o.label]?.rxBps : null,
        _ => null,
      };

  void _pickOnuSort(String key) {
    if (_onuScroll.hasClients) _onuScroll.jumpTo(0);
    setState(() => _onuSort = pickTri(VsolLivePanel.onuSortList, _onuSort, _onuSortFields, key));
  }

  /// متّصلةٌ لم يصل ضوؤها: أثناء أوّل جولة «يُقرأ…» وبعدها «لم تُجب» — الحقل لا يختفي.
  Widget _lightWaitLine() => Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          _epon.readingsAt == null ? tl('الضوء: يُقرأ…') : tl('الضوء: لم تُجب الوحدة — يُعاد بالقراءة التالية'),
          style: AppType.micro(color: AppColors.textLow),
        ),
      );

  Future<void> _refreshEponDetails(String community) async {
    final st = _stats;
    if (_eponLoading || !_foreground || st == null) return;
    // HSGQ · C-Data: ماك الـONU يأتي مع البنية؛ هنا الصانع/الطراز والضوء والمعالج — بالـGET ([OltGetTables]).
    final getTables = OltGetTables.of(_profile);
    // جدول المصنّع يعرف كلّ ONU فيه أيّاً كانت تقنيتها (هواوي GPON)؛ وVSOL/BDCOM: ‏EPON وحدها كما كانت.
    final epon = [
      for (final o in st.onus)
        if (o.technology == VsolPonTechnology.epon || getTables != null) o,
    ];
    final bdcom = _profile.readsBdcomEponTables;
    final tables = bdcom || getTables != null;
    // جدول الجسر قياسيّ: BDCOM (مثبت) وVSOL EPON (ما يربطه الجدول بـONU
    // بعينها وحده — وإلّا فلا شيء). وHSGQ بلا جدول جسرٍ أصلاً.
    if (epon.isEmpty || _profile.vendor == OltVendor.unknown) return;
    final known = {for (final o in epon) o.ifIndex};
    final onlineNow = {for (final o in epon) if (o.online) o.ifIndex};
    // ONU ظهرت للتوّ ⇒ ماكها (BDCOM) أو صانعها (HSGQ — المتّصلة وحدها: ما لم يُسجَّل قطّ بلا صانعٍ فلا يُعاد سؤاله).
    final newOnus = tables &&
        (getTables != null
            ? onlineNow.any((i) =>
                !_epon.identities.containsKey(i) && (!_profile.readsHuaweiTables || !_identityAsked.contains(i)))
            : known.any((i) => !_epon.onuMacs.containsKey(i))) &&
        _due(_epon.macsAt, const Duration(seconds: 45));
    final wantMacs = tables && (newOnus || _due(_epon.macsAt, _macsEvery));
    final wantReadings = tables && _due(_epon.readingsAt, _readingsGap);
    final wantChassis = tables && _due(_epon.chassisAt, _chassisEvery);
    final fdbEvery = !_epon.fdb.supported && _epon.fdbAt != null
        ? _fdbUnsupportedRetry
        : (_epon.fdb.complete ? _fdbEvery : _fdbRetry);
    var wantFdb = _profile.readsBridgeFdb && _due(_epon.fdbAt, fdbEvery);
    if (!wantMacs && !wantReadings && !wantChassis && !wantFdb) return;
    // ⚡ **قارئٌ ثقيلٌ واحدٌ في كلّ دورة** (والمعالج الرخيص معه): وكيل SNMP
    // يعالج ~١٠٠ قيمةً في الثانية، فثلاثة قرّاءٍ معاً يُبطئون نبضة الترفك
    // التي يراها المشغّل. والدورة تتكرّر بعد كلّ نبضة (~٣ث)، فيلحق الباقي.
    // الترتيب: ماك الـONU، ثمّ الضوء، ثمّ أجهزة المشترك.
    var wantReadingsNow = wantReadings;
    var wantMacsNow = wantMacs;
    // هواوي: أوّل ضوءٍ قبل الصانع — الضوء ما ينظر إليه الوكيل، والصانع من الرقم التسلسليّ أصلاً (الطراز وحده يزيد).
    final huawei = getTables != null && _profile.readsHuaweiTables;
    if (huawei && wantReadings && _epon.readingsAt == null) {
      wantMacsNow = false;
      wantFdb = false;
    } else if (wantMacsNow) {
      wantReadingsNow = false;
      wantFdb = false;
    } else if (wantReadingsNow) {
      wantFdb = false;
    }

    setState(() => _eponLoading = true);
    final d = widget.device;
    // قارئٌ في الخلفيّة: على هواوي («بالدور») ينتظر نبضة اللوحة (الحالة والترفك) ولا يتناوب معها طلباً بطلب.
    final snmp = SnmpV2c(host: d.ip, port: d.apiPort ?? 161, community: community, background: true);
    bool cancelled() => !mounted || !_foreground;
    try {
      var next = _epon;
      if (wantChassis) {
        try {
          final fakeChassis = VsolLivePanel.debugChassis;
          final c = fakeChassis != null
              ? await fakeChassis()
              : (getTables != null ? await getTables.chassis(snmp.get) : await BdcomEpon.chassis(snmp));
          next = next.copyWith(chassis: c, chassisAt: DateTime.now());
        } catch (_) {
          // المعالج والحرارة اختياريّان: تعذّرُهما لا يُسقط الضوء والصانع بعدهما في الدورة نفسها (يُعادان بالدورة التالية).
        }
      }
      if (wantMacsNow && !cancelled()) {
        if (getTables != null) {
          final fakeIds = VsolLivePanel.debugIdentities;
          final ids = huawei && fakeIds != null
              ? await fakeIds(known.toList()..sort())
              : await getTables.identities(snmp.get, known, isCancelled: cancelled);
          if (huawei) _identityAsked = known;
          next = next.copyWith(identities: {...next.identities, ...ids}, macsAt: DateTime.now());
        } else {
          final macs = await BdcomEpon.onuMacs(snmp, known, isCancelled: cancelled);
          final online = [for (final o in epon) if (o.online) o.ifIndex];
          final ids = await BdcomEpon.identities(snmp, online, isCancelled: cancelled);
          // لا نمسح ما عرفناه بفراغ: دفعةٌ لم تُجب لا تمحو ماكاً قرأناه قبل دقائق.
          next = next.copyWith(
            onuMacs: {...next.onuMacs, ...macs},
            identities: {...next.identities, ...ids},
            macsAt: DateTime.now(),
          );
        }
      }
      if (wantReadingsNow && !cancelled()) {
        final took = Stopwatch()..start();
        final Map<int, BdcomOnuReading> r;
        if (huawei) {
          // بترتيب العرض: أعلى القائمة (بالبحث و«رتّب حسب») أوّلاً، وكلّ شريحةٍ تُعرض فور قراءتها فوق آخر ضوءٍ معروف.
          final base = next;
          r = await _readingsInSlices(getTables, snmp, _lightOrder(epon), cancelled, (soFar) {
            if (!mounted) return;
            setState(() {
              _epon = base.copyWith(readings: {..._epon.readings, ...soFar});
              if (_stats != null) _stats = _withDetails(_stats!);
            });
          });
        } else {
          final online = [for (final o in epon) if (o.online) o.ifIndex];
          r = getTables != null
              ? await getTables.readings(snmp.get, online, isCancelled: cancelled)
              : await BdcomEpon.readings(snmp, online, isCancelled: cancelled);
        }
        _readingsCost = took.elapsed;
        // جولة هواوي قُطعت (أُغلقت اللوحة أو غابت) لا تُعلن «قُرئ الضوء»: ما قُرئ منها يبقى، والجولة تُعاد كاملةً.
        next = huawei && cancelled()
            ? next.copyWith(readings: {...next.readings, ...r})
            : next.copyWith(readings: r, readingsAt: DateTime.now());
      }
      if (wantFdb && !cancelled()) {
        final f = await BridgeFdb.fetch(snmp, targets: known, isCancelled: cancelled);
        // مسحٌ ناقص لا يمحو آخر لقطةٍ كاملة: نُبقي الكاملة ونعيد بعد دقيقة.
        final keep = !f.complete && _epon.fdb.complete && f.supported;
        next = keep
            ? next.copyWith(fdbAt: _epon.fdbAt)
            : next.copyWith(fdb: f, fdbAt: DateTime.now());
      }
      if (!mounted) return;
      setState(() {
        _epon = next;
        if (_stats != null) {
          _stats = _withDetails(_stats!);
          DeviceStatsCache.instance.putRaw(d.id, _stats!);
        }
      });
    } catch (_) {
      // تفاصيل اختياريّة — اللوحة الأساسيّة تبقى صحيحة بدونها.
    } finally {
      if (mounted) setState(() => _eponLoading = false);
    }
  }

  void _refreshManually() {
    _gponDetailsAt = null;
    _epon = OltEponDetails(
      onuMacs: _epon.onuMacs,
      identities: _epon.identities,
      fdb: _epon.fdb,
    );
    _sinceFull = _fullEvery;
    _fetch();
  }

  // ══════════════════════════════════════════════════════════
  // البناء
  // ══════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    final s = _stats;
    if (s == null && _error == null) {
      return Container(
        padding: const EdgeInsets.all(Sp.md),
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.border),
        )),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
                strokeWidth: 2, color: AppColors.brand),
          ),
          const SizedBox(width: 10),
          Text(tl('جارٍ قراءة الـOLT…'),
              style: AppType.body(color: AppColors.textMid)),
        ]),
      );
    }

    if (s != null && DesktopScope.of(context)) return _deskBuild(s);

    return Column(children: [
      Container(
        decoration: Look.decor(BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(R.lg),
          border: Border.all(color: AppColors.border),
        )),
        child: Column(children: [
          _header(),
          if (_error != null) _errorBox(),
          if (s != null) ...[
            RepaintBoundary(child: _banner(s)),
            RepaintBoundary(child: _metrics(s)),
            if (s.chassis != null && !s.chassis!.isEmpty) _chassis(s.chassis!),
            const SizedBox(height: Sp.md),
          ],
        ]),
      ),
      if (s != null) ..._sections(s),
    ]);
  }

  Widget _header({EdgeInsetsGeometry padding = const EdgeInsets.all(Sp.md)}) => Padding(
        padding: padding,
        child: Row(children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: AppColors.brandSoftBg,
              borderRadius: BorderRadius.circular(R.sm),
            ),
            child: Icon(LucideIcons.activity300, size: 16, color: AppColors.brand),
          ),
          const SizedBox(width: 10),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tl('مراقبة حيّة (OLT · SNMP)'), style: AppType.bodyBold()),
              const SizedBox(height: 2),
              // سطر الحال يصغر قليلاً حين يضيق عنه الرأس (هاتف 320 بخطٍّ مكبَّر — يتقاسم العرض مع زرَّي التحديث والإيقاف) بدل أن يفيض.
              FittedBox(
                key: const ValueKey('live-status-line'),
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (_monitoring) ...[
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                        color: AppColors.success, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 4),
                ],
                Text(
                  _monitoring ? tl('مباشر · كل {0}s', [_interval.inSeconds]) : tl('متوقّف'),
                  style: TextStyle(
                      fontSize: 10.5, height: 1.3, color: AppColors.textMid),
                ),
                if (_lastFetch != null) ...[
                  Text(' • ',
                      style: TextStyle(
                          fontSize: 10.5,
                          height: 1.3,
                          color: AppColors.textLow)),
                  Text(tl('آخر: {0}', [_clock(_lastFetch!)]),
                      style: TextStyle(
                          fontSize: 10.5,
                          height: 1.3,
                          color: AppColors.textLow)),
                ],
              ]),
              ),
            ]),
          ),
          IconButton(
            icon: const Icon(LucideIcons.refreshCw300, size: 16),
            onPressed: _loading ? null : _refreshManually,
            tooltip: tl('تحديث الآن'),
            color: AppColors.brand,
            visualDensity: VisualDensity.compact,
          ),
          IconButton(
            icon: Icon(_monitoring ? LucideIcons.pause300 : LucideIcons.play300,
                size: 16),
            onPressed: () {
              setState(() => _monitoring = !_monitoring);
              _arm();
              if (_monitoring) _fetch();
            },
            tooltip: _monitoring ? tl('إيقاف') : tl('استئناف'),
            color: AppColors.textMid,
            visualDensity: VisualDensity.compact,
          ),
        ]),
      );

  Widget _errorBox({EdgeInsetsGeometry margin = const EdgeInsets.fromLTRB(Sp.md, 0, Sp.md, Sp.md)}) => Container(
        margin: margin,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.dangerSoftBg,
          borderRadius: BorderRadius.circular(R.sm),
          border: Border.all(color: AppColors.dangerSoftBorder),
        ),
        child: Row(children: [
          Icon(LucideIcons.triangleAlert300, size: 14, color: AppColors.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(_error!, style: AppType.micro(color: AppColors.error)),
          ),
        ]),
      );

  Widget _banner(VsolOltStats s) => Container(
        margin: const EdgeInsets.fromLTRB(Sp.md, Sp.md, Sp.md, 8),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AppColors.brandSoftBg,
          borderRadius: BorderRadius.circular(R.sm),
        ),
        child: Row(children: [
          Icon(LucideIcons.server300, size: 18, color: AppColors.brand),
          const SizedBox(width: 8),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                s.sysName?.isNotEmpty == true ? s.sysName! : widget.device.name,
                style: TextStyle(
                    fontSize: 11,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textHi),
                overflow: TextOverflow.ellipsis,
              ),
              Text(s.sysDescr ?? _profile.label,
                  style: AppType.micro(color: AppColors.textMid),
                  overflow: TextOverflow.ellipsis),
            ]),
          ),
          if (s.uptime != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.brandSoftBg,
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(LucideIcons.clock300, size: 9, color: AppColors.brand),
                const SizedBox(width: 3),
                Text(_uptime(s.uptime!),
                    style: AppType.microBold(color: AppColors.brand)),
              ]),
            ),
        ]),
      );

  Widget _metrics(VsolOltStats s) {
    final flow = _ponFlow(s);
    return Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.md),
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
                child: _tile(
              LucideIcons.users300,
              tl('المشتركون'),
              '${s.onusOnline}',
              '/${s.onusTotal}',
              s.onusOnline > 0 ? AppColors.success : AppColors.textLow,
            )),
            const SizedBox(width: 8),
            Expanded(
                child: _tile(
              LucideIcons.splitSquareVertical300,
              tl('منافذ PON'),
              '${s.ponUp}',
              '/${s.ponPorts.length}',
              AppColors.brand,
            )),
            const SizedBox(width: 8),
            Expanded(
                child: _tile(
              LucideIcons.arrowUpDown300,
              // ⚠️ من منافذ PON لا من جمع المشتركين: ما يمرّ على ONU
              // يمرّ على منفذه، فجمعهما يعدّ البايت مرّتين.
              tl('مرور PON'),
              flow.value,
              // «(جزئيّ)» بحجم الوحدة بجانب الرقم لا بحجمه — بحجم الرقم كانت تقصّه بكلّ الهواتف («1.2 G…» حتى على 480).
              flow.note,
              AppColors.brand,
            )),
          ]),
        ),
      );
  }

  /// المعالج والحرارة والذاكرة (BDCOM) — ما قُرئ وحده. والذاكرة إجماليٌّ
  /// لا نسبة: used/free غير متوفّرين على هذه البرمجيّة.
  Widget _chassis(BdcomChassis c) {
    Widget chip(IconData icon, String text) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.surfaceSunken,
            borderRadius: BorderRadius.circular(R.sm),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 12, color: AppColors.textMid),
            const SizedBox(width: 4),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(text, style: AppType.microBold(color: AppColors.textHi)),
            ),
          ]),
        );
    final chips = Wrap(spacing: 6, runSpacing: 6, children: [
      if (c.cpuPct != null) chip(LucideIcons.cpu300, 'CPU ${c.cpuPct}%'),
      if (c.ramPct != null) chip(LucideIcons.memoryStick300, 'RAM ${c.ramPct}%'),
      if (c.boxTempC != null) chip(LucideIcons.thermometer300, '${c.boxTempC}°C'),
      if (c.ramBytes != null)
        chip(LucideIcons.memoryStick300, 'RAM ${(c.ramBytes! / (1024 * 1024)).round()} MB'),
      if (c.powerW != null) chip(LucideIcons.zap300, '${c.powerW} W'),
      for (final f in _cli?.fans ?? const <HuaweiFan>[])
        Container(
          key: ValueKey('olt-fan-${f.name}'),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: f.ok ? AppColors.surfaceSunken : AppColors.dangerSoftBg,
            borderRadius: BorderRadius.circular(R.sm),
            border: Border.all(color: f.ok ? AppColors.border : AppColors.dangerSoftBorder),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(LucideIcons.fan300, size: 12, color: f.ok ? AppColors.textMid : AppColors.error),
            const SizedBox(width: 4),
            Text(f.ok ? tl('المراوح طبيعيّة') : tl('عطلٌ بالمراوح'),
                style: AppType.microBold(color: f.ok ? AppColors.textHi : AppColors.error)),
          ]),
        ),
    ]);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.md, 8, Sp.md, 0),
      // بطاقات الجهاز (هواوي) تحت الرقائق؛ وغيره كما كان.
      // هواوي: صفّ «جودة الليف» ظاهرٌ دائماً ([_fiberRow]) — بلا بطاقاتٍ مقروءة أيضاً.
      child: c.boards.isEmpty && !_profile.readsHuaweiTables
          ? chips
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Align(alignment: AlignmentDirectional.centerStart, child: chips),
              if (c.boards.isNotEmpty) _boardsBlock(c.boards),
              ..._powerRows(),
              if (_cli case final st?) _cliBlock(st) else if (_profile.readsHuaweiTables) ...[_fiberRow(), _addRow(const [])],
              ..._adminRows(),
            ]),
    );
  }

  /// وظيفة البطاقة بكلمةٍ يفهمها الوكيل.
  static String _boardRole(OltBoard b) => b.isControl
      ? tl('التحكّم')
      : b.isPower
          ? tl('الكهرباء')
          : b.isPon
              ? tl('منافذ PON')
              : b.name;

  /// «H807GPBD · 34°C · CPU 7% · RAM 31% · 30 W» — ما يكشفه الأولت وحده (لا صفر لما لم يُكشف).
  static String _boardFacts(OltBoard b) => [
        b.name,
        if (b.tempC != null) '${b.tempC}°C',
        if (b.cpuPct != null) 'CPU ${b.cpuPct}%',
        if (b.ramPct != null) 'RAM ${b.ramPct}%',
        if (b.powerW != null) '${b.powerW} W',
      ].join(' · ');

  /// بطاقات الأولت وحالة كلٍّ (هواوي): التحكّم والكهرباء ومنافذ PON — مع حرارتها ومعالجها وذاكرتها واستهلاكها.
  Widget _boardsBlock(List<OltBoard> boards) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final b in boards)
            Container(
              key: ValueKey('olt-board-${b.slot}'),
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.surfaceSunken,
                borderRadius: BorderRadius.circular(R.sm),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(children: [
                Container(
                  width: 4,
                  height: 24,
                  decoration: BoxDecoration(
                    color: b.online ? AppColors.success : AppColors.textLow,
                    borderRadius: BorderRadius.circular(R.sm),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tl('البطاقة {0} · {1}', [b.slot, _boardRole(b)]),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.microBold(color: AppColors.textHi)),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(_boardFacts(b),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.left,
                          style: AppType.micro(color: AppColors.textMid)),
                    ),
                  ]),
                ),
              ]),
            ),
        ]),
      );

  // ── أوامر الـONT (هواوي، ١٨ ديسمبر) ─────────────────────────────────
  // إعادة تشغيل · تعطيل · تشغيل عبر سطر أوامر الأولت (SSH بحساب «دخول الأوامر» المحفوظ مع الجهاز) — لمن له «إدارة الأجهزة»،
  // وكلٌّ بتأكيد. ثبتت حيّاً على أولت المالك: إعادة التشغيل (عاد بعد ٦٣ث) والتعطيل ثمّ التشغيل (عاد بعد ٢١ث).

  bool get _canControlOnts => _profile.readsHuaweiTables && Perms.has('devices.manage');
  final Set<int> _ontBusy = {};

  Widget _ontMenuButton(VsolOnu o) => SizedBox(
        width: 32,
        height: 32,
        child: _ontBusy.contains(o.ifIndex)
            ? const Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator(strokeWidth: 2))
            : IconButton(
                key: ValueKey('ont-actions-${o.label}'),
                padding: EdgeInsets.zero,
                tooltip: tl('أوامر الـONT'),
                icon: Icon(LucideIcons.ellipsisVertical300, size: 18, color: AppColors.textMid),
                onPressed: () => _ontActions(o),
              ),
      );

  Future<void> _ontActions(VsolOnu o) async {
    final who = o.name?.isNotEmpty == true ? o.name! : o.label;
    // تسعة أسطر لا تسعها حصّة الورقة الافتراضيّة (9/16 من الشاشة) على الهاتف ⇒ الورقة تأخذ ما تحتاجه حتى أعلى الشاشة
    // وتتمرّر إن زادت (هاتفٌ صغير أو خطٌّ مكبَّر) — كانت عموداً ثابتاً ففاضت وانقطع «التعطيل/التشغيل/الحذف».
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      barrierColor: AppColors.scrim,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              title: Text(who, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.rowLabelBold()),
              subtitle: Directionality(
                textDirection: TextDirection.ltr,
                child: Text('${o.label}${o.serial != null ? ' · SN ${o.serial}' : ''}', textAlign: TextAlign.left),
              ),
            ),
            ListTile(
              key: const ValueKey('ont-details'),
              leading: Icon(LucideIcons.listTree300, color: AppColors.brand),
              title: Text(tl('التفاصيل من البدالة')),
              subtitle: Text(tl('اتّصاله ومنافذ راوتره والأجهزة خلفه وسجلّ اتّصاله')),
              onTap: () => Navigator.pop(ctx, 'details'),
            ),
            ListTile(
              key: const ValueKey('ont-rename'),
              leading: Icon(LucideIcons.pencilLine300, color: AppColors.brand),
              title: Text(tl('تسمية المشترك على البدالة')),
              subtitle: Text(tl('الاسم كما يظهر في البدالة وفي البرنامج')),
              onTap: () => Navigator.pop(ctx, 'rename'),
            ),
            ListTile(
              key: const ValueKey('ont-swap-sn'),
              leading: Icon(LucideIcons.repeat2300, color: AppColors.brand),
              title: Text(tl('تبديل جهاز المشترك (SN)')),
              subtitle: Text(tl('حين يتبدّل جهازه — الاسم والخدمة كما هما')),
              onTap: () => Navigator.pop(ctx, 'swap-sn'),
            ),
            ListTile(
              key: const ValueKey('ont-reboot'),
              leading: Icon(LucideIcons.rotateCw300, color: AppColors.warning),
              title: Text(tl('إعادة تشغيل الـONT')),
              subtitle: Text(tl('ينقطع المشترك دقيقةً تقريباً ثمّ يعود')),
              onTap: () => Navigator.pop(ctx, 'reset'),
            ),
            ListTile(
              key: const ValueKey('ont-reregister'),
              leading: Icon(LucideIcons.refreshCcwDot300, color: AppColors.warning),
              title: Text(tl('إعادة تسجيل الـONT')),
              subtitle: Text(tl('ينقطع المشترك ثوانيَ ثمّ يعود — بلا إعادة تشغيل جهازه')),
              onTap: () => Navigator.pop(ctx, 're-register'),
            ),
            ListTile(
              key: const ValueKey('ont-deactivate'),
              leading: Icon(LucideIcons.powerOff300, color: AppColors.error),
              title: Text(tl('تعطيل الـONT')),
              subtitle: Text(tl('ينقطع المشترك حتى تشغّله من هنا')),
              onTap: () => Navigator.pop(ctx, 'deactivate'),
            ),
            ListTile(
              key: const ValueKey('ont-activate'),
              leading: Icon(LucideIcons.power300, color: AppColors.success),
              title: Text(tl('تشغيل الـONT')),
              subtitle: Text(tl('يعيد مشتركاً عُطّل من الأولت')),
              onTap: () => Navigator.pop(ctx, 'activate'),
            ),
            ListTile(
              key: const ValueKey('ont-delete'),
              leading: Icon(LucideIcons.trash2300, color: AppColors.error),
              title: Text(tl('حذف الـONT من البدالة'), style: TextStyle(color: AppColors.error)),
              subtitle: Text(tl('بتأكيدين، وتُحفظ نسخةٌ تُرجعه كما كان')),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ]),
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'details') return _showOntDetails(o, who);
    if (action == 'rename') return _renameOnt(o, who);
    if (action == 'swap-sn') return _swapSn(o, who);
    if (action == 'delete') return _deleteOnt(o, who);
    final (title, body, label, color) = switch (action) {
      'reset' => (
          tl('إعادة تشغيل الـONT؟'),
          tl('«{0}» ({1}) سينقطع دقيقةً تقريباً ثمّ يعود.', [who, o.label]),
          tl('إعادة التشغيل'),
          AppColors.warning,
        ),
      're-register' => (
          tl('إعادة تسجيل الـONT؟'),
          tl('«{0}» ({1}) سينقطع ثوانيَ ثمّ يعود.', [who, o.label]),
          tl('إعادة التسجيل'),
          AppColors.warning,
        ),
      'deactivate' => (
          tl('تعطيل الـONT؟'),
          tl('«{0}» ({1}) سينقطع حتى تشغّله من هنا.', [who, o.label]),
          tl('تعطيل'),
          AppColors.error,
        ),
      _ => (
          tl('تشغيل الـONT؟'),
          tl('«{0}» ({1}) يعود للخدمة إن كان معطّلاً من الأولت.', [who, o.label]),
          tl('تشغيل'),
          AppColors.success,
        ),
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tl('إلغاء'))),
          FilledButton(
            key: const ValueKey('ont-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: color),
            child: Text(label),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _ontBusy.add(o.ifIndex));
    try {
      final creds = await NetworkDevicesApi.getCredentials(widget.device.id);
      final target = HuaweiCliTarget.fromCredentials(widget.device.ip, creds, protocol: widget.device.protocol, sshPort: widget.device.apiPort);
      if (target == null) {
        throw HuaweiCliException(tl('أضف يوزر وباسورد «دخول الأوامر» من تعديل الجهاز أوّلاً'));
      }
      switch (action) {
        case 'reset':
          await HuaweiOntCommand.reboot(target, slot: o.slot, port: o.ponPort, ontId: o.onuId);
        case 're-register':
          await HuaweiOntCommand.reRegister(target, slot: o.slot, port: o.ponPort, ontId: o.onuId);
        case 'deactivate':
          await HuaweiOntCommand.deactivate(target, slot: o.slot, port: o.ponPort, ontId: o.onuId);
        default:
          await HuaweiOntCommand.activate(target, slot: o.slot, port: o.ponPort, ontId: o.onuId);
      }
      // التعطيل والتشغيل يُكتبان في إعداد البدالة (إعادة التشغيل والتسجيل لا).
      if (action == 'deactivate' || action == 'activate') unawaited(_saveAfterChange());
      messenger.showSnackBar(SnackBar(
        content: Text(switch (action) {
          'reset' => tl('أُرسل أمر إعادة التشغيل — يعود الـONT خلال دقيقةٍ تقريباً'),
          're-register' => tl('أُعيد تسجيل الـONT — يعود خلال ثوانٍ'),
          'deactivate' => tl('عُطّل الـONT'),
          _ => tl('شُغّل الـONT'),
        }),
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(
        content: Text(e is HuaweiCliException ? e.message : tl('تعذّر تنفيذ الأمر: {0}', [e])),
      ));
    } finally {
      if (mounted) setState(() => _ontBusy.remove(o.ifIndex));
    }
  }

  /// «تسمية المشترك على البدالة»: الاسم الحاليّ للتعديل ⇒ حفظٌ بالـSNMP (العربيّ) أو سطر الأوامر (الإنجليزيّ) ⇒ يظهر فوراً هنا.
  Future<void> _renameOnt(VsolOnu o, String who) async {
    // 🐛 (فحص ١٨ ديسمبر): حقلٌ يُتلف فور رجوع النافذة يُعاد رسمه أثناء حركة إغلاقها فينهار — فالنافذة تملك حقلها.
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => HuaweiRenameDialog(
        current: o.name ?? '',
        subtitle: '${o.label}${o.serial != null ? ' · SN ${o.serial}' : ''}',
      ),
    );
    if (name == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _ontBusy.add(o.ifIndex));
    try {
      final creds = await NetworkDevicesApi.getCredentials(widget.device.id);
      final target = HuaweiCliTarget.fromCredentials(widget.device.ip, creds, protocol: widget.device.protocol, sshPort: widget.device.apiPort);
      if (target == null) {
        throw HuaweiCliException(tl('أضف يوزر وباسورد «دخول الأوامر» من تعديل الجهاز أوّلاً'));
      }
      final community = NetworkDevicesApi.snmpCommunityOf(creds, widget.device.protocol);
      await HuaweiOntRename.rename(target,
          snmpPort: widget.device.apiPort ?? 161,
          readCommunity: community,
          slot: o.slot,
          port: o.ponPort,
          ontId: o.onuId,
          ontKey: o.ifIndex,
          name: name);
      final st = _stats;
      if (mounted && st != null) {
        final next = st.copyWith(onus: [for (final x in st.onus) x.ifIndex == o.ifIndex ? x.copyWith(name: name) : x]);
        setState(() => _stats = next);
        DeviceStatsCache.instance.putRaw(widget.device.id, next);
      }
      messenger.showSnackBar(SnackBar(content: Text(tl('سُمّي المشترك «{0}»', [iso(name)]))));
      unawaited(_saveAfterChange());
    } catch (e) {
      messenger.showSnackBar(SnackBar(
        content: Text(e is HuaweiCliException ? e.message : tl('تعذّرت التسمية: {0}', [e])),
      ));
    } finally {
      if (mounted) setState(() => _ontBusy.remove(o.ifIndex));
    }
  }

  /// رسالةٌ تزيح ما قبلها: «يُرجع…» ثمّ «أُرجع…» — لا تنتظر النتيجة في الطابور خلف رسالةٍ تقدّمت.
  void _say(ScaffoldMessengerState m, SnackBar bar) => m
    ..removeCurrentSnackBar()
    ..showSnackBar(bar);

  // ── إدارة الـONT (١٨ ديسمبر، بكلمة المالك): تبديل الجهاز · الحذف بنسخة · الإرجاع · الإضافة من «الأجهزة الجديدة» ──
  List<HuaweiOntBackup> _backups = const [];

  Future<void> _loadBackups() async {
    if (!_profile.readsHuaweiTables) return;
    final b = await HuaweiOntBackups.list(widget.device.id);
    if (mounted) setState(() => _backups = b);
  }

  /// حساب «دخول الأوامر» والـcommunity — أو تنبيهٌ و`null`.
  Future<({HuaweiCliTarget target, String community})?> _admin() async {
    final messenger = ScaffoldMessenger.of(context);
    final creds = await NetworkDevicesApi.getCredentials(widget.device.id);
    final target = HuaweiCliTarget.fromCredentials(widget.device.ip, creds, protocol: widget.device.protocol, sshPort: widget.device.apiPort);
    if (target == null) {
      _say(messenger, SnackBar(content: Text(tl('أضف يوزر وباسورد «دخول الأوامر» من تعديل الجهاز أوّلاً'))));
      return null;
    }
    return (target: target, community: NetworkDevicesApi.snmpCommunityOf(creds, widget.device.protocol));
  }

  void _patchOnus(List<VsolOnu> Function(List<VsolOnu>) f) {
    final st = _stats;
    if (st == null || !mounted) return;
    final next = st.copyWith(onus: f(st.onus));
    setState(() => _stats = next);
    DeviceStatsCache.instance.putRaw(widget.device.id, next);
  }

  // ── الحفظ (١٨ ديسمبر بطلب المالك): ما تغيّر يبقى في ذاكرة البدالة حتى يُحفظ، وحفظها التلقائيّ مرّةً يوميّاً ⇒ يُحفظ بعد كلّ تغييرٍ
  // من هنا، وحفظان لا يتداخلان (الثاني ينتظر الأوّل). النتيجة رسالةٌ بعد ~١٠ث — لا رسالة «يحفظ…» تزيح «تراجع».
  bool _saving = false;
  bool _saveAgain = false;
  bool _unsaved = false;

  Future<void> _saveAfterChange({bool announce = false}) async {
    if (!_profile.readsHuaweiTables) return;
    _unsaved = true;
    if (_saving) {
      _saveAgain = true;
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final creds = await NetworkDevicesApi.getCredentials(widget.device.id);
    final target = HuaweiCliTarget.fromCredentials(widget.device.ip, creds, protocol: widget.device.protocol, sshPort: widget.device.apiPort);
    if (target == null || !mounted) return;
    setState(() => _saving = true);
    if (announce) _say(messenger, SnackBar(content: Text(tl('يحفظ إعداد البدالة…'))));
    try {
      var r = HuaweiSaveResult.saved;
      do {
        _saveAgain = false;
        r = await HuaweiOltSave.save(target);
      } while (_saveAgain);
      _unsaved = false;
      // الحفظ التلقائيّ ينتظر دوره (لا يزيح «حُذف — تراجع»)؛ واليدويّ يحلّ محلّ «يحفظ…».
      final done = SnackBar(
          content: Text(r == HuaweiSaveResult.saved
              ? tl('حُفظ إعداد البدالة — يبقى بعد إعادة تشغيلها')
              : tl('حُفظ إعداد البدالة، وبياناتها تُكمل الحفظ داخلها')));
      announce ? _say(messenger, done) : messenger.showSnackBar(done);
    } catch (e) {
      final failed = SnackBar(
          content: Text(tl('لم يُحفظ إعداد البدالة: {0} — احفظه من «حال البدالة»، أو يُحفظ تلقائيّاً مرّةً يوميّاً',
              [e is HuaweiCliException ? e.message : '$e'])));
      announce ? _say(messenger, failed) : messenger.showSnackBar(failed);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _swapSn(VsolOnu o, String who) async {
    final found = [
      for (final a in _cli?.autofind ?? const <HuaweiAutofind>[])
        if (a.slot == o.slot && a.port == o.ponPort) a,
    ];
    final sn = await HuaweiAdminUi.askSn(context, onu: o, found: found);
    if (sn == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final a = await _admin();
    if (a == null) return;
    setState(() => _ontBusy.add(o.ifIndex));
    try {
      await HuaweiOntAdmin.swapSn(a.target, slot: o.slot, port: o.ponPort, ontId: o.onuId, sn: sn);
      _patchOnus((l) => [for (final x in l) x.ifIndex == o.ifIndex ? x.copyWith(serial: sn) : x]);
      _say(messenger, SnackBar(content: Text(tl('بُدّل جهاز «{0}» — يتّصل حين يُوصَل الجديد', [iso(who)]))));
      unawaited(_saveAfterChange());
    } catch (e) {
      _say(messenger, SnackBar(content: Text(e is HuaweiCliException ? e.message : tl('تعذّر التبديل: {0}', [e]))));
    } finally {
      if (mounted) setState(() => _ontBusy.remove(o.ifIndex));
    }
  }

  Future<void> _deleteOnt(VsolOnu o, String who) async {
    final messenger = ScaffoldMessenger.of(context);
    final a = await _admin();
    if (a == null || !mounted) return;
    setState(() => _ontBusy.add(o.ifIndex));
    HuaweiOntConfig? cfg;
    try {
      cfg = await HuaweiOntAdmin.readConfig(a.target, slot: o.slot, port: o.ponPort, ontId: o.onuId);
    } catch (e) {
      _say(messenger, SnackBar(content: Text(e is HuaweiCliException ? e.message : tl('تعذّرت القراءة: {0}', [e]))));
    } finally {
      if (mounted) setState(() => _ontBusy.remove(o.ifIndex));
    }
    if (cfg == null || !mounted) {
      if (cfg == null && mounted) _say(messenger, SnackBar(content: Text(tl('هذا الجهاز غير موجودٍ على البدالة'))));
      return;
    }
    if (!cfg.restorable) {
      _say(messenger, SnackBar(content: Text(tl('في إعداد هذا الجهاز ما لا يُستعاد آليّاً — احذفه من البدالة مباشرةً'))));
      return;
    }
    final ok = await HuaweiAdminUi.confirmDelete(context, who: who, onu: o, config: cfg);
    if (!ok || !mounted) return;
    setState(() => _ontBusy.add(o.ifIndex));
    try {
      final backup = HuaweiOntBackup(
          config: cfg,
          at: DateTime.now(),
          descHex: await HuaweiOntAdmin.readDescHex(widget.device.ip, widget.device.apiPort ?? 161, a.community, o.ifIndex),
          name: o.name,
          label: o.label);
      await HuaweiOntBackups.save(widget.device.id, backup);
      await HuaweiOntAdmin.delete(a.target, cfg);
      _patchOnus((l) => [for (final x in l) if (x.ifIndex != o.ifIndex) x]);
      await _loadBackups();
      _say(messenger, SnackBar(
        content: Text(tl('حُذف «{0}» — نسخته محفوظة', [iso(who)])),
        action: SnackBarAction(label: tl('تراجع'), onPressed: () => _restore(backup)),
      ));
      unawaited(_saveAfterChange());
    } catch (e) {
      _say(messenger, SnackBar(content: Text(e is HuaweiCliException ? e.message : tl('تعذّر الحذف: {0}', [e]))));
    } finally {
      if (mounted) setState(() => _ontBusy.remove(o.ifIndex));
    }
  }

  Future<void> _restore(HuaweiOntBackup b) async {
    final messenger = ScaffoldMessenger.of(context);
    final a = await _admin();
    if (a == null) return;
    final who = b.name?.isNotEmpty == true ? b.name! : b.label;
    _say(messenger, SnackBar(content: Text(tl('يُرجع «{0}»…', [iso(who)]))));
    try {
      final c = b.config;
      await HuaweiOntAdmin.add(a.target, c);
      final hex = b.descHex;
      if (hex != null && hex.isNotEmpty && !(c.desc != null && HuaweiOntRename.isAscii(c.desc!))) {
        await HuaweiOntRename.setDescBytes(a.target,
            snmpPort: widget.device.apiPort ?? 161,
            readCommunity: a.community,
            ontKey: HuaweiOlt.ontKey(HuaweiOlt.gponIfIndex(c.slot, c.port), c.ontId),
            bytes: [for (var i = 0; i + 1 < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)]);
      }
      await HuaweiOntBackups.remove(widget.device.id, b);
      await _loadBackups();
      _say(messenger, SnackBar(content: Text(tl('أُرجع «{0}» كما كان', [iso(who)]))));
      if (mounted) _refreshManually();
      unawaited(_saveAfterChange());
    } catch (e) {
      _say(messenger, SnackBar(content: Text(e is HuaweiCliException ? e.message : tl('تعذّر الإرجاع: {0}', [e]))));
    }
  }

  Future<void> _addFound(HuaweiAutofind f) async {
    final messenger = ScaffoldMessenger.of(context);
    final st = _stats;
    if (st == null) return;
    final onPort = [for (final o in st.onus) if (o.slot == f.slot && o.ponPort == f.port) o];
    final id = HuaweiOntAdmin.freeOntId(onPort.map((o) => o.onuId));
    if (id == null) {
      _say(messenger, SnackBar(content: Text(tl('المنفذ ممتلئ — لا رقم ONT حرّ'))));
      return;
    }
    // القالب: جارٌ على المنفذ نفسه (المتّصل أوّلاً)، وإلّا أيّ مشتركٍ متّصل.
    final pool = [...onPort.where((o) => o.online), ...onPort, ...st.onus.where((o) => o.online)];
    if (pool.isEmpty) {
      _say(messenger, SnackBar(content: Text(tl('لا مشترك يُنسخ إعداده — أضفه من البدالة مباشرةً'))));
      return;
    }
    final a = await _admin();
    if (a == null || !mounted) return;
    final tplOnu = pool.first;
    HuaweiOntConfig? tpl;
    try {
      tpl = await HuaweiOntAdmin.readConfig(a.target, slot: tplOnu.slot, port: tplOnu.ponPort, ontId: tplOnu.onuId);
    } catch (e) {
      _say(messenger, SnackBar(content: Text(e is HuaweiCliException ? e.message : tl('تعذّرت القراءة: {0}', [e]))));
      return;
    }
    if (tpl == null || !tpl.restorable || tpl.servicePorts.isEmpty || !mounted) {
      if (mounted) {
        _say(messenger, SnackBar(content: Text(tl('إعداد المشترك القالب غير مألوف — أضفه من البدالة مباشرةً'))));
      }
      return;
    }
    final name = await HuaweiAdminUi.askAdd(context,
        found: f, ontId: id, template: tpl, templateLabel: tplOnu.label, templateName: tplOnu.name);
    if (name == null || !mounted) return;
    final ascii = name.isNotEmpty && HuaweiOntRename.isAscii(name);
    final cfg = tpl.retarget(slot: f.slot, port: f.port, ontId: id, sn: f.sn, desc: ascii ? name : null);
    _say(messenger, SnackBar(content: Text(tl('يُضيف المشترك…'))));
    try {
      await HuaweiOntAdmin.add(a.target, cfg);
      if (name.isNotEmpty && !ascii) {
        await HuaweiOntRename.rename(a.target,
            snmpPort: widget.device.apiPort ?? 161,
            readCommunity: a.community,
            slot: f.slot,
            port: f.port,
            ontId: id,
            ontKey: HuaweiOlt.ontKey(HuaweiOlt.gponIfIndex(f.slot, f.port), id),
            name: name);
      }
      final cur = _cli;
      if (cur != null && mounted) {
        setState(() => _cli = HuaweiOltCliState(
              alarms: cur.alarms,
              fans: cur.fans,
              autofind: [for (final x in cur.autofind ?? const <HuaweiAutofind>[]) if (x.sn != f.sn) x],
              failures: cur.failures,
              readAt: cur.readAt,
            ));
      }
      _say(messenger, SnackBar(
          content: Text(tl('أُضيف {0} على {1} — يتّصل خلال لحظات', [name.isEmpty ? iso(HuaweiOntAdmin.snLabel(f.sn)) : '«${iso(name)}»', iso('GPON${f.slot}/${f.port}:$id')]))));
      if (mounted) _refreshManually();
      unawaited(_saveAfterChange());
    } catch (e) {
      _say(messenger, SnackBar(content: Text(e is HuaweiCliException ? e.message : tl('تعذّرت الإضافة: {0}', [e]))));
    }
  }

  Future<void> _showOntDetails(VsolOnu o, String who) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final creds = await NetworkDevicesApi.getCredentials(widget.device.id);
      final target = HuaweiCliTarget.fromCredentials(widget.device.ip, creds, protocol: widget.device.protocol, sshPort: widget.device.apiPort);
      if (!mounted) return;
      if (target == null) {
        messenger.showSnackBar(SnackBar(content: Text(tl('أضف يوزر وباسورد «دخول الأوامر» من تعديل الجهاز أوّلاً'))));
        return;
      }
      await HuaweiOntDetailsSheet.show(context,
          target: target, onu: o, who: who, canControl: _canControlOnts, onConfigChanged: () => _saveAfterChange());
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tl('تعذّر فتح التفاصيل: {0}', [e]))));
    }
  }

  // ── هواوي: حال البدالة من سطر الأوامر (الإنذارات · المراوح · الأجهزة الجديدة) ─────────────────
  // جلسة عرضٍ واحدة (~٧ث حيّاً) كلّ ٥ دقائق ما دامت اللوحة أمام المستخدم، ولجهازٍ حُفظ له «دخول الأوامر» وحده. والنتيجة محفوظةٌ
  // للجهاز ٥ دقائق فلا تُعاد عند الرجوع. ⚠️ رفض الباسورد يوقف المحاولة ساعة (محاولات دخولٍ خاطئة متكرّرة قد تقفل الحساب).
  static const _cliEvery = Duration(minutes: 5);
  static final Map<int, HuaweiOltCliState> _cliCache = {};

  /// توقّفٌ بعد فشلٍ — مربوطٌ بالحساب الذي فشل: تصحيح الباسورد من تعديل الجهاز يلغيه فوراً.
  static final Map<int, ({DateTime until, int account, bool denied})> _cliHold = {};

  /// آخر فحصٍ لجودة الليف لكلّ جهاز (عند الطلب وحده — جلسةٌ بأمرٍ لكلّ منفذ، ~٢٠ث).
  static final Map<int, HuaweiFiberScan> _fiberCache = {};
  HuaweiOltCliState? _cli;

  /// لماذا لم يُقرأ قسم سطر الأوامر — يقوله صفّ «جودة الليف» ([_fiberRow])؛ `null` = لم يُعرف بعد (أوّل دخولٍ جارٍ).
  _CliWhy? _cliWhy;

  void _setCliWhy(_CliWhy w) {
    if (_cliWhy != w && mounted) setState(() => _cliWhy = w);
  }
  bool _cliLoading = false;

  Future<void> _refreshHuaweiCli() async {
    if (!_profile.readsHuaweiTables || _cliLoading || !_foreground) return;
    final id = widget.device.id;
    final cached = _cliCache[id];
    if (cached != null && !_due(cached.readAt, _cliEvery)) {
      if (!identical(_cli, cached) && mounted) {
        setState(() {
          _cli = cached;
          _cliWhy = null;
        });
      }
      // سطر الأوامر يعمل (قراءةٌ ناجحة حديثة) ⇒ الأجهزة خلف كلّ ONT إن حان وقتها — جلسةٌ بعد جلسة الحال لا معها.
      unawaited(_refreshHuaweiMacs());
      return;
    }
    _cliLoading = true;
    try {
      // البيانات مخزّنةٌ مؤقّتاً (والتعديل يمسحها) — فسؤالها كلّ نبضةٍ رخيص.
      final creds = await NetworkDevicesApi.getCredentials(id);
      final target = HuaweiCliTarget.fromCredentials(widget.device.ip, creds, protocol: widget.device.protocol, sshPort: widget.device.apiPort);
      if (target == null) {
        _setCliWhy(_CliWhy.noCreds);
        return;
      }
      final account = Object.hash(target.host, target.port, target.user, target.pass);
      final hold = _cliHold[id];
      if (hold != null && hold.account == account && DateTime.now().isBefore(hold.until)) {
        _setCliWhy(hold.denied ? _CliWhy.denied : _CliWhy.failed);
        return;
      }
      try {
        final st = await HuaweiOltReads.oltState(target);
        _cliHold.remove(id);
        _cliCache[id] = st;
        if (mounted) {
          setState(() {
            _cli = st;
            _cliWhy = null;
          });
        }
      } catch (e) {
        final denied = e is HuaweiCliException && e.message.contains('رُفض');
        _cliHold[id] = (until: DateTime.now().add(denied ? const Duration(hours: 1) : _cliEvery), account: account, denied: denied);
        _setCliWhy(denied ? _CliWhy.denied : _CliWhy.failed);
      }
    } catch (_) {
      // بيانات الجهاز لم تُقرأ الآن — النبضة التالية تعيد.
    } finally {
      _cliLoading = false;
    }
  }

  static void _resetCli() {
    _cliCache.clear();
    _cliHold.clear();
    _fiberCache.clear();
  }

  /// صفٌّ من قسم سطر الأوامر (هواوي) — للقسم ولصفّ «جودة الليف» وحده ([_fiberRow]).
  Widget _cliRow({required Key key, required IconData icon, required Color tone, required String text, String? sub, VoidCallback? onTap}) =>
        Material(
          color: Colors.transparent,
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(R.sm),
            onTap: onTap,
            child: Container(
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.surfaceSunken,
                borderRadius: BorderRadius.circular(R.sm),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(children: [
                Icon(icon, size: 16, color: tone),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.microBold(color: tone)),
                    if (sub != null)
                      Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid)),
                  ]),
                ),
                if (onTap != null) Icon(LucideIcons.chevronLeft300, size: 16, color: AppColors.textLow),
              ]),
            ),
          ),
        );

  /// «جودة الليف» (هواوي) — داخل قسم سطر الأوامر، و**ظاهرٌ وحده بسببه** حين لم يُقرأ القسم. ٢١ ديسمبر ٢٠٢٦ — المالك: «جوده اللليف
  /// بالبداله مسحته؟» ثمّ «اي خليه ظاهر ويكتب السبب»: كان القسم كلّه (والصفّ معه) يختفي بصمت حين يفشل دخول الأوامر، فظُنّ محذوفاً.
  Widget _fiberRow() {
    final scan = _fiberCache[widget.device.id];
    final c = scan == null ? null : HuaweiFiberSheet.counts(scan, _stats?.onus ?? const <VsolOnu>[]);
    final bad = c?[HuaweiFiberGrade.bad] ?? 0, weak = c?[HuaweiFiberGrade.weak] ?? 0;
    final why = _cli == null ? _cliWhy : null;
    final blocked = why == _CliWhy.noCreds || why == _CliWhy.denied;
    return _cliRow(
      key: const ValueKey('olt-fiber'),
      icon: LucideIcons.cable300,
      tone: bad > 0 ? AppColors.error : (weak > 0 || (scan == null && blocked) ? AppColors.warning : AppColors.textHi),
      text: c == null
          ? tl('جودة الليف')
          : (bad + weak == 0
              ? tl('جودة الليف — سليمٌ كلّه')
              : tl('جودة الليف — {0} سيّئ · {1} ضعيف', [bad, weak])),
      sub: scan != null
          ? tl('قُرئت {0}', [NetworkDeviceLabels.since(scan.readAt) ?? tl('الآن')])
          : _cli != null
              ? tl('افحص الأخطاء في ليف كلّ المشتركين — يكشف الموصلة الوسخة والليف الضعيف قبل الانقطاع')
              : switch (why) {
                  _CliWhy.noCreds => tl('يحتاج يوزر وباسورد «دخول الأوامر» — أضفهما من تعديل الجهاز'),
                  _CliWhy.denied => tl('رفضت البدالة يوزر أو باسورد «دخول الأوامر» — صحّحهما من تعديل الجهاز'),
                  _CliWhy.failed => tl('تعذّر الدخول إلى سطر أوامر البدالة الآن — تُعاد المحاولة تلقائيّاً'),
                  null => tl('يدخل سطر أوامر البدالة…'),
                },
      onTap: _showFiber,
    );
  }

  Future<void> _showFiber() async {
    final messenger = ScaffoldMessenger.of(context);
    final id = widget.device.id;
    try {
      final creds = await NetworkDevicesApi.getCredentials(id);
      final target = HuaweiCliTarget.fromCredentials(widget.device.ip, creds, protocol: widget.device.protocol, sshPort: widget.device.apiPort);
      if (!mounted) return;
      if (target == null) {
        messenger.showSnackBar(SnackBar(content: Text(tl('أضف يوزر وباسورد «دخول الأوامر» من تعديل الجهاز أوّلاً'))));
        return;
      }
      await HuaweiFiberSheet.show(
        context,
        target: target,
        onus: _stats?.onus ?? const <VsolOnu>[],
        cached: _fiberCache[id],
        onScanned: (s) {
          _fiberCache[id] = s;
          if (mounted) setState(() {});
        },
        onOpen: (o) => _showOntDetails(o, o.name?.isNotEmpty == true ? o.name! : o.label),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tl('تعذّر فتح جودة الليف: {0}', [e]))));
    }
  }

  /// اسم المشترك من لقطة اللوحة لـONT بعينها (`GPON0/1:3`).
  String? _nameOf(String? label) {
    if (label == null) return null;
    for (final o in _stats?.onus ?? const <VsolOnu>[]) {
      if (o.label == label) return o.name;
    }
    return null;
  }

  static String _alarmTitle(HuaweiAlarm a) => switch (a.kind) {
        HuaweiAlarmKind.subscriberPower => tl('انقطعت الكهرباء عن المشترك'),
        HuaweiAlarmKind.fiber => tl('انقطع ليف المشترك'),
        HuaweiAlarmKind.signal => tl('إشارة المشترك رديئة'),
        HuaweiAlarmKind.oltPower => tl('مدخل كهرباء البدالة مفصول'),
        HuaweiAlarmKind.other => a.name,
      };

  static IconData _alarmIcon(HuaweiAlarmKind k) => switch (k) {
        HuaweiAlarmKind.subscriberPower => LucideIcons.plugZap300,
        HuaweiAlarmKind.fiber => LucideIcons.cable300,
        HuaweiAlarmKind.signal => LucideIcons.activity300,
        HuaweiAlarmKind.oltPower => LucideIcons.triangleAlert300,
        HuaweiAlarmKind.other => LucideIcons.bellRing300,
      };

  /// تحت البطاقات: تنبيه مدخل الكهرباء، وملخّص الإنذارات النشطة، والأجهزة الجديدة — من سطر الأوامر (هواوي).
  Widget _cliBlock(HuaweiOltCliState st) {
    final alarms = st.alarms ?? const <HuaweiAlarm>[];
    final power = alarms.where((a) => a.kind == HuaweiAlarmKind.oltPower).toList();
    final count = <HuaweiAlarmKind, int>{};
    for (final a in alarms) {
      count[a.kind] = (count[a.kind] ?? 0) + 1;
    }
    final auto = st.autofind ?? const <HuaweiAutofind>[];
    Widget row({required Key key, required IconData icon, required Color tone, required String text, String? sub, VoidCallback? onTap}) =>
        _cliRow(key: key, icon: icon, tone: tone, text: text, sub: sub, onTap: onTap);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final a in power)
        row(
          key: ValueKey('olt-power-alarm-${a.id}'),
          icon: LucideIcons.triangleAlert300,
          tone: AppColors.error,
          text: tl('أحد مدخلَي الكهرباء بالبدالة مفصول (البطاقة {0})', [a.slot ?? '-']),
          sub: isoJoin([
            NetworkDeviceLabels.since(a.at) ?? '',
            tl('البدالة تعمل على مدخلٍ واحد — إن انقطع تطفأ'),
          ], ' · '),
        ),
      if (alarms.isNotEmpty)
        row(
          key: const ValueKey('olt-alarms'),
          icon: LucideIcons.bellRing300,
          tone: AppColors.warning,
          text: tl('إنذارات البدالة ({0})', [alarms.length]),
          sub: isoJoin([
            if (count[HuaweiAlarmKind.subscriberPower] case final n?) tl('كهرباء المشتركين {0}', [n]),
            if (count[HuaweiAlarmKind.fiber] case final n?) tl('الليف {0}', [n]),
            if (count[HuaweiAlarmKind.signal] case final n?) tl('الإشارة {0}', [n]),
            if (count[HuaweiAlarmKind.oltPower] case final n?) tl('كهرباء البدالة {0}', [n]),
            if (count[HuaweiAlarmKind.other] case final n?) tl('أخرى {0}', [n]),
          ], ' · '),
          onTap: () => _showAlarms(alarms),
        ),
      _fiberRow(),
      _addRow(auto),
    ]);
  }

  /// «إضافة جهاز جديد» (٢١ ديسمبر — المالك: «طريقة الاضافة كيف … يعني ont جديد»): كانت الإضافة صفّاً لا يظهر إلّا حين يجد فحص
  /// البدالة (كلّ ٥ دقائق، وبـ«دخول الأوامر» وحده) جهازاً جديداً — فلا زرّ ولا طريق لمن وصل جهازه للتوّ. الآن صفٌّ دائم لمن يملك
  /// أوامر الـONT، والنقر يبحث في البدالة الآن.
  Widget _addRow(List<HuaweiAutofind> auto) {
    if (!_canControlOnts && auto.isEmpty) return const SizedBox.shrink();
    return _cliRow(
      key: const ValueKey('olt-autofind'),
      icon: auto.isEmpty ? LucideIcons.plus300 : LucideIcons.scanSearch300,
      tone: AppColors.brand,
      text: auto.isEmpty ? tl('إضافة جهاز جديد') : tl('أجهزة جديدة تنتظر الإضافة ({0})', [auto.length]),
      sub: auto.isEmpty
          ? tl('يبحث في البدالة عن جهازٍ وُصل للتوّ ويضيفه بإعداد جاره')
          : isoJoin(auto.take(3).map((a) => 'GPON${a.slot}/${a.port} ${a.equipment ?? a.sn}'), ' · '),
      onTap: () => _showAutofind(auto),
    );
  }

  /// يبحث في البدالة الآن (لا ينتظر دورة الخمس دقائق) ويحدّث حالها المعروض. يرمي برسالةٍ مفهومة.
  Future<List<HuaweiAutofind>> _searchNew() async {
    final id = widget.device.id;
    final creds = await NetworkDevicesApi.getCredentials(id);
    final target = HuaweiCliTarget.fromCredentials(widget.device.ip, creds,
        protocol: widget.device.protocol, sshPort: widget.device.apiPort);
    if (target == null) throw HuaweiCliException(tl('يحتاج يوزر وباسورد «دخول الأوامر» — أضفهما من تعديل الجهاز'));
    final st = await HuaweiOltReads.oltState(target);
    _cliHold.remove(id);
    _cliCache[id] = st;
    if (mounted) {
      setState(() {
        _cli = st;
        _cliWhy = null;
      });
    }
    return st.autofind ?? const <HuaweiAutofind>[];
  }

  /// «انقطاع كهرباء منطقة» من لقطة اللوحة (هواوي يُبلغ سبب السقوط ولحظته — لا أوامر): الجاري الآن بارزاً بالأحمر، وإلّا آخر
  /// انقطاعٍ جماعيّ عاد خلال ٣ ساعات هادئاً — يفسّر شكوى «انقطع النت الساعة كذا».
  List<Widget> _powerRows() {
    if (!_profile.readsHuaweiTables) return const [];
    final st = _stats;
    if (st == null) return const [];
    final events = OltPowerEvents.detect(st.onus);
    if (events.isEmpty) return const [];
    final live = events.where((e) => e.ongoing).firstOrNull;
    final recent =
        events.where((e) => !e.ongoing && DateTime.now().difference(e.end) <= const Duration(hours: 3)).firstOrNull;
    final e = live ?? recent;
    if (e == null) return const [];
    final text = live != null
        ? tl('انقطاع كهرباء الآن — {0} بلا كهرباء', [OltPowerText.subs(e.offlineNow)])
        : tl('انقطاع كهرباء جماعيّ — {0}', [OltPowerText.subs(e.count)]);
    final sub = isoJoin([
      tl('انطفأت أجهزتهم معاً {0}', [iso(HuaweiOntDetailsSheet.when(e.start))]),
      OltPowerText.ports(e),
      if (live != null) tl('ليس عطلاً في الشبكة') else OltPowerText.state(e),
    ], ' · ');
    final tone = live != null ? AppColors.error : AppColors.textHi;
    return [
      Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey(live != null ? 'olt-power-now' : 'olt-power-recent'),
          borderRadius: BorderRadius.circular(R.sm),
          onTap: () => OltPowerSheet.show(context,
              events: events, onOpen: (o) => _showOntDetails(o, o.name?.isNotEmpty == true ? o.name! : o.label)),
          child: Container(
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: live != null ? AppColors.dangerSoftBg : AppColors.surfaceSunken,
              borderRadius: BorderRadius.circular(R.sm),
              border: Border.all(color: live != null ? AppColors.dangerSoftBorder : AppColors.border),
            ),
            child: Row(children: [
              Icon(LucideIcons.plugZap300, size: 16, color: tone),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.microBold(color: tone)),
                  Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid)),
                ]),
              ),
              Icon(LucideIcons.chevronLeft300, size: 16, color: AppColors.textLow),
            ]),
          ),
        ),
      ),
    ];
  }

  /// «أجهزة متروكة» (من اللقطة — لا تحتاج سطر الأوامر) و«المحذوفة مؤخّراً» (نسخ هذا الهاتف) — هواوي.
  List<Widget> _adminRows() {
    if (!_profile.readsHuaweiTables) return const [];
    final st = _stats;
    final aband = st == null ? const <({VsolOnu onu, int? days})>[] : HuaweiAdminUi.abandoned(st.onus, oltUptime: st.uptime);
    Widget row({required Key key, required IconData icon, required Color tone, required String text, required String sub,
            required VoidCallback onTap}) =>
        Material(
          color: Colors.transparent,
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(R.sm),
            onTap: onTap,
            child: Container(
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.surfaceSunken,
                borderRadius: BorderRadius.circular(R.sm),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(children: [
                Icon(icon, size: 16, color: tone),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.microBold(color: tone)),
                    Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.micro(color: AppColors.textMid)),
                  ]),
                ),
                Icon(LucideIcons.chevronLeft300, size: 16, color: AppColors.textLow),
              ]),
            ),
          ),
        );
    return [
      if (aband.isNotEmpty)
        row(
          key: const ValueKey('olt-abandoned'),
          icon: LucideIcons.unplug300,
          tone: AppColors.textHi,
          text: tl('أجهزة متروكة ({0})', [aband.length]),
          sub: tl('مفصولةٌ منذ شهرٍ فأكثر أو لم تتّصل قطّ'),
          onTap: () => HuaweiAdminUi.showAbandoned(context,
              items: aband,
              oltUptime: st?.uptime,
              canControl: _canControlOnts,
              onDelete: (o) => _deleteOnt(o, o.name?.isNotEmpty == true ? o.name! : o.label)),
        ),
      if (_canControlOnts)
        row(
          key: const ValueKey('olt-save'),
          icon: _saving ? LucideIcons.loaderCircle300 : LucideIcons.save300,
          tone: _unsaved ? AppColors.warning : AppColors.textHi,
          text: _saving ? tl('يحفظ إعداد البدالة…') : tl('حفظ إعداد البدالة'),
          sub: _unsaved
              ? tl('توجد تغييراتٌ لم تُحفظ بعد — تضيع إن أُعيد تشغيل البدالة')
              : tl('يُحفظ تلقائيّاً بعد كلّ تغييرٍ من هنا، والبدالة تحفظ مرّةً يوميّاً'),
          onTap: () {
            if (!_saving) _saveAfterChange(announce: true);
          },
        ),
      if (_backups.isNotEmpty)
        row(
          key: const ValueKey('olt-deleted'),
          icon: LucideIcons.archiveRestore300,
          tone: AppColors.textHi,
          text: tl('المحذوفة مؤخّراً ({0})', [_backups.length]),
          sub: tl('نسخٌ على هذا الهاتف تُرجع الجهاز كما كان'),
          onTap: () => HuaweiAdminUi.showDeleted(context,
              backups: _backups, canControl: _canControlOnts, onRestore: _restore),
        ),
    ];
  }

  Future<void> _showAlarms(List<HuaweiAlarm> alarms) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        barrierColor: AppColors.scrim,
        builder: (ctx) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.8,
          maxChildSize: 0.95,
          builder: (ctx, sc) => ListView(
            controller: sc,
            padding: const EdgeInsets.fromLTRB(Sp.md, 0, Sp.md, Sp.lg),
            children: [
              Text(tl('إنذارات البدالة النشطة ({0})', [alarms.length]), style: AppType.sheetTitle()),
              const SizedBox(height: 8),
              // كهرباء البدالة أوّلاً (تُطفئ الكلّ إن تفاقمت)، ثمّ الأحدث.
              for (final a in [...alarms]
                ..sort((x, y) {
                  final p = (y.kind == HuaweiAlarmKind.oltPower ? 1 : 0) - (x.kind == HuaweiAlarmKind.oltPower ? 1 : 0);
                  return p != 0 ? p : (y.at ?? DateTime(0)).compareTo(x.at ?? DateTime(0));
                }))
                ListTile(
                  key: ValueKey('olt-alarm-${a.id}'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(_alarmIcon(a.kind),
                      color: a.kind == HuaweiAlarmKind.oltPower ? AppColors.error : AppColors.warning),
                  title: Text(_alarmTitle(a), maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    isoJoin([
                      if (_nameOf(a.ontLabel) case final n?) n,
                      if (a.ontLabel != null) a.ontLabel!,
                      if (a.ontLabel == null && a.slot != null) tl('البطاقة {0}', [a.slot!]),
                      if (NetworkDeviceLabels.since(a.at) case final s?) s,
                    ], ' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
        ),
      );

  Future<void> _showAutofind(List<HuaweiAutofind> auto) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        barrierColor: AppColors.scrim,
        builder: (ctx) => SafeArea(
          child: _AutofindSheet(
            initial: auto,
            canAdd: _canControlOnts,
            search: _searchNew,
            onAdd: (a) {
              Navigator.pop(ctx);
              _addFound(a);
            },
          ),
        ),
      );

  /// «SFP TX 7.2 dBm · 37°C · 3.15V · 39mA» — وحدة ضوء منفذ PON (هواوي)، أو `null`.
  String? _ponOpticsText(VsolPonPort p) {
    final o = _stats?.chassis?.ponOptics[p.index];
    if (o == null) return null;
    final parts = [
      if (o.txDbm != null) 'TX ${o.txDbm!.toStringAsFixed(1)} dBm',
      if (o.tempC != null) '${o.tempC!.round()}°C',
      if (o.voltV != null) '${o.voltV!.toStringAsFixed(2)}V',
      if (o.biasMa != null) '${o.biasMa!.round()}mA',
    ];
    return parts.isEmpty ? null : 'SFP ${parts.join(' · ')}';
  }

  List<Widget> _sections(VsolOltStats s) {
    // Keep each subscriber's position in PON/ONU order when filtering.
    final shown = _sorted(s.onus.indexed.where((entry) => _match(entry.$2)).toList());
    return [
      if (s.ponPorts.isNotEmpty) ...[
        const SizedBox(height: Sp.md),
        ExpandableSection(
          key: PageStorageKey('vsol-${widget.device.id}-pon'),
          initiallyExpanded: true,
          header: Row(children: [
            Icon(LucideIcons.splitSquareVertical300,
                size: 14, color: AppColors.brand),
            const SizedBox(width: 6),
            Text(tl('منافذ PON ({0}/{1})', [s.ponUp, s.ponPorts.length]),
                style: AppType.bodyBold()),
          ]),
          content: RepaintBoundary(
            child: DeskRows(children: [for (final p in s.ponPorts) _ponRow(p)]),
          ),
        ),
      ],
      const SizedBox(height: Sp.md),
      ExpandableSection(
        key: PageStorageKey('vsol-${widget.device.id}-onu'),
        initiallyExpanded: true,
        header: Row(children: [
          Icon(LucideIcons.users300, size: 14, color: AppColors.brand),
          const SizedBox(width: 6),
          Text(tl('المشتركون ({0})', [shown.length]), style: AppType.bodyBold()),
        ]),
        content: RepaintBoundary(child: _onuContent(shown)),
      ),
      if (s.uplinks.isNotEmpty) ...[
        const SizedBox(height: Sp.md),
        ExpandableSection(
          key: PageStorageKey('vsol-${widget.device.id}-up'),
          header: Row(children: [
            Icon(LucideIcons.network300, size: 14, color: AppColors.brand),
            const SizedBox(width: 6),
            Text(
                tl('منافذ الصعود ({0}'
                '/{1})', [s.uplinks.where((u) => u.up).length, s.uplinks.length]),
                style: AppType.bodyBold()),
          ]),
          content: DeskRows(children: [for (final u in s.uplinks) _upRow(u)]),
        ),
      ],
      // مواصفات الطراز من صفحة المصنّع — منفصلةٌ عن قراءات الجهاز عمداً.
      if (_profile.catalogSpecs != null) ...[
        const SizedBox(height: Sp.md),
        ExpandableSection(
          key: PageStorageKey('vsol-${widget.device.id}-specs'),
          header: Row(children: [
            Icon(LucideIcons.info300, size: 14, color: AppColors.brand),
            const SizedBox(width: 6),
            Text(tl('مواصفات الطراز {0}', [_profile.model ?? '']), style: AppType.bodyBold()),
          ]),
          content: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final line in _profile.catalogSpecs!)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('• $line', style: AppType.micro(color: AppColors.textMid)),
              ),
            const SizedBox(height: 2),
            Text(tl('من صفحة المصنّع — ليست قراءةً من الجهاز'),
                style: AppType.micro(color: AppColors.textLow)),
          ]),
        ),
      ],
    ];
  }

  // ══════════════════════════════════════════════════════════════
  // الحاسبة — كصفحة المايكروتك: الحقائق في شريط، والأرقام كبيرةً في صفّ، ومرور PON برسمٍ بنافذةٍ ثابتة،
  // ومنافذ PON والصعود جدولين جنباً إلى جنب، والمشتركون جدولاً طويلاً تُبنى صفوفه الظاهرة وحدها
  // (المالك ٢٤ أكتوبر: «بشكل حاسبة وليس موبايل»). الهاتف كما هو.
  // ══════════════════════════════════════════════════════════════
  Widget _deskBuild(VsolOltStats s) {
    final flow = _ponTotals(s);
    final ch = s.chassis;
    final offline = s.onusTotal - s.onusOnline;
    final techs = {for (final p in s.ponPorts) p.technology.prefix, for (final o in s.onus) o.technology.prefix}.toList()..sort();
    final descr = s.sysDescr?.split('\n').first.trim();
    final interval = _history.length >= 2
        ? _history.last.at.difference(_history.first.at) ~/ (_history.length - 1)
        : _interval;
    return Column(children: [
      DeskPanelCard(children: [
        _header(padding: EdgeInsets.zero),
        if (_error != null) _errorBox(margin: EdgeInsets.zero),
        DeskFactsBanner(facts: [
          (icon: LucideIcons.server300, label: tl('الاسم'), value: s.sysName?.isNotEmpty == true ? s.sysName! : widget.device.name),
          (icon: LucideIcons.tag300, label: tl('الطراز'), value: _profile.model ?? widget.device.model ?? _profile.label),
          if (descr != null && descr.isNotEmpty)
            (icon: LucideIcons.package300, label: tl('النظام'), value: descr.length > 48 ? '${descr.substring(0, 47)}…' : descr),
          if (s.uptime != null) (icon: LucideIcons.clock300, label: tl('يعمل منذ'), value: deskUptimeAr(s.uptime!)),
          if (techs.isNotEmpty) (icon: LucideIcons.layers300, label: tl('التقنية'), value: techs.join(' · ')),
        ]),
        DeskTilesRow(tiles: [
          DeskMetricTile(
            icon: LucideIcons.users300,
            label: tl('المشتركون'),
            color: s.onusOnline > 0 ? AppColors.success : AppColors.textLow,
            value: DeskBigValue('${s.onusOnline}/${s.onusTotal}', '', color: s.onusOnline > 0 ? AppColors.success : null),
            footer: deskSub(offline == 0 ? tl('كلّهم متّصلون') : tl('غير متّصل {0}', [offline]),
                color: offline > 0 ? AppColors.warningFill : null),
          ),
          DeskMetricTile(
            icon: LucideIcons.splitSquareVertical300,
            label: tl('منافذ PON'),
            color: AppColors.brand,
            value: DeskBigValue('${s.ponUp}/${s.ponPorts.length}', '', color: AppColors.brand),
            footer: deskSub(s.ponUp == s.ponPorts.length ? tl('كلّها تعمل') : tl('متوقّف {0}', [s.ponPorts.length - s.ponUp])),
          ),
          DeskRateTile(
            down: true,
            bps: flow?.down,
            label: tl('تحميل المشتركين'),
            measuring: _rates.isEmpty,
            note: flow == null ? null : (flow.partial ? tl('جزئيّ — منفذٌ لم يُقرأ') : tl('مجموع منافذ PON')),
          ),
          DeskRateTile(
            down: false,
            bps: flow?.up,
            label: tl('رفع المشتركين'),
            measuring: _rates.isEmpty,
            note: flow == null ? null : (flow.partial ? tl('جزئيّ — منفذٌ لم يُقرأ') : tl('مجموع منافذ PON')),
          ),
          if (ch != null && !ch.isEmpty) ...[
            DeskPercentTile(
              icon: LucideIcons.cpu300,
              label: tl('المعالج'),
              percent: ch.cpuPct?.toDouble(),
              sub: ch.ramBytes != null
                  ? tl('الذاكرة {0}', [iso(deskBytesShort(ch.ramBytes!))])
                  : (ch.ramPct != null ? tl('الذاكرة {0}', [iso('${ch.ramPct}%')]) : null),
            ),
            DeskTempTile(celsius: ch.boxTempC, label: tl('حرارة الجهاز')),
          ] else if (s.uplinks.isNotEmpty)
            DeskMetricTile(
              icon: LucideIcons.network300,
              label: tl('منافذ الصعود'),
              color: AppColors.brand,
              value: DeskBigValue('${s.uplinks.where((u) => u.up).length}/${s.uplinks.length}', '', color: AppColors.brand),
              footer: deskSub(tl('تعمل')),
            ),
        ]),
        // بطاقات الأولت وحالتها (هواوي) — والاستهلاك الكلّيّ رقاقةٌ فوقها.
        if (ch != null && ch.boards.isNotEmpty) _chassis(ch),
        DeskTrafficCard(
          samples: [for (final h in _history) (rx: h.down, tx: h.up)],
          capacity: _maxHistory,
          interval: interval,
          subtitle: tl('مجموع منافذ PON'),
        ),
      ]),
      const SizedBox(height: Sp.md),
      deskSideBySide(
        s.ponPorts.isEmpty
            ? null
            : ExpandableSection(
                key: PageStorageKey('vsol-${widget.device.id}-pon'),
                initiallyExpanded: true,
                header: DeskSectionHeader(
                    icon: LucideIcons.splitSquareVertical300,
                    title: tl('منافذ PON'),
                    count: s.ponPorts.length,
                    hint: tl('تعمل {0}', [s.ponUp])),
                content: RepaintBoundary(child: _deskPonTable(s.ponPorts)),
              ),
        s.uplinks.isEmpty
            ? null
            : ExpandableSection(
                key: PageStorageKey('vsol-${widget.device.id}-up'),
                initiallyExpanded: true,
                header: DeskSectionHeader(icon: LucideIcons.network300, title: tl('منافذ الصعود'), count: s.uplinks.length),
                content: _deskUplinksTable(s.uplinks),
              ),
      ),
      const SizedBox(height: Sp.md),
      ExpandableSection(
        key: PageStorageKey('vsol-${widget.device.id}-onu'),
        initiallyExpanded: true,
        header: DeskSectionHeader(
          icon: LucideIcons.users300,
          title: tl('المشتركون'),
          count: s.onus.indexed.where((e) => _match(e.$2)).length,
          hint: tl('متّصلٌ الآن {0}', [s.onusOnline]),
        ),
        content: RepaintBoundary(child: _deskOnuContent(s)),
      ),
      if (_profile.catalogSpecs != null) ...[
        const SizedBox(height: Sp.md),
        ExpandableSection(
          key: PageStorageKey('vsol-${widget.device.id}-specs'),
          initiallyExpanded: false,
          header: DeskSectionHeader(
              icon: LucideIcons.info300, title: tl('مواصفات الطراز {0}', [_profile.model ?? '']), hint: tl('من صفحة المصنّع')),
          content: DeskFactsGrid(facts: [
            for (final line in _profile.catalogSpecs!)
              Text('• $line', style: AppType.body(color: AppColors.textBody)),
          ]),
        ),
      ],
    ]);
  }

  /// مجموع معدّلات منافذ PON العاملة: التنزيل (ما يُرسله الأولت) والرفع، و«جزئيّ» إن جُهل بعضها.
  ({int down, int up, bool partial})? _ponTotals(VsolOltStats s) {
    if (_rates.isEmpty) return null;
    var down = 0.0, up = 0.0;
    var known = 0, unknown = 0;
    for (final p in s.ponPorts) {
      final t = _rates[p.label];
      if (t == null || !t.known) {
        if (p.up) unknown++;
        continue;
      }
      down += t.txBps!;
      up += t.rxBps!;
      known++;
    }
    if (known == 0) return null;
    return (down: down.round(), up: up.round(), partial: unknown > 0);
  }

  Widget _deskPonTable(List<VsolPonPort> ports) {
    int maxDown = 0, maxUp = 0;
    for (final p in ports) {
      final t = _rates[p.label];
      if (t != null && t.known) {
        maxDown = math.max(maxDown, t.txBps!.round());
        maxUp = math.max(maxUp, t.rxBps!.round());
      }
    }
    return DeskTable(
      columns: [(tl('المنفذ'), 3), (tl('المشتركون'), 3), (tl('التحميل ↓'), 3), (tl('الرفع ↑'), 3)],
      rows: [
        for (final p in ports)
          () {
            final t = _rates[p.label];
            return <Widget>[
              DeskNameCell(
                name: p.label,
                sub: p.up ? tl('يعمل') : tl('متوقّف'),
                tone: p.up ? AppTone.success : AppTone.neutral,
                dim: !p.up,
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(iso('${p.onuOnline}/${p.onuTotal}'), style: AppType.rowValue(color: AppColors.textHi)),
                const SizedBox(height: 5),
                ClipRRect(
                  borderRadius: BorderRadius.circular(R.pill),
                  child: LinearProgressIndicator(
                    value: p.onuTotal > 0 ? (p.onuOnline / p.onuTotal).clamp(0.0, 1.0) : 0,
                    minHeight: 4,
                    backgroundColor: AppColors.borderSoft,
                    valueColor: AlwaysStoppedAnimation(AppColors.success),
                  ),
                ),
              ]),
              DeskRateCell(bps: p.up ? t?.txBps?.round() : null, down: true, max: maxDown, live: p.up),
              DeskRateCell(bps: p.up ? t?.rxBps?.round() : null, down: false, max: maxUp, live: p.up),
            ];
          }(),
      ],
    );
  }

  /// منافذ الصعود من زاوية الأولت: الوارد من الشبكة والصادر إليها — لا «تحميل/رفع» مشتركٍ هنا.
  Widget _deskUplinksTable(List<VsolUplink> rows) {
    return DeskTable(
      columns: [(tl('المنفذ'), 3), (tl('السرعة'), 2), (tl('وارد'), 3), (tl('صادر'), 3)],
      rows: [
        for (final u in rows)
          () {
            final t = _rates[u.name];
            return <Widget>[
              DeskNameCell(name: u.name, sub: u.up ? tl('يعمل') : tl('متوقّف'), tone: u.up ? AppTone.success : AppTone.neutral, dim: !u.up),
              u.up && u.speedMbps > 0
                  ? Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: DeskPill(u.speedMbps >= 1000 ? '${u.speedMbps ~/ 1000}G' : '${u.speedMbps}M',
                          Grade.speedMbps(u.speedMbps)))
                  : deskDash(),
              DeskRateCell(bps: u.up ? t?.rxBps?.round() : null, down: true, max: 0, live: u.up),
              DeskRateCell(bps: u.up ? t?.txBps?.round() : null, down: false, max: 0, live: u.up),
            ];
          }(),
      ],
    );
  }

  Widget _deskOnuContent(VsolOltStats s) {
    final shown = _sorted(s.onus.indexed.where((e) => _match(e.$2)).toList());
    // عمود الضوء لكلّ جهازٍ يقرؤه — قبل وصول أوّل قراءة أيضاً («…»)، لا يغيب حتى تنتهي جولةٌ كاملة.
    final optics = s.onus.any((o) => o.reading?.rxDbm != null || _lightFor(o));
    final learned = s.onus.any((o) => o.online && _showsLearned(o));
    int maxDown = 0, maxUp = 0;
    for (final (_, o) in shown) {
      final t = _rates[o.label];
      if (t != null && t.known) {
        maxDown = math.max(maxDown, t.txBps!.round());
        maxUp = math.max(maxUp, t.rxBps!.round());
      }
    }
    final columns = <(String, int)>[
      ('#', 1),
      (tl('الـONU'), 5),
      (tl('ماك الـONU / الرقم'), 4),
      if (optics) (tl('الضوء'), 3),
      // HSGQ بلا عدّاداتٍ للـONU: العمودان يُحذفان لا يُملآن «يُحسب…» إلى الأبد.
      if (_profile.hasOnuCounters) ...[(tl('التحميل ↓'), 3), (tl('الرفع ↑'), 3)],
      if (learned) (tl('أجهزة خلفها'), 2),
      if (_canControlOnts) (tl('أوامر'), 1),
    ];
    final h = MediaQuery.sizeOf(context).height;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DeskPortFilterBar(
        hint: tl('ابحث بالاسم أو ONU أو MAC أو SN…'),
        chipLabel: tl('المتّصلون فقط'),
        connectedOnly: _onlineOnly,
        onQuery: (v) {
          if (_onuScroll.hasClients) _onuScroll.jumpTo(0);
          setState(() => _query = v);
        },
        onConnectedOnly: (v) {
          if (_onuScroll.hasClients) _onuScroll.jumpTo(0);
          setState(() => _onlineOnly = v);
        },
      ),
      const SizedBox(height: Sp.sm),
      RpSortChips(fields: _onuSortFields, value: _onuSort, onPick: _pickOnuSort),
      const SizedBox(height: Sp.md),
      if (shown.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(tl('لا مشتركين مطابقين'), style: AppType.body(color: AppColors.textLow)),
        )
      else
        DeskVirtualTable(
          columns: columns,
          itemCount: shown.length,
          maxHeight: (h * 0.7).clamp(320, 900).toDouble(),
          controller: _onuScroll,
          storageKey: PageStorageKey('vsol-${widget.device.id}-onu-table'),
          rowKey: (i) => ValueKey(shown[i].$2.label),
          cells: (i) {
            final (position, o) = shown[i];
            final t = _rates[o.label];
            final rx = o.reading?.rxDbm;
            return [
              Text('${position + 1}', style: AppType.label(color: AppColors.textLow)),
              DeskNameCell(
                name: o.name?.isNotEmpty == true ? o.name! : o.label,
                sub: isoJoin([
                  if (o.name?.isNotEmpty == true) o.label,
                  o.online ? tl('متّصل') : (VsolLivePanel.downText(o) ?? tl('غير متّصل')),
                  if (o.vendor != null) o.vendor!,
                ], ' · '),
                tone: o.online ? AppTone.success : AppTone.neutral,
                dim: !o.online,
                copy: o.name?.isNotEmpty == true,
              ),
              if (o.mac != null)
                DeskMonoCell(o.mac!, label: tl('ماك الـONU'))
              else if (o.serial != null)
                DeskMonoCell(o.serial!, label: tl('الرقم التسلسليّ'))
              else
                deskDash(),
              if (optics)
                (o.online && rx != null)
                    ? DeskDotValue(
                        value: rx.toStringAsFixed(1),
                        unit: 'dBm',
                        // سلّم الضوء نفسه في «شبكة الألياف» (FiberBands): جيّد فوق ‎-25، حدّي حتى ‎-27، ضعيف تحته.
                        color: FiberBands.tone(rx).fill)
                    : (o.online && _lightFor(o) && _epon.readingsAt == null)
                        ? Text('…', style: AppType.body(color: AppColors.textLow))
                        : deskDash(),
              if (_profile.hasOnuCounters) ...[
                DeskRateCell(bps: o.online ? t?.txBps?.round() : null, down: true, max: maxDown, live: o.online),
                DeskRateCell(bps: o.online ? t?.rxBps?.round() : null, down: false, max: maxUp, live: o.online),
              ],
              if (learned) _deskLearnedCell(o),
              if (_canControlOnts) _ontMenuButton(o),
            ];
          },
        ),
    ]);
  }

  /// عدد أجهزة المشترك خلف الـONU — بنقرةٍ تُفتح قائمة ماكاتها لتُنسخ.
  Widget _deskLearnedCell(VsolOnu o) {
    if (!o.online || !_showsLearned(o)) return deskDash();
    if (o.learnedMacs.isEmpty) {
      final loading = o.technology == VsolPonTechnology.epon
          ? _eponLoading
          : (_profile.readsHuaweiTables ? _macsLoading : _gponDetailsLoading);
      return Text(o.learnedMacsReadAt == null && loading ? '…' : '—', style: AppType.body(color: AppColors.textLow));
    }
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: InkWell(
        borderRadius: BorderRadius.circular(R.pill),
        onTap: () => showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tl('أجهزة خلف {0}\u200F ({1})', [o.name?.isNotEmpty == true ? o.name! : o.label, o.learnedMacs.length]),
                style: AppType.cardTitleBold()),
            content: SizedBox(
              width: 360,
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (o.learnedMacsReadAt != null)
                  Text(
                      tl('ماكات أجهزة المشترك · آخر قراءة {0}{1}', [_clock(o.learnedMacsReadAt!), o.learnedMacsComplete ? '' : tl(' · ناقصة')]),
                      style: AppType.muted(color: AppColors.textLow)),
                const SizedBox(height: Sp.sm),
                for (final mac in o.learnedMacs)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: SelectableText(mac, textDirection: TextDirection.ltr, style: AppType.rowValue()),
                  ),
              ]),
            ),
            actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(tl('إغلاق')))],
          ),
        ),
        child: DeskPill('${o.learnedMacs.length}', AppTone.brand),
      ),
    );
  }

  bool _match(VsolOnu o) {
    if (_onlineOnly && !o.online) return false;
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return '${o.label} ${o.name ?? ''} ${o.serial ?? ''} '
            '${o.mac ?? ''} ${o.vendor ?? ''} ${o.learnedMacs.join(' ')}'
        .toLowerCase()
        .contains(q);
  }

  Widget _ponRow(VsolPonPort p) => Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.surfaceSunken,
          borderRadius: BorderRadius.circular(R.sm),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(children: [
          Container(
            width: 4,
            height: 26,
            decoration: BoxDecoration(
              color: p.up ? AppColors.success : AppColors.textLow,
              borderRadius: BorderRadius.circular(R.sm),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.label, style: AppType.rowLabelBold()),
              Text(tl('{0}/{1} مشترك', [p.onuOnline, p.onuTotal]),
                  style: AppType.micro(color: AppColors.textMid)),
              if (_ponOpticsText(p) != null)
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(_ponOpticsText(p)!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.left,
                      style: AppType.micro(color: AppColors.textLow)),
                ),
            ]),
          ),
          _flow(p.label),
        ]),
      );

  Widget _onuContent(List<(int, VsolOnu)> shown) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: SizedBox(
                height: 34,
                child: TextField(
                  style: AppType.micro(),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: tl('ابحث بالاسم أو ONU أو MAC أو SN…'),
                    hintStyle: AppType.micro(color: AppColors.textLow),
                    prefixIcon: Icon(LucideIcons.search300,
                        size: 14, color: AppColors.textLow),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(R.sm),
                      borderSide: BorderSide(color: AppColors.border),
                    ),
                  ),
                  onChanged: (v) {
                    if (_onuScroll.hasClients) _onuScroll.jumpTo(0);
                    setState(() => _query = v);
                  },
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilterChip(
              label: Text(tl('المتّصلون'), style: AppType.micro()),
              selected: _onlineOnly,
              onSelected: (v) {
                if (_onuScroll.hasClients) _onuScroll.jumpTo(0);
                setState(() => _onlineOnly = v);
              },
              visualDensity: VisualDensity.compact,
            ),
          ]),
          const SizedBox(height: 8),
          RpSortChips(fields: _onuSortFields, value: _onuSort, onPick: _pickOnuSort),
          const SizedBox(height: 8),
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(tl('لا مشتركين مطابقين'),
                  style: AppType.micro(color: AppColors.textLow)),
            )
          else
            // الحاسبة: أطول (٧٠٪ من النافذة) والصفوف جنباً إلى جنب — نفس القائمة الافتراضيّة (تُبنى الظاهرة وحدها).
            LayoutBuilder(builder: (context, c) {
              final desk = DesktopScope.of(context);
              final cols = DeskRows.columnsFor(context, c.maxWidth, minTileWidth: 380, maxColumns: 3);
              final h = MediaQuery.sizeOf(context).height;
              return ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: desk ? (h * 0.7).clamp(320, 900) : (h * 0.52).clamp(240, 420),
                ),
                child: Scrollbar(
                  controller: _onuScroll,
                  thumbVisibility: true,
                  child: cols > 1
                      ? ListView.builder(
                          key: PageStorageKey('vsol-${widget.device.id}-onu-list-$cols'),
                          controller: _onuScroll,
                          primary: false,
                          shrinkWrap: true,
                          padding: const EdgeInsetsDirectional.only(end: 10),
                          itemCount: (shown.length + cols - 1) ~/ cols,
                          itemBuilder: (context, row) => Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (var k = 0; k < cols; k++) ...[
                                if (k > 0) const SizedBox(width: Sp.sm),
                                Expanded(
                                  child: row * cols + k < shown.length
                                      ? _onuRow(shown[row * cols + k].$2, shown[row * cols + k].$1 + 1)
                                      : const SizedBox.shrink(),
                                ),
                              ],
                            ],
                          ),
                        )
                      : ListView.builder(
                          key: PageStorageKey('vsol-${widget.device.id}-onu-list'),
                          controller: _onuScroll,
                          primary: false,
                          shrinkWrap: true,
                          padding: const EdgeInsetsDirectional.only(end: 10),
                          itemCount: shown.length,
                          findChildIndexCallback: (key) {
                            final index = shown
                                .indexWhere((entry) => ValueKey(entry.$2.label) == key);
                            return index < 0 ? null : index;
                          },
                          itemBuilder: (context, index) {
                            final (position, onu) = shown[index];
                            return _onuRow(onu, position + 1);
                          },
                        ),
                ),
              );
            }),
        ],
      );

  Widget _onuRow(VsolOnu o, int number) => Container(
        key: ValueKey(o.label),
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.surfaceSunken,
          borderRadius: BorderRadius.circular(R.sm),
          border: Border.all(color: AppColors.border),
        ),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(
              width: 4,
              height: 26,
              decoration: BoxDecoration(
                color: o.online ? AppColors.success : AppColors.textLow,
                borderRadius: BorderRadius.circular(R.sm),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                color: AppColors.brandSoftBg,
                borderRadius: BorderRadius.circular(R.sm),
              ),
              child: Text('$number',
                  semanticsLabel: tl('المشترك {0}', [number]),
                  style: AppType.microBold(color: AppColors.brand)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // الاسم والرقم وبجنبهما سطرا الترافيك؛ والماك والضوء تحتهما **بعرض الصفّ كلّه** — كان الترافيك عموداً
                    // بجنب الكلّ فيأكل من سطر الماك: على 320 (وعلى 360–390 بخطٍّ مكبَّر) يُقصّ آخر الماك بـ«…».
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          if (o.name?.isNotEmpty == true)
                            Copyable(
                              label: tl('اسم الـONU'),
                              value: o.name,
                              child: Text(o.name!, style: AppType.rowLabelBold()),
                            ),
                          Directionality(
                            textDirection: TextDirection.ltr,
                            child: Text(o.label,
                                textAlign: TextAlign.left,
                                style: AppType.rowLabelBold()),
                          ),
                        ]),
                      ),
                      // بلا عدّاداتٍ للـONU (HSGQ) لا سطر ترفك: «…» دائمٌ يوهم أنّ الرقم في الطريق.
                      if (o.online && _profile.hasOnuCounters) _flow(o.label),
                    ]),
                    // ماك **وحدة الـONU** — لا ماك جهاز المشترك (تلك تحته
                    // في «أجهزة خلف الـONU»). انظر `VsolOnu.mac`.
                    // العنوان العربيّ والقيمة اللاتينيّة كلٌّ في عنصره: في سطرٍ
                    // واحدٍ مختلط الاتّجاه كان يُقرأ «…01الـ MAC».
                    if (o.mac != null)
                      Row(children: [
                        Text(tl('ماك الـONU'),
                            style: AppType.micro(color: AppColors.textLow)),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Copyable(
                            label: tl('ماك الـONU'),
                            value: o.mac,
                            child: Directionality(
                              textDirection: TextDirection.ltr,
                              child: Text(o.mac!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppType.micro(color: AppColors.textMid)),
                            ),
                          ),
                        ),
                      ])
                    else
                      Copyable(
                        label: tl('الرقم التسلسليّ'),
                        value: o.serial,
                        child: Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            o.serial != null
                                ? 'SN ${o.serial}'
                                : (o.online ? '—' : tl('غير متّصل')),
                            textAlign: TextAlign.left,
                            style: AppType.micro(color: AppColors.textLow),
                          ),
                        ),
                      ),
                    if (o.online && o.reading != null)
                      _opticsLine(o)
                    else if (o.online && _lightFor(o))
                      _lightWaitLine(),
                    if (!o.online && VsolLivePanel.downText(o) != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(VsolLivePanel.downText(o)!,
                            style: AppType.micro(color: o.downCause == 'fiber' ? AppColors.warning : AppColors.textMid)),
                      ),
                  ]),
            ),
            if (_canControlOnts) _ontMenuButton(o),
          ]),
          if (o.online && _showsLearned(o)) _learnedMacs(o),
        ]),
      );

  /// هل لهذه الـONU قائمة «أجهزة خلف الـONU»؟ GPON من جدول VSOL، وEPON
  /// من جدول الجسر (حين يُقرأ لهذا المصنّع).
  bool _showsLearned(VsolOnu o) =>
      // GPON من جدول VSOL — لا جدول أجهزةٍ خلف الـONT لهواوي بعد.
      (o.technology == VsolPonTechnology.gpon && !_profile.readsGetTables) ||
      (_profile.readsBridgeFdb &&
          (o.learnedMacsReadAt != null || _eponLoading)) ||
      // هواوي: من سطر الأوامر ([_refreshHuaweiMacs]) — يظهر حين قُرئ أو يُقرأ.
      (_profile.readsHuaweiTables && (o.learnedMacsReadAt != null || _macsLoading));

  /// «الضوء ‎-13.5 dBm · 46°C · 3.32V · HWTC» — قراءة الـONU عند لحظتها.
  Widget _opticsLine(VsolOnu o) {
    final r = o.reading!;
    final parts = <String>[
      if (r.rxDbm != null) 'RX ${r.rxDbm!.toStringAsFixed(1)} dBm',
      if (r.txDbm != null) 'TX ${r.txDbm!.toStringAsFixed(1)} dBm',
      // ما يستقبله الأولت منها (الإشارة الصاعدة) — هواوي.
      if (r.oltRxDbm != null) 'OLT ${r.oltRxDbm!.toStringAsFixed(1)} dBm',
      if (r.tempC != null) '${r.tempC!.round()}°C',
      if (r.voltV != null) '${r.voltV!.toStringAsFixed(2)}V',
      if (o.vendor != null) o.vendor!,
    ];
    if (parts.isEmpty) return const SizedBox.shrink();
    final rx = r.rxDbm;
    // سلّم الضوء نفسه في «شبكة الألياف» (FiberBands) — لا يقول الأولت «سليم» لما تقول عنه شاشة الألياف «حدّي».
    final band = FiberBands.tone(rx);
    final tone = rx == null
        ? AppColors.textLow
        : (band == AppTone.success ? AppColors.textMid : (band == AppTone.warning ? AppColors.warning : AppColors.error));
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Text(parts.join(' · '),
            textAlign: TextAlign.left,
            style: AppType.micro(color: tone)),
      ),
    );
  }

  Widget _learnedMacs(VsolOnu o) {
    final epon = o.technology == VsolPonTechnology.epon;
    final loading = epon ? _eponLoading : (_profile.readsHuaweiTables ? _macsLoading : _gponDetailsLoading);
    // EPON: جهازٌ لا يكشف جدول الجسر — «غير متوفّر» لا «لا أجهزة».
    final unsupported = epon && _epon.fdbAt != null && !_epon.fdb.supported;
    // قائمةٌ قرأناها لهذه الـONU تُعرض ولو جاء المسح التالي ناقصاً.
    if (unsupported || o.learnedMacs.isEmpty || (!epon && !o.learnedMacsComplete)) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
          unsupported
              ? tl('أجهزة خلف الـONU: هذا الجهاز لا يكشف جدولها')
              : o.learnedMacsReadAt == null
                  ? (loading
                      ? tl('جارٍ قراءة أجهزة خلف الـONU…')
                      : tl('أجهزة خلف الـONU لم تُقرأ بعد'))
                  : (!o.learnedMacsComplete
                      ? tl('تعذّرت قراءة جدول الأجهزة كاملاً')
                      : tl('لا أجهزة متعلَّمة خلف الـONU الآن')),
          style: AppType.micro(color: AppColors.textLow),
        ),
      );
    }
    return Material(
      type: MaterialType.transparency,
      child: ExpansionTile(
        key: PageStorageKey('vsol-${widget.device.id}-${o.label}-macs'),
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 6),
        dense: true,
        visualDensity: VisualDensity.compact,
        iconColor: AppColors.textLow,
        collapsedIconColor: AppColors.textLow,
        // ⚠️ RLM ‏(U+200F) قبل القوس: بعد «ONU» اللاتينيّة يُرسم العدد في
        // الجهة الأخرى («الـ(2) ONU») لولاها.
        title: Text(tl('أجهزة خلف الـONU\u200F ({0})', [o.learnedMacs.length]),
            style: AppType.micro(color: AppColors.textMid)),
        subtitle: Text(
            tl('ماكات أجهزة المشترك · آخر قراءة {0}'
            '{1}', [_clock(o.learnedMacsReadAt!), o.learnedMacsComplete ? '' : tl(' · ناقصة')]),
            style: AppType.micro(color: AppColors.textLow)),
        children: [
          for (final mac in o.learnedMacs)
            Align(
              alignment: AlignmentDirectional.centerStart,
              // ExpansionTile stores a bool in PageStorage. Each selectable
              // line has a scroll position and must use a separate storage key.
              child: SelectableText(mac,
                  key: PageStorageKey(
                      'vsol-${widget.device.id}-${o.label}-$mac'),
                  textDirection: TextDirection.ltr,
                  style: AppType.micro()),
            ),
        ],
      ),
    );
  }

  Widget _upRow(VsolUplink u) => Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.surfaceSunken,
          borderRadius: BorderRadius.circular(R.sm),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(children: [
          Container(
            width: 4,
            height: 22,
            decoration: BoxDecoration(
              color: u.up ? AppColors.success : AppColors.textLow,
              borderRadius: BorderRadius.circular(R.sm),
            ),
          ),
          const SizedBox(width: 8),
          // اسم المنفذ يصغر قليلاً حين يضيق عنه الصفّ ولا يُقصّ: «TGigaEthernet0/1» كان «TGigaEther…» على 320 فيضيع رقم المنفذ.
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(u.name, maxLines: 1, style: AppType.rowLabelBold()),
            ),
          ),
          if (u.up) ...[
            const SizedBox(width: 4), // الاسم حين يملأ مكانه (مصغَّراً) لا يلاصق ترافيكه
            _flow(u.name, uplink: true),
            const SizedBox(width: 8),
          ],
          Text(u.up ? '${u.speedMbps}M' : '—',
              style: AppType.microBold(
                  color: u.up ? AppColors.textMid : AppColors.textLow)),
        ]),
      );

  Widget _tile(IconData icon, String label, String value, String unit,
          Color color) =>
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.surfaceSunken,
          borderRadius: BorderRadius.circular(R.sm),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(children: [
              Icon(icon, size: 12, color: color),
              const SizedBox(width: 4),
              // العنوان يصغر قليلاً حين تضيق البلاطة (ثلث 320) بدل «…».
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(label, maxLines: 1, style: AppType.microBold(color: AppColors.textMid)),
                ),
              ),
            ]),
            const SizedBox(height: 6),
            // اتّجاهٌ لاتينيٌّ مفروض — وإلّا رُسمت «13/26» مقلوبةً
            // في صفحةٍ عربيّة.
            // والرقم بوحدته يصغران معاً حين تضيق البلاطة ولا يُقصّ الرقم بـ«…»: «1.2 Gbps» كانت «1.2 G…» على 320، و«(جزئيّ)»
            // تقصّه بكلّ الهواتف. بعرض البلاطة كلّه وبمحاذاة اليسار — مكانه كما كان حين يتّسع.
            Directionality(
              textDirection: TextDirection.ltr,
              child: SizedBox(
                width: double.infinity,
                child: FittedBox(
                  key: ValueKey('olt-tile-value:$label'),
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart, // داخل الاتّجاه اللاتينيّ المفروض: البداية يسار
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(value,
                          maxLines: 1,
                          style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              height: 1,
                              color: color)),
                      if (unit.isNotEmpty) Text(unit, style: AppType.muted()),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );

  // ══════════════════════════════════════════════════════════
  // تنسيق
  // ══════════════════════════════════════════════════════════

  /// «٦٨ يوماً و٢ ساعة» — تُقرأ ولا تُفكّ.
  static String _uptime(Duration d) {
    if (d.inDays > 0) {
      final h = d.inHours % 24;
      return h > 0 ? tl('{0}ي {1}س', [d.inDays, h]) : arDays(d.inDays);
    }
    if (d.inHours > 0) return tl('{0}س {1}د', [d.inHours, d.inMinutes % 60]);
    return arMinutes(d.inMinutes);
  }

  /// معدّلٌ بالبت في الثانية ← نصّ. و`null` تُكتب «—» لا صفراً:
  /// «لا نعرف» ليست «لا مرور».
  static String _rate(double? bps) {
    if (bps == null) return '—';
    const u = ['bps', 'Kbps', 'Mbps', 'Gbps'];
    var v = bps;
    var i = 0;
    while (v >= 1000 && i < u.length - 1) {
      v /= 1000;
      i++;
    }
    return '${v.toStringAsFixed(v >= 100 || i == 0 ? 0 : 1)} ${u[i]}';
  }

  /// مجموع معدّلات منافذ PON — المعروفُ منها وحده.
  ///
  /// إن جهلنا بعضها (عدّادٌ التفّ بين لقطتين) نقول «جزئيّ» بدل أن
  /// نجمع ما نعرف ونُقدّمه مجموعاً كاملاً.
  ({String value, String note}) _ponFlow(VsolOltStats s) {
    if (_rates.isEmpty) return (value: '…', note: '');
    var total = 0.0;
    var unknown = 0;
    for (final p in s.ponPorts) {
      final t = _rates[p.label];
      if (t == null || !t.known) {
        unknown++;
        continue;
      }
      total += t.rxBps! + t.txBps!;
    }
    if (unknown == s.ponPorts.length) return (value: '—', note: '');
    return (value: _rate(total), note: unknown == 0 ? '' : tl(' (جزئيّ)'));
  }

  /// سطرا الوارد والصادر — معدّلاً إن عرفناه، وإلّا «…» حتّى اللقطة
  /// الثانية.
  ///
  /// [uplink]: منفذ صعود — «وارد» من الشبكة و«صادر» إليها كجدول الحاسبة ([_deskUplinksTable]). كان الصفّ على الهاتف يمرّ
  /// بسطرَي المشترك فيكتب «تنزيل» على ما **يصدره** المنفذ إلى الشبكة (رفع المشتركين) و«رفع» على ما يرد منها — مقلوباً.
  Widget _flow(String key, {bool uplink = false}) {
    final t = _rates[key];
    // ⚠️ **الاتّجاه من زاوية المشترك لا من زاوية الأولت.**
    //
    // `ifOutOctets` هو ما يُرسله الأولت نزولاً إلى الـONU — أي
    // **تنزيل** المشترك. و`ifInOctets` ما يصعد منه — أي **رفعه**.
    // قياسٌ فعليّ ٢٠٢٦-١٠-٠١ يؤكّده: `EPON0/1` خرج ٤٥ ميجابت ودخل
    // ٣٫١ — وهي نسبة الاستهلاك المنزليّ المعروفة، معكوسةً لو قرأناها
    // بالمقلوب.
    //
    // (بلاغ المستخدم على لوحة روجي ٢٠٢٦-٠٩-٢٨: «خابط أعلى أبلود
    // وعلى داونلود وهلشي خطأ»)
    Widget line(String tag, double? bps, Color c) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tag, style: AppType.micro(color: AppColors.textLow)),
            const SizedBox(width: 3),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(t == null ? '…' : _rate(bps),
                  style: AppType.micro(color: c)),
            ),
          ],
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: uplink
          ? [
              line(tl('▼ وارد'), t?.rxBps, AppColors.success),
              line(tl('▲ صادر'), t?.txBps, AppColors.brand),
            ]
          : [
              line(tl('▼ تحميل'), t?.txBps, AppColors.success),
              line(tl('▲ رفع'), t?.rxBps, AppColors.brand),
            ],
    );
  }

  static String _clock(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
}

/// لماذا لم يُقرأ قسم سطر الأوامر (هواوي) — يقوله صفّ «جودة الليف» بدل أن يختفي القسم بصمت.
enum _CliWhy { noCreds, denied, failed }

/// «إضافة جهاز جديد» (هواوي): ما اكتشفته البدالة ولم يُضف — يبحث الآن حين يُفتح فارغاً، و«ابحث من جديد» متى شاء الوكيل.
class _AutofindSheet extends StatefulWidget {
  const _AutofindSheet({required this.initial, required this.canAdd, required this.search, required this.onAdd});
  final List<HuaweiAutofind> initial;
  final bool canAdd;
  final Future<List<HuaweiAutofind>> Function() search;
  final ValueChanged<HuaweiAutofind> onAdd;

  @override
  State<_AutofindSheet> createState() => _AutofindSheetState();
}

class _AutofindSheetState extends State<_AutofindSheet> {
  late List<HuaweiAutofind> _found = widget.initial;
  bool _busy = false;
  bool _searched = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_found.isEmpty) _run();
  }

  Future<void> _run() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final f = await widget.search();
      if (!mounted) return;
      setState(() {
        _found = f;
        _searched = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e is HuaweiCliException ? e.message : tl('تعذّر البحث: {0}', [e]));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(Sp.md, 0, Sp.md, Sp.lg), children: [
      Text(_found.isEmpty ? tl('إضافة جهاز جديد') : tl('أجهزة جديدة تنتظر الإضافة ({0})', [_found.length]),
          style: AppType.sheetTitle()),
      const SizedBox(height: 4),
      Text(tl('صِل الجهاز الجديد بالليف وشغّله، فتكتشفه البدالة خلال دقيقةٍ تقريباً — ثمّ أضفه من هنا بإعداد جاره على المنفذ نفسه.'),
          style: AppType.muted()),
      const SizedBox(height: Sp.sm),
      if (_busy)
        Row(key: const ValueKey('autofind-busy'), children: [
          const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: Sp.sm),
          Expanded(child: Text(tl('يبحث في البدالة عن أجهزة جديدة…'), style: AppType.micro(color: AppColors.textMid))),
        ])
      else if (_error != null)
        Text(_error!, key: const ValueKey('autofind-error'), style: AppType.micro(color: AppColors.error))
      else if (_found.isEmpty && _searched)
        Text(tl('لم يظهر جهازٌ جديد بعد — تأكّد أنّ ضوء الليف في الجهاز ثابت ثمّ ابحث من جديد.'),
            key: const ValueKey('autofind-none'), style: AppType.micro(color: AppColors.textMid)),
      for (final a in _found)
        ListTile(
          key: ValueKey('autofind-${a.sn}'),
          contentPadding: EdgeInsets.zero,
          trailing: widget.canAdd
              ? FilledButton(
                  key: ValueKey('autofind-add-${a.sn}'),
                  onPressed: () => widget.onAdd(a),
                  child: Text(tl('إضافة')),
                )
              : null,
          leading: Icon(LucideIcons.router300, color: AppColors.brand),
          title: Directionality(
            textDirection: TextDirection.ltr,
            child: Text('GPON${a.slot}/${a.port} · ${a.equipment ?? ''}', textAlign: TextAlign.right),
          ),
          subtitle: Directionality(
            textDirection: TextDirection.ltr,
            child: Text(
              ['SN ${a.sn}', if (a.foundAt != null) HuaweiOntDetailsSheet.when(a.foundAt!)].join(' · '),
              textAlign: TextAlign.right,
            ),
          ),
        ),
      const SizedBox(height: Sp.xs),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          key: const ValueKey('autofind-search'),
          onPressed: _busy ? null : _run,
          icon: const Icon(LucideIcons.refreshCw300, size: 16),
          label: Text(tl('ابحث من جديد')),
        ),
      ),
    ]);
  }
}
