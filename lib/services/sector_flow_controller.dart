import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/big_subscribers_api.dart';
import '../api/sector_flow_session.dart';
import '../api/subscribers_api.dart';
import '../models/subscriber.dart';
import 'devices_check.dart';
import 'sector_flow.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

enum FlowPhase { connecting, live, failed }

/// دليل «ماك الجلسة ⇒ المشترك» — من قائمة الحساب المخبّأة كـ«الفحص الشامل» (الحساب الكبير بلا قائمة كاملة ⇒ بلا مطابقة).
@immutable
class FlowDirectory {
  const FlowDirectory({required this.macUsers, required this.subs});
  static const empty = FlowDirectory(macUsers: {}, subs: {});

  /// ماكٌ مطبَّع (١٢ حرفاً) ⇒ اليوزر.
  final Map<String, String> macUsers;
  final Map<String, Subscriber> subs;

  static Future<FlowDirectory> load() async {
    final macs = <String, String>{};
    final subs = <String, Subscriber>{};
    try {
      List<Subscriber>? list;
      if (await BigSubscribersApi.probe().timeout(const Duration(seconds: 8)) <= 0) {
        list = await SubscribersApi.loadAllWithOnline().timeout(const Duration(seconds: 20));
      }
      for (final s in list ?? const <Subscriber>[]) {
        subs[s.username] = s;
        final m = DevicesCheck.normMac(s.lastMac);
        if (m != null) macs[m] = s.username;
      }
    } catch (_) {/* بلا مطابقة — الأسماء من السكتر والماك يبقى */}
    return FlowDirectory(macUsers: macs, subs: subs);
  }
}

/// حال متّصلٍ فُصل للتوّ: متى، وهل اختفى، ومتى رجع.
@immutable
class KickMark {
  const KickMark({required this.at, this.uptimeBefore, this.gone = false, this.backAfterSec});
  final DateTime at;
  final int? uptimeBefore;
  final bool gone;

  /// عاد بعد كم ثانية من الفصل (null = لم يعد بعد).
  final int? backAfterSec;

  bool get waiting => backAfterSec == null;
}

/// متحكّم «وضع التوزيع»: يفتح الجلسة، ينبض، يحسب الترافيك، يطابق المشتركين، ويقيس الاستجابة ببنغٍ متناوب حين لا يعطيها الجهاز.
///
/// لا نبضتان معاً (كلّ نبضةٍ تُجدول التالية بعد انتهائها)، وآخر لقطةٍ سليمة تبقى معروضةً حين تتعثّر قراءة ([stale]) — لا فراغ.
class SectorFlowController extends ChangeNotifier {
  SectorFlowController({
    required this.open,
    Future<FlowDirectory> Function()? loadDirectory,
    Future<Map<String, OnlineSessionInfo>?> Function()? loadOnline,
    DateTime Function()? clock,
  })  : _loadDirectory = loadDirectory ?? FlowDirectory.load,
        _loadOnline = loadOnline ?? SubscribersApi.loadOnline,
        _clock = clock ?? DateTime.now;

  final Future<SectorFlowSession> Function() open;
  final Future<FlowDirectory> Function() _loadDirectory;
  final Future<Map<String, OnlineSessionInfo>?> Function() _loadOnline;
  final DateTime Function() _clock;

  /// بنغٌ واحد لكلّ نبضة، وكلّ متّصلٍ يُعاد قياسه بعد هذه المدّة — السكتر يحمل المشتركين لا أداة القياس.
  static const pingEvery = Duration(seconds: 45);
  static const pingsPerPulse = 1;

  /// كم تبقى شارة «رجع بعد…» ظاهرةً بعد عودة المفصول.
  static const kickBadgeFor = Duration(seconds: 40);

  /// أقصى ما يُتابَع مفصولٌ لم يرجع (أُطفئ جهازه، أو لا يُعرف من مدّة اتّصاله أنّه ربط من جديد) — بعدها تُنسى المتابعة.
  static const kickWatchFor = Duration(minutes: 10);

