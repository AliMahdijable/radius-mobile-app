import 'dart:io';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart' show XFile;

import '../../../core/util/format.dart';
import '../../../theme/colors.dart';
import '../../../theme/look.dart';
import '../../../theme/spacing.dart';
import '../../../core/widgets/print_feedback.dart';
import '../../../services/file_share.dart';
import '../../../services/pdf_kit.dart';
import '../../../services/report_xlsx.dart';
import '../../../services/print_output.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';

export '../../../services/pdf_kit.dart' show PdfStat, PdfTone;

/// ================================================================
/// Report export — CSV/Excel + PDF/Print للتقارير.
///
/// النمط: كل شاشة تقرير تُعطي:
///   * عنوان (للـPDF)
///   * تسميات الأعمدة (List<String>)
///   * صفوف كـ List<List<String>> (كل صف قيم بنفس ترتيب الأعمدة)
///
/// الأزرار تولّد الملف مؤقتاً وتفتح shareSheet — Excel يفتح CSV مباشرة.
/// الطباعة تفتح نافذة الطباعة عبر [PrintOutput] (A4، بلا الطابعة المباشرة).
///
/// نُبقي حد أعلى معقول (5000 صف) — الصفحة تعرض ضمن pagination لكن
/// التصدير يشمل الـfiltered set كامل.
/// ================================================================

class ReportExportBar extends StatefulWidget {
  const ReportExportBar({
    super.key,
    required this.title,
    required this.columns,
    required this.rows,
    this.fileNameBase = 'report',
    this.subtitle,
    this.columnWeights,
    this.details = const [],
  });

  /// سطور الفلاتر المختارة تحت العنوان (٢٢ نوفمبر — المالك: «من يختار فلاتر … ويطبع أو ينقر إكسل أو PDF يطلع على حسب الفلاتر»):
  /// الملفّ يقول ما فيه وما نقص منه.
  final List<String> details;

  /// يُستعمل في رأس PDF + اسم الملف.
  final String title;
  final String? subtitle;
  final List<String> columns;
  final List<List<String>> rows;

  /// اسم الملف (بدون امتداد + بدون timestamp — نضيفه تلقائياً).
  final String fileNameBase;

  /// أوزان عرض أعمدة PDF (اختياري). طوله يساوي عدد الأعمدة، ومجموعه غير
  /// ملزَم يتساوى مع أي رقم — الأوزان نسبية. لو null، كل الأعمدة تأخذ
  /// نفس العرض (flex=1). المطلب 2026-07-12: اسم/يوزر/وصف أوسع، نوع/منفّذ أضيق.
  final List<double>? columnWeights;

  @override
  State<ReportExportBar> createState() => _ReportExportBarState();
}

class _ReportExportBarState extends State<ReportExportBar> {
  String get title => widget.title;
  String? get subtitle => widget.subtitle;
  List<String> get columns => widget.columns;
  List<List<String>> get rows => widget.rows;
  String get fileNameBase => widget.fileNameBase;
  List<double>? get columnWeights => widget.columnWeights;
  List<String> get details => widget.details;

  bool get _hasData => rows.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _IconBtn(
          icon: LucideIcons.fileSpreadsheet300,
          tooltip: tl('تصدير Excel'),
          color: const Color(0xFF14B8A6),
          enabled: _hasData,
          onTap: () => _exportCsv(context),
        ),
        const SizedBox(width: 6),
        _IconBtn(
          icon: LucideIcons.printer300,
          tooltip: tl('طباعة PDF'),
          color: const Color(0xFF3B82F6),
          enabled: _hasData,
          onTap: () => _printPdf(context),
        ),
      ],
    );
  }

  Future<void> _exportCsv(BuildContext context) => ReportExportActions.csv(
        context,
        title: title,
        subtitle: subtitle,
        details: details,
        columns: columns,
        rows: rows,
        fileNameBase: fileNameBase,
      );

  Future<void> _printPdf(BuildContext context) => ReportExportActions.pdf(
        context,
        title: title,
        subtitle: subtitle,
        details: details,
        columns: columns,
        rows: rows,
        columnWeights: columnWeights,
        fileNameBase: fileNameBase,
      );
}

/// أفعال التصدير نفسها لكلّ زرّ — شريط [ReportExportBar] وأزرار التقرير الموحّد (PDF · Excel · واتساب).
/// ما يُصدَّر بالضبط — يلتقطه [ReportExportActions.debugSink] في الاختبار.
@immutable
class ReportExportRequest {
  const ReportExportRequest({
    required this.how,
    required this.title,
    this.subtitle,
    this.details = const [],
    required this.columns,
    required this.rows,
    this.columnWeights,
    this.summary = const [],
  });

