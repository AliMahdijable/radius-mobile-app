import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../services/sector_flow.dart';
import 'mikrotik_api.dart';
import 'mikrotik_binary_api.dart';
import 'routeros_channel.dart';
import 'ubnt_api.dart';

/// نتيجة أمر الفصل.
@immutable
class KickResult {
  const KickResult.ok() : ok = true, message = null;
  const KickResult.fail(this.message) : ok = false;
  final bool ok;
  final String? message;
}

/// نتيجة بنغٍ من السكتر: المعدّل بالمللي ثانية، أو [lost] حين أُرسل ولم يُردّ.
@immutable
class PingResult {
  const PingResult({this.avgMs, this.lost = false});
  final int? avgMs;
  final bool lost;
}

/// خطأ قراءةٍ برسالةٍ تصلح للعرض.
class FlowException implements Exception {
  FlowException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// جلسةٌ معمَّرة على سكتر لـ«وضع التوزيع»: اتّصالٌ واحد، ونبضةٌ خفيفة كلّ بضع ثوانٍ، والفصل والبنغ على الاتّصال نفسه.
abstract class SectorFlowSession {
  /// طريق الاتّصال للعرض: «API» · «الويب» · «SSH».
  String get via;

  /// الفاصل بين نبضتين.
  Duration get cadence;

  /// بنغٌ من السكتر نفسه (مايكروتك API/الويب). يوبيكويتي يعطي الاستجابة جاهزة فلا يحتاجه.
  bool get canPing;

  /// كم يغيب المتّصل بعد الفصل قبل أن يرجع وحده — لنصّ التأكيد (مقيسٌ حيّاً ٢٩ نوفمبر).
  String get kickReturnHint;

  Future<List<FlowRead>> read();
  Future<KickResult> kick(FlowRead peer);
  Future<PingResult?> ping(String ip);
  Future<void> close();
}

final _macShape = RegExp(r'^([0-9A-F]{2}:){5}[0-9A-F]{2}$');
final _ipShape = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');

/// سكتر مايكروتك: جدول التسجيل (wireless · wifi · wifiwave2 · caps-man) على قناةٍ واحدة مفتوحة.
///
/// مُعايَر حيّاً (BaseBox 5 · RouterOS 6.49.19 · 802.11 ap-bridge، عبر الـVPN): قراءة الجدول ~110 مللي ثانية؛ `remove` بمعرّف الصفّ
/// ⇒ المتّصل يعود بأقلّ من ثانية بمعرّفٍ جديد؛ `/ping count=3 interval=0.2` ⇒ ~0.6 ث.
/// وهذا الصنف نفسه شُغِّل على السكتر ذاته (٢٩ نوفمبر، عبر جسرٍ يبدّل الاعتماد على الخادم): ٥ نبضات بترافيكٍ محسوب، بنغٌ يردّ وآخر
/// «لا يردّ»، وفصلٌ نُفِّذ بـ0.2 ث ورجع المتّصل بـ0.55 ث، وفصلٌ بمعرّفٍ قديم ⇒ «المتّصل لم يعد في جدول السكتر».
/// وبطريق SSH أيضاً (سكتر مقفول عليه الـAPI): القراءة بالسكربت المختصر جلسة تنفيذٍ واحدة للنبضة (~0.3 ث على الجهاز)، والفصل بالماك
/// أكّده الجهاز (`kicked=1`) ورجع المتّصل بثانية، وماكٌ ليس بالجدول ⇒ `kicked=0`.
class MikrotikFlowSession implements SectorFlowSession {
  MikrotikFlowSession(this._ch);

  final RouterOsChannel _ch;

  static const tables = <String>[
    '/interface/wireless/registration-table',
    '/interface/wifi/registration-table',
    '/interface/wifiwave2/registration-table',
    '/caps-man/registration-table',
  ];

  /// الجداول التي يعرفها هذا الجهاز (تُكتشف بأوّل نبضة) — ما لا يعرفه لا يُسأل ثانيةً.
  List<String>? _known;

  /// من المعروفة: ما حمل صفوفاً بآخر سؤال. الفارغة لا تُسأل كلّ نبضة بل كلّ [sweepEvery] — قائمة CAPsMAN موجودةٌ دائماً مع حزمة
  /// wireless وفارغةٌ على السكتر العاديّ، وكلّ سؤالٍ عبر SSH جلسة تنفيذٍ بربع ثانية على الجهاز (قيس حيّاً ٢٩ نوفمبر).
  Set<String> _live = {};
  int _sinceSweep = 0;

