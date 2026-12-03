import 'package:flutter/foundation.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «وضع التوزيع» للسكتر (٢٩ نوفمبر — المالك: «روئية اوسع للسكتر وضع ثاني غير الوضع الافتراضي يشوف منه الوكيل السكتر كنقطة توزيع
/// والمتصلين كيف يمر الترفك عدهم ومعدل الاستجابه والاشاره وال ccq»).
///
/// هذا الملفّ المنطق النقيّ وحده: قراءة متّصلٍ كما يعطيها الجهاز ([FlowRead])، وعدّادٌ يحوّل البايتات التراكميّة لترافيكٍ
/// لحظيّ ([SectorFlowMeter])، ولقطةٌ مرتّبة ([FlowSnapshot]). كلّ ما فيه مُعايَرٌ على أجهزةٍ حقيقيّة عبر غرف الـVPN (٢٩ نوفمبر):
///   • مايكروتك (BaseBox 5 · RouterOS 6.49.19): `bytes` في جدول التسجيل = «tx,rx» تراكميّ بـ٦٤ بت؛ فرق قراءتين بينهما ٣ ث
///     طابق `monitor-traffic` للواجهة. tx = من السكتر للمتّصل = تحميل المشترك.
///   • يوبيكويتي M (airOS 6.1.7 و6.3.26) وAC (8.7.22 و8.7.25): `wstalist` ⇒ `stats.tx_bytes/rx_bytes` و`tx_latency` (مللي ثانية)
///     لكلّ محطّة؛ AC بلا CCQ ومعه `airmax.tx.usage` (حصّة الهواء ٪).
///
/// ⛔ لا رقم كاذب: قبل العيّنة الثانية الترافيك مجهول (null ⇒ «…») لا صفر، وعدّادٌ رجع (المتّصل أعاد الربط) ⇒ مجهولٌ هذه النبضة.

/// قراءة متّصلٍ واحد من السكتر في لحظة — كما يعطيها الجهاز، بلا حساب.
@immutable
class FlowRead {
  const FlowRead({
    required this.mac,
    this.name,
    this.signal,
    this.txSignal,
    this.ccq,
    this.txRateMbps,
    this.rxRateMbps,
    this.uptimeSec,
    this.txBytes,
    this.rxBytes,
    this.downBpsNow,
    this.upBpsNow,
    this.latencyMs,
    this.airtimePct,
    this.distanceM,
    this.ip,
    this.kickRef,
    this.table,
  });

  /// «AA:BB:CC:DD:EE:FF».
  final String mac;

  /// اسم الطرف كما يعرفه السكتر (radio-name · اسم جهاز المشترك) — قد يغيب.
  final String? name;

  /// ما يستقبله السكتر من المتّصل (dBm).
  final int? signal;

  /// كيف يستقبلنا المتّصل (dBm) — إشارته عند الوكيل أوّلاً ([agentSignal]).
  final int? txSignal;

  final int? ccq;
  final int? txRateMbps;
  final int? rxRateMbps;
  final int? uptimeSec;

  /// بايتاتٌ تراكميّة: tx من السكتر للمتّصل (تحميله)، rx منه إلينا (رفعه).
  final int? txBytes;
  final int? rxBytes;

  /// معدّلٌ جاهز من الجهاز نفسه إن أعطاه (حزمة wifi في RouterOS 7) — يُغني عن الفرق.
  final int? downBpsNow;
  final int? upBpsNow;

  /// استجابةٌ يقيسها الجهاز نفسه (يوبيكويتي `tx_latency`) بالمللي ثانية.
  final int? latencyMs;

  /// حصّة المتّصل من هواء السكتر ٪ (يوبيكويتي AC).
  final int? airtimePct;
  final int? distanceM;

  /// عنوان المتّصل كما رآه السكتر (last-ip) — لبنغ مايكروتك.
  final String? ip;

  /// معرّف صفّه لأمر الفصل (RouterOS `.id`).
  final String? kickRef;

