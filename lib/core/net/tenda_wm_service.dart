import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../models/device_health.dart';
import 'router_types.dart';
import 'device_net.dart';

/// راوتر Tenda بواجهة «Web Master» — نظامٌ مختلفٌ تماماً عن GoAhead (عائلة `tenda`): `Server: Http Server`، إطار reasy-ui،
/// سطر AC/FH الأقدم، فيرموير مثل `V16.03.09.17_multi`. قِيس حيّاً ٢١ ديسمبر عبر VPN، والنقاط من الـJS الخاصّ بالجهاز (`~/tenda_1221/wm/`):
///
/// * «/» ⇒ `/main.html`؛ التعرّف بترويسة `Server: Http Server` مع اسم Tenda/Web Master (يميّزه عن GoAhead-Webs).
/// * **الدخول** (باسوردٌ وحده، واليوزر الثابت `admin`): `POST /login/Auth` بـ`username=admin&password=md5hex(pwd)` (بلا base64) ⇒ ردٌّ
///   رقميّ (`0`/لا رقم = قبول ⇒ كوكي `password=…`؛ `1` باسورد غلط، `2` يوزر غلط، `3` مدخولٌ من مكانٍ آخر، `4` **مقفول**). ⚠️ يقفل بعد
///   محاولاتٍ غلط ⇒ محاولةٌ واحدة بالباسورد الصحيح. الخروج `GET goform/exit`.
/// * **القراءة** (كوكي `password`، `X-Requested-With`، `Referer /main.html`): `goform/GetRouterStatus` ⇒ `clientNum` (عدد المتّصلين)،
///   `workMode` (router|ap|wisp)، `onlineUpgradeInfo.curVersion` (الإصدار)، `wanInfo[0]{wanStatus, wanUploadSpeed, wanDownloadSpeed}`.
/// * **الواي فاي** (`goform/WifiBasicGet` ⇒ كائنٌ عاري `{wrlEn, security, ssid, hideSsid, wrlPwd (+ _5g)}`؛ التغيير `POST goform/WifiBasicSet`
///   بنفس الحقول مُسلسَلةً ⇒ `{errCode:0}`). الاسم ≤٣٢ بايتاً، الباسورد ٨–٦٣، و`security` فارغ/none ⇒ مفتوحة.
/// * **إعادة التشغيل**: نموذج `system_reboot.html` بجسمٍ فارغ إلى `action` في الـHTML — مُرجَّحٌ `goform/SysToolReboot` (شقيق
///   `goform/SysToolpassword` المؤكّد) ⚠️ لم يُؤكَّد حيّاً بعد؛ يُحسم من `system_reboot.html` المسجَّل قبل الاعتماد.
enum TendaWmIssue { rejected, busy, locked, unreachable, readFailed }

/// قارئاتٌ صرفة (بلا شبكة) — تُختبر بقوالب بنية الردود.
class TendaWmParse {
  TendaWmParse._();

  static String _s(Object? v) => v == null ? '' : v.toString().trim();

  static int? _int(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    final t = _s(v);
    return RegExp(r'^\d+$').hasMatch(t) ? int.parse(t) : null;
  }

  static Map<String, dynamic> _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : const {};

  static String _workModeName(String m) => switch (m.toLowerCase()) {
        'ap' || 'client+ap' => 'ap',
        'wisp' => 'wisp',
        _ => 'router',
      };

  /// ردّ `GetRouterStatus` ⇒ لقطة الجهاز. null حين لا يحمل الردّ بياناته.
  static UbiquitiStatus? status({required Map<String, dynamic> router, required String baseUrl}) {
    if (router.isEmpty) return null;
    final online = _int(router['clientNum']);
    final upg = _map(router['onlineUpgradeInfo']);
    final fw = _s(upg['curVersion']).isNotEmpty ? _s(upg['curVersion']) : _s(router['softwareVersion']);
    final wanList = router['wanInfo'];
    final wan = (wanList is List && wanList.isNotEmpty && wanList.first is Map) ? _map(wanList.first) : const <String, dynamic>{};
    if (online == null && fw.isEmpty && wan.isEmpty) return null;
    return UbiquitiStatus(
      hostname: '',
      firmware: fw,
      uptimeSeconds: null,
      ssid: '',
      mode: _workModeName(_s(router['workMode'])),
      signalDbm: null,
      noiseFloorDbm: null,
      ccqPercent: null,
      distanceMeters: null,
      txRateKbps: null,
      rxRateKbps: null,
      lanPorts: const [],
      peerMac: null,
      peerCount: online,
      baseUrl: baseUrl,
      vendor: TendaWmService.vendor,
      model: '',
      wanOnlineSeconds: _int(wan['wanConnectTime']),
      wanType: _s(wan['wanType']),
      clients: const [],
      wanLinkMbps: null,
    );
  }
}

