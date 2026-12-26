import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/radio_band.dart';
import '../models/radio_edit.dart';
import 'mikrotik_air_scan.dart' show MikrotikAirScan;
import 'mikrotik_api.dart';
import 'mikrotik_binary_api.dart';
import 'routeros_channel.dart';

/// انقطع الاتّصال بالجهاز **بعد** تسليح التراجع (أثناء التطبيق أو بعده): لا يُعرف هل طُبّق — والجهاز يرجع وحده عند
/// [pending] ما لم يُثبَّت. ليس فشلاً: المنادي يعرض العدّ ويحاول الاتّصال من جديد.
class RadioLinkLost implements Exception {
  RadioLinkLost(this.pending);
  final RadioPending pending;
  @override
  String toString() => 'انقطع الاتّصال بالجهاز بعد تسليح التراجع';
}

/// جلسة SSH كما يحتاجها المحرّك: سكربتٌ ⇒ مخرجه الخامّ، وإغلاق. تُستبدل في الاختبار وفي التجربة الحيّة.
typedef RosSshShell = ({Future<String> Function(String script) run, Future<void> Function() close});

/// الطريق إلى الراوتر كما تحتاجه العمليّات الأخرى (نسخة احتياطيّة، منافذ، جلسات — ٢٦ ديسمبر): الـAPI بكلماته، أو SSH بسكربتٍ
/// خامّ. هو الطريق نفسه الذي جُرّب لإعدادات الراديو ([MikrotikRadioEdit.openLink]): المسجَّل للجهاز أوّلاً ثمّ الآخر حين لا يُفتح منفذه.
abstract class RosLink {
  /// «API» أو «SSH».
  String get via;
  bool get isSsh;

  /// أمرٌ بكلمات الـAPI ⇒ صفوفه. على SSH يرمي — لكلّ عمليّةٍ سكربتها.
  Future<List<Map<String, String>>> api(List<String> words);

  /// سكربتٌ على طرفيّة SSH ⇒ مخرجه الخامّ. على الـAPI يرمي.
  Future<String> ssh(String script);

  /// الاتّصال انكسر: مآل آخر أمرٍ مجهول.
  bool get broken;
  Future<void> close();
}

/// الطريق إلى الجهاز: أمرٌ بكلمات الـAPI ⇒ صفوفه، وهل انكسر (مآل آخر أمرٍ مجهول).
abstract class _Link implements RosLink {
  Future<List<Map<String, String>>> q(List<String> words);
}

class _ApiLink implements _Link {
  _ApiLink(this.c);
  final MikrotikBinaryClient c;
  @override
  String get via => 'API';
  @override
  bool get isSsh => false;
  @override
  Future<List<Map<String, String>>> q(List<String> words) => c.query(words);
  @override
  Future<List<Map<String, String>>> api(List<String> words) => c.query(words);
  @override
  Future<String> ssh(String script) => throw StateError('طريق الـAPI لا ينفّذ سكربتاً');
  @override
  bool get broken => c.isBroken;
  @override
  Future<void> close() => c.close();
}

/// ✅ جُرّب حيّاً (٢٥ ديسمبر، على سكترَي المالك الفارغين BaseBox 5 · 6.49.19 — هذا الكود عبر وسيطٍ): القراءة طابقت قراءة الـAPI
/// حرفاً؛ التسليح يردّ `START|ret=*0` والمهمّة تُقرأ بسكربتها كما هو؛ `set` بالمعرّف الداخليّ؛ يرجع وحده، ثبّت، ارجع الآن،
/// انقطاع التطبيق، تغييرٌ مجمّع بقائمة مسحٍ بمديين (الطرفيّة تكتبها «;»)، واسم شبكةٍ بحروفٍ خاصّة — كلّها نجحت، وكلّ قراءةٍ ~ربع ثانية.
///
/// SSH (أجهزةٌ أقفلت الـAPI — ٢٥ ديسمبر، «كلّ الممكن» من جدول المرحلة الثالثة): كلمات الأمر نفسها تُترجَم هنا إلى سكربتات
/// RouterOS **بحروفها** ([MikrotikRadioEdit.sshWlanScript] وأخواتها — تُطابَق في الاختبار وفي وسيط التجربة الحيّة).
/// - القراءات بترتيب حقولٍ يجعل ما قد يحوي «|» (اسم الشبكة، نصّ السكربت) **آخر** السطر، وتنتهي بسطر `END|…`: مخرجٌ بلا
///   هذه النهاية = جلسةٌ انقطعت لا «لا صفوف».
/// - كلّ كتابةٍ بعلامة نجاحٍ صريحة (`START|ok=1` أو `START|ret=`): غيابها مع نصّ خطأٍ من الجهاز = رفضٌ والاتّصال سليم،
///   وغيابها بلا نصّ، أو مهلةٌ، أو انقطاع = مآلٌ مجهول ([broken]).
class _SshLink implements _Link {
  _SshLink(this._sh);
  final RosSshShell _sh;
  bool _broken = false;

  @override
  String get via => 'SSH';
  @override
  bool get isSsh => true;
  @override
  bool get broken => _broken;
  @override
  Future<void> close() => _sh.close();
  @override
  Future<List<Map<String, String>>> api(List<String> words) => throw StateError('طريق SSH لا يحمل كلمات الـAPI');
  @override
  Future<String> ssh(String script) => _raw(script);

