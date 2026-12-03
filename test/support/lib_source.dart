// مصدر ملفٍّ من lib كما كُتب قبل لفّ الترجمة (٣ ديسمبر) — لاختبارات تقرأ الكود نصّاً وتبحث عن سطرٍ بعينه:
// tl('…{0}…', [a]) ⇒ '…$a…'، tlIs(x, 'ع') ⇒ x == 'ع'، tlAr(x) ⇒ x، tlChevronFwd ⇒ LucideIcons.chevronLeft300.
// الملفّات خارج lib تُقرأ كما هي.
import 'dart:io';

String libSource(String path) {
  final s = File(path).readAsStringSync();
  final inLib = path.startsWith('lib/') || path.contains('/lib/');
  return inLib && path.endsWith('.dart') ? unwrapTl(s) : s;
}

String unwrapTl(String s) {
  var out = s.replaceAll('tlChevronFwd', 'LucideIcons.chevronLeft300');
  out = out.replaceAllMapped(
      RegExp(r"(!?)tlIs\(([^,()]+(?:\([^()]*\))?), ('(?:[^'\\]|\\.)*')\)"),
      (m) => '${m[2]} ${m[1] == '!' ? '!=' : '=='} ${m[3]}');
  out = out.replaceAllMapped(RegExp(r'tlAr\(([\w.]+)\)'), (m) => m[1]!);
  return _unwrapCalls(out);
}

final _identChar = RegExp(r'[\w.$]');
final _simpleId = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');
final _idStart = RegExp(r'[A-Za-z0-9_]');

String _unwrapCalls(String s) {
  final b = StringBuffer();
  var i = 0;
  while (i < s.length) {
    final j = s.indexOf('tl(', i);
    if (j < 0) {
      b.write(s.substring(i));
      break;
    }
    if (j > 0 && _identChar.hasMatch(s[j - 1])) {
      b.write(s.substring(i, j + 3));
      i = j + 3;
      continue;
    }
    final r = _parseTl(s, j);
    if (r == null) {
      b.write(s.substring(i, j + 3));
      i = j + 3;
      continue;
    }
    b.write(s.substring(i, j));
    b.write(r.$2);
    i = r.$1;
  }
  return b.toString();
}

int _skipGap(String s, int k) {
  while (k < s.length) {
    final c = s[k];
    if (c == ' ' || c == '\n' || c == '\t' || c == '\r') {
      k++;
    } else if (s.startsWith('//', k)) {
      final e = s.indexOf('\n', k);
      k = e < 0 ? s.length : e + 1;
    } else {
      break;
    }
  }
  return k;
}

int _endOfString(String s, int k) {
  final q = s[k];
  var m = k + 1;
  while (m < s.length && s[m] != q) {
    m += s[m] == r'\' ? 2 : 1;
  }
  return m; // موضع علامة الإغلاق
}

(int, String)? _parseTl(String s, int j) {
  var k = _skipGap(s, j + 3);
  final pieces = <String>[];
  while (k < s.length && (s[k] == "'" || s[k] == '"')) {
    final e = _endOfString(s, k);
    if (e >= s.length) return null;
    pieces.add(s.substring(k, e + 1));
    final g = _skipGap(s, e + 1);
    if (g < s.length && (s[g] == "'" || s[g] == '"')) {
      pieces.add(s.substring(e + 1, g)); // الفراغ بين النصّين المتجاورين كما هو
      k = g;
    } else {
      k = g;
      break;
    }
  }
  if (pieces.isEmpty) return null;
  final args = <String>[];
  if (k < s.length && s[k] == ',') {
    k = _skipGap(s, k + 1);
    if (k >= s.length || s[k] != '[') return null;
    var depth = 0, a0 = k + 1, m = k;
    while (m < s.length) {
      final c = s[m];
      if (c == "'" || c == '"') {
        m = _endOfString(s, m) + 1;
        continue;
      }
      if (c == '(' || c == '[' || c == '{') depth++;
      if (c == ')' || c == ']' || c == '}') {
        depth--;
        if (depth == 0) {
          args.add(s.substring(a0, m).trim());
          break;
        }
      }
      if (c == ',' && depth == 1) {
        args.add(s.substring(a0, m).trim());
        a0 = m + 1;
      }
      m++;
    }
    k = _skipGap(s, m + 1);
    if (k < s.length && s[k] == ',') k = _skipGap(s, k + 1);
  }
  if (k >= s.length || s[k] != ')') return null;
  final out = StringBuffer();
  for (var p = 0; p < pieces.length; p++) {
    final piece = pieces[p];
    if (p.isOdd) {
      out.write(piece);
      continue;
    }
    out.write(piece.replaceAllMapped(RegExp(r'\{(\d+)\}'), (m) {
      final i = int.parse(m[1]!);
      if (i >= args.length) return m[0]!;
      final a = _unwrapCalls(args[i]);
      final next = m.end < piece.length ? piece[m.end] : '';
      return _simpleId.hasMatch(a) && !_idStart.hasMatch(next) ? '\$$a' : '\${$a}';
    }));
  }
  return (k + 1, out.toString());
}
