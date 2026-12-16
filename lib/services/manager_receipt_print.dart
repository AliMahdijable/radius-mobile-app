import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../api/company_route.dart';
import '../api/manager_receipts_api.dart';
import '../api/receipt_settings_api.dart';
import '../core/util/msg_format.dart';
import 'pdf_kit.dart';
import 'print_output.dart';
import 'print_prefs.dart';
import 'receipt_pdf.dart';
import 'receipt_service.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// «وصولات المدراء» المطبوعة (١٦ ديسمبر ٢٠٢٦) — PDF مبنيّ مباشرةً بعناصر `pw` كسند التسوية ([SettlementPrint]) بهويّة المحلّ من
/// إعدادات الوصل (الاسم والشعار والعنوان والهاتف) وورق تفضيل الطباعة (كاشير 80mm أو A4)، وشكل العملة الذي اختاره الوكيل
/// («د.ع»/«دينار عراقي»). صفحةٌ لكلّ وصل: تسديد «ديون أخرى» بأكثر من دين يُطبع مستنداً واحداً. قوالب وصل المشترك لا تُمسّ.
/// المحتوى من الخادم ([ManagerPrintable]) — وصلٌ أُعيد «نسخة». رصيد ايرث لنك المخزَّن رصيد الوكيل نفسه ⇒ لا يُطبع.
class ManagerReceiptPrint {
  ManagerReceiptPrint._();

  static const _titles = <String, String>{
    'deposit_cash': 'وصل إيداع رصيد',
    'deposit_loan': 'وصل إيداع رصيد (آجل)',
    'withdraw': 'وصل سحب رصيد',
    'points': 'وصل إضافة نقاط',
    'sas_pay_debt': 'وصل تسديد دين',
    'el_topup': 'وصل شحن رصيد',
    'el_topup_loan': 'وصل شحن رصيد (آجل)',
    'other_debt': 'وصل دين',
    'other_debt_pay': 'وصل تسديد دين',
  };
  static const _labels = <String, String>{
    'deposit_cash': 'إيداع رصيد نقداً',
    'deposit_loan': 'إيداع رصيد بالآجل',
    'withdraw': 'سحب رصيد',
    'points': 'إضافة نقاط',
    'sas_pay_debt': 'تسديد دين',
    'el_topup': 'شحن رصيد نقداً',
    'el_topup_loan': 'شحن رصيد بالآجل',
    'other_debt': 'دين آخر',
    'other_debt_pay': 'تسديد دين آخر',
  };

  /// عنوان الوصل بلغة التطبيق (نصّ الخادم إن كان نوعاً لا نعرفه).
  static String titleOf(ManagerPrintable p) => _titles[p.kind] != null ? tl(_titles[p.kind]!) : p.title;
  static String labelOf(ManagerPrintable p) => kindLabelOf(p.kind, p.label);

  /// اسم نوع العمليّة بلغة التطبيق (نصّ الخادم [fallback] لنوعٍ لا نعرفه).
  static String kindLabelOf(String kind, String fallback) => _labels[kind] != null ? tl(_labels[kind]!) : fallback;

  static String _num(num v) {
    if (v == v.roundToDouble()) return v.round().toString();
    return v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }

  /// أسطر الوصل (العنوان ⇒ القيمة) — منفصلةٌ عن الشكل فتُختبر وحدها.
  static List<({String k, String v, bool strong})> lines(ManagerPrintable p, {MsgFormat? fmt}) {
    String money(num n) => receiptCurrencyText(ReceiptPdf.money(n), fmt);
    final out = <({String k, String v, bool strong})>[];
    void add(String k, String v, {bool strong = false}) => out.add((k: k, v: v, strong: strong));
    add(tl('المدير'), (p.managerName ?? '').isNotEmpty ? p.managerName! : (p.managerId.isEmpty ? '—' : p.managerId));
    add(tl('العمليّة'), labelOf(p));
    final amountLabel = switch (p.kind) {
      'withdraw' => tl('المبلغ المسحوب'),
      'sas_pay_debt' || 'other_debt_pay' => tl('المبلغ المسدَّد'),
      'other_debt' => tl('مبلغ الدين'),
      'points' => tl('النقاط'),
      _ => tl('المبلغ'),
    };
    add(amountLabel, p.points ? tl('{0} نقطة', [PdfKit.amount(p.amount)]) : money(p.amount), strong: true);
    if (p.payLoan != null) add(tl('طريقة الدفع'), p.payLoan! ? tl('آجل (دين على المدير)') : tl('نقداً'));
    final fee = p.fee;
    if (fee != null) {
      add(fee.percent ? tl('الفائدة {0}٪', [_num(fee.value)]) : tl('الفائدة'),
          '${money(fee.amount)} — ${fee.cash ? tl('استُلمت نقداً') : tl('أُضيفت ديناً')}');
    }
    if (p.kind == 'other_debt_pay') {
      if ((p.debtReason ?? '').isNotEmpty) add(tl('الدين'), p.debtReason!);
      if (p.debtTotal != null) add(tl('أصل الدين'), money(p.debtTotal!));
      if (p.debtRemaining != null) add(tl('المتبقّي بعد التسديد'), money(p.debtRemaining!), strong: true);
    }
    if ((p.note ?? '').isNotEmpty) add(tl('ملاحظة'), p.note!);
    if ((p.by ?? '').isNotEmpty) add(tl('نفّذها'), p.by!);
    return out;
  }

