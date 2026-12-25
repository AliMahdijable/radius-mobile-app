import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart' as intl;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../api/receipt_settings_api.dart';
import '../core/util/msg_format.dart';
import 'print_output.dart';
import 'receipt_grid.dart';
import 'receipt_pdf_grid.dart';
import 'receipt_pdf_v2.dart';
import 'package:rad_mysvcs/core/i18n/tl.dart';
import 'receipt_layout.dart' show receiptDueDateText;

/// نوع الوصل وعنوانه كما يطبعه الموقع (`client-v2/src/lib/print-receipt.ts`).
enum ReceiptKind {
  activation('وصل تفعيل', 'activate'),
  extension('وصل تمديد', 'extend'),
  payment('وصل تسديد دين', 'pay_debt'),
  info('بطاقة معلومات المشترك', null),

  /// فاتورة البيع (قسم «المبيعات») — لا تُؤرشف: البيع محفوظٌ في جدوله برقمه.
  sale('فاتورة بيع', null);

  const ReceiptKind(this.title, this.archiveOp);

  final String title;

  /// `operation_type` في أرشيف الوصولات — بطاقة المعلومات لا تُؤرشف (كالموقع).
  final String? archiveOp;
}

/// طريقة الدفع بتسمية وصل الموقع، ورمزها في الأرشيف.
enum ReceiptPay {
  cash('نقدي', 'cash'),
  partial('نقدي جزئي', 'partial'),
  credit('غير نقدي', 'credit'),
  // تفعيل الوطنيّ من محفظة المشترك نفسه (٢ نوفمبر): مدفوعٌ كاملاً — يُؤرشَف «نقدي» (الخادم يعرف الثلاثة وحدها) ويُطبع باسمه
  wallet('من محفظة المشترك', 'cash');

  const ReceiptPay(this.label, this.archiveMethod);

  final String label;
  final String archiveMethod;
}

/// فاتورة البيع — المالك ٢٩ أكتوبر: «الفاتورة… اشبه بفاتورة النظام… نفسه الفاتورة لكن تصير مبيعات»: الموادّ والمجموع
/// وطريقة الدفع بأقسام الوصل وتصميمه نفسه ([ReceiptPdf]).
@immutable
class SaleInvoiceDoc {
  const SaleInvoiceDoc({
    required this.id,
    required this.lines,
    required this.total,
    required this.debt,
    this.note,
    this.voided = false,
    this.voidReason,
  });

  final int id;

  /// كلّ مادّة: اسمها، والكمّيّة بوحدتها («15 متر»)، وسعر الوحدة، ومجموعها.
  final List<({String name, String qty, num unitPrice, num total})> lines;
  final num total;

  /// على حساب المشترك (دين) لا نقداً.
  final bool debt;
  final String? note;
  final bool voided;
  final String? voidReason;
}

/// محتوى وصلٍ واحد — مستقلٌّ عن الشبكة والطابعة (يُبنى ويُختبر وحده).
@immutable
class ReceiptDoc {
  const ReceiptDoc({
    required this.kind,
    required this.issuedAt,
    required this.shopName,
    required this.subscriberName,
    required this.username,
    this.look = const ReceiptSettings(),
    this.receiptNo,
    this.phone,
    this.packageName,
    this.packagePrice,
    this.expiration,
    this.remainingDays,
    this.pay,
    this.amount,
    this.partialAmount,
    this.newBalance,
    this.discount,
    this.creditFee,
    this.dueDate,
    this.qrUrl,
    this.issuer,
    this.sale,
    this.copy = false,
  });

  final ReceiptKind kind;

  /// التاريخ المطبوع. وصلٌ من «أرشيف الوصولات»: وقت طباعته الأولى، أو وقت العمليّة لوصلٍ صدر لاحقاً — لا «الآن».
  final DateTime issuedAt;
  final String shopName;
  final String subscriberName;
  final String username;

  /// مصمّم الوصل في الموقع: الترويسة والتذييل وما يظهر من الأقسام وعرض الورق.
  final ReceiptSettings look;

  /// رقم الأرشيف (مرقّمٌ لكلّ مدير)؛ null ⇒ مرجعٌ زمنيّ قصير كالموقع.
  final int? receiptNo;
  final String? phone;
  final String? packageName;
  final num? packagePrice;
  final String? expiration;
  final int? remainingDays;
  final ReceiptPay? pay;
  final num? amount;
  final num? partialAmount;