  /// كلّ كم نبضة تُعاد زيارة الجداول المعروفة الفارغة (متّصلون ظهروا على جدولٍ كان فارغاً).
  @visibleForTesting
  static const sweepEvery = 20;

  /// طباعة الجدول: اللاسلكيّ القديم بأعمدة الوضع وحدها (مفاتيحه مُجرَّبة حيّاً)، وغيره كاملاً — مفاتيح wifi/wifiwave2/CAPsMAN
  /// تختلف ولم تُجرَّب على جهاز، فلا نحصرها بقائمةٍ قد ترفضها.
  @visibleForTesting
  static List<String> printWords(String table) =>
      table == tables.first ? ['$table/print', '=.proplist=${SshRouterOsChannel.leanRegProps}'] : ['$table/print'];

  static Future<MikrotikFlowSession> open({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
  }) async =>
      MikrotikFlowSession(await MikrotikApi.openChannelFor(ip: ip, protocol: protocol, apiPort: apiPort, creds: creds));

  @override
  String get via => _ch.via;

  /// SSH يطبع كلّ حقلٍ لكلّ صفّ بسكربت — أثقل، فنبضته أبطأ.
  @override
  Duration get cadence => _ch.via == 'SSH' ? const Duration(seconds: 6) : const Duration(seconds: 3);

  @override
  bool get canPing => _ch.via != 'SSH';

  @override
  String get kickReturnHint => 'يعيد الاتّصال تلقائيّاً خلال ثوانٍ';

  static bool _absent(Object e) {
    final m = e.toString().toLowerCase();
    return m.contains('no such command') || m.contains('no such item') || m.contains('bad command');
  }

  @override
  Future<List<FlowRead>> read() async {
    final discovered = _known;
    // جولةٌ كاملة: أوّل نبضة، أو لا جدول حيّ (سكتر بلا متّصلين)، أو حان موعد زيارة الفارغة.
    final sweep = discovered == null || _live.isEmpty || _sinceSweep >= sweepEvery;
    final ask = discovered == null ? tables : (sweep ? discovered : [for (final t in discovered) if (_live.contains(t)) t]);
    final known = <String>[];
    final live = <String>{};
    final out = <FlowRead>[];
    Object? lastError;
    for (final t in ask) {
      List<Map<String, String>> rows;
      try {
        rows = await _ch.query(printWords(t)).timeout(const Duration(seconds: 12));
      } catch (e) {
        if (_absent(e)) continue;
        lastError = e;
        known.add(t); // يعرفه الجهاز وتعذّر الآن — يُسأل ثانيةً
        if (_live.contains(t)) live.add(t);
        continue;
      }
      known.add(t);
      if (rows.isNotEmpty) live.add(t);
      for (final r in rows) {
        // ⛔ صفٌّ `ap=true` ليس متّصلاً علينا: الجهاز نفسه محطّة وهذا سكتره الصاعد — فصله يقطع الجهاز عن شبكته.
        if ((r['ap'] ?? '').toLowerCase() == 'true') continue;
        final c = MikrotikWirelessClient.fromApiMap(r);
        final mac = c.mac.trim().toUpperCase();
        if (!_macShape.hasMatch(mac)) continue;
        final ccq = c.txCcq > 0 ? c.txCcq : (c.rxCcq > 0 ? c.rxCcq : null);
        out.add(FlowRead(
          mac: mac,
          name: c.hostname ?? c.comment,
          signal: c.signalStrength != 0 ? c.signalStrength : null,
          txSignal: c.txSignalStrength != 0 ? c.txSignalStrength : null,
          ccq: ccq,
          txRateMbps: c.txRate > 0 ? c.txRate : null,
          rxRateMbps: c.rxRate > 0 ? c.rxRate : null,
          uptimeSec: (r['uptime'] ?? '').isEmpty ? null : c.uptime,
          txBytes: c.txBytes,
          rxBytes: c.rxBytes,
          downBpsNow: c.txBps,
          upBpsNow: c.rxBps,
          ip: c.lastIp,
          kickRef: c.regId,
          table: t,
        ));
      }
    }
    if (known.isEmpty) {
      throw FlowException('هذا الجهاز لا يحمل جدول متّصلين لاسلكيّين');
    }
    if (out.isEmpty && lastError != null) {
      throw FlowException(_readable(lastError));
    }
    if (sweep) {
      // الجولة الكاملة وحدها تحدّد المعروف (جولة الأحياء تسأل بعضه فلا تُنقصه).
      _known = known;
      _sinceSweep = 0;
    } else {
      _sinceSweep++;
    }
    _live = live;
    return out;
  }

