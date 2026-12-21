import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../api/agent_alerts_api.dart';
import '../api/company_route.dart';
import '../api/network_devices_api.dart';
import '../core/net/device_net.dart';
import '../core/platform/app_platform.dart';
import '../models/network_device.dart';
import 'agent_net_presence.dart';
import 'device_events.dart';
import 'device_sweep_coordinator.dart';
import 'merged_mode.dart';
import 'permissions_service.dart';

/// حال مراقبة الحاسبة: مطفأة بيد الوكيل · تبدأ · لا أجهزة · تراقب · لا تصل جهازاً (ليست على شبكة الأجهزة) · مقفلة (صلاحيّة أو رفض الخادم).
enum DeskWatchPhase { off, starting, noDevices, watching, offNet, locked }

@immutable
class DeskWatchState {
  const DeskWatchState({
    this.supported = false,
    this.enabled = true,
    this.phase = DeskWatchPhase.starting,
    this.devices = 0,
    this.reached = 0,
    this.lastRoundAt,
    this.lastReportAt,
  });

  /// نسخة الحاسبة (ويندوز/ماك) — الهاتف لا يراقب بالخلفيّة.
  final bool supported;
  final bool enabled;
  final DeskWatchPhase phase;

  /// كم جهازاً تراقب، وكم ردّ منها في آخر جولة.
  final int devices;
  final int reached;
  final DateTime? lastRoundAt;
  final DateTime? lastReportAt;

  /// تراقب الآن فعلاً: تعمل، وآخر جولةٍ لها قريبة.
  bool watchingAt(DateTime now) =>
      supported && enabled && phase == DeskWatchPhase.watching && lastRoundAt != null && now.difference(lastRoundAt!) < const Duration(minutes: 3);

  DeskWatchState copyWith({bool? supported, bool? enabled, DeskWatchPhase? phase, int? devices, int? reached, DateTime? lastRoundAt, DateTime? lastReportAt}) =>
      DeskWatchState(
        supported: supported ?? this.supported,
        enabled: enabled ?? this.enabled,
        phase: phase ?? this.phase,
        devices: devices ?? this.devices,
        reached: reached ?? this.reached,
        lastRoundAt: lastRoundAt ?? this.lastRoundAt,
        lastReportAt: lastReportAt ?? this.lastReportAt,
      );
}

typedef DeskProbeRow = ({int id, String status, int? responseMs});