  /// `csv` · `pdf` (طباعة) · `share` (الملفّ PDF للمشاركة).
  final String how;
  final String title;
  final String? subtitle;

  /// سطور الفلاتر تحت العنوان («المدير: علي»، «بحث: …»، «ناقص: …»).
  final List<String> details;
  final List<String> columns;
  final List<List<String>> rows;
  final List<double>? columnWeights;

  /// بطاقات ملخّص الشاشة في رأس الـPDF — أرقامها كما على الشاشة (فارغةٌ حين لا تصف الصفوف نفسها: بحثٌ أو حركات بطاقة).
  final List<PdfStat> summary;
}

class ReportExportActions {
  ReportExportActions._();

  /// الاختبار: يُلتقط الطلب بدل المشاركة/الطباعة (لا منصّة في flutter test).
  @visibleForTesting
  static Future<void> Function(ReportExportRequest r)? debugSink;

  /// سطور الرأس في ملفّ Excel: كلّ سطرٍ خليّةٌ وحده، ثمّ سطرٌ فارغ قبل الجدول — الملفّ يقول فلاتره.
  static List<List<String>> csvTable({
    required String title,
    String? subtitle,
    List<String> details = const [],
    required List<String> columns,
    required List<List<String>> rows,
  }) =>
      [
        if (details.isNotEmpty) ...[
          [title],
          if (subtitle != null && subtitle.isNotEmpty) [subtitle],
          for (final d in details) [d],
          const <String>[],
        ],
        columns,
        ...rows,
      ];

  /// زرّ «Excel»: ملفّ xlsx حقيقيّ ([ReportXlsx] — ٢٦ نوفمبر؛ كان CSV يفتحه Excel من اليسار بلا تنسيق ويُسقط صفر الهاتف). الاسم
  /// `csv` باقٍ لكلّ من يناديه.
  static Future<void> csv(
    BuildContext context, {
    required String title,
    String? subtitle,
    List<String> details = const [],
    required List<String> columns,
    required List<List<String>> rows,
    String fileNameBase = 'report',
    List<PdfStat> summary = const [],
  }) async {
    final sink = debugSink;
    if (sink != null) {
      return sink(ReportExportRequest(
          how: 'csv', title: title, subtitle: subtitle, details: details, columns: columns, rows: rows, summary: summary));
    }
    // موضع ورقة المشاركة قبل أيّ انتظار — بلاه يفشل التصدير على الآيفون بـiOS 26+ ([FileShare]).
    final origin = FileShare.originOf(context);
    try {
      final bytes = ReportXlsx.build(
        title: title,
        subtitle: subtitle,
        details: details,
        columns: columns,
        rows: rows,
        money: [for (final c in columns) ReportPdf.moneyColumn(c)],
        summary: summary,
      );
      final dir = await FileShare.temp();
      final ts = DateTime.now().millisecondsSinceEpoch;
      final file = File('${dir.path}/${fileNameBase}_$ts.xlsx');
      await file.writeAsBytes(bytes);
      final r = await FileShare.share(
        [XFile(file.path, mimeType: ReportXlsx.mime)],
        origin: origin,
        subject: title,
        text: subtitle ?? title,
      );
      // الحاسبة: «حُفظ الملفّ: …» (١٣ ديسمبر — الحفظ بدل المشاركة، [FileShare])
      if (context.mounted) FileShare.savedNote(context, r);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tl('فشل تصدير Excel: {0}', [e]))),
        );
      }
    }
  }

  static Future<void> pdf(
    BuildContext context, {
    required String title,
    String? subtitle,
    List<String> details = const [],
    required List<String> columns,
    required List<List<String>> rows,
    List<double>? columnWeights,
    String fileNameBase = 'report',
    List<PdfStat> summary = const [],
  }) async {
    final sink = debugSink;
    if (sink != null) {
      return sink(ReportExportRequest(
          how: 'pdf', title: title, subtitle: subtitle, details: details, columns: columns, rows: rows, columnWeights: columnWeights,
          summary: summary));
    }
    try {
      final doc = await ReportPdf.build(
        title: title,
        subtitle: subtitle,
        details: details,
        columns: columns,
        rows: rows,
        columnWeights: columnWeights,
        summary: summary,
      );
      // A4 دائماً (أفقيّاً حين تكثر الأعمدة)، فلا يذهب لطابعة الكاشير المباشرة.
      final r = await PrintOutput.send(
        await PrintDoc.of(doc, name: '$fileNameBase.pdf', requested: ReportPdf.formatFor(columns.length)),
        allowDirect: false,
      );
      if (context.mounted) showPrintResult(context, r);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tl('فشل الطباعة: {0}', [e]))),
        );
      }
    }
  }

  /// الملفّ نفسه (PDF) إلى ورقة المشاركة — واتساب أو غيره، بلا طباعة.
  static Future<void> sharePdf(
    BuildContext context, {
    required String title,
    String? subtitle,
    List<String> details = const [],
    required List<String> columns,
    required List<List<String>> rows,
    List<double>? columnWeights,
    String fileNameBase = 'report',
    List<PdfStat> summary = const [],
  }) async {
    final sink = debugSink;
    if (sink != null) {
      return sink(ReportExportRequest(
          how: 'share', title: title, subtitle: subtitle, details: details, columns: columns, rows: rows, columnWeights: columnWeights,
          summary: summary));
    }
    final origin = FileShare.originOf(context);
    try {
      final doc = await ReportPdf.build(
        title: title,
        subtitle: subtitle,
        details: details,
        columns: columns,
        rows: rows,
        columnWeights: columnWeights,
        summary: summary,
      );
      final dir = await FileShare.temp();
      final file = File('${dir.path}/${fileNameBase}_${DateTime.now().millisecondsSinceEpoch}.pdf');
      await file.writeAsBytes(await doc.save());
      final r = await FileShare.share(
        [XFile(file.path, mimeType: 'application/pdf')],
        origin: origin,
        subject: title,
        text: subtitle ?? title,
      );
      if (context.mounted) FileShare.savedNote(context, r);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tl('فشل إرسال الملفّ: {0}', [e]))),
        );
      }
    }
  }
}