  /// جدول التسجيل الذي جاء منه الصفّ (RouterOS).
  final String? table;

  /// إشارة المشترك عند الوكيل: كيف يستقبلنا أوّلاً، وإلّا ما نستقبله منه (قاعدة ٦ و٢٦ نوفمبر).
  int? get agentSignal => (txSignal ?? 0) != 0 ? txSignal : ((signal ?? 0) != 0 ? signal : null);
}

/// متّصلٌ كما يُعرض: القراءة + المحسوب.
@immutable
class FlowPeer {
  const FlowPeer({
    required this.read,
    this.downBps,
    this.upBps,
    this.share,
    this.latencyMs,
    this.latencyLost = false,
    this.user,
    this.userApprox = false,
    this.displayName,
  });

  final FlowRead read;

  /// ترافيكه الآن (بت/ث): ما ينزل له وما يصعد منه. null = لم يُعرف بعد.
  final int? downBps;
  final int? upBps;

  /// حصّته من ترافيك السكتر الآن (٠–١)، أو null حين لا ترافيك يُذكر.
  final double? share;

  /// الاستجابة بالمللي ثانية (من الجهاز أو ببنغ السكتر)؛ [latencyLost] = سُئل ولم يردّ.
  final int? latencyMs;
  final bool latencyLost;

  /// يوزر المشترك المطابق بماك جلسته ([userApprox] = ماكٌ مشابه)، واسمه للعرض.
  final String? user;
  final bool userApprox;
  final String? displayName;

  String get mac => read.mac;
  int get totalBps => (downBps ?? 0) + (upBps ?? 0);
  bool get rateKnown => downBps != null || upBps != null;

  /// الاسم المعروض: المشترك المطابق، ثمّ اسم الطرف عند السكتر، ثمّ الماك.
  String get title {
    final d = displayName?.trim() ?? '';
    if (d.isNotEmpty) return d;
    final u = user?.trim() ?? '';
    if (u.isNotEmpty) return u;
    final n = read.name?.trim() ?? '';
    return n.isNotEmpty ? n : read.mac;
  }

  FlowPeer copyWith({int? latencyMs, bool? latencyLost, String? user, bool? userApprox, String? displayName, double? share}) => FlowPeer(
        read: read,
        downBps: downBps,
        upBps: upBps,
        share: share ?? this.share,
        latencyMs: latencyMs ?? this.latencyMs,
        latencyLost: latencyLost ?? this.latencyLost,
        user: user ?? this.user,
        userApprox: userApprox ?? this.userApprox,
        displayName: displayName ?? this.displayName,
      );
}

enum FlowSort {
  traffic('الأعلى استخداماً'),
  signal('الأضعف إشارة'),
  ccq('الأقل CCQ'),
  latency('الأبطأ استجابة');

  const FlowSort(this.label);
  final String label;
}

/// لقطة السكتر كنقطة توزيع.
@immutable
class FlowSnapshot {
  const FlowSnapshot({required this.peers, required this.at, this.ratesReady = false});

  final List<FlowPeer> peers;
  final DateTime at;

  /// العيّنة الثانية وصلت — الترافيك محسوب (قبلها «…»).
  final bool ratesReady;

  int get count => peers.length;

  int? get totalDownBps => _sum((p) => p.downBps);
  int? get totalUpBps => _sum((p) => p.upBps);

  int? _sum(int? Function(FlowPeer) f) {
    int? s;
    for (final p in peers) {
      final v = f(p);
      if (v != null) s = (s ?? 0) + v;
    }
    return s;
  }

  /// معدّل إشارة المتّصلين كما يستقبلوننا (dBm)، وأضعفهم.
  int? get avgSignal => _avg(peers.map((p) => p.read.agentSignal));
  int? get worstSignal {
    int? w;
    for (final p in peers) {
      final s = p.read.agentSignal;
      if (s != null && (w == null || s < w)) w = s;
    }
    return w;
  }

