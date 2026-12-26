import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'cpe_recipe_engine.dart' show CpeHello, CpeMiss;
import 'cpe_recipe_text.dart' show CpeGuard, CpePage;

/// بصمة جهازٍ لم يعرفه قارئٌ ولا وصفة — ما يلزم لكتابة وصفةٍ له: بم تُعرف صفحته الأولى، وكيف يُدخل إليه من صفحة دخوله ([trail]).
/// ⛔ لا شيء يخصّ صاحبه: لا عنوان ولا ماك ولا نصّ الصفحة ولا قيم حقولها — أسماء الوسوم والملفّات والحقول وحدها، وما يكتبه الجهاز عن
/// نفسه (العنوان، الـrealm، الخادم) بعد مسح ما يشبه العناوين والأرقام الطويلة. وما يتغيّر بين جهازين من الموديل نفسه (رموزٌ
/// عشوائيّة، أرقام البناء) يُسقط، فأجهزة الموديل بصمةٌ واحدة وعددها عند الخادم عددُ الأجهزة.
class CpeFingerprint {
  CpeFingerprint._();

  static const maxMarks = 16, maxHops = 2;
  static const _maxHtml = 65536;

  static _Page _pageOf(CpeHello p) => _Page(p.body.length > _maxHtml ? p.body.substring(0, _maxHtml) : p.body);

  /// الصفحة الأولى وما تأخذ إليه حتى صفحة دخوله، بلا دخول. أغلب الراوترات أوّل صفحتها تحويلٌ فارغ: وحده لا يفرّق عائلةً عن أخرى ولا
  /// يكفي لوصفة.
  static Future<List<CpeHello>> trail(CpeHello first) async {
    final pages = [first];
    while (pages.length <= maxHops) {
      final p = pages.last, to = p.headers['location'] ?? _pageOf(p).next;
      final then = to == null ? null : await p.open?.call(to);
      if (then == null || then.status == 404 || then.status >= 500) break;
      pages.add(then);
    }
    return pages;
  }

  /// من [trail]: الحالة والتحويل من الأولى (بها يُعرف الجهاز)، والعنوان والبنية والعلامات والباب من آخر صفحةٍ وصلها (منها يُدخل).
  /// كما يقبلها `POST /api/v2/cpe/unknown` — null حين لا رمز حالةٍ مفهوماً.
  static Map<String, Object>? of(List<CpeHello> pages, {CpeMiss? miss}) {
    final first = pages.first, to = first.headers['location'];
    if (first.status < 100 || first.status > 599) return null;
    final read = [for (final p in pages.reversed) _pageOf(p)];
    final shown = read.firstWhere((x) => x.shape.isNotEmpty, orElse: () => read.first);
    String had(Iterable<String?> all) => all.firstWhere((v) => v != null && v.isNotEmpty, orElse: () => null) ?? '';
    final auth = had(pages.map((p) => p.headers['www-authenticate']));
    final realm = _realm.firstMatch(auth);
    final text = {
      'server': _clean(had(pages.map((p) => p.headers['server'])), 80),
      'title': _clean(had(read.map((x) => _title(x.title))), 120),
      'realm': _clean(realm?.group(1) ?? realm?.group(2), 120),
      'location': to == null ? '' : _clean(path(to), 160),
      'www_auth': _scheme(auth),
      'generator': _clean(had(read.map((x) => x.generator)), 80),
    };
    final marks = {
      ...shown.marks(via: [for (final p in pages.skip(1)) p.path]),
      for (final x in read)
        if (x.shape.isNotEmpty) ...x.marks()
    }.take(maxMarks).toList();
    return {
      'status': first.status,
      'port': pages.last.port,
      'tls': pages.last.tls,
      for (final e in text.entries)
        if (e.value.isNotEmpty) e.key: e.value,
      if (shown.shape.isNotEmpty) 'body_sha': sha256.convert(utf8.encode('${shown.shape}')).toString(),
      if (marks.isNotEmpty) 'marks': marks,
      'reason': miss == CpeMiss.tie ? 'tie' : 'no_match',
    };
  }

  /// مفتاح البصمة (بلا السبب — كما يحسبها الخادم): شكلٌ واحد = بصمةٌ واحدة.
  static String key(Map<String, Object> fp) =>
      sha256.convert(utf8.encode(jsonEncode([for (final k in fp.keys.toList()..sort()) if (k != 'reason') [k, fp[k]]]))).toString();

