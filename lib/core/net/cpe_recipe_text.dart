import 'dart:convert';

import 'package:crypto/crypto.dart';

/// نصوص «وصفة» الكاشف — نقيّةٌ بلا شبكة: القوالب ([CpeTpl])، سلسلة التحويل ([CpePipe])، ما لا يُسمح به ([CpeGuard])،
/// التعابير النمطيّة الآمنة ([CpeRe])، تفكيك الصفحات ([CpePage])، والأرقام بوحداتها ([CpeNum]).

/// كيف تدخل القيمة موضعها: جسم نموذج، أو JSON، أو XML، أو ترويسة، أو مسار.
enum CpeEsc { raw, form, json, xml, header, path }

/// قالبٌ فيه `{اسم}` أو `{اسم:تحويل}` — `{p}` كلمة السرّ، `{u}` اليوزر، وما التقطته الخطوات أو حسبته `let`.
class CpeTpl {
  CpeTpl._();

  /// متغيّراتٌ حاضرة دائماً: اليوزر وكلمة السرّ، و`up` ‏= «اليوزر:كلمة السرّ»، والوقت، وعشوائيّان، وعنوان الجهاز.
  static const builtins = {'u', 'p', 'up', 'now', 'nowms', 'rand', 'randhex', 'host'};

  static final _tok = RegExp(r'\{([a-z][a-z0-9_]{0,23})(?::([a-z0-9:|_-]+))?\}');
  static final _name = RegExp(r'^[a-z][a-z0-9_]{0,23}$');
  static bool validName(String n) => _name.hasMatch(n);

  static Iterable<({String name, String chain})> tokens(String t) => _tok.allMatches(t).map((m) => (name: m.group(1)!, chain: m.group(2) ?? ''));

  /// كلّ ما يعتمد عليه القالب: المتغيّرات، ومفاتيح التحويل داخلها (`{x:hmac-sha256:key}`).
  static Set<String> names(String t) => {
        for (final k in tokens(t)) ...[k.name, ...CpePipe.args(k.chain)]
      };

  /// القالب وقد حلّ [by] محلّ متغيّراته — لفحص بنيته وحدها.
  static String blank(String t, [String by = 'x']) => t.replaceAll(_tok, by);

  /// null ⇒ متغيّرٌ غائب أو قيمةٌ لا تصلح لموضعها — لا يُرسل طلبٌ ناقص.
  static String? render(String t, String? Function(String name) v, {CpeEsc esc = CpeEsc.raw}) {
    var ok = true;
    final out = t.replaceAllMapped(_tok, (m) {
      final x = v(m.group(1)!);
      final y = x == null ? null : CpePipe.run(x, m.group(2) ?? '', v);
      final z = y == null ? null : _escape(y, esc);
      if (z == null) ok = false;
      return z ?? '';
    });
    return ok ? out : null;
  }

  static final _safe = RegExp(r'^[A-Za-z0-9._~=;,-]{1,512}$');
  static final _control = RegExp(r'[\x00-\x1f\x7f]');

  static String? _escape(String s, CpeEsc esc) => switch (esc) {
        CpeEsc.raw => s,
        CpeEsc.form => Uri.encodeQueryComponent(s),
        CpeEsc.json => jsonEncode(s).replaceAll(RegExp(r'^"|"$'), ''),
        CpeEsc.xml => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;'),
        CpeEsc.header => _control.hasMatch(s) ? null : s,
        CpeEsc.path => _safe.hasMatch(s) && !s.contains('..') ? s : null,
      };
}

/// سلسلة تحويلٍ على نصّ: `sha1` · `md5|upper` · `hmac-sha256:key` · `cut:0:16`. التجزئة تخرج ستّ عشريّةً بحروفٍ صغيرة
/// (و`md5raw`… بايتاتها كما هي لما بعدها).
class CpePipe {
  CpePipe._();

