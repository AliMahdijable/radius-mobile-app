import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// الشعاران نفسهما كأيقونات خطّ (assets/fonts/channel_glyphs.ttf — يُبنى بـ~/release_work/channel_icons_1206/build_channel_font.py من
/// مسارَي هذا الملفّ) لكلّ مكانٍ يأخذ IconData (رأس نافذة، زرّ، شريحة…): يتلوّنان ويُصغَّران كأيّ LucideIcons، ولا ينقلبان بالعربيّة.
abstract final class ChannelIcons {
  static const String _family = 'ChannelGlyphs';
  static const IconData whatsapp = IconData(0xE001, fontFamily: _family);

  /// الطائرة وحدها (وزن أيقونات التطبيق الرفيعة).
  static const IconData telegram = IconData(0xE002, fontFamily: _family);

  /// الشعار كاملاً (دائرة مملوءة وطائرة مفرّغة).
  static const IconData telegramFull = IconData(0xE003, fontFamily: _family);
}

/// شعارا واتساب وتلغرام مرسومان من مسارهما (Simple Icons — CC0) بلا حزمةٍ ولا صورة: يتبعان اللون والحجم كأيّ أيقونة.
enum BrandGlyphKind {
  /// الحلقة وسمّاعة الهاتف — رفيعةٌ بطبعها (سُمك الحلقة ≈ ١٫٧ من ٢٤).
  whatsapp,

  /// الدائرة المملوءة والطائرة مفرّغة — الشعار كما هو.
  telegramFull,

  /// الطائرة وحدها — وزنٌ يقارب أيقونات التطبيق الرفيعة.
  telegramPlane,
}

const _whatsapp =
    'M17.472 14.382c-.297-.149-1.758-.867-2.03-.967-.273-.099-.471-.148-.67.15-.197.297-.767.966-.94 1.164-.173.199-.347.223-.644.075-.297-.15-1.255-.463-2.39-1.475-.883-.788-1.48-1.761-1.653-2.059-.173-.297-.018-.458.13-.606.134-.133.298-.347.446-.52.149-.174.198-.298.298-.497.099-.198.05-.371-.025-.52-.075-.149-.669-1.612-.916-2.207-.242-.579-.487-.5-.669-.51-.173-.008-.371-.01-.57-.01-.198 0-.52.074-.792.372-.272.297-1.04 1.016-1.04 2.479 0 1.462 1.065 2.875 1.213 3.074.149.198 2.096 3.2 5.077 4.487.709.306 1.262.489 1.694.625.712.227 1.36.195 1.871.118.571-.085 1.758-.719 2.006-1.413.248-.694.248-1.289.173-1.413-.074-.124-.272-.198-.57-.347m-5.421 7.403h-.004a9.87 9.87 0 01-5.031-1.378l-.361-.214-3.741.982.998-3.648-.235-.374a9.86 9.86 0 01-1.51-5.26c.001-5.45 4.436-9.884 9.888-9.884 2.64 0 5.122 1.03 6.988 2.898a9.825 9.825 0 012.893 6.994c-.003 5.45-4.437 9.884-9.885 9.884m8.413-18.297A11.815 11.815 0 0012.05 0C5.495 0 .16 5.335.157 11.892c0 2.096.547 4.142 1.588 5.945L.057 24l6.305-1.654a11.882 11.882 0 005.683 1.448h.005c6.554 0 11.89-5.335 11.893-11.893a11.821 11.821 0 00-3.48-8.413Z';

const _telegramFull =
    'M11.944 0A12 12 0 0 0 0 12a12 12 0 0 0 12 12 12 12 0 0 0 12-12A12 12 0 0 0 12 0a12 12 0 0 0-.056 0zm4.962 7.224c.1-.002.321.023.465.14a.506.506 0 0 1 .171.325c.016.093.036.306.02.472-.18 1.898-.962 6.502-1.36 8.627-.168.9-.499 1.201-.82 1.23-.696.065-1.225-.46-1.9-.902-1.056-.693-1.653-1.124-2.678-1.8-1.185-.78-.417-1.21.258-1.91.177-.184 3.247-2.977 3.307-3.23.007-.032.014-.15-.056-.212s-.174-.041-.249-.024c-.106.024-1.793 1.14-5.061 3.345-.48.33-.913.49-1.302.48-.428-.008-1.252-.241-1.865-.44-.752-.245-1.349-.374-1.297-.789.027-.216.325-.437.893-.663 3.498-1.524 5.83-2.529 6.998-3.014 3.332-1.386 4.025-1.627 4.476-1.635z';