/// واي فاي «Web Master» — وحدة `WifiBasicGet`/`WifiBasicSet` (module `wireless_ssid.js`).
class TendaWmWifi {
  TendaWmWifi._();

  static bool _open(Object? sec) {
    final s = '${sec ?? ''}'.trim().toLowerCase();
    return s.isEmpty || s == 'none' || s == 'off' || s == 'disable';
  }

  static String _label(Object? sec) {
    final s = '${sec ?? ''}'.trim();
    if (s.isEmpty) return '';
    if (_open(s)) return 'مفتوحة';
    final u = s.toUpperCase().replaceAll(RegExp(r'[/_-]?(AES|TKIP|PSK|SAE|MIXED)+$'), '');
    return switch (u) { 'WPAWPA2' || 'WPA&WPA2' || 'WPA/WPA2' || 'WPA12' => 'WPA/WPA2', 'WPA3WPA2' || 'WPA23' => 'WPA2/WPA3', '' => s.toUpperCase(), _ => u };
  }

  static bool _enabled(Object? v) => '${v ?? '1'}'.trim().toLowerCase() != '0' && '${v ?? '1'}'.trim().toLowerCase() != 'false' && '${v ?? '1'}'.trim().toLowerCase() != 'off';

  /// الحقول العشرة كما ترسلها/تقرأها الصفحة (module `wireless_ssid.js` getSubmitData) — بالترتيب نفسه.
  static const fields = ['wrlEn', 'wrlEn_5g', 'security', 'security_5g', 'ssid', 'ssid_5g', 'hideSsid', 'hideSsid_5g', 'wrlPwd', 'wrlPwd_5g'];

  static bool _has5g(Map<String, dynamic> w) => w.containsKey('ssid_5g') || w.containsKey('wrlPwd_5g');

  /// الوحدة ⇒ الشبكات (٢.٤ ثمّ ٥ إن وُجدت).
  static List<RouterWifi> parse(Map<String, dynamic> w) {
    final has5 = _has5g(w);
    final out = <RouterWifi>[
      RouterWifi(
        band: has5 ? '2.4G' : '',
        ssid: '${w['ssid'] ?? ''}',
        password: _open(w['security']) ? null : '${w['wrlPwd'] ?? ''}',
        enabled: _enabled(w['wrlEn']),
        security: _label(w['security']),
        ref: '24',
      ),
    ];
    if (has5) {
      out.add(RouterWifi(
        band: '5G',
        ssid: '${w['ssid_5g'] ?? ''}',
        password: _open(w['security_5g']) ? null : '${w['wrlPwd_5g'] ?? ''}',
        enabled: _enabled(w['wrlEn_5g']),
        security: _label(w['security_5g']),
        ref: '5',
      ));
    }
    return out;
  }

  /// جسم `WifiBasicSet`: الحقول المقروءة كما هي، مع تبديل كلمة السرّ أو الاسم. [newPass] للنطاقين غير المفتوحين؛ [names] بمرجع
  /// الشبكة (`24`/`5`). null ⇒ لا شيء يُغيَّر فعلاً.
  static String? submit(Map<String, dynamic> w, {String? newPass, Map<String, String>? names}) {
    final has5 = _has5g(w);
    final v = <String, String>{};
    for (final f in fields) {
      if (!has5 && f.endsWith('_5g')) continue;
      if (!w.containsKey(f) || w[f] == null) continue;
      v[f] = '${w[f]}';
    }
    var any = false;
    if (newPass != null) {
      if (v.containsKey('wrlPwd') && !_open(v['security'])) {
        v['wrlPwd'] = newPass;
        any = true;
      }
      if (has5 && v.containsKey('wrlPwd_5g') && !_open(v['security_5g'])) {
        v['wrlPwd_5g'] = newPass;
        any = true;
      }
    }
    if (names != null) {
      final n24 = names['24'];
      if (n24 != null && v.containsKey('ssid')) {
        v['ssid'] = n24;
        any = true;
      }
      final n5 = names['5'];
      if (n5 != null && has5 && v.containsKey('ssid_5g')) {
        v['ssid_5g'] = n5;
        any = true;
      }
    }
    if (!any) return null;
    return [for (final e in v.entries) '${e.key}=${Uri.encodeComponent(e.value)}'].join('&');
  }
}

