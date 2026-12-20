import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../models/tower_layout.dart';
import '../../../theme/colors.dart';
import 'tower_topology_logic.dart';

/// رسم «الترابط» — بلغة رسم البرج نفسها (tower_paint.dart): الهيكل بألوان النصّ الهادئة، الضوء الأحمر في القمّة، وسير
/// البيانات شرطاتٌ تتحرّك؛ وكلّه بتوكنات اللوحة فيصحّ بالفاتح والداكن.

/// برجٌ مصغّر بنوعه — رمز البرج على رسم الترابط وفي «شكل البرج» (يرى الوكيل ما يختاره). [waves] موجتا بثٍّ عند القمّة للبرج
/// الرئيسيّ. ٢٠ ديسمبر (المالك: «رمز البرج اريد تغيره بتصمم اجمل» ثمّ «نخلي الوكيل يختار رمز البرج … كلها» ثمّ «خزان ماء الغي»): ستّة أنواع بخطٍّ
/// واحد — الهيكل بلون [strong]، والتفاصيل بـ[soft]، والهوائيّات القطاعيّة مستطيلاتٌ ممتلئة، والضوء الأحمر على قمّة ما هو برجٌ وحده
/// (لا على المنارة ولا عمود الكهرباء).
class MiniTowerPainter extends CustomPainter {
  MiniTowerPainter({required this.type, required this.strong, required this.soft, this.waves});

  final TowerType type;
  final Color strong;
  final Color soft;
  final Color? waves;

  Paint _line(Color c, double w) => Paint()
    ..color = c
    ..strokeWidth = w
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..style = PaintingStyle.stroke;