  Future<String> _raw(String script) async {
    if (_broken) throw MikrotikBinaryException('انقطعت جلسة SSH — يُعاد الاتّصال في القراءة التالية');
    try {
      return await _sh.run(script);
    } catch (e) {
      _broken = true;
      throw MikrotikBinaryException('انقطعت جلسة SSH ($e)');
    }
  }

  /// سطور `START|k=v|…|<last>=…` ⇒ صفوف؛ [last] يأخذ بقيّة السطر كما هي. بلا سطر [end] ⇒ الجلسة انقطعت.
  List<Map<String, String>> _rows(String out, {required String last, required String end}) {
    final lines = out.split(RegExp(r'\r?\n')).map((l) => l.trimRight()).toList();
    if (!lines.contains('END|$end')) {
      final err = lines.map((l) => l.trim()).firstWhere((l) => l.isNotEmpty && !l.startsWith('START|'), orElse: () => '');
      if (err.isNotEmpty && RegExp(r'(no such command|bad command name|syntax error|expected end of command|not enough permissions)', caseSensitive: false).hasMatch(err)) {
        throw MikrotikBinaryException(err.toLowerCase().contains('permission') ? err : 'no such command ($err)');
      }
      _broken = true;
      throw MikrotikBinaryException('لم يكتمل ردّ الجهاز عبر SSH');
    }
    final rows = <Map<String, String>>[];
    for (final line in lines) {
      if (!line.startsWith('START|')) continue;
      final cut = line.indexOf('|$last=');
      final head = cut < 0 ? line : line.substring(0, cut);
      final row = <String, String>{};
      for (final piece in head.split('|').skip(1)) {
        final eq = piece.indexOf('=');
        if (eq > 0) row[piece.substring(0, eq)] = piece.substring(eq + 1);
      }
      if (cut >= 0) row[last] = line.substring(cut + last.length + 2);
      rows.add(row);
    }
    return rows;
  }

  /// نتيجة كتابة: صفّ العلامة، أو خطأ الجهاز بنصّه، أو مآلٌ مجهول.
  List<Map<String, String>> _written(String out) {
    final m = RegExp(r'^START\|(ok|ret)=(.*)$', multiLine: true).firstMatch(out);
    if (m != null) {
      return [
        {m.group(1)!: m.group(2)!.trim()},
      ];
    }
    final err = out.split(RegExp(r'\r?\n')).map((l) => l.trim()).firstWhere((l) => l.isNotEmpty, orElse: () => '');
    if (err.isEmpty) {
      _broken = true;
      throw MikrotikBinaryException('لم يردّ الجهاز بنتيجة الأمر عبر SSH');
    }
    throw MikrotikBinaryException(err.length > 160 ? err.substring(0, 160) : err);
  }

  static MikrotikBinaryException _untranslatable(String cmd) => MikrotikBinaryException('no such command (SSH: $cmd)');

  @override
  Future<List<Map<String, String>>> q(List<String> words) async {
    final cmd = words.first;
    final p = routerOsParams(words);
    switch (cmd) {
      case '/interface/wireless/print':
        final rows = _rows(await _raw(MikrotikRadioEdit.sshWlanScript), last: 'ssid', end: 'wlan');
        for (final r in rows) {
          // قائمةٌ في السكربت تُكتب بـ«;» والـAPI بفاصلة — وبها تُعاد كتابتها
          r['scan-list'] = (r['scan-list'] ?? '').replaceAll(';', ',');
          // ما لا قيمة له لا يظهر في صفّ الـAPI أصلاً
          for (final k in const ['tx-power', 'master-interface', 'running', 'wireless-protocol']) {
            if ((r[k] ?? '').isEmpty) r.remove(k);
          }
        }
        return rows;
      case '/interface/wireless/monitor':
        final script = MikrotikRadioEdit.sshMonitorScript(p['numbers'] ?? '');
        if (script == null) throw _untranslatable(cmd);
        // مخرج الطرفيّة «مفتاح: قيمة» سطراً سطراً
        final row = <String, String>{};
        final kv = RegExp(r'^\s*([a-z0-9][a-z0-9.\-]*):\s?(.*)$');
        for (final line in (await _raw(script)).split(RegExp(r'\r?\n'))) {
          final m = kv.firstMatch(line.trimRight());
          if (m != null) row.putIfAbsent(m.group(1)!, () => m.group(2)!.trim());
        }
        if (row.isEmpty) return const [];
        final keep = (p['.proplist'] ?? '').split(',').where((k) => k.isNotEmpty).toSet();
        return [
          keep.isEmpty ? row : {for (final e in row.entries) if (keep.contains(e.key)) e.key: e.value},
        ];
      case '/system/scheduler/print':
        return _rows(await _raw(MikrotikRadioEdit.sshSchedScript), last: 'on-event', end: 'sched');
      case '/system/clock/print':
        return _rows(await _raw(MikrotikRadioEdit.sshClockScript), last: 'time', end: 'clock');
      case MikrotikRadioEdit.cmdArm:
        final script = MikrotikRadioEdit.sshArmScript(interval: p['interval'] ?? '', script: p['on-event'] ?? '', comment: p['comment'] ?? '');
        if (script == null || p['name'] != MikrotikRadioEdit.undoName) throw _untranslatable(cmd);
        return _written(await _raw(script));
      case MikrotikRadioEdit.cmdDisarm:
        final script = MikrotikRadioEdit.sshDisarmScript(p['.id'] ?? '');
        if (script == null) throw _untranslatable(cmd);
        return _written(await _raw(script));
      case MikrotikRadioEdit.cmdSet:
        final script = MikrotikRadioEdit.sshSetScript(p['.id'] ?? '', {
          for (final e in p.entries)
            if (e.key != '.id') e.key: e.value,
        });
        if (script == null) throw _untranslatable(cmd);
        return _written(await _raw(script));
    }
    // قائمة التردّدات المسموحة أمرٌ لا مصفوفة له في السكربت: الجهاز يحكم عند الكتابة
    throw _untranslatable(cmd);
  }
}

