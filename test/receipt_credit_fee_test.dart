import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:rad_mysvcs/api/receipt_settings_api.dart';
import 'package:rad_mysvcs/api/receipts_archive_api.dart';
import 'package:rad_mysvcs/services/print_output.dart';
import 'package:rad_mysvcs/services/receipt_grid.dart';
import 'package:rad_mysvcs/services/receipt_layout.dart';
import 'package:rad_mysvcs/services/receipt_pdf.dart';
import 'package:rad_mysvcs/services/receipt_pdf_v2.dart';

/// «زيادة الآجل» على الوصل (٩ ديسمبر — بند العقد 35 في ملفّ التثبيت المشترك؛ المحلِّل نفسه تفحصه حالات c41–c49 في receipt_layout_test):
///   ١. الأرشيف (credit_fee) وReceiptDoc ⇒ المحلِّل (creditFee).
///   ٢. وصل v1: «زيادة الآجل» تحت «المبلغ» في وصل التفعيل — وبلا زيادةٍ الوصل كما كان، والتسديد والتمديد لا يطبعانها.
///   ٣. الشبكة (v4): صفّ «زيادة الآجل» بعد المبلغ المستلم وتفقيطه بنمط خانته — والتسديد يبقى بخصمه وحده.
///   ٤. الرسم: صفٌّ زائد بالزيادة وحدها (الطول يزيد، وبلا زيادةٍ لا يتغيّر).
ReceiptDoc _act({num? fee = 5000, num amount = 51000, num? nb = -31000, Map<String, dynamic>? design, ReceiptKind kind = ReceiptKind.activation,
        ReceiptPay? pay = ReceiptPay.partial, num? partial = 20000, num? discount}) =>
    ReceiptDoc(
      kind: kind,
      issuedAt: DateTime.utc(2026, 12, 9, 8, 30),
      look: ReceiptSettings.fromJson({'shop_name': 'مكتب النور', 'shop_address': 'النجف', 'design': design ?? <String, dynamic>{}}),
      receiptNo: 51,
      shopName: 'مكتب النور',
      subscriberName: 'علي حسن',
      username: 'ali1',
      phone: '07701000001',
      packageName: 'Plus 50M',
      packagePrice: 46000,
      expiration: '2027-01-09 10:05:00',
      pay: kind == ReceiptKind.payment ? null : pay,
      amount: amount,
      partialAmount: partial,
      newBalance: nb,
      discount: discount,
      creditFee: fee,
    );

Map<String, dynamic> _cell(String v, {String? label, String? pos, Map<String, dynamic>? style, Map<String, dynamic>? labelStyle}) => {
      'type': 'field',
      'var': v,
      if (label != null) 'label': label,
      if (pos != null) 'label_pos': pos,
      if (style != null) 'style': style,
      if (labelStyle != null) 'label_style': labelStyle,
    };