/// «الحاسبة تراقب بالخلفيّة» (٢٠ ديسمبر — المالك: «اي كمل الحاسبة وخطوات الربط»؛ قبله: «الوكيل اريد يكون واضح يعرف شلون يفعل
/// التنبيهات التلقائية حتى اذا هو… خارج الشبكة»): برنامج الحاسبة بالمكتب على شبكة الأجهزة ويبقى مفتوحاً — فيفحص أجهزة الصفحة كلّ
/// [every] ما دام مفتوحاً، في أيّ قسمٍ كان وولو كانت نافذته خلف غيرها، ويبلغ الخادم ([NetworkDevicesApi.postProbeResults] بعلامة
/// `client: desk`) فيقرّر محرّك «تنبيهات أجهزتي» «انقطع/عاد» ويشعر هاتف الوكيل وهو بعيد. بلا VPN ولا إعداد.
///
/// كانت شاشة الأجهزة وحدها تفحص، وفقط وتبويبها ظاهر والنافذة أمامك ([AppLifecycleState.inactive] على الحاسبة = فقدت التركيز) —
/// قيس ٢٠ ديسمبر: ٦٩٢ وكيلاً من ٩٣٣ لا يراقب أجهزتهم أحدٌ أغلب اليوم.
///
/// القواعد:
/// * شاشة الأجهزة تفحص وتبلغ بنفسها وهي ظاهرة ([screenRound]) ⇒ هذه تسكت [screenFresh] بعدها (لا فحصان معاً).
/// * الفحص مباشرٌ دائماً ([DeviceNet.direct]) ولشركة الجلسة المفتوحة صراحةً ([CompanyRoute.runOpen]) — كجولة الشاشة في «كل الشركات».
/// * البلاغ للخادم ليس كلّ جولة (الحاسبة تعمل ٢٤ ساعة): عند تغيّر حال جهاز، ولدقيقتين بعده كلّ جولة (المحرّك يحسم «انقطع» بثلاث
///   إخفاقاتٍ على مدى دقيقة و«عاد» بنجاحين)، وإلّا في «الجولة الكاملة» كلّ [fullEvery] جولات (٨٠ث — وحداثة «تطبيقك يقيس» عند
///   الخادم ٣ دقائق). الجهاز الطافي منذ دقيقتين يُفحص في الجولة الكاملة وحدها.
/// * لا عنوان خاصّ ردّ ⇒ الحاسبة لا تصل شبكة الأجهزة (أو هي كلّها مطفأة — والخادم لا يثق بدفعةٍ كهذه أصلاً): لا بلاغ، وجولةٌ كلّ
///   [offNetEvery] حتى يردّ أحدها.
/// * 403 (صلاحيّة) أو 409 (نسخةٌ أقدم من المسموح) ⇒ تتوقّف [lockedRetry] بدل أن تطرق كلّ ٢٠ ثانية.
/// * **الدقّة أوّلاً — لا تعمل إلّا والخادم يعدّ الحاسبة مصدراً مستقلّاً** ([capability]: `desk_source` في حال «تنبيهات أجهزتي»):
///   حاسبة المكتب قد لا تصل شبكةً فرعيّة يصلها هاتف الوكيل (أو العكس)؛ ولو عُدّت دفعتها كدفعة الهاتف (مصدرٌ واحد «تطبيقك») لقال
///   المحرّك «انقطع» عمّا لا تصله الحاسبة و«رجع» كلّما فتح الوكيل هاتفه — وهو ما اشتكى منه المالك ١١ نوفمبر مع نفق الشركة. خادمٌ لا
///   يعرف المصدر المستقلّ ⇒ لا فحص ولا بلاغ (يُسأل من جديد كلّ [capRetry]).
/// * ولا يُبلَّغ فشل جهازٍ لم تره هذه الحاسبة يعمل منذ فُتح البرنامج ([_seenUp]): ما لا تصله من مكانها «غير معروفٍ من هنا» لا «مفصول».
/// * «كل الشركات» (٢١ ديسمبر — المالك: «اي ميزه لها قابليه تنضاف بوضع الشركات الكل… ضيفوها وعمموها»): بعد جولة المفتوحة (كما كانت
///   حرفاً) جولةٌ لكلّ شركةٍ أخرى صالحة ([otherKeys]) بالقواعد نفسها — قدرتها من خادمها، وقائمتها وبلاغها موجَّهان لها
///   (companyRoutingAllow network-devices-list/network-probe-results)، و«لا تصل» و«مقفلة» لكلٍّ وحدها. الجهاز في شركتين يُفحص للأولى.
class DeskDeviceWatch {
  DeskDeviceWatch._();

  static const every = Duration(seconds: 20);
  static const offNetEvery = Duration(seconds: 60);
  static const settleFor = Duration(minutes: 2);
  static const screenFresh = Duration(seconds: 25);
  static const listTtl = Duration(minutes: 5);
  static const lockedRetry = Duration(minutes: 10);
  static const firstRoundAfter = Duration(seconds: 5);

  /// خادمٌ لا يعدّ الحاسبة مصدراً مستقلّاً بعد: يُسأل من جديد كلّ عشر دقائق؛ ومن يعدّها يُتحقَّق منه كلّ نصف ساعة.
  static const capRetry = Duration(minutes: 10);
  static const capRecheck = Duration(minutes: 30);

  /// كلّ كم جولةٍ جولةٌ كاملة (كلّ الأجهزة + بلاغ).
  static const fullEvery = 4;

  /// إخفاقاتٌ متتالية بعدها يُعدّ الجهاز طافياً منذ مدّة (يُفحص في الجولة الكاملة وحدها).
  static const deadAfterFails = 6;
  static const concurrency = 16;

  /// علامة الدفعة عند الخادم: الحاسبة بالخلفيّة.
  static const clientMark = 'desk';
  static const _kPref = 'devices.deskwatch.v1';

  static final ValueNotifier<DeskWatchState> state = ValueNotifier<DeskWatchState>(const DeskWatchState());