  /// رصيد المشترك بعد العمليّة: سالبٌ = دين.
  final num? newBalance;

  /// «تسديد بخصم» (٨ ديسمبر): ما خصمه الخادم مع هذا التسديد (ردّه `data.discount`) — سطر «الخصم» تحت المبلغ المسدَّد.
  /// null/٠ ⇒ الوصل كما كان. وصل التسديد وحده.
  final num? discount;

  /// «زيادة الآجل» (٩ ديسمبر): ما أُضيف على سعر هذا التفعيل لأنّه بالدين — داخل [amount] أصلاً؛ سطر «زيادة الآجل» تحت المبلغ.
  /// null/٠ ⇒ الوصل كما كان. وصل التفعيل وحده.
  final num? creditFee;

  /// «موعد التسديد» (١٤ ديسمبر، بند 36): 'YYYY-MM-DD' لدين هذا التفعيل — سطر «موعد التسديد» بعد المبلغ («زيادة الآجل» إن كانت).
  /// null/ليس تاريخاً ⇒ الوصل كما كان. وصل التفعيل وحده.
  final String? dueDate;
  final String? qrUrl;

  /// «أصدره: …» — اسم الموظّف إن طبع موظّف، وإلّا يوزر المدير.
  final String? issuer;

  /// فاتورة البيع ([ReceiptKind.sale]) — الزبون في [subscriberName]/[username]/[phone]، ووقت البيع في [issuedAt].
  final SaleInvoiceDoc? sale;

  /// إعادة طباعةٍ من «أرشيف الوصولات» (١١ نوفمبر): «نسخة» بجوار رقم الوصل — الرقم والتاريخ والمحتوى كما كانت.
  final bool copy;

  /// علامة النسخة كما يكتبها الموقع (client-v2 print-receipt: COPY_MARK).
  static String get copyWord => tl('نسخة');

  /// العنوان المطبوع: الفاتورة برقمها.
  String get title => sale != null ? tl('{0} رقم {1}', [kind.title, sale!.id]) : kind.title;

  /// رقم الوصل بلا علامة النسخة.
  String get receiptIdPlain => receiptNo != null
      ? 'No. ${receiptNo.toString().padLeft(5, '0')}'
      : 'R-${issuedAt.millisecondsSinceEpoch.toRadixString(36).toUpperCase()}';

  String get receiptId => copy ? '$receiptIdPlain ($copyWord)' : receiptIdPlain;

  /// وقت الإصدار بتوقيت بغداد مهما كانت منطقة الجهاز (كالموقع). العراق بلا توقيتٍ صيفيّ.
  String get issuedText => intl.DateFormat('yyyy-MM-dd HH:mm', 'en_US')
      .format(issuedAt.toUtc().add(const Duration(hours: 3)));

  /// المبلغ كما يُطبع: «25,000 د.ع» — و«25,000 دينار عراقي» حين اختار الوكيل «دينار عراقي» لرسائله («شكل المبالغ والتاريخ»،
  /// ١٣ ديسمبر — المالك: الوصل «يتبع الرسالة»). لم يختر أو IQD ⇒ كما كان حرفاً (بصمات v1 كما هي).
  String money(num v) => receiptCurrencyText(ReceiptPdf.money(v), look.msgFormat);

  /// التاريخ كما يُطبع: بصيغة رسائل الوكيل حين اختارها («تواريخ الوصل تتبع الصيغة»، ١٣ ديسمبر — المالك: «خلي تواريخ الوصل هم
  /// تتبع الصيغة»): «2026/12/13 21:20» · «13/12/2026 21:20» · «الأحد 13 كانون الأول 2026، 21:20». لم يختر ⇒ كما كان حرفاً.
  String dated(String s) => receiptDateText(s, look.msgFormat);

