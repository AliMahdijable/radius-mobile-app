import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../api/device_reach.dart' show DeviceReach;
import '../../models/device_health.dart';
import 'cpe_recipe.dart';
import 'device_net.dart';

enum CpeIssue { rejected, busy, locked, unreachable, readFailed, needsCredentials }

/// لماذا لم تُعرف وصفة الجهاز: لم يردّ · لا وصفة تطابقه · تطابقه وصفتان بأولويّةٍ واحدة (لا تخمين) · أو أوّله لوصفةٍ ولم تصل صفحة
/// تأكيدها (شبكةٌ بطيئة) — فلا هو معروفٌ ولا مجهول، ويُسأل بالفحص التالي.
enum CpeMiss { silent, none, tie, unsure }

/// صفحةٌ من الجهاز كما ردّت بلا دخول، والباب الذي ردّ — بأولاها يحكم التعرّف، ومنها بصمة المجهول (طلبٌ واحدٌ للاثنين).
class CpeHello {
  const CpeHello(
      {required this.status, required this.headers, required this.body, this.port = 80, this.tls = false, this.host = '', this.path = '/', this.open});
  final int status, port;
  final Map<String, String> headers; // أسماؤها بحروفٍ صغيرة
  final String body, host, path;
  final bool tls;

  /// يفتح ما تأخذ إليه هذه الصفحة على الجهاز نفسه — GET واحد بلا دخول. null ⇒ هي نفسها، أو مسارٌ لا يُطلب، أو لم يردّ.
  final Future<CpeHello?> Function(String to)? open;
}

typedef CpeLook = ({CpeRecipe? recipe, CpeHello? page, CpeMiss? miss});

/// محرّك «الكاشف»: ينفّذ [CpeRecipe] (بياناتٌ من الخادم) على جهازٍ حقيقيّ عبر DeviceNet (فيعمل بوضع VPN كبقيّة قرّاء الـCPE).
/// ⛔ حدودٌ يفرضها المحرّك لا الوصفة: نفس عنوان الجهاز، مسارات تبدأ بـ`/` بلا `..` ولا `://`، GET/POST فقط، ≤[_maxReq] طلباً،
/// ردٌّ ≤[_maxBody]، مهلةٌ للقراءة كلّها، محاولةٌ واحدة لكلّ اعتماد ثمّ يُتذكّر الرفض (لا قفلٌ للأجهزة)، وفحص «مقفول/مشغول» قبل أيّ دخول.
/// لا كتابة هنا (قراءةٌ فقط — [CpeGuard.writes])، ووصفةٌ لا نفهمها كاملةً لا تُشغَّل ([CpeRecipe.problems]).
class CpeRecipeEngine {
  CpeRecipeEngine._();

  static const _maxReq = kCpeMaxRequests;
  static const _maxProbes = 4;
  static const _maxBody = 262144;
  static const _connect = Duration(seconds: 5);
  static const _read = Duration(seconds: 12);

  /// أطول ما تأخذه قراءةٌ كاملة أو تعرّف — جهازٌ يجرّ كلّ طلبٍ إلى مهلته لا يعلّق الفحص دقائق.
  static const _maxTotal = Duration(seconds: 45);

  /// دخولٌ لم يُفهم ردّه، أو جهازٌ قال «مقفول»: لا يُعاد قبلها — إعادة المحاولة كلّ جولةٍ هي ما يقفل الأجهزة.
  static const holdFor = Duration(minutes: 10);

  /// مهلة الخروج من الجلسة بعد القراءة — ولو انتهت مهلتها: جهازٌ يبقى مشغولاً بجلستنا يمنع صاحبه.
  static const _leave = Duration(seconds: 6);

  /// أصل الجهاز (منفذٌ محلّيّ للاختبار).
  static String Function(String host) baseFor = (h) => 'http://$h';

  /// أصله حين لا تكون واجهته على 80 (`base`: ‏tls أو port).
  static String Function(String host, int port, bool tls) doorFor = _door;
  static String _door(String h, int port, bool tls) => tls ? (port == 443 ? 'https://$h' : 'https://$h:$port') : 'http://$h:$port';

  /// الساعة (تُحقن في الاختبار).
  static DateTime Function() clock = DateTime.now;