class TendaWmService {
  TendaWmService._();

  static const vendor = 'tendawm';

  static const _connect = Duration(seconds: 4);
  static const _read = Duration(seconds: 8);

  /// للاختبار: أصل الجهاز (منفذٌ محلّيّ لجهازٍ وهميّ).
  @visibleForTesting
  static String Function(String host) baseFor = (h) => 'http://$h';

  static final _issues = <String, ({TendaWmIssue issue, String trace, DateTime at})>{};
  static final _rejected = <String, Set<String>>{};
  static final _locked = <String>{};
  static final _rnd = Random();

  static ({TendaWmIssue issue, String trace})? lastIssue(String host) {
    final i = _issues[host.trim()];
    return i == null ? null : (issue: i.issue, trace: i.trace);
  }

  /// «حفظ وفحص الجهاز»: المرفوض يُجرَّب ثانيةً (والمقفول يُنسى — ينفكّ القفل بالوقت على الجهاز).
  static void forget(String host) {
    final h = host.trim();
    _issues.remove(h);
    _rejected.remove(h);
    _locked.remove(h);
  }

  static void reset() {
    _issues.clear();
    _rejected.clear();
    _locked.clear();
  }

  static void _note(String host, TendaWmIssue issue, String trace) => _issues[host] = (issue: issue, trace: trace, at: DateTime.now());

  static String _r() => _rnd.nextDouble().toString();

  static RouterFail _fail(String h) => switch (_issues[h]?.issue) {
        TendaWmIssue.rejected => RouterFail.rejected,
        TendaWmIssue.busy => RouterFail.busy,
        TendaWmIssue.locked => RouterFail.locked,
        TendaWmIssue.unreachable => RouterFail.unreachable,
        _ => RouterFail.failed,
      };

