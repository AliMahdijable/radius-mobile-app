import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/core/util/format.dart';
import 'package:rad_mysvcs/core/widgets/design_sheet.dart';
import 'package:rad_mysvcs/core/widgets/money_text.dart';
import 'package:rad_mysvcs/theme/app_look.dart';
import 'package:rad_mysvcs/theme/colors.dart';

import 'support/app_fonts.dart';

/// «IQD» صغيرٌ خافت بجانب المبالغ الكبيرة (تصميم V4، ١ ديسمبر — «واكمل التصميم»). يثبت: (١) «أساسي» Text واحدٌ بالنصّ نفسه
/// (اللقطات بالبكسل)؛ (٢) بالأنماط الجديدة الرمز أصغر من الرقم وأخفت، والنصّ الكامل كما هو (النسخ وfind.text وقارئ الشاشة)؛
/// (٣) الرقم الصغير ونصٌّ بلا رمز كما هما؛ (٤) القياس (moneySpan) = الرسم؛ (٥) «المبلغ المطلوب» بأضيق شاشة لا يُقصّ.
double _lum(Color c) {
  double ch(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double _contrast(Color a, Color b) {
  final la = _lum(a), lb = _lum(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  setUpAll(loadAppFonts); // القياس بالخطّ الحقيقيّ لا الاحتياطيّ (كلّ محرفٍ مربّعٌ بحجم الخطّ)
  tearDown(() => AppColors.setStyle(AppStyle.classic));

  const big = TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: Color(0xFF101828));
  final amount = withCurrency(formatIQD(35000));

  test('«أساسي»: Text واحد بالنصّ نفسه — لا span', () {
    AppColors.setStyle(AppStyle.classic);
    final t = moneyText(amount, style: big, key: const ValueKey('m'));
    expect(t.data, 'IQD 35,000');
    expect(t.textSpan, isNull);
    expect(t.key, const ValueKey('m'));
    expect((moneySpan(amount, big) as TextSpan).text, 'IQD 35,000');
  });

  for (final st in [AppStyle.glass, AppStyle.modern]) {
    test('${st.name}: الرمز أصغر وأخفت والنصّ كما هو', () {
      AppColors.setStyle(st);
      final t = moneyText(amount, style: big);
      expect(t.data, isNull);
      final span = t.textSpan! as TextSpan;
      expect(span.toPlainText(), 'IQD 35,000', reason: 'النسخ وfind.text وقارئ الشاشة');
      final code = span.children!.first as TextSpan;
      expect(code.text, kCurrencyCode);
      expect(code.style!.fontSize, 11, reason: 'نصف ٢٢ كرمز «الإيرادات»');
      expect(code.style!.color!.a, closeTo(0.62, 0.01));
      // يبقى مقروءاً على الكرت الأبيض وعلى البطاقة الخضراء (الأبيض خافتاً)
      expect(_contrast(Color.alphaBlend(code.style!.color!, Colors.white), Colors.white), greaterThan(3));
      final onBrand = moneyText(amount, style: big.copyWith(color: Colors.white)).textSpan! as TextSpan;
      final onBrandCode = (onBrand.children!.first as TextSpan).style!.color!;
      expect(_contrast(Color.alphaBlend(onBrandCode, const Color(0xFF103D2E)), const Color(0xFF103D2E)), greaterThan(3));
      // الحدود: ٣٠ ⇒ ١٣ (لا يكبر)، ١٥ ⇒ ١٠٫٥ (لا يصغر أكثر)
      expect(((moneyText(amount, style: big.copyWith(fontSize: 30)).textSpan! as TextSpan).children!.first as TextSpan)
          .style!.fontSize, 13);
      expect(((moneyText(amount, style: big.copyWith(fontSize: 15)).textSpan! as TextSpan).children!.first as TextSpan)
          .style!.fontSize, 10.5);
    });

    test('${st.name}: الرقم الصغير ونصٌّ بلا رمز كما هما', () {
      AppColors.setStyle(st);
      expect(moneyText(amount, style: big.copyWith(fontSize: 14)).data, 'IQD 35,000', reason: 'صفوف الجداول');
      expect(moneyText('—', style: big).data, '—');
      expect(moneyText('35,000', style: big).data, '35,000');
      expect(moneyText('IQD', style: big).data, 'IQD', reason: 'الرمز وحده ليس مبلغاً');
    });
  }

  testWidgets('القياس (moneySpan) = الرسم، والرسم أضيق من «أساسي»', (t) async {
    double drawn() => t.getSize(find.byKey(const ValueKey('m'))).width;
    double measured() {
      final tp = TextPainter(text: moneySpan(amount, big), textDirection: TextDirection.ltr)..layout();
      final w = tp.width;
      tp.dispose();
      return w;
    }

    Future<void> pump() => t.pumpWidget(Directionality(
          textDirection: TextDirection.rtl,
          child: Center(child: moneyText(amount, style: big, key: const ValueKey('m'), textDirection: TextDirection.ltr)),
        ));
    AppColors.setStyle(AppStyle.classic);
    await pump();
    final classic = drawn();
    expect(classic, closeTo(measured(), 0.01));
    AppColors.setStyle(AppStyle.glass);
    await pump();
    expect(drawn(), closeTo(measured(), 0.01));
    expect(drawn(), lessThan(classic));
    expect(find.text('IQD 35,000'), findsOneWidget, reason: 'find.text يجد Text.rich بنصّه الكامل');
  });

  test('iqdText: نصّ الخادم «N د.ع» ⇒ «IQD N» للرسائل والعرض — وغيره كما هو', () {
    expect(iqdText('فائدة 2% (2,000 د.ع)'), 'فائدة 2% (IQD 2,000)');
    expect(iqdText('فائدة 700 د.ع'), 'فائدة IQD 700');
    expect(iqdText('تمّ شحن 50,000 د.ع لـ«najaf40»'), 'تمّ شحن IQD 50,000 لـ«najaf40»');
    expect(iqdText('رصيدك -1,500 د.ع'), 'رصيدك IQD -1,500');
    expect(iqdText('السعر: 35,000 د.ع | المدفوع: 10,000 د.ع'), 'السعر: IQD 35,000 | المدفوع: IQD 10,000');
    expect(iqdText('لا مبلغ هنا'), 'لا مبلغ هنا');
    expect(iqdText('IQD 5,000'), 'IQD 5,000');
  });

  for (final st in AppStyle.values) {
    testWidgets('«المبلغ المطلوب» بعرض ٣٢٠ وخطّ ١٫٢ (${st.name}): لا قصّ', (t) async {
      AppColors.setStyle(st);
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(1.2)),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: SheetPlanCard(
                  planLabel: 'الباقة',
                  planName: 'Plus',
                  durationLabel: 'شهران',
                  amountLabel: 'المبلغ المطلوب',
                  amount: withCurrency(formatIQD(1250000)),
                  strikethrough: withCurrency(formatIQD(1500000)),
                ),
              ),
            ),
          ),
        ),
      ));
      expect(t.takeException(), isNull);
      for (final p in t.renderObjectList<RenderParagraph>(find.byType(RichText))) {
        final s = p.text.toPlainText();
        if (!s.startsWith('IQD') && s != 'المبلغ المطلوب') continue; // المبالغ وتسميتها وحدها
        expect(p.didExceedMaxLines, isFalse, reason: s);
        final tp = TextPainter(text: p.text, textDirection: p.textDirection, textScaler: p.textScaler, maxLines: 1)..layout();
        expect(tp.width, lessThanOrEqualTo(p.size.width + 0.5), reason: 'مقصوص: $s');
        tp.dispose();
      }
      expect(find.text('IQD 1,250,000'), findsOneWidget);
    });
  }
}