  int? get avgCcq => _avg(peers.map((p) => (p.read.ccq ?? 0) > 0 ? p.read.ccq : null));
  int? get avgLatencyMs => _avg(peers.map((p) => p.latencyMs));

  static int? _avg(Iterable<int?> xs) {
    var n = 0;
    var s = 0;
    for (final x in xs) {
      if (x == null) continue;
      n += 1;
      s += x;
    }
    return n == 0 ? null : (s / n).round();
  }

  /// المتّصلون مرتّبين. المجهول آخراً دائماً (لا يتصدّر «الأضعف» من لا قراءة له).
  List<FlowPeer> sorted(FlowSort by) {
    final out = [...peers];
    int cmp(FlowPeer a, FlowPeer b) {
      switch (by) {
        case FlowSort.traffic:
          final d = b.totalBps.compareTo(a.totalBps);
          return d != 0 ? d : _nullsLast(a.read.agentSignal, b.read.agentSignal, asc: true);
        case FlowSort.signal:
          return _nullsLast(a.read.agentSignal, b.read.agentSignal, asc: true);
        case FlowSort.ccq:
          return _nullsLast((a.read.ccq ?? 0) > 0 ? a.read.ccq : null, (b.read.ccq ?? 0) > 0 ? b.read.ccq : null, asc: true);
        case FlowSort.latency:
          // من لا يردّ على البنغ أوّلاً (أسوأ استجابة)، ثمّ الأبطأ
          if (a.latencyLost != b.latencyLost) return a.latencyLost ? -1 : 1;
          return _nullsLast(a.latencyMs, b.latencyMs, asc: false);
      }
    }

    out.sort((a, b) {
      final c = cmp(a, b);
      return c != 0 ? c : a.mac.compareTo(b.mac);
    });
    return out;
  }

  static int _nullsLast(int? a, int? b, {required bool asc}) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return asc ? a.compareTo(b) : b.compareTo(a);
  }
}

/// يحوّل قراءاتٍ متتالية لترافيكٍ لحظيّ لكلّ متّصل.
class SectorFlowMeter {
  /// أقصر فاصلٍ يُحسب منه معدّل — دونه تُبقى القيمة السابقة (قراءتان متلاصقتان تضخّمان أيّ فرق).
  static const minGap = Duration(milliseconds: 800);

  /// أعلى ترافيكٍ معقول لمتّصلٍ واحد — فوقه خللُ عدّاد لا سرعة.
  static const maxBps = 2500000000;

  /// دون هذا المجموع لا حصص (السكتر ساكن — نسبٌ من ضجيج).
  static const shareFloorBps = 64000;

  final Map<String, _Prev> _prev = {};
  bool _hadSecond = false;

  void reset() {
    _prev.clear();
    _hadSecond = false;
  }

  FlowSnapshot apply(List<FlowRead> reads, DateTime at) {
    final peers = <FlowPeer>[];
    final seen = <String>{};
    var anyDelta = false;
    for (final r in reads) {
      final key = r.mac.toUpperCase();
      if (key.isEmpty || !seen.add(key)) continue;
      final p = _prev[key];
      int? down = r.downBpsNow;
      int? up = r.upBpsNow;
      if (down != null || up != null) {
        anyDelta = true;
      } else if (p != null && r.txBytes != null && r.rxBytes != null && p.tx != null && p.rx != null) {
        final gap = at.difference(p.at);
        final reconnected = r.uptimeSec != null && p.uptime != null && r.uptimeSec! + 2 < p.uptime!;
        final dtx = r.txBytes! - p.tx!;
        final drx = r.rxBytes! - p.rx!;
        if (reconnected || dtx < 0 || drx < 0) {
          // أعاد الربط أو صُفّر عدّاده ⇒ مجهولٌ هذه النبضة ويُبذر من جديد
        } else if (gap < minGap) {
          // قراءتان متلاصقتان ⇒ المعدّل السابق، والبذرة القديمة تبقى
          down = p.down;
          up = p.up;
          peers.add(FlowPeer(read: r, downBps: down, upBps: up));
          continue;
        } else {
          final sec = gap.inMicroseconds / 1e6;
          final d = (dtx * 8 / sec).round();
          final u = (drx * 8 / sec).round();
          if (d <= maxBps && u <= maxBps) {
            down = d;
            up = u;
            anyDelta = true;
          }
        }
      }
      _prev[key] = _Prev(at: at, tx: r.txBytes, rx: r.rxBytes, uptime: r.uptimeSec, down: down, up: up);
      peers.add(FlowPeer(read: r, downBps: down, upBps: up));
    }
    // من غاب عن القائمة يُنسى — رجوعه بدايةٌ جديدة
    _prev.removeWhere((k, _) => !seen.contains(k));
    if (anyDelta) _hadSecond = true;

    var total = 0;
    for (final p in peers) {
      total += p.totalBps;
    }
    final shared = total >= shareFloorBps
        ? [for (final p in peers) p.rateKnown ? p.copyWith(share: p.totalBps / total) : p]
        : peers;
    return FlowSnapshot(peers: shared, at: at, ratesReady: _hadSecond);
  }
}