  FlowPhase phase = FlowPhase.connecting;
  String? error;
  FlowSnapshot? snapshot;
  String? via;
  String kickReturnHint = '';
  bool canPing = false;

  /// آخر قراءةٍ تعثّرت واللقطة المعروضة أقدم منها.
  bool stale = false;

  /// يتقدّم مع كلّ محاولة قراءة (ناجحة أو متعثّرة) و[lastReadOk] نتيجتها — صفحة الجهاز تبلّغ بها «صحّة القراءة» كما تفعل اللوحة.
  int attempts = 0;
  bool lastReadOk = true;

  SectorFlowSession? _session;
  FlowDirectory _dir = FlowDirectory.empty;
  bool _dirAsked = false;
  final SectorFlowMeter _meter = SectorFlowMeter();
  final Map<String, ({int? ms, bool lost, DateTime at})> _lat = {};
  final Map<String, KickMark> _kicks = {};
  Timer? _timer;
  bool _disposed = false;
  bool _busy = false;
  int _fails = 0;
  int _pingCursor = 0;

  KickMark? kickOf(String mac) => _kicks[mac.toUpperCase()];

  /// المشترك المطابق لمتّصل (لفتح صفحته).
  Subscriber? subscriberOf(FlowPeer p) => p.user == null ? null : _dir.subs[p.user!];

  // ───────────── «IP الجلسة» (٢٩ نوفمبر) ─────────────
  // المالك: «نكدر نضمن ايبي النانو falback ip و ايبي الجلسه» ثمّ «سويها ويا زر افتح بالمتصفح». جلسة المشترك من قائمة المتّصلين كما
  // يقرؤها الخادم الآن ([refreshSessions] حين تُفتح ورقة متّصل، وكلّ نصف دقيقة وهي مفتوحة) — لا من دليل فتح الوضع: بعد فصلٍ أو
  // إعادة اتّصال يتغيّر عنوانها، ولا يُعرض عنوانٌ قديم ولو لحظة.

  /// بعدها لا تُعرض قراءة متّصلين قديمة حين تتعثّر الجديدة.
  static const sessionStaleAfter = Duration(seconds: 90);

  /// وورقة متّصلٍ مفتوحة: تُعاد قراءة المتّصلين كلّ هذه المدّة (مع النبض).
  static const sessionEvery = Duration(seconds: 30);

  int _sessWatch = 0;

  /// ورقة متّصلٍ فُتحت ([on]) أو أُغلقت: وهي مفتوحة تُقرأ الجلسات فوراً ثمّ مع النبض كلّ [sessionEvery] — بلا مؤقّتٍ ثانٍ، فإغلاق
  /// الوضع يوقفها مع النبض.
  void watchSessions(bool on) {
    if (on) {
      _sessWatch++;
      unawaited(refreshSessions());
    } else if (_sessWatch > 0) {
      _sessWatch--;
    }
  }

  Map<String, String?>? _sessIps;
  DateTime? _sessAt;
  bool _sessFailed = false;
  bool _sessBusy = false;

  /// يقرأ المتّصلين من جديد إن كانت آخر قراءةٍ أقدم من [maxAge] (لا طلبان معاً). تعذّرٌ ⇒ «تعذّرت قراءة الجلسة» حتى قراءةٍ ناجحة.
  Future<void> refreshSessions({Duration maxAge = const Duration(seconds: 20)}) async {
    final at = _sessAt;
    if (_disposed || _sessBusy || (at != null && _clock().difference(at) < maxAge)) return;
    _sessBusy = true;
    Map<String, OnlineSessionInfo>? m;
    try {
      m = await _loadOnline();
    } catch (_) {
      m = null;
    }
    _sessBusy = false;
    if (_disposed) return;
    if (m == null) {
      // تعذّرت القراءة: آخر قراءةٍ ناجحة تبقى ما دامت حديثة، وبعدها «تعذّرت» لا عنوانٌ قديم
      final last = _sessAt;
      if (last == null || _clock().difference(last) > sessionStaleAfter) {
        _sessIps = null;
        _sessFailed = true;
      }
    } else {
      _sessIps = {for (final e in m.entries) e.key.toLowerCase(): _ipv4(e.value.ip)};
      _sessAt = _clock();
      _sessFailed = false;
    }
    notifyListeners();
  }

