import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rad_mysvcs/services/pdf_kit.dart';
import 'package:rad_mysvcs/services/report_xlsx.dart';
import 'package:xml/xml.dart';

/// ملفّ Excel للتقارير (٢٦ نوفمبر — المالك: «والاكسل هم رتبته بالتقارير؟»): xlsx حقيقيّ بدل CSV — رأسٌ ملوّن بفلترة، المال أرقامٌ
/// بفواصل والسالب أحمر، الهاتف نصّاً بصفره، والعدّ أرقام، وبطاقات الشاشة فوق الجدول. المحتوى لا يتغيّر.
///
/// ٧ ديسمبر («وحّد الكل مثل الويب ان يكون البند او الاسم هو الاول حقل»): الأعمدة بترتيبها المرئيّ في ورقةٍ من اليسار — العمود الأوّل
/// في آخر عمود (أقصى اليمين) — فمعاينة الآيفون التي تتجاهل «من اليمين لليسار» تبدأ بالاسم يميناً كـExcel والـPDF والموقع.
void main() {
  Map<String, XmlDocument> parts(List<int> bytes) {
    final a = ZipDecoder().decodeBytes(bytes);
    return {
      for (final f in a.files)
        if (f.isFile) f.name: XmlDocument.parse(utf8.decode(f.content)),
    };
  }

  Map<String, XmlElement> cells(XmlDocument sheet) => {for (final c in sheet.findAllElements('c')) c.getAttribute('r')!: c};
  String? text(XmlElement c) => c.getAttribute('t') == 'inlineStr' ? c.findAllElements('t').first.innerText : null;
  String? num(XmlElement c) => c.getAttribute('t') == null ? c.getElement('v')?.innerText : null;
  int style(XmlElement c) => int.parse(c.getAttribute('s')!);
  int colNum(String ref) => RegExp(r'^[A-Z]+').firstMatch(ref)![0]!.codeUnits.fold(0, (a, ch) => a * 26 + ch - 64);

  final cols = ['اسم المشترك', 'اليوزر', 'الهاتف', 'المبلغ', 'كلفة الباقة', 'التاريخ', 'المشتركون'];
  // حرف العمود المنطقيّ [c] في الورقة — الأوّل في آخرها (G)
  String at(int c, [int n = 7]) => ReportXlsx.colName(ReportXlsx.slot(c, n));
  final rows = [
    ['علي', 'sub1@x', '07701234567', '45000.0', '30,000', '2026-11-26 09:00', '12'],
    ['زينب', '11031', '07809999999', '-125000', '', '2026-11-25 10:00', '7'],
    ['حسن', 'sub3@x', '', '—', '15000', '2026-11-24 11:00', '0'],
  ];
  Map<String, XmlDocument> build({List<List<String>>? data, List<String>? details, List<PdfStat> summary = const [], List<String>? columns}) =>
      parts(ReportXlsx.build(
        title: 'التقرير المالي',
        subtitle: 'هذا الشهر · 2026/11/01 – 2026/11/26',
        details: details ?? const ['الموظف: الكلّ', 'ناقص: تعذّرت شركة'],
        columns: columns ?? cols,
        rows: data ?? rows,
        money: [for (final c in (columns ?? cols)) c == 'المبلغ' || c == 'كلفة الباقة'],
        summary: summary,
        printedAt: DateTime(2026, 11, 26, 5, 9),
      ));

  test('١ ملفّ xlsx صالح: الأجزاء كلّها XML سليم، والورقة بفلترةٍ وطباعة', () {
    final p = build();
    expect(p.keys, containsAll(['[Content_Types].xml', '_rels/.rels', 'xl/workbook.xml', 'xl/_rels/workbook.xml.rels', 'xl/styles.xml',
        'xl/worksheets/sheet1.xml', 'docProps/core.xml', 'docProps/app.xml']));
    final sheet = p['xl/worksheets/sheet1.xml']!;
    expect(sheet.findAllElements('sheetView').single.getAttribute('rightToLeft'), isNull,
        reason: 'ورقةٌ من اليسار والأعمدة بترتيبها المرئيّ — معاينة الآيفون تتجاهل rightToLeft');
    final head = cells(sheet).entries.firstWhere((e) => text(e.value) == 'اسم المشترك').key; // G{n}
    expect(head[0], 'G', reason: 'العمود الأوّل في آخر عمود — أقصى اليمين');
    final n = int.parse(head.substring(1));
    expect(sheet.findAllElements('autoFilter').single.getAttribute('ref'), 'A$n:G${n + 3}');
    expect(sheet.findAllElements('pageSetup').single.getAttribute('orientation'), 'landscape', reason: 'سبعة أعمدة ⇒ أفقيّ');
    final wb = p['xl/workbook.xml']!;
    expect(wb.findAllElements('sheet').single.getAttribute('name'), 'التقرير');
    final names = {for (final d in wb.findAllElements('definedName')) d.getAttribute('name'): d.innerText};
    expect(names['_xlnm.Print_Titles'], "'التقرير'!\$$n:\$$n", reason: 'رأس الجدول يتكرّر بالطباعة');
    expect(names['_xlnm._FilterDatabase'], "'التقرير'!\$A\$$n:\$G\$${n + 3}");
    final styles = p['xl/styles.xml']!;
    expect(styles.findAllElements('cellXfs').single.findElements('xf').length, 23);
    expect(int.parse(styles.findAllElements('cellXfs').single.getAttribute('count')!), 23);
    expect(styles.findAllElements('fonts').single.findElements('font').length, int.parse(styles.findAllElements('fonts').single.getAttribute('count')!));
    expect(styles.findAllElements('fills').single.findElements('fill').length, int.parse(styles.findAllElements('fills').single.getAttribute('count')!));
    expect(styles.findAllElements('borders').single.findElements('border').length,
        int.parse(styles.findAllElements('borders').single.getAttribute('count')!));
  });

  test('٢ المال أرقامٌ حقيقيّة بنمط الفواصل (السالب أحمر)، والهاتف نصٌّ بصفره، والعدّ أرقام', () {
    final c = cells(build()['xl/worksheets/sheet1.xml']!);
    final n = int.parse(c.entries.firstWhere((e) => text(e.value) == 'اسم المشترك').key.substring(1));
    expect(num(c['${at(3)}${n + 1}']!), '45000', reason: '«45000.0» ⇒ رقم');
    expect(style(c['${at(3)}${n + 1}']!), ReportXlsx.sMoney);
    expect(num(c['${at(4)}${n + 1}']!), '30000', reason: '«30,000» ⇒ رقم');
    expect(num(c['${at(3)}${n + 2}']!), '-125000');
    expect(style(c['${at(3)}${n + 2}']!), ReportXlsx.sMoneyZ, reason: 'الصفّ الثاني متناوب');
    // الفارغ خليّةٌ بلا قيمة بنمط صفّها (حدودٌ وتناوب) — لا ثقب أبيض وسط الجدول والورقة بلا شبكة (٧ ديسمبر)
    final empty = c['${at(4)}${n + 2}']!;
    expect([empty.getAttribute('t'), empty.getElement('v'), empty.findAllElements('t').isEmpty], [null, null, true]);
    expect(style(empty), ReportXlsx.sTextZ, reason: 'الصفّ الثاني متناوب');
    expect(style(c['${at(2)}${n + 3}']!), ReportXlsx.sText, reason: 'هاتفٌ فارغ بالصفّ الثالث ⇒ نمط الصفّ الفرديّ');
    expect(text(c['${at(3)}${n + 3}']!), '—', reason: 'غير الرقم في عمود المال يبقى نصّاً');
    expect(text(c['${at(2)}${n + 1}']!), '07701234567', reason: 'الهاتف نصٌّ — لا يفقد صفره');
    expect(text(c['${at(1)}${n + 2}']!), '11031', reason: 'عمود اليوزر فيه نصوص ⇒ نصٌّ كلّه');
    expect(num(c['${at(6)}${n + 1}']!), '12');
    expect(style(c['${at(6)}${n + 1}']!), ReportXlsx.sCount);
    expect(num(c['${at(6)}${n + 3}']!), '0');
    expect(text(c['${at(5)}${n + 1}']!), '2026-11-26 09:00', reason: 'التاريخ كما هو');
    expect(style(c['${at(5)}${n + 1}']!), ReportXlsx.sTextLtr, reason: 'بلا حرفٍ عربيّ ⇒ يُقرأ من اليسار فلا ينقلب الوقت والتاريخ');
    expect(text(c['${at(0)}${n + 1}']!), 'علي');
    expect(style(c['${at(0)}${n + 1}']!), ReportXlsx.sText, reason: 'العربيّ باتّجاه سياقه');
    expect(style(c['${at(0)}$n']!), ReportXlsx.sHead);
  });

  test('٣ الرأس: العنوان والفترة والفلاتر، و«ناقص» بلون التنبيه، وبطاقات الشاشة بنبرتها', () {
    final c = cells(build(summary: const [
      PdfStat('الإيراد النقدي', '2,920,000 د.ع', tone: PdfTone.good),
      PdfStat('المصاريف', '789,000 د.ع', tone: PdfTone.bad),
      PdfStat('تفعيل بالدين', '320,000 د.ع', tone: PdfTone.warn),
      PdfStat('الحركات', '46'),
    ])['xl/worksheets/sheet1.xml']!);
    expect(text(c['A1']!), 'التقرير المالي');
    expect(style(c['A1']!), ReportXlsx.sTitle);
    expect(text(c['A2']!), contains('هذا الشهر · 2026/11/01 – 2026/11/26'));
    expect(text(c['A2']!), contains('طبع 2026/11/26 05:09'), reason: 'بالشرطة المائلة — W2 يقلب «2026-11-26» بعد حرفٍ عربيّ');
    // الصفّ 3 فاصلٌ رفيع تحت شريط الرأس (٧ ديسمبر) ⇒ الفلاتر من الصفّ 4
    expect(c.containsKey('A3'), isFalse);
    expect(text(c['A4']!), 'الموظف: الكلّ');
    expect(style(c['A5']!), ReportXlsx.sWarn);
    final label = c.entries.firstWhere((e) => text(e.value) == 'الإيراد النقدي');
    expect(style(label.value), ReportXlsx.sSumLabel);
    expect(label.key[0], 'G', reason: 'البطاقة الأولى أقصى اليمين كالـPDF');
    final row = int.parse(label.key.substring(1));
    expect(text(c['${at(0)}${row + 1}']!), '2,920,000 د.ع');
    expect(style(c['${at(0)}${row + 1}']!), ReportXlsx.sSumGood);
    expect(style(c['${at(1)}${row + 1}']!), ReportXlsx.sSumBad);
    expect(style(c['${at(2)}${row + 1}']!), ReportXlsx.sSumWarn);
    expect(style(c['${at(3)}${row + 1}']!), ReportXlsx.sSumPlain);
  });

  test('٤ النصّ آمن: محارف العزل والتحكّم تُحذف، و< & " تُهرَّب وتعود كما هي', () {
    final fsi = String.fromCharCode(0x2068), pdi = String.fromCharCode(0x2069), bell = String.fromCharCode(7);
    final c = cells(build(data: [
      ['<b>&"x"', 'u', '', '$fsi${String.fromCharCode(0x2212)}5,000$pdi', '', 'd$bell', '1'],
    ])['xl/worksheets/sheet1.xml']!);
    final n = int.parse(c.entries.firstWhere((e) => text(e.value) == 'اسم المشترك').key.substring(1));
    expect(text(c['${at(0)}${n + 1}']!), '<b>&"x"');
    expect(num(c['${at(3)}${n + 1}']!), '-5000', reason: 'السالب المعزول من الشاشة رقمٌ سالب');
    expect(text(c['${at(5)}${n + 1}']!), 'd');
  });

  test('٥ تقريرٌ بلا صفوف: لا فلترة، وسطرٌ يقول ذلك؛ وخمسة أعمدة ⇒ طوليّ', () {
    final p = build(data: const [], columns: const ['التاريخ', 'البيان', 'مدين', 'دائن', 'الرصيد']);
    final sheet = p['xl/worksheets/sheet1.xml']!;
    expect(sheet.findAllElements('autoFilter'), isEmpty);
    expect(p['xl/workbook.xml']!.findAllElements('definedName').map((d) => d.getAttribute('name')), isNot(contains('_xlnm._FilterDatabase')));
    expect(cells(sheet).values.map(text), contains('لا بيانات بهذه الفلاتر'));
    expect(sheet.findAllElements('pageSetup').single.getAttribute('orientation'), 'portrait');
  });

  test('٦ أسماء الأعمدة بعد Z', () {
    expect([for (final i in [0, 25, 26, 51, 701, 702]) ReportXlsx.colName(i)], ['A', 'Z', 'AA', 'AZ', 'ZZ', 'AAA']);
  });

  test('٧ قيمة المال: الأرقام وحدها', () {
    expect(ReportXlsx.moneyValue('45000.0'), 45000);
    expect(ReportXlsx.moneyValue('12.5'), 12.5);
    expect(ReportXlsx.moneyValue('1,250,000'), 1250000);
    expect(ReportXlsx.moneyValue('45,000 د.ع'), isNull, reason: 'نصٌّ بعملة ⇒ يبقى نصّاً');
    expect(ReportXlsx.moneyValue(''), isNull);
    expect(ReportXlsx.countColumn(const [['07701'], ['12']], 0), isFalse, reason: 'صفرٌ أوّل ⇒ نصّ');
    expect(ReportXlsx.countColumn(const [[''], ['']], 0), isFalse);
  });

  // ٧ ديسمبر — «تصميم اجمل مثل الـpdf مرتبه كلش»
  test('١٠ التصميم كالـPDF: شريط الهويّة، الفلاتر شريطٌ فاتح، البطاقات بحدودٍ بيضاء، بلا شبكة، والنصّ الطويل يلتفّ بارتفاعه', () {
    const long = 'تفعيل باقة الذهبيّة 75 ميغا للمشترك مع تمديد ثلاثة أيّام بسبب انقطاع البرج وتعويض الأيّام كلّها';
    final p = build(
      data: [
        ['علي', 'sub1@x', '07701234567', '45000', '', '2026-11-26 09:00', '12'],
        ['زينب', 'sub2@x', '', '1000', '', long, '7'],
      ],
      summary: const [PdfStat('الإيراد النقدي', '2,920,000 د.ع', tone: PdfTone.good), PdfStat('الحركات', '46')],
    );
    final sheet = p['xl/worksheets/sheet1.xml']!;
    final c = cells(sheet);
    expect(sheet.findAllElements('sheetView').single.getAttribute('showGridLines'), '0', reason: 'صفحةٌ بيضاء والجدول وحده بحدوده');
    final st = p['xl/styles.xml']!;
    final xfs = st.findAllElements('cellXfs').single.findElements('xf').toList();
    final fonts = st.findAllElements('fonts').single.findElements('font').toList();
    final fills = st.findAllElements('fills').single.findElements('fill').toList();
    final borders = st.findAllElements('borders').single.findElements('border').toList();
    int attr(XmlElement e, String a) => int.parse(e.getAttribute(a)!);
    String? fillRgb(int s) => fills[attr(xfs[s], 'fillId')].findAllElements('fgColor').firstOrNull?.getAttribute('rgb');
    String? fontRgb(int s) => fonts[attr(xfs[s], 'fontId')].getElement('color')?.getAttribute('rgb');
    // الشريط: العنوان أبيض عريض والفترة فاتحة، كلاهما على لون الهويّة
    expect(style(c['A1']!), ReportXlsx.sTitle);
    expect(fillRgb(ReportXlsx.sTitle), 'FF103D2E');
    expect(fontRgb(ReportXlsx.sTitle), 'FFFFFFFF');
    expect(fonts[attr(xfs[ReportXlsx.sTitle], 'fontId')].getElement('b'), isNotNull);
    expect(style(c['A2']!), ReportXlsx.sBandSub);
    expect(fillRgb(ReportXlsx.sBandSub), 'FF103D2E');
    expect(text(c['A2']!), contains('طبع 2026/11/26 05:09'));
    expect(text(c['A2']!), isNot(contains('MyServices')), reason: 'كلمةٌ لاتينيّة آخر السطر تقلب ترتيبه بمعاينة الآيفون — الاسم بالتذييل');
    // الفلاتر شريطٌ فاتح و«ناقص» بلون التنبيه — بعد سطرٍ فاصل
    final chip = c.entries.firstWhere((e) => text(e.value) == 'الموظف: الكلّ');
    expect(style(chip.value), ReportXlsx.sChip);
    expect(fillRgb(ReportXlsx.sChip), 'FFF0F4F2');
    expect(style(c.entries.firstWhere((e) => (text(e.value) ?? '').startsWith('ناقص')).value), ReportXlsx.sWarn);
    // البطاقات بحدودٍ بيضاء عريضة (فاصلٌ كبطاقات الـPDF)
    for (final s in [ReportXlsx.sSumLabel, ReportXlsx.sSumGood, ReportXlsx.sSumPlain]) {
      final b = borders[attr(xfs[s], 'borderId')];
      expect(b.getElement('left')!.getAttribute('style'), 'medium');
      expect(b.getElement('left')!.getElement('color')!.getAttribute('rgb'), 'FFFFFFFF');
    }
    // النصّ يلتفّ يميناً بحاشية، والأرقام يميناً بحاشية
    for (final s in [ReportXlsx.sText, ReportXlsx.sTextZ, ReportXlsx.sTextLtr]) {
      final a = xfs[s].getElement('alignment')!;
      expect([a.getAttribute('horizontal'), a.getAttribute('wrapText'), a.getAttribute('indent')], ['right', '1', '1'], reason: 'النمط $s');
    }
    expect(xfs[ReportXlsx.sMoney].getElement('alignment')!.getAttribute('indent'), '1');
    // ارتفاع صفّ الجدول: سطرٌ واحد 20، والوصف الطويل بعدد سطوره بعرض عموده
    final rowsEl = {for (final r in sheet.findAllElements('row')) int.parse(r.getAttribute('r')!): r};
    final n = int.parse(c.entries.firstWhere((e) => text(e.value) == 'اسم المشترك').key.substring(1));
    expect(rowsEl[n + 1]!.getAttribute('ht'), '20.0');
    final widths = {for (final col in sheet.findAllElements('col')) int.parse(col.getAttribute('min')!): double.parse(col.getAttribute('width')!)};
    final wDate = widths[ReportXlsx.slot(5, cols.length) + 1]!;
    final lines = ReportXlsx.lines(long, wDate);
    expect(lines, greaterThan(1), reason: 'نصٌّ بطول ${long.length} في عمودٍ عرضه $wDate');
    expect(double.parse(rowsEl[n + 2]!.getAttribute('ht')!), 15.0 * lines + 5);
    expect(rowsEl[n + 2]!.getAttribute('customHeight'), '1');
  });

  test('١١ سطور النصّ الملتفّ: تقديرٌ يزيد ولا ينقص', () {
    expect(ReportXlsx.lines('x' * 10, 50), 1);
    expect(ReportXlsx.lines('x' * 47, 50), 1);
    expect(ReportXlsx.lines('x' * 48, 50), 2);
    expect(ReportXlsx.lines('x' * 100, 50), 3);
    expect(ReportXlsx.lines('abcdefg', 5), 2, reason: 'أضيق عمودٍ يتّسع لستّة أحرفٍ على الأقلّ');
    expect(ReportXlsx.lines('', 10), 1);
  });

  test('٨ الاسم أوّلاً يميناً: الرأس والصفوف معكوسةٌ مرئيّاً، والخلايا مرتّبة، وسطور الرأس مدموجةٌ يميناً', () {
    final p = build(summary: const [PdfStat('الإيراد النقدي', '2,920,000 د.ع', tone: PdfTone.good), PdfStat('الحركات', '46')]);
    final sheet = p['xl/worksheets/sheet1.xml']!;
    final rowsEl = sheet.findAllElements('row').toList();
    final headRow = rowsEl.firstWhere((r) => r.findElements('c').any((c) => text(c) == 'اسم المشترك'));
    expect([for (final c in headRow.findElements('c')) text(c)], cols.reversed.toList(), reason: 'من اليسار: المشتركون … اسم المشترك');
    expect([for (final c in headRow.findElements('c')) c.getAttribute('r')![0]], ['A', 'B', 'C', 'D', 'E', 'F', 'G']);
    final first = rowsEl[rowsEl.indexOf(headRow) + 1];
    expect(text(first.findElements('c').last), 'علي', reason: 'اسم المشترك آخر خليّةٍ في صفّه (أقصى اليمين)');
    // Excel يرفض صفّاً خلاياه غير مرتّبة — كلّ صفٍّ بأعمدةٍ صاعدة
    for (final r in rowsEl) {
      final nums = [for (final c in r.findElements('c')) colNum(c.getAttribute('r')!)];
      expect(nums, [...nums]..sort(), reason: 'الصفّ ${r.getAttribute('r')}');
      expect(nums.toSet().length, nums.length);
    }
    final merges = [for (final m in sheet.findAllElements('mergeCell')) m.getAttribute('ref')];
    expect(merges, containsAll(['A1:G1', 'A2:G2', 'A4:G4', 'A5:G5']), reason: 'العنوان والفترة والفلاتر بعرض الجدول (الصفّ 3 فاصل)');
    final mc = sheet.findAllElements('mergeCells').single;
    expect(int.parse(mc.getAttribute('count')!), mc.findElements('mergeCell').length);
    final foot = cells(sheet).entries.firstWhere((e) => (text(e.value) ?? '').startsWith('عدد الصفوف'));
    expect(merges, contains('A${foot.key.substring(1)}:G${foot.key.substring(1)}'));
    final styles = p['xl/styles.xml']!.findAllElements('cellXfs').single.findElements('xf').toList();
    String? h(int s) => styles[s].getElement('alignment')?.getAttribute('horizontal');
    for (final s in [ReportXlsx.sTitle, ReportXlsx.sMuted, ReportXlsx.sWarn, ReportXlsx.sFoot, ReportXlsx.sText, ReportXlsx.sTextZ]) {
      expect(h(s), 'right', reason: 'ورقةٌ من اليسار تحاذي النصّ يساراً — النمط $s يميناً صراحةً');
    }
    final n = int.parse(headRow.getAttribute('r')!);
    expect(sheet.findAllElements('selection').single.getAttribute('activeCell'), 'G${n + 1}', reason: 'المؤشّر على أوّل اسم');
    // العرض يتبع عموده: عمود التاريخ (منطقيّاً 5 ⇒ B) أعرض من عمود اليوزر (1 ⇒ F)
    final widths = {for (final c in sheet.findAllElements('col')) int.parse(c.getAttribute('min')!): double.parse(c.getAttribute('width')!)};
    expect(widths[colNum(at(5))]!, greaterThan(widths[colNum(at(1))]!));
  });

  test('٩ جدولٌ ضيّق يتّسع لأطول سطرٍ في رأسه — لا يُقصّ أوّل السطر يساراً', () {
    final long = 'الشركات: ${List.filled(12, 'شركة الاختبار').join('، ')}';
    final p = parts(ReportXlsx.build(
      title: 'الباقات',
      details: [long],
      columns: const ['الباقة', 'العدد'],
      rows: const [
        ['ذهبيّة', '3'],
      ],
      printedAt: DateTime(2026, 12, 7),
    ));
    final sheet = p['xl/worksheets/sheet1.xml']!;
    final total = sheet.findAllElements('col').fold<double>(0, (a, c) => a + double.parse(c.getAttribute('width')!));
    expect(total, greaterThanOrEqualTo(long.runes.length.toDouble()), reason: 'مجموع العرض ≥ طول السطر');
    expect([for (final m in sheet.findAllElements('mergeCell')) m.getAttribute('ref')], contains('A4:B4'));
    final one = parts(ReportXlsx.build(title: 'عنوانٌ طويلٌ لتقريرٍ بعمودٍ واحد', columns: const ['الباقة'], rows: const [
      ['x'],
    ]))['xl/worksheets/sheet1.xml']!;
    expect(one.findAllElements('mergeCells'), isEmpty, reason: 'عمودٌ واحد ⇒ لا دمج');
    expect(double.parse(one.findAllElements('col').single.getAttribute('width')!), greaterThan(30), reason: 'ويتّسع للعنوان');
  });
}