class _Prev {
  _Prev({required this.at, this.tx, this.rx, this.uptime, this.down, this.up});
  final DateTime at;
  final int? tx;
  final int? rx;
  final int? uptime;
  final int? down;
  final int? up;
}

/// نصوص الأرقام — دوالّ نقيّة تُختبر.
class FlowText {
  FlowText._();

  /// «18.3 Mbps» · «540 kbps» · «0 kbps»؛ null ⇒ «…» قبل أوّل معدّل، و«—» حين لا يُعرف.
  static String rate(int? bps, {bool pending = false}) {
    if (bps == null) return pending ? '…' : '—';
    if (bps >= 1000000000) return '${(bps / 1e9).toStringAsFixed(2)} Gbps';
    if (bps >= 10000000) return '${(bps / 1e6).toStringAsFixed(1)} Mbps';
    if (bps >= 1000000) return '${(bps / 1e6).toStringAsFixed(2)} Mbps';
    return '${(bps / 1000).round()} kbps';
  }

  /// «<1 ms» للصفر (استجابةٌ دون المللي ثانية)، «12 ms».
  static String latency(int? ms, {bool lost = false}) {
    if (lost) return tl('لا يردّ');
    if (ms == null) return '—';
    return ms <= 0 ? '<1 ms' : '$ms ms';
  }

  static String percent(double? share) {
    if (share == null) return '';
    final p = share * 100;
    if (p > 0 && p < 1) return '<1%';
    return '${p.round()}%';
  }

  /// «2ي 3س» · «5س 12د» · «40د» · «25ث».
  static String uptime(int? sec) {
    if (sec == null || sec < 0) return '—';
    final d = sec ~/ 86400;
    final h = (sec % 86400) ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    if (d > 0) return h > 0 ? tl('{0}ي {1}س', [d, h]) : tl('{0}ي', [d]);
    if (h > 0) return m > 0 ? tl('{0}س {1}د', [h, m]) : tl('{0}س', [h]);
    if (m > 0) return tl('{0}د', [m]);
    return tl('{0}ث', [sec]);
  }
}

/// «1ms» · «1ms500us» · «12ms» · «1s20ms» (RouterOS `avg-rtt`) ⇒ مللي ثانية مقرَّبة، أو null.
int? parseRouterOsRtt(String? raw) {
  final s = (raw ?? '').trim();
  if (s.isEmpty) return null;
  final m = RegExp(r'^(?:(\d+)s)?(?:(\d+)ms)?(?:(\d+)us)?$').firstMatch(s);
  if (m == null || (m.group(1) == null && m.group(2) == null && m.group(3) == null)) return null;
  final sec = int.tryParse(m.group(1) ?? '') ?? 0;
  final ms = int.tryParse(m.group(2) ?? '') ?? 0;
  final us = int.tryParse(m.group(3) ?? '') ?? 0;
  return (sec * 1000 + ms + us / 1000).round();
}
