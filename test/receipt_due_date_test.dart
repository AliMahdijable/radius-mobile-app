import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:rad_mysvcs/api/receipt_settings_api.dart';
import 'package:rad_mysvcs/api/receipts_archive_api.dart';
import 'package:rad_mysvcs/core/util/msg_format.dart';
import 'package:rad_mysvcs/services/print_output.dart';
import 'package:rad_mysvcs/services/receipt_grid.dart';
import 'package:rad_mysvcs/services/receipt_layout.dart';
import 'package:rad_mysvcs/services/receipt_pdf.dart';
import 'package:rad_mysvcs/services/receipt_pdf_v2.dart';

/// «موعد التسديد» على الوصل (١٤ ديسمبر — بند العقد 36 في ملفّ التثبيت المشترك؛ المحلِّل نفسه تفحصه حالات c50–c58 في receipt_layout_test):
///   ١. النصّ (= dueDateText في الموقع)، والأرشيف (due_date)، وReceiptDoc ⇒ المحلِّل (dueDate).
///   ٢. وصل v1: «موعد التسديد» بعد «المبلغ» و«زيادة الآجل» في وصل التفعيل — وبلا موعدٍ الوصل كما كان، والتسديد والتمديد لا يطبعانه.
///   ٣. الشبكة (v4): صفّه بعد صفّ «زيادة الآجل» (أو المبلغ المستلم وتفقيطه) بنمط خانته — والتسديد يبقى بخصمه وحده.
///   ٤. الرسم: صفٌّ زائد بالموعد وحده (الطول يزيد، وبلا موعدٍ أو بتاريخٍ غير حقيقيّ لا يتغيّر حرفاً).
ReceiptDoc _act({
  String? due = '2026-12-21',
  num? fee = 5000,
  num amount = 51000,
  num? nb = -31000,
  Map<String, dynamic>? design,
  ReceiptKind kind = ReceiptKind.activation,
  ReceiptPay? pay = ReceiptPay.partial,
  num? partial = 20000,
  String? msgDate,
}) =>
    ReceiptDoc(
      kind: kind,
      issuedAt: DateTime.utc(2026, 12, 14, 8, 30),
      look: ReceiptSettings.fromJson({
        'shop_name': 'مكتب النور',
        'shop_address': 'النجف',
        'design': design ?? <String, dynamic>{},
        if (msgDate != null) 'msg_format': {'date': msgDate},
      }),
      receiptNo: 52,
      shopName: 'مكتب النور',
      subscriberName: 'علي حسن',
      username: 'ali1',
      phone: '07701000001',
      packageName: 'Plus 50M',
      packagePrice: 46000,
      expiration: '2027-01-14 10:05:00',
      pay: kind == ReceiptKind.payment ? null : pay,
      amount: amount,
      partialAmount: partial,
      newBalance: nb,
      creditFee: fee,
      dueDate: due,
    );

Map<String, dynamic> _cell(String v, {String? label, String? pos, Map<String, dynamic>? style, Map<String, dynamic>? labelStyle}) => {
      'type': 'field',
      'var': v,
      if (label != null) 'label': label,
      if (pos != null) 'label_pos': pos,
      if (style != null) 'style': style,
      if (labelStyle != null) 'label_style': labelStyle,
    };