/// «تعديل إعدادات الراديو» على ميكروتك (RouterOS، حزمة wireless) عبر الـAPI الثنائيّ — أو SSH لمن أقفل الـAPI — المرحلة الثالثة
/// (٢٥ ديسمبر).
///
/// الترتيب الذي لا يُخالَف ([apply]):
/// 1. تُضاف مهمّةٌ مجدولة باسم [undoName] تعيد القيم القديمة ثمّ تحذف نفسها.
/// 2. تُقرأ من الجهاز: موجودةٌ، مفعّلة، نصّها نصّنا، وموعدها (`next-run`) داخل المهلة — وإلّا تُحذف ولا يُغيَّر شيء.
/// 3. عندها فقط يُرسل `set`.
/// «ثبّت» ([confirm]) = حذف المهمّة. «ارجع الآن» ([revert]) = `set` بالقديم ثمّ حذفها.
///
/// ⛔ أوامر الكتابة ثلاثةٌ وحدها ([writeCommands]) — `set` على الواجهة، وإضافة المهمّة وحذفها. الاختبار يثبّت ذلك.
/// ⛔ الـAPI وحده (كفحص الجوّ): صيغ SSH والويب لهذه الأوامر لم تُجرَّب. حزمة `wifi` (wave2) قائمةٌ أخرى — تُرفض باسمها.
/// ✅ جُرّب حيّاً (٢٥ ديسمبر، بكلمة المالك، على سكترَيه الفارغين BaseBox 5 · RouterOS 6.49.19 — هذا الكود نفسه عبر وسيطٍ):
/// المهمّة تُضاف فيردّ الجهاز `next-run` = لحظة الإضافة + المهلة بالضبط (وقتٌ فقط «06:07:00»، و`interval=1m30s`)؛ `set` يُطبَّق
/// في أقلّ من نصف ثانية والراديو على الجديد خلال خمس؛ عند الموعد السكربت يعيد القيم **ويحذف مهمّته بنفسه** بسياسة
/// `read,write` (لم تبقَ مرّةً — شبكة الأمان `run-count > 0` في [_pending] لم تُحتَج)؛ وانقطاع التطبيق بعد التطبيق لا يغيّر
/// شيئاً: رجع الجهاز وحده. ساعة الراوتر قد تكون خاطئةً تماماً (كانت 06:05 والوقت 17:51) — لذلك يُحسب الموعد بفرق ساعته هو.
/// اسم شبكةٍ بـ`' " \ $ ; [ ] { } ( ) ? # & | %` كُتب وأعاده سكربت التراجع حرفاً. الردود الملتقَطة في radio_edit_mikrotik_test.
/// توقيت أوّل تشغيلٍ مع ذلك لا يُفترض — يُقرأ `next-run` في كلّ مرّة (إصدارٌ آخر قد يختلف).
class MikrotikRadioEdit {
  MikrotikRadioEdit._(this._api, this._wanted);

  final _Link _api;
  final String? _wanted;

  /// الطريق الذي فُتحت به الجلسة: «API» أو «SSH».
  String get via => _api.via;
  String? _id;
  String _name = '';
  bool _closed = false;

  /// اسم المهمّة المجدولة — واحدةٌ للجهاز: تغييرٌ ثانٍ لا يبدأ قبل حسم الأوّل.
  static const undoName = 'ms-radio-undo';

  static const cmdSet = '/interface/wireless/set';
  static const cmdArm = '/system/scheduler/add';
  static const cmdDisarm = '/system/scheduler/remove';

  /// كلّ ما يُكتب على الجهاز.
  @visibleForTesting
  static const writeCommands = [cmdSet, cmdArm, cmdDisarm];

  static const _props =
      '.id,name,mode,disabled,running,frequency,channel-width,band,scan-list,tx-power,tx-power-mode,ssid,wireless-protocol,master-interface';
  static const _monProps = 'status,channel,registered-clients,wireless-protocol';
  static const _schedProps = '.id,name,next-run,interval,disabled,on-event,run-count';

  // ─────────────── سكربتات SSH (بحروفها — تُطابَق في الاختبار وفي وسيط التجربة الحيّة) ───────────────

  /// واجهات الوايرلس: الحقول التي يقرؤها المحرّك، واسم الشبكة **آخرها** (قد يحوي «|»)، ثمّ سطر النهاية.
  static const sshWlanScript = r':foreach i in=[/interface wireless find] do={:local r [/interface wireless get $i]; '
      r':put ("START|.id=" . $i . "|name=" . ($r->"name") . "|mode=" . ($r->"mode") . "|disabled=" . ($r->"disabled") . '
      r'"|running=" . ($r->"running") . "|frequency=" . ($r->"frequency") . "|channel-width=" . ($r->"channel-width") . '
      r'"|band=" . ($r->"band") . "|scan-list=" . [:tostr ($r->"scan-list")] . "|tx-power=" . ($r->"tx-power") . '
      r'"|tx-power-mode=" . ($r->"tx-power-mode") . "|wireless-protocol=" . ($r->"wireless-protocol") . '
      r'"|master-interface=" . ($r->"master-interface") . "|ssid=" . ($r->"ssid"))}; :put "END|wlan"';