  /// هوائيٌّ قطاعيّ: مستطيلٌ ممتلئ بزوايا ناعمة.
  void _panel(Canvas canvas, Offset c, {double h = 8}) => canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: c, width: 2.8, height: h), const Radius.circular(1.2)), Paint()..color = strong);

  /// موجتا البثّ للرئيسيّ حول [c].
  void _waves(Canvas canvas, Offset c) {
    final wave = waves;
    if (wave == null) return;
    final p = _line(wave, 1.5);
    for (final r in const [6.5, 10.5]) {
      final rect = Rect.fromCircle(center: c, radius: r);
      p.color = wave.withValues(alpha: r > 8 ? 0.55 : 1);
      canvas.drawArc(rect, -math.pi / 5, math.pi * 2 / 5, false, p);
      canvas.drawArc(rect, math.pi - math.pi / 5, math.pi * 2 / 5, false, p);
    }
  }

  /// الضوء الأحمر في القمّة (+ الموجتان للرئيسيّ).
  void _beacon(Canvas canvas, Offset c) {
    canvas.drawCircle(c, 2.3, Paint()..color = AppColors.error);
    _waves(canvas, c);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w / 2;
    final ground = h - 3.0;
    const top = 13.0;
    final fill = Paint()..color = strong;
    final brace = _line(soft, 1.0);
    void groundLine([double half = 0.32]) => canvas.drawLine(Offset(cx - w * half, ground + 1), Offset(cx + w * half, ground + 1), _line(soft, 1.2));

    switch (type) {
      case TowerType.lattice:
        // شبكيّ: ساقان، تقاطعات X بثلاث طبقات، ومنصّةٌ عند القمّة بهوائيّين قطاعيّين
        final baseHalf = w * 0.23;
        const topHalf = 2.4;
        const plat = top + 3;
        double halfAt(double y) => baseHalf - (baseHalf - topHalf) * ((ground - y) / (ground - plat));
        final levels = [ground, ground - (ground - plat) * 0.42, ground - (ground - plat) * 0.75, plat];
        for (var i = 0; i < levels.length - 1; i++) {
          final y0 = levels[i], y1 = levels[i + 1];
          canvas.drawLine(Offset(cx - halfAt(y0), y0), Offset(cx + halfAt(y1), y1), brace);
          canvas.drawLine(Offset(cx + halfAt(y0), y0), Offset(cx - halfAt(y1), y1), brace);
          if (i > 0) canvas.drawLine(Offset(cx - halfAt(y0), y0), Offset(cx + halfAt(y0), y0), brace);
        }
        final legs = _line(strong, 2.0);
        canvas.drawLine(Offset(cx - baseHalf, ground), Offset(cx - topHalf, plat), legs);
        canvas.drawLine(Offset(cx + baseHalf, ground), Offset(cx + topHalf, plat), legs);
        canvas.drawLine(Offset(cx - 7, plat), Offset(cx + 7, plat), _line(strong, 1.6));
        _panel(canvas, Offset(cx - 7, plat - 2.5));
        _panel(canvas, Offset(cx + 7, plat - 2.5));
        canvas.drawLine(Offset(cx, plat), Offset(cx, top - 5), _line(strong, 1.6));
        groundLine();
        _beacon(canvas, Offset(cx, top - 7));
      case TowerType.pole:
        // عمود (مونوبول): جسمٌ مدبّب، رأسٌ بثلاثة هوائيّات قطاعيّة، وصحن ميكروويف بمنتصفه
        final body = Path()
          ..moveTo(cx - 2.9, ground)
          ..lineTo(cx - 1.3, top + 2)
          ..lineTo(cx + 1.3, top + 2)
          ..lineTo(cx + 2.9, ground)
          ..close();
        canvas.drawPath(body, fill);
        canvas.drawLine(Offset(cx - 8.5, top + 2), Offset(cx + 8.5, top + 2), _line(strong, 1.4));
        _panel(canvas, Offset(cx - 8.5, top + 1), h: 9.5);
        _panel(canvas, Offset(cx + 8.5, top + 1), h: 9.5);
        _panel(canvas, Offset(cx, top - 0.5));
        final dc = Offset(cx + 6.2, top + 14);
        canvas.drawLine(Offset(cx + 2, dc.dy), Offset(dc.dx - 1.5, dc.dy), _line(strong, 1.3));
        canvas.drawPath(Path()..addArc(Rect.fromCircle(center: dc, radius: 4.4), -math.pi / 2, math.pi), _line(strong, 1.6));
        canvas.drawLine(dc.translate(0, -4.4), dc.translate(0, 4.4), brace);
        canvas.drawLine(Offset(cx - 6, ground + 0.5), Offset(cx + 6, ground + 0.5), _line(strong, 1.8));
        canvas.drawLine(Offset(cx, top - 3), Offset(cx, top - 6), _line(strong, 1.4));
        _beacon(canvas, Offset(cx, top - 8));
      case TowerType.roof:
        // سطح بناية: بنايةٌ بشبّاكين، وفوقها صاري بهوائيّين
        final bh = (ground - top) * 0.5;
        final bw = w * 0.6;
        final box = Rect.fromLTWH(cx - bw / 2, ground - bh, bw, bh);
        canvas.drawRect(box, Paint()..color = soft.withValues(alpha: 0.16));
        canvas.drawRect(box, _line(soft, 1.2));
        final win = Paint()..color = soft;
        for (final fx in const [0.18, 0.62]) {
          canvas.drawRect(Rect.fromLTWH(box.left + bw * fx, box.top + bh * 0.28, bw * 0.2, bh * 0.26), win);
          canvas.drawRect(Rect.fromLTWH(box.left + bw * fx, box.top + bh * 0.64, bw * 0.2, bh * 0.2), win);
        }
        canvas.drawLine(Offset(box.left - 2, box.top), Offset(box.right + 2, box.top), _line(strong, 2.0));
        canvas.drawLine(Offset(cx, box.top), Offset(cx, top - 4), _line(strong, 1.8));
        canvas.drawLine(Offset(cx - 5.5, top + 3), Offset(cx + 5.5, top + 3), _line(strong, 1.3));
        _panel(canvas, Offset(cx - 5.5, top + 1.5));
        _panel(canvas, Offset(cx + 5.5, top + 1.5));
        _beacon(canvas, Offset(cx, top - 6));
      case TowerType.guyed:
        // صاري بحبال: صاري نحيف بسلالم، وحبالٌ إلى مرسيين، وهوائيّان عند القمّة
        final mast = _line(strong, 1.3);
        canvas.drawLine(Offset(cx - 1.4, ground), Offset(cx - 1.4, top), mast);
        canvas.drawLine(Offset(cx + 1.4, ground), Offset(cx + 1.4, top), mast);
        for (var y = ground - 4; y > top + 1; y -= 4.5) {
          canvas.drawLine(Offset(cx - 1.4, y), Offset(cx + 1.4, y - 2.2), brace);
        }
        final guy = _line(soft, 1.0);
        final ax = w * 0.38;
        for (final s in const [-1.0, 1.0]) {
          canvas.drawLine(Offset(cx + s * 1.4, top + 5), Offset(cx + s * ax, ground), guy);
          canvas.drawLine(Offset(cx + s * 1.4, top + 15), Offset(cx + s * ax, ground), guy);
          canvas.drawCircle(Offset(cx + s * ax, ground), 1.6, Paint()..color = soft);
        }
        _panel(canvas, Offset(cx - 4.4, top + 1), h: 7.5);
        _panel(canvas, Offset(cx + 4.4, top + 1), h: 7.5);
        canvas.drawLine(Offset(cx - 4.4, top + 1), Offset(cx + 4.4, top + 1), _line(strong, 1.1));
        canvas.drawLine(Offset(cx, top), Offset(cx, top - 5), _line(strong, 1.4));
        _beacon(canvas, Offset(cx, top - 7));
      case TowerType.minaret:
        // منارة: جذعٌ يستدقّ بنافذةٍ مقوّسة، وشرفةٌ على حاملٍ عليها هوائيّان، وجذعٌ أعلى قصير، وقبّةٌ بصليّة يعلوها هلال
        // — بلا ضوءٍ أحمر
        const balcony = top + 9.0;
        const neck = top + 4.5;
        final body = Paint()..color = soft.withValues(alpha: 0.22);
        final shaft = Path()
          ..moveTo(cx - 4.4, ground)
          ..lineTo(cx - 3.2, balcony + 4.5)
          ..lineTo(cx + 3.2, balcony + 4.5)
          ..lineTo(cx + 4.4, ground)
          ..close();
        canvas.drawPath(shaft, body);
        canvas.drawPath(shaft, _line(strong, 1.6));
        final window = Path()
          ..moveTo(cx - 1, ground - 5.5)
          ..lineTo(cx - 1, ground - 8.6)
          ..quadraticBezierTo(cx, ground - 10.2, cx + 1, ground - 8.6)
          ..lineTo(cx + 1, ground - 5.5);
        canvas.drawPath(window, _line(soft, 1.1));
        final corbel = Path()
          ..moveTo(cx - 3.2, balcony + 4.5)
          ..lineTo(cx - 6.6, balcony + 2.2)
          ..lineTo(cx + 6.6, balcony + 2.2)
          ..lineTo(cx + 3.2, balcony + 4.5)
          ..close();
        canvas.drawPath(corbel, fill);
        canvas.drawRRect(
            RRect.fromRectAndRadius(Rect.fromLTRB(cx - 7, balcony - 0.6, cx + 7, balcony + 2.4), const Radius.circular(1)), fill);
        final upper = Rect.fromLTRB(cx - 2.3, neck, cx + 2.3, balcony - 0.6);
        canvas.drawRect(upper, body);
        canvas.drawRect(upper, _line(strong, 1.4));
        final dome = Path()
          ..moveTo(cx - 2.6, neck + 0.4)
          ..cubicTo(cx - 5.4, neck - 2.2, cx - 1.6, neck - 4.6, cx, neck - 6.4)
          ..cubicTo(cx + 1.6, neck - 4.6, cx + 5.4, neck - 2.2, cx + 2.6, neck + 0.4)
          ..close();
        canvas.drawPath(dome, fill);
        canvas.drawLine(Offset(cx, neck - 6.4), Offset(cx, neck - 8.6), _line(strong, 1.1));
        // الهلال: قوسٌ قرناه للأعلى
        canvas.drawArc(Rect.fromCircle(center: Offset(cx, neck - 10.4), radius: 1.7), 0.1 * math.pi, 0.8 * math.pi, false,
            _line(strong, 1.1));
        _panel(canvas, Offset(cx - 5.6, balcony - 3.6), h: 6.5);
        _panel(canvas, Offset(cx + 5.6, balcony - 3.6), h: 6.5);
        groundLine(0.28);
        _waves(canvas, Offset(cx, neck - 9));
      case TowerType.utility:
        // عمود كهرباء: عمودٌ بذراعٍ وعوازل، وصندوق موزّعٍ مثبّت، وهوائيٌّ دائريّ قصير — بلا ضوءٍ أحمر
        canvas.drawLine(Offset(cx, ground), Offset(cx, top + 1), _line(strong, 2.4));
        canvas.drawLine(Offset(cx - 9.5, top + 5), Offset(cx + 9.5, top + 5), _line(strong, 1.7));
        final ins = Paint()..color = soft;
        for (final dx in const [-8.0, -3.5, 3.5, 8.0]) {
          canvas.drawCircle(Offset(cx + dx, top + 3), 1.4, ins);
        }
        final boxR = RRect.fromRectAndRadius(Rect.fromLTWH(cx + 1.8, top + 14, 7, 8), const Radius.circular(1.2));
        canvas.drawRRect(boxR, Paint()..color = soft.withValues(alpha: 0.2));
        canvas.drawRRect(boxR, _line(strong, 1.3));
        canvas.drawLine(Offset(cx + 5.3, top + 14), Offset(cx + 5.3, top + 9), _line(strong, 1.2));
        canvas.drawCircle(Offset(cx + 5.3, top + 8.4), 1.2, Paint()..color = strong);
        canvas.drawLine(Offset(cx, top + 1), Offset(cx, top - 6), _line(strong, 1.4));
        canvas.drawCircle(Offset(cx, top - 6.5), 1.6, Paint()..color = strong);
        groundLine(0.2);
        _waves(canvas, Offset(cx, top - 6.5));
    }
  }

  @override
  bool shouldRepaint(MiniTowerPainter old) =>
      old.type != type || old.strong != strong || old.soft != soft || old.waves != waves;
}