  static String _readable(Object e) {
    if (e is TimeoutException) return 'انتهت مهلة قراءة السكتر';
    if (e is MikrotikBinaryException) return e.message;
    if (e is MikrotikException) return e.message;
    return 'تعذّرت قراءة السكتر';
  }

  /// كلمات أمر الفصل بحسب الطريق: الـAPI والويب بمعرّف الصفّ، وSSH بماكه (سكربته لا يحمل `.id`). null = لا يُفصل هذا الصفّ.
  @visibleForTesting
  static List<String>? kickWords(FlowRead peer, {required String via}) {
    final table = peer.table;
    final mac = peer.mac.toUpperCase();
    if (table == null || !tables.contains(table) || !_macShape.hasMatch(mac)) return null;
    if (via == 'SSH') return ['$table/remove', '=mac-address=$mac'];
    final id = peer.kickRef;
    if (id == null || !RegExp(r'^\*[0-9A-Fa-f]{1,8}$').hasMatch(id)) return null;
    return ['$table/remove', '=.id=$id'];
  }

  @override
  Future<KickResult> kick(FlowRead peer) async {
    final words = kickWords(peer, via: _ch.via);
    if (words == null) return const KickResult.fail('تعذّر تحديد هذا المتّصل في جدول السكتر — حدّث ثمّ أعد المحاولة');
    try {
      final rows = await _ch.query(words).timeout(const Duration(seconds: 10));
      if (_ch.via == 'SSH') {
        // سكربت SSH يقول صراحةً ماذا فعل (`kicked=1` حذف الصفّ، `kicked=0` لم يجده) — ومخرجٌ بلا هذا السطر ليس نجاحاً: لا نقول
        // «تمّ الفصل» إلّا بتأكيد الجهاز (جُرِّب حيّاً ٢٩ نوفمبر: مخرجٌ فارغ كان يُحسب نجاحاً).
        final kicked = rows.isEmpty ? null : rows.first['kicked'];
        if (kicked == '1') return const KickResult.ok();
        if (kicked == '0') return const KickResult.fail('المتّصل لم يعد في جدول السكتر');
        return const KickResult.fail('السكتر لم يؤكّد الفصل — حدّث ثمّ أعد المحاولة');
      }
      // الـAPI والويب: `remove` يردّ بلا صفوف حين ينجح، وكلّ رفضٍ استثناءٌ بنصّ الجهاز (أدناه).
      return const KickResult.ok();
    } catch (e) {
      final m = e.toString().toLowerCase();
      if (m.contains('no such item')) return const KickResult.fail('المتّصل لم يعد في جدول السكتر');
      if (m.contains('permission')) return const KickResult.fail('حساب الدخول للسكتر لا يملك صلاحيّة الفصل');
      return KickResult.fail(_readable(e));
    }
  }

  @override
  Future<PingResult?> ping(String ip) async {
    if (!canPing || !_ipShape.hasMatch(ip)) return null;
    try {
      final rows = await _ch
          .query(['/ping', '=address=$ip', '=count=3', '=interval=0.2']).timeout(const Duration(seconds: 8));
      return pingFromRows(rows);
    } catch (_) {
      return null;
    }
  }

  /// صفوف `/ping` ⇒ النتيجة. الصفّ الأخير يحمل المحصّلة (sent/received/avg-rtt)؛ بلا أيّ ردّ ⇒ [PingResult.lost].
  @visibleForTesting
  static PingResult? pingFromRows(List<Map<String, String>> rows) {
    if (rows.isEmpty) return null;
    final last = rows.last;
    final received = int.tryParse(last['received'] ?? '') ?? rows.where((r) => (r['time'] ?? '').isNotEmpty).length;
    if (received <= 0) return const PingResult(lost: true);
    final avg = parseRouterOsRtt(last['avg-rtt']);
    if (avg != null) return PingResult(avgMs: avg);
    final times = [for (final r in rows) parseRouterOsRtt(r['time'])].whereType<int>().toList();
    if (times.isEmpty) return null;
    return PingResult(avgMs: (times.reduce((a, b) => a + b) / times.length).round());
  }