  /// مهمّة التراجع (باسمها وحده) وسكربتها آخر السطر، ثمّ سطر النهاية.
  static const sshSchedScript = r':foreach i in=[/system scheduler find name="' '$undoName' r'"] do={:local r [/system scheduler get $i]; '
      r':put ("START|.id=" . $i . "|name=" . ($r->"name") . "|next-run=" . ($r->"next-run") . "|interval=" . ($r->"interval") . '
      r'"|disabled=" . ($r->"disabled") . "|run-count=" . ($r->"run-count") . "|on-event=" . ($r->"on-event"))}; :put "END|sched"';

  static const sshClockScript = ':put ("START|time=" . [/system clock get time]); :put "END|clock"';

  /// حال الراديو كما تطبعه الطرفيّة («مفتاح: قيمة»). null لاسم واجهةٍ لا يُكتب بأمان.
  @visibleForTesting
  static String? sshMonitorScript(String iface) =>
      RegExp(r'^[A-Za-z0-9_.\-]{1,40}$').hasMatch(iface) ? '/interface wireless monitor "$iface" once' : null;

  static String _rq(String v) => '"${v.replaceAll(r'\', r'\\').replaceAll('"', r'\"').replaceAll(r'$', r'\$')}"';

  /// إضافة مهمّة التراجع ثمّ معرّفها. null لما لا يُكتب بأمان.
  @visibleForTesting
  static String? sshArmScript({required String interval, required String script, required String comment}) {
    if (!RegExp(r'^\d{2}:\d{2}:\d{2}$').hasMatch(interval)) return null;
    if (script.isEmpty || !RegExp(r'^[\x20-\x7E]*$').hasMatch(script) || !RegExp(r'^[\x20-\x7E]*$').hasMatch(comment)) return null;
    return '/system scheduler add name="$undoName" interval=$interval on-event=${_rq(script)} policy=read,write comment=${_rq(comment)}; '
        ':put ("START|ret=" . [/system scheduler find name="$undoName"])';
  }

  @visibleForTesting
  static String? sshDisarmScript(String id) =>
      RegExp(r'^\*[0-9A-Fa-f]{1,8}$').hasMatch(id) ? '/system scheduler remove $id; :put "START|ok=1"' : null;

  /// `set` على الواجهة بمعرّفها الداخليّ ثمّ علامة النجاح — الخطأ يوقف السكربت قبل العلامة ويُطبع نصّه.
  @visibleForTesting
  static String? sshSetScript(String id, Map<String, String> kv) {
    if (!RegExp(r'^\*[0-9A-Fa-f]{1,8}$').hasMatch(id) || kv.isEmpty) return null;
    final parts = <String>[];
    for (final e in kv.entries) {
      if (!RegExp(r'^[a-z][a-z\-]{1,30}$').hasMatch(e.key)) return null;
      final q = quote(e.value);
      if (q == null) return null;
      parts.add('${e.key}=$q');
    }
    return '/interface wireless set $id ${parts.join(' ')}; :put "START|ok=1"';
  }

  /// يفتح جلسة SSH على الجهاز — يُستبدل في الاختبار وفي التجربة الحيّة. null = لم يصل ([reached] false) أو رُفض الدخول.
  @visibleForTesting
  static Future<RosSshShell?> Function({
    required String ip,
    required int port,
    required String user,
    required String pass,
    required Duration timeout,
    required void Function(bool reached, bool auth) onFail,
  }) sshConnect = _sshConnect;

  static Future<RosSshShell?> _sshConnect({
    required String ip,
    required int port,
    required String user,
    required String pass,
    required Duration timeout,
    required void Function(bool reached, bool auth) onFail,
  }) async {
    final ch = SshRouterOsChannel(host: ip, port: port, user: user, pass: pass, timeout: timeout);
    try {
      await ch.open();
      return (run: (String script) => ch.runRaw(script), close: ch.close);
    } on MikrotikBinaryException catch (e) {
      await ch.close();
      onFail(true, e.code == 'auth');
      return null;
    } catch (e) {
      await ch.close();
      onFail(!'$e'.contains('refused') && !'$e'.contains('timed out') && !'$e'.contains('No route'), false);
      return null;
    }
  }

  /// المهلة الافتراضيّة قبل أن يرجع الجهاز وحده.
  static const undoAfterDefault = Duration(seconds: 90);

  /// أقلّ مهلةٍ تُقبل (تحت هذا قد يرجع قبل أن يعود المتّصلون أصلاً) وأطولها.
  static const undoAfterMin = Duration(seconds: 45);
  static const undoAfterMax = Duration(minutes: 10);

  @visibleForTesting
  static MikrotikBinaryClient Function(String ip, int port, String user, String pass, Duration timeout) clientFactory = _client;