  // ── منافذ الاختبار ──
  @visibleForTesting
  static DateTime Function() now = DateTime.now;
  @visibleForTesting
  static Future<List<NetworkDevice>> Function() devices = _liveDevices;
  @visibleForTesting
  static Future<DeviceProbe> Function(NetworkDevice d) probe = NetworkDevicesApi.probeDevice;
  @visibleForTesting
  static Future<int> Function(List<DeskProbeRow> rows) post = _livePost;
  /// هل يعدّ الخادم دفعة الحاسبة مصدراً مستقلّاً؟ true نعم · false لا (خادمٌ أقدم، أو التنبيهات غير مفتوحةٍ للحساب) · null تعذّر السؤال.
  @visibleForTesting
  static Future<bool?> Function() capability = _liveCapability;

  /// «كل الشركات»: مفاتيح الشركات الأخرى التي تُراقَب أجهزتها أيضاً (الصالحة غير المفتوحة) — فارغٌ خارج الوضع.
  static Future<List<String>> Function() otherKeys = _liveOtherKeys;
  static Future<List<NetworkDevice>> Function(String key) devicesOf = _liveDevicesOf;
  static Future<int> Function(String key, List<DeskProbeRow> rows) postOf = _livePostOf;
  static Future<bool?> Function(String key) capabilityOf = _liveCapabilityOf;
  @visibleForTesting
  static Future<String?> Function() readPref = _liveReadPref;
  @visibleForTesting
  static Future<void> Function(String v) writePref = _liveWritePref;

  /// تحت `flutter test` لا تبدأ وحدها (اختبارات غلاف الحاسبة لا تنتظر طلباتٍ ولا مؤقّتاتٍ منها) — الاختبار يفتحها.
  @visibleForTesting
  static bool debugAutoStart = false;

  /// الاختبار يقود الجولات بنفسه ([tick]) بلا مؤقّتات.
  @visibleForTesting
  static bool debugTimers = true;

  @visibleForTesting
  static Future<void> debugLoadPref() => _loadPref();

  static Future<List<NetworkDevice>> _liveDevices() => CompanyRoute.runOpen(() => NetworkDevicesApi.list());
  static Future<int> _livePost(List<DeskProbeRow> rows) =>
      CompanyRoute.runOpen(() => NetworkDevicesApi.postProbeResults(rows, client: clientMark));
  static Future<List<String>> _liveOtherKeys() async {
    if (!MergedMode.active.value) return const [];
    final open = await MergedMode.openKey();
    return [for (final c in MergedMode.usable) if (c.key != open) c.key];
  }

  static Future<List<NetworkDevice>> _liveDevicesOf(String key) => CompanyRoute.run(key, () => NetworkDevicesApi.list());
  static Future<int> _livePostOf(String key, List<DeskProbeRow> rows) =>
      CompanyRoute.run(key, () => NetworkDevicesApi.postProbeResults(rows, client: clientMark));
  static Future<bool?> _liveCapabilityOf(String key) async {
    final st = await AgentAlertsApi.status(companyKey: key);
    return st == null ? null : (st.available && st.deskSource);
  }

  static Future<bool?> _liveCapability() async {
    final st = await CompanyRoute.runOpen(() => AgentAlertsApi.status());
    return st == null ? null : (st.available && st.deskSource);
  }

  static Future<String?> _liveReadPref() => const FlutterSecureStorage().read(key: _kPref);
  static Future<void> _liveWritePref(String v) => const FlutterSecureStorage().write(key: _kPref, value: v);

  static final Set<Object> _owners = Set<Object>.identity();
  static Timer? _timer;
  static Timer? _first;
  static bool _running = false;
  static bool _busy = false;
  static bool _prefLoaded = false;
  static bool _enabled = true;

  /// يتغيّر مع كلّ إيقافٍ كامل — جولةٌ بدأت قبله لا تبلغ بعده (جلسةٌ أخرى).
  static int _gen = 0;
  static int _round = 0;
  static List<NetworkDevice>? _list;
  static DateTime? _listAt;
  static DateTime? _screenAt;
  static DateTime? _changeAt;
  static DateTime? _lockedUntil;
  static DateTime? _lastTryAt;
  static int _postFails = 0;
  static final Map<int, int> _fails = {};
  static final Map<int, String> _reported = {};

  /// أجهزةٌ رأتها هذه الحاسبة تعمل منذ فُتح البرنامج — فشل غيرها لا يُبلَّغ (لا تصله من مكانها).
  static final Set<int> _seenUp = {};
  static bool? _capable;
  static DateTime? _capAt;
  static bool _listening = false;

