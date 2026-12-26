import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../api/device_config_api.dart';
import '../../../api/device_probe_api.dart';
import '../../../api/ubnt_api.dart';
import '../../../core/net/device_net.dart';
import '../../../core/net/huawei_ont_service.dart';
import '../../../core/net/ont_traffic.dart';
import '../../../core/net/zte_ont_service.dart';
import '../../../core/net/router_ops.dart';
import '../../../core/net/router_types.dart';
import '../../../core/net/tenda_service.dart';
import '../../../core/net/tplink_classic_service.dart';
import '../../../core/net/tplink_pharos_service.dart';
import '../../../services/agent_net_presence.dart';
import '../../../services/subscriber_refresh_signal.dart';
import '../../../services/vpn_now.dart';
import '../../../widgets/vpn_now_bar.dart' show VpnTag;
import '../../../core/widgets/metric_tile.dart';
import '../../../core/util/clipboard_helper.dart';
import '../../../core/widgets/copyable.dart';
import '../../network_devices/device_web_logins.dart';
import '../../network_devices/widgets/device_ip_link.dart';
import '../../../core/widgets/sheet_scaffold.dart';
import '../../../core/widgets/width_switch.dart';
import '../../../services/merged_mode.dart';
import '../../../services/permissions_service.dart';
import '../../../models/device_health.dart';
import '../sheets/device_config_sheet.dart';
import 'device_chip_micro.dart' show DeviceProbeBus;
import 'router_wifi_panel.dart';
import 'subscriber_traffic_chart.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../theme/typography.dart';
import '../../../core/widgets/app_sheet.dart';
import 'foldable_section.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'package:rad_mysvcs/core/util/format.dart' show arDays, arMinutes;

/// كارت «معلومات الجهاز» — يفحص IP المشترك عند أوّل بناء ويعرض قياسات
/// الجهاز. الشريحة 4 من إعادة التصميم (2026-08-29).
///
/// المخطّط يبني الكارت من ثلاث طبقات ثابتة:
///   1. **رأس**: أيقونة 18 بلون الـaccent + عنوان 14/w600 + حبّة حالة
///      ملوّنة دلاليّاً + زرّا `settings` و`sync` في الطرف.
///   2. **جسم القياسات**: بلاطات غاطسة (#F7F8F5 · r14) — ثلاث بالعرض
///      لـUbiquiti (الإشارة · SNR · CCQ)، وشبكة 2×2 لـONT (RX · TX ·
///      الفولتيّة · الحرارة).
///   3. **صفوف التفاصيل**: تسمية خافتة يمين وقيمة `ltr` يسار.
///
/// حالة الفحص لها رسم خاصّ في المخطّط (سطر «جارٍ فحص الجهاز تلقائيّاً…»
/// + هياكل نابضة) بدل الدوّارة الوسطى — تُشعر المدير أنّ الكارت سيمتلئ
/// لا أنّه عالق.
///
/// ⚠️ زرّا الرأس هما المدخل الوحيد لـ`DeviceConfigSheet` وللفحص اليدوي
/// — لا يُسقطان مهما تغيّر التصميم.
class DeviceProbeCard extends StatefulWidget {
  const DeviceProbeCard({
    super.key,
    this.ip = '',
    required this.username,
    this.company,
    this.subscriberIdx,
    this.slot = 1,
      this.onFold,
  });

  /// 1 = جهاز المشترك (آيبي الجلسة أو المخصّص)، 2 = «الجهاز الثاني» (نانو + راوتر — عنوانه واعتماده من إعداد المشترك).
  final int slot;

  /// يطوي القسم (صفحة المشترك تعطيه — [FoldableSection])؛ null = كرتٌ لا ينطوي.
  final VoidCallback? onFold;

  /// IP من SAS4 (framedipaddress). قد يكون فارغاً — الـprobe() داخلياً
  /// يجرّب customIp من DeviceConfig أوّلاً، فحتى المشتركون بلا session
  /// نشط يحصلون على فحص لو المدير خزّن customIp في إعدادات الجهاز.
  final String ip;
  final String username;

  /// شركة الصفّ في «كل الشركات» (null في الوضع العاديّ): إعداد الجهاز وافتراضات المدير من شركته، والفحص من الهاتف كما هو.
  /// حفظ إعداد الجهاز وحذفه لشركته كذلك منذ ٢١ نوفمبر (الدفعة ب — بمرجع نافذة مشتركه: [DeviceConfigSheet]).
  final String? company;

  /// رقم المشترك في شركته — لنافذته قبل حفظ إعداد جهازه في «كل الشركات» (null ⇒ مرجع النافذة المفتوحة بيوزره).
  final String? subscriberIdx;

  /// ما يرسمه الكارت ذو المفتاح [key] الآن — القراءة المعروضة ووقتها
  /// وملاحظة المدير — لـ«نسخ كلّ المعلومات». `null` حين لا يكون مركَّباً
  /// (خارج الشاشة): عندها يرسم حين يُركَّب ما في مخزن الفحص.
  ///
  /// 🐛 لماذا لا يكفي المخزن ([DeviceProbeApi.peek]): الكارت يُبقي آخر
  /// قراءةٍ ناجحة معروضةً إن فشل فحصٌ صامتٌ بعدها (نبضة الإشارة كلّ عشر
  /// ثوانٍ، أو سقف الخمس عشرة ثانية على رابطٍ ضعيف)، والمخزن يحفظ ذلك
  /// الفشل `null` — فكان النسخ يُسقط قراءاتٍ ظاهرةً على الشاشة. وملاحظته
  /// هي التي رسمها من آخر جلبٍ له، لا ما بقي في مخزن الإعداد.
  static DeviceCardShown? shownBy(GlobalKey key) {
    final s = key.currentState;
    if (s is! _DeviceProbeCardState || !s.mounted) return null;
    return (snap: s._snap, at: s._lastAt, notes: s._notes);
  }

  @override
  State<DeviceProbeCard> createState() => _DeviceProbeCardState();
}

/// ما يرسمه كارت الجهاز: [snap] القراءة المعروضة (`null` = لا قراءة: جارٍ
/// الفحص أو «غير متاح»)، و[at] وقتها، و[notes] ملاحظة المدير على الجهاز.
typedef DeviceCardShown = ({
  DeviceHealthSnapshot? snap,
  DateTime? at,
  String? notes,
});