  /// صفوف «المعاملة» بترتيب الموقع وتسمياته.
  List<(String, String, num?)> get transactionRows {
    final rows = <(String, String, num?)>[];
    if (kind == ReceiptKind.activation || kind == ReceiptKind.extension) {
      if (pay != null) rows.add((tl('طريقة الدفع'), pay!.label, null));
      if (amount != null) rows.add((tl('المبلغ'), money(amount!), null));
      // «زيادة الآجل»: تحت المبلغ (يشملها) — بلا زيادةٍ لا شيء (بصمات v1 كما هي)
      final f = creditFee;
      if (kind == ReceiptKind.activation && amount != null && f != null && f > 0) {
        rows.add((tl('زيادة الآجل'), money(f), null));
      }
      // «موعد التسديد» (بند 36): بعد المبلغ و«زيادة الآجل» — بلا موعدٍ لا شيء (بصمات v1 كما هي). بصيغة رسائل الوكيل كتاريخ
      // الانتهاء ([dated]) — والموقع يمرّر وصل v1 كلّه بالصيغة (receiptFormatHtml): «بالكلمات» ⇒ «الخميس 17 كانون الأول 2026».
      final dd = kind == ReceiptKind.activation && amount != null ? receiptDueDateText(dueDate) : null;
      if (dd != null) rows.add((tl('موعد التسديد'), dated(dd), null));
      if (pay == ReceiptPay.partial && partialAmount != null) {
        rows.add((tl('المدفوع نقداً'), money(partialAmount!), null));
      }
    } else if (kind == ReceiptKind.payment && amount != null) {
      rows.add((tl('المبلغ المسدَّد'), money(amount!), null));
      // «تسديد بخصم»: الخصم تحت المبلغ — بلا خصمٍ لا شيء (بصمات v1 كما هي)
      final d = discount;
      if (d != null && d > 0) rows.add((tl('الخصم'), money(d), null));
    }
    final b = newBalance;
    if (b != null) {
      final label = b < 0 ? tl('الدين المتبقّي') : (b > 0 ? tl('الرصيد المتبقّي') : tl('الرصيد'));
      rows.add((label, money(b.abs()), b));
    }
    return rows;
  }
}

/// يرسم [ReceiptDoc] PDF بأقسام وصل الموقع: ورق الكاشير (عرضه من المصمّم، وطوله طول المحتوى) أو A4.
class ReceiptPdf {
  ReceiptPdf._();

  static final _money = intl.NumberFormat('#,###', 'en_US');

  static String money(num v) {
    final n = v.abs().round();
    return tl('{0} د.ع', [n == 0 ? '0' : _money.format(n)]);
  }

  /// بلا تشكيل: مكتبة PDF لا تضع الحركات والتنوين في مواضعها («شكراً» تخرج بتنوينٍ منفصل).
  static String plain(String s) => s.replaceAll(RegExp('[\u064B-\u065F\u0670]'), '');

  /// الانتهاء كما يعرضه الموقع: أوّل ١٦ حرفاً («2026-11-24 18:30»).
  static String expiry(String s) => s.length > 16 ? s.substring(0, 16) : s;

  /// ضغط محتوى PDF (الافتراضيّ كما كان). بصمات الوصولات (`test/receipt_fingerprint_test.dart`) تبنيها بلا ضغط —
  /// فرقٌ في المحتوى نفسه لا في خوارزميّة الضغط.
  @visibleForTesting
  static bool debugCompress = true;

