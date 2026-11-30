import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// شكلان لصفٍّ واحد يُختار بينهما **بالعرض المتاح**: [wide] حين يتّسع ([fits]) — يُرسم كما هو حرفاً — وإلّا [narrow] (سطرٌ ثانٍ
/// كامل بدل «…»).
///
/// كـ`LayoutBuilder` لكنّه يُسأل عن أبعاده الذاتيّة: لوحة الحاسبة تضع «الإيرادات» و«آخر النشاطات» داخل `IntrinsicHeight` لتتساوى
/// أطوالها، و`LayoutBuilder` يرمي هناك («does not support returning intrinsic dimensions») — أُمسك باختبارات الحاسبة (١ ديسمبر).
/// هنا السؤال عن الارتفاع بعرضٍ ما يُجاب من الشكل الذي سيُرسم بذلك العرض.
///
/// [fits] تُستدعى أثناء التخطيط: لا `context` فيها — تُحسب مدخلاتها (سلّم الخطّ، نمط النصّ المحيط، الاتّجاه) بالبناء وتُلتقط.
/// الشكل الآخر يُخطَّط بالقيد نفسه (اتّساق الشجرة) ولا يُرسم ولا يُلمس ولا يُقرأ للدلالات، وهو «خارج المسرح» للباحثين في الشجرة.
class WidthSwitch extends MultiChildRenderObjectWidget {
  WidthSwitch({super.key, required this.fits, required Widget wide, required Widget narrow}) : super(children: [wide, narrow]);

  /// يتّسع [wide] في هذا العرض؟
  final bool Function(double width) fits;

  /// [node] داخل الشكل غير المرسوم لـWidthSwitch؟ — لفاحصي القصّ: الشكل الخفيّ يُخطَّط بالقيد نفسه فيبدو «مقصوصاً» وهو لا يُرسم.
  static bool isInHiddenForm(RenderObject node) {
    RenderObject child = node;
    var parent = node.parent;
    while (parent != null) {
      if (parent is _RenderWidthSwitch && parent._shown != null && !identical(parent._shown, child)) return true;
      child = parent;
      parent = parent.parent;
    }
    return false;
  }

  @override
  MultiChildRenderObjectElement createElement() => _WidthSwitchElement(this);

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderWidthSwitch(fits);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) => (renderObject as _RenderWidthSwitch).fits = fits;
}

/// الشكل غير المرسوم «خارج المسرح» كـ[Offstage]: الباحثون في الشجرة (find.text وأدوات الفحص) يرون ما يُرسم وحده — لا النصّ مرّتين.
class _WidthSwitchElement extends MultiChildRenderObjectElement {
  _WidthSwitchElement(WidthSwitch super.widget);

  @override
  void debugVisitOnstageChildren(ElementVisitor visitor) {
    final shown = (renderObject as _RenderWidthSwitch)._shown;
    visitChildren((child) {
      if (shown == null || identical(child.renderObject, shown)) visitor(child);
    });
  }
}

class _SwitchParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderWidthSwitch extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _SwitchParentData>, RenderBoxContainerDefaultsMixin<RenderBox, _SwitchParentData> {
  _RenderWidthSwitch(this._fits);

  bool Function(double width) _fits;
  set fits(bool Function(double width) v) {
    _fits = v;
    markNeedsLayout(); // دالّةٌ جديدة كلّ بناء — ومدخلاتها (الخطّ، النمط) قد تغيّرت
  }

  RenderBox? _shown;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _SwitchParentData) child.parentData = _SwitchParentData();
  }

  RenderBox get _wide => firstChild!;
  RenderBox get _narrow => childAfter(firstChild!)!;
  RenderBox _pick(double width) => (!width.isFinite || _fits(width)) ? _wide : _narrow;

  @override
  void performLayout() {
    final shown = _pick(constraints.maxWidth);
    final hidden = identical(shown, _wide) ? _narrow : _wide;
    shown.layout(constraints, parentUsesSize: true);
    hidden.layout(constraints);
    size = constraints.constrain(shown.size);
    _shown = shown;
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) => _pick(constraints.maxWidth).getDryLayout(constraints);

  @override
  double computeMinIntrinsicHeight(double width) => _pick(width).getMinIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) => _pick(width).getMaxIntrinsicHeight(width);

  @override
  double computeMinIntrinsicWidth(double height) => _narrow.getMinIntrinsicWidth(height);

  @override
  double computeMaxIntrinsicWidth(double height) => _wide.getMaxIntrinsicWidth(height);

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => _shown?.getDistanceToActualBaseline(baseline);

  @override
  void paint(PaintingContext context, Offset offset) {
    final s = _shown;
    if (s != null) context.paintChild(s, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final s = _shown;
    return s != null && s.hitTest(result, position: position);
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    final s = _shown;
    if (s != null) visitor(s);
  }
}