class _DeviceProbeCardState extends State<DeviceProbeCard>
    with WidgetsBindingObserver {
  bool _loading = true;
  DeviceHealthSnapshot? _snap;

  /// بنگ سريع مستقلّ عن الفحص الكامل: `true` واصل · `false` غير واصل ·
  /// `null` لم يُحسم بعد (أو لا عنوان) — يملأ الحبّة فوراً قبل أن يكمل الفحص.
  bool? _reach;
  String? _notes;

  // ── طريق جهاز المشترك (٢٢ نوفمبر — المالك على هذا الكرت بـ«وضع VPN»: «ليش يظهر لا يستجيب وهو بي معلومات اكو وكذلك ترفك
  // وزر ريبوت ماكو؟») — كان الكرت يقرأ الجهاز مباشرةً من الموبايل وهو خارج شبكته، فلا قراءة ولا ترفك ولا زرّ، وفوق قراءة
  // الخادم «لا يستجيب» من بنگٍ لم يصل. الآن بالوضع يقرأه عبر ممرّ الخادم كقسم الأجهزة: كلّ ما يفتحه الكرت إلى الجهاز
  // (البنگ، الفحص، نبضات الترافيك، الإقلاع، واي فاي الراوتر) يمرّ بـ[_net]. موجة القائمة وغيرها تبقى مباشرة.

  /// الصفّ للشركة المفتوحة — الممرّ ممرّها (صفّ شركةٍ أخرى في «كل الشركات» لا يمرّ منه: شبكةٌ أخرى قد تحمل العنوان نفسه).
  bool _openCo = true;

  /// آخر طريقٍ قُرئ به ([_syncRoute] يعيد القراءة حين يتبدّل).
  bool? _lastVia;

  /// تبدّل الطريق وفحصٌ جارٍ ⇒ يُعاد بعده بالطريق الجديد.
  bool _routePending = false;

  /// «وضع VPN» شغّال ولأجهزته طريق، والصفّ للشركة المفتوحة ⇒ الجهاز عبر الممرّ.
  bool get _viaVpn => _openCo && DeviceNet.vpnOn();

  /// كلّ اتّصالٍ بالجهاز من هذا الكرت بطريقه الآن ([DeviceNet.cpeZone]) — المؤقّتات المُنشأة داخله تبقى فيه.
  V _net<V>(V Function() fn) => DeviceNet.cpeZone(_viaVpn, fn);

  /// [_net] لمن يأخذه معاملاً (لوحة واي فاي الراوتر).
  Future<T> _netF<T>(Future<T> Function() fn) => _net(fn);

  /// قائمة المتّصلين بالراوتر (آيبي/ماك/اسم) مطويّةٌ افتراضاً — تنفتح بنقر الوكيل فقط (المالك ١١ نوفمبر).
  bool _clientsExpanded = false;

  // ═══════════ الترافيك اللحظي ═══════════
  //
  // عدّادات البايت تصل أصلاً في كلّ استجابة `/status.cgi` — نفس الطلب
  // الذي يجريه الفحص. المعدّل فرق قراءتين مقسوماً على الزمن بينهما،
  // فالنبضة الأولى تزرع المرجع ولا تُنتج قيمة.
  //
  // ⚠️ **الجلسة تُفتح مرّة واحدة** ثمّ يُعاد استعمالها: تسجيل دخول كلّ
  // 3 ثوانٍ على معالج CPE ضعيف عبء لا مبرّر له، و`fetchStatus` تقبل
  // جلسة قائمة.
  static const _pulse = Duration(seconds: 3);

  /// نبضة إعادة فحص الإشارة.
  ///
  /// 🐛 بلاغ المستخدم: «اجعل إشارة النانو تتحدّث بوقت سريع مو ثابتة».
  /// وكان الكرت يفحص **مرّةً واحدة** ثمّ لا يُعيد إلّا إن تجاوزت اللقطة
  /// خمس دقائق — فالإشارة وCCQ يتجمّدان أمام الفنّيّ وهو يوجّه الطبق.
  /// عشرٌ تطابق لوحة UBNT في قسم الأجهزة (المسار المُثبَت).
  ///
  /// ⚠️ **`force: true` لا غنى عنه**: مخزن الفحص عمره خمس دقائق، ونداءٌ
  /// بلا إجبار يُعيد اللقطة نفسها فيبدو التحديث حيّاً وهو ميّت.
  static const _signalPulse = Duration(seconds: 10);
  Timer? _signalTimer;
  Timer? _agoTimer;
  Timer? _trafficTimer;

  /// وقت آخر لقطة ناجحة — لمؤشّر «آخر تحديث».
  DateTime? _lastAt;

  /// فحصٌ واحد في الطريق لا غير.
  ///
  /// 🐛 صار للكرت ثلاثة مصادر فحص: نبضة العشر ثوانٍ، والتحديث الفوريّ
  /// عند الفتح، والسحب للتحديث. وبلا حارس تتراكم ثلاث سلاسل دخولٍ
  /// على **جهاز المشترك نفسه** — وهو أضعف ما في الشبكة، ويُفحَص
  /// تحديداً لأنّه مشكوكٌ فيه. ثمّ تتسابق نتائجها فيرتدّ الكرت بين
  /// قراءةٍ جديدة وأخرى قديمة أمام عين المدير.
  bool _probing = false;
  bool _rebooting = false;
  UbntTrafficSession? _session;

  /// ترافيك الـONU (Huawei، ٢٢ أكتوبر): جلسة ويب معمَّرة تقرأ رأسَي صفحتي الواي فاي وLAN كلّ نبضة ([OntTrafficSession])،
  /// والمعدّل لكلّ واجهةٍ بوقت صفحتها ([OntTrafficMeter]).
  ///
  /// ⚠️ للمستخدم على الـONU **جلسةٌ واحدة**: دخولٌ جديد (فحص الجهاز، هاتفٌ آخر، صفحة الجهاز من متصفّح) يطرد جلستنا —
  /// قِيس على HS8545M. فقراءةٌ فارغة تعني «طُردنا»: نُغلق وننتظر [_ontRetry] ثمّ ندخل من جديد — لا كلّ نبضة، كي لا
  /// يتطاردَ هاتفان على المشترك نفسه.
  static const _ontPulse = Duration(seconds: 5);
  static const _ontRetry = Duration(seconds: 12);
  OntTrafficSession? _ontSession;
  final _ontMeter = OntTrafficMeter();
  DateTime? _ontRetryAt;

  /// TP-Link (١٠ نوفمبر): جلسة ويب واحدة لعمر الكرت، وكلّ نبضةٍ قراءةٌ خفيفة فيها ترافيك الجهاز الآن **والإشارة والجودة
  /// والمنافذ** معاً ([PharosLiveSession]). للجهاز جلسةٌ واحدة: إن طُردنا (دخل أحدٌ صفحته) نُغلق وننتظر — الخدمة نفسها
  /// تمنع الدخول دقيقتين ثمّ عشراً — ولا نطارده.
  static const _tpRetry = Duration(seconds: 15);
  PharosLiveSession? _tpSession;
  DateTime? _tpRetryAt;

  bool get _isTplink => _snap?.kind == DeviceKind.ubiquiti && (_snap?.ubnt?.isTplink ?? false);

  /// راوتر TP-Link الكلاسيكيّ (١١ نوفمبر): مصادقة Basic بلا جلسة — كلّ نبضةٍ صفحة الحالة وحدها (~٠٫٧ث: عدّادات WAN ومدّتا
  /// التشغيل والاتّصال)، وكلّ [_tcClientsEvery] نبضاتٍ صفحة الوايرلس (المتّصلون الآن). المعدّل = فرق عيّنتين.
  bool get _isTpClassic => _snap?.kind == DeviceKind.ubiquiti && (_snap?.ubnt?.isTpClassic ?? false);
  static const _tcClientsEvery = 4;
  TpClassicLive? _tcLast;
  int _tcPulses = 0;
  DateTime? _tcRetryAt;

  /// راوتر Tenda (١٢ نوفمبر): النبضة جلسةٌ قصيرة (دخول، الحالة، خروج) — الترافيك جاهزٌ منه، والمتّصلون ومدّة الاتّصال معه.
  bool get _isTenda => _snap?.kind == DeviceKind.ubiquiti && (_snap?.ubnt?.isTenda ?? false);

  /// راوترٌ بنبضةٍ حيّة بجلسةٍ مفتوحة (MER — Archer C64/C80، ١٢ نوفمبر): دخولٌ مرّة، ثمّ كلّ نبضةٍ عدّادات WAN (المعدّل فرق عيّنتين)
  /// ومدّة الاتّصال، والمتّصلون كلّ بضع نبضات ([RouterOps.openLive]).
  bool get _isRouterLive => _snap?.kind == DeviceKind.ubiquiti && RouterOps.hasLive(_snap?.ubnt?.vendor ?? '');
  RouterLive? _rlSession;
  RouterSample? _rlPrev;
  DateTime? _rlRetryAt;

  /// عمليّة على الراوتر (الواي فاي، إعادة التشغيل): النبضات تتوقّف (دخولها يُسقط جلسة العمليّة أو العكس)، وبعدها تُفتح جلسةٌ حيّة
  /// جديدة فوراً.
  bool _routerOp = false;

  /// قبل العمليّة (true): لا نبضة جديدة، والجارية تكمل أوّلاً (خروجها وسط العمليّة يُسقطها — حيّاً ١٢ نوفمبر على WR940N: الواي فاي
  /// «ما قبل الأمر»)، والجلسة الحيّة (MER) تُغلق قبل دخول العمليّة. بعدها (false): النبضة التالية بلا مهلة.
  Future<void> _routerOpBusy(bool busy) async {
    _routerOp = busy;
    if (busy) {
      final until = DateTime.now().add(const Duration(seconds: 12));
      while (_pulsing && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final s = _rlSession;
      _rlSession = null;
      _rlPrev = null;
      if (s != null) await s.close().timeout(const Duration(seconds: 5), onTimeout: () {});
      return;
    }
    _rlRetryAt = null;
    _tcRetryAt = null;
  }

  /// أُرسل أمر إعادة التشغيل (من الكرت أو بعد تغيير كلمة سرّ الواي فاي): لا نطرق الراوتر وهو يقلع، ولا رقمٌ قديم.
  void _routerRebooting() {
    _closeRouterLive();
    _rlRetryAt = DateTime.now().add(const Duration(seconds: 120));
    _tcRetryAt = DateTime.now().add(const Duration(seconds: 120));
    _loseTraffic();
  }

  void _closeRouterLive() {
    final s = _rlSession;
    _rlSession = null;
    _rlPrev = null;
    if (s != null) unawaited(s.close());
  }
  int? _lastRx;
  int? _lastTx;
  DateTime? _lastSample;
  int? _rxBps;
  int? _txBps;
  bool _pulsing = false;
  final _trafficHistory = SubscriberTrafficHistory();
  bool _trafficPaused = false;
  bool _trafficFailed = false;

  /// عدّادات الـONU لا ترى تحميل المشترك (حكم [OntTrafficSession] بالقياس — HS8546V2، ١٤ نوفمبر): لا رقم ناقص، والنبض يقف
  /// (لا دخول كلّ بضع ثوانٍ على جهازٍ لا يعطي الرقم). يُمسح حين يتبدّل الجهاز أو يُعاد الفحص بـ«حفظ وفحص».
  bool _trafficUncounted = false;

  /// سبب [_trafficUncounted] حين ليس عدّادات الـONU (null ⇒ جملتها): راوترٌ لا يعطي معدّلاً حيّاً أصلاً (Reyee القديم، ٢١ ديسمبر).
  String? _trafficNote;
  int _trafficEpoch = 0;

  bool _trafficCurrent(int epoch) => mounted && !_trafficPaused && epoch == _trafficEpoch;

  void _recordTraffic(int down, int up) {
    setState(() {
      _rxBps = down;
      _txBps = up;
      _trafficFailed = false;
      _trafficHistory.add(DateTime.now(), down, up);
    });
  }

  void _loseTraffic() {
    if (!mounted) return;
    setState(() {
      _rxBps = null;
      _txBps = null;
      _trafficFailed = true;
      _lastRx = null;
      _lastTx = null;
      _lastSample = null;
      _trafficHistory.gap(DateTime.now());
    });
  }

  /// الـONU لا يعدّ تحميل المشترك: الجلسة تُغلق والنبض يقف، وما رُسم (إن رُسم شيء) يُمسح — كان ناقصاً.
  void _ontTrafficUncounted() {
    _closeOntTraffic();
    _trafficTimer?.cancel();
    _trafficTimer = null;
    if (!mounted) return;
    setState(() {
      _trafficUncounted = true;
      _trafficFailed = false;
      _rxBps = null;
      _txBps = null;
      _trafficHistory.clear();
    });
  }

  void _stopTraffic({bool clear = false}) {
    _trafficEpoch++;
    _trafficFailed = false;
    if (clear) {
      _trafficUncounted = false;
      _trafficNote = null;
    }
    _trafficTimer?.cancel();
    _trafficTimer = null;
    _session?.close();
    _session = null;
    _closeOntTraffic();
    _ontRetryAt = null;
    _closeTplink();
    _tpRetryAt = null;
    _closeRouterLive();
    _rxBps = null;
    _txBps = null;
    _lastRx = null;
    _lastTx = null;
    _lastSample = null;
    if (clear) {
      _trafficHistory.clear();
    } else {
      _trafficHistory.gap(DateTime.now());
    }
  }

  Widget _trafficChart() => SubscriberTrafficChart(
    samples: _trafficHistory.samples, downBps: _rxBps, upBps: _txBps, unavailable: _trafficFailed,
    uncounted: _trafficUncounted,
    uncountedText: _trafficNote,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SubscriberRefreshSignal.tick.addListener(_onPullRefresh);
    // ٦ نوفمبر: «وضع VPN» ونتائج فحصه ⇒ الكرت يعرض قراءة الـVPN بدل «غير واصل»
    VpnNow.version.addListener(_onVpn);
    VpnNow.mode.addListener(_onVpn);
    _openCo = widget.company == null;
    _lastVia = _viaVpn;
    if (widget.company != null) unawaited(_resolveOpenCo());
    // ⚠️ اقرأ ما فحصته موجة القائمة قبل أن تفحص.
    //
    // كان الكارت يُطلق فحصاً كاملاً عند كل فتح بلا سؤال الكاش، بينما
    // شريحة القائمة تقرأه قراءةً متزامنة ولا تفحص أبداً. فالنتيجة:
    // جهاز يُفحص مرّة في القائمة ومرّة عند فتح كارته — ومعه دوّارة
    // تحميل تُوحي بأنّ شيئاً يجري وهو معروف أصلاً.
    //
    // نقرأ بالـusername أوّلاً (لا يلتبس مع تجاوز العنوان) ثمّ بالـIP.
    // النتيجة القديمة تُعرض أيضاً: الجهاز الذي فُحص مرّة لا ينبغي أن
    // يبدو مجهولاً بعدها. إن كانت قديمة نُحدّثها في الخلفيّة بلا دوّارة.
    final hit = DeviceProbeApi.peek(
      username: widget.username,
      slot: widget.slot,
      ip: widget.ip.trim(),
      company: widget.company,
    );
    if (hit != null) {
      _snap = hit.snap;
      _lastAt = hit.at;
      _loading = false;
      _maybeStartTraffic();
      _maybeStartSignal();
      _loadNotesOnly();
      // 🐛 كان: `if (hit.stale) _refreshQuietly()` — أي لا تحديث إلّا
      // إن تجاوزت اللقطة خمس دقائق. فمن يفتح كرت المشترك يرى أرقاماً
      // عمرها أربع دقائق **وهي معروضة كأنّها الآن**، ولا شيء يقول له.
      // والمدير يفتح الكرت تحديداً ليعرف حال الجهاز هذه اللحظة.
      //
      // الآن: يُرسم المخزَّن فوراً بلا دوّارة (فلا شاشة فارغة)، ويُطلق
      // فحصٌ **مُجبَر** في الخلفيّة يُحدّثه بعد ثانية أو ثانيتين.
      _refreshQuietly(force: true);
      return;
    }
    _run();
  }

  @override
  void didUpdateWidget(DeviceProbeCard old) {
    super.didUpdateWidget(old);
    // وصل عنوان المشترك بعد الفتح (من جلسة الساس)، أو تبدّل ⇒ أعد البنگ.
    if (old.ip != widget.ip || old.username != widget.username || old.company != widget.company) {
      _stopTraffic(clear: true);
      _maybeStartTraffic();
      _checkReach(force: true);
    }
    if (old.company != widget.company) {
      _openCo = widget.company == null;
      if (widget.company != null) unawaited(_resolveOpenCo());
      _syncRoute();
    }
  }

  /// شركة الصفّ هي المفتوحة؟ («كل الشركات» يحمل كلّ صفٍّ مفتاحه، والمفتوحة أيضاً.)
  Future<void> _resolveOpenCo() async {
    final key = widget.company;
    bool open;
    try {
      open = await MergedMode.isOpenKey(key);
    } catch (_) {
      open = false;
    }
    if (!mounted || key != widget.company || open == _openCo) return;
    setState(() => _openCo = open);
    _syncRoute();
  }

  /// تبدّل طريق الجهاز («وضع VPN» شُغّل أو أُطفئ، أو عُرفت شركة الصفّ): ما فُتح بالطريق القديم (جلسة الترافيك) يُغلق، ويُقرأ
  /// الجهاز بالجديد — والبنگ معه (حكمه القديم من طريقٍ آخر).
  void _syncRoute() {
    final via = _viaVpn;
    if (via == _lastVia) return;
    _lastVia = via;
    _stopTraffic(clear: true);
    _reach = null;
    if (_probing) {
      _routePending = true;
      return;
    }
    _run(force: true);
  }

  /// بنگ سريع — مستقلٌّ عن الفحص الكامل: يُظهر «واصل/لا» خلال ~ثانية بدل
  /// انتظار الدخول والقراءة. لا ينتظر جلسة الساس (customIp يكفي).
  Future<void> _checkReach({bool force = false}) async {
    final r = await _net(() => DeviceProbeApi.reachable(
          fallbackIp: widget.ip,
          subscriberUsername: widget.username,
          slot: widget.slot,
          company: widget.company,
          force: force,
        ));
    if (mounted) setState(() => _reach = r);
  }

  /// الجهاز مفحوص أصلاً: نكمل بجلب الملاحظات بلا دوّارة ولا فحص.
  /// السحب للتحديث يصل هذا الكرت عبر الإشارة — لا عبر الأب.
  ///
  /// وأشدّ ما يحتاجها حالتان لا نبضة دوريّة لهما أصلاً: جهاز ONT،
  /// وجهازٌ تعذّر الوصول إليه (`_snap == null`) — وهو بالضبط ما يسحب
  /// المدير ليُعيد المحاولة عليه.
  void _onPullRefresh() {
    if (!mounted) return;
    _run(force: true);
  }

  @override
  void dispose() {
    VpnNow.version.removeListener(_onVpn);
    VpnNow.mode.removeListener(_onVpn);
    SubscriberRefreshSignal.tick.removeListener(_onPullRefresh);
    WidgetsBinding.instance.removeObserver(this);
    _stopTraffic();
    _signalTimer?.cancel();
    _agoTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // ⚠️ بدون هذا يبقى المؤقّت يطرق جهاز المشترك كلّ 3 ثوانٍ والتطبيق
    // في الخلفيّة — شاشة التفاصيل كانت خالية من أيّ مراقب دورة حياة.
    if (state == AppLifecycleState.resumed) {
      setState(() => _trafficPaused = false);
      _maybeStartTraffic();
      _maybeStartSignal();
    } else {
      _trafficPaused = true;
      _stopTraffic();
      _signalTimer?.cancel();
      _signalTimer = null;
      _agoTimer?.cancel();
      _agoTimer = null;
    }
  }

  /// إعادة فحصٍ دوريّة للإشارة — لأجهزة Ubiquiti وحدها.
  ///
  /// ONT مستثناة كما في الترافيك: عميل Huawei يكشط صفحة ومهلاته ١٥
  /// ثانية، فطرقُه كلّ عشر ثوانٍ يُنتج طابوراً لا تحديثاً.
  void _maybeStartSignal() {
    if (_signalTimer != null) return;
    if (_snap?.kind != DeviceKind.ubiquiti) return;
    _signalTimer = Timer.periodic(_signalPulse, (timer) {
      // TP-Link: الفحص الدوريّ يقرأ بجلسة الكرت الحيّة (طلبٌ واحد). بلاها يكون دخولاً وخروجاً كاملين كلّ عشر ثوانٍ على
      // معالج الجهاز — والنبضة الحيّة نفسها تعيد فتح الجلسة وتحدّث الإشارة، فلا حاجة له.
      if (_isTplink && !TplinkPharosService.hasLive(_snap!.ip)) return;
      // الراوتر الكلاسيكيّ وTenda: نبضتهما الحيّة تحدّث المتّصلين والمدّة — فحصٌ كاملٌ فوقها حملٌ بلا فائدة على معالجٍ صغير.
      if ((_isTpClassic || _isTenda || _isRouterLive) && _trafficTimer != null) return;
      // ميكروتك (١٦ نوفمبر): نبضته الحيّة تحدّث الإشارة والمتّصلين بجلسةٍ واحدة؛ بلاها (SSH وحده أو رفض) لا دخولٌ جديدٌ كلّ عشر
      // ثوانٍ — قواعد الحظر بميكروتك تعدّ الاتّصالات الجديدة، وسجلّه يمتلئ.
      if (_snap?.ubnt?.isMikrotik ?? false) return;
      // جهاز وصفة («الكاشف»): لا نبضة حيّة له ⇒ فحصٌ كلّ نصف دقيقة. ومن وصفته تدخل بكلمة مرور لا يُعاد من نفسه: كلّ مرّةٍ دخولٌ جديد عليه.
      if ((_snap?.ubnt?.isRecipe ?? false) && (timer.tick % 3 != 0 || DeviceProbeApi.recipeSignsIn(_snap!.ubnt!.recipeId))) return;
      _refreshQuietly(force: true);
    });
    // عدّاد «آخر تحديث» يتقدّم بنفسه ولو لم يصل جديد — وإلّا جمد
    // النصّ على «قبل ٣ د» بينما الوقت يمضي.
    _agoTimer ??= Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
  }

  /// نبضات الترافيك بطريق الجهاز الآن ([_net]) — مؤقّتاتها تبقى فيه، وتبدّل الطريق يوقفها ويبدؤها من جديد ([_syncRoute]).
  void _maybeStartTraffic() => _net(_maybeStartTrafficNow);

  void _maybeStartTrafficNow() {
    if (_trafficTimer != null || _trafficPaused) return;
    final snap = _snap;
    // ⚠️ الشرط على **نوع الجهاز** لا على وجود عدّادات في لقطة الفحص:
    // لقطة الفحص تأتي من `status.cgi` وهو لا يُصدّر عدّادات بايت على
    // airOS — لذلك كان الشرط السابق (`ubnt?.rxBytes != null`) يمنع
    // الاستطلاع من البدء إطلاقاً، فتبقى بلاطة SNR إلى الأبد.
    // العدّادات تأتي من SSH كما تفعل لوحة الأجهزة، وهو المسار المُثبَت.
    //
    // ONT (٢٢ أكتوبر): بلا عدّادٍ في صفحة البصريّات — العدّادات في صفحتي الواي فاي وLAN، تُقرأ رؤوسهما وحدها (~٠٫٧ث لكلٍّ
    // بدل ١–٤ث كاملةً) كلّ [_ontPulse].
    if (snap == null) return;
    if (snap.kind == DeviceKind.ont) {
      // حُكم على عدّاداته في هذا الكرت ⇒ لا نبض حتى يتبدّل الجهاز أو يُعاد فتح الكرت.
      if (_trafficUncounted) return;
      // بعد لحظة لا فوراً: الفحص الذي جاء بنا ما زال يحمل `_probing` حتّى يعود — والنبضة الفوريّة كانت تُتخطّى فتنتظر
      // الدورة التالية (أوّل رقمٍ بعد ~٢٥ث من فتح الصفحة).
      Timer(const Duration(milliseconds: 300), _pulseOntTraffic);
      _trafficTimer = Timer.periodic(_ontPulse, (_) => _pulseOntTraffic());
      return;
    }
    if (snap.kind != DeviceKind.ubiquiti) return;
    if (snap.ubnt?.isRecipe ?? false) {
      // جهاز وصفة («الكاشف»): الوصفة لا تعطي معدّلاً حيّاً، ولا تُفتح عليه جلسة SSH النانو — سطرٌ يقول ذلك، لا «تعذّر».
      setState(() {
        _trafficUncounted = true;
        _trafficNote = snap.ubnt!.isRouter ? tl('حركة البيانات: هذا الراوتر لا يعطيها لحظيّاً') : null;
      });
      return;
    }
    if (snap.ubnt?.isTplink ?? false) {
      // TP-Link: لا SSH — صفحة الجهاز نفسها تعطي معدّل الترافيك جاهزاً.
      _pulseTplink();
      _trafficTimer = Timer.periodic(_pulse, (_) => _pulseTplink());
      return;
    }
    if (snap.ubnt?.isTpClassic ?? false) {
      // الراوتر الكلاسيكيّ: لا SSH ولا معدّلٌ جاهز — عدّادات WAN من صفحة الحالة، والمعدّل فرق عيّنتين.
      _tcLast = null;
      _tcPulses = 0;
      _pulseTpClassic();
      _trafficTimer = Timer.periodic(_pulse, (_) => _pulseTpClassic());
      return;
    }
    if (snap.ubnt?.isTenda ?? false) {
      // Tenda: الترافيك جاهزٌ من صفحة الحالة (KB/s) — لا فرق عدّادات.
      _pulseTenda();
      _trafficTimer = Timer.periodic(_pulse, (_) => _pulseTenda());
      return;
    }
    if (RouterOps.hasLive(snap.ubnt?.vendor ?? '')) {
      _rlPrev = null;
      _pulseRouterLive();
      _trafficTimer = Timer.periodic(_pulse, (_) => _pulseRouterLive());
      return;
    }
    if (snap.ubnt?.isRouter ?? false) {
      // راوترٌ بلا نبضةٍ حيّة بعد: لا جلسة SSH النانو عليه (منفذٌ مقفول ودخولٌ بـubnt) — «تعذّرت قراءة الترافيك» صراحةً.
      _loseTraffic();
      return;
    }
    _pulseTraffic(); // نبضة فوريّة تزرع المرجع بلا انتظار 3 ثوانٍ
    _trafficTimer = Timer.periodic(_pulse, (_) => _pulseTraffic());
  }

  /// نبضة TP-Link: الجلسة تُفتح مرّةً (بالاعتماد الذي دخل به الفحص)، ثمّ قراءةٌ خفيفة واحدة تحدّث الترافيك والإشارة معاً.
  Future<void> _pulseTplink() async {
    if (_pulsing || !mounted || _trafficPaused) return;
    final epoch = _trafficEpoch;
    final retryAt = _tpRetryAt;
    if (_tpSession == null && retryAt != null && DateTime.now().isBefore(retryAt)) return;
    _pulsing = true;
    try {
      if (_tpSession == null) {
        final creds = await DeviceProbeApi.resolveTplinkCreds(
          fallbackIp: widget.ip,
          subscriberUsername: widget.username,
      slot: widget.slot,
          company: widget.company,
        );
        if (!_trafficCurrent(epoch)) return;
        if (creds == null) {
          _loseTraffic();
          _tpRetryAt = DateTime.now().add(_tpRetry);
          return;
        }
        final session = await PharosLiveSession.open(ip: creds.ip, user: creds.user, pass: creds.pass);
        if (!_trafficCurrent(epoch)) {
          if (session != null) unawaited(session.close());
          return;
        }
        if (session == null) {
          // مشغول/مرفوض/لا يجاوب — الخدمة تحفظ السبب ومهلته؛ نعيد السؤال بعد قليل بلا طرقٍ على الجهاز.
          _loseTraffic();
          _tpRetryAt = DateTime.now().add(_tpRetry);
          return;
        }
        _tpSession = session;
      }
      final sess = _tpSession!;
      final live = await sess.sample();
      if (!_trafficCurrent(epoch)) return;
      if (live == null) {
        // طُردنا (أحدٌ دخل صفحة الجهاز) أو تعثّرت ثلاث قراءات: نُغلق ولا يبقى رقمٌ قديم معروضاً كأنّه الآن.
        if (sess.lost || sess.misses >= 3) {
          _closeTplink();
          _tpRetryAt = DateTime.now().add(_tpRetry);
        }
        _loseTraffic();
        return;
      }
      final snap = _snap;
      final u = snap?.ubnt;
      if (snap != null && u != null && u.isTplink) {
        setState(() {
          _snap = DeviceHealthSnapshot(kind: snap.kind, ip: snap.ip, ubnt: live.applyTo(u));
          _lastAt = DateTime.now();
        });
      }
      final down = live.downBps;
      final up = live.upBps;
      if (down != null && up != null) _recordTraffic(down, up);
    } catch (_) {
      if (_trafficCurrent(epoch)) {
        _closeTplink();
        _tpRetryAt = DateTime.now().add(_tpRetry);
        _loseTraffic();
      }
    } finally {
      _pulsing = false;
    }
  }

  void _closeTplink() {
    final s = _tpSession;
    _tpSession = null;
    if (s != null) unawaited(s.close());
  }

  /// نبضة الراوتر الكلاسيكيّ: صفحة الحالة (عدّادات WAN + مدّة التشغيل + مدّة الاتّصال) كلّ نبضة، وصفحة الوايرلس كلّ
  /// [_tcClientsEvery] نبضات. بالاعتماد الذي دخل به الفحص ([DeviceProbeApi.resolveTplinkCreds]). تعثّرٌ ⇒ لا رقمٌ قديم يُعرض
  /// كأنّه الآن، ومهلة [_tpRetry] قبل السؤال ثانيةً.
  Future<void> _pulseTpClassic() async {
    if (_pulsing || !mounted || _trafficPaused || _routerOp) return;
    final epoch = _trafficEpoch;
    final retryAt = _tcRetryAt;
    if (retryAt != null && DateTime.now().isBefore(retryAt)) return;
    _pulsing = true;
    try {
      final creds = await DeviceProbeApi.resolveTplinkCreds(
        fallbackIp: widget.ip,
        subscriberUsername: widget.username,
      slot: widget.slot,
        company: widget.company,
      );
      if (!_trafficCurrent(epoch)) return;
      if (creds == null) {
        _loseTraffic();
        _tcRetryAt = DateTime.now().add(_tpRetry);
        return;
      }
      // عيّنة الحالة (+ الوايرلس كلّ [_tcClientsEvery]) — الفيرموير الأحدث بجلسةٍ واحدةٍ لكلّ نبضة (دخول، صفحة، خروج).
      final wantClients = _tcPulses % _tcClientsEvery == 0;
      final got = await TplinkClassicService.pulse(creds.ip, creds.user, creds.pass, clients: wantClients);
      if (!_trafficCurrent(epoch)) return;
      final live = got.live;
      if (live == null) {
        _tcLast = null;
        _loseTraffic();
        _tcRetryAt = DateTime.now().add(_tpRetry);
        return;
      }
      _tcRetryAt = null;
      _tcPulses++;
      final clients = got.clients;
      final snap = _snap;
      final u = snap?.ubnt;
      if (snap != null && u != null && u.isTpClassic) {
        setState(() {
          _snap = DeviceHealthSnapshot(
            kind: snap.kind,
            ip: snap.ip,
            ubnt: u.withLive(
              uptimeSeconds: live.uptimeSeconds,
              wanOnlineSeconds: live.wanOnlineSeconds,
              peerCount: clients,
            ),
          );
          _lastAt = DateTime.now();
        });
      }
      final prev = _tcLast;
      _tcLast = live;
      final rate = prev == null ? null : tpClassicRate(prev, live);
      if (rate != null) _recordTraffic(rate.down, rate.up);
    } catch (_) {
      if (_trafficCurrent(epoch)) {
        _tcLast = null;
        _tcRetryAt = DateTime.now().add(_tpRetry);
        _loseTraffic();
      }
    } finally {
      _pulsing = false;
    }
  }

  /// نبضة Tenda: دخول ⇒ صفحة الحالة ⇒ خروج (الراوتر يقبل أربع جلساتٍ معاً فلا نطرد أحداً، ولا جلسةٌ تبقى لو أُغلق التطبيق).
  /// الترافيك جاهزٌ منه (KB/s ⇒ بت/ثانية)، ومعه عدد المتّصلين ومدّة الاتّصال. تعثّرٌ ⇒ لا رقمٌ قديم، ومهلةٌ قبل السؤال ثانيةً.
  Future<void> _pulseTenda() async {
    if (_pulsing || !mounted || _trafficPaused || _routerOp) return;
    final epoch = _trafficEpoch;
    final retryAt = _tcRetryAt;
    if (retryAt != null && DateTime.now().isBefore(retryAt)) return;
    _pulsing = true;
    try {
      final creds = await DeviceProbeApi.resolveTplinkCreds(
        fallbackIp: widget.ip,
        subscriberUsername: widget.username,
      slot: widget.slot,
        company: widget.company,
      );
      if (!_trafficCurrent(epoch)) return;
      if (creds == null) {
        _loseTraffic();
        _tcRetryAt = DateTime.now().add(_tpRetry);
        return;
      }
      final live = await TendaService.sample(creds.ip, creds.pass);
      if (!_trafficCurrent(epoch)) return;
      if (live == null) {
        _loseTraffic();
        _tcRetryAt = DateTime.now().add(_tpRetry);
        return;
      }
      _tcRetryAt = null;
      final snap = _snap;
      final u = snap?.ubnt;
      if (snap != null && u != null && u.isTenda) {
        setState(() {
          _snap = DeviceHealthSnapshot(
            kind: snap.kind,
            ip: snap.ip,
            ubnt: u.withLive(wanOnlineSeconds: live.wanOnlineSeconds, peerCount: live.online),
          );
          _lastAt = DateTime.now();
        });
      }
      final down = live.downBps;
      final up = live.upBps;
      if (down != null && up != null) _recordTraffic(down, up);
    } catch (_) {
      if (_trafficCurrent(epoch)) {
        _tcRetryAt = DateTime.now().add(_tpRetry);
        _loseTraffic();
      }
    } finally {
      _pulsing = false;
    }
  }

  /// نبضة الراوتر الحيّة (MER): الجلسة تُفتح مرّةً بالاعتماد الذي دخل به الفحص، ثمّ عيّنةٌ كلّ نبضة؛ المعدّل فرق عيّنتين. تعثّرٌ
  /// مكرّر أو طردٌ ⇒ تُغلق ومهلةٌ قبل فتح غيرها — ولا رقمٌ قديم يُعرض كأنّه الآن.
  Future<void> _pulseRouterLive() async {
    if (_pulsing || _probing || !mounted || _trafficPaused || _routerOp) return;
    final epoch = _trafficEpoch;
    final retryAt = _rlRetryAt;
    if (_rlSession == null && retryAt != null && DateTime.now().isBefore(retryAt)) return;
    final vendor = _snap?.ubnt?.vendor ?? '';
    _pulsing = true;
    try {
      if (_rlSession == null) {
        final c = await _routerCreds();
        if (!_trafficCurrent(epoch)) return;
        if (c == null) {
          _loseTraffic();
          _rlRetryAt = DateTime.now().add(_tpRetry);
          return;
        }
        final s = await RouterOps.openLive(vendor, c.ip, c.user, c.pass);
        if (!_trafficCurrent(epoch)) {
          if (s != null) unawaited(s.close());
          return;
        }
        if (s == null) {
          _loseTraffic();
          _rlRetryAt = DateTime.now().add(_tpRetry);
          return;
        }
        _rlSession = s;
        _rlPrev = null;
      }
      final sess = _rlSession!;
      final x = await sess.sample();
      if (!_trafficCurrent(epoch)) return;
      if (x == null) {
        if (sess.lost) {
          _closeRouterLive();
          _rlRetryAt = DateTime.now().add(_tpRetry);
        }
        _loseTraffic();
        return;
      }
      _rlRetryAt = null;
      final snap = _snap;
      final u = snap?.ubnt;
      // راوترٌ لا يعطي معدّلاً حيّاً أصلاً (Reyee القديم): سطر السبب بدل الرسم، والنبضة تبقى للمتّصلين وحدهم (بطيئةٌ من جهتها).
      if (x.rateless && !_trafficUncounted) {
        setState(() {
          _trafficUncounted = true;
          _trafficNote = tl('حركة البيانات: هذا الراوتر لا يعطيها لحظيّاً');
          _trafficFailed = false;
          _rxBps = null;
          _txBps = null;
          _trafficHistory.clear();
        });
      }
      if (snap != null &&
          u != null &&
          u.vendor == vendor &&
          (x.wanOnlineSeconds != null || x.clients != null || x.online != null || x.signalDbm != null || x.ccq != null)) {
        setState(() {
          _snap = DeviceHealthSnapshot(
            kind: snap.kind,
            ip: snap.ip,
            ubnt: u.withLive(
              wanOnlineSeconds: x.wanOnlineSeconds,
              peerCount: x.clients?.length ?? x.online,
              clients: x.clients,
              // نانو ميكروتك: إشارة الوصلة وجودتها من الجلسة الحيّة نفسها
              signalDbm: x.signalDbm,
              ccqPercent: x.ccq,
            ),
          );
          _lastAt = DateTime.now();
        });
      }
      final prev = _rlPrev;
      _rlPrev = x;
      if (x.downBps != null && x.upBps != null) {
        _recordTraffic(x.downBps!, x.upBps!);
      } else if (prev != null) {
        final r = routerRate(prev, x);
        if (r != null) _recordTraffic(r.down, r.up);
      }
    } catch (_) {
      if (_trafficCurrent(epoch)) {
        _closeRouterLive();
        _rlRetryAt = DateTime.now().add(_tpRetry);
        _loseTraffic();
      }
    } finally {
      _pulsing = false;
    }
  }

  /// نبضة ترافيك الـONU: جلسةٌ تُفتح مرّةً (باعتمادات شركة المشترك وعنوانه المثبَّت — كالفحص حرفاً)، ثمّ قراءةٌ ومعدّل.
  Future<void> _pulseOntTraffic() async {
    // فحصٌ جارٍ يدخل على الجهاز نفسه — دخولنا الآن يطرده (جلسةٌ واحدة) أو يطردنا؛ ننتظر النبضة التالية. وأمر إعادة تشغيلٍ
    // جارٍ مثله: دخولنا أو خروجنا وسطه يُنهي جلسته (ZTE: الجلسة بعنوان الطالب).
    if (_pulsing || _probing || _rebooting || !mounted || _trafficPaused) return;
    final epoch = _trafficEpoch;
    final retryAt = _ontRetryAt;
    if (_ontSession == null && retryAt != null && DateTime.now().isBefore(retryAt)) return;
    _pulsing = true;
    try {
      if (_ontSession == null) {
        final creds = await DeviceProbeApi.resolveOntCreds(
          fallbackIp: widget.ip,
          subscriberUsername: widget.username,
      slot: widget.slot,
          company: widget.company,
        );
        if (!_trafficCurrent(epoch)) return;
        if (creds == null) { _loseTraffic(); return; }
        // جهازٌ حُكم عليه قبل قليل (كرتٌ سابق): لا دخول ولا نبض — السبب مباشرةً.
        if ((_snap?.ont?.isZte ?? false) && OntTrafficSession.knownUncounted(creds.ip)) {
          _ontTrafficUncounted();
          return;
        }
        final session = await OntTrafficSession.open(
          ip: creds.ip,
          user: creds.user,
          pass: creds.pass,
          // ZTE (٢٥ أكتوبر) بجلسته وصفحاته؛ وإلّا هواوي كما كان
          vendor: _snap?.ont?.vendor ?? 'huawei',
        );
        if (!_trafficCurrent(epoch)) { if (session != null) unawaited(session.close()); return; }
        _ontSession = session;
        if (_ontSession == null) {
          _loseTraffic();
          _ontRetryAt = DateTime.now().add(_ontRetry);
          return;
        }
        if (!mounted) {
          _closeOntTraffic();
          return;
        }
      }
      final counters = await _ontSession?.sample();
      if (!_trafficCurrent(epoch)) return;
      if (counters == null) {
        // طُردنا (دخولٌ آخر على الجهاز) أو انتهت الجلسة — دخولٌ جديد بعد المهلة، ولا يبقى رقمٌ قديم معروضاً كأنّه الآن
        _closeOntTraffic();
        _ontRetryAt = DateTime.now().add(_ontRetry);
        _loseTraffic();
        return;
      }
      final judged = _ontSession?.download ?? OntDownload.counted;
      if (judged == OntDownload.uncounted) {
        _ontTrafficUncounted();
        return;
      }
      final r = _ontMeter.add(counters, DateTime.now());
      // تحقّقٌ جارٍ من أنّ العدّادات ترى التحميل (~٨ث، مرّةً): المرجع يتقدّم والرقم يُحجب — لا رقمٌ ناقص يظهر ثمّ يُسحب.
      if (judged == OntDownload.checking) return;
      // القراءة الأولى تزرع المرجع: الثانية بعد ٣ث لا عند النبضة التالية — أوّل رقمٍ أسرع، والمدّة كافية للدقّة
      if (r == null) Timer(const Duration(seconds: 3), _pulseOntTraffic);
      if (r != null && mounted) {
        _recordTraffic(r.downBps, r.upBps);
      }
    } catch (_) {
      if (_trafficCurrent(epoch)) {
        _closeOntTraffic();
        _ontRetryAt = DateTime.now().add(_ontRetry);
        _loseTraffic();
      }
    } finally {
      _pulsing = false;
    }
  }

  void _closeOntTraffic() {
    final s = _ontSession;
    _ontSession = null;
    _ontMeter.reset();
    if (s != null) unawaited(s.close());
  }

  Future<void> _pulseTraffic() async {
    if (_pulsing || !mounted || _trafficPaused) return;
    final epoch = _trafficEpoch;
    _pulsing = true;
    try {
      // الجلسة تُفتح مرّة وتُعاد. الأمر الوحيد في كلّ نبضة هو
      // `cat /proc/net/dev` — بضع مئات من البايتات وتفرّع عمليّة واحدة.
      if (_session == null) {
        final creds = await DeviceProbeApi.resolveUbntCreds(
          fallbackIp: widget.ip,
          subscriberUsername: widget.username,
      slot: widget.slot,
          company: widget.company,
        );
        if (!_trafficCurrent(epoch)) return;
        if (creds == null) { _loseTraffic(); return; }
        final session = await UbntTrafficSession.open(
          // العنوان قد يحمل منفذ الويب («IP:443» خلف بورت فورورد) — SSH على الآيبي نفسه بمنفذه 22
          ip: DeviceProbeApi.sshHost(creds.ip),
          user: creds.user,
          pass: creds.pass,
        );
        if (!_trafficCurrent(epoch)) { session?.close(); return; }
        _session = session;
      }
      final sess = _session;
      if (sess == null) { _loseTraffic(); return; }

      final read = await sess.sample();
      if (!_trafficCurrent(epoch)) return;
      if (read == null) {
        // الجلسة ماتت غالباً (انقطاع أو مهلة الجهاز) — نُغلقها ليُعاد
        // فتحها في النبضة القادمة بدل الإصرار على قناة ميّتة.
        sess.close();
        _session = null;
        _loseTraffic();
        return;
      }

      final now = DateTime.now();
      if (_lastRx != null && _lastSample != null) {
        final secs = now.difference(_lastSample!).inMilliseconds / 1000.0;
        final dDown = read.down - _lastRx!;
        final dUp = read.up - _lastTx!;
        // الفرق السالب يعني التفاف عدّاد أو إعادة إقلاع — يُتخطّى بدل
        // عرض قيمة سالبة أو قفزة كاذبة.
        if (secs > 0.5 && dDown >= 0 && dUp >= 0) {
          final r = (dDown * 8 / secs).round();
          final t = (dUp * 8 / secs).round();
          // سقف عقلانيّة: قراءة شاذّة بعد التفاف 32-bit تمرّ بلا هذا.
          const sane = 10000000000;
          if (r <= sane && t <= sane && mounted) {
            _recordTraffic(r, t);
          }
        }
      }
      _lastRx = read.down;
      _lastTx = read.up;
      _lastSample = now;
    } catch (_) {
      if (_trafficCurrent(epoch)) {
        _session?.close();
        _session = null;
        _loseTraffic();
      }
    } finally {
      _pulsing = false;
    }
  }

  Future<void> _loadNotesOnly() async {
    final cfg = await DeviceConfigApi.fetchConfig(widget.username,
        company: widget.company);
    if (!mounted) return;
    setState(() => _notes = cfg?.notes?.trim());
  }

  /// تحديث صامت لنتيجة قديمة: بلا `_loading` فلا دوّارة ولا وميض.
  /// إن فشل الفحص تبقى النتيجة القديمة معروضة — أفضل من فراغ.
  /// تحديثٌ بلا دوّارة. [force] يتجاوز مخزن الخمس دقائق — بدونه تُعيد
  /// الدالّة اللقطة المخزَّنة نفسها، فتبدو النبضة الدوريّة عاملةً
  /// والأرقام لا تتغيّر.
  Future<void> _refreshQuietly({bool force = false}) async {
    unawaited(_checkReach(force: force));
    if (_probing) return;
    _probing = true;
    try {
      await _net(() => _refreshQuietlyInner(force: force));
    } finally {
      _probing = false;
      // عبر الممرّ: ذيل قراءة الخادم يقول «جارٍ» ما دام الفحص — وفحصٌ صامتٌ فشل لا يرسم شيئاً، فيُرسم هنا.
      if (mounted && _viaVpn && _snap == null) setState(() {});
      _afterProbe();
    }
  }

  /// هويّة الجهاز في اللقطة (النوع والمورّد) — تغيّرها (عنوانٌ آخر حُفظ، جهازٌ بُدّل) يعني نبضة ترافيكٍ أخرى.
  static String _identity(DeviceHealthSnapshot? s) => s == null ? '' : '${s.kind.name}/${s.ubnt?.vendor ?? s.ont?.vendor ?? ''}';

  /// لقطةٌ جديدة لجهازٍ غير الذي تنبض له النبضة الحاليّة ⇒ تُوقف وتبدأ نبضته هو (كانت نبضة C64 تبقى على Tenda بعد تبديل العنوان).
  void _restartTrafficIfChanged(DeviceHealthSnapshot? before, DeviceHealthSnapshot? after) {
    if (after == null || _identity(before) == _identity(after) || _identity(before).isEmpty) return;
    _stopTraffic(clear: true);
    _maybeStartTraffic();
  }

  Future<void> _refreshQuietlyInner({bool force = false}) async {
    final snap = await DeviceProbeApi.probe(
      fallbackIp: widget.ip,
      subscriberUsername: widget.username,
      slot: widget.slot,
      force: force,
      company: widget.company,
    );
    if (!mounted || snap == null) return;
    final before = _snap;
    setState(() {
      _snap = snap;
      _lastAt = DateTime.now();
    });
    _restartTrafficIfChanged(before, snap);
    // من يقرأ الكاش نفسه (بلاطة «تنبيه» فوق، وبطاقة القائمة تحت) لا يعرف
    // أنّ قراءةً جديدة وصلت إلّا بهذا.
    DeviceProbeBus.bump();
  }

  /// «حفظ وفحص» وفحصٌ آخر جارٍ: يُنفَّذ بعده لا يُسقط (كان يُتجاهل فلا محاولة ولا تشخيص — ٢٧ أكتوبر، D401).
  bool _retryPending = false;

  Future<void> _run({bool force = false, bool retryLogin = false}) async {
    unawaited(_checkReach(force: force));
    if (_probing) {
      if (retryLogin) _retryPending = true;
      return;
    }
    _probing = true;
    try {
      await _net(() => _runInner(force: force, retryLogin: retryLogin));
    } finally {
      _probing = false;
      _afterProbe();
    }
  }

  void _afterProbe() {
    if (!mounted) return;
    if (_retryPending) {
      _retryPending = false;
      _routePending = false;
      _run(force: true, retryLogin: true);
      return;
    }
    if (_routePending) {
      _routePending = false;
      _run(force: true);
    }
  }

  Future<void> _runInner({bool force = false, bool retryLogin = false}) async {
    setState(() => _loading = true);
    // Probe + notes in parallel — both go through small caches so the
    // total cost on a warm session is sub-100ms.
    final results = await Future.wait([
      DeviceProbeApi.probe(
        fallbackIp: widget.ip,
        subscriberUsername: widget.username,
      slot: widget.slot,
        force: force,
        retryLogin: retryLogin,
        company: widget.company,
      ),
      DeviceConfigApi.fetchConfig(widget.username, company: widget.company),
    ]);
    if (!mounted) return;
    final snap = results[0] as DeviceHealthSnapshot?;
    final cfg = results[1] as DeviceConfig?;
    final before = _snap;
    setState(() {
      _snap = snap;
      _notes = cfg?.notes?.trim();
      _loading = false;
      if (snap != null) _lastAt = DateTime.now();
    });
    DeviceProbeBus.bump();
    // أُعيد البنگ بعد أن عُرف الإعداد (customIp) — فيُصحَّح عنوانه إن لزم.
    unawaited(_checkReach(force: force));
    // «حفظ وفحص الجهاز» ينسى حكم «التحميل غير معدود» مع بقيّة ما نُسي — يُعاد القياس.
    if (retryLogin) _trafficUncounted = false;
    _restartTrafficIfChanged(before, snap);
    _maybeStartTraffic();
    _maybeStartSignal();
  }

  /// الإقلاع متاحٌ للنانو وللـONU — ومسار كلٍّ مُستخرَجٌ من جهازٍ
  /// حقيقيّ لا مُخمَّن (انظر [HuaweiOntService.reboot]).
  bool _canReboot() {
    if (!Perms.has('devices.manage')) return false;
    final k = _snap?.kind;
    // ZTE (١٤ نوفمبر): الزرّ حين تكون صفحة إعادة التشغيل المجرَّبة حيّاً في قائمة حساب الوكيل على هذا الجهاز
    // ([ZteOntService.reboot] — HS8546V2 بحساب user). غيرها بلا زرّ: لا زرّ يَعِد بما لم يُجرَّب.
    if (k == DeviceKind.ont && (_snap?.ont?.isZte ?? false)) return _snap!.ont!.canReboot;
    // ميكروتك (نانو وراوتر): بأمر RouterOS نفسه ([MikrotikCpeService.reboot]، ٢٩ نوفمبر بطلب المالك) — لا المسار العامّ تحته
    // (إقلاع النانو بـSSH يوبيكويتي).
    if (k == DeviceKind.ubiquiti && (_snap?.ubnt?.isMikrotik ?? false)) return RouterOps.canReboot(_snap!.ubnt!.vendor);
    // الراوتر (١٢ نوفمبر — المالك: «وعمل ريبوت»): بأمر صفحته نفسها للعائلات المبنيّة ([RouterOps.canReboot])، وغيرها بلا زرّ
    // (كان سيُرسل إقلاع النانو بـSSH على منفذٍ مقفول). وجهاز الوصفة مثله أيّاً كان نوعه.
    final u = _snap?.ubnt;
    if (k == DeviceKind.ubiquiti && u != null && (u.isRouter || u.isRecipe)) return RouterOps.canReboot(u.vendor);
    // TP-Link (١٠ نوفمبر): بأمر صفحته نفسها ([TplinkPharosService.reboot]).
    return k == DeviceKind.ubiquiti || k == DeviceKind.ont;
  }

  Future<void> _confirmReboot() async {
    final isOnt = _snap?.kind == DeviceKind.ont;
    final u0 = _snap?.ubnt;
    final name = u0?.hostname.isNotEmpty == true
        ? u0!.hostname
        : (isOnt
            ? tl('ONU المشترك')
            : (u0 != null && u0.isRouter ? (u0.model.isNotEmpty ? u0.model : tl('راوتر المشترك')) : tl('جهاز المشترك')));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(LucideIcons.power300, color: AppColors.warning, size: 32),
        title: Text(tl('إعادة تشغيل الجهاز')),
        content: Text(tl('سيُعاد تشغيل "{0}" الآن.\n'
            'ينقطع اتّصال المشترك دقيقة إلى دقيقتين.', [name])),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tl('إلغاء')),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.warning),
            icon: const Icon(LucideIcons.power300, size: 16),
            label: Text(tl('إعادة تشغيل')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _rebooting = true);
    HapticFeedback.mediumImpact();
    String text;
    Color color;
    final ru = _snap?.ubnt;
    // الراوترات، وميكروتك بنوعيه (نانوه ليس «راوتر» لكنّ إقلاعه بأمر RouterOS لا بـSSH يوبيكويتي)
    if (_snap?.kind == DeviceKind.ubiquiti && ru != null && (ru.isRouter || ru.isMikrotik)) {
      final done = await _rebootRouter(ru.vendor);
      if (!mounted) return;
      setState(() => _rebooting = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(done.text),
        backgroundColor: done.ok ? AppColors.success : AppColors.error,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
      ));
      return;
    }
    if (_isTplink) {
      final done = await _rebootTplink();
      if (!mounted) return;
      setState(() => _rebooting = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(done.text),
        backgroundColor: done.ok ? AppColors.success : AppColors.error,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
      ));
      return;
    }
    if (isOnt && (_snap?.ont?.isZte ?? false)) {
      final done = await _rebootZte();
      if (!mounted) return;
      setState(() => _rebooting = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(done.text),
        backgroundColor: done.ok ? AppColors.success : AppColors.error,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
      ));
      return;
    }
    try {
      final creds = isOnt
          ? await DeviceProbeApi.resolveOntCreds(
              fallbackIp: widget.ip,
              subscriberUsername: widget.username,
      slot: widget.slot,
              company: widget.company,
            )
          : await DeviceProbeApi.resolveUbntCreds(
              fallbackIp: widget.ip,
              subscriberUsername: widget.username,
      slot: widget.slot,
              company: widget.company,
            );
      if (creds == null) {
        throw Exception('لا بيانات دخول للجهاز — اضبطها من زرّ الإعدادات');
      }
      if (isOnt) {
        final session = await HuaweiOntService.login(
          creds.ip,
          creds.user,
          creds.pass,
          budget: const Duration(seconds: 25),
        );
        if (session == null) {
          throw Exception('تعذّر تسجيل الدخول إلى ONU');
        }
        final ok = await HuaweiOntService.reboot(session);
        if (!ok) throw Exception('رفض الـONU أمر إعادة التشغيل');
      } else {
        await UbntApi.rebootDevice(
          ip: DeviceProbeApi.sshHost(creds.ip),
          user: creds.user,
          pass: creds.pass,
        );
      }
      text = tl('أُرسل أمر إعادة التشغيل — الجهاز يقلع الآن');
      color = AppColors.success;
    } catch (e) {
      text = tl('تعذّرت إعادة التشغيل: '
          '{0}', [e.toString().replaceFirst('Exception: ', '')]);
      color = AppColors.error;
    }
    if (!mounted) return;
    setState(() => _rebooting = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(text),
      backgroundColor: color,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 4),
    ));
  }

  /// إعادة تشغيل الراوتر بأمر صفحته نفسها ([RouterOps.reboot]) — الجلسة الحيّة تُغلق ولا نطرقه وهو يقلع (~دقيقتين بالإنترنت).
  Future<({bool ok, String text})> _rebootRouter(String vendor) async {
    final c = await _routerCreds();
    if (c == null) return (ok: false, text: tl('تعذّرت إعادة التشغيل: لا كلمة مرور للراوتر — اكتبها من «بيانات الدخول»'));
    await _routerOpBusy(true);
    final RouterResult<RouterReboot> r;
    try {
      r = await RouterOps.reboot(vendor, c.ip, c.user, c.pass);
    } finally {
      await _routerOpBusy(false);
    }
    if (!r.ok) {
      // ميكروتك: حسابٌ بلا صلاحيّة reboot يُقال بسببه (لا «ما قبل الأمر» المبهمة)
      final why = r.detail == 'no-permission' ? tl('حساب الدخول للجهاز لا يملك صلاحيّة إعادة التشغيل') : routerFailText(r.fail!);
      return (ok: false, text: tl('تعذّرت إعادة التشغيل: {0}', [why]));
    }
    _routerRebooting();
    // نانو ميكروتك جهازٌ لا راوتر
    final what = vendor == 'mikrotik' ? tl('الجهاز') : tl('الراوتر');
    return (ok: true, text: r.value!.confirmed
        ? tl('أُرسل أمر إعادة التشغيل — {0} يقلع الآن ويرجع الإنترنت خلال دقيقتين تقريباً', [what])
        : tl('أُرسل أمر إعادة التشغيل وانقطع الاتّصال — {0} يقلع غالباً، ويرجع خلال دقيقتين', [what]));
  }

  /// إعادة تشغيل ONU من عائلة ZTE بزرّ «Reboot» في صفحته نفسها ([ZteOntService.reboot]) — مُجرَّب حيّاً على HS8546V2 (١٤ نوفمبر).
  ///
  /// جلسة هذا الجهاز بعنوان الطالب لا بكوكي: خروج جلسة الترافيك (أو فحصٍ جارٍ) وسط الأمر يُنهي جلسة الأمر نفسها — فننتظر
  /// الجاري ونُغلق جلسة الترافيك ونتمّ خروجها أوّلاً، والنبض يقف ما دام `_rebooting`.
  Future<({bool ok, String text})> _rebootZte() async {
    final creds = await DeviceProbeApi.resolveOntCreds(
      fallbackIp: widget.ip,
      subscriberUsername: widget.username,
      slot: widget.slot,
      company: widget.company,
    );
    if (creds == null) return (ok: false, text: tl('تعذّرت إعادة التشغيل: لا يوزر وكلمة مرور للجهاز — اكتبهن من زرّ الإعدادات'));
    final until = DateTime.now().add(const Duration(seconds: 15));
    while ((_pulsing || _probing) && DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final live = _ontSession;
    _ontSession = null;
    _ontMeter.reset();
    if (live != null) await live.close().timeout(const Duration(seconds: 5), onTimeout: () {});
    final r = await ZteOntService.reboot(creds.ip, creds.user, creds.pass);
    if (r.sent) {
      // الجهاز يقلع: لا نطرقه وهو يقلع، ولا رقم قديم. قِيس: صفحته رجعت تجاوب بعد ~٧٠ث، والضوء والـPPPoE بعدها بقليل.
      _ontRetryAt = DateTime.now().add(const Duration(seconds: 120));
      _loseTraffic();
      return (ok: true, text: tl('أُرسل أمر إعادة التشغيل — الجهاز يقلع الآن ويرجع خلال دقيقتين تقريباً'));
    }
    final why = switch (r.issue) {
      ZteLoginIssue.rejected => tl('الجهاز رفض اليوزر أو كلمة المرور'),
      ZteLoginIssue.busy => tl('صفحة الجهاز مفتوحة بمكانٍ ثاني'),
      ZteLoginIssue.locked => tl('الجهاز أقفل الدخول'),
      ZteLoginIssue.unknownForm => tl('صفحة دخول الجهاز جديدة علينا'),
      ZteLoginIssue.unreachable || ZteLoginIssue.notZte => tl('الجهاز لا يستجيب'),
      null => r.trace.startsWith('no-page') ? tl('حساب الدخول هذا ما بصفحته إعادة تشغيل') : tl('الجهاز ما قبل الأمر'),
    };
    return (ok: false, text: tl('تعذّرت إعادة التشغيل: {0}', [why]));
  }

  /// إعادة تشغيل TP-Link بأمر صفحته نفسها (مُجرَّب حيّاً على CPE610، ١٠ نوفمبر).
  Future<({bool ok, String text})> _rebootTplink() async {
    final creds = await DeviceProbeApi.resolveTplinkCreds(
      fallbackIp: widget.ip,
      subscriberUsername: widget.username,
      slot: widget.slot,
      company: widget.company,
    );
    if (creds == null) return (ok: false, text: tl('تعذّرت إعادة التشغيل: لا يوزر وكلمة مرور للجهاز — اكتبهن من «بيانات الدخول»'));
    final r = await TplinkPharosService.reboot(creds.ip, creds.user, creds.pass);
    if (r.sent) {
      // الجهاز يقلع: جلسة الترافيك ماتت معه — لا نطرقه وهو يقلع. قِيس: الجهاز يقول ٨٠ث، انطفأ بعد ١٣ث ورجع يجاوب على الشبكة
      // بعد ~دقيقتين (إقلاعٌ + ارتباط اللاسلكيّ + PPPoE) — فمهلته + نصف دقيقة قبل أوّل محاولة.
      _closeTplink();
      _tpRetryAt = DateTime.now().add(Duration(seconds: ((r.seconds ?? 80) + 30).clamp(60, 240)));
      _loseTraffic();
      return (ok: true, text: tl('أُرسل أمر إعادة التشغيل — الجهاز يقلع الآن ويرجع خلال دقيقتين تقريباً'));
    }
    final why = switch (r.issue) {
      PharosLoginIssue.rejected => tl('الجهاز رفض اليوزر أو كلمة المرور'),
      PharosLoginIssue.busy => tl('صفحة الجهاز مفتوحة بمكانٍ ثاني'),
      PharosLoginIssue.locked || PharosLoginIssue.tooManyFails => tl('الجهاز أقفل الدخول'),
      PharosLoginIssue.needsSetup => tl('الجهاز يطلب ضبط كلمة مروره من صفحته أوّلاً'),
      PharosLoginIssue.readFailed => tl('الجهاز ما قبل الأمر'),
      _ => tl('الجهاز لا يستجيب'),
    };
    return (ok: false, text: tl('تعذّرت إعادة التشغيل: {0}', [why]));
  }

  Future<void> _openConfig() async {
    // «كل الشركات» (الدفعة ب، ٢١ نوفمبر — الخادم 342c96b): القراءة والحفظ والحذف بشركة الصفّ ومرجع نافذة مشتركه (يوزره) — لا
    // حجب. صفحة موظّفٍ كتابتها مقفلةٌ من هنا ⇒ سببها ولا ورقة (والمعترض يرفض الكتابة محلّيّاً ولو وصلت).
    final locked = MergedOps.writeLockAt(widget.company);
    if (locked != null) {
      showSheetSnack(context, locked, isError: true);
      return;
    }
    final changed = await showAppSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      builder: (_) => DeviceConfigSheet(
        username: widget.username,
        sessionIp: widget.ip,
        companyKey: widget.company,
        subscriberIdx: widget.subscriberIdx,
      ),
    );
    if (changed == true && mounted) {
      // The sheet already invalidated per-IP cache when it saved. «حفظ وفحص» = محاولة دخولٍ جديدة حتى باعتماداتٍ رُفضت قبل
      // (الـIP قد يكون من الساس فلا يُبطله الحفظ).
      _run(force: true, retryLogin: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return Container(
      padding: const EdgeInsets.all(Sp.lg),
      decoration: Look.decor(BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: AppColors.border),
      )),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(),
          const SizedBox(height: 14),
          _body(),
          // مطلب 2026-06-11: سطر ملاحظة المدير من DeviceConfig.notes.
          // مخفي إذا فاضي حتى لا يضيف ارتفاع ع الكرت بدون فائدة.
          if ((_notes ?? '').isNotEmpty) ...[
            const SizedBox(height: Sp.md),
            Copyable.field(
              deviceNoteField(_notes!),
              radius: R.icon,
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: Sp.md, vertical: Sp.sm),
                decoration: BoxDecoration(
                  color: AppColors.warningSoftBg,
                  borderRadius: BorderRadius.circular(R.icon),
                  border: Border.all(color: AppColors.warningSoftBorder),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(LucideIcons.fileText300,
                        size: 13, color: AppColors.warningFill),
                    const SizedBox(width: Sp.x6),
                    Expanded(
                      child: Text(_notes!,
                          style: AppType.body(color: AppColors.warningOnSoft)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// رأس الكارت — أيقونة + عنوان + حبّة الحالة + وقت القراءة + الأزرار.
  ///
  /// سطرٌ واحد حين يتّسع، وإلّا فالعنوان وأزراره سطرٌ والحبّة والوقت تحته. كان العنوان والوقت يتقاسمان الفراغ نصفين (مرنان في صفٍّ
  /// واحد)، فينكسر «معلومات الجهاز» على سطرين وبجانب «الآن» مكانٌ فارغ (المالك ٢٦ ديسمبر).
  Widget _header() {
    final st = _status();
    final title = widget.slot == 2 ? tl('الجهاز الثاني') : tl('معلومات الجهاز');
    final ago = _lastAt == null ? null : _ago(_lastAt!);
    final agoStyle = AppType.micro(color: AppColors.textLabel);

    // النقر على العنوان يطوي القسم حين يُعطى [onFold] (١٤ نوفمبر — «الاقسام خليهن توكل»)
    Widget fold() => FoldTitle(icon: LucideIcons.router300, title: title, onFold: widget.onFold);
    // «آخر تحديث» — يقول متى قُرئت البيانات بدل أن يترك المستخدم يخمّن إن كان ما يراه حيّاً أم من ساعة.
    List<Widget> state() => [
          _statusChip(st),
          if (ago != null) ...[
            const SizedBox(width: Sp.x6),
            Flexible(child: Text(ago, maxLines: 1, overflow: TextOverflow.ellipsis, style: agoStyle)),
          ],
        ];
    // إعادة تشغيل الجهاز — للنانو وحده اليوم (انظر `_canReboot`).
    final reboot = _canReboot();
    List<Widget> actions() => [
          if (reboot) ...[
            _HeaderIcon(
              icon: LucideIcons.power300,
              busy: _rebooting,
              color: AppColors.error,
              onTap: _rebooting ? null : () => _net(_confirmReboot),
            ),
            const SizedBox(width: Sp.sm),
          ],
          _HeaderIcon(
            icon: LucideIcons.settings300,
            onTap: _openConfig,
          ),
          const SizedBox(width: Sp.sm),
          _HeaderIcon(
            icon: LucideIcons.refreshCw300,
            busy: _loading,
            onTap: _loading ? null : () => _run(force: true),
          ),
        ];

    // القرار بالقياس لا بعتبة عرض: حبّة «لا يستجيب» أعرض من «ONT»، والخطّ قد يكون مكبَّراً. ويُحسب الوقت بأطول دقائقه
    // («قبل 59 د») كي لا ينقلب الرأس من سطرٍ إلى سطرين حين تمرّ الدقائق.
    final base = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);
    final dir = Directionality.of(context);
    double textWidth(String s, TextStyle style) {
      final tp = TextPainter(text: TextSpan(text: s, style: base.merge(style)), textDirection: dir, textScaler: scaler, maxLines: 1)..layout();
      final w = tp.width;
      tp.dispose();
      return w;
    }

    const icon = 18.0 + 2 * Sp.xs;
    final need = 18 + Sp.sm + textWidth(title, AppType.cardTitle()) + (widget.onFold == null ? 0 : Sp.xxs + 16) +
        Sp.sm + textWidth(st.label, _statusStyle(st.fg)) + 2 * Sp.sm + 2 +
        (ago == null ? 0 : Sp.x6 + math.max(textWidth(ago, agoStyle), textWidth(tl('قبل {0} د', [59]), agoStyle))) +
        Sp.sm + (reboot ? 3 : 2) * icon + (reboot ? 2 : 1) * Sp.sm;

    return WidthSwitch(
      fits: (w) => need <= w,
      wide: Row(
        children: [
          // ما قبل الأزرار في `Expanded` واحد يبتلع الفراغ كلّه، فتبلغ الأزرار حافّة الكارت (بلاغ المستخدم بالصورة 2026-08-30).
          Expanded(child: Row(children: [fold(), const SizedBox(width: Sp.sm), ...state()])),
          ...actions(),
        ],
      ),
      narrow: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            Expanded(child: Align(alignment: AlignmentDirectional.centerStart, child: fold())),
            ...actions(),
          ]),
          const SizedBox(height: Sp.x6),
          Row(children: state()),
        ],
      ),
    );
  }

  static TextStyle _statusStyle(Color fg) => AppType.pillLabel(color: fg).copyWith(letterSpacing: 0);

  /// حال الجهاز كما تقولها الحبّة: نصّها وألوانها.
  ({String label, Color fg, Color bg, Color border}) _status() {
    late final String label;
    late final Color fg, bg, border;
    final snap = _snap;
    // الجسم يعرض قراءة الـVPN ⇒ الحبّة تقول ما تقوله (٢٢ نوفمبر): كانت «لا يستجيب» من بنگ موبايلٍ خارج شبكته فوق قراءةٍ
    // من جهازه نفسه. بنگٌ وصل (عبر الممرّ) يغلب قراءةً أقدم.
    final vr = snap == null ? _vpnReading() : null;
    if (snap != null) {
      // الفحص الكامل جاهز: واصلٌ ومقروء.
      label = switch (snap.kind) {
        DeviceKind.ont => 'ONT',
        DeviceKind.ubiquiti => (snap.ubnt?.isTplink ?? false)
            ? 'TP-Link'
            : (snap.ubnt?.isRouter ?? false)
                ? tl('راوتر')
                : (snap.ubnt?.isMikrotik ?? false)
                    ? 'MikroTik'
                    : (snap.ubnt?.isRecipe ?? false)
                        ? tl('متصل')
                        : 'UBNT',
        _ => tl('متصل'),
      };
      fg = AppColors.brandOnSoft;
      bg = AppColors.brandSoftBg;
      border = AppColors.brandSoftBorder;
    } else if (vr != null) {
      final alive = _reach == true || !vr.dead;
      label = alive ? tl('يستجيب') : tl('لا يستجيب');
      fg = alive ? AppColors.success : AppColors.dangerOnSoft;
      bg = alive ? AppColors.successSoftBg : AppColors.dangerSoftBg;
      border = alive ? AppColors.successSoftBorder : AppColors.dangerSoftBorder;
    } else if (_reach == false) {
      // بنگ حسم: غير واصل — بلا انتظار الفحص الكامل.
      label = tl('لا يستجيب');
      fg = AppColors.dangerOnSoft;
      bg = AppColors.dangerSoftBg;
      border = AppColors.dangerSoftBorder;
    } else if (_reach == true) {
      // واصلٌ ببنگ؛ القراءة إمّا جاريةٌ أو تعذّرت — والجسم يفصّل.
      label = tl('يستجيب');
      // لون النصّ لا لون التعبئة: `successFill` بالداكن غامقٌ على أرضيّته الخضراء فلا يُقرأ (٢٦ ديسمبر) — وبالفاتح هما واحد
      fg = AppColors.success;
      bg = AppColors.successSoftBg;
      border = AppColors.successSoftBorder;
    } else if (_loading) {
      label = tl('جارٍ الفحص');
      fg = AppColors.textMid;
      bg = AppColors.surfaceSunken;
      border = AppColors.border;
    } else {
      label = tl('غير متاح');
      fg = AppColors.dangerOnSoft;
      bg = AppColors.dangerSoftBg;
      border = AppColors.dangerSoftBorder;
    }
    return (label: label, fg: fg, bg: bg, border: border);
  }

  Widget _statusChip(({String label, Color fg, Color bg, Color border}) st) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.sm, vertical: Sp.xs),
      decoration: BoxDecoration(
        color: st.bg,
        borderRadius: BorderRadius.circular(R.pill),
        border: Border.all(color: st.border),
      ),
      child: Text(
        st.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _statusStyle(st.fg),
      ),
    );
  }

  void _onVpn() {
    if (!mounted) return;
    _syncRoute();
    setState(() {});
  }

  /// خارج شبكتك / «وضع VPN»: آخر قراءةٍ لهذا المشترك عبر الـVPN (٣٠ د) — null إن لم تُقرأ أو كنت على شبكتك.
  VpnSubReading? _vpnReading() {
    if (!(VpnNow.mode.value || AgentNetPresence.isOff)) return null;
    if (widget.slot != 1) return null; // قراءة الـVPN للجهاز الأوّل وحده
    return VpnNow.readingFor(widget.username, company: widget.company);
  }

  Widget _body() {
    final snap = _snap;
    // ٦ نوفمبر (المالك: «من افعل وضع vpn للمشتركين مفروض هنا هم يعرض القراءات»): لا قراءة من موبايلك ⇒ قراءة الـVPN
    if (snap == null) {
      final vr = _vpnReading();
      if (vr != null) return _vpnBody(vr);
    }
    if (_loading && _snap == null) return _scanning();
    if (snap == null) return _unreachable();
    if (snap.kind == DeviceKind.ont) return _ontBody(snap.ont!);
    if (snap.kind == DeviceKind.ubiquiti) return _ubntBody(snap.ubnt!);
    return const SizedBox.shrink();
  }

  /// حالة الفحص — سطر مطمئِن + هياكل نابضة، كما يرسمها المخطّط.
  Widget _scanning() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: 14),
          decoration: BoxDecoration(
            color: AppColors.surfaceSunken,
            borderRadius: BorderRadius.circular(R.lg),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(
                  strokeWidth: 3,
                  color: AppColors.brandAccent,
                  backgroundColor: AppColors.border,
                ),
              ),
              const SizedBox(width: Sp.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tl('جارٍ فحص الجهاز تلقائياً…'),
                        style: AppType.rowValue()),
                    const SizedBox(height: Sp.xxs),
                    Text(tl('يتعرّف على نوعه: Ubiquiti · TP-Link · ONT'), style: AppType.muted()),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Sp.md),
        Row(
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(width: Sp.sm),
              const Expanded(child: _SkeletonBox(height: 56)),
            ],
          ],
        ),
        const SizedBox(height: Sp.md),
        const _SkeletonBar(widthFactor: 0.78),
        const SizedBox(height: Sp.sm),
        const _SkeletonBar(widthFactor: 0.60),
        const SizedBox(height: Sp.sm),
        const _SkeletonBar(widthFactor: 0.68),
      ],
    );
  }

  /// ما يقوله الكرت حين لا قراءة — بالسبب لا «لم يُتمكّن» لكلّ شيء (المالك ٢٧ أكتوبر على ZTE MH80: «شوفلي التصحيح من
  /// السيرفر لو من التطبيق؟»): رفضٌ للاعتمادات غير جهازٍ لا يجاوب.
  ({String title, String hint}) _whyNoReading() {
    final why = DeviceProbeApi.issueFor(username: widget.username, ip: widget.ip, company: widget.company, slot: widget.slot);
    final left = why?.lockLeft;
    // ميكروتك (١٦ نوفمبر): يُقرأ بخدمة الـAPI — جمله بكلماته (لا «ضوء» ولا قفل عشر محاولات).
    if (why?.vendor == 'mikrotik') {
      final m = _whyNoMikrotik(why!.issue);
      if (m != null) return m;
    }
    // TP-Link (١٠ نوفمبر): قفله عشر محاولاتٍ وساعتان (لا ثلاثٌ ودقيقة)، ولا «ضوء» فيه — فجملته بكلماته.
    if (why?.vendor == 'tplink') {
      final tp = _whyNoTplink(why!.issue, left);
      if (tp != null) return tp;
    }
    // Ruijie Reyee (٢١ ديسمبر): كلمة سرٍّ وحدها، وقفله ١٠ دقائق بعد عشر محاولاتٍ خاطئة (وثلاثٌ متتالية ⇒ مهلة دقيقة).
    if (why?.vendor == 'reyee') {
      final r = _whyNoReyee(why!.issue, left);
      if (r != null) return r;
    }
    // جهاز وصفة («الكاشف»، ٢٦ ديسمبر): باسم شركته، وبيانات دخوله بقسم «راوترات أخرى».
    if (why?.vendor == UbiquitiStatus.recipeVendor) {
      final r = _whyNoRecipe(why!.issue, why.brand ?? '');
      if (r != null) return r;
    }
    // Tenda (١٢ نوفمبر): كلمة سرٍّ وحدها، ولا قفل معروف — جملتان بكلماته.
    if (why?.vendor == 'tenda') {
      final t = switch (why!.issue) {
        ProbeIssue.needsCredentials => (
            title: tl('راوتر Tenda يحتاج كلمة مروره'),
            hint: tl('اكتبه بقسم «راوتر — كلمة مرور فقط» من «بيانات الدخول» بالإعدادات، أو لهذا المشترك من زرّ الإعدادات هنا'),
          ),
        ProbeIssue.busy => (
            title: tl('الراوتر عليه أربع جلسات مفتوحة'),
            hint: tl('صفحته مفتوحة بأماكن ثانية — أغلِق واحدةً منها وحدّث'),
          ),
        ProbeIssue.readFailed => (
            title: tl('دخلنا إلى الراوتر لكن لم تصل قراءاته'),
            hint: tl('حدّث بعد لحظات'),
          ),
        _ => null,
      };
      if (t != null) return t;
    }
    return switch (why?.issue) {
      ProbeIssue.loginRejected => (
          title: tl('الجهاز رفض اليوزر أو كلمة المرور'),
          hint: tl('صحّحها من زرّ الإعدادات — لا نعيد المحاولة نفسها كي لا يُقفل الجهاز'),
        ),
      ProbeIssue.busy => (
          title: tl('الجهاز رفض الدخول الآن'),
          hint: tl('صفحته مفتوحة بمكانٍ ثاني (متصفّح أو هاتف) — أغلِقها وحدّث'),
        ),
      ProbeIssue.locked => (
          title: left == null ? tl('الجهاز أقفل الدخول دقيقة') : tl('الجهاز أقفل الدخول {0} ثانية', [left]),
          hint: tl('تمّت عليه ثلاث محاولاتٍ خاطئة — جرّب بعد انتهاء المهلة'),
        ),
      ProbeIssue.readFailed => (
          title: tl('دخلنا إلى الجهاز لكن لم نقرأ الضوء'),
          hint: tl('صفحة الضوء ما رجعت — حدّث بعد لحظات'),
        ),
      ProbeIssue.unknownFormat => (
          title: tl('دخلنا إلى الجهاز لكنّ صفحة ضوئه جديدة علينا'),
          hint: tl('أُرسل شكل صفحته (بلا أيّ قيم) ليُضاف هذا الطراز'),
        ),
      ProbeIssue.unknownLogin => (
          title: tl('صفحة دخول الجهاز جديدة علينا'),
          hint: tl('لم نرسل اليوزر وكلمة المرور كي لا تُحسب محاولةً خاطئة — أُرسل شكل الصفحة (بلا أيّ قيم) ليُضاف هذا الطراز'),
        ),
      ProbeIssue.needsCredentials => (
          title: tl('جهاز ZTE يحتاج يوزر وكلمة مروره'),
          hint: tl('اكتبهن من زرّ الإعدادات — كلمة المرور مكتوبة على ظهر الجهاز'),
        ),
      _ => _reach == false
          ? (
              title: tl('الجهاز لا يستجيب'),
              hint: _viaVpn
                  ? tl('لا يردّ على فحص الاتّصال عبر الـVPN — تأكّد أنّه يعمل')
                  : tl('لا يردّ على فحص الاتّصال — تأكّد أنّه يعمل وعلى الشبكة نفسها'),
            )
          : _reach == true
              ? (
                  title: tl('الجهاز يستجيب لكن تعذّرت قراءته'),
                  hint: tl('فحص الاتّصال يصل — غالباً النوع أو بيانات الدخول، اضبطهن من زرّ الإعدادات'),
                )
              : _viaVpn
                  ? (
                      title: tl('تعذّر الوصول لجهازه عبر الـVPN'),
                      hint: tl('الـVPN ما وصل لهذا العنوان الآن — اسحب للتحديث بعد لحظات'),
                    )
                  : (
                      title: tl('لم يُتمكّن من الوصول للجهاز'),
                      hint: tl('اضبط الـIP وبيانات الدخول من زرّ الإعدادات'),
                    ),
    };
  }

  /// جملة «لا قراءة» لراوتر Ruijie Reyee — null لما يكفيه النصّ العامّ (لا يجاوب).
  static ({String title, String hint})? _whyNoReyee(ProbeIssue issue, int? lockLeft) => switch (issue) {
        ProbeIssue.needsCredentials => (
            title: tl('راوتر Ruijie يحتاج كلمة مروره'),
            hint: tl('اكتبها بقسم «Ruijie» من «بيانات الدخول» بالإعدادات، أو لهذا المشترك من زرّ الإعدادات هنا'),
          ),
        ProbeIssue.loginRejected => (
            title: tl('الراوتر رفض كلمة المرور'),
            hint: tl('صحّحها من «بيانات الدخول» أو زرّ الإعدادات — لا نعيد المحاولة نفسها كي لا يُقفل الراوتر'),
          ),
        ProbeIssue.locked => (
            title: lockLeft == null
                ? tl('الراوتر أقفل الدخول مؤقّتاً')
                : lockLeft < 120
                    ? tl('الراوتر أقفل الدخول — باقي {0} ثانية', [lockLeft])
                    : tl('الراوتر أقفل الدخول — باقي {0}', [arMinutes((lockLeft / 60).ceil())]),
            hint: tl('تمّت عليه محاولاتٌ خاطئة — جرّب بعد انتهاء المهلة'),
          ),
        ProbeIssue.tooManyFails => (
            title: tl('محاولات دخول خاطئة كثيرة على الراوتر'),
            hint: tl('لن نحاول كي لا يُقفل — صحّح كلمة المرور واضغط «حفظ وفحص الجهاز»'),
          ),
        ProbeIssue.unknownLogin => (
            title: tl('صفحة دخول الراوتر جديدة علينا'),
            hint: tl('لم نرسل كلمة المرور كي لا تُحسب محاولةً خاطئة'),
          ),
        ProbeIssue.readFailed => (
            title: tl('دخلنا إلى الراوتر لكن لم تصل قراءاته'),
            hint: tl('حدّث بعد لحظات'),
          ),
        _ => null,
      };

  /// جملة «لا قراءة» لجهازٍ تقرؤه وصفةٌ من الخادم — null لما يكفيه النصّ العامّ (رفضٌ، مشغول، لا يجاوب).
  static ({String title, String hint})? _whyNoRecipe(ProbeIssue issue, String brand) => switch (issue) {
        ProbeIssue.needsCredentials => (
            title: brand.isEmpty ? tl('الجهاز يحتاج بيانات دخوله') : tl('جهاز {0} يحتاج بيانات دخوله', [brand]),
            hint: tl('اكتبها بقسم «راوترات أخرى» من «بيانات الدخول» بالإعدادات، أو لهذا المشترك من زرّ الإعدادات هنا'),
          ),
        ProbeIssue.locked => (
            title: tl('الجهاز أقفل الدخول'),
            hint: tl('تمّت عليه محاولاتٌ خاطئة — جرّب بعد انتهاء المهلة'),
          ),
        ProbeIssue.readFailed => (
            title: tl('دخلنا إلى الجهاز لكن لم تصل قراءاته'),
            hint: tl('حدّث بعد لحظات'),
          ),
        _ => null,
      };

  /// جملة «لا قراءة» لجهاز ميكروتك — null لما يكفيه النصّ العامّ (لا يجاوب).
  static ({String title, String hint})? _whyNoMikrotik(ProbeIssue issue) => switch (issue) {
        ProbeIssue.needsCredentials => (
            title: tl('جهاز MikroTik يحتاج يوزر وكلمة مروره'),
            hint: tl('اكتبهن بقسم MikroTik من «بيانات الدخول» بالإعدادات، أو لهذا المشترك من زرّ الإعدادات هنا'),
          ),
        ProbeIssue.loginRejected => (
            title: tl('جهاز MikroTik رفض اليوزر أو كلمة المرور'),
            hint: tl('صحّحها من «بيانات الدخول» أو زرّ الإعدادات — لا نعيد المحاولة نفسها كي لا يُحظر عنوانك'),
          ),
        ProbeIssue.needsSetup => (
            title: tl('جهاز MikroTik وخدمة الـAPI فيه مقفلة'),
            hint: tl('فعّل خدمة api (منفذ 8728) من IP ثمّ Services بالجهاز، بعدها حدّث'),
          ),
        ProbeIssue.readFailed => (
            title: tl('دخلنا إلى جهاز MikroTik لكن لم تصل قراءاته'),
            hint: tl('حدّث بعد لحظات'),
          ),
        _ => null,
      };

  /// جملة «لا قراءة» لجهاز TP-Link — null لما يكفيه النصّ العامّ (رفضٌ، مشغول، لا يجاوب).
  static ({String title, String hint})? _whyNoTplink(ProbeIssue issue, int? lockLeft) => switch (issue) {
        ProbeIssue.needsCredentials => (
            title: tl('جهاز TP-Link يحتاج يوزر وكلمة مروره'),
            hint: tl('اكتبهن بقسم TP-Link من «بيانات الدخول» بالإعدادات، أو لهذا المشترك من زرّ الإعدادات هنا'),
          ),
        ProbeIssue.locked => (
            title: lockLeft == null
                ? tl('الجهاز أقفل الدخول')
                : tl('الجهاز أقفل الدخول — باقي {0}', [arMinutes((lockLeft / 60).ceil())]),
            hint: tl('تمّت عليه عشر محاولاتٍ خاطئة — جرّب بعد انتهاء المهلة'),
          ),
        ProbeIssue.tooManyFails => (
            title: tl('محاولات دخول غلط كثيرة على الجهاز'),
            hint: tl('لن نحاول كي لا يُقفل — صحّح اليوزر وكلمة المرور واضغط «حفظ وفحص الجهاز»'),
          ),
        ProbeIssue.needsSetup => (
            title: tl('الجهاز يطلب ضبط كلمة مروره من صفحته أوّلاً'),
            hint: tl('افتح صفحة الجهاز وأكمل ضبطه، بعدها حدّث'),
          ),
        ProbeIssue.readFailed => (
            title: tl('دخلنا إلى الجهاز لكن لم تصل قراءاته'),
            hint: tl('حدّث بعد لحظات'),
          ),
        ProbeIssue.unknownLogin => (
            title: tl('راوتر TP-Link بصيغة دخولٍ جديدة علينا'),
            hint: tl('عرّفناه راوتر TP-Link، وما أرسلنا يوزر وكلمة مرور حتى لا تنحسب محاولة غلط — نكمّل دعم قراءة هذا الطراز'),
          ),
        _ => null,
      };

  /// قراءة المشترك من آخر فحصٍ عبر الـVPN: جهازه (الإشارة، CCQ، الكيبل) أو سكتره، أو الأولت (الضوء والحرارة)، أو البنگ وحده.
  Widget _vpnBody(VpnSubReading r) {
    final at = VpnNow.readingsAtFor(widget.company);
    final mins = at == null ? null : DateTime.now().difference(at).inMinutes;
    final when = mins == null ? '' : (mins < 1 ? tl('الآن') : tl('قبل {0} د', [mins]));
    final from = switch (r.src) {
      'cpe' => tl('من جهازه'),
      'sector' => tl('من السكتر'),
      'olt' => tl('من الأولت'),
      'ping' => tl('فحص الاتّصال وحده'),
      _ => '',
    };
    AppTone toneSig(int v) => v >= -65 ? AppTone.success : (v >= -75 ? AppTone.warning : AppTone.danger);
    AppTone toneCcq(int v) => v >= 75 ? AppTone.success : (v >= 50 ? AppTone.warning : AppTone.danger);
    final tiles = <Widget>[
      if (r.sig != null) MetricTile(label: tl('الإشارة'), value: '${r.sig} dBm', tone: toneSig(r.sig!), icon: LucideIcons.signal300),
      if (r.ccq != null) MetricTile(label: 'CCQ', value: '${r.ccq}%', tone: toneCcq(r.ccq!), icon: LucideIcons.activity300),
      if (r.lan != null)
        MetricTile(
          label: tl('الكيبل'),
          value: r.lan == 'unplugged' ? 'غير مربوط' : (r.lan == '10' ? '10M' : (r.lan == 'ok' ? tl('سليم') : '${r.lan}M')),
          tone: r.lan == 'unplugged' ? AppTone.danger : (r.lan == '10' ? AppTone.warning : AppTone.success),
          icon: LucideIcons.cable300,
          valueLtr: r.lan != 'unplugged' && r.lan != 'ok',
        ),
      if (r.rx != null)
        MetricTile(
          label: tl('الضوء'),
          value: '${r.rx!.toStringAsFixed(1)} dBm',
          tone: r.rx! >= -25 ? AppTone.success : (r.rx! >= -27 ? AppTone.warning : AppTone.danger),
          icon: LucideIcons.zap300,
        ),
      if (r.temp != null)
        MetricTile(
          label: tl('الحرارة'),
          value: '${r.temp!.round()}°C',
          tone: r.temp! < 60 ? AppTone.success : (r.temp! < 70 ? AppTone.warning : AppTone.danger),
          icon: LucideIcons.thermometer300,
        ),
      if (r.src == 'ping') MetricTile(label: tl('فحص الاتّصال'), value: r.ms != null ? '${r.ms} ms' : 'يستجيب', tone: AppTone.success, icon: LucideIcons.radar300),
    ];
    return Column(
      key: const ValueKey('device-card-vpn'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Expanded(
            child: Text(
              [tl('قراءة عبر الـVPN'), if (from.isNotEmpty) from, if (when.isNotEmpty) when].join(' · '),
              style: AppType.muted(color: AppColors.textMid),
            ),
          ),
          const VpnTag(),
        ]),
        const SizedBox(height: Sp.sm),
        if (r.dead)
          Text(tl('لا يستجيب عبر الـVPN'), style: AppType.rowValue(color: AppColors.dangerOnSoft))
        else if (tiles.isEmpty)
          Text(tl('يردّ عبر الـVPN بلا قراءة'), style: AppType.muted())
        else
          Wrap(spacing: Sp.sm, runSpacing: Sp.sm, children: [
            for (final w in tiles) SizedBox(width: 132, child: w),
          ]),
        const SizedBox(height: Sp.xs),
        Text(_vpnFootnote(), style: AppType.micro(color: AppColors.textLow)),
      ],
    );
  }

  /// سطر ذيل قراءة الـVPN: بالوضع يُقرأ الجهاز عبر الممرّ (جارٍ، أو سبب تعذّره)؛ وبغيره — خارج شبكتك بلا الوضع، أو صفٌّ لشركةٍ
  /// غير المفتوحة، أو صفحةٌ بلا طريقٍ لأجهزتها — القراءة الكاملة من هاتفك على شبكتك كما كان.
  String _vpnFootnote() {
    if (!_viaVpn) return tl('القراءة الكاملة وحركة البيانات من هاتفك حين تعود إلى شبكتك');
    if (_loading || _probing) return tl('جارٍ قراءة جهازه كاملاً عبر الـVPN…');
    final why = DeviceProbeApi.issueFor(username: widget.username, ip: widget.ip, company: widget.company, slot: widget.slot);
    if (why == null || why.issue == ProbeIssue.unreachable) return tl('تعذّرت القراءة الكاملة عبر الـVPN الآن — اسحب للتحديث');
    return tl('القراءة الكاملة عبر الـVPN: {0}', [_whyNoReading().title]);
  }

  Widget _unreachable() {
    final why = _whyNoReading();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.lg),
      ),
      child: Row(
        children: [
          Icon(LucideIcons.plugZap300, size: 20, color: AppColors.textHint),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(why.title,
                    style: AppType.rowValue(color: AppColors.textMid)),
                const SizedBox(height: Sp.xxs),
                Text(why.hint,
                    style: AppType.muted()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ═══════════════ ONT ═══════════════

  Widget _ontBody(OntOpticalInfo o) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _trafficChart(),
        const SizedBox(height: Sp.sm),
        Row(
          children: [
            Expanded(
              child: _MetricTile(
                icon: LucideIcons.arrowDownUp300,
                field: _ontRxTx(o),
                color: (o.rxOk && o.txOk) ? AppColors.brandAccent : AppColors.error,
                fit: true,
                parts: [
                  (text: o.rxPower, color: o.rxOk ? AppColors.brandAccent : AppColors.error),
                  (text: ' / ', color: AppColors.textLow),
                  (text: o.txPower, color: o.txOk ? AppColors.textHi : AppColors.error),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: Sp.sm),
        Row(
          children: [
            Expanded(
              child: _MetricTile(
                icon: LucideIcons.zap300,
                field: _ontVoltage(o),
                color: o.voltageOk ? AppColors.textHi : AppColors.warningFill,
              ),
            ),
            const SizedBox(width: Sp.sm),
            Expanded(
              child: _MetricTile(
                icon: LucideIcons.thermometer300,
                field: _ontTemp(o),
                color: o.tempOk ? AppColors.textHi : AppColors.warningFill,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _DetailRow(field: _ontKind(o), strong: true),
        if (_ontHasFiber(o)) _DetailRow(field: _ontFiber(o)),
      ],
    );
  }

  // ═══════════════ Ubiquiti ═══════════════

  Widget _ubntBody(UbiquitiStatus u) {
    // 🐛 بلاغ 2026-08-31 بصورة: «↓587K ↑3…» — رقم الرفع مقصوص.
    //
    // القياس من ملفّ الخطّ المشحون نفسه (IBMPlexSansArabic-700، upem
    // 1000) لا بالتقدير:
    //
    //   المتاح للبلاطة @414dp = (414 − 82) ÷ 3 − 24 = 86.67 نقطة
    //   «↓587K ↑3.2M» @14px    = 6.861em × 14      = 96.05 نقطة
    //
    // والسهمان وحدهما 1.800em — **26٪ من النصّ** بلا أيّ معلومة
    // رقميّة (U+2191/U+2193 عرضهما 0.900em، أوسع من الرقم بـ50٪).
    //
    // ولا يوجد هاتف يتّسع لها: 320→55.3 · 360→68.7 · 393→79.7 ·
    // 414→86.7 · 430→92.0 نقطة، وكلّها دون الـ96.05. حتّى القيمة
    // الدنيا «↓0K ↑0K» (64.8) تفيض على 320.
    //
    // والأسوأ أنّ القصّ يكذب لا يُخفي فقط: على 360 يختفي الرفع كلّه،
    // وعلى 320 تختفي وحدة القياس فيُقرأ «587» بلا معرفة أكيلو هي أم
    // ميغا، وعلى 320 مع تكبير 1.2 يصير «↓58…» — رقمٌ **خاطئ**.
    //
    // الحلّ بنيويّ لا تجميليّ: القصيرتان ثابتتا الطول تتقاسمان الصفّ،
    // والترافيك — الوحيد المتغيّر الطول — يأخذ العرض الكامل (324 نقطة
    // على 414dp = 3.4× حاجته، و226 على 320dp = 2.4×).
    final short = <Widget>[
      if (u.signalDbm != null)
        _MetricTile(
          field: _ubntSignal(u),
          color: _healthColor(u.signalHealth),
        ),
      if (u.ccqPercent != null)
        _MetricTile(
          field: _ubntCcq(u),
          color: _healthColor(u.ccqHealth),
        ),
      // SNR يبقى في الصفّ: قصيرٌ ثابت («28 dB») ولا يظهر إلّا حين لا
      // يُصدّر الإصدار عدّادات بايت، فلا يزاحم الترافيك أبداً.
      if (_snap?.kind != DeviceKind.ubiquiti && u.snrDb != null)
        _MetricTile(
          field: CopyField('SNR', '${u.snrDb} dB'),
          color: AppColors.textHi,
        ),
      // الراوتر (١١ نوفمبر — المالك: «عدد المتصلين… الوايرلس تلكاه المتصل الفعلي»): أجهزة الوايرلس المتّصلة الآن، قصيرٌ ثابت.
      // ومنسدلٌ بنقر الوكيل (المالك: «اجعلها توكل بتن… يطلعه ايبي وماك واسم الجهاز… مغلق دائما الا ينقره الوكيل»).
      if (u.isRouter && u.peerCount != null) _routerClientsTile(u),
    ];

    // الترافيك اللحظي محلّ SNR (طلب المستخدم 2026-08-30): SNR رقم
    // شبه ثابت يُنظر إليه عند التركيب، والترافيك هو ما يُسأل عنه
    // يوميّاً — «هل المشترك يسحب فعلاً؟».
    final Widget? wide = _snap?.kind == DeviceKind.ubiquiti
        ? _trafficChart()
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (short.isNotEmpty)
          // ⚠️ بلا `crossAxisAlignment: CrossAxisAlignment.stretch` هنا.
          // هي الغريزة لتسوية ارتفاع البلاطات، لكنّها تُعيد المشكلة:
          // تفرض قيداً ضيّقاً على الأبناء فيُقصّ النصّ من جديد.
          Row(
            children: [
              for (var i = 0; i < short.length; i++) ...[
                if (i > 0) const SizedBox(width: Sp.sm),
                Expanded(child: short[i]),
              ],
            ],
          ),
        // القائمة المنسدلة للمتّصلين (تحت صفّ البلاطات مباشرةً) — تظهر فقط حين ينقر الوكيل البلاطة.
        if (u.isRouter && _clientsExpanded && u.clients.isNotEmpty) _routerClientsList(u),
        if (wide != null) ...[
          if (short.isNotEmpty) const SizedBox(height: Sp.sm),
          wide, // العرض الكامل — بلا Expanded وبلا جار
        ],
        if (short.isNotEmpty || wide != null) const SizedBox(height: 14),
        _DetailRow(field: _ubntKind(u), strong: true),
        // مدّة اتّصال الإنترنت (PPPoE) — من متغيّرات المالك الثلاثة («مده الاتصالات»)؛ صفّ كامل العرض لا بلاطة (نصٌّ عربيّ طويل).
        if (u.isRouter && u.wanOnlineSeconds != null)
          _DetailRow(field: _routerOnline(u), rtlValue: true),
        if (u.isRouter && u.wanType.isNotEmpty)
          _DetailRow(field: _routerWan(u), small: true),
        // سرعة منفذ الإنترنت (المالك ١١ نوفمبر: «سرعه المنفذ wan») — حين يصدّرها الراوتر (Tenda).
        if (u.isRouter && u.wanLinkMbps != null)
          // «مشترك بجهازين» (١٤ نوفمبر): منفذ الراوتر = الطرف الثاني لكيبل النانو نفسه — باسمه في كرت «الجهاز الثاني»
          _DetailRow(field: widget.slot == 2 ? _routerWanLink(u, label: tl('منفذ الراوتر')) : _routerWanLink(u), small: true),
        if (u.firmware.isNotEmpty)
          _DetailRow(field: _ubntFirmware(u), small: true),
        if (u.ssid.isNotEmpty)
          _DetailRow(
            field: _ubntSsid(u),
            small: true,
            // اسم السكتور يُنسَخ كثيراً (بحثٌ عنه في اللوحة، إرسالٌ
            // لفنّيّ) — ونسخه يدويّاً من شاشةٍ لا تُحدَّد نصوصها متعذّر.
            trailing: _CopyIcon(
              value: u.ssid,
              label: 'SSID',
            ),
          ),
        if ((u.uptimeSeconds ?? 0) > 0)
          _DetailRow(field: _ubntUptime(u), rtlValue: true),
        if (u.isRouter && u.dhcpCount != null)
          _DetailRow(field: _routerDhcp(u), small: true),
        // 🐛 كانتا صفّاً واحداً بتسمية «الإرسال / الاستقبال» (7.24em —
        // أطول تسمية في الكارت) فتُقصّ سرعة الاستقبال على 360dp،
        // فقُسِّمتا صفّين. والآن تعودان صفّاً واحداً **بتسمية لاتينيّة
        // قصيرة** «TX / RX» (‏≈2.6em، أقصر من «الإرسال» وحدها) ووحدةٍ
        // واحدة في آخر القيمة بدل تكرارها مرّتين — فالسبب الذي فرض
        // القسمة زال، لا أُهمل.
        if (_ubntHasRates(u)) _DetailRow(field: _ubntRates(u)),
        if (u.peerMac != null && u.peerMac!.isNotEmpty)
          _DetailRow(field: _ubntPeerMac(u), small: true),
        // السكتر الذي يتّصل به النانو (١٦ ديسمبر — المالك: «بالمعلومات بالاخير اي بي السكتر المتصل عليه، والسيستم ايدنتيتي او الديفايس
        // نيم مالته بين قوسين»): «IP (الاسم)» كما يعرفهما النانو نفسه.
        if (_hasSector(u)) _SectorRow(u: u, company: widget.company),
        // مطلب 2026-06-11: عرض كل المنافذ (لا فقط primary) — كل
        // eth interface بحبّة منفصلة مع plugged/speed.
        if (u.lanPorts.isNotEmpty) _lanPortsRow(u.lanPorts),
        // «كلمة سرّ الواي فاي» — عرضٌ ونسخٌ وتغيير (١٢ نوفمبر) للعائلات المبنيّة والمجرَّبة.
        if (u.isRouter && RouterOps.canWifi(u.vendor)) ...[
          const SizedBox(height: Sp.sm),
          Divider(height: 1, color: AppColors.divider),
          RouterWifiPanel(vendor: u.vendor, creds: _routerCreds, onBusy: _routerOpBusy, onRebooted: _routerRebooting, net: _netF),
        ],
      ],
    );
  }

  /// الاعتماد الذي دخل به الفحص على هذا الراوتر (أو مرشّح الوكيل) — للواي فاي والإقلاع والنبضة الحيّة.
  Future<RouterCreds?> _routerCreds() => DeviceProbeApi.resolveTplinkCreds(
        fallbackIp: widget.ip,
        subscriberUsername: widget.username,
        company: widget.company,
        slot: widget.slot,
      );

  /// بلاطة «المتّصلون الآن» — قابلةٌ للنقر لفتح/طيّ قائمة الأجهزة حين تتوفّر تفاصيلها (المالك: «توكل بتن… مغلق دائما الا ينقره الوكيل»)،
  /// وإلّا بلاطةٌ عاديّة (عدٌّ بلا تفاصيل).
  Widget _routerClientsTile(UbiquitiStatus u) {
    if (u.clients.isEmpty) {
      return _MetricTile(field: _routerClients(u), color: AppColors.textHi);
    }
    return InkWell(
      borderRadius: BorderRadius.circular(R.icon),
      onTap: () => setState(() => _clientsExpanded = !_clientsExpanded),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
        decoration: BoxDecoration(
          color: AppColors.surfaceSunken,
          borderRadius: BorderRadius.circular(R.icon),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Flexible(
                  child: Text(tl('المتّصلون الآن'),
                      style: AppType.micro(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: Sp.xs),
                Icon(
                  _clientsExpanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 15,
                  color: AppColors.brandAccent,
                ),
              ],
            ),
            const SizedBox(height: Sp.xxs),
            Text('${u.peerCount}',
                textDirection: TextDirection.ltr,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.cardTitle(color: AppColors.textHi)
                    .copyWith(fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }

  /// القائمة المنسدلة: كلّ جهازٍ باسمه (أو رقمه) وآيبيه وماكه مرتّباً، والماك قابلٌ للنسخ؛ والسلكيّ موسوم.
  Widget _routerClientsList(UbiquitiStatus u) {
    final cs = u.clients;
    return Container(
      margin: const EdgeInsets.only(top: Sp.sm),
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.xs),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.icon),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < cs.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: AppColors.border),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Sp.sm),
              child: _clientRow(cs[i], i + 1),
            ),
          ],
        ],
      ),
    );
  }

  Widget _clientRow(RouterClient c, int n) {
    final name = (c.name != null && c.name!.trim().isNotEmpty)
        ? c.name!.trim()
        : tl('جهاز {0}', [n]);
    return Row(
      children: [
        SizedBox(
          width: 18,
          child: Text('$n',
              textDirection: TextDirection.ltr,
              style: AppType.micro(color: AppColors.textLabel)),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(name,
                        style: AppType.body()
                            .copyWith(fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ),
                  if (c.wired) ...[
                    const SizedBox(width: Sp.xs),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5, vertical: 1),
                      decoration: Look.decor(BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(R.pill),
                      )),
                      child: Text(tl('سلكيّ'),
                          style: AppType.micro(color: AppColors.textLabel)),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 1),
              // إشارة الجهاز اللاسلكيّ عند الراوتر ونطاقه قبل الماك (Ruijie Reyee) — ضعفها عند المشترك سببٌ شائع لبطء «الإنترنت».
              // سطرٌ واحد يُقصّ من آخره: الماك أوّلاً (وله زرّ نسخ)، والإشارة تبقى.
              if (c.signalDbm == null)
                Text(c.mac,
                    textDirection: TextDirection.ltr,
                    style: AppType.micro(color: AppColors.textLabel),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis)
              else
                Text.rich(
                  TextSpan(children: [
                    TextSpan(
                        text: c.band == null ? '${c.signalDbm} dBm' : '${c.signalDbm} dBm · ${c.band}',
                        style: AppType.micro(color: _clientSignalColor(c.signalDbm!)).copyWith(fontWeight: FontWeight.w600)),
                    TextSpan(text: '   ${c.mac}'),
                  ]),
                  textDirection: TextDirection.ltr,
                  style: AppType.micro(color: AppColors.textLabel),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        ),
        if (c.ip != null && c.ip!.isNotEmpty) ...[
          const SizedBox(width: Sp.sm),
          Text(c.ip!,
              textDirection: TextDirection.ltr,
              style: AppType.body(color: AppColors.textHi)),
        ],
        _CopyIcon(value: c.mac, label: 'MAC'),
      ],
    );
  }

  /// لون إشارة جهازٍ عند الراوتر: من -65 dBm فأقوى جيّدة، وحتى -75 dBm مقبولة، وأضعف منها ضعيفة (حدود بلاطة الإشارة نفسها).
  static Color _clientSignalColor(int dbm) =>
      dbm >= -65 ? AppColors.success : (dbm >= -75 ? AppColors.warning : AppColors.error);

  /// صفّ المنافذ — تسمية يمين وحبّات المنافذ يسار، كما في المخطّط
  /// («ETH0 · 100M» بلون البراند و«ETH1 · مفصول» رماديّة).
  Widget _lanPortsRow(List<LanPort> ports) {
    // «مشترك بجهازين» (١٤ نوفمبر — مقترحٌ قبله المالك: «الاثنين يقروه ايثر ١٠٠… لازم نميز»): للمشترك جهازٌ ثانٍ ⇒ منافذ النانو
    // «كيبل النانو» (الحكم عليه منه وحده) — ومنفذ الراوتر باسمه في كرت «الجهاز الثاني».
    final second = widget.slot == 1 &&
        (DeviceConfigApi.peekConfig(widget.username, company: widget.company)?.hasSecond ?? false);
    final base = _lanPortsField(ports);
    final field = second ? CopyField(tl('كيبل النانو'), base.value, noun: tl('حالة كيبل النانو')) : base;
    return Copyable.field(
      field,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Sp.xs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(field.label,
                style: AppType.body(color: AppColors.textLabel)),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: Sp.x6,
                runSpacing: Sp.x6,
                children: [for (final p in ports) _lanChip(p)],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _lanChip(LanPort p) {
    final unplugged = !p.plugged;
    // 🐛 `displaySpeed` تُرجع «Unplugged» لمنفذٍ **موصول** لا سرعة له —
    // وairOS 5 لا يُصدّر سرعة إطلاقاً، فكان منفذ المشترك المتّصل
    // يُعرَض «LAN · Unplugged». الحقيقة أنّه متّصلٌ وسرعته مجهولة،
    // وهذا غير «مفصول» تماماً.
    final speedUnknown = p.speedUnknown;
    final speed = p.displaySpeed;
    final Color fg = unplugged
        ? AppColors.textLow
        : (speedUnknown ? AppColors.success : _speedColor(speed));
    final Color bg = unplugged ? AppColors.bg : AppColors.brandSoftBg;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: Sp.xs),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(R.sm),
      ),
      child: Text(
        _lanPortText(p),
        textDirection: speedUnknown ? TextDirection.rtl : TextDirection.ltr,
        style: AppType.pillLabel(color: fg).copyWith(letterSpacing: 0),
      ),
    );
  }

  static Color _speedColor(String speed) {
    if (speed.contains('Gbps')) return AppColors.brandAccent;
    final m = RegExp(r'(\d+)\s*Mbps').firstMatch(speed);
    final mbps = m == null ? null : int.tryParse(m.group(1)!);
    if (mbps == null) return AppColors.textMid;
    return mbps >= 100 ? AppColors.brandAccent : AppColors.warningFill;
  }

  static Color _healthColor(String h) {
    switch (h) {
      case 'good':
        return AppColors.brandAccent;
      case 'warn':
        return AppColors.warningFill;
      case 'bad':
        return AppColors.error;
      default:
        return AppColors.textHi;
    }
  }

  static String _rate(int? kbps) {
    if (kbps == null || kbps == 0) return '—';
    if (kbps >= 1000) return '${(kbps / 1000).toStringAsFixed(1)} Mbps';
    return '$kbps Kbps';
  }

  /// «39.0 / 72.2 Mbps» — الوحدة مرّةً واحدة في الآخر.
  ///
  /// تكرارها («39.0 Mbps / 72.2 Mbps») يضيف ٥ محارف بلا معلومة، وهي
  /// نفسها المحارف التي كانت تُقصّ سرعة الاستقبال على الشاشات الضيّقة.
  /// وتختلف الوحدتان؟ حينها نكتبهما كاملتين — الصدق قبل الاختصار.
  static String _ratePair(int? txKbps, int? rxKbps) {
    final tx = txKbps ?? 0;
    final rx = rxKbps ?? 0;
    bool isMb(int v) => v >= 1000;
    String num(int v) =>
        isMb(v) ? (v / 1000).toStringAsFixed(1) : v.toString();
    if (tx == 0 && rx == 0) return '—';
    if (tx == 0 || rx == 0 || isMb(tx) != isMb(rx)) {
      return '${_rate(txKbps)} / ${_rate(rxKbps)}';
    }
    return '${num(tx)} / ${num(rx)} ${isMb(tx) ? 'Mbps' : 'Kbps'}';
  }

  /// «10 أيّام و3 ساعات و25 دقيقة» — بصيغة عربيّة سليمة.
  ///
  /// 🐛 كانت «10 يوم 3 س»: مفردٌ بعد العشرة، واختصاراتٌ بلا رابط.
  /// والعربيّة تُميّز المفرد والمثنّى وجمعَي القلّة والكثرة، وتجاهلُها
  /// يجعل النصّ يبدو آليّاً في شاشةٍ عربيّةٍ بالكامل.
  static String _uptime(int seconds) {
    final d = seconds ~/ 86400;
    final h = (seconds % 86400) ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final parts = <String>[
      if (d > 0) _plural(d, tl('يوم'), tl('يومان'), tl('أيّام'), tl('يوماً')),
      if (h > 0) _plural(h, tl('ساعة'), tl('ساعتان'), tl('ساعات'), tl('ساعة')),
      if (m > 0 && d == 0) _plural(m, tl('دقيقة'), tl('دقيقتان'), tl('دقائق'), tl('دقيقة')),
    ];
    if (parts.isEmpty) return tl('أقلّ من دقيقة');
    return parts.join(tl(' و'));
  }

  /// تصريف العدد في العربيّة: الواحد والاثنان بلا رقم، ومن ثلاثةٍ إلى
  /// عشرةٍ جمعُ قلّة، وما فوقها مفردٌ منصوب (تمييز).
  static String _plural(
      int n, String one, String two, String few, String many) {
    if (n == 1) return one;
    if (n == 2) return two;
    if (n <= 10) return '$n $few';
    return '$n $many';
  }

  /// «قبل ٣ د» — عمر آخر قراءة ناجحة.
  static String _ago(DateTime at) {
    final d = DateTime.now().difference(at);
    if (d.inSeconds < 45) return tl('الآن');
    if (d.inMinutes < 60) return tl('قبل {0} د', [d.inMinutes]);
    if (d.inHours < 24) return tl('قبل {0} س', [d.inHours]);
    return tl('قبل {0}', [arDays(d.inDays)]);
  }
}

