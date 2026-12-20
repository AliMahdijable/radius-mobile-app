import 'package:flutter/painting.dart';

/// نصّ واتساب بعلاماته ⇒ مقاطع منسّقة كما يرسمها واتساب نفسه — لمعاينة «هكذا تصل» في محرّر القوالب (٢٠ ديسمبر ٢٠٢٦ — المالك:
/// «طريقة أضيف معاينة للقوالب حتى الوكيل يشوف شكل القالب شلون راح يرسل بالرسائل»).
///
/// «*عريض*» · «_مائل_» · «~مشطوب~» — والمتداخلة («*عريض _ومائل_*»). قاعدة واتساب: العلامة تفتح في أوّل السطر أو بعد فراغٍ أو
/// علامة ترقيم ويليها حرفٌ غير الفراغ، وتُغلق بالعلامة نفسها يسبقها حرفٌ غير الفراغ ويليها فراغٌ أو ترقيم أو آخر السطر؛ ولا
/// تعبر سطراً. ما لا يطابق يبقى كما كُتب (النجمة في «5*3» نجمة، و«* وحدها *» كما هي).
List<InlineSpan> waSpans(String text, TextStyle base) {
  final out = <InlineSpan>[];
  var at = 0;
  for (final m in _waMark.allMatches(text)) {
    if (m.start > at) out.add(TextSpan(text: text.substring(at, m.start), style: base));
    final style = base.merge(_styleOf(m.group(1)!, base));
    out.add(TextSpan(style: style, children: waSpans(m.group(2)!, style)));
    at = m.end;
  }
  if (at < text.length) out.add(TextSpan(text: text.substring(at), style: base));
  return out;
}

/// النصّ بلا علامات واتساب (ما تقرؤه العين) — للفحص ولقارئ الشاشة.
String waPlain(String text) => text.replaceAllMapped(_waMark, (m) => waPlain(m.group(2)!));

final RegExp _waMark = RegExp(
  r'(?<=^|[\s\p{P}\p{S}])([*_~])(?=\S)([^\n]*?\S)\1(?=$|[\s\p{P}\p{S}])',
  unicode: true,
  multiLine: true,
);

TextStyle _styleOf(String mark, TextStyle base) => switch (mark) {
      '*' => const TextStyle(fontWeight: FontWeight.w700),
      '_' => const TextStyle(fontStyle: FontStyle.italic),
      _ => TextStyle(decoration: TextDecoration.combine([if (base.decoration != null) base.decoration!, TextDecoration.lineThrough])),
    };
