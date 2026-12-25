import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../api/main_traffic_api.dart';
import '../../services/main_traffic_live.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'main_traffic_text.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// أرقام المحور الرأسيّ فوق الرسمة: كلٌّ على رقعةٍ بلون البطاقة شبه معتمة — فالخطّ الذي يمرّ بمستوى الرقم يمرّ تحته لا فوق حروفه.
void mtAxisLabels(Canvas canvas, List<(TextPainter, Offset)> labels, Color surface) {
  final bg = Paint()..color = surface.withValues(alpha: 0.88);
  for (final (tp, o) in labels) {
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(o.dx - 2, o.dy, tp.width + 5, tp.height), const Radius.circular(3)), bg);
    tp.paint(canvas, o);
  }
}

/// رسمة اليوم: التحميل خطٌّ بلون العلامة فوق مساحةٍ خافتة، والرفع خطٌّ رماديّ رفيع؛ الأعلى بنقطةٍ ورقمه، والآن بنقطةٍ وهالة.
/// المحور الأفقيّ من منتصف ليل بغداد إلى الآن — أو من ساعة أوّل قراءةٍ إن بدأت قراءات اليوم بعده بأكثر من ساعة ([MtChartPainter.axisStart]:
/// سيرفرٌ أُضيف اليوم كانت دقائقه تنضغط في نقطةٍ عند الحافّة) — نصف ساعةٍ على الأقلّ تنتهي بالآن ([MtChartPainter.axisRange]: آخر
/// نقطةٍ عند «الآن» دائماً)، والزمن من اليسار لليمين كما يُقرأ الوقت.
/// فجوةٌ أطول من ربع ساعة بلا قراءة ⇒ الخطّ ينقطع (لا وصلٌ يخترع أرقاماً لم تُقرأ).
class MtChart extends StatelessWidget {
  const MtChart({super.key, required this.today, required this.nowMs, this.firstEverMs, this.height = 132});
  final MtToday today;
  final int nowMs;

  /// أوّل قراءةٍ وصلت من هذا السيرفر أصلاً (`first_ms`) — قبل اليوم ⇒ المحور من منتصف الليل دائماً ([MtChartPainter.axisStart])
  final int? firstEverMs;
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
          firstEverMs: firstEverMs,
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
    this.firstEverMs,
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
  final int? firstEverMs;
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
  static const _hourMs = 3600 * 1000;

  /// أقصر محور: نصف ساعة
  static const minSpanMs = 30 * 60 * 1000;

  /// بداية المحور: منتصف ليل بغداد — إلّا إن بدأت قراءات اليوم بعده بأكثر من ساعة (سيرفرٌ أُضيف اليوم) فمن ساعة أوّل قراءة.
  /// (٢٥ ديسمبر — المالك: «والكراف مينرسم اصلا فقط نقطه ثابته»: عشر دقائق على محور ستّ عشرة ساعة = ثلاثة بكسلات تحت نقطة «الآن».)
  /// [firstEverMs] قبل اليوم = سيرفرٌ قديم انقطعت قراءته صباحاً: المحور يبقى من منتصف الليل فيُرى الانقطاع فراغاً (لا يُخفى بتقصير المحور).
  static int axisStart(MtToday today, {int? firstEverMs}) {
    final pts = today.series;
    if (pts.isEmpty) return today.fromMs;
    final lead = pts.first.tMs - today.fromMs;
    if (lead <= _hourMs) return today.fromMs;
    if (firstEverMs != null && firstEverMs < today.fromMs) return today.fromMs;
    return today.fromMs + (lead ~/ _hourMs) * _hourMs;
  }

  /// المحور المرسوم (بدايته، طوله): ينتهي بالآن دائماً — وما قصر عن [minSpanMs] يُمدّ إلى الوراء لا إلى الأمام (فلا تقف آخر نقطةٍ
  /// وسط الرسمة وكلمة «الآن» عند حافّتها).
  static (int, int) axisRange(MtToday today, int nowMs, {int? firstEverMs}) {
    final span = math.max(nowMs - axisStart(today, firstEverMs: firstEverMs), minSpanMs);
    return (nowMs - span, span);
  }

  /// خطوة علامات الوقت بالدقائق بحسب طول المحور: ربع ساعة · نصف · ساعة · ساعتان · ٣ · ٦ (اليوم الكامل 00 · 06 · 12 · 18).
  static int labelStepMin(int spanMs) {
    final m = spanMs / 60000;
    if (m <= 45) return 15;
    if (m <= 120) return 30;
    if (m <= 240) return 60;
    if (m <= 480) return 120;
    if (m <= 720) return 180;
    return 360;
  }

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
    final (start, span) = axisRange(today, nowMs, firstEverMs: firstEverMs);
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

    // الشبكة: ثلاثة خطوطٍ أفقيّة — وأرقامها تُرسم آخراً فوق الخطّ ([mtAxisLabels]: خطٌّ يمرّ بمستوى الرقم لا يشطبه)
    final gp = Paint()
      ..color = grid
      ..strokeWidth = 1;
    final yLabels = <(TextPainter, Offset)>[];
    for (var i = 1; i <= 3; i++) {
      final v = (top * i / 3).round();
      final yy = y(v);
      canvas.drawLine(Offset(0, yy), Offset(w, yy), gp);
      final tp = _text(MtText.axis(v), 9.5);
      yLabels.add((tp, Offset(2, yy - tp.height - 1)));
    }

