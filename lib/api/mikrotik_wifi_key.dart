import 'package:flutter/foundation.dart';

import '../models/radio_edit.dart' show RadioEditException;
import 'mikrotik_binary_api.dart';
import 'mikrotik_radio_edit.dart';

/// ملفّ أمانٍ لاسلكيّ على ميكروتك (`/interface wireless security-profiles`) كما يلزم لتغيير كلمة سرّه — **بلا الكلمة نفسها**.
@immutable
class RosSecurityProfile {
  const RosSecurityProfile({required this.id, required this.name, this.mode = '', this.auth = const {}, this.ifaces = const [], this.clients});

  /// معرّفه الداخليّ على الجهاز (`*0`).
  final String id;
  final String name;

  /// `none` · `dynamic-keys` · `static-keys-required` · `static-keys-optional`
  final String mode;

  /// `wpa-psk` · `wpa2-psk` · `wpa-eap` · `wpa2-eap`
  final Set<String> auth;

  /// واجهات الوايرلس المفعّلة التي تستعمله.
  final List<String> ifaces;

  /// المتّصلون على تلك الواجهات الآن؛ null = لم يُعرف.
  final int? clients;

  /// شبكةٌ بكلمة سرٍّ مشتركة (WPA/WPA2-PSK) — وحدها تُغيَّر كلمتها من هنا.
  bool get usesPsk => mode == 'dynamic-keys' && (auth.contains('wpa2-psk') || auth.contains('wpa-psk'));

  /// بلا تشفير.
  bool get open => mode == 'none' || mode.isEmpty;
}

/// كلمة سرٍّ غُيّرت **تجربةً**: تعود القديمة وحدها عند [deadline] ما لم تُثبَّت.
@immutable
class RosWifiKeyPending {
  const RosWifiKeyPending({required this.token, required this.profile, this.deadline, this.undo = const {}, this.newKey = ''});

  /// معرّف المهمّة المجدولة على الجهاز.
  final String token;

  /// اسم الملفّ الذي تعيد المهمّة كلمته ('' لمهمّةٍ بصيغةٍ ليست صيغتنا).
  final String profile;

  /// بساعة الهاتف؛ null = مسلَّحٌ ولم يُعرف موعده.
  final DateTime? deadline;

  /// ما تعيده المهمّة (الكلمة القديمة بحقلها) — بالذاكرة وحدها: لا يُعرض ولا يُسجَّل ولا يُرسل للخادم.
  final Map<String, String> undo;

  /// الكلمة التي طُبّقت في هذه الجلسة ('' لتغييرٍ وُجد معلّقاً) — بها يُعرف، إن اختفت المهمّة، هل ثبّتها غيرنا أم عادت القديمة.
  final String newKey;

  Duration? remaining(DateTime now) => deadline == null ? null : (deadline!.isBefore(now) ? Duration.zero : deadline!.difference(now));
}

@immutable
class RosWifiKeyState {
  const RosWifiKeyState({required this.profiles, this.pending});

  /// كلّ ملفّات الأمان على الجهاز (المستعمَل منها وغيره).
  final List<RosSecurityProfile> profiles;
  final RosWifiKeyPending? pending;

  RosSecurityProfile? byName(String name) => profiles.where((p) => p.name == name).firstOrNull;
}

/// انقطع الاتّصال بالجهاز **بعد** تسليح رجوع الكلمة (كنّا نصله عبر الشبكة التي غُيّرت كلمتها، أو لسببٍ آخر): لا يُعرف هل غُيّرت —
/// والقديمة تعود وحدها عند [pending] ما لم تُثبَّت.
class WifiKeyLinkLost implements Exception {
  WifiKeyLinkLost(this.pending);
  final RosWifiKeyPending pending;
  @override
  String toString() => 'انقطع الاتّصال بالجهاز بعد تسليح رجوع كلمة السرّ';
}

/// ما تحتاجه شاشة «كلمة سرّ الشبكة» من الجهاز — يُستبدل في اختبار الشاشة.
abstract class RouterWifiKeySession {
  Future<RosWifiKeyState> read();

  /// يسلّح رجوع الكلمة القديمة ثمّ يكتب الجديدة. يرمي [RadioEditException] حين لم يُغيَّر شيء، و[WifiKeyLinkLost] حين انقطع الاتّصال
  /// بعد التسليح.
  Future<RosWifiKeyPending> change(RosSecurityProfile p, String key);
  Future<void> confirm(RosWifiKeyPending p);
  Future<void> revert(RosWifiKeyPending p);
  Future<void> close();
}