/// أيقونة نسخٍ صغيرة تُلصق بقيمة صفّ التفصيل.
class _CopyIcon extends StatelessWidget {
  const _CopyIcon({required this.value, required this.label});
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return InkResponse(
      radius: 16,
      onTap: () => copyToClipboard(context, value, label: label),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Icon(LucideIcons.copy300, size: 13, color: AppColors.textLabel),
      ),
    );
  }
}

/// زرّ أيقوني في رأس الكارت — 18dp بلا خلفيّة، كما في المخطّط.
class _HeaderIcon extends StatelessWidget {
  const _HeaderIcon({
    required this.icon,
    this.onTap,
    this.busy = false,
    this.color,
  });
  final IconData icon;
  final VoidCallback? onTap;
  final bool busy;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(R.sm),
      child: Padding(
        padding: const EdgeInsets.all(Sp.xs),
        child: SizedBox(
          width: 18,
          height: 18,
          child: busy
              ? Padding(
                  padding: const EdgeInsets.all(1.5),
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: AppColors.textLow),
                )
              : Icon(icon, size: 18, color: color ?? AppColors.textLow),
        ),
      ),
    );
  }
}

/// البلاطة الغاطسة للقياس — تسمية 10.5 فوق قيمة 14/w700 ملوّنة دلاليّاً.
/// تسميتها وقيمتها من [field] الذي يُنسخ بالضغط المطوّل — ما يُرى يُنسخ.
class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.field,
    required this.color,
    this.icon,
    this.parts,
    this.fit = false,
  });
  final CopyField field;
  final Color color;
  final IconData? icon;

  /// القيمة تُصغَّر لتتّسع (نصف بلاطة) بدل أن تُقصّ.
  final bool fit;

  /// قيمةٌ بألوان (التحميل/الرفع، RX/TX) — المالك ٢٢ أكتوبر: «خلّي الأبلود يختلف عن الداونلود للتمييز، وكذلك RX/TX».
  /// النسخ يبقى نصّ [field].
  final List<({String text, Color color})>? parts;

  String get label => field.label;
  String get value => field.value;

  @override
  Widget build(BuildContext context) {
    return Copyable.field(
      field,
      radius: R.icon,
      child: _tile(),
    );
  }

  Widget _fitted(Widget text) => fit
      ? FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: text,
        )
      : text;

  Widget _tile() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Sp.md, vertical: Sp.sm),
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.icon),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 13, color: AppColors.textLabel),
                const SizedBox(width: Sp.xs),
              ],
              Flexible(
                child: Text(label,
                    style: AppType.micro(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
          const SizedBox(height: Sp.xxs),
          _fitted(parts == null
              ? Text(
                  value,
                  textDirection: TextDirection.ltr,
                  maxLines: 1,
                  overflow: fit ? TextOverflow.visible : TextOverflow.ellipsis,
                  style: AppType.cardTitle(color: color)
                      .copyWith(fontWeight: FontWeight.w700),
                )
              : Text.rich(
                  TextSpan(children: [
                    for (final p in parts!)
                      TextSpan(
                        text: p.text,
                        style: AppType.cardTitle(color: p.color)
                            .copyWith(fontWeight: FontWeight.w700),
                      ),
                  ]),
                  textDirection: TextDirection.ltr,
                  maxLines: 1,
                  overflow: fit ? TextOverflow.visible : TextOverflow.ellipsis,
                )),
        ],
      ),
    );
  }
}

