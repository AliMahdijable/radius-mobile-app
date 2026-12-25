import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/radio_band.dart';
import '../models/radio_edit.dart';
import 'mikrotik_air_scan.dart' show MikrotikAirScan;
import 'mikrotik_api.dart';
import 'mikrotik_binary_api.dart';

/// انقطع الاتّصال بالجهاز **بعد** تسليح التراجع (أثناء التطبيق أو بعده): لا يُعرف هل طُبّق — والجهاز يرجع وحده عند
/// [pending] ما لم يُثبَّت. ليس فشلاً: المنادي يعرض العدّ ويحاول الاتّصال من جديد.
class RadioLinkLost implements Exception {
  RadioLinkLost(this.pending);
  final RadioPending pending;
  @override
  String toString() => 'انقطع الاتّصال بالجهاز بعد تسليح التراجع';
}

/// «تعديل إعدادات الراديو» على ميكروتك (RouterOS، حزمة wireless) عبر الـAPI الثنائيّ — المرحلة الثالثة (٢٥ ديسمبر).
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

  final MikrotikBinaryClient _api;
  final String? _wanted;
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
    clock = DateTime.now;
  }

  /// يفتح جلسةً على الجهاز. [iface] الراديو المطلوب (وإلّا أوّل نقطة وصولٍ غير افتراضيّة، ثمّ أوّل راديو).
  static Future<MikrotikRadioEdit> open({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
    String? iface,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (protocol == 'snmp') throw RadioEditException('التعديل يحتاج الـAPI — SNMP للقراءة فقط', code: 'unsupported');
    final user = (creds['user'] ?? '').toString();
    if (user.isEmpty) throw RadioEditException('لم يتم إعداد بيانات الدخول للجهاز', code: 'auth');
    final port = MikrotikAirScan.apiPortOf(protocol: protocol, apiPort: apiPort);
    final api = clientFactory(ip, port, user, (creds['pass'] ?? '').toString(), timeout);
    try {
      try {
        await api.connect();
      } catch (e) {
        final refused = e.toString().contains('refused');
        throw RadioEditException(
            refused
                ? 'التعديل يحتاج منفذ الـAPI ($port) مفتوحاً على الجهاز (IP ← Services ← api)'
                : 'تعذّر الوصول لمنفذ الـAPI ($port) — تأكّد أنّك على شبكة الجهاز',
            code: 'net');
      }
      try {
        await api.login();
      } on MikrotikBinaryException catch (e) {
        throw RadioEditException(e.code == 'auth' ? 'اسم المستخدم أو كلمة المرور خاطئة' : e.message, code: e.code == 'auth' ? 'auth' : 'net');
      }
      return MikrotikRadioEdit._(api, iface);
    } catch (_) {
      try {
        await api.close();
      } catch (_) {}
      rethrow;
    }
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

  Future<List<Map<String, String>>> _q(List<String> words) => _api.query(words);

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
      if (_api.isBroken) throw RadioLinkLost(armed);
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