  /// [theme] للاختبار وحده (خطٌّ بلا تحميل أصول)؛ بلاه خطّ التطبيق.
  ///
  /// [paper] ورق الطابعة كما أرسله النظام قبل الطباعة (ويندوز، [PrintOutput.bytesFor]): الوصل يُرسم بعرضه،
  /// وحواشيه لا تقلّ عن حواشي الطابعة غير المطبوعة — كما يرسم المتصفّح وصل الموقع. بلاه عرض المصمّم.
  ///
  /// [compress] للمعاينة (بلا ضغط: أسرع، والرسم نفسه)؛ بلاه [debugCompress].
  static Future<PrintDoc> build(
    ReceiptDoc d, {
    required bool a4,
    pw.ThemeData? theme,
    PdfPageFormat? paper,
    bool? compress,
  }) async {
    // «سعر الباقة» لا «سعرالباقة» (١٣ ديسمبر): خطّ الوصل يضع كلّ كلمةٍ بمسافتها ([spacedTheme]).
    final th = spacedTheme(theme ?? await PdfFonts.theme());
    final look = d.look;
    const mm = PdfPageFormat.mm;
    final requested = a4
        ? (paper == null ? PdfPageFormat.a4 : PdfPageFormat(paper.width, paper.height))
        : PdfPageFormat(paper?.width ?? look.paperWidthMm * mm, double.infinity);
    double edge(double own, double? printer) => math.max(own, printer ?? 0);
    final margin = a4
        ? pw.EdgeInsets.fromLTRB(edge(48, paper?.marginLeft), edge(32, paper?.marginTop),
            edge(48, paper?.marginRight), edge(32, paper?.marginBottom))
        // الكاشير: حواشي المصمّم (٤ ملم افتراضاً، كالموقع).
        : pw.EdgeInsets.fromLTRB(
            edge(look.marginLeftMm * mm, paper?.marginLeft),
            edge(look.marginTopMm * mm, paper?.marginTop),
            edge(look.marginRightMm * mm, paper?.marginRight),
            edge(look.marginBottomMm * mm, paper?.marginBottom),
          );
    final name = d.sale != null ? 'Sale-${d.sale!.id}' : '${d.kind.name}-${d.username}';
    Future<PrintDoc> render(bool withLogo) {
      final doc = pw.Document(theme: th, title: d.title, creator: 'MyServices Pro', compress: compress ?? debugCompress);
      pw.MemoryImage? logo;
      if (withLogo && look.showLogo && look.logo != null) {
        logo = pw.MemoryImage(look.logo!);
      }
      final width = requested.width - margin.horizontal;
      doc.addPage(pw.Page(
        pageFormat: requested,
        textDirection: pw.TextDirection.rtl,
        margin: margin,
        build: (_) => _Body(d, logo: logo, a4: a4, width: width).build(),
      ));
      return PrintDoc.of(
        doc,
        name: name,
        requested: requested,
        refit: paper != null
            ? null
            : (printer) async => (await build(d, a4: a4, theme: th, paper: printer, compress: compress)).bytes,
        // طابعة الوصولات بالهاتف (٩ نوفمبر): الوصل نفسه لفّةً على ورقها — ولو كان اختيار الطباعة A4.
        roll: paper != null
            ? null
            : (printer) async => (await build(d, a4: false, theme: th, paper: printer, compress: compress)).bytes,
      );
    }

    try {
      return await render(true);
    } catch (e) {
      // شعارٌ لا يُرسم (صورةٌ تالفة رغم ترويستها) لا يُسقط الوصل كلّه.
      if (d.look.logo == null) rethrow;
      if (kDebugMode) debugPrint('[ReceiptPdf] logo dropped: $e');
      return render(false);
    }
  }
}

/// «سعر الباقة» لا «سعرالباقة» (١٣ ديسمبر ٢٠٢٦ — المالك: «صلّح «سعر الباقة» بالوصل هم»): مكتبة PDF (pdf 3.12، `_Line.realign`)
/// تضع الكلمة في السطر العربيّ (RTL) بعرض رسم حروفها (`metrics.width` = الحبر) لا بمسافتها (`advanceWidth`)، فالكلمة التي يتجاوز
/// رسمها مسافتها — ذيل «ر» و«ن» يساراً، رأس «ك» يميناً — تُزاح بقدر تجاوزها فتلتصق بما بعدها («سعرالباقة»، «دينارعراقي»،
/// «كانونالأول»، «كتابالأول»). خطّ الوصل يقيس كلّ كلمةٍ بمسافتها وحدها (يسار ٠ ويمين = المسافة) فتوضع كما يضعها المتصفّح؛ الحروف
/// نفسها لا تتغيّر. للوصل وحده (التقارير والكشوف بخطّها كما هي).
class _AdvanceTtfFont extends pw.TtfFont {
  _AdvanceTtfFont(super.data, {super.protect});

  @override
  PdfFont buildFont(PdfDocument pdfDocument) => _AdvancePdfTtfFont(pdfDocument, data, protect: protect);
}

class _AdvancePdfTtfFont extends PdfTtfFont {
  _AdvancePdfTtfFont(super.pdfDocument, super.bytes, {super.protect});

  @override
  PdfFontMetrics stringMetrics(String s, {double letterSpacing = 0}) {
    final m = super.stringMetrics(s, letterSpacing: letterSpacing);
    return PdfFontMetrics(
      left: 0,
      top: m.top,
      right: m.advanceWidth,
      bottom: m.bottom,
      ascent: m.ascent,
      descent: m.descent,
      advanceWidth: m.advanceWidth,
      leftBearing: 0,
    );
  }
}

final Expando<pw.ThemeData> _spaced = Expando('receipt-spaced-theme');

