import 'package:flutter/foundation.dart';

import '../models/radio_edit.dart' show RadioEditException;
import 'mikrotik_binary_api.dart';
import 'mikrotik_radio_edit.dart';

/// واجهةٌ على الراوتر (منفذ Ethernet أو راديو) كما يلزم لتعطيلها وتشغيلها.
@immutable
class RosPort {
  const RosPort({required this.id, required this.name, this.type = '', this.disabled = false, this.running = false, this.comment = '', this.poeOut});

  /// معرّفها الداخليّ على الجهاز (`*5`).
  final String id;
  final String name;

  /// `ether` · `wlan` · `wifi` · `cap` …
  final String type;
  final bool disabled;

  /// عليها وصلةٌ قائمة الآن.
  final bool running;
  final String comment;

  /// إعداد تغذية الـPoE للمنفذ (`auto-on` · `forced-on` · `off`)؛ null = منفذٌ بلا PoE.
  final String? poeOut;

  bool get isEthernet => type == 'ether';

  /// منفذٌ يغذّي جهازاً الآن (فلتغذيته معنى أن يُعاد تشغيلها).
  bool get feedsPoe => poeOut != null && poeOut != 'off';
}

/// منفذٌ معطَّل **تجربةً**: يعود وحده عند [deadline] ما لم يُثبَّت.
@immutable
class RosPortPending {
  const RosPortPending({required this.token, required this.port, this.deadline});

  /// معرّف المهمّة المجدولة على الجهاز.
  final String token;

  /// اسم المنفذ الذي تعيد المهمّة تشغيله ('' لمهمّةٍ بصيغةٍ ليست صيغتنا).
  final String port;

  /// بساعة الهاتف؛ null = مسلَّحٌ ولم يُعرف موعده.
  final DateTime? deadline;

  Duration? remaining(DateTime now) => deadline == null ? null : (deadline!.isBefore(now) ? Duration.zero : deadline!.difference(now));
}

@immutable
class RosPortsState {
  const RosPortsState({required this.ports, this.pending});
  final List<RosPort> ports;
  final RosPortPending? pending;

  RosPort? byName(String name) => ports.where((p) => p.name == name).firstOrNull;
}

/// انقطع الاتّصال بالراوتر **بعد** تسليح رجوع المنفذ (المنفذ المعطَّل كان طريقنا إليه، أو انقطع الاتّصال لسببٍ آخر): لا يُعرف هل
/// عُطّل — والمنفذ يعود وحده عند [pending] ما لم يُثبَّت.
class PortLinkLost implements Exception {
  PortLinkLost(this.pending);
  final RosPortPending pending;
  @override
  String toString() => 'انقطع الاتّصال بالراوتر بعد تسليح رجوع المنفذ';
}

/// ما تحتاجه شاشة المنافذ من الجهاز — يُستبدل في اختبار الشاشة.
abstract class RouterPortsSession {
  Future<RosPortsState> read();

  /// يسلّح رجوع المنفذ ثمّ يعطّله. يرمي [RadioEditException] حين لم يُغيَّر شيء، و[PortLinkLost] حين انقطع الاتّصال بعد التسليح.
  Future<RosPortPending> disable(RosPort p);
  Future<void> confirm(RosPortPending p);
  Future<void> revert(RosPortPending p);

  /// تشغيل منفذٍ معطَّل — لا يقطع طريقاً فلا تجربة له.
  Future<void> enable(RosPort p);

  /// قطع تغذية الـPoE عن المنفذ ثوانيَ ثمّ إعادتها — الراوتر نفسه يعيدها.
  Future<void> poeCycle(RosPort p);
  Future<void> close();
}