  /// «كل الشركات»: مسار كلّ شركةٍ أخرى (مفتاحها ⇒ حالها كحال المفتوحة أعلاه)، وحال المفتوحة وحدها لـ«لا تصل» (الحال العامّة تجمعها).
  static final Map<String, _Lane> _lanes = {};
  static DeskWatchPhase? _openPhase;
  static DateTime? _openLastRound;

  @visibleForTesting
  static bool get debugRunning => _running;

  /// هذه الحاسبة مصدرٌ مستقلّ عند الخادم الآن (تعمل، ومفتاحها مشغَّل، والخادم يعدّها كذلك) ⇒ جولة قسم الأجهزة نفسها تُبلَّغ بعلامتها
  /// ([clientMark]): جهازٌ واحد مصدرٌ واحد — لا تُعدّ جولة حاسبة المكتب كجولة هاتف الوكيل عند البرج.
  static bool get deskSource => _running && _enabled && _capable == true;

  /// كـ[deskSource] لشركةٍ أخرى بـ«كل الشركات»: الحاسبة تراقب أجهزتها وخادمها يعدّها مصدراً مستقلّاً — لعلامة جولة الشاشة لها.
  static bool deskSourceFor(String key) => _running && _enabled && _lanes[key]?.capable == true;

  /// من غلاف الحاسبة عند تركيبه — باسمه (كـ[FiberWatch]: غلافٌ قديم يُنهى بعد أن يبدأ الجديد لا يوقفها عنه).
  static void start(Object owner) {
    if (!AppPlatform.isDesktop) return;
    if (AppPlatform.isUnderTest && !debugAutoStart) return;
    _owners.add(owner);
    if (_running) return;
    _running = true;
    _set(state.value.copyWith(supported: true, enabled: _enabled, phase: _enabled ? DeskWatchPhase.starting : DeskWatchPhase.off));
    if (!_listening) {
      _listening = true;
      DeviceEvents.changes.addListener(_onDevicesChanged);
    }
    if (!debugTimers) return;
    _timer = Timer.periodic(every, (_) => unawaited(tick()));
    _first = Timer(firstRoundAfter, () => unawaited(_loadPref().then((_) => tick())));
  }

  static void stop(Object owner) {
    if (!_owners.remove(owner) || _owners.isNotEmpty) return;
    halt();
  }

  /// إيقافٌ كامل: الخروج من الحساب أو تبديله ([SessionManager]) — لا تُفحص أجهزة الجلسة السابقة ولا يُبلَّغ عنها في التالية.
  static void halt() {
    _owners.clear();
    _timer?.cancel();
    _timer = null;
    _first?.cancel();
    _first = null;
    _running = false;
    _gen++;
    _round = 0;
    _list = null;
    _listAt = null;
    _screenAt = null;
    _changeAt = null;
    _lockedUntil = null;
    _lastTryAt = null;
    _postFails = 0;
    _fails.clear();
    _reported.clear();
    _seenUp.clear();
    _capable = null;
    _capAt = null;
    _lanes.clear();
    _openPhase = null;
    _openLastRound = null;
    if (_listening) {
      _listening = false;
      DeviceEvents.changes.removeListener(_onDevicesChanged);
    }
    _set(DeskWatchState(supported: state.value.supported, enabled: _enabled, phase: _enabled ? DeskWatchPhase.starting : DeskWatchPhase.off));
  }

  /// شاشة الأجهزة بدأت جولتها (تفحص وتبلغ بنفسها) — نسكت [screenFresh].
  static void screenRound() {
    if (_running) _screenAt = now();
  }

  static void _onDevicesChanged() {
    _listAt = null;
    for (final l in _lanes.values) {
      l.listAt = null;
    }
  }

  static Future<void> _loadPref() async {
    if (_prefLoaded) return;
    try {
      final v = await readPref();
      _enabled = v != '0';
    } catch (_) {
      _enabled = true;
    }
    _prefLoaded = true;
    if (_running) _set(state.value.copyWith(enabled: _enabled, phase: _enabled ? state.value.phase : DeskWatchPhase.off));
  }