/// صفّ تفصيل — تسمية خافتة يمين وقيمة `ltr` يسار. الصفّ كلّه يُنسخ
/// بالضغط المطوّل ([field]).
class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.field,
    this.strong = false,
    this.small = false,
    this.trailing,
    this.rtlValue = false,
  });
  final CopyField field;

  String get label => field.label;
  String get value => field.value;

  /// ودجة تُلصق بعد القيمة (زرّ نسخ مثلاً). تأخذ مقاسها الطبيعيّ
  /// فقط، فلا تُزاحم القيمة على العرض.
  final Widget? trailing;

  /// القيم العربيّة (مدّة التشغيل) تُعرَض باتّجاه عربيّ؛ الإجبار على
  /// `ltr` يقلب ترتيب كلماتها. أمّا العناوين والأرقام فتبقى `ltr`.
  final bool rtlValue;

  /// أوّل صفّ في المجموعة (نوع الجهاز) بلون نصّ عالٍ.
  final bool strong;

  /// القيم الطويلة (firmware / SSID / MAC) بدرجة أصغر حتى لا تلتفّ.
  final bool small;

  @override
  Widget build(BuildContext context) {
    final style = small
        ? AppType.body(color: AppColors.textBody).copyWith(fontSize: 11.5)
        : AppType.body(
            color: strong ? AppColors.textHi : AppColors.textBody,
          );
    return Copyable.field(field, child: _row(style));
  }

  Widget _row(TextStyle style) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Sp.xs),
      child: Row(
        children: [
          // ⚠️ التسمية **بلا مرونة**، والقيمة `Expanded` تبتلع الباقي.
          //
          // 🐛 كانت التسمية `Flexible(1)` والقيمة `Expanded(1)` —
          // فيقتسمان مناصفةً، والفضفاض الذي يأخذ أقلّ لا يُعيد الباقي.
          // فـSSID طويلٌ يُقصّ عند النصف بينما «SSID» يشغل خُمس نصفه.
          //
          // والتسميات هنا ثوابتُ قصيرة («SSID» · «Peer MAC» · «نوع
          // الجهاز») لا تتجاوز عشرة محارف — فتثبيتُها آمن، والقيمة هي
          // المتغيّرة فتستحقّ كلّ ما تبقّى. البيانات أثمن من عنوانها،
          // وهذا هو تحقيق تلك النيّة لا نقضُها.
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.body(color: AppColors.textLabel),
          ),
          const SizedBox(width: Sp.md),
          Expanded(
            child: Text(
              value,
              // الطرف الأيسر لكلّ القيم: الصفّ عربيّ فالتسمية يميناً،
              // والقيم كانت تلتصق بها وتترك فراغاً يسارها. توحيدُها
              // على الحافّة يجعل الأرقام في عمودٍ واحد تُقرأ مسحاً.
              textAlign: rtlValue ? TextAlign.end : TextAlign.left,
              textDirection:
                  rtlValue ? TextDirection.rtl : TextDirection.ltr,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: Sp.x6),
            trailing!,
          ],
        ],
      ),
    );
  }
}

