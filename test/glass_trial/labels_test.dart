// عناوين لوحات المقارنة بالعربيّ (تجربة «زجاجي» بمكتبة الزجاج السائل، ٣ ديسمبر) — تُرسم بخطّ التطبيق نفسه (أداة الصور بلا مُشكِّلٍ
// عربيّ تفكّك الحروف). LABELS_OUT=<مجلّد> flutter test test/glass_trial/labels_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';

const _labels = <String, String>{
  'before': 'قبل — الزجاجي الحالي',
  'after': 'بعد — الزجاج السائل الجديد',
  'center': 'زرّ الإضافة بالوسط (مثل اليوم)',
  'side': 'زرّ الإضافة جانباً (مثل أبل)',
  'light': 'فاتح',
  'dark': 'داكن',
  'narrow': 'أضيق شاشة — عرض ٣٢٠ وخطّ الهاتف ×١٫٢',
};

void main() {
  final out = Platform.environment['LABELS_OUT'];
  setUpAll(loadAllAppFonts);
  for (final e in _labels.entries) {
    testWidgets('label ${e.key}', (t) async {
      final key = GlobalKey();
      await t.pumpWidget(Directionality(
        textDirection: TextDirection.rtl,
        child: Center(
          child: RepaintBoundary(
            key: key,
            child: Container(
              color: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Text(
                e.value,
                style: const TextStyle(
                  fontFamily: 'IBMPlexSansArabic',
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF103D2E),
                ),
              ),
            ),
          ),
        ),
      ));
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final png = await t.runAsync(() async {
        final im = await boundary.toImage(pixelRatio: 2);
        final bd = await im.toByteData(format: ui.ImageByteFormat.png);
        im.dispose();
        return bd!.buffer.asUint8List();
      });
      File('$out/${e.key}.png')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(png!);
    }, skip: out == null || out.isEmpty);
  }
}
