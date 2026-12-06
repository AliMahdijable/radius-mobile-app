import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'pdf_kit.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

/// ملفّ Excel حقيقيّ (xlsx) للتقارير — ٢٦ نوفمبر (المالك بعد تصميم الـPDF: «والاكسل هم رتبته بالتقارير؟»).
///
/// كان زرّ «Excel» يكتب CSV: يفتحه Excel من اليسار بلا تنسيق، والمبالغ بلا فواصل، والهاتف «07701234567» يفقد صفره الأوّل. الآن ورقةٌ
/// بنفس ترتيب الـPDF (الاسم يميناً — انظر ٧ ديسمبر أدناه): العنوان والفترة ووقت الطباعة، الفلاتر سطراً سطراً («ناقص» بلون التنبيه)، بطاقات الشاشة
/// ([PdfStat] كما هي — لا يُجمع عمود)، رأس الجدول بلون الهويّة وفلترته، أعمدة المال أرقامٌ حقيقيّة بفواصل (السالب أحمر)، والعدّ أرقام،
/// وما سواهما نصٌّ كما هو. والطباعة منه: أفقيّ من ستّة أعمدة، بعرض الصفحة، ورأس الجدول يتكرّر.
///
/// المحتوى نفسه ما على الشاشة حرفاً ([ReportExportActions] تمرّر الصفوف المفلترة كاملة) — التصميم وحده تغيّر.
///
/// ٧ ديسمبر (المالك مع صورة «حركات التسوية» على الآيفون: «الـpdf والواتساب والاكسل وحّد الكل مثل الويب ان يكون البند او الاسم هو
/// الاول حقل»): الأعمدة تُكتب بترتيبها المرئيّ في ورقةٍ من اليسار — العمود الأوّل («الاسم أو البند») آخر عمودٍ في الورقة، أقصى اليمين
/// ([slot]). كانت ورقةً من اليمين (rightToLeft) والعمود الأوّل في A: يحترمها Excel، لكنّ معاينة الآيفون (الملفّات، واتساب، البريد) تتجاهلها
/// فترسم A يساراً ويقع الاسم آخر الأعمدة. الآن الترتيب نفسه في كلّ برنامج: الاسم يميناً كالـPDF والموقع، والنصّ العربيّ محاذىً يميناً،
/// وسطور الرأس مدموجةٌ بعرض الجدول.
///
/// ٧ ديسمبر — «تصميم اجمل مثل الـpdf مرتبه كلش»: شريط العنوان بلون الهويّة (العنوان أبيض عريض، والفترة ووقت الطباعة تحته بلونٍ
/// فاتح) كرأس الـPDF، الفلاتر شريطٌ فاتح (و«ناقص» بلون التنبيه)، البطاقات منفصلةٌ بحدودٍ بيضاء، الورقة بلا خطوط شبكة (الجدول وحده
/// بحدوده)، النصّ الطويل يلتفّ داخل خليّته وارتفاع الصفّ منه ([lines]) — لا نصّ يُقصّ — وحاشيةٌ يمنى لكلّ خليّة، وفواصل رفيعة بين
/// الأقسام. القيم والأعمدة كما هي حرفاً — التصميم وحده.
class ReportXlsx {
  ReportXlsx._();

  static const mime = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

  // أنماط الخلايا — فهارس cellXfs في [_stylesXml] بالترتيب نفسه.
  static const sTitle = 1, sMuted = 2, sWarn = 3, sHead = 4, sText = 5, sTextZ = 6, sMoney = 7, sMoneyZ = 8, sMoneyDec = 9,
      sMoneyDecZ = 10, sCount = 11, sCountZ = 12, sSumLabel = 13, sSumPlain = 14, sSumGood = 15, sSumBad = 16, sSumWarn = 17, sFoot = 18,
      sTextLtr = 19, sTextLtrZ = 20, sBandSub = 21, sChip = 22;

