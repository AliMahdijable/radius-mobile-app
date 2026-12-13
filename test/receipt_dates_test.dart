import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:rad_mysvcs/api/receipt_settings_api.dart';
import 'package:rad_mysvcs/core/util/msg_format.dart';
import 'package:rad_mysvcs/services/print_output.dart';
import 'package:rad_mysvcs/services/receipt_pdf.dart';

/// «تواريخ الوصل تتبع الصيغة» (١٣ ديسمبر ٢٠٢٦ — المالك: «خلي تواريخ الوصل هم تتبع الصيغة»): وقت الوصل وتاريخ الانتهاء ونصوص
/// المصمّم بصيغة رسائل الوكيل بكلّ التصاميم (v1، v2، v3، الشبكة)؛ لم يختر ⇒ الوصل كما كان بايتاً ببايت.
/// اللقطات: `VISUAL_OUT=<dir> flutter test test/receipt_dates_test.dart` ⇒ ملفّات PDF لكلّ تصميمٍ × ورقٍ × صيغة.

/// «الشبكة» الجاهزة نفسها (starterGrid في lib/receipt-grid.ts بالموقع): خانة «تاريخ الوصل» بعرض ٣ من ٥ — أضيق مكانٍ للتاريخ.
const Map<String, dynamic> _starterGrid = {
  'v': 4,
  'grid': {
    'rows': [
      {'id': 'r1', 'cells': [{'id': 'c1', 'type': 'logo', 'size_mm': 20}]},
      {'id': 'r2', 'gap': 1, 'cells': [{'id': 'c2', 'type': 'text', 'text': '{shop_name}', 'style': {'bg': '#000000', 'color': '#ffffff', 'weight': '800', 'align': 'center', 'pt': 14}}]},
      {'id': 'r3', 'gap': 1.5, 'cells': [{'id': 'c3', 'type': 'field', 'var': 'subscriber_name', 'label': 'اسم المشترك', 'style': {'box': 'dotted'}}]},
      {
        'id': 'r7',
        'cells': [
          {'id': 'c8', 'type': 'field', 'var': 'datetime', 'label': 'تاريخ الوصل', 'w': 3, 'style': {'box': 'dotted', 'pt': 10}, 'label_style': {'pt': 9}},
          {'id': 'c9', 'type': 'field', 'var': 'receipt_no', 'label': 'No.', 'w': 2, 'style': {'box': 'dotted', 'pt': 10}, 'label_style': {'pt': 9}},
        ],
      },
      {'id': 'r8', 'cells': [{'id': 'c10', 'type': 'field', 'var': 'expiry_date', 'label': 'تاريخ الانتهاء', 'style': {'box': 'dotted'}}], 'only': ['activation', 'extension', 'info']},
      {'id': 'r12', 'gap': 1.5, 'cells': [{'id': 'c14', 'type': 'text', 'text': 'شكراً لاختياركم خدماتنا', 'style': {'bg': '#000000', 'color': '#ffffff', 'weight': '800', 'align': 'center', 'pt': 12}}]},
    ],
  },
};

const _designs = <String, Map<String, dynamic>?>{
  'v1': null,
  'v2': {'v': 2},
  'v3': {'v': 3},
  'v3c': {'v': 3, 'density': 'compact'},
  'grid': _starterGrid,
  // تسميةٌ عربيّة قبل التاريخ ورقم الوصل (حالة c03 من ملفّ التثبيت): «التاريخ: الأحد 13 …» سطرٌ واحد بلا مقاطع، و«No.» بجانبه كما كان
  'v2lbl': {'v': 2, 'fields': {'issued_at': {'label': 'التاريخ:'}, 'receipt_no': {'label': 'رقم الوصل'}}},
};

