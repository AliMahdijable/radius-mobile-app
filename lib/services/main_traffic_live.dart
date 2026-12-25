import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/main_traffic_api.dart';
import '../api/mikrotik_api.dart';
import '../api/mikrotik_binary_api.dart';
import '../api/network_devices_api.dart';
import '../api/routeros_channel.dart';
import '../core/net/device_net.dart';
import 'vpn_now.dart';

/// عيّنةٌ لحظيّة من منفذ خطّ المزوّد: بت/ث كما يحسبها الراوتر نفسه لآخر ثانية (`monitor-traffic`).
@immutable
class MtLiveSample {
  const MtLiveSample({required this.atMs, required this.rx, required this.tx});
  final int atMs;
  final int rx;
  final int tx;
}

/// idle: لا ناظر · connecting: يفتح القناة · live: تصل · unreachable: الهاتف لا يصل السيرفر (يُعاد) ·
/// denied: السيرفر رفض بيانات الدخول (لا إعادة حتى تتبدّل) · unsupported: لا API ولا ويب (SSH/SNMP وحدهما).
enum MtLivePhase { idle, connecting, live, unreachable, denied, unsupported }

@immutable
class MtLiveState {
  const MtLiveState({this.phase = MtLivePhase.idle, this.samples = const [], this.viaVpn = false, this.canVpn = false});
  final MtLivePhase phase;

  /// آخر [MainTrafficLive.window] من العيّنات (الأقدم أوّلاً)
  final List<MtLiveSample> samples;

  /// القناة الحاليّة تمرّ عبر ممرّ الـVPN
  final bool viaVpn;

  /// الهاتف لا يصل السيرفر، ولصفحته طريق VPN ووضعه مطفأ ⇒ البطاقة تعرض «اقرأ عبر VPN»
  final bool canVpn;

  MtLiveSample? get last => samples.isEmpty ? null : samples.last;

  /// القراءة تصل الآن: آخر عيّنةٍ ضمن [MainTrafficLive.staleAfter] (قناةٌ علقت لا تُعرض «مباشر»). وإعادة فتحٍ خاطفة (connecting — عاد
  /// التطبيق من الخلفيّة، تبدّل الطريق) لا تُسقطها ما دامت العيّنة طازجة: البطاقة لا تتقلّب بين اللحظيّ ومعدّل الدقيقة لثانية.
  bool liveAt(int nowMs) =>
      (phase == MtLivePhase.live || phase == MtLivePhase.connecting) &&
      samples.isNotEmpty &&
      nowMs - samples.last.atMs <= MainTrafficLive.staleAfter.inMilliseconds;
}

/// «حركة المرور» — القراءة اللحظيّة (٢٥ ديسمبر — المالك: «كارت الترفك ليس لحظي قراءاته وتتاخر كلش… اريد مراقبه لحظيه ان كان ع
/// البرج نفسه وحتى ان كان خارج برج ع vpn هم اريد قراءات سريعه» + «والكراف مينرسم اصلا فقط نقطه ثابته»).
///
/// بلاغ السيرفر لخادمنا يبقى كلّ دقيقة (رسمة اليوم والأعلى والأدنى والتطبيق مغلق). وهنا، والبطاقة ظاهرة: قناةٌ **واحدة تبقى مفتوحة**
/// إلى السيرفر الرئيسيّ (API ثمّ الويب — طريق «الأجهزة» نفسه، فتمرّ بممرّ الـVPN حين «وضع VPN» شغّال) و`monitor-traffic` كلّ ثانية:
/// المعدّل يحسبه الراوتر نفسه، فلا فرق عدّادين بساعة الهاتف ولا طباعة منافذ مركّز PPPoE كلّها. لا رقم مخترع: ما لم يصل لا يُعرض.
///
/// الناظرون ([attach]/[detach]) يعدّون أنفسهم؛ بلا ناظرٍ ظاهر تُترك القناة ثمّ تُغلق بعد [idleClose]، وبلا ناظرٍ أصلاً تُغلق فوراً.
abstract final class MainTrafficLive {
  static final ValueNotifier<MtLiveState> state = ValueNotifier<MtLiveState>(const MtLiveState());

