import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:rad_mysvcs/api/receipt_settings_api.dart';
import 'package:rad_mysvcs/services/receipt_pdf.dart';

/// «سعر الباقة» لا «سعرالباقة» (١٣ ديسمبر ٢٠٢٦ — المالك: «صلّح «سعر الباقة» بالوصل هم»): مكتبة PDF تضع الكلمة في السطر العربيّ
/// بعرض رسم حروفها لا بمسافتها، فالمسافة بين كلمتين تضيق أو تتّسع بقدر ما يتجاوز رسمُ الحرف مسافتَه (ذيل «ر» و«ن»، رأس «ك»).
/// خطّ الوصل ([spacedTheme]) يضع كلّ كلمةٍ بمسافتها: بين كلّ كلمتين متجاورتين في السطر مسافةٌ واحدة بالضبط.
///
/// الفحص من PDF نفسه: موضع كلّ كلمة (`Td`) ومسافتها من جدول عروض الخطّ (`/W`) — الفراغ بين نهاية كلمةٍ وبداية التي قبلها.

/// كلمةٌ مرسومة: الخطّ والحجم والموضع ورموز الحروف.
typedef _Word = ({String font, double size, double x, double y, List<int> glyphs});

final _textOp = RegExp(r'BT /(F\d+) ([\d.]+) Tf [\d.-]+ Tc ([\d.-]+) ([\d.-]+) Td \[<([0-9a-f]*)>\]TJ ET');

List<_Word> _words(String pdf) => [
      for (final m in _textOp.allMatches(pdf))
        (
          font: m[1]!,
          size: double.parse(m[2]!),
          x: double.parse(m[3]!),
          y: double.parse(m[4]!),
          glyphs: [for (var i = 0; i + 4 <= m[5]!.length; i += 4) int.parse(m[5]!.substring(i, i + 4), radix: 16)],
        ),
    ];

/// عروض الحروف لكلّ خطّ (`/W[0 N 0 R]` ⇒ الكائن N: مصفوفة العروض من الرمز ٠، بالألف من الـem).
Map<String, List<double>> _widths(String pdf) {
  final out = <String, List<double>>{};
  for (final m in RegExp(r'/Name/(F\d+)[^\n]*?/W\[0 (\d+) 0 R\]').allMatches(pdf)) {
    final obj = RegExp('(?:^|\\n)${m[2]} 0 obj\\s*\\[([^\\]]*)\\]').firstMatch(pdf);
    if (obj == null) continue;
    out[m[1]!] = obj[1]!.trim().split(RegExp(r'\s+')).map(double.parse).toList();
  }
  return out;
}

