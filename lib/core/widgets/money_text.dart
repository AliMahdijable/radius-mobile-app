import 'package:flutter/widgets.dart';

import '../../theme/look.dart';
import '../util/format.dart';

/// مبلغٌ كبير بعملته («IQD 35,000») — تصميم V4 (١ ديسمبر، «واكمل التصميم»): بالأنماط الجديدة (زجاجي/مودرن) يصغر الرمز
/// ويخفت بجانب الرقم كبلاطتي الرصيد والمدينين بالرئيسيّة، فيُقرأ الرقم أوّلاً؛ و«أساسي» `Text` واحدٌ كما كان بالبكسل (الشجرة نفسها،
/// والمفتاح على الـText نفسه). النصّ لا يتغيّر (النسخ، قارئ الشاشة، find.text): «IQD» ثمّ « 35,000» بخطّين في سطرٍ واحد على
/// خطّ قاعدةٍ واحد.
///
/// يصغر الرمز من [kMoneyCodeMinSize] فصاعداً — دونه (صفوف الجداول والقوائم) يبقى بحجم الرقم: أصغر من ذلك لا يُقرأ. نصٌّ لا يبدأ
/// بـ«IQD » («—»، عدد) يُرسم كما هو.
Text moneyText(
  String text, {
  Key? key,
  required TextStyle style,
  TextDirection? textDirection,
  TextAlign? textAlign,
  int? maxLines,
  TextOverflow? overflow,
  Color? codeColor,
}) {
  final parts = _moneyParts(text, style, codeColor);
  if (parts == null) {
    return Text(
      text,
      key: key,
      style: style,
      textDirection: textDirection,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
    );
  }
  return Text.rich(
    TextSpan(children: parts),
    key: key,
    style: style,
    textDirection: textDirection,
    textAlign: textAlign,
    maxLines: maxLines,
    overflow: overflow,
  );
}

/// ما يرسمه [moneyText] كـspan — للقياس بـTextPainter (العرض كما يُرسم بالنمط المختار).
InlineSpan moneySpan(String text, TextStyle style, {Color? codeColor}) {
  final parts = _moneyParts(text, style, codeColor);
  return parts == null ? TextSpan(text: text, style: style) : TextSpan(style: style, children: parts);
}

/// أصغر حجمٍ للرقم يصغر معه الرمز.
const double kMoneyCodeMinSize = 15;

List<InlineSpan>? _moneyParts(String text, TextStyle style, Color? codeColor) {
  if (!Look.styled) return null;
  final size = style.fontSize ?? 14;
  if (size < kMoneyCodeMinSize || !text.startsWith('$kCurrencyCode ')) return null;
  final ink = style.color;
  return [
    TextSpan(
      text: kCurrencyCode,
      style: TextStyle(
        // نصف الرقم تقريباً (١٠٫٥–١٣): ٢٢ ⇒ ١١ كرمز «الإيرادات»، ٢٦ (مودرن) ⇒ ١٣
        fontSize: (size * 0.5).clamp(10.5, 13.0).toDouble(),
        height: style.height, // ارتفاع سطر الرقم نفسه (كما يرثه) — السطر لا يتغيّر
        fontWeight: FontWeight.w700,
        letterSpacing: 0.3,
        // لون الرقم نفسه خافتاً — يصلح على الكرت الأبيض والبطاقة الخضراء والأحمر معاً
        color: codeColor ?? ink?.withValues(alpha: ink.a * 0.62),
      ),
    ),
    TextSpan(text: text.substring(kCurrencyCode.length)),
  ];
}