/// قالب «الشبكة» الجاهز (starterGrid في الموقع) بصفوفه الماليّة — وحشوٌ يتجاوز أقصر ورقٍ للكاشير فيظهر فرق الطول.
Map<String, dynamic> _starter({bool filler = false}) => {
      'layout': {
        'v': 4,
        'grid': {
          'rows': [
            if (filler)
              for (var i = 0; i < 14; i++)
                {
                  'id': 'f$i',
                  'cells': [
                    {'type': 'text', 'text': 'سطر $i', 'style': {'pt': 20}},
                  ],
                },
            {'id': 'r3', 'cells': [_cell('subscriber_name', label: 'اسم المشترك')]},
            {
              'id': 'r4',
              'only': ['activation', 'extension', 'payment'],
              'cells': [
                _cell('paid_amount', label: 'تم استلام مبلغ قدره', style: {'box': 'dotted', 'pt': 12, 'weight': '800'}),
              ],
            },
            {
              'id': 'r5',
              'only': ['activation', 'extension', 'payment'],
              'cells': [
                _cell('amount_words', pos: 'none', style: {'box': 'dotted', 'pt': 10}),
              ],
            },
            {
              'id': 'r6',
              'only': ['activation', 'extension', 'payment'],
              'cells': [
                _cell('total_amount', label: 'من أصل', style: {'box': 'dotted', 'pt': 10}, labelStyle: {'pt': 9}),
                _cell('remaining_amount', label: 'المتبقّي', style: {'box': 'dotted', 'pt': 10}, labelStyle: {'pt': 9}),
              ],
            },
          ],
        },
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late pw.ThemeData theme;
  setUpAll(() {
    ByteData font(String w) => ByteData.sublistView(File('assets/fonts/IBMPlexSansArabic-$w.ttf').readAsBytesSync());
    theme = pw.ThemeData.withFont(base: pw.Font.ttf(font('400')), bold: pw.Font.ttf(font('700')));
  });
  Future<PrintDoc> build(ReceiptDoc d) => ReceiptPdf.build(d, a4: false, theme: theme, compress: false);
  String norm(PrintDoc p) => latin1
      .decode(p.bytes)
      .replaceAll(RegExp(r'/ID\s*\[[^\]]*\]'), '/ID[]')
      .replaceAll(RegExp(r'/CreationDate\s*\([^)]*\)'), '/CreationDate()')
      .replaceAll(RegExp(r'/ModDate\s*\([^)]*\)'), '/ModDate()');

  group('١. الأرشيف والمحلِّل', () {
    test('الوصل المؤرشف: credit_fee الموجب، وغيره null (خادمٌ أقدم بلا الحقل كذلك)', () {
      Map<String, dynamic> j(Object? f) => {
            'id': 8, 'receipt_no': 51, 'type': 'activate', 'kind': 'activation', 'issued_at': 1765260000000, 'printed_at': 1765260000000,
            'subscriber': {'username': 'ali1', 'name': 'علي حسن'}, 'package': {'name': 'Plus 50M', 'price': 46000},
            'amount': 51000, 'new_balance': -51000, 'issuer': {'name': null}, if (f != '-') 'credit_fee': f,
          };
      expect(ArchivedReceipt.fromJson(j(5000))!.creditFee, 5000);
      for (final f in ['-', null, 0, -1, 'x']) {
        expect(ArchivedReceipt.fromJson(j(f))!.creditFee, isNull, reason: '$f');
      }
    });

    test('ReceiptDoc ⇒ المحلِّل: creditFee يصل receiptInputOf كما هو', () {
      expect(receiptInputOf(_act(), hasLogo: false).creditFee, 5000);
      expect(receiptInputOf(_act(fee: null), hasLogo: false).creditFee, isNull);
    });

    test('ثوابت الصفّ = CREDIT_FEE_ROW في ملفّ التثبيت، وليس حقلاً في المصمّم', () {
      expect(receiptCreditFeeRowId, 'credit_fee');
      expect(receiptCreditFeeKinds, ['activation']);
      expect(receiptAllFieldIds.contains('credit_fee'), isFalse);
    });
  });

  group('٢. وصل v1 (تصميمٌ بلا layout)', () {
    test('«زيادة الآجل» تحت «المبلغ» وقبل «المدفوع نقداً» والدين', () {
      expect(_act().transactionRows.map((r) => (r.$1, r.$2)), [
        ('طريقة الدفع', 'نقدي جزئي'),
        ('المبلغ', '51,000 د.ع'),
        ('زيادة الآجل', '5,000 د.ع'),
        ('المدفوع نقداً', '20,000 د.ع'),
        ('الدين المتبقّي', '31,000 د.ع'),
      ]);
      expect(_act(pay: ReceiptPay.credit, partial: null, nb: -51000).transactionRows.map((r) => r.$1),
          ['طريقة الدفع', 'المبلغ', 'زيادة الآجل', 'الدين المتبقّي']);
    });

    test('بلا زيادةٍ (غائبة أو صفر) الصفوف كما كانت، والتسديد والتمديد لا يطبعانها', () {
      for (final f in [null, 0]) {
        expect(_act(fee: f).transactionRows.map((r) => r.$1), ['طريقة الدفع', 'المبلغ', 'المدفوع نقداً', 'الدين المتبقّي'], reason: '$f');
      }
      expect(_act(kind: ReceiptKind.extension, pay: ReceiptPay.credit, partial: null).transactionRows.map((r) => r.$1),
          ['طريقة الدفع', 'المبلغ', 'الدين المتبقّي']);
      expect(_act(kind: ReceiptKind.payment, amount: 50000, nb: 0).transactionRows.map((r) => r.$1), ['المبلغ المسدَّد', 'الرصيد']);
    });
  });

  group('٣. الشبكة (v4)', () {
    ReceiptInput input({num? fee = 5000, String kind = 'activation', num? discount}) => ReceiptInput(
        kind: kind, issuedText: '2026-12-09 11:30', receiptId: 'No. 00051', receiptNoText: '00051', amount: 51000, newBalance: -31000,
        paymentType: 'partial-cash', partialAmount: 20000, creditFee: fee, discount: discount);

    test('صفّ «زيادة الآجل» بعد المبلغ المستلم وتفقيطه، بنمط خانة المبلغ وعملة الوصل', () {
      final l = GridLayout.from(_starter()['layout'])!;
      final rows = gridRowsFor(l, input(), gridVars(input()), 'د.ع');
      expect([for (final x in rows) x.row.cells.first.varId], ['subscriber_name', 'paid_amount', 'amount_words', 'paid_amount', 'total_amount']);
      final fee = rows[3];
      expect((fee.row.cells.single.label, fee.row.cells.single.labelPos), ('زيادة الآجل', 'start'));
      expect((fee.row.cells.single.style?.pt, fee.row.cells.single.style?.weight), (12, '800'));
      expect(fee.vars['paid_amount'], '5,000 د.ع');
      expect(rows[1].vars['paid_amount'], '20,000 د.ع', reason: 'المستلم نفسه لم يتغيّر');
    });

    test('لا صفّ: بلا زيادة، أو للتمديد؛ والتسديد يبقى بخصمه وحده', () {
      final l = GridLayout.from(_starter()['layout'])!;
      expect(gridRowsFor(l, input(fee: null), gridVars(input()), 'د.ع').length, 4);
      expect(gridRowsFor(l, input(fee: 0), gridVars(input()), 'د.ع').length, 4);
      expect(gridRowsFor(l, input(kind: 'extension'), gridVars(input()), 'د.ع').length, 4);
      final pay = gridRowsFor(l, input(kind: 'payment', discount: 10000), gridVars(input(kind: 'payment')), 'د.ع');
      expect(pay.length, 5);
      expect(pay[3].row.cells.single.label, 'الخصم');
    });
  });

  group('٤. الرسم: صفٌّ زائد بالزيادة وحدها', () {
    test('v1 وv3 والشبكة: الوصل بزيادةٍ أطول، وبلا زيادةٍ (غائبة/صفر) بالطول نفسه حرفاً', () async {
      final designs = <String, Map<String, dynamic>?>{
        'v1': null,
        'v3': {
          'layout': {'v': 3},
        },
        'grid': _starter(filler: true),
      };
      for (final e in designs.entries) {
        final none = await build(_act(fee: null, design: e.value));
        final zero = await build(_act(fee: 0, design: e.value));
        final withF = await build(_act(design: e.value));
        expect(norm(zero), norm(none), reason: '${e.key}: الصفر = الغياب');
        expect(withF.format.height, greaterThan(none.format.height), reason: '${e.key}: صفّ «زيادة الآجل»');
      }
    });

    test('التمديد والتسديد لا يتأثّران بزيادةٍ وصلتهما خطأً', () async {
      for (final k in [ReceiptKind.extension, ReceiptKind.payment]) {
        final a = await build(_act(kind: k, fee: null, pay: ReceiptPay.credit, partial: null));
        final b = await build(_act(kind: k, fee: 5000, pay: ReceiptPay.credit, partial: null));
        expect(norm(b), norm(a), reason: '$k');
      }
    });
  });
}