  static Future<({int status, HttpHeaders headers, String body})?> _send(
    String host,
    String method,
    String path, {
    String? cookie,
    String? form,
    String referer = '/main.html',
    Duration? timeout,
  }) async {
    final base = baseFor(host);
    final client = DeviceNet.cpeHttp(HttpClient()..connectionTimeout = _connect);
    try {
      final req = await client.openUrl(method, Uri.parse('$base$path')).timeout(_connect);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.refererHeader, '$base$referer');
      if (cookie != null && cookie.isNotEmpty) req.headers.set(HttpHeaders.cookieHeader, cookie);
      if (form != null) {
        final bytes = utf8.encode(form);
        req.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
        req.contentLength = bytes.length;
        req.add(bytes);
      } else {
        req.headers.set('X-Requested-With', 'XMLHttpRequest');
      }
      final res = await req.close().timeout(timeout ?? _read);
      final bytes = await res.fold<List<int>>(<int>[], (a, b) => a..addAll(b)).timeout(timeout ?? _read);
      return (status: res.statusCode, headers: res.headers, body: utf8.decode(bytes, allowMalformed: true));
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static String _cookieFrom(HttpHeaders h) {
    final out = <String>[];
    for (final c in h[HttpHeaders.setCookieHeader] ?? const <String>[]) {
      final kv = c.split(';').first.trim();
      if (kv.contains('=')) out.add(kv);
    }
    return out.join('; ');
  }

  /// أهو Web Master؟ ترويسة `Server: Http Server` مع اسم Tenda/Web Master (يميّزه عن GoAhead).
  static Future<bool> detect(String host) async {
    final r = await _send(host.trim(), 'GET', '/', referer: '/', timeout: const Duration(seconds: 5));
    if (r == null) return false;
    final server = (r.headers.value(HttpHeaders.serverHeader) ?? '').toLowerCase();
    if (!server.contains('http server')) return false;
    final loc = (r.headers.value(HttpHeaders.locationHeader) ?? '').toLowerCase();
    final body = r.body.toLowerCase();
    return loc.contains('main.html') || body.contains('web master') || body.contains('tenda') || body.contains('reasy');
  }

  static int? _code(String body) {
    final t = body.trim();
    final n = int.tryParse(t);
    if (n != null) return n;
    try {
      final j = jsonDecode(t);
      if (j is Map) return int.tryParse('${j['errCode'] ?? j['code'] ?? ''}');
    } catch (_) {}
    return null;
  }

  /// دخولٌ واحد ⇒ كوكي الجلسة (`password`)، وإلّا null والسبب في [lastIssue]. المقفول والمرفوض لا يُرسلان ثانيةً (القفل خطير).
  static Future<String?> _login(String h, String pass) async {
    if (_locked.contains(h)) {
      _note(h, TendaWmIssue.locked, 'remembered-lock');
      return null;
    }
    final key = md5.convert(utf8.encode(pass)).toString();
    if (_rejected[h]?.contains(key) ?? false) {
      _note(h, TendaWmIssue.rejected, 'remembered');
      return null;
    }
    final form = 'username=admin&password=$key';
    final r = await _send(h, 'POST', '/login/Auth', form: form, referer: '/');
    if (r == null) {
      _note(h, TendaWmIssue.unreachable, 'login no-reply');
      return null;
    }
    final code = _code(r.body);
    if (code == 4) {
      _locked.add(h);
      _note(h, TendaWmIssue.locked, 'login locked');
      return null;
    }
    if (code == 3) {
      _note(h, TendaWmIssue.busy, 'already logged in');
      return null;
    }
    if (code == 1 || code == 2) {
      (_rejected[h] ??= <String>{}).add(key);
      _note(h, TendaWmIssue.rejected, 'login rejected $code');
      return null;
    }
    final cookie = _cookieFrom(r.headers);
    if (cookie.isNotEmpty) return cookie; // code 0 أو لا رقم + كوكي = قبول
    _note(h, TendaWmIssue.readFailed, 'login no cookie (code $code)');
    return null;
  }

  static Future<void> _logout(String h, String cookie) async {
    await _send(h, 'GET', '/goform/exit?${_r()}', cookie: cookie, timeout: const Duration(seconds: 4));
  }

  static Future<Map<String, dynamic>?> _json(String h, String path, String cookie) async {
    final r = await _send(h, 'GET', path, cookie: cookie);
    if (r == null || r.status != 200) return null;
    try {
      final j = jsonDecode(r.body);
      return j is Map ? Map<String, dynamic>.from(j) : null;
    } catch (_) {
      return null; // صفحة دخولٍ بدل JSON = الجلسة سقطت
    }
  }

  static int? _errCode(String body) {
    try {
      final j = jsonDecode(body);
      if (j is Map) return int.tryParse('${j['errCode']}');
    } catch (_) {}
    return null;
  }

  /// قراءةٌ كاملة: دخول ⇒ `GetRouterStatus` ⇒ خروجٌ دائماً. null ⇒ السبب في [lastIssue].
  static Future<UbiquitiStatus?> readOnce(String host, String password) async {
    final h = host.trim();
    final cookie = await _login(h, password);
    if (cookie == null) return null;
    try {
      final st = await _json(h, '/goform/GetRouterStatus?${_r()}', cookie);
      if (st == null) {
        _note(h, TendaWmIssue.readFailed, 'status unreadable');
        return null;
      }
      final snap = TendaWmParse.status(router: st, baseUrl: baseFor(h));
      if (snap == null) {
        _note(h, TendaWmIssue.readFailed, 'status without data');
        return null;
      }
      _issues.remove(h);
      return snap;
    } finally {
      await _logout(h, cookie);
    }
  }

  static Future<RouterSample?> sample(String host, String password) async {
    final h = host.trim();
    final cookie = await _login(h, password);
    if (cookie == null) return null;
    try {
      final st = await _json(h, '/goform/GetRouterStatus?${_r()}', cookie);
      if (st == null) return null;
      final wanList = st['wanInfo'];
      final wan = (wanList is List && wanList.isNotEmpty && wanList.first is Map) ? Map<String, dynamic>.from(wanList.first as Map) : const <String, dynamic>{};
      int? bps(Object? v) {
        final n = TendaWmParse._int(v);
        return n == null ? null : n * 1024 * 8; // KB/s ⇒ bps (كعائلة tenda؛ الوحدة تُؤكَّد حيّاً)
      }

      return RouterSample(
        downBps: bps(wan['wanDownloadSpeed']),
        upBps: bps(wan['wanUploadSpeed']),
        online: TendaWmParse._int(st['clientNum']),
        at: DateTime.now(),
      );
    } finally {
      await _logout(h, cookie);
    }
  }

  static Future<Map<String, dynamic>?> _wifiCfg(String h, String cookie) => _json(h, '/goform/WifiBasicGet?${_r()}', cookie);

  static Future<RouterResult<List<RouterWifi>>> readWifi(String host, String password) async {
    final h = host.trim();
    final cookie = await _login(h, password);
    if (cookie == null) return RouterResult.fail(_fail(h), _issues[h]?.trace);
    try {
      final w = await _wifiCfg(h, cookie);
      return w == null ? const RouterResult.fail(RouterFail.failed, 'wifi read') : RouterResult.ok(TendaWmWifi.parse(w));
    } finally {
      await _logout(h, cookie);
    }
  }

  static Future<RouterResult<List<RouterWifi>>> setWifiPassword(String host, String password, String newPass) =>
      _applyWifi(host, password, newPass: newPass);

  static Future<RouterResult<List<RouterWifi>>> setWifiNames(String host, String password, Map<String, String> names) =>
      _applyWifi(host, password, names: names);

  /// حفظ الواي فاي (`WifiBasicSet`) ثمّ قراءةٌ تؤكّد — كلمة سرٍّ أو اسماً.
  static Future<RouterResult<List<RouterWifi>>> _applyWifi(String host, String password, {String? newPass, Map<String, String>? names}) async {
    final h = host.trim();
    final cookie = await _login(h, password);
    if (cookie == null) return RouterResult.fail(_fail(h), _issues[h]?.trace);
    try {
      final w = await _wifiCfg(h, cookie);
      if (w == null) return const RouterResult.fail(RouterFail.failed, 'wifi read');
      final body = TendaWmWifi.submit(w, newPass: newPass, names: names);
      if (body == null) return const RouterResult.fail(RouterFail.noPsk);
      final r = await _send(h, 'POST', '/goform/WifiBasicSet', cookie: cookie, form: body, timeout: const Duration(seconds: 15));
      if (r != null) {
        final code = _errCode(r.body);
        if (code != null && code != 0) return RouterResult.fail(RouterFail.failed, 'WifiBasicSet $code');
      }
      // الحفظ يعيد تشغيل الواي فاي — مهلةٌ قصيرة ثمّ قراءةٌ تحسم (ردٌّ ضائع لا يُحكم عليه)
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      final after = await _wifiCfg(h, cookie);
      if (after == null) return const RouterResult.fail(RouterFail.failed, 'verify read');
      final list = TendaWmWifi.parse(after);
      final ok = newPass != null
          ? list.where((e) => e.password != null).every((e) => e.password == newPass)
          : (names ?? const {}).entries.every((e) => list.where((w) => w.ref == e.key).every((w) => w.ssid == e.value));
      return ok ? RouterResult.ok(list) : const RouterResult.fail(RouterFail.failed, 'not saved');
    } finally {
      await _logout(h, cookie);
    }
  }

  /// إعادة التشغيل — المسار مُرجَّحٌ `goform/SysToolReboot` (⚠️ لم يُؤكَّد حيّاً؛ انظر رأس الملفّ). النجاح = `errCode:0` أو انقطاعٌ بلا ردّ.
  static Future<RouterResult<RouterReboot>> reboot(String host, String password) async {
    final h = host.trim();
    final cookie = await _login(h, password);
    if (cookie == null) return RouterResult.fail(_fail(h), _issues[h]?.trace);
    final r = await _send(h, 'POST', '/goform/SysToolReboot', cookie: cookie, form: '', timeout: const Duration(seconds: 10));
    if (r == null) return const RouterResult.ok(RouterReboot(confirmed: false));
    final code = _errCode(r.body);
    if (code == 0 || code == 100) return const RouterResult.ok(RouterReboot(confirmed: true));
    await _logout(h, cookie);
    return RouterResult.fail(RouterFail.failed, 'SysToolReboot $code');
  }
}