  /// مفتاح «هذه الحاسبة تراقب» — يُحفظ على هذه الحاسبة وحدها.
  static Future<void> setEnabled(bool on) async {
    _enabled = on;
    _prefLoaded = true;
    try {
      await writePref(on ? '1' : '0');
    } catch (_) {/* يبقى لهذه الجلسة */}
    if (!on) {
      _fails.clear();
      _reported.clear();
      _changeAt = null;
      for (final l in _lanes.values) {
        l.fails.clear();
        l.reported.clear();
        l.changeAt = null;
      }
      _set(DeskWatchState(supported: state.value.supported, enabled: false, phase: DeskWatchPhase.off));
      return;
    }
    _set(state.value.copyWith(enabled: true, phase: DeskWatchPhase.starting));
    if (_running) unawaited(tick());
  }

  static void _set(DeskWatchState s) => state.value = s;

  static Future<List<NetworkDevice>?> _load(DateTime t) async {
    final at = _listAt;
    if (_list != null && at != null && t.difference(at) < listTtl) return _list;
    try {
      final l = await devices();
      _list = l;
      _listAt = t;
      // جهازٌ حُذف لا يبقى له عدّادٌ ولا حالٌ مبلَّغة
      final ids = {for (final d in l) d.id};
      _fails.removeWhere((id, _) => !ids.contains(id));
      _reported.removeWhere((id, _) => !ids.contains(id));
      _seenUp.removeWhere((id) => !ids.contains(id));
      return l;
    } catch (_) {
      return _list; // تعذّر الجلب الآن — نكمل بما نعرف، ونعيد في الجولة القادمة
    }
  }

  /// جولةٌ واحدة — المؤقّت يناديها كلّ [every]، والاختبار مباشرةً.
  @visibleForTesting
  static Future<void> tick() async {
    if (!_running || _busy || !_enabled) return;
    final t = now();
    if (Perms.isEmployee && !Perms.has('devices.view')) {
      if (state.value.phase != DeskWatchPhase.locked) _set(state.value.copyWith(phase: DeskWatchPhase.locked));
      return;
    }
    final scr = _screenAt;
    if (scr != null && t.difference(scr) < screenFresh) return;
    if (DeviceSweep.suspended) return;
    _busy = true;
    final gen = _gen;
    try {
      await _tickOpen(t, gen);
      if (gen != _gen || !_running || !_enabled) return;
      _openPhase = state.value.phase;
      _openLastRound = state.value.lastRoundAt;
      await _tickOthers(t, gen);
    } finally {
      _busy = false;
    }
  }