const _telegramPlane =
    'M16.906 7.224c.1-.002.321.023.465.14a.506.506 0 0 1 .171.325c.016.093.036.306.02.472-.18 1.898-.962 6.502-1.36 8.627-.168.9-.499 1.201-.82 1.23-.696.065-1.225-.46-1.9-.902-1.056-.693-1.653-1.124-2.678-1.8-1.185-.78-.417-1.21.258-1.91.177-.184 3.247-2.977 3.307-3.23.007-.032.014-.15-.056-.212s-.174-.041-.249-.024c-.106.024-1.793 1.14-5.061 3.345-.48.33-.913.49-1.302.48-.428-.008-1.252-.241-1.865-.44-.752-.245-1.349-.374-1.297-.789.027-.216.325-.437.893-.663 3.498-1.524 5.83-2.529 6.998-3.014 3.332-1.386 4.025-1.627 4.476-1.635z';

final Map<BrandGlyphKind, ui.Path> _cache = {};

ui.Path brandGlyphPath(BrandGlyphKind k) => _cache[k] ??= parseSvgPath(switch (k) {
      BrandGlyphKind.whatsapp => _whatsapp,
      BrandGlyphKind.telegramFull => _telegramFull,
      BrandGlyphKind.telegramPlane => _telegramPlane,
    });

/// شعارٌ بحجم أيقونة: [size] مربّعاً، والمسار يُوضع في وسطه بنسبته (الطائرة وحدها تُكبَّر لتملأه كبقيّة الأيقونات).
class BrandGlyph extends StatelessWidget {
  const BrandGlyph(this.kind, {super.key, this.size = 20, required this.color, this.semanticLabel});

  final BrandGlyphKind kind;
  final double size;
  final Color color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => Semantics(
        label: semanticLabel,
        child: SizedBox.square(
          dimension: size,
          child: CustomPaint(painter: _GlyphPainter(brandGlyphPath(kind), color, fit: kind == BrandGlyphKind.telegramPlane)),
        ),
      );
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.path, this.color, {required this.fit});
  final ui.Path path;
  final Color color;

  /// يملأ المربّع بحدود المسار نفسه (لا مربّع ٢٤ الأصليّ).
  final bool fit;

  @override
  void paint(Canvas canvas, Size size) {
    final b = fit ? path.getBounds() : const Rect.fromLTWH(0, 0, 24, 24);
    final s = math.min(size.width / b.width, size.height / b.height) * (fit ? 0.92 : 1);
    canvas.save();
    canvas.translate((size.width - b.width * s) / 2 - b.left * s, (size.height - b.height * s) / 2 - b.top * s);
    canvas.scale(s);
    canvas.drawPath(path, Paint()..color = color..isAntiAlias = true);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.path != path || old.color != color || old.fit != fit;
}

