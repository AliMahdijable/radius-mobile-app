import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/widgets/fit_line.dart';

import 'support/app_fonts.dart';

/// [FitLine]: يتّسع ⇒ النصّ كما هو بالقيد نفسه؛ لا يتّسع ⇒ يصغر ولا يُبتر؛ ويعمل داخل `IntrinsicHeight` (كروت التقارير المتساوية —
/// النسخة الأولى بـ`LayoutBuilder` رمت هناك).
void main() {
  setUpAll(loadAppFonts);

  Widget app(Widget child) => MaterialApp(
        home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(body: Center(child: child))),
      );

  const label = 'التفعيلات والتمديدات';
  const style = TextStyle(fontFamily: 'IBMPlexSansArabic', fontSize: 16);

  RenderParagraph para(WidgetTester t) => t.renderObject<RenderParagraph>(find.byType(RichText));

  /// عرض النصّ كما يُرسم على الشاشة (بعد تحويل التصغير).
  double drawnWidth(WidgetTester t) {
    final box = t.renderObject<RenderBox>(find.byType(RichText));
    final m = box.getTransformTo(null);
    return MatrixUtils.transformPoint(m, Offset(box.size.width, 0)).dx - MatrixUtils.transformPoint(m, Offset.zero).dx;
  }

  testWidgets('يتّسع ⇒ بلا تصغير وبحجم النصّ نفسه', (t) async {
    await t.pumpWidget(app(const SizedBox(
      width: 400,
      child: FitLine(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
    )));
    expect(para(t).didExceedMaxLines, isFalse);
    expect(t.getSize(find.byType(FitLine)).width, 400, reason: 'قيد العرض نفسه كالنصّ العاري (SizedBox ضيّق)');
    expect(drawnWidth(t), closeTo(t.renderObject<RenderBox>(find.byType(RichText)).size.width, 1e-6));
  });

  testWidgets('لا يتّسع ⇒ يصغر بلا «…» ويبقى داخل عرضه', (t) async {
    await t.pumpWidget(app(const SizedBox(
      width: 90,
      child: FitLine(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
    )));
    expect(para(t).didExceedMaxLines, isFalse);
    final natural = t.renderObject<RenderBox>(find.byType(RichText)).size.width;
    expect(natural, greaterThan(90), reason: 'النصّ مرسومٌ بعرضه الكامل (لا مقصوصاً) ثمّ مصغَّر');
    expect(drawnWidth(t), lessThanOrEqualTo(90.5));
  });

  testWidgets('أصغر من الحدّ الأدنى ⇒ يبقى كما هو («…» أسلم من نصٍّ لا يُقرأ)', (t) async {
    await t.pumpWidget(app(const SizedBox(
      width: 20,
      child: FitLine(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
    )));
    expect(para(t).didExceedMaxLines, isTrue);
  });

  testWidgets('داخل IntrinsicHeight بلا استثناء', (t) async {
    await t.pumpWidget(app(const SizedBox(
      width: 200,
      child: IntrinsicHeight(
        child: Row(children: [
          Expanded(child: FitLine(child: Text(label, maxLines: 1, style: style))),
          Expanded(child: FitLine(child: Text('ق', maxLines: 1, style: style))),
        ]),
      ),
    )));
    expect(t.takeException(), isNull);
  });
}
