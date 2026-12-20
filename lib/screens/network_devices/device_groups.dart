import '../../core/i18n/tl.dart';
import '../../core/util/bidi.dart';
import '../../models/network_device.dart';
import 'device_row_metrics.dart';
import 'device_vitals.dart';
import 'widgets/device_big_card.dart';

/// قائمة الأجهزة بالتصميم الثالث (١٥ ديسمبر — المالك: «الثالث حلو، ابدي بيه لنسخة 216»): كارت «الشبكة الآن» ثمّ مجموعاتٌ
/// بوظيفة الجهاز بترتيب الشبكة، وصفٌّ بسطرين لكلّ جهاز فيه «الرقم الأهمّ» لنوعه.
///
/// هنا المنطق وحده (بلا واجهة) — يُختبر بلا شاشة: الترتيب، والانقطاع الجماعيّ، والرقم الأهمّ، وملخّص المجموعة.
/// ⛔ لا رقم مخترع: ما لا قراءة له يعرض زمن الردّ، والمفقود «—» لا صفر.

/// ترتيب الشبكة: من الإنترنت إلى المشترك.
const deviceGroupOrder = <DeviceRole>[
  DeviceRole.router,
  DeviceRole.link,
  DeviceRole.sector,
  DeviceRole.olt,
  DeviceRole.switchRole,
  DeviceRole.other,
];

String deviceGroupTitle(DeviceRole r) => switch (r) {
      DeviceRole.router => tl('الراوترات'),
      DeviceRole.link => tl('اللنكات'),
      DeviceRole.sector => tl('السكترات'),
      DeviceRole.olt => tl('الأولتات'),
      DeviceRole.switchRole => tl('السويتشات'),
      DeviceRole.other => tl('أجهزة أخرى'),
    };

/// «متقطّع»: انقطاعات اليوم خارج الانقطاعات الجماعيّة من الخادم (`flaps_today`) بهذا العدد فأكثر.
const kFlapThreshold = 3;

enum DeviceAttention { down, flapping, ok }

DeviceAttention attentionOf(NetworkDevice d) {
  if (d.lastStatus == 'offline') return DeviceAttention.down;
  if ((d.flapsToday ?? 0) >= kFlapThreshold) return DeviceAttention.flapping;
  return DeviceAttention.ok;
}

class DeviceGroup {
  const DeviceGroup(this.role, this.devices);
  final DeviceRole role;

  /// المفصول أوّلاً (الأحدث انقطاعاً أوّلاً)، ثمّ المتقطّع، ثمّ البقيّة بترتيب المستخدم.
  final List<NetworkDevice> devices;

  int get down => devices.where((d) => attentionOf(d) == DeviceAttention.down).length;
  int get flapping => devices.where((d) => attentionOf(d) == DeviceAttention.flapping).length;
}

/// المجموعات: ما فيها مفصولٌ يتقدّم (بترتيب الشبكة بينها)، والباقي بترتيب الشبكة. [devices] مرتّبةٌ باختيار المستخدم.
List<DeviceGroup> groupDevices(List<NetworkDevice> devices, {DeviceRole Function(NetworkDevice d)? roleOf}) {
  final role = roleOf ?? DeviceRole.of;
  final by = <DeviceRole, List<NetworkDevice>>{};
  for (final d in devices) {
    (by[role(d)] ??= []).add(d);
  }
  int rank(NetworkDevice d) => attentionOf(d).index;
  final groups = <DeviceGroup>[];
  for (final r in deviceGroupOrder) {
    final list = by[r];
    if (list == null || list.isEmpty) continue;
    // ترتيبٌ مستقرّ: الانتباه أوّلاً، والمفصول الأحدث انقطاعاً أوّلاً، والبقيّة كما جاءت
    final indexed = [for (var i = 0; i < list.length; i++) (i, list[i])];
    indexed.sort((a, b) {
      final ra = rank(a.$2), rb = rank(b.$2);
      if (ra != rb) return ra - rb;
      if (ra == DeviceAttention.down.index) {
        final sa = a.$2.statusSince, sb = b.$2.statusSince;
        if (sa != null && sb != null && sa != sb) return sb.compareTo(sa);
        if (sa == null && sb != null) return 1;
        if (sb == null && sa != null) return -1;
      }
      return a.$1 - b.$1;
    });
    groups.add(DeviceGroup(r, [for (final e in indexed) e.$2]));
  }
  final withDown = [for (final g in groups) if (g.down > 0) g];
  final rest = [for (final g in groups) if (g.down == 0) g];
  return [...withDown, ...rest];
}

