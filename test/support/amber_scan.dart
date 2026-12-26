import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/theme/colors.dart';

/// ماسحا الأصفر بالوضع الداكن على شاشةٍ مرسومة (٢٦ ديسمبر — المالك على «54%» الباهت بصفّ السكتر: «اي صلحه هم للنسخة 223»).
/// لونان لا يتبادلان: `AppColors.warning` يفتح بالداكن (#E0B457) ليُقرأ به، و`AppColors.warningFill` ثابت (#97650B) ليُكتب عليه أبيض.
/// بالفاتح هما لونٌ واحد ⇒ لا معنى للمسح إلّا بالداكن.

/// كلّ نصٍّ وأيقونة (الأيقونة حرفٌ من خطّها) مرسومٍ بالتعبئة الثابتة — يبهت على الأسطح الداكنة (3.1:1).
List<String> dimAmberInk(WidgetTester t) => _inks(t.allElements, AppColors.warningFill);

/// كلّ نصٍّ وأيقونةٍ بيضاء فوق الأصفر الفاتح — 1.9:1.
List<String> whiteOnLightAmber(WidgetTester t) {
  final out = <String>[];
  for (final e in t.allElements) {
    final bg = switch (e.widget) {
      DecoratedBox(decoration: BoxDecoration(:final color)) => color,
      Ink(decoration: BoxDecoration(:final color)) => color,
      Material(:final color) => color,
      ColoredBox(:final color) => color,
      _ => null,
    };
    if (bg != AppColors.warning) continue;
    out.addAll(_inks(_below(e), AppColors.onBrand));
  }
  return out;
}

Iterable<Element> _below(Element root) {
  final out = <Element>[];
  void walk(Element e) {
    out.add(e);
    e.visitChildElements(walk);
  }

  root.visitChildElements(walk);
  return out;
}

List<String> _inks(Iterable<Element> elements, Color ink) {
  final out = <String>[];
  for (final e in elements) {
    final w = e.widget;
    if (w is! RichText) continue;
    // اللون يُورَّث من أصل النصّ إلى أجزائه ما لم تحدّده هي
    void walk(InlineSpan span, Color? inherited) {
      if (span is! TextSpan) return;
      final color = span.style?.color ?? inherited;
      if (color == ink && (span.text ?? '').trim().isNotEmpty) out.add(span.text!);
      for (final c in span.children ?? const <InlineSpan>[]) {
        walk(c, color);
      }
    }

    walk(w.text, null);
  }
  return out;
}
