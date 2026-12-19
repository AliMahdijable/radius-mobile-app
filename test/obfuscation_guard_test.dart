import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// حارس «تشويش الكود» (المالك ١٩ ديسمبر: «نحتاج نشوه الكود … ما يأثر على العمليات … ما أريد يصير أخطاء بالبرنامج»).
///
/// نسخ المتاجر تُبنى بـ`--obfuscate`: أسماء الأصناف والدوالّ تتبدّل إلى رموزٍ بلا معنى. دليل Flutter الرسميّ (flutter build -h):
/// «Object.runtimeType وType.toString وEnum.toString وStackTrace.toString ترجع نتائج مشوّشة، وأيّ كودٍ يعتمد على الأسماء ينكسر».
/// تجربةٌ على المحرّك نفسه (١٩ ديسمبر، `~/release_work/obfuscation_1219/probe.dart`): `runtimeType` ⇒ «Ki» فتسقط مقارنته بالاسم؛
/// أمّا `Enum.name` و`values.byName` وفحص `is` ومساواة الأنواع ونصّ الأخطاء الثابت فسليمة.
///
/// القاعدة: لا قرار في الكود يُبنى على **اسم** صنفٍ أو دالّةٍ نصّاً. البدائل: `is`، مساواة الأنواع (`x.runtimeType == Foo`)، `Enum.name`،
/// أو نصٌّ ثابتٌ يكتبه الصنف نفسه في `toString`. ذكر الاسم في سجلّ أو تقرير خطأ مسموح (يُقرأ بخريطة الأسماء المحفوظة لكلّ نسخة).
/// مهارة `pro-app-hardening` تشرح البناء ورفع الرموز وخريطة الطريق.
void main() {
  final rules = <(String, RegExp)>[
    ('مقارنة اسم الصنف بنصّ', RegExp(r'''runtimeType(\.toString\(\))?\s*[!=]=\s*['"]''')),
    ('مقارنة نصٍّ باسم الصنف', RegExp(r'''['"][A-Za-z_]\w*['"]\s*[!=]=\s*[\w.?!]*runtimeType''')),
    ('تحليل اسم الصنف نصّاً', RegExp(r'runtimeType\.toString\(\)\.(contains|startsWith|endsWith|split|substring|indexOf)\(')),
    ('switch على اسم الصنف', RegExp(r'switch\s*\([^)]*runtimeType\.toString\(\)')),
    ('مقارنة اسمٍ مُدرَج بنصّ', RegExp(r'''\$\{?[\w.?!]*runtimeType\}?['"]\s*[!=]=''')),
    ('مقارنة Enum.toString بنصّ (استعمل .name)', RegExp(r'''\.toString\(\)\s*[!=]=\s*['"][A-Z]\w*\.\w+['"]''')),
    ('اسم Enum من toString (استعمل .name)', RegExp(r'''\.toString\(\)\.split\(['"]\.['"]\)''')),
  ];

  List<String> hits(String line) => [
        for (final (name, re) in rules)
          if (re.hasMatch(line)) name,
      ];

  test('الكاشف نفسه يمسك الأنماط ولا يمسّ المسموح', () {
    for (final bad in [
      "if (e.runtimeType.toString() == 'ClientException') {",
      "if ('ClientException' == e.runtimeType.toString()) {",
      "final dio = e.runtimeType.toString().contains('Dio');",
      "switch (page.runtimeType.toString()) {",
      "if ('\${e.runtimeType}' == 'Foo') {",
      "if (mode.toString() == 'CardMode.compact') {",
      "final n = mode.toString().split('.').last;",
    ]) {
      expect(hits(bad), isNotEmpty, reason: 'لم يُمسك: $bad');
    }
    for (final ok in [
      "final kind = e is DioException ? 'dio:\${e.type.name}' : e.runtimeType.toString();",
      "if (kDebugMode) debugPrint('🔴 [AI] \$what: \${e.runtimeType}');",
      "if (e is ClientException) return true;",
      "if (x.runtimeType == Foo) return;",
      "final name = 'deskpage:\${page.runtimeType}';",
      "await storage.write(key: k, value: mode.name);",
      "if (m.startsWith('ClientException')) {",
    ]) {
      expect(hits(ok), isEmpty, reason: 'مُسك خطأً: $ok');
    }
  });

  test('🚨 لا قرار في lib على اسم صنفٍ أو Enum.toString — التشويش يبدّلهما', () {
    final offenders = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      // المكتبات المنسوخة داخل lib (إن وُجدت) خارج القاعدة؛ third_party خارج lib أصلاً.
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final raw = lines[i];
        final code = raw.trimLeft().startsWith('//') ? '' : raw.split(' // ').first;
        final h = hits(code);
        if (h.isNotEmpty) offenders.add('${f.path}:${i + 1} — ${h.join('، ')}\n    ${raw.trim()}');
      }
    }
    expect(offenders, isEmpty,
        reason: 'كودٌ ينكسر بتشويش نسخ المتاجر (--obfuscate):\n${offenders.join('\n')}\n\n'
            'البديل: `is` أو مساواة الأنواع أو Enum.name أو نصٌّ ثابت في toString — مهارة pro-app-hardening.');
  });
}