  /// «IP الجلسة» لمتّصل: [ip] null و[pending] = لم تُقرأ بعد · [failed] = تعذّرت القراءة · وإلّا null = لا جلسة (غير مطابق، أو
  /// مشتركه غير متّصل بالساس).
  ({String? ip, bool pending, bool failed}) sessionIpOf(FlowPeer p) {
    final sub = subscriberOf(p);
    if (sub == null) return (ip: null, pending: false, failed: false);
    final m = _sessIps;
    if (m != null) return (ip: m[sub.username.toLowerCase()], pending: false, failed: false);
    return (ip: null, pending: !_sessFailed, failed: _sessFailed);
  }

  static final _ipv4Shape = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');
  static String? _ipv4(String? v) {
    final s = (v ?? '').trim();
    return _ipv4Shape.hasMatch(s) && s != '0.0.0.0' ? s : null;
  }

  void start() {
    if (_disposed) return;
    _ensureDirectory();
    _tick();
  }

  void _ensureDirectory() {
    if (_dirAsked) return;
    _dirAsked = true;
    _loadDirectory().then((d) {
      if (_disposed) return;
      _dir = d;
      final s = snapshot;
      if (s != null) {
        snapshot = _enrich(s);
        notifyListeners();
      }
    }, onError: (_) {});
  }

  Future<void> _tick() async {
    if (_disposed) return;
    await pulse();
    if (_disposed || phase == FlowPhase.failed) return;
    if (_sessWatch > 0) unawaited(refreshSessions(maxAge: sessionEvery));
    _timer = Timer(_session?.cadence ?? const Duration(seconds: 3), _tick);
  }

  /// إعادة المحاولة بعد فشل — تبدأ من جديد.
  void retry() {
    if (_disposed) return;
    _timer?.cancel();
    _fails = 0;
    phase = snapshot == null ? FlowPhase.connecting : FlowPhase.live;
    error = null;
    notifyListeners();
    _tick();
  }

  /// نبضةٌ واحدة: فتحٌ إن لزم، قراءة، حساب، مطابقة، ثمّ بنغٌ متناوب. مكشوفةٌ للاختبار.
  Future<void> pulse() async {
    if (_disposed || _busy) return;
    _busy = true;
    try {
      await _serial(_pulseBody);
    } finally {
      _busy = false;
    }
  }

  /// أمرٌ واحد على الاتّصال في كلّ لحظة: النبضة والفصل يتتابعان ولا يتداخلان (قناة RouterOS تجيب أمراً بعد أمر).
  Future<void> _chain = Future<void>.value();
  Future<T> _serial<T>(Future<T> Function() fn) {
    final prev = _chain;
    final done = Completer<void>();
    _chain = done.future;
    return prev.then((_) => fn()).whenComplete(done.complete);
  }

  Future<void> _pulseBody() async {
    {
      if (_session == null) {
        try {
          final s = await open();
          if (_disposed) {
            await s.close();
            return;
          }
          _session = s;
          via = s.via;
          canPing = s.canPing;
          kickReturnHint = s.kickReturnHint;
          _meter.reset();
        } catch (e) {
          _fail(e, fatal: true);
          return;
        }
      }
      List<FlowRead> reads;
      try {
        reads = await _session!.read();
      } catch (e) {
        _fails += 1;
        // قراءتان متتاليتان تعثّرتا ⇒ الجلسة تُعاد فتحها بالنبضة التالية؛ أربع ⇒ نتوقّف ونقول. والتوقّف يغلق الاتّصال: لا جلسة
        // معلّقة على السكتر خلف شاشة «تعذّر».
        final fatal = _fails >= 4 || snapshot == null;
        if (_fails >= 2 || fatal) await _closeSession();
        _fail(e, fatal: fatal);
        return;
      }
      if (_disposed) return;
      _fails = 0;
      attempts += 1;
      lastReadOk = true;
      final now = _clock();
      final snap = _meter.apply(reads, now);
      _trackKicks(snap, now);
      snapshot = _enrich(snap);
      phase = FlowPhase.live;
      stale = false;
      error = null;
      notifyListeners();
      await _pingSome();
    }
  }