  @override
  Future<void> close() => _ch.close();
}

/// ما يحتاجه «وضع التوزيع» من جلسة SSH على الجهاز: أمرٌ ← مخرجه (null = تعذّر)، وإغلاق.
typedef UbntShell = ({Future<String?> Function(String cmd) run, void Function() close});

/// سكتر يوبيكويتي airMAX (M وAC): `wstalist` على جلسة SSH واحدة.
///
/// مُعايَر حيّاً (Rocket M5 بـ6.1.7 و6.3.26 · LiteAP AC بـ8.7.25 · Rocket 5AC Lite بـ8.7.22، عبر الـVPN): القراءة 300–470 مللي ثانية؛
/// الفصل `iwpriv ath0 kickmac <MAC>` — نصّ `/usr/www/stakick.cgi` في airOS 6 حرفاً، و`iwpriv ath0` في airOS 8 يعدّ `kickmac` —
/// والمتّصل يختفي خلال ثوانٍ ويرجع بعد ~٩٠–١٢٠ ثانية.
/// وهذا الصنف نفسه شُغِّل على سكترَين (٢٩ نوفمبر، عبر جسر SSH يدخل بالاعتماد على الخادم): AC بثلاثة متّصلين (بلا CCQ، مع زمن البثّ) وM
/// بتسعة (CCQ والاستجابة لكلّ متّصل، حتى 25 Mbps محسوبة)؛ والفصل على AC: نُفِّذ بـ0.4 ث، اختفى بـ1.1 ث، ورجع بعد ~100 ث.
class UbntFlowSession implements SectorFlowSession {
  UbntFlowSession(this._run, this._close);

  final Future<String?> Function(String cmd) _run;
  final void Function() _close;

  /// واجهة الراديو في airOS (M وAC) — ما يمرّره زرّ Kick في صفحة الجهاز نفسها.
  static const radioIface = 'ath0';

  static Future<UbntFlowSession> open({
    required String ip,
    int port = 22,
    required String user,
    required String pass,
  }) async {
    // أسماء الدخول الاحتياطيّة مرّةً عند الفتح وحده (كقراءة اللوحة) — لا عند كلّ نبضة.
    for (final u in UbntApi.userCandidates(user)) {
      var reached = true;
      final s = await connect(ip: ip, port: port, user: u, pass: pass, onFail: (r) => reached = r);
      if (s == null) {
        // المنفذ لم يُفتح أصلاً ⇒ اسمٌ آخر لن يغيّر شيئاً، ولا ننتظر مهلةً كاملة لكلّ اسم.
        if (!reached) throw FlowException('تعذّر الوصول إلى السكتر عبر SSH — تأكّد أنّ SSH مفعّل وأنّ الجهاز على الشبكة');
        continue;
      }
      // ⛔ وضع AP وحده: جهازٌ بوضع المحطّة قائمته سكتره الصاعد — وفصله يقطع الجهاز نفسه عن شبكته.
      if (!isApMode(await s.run('mca-status 2>/dev/null'))) {
        s.close();
        throw FlowException('هذا الجهاز ليس بوضع AP — وضع التوزيع للسكترات');
      }
      return UbntFlowSession(s.run, s.close);
    }
    throw FlowException('تعذّر الدخول إلى السكتر عبر SSH — تأكّد من بيانات الدخول');
  }

  /// جلسة SSH الحقيقيّة (مصافحةٌ واحدة لعمر الجلسة) — تُستبدل في الاختبار.
  @visibleForTesting
  static Future<UbntShell?> Function({
    required String ip,
    required int port,
    required String user,
    required String pass,
    required void Function(bool reached) onFail,
  }) connect = _connect;

  @visibleForTesting
  static void resetConnectForTest() => connect = _connect;

  static Future<UbntShell?> _connect({
    required String ip,
    required int port,
    required String user,
    required String pass,
    required void Function(bool reached) onFail,
  }) async {
    final s = await UbntTrafficSession.open(ip: ip, port: port, user: user, pass: pass, onFail: onFail);
    return s == null ? null : (run: s.runCommand, close: s.close);
  }

  /// `wlanOpmode` من `mca-status` يبدأ بـ«ap» («ap» في airOS 6، «ap-ptmp-mixed» في airOS 8). مخرجٌ بلاه ⇒ ليس AP معروفاً.
  @visibleForTesting
  static bool isApMode(String? mcaStatus) {
    final m = RegExp(r'(?:^|[,\n\r])\s*wlanOpmode=([A-Za-z0-9_-]+)').firstMatch(mcaStatus ?? '');
    return m != null && m.group(1)!.toLowerCase().startsWith('ap');
  }

  @override
  String get via => 'SSH';