/// PDF التقرير — مستقلٌّ عن الزرّ ليُختبر.
///
/// 🐛 ٨ نوفمبر (المالك مع صورة «التقرير المالي»: «هذا ال pdf بي مشكله بالتنسيق الحروف والكتابات»): الجدول كان داخل
/// اتّجاهٍ LTR (لترتيب الأعمدة كـExcel — مطلب 2026-07-12) فورثت الخلايا LTR، ومكتبة pdf لا تشكّل العربيّ ولا ترتّبه إلّا في
/// RTL ⇒ حروفٌ منفصلة معكوسة. الآن: ترتيب الأعمدة كما كان، وكلّ خليّةٍ باتّجاه نصّها (العربيّ RTL، والتاريخ واليوزر والأرقام
/// LTR كي لا يتبادل «2026-11-05 22:47» موضعيه)؛ «45000.0» ⇒ «45,000» بأعمدة المال؛ وA4 أفقيّ حين تكثر الأعمدة فلا يُقطع
/// «admin@x» ولا «تسديد دين» حرفاً حرفاً.
///
/// ٢٦ نوفمبر (المالك: «تصميم كلش مخزي … حسّن التصميم اكثر ومعلومات اوضح»): التصميم من [PdfKit] — شريط العنوان والفترة،
/// الفلاتر رقائق، ملخّص الشاشة بطاقاتٍ ([summary] — أرقام الشاشة نفسها، لا يُجمع هنا عمود: «المبلغ» في الماليّ يخلط الدين
/// بتسديده)، رأس الجدول بلون الهويّة يتكرّر بكلّ صفحة، أسطرٌ متناوبة، السالب أحمر، وتذييلٌ «صفحة X من Y» ووقت الطباعة.
class ReportPdf {
  ReportPdf._();

  static final _wholeDecimal = RegExp(r'^-?\d+\.0+$');
  static final _int = RegExp(r'^-?\d+$');

  /// كلماتٌ في رأس العمود تجعله عمود مال (فواصل الآلاف).
  static List<String> get _moneyWords => _moneyWordsTl.value;
  static final _moneyWordsTl = TlMemo(() => [
    tl('مبلغ'),
    tl('كلفة'),
    tl('سعر'),
    tl('رصيد'),
    tl('دين'),
    tl('ديون'),
    tl('مدفوع'),
    tl('ربح'),
    tl('مجموع'),
    tl('إجمالي'),
    tl('صافي'),
    tl('مصروف'),
    tl('محصّل'),
    tl('المحصل'),
    tl('تحصيل'),
    tl('دائن')
  ]);

  /// الأعمدة من هذا العدد فصاعداً ⇒ A4 أفقيّ.
  static const wideFrom = 6;

  static bool isArabic(String s) => PdfKit.isArabic(s);

  static bool moneyColumn(String header) => _moneyWords.any(header.contains);

  static PdfPageFormat formatFor(int columns) => columns >= wideFrom ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;