  static const _plain = {
    'plain', 'md5', 'sha1', 'sha256', 'sha512', 'md5raw', 'sha1raw', 'sha256raw', 'hex', 'unhex', 'base64', 'unbase64', //
    'upper', 'lower', 'reverse', 'url', 'md5b64', 'md5b64nonce'
  };
  static const _keyed = {'hmac-md5', 'hmac-sha1', 'hmac-sha256'};
  static final _cut = RegExp(r'^(\d{1,4}):(\d{1,4})$');

  static List<String> split(String chain) => [
        for (final s in chain.split('|'))
          if (s.isNotEmpty) s
      ];

  static ({String name, String arg}) _op(String op) {
    final i = op.indexOf(':');
    return i < 0 ? (name: op, arg: '') : (name: op.substring(0, i), arg: op.substring(i + 1));
  }

  /// أسماء المتغيّرات التي تحتاجها السلسلة مفاتيحَ.
  static Set<String> args(String chain) => {
        for (final s in split(chain))
          if (_keyed.contains(_op(s).name)) _op(s).arg else if (s == 'md5b64nonce') 'nonce'
      };

  /// سبب رفض التحويل، أو null.
  static String? problem(String op, Set<String> defined) {
    final o = _op(op);
    if (_keyed.contains(o.name)) return defined.contains(o.arg) ? null : 'key {${o.arg}}';
    if (o.name == 'cut') {
      final m = _cut.firstMatch(o.arg);
      return m != null && int.parse(m.group(1)!) < int.parse(m.group(2)!) ? null : 'cut ${o.arg}';
    }
    if (op == 'md5b64nonce' && !defined.contains('nonce')) return 'key {nonce}';
    return _plain.contains(op) ? null : 'transform $op';
  }

  static List<int> _hex(List<int> b) => ascii.encode([for (final x in b) x.toRadixString(16).padLeft(2, '0')].join());

  static String? run(String input, String chain, String? Function(String name) v) {
    var b = utf8.encode(input) as List<int>;
    for (final s in split(chain)) {
      final next = _apply(s, b, v);
      if (next == null || next.length > 16384) return null;
      b = next;
    }
    return utf8.decode(b, allowMalformed: true);
  }

  static List<int>? _apply(String op, List<int> b, String? Function(String name) v) {
    final o = _op(op);
    String text() => utf8.decode(b, allowMalformed: true);
    List<int>? hmac(Hash h) {
      final k = v(o.arg);
      return k == null ? null : _hex(Hmac(h, utf8.encode(k)).convert(b).bytes);
    }

    try {
      switch (o.name) {
        case 'plain':
          return b;
        case 'md5':
          return _hex(md5.convert(b).bytes);
        case 'sha1':
          return _hex(sha1.convert(b).bytes);
        case 'sha256':
          return _hex(sha256.convert(b).bytes);
        case 'sha512':
          return _hex(sha512.convert(b).bytes);
        case 'md5raw':
          return md5.convert(b).bytes;
        case 'sha1raw':
          return sha1.convert(b).bytes;
        case 'sha256raw':
          return sha256.convert(b).bytes;
        case 'hex':
          return _hex(b);
        case 'unhex':
          final t = text();
          if (t.length.isOdd || !RegExp(r'^[0-9a-fA-F]*$').hasMatch(t)) return null;
          return [for (var i = 0; i < t.length; i += 2) int.parse(t.substring(i, i + 2), radix: 16)];
        case 'base64':
          return ascii.encode(base64.encode(b));
        case 'unbase64':
          return base64.decode(base64.normalize(text()));
        case 'upper':
          return utf8.encode(text().toUpperCase());
        case 'lower':
          return utf8.encode(text().toLowerCase());
        case 'reverse':
          return b.reversed.toList();
        case 'url':
          return ascii.encode(Uri.encodeQueryComponent(text()));
        case 'md5b64':
          return _hex(md5.convert(ascii.encode(base64.encode(b))).bytes);
        case 'md5b64nonce':
          final n = v('nonce');
          return n == null ? null : _hex(md5.convert(utf8.encode('${base64.encode(b)}$n')).bytes);
        case 'hmac-md5':
          return hmac(md5);
        case 'hmac-sha1':
          return hmac(sha1);
        case 'hmac-sha256':
          return hmac(sha256);
        case 'cut':
          final m = _cut.firstMatch(o.arg);
          if (m == null) return null;
          final from = int.parse(m.group(1)!), to = int.parse(m.group(2)!);
          return from >= b.length ? const [] : b.sublist(from, to > b.length ? b.length : to);
      }
    } catch (_) {
      return null;
    }
    return null;
  }
}