  @override
  Duration get cadence => const Duration(seconds: 3);

  @override
  bool get canPing => false;

  @override
  String get kickReturnHint => 'يعيد الاتّصال تلقائيّاً بعد دقيقة إلى دقيقتين';

  @override
  Future<List<FlowRead>> read() async {
    final out = await _run('wstalist 2>/dev/null');
    if (out == null) throw FlowException('تعذّرت قراءة السكتر');
    final list = parseWstalist(out);
    if (list == null) throw FlowException('هذا الجهاز لا يعطي قائمة متّصلين (ليس بوضع AP)');
    return list;
  }

  /// مخرج `wstalist` (JSON) ⇒ القراءات، أو null لمخرجٍ ليس قائمة.
  @visibleForTesting
  static List<FlowRead>? parseWstalist(String out) {
    Object? j;
    try {
      j = jsonDecode(out.trim());
    } catch (_) {
      return null;
    }
    if (j is! List) return null;
    final res = <FlowRead>[];
    for (final e in j) {
      if (e is! Map) continue;
      final mac = (e['mac'] ?? '').toString().trim().toUpperCase();
      if (!_macShape.hasMatch(mac)) continue;
      final stats = e['stats'] is Map ? e['stats'] as Map : const {};
      final airmax = e['airmax'] is Map ? e['airmax'] as Map : const {};
      final remote = e['remote'] is Map ? e['remote'] as Map : const {};
      final amTx = airmax['tx'] is Map ? airmax['tx'] as Map : const {};
      final name = _str(e['name']) ?? _str(remote['hostname']);
      final ccq = _int(e['ccq']);
      final dist = _int(e['distance']);
      res.add(FlowRead(
        mac: mac,
        name: name,
        signal: _sig(e['signal']),
        txSignal: _sig(remote['signal']),
        ccq: ccq != null && ccq > 0 ? ccq : null,
        txRateMbps: _rate(e['tx']),
        rxRateMbps: _rate(e['rx']),
        uptimeSec: _int(e['uptime']),
        txBytes: _int(stats['tx_bytes']),
        rxBytes: _int(stats['rx_bytes']),
        latencyMs: _int(e['tx_latency']),
        airtimePct: _int(amTx['usage']),
        distanceM: dist != null && dist > 0 ? dist : null,
        ip: _ip(e['lastip']),
      ));
    }
    return res;
  }

  static String? _str(Object? v) {
    final s = (v ?? '').toString().trim();
    return s.isEmpty ? null : s;
  }

  static int? _int(Object? v) {
    if (v is int) return v < 0 ? null : v;
    if (v is num) return v < 0 ? null : v.round();
    final p = num.tryParse((v ?? '').toString().trim());
    return p == null || p < 0 ? null : p.round();
  }

  /// إشارةٌ بالـdBm (سالبة) — صفرٌ أو موجب = غير متوفّرة.
  static int? _sig(Object? v) {
    final p = v is num ? v : num.tryParse((v ?? '').toString().trim());
    return p == null || p >= 0 ? null : p.round();
  }

  static int? _rate(Object? v) {
    final p = v is num ? v : num.tryParse((v ?? '').toString().trim());
    return p == null || p <= 0 ? null : p.round();
  }

  static String? _ip(Object? v) {
    final s = (v ?? '').toString().trim();
    return _ipShape.hasMatch(s) && s != '0.0.0.0' ? s : null;
  }

  /// أمر الفصل — ماكٌ بشكله وحده (لا نصّ آخر يصل الصدفة)، ورمز الخروج يُطبع ليُقرأ.
  @visibleForTesting
  static String? kickCommand(String mac) {
    final m = mac.trim().toUpperCase();
    if (!_macShape.hasMatch(m)) return null;
    return 'iwpriv $radioIface kickmac $m; echo "rc=\$?"';
  }

  @override
  Future<KickResult> kick(FlowRead peer) async {
    final cmd = kickCommand(peer.mac);
    if (cmd == null) return const KickResult.fail('ماك المتّصل غير صالح');
    final out = await _run(cmd);
    if (out == null) return const KickResult.fail('تعذّر إرسال أمر الفصل للسكتر');
    final rc = RegExp(r'rc=(\d+)').firstMatch(out)?.group(1);
    if (rc == '0') return const KickResult.ok();
    return const KickResult.fail('السكتر رفض أمر الفصل');
  }

  @override
  Future<PingResult?> ping(String ip) async => null;

  @override
  Future<void> close() async => _close();
}