  /// جولة الشركة المفتوحة (الجلسة) — كما كانت حرفاً قبل «كل الشركات».
  static Future<void> _tickOpen(DateTime t, int gen) async {
    final lock = _lockedUntil;
    if (lock != null) {
      if (t.isBefore(lock)) return;
      _lockedUntil = null;
    }
    final offNet = (_openPhase ?? state.value.phase) == DeskWatchPhase.offNet;
    final lastRound = _openLastRound ?? state.value.lastRoundAt;
    if (offNet && lastRound != null && t.difference(lastRound) < offNetEvery) return;
    {
      // الخادم يعدّ الحاسبة مصدراً مستقلّاً؟ بلا ذلك لا فحص ولا بلاغ (الدقّة أوّلاً — راجع الوثيقة أعلاه)
      final capAt = _capAt;
      if (capAt == null || t.difference(capAt) >= (_capable == true ? capRecheck : capRetry)) {
        bool? c;
        try {
          c = await capability();
        } catch (_) {
          c = null;
        }
        if (gen != _gen || !_running || !_enabled) return;
        // تعذّر السؤال: من كان قادراً يبقى (انقطاعٌ عابر لا يوقف المراقبة)، ومن لم يُعرف بعد يُسأل عنه بعد دقيقة لا عشر
        if (c != null) _capable = c;
        _capAt = c == null && _capable != true ? t.subtract(capRetry - const Duration(minutes: 1)) : t;
      }
      if (_capable != true) {
        if (state.value.phase != DeskWatchPhase.starting) {
          _set(DeskWatchState(supported: state.value.supported, enabled: _enabled, phase: DeskWatchPhase.starting));
        }
        return;
      }
      final list = await _load(t);
      if (gen != _gen || !_running || !_enabled) return;
      if (list == null) return;
      if (list.isEmpty) {
        _set(state.value.copyWith(phase: DeskWatchPhase.noDevices, devices: 0, reached: 0, lastRoundAt: t));
        return;
      }
      _round++;
      final full = offNet || _round % fullEvery == 0 || _reported.isEmpty;
      final due = Queue<NetworkDevice>.of([
        for (final d in list)
          if (!DeviceSweep.busy(d.id) && (full || (_fails[d.id] ?? 0) < deadAfterFails)) d,
      ]);
      final rows = <DeskProbeRow>[];
      var privTried = 0;
      var privHit = 0;
      var hit = 0;
      Future<void> worker() async {
        while (due.isNotEmpty) {
          final d = due.removeFirst();
          DeviceProbe r;
          try {
            r = await DeviceNet.direct(() => probe(d));
          } catch (_) {
            continue; // فشل قراءة جهازٍ واحد لا يوقف الباقي
          }
          if (r.status != 'online' && r.status != 'offline') continue;
          final on = r.status == 'online';
          if (AgentNetPresence.isPrivate(d.ip)) {
            privTried++;
            if (on) privHit++;
          }
          if (on) hit++;
          rows.add((id: d.id, status: r.status, responseMs: on ? r.responseMs : null));
        }
      }

      final workers = due.length < concurrency ? due.length : concurrency;
      await Future.wait(List.generate(workers, (_) => worker()));
      if (gen != _gen || !_running || !_enabled) return;
      final t2 = now();
      if (privTried > 0) AgentNetPresence.report(attempted: privTried, reached: privHit);

      // لا عنوان خاصّ ردّ ممّا جُرّب ⇒ لا نرى شبكة الأجهزة من هنا: لا عدّ لإخفاق جهازٍ بعينه ولا بلاغ
      if (privTried > 0 && privHit == 0) {
        _changeAt = null;
        _set(state.value.copyWith(phase: DeskWatchPhase.offNet, devices: list.length, reached: hit, lastRoundAt: t2));
        return;
      }
      // (ما فشل وهي عمياء لم يُحسب على جهازٍ بعينه — العدّ يبدأ من هنا، والطافي قبلها يبقى بعدّه)
      for (final r in rows) {
        _fails[r.id] = r.status == 'online' ? 0 : (_fails[r.id] ?? 0) + 1;
        if (r.status == 'online') _seenUp.add(r.id);
      }
      // ما لم تره هذه الحاسبة يعمل «غير معروفٍ من هنا»: فشله لا يُبلَّغ
      rows.removeWhere((r) => r.status != 'online' && !_seenUp.contains(r.id));
      _set(state.value.copyWith(
          phase: rows.isEmpty && state.value.phase != DeskWatchPhase.watching ? state.value.phase : DeskWatchPhase.watching,
          devices: list.length,
          reached: hit,
          lastRoundAt: t2));
      if (rows.isEmpty || hit == 0) return;

      var changed = false;
      for (final r in rows) {
        if (_reported[r.id] != r.status) {
          changed = true;
          break;
        }
      }
      if (changed) _changeAt = t2;
      final ch = _changeAt;
      final settling = ch != null && t2.difference(ch) < settleFor;
      if (!(full || changed || settling)) return;
      // خادمٌ لا يردّ: لا نطرق كلّ جولة — دقيقةٌ بعد ثلاث إخفاقات، وخمسٌ بعد عشر
      final lastTry = _lastTryAt;
      if (_postFails >= 3 && lastTry != null) {
        final wait = _postFails >= 10 ? const Duration(minutes: 5) : const Duration(minutes: 1);
        if (t2.difference(lastTry) < wait) return;
      }
      _lastTryAt = t2;
      final code = await post(rows);
      if (gen != _gen || !_running) return;
      if (code >= 200 && code < 300) {
        _postFails = 0;
        for (final r in rows) {
          _reported[r.id] = r.status;
        }
        _set(state.value.copyWith(lastReportAt: now()));
      } else if (code == 403 || code == 409) {
        _postFails = 0;
        _lockedUntil = now().add(lockedRetry);
        _set(state.value.copyWith(phase: DeskWatchPhase.locked));
      } else {
        _postFails++;
      }
    }
  }