/// ثيم الوصل: الخطوط نفسها تقيس الكلمة بمسافتها ([_AdvanceTtfFont]) — يُبنى مرّةً لكلّ ثيم. خطٌّ غير TTF يبقى كما هو.
@visibleForTesting
pw.ThemeData spacedTheme(pw.ThemeData th) {
  final hit = _spaced[th];
  if (hit != null) return hit;
  final s = th.defaultTextStyle;
  pw.Font? wrap(pw.Font? f) => f is _AdvanceTtfFont || f is! pw.TtfFont ? f : _AdvanceTtfFont(f.data, protect: f.protect);
  final base = s.fontNormal ?? s.font;
  if (base is! pw.TtfFont) return th;
  final out = pw.ThemeData.withFont(
    base: wrap(base),
    bold: wrap(s.fontBold),
    italic: wrap(s.fontItalic),
    boldItalic: wrap(s.fontBoldItalic),
    fontFallback: s.fontFallback,
  );
  _spaced[th] = out;
  _spaced[out] = out;
  return out;
}

/// زوايا بطاقة A4 (نقطة PDF) — ورقٌ مطبوع خارج توكنات الواجهة.
const double _cardRadius = 8;

/// زوايا ختم «مُلغاة» وإطار الملاحظة في فاتورة البيع (نقطة PDF).
const double _stampRadius = 4;

class _Body {
  _Body(this.d, {required this.logo, required this.a4, required this.width});

  final ReceiptDoc d;
  final pw.MemoryImage? logo;
  final bool a4;

  /// عرض المحتوى بين الحاشيتين (نقطة PDF) — الشعار ورمز QR لا يتجاوزانه.
  final double width;

  // الكاشير أسود (الحراريّة لا تطبع لوناً)؛ A4 بلون المصمّم.
  PdfColor get _accent => !a4
      ? PdfColors.black
      : (d.look.accent != null ? PdfColor.fromInt(d.look.accent!) : const PdfColor.fromInt(0xFF0D9488));
  PdfColor get _muted => a4 ? PdfColors.grey700 : PdfColors.black;

  // أحجام وصل الموقع (`print-receipt.ts`) من مصمّمه، بنقاط PDF (بكسل الشاشة × ٠٫٧٥): القيمة ٠٫٩٥ من الخطّ
  // الأساسيّ، التسمية وعناوين الأقسام والرقم والوقت ٠٫٨٥، الحاشية ٠٫٧٨، اسم المحلّ خطّ العنوان ونوع الوصل ٠٫٨ منه،
  // والمسافة بين الأقسام والشعار وQR بالملّيمتر. A4 كما كان.
  static double _pt(num px) => px * 0.75;
  ReceiptSettings get _look => d.look;
  double get _value => a4 ? 11 : _pt((_look.fontBasePx * 0.95).round());
  double get _label => a4 ? 11 : _pt((_look.fontBasePx * 0.85).round());
  double get _small => a4 ? 9.5 : _pt((_look.fontBasePx * 0.78).round());
  double get _metaSize => a4 ? _small : _label;
  double get _gap => a4 ? 10 : _look.sectionGapMm * PdfPageFormat.mm;

  /// حشوة الصفّ (الموقع: ‎5px‎ للكاشير).
  double get _rowPad => a4 ? 3 : 3.75;

  static String _p(String s) => ReceiptPdf.plain(s);