/// وصلةٌ جاهزة للرسم: مسارها ([TopoRoute]) وحالها ونوعها.
@immutable
class TopoEdgeShape {
  const TopoEdgeShape({required this.route, required this.state, this.tree = true, this.hasPill = true, this.fiber = false});

  final TopoRoute route;
  final LinkState state;
  final bool tree;

  /// كيبلٌ ضوئيّ: خطٌّ متّصل تسير عليه نبضات — واللنك اللاسلكيّ شرطاتٌ بلا خطّ.
  final bool fiber;

  /// رأس الوصلة يدخل حبّة السرعة فوق البرج الفرعيّ (وصلة الشجرة) — وإلّا سهمٌ عند البرج نفسه.
  final bool hasPill;

  /// منحنى عموديّ الطرفين (كمخطّطات الهيكل) حين ينزل الفرعيّ عن الرئيسيّ، وخطٌّ مستقيم حين يتجاوران؛ وعبر الممرّ: منحنى
  /// إليه، ثمّ نزولٌ مستقيم بين الأبراج، ثمّ منحنى إلى الفرعيّ.
  Path path() {
    final from = route.from;
    final to = route.to;
    final p = Path()..moveTo(from.dx, from.dy);
    void curve(Offset a, Offset b) {
      final dy = b.dy - a.dy;
      if (dy.abs() < 8 || (b.dx - a.dx).abs() < 1) {
        p.lineTo(b.dx, b.dy);
      } else {
        final mid = a.dy + dy * 0.5;
        p.cubicTo(a.dx, mid, b.dx, mid, b.dx, b.dy);
      }
    }

    final x = route.channelX;
    if (x == null) {
      curve(from, to);
    } else {
      final top = Offset(x, route.channelTop!);
      final bottom = Offset(x, route.channelBottom!);
      curve(from, top);
      p.lineTo(bottom.dx, bottom.dy);
      curve(bottom, to);
    }
    return p;
  }

