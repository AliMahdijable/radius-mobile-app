import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// سطرٌ واحد لا يُبتر: يتّسع ⇒ [child] **حرفاً** (يُرسم بالقيد نفسه، لا يتغيّر بكسلٌ واحد)؛ وإلّا النصّ نفسه يصغر حتى يتّسع بدل «…» أو
/// التلاشي.
///
/// لماذا (تصميم V4، ١ ديسمبر): الخطوط الستّة ليست بعرضٍ واحد — Noto Kufi وAlexandria أعرض من IBM Plex — فتسمياتٌ قصيرة تتّسع اليوم
/// (الشريط السفليّ «قوائم أخرى»، عنوان «تفاصيل المشترك») تُبتر بها بشاشة ٣٢٠ وخطّ الهاتف ×١٫٢. والقاعدة: لا نصّ يُقصّ بأيّ خطّ.
///
/// القياس بعرض النصّ الطبيعيّ كما يرسمه هو ([RenderBox.getMaxIntrinsicWidth] — نمطه الكامل وتكبير خطّ الهاتف)، بهامش نصف بكسل.
/// ⚠️ عنصر رسمٍ لا `LayoutBuilder`: الأخير يرمي داخل `IntrinsicHeight` (كروت «التقارير» المتساوية) — أُمسك بالنماذج قبل الدمج.
class FitLine extends StatelessWidget {
  const FitLine({super.key, required this.child, this.alignment = AlignmentDirectional.centerStart, this.minScale = defaultMinScale});

  /// أصغر تصغيرٍ افتراضيّ — دونه يبقى «…» (ومن يحتاج بديلاً أقصر يقيس به: [RpSearchBox]).
  static const double defaultMinScale = 0.6;

  /// النصّ كما كان — بسطرٍ واحد.
  final Widget child;

  /// موضع النصّ المصغَّر داخل مساحته (الافتراضي بداية السطر؛ تسمية الشريط السفليّ بالوسط).
  final AlignmentGeometry alignment;

  /// أصغر تصغيرٍ مقبول: ما يحتاج أصغر منه (اسمٌ طويلٌ جدّاً في حقلٍ ضيّق) يبقى [child] كما هو — نصٌّ لا يُقرأ أسوأ من «…».
  final double minScale;

  @override
  Widget build(BuildContext context) =>
      _FitLineBox(alignment: alignment.resolve(Directionality.of(context)), minScale: minScale, child: child);
}

/// عنوان شريط الصفحة: كما هو حين يتّسع، وإلّا يصغر ليتّسع بجانب الأزرار حتى نصف حجمه (أضيق شاشة ×١٫٢ بخطٍّ عريض كـCairo:
/// «إيقاف…»، «شبكة الألي…») — ثمّ «…» إن لم يكفِ.
class FitTitle extends StatelessWidget {
  const FitTitle(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => FitLine(minScale: 0.5, child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style));
}

class _FitLineBox extends SingleChildRenderObjectWidget {
  const _FitLineBox({required this.alignment, required this.minScale, required super.child});

  final Alignment alignment;
  final double minScale;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFitLine(alignment, minScale);

  @override
  void updateRenderObject(BuildContext context, _RenderFitLine renderObject) {
    renderObject
      ..alignment = alignment
      ..minScale = minScale;
  }
}

class _RenderFitLine extends RenderProxyBox {
  _RenderFitLine(this._alignment, this._minScale);

  Alignment _alignment;
  set alignment(Alignment v) {
    if (v == _alignment) return;
    _alignment = v;
    markNeedsLayout();
  }

  double _minScale;
  set minScale(double v) {
    if (v == _minScale) return;
    _minScale = v;
    markNeedsLayout();
  }

  double _scale = 1;
  Offset _shift = Offset.zero;

  Matrix4 get _transform => Matrix4.translationValues(_shift.dx, _shift.dy, 0)..scaleByDouble(_scale, _scale, 1, 1);

  /// التصغير اللازم ليتّسع النصّ بقيد [c] — 1 حين يتّسع (أو لا يُقبل تصغيره).
  double _scaleFor(RenderBox c, BoxConstraints constraints) {
    if (!constraints.hasBoundedWidth) return 1;
    final need = c.getMaxIntrinsicWidth(double.infinity);
    final room = constraints.maxWidth;
    if (need <= room - 0.5 || room < need * _minScale) return 1;
    return room / need;
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final c = child;
    if (c == null) return constraints.smallest;
    final s = _scaleFor(c, constraints);
    if (s == 1) return c.getDryLayout(constraints);
    return constraints.constrain(c.getDryLayout(const BoxConstraints()) * s);
  }

  @override
  void performLayout() {
    final c = child;
    _scale = 1;
    _shift = Offset.zero;
    if (c == null) {
      size = constraints.smallest;
      return;
    }
    final s = _scaleFor(c, constraints);
    if (s == 1) {
      c.layout(constraints, parentUsesSize: true);
      size = c.size;
      return;
    }
    c.layout(const BoxConstraints(), parentUsesSize: true); // سطرٌ واحد بعرضه الطبيعيّ ثمّ يصغر
    _scale = (constraints.maxWidth / c.size.width).clamp(0.0, 1.0);
    final scaled = c.size * _scale;
    size = constraints.constrain(scaled);
    _shift = _alignment.alongOffset(Offset(size.width - scaled.width, size.height - scaled.height));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    if (c == null) return;
    if (_scale == 1) {
      layer = null;
      context.paintChild(c, offset);
      return;
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      _transform,
      (ctx, o) => ctx.paintChild(c, o),
      oldLayer: layer is TransformLayer ? layer as TransformLayer : null,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final c = child;
    if (c == null) return false;
    if (_scale == 1) return super.hitTestChildren(result, position: position);
    return result.addWithPaintTransform(
      transform: _transform,
      position: position,
      hitTest: (r, p) => c.hitTest(r, position: p),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    if (_scale != 1) transform.multiply(_transform);
  }
}