  pw.Widget build() {
    // «تصميم الوصل» v4 «الشبكة» (٢ نوفمبر — مصمّم السحب والتحريك في الموقع): يُطبع كما صُمّم، قبل v2.
    final grid = GridLayout.from(d.look.design?['layout']);
    if (grid != null) return ReceiptGridBody(d, grid, logo: logo, a4: a4, width: width).build();
    // «تصميم الوصل» v2 (`design.layout`، ١ نوفمبر) — بلاه وصل v1 أدناه كما هو.
    if (d.look.layout != null) return ReceiptV2Body(d, logo: logo, a4: a4, width: width).build();
    final look = d.look;
    final rows = d.transactionRows;
    final body = pw.Column(
      mainAxisSize: pw.MainAxisSize.min,
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        if (logo != null) ...[
          pw.Center(
            child: a4
                ? pw.Image(logo!, height: 56, fit: pw.BoxFit.contain)
                // الموقع: ارتفاعٌ أقصى من المصمّم وعرضٌ أقصى ضعفاه ونصف.
                : pw.Image(
                    logo!,
                    height: _look.logoSizeMm * PdfPageFormat.mm,
                    width: math.min(width, _look.logoSizeMm * 2.5 * PdfPageFormat.mm),
                    fit: pw.BoxFit.contain,
                  ),
          ),
          pw.SizedBox(height: a4 ? 4 : 6),
        ],
        pw.Text(
          _p(d.shopName),
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(
              fontSize: a4 ? 19 : _pt(_look.fontTitlePx), fontWeight: pw.FontWeight.bold, color: _accent),
        ),
        if (look.showShopInfo) ..._shopMeta(),
        pw.SizedBox(height: a4 ? _gap * 0.8 : _gap),
        _title(),
        if ((look.showReceiptId && d.sale == null) || look.showDateTime) ...[
          pw.SizedBox(height: a4 ? 4 : _gap),
          _meta(),
        ],
        if (d.sale != null) ..._saleSections() else ...[
        if (look.showSubscriberInfo)
          _section(tl('المشترك'), [
            _row(tl('الاسم'), d.subscriberName, bold: true),
            _row(tl('اسم المستخدم'), d.username, ltr: true),
            if ((d.phone ?? '').trim().isNotEmpty) _row(tl('الهاتف'), d.phone!.trim(), ltr: true),
          ]),
        if (look.showPackageInfo)
          _section(tl('الباقة'), [
            _row(tl('الباقة'), (d.packageName ?? '').trim().isEmpty ? '—' : d.packageName!.trim(), bold: true),
            if (look.showPackagePrice && (d.packagePrice ?? 0) > 0)
              _row(tl('سعر الباقة'), d.money(d.packagePrice!), bold: true),
            if ((d.expiration ?? '').trim().isNotEmpty)
              _row(tl('تاريخ الانتهاء'), ReceiptPdf.expiry(d.expiration!.trim()), ltr: true, date: true),
            if (d.remainingDays != null) _row(tl('الأيام المتبقّية'), tl('{0} يوم', [d.remainingDays]), bold: true),
          ]),
        if (look.showTransactionInfo && rows.isNotEmpty)
          _section(tl('المعاملة'), [
            for (final (label, value, balance) in rows)
              _row(label, value, bold: true, balance: balance),
          ]),
        if (d.qrUrl != null) _qr(),
        ],
        if (look.showFooter) _footer(),
      ],
    );
    if (!a4) return body;
    // A4: الوصل بطاقةٌ في أعلى الصفحة بعرضٍ مريح للقراءة، لا جدولٌ يملأ الورقة.
    return pw.Align(
      alignment: pw.Alignment.topCenter,
      child: pw.Container(
        width: 400,
        padding: const pw.EdgeInsets.all(22),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: PdfColors.grey400, width: 0.8, style: pw.BorderStyle.dashed),
          borderRadius: pw.BorderRadius.circular(_cardRadius),
        ),
        child: body,
      ),
    );
  }

  List<pw.Widget> _shopMeta() => [
        if ((d.look.shopAddress ?? '').trim().isNotEmpty)
          pw.Text(_p(d.look.shopAddress!.trim()),
              textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: _small, color: _muted)),
        if ((d.look.shopPhone ?? '').trim().isNotEmpty)
          pw.Text(d.look.shopPhone!.trim(),
              textAlign: pw.TextAlign.center,
              textDirection: pw.TextDirection.ltr,
              style: pw.TextStyle(fontSize: _small, color: _muted)),
      ];

  pw.Widget _title() => pw.Container(
        padding: pw.EdgeInsets.symmetric(vertical: a4 ? 5 : 3),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: _accent, width: a4 ? 1 : 0.8),
          borderRadius: pw.BorderRadius.circular(a4 ? 6 : 4),
        ),
        child: pw.Text(
          _p(d.title),
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(
              fontSize: a4 ? 14 : _pt((_look.fontTitlePx * 0.8).round()),
              fontWeight: pw.FontWeight.bold,
              color: _accent),
        ),
      );

  pw.Widget _meta() {
    final style = pw.TextStyle(fontSize: _metaSize, color: _muted);
    final both = d.look.showReceiptId && d.sale == null && d.look.showDateTime;
    // «تواريخ الوصل تتبع الصيغة»: «بالكلمات» أطول وعربيّة ⇒ سطرٌ RTL يلتفّ في مكانه (لا يخرج عن الورق).
    final at = d.dated(d.issuedText);
    final atWords = hasWordsDate(at);
    return pw.Row(
      mainAxisAlignment: both ? pw.MainAxisAlignment.spaceBetween : pw.MainAxisAlignment.center,
      children: [
        // الفاتورة رقمها في عنوانها.
        // «نسخة» كلمةٌ عربيّة بجوار الرقم اللاتينيّ: نصّان (مكتبة PDF لا تشكّل العربيّ في سطرٍ LTR).
        if (d.look.showReceiptId && d.sale == null)
          d.copy
              ? pw.Row(mainAxisSize: pw.MainAxisSize.min, children: [
                  pw.Text('#${d.receiptIdPlain}', textDirection: pw.TextDirection.ltr, style: style),
                  pw.SizedBox(width: 3),
                  pw.Text('(${ReceiptDoc.copyWord})', textDirection: pw.TextDirection.rtl, style: style),
                ])
              : pw.Text('#${d.receiptId}', textDirection: pw.TextDirection.ltr, style: style),
        if (d.look.showDateTime)
          atWords
              ? pw.Flexible(child: pw.Text(at, textAlign: both ? pw.TextAlign.left : pw.TextAlign.center, style: style))
              : pw.Text(at, textDirection: pw.TextDirection.ltr, style: style),
      ],
    );
  }

  /// الفاتورة: «مُلغاة» إن أُلغيت، والزبون، والموادّ، والمجموع وطريقة الدفع (دائماً — فاتورةٌ بلاهما لا تُقرأ)، والملاحظة.
  List<pw.Widget> _saleSections() {
    final s = d.sale!;
    final red = a4 ? const PdfColor.fromInt(0xFFB00020) : PdfColors.black;
    final reason = (s.voidReason ?? '').trim();
    final note = (s.note ?? '').trim();
    return [
      if (s.voided)
        pw.Padding(
          padding: pw.EdgeInsets.only(top: _gap),
          child: pw.Container(
            padding: const pw.EdgeInsets.all(4),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: red, width: 1.4),
              borderRadius: pw.BorderRadius.circular(_stampRadius),
            ),
            child: pw.Text(
              _p(reason.isEmpty ? tl('مُلغاة') : tl('مُلغاة — {0}', [reason])),
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontSize: _value, fontWeight: pw.FontWeight.bold, color: red),
            ),
          ),
        ),
      if (d.look.showSubscriberInfo)
        _section(tl('الزبون'), [
          _row(tl('الاسم'), d.subscriberName, bold: true),
          if (d.username.trim().isNotEmpty) _row(tl('اسم المستخدم'), d.username.trim(), ltr: true),
          if ((d.phone ?? '').trim().isNotEmpty) _row(tl('الهاتف'), d.phone!.trim(), ltr: true),
        ]),
      _section(tl('المواد'), [for (final l in s.lines) _itemRow(l)]),
      _section(tl('المعاملة'), [
        _row(tl('المجموع'), d.money(s.total), bold: true),
        _row(tl('طريقة الدفع'), s.debt ? tl('على حساب المشترك (دين)') : tl('نقداً'), bold: true),
      ]),
      if (note.isNotEmpty)
        pw.Padding(
          padding: pw.EdgeInsets.only(top: _gap),
          child: pw.Container(
            padding: const pw.EdgeInsets.all(4),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.grey500, width: 0.6, style: pw.BorderStyle.dashed),
              borderRadius: pw.BorderRadius.circular(_stampRadius),
            ),
            child: pw.Text(_p(tl('ملاحظة: {0}', [note])), style: pw.TextStyle(fontSize: _small + 0.5)),
          ),
        ),
    ];
  }

  /// مادّة: اسمها وتحته «الكمّيّة × سعر الوحدة» يميناً، ومجموعها يساراً.
  pw.Widget _itemRow(({String name, String qty, num unitPrice, num total}) l) => pw.Padding(
        padding: pw.EdgeInsets.symmetric(vertical: _rowPad),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(_p(l.name), style: pw.TextStyle(fontSize: _value, fontWeight: pw.FontWeight.bold)),
                  pw.Text(_p('${l.qty} × ${d.money(l.unitPrice)}'),
                      style: pw.TextStyle(fontSize: _small, color: _muted)),
                ],
              ),
            ),
            pw.SizedBox(width: 8),
            pw.Text(_p(d.money(l.total)), style: pw.TextStyle(fontSize: _value, fontWeight: pw.FontWeight.bold)),
          ],
        ),
      );

  pw.Widget _section(String title, List<pw.Widget> rows) => pw.Padding(
        padding: pw.EdgeInsets.only(top: _gap),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Container(
              padding: const pw.EdgeInsets.only(bottom: 2),
              margin: const pw.EdgeInsets.only(bottom: 2),
              decoration: pw.BoxDecoration(
                border: pw.Border(bottom: pw.BorderSide(color: _accent, width: 0.8)),
              ),
              child: pw.Text(_p(title),
                  style: pw.TextStyle(fontSize: _label, fontWeight: pw.FontWeight.bold, color: _accent)),
            ),
            for (var i = 0; i < rows.length; i++)
              pw.Container(
                decoration: i == rows.length - 1
                    ? null
                    : const pw.BoxDecoration(
                        border: pw.Border(
                          bottom: pw.BorderSide(color: PdfColors.grey500, width: 0.5, style: pw.BorderStyle.dotted),
                        ),
                      ),
                child: rows[i],
              ),
          ],
        ),
      );

  /// التسمية يميناً والقيمة يساراً. [balance] يلوّن الرصيد في A4 (دين أحمر، رصيد أخضر).
  /// [date] قيمةٌ هي تاريخ («تاريخ الانتهاء»): بصيغة رسائل الوكيل ([ReceiptDoc.dated])، و«بالكلمات» عربيّةٌ ⇒ سطرٌ RTL لا LTR.
  pw.Widget _row(String label, String value, {bool bold = false, bool ltr = false, num? balance, bool date = false}) {
    var color = PdfColors.black;
    if (a4 && balance != null && balance != 0) {
      color = balance < 0 ? const PdfColor.fromInt(0xFFDC2626) : const PdfColor.fromInt(0xFF059669);
    }
    final v = _p(date ? d.dated(value) : value);
    final words = date && hasWordsDate(v);
    final valueStyle = pw.TextStyle(
      fontSize: _value,
      color: color,
      fontWeight: bold || balance != null ? pw.FontWeight.bold : pw.FontWeight.normal,
    );
    return pw.Padding(
      padding: pw.EdgeInsets.symmetric(vertical: _rowPad),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(_p(label), style: pw.TextStyle(fontSize: _label, color: _muted)),
          pw.SizedBox(width: 8),
          pw.Expanded(
            child: pw.Text(
              v,
              textAlign: pw.TextAlign.left,
              textDirection: ltr && !words ? pw.TextDirection.ltr : null,
              style: valueStyle,
            ),
          ),
        ],
      ),
    );
  }

  pw.Widget _qr() {
    final size = a4 ? 30 * PdfPageFormat.mm : math.min(width, _look.qrSizeMm * PdfPageFormat.mm);
    return pw.Padding(
      padding: pw.EdgeInsets.only(top: _gap),
      child: pw.Column(
        children: [
          pw.BarcodeWidget(
            barcode: pw.Barcode.qrCode(errorCorrectLevel: pw.BarcodeQRCorrectionLevel.medium),
            data: d.qrUrl!,
            width: size,
            height: size,
            drawText: false,
          ),
          pw.SizedBox(height: 3),
          pw.Text(_p(tl('امسح للاطلاع على معلومات الاشتراك')),
              textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: _small, color: _muted)),
        ],
      ),
    );
  }

  pw.Widget _footer() {
    final issuer = (d.issuer ?? '').trim();
    final note = (d.look.footerText ?? '').trim();
    return pw.Padding(
      padding: pw.EdgeInsets.only(top: _gap),
      child: pw.Container(
        // الموقع: ‎8px‎ تحت خطّ الذيل.
        padding: pw.EdgeInsets.only(top: a4 ? _gap * 0.7 : 6),
        decoration: const pw.BoxDecoration(
          border: pw.Border(top: pw.BorderSide(color: PdfColors.grey500, width: 0.6, style: pw.BorderStyle.dashed)),
        ),
        child: pw.Column(
          children: [
            if (d.look.showSignature && issuer.isNotEmpty)
              pw.Text(_p(tl('أصدره: {0}', [issuer])),
                  textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: _small, color: _muted)),
            pw.Text(_p(note.isEmpty ? tl('شكراً لاختياركم خدماتنا') : note),
                textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: _small + 0.5)),
          ],
        ),
      ),
    );
  }
}