/// ما لا يُسمح به مهما قالت الوصفة: الخروج من عنوان الجهاز، ومسارات الكتابة، والترويسات التي تبدّل الاتّصال نفسه.
class CpeGuard {
  CpeGuard._();

  static bool safePath(String p) =>
      p.startsWith('/') && p.length <= 1024 && !p.contains('://') && !p.contains('..') && !p.contains('#') && !RegExp(r'[\s\x00-\x1f\x7f\\]').hasMatch(p);

  static final _word = RegExp(r'[A-Z]+(?![a-z])|[A-Z]?[a-z]+');
  static const _write = {
    'set', 'apply', 'save', 'delete', 'del', 'remove', 'commit', 'exec', 'write', 'add', 'edit', 'modify', 'bind', 'unbind', 'block', 'unblock', 'kick' //
  };

  /// أسماءٌ ملتصقة بحروفٍ صغيرة: `setwifi` · `wifiset` · `saveconfig` — وليس منها `settings` و`setup` و`offset`.
  static final _gluedWrite = RegExp(r'^(?:set(?!tings?$|up|tle|s$)|save(?!d$|rs?$)|apply|delete(?!d$)|remove(?!d$)|modify)'
      r'|(?<!^off|^pre|^data|^char|^sub|^as|^head|^hand)set$');
  static final _destroy = RegExp('reboot|(?<!p)reset|restore|factory|upgrade|erase|restart|shutdown|poweroff');

  static Iterable<String> _words(String t) => _word.allMatches(CpeTpl.blank(t, ' ')).map((m) => m.group(0)!.toLowerCase());

  /// مسارٌ أو جسمٌ يكتب على الجهاز (بالكلمة لا بالحروف: `setWifi` و`WifiBasicSet` نعم، `wifiSetting` و`offset` لا).
  static bool writes(String template) => _words(template).any((w) => _write.contains(w) || _gluedWrite.hasMatch(w)) || destructive(template);

  /// ما لا يصحّ حتى بمسار الدخول: إعادة تشغيلٍ أو تصفيرٌ أو ترقية — ملتصقاً كان أو لا.
  static bool destructive(String template) => _words(template).any(_destroy.hasMatch);

  /// كلمة الخروج من الجلسة.
  static final leave = RegExp(r'log(?:in)?[-_]?(?:out|off)|sign[-_]?out', caseSensitive: false);

  static final _header = RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,40}$');
  static const _reserved = {
    'host', 'content-length', 'content-type', 'cookie', 'connection', 'transfer-encoding', 'upgrade', 'te', 'trailer', 'expect', 'proxy-authorization' //
  };
  static bool headerAllowed(String name) => _header.hasMatch(name) && !_reserved.contains(name.toLowerCase());
}

/// تعبيرٌ نمطيّ من الخادم يعمل على خيط الواجهة وصفحةٍ حتى ٢٥٦ ك.ب: يُرفض ما قد يُجمّدها (أيّ حرفٍ بلا حدّ، تكرارٌ داخل تكرار،
/// إحالةٌ خلفيّة) — ويُكتب بدله مدىً محدود: `[\s\S]{0,200}?`.
class CpeRe {
  CpeRe._();

  static final _cache = <String, RegExp>{};
  static RegExp of(String re) {
    if (_cache.length > 300) _cache.clear();
    return _cache[re] ??= RegExp(re, caseSensitive: false);
  }

  static const _maxSpan = 2000, _maxSpans = 3;
  static final _quant = RegExp(r'^(?:([*+?])|\{(\d{1,5})(,?)(\d{0,5})\})\??');