  static final _issues = <String, ({CpeIssue issue, String trace, DateTime at})>{};
  static final _rejected = <String, Set<String>>{}; // host ⇒ بصمات اعتمادٍ مرفوضة، لا تُعاد حتى [forget]
  static final _refusals = <String, Set<String>>{}; // host ⇒ ما رفضه بهذه الجلسة، الأقدم أوّلاً ([inTurn])
  static final _held = <String, ({CpeIssue issue, DateTime until})>{}; // «host» مقفول أو يستريح، أو «host|اعتماد» لم يُفهم ردّه
  static final _silent = <String, int>{}; // «host|اعتماد» ⇒ كم دخولاً متتالياً قطعه الجهاز بلا ردّ
  static final _running = <String, Future<UbiquitiStatus?>>{}; // «host|اعتماد» ⇒ القراءة الجارية (طلبان معاً = دخولٌ واحد)
  static final _random = Random();

  static ({CpeIssue issue, String trace})? lastIssue(String host) {
    final i = _issues[host.trim()];
    return i == null ? null : (issue: i.issue, trace: i.trace);
  }

  static void _note(String h, CpeIssue issue, String trace) => _issues[h] = (issue: issue, trace: trace, at: clock());

  static void forget(String host) {
    final h = host.trim();
    _issues.remove(h);
    _rejected.remove(h);
    _held.removeWhere((k, _) => k == h || k.startsWith('$h|'));
    _silent.removeWhere((k, _) => k.startsWith('$h|'));
  }

  static void reset() {
    _issues.clear();
    _rejected.clear();
    _refusals.clear();
    _held.clear();
    _silent.clear();
    _running.clear();
  }

  /// يعيد ما حُقن للاختبار.
  @visibleForTesting
  static void restoreSeams() {
    baseFor = (h) => 'http://$h';
    doorFor = _door;
    clock = DateTime.now;
  }

  static void _hold(String key, CpeIssue issue) => _held[key] = (issue: issue, until: clock().add(holdFor));

  static CpeIssue? _heldIssue(String key) {
    final x = _held[key];
    if (x == null) return null;
    if (clock().isBefore(x.until)) return x.issue;
    _held.remove(key);
    return null;
  }

  /// باب الوصفة: منفذها، وhttps أم لا.
  static ({int port, bool tls}) _doorOf(CpeRecipe r) => (port: r.port ?? (r.tls ? 443 : 80), tls: r.tls);

  static String _origin(String host, ({int port, bool tls}) d) => !d.tls && d.port == 80 ? baseFor(host) : doorFor(host, d.port, d.tls);

  static String _base(String host, CpeRecipe r) => _origin(host, _doorOf(r));

  /// «IP:منفذ» من إعداد الوكيل: جهازٌ بعينه خلف التوجيه — بابه هذا وحده، وغيره على العنوان نفسه جهازٌ آخر.
  static int? _ownPort(String h) => h.contains(':') ? int.tryParse(h.substring(h.lastIndexOf(':') + 1)) : null;

  static CpeHello _hello(_Ctx ctx, _Reply r, ({int port, bool tls}) door, String base, [String path = '/']) => CpeHello(
      status: r.status, headers: r.headers, body: r.body, port: door.port, tls: door.tls, host: ctx.host, path: path,
      open: (to) => _open(ctx, door, base, path, to));

  /// ما تأخذ إليه صفحةٌ من الجهاز — على الجهاز نفسه مهما قال التحويل: يذكر اسماً (`tplinkwifi.net`) أو عنوانه الداخليّ، فيُؤخذ منه
  /// المسار والمنفذ وحدهما.
  static Future<CpeHello?> _open(_Ctx ctx, ({int port, bool tls}) door, String base, String path, String to) async {
    final Uri u;
    try {
      u = Uri.parse('${door.tls ? 'https' : 'http'}://${ctx.host.split(':').first}:${door.port}$path').resolve(to);
    } on FormatException {
      return null;
    }
    final at = _ownPort(ctx.host) != null ? door : (port: u.port, tls: u.isScheme('https'));
    final next = '${u.path.isEmpty ? '/' : u.path}${u.hasQuery ? '?${u.query}' : ''}';
    if ((at == door ? next == path : !CpeLint.ports.contains(at.port)) || CpeGuard.writes(next)) return null;
    ctx.extend(_connect + _read);
    final origin = at == door ? base : _origin(ctx.host, at);
    final r = await _req(ctx, 'GET', next, base: origin);
    return r == null ? null : _hello(ctx, r, at, origin, next);
  }