  /// قيمة الخليّة كما تُطبع: «45000.0» ⇒ «45000»، وبعمود المال «45,000».
  static String cellText(String v, {bool money = false}) {
    var s = v.trim();
    if (_wholeDecimal.hasMatch(s)) s = s.substring(0, s.indexOf('.'));
    if (money && _int.hasMatch(s)) {
      final n = int.tryParse(s);
      if (n != null) s = '${n < 0 ? '-' : ''}${formatIQD(n)}';
    }
    return s;
  }

  /// اتّجاه نصّ الخليّة: العربيّ RTL (يُشكَّل ويُرتَّب)، وما سواه LTR.
  static pw.TextDirection directionOf(String s) => isArabic(s) ? pw.TextDirection.rtl : pw.TextDirection.ltr;

  /// النصّ مشكَّلاً بترتيبه المرئيّ — انظر [PdfKit.visual].
  static String visual(String logical) => PdfKit.visual(logical);

  /// نصّ الخليّة: العربيّ عبر [rtl]، وما سواه نصٌّ LTR عاديّ.
  static pw.Widget text(String s, pw.TextStyle style, {pw.TextAlign align = pw.TextAlign.right}) => PdfKit.text(s, style, align: align);

  /// نصٌّ عربيّ بلا عيب المسافات في مكتبة pdf — انظر [PdfKit.rtl].
  static pw.Widget rtl(String s, pw.TextStyle style, {pw.TextAlign align = pw.TextAlign.right}) => PdfKit.rtl(s, style, align: align);

  /// ترتيب رسم الأعمدة من اليسار إلى اليمين: العمود الأوّل («الاسم أو البند»، «اسم المشترك»…) على أقصى اليمين.
  ///
  /// ٧ ديسمبر (المالك مع صورة «حركات التسوية» على الآيفون: «الـpdf والواتساب والاكسل وحّد الكل مثل الويب ان يكون البند او الاسم
  /// هو الاول حقل … وحّد جميع التقارير والتسويات»): كان العمود[0] على أقصى اليسار (مطلب 2026-07-12 «كـExcel» حين كان Excel ملفّ
  /// CSV يُفتح من اليسار)، فيقع الاسم آخر الأعمدة لقارئ العربيّة — والموقع (HTML باتّجاه RTL) وExcel ([ReportXlsx]) يبدآن به يميناً.
  static List<int> drawOrder(int n) => [for (var i = n - 1; i >= 0; i--) i];

  /// جدول التقرير: الأعمدة بترتيب [drawOrder] (الأوّل أقصى اليمين) وأوزانها معها، والنصّ داخل كلّ خليّةٍ باتّجاهه هو، رأسه بلون
  /// الهويّة يتكرّر بكلّ صفحة، والسطور متناوبة، والسالب بعمود المال أحمر.
  static pw.Widget table({
    required List<String> columns,
    required List<List<String>> rows,
    List<double>? columnWeights,
  }) {
    final money = [for (final c in columns) moneyColumn(c)];
    final dense = columns.length >= 8;
    final size = dense ? 8.6 : 9.6;
    final cellStyle = PdfKit.st(size: size, lineSpacing: 1.4);
    final negStyle = PdfKit.st(size: size, color: PdfKit.red, lineSpacing: 1.4);
    final headerStyle = PdfKit.st(size: dense ? 8.8 : 9.8, color: PdfColors.white, bold: true);
    const side = pw.BorderSide(color: PdfKit.rule, width: 0.6);
    const inner = pw.BorderSide(color: PdfKit.rule, width: 0.45);
    final order = drawOrder(columns.length);

    pw.Widget cell(List<String> row, int i) {
      final v = cellText(i < row.length ? row[i] : '', money: money[i]);
      final neg = money[i] && (v.startsWith('-') || v.startsWith('−'));
      return pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        alignment: pw.Alignment.centerRight,
        child: v.isEmpty ? pw.SizedBox() : PdfKit.text(v, neg ? negStyle : cellStyle),
      );
    }

