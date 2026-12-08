import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:rad_mysvcs/api/receipt_facts.dart';
import 'package:rad_mysvcs/api/receipt_settings_api.dart';
import 'package:rad_mysvcs/api/receipts_archive_api.dart';
import 'package:rad_mysvcs/services/print_output.dart';
import 'package:rad_mysvcs/services/receipt_grid.dart';
import 'package:rad_mysvcs/services/receipt_layout.dart';
import 'package:rad_mysvcs/services/receipt_pdf.dart';
import 'package:rad_mysvcs/services/receipt_pdf_v2.dart';

/// «تسديد بخصم» على الوصل (٨ ديسمبر — المالك: «والوصل كذلك هم يظهر بهاي العملية»؛ بندا العقد 33/34 في ملفّ التثبيت المشترك،
/// والمحلِّل نفسه تفحصه حالات c31–c40 في receipt_layout_test):
///   ١. الخصم من ردّ الخادم (`data.discount`) إلى الوصل، وإلى حمولة الأرشيف، ومن الوصل المؤرشف.
///   ٢. وصل v1: «الخصم» تحت «المبلغ المسدَّد» — وبلا خصمٍ الوصل كما كان.
///   ٣. الشبكة (v4): «من أصل» = الدين قبل التسديد، وصفّ «الخصم» بعد المبلغ المستلم وتفقيطه بنمط خانته.
///   ٤. الرسم: كلّ طريقٍ يطبع صفّاً زائداً بالخصم وحده (الطول يزيد، وبلا خصمٍ لا يتغيّر).
ReceiptDoc _pay({num? discount = 10000, num amount = 50000, num? nb = 0, Map<String, dynamic>? design, ReceiptKind kind = ReceiptKind.payment}) =>
    ReceiptDoc(
      kind: kind,
      issuedAt: DateTime.utc(2026, 12, 8, 8, 30),
      look: ReceiptSettings.fromJson({'shop_name': 'مكتب النور', 'shop_address': 'النجف', 'design': design ?? <String, dynamic>{}}),
      receiptNo: 41,
      shopName: 'مكتب النور',
      subscriberName: 'علي حسن',
      username: 'ali1',
      phone: '07701000001',
      packageName: 'Plus 50M',
      packagePrice: 35000,
      expiration: '2026-12-01 10:05:00',
      pay: kind == ReceiptKind.payment ? null : ReceiptPay.cash,
      amount: amount,
      newBalance: nb,
      discount: discount,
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
  // PDF بلا ضغط، والمعرّف (/ID) والتاريخ مطبَّعان (كـreceipt_fingerprint_test) — فالمقارنة بالمحتوى وحده
  String norm(PrintDoc p) => latin1
      .decode(p.bytes)
      .replaceAll(RegExp(r'/ID\s*\[[^\]]*\]'), '/ID[]')
      .replaceAll(RegExp(r'/CreationDate\s*\([^)]*\)'), '/CreationDate()')
      .replaceAll(RegExp(r'/ModDate\s*\([^)]*\)'), '/ModDate()');

  group('١. من ردّ الخادم إلى الوصل والأرشيف', () {
    test('ReceiptFacts: الخصم من data.discount — الموجب وحده، وغيابه/صفره/نصّه ⇒ null', () {
      final f = ReceiptFacts.parse({
        'success': true,
        'data': {'amount_paid': 50000, 'new_balance': 0, 'discount': 10000, 'debt_before': 60000},
      })!;
      expect((f.amountPaid, f.newBalance, f.discount), (50000, 0, 10000));
      for (final d in [null, 0, -5, 'x']) {
        final g = ReceiptFacts.parse({
          'data': {'amount_paid': 50000, 'new_balance': 0, 'discount': d},
        })!;
        expect(g.discount, isNull, reason: '$d');
      }
      expect(ReceiptFacts.parse({'data': {'discount': 10000}}), isNull, reason: 'الخصم وحده لا يكفي ردّاً لعمليّة');
    });

    test('الوصل المؤرشف: discount الموجب لوصل التسديد، وغيره null (خادمٌ أقدم بلا الحقل كذلك)', () {
      Map<String, dynamic> j(Object? d) => {
            'id': 7, 'receipt_no': 41, 'type': 'pay_debt', 'kind': 'payment', 'issued_at': 1765180000000, 'printed_at': 1765180000000,
            'subscriber': {'username': 'ali1', 'name': 'علي حسن'}, 'package': {'name': null, 'price': null},
            'amount': 50000, 'new_balance': 0, 'issuer': {'name': null}, if (d != '-') 'discount': d,
          };
      expect(ArchivedReceipt.fromJson(j(10000))!.discount, 10000);
      for (final d in ['-', null, 0, -1, 'x']) {
        expect(ArchivedReceipt.fromJson(j(d))!.discount, isNull, reason: '$d');
      }
    });

    test('ReceiptDoc ⇒ المحلِّل: discount يصل receiptInputOf كما هو', () {
      expect(receiptInputOf(_pay(), hasLogo: false).discount, 10000);
      expect(receiptInputOf(_pay(discount: null), hasLogo: false).discount, isNull);
    });
  });

  group('٢. وصل v1 (تصميمٌ بلا layout)', () {
    test('«الخصم» تحت «المبلغ المسدَّد» وقبل الرصيد', () {
      expect(_pay().transactionRows.map((r) => (r.$1, r.$2)), [
        ('المبلغ المسدَّد', '50,000 د.ع'),
        ('الخصم', '10,000 د.ع'),
        ('الرصيد', '0 د.ع'),
      ]);
      expect(_pay(amount: 20000, discount: 5000, nb: -15000).transactionRows.map((r) => r.$1), ['المبلغ المسدَّد', 'الخصم', 'الدين المتبقّي']);
    });

    test('بلا خصمٍ (غائب أو صفر) الصفوف كما كانت، وغير التسديد لا يطبعه', () {
      for (final d in [null, 0]) {
        expect(_pay(discount: d).transactionRows.map((r) => r.$1), ['المبلغ المسدَّد', 'الرصيد'], reason: '$d');
      }
      expect(_pay(kind: ReceiptKind.activation, amount: 35000).transactionRows.map((r) => r.$1), ['طريقة الدفع', 'المبلغ', 'الرصيد']);
    });
  });

  group('٣. الشبكة (v4)', () {
    ReceiptInput input({num? discount = 10000, String kind = 'payment', num nb = 0}) => ReceiptInput(
        kind: kind, issuedText: '2026-12-08 11:30', receiptId: 'No. 00041', receiptNoText: '00041', amount: 50000, newBalance: nb, discount: discount);

    test('«من أصل» = الدين قبل التسديد (المستلم + الخصم + المتبقّي)، وبلا خصمٍ كما كان', () {
      final v = gridVars(input());
      expect((v['paid_amount'], v['total_amount'], v['remaining_amount']), ('50,000 د.ع', '60,000 د.ع', '0 د.ع'));
      final p = gridVars(input(discount: null, nb: -10000));
      expect((p['total_amount'], p['remaining_amount']), ('60,000 د.ع', '10,000 د.ع'));
      final z = gridVars(input(discount: 0, nb: -10000));
      expect((z['total_amount'], z['remaining_amount']), ('60,000 د.ع', '10,000 د.ع'));
    });

    test('صفّ «الخصم» بعد المبلغ المستلم وتفقيطه، بنمط خانة المبلغ وعملة الوصل', () {
      final l = GridLayout.from(_starter()['layout'])!;
      final rows = gridRowsFor(l, input(), gridVars(input()), 'د.ع');
      final cells = [for (final x in rows) x.row.cells.first.varId];
      expect(cells, ['subscriber_name', 'paid_amount', 'amount_words', 'paid_amount', 'total_amount']);
      final disc = rows[3];
      expect((disc.row.cells.single.label, disc.row.cells.single.labelPos), ('الخصم', 'start'));
      expect((disc.row.cells.single.style?.pt, disc.row.cells.single.style?.weight, disc.row.cells.single.style?.box), (12, '800', 'dotted'));
      expect(disc.vars['paid_amount'], '10,000 د.ع');
      expect(rows[1].vars['paid_amount'], '50,000 د.ع', reason: 'المستلم نفسه لم يتغيّر');
      // عملة الوصل، وعنوانٌ فوق القيمة يبقى فوقها
      final top = GridLayout.from({
        'v': 4,
        'grid': {
          'rows': [
            {'id': 'r1', 'cells': [_cell('amount', pos: 'top', style: {'pt': 14}, labelStyle: {'pt': 9})]},
          ],
        },
      })!;
      final t = gridRowsFor(top, input(), gridVars(input(), 'IQD'), 'IQD').last;
      expect((t.row.cells.single.labelPos, t.row.cells.single.style?.pt, t.row.cells.single.labelStyle?.pt, t.vars['paid_amount']),
          ('top', 14, 9, '10,000 IQD'));
    });

    test('لا صفّ: بلا خصم، أو لغير التسديد، أو تصميمٌ بلا خانة مبلغ', () {
      final l = GridLayout.from(_starter()['layout'])!;
      expect(gridRowsFor(l, input(discount: null), gridVars(input()), 'د.ع').length, 4);
      expect(gridRowsFor(l, input(discount: 0), gridVars(input()), 'د.ع').length, 4);
      expect(gridRowsFor(l, input(kind: 'activation'), gridVars(input()), 'د.ع').length, 4);
      final bare = GridLayout.from({
        'v': 4,
        'grid': {
          'rows': [
            {'id': 'r1', 'cells': [_cell('subscriber_name')]},
          ],
        },
      })!;
      expect(gridRowsFor(bare, input(), gridVars(input()), 'د.ع').length, 1);
    });
  });

  group('٤. الرسم: صفٌّ زائد بالخصم وحده', () {
    test('v1 وv3 والشبكة: الوصل بخصمٍ أطول، وبلا خصمٍ (غائب/صفر) بالطول نفسه حرفاً', () async {
      final designs = <String, Map<String, dynamic>?>{
        'v1': null,
        'v3': {
          'layout': {'v': 3},
        },
        'grid': _starter(filler: true),
      };
      for (final e in designs.entries) {
        final none = await build(_pay(discount: null, design: e.value));
        final zero = await build(_pay(discount: 0, design: e.value));
        final withD = await build(_pay(design: e.value));
        expect(norm(zero), norm(none), reason: '${e.key}: الصفر = الغياب');
        expect(withD.format.height, greaterThan(none.format.height), reason: '${e.key}: صفّ «الخصم»');
      }
    });

    test('التفعيل لا يتأثّر بخصمٍ وصله خطأً', () async {
      final a = await build(_pay(kind: ReceiptKind.activation, amount: 35000, discount: null));
      final b = await build(_pay(kind: ReceiptKind.activation, amount: 35000, discount: 5000));
      expect(norm(b), norm(a));
    });
  });
}