  /// منتصف المسار — مكان حبّة وصلةٍ ليست فوق برجها.
  Offset get middle {
    final m = path().computeMetrics().firstOrNull;
    if (m == null) return route.from;
    return m.getTangentForOffset(m.length / 2)?.position ?? route.from;
  }

  @override
  bool operator ==(Object other) =>
      other is TopoEdgeShape &&
      other.route == route &&
      other.state == state &&
      other.tree == tree &&
      other.hasPill == hasPill &&
      other.fiber == fiber;

  @override
  int get hashCode => Object.hash(route, state, tree, hasPill, fiber);
}

/// لون حال الوصلة.
Color linkStateColor(LinkState s) => switch (s) {
      LinkState.ok => AppColors.success,
      LinkState.fair => AppColors.warningFill,
      LinkState.weak => AppColors.error,
      LinkState.down => AppColors.error,
      LinkState.unknown => AppColors.textLow,
    };

/// وصلات الأبراج بلون حالها وسيرها من الرئيسيّ للفرعيّ — وكلّ نوعٍ برسمه:
///   • اللنك اللاسلكيّ: شرطاتٌ تسير (بلا خطٍّ تحتها)؛ الواقع منقّطٌ ساكن، وما لم يُقرأ شرطاتٌ رماديّة ساكنة.
///   • الكيبل الضوئيّ: خطٌّ متّصل تسير عليه نبضات؛ الواقع وما لم يُقرأ خطٌّ رماديّ ساكن.
/// والواقع من النوعين عليه ✕.
class TopoEdgesPainter extends CustomPainter {
  TopoEdgesPainter({required this.edges, required this.flow}) : super(repaint: flow);