  static MikrotikBinaryClient _client(String ip, int port, String user, String pass, Duration timeout) =>
      MikrotikBinaryClient(host: ip, port: port, user: user, pass: pass, timeout: timeout);

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @visibleForTesting
  static void resetForTest() {
    clientFactory = _client;
    sshConnect = _sshConnect;
    clock = DateTime.now;
  }

  /// يفتح جلسةً على الجهاز. [iface] الراديو المطلوب (وإلّا أوّل نقطة وصولٍ غير افتراضيّة، ثمّ أوّل راديو).
  ///
  /// الطريق: المسجَّل للجهاز أوّلاً (الـAPI، أو SSH لجهازٍ سُجّل به)، وحين **لا يُفتح منفذه** (مقفلٌ أو لا يردّ) يُجرَّب الآخر
  /// بالحساب نفسه — كما تفعل قراءة الجهاز. رفض الدخول لا يُتبَع بطريقٍ آخر (كلمة السرّ واحدة).
  static Future<MikrotikRadioEdit> open({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
    String? iface,
    Duration timeout = const Duration(seconds: 8),
  }) async =>
      MikrotikRadioEdit._(await _openLink(ip: ip, protocol: protocol, apiPort: apiPort, creds: creds, timeout: timeout), iface);

  /// الطريق نفسه لعمليّةٍ أخرى على الراوتر (نسخة احتياطيّة، منافذ، جلسات) — بالحساب نفسه وبالترتيب نفسه. [apiOnly] لعمليّةٍ
  /// كُتبت بكلمات الـAPI وحدها: لا يُجرَّب SSH أصلاً (ولو سُجّل الجهاز به)، ومنفذ API مقفل يُقال بسببه.
  static Future<RosLink> openLink({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
    Duration timeout = const Duration(seconds: 8),
    bool apiOnly = false,
  }) =>
      _openLink(ip: ip, protocol: protocol, apiPort: apiPort, creds: creds, timeout: timeout, apiOnly: apiOnly);