/// انقطاعٌ جماعيّ: ٣ أجهزة مفصولة فأكثر انقطعت في الدقيقة نفسها (موقعٌ كامل غالباً، لا ثلاثة أعطال).
class MassOutage {
  const MassOutage(this.count, this.since);
  final int count;
  final DateTime since;
}

MassOutage? massOutageOf(List<NetworkDevice> devices) {
  final byMinute = <int, List<DateTime>>{};
  for (final d in devices) {
    final s = d.statusSince;
    if (d.lastStatus != 'offline' || s == null) continue;
    (byMinute[s.millisecondsSinceEpoch ~/ 60000] ??= []).add(s);
  }
  MassOutage? best;
  for (final e in byMinute.entries) {
    if (e.value.length < 3) continue;
    final since = e.value.reduce((a, b) => a.isBefore(b) ? a : b);
    if (best == null || e.value.length > best.count || (e.value.length == best.count && since.isAfter(best.since))) {
      best = MassOutage(e.value.length, since);
    }
  }
  return best;
}

enum DeviceKeyTone { normal, dim, down, flapping }

/// «الرقم الأهمّ» للصفّ: سطرٌ أوّل (الرقم) وثانٍ (ما يفسّره).
class DeviceKey {
  const DeviceKey(this.primary, this.secondary, this.tone);
  final String primary;
  final String? secondary;
  final DeviceKeyTone tone;

  @override
  String toString() => '$primary | ${secondary ?? ''} | ${tone.name}';
}

String _n(num v) {
  final i = v.round();
  final s = i.abs().toString();
  final b = StringBuffer();
  for (var k = 0; k < s.length; k++) {
    if (k > 0 && (s.length - k) % 3 == 0) b.write(',');
    b.write(s[k]);
  }
  return '${i < 0 ? '−' : ''}$b';
}

String _pct(num v) => iso('${v.round()}%');
String _dbm(num v) => iso('${_n(v)} dBm');

/// الأضعف من إشارات المتّصلين المعروفة — كيف يستقبلوننا (tx أوّلاً، [PeerLink.agentSignal]) كبطاقة السكتر الكبيرة. null إن لم تُعرف.
int? weakestPeerSignal(DeviceDetail? detail) {
  if (detail == null) return null;
  int? w;
  for (final p in detail.peers) {
    final s = p.agentSignal;
    if (s == null || s >= 0) continue;
    if (w == null || s < w) w = s;
  }
  return w;
}

/// منافذ الكيبل وحدها (كما تعدّها البطاقة الكبيرة) — (الشغّالة، الكلّ) أو null.
(int, int)? wiredPorts(DeviceDetail? detail) {
  if (detail == null || detail.glance.portsUnread) return null;
  final wired = [for (final p in detail.ports) if (p.physical) p];
  if (wired.isEmpty) return null;
  return (wired.where((p) => p.up).length, wired.length);
}

DeviceKey deviceKeyOf(NetworkDevice d, DeviceDetail? detail, {DateTime? now}) {
  final att = attentionOf(d);
  if (att == DeviceAttention.down) {
    return DeviceKey(tl('مفصول'), NetworkDeviceLabels.since(d.statusSince, now: now) ?? tl('لا يردّ'), DeviceKeyTone.down);
  }
  if (att == DeviceAttention.flapping) {
    return DeviceKey(tl('متقطّع'), tl('انقطع {0} مرّات اليوم', [d.flapsToday!]), DeviceKeyTone.flapping);
  }
  if (d.lastStatus != 'online') return DeviceKey('—', tl('لم يُفحص بعد'), DeviceKeyTone.dim);
  final ms = d.lastResponseMs == null ? null : iso('${d.lastResponseMs} ms');
  if (!d.hasCredentials) return DeviceKey(ms ?? '—', tl('بلا بيانات دخول'), DeviceKeyTone.dim);
  final g = detail?.glance;
  final role = DeviceRole.live(d, detail);
  DeviceKey fallback() => DeviceKey(ms ?? '—', tl('زمن الردّ'), ms == null ? DeviceKeyTone.dim : DeviceKeyTone.normal);
  if (g == null) return fallback();
  switch (role) {
    case DeviceRole.sector:
      if (g.peersKnown) {
        final w = weakestPeerSignal(detail);
        return DeviceKey(tl('{0} متّصل', [detail!.peers.length]), w == null ? null : tl('أضعفهم {0}', [iso(_n(w))]), DeviceKeyTone.normal);
      }
      if (g.ccq != null) return DeviceKey('CCQ ${_pct(g.ccq!)}', ms, DeviceKeyTone.normal);
      return fallback();
    case DeviceRole.link:
      final rate = g.rxRateMbps ?? g.txRateMbps;
      final sub = rate != null ? iso('${_n(rate)} Mbps') : (g.ccq != null ? 'CCQ ${_pct(g.ccq!)}' : ms);
      if (g.signal != null) return DeviceKey(_dbm(g.signal!), sub, DeviceKeyTone.normal);
      if (g.signalPct != null) return DeviceKey(tl('الإشارة {0}', [_pct(g.signalPct!)]), sub, DeviceKeyTone.normal);
      return fallback();
    case DeviceRole.olt:
      if (g.onusOnline != null && g.onusTotal != null) {
        return DeviceKey(iso('${g.onusOnline}/${g.onusTotal}'), tl('مشترك متّصل'), DeviceKeyTone.normal);
      }
      return fallback();
    case DeviceRole.switchRole:
      final p = wiredPorts(detail);
      if (p != null) {
        return DeviceKey(tl('{0} منفذ', [iso('${p.$1}/${p.$2}')]), g.poeWatts != null ? iso('PoE ${g.poeWatts!.round()} W') : ms, DeviceKeyTone.normal);
      }
      if (g.cpu != null) return DeviceKey(tl('المعالج {0}', [_pct(g.cpu!)]), ms, DeviceKeyTone.normal);
      return fallback();
    case DeviceRole.router:
    case DeviceRole.other:
      if (g.cpu != null) {
        final sub = g.ppp != null ? tl('{0} جلسة', [iso(_n(g.ppp!))]) : (g.temp != null ? tl('الحرارة {0}', [iso('${g.temp}°')]) : ms);
        return DeviceKey(tl('المعالج {0}', [_pct(g.cpu!)]), sub, DeviceKeyTone.normal);
      }
      return fallback();
  }
}