  /// «كل الشركات»: جولةٌ لكلّ شركةٍ أخرى صالحة بقواعد المفتوحة نفسها (القدرة، «لا تصل»، ما لم يُرَ يعمل، البلاغ عند التغيّر والجولة
  /// الكاملة، التمهّل بعد الإخفاق، 403/409 ⇒ مقفلةٌ وحدها). الحال العامّة تجمع: الأجهزة والردود، و«تراقب» إن راقبت أيّها.
  static Future<void> _tickOthers(DateTime t, int gen) async {
    List<String> keys;
    try {
      keys = await otherKeys();
    } catch (_) {
      keys = const [];
    }
    if (gen != _gen || !_running || !_enabled) return;
    _lanes.removeWhere((k, _) => !keys.contains(k));
    if (keys.isEmpty) return;
    // الجهاز في شركتين (صفحتان لمديرٍ واحد) يُفحص ويُبلَّغ للأولى وحدها
    final seen = <int>{for (final d in _list ?? const <NetworkDevice>[]) d.id};
    var devs = 0, hits = 0;
    var watching = false;
    DateTime? reportAt;
    for (final key in keys) {
      final l = _lanes[key] ??= _Lane();
      await _laneRound(key, l, t, gen, seen);
      if (gen != _gen || !_running || !_enabled) return;
      devs += l.devices;
      hits += l.reached;
      if (l.watching) watching = true;
      final ra = l.reportAt;
      if (ra != null && (reportAt == null || ra.isAfter(reportAt))) reportAt = ra;
    }
    final s = state.value;
    final openWatching = (_openPhase ?? s.phase) == DeskWatchPhase.watching;
    _set(DeskWatchState(
      supported: s.supported,
      enabled: s.enabled,
      phase: watching && !openWatching && s.phase != DeskWatchPhase.locked ? DeskWatchPhase.watching : s.phase,
      devices: (s.phase == DeskWatchPhase.starting || s.phase == DeskWatchPhase.locked ? 0 : s.devices) + devs,
      reached: (s.phase == DeskWatchPhase.starting || s.phase == DeskWatchPhase.locked ? 0 : s.reached) + hits,
      lastRoundAt: watching ? now() : s.lastRoundAt,
      lastReportAt: reportAt != null && (s.lastReportAt == null || reportAt.isAfter(s.lastReportAt!)) ? reportAt : s.lastReportAt,
    ));
  }