/// هيكل نابض — بلاطة القياس أثناء الفحص.
class _SkeletonBox extends StatelessWidget {
  const _SkeletonBox({required this.height});
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: AppColors.surfaceSunken,
        borderRadius: BorderRadius.circular(R.icon),
      ),
    );
  }
}

/// هيكل نابض — سطر تفصيل أثناء الفحص.
class _SkeletonBar extends StatelessWidget {
  const _SkeletonBar({required this.widthFactor});
  final double widthFactor;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: FractionallySizedBox(
        widthFactor: widthFactor,
        child: Container(
          height: 12,
          decoration: BoxDecoration(
            color: AppColors.surfaceSunken,
            borderRadius: BorderRadius.circular(R.pill),
          ),
        ),
      ),
    );
  }
}

/// صياغة معدّل بالبت/ثانية بوحدة مقروءة.
///
/// منزلة عشريّة واحدة: البلاطة ضيّقة، ومنزلتان تدفعان النصّ للقصّ في
/// «↓12.34 ↑3.45».
/// يُنسّق معدّلاً بالبت/ثانية.
///
/// 🐛 كان يفتح بـ`if (bps < 1000) return '0K';` — فمشتركٌ يسحب 400 إلى
/// 999 بت/ث يُعرَض «0K»، وهو **بصريّاً مطابق** للوصلة الميّتة. فيستنتج
/// المدير أنّ المشترك لا يسحب شيئاً وقد يقطعه. جوابٌ خاطئ بثقة، لا نقص.
///
/// و«0K» ليست أقصر ممّا يستحقّ: بعد أن أخذت بلاطة الترافيك العرض
/// الكامل (2026-08-31) صار الفارق بين «0K» و«587b» بلا أثر على التخطيط.
@visibleForTesting
String fmtBpsForTest(int bps) => _fmtBps(bps);