  void _fail(Object e, {required bool fatal}) {
    if (_disposed) return;
    attempts += 1;
    lastReadOk = false;
    error = e is FlowException ? e.message : _plain(e);
    stale = snapshot != null;
    if (fatal) phase = FlowPhase.failed;
    notifyListeners();
  }

  static String _plain(Object e) {
    final s = e.toString();
    final t = s.replaceFirst(RegExp(r'^(Exception|MikrotikException|MikrotikBinaryException):\s*'), '');
    return t.length > 160 ? '${t.substring(0, 160)}…' : t;
  }

  /// مطابقة متّصلي السكتر بمشتركيهم. «الماك المشابه» تقريبٌ (جهازٌ بوضع الراوتر يأخذ لجلسته ماكاً بعد ماكه بقليل) — وأجهزة
  /// الدفعة الواحدة ماكاتها متتالية، فلا يُعطى مشتركٌ لمتّصلٍ بالتشابه وهو مطابقٌ تماماً لمتّصلٍ آخر، ولا لمتّصلَين معاً:
  /// اسمٌ خطأ فوق زرّ «فصل» أسوأ من ماكٍ بلا اسم.
  @visibleForTesting
  static Map<String, ({String user, bool approx})> matchPeers(Iterable<String> macs, Map<String, String> macUsers) {
    final hits = <String, ({String user, bool approx})>{};
    for (final m in macs) {
      final w = DevicesCheck.matchMac(m, macUsers);
      if (w != null) hits[m] = w;
    }
    final exact = {for (final h in hits.values) if (!h.approx) h.user};
    final approxCount = <String, int>{};
    for (final h in hits.values) {
      if (h.approx) approxCount[h.user] = (approxCount[h.user] ?? 0) + 1;
    }
    hits.removeWhere((_, h) => h.approx && (exact.contains(h.user) || (approxCount[h.user] ?? 0) > 1));
    return hits;
  }

  FlowSnapshot _enrich(FlowSnapshot s) {
    final out = <FlowPeer>[];
    final matched = matchPeers(s.peers.map((p) => p.mac), _dir.macUsers);
    for (final p in s.peers) {
      final who = matched[p.mac];
      final sub = who == null ? null : _dir.subs[who.user];
      final full = sub?.fullName.trim() ?? '';
      final lat = _lat[p.mac];
      out.add(FlowPeer(
        read: p.read,
        downBps: p.downBps,
        upBps: p.upBps,
        share: p.share,
        latencyMs: p.read.latencyMs ?? lat?.ms,
        latencyLost: p.read.latencyMs == null && (lat?.lost ?? false),
        user: who?.user,
        userApprox: who?.approx ?? false,
        // «العربي ومن ثم اليوزر»: الاسم العربيّ عنواناً حين يوجد
        displayName: full.isNotEmpty ? full : who?.user,
      ));
    }
    return FlowSnapshot(peers: out, at: s.at, ratesReady: s.ratesReady);
  }

  /// عنوانٌ يُبنغ له متّصل: ما رآه السكتر، وإلّا عنوان جلسة مشتركه المطابق.
  String? _ipOf(FlowPeer p) {
    final a = p.read.ip;
    if (a != null && a.isNotEmpty) return a;
    final sub = subscriberOf(p);
    final b = sub?.ipAddress?.trim() ?? '';
    return RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(b) ? b : null;
  }