    // يُرسم من اليسار بترتيب [order] داخل اتّجاهٍ LTR (لا نعتمد على عكس مكتبة pdf لأعمدة جدولها)، وكلّ خليّةٍ باتّجاه نصّها: العربيّ
    // يُشكَّل ويُرتَّب مرّةً ([PdfKit.text]) — اتّجاه RTL للخليّة نفسها كان يفصل الحروف ويقلبها (٨ نوفمبر).
    return pw.Directionality(
      textDirection: pw.TextDirection.ltr,
      child: pw.Table(
        border: const pw.TableBorder(
          left: side,
          right: side,
          top: side,
          bottom: side,
          horizontalInside: inner,
          verticalInside: inner,
        ),
        defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
        columnWidths: {
          for (var k = 0; k < order.length; k++)
            k: pw.FlexColumnWidth(columnWeights != null && order[k] < columnWeights.length ? columnWeights[order[k]] : 1.0),
        },
        children: [
          // رأس الجدول يتكرّر أعلى كلّ صفحة
          pw.TableRow(
            repeat: true,
            decoration: const pw.BoxDecoration(color: PdfKit.brand),
            children: [
              for (final i in order)
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  alignment: pw.Alignment.center,
                  child: PdfKit.text(columns[i], headerStyle, align: pw.TextAlign.center),
                ),
            ],
          ),
          for (var r = 0; r < rows.length; r++)
            pw.TableRow(
              decoration: r.isOdd ? const pw.BoxDecoration(color: PdfKit.tintLight) : null,
              children: [for (final i in order) cell(rows[r], i)],
            ),
        ],
      ),
    );
  }

  static Future<pw.Document> build({
    required String title,
    String? subtitle,
    List<String> details = const [],
    required List<String> columns,
    required List<List<String>> rows,
    List<double>? columnWeights,
    List<PdfStat> summary = const [],
    DateTime? printedAt,
  }) async {
    // خطّ التطبيق المضمَّن — كان Cairo من خطوط Google عند كلّ طباعة: حاسبةٌ بلا إنترنت لحظتها لا تطبع التقرير أصلاً.
    final theme = await PdfFonts.theme();
    final at = printedAt ?? DateTime.now();
    final format = formatFor(columns.length);
    final wide = format.width > format.height;

    final doc = pw.Document(theme: theme);
    doc.addPage(
      pw.MultiPage(
        pageFormat: format,
        // الافتراضيّ ٢٠ صفحة ⇒ تقريرٌ بأكثر من ~٤٠٠ صفّ كان «فشل الطباعة» (TooManyPagesException) — التصدير حتى ٥٠٠٠ صفّ
        maxPages: 600,
        textDirection: pw.TextDirection.rtl,
        theme: theme,
        margin: const pw.EdgeInsets.fromLTRB(22, 20, 22, 14),
        header: (ctx) => ctx.pageNumber == 1 ? pw.SizedBox() : PdfKit.runningHeader(title, subtitle: subtitle),
        footer: (ctx) => PdfKit.footer(ctx, printedAt: at),
        build: (ctx) => [
          PdfKit.band(title: title, subtitle: subtitle, side: [PdfKit.stamp(at), tl('وقت الطباعة')]),
          // الفلاتر المختارة — الملفّ المطبوع يقول ما فيه وما نقص منه
          if (details.any((d) => d.trim().isNotEmpty)) ...[
            pw.SizedBox(height: 9),
            PdfKit.chips(details),
          ],
          if (summary.isNotEmpty) ...[
            pw.SizedBox(height: 10),
            PdfKit.statGrid(summary, perRow: summary.length < (wide ? 5 : 4) ? summary.length : (wide ? 5 : 4)),
          ],
          pw.SizedBox(height: 12),
          if (rows.isEmpty)
            pw.Container(
              padding: const pw.EdgeInsets.all(16),
              decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfKit.rule, width: 0.6)),
              child: pw.Center(child: PdfKit.rtl(tl('لا بيانات بهذه الفلاتر'), PdfKit.st(size: 11, color: PdfKit.muted))),
            )
          else
            // العمود الأوّل على أقصى اليمين كالموقع وExcel — [drawOrder].
            table(columns: columns, rows: rows, columnWeights: columnWeights),
          pw.SizedBox(height: 6),
          pw.Row(children: [
            PdfKit.rtl(tl('عدد الصفوف: {0}', [rows.length]), PdfKit.st(size: 9, color: PdfKit.muted)),
            pw.Spacer(),
          ]),
        ],
      ),
    );
    return doc;
  }
}

class _IconBtn extends StatelessWidget {
  const _IconBtn({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.enabled,
    required this.onTap,
  });
  final IconData icon;
  final String tooltip;
  final Color color;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final active = enabled;
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: active ? onTap : null,
        radius: 22,
        child: Container(
          width: 36,
          height: 36,
          decoration: Look.decor(BoxDecoration(
            color: active ? color.withValues(alpha: 0.10) : AppColors.surface,
            borderRadius: BorderRadius.circular(R.sm),
            border: Border.all(
              color: active ? color.withValues(alpha: 0.30) : AppColors.border,
            ),
          )),
          alignment: Alignment.center,
          child: Icon(icon, size: 17, color: active ? color : AppColors.textLow),
        ),
      ),
    );
  }
}