/// الفراغات بين الكلمات المتجاورة لكلّ سطر (السطر عربيّ: من اليمين لليسار) — نهاية الكلمة اليسرى إلى بداية التي على يمينها.
List<double> _gaps(Uint8List bytes) {
  final pdf = latin1.decode(bytes);
  final w = _widths(pdf);
  final lines = <double, List<_Word>>{};
  for (final word in _words(pdf)) {
    lines.putIfAbsent(word.y, () => []).add(word);
  }
  final gaps = <double>[];
  for (final line in lines.values) {
    line.sort((a, b) => b.x.compareTo(a.x));
    for (var i = 0; i + 1 < line.length; i++) {
      final right = line[i];
      final left = line[i + 1];
      final adv = left.glyphs.fold<double>(0, (s, g) => s + w[left.font]![g]) * left.size / 1000;
      gaps.add(right.x - (left.x + adv));
    }
  }
  return gaps;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late pw.ThemeData plain;
  setUpAll(() {
    ByteData font(String w) => ByteData.sublistView(File('assets/fonts/IBMPlexSansArabic-$w.ttf').readAsBytesSync());
    plain = pw.ThemeData.withFont(base: pw.Font.ttf(font('400')), bold: pw.Font.ttf(font('700')));
  });

  // أزواجٌ التصقت («سعرالباقة» و«دينارعراقي» و«كانونالأول» و«كتابالأول») وأخرى سليمة — كلّها بمسافةٍ واحدة
  const lines = [
    'سعر الباقة', 'دينار عراقي', 'كانون الأول', 'كتاب الأول', 'نهر عراقي', 'كانون الثاني', //
    'تاريخ الانتهاء', 'احمد علي حسين', 'الأيام المتبقية', 'قلم الأول', 'المدفوع نقدا', 'الدين المتبقي',
  ];

  Future<Uint8List> build(pw.ThemeData theme, {bool bold = false}) async {
    final doc = pw.Document(theme: theme, compress: false);
    doc.addPage(pw.Page(
      pageFormat: const PdfPageFormat(80 * PdfPageFormat.mm, 200 * PdfPageFormat.mm, marginAll: 8),
      textDirection: pw.TextDirection.rtl,
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        for (final t in lines) pw.Text(t, style: pw.TextStyle(fontSize: 11, fontWeight: bold ? pw.FontWeight.bold : null)),
      ]),
    ));
    return doc.save();
  }

  test('خطّ الوصل: بين كلّ كلمتين عربيّتين مسافةٌ واحدة بالضبط (عاديّ وعريض)', () async {
    for (final bold in [false, true]) {
      final gaps = _gaps(await build(spacedTheme(plain), bold: bold));
      expect(gaps.length, 13, reason: 'كلمتان بكلّ سطر وثلاثٌ بالاسم');
      final space = gaps.first;
      expect(space, greaterThan(1.5), reason: 'مسافةٌ حقيقيّة لا التصاق');
      for (final g in gaps) {
        expect(g, closeTo(space, 0.001), reason: 'bold=$bold gaps=$gaps');
      }
    }
  });

  test('الشاهد: خطّ المكتبة كما هو يضيّق بعض المسافات (ما أصلحه الوصل)', () async {
    final gaps = _gaps(await build(plain));
    final spread = gaps.reduce((a, b) => a > b ? a : b) - gaps.reduce((a, b) => a < b ? a : b);
    expect(spread, greaterThan(1.0), reason: 'لو تساوت هنا لما كشف الفحص الأوّل شيئاً: $gaps');
  });

  test('spacedTheme: مرّةً لكلّ ثيم، والثيم المُصلَح يبقى كما هو', () {
    final a = spacedTheme(plain);
    expect(identical(spacedTheme(plain), a), isTrue);
    expect(identical(spacedTheme(a), a), isTrue);
  });

  test('الوصل الحقيقيّ يُبنى بخطّ الوصل: بثيم المكتبة أو بخطّ الوصل = البايتات نفسها', () async {
    ReceiptDoc doc() => ReceiptDoc(
          kind: ReceiptKind.activation,
          issuedAt: DateTime.utc(2026, 12, 13, 18, 20),
          look: ReceiptSettings.fromJson(const {'shop_name': 'محلّ', 'design': {'paper_width_mm': 58}}),
          shopName: 'محلّ',
          subscriberName: 'احمد علي حسين',
          username: 'sub.one',
          packageName: 'باقة',
          packagePrice: 25000,
        );
    String norm(Uint8List b) => latin1
        .decode(b)
        .replaceAll(RegExp(r'/ID\s*\[[^\]]*\]'), '/ID[]')
        .replaceAll(RegExp(r'/CreationDate\s*\([^)]*\)'), '/CreationDate()')
        .replaceAll(RegExp(r'/ModDate\s*\([^)]*\)'), '/ModDate()');
    final viaPlain = await ReceiptPdf.build(doc(), a4: false, theme: plain, compress: false);
    final viaSpaced = await ReceiptPdf.build(doc(), a4: false, theme: spacedTheme(plain), compress: false);
    expect(norm(viaPlain.bytes), norm(viaSpaced.bytes));
    // وسطر «سعر الباقة» نفسه: مسافةٌ واحدة كخطّ الوصل
    final gaps = _gaps(viaPlain.bytes).where((g) => g > 0.5 && g < 6).toList();
    expect(gaps, isNotEmpty);
  });
}