/// «3.4 Mbps» / «37 Kbps» — معدّلٌ بوحدةٍ صريحة لبلاطة ترافيك الـONU.
String formatBpsUnit(int bps) {
  if (bps < 1000) return '${bps < 0 ? 0 : bps} bps';
  if (bps < 1000000) return '${(bps / 1000).toStringAsFixed(0)} Kbps';
  if (bps < 1000000000) return '${(bps / 1000000).toStringAsFixed(1)} Mbps';
  return '${(bps / 1000000000).toStringAsFixed(2)} Gbps';
}

String _fmtBps(int bps) {
  if (bps <= 0) return '0';
  if (bps < 1000) return '${bps}b'; // الصدق أهمّ من التوحيد
  if (bps < 1000000) return '${(bps / 1000).toStringAsFixed(0)}K';
  if (bps < 1000000000) return '${(bps / 1000000).toStringAsFixed(1)}M';
  return '${(bps / 1000000000).toStringAsFixed(1)}G';
}

// ─────────────────── القراءات كما تُنسخ ───────────────────
//
// كلّ قراءةٍ في الكارت `CopyField` واحد: منه ترسم البلاطة أو الصفّ
// تسميتها وقيمتها، ومنه يُنسخ بالضغط المطوّل، ومنه يبني «نسخ كلّ
// المعلومات» في صفحة المشترك سطوره — فلا تختلف تسميةٌ ولا وحدة.