/// «ستاك القياسات» بطرف صفّ السكتر (٢٠ ديسمبر — المالك على صورته لقائمة الأجهزة: «زمن الرد خلي بيه عدد المشتركين يطلع هيش
/// كإشارة رقم… معدل الCCQ، معدل الإشارات»، واختار «ستاك بالطرف»): زمن الردّ، فعدد المتّصلين شارةً بارزة، فمتوسّط الإشارة ·
/// معدّل CCQ خافتَين. كلّ خانةٍ null حين لا تُعرف — لا صفر ولا «…».
class SectorStack {
  const SectorStack({this.ms, this.connected, this.signal, this.ccq, this.connectedCount, this.signalDbm, this.ccqPct});

  /// النصوص كما تُرسم (معزولة الاتّجاه): «12 ms» · «42» · «−63» · «93%» — والمعدّل وحده بلا إشارةٍ بجانبه يُسمّى «CCQ 93%»
  /// (نسبةٌ عارية تلتبس)، ومعها «−63 · 93%» كما اختار المالك.
  final String? ms, connected, signal, ccq;

  /// الأرقام الخامّة — للّون وحده (الشارة رماديّة عند الصفر، [Grade.signal]، [Grade.percentHigherBetter]).
  final int? connectedCount, signalDbm, ccqPct;

  @override
  String toString() => '${ms ?? ''} | ${connected ?? ''} | ${signal ?? ''} | ${ccq ?? ''}';
}

/// ستاك القياسات لصفٍّ، أو null ليبقى على «الرقم الأهمّ» ([deviceKeyOf]) كما كان. للسكتر السليم وحده (متّصل، ببيانات دخول، لا
/// مفصول ولا متقطّع) الذي عُرف له قياسٌ واحد على الأقلّ من آخر قراءة ([DeviceRowMetrics]) — المفصول بمدّته، وما لم يُقرأ بزمن
/// ردّه، واللنك بإشارته وسرعته، والأولت بمشتركيه: كلّها لم تتغيّر.
SectorStack? sectorStackOf(NetworkDevice d, DeviceDetail? detail) {
  if (detail == null || attentionOf(d) != DeviceAttention.ok || d.lastStatus != 'online' || !d.hasCredentials) return null;
  if (DeviceRole.live(d, detail) != DeviceRole.sector) return null;
  final m = DeviceRowMetrics.of(detail);
  if (!m.hasAny) return null;
  return SectorStack(
    ms: d.lastResponseMs == null ? null : iso('${d.lastResponseMs} ms'),
    connected: m.connected == null ? null : iso(_n(m.connected!)),
    signal: m.signal == null ? null : iso(_n(m.signal!)),
    ccq: m.ccq == null ? null : (m.signal == null ? 'CCQ ${_pct(m.ccq!)}' : _pct(m.ccq!)),
    connectedCount: m.connected,
    signalDbm: m.signal,
    ccqPct: m.ccq,
  );
}