    // الوقت بتوقيت بغداد على المحور، خطوته بحسب طوله ([labelStepMin]): دون الساعة «16:30»، وإلّا الساعة وحدها «16» · ثمّ «الآن»
    final nw = _text(nowWord, 10.5);
    nw.paint(canvas, Offset(w - nw.width, size.height - nw.height));
    final stepMs = labelStepMin(span) * 60000;
    final nowX = x(nowMs);
    var lastEnd = -1e9;
    for (var k = ((start - today.fromMs) / stepMs).ceil(); today.fromMs + k * stepMs <= nowMs; k++) {
      final at = today.fromMs + k * stepMs;
      final mins = (k * stepMs ~/ 60000) % 1440;
      final hh = (mins ~/ 60).toString().padLeft(2, '0');
      final tp = _text(stepMs < _hourMs ? '$hh:${(mins % 60).toString().padLeft(2, '0')}' : hh, 10.5);
      final dx = (x(at) - tp.width / 2).clamp(0.0, math.max(0.0, w - tp.width)).toDouble();
      // لا تتراكب علامتان، ولا تلتصق علامةٌ بـ«الآن»
      if (dx < lastEnd + 6 || dx + tp.width > nowX - nw.width - 6) continue;
      tp.paint(canvas, Offset(dx, size.height - tp.height));
      lastEnd = dx + tp.width;
    }

    if (pts.isEmpty) {
      mtAxisLabels(canvas, yLabels, ring);
      return;
    }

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
    mtAxisLabels(canvas, yLabels, ring);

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
      old.today != today || old.nowMs != nowMs || old.firstEverMs != firstEverMs || old.down != down || old.up != up || old.grid != grid || old.label != label;
}

/// الرسمة الحيّة (٢٥ ديسمبر): آخر [windowMs] من القراءة اللحظيّة — تتحرّك مع كلّ نبضة. التحميل خطٌّ بلون العلامة فوق مساحةٍ خافتة،
/// والرفع خطٌّ رماديّ رفيع، وآخر نقطةٍ بهالة. الخطوط مستقيمة بين العيّنات (لا تنعيم يوحي بقراءاتٍ بينها)، وانقطاعٌ أطول من ثلاث
/// نبضات يقطع الخطّ. والنافذة تبدأ بعشرين ثانية وتطول مع القراءة حتى [windowMs] ([spanFor]) — فالخطّ يملأ الرسمة خلال ثوانٍ من فتح
/// البطاقة، لا نقطةً عند الحافّة تنتظر دقيقتين.
class MtLiveChart extends StatelessWidget {
  const MtLiveChart({super.key, required this.samples, required this.nowMs, required this.windowMs, this.height = 132});
  final List<MtLiveSample> samples;
  final int nowMs;
  final int windowMs;
  final double height;

  /// أقصر نافذة
  static const minSpanMs = 20 * 1000;

  /// طول النافذة المرسومة: من أقدم عيّنةٍ ضمن [windowMs] إلى الآن — [minSpanMs] على الأقلّ و[windowMs] على الأكثر (ثمّ تنزلق).
  static int spanFor(List<MtLiveSample> samples, int nowMs, int windowMs) {
    final lo = math.min(minSpanMs, windowMs);
    for (final s in samples) {
      if (s.atMs >= nowMs - windowMs) return (nowMs - s.atMs).clamp(lo, windowMs);
    }
    return lo;
  }

  /// علامة حافّة النافذة: «قبل 20 ثانية» (بخمس ثوانٍ، ولا تنزل عن 15 فالتمييز «ثانية» دائماً) · «قبل دقيقة» · «قبل دقيقتين».
  static String agoWord(int spanMs) {
    final s = math.max(15, (spanMs / 5000).round() * 5);
    return s < 60 ? tl('قبل {0} ثانية', ['$s']) : MtText.ago(0, spanMs);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // theme-dep (dark-mode)
    final span = spanFor(samples, nowMs, windowMs);
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: MtLiveChartPainter(
          samples: samples,
          nowMs: nowMs,
          windowMs: span,
          down: AppColors.brand,
          up: AppColors.textLow,
          grid: AppColors.borderSoft,
          label: AppColors.textLow,
          surface: AppColors.surface,
          leftWord: agoWord(span),
          // علامة الوسط للنافذة الكاملة وحدها (دقيقتان ⇒ «قبل دقيقة») — وهي تطول لا رقم ثابتاً لوسطها
          midWord: span >= windowMs && span >= 120000 ? agoWord(span ~/ 2) : '',
          nowWord: tl('الآن'),
        ),
      ),
    );
  }
}