CopyField _ontRx(OntOpticalInfo o) => CopyField('RX Power', '${o.rxPower} dBm');

CopyField _ontTx(OntOpticalInfo o) => CopyField('TX Power', '${o.txPower} dBm');

CopyField _ontRxTx(OntOpticalInfo o) => CopyField('RX / TX (dBm)', '${o.rxPower} / ${o.txPower}');

CopyField _ontVoltage(OntOpticalInfo o) =>
    // ٦ نوفمبر (المالك: «لازم تتحول لل V» ثمّ «ماكو ٣.35 هيج فولتيه… اقل شي ١١ او ١٢»): هذه فولتيّة موديول الضوء داخل الجهاز (٣٫٣ V
    // دائماً) لا فولتيّة الأدابتر (١٢ V — لا يقيسها الجهاز) ⇒ اسمها الصريح وبالفولت
    CopyField(tl('فولتيّة وحدة الضوء'), _volts(o.voltage));

/// ملّي فولت (كما تعطيه صفحة الجهاز) ⇒ «3.35 V»؛ ما لا يُفهم يبقى كما هو.
String _volts(String mv) {
  final v = double.tryParse(mv.trim());
  if (v == null || v <= 0) return mv.trim().isEmpty ? '—' : mv;
  return '${(v / 1000).toStringAsFixed(2)} V';
}