  static final _int = RegExp(r'^-?\d+$');
  static final _num = RegExp(r'^-?\d+(\.\d+)?$');
  static final _count = RegExp(r'^(0|-?[1-9]\d{0,8})$');
  static final _minus = String.fromCharCode(0x2212);
  static final _isoDate = RegExp(r'\b(\d{4})-(\d{2})-(\d{2})\b');

  /// سطور الرأس (العنوان، الفترة، الفلاتر، البطاقات): التاريخ بشرطةٍ بعد حرفٍ عربيّ تنقلب أجزاؤه في Excel كما في المتصفّح (قاعدة
  /// W2: «2026-11-01» ⇒ «01-11-2026») — بالشرطة المائلة يبقى رقماً واحداً («2026/11/01»)، كما يكتبه الموقع. خلايا الجدول كما هي.
  static String headText(String s) => PdfKit.isArabic(s) ? s.replaceAllMapped(_isoDate, (m) => '${m[1]}/${m[2]}/${m[3]}') : s;

  /// اسم العمود: 0 ⇒ A، 25 ⇒ Z، 26 ⇒ AA.
  static String colName(int i) {
    var n = i + 1;
    var s = '';
    while (n > 0) {
      final r = (n - 1) % 26;
      s = String.fromCharCode(65 + r) + s;
      n = (n - 1) ~/ 26;
    }
    return s;
  }

  /// نصٌّ صالحٌ داخل XML: بلا محارف الاتّجاه (لا شكل لها) ولا محارف التحكّم الممنوعة في XML.
  static String clean(String s) => String.fromCharCodes(PdfKit.plain(s).runes.where((r) =>
      r == 9 || r == 10 || r == 13 || (r >= 32 && r != 0xFFFE && r != 0xFFFF && (r < 0xD800 || r > 0xDFFF))));

  static String _esc(String s) =>
      clean(s).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

  /// قيمة عمود المال رقماً — «45000.0» و«-125,000» و«−5000» ⇒ رقم؛ غير ذلك (نصّ، فارغ) ⇒ null فيبقى نصّاً كما هو.
  static num? moneyValue(String raw) {
    final s = PdfKit.plain(raw).trim().replaceAll(',', '').replaceAll(_minus, '-');
    if (s.isEmpty || !_num.hasMatch(s)) return null;
    if (_int.hasMatch(s)) return int.tryParse(s);
    final d = double.tryParse(s);
    if (d == null) return null;
    return d == d.roundToDouble() && d.abs() < 9e15 ? d.toInt() : d;
  }

  /// عمود عدٍّ: كلّ قيمه أعدادٌ صحيحة بلا صفرٍ أوّل (لا هاتف «0770…» ولا رمزٌ طويل) ⇒ أرقامٌ تُجمع في Excel.
  static bool countColumn(List<List<String>> rows, int i) {
    var any = false;
    for (final r in rows) {
      final v = i < r.length ? PdfKit.plain(r[i]).trim() : '';
      if (v.isEmpty) continue;
      if (!_count.hasMatch(v)) return false;
      any = true;
    }
    return any;
  }

  static int _len(String s) => clean(s).runes.length;

  /// موضع العمود المنطقيّ [c] في الورقة (من [n] عموداً): الأوّل في آخر عمود — أقصى اليمين في كلّ برنامج، كـ[ReportPdf.drawOrder].
  static int slot(int c, int n) => n - 1 - c;

  /// كم سطراً يأخذ النصّ [s] حين يلتفّ في عمودٍ عرضه [width] (بوحدة عرض الحرف) — تقديرٌ يميل للزيادة (فاصل الكلمات يترك فراغاً
  /// آخر السطر) فلا يُقصّ سطر. ارتفاع صفّ الجدول منه.
  static int lines(String s, double width) {
    final room = (width - 3).floor();
    final cap = room < 6 ? 6 : room;
    final n = _len(s);
    return n <= cap ? 1 : (n + cap - 1) ~/ cap;
  }

