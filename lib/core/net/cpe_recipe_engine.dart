import 'dart:convert';
import 'dart:io';

import '../../models/device_health.dart';
import 'cpe_recipe.dart';
import 'device_net.dart';

enum CpeIssue { rejected, busy, locked, unreachable, readFailed, needsCredentials }

/// محرّك «الكاشف»: ينفّذ [CpeRecipe] (بياناتٌ من الخادم) على جهازٍ حقيقيّ عبر DeviceNet (فيعمل بوضع VPN كبقيّة قرّاء الـCPE).
/// ⛔ حدودٌ يفرضها المحرّك لا الوصفة: نفس عنوان الجهاز، مسارات تبدأ بـ`/` بلا `..` ولا `://`، GET/POST فقط، ≤[_maxReq] طلباً،
/// محاولةٌ واحدة لكلّ اعتماد ثمّ يُتذكّر الرفض (لا قفلٌ للأجهزة)، وفحص «مقفول/مشغول» قبل أيّ دخول. لا كتابة هنا (قراءةٌ فقط).
class CpeRecipeEngine {
  CpeRecipeEngine._();

  static const _maxReq = 15;
  static const _connect = Duration(seconds: 5);
  static const _read = Duration(seconds: 12);

  /// أصل الجهاز (منفذٌ محلّيّ للاختبار).
  static String Function(String host) baseFor = (h) => 'http://$h';

  static final _issues = <String, ({CpeIssue issue, String trace, DateTime at})>{};
  static final _rejected = <String, Set<String>>{}; // host ⇒ بصمات اعتمادٍ مرفوضة

  static ({CpeIssue issue, String trace})? lastIssue(String host) {
    final i = _issues[host.trim()];
    return i == null ? null : (issue: i.issue, trace: i.trace);
  }

  static void _note(String h, CpeIssue issue, String trace) => _issues[h] = (issue: issue, trace: trace, at: DateTime.now());

  static void forget(String host) {
    final h = host.trim();
    _issues.remove(h);
    _rejected.remove(h);
  }

  static void reset() {
    _issues.clear();
    _rejected.clear();
  }

  static bool _safePath(String p) => p.startsWith('/') && !p.contains('://') && !p.contains('..');

  static String _cookie(HttpHeaders h, String? name) {
    final out = <String>[];
    for (final c in h[HttpHeaders.setCookieHeader] ?? const <String>[]) {
      final first = c.split(';').first.trim();
      if (!first.contains('=')) continue;
      if (name == null || name.isEmpty || first.startsWith('$name=')) out.add(first);
    }
    return out.join('; ');
  }