/// «كلمة سرّ الشبكة» على ميكروتك (٢٦ ديسمبر — من جدول تعديل الأجهزة): تغيير كلمة WPA/WPA2 لملفّ أمانٍ **مشفَّرٍ أصلاً** — لا تفعيل
/// تشفيرٍ ولا تغيير نوعه من هنا (كلّ جهازٍ متّصل يلزمه إعدادٌ آخر، وهذا قرارٌ يُتّخذ على صفحة الجهاز).
///
/// القاعدة نفسها: **لا تغيير بلا رجوعٍ مسلَّحٍ على الجهاز نفسه قبله**. من يحمل الكلمة القديمة ينقطع لحظة تتغيّر — ومنهم نحن إن
/// كنّا نصل الجهاز عبر شبكته — فمهمّةٌ مجدولة ([undoName]) تعيد الكلمة القديمة ثمّ تحذف نفسها، تُضاف وتُقرأ **قبل** التغيير.
/// الكلمة القديمة تُقرأ من الجهاز لتدخل سكربت رجوعها (حسابٌ بلا صلاحيّة `sensitive` لا يقرؤها ⇒ لا تغيير)، وهي والجديدة بذاكرة
/// الهاتف وحدها: لا تُعرضان في نصّ خطأ ولا تُسجَّلان ولا تُرسلان للخادم.
///
/// ⛔ أوامر الكتابة ثلاثةٌ وحدها ([writeCommands]). الاختبار يثبّت ذلك.
/// ⛔ الـAPI وحده.
///
/// ✅ **الآليّة** جُرّبت حيّاً (٢٦ ديسمبر، بكلمة المالك، على سكتره الفارغ BaseBox 5 · RouterOS 6.49.19 — هذا الكود نفسه عبر وسيطٍ،
/// على **ملفّ أمانٍ مؤقّت غير مربوطٍ بأيّ راديو** أضافه الوسيط وحذفه؛ شبكة السكتر (بلا تشفير) لم تُمسّ): ١٨ كتابة بلا رفض — الكلمة
/// الحاليّة تُقرأ بحساب الجهاز (فيه sensitive)، التسليح يُقرأ بسكربته، الكتابة، «ثبّت»، «أرجِع الآن»، و**مهمّة الرجوع أعادت الكلمة
/// السابقة وحدها عند موعدها** بصلاحيّاتها ([undoPolicy]) ثمّ حذفت نفسها — أُثبت بقراءة الكلمة بعدها. التغيير كلّه ~١٫٧ ث.
/// ⛔ لم يُجرَّب: شبكةٌ مشفَّرة **عليها متّصلون** (أجهزة التجربة الثلاثة شبكاتها بلا كلمة سرّ)، RouterOS 7، وحسابٌ بلا sensitive على
/// جهازٍ حقيقيّ ⇒ القدرة `wifi_key:routeros` مغلقةٌ بالخادم حتى يأذن المالك. يوبيكويتي: بلا كود — لم تُقرأ بنيته المشفَّرة على جهاز.
class MikrotikWifiKey implements RouterWifiKeySession {
  MikrotikWifiKey._(this._l);
  final RosLink _l;

  /// اسم المهمّة المجدولة — غير مهمّتَي الراديو والمنافذ.
  static const undoName = 'ms-wifi-undo';

  static const cmdSet = '/interface/wireless/security-profiles/set';
  static const cmdArm = '/system/scheduler/add';
  static const cmdDisarm = '/system/scheduler/remove';

  /// كلّ ما يُكتب على الجهاز.
  @visibleForTesting
  static const writeCommands = [cmdArm, cmdDisarm, cmdSet];

  /// تعود الكلمة القديمة وحدها بعدها ما لم تُثبَّت — تكفي ليُرى مَن عاد من المتّصلين.
  static const undoAfter = Duration(minutes: 3);

  /// حقل كلمة السرّ لكلّ نوع توثيق.
  static const keyFields = {'wpa2-psk': 'wpa2-pre-shared-key', 'wpa-psk': 'wpa-pre-shared-key'};

  /// صلاحيّات سكربت الرجوع: يكتب إعداداً حسّاساً.
  static const undoPolicy = 'read,write,sensitive';

  static const _schedProps = '.id,name,next-run,interval,disabled,on-event,run-count';