/// «منافذ الراوتر» على ميكروتك (٢٦ ديسمبر — السطر ٧ من جدول تعديل الأجهزة): تعطيل منفذٍ **تجربةً ترجع وحدها**، تشغيل منفذٍ معطَّل،
/// وإعادة تشغيل تغذية الـPoE عن منفذ (جهازٌ معلَّق على البرج يُعاد تشغيله بلا صعود).
///
/// القاعدة نفسها التي قام عليها تعديل الراديو: **لا تعطيل بلا رجوعٍ مسلَّحٍ على الجهاز نفسه قبله** — الوكيل قد يصل الراوتر من المنفذ
/// الذي يعطّله، وعندها لا أحد يصل ليصلح؛ فمهمّةٌ مجدولة ([undoName]) تعيد تشغيل المنفذ ثمّ تحذف نفسها، تُضاف وتُقرأ **قبل** التعطيل.
/// «ثبّت» = حذف المهمّة (يبقى معطَّلاً). «شغّله الآن» = تشغيله ثمّ حذفها. إعادة تشغيل الـPoE أمرٌ واحد يعيد الراوتر به التغذية
/// وحده بعد مدّته — فلا يبقى المنفذ بلا تغذية ولو انقطع اتّصالنا.
///
/// ⛔ أوامر الكتابة أربعةٌ وحدها ([writeCommands]). الاختبار يثبّت ذلك.
/// ⛔ الـAPI وحده: طريق SSH لهذه الأوامر لم يُكتب بعد (يُقال للوكيل).
///
/// ✅ جُرّب حيّاً (٢٦ ديسمبر، بكلمة المالك، على سكتره الفارغ BaseBox 5 · RouterOS 6.49.19 — واجهته الافتراضيّة الفارغة؛ هذا الكود
/// نفسه عبر وسيطٍ يرفض كلّ ما عداها ويتأكّد بنفسه من الرجوع المسلَّح على الجهاز قبل كلّ تعطيل): ١٩ كتابة بلا رفض — تعطيلٌ ثمّ
/// «شغّله الآن»؛ «ثبّت» والمثبَّت باقٍ بعد الموعد ثمّ تشغيله؛ **رجوعٌ وحده عند الموعد** والمهمّة حذفت نفسها؛ والرجوع والاتّصال
/// مغلق (لا أحد متّصل بالراوتر). حقائق: `next-run` وقتٌ بلا تاريخ («16:38:28») وساعة الراوتر خاطئةٌ بسنوات ⇒ الموعد بالفرق
/// (٨٨–٨٩ ث من ٩٠)؛ استعلام «أو» يعيده الراوتر مصفّى؛ التسليح يردّ `ret=*0`؛ القراءة الكاملة ~٠٫٤٥ ث والتعطيل كلّه ~١٫٣ ث.
/// ⛔ لم يُجرَّب: منفذ Ethernet عليه وصلة (الأمر نفسه)، RouterOS 7، وإعادة تشغيل الـPoE (لا جهاز PoE عند المالك) ⇒
/// `poe:routeros` مغلقةٌ بالخادم حتى تُجرَّب.
class MikrotikPorts implements RouterPortsSession {
  MikrotikPorts._(this._l);
  final RosLink _l;

  /// اسم المهمّة المجدولة — واحدةٌ للجهاز: تعطيلٌ ثانٍ لا يبدأ قبل حسم الأوّل. غير مهمّة الراديو (`ms-radio-undo`).
  static const undoName = 'ms-port-undo';

  static const cmdSet = '/interface/set';
  static const cmdArm = '/system/scheduler/add';
  static const cmdDisarm = '/system/scheduler/remove';
  static const cmdPoeCycle = '/interface/ethernet/poe/power-cycle';

  /// كلّ ما يُكتب على الجهاز.
  @visibleForTesting
  static const writeCommands = [cmdArm, cmdDisarm, cmdSet, cmdPoeCycle];

  /// يعود المنفذ وحده بعدها ما لم يُثبَّت.
  static const undoAfter = Duration(seconds: 90);

  /// مدّة قطع التغذية.
  static const poeOffSeconds = 5;

  /// الأنواع التي تُعرض: منافذ وراديوهات — لا جسور ولا أنفاق ولا جلسات PPP.
  static const shownTypes = {'ether', 'wlan', 'wifi', 'cap', 'lte', 'w60g'};

  static const _schedProps = '.id,name,next-run,interval,disabled,on-event,run-count';

  /// استعلام القائمة: الأنواع المعروضة وحدها تُطلب من الراوتر — راوترٌ عليه آلاف جلسات PPPoE (كلّ جلسةٍ واجهة) لا يُسأل عنها كلّها
  /// في كلّ نبضة. الأنواع تُفحص في الكود أيضاً (طريقٌ يتجاهل الاستعلام يعيد الكلّ).
  @visibleForTesting
  static List<String> get ifaceQuery => [
        '/interface/print',
        for (final (i, t) in shownTypes.indexed) ...['?type=$t', if (i > 0) '?#|'],
        '=.proplist=.id,name,type,disabled,running,comment',
      ];