  /// عدّاد الطلبات لكلّ تنفيذٍ (يُفرض الحدّ ضمنه).
  static Future<({int status, Map<String, String> headers, HttpHeaders raw, String body})?> _req(
    _Ctx ctx,
    String method,
    String path, {
    String? cookie,
    String? body,
  }) async {
    if (ctx.n >= _maxReq || !(method == 'GET' || method == 'POST') || !_safePath(path)) return null;
    ctx.n++;
    final base = baseFor(ctx.host);
    final client = DeviceNet.cpeHttp(HttpClient()
      ..connectionTimeout = _connect
      ..badCertificateCallback = (_, __, ___) => true);
    try {
      final req = await client.openUrl(method, Uri.parse('$base$path')).timeout(_connect);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.refererHeader, '$base/');
      if (cookie != null && cookie.isNotEmpty) req.headers.set(HttpHeaders.cookieHeader, cookie);
      if (body != null) {
        final bytes = utf8.encode(body);
        req.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
        req.contentLength = bytes.length;
        req.add(bytes);
      } else {
        req.headers.set('X-Requested-With', 'XMLHttpRequest');
      }
      final res = await req.close().timeout(_read);
      final raw = await res.fold<List<int>>(<int>[], (a, b) => a..addAll(b)).timeout(_read);
      if (raw.length > 262144) return null; // ≤256KB
      final headers = <String, String>{};
      res.headers.forEach((k, v) => headers[k.toLowerCase()] = v.join(', '));
      return (status: res.statusCode, headers: headers, raw: res.headers, body: utf8.decode(raw, allowMalformed: true));
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Object? _parse(String fmt, String body) {
    if (fmt == 'json') {
      try {
        return jsonDecode(body);
      } catch (_) {
        return null;
      }
    }
    return body; // text/kv: نصٌّ خام للـregex
  }

  /// اختبار كتلة شرطٍ (CpeCondSet مخزَّنة raw في login) على ردّ.
  static bool _cond(Object? spec, int status, Map<String, String> headers, String body) {
    if (spec is! Map) return false;
    return CpeCondSet(all: [CpeCond.fromJson(Map<String, dynamic>.from(spec))]).test(status, headers, body);
  }

  /// أيّ وصفةٍ يطابقها هذا الجهاز (بلا دخول)؟ الأعلى prio، والتعادل ⇒ null (لا تخمين). [recipes] المدعومة فقط.
  static Future<CpeRecipe?> detect(String host, List<CpeRecipe> recipes) async {
    final c = _Ctx(host.trim());
    final root = await _req(c, 'GET', '/');
    if (root == null) return null;
    final matches = <CpeRecipe>[];
    for (final r in recipes) {
      if (!r.supported || r.detect.isEmpty) continue;
      if (r.detect.test(root.status, root.headers, root.body)) matches.add(r);
    }
    if (matches.isEmpty) return null;
    matches.sort((a, b) => b.prio.compareTo(a.prio));
    if (matches.length > 1 && matches[0].prio == matches[1].prio) return null; // غامض ⇒ لا تخمين
    return matches.first;
  }

  /// تنفيذ الوصفة باعتمادٍ واحد ⇒ لقطة أو null (السبب في [lastIssue]). المرفوض لا يُعاد.
  static Future<UbiquitiStatus?> readOnce(String host, CpeRecipe r, String password, {String username = ''}) async {
    final h = host.trim();
    if (!r.supported) {
      _note(h, CpeIssue.readFailed, 'unsupported recipe ${r.id}');
      return null;
    }
    final tag = '${r.id}:$username:${password.hashCode}';
    if (_rejected[h]?.contains(tag) ?? false) {
      _note(h, CpeIssue.rejected, 'remembered');
      return null;
    }
    final ctx = _Ctx(h);

    // فحص القفل قبل الدخول
    if (!r.preflight.isEmpty) {
      final pf = await _req(ctx, 'GET', '/');
      if (pf == null) {
        _note(h, CpeIssue.unreachable, 'preflight no-reply');
        return null;
      }
      if (r.preflight.test(pf.status, pf.headers, pf.body)) {
        _note(h, CpeIssue.locked, 'preflight locked/busy');
        return null;
      }
    }

    String cookie = '';
    final login = r.login;
    if (login != null && '${login['type']}' != 'none') {
      // nonce اختياريّ (md5b64nonce)
      String? nonce;
      if (login['nonce'] is Map) {
        final nj = Map<String, dynamic>.from(login['nonce'] as Map);
        final nr = await _req(ctx, '${nj['m'] ?? 'GET'}', '${nj['p'] ?? nj['get']}');
        if (nr == null) {
          _note(h, CpeIssue.unreachable, 'nonce no-reply');
          return null;
        }
        if (nj['json'] != null) {
          final j = _parse('json', nr.body);
          nonce = j is Map ? '${j[nj['json']] ?? ''}' : null;
        } else if (nj['re'] != null) {
          final m = RegExp('${nj['re']}').firstMatch(nr.body);
          nonce = m != null && m.groupCount >= 1 ? m.group(1) : null;
        }
        if (nonce == null || nonce.isEmpty) {
          _note(h, CpeIssue.readFailed, 'nonce missing');
          return null;
        }
      }
      final enc = r.pwEnc ?? 'plain';
      final body = '${login['body'] ?? ''}'
          .replaceAll('{u}', Uri.encodeQueryComponent(username))
          .replaceAll(RegExp(r'\{p(?::[a-z0-9]+)?\}'), Uri.encodeQueryComponent(CpePwEnc.encode(enc, password, nonce: nonce)))
          .replaceAll('{nonce}', nonce ?? '');
      final method = '${login['m'] ?? 'POST'}';
      final lr = await _req(ctx, method, '${login['post'] ?? login['p']}', body: method == 'POST' ? body : null);
      if (lr == null) {
        _note(h, CpeIssue.unreachable, 'login no-reply');
        return null;
      }
      cookie = _cookie(lr.raw, login['cookie_name'] as String?);
      // رفض/مشغول صريح
      if (_cond(login['reject'], lr.status, lr.headers, lr.body)) {
        (_rejected[h] ??= <String>{}).add(tag);
        _note(h, CpeIssue.rejected, 'login rejected');
        return null;
      }
      if (_cond(login['busy'], lr.status, lr.headers, lr.body)) {
        _note(h, CpeIssue.busy, 'login busy');
        return null;
      }
      // نجاح
      final ok = login['ok'];
      final okNow = ok is Map
          ? ((ok['cookie'] == true && cookie.isNotEmpty) ||
              (ok['status'] is num && lr.status == ok['status']) ||
              (ok['re'] != null && _cond(ok, lr.status, lr.headers, lr.body)))
          : cookie.isNotEmpty;
      if (!okNow) {
        _note(h, CpeIssue.readFailed, 'login not ok (${lr.status})');
        return null;
      }
    }

    // القراءة
    final sources = <String, Object?>{};
    for (final rd in r.read) {
      final res = await _req(ctx, '${rd['m'] ?? 'GET'}', '${rd['get'] ?? rd['p']}', cookie: cookie.isEmpty ? null : cookie);
      if (res == null || res.status != 200) {
        _note(h, CpeIssue.readFailed, 'read ${rd['as']} ${res?.status ?? 'no-reply'}');
        return null;
      }
      sources['${rd['as'] ?? 'r'}'] = _parse('${rd['fmt'] ?? 'json'}', res.body);
    }

    // الاستخراج إلى الحقول المعروفة
    int? asInt(Object? v) => v is int ? v : (v is num ? v.round() : (v is String ? int.tryParse(v) : null));
    String asStr(Object? v) => v == null ? '' : '$v';
    final ex = r.extract;
    Object? f(String k) => ex[k] is Map ? CpeExtract.apply(sources, Map<String, dynamic>.from(ex[k] as Map)) : null;
    final clients = asInt(f('clients'));
    final wanType = asStr(f('wanType'));
    final model = asStr(f('model'));
    final firmware = asStr(f('firmware'));
    final wanMbps = asInt(f('wanLinkMbps'));
    final wanUp = asInt(f('wanOnlineSeconds'));
    final ssid = asStr(f('ssid'));
    // لا لقطةٌ كاذبة: لا بدّ من حقلٍ واحد على الأقلّ
    if (clients == null && wanType.isEmpty && model.isEmpty && firmware.isEmpty && wanMbps == null && wanUp == null && ssid.isEmpty) {
      _note(h, CpeIssue.readFailed, 'extract empty');
      return null;
    }
    _rejected[h]?.remove(tag);
    _issues.remove(h);
    return UbiquitiStatus(
      hostname: '',
      firmware: firmware,
      uptimeSeconds: asInt(f('uptimeSeconds')),
      ssid: ssid,
      mode: r.kind == CpeKind.radio ? '' : 'router',
      signalDbm: asInt(f('signalDbm')),
      noiseFloorDbm: asInt(f('noiseFloorDbm')),
      ccqPercent: asInt(f('ccqPercent')),
      distanceMeters: null,
      txRateKbps: asInt(f('txRateKbps')),
      rxRateKbps: asInt(f('rxRateKbps')),
      rxBytes: asInt(f('rxBytes')),
      txBytes: asInt(f('txBytes')),
      lanPorts: const [],
      peerMac: null,
      peerCount: clients,
      baseUrl: baseFor(h),
      vendor: r.vendor,
      model: model,
      wanOnlineSeconds: wanUp,
      wanType: wanType,
      wanLinkMbps: wanMbps,
      recipeKind: r.kind.name,
    );
  }
}

/// سياق تنفيذٍ واحد — عدّاد الطلبات والعنوان (الحدّ يُفرض عليه).
class _Ctx {
  _Ctx(this.host);
  final String host;
  int n = 0;
}