  static Future<void> _laneRound(String key, _Lane l, DateTime t, int gen, Set<int> seen) async {
    l.watching = false;
    final lock = l.lockedUntil;
    if (lock != null) {
      if (t.isBefore(lock)) return;
      l.lockedUntil = null;
    }
    final lr = l.lastRound;
    if (l.offNet && lr != null && t.difference(lr) < offNetEvery) {
      for (final d in l.list ?? const <NetworkDevice>[]) {
        seen.add(d.id);
      }
      return;
    }
    final capAt = l.capAt;
    if (capAt == null || t.difference(capAt) >= (l.capable == true ? capRecheck : capRetry)) {
      bool? c;
      try {
        c = await capabilityOf(key);
      } catch (_) {
        c = null;
      }
      if (gen != _gen || !_running || !_enabled) return;
      if (c != null) l.capable = c;
      l.capAt = c == null && l.capable != true ? t.subtract(capRetry - const Duration(minutes: 1)) : t;
    }
    if (l.capable != true) {
      l.devices = 0;
      l.reached = 0;
      return;
    }
    final at = l.listAt;
    if (l.list == null || at == null || t.difference(at) >= listTtl) {
      try {
        final got = await devicesOf(key);
        l.list = got;
        l.listAt = t;
        final ids = {for (final d in got) d.id};
        l.fails.removeWhere((id, _) => !ids.contains(id));
        l.reported.removeWhere((id, _) => !ids.contains(id));
        l.seenUp.removeWhere((id) => !ids.contains(id));
      } catch (_) {/* بما نعرف */}
      if (gen != _gen || !_running || !_enabled) return;
    }
    final list = [for (final d in l.list ?? const <NetworkDevice>[]) if (seen.add(d.id)) d];
    l.devices = list.length;
    if (list.isEmpty) {
      l.reached = 0;
      return;
    }
    l.round++;
    final full = l.offNet || l.round % fullEvery == 0 || l.reported.isEmpty;
    final due = Queue<NetworkDevice>.of([
      for (final d in list)
        if (!DeviceSweep.busy(d.id) && (full || (l.fails[d.id] ?? 0) < deadAfterFails)) d,
    ]);
    final rows = <DeskProbeRow>[];
    var privTried = 0, privHit = 0, hit = 0;
    Future<void> worker() async {
      while (due.isNotEmpty) {
        final d = due.removeFirst();
        DeviceProbe r;
        try {
          r = await DeviceNet.direct(() => probe(d));
        } catch (_) {
          continue;
        }
        if (r.status != 'online' && r.status != 'offline') continue;
        final on = r.status == 'online';
        if (AgentNetPresence.isPrivate(d.ip)) {
          privTried++;
          if (on) privHit++;
        }
        if (on) hit++;
        rows.add((id: d.id, status: r.status, responseMs: on ? r.responseMs : null));
      }
    }

    final workers = due.length < concurrency ? due.length : concurrency;
    await Future.wait(List.generate(workers, (_) => worker()));
    if (gen != _gen || !_running || !_enabled) return;
    final t2 = now();
    l.lastRound = t2;
    l.reached = hit;
    // شبكة هذه الشركة لا تُرى من هنا ⇒ لا عدّ ولا بلاغ لها (كالمفتوحة)
    if (privTried > 0 && privHit == 0) {
      l.offNet = true;
      l.changeAt = null;
      return;
    }
    l.offNet = false;
    for (final r in rows) {
      l.fails[r.id] = r.status == 'online' ? 0 : (l.fails[r.id] ?? 0) + 1;
      if (r.status == 'online') l.seenUp.add(r.id);
    }
    rows.removeWhere((r) => r.status != 'online' && !l.seenUp.contains(r.id));
    if (rows.isNotEmpty) l.watching = true;
    if (rows.isEmpty || hit == 0) return;
    var changed = false;
    for (final r in rows) {
      if (l.reported[r.id] != r.status) {
        changed = true;
        break;
      }
    }
    if (changed) l.changeAt = t2;
    final ch = l.changeAt;
    final settling = ch != null && t2.difference(ch) < settleFor;
    if (!(full || changed || settling)) return;
    final lastTry = l.lastTryAt;
    if (l.postFails >= 3 && lastTry != null) {
      final wait = l.postFails >= 10 ? const Duration(minutes: 5) : const Duration(minutes: 1);
      if (t2.difference(lastTry) < wait) return;
    }
    l.lastTryAt = t2;
    int code;
    try {
      code = await postOf(key, rows);
    } catch (_) {
      code = 0;
    }
    if (gen != _gen || !_running) return;
    if (code >= 200 && code < 300) {
      l.postFails = 0;
      for (final r in rows) {
        l.reported[r.id] = r.status;
      }
      l.reportAt = now();
    } else if (code == 403 || code == 409) {
      l.postFails = 0;
      l.lockedUntil = now().add(lockedRetry);
      l.watching = false;
    } else {
      l.postFails++;
    }
  }

  @visibleForTesting
  static void debugReset() {
    halt();
    now = DateTime.now;
    devices = _liveDevices;
    probe = NetworkDevicesApi.probeDevice;
    post = _livePost;
    capability = _liveCapability;
    otherKeys = _liveOtherKeys;
    devicesOf = _liveDevicesOf;
    postOf = _livePostOf;
    capabilityOf = _liveCapabilityOf;
    readPref = _liveReadPref;
    writePref = _liveWritePref;
    debugAutoStart = false;
    debugTimers = true;
    _prefLoaded = false;
    _enabled = true;
    state.value = const DeskWatchState();
  }
}

/// «كل الشركات»: حال مراقبة الحاسبة لشركةٍ أخرى — كحقول المفتوحة في [DeskDeviceWatch].
class _Lane {
  List<NetworkDevice>? list;
  DateTime? listAt;
  final Map<int, int> fails = {};
  final Map<int, String> reported = {};
  final Set<int> seenUp = {};
  bool? capable;
  DateTime? capAt;
  DateTime? lockedUntil;
  DateTime? lastTryAt;
  int postFails = 0;
  DateTime? changeAt;
  int round = 0;
  bool offNet = false;
  DateTime? lastRound;
  int devices = 0;
  int reached = 0;
  bool watching = false;
  DateTime? reportAt;
}
