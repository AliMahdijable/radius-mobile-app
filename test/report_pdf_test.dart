import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:rad_mysvcs/screens/reports/widgets/report_export.dart';
import 'package:rad_mysvcs/services/phone_output.dart';

/// PDF التقارير (٨ نوفمبر — المالك مع صورة «التقرير المالي»: «هذا ال pdf بي مشكله بالتنسيق الحروف والكتابات… فقط اصلحها»
/// و«التقرير المالي اني ماردتك تسوي صورة… امسحها»):
///   ١. كلّ خليّةٍ باتّجاه نصّها — العربيّ يُشكَّل ويُرتَّب مرّةً ويُرسم LTR (اتّجاه RTL في مكتبة pdf يضيّع المسافة بعد «ر»
///      و«د»: «عددالصفوف»، «غيرنقدي»)، والتاريخ واليوزر LTR كما هما.
///   ٢. «45000.0» ⇒ «45,000» بأعمدة المال، والهاتف لا يُمسّ.
///   ٣. A4 أفقيّ من ستّة أعمدة — «admin@x» و«تسديد دين» لا يُقطعان حرفاً حرفاً.
///   ٤. لا زرّ «صورة» في شريط التقرير — Excel وPDF وحدهما.
void main() {
  test('١ اتّجاه الخليّة من نصّها', () {
    expect(ReportPdf.directionOf('تسديد دين'), pw.TextDirection.rtl);
    expect(ReportPdf.directionOf('تسديد دين 45000 د.ع للمشترك sub1@demo'), pw.TextDirection.rtl);
    expect(ReportPdf.directionOf('2026-11-05 22:47'), pw.TextDirection.ltr);
    expect(ReportPdf.directionOf('sub1@demo'), pw.TextDirection.ltr);
    expect(ReportPdf.directionOf('admin@x'), pw.TextDirection.ltr);
  });

  test('١ب العربيّ بترتيبه المرئيّ مشكَّلاً — المسافات كما هي', () {
    final v = ReportPdf.visual('عدد الصفوف: 3');
    expect(v.split(' '), hasLength(3), reason: 'ثلاث كلماتٍ بمسافتين — لا مسافةٌ تضيع ولا تتضاعف');
    expect(v.startsWith('3 '), isTrue, reason: 'الرقم آخر الجملة ⇒ أقصى اليسار');
    final word = ReportPdf.visual('تسديد');
    expect(word.runes.every((r) => r >= 0xFE70 && r <= 0xFEFF), isTrue, reason: 'أشكال الحروف المتّصلة لا المنفصلة');
    expect(ReportPdf.visual('تفعيل غير نقدي').split(' '), hasLength(3));
  });

  test('٢ الأرقام: فواصل الآلاف بعمود المال وحده، وبلا «.0»', () {
    expect(ReportPdf.moneyColumn('المبلغ'), isTrue);
    expect(ReportPdf.moneyColumn('كلفة الباقة'), isTrue);
    expect(ReportPdf.moneyColumn('الهاتف'), isFalse);
    expect(ReportPdf.moneyColumn('اليوزر'), isFalse);
    expect(ReportPdf.cellText('45000.0', money: true), '45,000');
    expect(ReportPdf.cellText('120000', money: true), '120,000');
    expect(ReportPdf.cellText('-5000', money: true), '-5,000');
    expect(ReportPdf.cellText('750', money: true), '750');
    expect(ReportPdf.cellText('12.5', money: true), '12.5');
    expect(ReportPdf.cellText('45000.0'), '45000', reason: '«.0» يُحذف في كلّ عمود');
    expect(ReportPdf.cellText('07701234567'), '07701234567', reason: 'الهاتف ليس مالاً');
    expect(ReportPdf.cellText(''), '');
  });

  test('٣ أفقيّ من ستّة أعمدة', () {
    final wide = ReportPdf.formatFor(7);
    expect(wide.width, greaterThan(wide.height));
    final tall = ReportPdf.formatFor(5);
    expect(tall.width, lessThan(tall.height));
  });

  testWidgets('٣ب المستند يُبنى (خطّ التطبيق المضمَّن) — صفحةٌ واحدة لصفّين', (t) async {
    final bytes = await t.runAsync(() async {
      final doc = await ReportPdf.build(
        title: 'التقرير المالي',
        subtitle: '2026-11-01 → 2026-11-08',
        columns: const ['اسم المشترك', 'اليوزر', 'المبلغ', 'التاريخ', 'الوصف', 'النوع', 'المنفذ'],
        rows: const [
          ['أحمد', 'sub1@demo', '45000.0', '2026-11-05 22:47', 'تسديد دين 45000 د.ع للمشترك sub1@demo', 'تسديد دين', 'admin@x'],
          ['', '', '120000', '2026-11-02 03:00', 'مصروف: إيجار (تشرين الثاني 2026)', 'مصروف', 'admin@x'],
        ],
        columnWeights: const [2.2, 1.4, 1.2, 1.4, 2.6, 1.1, 1.3],
      );
      return doc.save();
    });
    expect(String.fromCharCodes(bytes!.take(5)), '%PDF-');
  });

  testWidgets('٤ لا زرّ «صورة» في شريط التقرير ولو بالهاتف', (t) async {
    PhoneOutput.debugActive = true;
    addTearDown(() => PhoneOutput.debugActive = null);
    await t.pumpWidget(const MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Center(
            child: ReportExportBar(title: 'التقرير المالي', columns: ['المبلغ'], rows: [['15000']]),
          ),
        ),
      ),
    ));
    expect(find.byKey(const ValueKey('report-share-image')), findsNothing);
    expect(find.byType(Tooltip), findsNWidgets(2), reason: 'Excel وPDF وحدهما');
  });

  // ٧ ديسمبر (المالك مع صورة «حركات التسوية» على الآيفون: «الـpdf والواتساب والاكسل وحّد الكل مثل الويب ان يكون البند او الاسم هو
  // الاول حقل»): كان العمود الأوّل على أقصى اليسار — آخر الأعمدة لقارئ العربيّة. الآن أقصى اليمين كالموقع وExcel، في كلّ تقرير
  // وتسوية (كلّها تمرّ من [ReportPdf.table])، والواتساب يرسل هذا الـPDF نفسه.
  test('٥ العمود الأوّل («الاسم أو البند») أقصى اليمين، وصفوفه وأوزانه معه', () {
    expect(ReportPdf.drawOrder(3), [2, 1, 0]);
    expect(ReportPdf.drawOrder(1), [0]);
    expect(ReportPdf.drawOrder(0), isEmpty);
    final w = ReportPdf.table(
      columns: const ['C0', 'C1', 'C2'],
      rows: const [
        ['a0', 'a1', 'a2'],
        ['b0', '', 'b2'],
      ],
      columnWeights: const [3, 2, 1],
    );
    final dir = w as pw.Directionality;
    expect(dir.textDirection, pw.TextDirection.ltr, reason: 'يُرسم من اليسار بترتيبٍ معكوس — لا اعتماد على عكس مكتبة pdf للجدول');
    final t = dir.child as pw.Table;
    String? textOf(pw.Widget cell) {
      final c = (cell as pw.Container).child;
      return c is pw.RichText ? (c.text as pw.TextSpan).text : null;
    }

    // الخلايا من اليسار إلى اليمين
    expect([for (final c in t.children[0].children) textOf(c)], ['C2', 'C1', 'C0'], reason: 'الرأس: العمود الأوّل آخرها (أقصى اليمين)');
    expect(t.children[0].repeat, isTrue, reason: 'الرأس يتكرّر بكلّ صفحة');
    expect([for (final c in t.children[1].children) textOf(c)], ['a2', 'a1', 'a0']);
    expect([for (final c in t.children[2].children) textOf(c)], ['b2', null, 'b0'], reason: 'الخليّة الفارغة في موضع عمودها');
    expect([for (var k = 0; k < 3; k++) (t.columnWidths![k] as pw.FlexColumnWidth).flex], [1, 2, 3], reason: 'الوزن يتبع عموده');
    final noWeights = ((ReportPdf.table(columns: const ['C0', 'C1'], rows: const [
      ['x', 'y'],
    ], columnWeights: const [4]) as pw.Directionality)
        .child as pw.Table);
    expect([for (var k = 0; k < 2; k++) (noWeights.columnWidths![k] as pw.FlexColumnWidth).flex], [1, 4], reason: 'وزنٌ ناقص ⇒ 1 لعموده وحده');
  });

  testWidgets('٥ب الملفّ نفسه (ما يُطبع ويُرسل بالواتساب): عمود الوزن الأكبر — الأوّل — أقصى اليمين', (t) async {
    final bytes = await t.runAsync(() async => (await ReportPdf.build(
          title: 'T',
          columns: const ['C0', 'C1', 'C2'],
          rows: const [
            ['a', 'b', 'c'],
          ],
          columnWeights: const [3, 2, 1],
        ))
            .save());
    // خطوط الجدول الرأسيّة من محتوى الصفحة (تيّاراتٌ مضغوطة): «x y1 m x y2 l»
    final raw = bytes!;
    final text = latin1.decode(raw);
    final seg = RegExp(r'(-?[\d.]+) (-?[\d.]+) m\s*(-?[\d.]+) (-?[\d.]+) l');
    // الإحداثيّات محلّيّةٌ للجدول (يسارُه 0) والإطار مستطيل: الخطّان الرأسيّان الداخليّان حدّا الأعمدة، والأفقيّة بعرضه كلّه
    final vx = <String>{}, hx = <double>[];
    for (final m in RegExp(r'<<([^>]*?/Length (\d+)[^>]*?)>>\s*stream\r?\n').allMatches(text)) {
      final len = int.parse(m[2]!);
      List<int> body = raw.sublist(m.end, m.end + len);
      if (m[1]!.contains('FlateDecode')) {
        try {
          body = zlib.decode(body);
        } catch (_) {
          continue;
        }
      }
      for (final l in seg.allMatches(latin1.decode(body, allowInvalid: true))) {
        final x1 = double.parse(l[1]!), y1 = double.parse(l[2]!), x2 = double.parse(l[3]!), y2 = double.parse(l[4]!);
        if (x1 == x2 && y1 != y2) vx.add(x1.toStringAsFixed(2));
        if (y1 == y2 && x1 != x2) hx.addAll([x1, x2]);
      }
    }
    final v = vx.map(double.parse).toList()..sort();
    expect(v, hasLength(2), reason: 'حدّا الأعمدة الثلاثة الداخليّان');
    final total = hx.reduce((a, b) => a > b ? a : b) - hx.reduce((a, b) => a < b ? a : b);
    final w = [v[0], v[1] - v[0], total - v[1]]; // من اليسار
    expect(w[1] / w[0], closeTo(2, 0.1), reason: 'الأوسط وزنه 2');
    expect(w[2] / w[0], closeTo(3, 0.15), reason: 'أقصى اليمين وزنه 3 — العمود الأوّل');
  });
}