  @visibleForTesting
  static Future<RouterOsChannel> Function({required String ip, String? protocol, int? apiPort, required Map<String, dynamic> creds})
      openChannel = _openDefault;
  @visibleForTesting
  static Future<Map<String, dynamic>> Function(int id) credsOf = _credsDefault;
  @visibleForTesting
  static bool Function(String ip) pipedNow = _pipedDefault;

  /// هل يُعرض «اقرأ عبر VPN»؟ (الوضع مطفأ، ولأجهزة الصفحة طريق)
  static Future<bool> Function() vpnOffer = _vpnOfferDefault;

  /// ضغطة «اقرأ عبر VPN»: تشغّل «وضع VPN» (هو نفسه زرّ الدرع بالأجهزة والمشتركين) — وتبدّله يعيد فتح القناة عبر الممرّ ([restart]).
  static Future<void> Function() enterVpn = _enterVpnDefault;
  @visibleForTesting
  static int Function() nowMs = _nowDefault;

  /// بين نبضتين: مباشرةً، وعبر الممرّ (ألطف على النفق المشترك مع بقيّة الفحوص)
  static Duration pulseEvery = const Duration(seconds: 1);
  static Duration pulseEveryVpn = const Duration(seconds: 2);

  /// بعدها بلا عيّنة ⇒ لا «مباشر»
  static Duration staleAfter = const Duration(seconds: 6);

  /// نافذة الرسمة الحيّة
  static Duration window = const Duration(minutes: 2);

  /// لا ناظر ظاهر (تبويبٌ آخر، صفحةٌ فوقها، التطبيق بالخلفيّة) هذه المدّة ⇒ تُغلق القناة
  static Duration idleClose = const Duration(seconds: 10);
  static List<Duration> retrySteps = const [Duration(seconds: 3), Duration(seconds: 6), Duration(seconds: 12), Duration(seconds: 30)];

  static Future<RouterOsChannel> _openDefault({required String ip, String? protocol, int? apiPort, required Map<String, dynamic> creds}) =>
      MikrotikApi.openChannelFor(ip: ip, protocol: protocol, apiPort: apiPort, creds: creds, timeout: const Duration(seconds: 5));
  static Future<Map<String, dynamic>> _credsDefault(int id) => NetworkDevicesApi.getCredentials(id);
  static bool _pipedDefault(String ip) => DeviceNet.viaPipe(ip);
  static int _nowDefault() => DateTime.now().millisecondsSinceEpoch;
  static Future<bool> _vpnOfferDefault() async {
    if (VpnNow.isOn) return false;
    final r = await VpnNow.route();
    return r?.linked == true && VpnNow.devicesOk;
  }

  static Future<void> _enterVpnDefault() => VpnNow.enterMode();

  static bool _always() => true;

  static final Map<Object, bool Function()> _owners = <Object, bool Function()>{};
  static ({int deviceId, String ip, String? protocol, int? apiPort, String iface})? _target;
  static RouterOsChannel? _ch;
  static Timer? _timer;
  static int _gen = 0;
  static int _fails = 0;

  /// عيّناتٌ وصلت على القناة الحاليّة، وهل جُرّبت إعادة الفتح الفوريّة بعد انقطاعها
  static int _pulses = 0;
  static bool _reopened = false;
  static bool _busy = false;
  static int? _hiddenAtMs;
  static bool _modeHooked = false;
  static List<MtLiveSample> _samples = const [];
  static bool _vpn = false;
  static bool _canVpn = false;