  /// قراءة الملفّات **بلا** حقول الكلمات، وقراءتها معها (قبل التغيير وحده)، وقراءة مهمّة الرجوع — كما تُرسل.
  @visibleForTesting
  static const profilesQuery = ['/interface/wireless/security-profiles/print', '=.proplist=.id,name,mode,authentication-types'];
  @visibleForTesting
  static const keysQuery = ['/interface/wireless/security-profiles/print', '=.proplist=.id,name,mode,authentication-types,wpa-pre-shared-key,wpa2-pre-shared-key'];
  @visibleForTesting
  static List<String> get schedQuery => ['/system/scheduler/print', '?name=$undoName', '=.proplist=$_schedProps'];

  @visibleForTesting
  static List<String> armWords(String script) =>
      [cmdArm, '=name=$undoName', '=interval=${_hms(undoAfter)}', '=on-event=$script', '=policy=$undoPolicy', '=comment=MyServices: wireless key auto-undo'];

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  @visibleForTesting
  static void resetForTest() => clock = DateTime.now;

  /// يفتح الطريق إلى الجهاز بحسابه المحفوظ — الـAPI وحده، ومنفذه المقفل يُقال بسببه.
  static Future<MikrotikWifiKey> open({
    required String ip,
    String? protocol,
    int? apiPort,
    required Map<String, dynamic> creds,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    return MikrotikWifiKey._(await MikrotikRadioEdit.openLink(ip: ip, protocol: protocol, apiPort: apiPort, creds: creds, timeout: timeout, apiOnly: true));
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
  static bool _okId(String id) => RegExp(r'^\*[0-9A-Fa-f]{1,8}$').hasMatch(id);
  static RadioEditException _permError() =>
      RadioEditException('حساب الجهاز المحفوظ للقراءة فقط — تغيير كلمة السرّ يحتاج حساباً له صلاحيّة الكتابة (write) على الجهاز', code: 'perm');

  static String _hms(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final s = d.inSeconds;
    return '${two(s ~/ 3600)}:${two((s % 3600) ~/ 60)}:${two(s % 60)}';
  }

  static int? _secondsOfDay(String? v) {
    final m = RegExp(r'(\d{1,2}):(\d{2}):(\d{2})\s*$').firstMatch((v ?? '').trim());
    if (m == null) return null;
    final h = int.parse(m.group(1)!), mi = int.parse(m.group(2)!), s = int.parse(m.group(3)!);
    if (h > 23 || mi > 59 || s > 59) return null;
    return h * 3600 + mi * 60 + s;
  }

  /// كلمة WPA المقبولة هنا: 8–63 حرفاً من حروف ASCII المطبوعة. null حين تصلح، وإلّا سبب الرفض.
  static String? keyError(String key) {
    if (key.length < 8) return 'كلمة السرّ ثمانية أحرفٍ على الأقلّ';
    if (key.length > 63) return 'كلمة السرّ 63 حرفاً على الأكثر';
    if (!RegExp(r'^[\x20-\x7E]+$').hasMatch(key)) return 'كلمة السرّ تُقبل هنا بحروفٍ لاتينيّة وأرقامٍ ورموز — غيرها يُضبط من صفحة الجهاز';
    return null;
  }

  static String _rq(String v) => '"${v.replaceAll(r'\', r'\\').replaceAll('"', r'\"').replaceAll(r'$', r'\$')}"';

  /// سكربت الرجوع: يعيد كلمة الملفّ القديمة (بحقلها) ثمّ يحذف المهمّة نفسها. null لاسمٍ أو قيمةٍ لا تُكتب بأمان.
  @visibleForTesting
  static String? undoScript(String profile, Map<String, String> undo) {
    final ok = RegExp(r'^[\x20-\x7E]*$');
    if (profile.isEmpty || profile.length > 60 || !ok.hasMatch(profile) || undo.isEmpty) return null;
    final parts = <String>[];
    for (final f in keyFields.values) {
      final v = undo[f];
      if (v == null) continue;
      if (v.length > 64 || !ok.hasMatch(v)) return null;
      parts.add('$f=${_rq(v)}');
    }
    if (parts.length != undo.length) return null;
    return '/interface wireless security-profiles set [find where name=${_rq(profile)}] ${parts.join(' ')}; /system scheduler remove [find where name="$undoName"]';
  }

  /// عكس [undoScript]: اسم الملفّ وما تعيده مهمّةٌ كتبناها نحن؛ null لما ليس بصيغتنا.
  @visibleForTesting
  static ({String profile, Map<String, String> undo})? parseUndo(String script) {
    final m = RegExp(r'^/interface wireless security-profiles set \[find where name="((?:[^"\\]|\\.)*)"\] (.+); /system scheduler remove \[find where name="ms-wifi-undo"\]$').firstMatch(script.trim());
    if (m == null) return null;
    String un(String s) => s.replaceAllMapped(RegExp(r'\\(.)'), (x) => x.group(1)!);
    final undo = <String, String>{};
    var rest = m.group(2)!;
    final re = RegExp(r'^(wpa2?-pre-shared-key)="((?:[^"\\]|\\.)*)"( |$)');
    while (rest.isNotEmpty) {
      final t = re.firstMatch(rest);
      if (t == null || undo.containsKey(t.group(1))) return null;
      undo[t.group(1)!] = un(t.group(2)!);
      rest = rest.substring(t.end);
    }
    return undo.isEmpty ? null : (profile: un(m.group(1)!), undo: undo);
  }

  Future<List<Map<String, String>>> _q(List<String> words) => _l.api(words);

  RadioEditException _netError() => RadioEditException('انقطع الاتّصال بالجهاز — أعد المحاولة', code: 'net');

  static Set<String> _auth(String? v) => {
        for (final t in (v ?? '').split(','))
          if (t.trim().isNotEmpty) t.trim(),
      };

  @override
  Future<RosWifiKeyState> read() async {
    final List<Map<String, String>> wl, pr;
    try {
      wl = await _q(['/interface/wireless/print', '=.proplist=.id,name,security-profile,disabled']);
      pr = await _q(profilesQuery);
    } on MikrotikBinaryException catch (e) {
      if (_l.broken) throw _netError();
      throw RadioEditException('تعذّرت قراءة إعداد أمان الشبكة: ${_clean(e.message)}');
    }
    // المتّصلون لكلّ واجهة — جهازٌ لا يعيد الجدول: العدد «لم يُعرف»
    Map<String, int>? perIface;
    try {
      final reg = await _q(['/interface/wireless/registration-table/print', '=.proplist=interface']);
      perIface = {};
      for (final r in reg) {
        final i = r['interface'] ?? '';
        if (i.isNotEmpty) perIface[i] = (perIface[i] ?? 0) + 1;
      }
    } on MikrotikBinaryException {
      if (_l.broken) throw _netError();
    }
    final profiles = [
      for (final r in pr)
        if ((r['.id'] ?? '').isNotEmpty && (r['name'] ?? '').isNotEmpty)
          () {
            final ifaces = [
              for (final w in wl)
                if (w['security-profile'] == r['name'] && !_true(w['disabled']) && (w['name'] ?? '').isNotEmpty) w['name']!,
            ];
            return RosSecurityProfile(
              id: r['.id']!,
              name: r['name']!,
              mode: (r['mode'] ?? '').trim(),
              auth: _auth(r['authentication-types']),
              ifaces: ifaces,
              clients: perIface == null ? null : ifaces.fold<int>(0, (n, i) => n + (perIface![i] ?? 0)),
            );
          }(),
    ];
    return RosWifiKeyState(profiles: profiles, pending: await _pending());
  }

  /// المهمّة المسلَّحة على الجهاز الآن، أو null.
  Future<RosWifiKeyPending?> _pending() async {
    final List<Map<String, String>> rows;
    try {
      rows = await _q(schedQuery);
    } on MikrotikBinaryException {
      // اتّصالٌ انكسر ≠ «لا مهمّة»
      if (_l.broken) throw _netError();
      return null;
    }
    final mine = [
      for (final x in rows)
        if (x['name'] == undoName && (x['.id'] ?? '').isNotEmpty) x,
    ];
    if (mine.isEmpty) return null;
    final r = mine.first;
    // مهمّةٌ عملت وبقيت (لم تحذف نفسها): أعادت الكلمة القديمة، وبقاؤها يعيدها كلّ مهلة فوق أيّ تغييرٍ لاحق ⇒ تُحذف
    if ((int.tryParse((r['run-count'] ?? '').trim()) ?? 0) > 0) {
      await _disarmQuietly();
      return null;
    }
    final u = parseUndo(r['on-event'] ?? '');
    return RosWifiKeyPending(token: r['.id']!, profile: u?.profile ?? '', deadline: await _deadline(r['next-run']), undo: u?.undo ?? const {});
  }

  Future<DateTime?> _deadline(String? nextRun) async {
    final at = _secondsOfDay(nextRun);
    if (at == null) return null;
    try {
      final c = await _q(['/system/clock/print', '=.proplist=time']);
      final now = _secondsOfDay(c.isEmpty ? null : c.first['time']);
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

  /// الملفّ كما هو على الجهاز الآن بمعرّفه واسمه **مع كلمتيه** — يُقرأ قبل التغيير وحده.
  Future<Map<String, String>> _liveWithKeys(String id, String name) async {
    final List<Map<String, String>> rows;
    try {
      rows = await _q(keysQuery);
    } on MikrotikBinaryException catch (e) {
      if (_l.broken) throw _netError();
      throw RadioEditException('تعذّرت قراءة ملفّ الأمان: ${_clean(e.message)}');
    }
    final r = rows.where((x) => x['.id'] == id).firstOrNull;
    if (r == null || r['name'] != name) throw RadioEditException('تغيّر ملفّ الأمان على الجهاز منذ قُرئ — حدّث ثمّ أعد', code: 'refused');
    return r;
  }

  @override
  Future<RosWifiKeyPending> change(RosSecurityProfile p, String key) async {
    if (!_okId(p.id)) throw RadioEditException('لم يُقرأ معرّف ملفّ الأمان — حدّث');
    final bad = keyError(key);
    if (bad != null) throw RadioEditException(bad, code: 'refused');
    if (await _pending() != null) {
      throw RadioEditException('على الجهاز كلمة سرٍّ مغيَّرة تجربةً لم تُحسم — ثبّتها أو أرجعها أوّلاً', code: 'refused');
    }
    // ٠) الملفّ بمعرّفه واسمه ونوعه على الجهاز الآن، وكلمته الحاليّة — قبل أيّ كتابة
    final live = await _liveWithKeys(p.id, p.name);
    final auth = _auth(live['authentication-types']);
    final fields = [
      for (final e in keyFields.entries)
        if (auth.contains(e.key)) e.value,
    ];
    if ((live['mode'] ?? '') != 'dynamic-keys' || fields.isEmpty) {
      throw RadioEditException('شبكة هذا الملفّ ليست بكلمة سرٍّ مشتركة (WPA/WPA2) — تفعيل التشفير أو تغيير نوعه من صفحة الجهاز', code: 'refused');
    }
    // حسابٌ بلا صلاحيّة sensitive لا يعيد الجهاز له الكلمة: لا رجوع يُبنى ⇒ لا تغيير
    if (fields.any((f) => !live.containsKey(f))) {
      throw RadioEditException('حساب الجهاز المحفوظ لا يقرأ كلمة السرّ الحاليّة (تنقصه صلاحيّة sensitive) — لا تغيير بلا رجوع', code: 'perm');
    }
    final undo = {for (final f in fields) f: live[f]!};
    if (undo.values.every((v) => v == key)) throw RadioEditException('الكلمة الجديدة هي الحاليّة نفسها', code: 'refused');
    final script = undoScript(p.name, undo);
    if (script == null) {
      throw RadioEditException('اسم الملفّ أو كلمته الحاليّة بحروفٍ لا تدخل سكربت الرجوع بأمان — غيّرها من صفحة الجهاز', code: 'unsupported');
    }

    // ١) التسليح
    final String token;
    try {
      final r = await _q(armWords(script));
      token = r.isEmpty ? '' : (r.first['ret'] ?? '');
    } on MikrotikBinaryException catch (e) {
      if (_l.broken) throw RadioEditException('انقطع الاتّصال بالجهاز قبل التغيير — الكلمة لم تُغيَّر', code: 'net');
      if (_isPerm(e.message)) throw _permError();
      throw RadioEditException('رفض الجهاز تسليح الرجوع — لم يُغيَّر شيء: ${_clean(e.message)}', code: 'refused');
    }

    // ٢) يُقرأ من الجهاز قبل أيّ تغيير
    RosWifiKeyPending? armed;
    try {
      final rows = await _q(schedQuery);
      final mine = [
        for (final x in rows)
          if (x['name'] == undoName) x,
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
      if (ok) armed = RosWifiKeyPending(token: r['.id']!, profile: p.name, deadline: deadline, undo: Map.unmodifiable(undo), newKey: key);
    } catch (_) {/* لم يتأكّد ⇒ لا تغيير */}
    if (armed == null) {
      if (_l.broken) throw RadioEditException('انقطع الاتّصال بالجهاز قبل التغيير — الكلمة لم تُغيَّر', code: 'net');
      await _disarmQuietly();
      throw RadioEditException('الجهاز لم يسلّح الرجوع كما طُلب — لم يُغيَّر شيء', code: 'unsupported');
    }

    // ٣) التغيير
    try {
      await _q([cmdSet, '=.id=${p.id}', for (final f in fields) '=$f=$key']);
    } on MikrotikBinaryException catch (e) {
      // اتّصالٌ انكسر: لا يُعرف هل غُيّرت (وقد تكون شبكتنا إليه) — الرجوع مسلَّح والقديمة تعود وحدها
      if (_l.broken) throw WifiKeyLinkLost(armed);
      await _disarmQuietly();
      if (_isPerm(e.message)) throw _permError();
      // ⛔ نصّ الجهاز قد يحمل القيمة المرفوضة: لا يُعرض
      throw RadioEditException('رفض الجهاز كلمة السرّ الجديدة — لم يُغيَّر شيء', code: 'refused');
    } catch (_) {
      throw WifiKeyLinkLost(armed);
    }
    return armed;
  }

  /// الكلمة الحاليّة للملفّ بحقلٍ منها = [key]؟ null حين لم تُقرأ.
  Future<bool?> _keyIs(String profile, String key) async {
    if (profile.isEmpty || key.isEmpty) return null;
    try {
      final rows = await _q(keysQuery);
      final r = rows.where((x) => x['name'] == profile).firstOrNull;
      if (r == null) return null;
      final auth = _auth(r['authentication-types']);
      final vals = [
        for (final e in keyFields.entries)
          if (auth.contains(e.key) && r.containsKey(e.value)) r[e.value]!,
      ];
      return vals.isEmpty ? null : vals.every((v) => v == key);
    } on MikrotikBinaryException {
      if (_l.broken) throw _netError();
      return null;
    }
  }

  /// «ثبّت»: يُلغى الرجوع وتبقى الكلمة الجديدة. يرمي بـ`expired` حين سبقته المهلة (عادت القديمة)، وبـ`net` حين انقطع الاتّصال قبل ردّ
  /// الجهاز. مهمّةٌ حذفها غيرنا والكلمة هي الجديدة = مثبَّتة (يعود بلا خطأ).
  @override
  Future<void> confirm(RosWifiKeyPending p) async {
    try {
      await _q([cmdDisarm, '=.id=${p.token}']);
    } on MikrotikBinaryException catch (e) {
      if (e.message.toLowerCase().contains('no such item')) {
        if (await _keyIs(p.profile, p.newKey) == true) return;
        throw RadioEditException('انتهت المهلة قبل التثبيت — عادت كلمة السرّ السابقة', code: 'expired');
      }
      if (_isPerm(e.message)) throw _permError();
      if (_l.broken) throw RadioEditException('انقطع الاتّصال بالجهاز أثناء التثبيت — يُقرأ ما تمّ عند عودته', code: 'net');
      throw RadioEditException('تعذّر التثبيت: ${_clean(e.message)}');
    }
    if (await _pending() != null) throw RadioEditException('لم يُلغَ الرجوع على الجهاز — أعد «ثبّت»');
  }

  /// «أرجِع الكلمة السابقة الآن»: تُكتب القديمة ثمّ تُحذف المهمّة.
  @override
  Future<void> revert(RosWifiKeyPending p) async {
    if (p.profile.isEmpty || p.undo.isEmpty) throw RadioEditException('لا تُعرف الكلمة السابقة لهذا التغيير — انتظر رجوعها وحدها');
    final List<Map<String, String>> rows;
    try {
      rows = await _q(profilesQuery);
    } on MikrotikBinaryException catch (e) {
      if (_l.broken) throw _netError();
      throw RadioEditException('تعذّرت قراءة ملفّ الأمان: ${_clean(e.message)}');
    }
    final r = rows.where((x) => x['name'] == p.profile).firstOrNull;
    if (r == null || !_okId(r['.id'] ?? '')) throw RadioEditException('ملفّ الأمان لم يعد على الجهاز — انتظر رجوع الكلمة وحدها');
    try {
      await _q([cmdSet, '=.id=${r['.id']}', for (final e in p.undo.entries) '=${e.key}=${e.value}']);
    } on MikrotikBinaryException catch (e) {
      if (_isPerm(e.message)) throw _permError();
      throw RadioEditException('تعذّر الرجوع الآن — الكلمة السابقة تعود وحدها عند انتهاء المهلة');
    }
    try {
      await _q([cmdDisarm, '=.id=${p.token}']);
    } on MikrotikBinaryException {/* حذفت نفسها */}
  }
}