  static String? problem(String re, {bool group = false}) {
    if (re.isEmpty) return 'empty';
    if (re.length > 1000) return 'too long';
    try {
      RegExp(re, caseSensitive: false);
    } catch (_) {
      return 'syntax';
    }
    var i = 0, spans = 0, captures = 0;
    var first = true; // لا شيء قبل هذه الذرّة بعد
    final open = <({bool loop, bool wide})>[(loop: false, wide: false)];
    void mark({bool loop = false, bool wide = false}) {
      final t = open.removeLast();
      open.add((loop: t.loop || loop, wide: t.wide || wide));
    }

    while (i < re.length) {
      final c = re[i];
      var wide = false;
      var inner = (loop: false, wide: false);
      if (c == '(') {
        if (re.startsWith('(?', i)) {
          final named = RegExp(r'^\(\?<[A-Za-z]').hasMatch(re.substring(i));
          if (named) captures++;
          i = named ? re.indexOf('>', i) + 1 : i + (re.startsWith('(?<', i) ? 4 : 3);
        } else {
          captures++;
          i++;
        }
        open.add((loop: false, wide: false));
        continue;
      }
      if (c == '|' || c == '^' || c == r'$') {
        if (c == '|' && open.length == 1) first = true;
        i++;
        continue;
      }
      if (c == ')') {
        if (open.length < 2) return 'syntax';
        inner = open.removeLast();
        mark(loop: inner.loop, wide: inner.wide);
        i++;
      } else if (c == r'\') {
        final n = i + 1 < re.length ? re[i + 1] : '';
        if (RegExp(r'[1-9k]').hasMatch(n)) return 'backreference';
        i += 2;
      } else if (c == '[') {
        var j = i + 1;
        if (j < re.length && re[j] == '^') j++;
        while (j < re.length && re[j] != ']') {
          j += re[j] == r'\' ? 2 : 1;
        }
        final cls = re.substring(i + 1, j > re.length ? re.length : j);
        wide = cls == '^' ||
            (cls.contains(r'\s') && cls.contains(r'\S')) ||
            (cls.contains(r'\d') && cls.contains(r'\D')) ||
            (cls.contains(r'\w') && cls.contains(r'\W'));
        i = j + 1;
      } else {
        wide = c == '.';
        i++;
      }
      final q = _quant.firstMatch(re.substring(i > re.length ? re.length : i));
      if (q != null) {
        i += q.group(0)!.length;
        final s = q.group(1);
        final low = int.tryParse(q.group(2) ?? '') ?? 0;
        // بلا حدّ: * و+ و{n,}
        final int? max = s == '?' ? 1 : (s != null ? null : (q.group(3) == '' ? low : int.tryParse(q.group(4) ?? '')));
        if (wide) {
          if (max == null) return 'unbounded any';
          if (max > _maxSpan) return 'span over $_maxSpan';
          if (max > 1) {
            if (first) return 'starts with any';
            if (++spans > _maxSpans) return 'too many spans';
          }
        }
        if (max == null && inner.loop) return 'nested repeat';
        if ((max == null || max > 1) && inner.wide) return 'nested repeat';
        mark(loop: max == null, wide: wide && (max == null || max > 1));
      }
      first = false;
    }
    if (group && captures == 0) return 'no group';
    return null;
  }
}

/// ما قرأته خطوة: JSON مُفكّك، أو `key=value`، أو صفحةٌ تُقرأ بتسمياتها ([after])، أو نصٌّ خام.
class CpePage {
  CpePage(this.raw);
  final String raw;

  static Object? parse(String fmt, String body) => switch (fmt) {
        'json' => json(body),
        'kv' => kv(body),
        'html' => CpePage(body),
        _ => body, // text: نصٌّ خام للـregex
      };

  /// JSON كما هو، أو ما بين أوّل قوسٍ وآخره (بادئةٌ أو غلاف JSONP).
  static Object? json(String body) {
    try {
      return jsonDecode(body);
    } catch (_) {/* بغلاف */}
    final s = body.indexOf(RegExp(r'[{\[]'));
    final e = s < 0 ? -1 : body.lastIndexOf(body[s] == '{' ? '}' : ']');
    if (e <= s) return null;
    try {
      return jsonDecode(body.substring(s, e + 1));
    } catch (_) {
      return null;
    }
  }

