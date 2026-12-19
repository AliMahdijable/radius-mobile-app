import 'package:barcode/barcode.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'print_output.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

// ══════════════════════════════════════════════════════════════════════
// «ملصق المادّة» في المبيعات (١٩ ديسمبر — المالك: «توليد باركود وطباعته»): ملصقٌ بالاسم والسعر والباركود (Code128 — يقرؤه
// القارئ) أو QR (للموبايل)، على ورق طابعة الوصولات (٥٨/٨٠ مم)، أو A4 (٢٤ في الورقة)، أو طابعة ملصقات (٥٠×٣٠ مم لكلّ ملصق). نسخة
// الويب lib/print-label.ts — المقاسات نفسها. يُطبع بمسار الوصولات نفسه ([PrintOutput.sendOrShare]: طابعة الوصولات، أو الطباعة، أو صورة).
// ══════════════════════════════════════════════════════════════════════

enum LabelPaper { receipt58, receipt80, a4, label50x30 }

enum LabelCode { barcode, qr }

const kMaxLabelCopies = 500;

class LabelPrint {
  LabelPrint._();

  // مقاسات الطباعة بالنقطة (لا سلّم الواجهة — كالوصل receipt_pdf.dart): ملصقٌ ٣٠ مم يتّسع لها.
  static const double _nameSize = 9;
  static const double _shopSize = 6.5;
  static const double _priceSize = 11;
  static const double _codeSize = 7;

  static String titleOf(LabelPaper p) => switch (p) {
        LabelPaper.receipt58 => tl('طابعة الوصولات 58 مم'),
        LabelPaper.receipt80 => tl('طابعة الوصولات 80 مم'),
        LabelPaper.a4 => tl('ورقة A4'),
        LabelPaper.label50x30 => tl('طابعة ملصقات'),
      };

  static String subOf(LabelPaper p) => switch (p) {
        LabelPaper.receipt58 || LabelPaper.receipt80 => tl('الطابعة نفسها التي تطبع الوصل'),
        LabelPaper.a4 => tl('24 ملصقاً في الورقة — أيّ طابعةٍ عادية'),
        LabelPaper.label50x30 => tl('ملصقاتٌ لاصقة 50 × 30 مم'),
      };

  /// الباركود لما يقرؤه القارئ حرفاً كما هو (ASCII المطبوع وحده — كالويب isCode128B)، وإلّا QR: الحزمة تقبل العربيّة ببايتاتها
  /// فيخرج القارئ رموزاً لا الكود.
  static bool barcodeable(String code) => code.isNotEmpty && code.codeUnits.every((u) => u >= 0x20 && u <= 0x7e);

  static LabelCode kindOf(String code, LabelCode want) =>
      want == LabelCode.barcode && !barcodeable(code) ? LabelCode.qr : want;

  /// «اطبع 3 ملصقات» بالعدد وتمييزه.
  static String printLabel(int n) {
    if (n == 1) return tl('اطبع ملصقاً واحداً');
    if (n == 2) return tl('اطبع ملصقين');
    if (n >= 3 && n <= 10) return tl('اطبع {0} ملصقات', [n]);
    return tl('اطبع {0} ملصقاً', [n]);
  }

  static PdfPageFormat _pageOf(LabelPaper p) => switch (p) {
        LabelPaper.receipt58 => const PdfPageFormat(58 * PdfPageFormat.mm, double.infinity, marginAll: 2 * PdfPageFormat.mm),
        LabelPaper.receipt80 => const PdfPageFormat(80 * PdfPageFormat.mm, double.infinity, marginAll: 2 * PdfPageFormat.mm),
        LabelPaper.a4 => PdfPageFormat.a4.copyWith(
            marginLeft: 8 * PdfPageFormat.mm,
            marginRight: 8 * PdfPageFormat.mm,
            marginTop: 8 * PdfPageFormat.mm,
            marginBottom: 8 * PdfPageFormat.mm),
        LabelPaper.label50x30 => const PdfPageFormat(50 * PdfPageFormat.mm, 30 * PdfPageFormat.mm),
      };

  static ({double w, double h}) _sizeOf(LabelPaper p) => switch (p) {
        LabelPaper.receipt58 => (w: 54 * PdfPageFormat.mm, h: 30 * PdfPageFormat.mm),
        LabelPaper.receipt80 => (w: 76 * PdfPageFormat.mm, h: 34 * PdfPageFormat.mm),
        LabelPaper.a4 => (w: 62 * PdfPageFormat.mm, h: 33 * PdfPageFormat.mm),
        LabelPaper.label50x30 => (w: 50 * PdfPageFormat.mm, h: 30 * PdfPageFormat.mm),
      };