ReceiptDoc _doc(Map<String, dynamic>? layout, MsgFormat? f, {double mm = 58, ReceiptKind kind = ReceiptKind.activation}) => ReceiptDoc(
      kind: kind,
      issuedAt: DateTime.utc(2026, 12, 13, 18, 20), // 21:20 بتوقيت بغداد
      look: ReceiptSettings.fromJson({
        'shop_name': 'محلّ الاختبار للإنترنت',
        'shop_address': 'بغداد — الكرادة',
        'shop_phone': '07700000000',
        'design': {'paper_width_mm': mm, if (layout != null) 'layout': layout},
        if (f != null) 'msg_format': {'currency': f.currency, 'date': f.date},
      }),
      receiptNo: 4062,
      shopName: 'محلّ الاختبار للإنترنت',
      subscriberName: 'احمد علي حسين',
      username: 'sub.one',
      phone: '07700000000',
      packageName: 'FTTH 75 ميغا',
      packagePrice: 1250000,
      expiration: '2027-01-06 18:30:00',
      remainingDays: 24,
      pay: ReceiptPay.partial,
      amount: 1250000,
      partialAmount: 750000,
      newBalance: -500000,
      qrUrl: 'https://pro.mysvcs.net/user-info/abc',
      issuer: 'حسن (emp1)',
    );