  /// قراءة مهمّة الرجوع، وجملة تسليحها — كما تُرسلان (تُطابَقان في الاختبار وفي وسيط التجربة الحيّة).
  @visibleForTesting
  static List<String> get schedQuery => ['/system/scheduler/print', '?name=$undoName', '=.proplist=$_schedProps'];

  @visibleForTesting
  static List<String> armWords(String script) => [cmdArm, '=name=$undoName', '=interval=${_hms(undoAfter)}', '=on-event=$script', '=policy=read,write', '=comment=MyServices: port disable auto-undo'];

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @visibleForTesting
  static void resetForTest() => clock = DateTime.now;

  /// يفتح الطريق إلى الراوتر بحساب الجهاز المحفوظ — الـAPI وحده (ولو سُجّل الجهاز بـSSH)، ومنفذه المقفل يُقال بسببه.
  static Future<MikrotikPorts> open({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    return MikrotikPorts._(await MikrotikRadioEdit.openLink(ip: ip, protocol: protocol, apiPort: apiPort, creds: creds, timeout: timeout, apiOnly: true));
  }

  @override
  Future<void> close() async {
    try {
      await _l.close();
    } catch (_) {}
  }

  static bool _true(String? v) => (v ?? '').toLowerCase() == 'true';
  static String _clean(String msg) => msg.replaceAll(RegExp(r'\s+'), ' ').trim();
  static bool _isPerm(String msg) => msg.toLowerCase().contains('not enough permissions');
  static RadioEditException _permError() => RadioEditException('حساب الجهاز المحفوظ للقراءة فقط — إدارة المنافذ تحتاج حساباً له صلاحيّة الكتابة (write) على الراوتر', code: 'perm');

  static String _hms(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final s = d.inSeconds;
    return '${two(s ~/ 3600)}:${two((s % 3600) ~/ 60)}:${two(s % 60)}';
  }

  /// «16:42:37» · «dec/25/2026 16:42:37» ⇒ ثواني اليوم، أو null.
  @visibleForTesting
  static int? secondsOfDay(String? v) {
    final m = RegExp(r'(\d{1,2}):(\d{2}):(\d{2})\s*$').firstMatch((v ?? '').trim());
    if (m == null) return null;
    final h = int.parse(m.group(1)!), mi = int.parse(m.group(2)!), s = int.parse(m.group(3)!);
    if (h > 23 || mi > 59 || s > 59) return null;
    return h * 3600 + mi * 60 + s;
  }

  /// سكربت الرجوع: يشغّل المنفذ باسمه ثمّ يحذف المهمّة نفسها. null لاسمٍ لا يُكتب بأمان (حرف تحكّمٍ أو غير ASCII).
  @visibleForTesting
  static String? undoScript(String port) {
    if (port.isEmpty || port.length > 60 || !RegExp(r'^[\x20-\x7E]+$').hasMatch(port)) return null;
    final q = '"${port.replaceAll(r'\', r'\\').replaceAll('"', r'\"').replaceAll(r'$', r'\$')}"';
    return '/interface enable [find where name=$q]; /system scheduler remove [find where name="$undoName"]';
  }

  /// عكس [undoScript]: اسم المنفذ الذي تعيده مهمّةٌ كتبناها نحن؛ '' لما ليس بصيغتنا.
  @visibleForTesting
  static String portOfUndo(String script) {
    final m = RegExp(r'^/interface enable \[find where name="((?:[^"\\]|\\.)*)"\]; /system scheduler remove \[find where name="ms-port-undo"\]$').firstMatch(script.trim());
    return m == null ? '' : m.group(1)!.replaceAllMapped(RegExp(r'\\(.)'), (x) => x.group(1)!);
  }

  Future<List<Map<String, String>>> _q(List<String> words) => _l.api(words);

  @override
  Future<RosPortsState> read() async {
    final rows = await _ifaces();
    // إعداد الـPoE لمنافذ Ethernet — جهازٌ بلا PoE لا يعيد الحقل (أو يرفض الأمر): لا PoE يُعرض
    var poe = const <String, String>{};
    try {
      final e = await _q(['/interface/ethernet/print', '=.proplist=name,poe-out']);
      poe = {
        for (final r in e)
          if ((r['name'] ?? '').isNotEmpty && (r['poe-out'] ?? '').isNotEmpty) r['name']!: r['poe-out']!,
      };
    } on MikrotikBinaryException {/* بلا PoE */}
    final ports = [
      for (final r in rows)
        RosPort(
          id: r['.id']!,
          name: r['name']!,
          type: r['type'] ?? '',
          disabled: _true(r['disabled']),
          running: _true(r['running']),
          comment: (r['comment'] ?? '').trim(),
          poeOut: poe[r['name']],
        ),
    ];
    return RosPortsState(ports: ports, pending: await _pending());
  }

  /// واجهات الراوتر المعروضة (منافذ وراديوهات) كما هي عليه الآن.
  Future<List<Map<String, String>>> _ifaces() async {
    final List<Map<String, String>> rows;
    try {
      rows = await _q(ifaceQuery);
    } on MikrotikBinaryException catch (e) {
      if (_l.broken) throw RadioEditException('انقطع الاتّصال بالراوتر — أعد المحاولة', code: 'net');
      throw RadioEditException('تعذّرت قراءة منافذ الراوتر: ${_clean(e.message)}');
    }
    return [
      for (final r in rows)
        if ((r['.id'] ?? '').isNotEmpty && (r['name'] ?? '').isNotEmpty && shownTypes.contains(r['type'])) r,
    ];
  }

  /// المنفذ كما هو على الراوتر **الآن**، بمعرّفه واسمه معاً. القائمة على الشاشة قد تكون قديمة: التعطيل يقع على **المعرّف** وسكربت
  /// الرجوع يشغّل **الاسم** — منفذٌ أُعيدت تسميته منذ قُرئت القائمة يبقى معطَّلاً بعد المهلة (الرجوع لا يجده)، وواجهةٌ ديناميّة أخذت
  /// معرّف غيرها تجعل الأمر يقع على غير ما اختاره الوكيل. فلا أمر قبل أن يتطابقا.
  Future<Map<String, String>> _live(RosPort p) async {
    final r = (await _ifaces()).where((x) => x['.id'] == p.id).firstOrNull;
    if (r == null || r['name'] != p.name) {
      throw RadioEditException('تغيّر المنفذ على الراوتر منذ قُرئت القائمة — حدّثها ثمّ أعد', code: 'refused');
    }
    return r;
  }

  /// المهمّة المسلَّحة على الجهاز الآن، أو null.
  Future<RosPortPending?> _pending() async {
    final List<Map<String, String>> rows;
    try {
      rows = await _q(schedQuery);
    } on MikrotikBinaryException {
      // اتّصالٌ انكسر ≠ «لا مهمّة»: الشاشة تحكم بغياب المهمّة أنّ المنفذ عاد وحده — فما لم يُقرأ لا يُقال عنه شيء
      if (_l.broken) throw RadioEditException('انقطع الاتّصال بالراوتر — أعد المحاولة', code: 'net');
      return null;
    }
    // الاسم يُفحص هنا أيضاً: طريقٌ يتجاهل فلتر «?name=» يعيد مهامّ الراوتر كلّها — ومهامّ المالك ليست رجوعنا
    final mine = [
      for (final x in rows)
        if (x['name'] == undoName && (x['.id'] ?? '').isNotEmpty) x
    ];
    if (mine.isEmpty) return null;
    final r = mine.first;
    // مهمّةٌ عملت وبقيت (لم تحذف نفسها): شغّلت المنفذ، وبقاؤها يشغّله كلّ مهلة فوق أيّ تعطيلٍ لاحق ⇒ تُحذف ولا تُعدّ معلّقة
    if ((int.tryParse((r['run-count'] ?? '').trim()) ?? 0) > 0) {
      await _disarmQuietly();
      return null;
    }
    return RosPortPending(token: r['.id']!, port: portOfUndo(r['on-event'] ?? ''), deadline: await _deadline(r['next-run']));
  }

  /// موعد المهمّة بساعة الهاتف: الفرق بين `next-run` وساعة الراوتر (ساعته قد تكون خاطئةً بسنوات). null لما لا يُقرأ أو أبعد من ساعة.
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

  Future<void> _disarmQuietly() async {
    try {
      final rows = await _q(['/system/scheduler/print', '?name=$undoName', '=.proplist=.id,name']);
      for (final r in rows) {
        // ⛔ لا يُحذف إلّا ما اسمه اسم مهمّتنا
        if (r['name'] == undoName && (r['.id'] ?? '').isNotEmpty) await _q([cmdDisarm, '=.id=${r['.id']}']);
      }
    } catch (_) {}
  }

  static bool _okId(String id) => RegExp(r'^\*[0-9A-Fa-f]{1,8}$').hasMatch(id);

  @override
  Future<RosPortPending> disable(RosPort p) async {
    if (!_okId(p.id)) throw RadioEditException('لم يُقرأ معرّف المنفذ — حدّث القائمة');
    if (p.disabled) throw RadioEditException('المنفذ معطَّلٌ أصلاً', code: 'refused');
    final script = undoScript(p.name);
    if (script == null) {
      throw RadioEditException('اسم المنفذ بحروفٍ لا تدخل سكربت الرجوع بأمان — عطّله من صفحة الراوتر', code: 'unsupported');
    }
    if (await _pending() != null) {
      throw RadioEditException('على الراوتر منفذٌ معطَّل تجربةً لم يُحسم — ثبّته أو شغّله أوّلاً', code: 'refused');
    }
    // ٠) المنفذ بمعرّفه واسمه على الراوتر الآن — قبل أيّ كتابة
    if (_true((await _live(p))['disabled'])) throw RadioEditException('المنفذ معطَّلٌ أصلاً', code: 'refused');

    // ١) التسليح
    final String token;
    try {
      final r = await _q(armWords(script));
      token = r.isEmpty ? '' : (r.first['ret'] ?? '');
    } on MikrotikBinaryException catch (e) {
      // المنفذ لم يُمسّ في الحالين؛ مهمّةٌ أُضيفت ولم يصل ردّها تشغّل منفذاً يعمل ثمّ تحذف نفسها
      if (_l.broken) throw RadioEditException('انقطع الاتّصال بالراوتر قبل التعطيل — المنفذ لم يُعطَّل', code: 'net');
      if (_isPerm(e.message)) throw _permError();
      throw RadioEditException('رفض الراوتر تسليح الرجوع — لم يُغيَّر شيء: ${_clean(e.message)}', code: 'refused');
    }

    // ٢) يُقرأ من الجهاز قبل أيّ تعطيل
    RosPortPending? armed;
    try {
      final rows = await _q(schedQuery);
      final mine = [
        for (final x in rows)
          if (x['name'] == undoName) x
      ];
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
      if (ok) armed = RosPortPending(token: r['.id']!, port: p.name, deadline: deadline);
    } catch (_) {/* لم يتأكّد ⇒ لا تعطيل */}
    if (armed == null) {
      if (_l.broken) throw RadioEditException('انقطع الاتّصال بالراوتر قبل التعطيل — المنفذ لم يُعطَّل', code: 'net');
      await _disarmQuietly();
      throw RadioEditException('الراوتر لم يسلّح الرجوع كما طُلب — لم يُغيَّر شيء', code: 'unsupported');
    }

    // ٣) التعطيل
    try {
      await _q([cmdSet, '=.id=${p.id}', '=disabled=yes']);
    } on MikrotikBinaryException catch (e) {
      // اتّصالٌ انكسر: لا يُعرف هل عُطّل (وقد يكون المنفذ طريقنا) — الرجوع مسلَّحٌ والمنفذ يعود وحده
      if (_l.broken) throw PortLinkLost(armed);
      await _disarmQuietly();
      if (_isPerm(e.message)) throw _permError();
      throw RadioEditException('رفض الراوتر تعطيل المنفذ — لم يُغيَّر شيء: ${_clean(e.message)}', code: 'refused');
    } catch (_) {
      throw PortLinkLost(armed);
    }
    return armed;
  }

  /// «ثبّت»: يُلغى الرجوع ويبقى المنفذ معطَّلاً. يرمي بـ`expired` حين سبقته المهلة (عاد المنفذ وحده)، وبـ`net` حين انقطع الاتّصال
  /// قبل ردّ الراوتر (لا يُعرف هل حُذفت المهمّة). مهمّةٌ حذفها غيرنا والمنفذ معطَّل = مثبَّت (يعود بلا خطأ).
  @override
  Future<void> confirm(RosPortPending p) async {
    try {
      await _q([cmdDisarm, '=.id=${p.token}']);
    } on MikrotikBinaryException catch (e) {
      if (e.message.toLowerCase().contains('no such item')) {
        // المهمّة لم تعد على الراوتر: عملت (عاد المنفذ) — أو حذفها غيرنا (ثُبّت من هاتفٍ آخر). يُقرأ المنفذ ليُقال ما وقع:
        // معطَّلٌ وبلا مهمّة = مثبَّت، وهذا ما طُلب.
        final port = p.port.isEmpty ? null : (await _ifaces()).where((x) => x['name'] == p.port).firstOrNull;
        if (port != null && _true(port['disabled'])) return;
        throw RadioEditException('انتهت المهلة قبل التثبيت — عاد المنفذ للعمل وحده', code: 'expired');
      }
      if (_isPerm(e.message)) throw _permError();
      // أُرسل ولم يصل ردّه: لا يُعرف هل حُذفت المهمّة — يُقرأ مآله من الراوتر عند عودة الاتّصال
      if (_l.broken) throw RadioEditException('انقطع الاتّصال بالراوتر أثناء التثبيت — يُقرأ ما تمّ عند عودته', code: 'net');
      throw RadioEditException('تعذّر التثبيت: ${_clean(e.message)}');
    }
    if (await _pending() != null) throw RadioEditException('لم يُلغَ الرجوع على الراوتر — أعد «ثبّت»');
  }

  /// «شغّله الآن»: تشغيل المنفذ ثمّ حذف المهمّة.
  @override
  Future<void> revert(RosPortPending p) async {
    if (p.port.isEmpty) throw RadioEditException('لا يُعرف المنفذ الذي عُطّل — انتظر رجوعه وحده');
    final port = (await read()).byName(p.port);
    if (port == null) throw RadioEditException('المنفذ «${p.port}» لم يعد في قائمة الراوتر — انتظر رجوعه وحده');
    try {
      await _q([cmdSet, '=.id=${port.id}', '=disabled=no']);
    } on MikrotikBinaryException catch (e) {
      if (_isPerm(e.message)) throw _permError();
      throw RadioEditException('تعذّر التشغيل الآن — المنفذ يعود وحده عند انتهاء المهلة: ${_clean(e.message)}');
    }
    try {
      await _q([cmdDisarm, '=.id=${p.token}']);
    } on MikrotikBinaryException {/* حذفت نفسها */}
  }

  @override
  Future<void> enable(RosPort p) async {
    if (!_okId(p.id)) throw RadioEditException('لم يُقرأ معرّف المنفذ — حدّث القائمة');
    await _live(p);
    try {
      await _q([cmdSet, '=.id=${p.id}', '=disabled=no']);
    } on MikrotikBinaryException catch (e) {
      if (_l.broken) throw RadioEditException('انقطع الاتّصال بالراوتر أثناء تشغيل المنفذ — حدّث القائمة لترى ما تمّ', code: 'net');
      if (_isPerm(e.message)) throw _permError();
      throw RadioEditException('رفض الراوتر تشغيل المنفذ: ${_clean(e.message)}', code: 'refused');
    }
    final now = (await read()).byName(p.name);
    if (now == null || now.disabled) throw RadioEditException('المنفذ ما زال معطَّلاً على الراوتر', code: 'unsupported');
  }

  @override
  Future<void> poeCycle(RosPort p) async {
    if (!p.isEthernet || p.poeOut == null) throw RadioEditException('هذا المنفذ بلا تغذية PoE', code: 'refused');
    if (!RegExp(r'^[\x21-\x7E]{1,60}$').hasMatch(p.name)) {
      throw RadioEditException('اسم المنفذ بحروفٍ لا تُرسل بأمان — أعد تشغيل تغذيته من صفحة الراوتر', code: 'unsupported');
    }
    try {
      await _q([cmdPoeCycle, '=numbers=${p.name}', '=duration=${poeOffSeconds}s']);
    } on MikrotikBinaryException catch (e) {
      if (_l.broken) throw RadioEditException('انقطع الاتّصال بالراوتر أثناء إعادة تشغيل التغذية — الراوتر يعيدها وحده بعد $poeOffSeconds ثوانٍ', code: 'net');
      if (_isPerm(e.message)) throw _permError();
      throw RadioEditException('رفض الراوتر إعادة تشغيل التغذية: ${_clean(e.message)}', code: 'refused');
    }
  }
}