/// ملخّص المجموعة من صفوفها وحدها (لا رقمٌ مكتوب بيده) — null حين لا قراءة تكفي.
String? groupSummaryOf(DeviceRole role, List<NetworkDevice> devices, DeviceDetail? Function(NetworkDevice d) detailOf) {
  final live = [
    for (final d in devices)
      if (attentionOf(d) != DeviceAttention.down && d.lastStatus == 'online' && d.hasCredentials) (d, detailOf(d)),
  ];
  final glances = [for (final x in live) if (x.$2 != null) (x.$1, x.$2!)];
  if (glances.isEmpty) return null;
  switch (role) {
    case DeviceRole.sector:
      // العدد من القائمة المقروءة، أو من عدّ القراءة الخفيفة ([DeviceGlance.sectorClients]، ٢٠ ديسمبر) — كأرقام الصفوف تحته؛
      // و«أضعفهم» من القوائم وحدها.
      final known = [for (final x in glances) if (x.$2.glance.peersKnown || x.$2.glance.sectorClients != null) x.$2];
      if (known.isNotEmpty) {
        final total = known.fold<int>(0, (a, dd) => a + (dd.glance.peersKnown ? dd.peers.length : dd.glance.sectorClients!));
        int? w;
        for (final dd in known) {
          final s = weakestPeerSignal(dd);
          if (s != null && (w == null || s < w)) w = s;
        }
        return w == null ? tl('{0} متّصل', [total]) : tl('{0} متّصل · أضعفهم {1}', [total, iso(_n(w))]);
      }
      final ccq = [for (final x in glances) if (x.$2.glance.ccq != null) x.$2.glance.ccq!];
      if (ccq.isEmpty) return null;
      return tl('أضعف CCQ {0}', [_pct(ccq.reduce((a, b) => a < b ? a : b))]);
    case DeviceRole.link:
      final sig = [for (final x in glances) if (x.$2.glance.signal != null) x.$2.glance.signal!];
      if (sig.isEmpty) return null;
      return tl('أضعف إشارة {0}', [_dbm(sig.reduce((a, b) => a < b ? a : b))]);
    case DeviceRole.olt:
      final o = [for (final x in glances) if (x.$2.glance.onusOnline != null && x.$2.glance.onusTotal != null) x.$2.glance];
      if (o.isEmpty) return null;
      return tl('{0} مشترك', [iso('${o.fold<int>(0, (a, g) => a + g.onusOnline!)}/${o.fold<int>(0, (a, g) => a + g.onusTotal!)}')]);
    case DeviceRole.switchRole:
      final p = [for (final x in glances) if (wiredPorts(x.$2) != null) wiredPorts(x.$2)!];
      if (p.isEmpty) return null;
      return tl('{0} منفذ', [iso('${p.fold<int>(0, (a, e) => a + e.$1)}/${p.fold<int>(0, (a, e) => a + e.$2)}')]);
    case DeviceRole.router:
      final ppp = [for (final x in glances) if (x.$2.glance.ppp != null) x.$2.glance.ppp!];
      if (ppp.isNotEmpty) return tl('{0} جلسة', [iso(_n(ppp.fold<int>(0, (a, b) => a + b)))]);
      final cpu = [for (final x in glances) if (x.$2.glance.cpu != null) x.$2.glance.cpu!];
      if (cpu.isEmpty) return null;
      return tl('أعلى معالج {0}', [_pct(cpu.reduce((a, b) => a > b ? a : b))]);
    case DeviceRole.other:
      return null;
  }
}

/// «فُحصت قبل …» من أحدث `last_probed_at` — null إن لم يُفحص شيء.
String? probedAgoOf(List<NetworkDevice> devices, {DateTime? now}) {
  DateTime? last;
  for (final d in devices) {
    final t = d.lastProbedAt;
    if (t != null && (last == null || t.isAfter(last))) last = t;
  }
  if (last == null) return null;
  final m = (now ?? DateTime.now()).difference(last).inMinutes;
  if (m < 2) return tl('فُحصت الآن');
  if (m < 60) return tl('فُحصت قبل {0}', [_minShort(m)]);
  final h = m ~/ 60;
  return h < 48 ? tl('آخر فحص قبل {0}', [_hoursShort(h)]) : tl('آخر فحص قبل {0}', [_daysShort(h ~/ 24)]);
}

String _minShort(int n) => tl('{0} د', [n]);
String _hoursShort(int n) => tl('{0} س', [n]);
String _daysShort(int n) => tl('{0} يوم', [n]);