  static Future<_Link> _openLink({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
    required Duration timeout,
    bool apiOnly = false,
  }) async {
    if (protocol == 'snmp') throw RadioEditException('التعديل يحتاج الـAPI أو SSH — SNMP للقراءة فقط', code: 'unsupported');
    final user = (creds['user'] ?? '').toString();
    final pass = (creds['pass'] ?? '').toString();
    if (user.isEmpty) throw RadioEditException('لم يتم إعداد بيانات الدخول للجهاز', code: 'auth');
    final ssh = protocol == 'ssh';
    final apiAt = MikrotikAirScan.apiPortOf(protocol: protocol, apiPort: apiPort);
    final sshAt = ssh ? (apiPort ?? 22) : 22;

    Future<_Link?> viaApi({required void Function(bool refused) onDown}) async {
      final api = clientFactory(ip, apiAt, user, pass, timeout);
      try {
        try {
          await api.connect();
        } catch (e) {
          onDown(e.toString().contains('refused'));
          await api.close();
          return null;
        }
        try {
          await api.login();
        } on MikrotikBinaryException catch (e) {
          throw RadioEditException(e.code == 'auth' ? 'اسم المستخدم أو كلمة المرور خاطئة' : e.message, code: e.code == 'auth' ? 'auth' : 'net');
        }
        return _ApiLink(api);
      } on RadioEditException {
        try {
          await api.close();
        } catch (_) {}
        rethrow;
      }
    }

    Future<_Link?> viaSsh() async {
      var auth = false;
      final sh = await sshConnect(ip: ip, port: sshAt, user: user, pass: pass, timeout: timeout, onFail: (reached, a) => auth = a);
      if (sh != null) return _SshLink(sh);
      if (auth) throw RadioEditException('اسم المستخدم أو كلمة المرور خاطئة', code: 'auth');
      return null;
    }

    var refused = false;
    if (apiOnly) {
      final api = await viaApi(onDown: (r) => refused = r);
      if (api != null) return api;
      throw RadioEditException(
          refused ? 'هذه العمليّة تحتاج منفذ الـAPI ($apiAt) مفتوحاً على الجهاز (IP ← Services ← api)' : 'تعذّر الوصول إلى الجهاز عبر الـAPI ($apiAt) — تأكّد أنّك على شبكته',
          code: refused ? 'unsupported' : 'net');
    }
    final link = ssh ? (await viaSsh() ?? await viaApi(onDown: (r) => refused = r)) : (await viaApi(onDown: (r) => refused = r) ?? await viaSsh());
    if (link == null) {
      throw RadioEditException(
          refused
              ? 'التعديل يحتاج منفذ الـAPI ($apiAt) أو SSH مفتوحاً على الجهاز (IP ← Services)'
              : 'تعذّر الوصول إلى الجهاز عبر الـAPI ($apiAt) وSSH — تأكّد أنّك على شبكته',
          code: 'net');
    }
    return link;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _api.close();
    } catch (_) {}
  }

  static bool _true(String? v) => (v ?? '').toLowerCase() == 'true';

  static String _clean(String msg) => msg.replaceAll(RegExp(r'\s+'), ' ').trim();

  static bool _isPerm(String msg) => msg.toLowerCase().contains('not enough permissions');

  static RadioEditException _permError() =>
      RadioEditException('حساب الجهاز المحفوظ للقراءة فقط — التعديل يحتاج حساباً له صلاحيّة الكتابة (write) على الراوتر', code: 'perm');

  /// «16:42:37» · «dec/25/2026 16:42:37» · «2026-12-25 16:42:37» ⇒ ثواني اليوم، أو null.
  @visibleForTesting
  static int? secondsOfDay(String? v) {
    final m = RegExp(r'(\d{1,2}):(\d{2}):(\d{2})\s*$').firstMatch((v ?? '').trim());
    if (m == null) return null;
    final h = int.parse(m.group(1)!), mi = int.parse(m.group(2)!), s = int.parse(m.group(3)!);
    if (h > 23 || mi > 59 || s > 59) return null;
    return h * 3600 + mi * 60 + s;
  }

  static String _hms(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final s = d.inSeconds;
    return '${two(s ~/ 3600)}:${two((s % 3600) ~/ 60)}:${two(s % 60)}';
  }

  /// قيمةٌ داخل سكربت RouterOS بين علامتَي تنصيص. null لما لا يُكتب بأمان (حرف تحكّمٍ أو غير ASCII).
  @visibleForTesting
  static String? quote(String v) {
    if (!RegExp(r'^[\x20-\x7E]*$').hasMatch(v)) return null;
    return '"${v.replaceAll(r'\', r'\\').replaceAll('"', r'\"').replaceAll(r'$', r'\$')}"';
  }

  /// سكربت التراجع: يعيد [undo] على [iface] ثمّ يحذف المهمّة نفسها. null حين قيمةٌ لا تُكتب بأمان.
  @visibleForTesting
  static String? undoScript(String iface, Map<String, String> undo) {
    if (!RegExp(r'^[A-Za-z0-9_.\-]{1,40}$').hasMatch(iface) || undo.isEmpty) return null;
    final parts = <String>[];
    for (final e in undo.entries) {
      if (!RegExp(r'^[a-z][a-z\-]{1,30}$').hasMatch(e.key)) return null;
      final q = quote(e.value);
      if (q == null) return null;
      parts.add('${e.key}=$q');
    }
    return '/interface wireless set [find where name="$iface"] ${parts.join(' ')}; /system scheduler remove [find where name="$undoName"]';
  }

  /// عكس [undoScript]: القيم التي يعيدها سكربتٌ كتبناه نحن (لتغييرٍ سابق وُجد مسلَّحاً). {} لما ليس بصيغتنا.
  @visibleForTesting
  static Map<String, String> parseUndoScript(String script) {
    final m = RegExp(r'^/interface wireless set \[find where name="[A-Za-z0-9_.\-]{1,40}"\] (.+); /system scheduler remove ').firstMatch(script.trim());
    if (m == null) return const {};
    final out = <String, String>{};
    for (final kv in RegExp(r'([a-z][a-z\-]{1,30})="((?:[^"\\]|\\.)*)"').allMatches(m.group(1)!)) {
      out[kv.group(1)!] = kv.group(2)!.replaceAllMapped(RegExp(r'\\(.)'), (x) => x.group(1)!);
    }
    return out;
  }

  Future<List<Map<String, String>>> _q(List<String> words) => _api.q(words);

  /// يقرأ إعداد الراديو وحاله. [full] يضيف ما لا يلزم كلّ نبضة: التردّدات المسموحة.
  Future<RadioEditState> read({bool full = true}) async {
    final List<Map<String, String>> rows;
    try {
      rows = await _q(['/interface/wireless/print', '=.proplist=$_props']);
    } on MikrotikBinaryException catch (e) {
      if (e.message.contains('no such command')) {
        throw RadioEditException('التعديل يعمل على واجهات wireless (RouterOS 6 وحزمة wireless في 7) — هذا الجهاز بلاها', code: 'unsupported');
      }
      rethrow;
    }
    final real = [for (final w in rows) if ((w['name'] ?? '').isNotEmpty && (w['master-interface'] ?? '').isEmpty) w];
    if (real.isEmpty) throw RadioEditException('لا راديو على هذا الجهاز', code: 'unsupported');
    Map<String, String>? row;
    if (_id != null) row = real.where((w) => w['.id'] == _id).firstOrNull;
    row ??= real.where((w) => w['name'] == _wanted).firstOrNull;
    row ??= real.where((w) => !_true(w['disabled']) && MikrotikWireless.apMode(w['mode'] ?? '')).firstOrNull;
    row ??= real.where((w) => !_true(w['disabled'])).firstOrNull ?? real.first;
    _id = row['.id'];
    _name = row['name'] ?? '';
    if ((_id ?? '').isEmpty) throw RadioEditException('لم يُقرأ معرّف الواجهة من الجهاز', code: 'unsupported');

    var mon = const <String, String>{};
    try {
      final r = await _q(['/interface/wireless/monitor', '=numbers=$_name', '=once=', '=.proplist=$_monProps']);
      if (r.isNotEmpty) mon = r.first;
    } on MikrotikBinaryException {/* حالٌ مجهول */}

    final isAp = MikrotikWireless.apMode(row['mode'] ?? '');
    // المتّصلون: على الواجهة وواجهاتها الافتراضيّة؛ واحدةٌ بلا رقم ⇒ مجهول
    int? clients = MikrotikWireless.countOrNull(mon['registered-clients']);
    if (isAp && clients != null) {
      for (final v in rows) {
        if (v['master-interface'] != _name || _true(v['disabled'])) continue;
        try {
          final r = await _q(['/interface/wireless/monitor', '=numbers=${v['name']}', '=once=', '=.proplist=registered-clients']);
          final k = r.isEmpty ? null : MikrotikWireless.countOrNull(r.first['registered-clients']);
          if (k == null) {
            clients = null;
            break;
          }
          clients = clients! + k;
        } on MikrotikBinaryException {
          clients = null;
          break;
        }
      }
    }

    var allowed = const <int>[];
    if (full) {
      try {
        final r = await _q(['/interface/wireless/info/allowed-channels', '=interface=$_name']);
        if (r.isNotEmpty) {
          final set = <int>{};
          for (final piece in (r.first['channels'] ?? r.first.values.join(',')).split(',')) {
            final f = int.tryParse(piece.trim().split('/').first);
            if (f != null && f > 2000 && f < 8000) set.add(f);
          }
          allowed = set.toList()..sort();
        }
      } on MikrotikBinaryException {/* الجهاز يحكم */}
    }

    final width = (row['channel-width'] ?? '').trim();
    final freq = int.tryParse((row['frequency'] ?? '').trim());
    final cfgBand = freq == null ? null : RadioBand.fromMikrotikConfig(freq, width);
    final mode = (row['tx-power-mode'] ?? 'default').trim();
    final status = (mon['status'] ?? '').toLowerCase();
    return RadioEditState(
      kind: RadioEditKind.routerOs,
      iface: _name,
      isAp: isAp,
      raw: Map.unmodifiable(row),
      freqMhz: freq,
      widthMhz: RadioBand.mikrotikWidth(width),
      blocksBelow: cfgBand == null || !cfgBand.exact ? null : ((cfgBand.controlMhz - 10 - cfgBand.lowMhz) / 20).round(),
      txPower: mode == 'default' || mode.isEmpty ? null : int.tryParse((row['tx-power'] ?? '').trim()),
      ssid: row['ssid'] ?? '',
      scanList: (row['scan-list'] ?? '').trim(),
      clients: isAp ? clients : null,
      running: status.isNotEmpty ? !status.contains('disabled') : _true(row['running']),
      protocol: (mon['wireless-protocol'] ?? row['wireless-protocol'] ?? '').trim(),
      liveBand: RadioBand.fromMikrotikChannel(mon['channel']),
      allowedFreqs: allowed,
      // حزمة wireless: 5 و10 و20 دائماً؛ 40 و80 يحكم بهما band (المخطّط يرفض ما لا يوافقه)
      widths: const [5, 10, 20, 40, 80],
      pending: await _pending(),
    );
  }

  /// المهمّة المسلَّحة على الجهاز الآن، أو null.
  Future<RadioPending?> _pending() async {
    final List<Map<String, String>> rows;
    try {
      rows = await _q(['/system/scheduler/print', '?name=$undoName', '=.proplist=$_schedProps']);
    } on MikrotikBinaryException {
      return null;
    }
    // الاسم يُفحص هنا أيضاً: طريقٌ يتجاهل فلتر «?name=» يعيد مهامّ الراوتر كلّها — ومهامّ المالك ليست تراجعنا
    final mine = [for (final x in rows) if (x['name'] == undoName && (x['.id'] ?? '').isNotEmpty) x];
    if (mine.isEmpty) return null;
    final r = mine.first;
    // مهمّةٌ عملت وبقيت (لم تحذف نفسها): أعادت الإعداد القديم، وبقاؤها يعيده كلّ مهلة فوق أيّ تغييرٍ لاحق ⇒ تُحذف ولا تُعدّ معلّقة
    if ((int.tryParse((r['run-count'] ?? '').trim()) ?? 0) > 0) {
      await _disarmQuietly();
      return null;
    }
    return RadioPending(token: r['.id']!, deadline: await _deadline(r['next-run']), undo: parseUndoScript(r['on-event'] ?? ''));
  }

  /// موعد المهمّة بساعة الهاتف: الفرق بين `next-run` وساعة الراوتر. null لما لا يُقرأ أو أبعد من ساعة.
  Future<DateTime?> _deadline(String? nextRun) async {
    final at = secondsOfDay(nextRun);
    if (at == null) return null;
    try {
      final c = await _q(['/system/clock/print', '=.proplist=time']);
      final now = secondsOfDay(c.isEmpty ? null : c.first['time']);
      if (now == null) return null;
      final left = (at - now + 86400) % 86400;
      if (left > 3600) return null;
      return clock().add(Duration(seconds: left));
    } on MikrotikBinaryException {
      return null;
    }
  }

  /// يسلّح التراجع ثمّ يطبّق [plan]. يرمي [RadioEditException] حين لم يُغيَّر شيء، و[RadioLinkLost] حين انقطع الاتّصال بعد التسليح.
  Future<RadioPending> apply(RadioPlan plan, {Duration undoAfter = undoAfterDefault}) async {
    if (plan.kind != RadioEditKind.routerOs || plan.isEmpty) throw RadioEditException('لا تغيير يُطبَّق');
    if (_id == null || plan.iface != _name) throw RadioEditException('اقرأ إعداد الراديو قبل التعديل');
    if (undoAfter < undoAfterMin || undoAfter > undoAfterMax) throw RadioEditException('مهلة التراجع خارج المدى');
    final script = undoScript(_name, plan.undo);
    if (script == null) {
      throw RadioEditException('اسم الواجهة أو قيمةٌ في إعدادها بحروفٍ لا تدخل سكربت التراجع بأمان — عدّل من صفحة الجهاز', code: 'unsupported');
    }
    if (await _pending() != null) {
      throw RadioEditException('على الجهاز تغييرٌ سابق لم يُثبَّت — ثبّته أو أرجعه أوّلاً', code: 'refused');
    }

    // ١) التسليح
    final String token;
    try {
      final r = await _q([cmdArm, '=name=$undoName', '=interval=${_hms(undoAfter)}', '=on-event=$script', '=policy=read,write', '=comment=MyServices: radio change auto-undo']);
      token = r.isEmpty ? '' : (r.first['ret'] ?? '');
    } on MikrotikBinaryException catch (e) {
      if (_isPerm(e.message)) throw _permError();
      throw RadioEditException('رفض الجهاز تسليح التراجع — لم يُغيَّر شيء: ${_clean(e.message)}', code: 'refused');
    }

    // ٢) يُقرأ من الجهاز قبل أيّ تغيير
    RadioPending? armed;
    try {
      final rows = await _q(['/system/scheduler/print', '?name=$undoName', '=.proplist=$_schedProps']);
      final mine = [for (final x in rows) if (x['name'] == undoName) x];
      final r = mine.length == 1 ? mine.first : null;
      final deadline = r == null ? null : await _deadline(r['next-run']);
      final left = deadline?.difference(clock());
      final ok = r != null &&
          (token.isEmpty || r['.id'] == token) &&
          !_true(r['disabled']) &&
          (r['on-event'] ?? '') == script &&
          left != null &&
          left >= const Duration(seconds: 20) &&
          left <= undoAfter + const Duration(seconds: 15);
      if (ok) armed = RadioPending(token: r['.id']!, deadline: deadline, undo: Map.unmodifiable(plan.undo));
    } on MikrotikBinaryException {/* لم يتأكّد ⇒ لا تغيير */}
    if (armed == null) {
      await _disarmQuietly();
      throw RadioEditException('الجهاز لم يسلّح التراجع كما طُلب — لم يُغيَّر شيء', code: 'unsupported');
    }

    // ٣) التغيير
    try {
      await _q([cmdSet, '=.id=$_id', for (final e in plan.set.entries) '=${e.key}=${e.value}']);
    } on MikrotikBinaryException catch (e) {
      // اتّصالٌ انكسر (مهلةٌ أو انقطاع): لا يُعرف هل طُبّق — التراجع مسلَّحٌ والجهاز يرجع وحده
      if (_api.broken) throw RadioLinkLost(armed);
      // `!trap` والاتّصال سليم: الجهاز رفض القيمة ولم يغيّر شيئاً ⇒ يُلغى التسليح
      await _disarmQuietly();
      if (_isPerm(e.message)) throw _permError();
      throw RadioEditException('رفض الجهاز التعديل — لم يُغيَّر شيء: ${_clean(e.message)}', code: 'refused');
    } catch (_) {
      throw RadioLinkLost(armed);
    }
    return armed;
  }

  Future<void> _disarmQuietly() async {
    try {
      final rows = await _q(['/system/scheduler/print', '?name=$undoName', '=.proplist=.id,name']);
      for (final r in rows) {
        // ⛔ لا يُحذف إلّا ما اسمه اسم مهمّتنا — صفٌّ بلا اسم (أو باسمٍ آخر) ليس لنا ولو أعاده الجهاز
        if (r['name'] == undoName && (r['.id'] ?? '').isNotEmpty) await _q([cmdDisarm, '=.id=${r['.id']}']);
      }
    } catch (_) {}
  }

  /// «ثبّت»: يُلغى التراجع. يرمي بـ`expired` حين سبقته المهلة (الجهاز رجع وحده).
  Future<void> confirm(RadioPending p) async {
    try {
      await _q([cmdDisarm, '=.id=${p.token}']);
    } on MikrotikBinaryException catch (e) {
      if (e.message.toLowerCase().contains('no such item')) {
        throw RadioEditException('انتهت المهلة قبل التثبيت — رجع الجهاز لإعداده السابق', code: 'expired');
      }
      if (_isPerm(e.message)) throw _permError();
      throw RadioEditException('تعذّر التثبيت: ${_clean(e.message)}');
    }
    if (await _pending() != null) throw RadioEditException('لم يُلغَ التراجع على الجهاز — أعد «ثبّت»');
  }

  /// «ارجع الآن»: القيم القديمة ثمّ حذف المهمّة. حين لا تُعرف القيم (تغييرٌ سابق بسكربتٍ ليس بصيغتنا) يُرمى خطأ.
  Future<void> revert(RadioPending p) async {
    if (p.undo.isEmpty) throw RadioEditException('لا تُعرف القيم السابقة لهذا التغيير — انتظر رجوع الجهاز وحده');
    if (_id == null) throw RadioEditException('اقرأ إعداد الراديو قبل الرجوع');
    try {
      await _q([cmdSet, '=.id=$_id', for (final e in p.undo.entries) '=${e.key}=${e.value}']);
    } on MikrotikBinaryException catch (e) {
      if (_isPerm(e.message)) throw _permError();
      throw RadioEditException('تعذّر الرجوع الآن — الجهاز يرجع وحده عند انتهاء المهلة: ${_clean(e.message)}');
    }
    try {
      await _q([cmdDisarm, '=.id=${p.token}']);
    } on MikrotikBinaryException {/* حذفت نفسها */}
  }
}