  static String _no(ManagerPrintable p) =>
      p.receiptNo == null ? '' : 'No. ${p.receiptNo.toString().padLeft(5, '0')}${p.copy ? ' ${tl('(نسخة)')}' : ''}';

  /// يطبع وصولاً جاهزة (مستندٌ واحد، صفحةٌ لكلّ وصل) على طابعة الوصولات أو النظام أو صورةً للمشاركة بالهاتف.
  static Future<PrintResult> printAll(List<ManagerPrintable> list) async {
    if (list.isEmpty) return const PrintResult.failed('empty');
    try {
      final look = await CompanyRoute.pin(null, ReceiptSettingsApi.fetch) ?? const ReceiptSettings();
      final id = await ReceiptService.identityFor(null);
      final shop = (look.shopName ?? '').trim().isNotEmpty ? look.shopName!.trim() : id.shop;
      final format = PrintPrefs.pageFormat;
      Future<pw.Document> build(PdfPageFormat f, {PdfPageFormat? paper}) => _build(list, f, look: look, shop: shop, paper: paper);
      return PrintOutput.sendOrShare(
        await PrintDoc.of(
          await build(format),
          name: 'Manager-Receipt-${list.first.receiptNo ?? list.first.id}',
          requested: format,
          // ويندوز: يُعاد رسمه على ورق الطابعة كالوصل ([PrintOutput.bytesFor]).
          refit: (paper) async => (await build(format, paper: paper)).save(),
          // طابعة الوصولات بالهاتف: لفّةً على ورقها — ولو كان اختيار الطباعة A4.
          roll: (paper) async => (await build(PdfPageFormat.roll80, paper: paper)).save(),
        ),
        title: list.length == 1 ? titleOf(list.first) : tl('وصولات المدراء'),
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[ManagerReceiptPrint] failed: $e');
      return PrintResult.failed('$e');
    }
  }

  /// وصلٌ لكلّ عمليّة (القائم «نسخة») ثمّ طباعتها معاً. [error] ما قاله الخادم عمّا تعذّر إصداره (والباقي يُطبع)؛
  /// [result] null حين لم يصدر شيء.
  static Future<({PrintResult? result, String? error})> printRefs(List<ManagerReceiptRef> refs) async {
    final got = <ManagerPrintable>[];
    String? why;
    for (final r in refs.toSet()) {
      final rep = await ManagerReceiptsApi.issue(r);
      final rc = rep.receipt;
      if (rc != null) {
        got.add(rc);
      } else {
        why ??= rep.message;
      }
    }
    if (got.isEmpty) return (result: null, error: why ?? tl('تعذّر إصدار الوصل الآن — اطبعه لاحقاً من «أرشيف الوصولات»'));
    final res = await printAll(got);
    return (result: res, error: got.length < refs.toSet().length ? why : null);
  }

  /// المستند نفسه بلا طباعة — للاختبار وصور التصميم.
  @visibleForTesting
  static Future<pw.Document> buildForTest(List<ManagerPrintable> list, PdfPageFormat format,
          {ReceiptSettings look = const ReceiptSettings(), String shop = 'MyServices', DateTime? printedAt}) =>
      _build(list, format, look: look, shop: shop, printedAt: printedAt);

  static Future<pw.Document> _build(
    List<ManagerPrintable> list,
    PdfPageFormat format, {
    required ReceiptSettings look,
    required String shop,
    PdfPageFormat? paper,
    DateTime? printedAt,
  }) async {
    final doc = pw.Document(theme: await PdfFonts.theme());
    final pos = format.width <= PdfPageFormat.roll80.width + 5;
    final at = printedAt ?? DateTime.now();
    // الكاشير: ٤٫٥ ملم جانباً — حواشي الطابعة الحراريّة لا تُطبع.
    final own = pos ? const pw.EdgeInsets.symmetric(horizontal: 12.75, vertical: 12) : const pw.EdgeInsets.fromLTRB(40, 34, 40, 28);
    for (final p in list) {
      doc.addPage(
        pw.Page(
          pageFormat: paper == null ? format : PdfPageFormat(paper.width, pos ? double.infinity : paper.height),
          margin: paper == null
              ? own
              : pw.EdgeInsets.fromLTRB(
                  math.max(own.left, paper.marginLeft),
                  math.max(own.top, paper.marginTop),
                  math.max(own.right, paper.marginRight),
                  math.max(own.bottom, paper.marginBottom),
                ),
          textDirection: pw.TextDirection.rtl,
          build: (context) => _receipt(p, look: look, shop: shop, pos: pos, at: at),
        ),
      );
    }
    return doc;
  }

  static pw.Widget _receipt(ManagerPrintable p, {required ReceiptSettings look, required String shop, required bool pos, required DateTime at}) {
    final ink = pos ? PdfColors.black : PdfKit.ink;
    final muted = pos ? PdfColors.black : PdfKit.muted;
    final base = pos ? 9.5 : 11.0;
    pw.TextStyle t({double? sz, bool bold = false, PdfColor? color}) => PdfKit.st(size: sz ?? base, bold: bold, color: color ?? ink);
    final info = [look.shopAddress, look.shopPhone].whereType<String>().map((s) => s.trim()).where((s) => s.isNotEmpty).join(' · ');
    final rows = lines(p, fmt: look.msgFormat);
    pw.Widget rule({bool dashed = true}) => pw.Padding(
          padding: pw.EdgeInsets.symmetric(vertical: pos ? 3 : 6),
          child: pw.Container(
            height: 0.8,
            decoration: pw.BoxDecoration(
              border: pw.Border(top: pw.BorderSide(color: pos ? PdfColors.black : PdfKit.rule, width: 0.8, style: dashed ? pw.BorderStyle.dashed : pw.BorderStyle.solid)),
            ),
          ),
        );
    pw.Widget line(({String k, String v, bool strong}) l, int i) => pw.Container(
          padding: pw.EdgeInsets.symmetric(vertical: pos ? 2.5 : 5, horizontal: pos ? 0 : 8),
          decoration: pos
              ? const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey600, width: 0.4, style: pw.BorderStyle.dotted)))
              : pw.BoxDecoration(color: i.isOdd ? PdfKit.tintLight : null),
          child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Expanded(child: PdfKit.text(l.k, t(color: muted))),
            pw.SizedBox(width: 8),
            pw.Flexible(child: PdfKit.text(l.v, t(sz: l.strong ? base + 2 : base, bold: true, color: l.strong && !pos ? PdfKit.green : ink), align: pw.TextAlign.left)),
          ]),
        );
    final body = pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        if (look.logo != null && look.showLogo)
          pw.Center(child: pw.Image(pw.MemoryImage(look.logo!), height: pos ? 42 : 56, fit: pw.BoxFit.contain)),
        if (shop.trim().isNotEmpty) PdfKit.text(shop.trim(), t(sz: pos ? 12.5 : 16, bold: true), align: pw.TextAlign.center),
        if (info.isNotEmpty) PdfKit.text(info, t(sz: pos ? 8.5 : 9.5, color: muted), align: pw.TextAlign.center),
        rule(),
        PdfKit.rtl(titleOf(p), t(sz: pos ? 13 : 17, bold: true), align: pw.TextAlign.center),
        rule(),
        pw.Row(children: [
          if (p.receiptNo != null) pw.Text(_no(p).replaceAll(' ${tl('(نسخة)')}', ''), style: t(bold: true), textDirection: pw.TextDirection.ltr),
          if (p.copy) ...[pw.SizedBox(width: 4), PdfKit.rtl(tl('(نسخة)'), t(bold: true))],
          pw.Spacer(),
          if (p.operationAt != null) pw.Text(PdfKit.stamp(p.operationAt!), style: t(color: muted), textDirection: pw.TextDirection.ltr),
        ]),
        pw.SizedBox(height: pos ? 3 : 6),
        if (pos)
          ...[for (var i = 0; i < rows.length; i++) line(rows[i], i)]
        else
          pw.Container(
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfKit.rule, width: 0.7),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
            ),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [for (var i = 0; i < rows.length; i++) line(rows[i], i)]),
          ),
        if (p.copy) ...[
          pw.SizedBox(height: pos ? 4 : 8),
          PdfKit.rtl(tl('نسخة — أُعيدت طباعته'), t(bold: true, color: pos ? PdfColors.black : PdfKit.amber), align: pw.TextAlign.center),
        ],
        pw.SizedBox(height: pos ? 14 : 28),
        pw.Row(children: [
          pw.Expanded(child: _signature(tl('المستلِم'), t(bold: true), pos)),
          pw.SizedBox(width: pos ? 12 : 40),
          pw.Expanded(child: _signature(tl('المسلِّم'), t(bold: true), pos)),
        ]),
        rule(dashed: pos),
        pw.Row(children: [
          if ((p.printedBy ?? '').isNotEmpty) PdfKit.text(tl('أصدره {0}', [p.printedBy]), t(sz: pos ? 8 : 9, color: muted)),
          pw.Spacer(),
          PdfKit.text(tl('طبع {0}', [PdfKit.stamp(at)]), t(sz: pos ? 8 : 9, color: muted)),
        ]),
      ],
    );
    return pos ? body : pw.Center(child: pw.ConstrainedBox(constraints: const pw.BoxConstraints(maxWidth: 380), child: body));
  }

  static pw.Widget _signature(String label, pw.TextStyle style, bool pos) => pw.Column(children: [
        PdfKit.rtl(label, style, align: pw.TextAlign.center),
        pw.SizedBox(height: pos ? 18 : 26),
        pw.Container(height: 0.8, color: pos ? PdfColors.black : PdfKit.ink),
      ]);
}