  /// ناظرٌ يريد القراءة اللحظيّة لهذا المنفذ. [visible]: هل يراه أحدٌ الآن (تبويبه ظاهر، لا صفحة فوقه، التطبيق أمام المستخدم).
  /// لا يبلّغ المستمعين بالنداء نفسه (يُنادى من initState) — الحال تتبدّل من المؤقّت.
  static void attach(Object owner, {required MtServerCandidate device, required String iface, bool Function()? visible}) {
    _owners[owner] = visible ?? _always;
    if (!_modeHooked) {
      _modeHooked = true;
      VpnNow.mode.addListener(restart);
    }
    final t = (deviceId: device.id, ip: device.ip, protocol: device.protocol, apiPort: device.apiPort, iface: iface);
    if (_target != t) {
      _target = t;
      _begin(clear: true);
    } else if (_timer == null && !_busy) {
      _begin(clear: false);
    }
  }

  static void detach(Object owner) {
    if (_owners.remove(owner) == null || _owners.isNotEmpty) return;
    _gen += 1;
    _timer?.cancel();
    _timer = null;
    unawaited(_closeCh());
    _samples = const [];
    // بعد انتهاء ما يجري (قد نكون داخل dispose والشجرة مقفلة)
    scheduleMicrotask(() {
      if (_owners.isEmpty) _emit(MtLivePhase.idle);
    });
  }

  /// من جديد على الطريق الحاليّ: تبدّل «وضع VPN»، أو ضغطة «أعد المحاولة».
  static void restart() {
    if (_owners.isEmpty || _target == null) return;
    _begin(clear: false);
  }

  /// تبدّلت الشركة أو انتهت الجلسة.
  static void reset() {
    _owners.clear();
    _target = null;
    _gen += 1;
    _timer?.cancel();
    _timer = null;
    unawaited(_closeCh());
    _samples = const [];
    _fails = 0;
    _pulses = 0;
    _reopened = false;
    _vpn = false;
    _canVpn = false;
    _hiddenAtMs = null;
    state.value = const MtLiveState();
  }

  @visibleForTesting
  static void debugReset() {
    reset();
    openChannel = _openDefault;
    credsOf = _credsDefault;
    pipedNow = _pipedDefault;
    vpnOffer = _vpnOfferDefault;
    enterVpn = _enterVpnDefault;
    nowMs = _nowDefault;
    pulseEvery = const Duration(seconds: 1);
    pulseEveryVpn = const Duration(seconds: 2);
    staleAfter = const Duration(seconds: 6);
    window = const Duration(minutes: 2);
    idleClose = const Duration(seconds: 10);
    retrySteps = const [Duration(seconds: 3), Duration(seconds: 6), Duration(seconds: 12), Duration(seconds: 30)];
  }

  static void _begin({required bool clear}) {
    _gen += 1;
    _fails = 0;
    _pulses = 0;
    _reopened = false;
    _hiddenAtMs = null;
    if (clear) _samples = const [];
    unawaited(_closeCh());
    _kick(_gen, Duration.zero);
  }

  static void _kick(int g, Duration after) {
    _timer?.cancel();
    _timer = Timer(after, () => unawaited(_step(g)));
  }

  static void _emit(MtLivePhase phase) {
    state.value = MtLiveState(phase: phase, samples: _samples, viaVpn: _vpn, canVpn: _canVpn);
  }

  static Future<void> _closeCh() async {
    final ch = _ch;
    _ch = null;
    if (ch != null) await _quiet(ch);
  }

  static Future<void> _quiet(RouterOsChannel ch) async {
    try {
      await ch.close();
    } catch (_) {}
  }

  static Future<void> _refreshOffer(int g) async {
    try {
      final v = await vpnOffer();
      if (g != _gen || v == _canVpn) return;
      _canVpn = v;
      _emit(state.value.phase);
    } catch (_) {}
  }

