import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../api/main_traffic_api.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'main_traffic_text.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// رسمة اليوم: التحميل خطٌّ بلون العلامة فوق مساحةٍ خافتة، والرفع خطٌّ رماديّ رفيع؛ الأعلى بنقطةٍ ورقمه، والآن بنقطةٍ وهالة.
/// المحور الأفقيّ من منتصف ليل بغداد إلى الآن (ساعةٌ على الأقلّ)، والزمن من اليسار لليمين كما يُقرأ الوقت. فجوةٌ أطول من ربع ساعة
/// بلا قراءة ⇒ الخطّ ينقطع (لا وصلٌ يخترع أرقاماً لم تُقرأ).
class MtChart extends StatelessWidget {
  const MtChart({super.key, required this.today, required this.nowMs, this.height = 132});
  final MtToday today;
  final int nowMs;
  final double height;

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: MtChartPainter(
          today: today,
          nowMs: nowMs,
          down: AppColors.brand,
          up: AppColors.textLow,
          grid: AppColors.borderSoft,
          label: AppColors.textLow,
          peak: AppColors.brand,
          ring: AppColors.surface,
          nowWord: tl('الآن'),
        ),
      ),
    );
  }
}

class MtChartPainter extends CustomPainter {
  MtChartPainter({
    required this.today,
    required this.nowMs,
    required this.down,
    required this.up,
    required this.grid,
    required this.label,
    required this.peak,
    required this.ring,
    required this.nowWord,
  });
  final MtToday today;
  final int nowMs;
  final Color down;
  final Color up;
  final Color grid;
  final Color label;
  final Color peak;
  final Color ring;
  final String nowWord;

  static const _top = 16.0;
  static const _bottom = 18.0;
  static const _gapMs = 15 * 60 * 1000;

  /// سقف المحور = ثلاث خطواتٍ مرتّبة (١ · ١٫٥ · ٢ · ٢٫٥ · ٣ · ٤ · ٥ · ٦ · ٨ × ١٠^ن) فوق الأعلى بقليل — فخطوط الشبكة الثلاثة
  /// أرقامٌ مستديرة (303 ⇒ 150 · 300 · 450).
  static int niceMax(int v) {
    if (v <= 0) return 3000000;
    final step = v * 1.15 / 3;
    final p = math.pow(10, (math.log(step) / math.ln10).floor()).toDouble();
    for (final m in [1.0, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0, 8.0, 10.0]) {
      if (m * p >= step) return (m * p * 3).round();
    }
    return (30 * p).round();
  }

  TextPainter _text(String s, double size) => TextPainter(
        text: TextSpan(text: s, style: AppType.micro(color: label).copyWith(fontSize: size)),
        textDirection: TextDirection.ltr,
      )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final pts = today.series;
    final start = today.fromMs;
    final span = math.max(nowMs - start, 3600 * 1000);
    final w = size.width;
    final h = size.height - _top - _bottom;
    if (w <= 0 || h <= 0) return;
    var vmax = 0;
    for (final p in pts) {
      vmax = math.max(vmax, math.max(p.rx, p.tx));
    }
    final mx = today.max;
    if (mx != null) vmax = math.max(vmax, mx.bps);
    final top = niceMax(vmax);
    double x(int t) => ((t - start) / span).clamp(0.0, 1.0) * w;
    double y(int v) => _top + h - (v / top).clamp(0.0, 1.0) * h;

    // الشبكة: ثلاثة خطوطٍ أفقيّة وأرقامها
    final gp = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 1; i <= 3; i++) {
      final v = (top * i / 3).round();
      final yy = y(v);
      canvas.drawLine(Offset(0, yy), Offset(w, yy), gp);
      final tp = _text(MtText.axis(v), 9.5);
      tp.paint(canvas, Offset(2, yy - tp.height - 1));
    }

    // الوقت: 00 · 06 · 12 · 18 (ما وقع قبل الآن) · الآن
    final hours = <(int, String)>[(0, '00'), (6, '06'), (12, '12'), (18, '18')];
    final nowX = x(nowMs);
    for (final (hr, s) in hours) {
      final t = start + hr * 3600 * 1000;
      if (t > nowMs) continue;
      final xx = x(t);
      if (nowX - xx < 34 && hr != 0) continue; // لا يلتصق بـ«الآن»
      final tp = _text(s, 10.5);
      final dx = hr == 0 ? 0.0 : (xx - tp.width / 2).clamp(0.0, w - tp.width);
      tp.paint(canvas, Offset(dx, size.height - tp.height));
    }
    final nw = _text(nowWord, 10.5);
    nw.paint(canvas, Offset(w - nw.width, size.height - nw.height));

    if (pts.isEmpty) return;

    // مقاطع متّصلة (فجوةٌ أطول من ربع ساعة تقطع الخطّ)
    final segs = <List<MtPoint>>[];
    for (final p in pts) {
      if (segs.isEmpty || p.tMs - segs.last.last.tMs > _gapMs) {
        segs.add([p]);
      } else {
        segs.last.add(p);
      }
    }
    Path line(List<MtPoint> s, int Function(MtPoint) v) {
      final path = Path()..moveTo(x(s.first.tMs), y(v(s.first)));
      for (var i = 1; i < s.length; i++) {
        final a = Offset(x(s[i - 1].tMs), y(v(s[i - 1])));
        final b = Offset(x(s[i].tMs), y(v(s[i])));
        final mid = Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
        path.quadraticBezierTo(a.dx, a.dy, mid.dx, mid.dy);
        if (i == s.length - 1) path.lineTo(b.dx, b.dy);
      }
      return path;
    }

    final fill = Paint()..color = down.withValues(alpha: 0.08);
    final downP = Paint()
      ..color = down
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    final upP = Paint()
      ..color = up
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;
    for (final s in segs) {
      final l = line(s, (p) => p.rx);
      if (s.length > 1) {
        final area = Path.from(l)
          ..lineTo(x(s.last.tMs), _top + h)
          ..lineTo(x(s.first.tMs), _top + h)
          ..close();
        canvas.drawPath(area, fill);
      }
      canvas.drawPath(line(s, (p) => p.tx), upP);
      canvas.drawPath(l, downP);
      if (s.length == 1) canvas.drawCircle(Offset(x(s.first.tMs), y(s.first.rx)), 2, Paint()..color = down);
    }

    // الأعلى: نقطةٌ ورقمه
    if (mx != null) {
      final c = Offset(x(mx.atMs), y(mx.bps));
      canvas.drawCircle(c, 3.6, Paint()..color = ring);
      canvas.drawCircle(c, 2.6, Paint()..color = peak);
      final tp = TextPainter(
        text: TextSpan(text: MtText.rate(mx.bps).$1, style: AppType.microBold(color: peak)),
        textDirection: TextDirection.ltr,
      )..layout();
      final dx = (c.dx - tp.width / 2).clamp(0.0, w - tp.width);
      tp.paint(canvas, Offset(dx, math.max(0, c.dy - tp.height - 3)));
    }

    // الآن: آخر نقطة بهالة
    final last = pts.last;
    final lc = Offset(x(last.tMs), y(last.rx));
    canvas.drawCircle(lc, 6.5, Paint()..color = down.withValues(alpha: 0.14));
    canvas.drawCircle(lc, 3.2, Paint()..color = down);
  }

  @override
  bool shouldRepaint(MtChartPainter old) =>
      old.today != today || old.nowMs != nowMs || old.down != down || old.up != up || old.grid != grid || old.label != label;
}