class MtLiveChartPainter extends CustomPainter {
  MtLiveChartPainter({
    required this.samples,
    required this.nowMs,
    required this.windowMs,
    required this.down,
    required this.up,
    required this.grid,
    required this.label,
    required this.surface,
    required this.leftWord,
    required this.midWord,
    required this.nowWord,
  });
  final List<MtLiveSample> samples;
  final int nowMs;
  final int windowMs;
  final Color down;
  final Color up;
  final Color grid;
  final Color label;
  final Color surface;
  final String leftWord;
  final String midWord;
  final String nowWord;

  static const _top = 16.0;
  static const _bottom = 18.0;

  /// فجوةٌ بين عيّنتين أطول من هذه تقطع الخطّ: ثلاثة أضعاف الفاصل الغالب (ثانيةٌ مباشرةً، ثانيتان عبر الـVPN)، وخمس ثوانٍ على الأقلّ.
  static int gapMs(List<MtLiveSample> s) {
    if (s.length < 3) return 5000;
    final d = [for (var i = 1; i < s.length; i++) s[i].atMs - s[i - 1].atMs]..sort();
    return math.max(5000, d[d.length ~/ 2] * 3);
  }

  TextPainter _text(String s, double size, TextDirection dir) => TextPainter(
        text: TextSpan(text: s, style: AppType.micro(color: label).copyWith(fontSize: size)),
        textDirection: dir,
      )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height - _top - _bottom;
    if (w <= 0 || h <= 0 || windowMs <= 0) return;
    final from = nowMs - windowMs;
    final pts = [
      for (final s in samples)
        if (s.atMs >= from) s,
    ];
    var vmax = 0;
    for (final p in pts) {
      vmax = math.max(vmax, math.max(p.rx, p.tx));
    }
    final top = MtChartPainter.niceMax(vmax);
    double x(int t) => ((t - from) / windowMs).clamp(0.0, 1.0) * w;
    double y(int v) => _top + h - (v / top).clamp(0.0, 1.0) * h;

    final gp = Paint()
      ..color = grid
      ..strokeWidth = 1;
    final yLabels = <(TextPainter, Offset)>[];
    for (var i = 1; i <= 3; i++) {
      final v = (top * i / 3).round();
      final yy = y(v);
      canvas.drawLine(Offset(0, yy), Offset(w, yy), gp);
      final tp = _text(MtText.axis(v), 9.5, TextDirection.ltr);
      yLabels.add((tp, Offset(2, yy - tp.height - 1)));
    }

    // الزمن من اليسار لليمين: قبل دقيقتين · قبل دقيقة · الآن
    final lw = _text(leftWord, 10.5, TextDirection.rtl);
    final nw = _text(nowWord, 10.5, TextDirection.rtl);
    final mw = _text(midWord, 10.5, TextDirection.rtl);
    lw.paint(canvas, Offset(0, size.height - lw.height));
    nw.paint(canvas, Offset(w - nw.width, size.height - nw.height));
    final mx = w / 2 - mw.width / 2;
    if (midWord.isNotEmpty && mx > lw.width + 8 && mx + mw.width < w - nw.width - 8) mw.paint(canvas, Offset(mx, size.height - mw.height));

    if (pts.isEmpty) {
      mtAxisLabels(canvas, yLabels, surface);
      return;
    }
    final gap = gapMs(pts);
    final segs = <List<MtLiveSample>>[];
    for (final p in pts) {
      if (segs.isEmpty || p.atMs - segs.last.last.atMs > gap) {
        segs.add([p]);
      } else {
        segs.last.add(p);
      }
    }
    Path line(List<MtLiveSample> s, int Function(MtLiveSample) v) {
      final path = Path()..moveTo(x(s.first.atMs), y(v(s.first)));
      for (var i = 1; i < s.length; i++) {
        path.lineTo(x(s[i].atMs), y(v(s[i])));
      }
      return path;
    }

    final fill = Paint()..color = down.withValues(alpha: 0.08);
    final downP = Paint()
      ..color = down
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    final upP = Paint()
      ..color = up
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    for (final s in segs) {
      if (s.length == 1) {
        canvas.drawCircle(Offset(x(s.first.atMs), y(s.first.tx)), 1.6, Paint()..color = up);
        canvas.drawCircle(Offset(x(s.first.atMs), y(s.first.rx)), 2, Paint()..color = down);
        continue;
      }
      final l = line(s, (p) => p.rx);
      final area = Path.from(l)
        ..lineTo(x(s.last.atMs), _top + h)
        ..lineTo(x(s.first.atMs), _top + h)
        ..close();
      canvas.drawPath(area, fill);
      canvas.drawPath(line(s, (p) => p.tx), upP);
      canvas.drawPath(l, downP);
    }
    mtAxisLabels(canvas, yLabels, surface);

    // الآن: آخر نقطة بهالة
    final last = pts.last;
    final lc = Offset(x(last.atMs), y(last.rx));
    canvas.drawCircle(lc, 6.5, Paint()..color = down.withValues(alpha: 0.14));
    canvas.drawCircle(lc, 3.2, Paint()..color = down);
  }

  @override
  bool shouldRepaint(MtLiveChartPainter old) =>
      !identical(old.samples, samples) || old.nowMs != nowMs || old.windowMs != windowMs || old.leftWord != leftWord || old.down != down || old.up != up || old.grid != grid || old.label != label;
}