CopyField _ontTemp(OntOpticalInfo o) =>
    CopyField(tl('الحرارة'), '${o.temperature} °C');

/// هواوي كما كان؛ وZTE بطرازه كما يسمّيه الجهاز («ZTE MH80»).
CopyField _ontKind(OntOpticalInfo o) => o.isZte
    ? CopyField(tl('نوع الجهاز'), o.model.isEmpty ? 'ZTE ONT' : 'ZTE ${o.model}')
    : CopyField(tl('نوع الجهاز'), 'Huawei ONT');

/// «--» يرسله الـONT حين لا حالة — ليست قيمة.
bool _ontHasFiber(OntOpticalInfo o) =>
    o.sendStatus.trim().isNotEmpty && o.sendStatus.trim() != '--';

CopyField _ontFiber(OntOpticalInfo o) => CopyField(tl('حالة الليف'), o.sendStatus);

CopyField _ubntSignal(UbiquitiStatus u) =>
    CopyField(tl('الإشارة'), '${u.signalDbm} dBm');

CopyField _ubntCcq(UbiquitiStatus u) => CopyField('CCQ', '${u.ccqPercent}%');

/// يوبيكويتي كما كان؛ وTP-Link بطرازه كما يسمّيه الجهاز («Emad (TP-Link CPE610 v2.0)»)؛ والراوتر الكلاسيكيّ «راوتر TP-Link TL-WR741ND v4».
CopyField _ubntKind(UbiquitiStatus u) {
  final brand = u.isTplink
      ? (u.model.isEmpty ? 'TP-Link' : 'TP-Link ${u.model}')
      : u.isTenda || u.isTendaWm
          ? (u.model.isEmpty ? tl('راوتر Tenda') : tl('راوتر Tenda {0}', [u.model]))
          : u.isMtRouter
              ? (u.model.isEmpty ? tl('راوتر MikroTik') : tl('راوتر MikroTik {0}', [u.model]))
              : u.isMikrotik
                  ? (u.model.isEmpty ? 'MikroTik' : 'MikroTik ${u.model}')
                  : u.isReyee
                      ? (u.model.isEmpty ? tl('راوتر Ruijie') : tl('راوتر Ruijie {0}', [u.model]))
                      : u.isRecipe
                          ? _recipeName(u)
                          : u.isRouter
                              ? (u.model.isEmpty ? tl('راوتر TP-Link') : tl('راوتر TP-Link {0}', [u.model]))
                              : null;
  return CopyField(
    tl('نوع الجهاز'),
    brand != null
        ? (u.hostname.isEmpty ? brand : '${u.hostname} ($brand)')
        : (u.hostname.isEmpty ? 'Ubiquiti' : '${u.hostname} (UBNT)'),
  );
}

/// جهاز وصفة («الكاشف»): شركته كما تقولها الوصفة ثمّ طرازه — وكثيرٌ من الطُّرز يبدأ باسم شركته، فلا يُكرَّر.
String _recipeName(UbiquitiStatus u) {
  final brand = u.brand.trim(), model = u.model.trim();
  final name = model.toLowerCase().startsWith(brand.toLowerCase()) ? model : '$brand $model'.trim();
  if (u.isRouter) return name.isEmpty ? tl('راوتر المشترك') : tl('راوتر {0}', [name]);
  return name.isEmpty ? tl('جهاز المشترك') : name;
}

CopyField _ubntFirmware(UbiquitiStatus u) => CopyField(tl('الإصدار'), u.firmware);

CopyField _ubntSsid(UbiquitiStatus u) => CopyField('SSID', u.ssid);

CopyField _ubntUptime(UbiquitiStatus u) => CopyField(
      tl('مدّة التشغيل'),
      _DeviceProbeCardState._uptime(u.uptimeSeconds ?? 0),
    );

bool _ubntHasRates(UbiquitiStatus u) =>
    (u.txRateKbps ?? 0) > 0 || (u.rxRateKbps ?? 0) > 0;

CopyField _ubntRates(UbiquitiStatus u) => CopyField(
      'TX / RX',
      _DeviceProbeCardState._ratePair(u.txRateKbps, u.rxRateKbps),
    );

CopyField _ubntPeerMac(UbiquitiStatus u) =>
    CopyField('Peer MAC', u.peerMac ?? '');

/// «السكتر» (١٦ ديسمبر): آيبيه رابطٌ يفتح صفحة السكتر داخل التطبيق كعناوين الأجهزة كلّها (المالك: «خلي امكانية النقر ع ايبي وفتحه
/// داخل متصفح مثل ماعدنا»)، واسمه بين قوسين بعده. بتخطيط [_DetailRow] نفسه: التسمية ثابتة والقيمة تأخذ الباقي وتُقصّ من آخر الاسم.
class _SectorRow extends StatelessWidget {
  const _SectorRow({required this.u, this.company});
  final UbiquitiStatus u;

  /// شركة الصفّ في «كل الشركات» (null = المفتوحة) — السكتر يُبحث عنه في أجهزة شركته.
  final String? company;

  @override
  Widget build(BuildContext context) {
    final field = _ubntSector(u);
    final ip = (u.apIp ?? '').trim();
    final name = (u.apName ?? '').trim();
    final style = AppType.body(color: AppColors.textBody).copyWith(fontSize: 11.5);
    final iso = '\u2068$name\u2069';
    return Copyable.field(
      field,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Sp.xs),
        child: Row(
          children: [
            Text(field.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.body(color: AppColors.textLabel)),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Row(
                  children: [
                    // بيانات دخوله من قسم الأجهزة إن كان مسجَّلاً فيه (٢١ ديسمبر — كانت صفحته تُفتح بخانتين فارغتين)
                    if (ip.isNotEmpty)
                      DeviceIpLink(
                        ip,
                        title: name.isEmpty ? null : name,
                        style: style,
                        logins: DeviceWebSavedLogins.ofAddress(ip, company: company),
                      ),
                    if (name.isNotEmpty)
                      Flexible(
                        child: Text(ip.isEmpty ? iso : ' ($iso)', maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

bool _hasSector(UbiquitiStatus u) => (u.apIp ?? '').isNotEmpty || (u.apName ?? '').isNotEmpty;

/// «10.20.30.1 (Sector-North)» — الآيبي ثمّ الاسم بين قوسين؛ الاسم معزولٌ (FSI…PDI) فلا يقلب اسمٌ عربيّ ترتيب السطر.
CopyField _ubntSector(UbiquitiStatus u) {
  final ip = (u.apIp ?? '').trim();
  final name = (u.apName ?? '').trim();
  final iso = name.isEmpty ? '' : '\u2068$name\u2069';
  return CopyField(tl('السكتر'), ip.isEmpty ? iso : (iso.isEmpty ? ip : '$ip ($iso)'));
}

/// أجهزة الوايرلس المتّصلة الآن (صفحة Wireless Statistics) — لا إيجارات DHCP.
CopyField _routerClients(UbiquitiStatus u) => CopyField(tl('المتّصلون الآن'), '${u.peerCount}');

/// مدّة اتّصال الإنترنت (PPPoE «Online Time») — صفرٌ يعني أنّ الراوتر غير متّصل الآن.
CopyField _routerOnline(UbiquitiStatus u) => CopyField(
      tl('مدّة الاتصال'),
      (u.wanOnlineSeconds ?? 0) <= 0 ? tl('غير متّصل بالإنترنت') : _DeviceProbeCardState._uptime(u.wanOnlineSeconds!),
    );

CopyField _routerWan(UbiquitiStatus u) => CopyField(tl('الإنترنت'), u.wanType);

CopyField _routerWanLink(UbiquitiStatus u, {String label = 'منفذ الإنترنت'}) => CopyField(label, '${u.wanLinkMbps}Mbps');

/// إيجارات DHCP (سلكيّ + لاسلكيّ) — تبقى بعد خروج الجهاز، فاسمها «أجهزة DHCP» لا «متّصلون».
CopyField _routerDhcp(UbiquitiStatus u) => CopyField(tl('أجهزة DHCP'), '${u.dhcpCount}');

/// «ETH0 · 100 Mbps» — نصّ حبّة المنفذ كما تُرسم.
String _lanPortText(LanPort p) =>
    '${p.label} · ${p.plugged ? p.displaySpeed : 'مفصول'}';

CopyField _lanPortsField(List<LanPort> ports) => CopyField(
      tl('المنافذ'),
      ports.map(_lanPortText).join(tl('، ')),
      noun: tl('حالة المنافذ'),
    );

/// ملاحظة المدير على جهاز المشترك (إعداد الجهاز) — سطر الكارت الكهرمانيّ.
CopyField deviceNoteField(String notes) =>
    CopyField(tl('ملاحظة الجهاز'), notes.trim(), noun: tl('الملاحظة'));

/// قراءات الجهاز بتسميات الكارت ووحداته — نوع الجهاز أوّلاً ثمّ قراءاته —
/// لـ«نسخ كلّ المعلومات».
///
/// ⚠️ بلا الترافيك اللحظيّ: معدّلُ ثانيةٍ يكذب في رسالةٍ تُقرأ بعد دقيقة.
/// (بلاطته تُنسخ وحدها بالضغط المطوّل لمن أراد اللحظة نفسها.)
///
/// و[at] وقت القراءة يُذكر معها — قراءةٌ عمرها ساعة لا تُرسَل كأنّها الآن.
List<CopyField> deviceCopyFields(DeviceHealthSnapshot snap, {DateTime? at}) {
  final fields = <CopyField>[];
  final ont = snap.ont;
  final u = snap.ubnt;
  if (snap.kind == DeviceKind.ont && ont != null) {
    fields.addAll([
      _ontKind(ont),
      _ontRx(ont),
      _ontTx(ont),
      _ontVoltage(ont),
      _ontTemp(ont),
      if (_ontHasFiber(ont)) _ontFiber(ont),
    ]);
  } else if (snap.kind == DeviceKind.ubiquiti && u != null) {
    fields.addAll([
      _ubntKind(u),
      if (u.isRouter && u.peerCount != null) _routerClients(u),
      if (u.isRouter && u.wanOnlineSeconds != null) _routerOnline(u),
      if (u.isRouter && u.wanType.isNotEmpty) _routerWan(u),
      if (u.isRouter && u.wanLinkMbps != null) _routerWanLink(u),
      if (u.isRouter && u.dhcpCount != null) _routerDhcp(u),
      if (u.signalDbm != null) _ubntSignal(u),
      if (u.ccqPercent != null) _ubntCcq(u),
      if (u.firmware.isNotEmpty) _ubntFirmware(u),
      if (u.ssid.isNotEmpty) _ubntSsid(u),
      if ((u.uptimeSeconds ?? 0) > 0) _ubntUptime(u),
      if (_ubntHasRates(u)) _ubntRates(u),
      if (u.peerMac != null && u.peerMac!.isNotEmpty) _ubntPeerMac(u),
      if (_hasSector(u)) _ubntSector(u),
      if (u.lanPorts.isNotEmpty) _lanPortsField(u.lanPorts),
    ]);
  }
  if (fields.isNotEmpty && at != null) {
    String two(int n) => n.toString().padLeft(2, '0');
    fields.add(CopyField(
      tl('وقت قراءة الجهاز'),
      '${at.year}/${two(at.month)}/${two(at.day)} '
          '${two(at.hour)}:${two(at.minute)}',
    ));
  }
  return fields;
}