  static Future<void> _step(int g) async {
    _timer = null;
    if (g != _gen || _busy) return;
    final t = _target;
    if (t == null || _owners.isEmpty) return;
    final now = nowMs();
    if (!_owners.values.any((v) => v())) {
      // لا أحد يرى البطاقة: لا نبضات، والقناة تُغلق بعد قليل (جلسة API لا تبقى على السيرفر بلا ناظر)
      _hiddenAtMs ??= now;
      if (_ch != null && now - _hiddenAtMs! >= idleClose.inMilliseconds) {
        await _closeCh();
        if (g != _gen) return;
        _emit(MtLivePhase.idle);
      }
      _kick(g, const Duration(seconds: 1));
      return;
    }
    _hiddenAtMs = null;
    _busy = true;
    // خطوةٌ طالت (قناةٌ علقت، فتحٌ بطيء): تُعاد البطاقة مرّةً لتسقط «مباشر» عن رقمٍ قديم — لا تنتظر نهاية المهلة
    final watchdog = Timer(staleAfter + const Duration(milliseconds: 300), () {
      if (g == _gen && _owners.isNotEmpty) _emit(state.value.phase);
    });
    try {
      if (_ch == null) {
        if (t.protocol == 'snmp') {
          _emit(MtLivePhase.unsupported);
          return;
        }
        if (state.value.phase != MtLivePhase.unreachable) _emit(MtLivePhase.connecting);
        final creds = await credsOf(t.deviceId);
        final ch = await openChannel(ip: t.ip, protocol: t.protocol, apiPort: t.apiPort, creds: creds);
        if (g != _gen) {
          await _quiet(ch);
          return;
        }
        if (ch.via == 'SSH') {
          // `monitor-traffic` لا يُترجَم سكربتاً عبر SSH
          await _quiet(ch);
          _emit(MtLivePhase.unsupported);
          return;
        }
        _ch = ch;
        _pulses = 0;
        _vpn = pipedNow(t.ip);
      }
      final rows = await _ch!.query(['/interface/monitor-traffic', '=interface=${t.iface}', '=once=']);
      if (g != _gen) return;
      final r = rows.isEmpty ? const <String, String>{} : rows.first;
      final rx = int.tryParse((r['rx-bits-per-second'] ?? '').trim());
      final tx = int.tryParse((r['tx-bits-per-second'] ?? '').trim());
      if (rx == null || tx == null || rx < 0 || tx < 0) throw const FormatException('monitor-traffic without rates');
      _fails = 0;
      _pulses += 1;
      _reopened = false;
      _canVpn = false;
      final at = nowMs();
      final from = at - window.inMilliseconds - 5000;
      _samples = List<MtLiveSample>.unmodifiable([
        for (final s in _samples)
          if (s.atMs >= from) s,
        MtLiveSample(atMs: at, rx: rx, tx: tx),
      ]);
      _emit(MtLivePhase.live);
      _kick(g, _vpn ? pulseEveryVpn : pulseEvery);
    } catch (e) {
      if (g != _gen) return;
      final wasReading = _ch != null && _pulses > 0;
      await _closeCh();
      if (g != _gen) return;
      if (e is MikrotikBinaryException && e.code == 'auth') {
        // بيانات دخولٍ مرفوضة لا تُعاد (لا محاولاتٌ خاطئة تتراكم على السيرفر)
        _emit(MtLivePhase.denied);
        return;
      }
      if (wasReading && !_reopened) {
        // قناةٌ كانت تقرأ ثمّ انقطعت (عاد التطبيق من الخلفيّة، تبدّلت الشبكة، أعاد السيرفر خدمته): فتحٌ فوريّ واحد قبل أن يُقال «لا يصل»
        _reopened = true;
        _emit(MtLivePhase.connecting);
        _kick(g, Duration.zero);
        return;
      }
      _fails += 1;
      _emit(MtLivePhase.unreachable);
      unawaited(_refreshOffer(g));
      _kick(g, retrySteps[(_fails - 1).clamp(0, retrySteps.length - 1)]);
    } finally {
      watchdog.cancel();
      _busy = false;
      // تبدّل الهدف أو الطريق أثناء الخطوة: الجيل الجديد وجدنا مشغولين فانتظر — يبدأ الآن
      if (g != _gen && _timer == null && _owners.isNotEmpty && _target != null) _kick(_gen, Duration.zero);
    }
  }
}