  static Uint8List build({
    required String title,
    String? subtitle,
    List<String> details = const [],
    required List<String> columns,
    required List<List<String>> rows,
    List<bool>? money,
    List<PdfStat> summary = const [],
    DateTime? printedAt,
    String sheetName = 'التقرير',
  }) {
    final at = printedAt ?? DateTime.now();
    final n = columns.isEmpty ? 1 : columns.length;
    final isMoney = [for (var i = 0; i < columns.length; i++) money != null && i < money.length && money[i]];
    final isCount = [for (var i = 0; i < columns.length; i++) !isMoney[i] && countColumn(rows, i)];
    final widths = List<double>.filled(n, 8);
    void fit(int c, int chars, {double cap = 50}) {
      if (c >= widths.length) return;
      final w = (chars * 1.1 + 2).clamp(8, cap).toDouble();
      if (w > widths[c]) widths[c] = w;
    }

    var r = 0;
    String cellText(int c, String v, int s) => '<c r="${colName(c)}$r" s="$s" t="inlineStr"><is><t xml:space="preserve">${_esc(v)}</t></is></c>';
    String cellNum(int c, num v, int s) => '<c r="${colName(c)}$r" s="$s"><v>$v</v></c>';
    // الصفوف تُجمع ثمّ تُكتب بعد أن يستقرّ عرض الأعمدة: ارتفاع صفّ الجدول من أطول نصٍّ فيه يلتفّ بعرض عموده ([wrap] = (العمود
    // المنطقيّ، النصّ)) — كالـPDF، لا نصّ يُقصّ.
    final rowsOut = <({int r, String cells, double? ht, List<(int, String)>? wrap})>[];
    void row(String cells, {double? ht, List<(int, String)>? wrap}) => rowsOut.add((r: r, cells: cells, ht: ht, wrap: wrap));

    // سطورٌ نصّها بعرض الجدول كلّه، محاذىً يميناً (خليّة A أوّل المدموج): العنوان والفترة والفلاتر و«لا بيانات» والعدد. [need] أعرضها
    // بوحدة عرض العمود — الجدول لا يضيق عنه (أدناه).
    final spans = <int>[];
    var need = 0.0;
    void span(String text, int style, {double k = 1.05, double? ht}) {
      spans.add(r);
      final w = _len(text) * k + 2;
      if (w > need) need = w;
      row(cellText(0, text, style), ht: ht);
    }

    // ── شريط الرأس بلون الهويّة (كالـPDF): العنوان، ثمّ الفترة ووقت الطباعة؛ ثمّ الفلاتر شريطاً فاتحاً سطراً سطراً
    r++;
    span(headText(title), sTitle, k: 1.6, ht: 32);
    r++;
    // بلا «MyServices Pro» هنا (كشريط الـPDF؛ الاسم بتذييل الطباعة): كلمةٌ لاتينيّة آخر سطرٍ عربيّ تقلب ترتيبه بمعاينة الآيفون
    span(headText([if ((subtitle ?? '').trim().isNotEmpty) subtitle!.trim(), tl('طبع {0}', [PdfKit.stamp(at)])].join('  ·  ')), sBandSub, ht: 20);
    r++;
    row('', ht: 6);
    for (final d in details) {
      if (d.trim().isEmpty) continue;
      r++;
      span(headText(d.trim()), RegExp(r'^(ناقص|خارج)').hasMatch(d.trim()) ? sWarn : sChip, ht: 20);
    }
    // ── بطاقات الشاشة: صفّ العناوين ثمّ صفّ القيم، [n] بطاقةً في الصفّ، بينها حدودٌ بيضاء
    if (summary.isNotEmpty) {
      r++;
      row('', ht: 8);
      for (var i = 0; i < summary.length; i += n) {
        final chunk = summary.sublist(i, i + n > summary.length ? summary.length : i + n);
        r++;
        // البطاقة الأولى أقصى اليمين، والخلايا تُكتب بترتيب أعمدتها (Excel يرفض صفّاً بخلايا غير مرتّبة)
        row([for (var j = chunk.length - 1; j >= 0; j--) cellText(slot(j, n), headText(chunk[j].label), sSumLabel)].join(), ht: 22);
        r++;
        row([
          for (var j = chunk.length - 1; j >= 0; j--)
            cellText(
                slot(j, n),
                headText(chunk[j].value),
                switch (chunk[j].tone) {
                  PdfTone.good => sSumGood,
                  PdfTone.bad => sSumBad,
                  PdfTone.warn => sSumWarn,
                  PdfTone.plain => sSumPlain,
                }),
        ].join(), ht: 28);
        for (var j = 0; j < chunk.length; j++) {
          fit(j, _len(chunk[j].label), cap: 30);
          fit(j, _len(chunk[j].value) + 2, cap: 30);
        }
      }
    }
    r++;
    row('', ht: 10);
    // ── الجدول: الرأس بلون الهويّة، ثمّ الصفوف بتناوب
    r++;
    final head = r;
    row([for (var c = columns.length - 1; c >= 0; c--) cellText(slot(c, n), columns[c], sHead)].join(), ht: 30);
    for (var c = 0; c < columns.length; c++) {
      fit(c, (_len(columns[c]) * 0.9).round() + 2, cap: 24);
    }
    for (var i = 0; i < rows.length; i++) {
      final z = i.isOdd;
      final cells = StringBuffer();
      final wrap = <(int, String)>[];
      r++;
      for (var c = columns.length - 1; c >= 0; c--) {
        final raw = c < rows[i].length ? rows[i][c] : '';
        if (PdfKit.plain(raw).trim().isEmpty) {
          // خليّةٌ فارغة بنمط صفّها (حدودٌ وتناوب) — بلا خطوط الشبكة كانت ثقباً أبيض وسط الجدول (f8، ٧ ديسمبر)
          cells.write('<c r="${colName(slot(c, n))}$r" s="${z ? sTextZ : sText}"/>');
          continue;
        }
        final m = isMoney[c] ? moneyValue(raw) : null;
        if (m != null) {
          final dec = m is double;
          cells.write(cellNum(slot(c, n), m, dec ? (z ? sMoneyDecZ : sMoneyDec) : (z ? sMoneyZ : sMoney)));
          if (i < 1000) fit(c, PdfKit.amount(m).length + 2);
        } else if (isCount[c]) {
          cells.write(cellNum(slot(c, n), int.parse(PdfKit.plain(raw).trim()), z ? sCountZ : sCount));
          if (i < 1000) fit(c, raw.trim().length + 2);
        } else {
          // بلا حرفٍ عربيّ (تاريخ، يوزر، هاتف) ⇒ قراءةٌ من اليسار: «2026-11-26 09:00» لا ينقلب في الورقة اليمنى
          final ltr = !PdfKit.isArabic(raw);
          cells.write(cellText(slot(c, n), raw.trim(), ltr ? (z ? sTextLtrZ : sTextLtr) : (z ? sTextZ : sText)));
          wrap.add((c, raw.trim()));
          if (i < 1000) fit(c, _len(raw.trim()));
        }
      }
      row(cells.toString(), wrap: wrap);
    }
    final last = r;
    if (rows.isEmpty) {
      r++;
      span(tl('لا بيانات بهذه الفلاتر'), sMuted, ht: 22);
    }
    r++;
    row('', ht: 6);
    r++;
    span(tl('عدد الصفوف: {0}', [rows.length]), sFoot, ht: 18);
    // السطور المدموجة محاذاةٌ يميناً: جدولٌ أضيق من أطولها يقصّ أوّلها يساراً (Excel يقصّ المدموج، ومعاينة الآيفون عند حافّة الورقة)
    // ⇒ يتّسع الجدول لها، والفرق على الأعمدة بنسبها.
    final total = widths.fold<double>(0, (a, b) => a + b);
    if (need > total) {
      for (var c = 0; c < n; c++) {
        widths[c] = (widths[c] * need / total).clamp(8, 255).toDouble();
      }
    }
    // الصفوف بعرضها الأخير: صفّ الجدول بارتفاع أطول نصٍّ ملتفٍّ فيه (سطرٌ واحد ⇒ 20)
    final out = StringBuffer();
    for (final x in rowsOut) {
      var ht = x.ht;
      final wrap = x.wrap;
      if (wrap != null) {
        var most = 1;
        for (final (c, s) in wrap) {
          final l = lines(s, widths[c]);
          if (l > most) most = l;
        }
        ht = most > 1 ? 15.0 * most + 5 : 20;
      }
      out.write('<row r="${x.r}"${ht == null ? '' : ' ht="$ht" customHeight="1"'}>${x.cells}</row>');
    }

    final lastCol = colName(n - 1);
    final filter = rows.isEmpty ? null : 'A$head:$lastCol$last';
    final quoted = "'${sheetName.replaceAll("'", "''")}'";
    final wide = columns.length >= 6;
    final sheet = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
          'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">')
      ..write('<sheetPr><pageSetUpPr fitToPage="1"/></sheetPr>')
      ..write('<dimension ref="A1:$lastCol$r"/>')
      // ورقةٌ من اليسار والأعمدة بترتيبها المرئيّ ([slot]) — المؤشّر على أوّل خليّةٍ في عمود الاسم
      // بلا خطوط شبكة: الصفحة بيضاء والجدول وحده بحدوده، كالـPDF
      ..write('<sheetViews><sheetView showGridLines="0" workbookViewId="0"><selection activeCell="$lastCol${head + 1}" sqref="$lastCol${head + 1}"/></sheetView></sheetViews>')
      ..write('<sheetFormatPr defaultRowHeight="20"/>')
      ..write('<cols>${[for (var p = 0; p < n; p++) '<col min="${p + 1}" max="${p + 1}" width="${widths[slot(p, n)].toStringAsFixed(1)}" customWidth="1"/>'].join()}</cols>')
      ..write('<sheetData>$out</sheetData>')
      ..write(filter == null ? '' : '<autoFilter ref="$filter"/>')
      ..write(n < 2 ? '' : '<mergeCells count="${spans.length}">${[for (final s in spans) '<mergeCell ref="A$s:$lastCol$s"/>'].join()}</mergeCells>')
      ..write('<pageMargins left="0.4" right="0.4" top="0.5" bottom="0.6" header="0.3" footer="0.3"/>')
      ..write('<pageSetup paperSize="9" orientation="${wide ? 'landscape' : 'portrait'}" fitToWidth="1" fitToHeight="0"/>')
      ..write('<headerFooter><oddFooter>${_esc('&Lصفحة &P من &N&R${PdfKit.appName}')}</oddFooter></headerFooter>')
      ..write('</worksheet>');