  /// عنوان الصفحة — وLuCI يكتب قبله اسم الراوتر الذي سمّاه صاحبه، فلا يُؤخذ.
  static String _title(String t) {
    final s = CpePage.entities(t.replaceAll(RegExp(r'<[^>]*>'), ' ')).trim();
    return s.endsWith('LuCI') ? 'LuCI' : s;
  }

  static final _realm = RegExp(r'realm\s*=\s*(?:"([^"]*)"|([^\s,]+))', caseSensitive: false);
  static final _schemes = RegExp(r'(?:^|,\s*)(basic|digest|bearer|ntlm|negotiate)\b', caseSensitive: false);
  static final _algorithm = RegExp(r'algorithm\s*=\s*"?([A-Za-z0-9-]+)', caseSensitive: false);

  /// نوع الدخول بالترويسة وحده — لا الرقم العشوائيّ الذي معه.
  static String _scheme(String auth) {
    final s = {for (final m in _schemes.allMatches(auth)) m.group(1)!.toLowerCase()};
    if (s.isEmpty) return '';
    final a = _algorithm.firstMatch(auth)?.group(1);
    return [...s, if (s.contains('digest') && a != null) a.toLowerCase()].join(' ');
  }

  // كقاعدة المسح في الخادم (server/cpeRecipes.js scrub) — تُطبَّق قبل أن تخرج من الهاتف
  static final _secrets = <(RegExp, String)>[
    (RegExp(r'[^\s@/]+@[^\s@/]+\.[a-z]{2,}', caseSensitive: false), '‹email›'),
    (RegExp(r'\b(?:\d{1,3}\.){3}\d{1,3}(?::\d{1,5})?\b'), '‹ip›'),
    (RegExp(r'\b[0-9a-f]{2}(?:[:-][0-9a-f]{2}){5}\b', caseSensitive: false), '‹mac›'),
    (RegExp(r'\b[0-9a-f]{12}\b', caseSensitive: false), '‹hex›'),
    (RegExp(r'\d{7,}'), '‹n›'),
  ];

  static String _clean(String? v, int max) {
    var s = (v ?? '').replaceAll(RegExp(r'[\x00-\x1f\x7f\s]+'), ' ').trim();
    if (s.length > 400) s = s.substring(0, 400);
    for (final (re, to) in _secrets) {
      s = s.replaceAll(re, to);
    }
    return (s.length > max ? s.substring(0, max) : s).trim();
  }

  static final _stok = RegExp(r';stok=[^/?#]*', caseSensitive: false);
  static final _hex = RegExp(r'(?=[a-f]*\d)[0-9a-f]{8,}', caseSensitive: false);
  static final _digits = RegExp(r'\d{6,}');
  static final _build = RegExp(r'-(?=[A-Za-z]*(?:[\d_-]|[A-Z]{2}))[A-Za-z0-9_-]{8}(?=\.(?:m?js|css)\b)'); // index-D3s4zU95.js

  /// رمزٌ عشوائيّ أو رقم بناءٍ داخل اسمٍ أو مسار ⇒ حرفٌ ثابت مكانه.
  static String stable(String s) => s.replaceAll(_stok, ';stok=').replaceAll(_build, '-x').replaceAll(_digits, 'n').replaceAll(_hex, 'x');

  /// المسار وحده: بلا مضيفٍ ولا استعلام، ورموزه ثابتة.
  static String path(String url) {
    var v = url.trim().replaceFirst(RegExp(r'^(?:[a-z][a-z0-9+.-]*:)?//[^/?#]*', caseSensitive: false), '').replaceFirst(RegExp(r'[?#].*$', dotAll: true), '');
    if (!v.startsWith('/')) v = '/$v';
    return stable(v);
  }
}

/// ما يُؤخذ من الصفحة: بنيتها (وسومها بترتيبها)، وعنوانها، وما يدلّ على عائلتها ودخولها. مسحٌ خطّيّ — صفحةٌ معطوبة لا تعلّقه.
class _Page {
  _Page(this.html) {
    _scan();
  }

  static const _maxTags = 600;

  final String html;
  final shape = StringBuffer();
  final _script = StringBuffer();
  String title = '', generator = '';
  final _go = <String>[], _forms = <String>[], _frames = <String>[], _pass = <String>[], _user = <String>[], _files = <String>[];