  Future<void> _pingSome() async {
    final s = _session;
    final snap = snapshot;
    if (s == null || snap == null || !s.canPing || snap.peers.isEmpty) return;
    final now = _clock();
    // من يعطي جهازه الاستجابة لا يُبنغ؛ والباقون بالتناوب، الأقدم قياساً أوّلاً
    final todo = <FlowPeer>[];
    final n = snap.peers.length;
    for (var k = 0; k < n && todo.length < pingsPerPulse; k++) {
      final p = snap.peers[(_pingCursor + k) % n];
      if (p.read.latencyMs != null || _ipOf(p) == null) continue;
      final last = _lat[p.mac];
      if (last != null && now.difference(last.at) < pingEvery) continue;
      todo.add(p);
      _pingCursor = (_pingCursor + k + 1) % n;
    }
    if (todo.isEmpty) return;
    var changed = false;
    for (final p in todo) {
      final r = await s.ping(_ipOf(p)!);
      if (_disposed) return;
      if (r == null) continue;
      _lat[p.mac] = (ms: r.avgMs, lost: r.lost, at: _clock());
      changed = true;
    }
    if (changed && snapshot != null) {
      snapshot = _enrich(snapshot!);
      notifyListeners();
    }
  }

  void _trackKicks(FlowSnapshot s, DateTime now) {
    if (_kicks.isEmpty) return;
    final by = {for (final p in s.peers) p.mac: p};
    for (final mac in _kicks.keys.toList()) {
      final k = _kicks[mac]!;
      final p = by[mac];
      if (!k.waiting) {
        if (now.difference(k.at).inSeconds - (k.backAfterSec ?? 0) > kickBadgeFor.inSeconds) _kicks.remove(mac);
        continue;
      }
      if (now.difference(k.at) > kickWatchFor) {
        _kicks.remove(mac);
        continue;
      }
      if (p == null) {
        if (!k.gone) _kicks[mac] = KickMark(at: k.at, uptimeBefore: k.uptimeBefore, gone: true);
        continue;
      }
      final up = p.read.uptimeSec;
      final since = now.difference(k.at).inSeconds;
      // عاد: كان غائباً وظهر، أو مدّة اتّصاله أقصر ممّا كانت (ربطٌ جديد)، أو أقصر من الوقت منذ الفصل
      final reconnected = k.gone || (up != null && k.uptimeBefore != null && up < k.uptimeBefore!) || (up != null && up <= since + 2);
      if (reconnected) {
        final back = up != null && up <= since ? since - up : since;
        _kicks[mac] = KickMark(at: k.at, uptimeBefore: k.uptimeBefore, gone: true, backAfterSec: back < 0 ? 0 : back);
      }
    }
  }

  /// فصل متّصل. النتيجة للعرض؛ وعند النجاح تُتابَع عودته في اللقطات التالية ([kickOf]).
  Future<KickResult> kick(FlowPeer p) async {
    final noLink = KickResult.fail(tl('الاتّصال بالسكتر غير قائم الآن — انتظر التحديث ثمّ أعد المحاولة'));
    if (_session == null || _disposed) return noLink;
    int? uptimeBefore = p.read.uptimeSec;
    final r = await _serial(() async {
      // بعد انتهاء ما كان جارياً على الاتّصال: الجلسة واللقطة كما هما **الآن** لا كما كانتا لحظة فتح الورقة.
      final s = _session;
      if (s == null || _disposed) return noLink;
      // الهويّة بالماك الذي أكّده المستخدم، والصفّ من آخر لقطة: معرّف صفّ مايكروتك يتبدّل مع كلّ ربطٍ جديد، ومتّصلٌ غادر الجدول
      // لا يُرسل له أمر (يوبيكويتي يقبل فصل ماكٍ غائب بلا خطأ فنقول «تمّ» ولم يحدث شيء).
      final snap = snapshot;
      var read = p.read;
      if (snap != null) {
        final cur = snap.peers.where((x) => x.mac == p.mac).firstOrNull;
        if (cur == null) return KickResult.fail(tl('المتّصل لم يعد في جدول السكتر'));
        read = cur.read;
        uptimeBefore = cur.read.uptimeSec;
      }
      return s.kick(read);
    });
    if (r.ok && !_disposed) {
      _kicks[p.mac] = KickMark(at: _clock(), uptimeBefore: uptimeBefore);
      _lat.remove(p.mac);
      notifyListeners();
    }
    return r;
  }

  Future<void> _closeSession() async {
    final s = _session;
    _session = null;
    if (s != null) {
      try {
        await s.close();
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _closeSession();
    super.dispose();
  }
}