  static final _kv = RegExp(r'^\s*(?:var\s+|let\s+|const\s+)?([A-Za-z_][A-Za-z0-9_.\-\[\]]{0,63})\s*[=:]\s*(.*)$');

  /// أسطر `key=value` · `key: value` · `var key = "value";` — أوّل قيمةٍ للمفتاح.
  static Map<String, String> kv(String body) {
    final out = <String, String>{};
    for (final line in body.split(RegExp(r'[\r\n]+'))) {
      if (line.length > 4096) continue;
      final m = _kv.firstMatch(line);
      if (m == null) continue;
      var v = m.group(2)!.trim();
      if (v.endsWith(';')) v = v.substring(0, v.length - 1).trimRight();
      if (v.length >= 2 && (v[0] == '"' || v[0] == "'") && v[v.length - 1] == v[0]) v = v.substring(1, v.length - 1);
      out.putIfAbsent(m.group(1)!, () => v);
    }
    return out;
  }

  /// نهاية صفٍّ بجدول — قيمة التسمية لا تُؤخذ من الصفّ التالي (خانةٌ فارغة ⇒ null لا تسمية ما بعدها).
  static const rowEnd = '\u0000';

  /// نصوص الصفحة بترتيبها: كلّ نصٍّ بين وسمين سطر، بلا سكربت ولا أنماط، و[rowEnd] عند حدود الصفوف.
  late final List<String> lines = _lines(raw);

  static List<String> _lines(String h) {
    final out = <String>[];
    final low = h.toLowerCase();
    var buf = StringBuffer();
    void flush() {
      final t = entities('$buf').replaceAll(RegExp(r'\s+'), ' ').trim();
      buf = StringBuffer();
      if (t.isNotEmpty) out.add(t);
    }

    var i = 0;
    while (i < h.length) {
      final lt = h.indexOf('<', i);
      if (lt < 0) {
        buf.write(h.substring(i));
        break;
      }
      buf.write(h.substring(i, lt));
      final n = lt + 1 < h.length ? low.codeUnitAt(lt + 1) : 0;
      if (!((n >= 0x61 && n <= 0x7a) || n == 0x2f || n == 0x21 || n == 0x3f)) {
        buf.write('<'); // «أقلّ من» بنصّ، لا وسم
        i = lt + 1;
        continue;
      }
      if (low.startsWith('<!--', lt)) {
        final e = h.indexOf('-->', lt + 4);
        if (e < 0) break;
        i = e + 3;
        continue;
      }
      flush();
      var skip = false;
      for (final t in const ['script', 'style']) {
        if (!low.startsWith('<$t', lt)) continue;
        final e = low.indexOf('</$t', lt);
        i = e < 0 ? h.length : e;
        skip = true;
      }
      if (skip) {
        if (i >= h.length) break;
        final gt = h.indexOf('>', i);
        i = gt < 0 ? h.length : gt + 1;
        continue;
      }
      if (_row.hasMatch(low.substring(lt, lt + 5 > h.length ? h.length : lt + 5)) && out.isNotEmpty && out.last != rowEnd) out.add(rowEnd);
      final gt = h.indexOf('>', lt);
      if (gt < 0) break;
      i = gt + 1;
    }
    flush();
    return out;
  }

  static final _row = RegExp(r'^</?(?:tr|li)(?![a-z])');