/// قالب «الشبكة» الجاهز بصفوفه الماليّة — وحشوٌ يتجاوز أقصر ورقٍ للكاشير فيظهر فرق الطول.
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
              'cells': [_cell('paid_amount', label: 'تم استلام مبلغ قدره', pos: 'top', style: {'box': 'dotted', 'pt': 12, 'weight': '800'})],
            },
            {
              'id': 'r5',
              'only': ['activation', 'extension', 'payment'],
              'cells': [_cell('amount_words', pos: 'none', style: {'box': 'dotted', 'pt': 10})],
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

  group('١. النصّ والأرشيف والمحلِّل', () {
    test('receiptDueDateText = dueDateText في الموقع: اسم اليوم ثمّ التاريخ بشرطات مائلة؛ وغير التاريخ الحقيقيّ null', () {
      expect(receiptDueDateText('2026-12-21'), 'الاثنين 2026/12/21');
      expect(receiptDueDateText('2026-12-17'), 'الخميس 2026/12/17');
      expect(receiptDueDateText('2027-01-01'), 'الجمعة 2027/01/01');
      expect(receiptDueDateText('2026-12-19'), 'السبت 2026/12/19');
      expect(receiptDueDateText('2026-12-20'), 'الأحد 2026/12/20');
      for (final v in ['2026-02-30', '2026-13-01', '21/12/2026', '', null, 20261221, ' 2026-12-21', '2026-12-21T09:00:00Z']) {
        expect(receiptDueDateText(v), isNull, reason: '$v');
      }
    });

    test('الوصل المؤرشف: due_date تاريخٌ حقيقيّ وحده، وغيره null (خادمٌ أقدم بلا الحقل كذلك)', () {
      Map<String, dynamic> j(Object? d) => {
            'id': 9, 'receipt_no': 52, 'type': 'activate', 'kind': 'activation', 'issued_at': 1765699200000, 'printed_at': 1765699200000,
            'subscriber': {'username': 'ali1', 'name': 'علي حسن'}, 'package': {'name': 'Plus 50M', 'price': 46000},
            'amount': 46000, 'new_balance': -46000, 'issuer': {'name': null}, if (d != '-') 'due_date': d,
          };
      expect(ArchivedReceipt.fromJson(j('2026-12-21'))!.dueDate, '2026-12-21');
      for (final d in ['-', null, '2026-02-30', 'x', 5]) {
        expect(ArchivedReceipt.fromJson(j(d))!.dueDate, isNull, reason: '$d');
      }
    });

    test('ReceiptDoc ⇒ المحلِّل: dueDate يصل receiptInputOf كما هو', () {
      expect(receiptInputOf(_act(), hasLogo: false).dueDate, '2026-12-21');
      expect(receiptInputOf(_act(due: null), hasLogo: false).dueDate, isNull);
    });

    test('ثوابت الصفّ = DUE_DATE_ROW في ملفّ التثبيت، وليس حقلاً في المصمّم', () {
      expect(receiptDueDateRowId, 'due_date');
      expect(receiptDueDateKinds, ['activation']);
      expect(receiptDueDateLabel, 'موعد التسديد');
      expect(receiptAllFieldIds.contains('due_date'), isFalse);
    });
  });

  group('٢. وصل v1 (تصميمٌ بلا layout)', () {
    test('«موعد التسديد» بعد «المبلغ» و«زيادة الآجل» وقبل «المدفوع نقداً» والدين', () {
      expect(_act().transactionRows.map((r) => (r.$1, r.$2)), [
        ('طريقة الدفع', 'نقدي جزئي'),
        ('المبلغ', '51,000 د.ع'),
        ('زيادة الآجل', '5,000 د.ع'),
        ('موعد التسديد', 'الاثنين 2026/12/21'),
        ('المدفوع نقداً', '20,000 د.ع'),
        ('الدين المتبقّي', '31,000 د.ع'),
      ]);
      expect(_act(fee: null, amount: 46000, pay: ReceiptPay.credit, partial: null, nb: -46000).transactionRows.map((r) => r.$1),
          ['طريقة الدفع', 'المبلغ', 'موعد التسديد', 'الدين المتبقّي']);
    });

    test('بلا موعدٍ (غائب أو ليس تاريخاً) الصفوف كما كانت، والتسديد والتمديد لا يطبعانه', () {
      for (final d in [null, '2026-02-30', 'غداً']) {
        expect(_act(due: d).transactionRows.map((r) => r.$1), ['طريقة الدفع', 'المبلغ', 'زيادة الآجل', 'المدفوع نقداً', 'الدين المتبقّي'],
            reason: '$d');
      }
      expect(_act(kind: ReceiptKind.extension, fee: null, pay: ReceiptPay.credit, partial: null).transactionRows.map((r) => r.$1),
          ['طريقة الدفع', 'المبلغ', 'الدين المتبقّي']);
      expect(_act(kind: ReceiptKind.payment, fee: null, amount: 50000, nb: 0).transactionRows.map((r) => r.$1), ['المبلغ المسدَّد', 'الرصيد']);
    });
  });

  group('٣. الشبكة (v4)', () {
    ReceiptInput input({String? due = '2026-12-21', num? fee = 5000, String kind = 'activation', num? discount}) => ReceiptInput(
        kind: kind, issuedText: '2026-12-14 11:30', receiptId: 'No. 00052', receiptNoText: '00052', amount: 51000, newBalance: -31000,
        paymentType: 'partial-cash', partialAmount: 20000, creditFee: fee, discount: discount, dueDate: due);

    test('صفّ «موعد التسديد» بعد صفّ «زيادة الآجل»، بنمط خانة المبلغ (والتسمية فوق كما فوقها)', () {
      final l = GridLayout.from(_starter()['layout'])!;
      final rows = gridRowsFor(l, input(), gridVars(input()), 'د.ع');
      expect([for (final x in rows) x.row.cells.first.varId],
          ['subscriber_name', 'paid_amount', 'amount_words', 'paid_amount', 'paid_amount', 'total_amount']);
      expect([rows[3].row.cells.single.label, rows[4].row.cells.single.label], ['زيادة الآجل', 'موعد التسديد']);
      final due = rows[4];
      expect((due.row.cells.single.labelPos, due.row.cells.single.style?.pt, due.row.cells.single.style?.weight), ('top', 12, '800'));
      expect(due.vars['paid_amount'], 'الاثنين 2026/12/21');
      expect(rows[3].vars['paid_amount'], '5,000 د.ع');
      expect(rows[1].vars['paid_amount'], '20,000 د.ع', reason: 'المستلم نفسه لم يتغيّر');
    });

    test('بلا «زيادة الآجل» يلي التفقيط مباشرةً؛ بلا موعدٍ أو لغير التفعيل لا صفّ؛ والتسديد يبقى بخصمه وحده', () {
      final l = GridLayout.from(_starter()['layout'])!;
      final noFee = gridRowsFor(l, input(fee: null), gridVars(input(fee: null)), 'د.ع');
      expect(noFee.length, 5);
      expect(noFee[3].row.cells.single.label, 'موعد التسديد');
      expect(gridRowsFor(l, input(due: null), gridVars(input()), 'د.ع').length, 5, reason: '«زيادة الآجل» وحدها');
      expect(gridRowsFor(l, input(due: '2026-02-30', fee: null), gridVars(input()), 'د.ع').length, 4);
      expect(gridRowsFor(l, input(kind: 'extension', fee: null), gridVars(input()), 'د.ع').length, 4);
      final pay = gridRowsFor(l, input(kind: 'payment', discount: 10000), gridVars(input(kind: 'payment')), 'د.ع');
      expect(pay.length, 5);
      expect(pay[3].row.cells.single.label, 'الخصم');
    });
  });

  group('٤. الرسم: صفٌّ زائد بالموعد وحده', () {
    test('v1 وv3 والشبكة: الوصل بموعدٍ أطول، وبلا موعدٍ (غائب/غير حقيقيّ) بالطول نفسه حرفاً', () async {
      final designs = <String, Map<String, dynamic>?>{
        'v1': null,
        'v3': {
          'layout': {'v': 3},
        },
        'grid': _starter(filler: true),
      };
      for (final e in designs.entries) {
        final none = await build(_act(due: null, design: e.value));
        final bad = await build(_act(due: '2026-02-30', design: e.value));
        final withD = await build(_act(design: e.value));
        expect(norm(bad), norm(none), reason: '${e.key}: غير الحقيقيّ = الغياب');
        expect(withD.format.height, greaterThan(none.format.height), reason: '${e.key}: صفّ «موعد التسديد»');
      }
    });

    test('التمديد والتسديد لا يتأثّران بموعدٍ وصلهما خطأً', () async {
      for (final k in [ReceiptKind.extension, ReceiptKind.payment]) {
        final a = await build(_act(kind: k, due: null, fee: null, pay: ReceiptPay.credit, partial: null));
        final b = await build(_act(kind: k, due: '2026-12-21', fee: null, pay: ReceiptPay.credit, partial: null));
        expect(norm(b), norm(a), reason: '$k');
      }
    });
  });

  // «تواريخ الوصل تتبع الصيغة» (١٣ ديسمبر): «بالكلمات» تكتب اليوم بنفسها — كان صفّ «موعد التسديد» سيُطبع «الاثنين الاثنين 21 كانون الأول
  // 2026». الآن يومٌ واحد بكلّ التصاميم، وymd/dmy تُبقي اليوم كما كُتب، ولم يختر ⇒ كما كان حرفاً. (حرفاً كالموقع: receipt_dates_contract)
  group('٥. صيغة رسائل الوكيل على «موعد التسديد»', () {
    const want = {
      null: 'الاثنين 2026/12/21',
      'ymd': 'الاثنين 2026/12/21',
      'dmy': 'الاثنين 21/12/2026',
      'words': 'الاثنين 21 كانون الأول 2026',
    };

    test('v1: صفّه بصيغة الوكيل كتاريخ الانتهاء — يومٌ واحد بـ«بالكلمات»', () {
      for (final e in want.entries) {
        final rows = _act(msgDate: e.key).transactionRows;
        expect(rows.firstWhere((r) => r.$1 == 'موعد التسديد').$2, e.value, reason: '${e.key}');
      }
    });

    test('v2/v3/الشبكة: النصّ المرسوم (ReceiptV2Body.formatted) يومٌ واحد، والوقت لا يُمسّ في غير الموعد', () {
      final due = receiptDueDateText('2026-12-21')!;
      for (final e in want.entries) {
        final f = e.key == null ? null : MsgFormat(date: e.key);
        expect(receiptFormatText(due, f), e.value, reason: '${e.key}');
        expect(RegExp('الاثنين').allMatches(ReceiptV2Body.formatted(due, f)).length, 1, reason: '${e.key}');
      }
      expect(receiptFormatText('Monday 2026/12/21', const MsgFormat(date: 'words')), 'الاثنين 21 كانون الأول 2026',
          reason: 'التطبيق بالإنجليزيّة: tl يكتب اليوم «Monday»');
      expect(receiptFormatText('والاثنين 2026/12/21', const MsgFormat(date: 'words')), 'والاثنين الاثنين 21 كانون الأول 2026',
          reason: 'ذيل كلمةٍ أطول ليس يوماً');
      expect(receiptFormatText('الاثنين 2026/12/21x', const MsgFormat(date: 'words')), 'الاثنين 2026/12/21x', reason: 'تاريخٌ لا يتحوّل');
    });

    test('الرسم بـ«بالكلمات»: v1 وv3 والشبكة تُبنى بلا خطأ وبموعدٍ أطول من بلاه', () async {
      final designs = <String, Map<String, dynamic>?>{
        'v1': null,
        'v3': {
          'layout': {'v': 3},
        },
        'grid': _starter(filler: true),
      };
      for (final e in designs.entries) {
        final none = await build(_act(due: null, design: e.value, msgDate: 'words'));
        final withD = await build(_act(design: e.value, msgDate: 'words'));
        expect(withD.format.height, greaterThan(none.format.height), reason: '${e.key}: صفّ «موعد التسديد» بالكلمات');
      }
    });
  });
}