/// قارئ بيانات مسار SVG (M L H V C S Q T A Z، مطلقةً ونسبيّة) ⇒ مسار Flutter. أرقامٌ متلاصقة («-.5.5») وأعلام القوس المتلاصقة («01-5»).
ui.Path parseSvgPath(String d) {
  final p = ui.Path();
  final t = _Tok(d);
  double cx = 0, cy = 0, sx = 0, sy = 0;
  double? qx, qy; // آخر نقطة تحكّم (للانعكاس بـS وT)
  var cmd = '';
  var last = '';
  while (true) {
    t.skip();
    if (t.eof) break;
    if (t.atCommand) {
      cmd = t.take();
    } else if (cmd.isEmpty) {
      throw FormatException('svg path: number before command at ${t.i}');
    }
    final rel = cmd == cmd.toLowerCase();
    final up = cmd.toUpperCase();
    double ox(double v) => rel ? cx + v : v;
    double oy(double v) => rel ? cy + v : v;
    switch (up) {
      case 'M':
        final x = ox(t.num()), y = oy(t.num());
        p.moveTo(x, y);
        cx = sx = x;
        cy = sy = y;
        qx = qy = null;
        last = 'M';
        cmd = rel ? 'l' : 'L'; // الأزواج التالية خطوط
        continue;
      case 'Z':
        p.close();
        cx = sx;
        cy = sy;
        qx = qy = null;
        last = 'Z';
        cmd = '';
        continue;
      case 'L':
        final x = ox(t.num()), y = oy(t.num());
        p.lineTo(x, y);
        cx = x;
        cy = y;
        qx = qy = null;
      case 'H':
        final x = ox(t.num());
        p.lineTo(x, cy);
        cx = x;
        qx = qy = null;
      case 'V':
        final y = rel ? cy + t.num() : t.num();
        p.lineTo(cx, y);
        cy = y;
        qx = qy = null;
      case 'C':
        final x1 = ox(t.num()), y1 = oy(t.num()), x2 = ox(t.num()), y2 = oy(t.num()), x = ox(t.num()), y = oy(t.num());
        p.cubicTo(x1, y1, x2, y2, x, y);
        qx = x2;
        qy = y2;
        cx = x;
        cy = y;
      case 'S':
        final r1x = (last == 'C' || last == 'S') && qx != null ? 2 * cx - qx : cx;
        final r1y = (last == 'C' || last == 'S') && qy != null ? 2 * cy - qy : cy;
        final x2 = ox(t.num()), y2 = oy(t.num()), x = ox(t.num()), y = oy(t.num());
        p.cubicTo(r1x, r1y, x2, y2, x, y);
        qx = x2;
        qy = y2;
        cx = x;
        cy = y;
      case 'Q':
        final x1 = ox(t.num()), y1 = oy(t.num()), x = ox(t.num()), y = oy(t.num());
        p.quadraticBezierTo(x1, y1, x, y);
        qx = x1;
        qy = y1;
        cx = x;
        cy = y;
      case 'T':
        final r1x = (last == 'Q' || last == 'T') && qx != null ? 2 * cx - qx : cx;
        final r1y = (last == 'Q' || last == 'T') && qy != null ? 2 * cy - qy : cy;
        final x = ox(t.num()), y = oy(t.num());
        p.quadraticBezierTo(r1x, r1y, x, y);
        qx = r1x;
        qy = r1y;
        cx = x;
        cy = y;
      case 'A':
        final rx = t.num().abs(), ry = t.num().abs(), rot = t.num();
        final large = t.flag(), sweep = t.flag();
        final x = ox(t.num()), y = oy(t.num());
        if (rx == 0 || ry == 0) {
          p.lineTo(x, y);
        } else {
          p.arcToPoint(Offset(x, y), radius: Radius.elliptical(rx, ry), rotation: rot, largeArc: large, clockwise: sweep);
        }
        cx = x;
        cy = y;
        qx = qy = null;
      default:
        throw FormatException('svg path: unsupported command $cmd');
    }
    last = up;
  }
  return p;
}

class _Tok {
  _Tok(this.s);
  final String s;
  int i = 0;

  bool get eof => i >= s.length;

  void skip() {
    while (i < s.length) {
      final c = s.codeUnitAt(i);
      if (c == 32 || c == 44 || c == 9 || c == 10 || c == 13) {
        i++;
      } else {
        break;
      }
    }
  }

  bool get atCommand {
    skip();
    if (eof) return false;
    final c = s.codeUnitAt(i);
    final letter = (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
    return letter && c != 101 && c != 69; // e/E جزء رقم
  }

  String take() => s[i++];

  bool _digit(int c) => c >= 48 && c <= 57;

  double num() {
    skip();
    final start = i;
    if (i < s.length && (s[i] == '+' || s[i] == '-')) i++;
    var dot = false;
    while (i < s.length) {
      final c = s.codeUnitAt(i);
      if (_digit(c)) {
        i++;
      } else if (c == 46 && !dot) {
        dot = true;
        i++;
      } else {
        break;
      }
    }
    if (i < s.length && (s[i] == 'e' || s[i] == 'E')) {
      final save = i;
      i++;
      if (i < s.length && (s[i] == '+' || s[i] == '-')) i++;
      final ds = i;
      while (i < s.length && _digit(s.codeUnitAt(i))) {
        i++;
      }
      if (i == ds) i = save;
    }
    if (i == start) throw FormatException('svg path: number expected at $start');
    return double.parse(s.substring(start, i));
  }

  bool flag() {
    skip();
    final c = s[i++];
    if (c != '0' && c != '1') throw FormatException('svg path: arc flag expected at ${i - 1}');
    return c == '1';
  }
}