  final List<TopoEdgeShape> edges;

  /// طور الشرطات 0..1 — الرسّام يُعاد رسمه معه وحده (لا إعادة بناءٍ للشجرة كلّ إطار).
  final Animation<double> flow;

  static const _dash = 7.0;
  static const _gap = 5.0;

  /// نبضة الكيبل: خرزةٌ قصيرة على الخطّ بدورة شرطات اللنك نفسها (١٢) — فتسير بسرعته وتُعاد بلا قفزة.
  static const _pulse = 3.0;
  static const _pulseGap = 9.0;

  /// مسار كلّ وصلة — يُحسب مرّةً لهذا الرسّام (يُعاد رسمه كلّ إطارٍ مع [flow]، ولا يُعاد إنشاؤه إلّا بتغيّر الوصلات).
  late final List<Path> _paths = [for (final e in edges) e.path()];

  @override
  void paint(Canvas canvas, Size size) {
    final phase = flow.value;
    for (var i = 0; i < edges.length; i++) {
      final e = edges[i];
      final path = _paths[i];
      final color = linkStateColor(e.state);
      final flowing = e.state == LinkState.ok || e.state == LinkState.fair || e.state == LinkState.weak;
      Paint stroke(Color c, double w) => Paint()
        ..color = c
        ..style = PaintingStyle.stroke
        ..strokeWidth = w
        ..strokeCap = StrokeCap.round;
      if (e.fiber) {
        if (flowing) {
          canvas.drawPath(path, stroke(color.withValues(alpha: 0.13), e.tree ? 8 : 6));
          canvas.drawPath(path, stroke(color.withValues(alpha: 0.55), e.tree ? 2.4 : 1.9));
          _dashed(canvas, path, _pulse, _pulseGap, phase, stroke(color, e.tree ? 4.2 : 3.4));
        } else {
          canvas.drawPath(path, stroke(e.state == LinkState.down ? AppColors.textLow : AppColors.border, 2));
        }
      } else if (flowing) {
        canvas.drawPath(path, stroke(color.withValues(alpha: 0.13), e.tree ? 7 : 5));
        _dashed(canvas, path, _dash, _gap, phase, stroke(color, e.tree ? 2.3 : 1.8));
      } else if (e.state == LinkState.down) {
        _dashed(canvas, path, 2, 5, 0, stroke(AppColors.textLow, 2));
      } else {
        _dashed(canvas, path, _dash, _gap, 0, stroke(AppColors.border, 2));
      }
      if (!e.hasPill) _arrow(canvas, path, flowing ? color : AppColors.textLow);
      if (e.state == LinkState.down) _cross(canvas, path);
    }
  }