/// PDF بلا ما يتغيّر بين بناءين (المعرّف والتاريخ) — كبصمات الوصولات (`test/receipt_fingerprint_test.dart`).
String _norm(Uint8List bytes) => latin1
    .decode(bytes)
    .replaceAll(RegExp(r'/ID\s*\[[^\]]*\]'), '/ID[]')
    .replaceAll(RegExp(r'/CreationDate\s*\([^)]*\)'), '/CreationDate()')
    .replaceAll(RegExp(r'/ModDate\s*\([^)]*\)'), '/ModDate()');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late pw.ThemeData theme;
  setUpAll(() {
    ByteData font(String w) => ByteData.sublistView(File('assets/fonts/IBMPlexSansArabic-$w.ttf').readAsBytesSync());
    theme = pw.ThemeData.withFont(base: pw.Font.ttf(font('400')), bold: pw.Font.ttf(font('700')));
  });

  test('receiptDateText: لم يختر ⇒ كما هو؛ الصيغ الثلاث؛ التاريخ القائم بذاته وحده', () {
    const s = '2026-12-13 21:20';
    expect(receiptDateText(s, null), s);
    expect(receiptDateText(s, const MsgFormat(currency: 'dinar')), s, reason: 'العملة وحدها لا تمسّ التاريخ');
    expect(receiptDateText(s, const MsgFormat(date: 'ymd')), '2026/12/13 21:20');
    expect(receiptDateText(s, const MsgFormat(date: 'dmy')), '13/12/2026 21:20');
    expect(receiptDateText(s, const MsgFormat(date: 'words')), 'الأحد 13 كانون الأول 2026، 21:20');
    for (final keep in [
      'ali2026-01-05', 'x_2026-01-05-b', 'a-2026-01-05', 'u@2026-01-05', 'k:2026-01-05', 'p+2026-01-05', '2026-01-05x', '2026-01-05_1',
      '2026-01-05-2', '2026-01-05@h', 'http://h/2026-01-05', '12026-01-05', '2026-02-30', 'v2026-01-05', '.2026-01-05', '2026-01-05 10:00x',
    ]) {
      for (final f in MsgFormat.dates) {
        expect(receiptDateText(keep, MsgFormat(date: f)), keep, reason: '$keep $f');
      }
    }
    expect(receiptDateText('العرض حتى 2026-12-31.', const MsgFormat(date: 'dmy')), 'العرض حتى 31/12/2026.');
    expect(receiptDateText('حتى2026-12-31: آخر موعد', const MsgFormat(date: 'ymd')), 'حتى2026/12/31: آخر موعد');
    expect(receiptDateText('من 2026-12-01 إلى 2026-12-31', const MsgFormat(date: 'words')),
        'من الثلاثاء 1 كانون الأول 2026 إلى الخميس 31 كانون الأول 2026');
    expect(receiptFormatText('25,000 د.ع · 2026-12-13', const MsgFormat(currency: 'dinar', date: 'dmy')), '25,000 دينار عراقي · 13/12/2026');
  });

  test('عقد الموقع: receiptDateText = lib/msg-format.ts حرفاً (مُدخلاتٌ منتقاة وعشوائيّة × ٤ تفضيلات)', () {
    final k = jsonDecode(File('test/fixtures/receipt_dates_contract.json').readAsStringSync()) as Map<String, dynamic>;
    final cases = (k['cases'] as List).cast<List<dynamic>>();
    expect(cases.length, k['n']);
    expect(k['changed'] as int, greaterThan(300), reason: 'العقد يحوي تحويلاتٍ فعلاً');
    final bad = <String>[];
    for (final c in cases) {
      final input = c[0] as String;
      final f = c[1] as String?;
      final got = receiptDateText(input, f == null ? null : MsgFormat(date: f));
      if (got != c[2]) bad.add('${jsonEncode(input)} $f ⇒ ${jsonEncode(got)} ≠ ${jsonEncode(c[2])}');
    }
    expect(bad, isEmpty, reason: bad.take(5).join('\n'));
  });

  test('ReceiptDoc.dated: وقت الوصل وتاريخ الانتهاء بالصيغة؛ لم يختر ⇒ كما كان', () {
    expect(_doc(null, null).dated(_doc(null, null).issuedText), '2026-12-13 21:20');
    final words = _doc(null, const MsgFormat(date: 'words'));
    expect(words.dated(words.issuedText), 'الأحد 13 كانون الأول 2026، 21:20');
    expect(words.dated(ReceiptPdf.expiry('2027-01-06 18:30:00')), 'الأربعاء 6 كانون الثاني 2027، 18:30');
    final dmy = _doc(null, const MsgFormat(date: 'dmy'));
    expect(dmy.dated(dmy.issuedText), '13/12/2026 21:20');
    expect(dmy.dated('sub2026-01-05'), 'sub2026-01-05', reason: 'يوزرٌ فيه تاريخ لا يُمسّ');
  });

  group('كلّ التصاميم × ٥٨/٨٠ ملم', () {
    Future<PrintDoc> build(Map<String, dynamic>? layout, MsgFormat? f, double mm, {ReceiptKind kind = ReceiptKind.activation}) =>
        ReceiptPdf.build(_doc(layout, f, mm: mm, kind: kind), a4: false, theme: theme, compress: false);

    for (final e in _designs.entries) {
      for (final mm in const [58.0, 80.0]) {
        test('${e.key} ${mm.toInt()}: لم يختر = IQD بلا تاريخ بايتاً ببايت؛ والصيغ الثلاث تُبنى والكلمات لا تقصر الوصل', () async {
          final none = await build(e.value, null, mm);
          final iqd = await build(e.value, const MsgFormat(currency: 'iqd'), mm);
          expect(_norm(iqd.bytes), _norm(none.bytes), reason: 'لا صيغة تاريخ ⇒ الوصل كما كان');
          final out = Platform.environment['VISUAL_OUT'];
          for (final f in const [null, 'ymd', 'dmy', 'words']) {
            final doc = await build(e.value, f == null ? null : MsgFormat(currency: f == 'words' ? 'dinar' : null, date: f), mm);
            if (f != null) expect(_norm(doc.bytes) == _norm(none.bytes), isFalse, reason: '$f يغيّر الوصل');
            expect(doc.format.height, greaterThanOrEqualTo(none.format.height - 0.01), reason: '$f');
            if (out != null) {
              Directory(out).createSync(recursive: true);
              File('$out/rd_${e.key}_${mm.toInt()}_${f ?? 'none'}.pdf').writeAsBytesSync(doc.bytes);
            }
          }
        });
      }
    }

    test('التسديد (بلا تاريخ انتهاء) والمعلومات: يُبنيان بالكلمات', () async {
      for (final kind in const [ReceiptKind.payment, ReceiptKind.info]) {
        for (final e in _designs.entries) {
          final d = await build(e.value, const MsgFormat(date: 'words'), 58, kind: kind);
          expect(d.bytes, isNotEmpty, reason: '${e.key} $kind');
        }
      }
    });
  });
}