    final workbook = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<bookViews><workbookView xWindow="0" yWindow="0" windowWidth="28800" windowHeight="16000"/></bookViews>'
        '<sheets><sheet name="${_esc(sheetName)}" sheetId="1" r:id="rId1"/></sheets>'
        '<definedNames>'
        '${filter == null ? '' : '<definedName name="_xlnm._FilterDatabase" localSheetId="0" hidden="1">${_esc(quoted)}!\$A\$$head:\$$lastCol\$$last</definedName>'}'
        '<definedName name="_xlnm.Print_Titles" localSheetId="0">${_esc(quoted)}!\$$head:\$$head</definedName>'
        '</definedNames>'
        '</workbook>';

    final created = at.toUtc().toIso8601String().split('.').first;
    final parts = <String, String>{
      '[Content_Types].xml': '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
          '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
          '<Default Extension="xml" ContentType="application/xml"/>'
          '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
          '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
          '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
          '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>'
          '<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>'
          '</Types>',
      '_rels/.rels': '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
          '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>'
          '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>'
          '</Relationships>',
      'docProps/core.xml': '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
          'xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" '
          'xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">'
          '<dc:title>${_esc(title)}</dc:title><dc:creator>${PdfKit.appName}</dc:creator>'
          '<dcterms:created xsi:type="dcterms:W3CDTF">${created}Z</dcterms:created>'
          '</cp:coreProperties>',
      'docProps/app.xml': '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties">'
          '<Application>${PdfKit.appName}</Application></Properties>',
      'xl/workbook.xml': workbook,
      'xl/_rels/workbook.xml.rels': '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
          '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
          '</Relationships>',
      'xl/styles.xml': _stylesXml,
      'xl/worksheets/sheet1.xml': sheet.toString(),
    };
    final archive = Archive();
    parts.forEach((name, xml) => archive.addFile(ArchiveFile.string(name, xml)));
    return ZipEncoder().encodeBytes(archive);
  }

  static String _font(double sz, String rgb, {bool b = false}) =>
      '<font>${b ? '<b/>' : ''}<sz val="$sz"/><color rgb="$rgb"/><name val="Arial"/><family val="2"/></font>';
  static String _fill(String rgb) => '<fill><patternFill patternType="solid"><fgColor rgb="$rgb"/><bgColor indexed="64"/></patternFill></fill>';
  static String _border(String rgb, {String style = 'thin'}) =>
      '<border><left style="$style"><color rgb="$rgb"/></left><right style="$style"><color rgb="$rgb"/></right>'
      '<top style="$style"><color rgb="$rgb"/></top><bottom style="$style"><color rgb="$rgb"/></bottom><diagonal/></border>';
  static String _xf(int numFmt, int font, int fill, int border, {String align = ''}) =>
      '<xf numFmtId="$numFmt" fontId="$font" fillId="$fill" borderId="$border" xfId="0"'
      '${numFmt > 0 ? ' applyNumberFormat="1"' : ''}${font > 0 ? ' applyFont="1"' : ''}${fill > 0 ? ' applyFill="1"' : ''}'
      '${border > 0 ? ' applyBorder="1"' : ''}${align.isEmpty ? '/>' : ' applyAlignment="1"><alignment $align/></xf>'}';

  /// الخطوط: 0 عاديّ، 1 العنوان (أبيض على الهويّة)، 2 باهت، 3 رأس الجدول، 4 عنوان البطاقة، 5–8 قيمة البطاقة (عاديّ/جيّد/سيّئ/تنبيه)،
  /// 9 «ناقص»، 10 الفترة على الشريط. التعبئة: 2 الهويّة، 3 التناوب، 4 أخضر، 5 أحمر، 6 تنبيه، 7 الفلاتر. الحدود: 1 فاتح، 2 الهويّة،
  /// 3 أبيض عريض (فاصل البطاقات). المحاذاة يميناً بحاشية (indent) والنصّ يلتفّ — ورقةٌ من اليسار تحاذي النصّ يساراً بلاها.
  static final _stylesXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<numFmts count="2"><numFmt numFmtId="164" formatCode="#,##0;[Red]-#,##0"/><numFmt numFmtId="165" formatCode="#,##0.00;[Red]-#,##0.00"/></numFmts>'
      '<fonts count="11">'
      '${_font(11, 'FF15201A')}${_font(16, 'FFFFFFFF', b: true)}${_font(10, 'FF5A6861')}${_font(11, 'FFFFFFFF', b: true)}'
      '${_font(10, 'FF5A6861', b: true)}${_font(13, 'FF15201A', b: true)}${_font(13, 'FF12704A', b: true)}${_font(13, 'FFB42318', b: true)}'
      '${_font(13, 'FF8A5300', b: true)}${_font(10, 'FF8A5300', b: true)}${_font(10.5, 'FFCFE6DA')}'
      '</fonts>'
      '<fills count="8"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>'
      '${_fill('FF103D2E')}${_fill('FFF4F8F6')}${_fill('FFE5F3EB')}${_fill('FFFDECEA')}${_fill('FFFFF4DE')}${_fill('FFF0F4F2')}</fills>'
      '<borders count="4"><border><left/><right/><top/><bottom/><diagonal/></border>${_border('FFD3DDD7')}${_border('FF103D2E')}'
      '${_border('FFFFFFFF', style: 'medium')}</borders>'
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
      '<cellXfs count="23">'
      '${_xf(0, 0, 0, 0)}' // 0
      '${_xf(0, 1, 2, 0, align: 'horizontal="right" vertical="center" indent="1"')}' // 1 العنوان — أبيض على شريط الهويّة
      '${_xf(0, 2, 0, 0, align: 'horizontal="right" vertical="center" indent="1"')}' // 2 باهت («لا بيانات»)
      '${_xf(0, 9, 6, 0, align: 'horizontal="right" vertical="center" indent="1"')}' // 3 «ناقص»
      '${_xf(0, 3, 2, 2, align: 'horizontal="center" vertical="center" wrapText="1"')}' // 4 رأس الجدول
      '${_xf(0, 0, 0, 1, align: 'horizontal="right" vertical="center" wrapText="1" indent="1"')}' // 5 نصّ (عربيّ — يميناً، يلتفّ)
      '${_xf(0, 0, 3, 1, align: 'horizontal="right" vertical="center" wrapText="1" indent="1"')}' // 6 نصّ متناوب
      '${_xf(164, 0, 0, 1, align: 'horizontal="right" vertical="center" indent="1"')}' // 7 مال
      '${_xf(164, 0, 3, 1, align: 'horizontal="right" vertical="center" indent="1"')}' // 8 مال متناوب
      '${_xf(165, 0, 0, 1, align: 'horizontal="right" vertical="center" indent="1"')}' // 9 مال بكسور
      '${_xf(165, 0, 3, 1, align: 'horizontal="right" vertical="center" indent="1"')}' // 10 مال بكسور متناوب
      '${_xf(3, 0, 0, 1, align: 'horizontal="right" vertical="center" indent="1"')}' // 11 عدد
      '${_xf(3, 0, 3, 1, align: 'horizontal="right" vertical="center" indent="1"')}' // 12 عدد متناوب
      '${_xf(0, 4, 3, 3, align: 'horizontal="center" vertical="center" wrapText="1"')}' // 13 عنوان البطاقة
      '${_xf(0, 5, 3, 3, align: 'horizontal="center" vertical="center"')}' // 14 قيمة عاديّة
      '${_xf(0, 6, 4, 3, align: 'horizontal="center" vertical="center"')}' // 15 جيّدة
      '${_xf(0, 7, 5, 3, align: 'horizontal="center" vertical="center"')}' // 16 سيّئة
      '${_xf(0, 8, 6, 3, align: 'horizontal="center" vertical="center"')}' // 17 تنبيه
      '${_xf(0, 2, 0, 0, align: 'horizontal="right" vertical="center" indent="1"')}' // 18 التذييل
      '${_xf(0, 0, 0, 1, align: 'horizontal="right" vertical="center" readingOrder="1" wrapText="1" indent="1"')}' // 19 نصٌّ لاتينيّ (من اليسار)
      '${_xf(0, 0, 3, 1, align: 'horizontal="right" vertical="center" readingOrder="1" wrapText="1" indent="1"')}' // 20 نصٌّ لاتينيّ متناوب
      '${_xf(0, 10, 2, 0, align: 'horizontal="right" vertical="center" indent="1"')}' // 21 الفترة ووقت الطباعة على الشريط
      '${_xf(0, 2, 7, 0, align: 'horizontal="right" vertical="center" indent="1"')}' // 22 الفلاتر — شريطٌ فاتح
      '</cellXfs>'
      '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>'
      '</styleSheet>';
}