  /// رموز HTML (`&amp;` · `&#1593;`) كحروفها.
  static String entities(String s) {
    if (!s.contains('&')) return s.replaceAll('\u00a0', ' ');
    return s.replaceAllMapped(RegExp(r'&(?:#(\d{1,6})|#x([0-9a-f]{1,5})|([a-z]{2,6}));', caseSensitive: false), (m) {
      final code = m.group(1) != null ? int.parse(m.group(1)!) : (m.group(2) != null ? int.parse(m.group(2)!, radix: 16) : null);
      if (code != null) return code == 0 || code > 0x10ffff || (code >= 0xd800 && code <= 0xdfff) ? '' : String.fromCharCode(code);
      return const {'nbsp': ' ', 'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'"}[m.group(3)!.toLowerCase()] ?? m.group(0)!;
    }).replaceAll('\u00a0', ' ');
  }

  static String _norm(String s) => s.trim().toLowerCase().replaceFirst(RegExp(r'\s*[:：]$'), '');

  /// القيمة التي تلي أوّل تسميةٍ موجودة من [labels] (بترتيبها) في صفّها، أو ما بعد «:» بسطرها. التسمية المكرّرة (نسختا
  /// الهاتف والحاسبة) تُتخطّى.
  String? after(List<String> labels) {
    for (final label in labels) {
      final want = _norm(label);
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        if (_norm(line) == want) {
          for (var j = i + 1; j < lines.length && lines[j] != rowEnd; j++) {
            if (_norm(lines[j]) != want && lines[j] != ':') return lines[j];
          }
          continue;
        }
        final c = line.indexOf(RegExp('[:：]'));
        if (c > 0 && _norm(line.substring(0, c)) == want) {
          final v = line.substring(c + 1).trim();
          if (v.isNotEmpty) return v;
        }
      }
    }
    return null;
  }
}

/// أرقامٌ بوحداتها كما تكتبها الأجهزة — ما لا يُفهم null لا صفر.
class CpeNum {
  CpeNum._();

  static final _clock = RegExp(r'(\d{1,4}):([0-5]?\d):([0-5]?\d)');
  static final _unit =
      RegExp(r'(\d{1,6})\s*(years?|y|months?|mon|weeks?|wks?|w|days?|d|hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s|天|小时|时|分钟|分|秒)(?![a-z])');

  /// «71 Day 05:12:32» · «3d 4h 5m» · «05:12:32» · «90861» ⇒ ثوانٍ.
  static int? seconds(String s) {
    final t = s.toLowerCase().trim();
    if (RegExp(r'^\d{1,10}$').hasMatch(t)) return int.parse(t);
    var total = 0;
    var any = false;
    final c = _clock.firstMatch(t);
    if (c != null) {
      total += int.parse(c.group(1)!) * 3600 + int.parse(c.group(2)!) * 60 + int.parse(c.group(3)!);
      any = true;
    }
    for (final m in _unit.allMatches(t)) {
      final n = int.parse(m.group(1)!), unit = m.group(2)!;
      total += n *
          switch (unit.startsWith('mon') ? 'M' : unit[0]) {
            'y' => 31536000,
            'M' => 2592000,
            'w' => 604800,
            'd' || '天' => 86400,
            'h' || '小' || '时' => 3600,
            'm' || '分' => 60,
            _ => 1,
          };
      any = true;
    }
    return any ? total : null;
  }

  static final _size = RegExp(r'^\s*([\d,]*\.?\d+)\s*([kmgt]?)(?:i?b|bytes?)?\s*$', caseSensitive: false);

  /// «1051.90 GB» · «512 MB» · «45258676102» ⇒ بايتات (١٠٢٤).
  static double? bytes(String s) {
    final m = _size.firstMatch(s);
    final n = m == null ? null : double.tryParse(m.group(1)!.replaceAll(',', ''));
    if (n == null) return null;
    return n * const {'': 1, 'k': 1024, 'm': 1048576, 'g': 1073741824, 't': 1099511627776}[m!.group(2)!.toLowerCase()]!;
  }

  static final _rate = RegExp(r'(\d+(?:\.\d+)?)\s*([kmg])(?:bps|bits?/s|b/s|bit|b)?(?![a-z])', caseSensitive: false);

  /// «866.7 Mbps» · «1 Gbps» ⇒ كيلوبت/ث. بلا وحدة ⇒ null (لا يُخمَّن مقياسه).
  static double? kbps(String s) {
    final m = _rate.firstMatch(s);
    final n = m == null ? null : double.tryParse(m.group(1)!);
    return n == null ? null : n * const {'k': 1, 'm': 1000, 'g': 1000000}[m!.group(2)!.toLowerCase()]!;
  }
}