  static final _name = RegExp(r'[a-zA-Z][a-zA-Z0-9]*');
  static final _attr = RegExp(r'''([a-zA-Z][a-zA-Z-]{0,30})\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))''');
  static const _kept = ['id', 'name', 'type', 'src', 'href', 'action', 'method'];

  void _scan() {
    var i = 0;
    for (var n = 0; n < _maxTags;) {
      final lt = html.indexOf('<', i);
      if (lt < 0) return;
      if (html.startsWith('<!--', lt)) {
        final e = html.indexOf('-->', lt + 4);
        if (e < 0) return;
        i = e + 3;
        continue;
      }
      final m = _name.matchAsPrefix(html, lt + 1);
      if (m == null) {
        i = lt + 1; // وسم إغلاق، أو «أقلّ من» بنصّ
        continue;
      }
      n++;
      final gt = _tagEnd(m.end), tag = m.group(0)!.toLowerCase();
      _take(tag, _attrs(m.end, gt), gt + 1);
      i = gt + 1;
      if (tag == 'script' || tag == 'style' || tag == 'noscript') {
        final end = _closing(tag, i);
        if (end < 0) return;
        if (tag == 'script') _script.writeln(html.substring(i, end));
        i = end;
      }
      if (i >= html.length) return;
    }
  }

  /// `>` التي تغلق الوسم — وما بين اقتباسين ليس منها.
  int _tagEnd(int from) {
    var q = 0;
    for (var i = from; i < html.length; i++) {
      final c = html.codeUnitAt(i);
      if (q != 0) {
        if (c == q) q = 0;
      } else if (c == 0x22 || c == 0x27) {
        q = c;
      } else if (c == 0x3e) {
        return i;
      }
    }
    return html.length;
  }

  /// موضع إغلاق الوسم بعد [from]، أو -1.
  int _closing(String tag, int from) {
    if (from >= html.length) return -1;
    for (final m in RegExp('</$tag', caseSensitive: false).allMatches(html, from)) {
      return m.start;
    }
    return -1;
  }

  Map<String, String> _attrs(int from, int to) => {
        for (final m in _attr.allMatches(html.substring(from, to - from > 2000 ? from + 2000 : to)))
          m.group(1)!.toLowerCase(): m.group(2) ?? m.group(3) ?? m.group(4) ?? ''
      };

  void _take(String tag, Map<String, String> a, int after) {
    shape.write(tag);
    for (final k in _kept) {
      final v = a[k] ?? '';
      if (v.isEmpty || v.length > 300) continue;
      shape.write(' $k=${k == 'src' || k == 'href' || k == 'action' ? CpeFingerprint.path(v) : CpeFingerprint.stable(v)}');
    }
    shape.write('\n');
    switch (tag) {
      case 'title' when title.isEmpty:
        final e = _closing('title', after); // بلا إغلاق ⇒ لا عنوان (وإلّا أُخذ نصّ الصفحة)
        if (e > after) title = html.substring(after, e - after > 300 ? after + 300 : e);
      case 'body':
        _script.writeln(a['onload'] ?? '');
      case 'meta':
        if (a['name']?.toLowerCase() == 'generator') generator = a['content'] ?? '';
        final to = a['http-equiv']?.toLowerCase() == 'refresh' ? _refresh.firstMatch(a['content'] ?? '')?.group(1) : null;
        if (to != null) _go.add(to);
      case 'form':
        _forms.add(a['action'] ?? '');
      case 'frame' || 'iframe':
        _frames.add(a['src'] ?? '');
      case 'script':
        _files.add(a['src'] ?? '');
      case 'input':
        final type = (a['type'] ?? 'text').toLowerCase(), name = a['name'] ?? a['id'] ?? '';
        if (type == 'password') _pass.add(name);
        if (type == 'text') _user.add(name);
    }
  }

  static final _refresh = RegExp(r'''url\s*=\s*["']?([^"'\s>]+)''', caseSensitive: false);
  static final _jump = RegExp(r'''location(?:\.href)?\s*=\s*["']([^"'\s]{1,200})["']|location\.(?:replace|assign)\(\s*["']([^"'\s]{1,200})["']''');
  /// متغيّر الموديل — لا ربط الحقول (`ng-model="username"`): قيمته اسم حقل.
  static final _model = RegExp(
      r'''(?<![a-z]|\b(?:ng|v|x)-)(?!ng-)(?:[a-z]{2,8}[_-]?)?model(?:[_-]?(?:name|desc))?["']?\s*[:=]\s*["']([a-z][a-z0-9 .+_-]{1,28}[a-z0-9])["']''',
      caseSensitive: false);