  /// طلبٌ واحد (الحدود كلّها هنا). null ⇒ لا ردّ، و[_Ctx.refused] تقول هل رُفض الاتّصال نفسه.
  static Future<_Reply?> _req(
    _Ctx ctx,
    String method,
    String path, {
    String? base,
    String? body,
    String ct = 'form',
    Map<String, String> headers = const {},
  }) async {
    ctx.refused = false;
    if (ctx.n >= _maxReq || !(method == 'GET' || method == 'POST') || !CpeGuard.safePath(path)) return null;
    final left = ctx.left;
    if (left <= Duration.zero) return null;
    Duration cap(Duration d) => d < left ? d : left;
    ctx.n++;
    final origin = base ?? ctx.base;
    final client = DeviceNet.cpeHttp(HttpClient()
      ..connectionTimeout = _connect
      ..badCertificateCallback = (_, __, ___) => true);
    try {
      final req = await client.openUrl(method, Uri.parse('$origin$path')).timeout(cap(_connect));
      req.followRedirects = false;
      req.headers.set(HttpHeaders.refererHeader, '$origin/');
      final cookie = ctx.cookieHeader;
      if (cookie.isNotEmpty) req.headers.set(HttpHeaders.cookieHeader, cookie);
      if (ctx.authorization != null) req.headers.set(HttpHeaders.authorizationHeader, ctx.authorization!);
      headers.forEach((k, v) => req.headers.set(k, v, preserveHeaderCase: true));
      if (body != null) {
        final bytes = utf8.encode(body);
        req.headers.contentType = switch (ct) {
          'json' => ContentType('application', 'json', charset: 'utf-8'),
          'xml' => ContentType('text', 'xml', charset: 'utf-8'),
          'text' => ContentType('text', 'plain', charset: 'utf-8'),
          _ => ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8'),
        };
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(cap(_read));
      final raw = <int>[];
      await for (final chunk in res.timeout(cap(_read))) {
        raw.addAll(chunk);
        if (raw.length > _maxBody || ctx.left <= Duration.zero) return null; // ≤256KB، وقطراتٌ لا تنتهي ليست ردّاً
      }
      final h = <String, String>{};
      res.headers.forEach((k, v) => h[k.toLowerCase()] = v.join(', '));
      final reply = _Reply(res.statusCode, h, res.headers[HttpHeaders.setCookieHeader] ?? const [], utf8.decode(raw, allowMalformed: true));
      ctx.keep(reply);
      return reply;
    } catch (e) {
      ctx.refused = DeviceReach.isRefused(e);
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static List<CpeRecipe> _usable(List<CpeRecipe> recipes) => [
        for (final r in recipes)
          if (r.caps.enabled && r.supported && !r.detect.isEmpty) r
      ];

  /// أيّ وصفةٍ يطابقها هذا الجهاز (بلا دخول)؟ الأعلى prio، والتعادل ⇒ null (لا تخمين). [recipes] المدعومة والمفعّلة فقط.
  /// طلبٌ واحد على `/`، ومعه صفحةٌ ثانية (`detect.probe`) لمن تطابق أوّلها وطلبتها وصفته فقط. ومن واجهته على منفذٍ آخر (يرفض 80،
  /// أو يحوّل منه إلى https) يُسأل هناك إن كانت بين الوصفات من هي عليه.
  static Future<CpeRecipe?> detect(String host, List<CpeRecipe> recipes) async {
    final usable = _usable(recipes);
    return usable.isEmpty ? null : (await _look(host.trim(), usable, page: false)).recipe;
  }

  /// كـ[detect]، ومعه صفحته الأولى — فمن لم تُعرف وصفته تُبصم صفحته بلا طلبٍ ثانٍ. يسأل الجهاز ولو لم تكن هناك وصفات (بصمات
  /// المجهول تُجمع من أوّل يوم)، ومن واجهته على https وحدها يُسأل على 443 مرّةً ولو لم تكن لوصفةٍ عليه.
  static Future<CpeLook> look(String host, List<CpeRecipe> recipes) => _look(host.trim(), _usable(recipes), page: true);

  static Future<CpeLook> _look(String h, List<CpeRecipe> usable, {required bool page}) async {
    final ctx = _Ctx(h, baseFor(h), clock().add(_maxTotal));
    final own = _ownPort(h);
    CpeHello? first;
    var unsure = false; // بابُ وصفةٍ صمت (لا رفضَ اتّصالٍ)، أو لم تصل صفحة تأكيدها
    final plain = await _req(ctx, 'GET', '/');
    if (plain != null && !plain.toTls) first = _hello(ctx, plain, (port: own ?? 80, tls: false), ctx.base);
    final matches = [
      if (plain != null)
        for (final r in usable)
          if (r.detect.test(plain.status, plain.headers, plain.body)) r
    ];
    if (plain == null ? ctx.refused : plain.toTls) {
      const https = (port: 443, tls: true);
      final doors = {
        for (final r in usable)
          if (r.tls || (plain == null && (r.port ?? 80) != 80)) _doorOf(r)
      }.take(2).toSet();
      // باب البصمة وحدها: لمن عنوانه بلا منفذ (منفذٌ محدَّدٌ جهازٌ بعينه خلف التوجيه — و443 على عنوانه جهازٌ آخر)
      for (final door in {...doors, if (page && own == null) https}) {
        if (matches.isNotEmpty) break;
        if (first != null && !doors.contains(door)) break; // عُرفت صفحته من باب وصفة
        final base = _origin(h, door), x = await _req(ctx, 'GET', '/', base: base);
        if (x == null) {
          if (doors.contains(door) && !ctx.refused) unsure = true;
          continue;
        }
        first ??= _hello(ctx, x, door, base);
        matches.addAll([
          for (final r in usable)
            if (_doorOf(r) == door && r.detect.test(x.status, x.headers, x.body)) r
        ]);
      }
      // حوّل إلى https وصمتَ هناك: تحويله نفسه هو ما نعرفه عنه
      if (plain != null) first ??= _hello(ctx, plain, (port: own ?? 80, tls: false), ctx.base);
    }
    matches.sort((a, b) => b.prio.compareTo(a.prio));

    // الأعلى أوّلاً: طبقةٌ طبقة، ولا يُسأل الجهاز عن الأدنى ما دام الأعلى حسم
    final pages = <String, _Reply?>{};
    for (var i = 0; i < matches.length;) {
      final prio = matches[i].prio;
      final sure = <CpeRecipe>[];
      for (; i < matches.length && matches[i].prio == prio; i++) {
        final r = matches[i];
        final probe = r.probe;
        if (probe == null) {
          sure.add(r);
          continue;
        }
        final base = _base(h, r);
        final key = '$base${probe.path}';
        if (!pages.containsKey(key)) {
          if (pages.length >= _maxProbes) return (recipe: null, page: first, miss: CpeMiss.tie); // لم يُفصل بينها ⇒ لا تخمين
          pages[key] = await _req(ctx, 'GET', probe.path, base: base);
        }
        final p = pages[key];
        if (p == null) {
          unsure = true;
        } else if (probe.when.test(p.status, p.headers, p.body)) {
          sure.add(r);
        }
      }
      if (sure.length == 1) return (recipe: sure.first, page: first, miss: null);
      if (sure.length > 1) return (recipe: null, page: first, miss: CpeMiss.tie); // غامض ⇒ لا تخمين
    }
    return (recipe: null, page: first, miss: first == null ? CpeMiss.silent : (unsure ? CpeMiss.unsure : CpeMiss.none));
  }

  /// الاعتماد بهذه الوصفة — وصفةٌ صُحّحت (rev أعلى) لا ترث حكم سابقتها عليه.
  static String _tag(CpeRecipe r, String username, String password) => '${r.id}@${r.rev}:$username:${password.hashCode}';

  /// الاعتمادات بدورها: ما لم يرفضه هذا الجهاز أوّلاً، ثمّ الأقدم رفضاً — فما لم يُجرَّب لا يبقى خلف ما رُفض حين يبلغ الجهاز حدّ
  /// وصفته (`max_tries`)، وكلّ تحديثٍ باليد يجرّب.
  static List<T> inTurn<T>(String host, CpeRecipe r, List<T> creds, ({String username, String password}) Function(T c) of) {
    final past = [...?_refusals[host.trim()]];
    int at(T c) => past.indexOf(_tag(r, of(c).username, of(c).password));
    return [...creds.where((c) => at(c) < 0), ...creds.where((c) => at(c) >= 0).toList()..sort((a, b) => at(a) - at(b))];
  }

  /// تنفيذ الوصفة باعتمادٍ واحد ⇒ لقطة أو null (السبب في [lastIssue]). المرفوض لا يُعاد، وما لم يُفهم ردّ دخوله يُمسك [holdFor]،
  /// وقراءتان معاً بنفس الاعتماد دخولٌ واحد.
  static Future<UbiquitiStatus?> readOnce(String host, CpeRecipe r, String password, {String username = ''}) {
    final h = host.trim(), tag = _tag(r, username, password);
    final key = '$h|$tag';
    return _running[key] ??= _once(h, r, password, username, tag).whenComplete(() {
      _running.remove(key);
    });
  }

  static Future<UbiquitiStatus?> _once(String h, CpeRecipe r, String password, String username, String tag) async {
    if (!r.supported) {
      _note(h, CpeIssue.readFailed, 'unsupported recipe ${r.id}: ${r.problems.first}');
      return null;
    }
    if (!r.caps.enabled || !r.caps.read) {
      _note(h, CpeIssue.readFailed, 'recipe off ${r.id}');
      return null;
    }
    final signsIn = r.loginType != 'none';
    if (signsIn) {
      if (_rejected[h]?.contains(tag) ?? false) {
        _note(h, CpeIssue.rejected, 'remembered');
        return null;
      }
      final held = _heldIssue(h) ?? _heldIssue('$h|$tag');
      if (held != null) {
        _note(h, held, 'held');
        return null;
      }
    }
    final ctx = _Ctx(h, _base(h, r), clock().add(_maxTotal))..only = _cookieNames(r.login?['cookie_name']);
    ctx.vars.addAll({
      'u': username,
      'p': password,
      'up': '$username:$password',
      'host': h.split(':').first,
      'now': '${clock().millisecondsSinceEpoch ~/ 1000}',
      'nowms': '${clock().millisecondsSinceEpoch}',
      'rand': '${_random.nextInt(9000000) + 1000000}',
      'randhex': [for (var i = 0; i < 32; i++) _random.nextInt(16).toRadixString(16)].join(),
    });

    // فحص القفل قبل الدخول
    final seen = <String, _Reply>{};
    for (final g in r.gates) {
      final pf = seen[g.path] ?? await _req(ctx, 'GET', g.path);
      if (pf == null) {
        _note(h, CpeIssue.unreachable, 'preflight no-reply');
        return null;
      }
      seen[g.path] = pf;
      if (g.when.test(pf.status, pf.headers, pf.body)) {
        _note(h, g.busy ? CpeIssue.busy : CpeIssue.locked, 'preflight ${g.busy ? 'busy' : 'locked'}');
        return null;
      }
    }

    if (signsIn && !await _signIn(ctx, r, tag)) return null;
    try {
      return await _readAll(ctx, r, tag);
    } finally {
      final out = r.logout;
      if (out != null && signsIn) {
        ctx.extend(_leave);
        await _run(ctx, out); // لا يبقى الجهاز مشغولاً بجلستنا — ولا يغيّر نتيجة القراءة
      }
    }
  }

  static Set<String> _cookieNames(Object? v) => {
        for (final s in '${v ?? ''}'.split(','))
          if (s.trim().isNotEmpty) s.trim()
      };

  static bool _says(CpeRecipe r, String k, _Reply x) {
    final c = CpeCondSet.of(r.login?[k]);
    return !c.isEmpty && c.test(x.status, x.headers, x.body);
  }

  /// هل قال الجهاز صراحةً «مقفول» أو «مرفوض» أو «مشغول»؟ true ⇒ السبب مسجّلٌ ومُتذكَّر، ولا قراءة.
  static bool _refusal(_Ctx ctx, CpeRecipe r, String tag, _Reply x) {
    final h = ctx.host;
    if (_says(r, 'locked', x)) {
      _hold(h, CpeIssue.locked);
      _note(h, CpeIssue.locked, 'login locked');
      return true;
    }
    if (_says(r, 'reject', x) || (r.loginType == 'basic' && x.status == 401)) {
      final no = (_rejected[h] ??= <String>{})..add(tag);
      (_refusals[h] ??= <String>{})
        ..remove(tag)
        ..add(tag);
      if (no.length % r.maxTries == 0) _hold(h, CpeIssue.rejected); // كلماتٌ خاطئة أكثر الآن قد تقفله على صاحبه
      _note(h, CpeIssue.rejected, 'login rejected');
      return true;
    }
    if (_says(r, 'busy', x)) {
      _note(h, CpeIssue.busy, 'login busy');
      return true;
    }
    return false;
  }

  /// الدخول كاملاً: ما قبله، ثمّ الطلب، ثمّ حكم ردّه. false ⇒ السبب مسجّل.
  static Future<bool> _signIn(_Ctx ctx, CpeRecipe r, String tag) async {
    final h = ctx.host, key = '$h|$tag';
    final login = r.login!;
    for (final s in r.pre) {
      final x = await _run(ctx, s);
      if (x.reply == null || x.why != null) {
        _note(h, x.why == null ? CpeIssue.unreachable : CpeIssue.readFailed, 'pre ${x.why ?? 'no-reply'}');
        return false;
      }
    }
    final step = r.loginStep!;
    if (!ctx.compute(step.let)) {
      _note(h, CpeIssue.readFailed, 'login let');
      return false;
    }
    final own = login['cookie'];
    if (own is String) {
      final c = CpeTpl.render(own, ctx.get, esc: CpeEsc.header);
      if (c == null) {
        _note(h, CpeIssue.readFailed, 'login cookie');
        return false;
      }
      ctx.ownCookie = c;
    }
    if (r.loginType == 'basic') ctx.authorization = 'Basic ${base64.encode(utf8.encode(ctx.vars['up']!))}';
    if (r.loginType != 'form') return true; // لا طلب دخول: الحكم من أوّل قراءة

    ctx.fresh.clear();
    final x = await _run(ctx, step, sent: true, escPath: CpeEsc.form);
    final lr = x.reply;
    if (lr == null) {
      // أجهزةٌ تقطع الاتّصال على الكلمة الخطأ بدل أن تجيب: مرّتان متتاليتان ⇒ لا ثالثة الآن
      if (x.why == null && !ctx.refused) {
        final n = (_silent[key] ?? 0) + 1;
        n < 2 ? _silent[key] = n : _silent.remove(key);
        if (n >= 2) _hold(key, CpeIssue.unreachable);
      }
      _note(h, x.why == null ? CpeIssue.unreachable : CpeIssue.readFailed, 'login ${x.why ?? 'no-reply'}');
      return false;
    }
    _silent.remove(key);
    if (_refusal(ctx, r, tag, lr)) return false;
    // نجاح: ما تقوله الوصفة، وإلّا كوكي جديدة أو ما التُقط من الردّ
    final ok = login['ok'];
    final signed = ctx.fresh.isNotEmpty;
    final okNow = ok is Map
        ? ((ok['cookie'] == true && signed) || (ok['status'] is num && lr.status == ok['status']) || _says(r, 'ok', lr))
        : signed || step.vars.isNotEmpty;
    if (!okNow || x.why != null) {
      _hold(key, CpeIssue.readFailed);
      _note(h, CpeIssue.readFailed, 'login not ok (${x.why ?? lr.status})');
      return false;
    }
    return true;
  }

  /// خطوةٌ واحدة بقوالبها وما تلتقطه. `why` = سببٌ منّا (متغيّرٌ غائب، رمزٌ غير مقبول) لا انقطاع.
  static Future<({_Reply? reply, String? why})> _run(_Ctx ctx, CpeStep s, {bool sent = false, CpeEsc escPath = CpeEsc.path}) async {
    if (!sent && !ctx.compute(s.let)) return (reply: null, why: 'let');
    final path = CpeTpl.render(s.path, ctx.get, esc: escPath);
    final esc = switch (s.ct) { 'json' => CpeEsc.json, 'xml' => CpeEsc.xml, 'text' => CpeEsc.raw, _ => CpeEsc.form };
    final body = s.method != 'POST' ? null : CpeTpl.render(s.body ?? '', ctx.get, esc: esc);
    if (path == null || (s.method == 'POST' && body == null)) return (reply: null, why: 'variable missing');
    final sends = s.method == 'POST' && (s.body != null || sent);
    // كما تطلب صفحتُه بياناتها — والصفحات نفسها تُفتح بلا هذه العلامة: من الأجهزة من يردّ عليها فارغاً بدل صفحته
    final headers = <String, String>{if (!sends) 'X-Requested-With': 'XMLHttpRequest'};
    for (final e in s.headers.entries) {
      final v = CpeTpl.render(e.value, ctx.get, esc: CpeEsc.header);
      if (v == null) return (reply: null, why: 'header ${e.key}');
      headers[e.key] = v;
    }
    final res = await _req(ctx, s.method, path, body: sends ? body : null, ct: s.ct, headers: headers);
    if (res == null) return (reply: null, why: null);
    if (s.status != null && !s.status!.contains(res.status)) return (reply: res, why: '${res.status}');
    for (final e in s.vars.entries) {
      final v = _capture(e.value, res);
      if (v == null) return (reply: res, why: '${e.key} missing');
      ctx.vars[e.key] = v;
    }
    return (reply: res, why: null);
  }

  /// قيمةٌ من ردّ: مسار JSON، أو كوكي، أو تعبيرٌ على ترويسةٍ أو النصّ — وإلّا `def`، وإلّا null.
  static String? _capture(Map<String, dynamic> spec, _Reply res) {
    Object? v;
    if (spec['json'] != null) {
      v = CpeExtract.jsonPath(CpePage.json(res.body), '${spec['json']}');
      if (v is Map || v is List) v = null;
    } else if (spec['cookie'] != null) {
      v = _Ctx.cookiesOf(res.cookies)['${spec['cookie']}'];
    } else {
      v = spec['header'] != null ? res.headers['${spec['header']}'.toLowerCase()] : res.body;
    }
    if (spec['re'] != null && v != null) {
      final m = CpeRe.of('${spec['re']}').firstMatch('$v');
      v = m != null && m.groupCount >= 1 ? m.group(1) : null;
    }
    final s = v == null ? '' : '$v'.trim();
    if (s.isNotEmpty && s.length <= 4096) return s;
    return spec['def'] == null ? null : '${spec['def']}';
  }

  /// ردودٌ تعني «سجّل الدخول» لا «هاك الصفحة».
  static const _sentAway = {301, 302, 303, 307, 401, 403};

  static Future<UbiquitiStatus?> _readAll(_Ctx ctx, CpeRecipe r, String tag) async {
    final h = ctx.host, key = '$h|$tag', type = r.loginType;
    final sources = <String, Object?>{};
    var judged = type == 'form' || type == 'none'; // basic وcookie: أوّل ردٍّ هو ردّ الدخول
    for (final s in r.reads) {
      final x = await _run(ctx, s);
      final res = x.reply;
      if (!judged && res != null) {
        judged = true;
        if (_refusal(ctx, r, tag, res)) return null;
      }
      if (res == null || x.why != null) {
        if (s.opt) continue; // صفحةٌ لا يملكها كلّ فيرموير — حقولها تبقى مجهولة
        // دخولٌ «نجح» وأوّل صفحةٍ تعيدنا إليه: لم ينجح، ولا يُعاد كلّ جولة
        if (type != 'none' && sources.isEmpty && _sentAway.contains(res?.status)) _hold(key, CpeIssue.readFailed);
        _note(h, CpeIssue.readFailed, 'read ${s.as} ${x.why ?? 'no-reply'}');
        return null;
      }
      sources[s.as] = CpePage.parse(s.fmt, res.body);
    }
    final v = CpeReading.of(sources, r.extract);
    // لا لقطةٌ كاذبة: لا بدّ من حقلٍ واحد على الأقلّ
    if (v.isEmpty) {
      if (type != 'none') _hold(key, CpeIssue.readFailed); // جلسةٌ لا تعطي شيئاً: لا دخول كلّ جولة
      _note(h, CpeIssue.readFailed, 'extract empty');
      return null;
    }
    _rejected[h]?.remove(tag);
    _refusals[h]?.remove(tag);
    _issues.remove(h);
    return UbiquitiStatus(
      hostname: '',
      firmware: v.text('firmware'),
      uptimeSeconds: v.number('uptimeSeconds'),
      ssid: v.text('ssid'),
      mode: r.kind == CpeKind.radio ? '' : 'router',
      signalDbm: v.number('signalDbm'),
      noiseFloorDbm: v.number('noiseFloorDbm'),
      ccqPercent: v.number('ccqPercent'),
      distanceMeters: null,
      txRateKbps: v.number('txRateKbps'),
      rxRateKbps: v.number('rxRateKbps'),
      rxBytes: v.number('rxBytes'),
      txBytes: v.number('txBytes'),
      lanPorts: const [],
      peerMac: null,
      peerCount: v.number('clients'),
      baseUrl: ctx.base,
      vendor: UbiquitiStatus.recipeVendor,
      model: v.text('model'),
      wanOnlineSeconds: v.number('wanOnlineSeconds'),
      wanType: v.text('wanType'),
      wanLinkMbps: v.number('wanLinkMbps'),
      recipeKind: r.kind.name,
      recipeId: r.id,
      brand: r.name,
    );
  }
}

/// الحقول المعروفة وحدها كما استخرجتها الوصفة — وما خرج عن مداه المعقول مجهولٌ لا رقمٌ كاذب.
class CpeReading {
  CpeReading._(this._v);
  final Map<String, Object> _v;

  static const _year = 31536000;

  /// حقلٌ رقميّ ⇒ أقلّ وأكثر ما يُقبل.
  static const numbers = <String, (int, int)>{
    'clients': (0, 1024),
    'wanLinkMbps': (1, 100000),
    'wanOnlineSeconds': (0, 20 * _year),
    'uptimeSeconds': (0, 20 * _year),
    'signalDbm': (-120, -1),
    'noiseFloorDbm': (-130, -1),
    'ccqPercent': (0, 100),
    'txRateKbps': (1, 100000000),
    'rxRateKbps': (1, 100000000),
    'rxBytes': (0, 1 << 62),
    'txBytes': (0, 1 << 62),
  };

  /// حقلٌ نصّيّ ⇒ أطول ما يُقبل.
  static const texts = <String, int>{'wanType': 24, 'model': 60, 'firmware': 80, 'ssid': 64};

  static final _control = RegExp(r'[\x00-\x1f\x7f]');

  static CpeReading of(Map<String, Object?> sources, Map<String, dynamic> extract) {
    final out = <String, Object>{};
    for (final e in numbers.entries) {
      final raw = CpeExtract.first(sources, extract[e.key]);
      final n = raw is num ? raw.round() : (raw is String ? int.tryParse(raw.trim()) : null);
      if (n != null && n >= e.value.$1 && n <= e.value.$2) out[e.key] = n;
    }
    for (final e in texts.entries) {
      final raw = CpeExtract.first(sources, extract[e.key]);
      final s = raw == null ? '' : '$raw'.replaceAll(_control, '').trim();
      if (s.isNotEmpty && s.length <= e.value) out[e.key] = s;
    }
    return CpeReading._(out);
  }

  bool get isEmpty => _v.isEmpty;
  int? number(String k) => _v[k] as int?;
  String text(String k) => (_v[k] as String?) ?? '';
}

class _Reply {
  const _Reply(this.status, this.headers, this.cookies, this.body);
  final int status;
  final Map<String, String> headers;
  final List<String> cookies;
  final String body;

  /// تحويلٌ من http إلى https (لا نتبع عنوانه — نسأل الجهاز نفسه على منفذ الوصفة).
  bool get toTls => status >= 301 && status <= 308 && (headers[HttpHeaders.locationHeader] ?? '').toLowerCase().startsWith('https://');
}

/// سياق تنفيذٍ واحد — العنوان والمتغيّرات والكوكيز، وعدّاد الطلبات والمهلة (الحدّان يُفرضان عليه).
class _Ctx {
  _Ctx(this.host, this.base, this._until);
  final String host, base;
  DateTime _until;
  int n = 0;

  /// آخر طلبٍ لم يُفتح اتّصاله أصلاً (منفذٌ مقفول).
  bool refused = false;

  final vars = <String, String>{};
  String? get(String name) => vars[name];

  String? authorization, ownCookie;

  /// أسماء الكوكيز التي تُرسل (`cookie_name`) — فارغة ⇒ كلّ ما وضعه الجهاز كالمتصفّح.
  Set<String> only = const {};
  final _jar = <String, String>{};

  /// ما وضعه الجهاز (من [only]) منذ آخر تصفير — دليل الدخول.
  final fresh = <String>{};

  Duration get left => _until.difference(CpeRecipeEngine.clock());

  /// مهلةٌ أدناها [d] من الآن.
  void extend(Duration d) {
    final t = CpeRecipeEngine.clock().add(d);
    if (t.isAfter(_until)) _until = t;
  }

  static Map<String, String> cookiesOf(List<String> set) => {
        for (final c in set)
          if (c.split(';').first.trim() case final x when x.contains('=')) x.substring(0, x.indexOf('=')): x.substring(x.indexOf('=') + 1)
      };

  void keep(_Reply r) {
    for (final e in cookiesOf(r.cookies).entries) {
      if (only.isNotEmpty && !only.contains(e.key)) continue;
      final gone = e.value.isEmpty || e.value.toLowerCase() == 'deleted';
      if (gone) {
        _jar.remove(e.key);
        fresh.remove(e.key);
      } else {
        _jar[e.key] = e.value;
        fresh.add(e.key);
      }
    }
  }

  String get cookieHeader => [
        if (ownCookie != null) ownCookie!,
        for (final e in _jar.entries) '${e.key}=${e.value}'
      ].join('; ');

  /// `let` بترتيبها — false حين يغيب ما تعتمد عليه.
  bool compute(List<CpeLet> let) {
    for (final l in let) {
      final t = CpeTpl.render(l.template, get);
      final v = t == null ? null : CpePipe.run(t, l.chain, get);
      if (v == null) return false;
      vars[l.name] = v;
    }
    return true;
  }
}