  static pw.Widget _label({
    required String name,
    required String code,
    num? price,
    String? shop,
    required LabelCode kind,
    required LabelPaper paper,
    required String Function(num) money,
  }) {
    final s = _sizeOf(paper);
    return pw.Container(
      width: s.w,
      height: s.h,
      padding: const pw.EdgeInsets.symmetric(horizontal: 2 * PdfPageFormat.mm, vertical: 1.5 * PdfPageFormat.mm),
      decoration: paper == LabelPaper.a4
          ? pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey400, width: 0.4))
          : null,
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: pw.Text(name,
                    maxLines: 2,
                    style: pw.TextStyle(fontSize: _nameSize, fontWeight: pw.FontWeight.bold),
                    textDirection: pw.TextDirection.rtl),
              ),
              if (shop != null && shop.isNotEmpty) ...[
                pw.SizedBox(width: 1.5 * PdfPageFormat.mm),
                pw.Text(shop, style: const pw.TextStyle(fontSize: _shopSize, color: PdfColors.grey700)),
              ],
            ],
          ),
          if (price != null)
            pw.Text(money(price),
                style: pw.TextStyle(fontSize: _priceSize, fontWeight: pw.FontWeight.bold), textDirection: pw.TextDirection.ltr),
          pw.Expanded(
            child: pw.Center(
              child: pw.BarcodeWidget(
                barcode: kind == LabelCode.qr ? Barcode.qrCode() : Barcode.code128(),
                data: code,
                drawText: false,
                width: kind == LabelCode.qr ? null : s.w - 4 * PdfPageFormat.mm,
              ),
            ),
          ),
          pw.Text(code,
              textAlign: pw.TextAlign.center,
              textDirection: pw.TextDirection.ltr,
              style: const pw.TextStyle(fontSize: _codeSize, letterSpacing: 0.6)),
        ],
      ),
    );
  }

  /// المستند كاملاً (يُختبر بلا طباعة): [copies] نسخةً من كلّ مادّة (١..[kMaxLabelCopies]).
  static Future<pw.Document> build({
    required List<({String name, String code, num? price})> items,
    required int copies,
    required LabelPaper paper,
    required LabelCode code,
    required bool showPrice,
    String? shop,
    required String Function(num) money,
    pw.ThemeData? theme,
  }) async {
    final n = copies.clamp(1, kMaxLabelCopies);
    final th = theme ?? await PdfFonts.theme();
    final doc = pw.Document(theme: th);
    final labels = <pw.Widget>[
      for (final it in items)
        for (var i = 0; i < n; i++)
          _label(
            name: it.name,
            code: it.code,
            price: showPrice ? it.price : null,
            shop: shop,
            kind: kindOf(it.code, code),
            paper: paper,
            money: money,
          ),
    ];
    final page = _pageOf(paper);
    switch (paper) {
      case LabelPaper.label50x30:
        for (final l in labels) {
          doc.addPage(pw.Page(pageFormat: page, textDirection: pw.TextDirection.rtl, build: (_) => l));
        }
      case LabelPaper.a4:
        doc.addPage(pw.MultiPage(
          pageFormat: page,
          textDirection: pw.TextDirection.rtl,
          build: (_) => [
            pw.Wrap(spacing: 2 * PdfPageFormat.mm, runSpacing: 2 * PdfPageFormat.mm, children: labels),
          ],
        ));
      case LabelPaper.receipt58:
      case LabelPaper.receipt80:
        doc.addPage(pw.Page(
          pageFormat: page,
          textDirection: pw.TextDirection.rtl,
          build: (_) => pw.Column(
            children: [
              for (final l in labels) ...[l, pw.SizedBox(height: 2 * PdfPageFormat.mm)],
            ],
          ),
        ));
    }
    return doc;
  }

  static Future<PrintResult> print({
    required List<({String name, String code, num? price})> items,
    required int copies,
    required LabelPaper paper,
    required LabelCode code,
    required bool showPrice,
    String? shop,
    required String Function(num) money,
  }) async {
    try {
      final doc = await build(
          items: items, copies: copies, paper: paper, code: code, showPrice: showPrice, shop: shop, money: money);
      final pd = await PrintDoc.of(doc, name: 'labels.pdf', requested: _pageOf(paper));
      return PrintOutput.sendOrShare(pd, title: tl('ملصقات'), allowDirect: paper != LabelPaper.a4);
    } catch (e) {
      if (kDebugMode) debugPrint('[LabelPrint] failed: $e');
      return PrintResult.failed('$e');
    }
  }
}