  /// آليّاتٌ وعائلاتٌ يدلّ وجود كلمتها في الصفحة على طريقة الدخول أو الشركة — قاموسٌ ثابت، فلا نصّ من الصفحة يخرج منها.
  static final _hints = RegExp(
      r'(?<![a-z0-9])(tp-link|tplink|mercusys|tenda|totolink|miwifi|xiaomi|huawei|openwrt|mikrotik|ruijie|reyee|wavlink|linksys|netgear|comfast'
      r'|ubiquiti|fiberhome|phicomm|realtek|mediatek|hikvision|jsencrypt|cryptojs'
      r'|(?:cgi-bin/luci|goform|getstok|hnap1|userrpm|boaform|cgi_gdpr|stok|md5|rsa|aes|sha256|base64|captcha|nonce|csrf'
      r'|d-link|netis|zyxel|asus|redmi|zte|cudy|airos|mimosa|cambium|ip-com|nokia|bdcom|vsol|dahua)(?![a-z0-9]))',
      caseSensitive: false);

  static final _allowed = RegExp(r'^[a-z0-9][a-z0-9._/-]{1,39}$');

  late final _jumps = [for (final m in _jump.allMatches('$_script')) m.group(1) ?? m.group(2)!];

  static final _login = RegExp('(?:log|sign)[-_]?in', caseSensitive: false);

  /// إلى أين تأخذ زائرها قبل دخوله: إنعاشٌ، أو قفزةٌ بالسكربت أو إطارٌ إلى صفحة الدخول — أو إلى أيّ صفحةٍ حين لا شيء غيره فيها.
  /// null ⇒ هي صفحة دخوله، أو لا تقول.
  String? get next {
    if (_pass.isNotEmpty) return null;
    if (_go.isNotEmpty) return _go.first;
    final ways = {..._jumps, ..._frames.where((x) => x.isNotEmpty)}.where((x) => !CpeGuard.leave.hasMatch(x)).toList();
    return ways.where(_login.hasMatch).firstOrNull ?? (ways.length == 1 && _forms.isEmpty && _files.every((f) => f.isEmpty) ? ways.single : null);
  }

  /// العلامات، والأنفع لكتابة الوصفة أوّلاً (تؤخذ منها [CpeFingerprint.maxMarks]): كيف وُصل إليها ([via])، إلى أين تحوّل، نموذج الدخول وحقوله، الآليّة
  /// والشركة، الموديل، ثمّ الملفّات.
  List<String> marks({List<String> via = const []}) {
    final out = <String>{};
    void each(String kind, Iterable<String> values, int max) {
      final names = values.map((v) => v.toLowerCase().replaceAll(RegExp(r'[^a-z0-9._/-]+'), '-').replaceAll(RegExp(r'^-+|-+$'), ''));
      for (final v in names.where((v) => v.isNotEmpty).toSet().take(max)) {
        final m = '$kind$v', s = m.length > 40 ? m.substring(0, 40) : m;
        if (_allowed.hasMatch(s)) out.add(s);
      }
    }

    each('go', via.map(CpeFingerprint.path), CpeFingerprint.maxHops);
    final trimmed = html.trimLeft();
    if (trimmed.isEmpty) return [...out, 'empty'];
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) return [...out, 'json'];
    if (shape.isEmpty) return [...out, 'text'];
    each('go', [..._go, ..._jumps].map(CpeFingerprint.path), 2);
    each('form', _forms.where((x) => x.isNotEmpty && !x.startsWith('#') && !x.startsWith('javascript:')).map(CpeFingerprint.path), 2);
    each('pass/', _pass.map(CpeFingerprint.stable), 1);
    each('user/', _user.map(CpeFingerprint.stable), 2);
    each('frame', _frames.where((x) => x.isNotEmpty).map(CpeFingerprint.path), 2);
    each('model/', [for (final m in _model.allMatches(html)) m.group(1)!].map(CpeFingerprint.stable), 1);
    each('', [for (final m in _hints.allMatches(html)) m.group(1)!], 8);
    each('js/', [for (final f in _files) if (f.isNotEmpty) CpeFingerprint.path(f).split('/').last], CpeFingerprint.maxMarks);
    return out.toList();
  }
}