  /// شرطاتٌ على المسار تتقدّم مع [phase] من أوّله لآخره — تُجمع مساراً واحداً فتُرسم بنداءٍ واحد.
  static void _dashed(Canvas canvas, Path path, double dash, double gap, double phase, Paint paint) {
    final out = Path();
    for (final m in path.computeMetrics()) {
      var d = -((1 - phase) * (dash + gap));
      while (d < m.length) {
        final s = math.max(0.0, d);
        final e = math.min(m.length, d + dash);
        if (e > s) out.addPath(m.extractPath(s, e), Offset.zero);
        d += dash + gap;
      }
    }
    canvas.drawPath(out, paint);
  }

  /// رأس سهمٍ عند نهاية المسار باتّجاهه.
  static void _arrow(Canvas canvas, Path path, Color color) {
    final m = path.computeMetrics().firstOrNull;
    final t = m?.getTangentForOffset(m.length);
    if (t == null) return;
    final dir = t.vector / (t.vector.distance == 0 ? 1 : t.vector.distance);
    final n = Offset(-dir.dy, dir.dx);
    final tip = t.position;
    final back = tip - dir * 7;
    canvas.drawPath(
      Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(back.dx + n.dx * 4, back.dy + n.dy * 4)
        ..lineTo(back.dx - n.dx * 4, back.dy - n.dy * 4)
        ..close(),
      Paint()..color = color,
    );
  }

  /// ✕ في منتصف وصلةٍ واقعة.
  static void _cross(Canvas canvas, Path path) {
    final m = path.computeMetrics().firstOrNull;
    final c = m?.getTangentForOffset(m.length * 0.42)?.position;
    if (c == null) return;
    canvas.drawCircle(c, 8, Paint()..color = AppColors.surface);
    canvas.drawCircle(c, 8, Paint()
      ..color = AppColors.error
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6);
    final p = Paint()
      ..color = AppColors.error
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(c + const Offset(-3, -3), c + const Offset(3, 3), p);
    canvas.drawLine(c + const Offset(3, -3), c + const Offset(-3, 3), p);
  }

  @override
  bool shouldRepaint(TopoEdgesPainter old) => old.flow != flow || !_same(old.edges, edges);

  static bool _same(List<TopoEdgeShape> a, List<TopoEdgeShape> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// لـ[ui.PathMetric] — أوّل مقياسٍ أو لا شيء.
extension on ui.PathMetrics {
  ui.PathMetric? get firstOrNull {
    final it = iterator;
    return it.moveNext() ? it.current : null;
  }
}
